extends SceneTree
## Кімната v2 «Провалля» (docs/design/puzzles-v2.md): структура, задуманий розв'язок, хибні шляхи, обходи
## (ривок через канат, удар пузом, легкий на крихкій полиці, висоти з камери без падіння важкого, важкий
## у лазах), відновлення розгойдуванням, детермінізм. Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {}
const TITLE := "room.chasm.title"
const FLOOR := 16       # підлога камери: герої стоять ногами на верху рядка 16
const HIGH := 9         # верх високого ярусу: майданчик, канат, дальній уступ (h 7)
const SHELF := 10       # рядок крихкої полиці = підлога старту (h 6)
const SHELF_X0 := 31    # полиця — колонки 31–32, рівно над піднятим правим краєм дошки
const ROPE_X0 := 10     # канат — колонки 10–21
const ROPE_LEN := 12
const LANDING_X := 26.5 # центр майданчика, куди легкий приземляється з шахти
const LEDGE_X := 22.5   # відкритий край після лазу, звідки починається канат
const ZONE_X := 19.5    # центр зони натягу T (колонки 18–20)
const LOW_EDGE_X := 28.8 # легкий на нижньому (лівому) краї дошки, під шахтою
const DOOR_X := 8       # колонка дверей A між камерою й виходом
## Найвище, куди легкий може дістатися з камери без падіння важкого (піраміда, удар пузом, одиничне
## підкидання дошкою), має бути нижче за високий ярус h 7 із запасом.
const MAX_CHAMBER_REACH := 6.5

var failures := 0


func _init() -> void:
	_test_structure()
	_test_solution()
	_test_light_holds_half()
	_test_light_cracks_shelf()
	_test_heavy_falls_too_early()
	_test_release_midway()
	_test_wrong_drop_from_far_ledge()
	_test_heavy_stays_in_start()
	_test_chamber_reach()
	_test_rope_dash_bypass()
	_test_heavy_high_crawl()
	_test_bump_on_high_tier()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Структура -------------------------------------------------------------

func _test_structure() -> void:
	var i := _room()
	_check(i == Rooms.count() - 1 or i >= 0, "«Провалля» є в Rooms.LIST")
	_check(Rooms.LIST[i].get("rules", "") == "v2", "правила v2")
	var lvl := Rooms.load_room(i)
	_check(lvl.is_v2() and lvl.errors.is_empty(), "розбір без помилок: %s" % [lvl.errors])
	_check(lvl.crate_cells.is_empty() and lvl.rings.is_empty() and lvl.lifts.is_empty(),
			"без ящиків, кілець і ліфтів: ні ящик замість важкого, ні батіг (у v2 лише до кілець)")
	var zones_k := false
	for y in lvl.height:
		for x in lvl.width:
			zones_k = zones_k or lvl.zone_at(x, y) == LevelData.ZONE_THROW
	_check(not zones_k, "немає зони кидка K: канат кидком не підмінити")
	_check(lvl.ropes.size() == 1 and lvl.ropes[0].row == HIGH and lvl.ropes[0].x0 == ROPE_X0
			and lvl.ropes[0].len == ROPE_LEN and lvl.ropes[0].zone == Rect2i(18, FLOOR - 1, 3, 1),
			"канат: рядок %d, колонки 10–21 (%d тайлів, довше за ривок 8), зона T унизу в камері" % [HIGH, ROPE_LEN])
	_check(lvl.fragiles.size() == 1 and lvl.fragiles[0].row == SHELF and lvl.fragiles[0].x0 == SHELF_X0
			and lvl.fragiles[0].len == 2, "одна крихка полиця: рядок 10, колонки 31–32")
	_check(lvl.seesaws.size() == 1, "одна дошка")
	var w := Sim.new(lvl)
	var raised := w.seesaw_edge_span(0, 1 - w.seesaw_down[0])
	_check(w.seesaw_down[0] == 0 and is_equal_approx(raised.x, SHELF_X0 * T) and is_equal_approx(raised.y, (SHELF_X0 + 2) * T),
			"полиця рівно над піднятим правим краєм дошки")
	var fall := (w.seesaw_edge_top(0, 1) - SHELF * T) / T
	_check(is_equal_approx(fall, 5.0), "падіння важкого крізь полицю на піднятий край — %.0f тайлів" % fall)
	_check(lvl.stars.size() == 1 and lvl.stars[0] == Vector2i(8, HIGH - 1), "зірка на дальньому уступі h 7")
	var plate_ok: bool = lvl.plates.size() == 1 and lvl.plates[0].letter == 0 and lvl.plates[0].cell.x < DOOR_X
	var doors_ok: bool = lvl.doors.size() >= 1 and lvl.doors.all(func(d): return d.letter == 0)
	_check(plate_ok and doors_ok, "одна плита a — у зоні виходу, двері A між камерою й виходом")
	_check(lvl.exit_cells.all(func(c: Vector2i) -> bool: return c.x < DOOR_X), "вихід за дверима A")
	_check(w.bell.holder == Sim.BELL_ABSENT, "гирі немає (v2)")
	var closed := true
	for x in lvl.width:
		closed = closed and lvl.solid_at(x, lvl.height - 1) and lvl.solid_at(x, 0)
	for y in lvl.height:
		closed = closed and lvl.solid_at(0, y) and lvl.solid_at(lvl.width - 1, y)
	_check(closed, "низ і краї карти суцільні: прірв-телепортів немає")


