extends SceneTree
## Приціл батога легкого (Y): затиснув — стоїть і цілиться, відпустив — удар; автонаведення,
## швидкий удар коротким натисканням, кімната «Батіг» з геймпада й клавіатури.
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
	_test_partner_in_air()
	_test_hand_origin_wall()
	_test_tap_forward()
	_test_preview()
	_test_room_whip_pad()
	_test_room_whip_keyboard()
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


## Ціль у межах кута від прицілу — удар з руки в центр її рамки.
func _test_assist_snaps() -> void:
	var w := _bell_out(_flat())
	var light := w.players[1]
	_put(w, light, 12 * T)
	# Гиря висить праворуч-угорі під кутом ≈20° над горизонтом
	var from := _center(light)
	var c := from + Vector2(40.0, -14.5)
	var e := _aimed_at(w, w.bell, c, 1.0, 0.0)
	_check(not e.is_empty() and e.hit and e.kettlebell, "автонаведення: ціль за ≈20° від прицілу — влучив")
	_check(not e.is_empty() and e.dir.is_equal_approx((c - _hand(light, 1)).normalized()), "удар — з руки точно в центр цілі")
	# ≈40° від прицілу — ще в межах ±45°
	w = _bell_out(_flat())
	light = w.players[1]
	_put(w, light, 12 * T)
	from = _center(light)
	c = _hand(light, 1) + Vector2(30.0, -25.2)
	e = _aimed_at(w, w.bell, c, 1.0, 0.0)
	_check(not e.is_empty() and e.hit and e.kettlebell, "ціль за ≈40° від прицілу — ще влучає (межа 45°)")


## Поза кутом або за стіною автонаведення не спрацьовує.
func _test_assist_limits() -> void:
	var w := _bell_out(_flat())
	var light := w.players[1]
	_put(w, light, 12 * T)
	var e := _aimed_at(w, w.bell, _hand(light, 1) + Vector2(25.0, -30.0), 1.0, 0.0) # ≈50° від прицілу
	_check(not e.is_empty() and not e.hit and e.dir.is_equal_approx(Vector2(1, 0)), "ціль за ≈50° від прицілу — повз")
	# За стіною (стовп у колонці 26)
	w = _bell_out(_flat())
	light = w.players[1]
	_put(w, light, 26 * T - 20.0)
	var from := _center(light)
	e = _aimed_at(w, w.bell, Vector2(27 * T + 8, from.y - 4.0), 1.0, 0.0)
	_check(not e.is_empty() and not e.hit and e.to.x <= 26 * T, "за стіною — не наводиться")
	# Поза дальністю (від центру легкого)
	w = _bell_out(_flat())
	light = w.players[1]
	_put(w, light, 12 * T)
	from = _center(light)
	e = _aimed_at(w, w.bell, from + Vector2(Sim.WHIP_RANGE + w.bell.w / 2 + Sim.WHIP_HIT_PAD + 2.0, -8.0), 1.0, 0.0)
	_check(not e.is_empty() and not e.hit, "далі за дальність — не наводиться")


## Дві цілі в межах кута: перемагає та, що ближча до прицілу за кутом.
func _test_assist_priority() -> void:
	for case in [[50.0, "crate"], [28.0, "bell"]]:
		var w := _bell_out(_flat_crate())
		var light := w.players[1]
		var crate: Sim.Crate = w.crates[0]
		_put(w, light, 16 * T)
		var from := _center(light)
		var deg: float = case[0]
		var aim := Vector2(cos(deg_to_rad(deg)), -sin(deg_to_rad(deg)))
		for i in Sim.WHIP_TAP_STEPS:
			w.step([IDLE, {"move_x": aim.x, "move_y": aim.y, "ability": true}])
		# Від руки: ящик під кутом ≈66°, гиря ≈28°
		_hang(crate, from + Vector2(20.0, -34.6))
		_hang(w.bell, from + Vector2(36.3, -16.9))
		w.step([IDLE, {"move_x": aim.x, "move_y": aim.y}])
		var e := _event(w, "whip")
		var got := "" if e.is_empty() or not e.hit else ("crate" if e.crate == 0 else ("bell" if e.kettlebell else "?"))
		_check(got == case[1], "приціл %.0f°: влучив у найближчу до прицілу ціль (%s, очікували %s)" % [deg, got, case[1]])


