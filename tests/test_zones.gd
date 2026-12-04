extends SceneTree
## Етап 3.1: зони вмінь, кидок напарника, зірки й вихід, ручні кімнати. Підкидна дошка — test_seesaw.gd.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "jump": false, "bump": false, "action": false}
const JUMP := {"move_x": 0.0, "jump": true, "bump": false, "action": false}
const ACTION := {"move_x": 0.0, "jump": false, "bump": false, "action": true}
const RB := preload("res://tests/room_bypass.gd")

var failures := 0


func _init() -> void:
	_test_parse()
	_test_throw()
	_test_throw_aim()
	_test_stars_and_exit()
	_test_rooms_are_valid()
	_test_room_throw_solvable()
	_test_room_poster_solvable()
	_test_rooms_need_combo()
	_test_room_throw_no_dash()
	_test_fall_resets_hold()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога з зоною кидка в колонках 16..18.
func _zones_level() -> Sim:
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
		"#.1.2...........KKK..........#",
		"##############################",
	]))


# --- Тести ---------------------------------------------------------------

func _test_parse() -> void:
	var lvl := Rooms.load_room(1)
	_check(lvl.stars.size() == 2 and lvl.exit_cells.size() == 2, "кімната кидка: 2 зірки, вихід з 2 клітинок")
	_check(lvl.zone_areas.size() == 1 and lvl.zone_areas[0].rect == Rect2i(11, 11, 3, 1),
			"зона кидка зібрана в один прямокутник 3×1")
	_check(not lvl.solid_at(12, 11) and not lvl.solid_at(lvl.stars[0].x, lvl.stars[0].y), "клітинки зон і зірок — повітря")


func _test_throw() -> void:
	# Легкий поруч перед важким у зоні кидка: X хапає, стік цілиться, відпустив — кидок
	var w := _side_by_side_at(_zones_level(), 17 * T + 8)
	var heavy := w.players[0]
	var light := w.players[1]
	_check(w.can_throw(heavy), "у зоні кидка з легким поруч можна хапати")
	w.step([ACTION, IDLE])
	_check(light.held_by == heavy.id and heavy.aiming, "X хапає легкого")
	_check(absf(light.bottom() - heavy.y) < 0.01, "легкий у руках над головою важкого")
	# Тримаючи X, цілимося вертикально вгору
	var up := {"move_x": 0.0, "move_y": -1.0, "jump": false, "bump": false, "action": true}
	for i in 10:
		w.step([up, IDLE])
	_check(light.held_by == heavy.id and heavy.x == heavy.prev_x, "під час прицілу важкий стоїть і тримає")
	var preview := w.throw_preview(heavy)
	_check(preview.size() > 5 and absf(preview[preview.size() / 2].x - preview[0].x) < 2.0,
			"пунктир прицілу вгору — вертикальний")
	var ground := heavy.bottom()
	w.step([IDLE, IDLE]) # відпустив X
	_check(w.events.any(func(e): return e.type == "throw") and light.held_by == -1, "відпустив X — кидок")
	var top := _peak_after(w, light, 120)
	_check(ground - top > 7 * T, "кидок угору: легкий злітає на 7+ тайлів (%.1f)" % ((ground - top) / T))

	# Кидок назад-уперед: приціл визначає бік
	for dir in [-1.0, 1.0]:
		w = _side_by_side_at(_zones_level(), 17 * T + 8)
		light = w.players[1]
		var x0 := light.x
		w.step([ACTION, IDLE])
		var aim := {"move_x": dir, "move_y": -1.0, "jump": false, "bump": false, "action": true}
		for i in 5:
			w.step([aim, IDLE])
		w.step([IDLE, IDLE])
		for i in 120:
			w.step([IDLE, IDLE])
			if light.on_ground:
				break
		_check((light.x - x0) * dir > 6 * T, "кидок під 45° %s летить на 6+ тайлів (%.1f)" % [
				"назад" if dir < 0 else "вперед", absf(light.x - x0) / T])

	# Пунктир збігається з польотом
	w = _side_by_side_at(_zones_level(), 17 * T + 8)
	heavy = w.players[0]
	light = w.players[1]
	w.step([ACTION, IDLE])
	w.step([{"move_x": 1.0, "move_y": -0.6, "jump": false, "bump": false, "action": true}, IDLE])
	preview = w.throw_preview(heavy)
	w.step([IDLE, IDLE])
	for i in 12: # ще в повітрі
		w.step([IDLE, IDLE])
	var c := Vector2(light.x + light.w / 2, light.y + light.h / 2)
	var best := INF
	for pt in preview:
		best = minf(best, pt.distance_to(c))
	_check(best < 6.0, "пунктир прицілу збігається з польотом (відхилення %.1f)" % best)

	# Легкий у руках може вирватися стрибком
	w = _side_by_side_at(_zones_level(), 17 * T + 8)
	w.step([ACTION, IDLE])
	w.step([{"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": true}, JUMP])
	_check(w.players[1].held_by == -1 and not w.players[0].aiming, "легкий вирвався з рук стрибком")

	# Поза зоною X нічого не робить
	w = _side_by_side_at(_zones_level(), 12 * T + 8)
	_check(not w.can_throw(w.players[0]), "поза зоною кинути не можна")
	w.step([ACTION, IDLE])
	_check(w.players[1].held_by == -1, "X поза зоною не хапає")

	# У зоні, але легкий далеко — теж ні
	w = _zones_level()
	_settle(w)
	w.players[0].x = 17 * T + 2
	_settle(w)
	_check(not w.can_throw(w.players[0]), "без напарника поруч кидати нікого")


