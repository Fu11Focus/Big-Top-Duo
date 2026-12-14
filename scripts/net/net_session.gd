class_name NetSession
extends RefCounted
## Мережева сесія двох ПК (крок 7 P6, ADR-0014): рукостискання, вибір ролей, старт, PING/PONG, тайм-аут і вихід.
## Поверх будь-якого NetTransport (ENet у грі, LoopbackTransport у тестах). Lockstep і Sim про мережу не знають:
## сесія лише створює на START Lockstep (P6) або RollbackNet (P7, ADR-0015) і передає в нього пакети INPUT.
##
## Режим гри обирає хост (use_rollback) і передає в START (протокол v4): max_prediction 0 — lockstep, інакше rollback
## з цим лімітом передбачення і затримкою вводу хоста. Гість бере обидва числа зі START (своїх налаштувань не
## застосовує), тож command_lead rollback на обох ПК однаковий; невалідні параметри — BAD_START.
##
## Час сюди подає власник (update(now_usec)): у грі — Time.get_ticks_usec(), у тесті — змодельований годинник. Сам
## клас часу рушія не читає, тож увесь потік сесії відтворюється headless.
##
## Потік:
##   CONNECTING  хост чекає гостя; гість чекає з'єднання ENet (не довше CONNECT_TIMEOUT_USEC).
##   HANDSHAKE   гість шле HELLO(версія протоколу в заголовку, версія Godot, хеш даних); хост відповідає WELCOME або
##               REJECT(причина) і завершує сесію. Хеш даних DATA_HASH_ERROR з будь-якого боку — REJECT(DATA).
##   ROLES       кожен обирає роль сам (Sim.HEAVY / Sim.LIGHT) і закріплює її. Арбітр — хост: гість шле ROLE_PICK,
##               хост відповідає знімком ROLE_STATE; якщо роль уже закріпив напарник, той, хто закріплює другим, отримує
##               відмову (гість — ROLE_DENIED, хост — локально) і обирає іншу. Обидва закріпили різні — хост шле START.
##   STARTING    START(room_index, input_delay, host_role, guest_role, max_prediction): обидва створюють Lockstep або
##               RollbackNet (local_slot = своя роль), сигнал started (гра завантажує кімнату; у rollback — ще й
##               RollbackNet.begin(flow)), шлють READY.
##   PLAYING     READY відправлено й отримано: кадри з 0, ввід — через LockstepFrameSource чи RollbackFrameSource.
##   ENDED       BYE, REJECT, тайм-аут чи розрив — end_reason; гра повертається в локальний режим.
##
## Тайм-аут: TIMEOUT_USEC без жодного пакета після з'єднання — BYE(TIMEOUT) і кінець. Щоб тиша не була нормою,
## PING іде кожні PING_INTERVAL_USEC (до старту гри — частіше, PING_INTERVAL_SETUP_USEC). Уже після WAIT_NOTICE_USEC
## тиші гра показує «Чекаємо напарника…» (silence_usec), але сесію не рве: вікно напарника могли просто тягнути.
## Рукостискання має власний ліміт HANDSHAKE_TIMEOUT_USEC: PING-и тишу перебивають, а HELLO чи WELCOME міг не дійти.
##
## Затримка вводу (крок 10): хост, створений з AUTO_INPUT_DELAY, обирає її на START за RTT і його розкидом, виміряними
## PING-ами під час вибору ролей (choose_input_delay), і передає в START — тож на обох ПК вона однакова. START не
## відправляється, доки немає MIN_RTT_SAMPLES замірів. Посеред гри затримка не змінюється.
##
## RTT: PING/PONG ідуть ненадійним каналом. На надійному загублений чи затриманий пакет керування (ENet перевідправляє
## його лише за тайм-аутом, ≈ сотні мс) затримує й усі наступні, і замір роздувається до 500+ мс — а на старті сесії
## одна така втрата виводила б автозатримку в максимум на всю гру. На ненадійному загублений PING просто не дає заміру.
## Повтори й запізнілі PONG (мітка не новіша за останню прийняту) відкидаються. Типовий RTT і розкид — стійкі: медіана
## й медіанне абсолютне відхилення (rtt_stats), тож поодинокі сплески їх не зсувають.

