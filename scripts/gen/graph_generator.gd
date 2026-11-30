class_name GraphGenerator
extends RefCounted
## Генератор P5 «граф спершу» (docs/design/generator-p5.md, розділ «Спринт: граф спершу»): спершу будує граф
## залежностей кімнати від цілі назад правилами-патернами переплетення, потім розкладає його в 2D-сітку відсіків
## (два яруси: манеж M унизу, колосники U угорі), потім перевіряє розв'язувачем, що кімната розв'язна, обходу немає і
## розв'язок справді проходить через задумані патерни.
##
## Граф: вузли — події чи стани («ящик 0 на плиті f», «L на колосниках над M1», «двері B відчинені», «обоє в M2»), ребра —
## «потрібно». Правила переписування (від цілі назад) розгортають потребу в підграф і нові потреби:
## - ціль: вихід у дальньому відсіку чи в кишені ліворуч від старту за замком (петля: ключі праворуч, по них іти й
##   повертатися);
## - перехід між відсіками манежу: відкрито / двері від ящика / двері від плити на колосниках (L тримає згори) /
##   замок на два ключі (ящик + L згори) / місток (L згори спускається за стіну й тисне плиту для H);
## - L на колосниках: кидок (K під отвором) у пройденому відсіку або в кишені за дверима від ящика; дорогою колосниками
##   проміжний відсік може стати канатом (H тримає X у зоні T на манежі під ним);
## - ящик на плиті: тут / скинутий з колосників (клапан) / принесений з кишені чи з дальнього відсіку (бери тут —
##   застосовуй там) / той самий ящик, що вже працює на іншій плиті в цьому відсіку (спільний ресурс).
## Палітра кімнати вмикає лише частину правил (PALETTE_PERCENT), щоб кімнати різнилися набором прийомів.
##
## Відсік — 9 клітинок завширшки; стіни між відсіками — 1 клітинка (прохід заввишки 2, двері чи глуха); ярус U на 7 вище
## за M (жоден стрибок, піраміда чи ящик туди не дістає, лише кидок). Між U і M — плита-стеля завтовшки 1 з отворами
## (униз — будь-хто, ящики падають; угору — лише кидком із зони K під отвором).
##
## Детермінізм: власний RandomNumberGenerator(seed), вибір лише через randi_range, порядок — масиви; розв'язувач
## детермінований, межі пошуку — у станах. Час лише міряємо (stats). VERSION іде у вивід.

## Версія генератора: міняти, коли змінюється будь-що, що впливає на карту за тим самим seed.
const VERSION := 1

## Ширина відсіку, клітинок (без стін).
const BAY_W := 9
## Рядок ніг на колосниках U і на манежі M; рядків у карті. U на 7 вище за M: піраміда з ящика (5.8) не дістає, кидок (8.2)
## — так. Обидва яруси заввишки 6: у нижчому стрибок легкого (3.4) б'ється головою об стелю й не перелітає отвір
## завширшки 2 (перевірено в Sim).
const U_FEET := 6
const M_FEET := 13
const ROWS := 15
## Висота ярусу (рядків повітря над підлогою, разом із рядком ніг).
const TIER_H := 6
## Рядки плити-стелі між U і M (отвори вирізаються в усіх).
const SLAB_ROWS: Array[int] = [7]
## Відсіків манежу на шляху від старту до виходу (без кишені).
const PATH_MIN := 3
const PATH_MAX := 5
## Кидків (зон K під отворами) у кімнаті щонайбільше: кожен — окремий спосіб L потрапити на колосники.
const MAX_THROWS := 2
## Ящиків у кімнаті щонайбільше (кожен множить простір станів розв'язувача).
const MAX_CRATES := 2
## Літер дверей у карті чотири (a–d).
const MAX_LETTERS := 4
## Найменше патернів у кімнаті: менше — це вже не переплетення, план відкидається до розв'язування.
const MIN_PATTERNS := 3
## Найменше значущих кроків (L метрики) у прийнятій кімнаті: з L ≤ 3 кімнати на плейтестах — «занадто легко» (P4).
const MIN_L := 4

## Ваги правил переходу між відсіками манежу (відносні, цілі). OPEN — без замка, решта — патерни.
const W_OPEN := 2
const W_CRATE_DOOR := 3
const W_HOLD_UP := 3
const W_AND := 5
const W_BRIDGE := 4
## Ваги правил «ящик на плиті»: тут, скинутий з колосників, з кишені, спільний з іншою плитою цього відсіку.
const W_C_HERE := 1
const W_C_DROP := 3
const W_C_POCKET := 3
const W_C_SHARED := 6
const W_C_FAR := 4
## Відсоток кімнат-петель: вихід у кишені ліворуч від старту за замком, ключі — праворуч (іти й повертатися).
const LOOP_PERCENT := 40
## Відсоток випадків, коли проміжний відсік на шляху легкого колосниками стає канатом (якщо можна).
const ROPE_PERCENT := 50
## Відсоток випадків, коли новий кидок ставимо в кишеню за дверима від ящика (якщо кишеня вільна).
const POCKET_THROW_PERCENT := 60
## Палітра кімнати: кожне правило замка й джерела ящика ввімкнене в цій кімнаті з такою ймовірністю (хоч одне з кожної
## групи лишається). Так кімнати різняться не лише випадковим вибором на кожному кроці, а й набором прийомів.
const PALETTE_PERCENT := 60
## Відсоток кімнат, які дзеркалимо (вихід ліворуч): та сама логіка, інший малюнок.
const MIRROR_PERCENT := 50

## Звіт: зсув значущих кроків по x, з якого рахуємо зміну напряму (повернення назад), клітинок — пів відсіку.
const REVERSAL_DX := 5

## Спроб на seed і ліміти станів розв'язувача (як у RoomGenerator).
const ATTEMPTS := 20
const CONS_LIMIT := 40000
const PERM_LIMIT := 60000

## Слоти відсіку (зсув від лівої стіни): важка плита біля лівої стіни (двері до кишені), важка плита біля правої стіни й
## сходинка між нею та стіною (див. _put_heavy_plate); вихід 2 × 2 біля правої стіни.
const SLOT_LEFT_PLATE := 1
const SLOT_RIGHT_PLATE := 7
const SLOT_RIGHT_STEP := 8
const SLOT_EXIT: Array[int] = [7, 8]
## Вихід у кишені (кімната-петля) — біля лівої стіни.
const SLOT_EXIT_POCKET: Array[int] = [0, 1]
## Лівий край отвору в стелі (отвір завширшки 2).
const HOLE_OFFSETS: Array[int] = [3, 4]


