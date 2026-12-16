extends SceneTree
## Головне меню (MainMenu) і стани застосунку (AppFlow) на рівні логіки: навігація з переходом через край і
## автоповтором, вибір A / Start, спрацювання після відпускання кнопок пристроєм, який вибрав (або за тайм-аутом),
## B нічого не робить, утримана на вході кнопка не натискає й не веде курсор, «залипла» вісь чужого пристрою не
## заважає; старт із прапорцями CLI й без них; повний цикл меню → гра → меню → гра.
## Запуск: tools/test.sh

## Меню без «Грати онлайн»: перевірки навігації й вибору писались для двох пунктів і від складу меню не залежать.
const LOCAL_ITEMS: Array[int] = [MainMenu.Item.PLAY_LOCAL, MainMenu.Item.QUIT]

var failures := 0


func _init() -> void:
	_test_navigation()
	_test_confirm_waits_release()
	_test_open_with_held_button()
	_test_stuck_device()
	_test_release_timeout()
	_test_pointer()
	_test_items()
	_test_numbers_and_disabled()
	_test_press_delay()
	_test_new_device()
	_test_online_item()
	_test_settings_item()
	_test_controls_item()
	_test_flow_start()
	_test_flow_cycle()
	_test_flow_online()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Натискання кнопки: кадр утримання, кадр відпускання. Повертає дію з кадру відпускання (пункт спрацьовує там).
func _tap(m: MainMenu, button: String) -> Dictionary:
	m.update({button: true})
	return m.update({})


func _test_navigation() -> void:
	var m := _main()
	m.open()
	_check(m.items == LOCAL_ITEMS and m.cursor == 0, "меню з двох пунктів — «Грати разом» і «Вийти», курсор на першому")
	_check(_tap(m, "down").type == "none" and m.items[m.cursor] == MainMenu.Item.QUIT, "вниз — на «Вийти»")
	_tap(m, "down")
	_check(m.cursor == 0, "вниз з останнього пункту — на перший")
	_tap(m, "up")
	_check(m.cursor == m.items.size() - 1, "вгору з першого — на останній")
	_check(_tap(m, "back").type == "none" and m.chosen == -1, "B на головній сторінці нічого не робить")
	# Автоповтор: крок одразу, пауза REPEAT_DELAY, далі крок кожні REPEAT_EVERY кадрів (три пункти — видно крок)
	var three := _main([MainMenu.Item.PLAY_LOCAL, MainMenu.Item.QUIT, MainMenu.Item.PLAY_LOCAL] as Array[int])
	three.open()
	for f in MenuInput.REPEAT_DELAY + 1:
		three.update({"down": true})
	_check(three.cursor == 2, "утримання вниз: крок одразу й один крок автоповтору (%d)" % three.cursor)
	three.update({"down": true, "up": true})
	_check(three.cursor == 2, "вгору й вниз разом — курсор стоїть")


func _test_confirm_waits_release() -> void:
	var m := _main()
	m.open()
	var a := m.update({"confirm": true})
	_check(a.type == "none" and m.chosen == 0, "A натиснуто: пункт вибрано, але дія чекає відпускання")
	_check(m.update({"confirm": true}).type == "none", "A утримується — дії ще немає (у грі A — стрибок і приєднання)")
	_check(m.update({"confirm": true, "down": true}).type == "none" and m.cursor == 0,
			"після вибору курсор не рухається")
	_check(m.update({"confirm": true, "up": true}).type == "none", "A і «вгору» тримають — чекаємо")
	_check(m.update({"up": true}).type == "none", "A відпущено, «вгору» ще тримають (на клавіатурі це стрибок) — чекаємо")
	a = m.update({"down": true, "back": true})
	_check(a.type == "play_local" and m.chosen == -1,
			"A й «вгору» відпущено — «Грати разом» спрацьовує рівно раз; «вниз» і B не затримують")
	_check(m.update({}).type == "none", "наступного кадру дії вже немає")
	m.open()
	m.update({"toggle": true})
	_check(m.update({}).type == "play_local", "Start вибирає так само, як A")
	m.open()
	_tap(m, "down")
	_check(_tap(m, "confirm").type == "quit", "A на «Вийти» — вихід без підтвердження")


