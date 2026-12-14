class_name SteamOnline
extends RefCounted
## Онлайн через Steam із командного рядка (P8 крок 3) — тимчасовий водій лобі для живих тестів, доки немає екрана
## «Грати онлайн»: прапорці NetCli --steam-host / --steam-invite / --steam-join і запуск зі Steam із
## «+connect_lobby <id>». Тримає SteamService і SteamLobby, каже main.gd, що показати гравцю (ключ перекладу) і коли
## транспорт готовий для NetSession. Уся логіка лобі — у SteamLobby; тут лише сценарій прапорців і журнал.
##
## Хост: створює лобі; з --steam-invite запрошує друга, чий нік починається із заданого тексту (поки друг не онлайн —
## шукає знову раз на INVITE_RETRY_USEC). Якщо друг зайшов і вийшов до старту, запрошує ще раз — і все: далі хост
## бачить причину, а друг не отримує сповіщення по колу (так було б, наприклад, за різних версій гри). Без
## --steam-invite друкує в консоль друзів онлайн і, якщо є оверлей, відкриває діалог запрошення.
## Гість (--steam-join): чекає запрошення й приймає його сам — тільки від друга (SteamLobby.auto_accept_invites; екран
## «Грати онлайн» замінить це явним підтвердженням). Запуск із «+connect_lobby <id>» без --steam-join входить лише в
## це одне лобі й нічого більше сам не приймає. Прийняте в клієнті Steam запрошення (join_requested) працює завжди.
##
## Ще одна гра: після кінця сесії хост через REMATCH_DELAY_USEC (гравець устигає прочитати, чому гра скінчилась)
## створює лобі знову й запрошує друга один раз; гість приймає. Після відмови в рукостисканні (NO_REPLAY_ENDS) —
## ні. Помилка лобі в хоста (не створилось, тайм-аут з'єднання): одна автоматична повторна спроба, далі — порада
## перезапустити гру.
##
## Журнал: консоль і файл user://steam_online.log (SteamLog) — перебіг лобі, порядок колбеків Steam, стан сесії,
## закриття сесій, кінець гри: усе, що треба надіслати після живого тесту. SteamID і номери лобі скорочені, ніків і
## адрес немає (у консолі нік друга — три літери); текст із прапорця --steam-invite не пишеться.

## Статус для гравця за станом лобі (ключі перекладу); READY — порожньо: далі екран ролей.
const STATUS_KEYS := {
	SteamLobby.State.CREATING: "hud.net.steam.status.creating",
	SteamLobby.State.WAITING_FRIEND: "hud.net.steam.status.waiting_friend",
	SteamLobby.State.JOINING: "hud.net.steam.status.joining",
	SteamLobby.State.CONNECTING: "hud.net.steam.status.connecting",
}
## Гість без лобі: чекаємо запрошення.
const WAITING_INVITE_KEY := "hud.net.steam.status.waiting_invite"
## Хост після гри: чекаємо друга для ще однієї.
const REMATCH_KEY := "hud.net.steam.status.rematch"
## Хост після помилки лобі: зараз буде повторна спроба.
const RETRYING_KEY := "hud.net.steam.status.retrying"
## Хост: повторна спроба теж не вдалась — треба перезапустити гру.
const GAVE_UP_KEY := "hud.net.steam.error.gave_up"
## Хост: друг двічі зайшов і вийшов до старту — більше не запрошуємо.
const FRIEND_FAILED_KEY := "hud.net.steam.error.friend_failed"
## Повідомлення про помилку лобі (SteamLobby.Fail → ключ перекладу).
const ERROR_KEYS := {
	SteamLobby.Fail.NO_PLUGIN: "hud.net.steam.error.no_plugin",
	SteamLobby.Fail.NO_CLIENT: "hud.net.steam.error.no_client",
	SteamLobby.Fail.CREATE_FAILED: "hud.net.steam.error.create_failed",
	SteamLobby.Fail.LOBBY_GONE: "hud.net.steam.error.lobby_gone",
	SteamLobby.Fail.LOBBY_FULL: "hud.net.steam.error.lobby_full",
	SteamLobby.Fail.JOIN_FAILED: "hud.net.steam.error.join_failed",
	SteamLobby.Fail.FOREIGN_LOBBY: "hud.net.steam.error.foreign_lobby",
	SteamLobby.Fail.VERSION_MISMATCH: "hud.net.steam.error.version",
	SteamLobby.Fail.PARTNER_LEFT: "hud.net.steam.error.partner_left",
	SteamLobby.Fail.CONNECT_TIMEOUT: "hud.net.steam.error.timeout",
}
## Помилки лобі, після яких хост один раз пробує створити лобі знову.
const RETRY_FAILS: Array[int] = [SteamLobby.Fail.CREATE_FAILED, SteamLobby.Fail.CONNECT_TIMEOUT]
## Як часто повторювати пошук друга для --steam-invite, поки він не знайшовся онлайн (5 с).
const INVITE_RETRY_USEC := 5_000_000
## Скільки разів щонайбільше запросити друга в перше лобі (друге запрошення — якщо він зайшов і вийшов до старту) і
## в лобі для ще однієї гри.
const INVITES_FIRST := 2
const INVITES_REMATCH := 1
## Скільки показувати повідомлення (помилка лобі, кінець гри), перш ніж напис знову стане статусом очікування (6 с).
const STATUS_QUIET_USEC := 6_000_000
## Через скільки після кінця гри хост створює лобі для ще однієї (6 с): гравці встигають прочитати, чому гра
## скінчилась, і екран ролей не вискакує одразу.
const REMATCH_DELAY_USEC := 6_000_000
## Через скільки після помилки лобі хост робить єдину повторну спробу (6 с).
const RETRY_DELAY_USEC := 6_000_000
## Через скільки після готовності сесії ще раз записати її стан у журнал (5 с): пінг і маршрут устигають устоятися.
const SETTLED_DIAG_USEC := 5_000_000
## Після яких кінців сесії (NetSession.End) хост не створює лобі знову: несумісні версії чи дані гри — повторна
## спроба скінчилась би так само, і так по колу.
const NO_REPLAY_ENDS: Array[int] = [NetSession.End.REJECTED, NetSession.End.BAD_START]
## Скільки друзів онлайн щонайбільше друкувати в консоль.
const CONSOLE_FRIENDS_MAX := 20

