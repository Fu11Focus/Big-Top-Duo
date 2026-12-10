extends SceneTree
## Бенчмарк вартості rollback-неткоду (P7 крок 2, docs/design/online-p7.md, ADR-0015): для кожної кімнати, яку
## вантажить гра (RoomSequence: ручні кімнати + пул G), міряє sim.step, snapshot, restore, state_hash, розмір знімка,
## розбір рівня й побудову Sim, а також сценарій відкату: кільце знімків, на кожному кадрі restore на D кадрів назад,
## повтор цих кадрів зі знімком кожного і крок поточного кадру. Окремо — найгірший випадок, коли вікно відкату
## перетинає зміну кімнати (GameFlow.load_state з перебудовою + _start_room наступної кімнати).
## Не тест (не входить у tools/test.sh): цифри залежать від машини. Зведення пише в build/bench_rollback.txt.
##
## Запуск: godot --headless --path . --script res://tools/bench_rollback.gd [-- frames=1500]

const ScriptedInput := preload("res://tests/scripted_input.gd")

## Кадрів на кімнату (25 с гри).
const FRAMES := 1500
## Глибини відкату, які міряємо (кадрів назад).
const DEPTHS: Array[int] = [8, 10]
## Скільки разів розбираємо рівень і будуємо Sim для заміру (середнє й максимум).
const BUILD_REPEATS := 20
## Бюджет кадру при 60 Гц і ціль для відкату на 10 кадрів у найгіршій кімнаті, мкс.
const FRAME_BUDGET_US := 16667
const ROLLBACK_TARGET_US := 2000
const SEED := 20261210
const OUT_PATH := "res://build/bench_rollback.txt"

var _lines: PackedStringArray = []


func _init() -> void:
	var frames := FRAMES
	for a in OS.get_cmdline_user_args():
		if a.begins_with("frames="):
			frames = int(a.substr(7))
	var seq := RoomSequence.build(RoomPool.load_file(RoomPool.GRAPH_PATH))
	_out("bench_rollback: Godot %s, %s %s, rooms=%d, frames=%d" % [Engine.get_version_info().string, OS.get_name(),
			Engine.get_architecture_name(), seq.size(), frames])
	# Розігрів (перші виклики платять за компіляцію/кеші)
	_bench_room(seq, 0, 200)
	var rows: Array[Dictionary] = []
	var mem0 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var obj0 := Performance.get_monitor(Performance.OBJECT_COUNT)
	for i in seq.size():
		rows.append(_bench_room(seq, i, frames))
	var mem1 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var obj1 := Performance.get_monitor(Performance.OBJECT_COUNT)
	_report(seq, rows)
	_out("")
	_out("memory: static %.1f KB -> %.1f KB (delta %.1f KB), objects %d -> %d, static max %.1f KB" % [mem0 / 1024.0,
			mem1 / 1024.0, (mem1 - mem0) / 1024.0, int(obj0), int(obj1),
			Performance.get_monitor(Performance.MEMORY_STATIC_MAX) / 1024.0])
	_bench_alloc(seq)
	_bench_cross_room(seq)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://build"))
	var f := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if f:
		f.store_string("\n".join(_lines) + "\n")
		f.close()
		print("saved %s" % OUT_PATH)
	quit(0)


func _out(s: String) -> void:
	print(s)
	_lines.append(s)


## Усі заміри однієї кімнати. Повертає словник зі статистикою (мкс).
func _bench_room(seq: RoomSequence, index: int, frames: int) -> Dictionary:
	var parse_us := PackedInt64Array()
	var build_us := PackedInt64Array()
	for r in BUILD_REPEATS:
		var t0 := Time.get_ticks_usec()
		var lvl := seq.load_level(index)
		var t1 := Time.get_ticks_usec()
		var _s := Sim.new(lvl)
		var t2 := Time.get_ticks_usec()
		parse_us.append(t1 - t0)
		build_us.append(t2 - t1)
	# Прямий прогін: сценарний ввід записуємо для повторів
	var w := Sim.new(seq.load_level(index))
	var scripted := ScriptedInput.new(SEED + index * 7919)
	var log: Array = []
	var step_us := PackedInt64Array()
	var snap_us := PackedInt64Array()
	var restore_us := PackedInt64Array()
	var hash_us := PackedInt64Array()
	var snap_bytes := 0
	var final_hash := 0
	for t in frames:
		var inputs: Array = []
		for p in w.players.size():
			inputs.append(scripted.input_for(t, w, p))
		log.append(inputs)
		var t0 := Time.get_ticks_usec()
		w.step(inputs)
		var t1 := Time.get_ticks_usec()
		var snap := w.snapshot()
		var t2 := Time.get_ticks_usec()
		w.restore(snap)
		var t3 := Time.get_ticks_usec()
		final_hash = w.state_hash()
		var t4 := Time.get_ticks_usec()
		step_us.append(t1 - t0)
		snap_us.append(t2 - t1)
		restore_us.append(t3 - t2)
		hash_us.append(t4 - t3)
		snap_bytes = maxi(snap_bytes, var_to_bytes(snap).size())
	var res := {"index": index, "parse": _stats(parse_us), "build": _stats(build_us), "step": _stats(step_us),
			"snap": _stats(snap_us), "restore": _stats(restore_us), "hash": _stats(hash_us), "bytes": snap_bytes,
			"rb": {}, "rb_ok": true}
	for d in DEPTHS:
		var r := _bench_rollback(seq, index, log, d)
		res.rb[d] = r.stats
		if r.hash != final_hash:
			res.rb_ok = false
	return res


