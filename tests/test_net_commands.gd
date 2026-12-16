extends SceneTree
## Команди сесії з обох ПК (P6 крок 8, ADR-0014): два ПК у пам'яті, у кожного свій Lockstep, GameFlow і CommandTracker,
## канал LoopbackTransport із затримкою, джитером і втратою (seeded), тіки 60 Гц зі зсувом фази. Меню паузи кожного
## ПК змодельоване прапорцем «відкрите» (як RoomMenu у main.gd). Перевіряємо: пауза від гостя й продовження від хоста;
## перезапуск від гостя; вибір кімнати хостом; NEXT_ROOM з обох боків; конфлікт команд на одному кадрі (порядок за
## слотом); тости напарнику (CommandTracker.Notice) і закриття меню, коли гру продовжив напарник. Після кожного
## сценарію хеш GameFlow.state_hash() однаковий на обох ПК на кожному спільному кадрі, а кожна команда застосована
## на тому самому кадрі — кадрі, на який її запланував Lockstep (F + input_delay).
##
## Ролі як у START: хост — легкий (слот 1), гість — важкий (слот 0): порядок конфлікту за слотом, а не за хостом.
##
## Запуск: tools/test.sh

const ScriptedInput := preload("res://tests/scripted_input.gd")

const SEED := 8088
## Мережа: затримка в один бік 60 ± 25 мс, втрата 10% ненадійних пакетів.
const LATENCY_MS := 60.0
const JITTER_MS := 25.0
const LOSS := 0.10
## Тік ПК 0 — у моменти k / 60 с, ПК 1 — зі зсувом фази (мкс).
const PHASE_USEC := 9000
## Більше стількох тіків на кадр — вважаємо, що зависли.
const MAX_TICKS_PER_FRAME := 8
const HOST := 0
const GUEST := 1

var failures := 0
var _seq: RoomSequence


## Один ПК.
class Peer:
	extends RefCounted
	var name := ""
	var lock: Lockstep
	var flow: GameFlow
	var tracker := CommandTracker.new()
	var net: LoopbackTransport
	var gen: RefCounted
	var phase_usec := 0
	var ticks := 0
	## Змодельоване меню паузи цього ПК.
	var menu_open := false
	## Команди з кадром, на який їх запланувати (кадр push_local → [cmd, arg]): точне планування для конфліктів.
	var plan := {}
	## Черга команд «як у LockstepFrameSource»: одна на кадр.
	var pending: Array[Dictionary] = []
	## Кадр, на який Lockstep запланував кожну свою команду: [{frame, cmd, arg}].
	var scheduled: Array[Dictionary] = []
	## Застосовані команди: [{frame, slot, cmd, arg, changed}].
	var applied: Array[Dictionary] = []
	var notices: Array[Dictionary] = []
	var menu_closed_at: Array[int] = []
	var hashes := {}
	var rooms := {}
	var paused := {}
	var ticks_sim := {}

	func next_tick_usec() -> int:
		return phase_usec + ticks * 1000000 / 60

	func role() -> int:
		return lock.local_slot

	## Команда «з цього ПК» у чергу (як main.gd._queue_command).
	func queue(cmd: int, arg: int = 0) -> void:
		tracker.on_queued(cmd)
		pending.append({"cmd": cmd, "arg": arg})

	## Гравець відкрив меню: PAUSE.
	func open_menu() -> void:
		menu_open = true
		tracker.on_menu_opened()
		queue(NetProtocol.Cmd.PAUSE)

	## Гравець закрив меню («Продовжити»): RESUME, якщо меню не закрила RESUME напарника.
	func close_menu() -> void:
		menu_open = false
		if tracker.take_resume():
			queue(NetProtocol.Cmd.RESUME)

	func notices_of(kind: int) -> Array[Dictionary]:
		var out: Array[Dictionary] = []
		for n in notices:
			if int(n.notice) == kind:
				out.append(n)
		return out

	func applied_of(cmd: int) -> Array[Dictionary]:
		var out: Array[Dictionary] = []
		for a in applied:
			if int(a.cmd) == cmd:
				out.append(a)
		return out


func _init() -> void:
	_seq = RoomSequence.build(RoomPool.new())
	_test_pause_guest_resume_host()
	_test_restart_guest()
	_test_restart_from_pause(false)
	_test_restart_from_pause(true)
	_test_select_host()
	_test_next_room_both()
	_test_conflict_pause_pause()
	_test_conflict_restart_select()
	_test_conflict_pause_resume()
	_test_tracker_unit()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


