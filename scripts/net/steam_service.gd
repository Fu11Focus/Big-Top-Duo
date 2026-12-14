class_name SteamService
extends RefCounted
## Єдина обгортка над плагіном GodotSteam (GDExtension, синглтон «Steam»): лінива ініціалізація, стан, лобі на двох
## і Steam Networking Messages. Жодних звернень до Steam поза цим класом.
##
## Синглтон береться через Engine.get_singleton і викликається динамічно (Object.call), тож клас компілюється й
## працює і тоді, коли плагіна немає (CI, тести, збірка без addons/godotsteam): тоді start() повертає false із
## причиною REASON_NO_PLUGIN, а решта методів нічого не робить.
##
## Steam не ініціалізується сам: лише після start(). Поки не active, poll() нічого не викликає.
## Назви методів і сигналів плагіна звірено з ClassDB релізу GodotSteam 4.24 (addons/godotsteam/VERSION.md).

## Тестовий AppID Valve (Spacewar): на ньому працюють лобі й Networking Messages без власної сторінки в Steam.
const TEST_APP_ID := 480
## Назва синглтона плагіна.
const SINGLETON := "Steam"

## Причини, чому Steam недоступний (reason). Це коди для журналу й логіки, а не текст для гравця.
const REASON_NOT_STARTED := "not_started"
const REASON_NO_PLUGIN := "no_plugin"
const REASON_INIT_FAILED := "init_failed"

## steamInitEx: status 0 — успіх (STEAM_API_INIT_RESULT_OK); 1 — загальна помилка, 2 — клієнт Steam не запущено,
## 3 — несумісна версія клієнта.
const INIT_OK := 0

## Прапорці надсилання Networking Messages (значення Steamworks k_nSteamNetworkingSend_*; у плагіні це константи
## NETWORKING_SEND_*, але посилатися на них напряму не можна — без плагіна код не скомпілюється).
const SEND_UNRELIABLE := 0
## Ненадійно й без затримки на склеювання дрібних пакетів (Nagle): для вводу, що йде щокадру.
const SEND_UNRELIABLE_NO_NAGLE := 1
const SEND_RELIABLE := 8
const SEND_RELIABLE_NO_NAGLE := 9
## Якщо сесія з напарником зламалась — підняти її знову під час надсилання, а не повертати помилку.
const SEND_AUTO_RESTART_BROKEN_SESSION := 32

## Результат sendMessageToUser (Steamworks EResult): 1 — прийнято до відправлення.
const RESULT_OK := 1
## Тип лобі «лише друзі» (LOBBY_TYPE_FRIENDS_ONLY): видно й доступне лише друзям і запрошеним.
const LOBBY_FRIENDS_ONLY := 1
## lobby_joined.response: 1 — увійшли (CHAT_ROOM_ENTER_RESPONSE_SUCCESS).
const LOBBY_ENTER_OK := 1
## getSessionConnectionInfo.info_flags: з'єднання йде через реле Valve (k_nSteamNetworkConnectionInfoFlags_Relayed).
const INFO_FLAG_RELAYED := 16
## Стан з'єднання CONNECTION_STATE_CONNECTED.
const CONNECTION_CONNECTED := 3
## Аргумент, з яким Steam запускає гру, коли гравець приймає запрошення в лобі, а гра ще не запущена.
const CONNECT_LOBBY_ARG := "+connect_lobby"
## Скільки останніх цифр SteamID лишається в журналі: SteamID — персональні дані.
const SHORT_ID_DIGITS := 4

