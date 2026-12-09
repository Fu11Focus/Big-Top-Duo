extends SceneTree
## Крок 10 P6: вирівнювання годинників (FrameSync за схемою GGPO), автовибір затримки вводу за RTT, тайм-аут і «Чекаємо напарника»,
## облік пакетів і звірений хеш для HUD. Без ENet: два кінці LoopbackTransport, час змодельований; кожен ПК тікає зі
## своїм періодом (годинник одного може бути швидшим), тож тест бачить те саме, що два справжні ПК.
##
## Запуск: godot --headless --path . --script res://tests/test_net_sync.gd

const ScriptedInput := preload("res://tests/scripted_input.gd")

const SEED := 9100
const GODOT := "4.7.2.stable.official.test"
const DATA := 0x5151_2020
## Тік 60 Гц, мкс.
const TICK_USEC := 16667
## Скільки кадрів грають у тесті годинників.
const SYNC_FRAMES := 2400
## Годинник гостя швидший на 3% (його тік коротший).
const FAST_TICK_USEC := 16167
## Годинник гостя швидший на 2% (сценарій реле).
const RELAY_FAST_TICK_USEC := 16340
## Реле поверх TCP (як Tailscale DERP у плейтесті 2026-12-09): 85 ± 30 мс в один бік, затримка вводу 9 кадрів (її
## обрала автозатримка в плейтесті), сплески 200–400 мс раз на 1–3 с у кожен бік.
const RELAY_LATENCY_MS := 85.0
const RELAY_JITTER_MS := 30.0
const RELAY_DELAY := 9
const RELAY_GAP_MIN_MS := 1000.0
const RELAY_GAP_MAX_MS := 3000.0
const RELAY_SPIKE_MIN_MS := 200.0
const RELAY_SPIKE_MAX_MS := 400.0

var failures := 0


## Один ПК: сесія, джерело кадрів, гра, свій період тіку й час наступного тіку.
class Peer:
	extends RefCounted
	var session: NetSession
	var source: LockstepFrameSource
	var flow: GameFlow
	var gen: RefCounted
	var period := TICK_USEC
	var next_tick := 0
	var hashes := {}
	## Зупинки (серії тіків без кадру) і тіки в зупинках.
	var stall_runs := 0
	var stall_ticks := 0
	## Перевага, яку бачить FrameSync у другій половині гри: половина різниці середніх (remote_avg − local_avg) / 2 —
	## на скільки кадрів цей ПК попереду; сума й кількість замірів. (Пряме порівняння кадрів двох ПК у тесті залежить від
	## того, чий тік у ту саму мікросекунду йде першим, і дає штучний зсув ±0,5 кадру, тож ним не міряємо.)
	var late_est_sum := 0.0
	var late_samples := 0.0
	var ticks := 0


func _init() -> void:
	_test_frame_sync_unit()
	_test_choose_delay()
	_test_auto_delay_session()
	_test_clock_skew()
	_test_relay_transport()
	_test_relay_spikes()
	_test_partner_silence()
	_test_packet_stats()
	_test_loss_bursts()
	_test_high_rtt_throughput()
	_test_rtt_stats()
	_test_seq_wrap()
	_test_rejected_counter()
	_test_pause_no_wait_notice()
	_test_input_latch()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)
	else:
		print("  ✓ ", what)


