extends SceneTree
## Генератор «граф спершу» (scripts/gen/graph_generator.gd, docs/design/generator-p5.md «Спринт: граф спершу»):
## детермінізм, кімнати розв'язні, розв'язок іде через задумані патерни, кожен патерн потрібен (нокаути), цеглинки
## словника v2 (піраміда, кільце, канат до зірки), дві складності, пули data/room_pool_graph.json (середній, seed «G…») і
## data/room_pool_graph_hard.json (складний, seed «H…») вантажаться в гру після основного пулу.
##
## Швидко (≈1 хв): повторюваність плану й карти за seed (обидві складності), золотий хеш, дзеркало, повна генерація одного
## seed (розв'язок, патерни, дозвільний не коротший, нокаути); цеглинки піраміда й кільце: план, розв'язок через цеглинку,
## нокаут ключової дії; кільце — ще й виконання в Sim (новий крок виконавця); канат до зірки; профілі складності; пули:
## формат, порядок у грі, висота ≤ MAX_ROWS, кожна кімната розв'язна, складні — «складні» з балом ≥ 13, дві перші кімнати
## середнього пулу генератор відтворює за seed і їхні патерни реалізовано; одна кімната кожного пулу — виконання в Sim.
## Повільно (DUO_SLOW_TESTS=1): кожна кімната обох пулів — відтворення за seed, патерни, виконання в Sim і дорогі фільтри;
## піраміда — виконання в Sim; seed-и 1..GEN_SEEDS — кожна прийнята кімната реалізує всі свої патерни й проходить нокаути.
## Запуск: tools/test.sh

const PS := preload("res://tests/pool_sim.gd")

## Seed для швидкої повної генерації і його золотий хеш карти (RoomGenerator.rows_hash). Змінився генератор (VERSION) —
## перерахувати й оновити.
const GOLDEN_SEED := 6
const GOLDEN_HASH := "0b84371ed79f8f5da8c6e174ae2f2c9c"
## Seed-ів у повільній перевірці властивостей.
const GEN_SEEDS := 12
## Скільки кімнат пулу швидкий режим відтворює генератором за seed (повільний — усі).
const FAST_REGEN := 2
## Скільки кімнат у пулі «граф спершу» (5–8 за брифом спринту).
const POOL_MIN := 5
const POOL_MAX := 8
## Seed RNG і скільки планів compose перебрати, шукаючи цеглинку (план з цеглинкою, розв'язний через неї).
const BRICK_RNG_SEED := 11
const BRICK_PLANS := 60
## Скільки кімнат складного пулу швидкий режим розв'язує (кожна — секунди; повільний — усі).
const FAST_HARD := 2
## Компактність (плейтест 9): seed-и RNG і скільки планів compose з кожного перевірити (план дешевий, без розв'язувача).
const COMPACT_SEEDS := 12
const COMPACT_PLANS := 25

var failures := 0
var slow := OS.get_environment("DUO_SLOW_TESTS") == "1"


func _init() -> void:
	_test_plan_determinism()
	_test_mirror()
	_test_generate_seed()
	_test_profiles()
	_test_links()
	_test_compact_plans()
	_test_brick("pyramid", PuzzleModel.BAN_PYRAMID | PuzzleModel.BAN_BUMP, slow)
	_test_brick("ring", PuzzleModel.BAN_RING, true)
	_test_ring_margin()
	_test_basement_brick("lift", ["lift_crate"])
	_test_basement_brick("launch", ["launch", "shelf"])
	_test_rope_to_star()
	_test_pool_file(RoomPool.GRAPH_PATH, "G", "medium")
	_test_pool_file(RoomPool.GRAPH_HARD_PATH, "H", "hard")
	_test_pool_in_game()
	if slow:
		_test_pool_slow(RoomPool.GRAPH_PATH, "medium")
		_test_pool_slow(RoomPool.GRAPH_HARD_PATH, "hard")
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
	var hard_texts: Array[String] = []
	for k in 2:
		var rng := RandomNumberGenerator.new()
		rng.seed = 77
		var t := ""
		# Складний план без каната, ліфта й дошки відкидається ще в compose, тож спроб більше, ніж для середнього
		for i in 60:
			var p := GraphGenerator.compose(rng, GraphGenerator.profile("hard"))
			if p != null:
				t += "\n".join(GraphGenerator.render(p)) + ",".join(p.rules)
		hard_texts.append(t)
	_check(hard_texts[0] == hard_texts[1] and hard_texts[0] != "", "складний план за seed повторюється побайтово")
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


