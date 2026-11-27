extends SceneTree
## Об'єкти світу (P3): плити-кнопки, двері, ящики; кімнати «Кнопка» й «Дві кнопки».
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const JUMP := {"move_x": 0.0, "move_y": 0.0, "jump": true, "bump": false, "action": false, "ability": false}
const FLOOR := 12 * T # верх підлоги в рівнях нижче

var failures := 0


func _init() -> void:
	_test_parse()
	_test_plate_by_hero()
	_test_plate_by_crate()
	_test_plates_same_letter()
	_test_latch()
	_test_door_solid()
	_test_door_blocks_whip()
	_test_crate_push_heavy()
	_test_crate_push_light()
	_test_crate_wall_for_flight()
	_test_crate_stand_and_stack()
	_test_crate_falls()
	_test_crate_chain_and_riders()
	_test_crate_seesaw()
	_test_crate_pit_returns()
	_test_room_plate_solvable()
	_test_room_plate_hold_door_fails()
	_test_room_plate_sealed()
	_test_room_two_plates_solvable()
	_test_room_two_plates_body_cant_pass()
	_test_room_two_plates_needs_both()
	_test_room_two_plates_sealed()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога (верх на 12 тайлах): ящик у кутку (колонка 1), плита a в колонці 11, двері A в колонці 17.
func _flat() -> Sim:
	return Sim.new(LevelData.parse([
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
	]))


## Як _flat(), але з кільцем @ у клітинці (15, 9), ліворуч від дверей A.
func _flat_ring() -> Sim:
	return Sim.new(LevelData.parse([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#..............@.#...........#",
		"#................A...........#",
		"#O..1.2....a.....A...........#",
		"##############################",
	]))


## Дві плити a (колонки 1 і 16) і двері A; плита b «на один раз» (колонка 13) і двері B.
func _two_plates() -> Sim:
	return Sim.new(LevelData.parse([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#................#..#........#",
		"#................A..B........#",
		"#a....1.2....b..aA..B........#",
		"##############################",
	], ["b"]))


## Підкидна дошка (колонки 10..14, опора 12) і ящик лежить у кутку.
func _board() -> Sim:
	return Sim.new(LevelData.parse([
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
		"#............................#",
		"#O1.2.....SSSSS..............#",
		"##############################",
	]))


## Прірва в колонках 14..15 (наскрізь), ящик у колонці 9.
func _pit() -> Sim:
	return Sim.new(LevelData.parse([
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
		"#............................#",
		"#.1.2....O...................#",
		"##############..##############",
	]))


# --- Розбір карти --------------------------------------------------------

func _test_parse() -> void:
	var lvl := LevelData.parse(_two_plates_rows(), ["b"])
	_check(lvl.plates.size() == 3, "три плити (%d)" % lvl.plates.size())
	_check(lvl.plates[0].cell == Vector2i(1, 11) and lvl.plates[0].letter == 0 and not lvl.plates[0].latch,
			"плита a: клітинка, літера, звичайна")
	_check(lvl.plates[1].letter == 1 and lvl.plates[1].latch, "плита b — «на один раз» з поля latch")
	_check(lvl.doors.size() == 2 and lvl.doors[0] == {"letter": 0, "x": 17, "y0": 10, "h": 2},
			"двері — вертикальна група з двох тайлів (%s)" % str(lvl.doors))
	_check(lvl.solid_at(17, 11) and lvl.door_at(17, 11) and not lvl.solid_at(4, 11),
			"двері на старті зачинені й тверді, клітинка плити — повітря")
	var w := _flat()
	_check(w.crates.size() == 1 and absf(w.crates[0].bottom() - FLOOR) < 0.01 and w.crates[0].x == 1 * T,
			"ящик стоїть на підлозі у своїй клітинці")
	_check(w.door_open == [false] and w.plate_down == [false], "стан: двері зачинені, плита відпущена")


func _two_plates_rows() -> PackedStringArray:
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
		"#................#..#........#",
		"#................A..B........#",
		"#a....1.2....b..aA..B........#",
		"##############################",
	])


# --- Плити ---------------------------------------------------------------