## Повернення з гри: кнопку, якою вибрали «У головне меню», ще тримають — у меню вона нічого не натискає.
func _test_open_with_held_button() -> void:
	var m := _main()
	m.open({"confirm": true})
	_check(m.update({"confirm": true}).type == "none" and m.chosen == -1, "утримана на вході A нічого не вибирає")
	_check(m.update({}).type == "none" and m.chosen == -1, "відпустили — досі нічого")
	_check(_tap(m, "confirm").type == "play_local", "нове натискання A — вибір")
	m.open({"down": true})
	for f in MenuInput.REPEAT_DELAY + 4 * MenuInput.REPEAT_EVERY:
		m.update({"down": true})
	_check(m.cursor == 0, "утримане від самого відкриття «вниз» курсор не рухає — ні одразу, ні автоповтором")
	m.update({})
	m.update({"down": true})
	_check(m.cursor == 1, "відпустили й натиснули «вниз» знову — курсор іде")


## Чужий пристрій із «залиплою» віссю чи кнопкою (кермо, джойстик-важіль, віртуальний геймпад, стік другого гравця):
## курсор сам не біжить, вибір з іншого пристрою працює й гра стартує.
func _test_stuck_device() -> void:
	var stuck := {"down": true, "confirm": true}
	var m := _main()
	# Обидва геймпади підключені від початку (InputManager.menu_devices перелічує всі пристрої щокадру)
	m.open(InputManager.merge_menu_devices({"pad1": stuck}), {"pad1": stuck, "pad0": {}})
	for f in MenuInput.REPEAT_DELAY + 4 * MenuInput.REPEAT_EVERY:
		_update(m, {"pad1": stuck, "pad0": {}})
	_check(m.cursor == 0 and m.chosen == -1, "вісь і кнопка, що «залипли» ще до меню, нічого не роблять і за секунду")
	_update(m, {"pad1": stuck, "pad0": {"down": true}})
	_check(m.cursor == 1, "«вниз» з іншого пристрою рухає курсор, хоч у чужого «вниз» утримується")
	_update(m, {"pad1": stuck, "pad0": {}})
	_update(m, {"pad1": stuck, "pad0": {"up": true}})
	_update(m, {"pad1": stuck, "pad0": {}})
	_check(m.cursor == 0, "і «вгору» теж")
	var a := _update(m, {"pad1": stuck, "pad0": {"confirm": true}})
	_check(a.type == "none" and m.chosen == 0, "A з іншого пристрою вибирає пункт, хоч у чужого A утримується")
	a = _update(m, {"pad1": stuck, "pad0": {}})
	_check(a.type == "play_local", "свій пристрій відпустив A — гра стартує, чужі «залиплі» кнопки не затримують")
	# Вісь «залипла» вже після відкриття меню (не заглушена): вибір однаково чекає лише свого пристрою
	m.open()
	_update(m, {"pad0": {}, "pad1": {}})
	_update(m, {"pad0": {}, "pad1": {"toggle": true}})
	_check(m.chosen == 0, "Start чужого пристрою — теж вибір (меню керує будь-хто)")
	m.open()
	_update(m, {"pad0": {}, "kb": {}})
	_update(m, {"pad0": {}, "kb": {"confirm": true}})
	a = _update(m, {"pad0": {"up": true, "confirm": true}, "kb": {}})
	_check(a.type == "play_local", "вибрали з клавіатури — «вгору» й A на геймпаді (чужий пристрій) не затримують")


