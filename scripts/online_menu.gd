class_name OnlineMenu
extends RefCounted
## Логіка екрана «Грати онлайн» (P8 крок 4; без вузлів сцени — тестується напряму на підставному Steam,
## tests/test_online_menu.gd). Малює OnlineMenuView, стани застосунку перемикає app.gd. Лобі веде SteamLobby (його
## крок робить власник — SteamHub.update — до update цього меню); тут лише сценарій гравця поверх нього.
##
## Сторінки:
##   ROOT        «Запросити друга», «Чекати запрошення», «Назад». Тут же — чому скінчилась минула гра (notice) або
##               чому не вдався вхід у лобі, поки екран не був показаний (notice_key).
##   FRIENDS     хост: лобі створюється, далі список друзів у мережі (спершу ті, хто вже в цій грі). A на другові —
##               запрошення, статус «Чекаємо на <нік>…»; можна запросити іншого. B — покинути лобі, на ROOT.
##   WAITING     гість: чекаємо запрошення.
##   INVITED     прийшло запрошення друга (з будь-якої сторінки, крім CONNECTING): «Прийняти» / «Відхилити».
##               Запрошення не приймається само; відхилили — назад на сторінку, де були. Сторінка прив'язана до
##               показаного запрошення (друг, лобі): якщо його замінило інше — захист від випадкового натискання
##               починається заново. Запрошення, старше за INVITE_TTL_USEC, відкидається мовчки.
##   CONNECTING  входимо в лобі / з'єднуємося з напарником. B — скасувати.
##   ERROR       помилка лобі (SteamLobby.Fail) текстом: «Спробувати ще раз» (якщо це має сенс) і «Назад».
##
## Лобі готове (SteamLobby.State.READY) — update повертає {"type": "start"}: app.gd відкриває гру з транспортом лобі.
## {"type": "back"} — у головне меню. «Назад» (B / Backspace / Esc / клік по підказці) працює на кожній сторінці й
## покидає лобі.
##
## Кнопки — як у MainMenu: стан «утримується зараз» раз на кадр фізики (60 Гц), фронти й автоповтор рахує MenuInput.
## Вибраний пункт спрацьовує після «відриву корінця» квитка (press_frames). Миша — додаток: pointer_hover,
## pointer_click, pointer_back.

enum Page { ROOT, FRIENDS, WAITING, INVITED, CONNECTING, ERROR }
enum Item { INVITE_FRIEND, WAIT_INVITE, BACK, ACCEPT, DECLINE, CANCEL, RETRY, FRIEND }

## Ключі перекладу пунктів (FRIEND — нік друга, без ключа).
const ITEM_KEYS := {
	Item.INVITE_FRIEND: "menu.online.invite_friend",
	Item.WAIT_INVITE: "menu.online.wait_invite",
	Item.BACK: "menu.online.back",
	Item.ACCEPT: "menu.online.accept",
	Item.DECLINE: "menu.online.decline",
	Item.CANCEL: "menu.online.cancel",
	Item.RETRY: "menu.online.retry",
}
## Заголовки сторінок (ключі перекладу).
const TITLE_KEYS := {
	Page.ROOT: "menu.online.title",
	Page.FRIENDS: "menu.online.invite_friend",
	Page.WAITING: "menu.online.wait_invite",
	Page.INVITED: "menu.online.invited.title",
	Page.CONNECTING: "menu.online.title",
	Page.ERROR: "menu.online.title",
}
## Помилки лобі, після яких «Спробувати ще раз» не пропонуємо: повтор скінчився б так само.
const NO_RETRY_FAILS: Array[int] = [SteamLobby.Fail.NO_PLUGIN, SteamLobby.Fail.FOREIGN_LOBBY,
		SteamLobby.Fail.VERSION_MISMATCH]
