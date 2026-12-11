class_name RollbackNet
extends RefCounted
## Мережевий шар rollback для одного ПК (P7 крок 4, ADR-0015, docs/design/online-p7.md): між RollbackSession (ядро:
## передбачення, відкат, повтор) і NetSession (рукостискання, транспорт, PING, тайм-аути). Роль — як у Lockstep для P6:
## пакети INPUT зі своїх кадрів, ack, прийом кадрів напарника, звірка хешів підтверджених кадрів, облік пакетів.
## Чиста логіка: без вузлів, часу рушія й мережі — байти відправляє і приносить власник (NetSession, тест).
##
## Створює NetSession на START (протокол v4) з параметрами хоста: input_delay і max_prediction однакові на обох ПК,
## а отже й command_lead сесії — інакше команди сесії застосовувались би на різних кадрах (тихий розсинхрон). Сам
## RollbackSession будується в begin(flow), коли гра завантажила кімнату (сигнал NetSession.started), — лише з цих
## параметрів, ззовні їх не задати.
##
## Пакет INPUT (формат P6, NetProtocol.encode_input): до 16 своїх кадрів від найстарішого, якого напарник ще не
## підтвердив (дублювання непідтверджених; при відставанні понад 16 — чергування «найстаріші / найновіші», як у
## Lockstep: NetProtocol.input_window_from), ack = RollbackSession.remote_confirmed(), хеш найновішого свого
## ПІДТВЕРДЖЕНОГО кадру (передбачені кадри не звіряються), u16 seq. Протокол несе одну команду на кадр: push_local
## приймає рівно одну, а якщо в кадрі сесії їх більше (хтось подав масив напряму в RollbackSession), пакет не
## збирається — Fault.LOCAL_COMMANDS замість тихої втрати команди на одному ПК.
##
## Звірка хешів: щотіку після advance() свої хеші нових підтверджених кадрів (RollbackSession.confirmed_hash) ідуть в
## історію на HASH_HISTORY кадрів; хеш напарника порівнюється з нашим для того самого кадру — одразу, якщо наш уже є,
## або коли наш кадр підтвердиться. Перша розбіжність — Fault.DESYNC, desync_frame і сигнал desync_detected(кадр) —
## точка для дампу розсинхрону (крок 9). Те саме для порушень у RollbackSession (Fault.SESSION). Усе це звичайні
## перевірки, що працюють і в release (не assert); після будь-якої помилки сесія стоїть (advance() → false).
##
## Валідація вхідного: зламані пакети (не розібрав NetProtocol.decode, рахує NetSession), пакети з невідомою командою
## сесії чи з ack далі за свій останній запланований кадр відкидаються цілком; кадри поза вікном історії відкидає
## RollbackSession.add_remote_input; хеші — лише для кадрів у розумному вікні.
##
## Після помилки цей ПК замовкає, тож напарник мусить дізнатися явно: NetSession, підписана на failed, шле BYE(DESYNC)
## надійним каналом і завершує сесію (End.DESYNC), напарник — End.PARTNER_DESYNC. Інакше при асиметричній затримці
## напарник міг би не отримати жодного розбіжного хешу й стояв би на «Чекаємо напарника» (PING тримає зв'язок живим).
##
## «Чекаємо напарника» (waiting_for_partner): сесія стоїть (ліміт передбачення, advance() → false) WAIT_NOTICE_TICKS
## тіків поспіль або від напарника тиша NetSession.WAIT_NOTICE_USEC — як у P6.
##
## Типовий цикл ПК на тіку 60 Гц: NetSession.update() (пакети INPUT → receive_message); якщо wants_local_input() —
## push_local(ввід, команда); advance(); забрати session.take_effects(); NetSession.send_input(make_input_packet()).

## Сигнал: хеш підтвердженого кадру frame у напарника не такий, як у нас.
signal desync_detected(frame: int)
## Сигнал: сесія зупинилась через помилку (Fault) на кадрі frame — розсинхрон чи порушення інваріанту.
signal failed(kind: int, frame: int)

