extends SceneTree
## NetSession, LockstepFrameSource і LagTransport (P6 крок 7, ADR-0014) без ENet: два кінці LoopbackTransport у пам'яті,
## час змодельований (годинник каналу), сесії крокують 60 Гц. Перевіряємо: рукостискання HELLO → WELCOME → вибір
## ролей → START → READY → PLAYING; REJECT за версією протоколу, Godot, різним хешем даних і DATA_HASH_ERROR; конфлікт
## ролей (другий, хто закріпив, отримує відмову) з обох боків і одночасно; скасування; тайм-аут з'єднання й тиші,
## розрив, BYE; RTT; гра двох GameFlow через LockstepFrameSource з однаковим хешем стану й командами на тому самому
## кадрі; LagTransport затримує, губить лише ненадійні й не переставляє надійні.
##
## Запуск: godot --headless --path . --script res://tests/test_net_session.gd

const ScriptedInput := preload("res://tests/scripted_input.gd")

const SEED := 7007
const GODOT := "4.7.2.stable.official.test"
const DATA := 0x1234_5678_9abc
## Тік 60 Гц у мікросекундах.
const TICK_USEC := 16667
const LATENCY_MS := 30.0
const JITTER_MS := 10.0
## Скільки кадрів грають два ПК у тесті гри і на якому кадрі гість просить перезапуск, а хост — іншу кімнату.
const PLAY_FRAMES := 900
const RESTART_AT := 300
const SELECT_AT := 600
const SELECT_ROOM := 2

var failures := 0


## Один ПК у тесті гри.
class Peer:
	extends RefCounted
	var session: NetSession
	var source: LockstepFrameSource
	var flow: GameFlow
	var gen: RefCounted
	var started := 0
	var hashes := {}
	var room_starts: Array[int] = []


func _init() -> void:
	_test_handshake_and_start()
	_test_reject()
	_test_reject_protocol()
	_test_role_conflict_host_first()
	_test_role_conflict_guest_first()
	_test_role_conflict_same_tick()
	_test_role_cancel()
	_test_connect_timeout()
	_test_silence_timeout()
	_test_handshake_timeout()
	_test_disconnect_and_bye()
	_test_rtt()
	_test_play()
	_test_lag_transport()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)


## Пара сесій над LoopbackTransport: [host, guest, link]. Сесії вже стартували в момент 0.
func _pair(host_data: int = DATA, guest_data: int = DATA, host_godot: String = GODOT, guest_godot: String = GODOT,
		room: int = 0, latency_ms: float = LATENCY_MS, jitter_ms: float = JITTER_MS, loss: float = 0.0) -> Array:
	var ends := LoopbackTransport.create_pair(SEED, latency_ms, jitter_ms, loss)
	var host := NetSession.new(ends[0], true, host_godot, host_data, room)
	var guest := NetSession.new(ends[1], false, guest_godot, guest_data)
	var link := ends[0].link()
	host.start(link.now_usec)
	guest.start(link.now_usec)
	return [host, guest, link]


## Крокує обидві сесії ticks тіків (60 Гц). skip_guest — гість мовчить (не оновлюється).
func _run(p: Array, ticks: int, skip_guest: bool = false) -> void:
	var link: LoopbackTransport.Link = p[2]
	for i in ticks:
		link.advance_usec(TICK_USEC)
		(p[0] as NetSession).update(link.now_usec)
		if not skip_guest:
			(p[1] as NetSession).update(link.now_usec)