## Як часто перечитувати список друзів, навіть якщо Steam не повідомив про зміни (2 с).
const FRIENDS_REFRESH_USEC := 2_000_000
## Скільки кадрів після появи запрошення кнопки й кліки не діють (30 кадрів = 0,5 с): запрошення вискакує саме,
## і натискання, яке гравець уже почав для іншого пункту, не повинно його прийняти чи відхилити.
const INVITE_GUARD := 30
## Скільки кадрів після зміни сторінки клік мишею не приймається, якщо миша не рухалась (18 кадрів = 0,3 с): під
## тією самою точкою вже інший пункт.
const CLICK_GUARD := 18
## Скільки має минути, щоб A на вже запрошеному другові надіслало запрошення ще раз (5 с): повторні натискання
## не засипають друга сповіщеннями, але нагадати, якщо він не помітив, можна.
const REINVITE_USEC := 5_000_000
## Скільки живе неприйняте запрошення (5 хв): старіше (прийшло давно, поки гравець грав чи відійшов) уже не перекидає
## на сторінку «Запрошення» — друг, імовірно, давно не чекає.
const INVITE_TTL_USEC := 300_000_000

var lobby: SteamLobby
var page := Page.ROOT
var cursor := 0
## Натиснутий пункт сторінки, що «відриває корінець» і ще не спрацював (−1 — жодного).
var pressed_item := -1
## Пристрої, що натиснули останній пункт (їм — коротка вібрація): id пристроїв або MenuInput.MOUSE.
var pressed_by: Array[String] = []
## Скільки кадрів натиснутий пункт показує відрив корінця (тести логіки ставлять 0).
var press_frames := MenuInput.PRESS_FRAMES
var invite_guard := INVITE_GUARD
var click_guard := CLICK_GUARD
## FRIENDS: друзі в мережі (словники SteamLobby.friends), у порядку показу.
var friends: Array[Dictionary] = []
## Скільки друзів у Steam загалом (разом із тими, хто не в мережі): щоб розрізнити «нікого в мережі» й «друзів немає».
var friends_total := 0
## SteamID друга, якого запросили останнім у поточне лобі (0 — ще нікого).
var invited_id := 0
## Помилка, яку показує сторінка ERROR.
var error := SteamLobby.Fail.NONE
## ROOT: чому скінчилась минула онлайн-гра — уже перекладений текст від екрана гри ("" — нічого).
var notice := ""
## ROOT: помилка лобі, що сталася, поки екран не був показаний (запрошення прийняли в клієнті Steam, а вхід не
## вдався), — ключ перекладу ("" — немає). Показується, якщо немає notice.
var notice_key := ""
## FRIENDS: коротке повідомлення замість статусу (ключ перекладу; "" — немає): друг вийшов, запрошення не пішло.
var note_key := ""
## Куди писати журнал: Callable(text: String); невалідний — нікуди.
var log_sink := Callable()

var _input := MenuInput.new()
var _now := 0
## Гравець створював лобі сам (для «Спробувати ще раз»); інакше входив у чуже — _retry_lobby.
var _hosting := false
var _retry_lobby := 0
## Куди повернутись, якщо запрошення відхилено.
var _return_page := Page.ROOT
## «start» уже віддано застосунку: чекаємо, поки він відкриє гру.
var _started := false
## Натиснутий пункт чекає відриву корінця: дія (Item), друг (для Item.FRIEND) і скільки кадрів лишилось.
var _press_pending := false
var _press_left := 0
var _pressed_action := int(Item.BACK)
var _pressed_friend := 0
## Запрошення, яке вже перевірено (воно від друга): щоб не перечитувати список друзів щокадру.
## Запрошення, яке показує сторінка INVITED: {friend_id, lobby_id}. «Прийняти» приймає саме його.
var _shown_invite := {}
## Екран зараз показано (між open і close / стартом гри): помилки лобі поза ним не губляться, а чекають у _missed_error.
var _shown := false
var _missed_error := SteamLobby.Fail.NONE
## Коли кому з друзів востаннє надіслано запрошення в поточне лобі: SteamID → мкс.
var _invite_times := {}
var _clicked := -1
## Друг, по квитку якого клікнули (0 — клік не по другові): список може пересортуватись до наступного кадру.
var _clicked_friend := 0
var _back_clicked := false
var _page_frames := 0
var _pointer_moved := false
var _friends_dirty := true
var _next_refresh := 0