## Кнопку вибору так і не відпустили (залипла, тримають): пункт спрацьовує за тайм-аутом, а не ніколи.
func _test_release_timeout() -> void:
	var m := _main()
	m.open()
	var fired_at := -1
	for f in MainMenu.RELEASE_TIMEOUT * 2:
		if m.update({"confirm": true}).type == "play_local":
			fired_at = f
			break
	_check(fired_at == MainMenu.RELEASE_TIMEOUT, "A тримають без кінця — «Грати разом» спрацьовує через %d кадрів (%d)"
			% [MainMenu.RELEASE_TIMEOUT, fired_at])
	_check(m.update({"confirm": true}).type == "none" and m.chosen == -1,
			"після тайм-ауту утримана A не вибирає пункт удруге")
	# Гра після тайм-ауту: меню паузи заглушує утриману Start, доки її не відпустять (RoomMenu.prime)
	var pause := _pause()
	pause.prime({"toggle": true, "confirm": true})
	for f in 10:
		pause.update({"toggle": true, "confirm": true}, 0, 16)
	_check(not pause.is_open() and not pause.blocks_game(), "утримана від входу в гру Start паузу не відкриває й гру не тримає")
	pause.update({}, 0, 16)
	_check(pause.update({"toggle": true}, 0, 16).type == "opened", "відпустили й натиснули Start — пауза")


## Кадр меню з кнопками по пристроях (як app.gd: зведені + окремі).
func _update(m: MainMenu, devices: Dictionary) -> Dictionary:
	return m.update(InputManager.merge_menu_devices(devices), devices)


## Миша: наведення переносить курсор, клік вибирає пункт (спрацьовує наступними кадрами, кнопок чекати не треба).
func _test_pointer() -> void:
	var m := _main()
	m.open()
	m.pointer_hover(1)
	_check(m.cursor == 1 and m.chosen == -1, "наведення на «Вийти» переносить курсор, але не вибирає")
	m.pointer_hover(5)
	m.pointer_hover(-1)
	_check(m.cursor == 1, "наведення повз пункти курсор не чіпає")
	_tap(m, "up")
	_check(m.cursor == 0, "після миші курсор далі ходить кнопками")
	m.pointer_click(0)
	_check(m.update({}).type == "none" and m.chosen == 0, "клік по «Грати разом» — пункт вибрано")
	m.pointer_hover(1)
	m.pointer_click(1)
	_check(m.cursor == 0, "після вибору миша вже нічого не міняє")
	_check(m.update({}).type == "play_local", "наступного кадру — у гру")
	_check(m.update({}).type == "none", "клік спрацьовує рівно раз")
	m.open()
	m.pointer_click(1)
	m.update({"down": true}) # чужий стік утримують: клік мишею однаково спрацьовує
	_check(m.update({"down": true}).type == "quit", "клік по «Вийти» — вихід, утримані кимось кнопки не затримують")
	m.pointer_click(0)
	m.open()
	_check(m.update({}).type == "none" and m.chosen == -1, "клік перед відкриттям меню заново не переноситься")
	m.pointer_click(7)
	_check(m.update({}).type == "none" and m.chosen == -1, "клік повз пункти нічого не вибирає")


func _test_items() -> void:
	_check(MainMenu.ITEM_KEYS.size() == MainMenu.Item.size() and MainMenu.ACTIONS.size() == MainMenu.Item.size(),
			"кожен пункт має ключ перекладу й дію")
	var only_quit := _main([MainMenu.Item.QUIT] as Array[int])
	only_quit.open()
	_check(only_quit.item_key(0) == "menu.main.quit" and _tap(only_quit, "confirm").type == "quit",
			"список пунктів задається ззовні (місце для «Грати онлайн» і «Налаштувань»)")
	var empty := _main([] as Array[int])
	empty.open()
	_check(_tap(empty, "confirm").type == "none", "порожнє меню не падає")