# --- Задуманий розв'язок -------------------------------------------------------

func _test_solution() -> void:
	var w := _sim()
	var r: Dictionary = _solve(w)
	_check(r.crawled, "1. легкий лазом заввишки 1 і колодязем спустився в камеру на нижній край дошки")
	_check(r.broke and r.launched, "2. важкий ступив на крихку полицю — вона зламалась, він упав на піднятий край, легкого підкинуло")
	_check(r.peak > 9.5, "   легкий злетів шахтою до h %.1f (високий ярус h 7)" % r.peak)
	_check(r.landed, "3. легкий зрулив на високий майданчик")
	_check(r.at_ledge, "4. легкий пройшов лазом до початку каната")
	_check(r.taut, "5. важкий у зоні T унизу тримає X: канат натягнутий")
	_check(r.star, "6. легкий канатом над прірвою дійшов до зірки")
	_check(r.plate, "7. легкий зістрибнув до виходу й став на плиту a: двері A відчинені")
	_check(w.completed, "8. важкий вийшов з камери, обидва у виході: номер виконано")


## Повний прохід, як гравці. Повертає, які етапи вдалися.
func _solve(w: Sim) -> Dictionary:
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var r := {}
	# Легкий: праворуч лазом, колодязем униз, ліворуч у камеру на нижній край
	_go(w, light, 42.5 * T, 600)
	_go(w, light, LOW_EDGE_X * T, 900)
	r.crawled = absf(light.bottom() - FLOOR * T) < 0.5 and light.x + light.w / 2 < 30 * T
	# Важкий іде ліворуч на полицю; легкий тримає стрибок і рулить на майданчик
	var peak := 1e9
	r.broke = false
	r.launched = false
	for i in 300:
		var hin := {"move_x": -1.0 if heavy.bottom() <= SHELF * T + 0.1 else 0.0}
		var lin := {"jump": not light.on_ground}
		if light.bottom() < HIGH * T - 2.0:
			lin.move_x = -1.0
		w.step([hin, lin])
		peak = minf(peak, light.bottom())
		r.broke = r.broke or w.events.any(func(e): return e.type == "fragile_break")
		r.launched = r.launched or w.events.any(func(e): return e.type == "seesaw" and e.target == Sim.LIGHT)
		if i > 30 and light.on_ground and heavy.on_ground:
			break
	r.peak = (FLOOR * T - peak) / T
	r.landed = absf(light.bottom() - HIGH * T) < 0.5 and light.x < 28 * T
	_go(w, light, LEDGE_X * T, 300)
	r.at_ledge = absf(light.bottom() - HIGH * T) < 0.5 and absf(light.x + light.w / 2 - LEDGE_X * T) < 1.0
	# Важкий під брилою до зони T і береться за трос
	_go(w, heavy, ZONE_X * T, 600)
	var hold := {"action": true}
	w.step([hold, IDLE])
	r.taut = w.rope_taut[0]
	# Легкий канатом до зірки
	for i in 400:
		w.step([hold, {"move_x": -1.0}])
		if light.x + light.w / 2 < 8.5 * T and light.on_ground and light.on_rope == -1:
			break
	r.star = w.star_taken[0]
	# Легкий зістрибує ліворуч до виходу й стає на плиту; важкий іде до виходу
	_go(w, light, 4.5 * T, 400)
	r.plate = w.letter_pressed(0)
	_go(w, heavy, 1.5 * T, 900)
	_go(w, light, 2.5 * T, 300)
	_settle(w, 10)
	return r


