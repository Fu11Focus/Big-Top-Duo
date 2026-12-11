extends SceneTree
## Мережевий протокол P6 (ADR-0014, крок 4): квантування вводу (межі, ідемпотентність, локальний ввід теж
## квантований), кодування кадру, пакета INPUT і керувальних повідомлень туди й назад, відкидання зламаних пакетів,
## хеш даних. Випадкові дані — з власного RandomNumberGenerator із seed.
## Запуск: godot --headless --path . --script res://tests/test_net_protocol.gd

const SEED := 4242
const RANDOM_CASES := 500
const SIM_TICKS := 900

var failures := 0
var rng := RandomNumberGenerator.new()


func _init() -> void:
	rng.seed = SEED
	_test_quantize_bounds()
	_test_quantize_idempotent()
	_test_input_manager_quantizes()
	_test_frame_roundtrip()
	_test_input_packet_roundtrip()
	_test_control_messages()
	_test_malformed()
	_test_role_messages()
	_test_sim_same_behaviour()
	_test_data_hash()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


func _random_input() -> Dictionary:
	var inp := {}
	for k: String in NetProtocol.AXES:
		inp[k] = rng.randf_range(-1.3, 1.3) # і поза межами: має обрізатися
	for k: String in NetProtocol.BUTTONS:
		inp[k] = rng.randi_range(0, 1) == 1
	return inp


func _random_frame() -> Dictionary:
	var cmd := rng.randi_range(0, NetProtocol.Cmd.size() - 1)
	var arg := rng.randi_range(0, 0xffff) if cmd == NetProtocol.Cmd.SELECT_ROOM else 0
	return NetProtocol.make_frame(_random_input(), cmd, arg)


func _test_quantize_bounds() -> void:
	var q := NetProtocol.quantize_axis
	_check(q.call(1.0) == 127 and q.call(-1.0) == -127 and q.call(0.0) == 0, "межі осі: ±1 → ±127, 0 → 0")
	_check(q.call(5.0) == 127 and q.call(-5.0) == -127 and q.call(NAN) == 0, "поза межами обрізається, NaN → 0")
	_check(NetProtocol.axis_value(127) == 1.0 and NetProtocol.axis_value(-127) == -1.0 and NetProtocol.axis_value(0) == 0.0,
			"±127 → рівно ±1.0, 0 → 0.0")
	_check(q.call(0.5 / 127.0 - 1e-9) == 0 and q.call(1.5 / 127.0 - 1e-9) == 1, "округлення до найближчого кроку")
	# Мертва зона InputManager дає рівно 0, клавіші — рівно ±1: квантування їх не змінює
	var keys := NetProtocol.quantize_input({"move_x": -1.0, "move_y": 1.0})
	_check(keys.move_x == -1.0 and keys.move_y == 1.0, "клавіші й хрестовина (±1) не змінюються")
	_check(NetProtocol.quantize_input(Sim.EMPTY_INPUT) == Sim.EMPTY_INPUT, "порожній ввід уже канонічний")
	var canon := NetProtocol.quantize_input({"move_x": 0.3, "jump": 1, "extra": true})
	_check(canon.keys().size() == Sim.EMPTY_INPUT.size() and Sim.EMPTY_INPUT.keys().all(func(k: String) -> bool:
			return canon.has(k)), "канонічний ввід має рівно ключі Sim.EMPTY_INPUT")
	_check(typeof(canon.jump) == TYPE_BOOL and canon.jump == true, "кнопки — bool")


func _test_quantize_idempotent() -> void:
	var ok := true
	for v in range(-NetProtocol.AXIS_STEPS, NetProtocol.AXIS_STEPS + 1):
		ok = ok and NetProtocol.quantize_axis(NetProtocol.axis_value(v)) == v
	_check(ok, "q → q/127 → q для всіх −127..127")
	var same := true
	for i in RANDOM_CASES:
		var once := NetProtocol.quantize_input(_random_input())
		var twice := NetProtocol.quantize_input(once)
		same = same and once == twice
		for k: String in NetProtocol.AXES:
			same = same and is_equal_approx(float(once[k]) * 127.0, roundf(float(once[k]) * 127.0))
	_check(same, "повторне квантування нічого не змінює")


