extends SceneTree
## Канат із натягом (v2, design/mechanics-v2.md 5.1): хват X у зоні T, натяг лише від важкого, канат тримає
## лише легкого, відпустили — провисає, взаємодії з ривком, стрибком, ударом пузом, кидком, ящиком,
## крихкою полицею й ліфтом, натяг не дає ні ящик, ні стос, детермінізм.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const ROPE_ROW := 10        # рядок каната: поверхня — верх клітинки, урівень із верхом уступів
const ROPE_X0 := 9          # канат — колонки 9–22 (14 тайлів, довший за ривок 8)
const ROPE_LEN := 14
const TOP := ROPE_ROW * T   # поверхня каната й уступів
const PIT := 15 * T         # дно ями під канатом
const ZONE_X := 2 * T       # зона натягу T — колонки 2–4 на лівому уступі
## Ящик далеко на правому уступі (тест переставляє його куди треба).
const CRATE_FAR := {9: "#.TTT1.2......................O........#"}

var failures := 0


func _init() -> void:
	_test_parse()
	_test_grip()
	_test_walk_taut()
	_test_slack_falls()
	_test_light_cannot_tension()
	_test_heavy_never_held()
	_test_release_midway()
	_test_jump_on_off()
	_test_dash_on_rope()
	_test_bump_onto_rope()
	_test_throw_onto_rope()
	_test_crate()
	_test_no_tension_from_props()
	_test_fragile_below()
	_test_lift_shaft()
	_test_restart()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Рівні ---------------------------------------------------------------

## Кімната 40×16. Лівий уступ (колонки 1–8) і правий (23–38) — верх на рядку 10, між ними канат «~» над ямою
## з дном на рядку 15. Зона натягу T — колонки 2–4 на лівому уступі. extra — заміни рядків {рядок: текст}.
func _rows(extra := {}) -> PackedStringArray:
	var rows := PackedStringArray()
	rows.append("#".repeat(40))
	for i in 8:
		rows.append("#" + ".".repeat(38) + "#")
	rows.append("#.TTT1.2" + ".".repeat(31) + "#")
	rows.append("#" + "#".repeat(8) + "~".repeat(14) + "#".repeat(17))
	for i in 4:
		rows.append("#" + "#".repeat(8) + ".".repeat(14) + "#".repeat(17))
	rows.append("#".repeat(40))
	for k: int in extra:
		rows[k] = extra[k]
	return rows


func _rope(extra := {}) -> Sim:
	var w := Sim.new(LevelData.parse(_rows(extra), [], "v2"))
	_settle(w, 10)
	return w


## Важкий у зоні T, легкий на краю лівого уступу біля каната.
func _setup(w: Sim) -> void:
	_place(w.players[Sim.HEAVY], ZONE_X + 10, TOP)
	_place(w.players[Sim.LIGHT], 7 * T + 4, TOP)
	_settle(w, 5)


# --- Розбір --------------------------------------------------------------

