class_name RoomPool
extends RefCounted
## Пул згенерованих кімнат (ADR-0011, docs/design/generator-p5.md, ітерація 5). Генератор P5 працює офлайн
## (tools/build_pool.gd) і складає прийняті кімнати сюди; гра лише читає готові карти, нічого не генерує.
##
## Формат — JSON (res://data/room_pool.json): читається очима й порівнюється в git, не залежить від класів Godot
## (на відміну від .tres), і інструмент може безпечно переписувати його після кожної кімнати.
## {
##   "format": 1,                     — версія самого формату файлу (FORMAT)
##   "gen_version": 1,                — RoomGenerator.GEN_VERSION, з яким зібрано пул
##   "atoms_version": 2,              — GenAtoms.VERSION
##   "target": {...},                 — ціль генератора (min_score, max_score, hard, attempts)
##   "rooms": [ {seed, gen_version, atoms_version, rows, latch, score, length, atoms}, ... ]  — за зростанням seed
##   "rejected": [seed, ...]          — seed без кімнати (щоб інкрементальне збирання не рахувало їх удруге)
## }
## Текстів для гравця тут немає: назву кімнати гра будує з ключа room.generated.title і seed.
##
## Детермінізм для онлайну: кімнату визначає індекс у пулі (чи її seed), карта береться з файлу, а не генерується, тож
## на обох ПК з тим самим файлом вона однакова. Кімнати впорядковано за seed, тож індекс не залежить від того, в якому
## порядку й скількома запусками пул збирали.

const PATH := "res://data/room_pool.json"
## Пул генератора «граф спершу» (GraphGenerator, generator-p5.md «Спринт: граф спершу»): той самий формат, у грі — після
## кімнат основного пулу. Seed його кімнат показуємо з префіксом (seed_prefix у файлі), щоб не сплутати з основним пулом.
const GRAPH_PATH := "res://data/room_pool_graph.json"
## Складні кімнати генератора «граф спершу» (GraphGenerator, складність «hard»): той самий формат, у грі — після пулу G,
## seed з префіксом «H».
const GRAPH_HARD_PATH := "res://data/room_pool_graph_hard.json"
const FORMAT := 1

var gen_version := -1
var atoms_version := -1
var target := {}
## Префікс seed для показу гравцю (напр. «G» — пул «граф спершу»); порожній — основний пул.
var seed_prefix := ""
## Кімнати пулу, лише ті, що пройшли перевірку LevelData.parse (за зростанням seed).
var rooms: Array[Dictionary] = []
## Seed, для яких генератор кімнати не знайшов.
var rejected: Array[int] = []
## Що не так із файлом чи окремими записами (такі записи пропущено). Відсутній файл — не помилка, просто порожній пул.
var errors: PackedStringArray = []


## Читає пул із файлу. Немає файлу — порожній пул без помилок; зламаний файл — порожній пул з errors.
static func load_file(path := PATH) -> RoomPool:
	if not FileAccess.file_exists(path):
		return RoomPool.new()
	return from_text(FileAccess.get_file_as_string(path))


static func from_text(text: String) -> RoomPool:
	var pool := RoomPool.new()
	var json := JSON.new()
	var data: Variant = json.data if json.parse(text) == OK else null
	if not data is Dictionary:
		pool.errors.append("pool: not a JSON object")
		return pool
	var d: Dictionary = data
	if int(d.get("format", -1)) != FORMAT:
		pool.errors.append("pool: format %s, expected %d" % [str(d.get("format")), FORMAT])
		return pool
	pool.gen_version = int(d.get("gen_version", -1))
	pool.atoms_version = int(d.get("atoms_version", -1))
	if d.get("target") is Dictionary:
		pool.target = d.target
	pool.seed_prefix = String(d.get("seed_prefix", ""))
	if d.get("rejected") is Array:
		for s: Variant in d.rejected:
			pool.rejected.append(int(s))
	if d.get("rooms") is Array:
		for e: Variant in d.rooms:
			var why := _entry_problem(e)
			if why != "":
				pool.errors.append(why)
				continue
			pool.rooms.append(_normalize(e, pool.seed_prefix))
	pool._sort()
	return pool


