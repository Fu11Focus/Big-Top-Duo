extends SceneTree
## Меню на справжніх View (RoomMenuView, MainMenuView, OnlineMenuView, RoleSelectView) разом із їхньою логікою
## (RoomMenu, MainMenu, OnlineMenu на підставному Steam):
## події миші проходять через _input View і розкладку вузлів, як у грі. Перевіряє квитки (рівно один у фокусі, колір
## фокусу гравця, відрив корінця, незсунута зона влучання, перенесення довгої назви), подвійний клік по «Кімнати»,
## влучання в список після прокрутки й обрізання вікном прокрутки, коліщатко, прокрутку за геймпадом після миші,
## клік у паузі, клік по картці ролі й квитки ролей, екран «Грати онлайн» (сторінки, список друзів із прокруткою,
## клік по підказці «Назад»), правило показу курсора миші.
## Режим миші (Input.mouse_mode) headless-рушій не зберігає, тож його відновлення в GameScreen._exit_tree тут
## не перевірити: перевіряємо саме правило (MenuPointer.cursor_visible).
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")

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
	InputManager.pads_override = [] # підказки й меню не залежать від геймпадів, підключених до ПК, де йде прогін
	await _test_pause_view()
	await _test_main_view()
	await _test_online_view()
	await _test_settings_view(false)
	await _test_settings_view(true)
	await _test_pause_settings_page()
	await _test_reduced_motion_ticket()
	await _test_role_view()
	await _test_prompts()
	_test_cursor_rule()
	_test_ticket_edges()
	_test_ticket_cuts()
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
	var pause_items: Array[String] = ["resume", "restart", "rooms", "controls", "settings", "main menu", "quit"]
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
	# Справжні тексти: недоступний «Грати онлайн» з поясненням — назва в один рядок, квиток як сусідні, обома мовами
	var locale := TranslationServer.get_locale()
	for lang: String in ["uk", "en"]:
		TranslationServer.set_locale(lang)
		for reason_key: String in [SteamHub.NO_CLIENT_KEY, SteamHub.NO_PLUGIN_KEY]:
			var real: Array[Dictionary] = [
				{"number": 1, "text": tr("menu.main.play_local")},
				{"number": 2, "text": tr("menu.main.play_online"), "reason": tr(reason_key), "disabled": true},
				{"number": 3, "text": tr("menu.main.quit")},
			]
			view.set_texts("title", real, prompts, "")
			await _settle()
			var online_ticket := view.ticket(1)
			var title_width := online_ticket.get_theme_font(&"font", &"MenuItem").get_string_size(real[1].text,
					HORIZONTAL_ALIGNMENT_LEFT, -1, UiTokens.SIZE_MENU_ITEM).x
			var reason_font := online_ticket.get_theme_font(&"font", &"Caption")
			_check(online_ticket._reason_size().y < reason_font.get_height(UiTokens.SIZE_CAPTION) * 1.5,
					"%s, «%s»: причина недоступності — в один рядок (%d px)" % [lang, tr(reason_key), online_ticket._reason_size().y])
			_check(is_equal_approx(online_ticket.size.y, view.ticket(0).size.y) and online_ticket.label_width() >= title_width,
					"%s, «%s»: недоступний «Грати онлайн» — назва в один рядок, квиток звичайної висоти (%d проти %d px)" % [
					lang, tr(reason_key), online_ticket.size.y, view.ticket(0).size.y])
	TranslationServer.set_locale(locale)
	view.set_texts("title", items, prompts, "")
	await _settle()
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
	# Підказка дії — одна: «Закріпити», поки роль вільна; «Скасувати», коли закріплена
	var pads := InputManager.new()
	root.add_child(pads)
	var free_prompt := RoleSelectView.action_prompt(pads, false, "lock", "unlock")
	var locked_prompt := RoleSelectView.action_prompt(pads, true, "lock", "unlock")
	_check(free_prompt.label == "lock" and locked_prompt.label == "unlock",
			"підказка дії екрана ролей: вільна роль — «Закріпити», закріплена — «Скасувати»")
	pads.free()
	var role_prompts: Array[Dictionary] = [
		ButtonPrompt.key_glyph("Enter").merged({"label": "lock"}),
		ButtonPrompt.key_glyph("P").merged({"label": "menu"})]
	view.set_texts("roles", ["heavy", "light"] as Array[String], role_prompts)
	view.show_state(0, ["", ""] as Array[String], "", false)
	view.visible = true
	await _settle()
	# Ролі — квитки: фокус кольором героя цієї ролі, у закріпленої відірвано корінець, до вибору — тьмяні
	var heavy_ticket := view.ticket(Sim.HEAVY)
	var light_ticket := view.ticket(Sim.LIGHT)
	_check(heavy_ticket.is_focused() and not light_ticket.is_focused() and heavy_ticket.accent() == UiTokens.HERO_HEAVY,
			"екран ролей: квиток під курсором у фокусі, кольором важкого")
	_check(is_equal_approx(heavy_ticket.size.x, RoleSelectView.CARD_WIDTH) and is_equal_approx(heavy_ticket.size.y, light_ticket.size.y)
			and heavy_ticket.label_width() > RoleSelectView.CARD_WIDTH * 0.5,
			"квитки ролей однакові, назві вистачає місця (%d px)" % heavy_ticket.label_width())
	view.show_state(Sim.LIGHT, ["partner", "you"] as Array[String], "pick", false)
	_check(light_ticket.is_focused() and not heavy_ticket.is_focused() and light_ticket.accent() == UiTokens.HERO_LIGHT
			and not light_ticket.is_torn(), "курсор на легкому — фокус кольором легкого, корінець на місці")
	view.show_state(Sim.LIGHT, ["partner", "you"] as Array[String], "locked", false, Sim.LIGHT)
	_check(light_ticket.is_torn() and not heavy_ticket.is_torn(), "роль закріплено — корінець її квитка відірвано")
	view.show_state(-1, ["", ""] as Array[String], "connecting", true)
	_check(not light_ticket.is_focused() and not light_ticket.is_torn()
			and is_equal_approx(light_ticket.fill_color().a, UiTokens.INACTIVE_ALPHA), "ще з'єднуємось: квитки тьмяні, без фокусу")
	view.show_state(0, ["", ""] as Array[String], "", false)
	_check(is_equal_approx(light_ticket.fill_color().a, 1.0), "ролі вже обирають — квитки звичайні")
	var prompt_row := view.find_children("*", "HBoxContainer", true, false).filter(
			func(n: Node) -> bool: return n.get_child_count() == 2 and n.get_child(0) is ButtonPrompt)
	_check(prompt_row.size() == 1 and "|".join(view.prompt_labels()) == "lock|menu",
			"унизу екрана ролей — рядок із двох кнопок-підказок: дія й вихід")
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


