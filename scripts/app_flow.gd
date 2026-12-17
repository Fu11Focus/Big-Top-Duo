class_name AppFlow
extends RefCounted
## Стани застосунку (без вузлів сцени — тестується напряму, tests/test_main_menu.gd): який екран зараз показано й
## куди веде дія головного меню, екрана «Грати онлайн» чи меню паузи. Вузли (меню, гру) створює й знищує app.gd за
## цими рішеннями.
##
## Старт: без прапорців CLI — головне меню; з будь-яким прапорцем розробника (NetCli: --host, --join, --room, --game…) —
## одразу гра, як до появи меню; запуск зі Steam із «+connect_lobby <id>» без прапорців (гравець прийняв запрошення,
## коли гра була вимкнена) — одразу екран «Грати онлайн», який входить у це лобі.
## Екрани налаштувань і керування з головного меню — Screen.SETTINGS і Screen.CONTROLS (у паузі ті самі екрани
## відкриває сама гра, стан застосунку при цьому лишається GAME). Фінальний екран — теж екран самої гри (FinaleMenu,
## стан GAME): онлайн-сесія під ним живе, доки гравець не піде в головне меню.

enum Screen { MENU, ONLINE, GAME, SETTINGS, CONTROLS }
## Що змінилось після дії: нічого, інший екран (app.gd перебудовує вузли) чи вихід із застосунку.
enum Change { NONE, SCREEN, QUIT }

var screen := Screen.MENU
## Скільки разів заходили в гру за цей запуск (перший вхід зі старту з прапорцями CLI теж рахується).
var games_started := 0
## Поточна гра — онлайн з екрана «Грати онлайн» (лобі Steam застосунку): після кінця сесії повертаємось на нього.
var online_game := false
var _cli: Dictionary


## cli — розібрані аргументи командного рядка (NetCli.parse); launch_lobby — лобі з «+connect_lobby <id>» (0 — немає).
func _init(cli: Dictionary, launch_lobby: int = 0) -> void:
	_cli = cli
	if bool(cli.direct):
		_enter_game(false)
	elif launch_lobby != 0:
		screen = Screen.ONLINE


## Аргументи для гри, в яку щойно ввійшли: старт із прапорцями CLI — вони самі (онлайн, кімната, штучна мережа);
## гра з меню — локальна з першої кімнати (онлайн-сесію поверх неї запускає app.gd), від CLI лишається тільки
## фільтр пристрою (--device).
func game_cli() -> Dictionary:
	if bool(_cli.direct) and games_started == 1:
		return _cli
	var local := NetCli.parse(PackedStringArray())
	local.device = _cli.device
	return local


## Чи це гра, запущена прапорцями розробника (перша гра зі старту з CLI): у неї свій онлайн, Steam застосунку
## її не чіпає.
func dev_game() -> bool:
	return screen == Screen.GAME and bool(_cli.direct) and games_started == 1


## Дія головного меню (MainMenu.update): «Грати разом» — у гру, «Грати онлайн» — на екран онлайну, «Керування» й
## «Налаштування» — на свої екрани, «Вийти» — вихід.
func on_menu_action(type: String) -> Change:
	if screen != Screen.MENU:
		return Change.NONE
	match type:
		"play_local":
			_enter_game(false)
			return Change.SCREEN
		"play_online":
			screen = Screen.ONLINE
			return Change.SCREEN
		"controls":
			screen = Screen.CONTROLS
			return Change.SCREEN
		"settings":
			screen = Screen.SETTINGS
			return Change.SCREEN
		"quit":
			return Change.QUIT
	return Change.NONE


## Дія екрана налаштувань із головного меню (SettingsMenu.update): «Назад» — у головне меню. Зміни самих
## налаштувань екран застосовує сам, стану застосунку вони не міняють.
func on_settings_action(type: String) -> Change:
	if screen != Screen.SETTINGS or type != "back":
		return Change.NONE
	screen = Screen.MENU
	return Change.SCREEN


## Дія екрана керування з головного меню (ControlsScreen.update): «Назад» ("close") — у головне меню.
func on_controls_action(type: String) -> Change:
	if screen != Screen.CONTROLS or type != "close":
		return Change.NONE
	screen = Screen.MENU
	return Change.SCREEN


## Дія екрана «Грати онлайн» (OnlineMenu.update): «Назад» — у головне меню, лобі готове — у гру.
func on_online_action(type: String) -> Change:
	if screen != Screen.ONLINE:
		return Change.NONE
	match type:
		"back":
			screen = Screen.MENU
			return Change.SCREEN
		"start":
			_enter_game(true)
			return Change.SCREEN
	return Change.NONE


## Дія гри: меню паузи (RoomMenu.update) — «У головне меню» чи «Вийти з гри»; "online_ended" — онлайн-сесія з
## екрана «Грати онлайн» скінчилась (напарник вийшов, зв'язок утрачено…): назад на цей екран із причиною.
## Решту дій гра обробляє сама.
func on_game_action(type: String) -> Change:
	if screen != Screen.GAME:
		return Change.NONE
	match type:
		"main_menu":
			screen = Screen.MENU
			return Change.SCREEN
		"online_ended":
			if not online_game:
				return Change.NONE
			screen = Screen.ONLINE
			return Change.SCREEN
		"quit":
			return Change.QUIT
	return Change.NONE


## Steam просить уваги гравця (OnlineMenu.wants_attention): прийшло запрошення друга або гра вже входить у лобі за
## запрошенням, прийнятим у клієнті Steam. З головного меню, екрана налаштувань і екрана керування — на екран «Грати онлайн». З локальної гри з меню —
## теж, але лише коли вхід у лобі вже почався (joining): саме запрошення гру не перериває, його покажемо в меню.
## Онлайн-гру й гру з прапорців розробника не чіпаємо.
func on_steam_attention(joining: bool) -> Change:
	if screen == Screen.MENU or screen == Screen.SETTINGS or screen == Screen.CONTROLS or (screen == Screen.GAME and joining and not online_game and not dev_game()):
		screen = Screen.ONLINE
		return Change.SCREEN
	return Change.NONE


func _enter_game(online: bool) -> void:
	screen = Screen.GAME
	online_game = online
	games_started += 1