# --- Двоє ПК ---

## Пара ПК: хост (легкий, слот 1) і гість (важкий, слот 0) у кімнаті start_room.
func _pair(seed_value: int, start_room: int = 1) -> Array[Peer]:
	var net := LoopbackTransport.create_pair(seed_value, LATENCY_MS, JITTER_MS, LOSS)
	var start := NetProtocol.decode(NetProtocol.encode_start(start_room, Lockstep.DEFAULT_INPUT_DELAY, Sim.LIGHT, Sim.HEAVY))
	var peers: Array[Peer] = []
	for i in 2:
		var p := Peer.new()
		p.name = "хост" if i == HOST else "гість"
		var role: int = start.host_role if i == HOST else start.guest_role
		p.lock = Lockstep.new(role, start.input_delay)
		p.flow = GameFlow.from_sequence(_seq, int(start.room_index))
		p.tracker.reset(role)
		p.net = net[i]
		p.gen = ScriptedInput.new(seed_value * 31 + role)
		p.phase_usec = 0 if i == HOST else PHASE_USEC
		peers.append(p)
	return peers


## Крокує обидва ПК, доки кожен не ступить frames кадрів. hook(peer_index, peer) викликається на кожному тіку ПК
## перед плануванням вводу (тут ПК «натискає кнопки»). Повертає false, якщо хтось завис.
func _run(peers: Array[Peer], frames: int, hook: Callable = Callable()) -> bool:
	var link: LoopbackTransport.Link = peers[0].net.link()
	var limit := frames * MAX_TICKS_PER_FRAME
	while peers[0].lock.current_frame < frames or peers[1].lock.current_frame < frames:
		var i := HOST if peers[HOST].next_tick_usec() <= peers[GUEST].next_tick_usec() else GUEST
		var p := peers[i]
		link.set_time_usec(p.next_tick_usec())
		_tick(i, p, hook, frames)
		if p.ticks > limit:
			_check(false, "%s завис на кадрі %d" % [p.name, p.lock.current_frame])
			return false
	return true


func _tick(i: int, p: Peer, hook: Callable, frames: int) -> void:
	p.ticks += 1
	for b in p.net.poll():
		p.lock.receive(b)
	if p.lock.current_frame >= frames:
		p.net.send(p.lock.make_input_packet(), false)
		return
	if hook.is_valid():
		hook.call(i, p)
	if p.lock.wants_local_input():
		var f := p.lock.local_next()
		var c: Dictionary = {"cmd": NetProtocol.Cmd.NONE, "arg": 0}
		if p.plan.has(f):
			c = {"cmd": p.plan[f][0], "arg": p.plan[f][1]}
			p.tracker.on_queued(int(c.cmd))
		elif not p.pending.is_empty():
			c = p.pending.pop_front()
		# Меню не рухає героя: поки воно відкрите — нейтральний ввід
		var inp: Dictionary = Sim.EMPTY_INPUT if p.menu_open else p.gen.input_for(f, p.flow.sim, p.role())
		p.lock.push_local(NetProtocol.quantize_input(inp), int(c.cmd), int(c.arg))
		if int(c.cmd) != NetProtocol.Cmd.NONE:
			p.scheduled.append({"frame": f, "cmd": int(c.cmd), "arg": int(c.arg)})
	p.net.send(p.lock.make_input_packet(), false)
	if not p.lock.can_advance():
		return
	var fr := p.lock.advance()
	var frame: int = fr.frame
	var res := p.flow.step_frame({"inputs": fr.inputs, "commands": fr.commands})
	for a: Dictionary in res.applied:
		var rec := a.duplicate()
		rec.frame = frame
		p.applied.append(rec)
	for n in p.tracker.on_applied(res.applied, p.menu_open):
		var rec := n.duplicate()
		rec.frame = frame
		p.notices.append(rec)
	if p.tracker.should_close_menu(p.menu_open, p.flow.paused):
		p.menu_open = false
		p.menu_closed_at.append(frame)
	p.hashes[frame] = p.flow.state_hash()
	p.rooms[frame] = p.flow.room_index
	p.paused[frame] = p.flow.paused
	p.ticks_sim[frame] = p.flow.sim.tick
	p.lock.record_hash(frame, p.hashes[frame])


