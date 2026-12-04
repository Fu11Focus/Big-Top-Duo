extends SceneTree
## «Подвійний замок» (room.double_lock.title) — третя ручна складна кімната (ADR-0013): дві половини (колосники важкого
## вгорі, манеж легкого внизу), що тримають ключі одна одної, і незворотний скид, який треба зробити не одразу. Перевіряє:
## розмір і компактність, половини розділяє суцільна підлога з єдиною крихкою полицею, двері виходу мають по замку в
## кожній половині; розв'язувач (консервативно й дозвільно) розв'язує, і в розв'язку легкий тримає плиту c, поки ящик
## виходить з-за ґрат, під час переходу каната вгорі разом працюють обидва ящики (сходинка до T і вантаж на e), а
## наприкінці ящики стоять на обох замках f; метрика — «складна», бал не нижчий за MIN_SCORE; нокаути (без кільця,
## натягу, поштовху, без будь-якого з ящиків, із полицею-стіною — не розв'язується); оцінку пасток (tests/room_traps.gd)
## і наявність задуманих пасток; розв'язок, перекладений у ввід Sim (tests/pool_sim.gd), завершує кімнату разом із
## зіркою; обходи в Sim: полиця каната без кільця, зірка без каната, ривок через провислий канат, полиця T без ящика.
## Повний перебір обходів — з DUO_SLOW_TESTS=1, без нього — прорідженою сіткою.

