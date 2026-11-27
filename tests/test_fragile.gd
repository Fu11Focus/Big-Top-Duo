extends SceneTree
## Крихка полиця (v2, design/mechanics-v2.md 4.2) і спільні основи наступних механік:
## вага на ділянці крізь стос (плити v2, полиці), «виштовхни або не рухайся» (двері v2, далі ліфт).
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const SHELF_X0 := 10 # перша клітинка полиці
const SHELF_LEN := 5
const SHELF_ROW := 12
const SHELF_CX := (SHELF_X0 + SHELF_LEN / 2.0) * T # центр полиці по x
const PIT_FLOOR := 15 * T # дно ями під полицею

var failures := 0


func _init() -> void:
	_test_parse()
	_test_light_holds()
	_test_heavy_breaks()
	_test_pyramid_breaks()
	_test_crate_breaks()
	_test_broken_stays_restart_restores()
	_test_plate_weight_v1_v2()
	_test_evict_all_or_nothing()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Підлога на рядку 12, посередині (колонки 10–14) замість неї крихка полиця над ямою з дном
## на рядку 15. Важкий у колонці 3, легкий у 5, ящик у 20.
func _shelf_rows() -> PackedStringArray:
	var rows := PackedStringArray()
	rows.append("#".repeat(30))
	for i in 10:
		rows.append("#" + ".".repeat(28) + "#")
	rows.append("#..1.2..............O........#")
	rows.append("#".repeat(10) + "=".repeat(SHELF_LEN) + "#".repeat(15))
	rows.append("#".repeat(10) + ".".repeat(SHELF_LEN) + "#".repeat(15))
	rows.append("#".repeat(10) + ".".repeat(SHELF_LEN) + "#".repeat(15))
	rows.append("#".repeat(30))
	return rows


func _shelf(rules := "v2") -> Sim:
	return Sim.new(LevelData.parse(_shelf_rows(), [], rules))


## Рівна підлога (верх на рядку 12), плита в колонці 11, двері A в колонці 17, ящик у колонці 1.
func _plate_rows() -> PackedStringArray:
	return PackedStringArray([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#................#...........#",
		"#................A...........#",
		"#O..1.2....a.....A...........#",
		"##############################",
	])


# --- Розбір --------------------------------------------------------------

func _test_parse() -> void:
	var lvl := LevelData.parse(_shelf_rows(), [], "v2")
	_check(lvl.errors.is_empty() and lvl.fragiles.size() == 1, "v2: ряд «=» — одна крихка полиця, без помилок")
	var f: Dictionary = lvl.fragiles[0]
	_check(f.row == SHELF_ROW and f.x0 == SHELF_X0 and f.len == SHELF_LEN, "полиця: рядок 12, колонки 10–14")
	_check(lvl.solid_at(SHELF_X0, SHELF_ROW) and lvl.fragile_at(SHELF_X0 + 4, SHELF_ROW),
			"ціла полиця тверда")
	var v1 := LevelData.parse(_shelf_rows(), [], "v1")
	_check(not v1.errors.is_empty() and v1.fragiles.is_empty() and not v1.solid_at(SHELF_X0, SHELF_ROW),
			"v1: «=» — помилка розбору, полиці немає")


# --- Поріг ваги ----------------------------------------------------------

func _test_light_holds() -> void:
	var w := _shelf()
	_settle(w)
	var light := w.players[Sim.LIGHT]
	var evs := _walk_collect(w, light, SHELF_CX, 90)
	_check(not w.fragile_broken[0] and light.on_ground and is_equal_approx(light.bottom(), SHELF_ROW * T),
			"легкий (вага 1) стоїть на полиці, вона тримає")
	_check(w.fragile_cracked[0] and is_equal_approx(w.fragile_load[0], 1.0),
			"під легким тріщини: cracked, вага на полиці 1")
	_check(evs.filter(func(e): return e.type == "fragile_crack" and e.id == Sim.LIGHT).size() == 1,
			"подія fragile_crack — один раз, від легкого")
	_walk_to(w, light, 17 * T, 120)
	_check(not w.fragile_broken[0] and light.x > 15 * T and w.fragile_cracked[0]
			and is_equal_approx(w.fragile_load[0], 0.0),
			"легкий перейшов полицю: ціла, тріщини лишились, вага 0")


