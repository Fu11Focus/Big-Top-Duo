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
## Механіки v2 (ADR-0010, design/abilities.md «Правила v2»): e–h — важка плита літери a–d (e відчиняє
## двері A, f — B…): тисне лише вага від 2 (важкий, ящик; легкий сам — ні). @ — кільце для батога
## (клітинка повітря; під ним має бути повітря, там легкий висне). Набір правил задає опис кімнати
## (поле "rules": "v2" у Rooms.LIST, аргумент rules у parse()); без нього діють правила v1.
## У v2 символ W — помилка (гирі немає), у v1 помилка — @ (батіг v1 кілець не знає).
## = — крихка полиця (v2): тверда, доки вага на ній менша за Sim.FRAGILE_BREAK_WEIGHT; суцільний ряд «=»
## у рядку — одна полиця, ламається вся й назавжди. У v1 = — помилка.
## u / v — платформи ліфта-противаги (v2): суцільний ряд «u» у рядку — одна платформа, k-та платформа u
## (у порядку читання) з'єднана мотузкою з k-ю платформою v. На карті платформа стоїть у положенні
## рівноваги й ходить на LIFT_REACH тайлів угору й униз. Шахта (усі клітинки, які платформа проходить)
## має бути порожньою: без тайлів (стін, дверей, афіш, крихких полиць), плит, дошок, кілець і каната. У v1 — помилка.
## ~ — канат (v2): суцільний ряд «~» у рядку — один канат, поверхня по верху клітинки (клітинка лишається
## повітрям). T — зона натягу (v2): герой, що стоїть у ній ногами й тримає X, натягує канат. k-тий канат
## (у порядку читання) пов'язаний з k-ю ділянкою зони T (прямокутник). Натягнутий важким канат тримає лише
## легкого (Sim.ROPE_*). У v1 і ~, і T — помилка.
## На етапі 4 рівні будуватиме генератор.

const TILE := 16

const EMPTY := 0
const SOLID := 1
## Паперова стіна-афіша: тверда, але розривається, коли в неї влітає запущений герой.
const POSTER := 2
## Зачинені двері: тверді, як стіна. Відчинені — порожня клітинка (стан дверей міняє лише Sim).
const DOOR := 3
## Крихка полиця (v2): тверда, доки не зламана. Зламана — порожня клітинка (стан полиці міняє лише Sim).
const FRAGILE := 4
const FRAGILE_CHAR := "="
## Літери плит і дверей: індекс літери — «колір» зв'язку (плита a відчиняє двері A).
const PLATE_CHARS := "abcd"
const DOOR_CHARS := "ABCD"
## Важкі плити (v2): та сама літера-«колір», що й у PLATE_CHARS, за тим самим індексом (e ↔ a).
const HEAVY_PLATE_CHARS := "efgh"
const RING_CHAR := "@"
## Ліфт-противага (v2): символи двох платформ однієї пари.
const LIFT_CHARS := "uv"
## На скільки тайлів платформа ліфта ходить угору й униз від свого місця на карті (там вона в рівновазі).
## Повний хід — 2 × LIFT_REACH = 4 тайли (design/mechanics-v2.md 4.1).
const LIFT_REACH := 2
## Канат із натягом (v2): символ каната й символ зони натягу.
const ROPE_CHAR := "~"
const TENSION_CHAR := "T"

## Набори правил. v1 — поточні механіки (гиря, батіг тягне напарника й предмети, двері тримає
## будь-що в прорізі). v2 — ADR-0010: гирі немає, батіг лише до кілець, двері тримає лише плита.
const RULES_V1 := 1
const RULES_V2 := 2
const RULES_NAMES := {"v1": RULES_V1, "v2": RULES_V2}

