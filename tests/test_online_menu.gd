extends SceneTree
## Екран «Грати онлайн» на рівні логіки (OnlineMenu, P8 крок 4) і Steam гравця (SteamHub) без Steam: гравці в
## підставному tests/fake_steam.gd зі спільним світом. Перевіряє: корінь і «Назад»; шлях хоста (лобі → список друзів
## у мережі → запрошення → «Чекаємо на <нік>» → з'єднання → старт), порожній список, запрошення іншого, відмову
## Steam у запрошенні, друга, що вийшов до старту; шлях гостя (чекати → запрошення → явне «Прийняти» / «Відхилити»,
## без автоприйняття, із захистом від випадкового натискання); запрошення на корені й від стороннього; вхід за
## запрошенням, прийнятим у клієнті Steam; запуск із «+connect_lobby»; помилки лобі з «Спробувати ще раз» і без;
## «Назад» із кожної сторінки покидає лобі; причину кінця минулої гри; мишу; журнал без особистого; SteamHub
## (недоступний Steam, повторна спроба, кінець гри, завершення роботи).
## Часу рушія немає: годинник змодельований, тік — виклик update().
## Запуск: tools/test.sh

const FakeSteam := preload("res://tests/fake_steam.gd")

const MY_ID := 76561198000001234
const FRIEND_ID := 76561198000005678
const THIRD_ID := 76561198000009999
const OFFLINE_ID := 76561198000004321
const STRANGER_ID := 76561198000007777
## Тік 60 Гц у мікросекундах.
const TICK_USEC := 16667

var failures := 0
var now := 0
var worlds: Array[Dictionary] = []


## Гравець за екраном «Грати онлайн»: підставний Steam, сервіс, лобі, меню й журнал.
class Player:
	extends RefCounted
	var fake: RefCounted
	var service := SteamService.new()
	var lobby: SteamLobby
	var menu: OnlineMenu
	var log: Array[String] = []
	## Дії меню, відмінні від "none", у порядку появи.
	var actions: Array[String] = []

	func _init(world: Dictionary, id: int, persona: String, start: bool = true) -> void:
		fake = FakeSteam.new(world, id, persona)
		if start:
			service.start(SteamService.TEST_APP_ID, fake)
		lobby = SteamLobby.new(service)
		lobby.backend = fake
		lobby.log_sink = add_log
		menu = OnlineMenu.new(lobby)
		menu.log_sink = add_log
		menu.press_frames = 0
		menu.invite_guard = 0
		menu.click_guard = 0
		menu.open()

	func add_log(text: String) -> void:
		log.append(text)


func _init() -> void:
	_test_root()
	_test_host_flow()
	_test_friend_list()
	_test_invite_another_and_refused()
	_test_partner_left()
	_test_guest_flow()
	_test_decline_and_strangers()
	_test_invite_guard()
	_test_join_from_steam_client()
	_test_launch_lobby()
	_test_errors()
	_test_back_everywhere()
	_test_notice()
	_test_pointer()
	_test_press_delay()
	_test_log()
	_test_hub()
	_test_invite_replaced()
	_test_stranger_keeps_friend_invite()
	_test_cancel_beats_ready()
	_test_notice_survives_invite()
	_test_reinvite_pause()
	_test_click_follows_friend()
	_test_invite_expires()
	_test_missed_error()
	for world in worlds:
		FakeSteam.dispose_world(world)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)


## Чи масив (типізований) містить рівно ці значення в цьому порядку.
func _same(got: Array, expected: Array) -> bool:
	if got.size() != expected.size():
		return false
	for i in got.size():
		if got[i] != expected[i]:
			return false
	return true


func _world() -> Dictionary:
	var world := {}
	worlds.append(world)
	return world


## Я і друг, друзі одне одному; обидва в мережі.
func _pair() -> Array[Player]:
	var world := _world()
	var me := Player.new(world, MY_ID, "MyNickname")
	var friend := Player.new(world, FRIEND_ID, "FriendNickname")
	me.fake.friend_ids = [FRIEND_ID]
	friend.fake.friend_ids = [MY_ID]
	return [me, friend]


## Кадр: крок лобі кожного гравця (як SteamHub.update), далі кадр меню з кнопками buttons (кожному свої: {гравець:
## кнопки}; решта — без кнопок).
func _tick(players: Array, ticks: int = 1, buttons: Dictionary = {}) -> void:
	for _t in ticks:
		now += TICK_USEC
		for p: Player in players:
			p.lobby.update(now)
		for p: Player in players:
			var action := p.menu.update(buttons.get(p, {}), {}, now)
			if action.type != "none":
				p.actions.append(action.type)


## Натискання кнопки гравцем: кадр утримання, кадр відпускання (пункт спрацьовує на другому).
func _tap(players: Array, who: Player, button: String) -> void:
	_tick(players, 1, {who: {button: true}})
	_tick(players)


func _until(players: Array, cond: Callable, limit: int = 600) -> bool:
	for t in limit:
		if cond.call():
			return true
		_tick(players)
	return cond.call()


## Курсор на пункт item поточної сторінки й A.
func _choose(players: Array, who: Player, item: int) -> void:
	var index := who.menu.items().find(item)
	_check(index >= 0, "пункт %s є на сторінці %s" % [OnlineMenu.Item.keys()[item], OnlineMenu.Page.keys()[who.menu.page]])
	who.menu.pointer_hover(index)
	_tap(players, who, "confirm")


## Хост дійшов до списку друзів (лобі створене).
func _host_to_friends(players: Array, who: Player) -> void:
	_choose(players, who, OnlineMenu.Item.INVITE_FRIEND)
	_until(players, func() -> bool: return who.lobby.state == SteamLobby.State.WAITING_FRIEND and not who.menu.friends.is_empty())


func _test_root() -> void:
	var sides := _pair()
	var me := sides[0]
	_check(me.menu.page == OnlineMenu.Page.ROOT and _same(me.menu.items(), [OnlineMenu.Item.INVITE_FRIEND,
			OnlineMenu.Item.WAIT_INVITE, OnlineMenu.Item.BACK]) and me.menu.cursor == 0,
			"корінь: «Запросити друга», «Чекати запрошення», «Назад»; курсор на першому")
	_check(me.menu.title_key() == "menu.online.title" and me.menu.status().key == "", "корінь: заголовок, рядка стану немає")
	_tap(sides, me, "up")
	_check(me.menu.cursor == 2, "вгору з першого — на останній")
	_tap(sides, me, "confirm")
	_check(me.actions == ["back"], "A на «Назад» — у головне меню")
	me.menu.open()
	_tap(sides, me, "back")
	_check(me.actions == ["back", "back"] and me.lobby.state == SteamLobby.State.IDLE, "B на корені — теж у головне меню")
	me.menu.open({"confirm": true})
	_tick(sides, 3, {me: {"confirm": true}})
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.menu.pressed_item == -1, "утримана на вході A нічого не вибирає")
	_check(OnlineMenu.ITEM_KEYS.size() == OnlineMenu.Item.size() - 1 and OnlineMenu.TITLE_KEYS.size() == OnlineMenu.Page.size(),
			"кожен пункт (крім друга) має ключ перекладу, кожна сторінка — заголовок")