var service: SteamService
var lobby: SteamLobby
## Режим хоста (--steam-host); інакше — гість.
var hosting := false
## Гість приймає запрошення друзів сам (лише явний --steam-join).
var auto_accept := false
## Початок ніка друга для запрошення ("" — не запрошувати).
var invite_prefix := ""
## Лобі з «+connect_lobby <id>» (0 — немає): увійти в нього одразу.
var launch_lobby := 0
## Друкувати перебіг у консоль (у грі — так, у тестах — ні).
var log_enabled := true
## Куди писати журнал замість консолі й файла: Callable(text: String) — для тесту.
var log_sink := Callable()
## Файл журналу (null — не пишемо: тести з готовим сервісом).
var diag: SteamLog

## Транспорт поточного READY уже віддано NetSession.
var _taken := false
## Коли хост створить лобі знову (0 — не заплановано): ще одна гра або повторна спроба після помилки.
var _rehost_at := 0
## Лобі створюється повторно після помилки (а не для ще однієї гри): гравець бачить «пробуємо ще раз».
var _retry := false
## Поточне чи заплановане лобі — для ще однієї гри (інакше — перше чи повторна спроба).
var _rematch := false
## Скільки автоматичних повторних спроб створити лобі після помилки лишилось.
var _retries_left := 1
## Повторна спроба теж провалилась.
var _gave_up := false
## Скільки запрошень ще можна надіслати в поточне лобі.
var _invites_left := INVITES_FIRST
var _next_invite := 0
var _friends_printed := false
## Повідомлення для гравця, які треба показати на час (ключі перекладу), у порядку появи.
var _notices: Array[String] = []
var _last_status := ""
var _last_invite_note := ""
var _now := 0
var _quiet_until := 0
## Коли вдруге записати стан сесії в журнал (0 — не треба).
var _settled_diag_at := 0
var _was_ready := false


## Водій за аргументами: cli — NetCli.parse, os_args — усі аргументи процесу, і звичайні, і після «--» (для
## «+connect_lobby»). null — Steam не просили: локальна гра чи ENet як раніше. service_value — готовий SteamService
## (тести з підставним Steam); без нього водій пише ще й файл журналу.
static func create(cli: Dictionary, os_args: PackedStringArray, service_value: SteamService = null) -> SteamOnline:
	var target := SteamService.launch_lobby_id(os_args)
	var mode := String(cli.get("steam", ""))
	if String(cli.get("mode", "")) != "" or (mode == "" and target == 0):
		return null
	var online := SteamOnline.new()
	if service_value == null:
		online.diag = SteamLog.new()
	online.service = service_value if service_value != null else SteamService.new()
	online.hosting = mode == "host"
	online.auto_accept = mode == "join"
	online.invite_prefix = String(cli.get("steam_invite", ""))
	online.launch_lobby = 0 if online.hosting else target
	# Журнал сирих колбеків підписуємо раніше за лобі: у журналі колбек іде перед реакцією лобі на нього
	online._connect_diag()
	online.lobby = SteamLobby.new(online.service)
	online.lobby.failed.connect(online._on_lobby_failed)
	return online


