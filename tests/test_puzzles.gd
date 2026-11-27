extends SceneTree
## Кімнати-головоломки прототипу (P4, docs/design/puzzles-p4.md; складні P4b — puzzles-p4b.md): сценарій
## проходження «як гравці», пастки ведуть у глухий кут, обходи закриті, детермінізм.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const RB := preload("res://tests/room_bypass.gd")

var failures := 0


func _init() -> void:
	_test_order()
	_test_swap_structure()
	_test_swap_solvable()
	_test_swap_ground_bump_fails()
	_test_swap_heavy_on_plate_fails()
	_test_ticket_structure()
	_test_ticket_solvable()
	_test_ticket_trap()
	_test_ticket_late_c_harmless()
	_test_ticket_body_on_d_fails()
	_test_cw_structure()
	_test_cw_solvable()
	_test_cw_heavy_leaves_plate()
	_test_cw_needs_counterweight()
	_test_cw_heavy_not_in_crawl()
	_test_trust_structure()
	_test_trust_solvable()
	_test_trust_throw_window()
	_test_trust_bypasses()
	_test_tt_structure()
	_test_tt_solvable()
	_test_tt_doorway_landing()
	_test_tt_whip_from_outside_fails()
	_test_tt_b_first_trap()
	_test_tt_pull_heavy_loses_crate()
	_test_tt_gate_wedge_blocked()
	_test_tt_bypasses()
	_test_tt_relay_bypass()
	_test_tt_bell_doorway_bypass()
	_test_cb_structure()
	_test_cb_solvable()
	_test_cb_launch_numbers()
	_test_cb_throw_window()
	_test_cb_rocking_blocked()
	_test_cb_duo_rocking_long()
	_test_cb_light_ballast_too_low()
	_test_cb_false_paths()
	_test_cb_failed_launch_recover()
	_test_cb_heavy_no_way_in()
	_test_cb_whip_no_way_in()
	_test_cb_star_needs_throw()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Черга -----------------------------------------------------------------

## Головоломки йдуть після уроків («Дві кнопки» — останній урок) у порядку документа.
func _test_order() -> void:
	var lessons_end := _room("room.two_plates.title")
	var order := ["room.swap.title", "room.ticket.title", "room.counterweight.title", "room.trust.title",
			"room.two_trips.title", "room.cannonball.title"]
	var ok := true
	for i in order.size():
		ok = ok and _room(order[i]) == lessons_end + 1 + i
	_check(ok and lessons_end >= 0, "головоломки після «Двох кнопок» у порядку документа %s" % str(order))


# --- 1. Обмін постами ------------------------------------------------------

const SWAP_WALL := 16  # колонка стіни з афішею-вікном і дверима A
const SWAP_FLOOR := 14 # рядок під ногами (верх підлоги — 14 * T)


## Стіна з вікном від підлоги до стелі; підвіконня h 4, вікно h 4–6, двері A h 2; шлюз B з двох брам до стелі.
func _test_swap_structure() -> void:
	var lvl := Rooms.load_room(_room("room.swap.title"))
	var posters: Array[int] = []
	var doors_a: Array[int] = []
	var sealed := true
	for y in range(1, SWAP_FLOOR):
		sealed = sealed and lvl.solid_at(SWAP_WALL, y)
		if lvl.poster_at(SWAP_WALL, y):
			posters.append(SWAP_FLOOR - y) # висота верху клітинки над підлогою
		elif lvl.door_at(SWAP_WALL, y):
			doors_a.append(SWAP_FLOOR - y)
	_check(sealed, "колонка %d від стелі до підлоги — стіна, афіша чи двері" % SWAP_WALL)
	_check(posters == [6, 5] and doors_a == [2, 1], "афіша на висоті 4–6, двері A — 2 (афіша %s, двері %s)" % [
			posters, doors_a])
	_check(not lvl.poster_at(SWAP_WALL, SWAP_FLOOR - 4) and lvl.solid_at(SWAP_WALL, SWAP_FLOOR - 4),
			"під вікном суцільна стіна: підвіконня на висоті 4")
	var gates := lvl.doors.filter(func(d): return d.letter == 1)
	var gates_ok: bool = gates.size() == 2 and gates[1].x - gates[0].x - 1 >= 2
	for d in gates:
		for y in range(1, int(d.y0)):
			gates_ok = gates_ok and lvl.solid_at(d.x, y)
	_check(gates_ok, "шлюз B: дві брами, між ними ≥2 тайли, над кожною стіна до стелі")
	var plate_b: Vector2i = lvl.plates[1].cell
	_check(lvl.exit_cells.all(func(c): return c.x > gates[1].x) and gates[0].x - plate_b.x >= 4,
			"вихід за шлюзом B, плита b за ≥4 тайли від брами")
	_check(lvl.spawns.all(func(s: Vector2) -> bool: return s.x < SWAP_WALL * T) and lvl.crate_cells.size() == 1,
			"старт ліворуч від стіни; один ящик")


## Розв'язок: удар пузом з голови → легкий у камері на плиті a → важкий крізь A → ящик на b → вихід.
func _test_swap_solvable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.swap.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	_bump_from_head(w, 9 * T + 8)
	_check(light.x > SWAP_WALL * T + T and light.on_ground, "удар пузом з голови: легкий пролетів крізь вікно в камеру")
	_check(heavy.x < SWAP_WALL * T, "важкий лишився ліворуч від стіни")
	var plate_a: Vector2i = w.level.plates[0].cell
	_walk_to(w, light, (plate_a.x + 0.5) * T, 400)
	_check(w.plate_down[0] and w.door_open[0], "легкий на плиті a — двері A відчинені")
	# Важкий проходить двері й заходить зліва від ящика (легкого на плиті дорогою відштовхне — уже не страшно)
	var crate := w.crates[0]
	_walk_to(w, heavy, crate.x - heavy.w / 2 - 1.0, 600)
	_check(heavy.x > SWAP_WALL * T + T, "важкий пройшов двері A")
	var plate_b: Vector2i = w.level.plates[1].cell
	_push_crate(w, heavy, crate, (plate_b.x + 0.5) * T)
	_check(w.plate_down[1] and w.door_open[1] and w.door_open[2], "ящик на плиті b — шлюз B відчинений")
	_walk_both_to(w, 40 * T + 8, 1200)
	_check(w.star_taken[0] and w.completed, "кімната «Обмін постами» пройдена")


## Удар пузом з землі: ноги легкого біля стіни нижче підвіконня, у камеру він не потрапляє.
func _test_swap_ground_bump_fails() -> void:
	var best := -INF
	var through := false
	for col in range(4, 15):
		var w := Sim.new(Rooms.load_room(_room("room.swap.title")))
		var heavy := w.players[0]
		var light := w.players[1]
		_settle(w)
		_place(light, col * T + 8)
		_place(heavy, light.x - heavy.w / 2 - 1.0)
		heavy.facing = 1
		_settle(w, 5)
		w.step([{"bump": true}, IDLE])
		for i in 200:
			w.step([IDLE, {"jump": true, "move_x": 1.0}])
			if light.x + light.w > SWAP_WALL * T - 1.0 and light.x < (SWAP_WALL + 1) * T:
				best = maxf(best, (SWAP_FLOOR * T - light.bottom()) / T)
		through = through or light.x > SWAP_WALL * T
	_check(not through and best < 4.0, "удар з землі: у камеру не потрапляє (ноги біля стіни не вище %.2f < 4)" % best)


## Важкий сам на плиті b: легкий проходить шлюз, а важкому, щойно зійде з плити, брами зачиняються.
func _test_swap_heavy_on_plate_fails() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.swap.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	var plate_b: Vector2i = w.level.plates[1].cell
	# Обидва вже в камері (як після дверей A), ящик осторонь
	_place(heavy, (plate_b.x + 0.5) * T)
	_place(light, (plate_b.x + 2) * T)
	_settle(w)
	_check(w.plate_down[1] and w.door_open[1] and w.door_open[2], "важкий на b — шлюз відчинений")
	_walk_to(w, light, 40 * T + 8, 600)
	_check(light.x > 38 * T, "легкий пройшов шлюз")
	# Важкий іде слідом впритул — брами зачиняються перед ним
	_walk_to(w, heavy, 40 * T + 8, 600)
	_check(heavy.x + heavy.w < 37 * T + 0.5 and not w.completed, "важкий без ящика на b шлюз не пройшов (x=%.1f тайла)" % (
			heavy.x / T))


# --- 3. Неочевидний квиток -------------------------------------------------

const TICKET_DECK := 10 # рядок верху помосту h 2 (верх — 10 * T); підлога старту — 12 * T


## Шахта під ящиком завглибшки 5 (глибше за батіг), c «на один раз», d — звичайна, шлюз D до стелі,
## гиря замурована.
func _test_ticket_structure() -> void:
	var lvl := Rooms.load_room(_room("room.ticket.title"))
	var c_i := _plate_index(lvl, 2)
	var d_i := _plate_index(lvl, 3)
	_check(lvl.plates[c_i].latch and not lvl.plates[d_i].latch, "плита c — «на один раз», d — звичайна")
	var crate: Vector2i = lvl.crate_cells[0]
	var shaft := lvl.doors.filter(func(d): return d.letter == 2 and d.x == crate.x)
	_check(shaft.size() == 1 and int(shaft[0].y0) == crate.y + 1 and int(shaft[0].h) * T > Sim.WHIP_RANGE,
			"ящик стоїть на дверях-шахті завглибшки %d тайлів (> батіг 4)" % (0 if shaft.is_empty() else int(shaft[0].h)))
	var gates := lvl.doors.filter(func(d): return d.letter == 3)
	var gates_ok: bool = gates.size() == 2 and gates[1].x - gates[0].x - 1 >= 2
	for d in gates:
		for y in range(1, int(d.y0)):
			gates_ok = gates_ok and lvl.solid_at(d.x, y)
	_check(gates_ok, "шлюз D: дві брами, над кожною стіна до стелі")
	var bell := lvl.kettlebell_cell
	var sealed := true
	for v in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
		sealed = sealed and lvl.solid_at(bell.x + v.x, bell.y + v.y) \
				and not lvl.door_at(bell.x + v.x, bell.y + v.y) and not lvl.poster_at(bell.x + v.x, bell.y + v.y)
	_check(bell.x >= 0 and sealed, "гиря в закритій ніші: важкий не візьме, батіг не дістане")
	_check(lvl.exit_cells.all(func(e): return e.x > gates[1].x) and lvl.stars.all(func(s): return s.x > gates[1].x),
			"зірка й вихід за шлюзом D")


## Розв'язок: важкий вилазить на поміст, жене ящик з дверей до d, обидва крізь шлюз, легкий бере зірку.
func _test_ticket_solvable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.ticket.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	var c_i := _plate_index(w.level, 2)
	var d_i := _plate_index(w.level, 3)
	_ticket_to_deck(w)
	_check(heavy.on_ground and absf(heavy.bottom() - TICKET_DECK * T) < 0.5, "важкий виліз на поміст")
	var d: Vector2i = w.level.plates[d_i].cell
	_push_crate(w, heavy, w.crates[0], (d.x + 0.5) * T)
	_check(w.plate_down[d_i] and w.door_open[2] and w.door_open[3], "ящик на d — шлюз D відчинений")
	_check(not w.plate_down[c_i], "плиту c ніхто не чіпав")
	_ticket_finish(w)
	_check(w.star_taken[0] and w.completed, "кімната «Неочевидний квиток» пройдена")


