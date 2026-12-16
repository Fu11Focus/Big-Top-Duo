extends SceneTree
## Файли журналу Steam (SteamLog): історія на кілька файлів, порожні запуски її не витісняють, автоматичний запуск
## (цей тест — теж такий) журнал гравця не чіпає. Усе пишеться в окрему теку user://test_steam_log/.
## Запуск: tools/test.sh

const DIR := "user://test_steam_log"
const LOG := DIR + "/steam_online.log"
const PROBE_LOG := DIR + "/steam_probe.log"

var failures := 0


func _init() -> void:
	_clean()
	DirAccess.make_dir_recursive_absolute(DIR)
	_test_auto_run()
	_test_player_log_untouched()
	_test_rotation()
	_test_idle_runs()
	_test_legacy()
	_test_hub_activity()
	_clean()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _test_auto_run() -> void:
	var player := PackedStringArray(["--game"])
	_check(not SteamLog.is_auto_run(PackedStringArray(), "macOS", ""), "звичайний запуск гравцем — не автоматичний")
	_check(not SteamLog.is_auto_run(player, "Windows", "0"), "DUO_AUTO_RUN=0 — не автоматичний")
	_check(SteamLog.is_auto_run(PackedStringArray(["--script", "res://tools/screenshot.gd"]), "macOS", ""),
			"запуск зі скриптом (знімання кадру, тести) — автоматичний")
	_check(SteamLog.is_auto_run(PackedStringArray(["-s", "x.gd"]), "macOS", ""), "короткий прапорець -s теж")
	_check(SteamLog.is_auto_run(PackedStringArray(), "headless", ""), "без вікна — автоматичний")
	_check(SteamLog.is_auto_run(player, "macOS", "1"), "DUO_AUTO_RUN=1 — автоматичний")
	_check(SteamLog.is_auto_run(), "сам цей тест розпізнано як автоматичний запуск")
	_check(SteamLog.run_path(SteamLog.DEFAULT_PATH, false) == "user://steam_online.log", "гравець пише в steam_online.log")
	_check(SteamLog.run_path(SteamLog.DEFAULT_PATH, true) == "user://steam_online.auto.log",
			"автоматичний запуск пише в steam_online.auto.log")
	_check(SteamLog.history_path(SteamLog.DEFAULT_PATH, 3) == "user://steam_online.3.log", "ім'я файла історії")


## Журнал за замовчуванням і журнал шляху гравця (SteamHub), відкриті з тесту, справжніх файлів гравця не чіпають.
func _test_player_log_untouched() -> void:
	var before := _player_files()
	var log := SteamLog.new()
	log.open()
	log.write("auto run line")
	log.close()
	_check(log.path == "user://steam_online.auto.log", "журнал за замовчуванням з тесту — *.auto.log")
	var hub := SteamHub.new(null, true)
	_check(hub.diag.path == "user://steam_online.auto.log", "SteamHub із файлом журналу з тесту — теж *.auto.log")
	hub.diag.echo = false
	hub.shutdown()
	_check(_player_files() == before, "файли журналу гравця (поточний та історія) не змінились")
	_check(not FileAccess.file_exists("user://steam_online.auto.1.log"), "автоматичний журнал історії не веде")


## Розмір і час зміни журналу гравця та його історії.
func _player_files() -> Dictionary:
	var files := {}
	var names: Array[String] = [SteamLog.DEFAULT_PATH, "user://steam_online.prev.log"]
	for index in range(1, SteamLog.HISTORY_DEPTH + 1):
		names.append(SteamLog.history_path(SteamLog.DEFAULT_PATH, index))
	for name in names:
		if FileAccess.file_exists(name):
			files[name] = [FileAccess.get_modified_time(name), FileAccess.get_file_as_bytes(name).size()]
	return files


func _test_rotation() -> void:
	_clean_files()
	var depth := SteamLog.HISTORY_DEPTH
	_check(depth >= 5, "в історії щонайменше п'ять попередніх сесій")
	for run in depth + 3:
		_session(LOG, "session %d" % run)
	_check(_read(LOG).contains("session %d" % (depth + 2)), "поточний журнал — останній запуск")
	var ordered := true
	for index in range(1, depth + 1):
		ordered = ordered and _read(SteamLog.history_path(LOG, index)).contains("session %d\n" % (depth + 2 - index))
	_check(ordered, "історія: *.1.log найсвіжіший, далі старші, усього %d" % depth)
	_check(not FileAccess.file_exists(SteamLog.history_path(LOG, depth + 1)), "глибше за HISTORY_DEPTH файлів немає")
	# Інструмент без позначки подій (проба): зсуває завжди
	_clean_files()
	for run in 3:
		SteamLog.rotate(PROBE_LOG)
		_store(PROBE_LOG, "probe %d" % run)
	_check(_read(PROBE_LOG) == "probe 2" and _read(SteamLog.history_path(PROBE_LOG, 1)) == "probe 1"
			and _read(SteamLog.history_path(PROBE_LOG, 2)) == "probe 0", "rotate без only_active зсуває будь-який журнал")


