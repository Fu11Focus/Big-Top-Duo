extends SceneTree
## Звіт абстрактної моделі P5 (docs/design/generator-p5.md, solver-v2-plan.md): прогони, що не вміщаються в
## tools/test.sh. Кімнати — усі 11 з Rooms.LIST (уроки, P4, v2).
##
## Запуск: godot --headless --path . --script res://tools/gen_report.gd -- [розділи] [seed-ів] [all]
## Розділи (через кому, за замовчуванням усі, крім gen): solve, calib, keys, perm, atoms, gen.
## - solve — консервативні розв'язки: довжина, час, кроки, метрика;
## - calib — таблиця калібрування метрики з оцінками плейтестів;
## - keys — ключові дії кімнат v2: без них (BAN_*) кімната не розв'язується;
## - perm — дозвільний режим (ривок, допуски, F_TIGHT) не знаходить коротшого: обходу немає;
## - atoms — бібліотека атомів (scripts/gen/atoms.gd): мінікімната кожного варіанта — L, ціна, бал, час, ключові дії;
## - gen — композитор (scripts/gen/room_generator.gd): seed-и 1..N (другий аргумент, за замовчуванням GEN_SEEDS), ціль
##   «складна»: частка вдалих спроб на кожному фільтрі, час, розподіл балів і атомів, схожість кімнат (різні набори
##   атомів), карти й розв'язки GEN_TOP найкращих (за балом вибору з поправкою на різноманіття). Третій
##   аргумент all — дорогі фільтри для всіх кандидатів, а не лише до першого вдалого (точна частка вдалих, довше).

const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
## Ліміт розкритих станів для доведень «не розв'язується» (більше — довше, але відповідь певніша).
const LIMIT := 60000

## Оцінки плейтестів (generator-p5.md, «Калібрування»; v2 — плейтест механік v2).
const PLAYTEST := {
	"room.seesaw.title": "легко",
	"room.throw.title": "легко",
	"room.poster.title": "легко",
	"room.plate.title": "легко",
	"room.two_plates.title": "легко",
	"room.swap.title": "легко",
	"room.ticket.title": "легко",
	"room.counterweight.title": "легко",
	"room.lift_strongman.title": "цікаво / середньо",
	"room.chasm.title": "цікаво / середньо",
	"room.cannonball_v2.title": "думав 3+ хв",
}

## Ключові дії кімнат v2: [назва кімнати, заборона, що забороняє].
const KEYS := [
	["room.lift_strongman.title", PuzzleModel.BAN_GRIP, "хват каната"],
	["room.lift_strongman.title", PuzzleModel.BAN_LIFT, "хід ліфта (у задуманому розв'язку ліфт стоїть — очікувано розв'язна)"],
	["room.chasm.title", PuzzleModel.BAN_BREAK, "ламання полиці"],
	["room.chasm.title", PuzzleModel.BAN_GRIP, "хват каната"],
	["room.chasm.title", PuzzleModel.BAN_SEESAW, "дошка"],
	["room.cannonball_v2.title", PuzzleModel.BAN_LIFT, "хід ліфта"],
	["room.cannonball_v2.title", PuzzleModel.BAN_THROW, "кидок"],
	["room.cannonball_v2.title", PuzzleModel.BAN_SEESAW, "дошка"],
]

## Скільки seed-ів у розділі gen за замовчуванням і скільки найкращих кімнат показати.
const GEN_SEEDS := 50
const GEN_TOP := 5

var _cons := {}   # індекс кімнати → консервативний розв'язок


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var sections := PackedStringArray(["solve", "calib", "keys", "perm", "atoms"])
	if args.size() > 0:
		sections = args[0].split(",")
	var t0 := Time.get_ticks_msec()
	if sections.has("solve"):
		_section_solve()
	if sections.has("calib"):
		_section_calib()
	if sections.has("keys"):
		_section_keys()
	if sections.has("perm"):
		_section_permissive()
	if sections.has("atoms"):
		_section_atoms()
	if sections.has("gen"):
		_section_gen(int(args[1]) if args.size() > 1 else GEN_SEEDS, args.size() > 2 and args[2] == "all")
	print("\nГотово за %d с" % ((Time.get_ticks_msec() - t0) / 1000))
	quit()


## Консервативні розв'язки всіх кімнат: довжина, час, кроки (з підкиданнями дошкою), метрика.
func _section_solve() -> void:
	print("\n## Консервативний режим: усі кімнати")
	for i in Rooms.count():
		var title := Rooms.title_key(i)
		var s := _cons_of(i)
		print("  %-26s %s L=%d станів=%d %d мс\n      %s" % [title, s.status, s.length, s.states.size(), s.msec,
				" | ".join(s.describe())])
		if s.status == PuzzleSolver.STATUS_SOLVED:
			var m := PuzzleMetrics.compute(s)
			print("      ", m.summary())
			for o: int in m.roles:
				print("      предмет %d: ролі %s" % [o, m.roles[o]])
			for w in m.warnings:
				print("      увага: ", w)