func _test_flow_start() -> void:
	var plain := AppFlow.new(NetCli.parse(PackedStringArray()))
	_check(plain.screen == AppFlow.Screen.MENU and plain.games_started == 0, "запуск без аргументів — головне меню")
	var shot := AppFlow.new(NetCli.parse(PackedStringArray(["90", "build/screenshot.png"])))
	_check(shot.screen == AppFlow.Screen.MENU, "невідомі аргументи (screenshot.gd) — теж меню")
	for args: Array in [["--host"], ["--join", "127.0.0.1"], ["--room", "3"], ["--game"], ["--device", "kb1"]]:
		var f := AppFlow.new(NetCli.parse(PackedStringArray(args)))
		_check(f.screen == AppFlow.Screen.GAME and f.games_started == 1, "%s — одразу в гру" % str(args))
	var host := AppFlow.new(NetCli.parse(PackedStringArray(["--host", "7778", "--device", "kb2", "--room", "4"])))
	var first := host.game_cli()
	_check(first.mode == "host" and first.port == 7778 and first.room == 4, "перша гра зі старту з CLI — з її прапорцями")
	_check(host.on_game_action("main_menu") == AppFlow.Change.SCREEN and host.screen == AppFlow.Screen.MENU,
			"з гри, запущеної з CLI, теж можна вийти в меню")
	_check(host.on_menu_action("play_local") == AppFlow.Change.SCREEN, "і зайти з меню знову")
	var second := host.game_cli()
	_check(second.mode == "" and second.room == 0 and second.device == "kb2" and not second.direct,
			"гра з меню — локальна з першої кімнати; від CLI лишається тільки фільтр пристрою")


## Меню → гра → пауза → меню → гра → вихід: дії MainMenu й RoomMenu ведуть AppFlow, як у app.gd і main.gd.
func _test_flow_cycle() -> void:
	var flow := AppFlow.new(NetCli.parse(PackedStringArray()))
	var menu := _main()
	menu.open()
	_check(flow.on_game_action("main_menu") == AppFlow.Change.NONE, "у меню дії гри нічого не міняють")
	_check(flow.on_menu_action("none") == AppFlow.Change.NONE and flow.screen == AppFlow.Screen.MENU, "без дії — меню")
	for round_number in 2:
		_check(flow.on_menu_action(_tap(menu, "confirm").type) == AppFlow.Change.SCREEN
				and flow.screen == AppFlow.Screen.GAME and flow.games_started == round_number + 1,
				"коло %d: «Грати разом» — у гру" % (round_number + 1))
		_check(flow.game_cli().mode == "" and flow.on_menu_action("play_local") == AppFlow.Change.NONE,
				"коло %d: гра локальна; дії меню в грі нічого не міняють" % (round_number + 1))
		# Нова гра — нове меню паузи (вузол гри створюється з нуля)
		var pause := _pause()
		pause.update({"toggle": true}, 0, 16)
		pause.update({}, 0, 16)
		for i in RoomMenu.PauseItem.MAIN_MENU:
			pause.update({"down": true}, 0, 16)
			pause.update({}, 0, 16)
		pause.update({"confirm": true}, 0, 16)
		pause.update({}, 0, 16)
		var action := pause.update({"confirm": true}, 0, 16) # друге натискання — підтвердження
		_check(flow.on_game_action(action.type) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.MENU,
				"коло %d: пауза → «У головне меню» — меню" % (round_number + 1))
		# A ще тримають: головне меню відкривається з утриманою кнопкою й не стартує гру знову
		menu.open({"confirm": true})
		_check(menu.update({"confirm": true}).type == "none" and menu.update({}).type == "none" and menu.cursor == 0,
				"коло %d: утримана A не запускає гру вдруге, курсор на першому пункті" % (round_number + 1))
	_tap(menu, "down")
	_check(flow.on_menu_action(_tap(menu, "confirm").type) == AppFlow.Change.QUIT, "«Вийти» в меню — вихід із застосунку")
	flow.on_menu_action("play_local")
	_check(flow.on_game_action("quit") == AppFlow.Change.QUIT, "«Вийти з гри» на паузі — вихід із застосунку")
	_check(flow.on_game_action("resume") == AppFlow.Change.NONE and flow.on_game_action("select") == AppFlow.Change.NONE
			and flow.screen == AppFlow.Screen.GAME, "решта дій паузи екран не міняє")


