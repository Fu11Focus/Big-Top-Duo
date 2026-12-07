class_name NetSession
extends RefCounted
## Мережева сесія двох ПК (крок 7 P6, ADR-0014): рукостискання, вибір ролей, старт, PING/PONG, тайм-аут і вихід.
## Поверх будь-якого NetTransport (ENet у грі, LoopbackTransport у тестах). Lockstep і Sim про мережу не знають:
## сесія лише створює Lockstep на START і передає в нього пакети INPUT.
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
##   STARTING    START(room_index, input_delay, host_role, guest_role): обидва створюють Lockstep (local_slot = своя
##               роль), сигнал started (гра завантажує кімнату), шлють READY.
##   PLAYING     READY відправлено й отримано: кадри з 0, ввід — через LockstepFrameSource.
##   ENDED       BYE, REJECT, тайм-аут чи розрив — end_reason; гра повертається в локальний режим.
##
## Тайм-аут: TIMEOUT_USEC без жодного пакета після з'єднання — BYE(TIMEOUT) і кінець. Щоб тиша не була нормою,
## PING іде кожні PING_INTERVAL_USEC (він же міряє RTT).

## Стан змінився (State).
signal state_changed(state: int)
## START оброблено, Lockstep створено: час завантажити кімнату room_index (до відправки READY).
signal started
## Сесію завершено (End). Транспорт уже закрито.
signal ended(reason: int)

enum State { CONNECTING, HANDSHAKE, ROLES, STARTING, PLAYING, ENDED }
## Чому сесія скінчилась (для повідомлення гравцю).
enum End { NONE, LOCAL_QUIT, PARTNER_QUIT, TIMEOUT, CONNECT_FAILED, DISCONNECTED, PARTNER_DESYNC, REJECTED, BAD_START }

## Скільки чекати хоч якогось пакета від напарника, перш ніж вважати зв'язок втраченим (5 с).
const TIMEOUT_USEC := 5_000_000
## Скільки гість чекає з'єднання з хостом (5 с).
const CONNECT_TIMEOUT_USEC := 5_000_000
## Як часто слати PING (0,5 с): і для RTT, і щоб напарник не вважав нас зниклими, поки обирають ролі чи пауза.
const PING_INTERVAL_USEC := 500_000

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

## Вибір ролей. Хост тримає правду; гість — свій курсор і знімок від хоста.
var host_role := Sim.HEAVY
var host_locked := false
var guest_role := Sim.LIGHT
var guest_locked := false
## Гість: запит на закріплення відправлено, відповіді ще немає.
var lock_pending := false
## Останнє закріплення цього ПК відхилено (роль зайнята); скидається наступною дією гравця.
var denied := false
## Ролі, які прийшли в START (ця сесія — local_role, напарник — partner_role).
var local_role := -1
var partner_role := -1

## Друкувати зміни стану в журнал (у грі — так, у тестах — ні).
var log_enabled := false

var _now := 0
var _started_at := 0
var _last_recv := 0
var _last_ping := 0
var _ready_sent := false
var _ready_got := false


func _init(transport_value: NetTransport, host: bool, godot: String, data_hash: int,
		start_room: int = 0, delay: int = Lockstep.DEFAULT_INPUT_DELAY) -> void:
	transport = transport_value
	is_host = host
	godot_version = godot
	data_hash_value = data_hash
	room_index = start_room
	input_delay = delay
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
	if _now - _last_recv > TIMEOUT_USEC:
		_send(NetProtocol.encode_bye(NetProtocol.Bye.TIMEOUT))
		_end(End.TIMEOUT)
		return
	if _now - _last_ping >= PING_INTERVAL_USEC:
		_last_ping = _now
		_send(NetProtocol.encode_ping(_now_ms()))
	if is_host and state == State.ROLES and host_locked and guest_locked and host_role != guest_role:
		_start_game()


## Ввід кадрів (NetProtocol.encode_input від Lockstep) — ненадійним каналом.
func send_input(bytes: PackedByteArray) -> void:
	if state == State.STARTING or state == State.PLAYING:
		transport.send(bytes, false)


## Вийти із сесії з цього ПК: BYE напарнику, закрити транспорт.
func close(reason: int = NetProtocol.Bye.QUIT) -> void:
	if state == State.ENDED:
		return
	_send(NetProtocol.encode_bye(reason))
	_end(End.LOCAL_QUIT)


func is_playing() -> bool:
	return state == State.PLAYING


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
		return # чужий чи зламаний пакет (або іншої версії протоколу, крім HELLO)
	match int(msg.type):
		NetProtocol.Msg.INPUT:
			if lockstep != null:
				lockstep.receive_message(msg)
		NetProtocol.Msg.PING:
			_send(NetProtocol.encode_pong(int(msg.stamp)))
		NetProtocol.Msg.PONG:
			rtt_ms = (_now_ms() - int(msg.stamp)) & 0xffffffff
		NetProtocol.Msg.BYE:
			match int(msg.reason):
				NetProtocol.Bye.TIMEOUT:
					_end(End.TIMEOUT)
				NetProtocol.Bye.DESYNC:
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
	_send(NetProtocol.encode_start(room_index, input_delay, host_role, guest_role))
	_begin(host_role, guest_role)


func _on_start(msg: Dictionary) -> void:
	var h := int(msg.host_role)
	var g := int(msg.guest_role)
	var delay := int(msg.input_delay)
	if h == g or h > 1 or g > 1 or delay < 1 or delay >= NetProtocol.MAX_FRAMES_PER_PACKET:
		_send(NetProtocol.encode_bye(NetProtocol.Bye.QUIT))
		_end(End.BAD_START)
		return
	room_index = int(msg.room_index)
	input_delay = delay
	host_role = h
	guest_role = g
	host_locked = true
	guest_locked = true
	_begin(g, h)


## Спільна частина START: Lockstep зі своєю роллю, сигнал started (гра вантажить кімнату), READY.
func _begin(mine: int, theirs: int) -> void:
	local_role = mine
	partner_role = theirs
	lockstep = Lockstep.new(mine, input_delay)
	_set_state(State.STARTING)
	started.emit()
	if state == State.ENDED:
		return
	_send(NetProtocol.encode_ready())
	_ready_sent = true
	_check_playing()


func _check_playing() -> void:
	if state == State.STARTING and _ready_sent and _ready_got:
		_set_state(State.PLAYING)


# --- З'єднання ---

func _on_connected() -> void:
	if state != State.CONNECTING:
		return
	_last_recv = _now
	_last_ping = _now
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
			extra = " (кімната %d, затримка %d, роль %d)" % [room_index, input_delay, local_role]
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


func _now_ms() -> int:
	return (_now / 1000) & 0xffffffff
