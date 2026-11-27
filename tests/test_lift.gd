extends SceneTree
## Ліфт-противага (v2, design/mechanics-v2.md 4.1): вага крізь стос, рух платформ із тими, хто на них,
## «виштовхни або не рухайся» (ніхто не опиняється в стіні), взаємодії з пірамідою, стрибком, кидком,
## ударом пузом, ящиком і крихкою полицею, детермінізм.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const ROW := 11      # рядок обох платформ у рівновазі
const U_X0 := 5      # платформа u — колонки 5–6
const V_X0 := 14     # платформа v — колонки 14–15
const TOP := ROW * T # верх платформ у рівновазі
const R := LevelData.LIFT_REACH * T # повний зсув від рівноваги до краю (2 тайли)
const FLOOR := 14 * T # верх підлоги
## Скільки кроків їде платформа від рівноваги до краю (з запасом на округлення).
const STEPS_HALF := int(R / (Sim.LIFT_SPEED * Sim.STEP)) + 2

var failures := 0


func _init() -> void:
	_test_parse()
	_test_empty_balance()
	_test_heavy_rides_down()
	_test_light_cannot_lift_heavy()
	_test_crate_counterweight()
	_test_light_and_crate_lift_heavy()
	_test_pyramid_rides()
	_test_pyramid_jump_moving()
	_test_jump_from_lift()
	_test_no_pump_crate()
	_test_no_pump_light()
	_test_no_pump_hop_from_top()
	_test_air_weight_ends()
	_test_bump_onto_lift()
	_test_throw_onto_lift()
	_test_evict_under()
	_test_evict_blocked()
	_test_ceiling_stops()
	_test_evict_rising()
	_test_fragile_above()
	_test_restart()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Порожня кімната 30×15, підлога на рядку 14. Ліфт: u (колонки 5–6) і v (14–15) на рядку 11, у рівновазі
## на 3 тайли над підлогою, у нижньому положенні — на 1 тайл (під нижньою платформою ніхто не вміщається).
## Зона кидка K у колонках 6–11, ящик у колонці 28. extra — заміни рядків {рядок: текст}.
func _rows(extra := {}) -> PackedStringArray:
	var rows := PackedStringArray()
	rows.append("#".repeat(30))
	for i in 10:
		rows.append("#" + ".".repeat(28) + "#")
	rows.append("#....uu.......vv.............#")
	rows.append("#" + ".".repeat(28) + "#")
	rows.append("#..1.2KKKKKK................O#")
	rows.append("#".repeat(30))
	for k: int in extra:
		rows[k] = extra[k]
	return rows


func _lift(extra := {}) -> Sim:
	var w := Sim.new(LevelData.parse(_rows(extra), [], "v2"))
	_settle(w, 10)
	return w


# --- Розбір --------------------------------------------------------------

func _test_parse() -> void:
	var lvl := LevelData.parse(_rows(), [], "v2")
	_check(lvl.errors.is_empty() and lvl.lifts.size() == 1, "v2: пара u/v — один ліфт, без помилок")
	var u := lvl.lift_seg(0, 0)
	var v := lvl.lift_seg(0, 1)
	_check(u.row == ROW and u.x0 == U_X0 and u.len == 2 and v.row == ROW and v.x0 == V_X0 and v.len == 2,
			"платформи: рядок 11, u — колонки 5–6, v — 14–15")
	_check(not lvl.solid_at(U_X0, ROW), "клітинка платформи на карті — не тайл (платформу рахує Sim)")
	var v1 := LevelData.parse(_rows(), [], "v1")
	_check(not v1.errors.is_empty() and v1.lifts.is_empty(), "v1: u/v — помилка розбору, ліфта немає")
	var two := LevelData.parse(_rows({4: "#..uu..................vv....#"}), [], "v2")
	_check(two.errors.is_empty() and two.lifts.size() == 2 and two.lift_seg(0, 0).row == 4
			and two.lift_seg(0, 1).x0 == 23 and two.lift_seg(1, 0).x0 == U_X0 and two.lift_seg(1, 1).x0 == V_X0,
			"два ліфти: k-та u в парі з k-ю v у порядку читання")
	var odd := LevelData.parse(_rows({4: "#..u.........................#"}), [], "v2")
	_check(not odd.errors.is_empty(), "зайва u без пари — помилка")
	var cases := {
		"тайл у шахті": {13: "#..1.2KKKKKK.......#........O#", 12: "#.............#..............#"},
		"плита на платформі": {10: "#.....a......................#"},
		"двері в шахті": {9: "#.............A..............#"},
		"крихка полиця в шахті": {9: "#....=.......................#"},
		"шахти впритул": {11: "#....uuvv....................#"},
	}
	for name: String in cases:
		var bad := LevelData.parse(_rows(cases[name]), [], "v2")
		_check(not bad.errors.is_empty() and bad.lifts.is_empty(), "%s — помилка розбору, ліфта немає" % name)


