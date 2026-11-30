extends SceneTree
## Бібліотека атомів генератора P5 (scripts/gen/atoms.gd, docs/design/generator-p5.md «Атоми v2»): кожен атом з усіма
## варіантами параметрів — карта коректна, порти стандартні, мінікімната (старт + атом + вихід) розв'язна консервативно,
## кожна оголошена ключова дія необхідна (з забороною BAN_* розв'язку немає ні консервативно, ні дозвільно), дозвільний
## пошук не коротший, бюджет воріт і механізми P збігаються з моделлю, детермінізм. Sim-сценарії: канат і ліфт для
## важкого — задуманий розв'язок проходиться в грі, а без ключової дії — ні (звірка розв'язувача з Sim); важка плита —
## ящик із плити крізь двері не проходить (сходинка), а без сходинки двері викидають його на дальній бік.

const D := preload("res://tests/sim_drive.gd")
const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const T := LevelData.TILE
## Ліміт станів розв'язувача (як у тестах розв'язувача).
const LIMIT := 60000
## Бюджет часу консервативного розв'язку мінікімнати, мс (реально до ~50 мс; запас — щоб ловити регресії швидкодії,
## бо композитор розв'язуватиме тисячі спроб).
const TIME_MS := 500

var failures := 0


func _init() -> void:
	_test_structure()
	_test_solvable_and_keys()
	_test_join_and_relabel()
	_test_star_spots()
	_test_crate_pass()
	_test_determinism()
	_test_sim_rope()
	_test_sim_lift_heavy()
	_test_sim_heavy_plate()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Структура ------------------------------------------------------------------

## Карта атома коректна, порти стандартні (отвір заввишки 2 над твердою підлогою на краю), літери лише a/e/A,
## ящики й ворота — як оголошено.
func _test_structure() -> void:
	print("\n## Структура атомів")
	_check(GenAtoms.KINDS.size() >= 6, "атомів щонайменше 6 (%d)" % GenAtoms.KINDS.size())
	for kind: String in GenAtoms.KINDS:
		_check(GenAtoms.variants(kind).size() >= 2, "%s: щонайменше 2 варіанти" % kind)
		for p: Dictionary in GenAtoms.variants(kind):
			var a := GenAtoms.make(kind, null, p)
			var nm := "%s %s" % [kind, p]
			var w := a.width()
			_check(a.rows.size() > 0 and Array(a.rows).all(func(r: String) -> bool: return r.length() == w),
					"%s: карта прямокутна %d×%d" % [nm, w, a.height()])
			_check(_port_ok(a, 0, a.in_y) and _port_ok(a, w - 1, a.out_y),
					"%s: порти — отвір заввишки 2 над підлогою (вхід рядок %d, вихід %d)" % [nm, a.in_y, a.out_y])
			var lvl := LevelData.parse(a.rows)
			_check(lvl.errors.is_empty(), "%s: атом розбирається без помилок %s" % [nm, lvl.errors])
			_check(lvl.crate_cells.size() == a.crates_own, "%s: ящиків в атомі %d" % [nm, a.crates_own])
			_check(_letters_only_a(a.rows), "%s: лише літера a (a, e, A) — композитор перейменовує" % nm)
			_check(a.key_bans.size() > 0 and a.aha != "", "%s: оголошено ключову дію й «ага»" % nm)
			var room := GenAtoms.mini_room(a)
			var rl := LevelData.parse(room)
			_check(rl.errors.is_empty() and rl.stars.size() == 1, "%s: мінікімната розбирається, зірка одна" % nm)
			var m := PuzzleModel.new(rl, CONS, true, 0)
			_check(m.n_gates == a.gates, "%s: воріт моделі %d = оголошено %d" % [nm, m.n_gates, a.gates])


## Колонка x атома: на рядку y і над ним повітря, під ним тверде.
func _port_ok(a: GenAtoms.Atom, x: int, y: int) -> bool:
	if y < 1 or y + 1 >= a.height():
		return false
	return a.rows[y][x] == "." and a.rows[y - 1][x] == "." and a.rows[y + 1][x] == "#"