## Профілі складності: «medium» як пул G, «hard» — глибший граф і умова прийняття; невідома назва — «medium».
func _test_profiles() -> void:
	var m := GraphGenerator.profile("medium")
	var h := GraphGenerator.profile("hard")
	_check(not m.hard and m.min_l == GraphGenerator.MIN_L and m.path_max == GraphGenerator.PATH_MAX, "профіль medium")
	_check(h.hard and h.min_l >= PuzzleMetrics.HARD_MIN_STEPS and h.path_min > m.path_min and h.max_crates > m.max_crates
			and h.min_patterns > m.min_patterns, "профіль hard: довший шлях, більше ящиків і патернів, L ≥ %d" %
			PuzzleMetrics.HARD_MIN_STEPS)
	_check(GraphGenerator.profile("???").name == "medium", "невідома складність — medium")
	_check(GraphGenerator.ROWS <= GraphGenerator.MAX_ROWS, "висота карти %d ≤ %d (найдальший зум)" % [GraphGenerator.ROWS,
			GraphGenerator.MAX_ROWS])


## Кадр камери: FRAME_TILES_X не більше, ніж уміщає рамка героїв при найдальшому зумі (GameCamera), і MAX_LINK_DX
## лишає запас на того, хто проходить двері. links() бачить плиту далеко від дверей, канат і T, платформи ліфта.
func _test_links() -> void:
	var screen_w := float(ProjectSettings.get_setting("display/window/size/viewport_width"))
	var tile_px := LevelData.TILE * WorldView.PX_PER_UNIT
	var frame := (screen_w - 2.0 * GameCamera.MARGIN_X) / GameCamera.ZOOM_MIN / tile_px
	print("  кадр при ZOOM_MIN %.2f: %.1f тайла з полями камери, %.1f без них" % [GameCamera.ZOOM_MIN, frame,
			screen_w / GameCamera.ZOOM_MIN / tile_px])
	_check(GraphGenerator.FRAME_TILES_X <= frame, "FRAME_TILES_X %d ≤ %.1f (рамка героїв при ZOOM_MIN)" % [
			GraphGenerator.FRAME_TILES_X, frame])
	_check(GraphGenerator.MAX_LINK_DX + 5 <= GraphGenerator.FRAME_TILES_X,
			"MAX_LINK_DX %d + 5 тайлів того, хто проходить, ≤ кадру %d" % [GraphGenerator.MAX_LINK_DX,
			GraphGenerator.FRAME_TILES_X])
	var rows := PackedStringArray([
		"################################",
		"#.b..........................B.#",
		"#..~~~~...........uu....vv.....#",
		"#...TTT........................#",
		"################################",
	])
	var got := {}
	for l: Dictionary in GraphGenerator.links(rows):
		got[String(l.what)] = int(l.dx)
	_check(got.get("b→B", -1) == 27 and got.get("~↔T", -1) == 3 and got.get("u↔v", -1) == 7,
			"links: плита b за 27 від дверей B, канат і T — 3, u і v — 7 (%s)" % str(got))
	_check(GraphGenerator.max_link_dx(rows) == 27, "max_link_dx — найдальша пара")


