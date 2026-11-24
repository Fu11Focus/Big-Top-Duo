extends Node
## Налаштування гравця, що зберігаються між запусками (user://settings.cfg).
## Автозавантаження «Settings». Поки що лише мова; меню налаштувань з'явиться на етапі 8.

signal language_changed

const PATH := "user://settings.cfg"
## Мови гри в порядку перемикання. Нова мова = новий файл locale/<код>.po + код тут.
const LANGUAGES: Array[String] = ["uk", "en"]
const FALLBACK := "en"

var language := ""
var _cfg := ConfigFile.new()


func _ready() -> void:
	_cfg.load(PATH) # відсутній файл — не помилка, просто перший запуск
	language = _cfg.get_value("general", "language", "")
	if not LANGUAGES.has(language):
		language = _detect_language()
	_apply()


## Наступна мова зі списку (тимчасово на F2, доки немає меню налаштувань).
func cycle_language() -> void:
	set_language(LANGUAGES[(LANGUAGES.find(language) + 1) % LANGUAGES.size()])


func set_language(code: String) -> void:
	if not LANGUAGES.has(code) or code == language:
		return
	language = code
	_apply()
	_cfg.set_value("general", "language", language)
	_cfg.save(PATH)
	language_changed.emit()


func _apply() -> void:
	TranslationServer.set_locale(language)


## Перший запуск: мова системи, якщо вона є в грі, інакше англійська.
func _detect_language() -> String:
	var os_lang := OS.get_locale_language()
	return os_lang if LANGUAGES.has(os_lang) else FALLBACK