## Приціл «залипає»: без вводу напрямку лишається останній. Клавіші й хрестовина плавно обертають його.
func _test_throw_aim() -> void:
	var w := _side_by_side_at(_zones_level(), 17 * T + 8)
	var heavy := w.players[0]
	var light := w.players[1]
	w.step([ACTION, IDLE])
	_check(heavy.aim.is_equal_approx(Vector2(1.0, -1.0).normalized()), "на старті хвату приціл 45° вперед")
	# Стік угору, потім відпущено (X тримаємо) — приціл лишається вертикальним
	for i in 5:
		w.step([_aim_in(0.0, -1.0, false), IDLE])
	for i in 30:
		w.step([_aim_in(0.0, 0.0, false), IDLE])
	_check(heavy.aim.is_equal_approx(Vector2(0.0, -1.0)), "відпустив стік — приціл лишився вгору (%s)" % heavy.aim)
	var preview := w.throw_preview(heavy)
	_check(preview.size() > 5 and absf(preview[preview.size() / 2].x - preview[0].x) < 2.0,
			"пунктир показує залиплий приціл")
	w.step([IDLE, IDLE])
	_check(light.held_by == -1 and light.vx == 0.0 and light.vy < 0.0, "кидок летить за залиплим прицілом (вертикально)")

	# Цифрове обертання: ← від 45° праворуч — через вертикаль за спину, плавно, до межі
	w = _side_by_side_at(_zones_level(), 17 * T + 8)
	heavy = w.players[0]
	w.step([ACTION, IDLE])
	var per_step := Sim.THROW_AIM_TURN_DEG / 60.0
	var smooth := true
	var prev := _aim_deg(heavy.aim)
	var deg_at_15 := 0.0
	var deg_at_30 := 0.0
	for i in 120:
		w.step([_aim_in(-1.0, 0.0, true), IDLE])
		var d := _aim_deg(heavy.aim)
		if d > prev or prev - d > per_step + 0.01 or (prev - d < per_step - 0.05 and d > -78.0):
			smooth = false
		prev = d
		if i == 14:
			deg_at_15 = d
		if i == 29:
			deg_at_30 = d
	_check(smooth, "← обертає приціл плавно, %.1f° за крок" % per_step)
	_check(absf(deg_at_15 - 22.5) < 0.5 and absf(deg_at_30) < 0.5,
			"від 45° до вертикалі — за пів секунди (%.1f° через 0.25 с, %.1f° через 0.5 с)" % [deg_at_15, deg_at_30])
	_check(absf(heavy.aim.y + Sim.THROW_MIN_UP) < 0.001 and heavy.aim.x < 0.0 and heavy.facing == -1,
			"за спиною приціл упирається в мінімальний кут над горизонтом")
	# → назад до межі праворуч
	for i in 240:
		w.step([_aim_in(1.0, 0.0, true), IDLE])
	_check(absf(heavy.aim.y + Sim.THROW_MIN_UP) < 0.001 and heavy.aim.x > 0.0 and heavy.facing == 1,
			"→ доводить приціл до межі праворуч")
	# ↑ — до вертикалі й там зупиняється
	for i in 120:
		w.step([_aim_in(0.0, -1.0, true), IDLE])
	_check(heavy.aim == Vector2(0.0, -1.0), "↑ доводить приціл до вертикалі й не перекидає за спину")
	_check(heavy.facing == 1, "строго вгору важкий дивиться туди ж, куди й був")
	# ↓ — до горизонту на тому боці, куди дивиться
	for i in 6:
		w.step([_aim_in(0.0, 1.0, true), IDLE])
	var after_down := _aim_deg(heavy.aim)
	_check(absf(after_down - 6 * per_step) < 0.1, "↓ з вертикалі нахиляє вперед (%.1f°)" % after_down)
	for i in 120:
		w.step([_aim_in(0.0, 1.0, true), IDLE])
	_check(absf(heavy.aim.y + Sim.THROW_MIN_UP) < 0.001 and heavy.aim.x > 0.0, "↓ упирається в мінімальний кут")
	# Відпустив клавіші — приціл лишається, кидок летить за ним
	for i in 10:
		w.step([_aim_in(-1.0, 0.0, true), IDLE])
	var aim := heavy.aim
	for i in 20:
		w.step([_aim_in(0.0, 0.0, true), IDLE])
	_check(heavy.aim == aim, "відпустив клавіші — приціл не змінився")
	var lt := w.players[1]
	var held_cx := lt.x + lt.w / 2
	var preview_first := w.throw_preview(heavy)[0]
	w.step([IDLE, IDLE])
	_check(lt.vx == aim.x * Sim.THROW_SPEED and lt.vy == aim.y * Sim.THROW_SPEED,
			"кидок летить за залиплим цифровим прицілом")
	_check((preview_first.x - held_cx) * aim.x > 0.0, "пунктир іде в бік залиплого прицілу")

	# Детермінізм цифрового прицілу
	var runs: Array[String] = []
	for r in 2:
		var s := _side_by_side_at(_zones_level(), 17 * T + 8)
		s.step([ACTION, IDLE])
		for i in 200:
			var mx := -1.0 if (i / 23) % 3 == 0 else (1.0 if (i / 23) % 3 == 1 else 0.0)
			var my := -1.0 if i % 17 < 5 else (1.0 if i % 29 < 4 else 0.0)
			s.step([_aim_in(mx, my, i % 2 == 0), IDLE])
		s.step([IDLE, IDLE])
		for i in 60:
			s.step([IDLE, IDLE])
		runs.append(_snapshot(s))
	_check(runs[0] == runs[1], "детермінізм цифрового прицілу")


