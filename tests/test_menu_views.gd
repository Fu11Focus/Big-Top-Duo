extends SceneTree
## Меню на справжніх View (RoomMenuView, MainMenuView, RoleSelectView) разом із їхньою логікою (RoomMenu, MainMenu):
## події миші проходять через _input View і розкладку вузлів, як у грі. Перевіряє квитки (рівно один у фокусі, колір
## фокусу гравця, відрив корінця, незсунута зона влучання, перенесення довгої назви), подвійний клік по «Кімнати»,
## влучання в список після прокрутки й обрізання вікном прокрутки, коліщатко, прокрутку за геймпадом після миші,
## клік у паузі, клік по картці ролі, правило показу курсора миші.
## Режим миші (Input.mouse_mode) headless-рушій не зберігає, тож його відновлення в GameScreen._exit_tree тут
## не перевірити: перевіряємо саме правило (MenuPointer.cursor_visible).
## Запуск: tools/test.sh

const COUNT := 24
## Кімната, на якій «стоїть гра»: посередині списку, щоб він був прокручений і мав куди рухатись.
const CURRENT := 12
## Найменший контраст тексту з тлом — той самий поріг, що в темі.
const MIN_CONTRAST: float = preload("res://tests/test_theme.gd").MIN_CONTRAST

var failures := 0
var _role_clicks: Array[int] = []
var _role_hovers: Array[int] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await _test_pause_view()
	await _test_main_view()
	await _test_role_view()
	await _test_prompts()
	_test_cursor_rule()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Кілька кадрів: розкладка контейнерів і відкладена прокрутка списку за курсором.
func _settle() -> void:
	for i in 3:
		await process_frame


func _motion(at: Vector2) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.relative = Vector2(4, 0)
	e.position = at
	e.global_position = at
	return e


func _button(at: Vector2, index: MouseButton = MOUSE_BUTTON_LEFT) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = index
	e.pressed = true
	e.position = at
	e.global_position = at
	return e


func _pause_view() -> RoomMenuView:
	var view := RoomMenuView.new()
	root.add_child(view)
	var pause_items: Array[String] = ["resume", "rooms", "main menu", "quit"]
	var prompts: Array[Dictionary] = []
	view.set_texts("pause", "rooms", pause_items, prompts, "sure?")
	var items: Array[String] = []
	var blocks: Array[String] = []
	for i in COUNT:
		items.append("room %d" % (i + 1))
		blocks.append("first" if i < 8 else "second")
	view.set_rooms(items, blocks)
	return view


## Кадр меню без кнопок і показ його стану.
func _frame(menu: RoomMenu, view: RoomMenuView, buttons: Dictionary = {}) -> Dictionary:
	var a := menu.update(buttons, CURRENT, COUNT)
	view.show_menu(menu)
	return a


func _frames(menu: RoomMenu, view: RoomMenuView, count: int) -> Dictionary:
	var last := {"type": "none"}
	for i in count:
		var a := _frame(menu, view)
		if a.type != "none":
			last = a
	return last


func _focused_count(view: RoomMenuView, rooms: bool) -> int:
	var n := 0
	for i in RoomMenu.PAUSE_KEYS.size():
		n += int(view.pause_ticket(i).is_focused())
	if rooms:
		for i in COUNT:
			n += int(view.room_ticket(i).is_focused())
	return n


