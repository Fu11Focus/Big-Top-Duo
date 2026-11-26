extends SceneTree
## Персональні здібності (ADR-0007): гиря важкого й батіг легкого на Y, кімнати-уроки.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const JUMP := {"move_x": 0.0, "move_y": 0.0, "jump": true, "bump": false, "action": false, "ability": false}
const ABILITY := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": true}
const FLOOR := 12 * T # верх підлоги в рівнях нижче
const RB := preload("res://tests/room_bypass.gd")

var failures := 0


func _init() -> void:
	_test_bell_starts_in_hands()
	_test_place_and_pickup()
	_test_place_blocked()
	_test_drop_in_air()
	_test_stand_on_bell()
	_test_bell_is_solid()
	_test_bell_falls_on_partner()
	_test_bell_head_low_ceiling()
	_test_held_light_carries_bell()
	_test_bell_pit_returns()
	_test_bell_on_seesaw()
	_test_bell_blocks_seesaw()
	_test_whip_partner()
	_test_whip_range_and_wall()
	_test_whip_bell()
	_test_whip_pulls_heavy_up()
	_test_whip_catches_falling()
	_test_whip_cooldown()
	_test_whip_with_jump()
	_test_fall_resets_hold()
	_test_abilities_by_body()
	_test_room_kettlebell_solvable()
	_test_room_kettlebell_needs_bell()
	_test_room_whip_solvable()
	_test_room_whip_needs_whip()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога (верх на 12 тайлах), стіна-стовп у колонці 26, прірва в колонках 20..21.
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
		"#.........................#..#",
		"#.........................#..#",
		"#.1.2.....................#..#",
		"####################..########",
		"####################..########",
	]))


## Уступ висотою 5 тайлів праворуч (колонки 15+), ліворуч — підлога й прірва в колонках 4..5.
func _ledge() -> Sim:
	return Sim.new(LevelData.parse([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#..............###############",
		"#..............###############",
		"#..............###############",
		"#..............###############",
		"#.1.2..........###############",
		"####..#########################",
		"####..#########################",
	]))


## Дошка в колонках 6..10 (опора 8), як у test_seesaw.
func _board() -> Sim:
	return Sim.new(LevelData.parse([
		"########################",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#.1...SSSSS.....2......#",
		"########################",
	]))


# --- Гиря ----------------------------------------------------------------

func _test_bell_starts_in_hands() -> void:
	var w := _flat()
	_check(w.bell.holder == Sim.HEAVY, "на старті гиря в руках важкого")
	var lvl := LevelData.parse(["######", "#1W2.#", "######"])
	var w2 := Sim.new(lvl)
	_check(w2.bell.holder == -1 and lvl.kettlebell_cell == Vector2i(2, 1)
			and absf(w2.bell.bottom() - 2 * T) < 0.01, "символ W кладе гирю на підлогу на старті")


func _test_place_and_pickup() -> void:
	var w := _flat()
	var heavy := w.players[0]
	_put(w, heavy, 10 * T)
	heavy.facing = 1
	w.step([ABILITY, IDLE])
	_check(w.events.any(func(e): return e.type == "kettlebell_place") and w.bell.holder == -1, "Y кладе гирю")
	_settle(w)
	_check(absf(w.bell.x - (heavy.x + heavy.w + Sim.KETTLEBELL_PLACE_GAP)) < 0.01
			and absf(w.bell.bottom() - FLOOR) < 0.01 and w.bell.on_ground, "гиря лежить перед важким на підлозі")
	# Ліворуч — кладе ліворуч
	w = _flat()
	heavy = w.players[0]
	_put(w, heavy, 10 * T)
	w.step([{"move_x": -0.1}, IDLE])
	_settle(w)
	w.step([ABILITY, IDLE])
	_settle(w)
	_check(w.bell.x + w.bell.w <= heavy.x and w.bell.holder == -1, "дивиться ліворуч — кладе ліворуч")
	# Підняти поруч
	w.step([IDLE, IDLE])
	w.step([ABILITY, IDLE])
	_check(w.bell.holder == Sim.HEAVY and w.events.any(func(e): return e.type == "kettlebell_pickup"),
			"Y поруч з гирею піднімає її")
	# Далеко — не піднімає
	w.step([IDLE, IDLE])
	w.step([ABILITY, IDLE])
	_settle(w)
	for i in 40:
		w.step([{"move_x": 1.0}, IDLE])
	_settle(w)
	w.step([ABILITY, IDLE])
	_check(w.bell.holder == -1, "далеко від гирі Y нічого не робить")


func _test_place_blocked() -> void:
	# Упритул до стіни (колонка 26) — не кладе
	var w := _flat()
	var heavy := w.players[0]
	_put(w, heavy, 26 * T - heavy.w / 2 - 0.5)
	heavy.facing = 1
	w.step([ABILITY, IDLE])
	_check(w.bell.holder == Sim.HEAVY and not w.events.any(func(e): return e.type == "kettlebell_place"),
			"упритул до стіни гиря лишається в руках")
	_check(not _event(w, "kettlebell_blocked").is_empty(), "гиря не влізла — подія kettlebell_blocked для відгуку")
	# Легкий стоїть просто перед важким — не кладе (щоб ніхто не застряг у гирі)
	w = _flat()
	heavy = w.players[0]
	var light := w.players[1]
	_put(w, heavy, 10 * T)
	light.x = heavy.x + heavy.w + 3.0
	_settle(w)
	heavy.facing = 1
	w.step([ABILITY, IDLE])
	_check(w.bell.holder == Sim.HEAVY, "напарник на місці гирі — не кладе")


