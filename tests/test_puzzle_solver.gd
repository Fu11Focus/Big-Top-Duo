extends SceneTree
## Абстрактна модель і розв'язувач P5 на механіках v2 (docs/design/generator-p5.md, docs/design/solver-v2-plan.md):
## розв'язність ручних кімнат Rooms.LIST, ключові кроки уроків, двері v2 (лише плита з порогом ваги, виштовхування,
## заклинювання), вага крізь стос, відомі обходи (телепорт, ящик над отвором), механіки 2a (полиця, канат, кільце,
## «Провалля» й фікстури обходів 2 і 5), ліфт (2b, решта фікстур — test_solver_lift.gd), метрика, евристика, детермінізм.
## Важкі прогони — у tools/gen_report.gd.

const F := preload("res://tests/solver_fixtures.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const P4: Array[String] = ["room.swap.title", "room.ticket.title", "room.counterweight.title"]
## Бюджет часу на кімнату, мс: реальний час із запасом (уроки й P4 — до ~0.1 с), щоб тест ловив регресії швидкодії.
const TIME_MS := 500
## Бюджет часу на кімнату з механіками v2 (консервативно), мс.
const V2_TIME_MS := 6000
## Розумний діапазон балу метрики для уроків і P4.
const SCORE_MAX := 20.0

var failures := 0
var _cons := {}   # назва кімнати → PuzzleSolver (консервативний розв'язок)


func _init() -> void:
	_test_constants_match_sim()
	_test_all_conservative()
	_test_lessons_need_precision()
	_test_lesson_key_steps()
	_test_weight_through_stack()
	_test_door_eject()
	_test_door_jam()
	_test_heavy_plate_gate()
	_test_chasm()
	_test_strongman()
	_test_ring_through_lift()
	_test_mech_fixtures()
	_test_fixture_rope_dash()
	_test_fixture_crate_breaks_shelf()
	_test_fixture_teleport()
	_test_fixture_crate_over_hole()
	_test_fixture_crate_through_heavy_door()
	_test_fixture_mount_through_door()
	_test_permissive_not_shorter()
	_test_metrics()
	_test_metric_decisions()
	_test_heuristic()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Ваги й пороги моделі збігаються з Sim.
func _test_constants_match_sim() -> void:
	print("\n## Ваги моделі = Sim")
	_check(PuzzleModel.WEIGHT_CRATE == int(Sim.CRATE_WEIGHT), "ящик %d = Sim.CRATE_WEIGHT" % PuzzleModel.WEIGHT_CRATE)
	_check(PuzzleModel.PLATE_NEED == int(Sim.PLATE_WEIGHT), "звичайна плита = Sim.PLATE_WEIGHT")
	_check(PuzzleModel.HEAVY_PLATE_NEED == int(Sim.HEAVY_PLATE_WEIGHT), "важка плита = Sim.HEAVY_PLATE_WEIGHT")
	_check(PuzzleModel.FRAGILE_BREAK == int(Sim.FRAGILE_BREAK_WEIGHT), "полиця ламається = Sim.FRAGILE_BREAK_WEIGHT")
	_check(PuzzleModel.ROPE_CARRY == int(Sim.ROPE_CARRY_WEIGHT), "канат тримає = Sim.ROPE_CARRY_WEIGHT")
	_check(PuzzleModel.WEIGHT_HEAVY >= int(Sim.ROPE_TENSION_WEIGHT) and PuzzleModel.WEIGHT_LIGHT < int(Sim.ROPE_TENSION_WEIGHT),
			"натягує лише важкий (Sim.ROPE_TENSION_WEIGHT)")


# --- Розв'язність ---------------------------------------------------------------

## Кімнати Rooms.LIST, які модель уже вміє, розв'язні консервативно (задумані дії, уступи з EXPECT; кидок, ритм і удар
## пузом — precision, дозволені), у межах бюджету часу.
func _test_all_conservative() -> void:
	print("\n## Консервативний режим: кімнати Rooms.LIST")
	var n := 0
	for i in Rooms.count():
		var title := Rooms.title_key(i)
		if PuzzleModel.uses_unsupported(Rooms.load_room(i)):
			print("  %-26s пропущено: механіки, яких модель ще не вміє" % title)
			continue
		var s := F.solve_room(i, CONS)
		_cons[title] = s
		n += 1
		var budget := V2_TIME_MS if F.is_v2(i) else TIME_MS
		print("  %-26s %s L=%d станів=%d %d мс  %s" % [title, s.status, s.length, s.states.size(), s.msec,
				" | ".join(s.describe())])
		_check(s.status == PuzzleSolver.STATUS_SOLVED, "%s розв'язна" % title)
		_check(s.msec <= budget, "%s за %d мс (бюджет %d)" % [title, s.msec, budget])
		_check(s.settle_overflows == 0, "%s: осідання сходиться" % title)
	_check(n == Rooms.count(), "розв'язувач перевіряє всі %d кімнат, зараз %d" % [Rooms.count(), n])


## Уроки «Підкидна дошка» й «Кидок» без дій precision не розв'язуються.
func _test_lessons_need_precision() -> void:
	print("\n## Уроки потребують precision")
	for title: String in ["room.seesaw.title", "room.throw.title"]:
		var s := F.solve_room(F.room_index(title), CONS, 0, false)
		_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s без precision — не розв'язується (%s)" % [title, s.status])


## Без дії, якої вчить урок, — не розв'язується.
func _test_lesson_key_steps() -> void:
	print("\n## Ключові кроки уроків")
	var cases := [["room.seesaw.title", PuzzleModel.BAN_SEESAW, "дошки"],
			["room.throw.title", PuzzleModel.BAN_THROW, "кидка"],
			["room.poster.title", PuzzleModel.BAN_BUMP, "удару пузом"],
			["room.plate.title", PuzzleModel.BAN_PUSH, "ящика на плиту"],
			["room.two_plates.title", PuzzleModel.BAN_PUSH, "ящика на плиту"]]
	for c: Array in cases:
		for mode: int in [CONS, PERM]:
			var s := F.solve_room(F.room_index(c[0]), mode, c[1])
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s без %s (%s) — не розв'язується (%s)" % [c[0], c[2],
					"дозвільно" if mode == PERM else "консервативно", s.status])


