extends SceneTree
## SteamLobby і SteamOnline (P8 крок 3) без Steam: гравці в підставному tests/fake_steam.gd зі спільним світом.
## Перевіряє: шлях хоста (створити лобі → чекати друга → з'єднання → READY) і гостя (запрошення зі списку друзів,
## прийняте в клієнті Steam запрошення, вхід за номером лобі); затримку встановлення сесії; помилки — Steam
## недоступний, лобі не створилось, лобі зникло / повне / чуже / з іншою версією протоколу, друг не прийняв, напарник
## вийшов до старту, тайм-аут з'єднання; скасування на кожному стані й запізнілі відповіді Steam; запити сесії від
## чужих і від колишнього напарника; список друзів і стан запрошення; гру ще раз після кінця; водія CLI SteamOnline
## (статуси, запрошення за початком ніка, «+connect_lobby», журнал без повних SteamID і ніків).
## Часу рушія немає: годинник змодельований, тік — виклик update().
## Запуск: godot --headless --path . --script res://tests/test_steam_lobby.gd

const FakeSteam := preload("res://tests/fake_steam.gd")

const HOST_ID := 76561198000001234
const GUEST_ID := 76561198000005678
const THIRD_ID := 76561198000009999
const OFFLINE_ID := 76561198000004321
const GODOT := "4.7.2.stable.official.test"
const DATA := 0x1234_5678_9abc
## Тік 60 Гц у мікросекундах.
const TICK_USEC := 16667
const LOCALES: Array[String] = ["uk", "en"]

var failures := 0
var now := 0
## Усі світи тесту: наприкінці їх чистимо, бо світ і підставні гравці тримають одне одного.
var worlds: Array[Dictionary] = []


## Гравець: підставний Steam, сервіс, лобі й журнал подій лобі.
class Gamer:
	extends RefCounted
	var fake: RefCounted
	var service := SteamService.new()
	var lobby: SteamLobby
	var states: Array[int] = []
	var fails: Array[int] = []
	var invites: Array = []
	var log: Array[String] = []

	## with_lobby = false — лише Steam без лобі: для водія SteamOnline (у нього своє лобі; два лобі на одному
	## сервісі заважали б одне одному) і для чужого гравця.
	func _init(world: Dictionary, id: int, persona: String, with_lobby: bool = true) -> void:
		fake = FakeSteam.new(world, id, persona)
		service.start(SteamService.TEST_APP_ID, fake)
		if not with_lobby:
			return
		lobby = SteamLobby.new(service)
		lobby.backend = fake
		# Методи, а не лямбди: лямбда тримала б посилання на цей об'єкт і утворила б цикл із лобі
		lobby.log_sink = add_log
		lobby.state_changed.connect(_on_state)
		lobby.failed.connect(_on_failed)
		lobby.invite_received.connect(_on_invite)

	func add_log(text: String) -> void:
		log.append(text)

	func _on_state(value: int) -> void:
		states.append(value)

	func _on_failed(value: int) -> void:
		fails.append(value)

	func _on_invite(friend: int, target: int) -> void:
		invites.append([friend, target])


func _init() -> void:
	_test_host_and_guest()
	_test_session_delay()
	_test_steam_unavailable()
	_test_create_failures()
	_test_join_failures()
	_test_partner_left()
	_test_connect_timeout()
	_test_friend_never_joins()
	_test_cancel_everywhere()
	_test_strangers()
	_test_friends_list()
	_test_online_host_and_guest()
	_test_online_rematch_while_guest_busy()
	_test_online_version_mismatch()
	_test_online_auto_accept_rules()
	_test_online_host_retry()
	_test_online_invite_search()
	_test_online_errors_and_keys()
	_test_diag_log()
	_test_cli()
	_test_plugin_names()
	for world in worlds:
		FakeSteam.dispose_world(world)
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)


func _world() -> Dictionary:
	var world := {}
	worlds.append(world)
	return world


## Хост і гість, друзі одне одному.
func _sides(with_lobby: bool = true) -> Array[Gamer]:
	var world := _world()
	var host := Gamer.new(world, HOST_ID, "HostPlayer", with_lobby)
	var guest := Gamer.new(world, GUEST_ID, "GuestPlayer", with_lobby)
	host.fake.friend_ids = [GUEST_ID]
	guest.fake.friend_ids = [HOST_ID]
	return [host, guest]


func _tick(sides: Array, ticks: int = 1) -> void:
	for _t in ticks:
		now += TICK_USEC
		for side: Gamer in sides:
			side.lobby.update(now)


## Тіки, доки cond не стане true (не більше limit). Повертає, скільки минуло.
func _until(sides: Array, cond: Callable, limit: int = 600) -> int:
	for t in limit:
		if cond.call():
			return t
		_tick(sides)
	return limit


func _ready_both(sides: Array) -> bool:
	var both := func() -> bool:
		return (sides[0] as Gamer).lobby.state == SteamLobby.State.READY and (sides[1] as Gamer).lobby.state == SteamLobby.State.READY
	_until(sides, both)
	return both.call()


## Хост створив лобі й чекає друга.
func _hosting(sides: Array) -> int:
	var host: Gamer = sides[0]
	host.lobby.host(now)
	_tick(sides)
	return host.lobby.lobby_id


func _lobby_exists(side: Gamer, lobby_id: int) -> bool:
	return (side.fake._world.lobbies as Dictionary).has(lobby_id)


# --- Основний шлях ---