const F := preload("res://tests/solver_fixtures.gd")
const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")
const TR := preload("res://tests/room_traps.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const TITLE := "room.double_lock.title"
const T := LevelData.TILE
const IDLE := {}

## Межі кадру (ADR-0013): не вища за 20 рядків; обидві половини в кадрі спільної камери — не ширша за 28.
const MAX_ROWS := 20
const MAX_COLS := 28
## Нижня межа балу метрики (ціль для ручних складних кімнат, «Під куполом» — 18).
const MIN_SCORE := 16.0
## Скільки пасток (хибних правдоподібних ходів із втратою ≥ 2 або нерозв'язних, room_traps.gd) щонайменше має бути.
const MIN_TRAPS := 2

## Геометрія карти (колонки й рядки), на яку спираються перевірки.
const SEPARATOR := 7                  # рядок підлоги колосників (стеля манежу)
const FRAGILE := Vector2i(26, 7)      # крихка полиця — єдиний пролом між половинами
const CRATE_Y := Vector2i(3, 6)       # рідна клітинка ящика за ґратами C
const CRATE_X := Vector2i(20, 6)      # рідна клітинка другого ящика
const DOOR_C_X := 5                   # колонка ґрат C (відчиняє плита c унизу)
const PLATE_C := Vector2i(2, 15)      # плита c унизу
const PLATE_E := Vector2i(24, 6)      # важка плита e вгорі (двері A в кінці каната)
const LOCK_UP := Vector2i(8, 6)       # верхній замок: важка плита f на колосниках
const LOCK_DOWN := Vector2i(26, 17)   # нижній замок: важка плита f у бухті під полицею
const T_SHELF := Vector2i(13, 4)      # ліва колонка й рядок верху полиці з зоною T (h3)
const T_SHELF_X1 := 15                # остання колонка полиці T
const LEDGE := Vector2i(6, 10)        # клітинка на полиці початку каната (туди легкий — лише кільцем)
const LEDGE_TOP := 11                 # рядок верху полиці каната, самого каната й полиці зірки
const STAR_LEDGE_X := 19              # перша колонка полиці зірки (за дверима A)
const STAR := Vector2i(20, 10)        # зірка
const DOOR_A := Vector2i(19, 10)      # двері A в кінці каната (тримає плита e вгорі)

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
	_test_ledge_needs_ring()
	_test_star_needs_rope()
	_test_rope_dash()
	_test_t_needs_crate()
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
	_check(i >= 0, "кімната є в Rooms.LIST")
	if i < 0:
		return
	var rows := _rows()
	var lvl := LevelData.parse(rows)
	_check(lvl.errors.is_empty(), "розбирається без помилок %s" % [lvl.errors])
	_check(rows.size() <= MAX_ROWS and rows[0].length() <= MAX_COLS, "розмір %d×%d ≤ %d×%d" % [rows[0].length(),
			rows.size(), MAX_COLS, MAX_ROWS])
	var dx := GraphGenerator.max_link_dx(rows)
	_check(dx <= GraphGenerator.MAX_LINK_DX, "плита ↔ двері, канат ↔ T не далі за %d тайлів (найдалі %d)" % [
			GraphGenerator.MAX_LINK_DX, dx])
	_check(lvl.stars.size() == 1 and lvl.crate_cells.size() == 2, "одна зірка й два ящики")
	_check(lvl.rings.size() == 1 and lvl.ropes.size() == 1 and lvl.fragiles.size() == 1 and lvl.lifts.is_empty(),
			"по одному кільцю, канату й крихкій полиці")
	# Половини розділяє суцільна підлога, у якій єдиний пролом — крихка полиця
	var sealed := lvl.fragiles.size() == 1 and int(lvl.fragiles[0].row) == FRAGILE.y \
			and int(lvl.fragiles[0].x0) == FRAGILE.x and int(lvl.fragiles[0].len) == 1
	for x in range(1, lvl.width - 1):
		sealed = sealed and (x == FRAGILE.x or lvl.solid_at(x, SEPARATOR))
	_check(sealed, "половини розділяє суцільна підлога, єдиний пролом — крихка полиця %s" % FRAGILE)
	# Двері виходу B мають два замки — важкі плити f, по одній у кожній половині
	var up := 0
	var down := 0
	for p: Dictionary in lvl.plates:
		if int(p.letter) == 1:
			var c: Vector2i = p.cell
			if bool(p.heavy) and c.y < SEPARATOR:
				up += 1
			elif bool(p.heavy) and c.y > SEPARATOR:
				down += 1
			else:
				up = -99
	_check(up == 1 and down == 1, "двері B: два важкі замки, угорі й унизу (%d, %d)" % [up, down])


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
		_check(F.uses_kind(s, PuzzleModel.A_RING) and F.uses_kind(s, PuzzleModel.A_GRIP),
				"%s: легкий злітає кільцем, важкий натягує канат" % name)
		_check(_light_frees_crate(s), "%s: легкий тримає плиту c унизу, поки ящик виходить з-за ґрат угорі" % name)
		_check(_two_crates_at_rope(s), "%s: поки канат натягнутий, ящики разом — сходинка біля T і вантаж на e" % name)
		_check(_locks_at_end(s), "%s: наприкінці ящики на обох замках f (угорі й у бухті)" % name)


## Ящик Y перейшов ґрати C, коли легкий стояв на плиті c.
func _light_frees_crate(s: PuzzleSolver) -> bool:
	var m := s.model
	var path := s.path()
	for i in range(1, path.size()):
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		for k in m.n_crates:
			var a := pre[PuzzleModel.S_CRATES + k]
			var b := st[PuzzleModel.S_CRATES + k]
			if a >= 0 and b >= 0 and m.cx[a] < DOOR_C_X and m.cx[b] > DOOR_C_X:
				return Vector2i(m.cx[st[Sim.LIGHT]], m.cy[st[Sim.LIGHT]]) == PLATE_C
	return false


## У кожному стані з натягнутим канатом один ящик на e, а другий — сходинка впритул до полиці T чи через клітинку.
func _two_crates_at_rope(s: PuzzleSolver) -> bool:
	var m := s.model
	var seen := false
	for step: Array in s.path():
		var st: PackedInt32Array = step[0]
		if st[PuzzleModel.S_ROPE] == 0:
			continue
		seen = true
		var on_e := false
		var at_step := false
		for k in m.n_crates:
			var c := st[PuzzleModel.S_CRATES + k]
			if c < 0:
				continue
			var cell := Vector2i(m.cx[c], m.cy[c])
			on_e = on_e or cell == PLATE_E
			var near := cell.x in [T_SHELF.x - 2, T_SHELF.x - 1, T_SHELF_X1 + 1, T_SHELF_X1 + 2]
			at_step = at_step or (near and cell.y == SEPARATOR - 1)
		if not (on_e and at_step):
			return false
	return seen


func _locks_at_end(s: PuzzleSolver) -> bool:
	var m := s.model
	var path := s.path()
	var st: PackedInt32Array = path[path.size() - 1][0]
	var cells: Array[Vector2i] = []
	for k in m.n_crates:
		var c := st[PuzzleModel.S_CRATES + k]
		if c >= 0:
			cells.append(Vector2i(m.cx[c], m.cy[c]))
	return cells.has(LOCK_UP) and cells.has(LOCK_DOWN)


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
	for p: String in ["rope0", "shelf0", "heavy_plateA", "heavy_plateB"]:
		_check(pm.props.has(p), "поріг ваги %s працює в розв'язку (%s)" % [p, pm.props])


func _test_knockouts() -> void:
	print("\n## Нокаути")
	var rows := _rows()
	var cases := [
		["без кільця", rows, PuzzleModel.BAN_RING],
		["без натягу каната", rows, PuzzleModel.BAN_GRIP],
		["без поштовху ящика", rows, PuzzleModel.BAN_PUSH],
		["без ящика за ґратами", F.set_cells(rows, [[CRATE_Y.x, CRATE_Y.y, "."]]), 0],
		["без другого ящика", F.set_cells(rows, [[CRATE_X.x, CRATE_X.y, "."]]), 0],
		["крихка полиця — стіна", F.set_cells(rows, [[FRAGILE.x, FRAGILE.y, "#"]]), 0],
	]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var s := _solve(c[1], mode, c[2])
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s (%s) — не розв'язується (%s)" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", s.status])


## Оцінка пасток (room_traps.gd). Задумані пастки мають бути серед знайдених: ящик на нижній замок зарано (крізь полицю,
## нерозв'язно: угорі для каната потрібні два ящики), важкий стрибає в пролом зарано (нерозв'язно) і ящик на верхній
## замок зарано (оборотно, втрата 2).
func _test_traps() -> void:
	print("\n## Пастки рішення")
	var rep: TR.Report = TR.analyze(_rows())
	print("  втрата ≥ %d: %s" % [TR.LOSS_MIN, rep.summary()])
	for t in rep.traps:
		print("    ", t)
	_check(rep.ok, "повний обхід станів вміщається (%s)" % rep.why)
	_check(rep.traps.size() >= MIN_TRAPS, "пасток із втратою ≥ %d: %d ≥ %d" % [TR.LOSS_MIN, rep.traps.size(), MIN_TRAPS])
	var lock_down := "(%d,%d) натиснута" % [LOCK_DOWN.x, LOCK_DOWN.y]
	var lock_up := "(%d,%d) натиснута" % [LOCK_UP.x, LOCK_UP.y]
	var crate_early := false
	var heavy_early := false
	var up_early := false
	for t in rep.traps:
		var dead := t.contains("нерозв'язно")
		if t.begins_with("push(H,ящик") and t.contains(lock_down) and t.contains("полиця зламана") and dead:
			crate_early = true
		if t.begins_with("break(H)") and dead:
			heavy_early = true
		if t.contains(lock_up) and not dead:
			up_early = true
	_check(crate_early, "пастка: ящик на нижній замок крізь полицю зарано — нерозв'язно")
	_check(heavy_early, "пастка: важкий стрибає в пролом зарано — нерозв'язно")
	_check(up_early, "пастка: ящик на верхній замок зарано — оборотно")


# --- Sim ------------------------------------------------------------------------------

## Розв'язок у Sim (pool_sim): кроки консервативного розв'язку (кільце — із запасом для геймпада, ring_margin), потім
## фініш. Хват: модель ставить сходинку й через клітинку від полиці T, а маршрут pool_sim (route) з ящика на уступ лише
## впритул — тоді важкий спершу стає на ящик, а далі звичайний хват (стрибок з ящика до полиці).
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
	run.ring_margin = true
	run.settle(5)
	var path := s.path()
	for i in range(1, path.size()):
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		res.steps += 1
		var why := PS._do(run, m, pre, st, a)
		if why != "" and PuzzleModel.act_kind(a) == PuzzleModel.A_GRIP:
			var d := PuzzleModel.act_dest(a)
			why = _grip_from_crate(run, Vector2i(m.cx[d], m.cy[d]))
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


## Важкий стає на ящик-сходинку біля полиці T і звідти береться за канат у cell. "" — вдалося.
func _grip_from_crate(run: PS.Run, cell: Vector2i) -> String:
	for c in run.w.crates:
		var cc := PS.cell_of(c)
		if cc.y != SEPARATOR - 1 or not cc.x in [T_SHELF.x - 2, T_SHELF.x - 1, T_SHELF_X1 + 1, T_SHELF_X1 + 2]:
			continue
		var f := run.fork()
		if PS.walk(f, Sim.HEAVY, cc + Vector2i(0, -1)) and PS.grip(f, cell):
			run.w = f.w
			run.log = f.log
			run.gripping = true
			return ""
	return "важкий не взявся за канат у %s і з ящика-сходинки" % cell


func _test_sim_solution() -> void:
	print("\n## Розв'язок у Sim")
	var res := _play(_rows())
	print("  кроків розв'язку %d, кадрів Sim %d (%.1f с гри)" % [res.steps, res.ticks, res.ticks * Sim.STEP])
	for n in res.notes:
		print("    ", n)
	_check(res.ok, "розв'язок завершує кімнату в Sim (зірка й обоє у виході) %s" % res.failed_what)
	_check(res.ok and PS.replay_completes(_rows(), [], res.log), "повтор журналу вводу завершує кімнату (детермінізм)")


## Полиця початку каната (h5 над манежем) — лише кільцем: з підлоги манежу стрибком, пірамідою (вона можлива лише після
## скиду важкого — надмножина), ударом пузом не дістати. Ящика в манежі, крім бухти, не буває — без дій «з ящика».
func _test_ledge_needs_ring() -> void:
	var kinds: Array = RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]
	var skip := func(_cx: float, g: float) -> bool: return g <= LEDGE_TOP * T + 0.5
	var found: String = RB.light_cell({"rows": _rows(), "latch": []}, LEDGE, kinds, skip)
	_check(found == "", "полицю каната без кільця з підлоги манежу не дістати %s" % found)