func _init(lobby_value: SteamLobby) -> void:
	lobby = lobby_value
	lobby.friends_only_invites = true # сторонній не перезапише запрошення друга, яке гравець розглядає
	lobby.failed.connect(_on_lobby_failed)
	lobby.service.friend_changed.connect(_on_friend_changed)


## Екран показано заново (з головного меню, після гри, на старті з «+connect_lobby»): корінь; кнопки, які ще
## тримають, нічого не натискають. notice_text — чому скінчилась гра. Якщо лобі вже чимось зайняте (вхід за
## запрошенням, прийнятим у клієнті Steam) або чекає запрошення — перший же update перейде на потрібну сторінку.
## Помилка лобі, що сталася, поки екран не був показаний, стає причиною на корені (якщо причини від гри немає).
func open(buttons: Dictionary = {}, devices: Dictionary = {}, notice_text: String = "") -> void:
	_input.prime(buttons, devices)
	_started = false
	_shown = true
	error = SteamLobby.Fail.NONE
	note_key = ""
	_set_page(Page.ROOT)
	notice = notice_text
	notice_key = ""
	if notice_text == "" and _missed_error != SteamLobby.Fail.NONE:
		notice_key = SteamOnline.ERROR_KEYS.get(_missed_error, "hud.net.steam.error.join_failed")
	_missed_error = SteamLobby.Fail.NONE


## Екран закривають (у головне меню): лобі, якщо воно є, покидаємо. Запрошення, яке ще не прийняте, лишається.
func close() -> void:
	if lobby.state != SteamLobby.State.IDLE:
		lobby.cancel()
	_clear_notice()
	_shown = false


## Увійти в лобі за номером (запуск зі Steam із «+connect_lobby <id>»): одразу сторінка «З'єднуємося…».
func join(target: int, now_usec: int) -> void:
	_now = now_usec
	_clear_notice()
	_hosting = false
	_retry_lobby = target
	_set_page(Page.CONNECTING)
	_log("joining lobby %s from the launch arguments" % SteamService.short_id(target))
	if not lobby.join(target, now_usec) and page != Page.ERROR:
		_show_error(lobby.error if lobby.error != SteamLobby.Fail.NONE else SteamLobby.Fail.JOIN_FAILED)


## Чи треба показати цей екран, хоч гравець зараз не на ньому (головне меню): прийшло запрошення друга або лобі
## вже входить кудись (запрошення прийняли в клієнті Steam). Прострочене запрошення уваги не просить (і відкидається).
func wants_attention(now_usec: int) -> bool:
	_now = now_usec
	return lobby.state != SteamLobby.State.IDLE or _has_fresh_invite()


# --- Що показати ---

## Пункти поточної сторінки (значення Item) згори донизу; на FRIENDS — по Item.FRIEND на кожного друга зі списку.
func items() -> Array[int]:
	var out: Array[int] = []
	match page:
		Page.ROOT:
			out.append_array([Item.INVITE_FRIEND, Item.WAIT_INVITE, Item.BACK])
		Page.FRIENDS:
			if lobby.state == SteamLobby.State.WAITING_FRIEND:
				for f in friends:
					out.append(Item.FRIEND)
		Page.WAITING, Page.CONNECTING:
			out.append(Item.CANCEL)
		Page.INVITED:
			out.append_array([Item.ACCEPT, Item.DECLINE])
		Page.ERROR:
			if can_retry():
				out.append(Item.RETRY)
			out.append(Item.BACK)
	return out


func item_count() -> int:
	return items().size()


func title_key() -> String:
	return TITLE_KEYS[page]