## Ввід важкого під час прицілу (X затиснуто).
func _aim_in(mx: float, my: float, digital: bool) -> Dictionary:
	return {"move_x": mx, "move_y": my, "jump": false, "bump": false, "action": true, "aim_digital": digital}


## Кут прицілу від вертикалі, °: праворуч додатний, ліворуч від'ємний.
func _aim_deg(v: Vector2) -> float:
	return rad_to_deg(atan2(v.x, -v.y))


func _test_stars_and_exit() -> void:
	var w := Sim.new(LevelData.parse([
		"####################",
		"#..................#",
		"#.1.2...*.......EE.#",
		"####################",
	]))
	_settle(w)
	_check(not w.exit_open(), "вихід зачинений, доки є зірки")
	# Обидва заходять у вихід, але зірки ще немає
	w.players[0].x = 16 * T
	w.players[1].x = 17 * T
	_settle(w)
	_check(not w.completed, "без зірки номер не виконано")
	# Легкий бере зірку
	w.players[1].x = 8 * T
	var star := false
	var opened := false
	for i in 5:
		w.step([IDLE, IDLE])
		star = star or w.events.any(func(e): return e.type == "star")
		opened = opened or w.events.any(func(e): return e.type == "exit_open")
	_check(star and w.star_taken[0], "дотик бере зірку")
	_check(opened and w.exit_open(), "остання зірка відчиняє вихід")
	w.players[1].x = 17 * T
	var done := 0
	for i in 30:
		w.step([IDLE, IDLE])
		done += w.events.filter(func(e): return e.type == "room_complete").size()
	_check(w.completed and done == 1, "обидва у відчиненому виході: номер виконано (одна подія)")