## Відкат на depth кадрів на кожному кадрі: restore(кадр t−depth) + повтор depth кадрів зі знімком кожного + крок
## поточного кадру зі знімком. Ввід — записаний журнал. Повертає статистику «ігрового кадру» і хеш наприкінці
## (має збігтися з прямим прогоном — інакше відкат недетермінований).
func _bench_rollback(seq: RoomSequence, index: int, log: Array, depth: int) -> Dictionary:
	var w := Sim.new(seq.load_level(index))
	var ring_size := depth + 1
	var ring: Array = []
	ring.resize(ring_size)
	ring[0] = w.snapshot() # стан перед кадром 0
	var frame_us := PackedInt64Array()
	for t in log.size():
		var t0 := Time.get_ticks_usec()
		if t >= depth:
			# Стан перед кадром t−depth лежить у кільці під індексом (t−depth) % ring_size
			w.restore(ring[(t - depth) % ring_size])
			for k in range(t - depth, t):
				w.step(log[k])
				ring[(k + 1) % ring_size] = w.snapshot()
		w.step(log[t])
		ring[(t + 1) % ring_size] = w.snapshot()
		frame_us.append(Time.get_ticks_usec() - t0)
	return {"stats": _stats(frame_us), "hash": w.state_hash()}


## Чи створює знімок помітні алокації: пам'ять до/після 10000 snapshot()+restore() у найбільшій кімнаті,
## і максимум статичної пам'яті під час серії, коли кільце тримає 11 знімків.
func _bench_alloc(seq: RoomSequence) -> void:
	var w := Sim.new(seq.load_level(seq.size() - 1))
	var ring: Array = []
	ring.resize(11)
	var m0 := Performance.get_monitor(Performance.MEMORY_STATIC)
	var t0 := Time.get_ticks_usec()
	for i in 10000:
		ring[i % 11] = w.snapshot()
		w.restore(ring[i % 11])
	var dt := Time.get_ticks_usec() - t0
	var m1 := Performance.get_monitor(Performance.MEMORY_STATIC)
	ring.clear()
	var m2 := Performance.get_monitor(Performance.MEMORY_STATIC)
	_out("alloc: 10000 x (snapshot+restore) %.2f us each; static %.1f KB -> %.1f KB with ring of 11 -> %.1f KB after clear"
			% [float(dt) / 10000.0, m0 / 1024.0, m1 / 1024.0, m2 / 1024.0])


## Відкат через межу кімнати на рівні GameFlow: стан A — у кімнаті i, стан B — у кімнаті i+1 (як після переходу).
## Найгірший кадр: load_state(A) (перебудова кімнати i) + depth кроків із save_state + _start_room(i+1) (перехід
## знову) + load_state(B). Плюс save_state/load_state у тій самій кімнаті.
func _bench_cross_room(seq: RoomSequence) -> void:
	_out("")
	_out("GameFlow (us): save_state / load_state same room / load_state other room (rebuild) / cross-room rollback d=10")
	var flow := GameFlow.from_sequence(seq)
	var scripted := ScriptedInput.new(SEED)
	var worst := {"us": 0, "index": -1}
	var save_all := PackedInt64Array()
	var load_same_all := PackedInt64Array()
	var load_other_all := PackedInt64Array()
	var cross_all := PackedInt64Array()
	for i in seq.size() - 1:
		flow.load_state(_state_in(flow, i))
		for t in 60:
			flow.sim.step([scripted.input_for(t, flow.sim, 0), scripted.input_for(t, flow.sim, 1)])
		var t0 := Time.get_ticks_usec()
		var a := flow.save_state()
		var t1 := Time.get_ticks_usec()
		flow.load_state(a)
		var t2 := Time.get_ticks_usec()
		save_all.append(t1 - t0)
		load_same_all.append(t2 - t1)
		flow._start_room(i + 1)
		var b := flow.save_state()
		var t3 := Time.get_ticks_usec()
		flow.load_state(a)
		var t4 := Time.get_ticks_usec()
		load_other_all.append(t4 - t3)
		# Повний відкат через межу: ми в кімнаті i+1, відкочуємось у кімнату i, повторюємо 10 кадрів, переходимо
		flow._start_room(i + 1)
		var c0 := Time.get_ticks_usec()
		flow.load_state(a)
		for t in 10:
			flow.sim.step([Sim.EMPTY_INPUT, Sim.EMPTY_INPUT])
			flow.save_state()
		flow._start_room(i + 1)
		flow.load_state(b)
		var dt := Time.get_ticks_usec() - c0
		cross_all.append(dt)
		if dt > int(worst.us):
			worst = {"us": dt, "index": i}
	var s := _stats(save_all)
	var ls := _stats(load_same_all)
	var lo := _stats(load_other_all)
	var cr := _stats(cross_all)
	_out("  save_state        avg %7.1f  max %7d" % [s.avg, s.max])
	_out("  load_state same   avg %7.1f  max %7d" % [ls.avg, ls.max])
	_out("  load_state other  avg %7.1f  max %7d" % [lo.avg, lo.max])
	_out("  cross-room d=10   avg %7.1f  max %7d  (worst: #%d -> #%d, %s)" % [cr.avg, cr.max, worst.index,
			worst.index + 1, _name(seq, int(worst.index))])


