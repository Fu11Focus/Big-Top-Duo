extends SceneTree
## Меню паузи з вибором кімнати (RoomMenu) на рівні логіки: відкриття Start, навігація з автоповтором і переходом
## через край, вибір A, назад B, закриття, очікування відпускання всіх кнопок меню після закриття.
## Запуск: tools/test.sh

const COUNT := 24

var failures := 0


func _init() -> void:
	_test_open_close()
	_test_pause_page()
	_test_rooms_navigation()
	_test_repeat()
	_test_release_wait()
	_test_pointer()
	_test_delays()
	_test_numbers_and_focus()
	_test_restart()
	_test_settings_page()
	_test_controls_page()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Натискання кнопки: кадр утримання, кадр відпускання. Повертає дію з кадру натискання.
func _tap(m: RoomMenu, button: String, current := 0) -> Dictionary:
	var a := m.update({button: true}, current, COUNT)
	m.update({}, current, COUNT)
	return a


## Кілька кроків курсора вниз (з «Продовжити» count кроків — на пункт PauseItem зі значенням count).
func _down(m: RoomMenu, count: int) -> void:
	for i in count:
		_tap(m, "down")


func _test_open_close() -> void:
	var m := _menu()
	_check(not m.is_open(), "на старті меню закрите")
	_check(_tap(m, "confirm").type == "none" and _tap(m, "down").type == "none" and not m.is_open(),
			"закрите меню не реагує на A й навігацію (це ввід гри)")
	var a := m.update({"toggle": true}, 5, COUNT)
	_check(a.type == "opened" and m.page == RoomMenu.Page.PAUSE and m.pause_cursor == RoomMenu.PauseItem.RESUME,
			"Start відкриває паузу, курсор на «Продовжити»")
	_check(m.update({"toggle": true}, 5, COUNT).type == "none" and m.is_open(), "утримання Start не закриває одразу")
	m.update({}, 5, COUNT)
	_check(_tap(m, "toggle").type == "resume" and not m.is_open(), "повторний Start закриває меню")
	_tap(m, "toggle")
	_check(_tap(m, "back").type == "resume" and not m.is_open(), "B на паузі — назад у гру")


func _test_pause_page() -> void:
	var m := _menu()
	_tap(m, "toggle", 7)
	_check(_tap(m, "confirm").type == "resume" and not m.is_open(), "A на «Продовжити» — у гру")
	_tap(m, "toggle", 7)
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.RESTART, "вниз — на «Перезапустити кімнату»")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.ROOMS, "ще вниз — на «Кімнати»")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.CONTROLS, "ще вниз — на «Керування»")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.SETTINGS, "ще вниз — на «Налаштування»")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.MAIN_MENU, "ще вниз — на «У головне меню»")
	var to_menu := _tap(m, "confirm")
	_check(to_menu.type == "none" and m.armed == RoomMenu.PauseItem.MAIN_MENU and m.is_open(),
			"перше A на «У головне меню» — лише просить підтвердження")
	to_menu = _tap(m, "confirm")
	_check(to_menu.type == "main_menu" and m.is_open() and m.blocks_game() and m.armed == -1,
			"друге A — дія main_menu, гра лишається на паузі")
	_tap(m, "confirm")
	_check(_tap(m, "back").type == "none" and m.armed == -1 and m.is_open(),
			"B на пункті, що чекає підтвердження, — лише скасовує, меню відкрите")
	_check(_tap(m, "confirm").type == "none" and m.armed == RoomMenu.PauseItem.MAIN_MENU,
			"після скасування A знову лише просить підтвердження")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.QUIT and m.armed == -1, "ще вниз — на «Вийти з гри», підтвердження скинуто")
	_check(_tap(m, "confirm").type == "none" and m.armed == RoomMenu.PauseItem.QUIT, "перше A на «Вийти з гри» — підтвердження")
	_tap(m, "up")
	_tap(m, "down")
	_check(m.armed == -1 and _tap(m, "confirm").type == "none", "зсув курсора туди й назад скасовує: A знову перше")
	var quit_action := _tap(m, "confirm")
	_check(quit_action.type == "quit" and m.is_open(), "друге A поспіль на «Вийти з гри» — дія quit")
	_tap(m, "confirm")
	_tap(m, "toggle", 7)
	_tap(m, "toggle", 7)
	_check(m.armed == -1 and m.pause_cursor == RoomMenu.PauseItem.RESUME, "закрили й відкрили меню — підтвердження скинуто")
	_tap(m, "up")
	_check(m.pause_cursor == RoomMenu.PauseItem.QUIT and _tap(m, "confirm").type == "none",
			"«вгору + A» з «Продовжити» (перескок через край) гру не закриває")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.RESUME, "вниз з останнього пункту — на перший")
	_tap(m, "up")
	_check(m.pause_cursor == RoomMenu.PauseItem.QUIT, "вгору з першого пункту — на останній")
	_down(m, 1 + RoomMenu.PauseItem.ROOMS)
	_check(_tap(m, "confirm").type == "none" and m.page == RoomMenu.Page.ROOMS and m.room_cursor == 7,
			"A на «Кімнати» — список, курсор на поточній кімнаті (№8)")
	_tap(m, "back")
	_check(m.page == RoomMenu.Page.PAUSE and m.pause_cursor == RoomMenu.PauseItem.ROOMS,
			"B у списку — назад до паузи, курсор на «Кімнати»")


