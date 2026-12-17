extends SceneTree
## Екран керування (ControlsScreen — логіка, ControlsView — вузол) і нові значки ButtonPrompt:
## написи кнопок геймпадів за родиною (RB / R1, Menu / Options, View / Share) й клавіш; значки стіка, хрестовини,
## бампера, службових кнопок і клавіш-стрілок; перелік дій, прив'язки саме з InputManager (а не власні числа),
## позначки героїв (удар пузом — важкий; батіг і ривок — легкий), розкладки геймпад / клавіатура, вибір значків
## за пристроєм; відкриття й закриття («Назад», утримана кнопка не закриває, клік по підказці); переклад рядків.
## Запуск: tools/test.sh

const F := InputManager.PadFamily
const G := ButtonPrompt.Glyph
const EXPECTED_IDS: Array[String] = ["move", "jump", "bump", "action", "ability", "dash", "restart", "leave", "pause"]

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_labels()
	_test_glyphs()
	_test_pad_model()
	_test_keyboard_model()
	_test_device_choice()
	_test_logic()
	await _test_prompt_nodes()
	await _test_view()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _test_labels() -> void:
	_check(InputManager.family_button_label(F.XBOX, JOY_BUTTON_RIGHT_SHOULDER) == "RB"
			and InputManager.family_button_label(F.PLAYSTATION, JOY_BUTTON_RIGHT_SHOULDER) == "R1",
			"бампер: RB на Xbox, R1 на PlayStation")
	_check(InputManager.family_button_label(F.XBOX, JOY_BUTTON_START) == "Menu"
			and InputManager.family_button_label(F.PLAYSTATION, JOY_BUTTON_START) == "Options"
			and InputManager.family_button_label(F.GENERIC, JOY_BUTTON_START) == "Start",
			"Start: Menu на Xbox, Options на PlayStation, Start на загальному")
	_check(InputManager.family_button_label(F.XBOX, JOY_BUTTON_BACK) == "View"
			and InputManager.family_button_label(F.PLAYSTATION, JOY_BUTTON_BACK) == "Share",
			"Back: View на Xbox, Share на PlayStation")
	_check(InputManager.family_button_label(F.XBOX, JOY_BUTTON_A) == "A"
			and InputManager.family_button_label(F.NINTENDO, JOY_BUTTON_A) == "B",
			"літери кнопок лишились за позицією")
	var complete := true
	for family: int in InputManager.BUTTON_LABELS:
		for button: JoyButton in InputManager.BUTTON_LABEL_INDEX:
			complete = complete and InputManager.family_button_label(family, button) != "?"
	_check(complete and InputManager.family_button_label(F.XBOX, JOY_BUTTON_PADDLE1) == "?",
			"кожна родина має напис для кожної відомої кнопки; невідома кнопка — «?»")
	_check(InputManager.key_label(KEY_W) == "W" and InputManager.key_label(KEY_SPACE) == "Space"
			and InputManager.key_label(KEY_ENTER) == "Enter" and InputManager.key_label(KEY_SLASH) == "/"
			and InputManager.key_label(KEY_SEMICOLON) == ";" and InputManager.key_label(KEY_PERIOD) == "."
			and InputManager.key_label(KEY_BACKSPACE) == "Backspace", "написи клавіш латиницею, як на клавішах")
	# Усі клавіші, які показує екран керування, мають напис
	var keys: Array = [InputManager.RESTART_KEY] + InputManager.PAUSE_KEYS + InputManager.MENU_KEYS.back
	for kb: String in InputManager.KEYBOARDS:
		var map: Dictionary = InputManager.KEYBOARDS[kb]
		for action: String in ["left", "right", "jump", "bump", "action", "ability", "dash"]:
			keys += map[action]
	var named := true
	for k: Key in keys:
		named = named and InputManager.key_label(k) != ""
	_check(named and keys.size() >= 17, "усі %d клавіш екрана керування мають напис" % keys.size())