## Зони вмінь (design/abilities.md). Клітинки зон — повітря, герой «у зоні», коли стоїть у ній ногами.
const ZONE_NONE := 0
const ZONE_THROW := 2      # кидок напарника: важкий кидає легкого з голови по високій дузі (X)
const ZONE_TENSION := 3    # натяг каната (v2): хто стоїть тут і тримає X, натягує свій канат
const ZONE_CHARS := {"K": ZONE_THROW, TENSION_CHAR: ZONE_TENSION}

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
## Набір правил кімнати (RULES_V1 / RULES_V2). Частина рівня, тож і стану симуляції.
var rules := RULES_V1
## Кільця для батога (v2), клітинки в порядку читання рядків.
var rings: Array[Vector2i] = []
## Помилки розбору карти (невідомий набір правил, W у v2, @ у v1). Порожньо — карта коректна.
var errors: PackedStringArray = []
## Плити-кнопки: [{ "cell": Vector2i, "letter": 0..3, "latch": bool, "heavy": bool }] у порядку
## читання рядків. heavy — важка плита (тисне лише вага від 2).
## Натиснутість — стан симуляції (Sim.plate_down, Sim.plate_latched).
var plates: Array[Dictionary] = []
## Двері: суцільні вертикальні групи тайлів однієї літери: [{ "letter", "x", "y0", "h" }] у тайлах,
## по колонках зліва направо. Відчиненість — стан симуляції (Sim.door_open і тайли DOOR/EMPTY).
var doors: Array[Dictionary] = []
## Клітинки, де на старті стоять ящики (O), у порядку читання рядків.
var crate_cells: Array[Vector2i] = []
## Крихкі полиці (v2): суцільні горизонтальні ряди «=»: [{ "row", "x0", "len" }] у тайлах, у порядку
## читання рядків. Зламаність — стан симуляції (Sim.fragile_broken і тайли FRAGILE/EMPTY).
var fragiles: Array[Dictionary] = []
## Ліфти-противаги (v2): [{ "u": { "row", "x0", "len" }, "v": { ... } }] у тайлах, у порядку читання
## платформ u. row — рядок платформи в рівновазі (верх платформи — верх цієї клітинки). Положення ліфта —
## стан симуляції (Sim.lift_offset).
var lifts: Array[Dictionary] = []
## Канати (v2): суцільні горизонтальні ряди «~»: [{ "row", "x0", "len", "zone": Rect2i (ділянка зони T
## у тайлах), "anchor": 0 — зона ближче до лівого кінця, 1 — до правого }] у порядку читання рядків.
## Поверхня каната — верх клітинки row. Натяг — стан симуляції (Sim.rope_tension, Sim.rope_taut).
var ropes: Array[Dictionary] = []


static func parse(rows: PackedStringArray, latch: Array = [], rules_name := "v1") -> LevelData:
	var lvl := LevelData.new()
	if RULES_NAMES.has(rules_name):
		lvl.rules = RULES_NAMES[rules_name]
	else:
		lvl._error("unknown rules '%s', using v1" % rules_name)
	lvl.height = rows.size()
	lvl.width = rows[0].length()
	lvl.tiles.resize(lvl.width * lvl.height)
	lvl.zones.resize(lvl.width * lvl.height)
	lvl.spawns.resize(2)
	var v1_rope_reported := false # канат і зону T у v1-кімнаті повідомляємо один раз, а не на кожну клітинку
	for ty in lvl.height:
		for tx in lvl.width:
			var ch := rows[ty][tx]
			if ch == "#":
				lvl.tiles[ty * lvl.width + tx] = SOLID
			elif ch == "P":
				lvl.tiles[ty * lvl.width + tx] = POSTER
			elif ch == "1" or ch == "2":
				lvl.spawns[int(ch) - 1] = Vector2(tx * TILE, ty * TILE) # лівий верхній кут тайла спавну
			elif ch == TENSION_CHAR and lvl.rules != RULES_V2:
				if not v1_rope_reported:
					lvl._error("tension zone T at (%d, %d) in a v1 room: ropes are v2 only" % [tx, ty])
					v1_rope_reported = true
			elif ZONE_CHARS.has(ch):
				lvl.zones[ty * lvl.width + tx] = ZONE_CHARS[ch]
			elif ch == ROPE_CHAR:
				if lvl.rules != RULES_V2 and not v1_rope_reported:
					lvl._error("rope ~ at (%d, %d) in a v1 room: ropes are v2 only" % [tx, ty])
					v1_rope_reported = true
			elif ch == "*":
				lvl.stars.append(Vector2i(tx, ty))
			elif ch == "E":
				lvl.exit_cells.append(Vector2i(tx, ty))
			elif ch == "W":
				if lvl.rules == RULES_V2:
					lvl._error("kettlebell W at (%d, %d) in a v2 room: v2 has no kettlebell" % [tx, ty])
				else:
					lvl.kettlebell_cell = Vector2i(tx, ty)
			elif ch == RING_CHAR:
				if lvl.rules == RULES_V2:
					lvl.rings.append(Vector2i(tx, ty))
				else:
					lvl._error("ring @ at (%d, %d) in a v1 room: rings are v2 only" % [tx, ty])
			elif PLATE_CHARS.contains(ch) or HEAVY_PLATE_CHARS.contains(ch):
				var heavy := HEAVY_PLATE_CHARS.contains(ch)
				var letter := HEAVY_PLATE_CHARS.find(ch) if heavy else PLATE_CHARS.find(ch)
				lvl.plates.append({"cell": Vector2i(tx, ty), "letter": letter,
						"latch": latch.has(PLATE_CHARS[letter]), "heavy": heavy})
			elif DOOR_CHARS.contains(ch):
				lvl.tiles[ty * lvl.width + tx] = DOOR
			elif ch == "O":
				lvl.crate_cells.append(Vector2i(tx, ty))
			elif LIFT_CHARS.contains(ch):
				if lvl.rules != RULES_V2:
					lvl._error("lift platform %s at (%d, %d) in a v1 room: lifts are v2 only" % [ch, tx, ty])
			elif ch == FRAGILE_CHAR:
				if lvl.rules == RULES_V2:
					lvl.tiles[ty * lvl.width + tx] = FRAGILE
				else:
					lvl._error("fragile shelf = at (%d, %d) in a v1 room: fragile shelves are v2 only" % [tx, ty])
	lvl._build_zone_areas()
	lvl._parse_doors(rows)
	lvl._parse_seesaws(rows)
	lvl._parse_fragiles()
	if lvl.rules == RULES_V2:
		lvl._parse_ropes(rows)
		lvl._parse_lifts(rows)
	return lvl


