extends SceneTree
## «Зміна варти» (room.guard_change.title) — ручна складна кімната ADR-0013 на тему «обмін ролями»: хто перший пройшов
## двері, той тримає з іншого боку, а на других дверях порядок героїв обертається, і пост передають з рук у руки.
## Перевіряє: розмір і компактність; розв'язувач (консервативно й дозвільно) розв'язує, і в розв'язку легкий бере зірку за
## дверима D, поки важкий стоїть на посту d, а ящик ламає крихку підлогу шлюзу, лише коли пост уже тримає легкий; метрика —
## «складна», бал не нижчий за MIN_SCORE; нокаути (без натягу, без поштовху, без ящика, підлога шлюзу — стіна — не
## розв'язується); оцінку пасток (tests/room_traps.gd) і наявність задуманих; розв'язок, перекладений у ввід Sim
## (tests/pool_sim.gd, із зміною варти на посту), завершує кімнату разом із зіркою; обходи в Sim: зірка знизу з N крізь
## пролом (зокрема пірамідою на ящику), зірка важким у шлюзі, канат ривком, кінець каната з підлоги M, уступ до лазу A без
## ящика й піраміди, пост d важким без ящика. Повний перебір обходів — з DUO_SLOW_TESTS=1, без нього — прорідженою сіткою.