## Стан змінився (State).
signal state_changed(state: int)
## START оброблено, Lockstep створено: час завантажити кімнату room_index (до відправки READY).
signal started
## Сесію завершено (End). Транспорт уже закрито.
signal ended(reason: int)
## Rollback на цьому ПК зупинився помилкою (RollbackNet.failed: розсинхрон чи порушення інваріанту) — до BYE(DESYNC) і
## ended: стан RollbackSession ще той, що на момент помилки (точка для дампу розсинхрону, крок 9 P7). Напарник пише
## свій дамп на ended(End.PARTNER_DESYNC): кадр і хеш із BYE — у partner_desync_frame / partner_desync_hash.
signal rollback_failed(kind: int, frame: int)

enum State { CONNECTING, HANDSHAKE, ROLES, STARTING, PLAYING, ENDED }
## Чому сесія скінчилась (для повідомлення гравцю).
## DESYNC — у rollback на цьому ПК розсинхрон чи помилка сесії (RollbackNet.failed): BYE(DESYNC) напарнику, кінець.
enum End { NONE, LOCAL_QUIT, PARTNER_QUIT, TIMEOUT, CONNECT_FAILED, DISCONNECTED, PARTNER_DESYNC, REJECTED, BAD_START,
		DESYNC }

## Скільки чекати хоч якогось пакета від напарника, перш ніж вважати зв'язок втраченим і грати далі локально (10 с):
## довше, ніж будь-яке гикання Wi-Fi чи перетягування вікна, але гравець не сидить перед завислою грою вічно.
const TIMEOUT_USEC := 10_000_000
## Після скількох мкс тиші показувати «Чекаємо напарника…» (1 с): коротші паузи гравець і так сприймає як гикання.
const WAIT_NOTICE_USEC := 1_000_000
## Скільки гість чекає з'єднання з хостом (5 с).
const CONNECT_TIMEOUT_USEC := 5_000_000
## Скільки щонайбільше триває рукостискання (HELLO → WELCOME) після з'єднання (10 с). PING-и напарника тишу
## перебивають, тож без цього ліміту сесія, чий HELLO чи WELCOME так і не дійшов, стояла б у HANDSHAKE вічно.
const HANDSHAKE_TIMEOUT_USEC := 10_000_000
## Як часто слати PING під час гри (0,25 с): RTT і розкид для HUD і вирівнювання годинників, і щоб напарник не вважав
## нас зниклими.
const PING_INTERVAL_USEC := 250_000
## Як часто слати PING до старту гри (0,1 с): за кілька секунд вибору ролей набирається досить замірів для затримки.
const PING_INTERVAL_SETUP_USEC := 100_000
## Скільки останніх замірів RTT тримаємо для медіани й розкиду (≈4 с гри, 1,6 с до старту).
const RTT_HISTORY := 16
## Значення затримки для конструктора: «обрати за RTT на START» (лише хост).
const AUTO_INPUT_DELAY := 0
## Rollback-автозатримка: не менше 1 кадру (≈17 мс) — свій ввід іде в мережу на кадр раніше, ніж потрібен, і напарник
## частіше вгадує його без відкату.
const MIN_AUTO_ROLLBACK_DELAY := 1
## Rollback-автозатримка: не більше 3 кадрів (50 мс) — далі керування платформера стає «ватним»; решту затримки
## мережі маскує передбачення (ADR-0015).
const MAX_AUTO_ROLLBACK_DELAY := 3
## Rollback-автозатримка за типовим RTT (rtt_avg_ms — попри назву, це медіана замірів), як заведено в rollback-іграх: до цього RTT (мс) — 1 кадр (LAN,
## одне місто), від нього — 2 кадри.
const ROLLBACK_DELAY_2_RTT_MS := 30.0
## Від цього RTT (мс) — 3 кадри: кожен кадр затримки на кадр скорочує відкати дій напарника й на кадр звільняє вікно
## передбачення для сплесків мережі.
const ROLLBACK_DELAY_3_RTT_MS := 100.0
## Без скількох замірів RTT хост не відправляє START при автозатримці (≈0,8 с PING-ів до старту, поки гравці ще на
## екрані ролей): з восьми замірів медіана витримує до трьох сплесків.
const MIN_RTT_SAMPLES := 8
## Множник, що переводить медіанне абсолютне відхилення в оцінку стандартного відхилення (для нормального розподілу
## σ ≈ 1,4826 × MAD): розкид RTT у тих самих одиницях, що й раніше «середнє відхилення».
const MAD_TO_SIGMA := 1.4826
## Автозатримка: менше не обираємо навіть у чудовій мережі (3 кадри ≈ 50 мс). Wi-Fi час від часу дає сплески на
## десятки мс, і на 1–2 кадрах гра б смикалась зупинками частіше, ніж гравець помітить зайві 17 мс відгуку.
const MIN_AUTO_INPUT_DELAY := 3
## Автозатримка: більше не обираємо (10 кадрів ≈ 167 мс): далі керування стає «ватним»; у такій мережі хай краще
## будуть зупинки, а гравці побачать RTT у HUD.
const MAX_AUTO_INPUT_DELAY := 10
## Автозатримка: скільки розкидів RTT (стійких σ) додаємо до RTT/2 як запас на запізнілі пакети.
const JITTER_MARGIN := 2.0
## Автозатримка: ще стільки кадрів запасу — вирівнювання годинників тримає перевагу лише в межах ≈±1 кадру.
const INPUT_DELAY_SLACK_FRAMES := 1

