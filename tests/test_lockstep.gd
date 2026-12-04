extends SceneTree
## Lockstep і LoopbackTransport (P6 крок 5, ADR-0014): два ПК у пам'яті, кожен зі своєю Sim і своїм Lockstep, через
## канал із затримкою, джитером, втратою й перемішуванням пакетів (seeded). Кожен ПК тікає 60 Гц у змодельованому часі
## (фази тіків різні), пакети доставляються за тим самим часом; часу рушія в логіці немає.
##
## Ввід — сценарний генератор tests/scripted_input.gd: кожен ПК генерує ввід лише свого героя зі своєї Sim у момент
## подачі (на кадр current + delay). Перевіряємо: хеші стану обох ПК рівні на кожному кадрі й дорівнюють еталонному
## прогону без мережі з тим самим журналом вводу; обидва доходять до кінця; жоден не забігає вперед більше ніж на
## delay + 1 кадр; команда RESTART з одного боку застосовується на обох на тому самому кадрі; штучний розсинхрон
## виявляється за обмежену кількість кадрів; при втраті 30% гра все одно доходить.
##
## Запуск: godot --headless --path . --script res://tests/test_lockstep.gd
## Важкий варіант (довші прогони, більше seed): DUO_SLOW_TESTS=1.

const ScriptedInput := preload("res://tests/scripted_input.gd")

## Кімнати з ящиками, ліфтом, канатом, крихкими полицями, дошкою, плитами й дверима («Під куполом», «Еквілібристи»,
## «Прірва»: у ній сценарний ввід натягує канат і ламає полицю) і ще одна для прогону з великою втратою.
const ROOMS: Array[String] = ["room.big_top.title", "room.equilibrists.title", "room.chasm.title"]
const HEAVY_LOSS_ROOM := "room.double_lock.title"
const FRAMES := 3000
const SLOW_FRAMES := 10000
const SLOW_SEEDS := 3
const SEED := 5050
## Мережа основного сценарію: затримка в один бік 100 ± 30 мс, втрата 10%.
const LATENCY_MS := 100.0
const JITTER_MS := 30.0
const LOSS := 0.10
const HEAVY_LOSS := 0.30
const HEAVY_LOSS_FRAMES := 1500
## Тік ПК 0 — у моменти k / 60 с, ПК 1 — зі зсувом фази (мкс).
const PHASE_USEC := 7000
## Більше стількох тіків на кадр — вважаємо, що зависли (вічне очікування).
const MAX_TICKS_PER_FRAME := 6
## Розсинхрон: на якому кадрі зсуваємо героя на одному ПК і на скільки.
const DESYNC_FRAME := 601
const DESYNC_DX := 0.001
## Запас кадрів на втрачені поспіль пакети в межі виявлення розсинхрону.
const DESYNC_LOSS_MARGIN := 3
const RESTART_FRAME := 1234
const COUNTED: Array[String] = ["crate_land", "lift_start", "rope_taut", "fragile_break", "seesaw", "whip", "plate_down",
		"door_open"]

var failures := 0


## Один ПК: Sim, Lockstep, кінець транспорту, генератор свого вводу й журнал.
class Peer:
	extends RefCounted
	var name := ""
	var lock: Lockstep
	var sim: Sim
	var net: LoopbackTransport
	var gen: RefCounted
	var phase_usec := 0
	var ticks := 0
	var stalls := 0
	var hashes: Array[int] = []
	var log: Array[Dictionary] = []
	var restarts: Array[int] = []
	var detected_at := -1
	var events := {}

	func next_tick_usec() -> int:
		return phase_usec + ticks * 1000000 / 60


func _init() -> void:
	var slow := OS.get_environment("DUO_SLOW_TESTS") == "1"
	var t0 := Time.get_ticks_msec()
	var frames := SLOW_FRAMES if slow else FRAMES
	var seeds := SLOW_SEEDS if slow else 1
	for s in seeds:
		for r in ROOMS.size():
			_test_session(ROOMS[r], frames, SEED + s * 101 + r)
	_test_restart()
	_test_desync(1, true)
	_test_desync(4, true)
	_test_desync_once()
	_test_heavy_loss()
	_test_low_latency()
	_test_unit()
	print("  час: %d мс" % (Time.get_ticks_msec() - t0))
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