func _test_pause_view() -> void:
	var view := _pause_view()
	var menu := RoomMenu.new()
	view.hovered.connect(menu.pointer_hover)
	view.clicked.connect(menu.pointer_click)
	view.set_focus_slot(RoomMenu.focus_slot(-1, "pad1", ["pad0", "pad1"] as Array[String]))
	_frame(menu, view, {"toggle": true})
	_frame(menu, view)
	await _settle()
	_check(view.visible and _focused_count(view, true) == 1 and view.pause_ticket(RoomMenu.PauseItem.RESUME).is_focused(),
			"пауза: рівно один квиток у фокусі — «Продовжити»")
	_check(view.pause_ticket(0).accent() == UiTokens.HERO_LIGHT, "паузу відкрив другий гравець — фокус кольору легкого")

	# Зона влучання — незсунутий рядок: прямокутник квитка не залежить від фокусу
	var resume_rect := view.pause_ticket(RoomMenu.PauseItem.RESUME).get_global_rect()
	var rooms_rect := view.pause_ticket(RoomMenu.PauseItem.ROOMS).get_global_rect()
	_check(is_equal_approx(resume_rect.position.x, rooms_rect.position.x) and is_equal_approx(resume_rect.size.x, rooms_rect.size.x),
			"квиток у фокусі й без фокусу займають однаковий рядок (зсув лише в малюванні)")
	var edge := Vector2(resume_rect.position.x + 2.0, resume_rect.get_center().y)
	view._input(_motion(Vector2(rooms_rect.position.x + 2.0, rooms_rect.get_center().y)))
	_check(menu.pause_cursor == RoomMenu.PauseItem.ROOMS, "лівий край рядка «Кімнати» — влучання")
	view._input(_motion(edge))
	_frame(menu, view)
	_check(menu.pause_cursor == RoomMenu.PauseItem.RESUME, "лівий край рядка квитка у фокусі теж влучає (фокус не тікає з-під миші)")

	# Подвійний клік по «Кімнати»: другий клік у ту саму точку кімнату не вибирає
	var at := rooms_rect.get_center()
	view._input(_motion(at))
	view._input(_button(at))
	_frame(menu, view)
	_check(menu.pressed_item == RoomMenu.PauseItem.ROOMS and view.pause_ticket(RoomMenu.PauseItem.ROOMS).is_torn()
			and menu.page == RoomMenu.Page.PAUSE, "клік по «Кімнати»: корінець відривається, сторінка ще та сама")
	view._input(_button(at)) # другий клік, поки корінець відривається
	_frames(menu, view, MenuInput.PRESS_FRAMES)
	await _settle()
	_check(menu.page == RoomMenu.Page.ROOMS and menu.room_cursor == CURRENT, "за мить — список кімнат, курсор на поточній")
	_check(_focused_count(view, true) == 1 and view.room_ticket(CURRENT).is_focused()
			and view.room_ticket(CURRENT).accent() == UiTokens.HERO_LIGHT, "у списку теж рівно один квиток у фокусі, колір гравця")
	view._input(_button(at)) # і третій — одразу після зміни сторінки
	var a := _frames(menu, view, 3)
	_check(a.type == "none" and menu.is_open() and menu.page == RoomMenu.Page.ROOMS and menu.pressed_item == -1,
			"кліки в ту саму точку під час і одразу після переходу кімнату не вибирають")

	# Список: прокрутка за курсором, влучання лише у видимі квитки
	var list := view.list_rect()
	var current_rect := view.room_ticket(CURRENT).get_global_rect()
	_check(view.scroll_offset() > 0 and list.has_point(current_rect.get_center()), "список прокручено до поточної кімнати")
	var tickets: Array[Control] = []
	for i in COUNT:
		tickets.append(view.room_ticket(i))
	var hidden := view.room_ticket(0).get_global_rect().get_center()
	_check(not list.has_point(hidden) and MenuPointer.index_at(tickets, hidden) == 0
			and MenuPointer.index_at(tickets, hidden, list) == -1,
			"квиток, прокручений за край вікна списку, без обрізання «влучає», з обрізанням — ні")
	view._input(_motion(hidden))
	view._input(_button(hidden))
	_check(_frames(menu, view, MenuInput.PRESS_FRAMES + 2).type == "none" and menu.room_cursor == CURRENT,
			"миша над невидимим (обрізаним) квитком нічого не робить")

	# Миша над поточним пунктом не заважає наступному кроку геймпада прокрутити список
	var before := view.scroll_offset()
	view._input(_motion(current_rect.get_center()))
	_frame(menu, view)
	_frame(menu, view, {"down": true})
	_frame(menu, view)
	await _settle()
	_check(menu.room_cursor == CURRENT + 1 and view.scroll_offset() > before,
			"миша над поточним пунктом, далі «вниз» геймпадом — список прокрутився за курсором (%d → %d)" % [before, view.scroll_offset()])
	# Наведення на інший пункт список не прокручує (він тікав би з-під миші)
	before = view.scroll_offset()
	var other := view.room_ticket(CURRENT + 3)
	_check(list.has_point(other.get_global_rect().get_center()), "сусідній квиток видно у вікні списку")
	view._input(_motion(other.get_global_rect().get_center()))
	_frame(menu, view)
	await _settle()
	_check(menu.room_cursor == CURRENT + 3 and view.scroll_offset() == before, "наведення мишею переносить курсор, список стоїть")
	_frame(menu, view, {"down": true})
	_frame(menu, view)
	await _settle()
	_check(menu.room_cursor == CURRENT + 4 and view.scroll_offset() != before, "наступний крок геймпада знову прокручує")

	# Коліщатко прокручує список, після прокрутки миша влучає в той квиток, що під нею тепер
	before = view.scroll_offset()
	view._input(_button(list.get_center(), MOUSE_BUTTON_WHEEL_UP))
	await _settle()
	_check(view.scroll_offset() == before - RoomMenuView.WHEEL_STEP, "коліщатко вгору прокручує список на крок")
	view._input(_button(list.get_center(), MOUSE_BUTTON_WHEEL_DOWN))
	view._input(_button(list.get_center(), MOUSE_BUTTON_WHEEL_DOWN))
	await _settle()
	_check(view.scroll_offset() == before + RoomMenuView.WHEEL_STEP and menu.is_open(), "коліщатко вниз — у другий бік; це не клік")
	var target := -1
	for i in COUNT:
		if i != menu.room_cursor and list.has_point(view.room_ticket(i).get_global_rect().get_center()):
			target = i
	_check(target >= 0, "після прокрутки у вікні є видимий квиток")
	var point := view.room_ticket(target).get_global_rect().get_center()
	_check(MenuPointer.index_at(tickets, point, list) == target, "точка над квитком після прокрутки — саме цей квиток")
	view._input(_motion(point))
	view._input(_button(point))
	a = _frames(menu, view, MenuInput.PRESS_FRAMES + 2)
	_check(a.type == "select" and int(a.room) == target and not menu.is_open(), "клік по ньому вибирає цю кімнату (№%d)" % (target + 1))

	# Клік у паузі: «Продовжити»
	_frame(menu, view, {"toggle": true})
	_frame(menu, view)
	await _settle()
	var resume := view.pause_ticket(RoomMenu.PauseItem.RESUME).get_global_rect().get_center()
	view._input(_button(resume))
	_check(_frames(menu, view, 3).type == "none" and menu.is_open(), "клік одразу після відкриття паузи нерухомою мишею не діє")
	view._input(_motion(resume))
	view._input(_button(resume))
	_check(_frames(menu, view, MenuInput.PRESS_FRAMES + 2).type == "resume" and not menu.is_open() and not view.visible,
			"миша зрушила — клік по «Продовжити» повертає в гру")
	view._input(_button(resume))
	_check(_frames(menu, view, 3).type == "none" and not menu.is_open(), "закрите меню на клік не реагує")

	# Підтвердження на квитку
	_frame(menu, view, {"toggle": true})
	_frame(menu, view)
	menu.pointer_hover(RoomMenu.PauseItem.QUIT)
	_frame(menu, view, {"confirm": true})
	_frame(menu, view)
	_check(menu.armed == RoomMenu.PauseItem.QUIT and view.pause_ticket(RoomMenu.PauseItem.QUIT).is_focused()
			and not view.pause_ticket(RoomMenu.PauseItem.QUIT).is_torn(), "зведений пункт у фокусі, корінець на місці")
	_check(view.pause_ticket(RoomMenu.PauseItem.QUIT).z_index == 1 and view.pause_ticket(RoomMenu.PauseItem.RESUME).z_index == 0,
			"квиток у фокусі малюється поверх сусідів, решта — ні")

	# Закрили з фокусом на останньому пункті — відкрили знову: одразу готовий стан, без переходу фокусу
	await _settle()
	_frame(menu, view, {"toggle": true})
	_frame(menu, view)
	_check(not menu.is_open() and _pause_tickets_clean(view, -1), "паузу закрито: усі квитки скинуто (без фокусу, корінці на місці)")
	_frame(menu, view, {"toggle": true})
	_check(menu.is_open() and _pause_tickets_clean(view, RoomMenu.PauseItem.RESUME),
			"відкрили знову: у фокусі лише «Продовжити», одразу в кінцевому стані")
	_frame(menu, view)
	# Натиснули «Продовжити» (корінець відірвано) — відкрили знову: корінець не «прилітає назад»
	_frame(menu, view, {"confirm": true})
	_frame(menu, view)
	await _settle()
	var resume_ticket := view.pause_ticket(RoomMenu.PauseItem.RESUME)
	_check(resume_ticket.is_torn() and resume_ticket.tear_amount() > 0.0, "натиснули «Продовжити»: корінець відривається")
	_check(_frames(menu, view, MenuInput.PRESS_FRAMES + 2).type == "resume" and not menu.is_open()
			and _pause_tickets_clean(view, -1), "меню закрилось: корінець одразу на місці")
	_frame(menu, view, {"toggle": true})
	_check(menu.is_open() and _pause_tickets_clean(view, RoomMenu.PauseItem.RESUME),
			"відкрили після натискання: жоден квиток не відірваний, у фокусі лише перший, без анімації")
	await _settle()
	_check(_pause_tickets_clean(view, RoomMenu.PauseItem.RESUME), "і за кілька кадрів стан той самий")

	# Квитки кімнат стоять врівень із квитками паузи
	_check(is_equal_approx(view.room_ticket(0).get_global_rect().position.x, view.pause_ticket(0).get_global_rect().position.x),
			"квитки кімнат і паузи на одній вертикалі (%.1f і %.1f)" % [view.room_ticket(0).get_global_rect().position.x,
			view.pause_ticket(0).get_global_rect().position.x])
	view.free()


