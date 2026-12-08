class_name ENetTransport
extends NetTransport
## Транспорт онлайну на ENet (крок 7 P6, ADR-0014): тонкий адаптер NetTransport над ENetMultiplayerPeer.
##
## Чому сам ENetMultiplayerPeer, а не SceneMultiplayer.send_bytes: SceneMultiplayer — шар RPC і реплікації, йому
## потрібне дерево сцени чи ручний poll, власний заголовок пакета й автентифікація, а нам потрібні лише сирі пакети
## двох каналів. ENetMultiplayerPeer — це PacketPeer: put_packet / get_packet, канали й режим доставки задаються
## перед відправкою, peer_connected / peer_disconnected уже готові. Без RPC і без дерева сцени: poll() викликає
## власник (NetSession) у своєму кроці.
##
## Канали: CHANNEL_INPUT (ненадійний, без порядку — ENet UNSEQUENCED: пакет вводу може загубитися чи обігнати
## попередній, Lockstep це переносить надлишком кадрів) і CHANNEL_CONTROL (надійний і впорядкований). Канал 0
## ENetMultiplayerPeer — системний канал за режимом доставки, канал 1 — перший власний канал.
##
## Пара — рівно двоє: хост приймає одного гостя, далі нові з'єднання відхиляє.

## Ненадійний канал вводу (INPUT) і PING/PONG.
const CHANNEL_INPUT := 0
## Надійний канал керування (HELLO, START, ролі, BYE…). PING/PONG ідуть ненадійним (NetSession: чесний замір RTT).
const CHANNEL_CONTROL := 1
## Скільки власних каналів просимо в ENet (однаково на обох кінцях).
const CHANNEL_COUNT := 2
## Скільки максимум чекати м'якого розриву при close(), мс: щоб BYE встиг дійти до напарника.
const CLOSE_WAIT_MS := 300
## Ідентифікатор хоста в ENetMultiplayerPeer (так у Godot завжди).
const HOST_ID := 1
## Тротлінг ENet (enet_peer_throttle): ENet сам викидає ненадійні пакети, коли його «throttle» (0..32) нижчий за 32.
## Заміряно (крок 10): ≈0,75 с після з'єднання ENet на секунду ставить ліміт throttle 1, а з типовими параметрами
## (інтервал 5 с, прискорення 2, сповільнення 2) потім відновлюється по 2 за замір RTT — ≈8 с викидає до половини
## пакетів вводу, а сплески RTT на Wi-Fi збивають його знову. Тож: переглядати часто (інтервал, мс), відновлюватися
## одразу до 32 (прискорення) і ніколи не знижувати через RTT (сповільнення 0). Лишаються втрати в перші ≈2 с після
## з'єднання (зазвичай ще екран ролей); надлишок кадрів у пакеті їх перекриває.
const THROTTLE_INTERVAL_MS := 100
const THROTTLE_ACCELERATION := 32
const THROTTLE_DECELERATION := 0
## Тайм-аут ENet (enet_peer_timeout), мс: розрив, якщо напарник не підтверджує пакети довше мінімуму (і RTT-ліміт
## вичерпано) чи довше максимуму. Більший за NetSession.TIMEOUT_USEC, щоб гра встигла показати «Чекаємо напарника» і
## сама вирішити про кінець сесії, а не ENet через 5 с.
const ENET_TIMEOUT_LIMIT := 32
const ENET_TIMEOUT_MIN_MS := 15000
const ENET_TIMEOUT_MAX_MS := 30000

var _peer := ENetMultiplayerPeer.new()
var _is_host := false
## Ідентифікатор напарника в ENet (0 — ще немає).
var _remote_id := 0
var _connected := false
## Гість: з'єднання ще встановлюється (щоб помітити невдалу спробу як disconnected).
var _connecting := false
## Розрив, помічений під час poll(): сигнал disconnected — на початку наступного poll(), коли власник уже обробив
## пакети, що прийшли перед розривом (зокрема BYE з причиною).
var _disconnect_pending := false


