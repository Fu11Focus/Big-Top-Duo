class_name MainMenu
extends RefCounted
## Логіка головного меню (без вузлів сцени — тестується напряму, tests/test_main_menu.gd). Малює MainMenuView,
## стани застосунку перемикає app.gd. Кнопки приходять станом «утримується зараз» раз на кадр фізики (60 Гц) від
## будь-якого пристрою (InputManager.menu_buttons і menu_devices): вгору/вниз — курсор, A або Start — вибрати,
## B — назад (на головній сторінці йти нікуди, тож нічого не робить; знадобиться вкладеним сторінкам).
##
## Вибраний пункт спрацьовує не одразу: спершу квиток «відриває корінець» (press_frames), далі чекаємо, доки
## пристрій, який його вибрав, відпустить кнопки, що в грі щось роблять (HOLD_BUTTONS): A — стрибок і приєднання до
## слота, Start — пауза, «вгору» на клавіатурі — теж стрибок. Чужі пристрої й решта кнопок не затримують; довше за
## RELEASE_TIMEOUT не чекаємо взагалі — гра сама не реагує на кнопки, які тримали ще до її початку
## (GameScreen._ready: MenuInput.prime, InputManager.prime).
##
## Миша — додаток до геймпада й клавіатури: наведення переносить курсор (pointer_hover), клік лівою вибирає пункт
## (pointer_click, спрацьовує на наступному кадрі update). Індекси подає MainMenuView.
##
## Недоступний пункт (set_disabled: наприклад, «Грати онлайн» без Steam) показано тьмяним із поясненням; курсор
## його перескакує, вибрати його не можна ні кнопкою, ні мишею.
##
## Новий пункт: значення в Item, ключ перекладу в ITEM_KEYS, дія в ACTIONS — і додати його в список items
## (app.gd вирішує, які пункти показати; заглушок без дії в меню немає).

enum Item { PLAY_LOCAL, PLAY_ONLINE, CONTROLS, SETTINGS, QUIT }

## Ключі перекладу пунктів.
const ITEM_KEYS := {
	Item.PLAY_LOCAL: "menu.main.play_local",
	Item.PLAY_ONLINE: "menu.main.play_online",
	Item.CONTROLS: "menu.main.controls",
	Item.SETTINGS: "menu.main.settings",
	Item.QUIT: "menu.main.quit",
}
## Що пункт просить у застосунку (тип дії з update).
const ACTIONS := {
	Item.PLAY_LOCAL: "play_local",
	Item.PLAY_ONLINE: "play_online",
	Item.CONTROLS: "controls",
	Item.SETTINGS: "settings",
	Item.QUIT: "quit",
}
## Пункти за замовчуванням, згори донизу.
const DEFAULT_ITEMS: Array[int] = [Item.PLAY_LOCAL, Item.PLAY_ONLINE, Item.CONTROLS, Item.SETTINGS, Item.QUIT]
## Кнопки, відпускання яких чекає вибраний пункт: у грі вони одразу щось зробили б.
const HOLD_BUTTONS: Array[String] = ["confirm", "toggle", "up"]
## Скільки кадрів щонайбільше вибраний пункт чекає відпускання кнопок (30 кадрів = 0,5 с): кнопка, що «залипла»,
## не повинна лишити гравця в меню назавжди.
const RELEASE_TIMEOUT := 30

## Пункти меню згори донизу (значення Item).
var items: Array[int] = []
var cursor := 0
## Пункт, який вибрали й який чекає (відрив корінця, відпускання кнопок); −1 — нічого не вибрано.
var chosen := -1
## Пристрої, що вибрали пункт (id з InputManager.menu_devices або MenuInput.MOUSE): їм — вібрація, їхнього
## відпускання чекаємо.
var chosen_by: Array[String] = []
## Скільки кадрів вибраний пункт щонайменше показує відрив корінця, перш ніж спрацювати.
var press_frames := MenuInput.PRESS_FRAMES
## Недоступні пункти: значення Item → ключ перекладу пояснення.
var _disabled := {}
var _input := MenuInput.new()
var _wait_frames := 0
## Пункт, по якому клацнули мишею з минулого кадру (−1 — кліку не було).
var _clicked := -1