## Усі квитки паузи в кінцевому стані без анімації: корінці на місці, у фокусі лише focused (−1 — жоден).
func _pause_tickets_clean(view: RoomMenuView, focused: int) -> bool:
	for i in RoomMenu.PAUSE_KEYS.size():
		var t := view.pause_ticket(i)
		var on := i == focused
		if t.is_torn() or t.tear_amount() != 0.0 or t.is_focused() != on or t.focus_amount() != (1.0 if on else 0.0) \
				or t.z_index != int(on):
			return false
	return true


func _test_main_view() -> void:
	var view := MainMenuView.new()
	root.add_child(view)
	var menu := MainMenu.new([MainMenu.Item.PLAY_LOCAL, MainMenu.Item.QUIT, MainMenu.Item.PLAY_LOCAL] as Array[int])
	view.hovered.connect(menu.pointer_hover)
	view.clicked.connect(menu.pointer_click)
	menu.open()
	var long_text := "a very long menu item title that cannot fit on one line of the ticket at all"
	var items: Array[Dictionary] = [
		{"number": menu.number(0), "text": "play"},
		{"number": menu.number(1), "text": "quit"},
		{"number": menu.number(2), "text": long_text},
		{"number": 4, "text": "online", "reason": "soon", "disabled": true},
		{"number": 5, "text": "online", "reason": "this mode will be available later in one of the future updates", "disabled": true},
	]
	var prompts: Array[Dictionary] = [
		ButtonPrompt.pad_glyph(InputManager.PadFamily.PLAYSTATION, JOY_BUTTON_A, "A").merged({"label": "select"}),
		ButtonPrompt.pad_glyph(InputManager.PadFamily.XBOX, JOY_BUTTON_B, "B").merged({"label": "back"}),
		ButtonPrompt.key_glyph("Enter").merged({"label": "select"}),
	]
	_check(prompts[0].glyph == ButtonPrompt.Glyph.CROSS and prompts[1].glyph == ButtonPrompt.Glyph.LETTER
			and prompts[1].text == "B" and prompts[2].glyph == ButtonPrompt.Glyph.KEY,
			"підказки: PlayStation — фігура ✕, Xbox — літера, клавіатура — клавіша")
	_check(ButtonPrompt.pad_glyph(InputManager.PadFamily.PLAYSTATION, JOY_BUTTON_B, "B").glyph == ButtonPrompt.Glyph.CIRCLE
			and ButtonPrompt.pad_glyph(InputManager.PadFamily.NINTENDO, JOY_BUTTON_A, "B").text == "B",
			"PlayStation «назад» — ○; Nintendo — літера за позицією")
	view.set_texts("title", items, prompts, "")
	view.show_menu(menu)
	await _settle()
	var focused := 0
	for i in 3:
		focused += int(view.ticket(i).is_focused())
	_check(focused == 1 and view.ticket(0).is_focused() and view.ticket(0).accent() == UiTokens.AMBER,
			"головне меню: рівно один квиток у фокусі, бурштиновий")
	_check(is_equal_approx(view.ticket(0).size.x, view.ticket(2).size.x) and is_equal_approx(view.ticket(0).size.x, MainMenuView.ITEM_WIDTH),
			"усі квитки однакової ширини")
	_check(is_equal_approx(view.ticket(0).size.y, view.ticket(1).size.y) and view.ticket(2).size.y > view.ticket(0).size.y * 1.5,
			"довга назва переноситься: квиток вищий (%d проти %d px)" % [view.ticket(2).size.y, view.ticket(0).size.y])
	# Недоступний пункт: тьмяніють заливка й назва, пояснення лишається читабельним
	var off := view.ticket(3)
	_check(is_equal_approx(off.modulate.a, 1.0) and is_equal_approx(off.fill_color().a, UiTokens.INACTIVE_ALPHA)
			and is_equal_approx(off.ink_color().a, UiTokens.INACTIVE_ALPHA) and is_equal_approx(view.ticket(1).fill_color().a, 1.0),
			"недоступний квиток: тьмяні заливка й назва, а не весь вузол")
	for back: Color in [UiTokens.BG_000, UiTokens.BG_100]:
		var c := _contrast(off.reason_color(), back.lerp(Color(off.fill_color(), 1.0), off.fill_color().a))
		_check(c >= MIN_CONTRAST, "пояснення недоступного пункту читабельне: контраст %.1f" % c)
	_check(is_equal_approx(off.size.y, view.ticket(0).size.y) and off.label_width() < view.ticket(0).label_width(),
			"коротке пояснення: квиток звичайної висоти, назва трохи вужча")
	# Довге пояснення переноситься й не стискає назву
	var wordy := view.ticket(4)
	_check(wordy.label_width() >= MainMenuView.ITEM_WIDTH * 0.4,
			"довге пояснення лишає назві нормальну ширину (%d із %d px)" % [wordy.label_width(), MainMenuView.ITEM_WIDTH])
	_check(wordy.size.y > view.ticket(0).size.y and wordy.size.y <= view.ticket(0).size.y * 2.0,
			"довге пояснення переноситься: квиток вищий, але в розумних межах (%d проти %d px)" % [wordy.size.y, view.ticket(0).size.y])
	var quit_rect := view.ticket(1).get_global_rect()
	view._input(_motion(Vector2(quit_rect.position.x + 2.0, quit_rect.get_center().y)))
	view.show_menu(menu)
	_check(menu.cursor == 1 and view.ticket(1).is_focused() and not view.ticket(0).is_focused(), "наведення на «Вийти» — фокус переходить")
	view._input(_button(quit_rect.get_center()))
	menu.update({})
	view.show_menu(menu)
	_check(menu.chosen == 1 and view.ticket(1).is_torn() and not view.ticket(0).is_torn(), "клік — корінець вибраного квитка відривається")
	view.free()