# --- Двері v2 ---------------------------------------------------------------------

## Вага крізь стос (як Sim.weight_on): легкий сам важку плиту не тисне, важкий і ящик — так; легкий на ящику й легкий на
## голові важкого — 3.
func _test_weight_through_stack() -> void:
	print("\n## Вага крізь стос і важка плита")
	var m := F.model(F.rows(F.HEAVY_PLATE_ROOM), CONS)
	var plate := F.cell(m, 5, 3)
	var away := F.cell(m, 2, 3)
	var cases := [
		["легкий сам", away, plate, -1, 1, false],
		["важкий", plate, away, -1, 2, true],
		["ящик", away, F.cell(m, 3, 3), plate, 2, true],
		["легкий на ящику", away, plate - m.W, plate, 3, true],
		["легкий на голові важкого", plate, plate - 2 * m.W, -1, 3, true],
	]
	for c: Array in cases:
		var st := m.start_state.duplicate()
		st[PuzzleModel.S_HEAVY] = c[1]
		st[PuzzleModel.S_LIGHT] = c[2]
		st[PuzzleModel.S_CRATES] = c[3] if c[3] >= 0 else F.cell(m, 7, 3)
		var w := m.weight_on(st, PackedInt32Array([plate]))
		var on := (m.pressed(st, -1) & 1) != 0
		var open := (m.open_global(st) & 1) != 0
		_check(w == c[4] and on == c[5] and open == c[5], "%s: вага %d (чекали %d), плита %s, двері %s" % [c[0], w, c[4],
				on, open])
	# Власну вагу того, хто йде, не рахуємо: важкий на плиті сам дверей собі не відчиняє
	var st2 := m.start_state.duplicate()
	st2[PuzzleModel.S_HEAVY] = plate
	_check((m.open_for(st2, PuzzleModel.HEAVY) & 1) == 0 and (m.open_for(st2, PuzzleModel.LIGHT) & 1) != 0,
			"важкий на плиті: двері відчинені для легкого, не для себе")


## Двері, зачиняючись, виштовхують із прорізу: консервативно — на бік старту героя, дозвільно — на обидва боки (інший з
## F_TIGHT). Тіло двері не тримає.
func _test_door_eject() -> void:
	print("\n## Двері v2: виштовхування")
	for mode: int in [CONS, PERM]:
		var m := F.model(F.rows(F.DOOR_ROOM), mode)
		for who: int in [PuzzleModel.LIGHT, PuzzleModel.HEAVY]:
			var st := m.start_state.duplicate()
			st[who] = F.cell(m, 5, 3)
			var res := m.settle_new(st, 0)
			var dests: Array[int] = []
			var tight := true
			for r: Array in res:
				var c: int = r[0][who]
				var side := 4 if m.cx[c] < 5 else 6
				dests.append(side)
				if side == 4:
					tight = (int(r[1]) & PuzzleModel.F_TIGHT) != 0
				_check(int(r[1]) & PuzzleModel.F_EJECT, "прапорець F_EJECT")
			dests.sort()
			var want: Array[int] = [4]
			if mode == PERM:
				want.append(6)
			_check(dests == want and not tight, "%s, %s: з прорізу на x=%s (чекали %s, бік старту без F_TIGHT)" % [
					["важкий", "легкий"][who], "дозвільно" if mode == PERM else "консервативно", str(dests), str(want)])
	# Тримає лише плита: легкий у прорізі, важкий на плиті — двері відчинені, нікого не виштовхує
	var m2 := F.model(F.rows(F.DOOR_ROOM), CONS)
	var s2 := m2.start_state.duplicate()
	s2[PuzzleModel.S_LIGHT] = F.cell(m2, 5, 3)
	s2[PuzzleModel.S_HEAVY] = F.cell(m2, 8, 3)
	var r2 := m2.settle_new(s2, 0)
	_check(r2.size() == 1 and m2.cx[r2[0][0][PuzzleModel.S_LIGHT]] == 5, "плита тримає двері: легкий лишається в прорізі")


