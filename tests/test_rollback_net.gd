extends SceneTree
## Мережевий шар rollback (P7 крок 4, RollbackNet + NetSession протоколу v4): два повні стеки (NetSession + RollbackNet
## + RollbackSession + GameFlow) через LoopbackTransport (затримка, джитер, втрати, серії втрат, дублікати, режим реле
## поверх TCP) і LagTransport. Час змодельований, випадковість — RNG каналів із seed.
##
## Перевіряє: рукостискання START v4 (хост обирає затримку й ліміт передбачення, гість бере їх зі START, однаковий
## command_lead; невалідні параметри — BAD_START; старий протокол відхиляється); хеші підтверджених кадрів обох ПК
## однакові й дорівнюють еталону (один GameFlow з журналу вводу обох ПК); звірка хешів між ПК іде й не дає хибного
## розсинхрону; штучно зіпсований стан на одному ПК виявляють обидва з номером кадру; команди сесії від обох слотів
## застосовуються на F + command_lead рівно раз; ліміт передбачення без вводу напарника, «Чекаємо напарника» і
## відновлення після паузи мережі; валідація зламаних пакетів; порушення інваріантів RollbackSession (знімок поза
## кільцем, команди непідтвердженого кадру, кілька команд у кадрі) — явна помилка, а не мовчки далі; детермінізм.
##
## Запуск: tools/test.sh

const ScriptedInput := preload("res://tests/scripted_input.gd")
const F := preload("res://tests/solver_fixtures.gd")

const GODOT := "4.7.2.stable.official.test"
const DATA := 0x7070_1515
## Тік 60 Гц, мкс.
const TICK_USEC := 16667
## Кімнати сценаріїв: ящики, ліфт, канат, кільця.
const ROOM_A := "room.big_top.title"
const ROOM_B := "room.chasm.title"
const ROOM_C := "room.lift_strongman.title"
## Скільки кадрів має бути підтверджено на обох ПК у сценарії мережі.
const FRAMES := 900
## Межа тіків на кадр (захист від зависання).
const MAX_TICKS_PER_FRAME := 8
## Скільки тіків даємо на рукостискання до PLAYING (з автозатримкою START чекає 8 замірів RTT, ≈0,8 с).
const HANDSHAKE_TICKS := 600
## Серії втрат: раз на BURST_EVERY тіків усі ненадійні пакети губляться BURST_LEN тіків.
const BURST_EVERY := 240
const BURST_LEN := 12
## Скільки тіків після помилки на одному ПК даємо обом, щоб вийти в кінець сесії «розсинхрон» (5 с, удвічі менше за
## тайм-аут тиші NetSession: вихід має бути через BYE(DESYNC), а не через тайм-аут).
const END_DEADLINE_TICKS := 300
## Пауза мережі в тесті ліміту передбачення, тіків (2,5 с: довше за напис «Чекаємо», коротше за тайм-аут 10 с).
const OUTAGE_TICKS := 150

var failures := 0


## Один ПК: сесія, мережевий шар rollback, гра, свій генератор вводу, план команд і журнали.
class Peer:
	extends RefCounted
	var name := ""
	var session: NetSession
	var net: RollbackNet
	var flow: GameFlow
	var gen: RefCounted
	## Свій ввід за схемою: Callable(frame, sim) -> Dictionary; порожній — ScriptedInput.
	var input_fn := Callable()
	## Команди за своїм кадром вводу: кадр → [cmd, arg].
	var plan := {}
	var started := 0
	## Свої кадри, як пішли в мережу: кадр → {input, commands}.
	var log := {}
	## Хеші підтверджених кадрів: кадр → хеш.
	var hashes := {}
	var hash_next := 0
	## Застосовані команди кадру за першою симуляцією і за останньою: кадр → applied.
	var applied_first := {}
	var applied_final := {}
	var replay_mismatch := 0
	## Кадр із сигналу desync_detected (−1 — не було) і скільки разів сигнал прийшов.
	var desync_signal := -1
	var desync_signals := 0
	## Тіки, на яких показувався б напис «Чекаємо напарника…».
	var wait_ticks := 0

	func slot() -> int:
		return session.local_role

	func next_input(f: int) -> Dictionary:
		if input_fn.is_valid():
			return input_fn.call(f, flow.sim)
		return gen.input_for(f, flow.sim, slot())


func _init() -> void:
	_test_start_params()
	_test_bad_start()
	_test_old_protocol()
	_test_lag(ROOM_A, 60.0, 25.0, 9401, "60±25 мс, втрати й серії")
	_test_lag(ROOM_B, 230.0, 150.0, 9402, "230±150 мс, втрати й серії")
	_test_relay()
	_test_lag_transport()
	_test_commands()
	_test_desync()
	_test_desync_asymmetric()
	_test_fault_reaches_partner()
	_test_outage()
	_test_validation()
	_test_session_faults()
	_test_local_commands_fault()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


## GameFlow над кімнатами Rooms (без пулу), пісочниця — тестова арена.
func _flow(start_room: int) -> GameFlow:
	var loader := func(index: int) -> LevelData:
		return Rooms.load_room(index) if index < Rooms.count() else LevelData.test_level()
	return GameFlow.new(loader, Rooms.count(), start_room)


# --- Пара ПК ---