func _test_plate_by_hero() -> void:
	var w := _flat()
	_settle(w)
	var light := w.players[1]
	_walk_to(w, light, 11 * T + 8, 120)
	_check(w.plate_down[0] and w.door_open[0], "легкий стоїть на плиті — плита натиснута, двері відчинені")
	_check(not w.level.solid_at(17, 11) and not w.level.solid_at(17, 10), "відчинені двері — порожні клітинки")
	_walk_to(w, light, 7 * T, 120)
	_check(not w.plate_down[0] and not w.door_open[0] and w.level.solid_at(17, 11),
			"зійшов з плити — відпущена, двері зачинились")
	# Плиту тисне лише той, хто стоїть на ній ногами, а не пролітає над нею: легкий перестрибує її
	w = _flat()
	_settle(w)
	light = w.players[1]
	light.x = 9 * T # з місця легкий перелітає 3 тайли (docs/design/reach.md), плита — в колонці 11
	_settle(w, 5)
	var pressed_in_air := false
	var flew_over := false
	for i in 50:
		w.step([IDLE, {"move_x": 1.0, "jump": true}])
		if not light.on_ground:
			pressed_in_air = pressed_in_air or w.plate_down[0]
			flew_over = flew_over or light.x > 12 * T
		elif flew_over:
			break
	_check(flew_over and not pressed_in_air, "перестрибнув плиту — у повітрі вона не натискається")
	# Самим краєчком (менше за PLATE_MIN_OVERLAP) не натиснути
	w = _flat()
	_settle(w)
	light = w.players[1]
	light.x = 11 * T - light.w + Sim.PLATE_MIN_OVERLAP - 1.0
	_settle(w, 5)
	_check(not w.plate_down[0], "краєчком ноги (%.0f од.) плиту не натиснути" % (Sim.PLATE_MIN_OVERLAP - 1.0))
	light.x = 11 * T - light.w + Sim.PLATE_MIN_OVERLAP + 0.5
	_settle(w, 5)
	_check(w.plate_down[0], "заступив на плиту на чверть тайла — натиснув")
	var evs := _events_until(w, 1, func(e): return true)
	_check(evs.is_empty(), "поки стоїть — повторних подій немає")


func _test_plate_by_crate() -> void:
	# Ящик на плиті: важкий штовхає ящик праворуч, поки той не стане на плиту
	var w := _flat()
	_settle(w)
	var heavy := w.players[0]
	var crate := w.crates[0]
	_put_crate(w, crate, 7 * T)
	_put(w, heavy, 6 * T)
	for i in 400:
		if absf(crate.x + crate.w / 2 - (11 * T + 8)) < 2.0:
			break
		w.step([{"move_x": 1.0}, IDLE])
	_settle(w, 10)
	_walk_to(w, heavy, 4 * T, 300)
	_check(w.plate_down[0] and w.door_open[0], "ящик, засунутий на плиту, тримає двері (ящик у %.1f тайла)" % (
			(crate.x + crate.w / 2) / T))


func _test_plates_same_letter() -> void:
	var w := _two_plates()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	_walk_to(w, heavy, 1 * T + 8, 300)
	_check(w.plate_down[0] and not w.door_open[0], "одна з двох плит a — двері A ще зачинені")
	_put(w, light, 16 * T + 8)
	_check(w.plate_down[2] and w.door_open[0], "обидві плити a одночасно — двері A відчинені")
	_walk_to(w, heavy, 4 * T, 200)
	_check(not w.door_open[0], "одна зійшла — двері A знову зачинені")


func _test_latch() -> void:
	var w := _two_plates()
	_settle(w)
	var light := w.players[1]
	var evs := _walk_collect(w, light, 13 * T + 8, 150)
	_check(w.plate_latched[1] and w.plate_down[1] and w.door_open[1], "плита b «на один раз» натиснута — двері B відчинені")
	_check(evs.any(func(e): return e.type == "plate_latch" and e.id == light.id)
			and not evs.any(func(e): return e.type == "plate_down" and e.index == 1),
			"подія plate_latch (а не plate_down) від легкого")
	evs = _walk_collect(w, light, 8 * T, 150)
	_check(w.plate_down[1] and w.door_open[1] and not evs.any(func(e): return e.type == "plate_up"),
			"зійшов — плита лишилась натиснутою, двері відчиненими назавжди")
	_settle(w, 600)
	_check(w.door_open[1], "через 10 секунд двері B досі відчинені")


# --- Двері ---------------------------------------------------------------

func _test_door_solid() -> void:
	var w := _flat()
	_settle(w)
	var light := w.players[1]
	_walk_to(w, light, 22 * T, 200)
	_check(light.x + light.w <= 17 * T + 0.01, "зачинені двері — стіна для героя")
	# Ящик у зачинені двері не заштовхати
	w = _flat()
	_settle(w)
	var crate := w.crates[0]
	_put_crate(w, crate, 15 * T)
	w.players[0].x = 13 * T
	_settle(w, 5)
	for i in 200:
		w.step([{"move_x": 1.0}, IDLE])
	_check(crate.x + crate.w <= 17 * T + 0.01, "ящик упирається в зачинені двері")


