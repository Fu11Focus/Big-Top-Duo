class_name DesyncDumpFile
extends RefCounted
## Запис дампу розсинхрону на диск (P7 крок 9): тонка обгортка над DesyncDump — час системи, папка user://desync/,
## ліміт кількості файлів, коміт гри. Усе, що торкається часу й файлової системи, — тут, а не в Sim чи логіці сесії.
## Викликає main.gd; порівнює два файли tools/desync_diff.gd.

## Папка дампів.
const DIR := "user://desync"
## Скільки останніх дампів тримаємо на диску (старіші видаляються): 10 розсинхронів по файлу з кожного ПК, якщо
## обидва запущені на одній машині; файл — кількадесят кілобайтів.
const MAX_DUMPS := 20
const PREFIX := "desync_"
const SUFFIX := ".json"


## Час системи для дампу й імені файлу ("2026-12-11T14:03:22").
static func timestamp() -> String:
	return Time.get_datetime_string_from_system()


## Пише дамп у папку dir (ім'я — DesyncDump.file_name) і прибирає найстаріші понад keep. Повертає шлях файлу або "",
## якщо записати не вдалося.
static func write(dump: Dictionary, dir: String = DIR, keep: int = MAX_DUMPS) -> String:
	if dump.is_empty():
		return ""
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		push_warning("DesyncDumpFile: cannot create %s" % dir)
		return ""
	var path := dir.path_join(DesyncDump.file_name(dump))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("DesyncDumpFile: cannot write %s (error %d)" % [path, FileAccess.get_open_error()])
		return ""
	f.store_string(DesyncDump.to_text(dump))
	f.close()
	prune(dir, keep, path.get_file())
	return path


## Дамп із файлу; {} — файлу немає або він не розібрався.
static func read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	return DesyncDump.parse(FileAccess.get_file_as_string(path))


## Файли дампів у папці dir за зростанням імені (ім'я починається з часу, тож найстаріші — перші).
static func list(dir: String = DIR) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for name in d.get_files():
		if name.begins_with(PREFIX) and name.ends_with(SUFFIX):
			out.append(name)
	out.sort()
	return out


## Лишає в папці dir не більше keep дампів: найновіші за іменем (часом). Файл protect (ім'я) не видаляється ніколи:
## щойно записаний дамп має вціліти, навіть якщо годинник перевели назад і за іменем він «найстаріший».
static func prune(dir: String = DIR, keep: int = MAX_DUMPS, protect: String = "") -> void:
	var names := list(dir)
	var extra := names.size() - maxi(keep, 0)
	for name in names:
		if extra <= 0:
			break
		if name == protect:
			continue
		DirAccess.remove_absolute(dir.path_join(name))
		extra -= 1


## Коміт гри з .git проєкту root (запуск із джерел); "" — недоступний (експортована збірка, незнайома структура).
## Розуміє звичайний репозиторій, worktree (.git — файл "gitdir: …", гілки — у спільній теці з commondir) і
## запаковані посилання (packed-refs).
static func git_commit(root: String = "res://") -> String:
	var git_dir := ProjectSettings.globalize_path(root).path_join(".git")
	if FileAccess.file_exists(git_dir):
		var pointer := _first_line(git_dir)
		if not pointer.begins_with("gitdir: "):
			return ""
		git_dir = _resolve(git_dir.get_base_dir(), pointer.substr(8).strip_edges())
	var head := _first_line(git_dir.path_join("HEAD"))
	if not head.begins_with("ref: "):
		return head if _is_sha(head) else ""
	var ref := head.substr(5).strip_edges()
	var common := git_dir
	var common_rel := _first_line(git_dir.path_join("commondir"))
	if common_rel != "":
		common = _resolve(git_dir, common_rel)
	for d: String in [git_dir, common]:
		var sha := _first_line(d.path_join(ref))
		if _is_sha(sha):
			return sha
	var packed := common.path_join("packed-refs")
	if FileAccess.file_exists(packed):
		for line in FileAccess.get_file_as_string(packed).split("\n"):
			if line.ends_with(" " + ref) and _is_sha(line.get_slice(" ", 0)):
				return line.get_slice(" ", 0)
	return ""


static func _resolve(base: String, path: String) -> String:
	return path if path.is_absolute_path() else base.path_join(path).simplify_path()


static func _is_sha(text: String) -> bool:
	return text.length() >= 7 and text.is_valid_hex_number()


static func _first_line(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path).get_slice("\n", 0).strip_edges()