## InputManager.player_input віддає квантований ввід (локальна гра = онлайн).
func _test_input_manager_quantizes() -> void:
	var im := InputManager.new()
	im.slots[0] = "pad0"
	im._devices = {"pad0": {"move_x": 0.4321, "move_y": -0.987654, "jump": true, "bump": false, "action": false,
			"ability": false, "aim_digital": false, "dash": true, "leave": false}}
	var inp := im.player_input(0)
	_check(inp.move_x == NetProtocol.axis_value(55) and inp.move_y == NetProtocol.axis_value(-125),
			"player_input квантує осі стіка: 0.4321 → 55/127, −0.987654 → −125/127")
	_check(inp.jump and inp.dash and not inp.has("leave"), "player_input передає кнопки й не передає службові поля")
	im.slots[0] = ""
	_check(im.player_input(0) == Sim.EMPTY_INPUT, "вільний слот — порожній ввід")
	im.free()


func _test_frame_roundtrip() -> void:
	var ok := true
	for i in RANDOM_CASES:
		var f := _random_frame()
		var bytes := NetProtocol.encode_frame(f)
		ok = ok and bytes.size() == NetProtocol.FRAME_SIZE and NetProtocol.decode_frame(bytes) == f
	_check(ok, "кадр: кодування → декодування дає той самий квантований кадр")
	# Розкладка байтів (little-endian): кнопки, осі int8, команда, аргумент u16
	var f := NetProtocol.make_frame({"jump": true, "dash": true, "move_x": -1.0, "move_y": 0.5},
			NetProtocol.Cmd.SELECT_ROOM, 0x0102)
	_check(NetProtocol.encode_frame(f) == PackedByteArray([0b100001, 0x81, 64, 4, 0x02, 0x01]),
			"кадр: байти [кнопки, x, y, команда, arg lo, arg hi]")


func _test_input_packet_roundtrip() -> void:
	var ok := true
	for i in 200:
		var count := rng.randi_range(1, NetProtocol.MAX_FRAMES_PER_PACKET)
		var frames: Array[Dictionary] = []
		for j in count:
			frames.append(_random_frame())
		var from := int(rng.randi()) # увесь діапазон u32
		var ack := int(rng.randi()) % NetProtocol.NO_FRAME if rng.randi_range(0, 3) > 0 else NetProtocol.NO_FRAME
		var hash_frame := rng.randi_range(0, 100000)
		var h := rng.randi() << 32 | rng.randi() # повний u64, у GDScript — знаковий int64
		var seq := rng.randi_range(0, 0xffff)
		var bytes := NetProtocol.encode_input(from, frames, ack, hash_frame, h, seq)
		var d := NetProtocol.decode(bytes)
		ok = ok and bytes.size() == NetProtocol.input_packet_size(count) and d.get("type") == NetProtocol.Msg.INPUT \
				and d.from_frame == from and d.frames == frames and d.ack_frame == ack and d.hash_frame == hash_frame \
				and d.hash == h and d.seq == seq and d.version == NetProtocol.PROTOCOL_VERSION
	_check(ok, "INPUT: кодування → декодування для випадкових пакетів")
	var one: Array[Dictionary] = [NetProtocol.make_frame({})]
	var d0 := NetProtocol.decode(NetProtocol.encode_input(7, one))
	_check(d0.ack_frame == NetProtocol.NO_FRAME and d0.hash_frame == NetProtocol.NO_FRAME, "INPUT: без ack і хешу")
	_check(NetProtocol.decode(NetProtocol.encode_input(7, one, 0, 0, 0, 0x1_0005)).seq == 5,
			"INPUT: номер пакета береться за модулем 2^16")
	_check(NetProtocol.input_packet_size(16) <= 128, "INPUT із 16 кадрами вміщається в 128 байтів")