func _test_parse() -> void:
	for r in _rows():
		if r.length() != 40:
			_check(false, "рядок тестової карти має 40 символів: %s" % r)
	var lvl := LevelData.parse(_rows(), [], "v2")
	_check(lvl.errors.is_empty() and lvl.ropes.size() == 1, "v2: один канат, одна зона T, без помилок")
	var r: Dictionary = lvl.ropes[0] if lvl.ropes.size() > 0 else {}
	_check(r.get("row") == ROPE_ROW and r.get("x0") == ROPE_X0 and r.get("len") == ROPE_LEN
			and r.get("zone") == Rect2i(2, 9, 3, 1) and r.get("anchor") == 0,
			"канат: рядок 10, колонки 9–22, зона T (2, 9) 3×1, кріплення з лівого кінця")
	_check(not lvl.solid_at(ROPE_X0, ROPE_ROW) and lvl.zone_at(3, 9) == LevelData.ZONE_TENSION,
			"клітинка каната — повітря (канат рахує Sim), T — зона натягу")
	var v1 := LevelData.parse(_rows({9: "#....1.2" + ".".repeat(31) + "#"}), [], "v1")
	_check(not v1.errors.is_empty() and v1.ropes.is_empty(), "v1: канат ~ — помилка розбору, каната немає")
	var v1t := LevelData.parse(_rows({10: "#" + "#".repeat(39)}), [], "v1")
	_check(not v1t.errors.is_empty() and v1t.zone_at(3, 9) == LevelData.ZONE_NONE, "v1: зона T — помилка, зони немає")
	var no_zone := LevelData.parse(_rows({9: "#....1.2" + ".".repeat(31) + "#"}), [], "v2")
	_check(not no_zone.errors.is_empty() and no_zone.ropes.is_empty(), "канат без зони T — помилка, каната немає")
	var no_rope := LevelData.parse(_rows({10: "#" + "#".repeat(39)}), [], "v2")
	_check(not no_rope.errors.is_empty() and no_rope.ropes.is_empty(), "зона T без каната — помилка")
	var two := LevelData.parse(_rows({3: "#..~~~~.........................TT.....#"}), [], "v2")
	_check(two.errors.is_empty() and two.ropes.size() == 2 and two.ropes[0].row == 3
			and two.ropes[0].zone == Rect2i(32, 3, 2, 1) and two.ropes[1].row == ROPE_ROW
			and two.ropes[1].zone == Rect2i(2, 9, 3, 1) and two.ropes[0].anchor == 1,
			"два канати: k-тий у парі з k-ю зоною T у порядку читання")


# --- Хват і натяг -----------------------------------------------------------

func _test_grip() -> void:
	var w := _rope()
	_setup(w)
	var heavy := w.players[Sim.HEAVY]
	_check(not w.rope_taut[0] and w.can_grip(heavy), "важкий у зоні T: канат провислий, можна взятися (підказка X)")
	var stand := IDLE.duplicate()
	stand.action = false
	_run(w, 10, [stand, IDLE])
	_check(not w.rope_taut[0], "просто стояти в зоні — не натяг: треба тримати X")
	var hold := IDLE.duplicate()
	hold.action = true
	w.step([hold, IDLE])
	var evs := w.events.duplicate()
	_check(heavy.grip_rope == 0 and w.rope_taut[0] and w.rope_tension[0] == 2.0
			and evs.any(func(e): return e.type == "rope_grip") and evs.any(func(e): return e.type == "rope_taut"),
			"натиснув X у зоні T — узявся, канат натягнувся (вага 2), події rope_grip і rope_taut")
	var x0 := heavy.x
	var y0 := heavy.y
	var push := hold.duplicate()
	push.move_x = -1.0
	push.jump = true
	push.bump = true
	_run(w, 30, [push, IDLE])
	_check(heavy.x == x0 and heavy.y == y0 and heavy.grip_rope == 0 and w.rope_taut[0],
			"поки тримає — стоїть на місці: ні кроку, ні стрибка, ні удару")
	evs = _run(w, 1, [IDLE, IDLE])
	_check(heavy.grip_rope == -1 and not w.rope_taut[0] and evs.any(func(e): return e.type == "rope_release")
			and evs.any(func(e): return e.type == "rope_slack"), "відпустив X — канат провис (rope_release, rope_slack)")
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_run(w, 20, [walk, IDLE])
	_check(heavy.x > x0 + 8.0, "відпустив — знову ходить")


func _test_walk_taut() -> void:
	var w := _rope()
	_setup(w)
	var light := w.players[Sim.LIGHT]
	var hold := IDLE.duplicate()
	hold.action = true
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	var stayed := true
	var rode := false
	for i in 200:
		w.step([hold, walk])
		stayed = stayed and light.bottom() <= TOP + 0.01
		rode = rode or light.on_rope == 0
	_check(rode and stayed, "важкий тримає: легкий іде канатом над ямою, не провисаючи")
	_check(light.x > (ROPE_X0 + ROPE_LEN) * T and light.on_ground and light.on_rope == -1,
			"легкий перейшов на правий уступ (%.0f тайлів)" % (light.x / T))


