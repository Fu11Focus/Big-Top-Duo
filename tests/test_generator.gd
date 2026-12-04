extends SceneTree
## Композитор кімнат генератора P5 (scripts/gen/room_generator.gd, docs/design/generator-p5.md, ітерація 3): золоті seed
## (хеш карти), той самий seed — та сама кімната, властивості згенерованих кімнат (карта розбирається, L0, розв'язна, бал
## такий, як повідомлено, дозвільно не коротше), композиція (ліміти літер і ліфтів, «ага» не повторюються, зірка в атомі,
## ланцюжок ящика). Швидкий режим — без дорогих фільтрів (verify = false) і з 2 спробами; повна генерація «складної»
## кімнати (секунди на seed) — лише з DUO_SLOW_TESTS=1 і в tools/gen_report.gd (розділ gen).

const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
## Золоті seed швидкого режиму: seed → md5 карти. Хеш міняється разом із RoomGenerator.GEN_VERSION чи GenAtoms.VERSION —
## тоді оновити тут (і перевірити, що зміна навмисна).
const GOLDEN := {
	8: "ca91a7c62171441e49c8a7930bf0232f",
	9: "e511e880983b1cc0368788da2994125f",
	11: "ea926a52d9e53c15ae2f991d08e13e55",
}
## Золотий seed повного режиму (DUO_SLOW_TESTS=1): «складна» кімната за ціллю за замовчуванням. До GEN_VERSION 3 це був
## seed 5 (кімната з ящиком крізь ліфт для легкого — у Sim нерозв'язна, generator-p5.md, ітерація 4); тепер seed 5 «складної»
## не дає, а seed 2 дає за ≈3 с, і його розв'язок проходиться в Sim (tests/test_generated_rooms.gd, той самий виконавець).
const GOLDEN_HARD := {2: "4101945039c413e2aed20ca479c50099"}
## Seed для властивостей (швидкий режим): кімнати, що проходять і дозвільну перевірку.
const PROPS_SEEDS: Array[int] = [8, 11]
## Кімната з дозвільним обходом «ящик з майданчика назад» (у GEN_VERSION 2 це був швидкий seed 17, раніше 9): ліфт для
## легкого, за ним майданчик з ящиком, далі кидок і важка плита. Легкий заштовхує ящик з майданчика назад на плиту ліфта
## (двері тримає ящик) — дозвільно розв'язок коротший, повний фільтр кімнату відкидає. З GEN_VERSION 3 ліфт не транзитний,
## і серед швидких seed 1–56 такої кімнати немає, тож вона складена тут явно, як її склав би композитор.
const BYPASS_PLAN: Array[Dictionary] = [
	{"kind": "lift", "params": {"rider": "light"}},
	{"kind": "depot"},
	{"kind": "throw", "params": {"gap": 2}, "star": true},
	{"kind": "heavy_plate", "params": {"dist": 3, "crate": "in"}},
]
## Seed для перевірки композиції (лише складання карти, без розв'язувача).
const COMPOSE_SEEDS := 60

var failures := 0


func _init() -> void:
	_test_golden()
	_test_repeatable()
	_test_properties()
	_test_composition()
	_test_variety()
	_test_l0()
	if OS.get_environment("DUO_SLOW_TESTS") == "1":
		_test_hard_full()
	else:
		print("\n(повна генерація «складної» кімнати — з DUO_SLOW_TESTS=1)")
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Швидкий режим: будь-який бал, 2 спроби, без дорогих фільтрів.
func _fast() -> Dictionary:
	var t := RoomGenerator.target_range(0.0, 1000.0, 2)
	t.verify = false
	return t


func _test_golden() -> void:
	print("\n## Золоті seed (швидкий режим)")
	for seed: int in GOLDEN.keys():
		var r := RoomGenerator.generate(seed, _fast())
		var h := RoomGenerator.rows_hash(r.rows)
		_check(r.ok and h == GOLDEN[seed], "seed %d: хеш карти %s (очікується %s)" % [seed, h, GOLDEN[seed]])
		_check(r.version == RoomGenerator.GEN_VERSION and r.atoms_version == GenAtoms.VERSION and r.seed == seed,
				"seed %d: у виводі версії композитора й атомів і seed" % seed)


func _test_repeatable() -> void:
	print("\n## Той самий seed — та сама кімната")
	for seed: int in [8, 11]:
		var a := RoomGenerator.generate(seed, _fast())
		var b := RoomGenerator.generate(seed, _fast())
		_check(a.rows == b.rows and a.solution == b.solution and a.score == b.score and a.attempt == b.attempt,
				"seed %d: карта, розв'язок, бал і спроба збігаються" % seed)
	var c := RoomGenerator.generate(9, _fast())
	var d := RoomGenerator.generate(11, _fast())
	_check(c.rows != d.rows, "різні seed — різні карти")