func _test_drop_in_air() -> void:
	var w := _flat()
	var heavy := w.players[0]
	_put(w, heavy, 10 * T)
	var dropped := false
	var landed := false
	for i in 90:
		var inp: Dictionary = JUMP.duplicate()
		inp.ability = i == 14 # біля верхньої точки
		w.step([inp, IDLE])
		dropped = dropped or w.events.any(func(e): return e.type == "kettlebell_drop")
		landed = landed or w.events.any(func(e): return e.type == "kettlebell_land")
	_check(dropped and landed and w.bell.holder == -1, "Y у повітрі скидає гирю, вона падає й приземляється")
	_check(absf(w.bell.bottom() - FLOOR) < 0.01 and absf(w.bell.x + w.bell.w / 2 - (heavy.x + heavy.w / 2)) < 2.0,
			"гиря впала під важкого")
	_check(heavy.on_ground and absf(heavy.bottom() - w.bell.y) < 0.01, "важкий приземлився на скинуту гирю")


func _test_stand_on_bell() -> void:
	var w := _placed_bell(_flat(), 10 * T)
	var light := w.players[1]
	light.x = w.bell.x + 2.0
	light.y = w.bell.y - light.h - 20.0
	_settle(w)
	_check(light.on_ground and absf(light.bottom() - w.bell.y) < 0.01, "легкий стоїть на гирі")
	var heavy := w.players[0]
	light.x = 3 * T
	heavy.x = w.bell.x + 1.0
	heavy.y = w.bell.y - heavy.h - 10.0
	_settle(w)
	_check(heavy.on_ground and absf(heavy.bottom() - w.bell.y) < 0.01, "важкий стоїть на гирі")
	# Зі стрибка з місця теж стаєш на гирю
	w = _placed_bell(_flat(), 10 * T)
	light = w.players[1]
	_put(w, light, w.bell.x - 12.0)
	var bell_cx := w.bell.x + w.bell.w / 2
	for i in 60:
		var l_in := _walk(light, bell_cx)
		l_in.jump = i < 20
		w.step([IDLE, l_in])
	_check(light.on_ground and absf(light.bottom() - w.bell.y) < 0.01, "легкий застрибує на гирю")


func _test_bell_is_solid() -> void:
	for id in 2:
		var w := _placed_bell(_flat(), 10 * T)
		var p := w.players[id]
		var other := w.players[1 - id]
		other.x = 2 * T
		_put(w, p, w.bell.x + w.bell.w + 20.0)
		for i in 60:
			var inp := [IDLE, IDLE]
			inp[id] = {"move_x": -1.0}
			w.step(inp)
		_check(absf(p.x - (w.bell.x + w.bell.w)) < 0.01, "гиря блокує збоку (%s)" % ["важкий", "легкий"][id])
	# Знизу гиря — стеля: легкий стрибає під гирею, що лежить на голові важкого
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 10 * T)
	_put(w, light, 14 * T)
	# Гиря висить у повітрі над легким (на початку падіння)
	w.step([ABILITY, IDLE])
	w.bell.x = light.x
	w.bell.y = light.y - w.bell.h - 6.0
	w.bell.vy = 0.0
	w.step([IDLE, JUMP])
	w.step([IDLE, JUMP])
	_check(light.y >= w.bell.bottom() - 0.01, "знизу гиря — стеля, крізь неї не проскочити")


func _test_bell_falls_on_partner() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 10 * T)
	_put(w, light, 14 * T)
	w.step([ABILITY, IDLE])
	w.bell.x = light.x
	w.bell.y = light.y - 40.0
	w.bell.prev_y = w.bell.y
	w.bell.vy = 0.0
	w.bell.air_top_y = w.bell.y
	_settle(w)
	_check(w.bell.standing_on == light.id and absf(w.bell.bottom() - light.y) < 0.01, "гиря падає на легкого й стає йому на голову")
	_check(light.on_ground and absf(light.bottom() - FLOOR) < 0.01, "легкий не провалюється, просто тримає гирю")
	for i in 20:
		w.step([IDLE, {"move_x": 0.5}])
	_check(w.bell.standing_on == light.id, "гиря на голові їде разом із легким")
	# Стрибок із гирею на голові (до прірви не добігає)
	for i in 30:
		w.step([IDLE, {"move_x": 0.5, "jump": i < 10}])
	_settle(w)
	_check(w.bell.holder == -1 and (w.bell.standing_on == light.id or absf(w.bell.bottom() - FLOOR) < 0.01),
			"після стрибка гиря на голові або на підлозі, не застрягла")
	_check(not w.bell.on_ground or w.bell.standing_on != -1 or absf(w.bell.bottom() - FLOOR) < 0.01, "гиря не висить у повітрі")


func _test_bell_pit_returns() -> void:
	var w := _flat()
	var heavy := w.players[0]
	_put(w, heavy, 18 * T)
	heavy.facing = 1
	# Важкий стоїть біля прірви (колонки 20..21) і кладе гирю над нею
	heavy.x = 20 * T - heavy.w - Sim.KETTLEBELL_PLACE_GAP + 1.0
	_settle(w)
	w.step([ABILITY, IDLE])
	var returned := false
	for i in 120:
		w.step([IDLE, IDLE])
		returned = returned or w.events.any(func(e): return e.type == "kettlebell_return")
	_check(returned and w.bell.holder == Sim.HEAVY, "гиря впала в прірву й повернулася в руки важкому")