func _test_slack_falls() -> void:
	var w := _rope()
	_setup(w)
	var light := w.players[Sim.LIGHT]
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_run(w, 40, [IDLE, walk])
	_run(w, 60, [IDLE, IDLE])
	_check(is_equal_approx(light.bottom(), PIT) and light.on_rope == -1, "ніхто не тримає: канат провислий, легкий падає в яму")


func _test_light_cannot_tension() -> void:
	var w := _rope()
	var light := w.players[Sim.LIGHT]
	var heavy := w.players[Sim.HEAVY]
	_place(light, ZONE_X + 12, TOP)
	_place(heavy, 7 * T + 2, TOP)
	_settle(w, 5)
	var hold := IDLE.duplicate()
	hold.action = true
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_run(w, 3, [IDLE, hold])
	_check(light.grip_rope == 0 and w.rope_tension[0] == 1.0 and not w.rope_taut[0],
			"легкий у зоні T тримає X: натяг лише 1, канат провислий (сам собі не натягне)")
	_run(w, 60, [walk, hold])
	_check(is_equal_approx(heavy.bottom(), PIT), "важкий на провислому канаті падає в яму")


## Важкого канат не тримає ніколи: навіть натягнутий (натягнути його нікому, тож перевіряємо саму опору).
func _test_heavy_never_held() -> void:
	var w := _rope()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, 14 * T, TOP - 4.0)
	heavy.vy = 60.0
	w.rope_taut[0] = true
	var passed := false
	for i in 30:
		heavy.prev_x = heavy.x
		heavy.prev_y = heavy.y
		heavy.vy = minf(heavy.vy + 1450.0 * Sim.STEP, 430.0)
		w._move(heavy)
		passed = passed or heavy.bottom() > TOP + 4.0
	_check(passed and heavy.on_rope == -1, "важкий (вага 2) провалюється крізь натягнутий канат")


func _test_release_midway() -> void:
	var w := _rope()
	_setup(w)
	var light := w.players[Sim.LIGHT]
	var hold := IDLE.duplicate()
	hold.action = true
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_walk_to(w, light, 15 * T, [hold, walk])
	_check(light.on_rope == 0, "легкий посеред каната")
	w.step([IDLE, IDLE])
	var slack: Array = w.events.filter(func(e): return e.type == "rope_slack")
	_check(slack.size() == 1 and slack[0].riders.size() == 1 and slack[0].riders[0] == Sim.LIGHT
			and slack[0].id == Sim.HEAVY,
			"важкий відпустив посеред переходу: rope_slack з легким серед тих, хто на канаті")
	_check(light.on_rope == -1 and not light.on_ground, "канат провис — легкий одразу падає")
	_run(w, 90, [IDLE, IDLE])
	_check(is_equal_approx(light.bottom(), PIT), "легкий упав на дно ями")
	# Мить coyote: устиг натиснути стрибок одразу після провисання — відстрибує
	var w2 := _rope()
	_setup(w2)
	var l2 := w2.players[Sim.LIGHT]
	_walk_to(w2, l2, 15 * T, [hold, walk])
	w2.step([IDLE, IDLE])
	var jump := IDLE.duplicate()
	jump.jump = true
	w2.step([IDLE, jump])
	_check(l2.vy < 0.0, "відпустили — у легкого ще мить (coyote %.2f с) відстрибнути" % Sim.COYOTE)


func _test_jump_on_off() -> void:
	# Яма мілка: дно на рядку 12 — легкий із дна дострибує до каната
	var shallow := {12: "#".repeat(40)}
	var w := _rope(shallow)
	var light := w.players[Sim.LIGHT]
	_place(w.players[Sim.HEAVY], ZONE_X + 10, TOP)
	_place(light, 14 * T, 12 * T)
	_settle(w, 5)
	var hold := IDLE.duplicate()
	hold.action = true
	var jump := IDLE.duplicate()
	jump.jump = true
	_run(w, 3, [hold, IDLE])
	_run(w, 25, [hold, jump])
	_run(w, 40, [hold, IDLE])
	_check(light.on_rope == 0 and is_equal_approx(light.bottom(), TOP),
			"знизу стрибком крізь канат — і стає на нього згори (одностороння підлога)")
	var top := light.bottom()
	for i in 25:
		w.step([hold, jump])
		top = minf(top, light.bottom())
	_run(w, 40, [hold, IDLE])
	_check(TOP - top > 2.5 * T and light.on_rope == 0, "стрибок із каната (%.1f тайла) і назад на канат" % ((TOP - top) / T))
	var left := IDLE.duplicate()
	left.move_x = -1.0
	left.jump = true
	_run(w, 15, [hold, left])
	_run(w, 60, [IDLE, IDLE])
	_check(light.on_ground and light.on_rope == -1 and light.bottom() > TOP,
			"важкий відпустив, поки легкий у повітрі: приземлився крізь канат на дно")


