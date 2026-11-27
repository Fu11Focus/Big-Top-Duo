extends SceneTree
## Механіки v2 (ADR-0010) за перемикачем правил кімнати: без гирі, батіг лише до кілець,
## двері тримає лише плита (проріз виштовхує), важка плита (вага від 2).
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const ABILITY := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": true}
const FLOOR := 12 * T # верх підлоги в рівнях нижче

var failures := 0


func _init() -> void:
	_test_switch_default_v1()
	_test_parse_v2()
	_test_no_kettlebell()
	_test_whip_ignores_partner_and_crate()
	_test_whip_ring_pulls_light()
	_test_whip_ring_out_of_reach()
	_test_door_v1_held_by_crate()
	_test_door_v2_pushes_body()
	_test_door_v2_pushes_crate_tie()
	_test_door_v2_blocked_side()
	_test_door_v2_no_room_stays_open()
	_test_heavy_plate()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога (верх на 12 тайлах): ящик у колонці 1, плита в колонці 11 (символ plate),
## двері A в колонці 17 (рядки 10–11), кільце (якщо ring) у колонці 10, рядок 8.
func _rows(plate := "a", ring := false) -> PackedStringArray:
	var rows := PackedStringArray([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#..........@.................#" if ring else "#............................#",
		"#................#...........#",
		"#................A...........#",
		"#O..1.2....%s.....A...........#" % plate,
		"##############################",
	])
	return rows


func _flat(rules := "v2", plate := "a", ring := false) -> Sim:
	return Sim.new(LevelData.parse(_rows(plate, ring), [], rules))


# --- Перемикач -----------------------------------------------------------

func _test_switch_default_v1() -> void:
	var all_v1 := true
	var all_v2 := true
	var n_v1 := 0
	for i in Rooms.count():
		var lvl := Rooms.load_room(i)
		var declared: String = Rooms.LIST[i].get("rules", "v1")
		if declared == "v1":
			n_v1 += 1
			all_v1 = all_v1 and lvl.rules == LevelData.RULES_V1 and lvl.errors.is_empty()
		else:
			all_v2 = all_v2 and declared == "v2" and lvl.rules == LevelData.RULES_V2 and lvl.errors.is_empty()
	_check(all_v1, "усі %d ручних кімнат без поля rules — правила v1, без помилок розбору" % n_v1)
	_check(all_v2, "ручні кімнати з \"rules\": \"v2\" (%d) — правила v2, без помилок розбору" % (Rooms.count() - n_v1))
	var w := _flat("v1")
	_check(not w.level.is_v2() and w.bell.holder == Sim.HEAVY, "без rules (v1): гиря в руках важкого")
	var d := Sim.new(LevelData.parse(_rows()))
	_check(d.level.rules == LevelData.RULES_V1, "parse() без аргументу rules — v1")


func _test_parse_v2() -> void:
	var lvl := LevelData.parse(_rows("e", true), [], "v2")
	_check(lvl.is_v2() and lvl.errors.is_empty(), "v2-карта з кільцем і важкою плитою розбирається без помилок")
	_check(lvl.rings.size() == 1 and lvl.rings[0] == Vector2i(11, 8), "кільце @ у клітинці (11, 8)")
	_check(lvl.plates.size() == 1 and lvl.plates[0].heavy and lvl.plates[0].letter == 0,
			"e — важка плита літери a")
	var rows := _rows()
	rows[11] = "#O..1.2W...a.....A...........#"
	var bad := LevelData.parse(rows, [], "v2")
	_check(not bad.errors.is_empty() and bad.kettlebell_cell.x < 0, "W у v2-кімнаті — помилка розбору, гирі на карті немає")
	var bad_ring := LevelData.parse(_rows("a", true), [], "v1")
	_check(not bad_ring.errors.is_empty() and bad_ring.rings.is_empty(), "@ у v1-кімнаті — помилка розбору")
	var bad_rules := LevelData.parse(_rows(), [], "v9")
	_check(not bad_rules.errors.is_empty() and bad_rules.rules == LevelData.RULES_V1, "невідомий набір правил — помилка, v1")


# --- Гиря ----------------------------------------------------------------