func _test_rooms_navigation() -> void:
	var m := _menu()
	_tap(m, "toggle", 0)
	_down(m, RoomMenu.PauseItem.ROOMS)
	_tap(m, "confirm")
	_tap(m, "up")
	_check(m.room_cursor == COUNT - 1, "вгору з першої кімнати — на останню")
	_tap(m, "down")
	_tap(m, "down")
	_tap(m, "down")
	_check(m.room_cursor == 2, "три кроки вниз — №3")
	var a := _tap(m, "confirm")
	_check(a.type == "select" and int(a.room) == 2 and not m.is_open(), "A у списку — вибір кімнати №3, меню закрите")
	_tap(m, "toggle", 30)
	_check(m.room_cursor == COUNT - 1, "поточний номер поза списком (пісочниця) — курсор на останній кімнаті")
	_down(m, RoomMenu.PauseItem.ROOMS)
	_tap(m, "confirm")
	_check(_tap(m, "toggle").type == "resume" and not m.is_open(), "Start закриває й зі списку кімнат")


## Утримання вниз: крок одразу, потім пауза REPEAT_DELAY, далі крок кожні REPEAT_EVERY кадрів.
func _test_repeat() -> void:
	var m := _menu()
	_tap(m, "toggle", 0)
	_down(m, RoomMenu.PauseItem.ROOMS)
	_tap(m, "confirm")
	var frames := RoomMenu.REPEAT_DELAY + 2 * RoomMenu.REPEAT_EVERY
	for f in frames + 1:
		m.update({"down": true}, 0, COUNT)
	_check(m.room_cursor == 4, "утримання вниз %d кадрів: 1 + автоповтор 3 = №5 (%d)" % [frames + 1, m.room_cursor + 1])
	m.update({}, 0, COUNT)
	m.update({"down": true, "up": true}, 0, COUNT)
	_check(m.room_cursor == 4, "вгору й вниз разом — курсор стоїть")


