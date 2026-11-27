extends SceneTree
## Таблиця досяжності: скільки тайлів угору й уперед дає кожна дія та комбінація героїв.
## Єдине джерело чисел для ручного дизайну кімнат і майбутнього генератора/розв'язувача (етап 4).
## Усі числа — з реальної симуляції Sim крок за кроком на чистих тестових картах,
## за найкращого керування (розбіг, утримання стрибка, перебір моменту натискання).
##
## Якщо тест упав після зміни фізики — онови docs/design/reach.md (і очікування в EXPECT нижче).
##
## Запуск: godot --headless --path . --script res://tests/test_reach.gd (або tools/test.sh)
##
## Одиниці: тайли. «Висота» — найвища точка ніг над підлогою, з якої почали.
## «Уступ» — найвища ціла стіна, на верх якої реально стаєш (перевіряється картою з уступом).
## «Прірва» — найширша ціла прірва, яку перелітаєш і стаєш на тому боці (перевіряється картою).
##
## Підкидна дошка: висоти — від підлоги, на якій стоїть дошка (піднятий край на 1 тайл вище).

const T := LevelData.TILE
const COLS := 80
const AIR := 24           # рядків повітря над підлогою
const F := AIR + 1        # рядок, де починається підлога
const FLOOR_Y := F * T    # верх підлоги в одиницях
const WALL := 40          # колонка, де починається уступ або прірва
const TOL := 0.2          # допуск для дробових чисел, тайли

## Очікування (виміряні значення). float — з допуском TOL, int і bool — точно.
const EXPECT := {
	# 1–2. Стрибки
	"heavy.height": 2.3,
	"heavy.ledge": 2,
	# Плейтест 1: біг сповільнено на ~20% — горизонтальні дальності менші (було 2.4 / 2 / 3)
	"heavy.run_dist": 1.9,
	"heavy.gap_stand": 1,
	"heavy.gap_run": 2,
	"light.height": 3.4,
	"light.ledge": 3,
	"light.run_dist": 3.9, # було 4.8 / 4 / 5
	"light.gap_stand": 3,
	"light.gap_run": 4,
	"heavy_bell_hands.height": 2.3,
	# 3–5. Стоси
	"heavy_carry.height": 1.4,
	"heavy_carry.ledge": 1,
	"light_carry.height": 1.0,
	"pyramid.height": 4.6,
	"pyramid.ledge": 4,
	# З голови напарника в повітрі поштовх слабший (Sim.AIR_PUSH_MULT, BUMP_AIR_MULT): «в стрибку»
	# трохи вище, ніж стоячи, але уступ 5 (з гирі — 6) не бере
	"pyramid_jump.height": 4.8,
	"pyramid_jump.ledge": 4,
	"light_bell.height": 4.3,
	"light_bell.ledge": 4,
	"heavy_bell.height": 3.2,
	"heavy_bell.ledge": 3,
	"heavy_carry_bell.height": 2.3,
	"heavy_carry_bell.ledge": 2,
	"pyramid_bell.height": 5.4,
	"pyramid_bell.ledge": 5,
	"pyramid_jump_bell.height": 5.7,
	"pyramid_jump_bell.ledge": 5,
	# Ящик (P3) — опора рівно в тайл (гиря 14/16 тайла), тож усе з ящика трохи вище, ніж з гирі
	"light_crate.height": 4.4,
	"light_crate.ledge": 4,
	"heavy_crate.height": 3.3,
	"heavy_crate.ledge": 3,
	"heavy_carry_crate.height": 2.4,
	"heavy_carry_crate.ledge": 2,
	"pyramid_crate.height": 5.6,
	"pyramid_crate.ledge": 5,
	"pyramid_jump_crate.height": 5.8,
	"pyramid_jump_crate.ledge": 5,
	# Стос «гиря на ящику» (важкий скидає гирю в стрибку над ящиком): опора 30/16 ≈ 1.9 тайла.
	# Піраміда на стосі бере уступ 6 — територію кидка й дошки; батіг на важкого на стосі — теж 6
	"stack.heavy.height": 4.2,
	"stack.heavy.ledge": 4,
	"stack.light.height": 5.3,
	"stack.light.ledge": 5,
	"stack.pyramid.height": 6.4,
	"stack.pyramid.ledge": 6,
	"stack.pyramid_jump.height": 6.7,
	"stack.pyramid_jump.ledge": 6,
	"stack.whip.ledge": 6,
	# 6. Удар пузом
	"bump.ground.height": 3.4,
	"bump.ground.dist": 11.7,
	"bump.head.height": 4.6,
	"bump.head.dist": 12.7,
	"bump.head_bell.height": 5.4,
	"bump.head_bell.dist": 13.3,
	"bump.head_jump.height": 4.8,
	"bump.ground.gap": 11,
	"bump.head.gap": 12,
	"bump.ground.ledge": 3,
	"bump.head.ledge": 4,
	# 7. Прицільний кидок
	"throw.up.height": 8.2,
	"throw.up_bell.height": 9.1,
	"throw.default.dist": 14.9,
	"throw.default_passive.dist": 14.6,
	"throw.up_passive.height": 8.2,
	"throw.best.dist": 15.7,
	"throw.back.dist": 15.7,
	"throw.ledge_at_2": 8,
	"throw.ledge_at_4": 8,
	"throw.ledge_at_6": 7,
	# 8. Батіг
	"whip.reach_x": 3.9, # було 4.0: удар з руки, дальність від центру легкого (цілі кроки від руки)
	"whip.reach_up": 3.8,
	"whip.reach_diag": 2.6, # було 2.7: те саме
	"whip.ledge_stand": 4,
	"whip.ledge_jump": 4, # було 7: напарника в польоті батіг не тягне, тож як стоячи
	"whip.ledge_bell": 5,
	"whip.gap": 3,
	"whip.gap_edge": 5, # P4: обоє звисають над прірвою, скільки стоять (легкий до 8.5, важкий до 11.5 од.)
	"whip.ledge_carry": 4, # P4: важкий з гирею в руках — як без неї
	"whip.ledge_crate": 4, # P4: ящик з підлоги на уступ (у польоті ящик теж ловиться)
	# 9. Пасивні правила
	"tunnel.light_1": true,
	"tunnel.heavy_1": false,
	"tunnel.heavy_2": true,
	"run.heavy": 4.5, # плейтест 1: було 5.5
	"run.light": 6.6, # було 8.2
	"push.light_pushes_heavy": 0.33,
	"push.heavy_pushes_light": 4.3,
	"push.heavy_pushes_crate": 2.25,
	"push.light_pushes_crate": 0.33,
	# 10. Підкидна дошка (висоти від підлоги; цикл — номер підкидання цього героя)
	"seesaw.jump_on.heavy": 2.0,
	"seesaw.jump_on.heavy_timed": 2.8,
	"seesaw.heavy_drop_23.light": 3.5,
	"seesaw.heavy_drop_23.light_timed": 4.1,
	"seesaw.heavy_drop_32.light": 5.2,
	"seesaw.heavy_drop_32.light_timed": 5.8,
	"seesaw.heavy_drop_50.light": 8.5,
	"seesaw.heavy_drop_50.light_timed": 9.1,
	"seesaw.bell_drop.light": 5.4,
	"seesaw.bell_drop.light_timed": 6.0,
	"seesaw.crate_drop_70.light": 12.1, # P4, «Противага»: ящик з помосту h 7 на піднятий край
	"seesaw.crate_drop_70.light_timed": 12.7,
	"seesaw.duo.light": [5.0, 6.4, 7.6, 8.8, 10.0, 11.2, 12.5, 13.7, 14.9, 16.1, 16.4, 16.4, 16.4, 16.4, 16.4, 16.4],
	"seesaw.duo.heavy": [2.8, 3.6, 4.2, 4.8, 5.4, 6.0, 6.7, 7.3, 7.9, 8.5, 9.1, 9.3, 9.3, 9.3, 9.3, 9.3],
	"seesaw.cap.light": 16.4,
	"seesaw.cap.heavy": 9.3,
	"seesaw.duo.cycles_to_6": 2,
	"seesaw.duo.cycles_to_8": 4,
	"seesaw.duo.cycles_to_10": 5,
	"seesaw.duo.cycles_to_12": 7,
	"seesaw.duo.heavy_cycles_to_6": 6,
	"seesaw.duo.heavy_cycles_to_8": 10,
	"seesaw.none.light_max": 2.9,
	"seesaw.none.heavy_max": 2.0,
	"seesaw.light_only.light_max": 3.5,
	"seesaw.light_only.heavy_max": 2.0,
	"seesaw.heavy_only.light_max": 4.4,
	"seesaw.heavy_only.heavy_max": 2.8,
	# 11. Ривок легкого (RB)
	# Плейтест 1: ривок 4 тайли (було 2.5) поверх повільнішого бігу. Було (старі біг і ривок):
	# dist 2.5, run_dist 7.3, gap_stand 6, gap_run 8, ledge_gap 7, bump.ground 11.7 / 11
	"dash.dist": 4.0,
	"dash.rise": 0.0,
	"dash.run_dist": 7.9,
	"dash.gap_stand": 7,
	"dash.gap_run": 8,
	"dash.ledge_gap": 8,
	# Після кидка й удару з голови ривок далі не несе: швидкість там і так вища за бігову, ривок її
	# гасить, а на спуску ще й не тримає висоту (ривок «б») — найкраще без ривка. Після удару з землі
	# ривок (4 тайли, ≈349 од./с) додає менше тайла
	"dash.bump.ground.dist": 12.1,
	"dash.bump.ground.gap": 12,
	"dash.bump.head.gap": 12,
	"dash.throw.default.dist": 14.9,
	"dash.throw.best.dist": 16.0, # ривок на спуску без завмирання: +0.3 тайла до кидка без ривка
}