## FrameSync сам по собі (алгоритм GGPO timesync.cpp): формула половини різниці середніх, пороги, інтервал.
func _test_frame_sync_unit() -> void:
	# Ми попереду на 4 кадри: своя перевага −4 (знак GGPO: ми не позаду), напарника +4 → сон (4 − (−4)) / 2 = 4
	var s := _filled_sync(-4, 4)
	_check(is_equal_approx(s.local_average(), -4.0) and is_equal_approx(s.remote_average(), 4.0), "середні по вікну")
	_check(s.recommend_frame_wait_duration() == 4, "попереду на 4: сон 4 кадри (%d)" % s.recommend_frame_wait_duration())
	_check(_filled_sync(4, -4).recommend_frame_wait_duration() == 0, "позаду — не спимо (пригальмує напарник)")
	_check(_filled_sync(-2, -1).recommend_frame_wait_duration() == 0,
			"ПК не згодні, хто попереду (обидва кажуть «я попереду») — нічого не робимо")
	_check(_filled_sync(2, 2).recommend_frame_wait_duration() == 0, "рівні переваги — 0")
	# Округлення int(x + 0,5): різниця 3 → 1,5 → 2 кадри; різниця 2 → 1 < MIN_FRAME_ADVANTAGE → 0
	_check(_filled_sync(0, 3).recommend_frame_wait_duration() == 2, "різниця 3 кадри → сон 2 (округлення вгору з 1,5)")
	_check(_filled_sync(-1, 1).recommend_frame_wait_duration() == 0, "різниця 2 → сон 1 менший за поріг → 0")
	var one := _filled_sync(0, 1)
	one.min_frame_advantage = 1
	_check(one.recommend_frame_wait_duration() == 1, "з порогом 1: різниця 1 → 0,5 → сон 1")
	# Мінімальний поріг: з порогом GGPO (3) різниця 4 дає сон 2 < 3 → 0
	var ggpo := _filled_sync(-2, 2)
	_check(ggpo.recommend_frame_wait_duration() == 2, "різниця 4 → сон 2 з нашим порогом %d" % FrameSync.MIN_FRAME_ADVANTAGE)
	ggpo.min_frame_advantage = 3
	_check(ggpo.recommend_frame_wait_duration() == 0, "з порогом GGPO 3 сон 2 не рекомендується")
	# Максимум
	_check(_filled_sync(-30, 30).recommend_frame_wait_duration() == FrameSync.MAX_FRAME_ADVANTAGE,
			"дуже далеко попереду — не більше MAX_FRAME_ADVANTAGE (%d)" % FrameSync.MAX_FRAME_ADVANTAGE)
	# Вікно: нулі на старті входять у середнє (як memset у GGPO), старі кадри витісняються за модулем
	var w := FrameSync.new()
	for f in FrameSync.FRAME_WINDOW_SIZE / 2:
		w.advance_frame(f, -4, 4)
	_check(is_equal_approx(w.remote_average(), 2.0), "пів вікна замірів +4 і пів нулів → середнє 2")
	for f in range(FrameSync.FRAME_WINDOW_SIZE / 2, FrameSync.FRAME_WINDOW_SIZE * 2):
		w.advance_frame(f, 1, 1)
	_check(is_equal_approx(w.remote_average(), 1.0) and is_equal_approx(w.local_average(), 1.0),
			"за два вікна старі заміри витіснено")
	# Інтервал: перша рекомендація на кадрі > 0, далі не раніше ніж через RECOMMENDATION_INTERVAL кадрів
	var iv := _filled_sync(-2, 2)
	var at: Array[int] = []
	for frame in 200:
		if iv.poll(frame) > 0:
			at.append(frame)
	var gaps_ok := at.size() >= 2 and at[0] == 1
	for i in range(1, at.size()):
		gaps_ok = gaps_ok and at[i] - at[i - 1] == FrameSync.RECOMMENDATION_INTERVAL + 1
	_check(gaps_ok, "рекомендації на кадрах %s: перша на кадрі 1, далі через %d" % [str(at),
			FrameSync.RECOMMENDATION_INTERVAL])
	_check(iv.last_recommendation == 2 and iv.last_recommendation_frame == at[-1] and iv.recommendations == at.size(),
			"остання рекомендація й лічильник для HUD")
	# Якщо спати не треба, інтервал не вмикається: питаємо щокадру, і сон приходить щойно перевага з'явилась
	var late := FrameSync.new()
	var first := -1
	for frame in 100:
		if frame == 50:
			for f in FrameSync.FRAME_WINDOW_SIZE:
				late.advance_frame(f, -3, 3)
		if late.poll(frame) > 0 and first < 0:
			first = frame
	_check(first == 50, "без рекомендацій інтервал не тримає: сон на першому ж кадрі з перевагою (%d)" % first)
	# Тиша після довгої зупинки: короткі зупинки (годинник) не заважають, довга (сплеск мережі) — QUIET кадрів без сну
	var q := _filled_sync(-3, 3)
	for t in FrameSync.LONG_STALL_TICKS - 1:
		q.note_stall(10, t + 1)
	_check(not q.is_quiet(10) and q.poll(10) > 0, "зупинка коротша за %d тіків — сон як завжди" % FrameSync.LONG_STALL_TICKS)
	var q2 := _filled_sync(-3, 3)
	for t in FrameSync.LONG_STALL_TICKS:
		q2.note_stall(10, t + 1)
	var resumed := -1
	for frame in range(10, 10 + FrameSync.QUIET_AFTER_STALL_FRAMES + 5):
		if q2.poll(frame) > 0 and resumed < 0:
			resumed = frame
	_check(resumed == 10 + FrameSync.QUIET_AFTER_STALL_FRAMES + 1,
			"після зупинки на %d тіків сон не раніше ніж через %d кадрів (перший на кадрі %d)"
			% [FrameSync.LONG_STALL_TICKS, FrameSync.QUIET_AFTER_STALL_FRAMES, resumed])
	var q3 := _filled_sync(-3, 3)
	q3.long_stall_ticks = 0
	for t in 30:
		q3.note_stall(10, t + 1)
	_check(q3.poll(11) > 0, "з long_stall_ticks = 0 тиші немає (поведінка до виправлення)")


## FrameSync, вікно якого заповнене однаковими перевагами local і remote.
func _filled_sync(local_adv: int, remote_adv: int) -> FrameSync:
	var s := FrameSync.new()
	for f in FrameSync.FRAME_WINDOW_SIZE:
		s.advance_frame(f, local_adv, remote_adv)
	return s


func _test_choose_delay() -> void:
	_check(NetSession.choose_input_delay(0.0, 0.0) == NetSession.MIN_AUTO_INPUT_DELAY, "ідеальна мережа — мінімум")
	_check(NetSession.choose_input_delay(20.0, 4.0) == NetSession.MIN_AUTO_INPUT_DELAY,
			"LAN (RTT 20 ± 4 мс) — мінімум %d кадри" % NetSession.MIN_AUTO_INPUT_DELAY)
	# (80/2 + 2 × 10) / 16,67 = 3,6 → 4, + 1 запасу = 5
	_check(NetSession.choose_input_delay(80.0, 10.0) == 5, "інтернет (RTT 80 ± 10 мс) — 5 кадрів (%d)"
			% NetSession.choose_input_delay(80.0, 10.0))
	_check(NetSession.choose_input_delay(1000.0, 200.0) == NetSession.MAX_AUTO_INPUT_DELAY, "жахлива мережа — максимум")
	_check(NetSession.choose_input_delay(-1.0, -5.0) == NetSession.MIN_AUTO_INPUT_DELAY, "від'ємні значення — мінімум")
	var mono := true
	var prev := 0
	for rtt in range(0, 400, 5):
		var d := NetSession.choose_input_delay(float(rtt), 5.0)
		mono = mono and d >= prev
		prev = d
	_check(mono, "затримка не спадає з ростом RTT")
	_check(NetSession.MAX_AUTO_INPUT_DELAY < NetProtocol.MAX_FRAMES_PER_PACKET,
			"максимум — допустима затримка Lockstep (1..%d)" % (NetProtocol.MAX_FRAMES_PER_PACKET - 1))