func _test_heavy_breaks() -> void:
	var w := _shelf()
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	_put(w, w.players[Sim.LIGHT], 25 * T) # легкий не заважає
	var evs := _walk_collect(w, heavy, SHELF_CX, 150)
	var breaks := evs.filter(func(e): return e.type == "fragile_break")
	_check(w.fragile_broken[0] and breaks.size() == 1 and breaks[0].id == Sim.HEAVY,
			"важкий (вага 2) ламає полицю (подія fragile_break від важкого)")
	var empty := true
	for tx in range(SHELF_X0, SHELF_X0 + SHELF_LEN):
		if w.level.solid_at(tx, SHELF_ROW):
			empty = false
	_check(empty, "зламалась уся полиця: усі 5 тайлів порожні")
	_settle(w, 60)
	_check(heavy.on_ground and is_equal_approx(heavy.bottom(), PIT_FLOOR), "важкий провалився на дно ями")


func _test_pyramid_breaks() -> void:
	var w := _shelf()
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_put(w, light, SHELF_CX)
	_check(not w.fragile_broken[0] and w.fragile_cracked[0], "легкий на полиці: тріщини, тримає")
	# Важкий стає легкому на голову: на полиці безпосередньо лише легкий, вага крізь стос 1 + 2
	_place(heavy, light.x + (light.w - heavy.w) / 2, light.y - 2.0)
	var evs: Array = []
	for i in 10:
		w.step([IDLE, IDLE])
		evs.append_array(w.events)
	var breaks := evs.filter(func(e): return e.type == "fragile_break")
	_check(w.fragile_broken[0] and breaks.size() == 1 and is_equal_approx(float(breaks[0].weight), 3.0)
			and breaks[0].id == Sim.LIGHT,
			"піраміда (важкий на легкому) ламає полицю: вага крізь стос 3")
	_settle(w, 60)
	_check(light.on_ground and light.y > SHELF_ROW * T, "обоє провалились")


func _test_crate_breaks() -> void:
	var w := _shelf()
	_settle(w)
	var c := w.crates[0]
	c.x = SHELF_CX - c.w / 2
	c.prev_x = c.x
	var evs: Array = []
	for i in 5:
		w.step([IDLE, IDLE])
		evs.append_array(w.events)
	_check(w.fragile_broken[0] and evs.any(func(e): return e.type == "fragile_break" and e.id == -1),
			"ящик (вага 2, як у документі) ламає полицю")
	_settle(w, 60)
	_check(c.on_ground and is_equal_approx(c.bottom(), PIT_FLOOR), "ящик упав на дно ями")


func _test_broken_stays_restart_restores() -> void:
	var w := _shelf()
	_settle(w)
	_put(w, w.players[Sim.LIGHT], 25 * T)
	_walk_to(w, w.players[Sim.HEAVY], SHELF_CX, 150)
	_settle(w, 300)
	_check(w.fragile_broken[0] and not w.level.solid_at(SHELF_X0 + 2, SHELF_ROW)
			and w.level.tiles[SHELF_ROW * w.level.width + SHELF_X0] == LevelData.EMPTY,
			"зламана полиця не відновлюється (300 кроків по тому)")
	# Перезапуск кімнати (main._restart_room) — новий Sim з нового розбору тієї самої карти
	var r := _shelf()
	_check(not r.fragile_broken[0] and not r.fragile_cracked[0] and r.level.fragile_at(SHELF_X0 + 2, SHELF_ROW),
			"перезапуск відновлює полицю без тріщин")
	_check(w.level.tiles != r.level.tiles, "перезапуск не ділить тайли зі старим станом")


# --- Вага крізь стос (плити) ----------------------------------------------

func _test_plate_weight_v1_v2() -> void:
	for rules: String in ["v1", "v2"]:
		var stack := rules == "v2"
		var w := Sim.new(LevelData.parse(_plate_rows(), [], rules))
		_settle(w)
		var heavy := w.players[Sim.HEAVY]
		var light := w.players[Sim.LIGHT]
		_put(w, heavy, 11 * T + 8)
		_place(light, heavy.x + (heavy.w - light.w) / 2, heavy.y - 2.0)
		_settle(w, 10)
		var pw := w.plate_weight(0)
		_check(light.standing_on == Sim.HEAVY and w.plate_down[0] and w.door_open[0]
				and is_equal_approx(float(pw.weight), 3.0 if stack else 2.0) and pw.first == Sim.HEAVY,
				"%s: піраміда на плиті — вага %s, плита натиснута" % [rules, "3 (крізь стос)" if stack else "2 (як було)"])
		_put(w, heavy, 4 * T)
		_settle(w, 30)
		_put(w, light, 22 * T)
		_check(not w.plate_down[0], "%s: усі зійшли — плиту відпущено" % rules)
		var c := w.crates[0]
		c.x = 11 * T
		c.prev_x = c.x
		_settle(w, 5)
		_place(light, c.x + (c.w - light.w) / 2, c.y - 2.0)
		_settle(w, 10)
		pw = w.plate_weight(0)
		_check(light.on_crate == 0 and w.plate_down[0]
				and is_equal_approx(float(pw.weight), 3.0 if stack else 2.0) and pw.first == -1,
				"%s: легкий на ящику на плиті — вага %s" % [rules, "3 (крізь стос)" if stack else "2 (як було)"])
		_put(w, light, 22 * T)
		pw = w.plate_weight(0)
		_check(is_equal_approx(float(pw.weight), 2.0), "%s: ящик сам на плиті — 2" % rules)