var transport: NetTransport
var is_host := false
## Версія Godot і хеш даних цього ПК (у грі — Engine.get_version_info().string і NetProtocol.data_hash()).
var godot_version := ""
var data_hash_value := NetProtocol.DATA_HASH_ERROR
## Хост: кімната й затримка, які піде в START. Гість: те, що прийшло в START.
var room_index := 0
var input_delay := Lockstep.DEFAULT_INPUT_DELAY

var state := State.CONNECTING
var end_reason := End.NONE
## Причина відмови (NetProtocol.Reject), якщо end_reason == REJECTED.
var reject_reason := 0
## Створюється на START.
var lockstep: Lockstep
## Останній виміряний RTT, мс (−1 — ще не міряли).
var rtt_ms := -1
## Типовий RTT (медіана) і розкид (MAD_TO_SIGMA × медіанне абсолютне відхилення) за RTT_HISTORY останніх замірів, мс
## (−1 / 0 — замірів ще немає). Стійкі до поодиноких сплесків (rtt_stats).
var rtt_avg_ms := -1.0
var jitter_ms := 0.0
## Хост обирає затримку на START за RTT (конструктор з AUTO_INPUT_DELAY).
var auto_input_delay := false
## Вирівнювання годинників (GGPO quality report): своя перевага кадрів, яку шлемо в кожному PING (її оновлює
## LockstepFrameSource щотіку), і остання перевага напарника з його PING (0 — ще не приходила). Знак GGPO: додатна —
## той, хто рахував, позаду.
var local_frame_advantage := 0
var remote_frame_advantage := 0

## Режим гри для START (лише хост; гість бере режим зі START): rollback замість lockstep. Задати до старту гри.
var use_rollback := false
## Ліміт передбачення rollback зі START (0 — lockstep). Хост: те, що піде в START.
var max_prediction := 0
## Хост: ліміт передбачення, який піде в START у режимі rollback (гість бере зі START). Задати до старту гри.
var rollback_max_prediction := RollbackSession.MAX_PREDICTION
## Створюється на START у режимі rollback (тоді lockstep == null).
var rollback: RollbackNet