func _test_bell_on_seesaw() -> void:
	var w := _board()
	var light := w.players[1]
	var heavy := w.players[0]
	heavy.x = 2 * T
	_stand_on(w, light, 0)
	w.step([ABILITY, IDLE])
	_settle(w)
	# Гиря висить над піднятим (правим) краєм на висоті 3 тайли
	var span := w.seesaw_edge_span(0, 1)
	var drop := 3.0 * T
	w.bell.x = (span.x + span.y) / 2 - w.bell.w / 2
	w.bell.y = w.seesaw_edge_top(0, 1) - w.bell.h - drop
	w.bell.prev_y = w.bell.y
	w.bell.vy = 0.0
	w.bell.on_ground = false
	w.bell.air_top_y = w.bell.y
	var ev := {}
	for i in 60:
		w.step([IDLE, IDLE])
		for e in w.events:
			if e.type == "seesaw":
				ev = e
		if not ev.is_empty():
			break
	_check(not ev.is_empty() and ev.kettlebell and ev.target == light.id and w.seesaw_down[0] == 1,
			"гиря впала на піднятий край — дошку перекинуло, легкого підкинуло")
	if not ev.is_empty():
		var expect := drop * Sim.SEESAW_GAIN * Sim.KETTLEBELL_WEIGHT / 1.0
		_check(absf(ev.rise - expect) < 1.0, "підкидає як важкий: вага гирі %.0f (%.1f, чекали %.1f)" % [
				Sim.KETTLEBELL_WEIGHT, ev.rise, expect])
	_check(absf(w.bell.bottom() - w.seesaw_low_top(0)) < 0.01, "гиря опустилася разом із краєм")
	# З малої висоти гиря просто лягає на піднятий край
	w = _board()
	w.players[0].x = 2 * T
	w.step([ABILITY, IDLE])
	_settle(w)
	w.bell.x = span.y - w.bell.w # правий кінець краю, щоб лишити місце тому, хто впаде
	w.bell.y = w.seesaw_edge_top(0, 1) - w.bell.h - 3.0
	w.bell.prev_y = w.bell.y
	w.bell.air_top_y = w.bell.y
	_settle(w)
	_check(w.seesaw_down[0] == 0 and absf(w.bell.bottom() - w.seesaw_edge_top(0, 1)) < 0.01,
			"з малої висоти гиря лягає на піднятий край, не перекидаючи")
	# Хтось упав на край, де лежить гиря — гиря опускається з краєм
	var faller := w.players[1]
	_drop_onto(w, faller, 1, 3 * T, -10.0)
	_settle(w)
	_check(w.seesaw_down[0] == 1 and absf(w.bell.bottom() - w.seesaw_low_top(0)) < 0.01,
			"гиря на краю опускається разом із тим, хто впав")


func _test_bell_blocks_seesaw() -> void:
	var w := _board()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 3 * T)
	heavy.facing = 1
	# Гирю кладемо на нижній (лівий) край
	heavy.x = 6 * T - heavy.w - Sim.KETTLEBELL_PLACE_GAP + 2.0
	_settle(w)
	w.step([ABILITY, IDLE])
	_settle(w)
	_check(w.bell.holder == -1 and w.bell.x >= 6 * T and absf(w.bell.bottom() - w.seesaw_low_top(0)) < 0.01,
			"гиря лежить на нижньому краю")
	_drop_onto(w, light, 1, 3 * T, 0.0)
	var flipped := false
	for i in 60:
		w.step([IDLE, IDLE])
		flipped = flipped or w.events.any(func(e): return e.type == "seesaw")
	_check(not flipped and w.seesaw_down[0] == 0, "гиря на нижньому краю не дає перекинути дошку")
	_check(light.on_ground and absf(light.bottom() - w.seesaw_edge_top(0, 1)) < 0.01, "легкий просто стоїть на піднятому краю")


# --- Батіг ---------------------------------------------------------------

func _test_whip_partner() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, light, 6 * T)
	_put(w, heavy, 6 * T + 3 * T)
	w.step([IDLE, {"move_x": 0.1}])
	_settle(w)
	_tap(w)
	var e := _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.target == heavy.id, "батіг влучає в напарника за 3 тайли")
	_check(heavy.pulled(), "напарник летить до легкого")
	var ticks := _until_landed(w, heavy, 90)
	_check(ticks <= roundi(Sim.WHIP_PULL_TIME / Sim.STEP) + 3, "долітає приблизно за WHIP_PULL_TIME (%d кроків)" % ticks)
	_check_beside(w, heavy, light, "напарник")


func _test_whip_range_and_wall() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, light, 6 * T)
	_put(w, heavy, 6 * T + 5 * T)
	w.step([IDLE, {"move_x": 0.1}])
	_settle(w)
	var hx := heavy.x
	_tap(w)
	var e := _event(w, "whip")
	_check(not e.is_empty() and not e.hit and absf(e.to.x - (light.x + light.w / 2) - Sim.WHIP_RANGE) < 1.01,
			"за 5 тайлів не дістає: удар у повітря на всю дальність від центру легкого")
	_check(absf(e.from.x - (light.x + light.w)) < 0.01, "батіг б'є з руки — з краю тіла в бік удару")
	_settle(w)
	_check(absf(heavy.x - hx) < 0.01 and not heavy.pulled(), "напарник на місці")
	# Стіна між ними (колонка 26): батіг зупиняється на стіні
	w = _flat()
	heavy = w.players[0]
	light = w.players[1]
	_put(w, light, 26 * T - 2 * T)
	_put(w, heavy, 27 * T + 8)
	w.step([IDLE, {"move_x": 0.1}])
	_settle(w)
	_tap(w)
	e = _event(w, "whip")
	_check(not e.is_empty() and not e.hit and e.to.x <= 26 * T, "стіна зупиняє батіг (кінець %.0f)" % e.to.x)


func _test_whip_bell() -> void:
	var w := _placed_bell(_flat(), 12 * T)
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 3 * T) # важкий іде геть, гиря лишається
	_put(w, light, w.bell.x + w.bell.w / 2 - 3 * T)
	w.step([IDLE, {"move_x": 0.1}])
	_settle(w)
	_tap(w)
	var e := _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.kettlebell and e.target == -1, "батіг влучає в гирю")
	for i in 60:
		w.step([IDLE, IDLE])
	_check(w.bell.on_ground and not w.bell.pulled(), "гиря приземлилась")
	_check(absf(w.bell.bottom() - light.bottom()) < 0.01 and _gap(w.bell, light) >= 0.0 and _gap(w.bell, light) < 4.0,
			"гиря лежить поруч із легким (зазор %.1f)" % _gap(w.bell, light))
	# Гиря, що падає (скинута), теж ловиться
	w = _flat()
	heavy = w.players[0]
	light = w.players[1]
	_put(w, heavy, 12 * T)
	_put(w, light, 12 * T - 3 * T)
	w.step([IDLE, {"move_x": 0.1}])
	_settle(w)
	var hit := false
	var pressed := false
	for i in 60:
		var h_in: Dictionary = JUMP.duplicate()
		h_in.ability = i == 12
		var l_in: Dictionary = IDLE.duplicate()
		# Цвьохає, коли гиря падає на рівні його рук
		var falling := w.bell.holder == -1 and not w.bell.on_ground and w.bell.vy > 0.0
		l_in.ability = falling and w.bell.bottom() > FLOOR - 10.0 and not pressed
		pressed = pressed or l_in.ability
		w.step([h_in, l_in])
		var ev := _event(w, "whip")
		hit = hit or (not ev.is_empty() and ev.kettlebell)
	_check(pressed and hit, "батіг ловить гирю в падінні")