## Чому запис пулу не годиться ("" — годиться): є seed, рядки карти й карта розбирається без помилок.
static func _entry_problem(e: Variant) -> String:
	if not e is Dictionary:
		return "pool: room entry is not an object"
	var d: Dictionary = e
	if not d.has("seed") or not d.get("rows") is Array or (d.rows as Array).is_empty():
		return "pool: room entry without seed or rows"
	# Рамку карти перевіряємо до LevelData.parse: рядки різної довжини він не переживе
	var rows := PackedStringArray(d.rows)
	var joined := "".join(rows)
	for r in rows:
		if r.length() != rows[0].length() or r.is_empty():
			return "pool: seed %d: rows of different length" % int(d.seed)
	if not joined.contains("1") or not joined.contains("2") or not joined.contains("E"):
		return "pool: seed %d: no spawns or exit" % int(d.seed)
	var lvl := LevelData.parse(rows, d.get("latch", []) if d.get("latch") is Array else [])
	if not lvl.errors.is_empty():
		return "pool: seed %d: %s" % [int(d.seed), "; ".join(lvl.errors)]
	return ""


## Запис із типами, як у грі: seed і версії — int, rows — PackedStringArray, latch — масив int.
static func _normalize(e: Dictionary, prefix := "") -> Dictionary:
	var latch: Array = []
	var src: Variant = e.get("latch", [])
	if src is Array:
		for v: Variant in src:
			latch.append(int(v))
	return {"seed": int(e.seed), "gen_version": int(e.get("gen_version", -1)),
			"atoms_version": int(e.get("atoms_version", -1)), "rows": PackedStringArray(e.rows), "latch": latch,
			"score": float(e.get("score", 0.0)), "length": int(e.get("length", -1)), "atoms": e.get("atoms", []),
			"prefix": prefix}


func size() -> int:
	return rooms.size()


func seed_of(index: int) -> int:
	return int(rooms[index].seed)


## Seed кімнати для показу гравцю: з префіксом її пулу (напр. «G7» для пулу «граф спершу»).
func seed_label(index: int) -> String:
	return String(rooms[index].get("prefix", "")) + str(int(rooms[index].seed))


## Дописує кімнати іншого пулу в кінець (без пересортування: у грі спершу основний пул, потім цей). Помилки — теж.
## Лише для гри (main.gd); інструмент збирання пише кожен пул окремо.
func append_pool(other: RoomPool) -> void:
	rooms.append_array(other.rooms)
	errors.append_array(other.errors)


## Індекс кімнати з таким seed або -1.
func index_of_seed(seed: int) -> int:
	for i in rooms.size():
		if int(rooms[i].seed) == seed:
			return i
	return -1


## Чи seed уже оброблено (є кімната чи генератор її не знайшов).
func has_seed(seed: int) -> bool:
	return index_of_seed(seed) >= 0 or rejected.has(seed)


func load_room(index: int) -> LevelData:
	return LevelData.parse(rooms[index].rows, rooms[index].latch)


# === Запис (лише tools/build_pool.gd) ================================================

## Додає результат RoomGenerator.generate: прийняту кімнату — в rooms, невдалий seed — в rejected.
func add_result(r: Dictionary) -> void:
	var seed := int(r.seed)
	if has_seed(seed):
		return
	if not bool(r.ok):
		rejected.append(seed)
		rejected.sort()
		return
	var atoms: Array = []
	for a: Dictionary in r.atoms:
		atoms.append({"kind": a.kind, "params": a.params, "letter": a.get("letter", -1), "star": a.get("star", false),
				"depot_before": a.get("depot_before", false)})
	rooms.append({"seed": seed, "gen_version": int(r.version), "atoms_version": int(r.atoms_version),
			"rows": PackedStringArray(r.rows), "latch": (r.latch as Array).duplicate(), "score": float(r.score),
			"length": int(r.length), "atoms": atoms})
	_sort()


func to_text() -> String:
	var out_rooms: Array = []
	for e in rooms:
		out_rooms.append({"seed": e.seed, "gen_version": e.gen_version, "atoms_version": e.atoms_version,
				"score": e.score, "length": e.length, "atoms": e.atoms, "latch": e.latch, "rows": Array(e.rows)})
	var d := {"format": FORMAT, "gen_version": gen_version, "atoms_version": atoms_version, "target": target,
			"rooms": out_rooms, "rejected": rejected}
	if seed_prefix != "":
		d.seed_prefix = seed_prefix
	return JSON.stringify(d, "\t", false)


## Записує пул атомарно: спершу в тимчасовий файл, потім перейменовує, тож перерваний запис не псує готовий пул.
func save(path := PATH) -> Error:
	var abs_path := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var tmp := abs_path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(to_text() + "\n")
	f.close()
	return DirAccess.rename_absolute(tmp, abs_path)


func _sort() -> void:
	rooms.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.seed) < int(b.seed))
