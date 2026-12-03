extends SceneTree
## «Під куполом» (room.big_top.title) — друга ручна складна кімната (ADR-0013): один ящик у трьох ролях по черзі (тримач
## люка D, сходинка до T, ключ виходу крізь крихку полицю) і пастки рішення. Перевіряє: розмір і компактність; розв'язувач
## (консервативно й дозвільно) розв'язує, і в розв'язку ящик по черзі на плиті h, біля Q (сходинка), на плиті e в підвалі,
## а легкий злітає кільцем; метрика — «складна» й не нижча за «Живий ключ»; нокаути (без ліфта, кільця, натягу, поштовху,
## без ящика, із полицею-стіною — не розв'язується); оцінку пасток (tests/room_traps.gd) для цієї кімнати й «Живого ключа» і
## наявність задуманих пасток; розв'язок, перекладений у ввід Sim (tests/pool_sim.gd), завершує кімнату разом із зіркою;
## обходи в Sim: кільце зі входу в комин і з дна u (навіть із відчиненим люком), кільце з верху u з зачиненим люком,
## поміст P без кільця, зірка без каната (зокрема ривком із P через провислий канат), полиця Q без ящика.
## Повний перебір обходів — з DUO_SLOW_TESTS=1, без нього — прорідженою сіткою.

const F := preload("res://tests/solver_fixtures.gd")
const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")
const TR := preload("res://tests/room_traps.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const TITLE := "room.big_top.title"
const T := LevelData.TILE
const IDLE := {}

## Межі кадру (ADR-0013, графовий генератор): кімната не вища за 20 рядків, бажано не ширша за 40.
const MAX_ROWS := 20
const MAX_COLS := 40
## Скільки пасток (хибних правдоподібних ходів із втратою ≥ 2 або нерозв'язних, room_traps.gd) щонайменше має бути.
const MIN_TRAPS := 2

## Геометрія карти (колонки й рядки), на яку спираються перевірки.
const RING := Vector2i(3, 2)          # кільце над краєм помосту P
const P_CELL := Vector2i(7, 4)        # клітинка на помості P (туди легкий потрапляє лише кільцем)
const P_X1 := 9                       # остання колонка помосту P
const CORRIDOR_TOP := 5               # рядок верху помосту, каната й R (низ легкого на них)
const R_X := 20                       # перша колонка уступу R із зіркою
const ENTRANCE := Vector2i(3, 10)     # нижня клітинка входу в комин (2 заввишки)
const U_X := 1                        # перша колонка платформи u (2 завширшки)
const U_TOP := 9                      # рядок платформи u нагорі (легкий стоїть на її верху)
const U_LOW := 13                     # рядок платформи u на дні
const V_X := 5                        # перша колонка платформи v
const V_EQ := 14                      # рядок платформи v у рівновазі (урівень із підлогою)
const PLATE_H := Vector2i(18, 13)     # важка плита h (люк D), впритул до брами B
const B_X := 19                       # колонка брами B (між зонами L і R)
const Q_SHELF := Vector2i(9, 11)      # ліва колонка й рядок верху полиці Q з зоною T (h3)
const Q_STEP := Vector2i(13, 13)      # клітинка ящика-сходинки до Q у розв'язку
const PLATE_E := Vector2i(22, 16)     # важка плита e в підвалі під крихкою полицею
const SHELF := Vector2i(22, 14)       # крихка полиця (2 завширшки)
const CRATE := Vector2i(13, 13)       # рідна клітинка ящика
const TUNNEL := Vector2i(8, 15)       # дно лазу легкого в підвал
const S_FLOOR := 14                   # рядок підлоги зони L (верх)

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
	_test_ring_needs_lift()
	_test_hatch_blocks_ring()
	_test_p_needs_ring()
	_test_rope_dash()
	_test_star_needs_rope()
	_test_q_needs_crate()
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
	# Після неї в кінець списку додаються нові ручні складні кімнати, тож перевіряємо лише порядок відносно «Живого ключа»
	_check(i > F.room_index("room.living_key.title"), "кімната після «Живого ключа» (номер %d)" % (i + 1))
	var rows := _rows()
	var lvl := LevelData.parse(rows)
	_check(lvl.errors.is_empty(), "розбирається без помилок %s" % [lvl.errors])
	_check(rows.size() <= MAX_ROWS and rows[0].length() <= MAX_COLS, "розмір %d×%d ≤ %d×%d" % [rows[0].length(),
			rows.size(), MAX_COLS, MAX_ROWS])
	var dx := GraphGenerator.max_link_dx(rows)
	_check(dx <= GraphGenerator.MAX_LINK_DX, "плита ↔ двері, канат ↔ T, u ↔ v не далі за %d тайлів (найдалі %d)" % [
			GraphGenerator.MAX_LINK_DX, dx])
	_check(lvl.stars.size() == 1 and lvl.crate_cells.size() == 1, "одна зірка й один ящик (на три ролі)")
	_check(lvl.rings.size() == 1 and lvl.lifts.size() == 1 and lvl.ropes.size() == 1 and lvl.fragiles.size() == 1,
			"по одному кільцю, ліфту, канату й крихкій полиці")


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
		_check(_crate_roles(s), "%s: ящик по черзі на плиті h, сходинкою біля Q і на плиті e в підвалі" % name)


## Ящик у розв'язку побував на h, потім у клітинці сходинки до Q, потім на e — саме в такому порядку.
func _crate_roles(s: PuzzleSolver) -> bool:
	var m := s.model
	var want: Array[Vector2i] = [PLATE_H, Q_STEP, PLATE_E]
	var k := 0
	for step: Array in s.path():
		var st: PackedInt32Array = step[0]
		var c := st[PuzzleModel.S_CRATES]
		if k < want.size() and c >= 0 and Vector2i(m.cx[c], m.cy[c]) == want[k]:
			k += 1
	return k == want.size()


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
	for p: String in ["lift0", "rope0", "shelf0", "heavy_plateA", "heavy_plateD"]:
		_check(pm.props.has(p), "поріг ваги %s працює в розв'язку (%s)" % [p, pm.props])
	var lk := F.solve_room(F.room_index("room.living_key.title"), CONS)
	var lm := PuzzleMetrics.compute(lk, false)
	_check(pm.score >= lm.score, "бал не нижчий за «Живий ключ» (%.1f ≥ %.1f)" % [pm.score, lm.score])


func _test_knockouts() -> void:
	print("\n## Нокаути")
	var rows := _rows()
	var cases := [
		["без ліфта", rows, PuzzleModel.BAN_LIFT],
		["без кільця", rows, PuzzleModel.BAN_RING],
		["без натягу каната", rows, PuzzleModel.BAN_GRIP],
		["без поштовху ящика", rows, PuzzleModel.BAN_PUSH],
		["без ящика", _with_cells(rows, [[CRATE.x, CRATE.y, "."]]), 0],
		["крихка полиця — стіна", _with_cells(rows, [[SHELF.x, SHELF.y, "#"], [SHELF.x + 1, SHELF.y, "#"]]), 0],
	]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var s := _solve(c[1], mode, c[2])
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s (%s) — не розв'язується (%s)" % [c[0],
					"дозвільно" if mode == PERM else "консервативно", s.status])


