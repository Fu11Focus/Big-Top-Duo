class_name SteamLobby
extends RefCounted
## Лобі Steam на двох для онлайн-гри (P8 крок 3): чиста логіка станів без вузлів сцени. Усі звернення до Steam —
## через SteamService; час подає власник (update(now_usec)), тож увесь потік відтворюється в тестах без Steam і без
## реального часу (tests/fake_steam.gd).
##
## Стани:
##   IDLE            нічого не відбувається (або щойно сталася помилка — error).
##   CREATING        хост: просимо Steam створити лобі «лише друзі» на двох.
##   WAITING_FRIEND  хост: лобі створене й позначене (мітка гри, версія протоколу); чекаємо, поки зайде друг
##                   (запрошення зі списку друзів — invite(), через оверлей — open_invite_overlay()).
##   JOINING         гість: входимо в лобі (прийняте запрошення, «+connect_lobby <id>» або join()).
##   CONNECTING      напарник у лобі, є SteamTransport, сесія Steam встановлюється (стук, наживо ≈2 с).
##   READY           транспорт з'єднаний: transport і is_host (хост — власник лобі) готові для NetSession. Далі сесію
##                   веде NetSession; коли вона скінчилась — finish().
##
## Помилки (Fail) — коди для ключів перекладу, а не тексти. Після помилки стан IDLE (лобі покинуто, транспорт
## закрито); виняток — хост, у якого друг вийшов до старту: лобі лишається, стан знову WAITING_FRIEND.
## cancel() працює з будь-якого стану: вийти з лобі, закрити сесію. Запізнілі відповіді Steam на скасовані запити
## (лобі створилось чи вхід удався вже після скасування) — тихо покидаємо.
##
## Безпека, як у пробі: у лобі лишаємось, лише якщо воно наше (мітка гри й та сама версія протоколу); сесію
## Networking Messages приймаємо лише від напарника з лобі, решту закриваємо — зокрема запити колишнього напарника
## після виходу з лобі.

## Стан змінився (State).
signal state_changed(state: int)
## Сталася помилка (Fail). Стан уже оновлено.
signal failed(error: int)
## Друг запросив у своє лобі (ще не прийнято): accept_invite() або decline_invite().
signal invite_received(friend_id: int, lobby_id: int)

enum State { IDLE, CREATING, WAITING_FRIEND, JOINING, CONNECTING, READY }
## NO_PLUGIN — у збірці немає плагіна Steam; NO_CLIENT — клієнт Steam не запущено чи відмовив; CREATE_FAILED — лобі
## не створилось; LOBBY_GONE — лобі вже немає; LOBBY_FULL — у лобі вже двоє; JOIN_FAILED — увійти не вдалося з іншої
## причини; FOREIGN_LOBBY — лобі не нашої гри; VERSION_MISMATCH — у хоста інша версія гри; PARTNER_LEFT — напарник
## вийшов до старту; CONNECT_TIMEOUT — сесія з напарником не встановилась.
enum Fail { NONE, NO_PLUGIN, NO_CLIENT, CREATE_FAILED, LOBBY_GONE, LOBBY_FULL, JOIN_FAILED, FOREIGN_LOBBY,
		VERSION_MISMATCH, PARTNER_LEFT, CONNECT_TIMEOUT }
## Стан запрошення друга: не запрошували, запрошення надіслано, друг зайшов у лобі, друг зайшов і вийшов до старту.
enum Invite { NONE, SENT, JOINED, LEFT }

## Мітка нашої гри в метаданих лобі: на AppID 480 (Spacewar) сидять чужі ігри, своє лобі впізнаємо за нею.
const TAG_KEY := "game"
const TAG := "bigtopduo"
## Версія мережевого протоколу гри в метаданих лобі: гостя з іншою версією відсікаємо ще до рукостискання.
const PROTOCOL_KEY := "proto"
## Місць у лобі: гра на двох.
const LOBBY_SIZE := 2
## Скільки чекати відповіді Steam на створення лобі чи вхід (15 с), перш ніж показати помилку.
const REQUEST_TIMEOUT_USEC := 15_000_000
## Скільки чекати сесії з напарником, коли він уже в лобі (20 с): наживо напряму ≈2 с, через реле Valve довше.
const CONNECT_TIMEOUT_USEC := 20_000_000
## lobby_joined.response: лобі не існує / лобі повне (CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST / _FULL).
const ENTER_DOESNT_EXIST := 2
const ENTER_FULL := 4

