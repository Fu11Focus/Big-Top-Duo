extends SceneTree
## «Живий ключ» (room.living_key.title) — перша ручна складна кімната (ADR-0013): дефіцит тримачів, партнер стає
## предметом. Перевіряє: розмір і компактність під спільну камеру; розв'язувач (консервативно й дозвільно) розв'язує,
## і в розв'язку легкий, закинутий кидком на колосники, тримає плиту a, поки важкий проходить двері A; метрика —
## «складна» й вища за «Гарматне ядро II»; нокаути (без кидка, поштовху, натягу, без будь-якого з ящиків, із запечатаною
## ямою — не розв'язується); розв'язок, перекладений у ввід Sim (tests/pool_sim.gd), завершує кімнату разом із зіркою;
## обходи в Sim: канат ривком (з колосників і зі сходинки в траншеї), колосники без кидка, полиці T і K без ящика,
## зірка без каната, кидок одразу за канат. Повний перебір обходів — з DUO_SLOW_TESTS=1, без нього — прорідженою сіткою.

const F := preload("res://tests/solver_fixtures.gd")
const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const TITLE := "room.living_key.title"
const T := LevelData.TILE
const IDLE := {}
const HOLD := {"action": true}

## Межі кадру (ADR-0013, графовий генератор): кімната не вища за 20 рядків, бажано не ширша за 40.
const MAX_ROWS := 20
const MAX_COLS := 40
## Нижня межа балу метрики: помітно вище за середній бал пулу G (12.4).
const MIN_SCORE := 14.0

## Геометрія карти (колонки й рядки), на яку спираються перевірки.
const PLATE_A := Vector2i(9, 5)      # плита a на колосниках
const DOOR_A_X := 11                 # колонка дверей A (вхід у тунель)
const CATWALK_TOP := 6               # рядок верху колосників і каната (h9)
const R_X := 20                      # перша колонка уступу R за канатом
const STAR := Vector2i(21, 5)
const STEP_X := 11                   # сходинка h6 у траншеї (повернення на колосники)
const STEP_TOP := 9
const S_FLOOR := 15                  # рядок підлоги старту (верх)
const K_SHELF := Vector2i(5, 12)     # ліва колонка й рядок верху K-полиці (h3)
const T_SHELF := Vector2i(23, 12)    # ліва колонка й рядок верху полиці з T (h3)
const CRATE_1 := Vector2i(2, 14)     # рідна клітинка ящика біля K-полиці
const CRATE_2 := Vector2i(10, 14)    # рідна клітинка ящика перед дверима A
const SHELF := Vector2i(31, 15)      # крихка полиця над ямою з плитою f

var failures := 0
var slow := false


func _init() -> void:
	slow = F.slow_tests()
	_test_structure()
	_test_solver()
	_test_metric()
	_test_knockouts()
	_test_sim_solution()
	_test_rope_dash()
	_test_trench_step()
	_test_catwalk_needs_throw()
	_test_shelves_need_crate()
	_test_star_needs_rope()
	_test_throw_not_past_rope()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Карта ------------------------------------------------------------------------

func _room() -> int:
	return F.room_index(TITLE)


func _rows() -> PackedStringArray:
	return PackedStringArray(Rooms.LIST[_room()].rows)


func _with_cells(rows: PackedStringArray, cells: Array) -> PackedStringArray:
	return F.set_cells(rows, cells)


func _test_structure() -> void:
	print("\n## Карта")
	var i := _room()
	_check(i >= 0, "кімната є в Rooms.LIST")
	var rows := _rows()
	var lvl := LevelData.parse(rows)
	_check(lvl.errors.is_empty(), "розбирається без помилок %s" % [lvl.errors])
	_check(rows.size() <= MAX_ROWS and rows[0].length() <= MAX_COLS, "розмір %d×%d ≤ %d×%d" % [rows[0].length(),
			rows.size(), MAX_COLS, MAX_ROWS])
	var dx := GraphGenerator.max_link_dx(rows)
	_check(dx <= GraphGenerator.MAX_LINK_DX, "плита ↔ двері, канат ↔ T не далі за %d тайлів (найдалі %d)" % [
			GraphGenerator.MAX_LINK_DX, dx])
	_check(lvl.stars.size() == 1 and lvl.crate_cells.size() == 2, "одна зірка й два ящики (на три тримачі плит)")
	_check(lvl.solid_at(PLATE_A.x, PLATE_A.y + 1) and lvl.ropes.size() == 1,
			"плита a на колосниках, один канат")


# --- Розв'язувач ----------------------------------------------------------------------