func _test_handshake_and_start() -> void:
	var p := _pair(DATA, DATA, GODOT, GODOT, 3)
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	var starts := [0, 0]
	host.started.connect(func() -> void: starts[0] += 1)
	guest.started.connect(func() -> void: starts[1] += 1)
	_check(host.state == NetSession.State.HANDSHAKE and guest.state == NetSession.State.HANDSHAKE,
			"loopback з'єднаний одразу: обидва в HANDSHAKE")
	_run(p, 30)
	_check(host.state == NetSession.State.ROLES and guest.state == NetSession.State.ROLES, "HELLO → WELCOME: обидва в ROLES")
	_check(host.my_role() == Sim.HEAVY and guest.my_role() == Sim.LIGHT, "типово курсор хоста на важкому, гостя — на легкому")
	_check(host.partner_cursor() == Sim.LIGHT and guest.partner_cursor() == Sim.HEAVY, "кожен бачить курсор напарника")
	guest.set_role_cursor(Sim.HEAVY)
	_run(p, 10)
	_check(host.partner_cursor() == Sim.HEAVY, "хост бачить, що гість перевів курсор на важкого")
	guest.set_role_cursor(Sim.LIGHT)
	host.confirm_role()
	_run(p, 10)
	_check(guest.partner_locked() and host.my_locked(), "закріплення хоста видно гостю")
	_check(host.state == NetSession.State.ROLES, "поки гість не закріпив — гра не стартує")
	guest.confirm_role()
	_check(guest.lock_pending, "гість чекає відповіді хоста")
	_run(p, 30)
	_check(host.state == NetSession.State.PLAYING and guest.state == NetSession.State.PLAYING, "START → READY: обидва PLAYING")
	_check(starts == [1, 1], "сигнал started — рівно раз на кожному ПК (%s)" % str(starts))
	_check(host.local_role == Sim.HEAVY and host.partner_role == Sim.LIGHT and guest.local_role == Sim.LIGHT
			and guest.partner_role == Sim.HEAVY, "ролі зі START: хост важкий, гість легкий")
	_check(host.lockstep.local_slot == Sim.HEAVY and guest.lockstep.local_slot == Sim.LIGHT,
			"Lockstep.local_slot = своя роль на обох ПК")
	_check(guest.room_index == 3 and guest.input_delay == Lockstep.DEFAULT_INPUT_DELAY,
			"гість отримав кімнату хоста (3) і затримку 4 кадри")


func _test_reject() -> void:
	var cases := [
		[DATA, DATA + 1, GODOT, GODOT, NetProtocol.Reject.DATA, "різні хеші даних"],
		[DATA, NetProtocol.DATA_HASH_ERROR, GODOT, GODOT, NetProtocol.Reject.DATA, "гість не порахував хеш даних"],
		[NetProtocol.DATA_HASH_ERROR, DATA, GODOT, GODOT, NetProtocol.Reject.DATA, "хост не порахував хеш даних"],
		[NetProtocol.DATA_HASH_ERROR, NetProtocol.DATA_HASH_ERROR, GODOT, GODOT, NetProtocol.Reject.DATA,
				"обидва DATA_HASH_ERROR (рівні, але це помилка)"],
		[DATA, DATA, GODOT, "4.7.1.stable", NetProtocol.Reject.GODOT, "різні версії Godot"],
	]
	for c: Array in cases:
		var p := _pair(c[0], c[1], c[2], c[3])
		var ends := [-1, -1]
		(p[0] as NetSession).ended.connect(func(r: int) -> void: ends[0] = r)
		(p[1] as NetSession).ended.connect(func(r: int) -> void: ends[1] = r)
		_run(p, 30)
		var host: NetSession = p[0]
		var guest: NetSession = p[1]
		_check(guest.state == NetSession.State.ENDED and guest.end_reason == NetSession.End.REJECTED
				and guest.reject_reason == c[4], "%s: гість отримав REJECT(%d), а не %d" % [c[5], c[4], guest.reject_reason])
		_check(host.state == NetSession.State.ENDED and host.reject_reason == c[4], "%s: хост теж завершив сесію" % c[5])
		_check(ends == [NetSession.End.REJECTED, NetSession.End.REJECTED], "%s: сигнал ended на обох" % c[5])
		_check(host.lockstep == null and guest.lockstep == null, "%s: гра не стартувала" % c[5])