func _test_host_flow() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_choose(sides, me, OnlineMenu.Item.INVITE_FRIEND)
	_check(me.menu.page == OnlineMenu.Page.FRIENDS and me.lobby.state == SteamLobby.State.CREATING
			and me.menu.status().key == "hud.net.steam.status.creating" and me.menu.item_count() == 0,
			"«Запросити друга»: лобі створюється, списку ще немає")
	_until(sides, func() -> bool: return not me.menu.friends.is_empty())
	_check(me.lobby.state == SteamLobby.State.WAITING_FRIEND and _same(me.menu.items(), [OnlineMenu.Item.FRIEND])
			and String(me.menu.friends[0].name) == "FriendNickname" and me.menu.status().key == "menu.online.status.pick_friend",
			"лобі створене: у списку друг, запит «кого запросити»")
	_tap(sides, me, "confirm")
	_check(me.fake.invites_sent == [[me.lobby.lobby_id, FRIEND_ID]] and me.menu.invited_id == FRIEND_ID,
			"A на другові — запрошення надіслано")
	var status := me.menu.status()
	_check(status.key == "menu.online.status.waiting_for" and status.name == "FriendNickname"
			and me.menu.friend_note_key(0) == "menu.online.friend.invited", "статус «Чекаємо на <нік>», на квитку — «запрошено»")
	_check(me.menu.page == OnlineMenu.Page.FRIENDS and me.actions.is_empty(), "поки друг не прийняв — лишаємось у списку")
	# Друг приймає у своєму екрані
	_until(sides, func() -> bool: return friend.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, friend, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.CONNECTING, 60)
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and _same(me.menu.items(), [OnlineMenu.Item.CANCEL])
			and me.menu.status().key == "hud.net.steam.status.connecting", "друг зайшов: «З'єднуємось…» і «Скасувати»")
	_until(sides, func() -> bool: return not me.actions.is_empty() and not friend.actions.is_empty())
	_check(me.actions == ["start"] and friend.actions == ["start"], "лобі готове: обидва екрани кажуть почати гру")
	_check(me.lobby.state == SteamLobby.State.READY and me.lobby.is_host and not friend.lobby.is_host
			and me.lobby.transport != null and me.lobby.transport.is_peer_connected(), "транспорт з'єднаний, хост — той, хто запросив")
	_tick(sides, 30, {me: {"back": true}})
	_check(me.actions == ["start"] and me.lobby.state == SteamLobby.State.READY, "«start» — рівно раз; далі меню нічого не робить")


func _test_friend_list() -> void:
	var world := _world()
	var me := Player.new(world, MY_ID, "MyNickname")
	_choose([me], me, OnlineMenu.Item.INVITE_FRIEND)
	_until([me], func() -> bool: return me.lobby.state == SteamLobby.State.WAITING_FRIEND)
	_tick([me], 2)
	_check(me.menu.item_count() == 0 and me.menu.status().key == "menu.online.status.no_friends",
			"друзів у Steam немає — зрозумілий текст")
	me.menu.open()
	me.lobby.cancel()
	var zed := Player.new(world, FRIEND_ID, "Zed")
	var amy := Player.new(world, THIRD_ID, "amy")
	var off := Player.new(world, OFFLINE_ID, "Bob")
	off.fake.persona_state = 0
	zed.fake.game_played = {"id": FakeSteam.APP_ID, "lobby": 0}
	me.fake.friend_ids = [OFFLINE_ID, THIRD_ID, FRIEND_ID]
	_choose([me], me, OnlineMenu.Item.INVITE_FRIEND)
	_until([me], func() -> bool: return not me.menu.friends.is_empty())
	var names: Array[String] = []
	for f in me.menu.friends:
		names.append(String(f.name))
	_check(_same(names, ["Zed", "amy"]) and me.menu.friends_total == 3,
			"у списку лише ті, хто в мережі; спершу той, хто вже в цій грі (%s)" % str(names))
	_check(me.menu.friend_note_key(0) == "menu.online.friend.in_game" and me.menu.friend_note_key(1) == "",
			"позначка «у цій грі» — лише в того, хто в ній")
	# Курсор лишається на тому самому другові, коли список змінюється
	_tap([me], me, "down")
	_check(String(me.menu.friends[me.menu.cursor].name) == "amy", "курсор на другому другові")
	off.fake.set_persona_state(1)
	_tick([me], 3)
	_check(me.menu.friends.size() == 3 and String(me.menu.friends[me.menu.cursor].name) == "amy",
			"друг зайшов у мережу — з'явився в списку; курсор на тому ж другові")
	amy.fake.set_persona_state(0)
	zed.fake.set_persona_state(0)
	off.fake.set_persona_state(0)
	_tick([me], 3)
	_check(me.menu.item_count() == 0 and me.menu.status().key == "menu.online.status.none_online" and me.menu.cursor == 0,
			"усі вийшли з мережі — «нікого немає в мережі»")
	_tap([me], me, "confirm")
	_check(me.fake.invites_sent.is_empty() and me.menu.page == OnlineMenu.Page.FRIENDS, "A на порожньому списку нічого не робить")
	# Без сигналу від Steam список однаково перечитується раз на FRIENDS_REFRESH_USEC
	zed.fake.persona_state = 1
	_tick([me], 5)
	_check(me.menu.item_count() == 0, "зміну без сигналу Steam одразу не видно")
	_tick([me], int(OnlineMenu.FRIENDS_REFRESH_USEC / float(TICK_USEC)) + 2)
	_check(me.menu.item_count() == 1, "але за пару секунд список перечитано")


func _test_invite_another_and_refused() -> void:
	var world := _world()
	var me := Player.new(world, MY_ID, "MyNickname")
	var first := Player.new(world, FRIEND_ID, "Anna")
	var second := Player.new(world, THIRD_ID, "Boris")
	me.fake.friend_ids = [FRIEND_ID, THIRD_ID]
	first.fake.friend_ids = [MY_ID]
	second.fake.friend_ids = [MY_ID]
	var all := [me, first, second]
	_host_to_friends(all, me)
	me.fake.invite_refused = true
	_tap(all, me, "confirm")
	_check(me.menu.status().key == "menu.online.status.invite_failed" and me.menu.invited_id == 0
			and me.menu.friend_note_key(0) == "", "Steam не прийняв запрошення — повідомлення, друг не позначений")
	me.fake.invite_refused = false
	_tap(all, me, "confirm")
	_check(me.menu.status().name == "Anna" and me.menu.friend_note_key(0) == "menu.online.friend.invited",
			"друга спроба — запрошення пішло, повідомлення про невдачу зникло")
	_tap(all, me, "down")
	_tap(all, me, "confirm")
	_check(me.fake.invites_sent.size() == 2 and me.menu.status().name == "Boris"
			and me.menu.friend_note_key(0) == "menu.online.friend.invited" and me.menu.friend_note_key(1) == "menu.online.friend.invited",
			"можна запросити іншого: чекаємо на останнього, обидва позначені")
	_until(all, func() -> bool: return second.menu.page == OnlineMenu.Page.INVITED)
	_choose(all, second, OnlineMenu.Item.ACCEPT)
	_until(all, func() -> bool: return not me.actions.is_empty())
	_check(me.actions == ["start"] and me.lobby.partner_id == THIRD_ID, "грає той, хто прийняв")


