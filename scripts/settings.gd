extends Node
## Налаштування гравця, що зберігаються між запусками (user://settings.cfg): мова, повний екран, «менше руху».
## Автозавантаження «Settings». Змінює їх екран налаштувань (SettingsScreen: головне меню й пауза); зміна діє одразу
## й одразу пишеться у файл. Файл старого формату (лише мова) читається як є: нові ключі беруть значення за
## замовчуванням.
##
## Запуск зі скриптом (--script: tools/test.sh, tools/screenshot.sh) файл гравця не читає й не пише (path порожній):
## тести не залежать від того, що гравець увімкнув у себе, і не псують його налаштування. Режим вікна не чіпаємо в
## будь-якому автоматичному запуску (SteamLog.is_auto_run: зі скриптом, headless, DUO_AUTO_RUN=1).

signal language_changed
## Змінилось будь-яке налаштування (мова теж): екран налаштувань перемальовує значення.
signal changed

const PATH := "user://settings.cfg"
const SECTION := "general"
## Мови гри в порядку перемикання. Нова мова = новий файл locale/<код>.po + код тут.
const LANGUAGES: Array[String] = ["uk", "en"]
const FALLBACK := "en"

var language := ""
## Повний екран (false — вікно). Перший запуск — вікно.
var fullscreen := false
## «Менше руху»: без декоративного руху в меню й рендері (UiMotion.reduced).
var reduced_motion := false
## Файл налаштувань; "" — не читати й не писати (запуск зі скриптом). Тест ставить свій тимчасовий шлях.
var path := PATH
## Чи міняти режим вікна (в автоматичних запусках — ні: тести й знімання кадру вікно не розгортають).
var apply_window := true
var _cfg := ConfigFile.new()


func _ready() -> void:
	if is_script_run():
		path = ""
	apply_window = not SteamLog.is_auto_run()
	load_settings()


## Чи Godot запущено зі скриптом замість гри (тести, знімання кадру).
static func is_script_run(args: PackedStringArray = OS.get_cmdline_args()) -> bool:
	return args.has("--script") or args.has("-s")


## Читає файл path (відсутній файл чи ключ — значення за замовчуванням) і застосовує все: мову, вікно, «менше руху».
func load_settings() -> void:
	_cfg = ConfigFile.new()
	if path != "":
		_cfg.load(path) # відсутній файл — не помилка, просто перший запуск
	language = str(_cfg.get_value(SECTION, "language", ""))
	if not LANGUAGES.has(language):
		language = _detect_language()
	fullscreen = _flag("fullscreen")
	reduced_motion = _flag("reduced_motion")
	_apply_language()
	_apply_window()
	_apply_motion()


## Наступна мова зі списку: пункт «Мова» екрана налаштувань (так мову міняє гравець) і клавіша розробника F2
## (app.gd, лише DevMode).
func cycle_language() -> void:
	set_language(LANGUAGES[(LANGUAGES.find(language) + 1) % LANGUAGES.size()])


func set_language(code: String) -> void:
	if not LANGUAGES.has(code) or code == language:
		return
	language = code
	_apply_language()
	_save("language", language)
	language_changed.emit()
	changed.emit()


func set_fullscreen(on: bool) -> void:
	if on == fullscreen:
		return
	fullscreen = on
	_apply_window()
	_save("fullscreen", fullscreen)
	changed.emit()


func set_reduced_motion(on: bool) -> void:
	if on == reduced_motion:
		return
	reduced_motion = on
	_apply_motion()
	_save("reduced_motion", reduced_motion)
	changed.emit()


## Прапорець із файла: true/false або число (не нуль — увімкнено); відсутній чи іншого типу — вимкнено.
func _flag(key: String) -> bool:
	var value: Variant = _cfg.get_value(SECTION, key, false)
	if value is bool:
		return value
	if value is int or value is float:
		return value != 0
	return false


func _save(key: String, value: Variant) -> void:
	_cfg.set_value(SECTION, key, value)
	if path != "":
		_cfg.save(path)


func _apply_language() -> void:
	TranslationServer.set_locale(language)


## Режим вікна: повний екран або звичайне вікно. Розгорнуте чи згорнуте гравцем вікно без потреби не чіпаємо.
func _apply_window() -> void:
	if not apply_window:
		return
	var mode := DisplayServer.window_get_mode()
	var is_full := mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	if fullscreen and not is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not fullscreen and is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)


func _apply_motion() -> void:
	UiMotion.reduced = reduced_motion


## Перший запуск: мова системи, якщо вона є в грі, інакше англійська.
func _detect_language() -> String:
	var os_lang := OS.get_locale_language()
	return os_lang if LANGUAGES.has(os_lang) else FALLBACK