## Зачинені двері зупиняють батіг, як стіна: легкий за дверима не дістає кільця по той бік; відчинені — дістає.
func _test_door_blocks_whip() -> void:
	for open in [false, true]:
		var w := _flat_ring()
		_settle(w)
		var heavy := w.players[0]
		var light := w.players[1]
		if open:
			_put(w, heavy, 11 * T + 8) # важкий на плиті a — двері A відчинені
		light.x = 18 * T + 2
		_settle(w)
		_check(w.door_open[0] == open, "двері A %s" % ("відчинені" if open else "зачинені"))
		# Кільце (15, 9) ліворуч-угорі, лінія від руки до нього йде крізь проріз дверей
		var aim := (w.ring_center(0) - Vector2(light.x, light.y + light.h / 2)).normalized()
		for i in Sim.WHIP_TAP_STEPS:
			w.step([IDLE, {"move_x": aim.x, "move_y": aim.y, "ability": true}])
		w.step([IDLE, {"move_x": aim.x, "move_y": aim.y}])
		var e: Array = w.events.filter(func(ev): return ev.type == "whip")
		if open:
			_check(e.size() == 1 and e[0].hit and e[0].ring == 0, "крізь відчинені двері батіг дістає кільця")
		else:
			_check(e.size() == 1 and not e[0].hit and e[0].to.x >= 18 * T - 0.01,
					"батіг крізь зачинені двері не дістає кільця (кінець %.1f)" % (e[0].to.x if e.size() > 0 else -1.0))


# --- Ящики ---------------------------------------------------------------

func _test_crate_push_heavy() -> void:
	var w := _flat()
	_settle(w)
	_put_crate(w, w.crates[0], 9 * T)
	var heavy := w.players[0]
	var crate := w.crates[0]
	heavy.x = crate.x - heavy.w - 4.0
	_settle(w, 5)
	for i in 60:
		w.step([{"move_x": 1.0}, IDLE])
	var x0 := crate.x
	for i in 30:
		w.step([{"move_x": 1.0}, IDLE])
	var speed := (crate.x - x0) / T * 2.0
	var run := float(Sim.BODIES[Sim.HEAVY].run_speed) / T
	_check(speed > 2.0 and speed < run * 0.7, "важкий штовхає ящик повільніше за біг: %.2f тайла/с (біг %.1f)" % [speed, run])
	_check(absf(heavy.x + heavy.w - crate.x) < 0.5, "важкий упритул до ящика, що їде")
	_check(absf(crate.bottom() - FLOOR) < 0.01 and crate.on_ground, "ящик їде по підлозі")


func _test_crate_push_light() -> void:
	var w := _flat()
	_settle(w)
	_put_crate(w, w.crates[0], 9 * T)
	var light := w.players[1]
	var crate := w.crates[0]
	w.players[0].x = 2 * T
	light.x = crate.x - light.w - 4.0
	_settle(w, 5)
	for i in 30:
		w.step([IDLE, {"move_x": 1.0}])
	var x0 := crate.x
	for i in 60:
		w.step([IDLE, {"move_x": 1.0}])
	var speed := (crate.x - x0) / T
	_check(speed > 0.2 and speed < 0.6, "легкий ледь зсуває ящик: %.2f тайла/с" % speed)


func _test_crate_wall_for_flight() -> void:
	# Удар пузом: легкий летить у ящик — той як стіна, політ обривається
	var w := _flat()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	_put_crate(w, crate, 12 * T)
	light.x = crate.x - light.w - 6.0
	heavy.x = light.x - heavy.w
	_settle(w, 5)
	heavy.facing = 1
	var x0 := crate.x
	w.step([{"bump": true}, IDLE])
	_check(light.launched, "легкого запущено ударом пузом")
	for i in 30:
		w.step([IDLE, IDLE])
		if not light.launched:
			break
	# Удар підкидає легкого на ≈3 тайли — він перелетить ящик заввишки 1 тайл, тож низький ящик
	# лише рахуємо: ящик не зсунувся більш як на пів одиниці
	_check(absf(crate.x - x0) < 0.5, "запущений легкий ящик не зсуває (зсув %.2f)" % (crate.x - x0))
	# Ривок у ящик: ящик — стіна, ривок обривається
	w = _flat()
	_settle(w)
	light = w.players[1]
	crate = w.crates[0]
	_put_crate(w, crate, 9 * T)
	w.players[0].x = 2 * T
	light.x = crate.x - light.w - 20.0
	_settle(w, 5)
	w.step([IDLE, JUMP])
	w.step([IDLE, JUMP])
	x0 = crate.x
	var dash := {"move_x": 1.0, "jump": true, "dash": true}
	w.step([IDLE, dash])
	for i in 10:
		w.step([IDLE, {"move_x": 1.0, "jump": true}])
	_check(absf(crate.x - x0) < 0.5 and light.x + light.w <= crate.x + 0.5 or light.bottom() <= crate.y + 0.5,
			"ривок у ящик: ящик стоїть, легкий не пройшов крізь нього")


