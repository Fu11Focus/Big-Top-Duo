extends SceneTree
## SteamTransport (P8 крок 3) без Steam: два SteamService поверх підставного tests/fake_steam.gd зі спільним світом.
## Контракт транспорту (ті самі перевірки, що для ENet у tests/test_enet.gd): з'єднання як подія рівно раз і лише в
## poll(), обидва канали в обидва боки, порядок надійних, розрив видно власнику після пакетів, що прийшли перед ним,
## закриття, після якого надійний пакет (BYE) усе ж доходить. Особливе для Steam: встановлення сесії із затримкою
## (стук), збої до з'єднання, сторонній відправник і сміття в каналах, втрати й перестановки ненадійного каналу,
## розмір найбільшого INPUT проти MTU Steam, LagTransport поверх. Далі — повна NetSession поверх двох SteamTransport:
## рукостискання, ролі, кілька сотень кадрів rollback з однаковими хешами, BYE при виході.
## Часу рушія немає: тік — це виклик poll() сервісів і транспортів; годинник сесії змодельований.
## Запуск: godot --headless --path . --script res://tests/test_steam_transport.gd

const FakeSteam := preload("res://tests/fake_steam.gd")
const ScriptedInput := preload("res://tests/scripted_input.gd")

const HOST_ID := 76561198000001234
const GUEST_ID := 76561198000005678
const STRANGER_ID := 76561198000009999
const GODOT := "4.7.2.stable.official.test"
const DATA := 0x1234_5678_9abc
## Тік 60 Гц у мікросекундах.
const TICK_USEC := 16667
## Скільки тіків щонайбільше чекати з'єднання чи рукостискання.
const WAIT_TICKS := 600
## Скільки кадрів rollback грають два ПК.
const PLAY_FRAMES := 400

var failures := 0


## Пара гравців у підставному Steam: сервіси, підставні синглтони й (за потреби) транспорти.
class Pair:
	extends RefCounted
	var world := {}
	var fakes: Array = []
	var services: Array[SteamService] = []
	var transports: Array[SteamTransport] = []
	## Скільки разів кожен транспорт повідомив connected / disconnected.
	var connects: Array[int] = [0, 0]
	var disconnects: Array[int] = [0, 0]
	## Усі світи тесту: наприкінці їх чистимо, бо світ і підставні гравці тримають одне одного.
	static var worlds: Array[Dictionary] = []

	func _init() -> void:
		worlds.append(world)
		for id: int in [HOST_ID, GUEST_ID]:
			var fake := FakeSteam.new(world, id, "player%d" % (id % 10000))
			var service := SteamService.new()
			service.start(SteamService.TEST_APP_ID, fake)
			fakes.append(fake)
			services.append(service)

	## tags — мітки сесії кожного кінця (у грі однакові: молодші біти номера лобі).
	func open(tags: Array[int] = [0, 0]) -> void:
		transports = [SteamTransport.new(services[0], GUEST_ID, tags[0]), SteamTransport.new(services[1], HOST_ID, tags[1])]
		for i in 2:
			transports[i].connected.connect(_on_connected.bind(i))
			transports[i].disconnected.connect(_on_disconnected.bind(i))

	func _on_connected(i: int) -> void:
		connects[i] += 1

	func _on_disconnected(i: int) -> void:
		disconnects[i] += 1

	## Один тік: колбеки Steam обох гравців, потім poll() транспортів. Повертає пакети кожного кінця.
	func tick() -> Array:
		for service in services:
			service.poll()
		return [transports[0].poll(), transports[1].poll()]

	## Тіки, доки обидва не з'єднані (не більше limit). Повертає, скільки тіків минуло.
	func connect_both(limit: int = WAIT_TICKS) -> int:
		for t in limit:
			tick()
			if transports[0].is_peer_connected() and transports[1].is_peer_connected():
				return t + 1
		return limit

	## Тіки з накопиченням пакетів кожного кінця.
	func collect(ticks: int) -> Array:
		var got: Array = [[] as Array[PackedByteArray], [] as Array[PackedByteArray]]
		for _t in ticks:
			var now := tick()
			for i in 2:
				(got[i] as Array).append_array(now[i])
		return got


## Один ПК у тесті гри.
class Peer:
	extends RefCounted
	var session: NetSession
	var source: RollbackFrameSource
	var flow: GameFlow
	var gen: RefCounted
	var started := 0
	var ended := -1

	func local_input() -> Dictionary:
		var net := session.rollback
		var f := net.session.local_next() if net != null and net.session != null else 0
		return gen.input_for(f, flow.sim, session.local_role)