## Вибір ролей. Хост тримає правду; гість — свій курсор і знімок від хоста.
var host_role := Sim.HEAVY
var host_locked := false
var guest_role := Sim.LIGHT
var guest_locked := false
## Гість: запит на закріплення відправлено, відповіді ще немає.
var lock_pending := false
## Останнє закріплення цього ПК відхилено (роль зайнята); скидається наступною дією гравця.
var denied := false
## Кадр і хеш із BYE(DESYNC) напарника (End.PARTNER_DESYNC): де він виявив розбіжність (−1 — не повідомив) і його
## хеш стану цього кадру (0 — немає). Для дампу розсинхрону на цьому ПК.
var partner_desync_frame := -1
var partner_desync_hash := 0
## Ролі, які прийшли в START (ця сесія — local_role, напарник — partner_role).
var local_role := -1
var partner_role := -1

## Друкувати зміни стану в журнал (у грі — так, у тестах — ні).
var log_enabled := false

var _now := 0
var _started_at := 0
## Коли почалось рукостискання (для HANDSHAKE_TIMEOUT_USEC).
var _handshake_at := 0
var _last_recv := 0
var _last_ping := 0
var _ready_sent := false
var _ready_got := false
## Останні заміри RTT, мс (кільце на RTT_HISTORY) і скільки їх усього.
var _rtt_samples := PackedInt32Array()
var _rtt_count := 0
## Мітка останнього прийнятого PONG (−1 — ще не було): повтори й запізнілі відповіді не дають замірів.
var _last_pong_stamp := -1


func _init(transport_value: NetTransport, host: bool, godot: String, data_hash: int,
		start_room: int = 0, delay: int = Lockstep.DEFAULT_INPUT_DELAY) -> void:
	transport = transport_value
	is_host = host
	godot_version = godot
	data_hash_value = data_hash
	room_index = start_room
	auto_input_delay = delay == AUTO_INPUT_DELAY
	input_delay = Lockstep.DEFAULT_INPUT_DELAY if auto_input_delay else delay
	transport.connected.connect(_on_connected)
	transport.disconnected.connect(_on_disconnected)


## Початок сесії в момент now_usec. Якщо транспорт уже з'єднаний (loopback), рукостискання починається одразу.
func start(now_usec: int) -> void:
	_now = now_usec
	_started_at = now_usec
	_last_recv = now_usec
	_last_ping = now_usec
	if transport.is_peer_connected():
		_on_connected()


## Крок сесії (60 Гц у грі): прийом пакетів, тайм-аути, PING, старт гри, коли ролі обрано.
func update(now_usec: int) -> void:
	if state == State.ENDED:
		return
	_now = now_usec
	for bytes in transport.poll():
		if state == State.ENDED:
			return
		_last_recv = _now
		_handle(bytes)
	if state == State.ENDED:
		return
	if state == State.CONNECTING:
		if not is_host and _now - _started_at > CONNECT_TIMEOUT_USEC:
			_end(End.CONNECT_FAILED)
		return
	if _now - _last_recv > TIMEOUT_USEC or (state == State.HANDSHAKE and _now - _handshake_at > HANDSHAKE_TIMEOUT_USEC):
		_send(NetProtocol.encode_bye(NetProtocol.Bye.TIMEOUT))
		_end(End.TIMEOUT)
		return
	var interval := PING_INTERVAL_USEC if state == State.PLAYING else PING_INTERVAL_SETUP_USEC
	if _now - _last_ping >= interval:
		_last_ping = _now
		transport.send(NetProtocol.encode_ping(_now_ms(), local_frame_advantage if state == State.PLAYING else 0), false)
	if is_host and state == State.ROLES and host_locked and guest_locked and host_role != guest_role \
			and (not auto_input_delay or _rtt_count >= MIN_RTT_SAMPLES):
		_start_game()
	transport.flush()