## Спільні перевірки після сценарію: однаковий хеш, однаковий журнал застосованих команд, кожна команда — на кадрі,
## на який її запланував Lockstep, без розсинхрону.
func _check_common(peers: Array[Peer], what: String) -> void:
	var a := peers[HOST]
	var b := peers[GUEST]
	var same := true
	var common := 0
	for f: int in a.hashes:
		if b.hashes.has(f):
			common += 1
			if a.hashes[f] != b.hashes[f]:
				same = false
	_check(same and common > 0, "%s: хеш GameFlow однаковий на всіх %d спільних кадрах" % [what, common])
	_check(a.lock.desync_frame < 0 and b.lock.desync_frame < 0, "%s: розсинхрону немає" % what)
	var log_a := a.applied.map(func(x: Dictionary) -> String: return "%d:%d:%d:%d" % [x.frame, x.slot, x.cmd, x.arg])
	var log_b := b.applied.map(func(x: Dictionary) -> String: return "%d:%d:%d:%d" % [x.frame, x.slot, x.cmd, x.arg])
	_check(log_a == log_b, "%s: журнал застосованих команд однаковий (%s / %s)" % [what, str(log_a), str(log_b)])
	for p in peers:
		for s: Dictionary in p.scheduled:
			var hit := a.applied.any(func(x: Dictionary) -> bool:
				return int(x.frame) == int(s.frame) and int(x.slot) == p.role() and int(x.cmd) == int(s.cmd))
			_check(hit, "%s: команда %d від %s застосована на кадрі %d, на який її запланував Lockstep"
					% [what, s.cmd, p.name, s.frame])


# --- Сценарії ---

## Гість відкриває меню (PAUSE); хост бачить тост, відкриває своє меню й тисне «Продовжити» (RESUME); меню гостя
## закривається само, гість бачить тост, свою RESUME не шле.
func _test_pause_guest_resume_host() -> void:
	var peers := _pair(SEED)
	var host := peers[HOST]
	var guest := peers[GUEST]
	var state := {"host_opened_at": -1, "host_closed": false, "guest_opened": false}
	var hook := func(i: int, p: Peer) -> void:
		var f := p.lock.current_frame
		if i == GUEST and not state.guest_opened and f >= 100:
			p.open_menu()
			state.guest_opened = true
		# Хост «помітив» паузу напарника, за 20 кадрів відкрив меню, ще за 15 — «Продовжити»
		if i == HOST and state.host_opened_at < 0 and p.flow.paused and p.flow.pause_slot == guest.role() \
				and not p.notices_of(CommandTracker.Notice.PARTNER_PAUSED).is_empty() \
				and f >= int(p.notices_of(CommandTracker.Notice.PARTNER_PAUSED)[0].frame) + 20:
			p.open_menu()
			state.host_opened_at = f
		if i == HOST and state.host_opened_at >= 0 and not state.host_closed and f >= state.host_opened_at + 15:
			p.close_menu()
			state.host_closed = true
	_check(_run(peers, 400, hook), "пауза: обидва дійшли до кінця")
	_check_common(peers, "пауза гостя, продовження хоста")
	var pauses := host.applied_of(NetProtocol.Cmd.PAUSE)
	_check(pauses.size() == 2 and int(pauses[0].slot) == guest.role() and pauses[0].changed
			and not pauses[1].changed, "PAUSE гостя ставить паузу, PAUSE хоста (меню на паузі) нічого не міняє")
	var resumes := host.applied_of(NetProtocol.Cmd.RESUME)
	_check(resumes.size() == 1 and int(resumes[0].slot) == host.role() and resumes[0].changed,
			"рівно одна RESUME — від хоста (гість свою не шле)")
	if pauses.size() == 2 and resumes.size() == 1:
		var p0: int = pauses[0].frame
		var r0: int = resumes[0].frame
		var frozen := true
		for f in range(p0, r0):
			if host.ticks_sim[f] != host.ticks_sim[p0] or guest.ticks_sim[f] != guest.ticks_sim[p0] \
					or not host.paused[f] or not guest.paused[f]:
				frozen = false
		_check(frozen, "з кадру PAUSE до кадру RESUME Sim стоїть на обох ПК")
		_check(not host.paused[r0] and not guest.paused[r0], "RESUME знімає паузу на обох на тому самому кадрі")
		_check(guest.menu_closed_at == [r0], "меню гостя закрилось само на кадрі RESUME хоста (%s)" % str(guest.menu_closed_at))
	var hp := host.notices_of(CommandTracker.Notice.PARTNER_PAUSED)
	_check(hp.size() == 1 and pauses.size() > 0 and int(hp[0].frame) == int(pauses[0].frame),
			"хост бачить «Напарник поставив паузу» на кадрі PAUSE")
	_check(guest.notices_of(CommandTracker.Notice.PARTNER_PAUSED).is_empty(), "гість (сам поставив) тосту про паузу не бачить")
	_check(guest.notices_of(CommandTracker.Notice.PARTNER_RESUMED).size() == 1, "гість бачить «Напарник продовжив гру»")
	_check(host.notices_of(CommandTracker.Notice.PARTNER_RESUMED).is_empty(), "хост тосту про продовження не бачить")
	_check(host.notices_of(CommandTracker.Notice.OWN_RESUMED).size() == 1, "хост знає, що продовжив сам (зняти свій тост)")
	_check(not host.menu_open and not guest.menu_open, "наприкінці меню закриті в обох")
	_check(host.tracker.own_pause_in_flight == 0 and guest.tracker.own_pause_in_flight == 0, "своїх PAUSE у дорозі немає")
	_check(not guest.tracker.take_resume(), "гість не надсилає RESUME, коли його меню закрив напарник")


