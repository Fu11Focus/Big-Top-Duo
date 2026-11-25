class_name HoldButton
extends RefCounted
## Розрізняє коротке натискання й утримання однієї кнопки (суто інтерфейс, не Sim).
## Коротке натискання спрацьовує на ВІДПУСКАННІ й лише якщо кнопку відпустили швидко;
## утримання — щойно кнопку протримали HOLD_TIME. Проміжок між ними — «передумав»:
## нічого не стається, тож обірвана спроба утримання не перетворюється на коротке натискання.

enum Event { NONE, TAP, HOLD }

## Скільки секунд тримати кнопку, щоб спрацювало утримання (перезапуск кімнати).
const HOLD_TIME := 1.0
## Найдовше натискання, яке ще вважається коротким, с. Довше й відпущене до HOLD_TIME — скасування.
const TAP_MAX := 0.3

var held_time := 0.0
var _down := false
var _fired := false


## Викликати щокроку зі станом кнопки; dt — тривалість кроку, с. Повертає подію цього кроку.
func update(pressed: bool, dt: float) -> Event:
	if pressed:
		if not _down:
			_down = true
			_fired = false
			held_time = 0.0
			return Event.NONE
		held_time += dt
		if not _fired and held_time >= HOLD_TIME:
			_fired = true
			return Event.HOLD
		return Event.NONE
	var was_tap := _down and not _fired and held_time < TAP_MAX
	_down = false
	_fired = false
	held_time = 0.0
	return Event.TAP if was_tap else Event.NONE


## Заповнення індикатора 0..1. Поки натискання може виявитися коротким — 0, щоб індикатор
## не блимав від кожного «вийти»; після спрацювання — теж 0 (до наступного натискання).
func progress() -> float:
	if not _down or _fired or held_time < TAP_MAX:
		return 0.0
	return clampf((held_time - TAP_MAX) / (HOLD_TIME - TAP_MAX), 0.0, 1.0)