## Після закриття гра стоїть, доки не відпустять усі кнопки меню: і ту, якою закрили (A — стрибок, B — удар пузом),
## і навігацію (на клавіатурі W/↑ і S/↓ — теж стрибок і удар).
func _test_release_wait() -> void:
	var m := _menu()
	_check(not m.blocks_game(), "на старті гра не заблокована")
	m.update({"down": true}, 0, COUNT)
	_check(not m.blocks_game(), "меню не відкривали — навігація лишається вводом гри")
	m.update({}, 0, COUNT)
	# Кнопка закриття утримується: A на «Продовжити», B на паузі, Start
	for button: String in ["confirm", "back", "toggle"]:
		_tap(m, "toggle")
		_check(m.blocks_game(), "меню відкрите — гра стоїть (%s)" % button)
		var a := m.update({button: true}, 0, COUNT)
		_check(a.type == "resume" and m.blocks_game(), "%s закрила меню й ще утримується — гра чекає" % button)
		m.update({button: true}, 0, COUNT)
		_check(m.blocks_game() and not m.is_open(), "%s утримується далі — гра чекає, меню закрите" % button)
		m.update({}, 0, COUNT)
		_check(not m.blocks_game(), "%s відпущено — гра отримує ввід" % button)
	# Вибір кімнати з затиснутим «вниз» (S на клавіатурі — удар пузом важкого)
	_tap(m, "toggle")
	_down(m, RoomMenu.PauseItem.ROOMS)
	_tap(m, "confirm")
	m.update({"down": true}, 0, COUNT)
	var room := m.room_cursor
	var sel := m.update({"down": true, "confirm": true}, 0, COUNT)
	_check(sel.type == "select" and int(sel.room) == room and m.blocks_game(), "вибір кімнати з затиснутим «вниз» — гра чекає")
	m.update({"down": true}, 0, COUNT)
	_check(m.blocks_game() and not m.is_open(), "A відпущено, «вниз» ще тримають — гра чекає далі")
	m.update({}, 0, COUNT)
	_check(not m.blocks_game(), "«вниз» відпущено — гра отримує ввід")
	m.update({"down": true}, 0, COUNT)
	_check(not m.blocks_game(), "після відпускання «вниз» — знову ввід гри, а не блокування")
	m.update({}, 0, COUNT)
	# «Назад» на паузі з затиснутим «вгору» (W на клавіатурі — стрибок і приєднання)
	_tap(m, "toggle")
	m.update({"up": true}, 0, COUNT)
	var back := m.update({"up": true, "back": true}, 0, COUNT)
	_check(back.type == "resume" and m.blocks_game(), "B на паузі з затиснутим «вгору» — гра чекає")
	m.update({"up": true}, 0, COUNT)
	_check(m.blocks_game(), "B відпущено, «вгору» ще тримають — гра чекає далі")
	m.update({}, 0, COUNT)
	_check(not m.blocks_game(), "«вгору» відпущено — гра отримує ввід")
	# Під час очікування Start знову відкриває меню
	_tap(m, "toggle")
	m.update({"down": true}, 0, COUNT)
	m.update({"down": true, "toggle": true}, 0, COUNT)
	_check(m.update({"down": true}, 0, COUNT).type == "none" and m.blocks_game(), "Start з затиснутим «вниз» закрив меню — гра чекає")
	_check(m.update({"down": true, "toggle": true}, 0, COUNT).type == "opened" and m.is_open(),
			"Start під час очікування знову відкриває меню")
	_check(RoomMenu.PAUSE_KEYS.size() == RoomMenu.PauseItem.size(), "кожен пункт паузи має ключ перекладу")


