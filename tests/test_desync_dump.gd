extends SceneTree
## Дамп розсинхрону rollback (P7 крок 9): DesyncDump (збирання й порівняння, чиста логіка), DesyncDumpFile (запис і
## ліміт файлів), кадр і хеш розбіжності в BYE(DESYNC) протоколу v5.
##
## Два повні стеки, як у грі (NetSession + RollbackNet + RollbackFrameSource + GameFlow) через LoopbackTransport.
## Стан одного ПК штучно псується (зсув героя); дамп пишеться там само, де в main.gd: на ПК, що виявив розбіжність, —
## на NetSession.rollback_failed, на ПК напарника — на ended(PARTNER_DESYNC). Перевіряє: дампи формують обидва, кадр
## розбіжності однаковий (у напарника — з BYE), хеші навхрест збігаються; порівняння дампів (після запису в текст і
## розбору, як із файлів) дає перший кадр із різними хешами — рівно наступний після псування — і рівно зіпсоване
## поле; ввід і команди сесії в обох журналах однакові; підроблений ввід і параметри сесії порівняння помічає;
## помилка сесії без розбіжності хешів теж дає дампи на обох ПК; збирання дампу не змінює стан; назви полів
## Sim.Player.FIELDS / Sim.Crate.FIELDS / Sim.WORLD_FIELDS відповідають знімку (кожна назва — на своєму місці); BYE з
## кадром, якого ПК ще не підтвердив; зіпсований JSON порівняння відхиляє з поясненням; файли пишуться й обрізаються
## до ліміту (щойно записаний не видаляється); коміт читається зі звичайного .git, worktree і packed-refs.
##
## Запуск: tools/test.sh

const ScriptedInput := preload("res://tests/scripted_input.gd")
const F := preload("res://tests/solver_fixtures.gd")

const GODOT := "4.7.2.stable.official.test"
const DATA := 0x7070_1515
const TICK_USEC := 16667
const ROOM := "room.big_top.title"
const HANDSHAKE_TICKS := 600
## Скільки тіків даємо на гру до псування і на вихід обох ПК із сесії після нього.
const PLAY_TICKS := 900
const END_DEADLINE_TICKS := 300
## На скільки одиниць Sim зсуваємо героя 0 на зіпсованому ПК.
const CORRUPT_DX := 2.0
## Кадр сесії, після якого можна псувати стан (журнал команд і вікна історії вже заповнені).
const CORRUPT_AFTER_FRAME := 300
## Тіки гри, на яких хост ставить паузу й знімає її (команди сесії для журналу дампу).
const PAUSE_TICK := 60
const RESUME_TICK := 100
## Тимчасова папка дампів тесту.
const TEST_DIR := "user://desync_test"

var failures := 0


class Peer:
	extends RefCounted
	var name := ""
	var session: NetSession
	var flow: GameFlow
	var source: RollbackFrameSource
	var gen: RefCounted
	## Команди за тіком гри: тік → [cmd, arg].
	var plan := {}
	## Дамп цього ПК і скільки разів його збирали.
	var dump := {}
	var dumps := 0
	## Хеш стану до і після збирання дампу (збирання нічого не змінює).
	var hash_before := 0
	var hash_after := 0

	func local_input() -> Dictionary:
		var rs := session.rollback.session if session.rollback != null else null
		return gen.input_for(rs.local_next() if rs != null else 0, flow.sim, session.local_role)

	## Як main.gd _dump_desync: зібрати дамп із поточного стану сесії.
	func make_dump() -> void:
		hash_before = flow.state_hash()
		dump = DesyncDump.build(session, source, {"time": "2026-12-11T10:00:0%d" % dumps, "game": "test",
				"commit": "abc123", "room_title": ROOM})
		hash_after = flow.state_hash()
		dumps += 1


func _init() -> void:
	_test_field_names()
	_test_desync(false)
	_test_desync(true)
	_test_session_fault()
	_test_early_bye()
	_test_bad_dumps()
	_test_files()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


# --- Пара ПК ---

func _flow(start_room: int) -> GameFlow:
	var loader := func(index: int) -> LevelData:
		return Rooms.load_room(index) if index < Rooms.count() else LevelData.test_level()
	return GameFlow.new(loader, Rooms.count(), start_room)