func _test_no_kettlebell() -> void:
	var w := _flat()
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	_check(w.bell.holder == Sim.BELL_ABSENT, "v2: гирі немає (ні в руках, ні на рівні)")
	var evs: Array = []
	for i in 40:
		w.step([ABILITY if i % 10 < 3 else IDLE, IDLE])
		evs.append_array(w.events)
	_check(not evs.any(func(e): return String(e.type).begins_with("kettlebell")) \
			and w.bell.holder == Sim.BELL_ABSENT, "v2: Y важкого нічого не робить")
	_check(heavy.on_ground and absf(heavy.bottom() - FLOOR) < 0.5, "важкий так само стоїть на підлозі")


# --- Батіг ---------------------------------------------------------------

## Легкий б'є батогом швидким ударом уперед (куди дивиться).
func _tap_whip(w: Sim, light: Sim.Player) -> Array:
	var evs: Array = []
	for i in 30:
		var inp := [IDLE, ABILITY if i < 2 else IDLE]
		w.step(inp)
		evs.append_array(w.events)
	return evs


func _test_whip_ignores_partner_and_crate() -> void:
	for rules in ["v1", "v2"]:
		var w := _flat(rules)
		_settle(w)
		var heavy := w.players[Sim.HEAVY]
		var light := w.players[Sim.LIGHT]
		_put(w, heavy, 4 * T + 8)
		_put(w, light, 7 * T + 8)
		light.facing = -1
		var hx := heavy.x
		var evs := _tap_whip(w, light)
		var whip: Array = evs.filter(func(e): return e.type == "whip")
		if rules == "v1":
			_check(whip.size() == 1 and whip[0].target == Sim.HEAVY and absf(heavy.x - hx) > 4.0,
					"v1 (контроль): батіг тягне напарника")
		else:
			_check(whip.size() == 1 and not whip[0].hit and absf(heavy.x - hx) < 0.5 and not heavy.pulled(),
					"v2: батіг не чіпляє напарника")
	for rules in ["v1", "v2"]:
		var w := _flat(rules)
		_settle(w)
		var light := w.players[Sim.LIGHT]
		var crate := w.crates[0]
		_put(w, w.players[Sim.HEAVY], 14 * T)
		_put(w, light, 5 * T)
		light.facing = -1
		var cx := crate.x
		var evs := _tap_whip(w, light)
		var whip: Array = evs.filter(func(e): return e.type == "whip")
		if rules == "v1":
			_check(whip.size() == 1 and whip[0].crate == 0 and absf(crate.x - cx) > 4.0, "v1 (контроль): батіг тягне ящик")
		else:
			_check(whip.size() == 1 and not whip[0].hit and absf(crate.x - cx) < 0.5, "v2: батіг не чіпляє ящик")


## Легкий тримає Y, цілиться стіком у (mx, my) і відпускає. Повертає події удару й кроки після нього.
func _aimed_whip(w: Sim, mx: float, my: float, after: int) -> Array:
	var evs: Array = []
	for i in Sim.WHIP_TAP_STEPS + 4:
		w.step([IDLE, {"move_x": mx, "move_y": my, "ability": true}])
		evs.append_array(w.events)
	for i in after:
		w.step([IDLE, IDLE])
		evs.append_array(w.events)
	return evs


func _test_whip_ring_pulls_light() -> void:
	var w := _flat("v2", "a", true)
	_settle(w)
	var light := w.players[Sim.LIGHT]
	var heavy := w.players[Sim.HEAVY]
	_put(w, heavy, 3 * T)
	_put(w, light, 9 * T + 8) # кільце (11, 8): ≈2 тайли праворуч і ≈3.5 угору від центру легкого
	var hang := w.ring_hang_point(light, 0)
	var evs: Array = []
	for i in Sim.WHIP_TAP_STEPS + 4:
		w.step([IDLE, {"move_x": 0.5, "move_y": -0.85, "ability": true}])
	w.step([IDLE, IDLE])
	evs.append_array(w.events)
	var whip: Array = evs.filter(func(e): return e.type == "whip")
	_check(whip.size() == 1 and whip[0].hit and whip[0].ring == 0 and light.ring_pull == 0 and light.pulled(),
			"v2: батіг влучив у кільце, легкий летить до нього")
	var n := 0
	var top := light.y
	while light.ring_pull != -1 and n < 60:
		w.step([IDLE, IDLE])
		top = minf(top, light.y)
		n += 1
	_check(n <= roundi(Sim.WHIP_PULL_TIME / Sim.STEP) + 1, "долетів за WHIP_PULL_TIME (%d кроків)" % n)
	_check(absf(light.x - hang.x) < 0.5 and absf(light.bottom() - hang.y) < 0.5,
			"легкий під кільцем: руки на кільці (x %.1f/%.1f, низ %.1f/%.1f)" % [light.x, hang.x, light.bottom(), hang.y])
	_check(light.vy == 0.0 and light.vx == 0.0 and not light.pulled(), "у точці під кільцем швидкість погашено")
	_check(absf(heavy.x - (3 * T - heavy.w / 2)) < 0.5, "напарник не зрушив")
	for i in 90:
		w.step([IDLE, IDLE])
	_check(light.on_ground and absf(light.bottom() - FLOOR) < 0.5, "далі легкий падає сам і стає на підлогу")


