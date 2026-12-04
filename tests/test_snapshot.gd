extends SceneTree
## Знімок і хеш стану Sim (P6, ADR-0014): snapshot() покриває весь змінний стан, state_hash() його розрізняє,
## group_hashes() показують, яка група розійшлася, знімок — копія. Два Sim з тим самим вводом дають той самий хеш
## щокадру на кімнатах з ящиками, ліфтами, канатами, полицями й кільцями. Скалярні векторні хелпери (_vlen, _vnorm,
## _vdot) збігаються з методами Vector2. Друкує вартість state_hash() за кадр.
## Запуск: godot --headless --path . --script res://tests/test_snapshot.gd

const F := preload("res://tests/solver_fixtures.gd")
## Кімнати для звірки двох прогонів: ящики, ліфт, канат, крихка полиця, кільця, дошка, двері.
const ROOMS: Array[String] = ["room.big_top.title", "room.equilibrists.title", "room.chasm.title",
		"room.cannonball_v2.title", "room.lift_strongman.title", "room.double_lock.title"]
const RUN_TICKS := 1500
## Сталі поля, яких немає в знімку (не змінюються після створення).
const PLAYER_CONST: Array[String] = ["id", "body", "w", "h"]
const CRATE_CONST: Array[String] = ["home", "w", "h"]
## Поля Sim, які покриті окремо (герої, ящики, тайли рівня) або не є станом (events — вихід кроку).
const SIM_SKIP: Array[String] = ["level", "players", "crates", "events"]

var failures := 0
var _rng := 0


func _init() -> void:
	_test_fields_covered()
	_test_groups()
	_test_copy()
	_test_two_runs()
	_test_vector_helpers()
	_test_cost()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _room(title: String) -> Sim:
	return Sim.new(Rooms.load_room(F.room_index(title)))


## Змінене значення того самого типу (типізовані масиви лишаються типізованими).
func _mutated(v: Variant) -> Variant:
	match typeof(v):
		TYPE_BOOL:
			return not v
		TYPE_INT:
			return int(v) + 1
		TYPE_FLOAT:
			return float(v) + 0.5
		TYPE_VECTOR2:
			return v + Vector2(0.25, 0.0)
		TYPE_ARRAY:
			var a: Array = (v as Array).duplicate()
			if a.is_empty():
				a.resize(1)
			else:
				a[0] = _mutated(a[0])
			return a
	return null


## Імена змінних скрипту об'єкта (без вбудованих властивостей RefCounted).
func _script_vars(o: Object) -> PackedStringArray:
	var out := PackedStringArray()
	for prop: Dictionary in o.get_property_list():
		if int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			out.append(prop.name)
	return out


## Кожне змінне поле героя, ящика й самого Sim потрапляє в хеш: змінив будь-яке — хеш інший. Нове поле, якого
## забули додати в to_array()/world_state(), провалить цей тест (майбутній розсинхрон в онлайні).
func _test_fields_covered() -> void:
	var w := _room("room.big_top.title")
	for i in 30:
		w.step([{}, {}])
	var base := w.state_hash()
	var targets := [[w.players[0], PLAYER_CONST, "Player"], [w.players[1], PLAYER_CONST, "Player"],
			[w.crates[0], CRATE_CONST, "Crate"], [w, SIM_SKIP, "Sim"]]
	var checked := 0
	for t: Array in targets:
		var o: Object = t[0]
		var skip: Array[String] = t[1]
		for name in _script_vars(o):
			if skip.has(name):
				continue
			var old: Variant = o.get(name)
			var nv: Variant = _mutated(old)
			if nv == null:
				_check(false, "%s.%s: невідомий тип для перевірки (%s)" % [t[2], name, type_string(typeof(old))])
				continue
			o.set(name, nv)
			var changed := w.state_hash() != base
			o.set(name, old)
			_check(changed, "%s.%s входить у знімок" % [t[2], name], false)
			checked += 1
	_check(w.state_hash() == base, "після відновлення полів хеш той самий (перевірено полів: %d)" % checked)
	# Тайли рівня (двері, полиці, афіші)
	var tile: int = w.level.tiles[0]
	w.level.tiles[0] = LevelData.EMPTY if tile != LevelData.EMPTY else LevelData.SOLID
	_check(w.state_hash() != base, "тайли рівня входять у знімок")
	w.level.tiles[0] = tile


## Зміна однієї групи змінює загальний хеш і хеш лише цієї групи.
func _test_groups() -> void:
	var cases := {
		"tick": func(s: Sim) -> void: s.tick += 1,
		"players": func(s: Sim) -> void: s.players[1].air_top_y -= 3.0,
		"crates": func(s: Sim) -> void: s.crates[0].x += 0.125,
		"world": func(s: Sim) -> void: s.lift_offset[0] += 0.5,
		"tiles": func(s: Sim) -> void: s.level.break_fragile(0),
	}
	for g: String in cases:
		var w := _room("room.equilibrists.title")
		for i in 20:
			w.step([{}, {}])
		var before := w.group_hashes()
		var h0 := w.state_hash()
		(cases[g] as Callable).call(w)
		var after := w.group_hashes()
		var only := true
		for k: String in Sim.SNAP_GROUPS:
			if (k == g) == (before[k] == after[k]):
				only = false
		_check(w.state_hash() != h0 and only, "зміна групи %s змінює хеш і лише хеш групи %s" % [g, g])