## Ввід кадрів (NetProtocol.encode_input від Lockstep чи RollbackNet) — ненадійним каналом. Порожній — пропускаємо.
func send_input(bytes: PackedByteArray) -> void:
	if bytes.is_empty():
		return
	if state == State.STARTING or state == State.PLAYING:
		transport.send(bytes, false)
		transport.flush() # не чекати наступного тіку: −до 16,7 мс затримки вводу в кожен бік


## Вийти із сесії з цього ПК: BYE напарнику, закрити транспорт.
func close(reason: int = NetProtocol.Bye.QUIT) -> void:
	if state == State.ENDED:
		return
	_send(NetProtocol.encode_bye(reason))
	_end(End.LOCAL_QUIT)


func is_playing() -> bool:
	return state == State.PLAYING


## Скільки мкс від напарника не було жодного пакета (на момент останнього update).
func silence_usec() -> int:
	return _now - _last_recv


## Скільки замірів RTT зроблено за сесію.
func rtt_sample_count() -> int:
	return _rtt_count


## Затримка вводу за RTT і розкидом: ceil((RTT/2 + JITTER_MARGIN × розкид) / кадр) + INPUT_DELAY_SLACK_FRAMES, у межах
## MIN_AUTO_INPUT_DELAY..MAX_AUTO_INPUT_DELAY. RTT, виміряний PING-ом, уже містить очікування тіків на обох кінцях
## (пакет розбирається раз на тік), як і шлях вводу, тож окремо їх не додаємо.
static func choose_input_delay(rtt_avg: float, jitter: float) -> int:
	var budget_ms := maxf(rtt_avg, 0.0) * 0.5 + JITTER_MARGIN * maxf(jitter, 0.0)
	var frames := ceili(budget_ms / Lockstep.FRAME_MS) + INPUT_DELAY_SLACK_FRAMES
	return clampi(frames, MIN_AUTO_INPUT_DELAY, MAX_AUTO_INPUT_DELAY)


## Затримка вводу rollback за типовим RTT (хост передає rtt_avg_ms — медіану замірів): 1 кадр до ROLLBACK_DELAY_2_RTT_MS, 2 кадри до ROLLBACK_DELAY_3_RTT_MS,
## далі 3. Розкид RTT тут не враховуємо (на відміну від lockstep): запізнілий пакет у rollback — це відкат, а не
## зупинка, а сплески покриває вікно передбачення.
static func choose_rollback_delay(rtt_avg: float, _jitter: float = 0.0) -> int:
	var frames := MIN_AUTO_ROLLBACK_DELAY
	if rtt_avg >= ROLLBACK_DELAY_3_RTT_MS:
		frames = 3
	elif rtt_avg >= ROLLBACK_DELAY_2_RTT_MS:
		frames = 2
	return clampi(frames, MIN_AUTO_ROLLBACK_DELAY, MAX_AUTO_ROLLBACK_DELAY)


# --- Вибір ролі (виклики з екрана вибору, лише в стані ROLES) ---

## Роль під курсором цього ПК.
func my_role() -> int:
	return host_role if is_host else guest_role


func my_locked() -> bool:
	return host_locked if is_host else guest_locked


func partner_cursor() -> int:
	return guest_role if is_host else host_role


func partner_locked() -> bool:
	return guest_locked if is_host else host_locked


## Ставить курсор на роль (поки роль не закріплена й запит не в дорозі).
func set_role_cursor(role: int) -> void:
	if state != State.ROLES or my_locked() or lock_pending or (role != Sim.HEAVY and role != Sim.LIGHT):
		return
	if role == my_role():
		return
	denied = false
	if is_host:
		host_role = role
		_send_role_state()
	else:
		guest_role = role
		_send(NetProtocol.encode_role_pick(guest_role, false))