## «Грати онлайн» — між «Грати разом» і «Вийти»; без Steam пункт вимкнено з поясненням, курсор його перескакує.
func _test_online_item() -> void:
	var m := MainMenu.new()
	m.press_frames = 0
	m.open()
	var expected: Array[int] = [MainMenu.Item.PLAY_LOCAL, MainMenu.Item.PLAY_ONLINE, MainMenu.Item.CONTROLS,
			MainMenu.Item.SETTINGS, MainMenu.Item.QUIT]
	_check(m.items == expected and m.items == MainMenu.DEFAULT_ITEMS,
			"головне меню: «Грати разом», «Грати онлайн», «Керування», «Налаштування», «Вийти»")
	_check(m.item_key(1) == "menu.main.play_online" and m.number(1) == 2, "другий квиток — «Грати онлайн»")
	_tap(m, "down")
	_check(_tap(m, "confirm").type == "play_online", "A на «Грати онлайн» — на екран онлайну")
	for key: String in [SteamHub.NO_CLIENT_KEY, SteamHub.NO_PLUGIN_KEY]:
		m.set_disabled(MainMenu.Item.PLAY_ONLINE, key)
		m.open()
		_check(not m.is_enabled(1) and m.reason_key(1) == key, "без Steam пункт вимкнено з поясненням (%s)" % key)
		_tap(m, "down")
		_check(m.items[m.cursor] == MainMenu.Item.CONTROLS, "курсор перескакує вимкнений «Грати онлайн»")
		m.pointer_hover(1)
		m.pointer_click(1)
		_check(m.update({}).type == "none" and m.chosen == -1 and m.cursor == 2, "мишею його теж не вибрати")
	m.set_disabled(MainMenu.Item.PLAY_ONLINE, "")
	m.open()
	_tap(m, "down")
	_check(m.cursor == 1 and m.reason_key(1) == "", "Steam з'явився — пункт знову доступний")


## «Налаштування» — між «Грати онлайн» і «Вийти»; веде на екран налаштувань і назад у меню з курсором на цьому пункті.
func _test_settings_item() -> void:
	var m := MainMenu.new()
	m.press_frames = 0
	m.open()
	var index := m.items.find(MainMenu.Item.SETTINGS)
	_check(index == 3 and m.item_key(index) == "menu.main.settings" and m.number(index) == 4, "четвертий квиток — «Налаштування»")
	_tap(m, "down")
	_tap(m, "down")
	_tap(m, "down")
	var action := _tap(m, "confirm")
	_check(action.type == "settings", "A на «Налаштування» — дія settings")
	var flow := AppFlow.new(NetCli.parse(PackedStringArray()))
	_check(flow.on_settings_action("back") == AppFlow.Change.NONE, "у головному меню дії екрана налаштувань нічого не міняють")
	_check(flow.on_menu_action(action.type) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.SETTINGS
			and flow.games_started == 0, "«Налаштування» — на екран налаштувань, гра не почалась")
	_check(flow.on_menu_action("play_local") == AppFlow.Change.NONE and flow.on_game_action("main_menu") == AppFlow.Change.NONE
			and flow.on_online_action("back") == AppFlow.Change.NONE and flow.screen == AppFlow.Screen.SETTINGS,
			"на екрані налаштувань дії меню, гри й екрана онлайну нічого не міняють")
	_check(flow.on_settings_action("language") == AppFlow.Change.NONE and flow.on_settings_action("none") == AppFlow.Change.NONE
			and flow.screen == AppFlow.Screen.SETTINGS, "зміна налаштування екран не міняє")
	_check(flow.on_settings_action("back") == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.MENU,
			"«Назад» — у головне меню")
	m.open({"confirm": true})
	m.focus_item(MainMenu.Item.SETTINGS)
	_check(m.cursor == index and m.update({"confirm": true}).type == "none" and m.chosen == -1,
			"меню відкривається з курсором на «Налаштування»; утримана A нічого не вибирає")
	m.focus_item(-5)
	_check(m.cursor == index, "focus_item на пункт, якого немає, курсор не чіпає")
	flow.on_menu_action("settings")
	_check(flow.on_steam_attention(false) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.ONLINE,
			"запрошення Steam на екрані налаштувань — на екран онлайну, як із головного меню")


