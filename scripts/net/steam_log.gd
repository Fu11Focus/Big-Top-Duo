class_name SteamLog
extends RefCounted
## Діагностичний журнал онлайну через Steam (P8 крок 3): файл user://steam_online.log, який гравець може надіслати
## розробнику після живого тесту. Новий файл на кожен запуск; розмір обмежено. Рядки — «[секунди від старту] текст».
##
## Історія: попередні журнали лежать поруч як steam_online.1.log (найсвіжіший) … steam_online.8.log
## (HISTORY_DEPTH). В історію йде лише журнал, у якому щось відбувалось онлайн (рядок ACTIVITY_MARK): запуск, де
## гравець на екран «Грати онлайн» не заходив чи Steam не піднявся, наступний запуск просто перезаписує — так
## порожні запуски не витісняють справжні сесії.
##
## Автоматичні запуски (тести, tools/screenshot.sh, headless, DUO_AUTO_RUN=1 — див. is_auto_run) журнал гравця не
## чіпають: пишуть в окремий steam_online.auto.log без історії.
##
## Персональних даних у журналі бути не повинно: той, хто пише, скорочує SteamID і номери лобі
## (SteamService.short_id), ніків і адрес не пише взагалі, а тексти від Steamworks пропускає через
## SteamService.redact. Як страховку write() сам ще раз проганяє кожен рядок через redact.

const DEFAULT_PATH := "user://steam_online.log"
## Найбільший розмір журналу, байтів (2 МБ ≈ години гри): далі запис у файл припиняється.
const DEFAULT_LIMIT_BYTES := 2 * 1024 * 1024
## Скільки однотипних рядків, що можуть повторюватись без кінця (збій сесії, чужий запит), писати; далі мовчимо.
const LIMITED_LINES := 10
## Скільки попередніх журналів тримати поруч (*.1.log … *.8.log): стільки останніх онлайн-сесій гравець ще може
## надіслати розробнику, навіть якщо після них кілька разів запускав гру.
const HISTORY_DEPTH := 8
## Рядок-позначка «у цьому запуску щось відбувалось онлайн»: журнал із ним іде в історію, без нього — перезаписується.
const ACTIVITY_MARK := "== online activity: this log is kept in history =="
## Ознаки онлайн-подій у журналах, записаних до появи ACTIVITY_MARK (щоб перший запуск нової версії їх не загубив).
const LEGACY_ACTIVITY: Array[String] = ["steam callback ", "lobby: ", "online screen: ", "steam online start"]
## Змінна оточення: непорожня й не "0" — запуск автоматичний (агент запускає гру руками, не через --script).
const AUTO_RUN_ENV := "DUO_AUTO_RUN"

var path := DEFAULT_PATH
var limit_bytes := DEFAULT_LIMIT_BYTES
## Дублювати рядки в консоль.
var echo := false
## Callable без аргументів → поточний час, мкс (тест підставляє свій).
var clock: Callable = Time.get_ticks_usec

var _file: FileAccess
var _bytes := 0
var _started := 0
var _limited := {}
var _marked := false


## Чи запуск автоматичний, а не гравцем: Godot запущено зі скриптом (--script: tools/test.sh, tools/screenshot.sh),
## без вікна (headless) або зі змінною оточення DUO_AUTO_RUN. Такий запуск журнал гравця не чіпає.
static func is_auto_run(args: PackedStringArray = OS.get_cmdline_args(),
		display_name: String = DisplayServer.get_name(),
		env_value: String = OS.get_environment(AUTO_RUN_ENV)) -> bool:
	return args.has("--script") or args.has("-s") or display_name == "headless" \
			or (env_value != "" and env_value != "0")


## Куди писати журнал цього запуску: файл гравця або, для автоматичного запуску, сусідній *.auto.log.
static func run_path(player_path: String, auto: bool = is_auto_run()) -> String:
	return auto_path(player_path) if auto else player_path


