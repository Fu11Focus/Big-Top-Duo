extends SceneTree
## Звіт абстрактної моделі P5 (docs/design/generator-p5.md, solver-v2-plan.md): прогони, що не вміщаються в
## tools/test.sh. Кімнати — усі 11 з Rooms.LIST (уроки, P4, v2).
##
## Запуск: godot --headless --path . --script res://tools/gen_report.gd -- [розділи]
## Розділи (через кому, за замовчуванням усі): solve, calib, keys, perm.
## - solve — консервативні розв'язки: довжина, час, кроки, метрика;
## - calib — таблиця калібрування метрики з оцінками плейтестів;
## - keys — ключові дії кімнат v2: без них (BAN_*) кімната не розв'язується;
## - perm — дозвільний режим (ривок, допуски, F_TIGHT) не знаходить коротшого: обходу немає.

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

var _cons := {}   # індекс кімнати → консервативний розв'язок


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var sections := PackedStringArray(["solve", "calib", "keys", "perm"])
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