var failures := 0
var _levels := {} # кеш розібраних карт: текст карти → LevelData


func _init() -> void:
	print("Таблиця досяжності (тайли)")
	_group_jumps()
	_group_stacks()
	_group_bump()
	_group_throw()
	_group_whip()
	_group_passive()
	_group_seesaw()
	_group_dash()
	_check_reach_table_copy()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Абстрактна модель генератора P5 бере числа з ReachTable.VALUES — копії EXPECT. Копія має збігатися дослівно.
func _check_reach_table_copy() -> void:
	print("\n## Копія таблиці для генератора (scripts/gen/reach_table.gd)")
	var bad := 0
	for key: String in EXPECT:
		if not ReachTable.VALUES.has(key) or str(ReachTable.VALUES[key]) != str(EXPECT[key]):
			bad += 1
			printerr("  ✗ ReachTable.VALUES[%s] не збігається з EXPECT" % key)
	for key: String in ReachTable.VALUES:
		if not EXPECT.has(key):
			bad += 1
			printerr("  ✗ ReachTable.VALUES має зайвий ключ %s" % key)
	failures += bad
	if bad == 0:
		print("  ✓ ReachTable.VALUES == EXPECT (%d ключів)" % EXPECT.size())


# --- Групи -----------------------------------------------------------------

func _group_jumps() -> void:
	print("\n## 1–2. Стрибки")
	for id in 2:
		var who: String = ["heavy", "light"][id]
		var title: String = ["Важкий", "Легкий"][id]
		var r := _run_jump(id)
		_row(who + ".height", title + ": висота стрибка (з місця = з розбігу)", _stack_height(S_LIGHT if id == 1 else S_HEAVY))
		_row(who + ".ledge", title + ": найвищий уступ", _stack_ledge(S_LIGHT if id == 1 else S_HEAVY))
		_row(who + ".run_dist", title + ": дальність стрибка з розбігу (по рівному)", r.dist)
		_row(who + ".gap_stand", title + ": найширша прірва з місця", _max_gap(id, false))
		_row(who + ".gap_run", title + ": найширша прірва з розбігу", _max_gap(id, true))
	_row("heavy_bell_hands.height", "Важкий з гирею в руках: висота стрибка", _stack_height(S_HEAVY_BELL_HANDS))


func _group_stacks() -> void:
	print("\n## 3–5. Стоси (носіння, піраміда, гиря, ящик)")
	var rows := [
		[S_HEAVY_CARRY, "heavy_carry", "Важкий з легким на голові: стрибок важкого"],
		[S_LIGHT_CARRY, "light_carry", "Легкий з важким на голові: стрибок легкого"],
		[S_PYRAMID, "pyramid", "Піраміда: легкий стрибає з голови важкого, що стоїть"],
		[S_PYRAMID_JUMP, "pyramid_jump", "Піраміда в стрибку: важкий стрибає з легким, легкий відштовхується в найкращий момент"],
		[S_LIGHT_BELL, "light_bell", "Легкий з гирі"],
		[S_HEAVY_BELL, "heavy_bell", "Важкий з гирі"],
		[S_HEAVY_CARRY_BELL, "heavy_carry_bell", "Важкий на гирі з легким на голові: стрибок важкого"],
		[S_PYRAMID_BELL, "pyramid_bell", "Піраміда на гирі: важкий на гирі, легкий стрибає з його голови"],
		[S_PYRAMID_JUMP_BELL, "pyramid_jump_bell", "Піраміда в стрибку з гирі"],
		[S_LIGHT_CRATE, "light_crate", "Легкий з ящика"],
		[S_HEAVY_CRATE, "heavy_crate", "Важкий з ящика"],
		[S_HEAVY_CARRY_CRATE, "heavy_carry_crate", "Важкий на ящику з легким на голові: стрибок важкого"],
		[S_PYRAMID_CRATE, "pyramid_crate", "Піраміда на ящику: важкий на ящику, легкий стрибає з його голови"],
		[S_PYRAMID_JUMP_CRATE, "pyramid_jump_crate", "Піраміда в стрибку з ящика"],
		[S_HEAVY_STACK, "stack.heavy", "Важкий зі стосу «гиря на ящику»"],
		[S_LIGHT_STACK, "stack.light", "Легкий зі стосу «гиря на ящику»"],
		[S_PYRAMID_STACK, "stack.pyramid", "Піраміда на стосі: важкий на гирі на ящику, легкий з його голови"],
		[S_PYRAMID_JUMP_STACK, "stack.pyramid_jump", "Піраміда в стрибку зі стосу"],
	]
	for r in rows:
		_row(r[1] + ".height", r[2] + " — висота", _stack_height(r[0]))
		# Важкий на голові легкого ширший за нього: біля стіни не поставиш, а уступ і так нижчий за 1.5
		if r[0] != S_LIGHT_CARRY:
			_row(r[1] + ".ledge", r[2] + " — уступ", _stack_ledge(r[0]))
	_row("stack.whip.ledge", "Батіг: легкий нагорі, важкий стоїть на стосі «гиря на ящику» — найвищий уступ",
			_whip_max_ledge(W_STACK))


func _group_bump() -> void:
	print("\n## 6. Удар пузом (легкий тримає стрибок і кермує вперед)")
	var g := _bump_run(B_GROUND, WALL * T, 0, 0)
	_row("bump.ground.height", "З землі — висота піку", g.peak)
	_row("bump.ground.dist", "З землі — дальність (центр легкого, до підлоги)", g.dist)
	var h := _bump_run(B_HEAD, WALL * T, 0, 0)
	_row("bump.head.height", "З голови важкого — висота піку", h.peak)
	_row("bump.head.dist", "З голови важкого — дальність до підлоги", h.dist)
	var hb := _bump_run(B_HEAD_BELL, WALL * T, 0, 0)
	_row("bump.head_bell.height", "З голови важкого на гирі — висота піку", hb.peak)
	_row("bump.head_bell.dist", "З голови важкого на гирі — дальність до підлоги", hb.dist)
	var best_jump := {"peak": 0.0, "t": 0}
	for t in range(0, 40):
		var j := _bump_run(B_HEAD_JUMP, WALL * T, 0, 0, t)
		if j.launched and j.peak > best_jump.peak:
			best_jump = {"peak": j.peak, "t": t}
	_row("bump.head_jump.height", "З голови важкого в стрибку (удар у найкращий момент, крок %d) — висота" % best_jump.t,
			best_jump.peak)
	_row("bump.ground.gap", "З землі — найширша прірва (легкий на краю)", _bump_max_gap(B_GROUND))
	_row("bump.head.gap", "З голови важкого — найширша прірва (важкий на краю)", _bump_max_gap(B_HEAD))
	_row("bump.ground.ledge", "З землі — найвищий уступ", _bump_max_ledge(B_GROUND))
	_row("bump.head.ledge", "З голови важкого — найвищий уступ", _bump_max_ledge(B_HEAD))