## Відсік: манеж (M) і колосники над ним (U).
class Bay:
	extends RefCounted
	var m_used := false
	var u_used := false
	## Плита-стеля над манежем: "solid", "hole" (отвір униз), "throw" (отвір + зона K під ним).
	var v := "solid"
	var hole := -1
	## В отвір над цим відсіком легкий скидає ящик (тоді тут не може бути кидка: ящик упав би важкому на голову).
	var drop := false
	## Колосники над відсіком — канат замість підлоги (коридор заввишки 1 над канатом, зона T на манежі під ним).
	var u_rope := false
	## Символи на підлозі манежу й колосників за зсувом (порожній рядок — вільно).
	var m_slots := PackedStringArray()
	var u_slots := PackedStringArray()

	func _init() -> void:
		m_slots.resize(BAY_W)
		u_slots.resize(BAY_W)


## План кімнати: граф залежностей + абстрактна розкладка у відсіки (до малювання карти).
class Plan:
	extends RefCounted
	var path_len := 0
	## Відсіки за індексом колонки + 1 (індекс 0 — кишеня ліворуч від старту, колонка -1).
	var bays: Array[Bay] = []
	## Стіни: індекс j — між колонками j-1 і j (j = 0 — між кишенею й стартом). {m: "wall"|"open"|"door", u: "wall"|"open",
	## letter, sill (двері на порозі — сходинці біля важкої плити)}
	var walls: Array[Dictionary] = []
	var letters := 0
	var throws: Array[int] = []      # колонки з кидком
	var crates: Array[Dictionary] = []   # {id, col, tier, off, node, plates: [[col, off]]}
	var pocket := ""                 # "" | "throw" | "fetch" | "exit"
	## Вимкнені в цій кімнаті правила (палітра, PALETTE_PERCENT).
	var off_rules: PackedStringArray = []
	var loop := false                # вихід у кишені ліворуч від старту
	var ropes := 0
	## Граф: вузли [{text}], ребра [від, до] = «від потребує до».
	var nodes: Array[Dictionary] = []
	var edges: Array[Vector2i] = []
	var both_node: Dictionary = {}   # колонка → вузол «обоє в M[c]» (лише пошук, без ітерації)
	var light_node: Dictionary = {}  # колонка кидка → вузол «L на колосниках»
	var start_node := -1
	## Патерни: [{kind, …}] (координати — колонка й зсув; у клітинки карти переводить render)
	var patterns: Array[Dictionary] = []
	## Правила, що спрацювали (підпис графа для звіту різноманіття).
	var rules: PackedStringArray = []
	var failed := ""

	func bay(c: int) -> Bay:
		return bays[c + 1]

	func node(text: String) -> int:
		nodes.append({"text": text})
		return nodes.size() - 1

	func need(from: int, to: int) -> void:
		var e := Vector2i(from, to)
		if from >= 0 and to >= 0 and from != to and not edges.has(e):
			edges.append(e)


# === Вхід =============================================================================

## Генерує кімнату за seed. opts: attempts (ATTEMPTS), verify (true — дорогі фільтри: дозвільний не коротший і нокаути
## патернів), check_all (дорогі фільтри для всіх кандидатів — для звіту).
## Повертає {ok, seed, version, rows, latch, graph, patterns, rules, solution, length, metrics, score, realized, attempt,
## mirrored, stats}. ok = false — жодна спроба не пройшла фільтрів.
static func generate(seed: int, opts: Dictionary = {}) -> Dictionary:
	var attempts := int(opts.get("attempts", ATTEMPTS))
	var verify := bool(opts.get("verify", true))
	var check_all := bool(opts.get("check_all", false))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var t0 := Time.get_ticks_msec()
	var stats := {"attempts": attempts, "planned": 0, "l0": 0, "solved": 0, "realized": 0, "verified": 0, "checked": 0,
			"perm_fail": 0, "knock_fail": 0, "limit": 0, "msec": 0, "cons_ms": 0, "verify_ms": 0, "fail_why": []}
	var cands: Array = []   # [ранг, спроба, план, рядки, розв'язок, метрика, реалізовані, дзеркало, патерни в клітинках]
	for i in attempts:
		var plan := compose(rng)
		var mirror := rng.randi_range(0, 99) < MIRROR_PERCENT
		if plan == null:
			continue
		stats.planned += 1
		var rows := render(plan)
		var pats := patterns_in_cells(plan)
		if mirror:
			rows = mirror_rows(rows)
			pats = mirror_patterns(pats, rows[0].length())
		if not RoomGenerator.check_l0(rows).is_empty():
			(stats.fail_why as Array).append("l0")
			continue
		stats.l0 += 1
		var tc := Time.get_ticks_msec()
		var s := _solve(rows, PuzzleModel.MODE_CONSERVATIVE, 0, -1, CONS_LIMIT)
		stats.cons_ms += Time.get_ticks_msec() - tc
		if s.status != PuzzleSolver.STATUS_SOLVED:
			if s.status == PuzzleSolver.STATUS_LIMIT:
				stats.limit += 1
			(stats.fail_why as Array).append("cons:" + s.status)
			continue
		stats.solved += 1
		var real := realized(s, pats)
		if real.missing.size() > 0:
			(stats.fail_why as Array).append("pattern:" + ",".join(real.missing))
			continue
		stats.realized += 1
		var mt := PuzzleMetrics.compute(s, false)
		if mt.L < MIN_L:
			(stats.fail_why as Array).append("L=%d" % mt.L)
			continue
		cands.append([rank_score(mt, real), i, plan, rows, s, mt, real, mirror, pats])
	cands.sort_custom(func(x: Array, y: Array) -> bool:
		return x[0] > y[0] or (x[0] == y[0] and x[1] < y[1]))
	var best: Array = []
	for c: Array in cands:
		if not best.is_empty() and not check_all:
			break
		var why := ""
		if verify:
			var tv := Time.get_ticks_msec()
			why = verify_room(c[3], c[4], c[8])
			stats.verify_ms += Time.get_ticks_msec() - tv
		stats.checked += 1
		if why == "":
			stats.verified += 1
			if best.is_empty():
				best = c
		elif why.begins_with("perm"):
			stats.perm_fail += 1
			(stats.fail_why as Array).append(why)
		else:
			stats.knock_fail += 1
			(stats.fail_why as Array).append(why)
	stats.msec = Time.get_ticks_msec() - t0
	var out := {"ok": not best.is_empty(), "seed": seed, "version": VERSION, "rows": PackedStringArray(), "latch": [],
			"graph": PackedStringArray(), "patterns": [], "rules": PackedStringArray(), "solution": PackedStringArray(),
			"length": -1, "metrics": null, "score": 0.0, "rank": 0.0, "realized": {}, "attempt": -1, "mirrored": false,
			"stats": stats}
	if best.is_empty():
		return out
	var plan: Plan = best[2]
	var bs: PuzzleSolver = best[4]
	out.rows = best[3]
	out.graph = graph_text(plan)
	out.patterns = best[8]
	out.rules = plan.rules
	out.solution = bs.describe()
	out.length = bs.length
	out.metrics = best[5]
	out.score = (best[5] as PuzzleMetrics).score
	out.rank = best[0]
	out.realized = best[6]
	out.attempt = best[1]
	out.mirrored = best[7]
	return out


