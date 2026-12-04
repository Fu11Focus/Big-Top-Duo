extends SceneTree
## Зависання з батогом: легкий цілиться в повітрі — падає повільно (Sim.WHIP_AIM_FALL_MAX) не довше
## за Sim.WHIP_AIM_HANG_MAX кроків за політ; підйом не підсилюється, на землі нічого не змінюється.
## Зависання — пауза дуги: ні дальності, ні висоти воно не додає, зокрема разом із ривком
## (перебір моментів зависання проти таблиці досяжності tests/test_reach.gd).
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const FLOOR := 20 * T # верх підлоги в _room()

## Межі з таблиці досяжності (tests/test_reach.gd EXPECT): найкраще без зависання.
const LIGHT_LEDGE := 3        # light.ledge
const LIGHT_GAP_RUN := 4      # light.gap_run
const DASH_GAP_RUN := 8       # dash.gap_run
const DASH_LEDGE_GAP := 8     # dash.ledge_gap (за прірвою уступ 1)
## Кільце над головою в стрибку: скільки різних моментів відпускання Y (кроків) мають влучати.
const RING_WINDOW_MIN := 20

var failures := 0


func _init() -> void:
	_test_slow_fall()
	_test_rise_unchanged()
	_test_hang_limit()
	_test_budget_shared()
	_test_budget_refill()
	_test_ground_unchanged()
	_test_ring_in_jump()
	_test_no_extra_gap()
	_test_no_extra_ledge()
	_test_no_extra_dash_gap()
	_test_no_extra_drop()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Тести ---------------------------------------------------------------

## Падає з висоти, затиснув Y: швидкість падіння не більша за WHIP_AIM_FALL_MAX, рух убік гасне.
func _test_slow_fall() -> void:
	var w := _room([])
	var light := w.players[1]
	_lift(light, 15 * T, 60.0)
	light.vx = 100.0
	var y0 := light.y
	var max_vy := 0.0
	for i in 30:
		w.step([IDLE, {"ability": true}])
		max_vy = maxf(max_vy, light.vy)
	_check(light.whip_hanging, "цілиться в повітрі — висить")
	_check(max_vy <= Sim.WHIP_AIM_FALL_MAX + 0.001, "падіння під час прицілу не швидше за %.0f (було %.1f)" % [Sim.WHIP_AIM_FALL_MAX, max_vy])
	_check(light.y - y0 <= Sim.WHIP_AIM_FALL_MAX * 30 * Sim.STEP + 0.5, "за пів секунди зависання опустився ледь-ледь (%.1f од.)" % (light.y - y0))
	_check(absf(light.vx) < 0.001, "рух убік під час зависання згас")
	# Для порівняння: без прицілу за той самий час падає на повній швидкості
	var w2 := _room([])
	var l2 := w2.players[1]
	_lift(l2, 15 * T, 60.0)
	for i in 30:
		w2.step([IDLE, IDLE])
	_check(l2.vy > 300.0, "без прицілу падає швидко (%.0f)" % l2.vy)


## Підйом стрибка з прицілом іде так само, як без нього: вертикальна швидкість збігається крок у крок.
func _test_rise_unchanged() -> void:
	var a := _room([])
	var b := _room([])
	var la := a.players[1]
	var lb := b.players[1]
	var same := true
	var rising := 0
	for i in 40:
		var jump := i < 30
		a.step([IDLE, {"jump": jump, "ability": i >= 2}])
		b.step([IDLE, {"jump": jump}])
		if lb.vy < 0.0:
			rising += 1
			if absf(la.vy - lb.vy) > 0.001 or absf(la.y - lb.y) > 0.001:
				same = false
	_check(same and rising > 10, "підйом із прицілом не швидший і не вищий (кроків підйому %d)" % rising)