func _test_crate_stand_and_stack() -> void:
	# На ящик стають обидва: важкий застрибує, легкий йому на голову
	var w := _flat()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	heavy.x = crate.x + (crate.w - heavy.w) / 2
	heavy.y = crate.y - heavy.h - 1.0
	_settle(w)
	_check(heavy.on_ground and absf(heavy.bottom() - crate.y) < 0.01 and heavy.on_crate == 0,
			"важкий стоїть на ящику")
	light.x = heavy.x + (heavy.w - light.w) / 2
	light.y = heavy.y - light.h - 1.0
	_settle(w)
	_check(light.standing_on == heavy.id, "легкий на голові важкого, що стоїть на ящику")
	# Застрибнути з підлоги на ящик
	w = _flat()
	_settle(w)
	light = w.players[1]
	crate = w.crates[0]
	_put_crate(w, crate, 9 * T)
	light.x = crate.x - light.w - 10.0
	_settle(w, 5)
	for i in 60:
		var to_crate := clampf((crate.x + crate.w / 2 - (light.x + light.w / 2)) / 6.0, -1.0, 1.0)
		w.step([IDLE, {"move_x": 1.0 if light.bottom() > crate.y else to_crate, "jump": i < 20}])
		if light.on_ground and light.on_crate == 0:
			break
	_check(light.on_crate == 0 and absf(light.bottom() - crate.y) < 0.01, "легкий застрибнув на ящик")
	# Ящик на ящику
	w = Sim.new(LevelData.parse([
		"##########",
		"#........#",
		"#....O...#",
		"#........#",
		"#....O...#",
		"#1.2.....#",
		"##########",
	]))
	_settle(w, 60)
	var a := w.crates[0]
	var b := w.crates[1]
	_check(absf(b.bottom() - 6 * T) < 0.01 and absf(a.bottom() - b.y) < 0.01 and a.on_crate == 1,
			"верхній ящик упав і стоїть на нижньому")


func _test_crate_falls() -> void:
	var w := _flat()
	_put_crate(w, w.crates[0], 9 * T)
	var crate := w.crates[0]
	crate.y = FLOOR - 5 * T
	crate.prev_y = crate.y
	crate.air_top_y = crate.y
	var land: Array = []
	for i in 90:
		w.step([IDLE, IDLE])
		land.append_array(w.events.filter(func(e): return e.type == "crate_land"))
	_check(crate.on_ground and absf(crate.bottom() - FLOOR) < 0.01, "ящик падає під гравітацією на підлогу")
	_check(land.size() == 1 and absf(float(land[0].drop) - 4 * T) < 1.0,
			"одна подія crate_land з висотою падіння (%s)" % str(land.map(func(e): return e.drop)))
	# Ящик падає на голову героя — стоїть на ній і їде з ним
	w = _flat()
	_settle(w)
	var heavy := w.players[0]
	crate = w.crates[0]
	heavy.x = 6 * T
	_settle(w, 5)
	crate.x = heavy.x + (heavy.w - crate.w) / 2
	crate.y = heavy.y - 3 * T
	crate.prev_x = crate.x
	crate.prev_y = crate.y
	_settle(w, 30)
	_check(crate.standing_on == heavy.id and absf(crate.bottom() - heavy.y) < 0.01, "ящик упав на голову важкого")
	var x0 := heavy.x
	for i in 20:
		w.step([{"move_x": 1.0}, IDLE])
	_check(crate.standing_on == heavy.id and absf(crate.x + crate.w / 2 - (heavy.x + heavy.w / 2)) < 0.5 \
			and heavy.x > x0 + 10.0, "ящик на голові їде з важким")


func _test_crate_chain_and_riders() -> void:
	# Ящик штовхає ящик перед собою; легкий на ящику їде разом із ним
	var w := Sim.new(LevelData.parse([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#.1.2....OO..................#",
		"##############################",
	]))
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var a := w.crates[0]
	var b := w.crates[1]
	light.x = a.x + 3.0
	light.y = a.y - light.h - 1.0
	heavy.x = a.x - heavy.w - 2.0
	_settle(w, 10)
	_check(light.on_crate == 0, "легкий стоїть на першому ящику")
	var a0 := a.x
	var b0 := b.x
	var l0 := light.x
	for i in 60:
		w.step([{"move_x": 1.0}, IDLE])
	_check(a.x - a0 > 8.0 and absf((b.x - b0) - (a.x - a0)) < 0.5, "важкий штовхає два ящики ланцюжком (%.1f, %.1f)" % [
			a.x - a0, b.x - b0])
	_check(absf((light.x - l0) - (a.x - a0)) < 0.5 and light.on_crate == 0, "легкий на ящику їде разом із ним")