## Пара ПК над LoopbackTransport. cfg: room, seed, latency_ms, jitter_ms, loss, dup, relay (bool), lag_ms, lag_jitter_ms,
## lag_loss (LagTransport поверх кінців lag_sides, за замовчуванням обох: [0] — лише відправлення хоста), host_delay / guest_delay (конструктор NetSession), host_rollback /
## guest_rollback (use_rollback до START). Ролі: хост — легкий (слот 1), гість — важкий (слот 0).
## Повертає {peers, link}; сесії стартували в момент 0.
func _pair(cfg: Dictionary) -> Dictionary:
	var seed_value: int = cfg.get("seed", 9400)
	var ends := LoopbackTransport.create_pair(seed_value, cfg.get("latency_ms", 20.0), cfg.get("jitter_ms", 0.0),
			cfg.get("loss", 0.0))
	var link := ends[0].link()
	link.duplicate_chance = cfg.get("dup", 0.0)
	if cfg.get("relay", false):
		link.set_relay(1000.0, 3000.0, 200.0, 400.0)
	var transports: Array[NetTransport] = [ends[0], ends[1]]
	if cfg.has("lag_ms"):
		for i in cfg.get("lag_sides", [0, 1]):
			var lag := LagTransport.new(ends[i], cfg.lag_ms, cfg.get("lag_jitter_ms", 0.0), cfg.get("lag_loss", 0.0))
			lag.clock = link_clock.bind(link)
			lag.rng.seed = seed_value * 3 + i
			transports[i] = lag
	var host := NetSession.new(transports[0], true, GODOT, DATA, F.room_index(cfg.get("room", ROOM_A)),
			cfg.get("host_delay", NetSession.AUTO_INPUT_DELAY))
	host.use_rollback = cfg.get("host_rollback", true)
	var guest := NetSession.new(transports[1], false, GODOT, DATA, 0, cfg.get("guest_delay", NetSession.AUTO_INPUT_DELAY))
	guest.use_rollback = cfg.get("guest_rollback", false) # гість однаково бере режим зі START
	var peers: Array[Peer] = []
	var sessions: Array[NetSession] = [host, guest]
	for i in 2:
		var p := Peer.new()
		p.name = "хост" if i == 0 else "гість"
		p.session = sessions[i]
		p.gen = ScriptedInput.new(seed_value * 31 + i)
		peers.append(p)
		p.session.started.connect(_on_started.bind(p))
	host.start(link.now_usec)
	guest.start(link.now_usec)
	return {"peers": peers, "link": link}


static func link_clock(link: LoopbackTransport.Link) -> int:
	return link.now_usec


## Сигнал started: гра вантажить кімнату, у rollback — RollbackNet.begin(flow).
func _on_started(p: Peer) -> void:
	p.started += 1
	p.flow = _flow(p.session.room_index)
	if p.session.rollback != null:
		p.net = p.session.rollback
		p.net.begin(p.flow)
		p.net.desync_detected.connect(_on_desync.bind(p))


func _on_desync(frame: int, p: Peer) -> void:
	p.desync_signal = frame
	p.desync_signals += 1


## Вибір ролей і START: гість — важкий, хост — легкий. Повертає true, якщо обидва в PLAYING.
func _handshake(peers: Array[Peer], link: LoopbackTransport.Link) -> bool:
	var host := peers[0].session
	var guest := peers[1].session
	for t in HANDSHAKE_TICKS:
		link.advance_usec(TICK_USEC)
		host.update(link.now_usec)
		guest.update(link.now_usec)
		if guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
			guest.set_role_cursor(Sim.HEAVY)
			guest.confirm_role()
		if host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
			host.set_role_cursor(Sim.LIGHT)
			host.confirm_role()
		if host.is_playing() and guest.is_playing():
			return true
	return false


## Тік ПК: пакети (NetSession.update → RollbackNet.receive_message), свій ввід з командою з плану, advance, ефекти,
## хеші підтверджених кадрів, пакет напарнику. Так працюватиме джерело кадрів кроку 5.
func _tick(p: Peer, now: int) -> void:
	p.session.update(now)
	if p.net == null or not (p.session.state == NetSession.State.PLAYING
			or p.session.state == NetSession.State.STARTING):
		return
	var net := p.net
	if net.wants_local_input():
		var f := net.session.local_next()
		var c: Array = p.plan.get(f, [NetProtocol.Cmd.NONE, 0])
		var got := net.push_local(p.next_input(f), int(c[0]), int(c[1]))
		p.log[got] = net.session.local_frame(got)
	net.advance()
	for e in net.session.take_effects():
		var f: int = e.frame
		var applied: Array = e.result.applied
		if e.replay:
			if p.applied_first.has(f) and p.applied_first[f] != applied:
				p.replay_mismatch += 1
		else:
			p.applied_first[f] = applied
		p.applied_final[f] = applied
	while p.hash_next <= net.session.confirmed_frame():
		p.hashes[p.hash_next] = net.session.confirmed_hash(p.hash_next)
		p.hash_next += 1
	if net.waiting_for_partner(p.session.silence_usec()):
		p.wait_ticks += 1
	p.session.send_input(net.make_input_packet())


## Грає, доки обидва ПК не підтвердять frames кадрів. hook(t) — щотіку до кроків ПК (зміна мережі, псування стану);
## повертає false, щоб зупинити гру раніше. Повертає true, якщо дійшли без зависання й обриву сесії.
## expect_end — сесії мають закінчитися розсинхроном (End.DESYNC / PARTNER_DESYNC): тоді гра триває, доки не
## закінчаться обидві.
func _play(peers: Array[Peer], link: LoopbackTransport.Link, frames: int, what: String,
		hook: Callable = Callable(), expect_end: bool = false) -> bool:
	var limit := frames * MAX_TICKS_PER_FRAME
	var t := 0
	while _confirmed(peers[0]) < frames - 1 or _confirmed(peers[1]) < frames - 1:
		t += 1
		if t > limit:
			_check(false, "%s: гра зависла (підтверджено %d / %d)" % [what, _confirmed(peers[0]), _confirmed(peers[1])])
			return false
		link.advance_usec(TICK_USEC)
		if hook.is_valid() and not hook.call(t):
			return true
		# По черзі, хто перший у тіку, — щоб жоден ПК не мав сталої переваги
		for k in 2:
			_tick(peers[(t + k) % 2], link.now_usec)
		var ended := 0
		for p in peers:
			if p.session.state == NetSession.State.ENDED:
				ended += 1
				var desync_end := p.session.end_reason == NetSession.End.DESYNC \
						or p.session.end_reason == NetSession.End.PARTNER_DESYNC
				if not (expect_end and desync_end):
					_check(false, "%s: %s — сесія завершилась (%s)" % [what, p.name,
							NetSession.End.keys()[p.session.end_reason]])
					return false
		if expect_end and ended == 2:
			return true
	return true


func _confirmed(p: Peer) -> int:
	return p.net.session.confirmed_frame() if p.net != null and p.net.session != null else -1