func _init() -> void:
	_test_connect_and_channels()
	_test_send_before_connected()
	_test_lost_knock()
	_test_stale_links()
	_test_session_delay()
	_test_foreign_and_malformed()
	_test_disconnect()
	_test_failure_while_connecting()
	_test_close_delivers_bye()
	_test_close_limits()
	_test_reopen()
	_test_loss_and_reorder()
	_test_packet_size()
	_test_lag_transport()
	_test_sessions()
	for world in Pair.worlds:
		FakeSteam.dispose_world(world)
	Pair.worlds.clear()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)


func _test_connect_and_channels() -> void:
	var p := Pair.new()
	p.open()
	_check(not p.transports[0].is_peer_connected() and not p.transports[1].is_peer_connected()
			and p.connects == ([0, 0] as Array[int]), "щойно створені транспорти не з'єднані, сигналів поза poll() немає")
	var ticks := p.connect_both()
	_check(p.transports[0].is_peer_connected() and p.transports[1].is_peer_connected(), "з'єднання встановлено (%d тіків)" % ticks)
	p.collect(30)
	_check(p.connects == ([1, 1] as Array[int]), "подія connected — рівно раз на кожному кінці")
	var knocks: int = p.transports[0].knocks_sent + p.transports[1].knocks_sent
	p.collect(60)
	_check(p.transports[0].knocks_sent + p.transports[1].knocks_sent == knocks, "після з'єднання стук припиняється")
	p.transports[0].send(PackedByteArray([1, 2, 3]), true)
	p.transports[0].send(PackedByteArray([4]), false)
	p.transports[1].send(PackedByteArray([9, 9]), true)
	p.transports[1].send(PackedByteArray([8]), false)
	p.transports[0].flush()
	var got := p.collect(2)
	_check((got[1] as Array).has(PackedByteArray([1, 2, 3])) and (got[1] as Array).has(PackedByteArray([4]))
			and (got[1] as Array).size() == 2, "гість отримав надійний і ненадійний пакети хоста")
	_check((got[0] as Array).has(PackedByteArray([9, 9])) and (got[0] as Array).has(PackedByteArray([8]))
			and (got[0] as Array).size() == 2, "хост отримав надійний і ненадійний пакети гостя")
	for i in 40:
		p.transports[0].send(PackedByteArray([i]), true)
	got = p.collect(2)
	var order: Array[int] = []
	for b: PackedByteArray in got[1]:
		order.append(b[0])
	var expected: Array[int] = []
	expected.assign(range(40))
	_check(order == expected, "надійні пакети дійшли всі й у порядку відправлення")
	# START (надійний) і INPUT (ненадійний) одного тіку: керування віддається першим
	p.transports[0].send(PackedByteArray([50]), false)
	p.transports[0].send(PackedByteArray([51]), true)
	got = p.collect(1)
	_check(got[1] == ([PackedByteArray([51]), PackedByteArray([50])] as Array[PackedByteArray]),
			"у межах одного poll() спершу надійні пакети, потім ненадійні")
	_check(p.transports[0].send_failures == 0 and p.transports[0].dropped_sender == 0
			and p.transports[0].dropped_malformed == 0, "без збоїв лічильники нульові")


func _test_send_before_connected() -> void:
	var p := Pair.new()
	p.open()
	p.transports[0].send(PackedByteArray([1]), true)
	p.transports[0].send(PackedByteArray([2]), false)
	p.connect_both()
	var got := p.collect(10)
	_check((got[1] as Array).is_empty(), "пакети, відправлені до з'єднання, нікуди не йдуть (як у ENet)")


## Стук хоста загубився, а стук гостя дійшов: гостя з'єднує відповідь на його стук, а хост стукає ще раз — з'єднаним
## кінець вважає себе лише тоді, коли напарник відповів саме на його стук.
func _test_lost_knock() -> void:
	var p := Pair.new()
	p.open()
	p.fakes[0].drop_unreliable_every = 1
	p.tick()
	p.fakes[0].drop_unreliable_every = 0
	p.tick()
	p.tick()
	_check(p.transports[1].is_peer_connected() and not p.transports[0].is_peer_connected(),
			"втрачений стук хоста: гостя з'єднала відповідь на його стук, хост іще чекає відповіді на свій")
	var ticks := p.connect_both()
	_check(ticks <= SteamTransport.KNOCK_EVERY_POLLS + 2 and p.transports[0].knocks_sent == 2
			and p.transports[1].knocks_sent == 1 and p.connects == ([1, 1] as Array[int]),
			"хост постукав удруге й з'єднався (тіків: %d, стуків: %d)" % [ticks, p.transports[0].knocks_sent])