func _group_throw() -> void:
	print("\n## 7. Прицільний кидок (легкий з голови важкого, тримає стрибок і кермує в бік кидка)")
	var v := _throw_run(Vector2(0.0, -1.0), false, 0, 0)
	_row("throw.up.height", "Вертикально — висота піку", v.peak)
	var vb := _throw_run(Vector2(0.0, -1.0), true, 0, 0)
	_row("throw.up_bell.height", "Вертикально, важкий на гирі — висота піку", vb.peak)
	var d45 := _throw_run(Vector2(1.0, -1.0).normalized(), false, 0, 0)
	_row("throw.default.dist", "Без стіка (45° вперед) — дальність", d45.dist)
	var passive := _throw_run(Vector2(1.0, -1.0).normalized(), false, 0, 0, true)
	_row("throw.default_passive.dist", "Без стіка, легкий нічого не тисне — дальність", passive.dist)
	var vp := _throw_run(Vector2(0.0, -1.0), false, 0, 0, true)
	_row("throw.up_passive.height", "Вертикально, легкий не тримає стрибок — висота піку", vp.peak)
	var best := {"dist": 0.0, "deg": 0}
	for deg in range(12, 90):
		var a := deg_to_rad(float(deg))
		var r := _throw_run(Vector2(cos(a), -sin(a)), false, 0, 0)
		if r.dist > best.dist:
			best = {"dist": r.dist, "deg": deg}
	_row("throw.best.dist", "Найкращий кут (%d°) — дальність" % best.deg, best.dist)
	var a_best := deg_to_rad(float(best.deg))
	var back := _throw_run(Vector2(-cos(a_best), -sin(a_best)), false, 0, 0)
	_row("throw.back.dist", "За спину (той самий кут) — дальність", back.dist)
	for n in [2, 4, 6]:
		_row("throw.ledge_at_%d" % n, "Уступ на відстані %d тайлів від центру важкого — найвищий" % n, _throw_max_ledge(n))


func _group_whip() -> void:
	print("\n## 8. Батіг (легкий стоїть на опорі; ціль — важкий)")
	_row("whip.reach_x", "Горизонтально — найбільший зазор між тілами", _whip_reach(Vector2(1, 0)))
	_row("whip.reach_up", "Вертикально вгору — зазор між головою легкого й ногами важкого", _whip_reach(Vector2(0, -1)))
	_row("whip.reach_diag", "Діагональ — однаковий зазор по кожній осі", _whip_reach(Vector2(1, -1)))
	_row("whip.ledge_stand", "Уступ: легкий нагорі, важкий стоїть на підлозі — найвищий", _whip_max_ledge(W_STAND))
	_row("whip.ledge_jump", "Уступ: важкий підстрибує — найвищий (у польоті не тягне)", _whip_max_ledge(W_JUMP))
	_row("whip.ledge_bell", "Уступ: важкий стоїть на гирі — найвищий", _whip_max_ledge(W_BELL))
	_row("whip.gap", "Найширша прірва, через яку легкий перетягує важкого", _whip_max_gap())
	_row("whip.gap_edge", "Те саме, коли обоє звисають над краями прірви", _whip_max_gap(true))
	_row("whip.ledge_carry", "Уступ: важкий стоїть на підлозі з гирею в руках — найвищий", _whip_max_ledge(W_CARRY))
	_row("whip.ledge_crate", "Уступ: легкий нагорі витягує ящик з підлоги — найвищий", _whip_crate_max_ledge())


func _group_passive() -> void:
	print("\n## 9. Пасивні правила")
	_row("tunnel.light_1", "Прохід заввишки 1 тайл: легкий пролазить", _tunnel(1, 1))
	_row("tunnel.heavy_1", "Прохід заввишки 1 тайл: важкий пролазить", _tunnel(0, 1))
	_row("tunnel.heavy_2", "Прохід заввишки 2 тайли: важкий пролазить", _tunnel(0, 2))
	_row("run.heavy", "Біг важкого, тайлів/с", _run_speed(0))
	_row("run.light", "Біг легкого, тайлів/с", _run_speed(1))
	_row("push.light_pushes_heavy", "Легкий пхає важкого, тайлів/с", _push_speed(1))
	_row("push.heavy_pushes_light", "Важкий штовхає легкого, тайлів/с", _push_speed(0))
	_row("push.heavy_pushes_crate", "Важкий штовхає ящик, тайлів/с", _push_crate_speed(0))
	_row("push.light_pushes_crate", "Легкий зсуває ящик, тайлів/с", _push_crate_speed(1))


# --- Карти й допоміжне ----------------------------------------------------

## Порожня кімната: стіни з боків, підлога в рядках F і F+1.
func _grid() -> Array[String]:
	var g: Array[String] = []
	g.append("#".repeat(COLS))
	for r in AIR:
		g.append("#" + ".".repeat(COLS - 2) + "#")
	g.append("#".repeat(COLS))
	g.append("#".repeat(COLS))
	return g


func _put_char(g: Array[String], x: int, y: int, ch: String) -> void:
	g[y] = g[y].substr(0, x) + ch + g[y].substr(x + 1)


func _fill(g: Array[String], x0: int, x1: int, y0: int, y1: int, ch: String) -> void:
	for y in range(y0, y1 + 1):
		g[y] = g[y].substr(0, x0) + ch.repeat(x1 - x0 + 1) + g[y].substr(x1 + 1)


## Уступ заввишки h тайлів від колонки WALL праворуч.
func _add_ledge(g: Array[String], h: int) -> void:
	if h > 0:
		_fill(g, WALL, COLS - 2, F - h, F - 1, "#")


## Прірва шириною n тайлів від колонки WALL (наскрізь, падіння за край рівня).
func _add_pit(g: Array[String], n: int) -> void:
	if n > 0:
		_fill(g, WALL, WALL + n - 1, F, F + 1, ".")


## Збирає Sim. Гиря лежить у клітинці bell_cell; (-1, -1) — у руках важкого.
## За замовчуванням гиря відкладена в лівий кут, щоб не впливала.
func _make(g: Array[String], bell_cell := Vector2i(1, F - 1)) -> Sim:
	_put_char(g, 3, F - 1, "1")
	_put_char(g, 5, F - 1, "2")
	if bell_cell.x >= 0:
		_put_char(g, bell_cell.x, bell_cell.y, "W")
	# Карти без афіш Sim не змінює, тож розібраний рівень можна ділити між прогонами (так тест утричі швидший)
	var key := "\n".join(g)
	if not _levels.has(key):
		_levels[key] = LevelData.parse(PackedStringArray(g))
	return Sim.new(_levels[key])


func _in(mx := 0.0, my := 0.0, jump := false, bump := false, action := false, ability := false,
		dash := false) -> Dictionary:
	return {"move_x": mx, "move_y": my, "jump": jump, "bump": bump, "action": action, "ability": ability,
			"dash": dash}


func _settle(w: Sim, n := 20) -> void:
	for i in n:
		w.step([_in(), _in()])


## Ставить героя лівим краєм у x так, щоб ноги були на висоті bottom (далі _settle).
func _place(p: Sim.Player, x: float, bottom: float) -> void:
	p.x = x
	p.y = bottom - p.h
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


## Ставить rider на голову base по центру.
func _on_head(w: Sim, rider: Sim.Player, base: Sim.Player) -> void:
	_place(rider, base.x + (base.w - rider.w) / 2, base.y - 1.0)
	_settle(w)


func _cx(p: Sim.Body) -> float:
	return p.x + p.w / 2


func _tiles(units: float) -> float:
	return units / T


# --- 1–5. Стрибки й стоси ------------------------------------------------------

enum {S_LIGHT, S_HEAVY, S_HEAVY_BELL_HANDS, S_HEAVY_CARRY, S_LIGHT_CARRY, S_PYRAMID, S_PYRAMID_JUMP,
		S_LIGHT_BELL, S_HEAVY_BELL, S_HEAVY_CARRY_BELL, S_PYRAMID_BELL, S_PYRAMID_JUMP_BELL,
		S_LIGHT_CRATE, S_HEAVY_CRATE, S_HEAVY_CARRY_CRATE, S_PYRAMID_CRATE, S_PYRAMID_JUMP_CRATE,
		S_LIGHT_STACK, S_HEAVY_STACK, S_PYRAMID_STACK, S_PYRAMID_JUMP_STACK}

const BELL_STACKS := [S_LIGHT_BELL, S_HEAVY_BELL, S_HEAVY_CARRY_BELL, S_PYRAMID_BELL, S_PYRAMID_JUMP_BELL]
const CRATE_STACKS := [S_LIGHT_CRATE, S_HEAVY_CRATE, S_HEAVY_CARRY_CRATE, S_PYRAMID_CRATE, S_PYRAMID_JUMP_CRATE]
## Стос «гиря на ящику»: ящик притиснутий до стіни, гиря лежить на ньому
const PROP_STACKS := [S_LIGHT_STACK, S_HEAVY_STACK, S_PYRAMID_STACK, S_PYRAMID_JUMP_STACK]
const LIGHT_JUMPS := [S_LIGHT, S_LIGHT_CARRY, S_PYRAMID, S_PYRAMID_JUMP, S_LIGHT_BELL, S_PYRAMID_BELL,
		S_PYRAMID_JUMP_BELL, S_LIGHT_CRATE, S_PYRAMID_CRATE, S_PYRAMID_JUMP_CRATE, S_LIGHT_STACK,
		S_PYRAMID_STACK, S_PYRAMID_JUMP_STACK]