func _test_partner_left() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	me.fake.session_delay_runs = 400 # сесія встановлюється довго: друг устигає передумати
	friend.fake.session_delay_runs = 400
	_host_to_friends(sides, me)
	_tap(sides, me, "confirm")
	_until(sides, func() -> bool: return friend.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, friend, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.CONNECTING and friend.lobby.state == SteamLobby.State.CONNECTING)
	_check(friend.menu.page == OnlineMenu.Page.CONNECTING, "гість теж бачить «З'єднуємось…»")
	_tap(sides, friend, "back")
	_check(friend.menu.page == OnlineMenu.Page.ROOT and friend.lobby.state == SteamLobby.State.IDLE, "гість скасував: він на корені, без лобі")
	_tick(sides, 5)
	_check(me.menu.page == OnlineMenu.Page.FRIENDS and me.lobby.state == SteamLobby.State.WAITING_FRIEND
			and me.menu.status().key == "hud.net.steam.error.partner_left" and me.menu.friend_note_key(0) == "menu.online.friend.left",
			"хост: друг вийшов до старту — знову список із поясненням, лобі лишилось")
	me.fake.session_delay_runs = 0
	friend.fake.session_delay_runs = 0
	_tap(sides, me, "confirm")
	_check(me.fake.invites_sent.size() == 2 and me.menu.status().key == "menu.online.status.waiting_for", "можна запросити ще раз")
	_until(sides, func() -> bool: return friend.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, friend, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return not me.actions.is_empty())
	_check(me.actions == ["start"] and friend.actions == ["start"], "друга спроба вдалась")


func _test_guest_flow() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_choose(sides, me, OnlineMenu.Item.WAIT_INVITE)
	_check(me.menu.page == OnlineMenu.Page.WAITING and me.menu.status().key == "menu.online.status.waiting_invite"
			and _same(me.menu.items(), [OnlineMenu.Item.CANCEL]) and me.lobby.state == SteamLobby.State.IDLE,
			"«Чекати запрошення»: стан очікування, лобі немає")
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and _same(me.menu.items(), [OnlineMenu.Item.ACCEPT, OnlineMenu.Item.DECLINE])
			and me.menu.cursor == 0 and me.menu.title_key() == "menu.online.invited.title",
			"прийшло запрошення: «Прийняти» / «Відхилити»")
	var status := me.menu.status()
	_check(status.key == "menu.online.status.invited" and status.name == "FriendNickname", "«<нік> запрошує в гру»")
	_tick(sides, 300)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.lobby.state == SteamLobby.State.IDLE and me.fake.join_calls == 0
			and not me.lobby.auto_accept_invites, "саме запрошення не приймається, скільки б не чекали")
	_tap(sides, me, "confirm")
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and me.fake.join_calls == 1
			and me.menu.status().key == "hud.net.steam.status.joining", "«Прийняти»: входимо в лобі")
	_until(sides, func() -> bool: return not me.actions.is_empty() and not friend.actions.is_empty())
	_check(me.actions == ["start"] and not me.lobby.is_host and friend.lobby.is_host and me.lobby.partner_id == FRIEND_ID,
			"з'єднались: гість — той, хто прийняв")


func _test_decline_and_strangers() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	# Запрошення на корені екрана
	_tap(sides, friend, "confirm")
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.menu.wants_attention(now), "запрошення, що прийшло на корені, теж видно")
	_choose(sides, me, OnlineMenu.Item.DECLINE)
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.lobby.pending_invite.is_empty() and me.fake.join_calls == 0
			and not me.menu.wants_attention(now), "«Відхилити»: назад на корінь, запрошення немає, у лобі не входили")
	# Запрошення під час очікування; B — теж відмова, назад в очікування
	_choose(sides, me, OnlineMenu.Item.WAIT_INVITE)
	friend.lobby.invite(MY_ID)
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED, "нове запрошення під час очікування")
	_tap(sides, me, "back")
	_check(me.menu.page == OnlineMenu.Page.WAITING and me.lobby.pending_invite.is_empty(), "B відхиляє й повертає в очікування")
	# Запрошення, поки сам зібрався запрошувати: прийняв — своє лобі покинуто
	_tap(sides, me, "back")
	_host_to_friends(sides, me)
	var own_lobby := me.lobby.lobby_id
	friend.lobby.invite(MY_ID)
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.lobby.lobby_id == own_lobby, "запрошення поверх свого списку друзів")
	_choose(sides, me, OnlineMenu.Item.DECLINE)
	_check(me.menu.page == OnlineMenu.Page.FRIENDS and me.lobby.lobby_id == own_lobby and me.lobby.state == SteamLobby.State.WAITING_FRIEND,
			"відхилив — назад до свого списку, своє лобі на місці")
	friend.lobby.invite(MY_ID)
	_tick(sides, 3)
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return not me.actions.is_empty())
	_check(me.actions == ["start"] and not me.lobby.is_host and me.lobby.lobby_id == friend.lobby.lobby_id
			and not (sides[0].fake._world.lobbies as Dictionary).has(own_lobby), "прийняв — своє лобі покинуто, грає в лобі друга")
	# Сторонній (не друг) запрошує: не показуємо
	var world := _world()
	var lonely := Player.new(world, MY_ID, "MyNickname")
	var stranger := Player.new(world, STRANGER_ID, "Stranger")
	stranger.lobby.host(now)
	_until([lonely, stranger], func() -> bool: return stranger.lobby.state == SteamLobby.State.WAITING_FRIEND)
	stranger.lobby.invite(MY_ID)
	_tick([lonely, stranger], 5)
	_check(lonely.menu.page == OnlineMenu.Page.ROOT and lonely.lobby.pending_invite.is_empty() and not lonely.menu.wants_attention(now),
			"запрошення від стороннього (не друга) відкинуто мовчки")
	# Запрошення в іншу гру лобі відсіює саме
	lonely.fake.friend_ids = [STRANGER_ID]
	lonely.fake.simulate_lobby_invite(STRANGER_ID, stranger.lobby.lobby_id, 730)
	_tick([lonely, stranger], 3)
	_check(lonely.menu.page == OnlineMenu.Page.ROOT, "запрошення в іншу гру не показуємо")


