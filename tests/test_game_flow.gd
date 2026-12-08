extends SceneTree
## GameFlow і LocalFrameSource (P6 крок 6, ADR-0014): стан сесії гри без вузлів. Перехід до наступної кімнати через
## GameFlow.NEXT_ROOM_FRAMES кроків Sim після room_complete; пауза зупиняє і Sim, і відлік; RESTART / SELECT_ROOM /
## NEXT_ROOM змінюють номер кімнати правильно (кінець послідовності, пісочниця, чужий номер); локальне джерело кадрів
## віддає команди в найближчий кадр; два GameFlow з тим самим потоком кадрів і команд дають той самий стан.
##
## Запуск: tools/test.sh

const ScriptedInput := preload("res://tests/scripted_input.gd")

## Кімната, що виконується одразу: зірок немає, обидва герої роблять крок праворуч — і вже на виході.
const DONE_ROOM: PackedStringArray = [
	"###########",
	"#.........#",
	"#.........#",
	"#1EEEEEE2E#",
	"###########",
]
## Звичайна кімната без виходу (номер ніколи не виконується).
const PLAIN_ROOM: PackedStringArray = [
	"###########",
	"#.........#",
	"#.........#",
	"#1.......2#",
	"###########",
]
const COUNT := 4
## Кімнати 0 і 2 виконуються самі; 1, 3 і пісочниця (COUNT) — ні.

var failures := 0


func _init() -> void:
	_test_transition()
	_test_pause()
	_test_commands()
	_test_local_source()
	_test_slots()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _loader(index: int) -> LevelData:
	return LevelData.parse(DONE_ROOM if index == 0 or index == 2 else PLAIN_ROOM)


func _flow(start := 0) -> GameFlow:
	return GameFlow.new(_loader, COUNT, start)


func _neutral() -> Dictionary:
	return {"inputs": [Sim.EMPTY_INPUT, Sim.EMPTY_INPUT], "commands": []}


func _cmd_frame(cmd: int, arg := 0) -> Dictionary:
	return {"inputs": [Sim.EMPTY_INPUT, Sim.EMPTY_INPUT], "commands": [{"slot": 0, "cmd": cmd, "arg": arg}]}


## Крокує кадрами «обидва йдуть праворуч», доки Sim не видасть room_complete; повертає номер кроку або −1.
func _run_to_complete(f: GameFlow, limit := 300) -> int:
	var right := Sim.EMPTY_INPUT.duplicate()
	right.move_x = 1.0
	for i in limit:
		var r := f.step_frame({"inputs": [right, right], "commands": []})
		if r.stepped and f.sim.events.any(func(e: Dictionary) -> bool: return e.type == "room_complete"):
			return i
	return -1


func _test_transition() -> void:
	var f := _flow(0)
	_check(f.next_room_in == -1, "на старті відліку немає")
	_check(_run_to_complete(f) >= 0, "кімната-заготовка виконується сама")
	_check(f.next_room_in == GameFlow.NEXT_ROOM_FRAMES, "після room_complete відлік = NEXT_ROOM_FRAMES")
	for i in GameFlow.NEXT_ROOM_FRAMES:
		var r := f.step_frame(_neutral())
		_check(not r.room_started and f.room_index == 0, "до кінця відліку кімната та сама (крок %d)" % i)
	_check(f.next_room_in == 0, "через NEXT_ROOM_FRAMES кроків відлік дійшов до нуля")
	var r := f.step_frame(_neutral())
	_check(r.room_started and not r.restarted and f.room_index == 1, "на наступному кадрі — кімната 1")
	_check(r.stepped and f.sim.tick == 1, "той самий кадр уже крокує нову кімнату")
	_check(f.next_room_in == -1, "у новій кімнаті відліку немає")
	# Остання кімната → знову перша
	var last := _flow(COUNT - 1)
	last.apply_command(NetProtocol.Cmd.NEXT_ROOM)
	_check(last.room_index == 0, "NEXT_ROOM після останньої кімнати — на першу")


