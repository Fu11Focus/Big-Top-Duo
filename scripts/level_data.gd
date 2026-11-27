class_name LevelData
extends RefCounted
## Сітка тайлів рівня. TEST_LEVEL — ручна арена для тюнінгу руху (етап 2):
## сходинка 2 тайли (обидва), уступ 3 (легкий), стіна 4 (піраміда), тунель 1 тайл (легкий), прірви 2 і 3,
## паперова стіна-афіша праворуч (розбиває легкий, запущений ударом пузом).
## Символи: # — тверде, P — афіша, 1/2 — спавни, K — зона кидка напарника,
## S — підкидна дошка (ряд непарної довжини, базово SSSSS: посередині тверда опора, по боках краї;
## під дошкою має бути підлога), * — зірка (ціль номера), E — вихід, W — гиря важкого лежить тут на старті
## (без W гиря в руках важкого).
## Об'єкти світу (P3): a–d — плита-кнопка (клітинка повітря над підлогою; натискає вага героя, гирі
## чи ящика), A–D — двері (стовпчик тайлів, зачинені на старті; відчиняються, коли натиснуті ВСІ плити
## тієї ж літери), O — ящик. Плити «на один раз» (фіксуються натиснутими назавжди) задає опис кімнати:
## список літер latch у parse(), напр. ["b"] — усі плити b такі.
## На етапі 4 рівні будуватиме генератор.

const TILE := 16

const EMPTY := 0
const SOLID := 1
## Паперова стіна-афіша: тверда, але розривається, коли в неї влітає запущений герой.
const POSTER := 2
## Зачинені двері: тверді, як стіна. Відчинені — порожня клітинка (стан дверей міняє лише Sim).
const DOOR := 3
## Літери плит і дверей: індекс літери — «колір» зв'язку (плита a відчиняє двері A).
const PLATE_CHARS := "abcd"
const DOOR_CHARS := "ABCD"

## Зони вмінь (design/abilities.md). Клітинки зон — повітря, герой «у зоні», коли стоїть у ній ногами.
const ZONE_NONE := 0
const ZONE_THROW := 2      # кидок напарника: важкий кидає легкого з голови по високій дузі (X)
const ZONE_CHARS := {"K": ZONE_THROW}

const TEST_LEVEL: PackedStringArray = [
	"############################################################",
	"#..........................................................#",
	"#..........................................................#",
	"#..........................................................#",
	"#..........................................................#",
	"#..........................................................#",
	"#...................####...................................#",
	"#..........................................................#",
	"#.....####..........................#####..................#",
	"#..........................................................#",
	"#.........................####......................#####..#",
	"#...............####......####.........................P...#",
	"#.........####..####......######..########.............P...#",
	"#..1.2....####..####......######.......................P...#",
	"######################..#####################...############",
	"######################..#####################...############",
	"######################..#####################...############",
]

var width := 0
var height := 0
var tiles := PackedByteArray()
var spawns: Array[Vector2] = []
var zones := PackedByteArray()   # тип зони для кожної клітинки
## Зони як цілі ділянки (для малювання й підказок): [{ "kind", "rect": Rect2i у тайлах }].
## Сусідні клітинки одного типу в рядку й під ним зливаються в одну ділянку.
var zone_areas: Array[Dictionary] = []
var stars: Array[Vector2i] = []  # клітинки зірок у порядку читання рядків
var exit_cells: Array[Vector2i] = []
## Підкидні дошки: [{ "row", "x0" (перша клітинка), "len", "pivot" (клітинка опори) }] у тайлах.
## Нахил дошки — стан симуляції (Sim.seesaw_down), тут лише розташування.
var seesaws: Array[Dictionary] = []
## Клітинка, де на старті лежить гиря важкого (W), або (-1, -1): тоді гиря в руках важкого.
var kettlebell_cell := Vector2i(-1, -1)
## Плити-кнопки: [{ "cell": Vector2i, "letter": 0..3, "latch": bool }] у порядку читання рядків.
## Натиснутість — стан симуляції (Sim.plate_down, Sim.plate_latched).
var plates: Array[Dictionary] = []
## Двері: суцільні вертикальні групи тайлів однієї літери: [{ "letter", "x", "y0", "h" }] у тайлах,
## по колонках зліва направо. Відчиненість — стан симуляції (Sim.door_open і тайли DOOR/EMPTY).
var doors: Array[Dictionary] = []
## Клітинки, де на старті стоять ящики (O), у порядку читання рядків.
var crate_cells: Array[Vector2i] = []


