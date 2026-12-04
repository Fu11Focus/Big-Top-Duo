extends SceneTree
## Послідовність кімнат у грі (RoomSequence): крива складності навчальні → середні (пул G, «Живий ключ») → складні;
## старий атомний пул і пул H у послідовність не входять; Rooms.LIST не переставлено.
## Запуск: tools/test.sh

var failures := 0


func _init() -> void:
	_test_shipped_order()
	_test_every_hand_room_once()
	_test_frozen_only_on_request()
	_test_load_and_titles()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _graph() -> RoomPool:
	return RoomPool.load_file(RoomPool.GRAPH_PATH)


func _test_shipped_order() -> void:
	var graph := _graph()
	var seq := RoomSequence.build(graph)
	var B := RoomSequence.Block
	_check(seq.errors.is_empty(), "послідовність без помилок %s" % str(seq.errors))
	_check(graph.size() == 8, "у пулі G 8 кімнат (%d)" % graph.size())
	_check(seq.size() == 11 + graph.size() + 1 + 4, "кімнат у послідовності: 11 + G + 1 + 4 = %d" % seq.size())
	# 1. Навчальні: 11 перших ручних кімнат, у порядку Rooms.LIST
	for i in 11:
		_check_silent(seq.block(i) == B.TUTORIAL and seq.hand_at(i) == i, "№%d — навчальна ручна кімната %d" % [i + 1, i])
	_check(seq.block(10) == B.TUTORIAL and seq.hand_at(10) == 10, "№1–11 — навчальні ручні кімнати P4 у порядку LIST")
	# 2. Середні: пул G за seed, потім «Живий ключ»
	var g_ok := true
	for k in graph.size():
		var i := 11 + k
		g_ok = g_ok and seq.block(i) == B.MEDIUM and seq.is_generated(i) and seq.seed_text(i) == graph.seed_label(k)
	_check(g_ok, "№12–19 — пул G у порядку seed, блок «середні»")
	var lk := 11 + graph.size()
	_check(seq.block(lk) == B.MEDIUM and Rooms.title_key(seq.hand_at(lk)) == "room.living_key.title",
			"«Живий ключ» — наприкінці середнього блоку (№%d)" % (lk + 1))
	# 3. Складні: за наростанням
	var hard: Array[String] = []
	for i in range(lk + 1, seq.size()):
		_check_silent(seq.block(i) == B.HARD and not seq.is_generated(i), "№%d — складна ручна" % (i + 1))
		hard.append(Rooms.title_key(seq.hand_at(i)))
	_check(hard == ["room.equilibrists.title", "room.double_lock.title", "room.guard_change.title", "room.big_top.title"],
			"складні: Еквілібристи → Подвійний замок → Зміна варти → Під куполом (%s)" % str(hard))
	# Блоки не перемішані: номер блоку не спадає
	var mono := true
	for i in range(1, seq.size()):
		mono = mono and seq.block(i) >= seq.block(i - 1)
	_check(mono, "блоки йдуть підряд: навчальні → середні → складні")


## Кожна ручна кімната Rooms.LIST потрапляє в послідовність рівно раз (нова кімната мусить отримати блок).
func _test_every_hand_room_once() -> void:
	var seq := RoomSequence.build(_graph())
	var seen := {}
	for i in seq.size():
		if not seq.is_generated(i):
			seen[seq.hand_at(i)] = int(seen.get(seq.hand_at(i), 0)) + 1
	var ok := seen.size() == Rooms.count()
	for h: int in seen:
		ok = ok and seen[h] == 1
	_check(ok, "кожна з %d ручних кімнат — рівно раз (%d)" % [Rooms.count(), seen.size()])


func _test_frozen_only_on_request() -> void:
	var atomic := RoomPool.load_file()
	var hard := RoomPool.load_file(RoomPool.GRAPH_HARD_PATH)
	var seq := RoomSequence.build(_graph())
	var prefixes := {}
	for i in seq.size():
		if seq.is_generated(i):
			prefixes[seq.seed_text(i).left(1)] = true
	_check(prefixes.keys() == ["G"], "без запиту в послідовності лише пул G (%s)" % str(prefixes.keys()))
	var dev := RoomSequence.build(_graph(), [atomic, hard] as Array[RoomPool])
	_check(dev.size() == seq.size() + atomic.size() + hard.size(), "заморожені пули дописано для розробника")
	var tail_ok := true
	for i in range(seq.size(), dev.size()):
		tail_ok = tail_ok and dev.block(i) == RoomSequence.Block.FROZEN and dev.is_generated(i)
	_check(tail_ok and (dev.size() == seq.size() or dev.block(seq.size() - 1) == RoomSequence.Block.HARD),
			"заморожені пули — окремим блоком у самому кінці")
	var empty := RoomSequence.build(RoomPool.load_file("res://data/__no_such_pool__.json"))
	_check(empty.size() == Rooms.count() and empty.errors.is_empty(), "без пулу G — лише ручні кімнати, без помилок")
	_check(RoomSequence.build(null).size() == Rooms.count(), "пул null — лише ручні кімнати")


func _test_load_and_titles() -> void:
	var seq := RoomSequence.build(_graph())
	var ok := true
	for i in seq.size():
		ok = ok and seq.load_level(i).errors.is_empty()
	_check(ok, "усі %d кімнат послідовності вантажаться в LevelData" % seq.size())
	TranslationServer.set_locale("uk")
	var titles_ok := true
	for i in seq.size():
		var t := TranslationServer.translate(seq.title_key(i)).format(seq.title_params(i))
		titles_ok = titles_ok and t != seq.title_key(i) and not t.contains("{")
	_check(titles_ok, "кожна кімната має перекладену назву без плейсхолдерів")
	var block_ok := true
	for b: int in RoomSequence.BLOCK_KEYS:
		block_ok = block_ok and TranslationServer.translate(RoomSequence.BLOCK_KEYS[b]) != RoomSequence.BLOCK_KEYS[b]
	_check(block_ok, "назви блоків перекладено")
	_check(Rooms.title_key(0) == "room.seesaw.title" and Rooms.title_key(11) == "room.living_key.title",
			"Rooms.LIST не переставлено (тести за індексом цілі)")


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ✓ ", what)
	else:
		failures += 1
		print("  ✗ ", what)


func _check_silent(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)
