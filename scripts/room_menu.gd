class_name RoomMenu
extends RefCounted
## Логіка меню паузи з вибором кімнати (без вузлів сцени — тестується напряму, tests/test_room_menu.gd).
## Кнопки приходять станом «утримується зараз» раз на кадр фізики (60 Гц); фронти й автоповтор рахує саме меню.
## Сторінки: пауза («Продовжити», «Кімнати») → список кімнат послідовності. Start/P — відкрити й закрити звідусіль,
## A — вибрати, B — назад. Симуляцію меню не чіпає: main.gd просто не крокує Sim, поки меню відкрите.

enum Page { CLOSED, PAUSE, ROOMS }
enum PauseItem { RESUME, ROOMS }

## Ключі перекладу пунктів сторінки паузи (у порядку PauseItem).
const PAUSE_KEYS: Array[String] = ["menu.pause.resume", "menu.pause.rooms"]
## Через скільки кадрів утримання вгору/вниз курсор починає бігти сам (24 кадри = 0,4 с).
const REPEAT_DELAY := 24
## Раз на скільки кадрів курсор робить крок, поки вгору/вниз утримується далі (6 кадрів = 10 рядків за секунду).
const REPEAT_EVERY := 6
## Кнопки меню: up, down — навігація; confirm (A), back (B), toggle (Start) — дії.
const BUTTONS: Array[String] = ["up", "down", "confirm", "back", "toggle"]

var page := Page.CLOSED
var pause_cursor := 0
## Курсор у списку кімнат: номер у послідовності.
var room_cursor := 0
var room_count := 0
var _prev := {}
var _held_frames := 0
## Меню щойно закрили, а якусь його кнопку ще тримають. У грі A — стрибок, B — удар пузом, а на клавіатурі
## W/↑ і S/↓ — теж стрибок і удар, тож гра стоїть, доки не відпустять усі кнопки меню (див. blocks_game).
var _release_wait := false


func is_open() -> bool:
	return page != Page.CLOSED


## Відкриває паузу; курсор списку кімнат стає на поточну кімнату.
func open(current_room: int, count: int) -> void:
	page = Page.PAUSE
	pause_cursor = PauseItem.RESUME
	room_count = count
	room_cursor = clampi(current_room, 0, maxi(0, count - 1))
	_held_frames = 0


func close() -> void:
	page = Page.CLOSED
	_release_wait = true


## Чи гра цього кадру стоїть і не отримує ввід: меню відкрите або після закриття ще тримають будь-яку його кнопку
## (вибір, назад, Start чи навігацію). Питати після update() того ж кадру.
func blocks_game() -> bool:
	return is_open() or _release_wait


## Один кадр: стан кнопок → що зробити грі. {"type": "none" | "opened" | "resume" | "select", "room": номер}.
## current_room і count потрібні лише для відкриття.
func update(buttons: Dictionary, current_room: int, count: int) -> Dictionary:
	var pressed := {}
	for b in BUTTONS:
		var now: bool = buttons.get(b, false)
		pressed[b] = now and not _prev.get(b, false)
		_prev[b] = now
	if _release_wait and not is_open():
		_release_wait = _any_held(buttons)
	var none := {"type": "none"}
	if pressed.toggle:
		if is_open():
			close()
			return {"type": "resume"}
		open(current_room, count)
		return {"type": "opened"}
	if not is_open():
		return none
	var step := _nav_step(buttons, pressed)
	match page:
		Page.PAUSE:
			pause_cursor = posmod(pause_cursor + step, PAUSE_KEYS.size())
			if pressed.back:
				close()
				return {"type": "resume"}
			if pressed.confirm:
				if pause_cursor == PauseItem.RESUME:
					close()
					return {"type": "resume"}
				page = Page.ROOMS
		Page.ROOMS:
			if room_count > 0:
				room_cursor = posmod(room_cursor + step, room_count)
			if pressed.back:
				page = Page.PAUSE
				pause_cursor = PauseItem.ROOMS
			elif pressed.confirm and room_count > 0:
				close()
				return {"type": "select", "room": room_cursor}
	return none


func _any_held(buttons: Dictionary) -> bool:
	for b in BUTTONS:
		if buttons.get(b, false):
			return true
	return false


## Крок курсора цього кадру: −1, 0 чи +1 (натискання — одразу, утримання — з автоповтором).
func _nav_step(buttons: Dictionary, pressed: Dictionary) -> int:
	var dir := (1 if buttons.get("down", false) else 0) - (1 if buttons.get("up", false) else 0)
	if dir == 0:
		_held_frames = 0
		return 0
	if pressed.up or pressed.down:
		_held_frames = 0
		return dir
	_held_frames += 1
	if _held_frames >= REPEAT_DELAY and (_held_frames - REPEAT_DELAY) % REPEAT_EVERY == 0:
		return dir
	return 0
