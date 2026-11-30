class_name RoomGenerator
extends RefCounted
## Композитор кімнат генератора P5, ітерація 3 (docs/design/generator-p5.md, «Ітерації», «Атоми v2»): ставить 3–4 атоми
## GenAtoms у коридор від старту до виходу (GenAtoms.join), розкладає ящики, перейменовує літери, ставить зірку на
## ланцюжку, робить N спроб і бере найкращу за метрикою (PuzzleMetrics), що пройшла всі фільтри.
##
## Ящики. Головне джерело складності — ящик у двох ролях (X, N): ящик зі старту йде крізь транзитні атоми (crate_pass:
## «кидок», ліфт для легкого — вантаж крізь їхні двері) до атома-споживача (crates_in: важка плита, ліфт для важкого —
## плита чи противага). Тож «ланцюжок ящика» — 1–2 транзитні атоми й споживач одразу за стартом (або за майданчиком із
## ящиком, якщо перед ланцюжком ще один атом). Споживач поза ланцюжком бере свій ящик (crate = own). Атоми з crate_free
## чужого ящика не бачать: ланцюжок їх обходить.
##
## Фільтри кожної спроби, від дешевих до дорогих:
## 1. L0 — структурні правила (check_l0): карта розбирається, рамка суцільна, зірка одна, у кожних дверей є плита й навпаки,
##    ліфтів ≤ MAX_LIFTS (воріт ≤ PuzzleCore.MAX_GATES і літер ≤ MAX_LETTERS стежить композитор);
## 2. оцінка балу з мінікімнат атомів не далека від цілі (дешевий відсів без розв'язування, див. EST_OVER);
## 3. консервативний розв'язок знайдено (у межах CONS_LIMIT станів);
## 4. приманок немає: D = 0 (кожна плита й кожен ящик працюють у розв'язку — ні порожніх приманок, ні видимих зайвих
##    предметів);
## 5. ціль target: бал у межах і, якщо треба, жорсткі умови «складної» кімнати;
## 6. дозвільний пошук не коротший (межа cost − 1, PERM_LIMIT станів; ліміт — теж відмова);
## 7. ключові дії всіх атомів необхідні: з кожною забороною BAN_* розв'язку немає ні консервативно, ні дозвільно.
## Фільтри 6–7 дорогі (секунди), тож їх проходять лише кандидати, що пройшли 1–5, від найкращого балу вибору (rank_score:
## бал метрики мінус штраф за повтор виду атома), доки один не пройде.
##
## Детермінізм: власний RandomNumberGenerator(seed), вибір лише через randi_range, порядок — масиви; розв'язувач
## детермінований, межі пошуку — у станах, не в часі. Час лише міряємо (stats). Версії GEN_VERSION і GenAtoms.VERSION —
## у виводі: з ними й seed кімнату відтворено побайтово.

## Версія композитора: міняти, коли змінюється будь-що, що впливає на карту за тим самим seed.
const GEN_VERSION := 3

## Скільки атомів у кімнаті (без старту, майданчика з ящиком і виходу).
const ATOMS_MIN := 3
const ATOMS_MAX := 4
## Літер дверей у карті чотири (a–d), атом із дверима бере одну.
const MAX_LETTERS := 4
## Ліфтів у кімнаті щонайбільше (кожен — 10–12 воріт моделі з 31).
const MAX_LIFTS := 2
## Спроб на seed за замовчуванням.
const ATTEMPTS := 10
## Відсоток спроб із ланцюжком ящика (решта — атоми навмання; без ящика у двох ролях X = 0, і «складною» кімната не буде).
const CHAIN_PERCENT := 80
## Ліміти станів розв'язувача: консервативний розв'язок, дозвільна перевірка й заборони ключових дій.
const CONS_LIMIT := 30000
const PERM_LIMIT := 60000
## Скільки разів добирати вид атома під обмеження (літери, ворота, ліфти), перш ніж кинути спробу.
const PICK_TRIES := 8

