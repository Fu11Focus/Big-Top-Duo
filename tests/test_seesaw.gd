extends SceneTree
## Підкидна дошка (teeterboard): перекидання, вага, таймінг, розгойдування, кімната-урок.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false}
const JUMP := {"move_x": 0.0, "move_y": 0.0, "jump": true, "bump": false, "action": false}
const LEFT := 0
const RIGHT := 1
const RB := preload("res://tests/room_bypass.gd")

var failures := 0


func _init() -> void:
	_test_parse()
	_test_flip()
	_test_low_edge_does_nothing()
	_test_flip_alone()
	_test_weight()
	_test_timing_window()
	_test_timing_heavy()
	_test_window_width()
	_test_cue_window()
	_test_cue_held_jump()
	_test_cue_faller_holds_jump()
	_test_cue_not_while_aiming()
	_test_cue_props()
	_test_cue_loaded_low_edge()
	_test_no_bonus_after_apex()
	_test_miss_event()
	_test_pumping()
	_test_ratchet_miss()
	_test_ratchet_reset()
	_test_duo_chain()
	_test_room_solvable()
	_test_room_imperfect()
	_test_room_needs_rhythm()
	_test_room_no_bypass()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Рівна підлога, дошка в колонках 6..10 (опора 8), високо стеля.
func _board_level() -> Sim:
	return Sim.new(LevelData.parse([
		"########################",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#.1...SSSSS.....2......#",
		"########################",
	]))


# --- Тести ---------------------------------------------------------------

func _test_parse() -> void:
	var w := _board_level()
	var lvl := w.level
	_check(lvl.seesaws.size() == 1, "одна дошка")
	var s: Dictionary = lvl.seesaws[0]
	_check(s.row == 13 and s.x0 == 6 and s.len == 5 and s.pivot == 8, "дошка: рядок 13, колонки 6..10, опора 8")
	_check(lvl.solid_at(8, 13) and not lvl.solid_at(6, 13) and not lvl.solid_at(10, 13),
			"опора тверда, краї — повітря")
	_check(w.seesaw_down == [0], "на старті лівий край унизу")
	_check(w.seesaw_edge_top(0, LEFT) == 14 * T and w.seesaw_edge_top(0, RIGHT) == 14 * T - Sim.SEESAW_RAISE,
			"нижній край на рівні підлоги, піднятий на тайл вище")
	_check(Rooms.load_room(0).seesaws.size() == 1, "у кімнаті-уроці є дошка")


func _test_flip() -> void:
	# Важкий на нижньому (лівому) краю, легкий падає на піднятий (правий)
	var w := _board_level()
	var heavy := w.players[0]
	var light := w.players[1]
	_stand_on(w, heavy, LEFT)
	_check(heavy.on_ground and absf(heavy.bottom() - w.seesaw_low_top(0)) < 0.01, "важкий стоїть на нижньому краю")
	_drop_onto(w, light, RIGHT, 3 * T)
	var e := _run_until_seesaw(w, 60)
	_check(not e.is_empty() and e.id == light.id and e.target == heavy.id, "легкий упав на піднятий край — дошку перекинуло")
	_check(w.seesaw_down[0] == RIGHT, "тепер унизу правий край")
	_check(light.on_ground and absf(light.bottom() - w.seesaw_low_top(0)) < 0.01, "той, хто впав, стоїть на нижньому краю")
	_check(heavy.vy < 0.0 and not heavy.on_ground and not heavy.launched, "важкого підкинуло звичайним польотом")
	_check(not e.timed, "без стрибка — без бонусу ритму")
	var expect := 3 * T * Sim.SEESAW_GAIN * 1.0 / 2.0
	_check(absf(e.rise - expect) < 0.5, "висота підкидання = падіння × підсилення × вага (%.1f, чекали %.1f)" % [e.rise, expect])
	var peak := _peak_after(w, heavy, 90)
	var measured := w.seesaw_low_top(0) - Sim.SEESAW_RAISE - peak
	_check(absf(measured - e.rise) < 3.0, "важкий злітає на обіцяну висоту над краєм (%.1f з %.1f)" % [measured, e.rise])
	# Важкий падає назад на свій край (тепер піднятий) — дошка перекидається назад
	var back := _run_until_seesaw(w, 120)
	_check(not back.is_empty() and back.id == heavy.id and back.target == light.id and w.seesaw_down[0] == LEFT,
			"важкий упав назад — підкинуло легкого")


func _test_low_edge_does_nothing() -> void:
	var w := _board_level()
	var heavy := w.players[0]
	var light := w.players[1]
	heavy.x = 2 * T
	_settle(w)
	_drop_onto(w, light, LEFT, 3 * T)
	var flipped := false
	for i in 60:
		w.step([IDLE, IDLE])
		flipped = flipped or w.events.any(func(ev): return ev.type == "seesaw")
	_check(not flipped and w.seesaw_down[0] == LEFT, "падіння на нижній край нічого не перекидає")
	_check(light.on_ground and absf(light.bottom() - w.seesaw_low_top(0)) < 0.01, "легкий просто стоїть на нижньому краю")
	# Невисоке падіння на піднятий — просто стаєш
	w = _board_level()
	light = w.players[1]
	_drop_onto(w, light, RIGHT, Sim.SEESAW_MIN_DROP - 3.0)
	flipped = false
	for i in 30:
		w.step([IDLE, IDLE])
		flipped = flipped or w.events.any(func(ev): return ev.type == "seesaw")
	_check(not flipped and light.on_ground and absf(light.bottom() - w.seesaw_edge_top(0, RIGHT)) < 0.01,
			"з малої висоти стаєш на піднятий край, не перекидаючи")
	# Знизу крізь піднятий край проходиш
	w = _board_level()
	light = w.players[1]
	_settle(w)
	var x_from := light.x
	for i in 90:
		w.step([IDLE, {"move_x": -1.0, "move_y": 0.0, "jump": false, "bump": false, "action": false}])
		if light.x < 9 * T:
			break
	_check(light.x < x_from - 4 * T, "під піднятим краєм можна пройти (x %.0f → %.0f)" % [x_from, light.x])


func _test_flip_alone() -> void:
	var w := _board_level()
	var light := w.players[1]
	w.players[0].x = 2 * T
	_drop_onto(w, light, RIGHT, 3 * T)
	var e := _run_until_seesaw(w, 60)
	_check(not e.is_empty() and e.target == -1 and w.seesaw_down[0] == RIGHT, "без напарника дошка просто перекидається")


func _test_weight() -> void:
	var drop := 4.0 * T
	# Важкий падає — легкого підкидає
	var w := _board_level()
	_stand_on(w, w.players[1], LEFT)
	_drop_onto(w, w.players[0], RIGHT, drop)
	var light_rise: float = _run_until_seesaw(w, 60).rise
	var light_peak := w.seesaw_edge_top(0, LEFT) - _peak_after(w, w.players[1], 120)
	# Легкий падає — важкого підкидає
	w = _board_level()
	_stand_on(w, w.players[0], LEFT)
	_drop_onto(w, w.players[1], RIGHT, drop)
	var heavy_rise: float = _run_until_seesaw(w, 60).rise
	var heavy_peak := w.seesaw_edge_top(0, LEFT) - _peak_after(w, w.players[0], 120)
	_check(light_rise > heavy_rise * 3.5 and light_peak > heavy_peak * 3.0,
			"важкий підкидає легкого вчетверо вище, ніж легкий важкого (%.1f проти %.1f тайла)" % [
			light_peak / T, heavy_peak / T])


