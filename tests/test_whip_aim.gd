extends SceneTree
## Приціл батога легкого (Y): затиснув — стоїть і цілиться, відпустив — удар; автонаведення на кільця,
## швидкий удар коротким натисканням, пауза між ударами. Батіг чіпляє лише кільця @ (ADR-0010).
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const FLOOR := 12 * T # верх підлоги в _flat()

var failures := 0


func _init() -> void:
	_test_hold_freezes_on_ledge()
	_test_release_fires_sticky_aim()
	_test_digital_turn()
	_test_assist_snaps()
	_test_assist_limits()
	_test_assist_priority()
	_test_hand_origin_wall()
	_test_assist_overhead()
	_test_tap_forward()
	_test_preview()
	_test_cooldown()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога (верх на 12 тайлах), стіна-стовп у колонці 26.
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
		"##############################",
		"##############################",
	]))


## Уступ висотою 5 тайлів праворуч (колонки 15+).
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
		"##############################",
		"##############################",
	]))


# --- Тести ---------------------------------------------------------------

## Легкий на самому краю уступу тримає Y і тисне стік униз-ліворуч: не рухається й не падає.
func _test_hold_freezes_on_ledge() -> void:
	var w := _ledge()
	var light := w.players[1]
	var edge := 15 * T
	light.x = edge + 0.5
	light.y = 7 * T - light.h - 1.0
	_settle(w)
	_face(w, light, -1)
	var x0 := light.x
	var whips := 0
	for i in 40:
		w.step([IDLE, {"move_x": -1.0, "move_y": 1.0, "ability": true}])
		whips += w.events.filter(func(e): return e.type == "whip").size()
	_check(light.whip_aiming and absf(light.x - x0) < 0.01 and light.on_ground,
			"тримає Y: стік лише цілиться, легкий стоїть на краю (зсув %.2f)" % (light.x - x0))
	_check(whips == 0, "поки Y затиснуто, батіг не б'є")
	_check(light.whip_aim.x < -0.6 and light.whip_aim.y > 0.6, "приціл — униз-ліворуч %s" % str(light.whip_aim))
	# Стрибок під час прицілу вимкнено
	w.step([IDLE, {"move_x": -1.0, "move_y": 1.0, "ability": true, "jump": true}])
	_check(light.on_ground and light.vy >= 0.0, "під час прицілу стрибка немає")


## Відпускання б'є в поточному прицілі; без стіка приціл лишається останнім.
func _test_release_fires_sticky_aim() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 12 * T)
	for i in 5:
		w.step([IDLE, {"move_x": 0.0, "move_y": -1.0, "ability": true}])
	for i in 15: # відпустив стік: приціл залипає вгорі
		w.step([IDLE, {"move_x": 0.0, "move_y": 0.0, "ability": true}])
	_check(light.whip_aim.is_equal_approx(Vector2(0, -1)), "приціл залип угорі без стіка %s" % str(light.whip_aim))
	w.step([IDLE, IDLE])
	var e := _event(w, "whip")
	_check(not e.is_empty() and e.dir.is_equal_approx(Vector2(0, -1)) and not light.whip_aiming,
			"відпустив Y — удар угору (%s)" % str(e.get("dir")))
	# Плавний стік: будь-який кут, а не 8 напрямків
	w = _flat()
	light = w.players[1]
	_put(w, light, 12 * T)
	var v := Vector2(1.0, -0.4)
	_aimed(w, v.x, v.y)
	e = _event(w, "whip")
	_check(not e.is_empty() and e.dir.is_equal_approx(v.normalized()), "стік — плавний напрям (%s)" % str(e.get("dir")))


