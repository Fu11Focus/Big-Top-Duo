extends SceneTree
## Абстрактна модель і розв'язувач P5, ітерація 1 (docs/design/generator-p5.md): чи відтворює модель
## розв'язність, довжини, ключові кроки й відомі обходи ручних кімнат v1 (уроки + P4 + P4b). Кімнати — із
## замороженого корпусу V1Corpus (scripts/gen/v1_corpus.gd): гра їх більше не має, модель поки знає лише механіки v1.
## Важкі доведення на кімнатах P4b (хвилини) — у tools/gen_report.gd, не тут:
## godot --headless --path . --script res://tools/gen_report.gd

const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
const P4: Array[String] = ["room.swap.title", "room.ticket.title", "room.counterweight.title", "room.trust.title"]
const P4B: Array[String] = ["room.two_trips.title", "room.cannonball.title"]
## «Два рейси» v1 (до 2026-11-27): шлюз D із 4 брам, гиря в руках. Історична фікстура: на ній модель знаходить
## обхід «естафета в прорізі + гиря-сходинка» (підтверджено в Sim), на «Двох рейсах» v2 (корпус V1Corpus) — ні.
const TT_V1: Array[String] = [
	"##################################################",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################...........#",
	"#.................####################........EE.#",
	"#.................####################........EE.#",
	"#.................####################......######",
	"#.................#.#.#.#............#......######",
	"####..............#.#.#.#............#......######",
	"#..B..............D.D.D.D............C......######",
	"#*.B.b.12.O..d....D.D.D.D........c...C......######",
	"##########B########################..#############",
	"##########B########################..#############",
	"##########B#######################################",
	"##########B#######################################",
	"##########B#######################################",
	"##################################################",
]
## Бюджет часу на кімнату, мс: реальний час із запасом ×2 (уроки й P4 — до ~0.1 с, P4b — до ~3 с), щоб тест ловив
## регресії швидкодії розв'язувача.
const TIME_MS := 500
const TIME_P4B_MS := 6000
## Ліміт станів для «не розв'язується» (повний перебір із відсівом евристикою).
const LIMIT := 60000
## «Помітно нижче» в калібруванні метрики: різниця балів, більша за один зайвий крок чи одну дію вдвох.
const SCORE_GAP := 3.0

var failures := 0
var _cons := {}   # назва кімнати → PuzzleSolver (консервативний розв'язок)


func _init() -> void:
	_test_all_conservative()
	_test_lessons_need_precision()
	_test_lesson_key_steps()
	_test_p4b_lengths()
	_test_tt_key_step()
	_test_fixture_tt_v1_relay()
	_test_fixture_two_gates()
	_test_fixture_stack()
	_test_fixture_teleport()
	_test_fixture_crate_over_hole()
	_test_corpus_sealed_bell()
	_test_permissive_not_shorter()
	_test_metrics()
	_test_heuristic()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Розв'язність ---------------------------------------------------------------

## Усі кімнати корпусу v1 (V1Corpus, заморожений до кроку 2 розв'язувача, ADR-0010) розв'язні в консервативному режимі (задумані дії, уступи з EXPECT; кидок, ритм
## і удар пузом по афіші — precision, дозволені), у межах бюджету часу.
func _test_all_conservative() -> void:
	print("\n## Консервативний режим: усі кімнати")
	for i in V1Corpus.count():
		var title := V1Corpus.title(i)
		var s := _solve_room(i, CONS)
		_cons[title] = s
		var budget := TIME_P4B_MS if P4B.has(title) else TIME_MS
		print("  %-26s %s L=%d станів=%d %d мс  %s" % [title, s.status, s.length, s.states.size(), s.msec,
				" | ".join(s.describe())])
		_check(s.status == PuzzleSolver.STATUS_SOLVED, "%s розв'язна" % title)
		_check(s.msec <= budget, "%s за %d мс (бюджет %d)" % [title, s.msec, budget])


## Уроки «Підкидна дошка» й «Кидок» без дій precision не розв'язуються, з ними — так (вище).
func _test_lessons_need_precision() -> void:
	print("\n## Уроки потребують precision")
	for title: String in ["room.seesaw.title", "room.throw.title"]:
		var s := _solve(_rows(title), _latch(title), CONS, false, 0)
		_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s без precision — не розв'язується (%s)" % [title, s.status])


