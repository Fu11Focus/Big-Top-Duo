class_name RoomMenu
extends RefCounted
## Логіка меню паузи з вибором кімнати (без вузлів сцени — тестується напряму, tests/test_room_menu.gd).
## Кнопки приходять станом «утримується зараз» раз на кадр фізики (60 Гц); фронти й автоповтор рахує MenuInput.
## Сторінки: пауза («Продовжити», «Перезапустити кімнату», «Кімнати», «Керування», «Налаштування», «У головне меню»,
## «Вийти з гри») → список кімнат послідовності, екран керування або екран налаштувань.
## Start/P — відкрити й закрити звідусіль, A — вибрати, B — назад. Esc (request_escape) — відкрити, а у відкритому
## меню — назад. Симуляцію меню не чіпає: main.gd просто не
## крокує Sim, поки меню відкрите.
##
## «Перезапустити кімнату» закриває меню й дає дію "restart": main.gd шле наявну команду сесії RESTART, а слідом,
## коли меню перестає тримати гру, — RESUME, як після вибору кімнати.
##
## «Керування» й «Налаштування» — сторінки CONTROLS і SETTINGS: меню лишається відкритим (гра на паузі, і в онлайні
## теж), але кнопок, крім Start, не слухає — їх читає екран поверх (ControlsScreen / SettingsScreen у main.gd, ті
## самі, що в головному меню). «Назад» там повертає на сторінку паузи (leave_subpage).
##
## Вибраний пункт спрацьовує після «відриву корінця» квитка (press_frames кадрів); доти меню нічого не приймає,
## крім Start.
##
## «У головне меню» й «Вийти з гри» просять підтвердження другим натисканням (курсор перескакує через край — одне
## зайве «вгору + A» не має закрити гру й обірвати сесію напарнику): перше натискання «зводить» пункт (armed),
## зсув курсора чи B — скасовує. Друге натискання приймається не раніше ніж через confirm_delay кадрів (гравець має
## встигнути прочитати «Точно?») і лише з того пристрою, що звів: подвійний клік чи A двох гравців поспіль нічого
## не підтверджують.
##
## Миша — додаток: наведення переносить курсор (pointer_hover), клік — те саме, що A на пункті (pointer_click).
## Одразу після зміни сторінки клік не приймається, доки миша не зрушить або не мине click_guard кадрів: під тією
## самою точкою вже інший пункт, і подвійний клік по «Кімнати» не має одразу вибрати кімнату.

enum Page { CLOSED, PAUSE, ROOMS, SETTINGS, CONTROLS }
enum PauseItem { RESUME, RESTART, ROOMS, CONTROLS, SETTINGS, MAIN_MENU, QUIT }

## Ключі перекладу пунктів сторінки паузи (у порядку PauseItem).
const PAUSE_KEYS: Array[String] = ["menu.pause.resume", "menu.pause.restart", "menu.pause.rooms",
		"menu.pause.controls", "menu.pause.settings", "menu.pause.main_menu", "menu.pause.quit"]
## Автоповтор курсора й набір кнопок — спільні з головним меню (MenuInput).
const REPEAT_DELAY := MenuInput.REPEAT_DELAY
const REPEAT_EVERY := MenuInput.REPEAT_EVERY
const BUTTONS: Array[String] = MenuInput.BUTTONS
## Через скільки кадрів після першого натискання «У головне меню» чи «Вийти з гри» приймається друге
## (24 кадри = 0,4 с): менше — підтвердження проскакує від подвійного натискання раніше, ніж його прочитають.
const CONFIRM_DELAY := 24
## Скільки кадрів після зміни сторінки клік мишею не приймається, якщо миша не рухалась (18 кадрів = 0,3 с).
const CLICK_GUARD := 18

var page := Page.CLOSED
var pause_cursor := 0
## Курсор у списку кімнат: номер у послідовності.
var room_cursor := 0
var room_count := 0
## Пункт паузи, що чекає підтвердження другим натисканням (PauseItem.MAIN_MENU чи QUIT); −1 — жоден.
var armed := -1
## Пристрій, що відкрив паузу (id з InputManager.menu_devices; "" — невідомо): чиїм кольором підсвічувати фокус.
var opened_by := ""
## Натиснутий пункт поточної сторінки, що «відриває корінець» і ще не спрацював (−1 — жодного).
var pressed_item := -1
## Пристрої, що натиснули останній пункт (їм — коротка вібрація): id пристроїв або MenuInput.MOUSE.
var pressed_by: Array[String] = []
## Налаштування затримок, кадрів (тести логіки ставлять 0): відрив корінця, пауза перед підтвердженням, захист
## від кліку одразу після зміни сторінки.
var press_frames := MenuInput.PRESS_FRAMES
var confirm_delay := CONFIRM_DELAY
var click_guard := CLICK_GUARD
var _input := MenuInput.new()
## Меню щойно закрили, а якусь його кнопку ще тримають. У грі A — стрибок, B — удар пузом, а на клавіатурі
## W/↑ і S/↓ — теж стрибок і удар, тож гра стоїть, доки не відпустять усі кнопки меню (див. blocks_game).
var _release_wait := false
## Клік мишею з минулого кадру: сторінка й пункт, по якому клацнули (−1 — кліку не було).
var _click_page := Page.CLOSED
var _click_index := -1
var _press_left := 0
## Хто звів пункт і скільки кадрів тому.
var _armed_by: Array[String] = []
var _armed_frames := 0
## Скільки кадрів показано поточну сторінку і чи рухалась на ній миша.
var _page_frames := 0
var _pointer_moved := false
## Esc з клавіатури (request_escape) чекає наступного update.
var _escape := false