## Гість перезапускає кімнату (R): нова кімната на тому самому кадрі обох, тост — лише хосту.
func _test_restart_guest() -> void:
	var peers := _pair(SEED + 1)
	var state := {"sent": false}
	var hook := func(i: int, p: Peer) -> void:
		if i == GUEST and not state.sent and p.lock.current_frame >= 150:
			p.queue(NetProtocol.Cmd.RESTART)
			state.sent = true
	_check(_run(peers, 300, hook), "перезапуск: обидва дійшли до кінця")
	_check_common(peers, "перезапуск гостя")
	var r := peers[HOST].applied_of(NetProtocol.Cmd.RESTART)
	_check(r.size() == 1 and int(r[0].slot) == Sim.HEAVY, "RESTART застосовано раз, від гостя (важкий)")
	if r.size() == 1:
		var f: int = r[0].frame
		_check(peers[HOST].ticks_sim[f] == 1 and peers[GUEST].ticks_sim[f] == 1, "на кадрі RESTART обидві Sim почались заново")
	_check(peers[HOST].notices_of(CommandTracker.Notice.PARTNER_RESTARTED).size() == 1, "хост бачить «Напарник перезапустив кімнату»")
	_check(peers[GUEST].notices.is_empty(), "гість тостів про себе не бачить")