## Таймінг: натиск стрибка за ≤ SEESAW_TIMING_EARLY кроків до поштовху або ≤ SEESAW_TIMING_LATE після.
func _test_timing_window() -> void:
	var land_tick := _flip_tick()
	_check(land_tick > 0, "поштовх стається на кроці %d" % land_tick)
	var base: float = _timed_rise(-1000).peak # не тиснув зовсім
	var results := {}
	# ±10 кроків — усередині ширшого вікна (плейтест 1), ±13 — уже ні
	for offset in [-13, -12, -Sim.SEESAW_TIMING_EARLY - 1, -Sim.SEESAW_TIMING_EARLY, -10, -3, 0, 1, 3, 10,
			Sim.SEESAW_TIMING_LATE, Sim.SEESAW_TIMING_LATE + 1, 12, 13]:
		results[offset] = _timed_rise(land_tick + offset)
	for offset in results:
		var r: Dictionary = results[offset]
		var inside: bool = offset >= -Sim.SEESAW_TIMING_EARLY and offset <= Sim.SEESAW_TIMING_LATE
		if inside:
			_check(r.timed and absf(r.peak - (base + Sim.SEESAW_TIMING_BONUS)) < 4.0,
					"стрибок за %+d кроків від поштовху — вчасно: +%.1f тайла (летить на %.1f)" % [
					offset, (r.peak - base) / T, r.peak / T])
		else:
			_check(not r.timed and r.peak < base + 4.0,
					"стрибок за %+d кроків — поза вікном, без бонусу (летить на %.1f, без бонусу %.1f)" % [
					offset, r.peak / T, base / T])


## Важкий теж ловить ритм у тому самому вікні (його кроки руху йдуть раніше за легкого).
func _test_timing_heavy() -> void:
	var land_tick := _flip_tick(Sim.HEAVY)
	var base: float = _timed_rise(-1000, Sim.HEAVY).peak
	for offset in [-Sim.SEESAW_TIMING_EARLY, 0, Sim.SEESAW_TIMING_LATE]:
		var r := _timed_rise(land_tick + offset, Sim.HEAVY)
		_check(r.timed and r.peak > base + Sim.SEESAW_TIMING_BONUS - 4.0,
				"важкий стрибнув за %+d кроків — вчасно (%.1f → %.1f тайла)" % [offset, base / T, r.peak / T])
	var late := _timed_rise(land_tick + Sim.SEESAW_TIMING_LATE + 1, Sim.HEAVY)
	_check(not late.timed, "важкий запізнився — без бонусу")


## Ширина вікна (плейтест 1): ≈0.18 с в обидва боки — 11 кроків, а не 6.
func _test_window_width() -> void:
	_check(Sim.SEESAW_TIMING_EARLY >= 10 and Sim.SEESAW_TIMING_EARLY < 13,
			"вікно «до» — %d кроків (≈%.2f с)" % [Sim.SEESAW_TIMING_EARLY, Sim.SEESAW_TIMING_EARLY * Sim.STEP])
	_check(Sim.SEESAW_TIMING_LATE >= 10 and Sim.SEESAW_TIMING_LATE < 13,
			"вікно «після» — %d кроків (≈%.2f с)" % [Sim.SEESAW_TIMING_LATE, Sim.SEESAW_TIMING_LATE * Sim.STEP])


## Підказка «зараз!»: прапорець вікна збігається з кроками, у які стрибок справді зараховується
## (вікно «до», поштовх, вікно «після» — суцільно), а світіння наростає заздалегідь.
func _test_cue_window() -> void:
	var w := _timing_setup()
	var light := w.players[Sim.LIGHT]
	var flip := -1
	var window: Array[bool] = []
	var cue: Array[float] = []
	var edge_ok := true
	for i in 80:
		w.step([IDLE, IDLE])
		if flip == -1 and w.events.any(func(e): return e.type == "seesaw"):
			flip = i
		window.append(w.seesaw_window[light.id])
		cue.append(w.seesaw_cue[light.id])
		if flip == -1 and w.seesaw_cue_edge[light.id] != LEFT: # дошка 0, лівий край
			edge_ok = false
	_check(flip > Sim.SEESAW_TIMING_EARLY + 2, "поштовх на кроці %d" % flip)
	_check(edge_ok, "до поштовху підказка знає край під легким (лівий)")
	# Стан після кроку i — натиск у кроці i + 1: зарахується, якщо flip - (i + 1) ≤ EARLY і
	# (i + 1) - flip ≤ LATE (легкий ще летить угору — підкидання на ≈7 тайлів)
	var first := flip - Sim.SEESAW_TIMING_EARLY - 1
	var last := flip + Sim.SEESAW_TIMING_LATE - 1
	var match_ok := true
	for i in window.size():
		if window[i] != (i >= first and i <= last):
			match_ok = false
			print("    крок %d: вікно %s, очікували %s" % [i, window[i], not window[i]])
	_check(match_ok, "прапорець вікна відкритий рівно з кроку %d по %d (поштовх %d)" % [first, last, flip])
	# Світіння наростає до відкриття вікна
	var rising := true
	for i in range(1, first + 1):
		if cue[i] + 0.0001 < cue[i - 1]:
			rising = false
	_check(rising and cue[first - 1] > 0.5 and cue[first - 1] < 1.0 and cue[first] == 1.0,
			"підказка наростає заздалегідь (за крок до вікна %.2f, у вікні 1)" % cue[first - 1])
	_check(cue[last + 1] == 0.0 and not window[last + 1], "після вікна підказка гасне")


## Стоїть на нижньому краю й тримає стрибок увесь час — це не ритм: треба натиснути в вікні.
func _test_cue_held_jump() -> void:
	var w := _timing_setup()
	var light := w.players[Sim.LIGHT]
	var timed := false
	var launched := false
	for i in 120:
		w.step([IDLE, JUMP])
		for e in w.events:
			if e.type == "seesaw" and e.target == light.id:
				launched = true
				timed = timed or e.timed
			if e.type == "seesaw_timed":
				timed = true
	_check(launched and not timed, "утримання стрибка без натиску в вікні ритм не ловить")


