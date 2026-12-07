class_name LockstepFrameSource
extends FrameSource
## Мережеве джерело кадрів (крок 7 P6, ADR-0014): кадри з Lockstep сесії. Щотіку бере ввід свого героя
## (input_provider), планує його в Lockstep на кадр F + input_delay разом з однією командою сесії з черги, шле пакет
## INPUT напарнику й повертає кадр, лише коли є ввід обох героїв (Lockstep.can_advance), інакше null — гра чекає.
##
## Команди сесії (пауза, перезапуск, вибір кімнати) їдуть у кадрі вводу: застосовуються на кадрі F + delay на обох ПК.
## В один кадр — одна команда; решта чекають наступних кадрів у порядку черги.
##
## Після кроку гри (on_frame_applied) хеш стану (GameFlow.state_hash) іде в Lockstep для звірки з напарником. При
## розбіжності — desynced: кадрів більше немає, гра стоїть (дамп і відтворення — крок 9).
##
## Пакети від напарника приймає NetSession.update() (до next_frame() того самого тіку).

## Розсинхрон виявлено на кадрі frame.
signal desync(frame: int)

var session: NetSession
var lock: Lockstep
## Callable без аргументів → словник вводу свого героя.
var input_provider: Callable
var desynced := false
## Тіки без кадру поспіль і всього (для налагоджувального рядка).
var stall_ticks := 0
var total_stalls := 0
var _pending: Array[Dictionary] = []
var _last_frame := -1


func _init(session_value: NetSession, provider: Callable) -> void:
	session = session_value
	lock = session.lockstep
	input_provider = provider
	lock.desync_detected.connect(_on_desync)


func queue_command(cmd: int, arg: int = 0) -> void:
	if cmd == NetProtocol.Cmd.NONE:
		return
	_pending.append({"cmd": cmd, "arg": arg})


## Скільки команд ще чекають свого кадру.
func pending_count() -> int:
	return _pending.size()


func next_frame() -> Variant:
	if desynced:
		return null
	if lock.wants_local_input():
		var c: Dictionary = _pending.pop_front() if not _pending.is_empty() else {"cmd": NetProtocol.Cmd.NONE, "arg": 0}
		lock.push_local(input_provider.call(), int(c.cmd), int(c.arg))
	session.send_input(lock.make_input_packet())
	if not lock.can_advance():
		stall_ticks += 1
		total_stalls += 1
		return null
	stall_ticks = 0
	var fr := lock.advance()
	_last_frame = int(fr.frame)
	return {"inputs": fr.inputs, "commands": fr.commands}


func on_frame_applied(flow: GameFlow) -> void:
	if _last_frame >= 0 and lock.wants_hash(_last_frame):
		lock.record_hash(_last_frame, flow.state_hash())


## Номер останнього ступленого кадру сесії (−1 — ще жодного).
func last_frame() -> int:
	return _last_frame


func _on_desync(frame: int) -> void:
	desynced = true
	desync.emit(frame)