## Стан GameFlow на початку кімнати index (без зміни поточного об'єкта, крім тимчасового _start_room).
func _state_in(flow: GameFlow, index: int) -> Array:
	flow._start_room(index)
	return flow.save_state()


func _stats(a: PackedInt64Array) -> Dictionary:
	var sorted := a.duplicate()
	sorted.sort()
	var sum := 0
	for v in a:
		sum += v
	var n := sorted.size()
	return {"avg": float(sum) / n, "p99": sorted[mini(n - 1, n * 99 / 100)], "max": sorted[n - 1]}


func _name(seq: RoomSequence, index: int) -> String:
	if index < 0:
		return "-"
	return seq.title_key(index).trim_prefix("room.").trim_suffix(".title") + (" " + seq.seed_text(index)
			if seq.is_generated(index) else "")


func _report(seq: RoomSequence, rows: Array[Dictionary]) -> void:
	var d_max: int = DEPTHS[DEPTHS.size() - 1]
	var sorted := rows.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.rb[d_max].avg > b.rb[d_max].avg)
	_out("")
	_out("Top-5 heaviest rooms by rollback d=%d (us; avg / p99 / max):" % d_max)
	_out("%-28s %-17s %-15s %-15s %-17s %6s %6s %-19s %-19s" % ["room", "step", "snapshot", "restore", "state_hash",
			"bytes", "parse", "rb d=8", "rb d=10"])
	for k in mini(5, sorted.size()):
		_out(_row(seq, sorted[k]))
	# Підсумок: середнє по кімнатах і найгірші значення
	var agg := {}
	for key in ["step", "snap", "restore", "hash"]:
		agg[key] = _agg(rows.map(func(r: Dictionary) -> Dictionary: return r[key]))
	for d in DEPTHS:
		agg["rb%d" % d] = _agg(rows.map(func(r: Dictionary) -> Dictionary: return r.rb[d]))
	var parse_max := 0.0
	var build_max := 0.0
	var parse_avg := 0.0
	var bytes_max := 0
	var all_ok := true
	for r: Dictionary in rows:
		parse_max = maxf(parse_max, r.parse.max)
		build_max = maxf(build_max, r.build.max)
		parse_avg += r.parse.avg / rows.size()
		bytes_max = maxi(bytes_max, r.bytes)
		all_ok = all_ok and r.rb_ok
	_out("")
	_out("Summary over %d rooms (avg = mean of room averages; worst = max over rooms):" % rows.size())
	for key in ["step", "snap", "restore", "hash", "rb8", "rb10"]:
		_out("  %-10s avg %7.1f   worst room avg %7.1f   worst p99 %6d   worst max %6d" % [key, agg[key].avg,
				agg[key].worst_avg, agg[key].p99, agg[key].max])
	_out("  parse LevelData avg %.1f us, max %.0f us; Sim.new max %.0f us; snapshot size max %d B" % [parse_avg,
			parse_max, build_max, bytes_max])
	_out("  rollback replay hashes match forward run: %s" % ("yes" if all_ok else "NO"))
	var worst_rb: float = agg["rb%d" % d_max].worst_avg
	_out("  budget: frame %d us, target rollback d=%d < %d us: worst room avg %.0f us -> %s; worst max %d us (%.1f%% of frame)"
			% [FRAME_BUDGET_US, d_max, ROLLBACK_TARGET_US, worst_rb, "OK" if worst_rb < ROLLBACK_TARGET_US else "OVER",
			agg["rb%d" % d_max].max, 100.0 * agg["rb%d" % d_max].max / FRAME_BUDGET_US])


func _agg(stats: Array) -> Dictionary:
	var out := {"avg": 0.0, "worst_avg": 0.0, "p99": 0, "max": 0}
	for s: Dictionary in stats:
		out.avg += s.avg / stats.size()
		out.worst_avg = maxf(out.worst_avg, s.avg)
		out.p99 = maxi(out.p99, s.p99)
		out.max = maxi(out.max, s.max)
	return out


func _cell(s: Dictionary) -> String:
	return "%.1f/%d/%d" % [s.avg, s.p99, s.max]


func _row(seq: RoomSequence, r: Dictionary) -> String:
	return "%-28s %-17s %-15s %-15s %-17s %6d %6.0f %-19s %-19s" % [_name(seq, r.index), _cell(r.step), _cell(r.snap),
			_cell(r.restore), _cell(r.hash), r.bytes, r.parse.avg, _cell(r.rb[8]), _cell(r.rb[10])]
