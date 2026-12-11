extends RefCounted
## Лабораторія rollback-онлайну (P7 кроки 7–8): два ПК у змодельованому часі поверх LoopbackTransport, кожен зі своїм
## годинником (зсув старту, різниця частот, фризи), мережа із затримкою, розкидом, втратами і сплесками. Повертає те
## саме, що показує HUD мережі в грі: відставання підтвердженого кадру, зупинки, сни вирівнювання, відкати — і розмір
## виправлень позиції героя напарника після відкатів (сирих і згладжених CorrectionSmoother).
## Використовують tests/test_rollback_sync.gd (перевірки) і tools/net_lab.gd (підбір параметрів з командного рядка).
##
## Параметри run(cfg) (усі необов'язкові, типові — DEFAULTS):
##   lag, jitter       затримка в один бік і її розкид (рівномірно ±), мс
##   loss              частка загублених пакетів
##   spike, spike_min, gap_min, gap_max
##                     сплески мережі: раз на gap_min..gap_max мс у кожен бік усе, надіслане за spike_min..spike мс,
##                     приходить пачкою наприкінці (Wi-Fi, реле) — LoopbackTransport.Link.set_bursts
##   seconds           скільки секунд гри міряємо (після WARMUP_USEC розігріву)
##   offset            гість починає тікати на стільки мс пізніше (довше вантажив кімнату)
##   drift             годинник гостя швидший на стільки мільйонних (ppm)
##   hitch, hitch_gap  фриз гостя на hitch мс раз на hitch_gap мс (тіки потім наздоганяють пачкою, як у Godot)
##   gvsync            період кадру рендера гостя, мкс (0 — тік рівно за годинником): тіки стаються лише на кадрах
##                     (50000 — 20 кадрів/с, тіки пачками по 3)
##   delay             затримка вводу, кадрів (0 — автовибір хоста)
##   pred              ліміт передбачення (0 — типовий RollbackSession.MAX_PREDICTION)
##   align             0 — без вирівнювання годинників
##   legacy            1 — вирівнювання як до кроку 8: параметри lockstep P6 (поріг 2 з округленням, тиша після довгої
##                     зупинки) і сон блоком; разом із delay і pred відтворює поведінку плейтесту 2026-12-10
##   seed, room

const ScriptedInput := preload("res://tests/scripted_input.gd")

const GODOT := "lab"
const DATA := 0x1ab
const TICK_USEC := 16667
## Розігрів перед заміром, мкс: рукостискання позаду, вікна FrameSync заповнені.
const WARMUP_USEC := 5_000_000
## Godot не наздоганяє більше стількох тіків за один кадр рендера (physics/common/max_physics_steps_per_frame).
const MAX_STEPS_PER_FRAME := 8
## Виправлення позиції, більше за стільки одиниць Sim (чверть тайла), рахуємо помітним стрибком.
const VISIBLE_JUMP := Sim.TILE * 0.25
const DEFAULTS := {"lag": 59.0, "jitter": 22.0, "loss": 0.02, "spike": 0.0, "spike_min": 0.0, "gap_min": 300.0,
		"gap_max": 1500.0, "seconds": 60.0, "offset": 0.0, "drift": 0.0, "hitch": 0.0, "hitch_gap": 3000.0,
		"gvsync": 0.0, "delay": 0.0, "pred": 0.0, "align": 1.0, "legacy": 0.0, "seed": 4242.0, "room": 0.0}


