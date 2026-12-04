extends SceneTree
## «Еквілібристи» (room.equilibrists.title) — третя ручна складна кімната (ADR-0013): вага як ресурс. Ліфт-терези піднімає
## важкого лише з ящиком І легким на противазі (3 > 2), ящик спершу тримає двері A на важкій плиті e, ліфт «кличе» легкий
## своєю вагою, натягувач провалюється крізь крихку полицю в камеру T, лише натиснувши важку плиту f «на один раз» (двері B
## у лазі легкого). Перевіряє: розмір і компактність; розв'язувач (консервативно й дозвільно) розв'язує, і в розв'язку ящик
## спершу на e, потім на u, легкий кличе ліфт раніше, ніж на v стає важкий, а важкий їде вгору, лише поки легкий стоїть на
## ящику на u; метрика — «складна», бал не нижчий за «Живий ключ»; нокаути (без ліфта, натягу, поштовху, без ящика, без
## e чи f, із полицею-стіною — не розв'язується); пастки (tests/room_traps.gd): ящик одразу на ліфт і злам полиці до f, а
## також «легкий поїхав першим» (ящик на u, важкий унизу не на v — у повному графі станів кінця немає); розв'язок,
## перекладений у ввід Sim (tests/pool_sim.gd), завершує кімнату разом із зіркою; обходи в Sim: важкий не сідає на
## порожню v у рівновазі, з рівноваги не дістає R, у камеру T знизу не потрапляє й з камери на R не вибирається; легкий без
## дверей B на R не потрапляє, до зірки без каната (зокрема ривком і ударом пузом з R) не долітає; упавши з каната, легкий
## ямою, над дверима A й лазом повертається на R. Повний перебір обходів — з DUO_SLOW_TESTS=1, без нього — прорідженою сіткою.