## Зірка — лише канатом: з підлоги (h7 над ямою під канатом; лівий закуток манежу — лише для легкого) не дістати навіть
## з ящика й навіть із відчиненими дверима A.
func _test_star_needs_rope() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	# Пропускаємо точки, де «найнижча підлога» — сама полиця каната чи зірки
	var skip := func(_cx: float, g: float) -> bool: return g <= LEDGE_TOP * T + 0.5
	var found: String = RB.light_cell({"rows": _rows(), "latch": []}, STAR, kinds, skip)
	_check(found == "", "зірку без каната з підлоги не дістати %s" % found)
	var open := F.set_cells(_rows(), [[DOOR_A.x, DOOR_A.y, "."]])
	found = RB.light_cell({"rows": open, "latch": []}, STAR, kinds, skip)
	_check(found == "", "зірку без каната з підлоги не дістати й з відчиненими дверима A %s" % found)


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


## Легкий з полиці каната біжить до каната (провислого: важкий не тримає; двері A відчинені — ящик на e), стрибає на
## кроці j (-1 — без стрибка) і робить ривок на кроці польоту d (-1 — без ривка). До полиці зірки не має дістати: канат
## 10 тайлів у коридорі заввишки 1.
func _test_rope_dash() -> void:
	var tries := 0
	var hit := ""
	var best := 0.0
	var js: Array = range(-1, 25) if slow else [-1, 0, 3, 6, 9, 12, 16, 20]
	var ds: Array = range(-1, 40) if slow else range(-1, 40, 3)
	for sx: float in [5.5, 6.5, 7.5, 8.0, 8.5]:
		for j: int in js:
			for d: int in ds:
				tries += 1
				var w := Sim.new(LevelData.parse(_rows()))
				_place(w.crates[1], (PLATE_E.x + 0.5) * T, (PLATE_E.y + 1) * T)
				var light := w.players[Sim.LIGHT]
				_place(light, sx * T, LEDGE_TOP * T)
				for i in 4:
					w.step([IDLE, IDLE])
				var air := -1
				for i in 240:
					if air >= 0:
						air += 1
					elif not light.on_ground:
						air = 0
					w.step([IDLE, {"move_x": 1.0, "jump": j >= 0 and i >= j, "dash": air == d}])
					if light.bottom() <= LEDGE_TOP * T + 0.5:
						best = maxf(best, (light.x + light.w) / T)
					if light.on_ground and light.x + light.w > STAR_LEDGE_X * T and light.bottom() <= LEDGE_TOP * T + 0.5:
						hit = "старт %.1f, стрибок %d, ривок %d" % [sx, j, d]
						break
					if light.bottom() > (LEDGE_TOP + 1) * T:
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "ривком з полиці через провислий канат до зірки не долетіти (%d спроб, найдалі правий край %.2f, " % [
			tries, best] + "полиця зірки з %d) %s" % [STAR_LEDGE_X, hit])


## На полицю T (h3) важкий вилазить лише з ящика: сам, з голови легкого (надмножина: легкого вгорі не буває), з голови
## легкого в стрибку — ні. Зліва (карта як є) і справа (дзеркальна карта).
func _test_t_needs_crate() -> void:
	var found: String = RB.heavy_ledge({"rows": _rows(), "latch": []}, T_SHELF.y * T, T_SHELF.x * T, RB.HEAVY_KINDS)
	_check(found == "", "полиця T без ящика зліва недосяжна для важкого %s" % found)
	var mir := GraphGenerator.mirror_rows(_rows())
	var mx := mir[0].length() - 1 - T_SHELF_X1
	found = RB.heavy_ledge({"rows": mir, "latch": []}, T_SHELF.y * T, mx * T, RB.HEAVY_KINDS)
	_check(found == "", "полиця T без ящика справа недосяжна для важкого %s" % found)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
