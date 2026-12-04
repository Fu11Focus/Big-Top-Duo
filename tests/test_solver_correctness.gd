extends SceneTree
## Коректність розв'язувача P5 (docs/design/generator-p5.md, solver-v2-plan.md): A* дає ту саму довжину, що й Дейкстра;
## результат не залежить від прогрітих кешів моделі; дозвільний режим не довший за консервативний; фікстури знахідок
## рев'ю (канонізація крізь предмет, кеш висоти падіння на дошку, сходинка, яку потім забирають); евристика на малих
## фікстурах механік 2a і кімнатах «Провалля» й «Ліфт для силача» не більша за точну відстань (малі карти з ліфтом —
## test_solver_lift.gd). Кімнати — усі Rooms.LIST; «Гарматне ядро II» (секунди) — лише з DUO_SLOW_TESTS=1.

const F := preload("res://tests/solver_fixtures.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE

var failures := 0


func _init() -> void:
	_test_fixture_canon()
	_test_fixture_step_taken()
	_test_fixture_drop_cache()
	_test_astar_equals_dijkstra()
	_test_heuristic_admissible()
	_test_warm_cache_determinism()
	_test_permissive_not_longer()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Фікстури ----------------------------------------------------------------------

## Канонізація не переносить героя крізь предмет.
func _test_fixture_canon() -> void:
	print("\n## Фікстура: канонізація крізь предмет")
	for mode: int in [CONS, PERM]:
		var name := "дозвільно" if mode == PERM else "консервативно"
		var a := F.solve(F.rows(F.CANON_BLOCKED), mode)
		_check(a.status == PuzzleSolver.STATUS_UNSOLVABLE, "ящики перегородили коридор (%s): не розв'язується (%s L=%d)" % [
				name, a.status, a.length])
		var b := F.solve(F.rows(F.CANON_MIRROR), mode)
		_check(b.status == PuzzleSolver.STATUS_SOLVED and b.length == 0, "важкий уже біля виходу (%s): L=0 (%s L=%d)" % [
				name, b.status, b.length])
		var m := F.model(F.rows(F.CANON_MIRROR), mode)
		_check(m.cx[m.start_state[PuzzleModel.HEAVY]] >= 8, "дзеркало (%s): старт важкого праворуч від ящиків (x=%d)" % [
				name, m.cx[m.start_state[PuzzleModel.HEAVY]]])


## Перехід на полицю, куди важкий виліз по ящику, — окремий стан, навіть коли назад можна й без ящика.
func _test_fixture_step_taken() -> void:
	print("\n## Фікстура: сходинка, яку потім забирають")
	var r := F.rows(F.STEP_TAKEN)
	var s := F.solve(r, CONS, F.STEP_BANS, F.STEP_LATCH)
	_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == 2, "консервативно: L=2 (ящик до полиці, ящик під стовп): %s L=%d %s" % [
			s.status, s.length, " | ".join(s.describe())])
	# На рівні наступників: ящик біля полиці, важкий унизу — є хід важкого на полицю
	var m := F.model(r, CONS, F.STEP_BANS, F.STEP_LATCH)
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
	var p := F.solve(r, PERM, F.STEP_BANS, F.STEP_LATCH)
	_check(p.status == PuzzleSolver.STATUS_SOLVED and p.length <= s.length, "дозвільно не довше: L=%d ≤ %d" % [p.length, s.length])


