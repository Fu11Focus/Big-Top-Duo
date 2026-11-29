extends SceneTree
## Кімната v2 «Ліфт для силача» (docs/design/puzzles-v2.md): структура, задуманий розв'язок, хибні шляхи,
## перебір обходів (важкий на вежу без противаги «легкий + ящик», легкий через прірву без натягу, важкий на
## острів), відсутність глухих кутів, детермінізм.
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const R := LevelData.LIFT_REACH * T
## Геометрія кімнати (колонки й рядки карти, верх клітинки рядка r — y = r * T).
const TOWER_X := 23         # вежа: колонки 23–28, верх — рядок 4 (h 8)
const TOWER_TOP := 4 * T
const U_X0 := 17            # u — колонки 17–22, рівновага рядок 8 (h 4), угорі рядок 6 (h 6)
const U_TOP := 6 * T        # верх u вгорі = верх уступу зліва (колонки 15–16)
const LEDGE_CX := 15.5      # уступ біля u (h 6)
const T_CX := 26.0          # зона натягу T — колонки 25–26
const PASSAGE_CX := 28.0    # прохід заввишки 1 над вежею перед канатом
const CHAMBER_X := 39       # камера із зіркою: колонки 39–41
const ISLAND_TOP := 8 * T   # острів (h 4): колонки 1 і 4–5, між ними колодязь v (2–3)
const PILLAR_X := 9         # стіна зі стелі (рядки 1–7, низ на h 4) між островом і сходами
const FLOOR := 12 * T       # підлога (h 0)

var failures := 0
var room := -1


func _init() -> void:
	room = _room("room.lift_strongman.title")
	_test_structure()
	_test_solution()
	_test_light_cannot_tension()
	_test_heavy_alone_balance()
	_test_light_leaves_early()
	_test_both_on_u_escape()
	_test_rope_release_return()
	_test_heavy_hops_to_tower()
	_test_heavy_stool_to_tower()
	_test_heavy_no_island()
	_test_heavy_no_trench()
	_test_light_gap()
	_test_light_island_dash()
	_test_crate_stays()
	_test_determinism()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- Структура -------------------------------------------------------------

func _test_structure() -> void:
	print("\n## Структура")
	_check(room != -1, "кімната є в Rooms.LIST")
	var lvl := Rooms.load_room(room)
	_check(lvl.errors.is_empty(), "розбір без помилок %s" % [lvl.errors])
	_check(lvl.lifts.size() == 1 and lvl.lift_seg(0, 0).x0 == U_X0 and lvl.lift_seg(0, 0).len == 6
			and lvl.lift_seg(0, 0).row == 8 and lvl.lift_seg(0, 1).x0 == 2 and lvl.lift_seg(0, 1).row == 10,
			"один ліфт: u колонки 17–22 (рядок 8), v колонки 2–3 (рядок 10)")
	_check(lvl.ropes.size() == 1 and lvl.ropes[0].row == 4 and lvl.ropes[0].x0 == 29 and lvl.ropes[0].len == 10
			and lvl.ropes[0].zone == Rect2i(25, 3, 2, 1), "канат: рядок 4, колонки 29–38 (10 тайлів), зона T (25, 3) 2×1")
	_check(lvl.stars.size() == 1 and lvl.stars[0].x >= CHAMBER_X and lvl.crate_cells.size() == 1
			and lvl.plates.is_empty() and lvl.doors.is_empty() and lvl.rings.is_empty(),
			"одна зірка в камері, один ящик; плит, дверей, кілець немає")
	var frame := true
	for x in lvl.width:
		frame = frame and lvl.solid_at(x, 0) and lvl.solid_at(x, lvl.height - 1)
	for y in lvl.height:
		frame = frame and lvl.solid_at(0, y) and lvl.solid_at(lvl.width - 1, y)
	_check(frame, "рамка суцільна: прірв за край немає")
	var corridor := true
	for x in range(27, CHAMBER_X):
		corridor = corridor and not lvl.solid_at(x, 3) and lvl.solid_at(x, 2)
	_check(corridor, "над канатом і проходом коридор заввишки 1 (важкий не пролазить, стрибати нікуди)")
	var chamber_closed := true
	for y in range(1, 13):
		chamber_closed = chamber_closed and lvl.solid_at(42, y)
	for x in range(CHAMBER_X, 42):
		chamber_closed = chamber_closed and lvl.solid_at(x, 1) and lvl.solid_at(x, 4)
	_check(chamber_closed, "камера із зіркою закрита: увійти можна лише коридором")
	var trench := true
	for x in range(12, 30):
		trench = trench and not lvl.solid_at(x, 12) and lvl.solid_at(x, 13)
	for x in range(13, 29):
		trench = trench and lvl.solid_at(x, 11)
	_check(trench, "траншея заввишки 1 (рядок 12) веде з-під каната на головну підлогу")
	var pillar := true
	for y in range(1, 8):
		pillar = pillar and lvl.solid_at(PILLAR_X, y)
	for y in range(8, 12):
		pillar = pillar and not lvl.solid_at(PILLAR_X, y)
	_check(pillar, "стіна зі стелі в колонці %d до h 4 (рядки 1–7), під нею прохід заввишки 4" % PILLAR_X)
	var w := _ready()
	_check(w.lift_offset[0] == -R and w.crates[0].on_ground and absf(w.crates[0].bottom() - FLOOR) < 0.5,
			"на старті ящик падає на v: v унизу (h 0), порожня u вгорі")
	_check(is_equal_approx(w.lift_rect(0, 0).position.y, U_TOP), "u вгорі врівень з уступом (h 6), вежа на 2 вище")


