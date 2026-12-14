class_name SteamCallbackLog
extends RefCounted
## Сирі колбеки Steam — у журнал, у порядку приходу (для розбору живих тестів: порядок колбеків лобі, що приходить,
## коли напарник закриває сесію). Спільне для водія з прапорців (SteamOnline) і шляху гравця (SteamHub).
## Підписувати раніше за SteamLobby: тоді в журналі колбек іде перед реакцією лобі на нього.
## SteamID і номери лобі скорочені, ніків немає, тексти Steamworks — через SteamService.redact.
##
## Власник тримає цей об'єкт сам: підписка на сигнал посилання не тримає.

## Куди писати рядок: Callable(text: String).
var _write: Callable
## Куди писати рядок, що може повторюватись без кінця: Callable(kind: String, text: String).
var _write_limited: Callable


func _init(service: SteamService, write: Callable, write_limited: Callable) -> void:
	_write = write
	_write_limited = write_limited
	# Методи, а не лямбди: лямбда тримала б посилання на власника й утворила б цикл із сервісом
	service.lobby_created.connect(_lobby_created)
	service.lobby_joined.connect(_lobby_joined)
	service.lobby_data_updated.connect(_lobby_data)
	service.lobby_members_changed.connect(_members)
	service.join_requested.connect(_join_requested)
	service.lobby_invited.connect(_invited)
	service.session_requested.connect(_session_requested)
	service.session_failed.connect(_session_failed)


func _lobby_created(result: int, id: int) -> void:
	_write.call("steam callback lobby_created: result %d, lobby %s" % [result, SteamService.short_id(id)])


func _lobby_joined(id: int, response: int) -> void:
	_write.call("steam callback lobby_joined: lobby %s, response %d" % [SteamService.short_id(id), response])


func _lobby_data(id: int) -> void:
	_write_limited.call("lobby_data", "steam callback lobby_data_update: lobby %s" % SteamService.short_id(id))


func _members(id: int, who: int, chat_state: int) -> void:
	_write.call("steam callback lobby_chat_update: lobby %s, member %s, state %d" % [SteamService.short_id(id),
			SteamService.short_id(who), chat_state])


func _join_requested(id: int, friend: int) -> void:
	_write.call("steam callback join_requested: lobby %s, friend %s" % [SteamService.short_id(id),
			SteamService.short_id(friend)])


func _invited(inviter: int, id: int, game: int) -> void:
	_write.call("steam callback lobby_invite: lobby %s, from %s, game %d" % [SteamService.short_id(id),
			SteamService.short_id(inviter), game])


func _session_requested(who: int) -> void:
	_write_limited.call("session_request", "steam callback session_request: from %s" % SteamService.short_id(who))


func _session_failed(reason: int, who: int, connection_state: int, debug: String) -> void:
	_write_limited.call("session_failed", "steam callback session_failed: with %s, reason %d, state %d, %s" % [
			SteamService.short_id(who), reason, connection_state, SteamService.redact(debug)])