func _link(type: int, tag: int, number: int) -> PackedByteArray:
	var packet := PackedByteArray()
	packet.resize(SteamTransport.LINK_SIZE)
	packet[0] = SteamTransport.LINK_MAGIC
	packet[1] = type
	packet.encode_u32(2, tag)
	packet.encode_u32(6, number)
	return packet


## Гість вийшов під час з'єднання і швидко зайшов знову: стук і відповіді старого транспорту ще в дорозі. Вони не
## мають з'єднати новий транспорт — інакше один кінець вважав би себе з'єднаним із тим, кого вже немає.
func _test_stale_links() -> void:
	var tag := 0x1234ABCD
	var p := Pair.new()
	p.open([tag, tag])
	var guest := p.transports[1]
	var host := p.transports[0]
	# Відповідь хоста на стук попереднього транспорту гостя (та сама мітка лобі, інший номер транспорту)
	p.fakes[1].inject(SteamTransport.CHANNEL_LINK, HOST_ID, _link(SteamTransport.LINK_ACK, tag, guest.nonce ^ 1))
	# Відповідь із попереднього лобі, хоч і з нашим номером
	p.fakes[1].inject(SteamTransport.CHANNEL_LINK, HOST_ID, _link(SteamTransport.LINK_ACK, tag + 1, guest.nonce))
	guest.poll()
	_check(not guest.is_peer_connected() and guest.stale_links == 2 and p.connects[1] == 0,
			"запізнілі відповіді старого транспорту й старого лобі не з'єднують")
	# Стук із попереднього лобі: не відповідаємо на нього
	p.fakes[0].inject(SteamTransport.CHANNEL_LINK, GUEST_ID, _link(SteamTransport.LINK_KNOCK, tag + 1, 77))
	var sent_before: int = p.fakes[0]._unreliable_sent
	host._polls = 1 # щоб цей poll не збігся з черговим власним стуком
	host.poll()
	_check(host.stale_links == 1 and p.fakes[0]._unreliable_sent == sent_before and not host.is_peer_connected(),
			"на стук із чужою міткою відповіді немає")
	# Запізнілий стук старого транспорту гостя з нашою міткою: хост відповідає, але його номер не збігається з номером
	# нового транспорту гостя, тож гість цю відповідь відкидає
	p.fakes[0].inject(SteamTransport.CHANNEL_LINK, GUEST_ID, _link(SteamTransport.LINK_KNOCK, tag, guest.nonce ^ 1))
	host.poll()
	for service in p.services:
		service.poll()
	guest.poll()
	_check(not host.is_peer_connected() and not guest.is_peer_connected() and guest.stale_links == 3,
			"стук старого транспорту нікого не з'єднує")
	p.connect_both()
	_check(host.is_peer_connected() and guest.is_peer_connected() and p.connects == ([1, 1] as Array[int]),
			"справжні транспорти після цього з'єднуються — рівно раз")
	# Різні мітки на двох кінцях (кінці з різних лобі): з'єднання немає
	var q := Pair.new()
	q.open([tag, tag + 1])
	_check(q.connect_both(100) == 100 and q.connects == ([0, 0] as Array[int]) and q.transports[0].stale_links > 0,
			"транспорти з різних лобі не з'єднуються")
	# Номер транспорту випадковий і ненульовий
	var a := SteamTransport.new(q.services[0], STRANGER_ID)
	var b := SteamTransport.new(q.services[0], STRANGER_ID)
	_check(a.nonce != 0 and b.nonce != 0 and a.nonce != b.nonce and SteamTransport.new(q.services[0], STRANGER_ID, 0, 5).nonce == 5,
			"номер транспорту: випадковий, для тестів задається")
	a.close()
	b.close()


## Сесія Steam встановлюється не одразу (наживо ≈2 с): до того жодних пакетів, стук повторюється.
func _test_session_delay() -> void:
	var p := Pair.new()
	for fake: RefCounted in p.fakes:
		fake.session_delay_runs = 120
	p.open()
	p.collect(100)
	_check(not p.transports[0].is_peer_connected() and not p.transports[1].is_peer_connected()
			and p.connects == ([0, 0] as Array[int]), "поки сесія Steam встановлюється, транспорт не з'єднаний")
	_check(p.transports[0].knocks_sent >= 100 / SteamTransport.KNOCK_EVERY_POLLS, "стук повторюється, поки не з'єднано")
	var ticks := p.connect_both()
	_check(p.transports[0].is_peer_connected() and p.transports[1].is_peer_connected() and ticks < 60,
			"після встановлення сесії обидва кінці з'єднані")
	p.transports[1].send(PackedByteArray([7]), true)
	var got := p.collect(2)
	_check(got[0] == ([PackedByteArray([7])] as Array[PackedByteArray]) and p.connects == ([1, 1] as Array[int]),
			"після з'єднання пакети ходять, connected — раз")
	# pump() (крок лобі) з'єднує, але ігрових пакетів не забирає: HELLO дочекається NetSession
	var q := Pair.new()
	q.open()
	for _t in 60:
		for service in q.services:
			service.poll()
		q.transports[0].pump()
		q.transports[1].pump()
	_check(q.transports[0].is_peer_connected() and q.transports[1].is_peer_connected() and q.connects == ([1, 1] as Array[int]),
			"pump() без poll() теж встановлює з'єднання")
	q.transports[1].send(PackedByteArray([5, 5]), true)
	for _t in 30:
		q.services[0].poll()
		q.transports[0].pump()
	_check(q.transports[0].poll() == ([PackedByteArray([5, 5])] as Array[PackedByteArray]),
			"ігровий пакет лежить у черзі Steam, доки його не забере poll()")