var service: SteamService
var state := State.IDLE
## Остання помилка (Fail.NONE — не було чи вже почато нову спробу).
var error := Fail.NONE
## Лобі, в якому ми зараз (0 — немає).
var lobby_id := 0
## SteamID напарника (0 — ще немає).
var partner_id := 0
## Ми власник лобі: у NetSession — хост.
var is_host := false
## Транспорт до напарника (з CONNECTING; у READY — з'єднаний).
var transport: SteamTransport
## AppID, з яким піднімати Steam, якщо він ще не активний.
var app_id := SteamService.TEST_APP_ID
## Версія протоколу, яку пишемо в лобі й вимагаємо від чужого (окреме поле — щоб тест міг зробити несумісну).
var protocol_version := NetProtocol.PROTOCOL_VERSION
## Приймати запрошення друзів одразу, без підтвердження гравця. Лише для dev-прапорця --steam-join: екран «Грати
## онлайн» замінить це явним підтвердженням (accept_invite / decline_invite). Приймаються тільки запрошення від
## друзів і не в ті лобі / не від тих друзів, де вхід уже скінчився несумісною версією чи чужим лобі.
var auto_accept_invites := false
## Запам'ятовувати лише запрошення від друзів (екран «Грати онлайн»): запрошення стороннього відкидається ще до
## запису в pending_invite, тож не стирає запрошення друга, яке гравець саме розглядає. Dev-прапорці лишають false.
var friends_only_invites := false
## Останнє неприйняте запрошення: {friend_id, lobby_id, at_usec — час кроку лобі, коли воно прийшло} (порожній —
## немає).
var pending_invite := {}
## Скільки запитів сесії від чужих (не напарника) відхилено й закрито.
var ignored_requests := 0
## Друкувати зміни стану в журнал (у грі — так, у тестах — ні). SteamID у журналі скорочені, ніків немає.
var log_enabled := false
## Куди писати журнал замість консолі: Callable(text: String). Тест перевіряє ним, що в журналі немає особистого.
var log_sink := Callable()
## Підставний Steam замість плагіна, якщо Steam піднімає саме лобі (лише тести).
var backend: Object

var _now := 0
## Коли почався поточний стан (для тайм-аутів).
var _since := 0
## Гість: лобі, в яке входимо.
var _target_lobby := 0
## Запрошені в це лобі друзі: SteamID → Invite.
var _invites := {}
## Гість у JOINING: запити сесії, щодо яких ще не знаємо, чи це власник лобі (він міг постукати раніше, ніж Steam
## підтвердив наш вхід). Рішення — коли вхід завершиться: напарника приймає транспорт, решту закриваємо.
var _deferred_requests: Array[int] = []
## Лобі й друзі, вхід до яких скінчився VERSION_MISMATCH чи FOREIGN_LOBBY: повторні запрошення звідти самі не
## приймаємо (інакше хост і гість із різними версіями ходили б по колу). Явний accept_invite() / join() працює.
var _blocked_lobbies := {}
var _blocked_inviters := {}


func _init(service_value: SteamService) -> void:
	service = service_value
	service.lobby_created.connect(_on_lobby_created)
	service.lobby_joined.connect(_on_lobby_joined)
	service.join_requested.connect(_on_join_requested)
	service.lobby_members_changed.connect(_on_lobby_members_changed)
	service.session_requested.connect(_on_session_requested)
	service.lobby_invited.connect(_on_lobby_invited)


## Піднімає Steam, якщо він ще не активний. false — недоступний: error = NO_PLUGIN або NO_CLIENT (деталі для журналу —
## у service.reason / reason_detail).
func ensure_steam() -> bool:
	if service.active or service.start(app_id, backend):
		return true
	_fail(Fail.NO_PLUGIN if service.reason == SteamService.REASON_NO_PLUGIN else Fail.NO_CLIENT)
	return false


## Хост: створити лобі й чекати друга. false — зараз не можна (лобі вже є чи Steam недоступний).
func host(now_usec: int) -> bool:
	_now = now_usec
	if state != State.IDLE:
		return false
	error = Fail.NONE
	if not ensure_steam():
		return false
	_set_state(State.CREATING)
	service.create_lobby(LOBBY_SIZE)
	return true


## Гість: увійти в лобі target (із запрошення чи «+connect_lobby»). Поточне лобі чи спробу — покидає. false — зараз
## не можна (уже йде гра з напарником або Steam недоступний).
func join(target: int, now_usec: int) -> bool:
	_now = now_usec
	if state == State.READY or target == 0:
		return false
	if state != State.IDLE:
		_leave()
		_set_state(State.IDLE)
	error = Fail.NONE
	if not ensure_steam():
		return false
	pending_invite = {}
	_target_lobby = target
	_set_state(State.JOINING)
	service.join_lobby(target)
	return true


