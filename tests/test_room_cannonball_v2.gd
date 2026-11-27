extends SceneTree
## «Гарматне ядро II» (v2, docs/design/puzzles-v2.md): структура, задуманий розв'язок «як гравці», хибні
## шляхи, обходи (старі з v1 і нові з механік v2), детермінізм.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const RB := preload("res://tests/room_bypass.gd")

const FLOOR := 20     # верх підлоги підвалу (дошка) — 20 * T
const MAIN := 16      # верх головної підлоги h 4 — 16 * T
const CHAMBER := 13   # верх підлоги камери T h 7 — 13 * T
const TOWER := 12     # верх вежі h 8 — 12 * T
const ROOF := 9       # верх даху над комином h 11 — 9 * T
const HATCH := 14     # колонка люка A (над зовнішньою клітинкою правого краю дошки)
const CHIMNEY := 10   # перша колонка комина (над лівим краєм дошки)
const V_COL := 16     # колонка платформи v (вежа — її верхнє положення)
const U_COL := 24     # перша колонка платформи u (2 тайли; нижнє положення — підлога підвалу)
const PLATE_A := 18   # колонка плити a на краю вежі
const PLATE_E := 27   # колонка важкої плити e в кишені підвалу
const STEP_COL := 19  # сходинка h 5 на головній підлозі біля краю вежі
const LIFT_UP := LevelData.LIFT_REACH * T # lift_offset, коли u внизу, а v угорі (на вежі)

var failures := 0


func _init() -> void:
	_test_structure()
	_test_solvable()
	_test_counterweights()
	_test_pyramid_escape()
	_test_light_left_below()
	_test_heavy_leaves_early()
	_test_early_trigger()
	_test_launch_numbers()
	_test_throw_window()
	_test_rocking_blocked()
	_test_duo_rocking_long()
	_test_light_ballast_too_low()
	_test_heavy_no_way_in()
	_test_star_needs_throw()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Структура --------------------------------------------------------------

## Дошка в підвалі під комином і люком; ліфт: v (1 тайл) ходить від головної підлоги до вежі, u (2 тайли) — від
## головної підлоги до підлоги підвалу; плити a (вежа) і e (важка, підвал) відчиняють комин і люк; між шахтою
## люка й шахтою v — стіна; підвал досяжний лише шахтою u; комин, камера, дах, лаз, завіса й зірка — як у v1.
func _test_structure() -> void:
	var lvl := _level()
	_check(lvl.errors.is_empty() and lvl.rules == LevelData.RULES_V2, "кімната v2 без помилок розбору %s" % str(lvl.errors))
	_check(lvl.rings.is_empty() and lvl.ropes.is_empty() and lvl.fragiles.is_empty() and lvl.kettlebell_cell == Vector2i(-1, -1),
			"кілець, каната, крихких полиць і гирі немає: батіг і Y важкого тут нічого не роблять")
	var board: Dictionary = lvl.seesaws[0]
	_check(lvl.seesaws.size() == 1 and int(board.x0) == CHIMNEY and int(board.len) == 5 and int(board.row) == FLOOR - 1,
			"дошка в колонках 10–14 на підлозі підвалу")
	var cols := lvl.doors.map(func(d): return [int(d.letter), int(d.x), int(d.y0), int(d.h)])
	_check(cols == [[0, CHIMNEY, 15, 2], [0, CHIMNEY + 1, 15, 2], [0, HATCH, TOWER, 1]],
			"двері A: дно комина (2 × 2) і люк на вежі над правим краєм дошки (%s)" % str(cols))
	var plates := lvl.plates.map(func(pl): return [int(pl.letter), pl.cell, bool(pl.heavy)])
	_check(plates == [[0, Vector2i(PLATE_A, TOWER - 1), false], [0, Vector2i(PLATE_E, FLOOR - 1), true]],
			"плити: звичайна a на краю вежі й важка e (літера a) у кишені підвалу (%s)" % str(plates))
	_check(lvl.lifts.size() == 1, "один ліфт")
	var u := lvl.lift_seg(0, 0)
	var v := lvl.lift_seg(0, 1)
	var r := LevelData.LIFT_REACH
	_check(int(v.x0) == V_COL and int(v.len) == 1 and int(v.row) - r == TOWER and int(v.row) + r == MAIN,
			"v — 1 тайл: угорі врівень з вежею (h 8), унизу — з головною підлогою (h 4), у рівновазі h 6")
	_check(int(u.x0) == U_COL and int(u.len) == 2 and int(u.row) - r == MAIN and int(u.row) + r == FLOOR,
			"u — 2 тайли (важкий і ящик): угорі врівень з головною підлогою, унизу — з підлогою підвалу")
	_check(lvl.crate_cells == [Vector2i(V_COL, 13), Vector2i(21, MAIN - 1)], "ящик A на платформі v, ящик B на головній підлозі")
	_check(lvl.solid_at(STEP_COL, MAIN - 1) and not lvl.solid_at(STEP_COL, MAIN - 2) and not lvl.solid_at(STEP_COL - 1, MAIN - 1),
			"сходинка h 5 біля краю вежі: легкий з неї на вежу (h 8), важкий — ні")
	var wall := true
	for y in range(TOWER, 18):
		wall = wall and lvl.solid_at(HATCH + 1, y)
	_check(wall and not lvl.solid_at(V_COL, MAIN) and lvl.solid_at(V_COL, MAIN + 1),
			"стіна між шахтою люка й шахтою v; під нижнім положенням v — виїмка на 1 тайл, далі тверде")
	var chimney := true
	for y in range(ROOF + 1, 15):
		for x in [CHIMNEY, CHIMNEY + 1]:
			chimney = chimney and not lvl.solid_at(x, y)
		chimney = chimney and lvl.solid_at(CHIMNEY + 2, y)
	chimney = chimney and lvl.solid_at(CHIMNEY, ROOF) and lvl.solid_at(CHIMNEY + 1, ROOF) and lvl.solid_at(HATCH, ROOF)
	_check(chimney, "комин заввишки 5 над дверима, дах на h 11 і над люком")
	_check(not lvl.solid_at(9, CHAMBER - 1) and not lvl.solid_at(9, CHAMBER - 2) and lvl.solid_at(9, CHAMBER - 3) \
			and lvl.solid_at(9, CHAMBER), "вікно з комина в камеру заввишки рівно 2 (важкий проходить)")
	var crawl := true
	for x in range(8, 12):
		crawl = crawl and lvl.solid_at(x, ROOF - 2) and not lvl.solid_at(x, ROOF - 1)
	for y in range(1, ROOF):
		crawl = crawl and lvl.solid_at(7, y)
	_check(crawl and not lvl.solid_at(7, ROOF), "над дахом лаз заввишки 1, завіса від стелі до h 11")
	var star: Vector2i = lvl.stars[0]
	_check(lvl.stars.size() == 1 and star.x < 7 and lvl.solid_at(star.x, star.y + 1) and CHAMBER - (star.y + 1) == 7,
			"зірка за завісою на 7 вище за камеру")
	var zone_ok := not lvl.zone_areas.is_empty()
	for a in lvl.zone_areas:
		var zr: Rect2i = a.rect
		zone_ok = zone_ok and a.kind == LevelData.ZONE_THROW and zr.position.y + zr.size.y == CHAMBER \
				and zr.position.x + zr.size.x <= 7
	_check(zone_ok and lvl.exit_cells.all(func(e): return e.x < 7 and e.y < CHAMBER), "зона кидка й вихід у камері")
	var floor_ok := true
	for x in lvl.width:
		floor_ok = floor_ok and lvl.solid_at(x, lvl.height - 1)
	_check(floor_ok, "низ карти суцільний (без прірв-телепортів)")
	# Без ліфта з головної підлоги до підвалу не дістатися: шахти платформ рахуємо стінами
	var seen := _flood(lvl, Vector2i(33, MAIN - 1))
	_check(not seen.has(Vector2i(11, FLOOR - 1)) and not seen.has(Vector2i(PLATE_E, FLOOR - 1)) \
			and not seen.has(Vector2i(HATCH, FLOOR - 2)), "підвал (дошка, плита e) — лише через шахту u")