## Напарник у повітрі — не ціль: батіг його не тягне, автонаведення й лінія прицілу його не показують.
## Гирю й ящик у повітрі батіг тягне (_test_assist_snaps, _test_assist_priority).
func _test_partner_in_air() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, light, 12 * T)
	_put(w, heavy, 4 * T)
	var c := _hand(light, 1) + Vector2(40.0, -14.5)
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"move_x": 1.0, "ability": true}])
	_hang(heavy, c)
	var pv := w.whip_preview(light)
	_check(not pv.is_empty() and pv.target == null and pv.dir.is_equal_approx(Vector2(1, 0)),
			"лінія прицілу не підсвічує напарника в польоті й не наводиться на нього")
	_hang(heavy, c)
	w.step([IDLE, {"move_x": 1.0}])
	var e := _event(w, "whip")
	_check(not e.is_empty() and not e.hit and not heavy.pulled(), "напарника в повітрі батіг не тягне")
	# Той самий напарник, що стоїть на землі на тій самій відстані, — ціль
	w = _flat()
	heavy = w.players[0]
	light = w.players[1]
	_put(w, light, 12 * T)
	_put(w, heavy, 12 * T + 40.0)
	_face(w, light, 1)
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"move_x": 1.0, "ability": true}])
	pv = w.whip_preview(light)
	_check(not pv.is_empty() and pv.target == heavy, "напарник на землі — лінія прицілу його підсвічує")
	w.step([IDLE, {"move_x": 1.0}])
	e = _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.target == heavy.id and heavy.pulled(), "напарника на землі батіг тягне")


## Удар з руки: легкий впритул до стіни не б'є крізь неї ні прямо, ні по діагоналі.
func _test_hand_origin_wall() -> void:
	for aim in [Vector2(1, 0), Vector2(1, -1).normalized(), Vector2(1, 1).normalized()]:
		var w := _bell_out(_flat())
		var light := w.players[1]
		_put(w, light, 26 * T - light.w / 2 - 0.01)
		w.step([IDLE, {"move_x": 1.0}]) # притиснувся до стовпа
		_settle(w, 5)
		_check(absf(light.x + light.w - 26 * T) < 0.05, "легкий впритул до стовпа (зазор %.2f)" % (26 * T - light.x - light.w))
		var e := _aimed_at(w, w.bell, Vector2(26 * T + T + 8, _center(light).y + aim.y * 10.0), aim.x, aim.y)
		_check(not e.is_empty() and not e.hit and e.to.x <= 26 * T + 0.01,
				"впритул до стіни приціл %s — крізь стіну не б'є (кінець %.1f)" % [str(aim), e.to.x])


## Коротке натискання — удар горизонтально, куди дивиться, навіть якщо стік угору.
func _test_tap_forward() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 9 * T)
	_put(w, light, 12 * T)
	_face(w, light, -1)
	w.step([IDLE, {"ability": true}])
	w.step([IDLE, IDLE])
	var e := _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.target == heavy.id and e.dir.x < 0.0,
			"швидкий удар — уперед, у напарника, що стоїть ліворуч")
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


## Лінія прицілу: з'являється після порогу швидкого удару, обривається на цілі й показує її.
func _test_preview() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 9 * T)
	_put(w, light, 12 * T)
	_face(w, light, -1)
	w.step([IDLE, {"ability": true}])
	_check(w.whip_preview(light).is_empty(), "щойно натиснув — лінії ще немає (може бути швидкий удар)")
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"ability": true}])
	var pv := w.whip_preview(light)
	_check(not pv.is_empty() and pv.target == heavy and pv.to.x <= heavy.x + heavy.w + Sim.WHIP_HIT_PAD,
			"лінія прицілу веде до важкого й підсвічує його")
	_check(heavy.x == w.players[0].x and not heavy.pulled(), "лінія прицілу не змінює стан")


