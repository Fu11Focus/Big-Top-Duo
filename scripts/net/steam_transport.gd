class_name SteamTransport
extends NetTransport
## Транспорт онлайну на Steam Networking Messages (P8 крок 3): адаптер NetTransport над SteamService, один напарник
## за SteamID. Без вузлів сцени й без часу рушія: усе відбувається у викликах poll() / pump() власника.
##
## Канали Steam: CHANNEL_INPUT (ненадійний, без склеювання дрібних пакетів — ввід і PING/PONG), CHANNEL_CONTROL
## (надійний і впорядкований — керування сесією) і CHANNEL_LINK — службовий канал самого транспорту (стук і
## відповідь), який NetSession не бачить.
##
## З'єднання. Сесія Steam встановлюється сама під час першого надсилання й не одразу (наживо ≈2 с; через реле —
## довше), а події «з'єднано» Steam не дає. Тому обидва кінці, поки не з'єднані, раз на KNOCK_EVERY_POLLS викликів
## шлють службовий «стук» зі своїм випадковим номером (nonce); на кожен стук відповідають ACK, що повторює номер зі
## стуку. З'єднано (сигнал connected) — коли прийшов ACK саме з нашим номером: отже, напарник відповів цьому
## транспорту, а не попередньому (гість вийшов із лобі під час з'єднання й одразу зайшов знову — запізнілі стук і
## відповідь старого транспорту нічого не з'єднують). Стук і ACK несуть ще мітку сесії (session_tag — молодші
## біти номера лобі): пакети з чужою міткою ігноруються. Стуки ненадійні й повторюються, тож втрата не страшна.
##
## Розрив (сигнал disconnected) — коли Steam повідомив про збій уже встановленої сесії (session_failed) і сесія
## справді не в стані «з'єднано». Сигнал — на початку наступного poll(), коли власник уже обробив пакети, що прийшли
## перед розривом (BYE з причиною). До з'єднання збої не рвуть: стук повторюється, а скільки чекати — вирішує
## власник (SteamLobby.CONNECT_TIMEOUT_USEC). Власного тайм-ауту тиші транспорт не має: після з'єднання тишу рахує
## NetSession (TIMEOUT_USEC), два тайм-аути на одне й те саме лише сперечалися б.
##
## Закриття. close() кадр не блокує: надійні пакети (BYE) Steam шле сам, а сесію закриває SteamService у своїх
## наступних poll(), коли черга надійних спорожніла (close_session_later), або одразу, якщо з'єднання не було.
##
## Пакети приймаються лише від напарника (remote_id): чужі, без вмісту чи хибного типу — відкидаються й рахуються.
## SteamService.poll() (колбеки Steam) викликає власник, раз на тік, до poll() транспорту.

## Ненадійний канал вводу (INPUT) і PING/PONG.
const CHANNEL_INPUT := 0
## Надійний канал керування (HELLO, START, ролі, BYE…).
const CHANNEL_CONTROL := 1
## Службовий канал транспорту: стук і відповідь.
const CHANNEL_LINK := 2
## Найбільший ненадійний пакет, байтів: більший за MTU Steam (≈1200 байтів) Steam ділить на частини, і втрата
## будь-якої губить увесь пакет. Найбільший INPUT гри (16 кадрів, NetProtocol.input_packet_size) — 123 байти.
const MAX_UNRELIABLE_SIZE := 1200
## Раз на скільки викликів poll()/pump() стукати, поки не з'єднано (15 — чотири рази на секунду гри).
const KNOCK_EVERY_POLLS := 15
## Службовий пакет: [LINK_MAGIC, тип, мітка сесії u32, номер u32]: у стуку номер — свій, в ACK — зі стуку напарника.
const LINK_MAGIC := 0xD7
const LINK_KNOCK := 1
const LINK_ACK := 2
const LINK_SIZE := 10
## Скільки пакетів забирати за один виклик Steam і скільки викликів на канал за один poll() щонайбільше.
const RECEIVE_BATCH := 64
const RECEIVE_ROUNDS := 8

