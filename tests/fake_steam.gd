extends RefCounted
## Підставний синглтон «Steam» для тестів SteamService і проби: ті самі назви методів і сигналів, що в плагіні
## GodotSteam 4.24 (звірено з ClassDB), але без Steam. Кілька екземплярів зі спільним world бачать одне одного:
## лобі, запрошення (оверлей і напряму зі списку друзів), список друзів, Networking Messages (сесія з прийняттям і
## затримкою встановлення, втрати й перестановки ненадійних пакетів, затримка відправлення, збій сесії).
## Часу тут немає: усі затримки — у викликах run_callbacks() (один виклик — один тік гри).
## Сигнали, як і в плагіні, випромінюються лише всередині run_callbacks().

signal lobby_created(connect: int, lobby_id: int)
signal lobby_joined(lobby: int, permissions: int, locked: bool, response: int)
signal join_requested(lobby_id: int, steam_id: int)
signal lobby_chat_update(lobby_id: int, changed_id: int, making_change_id: int, chat_state: int)
signal lobby_data_update(success: int, lobby_id: int, member_id: int)
signal network_messages_session_request(remote_steam_id: int)
signal network_messages_session_failed(reason: int, remote_steam_id: int, connection_state: int, debug_message: String)
signal overlay_toggled(active: bool, user_initiated: bool, app_id: int)
signal lobby_invite(inviter: int, lobby: int, game: int)
signal persona_state_change(steam_id: int, flags: int)

const FLAG_RELIABLE := 8
const APP_ID := 480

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
## Кожен N-й ненадійний пакет від цього гравця приходить раніше за попередній (0 — без перестановок).
var reorder_unreliable_every := 0
## Скільки викликів run_callbacks() цього гравця пакет чекає у відправника (0 — іде одразу). Закриття сесії
## (closeSessionWithUser) викидає все, що ще не пішло, — як у Steam без «linger».
var send_delay_runs := 0
## Скільки викликів run_callbacks() цього гравця встановлюється сесія з новим напарником (0 — одразу): до того
## вхідні пакети чекають, а стан сесії — «з'єднуємось».
var session_delay_runs := 0
## Що поверне createLobby у lobby_created.result (1 — успіх; інше — лобі не створюється).
var create_result := 1
## createLobby нічого не відповідає (Steam мовчить).
var create_silent := false
## joinLobby нічого не відповідає (Steam мовчить).
var join_silent := false
## inviteUserToLobby повертає false.
var invite_refused := false
## Друзі цього гравця (SteamID) у порядку, в якому їх віддає Steam.
var friend_ids: Array = []
## Стан цього гравця для друзів (PERSONA_STATE_*: 0 — не в мережі, 1 — у мережі, 3 — відійшов…).
var persona_state := 1
## У що грає цей гравець, як бачать друзі ({} — ні в що; {"id": AppID, "lobby": id лобі}).
var game_played := {}

var init_calls := 0
var callback_runs := 0
var shutdown_calls := 0
var invite_dialogs: Array[int] = []
## Загублені ненадійні пакети (вміст), щоб тест міг порахувати їх за типами.
var dropped_payloads: Array[PackedByteArray] = []
var create_calls := 0
var join_calls := 0
var closed_sessions: Array[int] = []
## Надіслані напряму запрошення: [[лобі, SteamID друга]].
var invites_sent: Array = []
## Скільки пакетів викинуто закриттям сесії до відправлення.
var discarded_on_close := 0

## Спільний світ: {peers: {steam_id: FakeSteam}, lobbies: {id: {owner, members: Array[int], data, limit}}, next_lobby}.
var _world: Dictionary
var _pending: Array[Callable] = []
## Вхідні пакети за каналом.
var _inbox := {}
## Пакети від гравців, чию сесію ще не прийнято: {steam_id: Array[[channel, message]]}.
var _held := {}
var _accepted := {}
## Пакети, що чекають у відправника (send_delay_runs): [{at, to, channel, message, swap}].
var _outbox: Array[Dictionary] = []
## Коли (у власних run_callbacks) сесія з гравцем стане встановленою: {steam_id: номер виклику}.
var _ready_at := {}
## Вхідні пакети прийнятих сесій, які ще встановлюються: {steam_id: Array[[channel, message]]}.
var _waiting := {}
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
		_world["all"] = []
	_world.peers[id] = self
	_world.all.append(self) # і ті, кого в peers потім замінив новий гравець із тим самим SteamID


