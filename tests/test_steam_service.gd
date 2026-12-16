extends SceneTree
## SteamService (обгортка над GodotSteam) і проба tools/steam_probe.gd — без Steam: замість синглтона плагіна
## підставний tests/fake_steam.gd. Справжній Steam у тестах не ініціалізується ніколи.
## Перевіряє: без start() і після невдалої ініціалізації все безпечно мовчить; лобі на двох, запрошення, сесія
## Networking Messages і сигнали лише з poll(); розбір «+connect_lobby»; журнал без повних SteamID; лік
## втрат/перестановок проби; дві проби одна проти одної обмінюються обома каналами; проба не лишається в чужому
## лобі, не приймає сесію й пакети від чужих, не створює два лобі, ігнорує запізнілі відповіді; журнал із ротацією
## й лімітом. Кадри проб женемо вручну — тест не залежить від реального часу.
## Запуск: godot --headless --path . --script res://tests/test_steam_service.gd

const FakeSteam := preload("res://tests/fake_steam.gd")
const Probe := preload("res://tools/steam_probe.gd")

const HOST_ID := 76561198000001234
const GUEST_ID := 76561198000005678
const STRANGER_ID := 76561198000009999
const PROBE_LOGS: Array[String] = ["user://test_steam_probe_host.log", "user://test_steam_probe_guest.log"]
## Скільки тіків ганяти дві проби (3 с гри).
const PROBE_TICKS := 180

var failures := 0
## Усі світи підставного Steam цього набору: наприкінці їх чистимо.
var _worlds: Array[Dictionary] = []


func _initialize() -> void:
	_test_idle_and_failed_init()
	_test_helpers()
	_test_lobby_and_messages()
	_test_probe_stats()
	await _test_probes()
	for world in _worlds:
		FakeSteam.dispose_world(world) # світ і підставні гравці тримають одне одного
	_worlds.clear()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _world() -> Dictionary:
	var world := {}
	_worlds.append(world)
	return world


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)


func _test_idle_and_failed_init() -> void:
	var idle := SteamService.new()
	idle.poll()
	idle.create_lobby(2)
	idle.join_lobby(1)
	idle.leave_lobby(1)
	idle.open_invite_dialog(1)
	idle.shutdown()
	_check(not idle.active and idle.reason == SteamService.REASON_NOT_STARTED, "без start() Steam неактивний")
	_check(idle.my_id() == 0 and idle.my_name() == "" and idle.lobby_members(1).is_empty()
			and idle.receive(0, 8).is_empty() and idle.send(1, PackedByteArray([1]), 0, 0) == 0
			and idle.session_info(1).is_empty() and not idle.accept_session(1) and not idle.overlay_enabled(),
			"без start() усі методи безпечно повертають порожнє")

	var world := _world()
	var fake := FakeSteam.new(world, HOST_ID, "host")
	fake.init_status = 2
	fake.init_verbal = "no steam client"
	var failed := SteamService.new()
	_check(not failed.start(SteamService.TEST_APP_ID, fake), "start() повертає false, коли клієнт Steam не запущено")
	_check(not failed.active and failed.reason == SteamService.REASON_INIT_FAILED and failed.init_status == 2
			and failed.reason_detail == "no steam client", "причина й пояснення невдалої ініціалізації збережені")
	failed.poll()
	failed.shutdown()
	_check(fake.callback_runs == 0 and fake.shutdown_calls == 0 and failed.my_id() == 0,
			"після невдалої ініціалізації Steam більше не чіпаємо")


