extends SceneTree
## Удар пузом: важкий відкидає легкого, той дістає далекі уступи й розриває афіші.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "jump": false, "bump": false}
const BUMP := {"move_x": 0.0, "jump": false, "bump": true}
const RIGHT := {"move_x": 1.0, "jump": false, "bump": false}
const LEFT := {"move_x": -1.0, "jump": false, "bump": false}

var failures := 0


func _init() -> void:
	_test_bump_flings_light_far()
	_test_bump_needs_reach_and_facing()
	_test_only_heavy_bumps()
	_test_bump_from_head()
	_test_cooldown()
	_test_far_ledge_only_with_bump()
	_test_posters()
	_test_determinism_with_bumps()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

func _flat() -> Sim:
	return Sim.new(LevelData.parse([
		"##################################################",
		"#................................................#",
		"#................................................#",
		"#................................................#",
		"#................................................#",
		"#................................................#",
		"#................................................#",
		"#..1.......2.....................................#",
		"##################################################",
	]))


## Прірва 7 тайлів (колонки 11..17), за нею уступ на 2 тайли вище.
func _gap_level() -> Sim:
	return Sim.new(LevelData.parse([
		"########################################",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#.................######################",
		"#.1.2.............######################",
		"###########.......######################",
	]))


# --- Тести ---------------------------------------------------------------

func _test_bump_flings_light_far() -> void:
	var w := _side_by_side(_flat())
	var light := w.players[1]
	var x0 := light.x
	var ground := light.bottom()
	w.step([BUMP, IDLE])
	_check(w.events.any(func(e): return e.type == "bump" and e.target == 1), "удар генерує подію bump з ціллю")
	_check(light.launched and light.vy < 0.0, "легкий злітає після удару")
	var min_bottom := ground
	for i in 120:
		w.step([IDLE, IDLE])
		min_bottom = minf(min_bottom, light.bottom())
		if light.on_ground:
			break
	var dist := light.x - x0
	_check(dist > 9 * T, "легкий пролітає 9+ тайлів по рівному (%.1f тайла)" % (dist / T))
	_check(ground - min_bottom > 2.5 * T, "легкий злітає на 2.5+ тайла (%.1f)" % ((ground - min_bottom) / T))
	_check(light.on_ground and not light.launched, "після приземлення політ закінчується")


func _test_bump_needs_reach_and_facing() -> void:
	# Легкий далеко — удар у повітря
	var w := _flat()
	_settle(w)
	w.step([BUMP, IDLE])
	_check(w.events.any(func(e): return e.type == "bump" and e.target == -1), "удар повз: подія без цілі")
	_check(not w.players[1].launched, "легкий за 8 тайлів не злітає")

	# Легкий позаду — теж повз
	w = _side_by_side(_flat())
	for i in 3:
		w.step([LEFT, IDLE])
	w.step([BUMP, IDLE])
	_check(not w.players[1].launched, "удар лише в бік, куди дивиться важкий")


func _test_only_heavy_bumps() -> void:
	var w := _side_by_side(_flat())
	var heavy := w.players[0]
	w.step([IDLE, BUMP])
	_check(not heavy.launched and heavy.on_ground, "легкий не може вдарити пузом")
	_check(not w.events.any(func(e): return e.type == "bump"), "натискання легкого не дає події bump")


func _test_bump_from_head() -> void:
	var w := _flat()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	light.x = heavy.x + 1
	light.y = heavy.y - 20
	for i in 30:
		w.step([IDLE, IDLE])
	var ground := heavy.bottom()
	w.step([BUMP, IDLE])
	_check(light.launched and light.standing_on == -1, "удар скидає легкого з голови вперед")
	var min_bottom := light.bottom()
	for i in 90:
		w.step([IDLE, IDLE])
		min_bottom = minf(min_bottom, light.bottom())
	_check(ground - min_bottom > 4 * T, "з голови важкого удар підкидає на 4+ тайли (%.1f)" % ((ground - min_bottom) / T))