func _test_pause() -> void:
	var f := _flow(0)
	_run_to_complete(f)
	for i in 10:
		f.step_frame(_neutral())
	var left := f.next_room_in
	var tick := f.sim.tick
	var hash_before := f.sim.state_hash()
	var r := f.step_frame(_cmd_frame(NetProtocol.Cmd.PAUSE))
	_check(r.pause_changed and f.paused and not r.stepped, "PAUSE: пауза з цього ж кадру, Sim не ступив")
	for i in 500:
		f.step_frame(_neutral())
	_check(f.sim.tick == tick and f.sim.state_hash() == hash_before, "на паузі Sim стоїть")
	_check(f.next_room_in == left and f.room_index == 0, "на паузі відлік переходу стоїть")
	_check(not f.step_frame(_cmd_frame(NetProtocol.Cmd.PAUSE)).pause_changed, "повторна PAUSE нічого не міняє")
	# Вибір кімнати на паузі застосовується, пауза лишається
	var sel := f.step_frame(_cmd_frame(NetProtocol.Cmd.SELECT_ROOM, 3))
	_check(sel.room_started and f.room_index == 3 and f.paused and not sel.stepped, "SELECT_ROOM на паузі")
	r = f.step_frame(_cmd_frame(NetProtocol.Cmd.RESUME))
	_check(r.pause_changed and not f.paused and r.stepped and f.sim.tick == 1, "RESUME: Sim крокує з цього ж кадру")


func _test_commands() -> void:
	var f := _flow(1)
	for i in 30:
		f.step_frame(_neutral())
	var r := f.apply_command(NetProtocol.Cmd.RESTART)
	_check(r.room_started and r.restarted and f.room_index == 1 and f.sim.tick == 0, "RESTART: та сама кімната заново")
	var fresh := _flow(1)
	_check(f.sim.state_hash() == fresh.sim.state_hash(), "RESTART дає стан, як при вході в кімнату")
	r = f.apply_command(NetProtocol.Cmd.SELECT_ROOM, 2)
	_check(r.room_started and not r.restarted and f.room_index == 2, "SELECT_ROOM 2")
	f.apply_command(NetProtocol.Cmd.SELECT_ROOM, f.sandbox_index())
	_check(f.room_index == COUNT, "SELECT_ROOM на пісочницю (F3)")
	r = f.apply_command(NetProtocol.Cmd.SELECT_ROOM, COUNT + 1)
	_check(not r.room_started and f.room_index == COUNT, "чужий номер кімнати ігнорується")
	f.apply_command(NetProtocol.Cmd.NEXT_ROOM)
	_check(f.room_index == 0, "NEXT_ROOM з пісочниці — на першу кімнату")
	# Відлік скидається будь-якою зміною кімнати
	var g := _flow(0)
	_run_to_complete(g)
	g.apply_command(NetProtocol.Cmd.RESTART)
	_check(g.next_room_in == -1, "RESTART скасовує відлік переходу")
	# Кілька команд в одному кадрі — по черзі
	var h := _flow(0)
	h.step_frame({"inputs": [Sim.EMPTY_INPUT, Sim.EMPTY_INPUT], "commands": [
		{"slot": 0, "cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": 3},
		{"slot": 1, "cmd": NetProtocol.Cmd.NEXT_ROOM, "arg": 0}]})
	_check(h.room_index == 0, "команди кадру застосовуються по черзі (3, далі наступна → 0)")


func _test_local_source() -> void:
	var calls := [0]
	var src := LocalFrameSource.new(func() -> Array:
		calls[0] += 1
		return [Sim.EMPTY_INPUT, Sim.EMPTY_INPUT])
	var fr: Variant = src.next_frame()
	_check(fr != null and (fr.commands as Array).is_empty() and (fr.inputs as Array).size() == 2 and calls[0] == 1,
			"локальне джерело: кадр є завжди, ввід від постачальника")
	src.queue_command(NetProtocol.Cmd.NONE)
	src.queue_command(NetProtocol.Cmd.RESTART)
	src.queue_command(NetProtocol.Cmd.SELECT_ROOM, 7)
	_check(src.pending_count() == 2, "NONE у чергу не потрапляє")
	fr = src.next_frame()
	var cmds: Array = fr.commands
	_check(cmds.size() == 2 and int(cmds[0].cmd) == NetProtocol.Cmd.RESTART
			and int(cmds[1].cmd) == NetProtocol.Cmd.SELECT_ROOM and int(cmds[1].arg) == 7,
			"команди йдуть у найближчий кадр у порядку черги")
	_check((src.next_frame().commands as Array).is_empty(), "наступний кадр уже без них")