func _test_rooms_are_valid() -> void:
	for i in Rooms.count():
		var lvl := Rooms.load_room(i)
		var ok := lvl.stars.size() > 0 and lvl.exit_cells.size() > 0 \
				and lvl.spawns[0] != lvl.spawns[1]
		_check(ok, "кімната %d (%s): є зірки, вихід і два спавни" % [i, Rooms.LIST[i].title])
		# Рамка карти суцільна (без дверей і афіш): падати за край нікуди — падіння за низ карти телепортує
		# героя на голову напарника (Sim._check_fall), і така прірва стала б обходом
		var closed := true
		for x in lvl.width:
			closed = closed and _rock(lvl, x, lvl.height - 1) and _rock(lvl, x, 0)
		for y in lvl.height:
			closed = closed and _rock(lvl, 0, y) and _rock(lvl, lvl.width - 1, y)
		_check(closed, "%s: рамка карти суцільна — падати за край нікуди" % Rooms.title_key(i))


func _rock(lvl: LevelData, x: int, y: int) -> bool:
	return lvl.solid_at(x, y) and not lvl.door_at(x, y) and not lvl.poster_at(x, y)


## Розв'язок кімнати кидка: два прицільні кидки на висоту 6 тайлів — «свічка» назад на ліву полицю
## і дуга вперед на праву платформу. Легкий у польоті тримає стрибок і кермує до зірки.
func _test_room_throw_solvable() -> void:
	var w := Sim.new(Rooms.load_room(1))
	_settle(w)
	var zone_x := 12 * T + 8
	var stars := w.level.stars
	# Ліва зірка: легкий ліворуч, важкий дивиться на нього, кидок угору й трохи ліворуч
	_pair_in_zone(w, zone_x, -1)
	_steered_throw(w, Vector2(-0.3, -1.0), stars[0])
	_check(w.star_taken[0], "кімната кидка: свічка назад-угору дістала ліву зірку")
	# Легкий зістрибує й повертається до важкого
	_pair_in_zone(w, zone_x, 1)
	_steered_throw(w, Vector2(0.4, -1.0), stars[1])
	_check(w.exit_open(), "кімната кидка: дуга вперед дістала праву зірку")
	_walk_both_to(w, 27 * T + 8, 900)
	_check(w.completed, "кімната кидка пройдена")
	# Вікно прицілу: зірку бере не одна точна позиція стіка, а цілий діапазон
	for aim_x: float in [-0.35, -0.3, -0.25, -0.2]:
		w = Sim.new(Rooms.load_room(1))
		_settle(w)
		_pair_in_zone(w, zone_x, -1)
		_steered_throw(w, Vector2(aim_x, -1.0), stars[0])
		_check(w.star_taken[0], "кімната кидка: ліва зірка зі стіком (%.2f, -1)" % aim_x)
	for aim_x: float in [0.25, 0.35, 0.45, 0.5]:
		w = Sim.new(Rooms.load_room(1))
		_settle(w)
		_pair_in_zone(w, zone_x, 1)
		_steered_throw(w, Vector2(aim_x, -1.0), stars[1])
		_check(w.star_taken[1], "кімната кидка: права зірка зі стіком (%.2f, -1)" % aim_x)
	# З клавіатури: обертаємо від стартових 45° до вертикалі й відпускаємо — вікно в кілька кроків
	for side in [-1, 1]:
		var star_i := 0 if side == -1 else 1
		var ok_steps: Array[int] = []
		for n in range(0, 61, 2):
			w = Sim.new(Rooms.load_room(1))
			_settle(w)
			_pair_in_zone(w, zone_x, side)
			# Важкий дивиться на легкого: ← для правого боку і → для лівого крутять до вертикалі
			_steered_throw(w, Vector2(-side, 0.0), stars[star_i], true, n)
			if w.star_taken[star_i]:
				ok_steps.append(n)
		_check(ok_steps.size() >= 3, "кімната кидка з клавіатури: %s зірка, вдалі кроки обертання %s" % [
				"ліва" if side == -1 else "права", ok_steps])


