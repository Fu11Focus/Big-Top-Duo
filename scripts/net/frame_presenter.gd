class_name FramePresenter
extends RefCounted
## Що з тіку джерела кадрів показати гравцю (P7 крок 5): чиста логіка без вузлів, її використовують main.gd
## (_physics_process) і tests/test_rollback_frames.gd. Пам'ятає, яку sim і кімнату зараз показує гра.
##
## present(flow, records) повертає план тіку в порядку виконання:
## 1. room — що зробити з показаною sim, до будь-яких подій: NONE; ROOM — нова кімната (показаний запис почав кімнату
##    або повтор rollback змінив кімнату): main робить _on_room_started (і _on_restarted, якщо restarted); REBIND —
##    flow.sim новий об'єкт тієї самої кімнати (відкат через перезапуск чи вибір кімнати, повтор знову створив Sim):
##    лише перечитати посилання, без скидання камери, тостів і візуального стану.
##    Події кадрів посилаються на об'єкти flow.sim після тіку (рівень, полиці, зірки), тож sim синхронізується раніше
##    за події: інакше після зміни кімнати в повторі події нового кадру індексували б старий рівень.
## 2. frames — показані кадри по порядку: [{frame, applied — застосовані команди (для CommandTracker), stepped,
##    events}].
##    Лише записи без повтору: кожен кадр сесії вперше симулюється як новий рівно раз, тож показані — кожен кадр по
##    разу. Застосовані команди в повторі ті самі, що й уперше (команди лише з підтверджених кадрів, command_lead).
##    Події Sim, що з'явились чи зникли лише в повторі, не показуються — дедуп і досилання — крок 6 P7.

enum Room { NONE, REBIND, ROOM }

## Що зараз показано: sim (об'єкт) і номер кімнати.
var shown_sim: Sim
var shown_room := -1


## Гра показала кімнату flow (main.gd _on_room_started).
func show_room(flow: GameFlow) -> void:
	shown_sim = flow.sim
	shown_room = flow.room_index


## План тіку (див. опис класу): {"room": Room, "restarted": bool, "frames": [{frame, applied, stepped, events}]}.
## Оновлює shown_sim і shown_room на flow.sim / flow.room_index.
func present(flow: GameFlow, records: Array[Dictionary]) -> Dictionary:
	var room := Room.NONE
	var restarted := false
	var frames: Array[Dictionary] = []
	for r in shown_records(records):
		var result: Dictionary = r.result
		if result.room_started:
			room = Room.ROOM
			restarted = result.restarted
		frames.append({"frame": r.frame, "applied": result.applied, "stepped": result.stepped, "events": r.events})
	if room == Room.NONE and flow.sim != shown_sim:
		room = Room.REBIND if flow.room_index == shown_room else Room.ROOM
	if room != Room.NONE:
		show_room(flow)
	return {"room": room, "restarted": restarted, "frames": frames}


## Записи без повторів після відкату.
static func shown_records(records: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in records:
		if not r.replay:
			out.append(r)
	return out