## Розриває цикли peer → session → сигнал → Callable.bind(peer) (інакше витік об'єктів на виході).
func _release(peers: Array[Peer]) -> void:
	for p in peers:
		for c: Dictionary in p.session.started.get_connections():
			p.session.started.disconnect(c.callable)
		if p.net != null:
			for c: Dictionary in p.net.desync_detected.get_connections():
				p.net.desync_detected.disconnect(c.callable)
		p.net = null
		p.session = null


## Еталон: один GameFlow, ввід обох ПК із журналів, команди кадру F на кадрі F + command_lead. Порівнює хеші
## підтверджених кадрів обох ПК з еталоном на кожному кадрі 0..frames−1. Повертає застосовані команди еталона
## [{frame, slot, cmd, arg}].
func _check_reference(peers: Array[Peer], frames: int, what: String) -> Array[Dictionary]:
	var flow := _flow(peers[0].session.room_index)
	var lead := peers[0].net.session.command_lead
	var journal: Array[Dictionary] = []
	var bad := -1
	for f in frames:
		var inputs: Array = [{}, {}]
		for p in peers:
			inputs[p.slot()] = p.log[f].input if p.log.has(f) else NetProtocol.quantize_input({})
		var commands: Array[Dictionary] = []
		if f - lead >= 0:
			for slot in 2:
				for p in peers:
					if p.slot() == slot and p.log.has(f - lead):
						for c: Dictionary in p.log[f - lead].commands:
							commands.append({"slot": slot, "cmd": int(c.cmd), "arg": int(c.arg)})
		var res := flow.step_frame({"inputs": inputs, "commands": commands})
		for a: Dictionary in res.applied:
			journal.append({"frame": f, "slot": int(a.slot), "cmd": int(a.cmd), "arg": int(a.arg)})
		var h := flow.state_hash()
		if bad < 0 and (int(peers[0].hashes.get(f, 0)) != h or int(peers[1].hashes.get(f, 0)) != h):
			bad = f
	_check(bad < 0, "%s: хеш підтвердженого кадру %d не збігся з еталоном" % [what, bad])
	return journal


## Спільні перевірки чесного прогону: еталон, звірка між ПК іде, розсинхрону й помилок немає, відкати в межах ліміту.
func _check_clean(peers: Array[Peer], frames: int, what: String) -> void:
	_check_reference(peers, frames, what)
	for p in peers:
		var net := p.net
		_check(net.fault == RollbackNet.Fault.NONE and net.desync_frame < 0 and p.desync_signals == 0,
				"%s: %s — хибна помилка %s на кадрі %d" % [what, p.name, RollbackNet.Fault.keys()[net.fault], net.fault_frame])
		_check(net.last_checked_frame > frames - 120, "%s: %s — звірка хешів відстала (останній звірений кадр %d)" %
				[what, p.name, net.last_checked_frame])
		_check(net.session.max_depth <= net.max_prediction, "%s: %s — відкат глибший за ліміт" % [what, p.name])
		_check(p.replay_mismatch == 0, "%s: %s — команди в повторі інші" % [what, p.name])
		_check(net.packets_rejected == 0, "%s: %s — відкинуто %d пакетів" % [what, p.name, net.packets_rejected])


func _stats_line(what: String, peers: Array[Peer]) -> void:
	var parts: Array[String] = []
	for p in peers:
		var st := p.net.session.stats()
		parts.append("%s: відкатів %d, повторено %d, глибина ≤ %d, зупинок %d, пакетів %d (втрата %.1f%%, повторів %d), звірено до %d"
				% [p.name, st.rollbacks, st.replayed, st.max_depth, st.stalls, p.net.rx_seq.unique,
				p.net.packet_loss() * 100.0, p.net.rx_seq.duplicate, p.net.last_checked_frame])
	print("  %s — %s" % [what, "; ".join(parts)])


## Серії втрат ненадійного каналу: раз на BURST_EVERY тіків — BURST_LEN тіків без жодного пакета.
func _burst_hook(link: LoopbackTransport.Link, base_loss: float) -> Callable:
	return func(t: int) -> bool:
		link.loss = 1.0 if t % BURST_EVERY >= BURST_EVERY - BURST_LEN else base_loss
		return true


# --- 1. START v4 ---

## Хост обирає параметри rollback, гість бере їх зі START, хоч сам налаштований інакше; однаковий command_lead.
func _test_start_params() -> void:
	# Автозатримка хоста (20 мс в один бік → 1..2 кадри); гість налаштований на lockstep із затримкою 7
	var r := _pair({"seed": 9410, "latency_ms": 20.0, "guest_delay": 7, "guest_rollback": false})
	var peers: Array[Peer] = r.peers
	_check(_handshake(peers, r.link), "START v4: обидва в PLAYING")
	var host := peers[0].session
	var guest := peers[1].session
	_check(host.rollback != null and guest.rollback != null and host.lockstep == null and guest.lockstep == null,
			"START v4: обидва ПК у режимі rollback (гість — за START, не за своїм налаштуванням)")
	if host.rollback != null and guest.rollback != null:
		_check(host.input_delay >= NetSession.MIN_AUTO_ROLLBACK_DELAY and host.input_delay <= NetSession.MAX_AUTO_ROLLBACK_DELAY,
				"START v4: автозатримка rollback у межах 1..2 (%d)" % host.input_delay)
		_check(guest.input_delay == host.input_delay and guest.max_prediction == host.max_prediction
				and host.max_prediction == RollbackSession.MAX_PREDICTION, "START v4: гість узяв затримку й ліміт хоста")
		var a := host.rollback.session
		var b := guest.rollback.session
		_check(a.input_delay == b.input_delay and a.max_prediction == b.max_prediction and a.command_lead == b.command_lead
				and a.command_lead == host.max_prediction + 1, "START v4: однакові input_delay, max_prediction, command_lead")
		_check(a.local_slot == Sim.LIGHT and b.local_slot == Sim.HEAVY, "START v4: слоти за ролями")
	_release(peers)
	# Ручна затримка хоста 1 (гість просить 5): гість бере 1
	r = _pair({"seed": 9411, "host_delay": 1, "guest_delay": 5})
	peers = r.peers
	_check(_handshake(peers, r.link), "START v4 (ручна затримка): обидва в PLAYING")
	_check(peers[1].session.rollback != null and peers[1].session.rollback.input_delay == 1
			and peers[0].session.rollback.input_delay == 1, "START v4: ручна затримка хоста дійшла до гостя")
	_release(peers)
	# Затримка 0 (ручна, лише через поле: у конструкторі 0 — це «авто»): перший пакет — лише після першого свого кадру
	r = _pair({"seed": 9413, "latency_ms": 30.0, "jitter_ms": 10.0, "loss": 0.05})
	peers = r.peers
	peers[0].session.auto_input_delay = false
	peers[0].session.input_delay = 0
	_check(_handshake(peers, r.link), "START v4 (затримка 0): обидва в PLAYING")
	if peers[1].net != null and peers[1].net.input_delay == 0 and _play(peers, r.link, 400, "затримка 0"):
		_check_clean(peers, 400, "затримка 0")
		_stats_line("затримка 0", peers)
	else:
		_check(false, "START v4 (затримка 0): гість не отримав затримку 0")
	_release(peers)
	# Хост у lockstep, гість хотів rollback: обидва lockstep, як вирішив хост
	r = _pair({"seed": 9412, "host_rollback": false, "guest_rollback": true})
	peers = r.peers
	_check(_handshake(peers, r.link), "START v4 (lockstep): обидва в PLAYING")
	_check(peers[0].session.lockstep != null and peers[1].session.lockstep != null and peers[1].session.rollback == null
			and peers[1].session.max_prediction == 0, "START v4: max_prediction 0 — lockstep на обох")
	_release(peers)