## Пастка: хтось став на c першим — ящик падає в шахту, батогом його не дістати, d не натиснути.
func _test_ticket_trap() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.ticket.title")))
	var light := w.players[1]
	_settle(w)
	var c_i := _plate_index(w.level, 2)
	var d_i := _plate_index(w.level, 3)
	var c: Vector2i = w.level.plates[c_i].cell
	# Легкий застрибує на поміст із c
	for i in 120:
		var l_in := _walk(light, (c.x + 0.5) * T)
		l_in.jump = (light.on_ground and light.bottom() > (c.y + 1) * T - 0.5 \
				and absf(light.x + light.w / 2 - (c.x + 0.5) * T) < 30.0) or (not light.on_ground and light.vy < 0.0)
		w.step([IDLE, l_in])
		if w.plate_down[c_i]:
			break
	_settle(w, 60)
	var crate := w.crates[0]
	_check(w.plate_latched[c_i] and crate.on_ground and crate.y > (TICKET_DECK + 3) * T,
			"c першою: ящик упав у шахту (дно %.1f тайла під помостом)" % ((crate.bottom() - TICKET_DECK * T) / T))
	_walk_to(w, light, 12 * T, 200)
	# Батіг з помосту над шахтою: жоден приціл униз не дістає ящика
	var hit := false
	for side in [-1, 1]:
		var w2 := w
		_place(light, (15 + side * 1) * T + 8 - side * 3.0, TICKET_DECK * T)
		_settle(w2, 10)
		for deg in range(30, 151, 10):
			var a := deg_to_rad(float(deg))
			var aim := Vector2(cos(a), sin(a))
			for i in Sim.WHIP_TAP_STEPS:
				w2.step([IDLE, {"move_x": aim.x, "move_y": aim.y, "ability": true}])
			w2.step([IDLE, {"move_x": aim.x, "move_y": aim.y}])
			for e in w2.events:
				if e.type == "whip" and e.hit and e.crate == 0:
					hit = true
			_settle(w2, 32)
	_check(not hit and crate.y > (TICKET_DECK + 3) * T, "ящик у шахті батогом не дістати")
	# Без ящика d не тримає шлюз: розв'язок «як гравці» далі не проходить
	_settle(w)
	_check(not w.plate_down[d_i] and not w.door_open[2], "d не натиснута, шлюз D зачинений")
	_ticket_finish(w)
	_check(not w.completed, "після пастки кімнату не пройти (лише перезапуск)")
	# Перезапуск — нова кімната: c знову не зафіксована, ящик на місці
	var fresh := Sim.new(Rooms.load_room(_room("room.ticket.title")))
	_check(not fresh.plate_latched[c_i] and fresh.crates[0].y < TICKET_DECK * T, "перезапуск повертає ящик і плиту c")


## c, натиснута після того, як ящик зійшов з дверей, нічого не ламає.
func _test_ticket_late_c_harmless() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.ticket.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	var c_i := _plate_index(w.level, 2)
	var d_i := _plate_index(w.level, 3)
	_ticket_to_deck(w)
	_push_crate(w, heavy, w.crates[0], 20.5 * T)
	var c: Vector2i = w.level.plates[c_i].cell
	_place(light, (c.x + 0.5) * T, (c.y + 1) * T)
	_settle(w, 30)
	_check(w.plate_latched[c_i] and w.crates[0].on_ground and absf(w.crates[0].bottom() - TICKET_DECK * T) < 0.5,
			"c після того, як ящик зійшов з дверей: ящик на помості")
	var d: Vector2i = w.level.plates[d_i].cell
	_walk_to(w, light, 12 * T, 200)
	_push_crate(w, heavy, w.crates[0], (d.x + 0.5) * T)
	_ticket_finish(w)
	_check(w.completed, "кімната пройдена й після пізньої c")


## Герой на d тримає шлюз, але вдвох не пройти: напарник проходить, а сам він — ні.
func _test_ticket_body_on_d_fails() -> void:
	for who in [0, 1]:
		var w := Sim.new(Rooms.load_room(_room("room.ticket.title")))
		_settle(w)
		var d_i := _plate_index(w.level, 3)
		var d: Vector2i = w.level.plates[d_i].cell
		var holder := w.players[who]
		var runner := w.players[1 - who]
		_place(holder, (d.x + 0.5) * T, TICKET_DECK * T)
		_place(runner, (d.x + 3.5) * T, TICKET_DECK * T)
		_settle(w)
		_check(w.door_open[2] and w.door_open[3], "%s на d — шлюз відчинений" % _name(holder))
		_walk_to(w, runner, 41 * T + 8, 600)
		_walk_to(w, holder, 41 * T + 8, 600)
		var both := runner.x > 38 * T + 8 and holder.x > 38 * T + 8
		_check(not both and not w.completed, "%s на d: удвох шлюз не пройти" % _name(holder))


## Важкий з місця старту стрибає з підлоги на поміст (колонка 14), не зачепивши c позаду.
func _ticket_to_deck(w: Sim) -> void:
	var heavy := w.players[0]
	for i in 300:
		var on_deck := heavy.on_ground and absf(heavy.bottom() - TICKET_DECK * T) < 0.5
		if on_deck:
			break
		var jump := (heavy.on_ground and heavy.x >= 13 * T - 1.0) or (not heavy.on_ground and heavy.vy < 0.0)
		w.step([{"move_x": 1.0, "jump": jump}, IDLE])
	_settle(w, 10)


