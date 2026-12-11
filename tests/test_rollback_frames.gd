extends SceneTree
## Джерело кадрів rollback (P7 крок 5): два повні стеки NetSession + RollbackNet + RollbackFrameSource + GameFlow через
## LoopbackTransport, без вузлів сцени. Записи тіку обробляє той самий FramePresenter, що й main.gd _physics_process
## (спершу синхронізація показаної sim, потім показані кадри без повторів); команди сесії — через CommandTracker.
##
## Перевіряє: обидва ПК грають з відкатами, хеші підтверджених кадрів збігаються (звірка RollbackNet без помилок);
## нові кадри плану — кожен рівно раз і по порядку (повтори й досилання подій — окремо, без команд); важливі події
## (room_complete, exit_open) під 60±25 і 230±150 мс — рівно ті, що в еталонному прогоні, рівно раз; команди сесії з черги обох ПК
## застосовуються на обох однаково, тости про дії напарника — рівно раз; після відкату через перезапуск flow.sim —
## новий об'єкт тієї самої кімнати (REBIND), показана sim завжди наздоганяє flow.sim; розсинхрон — сигнал
## NetSession.rollback_failed (точка дампу) приходить до ended, а розсинхрон, виявлений усередині step() (звірка своїх
## нових хешів у RollbackNet.advance), не дає показати жодного запису цього тіку й не рахується кроком; FramePresenter
## синхронізує sim раніше за події, коли повтор змінив кімнату, і не дублює нову кімнату в локальній грі; lockstep (--lockstep) і локальна гра працюють через
## типовий FrameSource.step(); вирівнювання годинників FrameSync присипляє ПК із швидшим годинником.
##
## Запуск: tools/test.sh

const ScriptedInput := preload("res://tests/scripted_input.gd")
const F := preload("res://tests/solver_fixtures.gd")

const GODOT := "4.7.2.stable.official.test"
const DATA := 0x7070_1515
## Тік 60 Гц, мкс.
const TICK_USEC := 16667
const ROOM_A := "room.big_top.title"
const ROOM_B := "room.chasm.title"
const ROOM_C := "room.lift_strongman.title"
## Скільки тіків даємо на рукостискання до PLAYING.
const HANDSHAKE_TICKS := 600
## Скільки тіків грають сценарії.
const PLAY_TICKS := 900
## Скільки тіків після псування стану даємо на кінець сесії.
const END_DEADLINE_TICKS := 300

## Кімната для важливих подій: зірка посередині (exit_open), вихід праворуч (room_complete); номер виконано —
## перехід через GameFlow.NEXT_ROOM_FRAMES знову в неї ж (одна кімната).
const EXIT_ROOM: Array[String] = [
	"##########################",
	"#........................#",
	"#........................#",
	"#........................#",
	"#.1.2.......*.......EE...#",
	"##########################",
]
## Скільки тіків грають сценарії важливих подій (за висока затримка гра часто стоїть на ліміті передбачення).
const IMPORTANT_TICKS := 2400

var failures := 0


## Ввід героя для кімнати EXIT_ROOM: здалеку йде до виходу, поблизу — блукає туди-сюди й підстрибує, тож номер
## виконується в непередбачуваний кадр (передбачення вводу напарника часто помиляється саме тут).
class ExitWalker:
	extends RefCounted
	## Кадрів між змінами наміру.
	const BLOCK := 3
	## Ближче за стільки тайлів до виходу — блукання.
	const NEAR_TILES := 2.5
	var seed_value := 0

	func _init(s: int) -> void:
		seed_value = s

	func input_for(f: int, w: Sim, slot: int) -> Dictionary:
		var h := (((seed_value * 7919 + (f / BLOCK) * 104729) * 1103515245 + 12345) & 0x7fffffff) >> 8
		var p := w.players[slot]
		var ex := 0.0
		for c: Vector2i in w.level.exit_cells:
			ex += (c.x + 0.5) * Sim.TILE
		ex /= maxf(1.0, w.level.exit_cells.size())
		var dx := ex - (p.x + p.w * 0.5)
		var move := signf(dx) if absf(dx) > NEAR_TILES * Sim.TILE else float(h % 3 - 1)
		return {"move_x": move, "jump": f % BLOCK == 0 and (h / 3) % 3 == 0}