## Хост — легкий, гість — важкий. Дамп — як у main.gd: rollback_failed на своєму ПК, ended(PARTNER_DESYNC) у напарника.
## Транспорт хоста загорнуто в LagTransport без затримки: тест може «вимкнути» його ненадійні пакети (loss = 1).
func _pair(seed_value: int, latency_ms: float, jitter_ms: float) -> Dictionary:
	var ends := LoopbackTransport.create_pair(seed_value, latency_ms, jitter_ms, 0.0)
	var link := ends[0].link()
	var host_transport := LagTransport.new(ends[0])
	host_transport.clock = func() -> int: return link.now_usec
	host_transport.rng.seed = seed_value
	var host := NetSession.new(host_transport, true, GODOT, DATA, F.room_index(ROOM), NetSession.AUTO_INPUT_DELAY)
	host.use_rollback = true
	var guest := NetSession.new(ends[1], false, GODOT, DATA, 0, NetSession.AUTO_INPUT_DELAY)
	var sessions: Array[NetSession] = [host, guest]
	var peers: Array[Peer] = []
	for i in 2:
		var p := Peer.new()
		p.name = "хост" if i == 0 else "гість"
		p.session = sessions[i]
		p.gen = ScriptedInput.new(seed_value * 31 + i)
		peers.append(p)
		p.session.started.connect(_on_started.bind(p))
		p.session.rollback_failed.connect(func(_k: int, _f: int) -> void: p.make_dump())
		p.session.ended.connect(func(reason: int) -> void:
			if reason == NetSession.End.PARTNER_DESYNC:
				p.make_dump())
	host.start(link.now_usec)
	guest.start(link.now_usec)
	return {"peers": peers, "link": link}


func _on_started(p: Peer) -> void:
	p.flow = _flow(p.session.room_index)
	p.session.rollback.begin(p.flow)
	p.source = RollbackFrameSource.new(p.session, p.local_input)


func _handshake(peers: Array[Peer], link: LoopbackTransport.Link) -> bool:
	var host := peers[0].session
	var guest := peers[1].session
	for t in HANDSHAKE_TICKS:
		link.advance_usec(TICK_USEC)
		host.update(link.now_usec)
		guest.update(link.now_usec)
		if guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
			guest.set_role_cursor(Sim.HEAVY)
			guest.confirm_role()
		if host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
			host.set_role_cursor(Sim.LIGHT)
			host.confirm_role()
		if host.is_playing() and guest.is_playing():
			return true
	return false


func _tick(p: Peer, t: int, now: int) -> void:
	p.session.update(now)
	if p.source == null or p.session.state == NetSession.State.ENDED:
		return
	if p.plan.has(t):
		p.source.queue_command(int(p.plan[t][0]), int(p.plan[t][1]))
	p.source.step(p.flow)


## Грає, доки action(victim) не поверне кадр дії (≥ 0), і далі до кінця сесії на обох ПК (не довше
## END_DEADLINE_TICKS). Повертає {peers, at}; at = −1 — дія не відбулась або рукостискання не вдалося.
func _run(seed_value: int, victim_index: int, action: Callable, what: String, latency_ms: float = 25.0,
		jitter_ms: float = 5.0) -> Dictionary:
	var r := _pair(seed_value, latency_ms, jitter_ms)
	var peers: Array[Peer] = r.peers
	var link: LoopbackTransport.Link = r.link
	if not _handshake(peers, link):
		_check(false, "%s: рукостискання" % what)
		return {"peers": peers, "at": -1}
	peers[0].plan = {PAUSE_TICK: [NetProtocol.Cmd.PAUSE, 0], RESUME_TICK: [NetProtocol.Cmd.RESUME, 0]}
	var at := -1
	var after := 0
	for t in PLAY_TICKS + END_DEADLINE_TICKS:
		link.advance_usec(TICK_USEC)
		if at < 0:
			at = action.call(peers[victim_index])
		else:
			after += 1
		for k in 2:
			_tick(peers[(t + k) % 2], t, link.now_usec)
		var ended := peers[0].session.state == NetSession.State.ENDED and peers[1].session.state == NetSession.State.ENDED
		if ended or after > END_DEADLINE_TICKS:
			break
	_check(at >= 0, "%s: не настав момент для дії" % what)
	for p in peers:
		_check(p.session.state == NetSession.State.ENDED, "%s: %s — сесія не закінчилась" % [what, p.name])
	return {"peers": peers, "at": at}


func _release(peers: Array[Peer]) -> void:
	for p in peers:
		for sig: Signal in [p.session.started, p.session.ended, p.session.rollback_failed]:
			for c: Dictionary in sig.get_connections():
				sig.disconnect(c.callable)
		p.source = null
		p.session = null


## Зсув героя 0 на кадрі, коли все підтверджено (відкат його не «полікує»). Повертає останній симульований кадр.
func _corrupt(p: Peer) -> int:
	var s := p.session.rollback.session
	if s.current_frame < CORRUPT_AFTER_FRAME or s.confirmed_frame() != s.current_frame - 1:
		return -1
	p.flow.sim.players[0].x += CORRUPT_DX
	return s.current_frame - 1


## Дамп так, як його побачить tools/desync_diff.gd: через текст файлу.
func _through_text(dump: Dictionary) -> Dictionary:
	return DesyncDump.parse(DesyncDump.to_text(dump))


# --- Сценарії ---