## Клавіші й хрестовина повертають приціл до натиснутого напрямку, а не стрибають.
func _test_digital_turn() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 12 * T)
	_face(w, light, 1)
	var up := {"move_x": 0.0, "move_y": -1.0, "ability": true, "aim_digital": true}
	w.step([IDLE, up])
	_check(light.whip_aim.x > 0.99 and light.whip_aim.y < 0.0, "перший крок — лише трохи вгору %s" % str(light.whip_aim))
	for i in 9:
		w.step([IDLE, up])
	_check(light.whip_aim.x > 0.7 and light.whip_aim.y < -0.3, "за 10 кроків — частина дуги %s" % str(light.whip_aim))
	var turn_steps := ceili(90.0 / Sim.WHIP_AIM_TURN_DEG / Sim.STEP) + 4
	for i in turn_steps:
		w.step([IDLE, up])
	_check(light.whip_aim.is_equal_approx(Vector2(0, -1)), "дійшов до вертикалі й зупинився %s" % str(light.whip_aim))
	# Без клавіш — залипає
	for i in 10:
		w.step([IDLE, {"ability": true, "aim_digital": true}])
	_check(light.whip_aim.is_equal_approx(Vector2(0, -1)), "без клавіш приціл не змінюється")
	# Униз-ліворуч: через верх і ліворуч до діагоналі
	for i in 60:
		w.step([IDLE, {"move_x": -1.0, "move_y": 1.0, "ability": true, "aim_digital": true}])
	_check(light.whip_aim.is_equal_approx(Vector2(-1, 1).normalized()) and light.facing == -1,
			"клавіші вниз-ліворуч — діагональ %s" % str(light.whip_aim))


## Кільце в межах кута від прицілу — удар з руки в центр кільця.
func _test_assist_snaps() -> void:
	# Легкий центром у 12 * T, рука на висоті центру: кільце (15, 10) праворуч-угорі ≈19° над горизонтом
	var w := _with_rings([Vector2i(15, 10)])
	var light := w.players[1]
	_put(w, light, 12 * T)
	var hand := _hand(light, 1)
	var e := _aimed_event(w, 1.0, 0.0)
	_check(not e.is_empty() and e.hit and e.ring == 0, "автонаведення: кільце за ≈19° від прицілу — влучив")
	_check(not e.is_empty() and e.dir.is_equal_approx((w.ring_center(0) - hand).normalized()),
			"удар — з руки точно в центр кільця")
	# Кільце (15, 9) — ≈33° від прицілу, ще в межах ±45°
	w = _with_rings([Vector2i(15, 9)])
	light = w.players[1]
	_put(w, light, 12 * T)
	e = _aimed_event(w, 1.0, 0.0)
	_check(not e.is_empty() and e.hit and e.ring == 0, "кільце за ≈33° від прицілу — ще влучає (межа 45°)")


## Поза кутом, за стіною чи далі за дальність автонаведення не спрацьовує.
func _test_assist_limits() -> void:
	var w := _with_rings([Vector2i(13, 9)]) # ≈60° від прицілу
	var light := w.players[1]
	_put(w, light, 12 * T)
	var e := _aimed_event(w, 1.0, 0.0)
	_check(not e.is_empty() and not e.hit and e.dir.is_equal_approx(Vector2(1, 0)), "кільце за ≈60° від прицілу — повз")
	# За стіною (стовп у колонці 26)
	w = _with_rings([Vector2i(27, 10)])
	light = w.players[1]
	_put(w, light, 26 * T - 20.0)
	e = _aimed_event(w, 1.0, 0.0)
	_check(not e.is_empty() and not e.hit and e.to.x <= 26 * T, "кільце за стіною — не наводиться")
	# Поза дальністю (від центру легкого): кільце (17, 10) за ≈85 од. при дальності WHIP_RANGE 64
	w = _with_rings([Vector2i(17, 10)])
	light = w.players[1]
	_put(w, light, 12 * T)
	e = _aimed_event(w, 1.0, 0.0)
	_check(not e.is_empty() and not e.hit and light.ring_pull == -1, "кільце далі за дальність — не наводиться")