## Пара сесій з автозатримкою: гра стартує, щойно є заміри RTT; затримка однакова на обох ПК і росте з RTT.
func _test_auto_delay_session() -> void:
	var delays := {}
	for latency: float in [2.0, 40.0, 120.0]:
		var p := _pair(latency, latency * 0.1, 0.0, NetSession.AUTO_INPUT_DELAY)
		var host: NetSession = p[0]
		var guest: NetSession = p[1]
		while host.state != NetSession.State.ROLES or guest.state != NetSession.State.ROLES:
			_tick_both(p, 1, 1) # рукостискання
		# Обидва закріплюють ролі одразу: START чекає MIN_RTT_SAMPLES замірів
		host.confirm_role()
		guest.set_role_cursor(Sim.LIGHT)
		guest.confirm_role()
		var t := 0
		while not (host.is_playing() and guest.is_playing()) and t < 600:
			_tick_both(p, 1, 1)
			t += 1
		_check(host.is_playing() and guest.is_playing(), "RTT %d мс: гра стартувала" % roundi(latency * 2))
		_check(host.rtt_sample_count() >= NetSession.MIN_RTT_SAMPLES, "RTT %d мс: START після %d замірів RTT (%d)"
				% [roundi(latency * 2), NetSession.MIN_RTT_SAMPLES, host.rtt_sample_count()])
		var same := host.input_delay == guest.input_delay and host.lockstep.input_delay == guest.lockstep.input_delay \
				and host.lockstep.input_delay == host.input_delay
		_check(same, "RTT %d мс: затримка однакова на обох ПК (%d / %d)" % [roundi(latency * 2), host.input_delay,
				guest.input_delay])
		_check(host.input_delay >= NetSession.MIN_AUTO_INPUT_DELAY and host.input_delay <= NetSession.MAX_AUTO_INPUT_DELAY,
				"RTT %d мс: затримка в межах (%d)" % [roundi(latency * 2), host.input_delay])
		delays[latency] = host.input_delay
	print("  затримка за RTT 4 / 80 / 240 мс: %d / %d / %d кадр." % [delays[2.0], delays[40.0], delays[120.0]])
	_check(delays[2.0] == NetSession.MIN_AUTO_INPUT_DELAY, "LAN — мінімальна затримка")
	_check(delays[2.0] < delays[40.0] and delays[40.0] < delays[120.0], "більший RTT — більша затримка")
	# Явна затримка (--delay) не перераховується
	var q := _pair(40.0, 4.0, 0.0, 7)
	_start_game(q)
	_check((q[0] as NetSession).input_delay == 7 and (q[1] as NetSession).lockstep.input_delay == 7,
			"явна затримка 7 кадрів доходить до гостя без змін")


## Годинник гостя швидший на 3%, мережа 25 ± 10 мс, втрата 5%. Без вирівнювання швидший ПК постійно впирається в
## межу lockstep і стоїть зупинками; з вирівнюванням GGPO він заздалегідь спить кілька кадрів поспіль, і жорстких
## зупинок суттєво менше. Для порівняння — ті самі прогони з оригінальними параметрами GGPO (поріг 3, інтервал 240).
## Хеші однакові в усіх прогонах.
func _test_clock_skew() -> void:
	var off := _run_sync(false)
	var on := _run_sync(true)
	var orig := _run_sync(true, FAST_TICK_USEC, 25.0, 10.0, 0, true)
	for r: Dictionary in [off, on, orig]:
		_print_run("годинник гостя +3%", r)
		_check(r.frames_ok, "%s: обидва зіграли %d кадрів" % [_mode(r), SYNC_FRAMES])
		_check(r.same, "%s: хеш стану однаковий на кожному спільному кадрі" % _mode(r))
	_check(on.guest_sleeps > 0 and on.host_sleeps * 4 <= on.guest_sleeps,
			"спить переважно швидший ПК (гість %d, хост %d)" % [on.guest_sleeps, on.host_sleeps])
	_check(on.guest_runs * 3 < off.guest_runs * 2, "зупинок у швидшого ПК щонайменше в 1,5 раза менше (%d проти %d)"
			% [on.guest_runs, off.guest_runs])
	_check(on.guest_stall_ticks * 3 < off.guest_stall_ticks * 2,
			"тіків у зупинках у швидшого ПК щонайменше в 1,5 раза менше (%d проти %d)"
			% [on.guest_stall_ticks, off.guest_stall_ticks])
	_check(on.guest_runs + on.guest_sleeps < off.guest_runs,
			"разом зі снами гикань менше, ніж зупинок без вирівнювання (%d + %d проти %d)"
			% [on.guest_runs, on.guest_sleeps, off.guest_runs])
	_check(on.guest_est_avg < FrameSync.MIN_FRAME_ADVANTAGE - 0.5 and on.guest_est_avg < off.guest_est_avg,
			"перевага швидшого ПК (оцінка GGPO) у 2-й половині нижча за поріг сну: %.2f < %.1f (без вирівнювання %.2f)"
			% [on.guest_est_avg, FrameSync.MIN_FRAME_ADVANTAGE - 0.5, off.guest_est_avg])
	_check(orig.guest_sleeps == 0, "з порогом GGPO 3 сон у lockstep із затримкою 4 не спрацьовує жодного разу (%d)"
			% orig.guest_sleeps)
	# Однакові годинники, але гість почав на 100 мс пізніше (довше вантажився), мережа 10 ± 3 мс: хост встигає забігти
	# вперед аж до межі lockstep і стоїть там, ловлячи зупинки; вирівнювання його присипляє.
	var off2 := _run_sync(false, TICK_USEC, 10.0, 3.0, 100_000)
	var on2 := _run_sync(true, TICK_USEC, 10.0, 3.0, 100_000)
	for r: Dictionary in [off2, on2]:
		_print_run("старт зі зсувом 100 мс", r)
		_check(r.same and r.frames_ok, "старт зі зсувом, %s: хеші однакові, кадри зіграно" % _mode(r))
	_check(on2.host_sleeps > 0 and on2.host_sleeps <= 2 and on2.guest_sleeps == 0,
			"старт зі зсувом: спить лише той, хто попереду (хост %d, гість %d), і без гойдання" % [on2.host_sleeps,
			on2.guest_sleeps])
	# Перевага — без втрат: із втратами зупинки самі «з'їдають» перевагу хоста до випадкового залишку (0 чи 1 кадр
	# залежно від того, які саме пакети загубились), і порівняння двох прогонів міряло б удачу, а не вирівнювання
	var off3 := _run_sync(false, TICK_USEC, 10.0, 3.0, 100_000, false, 0.0)
	var on3 := _run_sync(true, TICK_USEC, 10.0, 3.0, 100_000, false, 0.0)
	_check(on3.same and off3.same and on3.host_est_avg < off3.host_est_avg - 1.0,
			"старт зі зсувом без втрат: перевага хоста (оцінка GGPO) зменшилась більш ніж на кадр (%.2f → %.2f)"
			% [off3.host_est_avg, on3.host_est_avg])
	_check(on2.host_runs + on2.guest_runs < off2.host_runs + off2.guest_runs,
			"старт зі зсувом: зупинок менше, ніж без вирівнювання (%d проти %d)"
			% [on2.host_runs + on2.guest_runs, off2.host_runs + off2.guest_runs])
	# Рівні годинники без зсуву, мережа 30 ± 15 мс: нічого вирівнювати — жодного хибного сну
	var calm := _run_sync(true, TICK_USEC, 30.0, 15.0)
	_print_run("рівні годинники", calm)
	_check(calm.same and calm.host_sleeps + calm.guest_sleeps == 0,
			"рівні годинники, 30 ± 15 мс: хибних снів немає (%d / %d)" % [calm.host_sleeps, calm.guest_sleeps])