## Запуски без онлайн-подій (Steam недоступний, гравець не заходив на екран онлайну) історію не витісняють.
func _test_idle_runs() -> void:
	_clean_files()
	_session(LOG, "real session")
	for run in SteamLog.HISTORY_DEPTH + 2:
		var idle := SteamLog.new()
		idle.open(LOG)
		idle.write("steam unavailable: no_plugin %d" % run, false)
		idle.close()
	_check(_read(SteamLog.history_path(LOG, 1)).contains("real session")
			and not FileAccess.file_exists(SteamLog.history_path(LOG, 2)),
			"після десятка порожніх запусків справжня сесія досі в *.1.log, порожні в історію не пішли")
	_check(_read(LOG).contains("no_plugin %d" % (SteamLog.HISTORY_DEPTH + 1)) and not _read(LOG).contains(SteamLog.ACTIVITY_MARK),
			"поточний журнал — останній порожній запуск, без позначки подій")
	var real := _read(SteamLog.history_path(LOG, 1))
	_check(real.count(SteamLog.ACTIVITY_MARK) == 1 and real.find(SteamLog.ACTIVITY_MARK) < real.find("real session"),
			"позначка подій стоїть у журналі раз, перед першою подією")


## Файли попередньої версії: *.prev.log і журнал без позначки, але з подіями лобі.
func _test_legacy() -> void:
	_clean_files()
	_store(LOG, "[   6.635] online screen: FRIENDS\n[   6.635] lobby: CREATING\n")
	_store(DIR + "/steam_online.prev.log", "[   1.000] steam callback lobby_created: result 1\n")
	_session(LOG, "new session")
	_check(_read(SteamLog.history_path(LOG, 1)).contains("lobby: CREATING"), "старий журнал із подіями лобі пішов в історію")
	_check(_read(SteamLog.history_path(LOG, 2)).contains("lobby_created")
			and not FileAccess.file_exists(DIR + "/steam_online.prev.log"), "старий *.prev.log став другим в історії")
	_clean_files()
	_store(LOG, "[   0.000] steam unavailable: no_plugin (status -1)\n")
	_store(DIR + "/steam_online.prev.log", "[   0.000] steam unavailable: no_plugin (status -1)\n")
	_session(LOG, "new session")
	_check(not FileAccess.file_exists(SteamLog.history_path(LOG, 1)), "старі порожні журнали в історію не йдуть")


## Шлях гравця: службові рядки запуску журнал в історію не ведуть, вхід у лобі — веде.
func _test_hub_activity() -> void:
	_clean_files()
	var idle := SteamHub.new(null, false)
	idle.diag = SteamLog.new()
	idle.diag.open(LOG)
	idle.start(0)
	idle.shutdown()
	_check(_read(LOG).contains("steam player path start") and _read(LOG).contains("steam unavailable")
			and _read(LOG).contains("steam player path end") and not SteamLog.has_activity(LOG),
			"запуск без Steam: службові рядки є, позначки подій немає")
	var busy := SteamHub.new(null, false)
	busy.diag = SteamLog.new()
	busy.diag.open(LOG)
	busy.start(0)
	busy.log_line("online screen: FRIENDS")
	busy.shutdown()
	_check(not FileAccess.file_exists(SteamLog.history_path(LOG, 1)) and SteamLog.has_activity(LOG),
			"порожній запуск перезаписано; рядок екрана онлайну ставить позначку подій")


## Один запуск з онлайн-подією.
func _session(path: String, text: String) -> void:
	var log := SteamLog.new()
	log.open(path)
	log.write("steam player path start", false)
	log.write(text)
	log.close()


func _store(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""


func _clean_files() -> void:
	if not DirAccess.dir_exists_absolute(DIR):
		return
	for file in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + "/" + file)


func _clean() -> void:
	_clean_files()
	if DirAccess.dir_exists_absolute(DIR):
		DirAccess.remove_absolute(DIR)


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