## Довше за WHIP_AIM_HANG_MAX не висить: далі звичайне падіння з тією швидкістю, з якою почав висіти.
func _test_hang_limit() -> void:
	var w := _room([])
	var light := w.players[1]
	_lift(light, 17 * T, 0.0)
	for i in 12: # трохи падає без прицілу — набирає швидкість
		w.step([IDLE, IDLE])
	var v0 := light.vy
	var hung := 0
	for i in Sim.WHIP_AIM_HANG_MAX + 20:
		w.step([IDLE, {"ability": true}])
		if light.whip_hanging:
			hung += 1
		if i == Sim.WHIP_AIM_HANG_MAX:
			_check(light.vy >= v0 - 0.001, "після зависання падає зі швидкістю, з якою почав висіти (%.0f ≥ %.0f)" % [light.vy, v0])
	_check(hung == Sim.WHIP_AIM_HANG_MAX, "висить рівно %d кроків (%d)" % [Sim.WHIP_AIM_HANG_MAX, hung])
	_check(not light.whip_hanging and light.whip_aiming, "запас вичерпано — ще цілиться, але вже не висить")
	_check(light.vy > Sim.WHIP_AIM_FALL_MAX * 3.0, "запас вичерпано — падає швидко (%.0f)" % light.vy)


## Запас спільний на весь політ: кілька прицілів поспіль разом висять не довше за WHIP_AIM_HANG_MAX.
## Відпустив Y — швидкість падіння повертається.
func _test_budget_shared() -> void:
	var w := _room([])
	var light := w.players[1]
	_lift(light, 17 * T, 0.0)
	for i in 12:
		w.step([IDLE, IDLE])
	var v0 := light.vy
	var hung := 0
	var restored := true
	for i in 200:
		var hold := i % 20 < 14 # тримає 14 кроків, 6 — відпущено
		w.step([IDLE, {"ability": hold}])
		if light.whip_hanging:
			hung += 1
		if i == 14 and light.vy < v0 - 0.001:
			restored = false
		if light.on_ground:
			break
	_check(restored, "відпустив Y — падає з тією ж швидкістю, що й до зависання")
	_check(hung == Sim.WHIP_AIM_HANG_MAX, "кілька прицілів за політ висять разом %d кроків (%d)" % [Sim.WHIP_AIM_HANG_MAX, hung])


## Запас поновлюється на опорі й коли батіг зачепив кільце.
func _test_budget_refill() -> void:
	var w := _room([])
	var light := w.players[1]
	_lift(light, 17 * T, 0.0)
	for i in 60:
		w.step([IDLE, {"ability": true}])
	_check(light.whip_hang_left == 0, "запас витрачено")
	for i in 120:
		w.step([IDLE, IDLE])
	_check(light.on_ground and light.whip_hang_left == Sim.WHIP_AIM_HANG_MAX, "на підлозі запас поновився")
	# Кільце: витратив запас у повітрі, зачепив кільце — запас знову повний
	var r := _room([Vector2i(10, 12)])
	var l2 := r.players[1]
	_lift(l2, 6 * T, 0.0)
	l2.x = 10.5 * T - l2.w / 2
	var hit := false
	for i in 80:
		r.step([IDLE, {"move_y": -1.0, "ability": i < Sim.WHIP_AIM_HANG_MAX + 2}])
		if l2.ring_pull != -1:
			hit = true
			break
	_check(hit and l2.whip_hang_left == Sim.WHIP_AIM_HANG_MAX, "зачепив кільце — запас зависання знову повний")


## На землі приціл нічого не змінює у вертикалі: стоїть, не висить, запас не витрачається.
func _test_ground_unchanged() -> void:
	var w := _room([])
	var light := w.players[1]
	var y0 := light.y
	for i in 80:
		w.step([IDLE, {"ability": true, "move_y": -1.0}])
	_check(light.on_ground and absf(light.y - y0) < 0.001, "на землі приціл не зрушує легкого")
	_check(not light.whip_hanging and light.whip_hang_left == Sim.WHIP_AIM_HANG_MAX, "на землі не висить і запас не витрачає")


## Кільце над головою, досяжне лише біля верхньої точки стрибка. Сценарій з геймпада: стрибок (A),
## великий палець переходить на Y (A відпущено), стік угору, тримає й відпускає. З зависанням влучає
## за широкого вікна моменту відпускання; без зависання (запас обнулено вручну) вікно вузьке.
func _test_ring_in_jump() -> void:
	var best_hang := 0
	var best_plain := 0
	for press in range(6, 26):
		best_hang = maxi(best_hang, _ring_window(press, true))
		best_plain = maxi(best_plain, _ring_window(press, false))
	print("  кільце в стрибку: вікно відпускання з зависанням %d кроків, без нього %d" % [best_hang, best_plain])
	_check(best_hang >= RING_WINDOW_MIN, "кільце в стрибку досяжне з запасом: вікно %d ≥ %d кроків" % [best_hang, RING_WINDOW_MIN])
	_check(best_hang >= best_plain + 10, "зависання помітно розширює вікно (%d проти %d)" % [best_hang, best_plain])


