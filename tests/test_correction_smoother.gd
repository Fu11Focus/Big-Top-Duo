extends SceneTree
## P7 крок 7: згладжування виправлень після відкату (CorrectionSmoother, WorldView.interpolated_pos). Після відкату
## тіло малюється там само, де його малювали до відкату, і плавно доходить до виправленої позиції; без відкату зсув
## рівно нульовий; завелика похибка показується одразу; зміна кімнати скидає зсуви.
##
## Запуск: godot --headless --path . --script res://tests/test_correction_smoother.gd

const F := preload("res://tests/solver_fixtures.gd")

const ROOM := "room.big_top.title"

var failures := 0


func _init() -> void:
	_test_no_rollback()
	_test_rollback_continuity()
	_test_decay()
	_test_snap()
	_test_pause_and_stall()
	_test_reset()
	_test_fall_without_rollback()
	_test_after_tick()
	_test_world_view()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)
	else:
		print("  ✓ ", what)


func _flow() -> GameFlow:
	return GameFlow.new(func(index: int) -> LevelData: return Rooms.load_room(index), Rooms.count(), F.room_index(ROOM))


## Сесія rollback зі своїм легким героєм; ввід напарника (важкий) подає тест.
func _session() -> RollbackSession:
	return RollbackSession.new(_flow(), Sim.LIGHT)


## Тік сесії, як у main.gd: capture → advance → correct. Повертає, чи Sim ступив новий кадр.
func _tick(s: RollbackSession, sm: CorrectionSmoother, local: Dictionary = {}) -> bool:
	sm.capture(s.flow.sim)
	if s.wants_local_input():
		s.add_local_input(local)
	var ok := s.advance()
	var stepped := false
	for e in s.take_effects():
		if not e.replay and e.result.stepped:
			stepped = true
	sm.correct(s.flow.sim, ok and stepped)
	return ok and stepped


## Де рендер покаже героя i на початку тіку (частка інтерполяції 0) і наприкінці (1).
func _shown(sim: Sim, sm: CorrectionSmoother, i: int, t: float) -> Vector2:
	var p := sim.players[i]
	return Vector2(lerpf(p.prev_x, p.x, t), lerpf(p.prev_y, p.y, t)) + sm.player_offset(i)


## Без відкату (ввід напарника відомий наперед) зсуву немає ніколи — локальна гра й точні передбачення не змінюються.
func _test_no_rollback() -> void:
	var s := _session()
	var sm := CorrectionSmoother.new()
	for f in 200:
		s.add_remote_input(f + s.input_delay, {"move_x": 1.0 if (f / 30) % 2 == 0 else -1.0, "jump": f % 40 == 0})
	var active := false
	for t in 180:
		_tick(s, sm, {"move_x": -1.0, "jump": t % 25 == 0})
		active = active or sm.is_active()
	_check(s.rollbacks == 0 and not active, "без відкату зсув нульовий на кожному тіку")


## Відкат: напарник насправді біг, а передбачено було, що стоїть. Одразу після відкату герой показаний там само, де
## його малювали до нього (без стрибка), хоча в симуляції він уже на виправленому місці.
func _test_rollback_continuity() -> void:
	var s := _session()
	var sm := CorrectionSmoother.new()
	for t in 30:
		_tick(s, sm)
	var contig := s.remote_confirmed()
	var before_shown := _shown(s.flow.sim, sm, Sim.HEAVY, 1.0)
	# Справжній ввід за всі передбачені кадри: біг праворуч
	for f in range(contig + 1, s.current_frame + s.input_delay + 1):
		s.add_remote_input(f, {"move_x": 1.0})
	var stepped := _tick(s, sm)
	var p := s.flow.sim.players[Sim.HEAVY]
	var raw := Vector2(p.prev_x, p.prev_y)
	_check(s.rollbacks == 1 and stepped, "відкат відбувся (глибина %d)" % s.max_depth)
	_check(raw.distance_to(before_shown) > 1.0, "симуляція перенесла героя напарника (на %.2f од.)" %
			raw.distance_to(before_shown))
	_check(_shown(s.flow.sim, sm, Sim.HEAVY, 0.0).distance_to(before_shown) < 0.001,
			"на початку тіку після відкату герой показаний там само, де був (без стрибка)")
	_check(sm.player_offset(Sim.LIGHT) == Vector2.ZERO, "свій герой, якого відкат не зачепив, зсуву не має")
	# Наступні тіки без відкатів зсуву не додають
	var off := sm.player_offset(Sim.HEAVY)
	for f in range(s.remote_confirmed() + 1, s.remote_confirmed() + 20):
		s.add_remote_input(f, {"move_x": 1.0})
	_tick(s, sm)
	_check(sm.player_offset(Sim.HEAVY) == off, "тік без відкату зсуву не змінює")