const TIMED_STACKS := [S_PYRAMID_JUMP, S_PYRAMID_JUMP_BELL, S_PYRAMID_JUMP_CRATE, S_PYRAMID_JUMP_STACK]


## Стос притиснутий правим краєм до x = WALL·T (там стіна уступу, якщо ledge_h > 0).
func _stack_sim(kind: int, ledge_h: int) -> Sim:
	var g := _grid()
	_add_ledge(g, ledge_h)
	var bell_cell := Vector2i(1, F - 1)
	if kind in BELL_STACKS:
		bell_cell = Vector2i(WALL - 1, F - 1)
	elif kind == S_HEAVY_BELL_HANDS:
		bell_cell = Vector2i(-1, -1)
	if kind in CRATE_STACKS or kind in PROP_STACKS:
		_put_char(g, WALL - 1, F - 1, "O") # ящик притиснутий до стіни уступу
	var w := _make(g, bell_cell)
	var heavy := w.players[0]
	var light := w.players[1]
	var right := WALL * T - 0.01
	var bottom := float(FLOOR_Y)
	if kind in PROP_STACKS:
		_bell_on_crate(w)
		right = w.bell.x + w.bell.w
		bottom = w.bell.y
	elif kind in BELL_STACKS:
		right = w.bell.x + w.bell.w
		bottom = w.bell.y
	elif kind in CRATE_STACKS:
		right = w.crates[0].x + w.crates[0].w
		bottom = w.crates[0].y
	match kind:
		S_LIGHT, S_LIGHT_BELL, S_LIGHT_CRATE, S_LIGHT_STACK:
			_place(heavy, 6 * T, FLOOR_Y)
			_place(light, right - light.w, bottom)
			_settle(w)
		S_HEAVY, S_HEAVY_BELL, S_HEAVY_BELL_HANDS, S_HEAVY_CRATE, S_HEAVY_STACK:
			_place(light, 6 * T, FLOOR_Y)
			_place(heavy, right - heavy.w, bottom)
			_settle(w)
		S_LIGHT_CARRY:
			_place(light, right - light.w, bottom)
			_settle(w)
			_on_head(w, heavy, light)
		_:
			_place(heavy, right - heavy.w, bottom)
			_settle(w)
			_on_head(w, light, heavy)
	return w


## Кладе гирю на перший ящик (по центру, впритул правими краями не виходить: гиря вужча) і чекає, поки ляже.
## У грі так само: важкий стрибає над ящиком і скидає гирю з-під ніг.
func _bell_on_crate(w: Sim) -> void:
	var c: Sim.Crate = w.crates[0]
	var b := w.bell
	b.holder = -1
	b.x = c.x + (c.w - b.w) / 2
	b.y = c.y - b.h - 0.5
	b.vx = 0.0
	b.vy = 0.0
	b.prev_x = b.x
	b.prev_y = b.y
	b.air_top_y = b.y
	b.on_ground = false
	b.standing_on = -1
	_settle(w, 5)


## Висота ніг стрибуна над підлогою і чи став він на уступ ledge_h.
## t_light — на якому кроці відштовхується легкий у «піраміді в стрибку» (важкий стрибає на кроці 0).
func _stack_jump(kind: int, ledge_h: int, t_light := 0) -> Dictionary:
	var w := _stack_sim(kind, ledge_h)
	var heavy := w.players[0]
	var light := w.players[1]
	var jumper := light if kind in LIGHT_JUMPS else heavy
	var mx := 1.0 if ledge_h > 0 else 0.0
	var target := FLOOR_Y - ledge_h * T
	var best := jumper.bottom()
	var on_ledge := false
	for i in 150:
		var hin := _in()
		var lin := _in()
		if kind in TIMED_STACKS:
			hin = _in(mx, 0.0, true)
			lin = _in(mx, 0.0, i >= t_light)
		elif jumper == light:
			lin = _in(mx, 0.0, true)
		else:
			hin = _in(mx, 0.0, true)
		w.step([hin, lin])
		best = minf(best, jumper.bottom())
		if ledge_h > 0 and jumper.on_ground and absf(jumper.bottom() - target) < 0.01:
			on_ledge = true
	return {"height": _tiles(FLOOR_Y - best), "on_ledge": on_ledge}


func _stack_height(kind: int) -> float:
	if kind in TIMED_STACKS:
		var best := 0.0
		for t in range(0, 40):
			best = maxf(best, _stack_jump(kind, 0, t).height)
		return best
	return _stack_jump(kind, 0).height


func _stack_ledge(kind: int) -> int:
	var best := 0
	for h in range(1, 20):
		var ok := false
		if kind in TIMED_STACKS:
			for t in range(0, 40):
				if _stack_jump(kind, h, t).on_ledge:
					ok = true
					break
		else:
			ok = _stack_jump(kind, h).on_ledge
		if not ok:
			break
		best = h
	return best


## Стрибок з розбігу по рівному: дальність від відриву до приземлення (за центром героя).
func _run_jump(id: int) -> Dictionary:
	var w := _make(_grid())
	var p := w.players[id]
	_place(w.players[1 - id], 6 * T, FLOOR_Y)
	_place(p, 10 * T, FLOOR_Y)
	_settle(w)
	var take := 0.0
	var airborne := false
	for i in 300:
		var inp := [_in(), _in()]
		inp[id] = _in(1.0, 0.0, i >= 60)
		var before := _cx(p)
		w.step(inp)
		if not airborne and not p.on_ground:
			airborne = true
			take = before
		elif airborne and p.on_ground:
			return {"dist": _tiles(_cx(p) - take)}
	return {"dist": 0.0}


## Чи перелітає герой прірву n: з розбігу (перебір точки відштовхування, разом із coyote) або з місця від краю.
## dash_at — на якому кроці польоту (від відриву) легкий робить ривок уперед; -1 — без ривка.
func _gap_ok(id: int, n: int, run: bool, dash_at := -1) -> bool:
	var offsets: Array = range(-16, 17) if run else [0]
	for off in offsets:
		var g := _grid()
		_add_pit(g, n)
		var w := _make(g)
		var p := w.players[id]
		_place(w.players[1 - id], 6 * T, FLOOR_Y)
		_place(p, 12 * T if run else WALL * T - p.w - 0.01, FLOOR_Y)
		_settle(w)
		var jumping := not run
		var airborne := false
		var air_k := 0
		for i in 400:
			if not jumping and p.x + p.w >= WALL * T + off:
				jumping = true
			var inp := [_in(), _in()]
			inp[id] = _in(1.0, 0.0, jumping, false, false, false, airborne and air_k == dash_at)
			w.step(inp)
			if airborne:
				air_k += 1
			if not p.on_ground:
				airborne = true
			elif airborne:
				if absf(p.bottom() - FLOOR_Y) < 0.01 and p.x + p.w > (WALL + n) * T:
					return true
				break
			if p.y > FLOOR_Y + T:
				break
	return false


func _max_gap(id: int, run: bool) -> int:
	var best := 0
	for n in range(1, 20):
		if not _gap_ok(id, n, run):
			break
		best = n
	return best


# --- 6. Удар пузом --------------------------------------------------------------

enum {B_GROUND, B_HEAD, B_HEAD_JUMP, B_HEAD_BELL}