func _test_whip_ring_out_of_reach() -> void:
	var w := _flat("v2", "a", true)
	_settle(w)
	var light := w.players[Sim.LIGHT]
	_put(w, light, 4 * T) # ≈7 тайлів убік — далі за WHIP_RANGE
	var evs := _aimed_whip(w, 0.9, -0.4, 5)
	var whip: Array = evs.filter(func(e): return e.type == "whip")
	_check(whip.size() == 1 and not whip[0].hit and light.ring_pull == -1, "v2: кільце далі за дальність батога не чіпляється")


# --- Двері ---------------------------------------------------------------

func _test_door_v1_held_by_crate() -> void:
	var w := _flat("v1")
	_settle(w)
	var light := w.players[Sim.LIGHT]
	_put(w, light, 11 * T + 8)
	_put_crate(w, w.crates[0], 17 * T)
	_walk_to(w, light, 3 * T, 200)
	_check(w.door_open[0], "v1 (контроль): ящик у прорізі тримає двері")


## Чи не перетинає тіло жодного твердого тайла.
func _in_wall(w: Sim, b: Sim.Body) -> bool:
	for ty in range(floori(b.y / T), floori((b.bottom() - 0.001) / T) + 1):
		for tx in range(floori(b.x / T), floori((b.x + b.w - 0.001) / T) + 1):
			if w.level.solid_at(tx, ty):
				return true
	return false


func _test_door_v2_pushes_body() -> void:
	var w := _flat()
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_put(w, light, 11 * T + 8)
	_put(w, heavy, 15 * T)
	_walk_to(w, heavy, 17 * T + 10, 300) # центр правіше за середину прорізу (17.5 тайла)
	_check(w.door_open[0] and w.door_occupied(0), "важкий у прорізі відчинених дверей")
	var evs := _walk_collect(w, light, 7 * T, 150)
	_check(not w.door_open[0] and w.level.solid_at(17, 11), "v2: плиту відпущено — двері зачинились на важкому")
	_check(evs.any(func(e): return e.type == "door_push" and e.id == Sim.HEAVY and e.side == 1),
			"двері виштовхнули важкого на ближчий (правий) бік (подія door_push)")
	_check(absf(heavy.x - 18 * T) < 0.01 and not _in_wall(w, heavy), "важкий стоїть праворуч від дверей, не в стіні")
	# Легкий у прорізі, центр лівіше середини — на лівий бік
	w = _flat()
	_settle(w)
	heavy = w.players[Sim.HEAVY]
	light = w.players[Sim.LIGHT]
	_put(w, heavy, 11 * T + 8)
	_put(w, light, 17 * T + 6)
	_walk_to(w, heavy, 4 * T, 250)
	_check(not w.door_open[0] and absf(light.x + light.w - 17 * T) < 0.01 and not _in_wall(w, light),
			"v2: легкого в прорізі виштовхнуло ліворуч, двері зачинені")


func _test_door_v2_pushes_crate_tie() -> void:
	var w := _flat()
	_settle(w)
	var light := w.players[Sim.LIGHT]
	_put(w, light, 11 * T + 8)
	var crate := w.crates[0]
	_put_crate(w, crate, 17 * T) # центр ящика рівно посередині прорізу
	_check(w.door_open[0], "ящик у прорізі відчинених дверей")
	_walk_to(w, light, 3 * T, 200)
	_check(not w.door_open[0], "v2: ящик у прорізі не тримає двері")
	_check(absf(crate.x - 16 * T) < 0.01 and not _in_wall(w, crate),
			"нічия: ящик виштовхнуто в бік свого дому (ліворуч)")


