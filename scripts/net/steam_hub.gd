class_name SteamHub
extends RefCounted
## Steam у шляху гравця (P8 крок 4): SteamService, SteamLobby і журнал, що належать застосунку (app.gd) й живуть між
## головним меню, екраном «Грати онлайн» (OnlineMenu) і грою. Без вузлів сцени; час подає власник.
##
## Steam піднімається одразу (start): так запрошення друга видно ще в головному меню, а пункт «Грати онлайн»
## знає, чи він доступний. Якщо клієнт Steam не запущено — пробуємо знову (retry) з наростаючою паузою
## RETRY_STEPS_USEC, і лише поки гравець у меню чи на екрані «Грати онлайн» (під час гри retry ніхто не викликає). Після кінця гри (game_ended) лобі закрите; на виході із застосунку — shutdown().
##
## Запуск із прапорців розробника (--steam-host / --steam-join) сюди не потрапляє: там свій водій SteamOnline із
## власним сервісом. Двох сервісів одночасно бути не повинно — app.gd створює цей об'єкт лише коли показує меню.
##
## Журнал: user://steam_online.log (SteamLog), як у водія з прапорців: перебіг лобі, сирі колбеки Steam, переходи
## екрана «Грати онлайн», кінець гри. SteamID і номери лобі скорочені, ніків немає. Попередні сесії — поруч у
## steam_online.1.log … .8.log; автоматичний запуск (тести, знімання кадрів) пише в steam_online.auto.log.

## Паузи між спробами підняти Steam знову, якщо клієнт не запущено (5, 10, 20 с, далі щоразу 30 с): гравець
## запустив Steam уже після гри — пункт «Грати онлайн» оживає сам, без перезапуску; а якщо Steam так і не запустять,
## гра не смикає його щокілька секунд.
const RETRY_STEPS_USEC: Array[int] = [5_000_000, 10_000_000, 20_000_000, 30_000_000]
## Перша пауза (для тестів і читачів коду).
const RETRY_USEC := 5_000_000
## Пояснення на квитку «Грати онлайн» у головному меню, коли Steam недоступний (ключі перекладу).
const NO_PLUGIN_KEY := "menu.main.online.no_plugin"
const NO_CLIENT_KEY := "menu.main.online.no_client"

var service: SteamService
var lobby: SteamLobby
## Лобі з «+connect_lobby <id>» у аргументах запуску (0 — немає): гравець прийняв запрошення, коли гра була вимкнена.
var launch_lobby := 0
## Файл журналу (null — не пишемо: тести).
var diag: SteamLog
## Куди писати журнал замість файла: Callable(text: String) — для тестів.
var log_sink := Callable()

var _callbacks: SteamCallbackLog
var _backend: Object
var _next_retry := 0
## Скільки спроб підняти Steam уже провалилось поспіль (індекс паузи в RETRY_STEPS_USEC).
var _failed_starts := 0
## Остання записана в журнал причина недоступності Steam (щоб не повторювати її щоразу).
var _logged_reason := ""
var _down := false


## backend — підставний Steam замість плагіна (тести, знімання кадрів); file_log — писати файл журналу.
func _init(backend: Object = null, file_log: bool = true) -> void:
	_backend = backend
	service = SteamService.new()
	if file_log:
		diag = SteamLog.new()
		diag.echo = true
		diag.open()
	service.diag_sink = log_line
	# Журнал сирих колбеків підписуємо раніше за лобі: у журналі колбек іде перед реакцією лобі на нього
	_callbacks = SteamCallbackLog.new(service, log_line, _log_limited)
	lobby = SteamLobby.new(service)
	lobby.backend = backend
	lobby.log_sink = _log_lobby