func _test_dash_on_rope() -> void:
	var w := _rope()
	_setup(w)
	var light := w.players[Sim.LIGHT]
	var hold := IDLE.duplicate()
	hold.action = true
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_run(w, 30, [hold, walk])
	_check(light.on_rope == 0, "легкий на канаті")
	var x0 := light.x
	var jump := walk.duplicate()
	jump.jump = true
	_run(w, 12, [hold, jump])
	var dash := walk.duplicate()
	dash.dash = true
	dash.jump = true
	w.step([hold, dash])
	_check(light.dash_left > 0, "у стрибку з каната — ривок")
	_run(w, 60, [hold, IDLE])
	_check(light.on_rope == 0 and light.x - x0 > 4.0 * T and light.dash_ready,
			"ривок над канатом і назад на канат (+%.1f тайла), ривок знову готовий" % ((light.x - x0) / T))


## Удар пузом закидає легкого на канат. Натягнути встигає сам важкий: він уже в зоні T, бере X, поки легкий летить.
func _test_bump_onto_rope() -> void:
	for grip: bool in [true, false]:
		var w := _rope()
		var heavy := w.players[Sim.HEAVY]
		var light := w.players[Sim.LIGHT]
		_place(heavy, ZONE_X + 20, TOP)
		heavy.facing = 1
		_place(light, ZONE_X + 20 + heavy.w + 1, TOP)
		_settle(w, 5)
		var bump := IDLE.duplicate()
		bump.bump = true
		w.step([bump, IDLE])
		_check(light.launched, "удар пузом запустив легкого (%s)" % ("з хватом" if grip else "без хвату"))
		var hold := IDLE.duplicate()
		hold.action = grip
		var landed_on_rope := false
		for i in 120:
			w.step([hold, IDLE])
			landed_on_rope = landed_on_rope or light.on_rope == 0
		if grip:
			_check(landed_on_rope and light.on_rope == 0 and not light.launched,
					"важкий узявся за канат, поки легкий летів: той приземлився на натягнутий канат")
		else:
			_check(not landed_on_rope and is_equal_approx(light.bottom(), PIT),
					"без хвату удар пузом закидає легкого крізь провислий канат у яму")


## Кидок із зони K поруч із T: важкий кидає, ступає в T і бере X, поки легкий летить.
func _test_throw_onto_rope() -> void:
	var w := _rope({9: "#.TTTKK21" + ".".repeat(30) + "#"})
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, 5 * T + 2, TOP)
	heavy.facing = 1
	_place(light, 5 * T + 2 + heavy.w + 1, TOP)
	_settle(w, 5)
	var grab := IDLE.duplicate()
	grab.action = true
	w.step([grab, IDLE])
	w.step([grab, IDLE])
	_check(heavy.aiming and light.held_by == Sim.HEAVY, "важкий у зоні K схопив легкого")
	heavy.aim = Vector2(0.35, -sqrt(1.0 - 0.35 * 0.35))
	w.step([IDLE, IDLE])
	_check(light.launched, "кинув")
	var back := IDLE.duplicate()
	back.move_x = -1.0
	var gripped_at := -1
	var landed := false
	for i in 150:
		var inp := IDLE.duplicate()
		if heavy.grip_rope == -1 and w.rope_grip_target(heavy) == -1:
			inp = back
		else:
			inp = grab
		w.step([inp, IDLE])
		if gripped_at == -1 and heavy.grip_rope == 0:
			gripped_at = i
		landed = landed or light.on_rope == 0
	_check(gripped_at >= 0 and landed and light.on_rope == 0,
			"важкий ступив у T і взяв X за %d кроків, кинутий легкий приземлився на канат" % gripped_at)


