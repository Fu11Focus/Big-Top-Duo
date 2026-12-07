class_name GameFlow
extends RefCounted
## Стан сесії гри поверх Sim (крок 6 P6, ADR-0014): поточна кімната, пауза, відлік до наступної кімнати й застосування
## команд сесії (NetProtocol.Cmd). Без вузлів, часу рушія й вводу: усе йде лише з кадрів FrameSource, тож два GameFlow
## з тим самим потоком кадрів і команд дають той самий стан (тест tests/test_game_flow.gd) — і локально, і онлайн.
## main.gd лише подає кадри (step_frame) і малює те, що змінилось.
##
## Кімнати: 0..room_count-1 — послідовність гри (RoomSequence), room_count — пісочниця (тестова арена, лише F3).

## Скільки кроків Sim святкуємо виконаний номер, перш ніж перейти до наступної кімнати (120 = 2 с при 60 Гц).
## Рахуються лише кроки Sim: на паузі відлік стоїть.
const NEXT_ROOM_FRAMES := 120

## Callable(index: int) -> LevelData: рівень кімнати за номером (зокрема пісочниці, index == room_count).
var level_loader: Callable
## Скільки кімнат у послідовності (без пісочниці).
var room_count := 0
var sim: Sim
var room_index := 0
## Пауза (меню відкрите в будь-кого): Sim не крокує, відлік до наступної кімнати стоїть; команди застосовуються.
var paused := false
## Скільки ще кроків Sim до переходу в наступну кімнату; −1 — номер ще не виконано.
var next_room_in := -1


func _init(loader: Callable, count: int, start_index: int = 0) -> void:
	level_loader = loader
	room_count = count
	_start_room(start_index)


## GameFlow над послідовністю гри: кімнати RoomSequence, пісочниця — LevelData.test_level().
static func from_sequence(seq: RoomSequence, start_index: int = 0) -> GameFlow:
	var loader := func(index: int) -> LevelData:
		return seq.load_level(index) if index < seq.size() else LevelData.test_level()
	return GameFlow.new(loader, seq.size(), start_index)


## Номер пісочниці.
func sandbox_index() -> int:
	return room_count


## Один кадр гри на межі тіку: спершу перехід до наступної кімнати, якщо відлік дійшов до нуля, далі команди кадру
## в порядку надходження, далі крок Sim (якщо не пауза). Повертає, що змінилось, для малювання:
## {"stepped": bool — Sim ступив (події в sim.events), "room_started": bool — кімната почалась заново (новий sim),
##  "restarted": bool — остання зміна кімнати була перезапуском, "pause_changed": bool}.
func step_frame(frame: Dictionary) -> Dictionary:
	var result := {"stepped": false, "room_started": false, "restarted": false, "pause_changed": false}
	if not paused and next_room_in == 0:
		_apply(NetProtocol.Cmd.NEXT_ROOM, 0, result)
	for c: Dictionary in frame.get("commands", []):
		_apply(int(c.cmd), int(c.get("arg", 0)), result)
	if paused:
		return result
	sim.step(frame.inputs)
	result.stepped = true
	if next_room_in > 0:
		next_room_in -= 1
	for e in sim.events:
		if e.type == "room_complete":
			next_room_in = NEXT_ROOM_FRAMES
	return result


## Застосовує одну команду сесії поза кадром (для тестів і інструментів); у грі команди йдуть через step_frame.
func apply_command(cmd: int, arg: int = 0) -> Dictionary:
	var result := {"stepped": false, "room_started": false, "restarted": false, "pause_changed": false}
	_apply(cmd, arg, result)
	return result


func _apply(cmd: int, arg: int, result: Dictionary) -> void:
	match cmd:
		NetProtocol.Cmd.PAUSE:
			if not paused:
				paused = true
				result.pause_changed = true
		NetProtocol.Cmd.RESUME:
			if paused:
				paused = false
				result.pause_changed = true
		NetProtocol.Cmd.RESTART:
			_start_room(room_index)
			result.room_started = true
			result.restarted = true
		NetProtocol.Cmd.SELECT_ROOM:
			if arg < 0 or arg > sandbox_index():
				return # чужий номер (інша версія даних) — ігноруємо, а не падаємо
			_start_room(arg)
			result.room_started = true
			result.restarted = false
		NetProtocol.Cmd.NEXT_ROOM:
			# Після останньої кімнати — знову перша; з пісочниці теж на першу
			_start_room((room_index + 1) % room_count if room_index < room_count and room_count > 0 else 0)
			result.room_started = true
			result.restarted = false


## Хеш стану сесії для звірки двох ПК (онлайн, Lockstep.record_hash): хеш Sim плюс кімната, пауза й відлік до
## наступної кімнати. Свій формат байтів і SHA-256 (перші 8 байтів), без hash() рушія: однаково на будь-якому ПК.
func state_hash() -> int:
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	buf.put_64(sim.state_hash())
	buf.put_32(room_index)
	buf.put_8(1 if paused else 0)
	buf.put_32(next_room_in)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(buf.data_array)
	return ctx.finish().decode_s64(0)


func _start_room(index: int) -> void:
	room_index = index
	sim = Sim.new(level_loader.call(index))
	next_room_in = -1
