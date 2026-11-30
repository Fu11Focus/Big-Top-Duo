extends SceneTree
## Ліфт-противага в моделі розв'язувача P5 (docs/design/solver-v2-plan.md, підзадача 2b): осідання (ціль за вагою,
## пасажири, виштовхування, зупинка), «Гарматне ядро II» (розв'язок консервативно з ліфтом, запуском дошкою й кидком; без
## ліфта — ні), фікстури обходів (накачування, противага в «Ядрі II» з нижчою вежею, пробіжка по платформі, що осідає,
## заклинювання шахти, важкий з голови легкого, ящик крізь платформу — модель і Sim), A* = Дейкстра і допустимість евристики на малих картах, детермінізм.

const F := preload("res://tests/solver_fixtures.gd")
const D := preload("res://tests/sim_drive.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
## Бюджет консервативного розв'язку кімнати v2, мс (план, розділ 5).
const TIME_V2_MS := 6000
## Скільки станів малої фікстури перевіряємо на допустимість евристики (точна відстань — окремий пошук з кожного).
const ADMISSIBLE_STATES := 60

var failures := 0
var _cb: PuzzleSolver   # консервативний розв'язок «Ядра II» (рахуємо раз)


func _init() -> void:
	_test_settle()
	_test_cannonball()
	_test_counterweight_hole()
	_test_pump()
	_test_run()
	_test_wedge()
	_test_heavy_on_light()
	_test_push_across()
	_test_astar_equals_dijkstra()
	_test_admissible()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _cannonball_rows() -> PackedStringArray:
	return PackedStringArray(Rooms.LIST[F.room_index("room.cannonball_v2.title")].rows)


## Чи є в шляху розв'язку перехід із прапорцем flag / дія виду kind.
func _path_flags(s: PuzzleSolver) -> int:
	var f := 0
	for step: Array in s.path():
		f |= PuzzleModel.act_flags(step[1])
	return f


# --- Осідання -------------------------------------------------------------------------

func _test_settle() -> void:
	print("\n## Осідання ліфта")
	# Ящик на v, u порожня: v униз, u вгору (зсув −2); ящик їде разом із платформою
	var m := F.model(F.rows(F.LIFT_RUN), CONS)
	var st := m.start_state
	_check(m.lift_offset(st, 0) == -2 and st[PuzzleModel.S_CRATES] == F.cell(m, 10, 6),
			"старт: ящик на v — u угорі (зсув %d), ящик осів з v (%d, %d)" % [m.lift_offset(st, 0),
			m.cx[st[PuzzleModel.S_CRATES]], m.cy[st[PuzzleModel.S_CRATES]]])
	# Важкий став на u угорі: 2 = 2 — рівновага, важкий з'їхав на 2 рядки, F_LIFT
	var s1 := st.duplicate()
	s1[PuzzleModel.S_HEAVY] = F.cell(m, 4, 3)
	var r := m.settle_new(s1, 0)
	_check(r.size() == 1 and m.lift_offset(r[0][0], 0) == 0 and m.cy[r[0][0][PuzzleModel.S_HEAVY]] == 5
			and int(r[0][1]) & PuzzleModel.F_LIFT, "важкий на u угорі: рівновага, важкий на рядку 5, F_LIFT")
	# Хто на шляху платформи вниз — убік; кому нікуди (стіни з обох боків) — ліфт стає на півдорозі
	var w := F.model(F.rows(F.LIFT_WEDGE), CONS)
	var s2 := w.start_state.duplicate()
	s2[PuzzleModel.S_CRATES] = F.cell(w, 4, 7)
	s2[PuzzleModel.S_LIGHT] = F.cell(w, 4, 6)
	s2[PuzzleModel.S_HEAVY] = F.cell(w, 4, 4)
	var r2 := w.settle_new(s2, 0)
	# Виштовхнутий легкий — поза шахтою (лаз ліворуч; осілий стан зводить його до представника області)
	var lc: int = r2[0][0][PuzzleModel.S_LIGHT] if r2.size() == 1 else 0
	_check(r2.size() == 1 and w.lift_offset(r2[0][0], 0) == 1 and w.cx[lc] < 4
			and r2[0][0][PuzzleModel.S_HEAVY] == F.cell(w, 4, 5),
			"важкий на u: легкого виштовхнуто з шахти в лаз, ящик на дні не виштовхнути — ліфт став на зсуві +1 (зсув %d)" % [
			w.lift_offset(r2[0][0], 0) if r2.size() > 0 else 99])
	# Голова важкого під платформою вміщається (брус чверть тайла): під u у рівновазі він стоїть на ящику на дні шахти,
	# голова — у рядку платформи
	var s3 := w.start_state.duplicate()
	s3[PuzzleModel.S_CRATES] = F.cell(w, 4, 7)
	_check(w.lift_offset(s3, 0) == 0 and w.hero_can_stand(s3, PuzzleModel.HEAVY, F.cell(w, 4, 6), w.open_global(s3)),
			"важкий під платформою: голова в рядку платформи не заважає")


# --- «Гарматне ядро II» -------------------------------------------------------------------

func _test_cannonball() -> void:
	print("\n## «Гарматне ядро II»")
	var s := F.solve(_cannonball_rows(), CONS)
	_cb = s
	print("  %s L=%d станів=%d %d мс  %s" % [s.status, s.length, s.states.size(), s.msec, " | ".join(s.describe())])
	var f := _path_flags(s)
	_check(s.status == PuzzleSolver.STATUS_SOLVED, "розв'язна консервативно")
	_check(f & PuzzleModel.F_LIFT and f & PuzzleModel.F_LAUNCH and F.uses_kind(s, PuzzleModel.A_THROW),
			"у шляху ліфт (F_LIFT), запуск дошкою (F_LAUNCH) і кидок")
	_check(s.msec <= TIME_V2_MS, "за %d мс (бюджет %d)" % [s.msec, TIME_V2_MS])
	_check(s.settle_overflows == 0, "осідання сходиться")
	var b := F.solve(_cannonball_rows(), CONS, PuzzleModel.BAN_LIFT)
	_check(b.status == PuzzleSolver.STATUS_UNSOLVABLE, "без ліфта (BAN_LIFT) — не розв'язується (%s)" % b.status)


## Вага на u в стані перед тим, як ящик A (ящик 0) зсунули з v (колонка 16): яка противага тримала його нагорі.
func _counterweight(s: PuzzleSolver) -> int:
	var m := s.model
	var prev := PackedInt32Array()
	for step: Array in s.path():
		var st: PackedInt32Array = step[0]
		if prev.size() > 0 and m.cx[prev[PuzzleModel.S_CRATES]] == 16 and m.cx[st[PuzzleModel.S_CRATES]] != 16 \
				and PuzzleModel.act_kind(step[1]) == PuzzleModel.A_PUSH:
			return m._side_weight(prev, 0, 0, m.lift_offset(prev, 0))
		prev = st
	return -1


## Фікстура 3: у «Ядрі II» противага — важкий разом з ящиком B (4); з нижчою вежею (рівновага v врівень з вежею,
## «з дірою») ящик A нагору підіймає противага рівна йому (2: важкий сам чи ящик B сам).
func _test_counterweight_hole() -> void:
	print("\n## Фікстура: противага в «Ядрі II»")
	var s := _cb
	_check(_counterweight(s) == 4, "фінальна: противага 4 (важкий + ящик B), зараз %d" % _counterweight(s))
	var low := F.set_cells(_cannonball_rows(), [[16, 13, "."], [16, 14, "."], [16, 11, "O"], [16, 12, "v"]])
	var h := F.solve(low, CONS)
	_check(h.status == PuzzleSolver.STATUS_SOLVED and _counterweight(h) == 2,
			"з нижчою вежею: розв'язно з противагою 2 (%s, противага %d): %s" % [h.status, _counterweight(h),
			" | ".join(h.describe())])


# --- Фікстури обходів --------------------------------------------------------------------

## Фікстура 1: накачування стрибками — лише зі старим правилом (lift_air_weight = false) і лише дозвільно.
func _test_pump() -> void:
	print("\n## Фікстура: накачування")
	for air: bool in [true, false]:
		for mode: int in [CONS, PERM]:
			var m := F.model(F.rows(F.LIFT_PUMP), mode)
			m.lift_air_weight = air
			m._clear_caches()
			var s := PuzzleSolver.new(m)
			s.max_states = F.LIMIT
			s.solve()
			var want := not air and mode == PERM
			var ok := (s.status == PuzzleSolver.STATUS_SOLVED) == want
			if want:
				ok = ok and F.uses_kind(s, PuzzleModel.A_LIFT) and _path_flags(s) & PuzzleModel.F_TIGHT
			_check(ok, "lift_air_weight=%s, %s: %s (%s L=%d %s)" % [air, "дозвільно" if mode == PERM else "консервативно",
					"підйом без противаги" if want else "не розв'язується", s.status, s.length, " | ".join(s.describe())])


## Фікстура 4: пробіжка по u, що осідає: дозвільно ширина 2 — встиг, 6 — ні; консервативно — ні.
func _test_run() -> void:
	print("\n## Фікстура: пробіжка по платформі, що осідає")
	var cases := [[F.LIFT_RUN, CONS, false, "ширина 2, консервативно"], [F.LIFT_RUN, PERM, true, "ширина 2, дозвільно"],
			[F.LIFT_RUN_WIDE, PERM, false, "ширина 6, дозвільно"]]
	for c: Array in cases:
		var map: Array[String] = c[0]
		var s := F.solve(F.rows(map), c[1])
		var ok: bool = (s.status == PuzzleSolver.STATUS_SOLVED) == c[2]
		_check(ok, "%s: %s (%s L=%d %s)" % [c[3], "встигає" if c[2] else "не встигає", s.status, s.length,
				" | ".join(s.describe())])
	# Сам перехід: зі старту є «ступив і побіг» (A_LIFT, F_TIGHT) прямо на уступ виходу
	var m := F.model(F.rows(F.LIFT_RUN), PERM)
	var found := false
	for sc: Array in m.successors(m.start_state):
		if PuzzleModel.act_kind(sc[2]) == PuzzleModel.A_LIFT and PuzzleModel.act_flags(sc[2]) & PuzzleModel.F_TIGHT \
				and sc[0][PuzzleModel.S_HEAVY] == F.cell(m, 6, 2):
			found = true
	_check(found, "ширина 2: перехід «ступив і побіг» на уступ (A_LIFT, F_TIGHT)")


## Фікстура 6: ящик на дні шахти під платформою не виштовхнути — ліфт стає на тайл вище, і важкий дістає уступ.
## Лаз замурований — консервативно не розв'язується.
func _test_wedge() -> void:
	print("\n## Фікстура: заклинювання шахти")
	var s := F.solve(F.rows(F.LIFT_WEDGE), CONS)
	var last: PackedInt32Array = s.path()[-1][0] if s.status == PuzzleSolver.STATUS_SOLVED else PackedInt32Array()
	_check(s.status == PuzzleSolver.STATUS_SOLVED and s.model.lift_offset(last, 0) == 1,
			"з лазом: розв'язно, ліфт заклинило на зсуві +1 (%s L=%d %s)" % [s.status, s.length, " | ".join(s.describe())])
	var sealed := F.solve(F.set_cells(F.rows(F.LIFT_WEDGE), [[3, 6, "#"]]), CONS)
	_check(sealed.status == PuzzleSolver.STATUS_UNSOLVABLE, "лаз замурований: не розв'язується (%s)" % sealed.status)


## Фікстура 7: важкий з голови легкого на u угорі — дозвільний клас обходів (F_TIGHT); консервативно — ні.
func _test_heavy_on_light() -> void:
	print("\n## Фікстура: важкий з голови легкого на u")
	var c := F.solve(F.rows(F.LIFT_HEAD), CONS)
	_check(c.status == PuzzleSolver.STATUS_UNSOLVABLE, "консервативно: не розв'язується (%s)" % c.status)
	var p := F.solve(F.rows(F.LIFT_HEAD), PERM)
	_check(p.status == PuzzleSolver.STATUS_SOLVED and F.uses_kind(p, PuzzleModel.A_HEAVY_ON_LIGHT)
			and _path_flags(p) & PuzzleModel.F_LIFT, "дозвільно: важкий з голови легкого на u, ліфт їде (%s L=%d %s)" % [
			p.status, p.length, " | ".join(p.describe())])


# --- Коректність пошуку ----------------------------------------------------------------------

## Малі карти з ліфтом: [назва, рядки, lift_air_weight].
func _small_maps() -> Array:
	return [["LIFT_PUMP", F.rows(F.LIFT_PUMP), true], ["LIFT_PUMP (старе правило)", F.rows(F.LIFT_PUMP), false],
			["LIFT_RUN", F.rows(F.LIFT_RUN), true], ["LIFT_RUN_WIDE", F.rows(F.LIFT_RUN_WIDE), true],
			["LIFT_WEDGE", F.rows(F.LIFT_WEDGE), true], ["LIFT_HEAD", F.rows(F.LIFT_HEAD), true]]


func _model(r: PackedStringArray, mode: int, air: bool) -> PuzzleModel:
	var m := F.model(r, mode)
	if not air:
		m.lift_air_weight = false
		m._clear_caches()
	return m


## Фікстура 8: ящик крізь платформу ліфта не проходить — ні в моделі (обидва режими), ні в Sim. Без ліфта (v — підлога) та
## сама кімната розв'язна, і в Sim ящик доїжджає до важкої плити.
func _test_push_across() -> void:
	print("\n## Фікстура: ящик крізь платформу ліфта")
	for mode: int in [CONS, PERM]:
		var s := F.solve(F.rows(F.LIFT_PUSH_ACROSS), mode)
		_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: крізь v ящик не проходить (%s %s)" % [
				"дозвільно" if mode == PERM else "консервативно", s.status, " | ".join(s.describe())])
		var f := F.solve(F.rows(F.LIFT_PUSH_FLAT), mode)
		_check(f.status == PuzzleSolver.STATUS_SOLVED, "%s: без ліфта розв'язна (%s)" % [
				"дозвільно" if mode == PERM else "консервативно", f.status])
	for flat: bool in [false, true]:
		var w := Sim.new(LevelData.parse(F.rows(F.LIFT_PUSH_FLAT if flat else F.LIFT_PUSH_ACROSS)))
		D.settle(w, 5)
		var h := w.players[Sim.HEAVY]
		var c := w.crates[0]
		D.go(w, h, c.x - h.w / 2 - 1.0, 300)
		# Штовхає, доки ящик не стане над плитою (колонка 9) або не застрягне
		for i in 600:
			if D.cx_tiles(c) >= 9.4:
				break
			w.step([{"move_x": 1.0}, {}])
		D.settle(w, 60)
		if flat:
			_check(w.door_open[0] and absf(D.cx_tiles(c) - 9.5) < 0.6, "Sim, без ліфта: ящик на важкій плиті, двері відчинені")
		else:
			_check(not w.door_open[0] and D.feet_row(c) > 5.5 and D.cx_tiles(c) < 8.0,
					"Sim: ящик осів із v у шахту (x %.1f, низ на рядку %.1f), до плити не доїхав" % [D.cx_tiles(c),
					D.feet_row(c)])