## Без дії, якої вчить урок, — не розв'язується.
func _test_lesson_key_steps() -> void:
	print("\n## Ключові кроки уроків")
	var cases := [["room.seesaw.title", PuzzleModel.BAN_SEESAW, "дошки"], ["room.throw.title", PuzzleModel.BAN_THROW, "кидка"],
			["room.whip.title", PuzzleModel.BAN_WHIP, "батога"]]
	for c: Array in cases:
		var s := _solve(_rows(c[0]), _latch(c[0]), CONS, true, c[1])
		_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s без %s — не розв'язується (%s)" % [c[0], c[2], s.status])


# --- P4b ------------------------------------------------------------------------

## Довжини P4b: «Гарматне ядро» 7±1 — задуманий розв'язок (підкидання важкого видно в кроці поштовху ящика:
## «⇒ launch(H)»). «Два рейси» v2 — задуманий розв'язок L 5–8 з батогом з прорізу C (ящик з c за яму).
func _test_p4b_lengths() -> void:
	print("\n## Довжини P4b")
	var cb: PuzzleSolver = _cons["room.cannonball.title"]
	_check(absi(cb.length - 7) <= 1, "«Гарматне ядро»: L=%d (7±1)" % cb.length)
	var tt: PuzzleSolver = _cons["room.two_trips.title"]
	_check(tt.length >= 5 and tt.length <= 8 and _uses(tt, PuzzleModel.F_DOORWAY),
			"«Два рейси»: L=%d (5–8), з батогом з прорізу" % tt.length)


## «Два рейси» v2: без батога з прорізу (ключовий крок, «ага») не розв'язується ні консервативно, ні дозвільно:
## гиря замурована, ящик крізь яму перед C інакше не перенести, естафета й предмет у прорізі не допомагають.
func _test_tt_key_step() -> void:
	print("\n## «Два рейси»: ключовий крок")
	for mode: int in [CONS, PERM]:
		var s := _solve(_rows("room.two_trips.title"), _latch("room.two_trips.title"), mode, true,
				PuzzleModel.BAN_WHIP_DOORWAY)
		_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "без батога з прорізу (%s) — не розв'язується (%s, %d мс)" % [
				"дозвільно" if mode == PERM else "консервативно", s.status, s.msec])


## Історичний обхід v1: модель знаходить L=4 естафетою в прорізі C без батога з прорізу (ящик тримає шлюз
## на d, гиря їде в руках і стає сходинкою; підтверджено в Sim до переробки).
func _test_fixture_tt_v1_relay() -> void:
	print("\n## Фікстура: «Два рейси» v1, естафета")
	var s := _solve(PackedStringArray(TT_V1), ["b"], CONS, true, 0)
	_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == 4 and not _uses(s, PuzzleModel.F_DOORWAY),
			"v1: обхід L=%d без батога з прорізу знайдено (%s)" % [s.length, " | ".join(s.describe())])


# --- Фікстури старих обходів -------------------------------------------------------

## «Два рейси» v1 зі шлюзом із 2 брам: заклинювання (тримачі в брамах, важкий з гирею з плити проходить
## останнім) знаходиться; з 4 брамами — ні. Перевіряємо на рівні дії зі стану «усе біля шлюзу».
func _test_fixture_two_gates() -> void:
	print("\n## Фікстура: шлюз із 2 брам")
	var rows := PackedStringArray(TT_V1)
	var two := _set_cells(rows, [[22, 12, "."], [22, 13, "."], [22, 14, "."], [22, 15, "."],
			[24, 12, "."], [24, 13, "."], [24, 14, "."], [24, 15, "."]])
	for variant: Array in [[two, true, "2 брами"], [rows, false, "4 брами (фінал)"]]:
		var m := V1Corpus.model(PackedStringArray(variant[0]), ["b"], PERM)
		var st := m.start_state.duplicate()
		st[PuzzleModel.S_BELL] = 15 * m.W + 13   # гиря на d
		st[PuzzleModel.S_CRATES] = 15 * m.W + 16  # ящик перед шлюзом
		st[PuzzleModel.S_HEAVY] = 15 * m.W + 14
		st[PuzzleModel.S_LIGHT] = 15 * m.W + 12
		var wedge := false
		for sc: Array in m.successors(st):
			if PuzzleModel.act_kind(sc[2]) == PuzzleModel.A_WEDGE:
				wedge = true
		_check(wedge == variant[1], "%s: заклинювання %s" % [variant[2], "знайдено" if variant[1] else "не знайдено"])


