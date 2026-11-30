extends SceneTree
## Збирає пул згенерованих кімнат (ADR-0011, generator-p5.md, ітерація 5): проганяє seed через RoomGenerator.generate і
## дописує прийняті кімнати в RoomPool.PATH (res://data/room_pool.json). Офлайн, headless, повільно (~40 с на кімнату).
##
## Запуск: godot --headless --path . --script res://tools/build_pool.gd -- [параметри]
##   --from N        перший seed (за замовчуванням 1)
##   --to N          останній seed включно (за замовчуванням from + 999)
##   --count N       зупинитися, щойно в пулі N кімнат (за замовчуванням 5)
##   --target T      ціль: hard (за замовчуванням, «складна») або range:LO:HI (бал у [LO, HI], без жорстких умов)
##   --attempts N    спроб на seed (за замовчуванням RoomGenerator.ATTEMPTS)
##   --out PATH      файл пулу (за замовчуванням RoomPool.PATH)
##   --rebuild       очистити пул і зібрати заново (після зміни генератора, метрики чи цілі)
##   --sim           перевірити кожну прийняту кімнату в Sim (generator-p5.md, ітерація 4): розв'язок розв'язувача,
##                   перекладений у ввід Sim (tests/pool_sim.gd), має завершити кімнату, а перебір обходів у Sim
##                   (tests/room_bypass.gd, дешевий набір дій) — не знайти обходу; ні — seed іде в невдалі. +10–25 с на кімнату.
##
## Інкрементально: пул записується після кожного seed (атомарно), seed, що вже є в пулі чи у списку невдалих, пропускаються.
## Перервали — запустіть ту саму команду знову, зроблене не загубиться. Якщо версія генератора, атомів чи ціль у файлі не
## збігаються з поточними, інструмент відмовляється дописувати (кімнати в пулі мають бути з одного генератора) і просить
## --rebuild.

var _from := 1
var _to := -1
var _count := 5
var _target_name := "hard"
var _attempts := RoomGenerator.ATTEMPTS
var _out := RoomPool.PATH
var _rebuild := false
var _sim := false

const PS := preload("res://tests/pool_sim.gd")
const RB := preload("res://tests/room_bypass.gd")


func _init() -> void:
	var problem := _parse_args(OS.get_cmdline_user_args())
	if problem != "":
		printerr(problem)
		quit(2)
		return
	if _to < 0:
		_to = _from + 999
	var tg := _make_target()
	if tg.is_empty():
		printerr("Невідома ціль: %s (hard або range:LO:HI)" % _target_name)
		quit(2)
		return
	var header := {"min_score": tg.min_score, "max_score": tg.max_score, "hard": tg.hard, "attempts": tg.attempts}

	var pool := RoomPool.new() if _rebuild else RoomPool.load_file(_out)
	if not pool.errors.is_empty():
		printerr("Пул %s має помилки (запустіть з --rebuild, щоб зібрати заново):\n  %s" % [_out, "\n  ".join(pool.errors)])
		quit(1)
		return
	var fresh := pool.size() == 0 and pool.rejected.is_empty()
	if not fresh:
		var mism := PackedStringArray()
		if pool.gen_version != RoomGenerator.GEN_VERSION:
			mism.append("версія композитора %d ≠ %d" % [pool.gen_version, RoomGenerator.GEN_VERSION])
		if pool.atoms_version != GenAtoms.VERSION:
			mism.append("версія атомів %d ≠ %d" % [pool.atoms_version, GenAtoms.VERSION])
		if not _same_target(pool.target, header):
			mism.append("ціль %s ≠ %s" % [JSON.stringify(pool.target), JSON.stringify(header)])
		if not mism.is_empty():
			printerr("Пул %s зібрано іншим генератором: %s. Запустіть з --rebuild." % [_out, ", ".join(mism)])
			quit(1)
			return
	pool.gen_version = RoomGenerator.GEN_VERSION
	pool.atoms_version = GenAtoms.VERSION
	pool.target = header
	if _rebuild:
		var err := pool.save(_out)
		if err != OK:
			printerr("Не вдалося записати %s: %d" % [_out, err])
			quit(1)
			return

	print("Пул %s: %d кімнат, %d невдалих seed; seed %d..%d, ціль %s, %d спроб, до %d кімнат" % [_out, pool.size(),
			pool.rejected.size(), _from, _to, _target_name, _attempts, _count])
	var t0 := Time.get_ticks_msec()
	var done := 0
	for seed in range(_from, _to + 1):
		if pool.size() >= _count:
			break
		if pool.has_seed(seed):
			continue
		var r := RoomGenerator.generate(seed, tg)
		var sim_note := ""
		if _sim and r.ok:
			sim_note = _sim_problem(r)
			if sim_note != "":
				r.ok = false
		pool.add_result(r)
		var err := pool.save(_out)
		if err != OK:
			printerr("Не вдалося записати %s: %d" % [_out, err])
			quit(1)
			return
		done += 1
		print("  seed %d: %s  %.1f с  (у пулі %d)" % [seed, ("бал %.1f, L=%d" % [r.score, r.length]) if r.ok else (
				"Sim: " + sim_note if sim_note != "" else "немає кімнати"), r.stats.msec / 1000.0, pool.size()])
	print("Готово: оброблено %d seed за %d с, у пулі %d кімнат%s" % [done, (Time.get_ticks_msec() - t0) / 1000,
			pool.size(), "" if pool.size() >= _count else " (діапазон seed вичерпано раніше, ніж набралось %d)" % _count])
	quit(0)


