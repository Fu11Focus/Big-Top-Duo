extends SceneTree
## Згенеровані кімнати в Sim (docs/design/generator-p5.md, ітерація 4): абстрактний розв'язок розв'язувача, перекладений у
## ввід Sim (tests/pool_sim.gd), завершує кімнату; перебір обходів у Sim (tests/room_bypass.gd, узагальнений на карти й дії
## з ящика) не знаходить, як дістатися верху вежі, уступу, дальнього краю прірви чи зірки без задуманої дії атома.
##
## Швидко (≈15 с): дві золоті кімнати (seed 7 і 11 пулу gen_version 2 — ті, що пройшли перевірку) — виконання розв'язку
## в Sim, повтор журналу; обходи з дешевим набором дій — у seed 11; розкладка атомів кожної кімнати data/room_pool.json.
## Повільно (DUO_SLOW_TESTS=1): обходи золотих кімнат з повним набором дій; для кожної кімнати пулу — виконання в Sim і
## обходи, а кімнати з відомою вадою (KNOWN_BROKEN за хешем карти) виправлена модель має не розв'язувати.
## Запуск: tools/test.sh

const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")

## Золоті кімнати (карти з пулу gen_version 2; записи атомів — для розкладки й цілей обходів).
const GOLDEN_7: Array[String] = [
	"############################################################################",
	"#######...............######################################################",
	"#######...............#................#.....#...........###################",
	"#######..........*....#................#.....#...........###################",
	"#######.........###...#................#.....#...........###################",
	"#######.........###...#................#.....#...........###################",
	"#######.........###...#................#.....#......#....###################",
	"#######.........###...#...........#....#.....#......#....#.........#..######",
	"#######.........###...#...........#....#............#....#.........C.....EE#",
	"#...............A.................#..........B......B..............C.....EE#",
	"#21.O....KKK....A...a.............#..........B......B.b.....O....g##########",
	"#########################vv#uuuuuu########vv##uuuuuu########################",
	"#########################..#......########..##......########################",
	"#########################..#......########..##......########################",
	"############################################################################",
]
const GOLDEN_7_ATOMS := [{"kind": "throw", "params": {"gap": 4}, "letter": 0, "star": true, "depot_before": false}, {"kind": "lift", "params": {"rider": "heavy", "crate": "in"}, "letter": -1, "star": false, "depot_before": false}, {"kind": "lift", "params": {"rider": "light"}, "letter": 1, "star": false, "depot_before": false}, {"kind": "heavy_plate", "params": {"dist": 5, "crate": "own"}, "letter": 2, "star": false, "depot_before": false}]
const GOLDEN_11: Array[String] = [
	"###############################################################################",
	"#######...............#########################################################",
	"#######...............#########################################################",
	"#######..........*....#########################################################",
	"#######.........###...#########################################################",
	"#######.........###...#########################################################",
	"#######.........###...#####################......##############################",
	"#######.........###...#.........#..########......##############################",
	"#######.........###...#.........B.........#..#...##############################",
	"#...............A...............B............#...##############################",
	"#21.O....KKK....A...a.........f#########==#..#...##############################",
	"########################################.....#...##############################",
	"########################################.....#...##############################",
	"########################################.....#...##############################",
	"########################################.....C........#########################",
	"########################################SSSSSC.c...TT.############..........EE#",
	"#####################################################..............d........EE#",
	"#####################################################~~~~~~~~~~~~####...#######",
	"#####################################################............####...#######",
	"#####################################################............####..########",
	"#####################################################............####..########",
	"#####################################################............D....#########",
	"#####################################################............D....#########",
	"###############################################################################",
]
const GOLDEN_11_ATOMS := [{"kind": "throw", "params": {"gap": 4}, "letter": 0, "star": true, "depot_before": false}, {"kind": "heavy_plate", "params": {"dist": 5, "crate": "in"}, "letter": 1, "star": false, "depot_before": false}, {"kind": "shelf", "params": {"ledge": 8}, "letter": 2, "star": false, "depot_before": false}, {"kind": "rope", "params": {"len": 12}, "letter": 3, "star": false, "depot_before": false}]

## Кімнати пулу з відомою вадою (хеш карти RoomGenerator.rows_hash → чому). Ітерація 4: «ліфт для легкого» як транзит
## ящика — ящик на платформі сам рушає ліфт і осідає в шахту (PuzzleModel._succ_push, фікстура LIFT_PUSH_ACROSS), тож
## виправлена модель кімнату не розв'язує ні консервативно, ні дозвільно. Пул перезбирається (GEN_VERSION 3) — тоді
## список має стати порожнім: нова кімната з вадою тест провалить.
const KNOWN_BROKEN := {
	"9591cb8918d987c7499e318acc9d63ec": "seed 1: ящик крізь ліфт для легкого",
	"0e39a7f8dde4c5065ffa1cc83d258d3e": "seed 3: ящик крізь ліфт для легкого",
	"72db0df1c0d082d8d5a03f133140b5b6": "seed 4: ящик крізь ліфт для легкого",
	"5b12f8b9f3a29ff26a2c4ae8e10a998c": "seed 5: ящик крізь ліфт для легкого",
	"e6b092f8508ec36665c492c64b75e8d0": "seed 6: ящик крізь ліфт для легкого",
	"c0d4bff6afe4e763a8ce567c7a1dc5c0": "seed 8: ящик крізь ліфт для легкого",
	"bbb0caa8bdb212c20e9d10240278d659": "seed 9: ящик крізь ліфт для легкого",
	"81baf3e31955ad3ba35aa3cbb80bcd27": "seed 10: ящик крізь ліфт для легкого",
}