## Один ПК: сесія, гра, джерело кадрів і все, що «показано» (як у main.gd).
class Peer:
	extends RefCounted
	var name := ""
	var session: NetSession
	var flow: GameFlow
	var source: FrameSource
	var gen: RefCounted
	var tracker := CommandTracker.new()
	var presenter := FramePresenter.new()
	## Команди за тіком гри: тік → [cmd, arg].
	var plan := {}
	## Наступний очікуваний показаний кадр і скільки разів порядок порушено.
	var shown_next := 0
	var shown_bad := 0
	var shown_count := 0
	var replay_count := 0
	## Події Sim, що лежали в повторах (вони не показуються).
	var replay_events := 0
	var rebinds := 0
	var room_changes := 0
	## Тіки, коли на момент показу подій показана sim не збіглася з flow.sim.
	var stale_sim := 0
	## Застосовані команди з показаних записів: [{frame, slot, cmd, arg}].
	var applied: Array[Dictionary] = []
	## Повідомлення CommandTracker (Notice) з показаних записів.
	var notices: Array[int] = []
	## Порядок сигналів кінця сесії ("failed", "ended").
	var signals: Array[String] = []
	## Кімната гри (Callable(index) → LevelData); невалідний — кімнати Rooms.
	var loader: Callable
	## Показані важливі події FramePresenter у порядку показу: "кадр:тип".
	var important: Array[String] = []
	## Важливі події з непідтверджених записів ("кадр:тип" → true) і з першого прогону кадрів — для статистики.
	var predicted_important := {}
	var first_important := {}
	## Свій квантований ввід за кадрами сесії (для еталонного прогону).
	var inputs: Array[Dictionary] = []

	func net() -> RollbackNet:
		return session.rollback

	## Ввід свого героя (InputLatch і квантування — у джерелі кадрів).
	func local_input() -> Dictionary:
		var f := net().session.local_next() if net() != null and net().session != null else 0
		return gen.input_for(f, flow.sim, session.local_role)


func _init() -> void:
	_test_play()
	_test_commands()
	_test_important_events()
	_test_desync_signal()
	_test_desync_in_step()
	_test_presenter()
	_test_frame_sync()
	_test_lockstep_mode()
	_test_local_source()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


func _flow(start_room: int) -> GameFlow:
	var loader := func(index: int) -> LevelData:
		return Rooms.load_room(index) if index < Rooms.count() else LevelData.test_level()
	return GameFlow.new(loader, Rooms.count(), start_room)


# --- Пара ПК ---

## cfg: room, seed, latency_ms, jitter_ms, loss, host_rollback (за замовчуванням true). Хост — легкий, гість — важкий.
func _pair(cfg: Dictionary) -> Dictionary:
	var seed_value: int = cfg.get("seed", 9500)
	var ends := LoopbackTransport.create_pair(seed_value, cfg.get("latency_ms", 20.0), cfg.get("jitter_ms", 0.0),
			cfg.get("loss", 0.0))
	var link := ends[0].link()
	var host := NetSession.new(ends[0], true, GODOT, DATA, F.room_index(cfg.get("room", ROOM_A)),
			NetSession.AUTO_INPUT_DELAY)
	host.use_rollback = cfg.get("host_rollback", true)
	var guest := NetSession.new(ends[1], false, GODOT, DATA, 0, NetSession.AUTO_INPUT_DELAY)
	var peers: Array[Peer] = []
	var sessions: Array[NetSession] = [host, guest]
	for i in 2:
		var p := Peer.new()
		p.name = "хост" if i == 0 else "гість"
		p.session = sessions[i]
		p.gen = ScriptedInput.new(seed_value * 31 + i)
		peers.append(p)
		p.session.started.connect(_on_started.bind(p))
		p.session.rollback_failed.connect(func(_k: int, _f: int) -> void: p.signals.append("failed"))
		p.session.ended.connect(func(_r: int) -> void: p.signals.append("ended"))
	host.start(link.now_usec)
	guest.start(link.now_usec)
	return {"peers": peers, "link": link}


## Сигнал started — як main.gd _on_net_started: кімната з нуля, RollbackNet.begin(flow) до READY, джерело кадрів.
func _on_started(p: Peer) -> void:
	p.flow = _flow(p.session.room_index) if not p.loader.is_valid() else GameFlow.new(p.loader, 1, 0)
	p.tracker.reset(p.session.local_role)
	if p.session.rollback != null:
		p.session.rollback.begin(p.flow)
		p.source = RollbackFrameSource.new(p.session, p.local_input)
	else:
		p.source = LockstepFrameSource.new(p.session, p.local_input)
	p.presenter.show_room(p.flow)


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