## Бал вибору серед кандидатів: бал метрики + 1 за кожен різний реалізований вид патерну (переплетення — те, заради чого
## спринт; бал метрики сам по собі його не бачить).
static func rank_score(mt: PuzzleMetrics, real: Dictionary) -> float:
	return mt.score + float((real.kinds as PackedStringArray).size())


# === Граф: правила від цілі назад =========================================================

## Будує план: граф залежностей від цілі назад і його розкладку у відсіки. null — правила не вклалися в обмеження
## (літери, ящики, кидки) чи патернів замало.
static func compose(rng: RandomNumberGenerator) -> Plan:
	var p := Plan.new()
	p.path_len = rng.randi_range(PATH_MIN, PATH_MAX)
	p.loop = rng.randi_range(0, 99) < LOOP_PERCENT
	for group: Array in [["crate_door", "hold_up", "and", "bridge"], ["here", "drop", "pocket", "far", "shared"]]:
		var kept := 0
		for r: String in group:
			if rng.randi_range(0, 99) < PALETTE_PERCENT:
				kept += 1
			else:
				p.off_rules.append(r)
		if kept == 0:
			p.off_rules.remove_at(p.off_rules.find(group[rng.randi_range(0, group.size() - 1)]))
	for c in range(-1, p.path_len):
		p.bays.append(Bay.new())
	for j in p.path_len:
		p.walls.append({"m": "wall", "u": "wall", "letter": -1, "sill": false})
	p.bay(0).m_used = true
	var exit_col := -1 if p.loop else p.path_len - 1
	p.bay(exit_col).m_used = true
	for off in (SLOT_EXIT_POCKET if p.loop else SLOT_EXIT):
		p.bay(exit_col).m_slots[off] = "E"
	if p.loop:
		p.pocket = "exit"
		p.patterns.append({"kind": "loop"})
	p.start_node = p.node("старт: обоє в M0")
	p.both_node[0] = p.start_node
	var goal := p.node("ЦІЛЬ: обоє у виході (%s) і зірка взята" % _bay_name(exit_col))
	p.need(goal, _need_both(p, rng, exit_col))
	if p.failed != "":
		return null
	p.need(goal, _place_star(p, rng))
	if p.failed != "":
		return null
	_place_spawns(p)
	if p.failed != "" or p.patterns.size() < MIN_PATTERNS:
		return null
	return p


## Назва відсіку манежу у графі: M0 — старт, M-1 — кишеня ліворуч від старту.
static func _bay_name(c: int) -> String:
	return "M%d" % c


## «Обоє в M[c]»: правило переходу з сусіднього відсіку ближче до старту й рекурсія до старту. Звичайний перехід — з
## M[c-1] праворуч (стіна c, плита біля правої стіни ближнього відсіку); у кімнаті-петлі вихід у кишені ліворуч від старту
## (c = -1): перехід із M0 ліворуч (стіна 0, плита біля лівої стіни M0), а ключі можуть лежати праворуч — по них іти й
## повертатися. no_sill — перехід має пропускати ящик (без порога-сходинки). Повертає вузол.
static func _need_both(p: Plan, rng: RandomNumberGenerator, c: int, no_sill := false) -> int:
	if p.both_node.has(c):
		return p.both_node[c]
	var n := p.node("обоє в %s" % _bay_name(c))
	p.both_node[c] = n
	p.bay(c).m_used = true
	var near := 0 if c < 0 else c - 1
	var wall := 0 if c < 0 else c
	var side := "left" if c < 0 else "right"
	# Кидок для цього переходу — у будь-якому відсіку, де обоє бувають до нього: ліворуч (звичайно) чи будь-де (петля)
	var hi := p.path_len - 1 if c < 0 else c - 1
	p.need(n, _need_both(p, rng, near))
	var opts: Array = [["open", W_OPEN], ["hold_up", W_HOLD_UP], ["bridge", W_BRIDGE]]
	if not no_sill:
		opts.append_array([["crate_door", W_CRATE_DOOR], ["and", W_AND]])
	if c < 0:
		opts.remove_at(0)   # вихід у кишені без замка — не петля
	var rule := _pick(rng, _palette(p, opts)) if p.letters < MAX_LETTERS else "open"
	var w: Dictionary = p.walls[wall]
	if rule == "open":
		w.m = "open"
		p.rules.append("open")
		return n
	var letter := p.letters
	p.letters += 1
	w.m = "door"
	w.letter = letter
	var dn := p.node("двері %s відчинені (між %s і %s)" % [LevelData.DOOR_CHARS[letter], _bay_name(near), _bay_name(c)])
	p.need(n, dn)
	p.rules.append(rule + ("@loop" if c < 0 else ""))
	var up_cols: Array[int] = [near, c]
	match rule:
		"crate_door":
			var q := _put_heavy_plate(p, near, side, letter)
			p.need(dn, _need_crate(p, rng, near, q, side))
			p.patterns.append({"kind": "crate_door", "door_col": wall, "letter": letter, "plate": [near, "M", q]})
		"hold_up":
			var up := up_cols[rng.randi_range(0, 1)]
			var off := _put_u_plate(p, up, letter)
			var ln := p.node("L тримає плиту %s на колосниках над %s" % [LevelData.PLATE_CHARS[letter], _bay_name(up)])
			p.need(dn, ln)
			p.need(ln, _need_light_u(p, rng, up, hi))
			p.need(n, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "hold_above", "door_col": wall, "letter": letter, "plate": [up, "U", off]})
		"and":
			var q := _put_heavy_plate(p, near, side, letter)
			var up := up_cols[rng.randi_range(0, 1)]
			var off := _put_u_plate(p, up, letter)
			var ln := p.node("L тримає плиту %s на колосниках над %s" % [LevelData.PLATE_CHARS[letter], _bay_name(up)])
			p.need(dn, ln)
			p.need(dn, _need_crate(p, rng, near, q, side))
			p.need(ln, _need_light_u(p, rng, up, hi))
			p.need(n, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "and_lock", "door_col": wall, "letter": letter, "plate": [up, "U", off],
					"heavy": [near, "M", q]})
		"bridge":
			var off := _free_m(p, c, [2, 3, 4, 5, 6])
			if off < 0:
				p.failed = "bridge: немає місця"
				return n
			p.bay(c).m_slots[off] = LevelData.PLATE_CHARS[letter]
			var ln := p.node("L спустився в %s і тисне плиту %s" % [_bay_name(c), LevelData.PLATE_CHARS[letter]])
			p.need(dn, ln)
			p.need(ln, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "bridge", "door_col": wall, "letter": letter, "plate": [c, "M", off]})
	return n