func _solve(rows: PackedStringArray, mode: int, ban := 0) -> PuzzleSolver:
	return F.solve(rows, mode, ban)


func _test_solver() -> void:
	print("\n## Розв'язувач")
	for mode: int in [CONS, PERM]:
		var s := _solve(_rows(), mode)
		var name := "дозвільно" if mode == PERM else "консервативно"
		print("  %s: %s L=%d %d мс  %s" % [name, s.status, s.length, s.msec, " | ".join(s.describe())])
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length >= 5, "%s розв'язна, ціна %d ≥ 5" % [name, s.length])
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		_check(_throws_to_plate_a(s), "%s: кидок легкого на колосники до плити a" % name)
		_check(_light_holds_a(s), "%s: важкий проходить A, лише поки легкий стоїть на a (легкий — тримач)" % name)


## Чи є в розв'язку кидок легкого на колосники (клітинка плити a).
func _throws_to_plate_a(s: PuzzleSolver) -> bool:
	var m := s.model
	for step: Array in s.path():
		var a: int = step[1]
		if a != 0 and PuzzleModel.act_kind(a) == PuzzleModel.A_THROW:
			var d := PuzzleModel.act_dest(a)
			if d >= 0 and Vector2i(m.cx[d], m.cy[d]) == PLATE_A:
				return true
	return false


## Кожен перехід важкого крізь колонку дверей A — з легким на плиті a (до кроку чи після).
func _light_holds_a(s: PuzzleSolver) -> bool:
	var m := s.model
	var path := s.path()
	var crossed := false
	for i in range(1, path.size()):
		var p: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		if p[PuzzleModel.S_HEAVY] < 0 or st[PuzzleModel.S_HEAVY] < 0:
			continue
		var before: int = m.cx[p[PuzzleModel.S_HEAVY]]
		var after: int = m.cx[st[PuzzleModel.S_HEAVY]]
		if (before < DOOR_A_X) == (after < DOOR_A_X):
			continue
		crossed = true
		if not _light_at(m, p, PLATE_A) and not _light_at(m, st, PLATE_A):
			return false
	return crossed


func _light_at(m: PuzzleModel, st: PackedInt32Array, cell: Vector2i) -> bool:
	var c := st[PuzzleModel.S_LIGHT]
	return c >= 0 and Vector2i(m.cx[c], m.cy[c]) == cell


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
	_check(pm.score >= MIN_SCORE, "бал %.1f ≥ %.1f" % [pm.score, MIN_SCORE])
	_check(pm.props.has("rope0") and pm.props.has("heavy_plateA") and pm.props.has("heavy_plateB"),
			"пороги ваги в розв'язку: канат, важкі плити e і f (%s)" % [pm.props])
	var cb := F.solve_room(F.room_index("room.cannonball_v2.title"), CONS)
	var cm := PuzzleMetrics.compute(cb, false)
	_check(pm.score > cm.score, "вище за «Гарматне ядро II» (%.1f > %.1f)" % [pm.score, cm.score])


func _test_knockouts() -> void:
	print("\n## Нокаути")
	var rows := _rows()
	var cases := [
		["без кидка", rows, PuzzleModel.BAN_THROW],
		["без поштовху ящиків", rows, PuzzleModel.BAN_PUSH],
		["без натягу каната", rows, PuzzleModel.BAN_GRIP],
		["без ящика біля K-полиці", _with_cells(rows, [[CRATE_1.x, CRATE_1.y, "."]]), 0],
		["без ящика перед A", _with_cells(rows, [[CRATE_2.x, CRATE_2.y, "."]]), 0],
		["яма запечатана (полиця — стіна)", _with_cells(rows, [[SHELF.x, SHELF.y, "#"]]), 0],
	]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var s := _solve(c[1], mode, c[2])
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s (%s) — не розв'язується (%s)" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", s.status])


# --- Sim ------------------------------------------------------------------------------

func _test_sim_solution() -> void:
	print("\n## Розв'язок у Sim")
	var res: PS.Result = PS.play_rows(_rows())
	print("  кроків розв'язку %d, кадрів Sim %d (%.1f с гри), %d мс" % [res.steps, res.ticks, res.ticks * Sim.STEP,
			res.msec])
	for n in res.notes:
		print("    ", n)
	_check(res.ok, "розв'язок завершує кімнату в Sim (зірка й обоє у виході) %s" % res.failed_what)
	_check(res.ok and PS.replay_completes(_rows(), [], res.log), "повтор журналу вводу завершує кімнату (детермінізм)")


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