## Фальшивий хост шле гостю START із заданими параметрами; повертає стан гостя після кількох тіків.
func _guest_after_start(start: PackedByteArray) -> NetSession:
	var ends := LoopbackTransport.create_pair(9420)
	var guest := NetSession.new(ends[1], false, GODOT, DATA)
	guest.start(0)
	ends[0].send(NetProtocol.encode_welcome(), true)
	guest.update(TICK_USEC)
	ends[0].send(start, true)
	guest.update(2 * TICK_USEC)
	return guest


func _test_bad_start() -> void:
	var cases := [
		# [затримка, ліміт передбачення, чи приймається, опис]
		[2, 8, true, "rollback 2/8"],
		[0, 8, true, "rollback, затримка 0"],
		[RollbackNet.MAX_INPUT_DELAY, RollbackNet.MAX_PREDICTION_LIMIT, true, "rollback на межах"],
		[2, RollbackNet.MAX_PREDICTION_LIMIT + 1, false, "ліміт передбачення понад межу"],
		[2, 255, false, "ліміт передбачення 255"],
		[RollbackNet.MAX_INPUT_DELAY + 1, 8, false, "затримка rollback понад межу"],
		[0, 0, false, "lockstep із затримкою 0"],
		[4, 0, true, "lockstep 4"],
	]
	for c: Array in cases:
		var guest := _guest_after_start(NetProtocol.encode_start(1, c[0], Sim.HEAVY, Sim.LIGHT, c[1]))
		if c[2]:
			_check(guest.state == NetSession.State.STARTING or guest.state == NetSession.State.PLAYING,
					"START %s: гість мав прийняти (стан %s)" % [c[3], NetSession.State.keys()[guest.state]])
			_check(guest.input_delay == c[0] and guest.max_prediction == c[1]
					and (guest.rollback != null) == (int(c[1]) > 0), "START %s: параметри хоста" % c[3])
		else:
			_check(guest.state == NetSession.State.ENDED and guest.end_reason == NetSession.End.BAD_START
					and guest.rollback == null and guest.lockstep == null, "START %s: має бути BAD_START" % c[3])


## Несумісна версія: HELLO версії 3 → REJECT(PROTOCOL); START версії 3 гість v4 не розбирає (лишається в ROLES).
func _test_old_protocol() -> void:
	var ends := LoopbackTransport.create_pair(9430)
	var host := NetSession.new(ends[0], true, GODOT, DATA)
	host.use_rollback = true
	host.start(0)
	var hello := NetProtocol.encode_hello(GODOT, DATA)
	hello[2] = 3
	ends[1].send(hello, true)
	host.update(TICK_USEC)
	var got := ends[1].poll()
	var msg := NetProtocol.decode(got[0]) if got.size() == 1 else {}
	_check(not msg.is_empty() and msg.type == NetProtocol.Msg.REJECT and msg.reason == NetProtocol.Reject.PROTOCOL,
			"HELLO v3 → REJECT(PROTOCOL)")
	_check(host.state == NetSession.State.ENDED and host.rollback == null, "хост v4 не почав гру з v3")
	var v3 := NetProtocol.encode_start(1, 4, Sim.HEAVY, Sim.LIGHT)
	v3.resize(v3.size() - 1)
	v3[2] = 3
	var guest := _guest_after_start(v3)
	_check(guest.state == NetSession.State.ROLES and guest.lockstep == null and guest.rollback == null,
			"START v3 гість v4 відкидає (стан %s)" % NetSession.State.keys()[guest.state])


# --- 2. Мережа ---

func _lag_cfg(room: String, latency: float, jitter: float, seed_value: int) -> Dictionary:
	return {"room": room, "seed": seed_value, "latency_ms": latency, "jitter_ms": jitter, "loss": 0.05, "dup": 0.05}


## Затримка, джитер, втрати 5%, дублікати й серії втрат.
func _test_lag(room: String, latency: float, jitter: float, seed_value: int, what: String) -> void:
	var r := _pair(_lag_cfg(room, latency, jitter, seed_value))
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		return
	if _play(peers, r.link, FRAMES, what, _burst_hook(r.link, 0.05)):
		_check_clean(peers, FRAMES, what)
		_check(peers[0].net.session.rollbacks + peers[1].net.session.rollbacks > 0, "%s: жодного відкату" % what)
		_stats_line(what, peers)
	_release(peers)


