extends SceneTree
## Етап 2: два тіла та взаємодія героїв.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "jump": false}
const RIGHT := {"move_x": 1.0, "jump": false}
const JUMP := {"move_x": 0.0, "jump": true}

var failures := 0


func _init() -> void:
	_test_jump_heights()
	_test_speeds()
	_test_stand_on_partner()
	_test_ride_partner()
	_test_pyramid_jump()
	_test_side_push()
	_test_carry_jump()
	_test_tunnel()
	_test_heavy_crosses_small_pit()
	_test_respawn_near_partner()
	_test_events()
	_test_determinism_with_interaction()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога, спавни поруч. Ширина достатня для розгону.
func _flat() -> Sim:
	return Sim.new(LevelData.parse([
		"########################################",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#..1.......2...........................#",
		"########################################",
	]))


# --- Тести ---------------------------------------------------------------

func _test_jump_heights() -> void:
	var heavy := _max_rise(0)
	var light := _max_rise(1)
	_check(heavy > 2 * T + 2 and heavy < 3 * T - 2, "важкий застрибує на 2 тайли, але не на 3 (%.1f)" % heavy)
	_check(light > 3 * T + 2 and light < 4 * T - 2, "легкий застрибує на 3 тайли, але не на 4 (%.1f)" % light)


func _test_speeds() -> void:
	var w := _flat()
	_settle(w)
	var x0 := [w.players[0].x, w.players[1].x]
	for i in 60:
		w.step([RIGHT, RIGHT])
	var d_heavy: float = w.players[0].x - x0[0]
	var d_light: float = w.players[1].x - x0[1]
	_check(d_light > d_heavy + 15, "легкий біжить швидше (%.0f vs %.0f за 1 с)" % [d_light, d_heavy])


func _test_stand_on_partner() -> void:
	var w := _flat()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	light.x = heavy.x + 1
	light.y = heavy.y - 30
	for i in 40:
		w.step([IDLE, IDLE])
	_check(light.standing_on == heavy.id and light.on_ground, "легкий стоїть на голові важкого")
	_check(absf(light.bottom() - heavy.y) < 0.01, "ноги легкого точно на голові важкого")


func _test_ride_partner() -> void:
	var w := _stacked()
	var heavy := w.players[0]
	var light := w.players[1]
	var offset := light.x - heavy.x
	for i in 45:
		w.step([RIGHT, IDLE])
	_check(light.standing_on == heavy.id, "легкий не падає, поки важкий іде")
	_check(absf((light.x - heavy.x) - offset) < 0.01, "легкий їде разом з важким (зсув %.2f)" % ((light.x - heavy.x) - offset))


func _test_pyramid_jump() -> void:
	var w := _stacked()
	var ground := w.players[0].bottom()
	var min_bottom := ground
	for i in 90:
		w.step([IDLE, JUMP])
		min_bottom = minf(min_bottom, w.players[1].bottom())
	var rise := ground - min_bottom
	_check(rise > 4 * T + 2, "легкий зі спини важкого застрибує на 4+ тайли (%.1f)" % rise)


func _test_side_push() -> void:
	var w := _flat()
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var light_x0 := light.x
	for i in 120:
		w.step([RIGHT, IDLE])
	_check(light.x > light_x0 + 10, "важкий штовхає легкого (зсунув на %.0f)" % (light.x - light_x0))
	_check(heavy.x + heavy.w <= light.x + 0.01, "герої не перекриваються після поштовху")

	# Легкий у важкого майже впирається: важкий зсувається менше, ніж зсунувся б легкий
	w = _flat()
	_settle(w)
	heavy = w.players[0]
	light = w.players[1]
	light.x = heavy.x + heavy.w + 20
	var heavy_x0 := heavy.x
	for i in 60:
		w.step([IDLE, {"move_x": -1.0, "jump": false}])
	var pushed := heavy_x0 - heavy.x
	_check(pushed > 0.0 and pushed < 10.0, "легкий дуже повільно пхає важкого (%.1f за 1 с)" % pushed)

	# Важкий штовхає легкого майже без гальмування: проходить ≥ 85% шляху, що й без поштовху
	var free := _flat()
	_settle(free)
	free.players[1].x = 30 * T # легкий далеко, не заважає
	var fx0 := free.players[0].x
	w = _flat()
	_settle(w)
	w.players[1].x = w.players[0].x + w.players[0].w
	var px0 := w.players[0].x
	for i in 90:
		free.step([RIGHT, IDLE])
		w.step([RIGHT, IDLE])
	var ratio := (w.players[0].x - px0) / (free.players[0].x - fx0)
	_check(ratio > 0.85, "важкий штовхає легкого майже не гальмуючи (%.0f%% швидкості)" % (ratio * 100))