const F := preload("res://tests/solver_fixtures.gd")
const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")
const TR := preload("res://tests/room_traps.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const TITLE := "room.guard_change.title"
const T := LevelData.TILE
const IDLE := {}

## Межі кадру (ADR-0013, графовий генератор): кімната не вища за 20 рядків, бажано не ширша за 40.
const MAX_ROWS := 20
const MAX_COLS := 40
## Нижня межа балу метрики: на рівні ручних складних кімнат («Живий ключ» 15, «Під куполом» 18).
const MIN_SCORE := 16.0
## Скільки пасток (хибних правдоподібних ходів із втратою ≥ 2 або нерозв'язних, room_traps.gd) щонайменше має бути.
const MIN_TRAPS := 2

## Геометрія карти (колонки й рядки), на яку спираються перевірки.
const PLATE_E := Vector2i(1, 11)      # важка плита e в куті S (відчиняє лаз A)
const CRATE := Vector2i(3, 11)        # рідна клітинка ящика
const S_LEDGE := Vector2i(8, 7)       # уступ h4 перед лазом A (стоїть легкий)
const PLATE_B := Vector2i(12, 8)      # плита b на поличці за лазом (відчиняє ворота B)
const POST := Vector2i(19, 8)         # пост d на сходинці 1 (h3), відчиняє двері D
const POST_X0 := 18                   # перша колонка сходинки 1
const STEP2 := Vector2i(16, 5)        # сходинка 2 (h6): ліва клітинка, де стоїть легкий
const STEP3 := Vector2i(14, 2)        # сходинка 3 (h9), звідки починається канат
const ROPE_X1 := 25                   # остання колонка каната
const CORRIDOR := 2                   # рядок коридору над канатом (ноги легкого на верху рядка 3)
const ARRIVAL := Vector2i(26, 2)      # перша клітинка за канатом (верх блоку над шлюзом)
const DOOR_D := 27                    # колонка дверей D
const LANDING := Vector2i(28, 11)     # тверда клітинка шлюзу за D
const SHELF_X0 := 29                  # крихка підлога шлюзу (29..32, рядок 12)
const SHELF_W := 4                    # ширина крихкої підлоги: зірка за її кінцем, важкому не перестрибнути
const SHELF_Y := 12
const STAR := Vector2i(32, 10)        # зірка в кінці шлюзу, під стелею
const M_FLOOR := 12                   # рядок підлоги M і S (верх)
const N_FLOOR := 18                   # рядок підлоги N (верх)
const PLATE_G := Vector2i(33, 17)     # важка плита g у N (відчиняє вихід C)

var failures := 0
var slow := false


func _init() -> void:
	slow = F.slow_tests()
	_test_structure()
	_test_solver()
	_test_metric()
	_test_knockouts()
	_test_traps()
	_test_sim_solution()
	_test_star_not_from_below()
	_test_heavy_no_star()
	_test_rope_dash()
	_test_arrival_needs_rope()
	_test_ledge_needs_help()
	_test_post_needs_crate()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Карта ------------------------------------------------------------------------

func _room() -> int:
	return F.room_index(TITLE)


func _rows() -> PackedStringArray:
	return PackedStringArray(Rooms.LIST[_room()].rows)


func _test_structure() -> void:
	print("\n## Карта")
	var i := _room()
	_check(i >= 0, "кімната є в Rooms.LIST (номер %d)" % (i + 1))
	var rows := _rows()
	var lvl := LevelData.parse(rows)
	_check(lvl.errors.is_empty(), "розбирається без помилок %s" % [lvl.errors])
	_check(rows.size() <= MAX_ROWS and rows[0].length() <= MAX_COLS, "розмір %d×%d ≤ %d×%d" % [rows[0].length(),
			rows.size(), MAX_COLS, MAX_ROWS])
	var dx := GraphGenerator.max_link_dx(rows)
	_check(dx <= GraphGenerator.MAX_LINK_DX, "плита ↔ двері, канат ↔ T не далі за %d тайлів (найдалі %d)" % [
			GraphGenerator.MAX_LINK_DX, dx])
	_check(lvl.stars.size() == 1 and lvl.crate_cells.size() == 1, "одна зірка й один ящик")
	_check(lvl.ropes.size() == 1 and lvl.fragiles.size() == 1 and lvl.lifts.is_empty() and lvl.rings.is_empty(),
			"один канат, одна крихка підлога, без ліфта й кілець")
	_check(lvl.stars[0] == STAR and rows[POST.y][POST.x] == "d" and rows[PLATE_E.y][PLATE_E.x] == "e",
			"зірка, пост d і плита e на своїх місцях")


# --- Розв'язувач ----------------------------------------------------------------------

func _test_solver() -> void:
	print("\n## Розв'язувач")
	for mode: int in [CONS, PERM]:
		var s := F.solve(_rows(), mode)
		var name := "дозвільно" if mode == PERM else "консервативно"
		print("  %s: %s L=%d %d мс  %s" % [name, s.status, s.length, s.msec, " | ".join(s.describe())])
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length >= 4, "%s розв'язна, ціна %d ≥ 4" % [name, s.length])
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		_check(F.uses_kind(s, PuzzleModel.A_GRIP), "%s: важкий натягує канат" % name)
		_check(_guard_change(s), "%s: зірку за D бере легкий, поки пост d тримає важкий; підлогу шлюзу ящик ламає, " % name +
				"коли пост тримає легкий")


## Зміна варти в розв'язку: є стан, де зірку щойно взято, важкий на посту d, а легкий за дверима D; далі — стан, де
## полицю щойно зламано, а на посту легкий.
func _guard_change(s: PuzzleSolver) -> bool:
	var m := s.model
	var star_ok := false
	var swap_ok := false
	var prev := PackedInt32Array()
	for step: Array in s.path():
		var st: PackedInt32Array = step[0]
		if not prev.is_empty():
			var h := Vector2i(m.cx[st[PuzzleModel.S_HEAVY]], m.cy[st[PuzzleModel.S_HEAVY]])
			var l := Vector2i(m.cx[st[PuzzleModel.S_LIGHT]], m.cy[st[PuzzleModel.S_LIGHT]])
			if st[PuzzleModel.S_STARS] != 0 and prev[PuzzleModel.S_STARS] == 0:
				star_ok = h == POST and l.x > DOOR_D and st[PuzzleModel.S_BROKEN] == 0
			if st[PuzzleModel.S_BROKEN] != 0 and prev[PuzzleModel.S_BROKEN] == 0:
				swap_ok = star_ok and l == POST
		prev = st
	return star_ok and swap_ok