## Удар пузом вправо. front_x — правий край переднього тіла (легкого на землі / важкого / гирі).
## Легкий після запуску тримає стрибок і кермує вправо. t_bump — крок удару (у B_HEAD_JUMP
## важкий стрибає на кроці 0). Повертає пік, дальність до підлоги і чи став на ціль.
## dash_at — на якому кроці після запуску легкий робить ривок уперед; -1 — без ривка.
func _bump_run(kind: int, front_x: float, ledge_h: int, pit_n: int, t_bump := 0, dash_at := -1) -> Dictionary:
	var g := _grid()
	_add_ledge(g, ledge_h)
	_add_pit(g, pit_n)
	var bell_cell := Vector2i(1, F - 1)
	if kind == B_HEAD_BELL:
		bell_cell = Vector2i(int(front_x / T) - 1, F - 1)
	var w := _make(g, bell_cell)
	var heavy := w.players[0]
	var light := w.players[1]
	match kind:
		B_GROUND:
			_place(light, front_x - light.w - 0.01, FLOOR_Y)
			_place(heavy, light.x - heavy.w, FLOOR_Y)
			_settle(w)
		B_HEAD_BELL:
			_place(heavy, w.bell.x + w.bell.w - heavy.w, w.bell.y)
			_settle(w)
			_on_head(w, light, heavy)
		_:
			_place(heavy, front_x - heavy.w - 0.01, FLOOR_Y)
			_settle(w)
			_on_head(w, light, heavy)
	heavy.facing = 1
	var target := FLOOR_Y - ledge_h * T
	var launched := false
	var launch_x := 0.0
	var launch_i := 0
	var peak := light.bottom()
	for i in 400:
		var hin := _in(0.0, 0.0, kind == B_HEAD_JUMP, i == t_bump)
		var lin := _in(1.0, 0.0, true, false, false, false, i - launch_i == dash_at) if launched else _in()
		var before := _cx(light)
		w.step([hin, lin])
		if not launched:
			if light.launched:
				launch_i = i + 1
				launched = true
				launch_x = before
				peak = light.bottom()
			continue
		peak = minf(peak, light.bottom())
		if light.on_ground:
			return {"launched": true, "peak": _tiles(FLOOR_Y - peak), "dist": _tiles(_cx(light) - launch_x),
					"ok": absf(light.bottom() - target) < 0.01 and (pit_n == 0 or light.x + light.w > (WALL + pit_n) * T)}
		if light.y > FLOOR_Y + T:
			break
	return {"launched": launched, "peak": _tiles(FLOOR_Y - peak), "dist": 0.0, "ok": false}


func _bump_max_gap(kind: int) -> int:
	var best := 0
	for n in range(1, 30):
		if not _bump_run(kind, WALL * T, 0, n).ok:
			break
		best = n
	return best


## Найвищий уступ: перебір відстані до стіни (кроком чверть тайла, до 12 тайлів).
func _bump_max_ledge(kind: int) -> int:
	var best := 0
	for h in range(1, 20):
		var ok := false
		for d in range(0, 12 * 4 + 1):
			if _bump_run(kind, WALL * T - d * T / 4.0, h, 0).ok:
				ok = true
				break
		if not ok:
			break
		best = h
	return best


# --- 7. Прицільний кидок ---------------------------------------------------------

## Кидок легкого з голови важкого. Центр важкого — за ledge_n тайлів ліворуч від WALL
## (без уступу — за 10). Легкий після кидка тримає стрибок і кермує в бік кидка.
## passive — легкий нічого не тисне (для порівняння з найкращим керуванням).
## dash_at — на якому кроці після кидка легкий робить ривок у бік кидка; -1 — без ривка.
func _throw_run(aim: Vector2, on_bell: bool, ledge_n: int, ledge_h: int, passive := false, dash_at := -1) -> Dictionary:
	var g := _grid()
	_add_ledge(g, ledge_h)
	var n := ledge_n if ledge_h > 0 else 10
	var col := WALL - n
	_fill(g, col - 4, col + 1, F - 1, F - 1, "K")
	var w := _make(g)
	var heavy := w.players[0]
	var light := w.players[1]
	if on_bell:
		# Символ W затер би зону K у своїй клітинці, тож гирю переносимо в зону вручну
		w.bell.x = col * T - w.bell.w / 2
		w.bell.y = FLOOR_Y - w.bell.h
		w.bell.prev_x = w.bell.x
		w.bell.prev_y = w.bell.y
		_place(heavy, w.bell.x + (w.bell.w - heavy.w) / 2, w.bell.y)
	else:
		_place(heavy, col * T - heavy.w / 2, FLOOR_Y)
	_settle(w)
	_on_head(w, light, heavy)
	heavy.facing = 1
	var steer := signf(aim.x)
	var target := FLOOR_Y - ledge_h * T
	var thrown := false
	var throw_x := 0.0
	var throw_i := 0
	var peak := light.bottom()
	for i in 400:
		var hin := _in(aim.x, aim.y, false, false, i < 5)
		var lin := _in(steer, 0.0, true, false, false, false, i - throw_i == dash_at) if thrown and not passive else _in()
		var before := _cx(light)
		w.step([hin, lin])
		if not thrown:
			if light.launched:
				throw_i = i + 1
				thrown = true
				throw_x = before
				peak = light.bottom()
			elif i > 10:
				break
			continue
		peak = minf(peak, light.bottom())
		if light.on_ground:
			return {"peak": _tiles(FLOOR_Y - peak), "dist": absf(_tiles(_cx(light) - throw_x)),
					"ok": absf(light.bottom() - target) < 0.01}
	return {"peak": _tiles(FLOOR_Y - peak), "dist": 0.0, "ok": false}


## Найвищий уступ на відстані n тайлів: перебір кута від 12° до вертикалі.
func _throw_max_ledge(n: int) -> int:
	var best := 0
	for h in range(1, 20):
		var ok := false
		for deg in range(12, 91):
			var a := deg_to_rad(float(deg))
			if _throw_run(Vector2(cos(a), -sin(a)), false, n, h).ok:
				ok = true
				break
		if not ok:
			break
		best = h
	return best


# --- 8. Батіг -----------------------------------------------------------------

enum {W_STAND, W_JUMP, W_BELL, W_CARRY, W_STACK}


## Чи влучає батіг у важкого, що висить у точці (x — лівий край, bottom — ноги) цього ж кроку.
func _whip_hits(dir: Vector2, hx: float, h_bottom: float) -> bool:
	var w := _make(_grid())
	var heavy := w.players[0]
	var light := w.players[1]
	_place(heavy, 6 * T, FLOOR_Y)
	_place(light, 20 * T, FLOOR_Y)
	_settle(w)
	# Легкий затискає Y і цілиться, поки важкий осторонь; перед кроком удару (відпускання) ставимо важкого
	for i in Sim.WHIP_TAP_STEPS:
		w.step([_in(), _in(dir.x, dir.y, false, false, false, true)])
	_place(heavy, hx, h_bottom)
	heavy.on_ground = true # ніби стоїть на опорі в цій точці: напарника в польоті батіг не тягне
	w.step([_in(), _in(dir.x, dir.y)])
	return _whip_hit_heavy(w)


func _whip_hit_heavy(w: Sim) -> bool:
	for e in w.events:
		if e.type == "whip":
			return e.hit and e.target == Sim.HEAVY
	return false


## Найбільший зазор між тілами (тайли), на якому батіг ще влучає. Діагональ — однаковий зазор по обох осях.
func _whip_reach(dir: Vector2) -> float:
	var light_x := 20.0 * T
	var light_w: float = Sim.BODIES[Sim.LIGHT].w
	var light_h: float = Sim.BODIES[Sim.LIGHT].h
	var heavy_w: float = Sim.BODIES[Sim.HEAVY].w
	var best := -1.0
	for k in range(0, 6 * T * 4):
		var gap := k / 4.0
		var hx := light_x + light_w + gap
		var hb := float(FLOOR_Y)
		if dir.x == 0.0:
			hx = light_x + light_w / 2 - heavy_w / 2
		if dir.y < 0.0:
			hb = FLOOR_Y - light_h - gap
		if not _whip_hits(dir, hx, hb):
			break
		best = gap
	return _tiles(best)


## Легкий стоїть на краю уступу h (light_off — наскільки звисає над краєм), важкий унизу
## (heavy_k — відстань його правого краю від стіни). Батіг у напрямку dir на кроці t
## (у W_JUMP важкий стрибає на кроці 0). Чи опинився важкий на уступі.
func _whip_ledge_ok(h: int, mode: int, light_off: float, heavy_k: float, dir: Vector2, t: int) -> bool:
	var g := _grid()
	_add_ledge(g, h)
	var bell_cell := Vector2i(1, F - 1)
	if mode == W_BELL:
		bell_cell = Vector2i(WALL - 1, F - 1)
	elif mode == W_CARRY:
		bell_cell = Vector2i(-1, -1) # гиря в руках важкого
	elif mode == W_STACK:
		_put_char(g, WALL - 1, F - 1, "O")
	var w := _make(g, bell_cell)
	var heavy := w.players[0]
	var light := w.players[1]
	if mode == W_STACK:
		_bell_on_crate(w)
	if mode == W_BELL or mode == W_STACK:
		_place(heavy, w.bell.x + w.bell.w - heavy.w, w.bell.y)
	else:
		_place(heavy, WALL * T - heavy_k - heavy.w, FLOOR_Y)
	_place(light, WALL * T - light_off, FLOOR_Y - h * T)
	light.facing = -1
	_settle(w)
	var target := FLOOR_Y - h * T
	# Легкий тримає Y з прицілом dir і відпускає на кроці t (удар — у кроці відпускання)
	var hold := Sim.WHIP_TAP_STEPS
	for i in range(-hold, t + 120):
		w.step([_in(0.0, 0.0, mode == W_JUMP and i >= 0),
				_in(dir.x, dir.y, false, false, false, i >= t - hold and i < t)])
		if i == t and not _whip_hit_heavy(w):
			return false # промах: далі можна не симулювати
		if i > t and heavy.on_ground and absf(heavy.bottom() - target) < 0.01:
			return true
	return false


