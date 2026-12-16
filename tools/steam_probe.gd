extends Control
## Технічна проба Steam (інструмент розробника, не частина гри): чи працюють на двох ПК ініціалізація Steam,
## лобі на двох із запрошенням через оверлей і Steam Networking Messages (ненадійний і надійний канали).
## Запуск: godot --path . -- --steam-probe     (або з експортованої збірки: DuoSteamProbe.exe -- --steam-probe)
##         додатково: --steam-probe-join <id лобі> — одразу ввійти в лобі за номером.
## Тексти англійською прямо в коді: це екран розробника, файл лежить у tools/ і в гру не входить.
## Увесь доступ до Steam — через SteamService. Журнал: user://steam_probe.log (попередні запуски —
## steam_probe.1.log … .8.log; автоматичний запуск пише в steam_probe.auto.log, див. SteamLog); SteamID і номер лобі в ньому скорочено до 4 цифр, ніків і адрес немає.
##
## Правила безпеки, які має повторити код гри: у лобі лишаємось, лише якщо воно наше (власне або з міткою
## game=bigtopduo); сесію Networking Messages приймаємо лише від напарника з лобі, решту закриваємо; пакети не від
## напарника, закороткі чи невідомого типу відкидаємо й рахуємо.

const DEFAULT_LOG_PATH := "user://steam_probe.log"
## Мітка нашої гри в метаданих лобі: на AppID 480 (Spacewar) сидять чужі ігри, своє лобі впізнаємо за нею.
const LOBBY_TAG_KEY := "game"
const LOBBY_TAG := "bigtopduo"
## Місць у лобі: гра на двох.
const LOBBY_SIZE := 2
## Канали Networking Messages: ненадійний (як ввід у грі) і надійний (як керування).
const CHANNEL_UNRELIABLE := 0
const CHANNEL_RELIABLE := 1
## Розмір ненадійного пакета, байтів: приблизно як пакет вводу гри з надлишком.
const PACKET_SIZE := 40
## Найменший пакет, який можна розібрати: тип + номер + час.
const HEADER_SIZE := 13
## Раз на скільки тіків (60 Гц) слати ping для виміру RTT і надійний пакет.
const PING_EVERY_TICKS := 15
const RELIABLE_EVERY_TICKS := 60
## Раз на скільки тіків писати підсумковий рядок у журнал.
const REPORT_EVERY_TICKS := 60
## Скільки пакетів забирати за один виклик і скільки викликів на кадр щонайбільше.
const RECEIVE_BATCH := 64
const RECEIVE_ROUNDS := 8
## Pong, що прийшов пізніше за стільки мкс після ping, у RTT не йде.
const MAX_RTT_USEC := 10_000_000
## Скільки останніх ping пам'ятати, щоб звірити з ними pong.
const PING_MEMORY := 64
## Найбільший розмір журналу, байтів: далі запис у файл зупиняється (щосекундний звіт — це ~1,5 МБ за годину).
const DEFAULT_LOG_LIMIT_BYTES := 5 * 1024 * 1024
## Скільки однотипних тривожних рядків (чужий запит сесії, збій сесії) писати в журнал; далі — лише лічильник.
const LIMITED_LINES := 10
## Скільки символів ніка показувати на екрані: скріншотами проби діляться.
const NAME_CHARS := 2
## Скільки символів останньої події вміщається в рядок екрана (повний текст — у журналі).
const LAST_EVENT_CHARS := 100
const ARG_JOIN := "--steam-probe-join"

enum { TYPE_DATA = 1, TYPE_PING = 2, TYPE_PONG = 3, TYPE_RELIABLE = 4 }
## Чого чекаємо від Steam: нічого, створення лобі (H) чи входу в лобі (запрошення, V, аргумент запуску).
enum Pending { NONE, CREATE, JOIN }


