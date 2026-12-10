extends SceneTree
## Ядро rollback (P7 крок 3, RollbackSession): два ПК — дві сесії з тим самим GameFlow — обмінюються вводом через
## просту чергу пакетів у тесті (NetProtocol INPUT: затримка, джитер, втрати серіями, дублікати, перестановка;
## детермінований RandomNumberGenerator із seed). Перевіряє: хеші підтверджених кадрів обох ПК дорівнюють еталону
## (один GameFlow з тим самим вводом без передбачень); відкати є під затримкою і не глибші за ліміт; ліміт передбачення
## зупиняє сесію рівно на remote_confirmed + max_prediction; команди сесії застосовуються на кадрі F + command_lead на
## обох ПК і рівно один раз, повтор через межу кімнати коректний; сталий ввід напарника не дає відкатів;
## два прогони однакові. Запуск: tools/test.sh

const ScriptedInput := preload("res://tests/scripted_input.gd")
const F := preload("res://tests/solver_fixtures.gd")

## Кімнати сценаріїв: ящики, ліфт, канат, кільця.
const ROOM_A := "room.big_top.title"
const ROOM_B := "room.chasm.title"
const ROOM_C := "room.lift_strongman.title"
## Скільки кадрів має бути підтверджено на обох ПК у сценарії.
const FRAMES := 1200
## Межа тіків на кадр (захист від зависання).
const MAX_TICKS_PER_FRAME := 8
const MS_PER_FRAME := 1000.0 / 60.0
## Сталий ввід напарника: після цього кадру відкатів уже не має бути (перший справжній кадр точно прийшов).
const STEADY_SETTLE_FRAMES := 90

var failures := 0


## Канал в один бік: пакети в польоті [{at, seq, bytes}], доля кожного — з RNG каналу.
class Wire:
	extends RefCounted
	var rng := RandomNumberGenerator.new()
	var latency := 1.0
	var jitter := 0.0
	var loss := 0.0
	var dup := 0.0
	## Серії втрат: раз на burst_every тіків (±половина) усі пакети губляться burst_len тіків.
	var burst_every := 0
	var burst_len := 0
	var drop_all := false
	var _next_burst := -1
	var _burst_end := -1
	var _seq := 0
	var _queue: Array[Dictionary] = []
	var sent := 0
	var lost := 0

	func send(now: int, bytes: PackedByteArray) -> void:
		sent += 1
		if burst_every > 0:
			if _next_burst < 0:
				_next_burst = now + burst_every / 2 + rng.randi_range(0, burst_every)
			if now >= _next_burst:
				_burst_end = now + burst_len
				_next_burst = now + burst_every / 2 + rng.randi_range(0, burst_every)
		var roll := rng.randf()
		if drop_all or now < _burst_end or roll < loss:
			lost += 1
			return
		_enqueue(now, bytes)
		if rng.randf() < dup:
			_enqueue(now, bytes)

	func _enqueue(now: int, bytes: PackedByteArray) -> void:
		var d := maxi(1, roundi(latency + rng.randf_range(-jitter, jitter)))
		_queue.append({"at": now + d, "seq": _seq, "bytes": bytes})
		_seq += 1

	## Пакети, що прийшли до тіку now, у порядку (прибуття, відправки).
	func poll(now: int) -> Array[PackedByteArray]:
		var due: Array[Dictionary] = []
		var rest: Array[Dictionary] = []
		for e in _queue:
			if int(e.at) <= now:
				due.append(e)
			else:
				rest.append(e)
		_queue = rest
		due.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a.at) < int(b.at) or (int(a.at) == int(b.at) and int(a.seq) < int(b.seq)))
		var out: Array[PackedByteArray] = []
		for e in due:
			out.append(e.bytes)
		return out


## Один ПК: сесія, свій генератор вводу, план команд і журнали.
class Peer:
	extends RefCounted
	var name := ""
	var s: RollbackSession
	var gen: RefCounted
	## Свій ввід за схемою: Callable(frame, sim) -> Dictionary; порожній — ScriptedInput.
	var input_fn := Callable()
	## Команди за своїм кадром вводу: кадр → [{cmd, arg}].
	var plan := {}
	var acked := -1
	var tx := 0
	## Свої кадри, як пішли в мережу: кадр → {input, commands}.
	var log := {}
	## Хеші підтверджених кадрів: кадр → хеш.
	var hashes := {}
	var hash_next := 0
	## Застосовані команди кадру за першою симуляцією і за останньою: кадр → applied.
	var applied_first := {}
	var applied_final := {}
	var replay_mismatch := 0
	var replays_seen := 0
	## Найпізніший кадр, який повторювали (−1 — повторів не було).
	var last_replay_frame := -1
	var effects_count := 0

	func next_local_input() -> Dictionary:
		var f := s.local_next()
		if input_fn.is_valid():
			return input_fn.call(f, s.flow.sim)
		return gen.input_for(f, s.flow.sim, s.local_slot)