func _test_metric() -> void:
	print("\n## Метрика")
	var s := F.solve(_rows(), CONS)
	if s.status != PuzzleSolver.STATUS_SOLVED:
		_check(false, "метрика: кімната не розв'язана")
		return
	var pm := PuzzleMetrics.compute(s)
	print("  ", pm.summary())
	_check(pm.hard, "складна за жорсткими умовами (L ≥ %d, X ≥ %d, CA ≥ %d): %s" % [PuzzleMetrics.HARD_MIN_STEPS,
			PuzzleMetrics.HARD_MIN_CROSS, PuzzleMetrics.HARD_MIN_APART, pm.hard_missing])
	_check(pm.score >= MIN_SCORE, "бал %.1f ≥ %.1f" % [pm.score, MIN_SCORE])
	for p: String in ["rope0", "shelf0", "heavy_plateA", "heavy_plateC"]:
		_check(pm.props.has(p), "поріг ваги %s працює в розв'язку (%s)" % [p, pm.props])
	var lk := F.solve_room(F.room_index("room.living_key.title"), CONS)
	var lm := PuzzleMetrics.compute(lk, false)
	_check(pm.score >= lm.score, "бал не нижчий за «Живий ключ» (%.1f ≥ %.1f)" % [pm.score, lm.score])


func _test_knockouts() -> void:
	print("\n## Нокаути")
	var rows := _rows()
	var shelf := []
	for x in range(SHELF_X0, SHELF_X0 + SHELF_W):
		shelf.append([x, SHELF_Y, "#"])
	var cases := [
		["без натягу каната", rows, PuzzleModel.BAN_GRIP],
		["без поштовху ящика", rows, PuzzleModel.BAN_PUSH],
		["без ящика", F.set_cells(rows, [[CRATE.x, CRATE.y, "."]]), 0],
		["крихка підлога шлюзу — стіна", F.set_cells(rows, shelf), 0],
	]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var s := F.solve(c[1], mode, c[2])
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s (%s) — не розв'язується (%s)" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", s.status])


## Оцінка пасток (room_traps.gd). Задумані пастки мають бути серед знайдених, усі нерозв'язні й видимі: ящик у кут на плиту
## e (лаз відчинено назавжди, а ящика для виходу вже не дістати), ящик крізь D, поки зірку не взято (підлога шлюзу
## ламається, зірка висить над проломом), важкий сам ламає підлогу шлюзу, ящик упритул до дверей D (поста важкому вже не
## дістати, тож зірку ніхто не візьме).
func _test_traps() -> void:
	print("\n## Пастки рішення")
	var rep: TR.Report = TR.analyze(_rows())
	var rep1: TR.Report = TR.analyze(_rows(), [], CONS, 1)
	print("  втрата ≥ %d: %s" % [TR.LOSS_MIN, rep.summary()])
	for t in rep.traps:
		print("    ", t)
	print("  втрата ≥ 1: %s" % rep1.summary())
	_check(rep.ok, "повний обхід станів вміщається (%s)" % rep.why)
	_check(rep.traps.size() >= MIN_TRAPS, "пасток із втратою ≥ %d: %d ≥ %d" % [TR.LOSS_MIN, rep.traps.size(), MIN_TRAPS])
	var want := {
		"ящик у кут на плиту e": "push(H,ящик0)→(%d,%d)" % [PLATE_E.x, PLATE_E.y],
		"ящик ламає підлогу шлюзу до зірки": "push(H,ящик0)→(%d,%d)" % [SHELF_X0, LANDING.y],
		"важкий ламає підлогу шлюзу": "break(H)→",
		"ящик упритул до дверей D": "push(H,ящик0)→(%d,%d)" % [DOOR_D - 1, LANDING.y],
	}
	for what: String in want:
		var hit := false
		for t in rep.traps:
			if t.begins_with(want[what]) and t.contains("нерозв'язно"):
				hit = true
		_check(hit, "пастка: %s — нерозв'язно" % what)


# --- Sim ------------------------------------------------------------------------------