## Пункт паузи «Перезапустити кімнату» (гість): меню відкрите (PAUSE), пункт дає RESTART, меню закривається (RESUME) —
## саме в такому порядку, як у main.gd (RoomMenu дає "restart" і закривається; RESUME іде, коли меню перестає
## тримати гру). Кімната починається заново ще на паузі й рушає з RESUME; у хоста пауза не «залипає».
## host_menu_too — хост теж тримає своє меню відкритим: воно закривається само, своєї RESUME хост не шле.
func _test_restart_from_pause(host_menu_too: bool) -> void:
	var what := "перезапуск із паузи" + (", меню відкрите в обох" if host_menu_too else "")
	var peers := _pair(SEED + (11 if host_menu_too else 10))
	var host := peers[HOST]
	var guest := peers[GUEST]
	var state := {"step": 0, "at": 0, "host_opened": false}
	var hook := func(i: int, p: Peer) -> void:
		var f := p.lock.current_frame
		if i == HOST:
			if host_menu_too and not state.host_opened and p.flow.paused and f >= 120:
				p.open_menu()
				state.host_opened = true
			return
		if state.step == 0 and f >= 100:
			p.open_menu()
			state.step = 1
			state.at = f
		elif state.step == 1 and f >= state.at + 50:
			p.queue(NetProtocol.Cmd.RESTART)
			p.close_menu()
			state.step = 2
	_check(_run(peers, 400, hook), "%s: обидва дійшли до кінця" % what)
	_check_common(peers, what)
	var restarts := host.applied_of(NetProtocol.Cmd.RESTART)
	var resumes := host.applied_of(NetProtocol.Cmd.RESUME)
	_check(restarts.size() == 1 and int(restarts[0].slot) == guest.role(), "%s: RESTART застосовано раз, від гостя" % what)
	_check(resumes.size() == 1 and int(resumes[0].slot) == guest.role() and resumes[0].changed,
			"%s: рівно одна RESUME — від гостя (хост свою не шле)" % what)
	if restarts.size() == 1 and resumes.size() == 1:
		var fr: int = restarts[0].frame
		var fu: int = resumes[0].frame
		_check(fu > fr, "%s: порядок команд RESTART (кадр %d) → RESUME (кадр %d)" % [what, fr, fu])
		_check(host.paused[fr] and guest.paused[fr] and host.ticks_sim[fr] == 0 and guest.ticks_sim[fr] == 0,
				"%s: на кадрі RESTART кімната почалась заново на обох ПК і ще стоїть на паузі" % what)
		_check(not host.paused[fu] and not guest.paused[fu] and host.ticks_sim[fu] == 1 and guest.ticks_sim[fu] == 1,
				"%s: RESUME знімає паузу на обох на тому самому кадрі, нова кімната рушає" % what)
		var rn := host.notices_of(CommandTracker.Notice.PARTNER_RESTARTED)
		_check(rn.size() == 1 and int(rn[0].frame) == fr, "%s: хост бачить «Напарник перезапустив кімнату» на кадрі RESTART" % what)
		if host_menu_too:
			_check(host.menu_closed_at == [fu], "%s: меню хоста закрилось само на кадрі RESUME гостя (%s)" % [what, str(host.menu_closed_at)])
			_check(not host.tracker.take_resume(), "%s: хост свою RESUME після цього не шле" % what)
	_check(guest.notices_of(CommandTracker.Notice.PARTNER_RESTARTED).is_empty(), "%s: гість тосту про свій перезапуск не бачить" % what)
	_check(host.notices_of(CommandTracker.Notice.PARTNER_RESUMED).size() == 1, "%s: хост бачить, що гру продовжено" % what)
	_check(not host.flow.paused and not guest.flow.paused and not host.menu_open and not guest.menu_open,
			"%s: наприкінці гра йде в обох, меню закриті — пауза не «залипла»" % what)
	_check(host.tracker.own_pause_in_flight == 0 and guest.tracker.own_pause_in_flight == 0, "%s: своїх PAUSE у дорозі немає" % what)


## Хост обирає кімнату в меню: відкрив меню (PAUSE), обрав (SELECT_ROOM), меню закрилось (RESUME).
func _test_select_host() -> void:
	var peers := _pair(SEED + 2)
	var target := 3
	var state := {"step": 0, "at": 0}
	var hook := func(i: int, p: Peer) -> void:
		if i != HOST:
			return
		var f := p.lock.current_frame
		if state.step == 0 and f >= 80:
			p.open_menu()
			state.step = 1
			state.at = f
		elif state.step == 1 and f >= state.at + 30:
			p.queue(NetProtocol.Cmd.SELECT_ROOM, target)
			p.close_menu()
			state.step = 2
	_check(_run(peers, 300, hook), "вибір кімнати: обидва дійшли до кінця")
	_check_common(peers, "вибір кімнати хостом")
	var s := peers[GUEST].applied_of(NetProtocol.Cmd.SELECT_ROOM)
	_check(s.size() == 1 and int(s[0].arg) == target and int(s[0].slot) == Sim.LIGHT, "SELECT_ROOM від хоста (легкий)")
	if s.size() == 1:
		var f: int = s[0].frame
		_check(peers[HOST].rooms[f] == target and peers[GUEST].rooms[f] == target, "обидва в кімнаті %d з того самого кадру" % target)
	var gs := peers[GUEST].notices_of(CommandTracker.Notice.PARTNER_SELECTED_ROOM)
	_check(gs.size() == 1 and int(gs[0].room) == target, "гість бачить «Напарник обрав кімнату %d»" % (target + 1))
	_check(peers[GUEST].notices_of(CommandTracker.Notice.PARTNER_PAUSED).size() == 1
			and peers[GUEST].notices_of(CommandTracker.Notice.PARTNER_RESUMED).size() == 1,
			"гість бачив паузу й продовження хоста")
	_check(not peers[HOST].flow.paused and not peers[GUEST].flow.paused, "після вибору гра йде")