## Команди з двох слотів (крок 8): порядок за слотом, хто поставив паузу, журнал застосованих команд.
func _test_slots() -> void:
	var cmds: Array = [{"slot": 1, "cmd": NetProtocol.Cmd.RESUME, "arg": 0},
		{"slot": 0, "cmd": NetProtocol.Cmd.PAUSE, "arg": 0}, {"slot": 1, "cmd": NetProtocol.Cmd.RESTART, "arg": 0},
		{"slot": 0, "cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": 2}]
	var order := GameFlow.ordered_commands(cmds).map(func(c: Dictionary) -> int: return int(c.cmd))
	_check(order == [NetProtocol.Cmd.PAUSE, NetProtocol.Cmd.SELECT_ROOM, NetProtocol.Cmd.RESUME, NetProtocol.Cmd.RESTART],
			"ordered_commands: слот 0, далі слот 1, у слоті — порядок надходження (%s)" % str(order))
	var f := _flow(1)
	var r := f.step_frame({"inputs": [Sim.EMPTY_INPUT, Sim.EMPTY_INPUT], "commands": [
		{"slot": 1, "cmd": NetProtocol.Cmd.PAUSE, "arg": 0}, {"slot": 0, "cmd": NetProtocol.Cmd.PAUSE, "arg": 0}]})
	_check(f.paused and f.pause_slot == 0, "PAUSE від обох в одному кадрі — пауза за слотом 0")
	var applied: Array = r.applied
	_check(applied.size() == 2 and int(applied[0].slot) == 0 and applied[0].changed and int(applied[1].slot) == 1
			and not applied[1].changed, "applied: обидві PAUSE, змінила стан лише перша")
	var hash_paused_by_0 := f.state_hash()
	var g := _flow(1)
	g.apply_command(NetProtocol.Cmd.PAUSE, 0, 1)
	_check(g.pause_slot == 1 and g.state_hash() != hash_paused_by_0, "хто поставив паузу — у хеші стану")
	r = g.apply_command(NetProtocol.Cmd.RESUME, 0, 0)
	_check(not g.paused and g.pause_slot == -1 and r.applied[0].changed, "продовжити може інший слот")
	r = g.apply_command(NetProtocol.Cmd.SELECT_ROOM, COUNT + 5, 1)
	_check(not r.applied[0].changed and not r.room_started, "чужий номер кімнати: applied без змін")
	# Автоперехід після виконаного номера — не команда гравця, у applied не потрапляє
	var h := _flow(0)
	_run_to_complete(h)
	for i in GameFlow.NEXT_ROOM_FRAMES:
		h.step_frame(_neutral())
	r = h.step_frame(_neutral())
	_check(r.room_started and (r.applied as Array).is_empty(), "автоперехід кімнати — без запису в applied")


## Два GameFlow над справжньою послідовністю (лише ручні кімнати) з тим самим потоком вводу й команд: однаковий стан.
func _test_determinism() -> void:
	var seq := RoomSequence.build(RoomPool.new())
	var a := GameFlow.from_sequence(seq)
	var b := GameFlow.from_sequence(seq)
	var ia := ScriptedInput.new(77)
	var ib := ScriptedInput.new(77)
	var plan := {200: [NetProtocol.Cmd.RESTART, 0], 400: [NetProtocol.Cmd.PAUSE, 0], 460: [NetProtocol.Cmd.RESUME, 0],
		600: [NetProtocol.Cmd.SELECT_ROOM, 5], 900: [NetProtocol.Cmd.NEXT_ROOM, 0]}
	var same := true
	for t in 1200:
		var cmds: Array[Dictionary] = []
		if plan.has(t):
			cmds.append({"slot": 0, "cmd": plan[t][0], "arg": plan[t][1]})
		var fa := {"inputs": [ia.input_for(t, a.sim, 0), ia.input_for(t, a.sim, 1)], "commands": cmds}
		var fb := {"inputs": [ib.input_for(t, b.sim, 0), ib.input_for(t, b.sim, 1)], "commands": cmds.duplicate(true)}
		a.step_frame(fa)
		b.step_frame(fb)
		if a.sim.state_hash() != b.sim.state_hash() or a.room_index != b.room_index:
			same = false
			break
	_check(same, "два GameFlow з тим самим потоком кадрів — той самий state_hash на кожному кадрі")
	_check(a.room_index == 6 and b.room_index == 6, "команди дали ту саму кімнату (SELECT 5 → NEXT → 6)")


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)
