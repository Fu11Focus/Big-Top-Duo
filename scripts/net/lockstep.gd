class_name Lockstep
extends RefCounted
## Детермінований lockstep із затримкою вводу для двох ПК (ADR-0014, крок 5 P6). Чиста логіка: без вузлів, без часу
## рушія, без мережі. Байти пакетів INPUT робить і розбирає NetProtocol, відправляє їх власник (NetSession, тест).
##
## Кадр — номер кроку Sim у сесії (не Sim.tick: перезапуск кімнати скидає tick, а кадри сесії йдуть далі).
## Свій ввід, поданий на кадрі current_frame, планується на кадр current_frame + input_delay; перші input_delay кадрів
## обидва ПК заповнюють нейтральним вводом. Ступити кадр можна, лише коли є ввід обох героїв (can_advance), тож
## жоден ПК не забігає вперед напарника більше ніж на input_delay + 1 кадр.
##
## Слоти — ролі в Sim (слот 0 — важкий, слот 1 — легкий; ролі приходять у START). local_slot — герой цього ПК,
## remote_slot — напарника. inputs_for завжди повертає ввід у порядку слотів Sim, незалежно від того, хто хост.
##
## Команди сесії (NetProtocol.Cmd) їдуть у кадрі вводу й повертаються з advance() / commands_for() на тому самому кадрі
## на обох ПК: гра застосовує їх на межі кадру (крок 6).
##
## Розсинхрон: після кроку гра подає хеш стану (record_hash); останній хеш їде в кожному пакеті; хеш напарника
## звіряється зі своїм для того самого кадру. Перша розбіжність — desync_frame і сигнал desync_detected.
##
## Типовий цикл ПК на кожному тіку 60 Гц: receive() усе, що прийшло; якщо wants_local_input() — push_local();
## якщо can_advance() — advance(), застосувати команди, Sim.step(inputs), record_hash(); відправити make_input_packet().

## Сигнал: хеш стану напарника на кадрі frame не збігся з нашим.
signal desync_detected(frame: int)

## Затримка вводу за замовчуванням, кадрів (≈67 мс): стільки кадрів між натисканням і кроком Sim з ним.
const DEFAULT_INPUT_DELAY := 4
## Як часто рахувати й звіряти хеш стану: кожен N-й кадр (1 — щокадру; хеш коштує ≈13–25 мкс).
const DEFAULT_HASH_INTERVAL := 1
## Скільки останніх кадрів пам'ятаємо свої хеші й чекаємо хеші напарника (≈4 с при 60 Гц).
const HASH_HISTORY := 256

var local_slot := 0
var remote_slot := 1
var input_delay := DEFAULT_INPUT_DELAY
var hash_interval := DEFAULT_HASH_INTERVAL
## Наступний кадр, який ступатиме Sim.
var current_frame := 0
## Перший кадр, на якому хеші розійшлися (−1 — розсинхрону немає).
var desync_frame := -1

## Лічильники для статистики й налагоджувального HUD.
var packets_received := 0
var packets_rejected := 0

## Свої кадри (номер → кадр NetProtocol.make_frame): ще не ступлені або не підтверджені напарником.
var _local: Dictionary = {}
## Кадри напарника, ще не ступлені.
var _remote: Dictionary = {}
## Наступний свій кадр, на який буде запланований ввід.
var _local_next := 0
## Найменший свій кадр, що ще лежить у _local.
var _local_low := 0
## Усі кадри напарника до цього включно маємо (або вже ступили).
var _remote_contig := -1
## Напарник підтвердив наші кадри до цього включно.
var _acked := -1
## Свої хеші за кадром і хеші напарника, для яких свого ще немає.
var _local_hashes: Dictionary = {}
var _remote_hashes: Dictionary = {}
var _last_hash_frame := -1


func _init(local_slot_value: int, input_delay_value: int = DEFAULT_INPUT_DELAY,
		hash_interval_value: int = DEFAULT_HASH_INTERVAL) -> void:
	assert(local_slot_value == 0 or local_slot_value == 1, "Lockstep: слот 0 або 1")
	assert(input_delay_value >= 1 and input_delay_value < NetProtocol.MAX_FRAMES_PER_PACKET,
			"Lockstep: затримка 1..15 кадрів")
	local_slot = local_slot_value
	remote_slot = 1 - local_slot_value
	input_delay = input_delay_value
	hash_interval = maxi(hash_interval_value, 1)
	# Перші input_delay кадрів обидва ПК знають наперед: нейтральний ввід
	for f in input_delay:
		_local[f] = NetProtocol.make_frame({})
		_remote[f] = NetProtocol.make_frame({})
	_local_next = input_delay
	_remote_contig = input_delay - 1
	_acked = input_delay - 1


# --- Свій ввід ---

## Чи чекає lockstep свого вводу на кадр current_frame + input_delay (на кожен кадр — рівно один раз).
func wants_local_input() -> bool:
	return _local_next <= current_frame + input_delay


## Планує свій ввід (і команду сесії) на наступний незаповнений кадр — при виклику щотіку перед advance() це рівно
## current_frame + input_delay. Повертає номер кадру або −1, якщо ввід на current_frame + input_delay уже є (ПК чекає
## напарника, а свій ввід далі не планується: так не забігаємо вперед).
func push_local(inp: Dictionary, cmd: int = NetProtocol.Cmd.NONE, arg: int = 0) -> int:
	if not wants_local_input():
		return -1
	var f := _local_next
	_local[f] = NetProtocol.make_frame(inp, cmd, arg)
	_local_next += 1
	return f


# --- Кадри ---