func _test_cooldown() -> void:
	var w := _side_by_side(_flat())
	w.step([BUMP, IDLE])
	w.step([IDLE, IDLE])
	w.step([BUMP, IDLE])
	# Друге натискання зарано: події bump не має бути
	_check(not w.events.any(func(e): return e.type == "bump"), "повторний удар не раніше ніж за %.1f с" % Sim.BUMP_COOLDOWN)
	for i in 30:
		w.step([IDLE, IDLE])
	w.step([BUMP, IDLE])
	var bumps := w.events.filter(func(e): return e.type == "bump").size()
	_check(bumps == 1, "після паузи удар знову працює")


func _test_far_ledge_only_with_bump() -> void:
	var ledge_top := 5 * T
	# Легкий сам: розбіг і стрибок на краю — не долітає
	var w := _gap_level()
	var on_ledge := false
	for i in 240:
		var light := w.players[1]
		var jump := light.x + light.w > 11 * T - 3
		w.step([IDLE, {"move_x": 1.0, "jump": jump, "bump": false}])
		on_ledge = on_ledge or (light.on_ground and absf(light.bottom() - ledge_top) < 0.01)
	_check(not on_ledge, "легкий сам не перелітає прірву 7 тайлів на уступ +2")

	# З ударом пузом — долітає
	w = _gap_level()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	light.x = 11 * T - light.w
	heavy.x = light.x - heavy.w
	w.step([IDLE, IDLE])
	w.step([BUMP, IDLE])
	on_ledge = false
	for i in 120:
		w.step([IDLE, IDLE])
		on_ledge = on_ledge or (light.on_ground and absf(light.bottom() - ledge_top) < 0.01)
	_check(on_ledge, "з ударом пузом легкий долітає на далекий уступ")


func _test_posters() -> void:
	var rows: PackedStringArray = [
		"##############################",
		"#...........P................#",
		"#...........P................#",
		"#...........P................#",
		"#...........P................#",
		"#..1.2......P................#",
		"##############################",
	]
	# Ні важкий, ні легкий самі афішу не розривають
	var w := Sim.new(LevelData.parse(rows))
	for i in 240:
		w.step([RIGHT, RIGHT])
	_check(w.level.poster_at(12, 5) and w.level.poster_at(12, 4), "біг в афішу її не розриває")
	_check(w.players[1].x + w.players[1].w <= 12 * T + 0.01, "афіша тримає, як стіна")

	# Запущений ударом легкий — проривається й летить далі
	w = _side_by_side(Sim.new(LevelData.parse(rows)))
	var broken := 0
	w.step([BUMP, IDLE])
	for i in 120:
		w.step([IDLE, IDLE])
		broken += w.events.filter(func(e): return e.type == "poster_broken").size()
	_check(broken >= 1, "удар пузом: легкий розриває афішу (%d тайлів)" % broken)
	_check(w.level.tiles.count(LevelData.POSTER) < 5, "афіша на шляху легкого зникла")
	_check(w.players[1].x > 13 * T, "легкий пролетів крізь афішу")


func _test_determinism_with_bumps() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 60) % 3 != 2 else -1.0, "jump": t % 70 < 8, "bump": t % 37 < 3},
				{"move_x": 1.0 if (t / 40) % 2 == 0 else 0.3, "jump": t % 29 < 7, "bump": false}]
	var a := Sim.new(LevelData.test_level())
	var b := Sim.new(LevelData.test_level())
	for t in 1500:
		a.step(script.call(t))
		b.step(script.call(t))
	_check(_snapshot(a) == _snapshot(b), "детермінізм з ударами й афішами (1500 кроків)")


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim) -> void:
	for i in 30:
		w.step([IDLE, IDLE])


## Легкий упритул праворуч від важкого, обидва на землі.
func _side_by_side(w: Sim) -> Sim:
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	light.x = heavy.x + heavy.w
	w.step([IDLE, IDLE])
	return w


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.level.tiles])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