func _test_glyphs() -> void:
	var rb := ButtonPrompt.family_glyph(F.XBOX, JOY_BUTTON_RIGHT_SHOULDER)
	var r1 := ButtonPrompt.family_glyph(F.PLAYSTATION, JOY_BUTTON_RIGHT_SHOULDER)
	_check(rb.glyph == G.BUMPER and rb.text == "RB" and r1.glyph == G.BUMPER and r1.text == "R1", "бампер — пластинка з назвою")
	var options := ButtonPrompt.family_glyph(F.PLAYSTATION, JOY_BUTTON_START)
	var view := ButtonPrompt.family_glyph(F.XBOX, JOY_BUTTON_BACK)
	_check(options.glyph == G.PILL and options.text == "Options" and view.glyph == G.PILL and view.text == "View",
			"Start і Back — капсула з назвою кнопки цієї родини")
	_check(ButtonPrompt.family_glyph(F.PLAYSTATION, JOY_BUTTON_A).glyph == G.CROSS
			and ButtonPrompt.family_glyph(F.XBOX, JOY_BUTTON_A).glyph == G.LETTER, "кнопки-літери й фігури — як раніше")
	_check(ButtonPrompt.stick_glyph().glyph == G.STICK and ButtonPrompt.stick_glyph().text == "L"
			and ButtonPrompt.dpad_glyph().glyph == G.DPAD, "лівий стік і хрестовина мають власні значки")
	var up := ButtonPrompt.key_code_glyph(KEY_UP)
	var left := ButtonPrompt.key_code_glyph(KEY_LEFT)
	var enter := ButtonPrompt.key_code_glyph(KEY_ENTER)
	_check(up.glyph == G.KEY_ARROW and up.text == "up" and left.glyph == G.KEY_ARROW and left.text == "left"
			and enter.glyph == G.KEY and enter.text == "Enter", "стрілки — клавіша з намальованою стрілкою, решта — з написом")
	_check(G.LETTER == 0 and G.KEY == 5, "старі значки не змінили номерів")


