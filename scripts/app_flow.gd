class_name AppFlow
extends RefCounted
## Стани застосунку (без вузлів сцени — тестується напряму, tests/test_main_menu.gd): який екран зараз показано й
## куди веде дія головного меню чи меню паузи. Вузли (меню, гру) створює й знищує app.gd за цими рішеннями.
##
## Старт: без прапорців CLI — головне меню; з будь-яким прапорцем розробника (NetCli: --host, --join, --room, --game…) —
## одразу гра, як до появи меню. Майбутні екрани (онлайн-лобі, налаштування, фінал) — нові значення Screen і переходи тут.

enum Screen { MENU, GAME }
## Що змінилось після дії: нічого, інший екран (app.gd перебудовує вузли) чи вихід із застосунку.
enum Change { NONE, SCREEN, QUIT }

var screen := Screen.MENU
## Скільки разів заходили в гру за цей запуск (перший вхід зі старту з прапорцями CLI теж рахується).
var games_started := 0
var _cli: Dictionary


## cli — розібрані аргументи командного рядка (NetCli.parse).
func _init(cli: Dictionary) -> void:
	_cli = cli
	if bool(cli.direct):
		_enter_game()


## Аргументи для гри, в яку щойно ввійшли: старт із прапорцями CLI — вони самі (онлайн, кімната, штучна мережа);
## гра з головного меню — локальна з першої кімнати, від CLI лишається тільки фільтр пристрою (--device).
func game_cli() -> Dictionary:
	if bool(_cli.direct) and games_started == 1:
		return _cli
	var local := NetCli.parse(PackedStringArray())
	local.device = _cli.device
	return local


## Дія головного меню (MainMenu.update): «Грати разом» — у гру, «Вийти» — вихід.
func on_menu_action(type: String) -> Change:
	if screen != Screen.MENU:
		return Change.NONE
	match type:
		"play_local":
			_enter_game()
			return Change.SCREEN
		"quit":
			return Change.QUIT
	return Change.NONE


## Дія меню паузи в грі (RoomMenu.update): «У головне меню» чи «Вийти з гри»; решту дій гра обробляє сама.
func on_game_action(type: String) -> Change:
	if screen != Screen.GAME:
		return Change.NONE
	match type:
		"main_menu":
			screen = Screen.MENU
			return Change.SCREEN
		"quit":
			return Change.QUIT
	return Change.NONE


func _enter_game() -> void:
	screen = Screen.GAME
	games_started += 1