## Розв'язок «як гравці»: легкий на ящик A на v → важкий штовхає ящик B на u і стає поруч: 4 > 3, u з обома
## їде в підвал, v з ящиком і легким — на вежу → легкий штовхає ящик з v на вежу й на зачинений люк (важкий
## чекає на u) → важкий зіштовхує ящик B на важку плиту e і йде на лівий край дошки → легкий стає на a: люк
## і комин відчиняються, ящик падає на 7 тайлів, важкий злітає в ритм комином у камеру → легкий дахом і лазом
## у камеру → кидок по зірку → вихід.
func _test_solvable() -> void:
	var w := _sim()
	var heavy := w.players[0]
	var light := w.players[1]
	var crate_a := w.crates[0]
	var crate_b := w.crates[1]
	_settle(w, 90)
	_check(w.lift_offset[0] == -LIFT_UP and absf(crate_a.bottom() - MAIN * T) < 0.5,
			"на старті ящик A опускає v до головної підлоги, u угорі врівень з нею")
	_light_onto_crate_a(w)
	_check(light.on_crate == 0, "легкий стоїть на ящику A")
	_heavy_loads_u(w)
	_check(w.lift_offset[0] == LIFT_UP and absf(crate_a.bottom() - TOWER * T) < 0.5 and absf(heavy.bottom() - FLOOR * T) < 0.5 \
			and absf(crate_b.bottom() - FLOOR * T) < 0.5 and light.on_crate == 0,
			"важкий і ящик B (4) переважили ящик A з легким (3): u в підвалі, ящик A з легким на вежі")
	_light_pushes_to_hatch(w)
	_check(absf(crate_a.x - HATCH * T) < 0.1 and absf(crate_a.bottom() - TOWER * T) < 0.5 and w.lift_offset[0] == LIFT_UP,
			"легкий зіштовхнув ящик з v на вежу й на зачинений люк; поки важкий на u, v не зрушила")
	_heavy_key_and_board(w)
	_check(w.plate_down[1] and not w.door_open[0] and w.seesaw_down[0] == 0 and _on_low_left(heavy),
			"ящик B на важкій плиті e (двері ще зачинені — легкий не на a), важкий на лівому краї дошки")
	var r := _launch(w, 0, true)
	_check(r.flip and _in_chamber(heavy), "легкий став на a — ящик з люка підкинув важкого комином у камеру (пік h %.2f)" % r.peak)
	_light_to_chamber(w)
	_check(_in_chamber(light), "легкий дахом і лазом у камері")
	_throw(w, 0.1)
	_check(w.star_taken[0], "кидок із зони закинув легкого за завісу по зірку")
	_walk_to(w, heavy, 2 * T - 6, 400)
	_walk_to(w, light, 4.5 * T, 400)
	_settle(w, 30)
	_walk_to(w, light, 2 * T + 6, 400)
	_settle(w, 10)
	_check(w.completed, "кімната «Гарматне ядро II» пройдена")