# --- Хибні шляхи ----------------------------------------------------------------

## Перша думка: у камеру з T пролазить лише легкий, тож тримати канат йому. Наполовину — канат провислий.
func _test_light_holds_half() -> void:
	var w := _sim()
	var light := w.players[Sim.LIGHT]
	_go(w, light, 42.5 * T, 600)
	_go(w, light, ZONE_X * T, 900)
	_check(w.can_grip(light), "легкий дійшов лазом до зони T у камері")
	_run(w, 5, [IDLE, {"action": true}])
	_check(light.grip_rope == 0 and w.rope_tension[0] == 1.0 and not w.rope_taut[0],
			"легкий тримає X у T: натяг лише 1, канат провислий (хибний вибір героя видно одразу)")


## Легкий на тріщинах: полиця тріскає, але тримає — «це полиця для легкого». Навіть стрибок з-під стелі.
func _test_light_cracks_shelf() -> void:
	var w := _sim()
	var light := w.players[Sim.LIGHT]
	_go(w, light, 31.8 * T, 400)
	_check(w.fragile_cracked[0] and not w.fragile_broken[0] and absf(light.bottom() - SHELF * T) < 0.5,
			"легкий став на полицю: тріщини, але тримає")
	for i in 40:
		w.step([IDLE, {"jump": i < 20}])
	_check(not w.fragile_broken[0] and absf(light.bottom() - SHELF * T) < 0.5, "стрибок легкого на полицю її не ламає")


## Важкий провалився, коли легкий ще нагорі: легкого не підкинуло, важкий у камері на нижньому правому краї.
## Не глухий кут: легкий спускається лазом, і вдвох розгойдуються в ритм, поки легкий не долетить до майданчика.
func _test_heavy_falls_too_early() -> void:
	var w := _sim()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var launched := false
	for i in 120:
		w.step([{"move_x": -1.0 if heavy.bottom() <= SHELF * T + 0.1 else 0.0}, IDLE])
		launched = launched or w.events.any(func(e): return e.type == "seesaw" and e.target != -1)
	_check(w.fragile_broken[0] and not launched and heavy.bottom() > SHELF * T + 2 * T,
			"важкий провалився без легкого на краї: нікого не підкинуло, важкий у камері")
	_check(w.seesaw_down[0] == 1, "дошка перекинулась: тепер піднятий лівий край (під шахтою)")
	_go(w, light, 42.5 * T, 600)
	_go(w, light, 34.0 * T, 600)
	var res: Dictionary = _swing(w, 3000)
	_check(res.landed, "розгойдування вдвох у ритм: легкий долітає до майданчика (h %.1f, %d підкидань легкого)"
			% [res.best, res.tosses])