## Лік ненадійних пакетів за номерами: отримано, загублено, переставлено, дублікати.
class SeqStats:
	extends RefCounted
	## Скільки номерів пам'ятати для пошуку дублікатів.
	const WINDOW := 2048

	var received := 0
	var duplicates := 0
	## Прийшов пізніше за пакет із більшим номером.
	var reordered := 0
	var first_seq := -1
	var max_seq := -1
	var _seen := {}

	func add(seq: int) -> void:
		if _seen.has(seq):
			duplicates += 1
			return
		_seen[seq] = true
		received += 1
		if first_seq < 0:
			first_seq = seq
			max_seq = seq
			return
		if seq < max_seq:
			reordered += 1
			first_seq = mini(first_seq, seq)
		else:
			max_seq = seq
		if _seen.size() > WINDOW * 2:
			for k: int in _seen.keys(): # порядок ключів не важливий: лише викидаємо старі
				if k < max_seq - WINDOW:
					_seen.erase(k)

	## Скільки пакетів мало прийти за номерами (від першого до найбільшого побаченого).
	func expected() -> int:
		return 0 if first_seq < 0 else max_seq - first_seq + 1

	## Скільки не прийшло (пакет, що ще в дорозі не в порядку, рахується загубленим, доки не прийде).
	func lost() -> int:
		return maxi(0, expected() - received)

	func loss_percent() -> float:
		return 0.0 if expected() == 0 else 100.0 * lost() / expected()


## Порядок надійних пакетів: мають іти рівно один за одним.
class OrderStats:
	extends RefCounted
	var received := 0
	var out_of_order := 0
	var _next := -1

	func add(seq: int) -> void:
		received += 1
		if _next >= 0 and seq != _next:
			out_of_order += 1
		_next = seq + 1


var service := SteamService.new()
## Куди писати журнал; тест підставляє свій файл.
var log_path := DEFAULT_LOG_PATH
var log_limit_bytes := DEFAULT_LOG_LIMIT_BYTES
## Підставний Steam для тесту (tests/fake_steam.gd); null — справжній плагін.
var backend: Object
var label: Label
var log_file: FileAccess
var lobby_id := 0
## SteamID напарника в лобі (0 — ще сам).
var peer_id := 0
var self_test := false
var overlay_seen := false
var session_failures := 0
## Запити сесії не від напарника: відхилено й закрито.
var ignored_requests := 0
## Відкинуті вхідні пакети за причинами: не від напарника, закороткі, невідомого типу; pong із хибним часом.
var dropped_sender := 0
var dropped_short := 0
var dropped_type := 0
var bad_pongs := 0
var last_event := ""

var _pending := Pending.NONE
var _pending_lobby := 0
var _tick := 0
var _started_ticks := 0
var _tx_seq := 0
var _tx_reliable_seq := 0
var _tx_ping_seq := 0
var _send_failures := 0
var _rx := SeqStats.new()
var _rx_reliable := OrderStats.new()
var _rx_second := 0
var _rtt_second: Array[float] = []
var _rtt_count := 0
var _rtt_sum := 0.0
var _rtt_last := -1.0
var _gap_max_second := 0.0
var _last_received_usec := 0
## Час відправлення недавніх ping за номером.
var _ping_times := {}
var _info := {}
var _report := ""
var _log_bytes := 0
var _limited := {}
var _message_shape_logged := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var back := ColorRect.new()
	back.color = Color(0.05, 0.05, 0.1)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	label = Label.new()
	label.position = Vector2(48, 36)
	label.add_theme_font_size_override("font_size", 28)
	add_child(label)
	DisplayServer.window_set_title("Steam probe")
	get_tree().auto_accept_quit = false

	_open_log()
	_started_ticks = Time.get_ticks_msec()
	_log("steam probe start: godot %s, os %s, renderer %s, godotsteam %s" % [Engine.get_version_info().string,
			OS.get_name(), str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
			SteamService.plugin_version() if SteamService.plugin_present() else "(no plugin)"])
	if service.start(SteamService.TEST_APP_ID, backend):
		_log("steam init ok: app %d, me %s, overlay_enabled=%s" % [SteamService.TEST_APP_ID,
				SteamService.short_id(service.my_id()), service.overlay_enabled()])
		service.lobby_created.connect(_on_lobby_created)
		service.lobby_joined.connect(_on_lobby_joined)
		service.join_requested.connect(_on_join_requested)
		service.lobby_members_changed.connect(_on_lobby_members_changed)
		service.session_requested.connect(_on_session_requested)
		service.session_failed.connect(_on_session_failed)
		service.overlay_toggled.connect(_on_overlay_toggled)
		_join_from_launch()
	else:
		_log("steam unavailable: %s (status %d) %s" % [service.reason, service.init_status,
				SteamService.redact(service.reason_detail)])