## Легкий падає на піднятий край, тримаючи стрибок (зависає у верхній точці): прогноз підказки
## враховує зависання, і прапорець вікна важкого збігається з кроками, у які стрибок справді зараховується.
func _test_cue_faller_holds_jump() -> void:
	# Невисокий підскок над піднятим краєм: легкий ще летить угору, коли до падіння лишається менше
	# за вікно «до», тож зависання у верхній точці (утриманий стрибок) зсуває поштовх на 2 кроки.
	# Зависання є лише на підйомі (на спуску діє fall_mult), тому високі падіння цього не помічають
	var make := func() -> Sim:
		var w := _board_level()
		_stand_on(w, w.players[Sim.HEAVY], LEFT)
		var light := w.players[Sim.LIGHT]
		_drop_onto(w, light, RIGHT, 6.0)
		light.vy = -150.0
		light.coyote = 0.0
		light.prev_jump = true # стрибок утримано ще до початку сценарію
		return w
	var r := _cue_vs_real(make, Sim.HEAVY, [IDLE, JUMP])
	_check(r.flip > 0 and r.mismatch.is_empty() and r.lit > 0,
			"легкий падає з утриманим стрибком: вікно важкого (%d кроків) = справжні вчасні натиски%s" % [
			r.lit, "" if r.mismatch.is_empty() else ", розбіжність на кроках %s" % str(r.mismatch)])


## Поки герой цілиться (батогом чи кидком), натиск стрибка не спрацює — підказка не горить.
func _test_cue_not_while_aiming() -> void:
	# Легкий на нижньому краю тримає Y (приціл батога), важкий падає на піднятий
	var w := _timing_setup()
	var light := w.players[Sim.LIGHT]
	var aim := IDLE.duplicate()
	aim.ability = true
	var lit := false
	var aimed := true
	var flip := -1
	for i in 60:
		w.step([IDLE, aim])
		aimed = aimed and light.whip_aiming
		if flip == -1 and w.events.any(func(e): return e.type == "seesaw"):
			flip = i
		lit = lit or w.seesaw_window[light.id] or w.seesaw_cue[light.id] > 0.0
	_check(flip > 0 and aimed and not lit, "легкий цілиться батогом — підказки немає (поштовх на кроці %d)" % flip)
	# Важкий цілиться кидком (стан прицілу ставимо напряму: на дошці немає зони кидка)
	w = _timing_setup(Sim.HEAVY)
	var heavy := w.players[Sim.HEAVY]
	heavy.aiming = true
	lit = false
	for i in 60:
		w.step([IDLE, IDLE])
		lit = lit or w.seesaw_window[heavy.id] or w.seesaw_cue[heavy.id] > 0.0
	_check(heavy.aiming and not lit, "важкий цілиться кидком — підказки немає")


## Гиря й ящик, що падають на піднятий край, теж запалюють підказку — і вікно точне.
func _test_cue_props() -> void:
	for kind in ["гиря", "ящик"]:
		var make := func() -> Sim:
			var w := _props_level()
			_stand_on(w, w.players[Sim.LIGHT], LEFT)
			var prop: Sim.Body = w.bell if kind == "гиря" else w.crates[0]
			var span := w.seesaw_edge_span(0, RIGHT)
			prop.x = (span.x + span.y) / 2 - prop.w / 2
			prop.y = w.seesaw_edge_top(0, RIGHT) - prop.h - 4.0 * T
			prop.prev_x = prop.x
			prop.prev_y = prop.y
			prop.vx = 0.0
			prop.vy = 0.0
			prop.on_ground = false
			prop.air_top_y = prop.y
			return w
		var r := _cue_vs_real(make, Sim.LIGHT, [IDLE, IDLE])
		_check(r.flip > 0 and r.lit > 0 and r.mismatch.is_empty(),
				"%s падає на піднятий край: вікно легкого (%d кроків) = справжні вчасні натиски%s" % [
				kind, r.lit, "" if r.mismatch.is_empty() else ", розбіжність %s" % str(r.mismatch)])


## Вантаж на нижньому краю тримає дошку: край під героєм не підсвічується (seesaw_cue_edge = -1).
func _test_cue_loaded_low_edge() -> void:
	var w := _props_level()
	var light := w.players[Sim.LIGHT]
	var span := w.seesaw_edge_span(0, LEFT)
	w.bell.x = span.x
	w.bell.y = w.seesaw_edge_top(0, LEFT) - w.bell.h
	w.bell.prev_x = w.bell.x
	w.bell.prev_y = w.bell.y
	light.x = span.y - light.w
	light.y = w.seesaw_edge_top(0, LEFT) - light.h
	light.vy = 0.0
	light.air_top_y = light.y
	_settle(w)
	_drop_onto(w, w.players[Sim.HEAVY], RIGHT, 4.0 * T)
	var edge_ok := true
	var lit := false
	var flipped := false
	for i in 60:
		w.step([IDLE, IDLE])
		flipped = flipped or w.events.any(func(e): return e.type == "seesaw")
		edge_ok = edge_ok and w.seesaw_cue_edge[light.id] == -1
		lit = lit or w.seesaw_cue[light.id] > 0.0
	_check(light.on_ground and not flipped and edge_ok and not lit,
			"гиря на нижньому краю: дошка не перекидається, seesaw_cue_edge = -1, підказки немає")


## Низьке підкидання: важкий досягає верхньої точки й приземляється ще до кінця вікна «після».
## Новий підйом (звичайний стрибок) у межах SEESAW_TIMING_LATE бонусу вже не дає: вікно закрилося
## на верхній точці.
func _test_no_bonus_after_apex() -> void:
	var w := _board_level()
	var heavy := w.players[Sim.HEAVY]
	_stand_on(w, heavy, LEFT)
	_drop_onto(w, w.players[Sim.LIGHT], RIGHT, Sim.SEESAW_MIN_DROP + 1.0)
	var launch := -1
	var press := -1
	var timed := false
	var missed := false
	for i in 80:
		var jump := launch != -1 and press == -1 and heavy.on_ground \
				and w.tick - launch < Sim.SEESAW_TIMING_LATE
		if jump:
			press = w.tick
		w.step([JUMP if jump else IDLE, IDLE])
		for e in w.events:
			if e.type == "seesaw" and e.target == heavy.id and launch == -1:
				launch = w.tick - 1
			if e.type == "seesaw_timed" or (e.type == "seesaw" and e.timed):
				timed = true
			if e.type == "seesaw_miss" and e.id == heavy.id:
				missed = true
	_check(launch != -1 and press != -1 and press - launch < Sim.SEESAW_TIMING_LATE,
			"важкого підкинуло низько й він приземлився до кінця вікна (поштовх %d, стрибок %d)" % [launch, press])
	_check(missed and not timed, "стрибок після верхньої точки в межах вікна — без бонусу, промах зараховано")


## Промах: вікно «після» закрилося без стрибка — подія seesaw_miss з краєм дошки; влучання — без неї.
func _test_miss_event() -> void:
	var w := _timing_setup()
	var flip := -1
	var miss := {}
	var miss_tick := -1
	for i in 80:
		w.step([IDLE, IDLE])
		for e in w.events:
			if e.type == "seesaw" and flip == -1:
				flip = i
			if e.type == "seesaw_miss" and miss_tick == -1:
				miss = e
				miss_tick = i
	_check(miss_tick == flip + Sim.SEESAW_TIMING_LATE and miss.get("id", -1) == Sim.LIGHT \
			and miss.get("board", -1) == 0 and miss.get("side", -1) == LEFT,
			"не стрибнув — промах на кроці %d (поштовх %d), край %s" % [miss_tick, flip, str(miss)])
	# Влучив стрибком «після» — промаху немає, а спалах знає край
	w = _timing_setup()
	var hit := {}
	var missed := false
	for i in 80:
		w.step([IDLE, JUMP if i == flip + 3 else IDLE])
		for e in w.events:
			if e.type == "seesaw_timed":
				hit = e
			if e.type == "seesaw_miss":
				missed = true
	_check(not missed and hit.get("board", -1) == 0 and hit.get("side", -1) == LEFT,
			"влучив у ритм — без промаху, спалах на лівому краю (%s)" % str(hit))


