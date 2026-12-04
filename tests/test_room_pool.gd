extends SceneTree
## Пул згенерованих кімнат (RoomPool, ADR-0011, ADR-0012): формат JSON, перевірка записів, завантаження в Sim, порожній
## чи відсутній пул не ламає порядок кімнат (Rooms), справжні пули гри (data/room_pool_graph*.json).
## Запуск: tools/test.sh

## Скільки кроків Sim ганяємо кімнату пулу, перевіряючи, що вона живе й детермінована (2 с гри).
const RUN_TICKS := 120

var failures := 0


func _init() -> void:
	_test_missing_and_empty()
	_test_broken()
	_test_parse_and_load()
	_test_title()
	_test_shipped_pools()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Запис пулу з карти ручної кімнати (щоб не залежати від генератора).
func _entry(seed: int, room := 0) -> Dictionary:
	return {"seed": seed, "gen_version": 1, "atoms_version": -1, "rows": Array(Rooms.LIST[room].rows), "latch": [],
			"score": 14.0, "length": 9}


func _pool_text(rooms: Array, rejected: Array = []) -> String:
	return JSON.stringify({"format": RoomPool.FORMAT, "gen_version": 1, "atoms_version": -1,
			"target": {"min_score": 13.0, "max_score": 1000.0, "hard": true, "attempts": 10}, "rooms": rooms,
			"rejected": rejected})


func _test_missing_and_empty() -> void:
	var none := RoomPool.load_file("res://data/__no_such_pool__.json")
	_check(none.size() == 0 and none.errors.is_empty(), "немає файлу пулу → порожній пул без помилок")
	_check(Rooms.total(none) == Rooms.count(), "без пулу в грі лише %d ручних кімнат" % Rooms.count())
	_check(not Rooms.is_generated(Rooms.count() - 1, none) and not Rooms.is_generated(Rooms.count(), none),
			"без пулу жодна кімната не згенерована (і пісочниця теж)")
	_check(Rooms.load_any(0, none).errors.is_empty(), "без пулу ручна кімната вантажиться як раніше")
	_check(Rooms.total(null) == Rooms.count(), "пул null → лише ручні кімнати")
	var empty := RoomPool.from_text(_pool_text([]))
	_check(empty.size() == 0 and empty.errors.is_empty() and Rooms.total(empty) == Rooms.count(),
			"порожній пул → лише ручні кімнати, без помилок")


func _test_broken() -> void:
	var junk := RoomPool.from_text("{ not json")
	_check(junk.size() == 0 and not junk.errors.is_empty(), "зламаний JSON → порожній пул з помилкою")
	_check(Rooms.total(junk) == Rooms.count(), "зламаний пул не ламає порядок ручних кімнат")
	var other := RoomPool.from_text(JSON.stringify({"format": 999, "rooms": [_entry(1)]}))
	_check(other.size() == 0 and not other.errors.is_empty(), "чужа версія формату → порожній пул з помилкою")
	var bad := _entry(3)
	bad.rows = ["#####", "#.1.#", "#####"] # немає другого героя
	var ragged := _entry(6)
	ragged.rows = ["#####", "#.1.2E#", "#####"] # рядки різної довжини
	var mixed := RoomPool.from_text(_pool_text([_entry(5), bad, ragged, {"seed": 4}]))
	_check(mixed.size() == 1 and mixed.seed_of(0) == 5 and mixed.errors.size() == 3,
			"записи без карти, з кривою рамкою чи без героїв пропущено, решта лишилась (%d, помилок %d)" % [
			mixed.size(), mixed.errors.size()])