## Два кільця в межах кута: перемагає те, що ближче до прицілу за кутом.
func _test_assist_priority() -> void:
	# Легкий центром у 16 * T: від руки кільце 0 (17, 8) ≈68°, кільце 1 (19, 10) ≈19° над горизонталлю
	for case in [[55.0, 0], [20.0, 1]]:
		var w := _with_rings([Vector2i(17, 8), Vector2i(19, 10)])
		var light := w.players[1]
		_put(w, light, 16 * T)
		var deg: float = case[0]
		var e := _aimed_event(w, cos(deg_to_rad(deg)), -sin(deg_to_rad(deg)))
		var got: int = -1 if e.is_empty() or not e.hit else int(e.ring)
		_check(got == case[1], "приціл %.0f°: влучив у найближче до прицілу кільце (%d, очікували %d)" % [deg, got, case[1]])


## Удар з руки: легкий впритул до стіни не б'є крізь неї ні прямо, ні по діагоналі.
func _test_hand_origin_wall() -> void:
	for aim in [Vector2(1, 0), Vector2(1, -1).normalized(), Vector2(1, 1).normalized()]:
		var w := _with_rings([Vector2i(27, 10)])
		var light := w.players[1]
		_put(w, light, 26 * T - light.w / 2 - 0.01)
		w.step([IDLE, {"move_x": 1.0}]) # притиснувся до стовпа
		_settle(w, 5)
		_check(absf(light.x + light.w - 26 * T) < 0.05, "легкий впритул до стовпа (зазор %.2f)" % (26 * T - light.x - light.w))
		var e := _aimed_event(w, aim.x, aim.y)
		_check(not e.is_empty() and not e.hit and e.to.x <= 26 * T + 0.01,
				"впритул до стіни приціл %s — крізь стіну не б'є (кінець %.1f)" % [str(aim), e.to.x])


## Кільце майже над головою (центр кільця в межах ширини тіла, але не точно над центром): автонаведення
## б'є з центру й влучає, і приціл показує саме кільце. Раніше наведення рахувало напрям від бічної руки,
## а удар брав руку за цим напрямком — другу, тож лінія йшла повз кільце (кільце з плейтесту G6).
func _test_assist_overhead() -> void:
	for d: float in [-4.0, -2.5, -1.0, 1.0, 2.5, 4.0]:
		var w := _with_rings([Vector2i(10, 9)])
		var light := w.players[1]
		_put(w, light, w.ring_center(0).x + d)
		for i in Sim.WHIP_TAP_STEPS:
			w.step([IDLE, {"move_y": -1.0, "ability": true}])
		var pv := w.whip_preview(light)
		_check(not pv.is_empty() and pv.ring == 0, "кільце над головою (зсув %.1f): приціл показує кільце" % d)
		w.step([IDLE, IDLE])
		var e := _event(w, "whip")
		_check(not e.is_empty() and e.hit and light.ring_pull == 0, "кільце над головою (зсув %.1f): батіг влучає" % d)


## Коротке натискання — удар горизонтально, куди дивиться (з автонаведенням), навіть якщо стік угору.
func _test_tap_forward() -> void:
	var w := _with_rings([Vector2i(9, 10)]) # кільце ліворуч-угорі від легкого, ≈26° над горизонтом
	var light := w.players[1]
	_put(w, light, 12 * T)
	_face(w, light, -1)
	w.step([IDLE, {"ability": true}])
	w.step([IDLE, IDLE])
	var e := _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.ring == 0 and e.dir.x < 0.0,
			"швидкий удар — уперед, у кільце ліворуч")
	w = _flat()
	light = w.players[1]
	_put(w, light, 12 * T)
	_face(w, light, 1)
	for i in Sim.WHIP_TAP_STEPS - 1:
		w.step([IDLE, {"move_y": -1.0, "ability": true}])
	w.step([IDLE, {"move_y": -1.0}])
	e = _event(w, "whip")
	_check(not e.is_empty() and e.dir.is_equal_approx(Vector2(1, 0)),
			"відпустив раніше за WHIP_TAP_STEPS — горизонтально вперед, а не за стіком (%s)" % str(e.get("dir")))