func _test_door_v2_blocked_side() -> void:
	# Праворуч від дверей ящик: важкого, що ближче до правого боку, виштовхує ліворуч
	var w := _flat()
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_put(w, light, 11 * T + 8)
	_put(w, heavy, 17 * T + 10)
	_put_crate(w, w.crates[0], 18 * T + 1)
	_check(w.door_open[0] and w.door_occupied(0) and w.crates[0].x - (heavy.x + heavy.w) < heavy.w,
			"важкий у прорізі ближче до правого боку, праворуч ящик")
	_walk_to(w, light, 7 * T, 150)
	_check(not w.door_open[0] and absf(heavy.x + heavy.w - 17 * T) < 0.01 and not _in_wall(w, heavy),
			"v2: праворуч тісно — важкого виштовхнуло ліворуч")


func _test_door_v2_no_room_stays_open() -> void:
	# Двері-кишеня (6, 3): зліва й справа стіни, знизу підлога. Легкий у кишені — виштовхнути нікуди,
	# тож двері лишаються відчиненими (не розчавлюють і не ховають у стіну), а зачиняються, щойно він вийде
	var w := Sim.new(LevelData.parse(PackedStringArray([
		"##########",
		"#........#",
		"#..2.....#",
		"#....#A#a#",
		"#.1..#####",
		"##########",
	]), [], "v2"))
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, 8 * T + (T - heavy.w) / 2, 4 * T)
	_settle(w, 5)
	_check(w.plate_down[0] and w.door_open[0], "важкий на плиті, двері-кишеня відчинені")
	_place(light, 6 * T + (T - light.w) / 2, 4 * T)
	_settle(w, 5)
	_place(heavy, 2 * T, 5 * T)
	_settle(w, 10)
	_check(not w.plate_down[0] and w.door_open[0] and not _in_wall(w, light),
			"v2: у кишені нікуди виштовхнути — двері лишаються відчиненими, легкий не в стіні")
	_place(light, 3 * T, 3 * T)
	_settle(w, 30)
	_check(not w.door_open[0] and not _in_wall(w, light), "легкий вийшов — двері зачинились")


## Ставить тіло лівим краєм у x, низом у bottom.
func _place(p: Sim.Body, x: float, bottom: float) -> void:
	p.x = x
	p.y = bottom - p.h
	p.prev_x = p.x
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0


# --- Важка плита ---------------------------------------------------------

func _test_heavy_plate() -> void:
	# Легкий сам — ні
	var w := _flat("v2", "e")
	_settle(w)
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_put(w, light, 11 * T + 8)
	_check(not w.plate_down[0] and not w.door_open[0], "важка плита: легкий сам не тисне")
	_put(w, light, 14 * T)
	_put(w, heavy, 11 * T + 8)
	_check(w.plate_down[0] and w.door_open[0], "важка плита: важкий тисне, двері відчинені")
	_put(w, heavy, 4 * T)
	_check(not w.plate_down[0], "важкий зійшов — плиту відпущено")
	_put_crate(w, w.crates[0], 11 * T)
	_check(w.plate_down[0] and w.door_open[0], "важка плита: ящик тисне")
	# Звичайна плита: легкий тисне
	w = _flat("v2", "a")
	_settle(w)
	_put(w, w.players[Sim.LIGHT], 11 * T + 8)
	_check(w.plate_down[0], "звичайна плита: легкий тисне")


# --- Детермінізм ---------------------------------------------------------

func _det_level() -> Sim:
	return Sim.new(LevelData.parse(PackedStringArray([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#.......@..........@.........#",
		"#............................#",
		"#...........#####............#",
		"#............................#",
		"#.....@..........#.....@.....#",
		"#................#...........#",
		"#................A...........#",
		"#O..1.2....e..a..A.......O...#",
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
	var rings := 0
	var pushes := 0
	for t in 2000:
		a.step(script.call(t))
		b.step(script.call(t))
		rings += a.events.filter(func(e): return e.type == "whip" and e.ring != -1).size()
		pushes += a.events.filter(func(e): return e.type == "door_push").size()
	_check(_snapshot(a) == _snapshot(b),
			"детермінізм на v2-рівні (влучань у кільця %d, виштовхувань %d)" % [rings, pushes])
	_check(not a.players.any(func(p): return _in_wall(a, p)), "після 2000 кроків ніхто не в стіні")


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить героя центром у cx на підлогу під ним (без руху).
func _put(w: Sim, p: Sim.Player, cx: float) -> void:
	p.x = cx - p.w / 2
	p.vx = 0.0
	p.prev_x = p.x
	_settle(w, 10)


func _put_crate(w: Sim, c: Sim.Crate, x: float) -> void:
	c.x = x
	c.prev_x = x
	_settle(w, 5)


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