## Рядок стану сторінки: {key: ключ перекладу ("" — рядка немає), name: нік для плейсхолдера {name} ("" — без
## ніка)}. Причину кінця минулої гри (notice) app.gd показує на ROOT та INVITED сам — це вже готовий текст.
func status() -> Dictionary:
	match page:
		Page.ROOT:
			return _status(notice_key if notice == "" else "")
		Page.FRIENDS:
			if lobby.state != SteamLobby.State.WAITING_FRIEND:
				return _status(SteamOnline.STATUS_KEYS[SteamLobby.State.CREATING])
			if note_key != "":
				return _status(note_key)
			if invited_id != 0:
				return _status("menu.online.status.waiting_for", lobby.service.name_of(invited_id))
			if friends.is_empty():
				return _status("menu.online.status.no_friends" if friends_total == 0 else "menu.online.status.none_online")
			return _status("menu.online.status.pick_friend")
		Page.WAITING:
			return _status("menu.online.status.waiting_invite")
		Page.INVITED:
			return _status("menu.online.status.invited", inviter_name())
		Page.CONNECTING:
			var key: String = SteamOnline.STATUS_KEYS.get(lobby.state, SteamOnline.STATUS_KEYS[SteamLobby.State.CONNECTING])
			return _status(key)
		Page.ERROR:
			return _status(SteamOnline.ERROR_KEYS.get(error, "hud.net.steam.error.join_failed"))
	return _status("")


## Нік друга, що запрошує ("" — запрошення немає).
func inviter_name() -> String:
	if lobby.pending_invite.is_empty():
		return ""
	return lobby.service.name_of(int(lobby.pending_invite.friend_id))


## Ключ перекладу позначки праворуч на квитку друга index ("" — без позначки): запрошено, вийшов, уже в цій грі.
func friend_note_key(index: int) -> String:
	var friend := friends[index]
	match int(friend.invite):
		SteamLobby.Invite.SENT, SteamLobby.Invite.JOINED:
			return "menu.online.friend.invited"
		SteamLobby.Invite.LEFT:
			return "menu.online.friend.left"
	return "menu.online.friend.in_game" if friend.in_this_game else ""


## Чи є сенс у «Спробувати ще раз» після поточної помилки.
func can_retry() -> bool:
	return not NO_RETRY_FAILS.has(error) and (_hosting or _retry_lobby != 0)


# --- Миша ---

## Миша навелась на пункт index: курсор переходить на нього.
func pointer_hover(index: int) -> void:
	_pointer_moved = true
	if not _press_pending and index >= 0 and index < item_count():
		cursor = index


## Клік мишею по пункту index: як A на ньому; спрацьовує в наступному update.
func pointer_click(index: int) -> void:
	if not _press_pending and index >= 0 and index < item_count() and _click_allowed():
		cursor = index
		_clicked = index
		_clicked_friend = int(friends[index].id) if page == Page.FRIENDS and index < friends.size() else 0


## Клік мишею по підказці «Назад»: як B.
func pointer_back() -> void:
	if _click_allowed():
		_back_clicked = true


## «Назад» не кнопкою меню (клавіша Esc — app.gd): як B, спрацьовує в наступному update.
func request_back() -> void:
	_back_clicked = true


# --- Кадр ---