func _test_role_view() -> void:
	var view := RoleSelectView.new()
	root.add_child(view)
	view.hovered.connect(func(role: int) -> void: _role_hovers.append(role))
	view.clicked.connect(func(role: int) -> void: _role_clicks.append(role))
	view.set_texts("roles", ["heavy", "light"] as Array[String], "hint")
	view.show_state(0, ["", ""] as Array[String], "", false)
	view.visible = true
	await _settle()
	var card := view.card_rect(Sim.LIGHT)
	# Низ картки — під кнопкою з назвою ролі, де позначки гравців
	var low := Vector2(card.get_center().x, card.end.y - 4.0)
	view._input(_motion(low))
	view._input(_button(low))
	_check(_role_hovers == [Sim.LIGHT] and _role_clicks == [Sim.LIGHT], "картка ролі клікабельна цілком, не лише назва")
	view._input(_button(Vector2(card.end.x + 8.0, card.get_center().y)))
	_check(_role_clicks.size() == 1, "клік повз картки нічого не вибирає")
	var heavy := view.card_rect(Sim.HEAVY).get_center()
	view._input(_button(heavy))
	_check(_role_clicks == [Sim.LIGHT, Sim.HEAVY], "клік по картці важкого — роль важкого")
	view.visible = false
	view._input(_button(heavy))
	_check(_role_clicks.size() == 2, "схований екран ролей на мишу не реагує")
	view.free()