## Евристика — нижня межа, тож A* дає ту саму довжину, що й Дейкстра.
func _test_astar_equals_dijkstra() -> void:
	print("\n## A* = Дейкстра (малі карти з ліфтом)")
	for c: Array in _small_maps():
		for mode: int in [CONS, PERM]:
			var a := PuzzleSolver.new(_model(c[1], mode, c[2]))
			a.max_states = F.LIMIT
			a.solve()
			var d := PuzzleSolver.new(_model(c[1], mode, c[2]))
			d.max_states = F.LIMIT
			d.solve(true, false)
			_check(a.status == d.status and a.length == d.length, "%s (%s): A* %s L=%d, Дейкстра %s L=%d" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", a.status, a.length, d.status, d.length])


## Допустимість: на кожному досяжному стані малої карти h не більша за точну відстань до цілі (пошук Дейкстри з нього).
func _test_admissible() -> void:
	print("\n## Допустимість евристики (малі карти з ліфтом)")
	for c: Array in _small_maps():
		for mode: int in [CONS, PERM]:
			var m := _model(c[1], mode, c[2])
			var all := PuzzleSolver.new(m)
			all.max_states = F.LIMIT
			all.solve(false, false)
			var bad := 0
			var n := 0
			for st in all.states.slice(0, ADMISSIBLE_STATES):
				var x := PuzzleSolver.new(m)
				x.max_states = F.LIMIT
				x.start = st
				x.solve(true, false)
				var h := m.heuristic(st)
				if x.status == PuzzleSolver.STATUS_SOLVED:
					n += 1
					if h > x.length:
						bad += 1
				elif x.status == PuzzleSolver.STATUS_UNSOLVABLE and h < PuzzleModel.H_INF:
					n += 1
			_check(bad == 0, "%s (%s): h ≤ точної відстані на %d станах (порушень %d)" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", n, bad])


# --- Детермінізм ---------------------------------------------------------------------------

## Той самий пошук двічі — той самий розв'язок; перемикання lift_air_weight туди й назад (зі скиданням кешів) не
## змінює результату.
func _test_determinism() -> void:
	print("\n## Детермінізм")
	var a := _cb
	var m := F.model(_cannonball_rows(), CONS)
	m.lift_air_weight = false
	m._clear_caches()
	var x := PuzzleSolver.new(m)
	x.max_states = F.LIMIT
	x.solve()
	m.lift_air_weight = true
	m._clear_caches()
	var y := PuzzleSolver.new(m)
	y.max_states = F.LIMIT
	y.solve()
	_check(x.describe() == a.describe() and x.states.size() == a.states.size(),
			"«Ядро II»: інша модель (lift_air_weight = false) — той самий розв'язок і станів %d (було %d)" % [
			x.states.size(), a.states.size()])
	_check(y.describe() == a.describe() and y.states.size() == a.states.size(),
			"«Ядро II»: після lift_air_weight false → true той самий розв'язок і станів %d (було %d)" % [y.states.size(),
			a.states.size()])
	var p := F.model(F.rows(F.LIFT_PUMP), PERM)
	var res: Array = []
	for air: bool in [true, false, true, false]:
		p.lift_air_weight = air
		p._clear_caches()
		var s := PuzzleSolver.new(p)
		s.max_states = F.LIMIT
		s.solve()
		res.append([s.status, s.length, s.states.size(), s.describe()])
	_check(res[0] == res[2] and res[1] == res[3] and res[0] != res[1],
			"накачування: перемикання туди й назад дає ті самі результати (%s / %s)" % [res[0][0], res[1][0]])


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