func _test_room_poster_solvable() -> void:
	var w := Sim.new(Rooms.load_room(2))
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	# Легкий стає на колонку 12, важкий підходить упритул ззаду і б'є пузом
	for i in 300:
		var l_in := _walk(light, 12 * T + 8)
		var gap := light.x - (heavy.x + heavy.w)
		var h_in := _walk(heavy, light.x - heavy.w) if gap > 1.0 else IDLE
		w.step([h_in, l_in])
	var gap := light.x - (heavy.x + heavy.w)
	_check(gap < Sim.BUMP_REACH and heavy.facing == 1, "важкий за легким на відстані удару (%.1f)" % gap)
	w.step([{"move_x": 0.0, "jump": false, "bump": true, "action": false}, IDLE])
	for i in 120:
		w.step([IDLE, IDLE])
	_check(w.level.tiles.count(LevelData.POSTER) == 0, "афіша розірвана повністю")
	_walk_both_to(w, 20 * T + 8, 300) # зірка в кімнаті за афішею
	_check(w.exit_open(), "кімната афіші: зірку взято")
	_walk_both_to(w, 27 * T + 8, 600)
	_check(w.completed, "кімната афіші пройдена")


## Без задуманої дії кімнату не пройти.
## «Кидок»: жодна інша дія з таблиці досяжності (стрибки, піраміди — зокрема в стрибку,
## удари пузом) не дістає зірок — перебором місця й моменту (tests/room_bypass.gd).
## «Афіша»: кімнату перегороджує стіна до стелі з афішею внизу — перелізти нема де, лише крізь афішу.
func _test_rooms_need_combo() -> void:
	var lvl := Rooms.load_room(1)
	for s_i in lvl.stars.size():
		var found: String = RB.light_star(1, s_i, RB.LIGHT_KINDS)
		_check(found == "", "кімната кидка, зірка %d: без кидка не дістати %s" % [s_i,
				"" if found == "" else "(обхід: %s)" % found])
	lvl = Rooms.load_room(2)
	var star := lvl.stars[0]
	var wall_col := -1
	for x in range(star.x, 0, -1):
		if lvl.poster_at(x, lvl.height - 3):
			wall_col = x
			break
	var sealed := wall_col != -1
	var posters := 0
	if sealed:
		for y in range(1, lvl.height - 2):
			sealed = sealed and lvl.solid_at(wall_col, y)
			posters += 1 if lvl.poster_at(wall_col, y) else 0
	_check(sealed and posters > 0, "кімната афіші: колонка %d від підлоги до стелі — стіна чи афіша (афіш %d)" % [
			wall_col, posters])
	var spawns_left := lvl.spawns.all(func(c: Vector2) -> bool: return c.x < wall_col * T)
	var goals_right := star.x > wall_col and lvl.exit_cells.all(func(c: Vector2i) -> bool: return c.x > wall_col)
	_check(spawns_left and goals_right, "кімната афіші: старт ліворуч від афіші, зірка й вихід праворуч")