## Оцінка балу спроби до розв'язування — сума балів мінікімнат її атомів (atom_metrics). На вибірці 72 спроб бал кімнати
## був нижчим за оцінку на 0–4 і вищим щонайбільше на 2 (ящик у двох ролях додає X), тож спробу, оцінка якої нижча за ціль
## більш ніж на EST_OVER чи вища більш ніж на EST_UNDER, не розв'язуємо: вона майже напевно мимо цілі, а розв'язування —
## секунда. Відсів лише економить час: кімнату, що пройшла, перевіряють усі фільтри.
const EST_OVER := 2.0
const EST_UNDER := 5.0
## Щонайменше атомів зі злагодженістю на відстані (CA мінікімнати) для «складної» (як PuzzleMetrics.HARD_MIN_APART).
const HARD_MIN_APART := PuzzleMetrics.HARD_MIN_APART

## Ціль «складна»: складніше за «Гарматне ядро II» (бал 13, generator-p5.md, калібрування) і жорсткі умови виконано.
const HARD_MIN_SCORE := 13.0

## Різноманіття: за кожен атом, вид якого в кімнаті вже є (ліфт для легкого й ліфт для важкого разом), кандидат при виборі
## найкращого втрачає стільки балів. Другий атом того самого виду додає бал метрики (кроки, P), але гравці вдруге
## розгадують ту саму механіку — нового «ага» немає. 3 ≈ бал мінікімнати одного атома (atom_metrics: 2–4), тобто повтор
## важить, ніби атома немає. На бал кімнати (метрика) і на ціль не впливає — лише на вибір серед кандидатів.
const REPEAT_PENALTY := 3.0


## Ціль «складна кімната» (за замовчуванням).
static func target_hard(attempts := ATTEMPTS) -> Dictionary:
	return {"min_score": HARD_MIN_SCORE, "max_score": 1000.0, "hard": true, "attempts": attempts, "check_all": false,
			"verify": true}


## Ціль «бал у [lo, hi]» без жорстких умов — легші кімнати для кривої складності.
static func target_range(lo: float, hi: float, attempts := ATTEMPTS) -> Dictionary:
	return {"min_score": lo, "max_score": hi, "hard": false, "attempts": attempts, "check_all": false, "verify": true}