var service: SteamService
## SteamID напарника.
var remote_id := 0
## Мітка сесії, однакова на обох кінцях (у грі — молодші 32 біти номера лобі).
var session_tag := 0
## Випадковий номер цього транспорту (не 0): за ним упізнаємо відповіді саме на наш стук.
var nonce := 0
## Скільки службових пакетів із чужою міткою чи чужим номером (від старого транспорту напарника) проігноровано.
var stale_links := 0
## Лічильники для журналу й тестів: пакети не від напарника, пакети без вмісту чи хибного вигляду, відмови Steam
## прийняти пакет, повідомлення Steam про збій сесії, відправлені стуки.
var dropped_sender := 0
var dropped_malformed := 0
var send_failures := 0
var session_failures := 0
var knocks_sent := 0

var _connected := false
var _closed := false
## Розрив уже повідомлено власнику: транспорт мертвий.
var _lost := false
## Steam повідомив про збій встановленої сесії: disconnected — на початку наступного poll().
var _failure_seen := false
var _disconnect_pending := false
var _polls := 0


## tag — мітка сесії (однакова на обох кінцях); nonce_value — номер транспорту для тестів (0 — випадковий).
func _init(service_value: SteamService, remote_steam_id: int, tag: int = 0, nonce_value: int = 0) -> void:
	service = service_value
	remote_id = remote_steam_id
	session_tag = tag & 0xFFFFFFFF
	# Не Sim: випадковість рушія тут дозволена (як у LagTransport), на гру вона не впливає
	nonce = nonce_value & 0xFFFFFFFF if nonce_value != 0 else randi_range(1, 0x7FFFFFFF)
	# Попередня сесія з цим гравцем ще чекає відкладеного закриття: закриваємо зараз, нова починається з чистої
	if service.is_closing(remote_id):
		service.close_session(remote_id)
	# Усе, що лежить у чергах каналів до створення транспорту, — від попередніх сесій: ігрових пакетів для нас ще
	# бути не може (напарник шле їх лише після нашого стуку чи відповіді), а його стук повториться
	for channel: int in [CHANNEL_INPUT, CHANNEL_CONTROL, CHANNEL_LINK]:
		_receive(channel, false)
	service.session_requested.connect(_on_session_requested)
	service.session_failed.connect(_on_session_failed)


func send(bytes: PackedByteArray, reliable: bool) -> void:
	if not is_peer_connected():
		return
	assert(reliable or bytes.size() <= MAX_UNRELIABLE_SIZE, "SteamTransport: unreliable packet is larger than Steam MTU")
	_send_raw(bytes, reliable, CHANNEL_CONTROL if reliable else CHANNEL_INPUT)


func poll() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	pump()
	if _closed or _lost:
		return out
	# Спершу керування: START має бути оброблений раніше за INPUT, що прийшов тим самим тіком
	out.append_array(_receive(CHANNEL_CONTROL, true))
	out.append_array(_receive(CHANNEL_INPUT, true))
	if not _connected:
		out.clear() # до з'єднання ігрових пакетів для цього транспорту бути не може: це залишки старої сесії
	return out


## Крок з'єднання без ігрових пакетів: стук, відповіді, сигнали connected / disconnected. Його викликає poll(), а
## SteamLobby — напряму, поки сесію ще не передано NetSession: ігрові пакети напарника (HELLO) лишаються в черзі
## Steam і дочекаються першого poll().
func pump() -> void:
	if _closed or _lost:
		return
	if _disconnect_pending:
		_disconnect_pending = false
		_lost = true
		_connected = false
		disconnected.emit()
		return
	for packet in _receive(CHANNEL_LINK, true):
		if packet.size() != LINK_SIZE or packet[0] != LINK_MAGIC or (packet[1] != LINK_KNOCK and packet[1] != LINK_ACK):
			dropped_malformed += 1
			continue
		if packet.decode_u32(2) != session_tag:
			stale_links += 1
			continue
		if packet[1] == LINK_KNOCK:
			# Відповідаємо на кожен стук, навіть коли самі вже з'єднані: напарник міг не отримати попередню відповідь
			_send_raw(_link_packet(LINK_ACK, packet.decode_u32(6)), false, CHANNEL_LINK)
		elif packet.decode_u32(6) == nonce:
			_mark_connected()
		else:
			stale_links += 1 # відповідь на стук попереднього транспорту
	if not _connected:
		if _polls % KNOCK_EVERY_POLLS == 0:
			knocks_sent += 1
			_send_raw(_link_packet(LINK_KNOCK, nonce), false, CHANNEL_LINK)
		_polls += 1
	if _failure_seen:
		_failure_seen = false
		_disconnect_pending = true