func _test_crate_seesaw() -> void:
	# Ящик, що впав на піднятий край, підкидає легкого з вагою 2 (як гиря)
	var w := _board()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	heavy.x = 3 * T
	light.x = 10 * T + 4
	_settle(w)
	_check(w.seesaw_down[0] == 0, "лівий край унизу, легкий на ньому")
	var drop := 3.0 * T
	crate.x = 13 * T
	crate.y = w.seesaw_edge_top(0, 1) - drop - crate.h
	crate.prev_x = crate.x
	crate.prev_y = crate.y
	crate.air_top_y = crate.y
	var e := _events_until(w, 120, func(ev): return ev.type == "seesaw")
	_check(e.size() > 0 and e[0].crate == 0 and e[0].id == -1 and e[0].target == light.id,
			"ящик перекинув дошку й підкинув легкого")
	if e.size() > 0:
		var expect := minf(drop * Sim.SEESAW_GAIN * Sim.CRATE_WEIGHT / 1.0, Sim.SEESAW_MAX_RISE)
		_check(absf(float(e[0].rise) - expect) < 2.0, "сила за вагою ящика 2: %.1f ≈ %.1f" % [e[0].rise, expect])
	# Ящик на нижньому краю тримає його: важкий падає на піднятий — дошка не перекидається
	w = _board()
	_settle(w)
	heavy = w.players[0]
	light = w.players[1]
	crate = w.crates[0]
	light.x = 3 * T
	crate.x = 10 * T
	crate.prev_x = crate.x
	_settle(w)
	heavy.x = 13 * T + 2
	heavy.y = w.seesaw_edge_top(0, 1) - 3 * T - heavy.h
	heavy.prev_y = heavy.y
	heavy.air_top_y = heavy.y
	e = _events_until(w, 120, func(ev): return ev.type == "seesaw")
	_check(e.is_empty() and w.seesaw_down[0] == 0 and heavy.on_ground,
			"ящик на нижньому краю: дошка не перекидається, важкий стоїть на піднятому")
	# Ящик на піднятому краю опускається разом із ним, коли дошку перекидає важкий
	w = _board()
	_settle(w)
	heavy = w.players[0]
	light = w.players[1]
	crate = w.crates[0]
	light.x = 3 * T
	crate.x = 14 * T
	crate.y = w.seesaw_edge_top(0, 1) - crate.h - 1.0
	crate.prev_x = crate.x
	crate.prev_y = crate.y
	_settle(w)
	_check(absf(crate.bottom() - w.seesaw_edge_top(0, 1)) < 0.01, "ящик лежить на піднятому краю")
	heavy.x = 13 * T
	heavy.y = w.seesaw_edge_top(0, 1) - 3 * T - heavy.h
	heavy.prev_y = heavy.y
	heavy.air_top_y = heavy.y
	_events_until(w, 120, func(ev): return ev.type == "seesaw")
	_settle(w, 5)
	_check(w.seesaw_down[0] == 1 and absf(crate.bottom() - w.seesaw_low_top(0)) < 0.01,
			"дошку перекинув важкий — ящик опустився з краєм")


func _test_crate_pit_returns() -> void:
	var w := _pit()
	_settle(w)
	var heavy := w.players[0]
	var crate := w.crates[0]
	var home := crate.x
	heavy.x = crate.x - heavy.w - 2.0
	_settle(w, 5)
	var back := false
	for i in 600:
		w.step([{"move_x": 1.0}, IDLE])
		back = back or w.events.any(func(e): return e.type == "crate_return")
		if back:
			break
	_check(back and crate.x == home and absf(crate.bottom() - FLOOR) < 0.01,
			"ящик упав у прірву — повернувся на старт")


# --- Кімнати -------------------------------------------------------------

func _room(title: String) -> int:
	for i in Rooms.count():
		if Rooms.LIST[i].title == title:
			return i
	return -1


## «Кнопка»: важкий заштовхує ящик на плиту, обидва проходять шлюз.
func _test_room_plate_solvable() -> void:
	var idx := _room("room.plate.title")
	_check(idx >= 0 and idx == _room("room.two_plates.title") - 1, "кімната «Кнопка» — перед «Дві кнопки»")
	var w := Sim.new(Rooms.load_room(idx))
	_settle(w)
	var heavy := w.players[0]
	var crate := w.crates[0]
	var plate: Vector2i = w.level.plates[0].cell
	var target := (plate.x + 0.5) * T
	# Важкий заходить зліва від ящика й штовхає його вправо до плити
	_walk_to(w, heavy, crate.x - heavy.w / 2 - 1.0, 200)
	for i in 400:
		if crate.x + crate.w / 2 >= target - 1.0:
			break
		w.step([{"move_x": 1.0}, IDLE])
	_settle(w, 10)
	_check(w.plate_down[0] and w.door_open.all(func(o): return o), "ящик на плиті — обидві брами шлюзу відчинені")
	_walk_both_to(w, 27 * T + 8, 900)
	_check(w.exit_open() and w.completed, "кімната «Кнопка» пройдена з ящиком на плиті")