## Розгойдування: обидва ловлять ритм — кожне вдале підкидання вище за попереднє щонайменше на крок
## храповика (легкий ≈1.2 тайла, важкий ≈0.6), без згасання аж до стелі; ніхто — згасає.
func _test_pumping() -> void:
	for timed in [true, false]:
		var w := _board_level()
		_stand_on(w, w.players[0], LEFT)
		_drop_onto(w, w.players[1], RIGHT, 40.0) # як після стрибка з підлоги на піднятий край
		var rises := _pump(w, [timed, timed], 9000, 34)
		var light: Array = rises.filter(func(r): return r.target == Sim.LIGHT).map(func(r): return r.rise / T)
		var heavy: Array = rises.filter(func(r): return r.target == Sim.HEAVY).map(func(r): return r.rise / T)
		print("    розгойдування %s: легкий %s, важкий %s (тайлів)" % [
				"з ритмом" if timed else "без ритму", str(_tiles(light)), str(_tiles(heavy))])
		if not timed:
			_check(light.size() >= 2 and light[-1] < light[0], "без ритму розгойдування згасає")
			_check(light.max() < 4.0, "без ритму легкий не злітає й на 4 тайли")
			continue
		var light_d := _deltas(light)
		var heavy_d := _deltas(heavy)
		print("    приріст з ритмом: легкий %s, важкий %s" % [str(_tiles(light_d)), str(_tiles(heavy_d))])
		_check(_ratchets(light, Sim.SEESAW_TIMED_STEP / T, Sim.SEESAW_MAX_RISE / T),
				"з ритмом кожне підкидання легкого вище щонайменше на %.1f тайла, аж до стелі %.0f" % [
				Sim.SEESAW_TIMED_STEP / T, Sim.SEESAW_MAX_RISE / T])
		_check(_ratchets(heavy, Sim.SEESAW_TIMED_STEP_HEAVY / T, Sim.SEESAW_MAX_RISE_HEAVY / T),
				"з ритмом кожне підкидання важкого вище щонайменше на %.1f тайла, аж до стелі %.0f" % [
				Sim.SEESAW_TIMED_STEP_HEAVY / T, Sim.SEESAW_MAX_RISE_HEAVY / T])
		# Перші вдалі підкидання — дорога до зірки: кожне вище на 1.1–1.5 тайла, важкий скромніше
		_check(light_d.slice(0, 3).all(func(d): return d >= 1.1 and d <= 1.5),
				"кожне з перших вдалих підкидань легкого вище за попереднє на 1.1–1.5 тайла")
		_check(heavy_d.slice(0, 3).all(func(d): return d >= 0.55 and d < 1.0),
				"важкий росте скромніше: +0.6–1 тайл за вдале підкидання")
		_check(absf(light.max() - Sim.SEESAW_MAX_RISE / T) < 0.01 and absf(heavy.max() - Sim.SEESAW_MAX_RISE_HEAVY / T) < 0.01,
				"зрештою обидва впираються у свої стелі (%.0f і %.0f тайлів)" % [
				Sim.SEESAW_MAX_RISE / T, Sim.SEESAW_MAX_RISE_HEAVY / T])
	# Швидкість на стелі менша за тайл на крок — крізь тайли не проскакує
	for body in [Sim.LIGHT, Sim.HEAVY]:
		var cap: float = Sim.SEESAW_MAX_RISE if body == Sim.LIGHT else Sim.SEESAW_MAX_RISE_HEAVY
		var v := sqrt(2.0 * float(Sim.BODIES[body].gravity) * cap)
		_check(v * Sim.STEP < T, "на стелі %s летить %.1f од./крок (< тайла)" % [
				"легкого" if body == Sim.LIGHT else "важкого", v * Sim.STEP])


## Чи кожне значення вище за попереднє щонайменше на step (або вже на стелі cap) і стелю досягнуто.
func _ratchets(values: Array, step: float, cap: float) -> bool:
	if values.size() < 3:
		return false
	for k in range(1, values.size()):
		var at_cap := absf(values[k] - cap) < 0.01
		if not at_cap and values[k] - values[k - 1] < step - 0.01:
			return false
	return true


## Промах і пам'ять: вдалі підкидання, потім один цикл без ритму в обох (висота падає до формули),
## потім знову ритм — росте від меншої висоти, не з нуля й не з колишньої вершини.
func _test_ratchet_miss() -> void:
	var step := Sim.SEESAW_TIMED_STEP / T
	var perfect := _light_rises([true, true])
	var miss := _light_rises([[true, true, true, true, false, true], [true, true, true, true, false, true]])
	print("    легкий з ритмом: %s; обидва промахнулися на 5-му циклі: %s (тайлів)" % [
			str(_tiles(perfect)), str(_tiles(miss))])
	_check(miss.size() >= 7 and miss[4] < miss[3], "промах: підкидання нижче за попереднє (%.1f після %.1f)" % [
			miss[4], miss[3]])
	_check(miss[4] > 3.0, "але не з нуля: дошка ще розгойдана (%.1f тайла)" % miss[4])
	_check(miss[5] >= miss[4] + step - 0.01 and miss[6] >= miss[5] + step - 0.01,
			"після промаху ритм знову піднімає щонайменше на крок від меншої висоти")
	_check(miss[6] < perfect[6] - 1.0, "промах коштує висоти й надалі (%.1f проти %.1f)" % [miss[6], perfect[6]])
	# Промахнувся лише легкий: розгойдування важкого тримає висоту, але без кроку храповика
	var light_miss := _light_rises([true, [true, true, true, true, false, true]])
	print("    промахнувся лише легкий на 5-му: %s" % str(_tiles(light_miss)))
	_check(light_miss[4] < light_miss[3] + step - 0.2 and light_miss[4] < perfect[4] - 0.5,
			"промах лише легкого: без кроку храповика (%.1f проти %.1f з ритмом)" % [light_miss[4], perfect[4]])


## Висоти підкидань легкого (тайли) у стандартному розгойдуванні на тестовій дошці.
func _light_rises(rhythm: Array) -> Array:
	var w := _board_level()
	_stand_on(w, w.players[0], LEFT)
	_drop_onto(w, w.players[1], RIGHT, 40.0)
	var rises := _pump(w, rhythm, 6000, 16)
	return rises.filter(func(r): return r.target == Sim.LIGHT).map(func(r): return r.rise / T)