## Висота падіння на дошку з досяжності single() (спільний об'єкт для всіх світів) рахується для свого світу, а не
## береться з кешу іншого.
func _test_fixture_drop_cache() -> void:
	print("\n## Фікстура: кеш падіння на дошку")
	var r := F.rows(F.DROP_ROOM)
	var m := F.model(r, CONS)
	var shelf := 4 * m.W + 8
	var st_a := m.start_state.duplicate()
	st_a[PuzzleModel.LIGHT] = shelf
	var st_b := st_a.duplicate()
	st_b[PuzzleModel.S_CRATES] = 10 * m.W + 6   # ящик на лівому краю дошки
	var rr := m.single(shelf)
	var a: Array = m._max_drop(st_a, PuzzleModel.LIGHT, rr, 0, 0, m.open_for(st_a, PuzzleModel.LIGHT), m._drop_world(st_a))
	var b: Array = m._max_drop(st_b, PuzzleModel.LIGHT, rr, 0, 0, m.open_for(st_b, PuzzleModel.LIGHT), m._drop_world(st_b))
	var fresh := F.model(r, CONS)
	var rf := fresh.single(shelf)
	var bf: Array = fresh._max_drop(st_b, PuzzleModel.LIGHT, rf, 0, 0, fresh.open_for(st_b, PuzzleModel.LIGHT),
			fresh._drop_world(st_b))
	_check(a != bf, "фікстура має сенс: ящик на краю міняє падіння (%s → %s)" % [str(a), str(bf)])
	_check(b == bf, "після іншого світу — те саме, що й у свіжій моделі (%s = %s)" % [str(b), str(bf)])


# --- A* і Дейкстра -----------------------------------------------------------------

## Евристика — нижня межа, тож A* знаходить ту саму довжину, що й Дейкстра (пошук без евристики), в обох режимах.
## Кімнати, які модель уміє, і фікстури.
func _test_astar_equals_dijkstra() -> void:
	print("\n## A* = Дейкстра")
	var cases: Array = []
	for i in F.supported_rooms():
		if F.is_slow(i) and not F.slow_tests():
			continue   # «Гарматне ядро II» — секунди на прогін; малі карти з ліфтом — test_solver_lift.gd
		cases.append([Rooms.title_key(i), PackedStringArray(Rooms.LIST[i].rows), Rooms.LIST[i].get("latch", []), 0])
	cases.append(["CANON_MIRROR", F.rows(F.CANON_MIRROR), [], 0])
	cases.append(["STEP_TAKEN", F.rows(F.STEP_TAKEN), F.STEP_LATCH, F.STEP_BANS])
	cases.append(["HEAVY_GATE", F.rows(F.HEAVY_GATE), [], 0])
	cases.append(["SHELF_ROOM", F.rows(F.SHELF_ROOM), [], 0])
	cases.append(["ROPE_ROOM", F.rows(F.ROPE_ROOM), [], 0])
	cases.append(["ROPE_TOSS", F.rows(F.ROPE_TOSS), [], 0])
	cases.append(["RING_ROOM", F.rows(F.RING_ROOM), [], 0])
	cases.append(["chasm_rope7", F.chasm_rope7(), [], 0])
	cases.append(["chasm_crate", F.chasm_crate(), [], 0])
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var a := F.solve(c[1], mode, c[3], c[2])
			var d := PuzzleSolver.new(F.model(c[1], mode, c[3], c[2]))
			d.max_states = F.LIMIT
			d.solve(true, false)
			_check(a.status == d.status and a.length == d.length, "%s (%s): A* %s L=%d, Дейкстра %s L=%d (станів %d / %d)" % [
					c[0], "дозвільно" if mode == PERM else "консервативно", a.status, a.length, d.status, d.length,
					a.states.size(), d.states.size()])


# --- Допустимість евристики ---------------------------------------------------------------

## Скільки станів кожної фікстури перевіряємо (точна відстань — окремий пошук Дейкстри з кожного).
const ADMISSIBLE_STATES := 60