func _init(menu_items: Array[int] = DEFAULT_ITEMS) -> void:
	items = menu_items.duplicate()


## Меню показано заново (старт застосунку, повернення з гри): курсор на першому доступному пункті; кнопки, які ще
## тримають (ними щойно вийшли з гри або вони «залипли»), нічого не натискають і курсор не ведуть, доки їх не відпустять.
func open(buttons: Dictionary = {}, devices: Dictionary = {}) -> void:
	chosen = -1
	_clicked = -1
	cursor = 0
	if not is_enabled(cursor):
		cursor = _next_enabled(cursor, 1)
	_input.prime(buttons, devices)


## Поставити курсор на пункт item, якщо він є й доступний (повернулись з екрана, куди цей пункт вів).
func focus_item(item: int) -> void:
	var index := items.find(item)
	if is_enabled(index):
		cursor = index


## Ключ перекладу пункту в рядку index.
func item_key(index: int) -> String:
	return ITEM_KEYS[items[index]]


## Номер пункту на корінці квитка: по порядку пунктів меню, з 1.
func number(index: int) -> int:
	return index + 1


## Зробити пункт недоступним із поясненням (ключ перекладу) або знову доступним (reason_key "").
func set_disabled(item: int, reason_key: String) -> void:
	if reason_key == "":
		_disabled.erase(item)
	else:
		_disabled[item] = reason_key
	if not is_enabled(cursor):
		cursor = _next_enabled(cursor, 1)


## Чи можна вибрати пункт у рядку index.
func is_enabled(index: int) -> bool:
	return index >= 0 and index < items.size() and not _disabled.has(items[index])


## Ключ перекладу пояснення, чому пункт у рядку index недоступний ("" — доступний).
func reason_key(index: int) -> String:
	return _disabled.get(items[index], "")


## Миша навелась на пункт index: курсор переходить на нього (поки пункт не вибрано; недоступний — ні).
func pointer_hover(index: int) -> void:
	if chosen < 0 and is_enabled(index):
		cursor = index


## Клік мишею по пункту index: вибір, як A на ньому; спрацьовує в наступному update.
func pointer_click(index: int) -> void:
	if chosen < 0 and is_enabled(index):
		cursor = index
		_clicked = index


## Один кадр: стан кнопок (зведених і по пристроях) → що зробити застосунку.
## {"type": "none" | "play_local" | "play_online" | "controls" | "settings" | "quit"}.
func update(buttons: Dictionary, devices: Dictionary = {}) -> Dictionary:
	var pressed := _input.edges(buttons, devices)
	var none := {"type": "none"}
	if chosen >= 0:
		_wait_frames += 1
		if _wait_frames < press_frames or (_wait_frames < RELEASE_TIMEOUT and _chooser_holds()):
			return none
		var action: String = ACTIONS[items[chosen]]
		chosen = -1
		return {"type": action}
	if items.is_empty():
		return none
	if _clicked >= 0:
		# Клік мишею: кнопок геймпада ніхто не тримає, чекати відпускання нічого
		_choose(_clicked, [MenuInput.MOUSE])
		_clicked = -1
		return none
	var step := _input.nav_step(pressed)
	if step != 0:
		cursor = _next_enabled(cursor, step)
	if (pressed.confirm or pressed.toggle) and is_enabled(cursor):
		var by: Array[String] = []
		for b: String in ["confirm", "toggle"]:
			for id: String in _input.pressed_by[b]:
				if not by.has(id):
					by.append(id)
		_choose(cursor, by)
	return none


func _choose(index: int, by: Array[String]) -> void:
	chosen = index
	chosen_by = by
	_wait_frames = 0


## Найближчий доступний пункт від from у напрямку dir (через край); якщо доступних немає — from.
func _next_enabled(from: int, dir: int) -> int:
	for i in range(1, items.size() + 1):
		var index := posmod(from + dir * i, items.size())
		if is_enabled(index):
			return index
	return from


func _chooser_holds() -> bool:
	for id in chosen_by:
		if _input.device_holds(id, HOLD_BUTTONS):
			return true
	return false