func _init() -> void:
	_test_no_delay()
	_test_lag(ROOM_A, 60.0, 25.0, 4401, "60±25 мс")
	_test_lag(ROOM_B, 230.0, 150.0, 4402, "230±150 мс")
	_test_limit()
	_test_commands()
	_test_room_boundary()
	_test_steady_remote()
	_test_zero_delay()
	_test_wrong_order()
	_test_far_frame()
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


# --- Прогін двох ПК ---

## cfg: room, seed, frames, latency_ms, jitter_ms, loss, dup, burst_every, burst_len (тіки), plans [план ПК0, ПК1],
## input_fns [Callable, Callable]. Ролі як у START: ПК 0 (хост) — легкий (слот 1), ПК 1 (гість) — важкий (слот 0).
## Повертає {peers, ok}.
func _run(cfg: Dictionary) -> Dictionary:
	var room: int = cfg.room
	var frames: int = cfg.get("frames", FRAMES)
	var seed_value: int = cfg.seed
	var wires: Array[Wire] = []
	for i in 2:
		var w := Wire.new()
		w.rng.seed = seed_value * 7 + i
		w.latency = float(cfg.get("latency_ms", 0.0)) / MS_PER_FRAME
		w.jitter = float(cfg.get("jitter_ms", 0.0)) / MS_PER_FRAME
		w.loss = cfg.get("loss", 0.0)
		w.dup = cfg.get("dup", 0.0)
		w.burst_every = cfg.get("burst_every", 0)
		w.burst_len = cfg.get("burst_len", 0)
		wires.append(w)
	var peers: Array[Peer] = []
	var plans: Array = cfg.get("plans", [{}, {}])
	var fns: Array = cfg.get("input_fns", [Callable(), Callable()])
	for i in 2:
		var p := Peer.new()
		p.name = "хост" if i == 0 else "гість"
		var slot := Sim.LIGHT if i == 0 else Sim.HEAVY
		p.s = RollbackSession.new(_flow(room), slot, int(cfg.get("delay", RollbackSession.INPUT_DELAY)))
		p.gen = ScriptedInput.new(seed_value * 31 + slot)
		p.input_fn = fns[i]
		p.plan = plans[i]
		peers.append(p)
	var limit := frames * MAX_TICKS_PER_FRAME
	var t := 0
	while peers[0].s.confirmed_frame() < frames - 1 or peers[1].s.confirmed_frame() < frames - 1:
		t += 1
		if t > limit:
			_check(false, "сесія зависла: підтверджено %d / %d" % [peers[0].s.confirmed_frame(),
					peers[1].s.confirmed_frame()])
			return {"peers": peers, "ok": false}
		# По черзі, хто перший у тіку, — щоб жоден ПК не мав сталої переваги
		for k in 2:
			var i := (t + k) % 2
			_tick(peers[i], wires[1 - i], wires[i], t)
	return {"peers": peers, "ok": true}