## Початок: хост створює лобі, гість входить у лобі із запуску або чекає запрошення.
func begin(now_usec: int) -> void:
	_now = now_usec
	if diag != null:
		diag.echo = log_enabled
		diag.open()
	lobby.log_enabled = log_enabled
	lobby.log_sink = _log_lobby
	service.diag_sink = _log
	lobby.auto_accept_invites = auto_accept
	_log("steam online start: godot %s, os %s, godotsteam %s, protocol %d, mode %s%s" % [
			Engine.get_version_info().string, OS.get_name(),
			SteamService.plugin_version() if SteamService.plugin_present() else "(no plugin)",
			NetProtocol.PROTOCOL_VERSION, "host" if hosting else "guest", ", launch lobby" if launch_lobby != 0 else ""])
	if not lobby.ensure_steam():
		_log("steam unavailable: %s (status %d) %s" % [service.reason, service.init_status,
				SteamService.redact(service.reason_detail)])
		return
	_log("steam ok: app %d, me %s, overlay_enabled=%s" % [service.app_id, SteamService.short_id(service.my_id()),
			service.overlay_enabled()])
	_log(service.friends_diag())
	if hosting:
		lobby.host(now_usec)
	elif launch_lobby != 0:
		lobby.join(launch_lobby, now_usec)


## Крок (60 Гц): лобі, повторне створення лобі (ще одна гра, спроба після помилки), запрошення друга.
func update(now_usec: int) -> void:
	_now = now_usec
	if not service.active:
		return
	lobby.update(now_usec)
	var is_ready := lobby.state == SteamLobby.State.READY
	if is_ready and not _was_ready:
		_retries_left = 1
		_retry = false
		_gave_up = false
		_settled_diag_at = _now + SETTLED_DIAG_USEC
	_was_ready = is_ready
	if _settled_diag_at != 0 and _now >= _settled_diag_at:
		_settled_diag_at = 0
		if is_ready:
			_log("session after %d s: %s" % [SETTLED_DIAG_USEC / 1_000_000, service.session_diag(lobby.partner_id)])
	if _rehost_at != 0 and _now >= _rehost_at and lobby.state == SteamLobby.State.IDLE:
		_rehost_at = 0
		_invites_left = INVITES_REMATCH if _rematch else INVITES_FIRST
		_next_invite = 0
		_friends_printed = false
		_log("creating a lobby again (%s)" % ("retry after a lobby error" if _retry else "one more game"))
		lobby.host(now_usec)
	if hosting and lobby.state == SteamLobby.State.WAITING_FRIEND:
		_invite_friend(now_usec)


## Чи готовий транспорт для нової NetSession (лобі READY і транспорт ще не забрано).
func ready() -> bool:
	return lobby.state == SteamLobby.State.READY and not _taken


## Транспорт для NetSession (раз на кожне READY). Роль — is_host().
func take_transport() -> NetTransport:
	_taken = true
	return lobby.transport


func is_host() -> bool:
	return lobby.is_host


## NetSession скінчилась із причиною end_reason (NetSession.End): вийти з лобі. Хост через REMATCH_DELAY_USEC створить
## лобі для ще однієї гри (крім NO_REPLAY_ENDS) і запросить друга один раз; гість знову чекає запрошення (і приймає
## те, що прийшло ще під час гри).
func finish(end_reason: int = NetSession.End.NONE) -> void:
	var partner := lobby.partner_id
	_log("game session ended: %s; session with %s: %s" % [NetSession.End.keys()[end_reason]
			if end_reason >= 0 and end_reason < NetSession.End.size() else str(end_reason),
			SteamService.short_id(partner), service.session_diag(partner) if partner != 0 else "-"])
	_taken = false
	_settled_diag_at = 0
	_quiet_until = _now + STATUS_QUIET_USEC
	lobby.finish()
	if hosting and not NO_REPLAY_ENDS.has(end_reason):
		_rematch = true
		_retry = false
		_rehost_at = _now + REMATCH_DELAY_USEC
		_log("one more game: a new lobby in %d s, the friend will be invited once" % (REMATCH_DELAY_USEC / 1_000_000))
	elif hosting:
		_log("no new lobby after this ending: restart the game with --steam-host to play again")