# --- Задуманий розв'язок -------------------------------------------------------

func _test_solution() -> void:
	print("\n## Задуманий розв'язок")
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	# 1. Пірамідою легкий на острів і в колодязь на ящик
	_walk_to(w, heavy, 6.5 * T, 400)
	_light_onto_head(w)
	for i in 60:
		w.step([IDLE, {"move_x": -1.0, "jump": i < 20}])
	_walk_to(w, light, 2.5 * T, 300)
	_check(light.on_crate == 0 and w.lift_offset[0] == -R and is_equal_approx(w.lift_load[1], 3.0),
			"1. легкий на ящику на v: вага 3")
	# 2. Важкий сходами на уступ і на u: 2 < 3, u лишається вгорі
	_run_to(w, heavy, LEDGE_CX * T, 600)
	_check(absf(heavy.bottom() - U_TOP) < 0.5, "2. важкий на уступі h 6")
	_walk_to(w, heavy, 22.0 * T, 600)
	_check(_on_lift(w, heavy) and w.lift_offset[0] == -R, "3. важкий перейшов u, вона вгорі (2 < 3)")
	_run_to(w, heavy, 24.0 * T, 300)
	_check(absf(heavy.bottom() - TOWER_TOP) < 0.5, "4. важкий застрибнув на вежу (h 8)")
	# 3. Легкий вибирається: з ящика на острів, сходами на уступ, порожньою u (вгорі: ящик) на вежу
	for i in 40:
		w.step([IDLE, {"move_x": 1.0, "jump": i < 25}])
	_run_to(w, light, LEDGE_CX * T, 600)
	_walk_to(w, light, 22.0 * T, 600)
	_check(_on_lift(w, light) and w.lift_offset[0] == -R, "5. легкий вибрався з колодязя й іде порожньою u (вгорі)")
	_run_to(w, light, 23.5 * T, 300)
	_walk_to(w, light, PASSAGE_CX * T, 300)
	_check(absf(light.bottom() - TOWER_TOP) < 0.5 and light.x > 27.0 * T, "6. легкий у проході до каната")
	# 4. Важкий тримає X у T, легкий іде по зірку й назад
	_walk_to(w, heavy, T_CX * T, 300)
	var hold := {"action": true}
	w.step([hold, IDLE])
	_check(w.rope_taut[0] and heavy.grip_rope == 0, "7. важкий узявся в зоні T: канат натягнутий")
	for i in 400:
		w.step([hold, _walk(light, 41.0 * T)])
		if w.star_taken[0]:
			break
	_check(w.star_taken[0], "8. легкий канатом дійшов до камери й узяв зірку")
	for i in 400:
		w.step([hold, _walk(light, 27.8 * T)])
		if absf(light.x + light.w / 2 - 27.8 * T) < 0.5:
			break
	_walk_to(w, heavy, 23.4 * T, 300)
	_walk_to(w, light, 24.4 * T, 300)
	_check(w.completed, "9. легкий повернувся, обоє у виході на вежі: номер виконано")