# --- Вага і рух ------------------------------------------------------------

func _test_empty_balance() -> void:
	var w := _lift()
	var evs := _run(w, 120)
	_check(w.lift_offset[0] == 0.0 and w.lift_move[0] == 0 and evs.filter(_is_lift_event).is_empty(),
			"порожні платформи (0 = 0) стоять у рівновазі, як на карті")


func _test_heavy_rides_down() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	var glued := true
	var evs: Array = []
	var steps := 0
	for i in STEPS_HALF + 20:
		w.step([IDLE, IDLE])
		evs.append_array(w.events)
		if w.lift_move[0] != 0:
			steps += 1
		if i > 1 and absf(heavy.bottom() - w.lift_rect(0, 0).position.y) > 0.01:
			glued = false
	_check(w.lift_offset[0] == R and is_equal_approx(heavy.bottom(), TOP + R) and heavy.on_ground,
			"важкий на u (2 > 0): u опустилась на 2 тайли, v піднялась")
	_check(glued, "важкий весь час стоїть на платформі, що їде (без відриву й провалу)")
	_check(steps >= int(R / (Sim.LIFT_SPEED * Sim.STEP)) and steps <= STEPS_HALF,
			"швидкість: від рівноваги до краю ≈ %d кроків (було %d)" % [STEPS_HALF - 2, steps])
	_check(is_equal_approx(w.lift_rect(0, 1).position.y, TOP - R), "v угорі на 2 тайли вище рівноваги")
	var starts := evs.filter(func(e): return e.type == "lift_start")
	var stops := evs.filter(func(e): return e.type == "lift_stop")
	_check(starts.size() == 1 and starts[0].id == Sim.HEAVY and starts[0].riders.has(Sim.HEAVY)
			and stops.size() == 1 and not stops[0].blocked,
			"події: lift_start (від важкого, він серед тих, хто їде) і lift_stop на краю")
	_check(is_equal_approx(w.lift_load[0], 2.0) and is_equal_approx(w.lift_load[1], 0.0), "lift_load: u 2, v 0")


func _test_light_cannot_lift_heavy() -> void:
	var w := _lift()
	_place(w.players[Sim.HEAVY], U_X0 * T + 10, TOP)
	_place(w.players[Sim.LIGHT], V_X0 * T + 10, TOP)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == R and _on(w, w.players[Sim.LIGHT], 1),
			"легкий сам (1) важкого (2) не піднімає: u униз, легкий їде вгору на v")


func _test_crate_counterweight() -> void:
	var w := _lift()
	var c := w.crates[0]
	_place(c, V_X0 * T + 8, TOP)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == -R and _on(w, c, 1) and is_equal_approx(c.bottom(), TOP + R),
			"ящик (2) — противага: сам на v опускає її до краю")