## Чому сесія стоїть назавжди: розсинхрон хешів; порушення інваріанту RollbackSession (RollbackSession.Fault у
## session_fault); у кадрі свого вводу більше команд, ніж несе протокол.
enum Fault { NONE, DESYNC, SESSION, LOCAL_COMMANDS }

## Скільки останніх своїх хешів підтверджених кадрів пам'ятаємо для звірки (≈4 с при 60 Гц): хеш напарника приходить
## із запізненням на RTT, а пакети губляться.
const HASH_HISTORY := 256
## Скільки останніх станів підтверджених кадрів тримаємо для дампу розсинхрону (2 с при 60 Гц): розбіжність хешів
## виявляється із запізненням на RTT, а напарник дізнається про неї з BYE ще пізніше — стан кадру розбіжності має
## дожити до дампу на обох ПК. Це лише посилання на знімки, які сесія однаково робить щокадру (нових копій немає).
const STATE_HISTORY := 120
## Скільки тіків поспіль без кадру, щоб показати «Чекаємо напарника…» (1 с): коротші зупинки — просто гикання.
const WAIT_NOTICE_TICKS := 60
## Найбільша затримка вводу rollback, яку приймає START (10 кадрів ≈ 167 мс): більша не має сенсу з передбаченням, а
## зламаний START не має створити сесію з дивними параметрами.
const MAX_INPUT_DELAY := 10
## Найбільший ліміт передбачення, який приймає START (15 кадрів ≈ 250 мс): глибший відкат — це вже помітні стрибки
## героїв, а історія кадрів (RollbackSession.history_frames) росте втричі швидше.
const MAX_PREDICTION_LIMIT := 15
## Найбільший номер команди сесії, який може прийти в кадрі (NetProtocol.Cmd); більший — зламаний пакет.
const MAX_CMD := NetProtocol.Cmd.NEXT_ROOM

var local_slot := 0
var remote_slot := 1
var input_delay := RollbackSession.INPUT_DELAY
var max_prediction := RollbackSession.MAX_PREDICTION
## Ядро rollback; null до begin().
var session: RollbackSession

## Помилка, що зупинила сесію (Fault), її кадр, і для Fault.SESSION — RollbackSession.Fault.
var fault := Fault.NONE
var fault_frame := -1
var session_fault := RollbackSession.Fault.NONE
## Перший кадр, на якому хеші розійшлися (−1 — розсинхрону немає), і хеші цього кадру: свій і напарника (для дампу).
var desync_frame := -1
var desync_local_hash := 0
var desync_remote_hash := 0
## Останній кадр, на якому хеші обох ПК збіглися, і сам хеш (−1 — ще не звіряли).
var last_checked_frame := -1
var last_checked_hash := 0

## Лічильники для налагоджувального HUD і тестів: пакети INPUT напарника (усі, що розібрались); зламані (рахує
## NetSession, що розбирає пакети сам, і receive_message — пакети з невідомою командою); номери пакетів (PacketSeq).
var packets_received := 0
var packets_rejected := 0
var rx_seq := PacketSeq.new()
## Тіки без кадру поспіль і всього.
var stall_ticks := 0
var total_stalls := 0

## Напарник підтвердив наші кадри до цього включно.
var _acked := -1
## Найбільший кадр напарника з будь-якого пакета (для оцінки переваги кадрів).
var _remote_max := -1
## Номер наступного свого пакета INPUT (u16 у пакеті).
var _tx_seq := 0
## Свої хеші підтверджених кадрів (кадр → хеш) і хеші напарника, для яких свого ще немає.
var _local_hashes := {}
var _remote_hashes := {}
## До якого кадру включно свої підтверджені хеші вже забрано з сесії; найновіший кадр зі своїм хешем; найменший кадр,
## що ще може лежати в _local_hashes.
var _hash_pulled := -1
var _last_hash_frame := -1
var _hash_low := 0
## Стани GameFlow після підтверджених кадрів (кадр → GameFlow.save_state) за STATE_HISTORY кадрів і до якого кадру
## включно їх уже забрано з кільця знімків сесії.
var _states := {}
var _state_pulled := -1


