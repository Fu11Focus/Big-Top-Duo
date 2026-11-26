extends SceneTree
## Ривок у повітрі легкого (RB, design/abilities.md): лише легкий, лише в повітрі, один за стрибок,
## 4 тайли строго горизонтально (на підйомі — після миті завмирання), стіна зупиняє, афіш не рве, підправляє політ після удару й кидка.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false,
		"dash": false}
const FLOOR := 12 * T # верх підлоги в рівнях нижче

var failures := 0


func _init() -> void:
	_test_light_only()
	_test_not_on_ground()
	_test_distance_and_height()
	_test_freeze()
	_test_faster_than_run()
	_test_direction()
	_test_once_per_jump()
	_test_restore_floor()
	_test_restore_partner()
	_test_restore_seesaw()
	_test_restore_bell()
	_test_wall_stops()
	_test_poster_not_torn()
	_test_after_bump()
	_test_after_throw()
	_test_not_when_held()
	_test_not_when_pulled()
	_test_falling_keeps_fall()
	_test_falling_no_freeze()
	_test_dash_go_event()
	_test_freeze_wall()
	_test_freeze_bump()
	_test_freeze_no_grab()
	_test_air_partner_restores()
	_test_recoil_breaks_dash()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога (верх на 12 тайлах), стовп у колонці 26 (рядки 9..11), афіша в колонці 20 (рядки 7..11),
## зона кидка в колонках 6..8.
func _flat() -> Sim:
	return Sim.new(LevelData.parse([
		"##############################",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#............................#",
		"#...................P........#",
		"#...................P........#",
		"#...................P.....#..#",
		"#...................P.....#..#",
		"#.1.2.KKK...........P.....#..#",
		"##############################",
		"##############################",
	]))


## Дошка в колонках 6..10 (опора 8).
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
		"#.1...SSSSS.....2......#",
		"########################",
		"########################",
	]))


# --- Тести ---------------------------------------------------------------

func _test_light_only() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 12 * T)
	_put(w, light, 4 * T)
	# Обидва стрибають і на 10-му кроці тиснуть ривок
	var heavy_x := 0.0
	for i in 12:
		var inp := _in(0.0, true, i == 10)
		w.step([inp, inp])
		if i == 9:
			heavy_x = heavy.x
	_check(not w.events.any(func(e): return e.type == "dash" and e.id == heavy.id) and absf(heavy.x - heavy_x) < 0.01,
			"важкий у повітрі: RB нічого не робить (резерв)")
	_check(light.dashing() and light.dash_ready == false, "легкий у повітрі: RB — ривок")


func _test_not_on_ground() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 12 * T)
	var x0 := light.x
	w.step([IDLE, _in(0.0, false, true)])
	_check(_event(w, "dash").is_empty() and not light.dashing(), "на землі RB нічого не робить")
	_settle(w, 10)
	_check(absf(light.x - x0) < 0.01 and light.dash_ready, "стоїть на місці, ривок і далі доступний")
	# Стоячи на голові важкого — теж опора
	var heavy := w.players[0]
	_put(w, heavy, 16 * T)
	_on_head(w, light, heavy)
	w.step([IDLE, _in(0.0, false, true)])
	_check(_event(w, "dash").is_empty() and light.standing_on == heavy.id, "на голові напарника RB нічого не робить")