## Тісно з обох боків (ящик зліва, важкий справа) — двері лишаються відчиненими, легкий у прорізі; важкий відійшов —
## виштовхує на вільний бік, хоч він і не бік старту.
func _test_door_jam() -> void:
	print("\n## Двері v2: заклинювання")
	for mode: int in [CONS, PERM]:
		var m := F.model(F.rows(F.DOOR_ROOM), mode)
		var st := m.start_state.duplicate()
		st[PuzzleModel.S_LIGHT] = F.cell(m, 5, 3)
		st[PuzzleModel.S_CRATES] = F.cell(m, 4, 3)
		st[PuzzleModel.S_HEAVY] = F.cell(m, 6, 3)
		var name := "дозвільно" if mode == PERM else "консервативно"
		_check((m.open_global(st) & 1) != 0, "%s: заклинені двері відчинені" % name)
		var res := m.settle_new(st, 0)
		_check(res.size() == 1 and res[0][0][PuzzleModel.S_LIGHT] == F.cell(m, 5, 3),
				"%s: легкий лишається в прорізі" % name)
		st[PuzzleModel.S_HEAVY] = F.cell(m, 10, 3)
		res = m.settle_new(st, 0)
		_check(res.size() == 1 and m.cx[res[0][0][PuzzleModel.S_LIGHT]] > 5 and (m.open_global(res[0][0]) & 1) == 0,
				"%s: важкий відійшов — легкого виштовхнуто праворуч, двері зачинені" % name)


## Важка плита: легкий сам не тримає двері для важкого (без ящика не розв'язується), звичайна плита — тримає.
func _test_heavy_plate_gate() -> void:
	print("\n## Важка плита: розв'язність")
	var light_plate := F.rows(F.HEAVY_GATE)
	var heavy_plate := F.set_cells(light_plate, [[5, 4, "e"]])
	for mode: int in [CONS, PERM]:
		var name := "дозвільно" if mode == PERM else "консервативно"
		var a := F.solve(light_plate, mode)
		_check(a.status == PuzzleSolver.STATUS_SOLVED, "звичайна плита (%s): розв'язно (%s L=%d %s)" % [name, a.status,
				a.length, " | ".join(a.describe())])
		var e := F.solve(heavy_plate, mode)
		_check(e.status == PuzzleSolver.STATUS_UNSOLVABLE, "важка плита (%s): не розв'язується (%s L=%d)" % [name,
				e.status, e.length])


# --- Механіки 2a: полиця, канат, кільце -------------------------------------------------

## «Провалля»: консервативний розв'язок ламає полицю важким (A_BREAK), падіння важкого на дошку підкидає легкого
## (F_LAUNCH) і важкий тримає канат (A_GRIP). Без хвату чи без ламання полиці — не розв'язується.
func _test_chasm() -> void:
	print("\n## «Провалля»")
	var i := F.room_index("room.chasm.title")
	var s: PuzzleSolver = _cons["room.chasm.title"] if _cons.has("room.chasm.title") else F.solve_room(i, CONS)
	print("  L=%d станів=%d %d мс  %s" % [s.length, s.states.size(), s.msec, " | ".join(s.describe())])
	_check(s.status == PuzzleSolver.STATUS_SOLVED and F.uses_kind(s, PuzzleModel.A_BREAK)
			and F.uses_flag(s, PuzzleModel.F_LAUNCH) and F.uses_kind(s, PuzzleModel.A_GRIP),
			"у розв'язку полиця, запуск дошкою й канат")
	_check(s.msec <= V2_TIME_MS, "консервативно за %d мс (бюджет %d)" % [s.msec, V2_TIME_MS])
	for c: Array in [[PuzzleModel.BAN_GRIP, "хвату"], [PuzzleModel.BAN_BREAK, "ламання полиці"]]:
		var b := F.solve_room(i, CONS, c[0])
		_check(b.status == PuzzleSolver.STATUS_UNSOLVABLE, "без %s — не розв'язується (%s)" % [c[1], b.status])
	var a := F.solve_room(i, CONS)
	_check(a.describe() == s.describe() and a.states.size() == s.states.size(), "детермінізм: той самий розв'язок")