## Запрошення вискакує саме: натискання перших INVITE_GUARD кадрів його не приймає й не відхиляє.
func _test_invite_guard() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	me.menu.invite_guard = OnlineMenu.INVITE_GUARD
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_tap(sides, me, "confirm")
	_tap(sides, me, "back")
	me.menu.pointer_hover(0)
	me.menu.pointer_click(0)
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.fake.join_calls == 0 and not me.lobby.pending_invite.is_empty(),
			"A, B і клік одразу після появи запрошення нічого не роблять")
	_tick(sides, OnlineMenu.INVITE_GUARD)
	_tap(sides, me, "confirm")
	_check(me.menu.page == OnlineMenu.Page.CONNECTING, "за пів секунди «Прийняти» працює")


## Запрошення прийняли в клієнті Steam (join_requested): лобі входить само, екран показує «З'єднуємось…».
func _test_join_from_steam_client() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	_check(not me.menu.wants_attention(now), "без запрошень екран уваги не просить")
	me.fake.simulate_invite_accepted(friend.lobby.lobby_id, FRIEND_ID)
	now += TICK_USEC
	me.lobby.update(now)
	_check(me.menu.wants_attention(now) and me.lobby.state == SteamLobby.State.JOINING, "вхід у лобі почався — екран просить уваги")
	me.menu.open() # застосунок показав екран
	_tick(sides)
	_check(me.menu.page == OnlineMenu.Page.CONNECTING, "екран одразу на «З'єднуємось…»")
	_until(sides, func() -> bool: return not me.actions.is_empty())
	_check(me.actions == ["start"] and not me.lobby.is_host, "і доходить до гри")


func _test_launch_lobby() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	me.menu.open()
	me.menu.join(friend.lobby.lobby_id, now)
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and me.lobby.state == SteamLobby.State.JOINING
			and me.menu.status().key == "hud.net.steam.status.joining", "«+connect_lobby»: одразу «Входимо в лобі…»")
	_until(sides, func() -> bool: return not me.actions.is_empty())
	_check(me.actions == ["start"] and not me.lobby.is_host and friend.actions == ["start"], "і далі гра, як за запрошенням")
	# Лобі з аргументів уже немає
	var late := _pair()
	late[0].menu.join(109775240999999999, now)
	_until(late, func() -> bool: return late[0].menu.page == OnlineMenu.Page.ERROR, 30)
	_check(late[0].menu.page == OnlineMenu.Page.ERROR and late[0].menu.status().key == "hud.net.steam.error.lobby_gone"
			and late[0].menu.can_retry(), "лобі з «+connect_lobby» вже немає — зрозуміла помилка")
	_choose(late, late[0], OnlineMenu.Item.BACK)
	_check(late[0].menu.page == OnlineMenu.Page.ROOT and late[0].actions.is_empty(), "«Назад» із помилки — на корінь екрана")
	# Steam недоступний
	var world := _world()
	var down := Player.new(world, MY_ID, "MyNickname", false)
	down.fake.init_status = 2
	down.menu.join(109775240999999999, now)
	_check(down.menu.page == OnlineMenu.Page.ERROR and down.menu.error == SteamLobby.Fail.NO_CLIENT
			and down.menu.status().key == "hud.net.steam.error.no_client", "Steam не запущено — помилка одразу")
	_tap([down], down, "back")
	_check(down.actions == ["back"], "без Steam «Назад» із помилки веде в головне меню")
	down.menu.open()
	down.menu.join(109775240999999999, now)
	down.fake.init_status = 0
	_choose([down], down, OnlineMenu.Item.RETRY)
	_check(down.service.active and down.menu.page == OnlineMenu.Page.CONNECTING and down.fake.join_calls == 1,
			"Steam запустили — «Спробувати ще раз» входить у те саме лобі")


func _test_errors() -> void:
	# Лобі зникло, поки запрошення чекало відповіді
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_tap(sides, friend, "back")
	_check(friend.menu.page == OnlineMenu.Page.ROOT and friend.lobby.lobby_id == 0, "хост передумав: лобі закрито")
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.ERROR, 30)
	_check(me.menu.page == OnlineMenu.Page.ERROR and me.menu.error == SteamLobby.Fail.LOBBY_GONE
			and me.menu.status().key == "hud.net.steam.error.lobby_gone" and me.lobby.state == SteamLobby.State.IDLE
			and _same(me.menu.items(), [OnlineMenu.Item.RETRY, OnlineMenu.Item.BACK]),
			"лобі вже немає: текст помилки, «Спробувати ще раз» і «Назад»")
	_choose(sides, me, OnlineMenu.Item.RETRY)
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and me.fake.join_calls == 2, "«Спробувати ще раз» входить у те саме лобі")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.ERROR, 30)
	_tap(sides, me, "back")
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.menu.error == SteamLobby.Fail.NONE and me.actions.is_empty(),
			"B з помилки — на корінь екрана")

	# Інша версія гри: повтор не пропонуємо
	sides = _pair()
	me = sides[0]
	friend = sides[1]
	friend.lobby.protocol_version = NetProtocol.PROTOCOL_VERSION + 1
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.ERROR, 30)
	_check(me.menu.status().key == "hud.net.steam.error.version" and not me.menu.can_retry()
			and _same(me.menu.items(), [OnlineMenu.Item.BACK]), "різні версії гри: пояснення й лише «Назад»")
	_tick(sides, 20)
	_check(friend.menu.page == OnlineMenu.Page.FRIENDS and friend.lobby.state == SteamLobby.State.WAITING_FRIEND,
			"хост лишається в лобі зі списком друзів")

	# Лобі повне
	var world := _world()
	var host := Player.new(world, FRIEND_ID, "Host")
	var early := Player.new(world, THIRD_ID, "Early")
	var lateer := Player.new(world, MY_ID, "Late")
	host.fake.friend_ids = [THIRD_ID, MY_ID]
	early.fake.friend_ids = [FRIEND_ID]
	lateer.fake.friend_ids = [FRIEND_ID]
	var three := [host, early, lateer]
	_host_to_friends(three, host)
	host.lobby.invite(THIRD_ID)
	host.lobby.invite(MY_ID)
	_until(three, func() -> bool: return early.menu.page == OnlineMenu.Page.INVITED and lateer.menu.page == OnlineMenu.Page.INVITED)
	_choose(three, early, OnlineMenu.Item.ACCEPT)
	_until(three, func() -> bool: return not host.actions.is_empty())
	_choose(three, lateer, OnlineMenu.Item.ACCEPT)
	_until(three, func() -> bool: return lateer.menu.page == OnlineMenu.Page.ERROR, 30)
	_check(lateer.menu.status().key == "hud.net.steam.error.lobby_full", "у лобі вже двоє — зрозуміла помилка")

	# Лобі не створилось; після повтору — створилось
	sides = _pair()
	me = sides[0]
	me.fake.create_result = 2
	_choose(sides, me, OnlineMenu.Item.INVITE_FRIEND)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.ERROR, 30)
	_check(me.menu.status().key == "hud.net.steam.error.create_failed" and me.menu.can_retry(), "лобі не створилось — помилка з повтором")
	me.fake.create_result = 1
	_choose(sides, me, OnlineMenu.Item.RETRY)
	_until(sides, func() -> bool: return not me.menu.friends.is_empty())
	_check(me.menu.page == OnlineMenu.Page.FRIENDS and me.lobby.state == SteamLobby.State.WAITING_FRIEND, "повтор: лобі є, список друзів")

	# Steam мовчить: тайм-аут створення
	sides = _pair()
	me = sides[0]
	me.fake.create_silent = true
	_choose(sides, me, OnlineMenu.Item.INVITE_FRIEND)
	_tick(sides, int(SteamLobby.REQUEST_TIMEOUT_USEC / float(TICK_USEC)) + 5)
	_check(me.menu.page == OnlineMenu.Page.ERROR and me.menu.error == SteamLobby.Fail.CREATE_FAILED, "Steam мовчить — помилка за тайм-аутом")

	# Сесія з другом не встановилась: тайм-аут з'єднання в гостя
	sides = _pair()
	me = sides[0]
	friend = sides[1]
	me.fake.session_delay_runs = 100000
	friend.fake.session_delay_runs = 100000
	_host_to_friends(sides, friend)
	me.menu.join(friend.lobby.lobby_id, now)
	_tick(sides, int(SteamLobby.CONNECT_TIMEOUT_USEC / float(TICK_USEC)) + 60)
	_check(me.menu.page == OnlineMenu.Page.ERROR and me.menu.error == SteamLobby.Fail.CONNECT_TIMEOUT
			and me.menu.status().key == "hud.net.steam.error.timeout" and me.lobby.lobby_id == 0,
			"з'єднання не встановилось — помилка, лобі покинуто")
	for fail: int in SteamLobby.Fail.values():
		if fail != SteamLobby.Fail.NONE:
			_check(SteamOnline.ERROR_KEYS.has(fail), "помилка %s має текст" % SteamLobby.Fail.keys()[fail])