## Реле поверх TCP (як Tailscale DERP): по порядку, без втрат, сплески затримки 200–400 мс раз на 1–3 с.
func _test_relay() -> void:
	var what := "реле 85±30 мс, сплески"
	var r := _pair({"room": ROOM_A, "seed": 9403, "latency_ms": 85.0, "jitter_ms": 30.0, "relay": true})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		return
	if _play(peers, r.link, FRAMES, what):
		_check_clean(peers, FRAMES, what)
		_check((r.link as LoopbackTransport.Link).spikes > 0, "%s: сплесків не було" % what)
		_stats_line(what, peers)
	_release(peers)


## LagTransport поверх кінців (як CLI --lag/--jitter/--loss): 40±15 мс і втрата 10% на кожному ПК поверх 15 мс каналу.
func _test_lag_transport() -> void:
	var what := "LagTransport 40±15 мс, 10%"
	var r := _pair({"room": ROOM_B, "seed": 9404, "latency_ms": 15.0, "lag_ms": 40.0, "lag_jitter_ms": 15.0,
			"lag_loss": 0.1})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		return
	if _play(peers, r.link, FRAMES, what):
		_check_clean(peers, FRAMES, what)
		_check(peers[0].net.packet_loss() > 0.03, "%s: втрати не видно (%.3f)" % [what, peers[0].net.packet_loss()])
		_stats_line(what, peers)
	_release(peers)


# --- 3. Команди сесії ---

## Команди обох слотів, зокрема в тому самому кадрі: кожна рівно раз на F + command_lead на обох ПК, як в еталоні.
func _test_commands() -> void:
	var what := "команди"
	var c := NetProtocol.Cmd
	var room := F.room_index(ROOM_C)
	var other := F.room_index(ROOM_A)
	var r := _pair(_lag_cfg(ROOM_C, 60.0, 25.0, 9405))
	var peers: Array[Peer] = r.peers
	# ПК 0 (хост) — слот 1, ПК 1 (гість) — слот 0
	peers[0].plan = {160: [c.RESUME, 0], 220: [c.SELECT_ROOM, other], 300: [c.RESTART, 0], 450: [c.PAUSE, 0],
			700: [c.SELECT_ROOM, room]}
	peers[1].plan = {100: [c.PAUSE, 0], 220: [c.RESTART, 0], 400: [c.SELECT_ROOM, room], 450: [c.RESUME, 0],
			500: [c.RESUME, 0], 800: [c.RESTART, 0]}
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		return
	if not _play(peers, r.link, FRAMES, what, _burst_hook(r.link, 0.05)):
		_release(peers)
		return
	_check_clean(peers, FRAMES, what)
	var ref := _check_reference(peers, FRAMES, what)
	var lead := peers[0].net.session.command_lead
	var expected: Array[Dictionary] = []
	for f in FRAMES:
		for slot in 2:
			var plan: Dictionary = peers[1].plan if slot == Sim.HEAVY else peers[0].plan
			if plan.has(f - lead):
				var pc: Array = plan[f - lead]
				expected.append({"frame": f, "slot": slot, "cmd": int(pc[0]), "arg": int(pc[1])})
	_check(ref == expected, "%s: еталон застосував не той журнал" % what)
	for p in peers:
		var j: Array[Dictionary] = []
		for f in FRAMES:
			for a: Dictionary in p.applied_final.get(f, []):
				j.append({"frame": f, "slot": int(a.slot), "cmd": int(a.cmd), "arg": int(a.arg)})
		_check(j == expected, "%s: %s застосував команди не на F + lead або не рівно раз (%d / %d)" % [what, p.name,
				j.size(), expected.size()])
	_stats_line(what, peers)
	_release(peers)


# --- 4. Розсинхрон і помилки ---

## Стан ПК p зіпсовано на кадрі, коли все підтверджено (відкат його не «полікує»): зсув героя. Повертає кадр, після
## якого зіпсовано, або −1, якщо момент ще не настав.
func _corrupt_when_confirmed(p: Peer) -> int:
	var s := p.net.session
	if s.current_frame < 300 or s.confirmed_frame() != s.current_frame - 1:
		return -1
	p.flow.sim.players[0].x += 2.0
	return s.current_frame - 1


## Помилка на ПК victim (action(victim) → кадр дії або −1, поки не час): обидва ПК мають вийти з гри в кінець сесії
## «розсинхрон» (End.DESYNC у того, хто виявив, End.PARTNER_DESYNC — у напарника, якщо він не виявив сам) не пізніше
## ніж через END_DEADLINE_TICKS — без вічного «Чекаємо напарника». Повертає {peers, at, ok}.
func _run_fault(cfg: Dictionary, victim_index: int, action: Callable, what: String) -> Dictionary:
	var r := _pair(cfg)
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		return {"peers": peers, "at": -1, "ok": false}
	var victim := peers[victim_index]
	var at := [-1]
	var after := [0]
	var hook := func(_t: int) -> bool:
		if at[0] < 0:
			at[0] = action.call(victim)
			if at[0] >= 0:
				for p in peers:
					_check(p.net.fault == RollbackNet.Fault.NONE, "%s: %s — хибна помилка до дії" % [what, p.name])
			return true
		after[0] += 1
		return after[0] <= END_DEADLINE_TICKS
	_play(peers, r.link, 4000, what, hook, true)
	_check(at[0] >= 0, "%s: не настав момент для дії" % what)
	for p in peers:
		var reason := p.session.end_reason
		_check(p.session.state == NetSession.State.ENDED and (reason == NetSession.End.DESYNC
				or reason == NetSession.End.PARTNER_DESYNC), "%s: %s не вийшов у розсинхрон за %d тіків (стан %s, причина %s, «Чекаємо» %d тіків)"
				% [what, p.name, END_DEADLINE_TICKS, NetSession.State.keys()[p.session.state], NetSession.End.keys()[reason],
				p.wait_ticks])
		_check((reason == NetSession.End.DESYNC) == (p.net.fault != RollbackNet.Fault.NONE),
				"%s: %s — End.DESYNC лише в того, хто сам виявив помилку" % [what, p.name])
		_check(p.net.fault == RollbackNet.Fault.NONE or (not p.net.advance() and p.net.make_input_packet().is_empty()
				and (p.net.fault != RollbackNet.Fault.SESSION or (p.net.session.confirmed_frame() == -1
				and p.net.session.confirmed_hash(0) == 0))), "%s: %s — після помилки сесія стоїть і не віддає хешів" % [what, p.name])
	print("  %s: дія на кадрі %d, кінець через %d тіків (%s: %s / %s: %s)" % [what, at[0], after[0], peers[0].name,
			NetSession.End.keys()[peers[0].session.end_reason], peers[1].name, NetSession.End.keys()[peers[1].session.end_reason]])
	return {"peers": peers, "at": at[0], "ok": true}


