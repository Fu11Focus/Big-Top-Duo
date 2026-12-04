extends SceneTree
## Пул згенерованих кімнат (RoomPool, ADR-0011, generator-p5.md, ітерація 5): формат JSON, перевірка записів,
## завантаження в Sim, порожній чи відсутній пул не ламає порядок кімнат (Rooms), справжній data/room_pool.json.
## Запуск: tools/test.sh

## Скільки кроків Sim ганяємо кімнату пулу, перевіряючи, що вона живе й детермінована (2 с гри).
const RUN_TICKS := 120

var failures := 0


func _init() -> void:
	_test_missing_and_empty()
	_test_broken()
	_test_parse_and_load()
	_test_roundtrip_and_incremental()
	_test_save_atomic()
	_test_title()
	_test_shipped_pool()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Запис пулу з карти ручної кімнати (щоб не залежати від генератора).
func _entry(seed: int, room := 0) -> Dictionary:
	return {"seed": seed, "gen_version": 1, "atoms_version": 2, "rows": Array(Rooms.LIST[room].rows), "latch": [],
			"score": 14.0, "length": 9, "atoms": [{"kind": "rope", "params": {"len": 7}}]}


func _pool_text(rooms: Array, rejected: Array = []) -> String:
	return JSON.stringify({"format": RoomPool.FORMAT, "gen_version": 1, "atoms_version": 2,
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
	_check(pool.gen_version == 1 and pool.atoms_version == 2 and bool(pool.target.hard), "версії й ціль прочитано")
	_check(pool.has_seed(3) and pool.has_seed(42) and not pool.has_seed(2), "has_seed бачить кімнати й невдалі seed")
	_check(pool.index_of_seed(42) == 1 and pool.index_of_seed(3) == -1, "index_of_seed")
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


func _test_roundtrip_and_incremental() -> void:
	var pool := RoomPool.new()
	pool.gen_version = 1
	pool.atoms_version = 2
	pool.add_result({"ok": false, "seed": 9})
	pool.add_result({"ok": true, "seed": 8, "version": 1, "atoms_version": 2, "rows": PackedStringArray(Rooms.LIST[1].rows),
			"latch": [], "score": 15.5, "length": 11, "atoms": [{"kind": "lift", "params": {"rider": "heavy"},
			"letter": 0, "star": true, "key_bans": PackedInt32Array([1]), "depot_before": false}]})
	pool.add_result({"ok": true, "seed": 8, "version": 1, "atoms_version": 2, "rows": PackedStringArray(["#"]),
			"latch": [], "score": 0.0, "length": 0, "atoms": []})
	_check(pool.size() == 1 and pool.rejected == [9], "add_result: прийнята кімната, невдалий seed, повтор seed ігноровано")
	var back := RoomPool.from_text(pool.to_text())
	_check(back.errors.is_empty() and back.size() == 1 and back.seed_of(0) == 8 and back.rejected == [9],
			"to_text → from_text зберігає кімнати й невдалі seed")
	_check(back.rooms[0].rows == pool.rooms[0].rows and is_equal_approx(back.rooms[0].score, 15.5)
			and back.rooms[0].length == 11 and String(back.rooms[0].atoms[0].kind) == "lift",
			"рядки карти, бал, довжина й атоми пережили запис")
	_check(not pool.to_text().contains("key_bans"), "у пулі лише потрібні поля атомів")


func _test_save_atomic() -> void:
	var path := "user://test_room_pool.json"
	var pool := RoomPool.from_text(_pool_text([_entry(11)], [2]))
	_check(pool.save(path) == OK, "пул записується")
	_check(not FileAccess.file_exists(path + ".tmp"), "тимчасовий файл після запису прибрано")
	var back := RoomPool.load_file(path)
	_check(back.errors.is_empty() and back.size() == 1 and back.seed_of(0) == 11 and back.rejected == [2],
			"записаний пул читається назад")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_title() -> void:
	TranslationServer.set_locale("uk")
	var pool := RoomPool.from_text(_pool_text([_entry(1234)]))
	var title := TranslationServer.translate(Rooms.GENERATED_TITLE_KEY).format({"seed": Rooms.seed_at(Rooms.count(), pool)})
	_check(title != Rooms.GENERATED_TITLE_KEY and title.contains("1234"), "назва згенерованої кімнати з seed: «%s»" % title)


## Справжній пул гри (якщо зібрано): кожна кімната розбирається, вантажиться в Sim і детермінована.
func _test_shipped_pool() -> void:
	if not FileAccess.file_exists(RoomPool.PATH):
		print("  - %s ще не зібрано, перевірку пропущено" % RoomPool.PATH)
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(RoomPool.PATH))
	var listed := (raw.rooms as Array).size() if raw is Dictionary and raw.get("rooms") is Array else -1
	var pool := RoomPool.load_file()
	_check(pool.errors.is_empty(), "%s розбирається без помилок %s" % [RoomPool.PATH, pool.errors])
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