## Скільки різних тривалостей утримання Y влучають у кільце, якщо Y натиснуто на кроці press стрибка.
func _ring_window(press: int, hang: bool) -> int:
	var n := 0
	for hold in range(Sim.WHIP_TAP_STEPS, 70):
		if _ring_try(press, hold, hang):
			n += 1
	return n


func _ring_try(press: int, hold: int, hang: bool) -> bool:
	var w := _room([RING_CELL])
	var light := w.players[1]
	light.x = (RING_CELL.x + 0.5) * T - light.w / 2 + 3.0 # трохи збоку від осі кільця
	_settle(w)
	for i in press + hold + 2:
		var inp := {"jump": i < press, "move_y": -1.0, "ability": i >= press and i < press + hold}
		if not hang:
			light.whip_hang_left = 0
		w.step([IDLE, inp])
		if light.ring_pull != -1:
			return true
	return false

## Кільце для _test_ring_in_jump: центр на 6.5 тайла над підлогою — з землі (4 тайли дальності від
## центру легкого) не дістати, у стрибку (3.4 тайла) — лише біля верхньої точки.
const RING_CELL := Vector2i(12, 13)


## Прірва з розбігу: зависання в будь-який момент польоту на будь-який час не перелітає ширшої прірви,
## ніж найкраща без нього (light.gap_run).
func _test_no_extra_gap() -> void:
	var ok := _gap_with_hang(LIGHT_GAP_RUN, -1, -1, -1)
	var over := false
	for k in range(0, 36, 3):
		for d: int in [2, 6, 12, 25, Sim.WHIP_AIM_HANG_MAX]:
			if _gap_with_hang(LIGHT_GAP_RUN + 1, k, d, -1):
				over = true
				print("    обхід: прірва %d, зависання з кроку %d на %d" % [LIGHT_GAP_RUN + 1, k, d])
	_check(ok, "без зависання прірва %d перелітається (контроль)" % LIGHT_GAP_RUN)
	_check(not over, "зависання не перелітає прірви %d" % (LIGHT_GAP_RUN + 1))


## Уступ: зависання не дає стати на уступ вищий за light.ledge.
func _test_no_extra_ledge() -> void:
	var over := false
	for k in range(0, 36, 2):
		for d: int in [2, 6, 12, Sim.WHIP_AIM_HANG_MAX]:
			if _ledge_with_hang(LIGHT_LEDGE + 1, k, d):
				over = true
				print("    обхід: уступ %d, зависання з кроку %d на %d" % [LIGHT_LEDGE + 1, k, d])
	_check(_ledge_with_hang(LIGHT_LEDGE, -1, 0), "без зависання уступ %d береться (контроль)" % LIGHT_LEDGE)
	_check(not over, "зависання не дає взяти уступ %d" % (LIGHT_LEDGE + 1))


## Стрибок + зависання + ривок: не далі за найкращий стрибок із ривком (dash.gap_run, dash.ledge_gap).
func _test_no_extra_dash_gap() -> void:
	var over := false
	for k in range(0, 36, 4):
		for d: int in [3, 10, 25, Sim.WHIP_AIM_HANG_MAX]:
			for after: int in [0, 4, 10]:
				if _gap_with_hang(DASH_GAP_RUN + 1, k, d, after):
					over = true
					print("    обхід: прірва %d, зависання з кроку %d на %d, ривок через %d" % [DASH_GAP_RUN + 1, k, d, after])
				if _gap_with_hang(DASH_LEDGE_GAP + 1, k, d, after, 1):
					over = true
					print("    обхід: прірва %d з уступом 1, зависання з кроку %d на %d, ривок через %d" % [DASH_LEDGE_GAP + 1, k, d, after])
	_check(not over, "зависання з ривком не перелітає прірви %d (і %d з уступом)" % [DASH_GAP_RUN + 1, DASH_LEDGE_GAP + 1])