## «L спускається в M[c] з колосників»: отвір у стелі над M[c], а на колосники L потрапляє кидком у відсіку з колонкою
## ≤ hi (обоє бувають там до переходу в M[c]). Повертає вузол.
static func _need_descent(p: Plan, rng: RandomNumberGenerator, c: int, hi: int) -> int:
	var b := p.bay(c)
	if b.v == "solid":
		b.v = "hole"
		b.hole = HOLE_OFFSETS[rng.randi_range(0, HOLE_OFFSETS.size() - 1)]
	var n := p.node("L спускається отвором у %s" % _bay_name(c))
	p.need(n, _need_light_u(p, rng, c, hi))
	return n


## «L на колосниках над M[col]»: кидок у відсіку манежу з колонкою з [0, hi] (обоє там бувають до цього переходу) чи в
## кишені. Відкриває колосники від кидка до col (дорогою може стати канат). Повертає вузол.
static func _need_light_u(p: Plan, rng: RandomNumberGenerator, col: int, hi: int) -> int:
	var k := -2
	for t in p.throws:
		if t <= hi and (t >= 0 or p.pocket == "throw"):
			k = t
			break
	if k == -2:
		if p.throws.size() >= MAX_THROWS:
			p.failed = "кидків забагато"
			return -1
		var can_pocket := p.pocket == "" and p.letters < MAX_LETTERS and p.crates.size() < MAX_CRATES
		var cols: Array[int] = []
		for c in range(0, maxi(0, hi) + 1):
			if not p.bay(c).drop and not p.bay(c).u_rope:
				cols.append(c)
		if can_pocket and rng.randi_range(0, 99) < POCKET_THROW_PERCENT:
			k = -1
		elif cols.is_empty():
			p.failed = "кидок: немає відсіку"
			return -1
		elif p.loop and cols.size() > 1:
			# Петля: кидок праворуч від старту, щоб по ключі довелося йти й повертатися
			k = cols[rng.randi_range(1, cols.size() - 1)]
		else:
			k = cols[rng.randi_range(0, cols.size() - 1)]
		_make_throw(p, rng, k)
		if p.failed != "":
			return -1
	var rope := _open_u(p, rng, k, col, hi)
	var base: int = p.light_node.get(k, -1)
	if rope < 0:
		return base
	var n := p.node("L на колосниках над %s (через канат)" % _bay_name(col))
	p.need(n, base)
	p.need(n, rope)
	return n


## Кидок у колонці k: отвір у стелі, зона K під ним, колосники над k. Кидок у кишені — двері від ящика на плиті біля лівої
## стіни старту.
static func _make_throw(p: Plan, rng: RandomNumberGenerator, k: int) -> void:
	var b := p.bay(k)
	if b.v == "throw":
		return
	if b.drop or b.u_rope:
		p.failed = "кидок: відсік зайнятий"
		return
	if b.v == "solid":
		b.hole = HOLE_OFFSETS[rng.randi_range(0, HOLE_OFFSETS.size() - 1)]
	b.v = "throw"
	for off in [b.hole, b.hole + 1]:
		if b.m_slots[off] != "":
			p.failed = "кидок: зона K зайнята"
			return
		b.m_slots[off] = "K"
	b.u_used = true
	p.throws.append(k)
	p.throws.sort()
	var tn := p.node("кидок у %s: H кидає L на колосники" % _bay_name(k))
	var ln := p.node("L на колосниках (від кидка в %s)" % _bay_name(k))
	p.light_node[k] = ln
	p.need(ln, tn)
	p.patterns.append({"kind": "throw", "col": k})
	if k >= 0:
		p.need(tn, _need_both(p, rng, k))
		return
	# Кишеня з кидком: двері від ящика на важкій плиті біля лівої стіни M0
	p.pocket = "throw"
	b.m_used = true
	var letter := p.letters
	p.letters += 1
	var w: Dictionary = p.walls[0]
	w.m = "door"
	w.letter = letter
	var dn := p.node("двері %s до кишені відчинені" % LevelData.DOOR_CHARS[letter])
	p.need(tn, dn)
	p.need(tn, p.start_node)
	var q := _put_heavy_plate(p, 0, "left", letter)
	p.need(dn, _need_crate(p, rng, 0, q, "left"))
	p.rules.append("pocket_throw")
	p.patterns.append({"kind": "crate_door", "door_col": 0, "letter": letter, "plate": [0, "M", q]})


## Колосники від колонки a до b: відсіки U задіяні, стіни між ними відчинені (прохід заввишки 2). Проміжний відсік, ще не
## задіяний на колосниках, може стати канатом (легкий іде ним, поки важкий тримає X у зоні T на манежі під ним) — якщо
## обоє бувають у ньому до цього переходу (колонка ≤ hi). Повертає вузол «H тримає канат» чи -1.
static func _open_u(p: Plan, rng: RandomNumberGenerator, a: int, b: int, hi: int) -> int:
	var lo := mini(a, b)
	var top := maxi(a, b)
	var rope_node := -1
	for c in range(lo + 1, top):
		var bay := p.bay(c)
		if p.ropes > 0 or bay.u_used or bay.v != "solid" or c > hi or c < 0:
			continue
		if rng.randi_range(0, 99) >= ROPE_PERCENT:
			continue
		var zone := -1
		for o in [3, 2, 4]:
			if bay.m_slots[o] == "" and bay.m_slots[o + 1] == "" and bay.m_slots[o + 2] == "":
				zone = o
				break
		if zone < 0:
			continue
		bay.u_rope = true
		p.ropes += 1
		for o in range(zone, zone + 3):
			bay.m_slots[o] = "T"
		var tn := p.node("H тримає канат у зоні T (%s), L іде канатом над ним" % _bay_name(c))
		p.need(tn, _need_both(p, rng, c))
		p.rules.append("rope")
		p.patterns.append({"kind": "rope", "col": c})
		rope_node = tn
	for c in range(lo, top + 1):
		p.bay(c).u_used = true
	for j in range(lo + 1, top + 1):
		(p.walls[j] as Dictionary).u = "open"
	return rope_node