## Тік ПК: прийняти пакети (з вхідного каналу), свій ввід, advance, ефекти, хеші, відправити пакет (у вихідний).
func _tick(p: Peer, inbox: Wire, outbox: Wire, now: int) -> void:
	for bytes in inbox.poll(now):
		var msg := NetProtocol.decode(bytes)
		if msg.is_empty():
			continue
		var from: int = msg.from_frame
		var fr: Array[Dictionary] = msg.frames
		for j in fr.size():
			var cmds: Array = []
			if int(fr[j].cmd) != NetProtocol.Cmd.NONE:
				cmds = [{"cmd": int(fr[j].cmd), "arg": int(fr[j].arg)}]
			p.s.add_remote_input(from + j, fr[j].input, cmds)
		if int(msg.ack_frame) != NetProtocol.NO_FRAME:
			p.acked = maxi(p.acked, int(msg.ack_frame))
	if p.s.wants_local_input():
		var f := p.s.local_next()
		var cmds: Array = p.plan.get(f, [])
		var got := p.s.add_local_input(p.next_local_input(), cmds)
		p.log[got] = p.s.local_frame(got)
	p.s.advance()
	for e in p.s.take_effects():
		p.effects_count += 1
		var f: int = e.frame
		var applied: Array = e.result.applied
		if e.replay:
			p.replays_seen += 1
			p.last_replay_frame = maxi(p.last_replay_frame, f)
			if p.applied_first.has(f) and p.applied_first[f] != applied:
				p.replay_mismatch += 1
		else:
			p.applied_first[f] = applied
		p.applied_final[f] = applied
	while p.hash_next <= p.s.confirmed_frame():
		p.hashes[p.hash_next] = p.s.confirmed_hash(p.hash_next)
		p.hash_next += 1
	outbox.send(now, _packet(p))


## Пакет INPUT: непідтверджені напарником свої кадри (до 16; якщо більше — по черзі найстаріші й найновіші, як у
## Lockstep), ack — останній кадр напарника поспіль.
func _packet(p: Peer) -> PackedByteArray:
	var last := p.s.local_next() - 1
	var from := clampi(p.acked + 1, 0, last)
	if last - from + 1 > NetProtocol.MAX_FRAMES_PER_PACKET and p.tx % 2 == 0:
		from = last - NetProtocol.MAX_FRAMES_PER_PACKET + 1
	var to := mini(from + NetProtocol.MAX_FRAMES_PER_PACKET - 1, last)
	var frames: Array[Dictionary] = []
	for f in range(from, to + 1):
		var lf := p.s.local_frame(f)
		assert(not lf.is_empty(), "свій кадр %d уже прибрано з історії" % f)
		var c: Array = lf.commands
		var cmd: int = int(c[0].cmd) if not c.is_empty() else NetProtocol.Cmd.NONE
		var arg: int = int(c[0].arg) if not c.is_empty() else 0
		frames.append(NetProtocol.make_frame(lf.input, cmd, arg))
	p.tx += 1
	return NetProtocol.encode_input(from, frames, p.s.remote_confirmed(), NetProtocol.NO_FRAME, 0, p.tx)


## Еталон: один GameFlow, ввід обох ПК із журналів, команди кадру F на кадрі F + command_lead. Порівнює хеші
## підтверджених кадрів обох ПК з еталоном на кожному кадрі 0..frames−1. Повертає застосовані команди еталона
## [{frame, slot, cmd, arg}].
func _check_reference(peers: Array[Peer], room: int, frames: int, what: String) -> Array[Dictionary]:
	var flow := _flow(room)
	var lead := peers[0].s.command_lead
	var journal: Array[Dictionary] = []
	var bad := -1
	for f in frames:
		var inputs: Array = [{}, {}]
		for p in peers:
			inputs[p.s.local_slot] = p.log[f].input if p.log.has(f) else NetProtocol.quantize_input({})
		var commands: Array[Dictionary] = []
		if f - lead >= 0:
			for slot in 2:
				for p in peers:
					if p.s.local_slot == slot and p.log.has(f - lead):
						for c: Dictionary in p.log[f - lead].commands:
							commands.append({"slot": slot, "cmd": int(c.cmd), "arg": int(c.arg)})
		var res := flow.step_frame({"inputs": inputs, "commands": commands})
		for a: Dictionary in res.applied:
			journal.append({"frame": f, "slot": int(a.slot), "cmd": int(a.cmd), "arg": int(a.arg)})
		var h := flow.state_hash()
		if bad < 0 and (int(peers[0].hashes.get(f, 0)) != h or int(peers[1].hashes.get(f, 0)) != h):
			bad = f
	_check(bad < 0, "%s: хеш підтвердженого кадру %d не збігся з еталоном (хост/гість/еталон)" % [what, bad])
	return journal