## Один кадр: стан кнопок (зведених і по пристроях), час → що зробити застосунку.
## {"type": "none" | "back" (у головне меню) | "start" (лобі готове: гра з lobby.transport, lobby.is_host)}.
func update(buttons: Dictionary, devices: Dictionary, now_usec: int) -> Dictionary:
	_now = now_usec
	var pressed := _input.edges(buttons, devices)
	_page_frames += 1
	var none := {"type": "none"}
	if _started:
		return none
	if _sync():
		# Лобі готове, але гравець саме скасовує (квиток «Скасувати» ще відриває корінець або B у цьому ж кадрі):
		# його рішення важливіше — гра не стартує
		var cancelling := _press_pending and (_pressed_action == Item.CANCEL or _pressed_action == Item.BACK)
		if page == Page.CONNECTING or page == Page.FRIENDS:
			cancelling = cancelling or pressed.back or _back_clicked
		if cancelling:
			_log("lobby ready, but the player cancelled: not starting")
			return _back()
		_started = true
		_shown = false
		pressed_item = -1
		_press_pending = false
		_log("lobby ready: starting the game")
		return {"type": "start"}
	var click := _clicked
	var click_friend := _clicked_friend
	var back_click := _back_clicked
	_clicked = -1
	_clicked_friend = 0
	_back_clicked = false
	if _press_pending:
		_press_left -= 1
		if _press_left > 0:
			return none
		_press_pending = false
		pressed_item = -1
		return _activate(_pressed_action, _pressed_friend)
	if page == Page.INVITED and _page_frames <= invite_guard:
		return none
	if pressed.back or back_click:
		return _back()
	var list := items()
	if list.is_empty():
		return none
	if click >= 0 and click_friend != 0:
		# Клік був по другові: шукаємо його квиток у списку, яким він є зараз (міг пересортуватись чи зникнути)
		click = -1
		if page == Page.FRIENDS:
			for i in friends.size():
				if int(friends[i].id) == click_friend:
					click = i
	if click >= 0 and click < list.size():
		cursor = click
		_press(click, list[click], [MenuInput.MOUSE])
		return none
	var step := _input.nav_step(pressed)
	if step != 0:
		cursor = posmod(cursor + step, list.size())
	if pressed.confirm or pressed.toggle:
		var by: Array[String] = []
		for b: String in ["confirm", "toggle"]:
			for id: String in _input.pressed_by[b]:
				if not by.has(id):
					by.append(id)
		_press(cursor, list[cursor], by)
	return none


## Звіряє сторінку зі станом лобі. true — лобі готове, час починати гру.
func _sync() -> bool:
	match lobby.state:
		SteamLobby.State.READY:
			return true
		SteamLobby.State.JOINING, SteamLobby.State.CONNECTING:
			if lobby.state == SteamLobby.State.JOINING and lobby.target_lobby() != 0:
				_hosting = false
				_retry_lobby = lobby.target_lobby()
			if page != Page.CONNECTING:
				_clear_notice() # вхід почався не з цього екрана (клієнт Steam): це вже нова спроба
				_set_page(Page.CONNECTING)
		SteamLobby.State.WAITING_FRIEND:
			if page == Page.CONNECTING:
				_set_page(Page.FRIENDS) # друг вийшов до старту: лобі лишилось, знову список (note_key — чому)
		SteamLobby.State.IDLE:
			if page == Page.CONNECTING or page == Page.FRIENDS:
				_set_page(Page.ROOT) # лобі закрили не з цього екрана
	if page != Page.CONNECTING:
		if _has_fresh_invite():
			var current := _invite_key()
			if page != Page.INVITED:
				_return_page = page
				_set_page(Page.INVITED)
				_shown_invite = current
				_log("invite from %s shown" % SteamService.short_id(int(current.friend_id)))
			elif current != _shown_invite:
				# Показане запрошення замінило інше (нік під пальцем змінився): захист від випадкового натискання —
				# заново, натискання, що вже «відриває корінець», і кліки скасовано
				_shown_invite = current
				_restart_guard()
				_log("invite replaced by one from %s" % SteamService.short_id(int(current.friend_id)))
		elif page == Page.INVITED:
			_set_page(_return_page)
	if page == Page.FRIENDS and lobby.state == SteamLobby.State.WAITING_FRIEND \
			and (_friends_dirty or _now >= _next_refresh):
		_refresh_friends()
	return false


## Чи є неприйняте запрошення, яке ще варто показати. Запрошення від сторонніх лобі не запам'ятовує взагалі
## (friends_only_invites); прострочене (старше за INVITE_TTL_USEC) відкидаємо мовчки.
func _has_fresh_invite() -> bool:
	if lobby.pending_invite.is_empty():
		return false
	if _now - int(lobby.pending_invite.get("at_usec", _now)) > INVITE_TTL_USEC:
		_log("invite from %s expired" % SteamService.short_id(int(lobby.pending_invite.friend_id)))
		lobby.decline_invite()
		return false
	return true