static func parse(rows: PackedStringArray, latch: Array = []) -> LevelData:
	var lvl := LevelData.new()
	lvl.height = rows.size()
	lvl.width = rows[0].length()
	lvl.tiles.resize(lvl.width * lvl.height)
	lvl.zones.resize(lvl.width * lvl.height)
	lvl.spawns.resize(2)
	for ty in lvl.height:
		for tx in lvl.width:
			var ch := rows[ty][tx]
			if ch == "#":
				lvl.tiles[ty * lvl.width + tx] = SOLID
			elif ch == "P":
				lvl.tiles[ty * lvl.width + tx] = POSTER
			elif ch == "1" or ch == "2":
				lvl.spawns[int(ch) - 1] = Vector2(tx * TILE, ty * TILE) # лівий верхній кут тайла спавну
			elif ZONE_CHARS.has(ch):
				lvl.zones[ty * lvl.width + tx] = ZONE_CHARS[ch]
			elif ch == "*":
				lvl.stars.append(Vector2i(tx, ty))
			elif ch == "E":
				lvl.exit_cells.append(Vector2i(tx, ty))
			elif ch == "W":
				lvl.kettlebell_cell = Vector2i(tx, ty)
			elif PLATE_CHARS.contains(ch):
				lvl.plates.append({"cell": Vector2i(tx, ty), "letter": PLATE_CHARS.find(ch), "latch": latch.has(ch)})
			elif DOOR_CHARS.contains(ch):
				lvl.tiles[ty * lvl.width + tx] = DOOR
			elif ch == "O":
				lvl.crate_cells.append(Vector2i(tx, ty))
	lvl._build_zone_areas()
	lvl._parse_doors(rows)
	lvl._parse_seesaws(rows)
	return lvl


## Дошки: суцільні ряди «S». Опора (середня клітинка) — тверда, краї — повітря:
## на них стоять за правилами Sim (піднятий край — одностороння платформа).
func _parse_seesaws(rows: PackedStringArray) -> void:
	for ty in height:
		var tx := 0
		while tx < width:
			if rows[ty][tx] != "S":
				tx += 1
				continue
			var start := tx
			while tx < width and rows[ty][tx] == "S":
				tx += 1
			var n := tx - start
			if n < 3 or n % 2 == 0:
				push_error("LevelData: seesaw in row %d must have odd length >= 3, got %d" % [ty, n])
				continue
			var pivot := start + int(n / 2.0)
			tiles[ty * width + pivot] = SOLID
			seesaws.append({"row": ty, "x0": start, "len": n, "pivot": pivot})


## Двері: кожна колонка зверху вниз, суцільні ряди однієї літери — одні двері.
func _parse_doors(rows: PackedStringArray) -> void:
	for tx in width:
		var ty := 0
		while ty < height:
			var ch := rows[ty][tx]
			if not DOOR_CHARS.contains(ch):
				ty += 1
				continue
			var start := ty
			while ty < height and rows[ty][tx] == ch:
				ty += 1
			doors.append({"letter": DOOR_CHARS.find(ch), "x": tx, "y0": start, "h": ty - start})


## Прямокутники зон: жадібно, у порядку читання (детерміновано).
func _build_zone_areas() -> void:
	var used := PackedByteArray()
	used.resize(zones.size())
	for ty in height:
		for tx in width:
			var kind := zones[ty * width + tx]
			if kind == ZONE_NONE or used[ty * width + tx]:
				continue
			var w := 1
			while tx + w < width and zones[ty * width + tx + w] == kind and not used[ty * width + tx + w]:
				w += 1
			var h := 1
			while ty + h < height and _row_is(tx, ty + h, w, kind, used):
				h += 1
			for y in range(ty, ty + h):
				for x in range(tx, tx + w):
					used[y * width + x] = 1
			zone_areas.append({"kind": kind, "rect": Rect2i(tx, ty, w, h)})


func _row_is(tx: int, ty: int, w: int, kind: int, used: PackedByteArray) -> bool:
	for x in range(tx, tx + w):
		if zones[ty * width + x] != kind or used[ty * width + x]:
			return false
	return true


func zone_at(tx: int, ty: int) -> int:
	if tx < 0 or tx >= width or ty < 0 or ty >= height:
		return ZONE_NONE
	return zones[ty * width + tx]


static func test_level() -> LevelData:
	return parse(TEST_LEVEL)


func solid_at(tx: int, ty: int) -> bool:
	if tx < 0 or tx >= width or ty < 0:
		return true
	if ty >= height:
		return false # знизу прірва
	return tiles[ty * width + tx] != EMPTY


func poster_at(tx: int, ty: int) -> bool:
	if tx < 0 or tx >= width or ty < 0 or ty >= height:
		return false
	return tiles[ty * width + tx] == POSTER


func door_at(tx: int, ty: int) -> bool:
	if tx < 0 or tx >= width or ty < 0 or ty >= height:
		return false
	return tiles[ty * width + tx] == DOOR


## Гиря замурована: W оточений із 4 боків твердими тайлами (не дверима, що відчиняються, і не афішами,
## що рвуться). Так записують кімнату «без гирі»: Sim без W дає гирю в руки важкому. Замуровану гирю
## ніхто не дістане, тож рендер її не малює (видима недосяжна гиря — хибна приманка, плейтест 4,
## docs/design/puzzles-p4b.md), а метрика P5 не рахує її приманкою.
func kettlebell_sealed() -> bool:
	var c := kettlebell_cell
	if c.x < 0:
		return false
	for v: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n := c + v
		if not solid_at(n.x, n.y) or door_at(n.x, n.y) or poster_at(n.x, n.y):
			return false
	return true


## Зачиняє (тверді тайли DOOR) чи відчиняє (порожні) двері з індексом i. Викликає лише Sim.
func set_door(i: int, closed: bool) -> void:
	var d: Dictionary = doors[i]
	for ty in range(int(d.y0), int(d.y0) + int(d.h)):
		tiles[ty * width + int(d.x)] = DOOR if closed else EMPTY


## Прибирає тайл (розірвана афіша). Викликає лише Sim: рівень — частина стану симуляції.
func clear_tile(tx: int, ty: int) -> void:
	tiles[ty * width + tx] = EMPTY
