class_name ReachTable
extends RefCounted
## Таблиця досяжності для абстрактної моделі головоломок (P5, docs/design/generator-p5.md).
## VALUES — дослівна копія EXPECT з tests/test_reach.gd (виміри з Sim); test_reach.gd звіряє,
## що копія не розійшлася з оригіналом. V1_VALUES — заморожені виміри механік v1 для моделі v1. Тут же — як з цих чисел виходять уступи двох режимів
## і теги виконання (robust / tight / precision).
##
## Режими:
## - консервативний: уступ = виміряний «.ledge» з EXPECT (задуманий розв'язок);
## - дозвільний: уступ = floor(висота + PERMISSIVE_TOL) — «шахрай» з допуском на неточність виміру.

## Допуск дозвільного режиму, тайли: на стільки вище за виміряну висоту вважаємо досяжним.
const PERMISSIVE_TOL := 0.2
## Запас висоти над уступом, з якого дія вважається надійною (robust); менший запас — tight.
const ROBUST_MARGIN := 0.5

const TAG_ROBUST := 0
const TAG_TIGHT := 1
const TAG_PRECISION := 2

## Копія EXPECT з tests/test_reach.gd (міняти лише разом з оригіналом).
const VALUES := {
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
	# 3–5. Стоси
	"heavy_carry.height": 1.4,
	"heavy_carry.ledge": 1,
	"light_carry.height": 1.0,
	"pyramid.height": 4.6,
	"pyramid.ledge": 4,
	# З голови напарника в повітрі поштовх слабший (Sim.AIR_PUSH_MULT, BUMP_AIR_MULT): «в стрибку»
	# трохи вище, ніж стоячи, але уступ 5 не бере
	"pyramid_jump.height": 4.8,
	"pyramid_jump.ledge": 4,
	# Ящик (P3) — опора рівно в тайл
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
	# 6. Удар пузом
	"bump.ground.height": 3.4,
	"bump.ground.dist": 11.7,
	"bump.head.height": 4.6,
	"bump.head.dist": 12.7,
	"bump.head_jump.height": 4.8,
	"bump.ground.gap": 11,
	"bump.head.gap": 12,
	"bump.ground.ledge": 3,
	"bump.head.ledge": 4,
	# 7. Прицільний кидок
	"throw.up.height": 8.2,
	"throw.default.dist": 14.9,
	"throw.default_passive.dist": 14.6,
	"throw.up_passive.height": 8.2,
	"throw.best.dist": 15.7,
	"throw.back.dist": 15.7,
	"throw.ledge_at_2": 8,
	"throw.ledge_at_4": 8,
	"throw.ledge_at_6": 7,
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

## Виміри механік v1, яких у грі більше немає (гиря, стос «гиря на ящику», батіг по напарнику й предметах,
## ADR-0010). Заморожені: модель PuzzleModel поки знає лише механіки v1 і розв'язує корпус V1Corpus. Sim їх
## більше не міряє (tests/test_reach.gd), тож це не копія EXPECT. Прибрати разом з моделлю v1 (крок 2 P5).
const V1_VALUES := {
	"heavy_bell_hands.height": 2.3,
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
	"stack.heavy.height": 4.2,
	"stack.heavy.ledge": 4,
	"stack.light.height": 5.3,
	"stack.light.ledge": 5,
	"stack.pyramid.height": 6.4,
	"stack.pyramid.ledge": 6,
	"stack.pyramid_jump.height": 6.7,
	"stack.pyramid_jump.ledge": 6,
	"stack.whip.ledge": 6,
	"bump.head_bell.height": 5.4,
	"bump.head_bell.dist": 13.3,
	"throw.up_bell.height": 9.1,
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
	"seesaw.bell_drop.light": 5.4,
	"seesaw.bell_drop.light_timed": 6.0,
}


## Число з таблиці: виміряне (VALUES) або заморожене v1 (V1_VALUES).
static func value(key: String) -> Variant:
	return VALUES[key] if VALUES.has(key) else V1_VALUES[key]

# --- Числа поза EXPECT ---------------------------------------------------------
# Виміряні сценаріями в tests/test_puzzles.gd (не в EXPECT) або оцінки моделі. Кожне — з поясненням.

## «Гарматне ядро»: ящик падає на 7 тайлів на піднятий край — важкий злітає на 7.58 без ритму
## (виміряно в кімнаті, docs/design/puzzles-p4b.md, «Зібрано»). Звідси коефіцієнт для будь-якого падіння.
const CRATE_DROP7_HEAVY := 7.58
## Висота падіння ящика в цьому вимірі, тайли.
const CRATE_DROP_REF := 7.0
## Легкий як баласт: важкий злітає на 1 + LIGHT_BALLAST_GAIN × падіння легкого (оцінка за двома
## вимірами: легкий застрибнув на край з підлоги → важкий 2.0; легкий з вежі «Гарматного ядра» → 5.48).
const LIGHT_BALLAST_GAIN := 0.5
## Важкий як баласт: легкий злітає на 1 + HEAVY_BALLAST_GAIN × падіння важкого на піднятий край
## (оцінка за seesaw.heavy_drop_23/32/50: 3.5, 5.2, 8.5 при падінні 1.3, 2.2, 4.0).
const HEAVY_BALLAST_GAIN := 1.9
## Кермування в польоті після підкидання дошкою: на скільки клітинок убік долітає легкий / важкий.
const LAUNCH_STEER_LIGHT := 3
const LAUNCH_STEER_HEAVY := 2
## Ривок у дозвільному режимі: на скільки клітинок далі летить стрибок (dash.dist).
const DASH_CELLS := 4
## Ритм дошки: скільки циклів розгойдування вважаємо одним значущим кроком (довгий ритм — кілька кроків).
const ROCK_CYCLES_PER_STEP := 4


## Найвищий уступ дії (кількох дій — найвищий з них) у режимі.
static func ledge(names: Array, permissive: bool) -> int:
	var best := 0
	for n: String in names:
		var v := floori(float(value(n + ".height")) + PERMISSIVE_TOL) if permissive else int(value(n + ".ledge"))
		best = maxi(best, v)
	return best


## Тег виконання дії за запасом висоти над виміряним уступом.
static func tag(name: String) -> int:
	var margin := float(value(name + ".height")) - float(value(name + ".ledge"))
	return TAG_ROBUST if margin >= ROBUST_MARGIN else TAG_TIGHT


## Скільки клітинок по горизонталі (центр до центру) дістає батіг: дальність від центру легкого
## до краю цілі + пів клітинки цілі.
static func whip_cells(permissive: bool) -> int:
	return floori(float(value("whip.reach_x")) + 0.5 + (PERMISSIVE_TOL if permissive else 0.0))


## Найвищий підйом (клітинок) кидком на відстань dx клітинок від важкого: throw.ledge_at_2/4/6,
## далі спадає до нуля на дальності throw.default.dist.
static func throw_rise(dx: int) -> int:
	if dx <= 4:
		return int(value("throw.ledge_at_4"))
	if dx <= 6:
		return int(value("throw.ledge_at_6"))
	var far := floori(float(value("throw.default.dist")))
	if dx >= far:
		return 0
	return floori(float(value("throw.ledge_at_6")) * float(far - dx) / float(far - 6))


## Висота підкидання (тайли) після падіння предмета вагою 2 з fall тайлів на піднятий край.
static func crate_drop_height(fall: float, launched_light: bool) -> float:
	if launched_light:
		return float(value("seesaw.crate_drop_70.light")) * fall / CRATE_DROP_REF
	return CRATE_DROP7_HEAVY * fall / CRATE_DROP_REF


## Висота підкидання після падіння героя з fall тайлів на піднятий край (другий герой злітає).
static func hero_drop_height(fall: float, dropper_heavy: bool) -> float:
	return 1.0 + (HEAVY_BALLAST_GAIN if dropper_heavy else LIGHT_BALLAST_GAIN) * fall


## Розгойдування в дуеті: перший цикл (з 1), на якому герой злітає щонайменше на rise тайлів; 0 — ніколи.
static func rock_cycles(rise: float, light: bool) -> int:
	var values: Array = value("seesaw.duo.light" if light else "seesaw.duo.heavy")
	for k in values.size():
		if float(values[k]) >= rise:
			return k + 1
	return 0


## Скільки значущих кроків коштує розгойдування на n циклів.
static func rock_cost(cycles: int) -> int:
	return 1 + int(float(cycles - 1) / ROCK_CYCLES_PER_STEP)