## «Назад» із кожної сторінки покидає лобі.
func _test_back_everywhere() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	var lobbies: Dictionary = me.fake._world.lobbies
	# Список друзів, ще поки лобі створюється
	_choose(sides, me, OnlineMenu.Item.INVITE_FRIEND)
	_tap(sides, me, "back")
	_tick(sides, 5)
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.lobby.state == SteamLobby.State.IDLE and lobbies.is_empty(),
			"B під час створення лобі: корінь, запізніле лобі покинуто")
	# Список друзів із надісланим запрошенням
	_host_to_friends(sides, me)
	_tap(sides, me, "confirm")
	_tap(sides, me, "back")
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.lobby.lobby_id == 0 and lobbies.is_empty() and me.actions.is_empty(),
			"B у списку друзів: лобі закрито")
	# Очікування запрошення
	_tick(sides, 3)
	_choose(sides, friend, OnlineMenu.Item.DECLINE) # запрошення від закритого лобі ще висить у друга
	_choose(sides, me, OnlineMenu.Item.WAIT_INVITE)
	_choose(sides, me, OnlineMenu.Item.CANCEL)
	_check(me.menu.page == OnlineMenu.Page.ROOT, "«Скасувати» в очікуванні — на корінь")
	# З'єднання: хост скасовує, коли гість уже в лобі
	me.fake.session_delay_runs = 400
	friend.fake.session_delay_runs = 400
	_host_to_friends(sides, me)
	_tap(sides, me, "confirm")
	_until(sides, func() -> bool: return friend.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, friend, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.CONNECTING)
	_choose(sides, me, OnlineMenu.Item.CANCEL)
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.lobby.state == SteamLobby.State.IDLE and me.lobby.transport == null,
			"«Скасувати» під час з'єднання: лобі покинуто, сесію закрито")
	_until(sides, func() -> bool: return friend.menu.page == OnlineMenu.Page.ERROR, 120)
	_check(friend.menu.page == OnlineMenu.Page.ERROR and friend.menu.error == SteamLobby.Fail.PARTNER_LEFT,
			"гість бачить, що друг вийшов")
	# close(): застосунок закриває екран — лобі теж
	_tap(sides, friend, "back")
	_host_to_friends(sides, friend)
	friend.menu.close()
	_check(friend.lobby.state == SteamLobby.State.IDLE and lobbies.is_empty(), "close() покидає лобі")


func _test_notice() -> void:
	var sides := _pair()
	var me := sides[0]
	me.menu.open({}, {}, "partner left")
	_tick(sides, 5)
	_check(me.menu.notice == "partner left" and me.menu.page == OnlineMenu.Page.ROOT, "причина кінця гри — на корені")
	_choose(sides, me, OnlineMenu.Item.WAIT_INVITE)
	_tap(sides, me, "back")
	_check(me.menu.notice == "" and me.menu.page == OnlineMenu.Page.ROOT, "пішли з кореня й повернулись — причини вже немає")
	me.menu.open({}, {}, "again")
	me.menu.open()
	_check(me.menu.notice == "", "відкрили екран заново без причини — старої немає")


func _test_pointer() -> void:
	var sides := _pair()
	var me := sides[0]
	me.menu.pointer_hover(1)
	_check(me.menu.cursor == 1 and me.menu.pressed_item == -1, "наведення переносить курсор")
	me.menu.pointer_hover(7)
	me.menu.pointer_click(7)
	_tick(sides, 2)
	_check(me.menu.cursor == 1 and me.menu.page == OnlineMenu.Page.ROOT, "миша повз пункти нічого не робить")
	me.menu.pointer_click(1)
	_tick(sides, 2)
	_check(me.menu.page == OnlineMenu.Page.WAITING, "клік по «Чекати запрошення» — як A")
	me.menu.pointer_back()
	_tick(sides)
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.actions.is_empty(), "клік по підказці «Назад» — як B")
	me.menu.pointer_back()
	_tick(sides)
	_check(me.actions == ["back"], "на корені — у головне меню")
	# Одразу після зміни сторінки клік нерухомою мишею не приймається
	me.menu.open()
	me.menu.click_guard = OnlineMenu.CLICK_GUARD
	me.menu.pointer_hover(1)
	me.menu.pointer_click(1)
	_tick(sides, 2)
	_check(me.menu.page == OnlineMenu.Page.WAITING, "миша рухалась — клік приймається")
	me.menu.pointer_click(0)
	me.menu.pointer_back()
	_tick(sides, 2)
	_check(me.menu.page == OnlineMenu.Page.WAITING, "другий клік у ту саму точку одразу після зміни сторінки не діє")
	_tick(sides, OnlineMenu.CLICK_GUARD)
	me.menu.pointer_click(0)
	_tick(sides, 2)
	_check(me.menu.page == OnlineMenu.Page.ROOT, "за мить клік знову працює")