## Лобі створено (result: Steamworks EResult, 1 — успіх).
signal lobby_created(result: int, lobby_id: int)
## Вхід у лобі завершено (response: LOBBY_ENTER_OK або код відмови).
signal lobby_joined(lobby_id: int, response: int)
## Гравець прийняв запрошення (оверлей або список друзів), поки гра запущена: треба викликати join_lobby.
signal join_requested(lobby_id: int, friend_id: int)
## Склад лобі змінився (state: 1 — увійшов, 2 — вийшов, 4 — відвалився, 8 — вигнаний, 16 — забанений).
signal lobby_members_changed(lobby_id: int, changed_id: int, state: int)
## Дані лобі оновились (метадані дійшли до гостя).
signal lobby_data_updated(lobby_id: int)
## Напарник шле перше повідомлення, а сесії з ним ще немає: треба accept_session.
signal session_requested(remote_id: int)
## Сесію не вдалося встановити або вона обірвалась.
signal session_failed(reason: int, remote_id: int, connection_state: int, debug_message: String)
## Оверлей Steam відкрився або закрився.
signal overlay_toggled(active: bool)

## Steam ініціалізовано й ним можна користуватись.
var active := false
## Чому Steam недоступний: REASON_* ("" — доступний).
var reason := REASON_NOT_STARTED
## Пояснення від Steamworks до причини REASON_INIT_FAILED (англійською, для журналу).
var reason_detail := ""
## Код steamInitEx.status (-1 — ще не викликали).
var init_status := -1

var _steam: Object


## Чи є плагін GodotSteam у цій збірці (синглтон зареєстровано).
static func plugin_present() -> bool:
	return Engine.has_singleton(SINGLETON)


## Лінива ініціалізація Steam з app_id. Повертає true, якщо Steam доступний; інакше причина в reason / reason_detail.
## Повторний виклик після успіху нічого не робить. backend — підставний об'єкт замість синглтона плагіна, лише для
## тестів (tests/fake_steam.gd): у тестах справжній Steam не ініціалізуємо.
func start(app_id: int = TEST_APP_ID, backend: Object = null) -> bool:
	if active:
		return true
	if backend == null:
		if not plugin_present():
			reason = REASON_NO_PLUGIN
			return false
		backend = Engine.get_singleton(SINGLETON)
	_steam = backend
	# embed_callbacks = false: колбеки женемо самі в poll(), лише поки active
	var result: Dictionary = _steam.call("steamInitEx", app_id, false)
	init_status = int(result.get("status", -1))
	if init_status != INIT_OK:
		reason = REASON_INIT_FAILED
		reason_detail = String(result.get("verbal", ""))
		_steam = null
		return false
	active = true
	reason = ""
	reason_detail = ""
	_steam.connect("lobby_created", _on_lobby_created)
	_steam.connect("lobby_joined", _on_lobby_joined)
	_steam.connect("join_requested", _on_join_requested)
	_steam.connect("lobby_chat_update", _on_lobby_chat_update)
	_steam.connect("lobby_data_update", _on_lobby_data_update)
	_steam.connect("network_messages_session_request", _on_session_request)
	_steam.connect("network_messages_session_failed", _on_session_failed)
	_steam.connect("overlay_toggled", _on_overlay_toggled)
	return true


## Обробляє колбеки Steam (сигнали цього класу випромінюються лише тут). Викликати щокадру; без active — нічого.
func poll() -> void:
	if active:
		_steam.call("run_callbacks")


## Завершує роботу зі Steam (перед виходом із програми).
func shutdown() -> void:
	if not active:
		return
	_steam.disconnect("lobby_created", _on_lobby_created)
	_steam.disconnect("lobby_joined", _on_lobby_joined)
	_steam.disconnect("join_requested", _on_join_requested)
	_steam.disconnect("lobby_chat_update", _on_lobby_chat_update)
	_steam.disconnect("lobby_data_update", _on_lobby_data_update)
	_steam.disconnect("network_messages_session_request", _on_session_request)
	_steam.disconnect("network_messages_session_failed", _on_session_failed)
	_steam.disconnect("overlay_toggled", _on_overlay_toggled)
	_steam.call("steamShutdown")
	active = false
	reason = REASON_NOT_STARTED
	_steam = null


## Версія плагіна GodotSteam ("" — плагіна немає). Ініціалізації Steam не потребує.
static func plugin_version() -> String:
	if not plugin_present():
		return ""
	return String(Engine.get_singleton(SINGLETON).call("get_godotsteam_version"))