func _test_host_and_guest() -> void:
	var sides := _sides()
	var host: Gamer = sides[0]
	var guest: Gamer = sides[1]
	_check(host.lobby.state == SteamLobby.State.IDLE and not host.lobby.invite(GUEST_ID), "без лобі запросити не можна")
	_check(host.lobby.host(now) and host.lobby.state == SteamLobby.State.CREATING and host.states.is_empty() == false,
			"хост: host() → CREATING")
	_check(not host.lobby.host(now) and host.fake.create_calls == 1, "другий host() поки є лобі — відмова, друге лобі не створюється")
	_tick(sides)
	var first := host.lobby.lobby_id
	_check(host.lobby.state == SteamLobby.State.WAITING_FRIEND and first != 0 and host.lobby.is_host,
			"лобі створене: WAITING_FRIEND")
	_check(host.service.lobby_data(first, SteamLobby.TAG_KEY) == SteamLobby.TAG
			and host.service.lobby_data(first, SteamLobby.PROTOCOL_KEY) == str(NetProtocol.PROTOCOL_VERSION),
			"у метаданих лобі — мітка гри й версія протоколу")
	# Запрошення зі списку друзів, без оверлея
	_check(host.lobby.invite(GUEST_ID) and host.fake.invites_sent == [[first, GUEST_ID]]
			and host.lobby.invite_state(GUEST_ID) == SteamLobby.Invite.SENT, "запрошення другові надіслано")
	_tick(sides)
	_check(guest.invites == [[HOST_ID, first]] and guest.lobby.pending_invite.lobby_id == first
			and guest.lobby.state == SteamLobby.State.IDLE, "гість бачить запрошення й сам вирішує, чи приймати")
	_check(guest.lobby.accept_invite() and guest.lobby.state == SteamLobby.State.JOINING, "гість прийняв: JOINING")
	_check(_ready_both(sides), "обидва дійшли до READY")
	_check(host.states == ([SteamLobby.State.CREATING, SteamLobby.State.WAITING_FRIEND, SteamLobby.State.CONNECTING,
			SteamLobby.State.READY] as Array[int]), "стани хоста: CREATING → WAITING_FRIEND → CONNECTING → READY")
	_check(guest.states == ([SteamLobby.State.JOINING, SteamLobby.State.CONNECTING, SteamLobby.State.READY] as Array[int]),
			"стани гостя: JOINING → CONNECTING → READY")
	_check(host.lobby.is_host and not guest.lobby.is_host and host.lobby.partner_id == GUEST_ID
			and guest.lobby.partner_id == HOST_ID, "хост — власник лобі; напарники знають одне одного")
	_check(host.lobby.transport.is_peer_connected() and guest.lobby.transport.is_peer_connected()
			and host.lobby.invite_state(GUEST_ID) == SteamLobby.Invite.JOINED and host.fails.is_empty()
			and guest.fails.is_empty(), "транспорти з'єднані, запрошення позначене «друг зайшов»")
	# Далі сесію веде NetSession: рукостискання поверх транспортів лобі
	var host_session := NetSession.new(host.lobby.transport, true, GODOT, DATA, 0, NetSession.AUTO_INPUT_DELAY)
	var guest_session := NetSession.new(guest.lobby.transport, false, GODOT, DATA, 0, NetSession.AUTO_INPUT_DELAY)
	host_session.start(now)
	guest_session.start(now)
	for _t in 30:
		_tick(sides)
		host_session.update(now)
		guest_session.update(now)
	_check(host_session.state == NetSession.State.ROLES and guest_session.state == NetSession.State.ROLES,
			"NetSession поверх транспортів лобі пройшла рукостискання")
	# Вихід напарника з лобі під час гри лобі не рве: це справа NetSession
	guest_session.close()
	for _t in 10:
		_tick(sides)
		host_session.update(now)
	_check(host_session.end_reason == NetSession.End.PARTNER_QUIT and host.lobby.state == SteamLobby.State.READY,
			"кінець гри лобі сам не помічає: чекає finish()")
	host.lobby.finish()
	guest.lobby.finish()
	_tick(sides, SteamService.CLOSE_LINGER_POLLS + 2)
	_check(host.lobby.state == SteamLobby.State.IDLE and guest.lobby.state == SteamLobby.State.IDLE
			and host.lobby.error == SteamLobby.Fail.NONE and host.lobby.lobby_id == 0 and host.lobby.transport == null
			and not _lobby_exists(host, first), "після гри обидва вийшли з лобі, лобі зникло")
	_check(host.fake.closed_sessions.has(GUEST_ID) and guest.fake.closed_sessions.has(HOST_ID), "сесії Steam закриті")
	# Колишній напарник ще щось шле: запит сесії відхиляємо й закриваємо
	var closed_before: int = host.fake.closed_sessions.size()
	guest.service.send(HOST_ID, PackedByteArray([1]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	_tick(sides)
	_check(host.lobby.ignored_requests == 1 and host.fake.closed_sessions.size() == closed_before + 1
			and host.service.receive(SteamTransport.CHANNEL_CONTROL, 8).is_empty(),
			"запит сесії від колишнього напарника після виходу з лобі відхилено й закрито")
	# Гра ще раз: нове лобі, гість приймає запрошення в клієнті Steam (join_requested)
	_check(host.lobby.host(now), "після кінця гри лобі можна створити знову")
	_tick(sides)
	var second := host.lobby.lobby_id
	_check(second != 0 and second != first and host.lobby.invite_state(GUEST_ID) == SteamLobby.Invite.NONE,
			"нове лобі — новий номер, запрошення скинуті")
	guest.fake.simulate_invite_accepted(second, HOST_ID)
	_check(_ready_both(sides) and host.lobby.transport.is_peer_connected() and guest.lobby.transport.is_peer_connected(),
			"друга гра: прийняте в Steam запрошення доводить обох до READY")
	host.lobby.transport.send(PackedByteArray([5]), true)
	_tick(sides)
	_check(guest.lobby.transport.poll() == ([PackedByteArray([5])] as Array[PackedByteArray]), "нова сесія передає пакети")
	_check(_no_private(host.log + guest.log, sides), "журнал лобі без повних SteamID і ніків")


## Сесія Steam встановлюється не одразу: лобі чекає в CONNECTING, а не вважає напарника готовим.
func _test_session_delay() -> void:
	var sides := _sides()
	for side: Gamer in sides:
		side.fake.session_delay_runs = 150
	var lobby_id := _hosting(sides)
	sides[1].lobby.join(lobby_id, now) # вхід за номером лобі («+connect_lobby»)
	_tick(sides, 120)
	_check(sides[0].lobby.state == SteamLobby.State.CONNECTING and sides[1].lobby.state == SteamLobby.State.CONNECTING
			and not sides[0].lobby.transport.is_peer_connected(), "поки сесія встановлюється — CONNECTING")
	_check(_ready_both(sides), "сесія встановилась — READY на обох")


# --- Помилки ---

func _test_steam_unavailable() -> void:
	var world := _world()
	var fake := FakeSteam.new(world, HOST_ID, "host")
	fake.init_status = 2
	var service := SteamService.new()
	var lobby := SteamLobby.new(service)
	lobby.backend = fake
	var fails: Array[int] = []
	lobby.failed.connect(func(e: int) -> void: fails.append(e))
	_check(not lobby.host(now) and lobby.state == SteamLobby.State.IDLE and lobby.error == SteamLobby.Fail.NO_CLIENT
			and fails == ([SteamLobby.Fail.NO_CLIENT] as Array[int]), "клієнт Steam не запущено: NO_CLIENT")
	_check(not lobby.join(123, now) and lobby.error == SteamLobby.Fail.NO_CLIENT and fake.create_calls == 0
			and fake.join_calls == 0, "без Steam у лобі не входимо й не створюємо")
	lobby.update(now)
	lobby.cancel()
	_check(lobby.error == SteamLobby.Fail.NONE and lobby.friends().is_empty() and not lobby.open_invite_overlay(),
			"без Steam решта методів безпечно мовчить")
	fake.init_status = 0
	_check(lobby.host(now) and service.active, "Steam з'явився — наступна спроба вдається")
	if not SteamService.plugin_present():
		# Перевіряється лише у збірці без плагіна (з плагіном start() без підставного об'єкта підняв би справжній Steam)
		var bare := SteamLobby.new(SteamService.new())
		_check(not bare.host(now) and bare.error == SteamLobby.Fail.NO_PLUGIN, "плагіна немає: NO_PLUGIN")


func _test_create_failures() -> void:
	var sides := _sides()
	var host: Gamer = sides[0]
	host.fake.create_result = 2
	host.lobby.host(now)
	_tick(sides)
	_check(host.lobby.state == SteamLobby.State.IDLE and host.lobby.error == SteamLobby.Fail.CREATE_FAILED
			and host.fails == ([SteamLobby.Fail.CREATE_FAILED] as Array[int]), "Steam відмовив у створенні лобі: CREATE_FAILED")
	host.fake.create_result = 1
	host.fake.create_silent = true
	host.fails.clear()
	_check(host.lobby.host(now) and host.lobby.error == SteamLobby.Fail.NONE, "нова спроба скидає помилку")
	_tick(sides, SteamLobby.REQUEST_TIMEOUT_USEC / TICK_USEC - 5)
	_check(host.lobby.state == SteamLobby.State.CREATING, "чекаємо відповіді Steam")
	_tick(sides, 10)
	_check(host.lobby.state == SteamLobby.State.IDLE and host.fails == ([SteamLobby.Fail.CREATE_FAILED] as Array[int]),
			"Steam мовчить довше REQUEST_TIMEOUT_USEC: CREATE_FAILED")


func _test_join_failures() -> void:
	var sides := _sides()
	var host: Gamer = sides[0]
	var guest: Gamer = sides[1]
	var third := Gamer.new(host.fake._world, THIRD_ID, "ThirdPlayer")
	# Лобі зникло
	guest.lobby.join(555, now)
	_tick(sides)
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.error == SteamLobby.Fail.LOBBY_GONE, "лобі не існує: LOBBY_GONE")
	# Лобі повне
	var lobby_id := _hosting(sides)
	guest.lobby.join(lobby_id, now)
	_check(_ready_both(sides), "хост і гість у лобі")
	third.lobby.join(lobby_id, now)
	_tick([third])
	_check(third.lobby.state == SteamLobby.State.IDLE and third.lobby.error == SteamLobby.Fail.LOBBY_FULL, "третій: LOBBY_FULL")
	host.lobby.finish()
	guest.lobby.finish()
	# Чуже лобі: без нашої мітки (інша гра на тому самому AppID)
	var alien := Gamer.new(host.fake._world, OFFLINE_ID, "Alien", false)
	alien.service.create_lobby(2)
	alien.service.poll()
	var foreign: int = alien.fake._world.next_lobby - 1
	_check(alien.service.lobby_members(foreign) == ([OFFLINE_ID] as Array[int]), "чуже лобі існує")
	guest.lobby.join(foreign, now)
	_tick(sides)
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.error == SteamLobby.Fail.FOREIGN_LOBBY
			and alien.service.lobby_members(foreign) == ([OFFLINE_ID] as Array[int]) and guest.lobby.transport == null,
			"лобі без нашої мітки: FOREIGN_LOBBY, вийшли з нього, сесії не починали")
	# Наша мітка, але інша версія протоколу
	host.lobby.protocol_version = NetProtocol.PROTOCOL_VERSION + 1
	lobby_id = _hosting(sides)
	guest.lobby.join(lobby_id, now)
	_tick(sides, 5)
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.error == SteamLobby.Fail.VERSION_MISMATCH
			and host.service.lobby_members(lobby_id) == ([HOST_ID] as Array[int]),
			"інша версія протоколу в метаданих: VERSION_MISMATCH ще до рукостискання")
	_check(host.lobby.state == SteamLobby.State.WAITING_FRIEND and host.lobby.error == SteamLobby.Fail.PARTNER_LEFT,
			"хост після цього знову чекає друга")
	# Steam не відповідає на вхід
	guest.fake.join_silent = true
	guest.lobby.join(lobby_id, now)
	_tick(sides, SteamLobby.REQUEST_TIMEOUT_USEC / TICK_USEC + 5)
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.error == SteamLobby.Fail.JOIN_FAILED,
			"Steam мовчить на вхід: JOIN_FAILED")
	third.service.shutdown()
	alien.service.shutdown()