func _whip_max_ledge(mode: int) -> int:
	var best := 0
	var dirs := [Vector2(0, 1), Vector2(-1, 1)]
	# Перебір: важкий від самої стіни до 2 тайлів від неї, батіг униз і по діагоналі, момент — до 0.5 с
	# після стрибка важкого. Напарника в польоті батіг не тягне, тож підстриб нічого не додає.
	var ks: Array = [0.0] if mode == W_BELL or mode == W_STACK else range(0, 9).map(func(k: int) -> float: return k * 4.0)
	var ts: Array = range(0, 30, 2) if mode == W_JUMP else [0]
	# Стос вищий за уступ 1 (≈1.9 тайла): з уступу 1 тягнути нікуди, тож починаємо з 2
	for h in range(2 if mode == W_STACK else 1, 20):
		var ok := false
		for light_off in [0.0, 3.0, 6.0, 8.0]:
			for dir in dirs:
				for k in ks:
					for t in ts:
						if _whip_ledge_ok(h, mode, light_off, k, dir, t):
							ok = true
							break
					if ok:
						break
				if ok:
					break
			if ok:
				break
		if not ok:
			break
		best = h
	return best


## Легкий на краю уступу h (light_off — наскільки звисає), ящик на підлозі впритул до стіни.
## Батіг у напрямку dir. Чи опинився ящик на уступі.
func _whip_crate_ledge_ok(h: int, light_off: float, dir: Vector2) -> bool:
	var g := _grid()
	_add_ledge(g, h)
	_put_char(g, WALL - 1, F - 1, "O")
	var w := _make(g)
	var heavy := w.players[0]
	var light := w.players[1]
	_place(heavy, 8 * T, FLOOR_Y)
	_place(light, WALL * T - light_off, FLOOR_Y - h * T)
	light.facing = -1
	_settle(w)
	var crate: Sim.Crate = w.crates[0]
	var target := FLOOR_Y - h * T
	for i in range(-Sim.WHIP_TAP_STEPS, 120):
		w.step([_in(), _in(dir.x, dir.y, false, false, false, i < 0)])
		if i > 0 and crate.on_ground and not crate.pulled() and absf(crate.bottom() - target) < 0.01:
			return true
	return false


func _whip_crate_max_ledge() -> int:
	var best := 0
	for h in range(1, 20):
		var ok := false
		for light_off in [0.0, 3.0, 6.0, 8.0]:
			for dir in [Vector2(0, 1), Vector2(-1, 1)]:
				if _whip_crate_ledge_ok(h, light_off, dir):
					ok = true
					break
			if ok:
				break
		if not ok:
			break
		best = h
	return best


## Легкий на лівому краю прірви n, важкий на правому; lo, ho — наскільки кожен звисає над прірвою.
## Батіг вправо (aim_y — нахил прицілу): чи опинився важкий на лівому боці.
func _whip_gap_ok(n: int, lo := 0.0, ho := 0.0, aim_y := 0.0) -> bool:
	var g := _grid()
	_add_pit(g, n)
	var w := _make(g)
	var heavy := w.players[0]
	var light := w.players[1]
	_place(light, WALL * T - light.w - 0.01 + lo, FLOOR_Y)
	_place(heavy, (WALL + n) * T + 0.01 - ho, FLOOR_Y)
	light.facing = 1
	_settle(w)
	if not light.on_ground or not heavy.on_ground:
		return false
	# Тримає Y з прицілом праворуч і відпускає на кроці 0
	for i in range(-Sim.WHIP_TAP_STEPS, 120):
		w.step([_in(), _in(1.0 if i <= 0 else 0.0, aim_y if i <= 0 else 0.0, false, false, false, i < 0)])
		if i > 0 and heavy.on_ground and absf(heavy.bottom() - FLOOR_Y) < 0.01 and heavy.x < WALL * T:
			return true
	return false


## edge — перебір звисання обох над краями (до пів од. від зриву) і нахилу прицілу.
func _whip_max_gap(edge := false) -> int:
	var best := 0
	var light_w: float = Sim.BODIES[Sim.LIGHT].w
	var heavy_w: float = Sim.BODIES[Sim.HEAVY].w
	var los: Array = [0.0, 4.0, light_w - 0.5] if edge else [0.0]
	var hos: Array = [0.0, 4.0, 8.0, heavy_w - 0.5] if edge else [0.0]
	var aims: Array = [0.0, 0.2, -0.2] if edge else [0.0]
	for n in range(1, 10):
		var ok := false
		for lo in los:
			for ho in hos:
				for aim_y in aims:
					ok = ok or _whip_gap_ok(n, lo, ho, aim_y)
		if not ok:
			break
		best = n
	return best


# --- 9. Пасивні правила ------------------------------------------------------------

## Прохід заввишки h тайлів (стеля над колонками WALL..WALL+5): чи пробігає герой id.
func _tunnel(id: int, h: int) -> bool:
	var g := _grid()
	_fill(g, WALL, WALL + 5, 1, F - 1 - h, "#")
	var w := _make(g)
	var p := w.players[id]
	_place(w.players[1 - id], 6 * T, FLOOR_Y)
	_place(p, (WALL - 4) * T, FLOOR_Y)
	_settle(w)
	for i in 180:
		var inp := [_in(), _in()]
		inp[id] = _in(1.0)
		w.step(inp)
	return p.x > (WALL + 6) * T


func _run_speed(id: int) -> float:
	var w := _make(_grid())
	var p := w.players[id]
	_place(w.players[1 - id], 6 * T, FLOOR_Y)
	_place(p, 10 * T, FLOOR_Y)
	_settle(w)
	var x0 := 0.0
	for i in 120:
		if i == 60:
			x0 = p.x
		var inp := [_in(), _in()]
		inp[id] = _in(1.0)
		w.step(inp)
	return _tiles(p.x - x0)


## Герой pusher біжить управо в напарника, що стоїть. Усталена швидкість напарника, тайлів/с.
func _push_speed(pusher: int) -> float:
	var w := _make(_grid())
	var p := w.players[pusher]
	var q := w.players[1 - pusher]
	_place(p, 10 * T, FLOOR_Y)
	_place(q, 10 * T + p.w + 0.5, FLOOR_Y)
	_settle(w)
	var x0 := 0.0
	for i in 240:
		if i == 60:
			x0 = q.x
		var inp := [_in(), _in()]
		inp[pusher] = _in(1.0)
		w.step(inp)
	return _tiles(q.x - x0) / 3.0


## Швидкість ящика, коли герой штовхає його з розбігу (за 3 с після розгону), тайлів/с.
func _push_crate_speed(pusher: int) -> float:
	var g := _grid()
	_put_char(g, 12, F - 1, "O")
	var w := _make(g)
	var p := w.players[pusher]
	_place(w.players[1 - pusher], 30 * T, FLOOR_Y)
	_place(p, 12 * T - p.w - 0.5, FLOOR_Y)
	_settle(w)
	var c := w.crates[0]
	var x0 := 0.0
	for i in 240:
		if i == 60:
			x0 = c.x
		var inp := [_in(), _in()]
		inp[pusher] = _in(1.0)
		w.step(inp)
	return _tiles(c.x - x0) / 3.0


# --- 10. Підкидна дошка ------------------------------------------------------------

const BOARD_X0 := 20 # дошка SSSSS у колонках 20..24 (опора 22) на підлозі; на старті лівий край унизу
const SIDE_L := 0
const SIDE_R := 1
const JUMP_ON := 0    # легкий з підлоги застрибує на піднятий край, підкидає важкого
const HEAVY_DROP := 1 # важкий падає на піднятий край з висоти (ноги на param тайлів над підлогою)
const BELL_DROP := 2  # важкий стоїть на піднятому краю, стрибає й скидає гирю на кроці param
const CRATE_DROP := 3 # ящик падає на піднятий край з висоти (низ ящика на param тайлів над підлогою)


