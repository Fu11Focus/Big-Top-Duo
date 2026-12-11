class_name FrameSource
extends RefCounted
## Джерело кадрів гри (крок 6 P6, ADR-0014): звідки main.gd бере ввід героїв і команди сесії на черговий тік 60 Гц.
## Кадр — {"inputs": [ввід слота 0, ввід слота 1], "commands": [{slot, cmd, arg}]} (як Lockstep.advance(), без frame).
## null — цього тіку кадру немає (онлайн: чекаємо пакет напарника), Sim не крокує й команди не застосовуються.
## Локальна гра — LocalFrameSource; мережева (через Lockstep) — LockstepFrameSource; rollback (P7) —
## RollbackFrameSource. Сам FrameSource кадрів не дає ніколи: так гра стоїть, поки онлайн-сесія ще з'єднується чи
## обирає ролі.
##
## Тік гри — step(flow) (P7 крок 5): усе, що за цей тік сталося з GameFlow, списком записів кадрів. Типова реалізація —
## «один кадр за тік» поверх next_frame()/on_frame_applied() (локальна гра й lockstep без змін). Rollback перевизначає
## step(): за один тік — відкат, повтор кількох кадрів і новий кадр, усе до рендера.

## Команда сесії (NetProtocol.Cmd) з цього ПК: застосується на межі одного з наступних кадрів (локально — найближчого).
func queue_command(_cmd: int, _arg: int = 0) -> void:
	pass


## Наступний кадр або null, якщо його ще немає.
func next_frame() -> Variant:
	return null


## Кадр, щойно повернутий next_frame(), застосовано до flow (після GameFlow.step_frame): онлайн рахує тут хеш стану.
func on_frame_applied(_flow: GameFlow) -> void:
	pass


## Тік гри над flow. Повертає список записів симульованих кадрів у порядку симуляції — формат
## RollbackSession.effects: {"frame": номер кадру сесії (−1 — невідомий), "replay": повтор після відкату,
## "confirmed": ввід обох відомий, "result": результат GameFlow.step_frame, "events": події Sim цього кадру (порожньо,
## якщо Sim не ступив)}. Порожній список — цього тіку кадру немає.
## Що з цього показувати гравцю (дедуп повторів, підтвердження важливих подій, синхронізація sim до подій) —
## вирішує FramePresenter.
func step(flow: GameFlow) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var frame: Variant = next_frame()
	if frame == null:
		return out
	var result := flow.step_frame(frame)
	on_frame_applied(flow)
	var events: Array[Dictionary] = []
	if result.stepped:
		events = flow.sim.events
	out.append({"frame": -1, "replay": false, "confirmed": true, "result": result, "events": events})
	return out



## Останній кадр сесії, чий стан остаточний (ввід обох відомий, повтор, якщо був потрібен, уже зроблено), після
## останнього step(): до нього FramePresenter показує відкладені важливі події. −1 — немає. Локальна гра й lockstep
## дають лише остаточні записи (confirmed = true), тож їм це не потрібно.
func confirmed_frame() -> int:
	return -1