func _test_control_messages() -> void:
	var P := NetProtocol
	var h := P.decode(P.encode_hello("4.7.2.stable.official", -1234567890123))
	_check(h.type == P.Msg.HELLO and h.godot == "4.7.2.stable.official" and h.data_hash == -1234567890123, "HELLO")
	var long := P.decode(P.encode_hello("ї".repeat(200), 1))
	_check(not long.is_empty() and long.godot.to_utf8_buffer().size() <= P.MAX_STRING, "HELLO: довгий рядок обрізається")
	_check(P.decode(P.encode_welcome()) == {"type": P.Msg.WELCOME, "version": P.PROTOCOL_VERSION}, "WELCOME")
	_check(P.decode(P.encode_reject(P.Reject.DATA)).reason == P.Reject.DATA, "REJECT")
	var s := P.decode(P.encode_start(300, 4, Sim.LIGHT, Sim.HEAVY))
	_check(s.type == P.Msg.START and s.room_index == 300 and s.input_delay == 4 and s.host_role == Sim.LIGHT \
			and s.guest_role == Sim.HEAVY and s.max_prediction == 0, "START (lockstep: max_prediction 0 за замовчуванням)")
	var rs := P.decode(P.encode_start(7, 2, Sim.HEAVY, Sim.LIGHT, 8))
	_check(rs.type == P.Msg.START and rs.input_delay == 2 and rs.max_prediction == 8, "START v4: ліміт передбачення")
	_check(P.PROTOCOL_VERSION == 5, "версія протоколу 5 (START з max_prediction; BYE з кадром і хешем)")
	# START v3 (без байта max_prediction, з версією 3 у заголовку) клієнт v5 не приймає
	var v3 := P.encode_start(1, 4, 0, 1)
	v3.resize(v3.size() - 1)
	v3[2] = 3
	_check(P.decode(v3).is_empty(), "START v3 відкидається")
	# Вікно пакета INPUT: ≤ 16 непідтверджених — від найстарішого; більше — чергування (непарний — найстаріші)
	_check(P.input_window_from(10, 20, 0) == 10 and P.input_window_from(10, 26, 0) == 10, "вікно: ≤ 16 — від найстарішого")
	_check(P.input_window_from(10, 40, 1) == 10 and P.input_window_from(10, 40, 2) == 24,
			"вікно: > 16 — непарний seq від найстарішого, парний — 16 найновіших")
	_check(P.decode(P.encode_ready()).type == P.Msg.READY, "READY")
	var ping := P.decode(P.encode_ping(0x1_2345_6789, -3))
	_check(ping.type == P.Msg.PING and ping.stamp == 0x2345_6789, "PING: мітка за модулем 2^32")
	_check(ping.frame_advantage == -3 and P.decode(P.encode_ping(5)).frame_advantage == 0,
			"PING: перевага кадрів int8 зі знаком (за замовчуванням 0)")
	_check(P.decode(P.encode_ping(1, 500)).frame_advantage == 127
			and P.decode(P.encode_ping(1, -500)).frame_advantage == -128, "PING: перевага поза int8 обрізається")
	var short_ping := P.encode_ping(1, 2)
	short_ping.resize(short_ping.size() - 1)
	_check(P.decode(short_ping).is_empty(), "PING без байта переваги — зламаний")
	_check(P.decode(P.encode_pong(99)).stamp == 99 and P.decode(P.encode_pong(99)).type == P.Msg.PONG, "PONG")
	var bye := P.decode(P.encode_bye(P.Bye.DESYNC))
	_check(bye.reason == P.Bye.DESYNC and bye.frame == P.NO_FRAME and bye.hash == 0, "BYE без кадру й хешу")
	bye = P.decode(P.encode_bye(P.Bye.DESYNC, 123456, -0x1234_5678_9abc_def0))
	_check(bye.reason == P.Bye.DESYNC and bye.frame == 123456 and bye.hash == -0x1234_5678_9abc_def0,
			"BYE(DESYNC): кадр розбіжності u32 і хеш s64 (v5)")
	_check(P.decode(P.encode_bye(P.Bye.QUIT, -1, 7)).frame == P.NO_FRAME, "BYE: від'ємний кадр — NO_FRAME")
	var short_bye := P.encode_bye(P.Bye.DESYNC, 5, 6)
	short_bye.resize(short_bye.size() - 1)
	_check(P.decode(short_bye).is_empty() and P.decode(PackedByteArray([0x44, 0x55, P.PROTOCOL_VERSION, P.Msg.BYE,
			P.Bye.DESYNC])).is_empty(), "BYE без кадру й хешу (формат v4) — зламаний")
	# Заголовок: магія "DU", версія, тип
	_check(P.encode_ready() == PackedByteArray([0x44, 0x55, P.PROTOCOL_VERSION, P.Msg.READY]), "заголовок пакета")