## Кожен план compose (обидві складності, COMPACT_SEEDS × COMPACT_PLANS) компактний уже в розкладці: плита й двері її
## літери (канат і T, u і v) не далі за MAX_LINK_DX, ширина ≤ MAX_WIDTH.
func _test_compact_plans() -> void:
	for diff: String in ["medium", "hard"]:
		var prof := GraphGenerator.profile(diff)
		var plans := 0
		var worst := 0
		var widest := 0
		for sd in range(1, COMPACT_SEEDS + 1):
			var rng := RandomNumberGenerator.new()
			rng.seed = sd
			for i in COMPACT_PLANS:
				var p := GraphGenerator.compose(rng, prof)
				if p == null:
					continue
				plans += 1
				var rows := GraphGenerator.render(p)
				worst = maxi(worst, GraphGenerator.max_link_dx(rows))
				widest = maxi(widest, rows[0].length())
		_check(plans > 0 and worst <= GraphGenerator.MAX_LINK_DX and widest <= GraphGenerator.MAX_WIDTH,
				"%s: %d планів, плита→механізм ≤ %d (макс %d), ширина ≤ %d (макс %d)" % [diff, plans,
				GraphGenerator.MAX_LINK_DX, worst, GraphGenerator.MAX_WIDTH, widest])


## Перший план compose (RNG BRICK_RNG_SEED) з правилом rule, консервативно розв'язний через цеглинку: {plan, rows, pats,
## solver} або порожньо.
func _brick_plan(rule: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = BRICK_RNG_SEED
	var seen := 0
	for i in 4000:
		var p := GraphGenerator.compose(rng)
		if p == null or not p.rules.has(rule):
			continue
		seen += 1
		if seen > BRICK_PLANS:
			break
		var rows := GraphGenerator.render(p)
		if not RoomGenerator.check_l0(rows).is_empty():
			continue
		var s := PuzzleSolver.solve_rows(rows, [], PuzzleModel.MODE_CONSERVATIVE, true, 0, GraphGenerator.CONS_LIMIT)
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		var pats := GraphGenerator.patterns_in_cells(p)
		var real := GraphGenerator.realized(s, pats)
		if not (real.kinds as PackedStringArray).has(rule) or not real.missing.is_empty():
			continue
		return {"plan": p, "rows": rows, "pats": pats, "solver": s}
	return {}


## Цеглинка (піраміда, кільце): план з нею розв'язний, розв'язок проходить через неї (двері перетинає важкий, поки легкий
## на плиті полиці, і є дія цеглинки), без ключової дії (ban) кімната нерозв'язна навіть дозвільно, з sim — розв'язок
## завершує кімнату в Sim.
func _test_brick(rule: String, ban: int, sim: bool) -> void:
	var b := _brick_plan(rule)
	_check(not b.is_empty(), "%s: є план, розв'язний через цеглинку (з %d планів)" % [rule, BRICK_PLANS])
	if b.is_empty():
		return
	var rows: PackedStringArray = b.rows
	var p: GraphGenerator.Plan = b.plan
	# Геометрія: полиця h 4 (рядок ніг на полиці на 4 вище за манеж), плита на ній
	var ledge := false
	for x in rows[0].length():
		if "abcd".contains(rows[GraphGenerator.GAP_ROW][x]) and rows[GraphGenerator.LEDGE_ROW][x] == "#":
			ledge = true
	_check(ledge and GraphGenerator.M_FEET - GraphGenerator.GAP_ROW == 4, "%s: плита на полиці h 4" % rule)
	if rule == "ring":
		_check("".join(rows).contains("@"), "ring: на карті є кільце")
	var r := PuzzleSolver.solve_rows(rows, [], PuzzleModel.MODE_PERMISSIVE, true, ban, GraphGenerator.PERM_LIMIT)
	_check(r.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: без ключової дії не розв'язується й дозвільно (%s)" % [rule,
			r.status])
	_check(GraphGenerator.knockouts(rows, b.pats).any(func(k: Dictionary) -> bool: return String(k.what) == rule),
			"%s: нокаут цеглинки є серед дорогих фільтрів" % rule)
	_check(p.rules.has(rule) and GraphGenerator.graph_text(p).size() > 0, "%s: правило в підписі графа" % rule)
	if sim:
		var res: PS.Result = PS.play_rows(rows, [])
		_check(res.ok, "%s: розв'язок у Sim завершує кімнату (%d кроків Sim)%s" % [rule, res.ticks,
				"" if res.ok else ": " + res.failed_what])