func _test_helpers() -> void:
	_check(SteamService.launch_lobby_id(PackedStringArray(["--path", ".", "+connect_lobby", "109775240000000001"]))
			== 109775240000000001, "+connect_lobby <id> розбирається")
	_check(SteamService.launch_lobby_id(PackedStringArray(["+connect_lobby"])) == 0
			and SteamService.launch_lobby_id(PackedStringArray(["+connect_lobby", "abc"])) == 0
			and SteamService.launch_lobby_id(PackedStringArray()) == 0, "без номера лобі — 0")
	_check(SteamService.short_id(HOST_ID) == "…1234", "SteamID скорочується до 4 цифр")
	var redacted := SteamService.redact("#1 P2P steamid:%d 203.0.113.7:27015 end 5003" % HOST_ID)
	_check(redacted.find(str(HOST_ID)) < 0 and redacted.find("203.0.113") < 0 and redacted.find("…1234") >= 0
			and redacted.find("5003") >= 0, "redact прибирає SteamID та IP, короткі числа лишає: %s" % redacted)
	var v6 := SteamService.redact("peer [2001:db8::1f]:27015 and fe80::1 gone")
	_check(v6.find("2001") < 0 and v6.find("db8") < 0 and v6.find("fe80") < 0 and v6.find("gone") >= 0,
			"redact прибирає IPv6: %s" % v6)
	var steam3 := SteamService.redact("P2P [U:1:123456] vs [U:1:1234567890] end")
	_check(steam3.find("123456") < 0 and steam3.find("[U:1:…]") >= 0 and steam3.find("end") >= 0,
			"redact прибирає Steam3 ID: %s" % steam3)
	var paths := SteamService.redact("dir /Users/somebody/Library/Steam and C:\\Users\\Some Body\\Steam and /home/tux/.steam")
	_check(paths.find("somebody") < 0 and paths.find("Some") < 0 and paths.find("tux") < 0 and paths.find("Library/Steam") >= 0,
			"redact прибирає ім'я користувача ОС зі шляхів: %s" % paths)
	_check(SteamService.pop_name((0x66 << 16) | (0x72 << 8) | 0x61) == "fra" and SteamService.pop_name(0) == "",
			"код реле розпаковується в літери")