## «Ящик на важкій плиті (col, q)»: тут / скинутий з колосників / з кишені / здалеку (з відсіку праворуч — іти й повертатися)
## / спільний з іншою плитою цього відсіку. Повертає вузол.
static func _need_crate(p: Plan, rng: RandomNumberGenerator, col: int, q: int, side: String) -> int:
	var shared := -1
	for i in p.crates.size():
		var cr: Dictionary = p.crates[i]
		if int(cr.home) == col and (cr.plates as Array).size() == 1:
			shared = i
			break
	var opts: Array = []
	if shared >= 0:
		opts.append(["shared", W_C_SHARED])
	if p.crates.size() < MAX_CRATES:
		opts.append(["here", W_C_HERE])
		if p.bay(col).v != "throw" and not p.bay(col).u_rope:
			opts.append(["drop", W_C_DROP])
		if col == 0 and p.pocket == "" and p.letters < MAX_LETTERS:
			opts.append(["pocket", W_C_POCKET])
		if side == "left" and col + 1 < p.path_len:
			opts.append(["far", W_C_FAR])
	if opts.is_empty():
		p.failed = "ящиків забагато"
		return -1
	var how := _pick(rng, _palette(p, opts))
	var pn := p.node("ящик на важкій плиті %s (%s)" % [p.bay(col).m_slots[q], _bay_name(col)])
	if how == "far":
		# Ящик у відсіку праворуч: переходи до нього мають пропускати ящик (без порога); не вийшло — ящик тут
		var j := rng.randi_range(col + 1, p.path_len - 1)
		_need_both(p, rng, j, true)
		var ok := true
		for wj in range(col + 1, j + 1):
			var wd: Dictionary = p.walls[wj]
			if String(wd.m) == "wall" or bool(wd.sill):
				ok = false
		var off := _free_m(p, j, [4, 3, 5, 2, 6])
		if ok and off >= 0:
			p.rules.append("crate_far")
			p.bay(j).m_slots[off] = "O"
			var cn := p.node("H приносить ящик %d з %s назад у %s" % [p.crates.size(), _bay_name(j), _bay_name(col)])
			p.need(cn, _need_both(p, rng, j))
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "M", "col": j, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			p.patterns.append({"kind": "fetch_return", "crate": p.crates.size() - 1, "door_col": col + 1})
			return pn
		how = "here"
	p.rules.append("crate_" + how)
	match how:
		"shared":
			var cr: Dictionary = p.crates[shared]
			(cr.plates as Array).append([col, q])
			p.need(pn, int(cr.node))
			p.patterns.append({"kind": "shared_crate", "crate": shared, "plates": cr.plates.duplicate(true)})
			return pn
		"here":
			var off := _free_m(p, col, [3, 4, 5, 2, 6] if side == "right" else [4, 5, 3, 6, 2])
			if off < 0:
				p.failed = "ящик: немає місця"
				return pn
			p.bay(col).m_slots[off] = "O"
			var cn := p.node("ящик %d у %s" % [p.crates.size(), _bay_name(col)])
			p.need(cn, p.start_node)
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "M", "col": col, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			return pn
		"drop":
			var b := p.bay(col)
			if b.v == "solid":
				b.v = "hole"
				b.hole = HOLE_OFFSETS[rng.randi_range(0, HOLE_OFFSETS.size() - 1)]
			b.u_used = true
			b.drop = true
			# Ящик на колосниках поруч з отвором, з боку, звідки його треба штовхати до плити
			var prefs: Array = [b.hole - 1, b.hole + 2] if side == "right" else [b.hole + 2, b.hole - 1]
			var off := -1
			for o: int in prefs:
				if o >= 0 and o < BAY_W and b.u_slots[o] == "":
					off = o
					break
			if off < 0:
				p.failed = "скидання: немає місця"
				return pn
			b.u_slots[off] = "O"
			var cn := p.node("L зіштовхує ящик %d з колосників в отвір над %s" % [p.crates.size(), _bay_name(col)])
			p.need(cn, _need_light_u(p, rng, col, maxi(col, 0) if not p.loop else p.path_len - 1))
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "U", "col": col, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			p.patterns.append({"kind": "valve_drop", "crate": p.crates.size() - 1, "col": col})
			return pn
		"pocket":
			p.pocket = "fetch"
			var pb := p.bay(-1)
			pb.m_used = true
			var off := 5
			pb.m_slots[off] = "O"
			var letter := p.letters
			p.letters += 1
			var w: Dictionary = p.walls[0]
			w.m = "door"
			w.letter = letter
			var up := rng.randi_range(0, p.path_len - 2)
			var uoff := _put_u_plate(p, up, letter)
			var dn := p.node("двері %s до кишені відчинені" % LevelData.DOOR_CHARS[letter])
			var ln := p.node("L тримає плиту %s на колосниках над M%d" % [LevelData.PLATE_CHARS[letter], up])
			p.need(dn, ln)
			p.need(ln, _need_light_u(p, rng, up, 0))
			var cn := p.node("H приносить ящик %d з кишені в M0" % p.crates.size())
			p.need(cn, dn)
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "M", "col": -1, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			p.patterns.append({"kind": "fetch_return", "crate": p.crates.size() - 1, "door_col": 0})
			p.patterns.append({"kind": "hold_above", "door_col": 0, "letter": letter, "plate": [up, "U", uoff]})
			return pn
	return pn


## Зірка: на колосниках (задіяний відсік U, якнайдалі від першого кидка); без колосників — у відсіку манежу перед виходом.
static func _place_star(p: Plan, rng: RandomNumberGenerator) -> int:
	var cols: Array[int] = []
	for c in range(-1, p.path_len):
		if p.bay(c).u_used and not p.bay(c).u_rope:
			cols.append(c)
	if cols.is_empty():
		var sc := maxi(0, p.path_len - 2)
		var off := _free_m(p, sc, [4, 3, 5, 2, 6])
		if off < 0:
			p.failed = "зірка: немає місця"
			return -1
		p.bay(sc).m_slots[off] = "*"
		return p.node("зірка в M%d" % sc)
	var t0: int = p.throws[0] if p.throws.size() > 0 else 0
	var far := cols[0]
	for c in cols:
		if absi(c - t0) > absi(far - t0) or (absi(c - t0) == absi(far - t0) and rng.randi_range(0, 1) == 0):
			far = c
	var b := p.bay(far)
	var off := -1
	for o in [1, 7, 2, 6, 0, 8]:
		if b.u_slots[o] == "" and not _over_hole(b, o):
			off = o
			break
	if off < 0:
		p.failed = "зірка: немає місця на колосниках"
		return -1
	b.u_slots[off] = "*"
	var n := p.node("зірка на колосниках над %s" % _bay_name(far))
	if p.light_node.has(t0):
		p.need(n, p.light_node[t0])
	return n


## Герої на старті: дві вільні клітинки манежу M0.
static func _place_spawns(p: Plan) -> void:
	var b := p.bay(0)
	var got: Array[int] = []
	for o in [2, 3, 4, 5, 6, 1, 0, 7, 8]:
		if b.m_slots[o] == "":
			got.append(o)
		if got.size() == 2:
			break
	if got.size() < 2:
		p.failed = "старт: немає місця"
		return
	got.sort()
	b.m_slots[got[0]] = "2"
	b.m_slots[got[1]] = "1"