## Запрошення, прийняте до запуску: «+connect_lobby <id>» від Steam або наш --steam-probe-join <id>.
func _join_from_launch() -> void:
	var args := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	var target := SteamService.launch_lobby_id(args)
	if target == 0:
		target = SteamService.launch_lobby_id(service.launch_command_line().split(" ", false))
	var at := args.find(ARG_JOIN)
	if target == 0 and at >= 0 and at + 1 < args.size() and args[at + 1].is_valid_int():
		target = args[at + 1].to_int()
	if target != 0:
		_log("launch: join lobby %s" % SteamService.short_id(target))
		_request_join(target)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_finish()
		get_tree().quit()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_ESCAPE:
			_finish()
			get_tree().quit()
		KEY_H:
			_request_create()
		KEY_I:
			if lobby_id != 0:
				_log("open invite dialog (overlay_enabled=%s)" % service.overlay_enabled())
				service.open_invite_dialog(lobby_id)
		KEY_C:
			if lobby_id != 0:
				DisplayServer.clipboard_set(str(lobby_id))
				_log("lobby id copied to clipboard")
		KEY_V:
			var text := DisplayServer.clipboard_get().strip_edges()
			if text.is_valid_int() and text.to_int() > 0:
				_request_join(text.to_int())
		KEY_L:
			_leave_lobby()
		KEY_S:
			if service.active and lobby_id == 0 and _pending == Pending.NONE:
				self_test = not self_test
				_set_peer(service.my_id() if self_test else 0)
				_log("self test (messages to own SteamID): %s" % self_test)


func _process(_delta: float) -> void:
	service.poll()
	if peer_id != 0:
		_receive(CHANNEL_UNRELIABLE)
		_receive(CHANNEL_RELIABLE)
	label.text = _screen_text()


func _physics_process(_delta: float) -> void:
	_tick += 1
	if peer_id != 0:
		_send(TYPE_DATA, _tx_seq, Time.get_ticks_usec(), false)
		_tx_seq += 1
		if _tick % PING_EVERY_TICKS == 0:
			var ping_time := Time.get_ticks_usec()
			_ping_times[_tx_ping_seq] = ping_time
			_ping_times.erase(_tx_ping_seq - PING_MEMORY)
			_send(TYPE_PING, _tx_ping_seq, ping_time, false)
			_tx_ping_seq += 1
		if _tick % RELIABLE_EVERY_TICKS == 0:
			_send(TYPE_RELIABLE, _tx_reliable_seq, Time.get_ticks_usec(), true)
			_tx_reliable_seq += 1
		if _tick % REPORT_EVERY_TICKS == 0:
			_write_report()


# --- Пакети: [0] тип, [1..4] номер u32, [5..12] час відправника u64 (мкс), далі нулі до PACKET_SIZE ---