func _test_carry_jump() -> void:
	# Важкий з легким на голові стрибає нижче й не бере сходинку 2 тайли
	var w := _stacked()
	var heavy := w.players[0]
	var ground := heavy.bottom()
	var min_bottom := ground
	for i in 90:
		w.step([JUMP, IDLE])
		min_bottom = minf(min_bottom, heavy.bottom())
	var rise := ground - min_bottom
	_check(rise < 2 * T - 2, "важкий з легким на голові не застрибує на 2 тайли (%.1f)" % rise)
	_check(rise > 1 * T + 2, "але на 1 тайл з легким на голові стрибає (%.1f)" % rise)

	# Легкий з важким на голові ледве підскакує
	w = _flat()
	_settle(w)
	heavy = w.players[0]
	var light := w.players[1]
	heavy.x = light.x - 1
	heavy.y = light.y - 30
	for i in 40:
		w.step([IDLE, IDLE])
	_check(heavy.standing_on == light.id, "важкий стоїть на голові легкого")
	ground = light.bottom()
	min_bottom = ground
	for i in 90:
		w.step([IDLE, JUMP])
		min_bottom = minf(min_bottom, light.bottom())
	rise = ground - min_bottom
	_check(rise < 1.5 * T, "легкий з важким на голові підскакує невисоко (%.1f)" % rise)


func _test_tunnel() -> void:
	# Низький прохід заввишки 1 тайл: легкий пролазить, важкий ні
	var rows: PackedStringArray = [
		"##############################",
		"#............................#",
		"#............................#",
		"#..1.2.......#######.........#",
		"##############################",
	]
	# Стеля проходу: рядок 2, колонки 13..19 → прохід лише в рядку 3
	rows[2] = "#............#######.........#"
	rows[3] = "#..1.2.......................#"
	var w := Sim.new(LevelData.parse(rows))
	for i in 240:
		w.step([RIGHT, RIGHT])
	_check(w.players[1].x > 20 * T, "легкий пролазить у тунель заввишки 1 тайл")
	_check(w.players[0].x < 13 * T, "важкий у тунель не пролазить")


func _test_heavy_crosses_small_pit() -> void:
	# Прірва 2 тайли має лишатися прохідною для важкого з розбігу
	var w := Sim.new(LevelData.parse([
		"########################################",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#..1...........................2.......#",
		"###############..#######################",
	]))
	for i in 240:
		var jump := w.players[0].x > 15 * T - 4  # стрибок біля самого краю
		w.step([{"move_x": 1.0, "jump": jump}, IDLE])
	_check(w.players[0].x > 18 * T and w.players[0].on_ground, "важкий перестрибує прірву 2 тайли з розбігу")


func _test_respawn_near_partner() -> void:
	var w := Sim.new(LevelData.parse([
		"########################################",
		"#......................................#",
		"#......................................#",
		"#......................................#",
		"#..1.......2...........................#",
		"#########.......########################",
	]))
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	light.x = 12 * T  # над прірвою
	light.y = 2 * T
	var fell := false
	for i in 180:
		w.step([IDLE, IDLE])
		fell = fell or w.events.any(func(e): return e.type == "fell" and e.id == light.id)
	_check(fell, "падіння в прірву генерує подію fell")
	var dx := absf((light.x + light.w / 2) - (heavy.x + heavy.w / 2))
	_check(dx < 1.0 and light.standing_on == heavy.id, "після падіння легкий з'являється на важкому")


func _test_events() -> void:
	var w := _flat()
	_settle(w)
	w.step([JUMP, IDLE])
	_check(w.events.any(func(e): return e.type == "jump" and e.id == 0), "стрибок генерує подію jump")

	# Падіння з висоти — «важке» приземлення
	w = _flat()
	_settle(w)
	w.players[0].y -= 5 * T
	var heavy_land := false
	for i in 90:
		w.step([IDLE, IDLE])
		heavy_land = heavy_land or w.events.any(func(e): return e.type == "land" and e.id == 0 and e.heavy)
	_check(heavy_land, "падіння з 5 тайлів дає важке приземлення")

	# Звичайний стрибок на місці — не «важке» приземлення (без трясіння на кожному стрибку)
	for id in 2:
		w = _flat()
		_settle(w)
		var any_heavy := false
		for i in 90:
			var inputs := [IDLE, IDLE]
			inputs[id] = JUMP if i < 30 else IDLE
			w.step(inputs)
			any_heavy = any_heavy or w.events.any(func(e): return e.id == id and e.get("heavy", false))
		_check(not any_heavy, "звичайний стрибок %s без важкого приземлення" % ["важкого", "легкого"][id])


func _test_determinism_with_interaction() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 2 == 0 else -0.6, "jump": t % 45 < 12},
				{"move_x": -1.0 if (t / 30) % 3 == 0 else 1.0, "jump": t % 23 < 9}]
	var a := Sim.new(LevelData.test_level())
	var b := Sim.new(LevelData.test_level())
	for t in 1200:
		a.step(script.call(t))
		b.step(script.call(t))
	var sa := var_to_str(a.players.map(func(p): return p.to_array()))
	var sb := var_to_str(b.players.map(func(p): return p.to_array()))
	_check(sa == sb, "детермінізм з взаємодією героїв (1200 кроків)")


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim) -> void:
	for i in 30:
		w.step([IDLE, IDLE])


func _stacked() -> Sim:
	var w := _flat()
	_settle(w)
	w.players[1].x = w.players[0].x + 1
	w.players[1].y = w.players[0].y - 20
	for i in 30:
		w.step([IDLE, IDLE])
	return w


func _max_rise(id: int) -> float:
	var w := _flat()
	_settle(w)
	var ground := w.players[id].bottom()
	var min_bottom := ground
	for i in 90:
		var inputs := [IDLE, IDLE]
		inputs[id] = JUMP
		w.step(inputs)
		min_bottom = minf(min_bottom, w.players[id].bottom())
	return ground - min_bottom


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