## Оцінка пасток (room_traps.gd): тут і в «Живому ключі» для порівняння. Задумані пастки мають бути серед знайдених:
## ящик на крихку полицю зарано (вихід відчиняється, а сходинки до T вже немає — нерозв'язно) і ящик крізь B зарано
## (оборотно: повертати назад, поки легкий тримає b).
func _test_traps() -> void:
	print("\n## Пастки рішення")
	var rep: TR.Report = TR.analyze(_rows())
	var rep1: TR.Report = TR.analyze(_rows(), [], CONS, 1)
	var lk_rows := PackedStringArray(Rooms.LIST[F.room_index("room.living_key.title")].rows)
	var lk: TR.Report = TR.analyze(lk_rows)
	var lk1: TR.Report = TR.analyze(lk_rows, [], CONS, 1)
	print("  «Під куполом», втрата ≥ %d: %s" % [TR.LOSS_MIN, rep.summary()])
	for t in rep.traps:
		print("    ", t)
	print("  «Під куполом», втрата ≥ 1: %s" % rep1.summary())
	print("  «Живий ключ», втрата ≥ %d: %s" % [TR.LOSS_MIN, lk.summary()])
	for t in lk.traps:
		print("    ", t)
	print("  «Живий ключ», втрата ≥ 1: %s" % lk1.summary())
	_check(rep.ok and lk.ok, "повний обхід станів вміщається (%s %s)" % [rep.why, lk.why])
	_check(rep.traps.size() >= MIN_TRAPS, "пасток із втратою ≥ %d: %d ≥ %d" % [TR.LOSS_MIN, rep.traps.size(), MIN_TRAPS])
	var shelf_early := false
	for t in rep.traps:
		if t.contains("полиця зламана") and t.contains("двері відчиняються") and t.contains("нерозв'язно") \
				and t.begins_with("push(H,ящик0)"):
			shelf_early = true
	_check(shelf_early, "пастка: ящик на крихку полицю зарано (вихід відчиняється) — нерозв'язно")
	var b_early := false
	for t in rep1.traps:
		if t.contains("ящик0 пройшов двері") and not t.contains("нерозв'язно"):
			b_early = true
	_check(b_early, "пастка: ящик крізь браму B зарано — оборотно (переробити)")