## Цеглинки з підвалом (ліфт-противага, дошка з полицею): план з нею розв'язний через неї, карта вища на підвал, але не
## вища за MAX_ROWS (вміщається в найдальший зум камери), кожен нокаут цеглинки (без ящика-противаги; без підкидання
## дошкою, з твердою полицею) робить кімнату нерозв'язною навіть дозвільно, розв'язок завершує кімнату в Sim, а метрика
## бачить злагодженість на відстані (CA ≥ 1).
func _test_basement_brick(rule: String, knocks: Array) -> void:
	var b := _brick_plan(rule)
	_check(not b.is_empty(), "%s: є план, розв'язний через цеглинку (з %d планів)" % [rule, BRICK_PLANS])
	if b.is_empty():
		return
	var rows: PackedStringArray = b.rows
	var p: GraphGenerator.Plan = b.plan
	var want := GraphGenerator.WELL_ROWS if rule == "lift" else GraphGenerator.BASEMENT_ROWS
	_check(rows.size() >= want and rows.size() <= GraphGenerator.MAX_ROWS, "%s: висота карти %d (підвал ≥ %d, ≤ %d)" % [
			rule, rows.size(), want, GraphGenerator.MAX_ROWS])
	var j := "".join(rows)
	if rule == "lift":
		_check(j.contains("u") and j.contains("v"), "lift: на карті ліфт")
	else:
		_check(j.contains(LevelData.FRAGILE_CHAR) and j.contains("S"), "launch: на карті полиця й дошка")
	_check(p.rules.has(rule) and p.depth > 0, "%s: правило в підписі графа, план з підвалом" % rule)
	var ks := GraphGenerator.knockouts(rows, b.pats)
	for what: String in knocks:
		var found := false
		for k: Dictionary in ks:
			if String(k.what) != what:
				continue
			found = true
			var r := PuzzleSolver.solve_rows(k.rows, [], PuzzleModel.MODE_PERMISSIVE, true, int(k.ban),
					GraphGenerator.PERM_LIMIT)
			_check(r.status == PuzzleSolver.STATUS_UNSOLVABLE, "%s: нокаут %s — нерозв'язна й дозвільно (%s)" % [rule,
					what, r.status])
		_check(found, "%s: нокаут %s є серед дорогих фільтрів" % [rule, what])
	var mt := PuzzleMetrics.compute(b.solver, false)
	_check(mt.CA >= 1, "%s: злагодженість на відстані (CA=%d, ліфт %d, канат %d)" % [rule, mt.CA, mt.CA_lift, mt.CA_rope])
	var res: PS.Result = PS.play_rows(rows, [])
	_check(res.ok, "%s: розв'язок у Sim завершує кімнату (%d кроків Sim)%s" % [rule, res.ticks,
			"" if res.ok else ": " + res.failed_what])
	# Детермінізм: той самий журнал вводу на новому Sim знову завершує кімнату
	_check(res.ok and PS.replay_completes(rows, [], res.log), "%s: повтор журналу вводу завершує кімнату" % rule)


## Відсік кільця, як у словнику v2 (RING_* у GraphGenerator): кільце під стелею над першою клітинкою полиці h 4.
const RING_BAY: Array[String] = [
	"###########",
	"#.......@.#",
	"#.........#",
	"#.......###",
	"#.........#",
	"#.........#",
	"#.1.2.....#",
	"###########",
]
## Кільце на 2 тайли вище, ніж у відсіку словника (полиця h 6): з підлоги його не дістати ні стоячи, ні в стрибку.
const RING_HIGH: Array[String] = [
	"###########",
	"#.......@.#",
	"#.........#",
	"#.......###",
	"#.........#",
	"#.........#",
	"#.........#",
	"#.........#",
	"#.1.2.....#",
	"###########",
]
## Кільце на 3 тайли над підлогою: батіг дістає і стоячи, і в стрибку.
const RING_LOW: Array[String] = [
	"###########",
	"#.........#",
	"#.........#",
	"#...@.....#",
	"#.........#",
	"#.........#",
	"#.1.2.....#",
	"###########",
]