## Гість у JOINING: лобі, в яке входимо (0 — немає; після помилки чи виходу — теж 0). Екран «Грати онлайн»
## запам'ятовує його, щоб після помилки запропонувати спробувати ще раз.
func target_lobby() -> int:
	return _target_lobby


## Скасувати з будь-якого стану: вийти з лобі, закрити сесію з напарником. Помилку теж скидає.
func cancel() -> void:
	_leave()
	error = Fail.NONE
	_set_state(State.IDLE)


## Гра (NetSession) скінчилась: вийти з лобі. Після цього можна знову host() чи join(). Запрошення, що прийшло під
## час гри (хост закінчив раніше й уже кличе ще раз), з auto_accept_invites приймається тут.
func finish() -> void:
	cancel()
	if auto_accept_invites and _can_auto_accept():
		accept_invite()


## Відписує лобі від колбеків Steam (перед завершенням роботи: далі воно ні на що не реагує).
func detach() -> void:
	for pair: Array in [[service.lobby_created, _on_lobby_created], [service.lobby_joined, _on_lobby_joined],
			[service.join_requested, _on_join_requested], [service.lobby_members_changed, _on_lobby_members_changed],
			[service.session_requested, _on_session_requested], [service.lobby_invited, _on_lobby_invited]]:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])


## Крок лобі (60 Гц у грі): колбеки Steam, з'єднання з напарником, тайм-аути.
func update(now_usec: int) -> void:
	_now = now_usec
	service.poll()
	match state:
		State.CREATING:
			if _now - _since > REQUEST_TIMEOUT_USEC:
				_fail(Fail.CREATE_FAILED)
		State.JOINING:
			if _now - _since > REQUEST_TIMEOUT_USEC:
				_fail(Fail.JOIN_FAILED)
		State.CONNECTING:
			transport.pump()
			if transport.is_peer_connected():
				_log("session with %s ready in %d ms (%d knocks): %s" % [SteamService.short_id(partner_id),
						(_now - _since) / 1000, transport.knocks_sent, service.session_diag(partner_id)])
				_set_state(State.READY)
			elif _now - _since > CONNECT_TIMEOUT_USEC:
				_fail(Fail.CONNECT_TIMEOUT)
		State.READY:
			# Напарник може ще стукати (наша відповідь загубилась або він з'єднується пізніше): відповідаємо, навіть
			# якщо NetSession ще не почала опитувати транспорт. Ігрових пакетів pump() не забирає
			transport.pump()


# --- Друзі й запрошення ---

## Друзі для списку запрошення: словники SteamService.friends() з полем invite (Invite). Спершу ті, хто онлайн, серед
## них — хто вже в нашій грі; далі за ніком (і SteamID, щоб порядок був сталим).
func friends() -> Array[Dictionary]:
	var list := service.friends()
	for friend in list:
		friend["invite"] = invite_state(int(friend.id))
	list.sort_custom(_friend_before)
	return list


static func _friend_before(a: Dictionary, b: Dictionary) -> bool:
	if a.online != b.online:
		return a.online
	if a.in_this_game != b.in_this_game:
		return a.in_this_game
	var name_a := String(a.name).to_lower()
	var name_b := String(b.name).to_lower()
	if name_a != name_b:
		return name_a < name_b
	return int(a.id) < int(b.id)


## Запросити друга у своє лобі (лише поки чекаємо друга). true — Steam прийняв запит; друг бачить запрошення в Steam.
func invite(friend_id: int) -> bool:
	if state != State.WAITING_FRIEND or lobby_id == 0 or friend_id == 0:
		return false
	if not service.invite_to_lobby(lobby_id, friend_id):
		return false
	_invites[friend_id] = Invite.SENT
	_log("invite sent to %s" % SteamService.short_id(friend_id))
	return true


## Стан запрошення друга в поточне лобі (Invite).
func invite_state(friend_id: int) -> Invite:
	return _invites.get(friend_id, Invite.NONE)


## Необов'язковий шлях: діалог запрошення в оверлеї Steam. false — оверлея немає (macOS поза Steam) чи лобі ще немає.
func open_invite_overlay() -> bool:
	if state != State.WAITING_FRIEND or lobby_id == 0 or not service.overlay_enabled():
		return false
	service.open_invite_dialog(lobby_id)
	return true


## Прийняти останнє запрошення (pending_invite).
func accept_invite() -> bool:
	if pending_invite.is_empty():
		return false
	return join(int(pending_invite.lobby_id), _now)