const F := preload("res://tests/solver_fixtures.gd")
const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")
const TR := preload("res://tests/room_traps.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const TITLE := "room.equilibrists.title"
const T := LevelData.TILE
const IDLE := {}

## Межі кадру (ADR-0013, графовий генератор): кімната не вища за 20 рядків, бажано не ширша за 40.
const MAX_ROWS := 20
const MAX_COLS := 40
## Нижня межа балу метрики: рівень «Живого ключа» (15) — і не нижче за нього (перевірка нижче).
const MIN_SCORE := 15.0
## Скільки пасток (хибних правдоподібних ходів із втратою ≥ 2 або нерозв'язних, room_traps.gd) щонайменше має бути.
const MIN_TRAPS := 2

## Геометрія карти (колонки й рядки), на яку спираються перевірки.
const CRATE := Vector2i(27, 8)        # рідна клітинка ящика на уступі Lc
const PLATE_E := Vector2i(28, 8)      # важка плита e (двері A) на краю Lc, урівень з верхом u
const U_X := 29                       # перша колонка платформи u (2 завширшки)
const U_TOP := 9                      # рядок платформи u нагорі (урівень з Lc)
const V_X := 16                       # перша колонка платформи v
const V_EQ := 8                       # рядок платформи v у рівновазі (3 над підлогою ями)
const V_TOP := 6                      # рядок платформи v нагорі (2 нижче за R)
const R_TOP := 4                      # рядок верху уступу R (рядок героя на R — 3)
const R_X := 18                       # перша колонка уступу R
const PLATE_F := Vector2i(21, 3)      # важка плита f «на один раз» (двері B) за тріщинами
const SHELF := Vector2i(20, 4)        # крихка полиця (1 завширшки) над камерою T
const CHAMBER_TOP := 7                # рядок підлоги камери з зоною T (рядок героя — 6)
const CHUTE_X := 21                   # колонка жолоба з камери в прохід
const FLOOR := 11                     # рядок підлоги ями й проходу (рядок героя — 10)
const A_X := 22                       # колонка дверей A (1 заввишки; над ними щілина для легкого)
const TUNNEL_END := Vector2i(22, 5)   # кінець лазу за дверима B (звідти легкий вистрибує на R)
const STAR := Vector2i(1, 3)
const ROPE_X1 := 17                   # остання колонка каната (біля R)
const PIT := Vector2i(10, 10)         # клітинка в ямі під канатом
const M_RIGHT := Vector2i(23, 10)     # клітинка старту праворуч від дверей A

var failures := 0
var slow := false


func _init() -> void:
	slow = F.slow_tests()
	_test_structure()
	_test_solver()
	_test_metric()
	_test_knockouts()
	_test_traps()
	_test_light_rides_first()
	_test_sim_solution()
	_test_heavy_cannot_board_eq()
	_test_heavy_needs_top()
	_test_chamber_needs_shelf()
	_test_chamber_no_way_back()
	_test_r_needs_b()
	_test_star_needs_rope()
	_test_rope_from_r()
	_test_light_fallback()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Карта ------------------------------------------------------------------------

func _room() -> int:
	return F.room_index(TITLE)


func _rows() -> PackedStringArray:
	return PackedStringArray(Rooms.LIST[_room()].rows)


func _latch() -> Array:
	return Rooms.LIST[_room()].get("latch", [])


func _with_cells(rows: PackedStringArray, cells: Array) -> PackedStringArray:
	return F.set_cells(rows, cells)


func _test_structure() -> void:
	print("\n## Карта")
	var i := _room()
	_check(i >= 0, "кімната є в Rooms.LIST")
	var rows := _rows()
	var lvl := LevelData.parse(rows, _latch())
	_check(lvl.errors.is_empty(), "розбирається без помилок %s" % [lvl.errors])
	_check(rows.size() <= MAX_ROWS and rows[0].length() <= MAX_COLS, "розмір %d×%d ≤ %d×%d" % [rows[0].length(),
			rows.size(), MAX_COLS, MAX_ROWS])
	var dx := GraphGenerator.max_link_dx(rows)
	_check(dx <= GraphGenerator.MAX_LINK_DX, "плита ↔ двері, канат ↔ T, u ↔ v не далі за %d тайлів (найдалі %d)" % [
			GraphGenerator.MAX_LINK_DX, dx])
	_check(lvl.stars.size() == 1 and lvl.crate_cells.size() == 1, "одна зірка й один ящик (на дві ролі)")
	_check(lvl.lifts.size() == 1 and lvl.ropes.size() == 1 and lvl.fragiles.size() == 1,
			"по одному ліфту, канату й крихкій полиці")
	var heavy := 0
	for p: Dictionary in lvl.plates:
		if p.get("heavy", false):
			heavy += 1
	_check(lvl.plates.size() == 2 and heavy == 2, "дві важкі плити (e — двері A, f — двері B)")
	_check(_latch() == ["b"], "плита f «на один раз» (latch b)")


# --- Розв'язувач ----------------------------------------------------------------------

func _solve(rows: PackedStringArray, mode: int, ban := 0) -> PuzzleSolver:
	return F.solve(rows, mode, ban, _latch())


func _test_solver() -> void:
	print("\n## Розв'язувач")
	for mode: int in [CONS, PERM]:
		var s := _solve(_rows(), mode)
		var name := "дозвільно" if mode == PERM else "консервативно"
		print("  %s: %s L=%d %d мс  %s" % [name, s.status, s.length, s.msec, " | ".join(s.describe())])
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length >= 5, "%s розв'язна, ціна %d ≥ 5" % [name, s.length])
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		_check(F.uses_kind(s, PuzzleModel.A_GRIP) and F.uses_kind(s, PuzzleModel.A_BREAK),
				"%s: важкий провалюється крізь полицю й натягує канат" % name)
		_check(_crate_roles(s), "%s: ящик спершу на плиті e, потім на платформі u" % name)
		_check(_light_calls_lift(s), "%s: легкий кличе ліфт (стоїть на v раніше, ніж туди стає важкий)" % name)
		_check(_weight_three(s), "%s: важкий їде на v угору, лише поки легкий стоїть на ящику на u (3 > 2)" % name)