## LoopbackTransport у режимі реле поверх TCP: усе доходить, строго по порядку; під час сплеску пакети чекають і
## приходять пачкою (проміжок між прибуттями ≥ 200 мс, після нього кілька пакетів в один момент).
func _test_relay_transport() -> void:
	var ends := LoopbackTransport.create_pair(SEED, RELAY_LATENCY_MS, RELAY_JITTER_MS)
	var link := ends[0].link()
	link.set_relay(RELAY_GAP_MIN_MS, RELAY_GAP_MAX_MS, RELAY_SPIKE_MIN_MS, RELAY_SPIKE_MAX_MS)
	var got: Array[int] = []
	var at: Array[int] = []
	var sent := 600
	for i in sent + 60:
		if i < sent:
			var b := PackedByteArray()
			b.resize(2)
			b.encode_u16(0, i)
			ends[0].send(b, i % 7 == 0)
		link.advance_usec(TICK_USEC)
		for bytes in ends[1].poll():
			got.append(bytes.decode_u16(0))
			at.append(link.now_usec)
	var ordered := got.size() == sent
	for i in got.size():
		ordered = ordered and got[i] == i
	var max_gap := 0
	var max_batch := 0
	var batch := 0
	for i in range(1, at.size()):
		max_gap = maxi(max_gap, at[i] - at[i - 1])
		batch = batch + 1 if at[i] == at[i - 1] else 1
		max_batch = maxi(max_batch, batch)
	print("  реле: доставлено %d з %d, найбільший проміжок %d мс, найбільша пачка %d пакетів, сплесків %d"
			% [got.size(), sent, max_gap / 1000, max_batch, link.spikes])
	_check(ordered, "реле: усі пакети дійшли, строго в порядку відправки (надійні й ненадійні разом)")
	_check(max_gap >= int(RELAY_SPIKE_MIN_MS * 1000.0) - TICK_USEC and max_batch >= 10,
			"реле: сплеск — пауза ≥ %d мс, потім пачка (%d мс, %d пакетів)" % [int(RELAY_SPIKE_MIN_MS), max_gap / 1000,
			max_batch])


## Плейтест через реле Tailscale (2026-12-09): мережа поверх TCP із head-of-line-сплесками. Сплески зупиняють обидва
## ПК (це lockstep без rollback, вирівнювання тут не допоможе), а вікна переваг FrameSync після них забиті шумом: без
## тиші після довгої зупинки обидва ПК по черзі «спали» навіть за рівних годинників — хибні сни, що лише додавали
## завмирань. З тишею снів майже немає, а заморожений час не більший, ніж без вирівнювання взагалі.
func _test_relay_spikes() -> void:
	for gp: int in [TICK_USEC, RELAY_FAST_TICK_USEC]:
		var title := "реле, рівні годинники" if gp == TICK_USEC else "реле, гість +2%"
		var runs: Array[Dictionary] = []
		for mode in 3:
			runs.append(_run_sync(mode > 0, gp, RELAY_LATENCY_MS, RELAY_JITTER_MS, 0, false, 0.0, RELAY_DELAY, true,
					mode == 1))
		var off := runs[0]
		var legacy := runs[1]
		var on := runs[2]
		for r: Dictionary in runs:
			_print_run(title, r)
			_check(r.same and r.frames_ok, "%s, %s: хеші однакові, кадри зіграно" % [title, _mode(r)])
		_check(int(on.spikes) > 20, "%s: сплесків мережі досить (%d)" % [title, on.spikes])
		var legacy_sleeps := int(legacy.host_sleeps) + int(legacy.guest_sleeps)
		var on_sleeps := int(on.host_sleeps) + int(on.guest_sleeps)
		# Тривалість гри однакова (SYNC_FRAMES кадрів), тож порівнюємо абсолютні числа
		_check(on_sleeps * 4 <= legacy_sleeps,
				"%s: снів щонайменше вчетверо менше, ніж без тиші після зупинки (%d проти %d)" % [title, on_sleeps,
				legacy_sleeps])
		_check(on_sleeps <= 6, "%s: не більше 6 снів за %d кадрів (%d)" % [title, SYNC_FRAMES, on_sleeps])
		_check(int(on.frozen) <= int(off.frozen) + 20,
				"%s: заморожено не більше, ніж без вирівнювання (+20 тіків допуску): %d проти %d" % [title, on.frozen,
				off.frozen])
		if gp == TICK_USEC:
			_check(int(legacy.frozen) > int(off.frozen),
					"%s: без тиші вирівнювання додавало завмирань (%d проти %d) — сценарій ловить хибні сни"
					% [title, legacy.frozen, off.frozen])