## Закріпити роль під курсором. Хост вирішує одразу; гість чекає відповіді (lock_pending).
func confirm_role() -> void:
	if state != State.ROLES or my_locked() or lock_pending:
		return
	denied = false
	if is_host:
		if guest_locked and guest_role == host_role:
			denied = true # гість закріпив цю роль раніше
			return
		host_locked = true
		_send_role_state()
	else:
		lock_pending = true
		_send(NetProtocol.encode_role_pick(guest_role, true))


## Скасувати закріплення своєї ролі (поки гру не почато).
func cancel_role() -> void:
	if state != State.ROLES:
		return
	denied = false
	if is_host:
		if host_locked:
			host_locked = false
			_send_role_state()
	elif guest_locked or lock_pending:
		# Запит у дорозі теж скасовуємо: хост обробить ROLE_PICK(lock=false) після нього й зніме закріплення
		lock_pending = false
		guest_locked = false
		_send(NetProtocol.encode_role_pick(guest_role, false))


# --- Обробка пакетів ---

func _handle(bytes: PackedByteArray) -> void:
	var msg := NetProtocol.decode(bytes)
	if msg.is_empty():
		# Для налагоджувального HUD
		if lockstep != null:
			lockstep.packets_rejected += 1
		elif rollback != null:
			rollback.packets_rejected += 1
		return # чужий чи зламаний пакет (або іншої версії протоколу, крім HELLO)
	match int(msg.type):
		NetProtocol.Msg.INPUT:
			if lockstep != null:
				lockstep.receive_message(msg)
			elif rollback != null:
				rollback.receive_message(msg)
		NetProtocol.Msg.PING:
			transport.send(NetProtocol.encode_pong(int(msg.stamp)), false)
			remote_frame_advantage = int(msg.frame_advantage)
		NetProtocol.Msg.PONG:
			_on_pong(int(msg.stamp))
		NetProtocol.Msg.BYE:
			match int(msg.reason):
				NetProtocol.Bye.TIMEOUT:
					_end(End.TIMEOUT)
				NetProtocol.Bye.DESYNC:
					var bye_frame := int(msg.frame)
					partner_desync_frame = bye_frame if bye_frame != NetProtocol.NO_FRAME else -1
					partner_desync_hash = int(msg.hash)
					_end(End.PARTNER_DESYNC)
				_:
					_end(End.PARTNER_QUIT)
		NetProtocol.Msg.HELLO:
			if is_host and state == State.HANDSHAKE:
				_on_hello(msg)
		NetProtocol.Msg.WELCOME:
			if not is_host and state == State.HANDSHAKE:
				_set_state(State.ROLES)
				_send(NetProtocol.encode_role_pick(guest_role, false)) # показати хосту, де наш курсор
		NetProtocol.Msg.REJECT:
			if not is_host:
				reject_reason = int(msg.reason)
				_end(End.REJECTED)
		NetProtocol.Msg.ROLE_PICK:
			if is_host and state == State.ROLES:
				_on_role_pick(int(msg.role), bool(msg.lock))
		NetProtocol.Msg.ROLE_STATE:
			if not is_host and state == State.ROLES:
				host_role = int(msg.host_role)
				host_locked = bool(msg.host_locked)
				var was_locked := guest_locked
				guest_locked = bool(msg.guest_locked)
				if guest_locked:
					guest_role = int(msg.guest_role)
				if guest_locked != was_locked or guest_locked:
					lock_pending = false
		NetProtocol.Msg.ROLE_DENIED:
			if not is_host and state == State.ROLES:
				lock_pending = false
				guest_locked = false
				denied = true
		NetProtocol.Msg.START:
			if not is_host and state == State.ROLES:
				_on_start(msg)
		NetProtocol.Msg.READY:
			_ready_got = true
			_check_playing()


