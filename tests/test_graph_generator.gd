extends SceneTree
## Генератор «граф спершу» (scripts/gen/graph_generator.gd, docs/design/generator-p5.md «Спринт: граф спершу»):
## детермінізм, кімнати розв'язні, розв'язок іде через задумані патерни, кожен патерн потрібен (нокаути), пул
## data/room_pool_graph.json вантажиться в гру після основного пулу з префіксом seed «G».
##
## Швидко (≈20 с): повторюваність плану й карти за seed, золотий хеш, дзеркало, повна генерація одного seed (розв'язок,
## патерни, дозвільний не коротший, нокаути), пул: формат, порядок у грі, кожна кімната розв'язна, дві перші генератор
## відтворює за seed і їхні патерни реалізовано; одна кімната пулу — виконання розв'язку в Sim.
## Повільно (DUO_SLOW_TESTS=1): кожна кімната пулу — відтворення за seed, патерни, виконання в Sim і дорогі фільтри;
## seed-и 1..GEN_SEEDS — кожна прийнята кімната реалізує всі свої патерни й проходить нокаути.
## Запуск: tools/test.sh

const PS := preload("res://tests/pool_sim.gd")

## Seed для швидкої повної генерації і його золотий хеш карти (RoomGenerator.rows_hash). Змінився генератор (VERSION) —
## перерахувати й оновити.
const GOLDEN_SEED := 6
const GOLDEN_HASH := "5d051f7e093fb3b2a1bc6443f7bc67f3"
## Seed-ів у повільній перевірці властивостей.
const GEN_SEEDS := 12
## Скільки кімнат пулу швидкий режим відтворює генератором за seed (повільний — усі).
const FAST_REGEN := 2
## Скільки кімнат у пулі «граф спершу» (5–8 за брифом спринту).
const POOL_MIN := 5
const POOL_MAX := 8

var failures := 0
var slow := OS.get_environment("DUO_SLOW_TESTS") == "1"


func _init() -> void:
	_test_plan_determinism()
	_test_mirror()
	_test_generate_seed()
	_test_pool_file()
	_test_pool_in_game()
	if slow:
		_test_pool_slow()
		_test_seeds_slow()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Той самий seed — той самий граф, карта й підпис; різні seed — різні карти.
func _test_plan_determinism() -> void:
	var texts: Array[String] = []
	for k in 2:
		var rng := RandomNumberGenerator.new()
		rng.seed = 77
		var t := ""
		for i in 6:
			var p := GraphGenerator.compose(rng)
			if p != null:
				t += "\n".join(GraphGenerator.render(p)) + "\n".join(GraphGenerator.graph_text(p)) + ",".join(p.rules)
		texts.append(t)
	_check(texts[0] == texts[1] and texts[0] != "", "план (граф і карта) за seed повторюється побайтово")
	var a := GraphGenerator.generate(GOLDEN_SEED, {"verify": false})
	var b := GraphGenerator.generate(GOLDEN_SEED, {"verify": false})
	_check(a.ok and b.ok and a.rows == b.rows and a.graph == b.graph,
			"generate(%d) без дорогих фільтрів повторюється побайтово" % GOLDEN_SEED)
	var c := GraphGenerator.generate(GOLDEN_SEED + 1, {"verify": false})
	_check(not c.ok or c.rows != a.rows, "інший seed — інша карта")
	if GOLDEN_HASH != "":
		_check(RoomGenerator.rows_hash(a.rows) == GOLDEN_HASH, "золотий хеш seed %d (VERSION %d)" % [GOLDEN_SEED,
				GraphGenerator.VERSION])
	else:
		print("  хеш seed %d: %s" % [GOLDEN_SEED, RoomGenerator.rows_hash(a.rows)])


func _test_mirror() -> void:
	var rows := PackedStringArray(["#####", "#1.2#", "#####"])
	_check(GraphGenerator.mirror_rows(rows) == PackedStringArray(["#####", "#2.1#", "#####"]), "дзеркало карти")
	_check(GraphGenerator.mirror_rows(GraphGenerator.mirror_rows(rows)) == rows, "подвійне дзеркало — та сама карта")


