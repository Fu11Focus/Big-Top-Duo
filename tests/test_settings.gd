extends SceneTree
## Налаштування гравця (scripts/settings.gd, автозавантаження Settings) на окремому вузлі з тимчасовим файлом —
## справжній user://settings.cfg тест не чіпає. Перевіряє: файл старого формату (лише мова) читається без втрат;
## нові ключі (повний екран, «менше руху») мають значення за замовчуванням, зберігаються одразу при зміні й
## читаються наступним запуском; «менше руху» доходить до рендера (UiMotion); запуск зі скриптом файл гравця не
## читає й не пише, а режим вікна в автоматичному запуску не міняється.
## Запуск: tools/test.sh

const SETTINGS_SCRIPT := "res://scripts/settings.gd"
const TEMP_PATH := "user://test_settings.tmp.cfg"

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var locale := TranslationServer.get_locale()
	_remove_temp()
	_test_autoload()
	_test_defaults()
	_test_old_format()
	_test_change_and_reload()
	_test_bad_values()
	_remove_temp()
	UiMotion.reduced = false
	TranslationServer.set_locale(locale)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Окремий вузол налаштувань над файлом path (у дерево не додаємо: _ready автозавантаження тут не потрібен).
func _settings(path: String) -> Node:
	var s: Node = (load(SETTINGS_SCRIPT) as GDScript).new()
	s.path = path
	s.apply_window = false
	s.load_settings()
	return s


func _write(lines: PackedStringArray) -> void:
	var f := FileAccess.open(TEMP_PATH, FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()


func _remove_temp() -> void:
	if FileAccess.file_exists(TEMP_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_PATH))


## Автозавантаження в тестах: файл гравця не читає й не пише, вікно не чіпає.
func _test_autoload() -> void:
	var auto := root.get_node_or_null("Settings")
	_check(auto != null, "автозавантаження Settings є")
	if auto == null:
		return
	_check(auto.is_script_run() and String(auto.path) == "", "запуск зі скриптом: файл гравця не читається й не пишеться")
	_check(not auto.apply_window, "автоматичний запуск: режим вікна не чіпаємо")
	_check(not auto.fullscreen and not auto.reduced_motion and not UiMotion.reduced,
			"у тестах налаштування за замовчуванням: вікно, рух увімкнено")
	_check(not auto.is_script_run(PackedStringArray(["--path", "."])) and auto.is_script_run(PackedStringArray(["-s", "x.gd"])),
			"звичайний запуск гри — не «зі скриптом»; -s — так само, як --script")
	var player_file := "user://settings.cfg"
	var existed := FileAccess.file_exists(player_file)
	var content := FileAccess.get_file_as_string(player_file) if existed else ""
	auto.set_reduced_motion(true)
	_check(UiMotion.reduced and FileAccess.file_exists(player_file) == existed
			and (not existed or FileAccess.get_file_as_string(player_file) == content),
			"зміна налаштування в тесті діє, але у файл гравця не йде")
	auto.set_reduced_motion(false)


func _test_defaults() -> void:
	var s := _settings(TEMP_PATH)
	_check(not s.fullscreen and not s.reduced_motion and s.LANGUAGES.has(s.language),
			"першого запуску (файла немає): вікно, рух увімкнено, мова з доступних")
	_check(not FileAccess.file_exists(TEMP_PATH), "саме читання файла не створює")
	s.free()


## Файл, який писала стара версія гри: лише мова.
func _test_old_format() -> void:
	for lang: String in ["uk", "en"]:
		_write(PackedStringArray(["[general]", "", "language=\"%s\"" % lang]))
		var s := _settings(TEMP_PATH)
		_check(s.language == lang and TranslationServer.get_locale() == lang, "старий файл: мова «%s» прочитана й застосована" % lang)
		_check(not s.fullscreen and not s.reduced_motion, "старий файл: нові налаштування — за замовчуванням")
		s.set_reduced_motion(true)
		s.free()
		var again := _settings(TEMP_PATH)
		_check(again.language == lang and again.reduced_motion and not again.fullscreen,
				"після зміни нового налаштування мова «%s» у файлі лишилась" % lang)
		again.set_reduced_motion(false)
		again.free()


func _test_change_and_reload() -> void:
	_remove_temp()
	var s := _settings(TEMP_PATH)
	var counts := {"changed": 0, "language": 0}
	s.changed.connect(func() -> void: counts.changed += 1)
	s.language_changed.connect(func() -> void: counts.language += 1)
	s.set_language("uk")
	s.set_language("en")
	_check(s.language == "en" and TranslationServer.get_locale() == "en", "мова міняється одразу")
	var before: int = counts.changed
	s.set_fullscreen(true)
	_check(s.fullscreen and counts.changed == before + 1, "повний екран: значення змінилось, сигнал changed")
	s.set_fullscreen(true)
	_check(counts.changed == before + 1, "те саме значення вдруге — без сигналу й запису")
	s.set_reduced_motion(true)
	_check(s.reduced_motion and UiMotion.reduced and counts.changed == before + 2, "«менше руху» одразу доходить до рендера (UiMotion)")
	_check(counts.language >= 1 and counts.language < counts.changed, "language_changed — лише на зміну мови")
	var cfg := ConfigFile.new()
	_check(cfg.load(TEMP_PATH) == OK and cfg.get_value("general", "language", "") == "en"
			and cfg.get_value("general", "fullscreen", false) == true and cfg.get_value("general", "reduced_motion", false) == true,
			"усе збережено у файл одразу, без окремого «зберегти»")
	s.free()
	UiMotion.reduced = false
	var again := _settings(TEMP_PATH)
	_check(again.language == "en" and again.fullscreen and again.reduced_motion and UiMotion.reduced,
			"наступний запуск читає всі три налаштування й застосовує «менше руху»")
	again.cycle_language()
	_check(again.language == "uk", "cycle_language — наступна мова зі списку")
	again.set_reduced_motion(false)
	again.set_fullscreen(false)
	_check(not UiMotion.reduced, "вимкнули «менше руху» — рух повернувся")
	again.free()
	# Без файла (path порожній): значення живуть лише в пам'яті
	var memory := _settings("")
	memory.set_fullscreen(true)
	_check(memory.fullscreen, "без файла налаштування міняються в пам'яті")
	memory.free()
	var third := _settings(TEMP_PATH)
	_check(not third.fullscreen and third.language == "uk", "і в чужий файл не потрапляють")
	third.free()


## Зіпсований чи чужий вміст: невідома мова й нелогічні значення не ламають старт.
func _test_bad_values() -> void:
	_write(PackedStringArray(["[general]", "", "language=\"xx\"", "fullscreen=1", "reduced_motion=\"yes\"", "volume=0.5"]))
	var s := _settings(TEMP_PATH)
	_check(s.LANGUAGES.has(s.language), "невідома мова у файлі — береться мова системи або англійська")
	_check(s.fullscreen and not s.reduced_motion, "число читається як прапорець, рядок — як «вимкнено»; старт не ламається")
	s.set_fullscreen(false)
	s.free()
	var cfg := ConfigFile.new()
	cfg.load(TEMP_PATH)
	_check(is_equal_approx(float(cfg.get_value("general", "volume", 0.0)), 0.5), "невідомі ключі у файлі при збереженні не губляться")
	_write(PackedStringArray(["this is not a config file {{{"]))
	var broken := _settings(TEMP_PATH)
	_check(not broken.fullscreen and not broken.reduced_motion and broken.LANGUAGES.has(broken.language),
			"нечитабельний файл — значення за замовчуванням")
	broken.free()


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