func _error(msg: String) -> void:
	errors.append(msg)
	push_error("LevelData: " + msg)


## Правила v2 (ADR-0010) діють у цій кімнаті.
func is_v2() -> bool:
	return rules == RULES_V2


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


## Крихкі полиці: кожен рядок зліва направо, суцільний ряд тайлів FRAGILE — одна полиця.
func _parse_fragiles() -> void:
	for ty in height:
		var tx := 0
		while tx < width:
			if tiles[ty * width + tx] != FRAGILE:
				tx += 1
				continue
			var start := tx
			while tx < width and tiles[ty * width + tx] == FRAGILE:
				tx += 1
			fragiles.append({"row": ty, "x0": start, "len": tx - start})


## Канати: ряди «~» у порядку читання, k-тий у парі з k-ю ділянкою зони T (zone_areas у порядку читання).
## Канат без зони чи зона без каната — помилка; канат без зони не створюється (його нікому натягнути).
func _parse_ropes(rows: PackedStringArray) -> void:
	var runs: Array[Dictionary] = []
	for ty in height:
		var tx := 0
		while tx < width:
			if rows[ty][tx] != ROPE_CHAR:
				tx += 1
				continue
			var start := tx
			while tx < width and rows[ty][tx] == ROPE_CHAR:
				tx += 1
			runs.append({"row": ty, "x0": start, "len": tx - start})
	var zones_t: Array[Rect2i] = []
	for area: Dictionary in zone_areas:
		if int(area.kind) == ZONE_TENSION:
			zones_t.append(area.rect)
	if runs.size() != zones_t.size():
		_error("ropes: %d ropes and %d tension zones T, each rope needs its zone" % [runs.size(), zones_t.size()])
	for k in mini(runs.size(), zones_t.size()):
		var seg := runs[k]
		var z := zones_t[k]
		var zc := (Vector2(z.position) + Vector2(z.size) / 2.0) * TILE
		var left := Vector2(int(seg.x0) * TILE, int(seg.row) * TILE)
		var right := Vector2((int(seg.x0) + int(seg.len)) * TILE, int(seg.row) * TILE)
		# Ближчий кінець — до центру зони; рівно — лівий (детерміновано)
		seg.anchor = 1 if zc.distance_squared_to(right) < zc.distance_squared_to(left) else 0
		seg.zone = z
		ropes.append(seg)


## Канат, до якого належить клітинка зони T, або -1.
func rope_of_zone_cell(tx: int, ty: int) -> int:
	for i in ropes.size():
		if (ropes[i].zone as Rect2i).has_point(Vector2i(tx, ty)):
			return i
	return -1


