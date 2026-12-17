extends SceneTree
## Онлайн через Steam на справжніх вузлах застосунку (scenes/app.tscn, app.gd) із підставним Steam
## (tests/fake_steam.gd), справжніми шляхами: клавіші через Input, крок лобі з app.gd, гра з транспортом лобі.
## Друг — другий гравець того самого підставного світу зі своїм SteamLobby і NetSession.
## Сценарій: головне меню («Грати онлайн» доступний) → екран онлайну → «Запросити друга» → друг у списку →
## запрошення → друг приймає → гра з екраном ролей (застосунок — хост) → друг виходить → назад на екран онлайну з
## причиною, лобі закрите → «Назад» у головне меню → друг запрошує сам → екран онлайну з'являється із запитом,
## натискання одразу нічого не приймає → «Прийняти» → гра (застосунок — гість) → «У головне меню» з гри: друг
## отримує прощання, лобі покинуто → застосунок завершує роботу зі Steam. Далі запуск із «+connect_lobby»: одразу
## «З'єднуємося…» → гра → Esc… і «Вийти з гри».
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")

const MY_ID := 76561198000001234
const FRIEND_ID := 76561198000005678
## Скільки тіків фізики (60 Гц) щонайменше між кроками сценарію: меню читає кнопки в тіках, пункт спрацьовує після
## відриву корінця квитка.
const SETTLE_TICKS := MenuInput.PRESS_FRAMES + 4
## Скільки тіків щонайбільше чекаємо умови кроку (10 с), перш ніж визнати провал.
const GATE_TICKS := 600

## Напарник онлайн-сесії гри: NetSession друга над транспортом його лобі.
class Partner:
	extends RefCounted
	var session: NetSession
	var ended := 0
	var reason := -1

	func _init(transport: NetTransport, host: bool) -> void:
		session = NetSession.new(transport, host, Engine.get_version_info().string, NetProtocol.data_hash())
		session.ended.connect(_on_ended)
		session.start(Time.get_ticks_usec())

	func _on_ended(r: int) -> void:
		ended += 1
		reason = r

	func update() -> void:
		session.update(Time.get_ticks_usec())


var failures := 0
var app: Node
var world := {}
var my_fake: RefCounted
var friend_fake: RefCounted
var friend_service := SteamService.new()
var friend_lobby: SteamLobby
var _partner: Partner
var _stage := 0
var _next_tick := 0
## Умова, якої чекає наступний крок (невалідна — не чекає), і до якого тіку.
var _gate := Callable()
var _gate_until := 0
var _gate_what := ""
## Друг сам приймає запрошення / сам запрошує, щойно може.
var _friend_accepts := false
var _friend_invites := false
## Застосунок побував на екрані «Грати онлайн» (його можна проминути між двома перевірками кроків).
var _saw_online := false


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	InputManager.pads_override = [] # підказки й меню не залежать від геймпадів, підключених до ПК, де йде прогін
	friend_fake = FakeSteam.new(world, FRIEND_ID, "FriendNick")
	friend_fake.friend_ids = [MY_ID]
	friend_service.start(SteamService.TEST_APP_ID, friend_fake)
	friend_lobby = SteamLobby.new(friend_service)
	app = _new_app(0)
	_next_tick = Engine.get_physics_frames() + SETTLE_TICKS


## Застосунок гравця з підставним Steam; launch — лобі з «+connect_lobby» (0 — звичайний запуск).
func _new_app(launch: int) -> Node:
	my_fake = FakeSteam.new(world, MY_ID, "MyNick")
	my_fake.friend_ids = [FRIEND_ID]
	var node: Node = (load("res://scenes/app.tscn") as PackedScene).instantiate()
	node.cli = NetCli.parse(PackedStringArray())
	node.launch_lobby = launch
	node.steam_backend = my_fake
	node.steam_file_log = false
	root.add_child(node)
	return node


func _process(_delta: float) -> bool:
	_friend_step()
	if is_instance_valid(app) and app.flow != null and app.flow.screen == AppFlow.Screen.ONLINE:
		_saw_online = true
	var tick := Engine.get_physics_frames()
	if tick < _next_tick:
		return false
	if _gate.is_valid() and not _gate.call():
		if tick < _gate_until:
			return false
		_check(false, "крок %d: не дочекались — %s" % [_stage + 1, _gate_what])
		return _finish()
	_gate = Callable()
	_next_tick = tick + SETTLE_TICKS
	_stage += 1
	_run_stage()
	return false


