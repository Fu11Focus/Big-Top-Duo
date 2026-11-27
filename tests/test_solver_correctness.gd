extends SceneTree
## Коректність розв'язувача P5 (docs/design/generator-p5.md): A* дає ту саму довжину, що й Дейкстра; результат не
## залежить від прогрітих кешів моделі; дозвільний режим не довший за консервативний; фікстури знахідок рев'ю
## (телепорт крізь предмет у _canon, кеш висоти падіння на дошку, сходинка, яку потім забирають).

const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
## Кімнати P4b: повні дозвільні пошуки на них довгі (секунди й десятки секунд).
const P4B: Array[String] = ["room.two_trips.title", "room.cannonball.title"]
## Ліміт станів (як у test_puzzle_solver.gd).
const LIMIT := 60000

## Коридор заввишки 2, два ящики підряд: важкий їх не перелазить і не штовхає (упираються один в одного), легкий
## перелазить. Без батога важкому до виходу не дійти; стара канонізація переносила його в «першу клітинку області»,
## порахованої без предметів, — крізь ящики (L=0).
const CANON_BLOCKED: Array[String] = [
	"##############",
	"#EE..........#",
	"#EE...OO..12.#",
	"##############",
]
## Дзеркально: важкий уже біля виходу, тож L=0. Стара канонізація забирала його за ящики (консервативно «не
## розв'язується», дозвільно L=5).
const CANON_MIRROR: Array[String] = [
	"##############",
	"#.........EE.#",
	"#2....OO..1EE#",
	"##############",
]
## Сходинка, яку потім забирають: важкий вилазить на полицю (висота 3) лише з ящика, а ящик потім потрібен легкому під
## стовпом із плитою a (висота 4), поки важкий іде полицею крізь двері A. З полиці важкий зістрибує й без ящика, тож
## стара модель вважала «важкий на полиці» тим самим станом, що й «важкий унизу», і губила його, щойно ящик забирали.
const STEP_TAKEN: Array[String] = [
	"####################",
	"#.............#....#",
	"#.............#....#",
	"#.............#....#",
	"#......a......A.EE.#",
	"#......#......A.EE.#",
	"#......#....########",
	"#......#...........#",
	"#......#..O....12..#",
	"####################",
]
## Без обхідних шляхів, що не стосуються фікстури: піраміди (легкий на плиту з голови важкого), батога по важкому (на
## полицю), гирі (друга сходинка).
const STEP_BANS := PuzzleModel.BAN_PYRAMID | PuzzleModel.BAN_WHIP_HEAVY | PuzzleModel.BAN_BELL
## Дошка й полиця над нею: легкий із полиці падає на край дошки; ящик на краю змінює, куди він упаде.
const DROP_ROOM: Array[String] = [
	"################",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#.......####...#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#.1..SSSSS.2.O.#",
	"################",
]

var failures := 0


func _init() -> void:
	_test_fixture_canon()
	_test_fixture_step_taken()
	_test_fixture_drop_cache()
	_test_astar_equals_dijkstra()
	_test_warm_cache_determinism()
	_test_permissive_not_longer()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Фікстури ----------------------------------------------------------------------

## П. 1 рев'ю: канонізація не переносить героя крізь предмет.
func _test_fixture_canon() -> void:
	print("\n## Фікстура: канонізація крізь предмет")
	for mode: int in [CONS, PERM]:
		var name := "дозвільно" if mode == PERM else "консервативно"
		var a := _solve(PackedStringArray(CANON_BLOCKED), [], mode, PuzzleModel.BAN_WHIP)
		_check(a.status == PuzzleSolver.STATUS_UNSOLVABLE, "ящики перегородили коридор (%s): не розв'язується (%s L=%d)" % [
				name, a.status, a.length])
		var b := _solve(PackedStringArray(CANON_MIRROR), [], mode, 0)
		_check(b.status == PuzzleSolver.STATUS_SOLVED and b.length == 0, "важкий уже біля виходу (%s): L=0 (%s L=%d)" % [
				name, b.status, b.length])
		var m := PuzzleModel.new(LevelData.parse(PackedStringArray(CANON_MIRROR), []), mode)
		_check(m.cx[m.start_state[PuzzleModel.HEAVY]] >= 8, "дзеркало (%s): старт важкого праворуч від ящиків (x=%d)" % [
				name, m.cx[m.start_state[PuzzleModel.HEAVY]]])