func _print_run(title: String, r: Dictionary) -> void:
	print("  %s, %s: зупинок хоста %d (%d тіків), гостя %d (%d тіків); снів хоста %d (%d тіків), гостя %d (%d тіків); "
			% [title, _mode(r), r.host_runs, r.host_stall_ticks, r.guest_runs, r.guest_stall_ticks, r.host_sleeps,
			r.host_sleep_ticks, r.guest_sleeps, r.guest_sleep_ticks]
			+ "середня перевага в 2-й половині (оцінка GGPO) хоста %.2f, гостя %.2f" % [r.host_est_avg, r.guest_est_avg])


func _mode(r: Dictionary) -> String:
	if not r.align:
		return "без вирівнювання"
	if r.legacy:
		return "вирівнювання без тиші після зупинки"
	return "GGPO як в оригіналі" if r.original else "з вирівнюванням"


## Гра двох ПК до SYNC_FRAMES кадрів. original — параметри FrameSync як в оригінальному GGPO (поріг 3, інтервал 240).
## loss — частка загублених пакетів ненадійного каналу.
## delay — затримка вводу; relay — мережа «реле поверх TCP» (LoopbackTransport.Link.set_relay: по порядку, без втрат,
## сплески RELAY_SPIKE_MIN_MS..MAX раз на RELAY_GAP_MIN_MS..MAX у кожен бік); legacy — FrameSync без тиші після довгої
## зупинки (як до fix/time-sync-jitter).
func _run_sync(align: bool, guest_period: int = FAST_TICK_USEC, latency_ms: float = 25.0, jitter_ms: float = 10.0,
		guest_late_usec: int = 0, original: bool = false, loss: float = 0.05, delay: int = 4, relay: bool = false,
		legacy: bool = false) -> Dictionary:
	var p := _pair(latency_ms, jitter_ms, loss, delay)
	if relay:
		(p[2] as LoopbackTransport.Link).set_relay(RELAY_GAP_MIN_MS, RELAY_GAP_MAX_MS, RELAY_SPIKE_MIN_MS,
				RELAY_SPIKE_MAX_MS)
	var peers := _make_peers(p)
	peers[1].period = guest_period
	for peer in peers:
		peer.session.started.connect(func() -> void:
			peer.source.align_enabled = align
			if legacy:
				peer.source.sync.long_stall_ticks = 0
			if original:
				peer.source.sync.min_frame_advantage = 3
				peer.source.sync.recommendation_interval = 240)
	_start_game(p)
	peers[1].next_tick = (p[2] as LoopbackTransport.Link).now_usec + guest_late_usec
	var guard := 0
	while (peers[0].hashes.size() < SYNC_FRAMES or peers[1].hashes.size() < SYNC_FRAMES) and guard < SYNC_FRAMES * 3:
		guard += 1
		_step_peers(p, peers, SYNC_FRAMES)
	var same := true
	for f: int in peers[0].hashes:
		if peers[1].hashes.has(f) and peers[1].hashes[f] != peers[0].hashes[f]:
			same = false
	var link: LoopbackTransport.Link = p[2]
	var out := {"align": align, "original": original, "legacy": legacy, "spikes": link.spikes,
			"same": same and not peers[0].source.desynced and not peers[1].source.desynced,
			"frames_ok": peers[0].hashes.size() >= SYNC_FRAMES and peers[1].hashes.size() >= SYNC_FRAMES}
	for i in 2:
		var peer: Peer = peers[i]
		var who := "host_" if i == 0 else "guest_"
		out[who + "runs"] = peer.stall_runs
		out[who + "stall_ticks"] = peer.stall_ticks
		out[who + "sleeps"] = peer.source.sync.recommendations
		out[who + "sleep_ticks"] = peer.source.total_sleep_ticks
		out[who + "est_avg"] = peer.late_est_sum / maxf(peer.late_samples, 1.0)
	# «Заморожений» час обох ПК: тіки зупинок і снів разом
	out["frozen"] = int(out.host_stall_ticks) + int(out.guest_stall_ticks) + int(out.host_sleep_ticks) \
			+ int(out.guest_sleep_ticks)
	_release(peers)
	return out