func _test_crate() -> void:
	var w := _rope({8: "#" + ".".repeat(13) + "O" + ".".repeat(24) + "#"})
	_setup(w)
	var hold := IDLE.duplicate()
	hold.action = true
	_run(w, 90, [hold, IDLE])
	_check(w.rope_taut[0] and is_equal_approx(w.crates[0].bottom(), PIT),
			"ящик (вага 2) провалюється крізь натягнутий канат у яму")
	# Ящик падає легкому на голову посеред каната: разом 3 — канат провисає під ними
	var w2 := _rope(CRATE_FAR)
	_setup(w2)
	var light := w2.players[Sim.LIGHT]
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_walk_to(w2, light, 14 * T, [hold, walk])
	_place(w2.crates[0], light.x + light.w / 2 - 8.0, TOP - light.h - 40.0)
	_check(light.on_rope == 0, "легкий на канаті під ящиком")
	_run(w2, 120, [hold, IDLE])
	_check(is_equal_approx(light.bottom(), PIT), "ящик упав легкому на голову — канат не тримає 3, легкий падає в яму")


func _test_no_tension_from_props() -> void:
	# Ящик у зоні T натягу не дає
	var w := _rope(CRATE_FAR)
	_place(w.players[Sim.HEAVY], 6 * T, TOP)
	_place(w.players[Sim.LIGHT], 7 * T + 4, TOP)
	_place(w.crates[0], ZONE_X + 16, TOP)
	_run(w, 30, [IDLE, IDLE])
	_check(not w.rope_taut[0] and w.rope_tension[0] == 0.0, "ящик у зоні T — канат провислий")
	# Легкий на ящику в зоні тримає X: не на твердому — хвату немає
	var light := w.players[Sim.LIGHT]
	_place(light, 3 * T + 3, TOP - T)
	_settle(w, 5)
	var hold := IDLE.duplicate()
	hold.action = true
	_run(w, 5, [IDLE, hold])
	_check(light.on_crate == 0 and light.grip_rope == -1 and not w.rope_taut[0], "легкий на ящику в зоні T не бере канат")
	# Легкий тримає, важкий стоїть у нього на голові: стос натягу не додає
	var w2 := _rope()
	var l2 := w2.players[Sim.LIGHT]
	var h2 := w2.players[Sim.HEAVY]
	_place(l2, ZONE_X + 12, TOP)
	_place(h2, ZONE_X + 11, TOP - l2.h)
	_settle(w2, 5)
	_run(w2, 5, [IDLE, hold])
	_check(h2.standing_on == Sim.LIGHT and l2.grip_rope == 0 and w2.rope_tension[0] == 1.0 and not w2.rope_taut[0],
			"легкий з важким на голові тримає: натяг лише 1 (вага того, хто тримає, а не стосу)")
	# Важкий на голові легкого сам X не бере: не на твердому
	_run(w2, 5, [hold, IDLE])
	_check(h2.grip_rope == -1, "важкий на голові напарника канат не бере")
	# Без героя в зоні — ніякого натягу за весь час
	var w3 := _rope()
	_place(w3.players[Sim.HEAVY], 30 * T, TOP)
	_place(w3.players[Sim.LIGHT], 32 * T, TOP)
	var evs := _run(w3, 120, [hold, hold])
	_check(not evs.any(func(e): return e.type == "rope_taut"), "X поза зоною T канат не натягує")