func _test_lobby_and_messages() -> void:
	var world := _world()
	var host_fake := FakeSteam.new(world, HOST_ID, "host")
	var guest_fake := FakeSteam.new(world, GUEST_ID, "guest")
	var host := SteamService.new()
	var guest := SteamService.new()
	_check(host.start(SteamService.TEST_APP_ID, host_fake) and guest.start(SteamService.TEST_APP_ID, guest_fake),
			"start() з підставним Steam успішний")
	_check(host.start(SteamService.TEST_APP_ID, host_fake) and host_fake.init_calls == 1, "повторний start() не ініціалізує вдруге")
	_check(host.active and host.reason == "" and host.my_id() == HOST_ID and host.my_name() == "host"
			and host.name_of(GUEST_ID) == "guest", "стан і нік після ініціалізації")

	var events: Array = []
	host.lobby_created.connect(func(result: int, id: int) -> void: events.append(["created", result, id]))
	host.lobby_joined.connect(func(id: int, response: int) -> void: events.append(["host_joined", id, response]))
	host.lobby_members_changed.connect(func(id: int, who: int, state: int) -> void: events.append(["member", who, state]))
	host.session_requested.connect(func(who: int) -> void: events.append(["request", who]))
	guest.join_requested.connect(func(id: int, friend: int) -> void: events.append(["invite", id, friend]))
	guest.lobby_joined.connect(func(id: int, response: int) -> void: events.append(["guest_joined", id, response]))

	host.create_lobby(2)
	_check(events.is_empty(), "сигнали не випромінюються поза poll()")
	host.poll()
	_check(events.size() == 2 and events[0][0] == "created" and events[0][1] == SteamService.RESULT_OK
			and events[1][0] == "host_joined", "lobby_created і lobby_joined приходять у poll()")
	var lobby: int = events[0][2]
	_check(host.set_lobby_data(lobby, "game", "bigtopduo") and not guest.set_lobby_data(lobby, "game", "x")
			and guest.lobby_data(lobby, "game") == "bigtopduo", "мітку лобі ставить лише власник, гість її читає")
	host.open_invite_dialog(lobby)
	_check(host_fake.invite_dialogs == [lobby], "діалог запрошення відкрито для цього лобі")

	events.clear()
	guest_fake.simulate_invite_accepted(lobby, HOST_ID)
	guest.poll()
	_check(events == [["invite", lobby, HOST_ID]], "join_requested доходить до гостя")
	guest.join_lobby(lobby)
	guest.poll()
	host.poll()
	_check(events.has(["guest_joined", lobby, SteamService.LOBBY_ENTER_OK]) and events.has(["member", GUEST_ID, 1]),
			"гість увійшов, хост побачив нового учасника")
	_check(host.lobby_members(lobby) == ([HOST_ID, GUEST_ID] as Array[int]) and guest.lobby_owner(lobby) == HOST_ID,
			"учасники й власник лобі")

	# Networking Messages: перший пакет гостя чекає, доки хост прийме сесію
	events.clear()
	var payload := PackedByteArray([7, 8, 9])
	_check(guest.send(HOST_ID, payload, SteamService.SEND_UNRELIABLE_NO_NAGLE, 0) == SteamService.RESULT_OK, "send приймає пакет")
	_check(host.receive(0, 8).is_empty(), "до прийняття сесії пакетів немає")
	host.poll()
	_check(events == [["request", GUEST_ID]], "session_requested від гостя")
	_check(host.accept_session(GUEST_ID), "сесію прийнято")
	var got := host.receive(0, 8)
	_check(got.size() == 1 and got[0].payload == payload and got[0].identity == GUEST_ID, "пакет дійшов із SteamID відправника")
	guest.send(HOST_ID, payload, SteamService.SEND_RELIABLE, 1)
	_check(host.receive(0, 8).is_empty() and host.receive(1, 8).size() == 1, "канали не змішуються")
	var info := host.session_info(GUEST_ID)
	_check(int(info.connection_state) == SteamService.CONNECTION_CONNECTED
			and int(info.info_flags) & SteamService.INFO_FLAG_RELAYED != 0, "стан сесії: з'єднано, через реле")

	host.shutdown()
	_check(not host.active and host_fake.shutdown_calls == 1, "shutdown завершує роботу зі Steam")
	host_fake.simulate_invite_accepted(lobby, GUEST_ID)
	var events_before := events.size()
	var runs_before := host_fake.callback_runs
	host.poll()
	_check(events.size() == events_before and host_fake.callback_runs == runs_before, "після shutdown колбеки не женемо")


func _test_probe_stats() -> void:
	var stats: RefCounted = Probe.SeqStats.new()
	for seq: int in [0, 1, 2, 4, 3, 3, 7]: # 4 раніше за 3, дублікат 3, 5 і 6 загублено
		stats.add(seq)
	_check(stats.received == 6 and stats.duplicates == 1 and stats.reordered == 1 and stats.expected() == 8
			and stats.lost() == 2 and is_equal_approx(stats.loss_percent(), 25.0), "лік ненадійних: втрати, перестановки, дублікати")
	var late: RefCounted = Probe.SeqStats.new()
	for seq: int in [100, 101, 102]:
		late.add(seq)
	_check(late.lost() == 0 and late.expected() == 3, "лік починається з першого побаченого номера")
	var long: RefCounted = Probe.SeqStats.new()
	for seq in 20000:
		if seq % 100 != 50:
			long.add(seq)
	_check(long.lost() == 200 and long.duplicates == 0 and long.received == 19800, "довга серія: 1% втрат")
	var order: RefCounted = Probe.OrderStats.new()
	for seq: int in [0, 1, 2, 4, 5]:
		order.add(seq)
	_check(order.received == 5 and order.out_of_order == 1, "надійні: пропуск номера видно")


# --- Проба на підставному Steam: кадри женемо вручну, рушій вузли не обробляє (PROCESS_MODE_DISABLED) ---

func _make_probe(fake: RefCounted, log_path: String) -> Control:
	var probe: Control = Probe.new()
	probe.backend = fake
	probe.log_path = log_path
	probe.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(probe)
	return probe


func _press(probe: Control, keycode: Key) -> void:
	var key := InputEventKey.new()
	key.physical_keycode = keycode
	key.pressed = true
	probe._unhandled_key_input(key)