## Застосовані команди ПК за останньою симуляцією кожного кадру 0..frames−1: [{frame, slot, cmd, arg}].
func _journal(p: Peer, frames: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in frames:
		for a: Dictionary in p.applied_final.get(f, []):
			out.append({"frame": f, "slot": int(a.slot), "cmd": int(a.cmd), "arg": int(a.arg)})
	return out


func _stats_line(what: String, peers: Array[Peer]) -> void:
	var parts: Array[String] = []
	for p in peers:
		var st := p.s.stats()
		parts.append("%s: відкатів %d, повторено %d, глибина ≤ %d, зупинок %d, перебудов %d" % [p.name,
				st.rollbacks, st.replayed, st.max_depth, st.stalls, st.rebuilds])
	print("  %s — %s" % [what, "; ".join(parts)])


# --- 1. Без затримки ---

func _test_no_delay() -> void:
	var room := F.room_index(ROOM_A)
	var res := _run({"room": room, "seed": 4400, "latency_ms": 0.0})
	if not res.ok:
		return
	var peers: Array[Peer] = res.peers
	_check_reference(peers, room, FRAMES, "без затримки")
	for p in peers:
		_check(p.s.rollbacks == 0, "без затримки: %s відкочувався %d разів" % [p.name, p.s.rollbacks])
		_check(p.replays_seen == 0, "без затримки: %s мав повтори" % p.name)
	_stats_line("без затримки", peers)


# --- 2. Затримка, джитер, втрати ---

func _lag_cfg(room: int, latency: float, jitter: float, seed_value: int) -> Dictionary:
	return {"room": room, "seed": seed_value, "latency_ms": latency, "jitter_ms": jitter, "loss": 0.05,
			"dup": 0.05, "burst_every": 240, "burst_len": 12}


func _test_lag(room_key: String, latency: float, jitter: float, seed_value: int, what: String) -> void:
	var room := F.room_index(room_key)
	var res := _run(_lag_cfg(room, latency, jitter, seed_value))
	if not res.ok:
		return
	var peers: Array[Peer] = res.peers
	_check_reference(peers, room, FRAMES, what)
	var total := 0
	for p in peers:
		total += p.s.rollbacks
		_check(p.s.max_depth <= p.s.max_prediction, "%s: %s відкат на %d кадрів > ліміту" % [what, p.name,
				p.s.max_depth])
		_check(p.replay_mismatch == 0, "%s: %s — команди в повторі інші" % [what, p.name])
	_check(total > 0, "%s: жодного відкату — передбачення не перевірено" % what)
	_stats_line(what, peers)


# --- 3. Ліміт передбачення ---

func _test_limit() -> void:
	var room := F.room_index(ROOM_A)
	var s := RollbackSession.new(_flow(room), Sim.HEAVY)
	var gen := ScriptedInput.new(77)
	var local := {}
	var ticks := 40
	for t in ticks:
		if s.wants_local_input():
			var f := s.local_next()
			local[f] = s.local_frame(s.add_local_input(gen.input_for(f, s.flow.sim, Sim.HEAVY)))
		s.advance()
	var stop := s.remote_confirmed() + s.max_prediction
	_check(s.current_frame - 1 == stop, "ліміт: остання симуляція на кадрі %d, а не %d" % [s.current_frame - 1, stop])
	_check(s.stall_frames == ticks - (stop + 1), "ліміт: зупинок %d, очікувалось %d" % [s.stall_frames,
			ticks - (stop + 1)])
	_check(not s.wants_local_input(), "ліміт: під час зупинки свій ввід не має плануватися наперед")
	_check(s.confirmed_frame() == s.input_delay - 1, "ліміт: підтверджено не лише нейтральні кадри")
	# Напарник «прокинувся»: його ввід (біг праворуч — не нейтральний, передбачення хибне) на 60 кадрів наперед
	var remote_inp := {"move_x": 1.0, "jump": false}
	var remote_until := 60
	for f in range(s.input_delay, remote_until):
		s.add_remote_input(f, remote_inp)
	var before := s.current_frame
	var catch_ticks := 30
	for t in catch_ticks:
		if s.wants_local_input():
			var f := s.local_next()
			local[f] = s.local_frame(s.add_local_input(gen.input_for(f, s.flow.sim, Sim.HEAVY)))
		s.advance()
	_check(s.current_frame == before + catch_ticks, "ліміт: після приходу вводу сесія не пішла далі (%d → %d)" % [before,
			s.current_frame])
	_check(s.rollbacks == 1 and s.max_depth == s.max_prediction, "ліміт: очікувався один відкат на %d кадрів (%d, %d)" %
			[s.max_prediction, s.rollbacks, s.max_depth])
	_check(s.confirmed_frame() == s.current_frame - 1, "ліміт: після наздоганяння не все підтверджено")
	# Еталон
	var flow := _flow(room)
	var bad := -1
	for f in s.current_frame:
		var inputs: Array = [{}, {}]
		inputs[Sim.HEAVY] = local[f].input if local.has(f) else NetProtocol.quantize_input({})
		inputs[Sim.LIGHT] = NetProtocol.quantize_input(remote_inp if f >= s.input_delay else {})
		flow.step_frame({"inputs": inputs, "commands": []})
		var h := s.confirmed_hash(f)
		if bad < 0 and h != flow.state_hash():
			bad = f
	_check(bad < 0, "ліміт: хеш кадру %d після наздоганяння не збігся з еталоном" % bad)
	_check(s.confirmed_hash(s.current_frame - 1) != 0, "ліміт: немає хешу останнього підтвердженого кадру")


# --- 4. Команди сесії ---

func _test_commands() -> void:
	var room := F.room_index(ROOM_C)
	var other := F.room_index(ROOM_A)
	var c := NetProtocol.Cmd
	# Плани за кадром вводу. ПК 0 — слот 1 (легкий), ПК 1 — слот 0 (важкий).
	var plan_host := {
		160: [{"cmd": c.RESUME}], # продовжити може не той, хто поставив паузу
		220: [{"cmd": c.SELECT_ROOM, "arg": other}], # конфлікт із RESTART гостя в тому самому кадрі
		300: [{"cmd": c.RESTART}],
		450: [{"cmd": c.PAUSE}], # PAUSE слота 1 після RESUME слота 0 у тому самому кадрі — пауза
		700: [{"cmd": c.SELECT_ROOM, "arg": room}],
	}
	var plan_guest := {
		100: [{"cmd": c.PAUSE}],
		220: [{"cmd": c.RESTART}],
		400: [{"cmd": c.SELECT_ROOM, "arg": room}],
		450: [{"cmd": c.RESUME}],
		500: [{"cmd": c.RESUME}],
		800: [{"cmd": c.RESTART}],
	}
	var frames := 1000
	var cfg := _lag_cfg(room, 230.0, 150.0, 4404)
	cfg.frames = frames
	cfg.plans = [plan_host, plan_guest]
	var res := _run(cfg)
	if not res.ok:
		return
	var peers: Array[Peer] = res.peers
	var ref := _check_reference(peers, room, frames, "команди")
	var lead := peers[0].s.command_lead
	_check(lead == RollbackSession.COMMAND_LEAD, "команди: command_lead за замовчуванням не COMMAND_LEAD")
	# Очікуваний журнал: кожна команда рівно раз на кадрі F + lead, у межах кадру — слот 0, потім слот 1
	var expected: Array[Dictionary] = []
	for f in frames:
		for slot in 2:
			var plan: Dictionary = plan_guest if slot == Sim.HEAVY else plan_host
			if plan.has(f - lead):
				for cc: Dictionary in plan[f - lead]:
					expected.append({"frame": f, "slot": slot, "cmd": int(cc.cmd), "arg": int(cc.get("arg", 0))})
	_check(ref == expected, "команди: еталон застосував не той журнал")
	var rebuilds := 0
	for p in peers:
		var j := _journal(p, frames)
		_check(j == expected, "команди: %s застосував команди не на F + lead або не рівно раз (%d / %d)" % [p.name,
				j.size(), expected.size()])
		_check(p.replay_mismatch == 0, "команди: %s — у повторі інші команди" % p.name)
		rebuilds += p.s.room_rebuilds
	_check(rebuilds > 0, "команди: жодного відкату через межу кімнати — повтор через зміну кімнати не перевірено")
	# Під час паузи кадри йдуть: між PAUSE (100 + lead) і RESUME (160 + lead) підтверджено всі кадри
	_check(peers[0].hashes.has(160 + lead) and peers[1].hashes.has(160 + lead), "команди: на паузі кадри не йшли")
	_stats_line("команди", peers)


## Відкат через межу кімнати напевно (без мережі): свій SELECT_ROOM на кадрі вводу 10 спрацьовує на 10 + lead; ввід
## напарника приходить пізно й не такий, як передбачено, — відкат на кадр до зміни кімнати, Sim будується заново.
func _test_room_boundary() -> void:
	var room := F.room_index(ROOM_C)
	var other := F.room_index(ROOM_A)
	var s := RollbackSession.new(_flow(room), Sim.LIGHT)
	var lead := s.command_lead
	var select_frame := 10
	var local := {}
	var remote_inp := {"move_x": -1.0, "jump": true}
	var confirmed_until := select_frame + lead - 4 # частина кадрів напарника до зміни кімнати відома (нейтральна)
	for f in range(s.input_delay, confirmed_until + 1):
		s.add_remote_input(f, {})
	for t in confirmed_until + s.max_prediction + 1:
		if s.wants_local_input():
			var f := s.local_next()
			var cmds: Array = [{"cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": other}] if f == select_frame else []
			local[f] = s.local_frame(s.add_local_input({"move_x": 1.0}, cmds))
		s.advance()
		s.take_effects()
	_check(s.flow.room_index == other, "межа кімнати: SELECT_ROOM не спрацював до відкату")
	var old_sim := s.flow.sim
	# Справжній ввід напарника з кадру confirmed_until + 1 (до зміни кімнати) — не нейтральний
	for f in range(confirmed_until + 1, confirmed_until + 40):
		s.add_remote_input(f, remote_inp)
	s.advance()
	_check(s.room_rebuilds == 1 and s.sim_replaced and s.flow.sim != old_sim,
			"межа кімнати: відкат через зміну кімнати не перебудував Sim")
	_check(s.flow.room_index == other, "межа кімнати: після повтору не та кімната")
	var applied := 0
	for e in s.take_effects():
		for a: Dictionary in e.result.applied:
			applied += 1
			_check(int(e.frame) == select_frame + lead and e.replay, "межа кімнати: команда в повторі не на F + lead")
	_check(applied == 1, "межа кімнати: у повторі команда застосована %d разів" % applied)
	var flow := _flow(room)
	var bad := -1
	for f in s.confirmed_frame() + 1:
		var inputs: Array = [{}, {}]
		inputs[Sim.LIGHT] = local[f].input if local.has(f) else NetProtocol.quantize_input({})
		inputs[Sim.HEAVY] = NetProtocol.quantize_input(remote_inp if f > confirmed_until else {})
		var cmds: Array[Dictionary] = []
		if f == select_frame + lead:
			cmds.append({"slot": Sim.LIGHT, "cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": other})
		flow.step_frame({"inputs": inputs, "commands": cmds})
		if bad < 0 and s.confirmed_hash(f) != flow.state_hash():
			bad = f
	_check(bad < 0, "межа кімнати: хеш кадру %d після повтору не збігся з еталоном" % bad)


# --- 5. Сталий ввід напарника ---

func _test_steady_remote() -> void:
	var room := F.room_index(ROOM_B)
	var neutral := func(_f: int, _w: Sim) -> Dictionary: return {}
	var right := func(_f: int, _w: Sim) -> Dictionary: return {"move_x": 1.0}
	for variant in 2:
		var fn: Callable = neutral if variant == 0 else right
		var cfg := _lag_cfg(room, 230.0, 150.0, 4405 + variant)
		cfg.frames = 600
		cfg.input_fns = [Callable(), fn] # гість (важкий) тримає сталий ввід
		var res := _run(cfg)
		if not res.ok:
			return
		var peers: Array[Peer] = res.peers
		_check_reference(peers, room, 600, "сталий ввід")
		# Нейтральний збігається з передбаченням від самого початку. «Праворуч» відрізняється лише від нейтральних
		# кадрів затримки на старті: відкати можливі, доки не прийде перший справжній кадр (кілька — якщо пакети
		# першої секунди прийшли не по порядку), далі — жодного
		if variant == 0:
			_check(peers[0].s.rollbacks == 0, "сталий нейтральний ввід: хост відкочувався %d разів" % peers[0].s.rollbacks)
		else:
			_check(peers[0].last_replay_frame < STEADY_SETTLE_FRAMES, "сталий ввід: хост повторював кадр %d" %
					peers[0].last_replay_frame)
		_check(peers[1].s.rollbacks > 0, "сталий ввід: гість без відкатів — напарник не грав?")


# --- 6. Детермінізм ---

func _test_determinism() -> void:
	var room := F.room_index(ROOM_A)
	var runs: Array = []
	for k in 2:
		var cfg := _lag_cfg(room, 120.0, 80.0, 4406)
		cfg.frames = 600
		var res := _run(cfg)
		if not res.ok:
			return
		var peers: Array[Peer] = res.peers
		runs.append([peers[0].s.stats(), peers[1].s.stats(), peers[0].hashes, peers[1].hashes,
				peers[0].effects_count, peers[1].effects_count])
	_check(runs[0] == runs[1], "детермінізм: два прогони дали різні лічильники чи хеші")


# --- 7. Крайні випадки ---

## Затримка вводу 0: ввід напарника ніколи не встигає до свого кадру, усе тримається на передбаченні й відкатах.
func _test_zero_delay() -> void:
	var room := F.room_index(ROOM_A)
	var cfg := _lag_cfg(room, 60.0, 25.0, 4407)
	cfg.frames = 600
	cfg.delay = 0
	var res := _run(cfg)
	if not res.ok:
		return
	var peers: Array[Peer] = res.peers
	_check_reference(peers, room, 600, "затримка 0")
	for p in peers:
		_check(p.s.input_delay == 0 and p.s.rollbacks > 0, "затримка 0: %s без відкатів" % p.name)
		_check(p.s.max_depth <= p.s.max_prediction, "затримка 0: %s відкат глибший за ліміт" % p.name)


## Сесія з підтвердженим нейтральним вводом напарника до кадру known і симульованими кадрами до межі передбачення.
func _session_ahead(known: int) -> RollbackSession:
	var s := RollbackSession.new(_flow(F.room_index(ROOM_A)), Sim.LIGHT)
	for f in range(s.input_delay, known + 1):
		s.add_remote_input(f, {})
	for t in known + s.max_prediction + 1:
		if s.wants_local_input():
			s.add_local_input({"move_x": 1.0})
		s.advance()
	return s


## Пізніший хибний кадр приходить раніше за ранній: відкат має йти до найранішого (mini у _first_wrong), а не до
## останнього отриманого. Після повтору хеші — як в еталоні.
func _test_wrong_order() -> void:
	var known := 5
	var s := _session_ahead(known)
	var end := s.current_frame
	_check(end == known + s.max_prediction + 1, "порядок хибних кадрів: сесія не дійшла до межі передбачення")
	var wrong := {"move_x": -1.0}
	s.add_remote_input(known + 5, wrong) # пізніший хибний — першим
	s.add_remote_input(known + 2, wrong) # ранній хибний — другим
	s.advance()
	_check(s.rollbacks == 1 and s.max_depth == end - (known + 2), "порядок хибних кадрів: відкат не до найранішого (%d, %d)" %
			[s.rollbacks, s.max_depth])
	# Решта кадрів: known+1 нейтральний (як передбачено), далі — wrong
	s.add_remote_input(known + 1, {})
	for f in range(known + 3, known + 40):
		if f != known + 5:
			s.add_remote_input(f, wrong)
	s.advance()
	var flow := _flow(F.room_index(ROOM_A))
	var bad := -1
	for f in s.confirmed_frame() + 1:
		var inputs: Array = [{}, {}]
		inputs[Sim.LIGHT] = NetProtocol.quantize_input({"move_x": 1.0} if f >= s.input_delay else {})
		inputs[Sim.HEAVY] = NetProtocol.quantize_input(wrong if f >= known + 2 else {})
		flow.step_frame({"inputs": inputs, "commands": []})
		if bad < 0 and s.confirmed_hash(f) != flow.state_hash():
			bad = f
	_check(s.confirmed_frame() == s.current_frame - 1, "порядок хибних кадрів: не все підтверджено")
	_check(bad < 0, "порядок хибних кадрів: хеш кадру %d не збігся з еталоном" % bad)


## Ввід напарника на кадр далі за current_frame + history_frames() (зіпсований пакет) відкидається й не впливає ні на
## підтвердження, ні на передбачення; межовий кадр приймається.
func _test_far_frame() -> void:
	var s := _session_ahead(5)
	var limit := s.current_frame + s.history_frames()
	_check(not s.add_remote_input(limit + 1, {"move_x": -1.0}), "далекий кадр: ввід за межею історії прийнято")
	_check(not s.add_remote_input(1 << 30, {"move_x": -1.0}), "далекий кадр: кадр 2^30 прийнято")
	_check(s.add_remote_input(limit, {}), "далекий кадр: межовий кадр відкинуто")
	_check(s.remote_confirmed() == 5, "далекий кадр: підтвердження зрушило")
	s.advance()
	_check(s.rollbacks == 0, "далекий кадр: зайвий відкат")