## Ціль на h6, у кімнаті ящик і гиря: дозвільний режим знаходить стос «гиря на ящику», консервативний —
## ні; без стосу не розв'язується й дозвільно.
func _test_fixture_stack() -> void:
	print("\n## Фікстура: стос на h6")
	var rows := PackedStringArray([
		"####################",
		"#..................#",
		"#..................#",
		"#..................#",
		"#..................#",
		"#............EE....#",
		"#............EE....#",
		"#..........#########",
		"#..........#########",
		"#..........#########",
		"#..........#########",
		"#..........#########",
		"#.1*2.O.W..#########",
		"####################",
	])
	var perm := _solve(rows, [], PERM, true, 0)
	_check(perm.status == PuzzleSolver.STATUS_SOLVED and _uses_kind(perm, PuzzleModel.A_STACK),
			"дозвільно: розв'язок через стос (%s, %s)" % [perm.status, " | ".join(perm.describe())])
	var cons := _solve(rows, [], CONS, true, 0)
	_check(cons.status == PuzzleSolver.STATUS_UNSOLVABLE, "консервативно: стосу немає — не розв'язується (%s)" % cons.status)
	var nostack := _solve(rows, [], PERM, true, PuzzleModel.BAN_STACK)
	_check(nostack.status == PuzzleSolver.STATUS_UNSOLVABLE, "дозвільно без стосу — не розв'язується (%s)" % nostack.status)


## Відкрита прірва в низ карти: важкий стрибає в неї й з'являється на голові легкого за лазом.
func _test_fixture_teleport() -> void:
	print("\n## Фікстура: прірва-телепорт")
	var rows := PackedStringArray([
		"##################",
		"#........#.......#",
		"#........#.......#",
		"#........#...EE..#",
		"#.12.......*.EE..#",
		"####..############",
		"####..############",
		"####..############",
	])
	var s := _solve(rows, [], PERM, true, 0)
	_check(s.status == PuzzleSolver.STATUS_SOLVED and _uses_kind(s, PuzzleModel.A_TELEPORT),
			"з прірвою — розв'язок через падіння на напарника (%s)" % " | ".join(s.describe()))
	var closed := _set_cells(rows, [[4, 5, "#"], [5, 5, "#"], [4, 6, "#"], [5, 6, "#"], [4, 7, "#"], [5, 7, "#"]])
	var s2 := _solve(closed, [], PERM, true, 0)
	_check(s2.status == PuzzleSolver.STATUS_UNSOLVABLE, "без прірви — не розв'язується (%s)" % s2.status)


## Отвір завширшки 1 (правило 4 puzzles-p4b.md, перевірено в Sim): ящик переїжджає його й лягає на той бік,
## а не падає; якщо за отвором стіна — падає в отвір. Перевіряємо наступників зі старту.
func _test_fixture_crate_over_hole() -> void:
	print("\n## Фікстура: ящик і отвір на 1 тайл")
	var rows := PackedStringArray([
		"####################",
		"#..................#",
		"#..................#",
		"#..................#",
		"#.1.2.O............#",
		"#######.############",
		"#######.############",
		"#######.############",
		"####################",
	])
	var walled := _set_cells(rows, [[8, 4, "#"]])
	for variant: Array in [[rows, Vector2i(8, 4), "за отвором підлога — переїжджає"],
			[walled, Vector2i(7, 7), "за отвором стіна — падає"]]:
		for mode: int in [CONS, PERM]:
			var m := V1Corpus.model(PackedStringArray(variant[0]), [], mode)
			var dests: Array[Vector2i] = []
			for sc: Array in m.successors(m.start_state):
				if PuzzleModel.act_kind(sc[2]) == PuzzleModel.A_PUSH:
					var cc: int = sc[0][PuzzleModel.S_CRATES]
					dests.append(Vector2i(m.cx[cc], m.cy[cc]))
			var want: Vector2i = variant[1]
			_check(dests.has(want) and not dests.has(Vector2i(7, 7) if want != Vector2i(7, 7) else Vector2i(8, 4)),
					"%s (%s): ящик → %s" % [variant[2], "дозвільно" if mode == PERM else "консервативно", str(dests)])