## «Кидок»: після першого кидка легкий на лівій полиці (h 6). Звідти без другого кидка: біжить праворуч, стрибає
## (чи сходить з краю) і ривком тягнеться до правої платформи. До зсуву платформи на тайл праворуч (колонки 18–23)
## дотягувався правим краєм тіла (≈0.14 тайла) на ≈18-му кроці польоту — обхід другого кидка. Перебір: 3 старти на
## полиці × момент стрибка (0–15 кроків бігу) × крок польоту ривка (0–39).
func _test_room_throw_no_dash() -> void:
	var lvl := Rooms.load_room(1)
	var shelf_top := 6 * T
	var plat_x := -1
	for x in range(10, lvl.width - 1):
		if lvl.solid_at(x, 6):
			plat_x = x
			break
	_check(plat_x == 18, "кімната кидка: права платформа з колонки 18 (зсунута на тайл)")
	var hit := ""
	var tries := 0
	for sx: float in [5.5, 7.0, 8.6]:
		for j in 16:
			for d in 40:
				tries += 1
				if _throw_dash_try(sx * T, shelf_top, plat_x, j, d):
					hit = "старт %.1f, стрибок %d, ривок %d" % [sx, j, d]
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "кімната кидка: з лівої полиці стрибок + ривок до правої платформи не дістає (%d спроб) %s" % [
			tries, hit])


## Одна спроба: легкий на лівій полиці в cx біжить праворуч, стрибає на кроці j, тримає стрибок і робить ривок
## праворуч на кроці польоту d. true — став на праву платформу чи взяв праву зірку.
func _throw_dash_try(cx: float, shelf_top: float, plat_x: int, j: int, d: int) -> bool:
	var w := Sim.new(Rooms.load_room(1))
	var light := w.players[1]
	RB._place(w, w.players[0], 2 * T, 12 * T)
	RB._place(w, light, cx, shelf_top)
	RB._settle(w, 6)
	var air := -1
	for i in 200:
		if air >= 0:
			air += 1
		elif not light.on_ground:
			air = 0
		var lin := RB._in()
		lin.move_x = 1.0
		lin.jump = i >= j
		lin.dash = air == d
		w.step([RB._in(), lin])
		if w.star_taken[1]:
			return true
		if air > 0 and light.on_ground:
			return light.x + light.w > plat_x * T and absf(light.bottom() - shelf_top) < 0.5
		# Нижче платформи — вище вже не злетить
		if light.vy > 0.0 and light.bottom() > shelf_top + 0.5:
			return false
	return false


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "jump": t % 61 < 6,
				"bump": t % 43 < 2, "action": t % 37 < 2},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.5, "jump": t % 27 < 9,
				"bump": false, "action": false}]
	for i in Rooms.count():
		var a := Sim.new(Rooms.load_room(i))
		var b := Sim.new(Rooms.load_room(i))
		for t in 900:
			a.step(script.call(t))
			b.step(script.call(t))
		_check(_snapshot(a) == _snapshot(b), "детермінізм у кімнаті %d" % i)


## Падіння за низ карти скидає хват і політ кидка: тримач, що впав, відпускає легкого; легкий, що впав
## у польоті після кидка, більше не «летить» (launched скинуто).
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
	heavy.x = 13 * T - heavy.w / 2
	_settle(w)
	light.x = heavy.x + heavy.w + 2.0
	_settle(w)
	w.step([{"move_x": 0.05}, IDLE]) # важкий обертається до легкого
	_settle(w)
	w.step([ACTION, IDLE])
	_check(heavy.aiming and light.held_by == heavy.id, "важкий схопив легкого")
	# Важкий провалюється за межі рівня (як у прірву), тримаючи легкого
	heavy.y = w.level.height * T + Sim.FALL_MARGIN + 10.0
	light.launched = true
	w.step([ACTION, IDLE])
	_check(not heavy.aiming and light.held_by == -1, "падіння тримача розриває хват")
	# Падає сам легкий у польоті після кидка — політ скидається
	light.launched = true
	light.y = w.level.height * T + Sim.FALL_MARGIN + 10.0
	w.step([IDLE, IDLE])
	_check(not light.launched and light.held_by == -1, "після падіння легкий не «летить» далі (launched скинуто)")


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim) -> void:
	for i in 30:
		w.step([IDLE, IDLE])