func decline_invite() -> void:
	pending_invite = {}


## Чи можна прийняти pending_invite без гравця: воно від друга й не з місця, де вхід уже провалився через версію.
func _can_auto_accept() -> bool:
	if pending_invite.is_empty() or state != State.IDLE:
		return false
	var friend_id := int(pending_invite.friend_id)
	if _blocked_inviters.has(friend_id) or _blocked_lobbies.has(int(pending_invite.lobby_id)):
		return false
	for friend in service.friends():
		if int(friend.id) == friend_id:
			return true
	return false


# --- Колбеки Steam ---

func _on_lobby_created(result: int, new_lobby: int) -> void:
	if state != State.CREATING:
		# відповідь на запит, який уже скасували: лобі не потрібне — виходимо з нього
		if result == SteamService.RESULT_OK and new_lobby != lobby_id:
			service.leave_lobby(new_lobby)
			_log("late lobby_created ignored: left %s" % SteamService.short_id(new_lobby))
		return
	if result != SteamService.RESULT_OK:
		_log("lobby create failed: result %d" % result)
		_fail(Fail.CREATE_FAILED)
		return
	lobby_id = new_lobby
	is_host = true
	service.set_lobby_data(lobby_id, TAG_KEY, TAG)
	service.set_lobby_data(lobby_id, PROTOCOL_KEY, str(protocol_version))
	_set_state(State.WAITING_FRIEND)
	_refresh_partner()


func _on_lobby_joined(joined_lobby: int, response: int) -> void:
	if lobby_id != 0 and joined_lobby == lobby_id:
		return
	var entered := response == SteamService.LOBBY_ENTER_OK
	if state == State.CREATING and entered and service.lobby_owner(joined_lobby) == service.my_id():
		return # наше щойно створене лобі: далі прийде lobby_created (порядок у Steam не гарантовано)
	if state != State.JOINING or joined_lobby != _target_lobby:
		# запізніла відповідь після скасування або вхід, якого не просили
		if entered:
			service.leave_lobby(joined_lobby)
		_log("unexpected lobby_joined ignored: lobby %s, response %d" % [SteamService.short_id(joined_lobby), response])
		return
	if not entered:
		_log("lobby join failed: response %d" % response)
		match response:
			ENTER_DOESNT_EXIST:
				_fail(Fail.LOBBY_GONE)
			ENTER_FULL:
				_fail(Fail.LOBBY_FULL)
			_:
				_fail(Fail.JOIN_FAILED)
		return
	var owner := service.lobby_owner(joined_lobby)
	var tag := service.lobby_data(joined_lobby, TAG_KEY)
	var proto := service.lobby_data(joined_lobby, PROTOCOL_KEY)
	# Діагностика для живого тесту: чи є метадані вже в момент входу (значення мітки чужого лобі в журнал не пишемо)
	_log("entered lobby %s: owner %s, members %d, tag %s, proto '%s'" % [SteamService.short_id(joined_lobby),
			SteamService.short_id(owner), service.lobby_members(joined_lobby).size(),
			"ours" if tag == TAG else ("EMPTY" if tag == "" else "other"), proto.left(8)])
	if tag != TAG or owner == 0 or owner == service.my_id():
		service.leave_lobby(joined_lobby)
		_log("lobby %s is not ours: left it" % SteamService.short_id(joined_lobby))
		_block(joined_lobby, owner)
		_fail(Fail.FOREIGN_LOBBY)
		return
	if proto != str(protocol_version):
		service.leave_lobby(joined_lobby)
		_log("lobby %s has another protocol version: left it" % SteamService.short_id(joined_lobby))
		_block(joined_lobby, owner)
		_fail(Fail.VERSION_MISMATCH)
		return
	lobby_id = joined_lobby
	is_host = false
	partner_id = owner
	_begin_connecting()


func _on_join_requested(target_lobby: int, friend_id: int) -> void:
	_log("join requested: lobby %s by invite from %s" % [SteamService.short_id(target_lobby),
			SteamService.short_id(friend_id)])
	if state == State.READY or (lobby_id != 0 and target_lobby == lobby_id):
		return # уже граємо з напарником або вже в цьому лобі
	join(target_lobby, _now)