func _group_seesaw() -> void:
	print("\n## 10. Підкидна дошка (висоти від підлоги під дошкою; піднятий край — 1 тайл)")
	var j := _toss_best(JUMP_ON, range(0, 31))
	_row("seesaw.jump_on.heavy", "Легкий застрибнув з підлоги на піднятий край — важкий злітає (без ритму)", j.idle)
	_row("seesaw.jump_on.heavy_timed", "  те саме, важкий упіймав ритм", j.timed)
	for x in [2.3, 3.2, 5.0]:
		var d := _toss_best(HEAVY_DROP, [x])
		var k := "seesaw.heavy_drop_%d" % roundi(x * 10)
		_row(k + ".light", "Важкий упав з %.1f тайла — легкий злітає (без ритму)" % x, d.idle)
		_row(k + ".light_timed", "  те саме, легкий упіймав ритм", d.timed)
	var b := _toss_best(BELL_DROP, range(0, 41))
	_row("seesaw.bell_drop.light", "Гиря, скинута в стрибку важкого з піднятого краю — легкий злітає (без ритму)", b.idle)
	_row("seesaw.bell_drop.light_timed", "  те саме, легкий упіймав ритм", b.timed)
	# Кімната «Противага» (P4): ящик зіштовхнуто з помосту h 7 на піднятий край (падіння 6 тайлів)
	var c := _toss_best(CRATE_DROP, [7.0])
	_row("seesaw.crate_drop_70.light", "Ящик упав з помосту h 7 (6 тайлів до краю) — легкий злітає (без ритму)", c.idle)
	_row("seesaw.crate_drop_70.light_timed", "  те саме, легкий упіймав ритм", c.timed)

	# Розгойдування від стандартного старту: легкий застрибнув з підлоги на піднятий край
	var start_drop := (_stack_height(S_LIGHT) - 1.0) * T
	var duo := _pump_run([true, true], start_drop, 16)
	_row("seesaw.duo.light", "Обидва в ритмі — легкий по циклах", duo.light)
	_row("seesaw.duo.heavy", "Обидва в ритмі — важкий по циклах", duo.heavy)
	_row("seesaw.cap.light", "Стеля легкого (над підлогою)", duo.light.max())
	_row("seesaw.cap.heavy", "Стеля важкого (над підлогою)", duo.heavy.max())
	for h in [6, 8, 10, 12]:
		_row("seesaw.duo.cycles_to_%d" % h, "Цикл, на якому легкий уперше злітає вище %d тайлів" % h,
				_first_reach(duo.light, h))
	for h in [6, 8]:
		_row("seesaw.duo.heavy_cycles_to_%d" % h, "Цикл, на якому важкий уперше злітає вище %d тайлів" % h,
				_first_reach(duo.heavy, h))
	var modes := [[[false, false], "none", "без ритму"], [[false, true], "light_only", "ритм лише в легкого"],
			[[true, false], "heavy_only", "ритм лише у важкого"]]
	for m in modes:
		var r := _pump_run(m[0], start_drop, 10)
		_row("seesaw.%s.light_max" % m[1], "Розгойдування %s — найвище легкий" % m[2], r.light.max())
		_row("seesaw.%s.heavy_max" % m[1], "Розгойдування %s — найвище важкий" % m[2], r.heavy.max())


func _board_sim(bell_cell := Vector2i(1, F - 1), crate := false) -> Sim:
	var g := _grid()
	_fill(g, BOARD_X0, BOARD_X0 + 4, F - 1, F - 1, "S")
	if crate:
		_put_char(g, 8, F - 1, "O")
	return _make(g, bell_cell)


## Підвішує героя над серединою краю side: ноги на drop одиниць над поверхнею краю.
func _hang_edge(w: Sim, p: Sim.Body, side: int, drop: float) -> void:
	var span := w.seesaw_edge_span(0, side)
	p.x = (span.x + span.y) / 2 - p.w / 2
	p.y = w.seesaw_edge_top(0, side) - p.h - drop
	p.prev_x = p.x
	p.prev_y = p.y
	p.vx = 0.0
	p.vy = 0.0
	p.on_ground = false
	p.standing_on = -1
	p.air_top_y = p.y


## Одне підкидання. Ціль (той, кого підкидає) стоїть на лівому нижньому краю; press — з якого кроку
## ціль тисне й тримає стрибок (-1 — нічого не тисне). Повертає крок поштовху й найвищу точку ніг цілі.
func _toss_run(setup: int, param: float, press: int) -> Dictionary:
	var w := _board_sim(Vector2i(-1, -1) if setup == BELL_DROP else Vector2i(1, F - 1), setup == CRATE_DROP)
	var heavy := w.players[0]
	var light := w.players[1]
	var target := heavy if setup == JUMP_ON else light
	_hang_edge(w, target, SIDE_L, 0.0)
	match setup:
		JUMP_ON:
			_place(light, (BOARD_X0 + 6) * T, FLOOR_Y)
		HEAVY_DROP, CRATE_DROP:
			_place(heavy, 10 * T, FLOOR_Y)
		BELL_DROP:
			_hang_edge(w, heavy, SIDE_R, 0.0)
	_settle(w)
	if setup == HEAVY_DROP:
		_hang_edge(w, heavy, SIDE_R, param * T - (FLOOR_Y - w.seesaw_edge_top(0, SIDE_R)))
	elif setup == CRATE_DROP:
		_hang_edge(w, w.crates[0], SIDE_R, param * T - (FLOOR_Y - w.seesaw_edge_top(0, SIDE_R)))
	var span := w.seesaw_edge_span(0, SIDE_R)
	var edge_cx := (span.x + span.y) / 2
	var flip := -1
	var peak := target.bottom()
	for i in 260:
		var hin := _in()
		var lin := _in()
		match setup:
			JUMP_ON:
				var dx := edge_cx - _cx(light)
				lin = _in(clampf(dx / 6.0, -1.0, 1.0) if i >= int(param) and absf(dx) > 0.3 else 0.0, 0.0, true)
			BELL_DROP:
				hin = _in(0.0, 0.0, true, false, false, i == int(param))
		var t_in := _in(0.0, 0.0, press >= 0 and i >= press)
		if target == heavy:
			hin = t_in
		else:
			lin = t_in
		w.step([hin, lin])
		if flip == -1:
			for e in w.events:
				if e.type == "seesaw" and e.target == target.id:
					flip = i
			if flip == -1:
				continue
			peak = target.bottom()
		peak = minf(peak, target.bottom())
		if target.on_ground and i > flip:
			break
	return {"flip": flip, "peak": _tiles(FLOOR_Y - peak) if flip != -1 else 0.0}


## Найкраще з перебору params (без ритму), потім — найкращий момент стрибка цілі навколо поштовху.
func _toss_best(setup: int, params: Array) -> Dictionary:
	var best := {"peak": -1.0, "flip": -1}
	var best_param := 0.0
	for prm in params:
		var r := _toss_run(setup, float(prm), -1)
		if r.flip != -1 and r.peak > best.peak:
			best = r
			best_param = float(prm)
	var timed: float = best.peak
	for press in range(best.flip - Sim.SEESAW_TIMING_EARLY - 2, best.flip + Sim.SEESAW_TIMING_LATE + 3):
		timed = maxf(timed, _toss_run(setup, best_param, press).peak)
	return {"idle": best.peak, "timed": timed}


## Розгойдування: важкий на лівому нижньому краю, легкий падає на піднятий з start_drop.
## rhythm[id] — чи ловить герой ритм: підкинутий тисне стрибок наступного кадру й тримає до приземлення.
## Повертає справжні висоти польотів (ноги над підлогою) кожного героя по черзі, по n на кожного.
func _pump_run(rhythm: Array, start_drop: float, n: int) -> Dictionary:
	var w := _board_sim()
	var heavy := w.players[0]
	var light := w.players[1]
	_hang_edge(w, heavy, SIDE_L, 0.0)
	_place(light, 10 * T, FLOOR_Y)
	_settle(w)
	_hang_edge(w, light, SIDE_R, start_drop)
	var out := [[], []]
	var flying := [false, false]
	var holding := [false, false]
	var peak := [0.0, 0.0]
	for i in 20000:
		var inputs := [_in(), _in()]
		for id in 2:
			if holding[id]:
				inputs[id] = _in(0.0, 0.0, true)
		w.step(inputs)
		for e in w.events:
			if e.type != "seesaw":
				continue
			# Той, хто впав, завершив свій політ
			if e.id >= 0 and flying[e.id]:
				flying[e.id] = false
				holding[e.id] = false
				out[e.id].append(_tiles(FLOOR_Y - peak[e.id]))
			if e.target >= 0:
				flying[e.target] = true
				holding[e.target] = rhythm[e.target] and not e.timed
				peak[e.target] = w.players[e.target].bottom()
		for id in 2:
			if flying[id]:
				peak[id] = minf(peak[id], w.players[id].bottom())
		if out[0].size() >= n and out[1].size() >= n:
			break
	return {"heavy": out[0].slice(0, n), "light": out[1].slice(0, n)}