func _test_whip_pulls_heavy_up() -> void:
	var w := _ledge()
	var heavy := w.players[0]
	var light := w.players[1]
	var edge := 15 * T
	# Легкий на краю уступу, важкий під уступом біля стіни
	light.x = edge + 0.5 - 0.0
	light.y = 7 * T - light.h - 2.0
	light.facing = -1
	_put(w, heavy, edge - heavy.w / 2 - 1.0)
	_settle(w)
	_check(light.on_ground and absf(light.bottom() - 7 * T) < 0.01, "легкий на уступі")
	light.x = edge + 0.5 # стоїть на самому краю, не звисаючи
	_settle(w)
	# Зі стояння на підлозі вниз не дістає (5 тайлів)
	_aimed(w, 0.0, 1.0)
	var e := _event(w, "whip")
	_check(not e.is_empty() and not e.hit, "важкий стоїть на підлозі — уступ 5 тайлів, батіг не дістає")
	_settle(w)
	# У стрибку важкий у повітрі — батіг напарника в польоті не чіпляє
	var pulled := false
	var whips := 0
	for i in 120:
		# Тримає Y з прицілом униз і відпускає, коли важкий біля верхньої точки стрибка
		var l_in: Dictionary = {"move_x": 0.0, "move_y": 1.0, "ability": i < 12}
		w.step([JUMP if i < 20 else IDLE, l_in])
		var ev := _event(w, "whip")
		whips += 0 if ev.is_empty() else 1
		pulled = pulled or (not ev.is_empty() and ev.hit and ev.target == heavy.id)
	_settle(w)
	_check(whips == 1 and not pulled and heavy.bottom() > 7 * T + T, "у стрибку батіг важкого не дістає (у польоті не тягне)")
	# Важкий на гирі під уступом, легкий на краю (не звисає) — вниз з руки дістає
	w = _ledge()
	heavy = w.players[0]
	light = w.players[1]
	light.x = edge + 2.0
	light.y = 7 * T - light.h - 2.0
	_put(w, heavy, edge - Sim.KETTLEBELL_SIZE - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2 - 0.5)
	heavy.facing = 1
	w.step([ABILITY, IDLE])
	_settle(w)
	heavy.x = w.bell.x + 1.0
	heavy.y = w.bell.y - heavy.h - 1.0
	_settle(w)
	light.x = edge + 0.5
	light.facing = -1
	_settle(w)
	_check(light.on_ground and light.x >= edge, "легкий стоїть на уступі, не звисаючи")
	_aimed(w, 0.0, 1.0)
	e = _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.target == heavy.id, "важкого на гирі батіг дістає вниз з краю уступу")
	_settle(w, 60)
	_check(heavy.on_ground and absf(heavy.bottom() - 7 * T) < 0.01 and heavy.x + heavy.w > edge,
			"важкого витягнуто з гирі на уступ")
	_check_beside(w, heavy, light, "витягнутий важкий")


## Напарник у польоті (падає в прірву) — не ціль для батога, гиря в падінні — ціль (_test_whip_bell).
func _test_whip_catches_falling() -> void:
	# Легкий на краю прірви (колонки 4..5), важкий падає в неї
	var w := _ledge()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, light, 6 * T + light.w / 2 + 0.5)
	light.facing = -1
	_settle(w)
	heavy.x = 4 * T + 2.0
	heavy.y = 9 * T
	heavy.prev_y = heavy.y
	heavy.vy = 0.0
	heavy.on_ground = false
	heavy.air_top_y = heavy.y
	var caught := false
	var fell := false
	var released := false
	for i in 90:
		# Тримає Y з прицілом по діагоналі вниз-ліворуч і відпускає, коли важкий пролітає повз
		var release := not released and heavy.y >= FLOOR + 6.0
		var l_in := {"move_x": 0.0 if released else -1.0, "move_y": 1.0, "ability": not released and not release}
		released = released or release
		w.step([IDLE, l_in])
		var ev := _event(w, "whip")
		caught = caught or (not ev.is_empty() and ev.hit)
		fell = fell or w.events.any(func(e): return e.type == "fell")
	_check(released and not caught and fell, "напарника, що падає в прірву, батіг не ловить: у польоті не тягне")


func _test_whip_cooldown() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, w.players[0], 3 * T)
	_put(w, light, 10 * T)
	var ticks: Array[int] = []
	var frames := roundi(Sim.WHIP_COOLDOWN / Sim.STEP)
	for i in frames + 6:
		var inp: Dictionary = IDLE.duplicate()
		inp.ability = i % 2 == 0 # тисне через кадр
		w.step([IDLE, inp])
		if w.events.any(func(e): return e.type == "whip"):
			ticks.append(i)
	# Удар — у кроці відпускання (непарні кроки)
	_check(ticks.size() == 2 and ticks[0] == 1, "за паузу WHIP_COOLDOWN лише один удар (%s)" % str(ticks))
	_check(ticks.size() == 2 and ticks[1] >= frames + 1 and ticks[1] <= frames + 3, "після паузи батіг знову працює")