func _send(type: int, seq: int, time_usec: int, reliable: bool) -> void:
	var bytes := PackedByteArray()
	bytes.resize(PACKET_SIZE)
	bytes.encode_u8(0, type)
	bytes.encode_u32(1, seq)
	bytes.encode_u64(5, time_usec)
	var flags := SteamService.SEND_RELIABLE if reliable else SteamService.SEND_UNRELIABLE_NO_NAGLE
	var channel := CHANNEL_RELIABLE if reliable else CHANNEL_UNRELIABLE
	var result := service.send(peer_id, bytes, flags | SteamService.SEND_AUTO_RESTART_BROKEN_SESSION, channel)
	if result != SteamService.RESULT_OK:
		_send_failures += 1
		if _send_failures == 1 or _send_failures % 600 == 0:
			_log("send failed: result %d (failures so far %d)" % [result, _send_failures])


func _receive(channel: int) -> void:
	for _round in RECEIVE_ROUNDS:
		var messages := service.receive(channel, RECEIVE_BATCH)
		for message: Dictionary in messages:
			_on_message(message)
		if messages.size() < RECEIVE_BATCH:
			return


## Одне вхідне повідомлення: спершу перевірки (відправник — напарник, розмір), потім розбір.
func _on_message(message: Dictionary) -> void:
	var identity: Variant = message.get("identity")
	var payload: Variant = message.get("payload")
	if not _message_shape_logged:
		_message_shape_logged = true
		_log("first message shape: identity %s, payload %s, keys %s" % [_shape(identity), _shape(payload),
				str(message.keys())])
	if not (identity is int or identity is String) or int(identity) != peer_id:
		dropped_sender += 1
		return
	if not payload is PackedByteArray or (payload as PackedByteArray).size() < HEADER_SIZE:
		dropped_short += 1
		return
	var bytes: PackedByteArray = payload
	_on_packet(bytes.decode_u8(0), bytes.decode_u32(1), bytes.decode_u64(5), int(message.get("time_received", 0)))


## Тип і розмір значення без самого значення: щоб із журналу було видно формат полів плагіна.
static func _shape(value: Variant) -> String:
	var kind := type_string(typeof(value))
	if value is int:
		return "%s (%d digits)" % [kind, str(value).length()]
	if value is String or value is PackedByteArray or value is Array or value is Dictionary:
		return "%s (length %d)" % [kind, value.size() if not value is String else (value as String).length()]
	return kind


func _on_packet(type: int, seq: int, time_usec: int, received_usec: int) -> void:
	match type:
		TYPE_DATA:
			_rx.add(seq)
			_rx_second += 1
			if _last_received_usec != 0 and received_usec > _last_received_usec:
				_gap_max_second = maxf(_gap_max_second, (received_usec - _last_received_usec) / 1000.0)
			_last_received_usec = maxi(_last_received_usec, received_usec)
		TYPE_PING:
			_send(TYPE_PONG, seq, time_usec, false)
		TYPE_PONG:
			# pong має повторити номер і час нашого недавнього ping; інше — сміття, у RTT не йде
			var rtt_usec := Time.get_ticks_usec() - time_usec
			if _ping_times.get(seq, -1) != time_usec or rtt_usec < 0 or rtt_usec > MAX_RTT_USEC:
				bad_pongs += 1
				return
			var rtt := rtt_usec / 1000.0
			_rtt_second.append(rtt)
			_rtt_count += 1
			_rtt_sum += rtt
			_rtt_last = rtt
		TYPE_RELIABLE:
			var before := _rx_reliable.out_of_order
			_rx_reliable.add(seq)
			if _rx_reliable.out_of_order != before:
				_log_limited("reliable_order", "reliable out of order: got #%d" % seq)
		_:
			dropped_type += 1


# --- Лобі ---

## H: створити лобі. Поки Steam не відповів на попередній запит, новий не шлемо (подвійне натискання).
func _request_create() -> void:
	if not service.active or lobby_id != 0 or _pending != Pending.NONE:
		return
	_pending = Pending.CREATE
	_log("creating lobby (friends only, %d slots)" % LOBBY_SIZE)
	service.create_lobby(LOBBY_SIZE)