## Гість зі старшою версією протоколу: HELLO іншої версії хост читає (тіло заморожене) і відповідає REJECT(PROTOCOL).
func _test_reject_protocol() -> void:
	var ends := LoopbackTransport.create_pair(SEED)
	var host := NetSession.new(ends[0], true, GODOT, DATA)
	host.start(0)
	var hello := NetProtocol.encode_hello(GODOT, DATA)
	hello[2] = NetProtocol.PROTOCOL_VERSION + 1
	ends[1].send(hello, true)
	host.update(TICK_USEC)
	var got := ends[1].poll()
	var msg := NetProtocol.decode(got[0]) if got.size() == 1 else {}
	_check(not msg.is_empty() and msg.type == NetProtocol.Msg.REJECT and msg.reason == NetProtocol.Reject.PROTOCOL,
			"HELLO іншої версії протоколу → REJECT(PROTOCOL)")
	_check(host.state == NetSession.State.ENDED and host.end_reason == NetSession.End.REJECTED, "хост завершив сесію")


## У ROLES обидва, далі хост закріплює важкого.
func _to_roles() -> Array:
	var p := _pair()
	_run(p, 30)
	return p


func _test_role_conflict_host_first() -> void:
	var p := _to_roles()
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	host.confirm_role() # важкий
	_run(p, 10)
	guest.set_role_cursor(Sim.HEAVY)
	guest.confirm_role()
	_run(p, 10)
	_check(guest.denied and not guest.my_locked() and not guest.lock_pending, "гість закріплює зайняту роль → відмова")
	_check(host.my_locked() and host.my_role() == Sim.HEAVY and host.state == NetSession.State.ROLES,
			"хост лишився важким, гра не стартувала")
	guest.set_role_cursor(Sim.LIGHT)
	_check(not guest.denied, "наступна дія гравця знімає позначку відмови")
	guest.confirm_role()
	_run(p, 30)
	_check(host.is_playing() and guest.is_playing() and guest.local_role == Sim.LIGHT, "гість обрав іншу — гра стартує")


func _test_role_conflict_guest_first() -> void:
	var p := _to_roles()
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	guest.set_role_cursor(Sim.HEAVY)
	guest.confirm_role()
	_run(p, 10)
	_check(guest.my_locked() and host.partner_locked(), "гість закріпив важкого першим")
	host.confirm_role() # курсор хоста теж на важкому
	_check(host.denied and not host.my_locked(), "хост закріплює зайняту гостем роль → відмова (локально)")
	host.set_role_cursor(Sim.LIGHT)
	host.confirm_role()
	_run(p, 30)
	_check(host.is_playing() and guest.is_playing(), "хост обрав легкого — гра стартує")
	_check(host.local_role == Sim.LIGHT and guest.local_role == Sim.HEAVY and host.lockstep.local_slot == Sim.LIGHT
			and guest.lockstep.local_slot == Sim.HEAVY, "хост легкий (слот 1), гість важкий (слот 0)")


## Обидва закріплюють важкого в той самий тік: арбітр — хост, його закріплення локальне й раніше за пакет гостя.
func _test_role_conflict_same_tick() -> void:
	var p := _to_roles()
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	guest.set_role_cursor(Sim.HEAVY)
	guest.confirm_role()
	host.confirm_role()
	_run(p, 10)
	_check(host.my_locked() and guest.denied and not guest.my_locked(), "одночасно: хост закріпив, гість отримав відмову")
	_check(host.state == NetSession.State.ROLES, "конфлікт не стартує гру")