## Тік ПК t — як main.gd _physics_process: сесія, команди з плану в чергу (CommandTracker.on_queued), тік джерела кадрів,
## план FramePresenter: спершу кімната / перечитання sim, потім показані кадри (команди — з нових, важливі події — у
## Peer.important). Повертає записи тіку.
func _tick(p: Peer, t: int, now: int) -> Array[Dictionary]:
	var none: Array[Dictionary] = []
	p.session.update(now)
	if p.source == null or p.session.state == NetSession.State.ENDED:
		return none
	if p.plan.has(t):
		var c: Array = p.plan[t]
		p.tracker.on_queued(int(c[0]))
		p.source.queue_command(int(c[0]), int(c[1]))
	var records := p.source.step(p.flow)
	for rec in records:
		if rec.replay:
			p.replay_count += 1
			p.replay_events += (rec.events as Array).size()
		for e: Dictionary in rec.events:
			if FramePresenter.IMPORTANT_EVENTS.has(String(e.type)):
				var k := "%d:%s" % [int(rec.frame), String(e.type)]
				if not rec.confirmed:
					p.predicted_important[k] = true
				if not rec.replay:
					p.first_important[k] = true
	var rs := p.net().session if p.net() != null else null
	if rs != null:
		while p.inputs.size() < rs.local_next():
			p.inputs.append(rs.local_frame(p.inputs.size()).input)
	var plan := p.presenter.present(p.flow, records, p.source.confirmed_frame())
	match plan.room:
		FramePresenter.Room.REBIND:
			p.rebinds += 1
		FramePresenter.Room.ROOM:
			# Нова кімната не з нового кадру, а лише з повтору
			if not records.any(func(r: Dictionary) -> bool: return not r.replay and r.result.room_started):
				p.room_changes += 1
	# Події показуються вже після синхронізації: показана sim — та, на яку вони посилаються
	if p.presenter.shown_sim != p.flow.sim or p.presenter.shown_room != p.flow.room_index:
		p.stale_sim += 1
	for fr: Dictionary in plan.frames:
		var f: int = fr.frame
		for e: Dictionary in fr.events:
			if FramePresenter.IMPORTANT_EVENTS.has(String(e.type)):
				p.important.append("%d:%s" % [f, String(e.type)])
		if not fr.new:
			_check(fr.applied.is_empty() and not fr.stepped, "%s: досилання подій із командами чи кроком" % p.name)
			continue
		if f >= 0:
			if f != p.shown_next:
				p.shown_bad += 1
			p.shown_next = f + 1
		p.shown_count += 1
		for a: Dictionary in fr.applied:
			p.applied.append({"frame": f, "slot": int(a.slot), "cmd": int(a.cmd), "arg": int(a.arg)})
		for n: Dictionary in p.tracker.on_applied(fr.applied, false):
			p.notices.append(int(n.notice))
	return records


## Грає ticks тіків (hook(t) — щотіку до кроків ПК; false — зупинити). Повертає false, якщо сесія обірвалась (крім
## очікуваного кінця allow_end).
func _play(peers: Array[Peer], link: LoopbackTransport.Link, ticks: int, what: String,
		hook: Callable = Callable(), allow_end: bool = false) -> bool:
	for t in ticks:
		link.advance_usec(TICK_USEC)
		if hook.is_valid() and not hook.call(t):
			return true
		for k in 2:
			_tick(peers[(t + k) % 2], t, link.now_usec)
		for p in peers:
			if p.session.state == NetSession.State.ENDED and not allow_end:
				_check(false, "%s: %s — сесія завершилась (%s)" % [what, p.name, NetSession.End.keys()[p.session.end_reason]])
				return false
	return true


## Розриває цикли peer → session/source → Callable(peer).
func _release(peers: Array[Peer]) -> void:
	for p in peers:
		for sig: Signal in [p.session.started, p.session.ended, p.session.rollback_failed]:
			for c: Dictionary in sig.get_connections():
				sig.disconnect(c.callable)
		p.source = null
		p.session = null