## Увійти в лобі за номером (запрошення, буфер обміну, аргумент запуску).
func _request_join(target: int) -> void:
	if not service.active or lobby_id != 0 or _pending != Pending.NONE:
		return
	_pending = Pending.JOIN
	_pending_lobby = target
	_log("joining lobby %s" % SteamService.short_id(target))
	service.join_lobby(target)


func _on_lobby_created(result: int, new_lobby: int) -> void:
	if _pending != Pending.CREATE:
		# відповідь на запит, від якого вже відмовились (L): лобі не наше — виходимо з нього
		if result == SteamService.RESULT_OK and new_lobby != lobby_id:
			service.leave_lobby(new_lobby)
			_log("late lobby_created ignored: left %s" % SteamService.short_id(new_lobby))
		return
	_pending = Pending.NONE
	if result != SteamService.RESULT_OK:
		_log("lobby create FAILED: result %d" % result)
		return
	_enter_lobby(new_lobby)
	if lobby_id == new_lobby:
		_log("open invite dialog (overlay_enabled=%s)" % service.overlay_enabled())
		service.open_invite_dialog(lobby_id)


## Steam повідомляє про вхід у лобі і творцю, і гостю; порядок відносно lobby_created не гарантовано.
func _on_lobby_joined(joined_lobby: int, response: int) -> void:
	if lobby_id != 0 and joined_lobby == lobby_id:
		return
	var entered := response == SteamService.LOBBY_ENTER_OK
	var expected := _pending == Pending.JOIN and joined_lobby == _pending_lobby
	if _pending == Pending.CREATE and entered and service.lobby_owner(joined_lobby) == service.my_id():
		expected = true # наше щойно створене лобі; _pending зніме lobby_created
	if not expected:
		# запізніла відповідь після виходу (L) або вхід, якого не просили
		if entered:
			service.leave_lobby(joined_lobby)
		_log("unexpected lobby_joined ignored: lobby %s, response %d" % [SteamService.short_id(joined_lobby), response])
		return
	if _pending == Pending.JOIN:
		_pending = Pending.NONE
		_pending_lobby = 0
	if not entered:
		_log("lobby join FAILED: response %d" % response)
		return
	_enter_lobby(joined_lobby)


## Лишаємось у лобі, лише якщо воно наше: власне (тоді ставимо мітку) або з міткою нашої гри. Інакше виходимо.
func _enter_lobby(new_lobby: int) -> void:
	if lobby_id == new_lobby:
		return
	var mine := service.lobby_owner(new_lobby) == service.my_id()
	if mine:
		service.set_lobby_data(new_lobby, LOBBY_TAG_KEY, LOBBY_TAG)
	var tag := service.lobby_data(new_lobby, LOBBY_TAG_KEY)
	if tag != LOBBY_TAG:
		service.leave_lobby(new_lobby)
		_log("lobby %s is NOT OURS (tag '%s', expected '%s'): left it" % [SteamService.short_id(new_lobby),
				SteamService.redact(tag.left(32)), LOBBY_TAG])
		return
	if self_test:
		self_test = false
		_set_peer(0)
	lobby_id = new_lobby
	_log("in lobby %s: owner %s, members %d, tag '%s'" % [SteamService.short_id(lobby_id),
			"me" if mine else SteamService.short_id(service.lobby_owner(lobby_id)),
			service.lobby_members(lobby_id).size(), tag])
	_refresh_peer()


## Гравець прийняв запрошення (оверлей або список друзів), поки проба запущена: це явна дія, тож попереднє кидаємо.
func _on_join_requested(target_lobby: int, friend_id: int) -> void:
	_log("join requested: lobby %s by invite from %s" % [SteamService.short_id(target_lobby),
			SteamService.short_id(friend_id)])
	if target_lobby == lobby_id:
		return
	_leave_lobby()
	_request_join(target_lobby)


func _on_lobby_members_changed(changed_lobby: int, changed_id: int, state: int) -> void:
	if changed_lobby != lobby_id or lobby_id == 0:
		return
	_log("lobby member %s state change %d" % [SteamService.short_id(changed_id), state])
	_refresh_peer()