## Обидва на поміст і до виходу; легкий дорогою бере зірку на платформі h 3.
func _ticket_finish(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	# Легкий на поміст
	for i in 300:
		if light.on_ground and absf(light.bottom() - TICKET_DECK * T) < 0.5 and light.x > 14 * T:
			break
		var jump := (light.on_ground and light.x >= 13 * T - 1.0) or (not light.on_ground and light.vy < 0.0)
		w.step([IDLE, {"move_x": 1.0, "jump": jump}])
	var star: Vector2i = w.level.stars[0]
	_walk_both_to(w, 39 * T + 8, 900)
	# Легкий з-під краю платформи стрибає вгору й, піднявшись над нею, кермує до зірки
	_walk_to(w, light, (star.x - 1) * T + light.w / 2 + 1.0, 300)
	for i in 120:
		if w.star_taken[0]:
			break
		var above := light.bottom() < (star.y + 1) * T
		w.step([IDLE, {"move_x": 1.0 if above else 0.0, "jump": true}])
	_settle(w, 30)
	# З платформи — праворуч на поміст (вихід під платформою)
	_walk_to(w, light, (star.x + 2.5) * T, 300)
	# У вихід під платформою — пішки, без стрибків (інакше легкий знову застрибне на платформу)
	_walk_to(w, heavy, 41 * T + 8 - 6, 300)
	_walk_to(w, light, 41 * T + 8 + 6, 300)
	_settle(w, 10)


# --- 4. Противага ----------------------------------------------------------

const CW_FLOOR := 14   # верх підлоги — 14 * T
const CW_DECK := 7     # верх помосту h 7 — 7 * T
const CW_CHAMBER := 5  # підлога камери із зіркою h 9 — 5 * T
const CW_SHAFT := 39   # колонка шахти-дверей A над правим краєм дошки


## Камера із зіркою запечатана (при зачинених дверях до неї не дістатися), вхід — лише двері A
## над правим краєм дошки; лаз заввишки 1 від сходів до дошки; стеля над дошкою, крім шахти.
func _test_cw_structure() -> void:
	var lvl := Rooms.load_room(_room("room.counterweight.title"))
	var region := _flood(lvl, lvl.stars[0])
	var spawn := Vector2i(int(lvl.spawns[0].x / T), int(lvl.spawns[0].y / T))
	_check(not region.has(spawn) and region.size() < 20, "камера із зіркою запечатана (%d клітинок), старт поза нею" % region.size())
	_check(region.has(lvl.kettlebell_cell), "гиря в камері: важкому недосяжна")
	var a: Dictionary = lvl.doors[0]
	_check(lvl.doors.size() == 1 and int(a.x) == CW_SHAFT and int(a.h) == 3, "двері-шахта A над правим краєм дошки")
	var crawl := true
	for x in range(15, 35):
		crawl = crawl and lvl.solid_at(x, CW_FLOOR - 2) and not lvl.solid_at(x, CW_FLOOR - 1)
	_check(crawl, "лаз заввишки 1 тайл від сходів до дошки")
	var ceiling := true
	for x in range(36, 39):
		ceiling = ceiling and lvl.solid_at(x, CW_DECK)
	_check(ceiling, "над дошкою стеля h 6, прохід угору лише шахтою A")


## Розв'язок: важкий сходами на поміст, легкий лазом до дошки й перекидає її; важкий зіштовхує ящик
## з плити на піднятий край — легкий злітає шахтою до зірки й повертається; обидва у вихід на помості.
func _test_cw_solvable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.counterweight.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	_cw_heavy_to_deck(w)
	_check(heavy.on_ground and absf(heavy.bottom() - CW_DECK * T) < 0.5, "важкий сходами на помості")
	_cw_light_to_board(w)
	_check(w.seesaw_down[0] == 1 and light.x >= CW_SHAFT * T - 0.01, "легкий лазом до дошки, перекинув її й стоїть під шахтою")
	_cw_drop_crate(w)
	_check(w.plate_down[0] and w.star_taken[0], "ящик з плити на піднятий край: легкий злетів шахтою й узяв зірку")
	_check(heavy.on_ground and absf(heavy.bottom() - CW_DECK * T) < 0.5, "важкий лишився на помості")
	# Легкий назад шахтою (важкий ще на плиті), лазом і сходами до виходу
	_walk_to(w, light, CW_SHAFT * T + 8, 300)
	_settle(w, 90)
	_check(light.on_ground and light.bottom() > (CW_FLOOR - 2) * T, "легкий спустився шахтою до дошки")
	_cw_crawl(w, light, 14 * T)
	_check(w.crates[0].bottom() > CW_FLOOR * T + 0.5, "ящик зіштовхнуто в ямку біля лазу")
	_cw_climb_stairs(w, light)
	_check(light.on_ground and absf(light.bottom() - CW_DECK * T) < 0.5, "легкий сходами на помості")
	_walk_to(w, light, 22 * T + 8 + 6, 300)
	_walk_to(w, heavy, 22 * T + 8 - 6, 600)
	_settle(w, 10)
	_check(w.completed, "кімната «Противага» пройдена")


## Пастка: важкий зійшов з плити, поки легкий у камері, — двері зачинились, легкий замкнений.
func _test_cw_heavy_leaves_plate() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.counterweight.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	_cw_heavy_to_deck(w)
	_cw_light_to_board(w)
	_cw_drop_crate(w)
	_walk_to(w, heavy, 30 * T, 300)
	_check(not w.plate_down[0] and not w.door_open[0], "важкий зійшов з плити — двері A зачинені")
	_walk_to(w, light, CW_SHAFT * T + 8, 300)
	_settle(w, 90)
	_check(light.bottom() <= CW_CHAMBER * T + 0.5, "легкий замкнений у камері")


## Без противаги (лише легкий на краю, важкий тримає плиту) легкий до камери не дістає.
func _test_cw_needs_counterweight() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.counterweight.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	_cw_heavy_to_deck(w)
	_walk_to(w, heavy, 34 * T + 6, 300)
	_check(w.plate_down[0] and w.door_open[0], "важкий на плиті — шахта відчинена")
	_cw_light_to_board(w)
	var peak := light.bottom()
	for i in 120:
		w.step([IDLE, {"jump": true}])
		peak = minf(peak, light.bottom())
	_check(peak > CW_CHAMBER * T and not w.star_taken[0], "стрибок з краю дошки до камери не дістає (h %.1f < 9)" % (
			(CW_FLOOR * T - peak) / T))


## Важкий у лаз не пролазить.
func _test_cw_heavy_not_in_crawl() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.counterweight.title")))
	var heavy := w.players[0]
	_settle(w)
	_place(w.players[1], 8 * T, CW_FLOOR * T)
	for i in 300:
		w.step([{"move_x": 1.0}, IDLE])
	_check(heavy.x + heavy.w <= 15 * T + 0.5 and heavy.bottom() > (CW_FLOOR - 1) * T, "важкий у лаз заввишки 1 не пролазить")


## Легкий іде лазом до cx; застряг (ямка біля лазу, ящик) — підстрибує.
func _cw_crawl(w: Sim, light: Sim.Player, cx: float) -> void:
	var still := 0
	for i in 2400:
		var inp := _walk(light, cx)
		if absf(light.x + light.w / 2 - cx) < 0.5 and light.on_ground:
			break
		still = still + 1 if light.on_ground and absf(light.moved_x) < 0.05 else 0
		inp.jump = still > 20 or (not light.on_ground and light.vy < 0.0)
		w.step([IDLE, inp])
	_settle(w, 5)


## Герой сходами (по 2 тайли) на поміст h 7.
func _cw_climb_stairs(w: Sim, p: Sim.Player) -> void:
	for i in 600:
		var on_deck := p.on_ground and absf(p.bottom() - CW_DECK * T) < 0.5
		if on_deck and p.x > 22 * T:
			break
		var stuck := p.on_ground and absf(p.moved_x) < 0.05
		var inp := [IDLE, IDLE]
		inp[p.id] = {"move_x": 1.0, "jump": stuck or (not p.on_ground and p.vy < 0.0)}
		w.step(inp)
	_settle(w, 5)


## Важкий сходами на поміст і до ящика (зліва від нього).
func _cw_heavy_to_deck(w: Sim) -> void:
	var heavy := w.players[0]
	_cw_climb_stairs(w, heavy)
	_walk_to(w, heavy, w.crates[0].x - heavy.w / 2 - 1.0, 300)


## Легкий лазом до лівого (нижнього) краю дошки, стрибає на піднятий правий — дошка перекидається;
## стає під шахту.
func _cw_light_to_board(w: Sim) -> void:
	var light := w.players[1]
	_cw_crawl(w, light, 35 * T + 8)
	for i in 90:
		var dx := CW_SHAFT * T + 8 - (light.x + light.w / 2)
		w.step([IDLE, {"move_x": clampf(dx / 6.0, -1.0, 1.0) if i > 3 else 1.0, "jump": i < 12}])
	_settle(w)


## Важкий штовхає ящик до краю помосту й останній поштовх робить з плити; легкий на правому краї
## тримає стрибок у польоті й над підлогою камери кермує ліворуч, до зірки.
func _cw_drop_crate(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	for i in 400:
		var push := heavy.x + heavy.w < 35 * T + 1.0 and crate.bottom() < CW_DECK * T + 1.0
		var steer := light.bottom() < CW_CHAMBER * T - 2.0 and light.vy > -50.0
		w.step([{"move_x": 1.0 if push else 0.0}, {"move_x": -1.0 if steer else 0.0, "jump": not light.on_ground}])
		if w.star_taken[0]:
			break
	_settle(w)


## Клітинки повітря, досяжні з start кроками вгору-вниз-убік (двері й афіші — тверді).
func _flood(lvl: LevelData, start: Vector2i) -> Dictionary:
	var seen := {start: true}
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for v in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var n: Vector2i = c + v
			if not seen.has(n) and not lvl.solid_at(n.x, n.y) and n.y < lvl.height:
				seen[n] = true
				queue.append(n)
	return seen


# --- 6. Довіра -------------------------------------------------------------

const TR_FLOOR := 15 # верх підлоги старту — 15 * T
const TR_MID := 11   # верх середнього уступу h 4 — 11 * T
const TR_TOP := 5    # верх платформи із зіркою h 10 (6 над уступом) — 5 * T
const TR_FACE := 14  # перша колонка середнього уступу (грань стіни)


## Середній уступ h 4, платформа із зіркою на 6 вище, зона кидка лише на уступі, вихід на уступі;
## гиря в руках важкого; без прірв.
func _test_trust_structure() -> void:
	var lvl := Rooms.load_room(_room("room.trust.title"))
	var face_ok := true
	for y in range(TR_MID, TR_FLOOR):
		face_ok = face_ok and lvl.solid_at(TR_FACE, y) and not lvl.solid_at(TR_FACE - 1, y)
	_check(face_ok and not lvl.solid_at(TR_FACE, TR_MID - 1), "середній уступ h 4 над підлогою старту")
	var star: Vector2i = lvl.stars[0]
	_check(lvl.stars.size() == 1 and lvl.solid_at(star.x, star.y + 1) and star.y + 1 == TR_TOP,
			"зірка на платформі h 10 — на 6 вище за уступ")
	var zone_ok := not lvl.zone_areas.is_empty()
	for a in lvl.zone_areas:
		var r: Rect2i = a.rect
		zone_ok = zone_ok and r.position.y + r.size.y == TR_MID and r.position.x > TR_FACE
	_check(zone_ok, "зона кидка лише на середньому уступі: кидок можливий, лише коли важкий уже там")
	_check(lvl.exit_cells.all(func(e): return e.y < TR_MID and e.x > TR_FACE and not lvl.solid_at(e.x, e.y)) \
			and lvl.solid_at(lvl.exit_cells[0].x, TR_MID), "вихід на середньому уступі")
	_check(lvl.kettlebell_cell.x < 0, "гиря в руках важкого (W немає)")
	var floor_ok := true
	for x in range(1, lvl.width - 1):
		floor_ok = floor_ok and lvl.solid_at(x, lvl.height - 1)
	_check(floor_ok, "без прірв")


## Розв'язок: важкий кладе гирю під уступом, легкий з гирі на уступ; важкий бере гирю й стає під краєм,
## легкий батогом витягує його (з гирею в руках); у зоні кидка важкий закидає легкого на платформу
## по зірку; легкий зістрибує, обидва у вихід.
func _test_trust_solvable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.trust.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	_trust_up(w)
	_check(light.on_ground and absf(light.bottom() - TR_MID * T) < 0.5, "легкий з гирі на середньому уступі")
	_check(w.bell.holder == heavy.id and heavy.on_ground and heavy.x + heavy.w > TR_FACE * T - 2.0,
			"важкий з гирею в руках стоїть під краєм уступу")
	_trust_whip(w)
	_check(heavy.on_ground and absf(heavy.bottom() - TR_MID * T) < 0.5 and w.bell.holder == heavy.id,
			"легкий витягнув важкого батогом разом із гирею")
	_trust_throw(w, 0.35)
	_check(w.star_taken[0], "кидок із зони закинув легкого на платформу по зірку")
	_walk_to(w, light, 26 * T + 8 + 4, 400)
	_walk_to(w, heavy, 26 * T + 8 - 4, 600)
	_settle(w, 10)
	_check(w.completed, "кімната «Довіра» пройдена")


## Вікно прицілу кидка: зірку бере не одна точна позиція стіка.
func _test_trust_throw_window() -> void:
	var ok: Array[float] = []
	for aim_x: float in [0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.55]:
		var w := Sim.new(Rooms.load_room(_room("room.trust.title")))
		_settle(w)
		_trust_up(w)
		_trust_whip(w)
		_trust_throw(w, aim_x)
		if w.star_taken[0]:
			ok.append(aim_x)
	_check(ok.size() >= 3, "кидок на платформу: вдалі нахили стіка %s" % str(ok))


## Обходи: без кидка легкий зірки не дістає (перебір усіх дій з підлоги й з уступу, з гирею, ривком);
## без батога важкий на уступ не стає (стрибки, з гирі, з голови легкого).
func _test_trust_bypasses() -> void:
	var idx := _room("room.trust.title")
	var found: String = RB.light_star(idx, 0, RB.LIGHT_KINDS)
	_check(found == "", "без кидка зірку не дістати %s" % ("" if found == "" else "(обхід: %s)" % found))
	found = RB.heavy_ledge(idx, TR_MID * T, TR_FACE * T, RB.HEAVY_KINDS)
	_check(found == "", "без батога важкий на уступ не стає %s" % ("" if found == "" else "(обхід: %s)" % found))
	# Без важкого на уступі кидати нема кому: у зоні кидка на підлозі легкого не схопити
	var w := Sim.new(Rooms.load_room(idx))
	_settle(w)
	var grabbable := false
	for x in range(2, TR_FACE):
		_place(w.players[0], x * T + 8, TR_FLOOR * T)
		_place(w.players[1], x * T + 8 + 12, TR_FLOOR * T)
		_settle(w, 3)
		grabbable = grabbable or w.can_throw(w.players[0])
	_check(not grabbable, "з підлоги кидати не можна (зони кидка там немає)")


## Важкий кладе гирю під уступом (за тайл від стіни), легкий з гирі стрибає на уступ; важкий бере
## гирю назад і стає під самим краєм.
func _trust_up(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var bell_x := (TR_FACE - 1) * T + 1.0 # лівий край гирі: за 1 тайл від стіни
	# Легкий перестрибує через важкого ліворуч, щоб той не штовхав його поперед себе
	for i in 60:
		w.step([IDLE, {"move_x": -1.0 if light.x > T + 2 else 0.0, "jump": i < 14}])
	_settle(w, 10)
	_walk_to(w, heavy, bell_x - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2 - 0.5, 400)
	_face(w, heavy, 1)
	w.step([{"ability": true}, IDLE])
	_settle(w)
	_walk_to(w, heavy, 8 * T, 400)
	# Легкий перестрибує через важкого до гирі, застрибує на неї, а з неї — на уступ праворуч
	var target := w.bell.x - 12.0
	for i in 400:
		var lc := light.x + light.w / 2
		var hc := heavy.x + heavy.w / 2
		var l_in := _walk(light, target)
		l_in.jump = (light.on_ground and hc > lc and hc - lc < 18.0) or (not light.on_ground and light.vy < 0.0)
		w.step([IDLE, l_in])
		if absf(lc - target) < 1.0 and light.on_ground and lc > hc:
			break
	_settle(w, 5)
	for i in 60:
		var on_bell := light.on_ground and absf(light.bottom() - w.bell.y) < 0.5
		if on_bell and i > 2:
			break
		var dx := w.bell.x + w.bell.w / 2 - (light.x + light.w / 2)
		w.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if light.bottom() < w.bell.y + 1.0 else 0.0,
				"jump": not light.on_ground or i == 0}])
	_settle(w, 5)
	for i in 120:
		var high := light.bottom() < TR_MID * T - 1.0
		w.step([IDLE, {"move_x": 1.0 if high else 0.0, "jump": true}])
		if i > 5 and light.on_ground:
			break
	_settle(w, 10)
	# Важкий підходить до гирі, бере її й стає під краєм
	_walk_to(w, heavy, w.bell.x - Sim.KETTLEBELL_REACH, 400)
	_face(w, heavy, 1)
	w.step([{"ability": true}, IDLE])
	_settle(w)
	_walk_to(w, heavy, TR_FACE * T - heavy.w / 2 - 0.5, 300)


## Легкий з краю уступу б'є батогом униз — тягне важкого.
func _trust_whip(w: Sim) -> void:
	var light := w.players[1]
	_walk_to(w, light, TR_FACE * T + light.w / 2 + 0.5, 300)
	_settle(w, 30)
	_aimed(w, -0.2, 1.0)
	_settle(w, 60)


## Пара в зоні кидка (легкий праворуч від важкого), важкий хапає й цілиться стіком (aim_x, -1),
## відпускає; легкий тримає стрибок і над платформою кермує до зірки, потім зіходить на уступ праворуч.
func _trust_throw(w: Sim, aim_x: float) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var zone_cx := 18 * T + 8
	_walk_to(w, heavy, zone_cx, 400)
	# Легкий праворуч від важкого (якщо треба — перестрибує через нього)
	var target := zone_cx + heavy.w / 2 + light.w / 2 + 2.0
	for i in 400:
		var lc := light.x + light.w / 2
		var hc := heavy.x + heavy.w / 2
		var l_in := _walk(light, target)
		if light.on_ground and light.standing_on == -1 and lc < hc + 1.0 and absf(hc - lc) < 16.0:
			l_in.jump = true
		if not light.on_ground and light.vy < 0.0:
			l_in.jump = true
		w.step([_walk(heavy, zone_cx), l_in])
		if absf(lc - target) < 1.5 and light.on_ground and light.standing_on == -1:
			break
	_settle(w, 5)
	_face(w, heavy, 1)
	var star: Vector2i = w.level.stars[0]
	var star_x := (star.x + 0.5) * T
	if not w.can_throw(heavy):
		return
	w.step([{"action": true}, IDLE])
	for i in 6:
		w.step([{"action": true, "move_x": aim_x, "move_y": -1.0}, IDLE])
	w.step([IDLE, IDLE])
	for i in 200:
		var above := light.bottom() < TR_TOP * T
		var dx := star_x - (light.x + light.w / 2)
		var go := above or light.vy >= 0.0
		w.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if go else 0.0, "jump": true}])
		if light.on_ground and i > 5:
			break
	_settle(w, 10)


# --- 7. Два рейси (P4b, docs/design/puzzles-p4b.md) ------------------------

const TT_FLOOR := 16  # верх підлоги — 16 * T
const TT_GATES := [18, 20, 22, 24] # чотири брами шлюзу D
const TT_PIT := 35    # яма завширшки 2 (колонки 35–36) просто перед дверима C
const TT_DOOR := 37   # двері C
const TT_LEDGE := 11  # верх уступу виходу h 5 — 11 * T
const TT_FACE := 44   # перша колонка уступу виходу