## Таблиця калібрування: метрика проти оцінки плейтесту. Ціль (solver-v2-plan.md, розділ 4): кожна кімната v2 вища за
## найскладніший урок / P4, «Гарматне ядро II» — найвище.
func _section_calib() -> void:
	print("\n## Калібрування метрики (11 кімнат)")
	print("  %-26s %-8s %4s %4s %3s %3s %3s %3s %5s %-9s %s" % ["кімната", "статус", "ціна", "L", "X", "N", "C", "CA",
			"бал", "складна", "плейтест"])
	var easy_max := 0.0
	var scores := {}
	for i in Rooms.count():
		var title := Rooms.title_key(i)
		var s := _cons_of(i)
		if s.status != PuzzleSolver.STATUS_SOLVED:
			print("  %-26s %-8s" % [title, s.status])
			continue
		var m := PuzzleMetrics.compute(s)
		scores[title] = m.score
		if PLAYTEST.get(title, "") == "легко":
			easy_max = maxf(easy_max, m.score)
		print("  %-26s %-8s %4d %4d %3d %3d %3d %3d %5.1f %-9s %s" % [title, s.status, s.length, m.L, m.X, m.N, m.C,
				m.CA, m.score, "так" if m.hard else "ні", PLAYTEST.get(title, "?")])
	print("  найвищий бал уроків і P4: %.1f" % easy_max)
	for title: String in scores:
		if PLAYTEST.get(title, "") != "легко":
			var v: float = scores[title]
			print("  %-26s %.1f %s" % [title, v, "вище" if v > easy_max else ("врівень" if v == easy_max else "НИЖЧЕ")])


## Ключові дії кімнат v2: без дії (BAN_*) кімната не розв'язується.
func _section_keys() -> void:
	print("\n## Ключові дії кімнат v2 (консервативно)")
	for k: Array in KEYS:
		var i := _index(k[0])
		var s := _solve(i, CONS, -1, k[1])
		print("  %-26s без «%s»: %s (%d мс)" % [k[0], k[2], s.status, s.msec])


## Дозвільний пошук не знаходить коротшого за консервативний (A* з межею L − 1): обходу немає.
func _section_permissive() -> void:
	print("\n## Дозвільний режим не коротший")
	for i in Rooms.count():
		var title := Rooms.title_key(i)
		var c := _cons_of(i)
		if c.status != PuzzleSolver.STATUS_SOLVED or c.length == 0:
			continue
		var p := _solve(i, PERM, c.length - 1)
		print("  %-26s консервативно L=%d; дозвільно з межею %d: %s L=%d (%d мс) %s" % [title, c.length, c.length - 1,
				p.status, p.length, p.msec, " | ".join(p.describe())])


## Атоми генератора: мінікімната (старт + атом + вихід) кожного варіанта. L і бал — метрика; ціна — ціна розв'язку;
## «ключ» — кожна оголошена заборона BAN_* робить мінікімнату нерозв'язною (к — консервативно, д — дозвільно);
## «дозв.» — дозвільний пошук з межею ціна − 1 (none_within — коротшого немає).
func _section_atoms() -> void:
	print("\n## Атоми (мінікімнати)")
	print("  %-12s %-28s %3s %4s %3s %5s %6s %6s %-14s %-12s %s" % ["атом", "варіант", "L", "ціна", "P", "бал", "станів",
			"мс", "ключ (к/д)", "дозв.", "ящики"])
	for kind: String in GenAtoms.KINDS:
		for p: Dictionary in GenAtoms.variants(kind):
			var a := GenAtoms.make(kind, null, p)
			var room := GenAtoms.mini_room(a)
			var s := _solve_rows(room, CONS, -1, 0)
			if s.status != PuzzleSolver.STATUS_SOLVED:
				print("  %-12s %-28s %s" % [kind, var_to_str(p), s.status])
				continue
			var m := PuzzleMetrics.compute(s)
			var keys := PackedStringArray()
			for ban: int in a.key_bans:
				var kc := _solve_rows(room, CONS, -1, ban).status == PuzzleSolver.STATUS_UNSOLVABLE
				var kp := _solve_rows(room, PERM, -1, ban).status == PuzzleSolver.STATUS_UNSOLVABLE
				keys.append("%d:%s/%s" % [ban, "так" if kc else "НІ", "так" if kp else "НІ"])
			var perm := "—" if s.length == 0 else _solve_rows(room, PERM, s.length - 1, 0).status
			var crates := "%d свій, %d з входу" % [a.crates_own, a.crates_in] if a.crates_own + a.crates_in > 0 else "—"
			print("  %-12s %-28s %3d %4d %3d %5.1f %6d %6d %-14s %-12s %s" % [kind, var_to_str(p).replace("\n", " "),
					m.L, s.length, m.P, m.score, s.states.size(), s.msec, ",".join(keys), perm, crates])
			print("      ага: %s; ворота %d, механізми %s; %s" % [a.aha, a.gates, a.mechs, " | ".join(s.describe())])


