extends SceneTree
## Відновлення стану зі знімка (P7 крок 1, rollback-неткод): Sim.restore() і GameFlow.save_state()/load_state().
## Відкат і повтор тих самих кадрів дають ті самі хеші, що й безперервний прогін; restore повертає точно хеш на момент
## знімка після будь-яких змін (кожне поле героя, ящика, світу й тайли); знімок і стан не ділять масивів; GameFlow
## повертає кімнату, паузу й відлік, зокрема коли з того часу змінилась кімната. Друкує вартість restore().
## Запуск: tools/test.sh

const F := preload("res://tests/solver_fixtures.gd")
## Ті самі кімнати, що й у звірці двох прогонів test_snapshot.gd: ящики, ліфт, канат, полиця, кільця, дошка, двері.
const ROOMS: Array[String] = ["room.big_top.title", "room.equilibrists.title", "room.chasm.title",
		"room.cannonball_v2.title", "room.lift_strongman.title", "room.double_lock.title"]
## Довжина повтору після знімка й кадри, на яких робимо знімки (зростають, відстань між ними не менша за повтор).
const WARMUP_TICKS: Array[int] = [0, 377, 700, 1100]
const REPLAY_TICKS := 240
## Сталі поля, яких немає в знімку (як у test_snapshot.gd).
const PLAYER_CONST: Array[String] = ["id", "body", "w", "h"]
const CRATE_CONST: Array[String] = ["home", "w", "h"]
const SIM_SKIP: Array[String] = ["level", "players", "crates", "events"]
## Кімната, що виконується одразу (обидва крок праворуч — і на виході): для відліку next_room_in у GameFlow.
const DONE_ROOM: PackedStringArray = [
	"###########",
	"#.........#",
	"#.........#",
	"#1EEEEEE2E#",
	"###########",
]

var failures := 0


func _init() -> void:
	_test_replay()
	_test_restore_after_mutations()
	_test_isolation()
	_test_fields_restored()
	_test_game_flow()
	_test_game_flow_round_trip()
	_test_game_flow_replay()
	_test_cost()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _room(title: String) -> Sim:
	return Sim.new(Rooms.load_room(F.room_index(title)))


## Детермінований «гравець»: ввід — чиста функція номера кадру (повтор після відкату бере той самий ввід).
## Власний генератор на цілих, стік — раціональні частки.
func _inputs(t: int) -> Array:
	var out := []
	var rng := t * 2654435761 + 977
	for p in 2:
		rng = (rng * 1103515245 + 12345) & 0x7fffffff
		var r := rng >> 8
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