func _test_role_cancel() -> void:
	var p := _to_roles()
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	guest.confirm_role() # легкий
	_run(p, 10)
	_check(host.partner_locked(), "гість закріпив легкого")
	guest.cancel_role()
	_run(p, 10)
	_check(not host.partner_locked() and not guest.my_locked(), "скасування знімає закріплення в обох")
	host.confirm_role()
	_run(p, 10)
	_check(host.state == NetSession.State.ROLES, "хост закріпив, гість ні — гра не стартує")
	host.cancel_role()
	_run(p, 10)
	_check(not guest.partner_locked(), "хост теж може скасувати")


func _test_connect_timeout() -> void:
	var ends := LoopbackTransport.create_pair(SEED)
	ends[0].set_peer_connected(false)
	ends[1].set_peer_connected(false)
	var host := NetSession.new(ends[0], true, GODOT, DATA)
	var guest := NetSession.new(ends[1], false, GODOT, DATA)
	host.start(0)
	guest.start(0)
	guest.update(NetSession.CONNECT_TIMEOUT_USEC - TICK_USEC)
	_check(guest.state == NetSession.State.CONNECTING, "гість ще чекає з'єднання")
	guest.update(NetSession.CONNECT_TIMEOUT_USEC + TICK_USEC)
	_check(guest.state == NetSession.State.ENDED and guest.end_reason == NetSession.End.CONNECT_FAILED,
			"гість без з'єднання 5 с → CONNECT_FAILED")
	host.update(60 * 1000000)
	_check(host.state == NetSession.State.CONNECTING, "хост чекає гостя скільки завгодно")
	# З'єднання прийшло пізніше — хост переходить до рукостискання
	ends[0].set_peer_connected(true)
	_check(host.state == NetSession.State.HANDSHAKE, "подія connected → HANDSHAKE")


func _test_silence_timeout() -> void:
	var p := _to_roles()
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	_run(p, 60 * 4)
	_check(host.state == NetSession.State.ROLES and guest.state == NetSession.State.ROLES,
			"4 с обирають ролі — PING тримає сесію живою")
	# + запас на пакети, що ще були в дорозі, коли гість замовк
	var ticks_to_timeout := NetSession.TIMEOUT_USEC / TICK_USEC + 10
	_run(p, ticks_to_timeout, true)
	_check(host.state == NetSession.State.ENDED and host.end_reason == NetSession.End.TIMEOUT,
			"гість замовк на TIMEOUT_USEC → хост завершує з TIMEOUT")
	_run(p, 1)
	_check(guest.state == NetSession.State.ENDED and guest.end_reason == NetSession.End.TIMEOUT,
			"гість отримав BYE(TIMEOUT) або сам дочекався тайм-ауту")


## Рукостискання не завершується (HELLO чи WELCOME так і не дійшов), хоча PING-и ходять і «тиші» немає: сесія не
## має стояти в HANDSHAKE вічно. Модель: обидва кінці вважають себе хостами, тож HELLO не шле ніхто.
func _test_handshake_timeout() -> void:
	var ends := LoopbackTransport.create_pair(SEED, LATENCY_MS, JITTER_MS)
	var a := NetSession.new(ends[0], true, GODOT, DATA)
	var b := NetSession.new(ends[1], true, GODOT, DATA)
	var link := ends[0].link()
	a.start(link.now_usec)
	b.start(link.now_usec)
	var p := [a, b, link]
	_run(p, (NetSession.HANDSHAKE_TIMEOUT_USEC - 500_000) / TICK_USEC)
	_check(a.state == NetSession.State.HANDSHAKE and b.state == NetSession.State.HANDSHAKE
			and a.silence_usec() < NetSession.TIMEOUT_USEC / 10,
			"рукостискання ще триває; PING-и ходять, тиші немає")
	_run(p, 60)
	_check(a.state == NetSession.State.ENDED and a.end_reason == NetSession.End.TIMEOUT
			and b.state == NetSession.State.ENDED and b.end_reason == NetSession.End.TIMEOUT,
			"рукостискання довше за HANDSHAKE_TIMEOUT_USEC → TIMEOUT, попри живі PING-и")
	# Звичайне рукостискання ліміту не помічає: довгий вибір ролей після нього сесію не рве
	var q := _to_roles()
	_run(q, NetSession.HANDSHAKE_TIMEOUT_USEC / TICK_USEC + 120)
	_check((q[0] as NetSession).state == NetSession.State.ROLES and (q[1] as NetSession).state == NetSession.State.ROLES,
			"після рукостискання ліміт не діє: ролі можна обирати довше")