## Розв'язок у Sim (pool_sim): кроки консервативного розв'язку, потім фініш. Зміна варти — окремо: у моделі легкий стає на
## пост просто в клітинку важкого, а в Sim легкий стає поруч на сходинці, важкий зістрибує праворуч, і легкий переходить на
## пост.
func _play(rows: PackedStringArray) -> PS.Result:
	var res := PS.Result.new()
	var m := PuzzleModel.new(LevelData.parse(rows), CONS, true, 0)
	var s := PuzzleSolver.new(m)
	s.solve()
	res.status = s.status
	if s.status != PuzzleSolver.STATUS_SOLVED:
		res.failed_what = "розв'язувач: %s" % s.status
		return res
	var run := PS.Run.new(rows, [])
	run.settle(5)
	var path := s.path()
	for i in range(1, path.size()):
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		res.steps += 1
		var why := ""
		var d := PuzzleModel.act_dest(a)
		var light_move := PuzzleModel.act_kind(a) == PuzzleModel.A_MOVE and PuzzleModel.act_actor(a) == PuzzleModel.LIGHT
		if light_move and d >= 0 and Vector2i(m.cx[d], m.cy[d]) == POST \
				and PS.cell_of(run.w.players[Sim.HEAVY]) == POST:
			why = _hand_over(run)
		elif light_move and d >= 0 and m.cy[d] == CORRIDOR and PS.cell_of(run.w.players[Sim.LIGHT]) == POST:
			why = _climb_to_rope(run, Vector2i(m.cx[d], m.cy[d]))
		else:
			why = PS._do(run, m, pre, st, a)
			# Зірка під стелею шлюзу: стоячи легкий її не торкається (модель рахує клітинку над ним), тож підстрибує
			if why == "" and PuzzleModel.act_kind(a) == PuzzleModel.A_STAR and not run.w.star_taken[0]:
				PS.hop(run, PuzzleModel.act_actor(a), 0.0)
				run.settle(10)
				if not run.w.star_taken[0]:
					why = "легкий не дістав зірки, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])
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


## Зміна варти: легкий стає на сходинку поруч із важким (стрибком з підлоги зліва від сходинки: ходою pool_sim підходить
## під саму сходинку й б'ється в неї головою), важкий зістрибує праворуч, легкий переходить на пост d.
func _hand_over(run: PS.Run) -> String:
	if not PS.walk(run, Sim.LIGHT, Vector2i(POST_X0 - 1, M_FLOOR - 1)):
		return "легкий не дійшов до сходинки, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])
	_jump_up_onto(run, Sim.LIGHT, 1.0, (POST.y + 1) * T)
	if PS.cell_of(run.w.players[Sim.LIGHT]) != POST - Vector2i(1, 0):
		return "легкий не став поруч із постом, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])
	PS.hop(run, Sim.HEAVY, 1.0)
	run.settle(10)
	if PS.cell_of(run.w.players[Sim.HEAVY]).y <= POST.y:
		return "важкий не зістрибнув з посту, стоїть у %s" % PS.cell_of(run.w.players[Sim.HEAVY])
	if not PS.walk(run, Sim.LIGHT, POST):
		return "легкий не став на пост, стоїть у %s" % PS.cell_of(run.w.players[Sim.LIGHT])
	return ""


## Легкий з посту d сходами до каната: сходинка 2 і 3 — над попередньою ліворуч, тож стрибок угору на місці й убік,
## щойно ноги вище за верх (хода pool_sim підходить під сходинку). Далі натягнутим канатом до клітинки dest.
func _climb_to_rope(run: PS.Run, dest: Vector2i) -> String:
	var l := run.w.players[Sim.LIGHT]
	for st: Vector2i in [STEP2, STEP3]:
		if not PS.walk(run, Sim.LIGHT, Vector2i(st.x + 2, PS.cell_of(l).y)):
			l = run.w.players[Sim.LIGHT]
			return "легкий не дійшов до краю сходинки під %s, стоїть у %s" % [st, PS.cell_of(l)]
		# walk підміняє світ прогону (відгалуження), тож героя беремо заново
		l = run.w.players[Sim.LIGHT]
		_jump_up_onto(run, Sim.LIGHT, -1.0, (st.y + 1) * T)
		if PS.cell_of(l).y != st.y:
			return "легкий не вистрибнув на сходинку %s, стоїть у %s" % [st, PS.cell_of(l)]
	if not PS.walk(run, Sim.LIGHT, dest):
		return "легкий не пройшов канатом до %s, стоїть у %s" % [dest, PS.cell_of(run.w.players[Sim.LIGHT])]
	return ""