func _test_pad_model() -> void:
	for family: int in [F.XBOX, F.PLAYSTATION, F.NINTENDO, F.GENERIC]:
		var m := ControlsScreen.build(ControlsScreen.Layout.PAD, family)
		var ids: Array[String] = []
		for row: Dictionary in m.rows:
			ids.append(row.id)
		_check(ids == EXPECTED_IDS, "геймпад %d: усі дії гравця по порядку" % family)
		var bound := true
		for id: String in ["jump", "bump", "action", "ability", "dash"]:
			var cell: Array = _row(m, id).columns[0]
			bound = bound and cell.size() == 1 \
					and cell[0] == ButtonPrompt.family_glyph(family, InputManager.PAD_BUTTONS[id])
		_check(bound, "геймпад %d: кнопки дій — з InputManager.PAD_BUTTONS" % family)
		_check(_row(m, "move").columns[0] == [ButtonPrompt.stick_glyph(), ButtonPrompt.dpad_glyph()],
				"геймпад %d: рух — стік і хрестовина" % family)
		_check(_row(m, "restart").columns[0] == [ButtonPrompt.family_glyph(family, InputManager.PAD_BUTTONS.leave)]
				and _row(m, "pause").columns[0] == [ButtonPrompt.family_glyph(family, InputManager.PAD_MENU_BUTTONS.toggle)],
				"геймпад %d: перезапуск — Back, пауза — Start (з InputManager)" % family)
		_check(_row(m, "leave").columns[0] == [ButtonPrompt.family_glyph(family, InputManager.PAD_BUTTONS.leave)]
				and _row(m, "leave").key == "menu.controls.leave",
				"геймпад %d: звільнити героя — той самий Back, що й перезапуск, але коротко" % family)
		_check(m.headers == [InputManager.FAMILY_NAMES[family]] and m.back == ButtonPrompt.family_glyph(family,
				InputManager.PAD_MENU_BUTTONS.back), "геймпад %d: один стовпець із назвою геймпада, «Назад» — його кнопка" % family)
	var xbox := ControlsScreen.build(ControlsScreen.Layout.PAD, F.XBOX)
	var ps := ControlsScreen.build(ControlsScreen.Layout.PAD, F.PLAYSTATION)
	_check(_row(xbox, "jump").columns[0][0].text == "A" and _row(xbox, "dash").columns[0][0].text == "RB"
			and _row(xbox, "pause").columns[0][0].text == "Menu" and _row(xbox, "restart").columns[0][0].text == "View",
			"Xbox: A, RB, Menu, View")
	_check(_row(ps, "jump").columns[0][0].glyph == G.CROSS and _row(ps, "bump").columns[0][0].glyph == G.CIRCLE
			and _row(ps, "action").columns[0][0].glyph == G.SQUARE and _row(ps, "ability").columns[0][0].glyph == G.TRIANGLE
			and _row(ps, "dash").columns[0][0].text == "R1" and _row(ps, "pause").columns[0][0].text == "Options"
			and _row(ps, "restart").columns[0][0].text == "Share", "PlayStation: ✕ ○ □ △, R1, Options, Share")
	# Хто що вміє — як у Sim: удар пузом лише важкий, батіг і ривок лише легкий
	var heroes := {}
	for row: Dictionary in xbox.rows:
		heroes[row.id] = row.hero
	_check(heroes.bump == Sim.HEAVY and heroes.ability == Sim.LIGHT and heroes.dash == Sim.LIGHT,
			"удар пузом — важкий; батіг і ривок — легкий")
	_check(heroes.move == ControlsScreen.HERO_BOTH and heroes.jump == ControlsScreen.HERO_BOTH
			and heroes.action == ControlsScreen.HERO_BOTH and heroes.restart == ControlsScreen.HERO_BOTH
			and heroes.pause == ControlsScreen.HERO_BOTH, "решта дій — обох героїв")
	_check(_row(xbox, "bump").hero_key == "menu.controls.hero.heavy" and _row(xbox, "dash").hero_key == "menu.controls.hero.light"
			and _row(xbox, "jump").hero_key == "", "позначка героя — лише там, де дія одного героя")
	_check(_hero_rules_match_sim(), "позначки героїв збігаються з поведінкою Sim")


## Sim сам: важкий б'є пузом, легкий — ні; легкий робить ривок у повітрі, важкий — ні.
func _hero_rules_match_sim() -> bool:
	var sim := Sim.new(LevelData.parse([
		"..........",
		".1......2.",
		"##########",
	]))
	for i in 30: # обидва приземлились
		sim.step([Sim.EMPTY_INPUT, Sim.EMPTY_INPUT])
	var bump := Sim.EMPTY_INPUT.duplicate()
	bump.bump = true
	sim.step([bump, bump])
	var heavy_bumped := false
	var light_bumped := false
	for e: Dictionary in sim.events:
		if e.type == "bump":
			heavy_bumped = heavy_bumped or e.id == Sim.HEAVY
			light_bumped = light_bumped or e.id == Sim.LIGHT
	return heavy_bumped and not light_bumped and sim.players[Sim.HEAVY].body == Sim.HEAVY