## Важка плита біля стіни відсіку. Праворуч — зі сходинкою між плитою й стіною: ящик зі сходинки до прорізу не дістане,
## тож двері його не викинуть на дальній бік, а сходинка стає порогом дверей (двері на рядок вище за підлогу, інакше
## важкий зі сходинки під притолоку не пролізе; як в атомі heavy_plate). Ліворуч (двері до кишені) — без сходинки: ящик,
## що спершу тисне цю плиту, важкий потім штовхає праворуч на другу плиту (спільний ресурс), а для цього треба стати
## ліворуч від ящика; ящик, викинутий дверима в кишеню, там нічого не відчиняє.
static func _put_heavy_plate(p: Plan, col: int, side: String, letter: int) -> int:
	var b := p.bay(col)
	var off := SLOT_RIGHT_PLATE if side == "right" else SLOT_LEFT_PLATE
	if b.m_slots[off] != "" or (side == "right" and b.m_slots[SLOT_RIGHT_STEP] != ""):
		p.failed = "важка плита: слот зайнятий"
		return off
	b.m_slots[off] = LevelData.HEAVY_PLATE_CHARS[letter]
	if side == "right":
		b.m_slots[SLOT_RIGHT_STEP] = "#"
		(p.walls[col + 1] as Dictionary).sill = true
	return off


static func _put_u_plate(p: Plan, col: int, letter: int) -> int:
	var b := p.bay(col)
	b.u_used = true
	for o in [7, 1, 6, 2, 8, 0]:
		if b.u_slots[o] == "" and not _over_hole(b, o):
			b.u_slots[o] = LevelData.PLATE_CHARS[letter]
			return o
	p.failed = "плита на колосниках: немає місця"
	return -1


static func _over_hole(b: Bay, o: int) -> bool:
	return b.v != "solid" and (o == b.hole or o == b.hole + 1)


static func _free_m(p: Plan, col: int, prefs: Array) -> int:
	var b := p.bay(col)
	for o: int in prefs:
		if b.m_slots[o] == "":
			return o
	return -1


## Варіанти без вимкнених палітрою кімнати; якщо палітра вимкнула всі — усі (щоб правило лишалося застосовним).
static func _palette(p: Plan, opts: Array) -> Array:
	var out: Array = []
	for o: Array in opts:
		if not p.off_rules.has(String(o[0])):
			out.append(o)
	return out if not out.is_empty() else opts


## Зважений вибір: opts — [[назва, вага], ...] у сталому порядку.
static func _pick(rng: RandomNumberGenerator, opts: Array) -> String:
	var total := 0
	for o: Array in opts:
		total += int(o[1])
	var r := rng.randi_range(0, total - 1)
	for o: Array in opts:
		r -= int(o[1])
		if r < 0:
			return String(o[0])
	return String(opts[0][0])


# === Розкладка: план → карта ==============================================================

## Перша колонка карти, з якої починається відсік у порядку малювання (кишеня є лише, якщо задіяна).
static func _first_col(p: Plan) -> int:
	return -1 if p.bay(-1).m_used else 0


## Ліва клітинка інтер'єру відсіку колонки c на карті.
static func bay_x(p: Plan, c: int) -> int:
	return 1 + (c - _first_col(p)) * (BAY_W + 1)


## Остання задіяна колонка манежу (у кімнаті-петлі відсіки праворуч можуть лишитися незадіяними — їх не малюємо).
static func _last_col(p: Plan) -> int:
	var last := 0
	for c in p.path_len:
		if p.bay(c).m_used:
			last = c
	return last


## Малює карту: відсіки, стіни (проходи, двері), стелю з отворами, канати, предмети.
static func render(p: Plan) -> PackedStringArray:
	var c0 := _first_col(p)
	var c1 := _last_col(p)
	var w := 1 + (c1 - c0 + 1) * (BAY_W + 1)
	var g: Array[String] = []
	for y in ROWS:
		g.append("#".repeat(w))
	for c in range(c0, c1 + 1):
		var b := p.bay(c)
		var x0 := bay_x(p, c)
		if b.m_used:
			_box(g, x0, M_FEET - TIER_H + 1, x0 + BAY_W - 1, M_FEET, ".")
		if b.u_rope:
			# Канат: коридор заввишки 1 над ним (стрибнути нікуди), під ним відкрито до манежу
			_box(g, x0, U_FEET, x0 + BAY_W - 1, U_FEET, ".")
			for y in SLAB_ROWS:
				_box(g, x0, y, x0 + BAY_W - 1, y, ".")
			_box(g, x0, SLAB_ROWS[0], x0 + BAY_W - 1, SLAB_ROWS[0], LevelData.ROPE_CHAR)
		elif b.u_used:
			_box(g, x0, U_FEET - TIER_H + 1, x0 + BAY_W - 1, U_FEET, ".")
		if b.v != "solid" and b.u_used and not b.u_rope:
			for y in SLAB_ROWS:
				_box(g, x0 + b.hole, y, x0 + b.hole + 1, y, ".")
		for o in BAY_W:
			var ch := b.m_slots[o]
			if ch == "E":
				_put(g, x0 + o, M_FEET - 1, "E")
				_put(g, x0 + o, M_FEET, "E")
			elif ch != "":
				_put(g, x0 + o, M_FEET, ch)
			if b.u_slots[o] != "":
				_put(g, x0 + o, U_FEET, b.u_slots[o])
		# Стіна ліворуч від відсіку (між c-1 і c)
		if c > c0:
			var wd: Dictionary = p.walls[c]
			var xw := x0 - 1
			match String(wd.m):
				"open":
					_box(g, xw, M_FEET - 1, xw, M_FEET, ".")
				"door":
					var lift := 1 if bool(wd.sill) else 0
					_box(g, xw, M_FEET - 1 - lift, xw, M_FEET - lift, LevelData.DOOR_CHARS[int(wd.letter)])
			var prev := p.bay(c - 1)
			if String(wd.u) == "open" and b.u_used and prev.u_used:
				var corridor := b.u_rope or prev.u_rope
				_box(g, xw, U_FEET if corridor else U_FEET - 1, xw, U_FEET, ".")
	return PackedStringArray(g)


## Дзеркало карти по горизонталі (вихід ліворуч): логіка та сама, малюнок інший.
static func mirror_rows(rows: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for line in rows:
		var r := ""
		for i in range(line.length() - 1, -1, -1):
			r += line[i]
		out.append(r)
	return out


## Патерни плану в клітинках карти: плити — Vector2i, двері — колонка стіни; ящики — індекс у LevelData (порядок читання).
static func patterns_in_cells(p: Plan) -> Array:
	var rows := render(p)
	var crate_cells: Array[Vector2i] = []
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] == "O":
				crate_cells.append(Vector2i(x, y))
	var out: Array = []
	for pat: Dictionary in p.patterns:
		var q := pat.duplicate(true)
		if pat.has("door_col"):
			q.door_x = bay_x(p, int(pat.door_col)) - 1
		for key in ["plate", "heavy"]:
			if pat.has(key):
				var a: Array = pat[key]
				q[key] = _cell(p, int(a[0]), String(a[1]), int(a[2]))
		if pat.has("plates"):
			var cells: Array = []
			for a: Array in pat.plates:
				cells.append(_cell(p, int(a[0]), "M", int(a[1])))
			q.plates = cells
		if pat.has("crate"):
			var cr: Dictionary = p.crates[int(pat.crate)]
			var cc := _cell(p, int(cr.col), String(cr.tier), int(cr.off))
			q.crate = crate_cells.find(cc)
		if pat.has("col"):
			q.x = bay_x(p, int(pat.col))
		out.append(q)
	return out


