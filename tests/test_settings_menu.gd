extends SceneTree
## Екран налаштувань на рівні логіки (SettingsMenu, без вузлів): пункти й порядок, навігація через край, A перемикає
## налаштування під курсором після «відриву корінця», «Назад» пунктом, кнопкою B, Esc і мишею, Start як A лише поза
## паузою, утримані на вході кнопки не діють. Самі значення міняє SettingsScreen (tests/test_app_settings.gd).
## Запуск: tools/test.sh

var failures := 0


func _init() -> void:
	_test_items()
	_test_navigation_and_actions()
	_test_back()
	_test_press_delay()
	_test_pointer()
	_test_start_button()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Меню без затримки відриву корінця, уже відкрите.
func _menu() -> SettingsMenu:
	var m := SettingsMenu.new()
	m.press_frames = 0
	m.open()
	return m


## Натискання кнопки: кадр утримання, кадр відпускання. Повертає дію з кадру натискання.
func _tap(m: SettingsMenu, button: String) -> Dictionary:
	var a := m.update({button: true})
	m.update({})
	return a


func _test_items() -> void:
	var m := SettingsMenu.new()
	var expected: Array[int] = [SettingsMenu.Item.LANGUAGE, SettingsMenu.Item.FULLSCREEN, SettingsMenu.Item.REDUCED_MOTION,
			SettingsMenu.Item.BACK]
	_check(m.items == expected, "пункти: мова, повний екран, менше руху, назад")
	_check(SettingsMenu.ITEM_KEYS.size() == SettingsMenu.Item.size() and SettingsMenu.ACTIONS.size() == SettingsMenu.Item.size(),
			"кожен пункт має ключ перекладу й дію")
	_check(m.item_key(0) == "menu.settings.language" and m.number(0) == 1 and m.number(3) == 4, "ключі й номери на корінцях — по порядку з 1")
	_check(not m.is_open() and _tap(m, "confirm").type == "none" and _tap(m, "back").type == "none",
			"закритий екран на кнопки не реагує")
	m.pointer_click(0)
	m.request_back()
	_check(m.update({}).type == "none", "і на мишу та Esc теж")


func _test_navigation_and_actions() -> void:
	var m := _menu()
	_check(m.is_open() and m.cursor == 0, "відкрито: курсор на «Мова»")
	_check(_tap(m, "confirm").type == "language" and m.is_open() and m.cursor == 0, "A на «Мова» — дія language, екран відкритий")
	_tap(m, "down")
	_check(_tap(m, "confirm").type == "fullscreen" and m.is_open(), "A на «Повний екран» — дія fullscreen")
	_tap(m, "down")
	_check(_tap(m, "confirm").type == "reduced_motion" and m.is_open(), "A на «Менше руху» — дія reduced_motion")
	_check(_tap(m, "confirm").type == "reduced_motion", "і ще раз — знову (перемикач)")
	_tap(m, "down")
	_tap(m, "down")
	_check(m.cursor == 0, "вниз з останнього пункту — на перший")
	_tap(m, "up")
	_check(m.items[m.cursor] == SettingsMenu.Item.BACK, "вгору з першого — на «Назад»")
	m.update({"down": true, "up": true})
	_check(m.items[m.cursor] == SettingsMenu.Item.BACK, "вгору й вниз разом — курсор стоїть")
	m.update({})
	for f in MenuInput.REPEAT_DELAY + MenuInput.REPEAT_EVERY + 1:
		m.update({"down": true})
	_check(m.cursor == 2, "утримання вниз: крок одразу й автоповтор (курсор %d)" % m.cursor)
	# Кнопки, якими сюди прийшли, не діють, доки їх не відпустять
	m.open({"confirm": true, "down": true})
	_check(m.update({"confirm": true, "down": true}).type == "none" and m.cursor == 0 and m.pressed_item == -1,
			"утримані на вході A і «вниз» нічого не роблять")
	m.update({})
	_check(m.update({"confirm": true}).type == "language", "після відпускання A працює")
	# По пристроях: хто натиснув — тому вібрація
	m.open({}, {"pad0": {}, "pad1": {}})
	m.update(InputManager.merge_menu_devices({"pad0": {}, "pad1": {"confirm": true}}), {"pad0": {}, "pad1": {"confirm": true}})
	_check(m.pressed_by == ["pad1"], "відомо, який пристрій натиснув пункт")