# --- Хибні шляхи ------------------------------------------------------------

## Хто противага (дефіцит): важкий сам лише врівноважує ящик A — v зупиняється на 2 нижче вежі, а важкий
## вибирається з u назад на головну підлогу. Важкий із легким (3 > 2) підіймають ящик, але обоє їдуть у
## підвал — нагорі нікого; легкий сходить з u — 2 = 2, ящик повертається в рівновагу.
func _test_counterweights() -> void:
	var w := _sim()
	var heavy := w.players[0]
	var crate_a := w.crates[0]
	_settle(w, 90)
	_place(heavy, (U_COL + 0.5) * T, MAIN * T)
	_settle(w, 150)
	_check(w.lift_offset[0] == 0.0 and absf(crate_a.bottom() - (TOWER + 2) * T) < 0.5,
			"важкий сам на u: рівновага, ящик A на h 6 — на 2 нижче вежі")
	_run_to(w, heavy, (U_COL + 4.5) * T, 300)
	_check(heavy.on_ground and absf(heavy.bottom() - MAIN * T) < 0.5, "з u в рівновазі (h 2) важкий вистрибує на головну підлогу")
	var w2 := _sim()
	_settle(w2, 90)
	_place(w2.players[0], (U_COL + 1.5) * T, MAIN * T)
	_place(w2.players[1], (U_COL + 0.5) * T, MAIN * T)
	_settle(w2, 150)
	_check(w2.lift_offset[0] == LIFT_UP and absf(w2.crates[0].bottom() - TOWER * T) < 0.5 \
			and absf(w2.players[0].bottom() - FLOOR * T) < 0.5 and absf(w2.players[1].bottom() - FLOOR * T) < 0.5,
			"важкий і легкий на u: ящик A на вежі, але обоє в підвалі — штовхнути нікому")
	_walk_to(w2, w2.players[1], (U_COL - 1.5) * T, 200)
	_settle(w2, 120)
	_check(w2.lift_offset[0] == 0.0 and absf(w2.crates[0].bottom() - (TOWER + 2) * T) < 0.5,
			"легкий зійшов з u: 2 = 2, ящик A опустився в рівновагу")


## Обхід з механікою «у стрибку важить на платформі» (lift_air): важкий і легкий на u (3 > 2) підняли ящик A
## на вежу, легкий вистрибує з голови важкого з шахти на головну підлогу — поки летить над u, ліфт стоїть.
## Але щойно він вийшов за ширину u, 2 = 2 і v з ящиком їде в рівновагу: до вежі легкий не встигає, ящик не
## зіштовхнути. Перебір: у який бік і коли кермувати з голови важкого.
func _test_pyramid_escape() -> void:
	var escaped := 0
	var pushed := false
	for dir in [-1.0, 1.0]:
		for delay in [0, 5, 10, 15, 20]:
			var w := _sim()
			var heavy := w.players[0]
			var light := w.players[1]
			_settle(w, 90)
			_place(heavy, (U_COL + 0.5) * T, MAIN * T)
			_settle(w, 10)
			_place(light, heavy.x + heavy.w / 2, heavy.y)
			_settle(w, 150)
			var out := false
			for i in 240:
				w.step([IDLE, {"move_x": dir if i >= delay else 0.0, "jump": i < 30}])
				if light.on_ground and absf(light.bottom() - MAIN * T) < 0.5 \
						and (light.x + light.w <= U_COL * T or light.x >= (U_COL + 2) * T):
					out = true
					break
			if not out:
				continue
			escaped += 1
			_run_to(w, light, (STEP_COL + 1.5) * T, 600)
			_light_jump_to(w, (STEP_COL + 0.5) * T, (MAIN - 1) * T)
			_light_jump_to(w, (PLATE_A - 0.5) * T, TOWER * T)
			_light_pushes_to_hatch(w)
			pushed = pushed or w.crates[0].x < V_COL * T - 0.5
	_check(escaped > 0 and not pushed,
			"легкий вистрибнув з голови важкого з u (%d спроб) — v з ящиком A осіла, доки він біг до вежі" % escaped)