## Важкий відпустив X посеред переходу: легкий падає в камеру до нього (видно, не глухий кут).
func _test_release_midway() -> void:
	var w := _staged_rope()
	var light := w.players[Sim.LIGHT]
	var hold := {"action": true}
	for i in 400:
		w.step([hold, {"move_x": -1.0}])
		if light.x < 15 * T:
			break
	_check(light.on_rope == 0, "легкий посеред каната")
	_run(w, 120, [IDLE, IDLE])
	_check(absf(light.bottom() - FLOOR * T) < 0.5 and light.x > DOOR_X * T and not w.star_taken[0],
			"важкий відпустив — легкий упав у камеру, зірки немає; назад — розгойдуванням")


## Легкий з дальнього уступу стрибнув праворуч, у камеру, а не до виходу: плиту не натиснути.
func _test_wrong_drop_from_far_ledge() -> void:
	var w := _staged_rope()
	var light := w.players[Sim.LIGHT]
	var hold := {"action": true}
	for i in 400:
		w.step([hold, {"move_x": -1.0}])
		if light.x + light.w / 2 < 8.5 * T and light.on_ground and light.on_rope == -1:
			break
	_check(w.star_taken[0], "легкий на дальньому уступі взяв зірку")
	for i in 30:
		w.step([IDLE, {"move_x": 1.0}])
	_run(w, 120)
	_check(light.x > DOOR_X * T and absf(light.bottom() - FLOOR * T) < 0.5 and not w.letter_pressed(0),
			"стрибнув праворуч (канат провис) — у камері, двері A зачинені")


# --- Обходи ---------------------------------------------------------------------

## Важкий не вибереться зі старту інакше, ніж крізь полицю: лаз праворуч заввишки 1.
func _test_heavy_stays_in_start() -> void:
	var w := _sim()
	var heavy := w.players[Sim.HEAVY]
	_place(w.players[Sim.LIGHT], 32.5 * T, SHELF * T) # не підставляє голову
	_settle(w, 5)
	for i in 400:
		w.step([{"move_x": 1.0, "jump": i % 40 < 15}, IDLE])
	_check(heavy.x + heavy.w < 39 * T + 0.5 and absf(heavy.bottom() - SHELF * T) < 0.5,
			"важкий не пролазить у лаз заввишки 1 праворуч від старту")


## Без падіння важкого крізь полицю легкий з камери не дістає високого ярусу (h 7). Перебір: стрибок,
## піраміда (і в стрибку важкого в будь-який момент), удар пузом із землі й з голови, одиничне підкидання
## дошкою (важкий стрибає на піднятий край з підлоги й з голови легкого) — у всіх точках камери.
## Ривок висоти не додає, тож досить піку.
func _test_chamber_reach() -> void:
	var best := 0.0
	var how := ""
	var xs: Array = []
	for k in range(2, 70): # зона виходу (1–7) і вся камера (9–34)
		xs.append(k * 0.5)
	for cx: float in xs:
		for kind in ["jump", "pyramid", "bump", "bump_head"]:
			for dir in [-1.0, 1.0]:
				var ts: Array = range(0, 31, 2) if kind == "pyramid" else [0]
				for t: int in ts:
					var h: float = _reach_try(cx, kind, dir, t)
					if h > best:
						best = h
						how = "%s x=%.1f dir=%d t=%d" % [kind, cx, dir, t]
	for h_from in ["floor", "on_light"]:
		for t in range(0, 31, 2):
			var h: float = _seesaw_try(h_from, t)
			if h > best:
				best = h
				how = "дошка: важкий з %s, t=%d" % [h_from, t]
	_check(best < MAX_CHAMBER_REACH, "з камери чи зони виходу без падіння важкого легкий найвище h %.2f < %.1f (%s)" % [best, MAX_CHAMBER_REACH, how])