## Стрибок на уступ з верхом top збоку: увесь стрибок тисне в бік dir (поки ноги нижче за верх, упирається в бік уступу,
## далі заходить на нього) і тримає стрибок на підйомі; до приземлення.
func _jump_up_onto(run: PS.Run, who: int, dir: float, _top: float) -> void:
	var p := run.w.players[who]
	var left := false
	for i in 120:
		var inp: Array = [IDLE, IDLE]
		inp[who] = {"move_x": dir, "jump": p.on_ground and not left or p.vy < 0.0}
		run.step(inp)
		if not p.on_ground:
			left = true
		elif left:
			break
	run.settle(10)


func _test_sim_solution() -> void:
	print("\n## Розв'язок у Sim")
	var res := _play(_rows())
	print("  кроків розв'язку %d, кадрів Sim %d (%.1f с гри)" % [res.steps, res.ticks, res.ticks * Sim.STEP])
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


## Зірку після пролому знизу не дістати: карта з порожнім місцем замість підлоги шлюзу (так виглядає зламана), дії з
## підлоги N і M (надмножина: стрибки, піраміда, удар пузом, з ящика, піраміда на ящику, з ривком). Тому пастка «ящик крізь
## D до зірки» в Sim справді нерозв'язна, як і в моделі.
func _test_star_not_from_below() -> void:
	var holes := []
	for x in range(SHELF_X0, SHELF_X0 + SHELF_W):
		holes.append([x, SHELF_Y, "."])
	var rows := F.set_cells(_rows(), holes)
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.PYRAMID_JUMP, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	# Точки над підлогою M біля дверей і всередині шлюзу не пробуємо: там D зачинені, а шлюз — не підлога
	var found: String = RB.light_star({"rows": rows, "latch": []}, 0, kinds)
	_check(found == "", "зірку над проломом шлюзу знизу не дістати %s" % found)


## Важкий у шлюзі (D відчинено: легкий на посту) зірки не дістає: з підлоги M біля дверей, з прорізу й з майданчика —
## бігом і стрибками (будь-який момент) — щойно ступає на крихку підлогу, падає крізь неї, не торкнувшись зірки.
func _test_heavy_no_star() -> void:
	var tries := 0
	var hit := ""
	var js: Array = range(-1, 30) if slow else range(-1, 30, 3)
	for sx: float in [22.5, 24.5, 25.5, 26.5, 27.5, 28.3, 28.7]:
		for j: int in js:
			tries += 1
			var w := Sim.new(LevelData.parse(_rows()))
			var h := w.players[Sim.HEAVY]
			var l := w.players[Sim.LIGHT]
			_place(l, (POST.x + 0.5) * T, (POST.y + 1) * T)
			_place(h, sx * T, (LANDING.y + 1) * T)
			for i in 20:
				w.step([IDLE, IDLE])
			if not _door_d_open(w):
				_check(false, "двері D не відчинилися з легким на посту")
				return
			for i in 200:
				w.step([{"move_x": 1.0, "jump": j >= 0 and i >= j and (i == j or h.vy < 0.0)}, IDLE])
				if w.star_taken[0]:
					hit = "старт %.1f, стрибок %d" % [sx, j]
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "важкий зірки в шлюзі не дістає (%d спроб) %s" % [tries, hit])