## Миша: наведення переносить курсор, клік — те саме, що A на пункті (через наступний update, тим самим шляхом).
func _test_pointer() -> void:
	var m := _menu()
	m.pointer_hover(1)
	m.pointer_click(1)
	_check(m.update({}, 0, COUNT).type == "none" and not m.is_open() and not m.blocks_game(),
			"закрите меню на мишу не реагує")
	_tap(m, "toggle", 5)
	m.pointer_hover(RoomMenu.PauseItem.QUIT)
	_check(m.pause_cursor == RoomMenu.PauseItem.QUIT, "наведення переносить курсор паузи")
	m.pointer_hover(99)
	m.pointer_hover(-1)
	_check(m.pause_cursor == RoomMenu.PauseItem.QUIT, "наведення повз пункти курсор не чіпає")
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	_check(m.update({}, 5, COUNT).type == "none" and m.armed == RoomMenu.PauseItem.QUIT,
			"перший клік по «Вийти з гри» — лише підтвердження")
	m.pointer_hover(RoomMenu.PauseItem.QUIT)
	_check(m.armed == RoomMenu.PauseItem.QUIT, "рух миші над тим самим пунктом підтвердження не скидає")
	m.pointer_hover(RoomMenu.PauseItem.MAIN_MENU)
	_check(m.armed == -1 and m.pause_cursor == RoomMenu.PauseItem.MAIN_MENU, "наведення на інший пункт скасовує підтвердження")
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	m.update({}, 5, COUNT)
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	_check(m.update({}, 5, COUNT).type == "quit", "другий клік по тому самому пункту — quit")
	m.pointer_click(RoomMenu.PauseItem.MAIN_MENU)
	m.update({}, 5, COUNT)
	_check(_tap(m, "confirm").type == "none" and m.armed == RoomMenu.PauseItem.MAIN_MENU,
			"клік, а потім A на тому ж пункті — не підтвердження: підтверджує лише той пристрій, що звів")
	m.pointer_click(RoomMenu.PauseItem.MAIN_MENU)
	_check(m.update({}, 5, COUNT).type == "main_menu", "другий клік — підтвердження")
	m.pointer_click(RoomMenu.PauseItem.ROOMS)
	_check(m.update({}, 5, COUNT).type == "none" and m.page == RoomMenu.Page.ROOMS and m.room_cursor == 5,
			"клік по «Кімнати» — список")
	m.pointer_hover(9)
	_check(m.room_cursor == 9, "наведення в списку переносить курсор кімнат")
	m.pointer_hover(COUNT)
	_check(m.room_cursor == 9, "наведення поза списком кімнат курсор не чіпає")
	_tap(m, "down")
	_check(m.room_cursor == 10, "після миші курсор далі ходить кнопками")
	m.pointer_click(2)
	var a := m.update({}, 5, COUNT)
	_check(a.type == "select" and int(a.room) == 2 and not m.is_open(), "клік по кімнаті №3 — вибір, меню закрите")
	m.update({}, 5, COUNT)
	_check(not m.blocks_game(), "після кліку кнопок ніхто не тримає — гра йде одразу")
	_tap(m, "toggle", 5)
	m.pointer_click(RoomMenu.PauseItem.MAIN_MENU) # клік на сторінці паузи…
	m.page = RoomMenu.Page.ROOMS # …а до наступного кадру сторінка вже інша
	_check(m.update({}, 5, COUNT).type == "none" and m.is_open() and m.page == RoomMenu.Page.ROOMS,
			"клік, зроблений на іншій сторінці, не діє")
	_tap(m, "toggle")
	m.pointer_click(RoomMenu.PauseItem.RESUME)
	_check(m.update({}, 5, COUNT).type == "none", "клік після закриття меню загубився, а не відкрив щось")
	_tap(m, "toggle")
	m.pointer_click(RoomMenu.PauseItem.RESUME)
	_check(m.update({}, 5, COUNT).type == "resume" and not m.is_open(), "клік по «Продовжити» — у гру")


## Меню без затримок (відрив корінця, пауза перед підтвердженням, захист кліку): старі перевірки дивляться на
## переходи між станами; самі затримки перевіряє _test_delays.
func _menu() -> RoomMenu:
	var m := RoomMenu.new()
	m.press_frames = 0
	m.confirm_delay = 0
	m.click_guard = 0
	return m


## Кадр меню з кнопками по пристроях (як main.gd: зведені + окремі).
func _update(m: RoomMenu, devices: Dictionary) -> Dictionary:
	return m.update(InputManager.merge_menu_devices(devices), 0, COUNT, devices)


func _idle(m: RoomMenu, frames: int, devices: Dictionary = {}) -> void:
	for i in frames:
		_update(m, devices)