func _test_distance_and_height() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 8 * T)
	light.facing = 1
	# Стрибок з місця до верхньої точки (останній крок підйому), там ривок
	w.step([IDLE, _in(0.0, true)])
	while light.vy < -12.0: # біля піку тримаючи стрибок швидкість росте на ≈11.5 за крок
		w.step([IDLE, _in(0.0, true)])
	_check(light.vy < 0.0, "ривок починається ще на підйомі (vy %.1f)" % light.vy)
	var x0 := light.x
	var bottom0 := light.bottom()
	var min_bottom := INF
	var max_bottom := -INF
	var started := false
	for i in Sim.DASH_FREEZE_STEPS + Sim.DASH_STEPS:
		w.step([IDLE, _in(0.0, true, i == 0)])
		started = started or not _event(w, "dash").is_empty()
		min_bottom = minf(min_bottom, light.bottom())
		max_bottom = maxf(max_bottom, light.bottom())
	var dist := (light.x - x0) / T
	_check(started and absf(dist - Sim.DASH_DIST / T) < 0.05, "ривок зсуває на %.2f тайла (4)" % dist)
	_check(absf(min_bottom - bottom0) < 0.01 and absf(max_bottom - bottom0) < 0.01,
			"під час ривка висота незмінна (ноги %.2f..%.2f, старт %.2f)" % [min_bottom, max_bottom, bottom0])
	# Після ривка — звичайне падіння, швидкість гасне до бігової
	w.step([IDLE, _in(0.0, true)])
	_check(not light.dashing() and absf(light.vx) <= float(Sim.BODIES[Sim.LIGHT].run_speed) + 0.01 and light.vy > 0.0,
			"після ривка падає, горизонталь не більша за бігову (%.0f)" % light.vx)
	# Ривок під час підйому висоти не додає: верхня точка не вища за точку ривка
	w = _flat()
	light = w.players[1]
	_put(w, light, 8 * T)
	var peak := INF
	var dash_bottom := 0.0
	for i in 90:
		w.step([IDLE, _in(0.0, true, i == 4)])
		if i == 4:
			dash_bottom = light.bottom()
		peak = minf(peak, light.bottom())
	_check(absf(peak - dash_bottom) < 0.01, "ривок під час підйому зупиняє підйом (вище не злітає)")


## Мить завмирання: перші DASH_FREEZE_STEPS кроків легкий стоїть у повітрі на місці (і на підйомі не
## злітає вище), стік у цей час не кермує; одразу після — ривкова швидкість.
func _test_freeze() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 8 * T)
	light.facing = 1
	for i in 5:
		w.step([IDLE, _in(0.0, true)])
	_check(light.vy < 0.0 and not light.on_ground, "легкий на підйомі (vy %.0f)" % light.vy)
	var x0 := light.x
	var y0 := light.y
	var still := true
	for i in Sim.DASH_FREEZE_STEPS:
		# Стік тягне назад — у завмиранні це нічого не змінює
		w.step([IDLE, _in(-1.0 if i > 0 else 0.0, true, i == 0)])
		still = still and light.dash_frozen() and light.dashing() and absf(light.x - x0) < 0.01 \
				and absf(light.y - y0) < 0.01 and light.vx == 0.0
	_check(still, "%d кроки завмирання: стоїть у повітрі на місці" % Sim.DASH_FREEZE_STEPS)
	w.step([IDLE, _in(0.0, true)])
	_check(not light.dash_frozen() and light.dashing() and light.dash_dir == 1
			and absf(light.vx - Sim.DASH_SPEED) < 0.01 and light.x > x0 + 1.0,
			"після завмирання — ривок уперед зі швидкістю %.0f" % light.vx)


## Ривок явно швидший за біг легкого (≈3.3 раза: 349 проти 106 од./с).
func _test_faster_than_run() -> void:
	var run := float(Sim.BODIES[Sim.LIGHT].run_speed)
	_check(Sim.DASH_SPEED >= 3.0 * run, "ривок %.0f од./с — у %.1f раза швидше за біг (%.0f)" % [
			Sim.DASH_SPEED, Sim.DASH_SPEED / run, run])


func _test_direction() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 12 * T)
	light.facing = 1
	for i in 6 + Sim.DASH_FREEZE_STEPS: # після завмирання вже летить
		w.step([IDLE, _in(0.0, true, i == 5)])
	_check(light.dash_dir == 1 and light.vx > 0.0, "без стіка — туди, куди дивиться")
	w = _flat()
	light = w.players[1]
	_put(w, light, 12 * T)
	light.facing = 1
	for i in 6 + Sim.DASH_FREEZE_STEPS:
		w.step([IDLE, _in(-1.0 if i == 5 else 0.0, true, i == 5)])
	_check(light.dash_dir == -1 and light.vx < 0.0 and light.facing == -1, "стік ← — ривок ліворуч, хоч дивився праворуч")


func _test_once_per_jump() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 6 * T)
	var dashes := 0
	var in_air := true
	for i in 80:
		# Другий раз — під час ривка, третій — одразу після, ще в повітрі
		var press := i == 5 or i == 9 or i == 7 + Sim.DASH_FREEZE_STEPS + Sim.DASH_STEPS
		if press:
			in_air = in_air and not light.on_ground
		w.step([IDLE, _in(0.0, true, press)])
		dashes += w.events.filter(func(e): return e.type == "dash").size()
	_check(in_air and dashes == 1, "один ривок за стрибок (спрацювало %d)" % dashes)