## Друг: крок його лобі, автоматичні дії й NetSession, щойно лобі готове.
func _friend_step() -> void:
	var now := Time.get_ticks_usec()
	friend_lobby.update(now)
	if _friend_accepts and friend_lobby.state == SteamLobby.State.IDLE and not friend_lobby.pending_invite.is_empty():
		friend_lobby.accept_invite()
	if _friend_invites and friend_lobby.state == SteamLobby.State.WAITING_FRIEND \
			and friend_lobby.invite_state(MY_ID) == SteamLobby.Invite.NONE:
		friend_lobby.invite(MY_ID)
	if friend_lobby.state == SteamLobby.State.READY and _partner == null:
		_partner = Partner.new(friend_lobby.transport, friend_lobby.is_host)
	if _partner != null:
		_partner.update()


func _on_online() -> bool:
	return app.flow.screen == AppFlow.Screen.ONLINE and app.online_view != null


func _invite_shown() -> bool:
	return _on_online() and app.online.page == OnlineMenu.Page.INVITED


func _in_online_game() -> bool:
	return app.flow.screen == AppFlow.Screen.GAME and app.game != null and app.game.session != null and _partner != null


func _both_in_roles() -> bool:
	return app.game.session.state == NetSession.State.ROLES and _partner.session.state == NetSession.State.ROLES


func _on_menu_after_bye() -> bool:
	return app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null and _partner.ended > 0


## Наступний крок почнеться, коли cond стане true.
func _wait(cond: Callable, what: String) -> void:
	_gate = cond
	_gate_what = what
	_gate_until = Engine.get_physics_frames() + GATE_TICKS