# --- «Виштовхни або не рухайся» ---------------------------------------------

func _test_evict_all_or_nothing() -> void:
	# Стіна в колонці 11 (рядки 10–11); проріз — колонка 10 (рядки 10–11)
	var w := Sim.new(LevelData.parse(PackedStringArray([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#..........#.................#",
		"#..1.2.....#.................#",
		"##############################",
	]), [], "v2"))
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var area := Rect2(10 * T, 10 * T, T, 2 * T)
	# Важкий заходить у проріз лівим боком, легкий — правим, упритул до стіни
	_place(heavy, 10 * T - 5.0, 12 * T)
	_place(light, 11 * T - light.w, 12 * T)
	var hx := heavy.x
	var lx := light.x
	var moved: Array[Dictionary] = w._evict(area)
	_check(moved.is_empty() and heavy.x == hx and light.x == lx,
			"виштовхни або не рухайся: легкому нікуди — нікого не зсунуто (важкого повернуто)")
	# Тепер лише важкий у прорізі: його виштовхує ліворуч
	_place(light, 20 * T, 12 * T)
	moved = w._evict(area)
	_check(moved.size() == 1 and moved[0].body == heavy and moved[0].side == -1
			and is_equal_approx(heavy.x + heavy.w, 10 * T), "один у прорізі — виштовхнуто на ближчий бік")
	_check(w._evict(area).is_empty() and w._bodies_in(area).is_empty(), "порожній проріз: нікого зсувати")


# --- Детермінізм ---------------------------------------------------------

func _det_level() -> Sim:
	return Sim.new(LevelData.parse(PackedStringArray([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#.......@..........@.........#",
		"#............................#",
		"#...........##=####..........#",
		"#............................#",
		"#.....@..........#.....@.....#",
		"#................#...........#",
		"#................A...........#",
		"#O..1.2....e..a..A.......O...#",
		"#######===########====########",
		"#######...########....########",
		"##############################",
	]), [], "v2"))


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": t % 120 < 3, "ability": t % 97 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.5, "move_y": -1.0 if (t / 40) % 2 == 0 else 0.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 31 < 14,
				"dash": t % 53 < 2}]
	var a := _det_level()
	var b := _det_level()
	var breaks := 0
	for t in 2000:
		a.step(script.call(t))
		b.step(script.call(t))
		breaks += a.events.filter(func(e): return e.type == "fragile_break").size()
	_check(_snapshot(a) == _snapshot(b), "детермінізм на v2-рівні з крихкими полицями (зламано %d)" % breaks)
	_check(breaks > 0, "у прогоні хоч одна полиця зламалась")


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить тіло лівим краєм у x, низом у bottom.
func _place(p: Sim.Body, x: float, bottom: float) -> void:
	p.x = x
	p.y = bottom - p.h
	p.prev_x = p.x
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0


## Ставить героя центром у cx на підлогу під ним (без руху).
func _put(w: Sim, p: Sim.Player, cx: float) -> void:
	p.x = cx - p.w / 2
	p.vx = 0.0
	p.prev_x = p.x
	_settle(w, 10)


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
	return {"move_x": move, "jump": false, "bump": false, "action": false, "ability": false}


func _walk_to(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	_walk_collect(w, p, cx, ticks)


func _walk_collect(w: Sim, p: Sim.Player, cx: float, ticks: int) -> Array:
	var evs: Array = []
	for i in ticks:
		var inp := [IDLE, IDLE]
		inp[p.id] = _walk(p, cx)
		w.step(inp)
		evs.append_array(w.events)
	return evs


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.bell.to_array(), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		print("  ✗ ", msg)
		failures += 1