## Гість замовкає посеред гри: хост ще секунду грає/чекає без напису, далі «Чекаємо напарника», після тайм-ауту сесія
## завершується з TIMEOUT. Кожен тік повертається (нічого не висить). У нормальній грі напис не з'являється.
func _test_partner_silence() -> void:
	var p := _pair(30.0, 10.0, 0.1, 4)
	var peers := _make_peers(p)
	_start_game(p)
	var false_alarm := false
	for i in 600:
		_step_peers(p, peers, 1 << 30)
		false_alarm = false_alarm or peers[0].source.waiting_for_partner() or peers[1].source.waiting_for_partner()
	_check(not false_alarm, "30 ± 10 мс, втрата 10%: «Чекаємо напарника» не з'являється в нормальній грі")
	var host := peers[0]
	var link: LoopbackTransport.Link = p[2]
	var silent_from := link.now_usec
	var frame_at_silence := host.source.last_frame()
	var waiting_at := -1
	var ended_at := -1
	var ticks := 0
	var max_ticks := (NetSession.TIMEOUT_USEC + 2_000_000) / TICK_USEC
	while ticks < max_ticks and host.session.state != NetSession.State.ENDED:
		ticks += 1
		link.advance_usec(TICK_USEC)
		host.session.update(link.now_usec)
		if host.session.state == NetSession.State.ENDED:
			ended_at = link.now_usec - silent_from
			break
		var frame: Variant = host.source.next_frame()
		if frame != null:
			host.flow.step_frame(frame)
			host.source.on_frame_applied(host.flow)
		if waiting_at < 0 and host.source.waiting_for_partner():
			waiting_at = link.now_usec - silent_from
	print("  тиша: напис через %d мс, кінець сесії через %d мс, кадрів після тиші %d"
			% [waiting_at / 1000, ended_at / 1000, host.source.last_frame() - frame_at_silence])
	_check(host.source.last_frame() - frame_at_silence <= host.session.input_delay + 1,
			"без вводу напарника хост ступає не більше ніж затримка вводу + 1 кадр")
	_check(waiting_at >= NetSession.WAIT_NOTICE_USEC - 100_000 and waiting_at <= NetSession.WAIT_NOTICE_USEC + 200_000,
			"«Чекаємо напарника» через ≈1 с тиші (%d мс)" % (waiting_at / 1000))
	_check(host.session.end_reason == NetSession.End.TIMEOUT and ended_at >= NetSession.TIMEOUT_USEC
			and ended_at <= NetSession.TIMEOUT_USEC + 200_000,
			"сесія завершується з TIMEOUT через ≈%d с тиші (%d мс)" % [NetSession.TIMEOUT_USEC / 1_000_000, ended_at / 1000])
	_release(peers)


## Облік пакетів для HUD: втрата й повтори з номерів пакетів, звірений хеш іде слідом за кадром.
func _test_packet_stats() -> void:
	var p := _pair(20.0, 5.0, 0.1, 4)
	(p[2] as LoopbackTransport.Link).duplicate_chance = 0.1
	var peers := _make_peers(p)
	_start_game(p)
	for i in 1200:
		_step_peers(p, peers, 1 << 30)
	var lock := peers[0].source.lock
	print("  пакети: унікальних %d, втрата %.1f%%, повторів %d, звірено хеш на кадрі %d з %d"
			% [lock.packets_unique, lock.packet_loss() * 100.0, lock.packets_duplicate, lock.last_checked_frame,
			peers[0].source.last_frame()])
	_check(lock.packet_loss() > 0.05 and lock.packet_loss() < 0.15, "втрата ≈10%% (%.3f)" % lock.packet_loss())
	_check(lock.packets_duplicate > 30, "повтори помічено (%d)" % lock.packets_duplicate)
	_check(lock.last_checked_frame > peers[0].source.last_frame() - 30 and lock.last_checked_hash != 0,
			"останній звірений хеш — свіжий кадр")
	_check(lock.last_checked_hash == peers[0].hashes.get(lock.last_checked_frame, -1),
			"звірений хеш — це хеш стану на тому кадрі")
	var st := peers[0].source.stats()
	_check(int(st.ticks) == LockstepFrameSource.STATS_WINDOW_TICKS, "статистика HUD — за вікно 10 с")
	_release(peers)


## Серія втрат підряд (усі пакети в один або обидва боки) за різних затримок вводу: гра після неї йде далі, ack
## рухається, хеші однакові. Раніше вікно кадрів бралося з кінця, і при затримці ≥ 8 кадр, загублений у всіх 16 пакетах,
## що його несли, більше не відправлявся — обидва ПК чекали вічно.
func _test_loss_bursts() -> void:
	for d: int in [4, 8, 10, 15]:
		for burst: int in [16, 30, 60]:
			for both: bool in [false, true]:
				var r := _run_lock_pair(d, 2, 600, 100, burst, both)
				var dirs := "в обидва боки" if both else "в один бік"
				_check(r.frames >= 600 - burst - 2 * d - 10 and r.same and r.compared > 400 and not r.desync,
						"затримка %d, %d тіків втрат %s: гра йде далі (кадр %d), хеші однакові (%d звірено)"
						% [d, burst, dirs, r.frames, r.compared])


## Великий RTT (по 12 тіків у кожен бік) і затримка 15: непідтверджених кадрів понад 16, але найновіші кадри однаково
## йдуть у кожному другому пакеті — гра не сповільнюється до «16 кадрів за RTT».
func _test_high_rtt_throughput() -> void:
	var r := _run_lock_pair(15, 12, 900, -1, 0, false)
	_check(r.frames >= 900 - 15 - 30 and r.same and not r.desync,
			"RTT ≈ 400 мс, затримка 15: за 900 тіків %d кадрів (без зупинок понад старт)" % r.frames)


## Два Lockstep із GameFlow і сценарним вводом, пакети щотіку з затримкою latency тіків; на тіках
## [burst_at, burst_at + burst) пакети A→B (і B→A, якщо both) губляться. Повертає {frames, same, compared, desync}.
func _run_lock_pair(d: int, latency: int, ticks: int, burst_at: int, burst: int, both: bool) -> Dictionary:
	var seq := RoomSequence.build(RoomPool.new())
	var locks: Array[Lockstep] = [Lockstep.new(0, d), Lockstep.new(1, d)]
	var flows: Array[GameFlow] = [GameFlow.from_sequence(seq, 0), GameFlow.from_sequence(seq, 0)]
	var gens: Array = [ScriptedInput.new(SEED + 1), ScriptedInput.new(SEED + 2)]
	var hashes: Array[Dictionary] = [{}, {}]
	## Пакети в дорозі: [{at, to, bytes}]
	var flying: Array[Dictionary] = []
	for t in ticks:
		for i in 2:
			var l := locks[i]
			var kept: Array[Dictionary] = []
			for pk in flying:
				if int(pk.to) == i and int(pk.at) <= t:
					l.receive(pk.bytes)
				else:
					kept.append(pk)
			flying = kept
			if l.wants_local_input():
				l.push_local(gens[i].input_for(l.local_next(), flows[i].sim, i))
			var lost := burst_at >= 0 and t >= burst_at and t < burst_at + burst and (i == 0 or both)
			var bytes := l.make_input_packet()
			if not lost:
				flying.append({"at": t + latency, "to": 1 - i, "bytes": bytes})
			if l.can_advance():
				var fr := l.advance()
				flows[i].step_frame({"inputs": fr.inputs, "commands": fr.commands})
				var h := flows[i].state_hash()
				l.record_hash(int(fr.frame), h)
				hashes[i][int(fr.frame)] = h
	var same := true
	var compared := 0
	for f: int in hashes[0]:
		if hashes[1].has(f):
			compared += 1
			same = same and hashes[1][f] == hashes[0][f]
	return {"frames": mini(locks[0].current_frame, locks[1].current_frame), "same": same, "compared": compared,
			"desync": locks[0].desync_frame >= 0 or locks[1].desync_frame >= 0}


