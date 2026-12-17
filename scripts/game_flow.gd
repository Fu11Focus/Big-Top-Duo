class_name GameFlow
extends RefCounted
## Стан сесії гри поверх Sim (крок 6 P6, ADR-0014): поточна кімната, пауза, відлік до наступної кімнати й застосування
## команд сесії (NetProtocol.Cmd). Без вузлів, часу рушія й вводу: усе йде лише з кадрів FrameSource, тож два GameFlow
## з тим самим потоком кадрів і команд дають той самий стан (тест tests/test_game_flow.gd) — і локально, і онлайн.
## main.gd лише подає кадри (step_frame) і малює те, що змінилось.
##
## Кімнати: 0..room_count-1 — послідовність гри (RoomSequence), room_count — пісочниця (тестова арена, лише F3).
##
## Команди з обох ПК (крок 8 P6). Кожна команда кадру несе slot — героя, чий гравець її дав (онлайн — роль ПК
## у Lockstep; локально — LocalFrameSource.LOCAL_SLOT). Правило конфлікту: усі команди кадру застосовуються, по черзі
## за слотом — спершу слот 0 (важкий), далі слот 1 (легкий), у межах слота — у порядку надходження. Порядок не
## залежить від того, хто хост, і однаковий на обох ПК, бо кадр (і його команди) у них той самий. Наслідки:
## PAUSE від обох в одному кадрі — пауза за слотом 0 (друга PAUSE нічого не міняє); PAUSE слота 0 і RESUME слота 1
## в одному кадрі — гра йде далі (RESUME останній); RESTART і SELECT_ROOM — кімната з останньої команди.
## Продовжити (RESUME) може будь-хто, не лише той, хто поставив паузу.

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
## Слот гравця, чия PAUSE поставила гру на паузу (−1 — не на паузі): кому відкрито меню, а кому — тост «напарник».
var pause_slot := -1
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
##  "restarted": bool — остання зміна кімнати була перезапуском, "pause_changed": bool,
##  "applied": [{slot, cmd, arg, changed}] — застосовані команди гравців у порядку застосування (changed — команда
##  щось змінила: повторна PAUSE чи чужий номер кімнати — ні); з цього main.gd показує тости про дії напарника,
##  "finished": bool — відлік після виконаного номера ОСТАННЬОЇ кімнати послідовності дійшов до кінця (гру пройдено:
##  екран гри показує фінал; сам GameFlow, як і раніше, переходить у першу кімнату). Лише опис кадру для малювання:
##  у стан, хеш і знімок не входить}.
func step_frame(frame: Dictionary) -> Dictionary:
	var result := _new_result()
	if not paused and next_room_in == 0:
		_apply(NetProtocol.Cmd.NEXT_ROOM, 0, result)
	for c: Dictionary in ordered_commands(frame.get("commands", [])):
		_apply(int(c.cmd), int(c.get("arg", 0)), result, int(c.get("slot", 0)))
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
func apply_command(cmd: int, arg: int = 0, slot: int = 0) -> Dictionary:
	var result := _new_result()
	_apply(cmd, arg, result, slot)
	return result


## Команди кадру в порядку застосування (правило конфлікту, див. опис класу): слот 0, далі слот 1, далі решта;
## у межах слота порядок надходження зберігається. Стабільно й без сортування рушія.
static func ordered_commands(commands: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for slot in 2:
		for c: Dictionary in commands:
			if int(c.get("slot", 0)) == slot:
				out.append(c)
	for c: Dictionary in commands:
		var s := int(c.get("slot", 0))
		if s != 0 and s != 1:
			out.append(c)
	return out


func _new_result() -> Dictionary:
	return {"stepped": false, "room_started": false, "restarted": false, "pause_changed": false, "applied": [],
			"finished": false}


## slot −1 — команда самого GameFlow (перехід після виконаного номера), у "applied" не потрапляє.
func _apply(cmd: int, arg: int, result: Dictionary, slot: int = -1) -> void:
	var changed := true
	match cmd:
		NetProtocol.Cmd.PAUSE:
			changed = not paused
			if changed:
				paused = true
				pause_slot = slot
				result.pause_changed = true
		NetProtocol.Cmd.RESUME:
			changed = paused
			if changed:
				paused = false
				pause_slot = -1
				result.pause_changed = true
		NetProtocol.Cmd.RESTART:
			_start_room(room_index)
			result.room_started = true
			result.restarted = true
		NetProtocol.Cmd.SELECT_ROOM:
			# Чужий номер (інша версія даних) — ігноруємо, а не падаємо
			changed = arg >= 0 and arg <= sandbox_index()
			if changed:
				_start_room(arg)
				result.room_started = true
				result.restarted = false
		NetProtocol.Cmd.NEXT_ROOM:
			# Після останньої кімнати — знову перша; з пісочниці теж на першу. Останню кімнату послідовності пройдено
			# по-справжньому (не вибір кімнати й не пісочниця) — позначаємо кадр для фінального екрана
			if room_count > 0 and room_index == room_count - 1:
				result.finished = true
			_start_room((room_index + 1) % room_count if room_index < room_count and room_count > 0 else 0)
			result.room_started = true
			result.restarted = false
		_:
			changed = false
	if slot >= 0:
		(result.applied as Array).append({"slot": slot, "cmd": cmd, "arg": arg, "changed": changed})


## Хеш стану сесії для звірки двох ПК (онлайн, Lockstep.record_hash): хеш Sim плюс кімната, пауза й відлік до
## наступної кімнати. Свій формат байтів і SHA-256 (перші 8 байтів), без hash() рушія: однаково на будь-якому ПК.
func state_hash() -> int:
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	buf.put_64(sim.state_hash())
	buf.put_32(room_index)
	buf.put_8(1 if paused else 0)
	buf.put_8(pause_slot)
	buf.put_32(next_room_in)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(buf.data_array)
	return ctx.finish().decode_s64(0)


## Повний стан сесії для відкату (P7, rollback): [room_index, paused, pause_slot, next_room_in, знімок Sim].
## Копія: подальші кадри її не змінюють.
func save_state() -> Array:
	return [room_index, paused, pause_slot, next_room_in, sim.snapshot()]


## Повертає сесію до стану save_state(). Якщо з того часу змінилась кімната — Sim будується заново тим самим
## шляхом, що й під час зміни кімнати (_start_room), а потім відновлюється зі знімка. Перезапуск тієї самої
## кімнати новий Sim не потребує: рівень той самий, а весь змінний стан (зокрема тайли) — у знімку.
## Повертає true, якщо об'єкт sim замінено новим (кімната перебудована): хто тримає посилання на sim, має його перечитати.
func load_state(state: Array) -> bool:
	var index: int = state[0]
	var rebuilt := index != room_index
	if rebuilt:
		_start_room(index)
	paused = state[1]
	pause_slot = state[2]
	next_room_in = state[3]
	sim.restore(state[4])
	return rebuilt


func _start_room(index: int) -> void:
	room_index = index
	sim = Sim.new(level_loader.call(index))
	next_room_in = -1
