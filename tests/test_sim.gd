extends SceneTree
## Запуск: godot --headless --path . --script res://tests/test_sim.gd

var failures := 0
const IDLE := {"move_x": 0.0, "jump": false}


func _init() -> void:
	# Гравці приземляються на підлогу
	var w := _run(func(_t): return [IDLE, IDLE], 60)
	_check(w.players.all(func(p): return p.on_ground), "обидва стоять на землі")

	# Рух вправо
	var start_x := Sim.new(LevelData.test_level()).players[0].x
	w = _run(func(_t): return [{"move_x": 1.0, "jump": false}, IDLE], 30)
	_check(w.players[0].x > start_x + 20, "P1 рушив вправо")

	# Короткий стрибок нижчий за довгий
	var high := _peak(30)
	var low := _peak(3)
	_check(high > low + 10, "довгий стрибок вищий (%.1f vs %.1f)" % [high, low])

	# Детермінізм: однаковий ввід дає однаковий стан
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if sin(t / 7.0) > 0 else -1.0, "jump": t % 40 < 15},
				{"move_x": 1.0, "jump": t % 25 < 10}]
	var a := _run(script, 600)
	var b := _run(script, 600)
	_check(_snapshot(a) == _snapshot(b), "детермінізм")

	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _run(inputs_fn: Callable, ticks: int) -> Sim:
	var w := Sim.new(LevelData.test_level())
	for t in ticks:
		w.step(inputs_fn.call(t))
	return w


func _peak(hold_ticks: int) -> float:
	var w := Sim.new(LevelData.test_level())
	for t in 30:
		w.step([IDLE, IDLE])
	var start_y := w.players[0].y
	var min_y := start_y
	for t in 60:
		w.step([{"move_x": 0.0, "jump": t < hold_ticks}, IDLE])
		min_y = minf(min_y, w.players[0].y)
	return start_y - min_y


func _snapshot(w: Sim) -> String:
	return var_to_str(w.players.map(func(p): return p.to_array()))


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
