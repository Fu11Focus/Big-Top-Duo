extends SceneTree
## P7 крок 8: налаштування rollback під справжній інтернет — ліміт передбачення, автозатримка вводу, вирівнювання
## годинників у стилі GGRS (поріг 1 кадр, сон по одному тіку). Сценарії — у змодельованому часі (tests/rollback_lab.gd):
## два ПК зі своїми годинниками, мережа з розкидом, втратами і сплесками затримки, як у плейтесті 2026-12-10
## (RTT ≈ 117 ± 22 мс, 24 зупинки за 10 с через упирання в ліміт передбачення 8 кадрів).
##
## Запуск: godot --headless --path . --script res://tests/test_rollback_sync.gd

const Lab := preload("res://tests/rollback_lab.gd")

## Мережа з постановки: RTT ≈ 120 мс (59 мс в один бік + тіки), розкид ±22 мс, втрати 2%.
const NET_120 := {"lag": 59.0, "jitter": 22.0, "loss": 0.02}
## Те саме при RTT ≈ 200 мс.
const NET_200 := {"lag": 100.0, "jitter": 22.0, "loss": 0.02}
## Профіль плейтесту: RTT ≈ 117 ± 22 мс і сплески затримки 40–300 мс раз на 0,15–0,7 с у кожен бік.
const NET_BURSTY := {"lag": 50.0, "jitter": 15.0, "loss": 0.02, "spike": 300.0, "spike_min": 40.0, "gap_min": 150.0,
		"gap_max": 700.0}
## Налаштування до кроку 8 (як у плейтесті): ліміт передбачення 8, затримка вводу 1 кадр, вирівнювання P6.
const LEGACY := {"legacy": 1.0, "pred": 8.0, "delay": 1.0}

var failures := 0


func _init() -> void:
	_test_defaults()
	_test_choose_delay()
	_test_frame_sync_rollback()
	_test_hud_sleep_stats()
	_test_bursts_link()
	_test_clean_network()
	_test_bursty_network()
	_test_clock_offset()
	_test_clock_drift()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)
	else:
		print("  ✓ ", what)