func _init(local_slot_value: int, input_delay_value: int = RollbackSession.INPUT_DELAY,
		max_prediction_value: int = RollbackSession.MAX_PREDICTION) -> void:
	assert(params_valid(input_delay_value, max_prediction_value), "RollbackNet: параметри поза межами")
	local_slot = local_slot_value
	remote_slot = 1 - local_slot_value
	input_delay = input_delay_value
	max_prediction = max_prediction_value


## Чи можна грати rollback із такими параметрами START (перевіряють і хост, і гість).
static func params_valid(delay: int, prediction: int) -> bool:
	return delay >= 0 and delay <= MAX_INPUT_DELAY and prediction >= 1 and prediction <= MAX_PREDICTION_LIMIT


## Створює RollbackSession над flow з параметрами START (раз; повторний виклик повертає ту саму сесію). Частота хешу —
## константа протоколу NetProtocol.HASH_INTERVAL, однакова на обох ПК.
func begin(flow: GameFlow) -> RollbackSession:
	if session != null:
		return session
	session = RollbackSession.new(flow, local_slot, input_delay, max_prediction, NetProtocol.HASH_INTERVAL)
	# Перші input_delay кадрів обидва ПК знають наперед (нейтральні): вони вважаються підтвердженими
	_acked = input_delay - 1
	_remote_max = input_delay - 1
	return session


## Сесія створена й не зупинена помилкою.
func is_running() -> bool:
	return session != null and fault == Fault.NONE


# --- Свій ввід і кадри ---

## Чи чекає сесія свого вводу на цьому тіку.
func wants_local_input() -> bool:
	return is_running() and session.wants_local_input()


## Свій ввід і ОДНА команда сесії (протокол несе одну на кадр) на наступний кадр. Аргумент обрізається до u16 так
## само, як у пакеті, — щоб свій ПК не застосував інше число, ніж отримає напарник. Невідома команда відкидається
## (помилка коду гри) до планування, тож обидва ПК однаково її не бачать. Повертає кадр або −1.
func push_local(inp: Dictionary, cmd: int = NetProtocol.Cmd.NONE, arg: int = 0) -> int:
	if not wants_local_input():
		return -1
	var commands: Array = []
	if cmd < 0 or cmd > MAX_CMD:
		push_error("RollbackNet.push_local: невідома команда сесії %d — відкинуто" % cmd)
	elif cmd != NetProtocol.Cmd.NONE:
		commands.append({"cmd": cmd, "arg": arg & 0xffff})
	return session.add_local_input(inp, commands)


## Крок сесії на тіку: відкат і повтор, якщо треба, і новий кадр (RollbackSession.advance), далі звірка хешів нових
## підтверджених кадрів. false — кадр не симульовано (ліміт передбачення, немає свого вводу або сесія зупинена).
func advance() -> bool:
	if not is_running():
		return false
	var ok := session.advance()
	if session.fault != RollbackSession.Fault.NONE:
		session_fault = session.fault
		_fail(Fault.SESSION, session.fault_frame)
		return false
	_pull_hashes()
	# Розсинхрон, виявлений на своїх нових підтверджених хешах: кадр уже симульовано, але тік не рахується кроком —
	# сесія стоїть, а власник не показує записи цього тіку
	if fault != Fault.NONE:
		return false
	if ok:
		stall_ticks = 0
	else:
		stall_ticks += 1
		total_stalls += 1
	return ok


## Гра стоїть через напарника вже помітно довго: сесія без кадру WAIT_NOTICE_TICKS тіків поспіль (ліміт передбачення)
## або від напарника тиша silence_usec ≥ NetSession.WAIT_NOTICE_USEC. Після помилки — ні (там свій напис).
func waiting_for_partner(silence_usec: int) -> bool:
	if fault != Fault.NONE:
		return false
	return stall_ticks >= WAIT_NOTICE_TICKS or silence_usec >= NetSession.WAIT_NOTICE_USEC