func _on_u(m: PuzzleModel, c: int) -> bool:
	return c >= 0 and m.cx[c] >= U_X and m.cx[c] <= U_X + 1 and m.cy[c] >= U_TOP - 1


func _on_v(m: PuzzleModel, c: int) -> bool:
	return c >= 0 and m.cx[c] >= V_X and m.cx[c] <= V_X + 1 and m.cy[c] < FLOOR - 1


## Ящик у розв'язку побував на e, а потім на u — саме в такому порядку.
func _crate_roles(s: PuzzleSolver) -> bool:
	var m := s.model
	var k := 0
	for step: Array in s.path():
		var c: int = (step[0] as PackedInt32Array)[PuzzleModel.S_CRATES]
		if k == 0 and c >= 0 and Vector2i(m.cx[c], m.cy[c]) == PLATE_E:
			k = 1
		elif k == 1 and _on_u(m, c):
			return true
	return false


## Перший стан, де важкий на v, іде після стану, де на v стоїть легкий (а важкий — ні).
func _light_calls_lift(s: PuzzleSolver) -> bool:
	var m := s.model
	var called := false
	for step: Array in s.path():
		var st: PackedInt32Array = step[0]
		if _on_v(m, st[Sim.HEAVY]):
			return called
		if _on_v(m, st[Sim.LIGHT]):
			called = true
	return false


## Є крок, після якого важкий на v вище за рівновагу, а легкий стоїть на ящику на u.
func _weight_three(s: PuzzleSolver) -> bool:
	var m := s.model
	for step: Array in s.path():
		var st: PackedInt32Array = step[0]
		var c := st[PuzzleModel.S_CRATES]
		var h := st[Sim.HEAVY]
		if _on_u(m, c) and st[Sim.LIGHT] == c - m.W and _on_v(m, h) and m.cy[h] < V_EQ - 1:
			return true
	return false


func _test_metric() -> void:
	print("\n## Метрика")
	var s := _solve(_rows(), CONS)
	if s.status != PuzzleSolver.STATUS_SOLVED:
		_check(false, "метрика: кімната не розв'язана")
		return
	var pm := PuzzleMetrics.compute(s)
	print("  ", pm.summary())
	_check(pm.hard, "складна за жорсткими умовами (L ≥ %d, X ≥ %d, CA ≥ %d): %s" % [PuzzleMetrics.HARD_MIN_STEPS,
			PuzzleMetrics.HARD_MIN_CROSS, PuzzleMetrics.HARD_MIN_APART, pm.hard_missing])
	for p: String in ["lift0", "rope0", "shelf0", "heavy_plateA", "heavy_plateB"]:
		_check(pm.props.has(p), "поріг ваги %s працює в розв'язку (%s)" % [p, pm.props])
	var lk := F.solve_room(F.room_index("room.living_key.title"), CONS)
	var lm := PuzzleMetrics.compute(lk, false)
	_check(pm.score >= MIN_SCORE and pm.score >= lm.score, "бал %.1f ≥ %.1f і не нижчий за «Живий ключ» (%.1f)" % [
			pm.score, MIN_SCORE, lm.score])


func _test_knockouts() -> void:
	print("\n## Нокаути")
	var rows := _rows()
	var cases := [
		["без ліфта", rows, PuzzleModel.BAN_LIFT],
		["без натягу каната", rows, PuzzleModel.BAN_GRIP],
		["без поштовху ящика", rows, PuzzleModel.BAN_PUSH],
		["без ящика", _with_cells(rows, [[CRATE.x, CRATE.y, "."]]), 0],
		["без важкої плити e", _with_cells(rows, [[PLATE_E.x, PLATE_E.y, "."]]), 0],
		["без важкої плити f", _with_cells(rows, [[PLATE_F.x, PLATE_F.y, "."]]), 0],
		["крихка полиця — стіна", _with_cells(rows, [[SHELF.x, SHELF.y, "#"]]), 0],
	]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var s := _solve(c[1], mode, c[2])
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s (%s) — не розв'язується (%s)" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", s.status])