## «Батіг» з геймпада: важкий на гирі під уступом, легкий дійшов до самого краю, затискає Y,
## стік униз (трохи ліворуч), відпускає — важкий на уступі, обидва у виході.
func _test_room_whip_pad() -> void:
	var w := _room(true)
	var light := w.players[1]
	var x0 := light.x
	for i in 20:
		w.step([IDLE, {"move_x": -0.35, "move_y": 0.95, "ability": true}])
	_check(absf(light.x - x0) < 0.01 and light.on_ground, "геймпад: легкий тримає Y на краю й не падає")
	w.step([IDLE, {"move_x": -0.35, "move_y": 0.95}])
	_finish_room(w, "геймпад, важкий на гирі")
	# Важкий підстрибує під уступом: у польоті батіг його не тягне
	_room_jump_case(false)


## З клавіатури: Q затиснуто, A+S повертають приціл на діагональ униз-ліворуч, Q відпущено.
## Важкий на гирі ≈12° від вертикалі — діагональ (45°) прилипає до нього (межа ±45°).
func _test_room_whip_keyboard() -> void:
	var w := _room(true)
	var light := w.players[1]
	var x0 := light.x
	for i in 70:
		w.step([IDLE, {"move_x": -1.0, "move_y": 1.0, "bump": true, "aim_digital": true, "ability": true}])
	_check(absf(light.x - x0) < 0.01 and light.on_ground, "клавіатура: легкий тримає Y на краю й не падає")
	_check(light.whip_aim.is_equal_approx(Vector2(-1, 1).normalized()), "клавіатура: приціл — діагональ униз-ліворуч")
	w.step([IDLE, {"move_x": -1.0, "move_y": 1.0, "bump": true, "aim_digital": true}])
	_finish_room(w, "клавіатура, важкий на гирі")
	_room_jump_case(true)


## Важкий стоїть за 3 тайли від стіни під уступом і стрибає; легкий з краю тримає Y з прицілом
## униз-ліворуч (стік або клавіші A+S) і відпускає у верхній точці стрибка важкого: важкий у польоті,
## батіг його не тягне (і кімната без гирі не проходиться).
func _room_jump_case(digital: bool) -> void:
	var how := "клавіатура" if digital else "геймпад"
	var w := _room(false)
	var heavy := w.players[0]
	var light := w.players[1]
	var x0 := light.x
	var aim := {"move_x": -1.0 if digital else -0.7, "move_y": 1.0 if digital else 0.7,
			"bump": digital, "aim_digital": digital}
	var jumped := false
	var held := 0
	var moved := false
	for i in 120:
		var l_in: Dictionary = aim.duplicate()
		var apex := jumped and heavy.vy >= 0.0
		l_in.ability = not apex
		var h_in: Dictionary = IDLE.duplicate()
		h_in.jump = held >= 20 # важкий стрибає, коли приціл уже наведено
		w.step([h_in, l_in])
		held += 1
		moved = moved or absf(light.x - x0) > 0.01 or not light.on_ground
		jumped = jumped or not heavy.on_ground
		if apex:
			break
	_check(not moved, "%s: легкий тримає Y на краю й не падає" % how)
	var e := _event(w, "whip")
	_check(not e.is_empty() and not e.hit, "%s, важкий у стрибку: батіг його не тягне" % how)