## Кнопки-підказки: опис дії за пристроєм і заміна рядка підказок.
func _test_prompts() -> void:
	var input := InputManager.new()
	var key := ButtonPrompt.for_action(input, JOY_BUTTON_A, "Enter", "select", InputManager.MENU_KEYBOARD)
	_check(key.glyph == ButtonPrompt.Glyph.KEY and key.text == "Enter" and key.label == "select",
			"підказка для клавіатури — клавіша з назвою й підписом дії")
	var pad := ButtonPrompt.pad_glyph(InputManager.PadFamily.XBOX, JOY_BUTTON_B, "B").merged({"label": "back"})
	if Input.get_connected_joypads().is_empty():
		_check(ButtonPrompt.for_action(input, JOY_BUTTON_A, "Enter", "select").glyph == ButtonPrompt.Glyph.KEY,
				"без геймпада й без пристрою — клавіша")
		_check(ButtonPrompt.for_action(input, JOY_BUTTON_B, "Backspace", "back", "pad7").glyph == ButtonPrompt.Glyph.KEY,
				"геймпад, що відкрив паузу, уже відключено — типовий вибір, без помилок")
	else:
		var id := Input.get_connected_joypads()[0]
		var own := ButtonPrompt.for_action(input, JOY_BUTTON_B, "Backspace", "back", "pad%d" % id)
		_check(own.glyph != ButtonPrompt.Glyph.KEY and own.label == "back",
				"підказка для геймпада, що відкрив паузу, — його кнопка, а не клавіша")
	input.free()

	var first: Array[Dictionary] = [key, pad]
	var row := ButtonPrompt.row(first)
	root.add_child(row)
	await _settle()
	_check(row.get_child_count() == 2, "рядок підказок: по вузлу на підказку")
	var cross := ButtonPrompt.pad_glyph(InputManager.PadFamily.PLAYSTATION, JOY_BUTTON_A, "A").merged({"label": "select"})
	var second: Array[Dictionary] = [cross, pad, key]
	ButtonPrompt.fill_row(row, second)
	_check(row.get_child_count() == 3, "заміна рядка: старі вузли прибрано одразу, нових рівно три")
	await _settle()
	var ok := true
	for i in second.size():
		var prompt := row.get_child(i) as ButtonPrompt
		ok = ok and prompt != null and prompt.glyph() == second[i].glyph and prompt.glyph_text() == second[i].text \
				and prompt.size.x > 0.0 and prompt.size.y > 0.0
	_check(ok and row.size.x > 0.0, "після заміни рядка в кожної підказки свій значок і ненульовий розмір")
	var key_prompt := row.get_child(2) as ButtonPrompt
	var pad_prompt := row.get_child(1) as ButtonPrompt
	_check(key_prompt.size.x > pad_prompt.size.x - 1.0 and is_equal_approx(key_prompt.size.y, pad_prompt.size.y),
			"клавіша з назвою не вужча за круглу кнопку, висота рядка однакова")
	row.free()


func _contrast(fg: Color, bg: Color) -> float:
	var l1 := _luminance(fg)
	var l2 := _luminance(bg)
	return (maxf(l1, l2) + 0.05) / (minf(l1, l2) + 0.05)


func _luminance(c: Color) -> float:
	var lin := func(v: float) -> float:
		return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)


func _test_cursor_rule() -> void:
	_check(MenuPointer.cursor_visible(true, 100.0, 2.0), "у меню курсор миші видно завжди")
	_check(MenuPointer.cursor_visible(false, 1.9, 2.0), "у грі курсор видно, поки миша щойно рухалась")
	_check(not MenuPointer.cursor_visible(false, 2.0, 2.0), "у грі курсор ховається, коли миша не рухалась заданий час")


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
