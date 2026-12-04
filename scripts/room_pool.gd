class_name RoomPool
extends RefCounted
## Пул згенерованих кімнат (ADR-0011, ADR-0012, docs/design/generator-p5.md). Генератор «граф спершу» працює офлайн
## (tools/build_graph_pool.gd) і складає прийняті кімнати у файли пулів; гра лише читає готові карти, нічого не генерує.
##
## Формат — JSON (res://data/room_pool_graph*.json): читається очима й порівнюється в git, не залежить від класів Godot
## (на відміну від .tres).
## {
##   "format": 1,                     — версія самого формату файлу (FORMAT)
##   "gen_version": 1,                — GraphGenerator.VERSION, з яким зібрано пул
##   "atoms_version": -1,             — лишилось від старого атомного генератора, у графових пулах -1
##   "seed_prefix": "G",              — префікс seed для показу гравцю
##   "target": {...},                 — ціль генератора (складність тощо)
##   "rooms": [ {seed, gen_version, atoms_version, rows, latch, score, length, ...}, ... ]  — за зростанням seed
##   "rejected": [seed, ...]          — seed без кімнати
## }
## Текстів для гравця тут немає: назву кімнати гра будує з ключа room.generated.title і seed.
##
## Детермінізм для онлайну: кімнату визначає індекс у пулі (чи її seed), карта береться з файлу, а не генерується, тож
## на обох ПК з тим самим файлом вона однакова. Кімнати впорядковано за seed, тож індекс не залежить від того, в якому
## порядку й скількома запусками пул збирали.

## Пул генератора «граф спершу» (GraphGenerator, generator-p5.md «Спринт: граф спершу»), середня складність — у грі
## після навчальних кімнат (RoomSequence). Seed його кімнат показуємо з префіксом (seed_prefix у файлі).
const GRAPH_PATH := "res://data/room_pool_graph.json"
## Складні кімнати генератора «граф спершу» (GraphGenerator, складність «hard»): той самий формат, seed з префіксом «H»;
## заморожено (ADR-0013), у грі лише для розробника (main.gd, INCLUDE_FROZEN_POOLS).
const GRAPH_HARD_PATH := "res://data/room_pool_graph_hard.json"
const FORMAT := 1

var gen_version := -1
var atoms_version := -1
var target := {}
## Префікс seed для показу гравцю (напр. «G» — пул «граф спершу»); порожній — без префікса.
var seed_prefix := ""
## Кімнати пулу, лише ті, що пройшли перевірку LevelData.parse (за зростанням seed).
var rooms: Array[Dictionary] = []
## Seed, для яких генератор кімнати не знайшов.
var rejected: Array[int] = []
## Що не так із файлом чи окремими записами (такі записи пропущено). Відсутній файл — не помилка, просто порожній пул.
var errors: PackedStringArray = []


## Читає пул із файлу. Немає файлу — порожній пул без помилок; зламаний файл — порожній пул з errors.
static func load_file(path: String) -> RoomPool:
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


## Дописує кімнати іншого пулу в кінець (без пересортування: порядок пулів задає гра). Помилки — теж.
## Лише для гри (RoomSequence); інструмент збирання пише кожен пул окремо.
func append_pool(other: RoomPool) -> void:
	rooms.append_array(other.rooms)
	errors.append_array(other.errors)


func load_room(index: int) -> LevelData:
	return LevelData.parse(rooms[index].rows, rooms[index].latch)


func _sort() -> void:
	rooms.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.seed) < int(b.seed))