## Кімната розбирається, проходить L0, розв'язна консервативно з тією самою ціною й балом; дозвільно коротшого немає.
func _test_properties() -> void:
	print("\n## Властивості згенерованих кімнат")
	for seed in PROPS_SEEDS:
		var r := RoomGenerator.generate(seed, _fast())
		_check(r.ok, "seed %d: кімнату згенеровано" % seed)
		if not r.ok:
			continue
		var rows: PackedStringArray = r.rows
		var lvl := LevelData.parse(rows)
		_check(lvl.errors.is_empty(), "seed %d: карта розбирається %s" % [seed, lvl.errors])
		_check(RoomGenerator.check_l0(rows).is_empty(), "seed %d: L0 %s" % [seed, RoomGenerator.check_l0(rows)])
		var s := _solve(rows, CONS, -1)
		_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == r.length, "seed %d: розв'язна, ціна %d = %d" % [seed,
				s.length, r.length])
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		var mt := PuzzleMetrics.compute(s, false)
		_check(mt.score == r.score and mt.D == 0.0, "seed %d: бал %.1f як повідомлено, приманок немає" % [seed, mt.score])
		var t0 := Time.get_ticks_msec()
		var sp := _solve(rows, PERM, s.length - 1)
		_check(sp.status == PuzzleSolver.STATUS_NONE_WITHIN, "seed %d: дозвільно коротшого за %d немає (%s, %d мс)" % [seed,
				s.length, sp.status, Time.get_ticks_msec() - t0])
	var plan := _bypass_plan()
	var sb := _solve(plan.rows, CONS, -1)
	var why := RoomGenerator._verify(plan, sb)
	_check(sb.status == PuzzleSolver.STATUS_SOLVED and why == "perm",
			"кімната «ящик з майданчика назад»: розв'язна, але дорогий фільтр її відкидає (%s)" % why)


## Композиція на багатьох seed (без розв'язувача): ліміти літер, ліфтів і воріт; кожне «ага» раз; зірка одна й у атомі з
## місцем для зірки; у ланцюжку ящика транзитні атоми й споживач з ящиком з входу; детермінізм складання.
func _test_composition() -> void:
	print("\n## Композиція (%d seed)" % COMPOSE_SEEDS)
	var ok_all := true
	var chains := 0
	var kinds := {}
	for seed in COMPOSE_SEEDS:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = seed
		var plan := RoomGenerator._compose(rng)
		var plan2 := RoomGenerator._compose(rng2)
		if plan.is_empty():
			continue
		var rows: PackedStringArray = plan.rows
		var atoms: Array = plan.atoms
		var lvl := LevelData.parse(rows)
		var ids: Array[String] = []
		var letters := 0
		var stars_in_atoms := 0
		for a: Dictionary in atoms:
			kinds[a.kind] = true
			ids.append(RoomGenerator._aha_id(a.kind, a.params))
			if a.letter >= 0:
				letters += 1
			if a.star:
				stars_in_atoms += 1
		var uniq := true
		for i in ids.size():
			if ids.find(ids[i]) != i:
				uniq = false
		var gates := 0
		for a: Dictionary in atoms:
			gates += GenAtoms.make(a.kind, null, a.params).gates
		var good: bool = plan2.rows == rows and atoms.size() >= RoomGenerator.ATOMS_MIN \
				and atoms.size() <= RoomGenerator.ATOMS_MAX and letters <= RoomGenerator.MAX_LETTERS \
				and lvl.lifts.size() <= RoomGenerator.MAX_LIFTS and gates <= PuzzleCore.MAX_GATES and uniq \
				and lvl.stars.size() == 1 and stars_in_atoms == 1 and RoomGenerator.check_l0(rows).is_empty()
		if plan.chain:
			chains += 1
			good = good and _chain_ok(atoms, int(plan.start_crates))
		if not good:
			ok_all = false
			printerr("  seed %d: %s" % [seed, atoms])
	_check(ok_all, "усі плани: ліміти, «ага» раз, зірка в атомі, L0, ланцюжок ящика, детермінізм складання")
	_check(chains >= COMPOSE_SEEDS / 2, "ланцюжок ящика в більшості планів (%d з %d)" % [chains, COMPOSE_SEEDS])
	_check(kinds.size() == GenAtoms.KINDS.size(), "трапляються всі види атомів (%d)" % kinds.size())


## Ланцюжок: ящик зі старту (чи з майданчика за першим атомом) іде крізь 1–2 транзитні атоми до споживача з ящиком з
## входу; інших споживачів з входу немає.
func _chain_ok(atoms: Array, start_crates: int) -> bool:
	var first := 0
	if start_crates == 0:
		var depot := atoms.find_custom(func(a: Dictionary) -> bool: return a.depot_before)
		if depot != 1:
			return false
		first = 1
	var consumers := 0
	var i := first
	while i < atoms.size():
		var a: Dictionary = atoms[i]
		var at := GenAtoms.make(a.kind, null, a.params)
		if at.crates_in > 0:
			consumers += 1
			if i == first:
				return false
		elif consumers == 0 and not at.crate_pass:
			return false
		i += 1
	return consumers == 1


