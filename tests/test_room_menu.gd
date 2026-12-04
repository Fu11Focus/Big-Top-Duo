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
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Натискання кнопки: кадр утримання, кадр відпускання. Повертає дію з кадру натискання.
func _tap(m: RoomMenu, button: String, current := 0) -> Dictionary:
	var a := m.update({button: true}, current, COUNT)
	m.update({}, current, COUNT)
	return a


func _test_open_close() -> void:
	var m := RoomMenu.new()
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
	var m := RoomMenu.new()
	_tap(m, "toggle", 7)
	_check(_tap(m, "confirm").type == "resume" and not m.is_open(), "A на «Продовжити» — у гру")
	_tap(m, "toggle", 7)
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.ROOMS, "вниз — на «Кімнати»")
	_tap(m, "down")
	_check(m.pause_cursor == RoomMenu.PauseItem.RESUME, "вниз з останнього пункту — на перший")
	_tap(m, "up")
	_check(_tap(m, "confirm").type == "none" and m.page == RoomMenu.Page.ROOMS and m.room_cursor == 7,
			"A на «Кімнати» — список, курсор на поточній кімнаті (№8)")
	_tap(m, "back")
	_check(m.page == RoomMenu.Page.PAUSE and m.pause_cursor == RoomMenu.PauseItem.ROOMS,
			"B у списку — назад до паузи, курсор на «Кімнати»")


func _test_rooms_navigation() -> void:
	var m := RoomMenu.new()
	_tap(m, "toggle", 0)
	_tap(m, "down")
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
	_tap(m, "down")
	_tap(m, "confirm")
	_check(_tap(m, "toggle").type == "resume" and not m.is_open(), "Start закриває й зі списку кімнат")


## Утримання вниз: крок одразу, потім пауза REPEAT_DELAY, далі крок кожні REPEAT_EVERY кадрів.
func _test_repeat() -> void:
	var m := RoomMenu.new()
	_tap(m, "toggle", 0)
	_tap(m, "down")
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
	var m := RoomMenu.new()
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
	_tap(m, "down")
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


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