func _test_foreign_and_malformed() -> void:
	var p := Pair.new()
	var stranger_fake := FakeSteam.new(p.world, STRANGER_ID, "stranger")
	var stranger := SteamService.new()
	stranger.start(SteamService.TEST_APP_ID, stranger_fake)
	p.open()
	# Чужий стукає й шле «ігрові» пакети, поки ми ще не з'єднані з напарником
	var host: SteamTransport = p.transports[0]
	for channel: int in [SteamTransport.CHANNEL_INPUT, SteamTransport.CHANNEL_CONTROL, SteamTransport.CHANNEL_LINK]:
		p.fakes[0].inject(channel, STRANGER_ID, PackedByteArray([SteamTransport.LINK_MAGIC, SteamTransport.LINK_KNOCK]))
	p.services[0].poll()
	var got := host.poll()
	_check(got.is_empty() and not host.is_peer_connected() and host.dropped_sender == 3,
			"пакети й стук чужого відправника відкинуто, з'єднання від них не настає")
	stranger.send(HOST_ID, PackedByteArray([1]), SteamService.SEND_RELIABLE, SteamTransport.CHANNEL_CONTROL)
	p.services[0].poll()
	_check(host.poll().is_empty() and int(p.services[0].session_info(STRANGER_ID).connection_state) == 0,
			"запит сесії від чужого транспорт не приймає")
	# Сміття від імені напарника: хибний службовий пакет, вміст не того типу, порожній вміст, не словник
	p.fakes[0].inject(SteamTransport.CHANNEL_LINK, GUEST_ID, PackedByteArray([0x00, 0x01]))
	p.fakes[0].inject(SteamTransport.CHANNEL_LINK, GUEST_ID, PackedByteArray([SteamTransport.LINK_MAGIC, 9]))
	p.fakes[0].inject(SteamTransport.CHANNEL_LINK, GUEST_ID, PackedByteArray([SteamTransport.LINK_MAGIC]))
	host.pump()
	_check(not host.is_peer_connected() and host.dropped_malformed == 3, "хибний службовий пакет з'єднанням не вважається")
	p.connect_both()
	p.fakes[0].inject(SteamTransport.CHANNEL_CONTROL, GUEST_ID, "text")
	p.fakes[0].inject(SteamTransport.CHANNEL_CONTROL, GUEST_ID, PackedByteArray())
	p.fakes[0].inject(SteamTransport.CHANNEL_INPUT, null, PackedByteArray([1]))
	p.fakes[0].inject(SteamTransport.CHANNEL_INPUT, str(GUEST_ID), PackedByteArray([6]))
	got = host.poll()
	_check(got == ([PackedByteArray([6])] as Array[PackedByteArray]) and host.dropped_malformed == 5
			and host.dropped_sender == 4, "вміст не того типу й невідомий відправник відкинуті; SteamID рядком приймається")
	stranger.shutdown()


func _test_disconnect() -> void:
	var p := Pair.new()
	p.open()
	p.connect_both()
	# Запізніле повідомлення про збій, коли сесія жива, — не розрив
	p.fakes[0].simulate_session_failed(GUEST_ID, true)
	p.collect(5)
	_check(p.transports[0].is_peer_connected() and p.disconnects[0] == 0 and p.transports[0].session_failures == 1,
			"збій, поки сесія Steam у стані «з'єднано», розривом не вважається")
	# Пакет напарника прийшов перед розривом: власник спершу отримує його, потім disconnected
	p.transports[1].send(PackedByteArray([42]), true)
	p.fakes[0].simulate_session_failed(GUEST_ID)
	p.services[0].poll()
	_check(p.disconnects[0] == 0 and p.transports[0].is_peer_connected(), "поза poll() транспорту сигналу disconnected немає")
	var got := p.transports[0].poll()
	_check(got == ([PackedByteArray([42])] as Array[PackedByteArray]) and p.disconnects[0] == 0,
			"пакети, що прийшли перед розривом, віддаються раніше за сигнал")
	got = p.transports[0].poll()
	_check(got.is_empty() and p.disconnects[0] == 1 and not p.transports[0].is_peer_connected(),
			"disconnected — на початку наступного poll()")
	p.transports[0].send(PackedByteArray([1]), true)
	p.collect(10)
	_check(p.disconnects[0] == 1 and p.connects[0] == 1, "після розриву транспорт мовчить: ні сигналів, ні пакетів")
	p.transports[0].close()
	_check(p.fakes[0].closed_sessions.has(GUEST_ID), "закриття розірваного транспорту закриває сесію одразу")