func _test_keyboard_model() -> void:
	var m := ControlsScreen.build(ControlsScreen.Layout.KEYBOARD, F.GENERIC)
	var kbs: Array = InputManager.KEYBOARDS.keys()
	_check(m.headers == [InputManager.KEYBOARDS[kbs[0]].name, InputManager.KEYBOARDS[kbs[1]].name] and kbs.size() == 2,
			"клавіатура: два стовпці — обидві розкладки")
	var bound := true
	for id: String in ["jump", "bump", "action", "ability", "dash"]:
		var row := _row(m, id)
		bound = bound and row.columns.size() == 2 and not row.shared
		for c in 2:
			var expected: Array[Dictionary] = []
			for k: Key in InputManager.KEYBOARDS[kbs[c]][id]:
				expected.append(ButtonPrompt.key_code_glyph(k))
			bound = bound and row.columns[c] == expected
	_check(bound, "клавіатура: клавіші дій — з InputManager.KEYBOARDS, по стовпцю на розкладку")
	var move := _row(m, "move")
	_check(_texts(move.columns[0]) == ["A", "D"] and _texts(move.columns[1]) == ["left", "right"]
			and move.columns[1][0].glyph == G.KEY_ARROW, "клавіатура: рух — A D і стрілки ← →")
	_check(_texts(_row(m, "jump").columns[0]) == ["W", "Space"] and _texts(_row(m, "jump").columns[1]) == ["up", "Enter"],
			"клавіатура: стрибок — W / Space і ↑ / Enter")
	var restart := _row(m, "restart")
	var pause := _row(m, "pause")
	_check(restart.shared and restart.columns.size() == 1
			and restart.columns[0] == [ButtonPrompt.key_code_glyph(InputManager.RESTART_KEY)],
			"клавіатура: перезапуск (R) — спільна клавіша, одна комірка")
	_check(pause.shared and pause.columns.size() == 1 and _texts(pause.columns[0]) == ["Esc", "P"]
			and InputManager.PAUSE_KEYS == ([KEY_ESCAPE, KEY_P] as Array[Key]),
			"клавіатура: пауза — обидві клавіші, Esc і P, в одній спільній комірці")
	_check(_row(m, "leave").is_empty() and (m.rows as Array).size() == EXPECTED_IDS.size() - 1,
			"клавіатура: виходу зі слота немає (Esc тепер пауза) — рядка «Звільнити героя» теж немає")
	_check(InputManager.MENU_KEYS.toggle == [KEY_P],
			"Esc — не кнопка меню «toggle»: у головному меню він не вибирає пункт, а у відкритій паузі — «Назад»")
	_check(m.back == ButtonPrompt.key_code_glyph(InputManager.MENU_KEYS.back[0]) and m.back.text == "Backspace",
			"клавіатура: «Назад» — Backspace")


func _test_device_choice() -> void:
	var input := InputManager.new()
	# Підставний перелік геймпадів: результат не залежить від того, що підключено до ПК, де йде прогін
	for pads: Array in [[], [5]]:
		InputManager.pads_override = pads
		var with := "геймпад підключено" if not pads.is_empty() else "без геймпада"
		var kb := ControlsScreen.device_layout(input, InputManager.MENU_KEYBOARD)
		_check(kb.layout == ControlsScreen.Layout.KEYBOARD, "%s: відкрили з клавіатури — клавіші" % with)
		var default_layout := ControlsScreen.Layout.KEYBOARD if pads.is_empty() else ControlsScreen.Layout.PAD
		_check(ControlsScreen.device_layout(input, "").layout == default_layout
				and ControlsScreen.device_layout(input, MenuInput.MOUSE).layout == default_layout
				and ControlsScreen.device_layout(input, "pad63").layout == default_layout,
				"%s: миша, невідомий чи відключений пристрій — типовий вибір, як у підказок меню" % with)
		if not pads.is_empty():
			var pad := ControlsScreen.device_layout(input, "pad%d" % pads[0])
			_check(pad.layout == ControlsScreen.Layout.PAD and pad.family == input.pad_family(pads[0]),
					"відкрили з геймпада — значки його родини")
			_check(input.hint_pad() == 5 and InputManager.connected_pads() == ([5] as Array[int]),
					"підставний перелік геймпадів бачать і підказки меню")
	InputManager.pads_override = []
	var screen := ControlsScreen.new()
	screen.open(InputManager.MENU_KEYBOARD)
	_check(screen.model(input) == ControlsScreen.build(ControlsScreen.Layout.KEYBOARD, F.GENERIC),
			"model() — вміст для пристрою, з якого відкрили")
	input.free()