## Ліфти: ряди «u» і «v» у порядку читання, k-та u в парі з k-ю v. Пара з помилкою (немає пари,
## шахта не порожня, шахти торкаються) не створюється.
func _parse_lifts(rows: PackedStringArray) -> void:
	var runs := {"u": [], "v": []}
	for ty in height:
		var tx := 0
		while tx < width:
			var ch := rows[ty][tx]
			if not LIFT_CHARS.contains(ch):
				tx += 1
				continue
			var start := tx
			while tx < width and rows[ty][tx] == ch:
				tx += 1
			(runs[ch] as Array).append({"row": ty, "x0": start, "len": tx - start})
	var nu: int = (runs.u as Array).size()
	var nv: int = (runs.v as Array).size()
	if nu != nv:
		_error("lift platforms: %d u and %d v, each u needs its v" % [nu, nv])
	var taken: Array[Dictionary] = [] # шахти вже створених ліфтів
	for k in mini(nu, nv):
		var pair := {"u": runs.u[k], "v": runs.v[k]}
		var ok := true
		for side: String in ["u", "v"]:
			var problem := _lift_shaft_problem(pair[side])
			if problem != "":
				_error("lift %d platform %s: %s" % [k, side, problem])
				ok = false
		if ok and (_shafts_touch(pair.u, pair.v) or taken.any(func(t: Dictionary) -> bool:
				return _shafts_touch(t, pair.u) or _shafts_touch(t, pair.v))):
			_error("lift %d: shafts of lift platforms must not touch" % k)
			ok = false
		if ok:
			lifts.append(pair)
			taken.append(pair.u)
			taken.append(pair.v)


## Що не так із шахтою платформи (усі клітинки, які вона проходить), або "" — усе гаразд.
func _lift_shaft_problem(seg: Dictionary) -> String:
	var row: int = seg.row
	if row - LIFT_REACH < 0 or row + LIFT_REACH >= height:
		return "shaft rows %d..%d leave the map" % [row - LIFT_REACH, row + LIFT_REACH]
	for ty in range(row - LIFT_REACH, row + LIFT_REACH + 1):
		for tx in range(int(seg.x0), int(seg.x0) + int(seg.len)):
			var c := Vector2i(tx, ty)
			if tiles[ty * width + tx] != EMPTY:
				return "tile in shaft at (%d, %d)" % [tx, ty]
			if plates.any(func(pl: Dictionary) -> bool: return pl.cell == c):
				return "plate in shaft at (%d, %d): plates cannot ride a lift" % [tx, ty]
			if rings.has(c):
				return "ring in shaft at (%d, %d)" % [tx, ty]
			for r: Dictionary in ropes:
				if int(r.row) == ty and tx >= int(r.x0) and tx < int(r.x0) + int(r.len):
					return "rope in shaft at (%d, %d)" % [tx, ty]
			for s: Dictionary in seesaws:
				if int(s.row) == ty and tx >= int(s.x0) and tx < int(s.x0) + int(s.len):
					return "seesaw in shaft at (%d, %d)" % [tx, ty]
	return ""


## Шахти двох платформ перетинаються чи стоять упритул (тоді тіло могло б стояти на обох одразу).
func _shafts_touch(a: Dictionary, b: Dictionary) -> bool:
	var rows_meet: bool = absi(int(a.row) - int(b.row)) <= 2 * LIFT_REACH
	var cols_meet: bool = int(a.x0) <= int(b.x0) + int(b.len) and int(b.x0) <= int(a.x0) + int(a.len)
	return rows_meet and cols_meet


## Платформа ліфта i: side 0 — u, 1 — v.
func lift_seg(i: int, side: int) -> Dictionary:
	return lifts[i].u if side == 0 else lifts[i].v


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


func fragile_at(tx: int, ty: int) -> bool:
	if tx < 0 or tx >= width or ty < 0 or ty >= height:
		return false
	return tiles[ty * width + tx] == FRAGILE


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


## Ламає крихку полицю i: її тайли стають порожніми. Викликає лише Sim.
func break_fragile(i: int) -> void:
	var f: Dictionary = fragiles[i]
	for tx in range(int(f.x0), int(f.x0) + int(f.len)):
		tiles[int(f.row) * width + tx] = EMPTY


## Прибирає тайл (розірвана афіша). Викликає лише Sim: рівень — частина стану симуляції.
func clear_tile(tx: int, ty: int) -> void:
	tiles[ty * width + tx] = EMPTY