## «Керування» — між «Грати онлайн» і «Налаштування»; веде на екран керування й назад із курсором на цьому пункті.
func _test_controls_item() -> void:
	var m := MainMenu.new()
	m.press_frames = 0
	m.open({}, {"pad0": {}})
	var index := m.items.find(MainMenu.Item.CONTROLS)
	_check(index == 2 and m.item_key(index) == "menu.main.controls" and m.number(index) == 3, "третій квиток — «Керування»")
	for i in 2:
		_update(m, {"pad0": {"down": true}})
		_update(m, {"pad0": {}})
	_update(m, {"pad0": {"confirm": true}})
	var action := _update(m, {"pad0": {}})
	_check(action.type == "controls" and m.chosen_by == ["pad0"], "A на «Керування» — дія controls; відомо, з якого пристрою")
	var flow := AppFlow.new(NetCli.parse(PackedStringArray()))
	_check(flow.on_controls_action("close") == AppFlow.Change.NONE, "у головному меню дії екрана керування нічого не міняють")
	_check(flow.on_menu_action(action.type) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.CONTROLS
			and flow.games_started == 0, "«Керування» — на екран керування, гра не почалась")
	_check(flow.on_menu_action("play_local") == AppFlow.Change.NONE and flow.on_settings_action("back") == AppFlow.Change.NONE
			and flow.on_game_action("main_menu") == AppFlow.Change.NONE and flow.on_controls_action("none") == AppFlow.Change.NONE
			and flow.screen == AppFlow.Screen.CONTROLS, "на екрані керування дії інших екранів нічого не міняють")
	_check(flow.on_controls_action("close") == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.MENU,
			"«Назад» — у головне меню")
	m.open()
	m.focus_item(MainMenu.Item.CONTROLS)
	_check(m.cursor == index, "меню відкривається з курсором на «Керування»")
	flow.on_menu_action("controls")
	_check(flow.on_steam_attention(false) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.ONLINE,
			"запрошення Steam на екрані керування — на екран онлайну, як із головного меню")