## Зіпсований стан на одному ПК: розсинхрон виявляється з номером кадру, обидва ПК виходять у кінець сесії.
func _test_desync() -> void:
	var what := "розсинхрон"
	var res := _run_fault({"room": ROOM_A, "seed": 9406, "latency_ms": 25.0, "jitter_ms": 5.0}, 0,
			_corrupt_when_confirmed, what)
	var peers: Array[Peer] = res.peers
	var at: int = res.at
	if res.ok:
		var detected := 0
		for p in peers:
			var net := p.net
			_check(net.last_checked_frame <= at, "%s: %s звірив кадр після псування як рівний" % [what, p.name])
			if net.fault == RollbackNet.Fault.NONE:
				continue
			detected += 1
			_check(net.fault == RollbackNet.Fault.DESYNC and p.desync_signals == 1 and p.desync_signal == net.desync_frame
					and net.fault_frame == net.desync_frame and net.desync_frame > at and net.desync_frame <= at + 30,
					"%s: %s — кадр розсинхрону %d (зіпсовано після %d)" % [what, p.name, net.desync_frame, at])
		_check(detected >= 1, "%s: розсинхрон не виявив ніхто" % what)
	_release(peers)


## Асиметричний канал (20 мс в один бік, ≈300 мс в інший; затримка вводу 10, тож ПК зі швидким вхідним каналом має
## усе підтверджене): псування на ньому. Він виявляє розбіжність швидко й замовкає — напарник, можливо, не отримав
## жодного розбіжного хешу, але дізнається з BYE(DESYNC) і теж виходить, а не стоїть вічно на «Чекаємо напарника».
func _test_desync_asymmetric() -> void:
	var cases := [[9440, 0], [9441, 1], [9442, 0]] # [seed, повільно відправляє: 0 — хост, 1 — гість]
	for c: Array in cases:
		var slow: int = c[1]
		var what := "асиметричний розсинхрон (seed %d, повільний — %s)" % [c[0], "хост" if slow == 0 else "гість"]
		var cfg := {"room": ROOM_B, "seed": c[0], "latency_ms": 20.0, "jitter_ms": 5.0, "lag_ms": 280.0,
				"lag_jitter_ms": 20.0, "lag_sides": [slow], "host_delay": RollbackNet.MAX_INPUT_DELAY}
		# Хто повільно відправляє, той швидко отримує: у нього все підтверджено — його й псуємо. Одразу після псування
		# його ненадійні пакети в повільний бік губляться всі: напарник гарантовано не отримає жодного розбіжного хешу
		# (як у випадку «виявив на стрибку confirmed_frame і замовк»), а BYE іде надійним каналом
		var corrupt_and_mute := func(p: Peer) -> int:
			var f := _corrupt_when_confirmed(p)
			if f >= 0:
				(p.session.transport as LagTransport).loss = 1.0
			return f
		var res := _run_fault(cfg, slow, corrupt_and_mute, what)
		if res.ok:
			var victim: Peer = res.peers[slow]
			var partner: Peer = res.peers[1 - slow]
			_check(victim.net.fault == RollbackNet.Fault.DESYNC and victim.session.end_reason == NetSession.End.DESYNC
					and partner.net.fault == RollbackNet.Fault.NONE
					and partner.session.end_reason == NetSession.End.PARTNER_DESYNC,
					"%s: зіпсований ПК виявив сам, напарник дізнався лише з BYE(DESYNC)" % what)
		_release(res.peers)


## Порушення інваріанту RollbackSession (тут — штучно зламаний command_lead) і кілька команд у кадрі на одному ПК:
## напарник дізнається з BYE(DESYNC) і теж виходить.
func _test_fault_reaches_partner() -> void:
	var cfg := {"room": ROOM_A, "seed": 9450, "latency_ms": 60.0, "jitter_ms": 20.0}
	var broken_lead := func(p: Peer) -> int:
		if p.net.session.current_frame < 200:
			return -1
		p.net.session.command_lead = 0 # тепер будь-який передбачений кадр бере команди непідтвердженого
		return p.net.session.current_frame
	var res := _run_fault(cfg, 1, broken_lead, "помилка сесії в гостя")
	if res.ok:
		var g: Peer = res.peers[1]
		_check(g.net.fault == RollbackNet.Fault.SESSION and g.net.session_fault == RollbackSession.Fault.UNCONFIRMED_COMMANDS
				and (res.peers[0] as Peer).session.end_reason == NetSession.End.PARTNER_DESYNC,
				"помилка сесії в гостя: гість SESSION, хост — PARTNER_DESYNC")
	_release(res.peers)
	cfg.seed = 9451
	var two_cmds := func(p: Peer) -> int:
		if p.net.session.current_frame < 200 or not p.net.wants_local_input():
			return -1
		var cmds: Array = [{"cmd": NetProtocol.Cmd.PAUSE}, {"cmd": NetProtocol.Cmd.RESUME}]
		return p.net.session.add_local_input({}, cmds)
	res = _run_fault(cfg, 0, two_cmds, "дві команди в кадрі хоста")
	if res.ok:
		var h: Peer = res.peers[0]
		_check(h.net.fault == RollbackNet.Fault.LOCAL_COMMANDS and h.net.fault_frame == res.at
				and (res.peers[1] as Peer).session.end_reason == NetSession.End.PARTNER_DESYNC,
				"дві команди в кадрі хоста: хост LOCAL_COMMANDS, гість — PARTNER_DESYNC")
	_release(res.peers)


# --- 5. Ліміт передбачення і пауза мережі ---