func is_open() -> bool:
	return page != Page.CLOSED


## Відкриває паузу; курсор списку кімнат стає на поточну кімнату.
func open(current_room: int, count: int) -> void:
	_set_page(Page.PAUSE)
	pause_cursor = PauseItem.RESUME
	room_count = count
	room_cursor = clampi(current_room, 0, maxi(0, count - 1))
	opened_by = ""
	_input.reset_repeat()


func close() -> void:
	_set_page(Page.CLOSED)
	_release_wait = true


## Чи гра цього кадру стоїть і не отримує ввід: меню відкрите або після закриття ще тримають будь-яку його кнопку
## (вибір, назад, Start чи навігацію). Питати після update() того ж кадру.
func blocks_game() -> bool:
	return is_open() or _release_wait


## Слот героя, чиїм кольором підсвічувати фокус паузи (−1 — бурштин): онлайн — своя роль (local_role ≥ 0); локально —
## слот пристрою, що відкрив паузу. Клавіатура для меню одна на обидві половини: колір героя — лише якщо приєднана
## рівно одна половина. slots — пристрої слотів героїв (InputManager.slots).
static func focus_slot(local_role: int, opener: String, slots: Array[String]) -> int:
	if local_role >= 0:
		return local_role
	if opener.begins_with("pad"):
		return slots.find(opener)
	if opener == InputManager.MENU_KEYBOARD:
		var first := slots.find("kb1")
		var second := slots.find("kb2")
		if (first >= 0) != (second >= 0):
			return maxi(first, second)
	return -1


## Номер на корінці квитка для пункту index поточної сторінки: по порядку, з 1 (у списку — номер кімнати).
func number(index: int) -> int:
	return index + 1


## Миша навелась на пункт index поточної сторінки (пункт паузи чи кімната): курсор переходить на нього.
## Наведення на інший пункт скасовує підтвердження, як і зсув курсора кнопками.
func pointer_hover(index: int) -> void:
	if not is_open() or pressed_item >= 0:
		return
	_pointer_moved = true
	_point_at(index)


## Клік мишею по пункту index поточної сторінки: те саме, що навести й натиснути A (вибір кімнати, «Продовжити»,
## перше чи друге натискання пункту з підтвердженням). Спрацьовує в наступному update — тим самим шляхом, що й
## кнопки, тож онлайн дає ті самі команди сесії. Одразу після зміни сторінки, поки миша не рухалась, не діє.
func pointer_click(index: int) -> void:
	if not is_open() or pressed_item >= 0:
		return
	if not _pointer_moved and _page_frames < click_guard:
		return
	if index < 0 or index >= _item_count():
		return
	_point_at(index)
	_click_page = page
	_click_index = index


## Гра щойно почалась, а кнопки меню вже тримають (ними її вибрали в головному меню або вони «залипли»):
## вони нічого не роблять, доки їх не відпустять, — Start не відкриває паузу сам.
func prime(buttons: Dictionary, devices: Dictionary = {}) -> void:
	_input.prime(buttons, devices)


## Esc у грі (подія клавіші, GameScreen): меню закрите — відкрити паузу, як Start / P; відкрите — «Назад», як B
## (зі списку кімнат — на сторінку паузи, на сторінці паузи — скасувати підтвердження або продовжити гру).
## На екранах поверх паузи (керування, налаштування) Esc читає їхній екран. Спрацьовує в наступному update.
func request_escape() -> void:
	_escape = true


## Чи показано екран поверх паузи (керування чи налаштування): кнопки читає він, меню паузи — лише Start.
func in_subpage() -> bool:
	return page == Page.SETTINGS or page == Page.CONTROLS


## Екран керування чи налаштувань закрили («Назад»): знову сторінка паузи, курсор на пункті, що туди вів.
func leave_subpage() -> void:
	if not in_subpage():
		return
	var item := PauseItem.SETTINGS if page == Page.SETTINGS else PauseItem.CONTROLS
	_set_page(Page.PAUSE)
	pause_cursor = item


