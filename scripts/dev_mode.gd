class_name DevMode
extends RefCounted
## Єдина ознака «це розробник»: службове на екрані (рядок клавіш розробника, seed кімнати, мережевий HUD, заголовок
## вікна «хост/гість») і клавіші розробника (F1 мережевий HUD, F2 мова, F3 наступна кімната, L3+R3) діють лише
## в режимі розробника. Гравець нічого з цього не бачить і не може натиснути.
##
## Правило: налагоджувальна збірка (редактор, «godot --path .») — розробник; експортована релізна — гравець.
## Прапорці командного рядка після «--» перемикають явно: «--dev» вмикає режим розробника в релізній збірці,
## «--player» показує гру «очима гравця» без експорту (godot --path . -- --player; разом із --game — одразу в гру).
## Якщо задано обидва, перемагає «--player». Тести підміняють режим через set_override.

## Прапорець: увімкнути режим розробника (потрібен лише в релізній збірці).
const DEV_ARG := "--dev"
## Прапорець: вимкнути режим розробника (подивитись гру, як її бачить гравець).
const PLAYER_ARG := "--player"

enum Override { NONE, PLAYER, DEV }

static var _override := Override.NONE
## Відповідь для цього запуску (аргументи й тип збірки за час роботи не міняються): −1 — ще не рахували.
static var _cached := -1


## Чи зараз режим розробника.
static func enabled() -> bool:
	if _override != Override.NONE:
		return _override == Override.DEV
	if _cached < 0:
		_cached = 1 if resolve(OS.is_debug_build(), OS.get_cmdline_user_args()) else 0
	return _cached == 1


## Правило без стану: тип збірки й аргументи після «--» → чи це розробник.
static func resolve(debug_build: bool, args: PackedStringArray) -> bool:
	if args.has(PLAYER_ARG):
		return false
	if args.has(DEV_ARG):
		return true
	return debug_build


## Підміна для тестів і знімання кадрів: Override.DEV / Override.PLAYER — примусово, Override.NONE — за правилом.
static func set_override(mode: Override) -> void:
	_override = mode
