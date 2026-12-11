class_name NetProtocol
extends RefCounted
## Мережевий протокол онлайну P6 (ADR-0014): квантування вводу, кодування кадрів вводу, пакета INPUT і керувальних
## повідомлень у байти та назад, хеш даних гри для рукостискання. Чиста логіка: без вузлів, без мережі, без стану.
##
## Формат наш і стабільний: StreamPeerBuffer з явним little-endian, без var_to_bytes (його формат належить Godot і може
## змінитися між версіями; до того ж він тягне типи Variant, а нам потрібні рівно наші байти).
##
## Кожен пакет починається заголовком HEADER_SIZE байтів: магія "DU" (2), версія протоколу (1), тип повідомлення (1).
## Тіло HELLO заморожене назавжди (версія Godot і хеш даних на тих самих місцях), щоб ПК з різними версіями протоколу
## могли прочитати одне одного й відповісти REJECT, а не мовчки розійтися.
##
## Кадр вводу (FRAME_SIZE байтів): кнопки (1, біти BUTTONS), move_x (1, int8), move_y (1, int8), команда сесії (1, Cmd),
## аргумент команди (2, u16). Розмір фіксований: простіше розбирати пакет із кількома кадрами підряд.

## Версія протоколу: збільшувати при будь-якій зміні формату, крім тіла HELLO (його не міняти ніколи).
## 2 — повідомлення вибору ролі (ROLE_PICK, ROLE_STATE, ROLE_DENIED), крок 7.
## 3 — номер пакета INPUT (u16) для обліку втрат і повторів у налагоджувальному HUD; перевага кадрів у PING
##     (вирівнювання годинників за GGPO), крок 10.
## 4 — ліміт передбачення rollback (u8) у START (P7 крок 4, ADR-0015): 0 — lockstep P6, 1.. — rollback; затримку вводу
##     й ліміт обирає хост, гість бере їх зі START, тож command_lead на обох ПК гарантовано однаковий.
## 5 — BYE несе кадр і хеш (P7 крок 9): при BYE(DESYNC) напарник дізнається кадр розбіжності й хеш того, хто її
##     виявив, і пише свій дамп розсинхрону для того самого кадру.
const PROTOCOL_VERSION := 5
## Магія на початку кожного пакета: «D», «U». Чужий пакет на тому ж порту відкидаємо одразу.
const MAGIC := 0x5544
const HEADER_SIZE := 4
const FRAME_SIZE := 6
## Скільки кадрів максимум в одному пакеті INPUT: свіжий кадр плюс надлишок попередніх на випадок втрати пакета.
const MAX_FRAMES_PER_PACKET := 16
## Як часто обидва ПК рахують і звіряють хеш стану в rollback: кожен N-й кадр (1 — щокадру; хеш ≈13–25 мкс).
## Константа протоколу, а не налаштування: різна частота на двох ПК тихо вимкнула б звірку.
const HASH_INTERVAL := 1
## Номер кадру «немає» (u32): ще нічого не підтверджено / хеш не додано.
const NO_FRAME := 0xFFFFFFFF
## Межа квантованої осі стіка: вісь −1..1 передається цілим −127..127 (крок 1/127 ≈ 0,8% ходу стіка).
const AXIS_STEPS := 127
## Хеш даних «не вдалося порахувати» (data_hash): справжній хеш ніколи не дорівнює 0.
const DATA_HASH_ERROR := 0
## Найдовший рядок у повідомленні (версія Godot), байтів UTF-8.
const MAX_STRING := 255

## Типи повідомлень. INPUT іде ненадійним каналом 0, решта — надійним каналом 1.
## Вибір ролі (крок 7) — арбітр хост: ROLE_PICK (гість → хост: курсор гостя і чи хоче він закріпити роль),
## ROLE_STATE (хост → гість: знімок вибору обох), ROLE_DENIED (хост → гість: роль уже закріпив хост).
enum Msg { HELLO = 1, WELCOME = 2, REJECT = 3, START = 4, READY = 5, INPUT = 6, PING = 7, PONG = 8, BYE = 9,
		ROLE_PICK = 10, ROLE_STATE = 11, ROLE_DENIED = 12 }