## Оцінка пасток (room_traps.gd). Задумані пастки мають бути серед знайдених: ящик одразу далі з e на ліфт (u з ящиком у
## колодязі, v нагорі — важкому вже не сісти) і злам полиці до плити f (двері B зачинені назавжди) — обидві нерозв'язні.
func _test_traps() -> void:
	print("\n## Пастки рішення")
	var rep: TR.Report = TR.analyze(_rows(), _latch())
	print("  «Еквілібристи», втрата ≥ %d: %s" % [TR.LOSS_MIN, rep.summary()])
	for t in rep.traps:
		print("    ", t)
	_check(rep.ok, "повний обхід станів вміщається (%s)" % rep.why)
	_check(rep.traps.size() >= MIN_TRAPS, "пасток із втратою ≥ %d: %d ≥ %d" % [TR.LOSS_MIN, rep.traps.size(), MIN_TRAPS])
	var lift_early := false
	var break_early := false
	for t in rep.traps:
		if t.begins_with("push(H,ящик0)→(%d,%d)" % [U_X, CRATE.y]) and t.contains("нерозв'язно"):
			lift_early = true
		if t.begins_with("break(H)") and t.contains("полиця зламана") and t.contains("нерозв'язно"):
			break_early = true
	_check(lift_early, "пастка: ящик з e одразу на ліфт, поки важкий не на v — нерозв'язно")
	_check(break_early, "пастка: провалитися в камеру T, не натиснувши f — нерозв'язно")


## «Легкий легший — хай їде»: щойно ящик на u, а важкий унизу й не на v, кінця немає (у повному графі станів моделі; оцінка
## пасток цієї пастки не бачить — немає видимого прогресу). І такий стан досяжний.
func _test_light_rides_first() -> void:
	print("\n## Пастка «легкий поїхав першим»")
	var m := PuzzleModel.new(LevelData.parse(_rows(), _latch()), CONS, true, 0)
	var s := PuzzleSolver.new(m)
	s.max_states = TR.LIMIT
	s.keep_graph = true
	s.solve(false)
	var d := TR._dist_to_goal(s)
	var found := 0
	var alive := 0
	for id in s.states.size():
		var st: PackedInt32Array = s.states[id]
		var h := st[Sim.HEAVY]
		if not _on_u(m, st[PuzzleModel.S_CRATES]) or h < 0 or m.cy[h] < CHAMBER_TOP or _on_v(m, h):
			continue
		found += 1
		if d[id] < TR.INF:
			alive += 1
	_check(found > 0 and alive == 0, "ящик на u, важкий унизу не на v: станів %d, з них з розв'язком %d" % [found, alive])


# --- Sim ------------------------------------------------------------------------------

## Розв'язок у Sim (pool_sim): кроки консервативного розв'язку, потім фініш. Два місця pool_sim не вміє сам: легкий кличе
## ліфт (застрибнути з ями на v у рівновазі, а не пролізти під нею) і йде на R лазом (застрибнути в лаз з Lc) — для них
## свої кроки (_call_lift, _to_r).
func _play(rows: PackedStringArray) -> PS.Result:
	var res := PS.Result.new()
	var m := PuzzleModel.new(LevelData.parse(rows, _latch()), CONS, true, 0)
	var s := PuzzleSolver.new(m)
	s.solve()
	res.status = s.status
	if s.status != PuzzleSolver.STATUS_SOLVED:
		res.failed_what = "розв'язувач: %s" % s.status
		return res
	var run := PS.Run.new(rows, _latch())
	run.settle(5)
	var path := s.path()
	for i in range(1, path.size()):
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		var kind := PuzzleModel.act_kind(a)
		var d := PuzzleModel.act_dest(a)
		var light := PuzzleModel.act_actor(a) == Sim.LIGHT and kind in [PuzzleModel.A_MOVE, PuzzleModel.A_STAR]
		res.steps += 1
		var why := ""
		if light and _on_v(m, d) and not _on_v(m, st[Sim.HEAVY]):
			why = _call_lift(run)
		elif light and m.cy[d] <= R_TOP - 1 and PS.cell_of(run.w.players[Sim.LIGHT]).y > TUNNEL_END.y:
			why = _to_r(run)
			if why == "":
				why = PS._do(run, m, pre, st, a)
		else:
			why = PS._do(run, m, pre, st, a)
		if why != "":
			res.failed_at = i
			res.failed_what = "крок %d %s: %s" % [i, PS._act_text(m, a), why]
			break
		PS._compare(run, m, st, i, a, res.notes)
	if res.failed_at < 0:
		var why := PS._finish(run)
		if why != "":
			res.failed_what = "вихід: %s" % why
	res.ok = run.w.completed
	res.log = run.log
	res.ticks = run.log.size()
	return res