func _refresh_peer() -> void:
	var other := 0
	for member in service.lobby_members(lobby_id):
		if member != service.my_id():
			other = member
			break
	if other != peer_id:
		_set_peer(other)


## L: вийти з лобі й відмовитись від запиту, на який Steam ще не відповів.
func _leave_lobby() -> void:
	_pending = Pending.NONE
	_pending_lobby = 0
	if lobby_id == 0:
		return
	_set_peer(0)
	service.leave_lobby(lobby_id)
	_log("left lobby %s" % SteamService.short_id(lobby_id))
	lobby_id = 0


# --- Сесія Networking Messages ---

## Сесію приймаємо лише від напарника з нашого лобі; решту закриваємо, щоб чужий не тримав з'єднання.
func _on_session_requested(remote_id: int) -> void:
	if peer_id == 0 and lobby_id != 0:
		_refresh_peer() # напарник міг увійти в лобі, а колбек про це ще в черзі
	if peer_id != 0 and remote_id == peer_id:
		_log("session request from %s: accepted=%s" % [SteamService.short_id(remote_id), service.accept_session(remote_id)])
		return
	ignored_requests += 1
	service.close_session(remote_id)
	_log_limited("ignored_request", "session request from %s IGNORED and closed (not our lobby partner)"
			% SteamService.short_id(remote_id))


func _on_session_failed(reason: int, remote_id: int, connection_state: int, debug_message: String) -> void:
	session_failures += 1
	_log_limited("session_failed", "SESSION FAILED with %s: reason %d, state %d, %s" % [SteamService.short_id(remote_id),
			reason, connection_state, SteamService.redact(debug_message)])


func _on_overlay_toggled(active: bool) -> void:
	overlay_seen = overlay_seen or active
	_log("overlay %s" % ("opened" if active else "closed"))


func _set_peer(new_peer: int) -> void:
	if peer_id != 0:
		_write_report()
		_log("exchange stopped with %s" % SteamService.short_id(peer_id))
		if peer_id != service.my_id():
			service.close_session(peer_id)
	peer_id = new_peer
	_tx_seq = 0
	_tx_reliable_seq = 0
	_tx_ping_seq = 0
	_ping_times.clear()
	_send_failures = 0
	_rx = SeqStats.new()
	_rx_reliable = OrderStats.new()
	_rx_second = 0
	_rtt_second.clear()
	_rtt_count = 0
	_rtt_sum = 0.0
	_rtt_last = -1.0
	_gap_max_second = 0.0
	_last_received_usec = 0
	_info = {}
	_report = ""
	if peer_id != 0:
		_log("exchange started with %s: unreliable %d B x60/s + ping x%d/s, reliable x1/s" % [
				SteamService.short_id(peer_id), PACKET_SIZE, 60 / PING_EVERY_TICKS])


func _finish() -> void:
	if peer_id != 0:
		_set_peer(0)
	_leave_lobby()
	_log("steam probe end: overlay_seen=%s, session_failures=%d, ignored_requests=%d, dropped sender/short/type=%d/%d/%d" % [
			overlay_seen, session_failures, ignored_requests, dropped_sender, dropped_short, dropped_type])
	service.shutdown()
	if log_file != null:
		log_file.close()
		log_file = null


# --- Звіт і журнал ---