## Модель екрана «Грати онлайн» без перекладу (ключі замість текстів) — те саме, що збирає app.gd.
func _online_model(menu: OnlineMenu) -> Dictionary:
	var items: Array[Dictionary] = []
	var list := menu.items()
	for i in list.size():
		if list[i] == OnlineMenu.Item.FRIEND:
			items.append({"number": i + 1, "text": String(menu.friends[i].name), "reason": menu.friend_note_key(i)})
		else:
			items.append({"number": i + 1, "text": String(OnlineMenu.ITEM_KEYS[list[i]]), "reason": ""})
	var prompts: Array[Dictionary] = []
	if not list.is_empty():
		prompts.append(ButtonPrompt.key_glyph("Enter").merged({"label": "select", "action": "confirm"}))
	prompts.append(ButtonPrompt.key_glyph("Backspace").merged({"label": "back", "action": "back"}))
	var status := ""
	if menu.status().key != "":
		status = "%s %s" % [menu.status().key, menu.status().name]
	if menu.notice != "" and (menu.page == OnlineMenu.Page.ROOT or menu.page == OnlineMenu.Page.INVITED):
		status = menu.notice if status == "" else "%s\n%s" % [menu.notice, status]
	return {"page": menu.page, "title": menu.title_key(), "status": status, "items": items,
			"compact": menu.page == OnlineMenu.Page.FRIENDS, "prompts": prompts}