## Натиснутий пункт спершу «відриває корінець» (press_frames), тоді спрацьовує.
func _test_press_delay() -> void:
	var sides := _pair()
	var me := sides[0]
	me.menu.press_frames = MenuInput.PRESS_FRAMES
	me.menu.pointer_hover(1)
	_tick(sides, 1, {me: {"confirm": true}})
	_check(me.menu.pressed_item == 1 and me.menu.page == OnlineMenu.Page.ROOT and _same(me.menu.pressed_by, [MenuInput.MERGED]),
			"A: корінець відривається, сторінка ще та сама")
	_tick(sides, MenuInput.PRESS_FRAMES - 1, {me: {"down": true}})
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.menu.cursor == 1, "поки корінець відривається, курсор не рухається")
	_tick(sides)
	_check(me.menu.page == OnlineMenu.Page.WAITING and me.menu.pressed_item == -1, "за %d кадрів пункт спрацьовує" % MenuInput.PRESS_FRAMES)


## У журнал екрана й лобі не потрапляють повні SteamID і ніки.
func _test_log() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, me, OnlineMenu.Item.DECLINE)
	friend.lobby.invite(MY_ID)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_until(sides, func() -> bool: return not me.actions.is_empty())
	var text := "\n".join(me.log) + "\n" + "\n".join(friend.log)
	for fact: String in ["online screen: INVITED", "declined", "accepted", "online screen: CONNECTING", "online screen: FRIENDS",
			"invite sent", "lobby ready"]:
		_check(text.contains(fact), "у журналі є «%s»" % fact)
	for secret: String in [str(MY_ID), str(FRIEND_ID), "MyNickname", "FriendNickname", str(friend.lobby.lobby_id)]:
		_check(not text.contains(secret), "у журналі немає «%s»" % secret)


func _test_hub() -> void:
	var world := _world()
	var fake := FakeSteam.new(world, MY_ID, "MyNickname")
	var log: Array[String] = []
	var hub := SteamHub.new(fake, false)
	hub.log_sink = func(text: String) -> void: log.append(text)
	fake.init_status = 2
	_check(not hub.start(now) and not hub.available() and hub.unavailable_key() == SteamHub.NO_CLIENT_KEY,
			"клієнт Steam не запущено: онлайн недоступний, пояснення — «запустіть Steam»")
	_check(not hub.retry(now + SteamHub.RETRY_USEC - 1) and fake.init_calls == 1, "повторна спроба — не частіше ніж раз на кілька секунд")
	# Паузи між спробами наростають: 5, 10, 20, далі по 30 с
	var at := now
	var calls := 1
	for pause_sec: int in [5, 10, 20, 30, 30]:
		at += pause_sec * 1_000_000
		_check(not hub.retry(at - 1) and fake.init_calls == calls, "за мить до %d-ї секунди паузи Steam не чіпаємо" % pause_sec)
		calls += 1
		_check(not hub.retry(at) and fake.init_calls == calls, "спроба %d — після паузи %d с" % [calls, pause_sec])
	_check(_same(SteamHub.RETRY_STEPS_USEC, [5_000_000, 10_000_000, 20_000_000, 30_000_000]), "паузи: 5 → 10 → 20 → 30 с, стеля 30")
	fake.init_status = 0
	at += 30_000_000
	_check(hub.retry(at) and hub.available() and hub.unavailable_key() == "" and fake.init_calls == calls + 1,
			"Steam запустили: наступна спроба вдалась, онлайн доступний")
	_check(not hub.retry(at + 120_000_000) and fake.init_calls == calls + 1, "далі Steam не чіпаємо")
	if not SteamService.plugin_present():
		var bare := SteamHub.new(null, false)
		_check(not bare.start(now) and bare.unavailable_key() == SteamHub.NO_PLUGIN_KEY and not bare.retry(now + SteamHub.RETRY_USEC * 2),
				"збірка без плагіна: онлайн недоступний, повторів немає")
		bare.shutdown()
	# Гра через лобі застосунку: кінець гри закриває лобі
	var friend := Player.new(world, FRIEND_ID, "FriendNickname")
	fake.friend_ids = [FRIEND_ID]
	friend.fake.friend_ids = [MY_ID]
	var menu := OnlineMenu.new(hub.lobby)
	menu.press_frames = 0
	menu.invite_guard = 0
	menu.open()
	hub.lobby.host(now)
	var action := "none"
	for t in 600:
		now += TICK_USEC
		hub.update(now)
		friend.lobby.update(now)
		if hub.lobby.state == SteamLobby.State.WAITING_FRIEND and hub.lobby.invite_state(FRIEND_ID) == SteamLobby.Invite.NONE:
			hub.lobby.invite(FRIEND_ID)
		if friend.lobby.state == SteamLobby.State.IDLE and not friend.lobby.pending_invite.is_empty():
			friend.lobby.accept_invite()
		action = menu.update({}, {}, now).type
		if action == "start":
			break
	_check(action == "start" and hub.lobby.state == SteamLobby.State.READY, "лобі застосунку дійшло до гри")
	hub.game_started()
	var lobby_id := hub.lobby.lobby_id
	hub.game_ended(NetSession.End.PARTNER_QUIT)
	_check(hub.lobby.state == SteamLobby.State.IDLE and hub.lobby.lobby_id == 0 and hub.lobby.transport == null
			and not (world.lobbies[lobby_id].members as Array).has(MY_ID), "кінець гри: лобі покинуто, транспорт закрито")
	hub.game_ended()
	menu.open({}, {}, "partner left")
	_check(menu.update({}, {}, now).type == "none" and menu.page == OnlineMenu.Page.ROOT and menu.notice == "partner left",
			"екран після гри — корінь із причиною, готовий до нової спроби")
	hub.shutdown()
	hub.shutdown()
	_check(fake.shutdown_calls == 1 and not hub.available() and not hub.start(now), "завершення роботи зі Steam — рівно раз, далі Steam не піднімаємо")
	var text := "\n".join(log)
	for fact: String in ["steam player path start", "steam unavailable", "steam ok", "steam callback lobby_created",
			"lobby: WAITING_FRIEND", "game session starts: host", "game session ended: PARTNER_QUIT", "steam player path end"]:
		_check(text.contains(fact), "у журналі шляху гравця є «%s»" % fact)
	for secret: String in [str(MY_ID), str(FRIEND_ID), "MyNickname", "FriendNickname", str(lobby_id)]:
		_check(not text.contains(secret), "у журналі шляху гравця немає «%s»" % secret)