func _test_malformed() -> void:
	var P := NetProtocol
	_check(P.decode(PackedByteArray()).is_empty() and P.decode(PackedByteArray([1, 2, 3, 4, 5])).is_empty(),
			"порожній і чужий пакет відкидаються")
	var start := P.encode_start(1, 4, 0, 1)
	_check(P.decode(start.slice(0, start.size() - 1)).is_empty(), "обрізаний START відкидається")
	var extra := start.duplicate()
	extra.append(0)
	_check(P.decode(extra).is_empty(), "зайвий байт у кінці відкидається")
	var frames: Array[Dictionary] = [P.make_frame({}), P.make_frame({"jump": true})]
	var inp := P.encode_input(10, frames)
	_check(P.decode(inp.slice(0, inp.size() - 3)).is_empty(), "обрізаний INPUT відкидається")
	var bad_count := inp.duplicate()
	bad_count[8] = 0
	_check(P.decode(bad_count).is_empty(), "INPUT з нулем кадрів відкидається")
	var bad_bits := inp.duplicate()
	bad_bits[9] = 0x80
	_check(P.decode(bad_bits).is_empty(), "зайняті зарезервовані біти кнопок — відкидається")
	# Інша версія протоколу: звичайні пакети відкидаються, HELLO читається (щоб відповісти REJECT)
	var other := start.duplicate()
	other[2] = P.PROTOCOL_VERSION + 1
	_check(P.decode(other).is_empty(), "START іншої версії відкидається")
	var hello := P.encode_hello("4.9", 5)
	hello[2] = P.PROTOCOL_VERSION + 1
	hello.append_array(PackedByteArray([1, 2, 3])) # майбутня версія може дописати поля в кінець
	var d := P.decode(hello)
	_check(d.get("type") == P.Msg.HELLO and d.version == P.PROTOCOL_VERSION + 1 and d.godot == "4.9" and d.data_hash == 5,
			"HELLO іншої версії читається")


## Повідомлення вибору ролі (крок 7): туди й назад для всіх комбінацій, точні байти, відкидання хибних значень.
func _test_role_messages() -> void:
	var P := NetProtocol
	var ok := true
	for role in 2:
		for lock in [false, true]:
			var d := P.decode(P.encode_role_pick(role, lock))
			ok = ok and d.type == P.Msg.ROLE_PICK and d.role == role and d.lock == lock and d.version == P.PROTOCOL_VERSION
	_check(ok, "ROLE_PICK: усі ролі й прапорці туди й назад")
	ok = true
	for bits in 16:
		var hr := bits & 1
		var hl := (bits >> 1) & 1 == 1
		var gr := (bits >> 2) & 1
		var gl := (bits >> 3) & 1 == 1
		var d := P.decode(P.encode_role_state(hr, hl, gr, gl))
		ok = ok and d.type == P.Msg.ROLE_STATE and d.host_role == hr and d.host_locked == hl and d.guest_role == gr \
				and d.guest_locked == gl
	_check(ok, "ROLE_STATE: усі 16 комбінацій туди й назад")
	var dn := P.decode(P.encode_role_denied(Sim.LIGHT))
	_check(dn.type == P.Msg.ROLE_DENIED and dn.role == Sim.LIGHT, "ROLE_DENIED")
	_check(P.encode_role_pick(Sim.LIGHT, true) == PackedByteArray([0x44, 0x55, P.PROTOCOL_VERSION, P.Msg.ROLE_PICK, 1, 1]),
			"ROLE_PICK: точні байти")
	_check(P.decode(P.encode_role_pick(2, false)).is_empty(), "ROLE_PICK з роллю 2 відкидається")
	var bad_lock := P.encode_role_pick(0, true)
	bad_lock[5] = 2
	_check(P.decode(bad_lock).is_empty(), "ROLE_PICK з прапорцем 2 відкидається")
	var bad_state := P.encode_role_state(0, false, 1, true)
	bad_state[6] = 7
	_check(P.decode(bad_state).is_empty(), "ROLE_STATE з хибним значенням відкидається")
	_check(P.decode(P.encode_role_denied(5)).is_empty(), "ROLE_DENIED з роллю 5 відкидається")
	var st := P.encode_role_state(0, true, 1, false)
	_check(P.decode(st.slice(0, st.size() - 1)).is_empty(), "обрізаний ROLE_STATE відкидається")
	_check(P.PROTOCOL_VERSION >= 3, "нові повідомлення й поля — нова версія протоколу")