func _test_fragile_below() -> void:
	# Крихка полиця на рядку 12 у ямі, на 2 тайли нижче каната
	var shelf := {12: "#" + "#".repeat(8) + "=".repeat(14) + "#".repeat(17)}
	var w := _rope(shelf)
	_setup(w)
	var light := w.players[Sim.LIGHT]
	var hold := IDLE.duplicate()
	hold.action = true
	var walk := IDLE.duplicate()
	walk.move_x = 1.0
	_walk_to(w, light, 15 * T, [hold, walk])
	_check(light.on_rope == 0 and not w.fragile_cracked[0], "легкий на канаті над полицею: вага на полицю не йде")
	_run(w, 60, [IDLE, IDLE])
	_check(is_equal_approx(light.bottom(), 12 * T) and w.fragile_cracked[0] and not w.fragile_broken[0],
			"канат провис — легкий упав на полицю: тріснула, але тримає (вага 1)")
	var w2 := _rope(shelf)
	var heavy := w2.players[Sim.HEAVY]
	_place(heavy, 7 * T, TOP)
	_place(w2.players[Sim.LIGHT], 30 * T, TOP)
	var walk_h := IDLE.duplicate()
	walk_h.move_x = 1.0
	_run(w2, 60, [walk_h, IDLE])
	_check(w2.fragile_broken[0], "важкий сходить на канат, провалюється й ламає полицю під ним")


func _test_lift_shaft() -> void:
	# Платформа u на рядку 5 над колонками 12–13: її шахта (рядки 3–7) зачіпає канат на рядку 7
	var bad := LevelData.parse(_rows({
		5: "#...........uu............vv...........#",
		7: "#.........~~~~~~~~.....................#",
		10: "#" + "#".repeat(39),
	}), [], "v2")
	_check(bad.lifts.is_empty() and Array(bad.errors).any(func(e: String) -> bool: return e.contains("rope in shaft")),
			"канат у шахті ліфта — помилка розбору, ліфта немає")


func _test_restart() -> void:
	var w := _rope()
	_setup(w)
	var hold := IDLE.duplicate()
	hold.action = true
	_run(w, 10, [hold, IDLE])
	var r := _rope()
	_check(w.rope_taut[0] and not r.rope_taut[0] and r.rope_tension[0] == 0.0
			and r.players[Sim.HEAVY].grip_rope == -1, "перезапуск (новий Sim) — канат провислий, ніхто не тримає")


func _test_determinism() -> void:
	var script := func(t: int) -> Array:
		return [{"move_x": -1.0 if t < 25 else 0.0, "move_y": 0.0,
				"jump": t % 300 == 299, "bump": t % 211 < 2, "action": t > 40 and (t / 150) % 3 != 2,
				"ability": false},
				{"move_x": 0.0 if t < 60 else (1.0 if (t / 90) % 3 != 2 else -1.0), "move_y": 0.0, "jump": t % 37 < 8,
				"bump": false, "action": t % 400 < 30, "ability": false, "dash": t % 53 < 2}]
	var a := _rope()
	var b := _rope()
	var taut := 0
	var rode := false
	for t in 3000:
		a.step(script.call(t))
		b.step(script.call(t))
		taut += a.events.filter(func(e): return e.type == "rope_taut").size()
		rode = rode or a.players[Sim.LIGHT].on_rope != -1
	_check(_snapshot(a) == _snapshot(b), "детермінізм на v2-рівні з канатом (натягувався %d раз)" % taut)
	_check(taut > 0 and rode, "у прогоні канат натягувався, і легкий на ньому стояв")


# --- Допоміжне -----------------------------------------------------------

## Іде з вводом inputs, доки лівий край тіла не мине x (не довше 400 кроків).
func _walk_to(w: Sim, p: Sim.Body, x: float, inputs: Array) -> void:
	for i in 400:
		if p.x >= x:
			return
		w.step(inputs)


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


func _run(w: Sim, n: int, inputs: Array = [IDLE, IDLE]) -> Array:
	var evs: Array = []
	for i in n:
		w.step(inputs)
		evs.append_array(w.events)
	return evs


## Ставить тіло лівим краєм у x, низом у bottom.
func _place(p: Sim.Body, x: float, bottom: float) -> void:
	p.x = x
	p.y = bottom - p.h
	p.prev_x = p.x
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.level.tiles, w.star_taken,
			w.completed, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		print("  ✗ ", msg)
		failures += 1