func _letters_only_a(rows: PackedStringArray) -> bool:
	for line in rows:
		for ch in "bcdfghBCD":
			if line.contains(ch):
				return false
	return true


# --- Розв'язність і ключові дії --------------------------------------------------------

## Мінікімната кожного варіанта розв'язна консервативно в межах бюджету; без кожної ключової дії — ні (обидва режими);
## дозвільний пошук не знаходить коротшого; механізми P атома — ті, що рахує метрика.
func _test_solvable_and_keys() -> void:
	print("\n## Мінікімнати: розв'язність, ключові дії, дозвільний режим")
	for kind: String in GenAtoms.KINDS:
		for p: Dictionary in GenAtoms.variants(kind):
			var a := GenAtoms.make(kind, null, p)
			var nm := "%s %s" % [kind, p]
			var room := GenAtoms.mini_room(a)
			var s := _solve(room, CONS, 0)
			print("  %-44s %s L=%d станів=%d %d мс  %s" % [nm, s.status, s.length, s.states.size(), s.msec,
					" | ".join(s.describe())])
			_check(s.status == PuzzleSolver.STATUS_SOLVED, "%s: розв'язна консервативно" % nm)
			if s.status != PuzzleSolver.STATUS_SOLVED:
				continue
			_check(s.msec <= TIME_MS, "%s: за %d мс (бюджет %d)" % [nm, s.msec, TIME_MS])
			_check(s.settle_overflows == 0, "%s: осідання сходиться" % nm)
			for ban: int in a.key_bans:
				for mode: int in [CONS, PERM]:
					var sb := _solve(room, mode, ban)
					_check(sb.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: без ключової дії (BAN %d) %s — %s" % [nm, ban,
							"дозвільно" if mode == PERM else "консервативно", sb.status])
			if s.length > 0:
				var sp := _solve(room, PERM, 0, s.length - 1)
				_check(sp.status == PuzzleSolver.STATUS_NONE_WITHIN,
						"%s: дозвільно коротшого за %d немає (%s %s)" % [nm, s.length, sp.status, " | ".join(sp.describe())])
			var mt := PuzzleMetrics.compute(s, false)
			for mech: String in a.mechs:
				_check(mt.props.any(func(pr: String) -> bool: return pr.begins_with(mech)),
						"%s: механізм %s працює в розв'язку (P: %s)" % [nm, mech, mt.props])
			_check(mt.P == a.mechs.size(), "%s: P = %d (оголошено %s)" % [nm, mt.P, a.mechs])


# --- Шов і літери -------------------------------------------------------------------

func _test_join_and_relabel() -> void:
	print("\n## Шов і перейменування літер")
	var a := GenAtoms.make("throw", null, {"gap": 2})
	var b := GenAtoms.make("rope", null, {"len": 10})
	var rows := GenAtoms.join([a, b])
	_check(rows.size() > 0 and rows[0].length() == a.width() + 1 + b.width(), "шов — один стовпчик між частинами")
	# Вихід «кидка» (рядок 10) і вхід «каната» (рядок 2) вирівняно на одному рядку
	var sy := a.out_y - mini(0, a.out_y - b.in_y)
	var seam := a.width()
	var seam_ok := true
	for y in rows.size():
		var want := "." if (y == sy or y == sy - 1) else "#"
		seam_ok = seam_ok and rows[y][seam] == want
	_check(seam_ok, "шов: тверде від стелі до підлоги, отвір заввишки 2 на рядку порту")
	_check(rows[sy][seam - 1] == "." and rows[sy][seam + 1] == "." and rows[sy + 1][seam - 1] == "#" \
			and rows[sy + 1][seam + 1] == "#", "по обидва боки шва — спільна підлога на рядку порту")
	var lift := GenAtoms.make("lift", null, {"rider": "light"})
	var re := GenAtoms.relabel(lift.rows, 2)
	var joined := "".join(re)
	_check(not joined.contains("a") and not joined.contains("A") and joined.contains("c") and joined.contains("C"),
			"relabel: a/A → c/C")
	var hp := GenAtoms.relabel(GenAtoms.make("heavy_plate", null, {"dist": 3, "crate": "own"}).rows, 1)
	_check("".join(hp).contains("f") and "".join(hp).contains("B") and not "".join(hp).contains("e"),
			"relabel: важка плита e → f, двері A → B")
	_check(LevelData.parse(re).errors.is_empty(), "перейменований атом розбирається")