func _test_abilities_by_body() -> void:
	# Легкий біля гирі тисне Y — цвьохає, а не піднімає
	var w := _placed_bell(_flat(), 10 * T)
	var light := w.players[1]
	w.players[0].x = 3 * T
	_put(w, light, w.bell.x + w.bell.w + light.w / 2 + 1.0)
	light.facing = 1
	_tap(w)
	_check(w.bell.holder == -1 and _event(w, "whip").size() > 0, "легкий не піднімає гирю: у нього батіг")
	# Важкий ніколи не цвьохає
	w = _flat()
	var whips := 0
	for i in 120:
		var inp: Dictionary = IDLE.duplicate()
		inp.ability = i % 20 == 0
		inp.move_x = 1.0 if i < 60 else -1.0
		w.step([inp, IDLE])
		whips += w.events.filter(func(e): return e.type == "whip").size()
	_check(whips == 0, "у важкого немає батога")


## Гиря на голові під низькою стелею: уперлася — стає стелею й для носія. Герой не влазить у гирю
## і його не телепортує вбік (раніше наступного кроку виштовхувало на 12 од.).
func _test_bell_head_low_ceiling() -> void:
	var w := Sim.new(LevelData.parse([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#.......##########...........#",
		"#............................#",
		"#............................#",
		"#.1.2........................#",
		"##############################",
	]))
	for id in 2:
		w = Sim.new(w.level)
		var p := w.players[id]
		var other := w.players[1 - id]
		_settle(w)
		other.x = 24 * T
		_put(w, p, 12 * T + 8)
		w.bell.holder = -1
		w.bell.x = p.x + (p.w - w.bell.w) / 2
		w.bell.y = p.y - w.bell.h - 20.0
		w.bell.vy = 0.0
		w.bell.prev_y = w.bell.y
		_settle(w)
		var who: String = ["важкий", "легкий"][id]
		_check(w.bell.standing_on == p.id, "гиря стоїть на голові (%s)" % who)
		var x0 := p.x
		var max_dx := 0.0
		var inside := false
		for i in 60:
			var inp := [IDLE, IDLE]
			inp[id] = JUMP if i < 15 else IDLE
			w.step(inp)
			max_dx = maxf(max_dx, absf(p.x - p.prev_x))
			inside = inside or (p.y < w.bell.bottom() - 0.01 and p.x + p.w > w.bell.x and p.x < w.bell.x + w.bell.w)
		_settle(w)
		_check(max_dx < 0.01 and absf(p.x - x0) < 0.01 and not inside,
				"гиря на голові під стелею: %s не заходить у гирю й не зсувається вбік (макс. зсув %.1f)" % [who, max_dx])
		_check(w.bell.standing_on == p.id and absf(w.bell.bottom() - p.y) < 0.01,
				"після стрибка гиря й далі на голові (%s)" % who)


## Легкого з гирею на голові схопили для кидка: гиря їде разом із ним (moved_x оновлюється й у руках).
func _test_held_light_carries_bell() -> void:
	var w := Sim.new(LevelData.parse([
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
		"#.1.2.......KKKK.............#",
		"##############################",
	]))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	# Гиря лежить окремо, легкий з нею на голові стає праворуч від важкого в зоні
	_put(w, heavy, 13 * T)
	w.bell.holder = -1
	w.bell.x = 22 * T
	_settle(w)
	# Зазор 5: гиря (ширша за легкого) не звисає над важким, а легкий ще в досяжності хвату
	_put(w, light, heavy.x + heavy.w + light.w / 2 + 5.0)
	w.bell.x = light.x + (light.w - w.bell.w) / 2
	w.bell.y = light.y - w.bell.h - 10.0
	w.bell.vy = 0.0
	w.bell.prev_y = w.bell.y
	_settle(w)
	_face(w, heavy, 1)
	_check(w.bell.standing_on == light.id and w.can_throw(heavy), "легкий з гирею на голові поруч із важким у зоні (гиря на %d, x %.1f/%.1f/%.1f, кидок %s)" % [w.bell.standing_on, heavy.x, light.x, w.bell.x, w.can_throw(heavy)])
	w.step([{"action": true}, IDLE])
	var ok := true
	for i in 20:
		w.step([{"action": true}, IDLE])
		var lc := light.x + light.w / 2
		var bc := w.bell.x + w.bell.w / 2
		ok = ok and w.bell.standing_on == light.id and absf(lc - bc) < 0.01
	_check(light.held_by == heavy.id and ok, "легкий у руках — гиря на його голові їде з ним, не з'їжджає")


## Стрибок і Y в одному кроці на землі: приціл батога вимикає стрибок, батіг тягне напарника.
func _test_whip_with_jump() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 8 * T)
	_put(w, light, 8 * T + 40.0)
	_face(w, light, -1)
	_tap(w, {"jump": true})
	var ev := _event(w, "whip")
	_check(not ev.is_empty() and ev.hit and ev.target == heavy.id and heavy.pulled(),
			"стрибок і батіг одночасно з землі — батіг тягне напарника")
	_check(light.on_ground, "поки тримає Y, стрибок вимкнено: легкий лишився на землі")
	# А в повітрі (опори на початку кроку немає) — не тягне
	w = _flat()
	heavy = w.players[0]
	light = w.players[1]
	_put(w, heavy, 8 * T)
	_put(w, light, 8 * T + 40.0)
	_face(w, light, -1)
	w.step([IDLE, JUMP])
	_tap(w, {"jump": true})
	ev = _event(w, "whip")
	_check(not ev.is_empty() and not heavy.pulled(), "у повітрі батіг напарника не тягне")