## Затримки типового меню: відрив корінця перед дією, пауза перед підтвердженням і лише від того самого пристрою,
## клік одразу після зміни сторінки не діє.
func _test_delays() -> void:
	var pad0 := {"pad0": {"confirm": true}}
	var pad1 := {"pad1": {"confirm": true}}
	var idle := {"pad0": {}, "pad1": {}}
	var m := RoomMenu.new()
	_update(m, {"pad1": {"toggle": true}})
	_check(m.is_open() and m.opened_by == "pad1", "паузу відкрив другий геймпад — меню це пам'ятає")
	_update(m, idle)
	_check(_update(m, pad0).type == "none" and m.pressed_item == RoomMenu.PauseItem.RESUME and m.pressed_by == ["pad0"]
			and m.is_open(), "A на «Продовжити»: корінець відривається, меню ще відкрите; відомо, хто натиснув")
	for i in MenuInput.PRESS_FRAMES - 1:
		_check(_update(m, {"pad0": {"down": true}, "pad1": {}}).type == "none" and m.is_open()
				and m.pause_cursor == RoomMenu.PauseItem.RESUME, "кадр %d відриву: дії ще немає, курсор не рухається" % (i + 1))
	_check(_update(m, idle).type == "resume" and not m.is_open() and m.pressed_item == -1,
			"через %d кадрів (0,15 с) пункт спрацьовує" % MenuInput.PRESS_FRAMES)

	# Підтвердження «У головне меню»: не раніше CONFIRM_DELAY і лише від пристрою, що звів
	m = RoomMenu.new()
	m.press_frames = 0
	_update(m, {"pad0": {"toggle": true}})
	_update(m, idle)
	m.pointer_hover(RoomMenu.PauseItem.MAIN_MENU)
	_update(m, pad0)
	_update(m, idle)
	_check(m.armed == RoomMenu.PauseItem.MAIN_MENU, "перше A зводить пункт")
	_check(_update(m, pad0).type == "none" and m.armed == RoomMenu.PauseItem.MAIN_MENU,
			"друге A одразу (подвійне натискання) — ще не підтвердження")
	_idle(m, RoomMenu.CONFIRM_DELAY, idle)
	_check(_update(m, pad1).type == "none" and m.armed == RoomMenu.PauseItem.MAIN_MENU and m.is_open(),
			"A з іншого геймпада навіть після паузи не підтверджує")
	_update(m, idle)
	m.pointer_click(RoomMenu.PauseItem.MAIN_MENU)
	_check(_update(m, idle).type == "none" and m.armed == RoomMenu.PauseItem.MAIN_MENU,
			"клік мишею чуже підтвердження теж не завершує (миша — окремий пристрій)")
	_check(_update(m, pad0).type == "main_menu", "A з того самого геймпада після %d кадрів (0,4 с) — підтвердження" % RoomMenu.CONFIRM_DELAY)

	m = RoomMenu.new()
	m.press_frames = 0
	_update(m, {"pad0": {"toggle": true}})
	_update(m, idle)
	m.pointer_hover(RoomMenu.PauseItem.QUIT)
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	_update(m, idle)
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	_check(m.armed == RoomMenu.PauseItem.QUIT and _update(m, idle).type == "none",
			"подвійний клік по «Вийти з гри» лише зводить пункт")
	_idle(m, RoomMenu.CONFIRM_DELAY, idle)
	_check(_update(m, pad0).type == "none", "після кліку A з геймпада не підтверджує")
	_update(m, idle)
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	_check(_update(m, idle).type == "quit", "другий клік після паузи — вихід")

	# Клік одразу після зміни сторінки
	m = RoomMenu.new()
	m.press_frames = 0
	_update(m, {"pad0": {"toggle": true}})
	m.pointer_click(RoomMenu.PauseItem.RESUME)
	_check(_update(m, idle).type == "none" and m.is_open(), "клік одразу після відкриття паузи, без руху миші, не діє")
	m.pointer_hover(RoomMenu.PauseItem.ROOMS)
	m.pointer_click(RoomMenu.PauseItem.ROOMS)
	_update(m, idle)
	_check(m.page == RoomMenu.Page.ROOMS, "миша зрушила — клік по «Кімнати» відкриває список")
	m.pointer_click(3)
	_check(_update(m, idle).type == "none" and m.page == RoomMenu.Page.ROOMS,
			"другий клік у ту саму точку (подвійний клік) кімнату не вибирає")
	_idle(m, RoomMenu.CLICK_GUARD - 2, idle)
	m.pointer_click(3)
	_check(_update(m, idle).type == "none" and m.is_open(), "і трохи згодом, поки не минуло %d кадрів, теж" % RoomMenu.CLICK_GUARD)
	m.pointer_hover(4)
	m.pointer_click(4)
	var a := _update(m, idle)
	_check(a.type == "select" and int(a.room) == 4, "миша зрушила — клік вибирає кімнату")
	_update(m, {"pad0": {"toggle": true}})
	_update(m, idle)
	m.pointer_hover(RoomMenu.PauseItem.ROOMS)
	m.pointer_click(RoomMenu.PauseItem.ROOMS)
	_update(m, idle)
	_idle(m, RoomMenu.CLICK_GUARD, idle)
	m.pointer_click(6)
	a = _update(m, idle)
	_check(a.type == "select" and int(a.room) == 6, "нерухома миша: клік діє, коли минуло %d кадрів (0,3 с)" % RoomMenu.CLICK_GUARD)