func _on_lobby_invited(inviter_id: int, invited_lobby: int, game_id: int) -> void:
	if game_id != service.app_id or invited_lobby == 0:
		return # запрошення в іншу гру
	if friends_only_invites and not _is_friend(inviter_id):
		_log("invite to lobby %s from %s ignored: not a friend" % [SteamService.short_id(invited_lobby),
				SteamService.short_id(inviter_id)])
		return
	_log("invite to lobby %s from %s" % [SteamService.short_id(invited_lobby), SteamService.short_id(inviter_id)])
	pending_invite = {"friend_id": inviter_id, "lobby_id": invited_lobby, "at_usec": _now}
	invite_received.emit(inviter_id, invited_lobby)
	if auto_accept_invites and _can_auto_accept():
		accept_invite()


func _is_friend(steam_id: int) -> bool:
	for friend in service.friends():
		if int(friend.id) == steam_id:
			return true
	return false


func _on_lobby_members_changed(changed_lobby: int, changed_id: int, chat_state: int) -> void:
	if lobby_id == 0 or changed_lobby != lobby_id:
		return
	_log("lobby member %s state change %d" % [SteamService.short_id(changed_id), chat_state])
	_refresh_partner()


func _on_session_requested(remote_id: int) -> void:
	if partner_id == 0 and state == State.WAITING_FRIEND:
		_refresh_partner() # друг міг увійти в лобі, а колбек про це ще в черзі
	if partner_id != 0 and remote_id == partner_id:
		service.accept_session(remote_id)
		return
	if state == State.JOINING:
		if not _deferred_requests.has(remote_id):
			_deferred_requests.append(remote_id)
		return
	_reject_session(remote_id)


func _reject_session(remote_id: int) -> void:
	ignored_requests += 1
	service.close_session(remote_id)
	_log("session request from %s ignored and closed (not our lobby partner)" % SteamService.short_id(remote_id))


## Вхід у лобі завершився (вдало чи ні): відкладені запити сесії не від напарника закриваємо.
func _settle_deferred_requests() -> void:
	var requests := _deferred_requests
	_deferred_requests = []
	for remote_id in requests:
		if partner_id == 0 or remote_id != partner_id:
			_reject_session(remote_id)


# --- Внутрішнє ---

## Звіряє напарника зі складом лобі: друг зайшов (хост починає з'єднання) або напарник вийшов до старту.
func _refresh_partner() -> void:
	if lobby_id == 0 or state == State.READY:
		return # у READY сесію веде NetSession: вихід напарника з лобі вона побачить сама (BYE, тайм-аут)
	var other := 0
	var partner_present := false
	for member in service.lobby_members(lobby_id):
		if member == service.my_id():
			continue
		if other == 0:
			other = member
		if member == partner_id:
			partner_present = true
	if state == State.CONNECTING and not partner_present:
		_log("partner %s left before start" % SteamService.short_id(partner_id))
		if not is_host:
			_fail(Fail.PARTNER_LEFT)
			return
		# Хост: лобі лишається, знову чекаємо друга
		transport.close()
		transport = null
		_invites[partner_id] = Invite.LEFT
		partner_id = 0
		error = Fail.PARTNER_LEFT
		_set_state(State.WAITING_FRIEND)
		failed.emit(error)
	if state == State.WAITING_FRIEND and other != 0:
		partner_id = other
		_invites[other] = Invite.JOINED
		_begin_connecting()


func _begin_connecting() -> void:
	error = Fail.NONE
	_settle_deferred_requests()
	transport = SteamTransport.new(service, partner_id, lobby_id)
	_set_state(State.CONNECTING)


## Виходить із лобі й закриває транспорт (закритий сесією — закривається вдруге без наслідків).
func _leave() -> void:
	if transport != null:
		transport.close()
		transport = null
	if lobby_id != 0:
		service.leave_lobby(lobby_id)
		_log("left lobby %s" % SteamService.short_id(lobby_id))
	lobby_id = 0
	partner_id = 0
	is_host = false
	_target_lobby = 0
	_invites.clear()
	_settle_deferred_requests()


func _block(blocked_lobby: int, inviter_id: int) -> void:
	_blocked_lobbies[blocked_lobby] = true
	if inviter_id != 0 and inviter_id != service.my_id():
		_blocked_inviters[inviter_id] = true


func _fail(reason: Fail) -> void:
	_leave()
	error = reason
	_set_state(State.IDLE)
	failed.emit(reason)


func _set_state(new_state: State) -> void:
	_since = _now
	if state == new_state:
		return
	state = new_state
	_log("%s%s" % [State.keys()[state], "" if error == Fail.NONE else " (error %s)" % Fail.keys()[error]])
	state_changed.emit(state)


func _log(text: String) -> void:
	if log_sink.is_valid():
		log_sink.call(text)
	elif log_enabled:
		print("[steam lobby] ", text)