## Ключовий приклад документа: щоб підняти важкого, на інший бік стають легкий і ящик (3 > 2).
func _test_light_and_crate_lift_heavy() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var c := w.crates[0]
	_place(heavy, U_X0 * T + 10, TOP)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == R, "1. важкий на u: u внизу, v угорі")
	_place(c, V_X0 * T + 2, TOP - R)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == 0.0 and heavy.on_ground and is_equal_approx(heavy.bottom(), TOP),
			"2. ящик на v: 2 = 2 — рівновага, обидві платформи на місці з карти")
	_place(light, V_X0 * T + 20, TOP)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == -R and is_equal_approx(heavy.bottom(), TOP - R) and _on(w, heavy, 0),
			"3. легкий і ящик на v: 3 > 2 — важкий їде вгору на 2 тайли")
	_check(is_equal_approx(w.lift_load[0], 2.0) and is_equal_approx(w.lift_load[1], 3.0), "lift_load: u 2, v 3")
	# Те саме стосом: легкий на ящику — теж 3
	_place(light, c.x + (c.w - light.w) / 2, c.y - 1.0)
	_run(w, 20)
	_check(light.on_crate == 0 and w.lift_offset[0] == -R and is_equal_approx(w.lift_load[1], 3.0),
			"легкий на ящику на v — вага крізь стос 3, важкий лишається вгорі")
	# Легкий зійшов (стрибнув геть) — 2 = 2, ліфт повертається до рівноваги
	_place(light, 24 * T, FLOOR)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == 0.0, "легкий зійшов: 2 = 2, рівновага")


func _test_pyramid_rides() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(light, heavy.x + (heavy.w - light.w) / 2, heavy.y - 1.0)
	_place(w.crates[0], V_X0 * T + 8, TOP) # ящик на v: піраміда (3) усе одно переважує
	var on_head := true
	for i in STEPS_HALF + 20:
		w.step([IDLE, IDLE])
		if i > 3 and (light.standing_on != Sim.HEAVY or absf(light.bottom() - heavy.y) > 0.01):
			on_head = false
	_check(w.lift_offset[0] == R and is_equal_approx(w.lift_load[0], 3.0),
			"піраміда на u важить 3 і переважує ящик (2)")
	_check(on_head, "піраміда їде разом: легкий увесь час на голові важкого")


func _test_pyramid_jump_moving() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(light, heavy.x + (heavy.w - light.w) / 2, heavy.y - 1.0)
	_run(w, 15)
	_check(w.lift_move[0] == 1 and light.standing_on == Sim.HEAVY, "піраміда їде вниз")
	var start := light.bottom()
	var top := start
	var jump := IDLE.duplicate()
	jump.jump = true
	for i in 40:
		w.step([IDLE, jump])
		top = minf(top, light.bottom())
	_check(start - top >= 3.0 * T, "легкий стрибає з голови важкого на ходу: злітає на %.1f тайла" % ((start - top) / T))
	_run(w, 120)
	_check(_no_overlaps(w), "після стрибка ніхто не в стіні й не в платформі")


func _test_jump_from_lift() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(w.crates[0], V_X0 * T + 2, TOP)
	_place(w.players[Sim.LIGHT], V_X0 * T + 20, TOP)
	_run(w, 20)
	_check(w.lift_move[0] == -1 and _on(w, heavy, 0), "важкий їде вгору (3 > 2)")
	var start := heavy.bottom()
	var top := start
	var jump := IDLE.duplicate()
	jump.jump = true
	for i in 30:
		w.step([jump, IDLE])
		top = minf(top, heavy.bottom())
	_check(start - top >= 2.0 * T, "важкий стрибає з платформи на ходу: злітає на %.1f тайла" % ((start - top) / T))
	_run(w, 120)
	_check(_on(w, heavy, 0) and w.lift_offset[0] == -R and _no_overlaps(w),
			"приземлився назад на u (вона доїхала вгору), ніхто не в стіні")