## Зсув згасає монотонно: за 100 мс лишається менше чверті, за 150 мс — близько десятої, за секунду — рівно нуль.
func _test_decay() -> void:
	var sm := CorrectionSmoother.new()
	sm.player_offsets = [Vector2(20.0, -8.0), Vector2.ZERO]
	sm.crate_offsets = [Vector2(0.0, 10.0)]
	var start := sm.player_offset(0).length()
	var prev := start
	var monotone := true
	var at_100 := 0.0
	var at_150 := 0.0
	for i in 120:
		sm.decay(1.0 / 120.0)
		var now := sm.player_offset(0).length()
		monotone = monotone and now <= prev
		prev = now
		if i == 11:
			at_100 = now
		if i == 17:
			at_150 = now
	_check(monotone, "зсув лише зменшується")
	_check(at_100 < start * 0.25 and at_100 > start * 0.15, "за 100 мс лишається ≈22%% (%.0f%%)" % (100.0 * at_100 / start))
	_check(at_150 < start * 0.12, "за 150 мс лишається ≈10%% (%.0f%%)" % (100.0 * at_150 / start))
	_check(sm.player_offset(0) == Vector2.ZERO and sm.crate_offset(0) == Vector2.ZERO and not sm.is_active(),
			"за секунду зсуви рівно нульові")
	# Напрям зберігається
	var d := CorrectionSmoother.new()
	d.player_offsets = [Vector2(20.0, -8.0)]
	d.decay(0.05)
	_check(absf(d.player_offset(0).angle_to(Vector2(20.0, -8.0))) < 0.001, "зсув згасає вздовж похибки, не вбік")
	_check(sm.player_offset(7) == Vector2.ZERO and sm.crate_offset(-1) == Vector2.ZERO, "зсув відсутнього тіла — нуль")


## Похибка понад SNAP_DISTANCE (повернення на старт) показується одразу; менша — згладжується.
func _test_snap() -> void:
	var flow := _flow()
	var sim := flow.sim
	var sm := CorrectionSmoother.new()
	var p := sim.players[Sim.HEAVY]
	sm.capture(sim)
	p.x += CorrectionSmoother.SNAP_DISTANCE * 0.5
	sm.correct(sim, false)
	_check(is_equal_approx(sm.player_offset(Sim.HEAVY).x, -CorrectionSmoother.SNAP_DISTANCE * 0.5),
			"похибка в пів порога згладжується")
	sm.capture(sim)
	p.x += CorrectionSmoother.SNAP_DISTANCE * 2.0
	sm.correct(sim, false)
	_check(sm.player_offset(Sim.HEAVY) == Vector2.ZERO, "похибка понад поріг — герой одразу на правильному місці")
	# Ящики — так само
	var cs := _crate_sim()
	_check(not cs.crates.is_empty(), "у грі є кімната з ящиком (інакше ящики не перевірено)")
	var csm := CorrectionSmoother.new()
	csm.capture(cs)
	cs.crates[0].y -= 5.0
	csm.correct(cs, false)
	_check(is_equal_approx(csm.crate_offset(0).y, 5.0), "ящик, якого зсунув відкат, теж згладжується")


## Пауза й зупинка: Sim не ступив, позиції ті самі — зсуву немає (prev тут «старий», і порівнювати з ним не можна).
func _test_pause_and_stall() -> void:
	var flow := _flow()
	var sm := CorrectionSmoother.new()
	var run := {"inputs": [{"move_x": 1.0}, {"move_x": -1.0}], "commands": []}
	for t in 20:
		flow.step_frame(run)
	var p := flow.sim.players[Sim.HEAVY]
	_check(absf(p.x - p.prev_x) > 0.01, "герой рухається (prev ≠ поточна позиція)")
	sm.capture(flow.sim)
	sm.correct(flow.sim, false) # тік без кадру: зупинка на ліміті передбачення чи сон вирівнювання
	_check(not sm.is_active(), "тік без кадру зсуву не дає")
	flow.apply_command(NetProtocol.Cmd.PAUSE)
	sm.capture(flow.sim)
	var res := flow.step_frame(run)
	sm.correct(flow.sim, res.stepped)
	_check(not res.stepped and not sm.is_active(), "кадр на паузі зсуву не дає")
	# correct без capture нічого не робить
	p.x += 3.0
	sm.correct(flow.sim, false)
	_check(not sm.is_active(), "correct без capture ігнорується")