# --- Хибні шляхи ------------------------------------------------------------

## Інтуїтивне «легкий легший — хай їде нагору»: легкий порожньою u (вгорі) дістається вежі, тримає X у T —
## канат натягнутий лише наполовину й не тримає; ступив на канат — падає.
func _test_light_cannot_tension() -> void:
	print("\n## Хибні шляхи")
	var w := _ready()
	var light := w.players[Sim.LIGHT]
	_place(light, LEDGE_CX * T, U_TOP) # як легкий сходами дістається уступу — див. _test_solution
	_run(w, 5)
	_walk_to(w, light, 22.0 * T, 600)
	_check(w.lift_offset[0] == -R, "легкий на порожній u: 1 < 2 (ящик), u вгорі — легкий піднявся")
	_run_to(w, light, 24.0 * T, 300)
	_walk_to(w, light, T_CX * T, 300)
	_check(w.can_grip(light), "легкий у зоні T: підказка X є")
	for i in 5:
		w.step([IDLE, {"action": true}])
	_check(light.grip_rope == 0 and not w.rope_taut[0] and w.rope_tension[0] == 1.0,
			"легкий тримає X: натяг 1 — канат провислий")
	for i in 90:
		w.step([IDLE, {"move_x": 1.0}])
	_check(light.bottom() > TOWER_TOP + T, "без важкого в T легкий з каната падає")


## Важкий сам на u (ящик на v) — 2 = 2, рівновага на h 4: до вежі 4 тайли, недосяжно. Зійти на уступ можна.
func _test_heavy_alone_balance() -> void:
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, 18.0 * T, U_TOP)
	_run(w, 100)
	_check(w.lift_offset[0] == 0.0 and _on_lift(w, heavy), "важкий сам на u: рівновага (u на h 4)")
	var top := _hop(w, heavy, 200, 1.0)
	_check(not _on_tower(heavy) and top > TOWER_TOP + T, "скаче праворуч до вежі — не дістає (найвище h %.1f)"
			% ((FLOOR - top) / T))
	_run_to(w, heavy, LEDGE_CX * T, 400)
	_check(absf(heavy.bottom() - U_TOP) < 0.5, "з рівноваги важкий повертається на уступ (2 вгору): не пастка")


## Легкий зійшов з ящика, поки важкий ще на u: u осідає до рівноваги, важкий на вежу не встигає. Легкий
## повертається на ящик — u знову вгорі.
func _test_light_leaves_early() -> void:
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(light, 2.5 * T, FLOOR - T)
	_place(heavy, 17.5 * T, U_TOP)
	_run(w, 20)
	_check(light.on_crate == 0 and w.lift_offset[0] == -R, "легкий на ящику, важкий на u вгорі")
	_place(light, 4.5 * T, ISLAND_TOP) # легкий зійшов на острів
	_run(w, 80)
	_check(w.lift_offset[0] == 0.0, "легкий зійшов — 2 = 2, u з важким осіла до рівноваги")
	_hop(w, heavy, 120, 1.0)
	_check(not _on_tower(heavy), "з рівноваги важкий на вежу не дістає")
	_walk_to(w, light, 2.5 * T, 200)
	_run(w, 80)
	_check(w.lift_offset[0] == -R, "легкий знову на ящику — u з важким угорі")