## «Ліфт для силача»: консервативно розв'язна, у шляху хват каната (A_GRIP); без хвату — не розв'язується. Ліфт у
## задуманому розв'язку не рухається: його роль — противага «легкий + ящик» на v тримає u угорі, поки важкий іде нею до
## вежі. Тож F_LIFT у шляху немає й BAN_LIFT кімнату не ламає; ключову роль ліфта ловить метрика (CA_lift: важкий дійшов
## до зони T лише завдяки вазі легкого на платформі).
func _test_strongman() -> void:
	print("\n## «Ліфт для силача»")
	var title := "room.lift_strongman.title"
	var i := F.room_index(title)
	var s: PuzzleSolver = _cons[title] if _cons.has(title) else F.solve_room(i, CONS)
	print("  L=%d станів=%d %d мс  %s" % [s.length, s.states.size(), s.msec, " | ".join(s.describe())])
	_check(s.status == PuzzleSolver.STATUS_SOLVED and F.uses_kind(s, PuzzleModel.A_GRIP), "у розв'язку хват каната")
	_check(s.msec <= V2_TIME_MS, "консервативно за %d мс (бюджет %d)" % [s.msec, V2_TIME_MS])
	var b := F.solve_room(i, CONS, PuzzleModel.BAN_GRIP)
	_check(b.status == PuzzleSolver.STATUS_UNSOLVABLE, "без хвату — не розв'язується (%s)" % b.status)
	var m := PuzzleMetrics.compute(s)
	_check(m.CA_lift >= 1 and m.CA_rope >= 1,
			"противага: важкий дійшов до T лише завдяки вазі легкого на v (CA_lift=%d), легкий іде канатом лише з натягом (CA_rope=%d)" % [
			m.CA_lift, m.CA_rope])
	var nl := F.solve_room(i, CONS, PuzzleModel.BAN_LIFT)
	_check(nl.status == PuzzleSolver.STATUS_SOLVED and not F.uses_flag(s, PuzzleModel.F_LIFT),
			"ліфт у задуманому розв'язку не рухається: F_LIFT немає, BAN_LIFT не заважає (%s)" % nl.status)
	var a := F.solve_room(i, CONS)
	_check(a.describe() == s.describe() and a.states.size() == s.states.size(), "детермінізм: той самий розв'язок")


## Батіг до кільця бачить крізь платформу ліфта (як Sim): ворота-рядки ліфта не в масці лінії, а без цього правила ця
## лінія впирається в зачинену платформу.
func _test_ring_through_lift() -> void:
	print("\n## Кільце крізь платформу ліфта")
	var m := F.model(F.rows(F.RING_LIFT), CONS)
	var c := F.cell(m, 5, 6)
	var ring := F.cell(m, 3, 3)
	var los := m._los_static(c, ring)
	_check(los and (m._acc_dm & m.lift_gates_all) == 0, "статична лінія: платформа u не в масці воріт")
	_check(m._los(c, ring, 0, 0) and m.ring_count[c] > 0, "лінія крізь зачинену платформу, траєкторії кільця є")
	m.whip_through_gates = 0
	m._los_cache.clear()
	_check(not m._los(c, ring, 0, 0), "контроль: без правила лінія впирається в платформу (фікстура перевіряє те, що треба)")