## Повна генерація: кімната розв'язна, розв'язок проходить через усі патерни, дозвільний не коротший, нокаути спрацьовують.
func _test_generate_seed() -> void:
	var r := GraphGenerator.generate(GOLDEN_SEED)
	_check(r.ok, "seed %d: кімнату знайдено" % GOLDEN_SEED)
	if not r.ok:
		return
	_check(RoomGenerator.check_l0(r.rows).is_empty(), "seed %d: структурні правила L0" % GOLDEN_SEED)
	var s := PuzzleSolver.solve_rows(r.rows, [], PuzzleModel.MODE_CONSERVATIVE)
	_check(s.status == PuzzleSolver.STATUS_SOLVED and s.length == r.length, "seed %d: консервативно розв'язна, ціна %d" % [
			GOLDEN_SEED, r.length])
	var real := GraphGenerator.realized(s, r.patterns)
	_check(real.missing.is_empty(), "seed %d: розв'язок проходить через усі патерни (%s)" % [GOLDEN_SEED,
			", ".join(real.kinds)])
	_check((real.kinds as PackedStringArray).size() >= GraphGenerator.MIN_PATTERNS, "seed %d: патернів ≥ %d" % [
			GOLDEN_SEED, GraphGenerator.MIN_PATTERNS])
	_check(GraphGenerator.verify_room(r.rows, s, r.patterns) == "",
			"seed %d: дозвільний не коротший, без кидка / ящиків / кожних дверей не розв'язується" % GOLDEN_SEED)
	_check((r.metrics as PuzzleMetrics).L >= GraphGenerator.MIN_L, "seed %d: L ≥ %d" % [GOLDEN_SEED, GraphGenerator.MIN_L])


## Файл пулу «граф спершу»: формат RoomPool, префікс G, 5–8 кімнат, кожна розв'язна й реалізує свої патерни.
func _test_pool_file() -> void:
	var pool := RoomPool.load_file(RoomPool.GRAPH_PATH)
	_check(pool.errors.is_empty(), "пул %s без помилок" % RoomPool.GRAPH_PATH)
	_check(pool.size() >= POOL_MIN and pool.size() <= POOL_MAX, "у пулі %d кімнат (%d–%d)" % [pool.size(), POOL_MIN,
			POOL_MAX])
	_check(pool.seed_prefix == "G" and pool.gen_version == GraphGenerator.VERSION, "префікс G, версія генератора %d" %
			GraphGenerator.VERSION)
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(RoomPool.GRAPH_PATH))
	var by_seed := {}
	if raw is Dictionary:
		for e: Dictionary in raw.rooms:
			by_seed[int(e.seed)] = e
	for i in pool.size():
		var e: Dictionary = pool.rooms[i]
		var s := PuzzleSolver.solve_rows(e.rows, e.latch, PuzzleModel.MODE_CONSERVATIVE)
		_check(s.status == PuzzleSolver.STATUS_SOLVED, "G%d: розв'язна (%s)" % [e.seed, s.status])
		_check(PuzzleMetrics.compute(s, false).L >= GraphGenerator.MIN_L, "G%d: L ≥ %d" % [e.seed, GraphGenerator.MIN_L])
		_check(by_seed.has(int(e.seed)) and (by_seed[int(e.seed)].graph as Array).size() > 0,
				"G%d: у записі є граф залежностей" % e.seed)
		_check(by_seed.has(int(e.seed)) and (by_seed[int(e.seed)].patterns as Array).size() >= GraphGenerator.MIN_PATTERNS,
				"G%d: у записі ≥ %d патернів" % [e.seed, GraphGenerator.MIN_PATTERNS])
		# Патерни в клітинках відтворює генератор із seed: план і карта мають збігтися із записом (швидко — дві кімнати)
		if not slow and i >= FAST_REGEN:
			continue
		var r := GraphGenerator.generate(int(e.seed))
		_check(r.ok and r.rows == e.rows, "G%d: генератор відтворює карту за seed" % e.seed)
		if r.ok and s.status == PuzzleSolver.STATUS_SOLVED:
			var real := GraphGenerator.realized(s, r.patterns)
			_check(real.missing.is_empty(), "G%d: патерни в розв'язку (%s)" % [e.seed, ", ".join(real.kinds)])