## Обоє на u: 3 > 2 — u униз (h 2), до уступу 4 тайли. Легкий вистрибує з голови важкого, далі 2 = 2 — важкий
## на h 4 і теж виходить. Глухого кута немає.
func _test_both_on_u_escape() -> void:
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, 18.0 * T, U_TOP)
	_place(light, 20.0 * T, U_TOP)
	_run(w, 200)
	_check(w.lift_offset[0] == R, "обоє на u: u внизу (h 2)")
	_walk_to(w, light, heavy.x + heavy.w / 2 + 14.0, 100)
	_light_onto_head(w)
	_run_to(w, light, LEDGE_CX * T, 300)
	_check(absf(light.bottom() - U_TOP) < 0.5, "легкий вистрибнув з голови важкого на уступ")
	_run(w, 80)
	_run_to(w, heavy, LEDGE_CX * T, 400)
	_check(absf(heavy.bottom() - U_TOP) < 0.5, "u на рівновазі — важкий теж вийшов на уступ")


## Важкий відпустив канат посередині: легкий падає під канат і траншеєю повертається на головну підлогу.
func _test_rope_release_return() -> void:
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(heavy, T_CX * T, TOWER_TOP)
	_place(light, PASSAGE_CX * T, TOWER_TOP)
	_run(w, 5)
	for i in 300:
		w.step([{"action": true}, _walk(light, 34.0 * T)])
		if light.x > 33.5 * T:
			break
	_check(light.on_rope == 0, "легкий посередині каната")
	_run(w, 60)
	_check(absf(light.bottom() - FLOOR) < 0.5 and light.x > 29.0 * T, "відпустив — легкий упав під канат (h 0)")
	_run_to(w, light, 8.0 * T, 900)
	_check(light.x < 12.0 * T and absf(light.bottom() - FLOOR) < 0.5, "траншеєю легкий вернувся на головну підлогу")


# --- Обходи ----------------------------------------------------------------

## Важкий на вежу без противаги «легкий + ящик»: з уступу на порожню u (вгорі, ящик сам на v) з розбігу
## й стрибками (раніше — обхід «накачуванням»: у польоті u ставала порожньою й не осідала). Перебір:
## звідки, коли перший стрибок, затримки другого й третього; плюс «тримати стрибок і праворуч» з кожної точки.
func _test_heavy_hops_to_tower() -> void:
	print("\n## Обходи")
	var tries := 0
	var hit := ""
	for x0 in [15.3, 16.0, 16.6]:
		for t1 in range(0, 21, 5):
			for g in range(12, 41, 4):
				for g2 in range(12, 41, 7):
					var w := _ready()
					var heavy := w.players[Sim.HEAVY]
					_place(heavy, x0 * T, U_TOP)
					for i in 150:
						var tt := i - t1
						var j := (tt >= 0 and tt < 14) or (tt >= g and tt < g + 14) or (tt >= g + g2 and tt < g + g2 + 14)
						w.step([{"move_x": 1.0, "jump": j}, IDLE])
						if _on_tower(heavy):
							hit = "x0 %.1f t1 %d g %d g2 %d" % [x0, t1, g, g2]
							break
					tries += 1
					if hit != "":
						break
	_check(hit == "", "важкий з уступу стрибками через порожню u на вежу не дістає (%d спроб) %s" % [tries, hit])
	var ok := true
	for x0 in [15.3, 16.0, 16.6, 18.0, 20.0, 22.0]:
		var w := _ready()
		var heavy := w.players[Sim.HEAVY]
		_place(heavy, x0 * T, U_TOP)
		_hop(w, heavy, 240, 1.0)
		ok = ok and not _on_tower(heavy)
	_check(ok, "«тримати стрибок і праворуч» з будь-якого місця u: на вежу не дістає")
	# Легкий сам на v (ящик на острові): важкий накачує? (раніше — так, за ≈2.7 с)
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(w.crates[0], 4.5 * T, ISLAND_TOP)
	_place(light, 2.5 * T, FLOOR - 2.0 * T)
	_run(w, 100)
	_place(heavy, 18.0 * T, U_TOP)
	_run(w, 10)
	_hop(w, heavy, 300, 1.0)
	_check(not _on_tower(heavy) and w.lift_offset[0] == R, "легкий сам на v: важкий на u унизу, стрибками не накачує")