func _test_disconnect_and_bye() -> void:
	var p := _to_roles()
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	(guest.transport as LoopbackTransport).set_peer_connected(false)
	_check(guest.state == NetSession.State.ENDED and guest.end_reason == NetSession.End.DISCONNECTED,
			"подія disconnected → DISCONNECTED")
	var q := _to_roles()
	host = q[0]
	guest = q[1]
	guest.close()
	_check(guest.state == NetSession.State.ENDED and guest.end_reason == NetSession.End.LOCAL_QUIT, "close() → LOCAL_QUIT")
	_run(q, 10)
	_check(host.state == NetSession.State.ENDED and host.end_reason == NetSession.End.PARTNER_QUIT, "BYE(QUIT) → PARTNER_QUIT")


func _test_rtt() -> void:
	var p := _pair(DATA, DATA, GODOT, GODOT, 0, 40.0, 0.0)
	_run(p, 90)
	var rtt: int = (p[0] as NetSession).rtt_ms
	# 2 × 40 мс плюс до одного тіку на відповідь (пакети розбираються раз на тік)
	_check(rtt >= 80 and rtt <= 80 + 2 * TICK_USEC / 1000, "RTT ≈ 2 × затримка (%d мс)" % rtt)


## Повна гра: дві сесії, два GameFlow, LockstepFrameSource з обох боків, мережа 30 ± 10 мс із втратою 10%.
func _test_play() -> void:
	var seq := RoomSequence.build(RoomPool.new())
	var p := _pair(DATA, DATA, GODOT, GODOT, 0, LATENCY_MS, JITTER_MS, 0.1)
	var link: LoopbackTransport.Link = p[2]
	var peers: Array[Peer] = []
	for i in 2:
		var peer := Peer.new()
		peer.session = p[i]
		peer.gen = ScriptedInput.new(SEED + i)
		peers.append(peer)
		var start := func() -> void:
			peer.started += 1
			peer.flow = GameFlow.from_sequence(seq, peer.session.room_index)
			var provider := func() -> Dictionary:
				return peer.gen.input_for(peer.source.lock.local_next(), peer.flow.sim, peer.session.local_role)
			peer.source = LockstepFrameSource.new(peer.session, provider)
		peer.session.started.connect(start)
	_run(p, 30)
	peers[1].session.set_role_cursor(Sim.HEAVY) # гість — важкий, хост — легкий
	peers[1].session.confirm_role()
	_run(p, 10)
	peers[0].session.set_role_cursor(Sim.LIGHT)
	peers[0].session.confirm_role()
	var guard := 0
	var restart_sent := false
	var select_sent := false
	while (peers[0].hashes.size() < PLAY_FRAMES or peers[1].hashes.size() < PLAY_FRAMES) and guard < PLAY_FRAMES * 4:
		guard += 1
		link.advance_usec(TICK_USEC)
		for peer in peers:
			peer.session.update(link.now_usec)
			if not peer.session.is_playing():
				continue
			if peer == peers[1] and not restart_sent and peer.source.last_frame() >= RESTART_AT:
				peer.source.queue_command(NetProtocol.Cmd.RESTART)
				restart_sent = true
			if peer == peers[0] and not select_sent and peer.source.last_frame() >= SELECT_AT:
				peer.source.queue_command(NetProtocol.Cmd.SELECT_ROOM, SELECT_ROOM)
				select_sent = true
			var frame: Variant = peer.source.next_frame()
			if frame == null:
				continue
			var res := peer.flow.step_frame(frame)
			peer.source.on_frame_applied(peer.flow)
			peer.hashes[peer.source.last_frame()] = peer.flow.state_hash()
			if res.room_started:
				peer.room_starts.append(peer.source.last_frame())
	_check(peers[0].started == 1 and peers[1].started == 1, "started — раз на кожному ПК")
	_check(peers[0].hashes.size() >= PLAY_FRAMES and peers[1].hashes.size() >= PLAY_FRAMES,
			"обидва ПК зіграли %d кадрів (%d і %d за %d тіків)" % [PLAY_FRAMES, peers[0].hashes.size(),
			peers[1].hashes.size(), guard])
	var same := true
	for f: int in peers[0].hashes:
		if peers[1].hashes.has(f) and peers[1].hashes[f] != peers[0].hashes[f]:
			same = false
	_check(same, "хеш стану GameFlow однаковий на кожному спільному кадрі")
	_check(not peers[0].source.desynced and not peers[1].source.desynced and peers[0].session.lockstep.desync_frame < 0,
			"розсинхрону не виявлено")
	_check(peers[0].room_starts.size() == 2 and peers[0].room_starts == peers[1].room_starts,
			"перезапуск гостя і вибір кімнати хостом — на тих самих кадрах обох ПК (%s / %s)"
			% [str(peers[0].room_starts), str(peers[1].room_starts)])
	_check(peers[0].flow.room_index == SELECT_ROOM and peers[1].flow.room_index == SELECT_ROOM,
			"обидва в кімнаті %d" % SELECT_ROOM)
	_check(peers[0].room_starts.size() == 2 and peers[0].room_starts[0] > RESTART_AT
			and peers[0].room_starts[0] <= RESTART_AT + Lockstep.DEFAULT_INPUT_DELAY + 2,
			"команда застосовується через input_delay кадрів після черги")
	# Хеш GameFlow чутливий до паузи й кімнати, а не лише до Sim
	var a := GameFlow.from_sequence(seq, 1)
	var b := GameFlow.from_sequence(seq, 1)
	_check(a.state_hash() == b.state_hash(), "GameFlow.state_hash: однакові стани — однаковий хеш")
	b.apply_command(NetProtocol.Cmd.PAUSE)
	_check(a.state_hash() != b.state_hash(), "GameFlow.state_hash: пауза змінює хеш")
	# Розриваємо цикли peer → session → сигнал started → лямбда → peer (інакше витік об'єктів на виході)
	for peer in peers:
		peer.source = null
		peer.session = null