# --- Sim ------------------------------------------------------------------------------

## Розв'язок у Sim (pool_sim): кроки консервативного розв'язку (кільце — із запасом для геймпада, ring_margin), потім
## фініш. Легкий наприкінці стоїть на плиті b, і маршрут pool_sim (route) повів би його крізь браму B, яка зачиниться,
## щойно він зійде з плити. Тож спершу легкий іде на дно лазу в підвал, а далі — звичайний фініш pool_sim.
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
	# Кільце — із запасом для геймпада (як у пулі: щонайменше половина простих спроб гравця вдається)
	run.ring_margin = true
	run.settle(5)
	var path := s.path()
	for i in range(1, path.size()):
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		res.steps += 1
		var why := PS._do(run, m, pre, st, a)
		if why != "":
			res.failed_at = i
			res.failed_what = "крок %d %s: %s" % [i, PS._act_text(m, a), why]
			break
		PS._compare(run, m, st, i, a, res.notes)
	if res.failed_at < 0:
		run.gripping = false
		if not PS.walk(run, Sim.LIGHT, TUNNEL):
			res.failed_what = "легкий не дійшов до лазу %s, стоїть у %s" % [TUNNEL, PS.cell_of(run.w.players[Sim.LIGHT])]
		else:
			var why := PS._finish(run)
			if why != "":
				res.failed_what = "вихід: %s" % why
	res.ok = run.w.completed
	res.log = run.log
	res.ticks = run.log.size()
	return res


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


## Світ: ящик на h (люк D відчинено), якщо hatch_open, інакше — на рідній клітинці; важкий на v (u нагорі), якщо
## heavy_on_v, інакше — далеко праворуч.
func _world(hatch_open: bool, heavy_on_v: bool) -> Sim:
	var w := Sim.new(LevelData.parse(_rows()))
	var c: Sim.Body = w.crates[0]
	if hatch_open:
		_place(c, (PLATE_H.x + 0.5) * T, (PLATE_H.y + 1) * T)
	var h := w.players[Sim.HEAVY]
	if heavy_on_v:
		_place(h, (V_X + 1.0) * T, V_EQ * T)
	else:
		_place(h, 15.5 * T, S_FLOOR * T)
	return w


## Спроба легкого дістати кільце: стрибок (j — з якого кроку тримати стрибок, -1 — без стрибка), з кроку aim цілиться
## батогом (тримає Y WHIP_TAP_STEPS + 2 кроків, ведучи стік на кільце), далі кермує до помосту P. Вертає (батіг зачепив
## кільце, легкий хоч раз стояв на помості) як 0/1.
func _ring_try(w: Sim, j: int, aim: int, dx: float) -> Vector2i:
	var l := w.players[Sim.LIGHT]
	var hold := Sim.WHIP_TAP_STEPS + 2
	var aimed := 0
	var hit := false
	var on_p := false
	for t in 160:
		var inp := {}
		if j >= 0:
			inp["jump"] = t >= j and (t == j or (not l.on_ground and l.vy < 0.0))
		inp["move_x"] = dx
		if t >= aim and aimed <= hold:
			var rc := w.ring_center(0)
			var d := (rc - Vector2(l.x + l.w / 2, l.y + l.h / 2)).normalized()
			if aimed < hold:
				inp["ability"] = true
				inp["move_x"] = d.x
				inp["move_y"] = d.y
			aimed += 1
		elif aimed > hold and not l.pulled():
			inp["move_x"] = clampf(((P_CELL.x + 0.5) * T - (l.x + l.w / 2)) / 4.0, -1.0, 1.0)
		w.step([IDLE, inp])
		if l.ring_pull >= 0:
			hit = true
		if l.on_ground and absf(l.bottom() - CORRIDOR_TOP * T) < 0.5 and l.x + l.w > 3 * T:
			on_p = true
	return Vector2i(int(hit), int(on_p))