## Легкий кличе ліфт: з ями біля шахти стрибає на v у рівновазі й чекає, поки вона опуститься.
func _call_lift(run: PS.Run) -> String:
	if not PS.walk(run, Sim.LIGHT, Vector2i(V_X - 1, FLOOR - 1)):
		return "легкий не дійшов до шахти, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])
	var l := run.w.players[Sim.LIGHT]
	for t in 90:
		run.step([IDLE, {"move_x": 1.0 if t > 2 else 0.0, "jump": t < 20}])
		if t > 10 and l.on_ground and l.lift_stand >= 0:
			break
	run.settle(120)
	return "" if l.lift_stand >= 0 else "легкий не застрибнув на v, стоїть у %s" % PS.cell_of(l)


## Легкий з будь-якого місця праворуч іде на R: на Lc, стрибок у лаз (на підйомі — ліворуч), крізь двері B до кінця лазу
## і вистрибує на R біля плити f.
func _to_r(run: PS.Run) -> String:
	for sx: int in [CRATE.x + 1, CRATE.x, CRATE.x + 2]:
		for turn: int in [6, 8, 10, 4, 12, 14, 16]:
			var f := run.fork()
			if not PS.walk(f, Sim.LIGHT, Vector2i(sx, CRATE.y)):
				continue
			var l := f.w.players[Sim.LIGHT]
			for t in 90:
				f.step([IDLE, {"jump": t < 25, "move_x": -1.0 if t >= turn else 0.0}])
				if t > 10 and l.on_ground:
					break
			if PS.cell_of(l).y != TUNNEL_END.y or not l.on_ground:
				continue
			if PS.walk(f, Sim.LIGHT, TUNNEL_END) and PS.walk(f, Sim.LIGHT, PLATE_F):
				run.w = f.w
				run.log = f.log
				return ""
	return "легкий не пройшов лазом на R, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])


func _test_sim_solution() -> void:
	print("\n## Розв'язок у Sim")
	var res := _play(_rows())
	print("  кроків розв'язку %d, кадрів Sim %d (%.1f с гри)" % [res.steps, res.ticks, res.ticks * Sim.STEP])
	for n in res.notes:
		print("    ", n)
	_check(res.ok, "розв'язок завершує кімнату в Sim (зірка й обоє у виході) %s" % res.failed_what)
	_check(res.ok and PS.replay_completes(_rows(), _latch(), res.log), "повтор журналу вводу завершує кімнату (детермінізм)")


func _place(p: Sim.Body, cx: float, bottom: float) -> void:
	p.x = cx - p.w / 2
	p.y = bottom - p.h - 0.5
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


func _world() -> Sim:
	return Sim.new(LevelData.parse(_rows(), _latch()))