## Справжній дует: висота росте лише коли обидва ловлять ритм поспіль. Проспав хоч один (цей
## герой або напарник у попередньому підкиданні) — згасання; обидва знову в ритмі — ріст від меншої висоти.
func _test_duo_chain() -> void:
	var step := Sim.SEESAW_TIMED_STEP / T
	var both := _light_rises([true, true])
	var none := _light_rises([false, false])
	for c in [["лише легкий", [false, true]], ["лише важкий", [true, false]]]:
		var light := _light_rises(c[1])
		var heavy := _heavy_rises(c[1])
		print("    ритм — %s: легкий %s, важкий %s (тайлів)" % [c[0], str(_tiles(light)), str(_tiles(heavy))])
		# Після старту (перше підкидання кожного) — лише спадає
		var grows := false
		for k in range(2, light.size()):
			grows = grows or light[k] > light[k - 1] + 0.01
		for k in range(2, heavy.size()):
			grows = grows or heavy[k] > heavy[k - 1] + 0.01
		_check(light.size() >= 3 and not grows and light[-1] < light[1],
				"ритм ловить %s — розгойдування згасає" % c[0])
		_check(light.max() < both[3], "%s: легкий не вище за %.1f тайла (дует на 4-му циклі вже %.1f)" % [
				c[0], light.max(), both[3]])
	# Промах важкого в середині ланцюжка (4-те підкидання): легкий у тому самому циклі спадає,
	# далі — знову ріст (у циклі першим підкидає важкого, потім легкого)
	var hm := _light_rises([[true, true, true, false, true], true])
	print("    важкий промахнувся на 4-му підкиданні: легкий %s" % str(_tiles(hm)))
	_check(hm.size() >= 7 and hm[3] < hm[2], "промах напарника: легкий цей цикл спадає (%.1f після %.1f)" % [
			hm[3], hm[2]])
	_check(hm[4] >= hm[3] + step - 0.01 and hm[5] >= hm[4] + step - 0.01 and hm[5] < both[5] - 0.5,
			"обидва знову в ритмі — ріст відновився щонайменше на крок, але з нижчої висоти")
	# Промах легкого: і важкий наступного циклу спадає, потім знову росте
	var lm_heavy := _heavy_rises([true, [true, true, true, false, true]])
	print("    легкий промахнувся на 4-му: важкий %s" % str(_tiles(lm_heavy)))
	_check(lm_heavy.size() >= 7 and lm_heavy[4] < lm_heavy[3] \
			and lm_heavy[5] >= lm_heavy[4] + Sim.SEESAW_TIMED_STEP_HEAVY / T - 0.01,
			"промах легкого: важкий наступного циклу спадає, потім знову росте")
	_check(none.size() >= 3 and none[-1] < none[0], "обидва без ритму — згасання (%s)" % str(_tiles(none)))


## Висоти підкидань важкого (тайли) у стандартному розгойдуванні на тестовій дошці.
func _heavy_rises(rhythm: Array) -> Array:
	var w := _board_level()
	_stand_on(w, w.players[0], LEFT)
	_drop_onto(w, w.players[1], RIGHT, 40.0)
	var rises := _pump(w, rhythm, 6000, 16)
	return rises.filter(func(r): return r.target == Sim.HEAVY).map(func(r): return r.rise / T)


## Пам'ять храповика скидається, коли герой зійшов з дошки (приземлився деінде).
func _test_ratchet_reset() -> void:
	var w := _board_level()
	var light := w.players[1]
	_stand_on(w, w.players[0], LEFT)
	_drop_onto(w, light, RIGHT, 40.0)
	_pump(w, [true, true], 3000, 6)
	_check(light.seesaw_memory > 3.0 * T, "після розгойдування легкий пам'ятає висоту (%.1f тайла)" % (
			light.seesaw_memory / T))
	# Летить угору з дошки — рулить праворуч і приземляється на підлогу
	var landed := false
	for i in 400:
		w.step([IDLE, {"move_x": 1.0, "move_y": 0.0, "jump": false, "bump": false, "action": false}])
		if light.on_ground and light.x > 12 * T:
			landed = true
			break
	_check(landed and light.seesaw_memory == 0.0, "приземлився на підлогу — пам'ять скинуто")
	# Навіть простий підскок на підлозі скидає пам'ять: «принести» висоту на дошку не вийде
	w = _board_level()
	light = w.players[1]
	_settle(w)
	light.seesaw_memory = 10.0 * T
	w.step([IDLE, JUMP])
	_settle(w)
	_check(light.on_ground and light.seesaw_memory == 0.0, "підскочив на підлозі — пам'ять скинуто")
	# Стрибок з підлоги на піднятий край і перекидання не зачіпають пам'ять підкинутого на іншому краю
	w = _board_level()
	_stand_on(w, w.players[0], LEFT)
	w.players[0].seesaw_memory = 3.0 * T
	_drop_onto(w, w.players[1], RIGHT, 40.0)
	var e := _run_until_seesaw(w, 60)
	w.step([JUMP, IDLE])
	var timed: Array = w.events.filter(func(ev): return ev.type == "seesaw_timed")
	var expect := 3.0 * T + Sim.SEESAW_TIMED_STEP_HEAVY
	_check(not e.is_empty() and e.target == 0 and not timed.is_empty() and absf(timed[0].rise - expect) < 0.5,
			"важкий, що стояв на дошці, з ритмом злітає на пам'ять + крок (%.1f, чекали %.1f тайла)" % [
			timed[0].rise / T if not timed.is_empty() else 0.0, expect / T])


## Скільки циклів розгойдування (підкидання важкого + легкого) потрібно на зірку в кімнаті.
const ROOM_CYCLES := 4


## Кімната-урок «як гравці»: важкий на лівий край, легкий стрибає на правий, далі розгойдуються
## з ритмом; коли легкий високо — рулить праворуч на уступ і бере зірку; обидва йдуть до виходу.
func _test_room_solvable() -> void:
	var w := Sim.new(Rooms.load_room(0))
	var result := _solve_room(w, [true, true])
	print("    кімната дошки з ритмом: легкий %s, важкий %s (тайлів)" % [
			str(_tiles(result.light_rises)), str(_tiles(result.heavy_rises))])
	_check(result.star, "кімната дошки: легкий розгойдався й дістав зірку на уступі (вчасних поштовхів: %d)" % result.timed)
	_check(result.light_tosses == ROOM_CYCLES and result.timed == ROOM_CYCLES * 2,
			"на це знадобилось %d повні цикли — %d вчасних підкидань (підкидань легкого: %d, вчасних: %d)" % [
			ROOM_CYCLES, ROOM_CYCLES * 2, result.light_tosses, result.timed])
	_walk_both_to(w, 27 * T + 8, 900)
	_check(w.completed, "кімната дошки пройдена")


## Неідеальні гравці: зірку все одно взяти за розумну кількість циклів (храповик ритму легкого).
const ROOM_MAX_CYCLES := 6
## Затримка «в останній момент вікна»: SEESAW_TIMING_LATE кроків або останній крок польоту вгору,
## якщо низьке підкидання (важкий на ≈1 тайл) досягає верхньої точки раніше, ніж закінчиться вікно.
const LATE_EDGE := -2