## Композитор на seed-ах 1..n, ціль «складна» (RoomGenerator.target_hard()). check_all — дорогі фільтри для всіх
## кандидатів (частка вдалих точна), інакше лише до першого вдалого на seed.
func _section_gen(n: int, check_all: bool) -> void:
	print("\n## Композитор: %d seed, ціль «складна» (бал ≥ %.0f і жорсткі умови), %d спроб на seed%s" % [n,
			RoomGenerator.HARD_MIN_SCORE, RoomGenerator.ATTEMPTS, ", дорогі фільтри для всіх" if check_all else ""])
	print("  версія композитора %d, атомів %d" % [RoomGenerator.GEN_VERSION, GenAtoms.VERSION])
	var keys: Array[String] = ["attempts", "composed", "l0", "estimate", "solved", "no_decoys", "target", "checked",
			"verified", "perm_fail", "key_fail", "limit"]
	var tot := {}
	for k in keys:
		tot[k] = 0
	var ok: Array = []
	var all_scores: Array[float] = []
	var times: Array[int] = []
	var cons_ms := 0
	var verify_ms := 0
	var t0 := Time.get_ticks_msec()
	for seed in range(1, n + 1):
		var tg := RoomGenerator.target_hard()
		tg.check_all = check_all
		var r := RoomGenerator.generate(seed, tg)
		var st: Dictionary = r.stats
		for k in keys:
			tot[k] += int(st[k])
		for sc: float in st.scores:
			all_scores.append(sc)
		times.append(int(st.msec))
		cons_ms += int(st.cons_ms)
		verify_ms += int(st.verify_ms)
		var kinds := PackedStringArray()
		for a: Dictionary in r.atoms:
			kinds.append(a.kind + ("/" + String(a.params.rider) if a.params.has("rider") else ""))
		print("  seed %3d %s бал %4.1f (вибір %4.1f)  кандидатів %d, перевірено %d, пройшло %d  %5.1f с  %s" % [seed,
				"так" if r.ok else "ні ", r.score, r.rank, st.target, st.checked, st.verified, st.msec / 1000.0, " → ".join(kinds)])
		if r.ok:
			ok.append(r)
	var total_s := (Time.get_ticks_msec() - t0) / 1000.0
	print("\n  Seed-ів з кімнатою: %d з %d (%.0f%%)" % [ok.size(), n, 100.0 * ok.size() / maxf(1.0, n)])
	var att := float(tot.attempts)
	print("  Спроби (усього %d): складено %d, L0 %d, оцінка %d, розв'язано %d, без приманок %d, у цілі %d (%.0f%% спроб)" % [
			tot.attempts, tot.composed, tot.l0, tot.estimate, tot.solved, tot.no_decoys, tot.target,
			100.0 * tot.target / maxf(1.0, att)])
	print("  Дорогі фільтри: перевірено %d, пройшло %d, дозвільно коротше %d, ключова дія не потрібна %d; ліміт станів %d" % [
			tot.checked, tot.verified, tot.perm_fail, tot.key_fail, tot.limit])
	var pass_rate := float(tot.verified) / maxf(1.0, float(tot.checked))
	print("  Частка вдалих спроб (у цілі × пройшли дорогі): %.0f%% × %.0f%% = %.0f%%%s" % [100.0 * tot.target / maxf(1.0, att),
			100.0 * pass_rate, 100.0 * tot.target / maxf(1.0, att) * pass_rate,
			"" if check_all else " (дорогі — лише до першого вдалого на seed, оцінка)"])
	times.sort()
	var med := times[times.size() / 2] if times.size() > 0 else 0
	print("  Час: усього %.0f с; на seed медіана %.1f с, макс %.1f с; на прийняту кімнату %.1f с" % [total_s, med / 1000.0,
			(times[times.size() - 1] if times.size() > 0 else 0) / 1000.0, total_s / maxf(1.0, ok.size())])
	print("  З них: консервативні розв'язки %.0f с (%.2f с на розв'язану спробу), дорогі фільтри %.0f с (%.1f с на кандидата)" % [
			cons_ms / 1000.0, cons_ms / 1000.0 / maxf(1.0, float(tot.solved)), verify_ms / 1000.0,
			verify_ms / 1000.0 / maxf(1.0, float(tot.checked))])
	print("  Бали розв'язаних спроб: %s" % _histogram(all_scores))
	var acc: Array[float] = []
	for r: Dictionary in ok:
		acc.append(float(r.score))
	print("  Бали прийнятих кімнат: %s" % _histogram(acc))
	var kinds_count := {}
	for r: Dictionary in ok:
		for a: Dictionary in r.atoms:
			var k: String = a.kind + ("/" + String(a.params.rider) if a.params.has("rider") else "")
			kinds_count[k] = int(kinds_count.get(k, 0)) + 1
	var kc := PackedStringArray()
	for k: String in GenAtoms.KINDS + ["lift/light", "lift/heavy"]:
		if kinds_count.has(k):
			kc.append("%s %d" % [k, kinds_count[k]])
	print("  Атоми в прийнятих кімнатах: %s" % ", ".join(kc))
	_print_variety(ok)
	ok.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		return x.rank > y.rank or (x.rank == y.rank and x.seed < y.seed))
	print("\n  %d найкращих:" % mini(GEN_TOP, ok.size()))
	for i in mini(GEN_TOP, ok.size()):
		var r: Dictionary = ok[i]
		var mt: PuzzleMetrics = r.metrics
		var kinds := PackedStringArray()
		for a: Dictionary in r.atoms:
			kinds.append("%s %s%s" % [a.kind, var_to_str(a.params).replace("\n", " "), " ★" if a.star else ""])
		print("\n  seed %d, бал %.1f (вибір %.1f), спроба %d, %s" % [r.seed, r.score, r.rank, r.attempt,
				RoomGenerator.rows_hash(r.rows)])
		print("  атоми: %s" % " → ".join(kinds))
		for line: String in r.rows:
			print("    ", line)
		print("  розв'язок (ціна %d): %s" % [r.length, " | ".join(r.solution)])
		print("  ", mt.summary())