## Легкий не поїхав на ящику: важкий із ящиком B підняли ящик A на вежу самого. Легкий не застряг унизу —
## з головної підлоги на сходинку h 5, з неї на край вежі, і штовхає ящик, як у розв'язку.
func _test_light_left_below() -> void:
	var w := _sim()
	var light := w.players[1]
	_settle(w, 90)
	_heavy_loads_u(w)
	_check(w.lift_offset[0] == LIFT_UP and absf(w.crates[0].bottom() - TOWER * T) < 0.5 and absf(light.bottom() - MAIN * T) < 0.5,
			"ящик A на вежі сам, легкий на головній підлозі")
	_run_to(w, light, (STEP_COL + 1.5) * T, 600)
	_light_jump_to(w, (STEP_COL + 0.5) * T, (MAIN - 1) * T)
	_light_jump_to(w, (PLATE_A - 0.5) * T, TOWER * T)
	_check(light.on_ground and absf(light.bottom() - TOWER * T) < 0.5, "легкий зі сходинки h 5 на краю вежі")
	_light_pushes_to_hatch(w)
	_check(absf(w.crates[0].x - HATCH * T) < 0.1 and w.lift_offset[0] == LIFT_UP, "легкий дотиснув ящик на люк")


## Важкий не дочекався: зіштовхнув ящик B з u, поки ящик A ще на v, — v з ящиком і легким їде вниз, u
## порожня вгору. Ящик B лишився в підвалі (вгору ящики не ходять), важкий теж: другої противаги вже немає.
func _test_heavy_leaves_early() -> void:
	var w := _sim()
	var heavy := w.players[0]
	_settle(w, 90)
	_light_onto_crate_a(w)
	_heavy_loads_u(w)
	_push_crate(w, heavy, w.crates[1], (PLATE_E + 0.5) * T)
	_settle(w, 200)
	_check(w.lift_offset[0] == -LIFT_UP and absf(w.crates[0].bottom() - MAIN * T) < 0.5 \
			and absf(w.crates[1].bottom() - FLOOR * T) < 0.5 and absf(heavy.bottom() - FLOOR * T) < 0.5,
			"ящик B зійшов з u завчасно: v з ящиком A внизу, ящик B і важкий у підвалі, u угорі — лише перезапуск")


## Легкий став на a, поки важкий не на дошці: ящик падає, перекидає дошку й лежить на нижньому правому краї
## (на зовнішній клітинці) — постріл утрачено, ящик нагору вже не підняти.
func _test_early_trigger() -> void:
	var w := _staged()
	_place(w.players[0], 20.5 * T, FLOOR * T)
	_settle(w, 10)
	_launch(w, -1, false)
	_settle(w, 60)
	var c := w.crates[0]
	_check(w.seesaw_down[0] == 1 and c.on_ground and absf(c.bottom() - FLOOR * T) < 0.5 and c.x >= HATCH * T - 0.5,
			"ящик скинуто без важкого: дошку перекинуто, ящик на зовнішній клітинці нижнього краю (x %.2f)" % (c.x / T))


# --- Підйом важкого й кидок -------------------------------------------------

## Підйом важкого від ящика з вежі (як у v1): у камеру влітає й без ритму, якщо кермувати від старту; ритм
## додає висоти; без ритму з пізнім кермуванням — ні.
func _test_launch_numbers() -> void:
	var peaks := {}
	for mode in [[-1, true], [0, true], [-1, false]]:
		var w := _staged()
		var r := _launch(w, mode[0], mode[1])
		peaks[str(mode)] = [snappedf(r.peak, 0.01), _in_chamber(w.players[0])]
	var none: Array = peaks[str([-1, true])]
	var timed: Array = peaks[str([0, true])]
	_check(none[1] and timed[1], "у камеру влітає й без ритму, й у ритм, якщо кермувати від старту (піки h %.2f / %.2f)" % [
			none[0], timed[0]])
	_check(none[0] < 8.0 and timed[0] >= none[0] + 0.25, "ритм додає висоти: без ритму h %.2f, у ритм h %.2f" % [none[0], timed[0]])
	_check(not peaks[str([-1, false])][1], "без ритму й з пізнім кермуванням (лише на спуску) у вікно не влучає")


## Вікно прицілу кидка: зірку за завісою бере не одна точна позиція стіка.
func _test_throw_window() -> void:
	var ok: Array[float] = []
	for aim_x: float in [0.0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.6]:
		var w := _sim()
		_place(w.players[0], 7.5 * T, CHAMBER * T)
		_place(w.players[1], 8.5 * T, CHAMBER * T)
		_settle(w, 10)
		_throw(w, aim_x)
		if w.star_taken[0]:
			ok.append(aim_x)
	_check(ok.size() >= 3, "кидок за завісу: вдалі нахили стіка %s" % str(ok))


# --- Обходи -----------------------------------------------------------------

## Розгойдування вдвох при зачиненому комині: важкого зупиняють двері комина, легкого — люк.
func _test_rocking_blocked() -> void:
	var w := _sim()
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w, 30)
	_place(heavy, 11 * T, FLOOR * T)
	_place(light, 14.5 * T, FLOOR * T - 3 * T)
	var top := [0.0, 0.0]
	for i in 2400:
		w.step([{"jump": not heavy.on_ground or heavy.vy < 0.0}, {"jump": not light.on_ground or light.vy < 0.0}])
		top[0] = maxf(top[0], (FLOOR * T - heavy.bottom()) / T)
		top[1] = maxf(top[1], (FLOOR * T - light.bottom()) / T)
	_check(top[0] < 2.0 and top[1] < 7.0 and not _in_chamber(heavy) and light.bottom() > TOWER * T,
			"розгойдування при зачиненому комині: важкий до h %.2f (двері), легкий до h %.2f (люк)" % [top[0], top[1]])