## Я з двома друзями в мережі: [я, друг, третій].
func _trio() -> Array[Player]:
	var world := _world()
	var me := Player.new(world, MY_ID, "MyNickname")
	var friend := Player.new(world, FRIEND_ID, "FriendNickname")
	var third := Player.new(world, THIRD_ID, "ThirdNickname")
	me.fake.friend_ids = [FRIEND_ID, THIRD_ID]
	friend.fake.friend_ids = [MY_ID]
	third.fake.friend_ids = [MY_ID]
	return [me, friend, third]


## Показане запрошення замінило запрошення іншого друга: захист від випадкового натискання починається заново,
## відкладене натискання скасовано, «Прийняти» приймає те, що на екрані.
func _test_invite_replaced() -> void:
	var sides := _trio()
	var me := sides[0]
	var friend := sides[1]
	var third := sides[2]
	me.menu.invite_guard = OnlineMenu.INVITE_GUARD
	_host_to_friends(sides, friend)
	_host_to_friends(sides, third)
	friend.lobby.invite(MY_ID)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_tick(sides, OnlineMenu.INVITE_GUARD + 2)
	_check(me.menu.inviter_name() == "FriendNickname", "показано запрошення першого друга")
	# Друге запрошення приходить у той самий кадр, коли гравець тисне «Прийняти»
	me.fake.simulate_lobby_invite(THIRD_ID, third.lobby.lobby_id, FakeSteam.APP_ID)
	_tap(sides, me, "confirm")
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.fake.join_calls == 0 and me.menu.inviter_name() == "ThirdNickname",
			"запрошення замінили під пальцем: A нічого не приймає, на екрані новий нік")
	_tap(sides, me, "back")
	me.menu.pointer_hover(0)
	me.menu.pointer_click(0)
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.fake.join_calls == 0 and not me.lobby.pending_invite.is_empty(),
			"і B та клік одразу після заміни теж не діють: захист почався заново")
	# Натискання, що вже «відриває корінець», заміна скасовує
	_tick(sides, OnlineMenu.INVITE_GUARD + 2)
	me.menu.press_frames = MenuInput.PRESS_FRAMES
	me.menu.pointer_hover(0)
	_tick(sides, 1, {me: {"confirm": true}})
	_check(me.menu.pressed_item == 0, "A на «Прийняти»: корінець відривається")
	me.fake.simulate_lobby_invite(FRIEND_ID, friend.lobby.lobby_id, FakeSteam.APP_ID)
	_tick(sides, MenuInput.PRESS_FRAMES + 2)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.fake.join_calls == 0 and me.menu.pressed_item == -1
			and me.menu.inviter_name() == "FriendNickname", "заміна під час відриву корінця: натискання скасовано")
	me.menu.press_frames = 0
	_tick(sides, OnlineMenu.INVITE_GUARD + 2)
	_tap(sides, me, "confirm")
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and me.lobby.target_lobby() == friend.lobby.lobby_id,
			"за пів секунди «Прийняти» приймає саме показане запрошення")
	var text := "\n".join(me.log)
	_check(text.contains("invite replaced"), "заміна запрошення є в журналі")


## Запрошення стороннього не стирає запрошення друга; dev-шлях (без екрана) запрошення не фільтрує.
func _test_stranger_keeps_friend_invite() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	me.fake.simulate_lobby_invite(STRANGER_ID, 424242, FakeSteam.APP_ID)
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and int(me.lobby.pending_invite.friend_id) == FRIEND_ID
			and int(me.lobby.pending_invite.lobby_id) == friend.lobby.lobby_id and me.menu.inviter_name() == "FriendNickname",
			"сторонній запросив поверх запрошення друга: запрошення друга на місці")
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_check(me.lobby.target_lobby() == friend.lobby.lobby_id, "і «Прийняти» веде в лобі друга")
	_check("\n".join(me.log).contains("ignored: not a friend"), "відкинуте запрошення стороннього є в журналі")
	# Лобі без екрана «Грати онлайн» (dev-прапорці): як і раніше запам'ятовує будь-яке запрошення
	var world := _world()
	var fake := FakeSteam.new(world, MY_ID, "MyNickname")
	var service := SteamService.new()
	service.start(SteamService.TEST_APP_ID, fake)
	var bare := SteamLobby.new(service)
	bare.backend = fake
	fake.simulate_lobby_invite(STRANGER_ID, 424242, FakeSteam.APP_ID)
	bare.update(now)
	_check(not bare.friends_only_invites and int(bare.pending_invite.get("friend_id", 0)) == STRANGER_ID,
			"лобі dev-шляху запрошення не фільтрує")
	bare.detach()
	service.shutdown()


## «Скасувати», натиснуте до того, як лобі стало готовим, важливіше за старт гри.
func _test_cancel_beats_ready() -> void:
	# Квиток «Скасувати» ще відриває корінець, а лобі вже готове
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and me.lobby.state != SteamLobby.State.READY, "входимо в лобі друга")
	me.menu.press_frames = 100000 # корінець «відривається» довше, ніж триває з'єднання
	_tick(sides, 1, {me: {"confirm": true}})
	_check(me.menu.pressed_item == 0, "A на «Скасувати»: натискання відкладене")
	var saw_ready := false
	for t in 600:
		now += TICK_USEC
		for p: Player in sides:
			p.lobby.update(now)
		saw_ready = saw_ready or me.lobby.state == SteamLobby.State.READY
		for p: Player in sides:
			var action := p.menu.update({}, {}, now)
			if action.type != "none":
				p.actions.append(action.type)
		if saw_ready:
			break
	_check(saw_ready and me.actions.is_empty() and me.lobby.state == SteamLobby.State.IDLE and me.menu.page == OnlineMenu.Page.ROOT,
			"лобі стало готовим під час відриву корінця «Скасувати»: гра не стартує, лобі покинуто")
	_check("\n".join(me.log).contains("player cancelled"), "скасування перед стартом є в журналі")
	# B у той самий кадр, коли лобі стало готовим
	sides = _pair()
	me = sides[0]
	friend = sides[1]
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	saw_ready = false
	for t in 600:
		now += TICK_USEC
		for p: Player in sides:
			p.lobby.update(now)
		saw_ready = me.lobby.state == SteamLobby.State.READY
		var mine := me.menu.update({"back": true} if saw_ready else {}, {}, now)
		if mine.type != "none":
			me.actions.append(mine.type)
		friend.menu.update({}, {}, now)
		if saw_ready:
			break
	_check(saw_ready and me.actions.is_empty() and me.lobby.state == SteamLobby.State.IDLE and me.menu.page == OnlineMenu.Page.ROOT,
			"B у кадр готовності лобі: гра не стартує")