# --- Тестові важелі ---

## Наприкінці тесту: розриває цикли посилань світу (світ ↔ гравці, невиконані колбеки), щоб об'єкти звільнились.
static func dispose_world(world: Dictionary) -> void:
	for peer: RefCounted in (world.get("all", []) as Array):
		peer._pending.clear()
		peer._outbox.clear()
		peer._inbox.clear()
		peer._held.clear()
	world.clear()


## Гравець прийняв запрошення в лобі від friend_id через оверлей чи список друзів.
func simulate_invite_accepted(lobby_id: int, friend_id: int) -> void:
	_pending.append(func() -> void: join_requested.emit(lobby_id, friend_id))


## Кладе у вхідну чергу довільне повідомлення (чужий відправник, хибний тип поля, закороткий вміст).
func inject(channel: int, identity: Variant, payload: Variant) -> void:
	if not _inbox.has(channel):
		_inbox[channel] = []
	_inbox[channel].append({"payload": payload, "identity": identity, "channel": channel, "time_received": 0})


## Сесія з гравцем зламалась (тайм-аут, напарник зник): приходить network_messages_session_failed.
## keep_session — сесія при цьому лишається живою (запізніле повідомлення про стару спробу з'єднання).
func simulate_session_failed(remote_steam_id: int, keep_session: bool = false) -> void:
	if not keep_session:
		_accepted.erase(remote_steam_id)
		_ready_at.erase(remote_steam_id)
		_waiting.erase(remote_steam_id)
	_pending.append(func() -> void: network_messages_session_failed.emit(4, remote_steam_id, 5,
			"fake: session with steamid:%d timed out 203.0.113.7:27015" % remote_steam_id))


## Прийшло запрошення в лобі (ще не прийняте) з гри game_id.
func simulate_lobby_invite(inviter: int, lobby_id: int, game_id: int) -> void:
	_pending.append(func() -> void: lobby_invite.emit(inviter, lobby_id, game_id))


## Друг змінив стан (зайшов у мережу, запустив гру): друзям приходить persona_state_change.
func set_persona_state(value: int) -> void:
	persona_state = value
	for id: int in _world.peers:
		var other: RefCounted = _world.peers[id]
		if other != self and (other.friend_ids as Array).has(steam_id):
			other._pending.append(func() -> void: other.persona_state_change.emit(steam_id, 1))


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
	# Пакети, яким час іти (send_delay_runs), — у порядку відправлення
	while not _outbox.is_empty() and int(_outbox[0].at) <= callback_runs:
		var item: Dictionary = _outbox.pop_front()
		_world.peers[item.to]._deliver(steam_id, item.channel, item.message, item.swap)
	# Сесії, що встановились: вхідні пакети, які чекали, стають доступними
	for from: int in _waiting.keys():
		if _session_open(from):
			var waiting: Array = _waiting[from]
			_waiting.erase(from)
			for entry: Array in waiting:
				_deliver(from, entry[0], entry[1])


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


# --- Друзі ---

func getFriendCount(_friend_flags: int) -> int:
	return friend_ids.size()


func getFriendByIndex(friend_number: int, _friend_flags: int) -> int:
	return friend_ids[friend_number] if friend_number >= 0 and friend_number < friend_ids.size() else 0


func getFriendPersonaState(id: int) -> int:
	return _world.peers[id].persona_state if _world.peers.has(id) else 0


func getFriendGamePlayed(id: int) -> Dictionary:
	return (_world.peers[id].game_played as Dictionary).duplicate() if _world.peers.has(id) else {}


func inviteUserToLobby(lobby_id: int, invitee: int) -> bool:
	if invite_refused or not _world.lobbies.has(lobby_id) or not _world.peers.has(invitee) \
			or not (_world.lobbies[lobby_id].members as Array).has(steam_id):
		return false
	invites_sent.append([lobby_id, invitee])
	var other: RefCounted = _world.peers[invitee]
	other._pending.append(func() -> void: other.lobby_invite.emit(steam_id, lobby_id, APP_ID))
	return true


# --- Лобі ---