static func mirror_patterns(pats: Array, w: int) -> Array:
	var out: Array = []
	for pat: Dictionary in pats:
		var q := pat.duplicate(true)
		if q.has("door_x"):
			q.door_x = w - 1 - int(q.door_x)
		for key in ["plate", "heavy"]:
			if q.has(key):
				var v: Vector2i = q[key]
				q[key] = Vector2i(w - 1 - v.x, v.y)
		if q.has("plates"):
			var cells: Array = []
			for v: Vector2i in q.plates:
				cells.append(Vector2i(w - 1 - v.x, v.y))
			q.plates = cells
		if q.has("x"):
			q.x = w - 1 - int(q.x) - (BAY_W - 1)
		out.append(q)
	# Індекс ящика (crate) у дзеркалі не перераховуємо: realized шукає за клітинками будь-який ящик
	return out


static func _cell(p: Plan, col: int, tier: String, off: int) -> Vector2i:
	return Vector2i(bay_x(p, col) + off, U_FEET if tier == "U" else M_FEET)


## Граф залежностей словами: «вузол ← потрібні вузли», від цілі вглиб.
static func graph_text(p: Plan) -> PackedStringArray:
	var out := PackedStringArray()
	for i in p.nodes.size():
		var reqs := PackedStringArray()
		for e in p.edges:
			if e.x == i:
				reqs.append("n%d" % e.y)
		out.append("n%d %s%s" % [i, p.nodes[i].text, (" ← " + ", ".join(reqs)) if reqs.size() > 0 else ""])
	return out


static func _put(g: Array[String], x: int, y: int, ch: String) -> void:
	g[y] = g[y].substr(0, x) + ch + g[y].substr(x + 1)


static func _box(g: Array[String], x0: int, y0: int, x1: int, y1: int, ch: String) -> void:
	for y in range(y0, y1 + 1):
		g[y] = g[y].substr(0, x0) + ch.repeat(x1 - x0 + 1) + g[y].substr(x1 + 1)


# === Перевірка: розв'язок іде через патерни ====================================================

## Які патерни реалізовано в розв'язку s (консервативному, найкоротшому). Повертає {kinds, missing, detail}:
## kinds — різні види реалізованих патернів (+ role_swap, якщо L і H допомагають одне одному по черзі), missing — описи
## нереалізованих. Перевірки за станами шляху:
## - throw / rope: у розв'язку є кидок / хват каната;
## - crate_door / bridge / hold_above / and_lock: важкий перетинає стовпчик дверей, поки плити замка натиснуті саме тим, ким
##   задумано (ящик на важкій плиті; L на плиті згори чи за стіною);
## - shared_crate: той самий ящик стоїть на обох плитах (у різний час);
## - valve_drop: ящик з колосників опинився на манежі;
## - fetch_return: ящик з кишені пройшов її двері, а H побував у кишені й повернувся.
static func realized(s: PuzzleSolver, pats: Array) -> Dictionary:
	var m := s.model
	var path := s.path()
	var kinds := PackedStringArray()
	var missing := PackedStringArray()
	var helps: Array[String] = []   # хто кому допоміг, у порядку кроків розв'язку («H>L», «L>H»)
	var crate_cells := _crate_cells_along(m, path)
	for pat: Dictionary in pats:
		var ok := false
		match String(pat.kind):
			"throw":
				ok = _has_action(path, PuzzleModel.A_THROW)
			"rope":
				ok = _has_action(path, PuzzleModel.A_GRIP)
			"crate_door":
				ok = _cross_with(m, path, int(pat.door_x), [[pat.plate, "crate"]], helps, "")
			"bridge", "hold_above":
				ok = _cross_with(m, path, int(pat.door_x), [[pat.plate, "light"]], helps, "L>H")
			"and_lock":
				ok = _cross_with(m, path, int(pat.door_x), [[pat.plate, "light"], [pat.heavy, "crate"]], helps, "L>H")
			"shared_crate":
				var cells: Array = pat.plates
				for ci in crate_cells.size():
					var seen := 0
					for v: Vector2i in cells:
						if (crate_cells[ci] as Array).has(v):
							seen += 1
					if seen == cells.size():
						ok = true
			"valve_drop":
				for ci in crate_cells.size():
					var trail: Array = crate_cells[ci]
					if trail.size() > 0 and (trail[0] as Vector2i).y <= U_FEET and (trail[-1] as Vector2i).y >= M_FEET:
						ok = true
			"loop":
				# Петля — властивість розкладки: вихід у кишені за замком, ключі праворуч; розв'язна кімната її реалізує
				ok = true
			"fetch_return":
				var dx := int(pat.door_x)
				for ci in crate_cells.size():
					var trail: Array = crate_cells[ci]
					if trail.size() > 0 and _side(trail[0].x, dx) != _side(trail[-1].x, dx):
						ok = true
		if ok:
			if not kinds.has(String(pat.kind)):
				kinds.append(String(pat.kind))
		else:
			missing.append(String(pat.kind))
	# Обмін ролями: кидок (H допомагає L) і після нього L тримає замок для H — чи навпаки
	var first_throw := -1
	for i in path.size():
		if PuzzleModel.act_kind(int(path[i][1])) == PuzzleModel.A_THROW:
			first_throw = i
			break
	if first_throw >= 0 and helps.has("L>H"):
		kinds.append("role_swap")
	return {"kinds": kinds, "missing": missing}


static func _has_action(path: Array, kind: int) -> bool:
	for st: Array in path:
		if PuzzleModel.act_kind(int(st[1])) == kind:
			return true
	return false


## Клітинки кожного ящика вздовж шляху (без повторів поспіль): [[Vector2i, ...], ...].
static func _crate_cells_along(m: PuzzleModel, path: Array) -> Array:
	var st0: PackedInt32Array = path[0][0]
	var n := st0.size() - PuzzleModel.S_CRATES
	var out: Array = []
	for i in n:
		out.append([])
	for step: Array in path:
		var st: PackedInt32Array = step[0]
		for i in n:
			var c := st[PuzzleModel.S_CRATES + i]
			if c < 0:
				continue
			var v := Vector2i(m.cx[c], m.cy[c])
			var trail: Array = out[i]
			if trail.is_empty() or trail[-1] != v:
				trail.append(v)
	return out