## П. 3 рев'ю: перехід на полицю, куди важкий виліз по ящику, — окремий стан, навіть коли назад можна й без ящика.
func _test_fixture_step_taken() -> void:
	print("\n## Фікстура: сходинка, яку потім забирають")
	var s := _solve(PackedStringArray(STEP_TAKEN), [], CONS, STEP_BANS)
	_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == 2, "консервативно: L=2 (ящик до полиці, ящик під стовп): %s L=%d %s" % [
			s.status, s.length, " | ".join(s.describe())])
	# На рівні наступників: ящик біля полиці, важкий унизу — є хід важкого на полицю
	var m := PuzzleModel.new(LevelData.parse(PackedStringArray(STEP_TAKEN), []), CONS, true, STEP_BANS)
	var st := m.start_state.duplicate()
	st[PuzzleModel.S_CRATES] = 8 * m.W + 11
	st[PuzzleModel.HEAVY] = 8 * m.W + 9
	st[PuzzleModel.LIGHT] = 8 * m.W + 8
	var up := false
	for sc: Array in m.successors(st):
		if PuzzleModel.act_kind(sc[2]) == PuzzleModel.A_MOVE and PuzzleModel.act_actor(sc[2]) == PuzzleModel.HEAVY:
			var c: int = sc[0][PuzzleModel.HEAVY]
			if m.cy[c] == 5:
				up = true
	_check(up, "з ящиком біля полиці важкий має окремий хід на полицю")
	var p := _solve(PackedStringArray(STEP_TAKEN), [], PERM, STEP_BANS)
	_check(p.status == PuzzleSolver.STATUS_SOLVED and p.length <= s.length, "дозвільно не довше: L=%d ≤ %d" % [p.length, s.length])


## П. 2 рев'ю: висота падіння на дошку з досяжності single() (спільний об'єкт для всіх світів) рахується для свого
## світу, а не береться з кешу іншого.
func _test_fixture_drop_cache() -> void:
	print("\n## Фікстура: кеш падіння на дошку")
	var rows := PackedStringArray(DROP_ROOM)
	var m := PuzzleModel.new(LevelData.parse(rows, []), CONS)
	var shelf := 4 * m.W + 8
	var st_a := m.start_state.duplicate()
	st_a[PuzzleModel.LIGHT] = shelf
	var st_b := st_a.duplicate()
	st_b[PuzzleModel.S_CRATES] = 10 * m.W + 6   # ящик на лівому краю дошки
	var r := m.single(shelf)
	var a: Array = m._max_drop(st_a, PuzzleModel.LIGHT, r, 0, 0, m.open_for(st_a, PuzzleModel.LIGHT), m._drop_world(st_a))
	var b: Array = m._max_drop(st_b, PuzzleModel.LIGHT, r, 0, 0, m.open_for(st_b, PuzzleModel.LIGHT), m._drop_world(st_b))
	var fresh := PuzzleModel.new(LevelData.parse(rows, []), CONS)
	var rf := fresh.single(shelf)
	var bf: Array = fresh._max_drop(st_b, PuzzleModel.LIGHT, rf, 0, 0, fresh.open_for(st_b, PuzzleModel.LIGHT),
			fresh._drop_world(st_b))
	_check(a != bf, "фікстура має сенс: ящик на краю міняє падіння (%s → %s)" % [str(a), str(bf)])
	_check(b == bf, "після іншого світу — те саме, що й у свіжій моделі (%s = %s)" % [str(b), str(bf)])


# --- A* і Дейкстра -----------------------------------------------------------------

## Евристика — нижня межа, тож A* знаходить ту саму довжину, що й Дейкстра (пошук без евристики), в обох режимах.
## Уроки, P4 і фікстури. P4b — у tools/gen_report.gd (Дейкстра там — десятки секунд).
func _test_astar_equals_dijkstra() -> void:
	print("\n## A* = Дейкстра")
	var cases: Array = []
	for i in Rooms.count():
		if not P4B.has(Rooms.title_key(i)) and not _rules_v2(i):
			cases.append([Rooms.title_key(i), PackedStringArray(Rooms.LIST[i].rows), Rooms.LIST[i].get("latch", []), 0])
	cases.append(["CANON_MIRROR", PackedStringArray(CANON_MIRROR), [], 0])
	cases.append(["STEP_TAKEN", PackedStringArray(STEP_TAKEN), [], STEP_BANS])
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var a := _solve(c[1], c[2], mode, c[3])
			var m := PuzzleModel.new(LevelData.parse(c[1], c[2]), mode, true, c[3])
			var d := PuzzleSolver.new(m)
			d.max_states = LIMIT
			d.solve(true, false)
			_check(a.status == d.status and a.length == d.length, "%s (%s): A* %s L=%d, Дейкстра %s L=%d (станів %d / %d)" % [
					c[0], "дозвільно" if mode == PERM else "консервативно", a.status, a.length, d.status, d.length,
					a.states.size(), d.states.size()])