## Замурована гиря корпусу v1 (V1Corpus.kettlebell_sealed) = кімната без гирі, метрика не рахує її приманкою: лише W,
## оточений з 4 боків твердими тайлами, а не дверима чи афішею. Без W (гиря в руках) і з вільною W — не замурована.
## У корпусі так записано «Два рейси» й «Квиток».
func _test_corpus_sealed_bell() -> void:
	print("\n## Корпус v1: замурована гиря")
	var cases := [
		[["#######", "###...#", "##W####", "###12.#", "#######"], true, "W у суцільній масі"],
		[["#######", "#.....#", "#.W...#", "#.12..#", "#######"], false, "W на підлозі"],
		[["#######", "###...#", "##WA###", "###12.#", "#######"], false, "поруч двері"],
		[["#######", "###...#", "##WP###", "###12.#", "#######"], false, "поруч афіша"],
		[["#######", "###...#", "#######", "###12.#", "#######"], false, "без W (гиря в руках)"],
	]
	for c: Array in cases:
		var rows := PackedStringArray(c[0])
		var m := V1Corpus.model(rows, [], CONS)
		_check(V1Corpus.kettlebell_sealed(m.level, m.bell_cell) == c[1], "замурована гиря: %s — %s" % [c[2], c[1]])
	for title: String in ["room.two_trips.title", "room.ticket.title"]:
		var i := V1Corpus.index(title)
		var m := V1Corpus.model(V1Corpus.rows(i), V1Corpus.latch(i), CONS)
		_check(V1Corpus.kettlebell_sealed(m.level, m.bell_cell), "%s: гиря замурована" % title)


# --- Дозвільний режим ------------------------------------------------------------

## На фінальних кімнатах дозвільний пошук не знаходить коротшого розв'язку. P4 — повний пошук;
## «Два рейси» — доведення A* «коротшого за L немає» (межа L − 1). «Гарматне ядро» — tools/gen_report.gd.
func _test_permissive_not_shorter() -> void:
	print("\n## Дозвільний режим не коротший")
	for title: String in P4:
		var s := _solve(_rows(title), _latch(title), PERM, true, 0)
		var c: PuzzleSolver = _cons[title]
		print("  %-26s дозвільно L=%d (%d мс), консервативно L=%d" % [title, s.length, s.msec, c.length])
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length >= c.length,
				"%s: дозвільно L=%d ≥ %d" % [title, s.length, c.length])
	var tt: PuzzleSolver = _cons["room.two_trips.title"]
	var b := _solve(_rows("room.two_trips.title"), _latch("room.two_trips.title"), PERM, true, 0, true, tt.length - 1)
	print("  «Два рейси» дозвільно з межею %d: %s (%d мс)" % [tt.length - 1, b.status, b.msec])
	_check(b.status == PuzzleSolver.STATUS_NONE_WITHIN, "«Два рейси»: дозвільно коротшого за %d немає" % tt.length)


# --- Метрика --------------------------------------------------------------------

## Калібрування метрики на плейтестах (docs/design/generator-p5.md, «Метрика складності»): уроки й P4 —
## «занадто легко» (плейтест 2), «Два рейси» v2 — «дуже легко» (плейтест 4), «Гарматне ядро» — «складніше
## й цікаво» (плейтест 3). Порядок балів: уроки й P4 < «Два рейси» < «Гарматне ядро», і «Ядро» помітно вище
## (на SCORE_GAP). Жорсткі умови «складної» кімнати виконує лише «Ядро». Друкуємо всі 13 кімнат.
func _test_metrics() -> void:
	print("\n## Метрика")
	var ms := {}
	for i in V1Corpus.count():
		var title := V1Corpus.title(i)
		var s: PuzzleSolver = _cons[title]
		var m := PuzzleMetrics.compute(s)
		ms[title] = m
		print("  %-26s %s" % [title, m.summary()])
		for b in m.branches:
			print("      хибна гілка: ", b)
		for wrn in m.warnings:
			print("      увага: ", wrn)
	var tt: PuzzleMetrics = ms["room.two_trips.title"]
	var cb: PuzzleMetrics = ms["room.cannonball.title"]
	for title: String in ms:
		if P4B.has(title):
			continue
		var m: PuzzleMetrics = ms[title]
		_check(m.score < tt.score, "бал %s (%.1f) < «Два рейси» (%.1f)" % [title, m.score, tt.score])
		_check(m.score + SCORE_GAP <= cb.score, "бал %s (%.1f) помітно < «Гарматне ядро» (%.1f)" % [title, m.score, cb.score])
		_check(not m.hard, "%s не складна (%s)" % [title, ", ".join(m.hard_missing)])
	_check(tt.score + SCORE_GAP <= cb.score, "бал «Два рейси» (%.1f) помітно < «Гарматне ядро» (%.1f)" % [tt.score, cb.score])
	_check(not tt.hard and tt.hard_missing.has("CA<%d" % PuzzleMetrics.HARD_MIN_APART),
			"«Два рейси» не складна: немає злагодженості на відстані (%s)" % ", ".join(tt.hard_missing))
	_check(cb.hard, "«Гарматне ядро» складна (L=%d X=%d CA=%d)" % [cb.L, cb.X, cb.CA])