## Чесний прогін: помилок немає, звірка хешів іде, показане — кожен кадр рівно раз, показана sim не відстає.
func _check_clean(peers: Array[Peer], what: String) -> void:
	for p in peers:
		var net := p.net()
		var rs := net.session.stats()
		_check(net.fault == RollbackNet.Fault.NONE, "%s: %s — помилка %s на кадрі %d" % [what, p.name,
				RollbackNet.Fault.keys()[net.fault], net.fault_frame])
		_check(net.last_checked_frame > 300, "%s: %s — звірка хешів не йде (звірено до %d)" % [what, p.name,
				net.last_checked_frame])
		_check(p.shown_bad == 0 and p.shown_next == net.session.current_frame and p.shown_count == p.shown_next,
				"%s: %s — показані кадри не рівно по разу (порушень %d, показано %d, симульовано %d)" % [what, p.name,
				p.shown_bad, p.shown_count, net.session.current_frame])
		_check(p.replay_count == int(rs.replayed), "%s: %s — записів повтору %d, а повторено кадрів %d" % [what, p.name,
				p.replay_count, rs.replayed])
		_check(p.stale_sim == 0, "%s: %s — показана sim відстала від flow.sim (%d тіків)" % [what, p.name, p.stale_sim])


func _stats_line(what: String, peers: Array[Peer]) -> void:
	var parts: Array[String] = []
	for p in peers:
		var rs := p.net().session.stats()
		var src := p.source as RollbackFrameSource
		parts.append("%s: кадр %d, відкатів %d, повторено %d (подій у повторах %d), глибина ≤ %d, зупинок %d, снів %d, перечитань sim %d, змін кімнати %d"
				% [p.name, rs.frame, rs.rollbacks, rs.replayed, p.replay_events, rs.max_depth, src.total_stalls,
				src.total_sleep_ticks, p.rebinds, p.room_changes])
	print("  %s — %s" % [what, "; ".join(parts)])


# --- Сценарії ---

## Мережа 60±25 мс із втратами: обидва грають з відкатами, повтори не показуються, хеші збігаються.
func _test_play() -> void:
	var what := "гра з відкатами"
	var r := _pair({"room": ROOM_A, "seed": 9501, "latency_ms": 60.0, "jitter_ms": 25.0, "loss": 0.05})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	_check(peers[0].source is RollbackFrameSource and peers[1].source is RollbackFrameSource,
			"%s: обидва ПК — RollbackFrameSource" % what)
	if _play(peers, r.link, PLAY_TICKS, what):
		_check_clean(peers, what)
		for p in peers:
			_check(p.net().session.current_frame > PLAY_TICKS * 3 / 4, "%s: %s — гра не йде (кадр %d за %d тіків)" %
					[what, p.name, p.net().session.current_frame, PLAY_TICKS])
			_check(p.replay_count > 0 and p.replay_events > 0, "%s: %s — відкатів із подіями не було, тест нічого не перевіряє" %
					[what, p.name])
		_stats_line(what, peers)
	_release(peers)