## Екран «Грати онлайн» на справжньому View з логікою на підставному Steam: квитки сторінок, рядок стану, миша,
## клік по підказці «Назад», список друзів із прокруткою за курсором і обрізанням вікном прокрутки.
func _test_online_view() -> void:
	const FRIENDS := 14
	var world := {}
	var fake := FakeSteam.new(world, 76561198000001234, "Me")
	for i in FRIENDS:
		FakeSteam.new(world, 76561198000002000 + i, "Friend %02d" % i)
		fake.friend_ids.append(76561198000002000 + i)
	var service := SteamService.new()
	service.start(SteamService.TEST_APP_ID, fake)
	var lobby := SteamLobby.new(service)
	var menu := OnlineMenu.new(lobby)
	menu.invite_guard = 0
	var view := OnlineMenuView.new()
	root.add_child(view)
	view.hovered.connect(menu.pointer_hover)
	view.clicked.connect(menu.pointer_click)
	view.back_clicked.connect(menu.pointer_back)
	menu.open({}, {}, "the partner left")
	var now := [0]
	var actions: Array[String] = []
	var frame := func(buttons: Dictionary = {}) -> void:
		now[0] += 16667
		lobby.update(now[0])
		var a := menu.update(buttons, {}, now[0])
		if a.type != "none":
			actions.append(a.type)
		view.set_model(_online_model(menu))
		view.show_menu(menu)
	var frames := func(count: int) -> void:
		for i in count:
			frame.call()
	frame.call()
	await _settle()
	var focused := 0
	for i in view.ticket_count():
		focused += int(view.ticket(i).is_focused())
	_check(view.ticket_count() == 3 and focused == 1 and view.ticket(0).is_focused() and view.ticket(0).accent() == UiTokens.AMBER,
			"онлайн, корінь: три квитки, рівно один у фокусі, бурштиновий")
	_check(view.title_text() == "menu.online.title" and view.status_text() == "the partner left",
			"на корені — заголовок і причина кінця минулої гри")
	_check(is_equal_approx(view.ticket(0).size.x, MainMenuView.ITEM_WIDTH) and view.list_rect().size.y < OnlineMenuView.LIST_MAX_HEIGHT,
			"квитки тієї ж ширини, що в головному меню; короткий список не розтягнуто")
	# Миша: наведення, клік, подвійний клік у ту саму точку
	var wait_rect := view.ticket(1).get_global_rect()
	view._input(_motion(Vector2(wait_rect.position.x + 2.0, wait_rect.get_center().y)))
	frame.call()
	_check(menu.cursor == 1 and view.ticket(1).is_focused() and not view.ticket(0).is_focused(), "наведення на «Чекати запрошення» — фокус переходить")
	view._input(_button(wait_rect.get_center()))
	frame.call()
	_check(menu.pressed_item == 1 and view.ticket(1).is_torn() and menu.page == OnlineMenu.Page.ROOT, "клік — корінець відривається")
	frames.call(MenuInput.PRESS_FRAMES)
	await _settle()
	_check(menu.page == OnlineMenu.Page.WAITING and view.ticket_count() == 1 and view.ticket(0).is_focused()
			and not view.ticket(0).is_torn() and view.ticket(0).tear_amount() == 0.0,
			"сторінка очікування: один квиток «Скасувати» у фокусі, без відірваного корінця з минулої сторінки")
	_check(view.status_text().begins_with("menu.online.status.waiting_invite") and view.title_text() == "menu.online.wait_invite",
			"заголовок і рядок стану — сторінки очікування")
	view._input(_button(view.ticket(0).get_global_rect().get_center()))
	frames.call(3)
	_check(menu.page == OnlineMenu.Page.WAITING, "клік у ту саму точку одразу після зміни сторінки нічого не скасовує")
	# Клік по підказці «Назад»
	var back := view.back_prompt_rect()
	_check(back.has_area(), "підказка «Назад» є на екрані")
	frames.call(OnlineMenu.CLICK_GUARD)
	view._input(_button(back.get_center()))
	frame.call()
	_check(menu.page == OnlineMenu.Page.ROOT and actions.is_empty(), "клік по підказці «Назад» — на корінь")
	_check(view.status_text() == "", "причини кінця гри після повернення на корінь уже немає: рядок стану сховано")
	# Список друзів: прокрутка за курсором, обрізання вікном
	menu.pointer_hover(0)
	frame.call({"confirm": true})
	frames.call(MenuInput.PRESS_FRAMES + 3)
	await _settle()
	_check(menu.page == OnlineMenu.Page.FRIENDS and view.ticket_count() == FRIENDS and view.ticket(0).is_focused(),
			"список друзів: по квитку на друга, перший у фокусі")
	var list := view.list_rect()
	_check(is_equal_approx(list.size.y, OnlineMenuView.LIST_MAX_HEIGHT) and view.scroll_offset() == 0,
			"довгий список обмежено за висотою (%d px)" % list.size.y)
	_check(view.ticket(0).size.y < MainMenuView.ITEM_WIDTH * 0.15, "квитки друзів дрібніші за пункти меню (%d px)" % view.ticket(0).size.y)
	var last := view.ticket(FRIENDS - 1).get_global_rect().get_center()
	_check(not list.has_point(last), "останній друг — за краєм вікна списку")
	view._input(_motion(last))
	view._input(_button(last))
	frames.call(MenuInput.PRESS_FRAMES + 2)
	_check(menu.cursor == 0 and fake.invites_sent.is_empty(), "миша над невидимим (обрізаним) квитком нічого не робить")
	for i in FRIENDS - 1:
		frame.call({"down": true})
		frame.call()
	await _settle()
	_check(menu.cursor == FRIENDS - 1 and view.scroll_offset() > 0
			and list.has_point(view.ticket(FRIENDS - 1).get_global_rect().get_center()), "«вниз» до останнього друга — список прокрутився за курсором")
	var before := view.scroll_offset()
	view._input(_button(list.get_center(), MOUSE_BUTTON_WHEEL_UP))
	await _settle()
	_check(view.scroll_offset() == before - OnlineMenuView.WHEEL_STEP and menu.page == OnlineMenu.Page.FRIENDS,
			"коліщатко прокручує список; це не клік")
	frame.call({"confirm": true})
	frames.call(MenuInput.PRESS_FRAMES + 2)
	await _settle()
	_check(fake.invites_sent.size() == 1 and view.status_text().begins_with("menu.online.status.waiting_for Friend %02d" % (FRIENDS - 1)),
			"A на другові — запрошення; рядок стану «чекаємо на <нік>»")
	frame.call({"back": true})
	frame.call()
	_check(menu.page == OnlineMenu.Page.ROOT and lobby.state == SteamLobby.State.IDLE and view.ticket_count() == 3,
			"B зі списку друзів — корінь, лобі покинуто")
	view.free()
	FakeSteam.dispose_world(world)