## Люк під ящиком глибший за батіг, b «на один раз»; шлюз із чотирьох брам до стелі (тримачів — лише
## три: легкий, ящик, гиря); яма 2 × 2 просто перед дверима C; вихід на уступі h 5; без прірв.
func _test_tt_structure() -> void:
	var lvl := Rooms.load_room(_room("room.two_trips.title"))
	var b_i := _plate_index(lvl, 1)
	_check(lvl.plates[b_i].latch and lvl.plates.filter(func(pl): return pl.latch).size() == 1,
			"плита b — «на один раз», решта звичайні")
	# Плейтест 3: приманку a з порожньою нішею A в стелі тунелю прибрано — за нею нічого не було
	var ceiling_ok := true
	for x in range(TT_GATES[-1] + 1, TT_DOOR + 1):
		ceiling_ok = ceiling_ok and lvl.solid_at(x, TT_FLOOR - 5) and lvl.solid_at(x, TT_FLOOR - 6)
	_check(lvl.plates.all(func(pl): return pl.letter != 0) and lvl.doors.all(func(d): return d.letter != 0) \
			and ceiling_ok, "приманки a, дверей A і ніші в стелі тунелю немає: стеля суцільна")
	var crate: Vector2i = lvl.crate_cells[0]
	var hatch := lvl.doors.filter(func(d): return d.letter == 1 and d.x == crate.x)
	_check(lvl.crate_cells.size() == 1 and hatch.size() == 1 and int(hatch[0].y0) == crate.y + 1 \
			and int(hatch[0].h) * T > Sim.WHIP_RANGE, "один ящик, і він стоїть на люку B глибшому за батіг")
	var gates := lvl.doors.filter(func(d): return d.letter == 3)
	var gates_ok: bool = gates.map(func(d): return int(d.x)) == TT_GATES
	for d in gates:
		gates_ok = gates_ok and int(d.h) == 2
		for y in range(1, int(d.y0)):
			gates_ok = gates_ok and lvl.solid_at(d.x, y)
	_check(gates_ok, "шлюз D: чотири брами заввишки 2 у колонках %s, над кожною стіна до стелі" % str(TT_GATES))
	var d_cell: Vector2i = lvl.plates[_plate_index(lvl, 3)].cell
	_check(TT_GATES[0] - d_cell.x >= 5, "плита d за ≥5 тайлів від першої брами (батіг 4 не дістає)")
	var door_c := lvl.doors.filter(func(d): return d.letter == 2)
	var c_ok: bool = door_c.size() == 1 and int(door_c[0].x) == TT_DOOR and int(door_c[0].h) == 2
	for y in range(1, int(door_c[0].y0)):
		c_ok = c_ok and lvl.solid_at(TT_DOOR, y)
	_check(c_ok, "двері C заввишки 2, над ними стіна до стелі")
	var pit_ok := true
	for x in [TT_PIT, TT_PIT + 1]:
		pit_ok = pit_ok and not lvl.solid_at(x, TT_FLOOR) and not lvl.solid_at(x, TT_FLOOR + 1) \
				and lvl.solid_at(x, TT_FLOOR + 2)
	pit_ok = pit_ok and lvl.solid_at(TT_PIT - 1, TT_FLOOR) and lvl.solid_at(TT_DOOR, TT_FLOOR)
	_check(pit_ok, "яма 2 × 2 з дном просто перед дверима C")
	var exit_ok := lvl.exit_cells.all(func(e): return e.x >= TT_FACE and e.y < TT_LEDGE)
	for y in range(TT_LEDGE, TT_FLOOR):
		exit_ok = exit_ok and lvl.solid_at(TT_FACE, y) and not lvl.solid_at(TT_FACE - 1, y)
	_check(exit_ok, "вихід на уступі h 5 за дверима C")
	var floor_ok := lvl.kettlebell_cell.x < 0
	for x in lvl.width:
		floor_ok = floor_ok and lvl.solid_at(x, lvl.height - 1)
	_check(floor_ok, "гиря в руках важкого; низ карти суцільний (без прірв-телепортів)")


## Розв'язок «як гравці»: ящик з люка → зірка (b, ніша) → гиря на d → ящик крізь шлюз на c → обоє
## за двері C → легкий у прорізі батогом перекидає ящик за двері → ящик під уступ, піраміда, батіг.
func _test_tt_solvable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	_settle(w)
	_tt_to_c(w)
	var c_i := _plate_index(w.level, 2)
	_check(w.star_taken[0], "легкий узяв зірку в ніші (після того, як ящик зійшов з люка)")
	_check(crate.bottom() <= TT_FLOOR * T + 0.5, "ящик не впав у люк")
	_check(w.plate_down[_plate_index(w.level, 3)] and w.bell.holder == -1, "гиря на d тримає шлюз")
	_check(w.plate_down[c_i] and w.door_open[_door_index(w.level, 2)], "ящик на c — двері C відчинені")
	# Легкий іде першим (двері тримає ящик на c), важкий чекає перед ямою
	_run_to(w, light, (TT_DOOR + 2.5) * T, 900)
	_check(light.x > (TT_DOOR + 1) * T and heavy.x < TT_PIT * T, "легкий за дверима C, важкий чекає перед ямою")
	_tt_doorway_whip(w, TT_DOOR * T)
	_check(crate.x > light.x and crate.x + crate.w > TT_DOOR * T and w.door_open[_door_index(w.level, 2)],
			"ящик з батога перелетів яму й ліг за легким, у прорізі, — двері тримає ящик")
	# Легкий перелазить через ящик; важкий через яму стає в проріз за ящиком і виштовхує його
	_run_to(w, light, (TT_DOOR + 6.5) * T, 600)
	_tt_heavy_into_doorway(w)
	_check(heavy.x + heavy.w > TT_DOOR * T and heavy.x < crate.x, "важкий через яму став у проріз за ящиком")
	_push_crate(w, heavy, crate, TT_FACE * T - crate.w / 2)
	_check(heavy.x > (TT_DOOR + 1) * T and crate.x > (TT_DOOR + 1) * T and not w.door_open[_door_index(w.level, 2)],
			"ящик і обоє за дверима, двері C зачинились")
	_tt_exit(w)
	_check(light.on_ground and absf(light.bottom() - TT_LEDGE * T) < 0.5, "легкий з голови важкого на ящику — на уступі")
	_check(heavy.on_ground and absf(heavy.bottom() - TT_LEDGE * T) < 0.5, "легкий витягнув важкого з ящика на уступ h 5")
	_walk_to(w, light, 47 * T + 4, 300)
	_walk_to(w, heavy, 46 * T + 4, 300)
	_settle(w, 10)
	_check(w.completed, "кімната «Два рейси» пройдена")


## Куди лягає ящик з батога легкого в прорізі C (ризик 5): у лівій частині прорізу (над ямою) — за легким,
## у прорізі; у правій — з боку ями, але на порозі прорізу. Двері тримає в обох випадках: ящик не губиться.
func _test_tt_doorway_landing() -> void:
	var right := 0
	var held := 0
	var report: Array[String] = []
	for k in range(0, 9):
		var lx := (TT_DOOR - 0.5) * T + 1.0 + k * 1.75 # лівий край легкого від звису над ямою до краю прорізу
		var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
		_settle(w)
		_tt_stage_at_c(w)
		var light := w.players[1]
		_place(light, lx + light.w / 2, TT_FLOOR * T)
		_place(w.players[0], 41.5 * T, TT_FLOOR * T)
		_settle(w, 10)
		_aimed(w, -1.0, 0.0)
		_settle(w, 40)
		var c := w.crates[0]
		var landed_right := c.x > light.x
		right += 1 if landed_right else 0
		var in_door := c.x < (TT_DOOR + 1) * T and c.x + c.w > TT_DOOR * T
		held += 1 if in_door and w.door_open[_door_index(w.level, 2)] else 0
		report.append("%.1f→%s" % [lx - TT_DOOR * T, "R" if landed_right else "L"])
	_check(held == 9, "ящик з батога з будь-якого місця прорізу тримає двері (%s)" % ", ".join(report))
	_check(right >= 5, "з лівої частини прорізу (над ямою) ящик лягає за легким: %d з 9" % right)
	# Дзеркальний варіант: гиря на c (ящик лишився на d) — з прорізу вона так само лягає за легким
	var w2 := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
	_settle(w2)
	var c: Vector2i = w2.level.plates[_plate_index(w2.level, 2)].cell
	var d: Vector2i = w2.level.plates[_plate_index(w2.level, 3)].cell
	w2.bell.holder = -1
	_place(w2.bell, (c.x + 0.5) * T, TT_FLOOR * T)
	_place(w2.crates[0], (d.x + 0.5) * T, TT_FLOOR * T)
	_place(w2.players[1], TT_DOOR * T, TT_FLOOR * T)
	_place(w2.players[0], 41.5 * T, TT_FLOOR * T)
	_settle(w2, 10)
	_aimed(w2, -1.0, 0.0)
	_settle(w2, 40)
	_check(w2.bell.x > w2.players[1].x and w2.bell.on_ground and w2.door_open[_door_index(w2.level, 2)],
			"дзеркальний варіант: гиря з c теж лягає за легким у прорізі")


## Легкий за прорізом (не в ньому) ящика на c не перекине: або батіг не дістає, або двері зачиняються,
## щойно ящик зійшов з c, і ловлять його в польоті.
func _test_tt_whip_from_outside_fails() -> void:
	var across: Array[String] = []
	for k in 6:
		var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
		_settle(w)
		_tt_stage_at_c(w)
		var light := w.players[1]
		var lx := (TT_DOOR + 1) * T + 0.1 + k * 2.0
		_place(light, lx + light.w / 2, TT_FLOOR * T)
		_place(w.players[0], 43.5 * T, TT_FLOOR * T)
		_settle(w, 10)
		for aim in [Vector2(-1.0, 0.0), Vector2(-1.0, -0.3), Vector2(-1.0, 0.3)]:
			_aimed(w, aim.x, aim.y)
			_settle(w, 40)
		var c := w.crates[0]
		if c.x + c.w > TT_DOOR * T + 0.5:
			across.append("%.1f" % (lx / T))
	_check(across.is_empty(), "батіг з-за прорізу ящика за двері не перекидає %s" % (
			"" if across.is_empty() else "(перекинув з x=%s)" % ", ".join(across)))


## Пастка: b першою — ящик падає в люк, батогом не дістати; другого предмета для c немає.
func _test_tt_b_first_trap() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
	var light := w.players[1]
	_settle(w)
	var b: Vector2i = w.level.plates[_plate_index(w.level, 1)].cell
	_run_to(w, light, (b.x + 0.5) * T, 300)
	_settle(w, 60)
	var crate := w.crates[0]
	_check(w.plate_latched[_plate_index(w.level, 1)] and crate.on_ground and crate.y > (TT_FLOOR + 3) * T,
			"b першою: ящик упав у люк (%.1f тайла під підлогою)" % ((crate.bottom() - TT_FLOOR * T) / T))
	var hit := false
	for side in [-1, 1]:
		_place(light, (10.5 + side) * T - side * 3.0, TT_FLOOR * T)
		_settle(w, 10)
		for deg in range(30, 151, 10):
			var a := deg_to_rad(float(deg))
			_aimed(w, cos(a), sin(a))
			hit = hit or w.events.any(func(e): return e.type == "whip" and e.hit and e.crate == 0)
			_settle(w, 32)
	_check(not hit and crate.y > (TT_FLOOR + 3) * T, "ящик у люку батогом не дістати")


## Хибний шлях: важкий тримає c тілом, легкий з прорізу перетягує його батогом — обоє за дверима,
## а ящик лишився по той бік, і двері вже нічим не відчинити.
func _test_tt_pull_heavy_loses_crate() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	var c: Vector2i = w.level.plates[_plate_index(w.level, 2)].cell
	w.bell.holder = -1
	_place(w.bell, 27.5 * T, TT_FLOOR * T)
	_place(w.crates[0], 29.5 * T, TT_FLOOR * T)
	_place(heavy, (c.x + 0.5) * T, TT_FLOOR * T)
	_place(light, (TT_DOOR + 2.5) * T, TT_FLOOR * T)
	_settle(w, 10)
	_check(w.door_open[_door_index(w.level, 2)], "важкий на c — двері C відчинені")
	_walk_to(w, light, (TT_DOOR - 0.25) * T, 300)
	_aimed(w, -1.0, 0.0)
	_settle(w, 60)
	_check(heavy.x > TT_DOOR * T, "легкий з прорізу перетягнув важкого через яму")
	_run_to(w, light, (TT_DOOR + 4.5) * T, 400)
	_run_to(w, heavy, (TT_DOOR + 2.5) * T, 400)
	_settle(w, 10)
	var crate := w.crates[0]
	_check(not w.door_open[_door_index(w.level, 2)] and crate.x + crate.w < TT_DOOR * T,
			"двері зачинились, ящик лишився перед ними — глухий кут")


## Обходи шлюзу D заклинюванням (правило 2): тримачів лише три (легкий, ящик, гиря), брам чотири.
## Гиря на d, два тримачі (легкий і ящик) у будь-яких двох брамах — важкий з гирею не проходить:
## щойно гиря покидає d, вільна брама зачиняється.
func _test_tt_gate_wedge_blocked() -> void:
	var lvl := Rooms.load_room(_room("room.two_trips.title"))
	var d: Vector2i = lvl.plates[_plate_index(lvl, 3)].cell
	var through: Array[String] = []
	for i in TT_GATES.size():
		for j in TT_GATES.size():
			if i == j:
				continue
			var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
			var heavy := w.players[0]
			var light := w.players[1]
			w.bell.holder = -1
			_place(w.bell, (d.x + 0.5) * T, TT_FLOOR * T)
			_place(light, (TT_GATES[i] + 0.5) * T, TT_FLOOR * T)
			_place(w.crates[0], (TT_GATES[j] + 0.5) * T, TT_FLOOR * T)
			_place(heavy, (d.x + 0.5) * T - 14.0, TT_FLOOR * T)
			heavy.facing = 1
			_settle(w, 10)
			w.step([{"ability": true}, IDLE])
			_settle(w, 5)
			for k in 900:
				var stuck := heavy.on_ground and absf(heavy.moved_x) < 0.05 and k > 5
				w.step([{"move_x": 1.0, "jump": stuck or (not heavy.on_ground and heavy.vy < 0.0)}, IDLE])
			if heavy.x > (TT_GATES[-1] + 1) * T:
				through.append("легкий у %d, ящик у %d" % [TT_GATES[i], TT_GATES[j]])
	_check(through.is_empty(), "заклинити шлюз D легким і ящиком не вийде %s" % (
			"" if through.is_empty() else "(пройшов: %s)" % ", ".join(through)))