## Хост на порту port (усі інтерфейси). null — порт не відкрився (зайнятий тощо), помилку видно в журналі.
static func create_host(port: int) -> ENetTransport:
	var t := ENetTransport.new()
	t._is_host = true
	var err := t._peer.create_server(port, 1, CHANNEL_COUNT)
	if err != OK:
		push_error("ENetTransport: не вдалося відкрити порт %d (помилка %d)" % [port, err])
		return null
	t._connect_signals()
	return t


## Гість, що під'єднується до address:port. null — не вдалося навіть почати (хибна адреса тощо).
static func create_client(address: String, port: int) -> ENetTransport:
	var t := ENetTransport.new()
	var err := t._peer.create_client(address, port, CHANNEL_COUNT)
	if err != OK:
		push_error("ENetTransport: не вдалося під'єднатися до %s:%d (помилка %d)" % [address, port, err])
		return null
	t._connecting = true
	t._connect_signals()
	return t


func _connect_signals() -> void:
	_peer.peer_connected.connect(_on_peer_connected)
	_peer.peer_disconnected.connect(_on_peer_disconnected)


func _on_peer_connected(id: int) -> void:
	if _remote_id != 0:
		return # другого напарника не приймаємо (refuse_new_connections має це відсікти раніше)
	if not _is_host and id != HOST_ID:
		return
	_remote_id = id
	_connected = true
	_connecting = false
	var remote := _peer.get_peer(id)
	if remote != null:
		remote.throttle_configure(THROTTLE_INTERVAL_MS, THROTTLE_ACCELERATION, THROTTLE_DECELERATION)
		remote.set_timeout(ENET_TIMEOUT_LIMIT, ENET_TIMEOUT_MIN_MS, ENET_TIMEOUT_MAX_MS)
	if _is_host:
		_peer.refuse_new_connections = true
	connected.emit()


func _on_peer_disconnected(id: int) -> void:
	if id != _remote_id or not _connected:
		return
	_connected = false
	_disconnect_pending = true


func send(bytes: PackedByteArray, reliable: bool) -> void:
	if not _connected:
		return
	_peer.transfer_channel = CHANNEL_CONTROL if reliable else CHANNEL_INPUT
	_peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE if reliable \
			else MultiplayerPeer.TRANSFER_MODE_UNRELIABLE
	_peer.set_target_peer(_remote_id)
	_peer.put_packet(bytes)


func poll() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	if _disconnect_pending:
		_disconnect_pending = false
		disconnected.emit()
		return out
	if _peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED and not _connecting:
		return out
	_peer.poll()
	while _peer.get_available_packet_count() > 0:
		var from := _peer.get_packet_peer()
		var bytes := _peer.get_packet()
		if from == _remote_id:
			out.append(bytes)
	# Гість: спроба з'єднання провалилась (хоста немає, ENet здався) — це теж розрив
	if _connecting and _peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
		_connecting = false
		disconnected.emit()
	return out


func is_peer_connected() -> bool:
	return _connected


## Шле чергу ENet одразу (enet_host_flush), а не на наступному poll(): пакет вводу не чекає тіку.
func flush() -> void:
	if _connected and _peer.host != null:
		_peer.host.flush()


## Досилає чергу (BYE) і закриває з'єднання. ENet розриває «м'яко» (peer_disconnect_later: спершу всі надійні
## пакети в черзі, потім розрив), а ми недовго обслуговуємо з'єднання, щоб це встигло піти: до CLOSE_WAIT_MS
## (зазвичай кілька мс на localhost, ≈RTT через інтернет). Блокування тут прийнятне: це вихід із сесії.
func close() -> void:
	if _connected:
		var remote := _peer.get_peer(_remote_id)
		if remote != null:
			remote.peer_disconnect_later()
			var t0 := Time.get_ticks_msec()
			while _connected and Time.get_ticks_msec() - t0 < CLOSE_WAIT_MS:
				_peer.poll()
				OS.delay_msec(1)
	if _peer.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED:
		_peer.close()
	_connected = false
	_connecting = false
	_disconnect_pending = false