## NEXT_ROOM з обох боків у різних кадрах: кімната +1 на обох ПК на тому самому кадрі, двічі.
func _test_next_room_both() -> void:
	var peers := _pair(SEED + 3, 2)
	peers[GUEST].plan[120] = [NetProtocol.Cmd.NEXT_ROOM, 0]
	peers[HOST].plan[200] = [NetProtocol.Cmd.NEXT_ROOM, 0]
	_check(_run(peers, 300), "NEXT_ROOM: обидва дійшли до кінця")
	_check_common(peers, "NEXT_ROOM з обох боків")
	for p in peers:
		_check(p.rooms[119] == 2 and p.rooms[120] == 3 and p.rooms[199] == 3 and p.rooms[200] == 4,
				"%s: NEXT_ROOM гостя на кадрі 120 (→3), хоста на кадрі 200 (→4)" % p.name)


## Обидва відкривають меню в тому самому кадрі: пауза за слотом 0 (гість-важкий), тостів про паузу немає.
func _test_conflict_pause_pause() -> void:
	var peers := _pair(SEED + 4)
	var f := 140
	for p in peers:
		p.plan[f] = [NetProtocol.Cmd.PAUSE, 0]
	# Меню відкривається в момент натискання, тобто коли команда планується
	var hook := func(_i: int, p: Peer) -> void:
		if p.lock.wants_local_input() and p.lock.local_next() == f:
			p.menu_open = true
			p.tracker.on_menu_opened()
	_check(_run(peers, 220, hook), "конфлікт PAUSE/PAUSE: обидва дійшли до кінця")
	_check_common(peers, "PAUSE від обох на одному кадрі")
	var a := peers[HOST].applied_of(NetProtocol.Cmd.PAUSE)
	_check(a.size() == 2 and int(a[0].slot) == 0 and a[0].changed and int(a[1].slot) == 1 and not a[1].changed,
			"порядок за слотом: спершу слот 0 (ставить паузу), далі слот 1 (нічого не міняє)")
	for p in peers:
		_check(p.flow.paused and p.flow.pause_slot == 0, "%s: пауза за слотом 0" % p.name)
		_check(p.notices.is_empty(), "%s: обидва в меню — тостів немає" % p.name)
		_check(p.menu_open, "%s: меню лишається відкритим" % p.name)


## RESTART від гостя (слот 0) і SELECT_ROOM від хоста (слот 1) на одному кадрі: застосовуються обидві по черзі,
## кімната — з останньої (слот 1).
func _test_conflict_restart_select() -> void:
	var peers := _pair(SEED + 5)
	var f := 160
	peers[GUEST].plan[f] = [NetProtocol.Cmd.RESTART, 0]
	peers[HOST].plan[f] = [NetProtocol.Cmd.SELECT_ROOM, 4]
	_check(_run(peers, 240), "конфлікт RESTART/SELECT: обидва дійшли до кінця")
	_check_common(peers, "RESTART і SELECT_ROOM на одному кадрі")
	var a := peers[HOST].applied.filter(func(x: Dictionary) -> bool: return int(x.frame) == f)
	_check(a.size() == 2 and int(a[0].cmd) == NetProtocol.Cmd.RESTART and int(a[1].cmd) == NetProtocol.Cmd.SELECT_ROOM,
			"порядок: RESTART слота 0, далі SELECT_ROOM слота 1")
	for p in peers:
		_check(p.rooms[f] == 4 and p.ticks_sim[f] == 1, "%s: на кадрі %d — кімната 4 з нуля" % [p.name, f])
	_check(peers[HOST].notices_of(CommandTracker.Notice.PARTNER_RESTARTED).size() == 1, "хост бачить перезапуск гостя")
	_check(peers[GUEST].notices_of(CommandTracker.Notice.PARTNER_SELECTED_ROOM).size() == 1, "гість бачить вибір хоста")