## Допустимий довший шлях: комин відчинений без легкого на вежі (ящик A на a, ящик B на e — обидва
## ящики вже витрачено), розгойдування вдвох у ритм. Важкий бере висоту камери лише після багатьох підкидань.
func _test_duo_rocking_long() -> void:
	var w := _sim()
	var heavy := w.players[0]
	var light := w.players[1]
	_place(w.crates[0], (PLATE_A + 0.5) * T, TOWER * T)
	_place(w.crates[1], (PLATE_E + 0.5) * T, FLOOR * T)
	_place(heavy, 11 * T, FLOOR * T)
	_place(light, 14.5 * T, FLOOR * T - 3 * T)
	var holding := [false, false]
	var peak := [0.0, 0.0]
	var heavy_peaks: Array[float] = []
	var light_top := 0.0
	var opened := false
	for i in 20000:
		w.step([{"jump": holding[0]}, {"jump": holding[1]}])
		opened = opened or w.door_open[0]
		for p in w.players:
			peak[p.id] = maxf(peak[p.id], (FLOOR * T - p.bottom()) / T)
		for e in w.events:
			if e.type != "seesaw":
				continue
			if e.id >= 0 and holding[e.id]:
				holding[e.id] = false
				if e.id == 0:
					heavy_peaks.append(snappedf(peak[0], 0.01))
				else:
					light_top = maxf(light_top, peak[1])
			if e.target >= 0:
				holding[e.target] = true
				peak[e.target] = 0.0
		if heavy_peaks.size() >= 12 or (heavy_peaks.size() > 0 and heavy_peaks[-1] >= 7.3):
			break
	var n := heavy_peaks.size()
	_check(opened and n >= 6, "розгойдування вдвох з відчиненим комином: важкий бере висоту камери лише на %d-му підкиданні %s (легкий не вище h %.2f)" % [
			n, str(heavy_peaks), light_top])


## Легкий сам як баласт (люк відчинено: ящик A на a, ящик B на e): стрибнувши з вежі в люк на піднятий край,
## підкидає важкого нижче за камеру — дах над люком не дає стрибнути з висоти.
func _test_light_ballast_too_low() -> void:
	var best := 0.0
	var inside := false
	var flips := 0
	for hop in [0, 2, 4, 6, 8, 10, 12, 16, 20]:
		for t in range(0, 12, 2):
			var w := _sim()
			var heavy := w.players[0]
			var light := w.players[1]
			_place(w.crates[0], (PLATE_A + 0.5) * T, TOWER * T)
			_place(w.crates[1], (PLATE_E + 0.5) * T, FLOOR * T)
			_place(heavy, 11 * T, FLOOR * T)
			_place(light, 15.5 * T, TOWER * T)
			_settle(w, 10)
			var flip := -1
			for i in 300:
				# Стрибок (hop кроків утримання; 0 — просто зійти з краю) і ліворуч, доки не над люком
				var lin := {"move_x": -1.0 if light.x > HATCH * T + 0.5 else 0.0, "jump": i < hop}
				var hin := {"jump": flip >= 0 and i >= flip + t, "move_x": -1.0 if flip >= 0 else 0.0}
				w.step([hin, lin])
				if flip == -1 and w.events.any(func(e): return e.type == "seesaw" and e.target == 0):
					flip = i
					flips += 1
				if flip >= 0:
					best = maxf(best, (FLOOR * T - heavy.bottom()) / T)
			inside = inside or _in_chamber(heavy)
	_check(flips > 0 and not inside and best < 7.0, "легкий з вежі в люк (%d спроб підкинули) — важкий злітає лише до h %.2f < 7" % [
			flips, best])


## Важкий у камері без дошки — нізвідки: перебір стрибків з підвалу, дошки, головної підлоги, вежі (= v
## угорі) і даху: сам, з ящика, з голови легкого, з голови легкого в стрибку; комин відчинений.
func _test_heavy_no_way_in() -> void:
	var starts := []
	for x in [10.5, 11.5]:
		starts.append(Vector2(x * T, FLOOR * T))
	for x in [13.5, 14.5]:
		starts.append(Vector2(x * T, (FLOOR - 1) * T))
	for x in [15.5, 17.5]:
		starts.append(Vector2(x * T, FLOOR * T))
	for x in [17.5, 18.5, 20.5]:
		starts.append(Vector2(x * T, MAIN * T))
	starts.append(Vector2((STEP_COL + 0.5) * T, (MAIN - 1) * T))
	for x in [15.5, 16.5, 17.5, 18.5]:
		starts.append(Vector2(x * T, TOWER * T))
	for x in [12.5, 13.5, 14.5]:
		starts.append(Vector2(x * T, ROOF * T))
	var found := ""
	for s: Vector2 in starts:
		for kind in ["jump", "crate", "on_light", "on_light_jump"]:
			for t in (range(0, 31, 3) if kind == "on_light_jump" else [0]):
				for dir in [-1.0, 1.0]:
					if found == "" and _heavy_try(s, kind, t, dir):
						found = "%s з (%.1f, h %.1f), t=%d" % [kind, s.x / T, (FLOOR * T - s.y) / T, t]
	_check(found == "", "важкий без дошки в камеру не потрапляє %s" % ("" if found == "" else "(обхід: %s)" % found))