## Команди з черги обох ПК (пауза, продовження, перезапуски, вибір кімнати): на обох застосовано однаково, тости про
## дії напарника — рівно раз; відкат через перезапуск дає новий об'єкт sim тієї самої кімнати (REBIND).
func _test_commands() -> void:
	var what := "команди сесії"
	var c := NetProtocol.Cmd
	var room := F.room_index(ROOM_C)
	var other := F.room_index(ROOM_B)
	var r := _pair({"room": ROOM_C, "seed": 9502, "latency_ms": 70.0, "jitter_ms": 30.0, "loss": 0.03})
	var peers: Array[Peer] = r.peers
	peers[0].plan = {100: [c.PAUSE, 0], 160: [c.RESUME, 0], 300: [c.RESTART, 0], 420: [c.RESTART, 0],
			540: [c.RESTART, 0], 660: [c.RESTART, 0]}
	peers[1].plan = {200: [c.SELECT_ROOM, other], 360: [c.RESTART, 0], 480: [c.RESTART, 0], 600: [c.SELECT_ROOM, room],
			720: [c.RESTART, 0]}
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	if _play(peers, r.link, PLAY_TICKS, what):
		_check_clean(peers, what)
		_check(peers[0].applied == peers[1].applied and peers[0].applied.size() == 11,
				"%s: ПК застосували різні команди (%d / %d, очікується 11)" % [what, peers[0].applied.size(),
				peers[1].applied.size()])
		var n := CommandTracker.Notice
		var host_expected: Array[int] = [n.OWN_RESUMED, n.PARTNER_SELECTED_ROOM, n.PARTNER_RESTARTED,
				n.PARTNER_RESTARTED, n.PARTNER_SELECTED_ROOM, n.PARTNER_RESTARTED]
		var guest_expected: Array[int] = [n.PARTNER_PAUSED, n.PARTNER_RESUMED, n.PARTNER_RESTARTED,
				n.PARTNER_RESTARTED, n.PARTNER_RESTARTED, n.PARTNER_RESTARTED]
		_check(peers[0].notices == host_expected, "%s: хост — повідомлення %s" % [what, str(peers[0].notices)])
		_check(peers[1].notices == guest_expected, "%s: гість — повідомлення %s" % [what, str(peers[1].notices)])
		_check(peers[0].tracker.own_pause_in_flight == 0, "%s: своя PAUSE хоста так і не застосувалась" % what)
		_check(peers[0].rebinds + peers[1].rebinds > 0,
				"%s: жодного відкату через перезапуск (REBIND) — тест sim_replaced нічого не перевіряє" % what)
		for p in peers:
			_check(p.room_changes == 0, "%s: %s — зміна кімнати лише через повтор (команди мають бути однакові)" %
					[what, p.name])
			_check(p.flow.room_index == room, "%s: %s — кінцева кімната %d замість %d" % [what, p.name,
					p.flow.room_index, room])
		_stats_line(what, peers)
	_release(peers)


## Важливі події (room_complete, exit_open) під 60±25 і 230±150 мс: на кожному ПК кожна показана рівно раз, у
## порядку кадрів і точно ті, що в еталонному прогоні (той самий ввід обох, підтверджений, без мережі), до
## підтвердженого кадру ПК; жодної хибної з передбачення (а хибні в передбаченні мають траплятися — ExitWalker
## блукає біля виходу). Подія лише в повторі тут рідкісна (передбачення частіше дає зайве, ніж пропускає) — її
## точно перевіряє tests/test_frame_presenter.gd.
func _test_important_events() -> void:
	var loader := func(_index: int) -> LevelData:
		return LevelData.parse(EXIT_ROOM)
	var cases: Array[Dictionary] = [{"seed": 9507, "latency_ms": 60.0, "jitter_ms": 25.0, "loss": 0.02},
			{"seed": 9508, "latency_ms": 230.0, "jitter_ms": 150.0, "loss": 0.02}]
	# Скільки важливих подій з'являлось у передбаченні, але не в еталоні (хибні, мали не показатись), — за всі випадки
	var false_total := 0
	for cfg in cases:
		var what := "важливі події %d±%d мс" % [int(cfg.latency_ms), int(cfg.jitter_ms)]
		var r := _pair(cfg)
		var peers: Array[Peer] = r.peers
		for i in 2:
			peers[i].loader = loader
			peers[i].gen = ExitWalker.new(int(cfg.seed) * 31 + i)
		if not _handshake(peers, r.link):
			_check(false, "%s: рукостискання" % what)
			_release(peers)
			continue
		if _play(peers, r.link, IMPORTANT_TICKS, what):
			_check_clean(peers, what)
			# Еталон: той самий ввід обох героїв без мережі й відкатів
			var last := maxi(peers[0].net().session.confirmed_frame(), peers[1].net().session.confirmed_frame())
			var ref_flow := GameFlow.new(loader, 1, 0)
			var ref: Array[String] = []
			var ref_frames: Array[int] = []
			for f in last + 1:
				var inputs: Array = [{}, {}]
				for p in peers:
					inputs[p.session.local_role] = p.inputs[f]
				if ref_flow.step_frame({"inputs": inputs, "commands": []}).stepped:
					for e: Dictionary in ref_flow.sim.events:
						if FramePresenter.IMPORTANT_EVENTS.has(String(e.type)):
							ref.append("%d:%s" % [f, String(e.type)])
							ref_frames.append(f)
			var completes := ref.filter(func(k: String) -> bool: return k.ends_with("room_complete")).size()
			_check(completes >= 3, "%s: в еталоні лише %d room_complete — тест нічого не перевіряє" % [what, completes])
			var parts: Array[String] = []
			for p in peers:
				var c := p.net().session.confirmed_frame()
				var expected: Array[String] = []
				for i in ref.size():
					if ref_frames[i] <= c:
						expected.append(ref[i])
				_check(p.important == expected, "%s: %s — показано %s, еталон %s" % [what, p.name, str(p.important),
						str(expected)])
				var false_pred := 0
				for k: String in p.predicted_important:
					if not ref.has(k):
						false_pred += 1
						false_total += 1
				var replay_only := 0
				for k: String in expected:
					if not p.first_important.has(k):
						replay_only += 1
				parts.append("%s: показано %d (хибних у передбаченні %d, лише в повторі %d)" % [p.name,
						p.important.size(), false_pred, replay_only])
			print("  %s — еталон %d (room_complete %d); %s" % [what, ref.size(), completes, "; ".join(parts)])
			_stats_line(what, peers)
		_release(peers)
	_check(false_total > 0, "важливі події: жодної хибної в передбаченні — тест не перевіряє, що їх не показано")