## Генерує кімнату за seed. target — target_hard() чи target_range() (поля, яких немає, беруться з target_hard()):
## min_score, max_score, hard, attempts, check_all (дорогі фільтри для всіх кандидатів — лише для звіту, щоб поміряти
## частку вдалих; на вибір кімнати не впливає), verify (false — без дорогих фільтрів 6–7: швидкі тести детермінізму й
## властивостей; така кімната не перевірена на обходи).
## Повертає {ok, seed, version, atoms_version, rows, latch, solution, length, metrics, score, rank, atoms, attempt, stats}
## (score — бал метрики, rank — бал вибору з поправкою на різноманіття, rank_score).
## ok = false — жодна спроба не пройшла всіх фільтрів (rows порожні).
static func generate(seed: int, target: Dictionary = {}) -> Dictionary:
	var tg := target_hard()
	for k: String in target.keys():
		tg[k] = target[k]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var t0 := Time.get_ticks_msec()
	var stats := {"attempts": int(tg.attempts), "composed": 0, "l0": 0, "estimate": 0, "solved": 0, "no_decoys": 0,
			"target": 0, "verified": 0, "checked": 0, "perm_fail": 0, "key_fail": 0, "limit": 0, "cons_ms": 0, "verify_ms": 0,
			"msec": 0, "scores": []}
	var cands: Array = []   # [бал, номер спроби, план, розв'язок, метрика]
	for i in int(tg.attempts):
		var plan := _compose(rng)
		if plan.is_empty():
			continue
		stats.composed += 1
		var rows: PackedStringArray = plan.rows
		if not check_l0(rows).is_empty():
			continue
		stats.l0 += 1
		# Оцінка до розв'язування: бал кімнати близький до суми балів мінікімнат атомів (на 0–4 нижчий, рідко на 1–2
		# вищий), а «складна» без атома зі злагодженістю на відстані (CA) не буває
		if float(plan.est) + EST_OVER < float(tg.min_score) or float(plan.est) - EST_UNDER > float(tg.max_score) \
				or (bool(tg.hard) and int(plan.est_ca) < HARD_MIN_APART):
			continue
		stats.estimate += 1
		var tc := Time.get_ticks_msec()
		var s := _solve(rows, PuzzleModel.MODE_CONSERVATIVE, 0, -1, CONS_LIMIT)
		stats.cons_ms += Time.get_ticks_msec() - tc
		if s.status != PuzzleSolver.STATUS_SOLVED:
			if s.status == PuzzleSolver.STATUS_LIMIT:
				stats.limit += 1
			continue
		stats.solved += 1
		var mt := PuzzleMetrics.compute(s, false)
		(stats.scores as Array).append(mt.score)
		if mt.D > 0.0:
			continue
		stats.no_decoys += 1
		if mt.score < float(tg.min_score) or mt.score > float(tg.max_score) or (bool(tg.hard) and not mt.hard):
			continue
		stats.target += 1
		cands.append([rank_score(mt.score, plan.atoms), i, plan, s, mt])
	# Найкращий бал з поправкою на різноманіття першим; за рівного — раніша спроба (порядок детермінований)
	cands.sort_custom(func(x: Array, y: Array) -> bool:
		return x[0] > y[0] or (x[0] == y[0] and x[1] < y[1]))
	var best: Array = []
	for c: Array in cands:
		if not best.is_empty() and not bool(tg.check_all):
			break
		var tv := Time.get_ticks_msec()
		var why := _verify(c[2], c[3]) if bool(tg.verify) else ""
		stats.verify_ms += Time.get_ticks_msec() - tv
		stats.checked += 1
		if why == "":
			stats.verified += 1
			if best.is_empty():
				best = c
		elif why == "perm":
			stats.perm_fail += 1
		else:
			stats.key_fail += 1
	stats.msec = Time.get_ticks_msec() - t0
	var out := {"ok": not best.is_empty(), "seed": seed, "version": GEN_VERSION, "atoms_version": GenAtoms.VERSION,
			"rows": PackedStringArray(), "latch": [], "solution": PackedStringArray(), "length": -1, "metrics": null,
			"score": 0.0, "rank": 0.0, "atoms": [], "attempt": -1, "stats": stats}
	if best.is_empty():
		return out
	var bs: PuzzleSolver = best[3]
	var plan: Dictionary = best[2]
	out.rows = plan.rows
	out.solution = bs.describe()
	out.length = bs.length
	out.metrics = best[4]
	out.score = (best[4] as PuzzleMetrics).score
	out.rank = best[0]
	out.atoms = plan.atoms
	out.attempt = best[1]
	return out


## Бал для вибору серед кандидатів: бал метрики мінус REPEAT_PENALTY за кожен повтор виду атома.
static func rank_score(score: float, atoms: Array) -> float:
	return score - REPEAT_PENALTY * kind_repeats(atoms)


## Скільки атомів плану повторюють вид, який у кімнаті вже є (atoms — [{kind, …}] з плану).
static func kind_repeats(atoms: Array) -> int:
	var seen: Array[String] = []
	var n := 0
	for a: Dictionary in atoms:
		if seen.has(a.kind):
			n += 1
		else:
			seen.append(a.kind)
	return n


## Хеш карти (золоті seed у тестах): md5 рядків через «\n».
static func rows_hash(rows: PackedStringArray) -> String:
	return "\n".join(rows).md5_text()


# === Композиція ======================================================================

## Кеш метрик мінікімнат атомів: «вид|параметри» → {score, L, CA}. Чиста функція від атома, тож кеш на детермінізм не
## впливає.
static var _atom_metrics := {}