func _test_restore_floor() -> void:
	var w := _flat()
	var light := w.players[1]
	_put(w, light, 6 * T)
	_jump_dash(w, light)
	_settle(w)
	_check(light.on_ground and light.dash_ready, "приземлився на підлогу — ривок відновився")
	_check(_jump_dash(w, light), "з підлоги — знову ривок")


func _test_restore_partner() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 12 * T)
	_put(w, light, 6 * T)
	_jump_dash(w, light)
	_hang(light, heavy.x + (heavy.w - light.w) / 2, heavy.y - light.h - 4.0)
	_settle(w, 10)
	_check(light.standing_on == heavy.id and light.dash_ready, "приземлився на голову напарника — ривок відновився")
	_check(_jump_dash(w, light), "з голови напарника — знову ривок")


func _test_restore_seesaw() -> void:
	var w := _board()
	var light := w.players[1]
	_settle(w)
	# Піднятий край — правий (на старті лівий унизу); з малої висоти не перекидає, просто стаєш
	var span := w.seesaw_edge_span(0, 1)
	_jump_dash(w, light)
	_hang(light, (span.x + span.y) / 2 - light.w / 2, w.seesaw_edge_top(0, 1) - light.h - 2.0)
	light.dash_ready = false
	_settle(w, 10)
	_check(light.on_ground and absf(light.bottom() - w.seesaw_edge_top(0, 1)) < 0.01 and light.dash_ready,
			"приземлився на дошку — ривок відновився")
	_check(_jump_dash(w, light), "з дошки — знову ривок")


func _test_restore_bell() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 10 * T)
	heavy.facing = 1
	w.step([_ability(), IDLE])
	_settle(w)
	_check(w.bell.holder == -1, "важкий поклав гирю")
	_put(w, light, 4 * T)
	_jump_dash(w, light)
	_hang(light, w.bell.x + (w.bell.w - light.w) / 2, w.bell.y - light.h - 4.0)
	light.dash_ready = false
	_settle(w, 10)
	_check(light.on_ground and absf(light.bottom() - w.bell.y) < 0.01 and light.dash_ready,
			"приземлився на гирю — ривок відновився")
	_check(_jump_dash(w, light), "з гирі — знову ривок")


func _test_wall_stops() -> void:
	var w := _flat()
	var light := w.players[1]
	var wall_x := 26 * T
	_put(w, light, wall_x - T)
	light.facing = 1
	var stopped := false
	for i in 30:
		w.step([IDLE, _in(0.0, true, i == 5)])
		if i > 5 and absf(light.x + light.w - wall_x) < 0.01:
			stopped = true
		if i > 5 and stopped and not light.dashing():
			break
	_check(stopped and absf(light.x + light.w - wall_x) < 0.01, "ривок у стіну: зупинився впритул")
	_check(not light.dashing(), "стіна обриває ривок")
	var y := light.y
	w.step([IDLE, _in(0.0, true)])
	w.step([IDLE, _in(0.0, true)])
	_check(light.y > y, "після стіни падає")


func _test_poster_not_torn() -> void:
	var w := _flat()
	var light := w.players[1]
	var poster_x := 20 * T
	_put(w, light, poster_x - T)
	light.facing = 1
	for i in 30:
		w.step([IDLE, _in(0.0, true, i == 5)])
	_check(w.level.poster_at(20, 11) and w.level.poster_at(20, 10), "ривок афішу не рве")
	_check(light.x + light.w <= poster_x + 0.01, "легкий зупинився перед афішею")
	# Запущений ударом пузом легкий робить ривок перед афішею — і вже не рве її
	w = _flat()
	var heavy := w.players[0]
	light = w.players[1]
	_put(w, light, poster_x - 5 * T)
	_put(w, heavy, light.x - heavy.w / 2 - 1.0)
	heavy.facing = 1
	var dashed := false
	for i in 90:
		var lin := _in(0.0, true, light.launched and light.x + light.w > poster_x - 3 * T)
		w.step([_in(0.0, false, false, i == 0), lin])
		dashed = dashed or not _event(w, "dash").is_empty()
	_check(dashed and w.level.poster_at(20, 7) and w.level.poster_at(20, 9) and w.level.poster_at(20, 11),
			"після удару пузом ривок вимикає розрив афіш")