func _test_logic() -> void:
	var none := {"up": false, "down": false, "confirm": false, "back": false, "toggle": false}
	var back := none.merged({"back": true}, true)
	var screen := ControlsScreen.new()
	_check(not screen.is_open() and screen.update(back).type == "none", "закритий екран на кнопки не реагує")
	screen.open("pad0", back)
	_check(screen.is_open() and screen.device == "pad0", "open: екран відкрито, пристрій запам'ятано")
	_check(screen.update(back).type == "none" and screen.is_open(), "«Назад», яку тримали на відкритті, екран не закриває")
	_check(screen.update(none).type == "none", "кнопку відпустили — екран відкритий")
	_check(screen.update(none.merged({"confirm": true}, true)).type == "none" and screen.is_open(), "«Вибрати» тут нічого не робить")
	_check(screen.update(back).type == "close" and not screen.is_open(), "нове натискання «Назад» закриває")
	_check(screen.update(back).type == "none", "після закриття дій більше немає")
	screen.open(InputManager.MENU_KEYBOARD)
	screen.request_back()
	_check(screen.update(none).type == "close" and not screen.is_open(), "request_back (миша, Esc) закриває в наступному кадрі")
	screen.request_back()
	screen.open("")
	_check(screen.update(none).type == "none" and screen.is_open(), "запит «Назад» до відкриття новий екран не закриває")
	# По пристроях: «Назад» з іншого геймпада теж закриває
	var idle := {"pad0": none, "pad1": none}
	var devices := {"pad0": none, "pad1": back}
	screen.open("pad0", none, idle)
	screen.update(none, idle)
	_check(screen.update(InputManager.merge_menu_devices(devices), devices).type == "close", "закрити може будь-який пристрій")


## Нові значки на справжніх вузлах: мають розмір, широкі — завширшки з назву, без підпису — лише значок.
func _test_prompt_nodes() -> void:
	var glyphs: Array[Dictionary] = [
		ButtonPrompt.stick_glyph().merged({"label": ""}),
		ButtonPrompt.dpad_glyph().merged({"label": ""}),
		ButtonPrompt.family_glyph(F.XBOX, JOY_BUTTON_RIGHT_SHOULDER).merged({"label": ""}),
		ButtonPrompt.family_glyph(F.PLAYSTATION, JOY_BUTTON_START).merged({"label": ""}),
		ButtonPrompt.key_code_glyph(KEY_LEFT).merged({"label": ""}),
		ButtonPrompt.family_glyph(F.PLAYSTATION, JOY_BUTTON_START).merged({"label": "pause"})]
	var row := ButtonPrompt.row(glyphs)
	root.add_child(row)
	await _settle()
	var sizes: Array[Vector2] = []
	for c in row.get_children():
		sizes.append((c as Control).size)
	_check(sizes[0].x == UiTokens.PROMPT_BUTTON_SIZE and sizes[1].x == UiTokens.PROMPT_BUTTON_SIZE,
			"стік і хрестовина — завбільшки з кнопку")
	_check(sizes[3].x > sizes[2].x and sizes[2].x > UiTokens.PROMPT_BUTTON_SIZE,
			"бампер і капсула — завширшки з назву (Options ширша за RB)")
	_check(sizes[4].x == UiTokens.PROMPT_ARROW_KEY_WIDTH, "клавіша-стрілка має сталу ширину")
	_check(sizes[5].x > sizes[3].x, "підказка з підписом ширша за сам значок")
	var all_sized := true
	for s in sizes:
		all_sized = all_sized and s.x > 0.0 and s.y >= UiTokens.PROMPT_PILL_HEIGHT
	_check(all_sized, "усі нові значки мають розмір")
	row.free()