## Падіння в прірву скидає політ і хват: хто тримав — не цілиться, кого тримали — вільний.
func _test_fall_resets_hold() -> void:
	var w := Sim.new(LevelData.parse([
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
		"#.1.2.......KKKK.............#",
		"##############################",
	]))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	_put(w, heavy, 13 * T)
	_put(w, light, heavy.x + heavy.w + light.w / 2 + 2.0)
	_face(w, heavy, 1)
	w.step([{"action": true}, IDLE])
	_check(heavy.aiming and light.held_by == heavy.id, "важкий схопив легкого")
	# Важкий провалюється за межі рівня (як у прірву), тримаючи легкого
	heavy.y = w.level.height * T + Sim.FALL_MARGIN + 10.0
	light.launched = true
	w.step([{"action": true}, IDLE])
	_check(not heavy.aiming and light.held_by == -1, "падіння тримача розриває хват")
	# Падає сам легкий у польоті після кидка — політ скидається
	light.launched = true
	light.y = w.level.height * T + Sim.FALL_MARGIN + 10.0
	w.step([IDLE, IDLE])
	_check(not light.launched and light.held_by == -1, "після падіння легкий не «летить» далі (launched скинуто)")


# --- Кімнати -------------------------------------------------------------

func _room_index(title: String) -> int:
	for i in Rooms.count():
		if Rooms.LIST[i].title == title:
			return i
	return -1


## «Гиря»: важкий кладе гирю біля плаваючого уступу (5 тайлів), стає на неї, легкий на голову
## важкому й стрибає з неї (піраміда на гирі) — бере зірку. Далі обидва до виходу.
func _test_room_kettlebell_solvable() -> void:
	var idx := _room_index("room.kettlebell.title")
	_check(idx >= 0 and idx == _room_index("room.whip.title") - 1, "кімната «Гиря» в черзі перед «Батогом»")
	var w := _kettlebell_stack(idx)
	_check(w.bell.holder == -1 and w.bell.on_ground and w.bell.x + w.bell.w <= 17 * T,
			"гиря лягла біля уступу (x %.0f..%.0f)" % [w.bell.x, w.bell.x + w.bell.w])
	_check(w.players[0].on_ground and absf(w.players[0].bottom() - w.bell.y) < 0.01, "важкий стоїть на гирі")
	_check(w.players[1].standing_on == Sim.HEAVY, "легкий на голові важкого, що стоїть на гирі")
	_pyramid_from_bell(w, 7 * T)
	_check(w.exit_open(), "піраміда на гирі дістала зірку на уступі")
	_walk_both_to(w, 27 * T + 8, 900)
	_check(w.completed, "кімната «Гиря» пройдена")


## Чесна підготовка «Гирі»: гиря впритул до уступу зліва, важкий на гирі, легкий у нього на голові.
func _kettlebell_stack(idx: int) -> Sim:
	var w := Sim.new(Rooms.load_room(idx))
	var heavy := w.players[0]
	var light := w.players[1]
	var ledge_x := 17 * T
	_settle(w)
	_walk_to(w, light, 24 * T, 400) # легкий відбігає під уступ, щоб не стояти на місці гирі
	var place_cx := ledge_x - Sim.KETTLEBELL_SIZE - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2 - 1.0
	_walk_to(w, heavy, place_cx, 300)
	_face(w, heavy, 1)
	w.step([ABILITY, IDLE])
	_settle(w)
	var bell_cx := w.bell.x + w.bell.w / 2
	for i in 120:
		var h_in := _walk(heavy, bell_cx)
		h_in.jump = i < 12
		w.step([h_in, IDLE])
	_settle(w)
	_climb(w, light, heavy)
	return w


## Піраміда на гирі: важкий стоїть, легкий стрибає з його голови (тримає) і, щойно макушкою
## минув низ уступу (верх ledge_top, уступ у тайл завтовшки) або падаючи, кермує праворуч.
## Кермувати лише тоді, коли ноги вже вище за уступ, запізно: після сповільнення бігу (плейтест 1)
## легкий упирається в бік уступу в ту мить, коли ноги опускаються нижче краю.
func _pyramid_from_bell(w: Sim, ledge_top: float) -> void:
	var light := w.players[1]
	for i in 120:
		var steer := i > 0 and (light.vy >= 0.0 or light.y < ledge_top + T)
		w.step([IDLE, {"move_x": 1.0 if steer else 0.0, "jump": true}])
	_settle(w)


## Без гирі не дістати: жодна дія з таблиці досяжності без гирі (стрибки, піраміда — зокрема
## в стрибку, удари пузом) — перебором місця й моменту (tests/room_bypass.gd). І самої гирі мало:
## легкий з гирі не дістає — потрібна піраміда на гирі.
func _test_room_kettlebell_needs_bell() -> void:
	var idx := _room_index("room.kettlebell.title")
	var found: String = RB.light_star(idx, 0, RB.NO_BELL_KINDS)
	_check(found == "", "кімната «Гиря»: без гирі зірку не взяти %s" % ("" if found == "" else "(обхід: %s)" % found))
	found = RB.light_star(idx, 0, [RB.LIGHT_BELL])
	_check(found == "", "кімната «Гиря»: легкий сам з гирі не дістає %s" % (
			"" if found == "" else "(обхід: %s)" % found))
	found = RB.light_star(idx, 0, [RB.PYRAMID_BELL])
	_check(found != "", "кімната «Гиря»: піраміда на гирі дістає (%s)" % found)