## Зірка лише кидком: перебір room_bypass з підлоги камери (усі дії без гирі, з ривком) і стрибки з ривком з
## даху й лазу — завіса не пускає.
func _test_star_needs_throw() -> void:
	var found: String = RB.light_star(_room(), 0, RB.NO_BELL_KINDS)
	_check(found == "", "без кидка з камери зірку не дістати %s" % ("" if found == "" else "(обхід: %s)" % found))
	var star_hit := ""
	for x in [9.5, 10.5, 11.5, 12.5, 13.5, 14.5]:
		for dash_at in range(-1, 40, 3):
			for hold in [0, 1]:
				var w := _sim()
				var light := w.players[1]
				_place(w.players[0], 30.5 * T, MAIN * T)
				_place(light, x * T, ROOF * T)
				_settle(w, 5)
				for i in 120:
					w.step([IDLE, {"move_x": -1.0, "jump": i < 30 or hold == 1, "dash": i == dash_at}])
				if w.star_taken[0] and star_hit == "":
					star_hit = "x=%.1f, ривок %d" % [x, dash_at]
	_check(star_hit == "", "з даху й лазу зірку не дістати %s" % ("" if star_hit == "" else "(обхід: %s)" % star_hit))


# --- Детермінізм ------------------------------------------------------------

func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": t % 71 < 9, "ability": t % 97 < 2},
				{"move_x": -1.0 if (t / 35) % 2 == 0 else 0.5, "move_y": 1.0 if (t / 40) % 2 == 0 else -1.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 45 < 14, "dash": t % 53 == 0}]
	var a := _sim()
	var b := _sim()
	for t in 1500:
		a.step(script.call(t))
		b.step(script.call(t))
	_check(_snapshot(a) == _snapshot(b), "детермінізм кімнати на довільному вводі")
	var runs: Array[String] = []
	for k in 2:
		var w := _sim()
		_settle(w, 90)
		_light_onto_crate_a(w)
		_heavy_loads_u(w)
		_light_pushes_to_hatch(w)
		_heavy_key_and_board(w)
		_launch(w, 0, true)
		runs.append(_snapshot(w))
	_check(runs[0] == runs[1], "детермінізм сценарію (ліфт, два ящики, важка плита, скидання, дошка)")


# --- Кроки розв'язку --------------------------------------------------------

## Легкий з головної підлоги застрибує на ящик A, що стоїть на платформі v (v унизу).
func _light_onto_crate_a(w: Sim) -> void:
	var light := w.players[1]
	var c := w.crates[0]
	_run_to(w, light, (V_COL + 1.6) * T, 600)
	for i in 120:
		var dx := c.x + c.w / 2 - (light.x + light.w / 2)
		w.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if light.bottom() < c.y else 0.0, "jump": i < 12}])
		if i > 5 and light.on_ground:
			break
	_settle(w, 5)


## Важкий обходить ящик B, штовхає його праворуч на u і сам стає на u: 4 > 3 — u їде в підвал, v з ящиком
## A і легким — на вежу.
func _heavy_loads_u(w: Sim) -> void:
	var heavy := w.players[0]
	var c := w.crates[1]
	_run_to(w, heavy, c.x - heavy.w / 2 - 2.0, 900)
	_push_crate(w, heavy, c, (U_COL + 1.5) * T)
	_settle(w, 150)


## Легкий з ящика сходить на край вежі праворуч і штовхає ящик ліворуч: з v на вежу й далі на зачинений люк.
func _light_pushes_to_hatch(w: Sim) -> void:
	var light := w.players[1]
	var c := w.crates[0]
	_walk_to(w, light, (V_COL + 1.5) * T, 200)
	_settle(w, 10)
	for i in 1800:
		if c.x <= HATCH * T + 0.01:
			break
		w.step([IDLE, {"move_x": -1.0}])
	_settle(w, 10)


## Важкий у підвалі зіштовхує ящик B з u на важку плиту e і йде на лівий край дошки.
func _heavy_key_and_board(w: Sim) -> void:
	var heavy := w.players[0]
	var c := w.crates[1]
	_push_crate(w, heavy, c, (PLATE_E + 0.5) * T)
	_run_to(w, heavy, 13.5 * T, 900)
	_run_to(w, heavy, 11 * T, 300)


## Легкий іде з вежі на плиту a (перестрибує шахту v); важкий на лівому краї стрибає на press-му кроці
## після поштовху дошки (-1 — без ритму) і кермує до вікна: від старту (early) або лише на спуску.
func _launch(w: Sim, press: int, early: bool) -> Dictionary:
	var heavy := w.players[0]
	var light := w.players[1]
	var flip := -1
	var peak := 0.0
	var target := (PLATE_A + 0.5) * T
	for i in 900:
		var lin := _walk(light, target)
		lin.jump = i < 12
		var hin := {"move_x": 0.0, "jump": false}
		if flip >= 0:
			hin.jump = press >= 0 and i >= flip + press and (heavy.vy < 0.0 or i == flip + press)
			if early or heavy.vy > 0.0:
				hin.move_x = -1.0
		w.step([hin, lin])
		if flip == -1 and w.events.any(func(e): return e.type == "seesaw" and e.target == 0):
			flip = i
		if flip >= 0:
			peak = maxf(peak, (FLOOR * T - heavy.bottom()) / T)
			if heavy.on_ground and i > flip + 5:
				break
		if flip == -1 and i > 400:
			break
	_settle(w, 10)
	return {"flip": flip >= 0, "peak": peak}