## У грі: основний пул, за ним «граф спершу»; назва — той самий ключ із seed «G…»; одна кімната виконується в Sim.
func _test_pool_in_game() -> void:
	var base := RoomPool.load_file()
	var graph := RoomPool.load_file(RoomPool.GRAPH_PATH)
	var pool := RoomPool.load_file()
	pool.append_pool(RoomPool.load_file(RoomPool.GRAPH_PATH))
	_check(pool.size() == base.size() + graph.size(), "у грі обидва пули: %d + %d" % [base.size(), graph.size()])
	_check(Rooms.total(pool) == Rooms.count() + base.size() + graph.size(), "кімнат у грі разом із пулами")
	if graph.size() == 0:
		return
	var gi := Rooms.count() + base.size()
	_check(Rooms.is_generated(gi, pool) and Rooms.seed_text(gi, pool) == "G%d" % graph.seed_of(0),
			"перша графова кімната йде після основного пулу, seed «G%d»" % graph.seed_of(0))
	if base.size() > 0:
		_check(Rooms.seed_text(Rooms.count(), pool) == str(base.seed_of(0)), "основний пул — seed без префікса")
	var title := TranslationServer.translate(Rooms.GENERATED_TITLE_KEY).format({"seed": Rooms.seed_text(gi, pool)})
	_check(title.contains("G%d" % graph.seed_of(0)), "назва з ключа %s містить seed з префіксом: «%s»" % [
			Rooms.GENERATED_TITLE_KEY, title])
	_check(Rooms.load_any(gi, pool).errors.is_empty(), "графова кімната вантажиться в LevelData")
	var e: Dictionary = graph.rooms[0]
	var res: PS.Result = PS.play_rows(e.rows, e.latch)
	_check(res.ok, "G%d: розв'язок у Sim завершує кімнату (%d кроків Sim)%s" % [e.seed, res.ticks,
			"" if res.ok else ": " + res.failed_what])
	_check(res.ok and PS.replay_completes(e.rows, e.latch, res.log), "G%d: повтор журналу вводу теж завершує" % e.seed)


func _test_pool_slow() -> void:
	var pool := RoomPool.load_file(RoomPool.GRAPH_PATH)
	for i in pool.size():
		var e: Dictionary = pool.rooms[i]
		var res: PS.Result = PS.play_rows(e.rows, e.latch)
		_check(res.ok, "G%d: розв'язок у Sim завершує кімнату%s" % [e.seed, "" if res.ok else ": " + res.failed_what])
		var r := GraphGenerator.generate(int(e.seed))
		var s := PuzzleSolver.solve_rows(e.rows, e.latch, PuzzleModel.MODE_CONSERVATIVE)
		if r.ok and s.status == PuzzleSolver.STATUS_SOLVED:
			_check(GraphGenerator.verify_room(e.rows, s, r.patterns) == "", "G%d: дорогі фільтри (дозвільний, нокаути)" %
					e.seed)


func _test_seeds_slow() -> void:
	var found := 0
	for seed in range(1, GEN_SEEDS + 1):
		var r := GraphGenerator.generate(seed)
		if not r.ok:
			continue
		found += 1
		var s := PuzzleSolver.solve_rows(r.rows, [], PuzzleModel.MODE_CONSERVATIVE)
		_check(GraphGenerator.realized(s, r.patterns).missing.is_empty() and
				GraphGenerator.verify_room(r.rows, s, r.patterns) == "", "seed %d: патерни й нокаути" % seed)
	_check(found * 2 >= GEN_SEEDS, "кімнату знайдено хоча б для половини seed: %d з %d" % [found, GEN_SEEDS])


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)