## До з'єднання Steam може повідомляти про невдалі спроби: транспорт стукає далі, скільки чекати — вирішує лобі.
func _test_failure_while_connecting() -> void:
	var p := Pair.new()
	for fake: RefCounted in p.fakes:
		fake.session_delay_runs = 40
	p.open()
	p.collect(20)
	p.fakes[0].simulate_session_failed(GUEST_ID)
	p.collect(10)
	_check(p.disconnects[0] == 0 and p.transports[0].session_failures == 1, "збій до з'єднання — не розрив")
	p.connect_both()
	_check(p.transports[0].is_peer_connected() and p.transports[1].is_peer_connected() and p.connects == ([1, 1] as Array[int]),
			"після збою стук повторюється, і з'єднання встановлюється")


## close() одразу після надійного BYE: пакет ще в черзі Steam, а закриття сесії викинуло б його. Транспорт кадр не
## блокує, сесію закриває SteamService у наступних poll(), коли черга спорожніла.
func _test_close_delivers_bye() -> void:
	var p := Pair.new()
	p.open()
	p.connect_both()
	p.fakes[0].send_delay_runs = 10
	# Перевірка самого тесту: негайне закриття сесії справді губить пакет у черзі
	p.transports[0].send(PackedByteArray([66]), true)
	p.services[0].close_session(GUEST_ID)
	_check(p.fakes[0].discarded_on_close == 1, "підставний Steam: закриття сесії викидає невідправлене")
	p.transports[0].send(PackedByteArray([77]), true) # «BYE»
	p.transports[0].close()
	p.transports[0].close()
	_check(not p.transports[0].is_peer_connected() and p.services[0].is_closing(GUEST_ID)
			and p.fakes[0].closed_sessions.size() == 1, "close() не блокує і сесію одразу не закриває")
	_check(p.transports[0].poll().is_empty(), "закритий транспорт пакетів не віддає")
	var got: Array[PackedByteArray] = []
	var closed_at := -1
	for t in 20:
		p.services[0].poll()
		p.services[1].poll()
		got.append_array(p.transports[1].poll())
		if closed_at < 0 and not p.services[0].is_closing(GUEST_ID):
			closed_at = t
	_check(got == ([PackedByteArray([77])] as Array[PackedByteArray]) and p.fakes[0].discarded_on_close == 1,
			"надійний пакет, відправлений перед close(), дійшов до напарника")
	_check(closed_at >= 9 and closed_at <= 12 and p.fakes[0].closed_sessions.size() == 2,
			"сесію закрито, щойно черга надійних спорожніла (тік %d)" % closed_at)
	_check(p.connects == ([1, 1] as Array[int]) and p.disconnects == ([0, 0] as Array[int]), "close() сигналів не дає")
	# Вихід із гри одразу після BYE: shutdown() сам дочекається черги (недовго) і лише тоді завершить Steam
	var q := Pair.new()
	q.open()
	q.connect_both()
	q.fakes[0].send_delay_runs = 3
	q.transports[0].send(PackedByteArray([88]), true)
	q.transports[0].close()
	q.services[0].shutdown()
	q.services[1].poll()
	_check(q.transports[1].poll() == ([PackedByteArray([88])] as Array[PackedByteArray])
			and q.fakes[0].discarded_on_close == 0 and q.fakes[0].closed_sessions == ([GUEST_ID] as Array[int])
			and q.fakes[0].shutdown_calls == 1, "shutdown() досилає BYE, закриває сесію і завершує Steam")


