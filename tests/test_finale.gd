extends SceneTree
## Фінал гри, чиста логіка (без застосунку й мережі): GameFlow позначає кадр «гру пройдено» лише після справжнього
## проходження останньої кімнати (не після інших кімнат, пісочниці, вибору кімнати чи перезапуску) і не міняє цим ні
## стан, ні хеш; FramePresenter дає plan.finished лише після підтвердженого «номер виконано» (передбачений і
## відкочений room_complete фіналу не дає); FinaleMenu — захист від випадкового натискання, утримані кнопки, клік,
## відрив корінця; правило видимості HUD під фіналом; FinaleView — тексти обома мовами й стан квитка.
## Наскрізно — tests/test_app_finale.gd (локальна гра) і tests/test_net_finale.gd (два ПК).
## Запуск: tools/test.sh

const FinaleRooms := preload("res://tests/finale_rooms.gd")

const NONE := {"up": false, "down": false, "confirm": false, "back": false, "toggle": false}

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_flow()
	_test_presenter()
	_test_menu()
	_test_hud_rule()
	await _test_view()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		print("  ✗ ", msg)


func _frame(commands: Array = []) -> Dictionary:
	return {"inputs": [Sim.EMPTY_INPUT.duplicate(), Sim.EMPTY_INPUT.duplicate()], "commands": commands}


## Крокує flow, доки кімната не зміниться (не довше limit кадрів); повертає результат кадру зміни ({} — не змінилась).
func _run_to_room_change(flow: GameFlow, limit: int = GameFlow.NEXT_ROOM_FRAMES + 60) -> Dictionary:
	for i in limit:
		var result := flow.step_frame(_frame())
		if result.room_started:
			return result
	return {}


func _test_flow() -> void:
	var seq := FinaleRooms.make([true, true] as Array[bool])
	var flow := GameFlow.from_sequence(seq, 0)
	var first := _run_to_room_change(flow)
	_check(not first.is_empty() and flow.room_index == 1 and not first.finished,
			"пройдено не останню кімнату: наступна кімната, кадр без позначки фіналу")
	var last := _run_to_room_change(flow)
	_check(not last.is_empty() and last.finished and flow.room_index == 0 and not last.restarted,
			"пройдено останню кімнату: кадр позначено «гру пройдено», GameFlow, як і раніше, у першій кімнаті")
	# Позначка — лише опис кадру: стан і хеш ті самі, що у flow, який просто перейшов у першу кімнату
	var twin := GameFlow.from_sequence(seq, 0)
	twin.step_frame(_frame())
	var again := GameFlow.from_sequence(seq, 1)
	_run_to_room_change(again)
	again.step_frame(_frame())
	flow.step_frame(_frame())
	_check(flow.state_hash() == again.state_hash() and flow.save_state().size() == 5,
			"хеш і знімок стану позначки не містять (формат save_state той самий)")
	# Пісочниця — не кінець гри
	var sandbox := GameFlow.new(func(_i: int) -> LevelData: return LevelData.parse(FinaleRooms.AUTO_ROOM), 2, 2)
	var from_sandbox := _run_to_room_change(sandbox)
	_check(not from_sandbox.is_empty() and not from_sandbox.finished and sandbox.room_index == 0,
			"номер виконано в пісочниці: перша кімната, без фіналу")
	# F3 / вибір кімнати з останньої кімнати й перезапуск — не фінал
	var picked := GameFlow.from_sequence(seq, 1)
	var select := picked.step_frame(_frame([{"cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": picked.sandbox_index(), "slot": 0}]))
	_check(select.room_started and not select.finished and picked.room_index == 2,
			"вибір кімнати (F3) на останній кімнаті: пісочниця, без фіналу")
	var to_first := picked.step_frame(_frame([{"cmd": NetProtocol.Cmd.SELECT_ROOM, "arg": 0, "slot": 0}]))
	var restart := GameFlow.from_sequence(seq, 1)
	var restarted := restart.step_frame(_frame([{"cmd": NetProtocol.Cmd.RESTART, "arg": 0, "slot": 1}]))
	_check(not to_first.finished and not restarted.finished and restart.room_index == 1,
			"вибір першої кімнати й перезапуск останньої — без фіналу")
	# На паузі відлік стоїть: фіналу немає, доки гру не продовжать
	var paused := GameFlow.from_sequence(seq, 1)
	for i in 20:
		paused.step_frame(_frame())
	paused.step_frame(_frame([{"cmd": NetProtocol.Cmd.PAUSE, "arg": 0, "slot": 0}]))
	var stalled := _run_to_room_change(paused)
	paused.step_frame(_frame([{"cmd": NetProtocol.Cmd.RESUME, "arg": 0, "slot": 0}]))
	var resumed := _run_to_room_change(paused)
	_check(stalled.is_empty() and not resumed.is_empty() and resumed.finished, "на паузі фінал не настає, після продовження — настає")