## Запас кільця (PS.ring_margin_count): прості спроби з геймпадом (A, потім Y тим самим пальцем). Низьке кільце — з
## запасом. Кільце над полицею h 4 у відсіку словника v2 до зависання з батогом (Sim.WHIP_AIM_FALL_MAX) було без запасу
## (плейтест, кімната G6), тепер легкий, цілячись, падає повільно й дістає його простими спробами. Кільце над полицею
## h 6 — без запасу: його з підлоги не дістати взагалі.
func _test_ring_margin() -> void:
	var low := _ring_margin(RING_LOW, Vector2i(4, 6), Vector2i(4, 6))
	_check(low.x >= PS.RING_MARGIN_MIN, "низьке кільце: з запасом (%d/%d простих спроб)" % [low.x, low.y])
	var bay := _ring_margin(RING_BAY, Vector2i(6, 6), Vector2i(8, 2))
	_check(bay.x >= PS.RING_MARGIN_MIN, "кільце над полицею h 4: з запасом (%d/%d простих спроб, треба %d)" % [bay.x,
			bay.y, PS.RING_MARGIN_MIN])
	var high := _ring_margin(RING_HIGH, Vector2i(6, 8), Vector2i(8, 2))
	_check(high.x < PS.RING_MARGIN_MIN, "кільце над полицею h 6: без запасу (%d/%d простих спроб, треба %d)" % [high.x,
			high.y, PS.RING_MARGIN_MIN])


func _ring_margin(rows: Array[String], from: Vector2i, land: Vector2i) -> Vector2i:
	var lvl := LevelData.parse(PackedStringArray(rows), [])
	var m := PuzzleModel.new(lvl, PuzzleModel.MODE_CONSERVATIVE, true, 0)
	var run := PS.Run.new(PackedStringArray(rows), [])
	run.settle(5)
	if not PS.walk(run, Sim.LIGHT, from):
		_check(false, "легкий дійшов до %s" % from)
		return Vector2i.ZERO
	return PS.ring_margin_count(run, 0, land, m, m.start_state)


## Канат до зірки: є план, де зірка на колосниках за канатом (призначення каната «star»), і без хвату він нерозв'язний.
func _test_rope_to_star() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = BRICK_RNG_SEED
	var found := false
	for i in 3000:
		var p := GraphGenerator.compose(rng)
		if p == null:
			continue
		var star_rope := p.patterns.any(func(q: Dictionary) -> bool:
			return String(q.kind) == "rope" and String(q.get("purpose", "")) == "star")
		if not star_rope:
			continue
		var rows := GraphGenerator.render(p)
		var s := PuzzleSolver.solve_rows(rows, [], PuzzleModel.MODE_CONSERVATIVE, true, 0, GraphGenerator.CONS_LIMIT)
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		found = true
		var r := PuzzleSolver.solve_rows(rows, [], PuzzleModel.MODE_PERMISSIVE, true, PuzzleModel.BAN_GRIP,
				GraphGenerator.PERM_LIMIT)
		_check(r.status == PuzzleSolver.STATUS_UNSOLVABLE, "канат до зірки: без хвату нерозв'язна (%s)" % r.status)
		break
	_check(found, "є розв'язний план із зіркою за канатом")