## Кімната «Батіг», де легкий уже на уступі на самому краю (не звисаючи), обличчям
## до прірви. on_bell — важкий стоїть на гирі під краєм, інакше — на підлозі за 3 тайли від стіни.
func _room(on_bell: bool) -> Sim:
	var idx := -1
	for i in Rooms.count():
		if Rooms.title_key(i) == "room.whip.title":
			idx = i
	var w := Sim.new(Rooms.load_room(idx))
	var heavy := w.players[0]
	var light := w.players[1]
	var edge := 20 * T
	_settle(w)
	if on_bell:
		# Важкий кладе гирю впритул до уступу й стає на неї
		heavy.x = edge - Sim.KETTLEBELL_SIZE - Sim.KETTLEBELL_PLACE_GAP - heavy.w - 1.0
		heavy.facing = 1
		_settle(w)
		w.step([{"ability": true}, IDLE])
		_settle(w)
		heavy.x = w.bell.x + 1.0
		heavy.y = w.bell.y - heavy.h - 1.0
	else:
		heavy.x = edge - 3 * T - heavy.w / 2
	_settle(w)
	light.x = edge + 2.0
	light.y = 7 * T - light.h - 1.0
	_settle(w)
	_face(w, light, -1)
	light.x = edge + 0.5
	_settle(w)
	_check(heavy.on_ground and light.on_ground and absf(light.bottom() - 7 * T) < 0.01,
			"кімната «Батіг»: легкий на краю уступу, важкий %s" % ("на гирі" if on_bell else "під уступом"))
	return w


func _finish_room(w: Sim, how: String) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	var e := _event(w, "whip")
	_check(not e.is_empty() and e.hit and e.target == heavy.id, "%s: батіг влучив у важкого" % how)
	_settle(w, 60)
	_check(heavy.on_ground and absf(heavy.bottom() - 7 * T) < 0.01, "%s: важкого витягнуто на уступ" % how)
	# Хто лівіше — стає ліворуч від виходу, щоб не впиратися одне в одного
	var s := -1.0 if heavy.x < light.x else 1.0
	for i in 900:
		w.step([_walk(heavy, 26 * T + 8 + 6 * s), _walk(light, 26 * T + 8 - 6 * s)])
		if w.completed:
			break
	_check(w.completed, "%s: кімната «Батіг» пройдена" % how)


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

## Затискає Y зі стіком (mx, my), перед кроком удару підвішує ціль центром у точку c, відпускає.
func _aimed_at(w: Sim, heavy: Sim.Body, c: Vector2, mx: float, my: float) -> Dictionary:
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"move_x": mx, "move_y": my, "ability": true}])
	_hang(heavy, c)
	w.step([IDLE, {"move_x": mx, "move_y": my}])
	return _event(w, "whip")


func _aimed(w: Sim, mx: float, my: float) -> void:
	for i in Sim.WHIP_TAP_STEPS:
		w.step([IDLE, {"move_x": mx, "move_y": my, "ability": true}])
	w.step([IDLE, {"move_x": mx, "move_y": my}])


## Підвішує тіло центром у точку (на цей крок, без швидкості).
func _hang(b: Sim.Body, c: Vector2) -> void:
	b.x = c.x - b.w / 2
	b.y = c.y - b.h / 2
	b.prev_x = b.x
	b.prev_y = b.y
	b.vx = 0.0
	b.vy = 0.0
	b.on_ground = false
	b.standing_on = -1
	b.air_top_y = b.y


## Рука легкого: бічний край тіла на висоті центру, з боку side.
func _hand(p: Sim.Player, side: int) -> Vector2:
	return Vector2(p.x + p.w / 2 + side * p.w / 2, p.y + p.h / 2)


## Важкий кладе гирю ліворуч на підлозі й відходить: гиря вільна для батога (підвішуємо її в тестах).
func _bell_out(w: Sim) -> Sim:
	var heavy := w.players[0]
	_put(w, heavy, 4 * T)
	heavy.facing = -1
	w.step([{"ability": true}, IDLE])
	_settle(w)
	_put(w, heavy, 6 * T)
	return w


## Як _flat(), але з ящиком на підлозі в колонці 8.
func _flat_crate() -> Sim:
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
		"#.1.2...O.................#..#",
		"##############################",
		"##############################",
	])
	return Sim.new(LevelData.parse(rows))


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
	return var_to_str([w.players.map(func(p): return p.to_array()), w.bell.to_array(), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