func createLobby(_lobby_type: int, max_members: int) -> void:
	create_calls += 1
	if create_silent:
		return
	if create_result != 1:
		var failed_result := create_result
		_pending.append(func() -> void: lobby_created.emit(failed_result, 0))
		return
	var id: int = _world.next_lobby
	_world.next_lobby = id + 1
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
	if join_silent:
		return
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
	if not (lobby.members as Array).has(steam_id):
		return
	lobby.members.erase(steam_id)
	if (lobby.members as Array).is_empty():
		_world.lobbies.erase(lobby_id) # порожнє лобі Steam знищує
		return
	if lobby.owner == steam_id:
		lobby.owner = lobby.members[0] # власник вийшов: лобі переходить до того, хто лишився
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
	_accept(remote_steam_id) # надсилання саме приймає сесію з цим гравцем
	var swap := false
	if flags & FLAG_RELIABLE == 0:
		_unreliable_sent += 1
		if drop_unreliable_every > 0 and _unreliable_sent % drop_unreliable_every == 0:
			dropped_payloads.append(data.duplicate())
			return 1
		swap = reorder_unreliable_every > 0 and _unreliable_sent % reorder_unreliable_every == 0
	_message_number += 1
	var message := {"payload": data.duplicate(), "size": data.size(), "identity": steam_id, "channel": channel,
			"flags": flags, "message_number": _message_number, "time_received": _message_number * 16000}
	if send_delay_runs > 0 or not _outbox.is_empty():
		_outbox.append({"at": callback_runs + send_delay_runs, "to": remote_steam_id, "channel": channel,
				"message": message, "swap": swap})
		return 1
	_world.peers[remote_steam_id]._deliver(steam_id, channel, message, swap)
	return 1


func _accept(remote_steam_id: int) -> void:
	if _accepted.has(remote_steam_id):
		return
	_accepted[remote_steam_id] = true
	_ready_at[remote_steam_id] = callback_runs + session_delay_runs


## Чи встановлена прийнята сесія з гравцем (минула затримка session_delay_runs).
func _session_open(remote_steam_id: int) -> bool:
	return _accepted.has(remote_steam_id) and callback_runs >= int(_ready_at.get(remote_steam_id, 0))


func _deliver(from: int, channel: int, message: Dictionary, swap: bool = false) -> void:
	if _accepted.has(from):
		if not _session_open(from):
			if not _waiting.has(from):
				_waiting[from] = []
			_waiting[from].append([channel, message])
			return
		if not _inbox.has(channel):
			_inbox[channel] = []
		var queue: Array = _inbox[channel]
		if swap and not queue.is_empty():
			queue.insert(queue.size() - 1, message)
		else:
			queue.append(message)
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
	_accept(remote_steam_id)
	var held: Array = _held.get(remote_steam_id, [])
	_held.erase(remote_steam_id)
	for entry: Array in held:
		_deliver(remote_steam_id, entry[0], entry[1])
	return true


func closeSessionWithUser(remote_steam_id: int) -> bool:
	closed_sessions.append(remote_steam_id)
	_accepted.erase(remote_steam_id)
	_held.erase(remote_steam_id)
	_ready_at.erase(remote_steam_id)
	_waiting.erase(remote_steam_id)
	var kept: Array[Dictionary] = []
	for item in _outbox:
		if item.to == remote_steam_id:
			discarded_on_close += 1
		else:
			kept.append(item)
	_outbox = kept
	return true


func getSessionConnectionInfo(remote_steam_id: int, _get_connection: bool, _get_status: bool) -> Dictionary:
	# pop_relay: «fra» у пакуванні SteamNetworkingPOPID; адреса й опис — те, що не має потрапити в журнал цілим
	var state := 0
	if _accepted.has(remote_steam_id):
		state = 3 if _session_open(remote_steam_id) else 1
	var pending_reliable := 0
	for item in _outbox:
		if item.to == remote_steam_id and int(item.message.flags) & FLAG_RELIABLE != 0:
			pending_reliable += 1
	return {"connection_state": state, "info_flags": 16, "pending_reliable": pending_reliable,
			"pending_unreliable": 0, "sent_unacknowledged_reliable": 0,
			"pop_relay": (0x66 << 16) | (0x72 << 8) | 0x61, "ping": 42, "local_quality": 0.99, "remote_quality": 0.98,
			"remote_address": "203.0.113.7:27015", "debug_description": "#1 P2P steamid:%d" % remote_steam_id}