## Номери на корінцях і колір фокусу за гравцем, що відкрив паузу.
func _test_numbers_and_focus() -> void:
	var m := _menu()
	_check(m.number(0) == 1 and m.number(RoomMenu.PauseItem.QUIT) == 7, "номери пунктів паузи — по порядку з 1")
	_tap(m, "toggle")
	_check(m.opened_by == "", "без даних про пристрої невідомо, хто відкрив паузу")
	var pads: Array[String] = ["pad0", "pad1"]
	var mixed: Array[String] = ["kb1", "pad0"]
	var keys: Array[String] = ["kb1", "kb2"]
	var alone: Array[String] = ["", "kb2"]
	_check(RoomMenu.focus_slot(-1, "pad1", pads) == Sim.LIGHT, "паузу відкрив геймпад другого гравця — фокус його кольору")
	_check(RoomMenu.focus_slot(-1, "pad0", pads) == Sim.HEAVY, "геймпад першого гравця — колір першого")
	_check(RoomMenu.focus_slot(-1, "pad3", pads) == -1, "геймпад без героя — бурштин")
	_check(RoomMenu.focus_slot(-1, "kb", mixed) == Sim.HEAVY, "клавіатура, одна половина якої грає, — колір цього героя")
	_check(RoomMenu.focus_slot(-1, "kb", alone) == Sim.LIGHT, "те саме для стрілок другого гравця")
	_check(RoomMenu.focus_slot(-1, "kb", keys) == -1, "обидва герої на одній клавіатурі — бурштин (P спільна)")
	_check(RoomMenu.focus_slot(-1, "", pads) == -1 and RoomMenu.focus_slot(-1, "mouse", pads) == -1, "невідомий пристрій — бурштин")
	_check(RoomMenu.focus_slot(Sim.LIGHT, "pad0", pads) == Sim.LIGHT, "онлайн — колір своєї ролі, хоч який пристрій")


## «Перезапустити кімнату»: другий пункт паузи, без підтвердження; дає дію restart і закриває меню — далі main.gd
## шле RESTART, а коли меню перестає тримати гру, RESUME (порядок команд — tests/test_net_commands.gd).
func _test_restart() -> void:
	var order: Array[String] = ["menu.pause.resume", "menu.pause.restart", "menu.pause.rooms", "menu.pause.controls",
			"menu.pause.settings", "menu.pause.main_menu", "menu.pause.quit"]
	_check(RoomMenu.PAUSE_KEYS == order, "порядок паузи: продовжити, перезапустити, кімнати, керування, налаштування, меню, вихід")
	var m := _menu()
	_tap(m, "toggle", 3)
	_tap(m, "down")
	var a := m.update({"confirm": true}, 3, COUNT)
	_check(a.type == "restart" and not m.is_open() and m.armed == -1, "A на «Перезапустити кімнату» — дія restart одразу, меню закрите")
	_check(m.blocks_game(), "A ще тримають — гра стоїть (RESUME піде після відпускання)")
	_check(m.update({}, 3, COUNT).type == "none" and not m.blocks_game(), "A відпущено — гра йде, меню більше нічого не дає")
	_tap(m, "toggle", 3)
	_check(m.pause_cursor == RoomMenu.PauseItem.RESUME, "наступна пауза знову з «Продовжити»")
	m.pointer_hover(RoomMenu.PauseItem.RESTART)
	m.pointer_click(RoomMenu.PauseItem.RESTART)
	a = m.update({}, 3, COUNT)
	_check(a.type == "restart" and not m.is_open(), "клік мишею по пункту — те саме")
	# З відривом корінця: дія не раніше ніж через PRESS_FRAMES кадрів, і рівно одна
	var slow := RoomMenu.new()
	slow.update({"toggle": true}, 0, COUNT)
	slow.update({}, 0, COUNT)
	_tap(slow, "down")
	var actions: Array[String] = []
	actions.append(String(slow.update({"confirm": true}, 0, COUNT).type))
	for i in MenuInput.PRESS_FRAMES + 3:
		actions.append(String(slow.update({}, 0, COUNT).type))
	_check(actions.count("restart") == 1 and actions.find("restart") == MenuInput.PRESS_FRAMES and not slow.is_open(),
			"з відривом корінця restart приходить раз, через %d кадрів" % MenuInput.PRESS_FRAMES)