## Знімок — копія: наступні кроки й зміни рівня його не змінюють.
func _test_copy() -> void:
	var w := _room("room.chasm.title")
	var snap := w.snapshot()
	var text := var_to_str(snap)
	_rng = 7
	for t in 300:
		w.step(_script_inputs(t))
	w.level.tiles[0] = LevelData.EMPTY
	_check(var_to_str(snap) == text, "знімок не змінюється після кроків")
	_check(Sim.hash_value(snap) != w.state_hash(), "стан після кроків відрізняється від знімка")


## Детермінований «гравець» для звірки: власний генератор на цілих, стік — раціональні частки.
func _script_inputs(t: int) -> Array:
	var out := []
	for p in 2:
		_rng = (_rng * 1103515245 + 12345) & 0x7fffffff
		var r := _rng >> 8
		var phase := (t / 40 + p * 3) % 6
		var inp := Sim.EMPTY_INPUT.duplicate()
		inp.move_x = float(r % 17 - 8) / 8.0 if phase < 3 else 0.0
		inp.move_y = float((r >> 5) % 7 - 3) / 3.0
		inp.jump = phase < 3 and (r >> 9) % 4 == 0
		inp.action = phase == 3
		inp.ability = phase == 4 and t % 40 < 30
		inp.aim_digital = (t / 80) % 2 == 1
		inp.dash = phase == 5 and t % 40 == 3
		inp.bump = phase == 5 and t % 40 == 20
		out.append(inp)
	return out


## Два Sim з тим самим вводом: той самий хеш щокадру (і хеш справді змінюється під час прогону).
func _test_two_runs() -> void:
	for title in ROOMS:
		var a := _room(title)
		var b := _room(title)
		var same := true
		var distinct := {}
		var first_bad := -1
		for t in RUN_TICKS:
			_rng = t * 31 + 1
			var inp_a := _script_inputs(t)
			_rng = t * 31 + 1
			var inp_b := _script_inputs(t)
			a.step(inp_a)
			b.step(inp_b)
			var ha := a.state_hash()
			if ha != b.state_hash():
				same = false
				first_bad = t
				break
			distinct[a.group_hashes().players] = true # без tick: чи справді герої рухаються
		_check(same and distinct.size() > RUN_TICKS / 4,
				"%s: два прогони — той самий хеш щокадру (%d кадрів, різних станів героїв %d, розбіжність на %d)"
				% [title, RUN_TICKS, distinct.size(), first_bad])


## Скалярні хелпери збігаються з методами Vector2 (з точністю float32) і дають нуль для нульового вектора.
func _test_vector_helpers() -> void:
	var ok := true
	for i in 200:
		var x := float(i % 23 - 11) / 7.0
		var y := float(i % 17 - 8) / 3.0
		var v := Vector2(x, y)
		if absf(Sim._vlen(x, y) - v.length()) > 1e-5:
			ok = false
		if Sim._vnorm(x, y).distance_to(v.normalized()) > 1e-6:
			ok = false
		var u := Vector2(y, -x * 0.5)
		if absf(Sim._vdot(v, u) - v.dot(u)) > 1e-4:
			ok = false
	_check(ok, "_vlen, _vnorm, _vdot збігаються з Vector2.length, normalized, dot")
	_check(Sim._vnorm(0.0, 0.0) == Vector2.ZERO, "_vnorm нульового вектора — нуль")


## Вартість хешу за кадр (друкуємо; межа — лише від патологій: кадр 16.7 мс).
func _test_cost() -> void:
	var w := _room("room.big_top.title")
	var n := 600
	var usec := 0
	var step_usec := 0
	_rng = 3
	for t in n:
		var inp := _script_inputs(t)
		var t0 := Time.get_ticks_usec()
		w.step(inp)
		var t1 := Time.get_ticks_usec()
		w.state_hash()
		usec += Time.get_ticks_usec() - t1
		step_usec += t1 - t0
	var per := float(usec) / n
	print("  state_hash: %.1f мкс за кадр (step: %.1f мкс), знімок %d байтів" % [per, float(step_usec) / n,
			var_to_bytes(w.snapshot()).size()])
	_check(per < 2000.0, "state_hash дешевший за 2 мс за кадр")


func _check(cond: bool, msg: String, print_ok := true) -> void:
	if cond:
		if print_ok:
			print("  ok: ", msg)
	else:
		failures += 1
		print("  FAIL: ", msg)