# --- Накачування стрибками (обхід «Ліфта для силача», виправлено) ----------------------------

## Важкий стрибає на місці, тримаючи стрибок і стрибаючи знову щойно приземлився. Повертає найвищу точку ніг (y).
func _hop(w: Sim, p: Sim.Player, steps: int, move_x := 0.0) -> float:
	var top := p.bottom()
	for i in steps:
		var inp := [IDLE, IDLE]
		inp[p.id] = {"move_x": move_x, "jump": p.on_ground or p.vy < 0.0}
		w.step(inp)
		top = minf(top, p.bottom())
	return top


## Обхід 1: ящик на v, важкий на u (рівновага) підстрибує. Раніше в польоті u ставала порожньою й їхала вгору,
## і за ≈1.5 с важкий «накачував» її до верху (а звідти — на уступ на 2 тайли вище). Тепер той, хто зістрибнув,
## важить на u, поки летить над нею: 2 = 2 весь час, ліфт стоїть.
func _test_no_pump_crate() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(w.crates[0], V_X0 * T + 2, TOP)
	_run(w, 30)
	var lowest := 0.0
	var top := heavy.bottom()
	for k in 10:
		top = minf(top, _hop(w, heavy, 30))
		lowest = minf(lowest, w.lift_offset[0])
	_check(lowest > -1.0 and w.lift_offset[0] == 0.0,
			"ящик на v, важкий підстрибує на u 300 кроків: u не піднялась (найвище %.1f од.)" % -lowest)
	_check(top > TOP - R - 2.0 * T, "ноги важкого не дістали висоти уступу на 2 над верхом u (%.2f тайла над рівновагою)"
			% ((TOP - top) / T))


## Обхід 2: на v сам легкий (1), важкий на u (2) унизу підстрибує. Раніше в польоті u (0 < 1) їхала вгору —
## легкого вистачало як противаги. Тепер u лишається внизу.
func _test_no_pump_light() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(w.players[Sim.LIGHT], V_X0 * T + 10, TOP)
	_run(w, STEPS_HALF + 10)
	var highest := R
	for k in 10:
		_hop(w, heavy, 30)
		highest = minf(highest, w.lift_offset[0])
	_check(highest == R, "легкий сам на v, важкий підстрибує на u: u увесь час унизу")


## Обхід 3: u вгорі порожня (ящик на v), важкий стає на неї й скаче. Раніше між короткими приземленнями
## u поверталась угору, і важкий перескакував широку платформу, не даючи їй осісти. Тепер у польоті він
## важить: 2 = 2, u їде до рівноваги, хоч як скач.
func _test_no_pump_hop_from_top() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(w.crates[0], V_X0 * T + 2, TOP)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == -R, "ящик на v: порожня u вгорі")
	_place(heavy, U_X0 * T + 2, TOP - R)
	_run(w, 2)
	_hop(w, heavy, STEPS_HALF + 30)
	_run(w, 40)
	_check(w.lift_offset[0] == 0.0 and _on(w, heavy, 0),
			"важкий скакав на u: вона осіла до рівноваги (2 = 2), важкий на ній")