## Піднімає Steam. true — доступний. Причину недоступності для головного меню дає unavailable_key().
func start(now_usec: int) -> bool:
	if _down:
		return false
	if service.active:
		return true
	if _logged_reason == "":
		_log_own("steam player path start: godot %s, os %s, godotsteam %s, protocol %d%s" % [
				Engine.get_version_info().string, OS.get_name(),
				SteamService.plugin_version() if SteamService.plugin_present() else "(no plugin)",
				NetProtocol.PROTOCOL_VERSION, ", launch lobby" if launch_lobby != 0 else ""])
	if not service.start(lobby.app_id, _backend):
		_next_retry = now_usec + RETRY_STEPS_USEC[mini(_failed_starts, RETRY_STEPS_USEC.size() - 1)]
		_failed_starts += 1
		if service.reason != _logged_reason:
			_logged_reason = service.reason
			_log_own("steam unavailable: %s (status %d) %s" % [service.reason, service.init_status,
					SteamService.redact(service.reason_detail)])
		return false
	_logged_reason = "ok"
	_failed_starts = 0
	_log_own("steam ok: app %d, me %s, overlay_enabled=%s" % [service.app_id, SteamService.short_id(service.my_id()),
			service.overlay_enabled()])
	_log_own(service.friends_diag())
	return true


## Чи можна грати онлайн просто зараз.
func available() -> bool:
	return service.active


## Ключ перекладу пояснення, чому «Грати онлайн» недоступний ("" — доступний).
func unavailable_key() -> String:
	if service.active:
		return ""
	return NO_PLUGIN_KEY if service.reason == SteamService.REASON_NO_PLUGIN else NO_CLIENT_KEY


## Steam недоступний, бо клієнт не запущено: пробуємо ще раз, щоразу рідше (RETRY_STEPS_USEC). Без плагіна не
## пробуємо взагалі. Викликати лише поки показано меню чи екран «Грати онлайн».
## true — стан доступності щойно змінився (меню варто перемалювати).
func retry(now_usec: int) -> bool:
	if _down or service.active or service.reason == SteamService.REASON_NO_PLUGIN or now_usec < _next_retry:
		return false
	return start(now_usec)


## Крок (60 Гц, і в меню, і в грі): колбеки Steam, лобі, тайм-аути.
func update(now_usec: int) -> void:
	if service.active:
		lobby.update(now_usec)


## Лобі готове, його транспорт віддано грі (NetSession).
func game_started() -> void:
	log_line("game session starts: %s, session with %s: %s" % ["host" if lobby.is_host else "guest",
			SteamService.short_id(lobby.partner_id), service.session_diag(lobby.partner_id)])


## Гра скінчилась або гравець вийшов із неї (end_reason — NetSession.End; NONE — сесії не було чи вона ще йшла):
## покинути лобі й закрити сесію з напарником. Без лобі нічого не робить.
func game_ended(end_reason: int = NetSession.End.NONE) -> void:
	if lobby.state == SteamLobby.State.IDLE:
		return
	var partner := lobby.partner_id
	log_line("game session ended: %s; session with %s: %s" % [NetSession.End.keys()[end_reason]
			if end_reason >= 0 and end_reason < NetSession.End.size() else str(end_reason),
			SteamService.short_id(partner), service.session_diag(partner) if partner != 0 else "-"])
	lobby.finish()


## Вихід із застосунку: покинути лобі, дати піти прощальному пакету, завершити роботу зі Steam. Повторний виклик
## нічого не робить.
func shutdown() -> void:
	if _down:
		return
	_down = true
	lobby.cancel()
	lobby.detach()
	_log_own("steam player path end")
	service.shutdown()
	service.diag_sink = Callable()
	if diag != null:
		diag.close()


## Рядок у журнал (файл і консоль або log_sink тесту). Ідентифікатори скорочує той, хто пише.
func log_line(text: String) -> void:
	if log_sink.is_valid():
		log_sink.call(text)
	elif diag != null:
		diag.write(text)


## Службовий рядок запуску (версії, стан Steam, кінець): запуск лише з такими рядками в історію журналів не йде
## (SteamLog.ACTIVITY_MARK), тож порожні запуски не витісняють справжні сесії.
func _log_own(text: String) -> void:
	if log_sink.is_valid():
		log_sink.call(text)
	elif diag != null:
		diag.write(text, false)


func _log_lobby(text: String) -> void:
	log_line("lobby: " + text)


func _log_limited(kind: String, text: String) -> void:
	if not log_sink.is_valid() and diag != null:
		diag.write_limited(kind, text)
	else:
		log_line(text)