## Зіпсований стан на хості: розсинхрон виявлено, NetSession.rollback_failed (точка дампу, крок 9) — до ended, кінець
## сесії DESYNC / PARTNER_DESYNC.
func _test_desync_signal() -> void:
	var what := "розсинхрон"
	var r := _pair({"room": ROOM_A, "seed": 9503, "latency_ms": 25.0, "jitter_ms": 5.0})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	print("  (далі очікувані WARNING про розсинхрон)")
	var victim := peers[0]
	var corrupted := [false]
	var hook := func(_t: int) -> bool:
		var s := victim.net().session
		if not corrupted[0] and s.current_frame >= 300 and s.confirmed_frame() == s.current_frame - 1:
			victim.flow.sim.players[0].x += 2.0
			corrupted[0] = true
		return not (peers[0].session.state == NetSession.State.ENDED and peers[1].session.state == NetSession.State.ENDED)
	_play(peers, r.link, PLAY_TICKS + END_DEADLINE_TICKS, what, hook, true)
	_check(corrupted[0], "%s: стан так і не зіпсовано" % what)
	var reasons: Array[int] = []
	for p in peers:
		_check(p.session.state == NetSession.State.ENDED, "%s: %s — сесія не закінчилась" % [what, p.name])
		reasons.append(p.session.end_reason)
		if p.session.end_reason == NetSession.End.DESYNC:
			_check(p.signals == ["failed", "ended"], "%s: %s — сигнали %s (rollback_failed має бути до ended)" % [what,
					p.name, str(p.signals)])
		else:
			_check(p.session.end_reason == NetSession.End.PARTNER_DESYNC and p.signals == ["ended"],
					"%s: %s — кінець %s, сигнали %s" % [what, p.name, NetSession.End.keys()[p.session.end_reason],
					str(p.signals)])
	_check(reasons.has(NetSession.End.DESYNC), "%s: розсинхрон не виявив ніхто" % what)
	_release(peers)


## Розсинхрон, виявлений усередині step() (RollbackNet.advance → звірка своїх нових підтверджених хешів): напарник
## «прислав» хеш майбутнього кадру, якого в нас ще немає (публічний receive_message), — розбіжність виявляється, коли
## наш кадр підтвердиться. Сесія закінчується в тому ж step(): записів цього тіку немає (гра вже локальна), тік не
## рахується кроком, rollback_failed — до ended.
func _test_desync_in_step() -> void:
	var what := "розсинхрон усередині step()"
	var r := _pair({"room": ROOM_A, "seed": 9506, "latency_ms": 25.0, "jitter_ms": 5.0})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	var link: LoopbackTransport.Link = r.link
	_play(peers, link, 200, what)
	var victim := peers[0]
	var net := victim.net()
	var hi := NetProtocol.HASH_INTERVAL
	var target := (net.session.confirmed_frame() / hi + 2) * hi
	net.receive_message({"type": NetProtocol.Msg.INPUT, "from_frame": 0, "frames": [], "ack_frame": NetProtocol.NO_FRAME,
			"hash_frame": target, "hash": 0x1234_5678, "seq": 0})
	var src := victim.source as RollbackFrameSource
	var found := false
	for t in 300:
		link.advance_usec(TICK_USEC)
		_tick(peers[1], t, link.now_usec)
		victim.session.update(link.now_usec)
		if victim.session.state != NetSession.State.PLAYING:
			break
		var frame_before := src.last_frame()
		var stalls_before := src.total_stalls
		var shown_before := victim.shown_count
		var records := _tick(victim, t, link.now_usec) # update всередині — порожній (пакети вже забрано)
		if victim.session.state == NetSession.State.ENDED:
			found = true
			_check(victim.session.end_reason == NetSession.End.DESYNC and net.fault == RollbackNet.Fault.DESYNC
					and net.desync_frame == target, "%s: кінець %s, помилка %s на кадрі %d (очікується %d)" % [what,
					NetSession.End.keys()[victim.session.end_reason], RollbackNet.Fault.keys()[net.fault],
					net.desync_frame, target])
			_check(records.is_empty() and victim.shown_count == shown_before,
					"%s: показано записів тіку з розсинхроном: %d" % [what, records.size()])
			_check(src.last_frame() == frame_before and src.total_stalls == stalls_before + 1,
					"%s: тік з розсинхроном зарахований кроком" % what)
			_check(victim.signals == ["failed", "ended"], "%s: сигнали %s" % [what, str(victim.signals)])
			break
	_check(found, "%s: розсинхрон не виявлено в step()" % what)
	_release(peers)