func _test_after_bump() -> void:
	# Без ривка: де приземлиться легкий після удару пузом (тримає стрибок, не кермує)
	var base := _bump_flight(-1, 0.0)
	var back := _bump_flight(12, -1.0)
	_check(back.dashed and back.launched_after == false, "ривок після удару пузом: політ стає звичайним")
	_check(back.vx_dash < 0.0 and absf(back.vx_dash + Sim.DASH_SPEED) < 0.01, "під час ривка — ривкова швидкість назад")
	_check(back.land_x < base.land_x - 3 * T,
			"ривок назад підправляє політ: приземлився на %.1f тайла ближче" % ((base.land_x - back.land_x) / T))
	var fwd := _bump_flight(30, 1.0)
	_check(fwd.dashed and fwd.land_x != base.land_x, "ривок уперед після удару змінює точку приземлення (%.1f → %.1f тайла)" % [
			base.land_x / T, fwd.land_x / T])


func _test_after_throw() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 7 * T + 8)
	_on_head(w, light, heavy)
	heavy.facing = 1
	w.step([_in(0.0, false, false, false, true), IDLE])
	_check(light.held_by == heavy.id, "важкий схопив легкого")
	w.step([_in(0.0, false, false, false, true), _in(0.0, false, true)])
	_check(_event(w, "dash").is_empty() and light.held_by == heavy.id, "у руках важкого ривка немає")
	for i in 3:
		w.step([_in(0.0, false, false, false, true), IDLE])
	w.step([IDLE, IDLE]) # відпустив X — кидок
	_check(light.launched, "легкого кинули")
	for i in 10:
		w.step([IDLE, IDLE])
	var vy_before := light.vy
	w.step([IDLE, _in(-1.0, false, true)])
	var dashed := not _event(w, "dash").is_empty()
	for i in Sim.DASH_FREEZE_STEPS: # завмирання, далі — політ
		w.step([IDLE, IDLE])
	_check(dashed and not light.launched and light.vx < 0.0 and light.vy == 0.0,
			"ривок після кидка: летить назад, підйом обірвано (до ривка vy %.0f)" % vy_before)


func _test_not_when_held() -> void:
	# Окремо від кидка: легкий у руках і тисне RB кілька разів — нічого, і після вирватися теж без «запізнілого» ривка
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 7 * T + 8)
	_on_head(w, light, heavy)
	heavy.facing = 1
	w.step([_in(0.0, false, false, false, true), IDLE])
	var any := false
	for i in 10:
		w.step([_in(0.0, false, false, false, true), _in(0.0, false, i % 2 == 0)])
		any = any or not _event(w, "dash").is_empty()
	_check(not any and light.held_by == heavy.id, "у руках важкого RB нічого не робить")


func _test_not_when_pulled() -> void:
	# Батіг легкого тягне інших, тож сам легкий у такому польоті не буває; але правило перевіряємо
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 6 * T)
	_put(w, light, 10 * T)
	w._start_pull(heavy, light)
	w.step([IDLE, _in(0.0, false, true)])
	_check(light.pulled() and _event(w, "dash").is_empty(), "у польоті від батога ривка немає")


## Ривок на спуску (варіант «б»): падіння не гаситься — висота й швидкість падіння як без ривка,
## змінюється лише горизонталь.
func _test_falling_keeps_fall() -> void:
	var runs: Array[Dictionary] = []
	for with_dash in [false, true]:
		var w := _flat()
		var light := w.players[1]
		_put(w, light, 6 * T)
		light.facing = 1
		w.step([IDLE, _in(0.0, true)])
		while light.vy < 60.0: # повний стрибок, і вже помітно падає
			w.step([IDLE, _in(0.0, light.vy < 0.0)])
		var x0 := light.x
		var dashed := false
		for i in Sim.DASH_FREEZE_STEPS + 4:
			w.step([IDLE, _in(0.0, false, with_dash and i == 0)])
			dashed = dashed or not _event(w, "dash").is_empty()
		runs.append({"dashed": dashed, "dashing": light.dashing(), "vy": light.vy, "bottom": light.bottom(),
				"dx": (light.x - x0) / T})
	_check(runs[1].dashed and runs[1].dashing, "ривок на спуску спрацював")
	_check(absf(runs[1].vy - runs[0].vy) < 0.01 and absf(runs[1].bottom - runs[0].bottom) < 0.01,
			"ривок на спуску не скидає падіння (vy %.0f проти %.0f без ривка)" % [runs[1].vy, runs[0].vy])
	_check(runs[1].dx > runs[0].dx + 1.0, "ривок на спуску штовхає вбік (%.1f проти %.1f тайла)" % [runs[1].dx, runs[0].dx])