## Без ваги на плиті не пройти: герой на плиті тримає шлюз, але, щойно сходить, брами зачиняються;
## хто стоїть у прорізі, двері не тримає — зачиняючись, вони його виштовхують (ADR-0010).
func _test_room_plate_hold_door_fails() -> void:
	for hold in [0, 1]: # яку браму тримає важкий: першу (0) чи другу (1)
		var w := Sim.new(Rooms.load_room(_room("room.plate.title")))
		_settle(w)
		var heavy := w.players[0]
		var light := w.players[1]
		var plate: Vector2i = w.level.plates[0].cell
		var door_x: int = w.level.doors[hold].x
		_put(w, light, (plate.x + 0.5) * T)
		_put(w, heavy, 15 * T)
		_walk_to(w, heavy, (door_x + 0.5) * T, 600)
		# Легкий біжить до виходу; важкий стоїть у брамі
		_walk_to(w, light, 27 * T + 8, 600)
		# Тримає першу — легкий проштовхує його в шлюз, і обидва застрягають перед другою;
		# тримає другу — перша зачиняється перед легким
		_check(light.x + light.w < 23 * T + 0.5 and not (w.door_open[0] and w.door_open[1]),
				"важкий у брамі %d, легкий зійшов з плити — брами зачинились, легкий не пройшов шлюз (x=%.1f тайла)" % [
				hold, light.x / T])
		_check(not w.completed, "без ваги на плиті кімнату не пройти (тримає браму %d)" % hold)


## Шлюз запечатаний: стіни від брам до стелі, обидві брами з однієї літери, плита далеко від брам.
func _test_room_plate_sealed() -> void:
	var lvl := Rooms.load_room(_room("room.plate.title"))
	_check(lvl.doors.size() == 2 and lvl.doors.all(func(d): return d.letter == 0), "дві брами A")
	for d in lvl.doors:
		var sealed := true
		for y in range(1, int(d.y0)):
			sealed = sealed and lvl.solid_at(d.x, y)
		_check(sealed and int(d.y0) + int(d.h) == lvl.height - 2, "брама в колонці %d: стіна над нею до стелі" % d.x)
	var gap: int = lvl.doors[1].x - lvl.doors[0].x - 1
	_check(gap * T > float(Sim.BODIES[Sim.HEAVY].w), "між брамами %d тайлів — одним тілом обидві не втримати" % gap)
	var plate: Vector2i = lvl.plates[0].cell
	_check(lvl.doors[0].x - plate.x >= 2 and lvl.plates.size() == 1 and lvl.crate_cells.size() == 1,
			"плита за кілька тайлів від брами; один ящик")
	var star := lvl.stars[0]
	_check(star.x > lvl.doors[0].x and lvl.exit_cells.all(func(c): return c.x > lvl.doors[1].x),
			"зірка за першою брамою, вихід за другою")


## «Дві кнопки»: легкий тримає плиту в лазі, праву плиту b на помості — ящик (хто сходить з плити, того брама
## виштовхує назад, ADR-0010). Важкий заштовхує ящик на b, перестрибує його й проходить браму B; за нею плита c
## «на один раз» назавжди відчиняє ворота C — легкий виходить ними.
func _test_room_two_plates_solvable() -> void:
	var idx := _room("room.two_plates.title")
	_check(idx >= 0 and idx == _room("room.swap.title") - 1, "кімната «Дві кнопки» — останній урок, далі головоломки P4")
	var w := Sim.new(Rooms.load_room(idx))
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	# Порядок читання: b2 на помості (0), c за брамою (1), b1 у лазі (2)
	var b1: Vector2i = w.level.plates[2].cell
	var b2: Vector2i = w.level.plates[0].cell
	_check(w.level.plates[1].latch and not w.level.plates[0].latch and not w.level.plates[2].latch,
			"плита c — «на один раз», b — звичайні")
	_check(w.crates.size() == 1 and w.crates[0].y < 8 * T and w.crates[0].x < b2.x * T, "один ящик на помості, лівіше за b")
	# Легкий лізе в лаз на плиту
	_walk_to(w, light, (b1.x + 0.5) * T, 600)
	_check(w.plate_down[2], "легкий у лазі натиснув плиту b")
	# Важкий: на сходинку, на поміст, заштовхує ящик на плиту b2
	_climb_heavy_to_platform(w, 14 * T)
	_tp_push_crate_onto_b2(w)
	_check(w.plate_down[0] and w.door_open[0], "ящик на b2 і легкий на b1 — брама B відчинена")
	# Важкий перестрибує ящик і проходить браму, за нею плита c
	var evs := _tp_hop_crate_to(w, 20.5 * T)
	_check(w.plate_latched[1] and w.door_open[1], "важкий за брамою натиснув c — ворота C відчинені назавжди")
	_check(evs.any(func(e): return e.type == "plate_latch" and e.id == heavy.id), "подія plate_latch від важкого")
	_walk_to(w, heavy, 22.5 * T, 300)
	# Легкий виходить з лазу (брама B зачиняється), обидва йдуть до виходу
	_walk_to(w, light, 12 * T, 300)
	_check(not w.door_open[0] and w.door_open[1], "легкий зійшов з плити: B зачинилась, C відчинені")
	_walk_both_to(w, 27 * T + 8, 1500)
	_check(w.exit_open() and w.completed, "кімната «Дві кнопки» пройдена")