## Ненадійний канал мовчить OUTAGE_TICKS тіків: обидва ПК доходять до ліміту передбачення й стоять, показують
## «Чекаємо напарника» (не раніше ніж за ~1 с), сесія не рветься; після відновлення — наздоганяють, хеші як в еталоні.
func _test_outage() -> void:
	var what := "пауза мережі"
	var r := _pair({"room": ROOM_B, "seed": 9407, "latency_ms": 20.0, "jitter_ms": 5.0})
	var peers: Array[Peer] = r.peers
	var link: LoopbackTransport.Link = r.link
	if not _handshake(peers, link):
		_check(false, "%s: рукостискання" % what)
		return
	var outage_from := [-1]
	var checked := [false]
	var hook := func(t: int) -> bool:
		if outage_from[0] < 0 and _confirmed(peers[0]) >= 300:
			outage_from[0] = t
			link.loss = 1.0
			for p in peers:
				_check(p.wait_ticks == 0, "%s: %s — напис очікування до паузи" % [what, p.name])
		if outage_from[0] >= 0 and not checked[0] and t == outage_from[0] + OUTAGE_TICKS:
			checked[0] = true
			link.loss = 0.0
			for p in peers:
				var s := p.net.session
				_check(s.current_frame - 1 == s.remote_confirmed() + s.max_prediction,
						"%s: %s — зупинка не на межі передбачення (кадр %d, підтверджено %d)" % [what, p.name,
						s.current_frame - 1, s.remote_confirmed()])
				_check(p.net.stall_ticks > OUTAGE_TICKS - 30, "%s: %s — мало тіків зупинки (%d)" % [what, p.name,
						p.net.stall_ticks])
				# Напис — не раніше ніж через ~1 с зупинки, і далі до кінця паузи
				var expect := OUTAGE_TICKS - RollbackNet.WAIT_NOTICE_TICKS - s.max_prediction - 10
				_check(p.wait_ticks >= expect and p.wait_ticks <= OUTAGE_TICKS - RollbackNet.WAIT_NOTICE_TICKS + 5,
						"%s: %s — «Чекаємо напарника» %d тіків (очікувалось %d..%d)" % [what, p.name, p.wait_ticks, expect,
						OUTAGE_TICKS - RollbackNet.WAIT_NOTICE_TICKS + 5])
				_check(p.net.waiting_for_partner(p.session.silence_usec()), "%s: %s — напису немає наприкінці паузи" %
						[what, p.name])
				_check(p.session.state == NetSession.State.PLAYING, "%s: %s — сесія порвалась" % [what, p.name])
		return true
	if _play(peers, link, FRAMES, what, hook):
		_check(checked[0], "%s: паузу не перевірено" % what)
		_check_clean(peers, FRAMES, what)
		for p in peers:
			_check(not p.net.waiting_for_partner(p.session.silence_usec()), "%s: %s — напис лишився після відновлення" %
					[what, p.name])
		_stats_line(what, peers)
	_release(peers)


# --- 6. Валідація вхідного ---

## RollbackNet напряму: невідома команда, кадри поза вікном, зламаний ack і хеш далекого кадру — без наслідків.
## Через NetSession: сміттєві байти рахуються як відкинуті.
func _test_validation() -> void:
	var net := RollbackNet.new(Sim.LIGHT, 2, 8)
	_check(net.make_input_packet().is_empty(), "валідація: до begin() пакета немає")
	net.begin(_flow(F.room_index(ROOM_A)))
	for t in 5:
		net.push_local({"move_x": 1.0})
		net.advance()
	var s := net.session
	var base := s.remote_confirmed()
	var frames: Array[Dictionary] = [NetProtocol.make_frame({"jump": true}, 9, 0)]
	net.receive_message(NetProtocol.decode(NetProtocol.encode_input(base + 1, frames)))
	_check(net.packets_rejected == 1 and s.remote_confirmed() == base, "валідація: пакет із невідомою командою відкинуто")
	frames = [NetProtocol.make_frame({"jump": true})]
	net.receive_message(NetProtocol.decode(NetProtocol.encode_input(1 << 30, frames, NetProtocol.NO_FRAME, 1 << 30, 77)))
	_check(s.remote_confirmed() == base and net._remote_hashes.is_empty() and net._remote_max == net.input_delay - 1
			and net.packets_rejected == 1, "валідація: далекі кадр і хеш не прийнято")
	# Ack на кадр, якого ми ще не запланували: пакет відкидається цілком, _acked не рухається (інакше перевідправку
	# непідтверджених кадрів вимкнено б назавжди)
	var acked := net._acked
	net.receive_message(NetProtocol.decode(NetProtocol.encode_input(base + 1, frames, s.local_next())))
	_check(net.packets_rejected == 2 and net._acked == acked and s.remote_confirmed() == base,
			"валідація: ack далі за свій останній кадр — пакет відкинуто")
	net.receive_message(NetProtocol.decode(NetProtocol.encode_input(base + 1, frames, 0xFFFF_FFF0)))
	_check(net.packets_rejected == 3 and net._acked == acked, "валідація: сміттєвий ack 0xFFFFFFF0 відкинуто")
	var pkt := NetProtocol.decode(net.make_input_packet())
	_check(not pkt.is_empty() and int(pkt.from_frame) == acked + 1 and int(pkt.from_frame) + (pkt.frames as Array).size()
			== s.local_next(), "валідація: після зламаних ack пакет і далі несе всі непідтверджені кадри")
	net.receive_message(NetProtocol.decode(NetProtocol.encode_input(base + 1, frames, s.local_next() - 1)))
	_check(net.packets_rejected == 3 and net._acked == s.local_next() - 1 and s.remote_confirmed() == base + 1,
			"валідація: межовий ack (останній свій кадр) приймається")
	_check(net.local_frame_advantage(0.0) > -20 and net.local_frame_advantage(0.0) < 20,
			"валідація: перевага кадрів не зламана далеким кадром (%d)" % net.local_frame_advantage(0.0))
	_check(net.fault == RollbackNet.Fault.NONE, "валідація: зламані пакети — не помилка сесії")
	# Через повний стек: сміття на ненадійному каналі посеред гри
	var r := _pair({"room": ROOM_A, "seed": 9408, "latency_ms": 10.0})
	var peers: Array[Peer] = r.peers
	if _handshake(peers, r.link):
		var ends_hook := func(t: int) -> bool:
			if t == 30:
				(peers[0].session.transport as LoopbackTransport).send(PackedByteArray([0x44, 0x55, 4, 6, 1, 2]), false)
				(peers[0].session.transport as LoopbackTransport).send(PackedByteArray([1, 2, 3]), false)
			return t < 120
		_play(peers, r.link, FRAMES, "валідація", ends_hook)
		_check(peers[1].net.packets_rejected == 2 and peers[1].net.fault == RollbackNet.Fault.NONE,
				"валідація: сміття від напарника відкинуто й пораховано (%d)" % peers[1].net.packets_rejected)
	_release(peers)


