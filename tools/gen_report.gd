extends SceneTree
## Звіт абстрактної моделі P5 (docs/design/generator-p5.md): важкі прогони, що не вміщаються в tools/test.sh.
## Ітерація 1 — ручні кімнати: розв'язки, «драбина» обходів «Двох рейсів», доведення «дозвільно не коротше»,
## «Гарматне ядро» в реконструйованій старій геометрії з ковпаком. Хвилини роботи.
##
## Запуск: godot --headless --path . --script res://tools/gen_report.gd -- [розділи]
## Розділи (через кому, за замовчуванням усі): solve, tt, perm, cap.

const CONS := PuzzleModel.MODE_CONSERVATIVE
const PERM := PuzzleModel.MODE_PERMISSIVE
## Ліміт розкритих станів для доведень «не розв'язується» (більше — довше, але відповідь певніша).
const LIMIT := 60000


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var sections := PackedStringArray(["solve", "tt", "perm", "cap"])
	if args.size() > 0:
		sections = args[0].split(",")
	var t0 := Time.get_ticks_msec()
	if sections.has("solve"):
		_section_solve()
	if sections.has("tt"):
		_section_two_trips()
	if sections.has("perm"):
		_section_permissive()
	if sections.has("cap"):
		_section_cannonball_cap()
	print("\nГотово за %d с" % ((Time.get_ticks_msec() - t0) / 1000))
	quit()


## Консервативні розв'язки всіх кімнат: довжина, час, кроки (з підкиданнями дошкою).
func _section_solve() -> void:
	print("\n## Консервативний режим: усі кімнати")
	for i in Rooms.count():
		var s := _solve(_rows_i(i), Rooms.LIST[i].get("latch", []), CONS, 0)
		print("  %-26s %s L=%d станів=%d %d мс\n      %s" % [Rooms.title_key(i), s.status, s.length, s.states.size(),
				s.msec, " | ".join(s.describe())])


## «Два рейси»: що лишається, якщо по черзі забирати знайдені обходи прорізу C (усі — один клас:
## ящик тримає шлюз на d, гиря їде в руках за двері C і стає сходинкою; перевірено в Sim, test_puzzles.gd).
func _section_two_trips() -> void:
	print("\n## «Два рейси»: драбина обходів прорізу C")
	var title := "room.two_trips.title"
	var steps := [
		[true, 0, "усе дозволено (естафета в прорізі)"],
		[false, 0, "без естафети (body_hold)"],
		[false, PuzzleModel.BAN_WHIP_HEAVY_DOORWAY, "…і без батога по важкому з прорізу"],
		[false, PuzzleModel.BAN_WHIP_HEAVY_DOORWAY | PuzzleModel.BAN_OBJ_DOORWAY, "…і без гирі/ящика в прорізі C"],
		[false, PuzzleModel.BAN_WHIP_HEAVY_DOORWAY | PuzzleModel.BAN_OBJ_DOORWAY | PuzzleModel.BAN_WHIP_DOORWAY,
				"…і без батога з прорізу (задумане «ага»)"],
	]
	for st: Array in steps:
		var s := _solve(_rows(title), _latch(title), CONS, st[1], st[0])
		print("  %-44s %s L=%d %d мс\n      %s" % [st[2], s.status, s.length, s.msec, " | ".join(s.describe())])


## Дозвільний пошук на P4b не знаходить коротшого за консервативний (A* з межею L − 1).
func _section_permissive() -> void:
	print("\n## Дозвільний режим не коротший (P4b)")
	for title: String in ["room.two_trips.title", "room.cannonball.title"]:
		var c := _solve(_rows(title), _latch(title), CONS, 0)
		var p := _solve(_rows(title), _latch(title), PERM, 0, true, c.length - 1)
		print("  %-26s консервативно L=%d; дозвільно з межею %d: %s (%d мс)" % [title, c.length, c.length - 1,
				p.status, p.msec])


## «Гарматне ядро» у старій геометрії. Карти ескізу в git немає, тож реконструкція за описом
## (puzzles-p4b.md, «Зібрано»): з фінальної карти прибрано масу над лазом і завісу (колонки 7–11, рядки 1–8) —
## дах комина стає відкритим «ковпаком» h 11; варіант «відкрита шахта» прибирає ще й дах над люком (колонка 14, рядок 9).
## Історичні обходи: (а) легкий з ковпака до зірки без кидка, (б) батіг важкого з вежі на ковпак і в камеру
## без дошки, (в) легкий-баласт з ковпака в шахту люка. Модель має знаходити їх на старій карті й не знаходити
## на фінальній.
func _section_cannonball_cap() -> void:
	print("\n## «Гарматне ядро»: стара геометрія з ковпаком (реконструкція)")
	var rows := _rows("room.cannonball.title")
	var cells := []
	for y in range(1, 8):
		for x in range(7, 12):
			cells.append([x, y, "."])
	cells.append([7, 8, "."])
	var cap := _set_cells(rows, cells)
	var cap_open := _set_cells(cap, [[14, 9, "."]])
	for line in cap_open:
		print("    ", line)
	var ballast := PuzzleModel.BAN_CRATE_LAUNCH | PuzzleModel.BAN_ROCK | PuzzleModel.BAN_WHIP_HEAVY
	var checks := [
		["(а) зірка без кидка", PuzzleModel.BAN_THROW, cap],
		["(б) важкий у камеру без дошки", PuzzleModel.BAN_SEESAW, cap],
		["(в) лише легкий-баласт (без ящика-баласту, ритму, батога по важкому)", ballast, cap_open],
	]
	for c: Array in checks:
		var old := _solve(c[2], [], PERM, c[1])
		var fin := _solve(rows, [], PERM, c[1])
		print("  %s\n      стара: %s L=%d %d мс  %s\n      фінал: %s L=%d %d мс  %s" % [c[0], old.status, old.length,
				old.msec, " | ".join(old.describe()), fin.status, fin.length, fin.msec, " | ".join(fin.describe())])


# --- Допоміжне ------------------------------------------------------------------

func _solve(rows: PackedStringArray, latch: Array, mode: int, ban: int, body_hold := true,
		bound := -1) -> PuzzleSolver:
	var m := PuzzleModel.new(LevelData.parse(rows, latch), mode, true, ban)
	m.body_hold = body_hold
	var s := PuzzleSolver.new(m)
	s.max_states = LIMIT
	s.cost_bound = bound
	s.solve()
	return s


func _index(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


func _rows_i(i: int) -> PackedStringArray:
	return PackedStringArray(Rooms.LIST[i].rows)


func _rows(title: String) -> PackedStringArray:
	return _rows_i(_index(title))


func _latch(title: String) -> Array:
	return Rooms.LIST[_index(title)].get("latch", [])


func _set_cells(rows: PackedStringArray, cells: Array) -> PackedStringArray:
	var out := rows.duplicate()
	for c: Array in cells:
		var line: String = out[c[1]]
		out[c[1]] = line.substr(0, c[0]) + String(c[2]) + line.substr(c[0] + 1)
	return out