## Значення того самого типу, але інше (для перевірки, що назва поля стоїть на своєму місці у знімку).
func _other(v: Variant) -> Variant:
	match typeof(v):
		TYPE_BOOL:
			return not v
		TYPE_INT:
			return int(v) + 7
		TYPE_FLOAT:
			return float(v) + 1.5
		TYPE_VECTOR2:
			return (v as Vector2) + Vector2(1.0, 2.0)
	return null


## Індекси, де два знімки-масиви різні.
func _changed(a: Array, b: Array) -> Array[int]:
	var out: Array[int] = []
	for i in maxi(a.size(), b.size()):
		if i >= a.size() or i >= b.size() or typeof(a[i]) != typeof(b[i]) or a[i] != b[i]:
			out.append(i)
	return out


## Кожна назва з names — властивість obj, зміна якої змінює рівно елемент із тим самим номером у знімку
## (snapshot: Callable → Array). Ловить і пропуск, і перестановку сусідніх полів однакового типу й значення.
func _check_fields(obj: Object, names: Array[String], snapshot: Callable, what: String) -> void:
	var base: Array = snapshot.call()
	_check(names.size() == base.size(), "%s: %d назв на %d полів знімка" % [what, names.size(), base.size()])
	for i in mini(names.size(), base.size()):
		var old: Variant = obj.get(names[i])
		var changed: Variant = _other(old)
		if changed == null:
			_check(false, "%s[%d] = %s: немає такої властивості або тип %d не підтримано тестом" % [what, i, names[i],
					typeof(old)])
			continue
		obj.set(names[i], changed)
		var diff := _changed(base, snapshot.call())
		obj.set(names[i], old)
		_check(diff == [i], "%s[%d] = %s: зміна властивості змінила елементи знімка %s (має бути лише %d)" % [what, i,
				names[i], str(diff), i])


## Назви полів знімка відповідають to_array() / world_state(): зміна властивості з назвою FIELDS[i] змінює рівно
## i-й елемент знімка.
func _test_field_names() -> void:
	var sim := Sim.new(Rooms.load_room(F.room_index(ROOM)))
	var gen := ScriptedInput.new(77)
	for f in 240:
		sim.step([gen.input_for(f, sim, 0), gen.input_for(f + 1000, sim, 1)])
	for p in sim.players:
		_check_fields(p, Sim.Player.FIELDS, p.to_array, "Player.FIELDS")
	_check(not sim.crates.is_empty(), "назви полів: у кімнаті є ящик")
	for c in sim.crates:
		_check_fields(c, Sim.Crate.FIELDS, c.to_array, "Crate.FIELDS")
	# Світ: властивості Sim — масиви (у кімнаті можуть бути порожні) або прості значення. Масив змінюємо, дописавши
	# елемент його типу: world_state() має змінитись рівно в тому самому місці
	var base := sim.world_state()
	_check(Sim.WORLD_FIELDS.size() == base.size(), "WORLD_FIELDS: %d назв на %d полів world_state()" % [
			Sim.WORLD_FIELDS.size(), base.size()])
	for i in mini(Sim.WORLD_FIELDS.size(), base.size()):
		var name := Sim.WORLD_FIELDS[i]
		var old: Variant = sim.get(name)
		if old is Array:
			var arr: Array = old
			match arr.get_typed_builtin():
				TYPE_BOOL:
					arr.append(true)
				TYPE_INT:
					arr.append(7)
				TYPE_FLOAT:
					arr.append(1.5)
				_:
					_check(false, "WORLD_FIELDS[%d] = %s: тип елементів масиву не підтримано тестом" % [i, name])
					continue
			var diff := _changed(base, sim.world_state())
			arr.pop_back()
			_check(diff == [i], "WORLD_FIELDS[%d] = %s: зміна масиву змінила елементи %s" % [i, name, str(diff)])
		elif _other(old) != null:
			sim.set(name, _other(old))
			var diff := _changed(base, sim.world_state())
			sim.set(name, old)
			_check(diff == [i], "WORLD_FIELDS[%d] = %s: зміна властивості змінила елементи %s" % [i, name, str(diff)])
		else:
			_check(false, "WORLD_FIELDS[%d] = %s: немає такої властивості Sim" % [i, name])
	_check(_changed(base, sim.world_state()).is_empty(), "назви полів: стан світу після перевірки повернуто")
	# Стан із назвами: усі поля знімка на місці, тайли — рядками карти
	var flow := _flow(F.room_index(ROOM))
	var d := DesyncDump.state_dict(flow.save_state(), flow.sim.level.width)
	_check(d.players.size() == 2 and d.players[0].has("x") and d.players[0].has("whip_fire") and d.world.has("door_open")
			and d.tiles.size() == flow.sim.level.height and String(d.tiles[0]).length() == flow.sim.level.width,
			"state_dict: герої, світ і тайли рядками карти (%d рядків)" % d.tiles.size())
	_check(DesyncDump.hex(-1) == "ffffffffffffffff" and DesyncDump.hex(0x1f) == "000000000000001f",
			"hex: 16 цифр, від'ємне — як беззнакове")
	_check(DesyncDump.input_text({"move_x": -1.0, "jump": true, "dash": true}) == "x=-127 y=+0 jump+dash"
			and DesyncDump.input_text({}) == "x=+0 y=+0 -", "input_text: осі в кроках протоколу й кнопки")