## Легкий з плити a — на край вежі біля люка (перестрибує шахту v), звідти на дах (h 11), лазом ліворуч і
## вниз у камеру.
func _light_to_chamber(w: Sim) -> void:
	var light := w.players[1]
	for i in 200:
		var lin := _walk(light, 15.5 * T)
		lin.jump = light.on_ground and light.x > (V_COL + 0.6) * T and i < 60
		w.step([IDLE, lin])
		if light.on_ground and absf(light.x + light.w / 2 - 15.5 * T) < 0.5:
			break
	_settle(w, 5)
	_light_jump_to(w, 14.0 * T, ROOF * T)
	_walk_to(w, light, 8.5 * T, 300)
	_settle(w, 30)
	_walk_to(w, light, 7.5 * T, 300)


## Кидок: важкий у зоні дивиться ліворуч, легкий перед ним; приціл (-aim_x, -1), легкий кермує до зірки.
func _throw(w: Sim, aim_x: float) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var zone_cx := 5.5 * T
	_run_to(w, heavy, zone_cx, 400)
	var target := zone_cx - heavy.w / 2 - light.w / 2 - 2.0
	for i in 400:
		var lc := light.x + light.w / 2
		var hc := heavy.x + heavy.w / 2
		var l_in := _walk(light, target)
		if light.on_ground and light.standing_on == -1 and lc > hc - 1.0 and absf(hc - lc) < 16.0:
			l_in.jump = true
		if not light.on_ground and light.vy < 0.0:
			l_in.jump = true
		w.step([_walk(heavy, zone_cx), l_in])
		if absf(lc - target) < 1.5 and light.on_ground and light.standing_on == -1:
			break
	_settle(w, 5)
	_face(w, heavy, -1)
	if not w.can_throw(heavy):
		return
	var star: Vector2i = w.level.stars[0]
	var star_x := (star.x + 0.5) * T
	w.step([{"action": true}, IDLE])
	for i in 6:
		w.step([{"action": true, "move_x": -aim_x, "move_y": -1.0}, IDLE])
	w.step([IDLE, IDLE])
	for i in 200:
		var above := light.bottom() < (star.y + 1) * T
		var dx := star_x - (light.x + light.w / 2)
		var go := above or light.vy >= 0.0
		w.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if go else 0.0, "jump": true}])
		if light.on_ground and i > 5:
			break
	_settle(w, 10)


## Стан перед пострілом: ящик A на зачиненому люку, ящик B на e, важкий на лівому краї дошки, легкий на вежі
## біля люка; ліфт порожній — у рівновазі (v на 2 нижче вежі).
func _staged() -> Sim:
	var w := _sim()
	_place(w.crates[0], (HATCH + 0.5) * T, TOWER * T)
	_place(w.crates[1], (PLATE_E + 0.5) * T, FLOOR * T)
	_place(w.players[0], 11 * T, FLOOR * T)
	_place(w.players[1], 15.5 * T, TOWER * T)
	_settle(w, 120)
	return w


## Одна спроба важкого без дошки: стрибок з s (сам, з ящика A, з голови легкого, з голови легкого, що
## підстрибує на t-му кроці), кермує в бік dir. Комин відчинений: ящик B на e, на a — ящик A (або легкий,
## коли ящик A під важким).
func _heavy_try(s: Vector2, kind: String, t: int, dir: float) -> bool:
	var w := _sim()
	var heavy := w.players[0]
	var light := w.players[1]
	_place(w.crates[1], (PLATE_E + 0.5) * T, FLOOR * T)
	var stand := s.y
	if kind == "crate":
		var c := w.crates[0]
		_place(c, s.x, s.y)
		if w._box_hits_tile(c.x, c.y, c.w, c.h):
			return false
		_place(light, (PLATE_A + 0.5) * T, TOWER * T)
		_settle(w, 3)
		stand = c.y
	else:
		_place(w.crates[0], (PLATE_A + 0.5) * T, TOWER * T)
	if kind.begins_with("on_light"):
		_place(light, s.x, stand)
		_settle(w, 3)
		_place(heavy, s.x, light.y - 0.5)
	else:
		_place(heavy, s.x, stand - 0.5)
	if w._box_hits_tile(heavy.x, heavy.y, heavy.w, heavy.h):
		return false
	_settle(w, 6)
	for i in 160:
		var lin := {"jump": kind == "on_light_jump" and i >= t and i < t + 20}
		var hin := {"move_x": dir, "jump": i < 30}
		w.step([hin, lin])
		if _in_chamber(heavy):
			return true
	return false


