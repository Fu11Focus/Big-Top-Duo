extends SceneTree
## Стани застосунку на справжніх вузлах (scenes/app.tscn, app.gd), справжніми шляхами: клавіші й миша через Input, сигнали
## гри з відкладеним переходом. Старт у головне меню; меню → гра → меню → гра; вихід у меню з живою онлайн-сесією
## (LoopbackTransport: напарник отримує BYE QUIT рівно раз) — з гри через сигнал паузи і з екрана ролей клавішею P;
## «Вийти з гри» з живою сесією (перевіряється відкладеним викликом одразу після того, як застосунок попросив вихід).
## GameScreen тут названо лише динамічно: скрипт тесту компілюється раніше за автозавантаження Settings.
## Після кожного переходу в дереві рівно один набір вузлів екрана: одна атмосфера (WorldEnvironment), одна поточна
## камера, один WorldView; вузлів гри після виходу в меню не лишається, друга гра — такого ж розміру, як перша,
## з чистими слотами пристроїв і першою кімнатою. Логіка переходів окремо — tests/test_main_menu.gd.
## Steam тут підставний і «не запущений» (tests/fake_steam.gd): пункт «Грати онлайн» вимкнено з поясненням, курсор і
## миша його оминають. Онлайн через Steam на справжніх вузлах — tests/test_app_online.gd.
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")

## Скільки тіків фізики (60 Гц) даємо між кроками сценарію: меню й гра читають кнопки саме в тіках, а вибраний
## пункт спрацьовує лише після відриву корінця квитка (MenuInput.PRESS_FRAMES).
const SETTLE_TICKS := MenuInput.PRESS_FRAMES + 4

## Напарник онлайн-сесії гри: другий кінець LoopbackTransport зі своєю NetSession (гість).
class Partner:
	extends RefCounted
	var session: NetSession
	var ended := 0
	var reason := -1

	func _init(transport: NetTransport) -> void:
		session = NetSession.new(transport, false, Engine.get_version_info().string, NetProtocol.data_hash())
		session.ended.connect(_on_ended) # метод, а не лямбда: лямбда тримала б self і замкнула б коло посилань
		session.start(Time.get_ticks_usec())

	func _on_ended(r: int) -> void:
		ended += 1
		reason = r

	func update() -> void:
		session.update(Time.get_ticks_usec())


var failures := 0
var app: Node
var _stage := 0
var _next_tick := 0
var _game_nodes := 0
var _menu_nodes := 0
var _orphans := 0
var _partner: Partner
var _host_session: NetSession
var _first_game_id := 0
var _picking := false
var _steam_world := {}


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	InputManager.pads_override = [] # підказки й меню не залежать від геймпадів, підключених до ПК, де йде прогін
	app = (load("res://scenes/app.tscn") as PackedScene).instantiate()
	app.cli = NetCli.parse(PackedStringArray()) # тест не залежить від аргументів запуску
	# І від Steam на цій машині: підставний клієнт, який «не запущено»
	var fake := FakeSteam.new(_steam_world, 76561198000001234, "Tester")
	fake.init_status = 2
	app.steam_backend = fake
	app.steam_file_log = false
	root.add_child(app)
	_next_tick = Engine.get_physics_frames() + SETTLE_TICKS