func _settle(w: Sim, n: int) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Важкий не сідає на порожню v у рівновазі (3 над підлогою): стрибки з ями й з проходу. Позитивний контроль: легкий із ями
## застрибує й v під ним опускається.
func _test_heavy_cannot_board_eq() -> void:
	var hit := ""
	var tries := 0
	var js: Array = range(0, 12) if slow else [0, 3, 6]
	var mvs: Array = range(0, 16, 2) if slow else [0, 4, 8]
	for sx: float in [V_X - 1.5, V_X - 0.5, V_X + 2.5, V_X + 3.5]:
		var dir := 1.0 if sx < V_X else -1.0
		for j: int in js:
			for mv: int in mvs:
				tries += 1
				var w := _world()
				var h := w.players[Sim.HEAVY]
				_place(h, sx * T, FLOOR * T)
				_place(w.players[Sim.LIGHT], 6.5 * T, FLOOR * T)
				_settle(w, 6)
				for i in 120:
					w.step([{"jump": i >= j and i < j + 20, "move_x": dir if i >= mv else 0.0}, IDLE])
					if h.lift_stand >= 0:
						hit = "старт %.1f, стрибок %d, рух %d" % [sx, j, mv]
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "важкий не сідає на порожню v у рівновазі (%d спроб) %s" % [tries, hit])
	var run := PS.Run.new(_rows(), _latch())
	_check(_call_lift(run) == "" and run.w.lift_offset[0] < 0.0, "легкий із ями застрибує на v, і вона під ним опускається")


## Важкий на v у рівновазі (ящик на u) R не дістає: стрибки з будь-якою затримкою й рухом. Позитивний контроль: коли на ящик
## стає ще й легкий, v вгорі, і важкий стрибає на R.
func _test_heavy_needs_top() -> void:
	var hit := ""
	var tries := 0
	for sx: float in [V_X + 0.5, V_X + 1.0, V_X + 1.5]:
		for j: int in (range(0, 20) if slow else [0, 4, 8, 12]):
			for mv: int in (range(0, 20, 2) if slow else [0, 4, 8]):
				tries += 1
				var w := _balanced(sx, false)
				if w == null:
					_check(false, "не вдалося зрівноважити ліфт (важкий на v, ящик на u)")
					return
				var h := w.players[Sim.HEAVY]
				for i in 120:
					w.step([{"jump": i >= j and i < j + 20, "move_x": 1.0 if i >= mv else 0.0}, IDLE])
					if h.on_ground and absf(h.bottom() - R_TOP * T) < 1.0 and h.x >= R_X * T - 0.5:
						hit = "старт %.1f, стрибок %d, рух %d" % [sx, j, mv]
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "важкий з v у рівновазі не дістає R (%d спроб) %s" % [tries, hit])
	var ok := false
	for j: int in [0, 4, 8]:
		var w := _balanced(V_X + 1.0, true)
		if w == null:
			break
		var h := w.players[Sim.HEAVY]
		for i in 120:
			w.step([{"jump": i >= j and i < j + 20, "move_x": 1.0}, IDLE])
			if h.on_ground and absf(h.bottom() - R_TOP * T) < 1.0:
				ok = true
				break
		if ok:
			break
	_check(ok, "легкий на ящику на u — v вгорі, і важкий стрибає з неї на R")


## Важкий на v (опущеній), ящик на u — ліфт у рівновазі; light_on_crate — ще й легкий на ящику (v нагорі). null — не вийшло.
func _balanced(sx: float, light_on_crate: bool) -> Sim:
	var w := _world()
	var h := w.players[Sim.HEAVY]
	var l := w.players[Sim.LIGHT]
	_place(l, 6.5 * T, FLOOR * T)
	_place(h, sx * T, V_EQ * T)
	_settle(w, 90)
	_place(w.crates[0], (U_X + 0.5) * T, U_TOP * T)
	_settle(w, 90)
	if light_on_crate:
		var c := w.crates[0]
		_place(l, (U_X + 0.5) * T, c.y)
		_settle(w, 120)
	var want := float(LevelData.LIFT_REACH) * T if light_on_crate else 0.0
	if h.lift_stand < 0 or absf(w.lift_offset[0] - want) > 0.5:
		return null
	return w