## Стани застосунку з екраном «Грати онлайн»: меню → онлайн → гра → (кінець сесії) онлайн → меню; запуск із
## «+connect_lobby»; запрошення Steam у меню й у локальній грі.
func _test_flow_online() -> void:
	var flow := AppFlow.new(NetCli.parse(PackedStringArray()))
	_check(flow.on_online_action("start") == AppFlow.Change.NONE and flow.screen == AppFlow.Screen.MENU,
			"у головному меню дії екрана онлайну нічого не міняють")
	_check(flow.on_menu_action("play_online") == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.ONLINE
			and flow.games_started == 0, "«Грати онлайн» — на екран онлайну, гра ще не почалась")
	_check(flow.on_menu_action("play_local") == AppFlow.Change.NONE and flow.on_game_action("main_menu") == AppFlow.Change.NONE,
			"на екрані онлайну дії меню й гри нічого не міняють")
	_check(flow.on_online_action("none") == AppFlow.Change.NONE and flow.on_online_action("back") == AppFlow.Change.SCREEN
			and flow.screen == AppFlow.Screen.MENU, "«Назад» — у головне меню")
	flow.on_menu_action("play_online")
	_check(flow.on_online_action("start") == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.GAME
			and flow.online_game and flow.games_started == 1 and not flow.dev_game(), "лобі готове — онлайн-гра")
	var cli := flow.game_cli()
	_check(cli.mode == "" and cli.steam == "" and not cli.direct, "онлайн-гра з меню — без прапорців: сесію дає застосунок")
	_check(flow.on_steam_attention(true) == AppFlow.Change.NONE and flow.screen == AppFlow.Screen.GAME,
			"онлайн-гру запрошення Steam не перериває")
	_check(flow.on_game_action("online_ended") == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.ONLINE,
			"сесія скінчилась — назад на екран онлайну")
	flow.on_online_action("start")
	_check(flow.on_game_action("main_menu") == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.MENU,
			"«У головне меню» з онлайн-гри — головне меню")
	# Локальна гра: кінець сесії її не стосується; запрошення саме гру не перериває, вхід у лобі — так
	flow.on_menu_action("play_local")
	_check(not flow.online_game and flow.on_game_action("online_ended") == AppFlow.Change.NONE
			and flow.screen == AppFlow.Screen.GAME, "локальна гра: «сесія скінчилась» нічого не міняє")
	_check(flow.on_steam_attention(false) == AppFlow.Change.NONE and flow.screen == AppFlow.Screen.GAME,
			"запрошення під час локальної гри гру не перериває")
	_check(flow.on_steam_attention(true) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.ONLINE,
			"запрошення прийняли в клієнті Steam під час локальної гри — на екран онлайну")
	_check(flow.on_steam_attention(false) == AppFlow.Change.NONE, "на екрані онлайну — нічого: він сам покаже запрошення")
	flow.on_online_action("back")
	_check(flow.on_steam_attention(false) == AppFlow.Change.SCREEN and flow.screen == AppFlow.Screen.ONLINE,
			"запрошення в головному меню — одразу екран онлайну із запитом")
	# Запуск зі Steam із «+connect_lobby <id>»
	var launched := AppFlow.new(NetCli.parse(PackedStringArray()), 109775240000000001)
	_check(launched.screen == AppFlow.Screen.ONLINE and launched.games_started == 0,
			"запуск із «+connect_lobby» без прапорців — одразу екран онлайну")
	var dev := AppFlow.new(NetCli.parse(PackedStringArray(["--steam-join"])), 109775240000000001)
	_check(dev.screen == AppFlow.Screen.GAME and dev.dev_game() and not dev.online_game and dev.game_cli().steam == "join",
			"з прапорцями розробника «+connect_lobby» лишається водієві з прапорців")
	_check(dev.on_steam_attention(true) == AppFlow.Change.NONE, "гру з прапорців розробника Steam застосунку не чіпає")
	dev.on_game_action("main_menu")
	dev.on_menu_action("play_local")
	_check(not dev.dev_game() and dev.on_steam_attention(true) == AppFlow.Change.SCREEN,
			"наступна гра з меню — уже звичайна")


## Меню без затримки на відрив корінця: старі перевірки дивляться на очікування відпускання кнопок.
func _main(items: Array[int] = LOCAL_ITEMS) -> MainMenu:
	var m := MainMenu.new(items)
	m.press_frames = 0
	return m


func _pause() -> RoomMenu:
	var m := RoomMenu.new()
	m.press_frames = 0
	m.confirm_delay = 0
	m.click_guard = 0
	return m


## Номери на корінцях квитків і недоступні пункти: курсор їх перескакує, миша не вибирає.
func _test_numbers_and_disabled() -> void:
	var m := _main([MainMenu.Item.PLAY_LOCAL, MainMenu.Item.QUIT] as Array[int])
	_check(m.number(0) == 1 and m.number(1) == 2, "номери пунктів — по порядку з 1")
	_check(m.is_enabled(0) and m.reason_key(0) == "", "звичайний пункт доступний, пояснення немає")
	m.set_disabled(MainMenu.Item.PLAY_LOCAL, "menu.main.play_local")
	m.open()
	_check(not m.is_enabled(0) and m.reason_key(0) == "menu.main.play_local", "недоступний пункт має ключ пояснення")
	_check(m.cursor == 1, "меню відкривається на першому доступному пункті")
	_tap(m, "up")
	_check(m.cursor == 1, "«вгору» перескакує недоступний пункт (через край — знову сюди)")
	_tap(m, "down")
	_check(m.cursor == 1, "«вниз» теж")
	m.pointer_hover(0)
	_check(m.cursor == 1, "наведення миші на недоступний пункт курсор не переносить")
	m.pointer_click(0)
	_check(m.update({}).type == "none" and m.update({}).type == "none" and m.chosen == -1 and m.cursor == 1,
			"клік по недоступному пункту нічого не вибирає")
	_check(m.number(1) == 2, "номер доступного пункту не зсувається через недоступний над ним")
	m.set_disabled(MainMenu.Item.PLAY_LOCAL, "")
	_tap(m, "up")
	_check(m.is_enabled(0) and m.cursor == 0, "пункт знову доступний — курсор на нього стає")
	m.set_disabled(MainMenu.Item.PLAY_LOCAL, "menu.main.play_local")
	_check(m.cursor == 1, "пункт під курсором став недоступним — курсор з нього зійшов")
	var three := _main([MainMenu.Item.QUIT, MainMenu.Item.PLAY_LOCAL, MainMenu.Item.QUIT] as Array[int])
	three.set_disabled(MainMenu.Item.PLAY_LOCAL, "menu.main.play_local")
	three.open()
	_tap(three, "down")
	_check(three.cursor == 2, "«вниз» з першого пункту перескакує недоступний другий — на третій")
	_tap(three, "up")
	_check(three.cursor == 0, "і «вгору» назад")