## Ввід із клавіш і хрестовини (−1, 0, 1) квантування не змінює: прогін Sim з квантуванням і без дає той самий хеш.
## Аналоговий стік після квантування й передачі байтами дає той самий хеш на обох «ПК».
func _test_sim_same_behaviour() -> void:
	var lvl := LevelData.test_level()
	var raw := Sim.new(lvl)
	var quant := Sim.new(lvl)
	var a := Sim.new(lvl)
	var b := Sim.new(lvl)
	var same := true
	var wire := true
	for t in SIM_TICKS:
		var digital: Array = []
		var analog_a: Array = []
		var analog_b: Array = []
		for p in 2:
			var inp := {"move_x": float(rng.randi_range(-1, 1)), "move_y": float(rng.randi_range(-1, 1)),
					"jump": rng.randi_range(0, 5) == 0, "bump": rng.randi_range(0, 30) == 0,
					"action": rng.randi_range(0, 40) == 0, "ability": rng.randi_range(0, 40) == 0,
					"aim_digital": true, "dash": rng.randi_range(0, 60) == 0}
			digital.append(inp)
			var stick := inp.duplicate()
			stick.move_x = rng.randf_range(-1.0, 1.0)
			stick.move_y = rng.randf_range(-1.0, 1.0)
			stick.aim_digital = false
			var local := NetProtocol.quantize_input(stick)
			analog_a.append(local)
			analog_b.append(NetProtocol.decode_frame(NetProtocol.encode_frame(NetProtocol.make_frame(stick))).input)
		raw.step(digital)
		quant.step(digital.map(func(i: Dictionary) -> Dictionary: return NetProtocol.quantize_input(i)))
		a.step(analog_a)
		b.step(analog_b)
		same = same and raw.state_hash() == quant.state_hash()
		wire = wire and a.state_hash() == b.state_hash()
	_check(same, "цифровий ввід: квантування не змінює поведінку Sim (%d кадрів)" % SIM_TICKS)
	_check(wire, "стік: локально квантований і переданий байтами ввід дають той самий стан Sim")


func _test_data_hash() -> void:
	var h1 := NetProtocol.data_hash()
	var h2 := NetProtocol.data_hash()
	_check(h1 == h2 and h1 != 0, "data_hash стабільний між викликами")
	_check(FileAccess.get_sha256("res://scripts/sim.gd") != "", "sim.gd читається для хешу")
	var pools: Array[String] = [FileAccess.get_file_as_string(RoomPool.GRAPH_PATH)]
	_check(pools[0].length() > 0, "пул G читається для хешу")
	var shas: Array[String] = []
	for path in NetProtocol.DATA_SCRIPTS:
		shas.append(FileAccess.get_sha256(path))
	var base := NetProtocol.data_hash_of(Rooms.LIST, pools, shas)
	_check(base == h1, "data_hash = data_hash_of(Rooms.LIST, пул G, скрипти)")
	# Зміна однієї клітинки однієї кімнати (на копії) змінює хеш
	var rooms: Array = Rooms.LIST.duplicate(true)
	var rows: Array = rooms[0].rows
	var line: String = rows[1]
	rows[1] = line.substr(0, 1) + ("#" if line[1] != "#" else ".") + line.substr(2)
	_check(NetProtocol.data_hash_of(rooms, pools, shas) != base, "зміна кімнати змінює data_hash")
	_check(NetProtocol.data_hash_of(Rooms.LIST, pools, shas) == base, "оригінальний Rooms.LIST не зачеплено")
	var pools2: Array[String] = [pools[0] + " "]
	_check(NetProtocol.data_hash_of(Rooms.LIST, pools2, shas) != base, "зміна пулу змінює data_hash")
	var shas2: Array[String] = shas.duplicate()
	shas2[0] = "0".repeat(64)
	_check(NetProtocol.data_hash_of(Rooms.LIST, pools, shas2) != base, "зміна sim.gd змінює data_hash")
	# Немає скрипту (експорт із бінарними токенами: get_sha256 дає "") чи пулу — явна помилка, а не тихий хеш
	print("  (далі два очікувані ERROR від data_hash)")
	var no_script: Array[String] = ["res://scripts/sim.gd", "res://scripts/__missing_for_test__.gd"]
	_check(NetProtocol.data_hash([RoomPool.GRAPH_PATH], no_script) == NetProtocol.DATA_HASH_ERROR,
			"data_hash без SHA-256 скрипту → DATA_HASH_ERROR")
	_check(NetProtocol.data_hash(["res://data/__missing_pool_for_test__.json"]) == NetProtocol.DATA_HASH_ERROR,
			"data_hash без файлу пулу → DATA_HASH_ERROR")
	_check(NetProtocol.data_hash([RoomPool.GRAPH_PATH], NetProtocol.DATA_SCRIPTS) == h1,
			"явні шляхи скриптів дають той самий хеш")
	print("  data_hash = %08x%08x" % [(h1 >> 32) & 0xffffffff, h1 & 0xffffffff])