## Яке саме запрошення зараз у лобі: {friend_id, lobby_id}.
func _invite_key() -> Dictionary:
	return {"friend_id": int(lobby.pending_invite.friend_id), "lobby_id": int(lobby.pending_invite.lobby_id)}


## Сторінка та сама, але її вміст підмінили: ввід не діє, як одразу після появи сторінки.
func _restart_guard() -> void:
	pressed_item = -1
	_press_pending = false
	_clicked = -1
	_clicked_friend = 0
	_back_clicked = false
	_page_frames = 0
	_pointer_moved = false
	_input.reset_repeat()


## Перечитує друзів у мережі; курсор лишається на тому самому другові, якщо він ще в списку.
func _refresh_friends() -> void:
	_friends_dirty = false
	_next_refresh = _now + FRIENDS_REFRESH_USEC
	var keep := int(friends[cursor].id) if cursor < friends.size() else 0
	var all := lobby.friends()
	friends_total = all.size()
	friends = []
	for friend in all:
		if friend.online:
			friends.append(friend)
	var found := -1
	for i in friends.size():
		if int(friends[i].id) == keep:
			found = i
	cursor = found if found >= 0 else clampi(cursor, 0, maxi(0, friends.size() - 1))
	if _press_pending:
		# Список змінився під натиснутим квитком: відірваний корінець «їде» разом із другом (або зникає разом із
		# ним); запрошення однаково піде тому, кого натиснули
		pressed_item = -1
		for i in friends.size():
			if int(friends[i].id) == _pressed_friend:
				pressed_item = i


func _press(index: int, action: int, by: Array[String]) -> void:
	pressed_item = index
	pressed_by = by
	_press_pending = true
	_pressed_action = action
	_pressed_friend = int(friends[index].id) if action == Item.FRIEND and index < friends.size() else 0
	_press_left = press_frames


func _activate(action: int, friend_id: int) -> Dictionary:
	var none := {"type": "none"}
	match action:
		Item.INVITE_FRIEND:
			_host()
		Item.WAIT_INVITE:
			_clear_notice()
			_set_page(Page.WAITING)
		Item.FRIEND:
			_invite(friend_id)
		Item.ACCEPT:
			_accept()
		Item.RETRY:
			_retry()
		Item.BACK, Item.DECLINE, Item.CANCEL:
			return _back()
	return none


## «Назад» на поточній сторінці: покинути лобі й піднятись на рівень вище; з кореня — у головне меню.
func _back() -> Dictionary:
	match page:
		Page.ROOT:
			return {"type": "back"}
		Page.INVITED:
			_log("invite from %s declined" % SteamService.short_id(int(lobby.pending_invite.get("friend_id", 0))))
			lobby.decline_invite()
			_set_page(_return_page)
		Page.ERROR:
			error = SteamLobby.Fail.NONE
			if not lobby.service.active:
				return {"type": "back"} # Steam недоступний: на корені робити нічого
			_set_page(Page.ROOT)
		_:
			if lobby.state != SteamLobby.State.IDLE:
				lobby.cancel()
			_set_page(Page.ROOT)
	return {"type": "none"}


func _host() -> void:
	_hosting = true
	_retry_lobby = 0
	_clear_notice()
	_invite_times = {}
	invited_id = 0
	note_key = ""
	friends = []
	_friends_dirty = true
	if lobby.state != SteamLobby.State.IDLE:
		lobby.cancel()
	_set_page(Page.FRIENDS)
	if not lobby.host(_now) and page != Page.ERROR:
		_show_error(lobby.error if lobby.error != SteamLobby.Fail.NONE else SteamLobby.Fail.CREATE_FAILED)