func _test_parse_and_load() -> void:
	var pool := RoomPool.from_text(_pool_text([_entry(42, 10), _entry(7, 9)], [3, 1]))
	_check(pool.errors.is_empty() and pool.size() == 2, "пул розбирається: 2 кімнати")
	_check(pool.seed_of(0) == 7 and pool.seed_of(1) == 42, "кімнати впорядковано за seed (індекс не залежить від запису)")
	_check(pool.gen_version == 1 and bool(pool.target.hard) and pool.rejected == [3, 1],
			"версія, ціль і невдалі seed прочитано")
	_check(Rooms.total(pool) == Rooms.count() + 2, "пул іде після ручних кімнат")
	var first := Rooms.count()
	_check(not Rooms.is_generated(first - 1, pool) and Rooms.is_generated(first, pool)
			and Rooms.is_generated(first + 1, pool) and not Rooms.is_generated(first + 2, pool),
			"is_generated: ручні — ні, пул — так, пісочниця за пулом — ні")
	_check(Rooms.seed_at(first + 1, pool) == 42 and Rooms.seed_at(0, pool) == -1, "seed_at за індексом у грі")
	var lvl := Rooms.load_any(first + 1, pool)
	var ref := Rooms.load_room(10)
	_check(lvl.errors.is_empty() and lvl.width == ref.width and lvl.height == ref.height,
			"load_any бере карту з пулу (%d × %d)" % [lvl.width, lvl.height])
	var sim := Sim.new(lvl)
	_run(sim)
	_check(sim.players.size() == 2, "кімната пулу живе в Sim %d кроків" % RUN_TICKS)


func _test_title() -> void:
	TranslationServer.set_locale("uk")
	var pool := RoomPool.from_text(_pool_text([_entry(1234)]))
	var title := TranslationServer.translate(Rooms.GENERATED_TITLE_KEY).format({"seed": Rooms.seed_at(Rooms.count(), pool)})
	_check(title != Rooms.GENERATED_TITLE_KEY and title.contains("1234"), "назва згенерованої кімнати з seed: «%s»" % title)


## Справжні пули гри (G і заморожений H): кожна кімната розбирається, вантажиться в Sim і детермінована.
func _test_shipped_pools() -> void:
	for path: String in [RoomPool.GRAPH_PATH, RoomPool.GRAPH_HARD_PATH]:
		_test_shipped_pool(path)


func _test_shipped_pool(path: String) -> void:
	print("\n## Пул %s" % path)
	_check(FileAccess.file_exists(path), "файл пулу є")
	if not FileAccess.file_exists(path):
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var listed := (raw.rooms as Array).size() if raw is Dictionary and raw.get("rooms") is Array else -1
	var pool := RoomPool.load_file(path)
	_check(pool.errors.is_empty(), "%s розбирається без помилок %s" % [path, pool.errors])
	_check(pool.size() == listed, "усі %d записів пулу пройшли LevelData.parse" % listed)
	var seeds_sorted := true
	var deterministic := true
	for i in pool.size():
		if i > 0 and pool.seed_of(i) <= pool.seed_of(i - 1):
			seeds_sorted = false
		var lvl := pool.load_room(i)
		_check(lvl.errors.is_empty() and lvl.spawns.size() == 2 and not lvl.exit_cells.is_empty(),
				"seed %d: карта %d × %d, двоє героїв і вихід" % [pool.seed_of(i), lvl.width, lvl.height])
		var a := Sim.new(pool.load_room(i))
		var b := Sim.new(pool.load_room(i))
		_run(a)
		_run(b)
		for k in 2:
			deterministic = deterministic and a.players[k].x == b.players[k].x and a.players[k].y == b.players[k].y
	_check(seeds_sorted, "seed у пулі унікальні й за зростанням")
	_check(deterministic, "кімнати пулу в Sim детерміновані (%d кроків)" % RUN_TICKS)


## Ганяє Sim із простим скриптованим вводом (обидва йдуть і стрибають).
func _run(sim: Sim) -> void:
	for t in RUN_TICKS:
		var inp := {"move_x": 1.0 if (t / 40) % 2 == 0 else -1.0, "jump": t % 37 < 5, "bump": false, "action": false}
		sim.step([inp, inp])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		print("  ✗ ", msg)