## Команди сесії, вбудовані в кадр вводу: застосовуються на кадрі F+delay на обох ПК (логіка — у кроці 8).
## SELECT_ROOM несе аргумент — номер кімнати в RoomSequence.
enum Cmd { NONE = 0, PAUSE = 1, RESUME = 2, RESTART = 3, SELECT_ROOM = 4, NEXT_ROOM = 5 }
## Причини відмови в з'єднанні (REJECT).
enum Reject { PROTOCOL = 1, GODOT = 2, DATA = 3, FULL = 4, BUSY = 5 }
## Причини виходу (BYE).
enum Bye { QUIT = 0, TIMEOUT = 1, DESYNC = 2 }

## Кнопки вводу за бітами байта кнопок (біт = індекс). Біти 6–7 зарезервовані й мають бути нулями.
const BUTTONS: Array[String] = ["jump", "bump", "action", "ability", "aim_digital", "dash"]
## Аналогові осі вводу, що квантуються (у порядку байтів кадру).
const AXES: Array[String] = ["move_x", "move_y"]

## Файли, від яких залежить симуляція, для хешу даних: логіка Sim і рівня, розбір кімнат.
const DATA_SCRIPTS: Array[String] = ["res://scripts/sim.gd", "res://scripts/level_data.gd", "res://scripts/rooms.gd"]


# --- Квантування вводу ---

## Вісь −1..1 → ціле −127..127. Значення поза межами обрізаються, NaN дає 0.
static func quantize_axis(v: float) -> int:
	if is_nan(v):
		return 0
	return clampi(roundi(clampf(v, -1.0, 1.0) * AXIS_STEPS), -AXIS_STEPS, AXIS_STEPS)


## Ціле −127..127 → вісь −1..1. Ділення IEEE точно округлене, тож однакові байти дають бітово однаковий float на будь-якому ПК.
static func axis_value(q: int) -> float:
	return float(q) / float(AXIS_STEPS)


## Канонічний ввід для Sim: рівно ключі Sim.EMPTY_INPUT, осі квантовані до q/127, кнопки — bool.
## Ідемпотентне: повторне квантування нічого не змінює. Викликається і в локальній грі (InputManager.player_input),
## щоб локальна й онлайн-гра подавали в Sim однаковий ввід.
static func quantize_input(inp: Dictionary) -> Dictionary:
	var out := {}
	for k: String in AXES:
		out[k] = axis_value(quantize_axis(float(inp.get(k, 0.0))))
	for k: String in BUTTONS:
		out[k] = bool(inp.get(k, false))
	return out


# --- Кадр вводу ---

## Кадр мережі: {"input": квантований ввід, "cmd": Cmd, "arg": u16}.
static func make_frame(inp: Dictionary, cmd: int = Cmd.NONE, arg: int = 0) -> Dictionary:
	return {"input": quantize_input(inp), "cmd": cmd, "arg": arg}


static func _put_frame(buf: StreamPeerBuffer, frame: Dictionary) -> void:
	var inp: Dictionary = frame.get("input", {})
	var bits := 0
	for i in BUTTONS.size():
		if bool(inp.get(BUTTONS[i], false)):
			bits |= 1 << i
	buf.put_u8(bits)
	for k: String in AXES:
		buf.put_8(quantize_axis(float(inp.get(k, 0.0))))
	buf.put_u8(int(frame.get("cmd", Cmd.NONE)) & 0xff)
	buf.put_u16(int(frame.get("arg", 0)) & 0xffff)


## Читає кадр; {} — якщо байтів замало або зайняті зарезервовані біти.
static func _get_frame(buf: StreamPeerBuffer) -> Dictionary:
	if buf.get_available_bytes() < FRAME_SIZE:
		return {}
	var bits := buf.get_u8()
	var inp := {}
	for k: String in AXES:
		inp[k] = axis_value(clampi(buf.get_8(), -AXIS_STEPS, AXIS_STEPS))
	for i in BUTTONS.size():
		inp[BUTTONS[i]] = ((bits >> i) & 1) == 1
	var cmd := buf.get_u8()
	var arg := buf.get_u16()
	if bits >> BUTTONS.size() != 0:
		return {}
	return {"input": inp, "cmd": cmd, "arg": arg}