## Інша кімната (інша кількість тіл) і reset() скидають зсуви.
func _test_reset() -> void:
	var a := _flow().sim
	var sm := CorrectionSmoother.new()
	sm.capture(a)
	a.players[0].x += 4.0
	sm.correct(a, false)
	_check(sm.is_active(), "зсув є")
	sm.reset()
	_check(not sm.is_active() and sm.player_offset(0) == Vector2.ZERO, "reset() прибирає зсуви")
	sm.capture(a)
	a.players[0].x += 4.0
	var other: Sim = null
	for i in Rooms.count():
		var w := Sim.new(Rooms.load_room(i))
		if other == null and w.crates.size() != a.crates.size():
			other = w
	_check(other != null, "у грі є кімната з іншою кількістю ящиків")
	if other == null:
		return
	sm.correct(other, false)
	_check(not sm.is_active(), "після заміни кімнати (інша кількість ящиків) зсуви не переносяться")


## Перша кімната гри з ящиком.
func _crate_sim() -> Sim:
	for i in Rooms.count():
		var w := Sim.new(Rooms.load_room(i))
		if not w.crates.is_empty():
			return w
	return Sim.new(Rooms.load_room(F.room_index(ROOM)))


## Падіння й повернення без жодного відкату: Sim переписує prev тіла на нове місце, і «похибка» — відстань від місця
## падіння до місця повернення. Вона більша за Sim.FALL_MARGIN ≥ SNAP_DISTANCE, тож відкидається: зсув лишається
## нульовим, повернення виглядає стрибком, як у локальній грі.
func _test_fall_without_rollback() -> void:
	_check(CorrectionSmoother.SNAP_DISTANCE <= Sim.FALL_MARGIN,
			"SNAP_DISTANCE (%.0f) не більший за Sim.FALL_MARGIN (%.0f): повернення після падіння не згладжується" %
			[CorrectionSmoother.SNAP_DISTANCE, Sim.FALL_MARGIN])
	var idle := {"inputs": [{}, {}], "commands": []}
	# Герої: спершу повернення на старт (напарник не на землі не буває — тож до напарника), для обох слотів
	for slot in 2:
		var flow := _flow()
		var sm := CorrectionSmoother.new()
		for t in 30:
			flow.step_frame(idle)
		var p := flow.sim.players[slot]
		p.y = flow.sim.level.height * Sim.TILE + Sim.FALL_MARGIN - 2.0
		p.vy = 6.0
		var fell := false
		var active := false
		for t in 30:
			sm.capture(flow.sim)
			var res := flow.step_frame(idle)
			sm.correct(flow.sim, res.stepped)
			active = active or sm.is_active()
			for e: Dictionary in flow.sim.events:
				if String(e.type) == "fell" and int(e.id) == slot:
					fell = true
			sm.decay(Sim.STEP)
		_check(fell, "герой %d упав і повернувся (подія fell)" % slot)
		_check(not active, "герой %d: падіння й повернення без відкату зсуву не дають" % slot)
	# Ящик: повернення на старт
	var w := _crate_sim()
	_check(not w.crates.is_empty(), "у грі є кімната з ящиком")
	var csm := CorrectionSmoother.new()
	var none: Array = [{}, {}]
	for t in 30:
		w.step(none)
	var c := w.crates[0]
	c.y = w.level.height * Sim.TILE + Sim.FALL_MARGIN - 2.0
	c.vy = 6.0
	var returned := false
	var crate_active := false
	for t in 30:
		csm.capture(w)
		w.step(none)
		csm.correct(w, true)
		crate_active = crate_active or csm.is_active()
		for e: Dictionary in w.events:
			if String(e.type) == "crate_return":
				returned = true
		csm.decay(Sim.STEP)
	_check(returned, "ящик упав і повернувся на старт (подія crate_return)")
	_check(not crate_active, "ящик: падіння й повернення без відкату зсуву не дають")


