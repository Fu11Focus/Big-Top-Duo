class_name SettingsMenu
extends RefCounted
## Логіка екрана налаштувань (без вузлів сцени — тестується напряму, tests/test_settings_menu.gd). Один і той самий
## екран відкривається з головного меню й з паузи; малює SettingsMenuView, а значення міняє й зберігає SettingsScreen
## (через автозавантаження Settings) — тут лише курсор і те, що гравець натиснув.
##
## Кнопки приходять станом «утримується зараз» раз на кадр фізики (60 Гц) від будь-якого пристрою (MenuInput):
## вгору/вниз — курсор, A — перемкнути налаштування під курсором або «Назад», B — назад. Start діє як A лише там,
## де він не має іншого значення (toggle_confirms): у паузі Start закриває паузу цілком, це робить RoomMenu.
## Натиснутий пункт спрацьовує після «відриву корінця» квитка (press_frames кадрів), як у решті меню.
##
## Миша — додаток: наведення переносить курсор (pointer_hover), клік — те саме, що A на пункті (pointer_click),
## клік по підказці «Назад» — те саме, що B (pointer_back).
##
## Новий пункт: значення в Item, ключ перекладу в ITEM_KEYS, дія в ACTIONS, місце в DEFAULT_ITEMS; що дія робить —
## у SettingsScreen.

enum Item { LANGUAGE, FULLSCREEN, REDUCED_MOTION, BACK }

## Ключі перекладу пунктів.
const ITEM_KEYS := {
	Item.LANGUAGE: "menu.settings.language",
	Item.FULLSCREEN: "menu.settings.fullscreen",
	Item.REDUCED_MOTION: "menu.settings.reduced_motion",
	Item.BACK: "menu.settings.back",
}
## Що пункт просить зробити (тип дії з update).
const ACTIONS := {
	Item.LANGUAGE: "language",
	Item.FULLSCREEN: "fullscreen",
	Item.REDUCED_MOTION: "reduced_motion",
	Item.BACK: "back",
}
## Пункти згори донизу.
const DEFAULT_ITEMS: Array[int] = [Item.LANGUAGE, Item.FULLSCREEN, Item.REDUCED_MOTION, Item.BACK]

var items: Array[int] = []
var cursor := 0
## Натиснутий пункт, що «відриває корінець» і ще не спрацював (−1 — жодного).
var pressed_item := -1
## Пристрої, що натиснули останній пункт (їм — коротка вібрація): id пристроїв або MenuInput.MOUSE.
var pressed_by: Array[String] = []
## Скільки кадрів натиснутий пункт показує відрив корінця, перш ніж спрацювати (тести логіки ставлять 0).
var press_frames := MenuInput.PRESS_FRAMES
## Чи Start вибирає пункт, як A (головне меню — так; пауза — ні: там Start закриває паузу).
var toggle_confirms := true
var _open := false
var _input := MenuInput.new()
var _press_left := 0
## Клік мишею по пункту з минулого кадру (−1 — кліку не було) і прохання «Назад» ззовні (Esc, клік по підказці).
var _clicked := -1
var _back_requested := false


func _init(menu_items: Array[int] = DEFAULT_ITEMS) -> void:
	items = menu_items.duplicate()


func is_open() -> bool:
	return _open


## Екран показано: курсор на першому пункті; кнопки, які ще тримають (ними сюди прийшли), нічого не натискають,
## доки їх не відпустять.
func open(buttons: Dictionary = {}, devices: Dictionary = {}) -> void:
	_open = true
	cursor = 0
	pressed_item = -1
	_clicked = -1
	_back_requested = false
	_input.prime(buttons, devices)


func close() -> void:
	_open = false
	pressed_item = -1
	_clicked = -1
	_back_requested = false


## Ключ перекладу пункту в рядку index і номер на корінці квитка (по порядку, з 1).
func item_key(index: int) -> String:
	return ITEM_KEYS[items[index]]


func number(index: int) -> int:
	return index + 1


## Миша навелась на пункт index: курсор переходить на нього (поки жоден пункт не натиснуто).
func pointer_hover(index: int) -> void:
	if _open and pressed_item < 0 and index >= 0 and index < items.size():
		cursor = index


## Клік мишею по пункту index: те саме, що A на ньому; спрацьовує в наступному update.
func pointer_click(index: int) -> void:
	if _open and pressed_item < 0 and index >= 0 and index < items.size():
		cursor = index
		_clicked = index


## «Назад» не кнопкою меню: клік по підказці «Назад» або Esc. Спрацьовує в наступному update.
func pointer_back() -> void:
	request_back()


func request_back() -> void:
	if _open:
		_back_requested = true


## Один кадр: стан кнопок (зведених і по пристроях) → що зробити.
## {"type": "none" | "language" | "fullscreen" | "reduced_motion" | "back"}. Після "back" екран закрито.
func update(buttons: Dictionary, devices: Dictionary = {}) -> Dictionary:
	var pressed := _input.edges(buttons, devices)
	var none := {"type": "none"}
	if not _open:
		return none
	if _back_requested or pressed.back:
		close()
		return {"type": "back"}
	if pressed_item >= 0:
		# Корінець відривається: чекаємо, решту вводу не приймаємо
		_press_left -= 1
		return _activate() if _press_left <= 0 else none
	if _clicked >= 0:
		var index := _clicked
		_clicked = -1
		return _press(index, [MenuInput.MOUSE])
	var step := _input.nav_step(pressed)
	if step != 0 and not items.is_empty():
		cursor = posmod(cursor + step, items.size())
	var by: Array[String] = []
	by.assign(_input.pressed_by.confirm)
	if toggle_confirms:
		for id: String in _input.pressed_by.toggle:
			if not by.has(id):
				by.append(id)
	if not by.is_empty() and not items.is_empty():
		return _press(cursor, by)
	return none


## Пункт натиснули: корінець відривається press_frames кадрів, потім пункт спрацьовує (_activate).
func _press(index: int, by: Array[String]) -> Dictionary:
	pressed_item = index
	pressed_by = by
	_press_left = press_frames
	return _activate() if press_frames <= 0 else {"type": "none"}


func _activate() -> Dictionary:
	var item := items[pressed_item]
	pressed_item = -1
	if item == Item.BACK:
		close()
	return {"type": ACTIONS[item]}
