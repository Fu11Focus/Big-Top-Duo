extends SceneTree
## ENetTransport на localhost (P6 крок 7): хост і гість в одному процесі. З'єднання як подія, пакети обома каналами
## в обидва боки, другий гість не приймається, розрив видно напарнику; далі дві NetSession поверх ENet проходять
## HELLO → ролі → START → READY і грають кадри через LockstepFrameSource з однаковим хешем стану.
##
## Справжня мережа: тут дозволено реальний час (OS.delay_msec, Time) — це тест адаптера, а не симуляції.
## Порт — із діапазону 47000+ за PID, щоб паралельні прогони не заважали одне одному.
## Запуск: godot --headless --path . --script res://tests/test_enet.gd

const ScriptedInput := preload("res://tests/scripted_input.gd")

## Скільки мілісекунд реального часу максимум чекати на кожен етап.
const WAIT_MS := 4000
const PLAY_FRAMES := 240
## Скільки чекати, чи не під'єднається зайвий гість.
const EXTRA_WAIT_MS := 600

var failures := 0
var port := 47000 + OS.get_process_id() % 1000


func _init() -> void:
	_test_transport()
	port += 1
	_test_sessions()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)


## Опитує транспорти, доки cond не стане true або не мине WAIT_MS. Повертає зібрані пакети кожного.
func _pump(transports: Array, cond: Callable, wait_ms: int = WAIT_MS) -> Array:
	var got: Array = []
	for t in transports:
		got.append([] as Array[PackedByteArray])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < wait_ms:
		for i in transports.size():
			(got[i] as Array).append_array((transports[i] as NetTransport).poll())
		if cond.call(got):
			break
		OS.delay_msec(2)
	return got


func _test_transport() -> void:
	var host := ENetTransport.create_host(port)
	var guest := ENetTransport.create_client("127.0.0.1", port)
	_check(host != null and guest != null, "хост і гість створені (порт %d)" % port)
	if host == null or guest == null:
		return
	var events := {"host_conn": 0, "guest_conn": 0, "host_disc": 0}
	host.connected.connect(func() -> void: events.host_conn += 1)
	guest.connected.connect(func() -> void: events.guest_conn += 1)
	host.disconnected.connect(func() -> void: events.host_disc += 1)
	_pump([host, guest], func(_g: Array) -> bool: return host.is_peer_connected() and guest.is_peer_connected())
	_check(host.is_peer_connected() and guest.is_peer_connected(), "з'єднання встановлено")
	_check(events.host_conn == 1 and events.guest_conn == 1, "подія connected — рівно раз на кожному кінці")
	host.send(PackedByteArray([1, 2, 3]), true)
	host.send(PackedByteArray([4]), false)
	guest.send(PackedByteArray([9, 9]), true)
	guest.send(PackedByteArray([8]), false)
	var got := _pump([host, guest], func(g: Array) -> bool: return (g[0] as Array).size() >= 2 and (g[1] as Array).size() >= 2)
	var to_guest: Array = got[1]
	var to_host: Array = got[0]
	_check(to_guest.has(PackedByteArray([1, 2, 3])) and to_guest.has(PackedByteArray([4])),
			"гість отримав надійний і ненадійний пакети хоста")
	_check(to_host.has(PackedByteArray([9, 9])) and to_host.has(PackedByteArray([8])),
			"хост отримав надійний і ненадійний пакети гостя")
	# Другий гість не приймається
	var extra := ENetTransport.create_client("127.0.0.1", port)
	if extra != null:
		_pump([host, guest, extra], func(_g: Array) -> bool: return extra.is_peer_connected(), EXTRA_WAIT_MS)
		_check(not extra.is_peer_connected(), "другого гостя хост не приймає")
		extra.close()
	guest.close()
	_pump([host], func(_g: Array) -> bool: return events.host_disc > 0)
	_check(events.host_disc == 1 and not host.is_peer_connected(), "гість закрився — хост бачить розрив")
	host.close()


func _test_sessions() -> void:
	var host_t := ENetTransport.create_host(port)
	var guest_t := ENetTransport.create_client("127.0.0.1", port)
	if host_t == null or guest_t == null:
		_check(false, "транспорти для сесій створені")
		return
	var seq := RoomSequence.build(RoomPool.new())
	var sessions: Array[NetSession] = [NetSession.new(host_t, true, "g", 42), NetSession.new(guest_t, false, "g", 42)]
	var flows: Array[GameFlow] = [null, null]
	var sources: Array[LockstepFrameSource] = [null, null]
	var hashes: Array[Dictionary] = [{}, {}]
	for i in 2:
		var gen := ScriptedInput.new(100 + i)
		var start := func() -> void:
			flows[i] = GameFlow.from_sequence(seq, sessions[i].room_index)
			var provider := func() -> Dictionary:
				return gen.input_for(sources[i].lock.local_next(), flows[i].sim, sessions[i].local_role)
			sources[i] = LockstepFrameSource.new(sessions[i], provider)
		sessions[i].started.connect(start)
		sessions[i].start(Time.get_ticks_usec())
	var t0 := Time.get_ticks_msec()
	var picked := false
	while Time.get_ticks_msec() - t0 < WAIT_MS * 2:
		var now := Time.get_ticks_usec()
		for i in 2:
			sessions[i].update(now)
		if not picked and sessions[0].state == NetSession.State.ROLES and sessions[1].state == NetSession.State.ROLES:
			sessions[0].confirm_role()
			sessions[1].confirm_role()
			picked = true
		for i in 2:
			if not sessions[i].is_playing():
				continue
			var frame: Variant = sources[i].next_frame()
			if frame != null:
				flows[i].step_frame(frame)
				sources[i].on_frame_applied(flows[i])
				hashes[i][sources[i].last_frame()] = flows[i].state_hash()
		if hashes[0].size() >= PLAY_FRAMES and hashes[1].size() >= PLAY_FRAMES:
			break
		OS.delay_msec(4)
	_check(sessions[0].is_playing() and sessions[1].is_playing(), "дві сесії поверх ENet дійшли до PLAYING")
	_check(hashes[0].size() >= PLAY_FRAMES and hashes[1].size() >= PLAY_FRAMES,
			"зіграно %d кадрів (%d / %d)" % [PLAY_FRAMES, hashes[0].size(), hashes[1].size()])
	var same := true
	for f: int in hashes[0]:
		if hashes[1].has(f) and hashes[1][f] != hashes[0][f]:
			same = false
	_check(same and sources[0] != null and not sources[0].desynced and not sources[1].desynced,
			"хеші стану однакові, розсинхрону немає")
	sessions[1].close()
	var t1 := Time.get_ticks_msec()
	while sessions[0].state != NetSession.State.ENDED and Time.get_ticks_msec() - t1 < WAIT_MS:
		sessions[0].update(Time.get_ticks_usec())
		OS.delay_msec(2)
	_check(sessions[0].end_reason == NetSession.End.PARTNER_QUIT,
			"гість вийшов — хост отримав BYE раніше за розрив: PARTNER_QUIT (%s)" % NetSession.End.keys()[sessions[0].end_reason])
	sessions[0].close()
	# Розриваємо цикли лямбд (сесія → started → лямбда → масиви з сесіями)
	sources.fill(null)
	sessions.clear()