## Важкий штовхає ящик праворуч, доки той не ляже на плиту b2 (лівий край ящика — на лівому краї клітинки).
func _tp_push_crate_onto_b2(w: Sim) -> void:
	var b2: Vector2i = w.level.plates[0].cell
	for i in 400:
		if w.crates[0].x >= b2.x * T - 0.5:
			break
		w.step([{"move_x": 0.5}, IDLE])
	_settle(w, 10)


## Важкий іде до cx і перестрибує ящик, що стоїть перед ним.
func _tp_hop_crate_to(w: Sim, cx: float) -> Array:
	var heavy := w.players[0]
	var evs: Array = []
	for i in 200:
		var c := w.crates[0]
		var inp := _walk(heavy, cx)
		var gap := c.x - (heavy.x + heavy.w)
		inp.jump = (heavy.on_ground and gap > -0.5 and gap < 6.0) or (not heavy.on_ground and heavy.vy < 0.0)
		w.step([inp, IDLE])
		evs.append_array(w.events)
	_settle(w, 10)
	return evs


## Обхід 1: без ящика праву плиту тримає важкий, але брама B його не пропускає: щойно він сходить з плити, брама
## зачиняється (а того, хто встиг у проріз, виштовхує на ближчий бік). Плита c і ворота C лишаються недосяжними.
func _test_room_two_plates_body_cant_pass() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_plates.title")))
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var b1: Vector2i = w.level.plates[2].cell
	var b2: Vector2i = w.level.plates[0].cell
	w.crates[0].x = 2 * T # ящик геть з помосту: на підлогу біля старту
	w.crates[0].prev_x = w.crates[0].x
	_settle(w, 30)
	_walk_to(w, light, (b1.x + 0.5) * T, 600)
	_climb_heavy_to_platform(w, (b2.x + 0.5) * T)
	_check(w.plate_down[0] and w.plate_down[2] and w.door_open[0], "важкий на b2, легкий на b1 — брама B відчинена")
	for i in 300:
		w.step([_walk(heavy, 21 * T), IDLE])
	_settle(w, 10)
	_check(heavy.x + heavy.w <= 19 * T + 0.5 and not w.door_open[0] and not w.plate_latched[1],
			"важкий зійшов з плити — брама зачинилась перед ним, c не натиснута (x=%.1f тайла)" % (heavy.x / T))


## Важкий заходить на сходинку (колонка 12) і з неї на поміст, далі йде до x на помості.
func _climb_heavy_to_platform(w: Sim, x: float) -> void:
	var heavy := w.players[0]
	_walk_to(w, heavy, 10 * T + 8, 400)
	for i in 120:
		var on_step := heavy.on_ground and absf(heavy.bottom() - 10 * T) < 0.5
		var on_deck := heavy.on_ground and absf(heavy.bottom() - 8 * T) < 0.5
		if on_deck:
			break
		w.step([{"move_x": 1.0 if on_step or not heavy.on_ground else 0.6, "jump": heavy.on_ground or heavy.vy < 0.0}, IDLE])
	_walk_to(w, heavy, x, 300)


## Плита в лазі — лише для легкого: важкий у лаз не лізе. Тож брама B одним героєм не відчиняється;
## ворота C — лише з плити за брамою.
func _test_room_two_plates_needs_both() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_plates.title")))
	_settle(w)
	var heavy := w.players[0]
	var b1: Vector2i = w.level.plates[2].cell
	_put(w, w.players[1], 16 * T) # легкий осторонь, щоб важкий не заштовхав його в лаз
	_walk_to(w, heavy, (b1.x + 0.5) * T, 600)
	_check(heavy.x >= 7 * T - 0.01 and not w.plate_down[2], "важкий у лаз не пролазить і плиту b не натисне")
	# Легкий сам: натискає одну плиту, друга відпущена — брама зачинена
	w = Sim.new(Rooms.load_room(_room("room.two_plates.title")))
	_settle(w)
	_walk_to(w, w.players[1], (b1.x + 0.5) * T, 600)
	_check(w.plate_down[2] and not w.door_open[0], "одна плита b — брама B зачинена")