## Евристика A* — нижня межа: на кожному стані знайденого розв'язку h ≤ решти ціни (інакше пошук міг би пропустити
## коротший розв'язок чи хибно сказати «не розв'язується»). І не слабшає: на старті P4b щонайменше 3 (облік
## перенесень предметів, дверей і підйому ящика над дошкою, docs/design/generator-p5.md).
func _test_heuristic() -> void:
	print("\n## Евристика")
	for i in V1Corpus.count():
		var title := V1Corpus.title(i)
		var s: PuzzleSolver = _cons[title]
		var g := 0
		var ok := true
		for step: Array in s.path():
			g += int(step[2])
			if s.model.heuristic(step[0]) > s.length - g:
				ok = false
		_check(ok, "%s: h на розв'язку не більша за решту ціни" % title)
	for title: String in P4B:
		var s: PuzzleSolver = _cons[title]
		var h0 := s.model.heuristic(s.model.start_state)
		_check(h0 >= 3 and h0 <= s.length, "%s: h на старті %d (3…L=%d)" % [title, h0, s.length])


## Той самий пошук двічі дає той самий розв'язок (порядок дій і станів).
func _test_determinism() -> void:
	print("\n## Детермінізм")
	var a := _solve(_rows("room.trust.title"), [], CONS, true, 0)
	var b := _solve(_rows("room.trust.title"), [], CONS, true, 0)
	_check(a.describe() == b.describe() and a.states.size() == b.states.size(), "«Довіра»: однаковий розв'язок і кількість станів")


# --- Допоміжне ------------------------------------------------------------------

func _solve_room(i: int, mode: int) -> PuzzleSolver:
	return _solve(V1Corpus.rows(i), V1Corpus.latch(i), mode, true, 0)


func _solve(rows: PackedStringArray, latch: Array, mode: int, precision: bool, ban: int, body_hold := true,
		bound := -1) -> PuzzleSolver:
	var m := V1Corpus.model(rows, latch, mode, precision, ban)
	m.body_hold = body_hold
	var s := PuzzleSolver.new(m)
	s.max_states = LIMIT
	s.cost_bound = bound
	s.solve()
	return s


func _index(title: String) -> int:
	for i in V1Corpus.count():
		if V1Corpus.title(i) == title:
			return i
	return -1


func _rows(title: String) -> PackedStringArray:
	return V1Corpus.rows(_index(title))


func _latch(title: String) -> Array:
	return V1Corpus.latch(_index(title))


func _set_cells(rows: PackedStringArray, cells: Array) -> PackedStringArray:
	var out := rows.duplicate()
	for c: Array in cells:
		var line: String = out[c[1]]
		out[c[1]] = line.substr(0, c[0]) + String(c[2]) + line.substr(c[0] + 1)
	return out


## Чи є в розв'язку дія з прапорцем.
func _uses(s: PuzzleSolver, flag: int) -> bool:
	for step: Array in s.path():
		if PuzzleModel.act_flags(step[1]) & flag:
			return true
	return false


func _uses_kind(s: PuzzleSolver, kind: int) -> bool:
	for step: Array in s.path():
		if step[1] != 0 and PuzzleModel.act_kind(step[1]) == kind:
			return true
	return false


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