## Пік легкого (тайли над підлогою камери) в одній спробі.
func _reach_try(cx: float, kind: String, dir: float, t: int) -> float:
	var w := _sim()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var ground := _ground(w, cx)
	if is_nan(ground):
		return 0.0
	match kind:
		"jump":
			_place(heavy, 20.5 * T if cx > 25.0 else 33.5 * T, FLOOR * T)
			_place(light, cx * T, ground)
		"pyramid":
			_place(heavy, cx * T, ground)
			_place(light, cx * T, ground - heavy.h - 1.0)
		"bump":
			_place(heavy, cx * T, ground)
			heavy.facing = int(dir)
			_place(light, cx * T + dir * (heavy.w / 2 + light.w / 2 + 1.0), ground)
		"bump_head":
			_place(heavy, cx * T, ground)
			heavy.facing = int(dir)
			_place(light, cx * T, ground - heavy.h - 1.0)
	if _blocked(w, heavy) or _blocked(w, light):
		return 0.0
	_settle(w, 8)
	var top := light.bottom()
	for i in 150:
		var hin := {}
		var lin := {"move_x": dir, "jump": true}
		match kind:
			"jump":
				lin.jump = i < 30
			"pyramid":
				lin.jump = i < 30
				hin.jump = i >= t and i < t + 20
				lin.jump = i >= t + 2 and i < t + 32
			"bump":
				hin.bump = i == 0
			"bump_head":
				hin.bump = i == 0
		w.step([hin, lin])
		top = minf(top, light.bottom())
	return (FLOOR * T - top) / T


## Одиничне підкидання: легкий на нижньому лівому краї, важкий стрибає на піднятий правий з підлоги
## праворуч чи з голови легкого, що стоїть на підлозі; легкий стрибає в ритм на кроці t після поштовху.
func _seesaw_try(h_from: String, t: int) -> float:
	var w := _sim()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(light, LOW_EDGE_X * T, FLOOR * T)
	if h_from == "floor":
		_place(heavy, 33.6 * T, FLOOR * T)
	else:
		# Важкий на голові напарника-«сходинки» неможливий без двох легких — беремо найвище: важкий
		# падає з висоти голови легкого (0.8 тайла) плюс свій стрибок
		_place(heavy, 33.6 * T, FLOOR * T - 13.0)
		heavy.on_ground = true
	_settle(w, 6)
	var flip := -1
	var top := light.bottom()
	for i in 200:
		var hin := {"move_x": -1.0 if flip == -1 and heavy.x > 31.2 * T else 0.0, "jump": flip == -1 and i < 18}
		var lin := {"jump": flip >= 0 and i >= flip + t}
		w.step([hin, lin])
		if flip == -1 and w.events.any(func(e): return e.type == "seesaw" and e.target == Sim.LIGHT):
			flip = i
		top = minf(top, light.bottom())
	return (FLOOR * T - top) / T


## Канат не обійти ривком: з відкритого краю після лазу легкий розганяється (лазом), стрибає з будь-якої
## точки краю й робить ривок у будь-який крок польоту — до дальнього уступу й зірки не долітає (канат провислий).
func _test_rope_dash_bypass() -> void:
	var found := ""
	var best_x := 99.0
	for jump_x in [23.2, 22.8, 22.4, 22.0, 21.6, 21.2]:
		for dash_at in range(-1, 45, 2):
			var w := _sim()
			var light := w.players[Sim.LIGHT]
			_place(w.players[Sim.HEAVY], 33.5 * T, FLOOR * T)
			_place(light, LANDING_X * T, HIGH * T)
			_settle(w, 5)
			var air := -1
			var jumped := false
			for i in 200:
				var lin := {"move_x": -1.0}
				if not jumped and light.x <= jump_x * T and light.on_ground:
					jumped = true
					air = 0
				lin.jump = jumped and (air < 30)
				if air >= 0:
					lin.dash = air == dash_at
					air += 1
				w.step([IDLE, lin])
				if light.on_ground and light.bottom() > HIGH * T + 1.0:
					break
			best_x = minf(best_x, light.x / T)
			if (w.star_taken[0] or _on_far_ledge(light)) and found == "":
				found = "стрибок з x=%.1f, ривок на кроці %d" % [jump_x, dash_at]
	_check(found == "", "ривок через прірву 12 тайлів не долітає %s" % ("" if found == "" else "(обхід: %s)" % found))