## Вихід із гри: більше нічого не приймати, покинути лобі, дати піти прощальному пакету, завершити роботу зі Steam.
func shutdown() -> void:
	_rehost_at = 0
	lobby.auto_accept_invites = false
	lobby.cancel()
	lobby.detach()
	_log("steam online end")
	service.shutdown()
	service.diag_sink = Callable()
	if diag != null:
		diag.close()


## Ключ перекладу статусу очікування зараз ("" — показувати нічого). Помилки йдуть окремо, повідомленнями на час.
func status_key() -> String:
	if lobby.state == SteamLobby.State.WAITING_FRIEND and _rematch:
		return REMATCH_KEY
	if lobby.state == SteamLobby.State.CREATING and _retry:
		return RETRYING_KEY
	if lobby.state != SteamLobby.State.IDLE:
		return STATUS_KEYS.get(lobby.state, "")
	if _rehost_at != 0:
		return RETRYING_KEY if _retry else REMATCH_KEY
	if _gave_up:
		return GAVE_UP_KEY
	return WAITING_INVITE_KEY if service.active and auto_accept else ""


## Що показати гравцю, якщо це змінилось із минулого виклику: {key: ключ перекладу ("" — прибрати напис), sticky:
## тримати на екрані, доки не зміниться (статус очікування), чи показати на час (помилка)}. Нічого нового — порожній
## словник. Після повідомлення на час і після кінця гри статус очікування повертається за STATUS_QUIET_USEC.
func take_status() -> Dictionary:
	if not _notices.is_empty():
		var notice: String = _notices.pop_front()
		_last_status = notice
		_quiet_until = _now + STATUS_QUIET_USEC
		return {"key": notice, "sticky": false}
	var key := status_key()
	# Поки висить повідомлення на час, статус не міняємо; виняток — лобі готове: напис прибираємо під екран ролей
	if key == _last_status or (_now < _quiet_until and lobby.state != SteamLobby.State.READY):
		return {}
	_last_status = key
	return {"key": key, "sticky": true}


func _on_lobby_failed(error: int) -> void:
	_notices.append(String(ERROR_KEYS.get(error, "")))
	if not hosting or lobby.state != SteamLobby.State.IDLE or not RETRY_FAILS.has(error):
		return
	if _retries_left > 0:
		_retries_left -= 1
		_retry = true
		_rehost_at = _now + RETRY_DELAY_USEC
		_log("lobby error %s: one automatic retry in %d s" % [SteamLobby.Fail.keys()[error], RETRY_DELAY_USEC / 1_000_000])
	else:
		_gave_up = true
		_log("lobby error %s again: giving up. Check Steam and the network, then restart the game with --steam-host"
				% SteamLobby.Fail.keys()[error])


## Хост чекає друга: запросити за початком ніка (--steam-invite) або підказати, кого можна запросити.
func _invite_friend(now_usec: int) -> void:
	if invite_prefix == "":
		if not _friends_printed:
			_friends_printed = true
			_print_friends()
			if lobby.open_invite_overlay():
				_log("invite dialog opened in Steam overlay")
		return
	if now_usec < _next_invite:
		return
	_next_invite = now_usec + INVITE_RETRY_USEC
	var matches: Array[Dictionary] = []
	for friend in lobby.friends():
		if friend.online and String(friend.name).to_lower().begins_with(invite_prefix.to_lower()):
			matches.append(friend)
	if matches.is_empty():
		_note("no online friend matches --steam-invite yet, retrying")
		return
	if matches.size() > 1:
		var ids: Array[String] = []
		for friend in matches:
			ids.append(SteamService.short_id(int(friend.id)))
		_note("--steam-invite matches %d online friends (%s): make it longer" % [matches.size(), ", ".join(ids)])
		return
	var target := int(matches[0].id)
	var invited := lobby.invite_state(target)
	if invited == SteamLobby.Invite.SENT or invited == SteamLobby.Invite.JOINED:
		return
	if _invites_left <= 0:
		if invited == SteamLobby.Invite.LEFT and _last_invite_note != "gave up":
			_notices.append(FRIEND_FAILED_KEY)
		_note("gave up", "friend %s joined and left before the game started; not inviting again. Check that both PCs run the same game version; the friend can still join from the Steam friends list"
				% SteamService.short_id(target))
		return
	if lobby.invite(target):
		_invites_left -= 1
		_note("invited %s" % SteamService.short_id(target), "invited friend %s (invites left for this lobby: %d)"
				% [SteamService.short_id(target), _invites_left])
		_last_invite_note = "" # наступне запрошення тому самому другові теж має потрапити в журнал
	else:
		_note("Steam refused the invite, retrying")