## Хост (слот 1) поставив паузу; на одному кадрі гість (слот 0) відкриває меню (PAUSE), а хост тисне «Продовжити»
## (RESUME). За слотом RESUME останній: гра йде; меню гостя закривається само з тостом «Напарник продовжив гру».
func _test_conflict_pause_resume() -> void:
	var peers := _pair(SEED + 6)
	var host := peers[HOST]
	var guest := peers[GUEST]
	host.plan[100] = [NetProtocol.Cmd.PAUSE, 0]
	var f := 150
	guest.plan[f] = [NetProtocol.Cmd.PAUSE, 0]
	host.plan[f] = [NetProtocol.Cmd.RESUME, 0]
	var hook := func(i: int, p: Peer) -> void:
		# Меню відкривається й закривається в момент натискання, тобто коли команда планується
		if i == HOST and p.lock.wants_local_input() and p.lock.local_next() == 100:
			p.menu_open = true
			p.tracker.on_menu_opened()
		if i == GUEST and p.lock.wants_local_input() and p.lock.local_next() == f:
			p.menu_open = true
			p.tracker.on_menu_opened()
		if i == HOST and p.lock.wants_local_input() and p.lock.local_next() == f:
			p.menu_open = false
	_check(_run(peers, 240, hook), "конфлікт PAUSE/RESUME: обидва дійшли до кінця")
	_check_common(peers, "PAUSE гостя і RESUME хоста на одному кадрі")
	var a := host.applied.filter(func(x: Dictionary) -> bool: return int(x.frame) == f)
	_check(a.size() == 2 and int(a[0].cmd) == NetProtocol.Cmd.PAUSE and not a[0].changed
			and int(a[1].cmd) == NetProtocol.Cmd.RESUME and a[1].changed,
			"порядок: PAUSE слота 0 (гра вже на паузі — без змін), далі RESUME слота 1")
	for p in peers:
		_check(not p.paused[f] and p.ticks_sim[f] > p.ticks_sim[f - 1], "%s: з кадру %d гра йде" % [p.name, f])
	_check(guest.menu_closed_at == [f] and not guest.menu_open, "меню гостя закрилось на кадрі %d (%s)" % [f, str(guest.menu_closed_at)])
	_check(guest.notices_of(CommandTracker.Notice.PARTNER_PAUSED).size() == 1
			and guest.notices_of(CommandTracker.Notice.PARTNER_RESUMED).size() == 1,
			"гість бачив паузу хоста й «Напарник продовжив гру»")


# --- CommandTracker окремо ---

func _test_tracker_unit() -> void:
	var t := CommandTracker.new()
	t.reset(1)
	t.on_queued(NetProtocol.Cmd.PAUSE)
	t.on_queued(NetProtocol.Cmd.RESTART)
	_check(t.own_pause_in_flight == 1, "у дорозі рахуються лише свої PAUSE")
	_check(not t.should_close_menu(true, false), "своя PAUSE ще летить — меню не закриваємо, хоч гра не на паузі")
	var n := t.on_applied([{"slot": 1, "cmd": NetProtocol.Cmd.PAUSE, "arg": 0, "changed": true}], true)
	_check(n.is_empty() and t.own_pause_in_flight == 0, "своя PAUSE долетіла: без тосту, у дорозі нуль")
	_check(not t.should_close_menu(true, true), "гра на паузі — меню лишається")
	n = t.on_applied([{"slot": 0, "cmd": NetProtocol.Cmd.RESUME, "arg": 0, "changed": true}], true)
	_check(n.size() == 1 and int(n[0].notice) == CommandTracker.Notice.PARTNER_RESUMED, "RESUME напарника — тост")
	_check(t.should_close_menu(true, false), "гра йде, своїх PAUSE немає — меню закривається")
	_check(not t.take_resume(), "після такого закриття RESUME не шлемо")
	_check(t.take_resume(), "…але лише один раз")
	t.should_close_menu(true, false)
	t.on_menu_opened()
	_check(t.take_resume(), "меню знову відкрили — наступна RESUME справжня")
	n = t.on_applied([{"slot": 0, "cmd": NetProtocol.Cmd.PAUSE, "arg": 0, "changed": true}], true)
	_check(n.is_empty(), "PAUSE напарника при своєму відкритому меню — без тосту")
	n = t.on_applied([{"slot": 0, "cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": 9, "changed": false}], false)
	_check(n.is_empty(), "команда напарника без змін (чужий номер кімнати) — без тосту")
	# Локально: усі команди зі слота LOCAL_SLOT — свої, тостів немає ніколи
	var local := CommandTracker.new()
	local.reset(LocalFrameSource.LOCAL_SLOT)
	for cmd: int in [NetProtocol.Cmd.PAUSE, NetProtocol.Cmd.RESTART, NetProtocol.Cmd.SELECT_ROOM]:
		n = local.on_applied([{"slot": LocalFrameSource.LOCAL_SLOT, "cmd": cmd, "arg": 0, "changed": true}], false)
		_check(n.is_empty(), "локально команда %d тостів не дає" % cmd)