## Кільце — лише з верху u: зі входу в комин, з дна u (порожня v) і з підлоги біля входу батіг не дістає, навіть коли люк
## D відчинено (ящик на h). Позитивний контроль: з верху u (важкий на v) з відчиненим люком — дістає й стає на P.
func _test_ring_needs_lift() -> void:
	var tries := 0
	var hit := ""
	var js: Array = range(-1, 12) if slow else [-1, 0, 4, 8]
	var aims: Array = range(0, 40, 2) if slow else range(0, 40, 4)
	# Старт: клітинка входу, платформа u (легкий сам — вона осідає на дно), підлога біля входу; третє — рух під час стрибка
	var starts := [[ENTRANCE.x + 0.5, (ENTRANCE.y + 1) * T, 0.0], [ENTRANCE.x + 0.5, (ENTRANCE.y + 1) * T, -1.0],
			[U_X + 0.5, (U_LOW - 3) * T, 0.0], [U_X + 1.5, (U_LOW - 3) * T, 0.0],
			[4.5, S_FLOOR * T, 0.0], [4.5, S_FLOOR * T, -1.0]]
	var low := 0
	for sp: Array in starts:
		for j: int in js:
			for aim: int in aims:
				tries += 1
				var w := _world(true, false)
				var l := w.players[Sim.LIGHT]
				_place(l, float(sp[0]) * T, float(sp[1]))
				for i in 150:
					w.step([IDLE, IDLE])
				if absf(l.bottom() - U_LOW * T) < 1.0:
					low += 1
				var r := _ring_try(w, j, aim, float(sp[2]))
				if r.x or r.y:
					hit = "старт (%.1f, %.1f), стрибок %d, приціл %d" % [float(sp[0]), float(sp[1]) / T, j, aim]
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(low > 0, "легкий сам на u осідає з нею на дно (%d спроб з дна)" % low)
	_check(hit == "", "кільце не дістати зі входу в комин, з дна u й з підлоги, навіть із відчиненим люком (%d спроб) %s" % [
			tries, hit])
	var ok := false
	for j: int in [0, 2, 4]:
		for aim: int in range(0, 30, 2):
			var w := _top_of_u(true)
			if w == null:
				continue
			if _ring_try(w, j, aim, 0.0).y:
				ok = true
				break
		if ok:
			break
	_check(ok, "з верху u (важкий на v) з відчиненим люком легкий дістає кільце й стає на поміст P")


## Легкий на верху u: важкий на v, легкий падає на u згори й чекає, поки вона доїде нагору. null — не вийшло.
func _top_of_u(hatch_open: bool) -> Sim:
	var w := _world(hatch_open, true)
	var l := w.players[Sim.LIGHT]
	_place(l, (U_X + 1.0) * T, (U_LOW - 3) * T)
	for i in 240:
		w.step([IDLE, IDLE])
	return w if l.on_ground and absf(l.bottom() - U_TOP * T) < 1.0 else null


## Люк D зачинено (ящик не на h): з верху u легкий не стрибне й батогом не дістане кільця.
func _test_hatch_blocks_ring() -> void:
	var hit := ""
	var tries := 0
	for j: int in [-1, 0, 3, 6]:
		for aim: int in range(0, 40, 2 if slow else 4):
			tries += 1
			var w := _top_of_u(false)
			if w == null:
				_check(false, "легкий не став на верх u")
				return
			var r := _ring_try(w, j, aim, 0.0)
			if r.x or r.y:
				hit = "стрибок %d, приціл %d" % [j, aim]
				break
		if hit != "":
			break
	_check(hit == "", "з зачиненим люком D кільця з верху u не дістати (%d спроб) %s" % [tries, hit])


## Поміст P (плита b, початок каната) — лише кільцем: з підлоги зони L і з усієї зони L, піднятої до висоти полиці Q
## (надмножина: стрибки, піраміда, удар пузом, з ящика, з ривком) легкий не торкається P.
func _test_p_needs_ring() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	# Комин пропускаємо: там легкий без важкого (піраміди немає), а кільце перевіряють окремі тести
	var skip := func(cx: float, _g: float) -> bool: return cx < (U_X + 2) * T
	var found: String = RB.light_cell({"rows": _rows(), "latch": []}, P_CELL, kinds, skip)
	_check(found == "", "поміст P без кільця з підлоги не дістати %s" % found)
	var raised := _rows()
	for y in range(Q_SHELF.y, S_FLOOR):
		var cells := []
		for x in range(4, B_X):
			if not _in_v_shaft(x, y):
				cells.append([x, y, "#"])
		raised = _with_cells(raised, cells)
	# Ящика на полиці Q не буває (туди його не підняти) — без дій «з ящика»
	var no_crate: Array = kinds.filter(func(k: int) -> bool: return not k in RB.CRATE_LIGHT_KINDS)
	found = RB.light_cell({"rows": raised, "latch": []}, P_CELL, no_crate, skip)
	_check(found == "", "поміст P без кільця з висоти полиці Q (h3) не дістати %s" % found)