## Важкий з голови легкого: легкий стоїть на уступі (важкий у нього на голові) чи на порожній u (вгорі, 1 < 2),
## важкий з уступу біжить і стрибає — на u, на голову легкого, до вежі (u під обома осідає, 3 > 2).
## Перебір місць легкого й моменту першого стрибка, далі «тримати стрибок і праворуч».
func _test_heavy_stool_to_tower() -> void:
	var hit := ""
	for lx in [15.5, 16.4, 17.5, 18.5, 19.5, 20.5, 21.5, 22.4]:
		for t1 in range(0, 25, 4):
			var w := _ready()
			var heavy := w.players[Sim.HEAVY]
			var light := w.players[Sim.LIGHT]
			_place(light, lx * T, U_TOP)
			_place(heavy, LEDGE_CX * T - 6.0 if lx > 16.0 else 17.5 * T, U_TOP)
			if lx < 16.0:
				_run(w, 3)
				_place(heavy, light.x + light.w / 2, light.y) # легкий на уступі — важкий на ньому
			_run(w, 3)
			for i in 150:
				var j := i >= t1 and (heavy.on_ground or heavy.vy < 0.0)
				w.step([{"move_x": 1.0, "jump": j}, IDLE])
				if _on_tower(heavy):
					hit = "lx %.1f t1 %d" % [lx, t1]
					break
			if hit != "":
				break
	_check(hit == "", "важкий з голови легкого (на уступі чи на u) на вежу не дістає %s" % hit)


## Важкий на острів чи в колодязь v (там він — глухий кут): з голови легкого з підлоги, з розбігу й стрибками.
func _test_heavy_no_island() -> void:
	var hit := ""
	for hx in [6.4, 7.0, 8.0, 9.0]:
		for t1 in range(0, 25, 3):
			var w := _ready()
			var heavy := w.players[Sim.HEAVY]
			var light := w.players[Sim.LIGHT]
			_place(light, hx * T, FLOOR)
			_run(w, 3)
			_place(heavy, light.x + light.w / 2, light.y)
			_run(w, 3)
			for i in 120:
				var j := i >= t1 and (heavy.on_ground or heavy.vy < 0.0)
				w.step([{"move_x": -1.0, "jump": j}, IDLE])
				if heavy.on_ground and heavy.x < 6.0 * T and heavy.bottom() < FLOOR - 0.5:
					hit = "hx %.1f t1 %d" % [hx, t1]
					break
	_check(hit == "", "важкий не дістає острова (h 4) з голови легкого %s" % hit)
	# Зі сходинки h 2 з голови легкого — до острова 7 тайлів
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	_place(light, 13.5 * T, FLOOR - 2.0 * T)
	_run(w, 3)
	_place(heavy, light.x + light.w / 2, light.y)
	_run(w, 3)
	_hop(w, heavy, 200, -1.0)
	_check(heavy.x > 5.5 * T, "зі сходинки з голови легкого важкий до острова не долітає")


## Траншея заввишки 1: важкий під канат не пролазить (там легкий падав би, а важкий застряг би).
func _test_heavy_no_trench() -> void:
	var w := _ready()
	var heavy := w.players[Sim.HEAVY]
	_place(heavy, 11.0 * T, FLOOR)
	for i in 200:
		w.step([{"move_x": 1.0}, IDLE])
	_check(heavy.x < 13.0 * T, "важкий у траншею не пролазить")
	_run_to(w, heavy, 9.0 * T, 300)
	_check(absf(heavy.bottom() - FLOOR) < 0.5, "і вибирається з її входу назад")