## Легкий з колосників біжить до каната (провислого: важкий на старті), стрибає на кроці j (-1 — без стрибка) і робить
## ривок на кроці польоту d (-1 — без ривка). До R не має дістати: канат 9 тайлів у коридорі заввишки 1.
func _test_rope_dash() -> void:
	var tries := 0
	var hit := ""
	var best := 0.0
	var js: Array = range(-1, 25) if slow else [-1, 0, 3, 6, 9, 12, 16, 20]
	var ds: Array = range(-1, 40) if slow else range(-1, 40, 3)
	for sx: float in [8.5, 9.0, 9.5, 10.0, 10.5]:
		for j: int in js:
			for d: int in ds:
				tries += 1
				var w := Sim.new(LevelData.parse(_rows()))
				var light := w.players[Sim.LIGHT]
				_place(light, sx * T, CATWALK_TOP * T)
				for i in 4:
					w.step([IDLE, IDLE])
				var air := -1
				for i in 240:
					if air >= 0:
						air += 1
					elif not light.on_ground:
						air = 0
					w.step([IDLE, {"move_x": 1.0, "jump": j >= 0 and i >= j, "dash": air == d}])
					if light.bottom() <= CATWALK_TOP * T + 0.5:
						best = maxf(best, (light.x + light.w) / T)
					if light.on_ground and light.x >= R_X * T and light.bottom() <= CATWALK_TOP * T + 0.5:
						hit = "старт %.1f, стрибок %d, ривок %d" % [sx, j, d]
						break
					if light.bottom() > (CATWALK_TOP + 1) * T:
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "ривком з колосників через провислий канат до R не долетіти (%d спроб, найдалі правий край %.2f, R з %d) %s" % [
			tries, best, R_X, hit])


## Легкий упав із провислого каната в траншею: зі сходинки h6 вистрибує назад на колосники (немає глухого кута), а до R
## звідти не долітає.
func _test_trench_step() -> void:
	var back := false
	var hit := ""
	var best := 0.0
	var tries := 0
	var ds: Array = range(-1, 40) if slow else range(-1, 40, 4)
	for sx: float in [11.2, 11.5, 11.8]:
		for dir: float in [-1.0, 1.0]:
			for j: int in range(0, 12, 1 if slow else 3):
				for d: int in ds:
					tries += 1
					var w := Sim.new(LevelData.parse(_rows()))
					var light := w.players[Sim.LIGHT]
					_place(light, sx * T, STEP_TOP * T)
					for i in 4:
						w.step([IDLE, IDLE])
					var air := -1
					for i in 200:
						if air >= 0:
							air += 1
						elif not light.on_ground:
							air = 0
						w.step([IDLE, {"move_x": dir if i >= j else 0.0, "jump": true, "dash": air == d}])
						if light.bottom() <= CATWALK_TOP * T + 0.5:
							best = maxf(best, (light.x + light.w) / T)
						if light.on_ground and air > 0:
							var high := light.bottom() <= CATWALK_TOP * T + 0.5
							if high and light.x < (STEP_X - 0.5) * T:
								back = true
							if high and light.x >= R_X * T:
								hit = "старт %.1f, бік %d, стрибок %d, ривок %d" % [sx, dir, j, d]
							break
	_check(back, "зі сходинки в траншеї легкий вистрибує назад на колосники")
	_check(hit == "", "зі сходинки до R не долетіти (%d спроб, найдалі %.2f, R з %d) %s" % [tries, best, R_X, hit])


## Колосники h9 (плита a) — лише кидком: з підлоги старту й навіть з усього старту, піднятого до висоти K-полиці h3
## (надмножина: стрибки, піраміда, удар пузом, з ящика, з ривком). Точки за стіною старту (траншея, тунель) пропускаємо:
## важкого там не буває.
func _test_catwalk_needs_throw() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND,
			RB.BUMP_HEAD]) + RB.CRATE_LIGHT_KINDS
	var skip := func(cx: float, _g: float) -> bool: return cx > (DOOR_A_X - 1) * T
	var room := {"rows": _rows(), "latch": []}
	var found: String = RB.light_cell(room, PLATE_A, kinds, skip)
	_check(found == "", "колосники без кидка з підлоги старту не дістати %s" % found)
	var raised := _rows()
	for y in range(K_SHELF.y, S_FLOOR):
		var cells := []
		for x in range(1, DOOR_A_X - 1):
			cells.append([x, y, "#"])
		raised = _with_cells(raised, cells)
	found = RB.light_cell({"rows": raised, "latch": []}, PLATE_A, kinds, skip)
	_check(found == "", "колосники без кидка зі старту на висоті K-полиці (h3) не дістати %s" % found)