func _settings_model(menu: SettingsMenu, values: Array[String]) -> Dictionary:
	var items: Array[Dictionary] = []
	for i in menu.items.size():
		items.append({"number": menu.number(i), "text": menu.item_key(i), "value": values[i]})
	var prompts: Array[Dictionary] = [
		ButtonPrompt.key_glyph("Enter").merged({"label": "select", "action": "confirm"}),
		ButtonPrompt.key_glyph("Backspace").merged({"label": "back", "action": "back"})]
	return {"title": "settings", "logo": "BIG TOP DUO", "items": items, "prompts": prompts}


## Екран налаштувань на справжньому View: квитки зі значенням праворуч, один у фокусі, миша (наведення, клік, клік по
## підказці «Назад»). in_panel — розкладка паузи (вікно по центру, колір героя), інакше колонка головного меню.
func _test_settings_view(in_panel: bool) -> void:
	var what := "налаштування (пауза)" if in_panel else "налаштування (головне меню)"
	var view := SettingsMenuView.new()
	view.in_panel = in_panel
	root.add_child(view)
	var menu := SettingsMenu.new()
	view.hovered.connect(menu.pointer_hover)
	view.clicked.connect(menu.pointer_click)
	view.back_clicked.connect(menu.pointer_back)
	menu.open()
	var values: Array[String] = ["English", "off", "off", ""]
	if in_panel:
		view.set_focus_slot(Sim.LIGHT)
	view.set_model(_settings_model(menu, values))
	view.show_menu(menu)
	await _settle()
	var focused := 0
	for i in view.ticket_count():
		focused += int(view.ticket(i).is_focused())
	_check(view.ticket_count() == 4 and focused == 1 and view.ticket(0).is_focused() and view.title_text() == "settings",
			"%s: чотири квитки, рівно один у фокусі — «Мова»" % what)
	_check(view.ticket(0).accent() == (UiTokens.HERO_LIGHT if in_panel else UiTokens.AMBER)
			and is_equal_approx(view.ticket(0).focus_amount(), 1.0), "%s: колір фокусу, одразу в готовому стані" % what)
	var screen := root.get_visible_rect()
	var inside := true
	for i in view.ticket_count():
		inside = inside and screen.encloses(view.ticket(i).get_global_rect())
	_check(inside and is_equal_approx(view.ticket(0).size.y, view.ticket(3).size.y),
			"%s: усі квитки на екрані, зі значенням і без — однакової висоти" % what)
	_check(view.ticket(0).label_width() < view.ticket(3).label_width(), "%s: значення стоїть праворуч на квитку, назві лишається місце" % what)
	var center_x := view.ticket(0).get_global_rect().get_center().x
	if in_panel:
		_check(absf(center_x - screen.get_center().x) < 2.0, "%s: вікно по центру екрана" % what)
	else:
		_check(center_x > screen.get_center().x, "%s: колонка в правій половині екрана" % what)
	for color: Color in [view.ticket(0).fill_color(), view.ticket(1).fill_color()]:
		var ticket := view.ticket(0) if color == view.ticket(0).fill_color() else view.ticket(1)
		_check(_contrast(ticket.reason_color(), color) >= MIN_CONTRAST,
				"%s: значення читабельне на квитку (%s): контраст %.1f" % [what, "у фокусі" if ticket.is_focused() else "без фокусу",
				_contrast(ticket.reason_color(), color)])
	# Нове значення перемальовує квиток
	values[0] = "Ukrainian language name"
	view.set_model(_settings_model(menu, values))
	await _settle()
	_check(view.ticket_count() == 4 and view.ticket(0).is_focused(), "%s: зміна значення квитків не перебудовує" % what)
	# Миша
	var third := view.ticket(2).get_global_rect().get_center()
	view._input(_motion(third))
	view.show_menu(menu)
	_check(menu.cursor == 2 and view.ticket(2).is_focused() and not view.ticket(0).is_focused(), "%s: наведення переносить фокус" % what)
	view._input(_button(third))
	var got := ""
	for i in MenuInput.PRESS_FRAMES + 2:
		var a := menu.update({})
		view.show_menu(menu)
		if i == 0:
			_check(menu.pressed_item == 2 and view.ticket(2).is_torn(), "%s: клік — корінець відривається" % what)
		if a.type != "none":
			got = a.type
	_check(got == "reduced_motion" and menu.is_open() and not view.ticket(2).is_torn(), "%s: клік по «Менше руху» — дія, корінець повернувся" % what)
	var back := view.back_prompt_rect()
	_check(back.has_area() and screen.encloses(back), "%s: підказка «Назад» на екрані" % what)
	view._input(_button(back.get_center()))
	_check(menu.update({}).type == "back" and not menu.is_open(), "%s: клік по підказці «Назад» — назад" % what)
	view.visible = false
	view._input(_button(third))
	menu.open()
	_check(menu.update({}).type == "none", "%s: схований екран на мишу не реагує" % what)
	view.free()