## FramePresenter напряму: повтор змінив кімнату — ROOM і показана sim нова ще до подій; повтор перезапустив ту саму
## кімнату — REBIND; показаний кадр почав кімнату (локальна гра, lockstep) — ROOM рівно раз, без подвійного показу.
func _test_presenter() -> void:
	var what := "FramePresenter"
	var inputs: Array = [Sim.EMPTY_INPUT, Sim.EMPTY_INPUT]
	var other := F.room_index(ROOM_B)
	# Повтор із вибором кімнати, далі новий кадр уже в новій кімнаті
	var flow := _flow(F.room_index(ROOM_A))
	var pr := FramePresenter.new()
	pr.show_room(flow)
	var old_sim := flow.sim
	var rec_replay := {"frame": 10, "replay": true, "confirmed": true, "events": [] as Array[Dictionary],
			"result": flow.step_frame({"inputs": inputs, "commands": [{"slot": 0, "cmd": NetProtocol.Cmd.SELECT_ROOM,
			"arg": other}]})}
	var res_new := flow.step_frame({"inputs": inputs, "commands": []})
	var rec_new := {"frame": 11, "replay": false, "confirmed": false, "result": res_new,
			"events": flow.sim.events.duplicate(true)}
	var records: Array[Dictionary] = [rec_replay, rec_new]
	var plan := pr.present(flow, records)
	_check(plan.room == FramePresenter.Room.ROOM and not plan.restarted and pr.shown_sim == flow.sim
			and pr.shown_sim != old_sim and pr.shown_room == other and plan.frames.size() == 1
			and int(plan.frames[0].frame) == 11, "%s: повтор змінив кімнату — ROOM до подій нового кадру" % what)
	# Повтор із перезапуском тієї самої кімнати
	var before := flow.sim
	var rec_restart := {"frame": 12, "replay": true, "confirmed": true, "events": [] as Array[Dictionary],
			"result": flow.step_frame({"inputs": inputs, "commands": [{"slot": 1, "cmd": NetProtocol.Cmd.RESTART}]})}
	records = [rec_restart]
	plan = pr.present(flow, records)
	_check(plan.room == FramePresenter.Room.REBIND and pr.shown_sim == flow.sim and flow.sim != before
			and (plan.frames as Array).is_empty(), "%s: повтор перезапустив ту саму кімнату — REBIND" % what)
	# Показаний кадр сам почав кімнату (як локально): ROOM рівно раз, наступний тік — NONE
	var src := LocalFrameSource.new(func() -> Array: return inputs)
	src.queue_command(NetProtocol.Cmd.RESTART)
	plan = pr.present(flow, src.step(flow))
	var plan2 := pr.present(flow, src.step(flow))
	_check(plan.room == FramePresenter.Room.ROOM and plan.restarted and plan2.room == FramePresenter.Room.NONE
			and pr.shown_sim == flow.sim, "%s: локальний перезапуск — ROOM раз, далі NONE" % what)