## Уступ виходу h 5 без предметів не взяти: важкий — перебір room_bypass без гирі (гиря лишилась на d),
## легкий — власний перебір (сам, піраміда, піраміда в стрибку, удари пузом); room_bypass уступів легкого не має.
func _test_tt_bypasses() -> void:
	var idx := _room("room.two_trips.title")
	var found: String = RB.heavy_ledge(idx, TT_LEDGE * T, TT_FACE * T,
			[RB.HEAVY_JUMP, RB.HEAVY_ON_LIGHT, RB.HEAVY_ON_LIGHT_JUMP])
	_check(found == "", "без ящика важкий на уступ h 5 не стає %s" % ("" if found == "" else "(обхід: %s)" % found))
	var best := _light_ledge_best(idx, TT_LEDGE * T, TT_FACE * T, TT_FLOOR * T)
	_check(best < 5.0, "без ящика легкий на уступ h 5 не стає (найвище %.2f)" % best)


## Знахідка абстрактної моделі P5 (tests/test_puzzle_solver.gd): «естафета» в прорізі C. Ящик лишається на d
## (шлюз відчинено назавжди), гиря їде в руках важкого. Легкий на c, важкий з ями стає в проріз і відходить
## на той бік, лишаючись у прорізі краєм тіла (двері не зачиняються — правило 2). Легкий сходить з c,
## перестрибує яму в проріз за важким, обоє йдуть праворуч; гиря — сходинка до уступу h 5 (pyramid_bell,
## whip.ledge_bell). Батіг з прорізу не потрібен. Обхід відкритий: геометрію не міняли, рішення за
## користувачем; коли кімнату виправлять, перевірку перевернути.
func _test_tt_relay_bypass() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	var c_door := _door_index(w.level, 2)
	_settle(w)
	var d: Vector2i = w.level.plates[_plate_index(w.level, 3)].cell
	var c: Vector2i = w.level.plates[_plate_index(w.level, 2)].cell
	# Ящик з люка на d; зірка
	_run_to(w, heavy, crate.x - heavy.w / 2 - 1.0, 300)
	_push_crate(w, heavy, crate, (d.x + 0.5) * T)
	var b: Vector2i = w.level.plates[_plate_index(w.level, 1)].cell
	_walk_to(w, light, (b.x + 0.5) * T, 300)
	_walk_to(w, light, 1.5 * T, 300)
	_run_to(w, light, 9.0 * T, 600)
	_check(w.star_taken[0] and w.plate_down[_plate_index(w.level, 3)] and w.bell.holder == heavy.id,
			"естафета: ящик на d тримає шлюз, зірку взято, гиря в руках важкого")
	# Важкий з гирею — у яму, легкий — на c; важкий з ями в проріз і на той бік, краєм тіла в прорізі
	_run_to(w, heavy, (TT_PIT + 0.5) * T, 900)
	_run_to(w, light, (c.x + 0.5) * T, 900)
	for i in 600:
		if heavy.on_ground and heavy.x + heavy.w > TT_DOOR * T + 1.0 and absf(heavy.bottom() - TT_FLOOR * T) < 0.5:
			break
		var h_in := _walk(heavy, (TT_DOOR + 0.5) * T)
		h_in.jump = (heavy.on_ground and absf(heavy.moved_x) < 0.05) or heavy.vy < 0.0
		w.step([h_in, IDLE])
	_walk_to(w, heavy, (TT_DOOR + 1) * T + heavy.w / 2 - 2.0, 200)
	_run_to(w, light, (TT_PIT - 1) * T, 300)
	_check(w.door_open[c_door] and heavy.x < (TT_DOOR + 1) * T and light.x + light.w < TT_PIT * T,
			"естафета: легкий зійшов з c, двері C тримає край тіла важкого в прорізі")
	_run_to(w, light, (TT_DOOR + 0.3) * T, 600)
	for i in 300:
		w.step([_walk(heavy, 41.5 * T), _walk(light, 40.0 * T)])
	_settle(w, 10)
	_check(not w.door_open[c_door] and light.x > (TT_DOOR + 1) * T and heavy.x > (TT_DOOR + 1) * T \
			and w.bell.holder == heavy.id, "естафета: обоє з гирею за дверима C, двері зачинились, ящик на d")
	# Гиря під уступ, піраміда на гирі, батіг на важкого
	_walk_to(w, heavy, (TT_FACE - 1.5) * T, 300)
	_face(w, heavy, 1)
	w.step([{"ability": true}, IDLE])
	_settle(w)
	_walk_to(w, heavy, w.bell.x - 14.0, 300)
	for i in 120:
		if heavy.on_ground and heavy.bottom() < TT_FLOOR * T - 4.0:
			break
		w.step([{"move_x": 1.0, "jump": heavy.on_ground or heavy.vy < 0.0}, IDLE])
	_walk_to(w, heavy, w.bell.x + w.bell.w / 2, 100)
	_light_onto_head(w)
	for i in 120:
		var high := light.bottom() < TT_LEDGE * T - 1.0
		w.step([IDLE, {"move_x": 1.0 if high else 0.0, "jump": true}])
		if i > 5 and light.on_ground:
			break
	_settle(w, 10)
	_walk_to(w, light, TT_FACE * T + light.w / 2 + 0.5, 300)
	_settle(w, 30)
	_aimed(w, -0.2, 1.0)
	_settle(w, 60)
	_walk_to(w, light, 47 * T + 4, 300)
	_walk_to(w, heavy, 46 * T + 4, 300)
	_settle(w, 10)
	_check(w.completed and crate.x < TT_GATES[0] * T,
			"ЗНАХІДКА P5: «Два рейси» пройдено естафетою в прорізі C, без батога з прорізу (обхід відкритий)")


## Знахідка моделі P5, другий варіант того самого класу: гиря в прорізі C (правило 9: брама з гирею
## пропускає обох). Ящик на d, легкий на c; важкий з гирею проходить двері й кладе гирю в проріз з того
## боку; легкий сходить з c і переходить над гирею; важкий забирає гирю — двері зачиняються, обоє за ними.
func _test_tt_bell_doorway_bypass() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	var c_door := _door_index(w.level, 2)
	_settle(w)
	var c: Vector2i = w.level.plates[_plate_index(w.level, 2)].cell
	var d: Vector2i = w.level.plates[_plate_index(w.level, 3)].cell
	_place(w.crates[0], (d.x + 0.5) * T, TT_FLOOR * T)
	_place(light, (c.x + 0.5) * T, TT_FLOOR * T)
	_place(heavy, (TT_PIT + 0.5) * T, (TT_FLOOR + 2) * T)
	_settle(w, 20)
	for i in 600:
		if heavy.on_ground and heavy.x > (TT_DOOR + 1.5) * T:
			break
		var h_in := _walk(heavy, (TT_DOOR + 2.5) * T)
		h_in.jump = (heavy.on_ground and absf(heavy.moved_x) < 0.05) or heavy.vy < 0.0
		w.step([h_in, IDLE])
	_walk_to(w, heavy, (TT_DOOR + 1) * T + heavy.w / 2 + 1.0, 200)
	_face(w, heavy, -1)
	w.step([{"ability": true}, IDLE])
	_settle(w)
	var bell := w.bell
	_check(bell.holder == -1 and bell.x < (TT_DOOR + 1) * T and bell.x + bell.w > TT_DOOR * T,
			"гиря в прорізі C (важкий поклав її з того боку)")
	_run_to(w, light, (TT_PIT - 1) * T, 300)
	_run_to(w, light, (TT_DOOR + 4.5) * T, 900)
	_check(light.x > (TT_DOOR + 1) * T and w.door_open[c_door], "легкий зійшов з c і пройшов над гирею в прорізі")
	_face(w, heavy, -1)
	w.step([{"ability": true}, IDLE])
	_settle(w)
	_check(bell.holder == heavy.id and not w.door_open[c_door] and heavy.x > (TT_DOOR + 1) * T,
			"ЗНАХІДКА P5: важкий забрав гирю з прорізу — двері зачинились, обоє з гирею за ними (обхід відкритий)")