## Своя перевага кадрів у знаку GGPO (як Lockstep.local_frame_advantage): на скільки кадрів ми ПОЗАДУ напарника.
## Для FrameSync (вирівнювання годинників підключає джерело кадрів, крок 5/8).
func local_frame_advantage(rtt_ms: float) -> int:
	if session == null:
		return 0
	var remote_now := _remote_max - input_delay + roundi(maxf(rtt_ms, 0.0) * 0.5 / Lockstep.FRAME_MS)
	return remote_now - session.current_frame


## Частка загублених пакетів напарника, 0..1.
func packet_loss() -> float:
	return rx_seq.loss()


# --- Пакети ---

## Пакет INPUT для відправки (ненадійним каналом, щотіку; див. опис класу). Порожній — нема чого слати (сесії ще
## немає, жодного свого кадру або помилка).
func make_input_packet() -> PackedByteArray:
	if not is_running():
		return PackedByteArray()
	var next := session.local_next()
	if next <= 0:
		return PackedByteArray() # затримка 0 і ще жодного свого кадру
	# Найстаріший непідтверджений, який ще є в історії сесії (старіші справний напарник уже має)
	var oldest := clampi(_acked + 1, 0, next - 1)
	while oldest < next - 1 and session.local_frame(oldest).is_empty():
		oldest += 1
	var from := NetProtocol.input_window_from(oldest, next, _tx_seq)
	var to := mini(from + NetProtocol.MAX_FRAMES_PER_PACKET, next) # не включно
	var frames: Array[Dictionary] = []
	for f in range(from, to):
		var lf := session.local_frame(f)
		if lf.is_empty():
			break # історія прибирається лише з найстаріших кадрів, тож після oldest дір немає; захист від них
		var cmds: Array = lf.commands
		if cmds.size() > 1:
			_fail(Fault.LOCAL_COMMANDS, f)
			return PackedByteArray()
		var cmd := int(cmds[0].cmd) if not cmds.is_empty() else NetProtocol.Cmd.NONE
		var arg := int(cmds[0].arg) if not cmds.is_empty() else 0
		frames.append({"input": lf.input, "cmd": cmd, "arg": arg})
	if frames.is_empty():
		return PackedByteArray()
	var ack := session.remote_confirmed()
	var hf := _last_hash_frame if _last_hash_frame >= 0 else NetProtocol.NO_FRAME
	var h: int = _local_hashes.get(_last_hash_frame, 0)
	var seq := _tx_seq
	_tx_seq = (_tx_seq + 1) & 0xffff
	return NetProtocol.encode_input(from, frames, ack if ack >= 0 else NetProtocol.NO_FRAME, hf, h, seq)


## Приймає розібраний пакет INPUT (NetProtocol.decode). Пакет із невідомою командою або ack на наш кадр, якого ми ще
## не запланували (справний напарник такого не має), відкидається цілком: сміттєвий ack інакше назавжди вимкнув би
## перевідправку наших непідтверджених кадрів.
func receive_message(msg: Dictionary) -> void:
	packets_received += 1
	rx_seq.track(int(msg.get("seq", 0)))
	if not is_running():
		return
	var frames: Array = msg.frames
	var ack: int = msg.ack_frame
	var bad := ack != NetProtocol.NO_FRAME and ack > session.local_next() - 1
	for fr: Dictionary in frames:
		if int(fr.cmd) > MAX_CMD:
			bad = true
	if bad:
		packets_rejected += 1
		return
	var from: int = msg.from_frame
	var newest := from + frames.size() - 1
	if newest > _remote_max and newest <= session.current_frame + session.history_frames():
		_remote_max = newest
	for i in frames.size():
		var fr: Dictionary = frames[i]
		var cmds: Array = []
		if int(fr.cmd) != NetProtocol.Cmd.NONE:
			cmds.append({"cmd": int(fr.cmd), "arg": int(fr.arg)})
		session.add_remote_input(from + i, fr.input, cmds)
	# Ack наших кадрів (не далі за останній запланований — перевірено вище)
	if ack != NetProtocol.NO_FRAME and ack > _acked:
		_acked = ack
	# Хеш підтвердженого кадру напарника
	var hf: int = msg.hash_frame
	if hf == NetProtocol.NO_FRAME:
		return
	var h: int = msg.hash
	if _local_hashes.has(hf):
		_compare_hash(hf, _local_hashes[hf], h)
	elif hf > _hash_pulled and hf <= session.current_frame + session.history_frames():
		_remote_hashes[hf] = h