## Пауза на сторінці налаштувань: вікно паузи сховане (на його місці екран налаштувань), після повернення — готовий
## стан із фокусом на «Налаштування», усі шість пунктів на екрані.
func _test_pause_settings_page() -> void:
	var view := _pause_view()
	var menu := RoomMenu.new()
	menu.click_guard = 0
	view.hovered.connect(menu.pointer_hover)
	view.clicked.connect(menu.pointer_click)
	_frame(menu, view, {"toggle": true})
	_frame(menu, view)
	await _settle()
	var screen := root.get_visible_rect()
	var inside := true
	for i in RoomMenu.PAUSE_KEYS.size():
		inside = inside and screen.grow(-UiTokens.SPACE_4).encloses(view.pause_ticket(i).get_global_rect())
	_check(RoomMenu.PAUSE_KEYS.size() == 7 and inside, "пауза: усі сім пунктів уміщаються на екрані")
	menu.pointer_hover(RoomMenu.PauseItem.CONTROLS)
	_frame(menu, view, {"confirm": true})
	var a := _frames(menu, view, MenuInput.PRESS_FRAMES + 2)
	_check(a.type == "controls" and menu.page == RoomMenu.Page.CONTROLS and menu.is_open() and not view.visible,
			"«Керування»: меню паузи відкрите (гра стоїть), але його вікно сховане")
	menu.leave_subpage()
	_frame(menu, view)
	_check(view.visible and _pause_tickets_clean(view, RoomMenu.PauseItem.CONTROLS),
			"назад із керування: вікно паузи знову видно, у фокусі «Керування», без анімації")
	menu.pointer_hover(RoomMenu.PauseItem.SETTINGS)
	_frame(menu, view, {})
	_frame(menu, view, {"confirm": true})
	a = _frames(menu, view, MenuInput.PRESS_FRAMES + 2)
	_check(a.type == "settings" and menu.page == RoomMenu.Page.SETTINGS and menu.is_open() and not view.visible,
			"«Налаштування»: меню паузи відкрите (гра стоїть), але його вікно сховане")
	var at := view.pause_ticket(RoomMenu.PauseItem.QUIT).get_global_rect().get_center()
	view._input(_motion(at))
	view._input(_button(at))
	_check(_frames(menu, view, 3).type == "none" and menu.armed == -1, "миша по схованому вікну паузи нічого не робить")
	menu.leave_subpage()
	_frame(menu, view)
	_check(view.visible and _pause_tickets_clean(view, RoomMenu.PauseItem.SETTINGS),
			"назад із налаштувань: вікно паузи знову видно, у фокусі «Налаштування», без анімації")
	view.free()