## Вага в польоті закінчується: приземлився деінде — u порожня; вийшов за ширину платформи — теж; кинутий чи
## збитий ударом пузом не важить (його несе чужа сила).
func _test_air_weight_ends() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(w.crates[0], V_X0 * T + 2, TOP)
	_run(w, 30)
	var jump := IDLE.duplicate()
	jump.jump = true
	w.step([jump, IDLE])
	w.step([jump, IDLE])
	_check(heavy.lift_air == 0 and w.lift_move[0] == 0, "важкий підстрибнув над u: важить на ній (lift_air), ліфт стоїть")
	var away := {"move_x": 1.0, "jump": true}
	for i in 60:
		w.step([away, IDLE])
		if heavy.x > (U_X0 + 2) * T:
			break
	_check(heavy.lift_air == -1, "відлетів за ширину платформи — більше не важить")
	_run(w, STEPS_HALF + 20)
	_check(w.lift_offset[0] == -R and heavy.on_ground, "приземлився на підлогу: u порожня, ящик тягне v униз")
	# Удар пузом: легкий на u поруч із важким, удар — легкий летить і на u вже не важить
	var b := _lift()
	var h := b.players[Sim.HEAVY]
	var l := b.players[Sim.LIGHT]
	_place(h, U_X0 * T + 1, TOP)
	_place(l, U_X0 * T + 1 + h.w + 1, TOP)
	_place(b.crates[0], V_X0 * T + 2, TOP)
	_run(b, 40)
	_check(is_equal_approx(b.lift_load[0], 3.0), "важкий і легкий на u: вага 3")
	var bump := IDLE.duplicate()
	bump.bump = true
	b.step([{"move_x": 0.05}, IDLE])
	b.step([bump, IDLE])
	b.step([IDLE, IDLE])
	_check(l.launched and l.lift_air == -1 and is_equal_approx(b.lift_load[0], 2.0),
			"легкий, збитий ударом пузом, на u не важить: вага 2")


## Удар пузом закидає легкого на v (позицію підібрано пробами).
func _test_bump_onto_lift() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, 80, FLOOR)
	heavy.facing = 1
	_place(light, 80 + heavy.w + 1, FLOOR)
	_run(w, 5)
	var bump := IDLE.duplicate()
	bump.bump = true
	bump.move_x = 1.0
	w.step([bump, IDLE])
	var evs := _run(w, 120)
	_check(evs.any(func(e): return e.type == "bump") or light.x > 200, "удар пузом запустив легкого")
	_check(_on(w, light, 1) and w.lift_offset[0] == -R and is_equal_approx(light.bottom(), TOP + R),
			"легкий після удару пузом приземлився на v: 1 > 0, v опустилась разом із ним")


## Кидок із зони K: легкий падає згори на v (приціл підібрано пробами).
func _test_throw_onto_lift() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, 148, FLOOR)
	heavy.facing = 1
	_place(light, 148 + heavy.w + 1, FLOOR)
	_run(w, 5)
	var grab := IDLE.duplicate()
	grab.action = true
	w.step([grab, IDLE])
	w.step([grab, IDLE])
	_check(heavy.aiming and light.held_by == Sim.HEAVY, "важкий у зоні K схопив легкого")
	heavy.aim = Vector2(sqrt(1.0 - 0.97 * 0.97), -0.97)
	w.step([IDLE, IDLE])
	_check(light.launched, "кинув")
	_run(w, 150)
	_check(_on(w, light, 1) and w.lift_offset[0] == -R, "кинутий легкий приземлився на v, v опустилась")


# --- «Виштовхни або не рухайся» ---------------------------------------------

## Під u на підлозі стоїть важкий: u, опускаючись, виштовхує його вбік.
func _test_evict_under() -> void:
	var w := _lift()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 12, FLOOR) # центр важкого правіше середини u — виштовхне праворуч
	_place(w.players[Sim.LIGHT], 24 * T, FLOOR)
	_place(w.crates[0], U_X0 * T + 8, TOP)
	var evs := _run(w, STEPS_HALF + 20)
	var pushes := evs.filter(func(e): return e.type == "lift_push" and e.id == Sim.HEAVY)
	_check(w.lift_offset[0] == R and pushes.size() == 1 and pushes[0].side == 1
			and is_equal_approx(heavy.x, (U_X0 + 2) * T),
			"ящик на u: u дійшла до низу, а важкого з-під неї виштовхнуло праворуч")
	_check(_no_overlaps(w), "ніхто не в стіні й не в платформі")