## Ривок на спуску біля самої землі: завмирання немає, уже в першому кроці легкий зсувається вбік
## і встигає пролетіти до приземлення (раніше за 3 кроки завмирання падав на землю без зсуву).
func _test_falling_no_freeze() -> void:
	var w := _flat()
	var light := w.players[1]
	_hang(light, 8 * T, FLOOR - light.h - 6.0) # пів тайла над підлогою
	light.vy = 150.0 # падає
	light.facing = 1
	var x0 := light.x
	w.step([IDLE, _in(0.0, false, true)])
	var first_dx := light.x - x0
	_check(not _event(w, "dash").is_empty() and light.dash_fall and not light.dash_frozen(),
			"ривок на спуску почався без завмирання")
	_check(absf(first_dx - Sim.DASH_SPEED * Sim.STEP) < 0.01,
			"уже в першому кроці зсув на %.1f од. (ривкова швидкість)" % first_dx)
	var frozen := false
	for i in 10:
		if light.on_ground:
			break
		w.step([IDLE, IDLE])
		frozen = frozen or light.dash_frozen()
	_check(light.on_ground and not frozen and light.x - x0 >= 2.0 * Sim.DASH_SPEED * Sim.STEP - 0.01,
			"до приземлення пролетів %.1f од. вбік, жодного кроку завмирання" % (light.x - x0))


## Подія dash_go (легкий рушає: поштовх камери, вібрація, риски) — через DASH_FREEZE_STEPS кроків
## після dash на підйомі й у тому самому кроці на спуску.
func _test_dash_go_event() -> void:
	for falling in [false, true]:
		var w := _flat()
		var light := w.players[1]
		_hang(light, 8 * T, 5 * T)
		light.vy = 80.0 if falling else -200.0
		light.facing = 1
		var dash_at := -1
		var go_at := -1
		var go := {}
		for i in 20:
			w.step([IDLE, _in(0.0, not falling, i == 0)])
			if dash_at == -1 and not _event(w, "dash").is_empty():
				dash_at = i
			if go_at == -1 and not _event(w, "dash_go").is_empty():
				go_at = i
				go = _event(w, "dash_go")
		var expect := 0 if falling else Sim.DASH_FREEZE_STEPS
		_check(dash_at == 0 and go_at - dash_at == expect and go.get("id", -1) == light.id and go.get("dir", 0) == 1,
				"%s: dash на кроці %d, dash_go на кроці %d (очікували +%d)" % [
				"на спуску" if falling else "на підйомі", dash_at, go_at, expect])


## Стіна впритул на підйомі: завмирання стіна не обриває (у ньому легкий і так стоїть), перший крок
## польоту впирається в стіну (dash_go усе одно приходить), і на наступному кроці ривок обривається.
func _test_freeze_wall() -> void:
	var w := _flat()
	var light := w.players[1]
	var wall_x := 26 * T
	_hang(light, wall_x - light.w, 9 * T + 1.0) # навпроти стовпа (рядки 9..11)
	light.vy = -150.0
	light.facing = 1
	var frozen := 0
	var go_at := -1
	var end_at := -1
	for i in 12:
		w.step([IDLE, _in(0.0, true, i == 0)])
		if light.dash_frozen():
			frozen += 1
		if go_at == -1 and not _event(w, "dash_go").is_empty():
			go_at = i
		if end_at == -1 and i > 0 and light.dash_left == 0:
			end_at = i
	_check(frozen == Sim.DASH_FREEZE_STEPS and go_at == Sim.DASH_FREEZE_STEPS,
			"біля стіни завмирання повне (%d кроки), dash_go на кроці %d" % [frozen, go_at])
	_check(end_at == go_at + 1 and absf(light.x + light.w - wall_x) < 0.01,
			"ривок у стіну обірвався через крок після старту польоту (крок %d), легкий упритул" % end_at)