## Один кадр у байти (FRAME_SIZE).
static func encode_frame(frame: Dictionary) -> PackedByteArray:
	var buf := _new_buffer()
	_put_frame(buf, frame)
	return buf.data_array


## Байти одного кадру назад у кадр; {} — якщо формат зламаний.
static func decode_frame(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() != FRAME_SIZE:
		return {}
	return _get_frame(_reader(bytes))


# --- Пакет INPUT ---

## Пакет INPUT: кадри from_frame..from_frame+count−1 (1..MAX_FRAMES_PER_PACKET), останній кадр напарника, який маємо
## (ack_frame), хеш стану Sim на кадрі hash_frame (NO_FRAME — без хешу) і номер пакета seq (u16, за модулем 2^16:
## одержувач рахує втрати й повтори, на гру він не впливає).
## Байти: заголовок (4) | from_frame u32 | count u8 | кадри count×6 | ack_frame u32 | hash_frame u32 | hash u64 | seq u16.
static func encode_input(from_frame: int, frames: Array[Dictionary], ack_frame: int = NO_FRAME,
		hash_frame: int = NO_FRAME, state_hash: int = 0, seq: int = 0) -> PackedByteArray:
	assert(frames.size() >= 1 and frames.size() <= MAX_FRAMES_PER_PACKET, "INPUT: 1..16 кадрів")
	var buf := _header(Msg.INPUT)
	buf.put_u32(from_frame)
	buf.put_u8(frames.size())
	for f: Dictionary in frames:
		_put_frame(buf, f)
	buf.put_u32(ack_frame)
	buf.put_u32(hash_frame)
	buf.put_64(state_hash)
	buf.put_u16(seq & 0xffff)
	return buf.data_array


## Перший кадр вікна пакета INPUT (до MAX_FRAMES_PER_PACKET кадрів поспіль, не далі за next − 1): oldest — найстаріший
## свій кадр, якого напарник ще не підтвердив, next — наступний незапланований, seq — номер цього пакета. Якщо
## непідтверджених ≤ MAX_FRAMES_PER_PACKET — від oldest. Якщо більше, пакети чергуються: непарний номер — від oldest
## (без найстарішого напарник далі не піде), парний — найновіші (інакше за великого RTT новий кадр ішов би лише після
## ack на кадр на 16 раніше). Так ack рухається за будь-якої затримки й тривалості втрат (P6 крок 10, після рев'ю).
## Спільне для Lockstep і RollbackNet.
static func input_window_from(oldest: int, next: int, seq: int) -> int:
	if next - oldest > MAX_FRAMES_PER_PACKET and (seq & 1) == 0:
		return next - MAX_FRAMES_PER_PACKET
	return oldest


## Розмір пакета INPUT із count кадрами, байтів.
static func input_packet_size(count: int) -> int:
	return HEADER_SIZE + 4 + 1 + count * FRAME_SIZE + 4 + 4 + 8 + 2


# --- Керувальні повідомлення ---

## HELLO (гість → хост). Тіло заморожене: версія Godot (рядок), хеш даних (u64). Версія протоколу — у заголовку.
static func encode_hello(godot_version: String, data_hash_value: int) -> PackedByteArray:
	var buf := _header(Msg.HELLO)
	_put_string(buf, godot_version)
	buf.put_64(data_hash_value)
	return buf.data_array


## WELCOME (хост → гість): з'єднання прийнято, далі — START. Без тіла.
static func encode_welcome() -> PackedByteArray:
	return _header(Msg.WELCOME).data_array


## REJECT (хост → гість): причина Reject (u8).
static func encode_reject(reason: int) -> PackedByteArray:
	var buf := _header(Msg.REJECT)
	buf.put_u8(reason)
	return buf.data_array


## START (хост → гість): номер кімнати в RoomSequence (u16), затримка вводу в кадрах (u8), ролі хоста й гостя
## (u8 кожна: Sim.HEAVY / Sim.LIGHT — номер героя, яким керує цей ПК) і ліміт передбачення rollback у кадрах (u8,
## v4: 0 — lockstep без передбачення).
static func encode_start(room_index: int, input_delay: int, host_role: int, guest_role: int,
		max_prediction: int = 0) -> PackedByteArray:
	var buf := _header(Msg.START)
	buf.put_u16(room_index)
	buf.put_u8(input_delay)
	buf.put_u8(host_role)
	buf.put_u8(guest_role)
	buf.put_u8(max_prediction)
	return buf.data_array


## READY (обидва): кімнату завантажено, можна рахувати кадри. Без тіла.
static func encode_ready() -> PackedByteArray:
	return _header(Msg.READY).data_array


## PING: мітка часу відправника, мс (u32, за модулем 2^32), і його перевага кадрів (int8, Lockstep.local_frame_advantage,
## обрізається до −128..127; до гри 0). Як quality report у GGPO (udp_msg.h: ping + int8 frame_advantage): одержувач
## бере перевагу як remote для FrameSync. PONG повертає ту саму мітку — відправник рахує RTT.
static func encode_ping(stamp_ms: int, frame_advantage: int = 0) -> PackedByteArray:
	var buf := _header(Msg.PING)
	buf.put_u32(stamp_ms & 0xffffffff)
	buf.put_8(clampi(frame_advantage, -128, 127))
	return buf.data_array


static func encode_pong(stamp_ms: int) -> PackedByteArray:
	var buf := _header(Msg.PONG)
	buf.put_u32(stamp_ms & 0xffffffff)
	return buf.data_array


## BYE: вихід із сесії, причина Bye (u8), кадр (u32, NO_FRAME — немає) і хеш (s64). Кадр і хеш мають зміст для
## Bye.DESYNC: кадр, на якому відправник виявив розбіжність (чи іншу помилку сесії), і його хеш стану цього кадру
## (0 — немає) — для дампу розсинхрону на ПК напарника.
static func encode_bye(reason: int = Bye.QUIT, frame: int = NO_FRAME, state_hash: int = 0) -> PackedByteArray:
	var buf := _header(Msg.BYE)
	buf.put_u8(reason)
	buf.put_u32(frame if frame >= 0 and frame < NO_FRAME else NO_FRAME)
	buf.put_64(state_hash)
	return buf.data_array


## ROLE_PICK (гість → хост): роль під курсором гостя (u8: Sim.HEAVY / Sim.LIGHT) і прапорець «закріпити» (u8 0/1).
## lock = false — просто показати напарнику, куди дивиться курсор, або скасувати закріплення.
static func encode_role_pick(role: int, lock: bool) -> PackedByteArray:
	var buf := _header(Msg.ROLE_PICK)
	buf.put_u8(role)
	buf.put_u8(1 if lock else 0)
	return buf.data_array


## ROLE_STATE (хост → гість): знімок вибору — роль і закріплення хоста, роль і закріплення гостя (u8 кожне).
static func encode_role_state(host_role: int, host_locked: bool, guest_role: int, guest_locked: bool) -> PackedByteArray:
	var buf := _header(Msg.ROLE_STATE)
	buf.put_u8(host_role)
	buf.put_u8(1 if host_locked else 0)
	buf.put_u8(guest_role)
	buf.put_u8(1 if guest_locked else 0)
	return buf.data_array


## ROLE_DENIED (хост → гість): гість хотів закріпити роль role (u8), але її вже закріпив хост.
static func encode_role_denied(role: int) -> PackedByteArray:
	var buf := _header(Msg.ROLE_DENIED)
	buf.put_u8(role)
	return buf.data_array


## Розбирає будь-який пакет. Завжди повертає {"type", "version"} і поля тіла; {} — якщо це не наш пакет, тіло обрізане,
## у кінці зайві байти або версія протоколу інша (крім HELLO: його тіло читаємо за будь-якої версії, щоб відповісти REJECT).
## Поля: HELLO {godot, data_hash}; REJECT {reason}; START {room_index, input_delay, host_role, guest_role,
## max_prediction};
## INPUT {from_frame, frames: Array[Dictionary], ack_frame, hash_frame, hash, seq}; PING {stamp, frame_advantage};
## PONG {stamp}; BYE {reason, frame (NO_FRAME — немає), hash}; ROLE_PICK {role, lock: bool}; ROLE_STATE {host_role, host_locked, guest_role,
## guest_locked}; ROLE_DENIED {role}.
## Ролі — лише 0 або 1, прапорці — лише 0 або 1, інакше пакет зламаний ({}).
static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < HEADER_SIZE:
		return {}
	var buf := _reader(bytes)
	if buf.get_u16() != MAGIC:
		return {}
	var version := buf.get_u8()
	var type := buf.get_u8()
	var out := {"type": type, "version": version}
	if version != PROTOCOL_VERSION and type != Msg.HELLO:
		return {}
	match type:
		Msg.HELLO:
			var godot: Variant = _get_string(buf)
			if godot == null or buf.get_available_bytes() < 8:
				return {}
			out["godot"] = godot
			out["data_hash"] = buf.get_64()
		Msg.WELCOME, Msg.READY:
			pass
		Msg.REJECT:
			if buf.get_available_bytes() < 1:
				return {}
			out["reason"] = buf.get_u8()
		Msg.BYE:
			if buf.get_available_bytes() < 13:
				return {}
			out["reason"] = buf.get_u8()
			out["frame"] = buf.get_u32()
			out["hash"] = buf.get_64()
		Msg.START:
			if buf.get_available_bytes() < 6:
				return {}
			out["room_index"] = buf.get_u16()
			out["input_delay"] = buf.get_u8()
			out["host_role"] = buf.get_u8()
			out["guest_role"] = buf.get_u8()
			out["max_prediction"] = buf.get_u8()
		Msg.PING:
			if buf.get_available_bytes() < 5:
				return {}
			out["stamp"] = buf.get_u32()
			out["frame_advantage"] = buf.get_8()
		Msg.PONG:
			if buf.get_available_bytes() < 4:
				return {}
			out["stamp"] = buf.get_u32()
		Msg.INPUT:
			if buf.get_available_bytes() < 5:
				return {}
			out["from_frame"] = buf.get_u32()
			var count := buf.get_u8()
			if count < 1 or count > MAX_FRAMES_PER_PACKET or bytes.size() != input_packet_size(count):
				return {}
			var frames: Array[Dictionary] = []
			for i in count:
				var f := _get_frame(buf)
				if f.is_empty():
					return {}
				frames.append(f)
			out["frames"] = frames
			out["ack_frame"] = buf.get_u32()
			out["hash_frame"] = buf.get_u32()
			out["hash"] = buf.get_64()
			out["seq"] = buf.get_u16()
		Msg.ROLE_PICK:
			if buf.get_available_bytes() < 2:
				return {}
			var role := buf.get_u8()
			var lock := buf.get_u8()
			if role > 1 or lock > 1:
				return {}
			out["role"] = role
			out["lock"] = lock == 1
		Msg.ROLE_STATE:
			if buf.get_available_bytes() < 4:
				return {}
			var vals: Array[int] = [buf.get_u8(), buf.get_u8(), buf.get_u8(), buf.get_u8()]
			for v in vals:
				if v > 1:
					return {}
			out["host_role"] = vals[0]
			out["host_locked"] = vals[1] == 1
			out["guest_role"] = vals[2]
			out["guest_locked"] = vals[3] == 1
		Msg.ROLE_DENIED:
			if buf.get_available_bytes() < 1:
				return {}
			var denied_role := buf.get_u8()
			if denied_role > 1:
				return {}
			out["role"] = denied_role
		_:
			return {}
	if buf.get_available_bytes() != 0 and not (type == Msg.HELLO and version != PROTOCOL_VERSION):
		return {}
	return out


# --- Хеш даних ---

## Хеш даних гри для HELLO: обидва ПК мають однакові кімнати, пули послідовності й логіку симуляції.
## Rooms.LIST (JSON із відсортованими ключами) + тексти JSON пулів RoomSequence + SHA-256 файлів DATA_SCRIPTS.
## pool_paths — пули, що входять у RoomSequence (у грі — пул G; заморожені — лише якщо main.gd їх вмикає).
## DATA_HASH_ERROR (0) — хеш порахувати не вдалося (немає пулу чи скрипту: в експорті з бінарними токенами .gd
## get_sha256 дає порожній рядок). Тоді push_error, а рукостискання має відмовити з причиною, а не грати наосліп.
static func data_hash(pool_paths: Array[String] = [RoomPool.GRAPH_PATH],
		script_paths: Array[String] = DATA_SCRIPTS) -> int:
	var pools: Array[String] = []
	for path in pool_paths:
		if not FileAccess.file_exists(path):
			push_error("NetProtocol.data_hash: немає пулу %s" % path)
			return DATA_HASH_ERROR
		pools.append(FileAccess.get_file_as_string(path))
	var shas: Array[String] = []
	for path in script_paths:
		var sha := FileAccess.get_sha256(path)
		if sha.is_empty():
			push_error("NetProtocol.data_hash: немає SHA-256 для %s (експорт без вихідних .gd?)" % path)
			return DATA_HASH_ERROR
		shas.append(sha)
	return data_hash_of(Rooms.LIST, pools, shas)


## Чиста частина data_hash: рахує хеш із готових даних (тест підміняє кімнати копією).
static func data_hash_of(rooms: Array, pool_texts: Array[String], script_shas: Array[String]) -> int:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	_hash_part(ctx, JSON.stringify(rooms, "", true, true))
	for t in pool_texts:
		_hash_part(ctx, t)
	for s in script_shas:
		_hash_part(ctx, s)
	var h := ctx.finish().decode_s64(0)
	return h if h != DATA_HASH_ERROR else 1 # 0 зарезервовано під помилку


## Частина хешу з довжиною попереду: межі частин однозначні («ab»+«c» ≠ «a»+«bc»).
static func _hash_part(ctx: HashingContext, text: String) -> void:
	var bytes := text.to_utf8_buffer()
	var len_buf := _new_buffer()
	len_buf.put_u32(bytes.size())
	ctx.update(len_buf.data_array)
	if bytes.size() > 0:
		ctx.update(bytes)


# --- Допоміжне ---

static func _new_buffer() -> StreamPeerBuffer:
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false # явний little-endian: формат не залежить від ПК
	return buf


static func _reader(bytes: PackedByteArray) -> StreamPeerBuffer:
	var buf := _new_buffer()
	buf.data_array = bytes
	buf.seek(0)
	return buf


static func _header(type: int) -> StreamPeerBuffer:
	var buf := _new_buffer()
	buf.put_u16(MAGIC)
	buf.put_u8(PROTOCOL_VERSION)
	buf.put_u8(type)
	return buf


## Рядок: довжина u8 + байти UTF-8 (обрізається до MAX_STRING байтів).
static func _put_string(buf: StreamPeerBuffer, text: String) -> void:
	var bytes := text.to_utf8_buffer()
	if bytes.size() > MAX_STRING:
		# Обрізаємо по межі символу: не лишаємо початок багатобайтового символу без продовження
		var n := MAX_STRING
		while n > 0 and (bytes[n] & 0xC0) == 0x80:
			n -= 1
		bytes = bytes.slice(0, n)
	buf.put_u8(bytes.size())
	if bytes.size() > 0:
		buf.put_data(bytes)


## Рядок або null, якщо байтів замало.
static func _get_string(buf: StreamPeerBuffer) -> Variant:
	if buf.get_available_bytes() < 1:
		return null
	var n := buf.get_u8()
	if buf.get_available_bytes() < n:
		return null
	if n == 0:
		return ""
	var res: Array = buf.get_data(n)
	return (res[1] as PackedByteArray).get_string_from_utf8()