## «Менше руху»: квиток не нахиляється й не відриває корінець, а натискання видно зміною кольору.
func _test_reduced_motion_ticket() -> void:
	var box := Control.new()
	root.add_child(box)
	var t := TicketItem.new()
	t.set_ticket_size(400.0)
	t.set_content(1, "item")
	box.add_child(t)
	await _settle()
	var idle := t.fill_color()
	t.set_torn(true)
	_check(t.fill_color() == idle, "звичайний режим: натиснутий квиток кольору не міняє (відривається корінець)")
	t.set_torn(false)
	t.snap()
	UiMotion.reduced = true
	t.set_focused(true)
	_check(is_equal_approx(t.focus_amount(), 1.0), "менше руху: фокус — одразу, без анімації нахилу")
	var focused := t.fill_color()
	t.set_torn(true)
	var pressed := t.fill_color()
	_check(pressed != focused and _luminance(pressed) > _luminance(focused), "менше руху: натиснутий квиток у фокусі світлішає")
	_check(_contrast(t.ink_color(), pressed) >= MIN_CONTRAST, "назва на натиснутому квитку читабельна: контраст %.1f" % _contrast(t.ink_color(), pressed))
	t.set_torn(false)
	_check(t.fill_color() == focused, "відпустили — колір повернувся")
	t.set_focused(false)
	var plain := t.fill_color()
	t.set_torn(true)
	_check(_luminance(t.fill_color()) > _luminance(plain), "менше руху: і без фокусу (клік мишею) натискання видно")
	t.set_torn(false)
	UiMotion.reduced = false
	_check(is_equal_approx(UiMotion.scale(), 1.0) and is_equal_approx(UiMotion.scale(0.3), 1.0), "звичайний режим: рух без змін")
	UiMotion.reduced = true
	_check(is_equal_approx(UiMotion.scale(), 0.0) and is_equal_approx(UiMotion.scale(0.3), 0.3), "менше руху: рух вимкнено або послаблено")
	UiMotion.reduced = false
	box.free()