func _room_index(key: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == key:
			return i
	_check(false, "кімнату %s не знайдено" % key)
	return 0


# --- Сесія ---

## Прогін двох ПК. cfg: room, frames, seed, latency, jitter, loss, delay, hash_interval, restart_side/restart_frame,
## desync_side/desync_frame/desync_repeat, stop_after_detect. Повертає {a, b, link, ok, max_lead}.
func _run(cfg: Dictionary) -> Dictionary:
	var room: int = cfg.room
	var frames: int = cfg.frames
	var delay: int = cfg.get("delay", Lockstep.DEFAULT_INPUT_DELAY)
	var hash_interval: int = cfg.get("hash_interval", Lockstep.DEFAULT_HASH_INTERVAL)
	var net := LoopbackTransport.create_pair(cfg.seed, cfg.latency, cfg.jitter, cfg.loss)
	var link := net[0].link()
	# Ролі — як у START: хост грає легким, гість важким (local_slot ≠ індекс ПК — перевіряємо відображення слотів)
	var start := NetProtocol.decode(NetProtocol.encode_start(room, delay, Sim.LIGHT, Sim.HEAVY))
	var sides: Array[Peer] = []
	for i in 2:
		var s := Peer.new()
		s.name = "хост" if i == 0 else "гість"
		var role: int = start.host_role if i == 0 else start.guest_role
		s.lock = Lockstep.new(role, start.input_delay, hash_interval)
		s.sim = Sim.new(Rooms.load_room(room))
		s.net = net[i]
		s.gen = ScriptedInput.new(int(cfg.seed) * 31 + role)
		s.phase_usec = 0 if i == 0 else PHASE_USEC
		sides.append(s)
	var a := sides[0]
	var b := sides[1]
	var max_lead := 0
	var limit := frames * MAX_TICKS_PER_FRAME
	var ok := true
	while a.lock.current_frame < frames or b.lock.current_frame < frames:
		var s: Peer = a if a.next_tick_usec() <= b.next_tick_usec() else b
		link.set_time_usec(s.next_tick_usec())
		_tick(s, cfg, room, frames)
		max_lead = maxi(max_lead, absi(a.lock.current_frame - b.lock.current_frame))
		if cfg.get("stop_after_detect", false) and a.detected_at >= 0 and b.detected_at >= 0:
			break
		if a.ticks > limit or b.ticks > limit:
			ok = false
			break
	return {"a": a, "b": b, "link": link, "ok": ok, "max_lead": max_lead}


## Один тік ПК: прийняти пакети, подати свій ввід, ступити кадр (якщо є ввід обох), відправити пакет.
func _tick(s: Peer, cfg: Dictionary, room: int, frames: int) -> void:
	s.ticks += 1
	for bytes in s.net.poll():
		s.lock.receive(bytes)
	if s.lock.wants_local_input():
		var cmd := NetProtocol.Cmd.NONE
		if int(cfg.get("restart_side", -1)) == s.lock.local_slot and s.lock.current_frame == int(cfg.restart_frame):
			cmd = NetProtocol.Cmd.RESTART
		s.lock.push_local(s.gen.input_for(s.lock.current_frame, s.sim, s.lock.local_slot), cmd)
	if s.lock.current_frame < frames:
		if s.lock.can_advance():
			var st := s.lock.advance()
			var f: int = st.frame
			for c: Dictionary in st.commands:
				if int(c.cmd) == NetProtocol.Cmd.RESTART:
					s.sim = Sim.new(Rooms.load_room(room))
					s.restarts.append(f)
			s.sim.step(st.inputs)
			for e: Dictionary in s.sim.events:
				s.events[e.type] = int(s.events.get(e.type, 0)) + 1
			if int(cfg.get("desync_side", -1)) == s.lock.local_slot and (f == int(cfg.desync_frame)
					or (cfg.get("desync_repeat", false) and f > int(cfg.desync_frame))):
				s.sim.players[0].x += DESYNC_DX
			if s.lock.wants_hash(f):
				var h := s.sim.state_hash()
				s.lock.record_hash(f, h)
				s.hashes.append(h)
			s.log.append(st)
		else:
			s.stalls += 1
	if s.detected_at < 0 and s.lock.desync_frame >= 0:
		s.detected_at = s.lock.current_frame
	s.net.send(s.lock.make_input_packet(), false)


## Еталон без мережі: той самий журнал вводу й команд — ті самі хеші на кожному кадрі.
func _reference_matches(res: Dictionary, room: int, frames: int) -> bool:
	var a: Peer = res.a
	var b: Peer = res.b
	if a.log.size() != frames or b.log.size() != frames or a.hashes.size() != frames or b.hashes.size() != frames:
		return false
	var sim := Sim.new(Rooms.load_room(room))
	for f in frames:
		var la: Dictionary = a.log[f]
		var lb: Dictionary = b.log[f]
		if la.inputs != lb.inputs or la.commands != lb.commands:
			print("    кадр %d: ввід чи команди на ПК різні" % f)
			return false
		for c: Dictionary in la.commands:
			if int(c.cmd) == NetProtocol.Cmd.RESTART:
				sim = Sim.new(Rooms.load_room(room))
		sim.step(la.inputs)
		var h := sim.state_hash()
		if a.hashes[f] != b.hashes[f] or a.hashes[f] != h:
			print("    кадр %d: хеші хост/гість/еталон різні" % f)
			return false
	return true


func _stats(label: String, res: Dictionary, ms: int) -> void:
	var a: Peer = res.a
	var b: Peer = res.b
	var link: LoopbackTransport.Link = res.link
	var ev := PackedStringArray()
	for c in COUNTED:
		if a.events.has(c):
			ev.append("%s:%d" % [c, a.events[c]])
	print("  %s: кадрів %d, тіків %d/%d, зупинок %d/%d (%.0f%%/%.0f%%), max випередження %d, пакетів %d (втрачено %d), %d мс [%s]"
			% [label, a.lock.current_frame, a.ticks, b.ticks, a.stalls, b.stalls, 100.0 * a.stalls / maxi(a.ticks, 1),
			100.0 * b.stalls / maxi(b.ticks, 1), res.max_lead, link.sent, link.lost, ms, " ".join(ev)])


func _net_cfg(room: int, frames: int, seed_value: int) -> Dictionary:
	return {"room": room, "frames": frames, "seed": seed_value, "latency": LATENCY_MS, "jitter": JITTER_MS,
			"loss": LOSS}


# --- Тести ---

func _test_session(key: String, frames: int, seed_value: int) -> void:
	var room := _room_index(key)
	var t0 := Time.get_ticks_msec()
	var res := _run(_net_cfg(room, frames, seed_value))
	var ms := Time.get_ticks_msec() - t0
	_stats("%s seed %d" % [key, seed_value], res, ms)
	var a: Peer = res.a
	var b: Peer = res.b
	_check(res.ok and a.lock.current_frame == frames and b.lock.current_frame == frames,
			"%s: обидва ПК дійшли до кадру %d (без вічного очікування)" % [key, frames])
	_check(int(res.max_lead) <= Lockstep.DEFAULT_INPUT_DELAY + 1,
			"%s: випередження %d ≤ delay + 1" % [key, res.max_lead])
	_check(a.lock.desync_frame < 0 and b.lock.desync_frame < 0, "%s: розсинхрону не виявлено" % key)
	_check(_reference_matches(res, room, frames), "%s: хеші обох ПК рівні щокадру й дорівнюють еталону без мережі" % key)
	var link: LoopbackTransport.Link = res.link
	_check(link.lost > 0, "%s: канал справді губив пакети" % key)
	_check(a.lock.packets_rejected == 0 and b.lock.packets_rejected == 0, "%s: усі пакети розібрано" % key)


func _test_restart() -> void:
	var room := _room_index(ROOMS[0])
	var frames := 2000
	var cfg := _net_cfg(room, frames, SEED + 7)
	cfg["restart_side"] = Sim.LIGHT # перезапуск просить хост (він грає легким)
	cfg["restart_frame"] = RESTART_FRAME
	var res := _run(cfg)
	var a: Peer = res.a
	var b: Peer = res.b
	var expect := RESTART_FRAME + Lockstep.DEFAULT_INPUT_DELAY
	_check(a.restarts == [expect] and b.restarts == [expect],
			"RESTART з кадру %d застосовано на обох на кадрі %d (хост %s, гість %s)" % [RESTART_FRAME, expect, a.restarts,
			b.restarts])
	_check(_reference_matches(res, room, frames), "RESTART: хеші обох ПК і еталону рівні")
	var cmds: Array = (a.log[expect] as Dictionary).commands
	_check(cmds.size() == 1 and int(cmds[0].slot) == Sim.LIGHT and int(cmds[0].cmd) == NetProtocol.Cmd.RESTART,
			"RESTART повертається з advance() у слоті автора")


## Розсинхрон: на гостьовому ПК (важкий) після кадру DESYNC_FRAME зсуваємо важкого на DESYNC_DX. repeat — зсув щокадру
## далі (стійка причина, як різна арифметика float на двох ПК). Разовий зсув колізія зі стіною часто «загоює» за 1–2
## кадри (стани знову бітово рівні — шкоди немає), тож його ловить лише хеш щокадру і лише якщо пакет із хешем цих
## кадрів не загубився: це окремий інформаційний прогін нижче.
func _desync_run(hash_interval: int, repeat: bool) -> Dictionary:
	var room := _room_index(ROOMS[1])
	var cfg := _net_cfg(room, DESYNC_FRAME + 400, SEED + 13)
	cfg["hash_interval"] = hash_interval
	cfg["desync_side"] = Sim.HEAVY
	cfg["desync_frame"] = DESYNC_FRAME
	cfg["desync_repeat"] = repeat
	cfg["stop_after_detect"] = true
	return _run(cfg)


func _test_desync(hash_interval: int, repeat: bool) -> void:
	var res := _desync_run(hash_interval, repeat)
	var a: Peer = res.a
	var b: Peer = res.b
	# Межа: найближчий кадр із хешем + затримка вводу й випередження + найдовша доставка в кадрах + кілька втрат поспіль
	var delivery := ceili((LATENCY_MS + JITTER_MS) * 60.0 / 1000.0)
	var k := hash_interval + Lockstep.DEFAULT_INPUT_DELAY + 1 + delivery + DESYNC_LOSS_MARGIN
	var ka := a.detected_at - DESYNC_FRAME
	var kb := b.detected_at - DESYNC_FRAME
	print("  розсинхрон щокадру (хеш кожні %d кадр.): перший розбіжний кадр %d/%d, виявлено через %d/%d кадрів (межа %d)"
			% [hash_interval, a.lock.desync_frame, b.lock.desync_frame, ka, kb, k])
	_check(a.detected_at >= 0 and b.detected_at >= 0, "розсинхрон виявили обидва ПК")
	_check(ka <= k and kb <= k, "розсинхрон виявлено за ≤ %d кадрів (%d/%d)" % [k, ka, kb])
	_check(a.lock.desync_frame >= DESYNC_FRAME and a.lock.desync_frame <= DESYNC_FRAME + k
			and b.lock.desync_frame >= DESYNC_FRAME and b.lock.desync_frame <= DESYNC_FRAME + k,
			"кадр розсинхрону не раніше за зсув і не пізніше за межу")


## Разовий зсув (довідково, без перевірки виявлення): друкує, чи спіймали. Перевіряємо лише, що хибного кадру немає.
func _test_desync_once() -> void:
	var res := _desync_run(1, false)
	var a: Peer = res.a
	var b: Peer = res.b
	print("  разовий зсув x на %s (хеш щокадру): виявлено на кадрі %d/%d (−1 — стани загоїлися до звірки)"
			% [DESYNC_DX, a.lock.desync_frame, b.lock.desync_frame])
	for s: Peer in [a, b]:
		_check(s.lock.desync_frame < 0 or s.lock.desync_frame >= DESYNC_FRAME, "разовий зсув: кадр не раніше за зсув")


func _test_heavy_loss() -> void:
	var room := _room_index(HEAVY_LOSS_ROOM)
	var cfg := _net_cfg(room, HEAVY_LOSS_FRAMES, SEED + 21)
	cfg["loss"] = HEAVY_LOSS
	var t0 := Time.get_ticks_msec()
	var res := _run(cfg)
	_stats("втрата 30%", res, Time.get_ticks_msec() - t0)
	var a: Peer = res.a
	var b: Peer = res.b
	_check(res.ok and a.lock.current_frame == HEAVY_LOSS_FRAMES and b.lock.current_frame == HEAVY_LOSS_FRAMES,
			"втрата 30%: надлишок кадрів довів обох до кінця")
	_check(_reference_matches(res, room, HEAVY_LOSS_FRAMES), "втрата 30%: хеші рівні щокадру")


## Довідково: близька мережа (20 ± 5 мс, 2%) — затримки вводу 4 кадри вистачає, зупинок майже немає.
func _test_low_latency() -> void:
	var room := _room_index(ROOMS[0])
	var cfg := {"room": room, "frames": 1500, "seed": SEED + 33, "latency": 20.0, "jitter": 5.0, "loss": 0.02}
	var t0 := Time.get_ticks_msec()
	var res := _run(cfg)
	_stats("20±5 мс, 2%", res, Time.get_ticks_msec() - t0)
	var a: Peer = res.a
	_check(res.ok and _reference_matches(res, room, 1500), "близька мережа: хеші рівні")
	_check(a.stalls < 1500 / 10, "близька мережа: зупинок менше 10%% (%d)" % a.stalls)


## Дрібні властивості Lockstep без каналу.
func _test_unit() -> void:
	var l := Lockstep.new(Sim.LIGHT, 3)
	_check(l.can_advance(), "перші delay кадрів відомі наперед")
	_check(l.push_local({"move_x": 1.0, "jump": true}) == 3, "push_local планує на current + delay")
	_check(l.push_local({}) == -1, "другий push на той самий кадр відкидається (не забігаємо вперед)")
	var st := l.advance()
	_check(st.frame == 0 and (st.inputs as Array).size() == 2 and (st.commands as Array).is_empty(), "кадр 0: нейтральний")
	l.advance()
	l.advance()
	_check(not l.can_advance(), "кадр 3 без вводу напарника — чекаємо")
	# Пакет напарника з кадрами 3..5 і ack 4 (дубль ігнорується; ack обрізається до нашого останнього кадру 3)
	var frames: Array[Dictionary] = []
	for i in 3:
		frames.append(NetProtocol.make_frame({"move_x": -1.0}, NetProtocol.Cmd.PAUSE if i == 1 else NetProtocol.Cmd.NONE))
	var peer := NetProtocol.encode_input(3, frames, 4, NetProtocol.NO_FRAME, 0)
	_check(l.receive(peer) and l.receive(peer), "INPUT приймається (і дубль теж)")
	_check(not l.receive(NetProtocol.encode_ready()), "не INPUT — відкидається")
	_check(l.remote_latest() == 5, "remote_latest = 5")
	_check(l.push_local({}) == 4 and l.push_local({}) == 5, "наступні кадри — по одному на кадр")
	var st3 := l.advance()
	var inp: Array = st3.inputs
	_check(inp[Sim.LIGHT].move_x == 1.0 and inp[Sim.LIGHT].jump and inp[Sim.HEAVY].move_x == -1.0,
			"inputs_for: свій ввід у слоті local_slot, напарника — у remote_slot")
	var cmds: Array = l.advance().commands
	_check(cmds.size() == 1 and int(cmds[0].slot) == Sim.HEAVY and int(cmds[0].cmd) == NetProtocol.Cmd.PAUSE,
			"команда напарника повертається на своєму кадрі зі слотом")
	# Напарник підтвердив кадри до 3: у пакеті лише непідтверджені 4..5 і ack 5
	var msg := NetProtocol.decode(l.make_input_packet())
	_check(int(msg.from_frame) == 4 and (msg.frames as Array).size() == 2 and int(msg.ack_frame) == 5,
			"пакет: лише непідтверджені кадри й ack")
	# Хеші: розбіжність на кадрі 2 → desync_frame 2 і сигнал
	var got: Array[int] = []
	l.desync_detected.connect(func(f: int) -> void: got.append(f))
	l.record_hash(2, 111)
	l.receive(NetProtocol.encode_input(6, [NetProtocol.make_frame({})] as Array[Dictionary], 4, 2, 111))
	_check(l.desync_frame == -1, "однакові хеші — не розсинхрон")
	l.receive(NetProtocol.encode_input(6, [NetProtocol.make_frame({})] as Array[Dictionary], 4, 3, 222))
	l.record_hash(3, 333) # хеш напарника прийшов раніше за свій
	_check(l.desync_frame == 3 and got == [3], "різні хеші → desync_frame і сигнал (і коли свій хеш пізніше)")