## Схожість прийнятих кімнат: скільки різних наборів атомів (без порядку й параметрів, ліфт з тим, хто їде) і
## послідовностей, найчастіші набори, кімнати з повтором виду (два ліфти) і з кожним видом атома.
func _print_variety(ok: Array) -> void:
	var sets := {}
	var seqs := {}
	var repeats := 0
	for r: Dictionary in ok:
		var ks: Array[String] = []
		for a: Dictionary in r.atoms:
			ks.append(a.kind + ("/" + String(a.params.rider) if a.params.has("rider") else ""))
		seqs[" → ".join(ks)] = true
		ks.sort()
		var key := " + ".join(ks)
		sets[key] = int(sets.get(key, 0)) + 1
		if RoomGenerator.kind_repeats(r.atoms) > 0:
			repeats += 1
	print("  Різних наборів атомів: %d з %d кімнат; різних послідовностей: %d; з повтором виду (два ліфти): %d" % [
			sets.size(), ok.size(), seqs.size(), repeats])
	var top := sets.keys()
	top.sort_custom(func(x: String, y: String) -> bool: return sets[x] > sets[y] or (sets[x] == sets[y] and x < y))
	var lines := PackedStringArray()
	for i in mini(5, top.size()):
		lines.append("%s ×%d" % [top[i], sets[top[i]]])
	print("  Найчастіші набори: %s" % "; ".join(lines))
	var with_kind := PackedStringArray()
	for k: String in GenAtoms.KINDS:
		var c := 0
		for r: Dictionary in ok:
			if (r.atoms as Array).any(func(a: Dictionary) -> bool: return a.kind == k):
				c += 1
		with_kind.append("%s %d%%" % [k, roundi(100.0 * c / maxf(1.0, ok.size()))])
	print("  Частка кімнат з видом: %s" % ", ".join(with_kind))


## Розподіл балів: «бал×кількість» за зростанням.
func _histogram(scores: Array[float]) -> String:
	var cnt := {}
	for sc in scores:
		cnt[int(sc)] = int(cnt.get(int(sc), 0)) + 1
	var ks := cnt.keys()
	ks.sort()
	var out := PackedStringArray()
	for k: int in ks:
		out.append("%d×%d" % [k, cnt[k]])
	return " ".join(out) if out.size() > 0 else "—"


func _solve_rows(rows: PackedStringArray, mode: int, bound: int, ban: int) -> PuzzleSolver:
	var s := PuzzleSolver.new(PuzzleModel.new(LevelData.parse(rows), mode, true, ban))
	s.max_states = LIMIT
	s.cost_bound = bound
	s.solve()
	return s


func _cons_of(i: int) -> PuzzleSolver:
	if not _cons.has(i):
		_cons[i] = _solve(i, CONS, -1)
	return _cons[i]


func _index(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


func _solve(i: int, mode: int, bound: int, ban := 0) -> PuzzleSolver:
	var m := PuzzleModel.new(Rooms.load_room(i), mode, true, ban)
	var s := PuzzleSolver.new(m)
	s.max_states = LIMIT
	s.cost_bound = bound
	s.solve()
	return s