func _on_hello(msg: Dictionary) -> void:
	var reason := 0
	if int(msg.version) != NetProtocol.PROTOCOL_VERSION:
		reason = NetProtocol.Reject.PROTOCOL
	elif String(msg.godot) != godot_version:
		reason = NetProtocol.Reject.GODOT
	elif int(msg.data_hash) == NetProtocol.DATA_HASH_ERROR or data_hash_value == NetProtocol.DATA_HASH_ERROR \
			or int(msg.data_hash) != data_hash_value:
		reason = NetProtocol.Reject.DATA
	if reason != 0:
		_send(NetProtocol.encode_reject(reason))
		reject_reason = reason
		_end(End.REJECTED)
		return
	_send(NetProtocol.encode_welcome())
	_set_state(State.ROLES)
	_send_role_state()


func _on_role_pick(role: int, lock: bool) -> void:
	if lock:
		if host_locked and host_role == role:
			# Хост закріпив цю роль раніше: гість — другий, йому відмова
			guest_role = role
			guest_locked = false
			_send(NetProtocol.encode_role_denied(role))
		else:
			guest_role = role
			guest_locked = true
			# Хост ще не закріпив і стоїть на тій самій ролі — його наступне закріплення буде відхилене
	else:
		guest_role = role
		guest_locked = false
	_send_role_state()


func _send_role_state() -> void:
	if is_host:
		_send(NetProtocol.encode_role_state(host_role, host_locked, guest_role, guest_locked))


func _start_game() -> void:
	var measured := _rtt_count >= MIN_RTT_SAMPLES
	if use_rollback:
		max_prediction = clampi(rollback_max_prediction, 1, RollbackNet.MAX_PREDICTION_LIMIT)
		if auto_input_delay:
			input_delay = choose_rollback_delay(rtt_avg_ms, jitter_ms) if measured else RollbackSession.INPUT_DELAY
		else:
			input_delay = clampi(input_delay, 0, RollbackNet.MAX_INPUT_DELAY)
	else:
		max_prediction = 0
		if auto_input_delay:
			input_delay = choose_input_delay(rtt_avg_ms, jitter_ms) if measured else Lockstep.DEFAULT_INPUT_DELAY
	_send(NetProtocol.encode_start(room_index, input_delay, host_role, guest_role, max_prediction))
	_begin(host_role, guest_role)


func _on_start(msg: Dictionary) -> void:
	var h := int(msg.host_role)
	var g := int(msg.guest_role)
	var delay := int(msg.input_delay)
	var prediction := int(msg.max_prediction)
	var delay_ok := RollbackNet.params_valid(delay, prediction) if prediction > 0 \
			else delay >= 1 and delay < NetProtocol.MAX_FRAMES_PER_PACKET
	if h == g or h > 1 or g > 1 or not delay_ok:
		_send(NetProtocol.encode_bye(NetProtocol.Bye.QUIT))
		_end(End.BAD_START)
		return
	room_index = int(msg.room_index)
	input_delay = delay
	max_prediction = prediction
	use_rollback = prediction > 0
	host_role = h
	guest_role = g
	host_locked = true
	guest_locked = true
	_begin(g, h)


## Спільна частина START: Lockstep або RollbackNet зі своєю роллю, сигнал started (гра вантажить кімнату), READY.
func _begin(mine: int, theirs: int) -> void:
	local_role = mine
	partner_role = theirs
	if max_prediction > 0:
		rollback = RollbackNet.new(mine, input_delay, max_prediction)
		rollback.failed.connect(_on_rollback_failed)
	else:
		lockstep = Lockstep.new(mine, input_delay)
	_set_state(State.STARTING)
	started.emit()
	if state == State.ENDED:
		return
	_send(NetProtocol.encode_ready())
	_ready_sent = true
	_check_playing()


## Помилка rollback на цьому ПК (розсинхрон, порушення інваріанту): ПК далі мовчить, тож напарник дізнається явно —
## BYE(DESYNC) надійним каналом (транспорт досилає його перед закриттям), і сесія закінчується.
func _on_rollback_failed(kind: int, frame: int) -> void:
	if state == State.ENDED:
		return
	rollback_failed.emit(kind, frame)
	if state == State.ENDED:
		return
	# Кадр і свій хеш — щоб напарник написав дамп для того самого кадру (для помилки без розбіжності хешів хеш 0)
	var own_hash := rollback.desync_local_hash if kind == RollbackNet.Fault.DESYNC else 0
	_send(NetProtocol.encode_bye(NetProtocol.Bye.DESYNC, frame, own_hash))
	_end(End.DESYNC)