func _parse_args(args: PackedStringArray) -> String:
	var i := 0
	while i < args.size():
		var a := args[i]
		if a == "--rebuild":
			_rebuild = true
			i += 1
			continue
		if a == "--sim":
			_sim = true
			i += 1
			continue
		if i + 1 >= args.size():
			return "Параметр %s без значення" % a
		var v := args[i + 1]
		match a:
			"--from":
				_from = v.to_int()
			"--to":
				_to = v.to_int()
			"--count":
				_count = v.to_int()
			"--target":
				_target_name = v
			"--attempts":
				_attempts = v.to_int()
			"--out":
				_out = v
			_:
				return "Невідомий параметр: %s" % a
		i += 2
	return ""


## Чому кімната не пройшла перевірку в Sim ("" — пройшла): виконання розв'язку й перебір обходів (дешевий набір дій).
func _sim_problem(r: Dictionary) -> String:
	var res: PS.Result = PS.play_rows(r.rows, r.latch)
	if not res.ok:
		return "розв'язок не завершує кімнату (%s)" % res.failed_what
	var entry := {"rows": r.rows, "latch": r.latch, "atoms": r.atoms}
	var room := {"rows": r.rows, "latch": r.latch}
	for tg: Dictionary in PS.bypass_targets(entry):
		var skip := PS.placement_skip(entry, tg)
		var found := ""
		if tg.who == "light":
			found = RB.light_cell(room, tg.cell, [RB.LIGHT_JUMP, RB.PYRAMID, RB.BUMP_GROUND, RB.BUMP_HEAD]
					+ RB.CRATE_LIGHT_KINDS, skip)
		else:
			found = RB.heavy_ledge(room, tg.top_y, tg.x_min, [RB.HEAVY_JUMP, RB.HEAVY_ON_LIGHT] + RB.CRATE_HEAVY_KINDS, skip)
		if found != "":
			return "обхід: %s %s — %s" % [tg.who, tg.what, found]
	return ""


func _make_target() -> Dictionary:
	if _target_name == "hard":
		return RoomGenerator.target_hard(_attempts)
	var parts := _target_name.split(":")
	if parts.size() == 3 and parts[0] == "range":
		return RoomGenerator.target_range(parts[1].to_float(), parts[2].to_float(), _attempts)
	return {}


static func _same_target(a: Dictionary, b: Dictionary) -> bool:
	for k: String in b:
		if not a.has(k) or str(a[k]) != str(b[k]):
			# JSON повертає числа як float: порівнюємо числа як числа
			if a.has(k) and (a[k] is float or a[k] is int) and is_equal_approx(float(a[k]), float(b[k])):
				continue
			return false
	return true