## Метрика мінікімнати атома (старт + атом + вихід, консервативно): основа оцінки балу спроби до розв'язування.
static func atom_metrics(kind: String, params: Dictionary) -> Dictionary:
	var key := kind + "|" + var_to_str(params)
	if _atom_metrics.has(key):
		return _atom_metrics[key]
	var res := {"score": 0.0, "L": 0, "CA": 0}
	var s := _solve(GenAtoms.mini_room(GenAtoms.make(kind, null, params)), PuzzleModel.MODE_CONSERVATIVE, 0, -1,
			CONS_LIMIT)
	if s.status == PuzzleSolver.STATUS_SOLVED:
		var mt := PuzzleMetrics.compute(s, false)
		res = {"score": mt.score, "L": mt.L, "CA": mt.CA}
	_atom_metrics[key] = res
	return res


## Одна спроба: вибір атомів і ящиків, зірка, літери, склейка. Повертає {rows, atoms, start_crates, chain, est, est_ca}
## (atoms — [{kind, params, letter, star, key_bans, depot_before}]) або {} (обмеження не вдалося виконати за PICK_TRIES).
static func _compose(rng: RandomNumberGenerator) -> Dictionary:
	var n := rng.randi_range(ATOMS_MIN, ATOMS_MAX)
	var seq: Array[GenAtoms.Atom] = []
	var budget := {"letters": 0, "lifts": 0, "gates": 0}
	var depot_at := -1      # перед яким атомом майданчик з ящиком (-1 — ящики на старті)
	var start_crates := 0
	var chain := rng.randi_range(0, 99) < CHAIN_PERCENT
	if chain:
		var prefix := rng.randi_range(0, 1)    # атом перед ланцюжком (тоді ящик — на майданчику за ним)
		# Транзитних атомів щонайбільше стільки, скільки транзитних видів (кожне «ага» раз): з ітерації 4 це лише кидок
		var passes := rng.randi_range(1, mini(mini(2, n - 1 - prefix), _pass_kinds().size()))
		for i in prefix:
			if not _push_atom(seq, budget, rng, GenAtoms.KINDS, "own"):
				return {}
		for i in passes:
			if not _push_atom(seq, budget, rng, _pass_kinds(), ""):
				return {}
		if not _push_atom(seq, budget, rng, _consumer_kinds(), "in"):
			return {}
		if prefix > 0:
			depot_at = prefix
		else:
			start_crates = 1
	while seq.size() < n:
		if not _push_atom(seq, budget, rng, GenAtoms.KINDS, "own"):
			return {}
	# Зірка — в одному з атомів, де вона на ланцюжку; якщо таких немає — біля виходу
	var spots: Array[int] = []
	for i in seq.size():
		if seq[i].star_spot.x >= 0:
			spots.append(i)
	var star_atom := spots[rng.randi_range(0, spots.size() - 1)] if spots.size() > 0 else -1
	var parts: Array = [GenAtoms.start_pad(start_crates)]
	var atoms_out: Array = []
	var letter := 0
	for i in seq.size():
		var a := seq[i]
		if i == depot_at:
			parts.append(_depot(1))
		var rows := GenAtoms.with_star(a) if i == star_atom else a.rows.duplicate()
		var let := -1
		if _has_letter(rows):
			let = letter
			rows = GenAtoms.relabel(rows, letter)
			letter += 1
		var b := GenAtoms.Atom.new()
		b.kind = a.kind
		b.rows = rows
		b.in_y = a.in_y
		b.out_y = a.out_y
		parts.append(b)
		atoms_out.append({"kind": a.kind, "params": a.params, "letter": let, "star": i == star_atom,
				"key_bans": a.key_bans, "depot_before": i == depot_at})
	parts.append(GenAtoms.exit_pad(star_atom < 0))
	var est := 0.0
	var est_ca := 0
	for a in seq:
		var am := atom_metrics(a.kind, a.params)
		est += float(am.score)
		est_ca += int(am.CA)
	return {"rows": GenAtoms.join(parts), "atoms": atoms_out, "start_crates": start_crates, "chain": chain,
			"est": est, "est_ca": est_ca}


