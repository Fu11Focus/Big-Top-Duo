extends SceneTree
## Кімнати-головоломки прототипу (P4, docs/design/puzzles-p4.md): сценарій проходження «як гравці»,
## пастки ведуть у глухий кут, обходи закриті, детермінізм.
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
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Черга -----------------------------------------------------------------

## Головоломки йдуть після уроків («Дві кнопки» — останній урок) у порядку документа.
func _test_order() -> void:
	var lessons_end := _room("room.two_plates.title")
	var order := ["room.swap.title", "room.ticket.title", "room.counterweight.title", "room.trust.title"]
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


# --- Детермінізм -----------------------------------------------------------

func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": false, "ability": t % 97 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.5, "move_y": 1.0 if (t / 40) % 2 == 0 else -1.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 45 < 14}]
	for title in ["room.swap.title", "room.ticket.title", "room.counterweight.title", "room.trust.title"]:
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


func _name(p: Sim.Player) -> String:
	return "важкий" if p.body == Sim.HEAVY else "легкий"


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить героя центром у cx ногами на bottom (за замовчуванням — підлога старту «Обміну постами»).
func _place(p: Sim.Player, cx: float, bottom := float(SWAP_FLOOR * T)) -> void:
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
	# Легкий відходить ліворуч і застрибує на голову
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
	w.step([{"move_x": 0.05}, IDLE])
	_settle(w, 3)
	w.step([{"bump": true}, IDLE])
	for i in 200:
		w.step([IDLE, {"jump": true, "move_x": 1.0}])
		if light.on_ground and i > 5:
			break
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