## Один ПК лабораторії і його заміри (після розігріву).
class Peer:
	extends RefCounted
	var name := ""
	var session: NetSession
	var flow: GameFlow
	var source: RollbackFrameSource
	var gen: RefCounted
	var presenter := FramePresenter.new()
	var smoother := CorrectionSmoother.new()
	var period := TICK_USEC
	## Час наступного тіку за власним годинником, час, до якого ПК «висить», і час наступного фризу (−1 — немає).
	var next_tick := 0
	var frozen_until := 0
	var next_hitch := -1
	var ticks := 0
	## Відставання підтвердженого кадру (current_frame − confirmed_frame, як у HUD): сума, максимум, розподіл.
	var lag_sum := 0
	var lag_max := 0
	var lag_hist := PackedInt32Array()
	## Зупинки на ліміті передбачення: серій, тіків, найдовша серія.
	var stall_runs := 0
	var stall_ticks := 0
	var longest := 0
	var run := 0
	## Сни вирівнювання: тіків і найдовша серія поспіль.
	var sleep_ticks := 0
	var sleep_longest := 0
	var sleep_run := 0
	## Оцінка FrameSync «на скільки кадрів ми попереду» (сума по тіках).
	var ahead_sum := 0.0
	## Виправлення позиції героя напарника після відкатів, одиниць Sim: найбільше сире (стрибок без згладжування),
	## скільки помітних (> VISIBLE_JUMP).
	var jump_max := 0.0
	var jumps_visible := 0
	## Найбільше зайве переміщення героя напарника на екрані за тік (від кінця тіку до кінця наступного, понад його
	## власний рух у новому кадрі), одиниць Sim: без згладжування (позиція симуляції) і з ним (позиція + зсув
	## справжнього CorrectionSmoother після згасання за тік) — тобто який стрибок від виправлення бачить гравець.
	var raw_step_max := 0.0
	var draw_step_max := 0.0
	## Найбільший розрив між тим, де героя намальовано наприкінці тіку, і тим, де — на початку наступного (має бути 0).
	var seam_max := 0.0
	## Позиція симуляції й намальована позиція героя напарника наприкінці попереднього тіку.
	var has_last := false
	var last_pos := Vector2.ZERO
	var last_shown := Vector2.ZERO

	func local_input() -> Dictionary:
		var rs := session.rollback.session
		return gen.input_for(rs.local_next() if rs != null else 0, flow.sim, session.local_role)

	## Заміри одним словником.
	func metrics() -> Dictionary:
		var rs := session.rollback.session.stats() if session.rollback != null and session.rollback.session != null else {}
		var n := maxf(ticks, 1.0)
		var per10 := 600.0 / n
		return {"name": name, "ticks": ticks, "lag_avg": lag_sum / n, "lag_max": lag_max, "lag_hist": lag_hist,
				"stalls_per_10s": stall_runs * per10, "stall_ms_per_10s": stall_ticks * per10 * TICK_USEC / 1000.0,
				"stall_runs": stall_runs, "stall_ticks": stall_ticks, "longest_ms": longest * TICK_USEC / 1000.0,
				"sleeps": source.sync.recommendations if source != null else 0, "sleep_ticks": sleep_ticks,
				"sleep_longest": sleep_longest, "rollbacks": int(rs.get("rollbacks", 0)),
				"replayed": int(rs.get("replayed", 0)), "max_depth": int(rs.get("max_depth", 0)),
				"ahead_avg": ahead_sum / n, "fault": session.rollback.fault if session.rollback != null else 0,
				"jump_max": jump_max, "jumps_visible": jumps_visible, "raw_step_max": raw_step_max,
				"draw_step_max": draw_step_max, "seam_max": seam_max,
				"frame": int(rs.get("frame", 0)),
				"checked_frame": session.rollback.last_checked_frame if session.rollback != null else -1}