# Ящик з люка, зірка, гиря на d, ящик крізь шлюз на c.
func _tt_to_c(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	# Важкий перестрибує легкого й зсуває ящик з люка праворуч, за плиту d
	_run_to(w, heavy, crate.x - heavy.w / 2 - 1.0, 300)
	_push_crate(w, heavy, crate, 16.5 * T)
	# Легкий тисне b, бере зірку в ніші й повертається (люк тепер відчинений — перестрибує)
	var b: Vector2i = w.level.plates[_plate_index(w.level, 1)].cell
	_walk_to(w, light, (b.x + 0.5) * T, 300)
	_walk_to(w, light, 1.5 * T, 300)
	_run_to(w, light, 9.0 * T, 600)
	# Важкий кладе гирю на d
	_run_to(w, heavy, 202.0, 400)
	_walk_to(w, heavy, 202.0, 100)
	_face(w, heavy, 1)
	w.step([{"ability": true}, IDLE])
	_settle(w)
	# Ящик крізь шлюз і тунель на c
	_run_to(w, heavy, crate.x - heavy.w / 2 - 1.0, 400)
	var c: Vector2i = w.level.plates[_plate_index(w.level, 2)].cell
	_push_crate(w, heavy, crate, (c.x + 0.5) * T)


## Легкий стає в проріз (центр у cx) і б'є батогом ліворуч — по ящику на c.
func _tt_doorway_whip(w: Sim, cx: float) -> void:
	var light := w.players[1]
	_run_to(w, light, cx + 2 * T, 400)
	_walk_to(w, light, cx, 400)
	_aimed(w, -1.0, 0.0)
	_settle(w, 40)


## Важкий з боку c перестрибує яму (або вилазить з неї) і стає в проріз за ящиком.
func _tt_heavy_into_doorway(w: Sim) -> void:
	var heavy := w.players[0]
	var crate := w.crates[0]
	for i in 600:
		if heavy.on_ground and heavy.x + heavy.w > TT_DOOR * T + 1.0 and absf(heavy.bottom() - TT_FLOOR * T) < 0.5:
			break
		var h_in := _walk(heavy, crate.x - heavy.w / 2 - 1.0)
		var at_edge := heavy.x + heavy.w > TT_PIT * T - 3.0 and heavy.x < TT_PIT * T
		h_in.jump = (heavy.on_ground and (absf(heavy.moved_x) < 0.05 or at_edge)) or heavy.vy < 0.0
		w.step([h_in, IDLE])
	_settle(w, 5)


## Ящик під уступом: важкий стає на нього, легкий йому на голову й на уступ, батогом — важкого.
func _tt_exit(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	_run_to(w, light, (TT_DOOR + 2.5) * T, 400)
	_tt_hop_on_crate(w)
	_light_onto_head(w)
	for i in 120:
		var high := light.bottom() < TT_LEDGE * T - 1.0
		w.step([IDLE, {"move_x": 1.0 if high else 0.0, "jump": true}])
		if i > 5 and light.on_ground:
			break
	_settle(w, 10)
	_walk_to(w, light, TT_FACE * T + light.w / 2 + 0.5, 300)
	_settle(w, 30)
	_aimed(w, -0.2, 1.0)
	_settle(w, 60)


## Важкий заскакує на ящик і стає по центру.
func _tt_hop_on_crate(w: Sim) -> void:
	var heavy := w.players[0]
	var crate := w.crates[0]
	_walk_to(w, heavy, crate.x - 14.0, 300)
	for i in 120:
		if heavy.on_crate == 0 and heavy.on_ground:
			break
		w.step([{"move_x": 1.0, "jump": heavy.on_ground or heavy.vy < 0.0}, IDLE])
	_walk_to(w, heavy, crate.x + crate.w / 2, 100)


## Як після кроку 4: ящик на c, гиря на d, обидва героя біля тунелю (для окремих перевірок).
func _tt_stage_at_c(w: Sim) -> void:
	var c: Vector2i = w.level.plates[_plate_index(w.level, 2)].cell
	var d: Vector2i = w.level.plates[_plate_index(w.level, 3)].cell
	w.bell.holder = -1
	_place(w.bell, (d.x + 0.5) * T, TT_FLOOR * T)
	_place(w.crates[0], (c.x + 0.5) * T, TT_FLOOR * T)
	_settle(w, 5)


## Найвища точка ніг легкого (у тайлах над floor_y) над поверхнею уступу правіше x_min: легкий сам,
## піраміда, піраміда в стрибку, удар пузом з землі й з голови — без предметів (гиря далеко).
func _light_ledge_best(room: int, top_y: float, x_min: float, floor_y: float) -> float:
	var best := -INF
	for kind in ["jump", "pyramid", "pyramid_jump", "bump_ground", "bump_head"]:
		for k in range(1, 17):
			var cx := x_min - k * T / 2.0
			for t in (range(0, 31, 2) if kind == "pyramid_jump" else [0]):
				var w := Sim.new(Rooms.load_room(room))
				var heavy := w.players[0]
				var light := w.players[1]
				w.bell.holder = -1
				_place(w.bell, 3.5 * T, floor_y) # гиря далеко, біля старту
				match kind:
					"jump":
						_place(light, cx, floor_y)
						_place(heavy, cx - 5 * T, floor_y)
					"bump_ground":
						_place(light, cx, floor_y)
						_place(heavy, cx - heavy.w / 2 - light.w / 2 - 0.5, floor_y)
					_:
						_place(heavy, cx, floor_y)
						_settle(w, 2)
						_place(light, cx, heavy.y - 0.5)
				_settle(w, 6)
				heavy.facing = 1
				for i in 200:
					var hin := IDLE.duplicate()
					var lin := {"move_x": 1.0 if light.vy >= 0.0 or light.bottom() < top_y else 0.0, "jump": true}
					if kind == "pyramid_jump":
						hin = {"jump": true}
						lin.jump = i >= t
					elif kind.begins_with("bump"):
						hin = {"bump": i == 0}
					w.step([hin, lin])
					if light.x + light.w > x_min - 4.0:
						best = maxf(best, (floor_y - light.bottom()) / T)
					if light.on_ground and absf(light.bottom() - top_y) < 0.5 and light.x >= x_min - 0.5:
						return (floor_y - top_y) / T
					if i > 40 and light.on_ground:
						break
	return best


# --- 8. Гарматне ядро (P4b, docs/design/puzzles-p4b.md) ---------------------

const CB_FLOOR := 20  # верх підлоги — 20 * T
const CB_T := 13      # верх підлоги камери T h 7 — 13 * T
const CB_TOWER := 12  # верх вежі h 8 — 12 * T
const CB_SHELF := 16  # верх полиці h 4 — 16 * T
const CB_ROOF := 9    # верх даху над комином h 11 — 9 * T
const CB_HATCH := 14  # колонка люка A на вежі (над зовнішньою клітинкою правого краю дошки)
const CB_CHIMNEY := 10 # перша колонка комина (над лівим краєм дошки)


## Комин над лівим краєм дошки, двері A внизу, дах на h 10; вікно з комина в камеру T h 7 заввишки 2;
## вежа h 8 (люк A над правим краєм, плита a, край), полиця h 4, далека плита a; лаз заввишки 1 над
## дахом у камеру і завіса від стелі до h 11 між дахом і зіркою; зірка на 7 вище за T; без прірв.
func _test_cb_structure() -> void:
	var lvl := Rooms.load_room(_room("room.cannonball.title"))
	var board: Dictionary = lvl.seesaws[0]
	_check(lvl.seesaws.size() == 1 and int(board.x0) == CB_CHIMNEY and int(board.len) == 5 \
			and int(board.row) == CB_FLOOR - 1, "дошка в колонках 10–14 на підлозі")
	_check(lvl.kettlebell_cell == Vector2i(CB_CHIMNEY, CB_FLOOR - 2), "гиря лежить над лівим краєм дошки")
	var doors_a := lvl.doors.filter(func(d): return d.letter == 0)
	var cols := doors_a.map(func(d): return [int(d.x), int(d.y0), int(d.h)])
	_check(cols == [[CB_CHIMNEY, 15, 2], [CB_CHIMNEY + 1, 15, 2], [CB_HATCH, CB_TOWER, 1]],
			"двері A: дно комина (2 × 2) і люк на вежі над правим краєм дошки (%s)" % str(cols))
	var chimney := true
	for y in range(CB_ROOF + 1, 15):
		for x in [CB_CHIMNEY, CB_CHIMNEY + 1]:
			chimney = chimney and not lvl.solid_at(x, y)
		chimney = chimney and lvl.solid_at(CB_CHIMNEY + 2, y)
	chimney = chimney and lvl.solid_at(CB_CHIMNEY, CB_ROOF) and lvl.solid_at(CB_CHIMNEY + 1, CB_ROOF)
	_check(chimney, "комин заввишки 5 над дверима, дах на h 10")
	_check(not lvl.solid_at(9, CB_T - 1) and not lvl.solid_at(9, CB_T - 2) and lvl.solid_at(9, CB_T - 3) \
			and lvl.solid_at(9, CB_T), "вікно з комина в камеру заввишки рівно 2 (важкий проходить)")
	var tower := lvl.solid_at(15, CB_TOWER) and lvl.solid_at(16, CB_TOWER) and not lvl.solid_at(17, CB_TOWER) \
			and lvl.solid_at(17, CB_SHELF) and lvl.solid_at(18, CB_SHELF) and not lvl.solid_at(19, CB_SHELF) \
			and lvl.solid_at(CB_HATCH - 1, CB_TOWER - 1) and not lvl.solid_at(CB_HATCH, CB_TOWER + 1)
	_check(tower, "вежа h 8 і полиця h 4 під нею")
	var plates_a := lvl.plates.filter(func(pl): return pl.letter == 0)
	_check(plates_a.size() == 2 and plates_a[0].cell == Vector2i(CB_HATCH + 1, CB_TOWER - 1) and plates_a[1].cell.x >= 30,
			"дві плити a: на вежі й далеко на підлозі")
	# Плейтест 3: приманку b з порожньою нішею B прибрано — вона лише плутала
	_check(lvl.plates.all(func(pl): return pl.letter == 0) and lvl.doors.all(func(d): return d.letter == 0),
			"лише плити й двері a: приманки b і порожньої ніші B немає")
	var crawl := true
	for x in range(8, 12):
		crawl = crawl and lvl.solid_at(x, CB_ROOF - 2) and not lvl.solid_at(x, CB_ROOF - 1)
	for y in range(1, CB_ROOF):
		crawl = crawl and lvl.solid_at(7, y)
	_check(crawl and not lvl.solid_at(7, CB_ROOF), "над дахом лаз заввишки 1, завіса від стелі до h 11")
	var star: Vector2i = lvl.stars[0]
	_check(lvl.stars.size() == 1 and star.x < 7 and lvl.solid_at(star.x, star.y + 1) and CB_T - (star.y + 1) == 7,
			"зірка за завісою на 7 вище за камеру")
	var zone_ok := not lvl.zone_areas.is_empty()
	for a in lvl.zone_areas:
		var r: Rect2i = a.rect
		zone_ok = zone_ok and r.position.y + r.size.y == CB_T and r.position.x + r.size.x <= 7
	_check(zone_ok and lvl.exit_cells.all(func(e): return e.x < 7 and e.y < CB_T), "зона кидка й вихід у камері")
	var floor_ok := true
	for x in lvl.width:
		floor_ok = floor_ok and lvl.solid_at(x, lvl.height - 1)
	_check(floor_ok, "низ карти суцільний (без прірв-телепортів)")


## Розв'язок «як гравці»: ящик під полицю → легкий на полицю, батогом ящик → з ящика на вежу, батогом
## ящик на вежу → важкий бере гирю з дошки й несе на далеку a → важкий на лівий край → легкий зсуває ящик
## на люк, ящик падає на піднятий край, важкий злітає комином у камеру → легкий дахом і лазом у камеру →
## кидок по зірку → вихід.
func _test_cb_solvable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	_settle(w)
	_cb_crate_up(w)
	_check(light.on_ground and absf(light.bottom() - CB_TOWER * T) < 0.5, "легкий з ящика на полиці — на вежі")
	_check(crate.on_ground and absf(crate.bottom() - CB_TOWER * T) < 0.5 and crate.x > CB_HATCH * T,
			"ящик батогом на вежі, поруч із люком")
	_cb_bell_to_far_a(w)
	_check(w.bell.holder == -1 and w.door_open[0] and w.door_open[2], "гиря на далекій a, ящик на вежовій a — комин і люк відчинені")
	_cb_heavy_to_board(w)
	_check(w.seesaw_down[0] == 0 and absf(heavy.bottom() - CB_FLOOR * T) < 0.5 and heavy.x < 12 * T,
			"важкий на лівому (нижньому) краї дошки")
	var r := _cb_launch(w, 0, true)
	_check(r.flip and _cb_in_chamber(heavy), "ящик з люка підкинув важкого комином у камеру (пік h %.2f)" % r.peak)
	_cb_light_to_chamber(w)
	_check(_cb_in_chamber(light), "легкий дахом і лазом у камері")
	_cb_throw(w, 0.1)
	_check(w.star_taken[0], "кидок із зони закинув легкого за завісу по зірку")
	_walk_to(w, heavy, 2 * T - 6, 400)
	_walk_to(w, light, 4.5 * T, 400)
	_settle(w, 30)
	_walk_to(w, light, 2 * T + 6, 400)
	_settle(w, 10)
	_check(w.completed, "кімната «Гарматне ядро» пройдена")


## Підйом важкого від ящика з вежі (ризик 3): без ритму й у ритм; без ритму влітає, лише якщо кермує
## до вікна від самого старту.
func _test_cb_launch_numbers() -> void:
	var peaks := {}
	for mode in [[-1, true], [0, true], [-1, false], [0, false]]:
		var w := _cb_staged_launch()
		var r := _cb_launch(w, mode[0], mode[1])
		peaks[str(mode)] = [snappedf(r.peak, 0.01), _cb_in_chamber(w.players[0])]
	var none: Array = peaks[str([-1, true])]
	var timed: Array = peaks[str([0, true])]
	_check(none[1] and timed[1], "у камеру влітає й без ритму, й у ритм, якщо кермувати від старту (піки h %.2f / %.2f)" % [
			none[0], timed[0]])
	_check(none[0] < 8.0 and timed[0] >= none[0] + 0.25, "ритм додає висоти: без ритму h %.2f, у ритм h %.2f (дах — 8.9)" % [
			none[0], timed[0]])
	var late: Array = peaks[str([-1, false])]
	_check(not late[1], "без ритму й з пізнім кермуванням (лише на спуску) у вікно не влучає")


## Вікно прицілу кидка: зірку за завісою бере не одна точна позиція стіка.
func _test_cb_throw_window() -> void:
	var ok: Array[float] = []
	for aim_x: float in [0.0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.6]:
		var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
		_place(w.players[0], 7.5 * T, CB_T * T)
		_place(w.players[1], 8.5 * T, CB_T * T)
		_settle(w, 10)
		_cb_throw(w, aim_x)
		if w.star_taken[0]:
			ok.append(aim_x)
	_check(ok.size() >= 3, "кидок за завісу: вдалі нахили стіка %s" % str(ok))


## Розгойдування вдвох при зачиненому комині (обхід 1): важкого зупиняють двері комина, легкого — люк.
func _test_cb_rocking_blocked() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	w.bell.holder = -1
	_place(w.bell, 25.5 * T, CB_FLOOR * T) # гиря осторонь, не на плиті
	_place(heavy, 11 * T, CB_FLOOR * T)
	_place(light, 14.5 * T, CB_FLOOR * T - 3 * T)
	var top := [0.0, 0.0]
	for i in 2400:
		var inputs := [{"jump": not heavy.on_ground or heavy.vy < 0.0}, {"jump": not light.on_ground or light.vy < 0.0}]
		w.step(inputs)
		top[0] = maxf(top[0], (CB_FLOOR * T - heavy.bottom()) / T)
		top[1] = maxf(top[1], (CB_FLOOR * T - light.bottom()) / T)
	_check(top[0] < 2.0 and top[1] < 7.0 and not _cb_in_chamber(heavy) and light.bottom() > CB_TOWER * T,
			"розгойдування при зачиненому комині: важкий до h %.2f (двері), легкий до h %.2f (люк)" % [top[0], top[1]])


## Допустимий довший шлях (обхід 1): комин відчинений (ящик на вежовій a, гиря на далекій), розгойдування
## вдвох у ритм. Легкого стримує дах над люком, але храповик ритму важкого росте й так: рахуємо, на якому
## підкиданні важкий уперше злітає на висоту камери. Має бути довго — це робота на руки, а не обхід думки.
func _test_cb_duo_rocking_long() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	w.bell.holder = -1
	_place(w.bell, (_cb_far_a(w.level).x + 0.5) * T, CB_FLOOR * T)
	_place(w.crates[0], 16.0 * T, CB_TOWER * T)
	_place(heavy, 11 * T, CB_FLOOR * T)
	_place(light, 14.5 * T, CB_FLOOR * T - 3 * T)
	var holding := [false, false]
	var peak := [0.0, 0.0]
	var heavy_peaks: Array[float] = []
	var light_top := 0.0
	for i in 20000:
		w.step([{"jump": holding[0]}, {"jump": holding[1]}])
		for p in w.players:
			peak[p.id] = maxf(peak[p.id], (CB_FLOOR * T - p.bottom()) / T)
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
	_check(n >= 6, "розгойдування вдвох з відчиненим комином: важкий бере висоту камери лише на %d-му підкиданні %s (легкий не вище h %.2f)" % [
			n, str(heavy_peaks), light_top])


## Легкий сам як баласт (комин відчинено: ящик на вежовій a, гиря на далекій): стрибнувши з вежі в люк на
## піднятий край, підкидає важкого нижче за камеру — дах над люком не дає стрибнути з висоти.
func _test_cb_light_ballast_too_low() -> void:
	var best := 0.0
	var inside := false
	for t in range(0, 40, 4):
		var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
		var heavy := w.players[0]
		var light := w.players[1]
		w.bell.holder = -1
		_place(w.bell, 35.5 * T, CB_FLOOR * T)
		_place(w.crates[0], 16.0 * T, CB_TOWER * T)
		_place(heavy, 11 * T, CB_FLOOR * T)
		_place(light, 15.5 * T, CB_TOWER * T)
		_settle(w, 10)
		var flip := -1
		for i in 300:
			var lin := {"move_x": -1.0 if light.x > CB_HATCH * T + 1.0 else 0.0, "jump": i < 20}
			var hin := {"jump": flip >= 0 and i >= flip + t % 12, "move_x": -1.0 if flip >= 0 else 0.0}
			w.step([hin, lin])
			if flip == -1 and w.events.any(func(e): return e.type == "seesaw" and e.target == 0):
				flip = i
			if flip >= 0:
				best = maxf(best, (CB_FLOOR * T - heavy.bottom()) / T)
		inside = inside or _cb_in_chamber(heavy)
	_check(not inside and best < 7.0, "легкий з вежі в люк — важкий злітає лише до h %.2f < 7" % best)


## Хибні шляхи: гиря лишилась на лівому краї (далека a порожня) — комин і люк зачинені, ящик стоїть на
## люку; ящик скинуто, поки важкий не на дошці, — дошку перекинуто, ящик на нижньому краї блокує її.
func _test_cb_false_paths() -> void:
	var w := _cb_staged_launch()
	w.bell.holder = -1
	_place(w.bell, 10.5 * T, CB_FLOOR * T)
	_settle(w, 10)
	for i in 300:
		w.step([{"jump": i % 40 < 20}, {"move_x": -1.0}])
	_settle(w, 30)
	_check(not w.door_open[0] and w.crates[0].bottom() <= CB_TOWER * T + 0.5 and not _cb_in_chamber(w.players[0]),
			"гиря на лівому краї: далека a порожня, комин зачинений, ящик лишився на люку")
	var w2 := _cb_staged_launch()
	_place(w2.players[0], 25.5 * T, CB_FLOOR * T)
	_settle(w2, 5)
	for i in 600:
		w2.step([IDLE, {"move_x": -1.0 if w2.crates[0].bottom() < CB_TOWER * T + 1.0 else 0.0}])
	_settle(w2, 60)
	var crate := w2.crates[0]
	_check(w2.seesaw_down[0] == 1 and crate.on_ground and absf(crate.bottom() - CB_FLOOR * T) < 0.5,
			"ящик скинуто без важкого: дошку перекинуто, ящик лежить на нижньому (правому) краї")
	# Важкий застрибує на піднятий лівий край — дошка не перекидається
	_place(w2.players[0], 11 * T, CB_FLOOR * T - 3 * T)
	_settle(w2, 60)
	_check(w2.seesaw_down[0] == 1 and absf(w2.players[0].bottom() - (CB_FLOOR - 1) * T) < 0.5,
			"ящик на нижньому краї блокує дошку: важкий просто стоїть на піднятому")


## Плейтест 3: після невдалого пострілу ящик лежить на нижньому правому краї, а важкий — на піднятому лівому;
## ящик блокує дошку. Ящик падає з люка на зовнішню клітинку краю (колонка 14), тож між опорою й ящиком є
## місце: важкий сходить з опори й зіштовхує ящик з дошки на підлогу — дошка знову вільна, без перезапуску.
## Якщо ящик таки опинився впритул до опори (важкий загнав його туди справа), з боку опори до нього не
## підійти — тоді легкий знімає його батогом з підлоги праворуч.
func _test_cb_failed_launch_recover() -> void:
	var w := _cb_staged_launch()
	var heavy := w.players[0]
	var crate := w.crates[0]
	var r := _cb_launch(w, -1, false)
	_settle(w, 60)
	_check(r.flip and not _cb_in_chamber(heavy) and w.seesaw_down[0] == 1 and crate.on_ground \
			and absf(crate.bottom() - CB_FLOOR * T) < 0.5 and crate.x >= CB_HATCH * T - 0.5,
			"невдалий постріл: ящик на зовнішній клітинці нижнього краю (x %.2f), важкий не в камері" % (crate.x / T))
	_place(heavy, 11 * T, (CB_FLOOR - 1) * T)
	_settle(w, 20)
	for i in 400:
		w.step([{"move_x": 1.0}, IDLE])
	_settle(w, 30)
	var board_end := float(CB_CHIMNEY + 5) * T
	_check(crate.on_ground and crate.x >= board_end and absf(crate.bottom() - CB_FLOOR * T) < 0.5,
			"важкий з піднятого краю зіштовхнув ящик з дошки на підлогу (ящик на x %.2f)" % (crate.x / T))
	# Ящик впритул до опори: важкий з підлоги його не зсуне, легкий знімає батогом
	var w2 := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
	w2.bell.holder = -1
	_place(w2.bell, (_cb_far_a(w2.level).x + 0.5) * T, CB_FLOOR * T)
	w2.seesaw_down[0] = 1
	_place(w2.crates[0], (CB_HATCH - 0.5) * T, CB_FLOOR * T)
	_place(w2.players[0], 25.5 * T, CB_FLOOR * T)
	_place(w2.players[1], 16.5 * T, CB_FLOOR * T)
	_settle(w2, 20)
	_face(w2, w2.players[1], -1)
	_aimed(w2, -1.0, 0.0)
	_settle(w2, 60)
	var c2 := w2.crates[0]
	_check(c2.on_ground and c2.x - float(CB_HATCH - 1) * T >= w2.players[0].w,
			"ящик упритул до опори: легкий батогом відтягує його від опори, важкому є де стати (x %.2f)" % (c2.x / T))


## Важкий у камері T без дошки — нізвідки (обходи 2–3): перебір стрибків з підлоги біля комина, з дошки,
## полиці, вежі й даху (сам, з гирі, з голови легкого, з голови легкого в стрибку) — у камеру не потрапляє.
func _test_cb_heavy_no_way_in() -> void:
	var starts := []
	for x in [10.5, 11.5, 13.5, 14.5]:
		starts.append(Vector2(x * T, CB_FLOOR * T if x < 12 else CB_FLOOR * T - T))
	for x in [17.5, 18.5]:
		starts.append(Vector2(x * T, CB_SHELF * T))
	for x in [14.5, 15.5, 16.5]:
		starts.append(Vector2(x * T, CB_TOWER * T))
	for x in [12.5, 13.5, 14.5]:
		starts.append(Vector2(x * T, CB_ROOF * T))
	var found := ""
	for s: Vector2 in starts:
		for kind in ["jump", "bell", "on_light", "on_light_jump"]:
			for t in (range(0, 31, 3) if kind == "on_light_jump" else [0]):
				for dir in [-1.0, 1.0]:
					if found == "" and _cb_heavy_try(s, kind, t, dir):
						found = "%s з (%.1f, h %.1f), t=%d" % [kind, s.x / T, (CB_FLOOR * T - s.y) / T, t]
	_check(found == "", "важкий без дошки в камеру не потрапляє %s" % ("" if found == "" else "(обхід: %s)" % found))


## Батогом важкого в камеру не затягнути (обхід 2): легкий у камері біля вікна, в лазі, на даху; важкий на
## дошці, вежі, даху, полиці — усі напрямки прицілу, комин відчинений.
func _test_cb_whip_no_way_in() -> void:
	var lights := [Vector2(8.5 * T, CB_T * T), Vector2(9.5 * T, CB_T * T), Vector2(9.5 * T, CB_ROOF * T),
			Vector2(10.5 * T, CB_ROOF * T), Vector2(11.5 * T, CB_ROOF * T), Vector2(12.5 * T, CB_ROOF * T),
			Vector2(13.5 * T, CB_ROOF * T), Vector2(14.5 * T, CB_ROOF * T)]
	var heavies := [Vector2(11 * T, CB_FLOOR * T), Vector2(13.5 * T, (CB_FLOOR - 1) * T),
			Vector2(16.5 * T, CB_TOWER * T), Vector2(13.5 * T, CB_ROOF * T), Vector2(14.5 * T, CB_ROOF * T),
			Vector2(17.5 * T, CB_SHELF * T)]
	var found := ""
	for lp: Vector2 in lights:
		for hp: Vector2 in heavies:
			if absf(lp.x - hp.x) < T and absf(lp.y - hp.y) < 1.0:
				continue
			for deg in range(0, 360, 20):
				var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
				w.bell.holder = -1
				_place(w.bell, 35.5 * T, CB_FLOOR * T)
				_place(w.crates[0], 15.5 * T, CB_TOWER * T) # обидві a натиснуті: комин відчинений
				_place(w.players[0], hp.x, hp.y)
				_place(w.players[1], lp.x, lp.y)
				_settle(w, 8)
				var a := deg_to_rad(float(deg))
				_aimed(w, cos(a), sin(a))
				_settle(w, 50)
				if found == "" and _cb_in_chamber(w.players[0]):
					found = "легкий (%.1f, h %.1f), важкий (%.1f, h %.1f), %d°" % [lp.x / T, (CB_FLOOR * T - lp.y) / T,
							hp.x / T, (CB_FLOOR * T - hp.y) / T, deg]
	_check(found == "", "батогом важкого в камеру не затягнути %s" % ("" if found == "" else "(обхід: %s)" % found))


## Зірка лише кидком (обхід 4): перебір room_bypass з підлоги камери (усі дії, з гирею й ривком), а також
## стрибки з ривком з даху й лазу — завіса не пускає.
func _test_cb_star_needs_throw() -> void:
	var idx := _room("room.cannonball.title")
	var found: String = RB.light_star(idx, 0, RB.LIGHT_KINDS)
	_check(found == "", "без кидка з камери зірку не дістати %s" % ("" if found == "" else "(обхід: %s)" % found))
	var star_hit := ""
	for x in [9.5, 10.5, 11.5, 12.5, 13.5, 14.5]:
		for dash_at in range(-1, 40, 3):
			for hold in [0, 1]:
				var w := Sim.new(Rooms.load_room(idx))
				var light := w.players[1]
				_place(w.players[0], 30.5 * T, CB_FLOOR * T)
				_place(light, x * T, CB_ROOF * T)
				_settle(w, 5)
				for i in 120:
					w.step([IDLE, {"move_x": -1.0, "jump": i < 30 or hold == 1, "dash": i == dash_at}])
				if w.star_taken[0] and star_hit == "":
					star_hit = "x=%.1f, ривок %d" % [x, dash_at]
	_check(star_hit == "", "з даху й лазу зірку не дістати %s" % ("" if star_hit == "" else "(обхід: %s)" % star_hit))


# Ящик під полицю, легкий на полицю, ящик батогом на полицю, легкий на вежу, ящик батогом на вежу.
func _cb_crate_up(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var crate := w.crates[0]
	_push_crate_left(w, heavy, crate, 20.0 * T)
	_run_to(w, heavy, 25.5 * T, 300)
	# Легкий на ящик, з нього на полицю (лівіше, над полицею)
	_run_to(w, light, crate.x + crate.w / 2, 300)
	_cb_light_jump_to(w, 18.0 * T, CB_SHELF * T)
	# З краю полиці батогом униз — ящик лягає на полицю біля стовпа
	_walk_to(w, light, 19 * T - light.w / 2 - 0.5, 200)
	_settle(w, 30)
	_aimed(w, 0.3, 1.0)
	_settle(w, 60)
	# На ящик на полиці, з нього на вежу
	_walk_to(w, light, crate.x + crate.w + light.w / 2 + 1.0, 200)
	_cb_light_jump_to(w, crate.x + light.w / 2 + 0.5, crate.y)
	_cb_light_jump_to(w, 16.0 * T, CB_TOWER * T)
	# З краю вежі батогом униз — ящик лягає на середню клітинку (плита a)
	_walk_to(w, light, 17 * T - light.w / 2 - 0.5, 200)
	_settle(w, 30)
	_aimed(w, 0.3, 1.0)
	_settle(w, 60)


## Важкий бере гирю з лівого краю дошки й кладе на далеку плиту a.
func _cb_bell_to_far_a(w: Sim) -> void:
	var heavy := w.players[0]
	_run_to(w, heavy, 13.5 * T, 600)
	_run_to(w, heavy, 11.5 * T + 2.0, 300)
	_face(w, heavy, -1)
	w.step([{"ability": true}, IDLE])
	_settle(w, 5)
	var far: Vector2i = _cb_far_a(w.level)
	_run_to(w, heavy, (far.x + 0.5) * T - 14.0, 900)
	_walk_to(w, heavy, (far.x + 0.5) * T - 14.0, 100)
	_face(w, heavy, 1)
	w.step([{"ability": true}, IDLE])
	_settle(w)


## Важкий іде на лівий (нижній) край дошки під комином.
func _cb_heavy_to_board(w: Sim) -> void:
	var heavy := w.players[0]
	_run_to(w, heavy, 13.5 * T, 900)
	_run_to(w, heavy, 11 * T, 300)


## Легкий на вежі зсуває ящик на люк; важкий на лівому краї стрибає на press-му кроці після поштовху
## дошки (-1 — без ритму) і кермує до вікна: від старту (early) або лише на спуску.
func _cb_launch(w: Sim, press: int, early: bool) -> Dictionary:
	var heavy := w.players[0]
	var light := w.players[1]
	var flip := -1
	var peak := 0.0
	for i in 900:
		var lin := {"move_x": -1.0 if w.crates[0].bottom() < CB_TOWER * T + 1.0 and flip == -1 else 0.0}
		var hin := {"move_x": 0.0, "jump": false}
		if flip >= 0:
			hin.jump = press >= 0 and i >= flip + press and (heavy.vy < 0.0 or i == flip + press)
			if early or heavy.vy > 0.0:
				hin.move_x = -1.0
		w.step([hin, lin])
		if flip == -1 and w.events.any(func(e): return e.type == "seesaw" and e.target == 0):
			flip = i
		if flip >= 0:
			peak = maxf(peak, (CB_FLOOR * T - heavy.bottom()) / T)
			if heavy.on_ground and i > flip + 5:
				break
	_settle(w, 10)
	return {"flip": flip >= 0, "peak": peak}


## Легкий з вежі на дах, лазом ліворуч і вниз у камеру.
func _cb_light_to_chamber(w: Sim) -> void:
	var light := w.players[1]
	_walk_to(w, light, 15.5 * T, 200)
	_cb_light_jump_to(w, 14.0 * T, CB_ROOF * T)
	_walk_to(w, light, 8.5 * T, 300)
	_settle(w, 30)
	_walk_to(w, light, 7.5 * T, 300)


## Кидок: важкий у зоні дивиться ліворуч, легкий перед ним; приціл (-aim_x, -1), легкий кермує до зірки.
func _cb_throw(w: Sim, aim_x: float) -> void:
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


## Легкий стрибає й, піднявшись над top, кермує до cx; до приземлення.
func _cb_light_jump_to(w: Sim, cx: float, top: float) -> void:
	var light := w.players[1]
	for i in 150:
		var dx := cx - (light.x + light.w / 2)
		var high := light.bottom() < top - 1.0
		w.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if high else 0.0,
				"jump": (light.on_ground and i < 3) or (not light.on_ground and light.vy < 0.0)}])
		if i > 5 and light.on_ground:
			break
	_settle(w, 5)