func _process(_delta: float) -> bool:
	if _partner != null:
		_partner.update()
	if _picking and app.game != null and app.game.session != null:
		_pick_roles()
	if Engine.get_physics_frames() < _next_tick:
		return false
	_next_tick = Engine.get_physics_frames() + SETTLE_TICKS
	_stage += 1
	match _stage:
		1:
			_check(str(ProjectSettings.get_setting("application/run/main_scene")) == "res://scenes/app.tscn",
					"головна сцена проєкту — застосунок зі станами")
			_check_menu("старт без аргументів")
			_check(app.menu.items == MainMenu.DEFAULT_ITEMS and not app.menu.is_enabled(1)
					and app.menu.reason_key(1) == SteamHub.NO_CLIENT_KEY and not app.steam.available(),
					"без Steam «Грати онлайн» вимкнено з поясненням")
			_check(is_equal_approx(app.menu_view.ticket(1).fill_color().a, UiTokens.INACTIVE_ALPHA),
					"його квиток тьмяний")
			_menu_nodes = _count(app)
			_orphans = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
			_key(KEY_ENTER, true)
		2:
			_check(app.game == null and app.menu.chosen == 0, "Enter утримується: пункт вибрано, гра ще не почалась")
			_key(KEY_ENTER, false)
		3:
			_check_game("перша гра (Enter у головному меню)")
			_game_nodes = _count(app)
			_first_game_id = app.game.get_instance_id()
			app.game.input.slots[0] = "kb1" # гравець приєднався: слот не має перейти в наступну гру
			app.game.flow.apply_command(NetProtocol.Cmd.SELECT_ROOM, 3)
			_start_session(true)
			_picking = true
		4, 5:
			pass # ролі обираються щокадру (_pick_roles), сесія доходить до гри
		6:
			_picking = false
			_check(app.game.session != null and app.game.session.is_playing() and _partner.session.is_playing(),
					"онлайн-сесія через loopback грає на обох кінцях")
			app.game.menu_requested.emit() # як пункт паузи «У головне меню»
			_check(app.game != null, "перехід відкладено: у межах тіку гра ще жива")
		7:
			_check_menu("після «У головне меню» з онлайн-гри")
			_check(not is_instance_id_valid(_first_game_id), "вузол першої гри знищено")
			_check(_count(app) == _menu_nodes, "меню після гри — стільки ж вузлів, як на старті (%d і %d)"
					% [_count(app), _menu_nodes])
			_check_bye("вихід у меню з гри")
			_key(KEY_ENTER, true)
		8:
			_key(KEY_ENTER, false)
		9:
			_check_game("друга гра")
			_check(_count(app) == _game_nodes, "друга гра — стільки ж вузлів, як перша (%d і %d)"
					% [_count(app), _game_nodes])
			_check(app.game.input.slots == ["", ""], "слоти пристроїв другої гри порожні")
			_check(app.game.flow.room_index == 0 and app.game.session == null, "друга гра — локальна, з першої кімнати")
			_check(app.game.role_screen_exit({"toggle": true}) and not app.game.role_screen_exit({"confirm": true,
					"back": true, "up": true}), "з екрана ролей у меню веде Start / P, а не A, B чи навігація")
			_start_session(false)
		10:
			_check(app.game.session != null and not app.game.session.is_playing() and app.game.role_view.visible,
					"онлайн до початку гри: показано екран очікування й ролей")
			_key(KEY_P, true)
		11:
			_check_menu("після P на екрані ролей")
			_check_bye("вихід у меню з екрана ролей")
			_key(KEY_P, false)
		12:
			_check(app.menu.chosen == -1 and app.game == null, "утримана на вході в меню P нічого не вибрала")
			var orphans := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
			_check(orphans == _orphans, "вузлів поза деревом не додалось (%d і %d)" % [orphans, _orphans])
			_check_room_flag()
			_mouse(app.menu_view.ticket(1), false)
			_mouse(app.menu_view.ticket(1), true)
		13:
			_check(app.menu.cursor == 0 and app.menu.chosen == -1 and app.flow.screen == AppFlow.Screen.MENU,
					"миша над вимкненим «Грати онлайн» і клік по ньому нічого не роблять")
			_mouse(app.menu_view.ticket(app.menu.items.find(MainMenu.Item.QUIT)), false)
		14:
			_check(app.menu.items[app.menu.cursor] == MainMenu.Item.QUIT and app.menu.chosen == -1 and app.game == null,
					"рух миші над «Вийти» переносить курсор меню, нічого не вибираючи")
			_mouse(app.menu_view.ticket(0), false)
			_mouse(app.menu_view.ticket(0), true)
		15:
			_check_game("третя гра (клік мишею по «Грати разом»)")
			_check(app.flow.games_started == 3, "за запуск — три входи в гру")
			_start_session(false)
		16:
			_check(_partner.ended == 0, "перед виходом сесія жива")
			app.game.quit_requested.emit() # як пункт паузи «Вийти з гри»: застосунок відкладено просить вихід
			_after_quit.call_deferred() # черга відкладених викликів: одразу після app._apply(QUIT)
	return false