## Малі фікстури механік 2a (консервативно): ключова дія в розв'язку, без неї — не розв'язується.
func _test_mech_fixtures() -> void:
	print("\n## Фікстури механік 2a")
	var cases := [
		["полиця", F.SHELF_ROOM, PuzzleModel.A_BREAK, PuzzleModel.BAN_BREAK, 1],
		["канат", F.ROPE_ROOM, PuzzleModel.A_GRIP, PuzzleModel.BAN_GRIP, 1],
		["закинути на канат", F.ROPE_TOSS, PuzzleModel.A_GRIP, PuzzleModel.BAN_BUMP, 1],
		["кільце", F.RING_ROOM, PuzzleModel.A_RING, PuzzleModel.BAN_RING, 0],
	]
	for c: Array in cases:
		var s := F.solve(F.rows(c[1]), CONS)
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == c[4] and F.uses_kind(s, c[2]),
				"%s: L=%d з дією %s (%s L=%d %s)" % [c[0], c[4], PuzzleModel.A_NAMES[c[2]], s.status, s.length,
				" | ".join(s.describe())])
		var b := F.solve(F.rows(c[1]), CONS, c[3])
		_check(b.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: без неї — не розв'язується (%s)" % [c[0], b.status])
	# Закинути на канат — precision: без precision не розв'язується
	var t := F.solve(F.rows(F.ROPE_TOSS), CONS, 0, [], false)
	_check(t.status == PuzzleSolver.STATUS_UNSOLVABLE, "закинути на канат без precision — не розв'язується (%s)" % t.status)
	var t2 := F.solve(F.rows(F.ROPE_TOSS), CONS)
	_check(F.uses_flag(t2, PuzzleModel.F_SYNC), "закинути на канат — синхронна дія (F_SYNC)")
	# Канат: важкий, що тримає, стоїть і нічого не робить — з дій лише відпустити
	var m := F.model(F.rows(F.ROPE_ROOM), CONS)
	var st := m.start_state.duplicate()
	st[PuzzleModel.S_HEAVY] = F.cell(m, 3, 7)
	st[PuzzleModel.S_ROPE] = 1
	var kinds := {}
	for sc: Array in m.successors(st):
		if PuzzleModel.act_actor(sc[2]) == PuzzleModel.HEAVY:
			kinds[PuzzleModel.act_kind(sc[2])] = true
	_check(kinds.keys() == [PuzzleModel.A_RELEASE] and m.reach_of(st, PuzzleModel.HEAVY).list.is_empty(),
			"важкий тримає канат: досяжність порожня, дія лише «відпустити» (%s)" % str(kinds.keys()))
	# Легкий на натягнутому канаті стоїть; відпустили — падає донизу
	st[PuzzleModel.S_LIGHT] = F.cell(m, 8, 2)
	_check(m.hero_can_stand(st, PuzzleModel.LIGHT, st[PuzzleModel.S_LIGHT], m.open_global(st)), "легкий стоїть на натягнутому канаті")
	st[PuzzleModel.S_ROPE] = 0
	var res := m.settle_new(st, 0)
	_check(res.size() == 1 and m.cy[res[0][0][PuzzleModel.S_LIGHT]] == 7, "канат відпустили — легкий падає донизу")
	# Важкий і ящик крізь натягнутий канат провалюються
	_check(not m.hero_can_stand(_with_rope(st, PuzzleModel.S_HEAVY, F.cell(m, 8, 2)), PuzzleModel.HEAVY, F.cell(m, 8, 2), 0),
			"важкий на натягнутому канаті не стоїть")
	# Полиця: легкий стоїть, важкий і ящик ламають
	var ms := F.model(F.rows(F.SHELF_ROOM), CONS)
	var s0 := ms.start_state.duplicate()
	s0[PuzzleModel.S_LIGHT] = F.cell(ms, 4, 2)
	var r0 := ms.settle_new(s0, 0)
	_check(r0.size() == 1 and r0[0][0][PuzzleModel.S_BROKEN] == 0 and ms.cy[r0[0][0][PuzzleModel.S_LIGHT]] == 2,
			"легкий на полиці: ціла, лишається нагорі")
	var s1 := ms.start_state.duplicate()
	s1[PuzzleModel.S_HEAVY] = F.cell(ms, 5, 2)
	var r1 := ms.settle_new(s1, 0)
	_check(r1.size() == 1 and r1[0][0][PuzzleModel.S_BROKEN] == 1 and ms.cy[r1[0][0][PuzzleModel.S_HEAVY]] == 6
			and (int(r1[0][1]) & PuzzleModel.F_BREAK) != 0, "важкий на полиці: ламається (F_BREAK), падає донизу")


func _with_rope(st: PackedInt32Array, idx: int, c: int) -> PackedInt32Array:
	var s := st.duplicate()
	s[idx] = c
	s[PuzzleModel.S_ROPE] = 1
	return s


## Фікстура обходу 2: канат 7 тайлів (ривок 8 дістає) — дозвільно розв'язок без каната, консервативно канат потрібен.
func _test_fixture_rope_dash() -> void:
	print("\n## Фікстура 2: ривок через канат 7")
	var r := F.chasm_rope7()
	var p := F.solve(r, PERM)
	_check(p.status == PuzzleSolver.STATUS_SOLVED and not F.uses_kind(p, PuzzleModel.A_GRIP),
			"дозвільно: розв'язок без хвату (%s L=%d %s)" % [p.status, p.length, " | ".join(p.describe())])
	var c := F.solve(r, CONS, PuzzleModel.BAN_GRIP)
	_check(c.status == PuzzleSolver.STATUS_UNSOLVABLE, "консервативно без хвату — не розв'язується (%s)" % c.status)


## Фікстура обходу 5: ящик у кімнаті старту ламає полицю замість важкого — без дії A_BREAK розв'язок є (поштовх ящика
## з F_BREAK); у справжньому «Провалля» ящика немає.
func _test_fixture_crate_breaks_shelf() -> void:
	print("\n## Фікстура 5: ящик ламає полицю")
	for mode: int in [CONS, PERM]:
		var s := F.solve(F.chasm_crate(), mode, PuzzleModel.BAN_BREAK)
		var pushed_break := false
		for step: Array in s.path():
			if step[1] != 0 and PuzzleModel.act_kind(step[1]) == PuzzleModel.A_PUSH \
					and (PuzzleModel.act_flags(step[1]) & PuzzleModel.F_BREAK) != 0:
				pushed_break = true
		_check(s.status == PuzzleSolver.STATUS_SOLVED and pushed_break, "%s: ящик ламає полицю (%s L=%d %s)" % [
				"дозвільно" if mode == PERM else "консервативно", s.status, s.length, " | ".join(s.describe())])


# --- Фікстури обходів -----------------------------------------------------------------

## Відкрита прірва в низ карти: важкий стрибає в неї й з'являється на голові легкого за лазом.
func _test_fixture_teleport() -> void:
	print("\n## Фікстура: прірва-телепорт")
	var r := F.rows(F.TELEPORT)
	var s := F.solve(r, PERM)
	_check(s.status == PuzzleSolver.STATUS_SOLVED and F.uses_kind(s, PuzzleModel.A_TELEPORT),
			"з прірвою — розв'язок через падіння на напарника (%s)" % " | ".join(s.describe()))
	var closed := F.set_cells(r, [[4, 5, "#"], [5, 5, "#"], [4, 6, "#"], [5, 6, "#"], [4, 7, "#"], [5, 7, "#"]])
	var s2 := F.solve(closed, PERM)
	_check(s2.status == PuzzleSolver.STATUS_UNSOLVABLE, "без прірви — не розв'язується (%s)" % s2.status)


## Отвір завширшки 1: ящик переїжджає його й лягає на той бік; якщо за отвором стіна — падає в отвір.
func _test_fixture_crate_over_hole() -> void:
	print("\n## Фікстура: ящик і отвір на 1 тайл")
	var r := F.rows(F.CRATE_HOLE)
	var walled := F.set_cells(r, [[8, 4, "#"]])
	for variant: Array in [[r, Vector2i(8, 4), "за отвором підлога — переїжджає"],
			[walled, Vector2i(7, 7), "за отвором стіна — падає"]]:
		for mode: int in [CONS, PERM]:
			var m := F.model(variant[0], mode)
			var dests: Array[Vector2i] = []
			for sc: Array in m.successors(m.start_state):
				if PuzzleModel.act_kind(sc[2]) == PuzzleModel.A_PUSH:
					var cc: int = sc[0][PuzzleModel.S_CRATES]
					dests.append(Vector2i(m.cx[cc], m.cy[cc]))
			var want: Vector2i = variant[1]
			_check(dests.has(want) and not dests.has(Vector2i(7, 7) if want != Vector2i(7, 7) else Vector2i(8, 4)),
					"%s (%s): ящик → %s" % [variant[2], "дозвільно" if mode == PERM else "консервативно", str(dests)])


## Ящик крізь двері важкої плити: двері, що зачинилися за важким, виштовхують ящик на дальній бік, важкий лишається перед
## ними — з одним ящиком на дві важкі плити розв'язку немає. Коли ящиків два, — є (другий тримає e).
func _test_fixture_crate_through_heavy_door() -> void:
	print("\n## Фікстура: ящик крізь двері важкої плити")
	var r := F.rows(F.CRATE_THROUGH_HEAVY_DOOR)
	for mode: int in [CONS, PERM]:
		var nm := "дозвільно" if mode == PERM else "консервативно"
		var s := F.solve(r, mode)
		_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: один ящик на дві важкі плити — не розв'язується (%s %s)" % [
				nm, s.status, " | ".join(s.describe())])
		var m := F.model(r, mode)
		var st := m.start_state.duplicate()
		st[PuzzleModel.S_HEAVY] = F.cell(m, 10, 3)
		st[PuzzleModel.S_CRATES] = F.cell(m, 11, 3)
		var dests: Array[String] = []
		for sc: Array in m.successors(st):
			if PuzzleModel.act_kind(sc[2]) == PuzzleModel.A_PUSH and PuzzleModel.act_actor(sc[2]) == PuzzleModel.HEAVY:
				var s2: PackedInt32Array = sc[0]
				dests.append("ящик (%d,%d) важкий (%d,%d)" % [m.cx[s2[PuzzleModel.S_CRATES]], m.cy[s2[PuzzleModel.S_CRATES]],
						m.cx[s2[PuzzleModel.S_HEAVY]], m.cy[s2[PuzzleModel.S_HEAVY]]])
		_check(dests.size() == 1 and dests[0].begins_with("ящик (13,3)") and m.cx[0] == 0 and _heavy_before_door(m, dests),
				"%s: важкий з e штовхає ящик — двері виштовхують ящик за A, важкий перед A (%s)" % [nm, dests])
		# Другий ящик ліворуч; над стартом стеля вища, щоб важкий перестрибував ящики
		var two := F.set_cells(r, [[5, 3, "O"], [1, 1, "."], [2, 1, "."], [3, 1, "."], [4, 1, "."]])
		var s2 := F.solve(two, mode)
		_check(s2.status == PuzzleSolver.STATUS_SOLVED, "%s: з двома ящиками розв'язується (%s)" % [nm, " | ".join(s2.describe())])


