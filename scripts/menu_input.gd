class_name MenuInput
extends RefCounted
## Спільний ввід меню (MainMenu, RoomMenu), без вузлів сцени: з кнопок станом «утримується зараз» (раз на кадр
## фізики, 60 Гц) рахує фронти натискань і крок курсора з автоповтором.
##
## Кнопки рахуються окремо для кожного пристрою (InputManager.menu_devices: id → кнопки), якщо їх передано: кнопка
## чи вісь, що «залипла» на одному пристрої (кермо, джойстик-важіль, віртуальний геймпад із віссю ±1 у спокої),
## не заважає натискати ту саму кнопку з іншого. Без пристроїв — один умовний пристрій зі зведених кнопок.
##
## Кнопки, які вже тримали, коли меню відкрилось (prime), не діють, доки їх не відпустять: ні фронту, ні автоповтору.
## Так само з пристроєм, який підключили (або який уперше з'явився) вже під час роботи меню: те, що на ньому
## утримується в цю мить, заглушене.

## Через скільки кадрів утримання вгору/вниз курсор починає бігти сам (24 кадри = 0,4 с).
const REPEAT_DELAY := 24
## Раз на скільки кадрів курсор робить крок, поки вгору/вниз утримується далі (6 кадрів = 10 рядків за секунду).
const REPEAT_EVERY := 6
## Кнопки меню: up, down — навігація; confirm (A), back (B), toggle (Start) — дії.
const BUTTONS: Array[String] = ["up", "down", "confirm", "back", "toggle"]
## Умовний пристрій, коли кнопки передано зведеними (тести, виклики без пристроїв).
const MERGED := ""
## Миша як окремий «пристрій» у списках того, хто натиснув (pressed_by): клік — не кнопка геймпада.
const MOUSE := "mouse"
## Скільки кадрів натиснутий пункт-квиток «відриває корінець», перш ніж спрацювати (9 кадрів = 0,15 с,
## UiTokens.TICKET_TEAR_TIME).
const PRESS_FRAMES := 9

## Кнопки цього кадру, зведені з усіх пристроїв, без заглушених (тих, що тримають від prime): кнопка → bool.
var held := {}
## Хто натиснув кнопку цього кадру: кнопка → Array[String] id пристроїв.
var pressed_by := {}
## Минулий кадр кожного пристрою: id → {кнопка → bool} (уже без заглушених).
var _prev := {}
## Заглушені кнопки кожного пристрою (тримали на момент prime): id → {кнопка → true}.
var _muted := {}
var _held_frames := 0
## Меню вже читало кнопки (edges чи prime): пристрій, якого досі не було, вважається щойно підключеним.
var _started := false


## Фронти цього кадру: кнопка → чи натиснута саме зараз хоч на одному пристрої (на ньому минулого кадру не
## утримувалась). buttons — зведені кнопки; devices — ті самі кнопки по пристроях (порожньо — лише зведені).
func edges(buttons: Dictionary, devices: Dictionary = {}) -> Dictionary:
	var sources := _sources(buttons, devices)
	var pressed := {}
	for b in BUTTONS:
		pressed[b] = false
		held[b] = false
		pressed_by[b] = [] as Array[String]
	for id: String in sources:
		if _started and not _prev.has(id):
			_mute_held(id, sources[id]) # підключили посеред меню: утримане на ньому не діє, доки не відпустять
		var now := _unmuted(id, sources[id])
		var before: Dictionary = _prev.get(id, {})
		for b in BUTTONS:
			if now[b]:
				held[b] = true
				if not before.get(b, false):
					pressed[b] = true
					(pressed_by[b] as Array[String]).append(id)
		_prev[id] = now
	for id: String in _prev.keys():
		if not sources.has(id): # пристрій відключили: перепідключений починає з чистого стану
			_prev.erase(id)
			_muted.erase(id)
	_started = true
	return pressed


## Меню відкрилось, а якісь кнопки вже тримають (ними сюди прийшли або вони «залипли»): запам'ятати їх як
## заглушені — не дадуть ні фронту, ні автоповтору, доки їх не відпустять і не натиснуть знову.
func prime(buttons: Dictionary, devices: Dictionary = {}) -> void:
	_prev.clear()
	_muted.clear()
	_held_frames = 0
	_started = true
	var sources := _sources(buttons, devices)
	for id: String in sources:
		_mute_held(id, sources[id])


func _mute_held(id: String, state: Dictionary) -> void:
	var muted := {}
	for b in BUTTONS:
		if state.get(b, false):
			muted[b] = true
	_muted[id] = muted
	_prev[id] = {}


## Чи утримує пристрій id хоч одну з кнопок names (заглушені не рахуються). Питати після edges() того ж кадру.
func device_holds(id: String, names: Array[String]) -> bool:
	var state: Dictionary = _prev.get(id, {})
	for b in names:
		if state.get(b, false):
			return true
	return false


## Крок курсора цього кадру: −1, 0 чи +1 (натискання — одразу, утримання — з автоповтором).
## pressed — фронти цього ж кадру (edges).
func nav_step(pressed: Dictionary) -> int:
	var dir := (1 if held.get("down", false) else 0) - (1 if held.get("up", false) else 0)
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


## Скинути лік автоповтору (меню щойно відкрили).
func reset_repeat() -> void:
	_held_frames = 0


## Чи утримується зараз хоч одна кнопка меню (заглушені не рахуються). Питати після edges() того ж кадру.
func any_held() -> bool:
	for b in BUTTONS:
		if held.get(b, false):
			return true
	return false


func _sources(buttons: Dictionary, devices: Dictionary) -> Dictionary:
	return devices if not devices.is_empty() else {MERGED: buttons}


## Кнопки пристрою без заглушених; заглушена кнопка оживає, щойно її відпустили.
func _unmuted(id: String, state: Dictionary) -> Dictionary:
	var muted: Dictionary = _muted.get(id, {})
	var out := {}
	for b in BUTTONS:
		var now: bool = state.get(b, false)
		if muted.has(b):
			if now:
				now = false
			else:
				muted.erase(b)
		out[b] = now
	return out