## Зіпсований стан на хості: дампи на обох ПК, той самий кадр, порівняння показує кадр і поле.
## mute = false — розбіжність хешів бачать обидва ПК (кожен виявляє сам); mute = true — одразу після псування ненадійні
## пакети хоста губляться всі: гість не отримує жодного розбіжного хешу й дізнається кадр лише з BYE(DESYNC).
func _test_desync(mute: bool) -> void:
	var what := "розсинхрон (напарник дізнається з BYE)" if mute else "розсинхрон (виявляють обидва)"
	print("  (далі очікувані WARNING про розсинхрон)")
	var action := func(p: Peer) -> int:
		var f := _corrupt(p)
		if f >= 0 and mute:
			(p.session.transport as LagTransport).loss = 1.0
		return f
	var res := _run(9601, 0, action, what)
	var peers: Array[Peer] = res.peers
	var at: int = res.at
	if at < 0:
		_release(peers)
		return
	var ok := true
	for p in peers:
		if p.dumps != 1 or p.dump.is_empty():
			ok = false
		_check(p.dumps == 1 and not p.dump.is_empty(), "%s: %s — дамп зібрано %d разів (має бути рівно 1)" % [what,
				p.name, p.dumps])
		_check(p.hash_before == p.hash_after, "%s: %s — збирання дампу змінило стан" % [what, p.name])
	if not ok:
		_release(peers)
		return
	var a := _through_text(peers[0].dump)
	var b := _through_text(peers[1].dump)
	_check(not a.is_empty() and not b.is_empty(), "%s: дамп розбирається з тексту" % what)
	_check(a.role == "host" and b.role == "guest" and int(a.format) == DesyncDump.FORMAT
			and int(a.versions.protocol) == NetProtocol.PROTOCOL_VERSION and a.versions.godot == GODOT
			and a.versions.data_hash == DesyncDump.hex(DATA) and a.versions.commit == "abc123"
			and int(a.session.max_prediction) == RollbackSession.MAX_PREDICTION and int(a.session.local_slot) == Sim.LIGHT
			and int(b.session.local_slot) == Sim.HEAVY and int(a.session.input_delay) == int(b.session.input_delay)
			and int(a.session.room) == F.room_index(ROOM) and a.session.room_title == ROOM,
			"%s: роль, версії й параметри сесії в дампі" % what)
	# Кадр розбіжності: однаковий на обох ПК, хеші навхрест
	var local: Array = [a, b].filter(func(d: Dictionary) -> bool: return d.desync.detected_by == "local")
	var partner: Array = [a, b].filter(func(d: Dictionary) -> bool: return d.desync.detected_by == "partner")
	_check(local.size() >= 1 and local.size() + partner.size() == 2, "%s: виявив %d ПК, з BYE дізнався %d" % [what,
			local.size(), partner.size()])
	var frame_a := int(a.desync.frame)
	var frame_b := int(b.desync.frame)
	_check(frame_a > at and frame_a <= at + 30 and frame_b > at and frame_b <= at + 30,
			"%s: кадри розбіжності %d і %d (зіпсовано після %d)" % [what, frame_a, frame_b, at])
	_check(partner.size() == (1 if mute else 0), "%s: з BYE дізнався %d ПК" % [what, partner.size()])
	if partner.size() == 1:
		var d: Dictionary = local[0]
		var q: Dictionary = partner[0]
		_check(frame_a == frame_b, "%s: кадр розбіжності на двох ПК різний (%d і %d)" % [what, frame_a, frame_b])
		_check(d.desync.fault == "DESYNC" and q.desync.fault == "NONE" and d.desync.local_hash != d.desync.partner_hash
				and d.desync.local_hash == q.desync.partner_hash and d.desync.partner_hash == q.desync.local_hash
				and d.desync.local_hash != DesyncDump.hex(0) and q.desync.local_hash != DesyncDump.hex(0),
				"%s: хеші кадру розбіжності навхрест (виявив: %s / %s, напарник: %s / %s)" % [what, d.desync.local_hash,
				d.desync.partner_hash, q.desync.local_hash, q.desync.partner_hash])
	else:
		# Кожен виявив сам: кадри можуть відрізнятись (хеш іде лише для найновішого підтвердженого кадру), але свій
		# хеш кадру одного ПК — це хеш напарника в другого, якщо кадр той самий
		_check(a.desync.fault == "DESYNC" and b.desync.fault == "DESYNC" and (frame_a != frame_b
				or (a.desync.local_hash == b.desync.partner_hash and a.desync.partner_hash == b.desync.local_hash)),
				"%s: обидва DESYNC, хеші навхрест" % what)
	# Вміст: кадри, журнали, стани
	for d: Dictionary in [a, b]:
		var states: Dictionary = d.states
		_check(int(d.frames.current) > at and int(d.frames.last_checked) <= at + 30 and d.hashes.size() > 30
				and d.network.has("rtt_ms") and d.network.has("rollbacks") and d.network.has("window_stalls"),
				"%s: %s — кадри, хеші (%d) і статистика мережі" % [what, d.role, d.hashes.size()])
		_check(states.size() >= 1 and states.size() <= DesyncDump.STATE_FRAMES and states.has(str(int(d.desync.frame))),
				"%s: %s — у дампі %d станів, серед них стан кадру розбіжності %d" % [what, d.role, states.size(),
				int(d.desync.frame)])
		if states.has(str(int(d.desync.frame))):
			var st: Dictionary = states[str(int(d.desync.frame))]
			_check(st.hash == d.hashes.get(str(int(d.desync.frame)), "") and st.players.size() == 2
					and st.players[0].has("x") and st.world.has("star_taken") and st.tiles.size() > 3,
					"%s: %s — стан кадру розбіжності з хешем і полями по іменах" % [what, d.role])
		var own: Dictionary = d.inputs["slot%d" % int(d.session.local_slot)]
		var other: Dictionary = d.inputs["slot%d" % (1 - int(d.session.local_slot))]
		var predicted := other.values().filter(func(v: String) -> bool: return v.ends_with(DesyncDump.PREDICTED_MARK))
		_check(own.size() >= 20 and other.size() >= 20 and own.has(str(int(d.desync.frame)))
				and not own.values().any(func(v: String) -> bool: return v.ends_with(DesyncDump.PREDICTED_MARK)),
				"%s: %s — журнал вводу обох слотів (%d своїх, %d напарника, з них передбачених %d)" % [what, d.role,
				own.size(), other.size(), predicted.size()])
		_check(d.commands.size() == 2 and String(d.commands[0]).contains("slot=1 PAUSE(0)")
				and String(d.commands[1]).contains("slot=1 RESUME(0)"), "%s: %s — журнал команд сесії: %s" % [what,
				d.role, str(d.commands)])
	_check(DesyncDump.file_name(a) == "desync_2026-12-11T10-00-00_host_f%06d.json" % frame_a
			and DesyncDump.file_name(b) == "desync_2026-12-11T10-00-00_guest_f%06d.json" % frame_b,
			"%s: ім'я файлу з часом, роллю і кадром (%s)" % [what, DesyncDump.file_name(a)])
	# Порівняння: перший кадр із різними хешами — наступний після псування; стан — рівно зіпсоване поле
	var cmp := DesyncDump.compare(a, b)
	for line in cmp.lines:
		print("    | " + line)
	_check(cmp.meta.is_empty(), "%s: порівняння — версії й параметри сесії однакові (%s)" % [what, str(cmp.meta)])
	_check(cmp.hash_frame == at + 1 and cmp.last_equal_frame == at, "%s: порівняння — перший кадр із різними хешами %d, останній рівний %d (зіпсовано після %d)"
			% [what, cmp.hash_frame, cmp.last_equal_frame, at])
	_check(cmp.input_frame == -1 and cmp.commands_only_a.is_empty() and cmp.commands_only_b.is_empty(),
			"%s: порівняння — ввід і команди однакові (кадр вводу %d)" % [what, cmp.input_frame])
	# Стан «після кадру at» на зіпсованому ПК — це знімок початку кадру at + 1, уже зі зсувом: рівно одне поле
	var paths: Array = cmp.fields.map(func(d: Dictionary) -> String: return d.path)
	_check(cmp.state_frames_common >= 2 and cmp.state_frame >= at and cmp.state_frame <= at + 1,
			"%s: порівняння — перший кадр із різним станом %d (спільних станів %d, зіпсовано після %d)" % [what,
			cmp.state_frame, cmp.state_frames_common, at])
	if cmp.state_frame == at:
		_check(paths == ["players[0].x"] and is_equal_approx(float(cmp.fields[0].a) - float(cmp.fields[0].b), CORRUPT_DX),
				"%s: порівняння — на кадрі %d відрізняється рівно зіпсоване поле (%s)" % [what, at, str(paths)])
	else:
		_check(paths.has("players[0].x") and paths.has("hash") and not paths.has("room_index")
				and not paths.any(func(p: String) -> bool: return p.begins_with("tiles")),
				"%s: порівняння — серед полів, що відрізняються, є зіпсоване (%s)" % [what, str(paths)])
	# Порівняння помічає підроблений ввід (лише справжній з обох боків) і різні параметри сесії
	var forged := b.duplicate(true)
	var slot_key := "slot%d" % int(b.session.local_slot)
	var key := str(at - 5)
	forged.inputs[slot_key][key] = "x=+99 y=+0 jump"
	forged.session.input_delay = int(b.session.input_delay) + 1
	forged.commands.append("f=1 slot=0 RESTART(0) apply=14")
	var cmp2 := DesyncDump.compare(a, forged)
	_check(cmp2.input_frame == at - 5 and cmp2.input_slot == int(b.session.local_slot),
			"%s: підроблений ввід — кадр %d, слот %d" % [what, cmp2.input_frame, cmp2.input_slot])
	_check(cmp2.meta.size() == 1 and cmp2.meta[0].path == "session.input_delay" and cmp2.commands_only_b.size() == 1
			and cmp2.commands_only_a.is_empty(), "%s: різні параметри сесії й зайва команда помічені (%s)" % [what,
			str(cmp2.meta)])
	forged.inputs[slot_key][key] = "x=+99 y=+0 jump" + DesyncDump.PREDICTED_MARK
	_check(DesyncDump.compare(a, forged).input_frame == -1, "%s: передбачений ввід не порівнюється" % what)
	_release(peers)