func _test_close_limits() -> void:
	# Черга надійних не спорожнюється (напарник зник): сесію закриваємо за CLOSE_LINGER_POLLS викликів
	var p := Pair.new()
	p.open()
	p.connect_both()
	p.fakes[0].send_delay_runs = 100000
	p.transports[0].send(PackedByteArray([1]), true)
	p.transports[0].close()
	var polls := 0
	while p.services[0].is_closing(GUEST_ID) and polls < 1000:
		p.services[0].poll()
		polls += 1
	_check(polls == SteamService.CLOSE_LINGER_POLLS and p.fakes[0].closed_sessions == ([GUEST_ID] as Array[int]),
			"відкладене закриття не чекає довше CLOSE_LINGER_POLLS (%d викликів)" % polls)
	# Закриття до з'єднання — одразу
	var q := Pair.new()
	q.open()
	q.tick()
	q.transports[0].close()
	_check(not q.services[0].is_closing(GUEST_ID) and q.fakes[0].closed_sessions == ([GUEST_ID] as Array[int]),
			"транспорт, що не встиг з'єднатися, закриває сесію одразу")
	# Черга порожня одразу: однаково чекаємо CLOSE_MIN_POLLS, щоб щойно відданий пакет устиг піти
	var r := Pair.new()
	r.open()
	r.connect_both()
	r.transports[0].close()
	polls = 0
	while r.services[0].is_closing(GUEST_ID) and polls < 1000:
		r.services[0].poll()
		polls += 1
	_check(polls == SteamService.CLOSE_MIN_POLLS, "порожня черга: сесію закрито за CLOSE_MIN_POLLS викликів (%d)" % polls)
	q.collect(30)
	_check(q.connects[0] == 0 and not q.transports[0].is_peer_connected(), "закритий транспорт уже не з'єднується")


## Новий транспорт до того самого напарника (гра ще раз): починає з чистого аркуша.
func _test_reopen() -> void:
	var p := Pair.new()
	p.open()
	p.connect_both()
	p.fakes[0].send_delay_runs = 100000
	p.transports[0].send(PackedByteArray([1]), true)
	p.transports[0].close()
	p.transports[1].close()
	p.fakes[0].send_delay_runs = 0
	# Старий пакет (BYE минулої гри) лежить у черзі Steam: нова сесія не має його побачити
	p.fakes[0].inject(SteamTransport.CHANNEL_CONTROL, GUEST_ID, PackedByteArray([99]))
	_check(p.services[0].is_closing(GUEST_ID), "стара сесія ще чекає відкладеного закриття")
	p.connects = [0, 0]
	p.open()
	_check(not p.services[0].is_closing(GUEST_ID) and p.fakes[0].closed_sessions.has(GUEST_ID),
			"новий транспорт одразу закриває стару сесію")
	p.connect_both()
	p.transports[1].send(PackedByteArray([3]), true)
	var got := p.collect(40)
	_check(p.transports[0].is_peer_connected() and got[0] == ([PackedByteArray([3])] as Array[PackedByteArray])
			and p.connects == ([1, 1] as Array[int]), "нова сесія з'єдналась і не бачить пакетів старої")
	# Момент, коли спрацювало б відкладене закриття старої сесії, давно минув: нова жива, пакети ходять в обидва боки
	var closed_before: int = p.fakes[0].closed_sessions.count(GUEST_ID)
	p.collect(SteamService.CLOSE_LINGER_POLLS + 5)
	p.transports[0].send(PackedByteArray([4]), true)
	p.transports[0].send(PackedByteArray([5]), false)
	p.transports[1].send(PackedByteArray([6]), true)
	got = p.collect(5)
	_check(p.fakes[0].closed_sessions.count(GUEST_ID) == closed_before and not p.services[0].is_closing(GUEST_ID)
			and got[1] == ([PackedByteArray([4]), PackedByteArray([5])] as Array[PackedByteArray])
			and got[0] == ([PackedByteArray([6])] as Array[PackedByteArray]) and p.disconnects == ([0, 0] as Array[int]),
			"відкладене закриття старої сесії нову не рве: сесію вдруге не закрито, пакети ходять")


func _test_loss_and_reorder() -> void:
	var p := Pair.new()
	p.open()
	p.connect_both()
	p.fakes[0].drop_unreliable_every = 5
	p.fakes[0].reorder_unreliable_every = 3
	for i in 100:
		p.transports[0].send(PackedByteArray([i]), false)
		p.transports[0].send(PackedByteArray([200, i]), true)
	var got: Array = p.collect(2)[1]
	var unreliable: Array[int] = []
	var reliable: Array[int] = []
	for b: PackedByteArray in got:
		if b.size() == 2:
			reliable.append(b[1])
		else:
			unreliable.append(b[0])
	var expected: Array[int] = []
	expected.assign(range(100))
	var inversions := 0
	for i in range(1, unreliable.size()):
		if unreliable[i] < unreliable[i - 1]:
			inversions += 1
	_check(reliable == expected, "надійний канал: без втрат і в порядку, хоч ненадійний губить і переставляє")
	_check(unreliable.size() == 80 and inversions > 10, "ненадійний канал: 20 зі 100 загублено, є перестановки (%d)" % inversions)