## Стан перед пострілом: ящик на вежі біля люка, легкий за ним (на краю), гиря на далекій a, важкий на
## лівому краї дошки.
func _cb_staged_launch() -> Sim:
	var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
	w.bell.holder = -1
	_place(w.bell, (_cb_far_a(w.level).x + 0.5) * T, CB_FLOOR * T)
	_place(w.crates[0], 15.5 * T + 4.0, CB_TOWER * T)
	_place(w.players[1], 16.5 * T + 2.0, CB_TOWER * T)
	_place(w.players[0], 11 * T, CB_FLOOR * T)
	_settle(w, 10)
	return w


## Клітинка далекої плити a (на підлозі; друга плита a — на вежі).
func _cb_far_a(lvl: LevelData) -> Vector2i:
	return lvl.plates.filter(func(pl): return pl.letter == 0)[1].cell


## Чи стоїть герой у камері T (ліворуч від комина, на її підлозі).
func _cb_in_chamber(p: Sim.Player) -> bool:
	return p.on_ground and p.x + p.w <= CB_CHIMNEY * T + 0.5 and p.bottom() <= CB_T * T + 0.5


## Одна спроба важкого без дошки: стрибок з s (сам, з гирі, з голови легкого, з голови легкого, що
## підстрибує на t-му кроці), кермує в бік dir; гиря на далекій a, ящик на вежовій — комин відчинений.
func _cb_heavy_try(s: Vector2, kind: String, t: int, dir: float) -> bool:
	var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	w.bell.holder = -1
	_place(w.bell, 35.5 * T, CB_FLOOR * T)
	_place(w.crates[0], 16.5 * T - 1.0, CB_TOWER * T)
	var stand := s.y
	if kind == "bell":
		_place(w.bell, s.x, s.y)
		_settle(w, 3)
		stand = w.bell.y
	if kind.begins_with("on_light"):
		_place(light, s.x, stand)
		_settle(w, 3)
		_place(heavy, s.x, light.y - 0.5)
	else:
		_place(heavy, s.x, stand - 0.5)
		_place(light, 30.5 * T, CB_FLOOR * T)
	_settle(w, 6)
	for i in 160:
		var lin := {"jump": kind == "on_light_jump" and i >= t and i < t + 20}
		var hin := {"move_x": dir, "jump": i < 30}
		w.step([hin, lin])
		if _cb_in_chamber(heavy):
			return true
	return false


