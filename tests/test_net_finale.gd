extends SceneTree
## Фінал онлайн: два справжні екрани гри (scenes/main.tscn, main.gd) в одному дереві, з'єднані LoopbackTransport,
## режим rollback (типовий). Коротка послідовність з однієї кімнати, що проходиться сама (tests/finale_rooms.gd через
## GameScreen.sequence_override). Перевіряємо: фінал бачать обидва ПК, кожен відкриває його сам (нових команд і
## пакетів немає, протокол той самий); сесія під фіналом іде далі, звірка хешів rollback без розбіжностей до кінця;
## один виходить у головне меню (його гру знищують, як це робить app.gd) — другий лишається на фіналі без екрана
## причини й без тосту «Напарник вийшов», і його «У головне меню» працює.
## Відкочений передбачений room_complete — на синтетичних записах у tests/test_finale.gd (FramePresenter).
## GameScreen названо лише динамічно: скрипт тесту компілюється раніше за автозавантаження Settings.
## Запуск: tools/test.sh

const FinaleRooms := preload("res://tests/finale_rooms.gd")

## Скільки тіків щонайбільше чекаємо рукостискання й вибору ролей, а потім — фіналу.
const START_TICKS := 120
const FINALE_TICKS := GameFlow.NEXT_ROOM_FRAMES + 80
## Скільки тіків гра йде під фіналом перед виходом хоста: звірка хешів має встигнути пройти кадри після фіналу.
const UNDER_FINALE_TICKS := 45

var failures := 0
var _ended := 0
var _menu_requests := 0


func _initialize() -> void:
	Engine.max_fps = 60 # headless без обмеження проскакує кадри швидше за тіки фізики
	_run.call_deferred()


func _run() -> void:
	var game_script: GDScript = load("res://scripts/main.gd")
	game_script.sequence_override = FinaleRooms.make([true] as Array[bool])
	DevMode.set_override(DevMode.Override.PLAYER)
	InputManager.pads_override = []
	var protocol := NetProtocol.PROTOCOL_VERSION
	var ends := LoopbackTransport.create_pair(7)
	var host := _game()
	var guest := _game()
	guest.report_net_end = true # як гра з екрана «Грати онлайн»: кінець сесії пішов би застосункові з причиною
	guest.online_ended.connect(func(_text: String, _reason: int) -> void: _ended += 1)
	guest.menu_requested.connect(func() -> void: _menu_requests += 1)
	host.start_session(ends[0], true)
	guest.start_session(ends[1], false)
	for i in START_TICKS:
		if host.session.is_playing() and guest.session.is_playing():
			break
		_pick_roles(host.session, guest.session)
		await physics_frame
	_check(host.session.is_playing() and guest.session.is_playing() and host.session.rollback != null
			and guest.session.rollback != null, "онлайн-сесія rollback грає на обох ПК")
	if not (host.session.is_playing() and guest.session.is_playing()):
		return _finish([host, guest])

	# Обидва бачать фінал
	var host_at := -1
	var guest_at := -1
	for i in FINALE_TICKS:
		if host_at < 0 and host.finale.is_open():
			host_at = i
		if guest_at < 0 and guest.finale.is_open():
			guest_at = i
		if host_at >= 0 and guest_at >= 0:
			break
		await physics_frame
	_check(host_at >= 0 and guest_at >= 0, "остання кімната пройдена: фінал бачать обидва ПК (тіки %d і %d)" % [host_at, guest_at])
	_check(absi(host_at - guest_at) <= RollbackSession.MAX_PREDICTION + 2,
			"фінал з'являється майже одночасно: різниця в межах вікна передбачення (%d тіків)" % absi(host_at - guest_at))
	_check(host.finale_view.visible and guest.finale_view.visible and host.flow.room_index == 0 and guest.flow.room_index == 0
			and host.view.sim != host.flow.sim and guest.view.sim != guest.flow.sim,
			"на обох: фінальний екран, під ним пройдена кімната, а не перша")
	_check(not host.toast_label.visible and not guest.toast_label.visible and not host.slot_labels[0].visible
			and not guest.pause_hint.visible and not guest.net_wait_label.visible, "HUD і тости під фіналом сховані на обох")

	# Сесія під фіналом іде далі, хеші звіряються без розбіжностей
	var host_checked: int = host.session.rollback.last_checked_frame
	await _ticks(UNDER_FINALE_TICKS)
	var hr: RollbackNet = host.session.rollback
	var gr: RollbackNet = guest.session.rollback
	_check(host.session.is_playing() and guest.session.is_playing() and hr.fault == RollbackNet.Fault.NONE
			and gr.fault == RollbackNet.Fault.NONE and not host._desynced and not guest._desynced,
			"під фіналом сесія жива на обох ПК, розсинхрону немає")
	_check(hr.last_checked_frame > host_checked and hr.last_checked_frame > GameFlow.NEXT_ROOM_FRAMES
			and gr.last_checked_frame > GameFlow.NEXT_ROOM_FRAMES,
			"звірка хешів пройшла кадри після фіналу: хост до %d, гість до %d" % [hr.last_checked_frame, gr.last_checked_frame])
	_check(NetProtocol.PROTOCOL_VERSION == protocol and host.frames.pending_count() == 0 and guest.frames.pending_count() == 0
			and host.flow.state_hash() != 0, "фінал не дає команд сесії; версія протоколу та сама")
	_check(not host.flow.paused and not guest.flow.paused and not host.menu.is_open() and not guest.menu.is_open(),
			"паузи під фіналом немає")

	# Хост іде в головне меню першим (app.gd знищує його гру: BYE напарнику)
	host.free()
	host = null
	await _ticks(12)
	_check(guest.session == null and guest.finale.is_open() and guest.finale_view.visible,
			"напарник вийшов із фіналу першим: сесія скінчилась, я лишаюсь на фіналі")
	_check(_ended == 0 and not guest.toast_label.visible and not guest.role_view.visible and _menu_requests == 0,
			"без екрана причини й без тосту «Напарник вийшов із гри»")
	await _wait(func() -> bool: return guest.finale.accepts_input(), FinaleMenu.INPUT_GUARD + 10)
	_key(KEY_ENTER, true)
	await _ticks(3)
	_key(KEY_ENTER, false)
	await _ticks(MenuInput.PRESS_FRAMES + 3)
	_check(_menu_requests == 1 and _ended == 0, "«У головне меню» на фіналі після виходу напарника — звичайний вихід у меню, рівно раз")
	_finish([guest])


func _game() -> Node:
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.net_cli = NetCli.parse(PackedStringArray())
	game.net_cli.delay = 3 # фіксована затримка вводу: старт не чекає замірів RTT (майже секунду)
	root.add_child(game)
	return game


func _pick_roles(host: NetSession, guest: NetSession) -> void:
	if guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
		guest.set_role_cursor(Sim.HEAVY)
		guest.confirm_role()
	if host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
		host.set_role_cursor(Sim.LIGHT)
		host.confirm_role()


func _finish(games: Array) -> void:
	print("  frames used: %d of 600 (test.sh hang guard)" % Engine.get_process_frames())
	for g: Node in games:
		if g != null:
			g.free()
	(load("res://scripts/main.gd") as GDScript).sequence_override = null
	DevMode.set_override(DevMode.Override.NONE)
	InputManager.pads_override = null
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _wait(cond: Callable, max_ticks: int) -> void:
	for i in max_ticks:
		if cond.call():
			return
		await physics_frame


func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


func _ticks(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