func _cfg(net: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var out := net.duplicate()
	out.merge(extra, true)
	return out


func _print(title: String, r: Dictionary) -> void:
	for line in Lab.report(r, title):
		if not line.contains("histogram"):
			print("  ", line)


# --- Параметри ---

## Ліміт передбачення і затримка команд сесії: значення, на які спираються ADR-0015 і протокол.
func _test_defaults() -> void:
	_check(RollbackSession.MAX_PREDICTION == 12, "ліміт передбачення за замовчуванням 12 кадрів (%d)" %
			RollbackSession.MAX_PREDICTION)
	_check(RollbackSession.COMMAND_LEAD == RollbackSession.MAX_PREDICTION + 1, "command_lead = ліміт передбачення + 1")
	_check(RollbackSession.MAX_PREDICTION <= RollbackNet.MAX_PREDICTION_LIMIT, "типовий ліміт проходить перевірку START")
	_check(RollbackNet.params_valid(NetSession.MAX_AUTO_ROLLBACK_DELAY, RollbackSession.MAX_PREDICTION),
			"найбільша автозатримка з типовим лімітом — валідний START")
	var s := RollbackSession.new(GameFlow.from_sequence(RoomSequence.build(RoomPool.new())), 0)
	_check(s.max_prediction == 12 and s.command_lead == 13, "RollbackSession за замовчуванням: 12 / 13 (%d / %d)" %
			[s.max_prediction, s.command_lead])
	var host := NetSession.new(LoopbackTransport.create_pair(1)[0], true, "x", 1)
	_check(host.rollback_max_prediction == RollbackSession.MAX_PREDICTION, "хост шле в START типовий ліміт передбачення")


## Автозатримка rollback: 1 кадр у LAN, 2 — до 100 мс RTT, 3 — далі; розкид не враховується.
func _test_choose_delay() -> void:
	var cases := {0.0: 1, 10.0: 1, 29.0: 1, 30.0: 2, 60.0: 2, 99.0: 2, 100.0: 3, 118.0: 3, 170.0: 3, 250.0: 3, 600.0: 3}
	for rtt: float in cases:
		var d := NetSession.choose_rollback_delay(rtt, 0.0)
		_check(d == int(cases[rtt]), "RTT %d мс → затримка %d (%d)" % [int(rtt), cases[rtt], d])
	_check(NetSession.choose_rollback_delay(20.0, 50.0) == 1, "розкид RTT затримку rollback не збільшує")
	_check(NetSession.choose_rollback_delay(-1.0, 0.0) == NetSession.MIN_AUTO_ROLLBACK_DELAY, "без заміру — мінімум")


## FrameSync у режимі rollback (GGRS): поріг — цілий кадр переваги, дробова частина відкидається, тиші після зупинок немає.
func _test_frame_sync_rollback() -> void:
	var cases := [[0, 0, 0], [-1, 0, 0], [-1, 1, 1], [0, 3, 1], [-2, 2, 2], [-3, 4, 3], [2, -2, 0], [-30, 30, 9]]
	for c: Array in cases:
		var s := FrameSync.new()
		s.configure_rollback()
		for f in FrameSync.FRAME_WINDOW_SIZE:
			s.advance_frame(f, int(c[0]), int(c[1]))
		_check(s.recommend_frame_wait_duration() == int(c[2]), "rollback: переваги %d / %d → сон %d (%d)" %
				[c[0], c[1], c[2], s.recommend_frame_wait_duration()])
	var q := FrameSync.new()
	q.configure_rollback()
	for f in FrameSync.FRAME_WINDOW_SIZE:
		q.advance_frame(f, -3, 3)
	q.note_stall(100, 30)
	var c := FrameSync.ROLLBACK_CONFIRM_FRAMES
	var gap := FrameSync.ROLLBACK_RECOMMENDATION_INTERVAL
	_check(not q.is_quiet(101), "rollback: довга зупинка не глушить вирівнювання")
	# Підтвердження: перевага має протриматись ROLLBACK_CONFIRM_FRAMES кадрів поспіль
	_check(q.poll(101) == 0 and q.poll(101 + c - 1) == 0 and q.recommendations == 0,
			"rollback: перша ж ненульова оцінка сну ще не дає")
	_check(q.poll(101 + c) == 3 and q.recommendations == 1, "rollback: перевага протрималась два вікна — сон 3")
	var t0 := 101 + c
	_check(q.poll(t0 + 1) == 0 and q.poll(t0 + gap) == 0, "rollback: до кінця інтервалу нових рекомендацій немає")
	_check(q.poll(t0 + gap + 1) == 0 and q.poll(t0 + gap + 1 + c) == 3,
			"rollback: наступна рекомендація — після інтервалу і нового підтвердження")
	# Сплеск: перевага з'явилась і зникла раніше, ніж за два вікна, — сну немає, відлік починається заново
	var b := FrameSync.new()
	b.configure_rollback()
	for f in FrameSync.FRAME_WINDOW_SIZE:
		b.advance_frame(f, -6, 0)
	_check(b.recommend_frame_wait_duration() == 3 and b.poll(200) == 0 and b.poll(200 + c / 2) == 0,
			"rollback: сплеск дав оцінку «попереду на 3», але сон чекає підтвердження")
	for f in FrameSync.FRAME_WINDOW_SIZE:
		b.advance_frame(f, 0, 0)
	_check(b.poll(200 + c / 2 + 1) == 0, "rollback: сплеск минув — оцінка нульова")
	for f in FrameSync.FRAME_WINDOW_SIZE:
		b.advance_frame(f, -6, 0)
	_check(b.poll(200 + c) == 0 and b.poll(200 + c + 5) == 0 and b.recommendations == 0,
			"rollback: перерване підтвердження не зараховується — два сплески поспіль сну не дають")
	var l0 := FrameSync.new()
	for f in FrameSync.FRAME_WINDOW_SIZE:
		l0.advance_frame(f, -3, 3)
	_check(l0.confirm_frames == 0 and l0.poll(101) == 3, "lockstep: рекомендація одразу, без підтвердження")
	# Lockstep лишається як був
	var l := FrameSync.new()
	_check(l.min_frame_advantage == FrameSync.MIN_FRAME_ADVANTAGE and l.round_half_up
			and l.long_stall_ticks == FrameSync.LONG_STALL_TICKS, "lockstep: параметри FrameSync за замовчуванням не змінились")


## Статистика HUD: «снів» — це рекомендації FrameSync, а не серії тіків (сон розтягнутий по одному тіку раз на
## SLEEP_SPACING_TICKS, тож серій було б стільки ж, скільки тіків).
func _test_hud_sleep_stats() -> void:
	var src := RollbackFrameSource.new(NetSession.new(LoopbackTransport.create_pair(1)[0], true, "x", 1), Callable())
	var t := RollbackFrameSource.Tick
	# Рекомендація на 2 тіки (розтягнута), потім на 1 тік, потім зупинка на 2 тіки
	var seq: Array[int] = [t.STEP, t.SLEEP_FIRST]
	for i in RollbackFrameSource.SLEEP_SPACING_TICKS - 1:
		seq.append(t.STEP)
	seq.append_array([t.SLEEP, t.STEP, t.SLEEP_FIRST, t.STEP, t.STALL, t.STALL, t.STEP])
	for v in seq:
		src._record(v)
	var st := src.stats()
	_check(int(st.sleeps) == 2 and int(st.sleep_ticks) == 3, "HUD: 2 рекомендації сну на 3 тіки — «снів 2» (%d, %d тіків)"
			% [st.sleeps, st.sleep_ticks])
	_check(int(st.stalls) == 1 and int(st.stall_ticks) == 2 and int(st.longest) == 2 and int(st.ticks) == seq.size(),
			"HUD: зупинки рахуються серіями, як і раніше")


## Сплески без реле (Link.set_bursts): усе, надіслане під час сплеску, приходить пачкою після нього; втрати лишаються.
func _test_bursts_link() -> void:
	var ends := LoopbackTransport.create_pair(77, 20.0, 0.0, 0.1)
	var link := ends[0].link()
	link.set_bursts(200.0, 400.0, 100.0, 200.0)
	var at: Array[int] = []
	var sent := 600
	for i in sent + 60:
		if i < sent:
			var b := PackedByteArray()
			b.resize(2)
			b.encode_u16(0, i)
			ends[0].send(b, false)
		link.advance_usec(Lab.TICK_USEC)
		for bytes in ends[1].poll():
			at.append(link.now_usec)
	var max_gap := 0
	var max_batch := 0
	var batch := 1
	for i in range(1, at.size()):
		max_gap = maxi(max_gap, at[i] - at[i - 1])
		batch = batch + 1 if at[i] == at[i - 1] else 1
		max_batch = maxi(max_batch, batch)
	_check(link.lost > 20 and at.size() == sent - link.lost, "сплески: втрати лишились (%d з %d)" % [link.lost, sent])
	_check(link.spikes > 10, "сплески: розклад іде (%d)" % link.spikes)
	_check(max_gap >= 100_000 - Lab.TICK_USEC and max_batch >= 5, "сплески: пауза ≥ 100 мс, потім пачка (%d мс, %d пакетів)"
			% [max_gap / 1000, max_batch])


# --- Сценарії гри ---

## Рівна мережа RTT ≈ 120 і ≈ 200 мс (розкид ±22 мс, втрати 2%): зупинок немає, підтверджений кадр відстає на кілька
## кадрів, розсинхрону немає.
func _test_clean_network() -> void:
	for net: Dictionary in [NET_120, NET_200]:
		var title := "RTT ≈ %d мс" % (120 if net == NET_120 else 200)
		var r := Lab.run(_cfg(net, {"seconds": 40.0}))
		_print(title, r)
		_check(r.ok and int(r.delay) == 3 and int(r.pred) == RollbackSession.MAX_PREDICTION,
				"%s: гра йде, затримка 3 кадри, ліміт %d" % [title, RollbackSession.MAX_PREDICTION])
		for m: Dictionary in r.peers:
			_check(int(m.fault) == 0, "%s, %s: без помилок сесії" % [title, m.name])
			_check(int(m.stall_runs) == 0, "%s, %s: жодної зупинки (%d)" % [title, m.name, m.stall_runs])
			_check(float(m.lag_avg) <= 6.0 and int(m.lag_max) <= 9, "%s, %s: відставання підтвердження сер. %.2f, макс %d"
					% [title, m.name, m.lag_avg, m.lag_max])
			_check(int(m.sleep_ticks) <= 6, "%s, %s: вирівнювання не смикає гру за рівних годинників (%d тіків сну)" %
					[title, m.name, m.sleep_ticks])
			_check(int(m.frame) > 40 * 60 * 9 / 10, "%s, %s: гра не відстає від годинника (кадр %d)" % [title, m.name,
					m.frame])


## Профіль плейтесту (сплески затримки до 300 мс): з налаштуваннями до кроку 8 гра стоїть сотні мс за кожні 10 с —
## як у HUD плейтесту; з новими — щонайменше втричі менше.
func _test_bursty_network() -> void:
	var before := Lab.run(_cfg(NET_BURSTY, LEGACY))
	var after := Lab.run(NET_BURSTY)
	_print("сплески, до кроку 8", before)
	_print("сплески, зараз", after)
	_check(before.ok and after.ok, "сплески: обидва прогони дограли")
	for i in 2:
		var b: Dictionary = before.peers[i]
		var a: Dictionary = after.peers[i]
		_check(int(b.fault) == 0 and int(a.fault) == 0, "сплески, %s: без помилок сесії" % a.name)
		_check(float(b.stalls_per_10s) > 10.0 and float(b.stall_ms_per_10s) > 1000.0 and int(b.lag_max) == 9,
				"сплески, %s: сценарій відтворює плейтест — зупинок %.1f за 10 с, %.0f мс, відставання до 9 кадрів" %
				[b.name, b.stalls_per_10s, b.stall_ms_per_10s])
		_check(float(a.stall_ms_per_10s) * 3.0 < float(b.stall_ms_per_10s),
				"сплески, %s: гра стоїть щонайменше втричі менше (%.0f мс проти %.0f мс за 10 с)" % [a.name,
				a.stall_ms_per_10s, b.stall_ms_per_10s])
		_check(float(a.stalls_per_10s) * 2.0 < float(b.stalls_per_10s), "сплески, %s: зупинок удвічі менше (%.1f проти %.1f)"
				% [a.name, a.stalls_per_10s, b.stalls_per_10s])
		_check(int(a.sleep_longest) <= 1, "сплески, %s: сон вирівнювання — не більше тіку поспіль (%d)" % [a.name,
				a.sleep_longest])
		_check(int(a.max_depth) <= RollbackSession.MAX_PREDICTION, "сплески, %s: відкат не глибший за ліміт (%d)" %
				[a.name, a.max_depth])
		# Хибні сни на сплесках: без підтвердження двома вікнами (FrameSync.ROLLBACK_CONFIRM_FRAMES) було 30–37 тіків
		_check(int(a.sleep_ticks) <= 10, "сплески, %s: вирівнювання не смикає гру на сплесках (%d тіків сну за 60 с)" %
				[a.name, a.sleep_ticks])
		# Згладжування (справжній CorrectionSmoother у порядку main.gd): намальований герой напарника не має розривів
		# між тіками, а виправлення після відкату на екрані — щонайбільше третина сирого стрибка за тік
		_check(float(a.seam_max) < 0.001, "сплески, %s: між тіками намальований герой напарника не стрибає (%.4f од.)" %
				[a.name, a.seam_max])
		_check(float(a.raw_step_max) > Lab.VISIBLE_JUMP and float(a.draw_step_max) < float(a.raw_step_max) * 0.34,
				"сплески, %s: виправлення до %.2f тайла за тік на екрані — кроками ≤ %.2f тайла" % [a.name,
				a.raw_step_max / Sim.TILE, a.draw_step_max / Sim.TILE])
	# Пакет INPUT несе до 16 кадрів, а з лімітом 12 і затримкою 3 непідтверджених буває більше: ввід однаково доходить
	# (чергування вікон «найстаріші / найновіші»), кадри підтверджуються, хеші збігаються
	_check(int(after.delay) == 3 and int(after.pred) == 12, "сплески: прогін із затримкою 3 і лімітом 12")
	for m: Dictionary in after.peers:
		_check(int(m.lag_max) == RollbackSession.MAX_PREDICTION + 1, "сплески, %s: гра доходила до ліміту передбачення" %
				m.name)
		_check(int(m.checked_frame) > int(m.frame) - 120 and int(m.frame) > 60 * 60 * 3 / 4,
				"сплески, %s: кадри підтверджуються, хеші обох ПК звірено до кадру %d з %d" % [m.name, m.checked_frame,
				m.frame])


## Гість тікає зі зсувом 150 мс і починає гру пізніше за хоста (READY ще в дорозі): хост попереду на кілька кадрів,
## і весь цей час його вікно передбачення коротше. Вирівнювання знімає перевагу окремими тіками, без зупинок на ліміті.
func _test_clock_offset() -> void:
	var off := Lab.run(_cfg(NET_120, {"offset": 150.0, "align": 0.0, "seconds": 30.0}))
	var on := Lab.run(_cfg(NET_120, {"offset": 150.0, "seconds": 30.0}))
	_print("зсув старту 150 мс, без вирівнювання", off)
	_print("зсув старту 150 мс", on)
	var h_off: Dictionary = off.peers[0]
	var h_on: Dictionary = on.peers[0]
	var g_on: Dictionary = on.peers[1]
	_check(off.ok and on.ok and int(h_on.fault) == 0 and int(g_on.fault) == 0, "зсув старту: гра йде без помилок")
	_check(float(h_off.ahead_avg) > 2.0, "зсув старту: без вирівнювання хост лишається попереду (%.2f кадру)" %
			h_off.ahead_avg)
	_check(absf(float(h_on.ahead_avg)) < 1.0, "зсув старту: з вирівнюванням перевага хоста менша за кадр (%.2f)" %
			h_on.ahead_avg)
	_check(float(h_on.lag_avg) < float(h_off.lag_avg) - 1.5,
			"зсув старту: підтверджений кадр хоста відстає менше (%.2f проти %.2f)" % [h_on.lag_avg, h_off.lag_avg])
	_check(int(h_on.stall_runs) == 0 and int(g_on.stall_runs) == 0, "зсув старту: без зупинок")


## Годинник гостя на 1% швидший: він гальмує по одному тіку, зупинок немає, хост не спить.
func _test_clock_drift() -> void:
	var r := Lab.run(_cfg(NET_120, {"drift": 10000.0, "seconds": 40.0}))
	_print("годинник гостя +1%", r)
	var h: Dictionary = r.peers[0]
	var g: Dictionary = r.peers[1]
	_check(r.ok and int(h.fault) == 0 and int(g.fault) == 0, "різні годинники: гра йде без помилок")
	_check(int(g.sleep_ticks) >= 15 and int(g.sleep_longest) == 1,
			"різні годинники: швидший ПК пропускає тіки по одному (%d тіків, найдовша серія %d)" % [g.sleep_ticks,
			g.sleep_longest])
	_check(int(h.sleep_ticks) * 4 <= int(g.sleep_ticks), "різні годинники: повільніший ПК майже не спить (%d проти %d)" %
			[h.sleep_ticks, g.sleep_ticks])
	_check(int(h.stall_runs) == 0 and int(g.stall_runs) == 0, "різні годинники: без зупинок")
	# Рекомендація чекає двох вікон стійкої переваги (ROLLBACK_CONFIRM_FRAMES), тож при різниці 1% (у сотні разів
	# більшій, ніж у справжніх ПК) швидший тримається попереду на ≈1,6 кадру; без підтвердження було ≈0,8
	_check(absf(float(g.ahead_avg)) < 2.0, "різні годинники: перевага швидшого ПК в межах 2 кадрів (%.2f)" % g.ahead_avg)