## У камеру T (підлога на рядку CHAMBER_TOP) важкий знизу не потрапляє: з проходу жолобом — ні сам, ні з голови легкого,
## ні з ящика (перебір room_bypass на дзеркальній карті: жолоб ліворуч від камери).
func _test_chamber_needs_shelf() -> void:
	var mir := GraphGenerator.mirror_rows(_rows())
	var w := mir[0].length()
	# Дзеркальна камера: колонки підлоги камери праворуч від жолоба
	var x_min := (w - 1 - (CHUTE_X - 1)) * T
	var kinds: Array = RB.HEAVY_KINDS + RB.CRATE_HEAVY_KINDS
	var found: String = RB.heavy_ledge({"rows": mir, "latch": _latch()}, CHAMBER_TOP * T, x_min, kinds)
	_check(found == "", "у камеру T важкий знизу не потрапляє %s" % found)


## Із камери T (полицю зламано) важкий на R не вибирається: стрибки з будь-якої точки камери праворуч, до кінця лазу.
func _test_chamber_no_way_back() -> void:
	var rows := _with_cells(_rows(), [[SHELF.x, SHELF.y, "."]])
	var hit := ""
	var tries := 0
	for sx: float in [19.5, 19.8, 20.2, 20.5]:
		for j: int in (range(0, 12) if slow else [0, 2, 5, 8]):
			for mv: int in (range(0, 14) if slow else [0, 3, 6, 10]):
				tries += 1
				var w := Sim.new(LevelData.parse(rows, _latch()))
				var h := w.players[Sim.HEAVY]
				_place(h, sx * T, CHAMBER_TOP * T)
				_place(w.players[Sim.LIGHT], 6.5 * T, FLOOR * T)
				_settle(w, 6)
				for i in 120:
					w.step([{"jump": i >= j and i < j + 20, "move_x": 1.0 if i >= mv else 0.0}, IDLE])
					if h.on_ground and h.bottom() <= (TUNNEL_END.y + 1) * T + 0.5:
						hit = "старт %.1f, стрибок %d, рух %d → %s" % [sx, j, mv, PS.cell_of(h)]
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "із камери T важкий не вибирається ні на R, ні в кінець лазу (%d спроб) %s" % [tries, hit])


## Без дверей B (плиту f не натиснуто) легкому R не торкнутися: з усіх підлог (яма, прохід, старт, Lc, колодязь u) — сам,
## пірамідою, ударом пузом, з ящика.
func _test_r_needs_b() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	var found: String = RB.light_cell({"rows": _rows(), "latch": _latch()}, PLATE_F, kinds)
	_check(found == "", "без дверей B легкий R не дістає %s" % found)


## Зірка — лише канатом: з підлог під нею (яма, прохід) не дістати. Пропускаємо точки, де «найнижча підлога» — сам уступ
## зірки чи коридор каната.
func _test_star_needs_rope() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	var skip := func(_cx: float, g: float) -> bool: return g <= R_TOP * T + 0.5
	var found: String = RB.light_cell({"rows": _rows(), "latch": _latch()}, STAR, kinds, skip)
	_check(found == "", "зірку без каната з підлоги не дістати %s" % found)