func _invite(friend_id: int) -> void:
	if page != Page.FRIENDS or friend_id == 0:
		return
	if lobby.invite_state(friend_id) == SteamLobby.Invite.SENT and _invite_times.has(friend_id) \
			and _now - int(_invite_times[friend_id]) < REINVITE_USEC:
		invited_id = friend_id # уже запрошений щойно: вдруге не шлемо, лише показуємо, на кого чекаємо
		note_key = ""
		return
	if lobby.invite(friend_id):
		invited_id = friend_id
		note_key = ""
		_invite_times[friend_id] = _now
	else:
		note_key = "menu.online.status.invite_failed"
		_log("invite to %s was not sent" % SteamService.short_id(friend_id))
	_refresh_friends() # позначка «запрошено» на квитку — одразу


func _accept() -> void:
	if lobby.pending_invite.is_empty():
		_set_page(_return_page)
		return
	if _invite_key() != _shown_invite:
		return # у лобі вже не те запрошення, яке бачив гравець: наступний кадр покаже нове й почне захист заново
	_clear_notice()
	_hosting = false
	_retry_lobby = int(lobby.pending_invite.lobby_id)
	_log("invite from %s accepted" % SteamService.short_id(int(lobby.pending_invite.friend_id)))
	_set_page(Page.CONNECTING)
	if not lobby.accept_invite() and page != Page.ERROR:
		_show_error(lobby.error if lobby.error != SteamLobby.Fail.NONE else SteamLobby.Fail.JOIN_FAILED)


func _retry() -> void:
	error = SteamLobby.Fail.NONE
	if _hosting:
		_host()
	elif _retry_lobby != 0:
		var target := _retry_lobby
		_set_page(Page.CONNECTING)
		if not lobby.join(target, _now) and page != Page.ERROR:
			_show_error(lobby.error if lobby.error != SteamLobby.Fail.NONE else SteamLobby.Fail.JOIN_FAILED)
	else:
		_set_page(Page.ROOT)


func _show_error(fail: int) -> void:
	_clear_notice()
	error = fail as SteamLobby.Fail
	_set_page(Page.ERROR)


## Помилка лобі. Хост, у якого друг вийшов до старту, лишається в лобі зі списком друзів; решта — сторінка ERROR.
func _on_lobby_failed(fail: int) -> void:
	if _started:
		return # гра вже йде поверх цього лобі: про кінець сесії повідомить вона сама
	if not _shown:
		_missed_error = fail as SteamLobby.Fail # покажемо причиною на корені, коли екран відкриють
		return
	if lobby.state == SteamLobby.State.WAITING_FRIEND:
		note_key = SteamOnline.ERROR_KEYS.get(fail, "")
		invited_id = 0
		_friends_dirty = true
		return
	_show_error(fail)


func _on_friend_changed(_steam_id: int) -> void:
	_friends_dirty = true


func _set_page(value: Page) -> void:
	if page != value:
		_log("online screen: %s" % Page.keys()[value])
	page = value
	cursor = 0
	pressed_item = -1
	_press_pending = false
	_clicked = -1
	_clicked_friend = 0
	_back_clicked = false
	_page_frames = 0
	_pointer_moved = false
	_input.reset_repeat()
	if value == Page.FRIENDS:
		_friends_dirty = true


## Причину кінця минулої гри (чи пропущену помилку) прибираємо, коли гравець почав щось нове: створив лобі, прийняв
## запрошення, став чекати, вийшов у головне меню. Саме запрошення друга (сторінка INVITED) її не стирає.
func _clear_notice() -> void:
	notice = ""
	notice_key = ""


## Одразу після зміни сторінки клік приймається, лише якщо миша вже рухалась на ній або минув click_guard.
func _click_allowed() -> bool:
	return _pointer_moved or _page_frames >= click_guard


func _status(key: String, name: String = "") -> Dictionary:
	return {"key": key, "name": name}


func _log(text: String) -> void:
	if log_sink.is_valid():
		log_sink.call(text)
