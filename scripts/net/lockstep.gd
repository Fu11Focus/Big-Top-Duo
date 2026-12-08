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
## Тривалість кадру Sim, мс (60 Гц): переводить RTT у кадри для оцінки, на якому кадрі напарник зараз.
const FRAME_MS := Sim.STEP * 1000.0
## Скільки останніх номерів пакетів пам'ятаємо, щоб відрізнити повтор від запізнілого (біти int64).
const SEQ_WINDOW := 64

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
## Зламані пакети від напарника (не розібралися NetProtocol.decode): рахує receive() або власник, що розбирає сам
## (NetSession).
var packets_rejected := 0
## Пакети INPUT напарника: унікальні, повтори (той самий номер удруге) і запізнілі понад SEQ_WINDOW (не враховані).
var packets_unique := 0
var packets_duplicate := 0
var packets_too_old := 0
## Останній кадр, на якому хеші обох ПК збіглися, і сам хеш (−1 — ще не звіряли).
var last_checked_frame := -1
var last_checked_hash := 0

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
## Найбільший кадр напарника з будь-якого пакета (його local_next − 1 на момент відправки).
var _remote_max := -1
## Номер наступного свого пакета INPUT (u16 у пакеті).
var _tx_seq := 0
## Облік номерів пакетів напарника: найбільший (розгорнутий за модулем 2^16), перший і вікно отриманих:
## біт i — пакет _rx_top − i уже був.
var _rx_top := -1
var _rx_first := -1
var _rx_window := 0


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
	_remote_max = input_delay - 1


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


# --- Годинники (вирівнювання, крок 10) ---

## Оцінка кадру, який напарник ступає зараз (GGPO UdpProtocol::SetLocalFrameNumber, udp_proto.cpp). Напарник шле пакет
## щотіку після push_local, тож найбільший кадр у пакеті — його current_frame + input_delay на момент відправки;
## відтоді минуло ≈ RTT/2. GGPO додає до останнього кадру напарника весь RTT і затримку вводу не віднімає: сталий зсув
## однаковий на обох ПК і скорочується в різниці переваг. Ми рахуємо справжню оцінку (−input_delay, +RTT/2), щоб число
## в HUD означало реальний кадр напарника; до того ж половина RTT удвічі менш чутлива до різниці замірів RTT на двох ПК.
func remote_frame_estimate(rtt_ms: float) -> int:
	return _remote_max - input_delay + roundi(maxf(rtt_ms, 0.0) * 0.5 / FRAME_MS)


## Своя перевага кадрів у знаку GGPO (udp_proto.cpp: «how many frames *behind* the other guy we are»): на скільки
## кадрів ми ПОЗАДУ напарника; від'ємна — ми попереду. Рахувати до push_local і advance() цього тіку (так робить
## LockstepFrameSource): напарник шле пакет щотіку після свого push_local, тож його оцінка зсунута на той самий
## сталий кадр, що й наша, і в різниці переваг (FrameSync) зсув скорочується. Іде в FrameSync і в PING напарнику.
func local_frame_advantage(rtt_ms: float) -> int:
	return remote_frame_estimate(rtt_ms) - current_frame


## Частка загублених пакетів напарника, 0..1 (з початку сесії; запізнілі, що таки дійшли, втратою не рахуються;
## пакети з номером до першого отриманого не рахуються ні в очікуваних, ні в унікальних).
func packet_loss() -> float:
	if _rx_top < 0:
		return 0.0
	var expected := _rx_top - _rx_first + 1
	return clampf(float(expected - packets_unique) / float(expected), 0.0, 1.0)


# --- Пакети ---