## «Батіг»: легкий злітає на уступ кидком із зони, важкий кладе гирю під уступом і стає на неї,
## легкий з краю цвьохає вниз і витягує його. Обидва у виході.
func _test_room_whip_solvable() -> void:
	var idx := _room_index("room.whip.title")
	_check(idx >= 0 and idx == _room_index("room.plate.title") - 1, "кімната «Батіг» у черзі перед «Кнопкою» (P3)")
	var w := Sim.new(Rooms.load_room(idx))
	var heavy := w.players[0]
	var light := w.players[1]
	var edge := 20 * T
	_settle(w)
	# Пара в зоні кидка: легкий праворуч від важкого
	var zone_cx := 16 * T + 8
	_walk_to(w, heavy, zone_cx, 400)
	_walk_to(w, light, zone_cx + heavy.w / 2 + light.w / 2 + 2.0, 400)
	_face(w, heavy, 1)
	_check(w.can_throw(heavy), "важкий у зоні може кинути легкого")
	w.step([{"action": true}, IDLE])
	for i in 6:
		w.step([{"action": true, "move_x": 0.35, "move_y": -1.0}, IDLE])
	w.step([IDLE, IDLE])
	for i in 150:
		w.step([IDLE, {"move_x": 1.0 if light.vy > 0.0 and light.bottom() < 7 * T else 0.0}])
		if light.on_ground:
			break
	_settle(w)
	_check(light.on_ground and absf(light.bottom() - 7 * T) < 0.01, "кидок закинув легкого на уступ")
	# Легкий іде до краю уступу (не звисаючи), важкий кладе гирю під уступом і стає на неї
	_walk_to(w, light, edge + light.w / 2 + 0.5, 300)
	_walk_to(w, heavy, edge - Sim.KETTLEBELL_SIZE - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2 - 1.0, 400)
	_face(w, heavy, 1)
	w.step([ABILITY, IDLE])
	_settle(w)
	_check(w.bell.holder == -1 and w.bell.x + w.bell.w <= edge, "гиря під уступом")
	_climb_bell(w, heavy)
	_check(light.on_ground and absf(light.bottom() - 7 * T) < 0.01 and light.x >= edge, "легкий на краю уступу")
	_check(heavy.on_ground and absf(heavy.bottom() - w.bell.y) < 0.01, "важкий стоїть на гирі")
	# Батіг б'є з руки: легкий повертається до краю (ліворуч), інакше рука над уступом, а не над прірвою.
	# Підходячи, він міг проскочити точку й розвернутися праворуч
	_face(w, light, -1)
	_aimed(w, 0.0, 1.0)
	var ev := _event(w, "whip")
	var pulled: bool = not ev.is_empty() and ev.hit and ev.target == heavy.id
	_settle(w, 60)
	_check(pulled and heavy.on_ground and absf(heavy.bottom() - 7 * T) < 0.01, "легкий витягнув важкого на уступ")
	_walk_both_to(w, 26 * T + 8, 900)
	_check(w.completed, "кімната «Батіг» пройдена (зірка %s, важкий %.0f,%.0f, легкий %.0f,%.0f)" % [
			w.star_taken, heavy.x, heavy.bottom(), light.x, light.bottom()])


## Без батога важкий не дістає уступу: ні стрибком, ні з гирі, ні з легкого на гирі.
func _test_room_whip_needs_whip() -> void:
	var idx := _room_index("room.whip.title")
	# Перебір: усі дії важкого з таблиці досяжності (зокрема з голови легкого, з гирі, у стрибку)
	var found: String = RB.heavy_ledge(idx, 7 * T, 20 * T, RB.HEAVY_KINDS)
	_check(found == "", "кімната «Батіг»: без батога важкий не стане на уступ %s" % (
			"" if found == "" else "(обхід: %s)" % found))
	var ledge_top := 7 * T
	var edge := 20 * T
	# Стрибок з гирі впритул до уступу
	var w := Sim.new(Rooms.load_room(idx))
	var heavy := w.players[0]
	var light := w.players[1]
	light.x = 1 * T + 4
	_settle(w)
	_walk_to(w, heavy, edge - Sim.KETTLEBELL_SIZE - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2 - 1.0, 400)
	_face(w, heavy, 1)
	w.step([ABILITY, IDLE])
	_settle(w)
	heavy.x = w.bell.x + 1.0
	heavy.y = w.bell.y - heavy.h - 1.0
	_settle(w)
	var top := heavy.bottom()
	for i in 90:
		w.step([{"move_x": 1.0 if i > 4 else 0.0, "jump": true}, IDLE])
		top = minf(top, heavy.bottom())
	_check(top > ledge_top + 2 and heavy.bottom() > ledge_top + 1, "важкий з гирі не дістає уступу (%.1f тайла)" % ((12 * T - top) / T))
	# Важкий на легкому, що стоїть на гирі
	w = Sim.new(Rooms.load_room(idx))
	heavy = w.players[0]
	light = w.players[1]
	light.x = 1 * T + 4
	_settle(w)
	_walk_to(w, heavy, edge - Sim.KETTLEBELL_SIZE - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2 - 1.0, 400)
	_face(w, heavy, 1)
	w.step([ABILITY, IDLE])
	_settle(w)
	light.x = w.bell.x + 2.0
	light.y = w.bell.y - light.h - 1.0
	_settle(w)
	heavy.x = light.x - 1.0
	heavy.y = light.y - heavy.h - 1.0
	_settle(w)
	_check(heavy.standing_on == light.id and absf(light.bottom() - w.bell.y) < 0.01, "важкий на легкому на гирі")
	top = heavy.bottom()
	for i in 90:
		w.step([{"move_x": 1.0 if i > 4 else 0.0, "jump": true}, IDLE])
		top = minf(top, heavy.bottom())
	_check(top > ledge_top + 2 and heavy.bottom() > ledge_top + 1,
			"важкий з голови легкого на гирі не дістає уступу (%.1f тайла)" % ((12 * T - top) / T))


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "move_y": 0.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": t % 37 < 2, "ability": t % 53 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.5, "move_y": 1.0 if (t / 40) % 2 == 0 else -1.0,
				"jump": t % 27 < 9, "bump": false, "action": false, "ability": t % 31 < 2}]
	var levels: Array[Callable] = [_flat, _ledge, _board,
			func(): return Sim.new(Rooms.load_room(_room_index("room.kettlebell.title"))),
			func(): return Sim.new(Rooms.load_room(_room_index("room.whip.title")))]
	for k in levels.size():
		var a: Sim = levels[k].call()
		var b: Sim = levels[k].call()
		var whips := 0
		var bells := 0
		for t in 1500:
			a.step(script.call(t))
			b.step(script.call(t))
			whips += a.events.filter(func(e): return e.type == "whip").size()
			bells += a.events.filter(func(e): return String(e.type).begins_with("kettlebell")).size()
		_check(_snapshot(a) == _snapshot(b) and whips > 0 and bells > 0,
				"детермінізм з гирею й батогом, рівень %d (ударів %d, подій гирі %d)" % [k, whips, bells])


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить героя центром у точку cx на підлогу під ним.
func _put(w: Sim, p: Sim.Player, cx: float) -> void:
	p.x = cx - p.w / 2
	p.vx = 0.0
	_settle(w)