func _test_partner_left() -> void:
	# Гість вийшов, поки сесія встановлювалась: хост лишається в лобі й знову чекає
	var sides := _sides()
	var host: Gamer = sides[0]
	var guest: Gamer = sides[1]
	for side: Gamer in sides:
		side.fake.session_delay_runs = 100000
	var lobby_id := _hosting(sides)
	host.lobby.invite(GUEST_ID)
	guest.lobby.join(lobby_id, now)
	_tick(sides, 20)
	_check(host.lobby.state == SteamLobby.State.CONNECTING and guest.lobby.state == SteamLobby.State.CONNECTING, "обидва з'єднуються")
	guest.lobby.cancel()
	_tick(sides, 3)
	_check(host.lobby.state == SteamLobby.State.WAITING_FRIEND and host.lobby.error == SteamLobby.Fail.PARTNER_LEFT
			and host.fails == ([SteamLobby.Fail.PARTNER_LEFT] as Array[int]) and host.lobby.lobby_id == lobby_id
			and host.lobby.transport == null and host.lobby.partner_id == 0 and host.fake.closed_sessions.has(GUEST_ID)
			and host.lobby.invite_state(GUEST_ID) == SteamLobby.Invite.LEFT,
			"друг вийшов до старту: хост знову WAITING_FRIEND у тому самому лобі, сесію закрито, запрошення — «зайшов і вийшов»")
	for side: Gamer in sides:
		side.fake.session_delay_runs = 0
	guest.lobby.join(lobby_id, now)
	_check(_ready_both(sides) and host.lobby.error == SteamLobby.Fail.NONE, "друг зайшов знову — READY, помилку скинуто")
	host.lobby.finish()
	guest.lobby.finish()
	# Хост вийшов, поки сесія встановлювалась: гість повертається в IDLE з помилкою
	for side: Gamer in sides:
		side.fake.session_delay_runs = 100000
	lobby_id = _hosting(sides)
	guest.lobby.join(lobby_id, now)
	_tick(sides, 20)
	guest.fails.clear()
	host.lobby.cancel()
	_tick(sides, 3)
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.error == SteamLobby.Fail.PARTNER_LEFT
			and guest.fails == ([SteamLobby.Fail.PARTNER_LEFT] as Array[int]) and guest.lobby.lobby_id == 0
			and not _lobby_exists(guest, lobby_id), "хост вийшов до старту: гість — PARTNER_LEFT, лобі покинуто")


func _test_connect_timeout() -> void:
	# Хост чекає сесію, яка так і не встановлюється (гість завис)
	var sides := _sides()
	for side: Gamer in sides:
		side.fake.session_delay_runs = 100000000
	var lobby_id := _hosting(sides)
	sides[1].lobby.join(lobby_id, now)
	_tick(sides, 5)
	_check(sides[0].lobby.state == SteamLobby.State.CONNECTING and sides[1].lobby.state == SteamLobby.State.CONNECTING,
			"обидва з'єднуються")
	var host_only: Array = [sides[0]]
	_tick(host_only, SteamLobby.CONNECT_TIMEOUT_USEC / TICK_USEC - 10)
	_check(sides[0].lobby.state == SteamLobby.State.CONNECTING, "майже CONNECT_TIMEOUT_USEC: ще чекаємо сесію")
	_tick(host_only, 20)
	_check(sides[0].lobby.state == SteamLobby.State.IDLE and sides[0].lobby.error == SteamLobby.Fail.CONNECT_TIMEOUT
			and sides[0].fails == ([SteamLobby.Fail.CONNECT_TIMEOUT] as Array[int]) and sides[0].lobby.lobby_id == 0
			and sides[0].lobby.transport == null and sides[0].fake.closed_sessions.has(GUEST_ID),
			"хост: сесія не встановилась — CONNECT_TIMEOUT, лобі покинуто, сесію закрито")
	_tick(sides, 3)
	_check(sides[1].lobby.state == SteamLobby.State.IDLE and sides[1].lobby.error == SteamLobby.Fail.PARTNER_LEFT
			and not _lobby_exists(sides[0], lobby_id), "гість побачив, що хост вийшов; лобі зникло")
	# Те саме з боку гостя
	lobby_id = _hosting(sides)
	sides[1].lobby.join(lobby_id, now)
	_tick(sides, 5)
	sides[1].fails.clear()
	var guest_only: Array = [sides[1]]
	_tick(guest_only, SteamLobby.CONNECT_TIMEOUT_USEC / TICK_USEC + 10)
	_check(sides[1].lobby.state == SteamLobby.State.IDLE and sides[1].lobby.error == SteamLobby.Fail.CONNECT_TIMEOUT
			and sides[1].fails == ([SteamLobby.Fail.CONNECT_TIMEOUT] as Array[int]) and sides[1].lobby.lobby_id == 0
			and sides[1].fake.closed_sessions.has(HOST_ID), "гість: CONNECT_TIMEOUT, лобі покинуто")
	_tick(sides, 3)
	_check(sides[0].lobby.state == SteamLobby.State.WAITING_FRIEND and sides[0].lobby.lobby_id == lobby_id,
			"хост після цього знову чекає друга в тому самому лобі")