## На малих фікстурах механік 2a, «Проваллі» й «Ліфті для силача» евристика кожного досяжного стану (перші ADMISSIBLE_STATES за порядком обходу) не
## більша за точну відстань до цілі (Дейкстра з цього стану): H_INF чи завелика межа відкинула б розв'язний стан.
func _test_heuristic_admissible() -> void:
	print("\n## Евристика ≤ точна відстань (фікстури 2a, «Провалля», «Ліфт для силача»)")
	var cases := [["SHELF_ROOM", F.rows(F.SHELF_ROOM)], ["ROPE_ROOM", F.rows(F.ROPE_ROOM)],
			["ROPE_TOSS", F.rows(F.ROPE_TOSS)], ["RING_ROOM", F.rows(F.RING_ROOM)],
			["«Провалля»", PackedStringArray(Rooms.LIST[F.room_index("room.chasm.title")].rows)],
			["chasm_crate", F.chasm_crate()],
			["«Ліфт для силача»", PackedStringArray(Rooms.LIST[F.room_index("room.lift_strongman.title")].rows)]]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var m := F.model(c[1], mode)
			var g := PuzzleSolver.new(m)
			g.max_states = 3000
			g.solve(false, false)
			var bad := 0
			var n := mini(g.states.size(), ADMISSIBLE_STATES)
			for i in n:
				var x := PuzzleSolver.new(m)
				x.max_states = F.LIMIT
				x.start = g.states[i]
				x.solve(true, false)
				var h := m.heuristic(g.states[i])
				if x.status == PuzzleSolver.STATUS_SOLVED and h > x.length:
					bad += 1
			_check(bad == 0, "%s (%s): %d станів, h > точної відстані — %d" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", n, bad])


# --- Детермінізм із прогрітими кешами ----------------------------------------------------

## Прогін, потім інші запити до тієї самої моделі (повний обхід, пошук з проміжних станів, скидання кешів), потім знову
## прогін: той самий шлях і та сама кількість станів.
func _test_warm_cache_determinism() -> void:
	print("\n## Детермінізм із прогрітими кешами")
	for title: String in ["room.seesaw.title", "room.plate.title", "room.two_plates.title", "room.swap.title",
			"room.ticket.title", "room.counterweight.title", "room.chasm.title", "room.lift_strongman.title"]:
		var i := F.room_index(title)
		var rows := PackedStringArray(Rooms.LIST[i].rows)
		var latch: Array = Rooms.LIST[i].get("latch", [])
		for mode: int in [CONS, PERM]:
			var m := F.model(rows, mode, 0, latch)
			var a := PuzzleSolver.new(m)
			a.max_states = F.LIMIT
			a.solve()
			var path_a := a.describe()
			var n_a := a.states.size()
			var g := PuzzleSolver.new(m)
			g.max_states = 3000
			g.solve(false, false)
			for step: Array in a.path():
				var x := PuzzleSolver.new(m)
				x.max_states = 3000
				x.start = step[0]
				x.solve()
			m._clear_caches()
			var y := PuzzleSolver.new(m)
			y.max_states = 3000
			y.solve()
			var b := PuzzleSolver.new(m)
			b.max_states = F.LIMIT
			b.solve()
			_check(b.describe() == path_a and b.states.size() == n_a and b.length == a.length,
					"%s (%s): прогріта модель — той самий розв'язок L=%d і станів %d (було L=%d, %d)" % [title,
					"дозвільно" if mode == PERM else "консервативно", b.length, b.states.size(), a.length, n_a])
			_check(a.settle_overflows == 0 and b.settle_overflows == 0, "%s: осідання станів сходиться" % title)


# --- Дозвільний не довший ------------------------------------------------------------

## Дозвільний режим — надмножина консервативного (більші уступи, більше дій), тож його найкоротший розв'язок не довший.
func _test_permissive_not_longer() -> void:
	print("\n## Дозвільний не довший за консервативний")
	for i in F.supported_rooms():
		if F.is_slow(i) and not F.slow_tests():
			continue   # дозвільний прогін «Гарматного ядра II» — DUO_SLOW_TESTS=1 або tools/gen_report.gd
		var title := Rooms.title_key(i)
		var c := F.solve_room(i, CONS)
		var p := F.solve_room(i, PERM)
		_check(c.status == PuzzleSolver.STATUS_SOLVED and p.status == PuzzleSolver.STATUS_SOLVED and p.length <= c.length,
				"%s: дозвільно L=%d ≤ консервативно L=%d (%d + %d мс)" % [title, p.length, c.length, c.msec, p.msec])


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
