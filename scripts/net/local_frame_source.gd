class_name LocalFrameSource
extends FrameSource
## Локальне джерело кадрів: кадр є на кожному тіку. Ввід героїв дає input_provider (у грі —
## [input.player_input(0), input.player_input(1)]), команди — черга queue_command, що вся йде в найближчий кадр.
## Так локальна гра й онлайн застосовують команди одним шляхом (GameFlow.step_frame), лише онлайн — із затримкою.

## Слот у записі команди: локально команду дає «цей ПК», а не конкретний герой.
const LOCAL_SLOT := 0

## Callable без аргументів → Array з двох словників вводу (порядок слотів Sim).
var input_provider: Callable
var _pending: Array[Dictionary] = []


func _init(provider: Callable) -> void:
	input_provider = provider


func queue_command(cmd: int, arg: int = 0) -> void:
	if cmd == NetProtocol.Cmd.NONE:
		return
	_pending.append({"slot": LOCAL_SLOT, "cmd": cmd, "arg": arg})


## Скільки команд чекає найближчого кадру (для тестів).
func pending_count() -> int:
	return _pending.size()


func next_frame() -> Variant:
	var commands := _pending
	_pending = []
	return {"inputs": input_provider.call(), "commands": commands}