func _test_room_imperfect() -> void:
	var cases := [
		# [опис, ритм, затримка натиску після поштовху]
		["обидва в пізньому краї вікна", [true, true], [LATE_EDGE, LATE_EDGE]],
		["легкий одразу, важкий у пізньому краї", [true, true], [LATE_EDGE, 1]],
	]
	for c in cases:
		var w := Sim.new(Rooms.load_room(0))
		var r := _solve_room(w, c[1], 99, c[2])
		print("    кімната, %s: легкий %s, важкий %s" % [c[0], str(_tiles(r.light_rises)), str(_tiles(r.heavy_rises))])
		_check(r.star and r.light_tosses <= ROOM_MAX_CYCLES,
				"%s — зірка за %d циклів (≤%d)" % [c[0], r.light_tosses, ROOM_MAX_CYCLES])
	# Дует: якщо ритм ловить лише один, зірку не взяти взагалі
	for c in [["важкий жодного разу не ловить ритм", [false, true]], ["легкий жодного разу не ловить ритм", [true, false]]]:
		var w := Sim.new(Rooms.load_room(0))
		var r := _solve_room(w, c[1], 20)
		print("    кімната, %s: легкий %s, важкий %s" % [c[0], str(_tiles(r.light_rises)), str(_tiles(r.heavy_rises))])
		_check(not r.star, "%s — зірку не взяти (найвище %.1f тайла над підлогою)" % [c[0], r.best / T])


func _test_room_needs_rhythm() -> void:
	# Без ритму зірку не взяти
	var w := Sim.new(Rooms.load_room(0))
	var r := _solve_room(w, [false, false])
	_check(not r.star, "без ритму зірку не взяти (найвище %.1f тайла над підлогою)" % (r.best / T))
	# Два-три цикли в ритмі ще не дістають
	for cycles in range(2, ROOM_CYCLES):
		w = Sim.new(Rooms.load_room(0))
		r = _solve_room(w, [true, true], cycles)
		_check(not r.star and r.light_tosses == cycles,
				"%d цикли в ритмі ще не дістають зірки (найвище %.1f тайла, треба %d)" % [cycles, r.best / T, 8])
	# Лише один ловить ритм — один вчасний поштовх легкого не дістає
	w = Sim.new(Rooms.load_room(0))
	for rhythm in [[true, false], [false, true]]:
		w = Sim.new(Rooms.load_room(0))
		r = _solve_room(w, rhythm, 1)
		_check(not r.star and r.light_tosses == 1 and r.timed == 1,
				"один вчасний поштовх (ловить %s) ще не дістає зірки (найвище %.1f тайла)" % [
				"важкий" if rhythm[0] else "легкий", r.best / T])
	var lvl := Rooms.load_room(0)
	var star := lvl.stars[0]
	var ledge_top := (star.y + 1) * T
	var floor_y := 12 * T
	# Піраміда біля уступу та піраміда на піднятому краю: ноги легкого не вище уступу
	for cx in [10 * T + 8, 9 * T + 8]:
		w = Sim.new(Rooms.load_room(0))
		_stack_at(w, cx, floor_y - (Sim.SEESAW_RAISE if cx < 10 * T else 0.0))
		var top := _light_peak_jumping(w)
		_check(top > ledge_top + 2, "піраміда (x=%d): легкий не дістає уступу (%.1f тайла, треба %.1f)" % [
				cx, (floor_y - top) / T, (floor_y - ledge_top) / T])
	# Піраміда з гирі: гиря біля уступу, важкий на ній, легкий на голові
	w = Sim.new(Rooms.load_room(0))
	_settle(w)
	w.bell.holder = -1
	w.bell.x = 10 * T + 8 - w.bell.w / 2
	w.bell.y = floor_y - w.bell.h
	w.bell.vy = 0.0
	w.bell.air_top_y = w.bell.y
	_stack_at(w, 10 * T + 8, floor_y - w.bell.h)
	var on_bell := w.players[0].on_ground and absf(w.players[0].bottom() - (floor_y - w.bell.h)) < 0.5
	var bell_top := _light_peak_jumping(w)
	_check(on_bell and bell_top > ledge_top + 2, "піраміда з гирі: легкий не дістає уступу (%.1f тайла)" % (
			(floor_y - bell_top) / T))
	# Удар пузом з голови біля уступу
	w = Sim.new(Rooms.load_room(0))
	_stack_at(w, 10 * T + 8, floor_y)
	w.step([{"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": true, "action": false}, IDLE])
	var peak := _peak_after(w, w.players[1], 90)
	_check(peak > ledge_top + 2 and not w.star_taken[0], "удар пузом з голови не дістає (%.1f тайла)" % ((floor_y - peak) / T))


## Без дуету на дошці зірку не взяти жодною іншою дією з таблиці досяжності: стрибки, піраміди
## (зокрема в стрибку й з гирі), удари пузом — перебором місця й моменту (tests/room_bypass.gd).
## І одиночне підкидання гирею: важкий стрибає з піднятого краю й скидає гирю в найкращий момент.
func _test_room_no_bypass() -> void:
	var found: String = RB.light_star(0, 0, RB.LIGHT_KINDS)
	_check(found == "", "кімната дошки: без розгойдування зірку не взяти %s" % (
			"" if found == "" else "(обхід: %s)" % found))
	var lvl := Rooms.load_room(0)
	var ledge_top := (lvl.stars[0].y + 1) * T
	var floor_y := 12 * T
	var best := float(floor_y)
	for drop_tick in range(0, 41):
		for press in [-1, 0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40]:
			best = minf(best, _room_bell_toss(drop_tick, press))
	_check(best > ledge_top + 2, "кімната дошки: гиря, скинута з піднятого краю, підкидає легкого лише на %.1f тайла (уступ %.0f)" % [
			(floor_y - best) / T, (floor_y - ledge_top) / T])