## Причина кінця минулої гри не зникає через запрошення: видна на «Запрошенні» й після «Відхилити»; зникає, коли
## гравець почав нове.
func _test_notice_survives_invite() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	_tap(sides, friend, "confirm")
	_tick(sides, 3)
	me.menu.open({}, {}, "partner left") # гра скінчилась, а запрошення вже чекає
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.INVITED and me.menu.notice == "partner left", "запрошення поверх причини: причина ціла")
	_choose(sides, me, OnlineMenu.Item.DECLINE)
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.menu.notice == "partner left", "«Відхилити»: на корені причина досі видна")
	friend.lobby.invite(MY_ID)
	_until(sides, func() -> bool: return me.menu.page == OnlineMenu.Page.INVITED)
	_choose(sides, me, OnlineMenu.Item.ACCEPT)
	_check(me.menu.page == OnlineMenu.Page.CONNECTING and me.menu.notice == "", "«Прийняти» — нова дія: причини вже немає")
	me.menu.open({}, {}, "partner left")
	me.lobby.cancel()
	_tick(sides, 2)
	_choose(sides, me, OnlineMenu.Item.INVITE_FRIEND)
	_check(me.menu.notice == "", "створив лобі — причини немає")
	me.menu.open({}, {}, "partner left")
	me.menu.close()
	_check(me.menu.notice == "", "вийшов у головне меню — причини немає")


## A на вже запрошеному другові не шле запрошення знову раніше ніж за REINVITE_USEC.
func _test_reinvite_pause() -> void:
	var sides := _pair()
	var me := sides[0]
	_host_to_friends(sides, me)
	_tap(sides, me, "confirm")
	_check(me.fake.invites_sent.size() == 1 and me.menu.invited_id == FRIEND_ID, "A на другові — запрошення")
	_tap(sides, me, "confirm")
	_tap(sides, me, "confirm")
	_check(me.fake.invites_sent.size() == 1 and me.menu.status().key == "menu.online.status.waiting_for",
			"ще два A поспіль: запрошення не дублюється, статус «Чекаємо на…»")
	now += OnlineMenu.REINVITE_USEC
	_tap(sides, me, "confirm")
	_check(me.fake.invites_sent.size() == 2, "за кілька секунд нагадати можна")


## Клік мишею прив'язаний до друга, а не до рядка: список змінився до наступного кадру — запрошення не йде іншому.
func _test_click_follows_friend() -> void:
	var sides := _trio()
	var me := sides[0]
	var friend := sides[1]
	var third := sides[2]
	_host_to_friends(sides, me)
	_until(sides, func() -> bool: return me.menu.friends.size() == 2)
	var first := int(me.menu.friends[0].id)
	var second := int(me.menu.friends[1].id)
	# Клік по другому; у ту ж мить перший виходить із мережі — другий стає першим рядком
	me.menu.pointer_hover(1)
	me.menu.pointer_click(1)
	(friend if first == FRIEND_ID else third).fake.set_persona_state(0)
	_tick(sides, 3)
	_check(me.menu.friends.size() == 1 and me.fake.invites_sent.size() == 1 and int(me.fake.invites_sent[0][1]) == second,
			"список зсунувся — запрошення пішло тому, по кому клікнули")
	# Клік по другові, який зник зі списку до наступного кадру, нікого не запрошує
	(friend if first == FRIEND_ID else third).fake.set_persona_state(1)
	_until(sides, func() -> bool: return me.menu.friends.size() == 2)
	var gone_index := 0 if int(me.menu.friends[0].id) == first else 1
	me.menu.pointer_hover(gone_index)
	me.menu.pointer_click(gone_index)
	(friend if first == FRIEND_ID else third).fake.set_persona_state(0)
	_tick(sides, 3)
	_check(me.menu.friends.size() == 1 and me.fake.invites_sent.size() == 1, "друг зник зі списку — клік по ньому нікого не запрошує")


## Запрошення, старше за INVITE_TTL_USEC, не просить уваги й мовчки відкидається.
func _test_invite_expires() -> void:
	var sides := _pair()
	var me := sides[0]
	var friend := sides[1]
	_host_to_friends(sides, friend)
	me.menu.close() # гравець у головному меню чи в грі: екран не показано, іде лише крок лобі
	friend.lobby.invite(MY_ID)
	now += TICK_USEC
	me.lobby.update(now)
	_check(not me.lobby.pending_invite.is_empty() and int(me.lobby.pending_invite.at_usec) == now, "запрошення має час появи")
	_check(me.menu.wants_attention(now + OnlineMenu.INVITE_TTL_USEC), "свіже запрошення (рівно 5 хв) ще просить уваги")
	_check(not me.menu.wants_attention(now + OnlineMenu.INVITE_TTL_USEC + 1) and me.lobby.pending_invite.is_empty(),
			"старіше за 5 хв — не просить, відкинуто")
	_check("\n".join(me.log).contains("expired"), "прострочене запрошення є в журналі")
	# Те саме на показаному екрані: прострочене запрошення не перекидає на «Запрошення»
	friend.lobby.invite(MY_ID)
	now += TICK_USEC
	me.lobby.update(now)
	now += OnlineMenu.INVITE_TTL_USEC + 1
	me.menu.open()
	_tick(sides, 3)
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.lobby.pending_invite.is_empty(), "екран відкрили пізно: старе запрошення не показано")


## Помилка лобі, що сталася, поки екран не показано (прийняли в клієнті Steam, вхід не вдався), — причина на корені.
func _test_missed_error() -> void:
	var sides := _pair()
	var me := sides[0]
	me.menu.close()
	me.fake.simulate_invite_accepted(424242, FRIEND_ID) # лобі вже не існує
	for t in 600:
		now += TICK_USEC
		me.lobby.update(now)
		if me.lobby.error != SteamLobby.Fail.NONE and me.lobby.state == SteamLobby.State.IDLE:
			break
	var fail := me.lobby.error
	_check(fail != SteamLobby.Fail.NONE and me.menu.page != OnlineMenu.Page.ERROR, "вхід провалився поза екраном (%s)" % SteamLobby.Fail.keys()[fail])
	me.menu.open()
	_tick(sides, 2)
	var key: String = SteamOnline.ERROR_KEYS[fail]
	_check(me.menu.page == OnlineMenu.Page.ROOT and me.menu.notice_key == key and me.menu.status().key == key,
			"екран відкрили: помилка — причиною на корені")
	_choose(sides, me, OnlineMenu.Item.WAIT_INVITE)
	_tap(sides, me, "back")
	_check(me.menu.notice_key == "" and me.menu.status().key == "", "почав нове — причини немає")
	me.menu.open()
	_check(me.menu.notice_key == "", "і вдруге вона не з'являється")
	# Причина від гри важливіша за пропущену помилку
	me.menu.close()
	me.fake.simulate_invite_accepted(424242, FRIEND_ID)
	for t in 600:
		now += TICK_USEC
		me.lobby.update(now)
		if me.lobby.state == SteamLobby.State.IDLE and t > 5:
			break
	me.menu.open({}, {}, "partner left")
	_check(me.menu.notice == "partner left" and me.menu.notice_key == "" and me.menu.status().key == "",
			"є причина від гри — показуємо її")