# --- Гравець ---

## Власний SteamID (0 — Steam недоступний).
func my_id() -> int:
	return int(_steam.call("getSteamID")) if active else 0


## Власний нік у Steam.
func my_name() -> String:
	return String(_steam.call("getPersonaName")) if active else ""


## Нік іншого гравця (друга або учасника лобі).
func name_of(steam_id: int) -> String:
	return String(_steam.call("getFriendPersonaName", steam_id)) if active else ""


## Чи ввімкнено оверлей Steam для цього процесу (без нього діалог запрошення не відкриється).
func overlay_enabled() -> bool:
	return bool(_steam.call("isOverlayEnabled")) if active else false


# --- Лобі ---

## Створює лобі «лише друзі» на max_members місць. Результат — сигнал lobby_created.
func create_lobby(max_members: int) -> void:
	if active:
		_steam.call("createLobby", LOBBY_FRIENDS_ONLY, max_members)


## Входить у лобі. Результат — сигнал lobby_joined.
func join_lobby(lobby_id: int) -> void:
	if active:
		_steam.call("joinLobby", lobby_id)


func leave_lobby(lobby_id: int) -> void:
	if active:
		_steam.call("leaveLobby", lobby_id)


## Метадані лобі (ставить лише власник).
func set_lobby_data(lobby_id: int, key: String, value: String) -> bool:
	return bool(_steam.call("setLobbyData", lobby_id, key, value)) if active else false


func lobby_data(lobby_id: int, key: String) -> String:
	return String(_steam.call("getLobbyData", lobby_id, key)) if active else ""


func lobby_owner(lobby_id: int) -> int:
	return int(_steam.call("getLobbyOwner", lobby_id)) if active else 0


## SteamID усіх учасників лобі (разом із собою).
func lobby_members(lobby_id: int) -> Array[int]:
	var out: Array[int] = []
	if not active:
		return out
	var count := int(_steam.call("getNumLobbyMembers", lobby_id))
	for i in count:
		out.append(int(_steam.call("getLobbyMemberByIndex", lobby_id, i)))
	return out


## Відкриває в оверлеї Steam діалог запрошення друзів у лобі (потрібен увімкнений оверлей).
func open_invite_dialog(lobby_id: int) -> void:
	if active:
		_steam.call("activateGameOverlayInviteDialog", lobby_id)


## Лобі з аргументів запуску «+connect_lobby <id>» (0 — немає). args — усі аргументи процесу
## (OS.get_cmdline_args() разом з OS.get_cmdline_user_args()).
static func launch_lobby_id(args: PackedStringArray) -> int:
	for i in args.size() - 1:
		if args[i] == CONNECT_LOBBY_ARG and args[i + 1].is_valid_int():
			return maxi(0, args[i + 1].to_int())
	return 0


## Командний рядок запуску від Steam (коли в налаштуваннях застосунку ввімкнено «Use launch command line»):
## той самий «+connect_lobby <id>», але не через аргументи ОС.
func launch_command_line() -> String:
	return String(_steam.call("getLaunchCommandLine")) if active else ""


# --- Networking Messages ---

## Надсилає пакет гравцеві (сесія створюється сама при першому надсиланні). flags — SEND_*, channel — номер каналу.
## Повертає Steamworks EResult: RESULT_OK — прийнято.
func send(remote_id: int, bytes: PackedByteArray, flags: int, channel: int) -> int:
	if not active:
		return 0
	return int(_steam.call("sendMessageToUser", remote_id, bytes, flags, channel))


## Пакети, що прийшли каналом: словники {payload: PackedByteArray, identity: int (SteamID відправника),
## message_number, time_received, size, channel, flags, ...}, не більше max_messages за виклик.
func receive(channel: int, max_messages: int) -> Array:
	if not active:
		return []
	return _steam.call("receiveMessagesOnChannel", channel, max_messages)