## Підсумок за останню секунду й наростаючі лічильники: рядок у журнал і на екран.
## rtt — власний ping/pong: включає очікування до 1–2 кадрів на кожному боці (пакети забираємо раз на кадр), тож
## він більший за steam_ping (оцінку самого Steam) на кілька десятків мс.
func _write_report() -> void:
	_info = service.session_info(peer_id)
	var rtt := "-"
	if not _rtt_second.is_empty():
		var sum := 0.0
		for v in _rtt_second:
			sum += v
		rtt = "%.0f/%.0f/%.0f" % [_rtt_second.min(), sum / _rtt_second.size(), _rtt_second.max()]
	_report = "state=%d relayed=%s relay_pop=%s steam_ping=%dms quality=%.2f/%.2f | unrel rx=%d/s total=%d lost=%d (%.2f%%) reordered=%d dup=%d gap_max=%.0fms | own_rtt(incl. 1-2 frames) min/avg/max=%s ms (n=%d, avg all %.0f) | reliable tx=%d rx=%d out_of_order=%d | send_fail=%d session_fail=%d ignored_req=%d dropped sender/short/type=%d/%d/%d bad_pong=%d" % [
			int(_info.get("connection_state", 0)), _relayed_text(),
			SteamService.pop_name(int(_info.get("pop_relay", 0))), int(_info.get("ping", -1)),
			float(_info.get("local_quality", -1.0)), float(_info.get("remote_quality", -1.0)),
			_rx_second, _rx.received, _rx.lost(), _rx.loss_percent(), _rx.reordered, _rx.duplicates, _gap_max_second,
			rtt, _rtt_second.size(), _rtt_sum / _rtt_count if _rtt_count > 0 else 0.0,
			_tx_reliable_seq, _rx_reliable.received, _rx_reliable.out_of_order, _send_failures, session_failures,
			ignored_requests, dropped_sender, dropped_short, dropped_type, bad_pongs]
	_log(_report, false)
	_rx_second = 0
	_rtt_second.clear()
	_gap_max_second = 0.0


func _relayed_text() -> String:
	if _info.is_empty() or int(_info.get("connection_state", 0)) != SteamService.CONNECTION_CONNECTED:
		return "?"
	return "yes" if int(_info.get("info_flags", 0)) & SteamService.INFO_FLAG_RELAYED != 0 else "no"


## Новий журнал на кожен запуск; попередні лишаються поруч як *.1.log … (SteamLog.rotate). Автоматичний запуск
## (тести, знімання кадрів) журнал розробника не чіпає: пише в *.auto.log без історії.
func _open_log() -> void:
	if log_path == DEFAULT_LOG_PATH and SteamLog.is_auto_run():
		log_path = SteamLog.auto_path(log_path)
	else:
		SteamLog.rotate(log_path)
	log_file = FileAccess.open(log_path, FileAccess.WRITE)
	_log_bytes = 0


func _log(text: String, show := true) -> void:
	var line := "[%7.2f] %s" % [(Time.get_ticks_msec() - _started_ticks) / 1000.0, text]
	print(line)
	if log_file != null:
		log_file.store_line(line)
		_log_bytes += line.to_utf8_buffer().size() + 1
		if _log_bytes >= log_limit_bytes:
			log_file.store_line("LOG SIZE LIMIT REACHED (%d bytes): file logging stopped" % log_limit_bytes)
			log_file.close()
			log_file = null
		else:
			log_file.flush()
	if show:
		last_event = text


## Тривожний рядок, який може повторюватись без кінця: пишемо перші LIMITED_LINES, далі лише лічильники у звіті.
func _log_limited(kind: String, text: String) -> void:
	var count: int = _limited.get(kind, 0) + 1
	_limited[kind] = count
	if count < LIMITED_LINES:
		_log(text)
	elif count == LIMITED_LINES:
		_log(text + "  (further '%s' lines suppressed, see counters)" % kind)


## Нік на екрані — лише початок: скріншотами діляться.
static func _short_name(full_name: String) -> String:
	return full_name.left(NAME_CHARS) + "…"


## Де журнал на диску, без домашньої теки з іменем користувача ОС.
func _log_hint() -> String:
	var folder := str(ProjectSettings.get_setting("application/config/name"))
	match OS.get_name():
		"macOS":
			return "~/Library/Application Support/Godot/app_userdata/%s/" % folder
		"Windows":
			return "%%APPDATA%%\\Godot\\app_userdata\\%s\\" % folder
	return "~/.local/share/godot/app_userdata/%s/" % folder