## Легкий на нижньому краю, важкий з гирею в руках на піднятому; важкий стрибає й на кроці drop_tick
## скидає гирю. Легкий тисне стрибок з кроку press (-1 — не тисне). Найвища точка ніг легкого.
func _room_bell_toss(drop_tick: int, press: int) -> float:
	var w := Sim.new(Rooms.load_room(0))
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var low := w.seesaw_down[0]
	_stand_on(w, light, low)
	_stand_on(w, heavy, 1 - low)
	var top := light.bottom()
	for i in 200:
		var h_in := {"move_x": 0.0, "move_y": 0.0, "jump": true, "bump": false, "action": false,
				"ability": i == drop_tick}
		var l_in := JUMP if press >= 0 and i >= press else IDLE
		w.step([h_in, l_in])
		top = minf(top, light.bottom())
	return top


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 50) % 3 != 2 else -1.0, "jump": t % 47 < 5,
				"bump": t % 43 < 2, "action": false},
				{"move_x": -1.0 if (t / 35) % 2 == 0 else 0.5, "jump": t % 23 < 9,
				"bump": false, "action": false}]
	var a := _board_level()
	var b := _board_level()
	var flips := 0
	for t in 1200:
		a.step(script.call(t))
		b.step(script.call(t))
		flips += a.events.filter(func(e): return e.type == "seesaw").size()
	_check(_snapshot(a) == _snapshot(b), "детермінізм з дошкою (перекидань: %d)" % flips)
	# І в розгойдуванні з ритмом
	a = _board_level()
	b = _board_level()
	for w in [a, b]:
		_stand_on(w, w.players[0], LEFT)
		_drop_onto(w, w.players[1], RIGHT, 40.0)
		_pump(w, [true, true], 600, 99)
	_check(_snapshot(a) == _snapshot(b), "детермінізм у розгойдуванні")
	# Підказка ритму теж детермінована: дошка гойдається сама (падіння напарника), гравці тиснуть стрибок
	a = _timing_setup()
	b = _timing_setup()
	var same := true
	var lit := 0
	for t in 600:
		var inp := [JUMP if t % 37 < 3 else IDLE, JUMP if t % 29 < 2 else IDLE]
		a.step(inp)
		b.step(inp)
		if a.seesaw_cue != b.seesaw_cue or a.seesaw_window != b.seesaw_window \
				or a.seesaw_cue_edge != b.seesaw_cue_edge:
			same = false
		lit += a.seesaw_window.count(true)
	_check(same, "детермінізм підказки ритму (кроків із відкритим вікном: %d)" % lit)


# --- Допоміжне -----------------------------------------------------------

func _settle(w: Sim) -> void:
	for i in 30:
		w.step([IDLE, IDLE])


## Дошка, як у _board_level, плюс гиря й ящик на підлозі праворуч (для телепорту на дошку).
func _props_level() -> Sim:
	return Sim.new(LevelData.parse([
		"########################",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#......................#",
		"#.1...SSSSS.....2..W.O.#",
		"########################",
	]))


## Порівнює підказку з реальністю. Базовий прогін (base — ввід обох) записує seesaw_window[target]
## після кожного кроку; далі для кожного кроку t біля поштовху окремий прогін, де target тисне стрибок
## саме в кроці t. Стан після кроку t - 1 мусить казати «вікно» тоді й лише тоді, коли натиск у t
## зарахувався в ритм. Повертає {flip, lit, mismatch}.
func _cue_vs_real(make: Callable, target: int, base: Array) -> Dictionary:
	var w: Sim = make.call()
	var window: Array[bool] = []
	var flip := -1
	for i in 90:
		w.step(base)
		if flip == -1 and w.events.any(func(e): return e.type == "seesaw" and e.target == target):
			flip = i
		window.append(w.seesaw_window[target])
	var mismatch := []
	var lit := 0
	if flip == -1:
		return {"flip": -1, "lit": 0, "mismatch": mismatch}
	for t in range(maxi(1, flip - Sim.SEESAW_TIMING_EARLY - 6), flip + Sim.SEESAW_TIMING_LATE + 6):
		var v: Sim = make.call()
		var timed := false
		for i in t + 1:
			var inp := base.duplicate()
			if i == t:
				inp[target] = JUMP
			v.step(inp)
		for i in 40:
			for e in v.events:
				if (e.type == "seesaw" and e.target == target and e.timed) \
						or (e.type == "seesaw_timed" and e.id == target):
					timed = true
			v.step(base)
		if window[t - 1]:
			lit += 1
		if window[t - 1] != timed:
			mismatch.append(t)
	return {"flip": flip, "lit": lit, "mismatch": mismatch}


## Ставить героя на край дошки (по центру краю).
func _stand_on(w: Sim, p: Sim.Player, side: int) -> void:
	var span := w.seesaw_edge_span(0, side)
	p.x = (span.x + span.y) / 2 - p.w / 2
	p.y = w.seesaw_edge_top(0, side) - p.h
	p.vx = 0.0
	p.vy = 0.0
	p.air_top_y = p.y
	_settle(w)


## Підвішує героя над краєм на висоті drop над його поверхнею.
func _drop_onto(w: Sim, p: Sim.Player, side: int, drop: float) -> void:
	var span := w.seesaw_edge_span(0, side)
	p.x = (span.x + span.y) / 2 - p.w / 2
	p.y = w.seesaw_edge_top(0, side) - p.h - drop
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0
	p.on_ground = false
	p.standing_on = -1
	p.air_top_y = p.y


func _run_until_seesaw(w: Sim, n: int, inputs := [IDLE, IDLE]) -> Dictionary:
	for i in n:
		w.step(inputs)
		for e in w.events:
			if e.type == "seesaw":
				return e
	return {}


## Найвища точка ніг героя за n кроків без вводу.
func _peak_after(w: Sim, p: Sim.Player, n: int) -> float:
	var top := p.bottom()
	for i in n:
		w.step([IDLE, IDLE])
		top = minf(top, p.bottom())
	return top


## Стандартний сценарій для таймінгу: target на лівому краю, напарник падає з 4 тайлів на правий.
func _timing_setup(target := Sim.LIGHT) -> Sim:
	var w := _board_level()
	_stand_on(w, w.players[target], LEFT)
	_drop_onto(w, w.players[1 - target], RIGHT, 4.0 * T)
	return w


## На якому кроці (від початку сценарію) стається поштовх.
func _flip_tick(target := Sim.LIGHT) -> int:
	var w := _timing_setup(target)
	for i in 120:
		w.step([IDLE, IDLE])
		if w.events.any(func(e): return e.type == "seesaw"):
			return i
	return -1


## Легкий тисне стрибок (один кадр) на кроці press. Повертає висоту польоту над піднятим краєм
## і чи зарахував ритм.
func _timed_rise(press: int, target := Sim.LIGHT) -> Dictionary:
	var w := _timing_setup(target)
	var light := w.players[target]
	var timed := false
	var top := INF
	for i in 160:
		var inputs := [IDLE, IDLE]
		inputs[target] = JUMP if i == press else IDLE
		w.step(inputs)
		for e in w.events:
			if (e.type == "seesaw" and e.target == light.id and e.timed) or e.type == "seesaw_timed":
				timed = true
		top = minf(top, light.bottom())
	return {"timed": timed, "peak": w.seesaw_low_top(0) - Sim.SEESAW_RAISE - top}


## Розгойдування: кожен, кого підкинуло, тисне стрибок наступного кадру (якщо rhythm[id]).
## Повертає події seesaw з цілями; зупиняється після max_tosses підкидань.
func _pump(w: Sim, rhythm: Array, ticks: int, max_tosses: int) -> Array:
	var press := [false, false]
	var out := []
	var count := [0, 0]
	for i in ticks:
		var inputs := [IDLE, IDLE]
		for id in 2:
			if press[id]:
				inputs[id] = JUMP
				press[id] = false
		w.step(inputs)
		for e in w.events:
			if e.type == "seesaw" and e.target != -1:
				out.append({"target": e.target, "rise": e.rise})
				press[e.target] = _rhythm_at(rhythm[e.target], count[e.target]) and not e.timed
				count[e.target] += 1
			elif e.type == "seesaw_timed":
				out[-1].rise = e.rise
		if out.size() >= max_tosses and not press.has(true):
			break # і вчасний стрибок останнього підкинутого вже зарахований
	return out