## Приймає сесію від гравця (у відповідь на session_requested).
func accept_session(remote_id: int) -> bool:
	return bool(_steam.call("acceptSessionWithUser", remote_id)) if active else false


func close_session(remote_id: int) -> bool:
	return bool(_steam.call("closeSessionWithUser", remote_id)) if active else false


## Стан сесії з гравцем: {connection_state, info_flags, pop_relay, remote_pop, end_reason, end_debug,
## debug_description, remote_address, ping, local_quality, remote_quality, ...} (порожній — Steam недоступний).
## Обережно: remote_address і debug_description містять адресу й SteamID напарника — у журнал лише через redact().
func session_info(remote_id: int) -> Dictionary:
	if not active:
		return {}
	return _steam.call("getSessionConnectionInfo", remote_id, true, true)


# --- Журнал без персональних даних ---

## SteamID для журналу: лише останні SHORT_ID_DIGITS цифр.
static func short_id(steam_id: int) -> String:
	var s := str(steam_id)
	return "…" + s.substr(maxi(0, s.length() - SHORT_ID_DIGITS))


## Прибирає з тексту Steamworks персональні дані, перш ніж писати його в журнал: SteamID (довгі числа та формат
## Steam3 «[U:1:N]»), адреси IPv4 та IPv6 (з портом), ім'я користувача ОС у шляхах. Краще вирізати зайве
## (час «12:34:56» теж стане <ip>), ніж пропустити адресу.
static func redact(text: String) -> String:
	var out := RegEx.create_from_string("\\[([A-Za-z]):(\\d+):\\d+(:\\d+)?\\]").sub(text, "[$1:$2:…]", true)
	out = RegEx.create_from_string("\\b\\d{1,3}(\\.\\d{1,3}){3}(:\\d+)?\\b").sub(out, "<ip>", true)
	out = RegEx.create_from_string("(?<![0-9A-Za-z])\\[?(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}\\]?(:\\d+)?").sub(
			out, "<ip>", true)
	out = RegEx.create_from_string("(/Users/|/home/|\\\\Users\\\\)[^/\\\\\\s]+").sub(out, "$1…", true)
	var long_number := RegEx.create_from_string("\\d{9,}")
	for m in long_number.search_all(out):
		var digits := m.get_string()
		out = out.replace(digits, "…" + digits.substr(digits.length() - SHORT_ID_DIGITS))
	return out


## Код точки присутності Valve (POP) як текст: число SteamNetworkingPOPID пакує 3–4 літери (напр. «fra», «waw»).
static func pop_name(pop_id: int) -> String:
	if pop_id == 0:
		return ""
	var out := ""
	for shift: int in [16, 8, 0, 24]:
		var c := (pop_id >> shift) & 0xFF
		if c != 0:
			out += char(c)
	return out


# --- Сигнали плагіна ---

func _on_lobby_created(result: int, lobby_id: int) -> void:
	lobby_created.emit(result, lobby_id)


func _on_lobby_joined(lobby_id: int, _permissions: int, _locked: bool, response: int) -> void:
	lobby_joined.emit(lobby_id, response)


func _on_join_requested(lobby_id: int, friend_id: int) -> void:
	join_requested.emit(lobby_id, friend_id)


func _on_lobby_chat_update(lobby_id: int, changed_id: int, _making_change_id: int, chat_state: int) -> void:
	lobby_members_changed.emit(lobby_id, changed_id, chat_state)


func _on_lobby_data_update(_success: int, lobby_id: int, _member_id: int) -> void:
	lobby_data_updated.emit(lobby_id)


func _on_session_request(remote_id: int) -> void:
	session_requested.emit(remote_id)


func _on_session_failed(reason_code: int, remote_id: int, connection_state: int, debug_message: String) -> void:
	session_failed.emit(reason_code, remote_id, connection_state, debug_message)


func _on_overlay_toggled(is_active: bool, _user_initiated: bool, _app_id: int) -> void:
	overlay_toggled.emit(is_active)