## Легкий через прірву без натягу: біг із проходу чи вежі + ривок на кожному кроці; удар пузом важкого
## з вежі (легкий перед ним і на голові) + ривок. Камера починається з колонки 39.
func _test_light_gap() -> void:
	var best := 0.0
	for x0 in [24.5, 26.0, 27.5, 28.5]:
		for d in range(0, 40):
			var w := _ready()
			var light := w.players[Sim.LIGHT]
			_place(light, x0 * T, TOWER_TOP)
			_run(w, 3)
			for i in 100:
				w.step([IDLE, {"move_x": 1.0, "jump": i < 12, "dash": i == d}])
				if light.bottom() <= TOWER_TOP + 0.5:
					best = maxf(best, (light.x + light.w) / T)
	_check(best < CHAMBER_X - 2, "біг + ривок без натягу: найдалі до x %.1f на висоті каната (камера з %d)"
			% [best, CHAMBER_X])
	best = 0.0
	for hx in [23.5, 24.5, 25.5, 26.4]:
		for head in [false, true]:
			for d in range(0, 30):
				var w := _ready()
				var light := w.players[Sim.LIGHT]
				var heavy := w.players[Sim.HEAVY]
				_place(heavy, hx * T, TOWER_TOP)
				if head:
					_place(light, hx * T, TOWER_TOP - heavy.h)
				else:
					_place(light, hx * T + 11.0, TOWER_TOP)
				_run(w, 8)
				w.step([{"move_x": 0.05}, IDLE])
				w.step([{"bump": true}, IDLE])
				for i in 100:
					w.step([IDLE, {"move_x": 1.0, "jump": true, "dash": i == d}])
					if light.bottom() <= TOWER_TOP + 0.5 and light.x > 27.0 * T:
						best = maxf(best, (light.x + light.w) / T)
	_check(best < CHAMBER_X - 2, "удар пузом із вежі + ривок без натягу: найдалі до x %.1f (камера з %d)"
			% [best, CHAMBER_X])


## Легкий сам на острів чи в колодязь без піраміди: зі сходинки h 2, сходинки h 4 чи уступу h 6 біжить ліворуч,
## стрибає (або сходить без стрибка) і ривком тягнеться до острова. До стіни зі стелі це був обхід: зі сходинки h 2
## і уступу правим краєм тіла дотягувався до краю острова (колонка 5), і піраміда ставала непотрібною. Стіна в колонці
## 9 до h 4: хто летить на висоті острова, впирається в неї. Перебір: 9 стартів × момент стрибка (без стрибка, 0–19) ×
## крок польоту ривка (без ривка, 0–44). Важкий далеко, під канатом, щоб легкий не відштовхнувся від його голови.
func _test_light_island_dash() -> void:
	var tries := 0
	var hit := ""
	var starts := [[13.2, FLOOR - 2 * T], [13.5, FLOOR - 2 * T], [13.8, FLOOR - 2 * T], [14.2, ISLAND_TOP],
			[14.5, ISLAND_TOP], [14.8, ISLAND_TOP], [15.2, U_TOP], [15.5, U_TOP], [15.8, U_TOP]]
	for st: Array in starts:
		for j in range(-1, 20):
			for d in range(-1, 45):
				tries += 1
				if _light_reaches_island(st[0] * T, st[1], j, d):
					hit = "старт x %.1f h %.0f, стрибок %d, ривок %d" % [st[0], (FLOOR - st[1]) / T, j, d]
					break
			if hit != "":
				break
		if hit != "":
			break
	_check(hit == "", "легкий без піраміди острова не дістає: біг + стрибок + ривок (%d спроб) %s" % [tries, hit])