var failures := 0


func _init() -> void:
	var slow := OS.get_environment("DUO_SLOW_TESTS") == "1"
	_test_golden(slow)
	_test_pool(slow)
	if not slow:
		print("\n(виконання всіх кімнат пулу в Sim і повний перебір обходів — з DUO_SLOW_TESTS=1)")
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _entry(rows: Array[String], atoms: Array) -> Dictionary:
	return {"rows": PackedStringArray(rows), "latch": [], "atoms": atoms}


# --- Золоті кімнати -------------------------------------------------------------------

func _test_golden(slow: bool) -> void:
	for g: Array in [[7, GOLDEN_7, GOLDEN_7_ATOMS], [11, GOLDEN_11, GOLDEN_11_ATOMS]]:
		print("\n## Золота кімната seed %d" % g[0])
		var e := _entry(g[1], g[2])
		var r: PS.Result = PS.play_rows(e.rows)
		_check(r.status == PuzzleSolver.STATUS_SOLVED, "розв'язна виправленою моделлю (L=%d)" % r.length)
		_check(r.ok, "розв'язок у Sim завершує кімнату: %d кроків розв'язку, %d кроків Sim, %d мс%s" % [r.steps, r.ticks,
				r.msec, "" if r.ok else " — " + r.failed_what])
		_check(r.notes.is_empty(), "Sim збігається з моделлю після кожного кроку %s" % [r.notes])
		_check(r.ok and PS.replay_completes(e.rows, [], r.log), "повтор журналу вводу на новому Sim теж завершує кімнату")
		_check(PS.layout(e).size() == (g[2] as Array).size(), "розкладка атомів відновлюється з запису")
		if slow or g[0] == 11:
			_bypass(e, slow)


## Перебір обходів у Sim для цілей кімнати (PS.bypass_targets). Швидко — без дій із перебором моменту (піраміда й удар
## пузом у стрибку), повільно — усі.
func _bypass(e: Dictionary, slow: bool) -> void:
	var room := {"rows": e.rows, "latch": e.get("latch", [])}
	var light: Array = (RB.LIGHT_KINDS if slow else [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]) \
			+ RB.CRATE_LIGHT_KINDS
	var heavy: Array = (RB.HEAVY_KINDS if slow else [RB.HEAVY_JUMP, RB.HEAVY_ON_LIGHT]) + RB.CRATE_HEAVY_KINDS
	for tg: Dictionary in PS.bypass_targets(e):
		if not slow and bool(tg.get("slow_only", false)):
			continue
		var t0 := Time.get_ticks_msec()
		var skip := PS.placement_skip(e, tg)
		var found := ""
		if tg.who == "light":
			found = RB.light_cell(room, tg.cell, light, skip)
		else:
			found = RB.heavy_ledge(room, tg.top_y, tg.x_min, heavy, skip)
		_check(found == "", "обходу немає: %s %s (%s, %d мс)" % [["легкий", "важкий"][int(tg.who == "heavy")], tg.what,
				found if found != "" else "жодна дія не дістала", Time.get_ticks_msec() - t0])


# --- Пул -----------------------------------------------------------------------------

func _test_pool(slow: bool) -> void:
	print("\n## Пул %s" % RoomPool.PATH)
	var pool := RoomPool.load_file()
	_check(pool.errors.is_empty(), "пул читається без помилок %s" % [pool.errors])
	if pool.size() == 0:
		print("  (пул порожній)")
		return
	for i in pool.size():
		var e: Dictionary = pool.rooms[i]
		var h := RoomGenerator.rows_hash(e.rows)
		_check(not PS.layout(e).is_empty(), "seed %d: розкладка атомів відновлюється з запису" % e.seed)
		if not slow:
			continue
		if KNOWN_BROKEN.has(h):
			# Вада відома: виправлена модель кімнату не розв'язує (консервативно)
			var s := PuzzleSolver.solve_rows(e.rows, e.latch, PuzzleModel.MODE_CONSERVATIVE, true, 0, 200000)
			_check(s.status == PuzzleSolver.STATUS_UNSOLVABLE, "seed %d: відома вада (%s) — модель не розв'язує (%s)" % [
					e.seed, KNOWN_BROKEN[h], s.status])
			continue
		var r: PS.Result = PS.play_rows(e.rows, e.latch)
		_check(r.ok, "seed %d: розв'язок у Sim завершує кімнату (%d кроків Sim, %d мс)%s" % [e.seed, r.ticks, r.msec,
				"" if r.ok else " — " + r.failed_what])
		_bypass(e, true)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ✓ ", what)
	else:
		failures += 1
		printerr("  ✗ ", what)