## Один тік гри для всіх проб: спершу надсилання, потім приймання — як _physics_process і _process у рушії.
func _pump(probes: Array, ticks: int) -> void:
	for _tick in ticks:
		for probe: Control in probes:
			probe._physics_process(0.0)
		for probe: Control in probes:
			probe._process(0.0)


func _packet(type: int, seq: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(Probe.PACKET_SIZE)
	bytes.encode_u8(0, type)
	bytes.encode_u32(1, seq)
	return bytes


func _remove_logs(paths: Array[String]) -> void:
	for path in paths:
		for file: String in [path, SteamLog.history_path(path, 1), SteamLog.history_path(path, 2)]:
			if FileAccess.file_exists(file):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(file))


func _test_probes() -> void:
	_remove_logs(PROBE_LOGS)
	var world := _world()
	var host_fake := FakeSteam.new(world, HOST_ID, "hostnick")
	var guest_fake := FakeSteam.new(world, GUEST_ID, "guestnick")
	var stranger_fake := FakeSteam.new(world, STRANGER_ID, "stranger")
	guest_fake.drop_unreliable_every = 10
	var host := _make_probe(host_fake, PROBE_LOGS[0])
	var guest := _make_probe(guest_fake, PROBE_LOGS[1])
	await process_frame # _ready вузлів спрацьовує, коли дерево запущене
	_check(host.is_node_ready() and host.service.active and guest.service.active, "проби стартували з підставним Steam")
	_pump([host, guest], 5)
	_check(host._tx_seq == 0 and host_fake.create_calls == 0, "без лобі й напарника проба нічого не шле")

	# Чуже лобі: без мітки нашої гри гість із нього виходить
	stranger_fake.createLobby(1, 2)
	stranger_fake.run_callbacks()
	var foreign: int = world.lobbies.keys()[0]
	stranger_fake.setLobbyData(foreign, "game", "othergame")
	guest._request_join(foreign)
	guest._request_join(foreign)
	_check(guest_fake.join_calls == 1, "повторний запит входу, поки Steam не відповів, не шлеться")
	_pump([host, guest], 3)
	_check(guest.lobby_id == 0 and guest.peer_id == 0 and not world.lobbies[foreign].members.has(GUEST_ID)
			and guest.last_event.find("NOT OURS") >= 0, "із чужого лобі (мітка не наша) гість вийшов: %s" % guest.last_event)

	# Невдалий вхід: лобі не існує; після цього можна пробувати знову
	guest._request_join(424242)
	_pump([guest], 2)
	_check(guest.lobby_id == 0 and guest._pending == Probe.Pending.NONE and guest.last_event.find("FAILED") >= 0,
			"невдалий вхід у лобі: проба вільна для нової спроби")

	# H двічі: одне лобі з міткою й діалог запрошення
	_press(host, KEY_H)
	_press(host, KEY_H)
	_pump([host], 2)
	var first_lobby: int = host.lobby_id
	_check(host_fake.create_calls == 1 and first_lobby != 0 and host_fake.invite_dialogs == [first_lobby] and host.overlay_seen
			and host_fake.getLobbyData(first_lobby, "game") == "bigtopduo", "H (навіть двічі): одне лобі з міткою й діалог запрошення")
	_check(host.peer_id == 0 and host._tx_seq == 0, "поки гостя немає — обміну немає")

	# Чужий стукає до хоста, який ще сам у лобі: сесію не приймаємо й закриваємо
	stranger_fake.sendMessageToUser(HOST_ID, _packet(Probe.TYPE_DATA, 0), 1, 0)
	_pump([host], 2)
	_check(host.ignored_requests == 1 and host_fake.closed_sessions == [STRANGER_ID] and host.peer_id == 0
			and host_fake.receiveMessagesOnChannel(0, 8).is_empty(), "запит сесії від не-учасника лобі відхилено й закрито")

	# Запізнілий вхід: гість попросив увійти й одразу відмовився (L) — відповідь Steam ігноруємо й виходимо з лобі
	guest._request_join(first_lobby)
	_press(guest, KEY_L)
	_pump([host, guest], 3)
	_check(guest.lobby_id == 0 and not world.lobbies[first_lobby].members.has(GUEST_ID) and host.peer_id == 0,
			"запізнілий lobby_joined після виходу проігноровано")

	# Основний шлях: запрошення → вхід → обмін обома каналами
	guest_fake.simulate_invite_accepted(first_lobby, HOST_ID)
	_pump([host, guest], PROBE_TICKS)
	_check(guest.lobby_id == first_lobby and host.peer_id == GUEST_ID and guest.peer_id == HOST_ID, "обидві проби в лобі й бачать одна одну")
	_check(guest._rx.received > PROBE_TICKS - 10 and guest._rx.received == guest._rx.expected() and guest._rx.reordered == 0,
			"гість отримав ненадійні пакети хоста без втрат (%d)" % guest._rx.received)
	var lost_data := 0
	for bytes in guest_fake.dropped_payloads:
		if bytes.decode_u8(0) == Probe.TYPE_DATA and bytes.decode_u32(1) < host._rx.max_seq:
			lost_data += 1
	_check(lost_data > 0 and host._rx.lost() == lost_data,
			"хост порахував загублені DATA-пакети гостя точно (%d з %d)" % [host._rx.lost(), lost_data])
	_check(host._rtt_count > 0 and guest._rtt_count > 0 and host.bad_pongs == 0, "RTT виміряно власним ping/pong")
	_check(host._rx_reliable.received >= 2 and guest._rx_reliable.received >= 2 and host._rx_reliable.out_of_order == 0
			and guest._rx_reliable.out_of_order == 0, "надійні пакети дійшли по порядку")
	_check(host._send_failures == 0 and host.session_failures == 0 and host.dropped_sender == 0 and host.dropped_short == 0
			and host.dropped_type == 0, "без помилок надсилання й відкинутих пакетів")
	_check(host._report.find("relayed=yes") >= 0 and host._report.find("relay_pop=fra") >= 0
			and host._report.find("dropped sender/short/type=0/0/0") >= 0, "звіт показує реле й лічильники відкинутого: %s" % host._report)

	# Чужий відправник, хибний тип поля, закороткий вміст, невідомий тип — відкидаємо й рахуємо; лік пакетів не псується
	var received_before: int = host._rx.received
	host_fake.inject(0, STRANGER_ID, _packet(Probe.TYPE_DATA, 999999))
	host_fake.inject(0, null, _packet(Probe.TYPE_DATA, 999998))
	host_fake.inject(0, GUEST_ID, PackedByteArray([1, 2, 3]))
	host_fake.inject(0, GUEST_ID, "not bytes")
	host_fake.inject(0, GUEST_ID, _packet(77, 0))
	host_fake.inject(0, GUEST_ID, _packet(Probe.TYPE_PONG, 0)) # час 0: pong не наш
	host._process(0.0)
	_check(host.bad_pongs == 1, "pong, якого не просили, у RTT не йде")
	_check(host.dropped_sender == 2 and host.dropped_short == 2 and host.dropped_type == 1 and host._rx.received == received_before
			and host._rx.max_seq < 999998, "пакети від чужого, закороткі й невідомого типу відкинуто й пораховано")
	stranger_fake.sendMessageToUser(HOST_ID, _packet(Probe.TYPE_DATA, 0), 1, 0)
	_pump([host, guest], 2)
	_check(host.ignored_requests == 2 and host_fake.closed_sessions.count(STRANGER_ID) == 2 and host.peer_id == GUEST_ID,
			"запит сесії від чужого під час гри відхилено, напарник лишився")
	_pump([host, guest], Probe.REPORT_EVERY_TICKS)
	_check(host._report.find("ignored_req=2") >= 0 and host._report.find("dropped sender/short/type=2/2/1") >= 0,
			"лічильники відкинутого є у звіті: %s" % host._report)

	# Екран: ніки скорочено, шляху з домашньою текою немає
	var screen: String = host._screen_text()
	_check(screen.find("hostnick") < 0 and screen.find("guestnick") < 0 and screen.find("gu…") >= 0
			and screen.find(OS.get_user_data_dir()) < 0 and screen.find(PROBE_LOGS[0]) >= 0, "на екрані немає повних ніків і домашньої теки")

	# Хост виходить (L) і створює лобі знову; гість заходить у нове
	_press(host, KEY_L)
	_pump([host, guest], 2)
	_check(host.lobby_id == 0 and host.peer_id == 0 and guest.peer_id == 0, "L: хост вийшов, обмін зупинено з обох боків")
	_press(guest, KEY_L)
	host_fake.enter_before_created = true # цього разу lobby_joined приходить раніше за lobby_created
	_press(host, KEY_H)
	_pump([host, guest], 2)
	_check(host.lobby_id != 0 and host.lobby_id != first_lobby and host_fake.create_calls == 2
			and host_fake.getLobbyData(host.lobby_id, "game") == "bigtopduo" and host_fake.invite_dialogs.size() == 2
			and host._pending == Probe.Pending.NONE, "лобі створено вдруге (lobby_joined раніше за lobby_created)")
	guest._request_join(host.lobby_id)
	_pump([host, guest], 30)
	_check(guest.lobby_id == host.lobby_id and host.peer_id == GUEST_ID and guest._rx.received >= 25 and guest._rx.first_seq == 0,
			"у новому лобі обмін почався з нуля")

	host._finish()
	guest._process(0.0)
	_check(guest.peer_id == 0 and host_fake.shutdown_calls == 1, "хост вийшов: гість зупинив обмін")
	guest._finish()
	for path in PROBE_LOGS:
		var text := FileAccess.get_file_as_string(path)
		_check(text.find("exchange started") >= 0 and text.find("steam probe end") >= 0, "журнал %s записано" % path)
		_check(text.find(str(HOST_ID)) < 0 and text.find(str(GUEST_ID)) < 0 and text.find(str(STRANGER_ID)) < 0
				and text.find(str(first_lobby)) < 0 and text.find("203.0.113") < 0 and text.find("nick") < 0,
				"у журналі %s немає повних SteamID, номера лобі, адрес і ніків" % path)
	var host_log := FileAccess.get_file_as_string(PROBE_LOGS[0])
	_check(host_log.find("first message shape: identity int (17 digits), payload PackedByteArray (length 40)") >= 0,
			"форму першого повідомлення записано без значень")
	host.free()
	guest.free()

	# Журнал: попередній запуск лишається як *.1.log; ліміт розміру зупиняє запис; однотипні рядки обмежено
	var third := _make_probe(FakeSteam.new(world, HOST_ID, "hostnick"), PROBE_LOGS[0])
	third.log_limit_bytes = 2000
	await process_frame
	var previous := FileAccess.get_file_as_string(SteamLog.history_path(PROBE_LOGS[0], 1))
	_check(previous == host_log and not previous.is_empty(), "попередній журнал збережено як *.1.log")
	for i in 50:
		third._on_session_failed(5003, STRANGER_ID, 5, "timeout 203.0.113.7:27015")
	var failed_lines := FileAccess.get_file_as_string(PROBE_LOGS[0]).count("SESSION FAILED")
	_check(failed_lines == Probe.LIMITED_LINES and third.session_failures == 50, "однотипних рядків у журналі не більше ліміту (%d)" % failed_lines)
	for i in 100:
		third._log("filler line %d" % i)
	var limited := FileAccess.get_file_as_string(PROBE_LOGS[0])
	_check(limited.find("LOG SIZE LIMIT REACHED") >= 0 and limited.length() < 2400 and third.log_file == null,
			"запис у журнал зупинено на ліміті розміру (%d)" % limited.length())
	third._finish()
	third.free()
	_remove_logs(PROBE_LOGS)
	FakeSteam.dispose_world(world)