## Одна спроба: легкий стоїть на (cx, bottom), біжить ліворуч, стрибає на кроці j (-1 — сходить без стрибка), тримає
## стрибок і робить ривок ліворуч на кроці польоту d (-1 — без ривка). true — став на острів чи в колодязь.
func _light_reaches_island(cx: float, bottom: float, j: int, d: int) -> bool:
	var w := _ready()
	var light := w.players[Sim.LIGHT]
	_place(w.players[Sim.HEAVY], 33.0 * T, FLOOR)
	_place(light, cx, bottom)
	_run(w, 4)
	var air := -1
	for i in 240:
		if air >= 0:
			air += 1
		elif not light.on_ground:
			air = 0
		w.step([IDLE, {"move_x": -1.0, "jump": j >= 0 and i >= j, "dash": air == d}])
		if air > 0 and light.on_ground:
			return light.x < 6.0 * T and light.bottom() < FLOOR - 0.5
		# Нижче острова й праворуч від нього — вище вже не злетить
		if light.vy > 0.0 and light.bottom() > ISLAND_TOP + 0.5 and light.x > 6.0 * T:
			return false
	return false


## Ящик ніколи не покидає колодязь v: стінки врівень з верхом v, а вгорі v буває, лише коли обоє на u.
## Легкий у колодязі штовхає ящик в обидва боки — він лишається на v.
func _test_crate_stays() -> void:
	var w := _ready()
	var light := w.players[Sim.LIGHT]
	var c := w.crates[0]
	_place(light, 3.5 * T, FLOOR)
	_run(w, 20)
	for dir in [-1.0, 1.0, -1.0]:
		for i in 200:
			w.step([IDLE, {"move_x": dir}])
	_check(c.x >= 2.0 * T - 0.5 and c.x + c.w <= 4.0 * T + 0.5 and absf(c.bottom() - FLOOR) < 0.5,
			"легкий у колодязі штовхає ящик — той лишається на v")
	# Обоє на u: v угорі з ящиком, на острові нікого — зіштовхнути нікому
	var b := _ready()
	_place(b.players[Sim.HEAVY], 18.0 * T, U_TOP)
	_place(b.players[Sim.LIGHT], 20.0 * T, U_TOP)
	_run(b, 200)
	_check(b.lift_offset[0] == R and absf(b.crates[0].bottom() - ISLAND_TOP) < 0.5,
			"обоє на u: v угорі врівень з островом, ящик на ній")


# --- Детермінізм -------------------------------------------------------------

func _test_determinism() -> void:
	print("\n## Детермінізм")
	var script := func(t: int) -> Array:
		return [{"move_x": 1.0 if (t / 70) % 3 != 1 else -1.0, "move_y": 0.0, "jump": t % 45 < 14,
				"bump": t % 173 < 2, "action": (t / 200) % 2 == 1, "ability": false},
				{"move_x": -1.0 if (t / 90) % 2 == 0 else 1.0, "move_y": 0.0, "jump": t % 31 < 9,
				"bump": false, "action": t % 300 < 20, "ability": false, "dash": t % 57 < 2}]
	var a := _sim()
	var b := _sim()
	var moved := 0
	for t in 2000:
		a.step(script.call(t))
		b.step(script.call(t))
		moved += a.events.filter(func(e): return e.type == "lift_start").size()
	_check(_snapshot(a) == _snapshot(b), "два прогони з тим самим вводом — той самий стан (ліфт рушав %d раз)" % moved)


# --- Допоміжне -----------------------------------------------------------

func _sim() -> Sim:
	return Sim.new(Rooms.load_room(room))


## Кімната в стані після старту: ящик лежить на v унизу, порожня u вгорі (замість 150 кроків осідання).
func _ready() -> Sim:
	var w := _sim()
	w.lift_offset[0] = -R
	w.lift_prev[0] = -R
	_place(w.crates[0], 2.0 * T + T / 2.0, FLOOR)
	_run(w, 3)
	return w