## На полицю з T (h3) важкий вилазить лише з ящика: сам, з голови легкого, з голови легкого в стрибку — ні. Те саме з
## K-полицею, а з ящика в рідній клітинці (за дві клітинки від полиці) — теж ні: ящик треба присунути.
func _test_shelves_need_crate() -> void:
	var room := {"rows": _rows(), "latch": []}
	var found: String = RB.heavy_ledge(room, T_SHELF.y * T, T_SHELF.x * T, RB.HEAVY_KINDS)
	_check(found == "", "полиця з T без ящика недосяжна для важкого %s" % found)
	found = RB.heavy_ledge(room, K_SHELF.y * T, K_SHELF.x * T, RB.HEAVY_KINDS)
	_check(found == "", "K-полиця без ящика недосяжна для важкого %s" % found)
	var hit := ""
	for off: float in [-4.0, -2.0, 0.0, 2.0, 4.0]:
		for j in range(0, 20):
			for hold: bool in [true, false]:
				var w := Sim.new(LevelData.parse(_rows()))
				var heavy := w.players[Sim.HEAVY]
				_place(w.players[Sim.LIGHT], 9.5 * T, S_FLOOR * T)
				_place(heavy, (CRATE_1.x + 0.5) * T + off, CRATE_1.y * T)
				for i in 6:
					w.step([IDLE, IDLE])
				for i in 120:
					w.step([{"move_x": 1.0 if i >= j else 0.0, "jump": i == 0 or (hold and heavy.vy < 0.0)}, IDLE])
					if heavy.on_ground and absf(heavy.bottom() - K_SHELF.y * T) < 0.5 and heavy.x + heavy.w > K_SHELF.x * T:
						hit = "зсув %.0f, рух з кроку %d" % [off, j]
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "з ящика в рідній клітинці K-полиці не дістати %s" % hit)


## Зірка на R — лише канатом: з підлоги камери за A, ями й виходу (надмножина: там же й обоє з ящиком) не дістати.
func _test_star_needs_rope() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	# Пропускаємо траншею й тунель (важкого там немає) і точки, де «найнижча підлога» — сам R
	var skip := func(cx: float, g: float) -> bool: return g <= (CATWALK_TOP + 1) * T or (cx > (DOOR_A_X - 1) * T and cx < R_X * T)
	var found: String = RB.light_cell({"rows": _rows(), "latch": []}, STAR, kinds, skip)
	_check(found == "", "зірку без каната не дістати %s" % found)


## Кидок з K-полиці під будь-яким кутом, з кермуванням і ривком не доносить легкого на R: над коридором каната — суцільна
## стіна до стелі, у коридор заввишки 1 кидок не влітає далеко.
func _test_throw_not_past_rope() -> void:
	var tries := 0
	var hits := 0
	var best := 0.0
	var angs: Array = range(0, 90, 3) if slow else range(0, 90, 6)
	var ds: Array = [-1, 2, 5, 8, 11, 14, 17, 20, 24, 28, 32, 36, 40, 45, 50] if slow else [-1, 5, 11, 17, 24, 32, 40]
	for hx: float in [K_SHELF.x + 0.5, K_SHELF.x + 1.0, K_SHELF.x + 1.5]:
		for ang: int in angs:
			for steer: int in [0, 1]:
				for d: int in ds:
					var w := Sim.new(LevelData.parse(_rows()))
					var heavy := w.players[Sim.HEAVY]
					var light := w.players[Sim.LIGHT]
					_place(heavy, hx * T, K_SHELF.y * T)
					_place(light, hx * T + 12.0, K_SHELF.y * T)
					for i in 8:
						w.step([IDLE, IDLE])
					if not w.can_throw(heavy):
						continue
					tries += 1
					var aim := Vector2(cos(deg_to_rad(ang)), -sin(deg_to_rad(ang)))
					w.step([HOLD, IDLE])
					for i in 6:
						w.step([{"action": true, "move_x": aim.x, "move_y": aim.y}, IDLE])
					w.step([IDLE, IDLE])
					var air := 0
					for i in 300:
						air += 1
						w.step([IDLE, {"move_x": 1.0 if steer == 0 else 0.0, "jump": true, "dash": air == d}])
						if light.bottom() <= CATWALK_TOP * T + 0.5:
							best = maxf(best, (light.x + light.w) / T)
						if light.on_ground and i > 3:
							if light.x >= R_X * T and light.bottom() <= CATWALK_TOP * T + 0.5:
								hits += 1
							break
	_check(tries > 0 and hits == 0, "кидок з K-полиці на R не доносить (%d кидків, найдалі %.2f, R з %d)" % [tries, best,
			R_X])


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