func _print_friends() -> void:
	var lines: Array[String] = []
	for friend in lobby.friends():
		if not friend.online or lines.size() >= CONSOLE_FRIENDS_MAX:
			continue
		lines.append("%d. %s (%s)%s" % [lines.size() + 1, SteamService.short_name(String(friend.name)),
				SteamService.short_id(int(friend.id)), " in this game" if friend.in_this_game else ""])
	# Скорочені ніки — лише в консоль (щоб розробник упізнав друга); у файл журналу ніки не йдуть узагалі
	_console("friends online: %s. Invite one with --steam-invite <beginning of the name>, or let them join from the Steam friends list"
			% ("none" if lines.is_empty() else "; ".join(lines)))
	_file("friends online listed in console: %d" % lines.size())


## Рядок про запрошення — лише коли він змінився (пошук друга повторюється раз на кілька секунд). text — що писати
## ("" — сам tag).
func _note(tag: String, text: String = "") -> void:
	if tag != _last_invite_note:
		_last_invite_note = tag
		_log(text if text != "" else tag)


# --- Журнал ---

## Сирі колбеки Steam — у журнал, у порядку приходу (для живого тесту: порядок колбеків лобі, що приходить, коли
## напарник закриває сесію).
func _connect_diag() -> void:
	# Методи, а не лямбди: лямбда тримала б посилання на водія й утворила б цикл із сервісом
	service.lobby_created.connect(_diag_lobby_created)
	service.lobby_joined.connect(_diag_lobby_joined)
	service.lobby_data_updated.connect(_diag_lobby_data)
	service.lobby_members_changed.connect(_diag_members)
	service.join_requested.connect(_diag_join_requested)
	service.lobby_invited.connect(_diag_invited)
	service.session_requested.connect(_diag_session_requested)
	service.session_failed.connect(_diag_session_failed)


func _diag_lobby_created(result: int, id: int) -> void:
	_log("steam callback lobby_created: result %d, lobby %s" % [result, SteamService.short_id(id)])


func _diag_lobby_joined(id: int, response: int) -> void:
	_log("steam callback lobby_joined: lobby %s, response %d" % [SteamService.short_id(id), response])


func _diag_lobby_data(id: int) -> void:
	_limited("lobby_data", "steam callback lobby_data_update: lobby %s" % SteamService.short_id(id))


func _diag_members(id: int, who: int, chat_state: int) -> void:
	_log("steam callback lobby_chat_update: lobby %s, member %s, state %d" % [SteamService.short_id(id),
			SteamService.short_id(who), chat_state])


func _diag_join_requested(id: int, friend: int) -> void:
	_log("steam callback join_requested: lobby %s, friend %s" % [SteamService.short_id(id), SteamService.short_id(friend)])


func _diag_invited(inviter: int, id: int, game: int) -> void:
	_log("steam callback lobby_invite: lobby %s, from %s, game %d" % [SteamService.short_id(id),
			SteamService.short_id(inviter), game])


func _diag_session_requested(who: int) -> void:
	_limited("session_request", "steam callback session_request: from %s" % SteamService.short_id(who))


func _diag_session_failed(reason: int, who: int, connection_state: int, debug: String) -> void:
	_limited("session_failed", "steam callback session_failed: with %s, reason %d, state %d, %s" % [
			SteamService.short_id(who), reason, connection_state, SteamService.redact(debug)])


func _log_lobby(text: String) -> void:
	_log("lobby: " + text)


func _log(text: String) -> void:
	if log_sink.is_valid():
		log_sink.call(text)
	elif diag != null:
		diag.write(text) # сам дублює в консоль (echo)
	elif log_enabled:
		print("[steam] ", text)


## Рядок, який може повторюватись без кінця: у файлі — з обмеженням кількості.
func _limited(kind: String, text: String) -> void:
	if not log_sink.is_valid() and diag != null:
		diag.write_limited(kind, text)
	else:
		_log(text)


## Лише в консоль (не у файл журналу).
func _console(text: String) -> void:
	if log_sink.is_valid():
		log_sink.call(text)
	elif log_enabled:
		print("[steam] ", text)


## Лише у файл журналу.
func _file(text: String) -> void:
	if not log_sink.is_valid() and diag != null:
		diag.write(text)