## Друг не прийняв запрошення: хост чекає скільки завгодно (тайм-ауту немає), запрошення лишається «надіслано».
func _test_friend_never_joins() -> void:
	var sides := _sides()
	var host: Gamer = sides[0]
	_hosting(sides)
	host.lobby.invite(GUEST_ID)
	_tick(sides, 60 * 90)
	_check(host.lobby.state == SteamLobby.State.WAITING_FRIEND and host.fails.is_empty()
			and host.lobby.invite_state(GUEST_ID) == SteamLobby.Invite.SENT and sides[1].lobby.state == SteamLobby.State.IDLE
			and not sides[1].lobby.pending_invite.is_empty(), "друг не прийняв: хост чекає, помилки немає")
	sides[1].lobby.decline_invite()
	_check(not sides[1].lobby.accept_invite(), "відхилене запрошення прийняти вже не можна")
	host.lobby.cancel()
	_check(host.lobby.state == SteamLobby.State.IDLE, "хост скасував очікування")


# --- Скасування ---

func _test_cancel_everywhere() -> void:
	# CREATING: лобі створиться вже після скасування — тихо покидаємо
	var sides := _sides()
	var host: Gamer = sides[0]
	var guest: Gamer = sides[1]
	host.lobby.host(now)
	host.lobby.cancel()
	_check(host.lobby.state == SteamLobby.State.IDLE and host.lobby.error == SteamLobby.Fail.NONE, "скасування в CREATING")
	_tick(sides)
	_check(host.lobby.state == SteamLobby.State.IDLE and host.lobby.lobby_id == 0
			and (host.fake._world.lobbies as Dictionary).is_empty(), "лобі, створене після скасування, покинуто")
	# WAITING_FRIEND
	var lobby_id := _hosting(sides)
	host.lobby.cancel()
	_check(host.lobby.state == SteamLobby.State.IDLE and not _lobby_exists(host, lobby_id), "скасування у WAITING_FRIEND: лобі зникло")
	# JOINING: вхід удасться вже після скасування — виходимо
	lobby_id = _hosting(sides)
	guest.lobby.join(lobby_id, now)
	guest.lobby.cancel()
	_tick(sides, 3)
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.lobby_id == 0
			and host.service.lobby_members(lobby_id) == ([HOST_ID] as Array[int]) and guest.lobby.transport == null,
			"скасування в JOINING: запізнілий вхід покинуто")
	_check(host.lobby.state == SteamLobby.State.WAITING_FRIEND, "хост далі чекає друга")
	# CONNECTING
	for side: Gamer in sides:
		side.fake.session_delay_runs = 100000
	guest.lobby.join(lobby_id, now)
	_tick(sides, 10)
	_check(guest.lobby.state == SteamLobby.State.CONNECTING, "гість з'єднується")
	guest.lobby.cancel()
	_check(guest.lobby.state == SteamLobby.State.IDLE and guest.lobby.transport == null
			and guest.fake.closed_sessions.has(HOST_ID) and host.service.lobby_members(lobby_id) == ([HOST_ID] as Array[int]),
			"скасування в CONNECTING: сесію закрито, з лобі вийшли")
	_tick(sides, 3)
	# READY
	for side: Gamer in sides:
		side.fake.session_delay_runs = 0
	guest.lobby.join(lobby_id, now)
	_check(_ready_both(sides), "READY")
	var transport := host.lobby.transport
	host.lobby.cancel()
	_check(host.lobby.state == SteamLobby.State.IDLE and not transport.is_peer_connected() and host.lobby.transport == null
			and not host.service.lobby_members(lobby_id).has(HOST_ID), "скасування в READY: транспорт закрито, з лобі вийшли")
	guest.lobby.cancel()
	_tick(sides, SteamService.CLOSE_LINGER_POLLS + 2)
	_check(host.fake.closed_sessions.has(GUEST_ID) and not _lobby_exists(host, lobby_id), "сесію Steam закрито, лобі зникло")
	# Після всіх скасувань усе працює знову
	host.fails.clear()
	lobby_id = _hosting(sides)
	guest.lobby.join(lobby_id, now)
	_check(_ready_both(sides) and host.fails.is_empty() and guest.fails.is_empty(), "після скасувань нова гра збирається без помилок")


# --- Чужі ---