## Помилка сесії без розбіжності хешів (зламаний command_lead у гостя): дампи на обох ПК, кадр той самий.
func _test_session_fault() -> void:
	var what := "помилка сесії"
	print("  (далі очікувані ERROR і WARNING про помилку сесії)")
	var broken_lead := func(p: Peer) -> int:
		var s := p.session.rollback.session
		if s.current_frame < 200:
			return -1
		s.command_lead = 0
		return s.current_frame
	var res := _run(9602, 1, broken_lead, what, 60.0, 20.0)
	var peers: Array[Peer] = res.peers
	if int(res.at) >= 0:
		var h := peers[0].dump
		var g := peers[1].dump
		_check(peers[0].dumps == 1 and peers[1].dumps == 1 and not h.is_empty() and not g.is_empty(),
				"%s: дамп на обох ПК (хост %d, гість %d)" % [what, peers[0].dumps, peers[1].dumps])
		if not h.is_empty() and not g.is_empty():
			_check(g.desync.detected_by == "local" and g.desync.fault == "SESSION"
					and g.desync.session_fault == "UNCONFIRMED_COMMANDS" and h.desync.detected_by == "partner"
					and h.desync.frame == g.desync.frame and int(g.desync.frame) >= 0,
					"%s: гість SESSION на кадрі %d, хост дізнався з BYE кадр %d" % [what, g.desync.frame, h.desync.frame])
			_check(not h.states.is_empty() and not g.states.is_empty() and not DesyncDump.to_text(g).is_empty(),
					"%s: стани найближчих підтверджених кадрів у дампах (хост %d, гість %d)" % [what, h.states.size(),
					g.states.size()])
			var cmp := DesyncDump.compare(_through_text(h), _through_text(g))
			_check(cmp.hash_frame == -1 and cmp.state_frame == -1, "%s: хеші й стани спільних кадрів однакові (%d, %d)" % [
					what, cmp.hash_frame, cmp.state_frame])
	_release(peers)