func _room(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


func _on_tower(p: Sim.Player) -> bool:
	return p.on_ground and p.x + p.w > TOWER_X * T and absf(p.bottom() - TOWER_TOP) < 0.5


## Стоїть на платформі ліфта (ногами на її верху).
func _on_lift(w: Sim, p: Sim.Body) -> bool:
	for i in w.lift_offset.size():
		for side in 2:
			var r := w.lift_rect(i, side)
			if absf(p.bottom() - r.position.y) < 0.5 and p.x + p.w > r.position.x and p.x < r.end.x:
				return true
	return false


## Тримає стрибок і стрибає знову, щойно приземлився (move_x — куди кермує). Повертає найвищу точку ніг (y).
func _hop(w: Sim, p: Sim.Player, steps: int, move_x := 0.0) -> float:
	var top := p.bottom()
	for i in steps:
		var inp := [IDLE, IDLE]
		inp[p.id] = {"move_x": move_x, "jump": p.on_ground or p.vy < 0.0}
		w.step(inp)
		top = minf(top, p.bottom())
	return top


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
	return {"move_x": move, "jump": false, "bump": false, "action": false, "ability": false}


func _walk_to(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		inp[p.id] = _walk(p, cx)
		w.step(inp)
		if absf(p.x + p.w / 2 - cx) < 0.5 and absf(p.vx) < 1.0 and p.on_ground:
			break
	_run(w, 5)


## Герой іде до cx; уперся (сходинка, напарник) або попереду яма — підстрибує.
func _run_to(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		var step_in := _walk(p, cx)
		var far := absf(cx - (p.x + p.w / 2)) > 8.0
		var dir := signf(cx - (p.x + p.w / 2))
		var ahead := p.x + p.w + 4.0 if dir > 0.0 else p.x - 4.0
		var gap := not w.level.solid_at(floori(ahead / T), floori((p.bottom() + 1.0) / T)) \
				and p.on_crate == -1 and p.standing_on == -1 and not _on_lift(w, p)
		var stuck := absf(p.moved_x) < 0.05
		step_in.jump = (p.on_ground and far and (stuck or gap)) or (not p.on_ground and p.vy < 0.0)
		inp[p.id] = step_in
		w.step(inp)
		if absf(p.x + p.w / 2 - cx) < 0.5 and absf(p.vx) < 1.0 and p.on_ground:
			break
	_run(w, 5)


## Легкий відходить убік від важкого і застрибує йому на голову, стає по центру.
func _light_onto_head(w: Sim) -> void:
	var heavy := w.players[0]
	var light := w.players[1]
	for i in 400:
		var hc := heavy.x + heavy.w / 2
		var lc := light.x + light.w / 2
		if light.standing_on == heavy.id:
			if absf(lc - hc) < 1.0:
				break
			w.step([IDLE, _walk(light, hc)])
			continue
		var l_in := _walk(light, hc)
		if not light.on_ground or light.bottom() < heavy.y + 1.0:
			l_in.jump = true
		elif absf(hc - lc) < 20.0:
			l_in.jump = true
			l_in.move_x = 0.0
		else:
			var from := hc - 22.0 if lc < hc else hc + 22.0
			l_in = _walk(light, from)
			l_in.jump = absf(lc - from) < 2.0
		w.step([IDLE, l_in])
	_run(w, 10)


## Ставить тіло центром у cx ногами на bottom.
func _place(p: Sim.Body, cx: float, bottom: float) -> void:
	p.x = cx - p.w / 2
	p.y = bottom - p.h - 0.5
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.on_ground = false
	p.standing_on = -1


func _run(w: Sim, n: int) -> void:
	for i in n:
		w.step([IDLE, IDLE])


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(p): return p.to_array()), w.crates.map(func(c): return c.to_array()),
			w.level.tiles, w.star_taken, w.completed, w.world_state()])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