## Пакет INPUT для відправки (ненадійним каналом, щотіку): до MAX_FRAMES_PER_PACKET непідтверджених своїх кадрів
## поспіль, ack на ввід напарника й останній свій хеш. Якщо все підтверджено — лише останній кадр (носій ack і хешу).
##
## Яке вікно кадрів: якщо непідтверджених ≤ MAX_FRAMES_PER_PACKET — усі. Якщо більше (серія втрат при великій затримці
## вводу або RTT понад ≈16 кадрів), пакети чергуються: непарний номер — найстаріші _acked + 1.. (напарник стоїть саме на
## найстарішому непідтвердженому, і без нього пізніші кадри йому не потрібні; раніше вікно завжди бралося з кінця, і
## при затримці ≥ 8 кадр, загублений у всіх 16 пакетах, що його несли, більше не відправлявся ніколи — обидва ПК чекали
## вічно), парний — найновіші (інакше за RTT понад 16 кадрів новий кадр ішов би лише після ack на кадр на 16 раніше:
## пропускна здатність 16 кадрів за RTT, гра сповільнювалась би, а оцінка кадру напарника для вирівнювання старіла б).
## Найстаріший непідтверджений кадр іде в кожному другому пакеті, тож ack рухається за будь-якої затримки й тривалості
## втрат, щойно пакети знову доходять.
func make_input_packet() -> PackedByteArray:
	var oldest := clampi(_acked + 1, _local_low, _local_next - 1)
	var from := oldest
	if _local_next - oldest > NetProtocol.MAX_FRAMES_PER_PACKET and (_tx_seq & 1) == 0:
		from = _local_next - NetProtocol.MAX_FRAMES_PER_PACKET
	var to := mini(from + NetProtocol.MAX_FRAMES_PER_PACKET, _local_next) # не включно
	var frames: Array[Dictionary] = []
	for f in range(from, to):
		frames.append(_local[f])
	var ack := _remote_contig if _remote_contig >= 0 else NetProtocol.NO_FRAME
	var hf := _last_hash_frame if _last_hash_frame >= 0 else NetProtocol.NO_FRAME
	var h: int = _local_hashes.get(_last_hash_frame, 0)
	var seq := _tx_seq
	_tx_seq = (_tx_seq + 1) & 0xffff
	return NetProtocol.encode_input(from, frames, ack, hf, h, seq)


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
	_track_seq(int(msg.get("seq", 0)))
	# Кадри напарника: старі (уже ступлені) і наявні пропускаємо; задалеко вперед справний напарник не відправить
	var from: int = msg.from_frame
	var frames: Array = msg.frames
	var horizon := current_frame + 2 * input_delay + 2
	var newest := from + frames.size() - 1
	if newest > _remote_max and newest <= horizon:
		_remote_max = newest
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
		if frame > last_checked_frame:
			last_checked_frame = frame
			last_checked_hash = mine
		return
	var first := desync_frame < 0
	if first or frame < desync_frame:
		desync_frame = frame
	if first:
		desync_detected.emit(frame)


## Облік номера пакета напарника (u16 за модулем): унікальний, повтор чи надто старий.
func _track_seq(seq: int) -> void:
	if _rx_top < 0:
		_rx_top = seq
		_rx_first = seq
		_rx_window = 1
		packets_unique = 1
		return
	# Різниця з найбільшим за модулем 2^16 у межах −32768..32767
	var delta := ((seq - (_rx_top & 0xffff) + 0x8000) & 0xffff) - 0x8000
	if delta > 0:
		_rx_window = (_rx_window << delta) | 1 if delta < SEQ_WINDOW else 1
		_rx_top += delta
		packets_unique += 1
		return
	var back := -delta
	if back >= SEQ_WINDOW:
		packets_too_old += 1
	elif (_rx_window & (1 << back)) != 0:
		packets_duplicate += 1
	else:
		_rx_window |= 1 << back
		packets_unique += 1
		# Запізнілий пакет, відправлений раніше за перший отриманий: розширюємо облік назад, інакше він рахувався б
		# унікальним поза очікуваним діапазоном і занижував би втрату
		_rx_first = mini(_rx_first, _rx_top - back)


## Прибирає свої кадри, які вже ступлені й підтверджені напарником; останній запланований лишається (носій пакета).
func _prune_local() -> void:
	var keep_from := mini(mini(current_frame, _acked + 1), _local_next - 1)
	while _local_low < keep_from:
		_local.erase(_local_low)
		_local_low += 1