func _screen_text() -> String:
	var lines: Array[String] = ["STEAM PROBE  (developer tool, AppID %d)" % SteamService.TEST_APP_ID, ""]
	var log_line := "log: %s   (folder: %s)" % [log_path, _log_hint()]
	if not service.active:
		lines.append("Steam: UNAVAILABLE  reason=%s status=%d" % [service.reason, service.init_status])
		lines.append(SteamService.redact(service.reason_detail))
		lines.append("")
		if service.reason == SteamService.REASON_NO_PLUGIN:
			lines.append("GodotSteam plugin is not installed: run tools/fetch_godotsteam.sh, then godot --headless --path . --import")
		else:
			lines.append("Start the Steam client, log in, then run the probe again.")
		lines.append("[Esc] quit")
		lines.append("")
		lines.append(log_line)
		return "\n".join(lines)
	lines.append("Steam: OK   me: %s (%s)   overlay enabled: %s   overlay opened: %s" % [_short_name(service.my_name()),
			SteamService.short_id(service.my_id()), service.overlay_enabled(), overlay_seen])
	if lobby_id == 0:
		lines.append("Lobby: %s" % ("waiting for Steam..." if _pending != Pending.NONE else "none"))
		lines.append("")
		lines.append("[H] host: create lobby + invite dialog     [V] join lobby id from clipboard")
		lines.append("[S] self test (messages to myself): %s     [L] cancel     [Esc] quit" % ("ON" if self_test else "off"))
		lines.append("Or accept a friend's invite in Steam while this window is open.")
	else:
		lines.append("Lobby: %s   owner: %s   members: %d/%d   tag: '%s'" % [SteamService.short_id(lobby_id),
				"me" if service.lobby_owner(lobby_id) == service.my_id() else SteamService.short_id(service.lobby_owner(lobby_id)),
				service.lobby_members(lobby_id).size(), LOBBY_SIZE, service.lobby_data(lobby_id, LOBBY_TAG_KEY)])
		lines.append("")
		lines.append("[I] invite dialog   [C] copy lobby id   [L] leave lobby   [Esc] quit")
	lines.append("")
	if peer_id == 0:
		lines.append("Peer: waiting for the second player...")
	else:
		lines.append("Peer: %s (%s)" % [_short_name(service.name_of(peer_id)), SteamService.short_id(peer_id)])
		lines.append("Session: state=%d (3 = connected)   relayed: %s   relay pop: %s   steam ping: %d ms" % [
				int(_info.get("connection_state", 0)), _relayed_text(),
				SteamService.pop_name(int(_info.get("pop_relay", 0))), int(_info.get("ping", -1))])
		lines.append("Unreliable: sent %d   received %d   lost %d (%.2f%%)   reordered %d   duplicates %d" % [_tx_seq,
				_rx.received, _rx.lost(), _rx.loss_percent(), _rx.reordered, _rx.duplicates])
		lines.append("Own RTT (ping/pong, includes 1-2 frames of waiting): last %.0f ms   avg %.0f ms   samples %d   | steam ping: %d ms" % [
				_rtt_last, _rtt_sum / _rtt_count if _rtt_count > 0 else 0.0, _rtt_count, int(_info.get("ping", -1))])
		lines.append("Reliable: sent %d   received %d   out of order %d" % [_tx_reliable_seq, _rx_reliable.received,
				_rx_reliable.out_of_order])
		lines.append("Failures: send %d   session %d   bad pong %d" % [_send_failures, session_failures, bad_pongs])
	lines.append("Rejected: session requests %d   packets by sender/short/type %d/%d/%d" % [ignored_requests,
			dropped_sender, dropped_short, dropped_type])
	lines.append("")
	lines.append("last: %s" % (last_event if last_event.length() <= LAST_EVENT_CHARS else last_event.left(LAST_EVENT_CHARS) + "…"))
	lines.append(log_line)
	return "\n".join(lines)