## Під u важкий між двома стінами: виштовхнути нікуди — u зупиняється над ним, нікого не заштовхує.
func _test_evict_blocked() -> void:
	var walls := "#...#..#....................O#"
	var w := _lift({12: walls, 13: "#..1#..#2.KKKK...............#"})
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, FLOOR)
	_place(w.crates[0], U_X0 * T + 8, TOP)
	var evs := _run(w, STEPS_HALF + 40)
	var stops := evs.filter(func(e): return e.type == "lift_stop")
	_check(w.lift_offset[0] > 0.0 and w.lift_offset[0] < R
			and w.lift_rect(0, 0).end.y <= heavy.y + 0.01 and w.lift_move[0] == 0,
			"виштовхнути нікуди: u стала над головою важкого (зсув %.1f з %d)" % [w.lift_offset[0], int(R)])
	_check(stops.size() == 1 and stops[0].blocked, "lift_stop з blocked — став не на краю")
	_check(is_equal_approx(heavy.x, U_X0 * T + 10) and _no_overlaps(w), "важкого не зсунуто, ніхто не в стіні")
	# Важкий вийшов (стрибком убік неможливо — стіни; просто прибираємо) — ліфт доїжджає
	_place(heavy, 20 * T, FLOOR)
	_run(w, STEPS_HALF + 10)
	_check(w.lift_offset[0] == R, "проріз звільнився — u доїхала до низу")


## Над u на 4 тайли вище рівноваги стеля: важкий, що їде вгору, впирається головою — ліфт стає.
func _test_ceiling_stops() -> void:
	var w := _lift({7: "#....##......................#"})
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(w.crates[0], V_X0 * T + 2, TOP)
	_place(w.players[Sim.LIGHT], V_X0 * T + 20, TOP)
	var evs := _run(w, STEPS_HALF + 30)
	_check(w.lift_offset[0] > -R and heavy.y >= 8 * T - 0.01 and _on(w, heavy, 0),
			"стеля над шахтою: важкий уперся головою, ліфт став (зсув %.1f)" % w.lift_offset[0])
	_check(evs.any(func(e): return e.type == "lift_stop" and e.blocked) and _no_overlaps(w),
			"lift_stop blocked, ніхто не в стелі")


## Легкий їде вгору на u (важкий на v) під ящик, що звисає з уступу над шахтою: ящик зсуває на уступ,
## ліфт їде далі.
func _test_evict_rising() -> void:
	var w := _lift({9: "#...#........................#"})
	var light := w.players[Sim.LIGHT]
	var c := w.crates[0]
	_place(c, 4 * T + 6, 9 * T) # на уступі (колонка 4, рядок 9), звисає над u на 6 одиниць
	_place(w.players[Sim.HEAVY], V_X0 * T + 10, TOP)
	_place(light, U_X0 * T, TOP)
	_run(w, 2)
	_check(c.on_ground and c.x + c.w > light.x, "ящик стоїть на уступі й звисає над легким")
	var evs := _run(w, STEPS_HALF + 30)
	_check(w.lift_offset[0] == -R and _on(w, light, 0), "легкий на u піднявся до краю (важкий на v)")
	_check(evs.any(func(e): return e.type == "lift_push" and e.crate == 0 and e.side == -1)
			and c.x + c.w <= U_X0 * T + 0.01 and c.on_ground,
			"ящик, що звисав над шахтою, зсунуто на уступ (ліворуч)")
	_check(_no_overlaps(w), "ніхто не в стіні й не в платформі")


# --- Крихка полиця над ліфтом ------------------------------------------------