func _door_d_open(w: Sim) -> bool:
	for d in w.level.doors.size():
		if int(w.level.doors[d].x) == DOOR_D:
			return w.door_open[d]
	return false


## Легкий зі сходинки 3 біжить канатом (провислим: важкий не тримає), стрибає на кроці j (-1 — без стрибка) і робить
## ривок на кроці польоту d (-1 — без ривка). До кінця каната не дістає: канат 10 тайлів у коридорі заввишки 1.
func _test_rope_dash() -> void:
	var tries := 0
	var hit := ""
	var best := 0.0
	var js: Array = range(-1, 25) if slow else [-1, 0, 3, 6, 9, 12, 16, 20]
	var ds: Array = range(-1, 40) if slow else range(-1, 40, 3)
	for sx: float in [14.5, 15.0, 15.5, 15.8]:
		for j: int in js:
			for d: int in ds:
				tries += 1
				var w := Sim.new(LevelData.parse(_rows()))
				var light := w.players[Sim.LIGHT]
				_place(light, sx * T, (CORRIDOR + 1) * T)
				for i in 4:
					w.step([IDLE, IDLE])
				var air := -1
				for i in 240:
					if air >= 0:
						air += 1
					elif not light.on_ground:
						air = 0
					w.step([IDLE, {"move_x": 1.0, "jump": j >= 0 and i >= j, "dash": air == d}])
					if light.bottom() <= (CORRIDOR + 1) * T + 0.5:
						best = maxf(best, (light.x + light.w) / T)
					if light.on_ground and light.x >= ARRIVAL.x * T and light.bottom() <= (CORRIDOR + 1) * T + 0.5:
						hit = "старт %.1f, стрибок %d, ривок %d" % [sx, j, d]
						break
					if light.bottom() > (CORRIDOR + 2) * T:
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "ривком через провислий канат до кінця не долетіти (%d спроб, найдалі правий край %.2f, кінець з %d) %s" % [
			tries, best, ARRIVAL.x, hit])


## Кінець каната (верх блоку над шлюзом) — лише канатом: з підлоги M (надмножина дій, з ящиком) легкий його не торкається.
func _test_arrival_needs_rope() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	# Пропускаємо точки, де «найнижча підлога» — сам коридор (над блоком) і підлога N (за стіною)
	var skip := func(cx: float, g: float) -> bool: return g <= (CORRIDOR + 1) * T + 0.5 or cx >= DOOR_D * T
	var found: String = RB.light_cell({"rows": _rows(), "latch": []}, ARRIVAL, kinds, skip)
	_check(found == "", "кінець каната з підлоги M без каната не дістати %s" % found)


## Уступ h4 перед лазом A легкий сам (стрибком, з ривком) не бере — лише з ящика чи пірамідою (позитивний контроль).
func _test_ledge_needs_help() -> void:
	var room := {"rows": _rows(), "latch": []}
	var skip := func(cx: float, _g: float) -> bool: return cx >= 10 * T
	_check(RB.light_cell(room, S_LEDGE, [RB.LIGHT_JUMP], skip) == "", "уступ до лазу A легкий сам не дістає")
	_check(RB.light_cell(room, S_LEDGE, [RB.PYRAMID], skip) != "", "уступ до лазу A пірамідою дістає")
	_check(RB.light_cell(room, S_LEDGE, [RB.CRATE_LIGHT], skip) != "", "уступ до лазу A з ящика дістає")


## На пост d (сходинка 1, h3) важкий без ящика не вилазить: сам і з голови легкого. Що з ящика вилазить, показує розв'язок
## у Sim (_test_sim_solution).
func _test_post_needs_crate() -> void:
	var room := {"rows": _rows(), "latch": []}
	# Досить стати на сходинку хоч на пів тіла (heavy_ledge рахує від лівого краю важкого)
	var x_min := POST_X0 * T - 6.0
	var found: String = RB.heavy_ledge(room, (POST.y + 1) * T, x_min, RB.HEAVY_KINDS)
	_check(found == "", "пост d без ящика важкому недосяжний %s" % found)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