func is_peer_connected() -> bool:
	return _connected and not _closed and not _lost


## Нічого не робить: пакети йдуть із прапорцем «без склеювання» (NoNagle), тож Steam шле їх одразу, не чекаючи.
func flush() -> void:
	pass


## Закриває транспорт. Уже відправлені надійні пакети (BYE) Steam дошле: сесію закриє SteamService у наступних
## poll() (не довше SteamService.CLOSE_LINGER_POLLS), тож кадр не блокується. Якщо з'єднання не було — одразу.
func close() -> void:
	if _closed:
		return
	var was_connected := _connected and not _lost
	_closed = true
	_connected = false
	_disconnect_pending = false
	service.session_requested.disconnect(_on_session_requested)
	service.session_failed.disconnect(_on_session_failed)
	if was_connected:
		service.close_session_later(remote_id)
	else:
		service.close_session(remote_id)


func _link_packet(type: int, number: int) -> PackedByteArray:
	var packet := PackedByteArray()
	packet.resize(LINK_SIZE)
	packet[0] = LINK_MAGIC
	packet[1] = type
	packet.encode_u32(2, session_tag)
	packet.encode_u32(6, number)
	return packet


func _mark_connected() -> void:
	if _connected or _closed or _lost:
		return
	_connected = true
	connected.emit()


func _send_raw(bytes: PackedByteArray, reliable: bool, channel: int) -> void:
	var flags := SteamService.SEND_RELIABLE_NO_NAGLE if reliable else SteamService.SEND_UNRELIABLE_NO_NAGLE
	var result := service.send(remote_id, bytes, flags | SteamService.SEND_AUTO_RESTART_BROKEN_SESSION, channel)
	if result != SteamService.RESULT_OK:
		send_failures += 1


## Забирає пакети каналу від напарника. count — рахувати відкинуті (false — це прибирання старих черг).
func _receive(channel: int, count: bool) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	for _round in RECEIVE_ROUNDS:
		var messages := service.receive(channel, RECEIVE_BATCH)
		for message: Variant in messages:
			if not message is Dictionary:
				if count:
					dropped_malformed += 1
				continue
			var identity: Variant = (message as Dictionary).get("identity")
			var payload: Variant = (message as Dictionary).get("payload")
			if not (identity is int or identity is String) or int(identity) != remote_id:
				if count:
					dropped_sender += 1
				continue
			if not payload is PackedByteArray or (payload as PackedByteArray).is_empty():
				if count:
					dropped_malformed += 1
				continue
			out.append(payload)
		if messages.size() < RECEIVE_BATCH:
			break
	return out


func _on_session_requested(requester_id: int) -> void:
	if requester_id == remote_id and not _closed and not _lost:
		service.accept_session(remote_id)


func _on_session_failed(_reason: int, failed_id: int, _connection_state: int, _debug_message: String) -> void:
	if failed_id != remote_id or _closed or _lost:
		return
	session_failures += 1
	if not _connected:
		return # ще стукаємо: сесію підніме наступний стук, а скільки чекати — вирішує власник
	# Запізніле повідомлення про стару спробу, коли сесія вже жива, розривом не вважаємо
	if int(service.session_info(remote_id).get("connection_state", 0)) != SteamService.CONNECTION_CONNECTED:
		_failure_seen = true