func _test_fragile_above() -> void:
	# Полиця на рядку 7 над u (колонки 4–7): з верхнього положення голова важкого до неї дістає
	var shelf := {7: "#...====.....................#"}
	var w := _lift(shelf)
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, U_X0 * T + 10, TOP)
	_place(w.crates[0], V_X0 * T + 2, TOP)
	_place(w.players[Sim.LIGHT], V_X0 * T + 20, TOP)
	_run(w, STEPS_HALF + 30)
	_check(w.lift_offset[0] > -R and not w.fragile_broken[0] and not w.fragile_cracked[0] and _no_overlaps(w),
			"знизу полиця — стеля: важкий уперся, ліфт став, полиця ціла (на ній ніхто не стоїть)")
	# Важкий згори на полиці над u: ламає її й падає на u, u їде вниз
	var w2 := _lift(shelf)
	var h2 := w2.players[Sim.HEAVY]
	_place(h2, U_X0 * T + 10, 7 * T)
	_run(w2, 10)
	_check(w2.fragile_broken[0], "важкий зламав полицю над ліфтом")
	_run(w2, STEPS_HALF + 60)
	_check(_on(w2, h2, 0) and w2.lift_offset[0] == R, "провалився на u, і вона опустилась")


# --- Перезапуск і детермінізм ------------------------------------------------

func _test_restart() -> void:
	var w := _lift()
	_place(w.players[Sim.HEAVY], U_X0 * T + 10, TOP)
	_run(w, STEPS_HALF + 10)
	var r := _lift()
	_check(w.lift_offset[0] == R and r.lift_offset[0] == 0.0 and r.lift_move[0] == 0,
			"перезапуск (новий Sim з нового розбору) повертає ліфт у рівновагу")


## Два ліфти врівень із підлогою над ямами: герої заходять на платформи пішки. Ящик на v другого ліфта.
func _det_level() -> Sim:
	return Sim.new(LevelData.parse(PackedStringArray([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#........#####...............#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#..1.2.....e.......O.....O...#",
		"######uu#######vv####uu##vv###",
		"######..#######..####..##..###",
		"######..#######..####..##..###",
		"##############################",
	]), [], "v2"))


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 70) % 2 == 0 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": t % 120 < 3, "ability": t % 97 < 2},
				{"move_x": 1.0 if (t / 45) % 2 == 0 else -1.0, "move_y": -1.0 if (t / 40) % 2 == 0 else 0.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 31 < 14,
				"dash": t % 53 < 2}]
	var a := _det_level()
	var b := _det_level()
	var starts := 0
	var clean := true
	for t in 4000:
		a.step(script.call(t))
		b.step(script.call(t))
		starts += a.events.filter(func(e): return e.type == "lift_start").size()
		if clean and not _no_overlaps(a):
			clean = false
			print("  перетин на кроці ", t)
	_check(_snapshot(a) == _snapshot(b), "детермінізм на v2-рівні з двома ліфтами (рушали %d раз)" % starts)
	_check(starts > 0, "у прогоні ліфт хоч раз рушив")
	_check(clean, "за весь прогін ніхто не опинився в стіні чи в платформі")


# --- Допоміжне -----------------------------------------------------------

func _is_lift_event(e: Dictionary) -> bool:
	return str(e.type).begins_with("lift_")


func _on(w: Sim, b: Sim.Body, side: int) -> bool:
	return b.on_ground and w._rests_on_lift(b, 0, side)


## Ніхто (герої, ящики) не перетинає тайлів і платформ.
func _no_overlaps(w: Sim) -> bool:
	var all: Array = []
	all.append_array(w.players)
	all.append_array(w.crates)
	for b: Sim.Body in all:
		if w._box_hits_tile(b.x, b.y, b.w, b.h) or w._box_hits_lift(b.x, b.y, b.w, b.h):
			print("  перетин: ", b, " ", b.x, ",", b.y)
			return false
	return true


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


func _run(w: Sim, n: int) -> Array:
	var evs: Array = []
	for i in n:
		w.step([IDLE, IDLE])
		evs.append_array(w.events)
	return evs


## Ставить тіло лівим краєм у x, низом у bottom.
func _place(p: Sim.Body, x: float, bottom: float) -> void:
	p.x = x
	p.y = bottom - p.h
	p.prev_x = p.x
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.bell.to_array(), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		print("  ✗ ", msg)
		failures += 1