## Застосунок щойно попросив вихід («Вийти з гри»): гру знищено до завершення процесу, напарник попереджений.
func _after_quit() -> void:
	_check(app.game == null and app.menu_view == null, "«Вийти з гри»: гру знищено, меню не створено")
	_check_bye("«Вийти з гри»")
	_check((app.steam_backend as RefCounted).shutdown_calls == 0, "Steam, який так і не піднявся, на виході не чіпаємо")
	FakeSteam.dispose_world(_steam_world)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	_partner = null # інакше об'єкти сесії тесту доживають до виходу, і Godot друкує «ObjectDB instances leaked»
	_host_session = null
	quit(failures)


## Клавіша через Input, як від справжньої клавіатури (меню й гра читають фізичні клавіші).
func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


## Подія миші над центром пункту меню, як від справжньої миші (координати вікна): рух або клік лівою.
func _mouse(target: Control, click: bool) -> void:
	var at := root.get_final_transform() * target.get_global_rect().get_center()
	var e: InputEventMouse
	if click:
		var b := InputEventMouseButton.new()
		b.button_index = MOUSE_BUTTON_LEFT
		b.pressed = true
		e = b
	else:
		var m := InputEventMouseMotion.new()
		m.relative = Vector2(4, 0)
		e = m
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)


## Онлайн-сесія поточної гри над loopback (гра — хост); playing — lockstep, щоб гість у тесті дійшов до гри без кадрів.
func _start_session(playing: bool) -> void:
	var ends := LoopbackTransport.create_pair(7)
	_partner = Partner.new(ends[1])
	app.game.net_cli.lockstep = playing
	app.game.net_cli.delay = 3 if playing else 0 # фіксована затримка: старт не чекає замірів RTT (майже секунду)
	app.game.start_session(ends[0], true)
	_host_session = app.game.session


func _pick_roles() -> void:
	var host: NetSession = app.game.session
	var guest := _partner.session
	if guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
		guest.set_role_cursor(Sim.HEAVY)
		guest.confirm_role()
	if host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
		host.set_role_cursor(Sim.LIGHT)
		host.confirm_role()


## Гра вийшла із сесії: своя сесія закрита, напарник отримав BYE QUIT рівно раз.
func _check_bye(when: String) -> void:
	_partner.update()
	_partner.update()
	_check(_host_session.state == NetSession.State.ENDED and _host_session.end_reason == NetSession.End.LOCAL_QUIT,
			"%s: сесію гри закрито (LOCAL_QUIT)" % when)
	_check(_partner.ended == 1 and _partner.reason == NetSession.End.PARTNER_QUIT
			and _partner.session.state == NetSession.State.ENDED,
			"%s: напарник отримав BYE QUIT рівно раз (%d, причина %d)" % [when, _partner.ended, _partner.reason])


## --room N: локальна гра починає з цієї кімнати (екран гри окремо від застосунку, щоб не чіпати його стан).
func _check_room_flag() -> void:
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.net_cli = NetCli.parse(PackedStringArray(["--room", "3"]))
	root.add_child(game)
	_check(game.flow.room_index == 3 and game.session == null, "--room 3 — локальна гра з кімнати №4")
	game.free()


func _check_menu(when: String) -> void:
	_check(app.flow.screen == AppFlow.Screen.MENU and app.game == null and app.menu_view != null
			and app.menu_backdrop != null, "%s: екран меню, гри немає" % when)
	_check_single(when)


func _check_game(when: String) -> void:
	_check(app.flow.screen == AppFlow.Screen.GAME and app.game != null and app.menu_view == null
			and app.menu_backdrop == null, "%s: екран гри, меню немає" % when)
	_check_single(when)


## Рівно по одному: атмосфера зі сяйвом, камера (і вона поточна), WorldView.
func _check_single(when: String) -> void:
	var envs := app.find_children("*", "WorldEnvironment", true, false).size()
	var cameras := app.find_children("*", "Camera2D", true, false)
	var current := cameras.size() == 1 and (cameras[0] as Camera2D).is_current() \
			and root.get_camera_2d() == cameras[0]
	var views := 0
	for n in app.find_children("*", "Node2D", true, false):
		if n is WorldView:
			views += 1
	_check(envs == 1 and current and views == 1,
			"%s: одна атмосфера, одна поточна камера, один WorldView (%d, %d, %d)" % [when, envs, cameras.size(), views])


func _count(node: Node) -> int:
	var n := 1
	for c in node.get_children(true):
		n += _count(c)
	return n


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