## after_tick — кінець тіку за планом FramePresenter (його викликають main.gd і tests/rollback_lab.gd): нова кімната
## скидає зсуви без порівняння; та сама кімната з новим об'єктом Sim (REBIND після відкату через межу кімнати) —
## порівняння запам'ятаних позицій з тілами нового Sim; stepped береться з показаних кадрів плану.
func _test_after_tick() -> void:
	var old_sim := _flow().sim
	var none: Array = [{}, {}]
	for t in 10:
		old_sim.step(none)
	# ROOM: навіть якщо тіла нової кімнати стоять інакше, зсувів немає, а старі скинуто
	var sm := CorrectionSmoother.new()
	sm.player_offsets = [Vector2(3.0, 0.0), Vector2(0.0, 2.0)]
	sm.capture(old_sim)
	var fresh := _flow().sim
	fresh.players[Sim.HEAVY].x += 10.0
	var stepped := sm.after_tick({"room": FramePresenter.Room.ROOM, "restarted": false,
			"frames": [{"frame": 5, "new": true, "applied": [], "stepped": true, "events": [], "late": 0}]}, fresh)
	_check(stepped, "after_tick повертає, що Sim ступив (з кадрів плану)")
	_check(not sm.is_active(), "ROOM: зсуви скинуто, порівняння зі старою кімнатою немає")
	sm.capture(fresh)
	fresh.players[Sim.HEAVY].x += 10.0
	sm.after_tick({"room": FramePresenter.Room.ROOM, "restarted": true, "frames": []}, fresh)
	_check(not sm.is_active(), "ROOM (перезапуск тієї самої кімнати): зсувів немає")
	# REBIND: flow.sim — новий об'єкт тієї самої кімнати; тіла порівнюються за індексом
	var rebound := Sim.new(Rooms.load_room(F.room_index(ROOM)))
	rebound.restore(old_sim.snapshot())
	_check(rebound != old_sim and rebound.state_hash() == old_sim.state_hash(), "REBIND: новий об'єкт Sim з тим самим станом")
	var r := CorrectionSmoother.new()
	r.capture(old_sim)
	var q := rebound.players[Sim.HEAVY]
	q.x -= 6.0 # відкат виправив позицію напарника
	var st := r.after_tick({"room": FramePresenter.Room.REBIND, "restarted": false, "frames": []}, rebound)
	_check(not st, "after_tick: без показаних кадрів Sim не ступив")
	_check(r.player_offset(Sim.HEAVY).is_equal_approx(Vector2(6.0, 0.0)) and r.player_offset(Sim.LIGHT) == Vector2.ZERO,
			"REBIND: зсув — різниця між позицією в старому Sim і виправленою в новому (%s)" % r.player_offset(Sim.HEAVY))
	# NONE зі stepped: порівняння з prev нового кроку
	var n := CorrectionSmoother.new()
	n.capture(old_sim)
	old_sim.step(none)
	var p := old_sim.players[Sim.HEAVY]
	p.prev_x -= 2.0 # так виглядає відкат: початок нового кроку вже не там, де закінчився показаний
	n.after_tick({"room": FramePresenter.Room.NONE, "restarted": false,
			"frames": [{"frame": 11, "new": false, "applied": [], "stepped": false, "events": [], "late": 0},
			{"frame": 12, "new": true, "applied": [], "stepped": true, "events": [], "late": 0}]}, old_sim)
	_check(is_equal_approx(n.player_offset(Sim.HEAVY).x, 2.0), "NONE: після нового кадру порівняння — з prev (%.2f)" %
			n.player_offset(Sim.HEAVY).x)


## WorldView малює героя зі зсувом і скидає його разом з рештою візуального стану.
func _test_world_view() -> void:
	var view := WorldView.new()
	view.sim = _flow().sim
	view.colors = [Color.RED, Color.BLUE]
	view.hold_interpolation = true
	view.reset()
	var p := view.sim.players[Sim.LIGHT]
	var base := view.interpolated_pos(p)
	_check(base.is_equal_approx(Vector2(p.x, p.y)), "без зсуву позиція героя — як у симуляції")
	view.smoother.player_offsets = [Vector2.ZERO, Vector2(6.0, -2.0)]
	_check(view.interpolated_pos(p).is_equal_approx(base + Vector2(6.0, -2.0)), "зі зсувом герой малюється зсунутим")
	_check(view.interpolated_pos(view.sim.players[Sim.HEAVY]).is_equal_approx(
			Vector2(view.sim.players[Sim.HEAVY].x, view.sim.players[Sim.HEAVY].y)), "зсув одного героя не рухає іншого")
	view.reset()
	_check(view.interpolated_pos(p).is_equal_approx(base), "WorldView.reset() (нова кімната) прибирає зсув")
	view.free()
