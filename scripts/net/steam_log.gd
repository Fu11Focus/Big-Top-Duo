class_name SteamLog
extends RefCounted
## Діагностичний журнал онлайну через Steam (P8 крок 3): файл user://steam_online.log, який гравець може надіслати
## розробнику після живого тесту. Новий файл на кожен запуск, попередній лишається поруч як *.prev.log; розмір
## обмежено. Рядки — «[секунди від старту] текст».
##
## Персональних даних у журналі бути не повинно: той, хто пише, скорочує SteamID і номери лобі
## (SteamService.short_id), ніків і адрес не пише взагалі, а тексти від Steamworks пропускає через
## SteamService.redact. Як страховку write() сам ще раз проганяє кожен рядок через redact.

const DEFAULT_PATH := "user://steam_online.log"
## Найбільший розмір журналу, байтів (2 МБ ≈ години гри): далі запис у файл припиняється.
const DEFAULT_LIMIT_BYTES := 2 * 1024 * 1024
## Скільки однотипних рядків, що можуть повторюватись без кінця (збій сесії, чужий запит), писати; далі мовчимо.
const LIMITED_LINES := 10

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


## Відкриває журнал (попередній стає *.prev.log). false — файл не відкрився: рядки підуть лише в консоль (echo).
func open(log_path: String = DEFAULT_PATH) -> bool:
	close()
	path = log_path
	if FileAccess.file_exists(path):
		var previous := path.get_basename() + ".prev.log"
		if FileAccess.file_exists(previous):
			DirAccess.remove_absolute(previous)
		DirAccess.rename_absolute(path, previous)
	_file = FileAccess.open(path, FileAccess.WRITE)
	_bytes = 0
	_limited.clear()
	_started = clock.call()
	return _file != null


func is_open() -> bool:
	return _file != null


func write(text: String) -> void:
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