## Лінія прицілу: з'являється після порогу швидкого удару, обривається на кільці й показує його.
func _test_preview() -> void:
	var w := _with_rings([Vector2i(9, 10)])
	var light := w.players[1]
	_put(w, light, 12 * T)
	_face(w, light, -1)
	w.step([IDLE, {"ability": true}])
	_check(w.whip_preview(light).is_empty(), "щойно натиснув — лінії ще немає (може бути швидкий удар)")
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"ability": true}])
	var pv := w.whip_preview(light)
	_check(not pv.is_empty() and pv.ring == 0 and pv.to.distance_to(w.ring_center(0)) <= Sim.RING_SIZE + Sim.WHIP_HIT_PAD,
			"лінія прицілу веде до кільця й підсвічує його")
	_check(light.ring_pull == -1 and not light.pulled() and light.on_ground, "лінія прицілу не змінює стан")


## Між ударами — пауза WHIP_COOLDOWN: швидкі натискання через кадр дають лише один удар за паузу.
func _test_cooldown() -> void:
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


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "jump": t % 61 < 6, "ability": t % 97 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.6, "move_y": 1.0 if (t / 40) % 2 == 0 else -0.8,
				"jump": t % 27 < 9, "ability": t % 45 < (3 if (t / 45) % 2 == 0 else 25),
				"aim_digital": (t / 90) % 2 == 1}]
	for k in 2:
		var a: Sim = _flat() if k == 0 else _ledge()
		var b: Sim = _flat() if k == 0 else _ledge()
		var whips := 0
		for t in 1500:
			a.step(script.call(t))
			b.step(script.call(t))
			whips += a.events.filter(func(e): return e.type == "whip").size()
		_check(_snapshot(a) == _snapshot(b) and whips > 0, "детермінізм прицілу батога, рівень %d (ударів %d)" % [k, whips])


# --- Допоміжне -----------------------------------------------------------

## Затискає Y зі стіком (mx, my), відпускає; повертає подію удару.
func _aimed_event(w: Sim, mx: float, my: float) -> Dictionary:
	_aimed(w, mx, my)
	return _event(w, "whip")


func _aimed(w: Sim, mx: float, my: float) -> void:
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"move_x": mx, "move_y": my, "ability": true}])
	w.step([IDLE, {"move_x": mx, "move_y": my}])


## Рука легкого: бічний край тіла на висоті центру, з боку side.
func _hand(p: Sim.Player, side: int) -> Vector2:
	return Vector2(p.x + p.w / 2 + side * p.w / 2, p.y + p.h / 2)


## Як _flat(), але з кільцями @ у клітинках cells (під кожним — повітря).
func _with_rings(cells: Array[Vector2i]) -> Sim:
	var rows := PackedStringArray([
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
		"##############################",
		"##############################",
	])
	for c in cells:
		var line := rows[c.y]
		rows[c.y] = line.substr(0, c.x) + "@" + line.substr(c.x + 1)
	var lvl := LevelData.parse(rows)
	_check(lvl.errors.is_empty() and lvl.rings.size() == cells.size(), "карта з кільцями %s розбирається" % str(cells))
	return Sim.new(lvl)


func _center(b: Sim.Body) -> Vector2:
	return Vector2(b.x + b.w / 2, b.y + b.h / 2)


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


func _put(w: Sim, p: Sim.Player, cx: float) -> void:
	p.x = cx - p.w / 2
	p.vx = 0.0
	_settle(w)


func _face(w: Sim, p: Sim.Player, dir: int) -> void:
	var inp := [IDLE, IDLE]
	inp[p.id] = {"move_x": dir * 0.05}
	w.step(inp)
	_settle(w, 5)


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	return {"move_x": clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0}


func _event(w: Sim, type: String) -> Dictionary:
	for e in w.events:
		if e.type == type:
			return e
	return {}


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
