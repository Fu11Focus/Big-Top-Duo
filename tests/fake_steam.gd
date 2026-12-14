extends RefCounted
## Підставний синглтон «Steam» для тестів SteamService і проби: ті самі назви методів і сигналів, що в плагіні
## GodotSteam 4.24 (звірено з ClassDB), але без Steam. Кілька екземплярів зі спільним world бачать одне одного:
## лобі, запрошення, Networking Messages (сесія з прийняттям, втрати ненадійних пакетів).
## Сигнали, як і в плагіні, випромінюються лише всередині run_callbacks().

signal lobby_created(connect: int, lobby_id: int)
signal lobby_joined(lobby: int, permissions: int, locked: bool, response: int)
signal join_requested(lobby_id: int, steam_id: int)
signal lobby_chat_update(lobby_id: int, changed_id: int, making_change_id: int, chat_state: int)
signal lobby_data_update(success: int, lobby_id: int, member_id: int)
signal network_messages_session_request(remote_steam_id: int)
signal network_messages_session_failed(reason: int, remote_steam_id: int, connection_state: int, debug_message: String)
signal overlay_toggled(active: bool, user_initiated: bool, app_id: int)

const FLAG_RELIABLE := 8

var steam_id := 0
var persona := ""
## Що поверне steamInitEx.status (0 — успіх, 2 — клієнт Steam не запущено).
var init_status := 0
var init_verbal := ""
## Кожен N-й ненадійний пакет від цього гравця губиться (0 — без втрат).
var drop_unreliable_every := 0
var overlay := true
## Творцю лобі спершу приходить lobby_joined, а вже потім lobby_created (порядок у Steam не гарантовано).
var enter_before_created := false

var init_calls := 0
var callback_runs := 0
var shutdown_calls := 0
var invite_dialogs: Array[int] = []
## Загублені ненадійні пакети (вміст), щоб тест міг порахувати їх за типами.
var dropped_payloads: Array[PackedByteArray] = []
var create_calls := 0
var join_calls := 0
var closed_sessions: Array[int] = []

## Спільний світ: {peers: {steam_id: FakeSteam}, lobbies: {id: {owner, members: Array[int], data, limit}}, next_lobby}.
var _world: Dictionary
var _pending: Array[Callable] = []
## Вхідні пакети за каналом.
var _inbox := {}
## Пакети від гравців, чию сесію ще не прийнято: {steam_id: Array[[channel, message]]}.
var _held := {}
var _accepted := {}
var _unreliable_sent := 0
var _message_number := 0


func _init(world: Dictionary, id: int, name: String) -> void:
	_world = world
	steam_id = id
	persona = name
	if not _world.has("peers"):
		_world["peers"] = {}
		_world["lobbies"] = {}
		_world["next_lobby"] = 109775240000000001
	_world.peers[id] = self


# --- Тестові важелі ---

## Гравець прийняв запрошення в лобі від friend_id через оверлей чи список друзів.
func simulate_invite_accepted(lobby_id: int, friend_id: int) -> void:
	_pending.append(func() -> void: join_requested.emit(lobby_id, friend_id))


## Кладе у вхідну чергу довільне повідомлення (чужий відправник, хибний тип поля, закороткий вміст).
func inject(channel: int, identity: Variant, payload: Variant) -> void:
	if not _inbox.has(channel):
		_inbox[channel] = []
	_inbox[channel].append({"payload": payload, "identity": identity, "channel": channel, "time_received": 0})


# --- Ініціалізація ---

func steamInitEx(_app_id: int, _embed_callbacks: bool) -> Dictionary:
	init_calls += 1
	return {"status": init_status, "verbal": init_verbal}


func run_callbacks() -> void:
	callback_runs += 1
	var now := _pending.duplicate()
	_pending.clear()
	for c in now:
		c.call()


func steamShutdown() -> void:
	shutdown_calls += 1


func get_godotsteam_version() -> String:
	return "fake"


func getSteamID() -> int:
	return steam_id


func getPersonaName() -> String:
	return persona


func getFriendPersonaName(id: int) -> String:
	return _world.peers[id].persona if _world.peers.has(id) else ""


func isOverlayEnabled() -> bool:
	return overlay


func getLaunchCommandLine() -> String:
	return ""


# --- Лобі ---

func createLobby(_lobby_type: int, max_members: int) -> void:
	var id: int = _world.next_lobby
	_world.next_lobby = id + 1
	create_calls += 1
	_world.lobbies[id] = {"owner": steam_id, "members": [steam_id] as Array[int], "data": {}, "limit": max_members}
	var first_joined := enter_before_created
	_pending.append(func() -> void:
		if first_joined:
			lobby_joined.emit(id, 0, false, 1)
			lobby_created.emit(1, id)
		else:
			lobby_created.emit(1, id)
			lobby_joined.emit(id, 0, false, 1))