## Вибраний пункт спершу «відриває корінець» (PRESS_FRAMES кадрів), відомо, хто вибрав (кому вібрація).
func _test_press_delay() -> void:
	var m := MainMenu.new()
	var idle := {"pad1": {}}
	m.open({}, idle)
	_update(m, {"pad1": {"confirm": true}})
	_check(m.chosen == 0 and m.chosen_by == ["pad1"], "A з другого геймпада: пункт вибрано, відомо ким")
	for i in MenuInput.PRESS_FRAMES - 1:
		_check(_update(m, idle).type == "none", "кадр %d відриву корінця — у гру ще рано" % (i + 1))
	_check(_update(m, idle).type == "play_local", "через %d кадрів (0,15 с) — у гру" % MenuInput.PRESS_FRAMES)
	var quit_index := m.items.find(MainMenu.Item.QUIT)
	m.open()
	m.pointer_click(quit_index)
	m.update({})
	_check(m.chosen == quit_index and m.chosen_by == [MenuInput.MOUSE], "клік: вибрала миша")
	var frames := 0
	while m.update({}).type != "quit" and frames < 100:
		frames += 1
	_check(frames == MenuInput.PRESS_FRAMES - 1, "клік теж спрацьовує після відриву корінця")


## Пристрій, який підключили (уперше побачили) вже під час роботи меню: утримане на ньому не діє.
func _test_new_device() -> void:
	var fresh := MenuInput.new()
	_check(fresh.edges({"confirm": true}).confirm, "найперший кадр без prime дає фронт (меню, яке не глушили)")
	var input := MenuInput.new()
	var kb := {"kb": {}}
	input.prime({}, kb)
	var held := {"kb": {}, "pad0": {"confirm": true, "down": true}}
	var pressed := input.edges(InputManager.merge_menu_devices(held), held)
	_check(not pressed.confirm and not pressed.down, "геймпад з'явився з утриманими A і «вниз» — фронту немає")
	var step := 0
	for i in MenuInput.REPEAT_DELAY + MenuInput.REPEAT_EVERY * 2:
		pressed = input.edges(InputManager.merge_menu_devices(held), held)
		step += absi(input.nav_step(pressed))
	_check(step == 0 and not pressed.confirm, "і автоповтор від них не йде, скільки б їх не тримали")
	var released := {"kb": {}, "pad0": {}}
	input.edges(InputManager.merge_menu_devices(released), released)
	pressed = input.edges(InputManager.merge_menu_devices(held), held)
	_check(pressed.confirm and pressed.down, "відпустив і натиснув знову — діє")
	# Той самий сценарій на рівні меню
	var m := MainMenu.new()
	m.open({}, kb)
	_update(m, held)
	_check(m.chosen == -1 and m.cursor == 0, "меню: щойно підключений геймпад з утриманими кнопками нічого не вибирає й не веде")


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