## Чи стоїть герой у камері T (ліворуч від комина, на її підлозі).
func _in_chamber(p: Sim.Player) -> bool:
	return p.on_ground and p.x + p.w <= CHIMNEY * T + 0.5 and p.bottom() <= CHAMBER * T + 0.5


## Чи стоїть герой на лівому (нижньому) краї дошки під комином.
func _on_low_left(p: Sim.Player) -> bool:
	return p.on_ground and absf(p.bottom() - FLOOR * T) < 0.5 and p.x + p.w <= 12 * T + 0.5 and p.x >= CHIMNEY * T - 0.5


# --- Допоміжне --------------------------------------------------------------

func _room() -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == "room.cannonball_v2.title":
			return i
	return -1


func _level() -> LevelData:
	return Rooms.load_room(_room())


func _sim() -> Sim:
	return Sim.new(_level())


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Клітинки повітря, досяжні від start по сусідах (тверде, двері й шахти ліфтів — стіни).
func _flood(lvl: LevelData, start: Vector2i) -> Dictionary:
	var shafts := {}
	for i in lvl.lifts.size():
		for side in 2:
			var seg := lvl.lift_seg(i, side)
			for y in range(int(seg.row) - LevelData.LIFT_REACH, int(seg.row) + LevelData.LIFT_REACH + 1):
				for x in range(int(seg.x0), int(seg.x0) + int(seg.len)):
					shafts[Vector2i(x, y)] = true
	var seen := {start: true}
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = c + d
			if n.x < 0 or n.y < 0 or n.x >= lvl.width or n.y >= lvl.height or seen.has(n) or shafts.has(n):
				continue
			if lvl.solid_at(n.x, n.y) or lvl.door_at(n.x, n.y):
				continue
			seen[n] = true
			queue.append(n)
	return seen


## Легкий стрибає й, піднявшись над top, кермує до cx; до приземлення.
func _light_jump_to(w: Sim, cx: float, top: float) -> void:
	var light := w.players[1]
	for i in 150:
		var dx := cx - (light.x + light.w / 2)
		var high := light.bottom() < top - 1.0
		w.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if high else 0.0,
				"jump": (light.on_ground and i < 3) or (not light.on_ground and light.vy < 0.0)}])
		if i > 5 and light.on_ground:
			break
	_settle(w, 5)


## Герой іде до cx; уперся (сходинка, ящик, напарник) або попереду яма — підстрибує.
func _run_to(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		var step_in := _walk(p, cx)
		var far := absf(cx - (p.x + p.w / 2)) > 8.0
		var dir := signf(cx - (p.x + p.w / 2))
		var ahead := p.x + p.w + 4.0 if dir > 0.0 else p.x - 4.0
		var gap := not w.level.solid_at(floori(ahead / T), floori((p.bottom() + 1.0) / T)) \
				and p.on_crate == -1 and p.standing_on == -1
		var stuck := absf(p.moved_x) < 0.05
		var q := w.players[1 - p.id]
		var gap_q := q.x - (p.x + p.w) if dir > 0.0 else p.x - (q.x + q.w)
		stuck = stuck or (gap_q > -2.0 and gap_q < 6.0 and absf(q.bottom() - p.bottom()) < 4.0)
		for c in w.crates:
			var gap_c := c.x - (p.x + p.w) if dir > 0.0 else p.x - (c.x + c.w)
			stuck = stuck or (gap_c > -0.5 and gap_c < 6.0 and absf(c.bottom() - p.bottom()) < 1.0)
		step_in.jump = (p.on_ground and far and (stuck or gap)) or (not p.on_ground and p.vy < 0.0)
		inp[p.id] = step_in
		w.step(inp)
		if absf(p.x + p.w / 2 - cx) < 0.5 and absf(p.vx) < 1.0 and p.on_ground:
			break
	_settle(w, 5)


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
	return {"move_x": move, "jump": false, "bump": false, "action": false, "ability": false}


func _walk_to(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		inp[p.id] = _walk(p, cx)
		w.step(inp)
		if absf(p.x + p.w / 2 - cx) < 0.5 and absf(p.vx) < 1.0 and p.on_ground:
			break
	_settle(w, 5)


## Ставить тіло центром у cx ногами на bottom.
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
	p.on_crate = -1


## Важкий штовхає ящик праворуч, доки центр ящика не дійде до x. Стоїть на ящику — сходить ліворуч;
## опинився праворуч від ящика — перестрибує назад.
func _push_crate(w: Sim, heavy: Sim.Player, c: Sim.Crate, x: float) -> void:
	for i in 1500:
		if c.x + c.w / 2 >= x - 0.5 and c.on_ground and not c.pulled():
			break
		var inp := {"move_x": 1.0}
		if heavy.on_crate == w.crates.find(c):
			inp = {"move_x": -1.0}
		elif heavy.x + heavy.w > c.x + 2.0:
			inp = {"move_x": -1.0, "jump": true}
		w.step([inp, IDLE])
	_settle(w, 10)


func _face(w: Sim, p: Sim.Player, dir: int) -> void:
	var inp := [IDLE, IDLE]
	inp[p.id] = {"move_x": dir * 0.05}
	w.step(inp)
	_settle(w, 5)


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.crates.map(func(c): return [c.x, c.y, c.vx, c.vy]),
			w.level.tiles, w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