## Прогін. Повертає {ok, peers: [метрики хоста, метрики гостя], rtt, rtt_jitter, delay, pred, ended}.
static func run(overrides: Dictionary = {}) -> Dictionary:
	var cfg := DEFAULTS.duplicate()
	cfg.merge(overrides, true)
	var seed_value := int(cfg.seed)
	var ends := LoopbackTransport.create_pair(seed_value, cfg.lag, cfg.jitter, cfg.loss)
	var link := ends[0].link()
	if float(cfg.spike) > 0.0:
		link.set_bursts(cfg.gap_min, cfg.gap_max, cfg.spike_min, cfg.spike)
	var delay := int(cfg.delay) if int(cfg.delay) > 0 else NetSession.AUTO_INPUT_DELAY
	var host := NetSession.new(ends[0], true, GODOT, DATA, int(cfg.room), delay)
	host.use_rollback = true
	if int(cfg.pred) > 0:
		host.rollback_max_prediction = int(cfg.pred)
	var guest := NetSession.new(ends[1], false, GODOT, DATA, 0, NetSession.AUTO_INPUT_DELAY)
	var sessions: Array[NetSession] = [host, guest]
	var peers: Array[Peer] = []
	var seq := RoomSequence.build(RoomPool.new())
	for i in 2:
		var p := Peer.new()
		p.name = "host" if i == 0 else "guest"
		p.session = sessions[i]
		p.gen = ScriptedInput.new(seed_value * 31 + i)
		p.lag_hist.resize(32)
		peers.append(p)
		p.session.started.connect(_on_started.bind(p, seq, int(cfg.align) != 0, int(cfg.legacy) != 0))
	host.start(0)
	guest.start(0)
	peers[1].period = roundi(TICK_USEC / (1.0 + float(cfg.drift) * 1.0e-6))
	peers[1].next_tick = roundi(float(cfg.offset) * 1000.0)
	if float(cfg.hitch) > 0.0:
		peers[1].next_hitch = roundi(float(cfg.hitch_gap) * 1000.0)
	var total_usec := roundi(float(cfg.seconds) * 1.0e6)
	var gvsync := int(cfg.gvsync)
	var play_start := -1
	var ok := true
	while true:
		var p: Peer = peers[0] if peers[0].next_tick <= peers[1].next_tick else peers[1]
		# Момент, коли цей тік справді виконується: не раніше свого часу, після фризу, на межі кадру рендера
		var t := maxi(maxi(p.next_tick, p.frozen_until), link.now_usec)
		if p == peers[1] and gvsync > 0:
			t = ((t + gvsync - 1) / gvsync) * gvsync
		if p.next_hitch >= 0 and t >= p.next_hitch:
			p.frozen_until = t + roundi(float(cfg.hitch) * 1000.0)
			p.next_hitch = t + roundi(float(cfg.hitch_gap) * 1000.0)
			continue
		link.set_time_usec(t)
		# Годинник іде далі за розкладом; після фризу наздоганяємо не більше MAX_STEPS_PER_FRAME тіків
		p.next_tick = maxi(p.next_tick + p.period, t - MAX_STEPS_PER_FRAME * p.period)
		_tick(p, sessions, t, play_start >= 0 and t - play_start >= WARMUP_USEC)
		if host.state == NetSession.State.ENDED or guest.state == NetSession.State.ENDED:
			ok = false
			break
		if play_start < 0 and host.is_playing() and guest.is_playing():
			play_start = t
		if play_start >= 0 and t - play_start >= total_usec + WARMUP_USEC:
			break
		if play_start < 0 and t > 30_000_000:
			ok = false
			break
	var out := {"ok": ok, "peers": [peers[0].metrics(), peers[1].metrics()], "rtt": host.rtt_avg_ms,
			"rtt_jitter": host.jitter_ms, "delay": host.input_delay, "pred": host.max_prediction,
			"ended": [host.end_reason, guest.end_reason]}
	# Розірвати цикли peer → session → сигнал → Callable(peer)
	for p in peers:
		for c: Dictionary in p.session.started.get_connections():
			p.session.started.disconnect(c.callable)
		p.source = null
		p.session = null
	return out


static func _on_started(p: Peer, seq: RoomSequence, align: bool, legacy: bool = false) -> void:
	p.flow = GameFlow.from_sequence(seq, p.session.room_index)
	p.session.rollback.begin(p.flow)
	p.source = RollbackFrameSource.new(p.session, p.local_input)
	p.source.align_enabled = align
	if legacy:
		p.source.sync = FrameSync.new()
		p.source.sleep_spacing = 1
	p.presenter.show_room(p.flow)