## Рівень, де важкий уже поклав гирю (центр важкого в cx, гиря праворуч).
func _placed_bell(w: Sim, cx: float) -> Sim:
	var heavy := w.players[0]
	_put(w, heavy, cx)
	heavy.facing = 1
	w.step([ABILITY, IDLE])
	_settle(w)
	heavy.x = 3 * T
	w.players[1].x = 5 * T
	_settle(w)
	return w


func _face(w: Sim, p: Sim.Player, dir: int) -> void:
	var inp := [IDLE, IDLE]
	inp[p.id] = {"move_x": dir * 0.05}
	w.step(inp)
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
	_settle(w, 10)


func _walk_both_to(w: Sim, cx: float, ticks: int) -> void:
	# Хто лівіше — стає ліворуч від точки, щоб не впиратися одне в одного
	var heavy_left := w.players[0].x < w.players[1].x
	for i in ticks:
		var s := -1.0 if heavy_left else 1.0
		w.step([_walk(w.players[0], cx + 6 * s), _walk(w.players[1], cx - 6 * s)])
		if w.completed:
			return


## Легкий підбігає й застрибує на голову напарнику, що стоїть на місці.
func _climb(w: Sim, light: Sim.Player, heavy: Sim.Player) -> void:
	for i in 400:
		var hc := heavy.x + heavy.w / 2
		var lc := light.x + light.w / 2
		if light.standing_on == heavy.id:
			if absf(lc - hc) < 1.0:
				break
			w.step([IDLE, _walk(light, hc)])
			continue
		var l_in := _walk(light, hc)
		var near := absf(hc - lc) < 20.0
		if not light.on_ground or light.bottom() < heavy.y + 1.0:
			l_in.jump = true # тримає стрибок і летить до голови
		elif near:
			l_in.jump = true
			l_in.move_x = 0.0
		else:
			# Розбіг: відходимо, щоб застрибнути з місця
			l_in = _walk(light, hc - 22.0 if lc < hc else hc + 22.0)
			if absf(lc - (hc - 22.0 if lc < hc else hc + 22.0)) < 2.0:
				l_in.jump = true
		w.step([IDLE, l_in])
	_settle(w, 10)


## Важкий застрибує на гирю, що лежить праворуч від нього (як гравець: стрибок і крок до неї).
func _climb_bell(w: Sim, heavy: Sim.Player) -> void:
	for i in 60:
		var over := heavy.x + heavy.w / 2 > w.bell.x + w.bell.w / 2
		var on := heavy.on_ground and absf(heavy.bottom() - w.bell.y) < 0.01
		if on and absf(heavy.vx) < 0.01 and over:
			break
		w.step([{"jump": i < 10, "move_x": 0.0 if over else 1.0}, IDLE])
	_settle(w)


func _until_landed(w: Sim, p: Sim.Player, n: int) -> int:
	for i in n:
		w.step([IDLE, IDLE])
		if p.on_ground and not p.pulled():
			return i + 1
	return n


## Швидкий удар легкого: натиснув Y і відпустив наступного кроку (удар — у кроці відпускання).
## light_in — решта вводу легкого в обох кроках.
func _tap(w: Sim, light_in := {}, heavy_in := IDLE) -> void:
	var press: Dictionary = light_in.duplicate()
	press.ability = true
	w.step([heavy_in, press])
	var rel: Dictionary = light_in.duplicate()
	rel.ability = false
	w.step([heavy_in, rel])


## Прицільний удар: затиснув Y, тримає стік (mx, my) steps кроків, відпустив (удар — в останньому кроці).
func _aimed(w: Sim, mx: float, my: float, heavy_in := IDLE, digital := false, steps := Sim.WHIP_TAP_STEPS) -> void:
	for i in steps:
		w.step([heavy_in, {"move_x": mx, "move_y": my, "ability": true, "aim_digital": digital}])
	w.step([heavy_in, {"move_x": mx, "move_y": my, "aim_digital": digital}])


func _event(w: Sim, type: String) -> Dictionary:
	for e in w.events:
		if e.type == type:
			return e
	return {}


## Горизонтальний зазор між двома тілами (від'ємний — перекриваються).
func _gap(a: Sim.Body, b: Sim.Body) -> float:
	return maxf(a.x, b.x) - minf(a.x + a.w, b.x + b.w)


func _check_beside(w: Sim, t: Sim.Player, light: Sim.Player, what: String) -> void:
	_settle(w, 10)
	var gap := _gap(t, light)
	_check(t.on_ground and absf(t.bottom() - light.bottom()) < 0.01 and gap >= -0.01 and gap < 4.0,
			"%s приземлився поруч із легким, не перекриваючи (зазор %.1f)" % [what, gap])


func _stand_on(w: Sim, p: Sim.Player, side: int) -> void:
	var span := w.seesaw_edge_span(0, side)
	p.x = (span.x + span.y) / 2 - p.w / 2
	p.y = w.seesaw_edge_top(0, side) - p.h
	p.vx = 0.0
	p.vy = 0.0
	p.air_top_y = p.y
	_settle(w)


## Підвішує героя над краєм на висоті drop (зі зсувом dx від центру краю).
func _drop_onto(w: Sim, p: Sim.Player, side: int, drop: float, dx: float) -> void:
	var span := w.seesaw_edge_span(0, side)
	p.x = (span.x + span.y) / 2 - p.w / 2 + dx
	p.y = w.seesaw_edge_top(0, side) - p.h - drop
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0
	p.on_ground = false
	p.standing_on = -1
	p.air_top_y = p.y


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.bell.to_array(), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