# --- Детермінізм -----------------------------------------------------------

func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": false, "ability": t % 97 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.5, "move_y": 1.0 if (t / 40) % 2 == 0 else -1.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 45 < 14}]
	for title in ["room.swap.title", "room.ticket.title", "room.counterweight.title", "room.trust.title",
			"room.two_trips.title", "room.cannonball.title"]:
		var a := Sim.new(Rooms.load_room(_room(title)))
		var b := Sim.new(Rooms.load_room(_room(title)))
		for t in 1500:
			a.step(script.call(t))
			b.step(script.call(t))
		_check(_snapshot(a) == _snapshot(b), "детермінізм у кімнаті %s" % title)
	# Сценарій розв'язку двічі — той самий стан
	var runs: Array[String] = []
	for k in 2:
		var w := Sim.new(Rooms.load_room(_room("room.ticket.title")))
		_settle(w)
		_ticket_to_deck(w)
		_push_crate(w, w.players[0], w.crates[0], 28.5 * T)
		runs.append(_snapshot(w))
	_check(runs[0] == runs[1], "детермінізм сценарію «Неочевидного квитка»")
	runs.clear()
	for k in 2:
		var w := Sim.new(Rooms.load_room(_room("room.trust.title")))
		_settle(w)
		_trust_up(w)
		_trust_whip(w)
		_trust_throw(w, 0.35)
		runs.append(_snapshot(w))
	_check(runs[0] == runs[1], "детермінізм сценарію «Довіри» (гиря, батіг, кидок)")
	runs.clear()
	for k in 2:
		var w := Sim.new(Rooms.load_room(_room("room.two_trips.title")))
		_settle(w)
		_tt_to_c(w)
		_run_to(w, w.players[1], (TT_DOOR + 2.5) * T, 900)
		_tt_doorway_whip(w, TT_DOOR * T)
		runs.append(_snapshot(w))
	_check(runs[0] == runs[1], "детермінізм сценарію «Двох рейсів» (люк, шлюз, батіг із прорізу)")
	runs.clear()
	for k in 2:
		var w := Sim.new(Rooms.load_room(_room("room.cannonball.title")))
		_settle(w)
		_cb_crate_up(w)
		_cb_bell_to_far_a(w)
		_cb_heavy_to_board(w)
		_cb_launch(w, 0, true)
		runs.append(_snapshot(w))
	_check(runs[0] == runs[1], "детермінізм сценарію «Гарматного ядра» (батіг, гиря, скидання ящика, дошка)")


# --- Допоміжне -------------------------------------------------------------

func _room(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


## Індекс першої плити з літерою letter (0 — a, 1 — b, …).
func _plate_index(lvl: LevelData, letter: int) -> int:
	for i in lvl.plates.size():
		if lvl.plates[i].letter == letter:
			return i
	return -1


## Індекс перших дверей з літерою letter (0 — A, 1 — B, …).
func _door_index(lvl: LevelData, letter: int) -> int:
	for i in lvl.doors.size():
		if lvl.doors[i].letter == letter:
			return i
	return -1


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


func _name(p: Sim.Player) -> String:
	return "важкий" if p.body == Sim.HEAVY else "легкий"


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить героя центром у cx ногами на bottom (за замовчуванням — підлога старту «Обміну постами»).
func _place(p: Sim.Body, cx: float, bottom := float(SWAP_FLOOR * T)) -> void:
	p.x = cx - p.w / 2
	p.y = bottom - p.h - 0.5
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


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


## Обидва йдуть до cx; уперлися (ящик, сходинка) — перестрибують.
func _walk_both_to(w: Sim, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp: Array = []
		for p in w.players:
			var target := cx - 6 if p.id == 0 else cx + 6
			var step_in := _walk(p, target)
			var stuck := p.on_ground and absf(p.moved_x) < 0.05 and absf(target - (p.x + p.w / 2)) > 4.0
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


## Легкий застрибує на голову важкому, що стоїть у cx, важкий дивиться праворуч і б'є пузом;
## легкий тримає стрибок і кермує праворуч, поки не приземлиться.
func _bump_from_head(w: Sim, cx: float) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	_walk_to(w, heavy, cx, 400)
	_light_onto_head(w)
	w.step([{"move_x": 0.05}, IDLE])
	_settle(w, 3)
	w.step([{"bump": true}, IDLE])
	for i in 200:
		w.step([IDLE, {"jump": true, "move_x": 1.0}])
		if light.on_ground and i > 5:
			break
	_settle(w, 10)


## Легкий відходить убік від важкого і застрибує йому на голову, стає по центру.
func _light_onto_head(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	for i in 400:
		var hc := heavy.x + heavy.w / 2
		var lc := light.x + light.w / 2
		if light.standing_on == heavy.id:
			if absf(lc - hc) < 1.0:
				break
			w.step([IDLE, _walk(light, hc)])
			continue
		var l_in := _walk(light, hc)
		if not light.on_ground or light.bottom() < heavy.y + 1.0:
			l_in.jump = true
		elif absf(hc - lc) < 20.0:
			l_in.jump = true
			l_in.move_x = 0.0
		else:
			var from := hc - 22.0 if lc < hc else hc + 22.0
			l_in = _walk(light, from)
			l_in.jump = absf(lc - from) < 2.0
		w.step([IDLE, l_in])
	_settle(w, 10)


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


## Важкий штовхає ящик ліворуч, доки центр ящика не дійде до x (дзеркально до _push_crate).
func _push_crate_left(w: Sim, heavy: Sim.Player, c: Sim.Crate, x: float) -> void:
	for i in 1500:
		if c.x + c.w / 2 <= x + 0.5 and c.on_ground and not c.pulled():
			break
		var inp := {"move_x": -1.0}
		if heavy.on_crate == w.crates.find(c):
			inp = {"move_x": 1.0}
		elif heavy.x < c.x + c.w - 2.0:
			inp = {"move_x": 1.0, "jump": true}
		w.step([inp, IDLE])
	_settle(w, 10)


## Прицільний удар батогом: затиснув Y, тримає стік (mx, my), відпустив (удар — в останньому кроці).
func _aimed(w: Sim, mx: float, my: float, heavy_in := IDLE) -> void:
	for i in Sim.WHIP_TAP_STEPS:
		w.step([heavy_in, {"move_x": mx, "move_y": my, "ability": true}])
	w.step([heavy_in, {"move_x": mx, "move_y": my}])


func _face(w: Sim, p: Sim.Player, dir: int) -> void:
	var inp := [IDLE, IDLE]
	inp[p.id] = {"move_x": dir * 0.05}
	w.step(inp)
	_settle(w, 5)


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.bell.to_array(), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