## Важкий після поштовху стоїть лівіше за двері A (x = 12): у рядку «ящик (..) важкий (x,y)».
func _heavy_before_door(_m: PuzzleModel, dests: Array[String]) -> bool:
	var tail := dests[0].get_slice("важкий (", 1)
	return int(tail.get_slice(",", 0)) < 12


## Піраміда крізь зачинені двері: без кільця (BAN_RING) не розв'язується в жодному режимі, з кільцем — розв'язується.
func _test_fixture_mount_through_door() -> void:
	print("\n## Фікстура: піраміда крізь зачинені двері")
	var r := F.rows(F.MOUNT_THROUGH_DOOR)
	for mode: int in [CONS, PERM]:
		var nm := "дозвільно" if mode == PERM else "консервативно"
		var s := F.solve(r, mode)
		_check(s.status == PuzzleSolver.STATUS_SOLVED, "%s: з кільцем розв'язується (%s)" % [nm, s.status])
		var sb := F.solve(r, mode, PuzzleModel.BAN_RING)
		_check(sb.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: без кільця — ні, піраміди крізь двері немає (%s %s)" % [
				nm, sb.status, " | ".join(sb.describe())])


# --- Дозвільний режим ------------------------------------------------------------

## На P4, «Кидку» й «Ліфті для силача» дозвільний пошук не знаходить коротшого розв'язку (обходу немає). «Кидок» і
## «Силач» — закриті обходи, знайдені розв'язувачем і підтверджені в Sim (tests/test_zones.gd,
## tests/test_room_lift_strongman.gd): легкий з лівої полиці ривком до правої платформи (другий кидок не потрібен) і
## легкий з уступу ривком на острів (піраміда не потрібна).
func _test_permissive_not_shorter() -> void:
	print("\n## Дозвільний режим не коротший (P4, «Кидок», «Силач»)")
	var throw_title := "room.throw.title"
	for mode: int in [CONS, PERM]:
		var t := F.solve_room(F.room_index(throw_title), mode)
		var throws := 0
		for step: Array in t.path():
			if step[1] != 0 and PuzzleModel.act_kind(step[1]) == PuzzleModel.A_THROW:
				throws += 1
		_check(t.status == PuzzleSolver.STATUS_SOLVED and t.length == 2 and throws == 2,
				"«Кидок» (%s): L=%d, кидків %d — обидві зірки кидком (%s)" % ["дозвільно" if mode == PERM else
				"консервативно", t.length, throws, " | ".join(t.describe())])
	var lift_title := "room.lift_strongman.title"
	var ls := F.solve_room(F.room_index(lift_title), PERM)
	var lc: PuzzleSolver = _cons[lift_title]
	_check(ls.status == PuzzleSolver.STATUS_SOLVED and ls.length >= lc.length,
			"«Силач»: дозвільно L=%d ≥ %d (%d мс; %s)" % [ls.length, lc.length, ls.msec, " | ".join(ls.describe())])
	for title: String in P4:
		var s := F.solve_room(F.room_index(title), PERM)
		var c: PuzzleSolver = _cons[title]
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length >= c.length,
				"%s: дозвільно L=%d ≥ %d (%d мс)" % [title, s.length, c.length, s.msec])