static func auto_path(player_path: String) -> String:
	return player_path.get_basename() + ".auto.log"


## Файл історії: index 1 — найсвіжіший попередній журнал.
static func history_path(log_path: String, index: int) -> String:
	return "%s.%d.log" % [log_path.get_basename(), index]


## Чи є в журналі онлайн-події (чи варто його берегти).
static func has_activity(log_path: String) -> bool:
	var text := FileAccess.get_file_as_string(log_path)
	if text.contains(ACTIVITY_MARK):
		return true
	for sign in LEGACY_ACTIVITY:
		if text.contains(sign):
			return true
	return false


## Зсуває журнал в історію: log_path → *.1.log → … → *.depth.log (найстаріший зникає). only_active — лише якщо в
## ньому є онлайн-події; інакше файл лишається на місці, і той, хто відкриє журнал, його перезапише.
## Старий *.prev.log (історія на один файл) підхоплюється як найсвіжіший запис історії.
static func rotate(log_path: String, depth: int = HISTORY_DEPTH, only_active: bool = false) -> void:
	if depth < 1 or not FileAccess.file_exists(log_path) or (only_active and not has_activity(log_path)):
		return
	var legacy := log_path.get_basename() + ".prev.log"
	if FileAccess.file_exists(legacy) and not FileAccess.file_exists(history_path(log_path, 1)) \
			and (not only_active or has_activity(legacy)):
		DirAccess.rename_absolute(legacy, history_path(log_path, 1))
	if FileAccess.file_exists(history_path(log_path, depth)):
		DirAccess.remove_absolute(history_path(log_path, depth))
	for index in range(depth - 1, 0, -1):
		if FileAccess.file_exists(history_path(log_path, index)):
			DirAccess.rename_absolute(history_path(log_path, index), history_path(log_path, index + 1))
	DirAccess.rename_absolute(log_path, history_path(log_path, 1))


## Відкриває журнал. Без шляху — журнал гравця (чи *.auto.log для автоматичного запуску, без історії). Попередній
## журнал з онлайн-подіями йде в історію (rotate). false — файл не відкрився: рядки підуть лише в консоль (echo).
func open(log_path: String = "", history_depth: int = HISTORY_DEPTH) -> bool:
	close()
	path = log_path if log_path != "" else run_path(DEFAULT_PATH)
	if log_path != "" or path == DEFAULT_PATH:
		rotate(path, history_depth, true)
	_file = FileAccess.open(path, FileAccess.WRITE)
	_bytes = 0
	_limited.clear()
	_marked = false
	_started = clock.call()
	return _file != null


func is_open() -> bool:
	return _file != null


## activity = false — службовий рядок запуску (версії, «Steam недоступний», кінець): сам по собі журнал в історію
## не веде. Перший рядок з activity ставить перед собою ACTIVITY_MARK.
func write(text: String, activity: bool = true) -> void:
	if activity and not _marked:
		_marked = true
		write(ACTIVITY_MARK, false)
	var line := "[%8.3f] %s" % [(int(clock.call()) - _started) / 1.0e6, SteamService.redact(text)]
	if echo:
		print("[steam] ", line)
	if _file == null:
		return
	_file.store_line(line)
	_bytes += line.to_utf8_buffer().size() + 1
	if _bytes >= limit_bytes:
		_file.store_line("LOG SIZE LIMIT REACHED (%d bytes): file logging stopped" % limit_bytes)
		_file.close()
		_file = null
	else:
		_file.flush()


## Рядок, який може повторюватись без кінця: пишемо перші LIMITED_LINES кожного виду (kind).
func write_limited(kind: String, text: String) -> void:
	var count: int = _limited.get(kind, 0) + 1
	_limited[kind] = count
	if count < LIMITED_LINES:
		write(text)
	elif count == LIMITED_LINES:
		write(text + "  (further '%s' lines suppressed)" % kind)


func close() -> void:
	if _file != null:
		_file.close()
		_file = null