## Найбільший пакет вводу гри має вміщатися в один пакет Steam без поділу на частини.
func _test_packet_size() -> void:
	var frames: Array[Dictionary] = []
	for i in NetProtocol.MAX_FRAMES_PER_PACKET:
		frames.append(NetProtocol.make_frame(NetProtocol.quantize_input(Sim.EMPTY_INPUT)))
	var biggest := NetProtocol.encode_input(0, frames)
	_check(biggest.size() == NetProtocol.input_packet_size(NetProtocol.MAX_FRAMES_PER_PACKET),
			"найбільший INPUT — %d байтів" % biggest.size())
	_check(biggest.size() <= SteamTransport.MAX_UNRELIABLE_SIZE,
			"найбільший INPUT (%d байтів) менший за MTU Steam (%d)" % [biggest.size(), SteamTransport.MAX_UNRELIABLE_SIZE])
	_check(NetProtocol.encode_ping(0, 0).size() <= SteamTransport.MAX_UNRELIABLE_SIZE
			and NetProtocol.encode_pong(0).size() <= SteamTransport.MAX_UNRELIABLE_SIZE, "PING і PONG теж ненадійні й малі")


func _test_lag_transport() -> void:
	var p := Pair.new()
	p.open()
	var now := [0]
	var lag := LagTransport.new(p.transports[0], 50.0, 0.0, 0.0)
	lag.clock = func() -> int: return now[0]
	var events := {"connected": 0, "disconnected": 0}
	lag.connected.connect(func() -> void: events.connected += 1)
	lag.disconnected.connect(func() -> void: events.disconnected += 1)
	for _t in 60:
		for service in p.services:
			service.poll()
		lag.poll()
		p.transports[1].poll()
	_check(lag.is_peer_connected() and events.connected == 1, "LagTransport поверх Steam: з'єднання й сигнал connected")
	lag.send(PackedByteArray([1]), true)
	lag.send(PackedByteArray([2]), false)
	now[0] = 49_000
	lag.poll()
	_check(p.transports[1].poll().is_empty(), "штучна затримка тримає пакети")
	now[0] = 50_000
	lag.poll()
	lag.flush()
	_check(p.transports[1].poll().size() == 2, "після затримки обидва пакети дійшли")
	lag.send(PackedByteArray([3]), true)
	lag.close()
	for _t in SteamService.CLOSE_MIN_POLLS + 1:
		p.services[0].poll()
	_check(p.transports[1].poll() == ([PackedByteArray([3])] as Array[PackedByteArray]) and not lag.is_peer_connected()
			and p.fakes[0].closed_sessions == ([GUEST_ID] as Array[int]), "close() досилає відкладене й закриває сесію Steam")


# --- NetSession поверх Steam ---

func _on_started(peer: Peer, seq: RoomSequence) -> void:
	peer.started += 1
	peer.flow = GameFlow.from_sequence(seq, peer.session.room_index)
	peer.session.rollback.begin(peer.flow)
	peer.source = RollbackFrameSource.new(peer.session, peer.local_input)