func _test_view() -> void:
	var locale := TranslationServer.get_locale()
	TranslationServer.set_locale("uk")
	var view := ControlsView.new()
	root.add_child(view)
	var screen := ControlsScreen.new()
	view.back_clicked.connect(screen.request_back)
	_check(not view.visible, "екран керування спершу схований")
	screen.open("pad0")
	view.show_controls(ControlsScreen.build(ControlsScreen.Layout.PAD, F.PLAYSTATION))
	await _settle()
	_check(view.visible and view.title_text() == "Керування" and view.row_count() == EXPECTED_IDS.size(),
			"показано: заголовок і %d рядків дій" % EXPECTED_IDS.size())
	_check(view.row_text(1) == "Стрибок" and view.row_hero_text(1) == "" and view.row_hero_text(2) == "лише важкий"
			and view.row_hero_text(5) == "лише легкий", "назви дій і позначки героїв перекладено")
	_check(view.header_texts() == ["Геймпад PlayStation"], "геймпад: стовпець із назвою геймпада")
	_check(view.row_glyphs(0).size() == 2 and view.row_glyphs(0)[0].glyph() == G.STICK
			and view.row_glyphs(1).size() == 1 and view.row_glyphs(1)[0].glyph() == G.CROSS
			and view.row_glyphs(5)[0].glyph_text() == "R1", "значки рядків — геймпада PlayStation")
	var screen_rect := Rect2(Vector2.ZERO, Vector2(root.get_visible_rect().size))
	var fits := true
	for i in view.row_count():
		for g in view.row_glyphs(i):
			fits = fits and screen_rect.encloses(g.get_global_rect())
	_check(fits and screen_rect.encloses(view.back_prompt_rect()) and view.back_prompt_rect().has_area(),
			"усе вміщається на екрані, підказка «Назад» є")

	# Клавіатура: два стовпці, англійською
	TranslationServer.set_locale("en")
	view.show_controls(ControlsScreen.build(ControlsScreen.Layout.KEYBOARD, F.GENERIC))
	await _settle()
	_check(view.title_text() == "Controls" and view.header_texts() == ["Keyboard (WASD)", "Keyboard (arrows)"],
			"клавіатура англійською: заголовок і дві розкладки (%s)" % str(view.header_texts()))
	_check(view.row_glyphs(1).size() == 4 and view.row_glyphs(6).size() == 1 and view.row_glyphs(6)[0].glyph_text() == "R",
			"клавіатура: стрибок — чотири клавіші, перезапуск — одна спільна")
	var a := view.row_glyphs(0)[0].get_global_rect().get_center().x
	var arrows := view.row_glyphs(0)[2].get_global_rect().get_center().x
	var shared := view.row_glyphs(6)[0].get_global_rect().get_center().x
	_check(a < shared and shared < arrows, "спільна клавіша стоїть між стовпцями розкладок")
	var keys_fit := true
	for i in view.row_count():
		for g in view.row_glyphs(i):
			keys_fit = keys_fit and screen_rect.encloses(g.get_global_rect())
	_check(keys_fit, "клавіатура: усе вміщається на екрані")

	# Мову змінили, поки екран відкритий: рядки перекладаються самі
	TranslationServer.set_locale("uk")
	await _settle()
	_check(view.title_text() == "Керування" and view.row_text(view.row_count() - 1) == "Пауза", "зміна мови перекладає відкритий екран")

	# Клік по підказці «Назад» закриває; повз неї — ні
	var none := {"up": false, "down": false, "confirm": false, "back": false, "toggle": false}
	view._input(_click(view.back_prompt_rect().get_center() + Vector2(0, -300)))
	_check(screen.update(none).type == "none", "клік повз підказку екран не закриває")
	view._input(_click(view.back_prompt_rect().get_center()))
	_check(screen.update(none).type == "close", "клік по підказці «Назад» закриває екран")
	view.hide()
	view._input(_click(view.back_prompt_rect().get_center()))
	screen.open("")
	_check(screen.update(none).type == "none", "схований екран кліків не слухає")
	view.free()
	TranslationServer.set_locale(locale)


func _row(model: Dictionary, id: String) -> Dictionary:
	for row: Dictionary in model.rows:
		if row.id == id:
			return row
	return {}


func _texts(glyphs: Array) -> Array:
	var out := []
	for g: Dictionary in glyphs:
		out.append(g.text)
	return out


func _click(at: Vector2) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = at
	e.global_position = at
	return e


func _settle() -> void:
	for i in 3:
		await process_frame


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