# --- Метрика --------------------------------------------------------------------

## Кроки розв'язку без ціни, які метрика все ж рахує рішеннями: кільце й подія механізму (EVENT_FLAGS). Верхня межа:
## кільце, без якого можна обійтися, метрика рішенням не рахує.
func _free_decisions(s: PuzzleSolver) -> int:
	var n := 0
	for step: Array in s.path():
		var a: int = step[1]
		if a == 0 or int(step[2]) != 0:
			continue
		if PuzzleModel.act_kind(a) == PuzzleModel.A_RING or PuzzleModel.act_flags(a) & PuzzleMetrics.EVENT_FLAGS:
			n += 1
	return n


## Метрика на всіх ручних кімнатах. Таблиця калібрування (docs/design/generator-p5.md; оцінки плейтестів): уроки й P4 —
## «легко», не складні, бал у [L, SCORE_MAX], L = ціна розв'язку (дій із ціною > 1 і подій без ціни в них немає), P = 0
## (кидок, удар пузом, піраміда — дієслова одного героя, а не властивості). Кімнати v2 — «цікаво / середньо» (плейтест 5),
## «Гарматне ядро II» — «думав 3+ хв»: воно складне й вище за всі інші, крім ручних складних кімнат ADR-0013 (F.HARD_ROOMS),
## які задумано складнішими. «Ліфт для силача» й «Провалля» строго вище за
## найскладніший урок / P4: їхня складність — у тому, хто що робить (вага, натяг), і це бачить P (механізми з порогом
## ваги: канат, полиця, ліфт).
func _test_metrics() -> void:
	print("\n## Метрика")
	var ms := {}
	var easy_max := 0.0
	for title: String in _cons:
		var s: PuzzleSolver = _cons[title]
		var m := PuzzleMetrics.compute(s)
		ms[title] = m
		print("  %-26s %s" % [title, m.summary()])
		for b in m.branches:
			print("      хибна гілка: ", b)
		if F.V2_ROOMS.has(title):
			# Кільце й подія механізму (люк, підкидання, злам полиці) — рішення без ціни (PuzzleMetrics._is_decision)
			var free := _free_decisions(s)
			_check(m.L >= 1 and m.L <= s.length + free, "%s: L=%d (рішень) ≤ ціни розв'язку %d + рішень без ціни %d" % [
					title, m.L, s.length, free])
			continue
		easy_max = maxf(easy_max, m.score)
		_check(m.L == s.length and m.score >= float(m.L) and m.score <= SCORE_MAX and not m.hard and m.P == 0,
				"%s: L=%d, бал %.1f у [L, %.0f], не складна, P=0" % [title, m.L, m.score, SCORE_MAX])
	var cb: PuzzleMetrics = ms.get("room.cannonball_v2.title")
	_check(cb != null and cb.hard and cb.L == 5, "«Гарматне ядро II»: складна, L=5 (ящик на противагу і з неї — два " +
			"використання ліфта, між ними рішення легкого; легкий сходить з плити й скидає ядро на дошку — рішення без ціни)")
	for title: String in ms:
		if title == "room.cannonball_v2.title":
			continue
		if F.HARD_ROOMS.has(title):
			# Ручна складна кімната (ADR-0013) — навпаки, складна й вища за «Ядро»
			var hm: PuzzleMetrics = ms[title]
			_check(cb != null and hm.hard and hm.score > cb.score, "%s (%.1f): складна й вища за «Гарматне ядро II» (%.1f)" % [
					title, hm.score, cb.score if cb else 0.0])
			continue
		_check(cb != null and cb.score > (ms[title] as PuzzleMetrics).score,
				"«Гарматне ядро II» (%.1f) вище за %s (%.1f)" % [cb.score if cb else 0.0, title,
				(ms[title] as PuzzleMetrics).score])
	_check(cb != null and cb.props.has("lift0") and cb.props.has("heavy_plateA"),
			"«Гарматне ядро II»: P — ліфт і важка плита (%s)" % [cb.props if cb else []])
	var want_props := {"room.lift_strongman.title": ["lift0", "rope0"], "room.chasm.title": ["rope0", "shelf0"]}
	for title: String in ["room.lift_strongman.title", "room.chasm.title"]:
		var m: PuzzleMetrics = ms.get(title)
		_check(m != null and m.score > easy_max and m.CA >= 2 and m.props == want_props[title],
				"%s: бал %.1f вищий за уроки й P4 (%.1f), CA=%d, P — %s" % [title, m.score if m else 0.0, easy_max,
				m.CA if m else 0, m.props if m else []])