func _test_lag_transport() -> void:
	var ends := LoopbackTransport.create_pair(SEED)
	var now := [0]
	var lag := LagTransport.new(ends[0], 50.0, 0.0, 0.5)
	lag.clock = func() -> int: return now[0]
	lag.rng.seed = SEED
	for i in 100:
		var b := PackedByteArray([i])
		lag.send(b, i % 2 == 0) # парні — надійні
	_check(ends[1].poll().is_empty(), "до затримки нічого не відправлено")
	now[0] = 49_000
	lag.poll()
	_check(ends[1].poll().is_empty(), "за 49 мс ще нічого")
	now[0] = 50_000
	lag.poll()
	var got := ends[1].poll()
	var reliable_order: Array[int] = []
	var unreliable := 0
	for b in got:
		if b[0] % 2 == 0:
			reliable_order.append(b[0])
		else:
			unreliable += 1
	var expected: Array[int] = []
	for i in range(0, 100, 2):
		expected.append(i)
	_check(reliable_order == expected, "надійні дійшли всі й у порядку")
	_check(unreliable > 10 and unreliable < 40, "ненадійні губляться (дійшло %d із 50 при втраті 0,5)" % unreliable)
	_check(lag.lost == 50 - unreliable and lag.in_flight() == 0, "лічильник втрат збігається, у дорозі порожньо")