## Файл пулу: формат RoomPool, префікс, 5–8 кімнат, висота ≤ MAX_ROWS, кожна розв'язна й реалізує свої патерни; складний —
## кожна «складна» за метрикою з балом ≥ HARD_MIN_SCORE. Швидко розв'язуємо FAST_HARD складних (повільно — усі).
func _test_pool_file(path: String, prefix: String, diff: String) -> void:
	var pool := RoomPool.load_file(path)
	var hard := diff == "hard"
	_check(pool.errors.is_empty(), "пул %s без помилок" % path)
	_check(pool.size() >= POOL_MIN and pool.size() <= POOL_MAX, "%s: у пулі %d кімнат (%d–%d)" % [prefix, pool.size(),
			POOL_MIN, POOL_MAX])
	_check(pool.seed_prefix == prefix and pool.gen_version == GraphGenerator.VERSION, "префікс %s, версія генератора %d" %
			[prefix, GraphGenerator.VERSION])
	_check(bool(pool.target.get("hard", false)) == hard and String(pool.target.get("difficulty", "")) == diff,
			"%s: ціль пулу — складність %s" % [prefix, diff])
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var by_seed := {}
	if raw is Dictionary:
		for e: Dictionary in raw.rooms:
			by_seed[int(e.seed)] = e
	var min_l := GraphGenerator.profile(diff).min_l
	for i in pool.size():
		var e: Dictionary = pool.rooms[i]
		var label := "%s%d" % [prefix, e.seed]
		_check((e.rows as PackedStringArray).size() <= GraphGenerator.MAX_ROWS, "%s: висота %d ≤ %d" % [label,
				(e.rows as PackedStringArray).size(), GraphGenerator.MAX_ROWS])
		var link := GraphGenerator.max_link_dx(e.rows)
		var width := (e.rows as PackedStringArray)[0].length()
		_check(link <= GraphGenerator.MAX_LINK_DX and width <= GraphGenerator.MAX_WIDTH,
				"%s: плита→механізм %d ≤ %d, ширина %d ≤ %d (обоє в кадрі)" % [label, link, GraphGenerator.MAX_LINK_DX,
				width, GraphGenerator.MAX_WIDTH])
		_check(by_seed.has(int(e.seed)) and (by_seed[int(e.seed)].graph as Array).size() > 0,
				"%s: у записі є граф залежностей" % label)
		_check(by_seed.has(int(e.seed)) and (by_seed[int(e.seed)].patterns as Array).size() >= GraphGenerator.MIN_PATTERNS,
				"%s: у записі ≥ %d патернів" % [label, GraphGenerator.MIN_PATTERNS])
		if hard and not slow and i >= FAST_HARD:
			continue
		var s := PuzzleSolver.solve_rows(e.rows, e.latch, PuzzleModel.MODE_CONSERVATIVE, true, 0,
				GraphGenerator.profile(diff).cons_limit)
		_check(s.status == PuzzleSolver.STATUS_SOLVED, "%s: розв'язна (%s)" % [label, s.status])
		if s.status != PuzzleSolver.STATUS_SOLVED:
			continue
		var mt := PuzzleMetrics.compute(s, false)
		_check(mt.L >= min_l, "%s: L ≥ %d" % [label, min_l])
		if hard:
			_check(mt.hard and mt.score >= GraphGenerator.HARD_MIN_SCORE, "%s: «складна» (L, X, CA) і бал %.0f ≥ %.0f" % [
					label, mt.score, GraphGenerator.HARD_MIN_SCORE])
		# Патерни в клітинках відтворює генератор із seed: план і карта мають збігтися із записом (швидко — дві кімнати
		# середнього пулу; складну генерацію, десятки секунд на seed, — лише повільно)
		if not slow and (hard or i >= FAST_REGEN):
			continue
		var r := GraphGenerator.generate(int(e.seed), {"difficulty": diff})
		_check(r.ok and r.rows == e.rows, "%s: генератор відтворює карту за seed" % label)
		if r.ok:
			var real := GraphGenerator.realized(s, r.patterns)
			_check(real.missing.is_empty(), "%s: патерни в розв'язку (%s)" % [label, ", ".join(real.kinds)])