## Стійкі RTT і розкид: один-два сплески 500 мс серед звичайних замірів не підвищують автозатримку.
func _test_rtt_stats() -> void:
	var calm := PackedInt32Array([40, 42, 38, 41, 39, 40, 43, 37])
	var spiky := PackedInt32Array([40, 42, 38, 500, 39, 40, 43, 37])
	var spiky2 := PackedInt32Array([40, 520, 38, 41, 39, 500, 43, 37])
	var c := NetSession.rtt_stats(calm)
	var s1 := NetSession.rtt_stats(spiky)
	var s2 := NetSession.rtt_stats(spiky2)
	print("  RTT (медіана, розкид): спокійно %s, один сплеск %s, два сплески %s" % [c, s1, s2])
	_check(absf(s1.x - c.x) <= 1.0 and absf(s2.x - c.x) <= 2.0, "сплески 500 мс майже не зсувають медіану RTT")
	_check(s1.y <= c.y + 2.0 and s2.y <= c.y + 3.0, "сплески 500 мс майже не роздувають розкид")
	var dc := NetSession.choose_input_delay(c.x, c.y)
	_check(NetSession.choose_input_delay(s1.x, s1.y) == dc and NetSession.choose_input_delay(s2.x, s2.y) == dc,
			"автозатримка зі сплесками та сама, що без них (%d)" % dc)
	_check(NetSession.rtt_stats(PackedInt32Array()) == Vector2(-1.0, 0.0), "порожня вибірка — (−1, 0)")
	_check(NetSession.rtt_stats(PackedInt32Array([10, 30])).x == 20.0, "медіана парної вибірки — середнє двох середніх")
	# Сесія: повтор і запізнілий PONG не дають заміру
	var ends := LoopbackTransport.create_pair(SEED)
	var ses := NetSession.new(ends[0], true, GODOT, DATA)
	ses.start(0)
	ses.update(100_000)
	ses._on_pong(50)
	ses._on_pong(50)
	ses._on_pong(40)
	_check(ses.rtt_sample_count() == 1 and ses.rtt_ms == 50, "повтор і запізнілий PONG відкинуто (%d замір.)"
			% ses.rtt_sample_count())
	ses._on_pong(60)
	_check(ses.rtt_sample_count() == 2, "новіший PONG — замір")


## Облік номерів пакетів через обгортання u16 (0xffff → 0) і запізнілий пакет, старший за перший отриманий.
func _test_seq_wrap() -> void:
	var a := Lockstep.new(0, 4)
	var b := Lockstep.new(1, 4)
	var raw: Array[PackedByteArray] = []
	b._tx_seq = 0xfffd
	for i in 6:
		b.push_local({})
		raw.append(b.make_input_packet()) # номери fffd, fffe, ffff, 0, 1, 2
	# Перший прийнятий — fffe; далі ffff, 0, повтор 0, 2 (1 загублено), запізнілий fffd (до першого)
	for i: int in [1, 2, 3, 3, 5, 0]:
		a.receive(raw[i])
	print("  номери пакетів: унікальних %d, повторів %d, втрата %.3f" % [a.packets_unique, a.packets_duplicate,
			a.packet_loss()])
	_check(a.packets_unique == 5 and a.packets_duplicate == 1 and a.packets_too_old == 0,
			"обгортання 0xffff → 0: 5 унікальних, 1 повтор")
	_check(is_equal_approx(a.packet_loss(), 1.0 / 6.0), "втрата 1 з 6 (запізнілий до першого розширює облік назад)")


## Зламаний пакет, що приходить у сесію, рахується в packets_rejected (NetSession розбирає пакети сам).
func _test_rejected_counter() -> void:
	var p := _pair(10.0, 0.0, 0.0, 4)
	_start_game(p)
	var guest: NetSession = p[1]
	(guest.transport as LoopbackTransport).send(PackedByteArray([1, 2, 3]), false)
	_tick_both(p, 1, 5)
	_check((p[0] as NetSession).lockstep.packets_rejected == 1, "зламаний пакет порахований у HUD (%d)"
			% (p[0] as NetSession).lockstep.packets_rejected)


## Пауза онлайн (команда PAUSE): кадри далі йдуть з обох ПК, «Чекаємо напарника» не з'являється.
func _test_pause_no_wait_notice() -> void:
	var p := _pair(30.0, 10.0, 0.05, 4)
	var peers := _make_peers(p)
	_start_game(p)
	for i in 60:
		_step_peers(p, peers, 1 << 30)
	peers[0].source.queue_command(NetProtocol.Cmd.PAUSE)
	var waiting := false
	for i in 600:
		_step_peers(p, peers, 1 << 30)
		waiting = waiting or peers[0].source.waiting_for_partner() or peers[1].source.waiting_for_partner()
	_check(peers[0].flow.paused and peers[1].flow.paused, "пауза застосована на обох ПК")
	_check(not waiting, "5 с паузи: «Чекаємо напарника» не з'являється")
	_release(peers)