## Кнопки-підказки: опис дії за пристроєм і заміна рядка підказок.
func _test_prompts() -> void:
	var input := InputManager.new()
	var key := ButtonPrompt.for_action(input, JOY_BUTTON_A, "Enter", "select", InputManager.MENU_KEYBOARD)
	_check(key.glyph == ButtonPrompt.Glyph.KEY and key.text == "Enter" and key.label == "select",
			"підказка для клавіатури — клавіша з назвою й підписом дії")
	var pad := ButtonPrompt.pad_glyph(InputManager.PadFamily.XBOX, JOY_BUTTON_B, "B").merged({"label": "back"})
	# Підставний перелік геймпадів: обидві гілки перевіряються завжди, хоч би що було підключено до ПК
	InputManager.pads_override = []
	_check(ButtonPrompt.for_action(input, JOY_BUTTON_A, "Enter", "select").glyph == ButtonPrompt.Glyph.KEY,
			"без геймпада й без пристрою — клавіша")
	_check(ButtonPrompt.for_action(input, JOY_BUTTON_B, "Backspace", "back", "pad7").glyph == ButtonPrompt.Glyph.KEY,
			"геймпад, що відкрив паузу, уже відключено — типовий вибір, без помилок")
	InputManager.pads_override = [3]
	var own := ButtonPrompt.for_action(input, JOY_BUTTON_B, "Backspace", "back", "pad3")
	_check(own.glyph != ButtonPrompt.Glyph.KEY and own.label == "back",
			"підказка для геймпада, що відкрив паузу, — його кнопка, а не клавіша")
	_check(ButtonPrompt.for_action(input, JOY_BUTTON_A, "Enter", "select").glyph != ButtonPrompt.Glyph.KEY,
			"геймпад підключено, пристрій не вказано — кнопка геймпада")
	InputManager.pads_override = []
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


## Гладкий край квитка: контур, зсунутий на пів пікселя назовні й усередину, і розкладка пунктиру відриву.
func _test_ticket_edges() -> void:
	var rect := Rect2(10, 20, 300, 80)
	var outline := TicketItem.shape(rect, true, true)
	var d := 0.5
	var outer := TicketItem.offset_outline(outline, d)
	var inner := TicketItem.offset_outline(outline, -d)
	_check(outer.size() == outline.size() and inner.size() == outline.size(), "зсунутий контур має стільки ж вершин")
	var outside := true
	var inside := true
	var near := true
	var box := Rect2(outer[0], Vector2.ZERO)
	for i in outline.size():
		outside = outside and not Geometry2D.is_point_in_polygon(outer[i], outline)
		inside = inside and Geometry2D.is_point_in_polygon(inner[i], outline)
		# Кут зсувається по діагоналі (d·√2), решта вершин — на d; далі край не «розпухає»
		near = near and outer[i].distance_to(outline[i]) <= d * sqrt(2.0) + 0.01 \
				and outer[i].distance_to(outline[i]) >= d - 0.01
		box = box.expand(outer[i])
	_check(outside, "зовнішній контур лежить поза квитком")
	_check(inside, "внутрішній контур лежить у квитку")
	_check(near, "вершини зсунуто на пів пікселя, кути — по діагоналі")
	_check(box.is_equal_approx(rect.grow(d)), "зовнішній контур більший за квиток рівно на зсув: %s" % box)
	_check(not Geometry2D.triangulate_polygon(inner).is_empty(), "внутрішній контур розбивається на трикутники")
	# Виріз на всю висоту дає подвійні точки на кутах: зсув не має ламатися (NaN) і лишається малим
	var tight := TicketItem.shape(Rect2(0, 0, 100, 2.0 * UiTokens.TICKET_CUT_RADIUS), true, true)
	var tight_outer := TicketItem.offset_outline(tight, d)
	var finite := true
	for i in tight.size():
		finite = finite and tight_outer[i].is_finite() and tight_outer[i].distance_to(tight[i]) <= d / TicketItem.MITER_MIN
	_check(finite, "контур із вирізом на всю висоту зсувається без зламів")
	# Пунктир: штрих і проміжок по 6, крайні штрихи впираються в кінці лінії
	var spans := TicketItem.dash_spans(8.0, 72.0, 6.0)
	_check(spans.size() == 12, "64 px пунктиру по 6 — шість штрихів: %d" % (spans.size() / 2))
	_check(is_equal_approx(spans[0], 8.0) and is_equal_approx(spans[spans.size() - 1], 72.0), "пунктир від краю до краю")
	var ordered := true
	for i in range(1, spans.size()):
		ordered = ordered and spans[i] > spans[i - 1]
	_check(ordered, "штрихи пунктиру йдуть по порядку й не накладаються")
	_check(is_equal_approx(spans[3] - spans[2], 6.0) and is_equal_approx(spans[4] - spans[3], 6.0),
			"внутрішній штрих і проміжок завдовжки з крок пунктиру")
	_check(TicketItem.dash_spans(0.0, 4.0, 6.0) == PackedFloat32Array([0.0, 4.0]), "коротка лінія — один суцільний штрих")
	_check(TicketItem.dash_spans(5.0, 5.0, 6.0).is_empty(), "порожня лінія — без штрихів")


