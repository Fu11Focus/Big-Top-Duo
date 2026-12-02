extends SceneTree
## Збирає пул кімнат генератора «граф спершу» (GraphGenerator, docs/design/generator-p5.md «Спринт: граф спершу»):
## середній — у RoomPool.GRAPH_PATH (res://data/room_pool_graph.json, seed «G…»), складний — у RoomPool.GRAPH_HARD_PATH
## (res://data/room_pool_graph_hard.json, seed «H…»). Офлайн, headless: середній ≈3 с на seed, складний ≈10–20 с
## (генерація + виконання в Sim).
##
## Запуск: godot --headless --path . --script res://tools/build_graph_pool.gd -- [параметри]
##   --difficulty D  medium (за замовчуванням) чи hard (GraphGenerator.profile)
##   --from N        перший seed (за замовчуванням 1)
##   --to N          останній seed включно (за замовчуванням 40)
##   --count N       скільки найкращих кімнат лишити (за замовчуванням 8)
##   --out PATH      файл пулу (за замовчуванням за складністю)
##
## Кімната потрапляє в кандидати, лише якщо пройшла всі фільтри генератора (розв'язок, патерни в розв'язку, дозвільний не
## коротший, нокаути) і розв'язок, перекладений у ввід Sim (tests/pool_sim.gd), завершує кімнату, а кожне кільце в ньому
## має запас: його дістають прості спроби гравця з геймпадом, а не лише точний кадр (PS.ring_margin_count), а плита й її
## двері вміщаються в кадр камери (GraphGenerator.MAX_LINK_DX) і кімната не ширша за GraphGenerator.MAX_WIDTH. З кандидатів беремо
## найкращі за балом вибору (GraphGenerator.rank_score): спершу ті, що додають у пул новий вид патерну, далі решта, але не
## двічі той самий граф (послідовність правил) і, поки є вибір, не двічі той самий набір патернів — пул для плейтесту
## має показати різні кімнати.
## Формат — RoomPool (format 1) з seed_prefix «G» (середній) чи «H» (складний) і полями для людини: graph, patterns, rules,
## solution, metrics.

const PS := preload("res://tests/pool_sim.gd")

var _from := 1
var _to := 40
var _count := 8
var _out := ""
var _difficulty := "medium"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i + 1 < args.size():
		match args[i]:
			"--from":
				_from = args[i + 1].to_int()
			"--to":
				_to = args[i + 1].to_int()
			"--count":
				_count = args[i + 1].to_int()
			"--out":
				_out = args[i + 1]
			"--difficulty":
				_difficulty = args[i + 1]
			_:
				printerr("Невідомий параметр: %s" % args[i])
				quit(2)
				return
		i += 2
	var hard := _difficulty == "hard"
	if _out == "":
		_out = RoomPool.GRAPH_HARD_PATH if hard else RoomPool.GRAPH_PATH
	var cands: Array = []
	var t0 := Time.get_ticks_msec()
	for seed in range(_from, _to + 1):
		var r := GraphGenerator.generate(seed, {"difficulty": _difficulty})
		if not r.ok:
			print("  seed %d: немає кімнати" % seed)
			continue
		# Страховка компактності (плейтест 9): генератор це вже гарантує, але пул у грі не має отримати кімнату, де плита
		# далеко від своїх дверей (обоє героїв не в кадрі) чи ширшу за MAX_WIDTH
		var link := GraphGenerator.max_link_dx(r.rows)
		if link > GraphGenerator.MAX_LINK_DX or r.rows[0].length() > GraphGenerator.MAX_WIDTH:
			print("  seed %d: відкинуто — плита→механізм %d > %d чи ширина %d > %d" % [seed, link,
					GraphGenerator.MAX_LINK_DX, r.rows[0].length(), GraphGenerator.MAX_WIDTH])
			continue
		var sim: PS.Result = PS.play_rows(r.rows, [], 200000, PuzzleModel.MODE_CONSERVATIVE, true)
		print("  seed %d: бал %.1f, вибір %.1f, Sim %s  %s" % [seed, r.score, r.rank, "так" if sim.ok else "ні (" +
				sim.failed_what + ")", ", ".join(r.realized.kinds)])
		if sim.ok:
			cands.append(r)
	cands.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		return x.rank > y.rank or (x.rank == y.rank and x.seed < y.seed))
	var picked: Array = []
	var graphs := {}
	var pats := {}
	# Спершу — кімнати, що додають у пул новий вид патерну (у порядку балу вибору), потім решта за балом
	var covered := {}
	for r: Dictionary in cands:
		if picked.size() >= _count:
			break
		var fresh := false
		for k: String in r.realized.kinds:
			if not covered.has(k):
				fresh = true
		var g0 := ",".join(r.rules)
		if not fresh or graphs.has(g0):
			continue
		for k: String in r.realized.kinds:
			covered[k] = true
		var ks0: PackedStringArray = (r.realized.kinds as PackedStringArray).duplicate()
		ks0.sort()
		graphs[g0] = true
		pats[",".join(ks0)] = true
		picked.append(r)
	for strict in [true, false]:
		for r: Dictionary in cands:
			if picked.size() >= _count:
				break
			var g := ",".join(r.rules)
			var ks: PackedStringArray = (r.realized.kinds as PackedStringArray).duplicate()
			ks.sort()
			var pk := ",".join(ks)
			if graphs.has(g) or (strict and pats.has(pk)):
				continue
			graphs[g] = true
			pats[pk] = true
			picked.append(r)
	picked.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.seed < y.seed)
	var rooms: Array = []
	for r: Dictionary in picked:
		var mt: PuzzleMetrics = r.metrics
		rooms.append({"seed": r.seed, "gen_version": GraphGenerator.VERSION, "atoms_version": -1, "score": r.score,
				"length": r.length, "atoms": [], "latch": [], "rows": Array(r.rows), "patterns": Array(r.realized.kinds),
				"rules": Array(r.rules), "graph": Array(r.graph), "solution": Array(r.solution), "metrics": mt.summary()})
	var prof := GraphGenerator.profile(_difficulty)
	var target := {"generator": "graph", "difficulty": prof.name, "min_L": prof.min_l, "seeds": [_from, _to]}
	if hard:
		target.min_score = GraphGenerator.HARD_MIN_SCORE
		target.hard = true
	var d := {"format": RoomPool.FORMAT, "gen_version": GraphGenerator.VERSION, "atoms_version": -1,
			"seed_prefix": "H" if hard else "G", "target": target, "rooms": rooms, "rejected": []}
	var abs_path := ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		printerr("Не вдалося записати %s" % _out)
		quit(1)
		return
	f.store_string(JSON.stringify(d, "\t", false) + "\n")
	f.close()
	var seeds := PackedStringArray()
	for r: Dictionary in picked:
		seeds.append(str(r.seed))
	print("Готово за %d с: кандидатів %d, у пулі %d (seed %s) → %s" % [(Time.get_ticks_msec() - t0) / 1000,
			cands.size(), picked.size(), ", ".join(seeds), _out])
	quit(0)