## Натискання між кадрами вводу: InputLatch сам по собі і в LockstepFrameSource під час сну вирівнювання.
func _test_input_latch() -> void:
	var latch := InputLatch.new()
	var none := NetProtocol.quantize_input(Sim.EMPTY_INPUT)
	var tap := none.duplicate()
	tap.jump = true
	tap.move_x = 1.0
	latch.hold(none)
	latch.hold(tap)
	latch.hold(none)
	var out := latch.take(none)
	_check(bool(out.jump) and float(out.move_x) == 0.0, "тап між зразками — кнопка натиснута, осі — поточні")
	_check(not bool(latch.take(none).jump), "після зразка накопичене скинуто")
	var held := latch.take(tap)
	_check(bool(held.jump) and float(held.move_x) == 1.0, "натиснута на самому зразку — натиснута")
	latch.hold(tap)
	latch.clear()
	_check(not bool(latch.take(none).jump), "clear скидає накопичене")
	# У джерелі кадрів: тап на одному тіку посеред сну потрапляє в наступний кадр вводу
	var p := _pair(10.0, 0.0, 0.0, 4)
	var peers := _make_peers(p)
	_start_game(p)
	for i in 30:
		_step_peers(p, peers, 1 << 30)
	var host := peers[0]
	var tap_now := [false]
	host.source.input_provider = func() -> Dictionary:
		var inp := NetProtocol.quantize_input(Sim.EMPTY_INPUT)
		inp.jump = tap_now[0]
		return inp
	host.source.align_enabled = false
	host.source.sleep_left = 6
	var link: LoopbackTransport.Link = p[2]
	var pushed: Array[int] = []
	for tick in 8:
		link.advance_usec(TICK_USEC)
		host.session.update(link.now_usec)
		tap_now[0] = tick == 2
		var before := host.source.lock.local_next()
		host.source.next_frame()
		if host.source.lock.local_next() > before:
			pushed.append(before)
	var jumped := false
	for f in pushed:
		if f > pushed[0]:
			jumped = jumped or bool((host.source.lock._local[f] as Dictionary).input.jump)
	_check(pushed.size() >= 2 and jumped, "тап посеред сну потрапив у наступний кадр вводу (кадри %s)" % str(pushed))
	_release(peers)


# --- Допоміжне ---

## Пара сесій: [host, guest, link], стартували в момент 0.
func _pair(latency_ms: float, jitter_ms: float, loss: float, delay: int) -> Array:
	var ends := LoopbackTransport.create_pair(SEED, latency_ms, jitter_ms, loss)
	var host := NetSession.new(ends[0], true, GODOT, DATA, 0, delay)
	var guest := NetSession.new(ends[1], false, GODOT, DATA, 0, delay)
	var link := ends[0].link()
	host.start(link.now_usec)
	guest.start(link.now_usec)
	return [host, guest, link]


## Обидві сесії ticks тіків по period_ticks × 16,67 мс (лише update, без гри).
func _tick_both(p: Array, period_ticks: int, ticks: int) -> void:
	var link: LoopbackTransport.Link = p[2]
	for i in ticks:
		link.advance_usec(TICK_USEC * period_ticks)
		(p[0] as NetSession).update(link.now_usec)
		(p[1] as NetSession).update(link.now_usec)


## Рукостискання й ролі (хост важкий, гість легкий) до PLAYING.
func _start_game(p: Array) -> void:
	var host: NetSession = p[0]
	var guest: NetSession = p[1]
	var t := 0
	while host.state != NetSession.State.ROLES or guest.state != NetSession.State.ROLES:
		_tick_both(p, 1, 1)
		t += 1
		assert(t < 300)
	host.confirm_role()
	guest.confirm_role()
	while not (host.is_playing() and guest.is_playing()):
		_tick_both(p, 1, 1)
		t += 1
		assert(t < 600)


## Два ПК поверх пари: на started — GameFlow і LockstepFrameSource зі сценарним вводом.
func _make_peers(p: Array) -> Array[Peer]:
	var seq := RoomSequence.build(RoomPool.new())
	var peers: Array[Peer] = []
	for i in 2:
		var peer := Peer.new()
		peer.session = p[i]
		peer.gen = ScriptedInput.new(SEED + i)
		peers.append(peer)
		peer.session.started.connect(func() -> void:
			peer.flow = GameFlow.from_sequence(seq, peer.session.room_index)
			var provider := func() -> Dictionary:
				return peer.gen.input_for(peer.source.lock.local_next(), peer.flow.sim, peer.session.local_role)
			peer.source = LockstepFrameSource.new(peer.session, provider))
	return peers


## Один тік того ПК, чий тік настає раніше (кожен зі своїм періодом). frames — довжина гри для «другої половини».
func _step_peers(p: Array, peers: Array[Peer], frames: int) -> void:
	var link: LoopbackTransport.Link = p[2]
	var peer: Peer = peers[0] if peers[0].next_tick <= peers[1].next_tick else peers[1]
	var t := maxi(peer.next_tick, link.now_usec)
	link.set_time_usec(t)
	peer.next_tick = t + peer.period
	peer.session.update(link.now_usec)
	if not peer.session.is_playing():
		return
	peer.ticks += 1
	var frame: Variant = peer.source.next_frame()
	if peer.source.last_frame() > frames / 2:
		peer.late_samples += 1.0
		peer.late_est_sum += (peer.source.sync.remote_average() - peer.source.sync.local_average()) * 0.5
	if frame == null:
		if peer.source.stall_ticks == 1:
			peer.stall_runs += 1
		if peer.source.stall_ticks > 0:
			peer.stall_ticks += 1
		return
	peer.flow.step_frame(frame)
	peer.source.on_frame_applied(peer.flow)
	peer.hashes[peer.source.last_frame()] = peer.flow.state_hash()


## Розриває цикли peer → session → сигнал started → лямбда → peer (інакше витік об'єктів на виході).
func _release(peers: Array[Peer]) -> void:
	for peer in peers:
		peer.source = null
		peer.session = null