## Синтетичний запис кадру (формат RollbackSession.effects).
func _rec(frame: int, replay: bool, confirmed: bool, events: Array, room_started: bool = false,
		finished: bool = false) -> Dictionary:
	var ev: Array[Dictionary] = []
	ev.assign(events)
	return {"frame": frame, "replay": replay, "confirmed": confirmed, "events": ev,
			"result": {"stepped": true, "room_started": room_started, "restarted": false, "pause_changed": false,
			"applied": [], "finished": finished}}


func _present(pr: FramePresenter, flow: GameFlow, records: Array, confirmed: int) -> Dictionary:
	var recs: Array[Dictionary] = []
	recs.assign(records)
	return pr.present(flow, recs, confirmed)


func _test_presenter() -> void:
	var flow := GameFlow.new(func(_i: int) -> LevelData: return LevelData.test_level(), 1, 0)
	var done := {"type": "room_complete", "id": 0}
	# Підтверджений «номер виконано», потім кадр переходу: фінал у тому ж тіку, що й зміна кімнати
	var pr := FramePresenter.new()
	pr.show_room(flow)
	var plan := _present(pr, flow, [_rec(10, false, false, [done])], 8)
	_check(not plan.finished and (plan.frames as Array).all(func(f: Dictionary) -> bool: return (f.events as Array).is_empty()),
			"передбачений room_complete: ще не показано, фіналу немає")
	plan = _present(pr, flow, [_rec(11, false, false, [])], 10)
	_check(not plan.finished, "room_complete підтверджено й показано: сам він фіналу ще не дає")
	plan = _present(pr, flow, [_rec(131, false, false, [], true, true)], 125)
	_check(plan.finished and plan.room == FramePresenter.Room.ROOM,
			"кадр переходу після підтвердженого room_complete (сам ще не підтверджений): фінал одразу, разом зі зміною кімнати")
	plan = _present(pr, flow, [_rec(131, true, true, [], true, true), _rec(132, false, false, [])], 131)
	_check(not plan.finished, "повтор кадру переходу фінал удруге не дає")
	# Передбачений і відкочений room_complete: до показу не дійшов — фіналу немає, навіть якби кадр переходу з'явився
	pr = FramePresenter.new()
	pr.show_room(flow)
	_present(pr, flow, [_rec(10, false, false, [done])], 8)
	_present(pr, flow, [_rec(10, true, true, []), _rec(11, false, false, [])], 10)
	plan = _present(pr, flow, [_rec(131, false, false, [], true, true)], 125)
	_check(not plan.finished, "відкочений передбачений room_complete фіналу не дає")
	# Нова кімната скидає «номер виконано»: чужий кадр переходу без свого room_complete — не фінал
	pr = FramePresenter.new()
	pr.show_room(flow)
	_present(pr, flow, [_rec(10, false, true, [done])], 10)
	_present(pr, flow, [_rec(20, false, true, [], true, false)], 20)
	plan = _present(pr, flow, [_rec(30, false, true, [], true, true)], 30)
	_check(not plan.finished, "після зміни кімнати (перезапуск, вибір) старий «номер виконано» не рахується")
	# Локальна гра й lockstep: записи без номера кадру, завжди остаточні
	pr = FramePresenter.new()
	pr.show_room(flow)
	_present(pr, flow, [_rec(-1, false, true, [done])], -1)
	plan = _present(pr, flow, [_rec(-1, false, true, [], true, true)], -1)
	_check(plan.finished, "локальна гра: номер виконано → кадр переходу → фінал")
	plan = _present(pr, flow, [_rec(-1, false, true, [], true, false)], -1)
	_check(not plan.finished, "звичайна зміна кімнати — без фіналу")