## Різноманіття: повтор виду атома (ліфт для легкого й для важкого) знижує бал вибору на REPEAT_PENALTY за повтор, на бал
## метрики не впливає; з двох кандидатів з рівним балом метрики обирається той, де види не повторюються.
func _test_variety() -> void:
	print("\n## Різноманіття атомів")
	var two_lifts := [{"kind": "lift", "params": {"rider": "light"}}, {"kind": "throw", "params": {}},
			{"kind": "lift", "params": {"rider": "heavy"}}]
	var distinct := [{"kind": "lift", "params": {"rider": "light"}}, {"kind": "throw", "params": {}},
			{"kind": "heavy_plate", "params": {}}]
	_check(RoomGenerator.kind_repeats(two_lifts) == 1 and RoomGenerator.kind_repeats(distinct) == 0,
			"повтор виду: два ліфти — 1, різні види — 0")
	_check(RoomGenerator.rank_score(15.0, two_lifts) == 15.0 - RoomGenerator.REPEAT_PENALTY
			and RoomGenerator.rank_score(15.0, distinct) == 15.0, "бал вибору: мінус штраф за кожен повтор виду")
	_check(RoomGenerator.rank_score(14.0, distinct) > RoomGenerator.rank_score(16.0, two_lifts),
			"кімната з різними видами (14) обходить кімнату з двома ліфтами (16)")
	for seed in PROPS_SEEDS:
		var r := RoomGenerator.generate(seed, _fast())
		_check(r.ok and r.rank == RoomGenerator.rank_score(r.score, r.atoms),
				"seed %d: у виводі бал метрики %.1f і бал вибору %.1f" % [seed, r.score, r.rank])


## L0 ловить зіпсовані карти.
func _test_l0() -> void:
	print("\n## L0")
	var r := RoomGenerator.generate(8, _fast())
	var rows: PackedStringArray = r.rows
	_check(RoomGenerator.check_l0(rows).is_empty(), "згенерована карта проходить L0")
	var no_star := PackedStringArray()
	for line in rows:
		no_star.append(line.replace("*", "."))
	_check(not RoomGenerator.check_l0(no_star).is_empty(), "без зірки — порушення")
	var holey := rows.duplicate()
	holey[holey.size() - 1] = "." + holey[holey.size() - 1].substr(1)
	_check(not RoomGenerator.check_l0(holey).is_empty(), "дірка в рамці — порушення")
	# Прибрати першу плиту: її двері лишаються без плити
	var lone := PackedStringArray()
	var removed := false
	for line in rows:
		var l2 := line
		if not removed:
			for ch in "abcdefgh":
				var i := l2.find(ch)
				if i >= 0:
					l2 = l2.substr(0, i) + "." + l2.substr(i + 1)
					removed = true
					break
		lone.append(l2)
	_check(removed and not RoomGenerator.check_l0(lone).is_empty(), "двері без плити — порушення")


## Повна генерація «складної» кімнати: золотий seed, бал ≥ 13, жорсткі умови, дорогі фільтри пройдено.
func _test_hard_full() -> void:
	print("\n## Повна генерація «складної» (DUO_SLOW_TESTS)")
	for seed: int in GOLDEN_HARD.keys():
		var r := RoomGenerator.generate(seed)
		var h := RoomGenerator.rows_hash(r.rows)
		var mt: PuzzleMetrics = r.metrics
		_check(r.ok and h == GOLDEN_HARD[seed], "seed %d: хеш %s (очікується %s), %d мс" % [seed, h, GOLDEN_HARD[seed],
				r.stats.msec])
		_check(r.ok and mt.hard and r.score >= RoomGenerator.HARD_MIN_SCORE and r.stats.verified >= 1,
				"seed %d: бал %.1f ≥ %.0f, жорсткі умови, дорогі фільтри пройдено" % [seed, r.score,
				RoomGenerator.HARD_MIN_SCORE])


## Карта й атоми BYPASS_PLAN, складені як у RoomGenerator._compose (літери по черзі, зірка в атомі).
func _bypass_plan() -> Dictionary:
	var parts: Array = [GenAtoms.start_pad(0)]
	var atoms: Array = []
	var letter := 0
	for p: Dictionary in BYPASS_PLAN:
		if p.kind == "depot":
			parts.append(RoomGenerator._depot(1))
			continue
		var a := GenAtoms.make(p.kind, null, p.params)
		var b := GenAtoms.Atom.new()
		b.rows = GenAtoms.relabel(GenAtoms.with_star(a) if p.get("star", false) else a.rows, letter)
		b.in_y = a.in_y
		b.out_y = a.out_y
		letter += 1
		parts.append(b)
		atoms.append({"kind": a.kind, "params": a.params, "key_bans": a.key_bans})
	parts.append(GenAtoms.exit_pad(false))
	return {"rows": GenAtoms.join(parts), "atoms": atoms}


func _solve(rows: PackedStringArray, mode: int, bound: int) -> PuzzleSolver:
	var s := PuzzleSolver.new(PuzzleModel.new(LevelData.parse(rows), mode, true, 0))
	s.max_states = RoomGenerator.PERM_LIMIT
	s.cost_bound = bound
	s.solve()
	return s


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