func _check_playing() -> void:
	if state == State.STARTING and _ready_sent and _ready_got:
		_set_state(State.PLAYING)


# --- З'єднання ---

func _on_connected() -> void:
	if state != State.CONNECTING:
		return
	_last_recv = _now
	_last_ping = _now
	_handshake_at = _now
	_set_state(State.HANDSHAKE)
	if not is_host:
		_send(NetProtocol.encode_hello(godot_version, data_hash_value))


func _on_disconnected() -> void:
	if state == State.ENDED:
		return
	_end(End.CONNECT_FAILED if state == State.CONNECTING else End.DISCONNECTED)


func _send(bytes: PackedByteArray) -> void:
	transport.send(bytes, true)


func _set_state(s: State) -> void:
	if state == s:
		return
	state = s
	if log_enabled:
		var extra := ""
		if s == State.STARTING:
			extra = " (кімната %d, затримка %d, передбачення %d, роль %d)" % [room_index, input_delay, max_prediction,
					local_role]
		elif s == State.ENDED:
			extra = " (причина %s, відмова %d)" % [End.keys()[end_reason], reject_reason]
		print("[net %s] %s%s" % ["host" if is_host else "guest", State.keys()[s], extra])
	state_changed.emit(s)


func _end(reason: End) -> void:
	if state == State.ENDED:
		return
	end_reason = reason
	transport.close()
	_set_state(State.ENDED)
	ended.emit(reason)


## PONG із міткою stamp (мс за модулем 2^32): замір, якщо мітка новіша за останню прийняту.
func _on_pong(stamp: int) -> void:
	if _last_pong_stamp >= 0:
		# Різниця міток за модулем 2^32: не додатна — повтор або PONG, що обігнав його наступник
		var delta := ((stamp - _last_pong_stamp + 0x8000_0000) & 0xffff_ffff) - 0x8000_0000
		if delta <= 0:
			return
	_last_pong_stamp = stamp
	_add_rtt((_now_ms() - stamp) & 0xffffffff)


## Новий замір RTT: останній, медіана й розкид за RTT_HISTORY замірів.
func _add_rtt(ms: int) -> void:
	rtt_ms = ms
	if _rtt_samples.size() < RTT_HISTORY:
		_rtt_samples.append(ms)
	else:
		_rtt_samples[_rtt_count % RTT_HISTORY] = ms
	_rtt_count += 1
	var st := rtt_stats(_rtt_samples)
	rtt_avg_ms = st.x
	jitter_ms = st.y


## Стійкі типовий RTT і розкид вибірки замірів, мс: Vector2(медіана, MAD_TO_SIGMA × медіана |замір − медіана|).
## Сплески (втрата й перевідправлення, пауза ОС) до половини вибірки не зсувають ні те, ні інше. Порожня — (−1, 0).
static func rtt_stats(samples: PackedInt32Array) -> Vector2:
	if samples.is_empty():
		return Vector2(-1.0, 0.0)
	var sorted := samples.duplicate()
	sorted.sort()
	var med := _median_sorted(sorted)
	var dev := PackedFloat32Array()
	for v in sorted:
		dev.append(absf(v - med))
	dev.sort()
	return Vector2(med, MAD_TO_SIGMA * _median_sorted(dev))


static func _median_sorted(values: Variant) -> float:
	var n: int = values.size()
	if n % 2 == 1:
		return float(values[n / 2])
	return (float(values[n / 2 - 1]) + float(values[n / 2])) * 0.5


func _now_ms() -> int:
	return (_now / 1000) & 0xffffffff