## Клітинка шахти v (платформа ходить на LIFT_REACH угору від рівноваги): піднятій підлозі туди не можна.
func _in_v_shaft(x: int, y: int) -> bool:
	return x >= V_X and x <= V_X + 1 and y >= V_EQ - LevelData.LIFT_REACH


## Легкий із помосту P біжить до каната (провислого: важкий не тримає), стрибає на кроці j (-1 — без стрибка) і робить
## ривок на кроці польоту d (-1 — без ривка). До R не має дістати: канат 10 тайлів у коридорі заввишки 1.
func _test_rope_dash() -> void:
	var tries := 0
	var hit := ""
	var best := 0.0
	var js: Array = range(-1, 25) if slow else [-1, 0, 3, 6, 9, 12, 16, 20]
	var ds: Array = range(-1, 40) if slow else range(-1, 40, 3)
	for sx: float in [4.5, 6.5, 8.0, 8.5, 9.0, 9.5]:
		for j: int in js:
			for d: int in ds:
				tries += 1
				var w := Sim.new(LevelData.parse(_rows()))
				var light := w.players[Sim.LIGHT]
				_place(light, sx * T, CORRIDOR_TOP * T)
				for i in 4:
					w.step([IDLE, IDLE])
				var air := -1
				for i in 240:
					if air >= 0:
						air += 1
					elif not light.on_ground:
						air = 0
					w.step([IDLE, {"move_x": 1.0, "jump": j >= 0 and i >= j, "dash": air == d}])
					if light.bottom() <= CORRIDOR_TOP * T + 0.5:
						best = maxf(best, (light.x + light.w) / T)
					if light.on_ground and light.x >= R_X * T and light.bottom() <= CORRIDOR_TOP * T + 0.5:
						hit = "старт %.1f, стрибок %d, ривок %d" % [sx, j, d]
						break
					if light.bottom() > (CORRIDOR_TOP + 1) * T:
						break
				if hit != "":
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "ривком з P через провислий канат до R не долетіти (%d спроб, найдалі правий край %.2f, R з %d) %s" % [
			tries, best, R_X, hit])


## Зірка на R — лише канатом: з підлоги зон L і R, підвалу й з висоти полиці Q (надмножина) не дістати.
func _test_star_needs_rope() -> void:
	var kinds: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	# Пропускаємо точки, де «найнижча підлога» — сам коридор (над P, канатом і R)
	var skip := func(_cx: float, g: float) -> bool: return g <= CORRIDOR_TOP * T + 0.5
	var found: String = RB.light_star({"rows": _rows(), "latch": []}, 0, kinds)
	_check(found == "", "зірку без каната з підлоги не дістати %s" % found)
	var raised := _rows()
	for y in range(Q_SHELF.y, S_FLOOR):
		var cells := []
		for x in range(4, 27):
			if x != B_X and not _in_v_shaft(x, y):
				cells.append([x, y, "#"])
		raised = _with_cells(raised, cells)
	var no_crate: Array = kinds.filter(func(k: int) -> bool: return not k in RB.CRATE_LIGHT_KINDS)
	found = RB.light_cell({"rows": raised, "latch": []}, Vector2i(22, 4), no_crate, skip)
	_check(found == "", "зірку без каната з висоти полиці Q (h3) не дістати %s" % found)


## На полицю Q (h3) важкий вилазить лише з ящика: сам, з голови легкого, з голови легкого в стрибку — ні. Зліва (карта як є)
## і справа (дзеркальна карта).
func _test_q_needs_crate() -> void:
	var found: String = RB.heavy_ledge({"rows": _rows(), "latch": []}, Q_SHELF.y * T, Q_SHELF.x * T, RB.HEAVY_KINDS)
	_check(found == "", "полиця Q без ящика зліва недосяжна для важкого %s" % found)
	var mir := GraphGenerator.mirror_rows(_rows())
	var mx := mir[0].length() - 1 - (Q_SHELF.x + 2)
	found = RB.heavy_ledge({"rows": mir, "latch": []}, Q_SHELF.y * T, mx * T, RB.HEAVY_KINDS)
	_check(found == "", "полиця Q без ящика справа недосяжна для важкого %s" % found)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