## «Керування»: сторінка CONTROLS — так само, як налаштування: меню відкрите, кнопки читає екран поверх.
func _test_controls_page() -> void:
	var m := _menu()
	_tap(m, "toggle", 3)
	_down(m, RoomMenu.PauseItem.CONTROLS)
	var a := _tap(m, "confirm")
	_check(a.type == "controls" and m.page == RoomMenu.Page.CONTROLS and m.is_open() and m.blocks_game() and m.in_subpage(),
			"A на «Керування» — дія controls, меню відкрите, гра на паузі")
	_check(_tap(m, "confirm").type == "none" and _tap(m, "back").type == "none" and _tap(m, "up").type == "none"
			and m.page == RoomMenu.Page.CONTROLS and m.pause_cursor == RoomMenu.PauseItem.CONTROLS,
			"A, B і навігація на сторінці керування меню паузи не чіпають (B читає екран керування)")
	m.pointer_click(RoomMenu.PauseItem.RESTART)
	_check(m.update({}, 3, COUNT).type == "none" and m.is_open(), "миша по схованих пунктах паузи нічого не робить")
	m.leave_subpage()
	_check(m.page == RoomMenu.Page.PAUSE and m.pause_cursor == RoomMenu.PauseItem.CONTROLS and not m.in_subpage(),
			"«Назад» із керування — сторінка паузи, курсор на «Керування»")
	_tap(m, "confirm")
	a = _tap(m, "toggle", 3)
	_check(a.type == "resume" and not m.is_open(), "Start на екрані керування закриває паузу цілком")


## «Налаштування»: сторінка SETTINGS — меню відкрите (гра на паузі), але кнопок, крім Start, не слухає; «Назад»
## екрана налаштувань (leave_subpage) повертає на паузу.
func _test_settings_page() -> void:
	var m := _menu()
	_tap(m, "toggle", 3)
	_down(m, RoomMenu.PauseItem.SETTINGS)
	var a := _tap(m, "confirm")
	_check(a.type == "settings" and m.page == RoomMenu.Page.SETTINGS and m.is_open() and m.blocks_game(),
			"A на «Налаштування» — дія settings, меню відкрите, гра на паузі")
	_check(_tap(m, "confirm").type == "none" and _tap(m, "back").type == "none" and _tap(m, "down").type == "none"
			and m.page == RoomMenu.Page.SETTINGS and m.pause_cursor == RoomMenu.PauseItem.SETTINGS,
			"A, B і навігація на сторінці налаштувань меню паузи не чіпають (їх читає екран налаштувань)")
	m.pointer_hover(RoomMenu.PauseItem.QUIT)
	m.pointer_click(RoomMenu.PauseItem.QUIT)
	_check(m.update({}, 3, COUNT).type == "none" and m.armed == -1 and m.pause_cursor == RoomMenu.PauseItem.SETTINGS,
			"миша по схованих пунктах паузи теж нічого не робить")
	m.leave_subpage()
	_check(m.page == RoomMenu.Page.PAUSE and m.pause_cursor == RoomMenu.PauseItem.SETTINGS and m.is_open(),
			"«Назад» із налаштувань — сторінка паузи, курсор на «Налаштування»")
	_check(_tap(m, "back").type == "resume" and not m.is_open(), "далі B закриває паузу як завжди")
	_tap(m, "toggle", 3)
	_down(m, RoomMenu.PauseItem.SETTINGS)
	_tap(m, "confirm")
	a = _tap(m, "toggle", 3)
	_check(a.type == "resume" and not m.is_open(), "Start у налаштуваннях закриває паузу цілком")
	m.leave_subpage()
	_check(not m.is_open(), "leave_subpage на закритому меню нічого не відкриває")


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