# --- Детермінізм із прогрітими кешами ----------------------------------------------------

## Прогін, потім інші запити до тієї самої моделі (повний обхід, пошук з проміжних станів, перемикання body_hold туди й
## назад), потім знову прогін: той самий шлях і та сама кількість станів. Уроки з дошкою й плитами, P4 і «Два рейси»
## (консервативно).
func _test_warm_cache_determinism() -> void:
	print("\n## Детермінізм із прогрітими кешами")
	for title: String in ["room.seesaw.title", "room.plate.title", "room.swap.title", "room.ticket.title",
			"room.counterweight.title", "room.trust.title", "room.two_trips.title"]:
		var i := _index(title)
		var rows := PackedStringArray(Rooms.LIST[i].rows)
		var latch: Array = Rooms.LIST[i].get("latch", [])
		for mode: int in [CONS, PERM]:
			if mode == PERM and P4B.has(title):
				continue   # дозвільно на P4b — секунди на кожен прогін
			var m := PuzzleModel.new(LevelData.parse(rows, latch), mode)
			var a := PuzzleSolver.new(m)
			a.max_states = LIMIT
			a.solve()
			var path_a := a.describe()
			var n_a := a.states.size()
			# Інші запити: повний обхід, пошук з кожного стану розв'язку, без правила 6 і назад
			var g := PuzzleSolver.new(m)
			g.max_states = 3000
			g.solve(false, false)
			for step: Array in a.path():
				var x := PuzzleSolver.new(m)
				x.max_states = 3000
				x.start = step[0]
				x.solve()
			m.body_hold = false
			var y := PuzzleSolver.new(m)
			y.max_states = 3000
			y.solve()
			m.body_hold = true
			var b := PuzzleSolver.new(m)
			b.max_states = LIMIT
			b.solve()
			_check(b.describe() == path_a and b.states.size() == n_a and b.length == a.length,
					"%s (%s): прогріта модель — той самий розв'язок L=%d і станів %d (було L=%d, %d)" % [title,
					"дозвільно" if mode == PERM else "консервативно", b.length, b.states.size(), a.length, n_a])
			_check(a.settle_overflows == 0 and b.settle_overflows == 0, "%s: осідання станів сходиться" % title)


# --- Дозвільний не довший ------------------------------------------------------------

## Дозвільний режим — надмножина консервативного (більші уступи, більше дій), тож його найкоротший розв'язок не довший.
## «Гарматне ядро» дозвільно — ~20–30 с, тож лише з DUO_SLOW_TESTS=1 (інакше — tools/gen_report.gd).
func _test_permissive_not_longer() -> void:
	print("\n## Дозвільний не довший за консервативний")
	var slow := OS.get_environment("DUO_SLOW_TESTS") == "1"
	for i in Rooms.count():
		var title := Rooms.title_key(i)
		if title == "room.cannonball.title" and not slow:
			print("  %s — пропущено (DUO_SLOW_TESTS=1, щоб перевірити)" % title)
			continue
		if _rules_v2(i):
			continue
		var rows := PackedStringArray(Rooms.LIST[i].rows)
		var latch: Array = Rooms.LIST[i].get("latch", [])
		var c := _solve(rows, latch, CONS, 0)
		var p := _solve(rows, latch, PERM, 0)
		_check(c.status == PuzzleSolver.STATUS_SOLVED and p.status == PuzzleSolver.STATUS_SOLVED and p.length <= c.length,
				"%s: дозвільно L=%d ≤ консервативно L=%d (%d + %d мс)" % [title, p.length, c.length, c.msec, p.msec])


# --- Допоміжне ------------------------------------------------------------------

## Кімната з правилами v2 (ADR-0010): розв'язувач P5 механік v2 не знає, тож її пропускаємо.
func _rules_v2(i: int) -> bool:
	return Rooms.LIST[i].get("rules", "v1") == "v2"


func _solve(rows: PackedStringArray, latch: Array, mode: int, ban: int) -> PuzzleSolver:
	var m := PuzzleModel.new(LevelData.parse(rows, latch), mode, true, ban)
	var s := PuzzleSolver.new(m)
	s.max_states = LIMIT
	s.solve()
	return s


func _index(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