## Один тік ПК — як main.gd _physics_process: сесія, ролі (хост — легкий, гість — важкий), джерело кадрів, показ,
## згладжування; далі заміри.
static func _tick(p: Peer, sessions: Array[NetSession], now: int, measure: bool) -> void:
	var s := p.session
	s.update(now)
	# sessions порожній — ролі обирає власник (tools/net_lab.gd у режимі справжнього часу)
	if sessions.size() == 2:
		var host := sessions[0]
		var guest := sessions[1]
		if s == guest and guest.state == NetSession.State.ROLES and not guest.my_locked() and not guest.lock_pending:
			guest.set_role_cursor(Sim.HEAVY)
			guest.confirm_role()
		if s == host and host.state == NetSession.State.ROLES and not host.my_locked() and guest.my_locked():
			host.set_role_cursor(Sim.LIGHT)
			host.confirm_role()
	if p.source == null or s.state == NetSession.State.ENDED:
		return
	var remote := s.partner_role
	var before := Vector2(p.flow.sim.players[remote].x, p.flow.sim.players[remote].y)
	var offset_before := p.smoother.player_offset(remote)
	var sleeps_before := p.source.total_sleep_ticks
	# Той самий порядок, що в main.gd: capture → тік джерела кадрів → план показу → after_tick → згасання за кадр
	p.smoother.capture(p.flow.sim)
	var records := p.source.step(p.flow)
	var plan := p.presenter.present(p.flow, records, p.source.confirmed_frame())
	var stepped := p.smoother.after_tick(plan, p.flow.sim)
	var room_changed: bool = plan.room == FramePresenter.Room.ROOM
	var q := p.flow.sim.players[remote]
	# Де героя напарника намальовано на початку тіку (частка інтерполяції 0) і наприкінці (1, після згасання за тік)
	var corrected := Vector2(q.prev_x, q.prev_y) if stepped else Vector2(q.x, q.y)
	var shown_start := corrected + p.smoother.player_offset(remote)
	p.smoother.decay(Sim.STEP)
	var pos_end := Vector2(q.x, q.y)
	var shown_end := pos_end + p.smoother.player_offset(remote)
	var had_last := p.has_last and not room_changed
	var last_shown := p.last_shown
	var last_pos := p.last_pos
	p.has_last = true
	p.last_shown = shown_end
	p.last_pos = pos_end
	if not measure or not s.is_playing():
		return
	var rs := s.rollback.session
	p.ticks += 1
	var lag := rs.current_frame - rs.confirmed_frame()
	p.lag_sum += lag
	p.lag_max = maxi(p.lag_max, lag)
	p.lag_hist[clampi(lag, 0, 31)] += 1
	p.ahead_sum += (p.source.sync.remote_average() - p.source.sync.local_average()) * 0.5
	if p.source.stall_ticks > 0:
		p.stall_ticks += 1
		p.run += 1
		if p.run == 1:
			p.stall_runs += 1
		p.longest = maxi(p.longest, p.run)
	else:
		p.run = 0
	if p.source.total_sleep_ticks > sleeps_before:
		p.sleep_ticks += 1
		p.sleep_run += 1
		p.sleep_longest = maxi(p.sleep_longest, p.sleep_run)
	else:
		p.sleep_run = 0
	if had_last:
		var jump := (before - corrected).length()
		# Повернення на старт і подібне (понад поріг миттєвого показу) стрибком і має бути
		if jump <= CorrectionSmoother.SNAP_DISTANCE and (offset_before + before - corrected).length() \
				<= CorrectionSmoother.SNAP_DISTANCE:
			p.jump_max = maxf(p.jump_max, jump)
			if jump > VISIBLE_JUMP:
				p.jumps_visible += 1
			# Власний рух героя за цей кадр симуляції — його бачили б і без відкату; решта переміщення — від виправлення
			var own := (pos_end - corrected).length()
			p.raw_step_max = maxf(p.raw_step_max, (pos_end - last_pos).length() - own)
			p.draw_step_max = maxf(p.draw_step_max, (shown_end - last_shown).length() - own)
			p.seam_max = maxf(p.seam_max, (shown_start - last_shown).length())


## Рядки звіту для друку (tools/net_lab.gd).
static func report(r: Dictionary, title: String = "") -> PackedStringArray:
	var lines := PackedStringArray()
	lines.append("%sRTT %.0f±%.1f, delay %d, pred %d%s" % [title + " | " if title != "" else "", r.rtt, r.rtt_jitter,
			r.delay, r.pred, "" if r.ok else " | SESSION ENDED %s" % str(r.ended)])
	for m: Dictionary in r.peers:
		if int(m.ticks) == 0:
			continue
		var hist := ""
		for i in 32:
			if m.lag_hist[i] > 0:
				hist += " %d:%.0f%%" % [i, 100.0 * m.lag_hist[i] / m.ticks]
		lines.append(("  %s: confirm lag avg %.2f max %d | per 10 s: stalls %.1f (%.0f ms, longest %.0f ms) | " +
				"sleeps %d (%d ticks, longest run %d) | rollbacks %d, replayed %d, depth <= %d | ahead %.2f | " +
				"partner jumps: max %.2f tiles, visible %d; correction step per tick raw <= %.2f, drawn <= %.2f tiles | fault %d") % [m.name,
				m.lag_avg,
				m.lag_max, m.stalls_per_10s, m.stall_ms_per_10s, m.longest_ms, m.sleeps, m.sleep_ticks, m.sleep_longest,
				m.rollbacks, m.replayed, m.max_depth, m.ahead_avg, m.jump_max / Sim.TILE, m.jumps_visible,
				m.raw_step_max / Sim.TILE, m.draw_step_max / Sim.TILE, m.fault])
		lines.append("    lag histogram:%s" % hist)
	return lines