## Номер циклу (з 1), на якому висота вперше перевищила h тайлів; 0 — ніколи.
func _first_reach(values: Array, h: float) -> int:
	for k in values.size():
		if values[k] > h:
			return k + 1
	return 0


# --- Перевірка -----------------------------------------------------------------

## Друкує рядок таблиці й звіряє з EXPECT.
func _row(key: String, label: String, value: Variant) -> void:
	var shown := ("%.1f" % value) if value is float else str(value)
	if value is Array:
		shown = "[" + ", ".join((value as Array).map(func(v: float) -> String: return "%.1f" % v)) + "]"
	if not EXPECT.has(key):
		failures += 1
		printerr("  ? %s — %s   [немає очікування для «%s»]" % [label, shown, key])
		return
	var want: Variant = EXPECT[key]
	var ok := false
	if value is float:
		ok = absf(float(value) - float(want)) <= TOL
	elif value is Array:
		ok = want is Array and (want as Array).size() == (value as Array).size()
		if ok:
			for k in (value as Array).size():
				ok = ok and absf(float(value[k]) - float(want[k])) <= TOL
	else:
		ok = value == want
	if ok:
		print("  ✓ %s — %s" % [label, shown])
	else:
		failures += 1
		printerr("  ✗ %s — %s (очікувалось %s ± %s) [%s]" % [label, shown, str(want), str(TOL) if value is float else "0", key])


# --- 11. Ривок легкого -----------------------------------------------------------

const DASH_TIMES := 60 # перебір моменту ривка: кроки польоту 0..59 (1 с)


func _group_dash() -> void:
	print("\n## 11. Ривок легкого (RB, у найкращий момент; кермує й тримає стрибок, ривок уперед)")
	var d := _dash_at_apex()
	_row("dash.dist", "Ривок у верхній точці стрибка з місця — зсув", d.dist)
	_row("dash.rise", "  набір висоти за ривок", d.rise)
	_row("dash.run_dist", "Стрибок з розбігу + ривок — дальність по рівному (без ривка %.1f)" % EXPECT["light.run_dist"],
			_dash_run_dist())
	_row("dash.gap_stand", "Найширша прірва з місця + ривок (без ривка %d)" % EXPECT["light.gap_stand"], _dash_max_gap(false))
	_row("dash.gap_run", "Найширша прірва з розбігу + ривок (без ривка %d)" % EXPECT["light.gap_run"], _dash_max_gap(true))
	_row("dash.ledge_gap", "Найширша прірва з розбігу + ривок на уступ 2 тайли", _dash_max_ledge_gap(2))
	var best_bump := 0.0
	for k in DASH_TIMES:
		best_bump = maxf(best_bump, _bump_run(B_GROUND, WALL * T, 0, 0, 0, k).dist)
	_row("dash.bump.ground.dist", "Удар пузом з землі + ривок — дальність (без ривка %.1f)" % EXPECT["bump.ground.dist"],
			best_bump)
	_row("dash.bump.ground.gap", "Удар пузом з землі + ривок — найширша прірва (без ривка %d)" % EXPECT["bump.ground.gap"],
			_dash_bump_max_gap(B_GROUND))
	_row("dash.bump.head.gap", "Удар пузом з голови + ривок — найширша прірва (без ривка %d)" % EXPECT["bump.head.gap"],
			_dash_bump_max_gap(B_HEAD))
	var a45 := Vector2(1.0, -1.0).normalized()
	var best_45 := 0.0
	for k in 90:
		best_45 = maxf(best_45, _throw_run(a45, false, 0, 0, false, k).dist)
	_row("dash.throw.default.dist", "Кидок без стіка (45°) + ривок — дальність (без ривка %.1f)" % EXPECT["throw.default.dist"],
			best_45)
	var best := {"dist": 0.0, "deg": 0}
	for deg in range(30, 90, 4):
		var a := deg_to_rad(float(deg))
		for k in range(0, 90, 2):
			var r := _throw_run(Vector2(cos(a), -sin(a)), false, 0, 0, false, k)
			if r.dist > best.dist:
				best = {"dist": r.dist, "deg": deg}
	_row("dash.throw.best.dist", "Кидок під найкращим кутом (%d°) + ривок — дальність (без ривка %.1f)" % [best.deg,
			EXPECT["throw.best.dist"]], best.dist)


## Легкий стрибає з місця, у верхній точці — ривок управо. Зсув і набір висоти за час ривка.
func _dash_at_apex() -> Dictionary:
	var w := _make(_grid())
	var p := w.players[1]
	_place(w.players[0], 6 * T, FLOOR_Y)
	_place(p, 20 * T, FLOOR_Y)
	_settle(w)
	w.step([_in(), _in(0.0, 0.0, true)])
	# Останній крок підйому (біля піку швидкість росте на ≈11.5 за крок): ривок ще «зависає»
	while p.vy < -12.0:
		w.step([_in(), _in(0.0, 0.0, true)])
	var x0 := p.x
	var b0 := p.bottom()
	var top := b0
	for i in Sim.DASH_FREEZE_STEPS + Sim.DASH_STEPS: # завмирання, далі політ
		w.step([_in(), _in(0.0, 0.0, true, false, false, false, i == 0)])
		top = minf(top, p.bottom())
	return {"dist": _tiles(p.x - x0), "rise": _tiles(b0 - top)}


## Стрибок з розбігу по рівному з ривком у найкращий момент: дальність від відриву до приземлення.
func _dash_run_dist() -> float:
	var best := 0.0
	for k in DASH_TIMES:
		var w := _make(_grid())
		var p := w.players[1]
		_place(w.players[0], 6 * T, FLOOR_Y)
		_place(p, 10 * T, FLOOR_Y)
		_settle(w)
		var take := 0.0
		var air_k := -1
		for i in 300:
			var before := _cx(p)
			w.step([_in(), _in(1.0, 0.0, i >= 60, false, false, false, air_k == k)])
			if air_k == -1 and not p.on_ground:
				air_k = 0
				take = before
			elif air_k >= 0:
				air_k += 1
				if p.on_ground:
					best = maxf(best, _tiles(_cx(p) - take))
					break
	return best


func _dash_max_gap(run: bool) -> int:
	var best := 0
	for n in range(1, 20):
		var ok := false
		for k in DASH_TIMES:
			if _gap_ok(1, n, run, k):
				ok = true
				break
		if not ok:
			break
		best = n
	return best


## Прірва n, за нею уступ заввишки h (легкий з розбігу, стрибок + ривок): чи став на уступ.
func _dash_ledge_gap_ok(n: int, h: int, dash_at: int) -> bool:
	for off in range(-16, 17, 2):
		var g := _grid()
		_add_pit(g, n)
		_fill(g, WALL + n, COLS - 2, F - h, F - 1, "#")
		var w := _make(g)
		var p := w.players[1]
		_place(w.players[0], 6 * T, FLOOR_Y)
		_place(p, 12 * T, FLOOR_Y)
		_settle(w)
		var jumping := false
		var air_k := -1
		for i in 400:
			if not jumping and p.x + p.w >= WALL * T + off:
				jumping = true
			w.step([_in(), _in(1.0, 0.0, jumping, false, false, false, air_k == dash_at)])
			if air_k == -1 and not p.on_ground:
				air_k = 0
			elif air_k >= 0:
				air_k += 1
				if p.on_ground:
					if absf(p.bottom() - (FLOOR_Y - h * T)) < 0.01:
						return true
					break
			if p.y > FLOOR_Y + T:
				break
	return false


func _dash_max_ledge_gap(h: int) -> int:
	var best := 0
	for n in range(1, 20):
		var ok := false
		for k in range(0, DASH_TIMES, 2):
			if _dash_ledge_gap_ok(n, h, k):
				ok = true
				break
		if not ok:
			break
		best = n
	return best


func _dash_bump_max_gap(kind: int) -> int:
	var best := 0
	for n in range(1, 30):
		var ok := false
		for k in DASH_TIMES:
			if _bump_run(kind, WALL * T, 0, n, 0, k).ok:
				ok = true
				break
		if not ok:
			break
		best = n
	return best