func _test_menu() -> void:
	var confirm := NONE.merged({"confirm": true}, true)
	var toggle := NONE.merged({"toggle": true}, true)
	var menu := FinaleMenu.new()
	_check(not menu.is_open() and menu.update(confirm).type == "none", "закритий фінал на кнопки не реагує")
	_check(FinaleMenu.INPUT_GUARD == 30 and menu.press_frames == MenuInput.PRESS_FRAMES, "захист 0,5 с, відрив корінця — як у меню")
	# Гравець тримає стрибок (A) у мить появи фіналу й тисне далі: перші 0,5 с нічого не діє
	menu.open(confirm)
	var early := false
	for i in FinaleMenu.INPUT_GUARD:
		var held := confirm if i % 4 < 2 else NONE
		menu.pointer_click()
		early = early or menu.update(held).type != "none" or menu.pressed
	_check(not early, "перші 30 кадрів: ні кнопки, ні кліки не діють")
	_check(not menu.pressed and menu.accepts_input(), "захист минув: екран приймає натискання")
	menu.update(NONE)
	menu.update(confirm)
	_check(menu.pressed and menu.pressed_by == ([MenuInput.MERGED] as Array[String]), "A після захисту: квиток натиснуто")
	var fired := 0
	var frames := 0
	for i in MenuInput.PRESS_FRAMES + 5:
		if menu.update(NONE).type == "main_menu":
			fired += 1
			frames = i + 1
	_check(fired == 1 and frames == MenuInput.PRESS_FRAMES, "дія «У головне меню» — рівно раз, після відриву корінця")
	# Кнопку тримали від відкриття й крізь увесь захист: не діє, доки не відпустять
	menu = FinaleMenu.new()
	menu.press_frames = 0
	menu.open(confirm)
	var stuck := false
	for i in FinaleMenu.INPUT_GUARD + 10:
		stuck = stuck or menu.update(confirm).type != "none"
	_check(not stuck, "утримана від початку кнопка фінал не закриває")
	menu.update(NONE)
	_check(menu.update(confirm).type == "main_menu", "відпустили й натиснули знову — діє")
	# Start — теж вибрати; клік мишею — теж; «Назад» і навігація нічого не роблять
	menu = FinaleMenu.new()
	menu.press_frames = 0
	menu.input_guard = 0
	menu.open()
	var idle := true
	for b: String in ["back", "up", "down"]:
		idle = idle and menu.update(NONE.merged({b: true}, true)).type == "none"
		menu.update(NONE)
	_check(idle and menu.is_open(), "«Назад» і стрілки фінал не закривають")
	_check(menu.update(toggle).type == "main_menu", "Start вибирає пункт, як A")
	menu.open()
	menu.pointer_click()
	_check(menu.update(NONE).type == "main_menu" and menu.pressed_by == ([MenuInput.MOUSE] as Array[String]),
			"клік по квитку — те саме, що A")
	# По пристроях: натискає той, хто натиснув
	menu.open()
	var devices := {"kb": NONE.duplicate(), "pad0": NONE.duplicate()}
	menu.update(InputManager.merge_menu_devices(devices), devices)
	devices.pad0 = confirm.duplicate()
	_check(menu.update(InputManager.merge_menu_devices(devices), devices).type == "main_menu"
			and menu.pressed_by == (["pad0"] as Array[String]), "вибрав геймпад — вібрація йому (pressed_by)")


func _test_hud_rule() -> void:
	var game_script: GDScript = load("res://scripts/main.gd")
	for dev: bool in [true, false]:
		var vis: Dictionary = game_script.hud_visibility(dev, false, false, true, true)
		var hidden := true
		for k: String in vis:
			hidden = hidden and not vis[k]
		_check(hidden, "під фіналом нічого з HUD не видно, і тостів про напарника теж (розробник: %s)" % dev)
	_check(game_script.hud_visibility(false, false, false, false).slots, "без фіналу правило те саме, що було")


func _test_view() -> void:
	var locale := TranslationServer.get_locale()
	var view := FinaleView.new()
	root.add_child(view)
	var menu := FinaleMenu.new()
	menu.press_frames = 0
	menu.input_guard = 0
	view.clicked.connect(menu.pointer_click)
	view.show_menu(menu)
	_check(not view.visible, "фінал спершу схований")
	menu.open()
	var screen := Rect2(Vector2.ZERO, Vector2(root.get_visible_rect().size))
	for lang: String in ["uk", "en"]:
		TranslationServer.set_locale(lang)
		var prompts: Array[Dictionary] = [ButtonPrompt.key_glyph("Enter").merged({"label": tr("ui.prompt.select")})]
		view.set_texts(tr(FinaleMenu.TITLE_KEY), tr(FinaleMenu.TEXT_KEY), tr(FinaleMenu.ITEM_KEY), prompts)
		view.show_menu(menu)
		await process_frame
		await process_frame
		_check(view.visible and view.title_text() != FinaleMenu.TITLE_KEY and view.body_text() != FinaleMenu.TEXT_KEY
				and view.title_text() != "" and view.body_text() != "", "%s: заголовок і текст перекладено" % lang)
		_check(view.ticket().is_focused() and not view.ticket().is_torn() and screen.encloses(view.ticket().get_global_rect())
				and screen.encloses(view.prompt_row().get_global_rect()) and view.prompt_row().get_child_count() == 1,
				"%s: один квиток у фокусі й підказка, усе в межах екрана" % lang)
	TranslationServer.set_locale(locale)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = view.ticket().get_global_rect().get_center()
	view._input(click)
	_check(menu.update(NONE).type == "main_menu", "клік мишею по квитку — «У головне меню»")
	click.position = Vector2(5, 5)
	menu.open()
	view._input(click)
	_check(menu.update(NONE).type == "none", "клік повз квиток нічого не робить")
	menu.close()
	view.show_menu(menu)
	_check(not view.visible, "фінал закрито — екран сховано")
	view.free()