## З R до зірки без натягу не долетіти: легкий біжить на провислий канат зі стрибком і ривком; важкий на R б'є легкого пузом
## уздовж каната (з землі й з голови). Канат 15 тайлів у коридорі заввишки 1.
func _test_rope_from_r() -> void:
	var tries := 0
	var hit := ""
	var best := 99.0
	var js: Array = range(-1, 25) if slow else [-1, 0, 3, 6, 9, 12]
	var ds: Array = range(-1, 40) if slow else range(-1, 40, 3)
	for sx: float in [18.5, 19.5, 21.5]:
		for j: int in js:
			for d: int in ds:
				tries += 1
				var w := _world()
				var light := w.players[Sim.LIGHT]
				_place(light, sx * T, R_TOP * T)
				_place(w.players[Sim.HEAVY], 6.5 * T, FLOOR * T)
				_settle(w, 4)
				var air := -1
				for i in 240:
					if air >= 0:
						air += 1
					elif not light.on_ground:
						air = 0
					w.step([IDLE, {"move_x": -1.0, "jump": j >= 0 and i >= j, "dash": air == d}])
					if light.bottom() <= R_TOP * T + 0.5:
						best = minf(best, light.x / T)
					if w.star_taken[0]:
						hit = "ривок: старт %.1f, стрибок %d, ривок %d" % [sx, j, d]
						break
					if light.bottom() > (R_TOP + 1) * T:
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	# Удар пузом з R: легкий перед важким (на землі чи на голові), удар у бік зірки, легкий кермує й робить ривок
	for head: bool in [false, true]:
		for hx: float in [19.5, 20.0, 21.5]:
			for d: int in ([-1] + (range(0, 40) if slow else range(0, 40, 4))):
				if hit != "":
					break
				tries += 1
				var w := _world()
				var h := w.players[Sim.HEAVY]
				var light := w.players[Sim.LIGHT]
				if head:
					_place(h, hx * T, R_TOP * T)
					_settle(w, 2)
					_place(light, hx * T, h.y)
				else:
					_place(light, (hx - 0.8) * T, R_TOP * T)
					_place(h, hx * T, R_TOP * T)
				_settle(w, 6)
				h.facing = -1
				var air := 0
				var gone := false
				for i in 240:
					var lin := {"move_x": -1.0 if gone else 0.0, "dash": gone and air == d}
					if gone:
						air += 1
					w.step([{"bump": i == 0}, lin])
					gone = gone or light.launched
					if w.star_taken[0]:
						hit = "удар пузом (%s), важкий %.1f, ривок %d" % ["з голови" if head else "з землі", hx, d]
						break
					if gone and light.on_ground:
						break
	_check(hit == "", "з R до зірки без натягу не долетіти (%d спроб, найдалі ліворуч %.2f) %s" % [tries, best, hit])


## Упав із каната: важкий у камері, f натиснута раніше (двері B відчинені назавжди), ящик уже в колодязі u (двері A
## зачинені). Легкий з ями над дверима A, через старт і лаз знову на R. Відгалуження pool_sim повторюють журнал вводу на
## карті, тож стан задано картою: двері B й плиту f прибрано (відчинено), ящика на Lc немає, легкий стартує в ямі.
## Позитивна перевірка latch — окремо: важкий, що зійшов з f, лишає B відчиненими.
func _test_light_fallback() -> void:
	var w := _world()
	_place(w.players[Sim.HEAVY], (PLATE_F.x + 0.5) * T, R_TOP * T)
	_settle(w, 30)
	_place(w.players[Sim.HEAVY], 6.5 * T, FLOOR * T)
	_settle(w, 30)
	var fi := -1
	for i in w.level.plates.size():
		if w.level.plates[i].cell == PLATE_F:
			fi = i
	var bi := -1
	for i in w.level.doors.size():
		if int(w.level.doors[i].letter) == 1:
			bi = i
	_check(fi >= 0 and w.plate_latched[fi] and bi >= 0 and w.door_open[bi],
			"плита f «на один раз»: важкий зійшов — двері B відчинені")
	var b: Dictionary = w.level.doors[bi] if bi >= 0 else {}
	var cells := [[CRATE.x, CRATE.y, "."], [PLATE_F.x, PLATE_F.y, "."], [PIT.x, PIT.y, "2"], [6, FLOOR - 1, "1"]]
	for y in range(int(b.get("y0", 0)), int(b.get("y0", 0)) + int(b.get("h", 0))):
		cells.append([int(b.x), y, "."])
	var rows := _with_cells(_rows(), cells)
	for c: Vector2i in [Vector2i(24, 10), Vector2i(25, 10)]:
		rows = _with_cells(rows, [[c.x, c.y, "."]])
	var run := PS.Run.new(rows, _latch())
	run.settle(5)
	var why := ""
	if not PS.walk(run, Sim.LIGHT, M_RIGHT):
		why = "легкий не вийшов з ями над дверима A, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])
	else:
		why = _to_r(run)
	_check(why == "", "упавши з каната, легкий ямою, над дверима A й лазом повертається на R %s" % why)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