## Додає атом виду з kinds (навмання, з «ага», якого в кімнаті ще немає) у межах бюджету. crate: "in" — споживач бере ящик з
## входу; "own" — споживач зі своїм ящиком; "" — атом без ящиків. false — не вдалося за PICK_TRIES.
static func _push_atom(seq: Array[GenAtoms.Atom], budget: Dictionary, rng: RandomNumberGenerator,
		kinds: Array[String], crate: String) -> bool:
	var allowed: Array[String] = []
	for k in kinds:
		if k == "lift" and int(budget.lifts) >= MAX_LIFTS:
			continue
		allowed.append(k)
	if allowed.is_empty():
		return false
	var used: Array[String] = []
	for a in seq:
		used.append(_aha_id(a.kind, a.params))
	for t in PICK_TRIES:
		var kind := allowed[rng.randi_range(0, allowed.size() - 1)]
		var vs: Array[Dictionary] = []
		for p in _variants_for(kind, crate):
			if not used.has(_aha_id(kind, p)):
				vs.append(p)
		if vs.is_empty():
			continue
		var a := GenAtoms.make(kind, null, vs[rng.randi_range(0, vs.size() - 1)])
		var uses_letter := 1 if _has_letter(a.rows) else 0
		if int(budget.letters) + uses_letter > MAX_LETTERS or int(budget.gates) + a.gates > PuzzleCore.MAX_GATES:
			continue
		budget.letters = int(budget.letters) + uses_letter
		budget.gates = int(budget.gates) + a.gates
		if kind == "lift":
			budget.lifts = int(budget.lifts) + 1
		seq.append(a)
		return true
	return false


## «Ага» атома для правила «кожне ага в кімнаті раз»: вид, а в ліфта ще й хто їде (ліфт для легкого й для важкого —
## різні задуми). Два однакові «ага» в кімнаті — повтор, а не складність.
static func _aha_id(kind: String, params: Dictionary) -> String:
	return kind + "/" + String(params.get("rider", ""))