## Довгий спуск: зі стрибка з помосту 8 тайлів униз зависання (зокрема на швидкому падінні, де воно
## найбільше гасить швидкість) не відносить далі, ніж найкращий стрибок без нього, і з ривком теж.
func _test_no_extra_drop() -> void:
	var plain := _drop_dist(-1, 0, -1)
	var plain_dash := plain
	for after: int in range(0, 40, 2):
		plain_dash = maxf(plain_dash, _drop_dist(0, 0, after))
	var best := 0.0
	var best_dash := 0.0
	for k in range(0, 50, 4):
		for d: int in [2, 5, 12, 25, Sim.WHIP_AIM_HANG_MAX]:
			best = maxf(best, _drop_dist(k, d, -1))
			for after: int in [0, 3, 8]:
				best_dash = maxf(best_dash, _drop_dist(k, d, after))
	print("  спуск 8 тайлів, x приземлення: без зависання %.2f, з ним %.2f; з ривком %.2f, з зависанням і ривком %.2f" % [
			plain / T, best / T, plain_dash / T, best_dash / T])
	_check(best <= plain + 0.01, "зависання не подовжує стрибок униз")
	_check(best_dash <= plain_dash + 0.01, "зависання з ривком не подовжує стрибок униз")


## Легкий з розбігу стрибає з краю помосту заввишки 8 тайлів, на кроці польоту k тримає Y d кроків,
## через after кроків після того — ривок (-1 — без). Найдальше x лівого краю на підлозі, од.
func _drop_dist(k: int, d: int, after: int) -> float:
	const H := 8
	var best := 0.0
	for off in range(-8, 9, 4):
		var g := _grid()
		_fill(g, 1, WALL - 1, F - H, F - 1, "#")
		var w := _make(g)
		var p := w.players[1]
		_place(w.players[0], 6 * T, FLOOR_Y - H * T)
		_place(p, 12 * T, FLOOR_Y - H * T)
		_settle(w)
		var jumping := false
		var air_k := -1
		for i in 400:
			if not jumping and p.x + p.w >= WALL * T + off:
				jumping = true
			var y := k >= 0 and air_k >= k and air_k < k + d
			var dash := after >= 0 and air_k == k + d + after
			w.step([_in(), {"move_x": 1.0, "jump": jumping, "ability": y, "dash": dash}])
			if air_k == -1 and not p.on_ground:
				air_k = 0
			elif air_k >= 0:
				air_k += 1
				if p.on_ground:
					if absf(p.bottom() - FLOOR_Y) < 0.01:
						best = maxf(best, p.x)
					break
	return best


## Детермінізм: однакові входи з прицілами в повітрі — однаковий стан.
func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "jump": t % 61 < 6},
				{"move_x": 1.0 if (t / 35) % 2 == 0 else -0.6, "move_y": -1.0 if (t / 40) % 2 == 0 else 0.5,
				"jump": t % 47 < 9, "ability": t % 47 >= 7 and t % 47 < 7 + (t / 47) % 30,
				"dash": t % 89 == 20}]
	var a := _room([RING_CELL, Vector2i(20, 14)])
	var b := _room([RING_CELL, Vector2i(20, 14)])
	var hung := 0
	for t in 1500:
		a.step(script.call(t))
		b.step(script.call(t))
		if a.players[1].whip_hanging:
			hung += 1
	_check(_snapshot(a) == _snapshot(b) and hung > 0, "детермінізм зависання з батогом (кроків зависання %d)" % hung)


# --- Перебір досяжності (карти як у tests/test_reach.gd) ------------------

const COLS := 80
const AIR := 24
const F := AIR + 1
const FLOOR_Y := F * T
const WALL := 40