## Годинник гостя на 3% швидший: FrameSync присипляє гостя, гра йде без помилок.
func _test_frame_sync() -> void:
	var what := "вирівнювання годинників"
	var r := _pair({"room": ROOM_B, "seed": 9504, "latency_ms": 30.0, "jitter_ms": 5.0})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	var link: LoopbackTransport.Link = r.link
	# Гість робить зайвий тік кожні 33 тіки (≈3%)
	var hook := func(t: int) -> bool:
		if t % 33 == 0:
			_tick(peers[1], -1, link.now_usec)
		return true
	if _play(peers, link, PLAY_TICKS * 2, what, hook):
		_check_clean(peers, what)
		var fast := peers[1].source as RollbackFrameSource
		var slow := peers[0].source as RollbackFrameSource
		_check(fast.total_sleep_ticks > 0 and fast.sync.recommendations > 0,
				"%s: швидший ПК жодного разу не спав (снів %d)" % [what, fast.sync.recommendations])
		_check(slow.total_sleep_ticks <= fast.total_sleep_ticks, "%s: повільніший ПК спить більше за швидшого" % what)
		_stats_line(what, peers)
	_release(peers)


## Хост із --lockstep: обидва в lockstep (rollback == null), LockstepFrameSource через типовий FrameSource.step() —
## не більше одного запису за тік, без повторів; хеші звіряються, розсинхрону немає.
func _test_lockstep_mode() -> void:
	var what := "lockstep через FrameSource.step"
	var r := _pair({"room": ROOM_A, "seed": 9505, "latency_ms": 20.0, "host_rollback": false})
	var peers: Array[Peer] = r.peers
	if not _handshake(peers, r.link):
		_check(false, "%s: рукостискання" % what)
		_release(peers)
		return
	_check(peers[0].session.rollback == null and peers[1].session.rollback == null and peers[0].session.lockstep != null
			and peers[1].session.lockstep != null, "%s: обидва ПК у lockstep" % what)
	var max_per_tick := [0]
	var link: LoopbackTransport.Link = r.link
	for t in 600:
		link.advance_usec(TICK_USEC)
		for p in peers:
			p.session.update(link.now_usec)
			var records := p.source.step(p.flow)
			max_per_tick[0] = maxi(max_per_tick[0], records.size())
			for rec in records:
				_check(not rec.replay and rec.confirmed, "%s: lockstep дав повтор" % what)
				p.shown_count += 1
	_check(max_per_tick[0] == 1, "%s: записів за тік до %d" % [what, max_per_tick[0]])
	for p in peers:
		var src := p.source as LockstepFrameSource
		_check(not src.desynced and p.shown_count == src.last_frame() + 1 and p.shown_count > 400,
				"%s: %s — показано %d, кадр %d" % [what, p.name, p.shown_count, src.last_frame()])
		_check(src.lock.last_checked_frame > 300, "%s: %s — звірка хешів не йде" % [what, p.name])
	_release(peers)


## Локальна гра: типовий FrameSource.step() над LocalFrameSource — один запис щотіку, події = sim.events, команда з
## черги — у найближчому кадрі.
func _test_local_source() -> void:
	var what := "локальна гра"
	var flow := _flow(F.room_index(ROOM_A))
	# Легкий стрибає раз на 20 тіків (фронт кнопки — подія jump)
	var tick := [0]
	var src := LocalFrameSource.new(func() -> Array:
		return [Sim.EMPTY_INPUT, {"move_x": 1.0, "jump": tick[0] % 20 == 0}])
	var ok := true
	var jumps := 0
	for t in 120:
		tick[0] = t
		if t == 60:
			src.queue_command(NetProtocol.Cmd.RESTART)
		var records := src.step(flow)
		ok = ok and records.size() == 1 and not records[0].replay
		if records.size() == 1:
			var events: Array[Dictionary] = records[0].events
			# Події запису — саме події цього кроку Sim (той самий масив, що sim.events щойно після кроку)
			ok = ok and is_same(events, flow.sim.events)
			for e in events:
				if e.type == "jump" and int(e.id) == 1:
					jumps += 1
			if t == 60:
				ok = ok and records[0].result.room_started and records[0].result.restarted
	_check(ok and src.pending_count() == 0, "%s: один запис щотіку, команда в найближчому кадрі" % what)
	_check(jumps >= 3, "%s: у записах немає подій стрибка (%d)" % [what, jumps])