## Один кадр: стан кнопок → що зробити грі. {"type": "none" | "opened" | "resume" | "restart" | "select" |
## "controls" | "settings" | "main_menu" | "quit", "room": номер}. current_room і count потрібні лише для відкриття; devices — кнопки по пристроях (MenuInput).
## «У головне меню» й «Вийти з гри» меню не закривають: гра стоїть на паузі, доки її не згорнуть.
func update(buttons: Dictionary, current_room: int, count: int, devices: Dictionary = {}) -> Dictionary:
	var pressed := _input.edges(buttons, devices)
	_page_frames += 1
	_armed_frames += 1
	if _release_wait and not is_open():
		_release_wait = _input.any_held()
	var none := {"type": "none"}
	if _escape:
		_escape = false
		if not is_open():
			pressed.toggle = true
			(_input.pressed_by.toggle as Array[String]).append(InputManager.MENU_KEYBOARD)
		elif not in_subpage():
			pressed.back = true
	if pressed.toggle:
		if is_open():
			close()
			return {"type": "resume"}
		open(current_room, count)
		var openers: Array[String] = _input.pressed_by.toggle
		opened_by = openers[0] if not openers.is_empty() else ""
		return {"type": "opened"}
	if not is_open() or in_subpage():
		return none # керування й налаштування: кнопки читає їхній екран, тут лише Start (вище)
	if pressed_item >= 0:
		# Корінець відривається: чекаємо, решту вводу не приймаємо
		_press_left -= 1
		return _activate() if _press_left <= 0 else none
	var confirm_by: Array[String] = []
	confirm_by.assign(_input.pressed_by.confirm)
	if _click_index >= 0:
		if _click_page == page:
			confirm_by.append(MenuInput.MOUSE)
		_click_index = -1
	var step := _input.nav_step(pressed)
	match page:
		Page.PAUSE:
			if step != 0:
				pause_cursor = posmod(pause_cursor + step, PAUSE_KEYS.size())
				armed = -1
			if pressed.back:
				if armed >= 0: # B на зведеному пункті лише скасовує підтвердження
					armed = -1
					return none
				close()
				return {"type": "resume"}
			if confirm_by.is_empty():
				return none
			if pause_cursor == PauseItem.MAIN_MENU or pause_cursor == PauseItem.QUIT:
				if armed != pause_cursor:
					armed = pause_cursor
					_armed_by = confirm_by
					_armed_frames = 0
					return none
				if _armed_frames < confirm_delay or not _same_device(confirm_by, _armed_by):
					return none
			return _press(pause_cursor, confirm_by)
		Page.ROOMS:
			if room_count > 0:
				room_cursor = posmod(room_cursor + step, room_count)
			if pressed.back:
				_set_page(Page.PAUSE)
				pause_cursor = PauseItem.ROOMS
			elif not confirm_by.is_empty() and room_count > 0:
				return _press(room_cursor, confirm_by)
	return none


## Пункт натиснули: корінець відривається press_frames кадрів, потім пункт спрацьовує (_activate).
func _press(index: int, by: Array[String]) -> Dictionary:
	pressed_item = index
	pressed_by = by
	_press_left = press_frames
	return _activate() if press_frames <= 0 else {"type": "none"}


func _activate() -> Dictionary:
	var index := pressed_item
	pressed_item = -1
	if page == Page.ROOMS:
		close()
		return {"type": "select", "room": index}
	match index:
		PauseItem.RESUME:
			close()
			return {"type": "resume"}
		PauseItem.RESTART:
			close()
			return {"type": "restart"}
		PauseItem.ROOMS:
			_set_page(Page.ROOMS)
		PauseItem.CONTROLS:
			_set_page(Page.CONTROLS)
			return {"type": "controls"}
		PauseItem.SETTINGS:
			_set_page(Page.SETTINGS)
			return {"type": "settings"}
		PauseItem.MAIN_MENU:
			armed = -1
			return {"type": "main_menu"}
		PauseItem.QUIT:
			armed = -1
			return {"type": "quit"}
	return {"type": "none"}


func _set_page(value: Page) -> void:
	page = value
	armed = -1
	pressed_item = -1
	_click_index = -1
	_page_frames = 0
	_pointer_moved = false


func _item_count() -> int:
	match page:
		Page.PAUSE:
			return PAUSE_KEYS.size()
		Page.ROOMS:
			return room_count
	return 0


func _point_at(index: int) -> void:
	if index < 0 or index >= _item_count():
		return
	if page == Page.PAUSE:
		if index != pause_cursor:
			pause_cursor = index
			armed = -1
	else:
		room_cursor = index


static func _same_device(a: Array[String], b: Array[String]) -> bool:
	for id in a:
		if b.has(id):
			return true
	return false
