class_name FrameSource
extends RefCounted
## Джерело кадрів гри (крок 6 P6, ADR-0014): звідки main.gd бере ввід героїв і команди сесії на черговий тік 60 Гц.
## Кадр — {"inputs": [ввід слота 0, ввід слота 1], "commands": [{slot, cmd, arg}]} (як Lockstep.advance(), без frame).
## null — цього тіку кадру немає (онлайн: чекаємо пакет напарника), Sim не крокує й команди не застосовуються.
## Локальна гра — LocalFrameSource; мережева (через Lockstep) — LockstepFrameSource. Сам FrameSource кадрів не дає
## ніколи: так гра стоїть, поки онлайн-сесія ще з'єднується чи обирає ролі.


## Команда сесії (NetProtocol.Cmd) з цього ПК: застосується на межі одного з наступних кадрів (локально — найближчого).
func queue_command(_cmd: int, _arg: int = 0) -> void:
	pass


## Наступний кадр або null, якщо його ще немає.
func next_frame() -> Variant:
	return null


## Кадр, щойно повернутий next_frame(), застосовано до flow (після GameFlow.step_frame): онлайн рахує тут хеш стану.
func on_frame_applied(_flow: GameFlow) -> void:
	pass
