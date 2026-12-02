extends SceneTree
## Камера (GameCamera): чисті функції цілі (центр і зум від героїв, кімнати й екрана),
## меж кімнати й індикатора героя поза кадром.
## Запуск: godot --headless --path . --script res://tests/test_camera.gd

const SCREEN := Vector2(1920, 1080)
const TILE_PX := LevelData.TILE * WorldView.PX_PER_UNIT # 64 px
## Кімната-урок 30 × 14 тайлів і пісочниця 60 × 17.
const LESSON := Vector2(30, 14) * TILE_PX
const SANDBOX := Vector2(60, 17) * TILE_PX
const HEAVY := Vector2(12, 18) * WorldView.PX_PER_UNIT
const LIGHT := Vector2(9, 13) * WorldView.PX_PER_UNIT

var failures := 0


func _init() -> void:
	# 1. Герої поруч — найближчий зум
	var floor_y := 11.0 * TILE_PX
	var near := _boxes(Vector2(10 * TILE_PX, floor_y), Vector2(12 * TILE_PX, floor_y))
	var t := GameCamera.compute_target(near, Vector2.ZERO, LESSON, SCREEN)
	_check(is_equal_approx(t.zoom, GameCamera.ZOOM_MAX), "поруч → зум %.2f = максимум" % t.zoom)
	_check(_inside(near, t.center, t.zoom), "поруч → обидва в кадрі")
	# Один гравець — теж найближчий зум
	var solo := _boxes(Vector2(15 * TILE_PX, floor_y))
	t = GameCamera.compute_target(solo, Vector2.ZERO, LESSON, SCREEN)
	_check(is_equal_approx(t.zoom, GameCamera.ZOOM_MAX), "один герой → максимальний зум")

	# 2. Розходяться — зум зменшується монотонно, до межі ZOOM_MIN
	var prev := INF
	var monotonic := true
	for gap in range(2, 40, 2):
		var b := _boxes(Vector2(5 * TILE_PX, floor_y), Vector2((5 + gap) * TILE_PX, floor_y))
		var z: float = GameCamera.compute_target(b, Vector2.ZERO, SANDBOX, SCREEN).zoom
		monotonic = monotonic and z <= prev + 0.0001
		prev = z
	_check(monotonic, "зум не росте, коли герої розходяться")
	_check(is_equal_approx(prev, GameCamera.ZOOM_MIN), "дуже далеко → зум на межі %.2f" % prev)
	var mid := _boxes(Vector2(6 * TILE_PX, floor_y), Vector2(22 * TILE_PX, floor_y))
	t = GameCamera.compute_target(mid, Vector2.ZERO, LESSON, SCREEN)
	_check(t.zoom < GameCamera.ZOOM_MAX and t.zoom > GameCamera.ZOOM_MIN, "16 тайлів між героями → проміжний зум %.2f" % t.zoom)
	_check(_inside(mid, t.center, t.zoom), "проміжний зум → обидва в кадрі")
	# Поля дотримано: від героїв до краю кадру не менше MARGIN_X (у px екрана)
	var vis := GameCamera.visible_rect(t.center, t.zoom, SCREEN)
	var box := GameCamera.bounds(mid)
	var left_gap: float = (box.position.x - vis.position.x) * t.zoom
	var right_gap: float = (vis.end.x - box.end.x) * t.zoom
	_check(minf(left_gap, right_gap) >= GameCamera.MARGIN_X - 1.0, "поля по боках ≥ MARGIN_X (%.0f, %.0f)" % [left_gap, right_gap])
	# Протилежні кінці кімнати-уроку: обидва в кадрі при межі віддалення
	var ends := _boxes(Vector2(1 * TILE_PX, floor_y), Vector2(28.4 * TILE_PX, floor_y))
	t = GameCamera.compute_target(ends, Vector2.ZERO, LESSON, SCREEN)
	_check(t.zoom <= 1.0 and t.zoom >= GameCamera.ZOOM_MIN, "кінці кімнати → зум не ближчий за базовий масштаб (%.2f)" %
			t.zoom)
	_check(_inside(ends, t.center, t.zoom), "кінці кімнати-уроку → обидва в кадрі")
	# Графова кімната з підвалом (GraphGenerator.MAX_ROWS рядків): при межі віддалення вся по висоті в кадрі, і герої на
	# колосниках (рядок ніг 6) та в підвалі (рядок ніг 18) обидва в кадрі
	var tall_h := float(GraphGenerator.MAX_ROWS) * TILE_PX
	_check(tall_h <= SCREEN.y / GameCamera.ZOOM_MIN, "кімната з підвалом (%d рядків) вміщається в кадр по висоті при зумі %.2f" %
			[GraphGenerator.MAX_ROWS, GameCamera.ZOOM_MIN])
	var tall := Vector2(41, GraphGenerator.MAX_ROWS) * TILE_PX
	var apart := _boxes(Vector2(14 * TILE_PX, 7.0 * TILE_PX), Vector2(20 * TILE_PX, 19.0 * TILE_PX))
	t = GameCamera.compute_target(apart, Vector2.ZERO, tall, SCREEN)
	_check(_inside(apart, t.center, t.zoom), "легкий на колосниках і важкий у підвалі → обидва в кадрі (зум %.2f)" % t.zoom)

	# 3. Поза межею віддалення — індикатор потрібен лише тому, хто поза кадром
	var far := _boxes(Vector2(2 * TILE_PX, floor_y), Vector2(50 * TILE_PX, floor_y))
	t = GameCamera.compute_target(far, Vector2.ZERO, SANDBOX, SCREEN)
	var area := EdgeMarkers.area(SCREEN)
	var m0 := GameCamera.offscreen_marker(far[0].get_center(), t.center, t.zoom, SCREEN, area)
	var m1 := GameCamera.offscreen_marker(far[1].get_center(), t.center, t.zoom, SCREEN, area)
	# Між героями 48 тайлів, а в кадрі при межі 30: камера посередині, обидва поза кадром
	_check(not m0.is_empty() and not m1.is_empty(), "далеко → індикатори для обох")
	for pair in [[m0, far[0]], [m1, far[1]]]:
		var m: Dictionary = pair[0]
		var hero: Rect2 = pair[1]
		if m.is_empty():
			continue
		_check(area.grow(0.5).has_point(m.pos), "індикатор у межах області на екрані")
		_check(signf(m.dir.x) == signf(hero.get_center().x - t.center.x), "стрілка дивиться в бік героя")
		_check(m.distance > 0.0, "відстань до героя за кадром > 0")
	# Один у кадрі, другий далеко: індикатор лише в другого
	var half_far := _boxes(Vector2(20 * TILE_PX, floor_y), Vector2(50 * TILE_PX, floor_y))
	var cam_c := Vector2(22 * TILE_PX, t.center.y)
	_check(GameCamera.offscreen_marker(half_far[0].get_center(), cam_c, 1.0, SCREEN, area).is_empty()
			and not GameCamera.offscreen_marker(half_far[1].get_center(), cam_c, 1.0, SCREEN, area).is_empty(),
			"індикатор лише для того, хто поза кадром")
	# Герої в кадрі — індикатора немає
	t = GameCamera.compute_target(near, Vector2.ZERO, LESSON, SCREEN)
	_check(GameCamera.offscreen_marker(near[1].get_center(), t.center, t.zoom, SCREEN, area).is_empty(),
			"у кадрі → індикатора немає")
	# Герой прямо вгорі поза кадром — стрілка вгору, на верхньому краї області
	var up := GameCamera.offscreen_marker(Vector2(960, -2000), Vector2(960, 540), 1.0, SCREEN, area)
	_check(not up.is_empty() and up.dir.y < -0.99 and is_equal_approx(up.pos.y, area.position.y), "вгорі → стрілка вгору на краю")

	# 4. Межі кімнати: кадр не виходить за кімнату; кімната менша за кадр — по центру
	for z in [GameCamera.ZOOM_MIN, 1.3, GameCamera.ZOOM_MAX]:
		for corner in [Vector2(-500, -500), Vector2(1e5, 1e5), Vector2(0, 1e5)]:
			var c := GameCamera.clamp_center(corner, z, SANDBOX, SCREEN)
			var r := GameCamera.visible_rect(c, z, SCREEN)
			var ok := true
			for a in 2:
				if SANDBOX[a] >= r.size[a]:
					ok = ok and r.position[a] >= -0.01 and r.end[a] <= SANDBOX[a] + 0.01
				else:
					ok = ok and is_equal_approx(c[a], SANDBOX[a] / 2.0)
			_check(ok, "межі кімнати при зумі %.1f, точка %s" % [z, corner])
	# Кімната-урок при зумі 1: 896 px заввишки < 1080 — центруємо по вертикалі
	var c1 := GameCamera.clamp_center(Vector2(0, 0), 1.0, LESSON, SCREEN)
	_check(is_equal_approx(c1.y, LESSON.y / 2.0) and is_equal_approx(c1.x, LESSON.x / 2.0), "кімната-урок при зумі 1 по центру")
	# Герої біля лівої стіни — кадр притиснутий до неї
	var wall := _boxes(Vector2(1 * TILE_PX, floor_y), Vector2(2 * TILE_PX, floor_y))
	t = GameCamera.compute_target(wall, Vector2.ZERO, LESSON, SCREEN)
	vis = GameCamera.visible_rect(t.center, t.zoom, SCREEN)
	_check(is_equal_approx(vis.position.x, 0.0), "біля стіни кадр починається з краю кімнати")

	# 5. Look-ahead зсуває центр у бік руху, але не виштовхує героїв із кадру
	var still: Vector2 = GameCamera.compute_center(solo, Vector2.ZERO, GameCamera.ZOOM_MAX, SCREEN)
	var ahead: Vector2 = GameCamera.compute_center(solo, Vector2(GameCamera.LOOKAHEAD_MAX, 0), GameCamera.ZOOM_MAX, SCREEN)
	_check(ahead.x > still.x, "look-ahead вправо зсуває кадр вправо")
	var wide := _boxes(Vector2(5 * TILE_PX, floor_y), Vector2(17 * TILE_PX, floor_y))
	var z_w := GameCamera.fit_zoom(wide, SCREEN)
	var pushed := GameCamera.compute_center(wide, Vector2(1000, 0), z_w, SCREEN)
	_check(_inside(wide, pushed, z_w), "великий look-ahead не виносить героя з кадру")

	# 6. Плавне стеження: герої розходяться — жоден не виходить із кадру, поки вміщаються;
	# дрібне тремтіння не змушує зум «дихати»
	var cam := GameCamera.new()
	var screen := SCREEN
	var x0 := 14.0 * TILE_PX
	cam.snap(_boxes(Vector2(x0, floor_y), Vector2(x0 + TILE_PX, floor_y)), SANDBOX, screen)
	var all_inside := true
	for frame in 180: # 3 с: легкий тікає вправо швидше за біг (як ривок), важкий — уліво
		var gap := frame * 6.0
		var b := _boxes(Vector2(x0 - gap * 0.3, floor_y), Vector2(x0 + TILE_PX + gap, floor_y))
		cam.follow(b, Vector2(300, 0), SANDBOX, screen, 1.0 / 60.0)
		if GameCamera.fit_zoom(b, screen) >= GameCamera.ZOOM_MIN:
			var r := GameCamera.visible_rect(cam.position, cam.zoom.x, screen)
			all_inside = all_inside and r.encloses(b[0]) and r.encloses(b[1])
	_check(all_inside, "розходяться → обидва в кадрі, поки вміщаються")
	var settle := _boxes(Vector2(x0, floor_y), Vector2(x0 + 14 * TILE_PX, floor_y))
	for frame in 600:
		cam.follow(settle, Vector2.ZERO, SANDBOX, screen, 1.0 / 60.0)
	var z_settled := cam.zoom.x
	var z_lo := INF
	var z_hi := 0.0
	for frame in 240: # легкий тупцює на місці ±0.5 тайла
		var jitter := sin(frame * 0.3) * TILE_PX * 0.5
		var j := _boxes(Vector2(x0, floor_y), Vector2(x0 + 14 * TILE_PX + jitter, floor_y))
		cam.follow(j, Vector2.ZERO, SANDBOX, screen, 1.0 / 60.0)
		z_lo = minf(z_lo, cam.zoom.x)
		z_hi = maxf(z_hi, cam.zoom.x)
	_check(z_hi - z_lo < 0.06, "тупцювання на місці не розгойдує зум (%.3f..%.3f, було %.3f)" % [z_lo, z_hi, z_settled])
	cam.free()

	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Прямокутники героїв: важкий у першій точці, легкий у другій (низ рамки — на підлозі).
func _boxes(heavy_feet: Vector2, light_feet := Vector2.INF) -> Array[Rect2]:
	var out: Array[Rect2] = [Rect2(heavy_feet - Vector2(HEAVY.x / 2, HEAVY.y), HEAVY)]
	if light_feet != Vector2.INF:
		out.append(Rect2(light_feet - Vector2(LIGHT.x / 2, LIGHT.y), LIGHT))
	return out


## Усі прямокутники цілком у кадрі.
func _inside(boxes: Array[Rect2], center: Vector2, z: float) -> bool:
	var vis := GameCamera.visible_rect(center, z, SCREEN)
	for b in boxes:
		if not vis.encloses(b):
			return false
	return true


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", msg)
	else:
		print("  ✓ ", msg)