## Удар пузом посеред завмирання: ривок обривається, легкий летить від удару, dash_go не приходить.
func _test_freeze_bump() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 12 * T)
	heavy.facing = 1
	_hang(light, heavy.x + heavy.w + 2.0, heavy.y)
	light.facing = -1
	w.step([IDLE, _in(0.0, false, true)])
	_check(light.dash_frozen(), "легкий завмер перед ривком")
	w.step([_in(0.0, false, false, true), IDLE])
	var hit := w.events.any(func(e): return e.type == "bump" and e.target == light.id)
	var went := false
	for i in Sim.DASH_FREEZE_STEPS + 2:
		w.step([IDLE, IDLE])
		went = went or not _event(w, "dash_go").is_empty()
	_check(hit and light.dash_left == 0 and light.launched and light.vx > 0.0 and not went,
			"удар пузом обірвав завмирання: летить від удару (vx %.0f), без dash_go" % light.vx)


## Підхопити легкого в завмиранні важкий не може: хапає лише з опори (земля чи власна голова), а легкий
## висить у повітрі. Ривок триває далі.
func _test_freeze_no_grab() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 7 * T + 8) # у зоні кидка
	heavy.facing = 1
	_hang(light, heavy.x + (heavy.w - light.w) / 2, heavy.y - light.h - 1.0)
	w.step([IDLE, _in(0.0, false, true)])
	_check(light.dash_frozen(), "легкий завмер над головою важкого")
	w.step([_in(0.0, false, false, false, true), IDLE])
	_check(light.held_by == -1 and light.dashing(), "важкий тисне X — легкого в завмиранні не підхопити")
	var went := false
	for i in Sim.DASH_FREEZE_STEPS:
		w.step([_in(0.0, false, false, false, true), IDLE])
		went = went or not _event(w, "dash_go").is_empty()
	_check(went and light.held_by == -1, "після завмирання легкий рушає ривком")


## Стрибок з голови напарника, що летить: голова — теж опора, ривок відновлюється і після поштовху в повітрі.
func _test_air_partner_restores() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, heavy, 12 * T)
	_put(w, light, 6 * T)
	_jump_dash(w, light) # ривок витрачено
	_check(not light.dash_ready, "після ривка — до опори нового немає")
	# Важкий стрибає; легкий опиняється в нього на голові, поки той летить угору
	w.step([_in(0.0, true), IDLE])
	_hang(light, heavy.x + (heavy.w - light.w) / 2, heavy.y - light.h - 0.5)
	light.dash_ready = false
	var landed := false
	for i in 3:
		w.step([_in(0.0, true), IDLE])
		landed = landed or (light.standing_on == heavy.id and not heavy.on_ground)
	_check(landed and light.dash_ready, "на голові важкого в повітрі ривок відновився")
	# Поштовх з голови в повітрі, далі ривок
	var dashed := false
	for i in 10:
		w.step([IDLE, _in(0.0, i < 6, i == 8)])
		dashed = dashed or w.events.any(func(e): return e.type == "dash" and e.id == light.id)
	_check(dashed, "після стрибка з голови напарника в повітрі — ривок є")