# --- Діагностика (дамп розсинхрону, P7 крок 9) ---

## Свої хеші підтверджених кадрів, що ще в історії: кадр → хеш (копія).
func local_hashes() -> Dictionary:
	return _local_hashes.duplicate()


## Хеші напарника для кадрів, які в нас ще не підтверджені: кадр → хеш (копія).
func pending_remote_hashes() -> Dictionary:
	return _remote_hashes.duplicate()


## Стани GameFlow (GameFlow.save_state) після підтверджених кадрів, які ще є в історії: кадр → стан. Разом із
## найновішим підтвердженим кадром, якщо його знімок ще не забрано (це поточний стан сесії). Стани не копіюються:
## знімки незмінні, читати можна, змінювати — ні.
func confirmed_states() -> Dictionary:
	var out := _states.duplicate()
	if session != null:
		for f in range(_state_pulled + 1, session.confirmed_frame() + 1):
			var st := session.state_after(f)
			if not st.is_empty():
				out[f] = st
	return out


# --- Хеші ---

## Забирає свої хеші нових підтверджених кадрів і звіряє з тими, що вже прийшли від напарника.
func _pull_hashes() -> void:
	var cf := session.confirmed_frame()
	# Стани підтверджених кадрів для дампу — до звірки, щоб стан кадру розбіжності вже був в історії. Знімок початку
	# кадру f + 1 з'являється, коли той кадр симульовано; останній симульований кадр чекає наступного тіку
	while _state_pulled < cf and _state_pulled + 2 < session.current_frame:
		_state_pulled += 1
		var st := session.state_after(_state_pulled)
		if not st.is_empty():
			_states[_state_pulled] = st
		_states.erase(_state_pulled - STATE_HISTORY)
	while _hash_pulled < cf and fault == Fault.NONE:
		_hash_pulled += 1
		var f := _hash_pulled
		var h := session.confirmed_hash(f) if session.wants_hash(f) else 0
		if h == 0:
			_remote_hashes.erase(f) # тут хеш не рахується — не чекати його вічно
			continue
		_local_hashes[f] = h
		_last_hash_frame = f
		if _remote_hashes.has(f):
			_compare_hash(f, h, _remote_hashes[f])
			_remote_hashes.erase(f)
	while _hash_low < _hash_pulled - HASH_HISTORY:
		_local_hashes.erase(_hash_low)
		_hash_low += 1


func _compare_hash(frame: int, mine: int, theirs: int) -> void:
	if mine == theirs:
		if frame > last_checked_frame:
			last_checked_frame = frame
			last_checked_hash = mine
		return
	if desync_frame < 0 or frame < desync_frame:
		desync_frame = frame
		desync_local_hash = mine
		desync_remote_hash = theirs
	if fault == Fault.NONE:
		desync_detected.emit(frame)
	_fail(Fault.DESYNC, frame)


## Перша помилка: запам'ятати, повідомити і зупинити сесію.
func _fail(kind: Fault, frame: int) -> void:
	if fault != Fault.NONE:
		return
	fault = kind
	fault_frame = frame
	push_warning("RollbackNet: %s на кадрі %d — сесію зупинено" % [Fault.keys()[kind], frame])
	failed.emit(kind, frame)