## Важкий, розгойданий дошкою до майданчика (9+ циклів), далі не пройде: лаз заввишки 1.
func _test_heavy_high_crawl() -> void:
	var w := _sim()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, LANDING_X * T, HIGH * T)
	_settle(w, 5)
	for i in 300:
		w.step([{"move_x": -1.0, "jump": i % 30 < 10}, IDLE])
	_check(heavy.x > 25 * T and absf(heavy.bottom() - HIGH * T) < 0.5, "важкий на майданчику в лаз до каната не пролазить")


## Удар пузом замість каната: важкий на майданчику б'є легкого ліворуч у лаз — стеля лазу гасить політ,
## до дальнього уступу легкий не долітає навіть з ривком.
func _test_bump_on_high_tier() -> void:
	var found := ""
	var launches := 0
	for hx in [27.3, 26.8]:
		for dash_at in range(-1, 50, 3):
			var w := _sim()
			var heavy := w.players[Sim.HEAVY]
			var light := w.players[Sim.LIGHT]
			_place(heavy, hx * T, HIGH * T)
			heavy.facing = -1
			_place(light, hx * T - heavy.w / 2 - light.w / 2 - 1.0, HIGH * T)
			_settle(w, 5)
			w.step([{"bump": true, "move_x": -0.05}, IDLE])
			if light.launched:
				launches += 1
			for i in 200:
				w.step([IDLE, {"move_x": -1.0, "jump": true, "dash": i == dash_at}])
				if _on_far_ledge(light) or w.star_taken[0]:
					break
			if (w.star_taken[0] or _on_far_ledge(light)) and found == "":
				found = "важкий x=%.1f, ривок %d" % [hx, dash_at]
	_check(launches > 0, "удар пузом з майданчика запускає легкого (%d спроб)" % launches)
	_check(found == "", "удар пузом з майданчика не перекидає легкого через прірву %s" % found)


# --- Детермінізм ----------------------------------------------------------------

func _test_determinism() -> void:
	var a := _sim()
	var b := _sim()
	_solve(a)
	_solve(b)
	_check(a.completed and _snapshot(a) == _snapshot(b), "детермінізм задуманого розв'язку")
	var script := func(t: int) -> Array:
		return [{"move_x": -1.0 if (t / 70) % 3 != 2 else 1.0, "jump": t % 53 < 6, "bump": t % 97 < 2,
				"action": t % 300 > 200},
				{"move_x": 1.0 if (t / 120) % 2 == 0 else -1.0, "jump": t % 29 < 9, "dash": t % 41 == 0,
				"action": t % 500 < 40}]
	var c := _sim()
	var d := _sim()
	for t in 2000:
		c.step(script.call(t))
		d.step(script.call(t))
	_check(_snapshot(c) == _snapshot(d), "детермінізм випадкового прогону в кімнаті")


# --- Допоміжне ------------------------------------------------------------------

## Легкий стоїть на дальньому уступі (за прірвою, на висоті каната).
func _on_far_ledge(p: Sim.Player) -> bool:
	return p.on_ground and p.x < ROPE_X0 * T and absf(p.bottom() - HIGH * T) < 0.5


func _room() -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == TITLE:
			return i
	return -1


func _sim() -> Sim:
	var w := Sim.new(Rooms.load_room(_room()))
	_settle(w, 5)
	return w


## Стан перед переходом: полицю зламано, важкий у зоні T, легкий на відкритому краї після лазу.
func _staged_rope() -> Sim:
	var w := _sim()
	w.fragile_broken[0] = true
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, ZONE_X * T, FLOOR * T)
	_place(light, LEDGE_X * T, HIGH * T)
	_settle(w, 5)
	w.step([{"action": true}, IDLE])
	return w