## У грі: основний пул, за ним середній «граф спершу» (G), за ним складний (H); назва — той самий ключ із seed з
## префіксом; по одній кімнаті кожного графового пулу виконується в Sim.
func _test_pool_in_game() -> void:
	var base := RoomPool.load_file()
	var graph := RoomPool.load_file(RoomPool.GRAPH_PATH)
	var hard := RoomPool.load_file(RoomPool.GRAPH_HARD_PATH)
	var pool := RoomPool.load_file()
	pool.append_pool(RoomPool.load_file(RoomPool.GRAPH_PATH))
	pool.append_pool(RoomPool.load_file(RoomPool.GRAPH_HARD_PATH))
	_check(pool.size() == base.size() + graph.size() + hard.size(), "у грі три пули: %d + %d + %d" % [base.size(),
			graph.size(), hard.size()])
	_check(Rooms.total(pool) == Rooms.count() + pool.size(), "кімнат у грі разом із пулами")
	if base.size() > 0:
		_check(Rooms.seed_text(Rooms.count(), pool) == str(base.seed_of(0)), "основний пул — seed без префікса")
	for pk: Array in [[graph, "G", Rooms.count() + base.size()], [hard, "H", Rooms.count() + base.size() + graph.size()]]:
		var gp: RoomPool = pk[0]
		var prefix: String = pk[1]
		var gi: int = pk[2]
		if gp.size() == 0:
			_check(false, "пул %s не порожній" % prefix)
			continue
		_check(Rooms.is_generated(gi, pool) and Rooms.seed_text(gi, pool) == "%s%d" % [prefix, gp.seed_of(0)],
				"перша кімната пулу %s — на своєму місці в грі, seed «%s%d»" % [prefix, prefix, gp.seed_of(0)])
		var title := TranslationServer.translate(Rooms.GENERATED_TITLE_KEY).format({"seed": Rooms.seed_text(gi, pool)})
		_check(title.contains("%s%d" % [prefix, gp.seed_of(0)]), "назва з ключа %s містить seed з префіксом: «%s»" % [
				Rooms.GENERATED_TITLE_KEY, title])
		_check(Rooms.load_any(gi, pool).errors.is_empty(), "кімната пулу %s вантажиться в LevelData" % prefix)
		var e: Dictionary = gp.rooms[0]
		var res: PS.Result = PS.play_rows(e.rows, e.latch)
		_check(res.ok, "%s%d: розв'язок у Sim завершує кімнату (%d кроків Sim)%s" % [prefix, e.seed, res.ticks,
				"" if res.ok else ": " + res.failed_what])
		_check(res.ok and PS.replay_completes(e.rows, e.latch, res.log), "%s%d: повтор журналу вводу теж завершує" % [
				prefix, e.seed])


func _test_pool_slow(path: String, diff: String) -> void:
	var pool := RoomPool.load_file(path)
	for i in pool.size():
		var e: Dictionary = pool.rooms[i]
		var label := "%s%d" % [pool.seed_prefix, e.seed]
		var res: PS.Result = PS.play_rows(e.rows, e.latch, 200000, PuzzleModel.MODE_CONSERVATIVE, true)
		_check(res.ok, "%s: розв'язок у Sim завершує кімнату, кільця з запасом%s" % [label, "" if res.ok else ": " +
				res.failed_what])
		var r := GraphGenerator.generate(int(e.seed), {"difficulty": diff})
		_check(r.ok and r.rows == e.rows, "%s: генератор відтворює карту за seed" % label)
		var s := PuzzleSolver.solve_rows(e.rows, e.latch, PuzzleModel.MODE_CONSERVATIVE, true, 0,
				GraphGenerator.profile(diff).cons_limit)
		if r.ok and s.status == PuzzleSolver.STATUS_SOLVED:
			_check(GraphGenerator.verify_room(e.rows, s, r.patterns) == "", "%s: дорогі фільтри (дозвільний, нокаути)" %
					label)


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