## Крокує from..to-1 і повертає хеш після кожного кадру.
func _run(s: Sim, from: int, to: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	for t in range(from, to):
		s.step(_inputs(t))
		out.append(s.state_hash())
	return out


## save → N кадрів (хеші A) → restore → ті самі N кадрів (хеші B): A == B щокадру і збігається з безперервним
## прогоном іншого Sim. Двічі відкочуємось до того самого знімка (знімок не зіпсувався першим відкатом).
func _test_replay() -> void:
	for title in ROOMS:
		var cont := _room(title)
		var last := WARMUP_TICKS[WARMUP_TICKS.size() - 1] + REPLAY_TICKS
		var ref := _run(cont, 0, last)
		var s := _room(title)
		var at := 0
		var ok := true
		var detail := ""
		for k in WARMUP_TICKS:
			assert(k >= at, "WARMUP_TICKS мають іти не частіше за REPLAY_TICKS")
			_run(s, at, k)
			var snap := s.snapshot()
			var h0 := s.state_hash()
			var a := _run(s, k, k + REPLAY_TICKS)
			s.restore(snap)
			var back := s.state_hash()
			var b := _run(s, k, k + REPLAY_TICKS)
			s.restore(snap)
			var c := _run(s, k, k + REPLAY_TICKS)
			var r := ref.slice(k, k + REPLAY_TICKS)
			if back != h0 or a != b or b != c or a != r:
				ok = false
				detail += " [кадр %d: restore=%s, A==B %s, B==C %s, A==безперервний %s]" % [k, back == h0, a == b,
						b == c, a == r]
			at = k + REPLAY_TICKS
		_check(ok, "%s: відкат і повтор %d кадрів = безперервний прогін (знімки на %s)%s" % [title, REPLAY_TICKS,
				str(WARMUP_TICKS), detail])


## restore після будь-яких змін (кроки, ручні мутації груп, ламання полиць, тайли) повертає точно хеш знімка
## і хеш кожної групи.
func _test_restore_after_mutations() -> void:
	var s := _room("room.equilibrists.title")
	_run(s, 0, 90)
	var snap := s.snapshot()
	var h0 := s.state_hash()
	var g0 := s.group_hashes()
	_run(s, 90, 500)
	s.tick += 7
	s.players[0].x += 3.0
	s.players[1].aim = Vector2(0.6, -0.8)
	s.crates[0].vy = 99.0
	s.lift_offset[0] += 1.5
	s.completed = not s.completed
	s.level.break_fragile(0)
	s.level.tiles[0] = LevelData.EMPTY
	s.events.append({"type": "jump", "id": 0})
	_check(s.state_hash() != h0, "після мутацій хеш інший")
	s.restore(snap)
	_check(s.state_hash() == h0, "restore після мутацій повертає хеш на момент знімка")
	_check(s.group_hashes() == g0, "restore повертає хеш кожної групи")
	_check(s.events.is_empty(), "restore очищає події кроку")
	_check(var_to_bytes(s.snapshot()) == var_to_bytes(snap), "знімок після restore байт у байт дорівнює збереженому")


## Знімок і стан не ділять масивів: ні кроки й мутації Sim після save/restore не змінюють знімок, ні зміна знімка
## не змінює Sim.
func _test_isolation() -> void:
	var s := _room("room.lift_strongman.title")
	_run(s, 0, 120)
	var snap := s.snapshot()
	var bytes := var_to_bytes(snap)
	_run(s, 120, 400)
	s.lift_offset[0] += 2.0
	s.completed = not s.completed
	if s.star_taken.size() > 0:
		s.star_taken[0] = not s.star_taken[0]
	_check(var_to_bytes(snap) == bytes, "кроки й мутації після save не змінюють знімок")
	s.restore(snap)
	var h := s.state_hash()
	# Мутуємо Sim після restore — знімок незмінний
	_run(s, 120, 300)
	s.lift_offset[0] -= 1.0
	s.lift_load[0] += 1.0
	s.rope_tension.append(5.0)
	s.level.tiles[0] = LevelData.EMPTY if s.level.tiles[0] != LevelData.EMPTY else LevelData.SOLID
	_check(var_to_bytes(snap) == bytes, "мутації Sim після restore не змінюють знімок")
	# Мутуємо знімок після restore — Sim незмінний
	s.restore(snap)
	var world: Array = snap[Sim.SNAP_WORLD]
	(world[9] as Array)[0] = float(world[9][0]) + 4.0 # lift_offset
	(world[0] as Array).append(true)                   # star_taken
	((snap[Sim.SNAP_PLAYERS] as Array)[0] as Array)[0] = 1234.5
	var tiles: PackedByteArray = snap[Sim.SNAP_TILES]
	tiles[0] = 7
	snap[Sim.SNAP_TILES] = tiles
	_check(s.state_hash() == h, "зміна знімка після restore не змінює Sim")


## Імена змінних скрипту об'єкта (без вбудованих властивостей RefCounted).
func _script_vars(o: Object) -> PackedStringArray:
	var out := PackedStringArray()
	for prop: Dictionary in o.get_property_list():
		if int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			out.append(prop.name)
	return out


## Змінене значення того самого типу (як у test_snapshot.gd).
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


## Кожне поле, яке test_snapshot._test_fields_covered мутує (усі змінні героїв, ящика й Sim, крім сталих), restore
## повертає: значення й тип (float лишається float, типізований масив — типізованим), хеш — початковий. Нове поле,
## яке додали в to_array()/world_state(), але забули в from_array()/restore(), провалить цей тест.
func _test_fields_restored() -> void:
	var w := _room("room.big_top.title")
	_run(w, 0, 30)
	var snap := w.snapshot()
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
			var old_text := var_to_str(old)
			var typed_old := (old as Array).get_typed_builtin() if old is Array else -1
			var nv: Variant = _mutated(old)
			if nv == null:
				_check(false, "%s.%s: невідомий тип для перевірки (%s)" % [t[2], name, type_string(typeof(old))])
				continue
			o.set(name, nv)
			w.restore(snap)
			var now: Variant = o.get(name)
			var same := typeof(now) == typeof(old) and var_to_str(now) == old_text and w.state_hash() == base
			if now is Array:
				same = same and (now as Array).get_typed_builtin() == typed_old
			_check(same, "%s.%s відновлюється restore" % [t[2], name], false)
			if not same:
				o.set(name, old)
			checked += 1
	_check(w.state_hash() == base, "кожне поле відновлюється restore (перевірено полів: %d)" % checked)
	w.level.tiles[5] = LevelData.EMPTY if w.level.tiles[5] != LevelData.EMPTY else LevelData.SOLID
	w.restore(snap)
	_check(w.state_hash() == base, "тайли рівня відновлюються restore")


func _flow_loader(index: int) -> LevelData:
	if index == 0:
		return LevelData.parse(DONE_ROOM)
	return Rooms.load_room(F.room_index(ROOMS[(index - 1) % ROOMS.size()]))


func _flow(start := 0) -> GameFlow:
	return GameFlow.new(_flow_loader, ROOMS.size() + 1, start)


func _frame(t: int, commands: Array = []) -> Dictionary:
	return {"inputs": _inputs(t), "commands": commands}


func _right_frame() -> Dictionary:
	var right := Sim.EMPTY_INPUT.duplicate()
	right.move_x = 1.0
	return {"inputs": [right, right], "commands": []}


func _cmd(cmd: int, arg := 0, slot := 0) -> Array:
	return [{"slot": slot, "cmd": cmd, "arg": arg}]


func _flow_fields(f: GameFlow) -> Array:
	return [f.room_index, f.paused, f.pause_slot, f.next_room_in]


## GameFlow: save → пауза, зміна кімнати, перезапуск (через команди) → load повертає room_index, paused, pause_slot,
## next_room_in і хеш сесії; save_state — копія.
func _test_game_flow() -> void:
	# Зберегли посеред відліку до наступної кімнати
	var f := _flow(0)
	for i in 300:
		f.step_frame(_right_frame())
		if f.next_room_in > 0 and f.next_room_in < GameFlow.NEXT_ROOM_FRAMES - 10:
			break
	_check(f.next_room_in > 0, "GameFlow: дійшли до відліку next_room_in (%d)" % f.next_room_in)
	var st := f.save_state()
	var st_bytes := var_to_bytes(st)
	var fields := _flow_fields(f)
	var h := f.state_hash()
	var old_sim := f.sim
	f.step_frame(_frame(0, _cmd(NetProtocol.Cmd.PAUSE, 0, 1)))
	f.step_frame(_frame(1, _cmd(NetProtocol.Cmd.SELECT_ROOM, 3)))
	f.step_frame(_frame(2, _cmd(NetProtocol.Cmd.RESUME)))
	for t in range(3, 60):
		f.step_frame(_frame(t))
	_check(f.room_index == 3 and f.sim != old_sim, "GameFlow: команди змінили кімнату")
	_check(var_to_bytes(st) == st_bytes, "GameFlow: save_state не змінюється подальшими кадрами")
	_check(f.load_state(st), "GameFlow: load в іншу кімнату повідомляє, що sim замінено")
	_check(_flow_fields(f) == fields, "GameFlow: load повертає room_index, paused, pause_slot, next_room_in %s"
			% str(_flow_fields(f)))
	_check(f.state_hash() == h, "GameFlow: load повертає хеш сесії (кімната змінювалась)")
	# Зберегли на паузі, потім продовжили й перезапустили ту саму кімнату
	f.step_frame(_frame(60, _cmd(NetProtocol.Cmd.PAUSE, 0, 1)))
	var st2 := f.save_state()
	var h2 := f.state_hash()
	var fields2 := _flow_fields(f)
	f.step_frame(_frame(61, _cmd(NetProtocol.Cmd.RESUME, 0, 1)))
	for t in range(62, 90):
		f.step_frame(_frame(t))
	f.step_frame(_frame(90, _cmd(NetProtocol.Cmd.RESTART)))
	_check(not f.paused and f.room_index == fields2[0], "GameFlow: продовжили й перезапустили ту саму кімнату")
	_check(not f.load_state(st2), "GameFlow: load у ту саму кімнату не замінює sim")
	_check(_flow_fields(f) == fields2 and f.paused and f.pause_slot == 1,
			"GameFlow: load повертає паузу й слот, хто її поставив")
	_check(f.state_hash() == h2, "GameFlow: load повертає хеш сесії (перезапуск тієї самої кімнати)")


## GameFlow: save → SELECT_ROOM в іншу кімнату → SELECT_ROOM назад у початкову (новий Sim, рівень із початковими
## тайлами) → load повертає поля й хеш як при save, sim не замінюється (кімната та сама).
func _test_game_flow_round_trip() -> void:
	var start := 2 # канат, полиця: тайли змінюються
	var f := _flow(start)
	for t in 400:
		f.step_frame(_frame(t))
	var st := f.save_state()
	var h := f.state_hash()
	var fields := _flow_fields(f)
	f.step_frame(_frame(400, _cmd(NetProtocol.Cmd.SELECT_ROOM, 5)))
	for t in range(401, 450):
		f.step_frame(_frame(t))
	f.step_frame(_frame(450, _cmd(NetProtocol.Cmd.SELECT_ROOM, start, 1)))
	for t in range(451, 470):
		f.step_frame(_frame(t))
	_check(f.room_index == start and f.state_hash() != h, "GameFlow: повернулись у початкову кімнату, стан інший")
	var rebuilt := f.load_state(st)
	_check(not rebuilt, "GameFlow: load після повернення в ту саму кімнату не замінює sim")
	_check(_flow_fields(f) == fields and f.state_hash() == h,
			"GameFlow: save → інша кімната → назад → load повертає поля й хеш")
	# І далі йде так само, як безперервний прогін без відступу
	var cont := _flow(start)
	for t in 400:
		cont.step_frame(_frame(t))
	var same := true
	for t in range(400, 600):
		f.step_frame(_frame(t))
		cont.step_frame(_frame(t))
		same = same and f.state_hash() == cont.state_hash()
	_check(same, "GameFlow: після load кадри збігаються з безперервним прогоном")


## GameFlow: відкат і повтор тих самих кадрів (з командами й переходом до наступної кімнати посередині) дають ті самі
## хеші щокадру, що й безперервний прогін.
func _test_game_flow_replay() -> void:
	var frames: Array[Dictionary] = []
	for i in 40:
		frames.append(_right_frame())
	for t in 260:
		var cmds: Array = []
		if t == 30:
			cmds = _cmd(NetProtocol.Cmd.PAUSE, 0, 1)
		elif t == 45:
			cmds = _cmd(NetProtocol.Cmd.RESUME)
		elif t == 200:
			cmds = _cmd(NetProtocol.Cmd.SELECT_ROOM, 2)
		frames.append(_frame(t, cmds))
	var cont := _flow(0)
	var ref := PackedInt64Array()
	for fr in frames:
		cont.step_frame(fr)
		ref.append(cont.state_hash())
	var ok := true
	var crossed := false
	for k: int in [0, 35, 75, 150, 230]:
		var f := _flow(0)
		for i in k:
			f.step_frame(frames[i])
		var st := f.save_state()
		var room_at := f.room_index
		for pass_i in 2:
			for i in range(k, frames.size()):
				f.step_frame(frames[i])
				if f.state_hash() != ref[i]:
					ok = false
					print("  розбіжність: знімок на кадрі %d, прохід %d, кадр %d" % [k, pass_i, i])
					break
			crossed = crossed or f.room_index != room_at
			f.load_state(st)
	_check(ok, "GameFlow: відкат і повтор кадрів = безперервний прогін")
	_check(crossed, "GameFlow: повтор проходив через зміну кімнати")


## Вартість restore() (друкуємо поруч із state_hash у test_snapshot.gd; межа — лише від патологій: кадр 16.7 мс).
func _test_cost() -> void:
	for title in ["room.big_top.title", "room.lift_strongman.title"]:
		var w := _room(title)
		_run(w, 0, 300)
		var snap := w.snapshot()
		var n := 2000
		var t0 := Time.get_ticks_usec()
		for i in n:
			w.restore(snap)
		var restore_per := float(Time.get_ticks_usec() - t0) / n
		var t1 := Time.get_ticks_usec()
		for i in n:
			w.snapshot()
		var snap_per := float(Time.get_ticks_usec() - t1) / n
		print("  %s: restore %.1f мкс, snapshot %.1f мкс" % [title, restore_per, snap_per])
		_check(restore_per < 1000.0, "%s: restore дешевший за 1 мс" % title)


func _check(cond: bool, msg: String, print_ok := true) -> void:
	if cond:
		if print_ok:
			print("  ok: ", msg)
	else:
		failures += 1
		print("  FAIL: ", msg)