func _test_strangers() -> void:
	var sides := _sides()
	var host: Gamer = sides[0]
	var guest: Gamer = sides[1]
	var third := Gamer.new(host.fake._world, THIRD_ID, "ThirdPlayer")
	var lobby_id := _hosting(sides)
	# Чужий стукає, поки хост чекає друга
	third.service.send(HOST_ID, PackedByteArray([1]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	_tick(sides)
	_check(host.lobby.ignored_requests == 1 and host.fake.closed_sessions == ([THIRD_ID] as Array[int])
			and host.lobby.state == SteamLobby.State.WAITING_FRIEND, "запит сесії від чужого відхилено й закрито")
	guest.lobby.join(lobby_id, now)
	_check(_ready_both(sides), "READY з напарником")
	third.service.send(HOST_ID, PackedByteArray([2]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	_tick(sides)
	_check(host.lobby.ignored_requests == 2 and host.lobby.transport.poll().is_empty()
			and host.lobby.transport.is_peer_connected(), "чужий під час гри: відхилено, напарника це не зачепило")
	# Запрошення деінде під час гри й запрошення з іншої гри
	third.lobby.host(now)
	_tick([third])
	var other := third.lobby.lobby_id
	guest.fake.simulate_invite_accepted(other, THIRD_ID)
	_tick(sides)
	_check(guest.lobby.state == SteamLobby.State.READY and guest.lobby.lobby_id == lobby_id, "прийняте запрошення під час гри не викидає з неї")
	guest.invites.clear()
	guest.fake.simulate_lobby_invite(THIRD_ID, other, 730)
	_tick(sides)
	_check(guest.invites.is_empty() and guest.lobby.pending_invite.is_empty(), "запрошення з іншої гри ігноруємо")
	# Гість приймає запрошення в інше лобі, поки сам чекає: покидає спробу й іде туди, куди покликали
	host.lobby.finish()
	guest.lobby.finish()
	lobby_id = _hosting(sides)
	guest.lobby.join(other, now)
	guest.fake.simulate_invite_accepted(lobby_id, HOST_ID)
	_tick(sides + [third], 30)
	_check(guest.lobby.lobby_id == lobby_id and guest.lobby.state == SteamLobby.State.READY
			and third.service.lobby_members(other) == ([THIRD_ID] as Array[int]),
			"нове прийняте запрошення замінює попередню спробу: старе лобі покинуто")
	third.lobby.cancel()
	# Гість ще входить у лобі, а хтось уже стукає: рішення відкладаємо до кінця входу
	host.lobby.finish()
	guest.lobby.finish()
	_tick(sides + [third], SteamService.CLOSE_LINGER_POLLS + 2)
	lobby_id = _hosting(sides)
	guest.fake.join_silent = true
	guest.lobby.join(lobby_id, now)
	guest.fake.closed_sessions.clear()
	var ignored := guest.lobby.ignored_requests
	host.service.send(GUEST_ID, PackedByteArray([1]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	third.service.send(GUEST_ID, PackedByteArray([1]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	_tick([guest])
	_check(guest.lobby.state == SteamLobby.State.JOINING and guest.fake.closed_sessions.is_empty()
			and guest.lobby.ignored_requests == ignored, "поки входимо в лобі, запити сесії не приймаємо й не закриваємо")
	guest.fake.join_silent = false
	guest.fake.joinLobby(lobby_id) # Steam нарешті відповів на вхід
	_tick([guest])
	_check(guest.lobby.state != SteamLobby.State.JOINING and guest.fake.closed_sessions == ([THIRD_ID] as Array[int])
			and guest.lobby.ignored_requests == ignored + 1, "вхід завершено: запит власника лобі лишився, чужий закрито")
	_check(_ready_both(sides), "і сесія з власником лобі встановилась")
	host.lobby.finish()
	guest.lobby.finish()
	_tick(sides, SteamService.CLOSE_LINGER_POLLS + 2)
	guest.fake.join_silent = true
	guest.lobby.join(555, now)
	guest.fake.closed_sessions.clear()
	third.service.send(GUEST_ID, PackedByteArray([1]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	_tick([guest])
	guest.lobby.cancel()
	_check(guest.fake.closed_sessions == ([THIRD_ID] as Array[int]), "скасований вхід: відкладений запит закрито")
	third.service.shutdown()


# --- Друзі ---

func _test_friends_list() -> void:
	var sides := _sides()
	var host: Gamer = sides[0]
	var world: Dictionary = host.fake._world
	var playing := FakeSteam.new(world, THIRD_ID, "bravo")
	playing.game_played = {"id": SteamService.TEST_APP_ID, "lobby": 77}
	var offline := FakeSteam.new(world, OFFLINE_ID, "Alpha")
	offline.persona_state = 0
	var away := FakeSteam.new(world, 76561198000000007, "alice")
	away.persona_state = 3
	away.game_played = {"id": 730, "lobby": 0}
	host.fake.friend_ids = [OFFLINE_ID, GUEST_ID, 76561198000000007, THIRD_ID]
	var list := host.lobby.friends()
	var names: Array[String] = []
	for friend in list:
		names.append(String(friend.name))
	_check(names == (["bravo", "alice", "GuestPlayer", "Alpha"] as Array[String]),
			"друзі: онлайн спершу (хто в нашій грі — першим), далі за ніком, офлайн наприкінці (%s)" % str(names))
	_check(list[0].id == THIRD_ID and list[0].in_this_game and list[0].in_game and list[0].lobby_id == 77
			and list[1].online and list[1].in_game and not list[1].in_this_game and not list[2].in_game
			and not list[3].online and list[0].invite == SteamLobby.Invite.NONE, "поля друга: онлайн, у грі, у нашій грі, лобі")
	var changed: Array[int] = []
	host.service.friend_changed.connect(func(id: int) -> void: changed.append(id))
	offline.set_persona_state(1)
	_tick(sides)
	_check(changed == ([OFFLINE_ID] as Array[int]) and host.lobby.friends()[2].id == OFFLINE_ID,
			"друг зайшов у мережу: сигнал і нове місце в списку")
	_hosting(sides)
	host.fake.invite_refused = true
	_check(not host.lobby.invite(THIRD_ID) and host.lobby.invite_state(THIRD_ID) == SteamLobby.Invite.NONE,
			"Steam відмовив у запрошенні: стан не змінюється")
	host.fake.invite_refused = false
	_check(host.lobby.invite(THIRD_ID) and host.lobby.friends()[0].invite == SteamLobby.Invite.SENT, "стан запрошення видно в списку")
	_check(host.lobby.open_invite_overlay() and host.fake.invite_dialogs == ([host.lobby.lobby_id] as Array[int]),
			"оверлей увімкнено: діалог запрошення відкривається")
	host.fake.overlay = false
	_check(not host.lobby.open_invite_overlay() and host.fake.invite_dialogs.size() == 1, "без оверлея діалог не відкриваємо")
	# Зайшов не той, кого запрошували: напарник — той, хто в лобі
	sides[1].lobby.join(host.lobby.lobby_id, now)
	_check(_ready_both(sides) and host.lobby.invite_state(GUEST_ID) == SteamLobby.Invite.JOINED
			and host.lobby.invite_state(THIRD_ID) == SteamLobby.Invite.SENT, "стан «друг зайшов» — у того, хто справді в лобі")


# --- Водій CLI ---

## Водій SteamOnline одного гравця в тесті: журнал і все, що він просив показати гравцю.
class Rig:
	extends RefCounted
	var gamer: Gamer
	var online: SteamOnline
	var shown: Array[String] = []
	var sticky: Array[bool] = []

	func _init(gamer_value: Gamer, args: Array, os_args: Array = []) -> void:
		gamer = gamer_value
		online = SteamOnline.create(NetCli.parse(PackedStringArray(args)), PackedStringArray(os_args), gamer.service)
		online.log_sink = gamer.add_log

	func step(now_usec: int) -> void:
		online.update(now_usec)
		take()

	func take() -> void:
		var status := online.take_status()
		if not status.is_empty():
			shown.append(String(status.key))
			sticky.append(bool(status.sticky))


func _run(rigs: Array, ticks: int) -> void:
	for _t in ticks:
		now += TICK_USEC
		for rig: Rig in rigs:
			rig.step(now)


func _run_until(rigs: Array, cond: Callable, limit: int = 3000) -> bool:
	for _t in limit:
		if cond.call():
			return true
		_run(rigs, 1)
	return cond.call()


func _seconds(usec: int) -> int:
	return usec / TICK_USEC + 2


## Хост із --steam-invite і гість із --steam-join, друзі одне одному.
func _rigs(host_args: Array = ["--steam-host", "--steam-invite", "guest"], guest_args: Array = ["--steam-join"]) -> Array[Rig]:
	var sides := _sides(false)
	for side: Gamer in sides:
		side.fake.session_delay_runs = 10 # щоб стан CONNECTING тривав довше за тік і його статус було видно
	var rigs: Array[Rig] = [Rig.new(sides[0], host_args), Rig.new(sides[1], guest_args)]
	for rig in rigs:
		rig.online.begin(now)
		rig.take()
	return rigs


func _both_ready(rigs: Array) -> Callable:
	return func() -> bool: return (rigs[0] as Rig).online.ready() and (rigs[1] as Rig).online.ready()


func _test_online_host_and_guest() -> void:
	var rigs := _rigs()
	var host := rigs[0]
	var guest := rigs[1]
	_check(host.online.hosting and not guest.online.hosting and guest.online.lobby.auto_accept_invites
			and not host.online.lobby.auto_accept_invites, "водії хоста й гостя; сам приймає запрошення лише гість із --steam-join")
	_check(_run_until(rigs, _both_ready(rigs)) and host.online.is_host() and not guest.online.is_host(),
			"--steam-host --steam-invite і --steam-join: обидва готові до сесії")
	_check(host.gamer.fake.invites_sent.size() == 1 and host.gamer.fake.invites_sent[0][1] == GUEST_ID,
			"запрошено друга онлайн, чий нік починається із заданого тексту, — рівно раз")
	_check(host.shown == (["hud.net.steam.status.creating", "hud.net.steam.status.waiting_friend",
			"hud.net.steam.status.connecting", ""] as Array[String]) and not host.sticky.has(false),
			"статуси хоста: %s" % str(host.shown))
	_check(guest.shown == (["hud.net.steam.status.waiting_invite", "hud.net.steam.status.joining",
			"hud.net.steam.status.connecting", ""] as Array[String]), "статуси гостя: %s" % str(guest.shown))
	var transport := host.online.take_transport()
	_check(transport != null and transport.is_peer_connected() and not host.online.ready(), "транспорт віддається раз на READY")
	guest.online.take_transport()
	# Ще одна гра: не одразу (гравці читають, чому гра скінчилась), одне запрошення, видимий статус
	host.shown.clear()
	guest.shown.clear()
	host.online.finish(NetSession.End.PARTNER_QUIT)
	guest.online.finish(NetSession.End.LOCAL_QUIT)
	_run(rigs, _seconds(SteamOnline.REMATCH_DELAY_USEC) - 30)
	_check(host.gamer.fake.create_calls == 1 and host.shown.is_empty() and guest.shown.is_empty(),
			"одразу після гри лобі не створюється, напис про кінець гри статусами не перебивається")
	_check(_run_until(rigs, _both_ready(rigs)) and host.gamer.fake.create_calls == 2 and host.gamer.fake.invites_sent.size() == 2,
			"за кілька секунд лобі створено знову, друг запрошений раз і зайшов")
	_check(host.shown.has("hud.net.steam.status.rematch"), "хост бачить, що чекає друга для ще однієї гри: %s" % str(host.shown))
	# Відмова в рукостисканні (різні дані гри): лобі знову не створюємо, інакше спроби йшли б по колу
	host.online.take_transport()
	guest.online.take_transport()
	host.online.finish(NetSession.End.REJECTED)
	guest.online.finish(NetSession.End.REJECTED)
	_run(rigs, _seconds(SteamOnline.REMATCH_DELAY_USEC) * 3)
	_check(host.online.lobby.state == SteamLobby.State.IDLE and host.gamer.fake.create_calls == 2 and not host.online.ready(),
			"після відмови в рукостисканні хост лобі не відтворює")
	for rig in rigs:
		rig.online.shutdown()
	_check(not host.gamer.service.active and not guest.gamer.service.active
			and (host.gamer.fake._world.lobbies as Dictionary).is_empty(), "shutdown: лобі покинуто, Steam завершено")
	_check(_no_private(host.gamer.log + guest.gamer.log, [host.gamer, guest.gamer]), "журнал водія без повних SteamID і ніків")
	var text := "\n".join(host.gamer.log + guest.gamer.log)
	for fact: String in ["steam callback lobby_created", "steam callback lobby_joined", "steam callback lobby_chat_update",
			"steam callback lobby_invite", "entered lobby", "tag ours", "ready in", "getFriendGamePlayed keys",
			"pending_reliable", "game session ended: PARTNER_QUIT", "closed after"]:
		_check(text.contains(fact), "у журналі є факт для живого тесту: «%s»" % fact)


## Хост закінчив гру раніше (тайм-аут) і вже кличе ще раз, а гість іще в старій сесії: запрошення не губиться.
func _test_online_rematch_while_guest_busy() -> void:
	var rigs := _rigs()
	var host := rigs[0]
	var guest := rigs[1]
	_run_until(rigs, _both_ready(rigs))
	host.online.take_transport()
	guest.online.take_transport()
	host.online.finish(NetSession.End.TIMEOUT)
	_run(rigs, _seconds(SteamOnline.REMATCH_DELAY_USEC) + 30)
	_check(host.online.lobby.state == SteamLobby.State.WAITING_FRIEND and host.gamer.fake.invites_sent.size() == 2
			and guest.online.lobby.state == SteamLobby.State.READY and not guest.online.lobby.pending_invite.is_empty(),
			"гість іще в грі: запрошення на ще одну гру чекає")
	guest.online.finish(NetSession.End.TIMEOUT)
	_check(_run_until(rigs, _both_ready(rigs)) and host.gamer.fake.invites_sent.size() == 2,
			"гість закінчив стару сесію й прийняв відкладене запрошення: обидва готові, зайвих запрошень немає")


## Різні версії гри: гість входить, бачить іншу версію й виходить. Без обмежень хост запрошував би його знову й
## знову (кожне запрошення — справжнє сповіщення другові), а гість щоразу приймав би.
func _test_online_version_mismatch() -> void:
	var sides := _sides(false)
	var rigs: Array[Rig] = [Rig.new(sides[0], ["--steam-host", "--steam-invite", "guest"]), Rig.new(sides[1], ["--steam-join"])]
	var host := rigs[0]
	var guest := rigs[1]
	host.online.lobby.protocol_version = NetProtocol.PROTOCOL_VERSION + 1
	for rig in rigs:
		rig.online.begin(now)
	_run(rigs, 60 * 90)
	_check(host.gamer.fake.invites_sent.size() == SteamOnline.INVITES_FIRST, "за півтори хвилини другові пішло %d запрошення, а не десятки (%d)"
			% [SteamOnline.INVITES_FIRST, host.gamer.fake.invites_sent.size()])
	_check(guest.gamer.fake.join_calls == 1 and guest.online.lobby.state == SteamLobby.State.IDLE
			and not guest.online.lobby.pending_invite.is_empty(),
			"гість після «іншої версії» повторне запрошення від того самого друга сам не приймає (входів: %d)" % guest.gamer.fake.join_calls)
	_check(guest.shown.has("hud.net.steam.error.version"), "гість бачить причину: інша версія гри")
	_check(host.shown.has("hud.net.steam.error.partner_left") and host.online.lobby.state == SteamLobby.State.WAITING_FRIEND,
			"хост бачить, що друг вийшов до старту, і лишається в лобі: %s" % str(host.shown))
	var left_at := host.shown.find("hud.net.steam.error.partner_left")
	_check(left_at >= 0 and not host.sticky[left_at] and host.shown.slice(left_at + 1).has("hud.net.steam.status.waiting_friend"),
			"повідомлення «друг вийшов» показане на час, потім статус повертається до очікування")
	# Друг прийняв і друге запрошення сам (явно) і знову вийшов: хост більше не запрошує й каже чому
	guest.online.lobby.accept_invite()
	_run(rigs, 60 * 30)
	_check(host.gamer.fake.invites_sent.size() == SteamOnline.INVITES_FIRST and host.shown.has("hud.net.steam.error.friend_failed")
			and "\n".join(host.gamer.log).contains("not inviting again"),
			"після другої невдачі хост не запрошує і бачить «друг не зміг приєднатися»")


## Автоприйняття — лише від друзів і лише з явним --steam-join.
func _test_online_auto_accept_rules() -> void:
	# Запрошення з нашої гри від гравця, якого немає серед друзів
	var rigs := _rigs()
	var guest := rigs[1]
	guest.gamer.fake.friend_ids = []
	_run(rigs, 120)
	_check(rigs[0].gamer.fake.invites_sent.size() == 1 and guest.gamer.fake.join_calls == 0
			and guest.online.lobby.state == SteamLobby.State.IDLE and not guest.online.lobby.pending_invite.is_empty(),
			"запрошення не від друга саме не приймається")
	_check(guest.online.lobby.accept_invite() and _run_until(rigs, _both_ready(rigs)), "явно прийняти його можна")
	# Запуск із «+connect_lobby» без --steam-join: одне лобі, решту запрошень самі не приймаємо
	var world := _world()
	var owner := Gamer.new(world, HOST_ID, "HostPlayer")
	var third := Gamer.new(world, THIRD_ID, "ThirdPlayer")
	var visitor := Gamer.new(world, GUEST_ID, "GuestPlayer", false)
	visitor.fake.friend_ids = [HOST_ID, THIRD_ID]
	var lobby_id := _hosting([owner])
	third.lobby.host(now)
	_tick([third])
	var rig := Rig.new(visitor, [], ["--path", ".", "+connect_lobby", str(lobby_id)])
	_check(rig.online != null and rig.online.launch_lobby == lobby_id and not rig.online.auto_accept, "«+connect_lobby» створює водія гостя")
	rig.online.begin(now)
	_check(rig.online.status_key() == "hud.net.steam.status.joining" and not rig.online.lobby.auto_accept_invites,
			"вхід у лобі із запуску почато; автоприйняття вимкнене")
	for _t in 30:
		now += TICK_USEC
		owner.lobby.update(now)
		rig.step(now)
	_check(rig.online.ready() and owner.lobby.state == SteamLobby.State.READY, "гість із запуску дійшов до READY")
	rig.online.take_transport()
	rig.online.finish(NetSession.End.PARTNER_QUIT)
	third.lobby.invite(GUEST_ID)
	for _t in 60:
		now += TICK_USEC
		third.lobby.update(now)
		rig.step(now)
	_check(rig.online.lobby.state == SteamLobby.State.IDLE and visitor.fake.join_calls == 1
			and not rig.online.lobby.pending_invite.is_empty() and rig.online.status_key() == "",
			"без --steam-join запрошення друга лише запам'ятовується, а не приймається")
	# detach(): лобі після завершення ні на що не реагує
	rig.online.lobby.decline_invite()
	rig.online.lobby.auto_accept_invites = true
	rig.online.lobby.detach()
	third.lobby.invite(GUEST_ID)
	visitor.fake.simulate_invite_accepted(third.lobby.lobby_id, THIRD_ID)
	for _t in 10:
		now += TICK_USEC
		visitor.service.poll()
	_check(rig.online.lobby.pending_invite.is_empty() and visitor.fake.join_calls == 1, "відписане лобі запрошень не бачить")


## Помилка лобі в хоста: одна автоматична повторна спроба, далі — порада перезапустити гру.
func _test_online_host_retry() -> void:
	var sides := _sides(false)
	var host := Rig.new(sides[0], ["--steam-host"])
	sides[0].fake.create_silent = true
	host.online.begin(now)
	host.take()
	var rigs: Array = [host]
	_run(rigs, _seconds(SteamLobby.REQUEST_TIMEOUT_USEC) + 5)
	_check(host.shown.has("hud.net.steam.error.create_failed") and sides[0].fake.create_calls == 1, "лобі не створилось: помилка на екрані")
	_run(rigs, _seconds(SteamOnline.RETRY_DELAY_USEC) + 5)
	_check(sides[0].fake.create_calls == 2 and host.shown.has("hud.net.steam.status.retrying"),
			"одна автоматична повторна спроба: %s" % str(host.shown))
	_run(rigs, _seconds(SteamLobby.REQUEST_TIMEOUT_USEC) + _seconds(SteamOnline.RETRY_DELAY_USEC) * 3)
	_check(sides[0].fake.create_calls == 2 and host.online.status_key() == SteamOnline.GAVE_UP_KEY
			and host.shown[-1] == SteamOnline.GAVE_UP_KEY and host.sticky[-1]
			and "\n".join(sides[0].log).contains("restart the game"),
			"друга невдача: більше не пробуємо, на екрані й у консолі — що робити (%s)" % str(host.shown))
	# Тайм-аут з'єднання: теж одна повторна спроба, і лічильник відновлюється після вдалого з'єднання
	var pair := _rigs()
	for rig in pair:
		rig.gamer.fake.session_delay_runs = 100000000
	_run(pair, _seconds(SteamLobby.CONNECT_TIMEOUT_USEC) + 60)
	_check(pair[0].shown.has("hud.net.steam.error.timeout") and pair[0].gamer.fake.create_calls == 1, "тайм-аут з'єднання в хоста")
	for rig in pair:
		rig.gamer.fake.session_delay_runs = 0
	_check(_run_until(pair, _both_ready(pair)) and pair[0].gamer.fake.create_calls == 2,
			"повторна спроба після тайм-ауту: нове лобі, друг запрошений і зайшов")


func _test_online_invite_search() -> void:
	# Двоє друзів онлайн під той самий початок ніка: нікого не запрошуємо
	var sides := _sides(false)
	FakeSteam.new(sides[0].fake._world, THIRD_ID, "Guest Two")
	sides[0].fake.friend_ids = [THIRD_ID, GUEST_ID]
	var twin := Rig.new(sides[0], ["--steam-host", "--steam-invite", "guest"])
	twin.online.begin(now)
	_run([twin], _seconds(SteamOnline.INVITE_RETRY_USEC) * 2)
	_check(sides[0].fake.invites_sent.is_empty() and twin.online.lobby.state == SteamLobby.State.WAITING_FRIEND
			and "\n".join(sides[0].log).contains("matches 2 online friends"), "двозначний початок ніка: нікого не запрошуємо")
	_check(_no_private(sides[0].log, sides, ["Guest Two"]), "і ніків у журналі при цьому немає")
	# Друг ще не в мережі: шукаємо знову, доки не з'явиться
	var later := _sides(false)
	later[1].fake.persona_state = 0
	var waiting := Rig.new(later[0], ["--steam-host", "--steam-invite", "GUEST"])
	waiting.online.begin(now)
	_run([waiting], 30)
	_check(later[0].fake.invites_sent.is_empty() and waiting.online.lobby.state == SteamLobby.State.WAITING_FRIEND, "друг не в мережі: не запрошуємо")
	later[1].fake.persona_state = 1
	_run([waiting], _seconds(SteamOnline.INVITE_RETRY_USEC) + 5)
	_check(later[0].fake.invites_sent.size() == 1, "друг з'явився в мережі: запрошено з наступної спроби")
	# Без --steam-invite: список друзів у консоль (ніки скорочені) і, якщо є оверлей, діалог
	var plain := _sides(false)
	var open := Rig.new(plain[0], ["--steam-host"])
	open.online.begin(now)
	_run([open], 5)
	var console := "\n".join(plain[0].log)
	_check(plain[0].fake.invites_sent.is_empty() and plain[0].fake.invite_dialogs.size() == 1
			and console.contains("friends online") and console.contains("Gue…") and not console.contains("GuestPlayer"),
			"без --steam-invite: список друзів зі скороченими ніками і діалог оверлея")


func _test_online_errors_and_keys() -> void:
	_check(SteamOnline.create(NetCli.parse(PackedStringArray()), PackedStringArray(["--path", "."])) == null,
			"без прапорців Steam водія немає: локальна гра як раніше")
	_check(SteamOnline.create(NetCli.parse(PackedStringArray(["--host", "7777"])), PackedStringArray()) == null
			and SteamOnline.create(NetCli.parse(PackedStringArray(["--join", "10.0.0.1"])),
			PackedStringArray(["+connect_lobby", "5"])) == null, "--host / --join: ENet як раніше, Steam не чіпаємо")
	# Помилка показується на час, а не «прилипає»
	var failing := _sides(false)
	var lost := Rig.new(failing[1], [], ["+connect_lobby", "777"])
	lost.online.begin(now)
	lost.take()
	_run([lost], 3)
	var at := lost.shown.find("hud.net.steam.error.lobby_gone")
	_check(at >= 0 and not lost.sticky[at], "лобі зникло: помилка на час (%s)" % str(lost.shown))
	_run([lost], _seconds(SteamOnline.STATUS_QUIET_USEC) + 5)
	_check(lost.shown[-1] == "" and lost.shown.count("hud.net.steam.error.lobby_gone") == 1, "потім напис прибирається; двічі те саме не показуємо")
	# Steam недоступний
	var fake := FakeSteam.new(_world(), HOST_ID, "host")
	fake.init_status = 2
	fake.init_verbal = "no steam client for steamid:%d" % HOST_ID
	var service := SteamService.new()
	var offline := SteamOnline.create(NetCli.parse(PackedStringArray(["--steam-host"])), PackedStringArray(), service)
	var log: Array[String] = []
	offline.log_sink = func(text: String) -> void: log.append(text)
	offline.lobby.backend = fake
	offline.begin(now)
	offline.update(now)
	_check(offline.take_status().get("key", "") == "hud.net.steam.error.no_client" and not offline.ready()
			and fake.create_calls == 0, "клієнт Steam не запущено: помилка на екрані, гра йде далі локально")
	_check(not log.is_empty() and not "\n".join(log).contains(str(HOST_ID)), "причина відмови Steam у журналі — без SteamID")
	offline.shutdown()
	# Усі ключі статусів і помилок є в обох перекладах; кожна помилка лобі має ключ
	var keys: Array = SteamOnline.STATUS_KEYS.values() + SteamOnline.ERROR_KEYS.values() + [SteamOnline.WAITING_INVITE_KEY,
			SteamOnline.REMATCH_KEY, SteamOnline.RETRYING_KEY, SteamOnline.GAVE_UP_KEY, SteamOnline.FRIEND_FAILED_KEY]
	for loc in LOCALES:
		var text := FileAccess.get_file_as_string("res://locale/%s.po" % loc)
		for key: String in keys:
			_check(text.contains("msgid \"%s\"" % key), "%s: ключ %s є в перекладі" % [loc, key])
	for code: int in SteamLobby.Fail.values():
		_check(code == SteamLobby.Fail.NONE or SteamOnline.ERROR_KEYS.has(code), "помилка лобі %s має ключ перекладу" % SteamLobby.Fail.keys()[code])


## Файл журналу для живого тесту: новий на запуск, попередній поруч, ліміт розміру, без особистого.
func _test_diag_log() -> void:
	var path := "user://test_steam_online.log"
	var previous := SteamLog.history_path(path, 1)
	for file: String in [path, previous, SteamLog.history_path(path, 2)]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)
	var clock := [0]
	var first := SteamLog.new()
	first.clock = func() -> int: return clock[0]
	_check(first.open(path) and first.is_open(), "журнал відкрито")
	clock[0] = 1_500_000
	first.write("peer steamid:%d at 203.0.113.7:27015 lobby %s" % [HOST_ID, SteamService.short_id(GUEST_ID)])
	for i in 30:
		first.write_limited("noise", "noise %d" % i)
	first.close()
	var text := FileAccess.get_file_as_string(path)
	_check(text.begins_with("[   1.500] " + SteamLog.ACTIVITY_MARK + "\n[   1.500] peer ") and not text.contains(str(HOST_ID)) and not text.contains("203.0.113")
			and text.contains("…5678"), "рядок із часом від старту; SteamID та адреса вирізані навіть якщо їх передали")
	_check(text.count("noise") == SteamLog.LIMITED_LINES + 1 and text.contains("suppressed"), "однотипні рядки обмежені")
	var second := SteamLog.new()
	second.limit_bytes = 200
	second.open(path)
	for i in 50:
		second.write("line %d" % i)
	_check(not second.is_open() and FileAccess.get_file_as_string(path).contains("LOG SIZE LIMIT REACHED")
			and FileAccess.get_file_as_string(path).length() < 400, "ліміт розміру зупиняє запис")
	_check(FileAccess.get_file_as_string(previous) == text, "попередній журнал лишився поруч як *.1.log")
	# Водій пише у файл те саме, що в консоль, крім ніків
	var sides := _sides(false)
	var host := SteamOnline.create(NetCli.parse(PackedStringArray(["--steam-host"])), PackedStringArray(), sides[0].service)
	host.log_enabled = false
	host.diag = _TestLog.new(path)
	host.begin(now)
	for _t in 5:
		now += TICK_USEC
		host.update(now)
	host.shutdown()
	text = FileAccess.get_file_as_string(path)
	_check(text.contains("steam online start") and text.contains("steam callback lobby_created")
			and text.contains("friends online listed in console: 1") and text.contains("steam online end")
			and not text.contains("Gue") and not text.contains(str(HOST_ID)) and not text.contains(str(GUEST_ID)),
			"файл журналу водія: перебіг є, ніків (навіть скорочених) і SteamID немає")
	for file: String in [path, previous, SteamLog.history_path(path, 2)]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)


## Журнал, який водій відкриває за тестовим шляхом, а не user://steam_online.log.
class _TestLog:
	extends SteamLog
	var test_path := ""

	func _init(path_value: String) -> void:
		test_path = path_value

	func open(_log_path: String = "", history_depth: int = SteamLog.HISTORY_DEPTH) -> bool:
		return super.open(test_path, history_depth)


func _test_cli() -> void:
	var h := NetCli.parse(PackedStringArray(["--steam-host", "--steam-invite", "Ann", "--room", "3", "--device", "pad0"]))
	_check(h.steam == "host" and h.steam_invite == "Ann" and h.mode == "" and h.room == 3 and h.device == "pad0"
			and h.errors.is_empty(), "--steam-host --steam-invite Ann")
	var j := NetCli.parse(PackedStringArray(["--steam-join", "--lag", "40"]))
	_check(j.steam == "join" and j.mode == "" and j.lag_ms == 40.0 and j.errors.is_empty(), "--steam-join")
	var two := NetCli.parse(PackedStringArray(["--steam-host", "--steam-join", "--steam-invite", "Ann"]))
	_check(two.steam == "" and two.steam_invite == "" and two.errors.size() == 1, "--steam-host разом із --steam-join — помилка")
	var twice := NetCli.parse(PackedStringArray(["--steam-join", "--steam-join"]))
	_check(twice.steam == "join" and twice.errors.is_empty(), "той самий прапорець двічі — не помилка")
	var none := NetCli.parse(PackedStringArray(["--host"]))
	_check(none.steam == "" and none.steam_invite == "", "без прапорців Steam — порожньо")
	var both := NetCli.parse(PackedStringArray(["--host", "--steam-host"]))
	_check(both.steam == "" and both.mode == "host" and both.errors.size() == 1, "--host разом із --steam-host — помилка, лишається ENet")
	var lone := NetCli.parse(PackedStringArray(["--steam-join", "--steam-invite", "Ann"]))
	_check(lone.steam_invite == "" and lone.errors.size() == 1, "--steam-invite без --steam-host — помилка")
	var empty := NetCli.parse(PackedStringArray(["--steam-host", "--steam-invite"]))
	_check(empty.steam == "host" and empty.steam_invite == "" and empty.errors.size() == 1, "--steam-invite без ніка — помилка")


## Підставний Steam не розходиться зі справжнім плагіном: кожен метод і сигнал підставного є в ClassDB плагіна з тією
## самою кількістю аргументів. Steam при цьому не ініціалізується. Без плагіна (CI) перевірка пропускається.
func _test_plugin_names() -> void:
	if not SteamService.plugin_present():
		return
	var fake := FakeSteam.new(_world(), HOST_ID, "host")
	var plugin_methods := {}
	for m: Dictionary in ClassDB.class_get_method_list(SteamService.SINGLETON, true):
		plugin_methods[m.name] = (m.args as Array).size()
	var plugin_signals := {}
	for sig: Dictionary in ClassDB.class_get_signal_list(SteamService.SINGLETON, true):
		plugin_signals[sig.name] = (sig.args as Array).size()
	var own_script: Script = fake.get_script()
	var checked := 0
	for m: Dictionary in own_script.get_script_method_list():
		var method := String(m.name)
		# методи плагіна — camelCase і два snake_case; решта (simulate_*, inject, _приватні) — важелі тесту
		if method.begins_with("_") or (method == method.to_lower() and method != "run_callbacks"
				and method != "get_godotsteam_version"):
			continue
		checked += 1
		_check(plugin_methods.has(method) and plugin_methods[method] == (m.args as Array).size(),
				"метод %s/%d є в плагіні з тією самою кількістю аргументів" % [method, (m.args as Array).size()])
	for sig: Dictionary in own_script.get_script_signal_list():
		checked += 1
		_check(plugin_signals.has(sig.name) and plugin_signals[sig.name] == (sig.args as Array).size(),
				"сигнал %s/%d є в плагіні з тими самими аргументами" % [sig.name, (sig.args as Array).size()])
	_check(checked > 30, "звірено %d назв підставного Steam із ClassDB плагіна" % checked)


## У рядках журналу немає повних SteamID, ніків гравців і зайвих ніків extra.
func _no_private(lines: Array, sides: Array, extra: Array = []) -> bool:
	var text := "\n".join(lines)
	var secrets: Array = [str(HOST_ID), str(GUEST_ID), str(THIRD_ID)] + extra
	for side: Gamer in sides:
		secrets.append(String(side.fake.persona))
	for secret: String in secrets:
		if text.contains(secret):
			print("    журнал містить «%s»" % secret)
			return false
	return not lines.is_empty()