## Важкий відштовхнувся з голови легкого, що летить ривком: ривок обривається, легкого відкидає вниз.
func _test_recoil_breaks_dash() -> void:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_hang(light, 8 * T, 5 * T)
	light.facing = 1
	w.step([IDLE, _in(0.0, false, true)])
	_check(light.dashing(), "легкий у повітрі пішов у ривок")
	_hang(heavy, light.x + (light.w - heavy.w) / 2, light.y - heavy.h - 0.5)
	heavy.vx = light.vx # летить разом із легким, щоб опинитися в нього на голові
	for i in 3:
		if heavy.standing_on == light.id:
			break
		w.step([IDLE, IDLE])
	_check(heavy.standing_on == light.id and light.dashing(), "важкий опинився на голові легкого посеред ривка")
	w.step([_in(0.0, true), IDLE])
	_check(not light.dashing() and light.dash_left == 0 and light.vy > 0.0,
			"поштовх з голови обірвав ривок, легкого відкинуло вниз (vy %.0f)" % light.vy)
	_check(absf(light.vx) <= float(w.body_of(light).run_speed) + 0.01, "після обриву швидкість не більша за бігову")


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if sin(t / 9.0) > 0 else -1.0, "jump": t % 50 < 12, "bump": t % 70 == 3},
				{"move_x": 1.0 if sin(t / 5.0) > 0 else -1.0, "jump": t % 30 < 12, "dash": t % 30 == 14}]
	var a := _run(script, 900)
	var b := _run(script, 900)
	_check(a[1] > 0, "у сценарії були ривки (%d)" % a[1])
	_check(a[0] == b[0], "детермінізм із ривками")


# --- Допоміжне -----------------------------------------------------------

func _in(mx := 0.0, jump := false, dash := false, bump := false, action := false) -> Dictionary:
	return {"move_x": mx, "move_y": 0.0, "jump": jump, "bump": bump, "action": action, "ability": false,
			"dash": dash}


func _ability() -> Dictionary:
	var d := IDLE.duplicate()
	d.ability = true
	return d


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить героя центром у точку cx на підлогу під ним.
func _put(w: Sim, p: Sim.Player, cx: float) -> void:
	p.x = cx - p.w / 2
	p.vx = 0.0
	p.prev_x = p.x
	_settle(w)


## Підвішує героя в точці (лівий край x, верх y). Телепорт обриває ривок, якщо він ще триває.
func _hang(p: Sim.Player, x: float, y: float) -> void:
	p.dash_left = 0
	p.x = x
	p.y = y
	p.prev_x = x
	p.prev_y = y
	p.vx = 0.0
	p.vy = 0.0
	p.on_ground = false
	p.standing_on = -1
	p.air_top_y = y


func _on_head(w: Sim, rider: Sim.Player, base: Sim.Player) -> void:
	_hang(rider, base.x + (base.w - rider.w) / 2, base.y - rider.h - 1.0)
	_settle(w, 10)


## Стрибок і ривок біля верхньої точки. true — ривок спрацював.
func _jump_dash(w: Sim, p: Sim.Player) -> bool:
	var inp := [IDLE, IDLE]
	var dashed := false
	for i in 12:
		inp[p.id] = _in(0.0, i < 8, i == 10)
		w.step(inp)
		dashed = dashed or w.events.any(func(e): return e.type == "dash" and e.id == p.id)
	return dashed


## Удар пузом з землі вправо; легкий тримає стрибок, на кроці dash_at після запуску тисне ривок зі стіком dir.
func _bump_flight(dash_at: int, dir: float) -> Dictionary:
	var w := _flat()
	var heavy := w.players[0]
	var light := w.players[1]
	_put(w, light, 5 * T)
	_put(w, heavy, light.x - heavy.w / 2 - 1.0)
	heavy.facing = 1
	var out := {"dashed": false, "launched_after": true, "vx_dash": 0.0, "land_x": 0.0}
	var k := -1
	for i in 200:
		var press := dash_at >= 0 and k == dash_at
		w.step([_in(0.0, false, false, i == 0), _in(dir if press else 0.0, k >= 0, press)])
		if light.launched and k == -1:
			k = 0
		elif k >= 0:
			k += 1
		if press and not _event(w, "dash").is_empty():
			out.dashed = true
			out.launched_after = light.launched
		if dash_at >= 0 and k == dash_at + Sim.DASH_FREEZE_STEPS + 1: # перший крок польоту після завмирання
			out.vx_dash = light.vx
		if k > 1 and light.on_ground:
			out.land_x = light.x + light.w / 2
			break
	return out


func _run(inputs_fn: Callable, ticks: int) -> Array:
	var w := Sim.new(LevelData.test_level())
	var dashes := 0
	for t in ticks:
		w.step(inputs_fn.call(t))
		dashes += w.events.filter(func(e): return e.type == "dash").size()
	return [var_to_str(w.players.map(func(p): return p.to_array())), dashes]


func _event(w: Sim, type: String) -> Dictionary:
	for e in w.events:
		if e.type == type:
			return e
	return {}


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