## Варіанти виду під роль ящика: "in" — лише ті, що беруть ящик з входу; "own" — без ящика з входу (споживачі зі своїм);
## "" — транзитні (crate_pass) без своїх ящиків.
static func _variants_for(kind: String, crate: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Dictionary in GenAtoms.variants(kind):
		var a := GenAtoms.make(kind, null, p)
		match crate:
			"in":
				if a.crates_in > 0:
					out.append(p)
			"own":
				if a.crates_in == 0:
					out.append(p)
			_:
				if a.crate_pass:
					out.append(p)
	return out


## Види транзитних атомів і споживачів (з варіантами відповідної ролі) у порядку GenAtoms.KINDS.
static func _pass_kinds() -> Array[String]:
	var out: Array[String] = []
	for k in GenAtoms.KINDS:
		if not _variants_for(k, "").is_empty():
			out.append(k)
	return out


static func _consumer_kinds() -> Array[String]:
	var out: Array[String] = []
	for k in GenAtoms.KINDS:
		if not _variants_for(k, "in").is_empty():
			out.append(k)
	return out


## Чи є в карті плита чи двері (літера a атома).
static func _has_letter(rows: PackedStringArray) -> bool:
	for line in rows:
		if line.contains("a") or line.contains("e") or line.contains("A"):
			return true
	return false


## Майданчик з ящиками посеред коридору (ящики для ланцюжка, коли перед ним ще один атом): рівна підлога, n ящиків.
static func _depot(crates: int) -> GenAtoms.Atom:
	var a := GenAtoms.Atom.new()
	a.kind = "depot"
	var floor_row := ".." + "O.".repeat(crates)
	var w := floor_row.length()
	a.rows = PackedStringArray(["#".repeat(w), ".".repeat(w), floor_row, "#".repeat(w)])
	a.in_y = 2
	a.out_y = 2
	a.crates_own = crates
	return a


# === Фільтри =========================================================================

## L0: структурні правила карти. Повертає список порушень (порожній — карта годиться).
static func check_l0(rows: PackedStringArray) -> PackedStringArray:
	var errs := PackedStringArray()
	if rows.is_empty():
		errs.append("порожня карта")
		return errs
	var w := rows[0].length()
	for line in rows:
		if line.length() != w:
			errs.append("карта не прямокутна")
			return errs
	var lvl := LevelData.parse(rows)
	if not lvl.errors.is_empty():
		errs.append("LevelData: %s" % ", ".join(lvl.errors))
	var h := rows.size()
	if rows[0] != "#".repeat(w) or rows[h - 1] != "#".repeat(w):
		errs.append("стеля чи низ не суцільні")
	for y in h:
		if rows[y][0] != "#" or rows[y][w - 1] != "#":
			errs.append("бічна стіна не суцільна (рядок %d)" % y)
			break
	if lvl.stars.size() != 1:
		errs.append("зірок %d, а треба 1" % lvl.stars.size())
	if lvl.exit_cells.size() != 4:
		errs.append("вихід не 2 × 2")
	var plate_letters := {}
	for p: Dictionary in lvl.plates:
		plate_letters[int(p.letter)] = true
	var door_letters := {}
	for d: Dictionary in lvl.doors:
		door_letters[int(d.letter)] = true
	for l in 4:
		if plate_letters.has(l) != door_letters.has(l):
			errs.append("літера %s: плита без дверей чи двері без плити" % LevelData.DOOR_CHARS[l])
	if lvl.lifts.size() > MAX_LIFTS:
		errs.append("ліфтів %d > %d" % [lvl.lifts.size(), MAX_LIFTS])
	return errs


## Дорогі фільтри кандидата: дозвільний пошук не коротший і ключові дії атомів необхідні. Повертає "" (пройшов), "perm"
## чи "key:<заборона>".
## Моделі будуються раз на режим і перевикористовуються між заборонами (PuzzleModel.set_banned). Спершу дозвільний
## пошук із межею (на вибірці відсіює частіше за заборони), далі консервативні заборони (дешеві), далі дозвільні.
static func _verify(plan: Dictionary, s: PuzzleSolver) -> String:
	var rows: PackedStringArray = plan.rows
	var bans := key_bans(plan)
	var perm := PuzzleModel.new(LevelData.parse(rows), PuzzleModel.MODE_PERMISSIVE, true, 0)
	if s.length > 0 and _run(perm, s.length - 1, PERM_LIMIT).status != PuzzleSolver.STATUS_NONE_WITHIN:
		return "perm"
	var cons := s.model
	for ban in bans:
		cons.set_banned(ban)
		if _run(cons, -1, PERM_LIMIT).status != PuzzleSolver.STATUS_UNSOLVABLE:
			cons.set_banned(0)
			return "key:%d" % ban
	cons.set_banned(0)
	for ban in bans:
		perm.set_banned(ban)
		if _run(perm, -1, PERM_LIMIT).status != PuzzleSolver.STATUS_UNSOLVABLE:
			return "key:%d" % ban
	return ""


## Ключові дії всіх атомів плану без повторів, у порядку атомів.
static func key_bans(plan: Dictionary) -> PackedInt32Array:
	var out := PackedInt32Array()
	for a: Dictionary in plan.atoms:
		for ban: int in a.key_bans:
			if not out.has(ban):
				out.append(ban)
	return out


static func _solve(rows: PackedStringArray, mode: int, ban: int, bound: int, limit: int) -> PuzzleSolver:
	return _run(PuzzleModel.new(LevelData.parse(rows), mode, true, ban), bound, limit)


static func _run(m: PuzzleModel, bound: int, limit: int) -> PuzzleSolver:
	var s := PuzzleSolver.new(m)
	s.max_states = limit
	s.cost_bound = bound
	s.solve()
	return s