func _run_stage() -> void:
	match _stage:
		1:
			_check(app.flow.screen == AppFlow.Screen.MENU and app.steam != null and app.steam.available()
					and app.menu.is_enabled(1) and app.menu.reason_key(1) == "" and my_fake.init_calls == 1,
					"старт: головне меню, Steam піднято, «Грати онлайн» доступний")
			_key(KEY_DOWN, true)
		2:
			_key(KEY_DOWN, false)
			_check(app.menu.items[app.menu.cursor] == MainMenu.Item.PLAY_ONLINE, "курсор на «Грати онлайн»")
			_key(KEY_ENTER, true)
		3:
			_key(KEY_ENTER, false)
			_wait(func() -> bool: return app.flow.screen == AppFlow.Screen.ONLINE and app.online_view != null, "екран онлайну")
		4:
			_check(app.menu_view == null and app.menu_backdrop != null and app.game == null
					and app.online.page == OnlineMenu.Page.ROOT and app.online_view.ticket_count() == 3
					and app.online_view.title_text() == app.tr("menu.online.title") and app.online_view.status_text() == "",
					"екран «Грати онлайн»: корінь із трьох квитків поверх арени меню")
			_key(KEY_ENTER, true)
		5:
			_key(KEY_ENTER, false)
			_wait(func() -> bool: return app.online.friends.size() == 1, "список друзів")
		6:
			_check(app.online.page == OnlineMenu.Page.FRIENDS and app.steam.lobby.state == SteamLobby.State.WAITING_FRIEND
					and app.online_view.ticket_count() == 1
					and app.online_view.status_text() == app.tr("menu.online.status.pick_friend"),
					"«Запросити друга»: лобі створене, друг у списку")
			_key(KEY_ENTER, true)
		7:
			_key(KEY_ENTER, false)
			_wait(func() -> bool: return my_fake.invites_sent.size() == 1, "запрошення надіслано")
		8:
			_check(app.online_view.status_text() == app.tr("menu.online.status.waiting_for").format({"name": "FriendNick"})
					and app.flow.screen == AppFlow.Screen.ONLINE, "статус «Чекаємо на <нік>…»")
			_friend_accepts = true
			_wait(_in_online_game, "гра з онлайн-сесією")
		9:
			_friend_accepts = false
			_check(app.online_view == null and app.menu_backdrop == null and app.game.report_net_end
					and app.game.session.is_host and not _partner.session.is_host and app.game.steam == null
					and app.steam.lobby.state == SteamLobby.State.READY and app.flow.online_game,
					"друг прийняв: гра з транспортом лобі застосунку, застосунок — хост")
			_wait(_both_in_roles, "рукостискання до вибору ролей")
		10:
			_check(app.game.role_view.visible and app.game.role_view.ticket(Sim.HEAVY).is_focused(),
					"екран вибору ролей показано, квиток ролі у фокусі")
			_check("|".join(app.game.role_view.prompt_labels()) == "%s|%s" % [app.tr("hud.net.roles.prompt.lock"),
					app.tr("menu.pause.main_menu")], "роль вільна: підказки «Закріпити» й «У головне меню»")
			_key(KEY_ENTER, true)
			_wait(func() -> bool: return app.game.session.my_locked(), "роль закріплено")
		11:
			_key(KEY_ENTER, false)
			_check("|".join(app.game.role_view.prompt_labels()) == "%s|%s" % [app.tr("hud.net.roles.prompt.unlock"),
					app.tr("menu.pause.main_menu")] and app.game.role_view.ticket(app.game.session.my_role()).is_torn(),
					"роль закріплено: підказки «Скасувати» й «У головне меню», «Закріпити» немає")
			_partner.session.close() # друг вийшов
			_wait(_on_online, "повернення на екран онлайну")
		12:
			_check(app.game == null and app.online.page == OnlineMenu.Page.ROOT
					and app.online_view.status_text() == app.tr("menu.online.end.partner_quit"),
					"напарник вийшов: екран «Грати онлайн» із причиною (%s)" % app.online_view.status_text())
			_check(app.steam.lobby.state == SteamLobby.State.IDLE and app.steam.lobby.transport == null
					and not _in_any_lobby(MY_ID), "лобі застосунку закрите")
			_reset_friend()
			_key(KEY_BACKSPACE, true)
		13:
			_key(KEY_BACKSPACE, false)
			_wait(func() -> bool: return app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null, "головне меню")
		14:
			_check(app.online_view == null and app.menu.chosen == -1, "Backspace на корені — головне меню")
			friend_lobby.host(Time.get_ticks_usec())
			_friend_invites = true
			_wait(_invite_shown, "запрошення друга на екрані")
			_key(KEY_ENTER, true) # гравець саме тиснув «Грати разом»: це натискання запрошення не приймає
		15:
			_key(KEY_ENTER, false)
			_friend_invites = false
			_check(app.online_view.status_text() == app.tr("menu.online.status.invited").format({"name": "FriendNick"})
					and app.online_view.ticket_count() == 2 and app.steam.lobby.state == SteamLobby.State.IDLE
					and my_fake.join_calls == 0 and app.game == null,
					"запрошення в головному меню: екран онлайну із запитом «Прийняти» / «Відхилити», само не прийнялось")
			_wait(func() -> bool: return app.online._page_frames > OnlineMenu.INVITE_GUARD, "захист від випадкового натискання минув")
		16:
			_key(KEY_ENTER, true)
		17:
			_key(KEY_ENTER, false)
			_wait(_in_online_game, "гра за запрошенням")
		18:
			_check(not app.game.session.is_host and _partner.session.is_host and my_fake.join_calls == 1,
					"«Прийняти»: гра, застосунок — гість")
			_wait(_both_in_roles, "рукостискання до вибору ролей")
		19:
			app.game.menu_requested.emit() # як «У головне меню» з паузи або Start на екрані ролей
			_wait(_on_menu_after_bye, "головне меню після виходу з онлайн-гри")
		20:
			_check(_partner.ended == 1 and _partner.reason == NetSession.End.PARTNER_QUIT,
					"вихід у головне меню: друг отримав прощання рівно раз")
			_check(app.steam.lobby.state == SteamLobby.State.IDLE and not _in_any_lobby(MY_ID) and app.game == null,
					"і лобі покинуто")
			_reset_friend()
			app.free()
			_check(my_fake.shutdown_calls == 1, "застосунок закрито: робота зі Steam завершена рівно раз")
			# Запуск зі Steam із «+connect_lobby <id>»: друг уже чекає в лобі
			friend_lobby.host(Time.get_ticks_usec())
			_wait(func() -> bool: return friend_lobby.state == SteamLobby.State.WAITING_FRIEND, "лобі друга")
		21:
			app = _new_app(friend_lobby.lobby_id)
			_check(app.flow.screen == AppFlow.Screen.ONLINE and app.online_view != null and app.menu_view == null
					and app.online.page == OnlineMenu.Page.CONNECTING and app.steam.lobby.state == SteamLobby.State.JOINING
					and app.online_view.status_text() == app.tr("hud.net.steam.status.joining"),
					"запуск із «+connect_lobby»: одразу екран онлайну, «Входимо в лобі…»")
			_wait(_in_online_game, "гра після запуску з «+connect_lobby»")
		22:
			_check(not app.game.session.is_host and app.flow.games_started == 1 and app.flow.online_game
					and app.launch_lobby == 0, "і далі гра з другом, застосунок — гість")
			_wait(_both_in_roles, "рукостискання до вибору ролей")
		23:
			# Гравець виходить у головне меню, і в тому ж тіку приходить кінець сесії від напарника
			app.game.menu_requested.emit()
			app.game.online_ended.emit("stale reason", NetSession.End.PARTNER_QUIT)
			_wait(func() -> bool: return app.flow.screen == AppFlow.Screen.MENU and app.menu_view != null, "головне меню")
		24:
			_check(app._online_notice == "" and app.game == null and app.online_view == null
					and app.steam.lobby.state == SteamLobby.State.IDLE,
					"вихід у меню й кінець сесії в одному тіку: головне меню, причина не лишилась на потім")
			_reset_friend()
			_key(KEY_ENTER, true) # «Грати разом»
		25:
			_key(KEY_ENTER, false)
			_wait(func() -> bool: return app.flow.screen == AppFlow.Screen.GAME and app.game != null, "локальна гра")
		26:
			_check(not app.flow.online_game and app.game.session == null and app.online_view == null, "локальна гра з меню")
			friend_lobby.host(Time.get_ticks_usec())
			_wait(func() -> bool: return friend_lobby.state == SteamLobby.State.WAITING_FRIEND, "лобі друга")
		27:
			# Посеред локальної гри гравець приймає запрошення в клієнті Steam
			_saw_online = false
			my_fake.simulate_invite_accepted(friend_lobby.lobby_id, FRIEND_ID)
			_wait(_in_online_game, "онлайн-гра після запрошення, прийнятого в клієнті Steam")
		28:
			_check(_saw_online and app.flow.online_game and not app.game.session.is_host and app.flow.games_started == 3,
					"локальна гра → прийняли в клієнті Steam → екран онлайну → гра з другом")
			_wait(_both_in_roles, "рукостискання до вибору ролей")
		29:
			app.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST) # закрили вікно посеред онлайн-гри з меню
		30:
			_check(_partner.ended == 1 and _partner.reason == NetSession.End.PARTNER_QUIT,
					"закриття вікна: друг отримав прощання рівно раз")
			_check(my_fake.shutdown_calls == 1 and not app.steam.available() and not _in_any_lobby(MY_ID),
					"закриття вікна: лобі покинуто, робота зі Steam завершена")
			_check(app.flow.screen == AppFlow.Screen.GAME and app.online_view == null and app.menu_view == null
					and app.game != null and app._online_notice == "",
					"закриття вікна: жодного переходу на інший екран")
			_reset_friend()
			app.free()
			_check(my_fake.shutdown_calls == 1, "і вдруге Steam не завершуємо")
			friend_lobby.host(Time.get_ticks_usec())
			_wait(func() -> bool: return friend_lobby.state == SteamLobby.State.WAITING_FRIEND, "лобі друга")
		31:
			app = _new_app(friend_lobby.lobby_id)
			_wait(_in_online_game, "гра після запуску з «+connect_lobby»")
		32:
			app.game.quit_requested.emit() # «Вийти з гри»
			_after_quit.call_deferred()


## Застосунок щойно попросив вихід: гру знищено, друг попереджений, Steam завершено.
func _after_quit() -> void:
	_partner.update()
	_partner.update()
	_check(app.game == null and _partner.ended == 1 and _partner.reason == NetSession.End.PARTNER_QUIT,
			"«Вийти з гри» з онлайн-гри: друг отримав прощання")
	_check(my_fake.shutdown_calls == 1 and not app.steam.available() and not _in_any_lobby(MY_ID),
			"і робота зі Steam завершена, лобі покинуто")
	_finish()


func _finish() -> bool:
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	_partner = null
	_gate = Callable()
	friend_lobby.cancel()
	friend_lobby.detach()
	FakeSteam.dispose_world(world)
	quit(failures)
	return true


## Друг після гри: сесію забуто, лобі покинуто, нічого сам не робить.
func _reset_friend() -> void:
	_partner = null
	_friend_accepts = false
	_friend_invites = false
	friend_lobby.finish()


func _in_any_lobby(id: int) -> bool:
	for lobby: Dictionary in (world.lobbies as Dictionary).values():
		if (lobby.members as Array).has(id):
			return true
	return false


## Клавіша через Input, як від справжньої клавіатури.
func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