# --- Зірка й ящик-транзит --------------------------------------------------------------

## Зірка в star_spot — на ланцюжку: клітинка порожня, мінікімната з зіркою там (вихід без зірки) розв'язна з тією самою
## ціною, що й із зіркою біля виходу (зірка — не окрема вежа), а без ключової дії — ні.
func _test_star_spots() -> void:
	print("\n## Зірка в атомі")
	for kind: String in GenAtoms.KINDS:
		for p: Dictionary in GenAtoms.variants(kind):
			var a := GenAtoms.make(kind, null, p)
			if a.star_spot.x < 0:
				continue
			var nm := "%s %s" % [kind, p]
			_check(a.rows[a.star_spot.y][a.star_spot.x] == ".", "%s: клітинка зірки порожня" % nm)
			var room := _star_room(a)
			var s0 := _solve(GenAtoms.mini_room(a), CONS, 0)
			var s := _solve(room, CONS, 0)
			_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == s0.length,
					"%s: із зіркою в атомі ціна та сама (%d = %d)" % [nm, s.length, s0.length])
			var sb := _solve(room, CONS, a.key_bans[0])
			_check(sb.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: без ключової дії зірки не взяти (%s)" % [nm, sb.status])


## Мінікімната з зіркою в star_spot атома, вихід без зірки.
func _star_room(a: GenAtoms.Atom) -> PackedStringArray:
	var b := GenAtoms.Atom.new()
	b.rows = GenAtoms.with_star(a)
	b.in_y = a.in_y
	b.out_y = a.out_y
	return GenAtoms.join([GenAtoms.start_pad(a.crates_in), b, GenAtoms.exit_pad(false)])


## Атоми з crate_pass: ящик зі старту йде крізь атом на важку плиту за ним (так композитор дає ящику дві ролі). Розв'язно,
## ключові дії атома необхідні в обох режимах, дозвільно не коротше, і ящик має щонайменше дві ролі (X ≥ 1).
func _test_crate_pass() -> void:
	print("\n## Ящик крізь атом (crate_pass)")
	var n := 0
	for kind: String in GenAtoms.KINDS:
		for p: Dictionary in GenAtoms.variants(kind):
			var a := GenAtoms.make(kind, null, p)
			if not a.crate_pass:
				continue
			n += 1
			var nm := "%s %s" % [kind, p]
			_check(not a.crate_free and a.crates_in == 0 and a.crates_own == 0, "%s: транзитний атом без своїх ящиків" % nm)
			var hp := GenAtoms.make("heavy_plate", null, {"dist": 3, "crate": "in"})
			hp.rows = GenAtoms.relabel(hp.rows, 1)
			var room := GenAtoms.join([GenAtoms.start_pad(1), a, hp, GenAtoms.exit_pad()])
			var s := _solve(room, CONS, 0)
			_check(s.status == PuzzleSolver.STATUS_SOLVED, "%s: ящик доходить крізь атом до важкої плити (%s)" % [nm,
					" | ".join(s.describe())])
			if s.status != PuzzleSolver.STATUS_SOLVED:
				continue
			var mt := PuzzleMetrics.compute(s, false)
			_check(mt.X >= 1, "%s: у ящика дві ролі, X = %d" % [nm, mt.X])
			for ban: int in a.key_bans:
				for mode: int in [CONS, PERM]:
					_check(_solve(room, mode, ban).status == PuzzleSolver.STATUS_UNSOLVABLE,
							"%s: з ящиком ключова дія (BAN %d) необхідна (%s)" % [nm, ban, "дозвільно" if mode == PERM else "консервативно"])
			var sp := _solve(room, PERM, 0, s.length - 1)
			_check(sp.status == PuzzleSolver.STATUS_NONE_WITHIN, "%s: з ящиком дозвільно коротшого немає (%s)" % [nm, sp.status])
	_check(n >= 2, "транзитних варіантів щонайменше 2 (%d)" % n)


# --- Детермінізм -------------------------------------------------------------------

func _test_determinism() -> void:
	print("\n## Детермінізм")
	for kind: String in GenAtoms.KINDS:
		var seen := {}
		var same := true
		for seed in [1, 2, 3, 4, 5, 6, 7, 8]:
			var r1 := RandomNumberGenerator.new()
			r1.seed = seed
			var r2 := RandomNumberGenerator.new()
			r2.seed = seed
			var a1 := GenAtoms.make(kind, r1)
			var a2 := GenAtoms.make(kind, r2)
			same = same and a1.rows == a2.rows and a1.params == a2.params and r1.state == r2.state
			seen[var_to_str(a1.params)] = true
			_check(GenAtoms.variants(kind).has(a1.params), "%s seed %d: параметри — один із варіантів" % [kind, seed])
		_check(same, "%s: той самий seed — та сама карта й параметри" % kind)
		_check(seen.size() >= 2, "%s: різні seed дають різні варіанти (%d)" % [kind, seen.size()])
		var p: Dictionary = GenAtoms.variants(kind)[0]
		var s1 := _solve(GenAtoms.mini_room(GenAtoms.make(kind, null, p)), CONS, 0)
		var s2 := _solve(GenAtoms.mini_room(GenAtoms.make(kind, null, p)), CONS, 0)
		_check(s1.describe() == s2.describe() and s1.states.size() == s2.states.size(),
				"%s: розв'язувач на мінікімнаті — той самий розв'язок і кількість станів" % kind)


# --- Sim: канат ---------------------------------------------------------------------

## Мінікімната каната (10 тайлів): старт (колонки 0–3), шов (4), атом з колонки 5. Зона T — колонки 6–7, канат — 8–17
## (рядок 4, легкий стоїть ногами на верху рядка 4), дальній край з плитою a — 18–21, сходи — 22–25, вихід — 28–29.
func _test_sim_rope() -> void:
	print("\n## Sim: канат (розв'язувач каже L=1, хват — ключова дія)")
	var room := GenAtoms.mini_room(GenAtoms.make("rope", null, {"len": 10}))
	var w := Sim.new(LevelData.parse(room))
	D.settle(w, 5)
	var h := w.players[Sim.HEAVY]
	var l := w.players[Sim.LIGHT]
	D.go(w, h, 4.0 * T, 300)
	D.go(w, l, 7.6 * T, 400)
	D.go(w, h, 6.3 * T, 300)
	var hold := {"action": true}
	w.step([hold, {}])
	_check(w.rope_taut[0], "важкий у зоні T тримає X — канат натягнутий")
	D.go(w, l, 20.5 * T, 900, hold)
	_check(w.letter_pressed(0) and absf(D.feet_row(l) - 4.0) < 0.05,
			"легкий канатом перейшов прірву й стоїть на плиті a (двері A на дні відчинені)")
	_check(D.go(w, h, 25.5 * T, 1500) and absf(D.feet_row(h) - 4.0) < 0.05,
			"важкий упав у прірву, пройшов двері й зійшов сходами до виходу атома")
	D.go(w, l, 27.5 * T, 900)
	D.go(w, h, 29.2 * T, 600)
	D.go(w, l, 28.3 * T, 600)
	D.settle(w, 10)
	_check(w.completed, "обидва у виході: мінікімнату пройдено")
	# Без хвату (BAN_GRIP: розв'язку немає): легкий ступає на провислий канат і падає на дно прірви
	var w2 := Sim.new(LevelData.parse(room))
	D.settle(w2, 5)
	var l2 := w2.players[Sim.LIGHT]
	D.place(l2, 7.5 * T, 3.0 * T)
	D.run(w2, 240, [{}, {"move_x": 1.0}])
	_check(D.feet_row(l2) > 9.5, "без натягу легкий падає з каната на дно прірви (ноги на рядку %.1f)" % D.feet_row(l2))
	# «По низу» (плейтест: «легкий може зайти по низу так само як і важкий»): шлях важкого прірва → двері A → сходи
	# легкому без плити закритий — двері A на дні тримає лише плита a на дальньому краї, куди легкий дістається лише
	# натягнутим канатом. Обидва в прірві йдуть праворуч (з підстрибуванням біля стіни) і впираються в двері.
	var h2 := w2.players[Sim.HEAVY]
	D.place(h2, 12.5 * T, 10.0 * T)
	D.settle(w2, 30)
	D.go(w2, l2, 24.5 * T, 900)
	D.go(w2, h2, 24.5 * T, 900)
	D.settle(w2, 60)
	_check(not w2.letter_pressed(0) and D.cx_tiles(l2) < 18.0 and D.cx_tiles(h2) < 18.0,
			"без каната «по низу» не пройти: обидва в прірві перед дверима A (легкий x=%.2f, важкий x=%.2f)" % [
			D.cx_tiles(l2), D.cx_tiles(h2)])


# --- Sim: ліфт для важкого --------------------------------------------------------------

## Мінікімната ліфта для важкого (ящик в атомі): атом з колонки 5. Ящик — колонка 6, противага v — 7–8 (урівень з
## підлогою, ноги на верху рядка 10), u — 10–15, вежа — 16 (ноги на верху рядка 6, h 4), вихід — 23–24.
func _test_sim_lift_heavy() -> void:
	print("\n## Sim: ліфт для важкого (розв'язувач: ящик на v, легкий на ящику, важкий угору)")
	var room := GenAtoms.mini_room(GenAtoms.make("lift", null, {"rider": "heavy", "crate": "own"}))
	var w := Sim.new(LevelData.parse(room))
	D.settle(w, 5)
	var h := w.players[Sim.HEAVY]
	var l := w.players[Sim.LIGHT]
	var c := w.crates[0]
	D.go(w, h, 6.9 * T, 400)
	D.go(w, h, 5.5 * T, 200)
	D.settle(w, 90)
	_check(absf(D.feet_row(c) - 12.0) < 0.05 and w.lift_offset[0] < -31.0,
			"важкий заштовхнув ящик на v: противага внизу, порожня u угорі")
	D.go(w, l, 7.7 * T, 400)
	D.settle(w, 30)
	_check(absf(D.feet_row(l) - 11.0) < 0.05, "легкий стоїть на ящику в колодязі")
	D.go(w, h, 9.5 * T, 400)
	D.hop(w, h, 1.0)
	D.go(w, h, 15.4 * T, 400)
	_check(absf(D.feet_row(h) - 8.0) < 0.05 and w.lift_offset[0] < -31.0,
			"важкий на u, і вона лишається вгорі: легкий + ящик (3) > важкий (2)")
	D.hop(w, h, 1.0)
	_check(absf(D.feet_row(h) - 6.0) < 0.05, "важкий з u застрибнув на вежу h 4")
	D.go(w, h, 18.5 * T, 400)
	D.go(w, l, 9.5 * T, 400)
	D.hop(w, l, 1.0)
	D.go(w, l, 15.4 * T, 400)
	D.hop(w, l, 1.0)
	D.go(w, l, 22.5 * T, 600)
	D.go(w, h, 24.2 * T, 600)
	D.go(w, l, 23.3 * T, 600)
	D.settle(w, 10)
	_check(w.completed, "легкий сам (порожня u угорі) теж на вежі; обидва у виході")
	# Без легкого на ящику: важкий на u — рівновага (2 = 2), вежа на 4 вище, не дістає
	var w2 := Sim.new(LevelData.parse(room))
	D.settle(w2, 5)
	var h2 := w2.players[Sim.HEAVY]
	D.go(w2, h2, 6.9 * T, 400)
	D.go(w2, h2, 9.5 * T, 400)
	D.hop(w2, h2, 1.0)
	D.go(w2, h2, 15.4 * T, 400)
	D.settle(w2, 90)
	_check(absf(w2.lift_offset[0]) < 0.5, "ящик сам — лише рівновага: u з важким осіла до рівноваги")
	for i in 3:
		D.hop(w2, h2, 1.0)
		D.go(w2, h2, 15.4 * T, 200)
	_check(D.feet_row(h2) > 9.5, "з рівноваги важкий на вежу не дістає (ноги на рядку %.1f)" % D.feet_row(h2))


# --- Sim: важка плита ------------------------------------------------------------------

## Важка плита без сходинки (так атом був зібраний спершу): важкий заштовхує ящик на e і штовхає далі, сам стає на e.
## Щойно він сходить з плити, двері зачиняються й викидають ящик із прорізу на дальній бік (ближній зайнятий важким),
## важкий лишається перед дверима. Так ящик проходив двері одним поштовхом (фікстура CRATE_THROUGH_HEAVY_DOOR у
## tests/solver_fixtures.gd — та сама поведінка в моделі).
const HEAVY_PLATE_FLAT: Array[String] = [
	"#####################",
	"#####.......#..######",
	"#...........A.....EE#",
	"#21....O..e.A....*EE#",
	"#####################",
]


## Атом з усіма варіантами: ящик на плиті, важкий штовхає далі — ящик упирається в сходинку й лишається на e, двері
## відчинені, обидва проходять. Плюс поведінка Sim без сходинки (HEAVY_PLATE_FLAT).
func _test_sim_heavy_plate() -> void:
	print("\n## Sim: важка плита (ящик крізь двері не проходить)")
	var lvl := LevelData.parse(PackedStringArray(HEAVY_PLATE_FLAT))
	var w := Sim.new(lvl)
	D.settle(w, 5)
	var h := w.players[Sim.HEAVY]
	var c := w.crates[0]
	D.go(w, h, 6.0 * T + 6.0, 300)
	D.run(w, 300, [{"move_x": 1.0}, {}])
	D.settle(w, 30)
	_check(D.cx_tiles(c) > 13.0 and D.cx_tiles(h) < 12.0 and not w.door_open[0],
			"без сходинки: двері викинули ящик на дальній бік (x %.1f), важкий перед дверима (x %.1f)" % [D.cx_tiles(c),
			D.cx_tiles(h)])
	for p: Dictionary in GenAtoms.variants("heavy_plate"):
		var room := GenAtoms.mini_room(GenAtoms.make("heavy_plate", null, p))
		var rl := LevelData.parse(room)
		var w2 := Sim.new(rl)
		D.settle(w2, 5)
		var h2 := w2.players[Sim.HEAVY]
		var l2 := w2.players[Sim.LIGHT]
		var c2 := w2.crates[0]
		var plate: Vector2i = rl.plates[0].cell
		var door_x: int = rl.doors[0].x
		D.go(w2, h2, (rl.crate_cells[0].x - 1) * T + 6.0, 400)
		D.run(w2, 400, [{"move_x": 1.0}, {}])
		D.settle(w2, 30)
		_check(absf(D.cx_tiles(c2) - (plate.x + 0.5)) < 0.3 and w2.door_open[0],
				"%s: ящик уперся в сходинку й лишився на e (x %.2f), двері відчинені" % [p, D.cx_tiles(c2)])
		D.go(w2, h2, (door_x + 3.5) * T, 600)
		D.go(w2, l2, (door_x + 2.5) * T, 600)
		_check(D.cx_tiles(h2) > door_x + 1 and D.cx_tiles(l2) > door_x + 1,
				"%s: обидва пройшли двері (важкий x %.1f, легкий x %.1f)" % [p, D.cx_tiles(h2), D.cx_tiles(l2)])


# --- Допоміжне ------------------------------------------------------------------------

func _solve(rows: PackedStringArray, mode: int, ban: int, bound := -1) -> PuzzleSolver:
	var s := PuzzleSolver.new(PuzzleModel.new(LevelData.parse(rows), mode, true, ban))
	s.max_states = LIMIT
	s.cost_bound = bound
	s.solve()
	return s


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