## BYE(DESYNC) із кадром, якого цей ПК ще не підтвердив (ввід напарника для нього не дійшов) і навіть не симулював:
## дамп однаково пишеться — з найближчими підтвердженими станами, — і порівняння працює по спільних кадрах.
func _test_early_bye() -> void:
	var what := "BYE раніше за підтвердження кадру"
	var r := _pair(9603, 60.0, 20.0)
	var peers: Array[Peer] = r.peers
	var link: LoopbackTransport.Link = r.link
	if not _handshake(peers, link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	for t in 240:
		link.advance_usec(TICK_USEC)
		for k in 2:
			_tick(peers[(t + k) % 2], t, link.now_usec)
	var host := peers[0]
	var guest := peers[1]
	# Гість «виявив» помилку на кадрі далеко попереду й замовк: далі тікає лише хост, його підтверджений кадр стоїть
	var future := host.session.rollback.session.current_frame + 40
	guest.make_dump()
	guest.session.transport.send(NetProtocol.encode_bye(NetProtocol.Bye.DESYNC, future, 0x55aa), true)
	for t in END_DEADLINE_TICKS:
		link.advance_usec(TICK_USEC)
		_tick(host, 1000 + t, link.now_usec)
		if host.session.state == NetSession.State.ENDED:
			break
	_check(host.session.end_reason == NetSession.End.PARTNER_DESYNC and host.dumps == 1 and not host.dump.is_empty(),
			"%s: хост вийшов (%s) і зібрав дамп (%d)" % [what, NetSession.End.keys()[host.session.end_reason], host.dumps])
	if not host.dump.is_empty():
		var h := _through_text(host.dump)
		var g := _through_text(guest.dump)
		var newest := 0
		for k: String in h.states:
			newest = maxi(newest, int(k))
		_check(int(h.desync.frame) == future and int(h.frames.confirmed) < future and int(h.frames.current) <= future
				and h.desync.partner_hash == DesyncDump.hex(0x55aa) and h.desync.local_hash == DesyncDump.hex(0),
				"%s: кадр із BYE %d ще не підтверджено (підтверджений %d), свого хешу немає" % [what,
				int(h.desync.frame), int(h.frames.confirmed)])
		_check(h.states.size() == DesyncDump.STATE_FRAMES and newest <= int(h.frames.confirmed),
				"%s: у дампі %d найближчих підтверджених станів (найновіший %d)" % [what, h.states.size(), newest])
		var cmp := DesyncDump.compare(h, g)
		_check(cmp.error == "" and cmp.hash_frame == -1 and cmp.last_equal_frame > 100 and cmp.state_frame == -1
				and cmp.input_frame == -1, "%s: порівняння по спільних кадрах — розбіжностей немає (рівні до %d, спільних станів %d)"
				% [what, cmp.last_equal_frame, cmp.state_frames_common])
	_release(peers)


## Чужий чи зіпсований JSON: порівняння не падає, а пояснює, що не так; ім'я файлу не бере довільну роль.
func _test_bad_dumps() -> void:
	var good := {"format": DesyncDump.FORMAT, "role": "host", "versions": {}, "session": {}, "desync": {"frame": 5},
			"inputs": {"slot0": {}, "slot1": {}}, "hashes": {"5": "aa"}, "states": {}, "commands": []}
	_check(DesyncDump.validate(good) == "" and DesyncDump.compare(good, good).error == "", "зіпсовані дампи: мінімальний справний дамп приймається")
	var bad: Array[Dictionary] = [{}, {"format": 99}, {"format": "x"}, {"hello": "world"}]
	for key: String in ["versions", "session", "desync", "inputs", "hashes", "states", "commands"]:
		for wrong: Variant in [null, 5.0, "text", [1.0, 2.0]]:
			if key == "commands" and wrong is Array:
				continue
			var d := good.duplicate(true)
			d[key] = wrong
			bad.append(d)
		var missing := good.duplicate(true)
		missing.erase(key)
		bad.append(missing)
	var no_slot := good.duplicate(true)
	no_slot.inputs = {"slot0": {}, "slot1": "x"}
	bad.append(no_slot)
	var bad_state := good.duplicate(true)
	bad_state.states = {"5": [1.0]}
	bad.append(bad_state)
	var all_reported := true
	for d in bad:
		var one := DesyncDump.compare(good, d)
		var both := DesyncDump.compare(d, d)
		if (DesyncDump.validate(d) == "" or one.error == "" or one.lines.size() != 1
				or not String(one.lines[0]).begins_with("B is not") or both.lines.size() != 2 or one.hash_frame != -1):
			all_reported = false
			_check(false, "зіпсовані дампи: не відхилено %s" % str(d).left(120))
	_check(all_reported, "зіпсовані дампи: %d варіантів відхилено з поясненням" % bad.size())
	# Значення дивних типів усередині справної структури теж не валять порівняння
	var with_state := good.duplicate(true)
	var with_state_hashes: Dictionary = with_state.hashes
	var odd := good.duplicate(true)
	odd.hashes = {"5": 12.0, "x": []}
	with_state_hashes["x"] = "aa"
	odd.inputs.slot0 = {"5": 3.0}
	odd.desync = {"frame": "soon"}
	odd.commands = [1.0, {"a": 1.0}]
	odd.states = {"5": {"players": "none"}}
	with_state.states = {"5": {"players": [{"x": 1.0}]}}
	with_state.inputs.slot0 = {"5": "x=+0 y=+0 -"}
	var cmp := DesyncDump.compare(with_state, odd)
	_check(cmp.error == "" and cmp.hash_frame == 5 and cmp.state_frame == 5 and cmp.input_frame == 5 and cmp.lines.size() > 3,
			"зіпсовані дампи: дивні значення всередині порівнюються без падіння")
	# Ім'я файлу: роль — лише host / guest, кадр — лише число
	_check(DesyncDump.file_name({"time": "t", "role": "../../evil", "desync": {"frame": 7}}) == "desync_t_unknown_f000007.json"
			and DesyncDump.file_name({"time": "t", "role": 5, "desync": "x"}) == "desync_t_unknown_f000000.json"
			and DesyncDump.file_name({"time": "t", "role": "guest", "desync": {"frame": "x"}}) == "desync_t_guest_f000000.json"
			and DesyncDump.file_name({"time": "a/b:c", "role": "host"}).get_file() == DesyncDump.file_name({"time": "a/b:c", "role": "host"}),
			"ім'я файлу: чужа роль — unknown, шлях у часі не виходить із папки (%s)" % DesyncDump.file_name(
			{"time": "a/b:c", "role": "host"}))


## Запис файлів: ім'я, читання назад, ліміт кількості (найстаріші видаляються), чужі файли не чіпаються.
func _test_files() -> void:
	var dir := TEST_DIR
	DirAccess.make_dir_recursive_absolute(dir)
	for name in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(name))
	var other := FileAccess.open(dir.path_join("notes.txt"), FileAccess.WRITE)
	other.store_string("keep")
	other.close()
	var keep := 3
	var last := ""
	for i in 5:
		var dump := {"format": DesyncDump.FORMAT, "time": "2026-12-11T10:00:0%d" % i, "role": "host" if i % 2 == 0 else "guest",
				"desync": {"frame": 100 + i}, "hashes": {"100": DesyncDump.hex(i)}}
		last = DesyncDumpFile.write(dump, dir, keep)
		_check(last == dir.path_join(DesyncDump.file_name(dump)) and FileAccess.file_exists(last),
				"файли: дамп %d записано (%s)" % [i, last])
	var names := DesyncDumpFile.list(dir)
	_check(names.size() == keep and names[0].contains("10-00-02") and names[2].contains("10-00-04_host_f000104"),
			"файли: лишились %d найновіших із 5 (%s)" % [keep, str(names)])
	_check(FileAccess.file_exists(dir.path_join("notes.txt")), "файли: чужий файл у папці не видалено")
	var back := DesyncDumpFile.read(last)
	_check(int(back.get("format", 0)) == DesyncDump.FORMAT and back.get("role", "") == "host"
			and back.hashes["100"] == DesyncDump.hex(4), "файли: дамп читається назад")
	_check(DesyncDumpFile.read(dir.path_join("missing.json")).is_empty() and DesyncDumpFile.write({}, dir, keep) == "",
			"файли: немає файлу — порожньо; порожній дамп не пишеться")
	_check(DesyncDumpFile.MAX_DUMPS >= 2, "файли: ліміт дампів уміщує пару файлів двох ПК")
	# Годинник перевели назад: новий дамп за іменем «найстаріший», але обрізання його не чіпає — іде наступний
	var early := {"format": DesyncDump.FORMAT, "time": "2020-01-01T00:00:00", "role": "guest", "desync": {"frame": 9}}
	var early_path := DesyncDumpFile.write(early, dir, keep)
	names = DesyncDumpFile.list(dir)
	_check(early_path != "" and FileAccess.file_exists(early_path) and names.size() == keep
			and names[0] == early_path.get_file() and names[1].contains("10-00-03") and names[2].contains("10-00-04"),
			"файли: щойно записаний дамп зі «старим» часом уцілів, видалено найстаріший з інших (%s)" % str(names))
	_check(DesyncDumpFile.write(early, dir, 0) == early_path and DesyncDumpFile.list(dir) == PackedStringArray([early_path.get_file()]),
			"файли: навіть із лімітом 0 щойно записаний дамп лишається")
	# Коміт: звичайний .git, worktree (.git — файл, гілка в спільній теці), packed-refs, відокремлений HEAD, сміття
	var sha := "0123456789abcdef0123456789abcdef01234567"
	var repo := dir.path_join("repo")
	_put(repo.path_join(".git/HEAD"), "ref: refs/heads/main\n")
	_put(repo.path_join(".git/refs/heads/main"), sha + "\n")
	_check(DesyncDumpFile.git_commit(repo) == sha, "коміт: звичайний репозиторій")
	DirAccess.remove_absolute(repo.path_join(".git/refs/heads/main"))
	_check(DesyncDumpFile.git_commit(repo) == "", "коміт: гілки немає — порожньо")
	_put(repo.path_join(".git/packed-refs"), "# pack-refs with: peeled\nffff000000000000000000000000000000000000 refs/heads/other\n%s refs/heads/main\n" % sha)
	_check(DesyncDumpFile.git_commit(repo) == sha, "коміт: packed-refs")
	_put(repo.path_join(".git/HEAD"), sha.left(12) + "\n")
	_check(DesyncDumpFile.git_commit(repo) == sha.left(12), "коміт: відокремлений HEAD")
	var tree := dir.path_join("tree")
	_put(tree.path_join(".git"), "gitdir: ../repo/.git/worktrees/tree\n")
	_put(repo.path_join(".git/worktrees/tree/HEAD"), "ref: refs/heads/main\n")
	_put(repo.path_join(".git/worktrees/tree/commondir"), "../..\n")
	_check(DesyncDumpFile.git_commit(tree) == sha, "коміт: worktree (gitdir + commondir + packed-refs): %s" % DesyncDumpFile.git_commit(tree))
	_put(tree.path_join(".git"), "garbage")
	_check(DesyncDumpFile.git_commit(tree) == "" and DesyncDumpFile.git_commit(dir.path_join("nothing")) == "",
			"коміт: сміття чи немає .git — порожньо")
	_remove_tree(repo)
	_remove_tree(tree)
	for name in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(name))
	DirAccess.remove_absolute(dir)


func _put(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for d in dir.get_directories():
		_remove_tree(path.path_join(d))
	for name in dir.get_files():
		DirAccess.remove_absolute(path.path_join(name))
	DirAccess.remove_absolute(path)