## Чи є ввід обох героїв на current_frame.
func can_advance() -> bool:
	return _local.has(current_frame) and _remote.has(current_frame)


## Ввід героїв на кадр frame у порядку слотів Sim: [слот 0, слот 1] (квантований, як у мережі).
func inputs_for(frame: int) -> Array:
	var out: Array = [{}, {}]
	out[local_slot] = (_local[frame] as Dictionary).input
	out[remote_slot] = (_remote[frame] as Dictionary).input
	return out


## Команди сесії на кадрі frame у порядку слотів: [{slot, cmd, arg}] (лише не NONE).
func commands_for(frame: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for slot in 2:
		var fr: Dictionary = _local[frame] if slot == local_slot else _remote[frame]
		if int(fr.cmd) != NetProtocol.Cmd.NONE:
			out.append({"slot": slot, "cmd": int(fr.cmd), "arg": int(fr.arg)})
	return out


## Забирає кадр current_frame і переходить до наступного: {frame, inputs: [слот 0, слот 1], commands}.
## Викликати лише коли can_advance().
func advance() -> Dictionary:
	assert(can_advance(), "Lockstep.advance: немає вводу обох героїв")
	var f := current_frame
	var out := {"frame": f, "inputs": inputs_for(f), "commands": commands_for(f)}
	_remote.erase(f)
	current_frame += 1
	_prune_local()
	return out


## Найдальший кадр напарника, до якого маємо весь ввід.
func remote_latest() -> int:
	return _remote_contig


## Наступний свій кадр, на який буде запланований ввід.
func local_next() -> int:
	return _local_next


# --- Пакети ---

## Пакет INPUT для відправки (ненадійним каналом, щотіку): непідтверджені свої кадри (до 16 останніх), ack
## на ввід напарника й останній свій хеш. Якщо все підтверджено — лише останній кадр (носій ack і хешу).
func make_input_packet() -> PackedByteArray:
	var to := _local_next # не включно
	var from := maxi(_acked + 1, to - NetProtocol.MAX_FRAMES_PER_PACKET)
	from = clampi(from, _local_low, to - 1)
	var frames: Array[Dictionary] = []
	for f in range(from, to):
		frames.append(_local[f])
	var ack := _remote_contig if _remote_contig >= 0 else NetProtocol.NO_FRAME
	var hf := _last_hash_frame if _last_hash_frame >= 0 else NetProtocol.NO_FRAME
	var h: int = _local_hashes.get(_last_hash_frame, 0)
	return NetProtocol.encode_input(from, frames, ack, hf, h)


## Приймає пакет від напарника. false — не INPUT або зламаний (такі просто відкидаємо: ненадійний канал).
func receive(bytes: PackedByteArray) -> bool:
	var msg := NetProtocol.decode(bytes)
	if msg.is_empty() or int(msg.type) != NetProtocol.Msg.INPUT:
		packets_rejected += 1
		return false
	receive_message(msg)
	return true


## Те саме для вже розібраного пакета INPUT (NetProtocol.decode).
func receive_message(msg: Dictionary) -> void:
	packets_received += 1
	# Кадри напарника: старі (уже ступлені) і наявні пропускаємо; задалеко вперед справний напарник не відправить
	var from: int = msg.from_frame
	var frames: Array = msg.frames
	var horizon := current_frame + 2 * input_delay + 2
	for i in frames.size():
		var f := from + i
		if f < current_frame or f > horizon or _remote.has(f):
			continue
		_remote[f] = frames[i]
	while _remote.has(_remote_contig + 1):
		_remote_contig += 1
	# Ack наших кадрів
	var ack: int = msg.ack_frame
	if ack != NetProtocol.NO_FRAME and ack > _acked:
		_acked = mini(ack, _local_next - 1)
		_prune_local()
	# Хеш напарника
	var hf: int = msg.hash_frame
	if hf == NetProtocol.NO_FRAME:
		return
	var h: int = msg.hash
	if _local_hashes.has(hf):
		_compare_hash(hf, _local_hashes[hf], h)
	elif hf > _last_hash_frame and hf <= current_frame + HASH_HISTORY:
		_remote_hashes[hf] = h


# --- Хеші ---

## Чи треба рахувати хеш стану після кадру frame (частота hash_interval).
func wants_hash(frame: int) -> bool:
	return frame % hash_interval == 0


## Хеш стану Sim після кроку кадру frame (Sim.state_hash). Звіряється з хешем напарника, щойно обидва є.
func record_hash(frame: int, h: int) -> void:
	_local_hashes[frame] = h
	_last_hash_frame = maxi(_last_hash_frame, frame)
	_local_hashes.erase(frame - HASH_HISTORY)
	if _remote_hashes.has(frame):
		_compare_hash(frame, h, _remote_hashes[frame])
		_remote_hashes.erase(frame)
	# Хеші напарника для кадрів, які ми пропустили (інша частота хешу), не чекаємо вічно
	if _remote_hashes.size() > HASH_HISTORY:
		for k: int in _remote_hashes.keys():
			if k < frame - HASH_HISTORY:
				_remote_hashes.erase(k)


func _compare_hash(frame: int, mine: int, theirs: int) -> void:
	if mine == theirs:
		return
	var first := desync_frame < 0
	if first or frame < desync_frame:
		desync_frame = frame
	if first:
		desync_detected.emit(frame)


## Прибирає свої кадри, які вже ступлені й підтверджені напарником; останній запланований лишається (носій пакета).
func _prune_local() -> void:
	var keep_from := mini(mini(current_frame, _acked + 1), _local_next - 1)
	while _local_low < keep_from:
		_local.erase(_local_low)
		_local_low += 1