## Найвища точка ніг героя за n кроків без вводу.
func _peak_after(w: Sim, p: Sim.Player, n: int) -> float:
	var top := p.bottom()
	for i in n:
		w.step([IDLE, IDLE])
		top = minf(top, p.bottom())
	return top


## Легкий упритул перед важким (з боку side), важкий стоїть у точці cx і дивиться на легкого.
func _pair_in_zone(w: Sim, cx: float, side: int) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	for i in 240:
		w.step([_walk(heavy, cx), IDLE])
	var target_l := cx + side * (heavy.w / 2 + light.w / 2 + 2)
	for i in 600:
		var lc := light.x + light.w / 2
		var hc := heavy.x + heavy.w / 2
		var l_in := _walk(light, target_l)
		# Важкий на шляху — легкий перестрибує через його голову
		var dir := signf(target_l - lc)
		if light.on_ground and light.standing_on == -1 and signf(hc - lc) == dir and absf(hc - lc) < 16.0:
			l_in.jump = true
		if not light.on_ground and light.vy < 0.0:
			l_in.jump = true # тримає стрибок, щоб перелетіти через голову
		w.step([_walk(heavy, cx), l_in])
		if absf(lc - target_l) < 1.5 and light.on_ground and light.standing_on == -1 and absf(hc - cx) < 1.5:
			break
	# Важкий повертається обличчям до легкого
	w.step([{"move_x": side * 0.05, "move_y": 0.0, "jump": false, "bump": false, "action": false}, IDLE])
	for i in 5:
		w.step([IDLE, IDLE])
	_check(w.can_throw(heavy), "важкий у зоні може схопити легкого (бік %d)" % side)


## Прицільний кидок: важкий хапає, цілиться стіком aim і відпускає. Легкий тримає стрибок
## і, вже вище зірки або падаючи, кермує до неї, поки не приземлиться.
## digital: aim.x — напрям обертання клавішами (←/→), steps — скільки кроків тримати клавішу.
func _steered_throw(w: Sim, aim: Vector2, star: Vector2i, digital := false, steps := 5) -> void:
	var target_x := (star.x + 0.5) * T
	var star_bottom := (star.y + 1) * T
	var light := w.players[1]
	w.step([ACTION, IDLE])
	var hold := _aim_in(aim.x, aim.y, digital)
	for i in steps:
		w.step([hold, IDLE])
	for i in 10: # клавіші відпущено, X ще тримаємо — приціл залип
		w.step([_aim_in(0.0, 0.0, digital), IDLE])
	w.step([IDLE, IDLE])
	for i in 150:
		var dx := target_x - (light.x + light.w / 2)
		var go := light.vy >= 0.0 or light.bottom() < star_bottom
		var move := clampf(dx / 4.0, -1.0, 1.0) if go else 0.0
		w.step([IDLE, {"move_x": move, "jump": true, "bump": false, "action": false}])
		if light.on_ground:
			break
	for i in 30:
		w.step([IDLE, IDLE])


## Легкий упритул праворуч від важкого в точці cx.
func _side_by_side_at(w: Sim, cx: float) -> Sim:
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	heavy.x = cx - heavy.w / 2
	light.x = heavy.x + heavy.w
	_settle(w)
	return w


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 1.0 else 0.0
	return {"move_x": move, "jump": false, "bump": false, "action": false}


func _walk_both_to(w: Sim, cx: float, ticks: int) -> void:
	for i in ticks:
		w.step([_walk(w.players[0], cx - 6), _walk(w.players[1], cx + 6)])
		if w.completed:
			return


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.level.tiles,
			w.star_taken, w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
