class_name FinaleMenu
extends RefCounted
## Логіка фінального екрана «Дякуємо за гру» (без вузлів сцени — тестується напряму, tests/test_finale.gd; малює
## FinaleView). Екран локальний: гра (main.gd) показує його поверх себе, коли пройдено останню кімнату послідовності,
## і в онлайні кожен ПК робить це сам за тим самим детермінованим кадром (FramePresenter, plan.finished) — команд
## сесії екран не дає й напарнику нічого не шле.
##
## Один пункт — «У головне меню». Кнопки приходять станом «утримується зараз» раз на кадр фізики (60 Гц) від
## будь-якого пристрою (MenuInput): A або Start — вибрати. Миша — додаток: клік по квитку — те саме, що A.
## Захист від випадкового натискання: фінал з'являється сам, а гравці в цю мить якраз тиснуть кнопки гри (стрибок —
## та сама A). Тому кнопки, які вже тримають, не діють, доки їх не відпустять (prime), а перші input_guard кадрів
## не діє взагалі нічого — ні натискання, ні клік.
## Натиснутий пункт спрацьовує після «відриву корінця» квитка (press_frames кадрів), як у решті меню.

const TITLE_KEY := "menu.finale.title"
const TEXT_KEY := "menu.finale.text"
const ITEM_KEY := "menu.finale.to_menu"
## Скільки кадрів після появи фіналу кнопки й кліки не діють (30 кадрів = 0,5 с): менше — фінал закривається від
## натискання, яке гравець почав ще в кімнаті; більше — екран здається завислим.
const INPUT_GUARD := 30

## Пункт натиснуто, корінець відривається, дія ще не спрацювала.
var pressed := false
## Пристрої, що натиснули пункт (їм — коротка вібрація): id пристроїв або MenuInput.MOUSE.
var pressed_by: Array[String] = []
## Налаштування затримок, кадрів (тести логіки ставлять 0).
var press_frames := MenuInput.PRESS_FRAMES
var input_guard := INPUT_GUARD
var _open := false
var _input := MenuInput.new()
var _frames := 0
var _press_left := 0
var _clicked := false


func is_open() -> bool:
	return _open


## Фінал показано. Кнопки, які ще тримають, нічого не натискають, доки їх не відпустять.
func open(buttons: Dictionary = {}, devices: Dictionary = {}) -> void:
	_open = true
	pressed = false
	pressed_by = []
	_frames = 0
	_clicked = false
	_input.prime(buttons, devices)


func close() -> void:
	_open = false
	pressed = false
	_clicked = false


## Чи екран уже приймає натискання (захист від випадкового натискання минув).
func accepts_input() -> bool:
	return _open and _frames >= input_guard


## Клік мишею по квитку: те саме, що A; спрацьовує в наступному update. Під час захисту не діє.
func pointer_click() -> void:
	if accepts_input() and not pressed:
		_clicked = true


## Один кадр: стан кнопок (зведених і по пристроях) → {"type": "none" | "main_menu"}. Після "main_menu" екран
## лишається відкритим (гру згортає застосунок), але більше нічого не приймає.
func update(buttons: Dictionary, devices: Dictionary = {}) -> Dictionary:
	_input.edges(buttons, devices)
	var none := {"type": "none"}
	if not _open:
		return none
	if pressed:
		if _press_left <= 0:
			return none # дія вже спрацювала: чекаємо, доки гру згорнуть
		_press_left -= 1
		return {"type": "main_menu"} if _press_left <= 0 else none
	if _frames < input_guard:
		_frames += 1
		_clicked = false
		return none
	var by: Array[String] = []
	by.assign(_input.pressed_by.confirm)
	for id: String in _input.pressed_by.toggle:
		if not by.has(id):
			by.append(id)
	if _clicked:
		_clicked = false
		by.append(MenuInput.MOUSE)
	if by.is_empty():
		return none
	pressed = true
	pressed_by = by
	_press_left = press_frames
	if press_frames <= 0:
		return {"type": "main_menu"}
	return none