## Легкий з розбігу стрибає через прірву n (за нею уступ h). На кроці польоту k затискає Y на d кроків
## (k = -1 — без зависання), через after кроків після відпускання робить ривок (-1 — без ривка).
## Перебір точки відштовхування. true — став на тому боці.
func _gap_with_hang(n: int, k: int, d: int, after: int, h := 0) -> bool:
	for off in range(-16, 17, 4):
		var g := _grid()
		_fill(g, WALL, WALL + n - 1, F, F + 1, ".")
		if h > 0:
			_fill(g, WALL + n, COLS - 2, F - h, F - 1, "#")
		var w := _make(g)
		var p := w.players[1]
		_place(w.players[0], 6 * T, FLOOR_Y)
		_place(p, 12 * T, FLOOR_Y)
		_settle(w)
		var jumping := false
		var air_k := -1
		for i in 400:
			if not jumping and p.x + p.w >= WALL * T + off:
				jumping = true
			var y := air_k >= k and air_k < k + d and k >= 0
			var dash := after >= 0 and air_k == k + d + after
			w.step([_in(), {"move_x": 1.0, "jump": jumping, "ability": y, "move_y": 0.0, "dash": dash}])
			if air_k == -1 and not p.on_ground:
				air_k = 0
			elif air_k >= 0:
				air_k += 1
				if p.on_ground:
					if absf(p.bottom() - (FLOOR_Y - h * T)) < 0.01 and p.x > (WALL + n) * T:
						return true
					break
			if p.y > FLOOR_Y + T:
				break
	return false


## Легкий притиснутий до стіни уступу h, стрибає (тримає стрибок і вправо), на кроці k затискає Y на d.
func _ledge_with_hang(h: int, k: int, d: int) -> bool:
	var g := _grid()
	_fill(g, WALL, COLS - 2, F - h, F - 1, "#")
	var w := _make(g)
	var p := w.players[1]
	_place(w.players[0], 6 * T, FLOOR_Y)
	_place(p, WALL * T - 0.01 - p.w, FLOOR_Y)
	_settle(w)
	for i in 150:
		var y := k >= 0 and i >= k and i < k + d
		w.step([_in(), {"move_x": 1.0, "jump": true, "ability": y}])
		if p.on_ground and absf(p.bottom() - (FLOOR_Y - h * T)) < 0.01:
			return true
	return false


func _grid() -> Array[String]:
	var g: Array[String] = []
	g.append("#".repeat(COLS))
	for r in AIR:
		g.append("#" + ".".repeat(COLS - 2) + "#")
	g.append("#".repeat(COLS))
	g.append("#".repeat(COLS))
	return g


func _fill(g: Array[String], x0: int, x1: int, y0: int, y1: int, ch: String) -> void:
	for y in range(y0, y1 + 1):
		g[y] = g[y].substr(0, x0) + ch.repeat(x1 - x0 + 1) + g[y].substr(x1 + 1)


func _make(g: Array[String]) -> Sim:
	g[F - 1] = g[F - 1].substr(0, 3) + "1" + g[F - 1].substr(4)
	g[F - 1] = g[F - 1].substr(0, 5) + "2" + g[F - 1].substr(6)
	return Sim.new(LevelData.parse(PackedStringArray(g)))


func _place(p: Sim.Player, x: float, bottom: float) -> void:
	p.x = x
	p.y = bottom - p.h
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


func _in() -> Dictionary:
	return IDLE


# --- Допоміжне -----------------------------------------------------------

## Кімната 30×22: підлога на рядку 20, кільця в заданих клітинках.
func _room(rings: Array) -> Sim:
	var rows: Array[String] = []
	rows.append("#".repeat(30))
	for r in 19:
		rows.append("#" + ".".repeat(28) + "#")
	rows.append("#".repeat(30))
	rows.append("#".repeat(30))
	rows[19] = "#.1.2" + ".".repeat(24) + "#"
	for c: Vector2i in rings:
		rows[c.y] = rows[c.y].substr(0, c.x) + "@" + rows[c.y].substr(c.x + 1)
	var w := Sim.new(LevelData.parse(PackedStringArray(rows)))
	_settle(w)
	return w


## Ставить легкого в повітря: ноги на висоті up над підлогою, по центру x=10 тайлів, швидкість vy.
func _lift(p: Sim.Player, up: float, vy: float) -> void:
	_place(p, 10 * T, FLOOR - up)
	p.vy = vy


func _settle(w: Sim, n := 20) -> void:
	for i in n:
		w.step([IDLE, IDLE])


func _snapshot(w: Sim) -> Array:
	return w.players.map(func(p: Sim.Player) -> Array: return p.to_array())


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		failures += 1
		printerr("  ✗ " + label)