## Чи є стан шляху (зокрема останній: вихід розв'язувач перевіряє досяжністю, без окремого кроку), у якому кожна клітинка з
## cells ([[Vector2i, хто], ...]) зайнята тим, ким задумано («crate» — якийсь ящик, «light» — легкий), і важкий досягає
## обох боків стовпчика дверей dx. Позиція героя в стані — представник його ділянки, тож перетин бачимо за досяжністю, а
## не за координатою. help — що дописати в helps, коли знайдено.
static func _cross_with(m: PuzzleModel, path: Array, dx: int, cells: Array, helps: Array[String], help: String) -> bool:
	for step: Array in path:
		var st: PackedInt32Array = step[0]
		if st[PuzzleModel.S_HEAVY] < 0:
			continue
		var all := true
		for cw: Array in cells:
			if not _occupied_by(m, st, cw[0], String(cw[1])):
				all = false
		if not all:
			continue
		var r := m.reach_of(st, PuzzleModel.HEAVY)
		if _reaches_column(m, r.vis, dx - 1) and _reaches_column(m, r.vis, dx + 1):
			if help != "":
				helps.append(help)
			return true
	return false


## Чи досяжна якась клітинка стовпчика x біля підлоги манежу (рядки від порога дверей до підлоги).
static func _reaches_column(m: PuzzleModel, vis: PackedByteArray, x: int) -> bool:
	if x < 0 or x >= m.W:
		return false
	for y in range(M_FEET - 2, M_FEET + 1):
		if vis[y * m.W + x] == 1:
			return true
	return false


static func _occupied_by(m: PuzzleModel, st: PackedInt32Array, v: Vector2i, who: String) -> bool:
	var c := v.y * m.W + v.x
	if who == "light":
		return st[PuzzleModel.S_LIGHT] == c
	for i in range(PuzzleModel.S_CRATES, st.size()):
		if st[i] == c:
			return true
	return false


static func _side(x: int, dx: int) -> int:
	return -1 if x < dx else 1


# === Дорогі фільтри ======================================================================

## Дозвільний пошук не коротший за консервативний, і кожен патерн потрібен (нокаути, дозвільно — навіть «шахрай» без
## нього не пройде): заборона кидка, прибрані ящики, замуровані двері кожного замка. Повертає "" чи причину.
static func verify_room(rows: PackedStringArray, s: PuzzleSolver, pats: Array) -> String:
	var perm := PuzzleModel.new(LevelData.parse(rows), PuzzleModel.MODE_PERMISSIVE, true, 0)
	if s.length > 0 and _run(perm, s.length - 1, PERM_LIMIT).status != PuzzleSolver.STATUS_NONE_WITHIN:
		return "perm"
	for k in knockouts(rows, pats):
		var r := _solve(k.rows, PuzzleModel.MODE_PERMISSIVE, int(k.ban), -1, PERM_LIMIT)
		if r.status != PuzzleSolver.STATUS_UNSOLVABLE:
			return "knock:%s:%s" % [k.what, r.status]
	return ""


## Нокаути патернів: [{what, rows, ban}] — без чого кімната має стати нерозв'язною.
static func knockouts(rows: PackedStringArray, pats: Array) -> Array:
	var out: Array = []
	var has_throw := false
	var has_rope := false
	var doors: Array[int] = []
	for pat: Dictionary in pats:
		if String(pat.kind) == "throw":
			has_throw = true
		if String(pat.kind) == "rope":
			has_rope = true
		if pat.has("letter") and not doors.has(int(pat.letter)):
			doors.append(int(pat.letter))
	if has_throw:
		out.append({"what": "throw", "rows": rows, "ban": PuzzleModel.BAN_THROW})
	if has_rope:
		out.append({"what": "rope", "rows": rows, "ban": PuzzleModel.BAN_GRIP})
	if "".join(rows).contains("O"):
		var no_crates := PackedStringArray()
		for line in rows:
			no_crates.append(line.replace("O", "."))
		out.append({"what": "crates", "rows": no_crates, "ban": 0})
	for l in doors:
		var sealed := PackedStringArray()
		for line in rows:
			sealed.append(line.replace(LevelData.DOOR_CHARS[l], "#"))
		out.append({"what": "door_" + LevelData.DOOR_CHARS[l], "rows": sealed, "ban": 0})
	return out


static func _solve(rows: PackedStringArray, mode: int, ban: int, bound: int, limit: int) -> PuzzleSolver:
	return _run(PuzzleModel.new(LevelData.parse(rows), mode, true, ban), bound, limit)


static func _run(m: PuzzleModel, bound: int, limit: int) -> PuzzleSolver:
	var s := PuzzleSolver.new(m)
	s.max_states = limit
	s.cost_bound = bound
	s.solve()
	return s


# === Підписи для звіту різноманіття ==========================================================

## Набір механізмів карти (за символами): однаковий спосіб рахувати для графових кімнат і кімнат з атомів.
static func mechanism_set(rows: PackedStringArray) -> PackedStringArray:
	var j := "".join(rows)
	var out := PackedStringArray()
	var marks := [["K", "throw"], ["u", "lift"], ["~", "rope"], ["=", "shelf"], ["S", "seesaw"], ["@", "ring"],
			["O", "crate"]]
	for mk: Array in marks:
		if j.contains(String(mk[0])):
			out.append(String(mk[1]))
	for ch in "efgh":
		if j.contains(ch):
			out.append("heavy_plate")
			break
	for ch in "abcd":
		if j.contains(ch):
			out.append("plate")
			break
	return out


## Підпис розв'язку: значущі кроки (ціна > 0) словами «дія.хто» — однаковий для графових кімнат і кімнат з атомів.
static func solution_signature(s: PuzzleSolver) -> String:
	var out := PackedStringArray()
	for step: Array in s.path():
		var a: int = step[1]
		if a == 0 or int(step[2]) == 0:
			continue
		out.append("%s.%s" % [PuzzleModel.A_NAMES[PuzzleModel.act_kind(a)], ["H", "L"][PuzzleModel.act_actor(a)]])
	return " ".join(out)


## Повернення назад у розв'язку: скільки разів значущі кроки змінюють напрям руху вздовж кімнати (крок по x між сусідніми
## значущими кроками щонайменше REVERSAL_DX). У коридорі з атомів дії йдуть зліва направо, тож повернень майже немає.
static func reversals(s: PuzzleSolver) -> int:
	var m := s.model
	var xs: Array[int] = []
	for step: Array in s.path():
		var a: int = step[1]
		if a == 0 or int(step[2]) == 0:
			continue
		var d := PuzzleModel.act_dest(a)
		if d >= 0:
			xs.append(m.cx[d])
	var n := 0
	var dir := 0
	var last := xs[0] if xs.size() > 0 else 0
	for x in xs:
		if absi(x - last) < REVERSAL_DX:
			continue
		var nd := 1 if x > last else -1
		if dir != 0 and nd != dir:
			n += 1
		dir = nd
		last = x
	return n


## Каркас карти: лише тверде й порожнє (предмети, плити, зони стерто) — підпис розкладки для звіту різноманіття.
static func skeleton(rows: PackedStringArray) -> String:
	var out := PackedStringArray()
	for line in rows:
		var r := ""
		for ch in line:
			r += "#" if ch == "#" else ("D" if "ABCD".contains(ch) else ("~" if ch == "~" else "."))
		out.append(r)
	return "\n".join(out).md5_text()