func _test_back() -> void:
	var m := _menu()
	_check(_tap(m, "back").type == "back" and not m.is_open(), "B — назад, екран закрито")
	m.open()
	_tap(m, "up")
	_check(_tap(m, "confirm").type == "back" and not m.is_open(), "A на «Назад» — те саме")
	m.open()
	m.request_back()
	_check(m.update({}).type == "back" and not m.is_open(), "Esc (request_back) — назад у наступному кадрі")
	m.open()
	m.pointer_back()
	_check(m.update({}).type == "back", "клік по підказці «Назад» — те саме")
	m.open()
	_check(m.update({}).type == "none" and m.is_open(), "прохання «Назад» з минулого показу не переноситься на новий")


## З відривом корінця: дія через PRESS_FRAMES кадрів, рівно раз; доти курсор не рухається, а B усе одно виходить.
func _test_press_delay() -> void:
	var m := SettingsMenu.new()
	m.open()
	_check(m.update({"confirm": true}).type == "none" and m.pressed_item == 0, "A: корінець відривається, дії ще немає")
	var actions: Array[String] = []
	for i in MenuInput.PRESS_FRAMES + 3:
		actions.append(String(m.update({"down": true} if i == 1 else {}).type))
	_check(actions.count("language") == 1 and actions.find("language") == MenuInput.PRESS_FRAMES - 1 and m.cursor == 0
			and m.pressed_item == -1, "через %d кадрів пункт спрацьовує раз; «вниз» під час відриву курсор не рухає" % MenuInput.PRESS_FRAMES)
	m.update({"confirm": true})
	_check(m.update({"confirm": true, "back": true}).type == "back" and not m.is_open() and m.pressed_item == -1,
			"B під час відриву корінця — одразу назад, натиснутий пункт не спрацьовує")


func _test_pointer() -> void:
	var m := _menu()
	m.pointer_hover(2)
	_check(m.cursor == 2, "наведення переносить курсор")
	m.pointer_hover(9)
	m.pointer_hover(-1)
	_check(m.cursor == 2, "наведення повз пункти курсор не чіпає")
	m.pointer_click(1)
	_check(m.cursor == 1 and m.update({}).type == "fullscreen" and m.pressed_by == [MenuInput.MOUSE],
			"клік по пункту — те саме, що A на ньому; натиснула миша")
	m.pointer_click(3)
	_check(m.update({}).type == "back" and not m.is_open(), "клік по «Назад» закриває екран")
	m.pointer_click(0)
	m.open()
	_check(m.update({}).type == "none", "клік після закриття загубився")
	var slow := SettingsMenu.new()
	slow.open()
	slow.pointer_click(0)
	slow.update({})
	slow.pointer_hover(2)
	slow.pointer_click(2)
	_check(slow.cursor == 0 and slow.pressed_item == 0, "поки корінець відривається, миша нічого не міняє")


## Start: у головному меню вибирає пункт, як A; у паузі (toggle_confirms = false) його читає меню паузи.
func _test_start_button() -> void:
	var m := _menu()
	_check(_tap(m, "toggle").type == "language", "Start у налаштуваннях головного меню — як A")
	m.toggle_confirms = false
	_check(_tap(m, "toggle").type == "none" and m.is_open() and m.pressed_item == -1, "у паузі Start екран налаштувань не чіпає")
	_check(_tap(m, "confirm").type == "language", "A працює й там")


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