func joinLobby(lobby_id: int) -> void:
	join_calls += 1
	if not _world.lobbies.has(lobby_id):
		_pending.append(func() -> void: lobby_joined.emit(lobby_id, 0, false, 2))
		return
	var lobby: Dictionary = _world.lobbies[lobby_id]
	if lobby.members.size() >= int(lobby.limit):
		_pending.append(func() -> void: lobby_joined.emit(lobby_id, 0, false, 4))
		return
	for member: int in lobby.members:
		var other: RefCounted = _world.peers[member]
		other._pending.append(func() -> void: other.lobby_chat_update.emit(lobby_id, steam_id, steam_id, 1))
	lobby.members.append(steam_id)
	_pending.append(func() -> void:
		lobby_joined.emit(lobby_id, 0, false, 1)
		lobby_data_update.emit(1, lobby_id, lobby_id))


func leaveLobby(lobby_id: int) -> void:
	if not _world.lobbies.has(lobby_id):
		return
	var lobby: Dictionary = _world.lobbies[lobby_id]
	lobby.members.erase(steam_id)
	for member: int in lobby.members:
		var other: RefCounted = _world.peers[member]
		other._pending.append(func() -> void: other.lobby_chat_update.emit(lobby_id, steam_id, steam_id, 2))


func setLobbyData(lobby_id: int, key: String, value: String) -> bool:
	if not _world.lobbies.has(lobby_id) or _world.lobbies[lobby_id].owner != steam_id:
		return false
	_world.lobbies[lobby_id].data[key] = value
	return true


func getLobbyData(lobby_id: int, key: String) -> String:
	return _world.lobbies[lobby_id].data.get(key, "") if _world.lobbies.has(lobby_id) else ""


func getLobbyOwner(lobby_id: int) -> int:
	return _world.lobbies[lobby_id].owner if _world.lobbies.has(lobby_id) else 0


func getNumLobbyMembers(lobby_id: int) -> int:
	return _world.lobbies[lobby_id].members.size() if _world.lobbies.has(lobby_id) else 0


func getLobbyMemberByIndex(lobby_id: int, index: int) -> int:
	return _world.lobbies[lobby_id].members[index]


func activateGameOverlayInviteDialog(lobby_id: int) -> void:
	invite_dialogs.append(lobby_id)
	if overlay:
		_pending.append(func() -> void: overlay_toggled.emit(true, true, 480))


# --- Networking Messages ---

func sendMessageToUser(remote_steam_id: int, data: PackedByteArray, flags: int, channel: int) -> int:
	if not _world.peers.has(remote_steam_id):
		return 2
	_accepted[remote_steam_id] = true # надсилання саме приймає сесію з цим гравцем
	if flags & FLAG_RELIABLE == 0:
		_unreliable_sent += 1
		if drop_unreliable_every > 0 and _unreliable_sent % drop_unreliable_every == 0:
			dropped_payloads.append(data.duplicate())
			return 1
	_message_number += 1
	var message := {"payload": data.duplicate(), "size": data.size(), "identity": steam_id, "channel": channel,
			"flags": flags, "message_number": _message_number, "time_received": _message_number * 16000}
	_world.peers[remote_steam_id]._deliver(steam_id, channel, message)
	return 1


func _deliver(from: int, channel: int, message: Dictionary) -> void:
	if _accepted.has(from):
		if not _inbox.has(channel):
			_inbox[channel] = []
		_inbox[channel].append(message)
		return
	if not _held.has(from):
		_held[from] = []
		_pending.append(func() -> void: network_messages_session_request.emit(from))
	_held[from].append([channel, message])


func receiveMessagesOnChannel(channel: int, max_messages: int) -> Array:
	var queue: Array = _inbox.get(channel, [])
	var out := queue.slice(0, max_messages)
	_inbox[channel] = queue.slice(max_messages)
	return out


func acceptSessionWithUser(remote_steam_id: int) -> bool:
	_accepted[remote_steam_id] = true
	var held: Array = _held.get(remote_steam_id, [])
	_held.erase(remote_steam_id)
	for entry: Array in held:
		_deliver(remote_steam_id, entry[0], entry[1])
	return true


func closeSessionWithUser(remote_steam_id: int) -> bool:
	closed_sessions.append(remote_steam_id)
	_accepted.erase(remote_steam_id)
	_held.erase(remote_steam_id)
	return true


func getSessionConnectionInfo(remote_steam_id: int, _get_connection: bool, _get_status: bool) -> Dictionary:
	# pop_relay: «fra» у пакуванні SteamNetworkingPOPID; адреса й опис — те, що не має потрапити в журнал цілим
	return {"connection_state": 3 if _accepted.has(remote_steam_id) else 0, "info_flags": 16,
			"pop_relay": (0x66 << 16) | (0x72 << 8) | 0x61, "ping": 42, "local_quality": 0.99, "remote_quality": 0.98,
			"remote_address": "203.0.113.7:27015", "debug_description": "#1 P2P steamid:%d" % remote_steam_id}