## Що метрика рахує одним рішенням (PuzzleMetrics._is_decision): використання ліфта — одне рішення, хоч би скільки ходів
## ліфта воно мало; кільце, без якого легкому не дістати, — рішення (у розв'язувачі воно коштує 0); кільце, до якого легкий
## міг дійти, — ні.
func _test_metric_decisions() -> void:
	print("\n## Метрика: рішення ліфта й кільця")
	var lift := _solve_rows(GenAtoms.mini_room(GenAtoms.make("lift", null, {"rider": "light"})))
	var ml := PuzzleMetrics.compute(lift, false)
	_check(lift.status == PuzzleSolver.STATUS_SOLVED and lift.length >= 3 and ml.L == 1,
			"ліфт для легкого: %d ходів ліфта (ціна %d) — одне використання, L=%d" % [lift.length, lift.length, ml.L])
	for p: Dictionary in GenAtoms.variants("ring"):
		var ring := _solve_rows(GenAtoms.mini_room(GenAtoms.make("ring", null, p)))
		var mr := PuzzleMetrics.compute(ring, false)
		_check(ring.status == PuzzleSolver.STATUS_SOLVED and ring.length == 0 and mr.L == 1,
				"кільце %s: ціна %d, але без нього вежі не взяти — L=%d" % [p, ring.length, mr.L])
	# Кільце, до якого легкий міг дійти, — не рішення: у мінікімнаті кільця підлога перед приступкою (за щілиною над
	# дверима) досяжна ходою, а вежа й місце за нею — ні
	var rs := _solve_rows(GenAtoms.mini_room(GenAtoms.make("ring", null, {"space": 3})))
	var rm := rs.model
	var st0: PackedInt32Array = rs.path()[0][0]
	var walk_cell := 9 * rm.W + 11
	var tower_cell := 4 * rm.W + 14
	_check(not PuzzleMetrics._ring_needed(rm, st0, walk_cell) and PuzzleMetrics._ring_needed(rm, st0, tower_cell),
			"кільце: приземлення там, куди легкий доходить сам, — не рішення; на вежу — рішення")


func _solve_rows(rows: PackedStringArray) -> PuzzleSolver:
	var s := PuzzleSolver.new(PuzzleModel.new(LevelData.parse(rows), CONS, true, 0))
	s.max_states = 60000
	s.solve()
	return s


## Евристика A* — нижня межа: на кожному стані знайденого розв'язку h ≤ решти ціни.
func _test_heuristic() -> void:
	print("\n## Евристика")
	for title: String in _cons:
		var s: PuzzleSolver = _cons[title]
		var g := 0
		var ok := true
		for step: Array in s.path():
			g += int(step[2])
			if s.model.heuristic(step[0]) > s.length - g:
				ok = false
		_check(ok, "%s: h на розв'язку не більша за решту ціни" % title)


## Той самий пошук двічі дає той самий розв'язок (порядок дій і станів).
func _test_determinism() -> void:
	print("\n## Детермінізм")
	for title: String in ["room.swap.title", "room.counterweight.title", "room.chasm.title", "room.lift_strongman.title"]:
		var a := F.solve_room(F.room_index(title), CONS)
		var b := F.solve_room(F.room_index(title), CONS)
		_check(a.describe() == b.describe() and a.states.size() == b.states.size(),
				"%s: однаковий розв'язок і кількість станів" % title)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