# --- 7. Порушення інваріантів ---

## Сесія ахід: нейтральний підтверджений ввід напарника до кадру known і симуляція до межі передбачення.
func _session_ahead(known: int) -> RollbackSession:
	var s := RollbackSession.new(_flow(F.room_index(ROOM_A)), Sim.LIGHT)
	for f in range(s.input_delay, known + 1):
		s.add_remote_input(f, {})
	for t in known + s.max_prediction + 1:
		if s.wants_local_input():
			s.add_local_input({"move_x": 1.0})
		s.advance()
	return s


## Знімок кадру відкату зник (штучно) і команди непідтвердженого кадру (штучно зламаний ліміт передбачення) — явна
## помилка сесії, advance() стоїть; через RollbackNet — Fault.SESSION.
func _test_session_faults() -> void:
	print("  (далі очікувані ERROR про порушення інваріантів RollbackSession)")
	var s := _session_ahead(5)
	s._snap_frames.fill(-1)
	s.add_remote_input(6, {"move_x": -1.0})
	var frame := s.current_frame
	_check(not s.advance() and s.fault == RollbackSession.Fault.SNAPSHOT_LOST and s.fault_frame == 6,
			"інваріант: знімок поза кільцем — помилка SNAPSHOT_LOST на кадрі 6")
	_check(not s.advance() and s.current_frame == frame, "інваріант: після помилки сесія стоїть")
	# Ліміт передбачення ≥ command_lead: кадр f − command_lead ще не підтверджено
	var u := RollbackSession.new(_flow(F.room_index(ROOM_A)), Sim.HEAVY)
	u.max_prediction = u.command_lead + 2
	for t in 30:
		if u.wants_local_input():
			u.add_local_input({})
		u.advance()
	_check(u.fault == RollbackSession.Fault.UNCONFIRMED_COMMANDS and u.fault_frame == u.remote_confirmed() + 1
			and u.current_frame == u.remote_confirmed() + u.command_lead + 1,
			"інваріант: команди непідтвердженого кадру — помилка UNCONFIRMED_COMMANDS (кадр %d, поточний %d)" %
			[u.fault_frame, u.current_frame])
	# Через RollbackNet
	var net := RollbackNet.new(Sim.LIGHT)
	net.begin(_flow(F.room_index(ROOM_A)))
	var fails: Array = []
	net.failed.connect(func(kind: int, f: int) -> void: fails.append([kind, f]))
	for f in range(net.input_delay, 6):
		net.session.add_remote_input(f, {})
	for t in 6 + net.max_prediction + 1:
		net.push_local({"move_x": 1.0})
		net.advance()
	net.session._snap_frames.fill(-1)
	net.session.add_remote_input(6, {"move_x": -1.0})
	_check(not net.advance() and net.fault == RollbackNet.Fault.SESSION
			and net.session_fault == RollbackSession.Fault.SNAPSHOT_LOST and net.fault_frame == 6
			and fails == [[RollbackNet.Fault.SESSION, 6]], "інваріант: RollbackNet показує помилку сесії (%s)" % str(fails))
	_check(net.make_input_packet().is_empty() and not net.wants_local_input(), "інваріант: після помилки пакетів немає")


## Кілька команд у кадрі (подано в RollbackSession напряму, повз push_local) — протокол несе одну: Fault.LOCAL_COMMANDS
## замість тихої втрати; push_local обрізає аргумент до u16 і відкидає невідому команду.
func _test_local_commands_fault() -> void:
	var net := RollbackNet.new(Sim.HEAVY, 2, 8)
	net.begin(_flow(F.room_index(ROOM_A)))
	var f := net.push_local({}, NetProtocol.Cmd.SELECT_ROOM, 0x1_0005)
	_check(int(net.session.local_frame(f).commands[0].arg) == 5, "команди: аргумент обрізано до u16, як у пакеті")
	net.advance()
	print("  (далі очікуваний ERROR про невідому команду)")
	f = net.push_local({}, 42, 0)
	_check(f >= 0 and (net.session.local_frame(f).commands as Array).is_empty(), "команди: невідому команду відкинуто")
	net.advance()
	_check(not net.make_input_packet().is_empty(), "команди: звичайний пакет збирається")
	var two: Array = [{"cmd": NetProtocol.Cmd.PAUSE}, {"cmd": NetProtocol.Cmd.RESUME}]
	f = net.session.add_local_input({}, two)
	_check(f >= 0, "команди: сесія прийняла масив")
	_check(net.make_input_packet().is_empty() and net.fault == RollbackNet.Fault.LOCAL_COMMANDS and net.fault_frame == f,
			"команди: дві команди в кадрі — Fault.LOCAL_COMMANDS на кадрі %d" % f)
	_check(not net.advance(), "команди: після помилки сесія стоїть")


# --- 8. Детермінізм ---

func _test_determinism() -> void:
	var runs: Array = []
	for k in 2:
		var r := _pair(_lag_cfg(ROOM_A, 120.0, 80.0, 9409))
		var peers: Array[Peer] = r.peers
		if not _handshake(peers, r.link) or not _play(peers, r.link, 600, "детермінізм", _burst_hook(r.link, 0.05)):
			_release(peers)
			return
		runs.append([peers[0].net.session.stats(), peers[1].net.session.stats(), peers[0].hashes, peers[1].hashes,
				peers[0].net.rx_seq.unique, peers[1].net.last_checked_frame])
		_release(peers)
	_check(runs[0] == runs[1], "детермінізм: два прогони дали різні лічильники чи хеші")