## Розгойдування вдвох: легкий застрибує на піднятий край, далі кожен тисне стрибок, щойно відкрите вікно
## ритму; легкий рулить на майданчик, коли летить вище за нього.
func _swing(w: Sim, ticks: int) -> Dictionary:
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var tosses := 0
	var best := 1e9
	var started := false
	for i in ticks:
		var hin := {"jump": w.seesaw_window[heavy.id] or (not heavy.on_ground and heavy.vy < 0.0)}
		var lin := {"jump": w.seesaw_window[light.id] or (not light.on_ground and light.vy < 0.0)}
		if not started:
			# Легкий стрибає над важким і приземляється на піднятий лівий край — дошка перекидається
			var lc := light.x + light.w / 2
			lin.move_x = clampf((LOW_EDGE_X * T - lc) / 6.0, -1.0, 1.0)
			lin.jump = light.on_ground or light.vy < 0.0
			# Важкий — на нижньому правому краї
			hin.move_x = clampf((32.0 * T - (heavy.x + heavy.w / 2)) / 6.0, -1.0, 1.0)
		elif not light.on_ground and light.bottom() < HIGH * T - 2.0:
			lin.move_x = -1.0
		w.step([hin, lin])
		best = minf(best, light.bottom())
		for e in w.events:
			if e.type == "seesaw":
				started = true
				if e.target == light.id:
					tosses += 1
		if light.on_ground and absf(light.bottom() - HIGH * T) < 0.5 and light.x < 28 * T:
			return {"landed": true, "best": (FLOOR * T - best) / T, "tosses": tosses}
	return {"landed": false, "best": (FLOOR * T - best) / T, "tosses": tosses}


## Підлога під точкою (верх найвищої твердої клітинки під камерою на рядку FLOOR чи край дошки), NAN — стіна.
func _ground(w: Sim, cx: float) -> float:
	var col := floori(cx)
	if w.level.solid_at(col, FLOOR - 1):
		return NAN
	for i in w.level.seesaws.size():
		for side in 2:
			var e := w.seesaw_edge_span(i, side)
			if cx * T > e.x and cx * T < e.y:
				return w.seesaw_edge_top(i, side)
	if col >= 28 and col <= 32:
		return NAN # опора дошки
	return FLOOR * T


func _blocked(w: Sim, p: Sim.Body) -> bool:
	for y in range(floori(p.y / T), floori((p.y + p.h - 0.01) / T) + 1):
		for x in range(floori(p.x / T), floori((p.x + p.w - 0.01) / T) + 1):
			if w.level.solid_at(x, y):
				return true
	return false


## Герой іде до cx; уперся чи попереду яма — підстрибує (у польоті тримає стрибок).
func _go(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		var dx := cx - (p.x + p.w / 2)
		var mv := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
		var stuck := absf(p.moved_x) < 0.05 and absf(dx) > 4.0
		inp[p.id] = {"move_x": mv, "jump": (p.on_ground and stuck) or (not p.on_ground and p.vy < 0.0)}
		if p.id == Sim.LIGHT and w.players[Sim.HEAVY].grip_rope != -1:
			inp[Sim.HEAVY] = {"action": true}
		w.step(inp)
		if absf(dx) < 0.5 and p.on_ground and absf(p.vx) < 1.0:
			break
	_settle(w, 5)


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


func _run(w: Sim, n: int, inputs: Array = [IDLE, IDLE]) -> void:
	for i in n:
		w.step(inputs)


## Ставить тіло центром у cx ногами на bottom.
func _place(p: Sim.Body, cx: float, bottom: float) -> void:
	p.x = cx - p.w / 2
	p.y = bottom - p.h - 0.5
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.level.tiles, w.star_taken,
			w.completed, w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