## Ритм героя: bool — завжди однаково; Array — окремо для кожного підкидання (далі — останнє).
func _rhythm_at(r: Variant, k: int) -> bool:
	if r is Array:
		return r[mini(k, r.size() - 1)]
	return r


## Сценарій кімнати: важкий іде на лівий край, легкий застрибує на правий піднятий,
## розгойдуються (rhythm — хто ловить ритм). Коли політ легкого вищий за уступ — рулить праворуч.
## stop_after — скільки підкидань легкого дозволено (після останнього сценарій закінчується).
## delay — через скільки кроків після поштовху підкинутий тисне стрибок (1 — одразу, до
## SEESAW_TIMING_LATE — пізній край вікна; LATE_EDGE — останній крок, що ще зараховується).
func _solve_room(w: Sim, rhythm: Array, stop_after := 99, delay := [1, 1]) -> Dictionary:
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	var left := w.seesaw_edge_span(0, LEFT)
	var right := w.seesaw_edge_span(0, RIGHT)
	var heavy_x := (left.x + left.y) / 2
	var light_x := (right.x + right.y) / 2
	var star := w.level.stars[0]
	var ledge_top := (star.y + 1) * T
	var ledge_x := (star.x - 2) * T # ліва межа уступу
	var floor_y := 12 * T
	var g: float = Sim.BODIES[Sim.LIGHT].gravity
	for i in 200:
		w.step([_walk(heavy, heavy_x), IDLE])
	var press := [-1, -1] # через скільки кроків тиснути стрибок; -1 — не тиснути
	var count := [0, 0]
	var light_tosses := 0
	var timed := 0
	var best := float(floor_y)
	var rises := {light.id: [], heavy.id: []}
	for i in 3000:
		var h_in := IDLE.duplicate()
		var l_in := IDLE.duplicate()
		for id in 2:
			var pl := w.players[id]
			if press[id] == LATE_EDGE and pl.seesaw_bonus_ready:
				var g_id: float = Sim.BODIES[pl.body].gravity
				if w.tick - pl.seesaw_launch_tick >= Sim.SEESAW_TIMING_LATE or pl.vy + g_id * Sim.STEP >= 0.0:
					press[id] = 0
			if press[id] == 0:
				if id == 0:
					h_in.jump = true
				else:
					l_in.jump = true
				press[id] = -1
			elif press[id] > 0:
				press[id] -= 1
		var lc := light.x + light.w / 2
		# Куди долетять ноги легкого, якщо зараз летить угору
		var apex := light.bottom() - (light.vy * light.vy / (2.0 * g) if light.vy < 0.0 else 0.0)
		if light_tosses == 0 and w.seesaw_down[0] == LEFT:
			# Підбігає до дошки й застрибує на правий піднятий край
			l_in.move_x = clampf((light_x - lc) / 4.0, -1.0, 1.0)
			if light.on_ground and lc > right.y + 6.0 and lc < right.y + 20.0:
				l_in.jump = true
			elif not light.on_ground:
				l_in.jump = true
		elif light.on_ground and absf(light.bottom() - ledge_top) < 0.5:
			l_in.move_x = 1.0 # приземлився на уступ — іде до зірки
		elif not light.on_ground and apex < ledge_top - 1.0:
			# Політ вищий за уступ (хоч трохи): рулить на нього, але збоку під ним не впирається
			var below := light.bottom() > ledge_top - 1.0
			l_in.move_x = 0.0 if below and light.x + light.w > ledge_x - 2.0 else 1.0
		w.step([h_in, l_in])
		best = minf(best, light.bottom())
		for e in w.events:
			if e.type == "seesaw_timed" or (e.type == "seesaw" and e.timed):
				timed += 1
			if e.type == "seesaw_timed":
				rises[e.id][-1] = e.rise / T
			if e.type == "seesaw" and e.target != -1:
				rises[e.target].append(e.rise / T)
				if e.target == light.id:
					light_tosses += 1
				var on: bool = _rhythm_at(rhythm[e.target], count[e.target]) and not e.timed
				if delay[e.target] == LATE_EDGE:
					press[e.target] = LATE_EDGE if on else -1
				else:
					press[e.target] = delay[e.target] - 1 if on else -1
				count[e.target] += 1
		if w.star_taken[0]:
			break
		if light_tosses >= stop_after and light.on_ground and w.seesaw_down[0] == RIGHT:
			break # останнє дозволене підкидання легкого закінчилось
		if light_tosses > 0 and light.on_ground and light.x > ledge_x and light.bottom() > ledge_top + 0.5:
			break # пролетів повз дошку праворуч і стоїть — спроба закінчилась
	return {"star": w.star_taken[0], "light_tosses": light_tosses, "timed": timed, "best": floor_y - best,
			"light_rises": rises[light.id], "heavy_rises": rises[heavy.id]}


## Ставить важкого в точку (центр) на поверхню ground_y, не падаючи (дошку не перекидає),
## і кладе легкого йому на голову.
func _stack_at(w: Sim, cx: float, ground_y: float) -> void:
	_settle(w)
	var heavy := w.players[0]
	var light := w.players[1]
	heavy.x = cx - heavy.w / 2
	heavy.y = ground_y - heavy.h
	heavy.vy = 0.0
	heavy.air_top_y = heavy.y
	_settle(w)
	light.x = heavy.x + (heavy.w - light.w) / 2
	light.y = heavy.y - light.h - 2
	_settle(w)


## Легкий стрибає з голови важкого, тримаючи стрибок і рулячи до уступу. Найвища точка ніг.
func _light_peak_jumping(w: Sim) -> float:
	var light := w.players[1]
	var top := light.bottom()
	for i in 120:
		w.step([IDLE, {"move_x": 1.0 if i > 8 else 0.0, "move_y": 0.0, "jump": true, "bump": false, "action": false}])
		top = minf(top, light.bottom())
	return top


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 1.0 else 0.0
	return {"move_x": move, "move_y": 0.0, "jump": false, "bump": false, "action": false}


## Обидва йдуть до точки; упершись (в опору дошки), перестрибують.
func _walk_both_to(w: Sim, cx: float, ticks: int) -> void:
	for i in ticks:
		var inputs := []
		for p in w.players:
			var inp := _walk(p, cx + (-6 if p.id == 0 else 6))
			inp.jump = p.on_ground and inp.move_x != 0.0 and absf(p.x - p.prev_x) < 0.01 or (not p.on_ground and p.vy < 0.0)
			inputs.append(inp)
		w.step(inputs)
		if w.completed:
			return


## Різниці між сусідніми значеннями.
func _deltas(values: Array) -> Array:
	var out := []
	for k in range(1, values.size()):
		out.append(values[k] - values[k - 1])
	return out


## Округлення до десятої тайла — для друку.
func _tiles(values: Array) -> Array:
	return values.map(func(v): return snappedf(v, 0.1))


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.bell.to_array(), w.level.tiles, w.star_taken,
			w.seesaw_down, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