## Вирізи — справжні отвори: дуга заходить у прямокутник квитка, а сяйво йде за контуром і світить в отвір.
func _test_ticket_cuts() -> void:
	var rect := Rect2(10, 20, 300, 80)
	var r := float(UiTokens.TICKET_CUT_RADIUS)
	var glow := float(UiTokens.TICKET_GLOW_SIZE)
	var mid := rect.position.y + rect.size.y * 0.5
	var outline := TicketItem.shape(rect, true, true)
	var in_rect := true
	for point in outline:
		in_rect = in_rect and rect.grow(0.01).has_point(point)
	_check(in_rect, "контур із вирізами не виходить за прямокутник квитка")
	_check(not Geometry2D.is_point_in_polygon(Vector2(rect.position.x + r * 0.5, mid), outline)
			and not Geometry2D.is_point_in_polygon(Vector2(rect.end.x - r * 0.5, mid), outline),
			"у вирізах квитка немає: там отвір")
	_check(Geometry2D.is_point_in_polygon(Vector2(rect.position.x + r * 1.5, mid), outline), "за вирізом квиток є")
	_check(not Geometry2D.triangulate_polygon(outline).is_empty(), "контур із вирізами розбивається на трикутники")
	_check(not Geometry2D.is_point_in_polygon(Vector2(rect.position.x + r * 0.5, mid), TicketItem.shape(rect, true, false))
			and Geometry2D.is_point_in_polygon(Vector2(rect.end.x - r * 0.5, mid), TicketItem.shape(rect, true, false)),
			"корінець має виріз лише ліворуч")
	# Сяйво: у кожній вершині сітки сила дорівнює 1 − відстань до краю квитка / розмір сяйва
	for cuts: Array in [[true, true], [false, true], [false, false]]:
		var mesh := TicketItem.glow_mesh(rect, cuts[0], cuts[1], glow)
		var points: PackedVector2Array = mesh["points"]
		var alphas: PackedFloat32Array = mesh["alphas"]
		var indices: PackedInt32Array = mesh["indices"]
		var shape_now := TicketItem.shape(rect, cuts[0], cuts[1])
		var exact := points.size() == alphas.size() and indices.size() % 3 == 0 and not indices.is_empty()
		var worst := 0.0
		for i in points.size():
			exact = exact and points[i].is_finite()
			worst = maxf(worst, absf(alphas[i] - clampf(1.0 - _outline_distance(points[i], shape_now) / glow, 0.0, 1.0)))
		for index in indices:
			exact = exact and index >= 0 and index < points.size()
		_check(exact and worst < 0.01, "сяйво спадає з відстанню до контуру (вирізи %s): похибка %.3f" % [cuts, worst])
	var whole := TicketItem.glow_mesh(rect, true, true, glow)
	var hole := (whole["points"] as PackedVector2Array).find(Vector2(rect.position.x, mid))
	_check(hole >= 0 and is_equal_approx((whole["alphas"] as PackedFloat32Array)[hole], 1.0 - r / glow),
			"посередині отвору сяйво слабше, ніж на краю")
	# Виріз на всю висоту: кути виріза збігаються з кутами квитка
	var tight_rect := Rect2(0, 0, 100, 2.0 * r)
	var tight := TicketItem.glow_mesh(tight_rect, true, true, glow)
	var tight_shape := TicketItem.shape(tight_rect, true, true)
	var tight_ok := true
	for i in (tight["points"] as PackedVector2Array).size():
		var point: Vector2 = tight["points"][i]
		var alpha: float = tight["alphas"][i]
		tight_ok = tight_ok and point.is_finite() \
				and absf(alpha - clampf(1.0 - _outline_distance(point, tight_shape) / glow, 0.0, 1.0)) < 0.01
	_check(tight_ok, "сяйво квитка з вирізом на всю висоту без зламів")


## Відстань від точки до контуру (замкненої ламаної).
func _outline_distance(point: Vector2, outline: PackedVector2Array) -> float:
	var best := INF
	for i in outline.size():
		var nearest := Geometry2D.get_closest_point_to_segment(point, outline[i], outline[(i + 1) % outline.size()])
		best = minf(best, point.distance_to(nearest))
	return best


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