## Повна гра: дві сесії поверх SteamTransport, сесія Steam встановлюється із затримкою, ненадійний канал губить і
## переставляє пакети, відправлення затримується на кілька тіків. Rollback звіряє хеші підтверджених кадрів сам.
func _test_sessions() -> void:
	var seq := RoomSequence.build(RoomPool.new())
	var p := Pair.new()
	for fake: RefCounted in p.fakes:
		fake.session_delay_runs = 90
		fake.send_delay_runs = 2
		fake.drop_unreliable_every = 7
		fake.reorder_unreliable_every = 5
	p.open()
	var now := 0
	for t in WAIT_TICKS:
		now += TICK_USEC
		for i in 2:
			p.services[i].poll()
			p.transports[i].pump() # як SteamLobby у стані CONNECTING
		if p.transports[0].is_peer_connected() and p.transports[1].is_peer_connected():
			break
	_check(p.transports[0].is_peer_connected() and p.transports[1].is_peer_connected(), "транспорти з'єднані до старту сесій")
	var peers: Array[Peer] = []
	for i in 2:
		var peer := Peer.new()
		peer.session = NetSession.new(p.transports[i], i == 0, GODOT, DATA, 1, NetSession.AUTO_INPUT_DELAY)
		peer.session.use_rollback = i == 0
		peer.gen = ScriptedInput.new(8800 + i)
		peer.session.started.connect(_on_started.bind(peer, seq))
		peer.session.ended.connect(func(reason: int) -> void: peer.ended = reason)
		peers.append(peer)
	# Гість починає сесію на пів секунди раніше за хоста: його HELLO чекає в черзі Steam, а не губиться
	peers[1].session.start(now)
	for _t in 30:
		now += TICK_USEC
		for i in 2:
			p.services[i].poll()
		peers[1].session.update(now)
	_check(peers[1].session.state == NetSession.State.HANDSHAKE, "гість уже в рукостисканні, хост іще не почав")
	peers[0].session.start(now)
	var host := peers[0].session
	var guest := peers[1].session
	var guard := 0
	while guard < WAIT_TICKS * 4:
		guard += 1
		now += TICK_USEC
		for i in 2:
			p.services[i].poll()
			peers[i].session.update(now)
		if guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
			guest.set_role_cursor(Sim.HEAVY)
			guest.confirm_role()
		if host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
			host.set_role_cursor(Sim.LIGHT)
			host.confirm_role()
		for peer in peers:
			if peer.session.is_playing() and peer.source != null:
				peer.source.step(peer.flow)
		if peers[0].source != null and peers[1].source != null \
				and mini(peers[0].source.confirmed_frame(), peers[1].source.confirmed_frame()) >= PLAY_FRAMES:
			break
	_check(peers[0].started == 1 and peers[1].started == 1 and host.is_playing() and guest.is_playing(),
			"рукостискання, ролі й старт пройшли поверх Steam (стан хоста %d, гостя %d)" % [host.state, guest.state])
	if not (host.is_playing() and guest.is_playing()):
		return
	_check(host.local_role == Sim.LIGHT and guest.local_role == Sim.HEAVY and host.rollback != null
			and guest.rollback != null, "ролі зі START: хост — легкий, гість — важкий; режим rollback на обох")
	_check(mini(peers[0].source.confirmed_frame(), peers[1].source.confirmed_frame()) >= PLAY_FRAMES,
			"обидва ПК підтвердили %d кадрів (%d і %d за %d тіків)" % [PLAY_FRAMES, peers[0].source.confirmed_frame(),
			peers[1].source.confirmed_frame(), guard])
	_check(host.rollback.fault == RollbackNet.Fault.NONE and guest.rollback.fault == RollbackNet.Fault.NONE
			and peers[0].ended < 0 and peers[1].ended < 0, "розсинхрону й помилок сесії немає")
	_check(host.rollback.last_checked_frame >= PLAY_FRAMES - 60 and guest.rollback.last_checked_frame >= PLAY_FRAMES - 60,
			"хеші підтверджених кадрів звірено на обох ПК (до кадру %d / %d)" % [host.rollback.last_checked_frame,
			guest.rollback.last_checked_frame])
	var mine := host.rollback.local_hashes()
	var theirs := guest.rollback.local_hashes()
	var shared := 0
	var same := true
	for f: int in mine:
		if theirs.has(f):
			shared += 1
			same = same and mine[f] == theirs[f]
	_check(shared > 0 and same, "хеші стану на спільних підтверджених кадрах збігаються (%d кадрів)" % shared)
	_check(p.fakes[0].dropped_payloads.size() > 20 and host.rollback.packets_received > 100,
			"ненадійний канал справді губив пакети (%d), гра йшла" % p.fakes[0].dropped_payloads.size())
	_check(host.rtt_ms >= 0 and guest.rtt_ms >= 0, "RTT виміряно PING-ами через Steam (%d / %d мс)" % [host.rtt_ms, guest.rtt_ms])
	# Вихід хоста: BYE надійним каналом, транспорт закрито, гість дізнається причину, а не чекає тайм-аут
	host.close()
	_check(peers[0].ended == NetSession.End.LOCAL_QUIT and not p.transports[0].is_peer_connected(), "хост вийшов: сесію закрито")
	for _t in 30:
		now += TICK_USEC
		for i in 2:
			p.services[i].poll()
		guest.update(now)
	_check(peers[1].ended == NetSession.End.PARTNER_QUIT, "гість отримав BYE: напарник вийшов (причина %d)" % peers[1].ended)
	for _t in SteamService.CLOSE_LINGER_POLLS + 5:
		for i in 2:
			p.services[i].poll()
	_check(p.fakes[0].closed_sessions.has(GUEST_ID) and p.fakes[1].closed_sessions.has(HOST_ID)
			and not p.services[0].is_closing(GUEST_ID) and not p.services[1].is_closing(HOST_ID)
			and p.fakes[0].discarded_on_close == 0, "після гри сесії Steam закриті на обох ПК, BYE не викинуто")
	# Розриваємо цикли peer → session → сигнал → лямбда → peer
	for peer in peers:
		peer.source = null
		peer.session = null