func _test_room_two_plates_sealed() -> void:
	var lvl := Rooms.load_room(_room("room.two_plates.title"))
	var col: int = lvl.doors[0].x
	var sealed := true
	for y in range(1, lvl.height - 2):
		sealed = sealed and lvl.solid_at(col, y)
	_check(sealed and lvl.doors.size() == 2 and lvl.doors.all(func(d): return d.x == col),
			"колонка %d від стелі до підлоги — стіна або двері (B і C)" % col)
	var spawns_left := lvl.spawns.all(func(c: Vector2) -> bool: return c.x < col * T)
	var goals_right := lvl.exit_cells.all(func(c: Vector2i) -> bool: return c.x > col)
	_check(spawns_left and goals_right and lvl.stars[0].x > col, "старт ліворуч, зірка й вихід праворуч")
	# Лаз заввишки рівно 1 тайл над плитою b1: легкий пролазить, важкий ні
	var b1: Vector2i = lvl.plates[2].cell
	_check(lvl.solid_at(b1.x, b1.y - 1) and not lvl.solid_at(b1.x, b1.y), "плита b у лазі заввишки 1 тайл")


# --- Детермінізм ---------------------------------------------------------

func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": false, "ability": t % 97 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.5, "move_y": -1.0 if (t / 40) % 2 == 0 else 0.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 31 < 2}]
	var levels: Array[Callable] = [_flat, _two_plates, _board, _pit,
			func(): return Sim.new(Rooms.load_room(_room("room.plate.title"))),
			func(): return Sim.new(Rooms.load_room(_room("room.two_plates.title")))]
	for k in levels.size():
		var a: Sim = levels[k].call()
		var b: Sim = levels[k].call()
		var objs := 0
		for t in 1500:
			a.step(script.call(t))
			b.step(script.call(t))
			objs += a.events.filter(func(e): return e.type.begins_with("plate") or e.type.begins_with("door") \
					or e.type.begins_with("crate")).size()
		_check(_snapshot(a) == _snapshot(b), "детермінізм з об'єктами світу, рівень %d (подій об'єктів %d)" % [k, objs])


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


## Переставляє ящик лівим краєм у x (на ту саму висоту, далі падає сам).
func _put_crate(w: Sim, c: Sim.Crate, x: float) -> void:
	c.x = x
	c.prev_x = x
	_settle(w, 5)


func _face(w: Sim, p: Sim.Player, dir: int) -> void:
	var inp := [IDLE, IDLE]
	inp[p.id] = {"move_x": dir * 0.05}
	w.step(inp)
	_settle(w, 5)


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
	return {"move_x": move, "jump": false, "bump": false, "action": false, "ability": false}


## Герой іде до cx; hop — перестрибує напарника на шляху.
func _walk_to(w: Sim, p: Sim.Player, cx: float, ticks: int, hop := false) -> void:
	_walk_collect(w, p, cx, ticks, hop)


func _walk_collect(w: Sim, p: Sim.Player, cx: float, ticks: int, hop := false) -> Array:
	var evs: Array = []
	for i in ticks:
		var inp := [IDLE, IDLE]
		var step_in := _walk(p, cx)
		if hop:
			var q := w.players[1 - p.id]
			var ahead := (q.x + q.w / 2 - (p.x + p.w / 2)) * signf(cx - (p.x + p.w / 2))
			step_in.jump = (p.on_ground and ahead > 0.0 and ahead < 20.0) or (not p.on_ground and p.vy < 0.0)
		inp[p.id] = step_in
		w.step(inp)
		evs.append_array(w.events)
		if absf(p.x + p.w / 2 - cx) < 0.5 and absf(p.vx) < 1.0 and p.on_ground:
			break
	_settle(w, 3)
	return evs


## Обидва йдуть до cx; уперлися (ящик, сходинка) — перестрибують.
func _walk_both_to(w: Sim, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp: Array = []
		for p in w.players:
			var target := cx - 6 if p.id == 0 else cx + 6
			var step_in := _walk(p, target)
			var stuck := p.on_ground and absf(p.moved_x) < 0.05 and absf(target - (p.x + p.w / 2)) > 4.0
			# Ящик попереду на тій самій підлозі — перестрибуємо, а не штовхаємо
			var dir := signf(target - (p.x + p.w / 2))
			for c in w.crates:
				var gap := c.x - (p.x + p.w) if dir > 0.0 else p.x - (c.x + c.w)
				if absf(c.bottom() - p.bottom()) < 1.0 and gap > -0.5 and gap < 10.0:
					stuck = stuck or p.on_ground
			step_in.jump = stuck or (not p.on_ground and p.vy < 0.0)
			inp.append(step_in)
		w.step(inp)
		if w.completed:
			return


## Крокує n разів з inputs (лише перший крок — з ними, далі без вводу), повертає події, що пройшли фільтр.
func _events_until(w: Sim, n: int, pred: Callable, inputs := [IDLE, IDLE]) -> Array:
	var out: Array = []
	for i in n:
		w.step(inputs if i == 0 else [IDLE, IDLE])
		for e in w.events:
			if pred.call(e):
				out.append(e)
	return out


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
