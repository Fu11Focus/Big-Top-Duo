class_name Sim
extends RefCounted
## Ігрова симуляція: чиста логіка без вузлів сцени, без годинника і без випадковості.
## Однаковий стан + однаковий ввід = однаковий результат. Це основа для онлайн-гри (ADR-0002).
## Ввід кожного гравця: { "move_x": -1..1, "move_y": -1..1 (вгору — від'ємне), "jump": bool,
## "bump": bool, "action": bool, "ability": bool, "aim_digital": bool (напрямок з клавіш чи хрестовини, а не стіка) }.
## Рівень (`level`) теж частина стану: афіші розриваються під час гри.
## Одиниці: тайл = 16 одиниць. Рендер масштабує їх у пікселі (ADR-0005).

const TILE := LevelData.TILE
const STEP := 1.0 / 60.0

const HEAVY := 0
const LIGHT := 1

## Профілі тіл. Числа підібрані так, щоб:
## важкий застрибував на 2 тайли, але не на 3; легкий — на 3, але не на 4;
## легкий зі спини важкого — на 4+ тайли (піраміда).
const BODIES: Array[Dictionary] = [
	{ # Важкий акробат: «нижній» у дуеті
		"name": "heavy",
		"w": 12.0, "h": 18.0,
		"run_speed": 72.0,      # одиниць/с по землі: 4.5 тайла/с (після плейтесту 1 було 5.5 — надто метушливо)
		"accel_ground": 780.0,  # як швидко розганяється (повільніше — відчуття ваги): до повної швидкості ≈0.09 с
		"accel_air": 535.0,     # керованість у повітрі
		"friction": 1230.0,     # як швидко зупиняється: з бігу ≈0.06 с
		"jump_vel": 340.0,      # початкова швидкість стрибка
		"gravity": 1450.0,
		"fall_mult": 1.4,       # падає швидше, ніж злітає: відчуття ваги
		"apex_mult": 1.0,       # без «зависання» у верхній точці
		"max_fall": 430.0,
		"heavy_land_drop": 56.0, # з якої висоти падіння (3.5 тайла) приземлення «важке»: вібрація, трясіння
		"weight": 2.0,          # вага на підкидній дошці: важкий підкидає легкого вдвічі вище, ніж навпаки
	},
	{ # Легкий акробат: «верхній» у дуеті
		"name": "light",
		"w": 9.0, "h": 13.0,
		"run_speed": 106.0,     # 6.6 тайла/с (було 8.2): спритніший за важкого, але не метушливий
		"accel_ground": 1310.0, # до повної швидкості ≈0.08 с
		"accel_air": 900.0,
		"friction": 1560.0,     # з бігу ≈0.07 с
		"jump_vel": 380.0,
		"gravity": 1250.0,
		"fall_mult": 1.3,
		"apex_mult": 0.55,      # «зависає» у верхній точці, якщо тримати стрибок
		"max_fall": 380.0,
		"heavy_land_drop": 64.0, # 4 тайли
		"weight": 1.0,
	},
]

const APEX_SPEED := 45.0  # нижче цієї вертикальної швидкості вважаємо, що герой у верхній точці
const JUMP_CUT := 0.45    # відпустив стрибок раніше — нижчий стрибок
const COYOTE := 0.1       # можна стрибнути ще трохи після сходу з краю
const BUFFER := 0.12      # натискання трохи до приземлення теж спрацює
const PUSH_SHARE_HEAVY := 0.05 # при зіткненні боками важкий зсувається на 5%, легкий на 95%:
                               # легкий ледь-ледь пхає важкого (≈0.3 тайла/с), важкий штовхає майже не гальмуючи
## Стрибок з напарником на голові слабший (множник початкової швидкості; висота ∝ квадрату).
const CARRY_JUMP_LIGHT := 0.78 # несеш легкого: важкий стрибає на ≈1.4 тайла замість 2.3 — сходинку 2 не взяти
const CARRY_JUMP_HEAVY := 0.55 # несеш важкого: легкий ледве підскакує, ≈1 тайл замість 3.4
const FALL_MARGIN := 64.0      # наскільки нижче рівня вважаємо, що герой упав
## Стрибок з голови напарника, який сам у повітрі («піраміда в стрибку»): опори немає,
## тож поштовх слабший, а напарника відкидає вниз (протидія). Найкраща піраміда в стрибку
## вища за стоячу (4.6 тайла), але уступу 5 не бере; з гирі — вища за 5.4, але не 6 (tests/test_reach.gd).
const AIR_PUSH_MULT := 0.82         # частка звичайної сили стрибка з голови напарника в повітрі
const AIR_PUSH_RECOIL_HEAVY := 150.0 # на скільки (од./с) униз відкидає важкого, коли з нього відштовхнувся легкий
const AIR_PUSH_RECOIL_LIGHT := 300.0 # на скільки униз відкидає легкого з-під важкого: він легший — летить сильніше

## Удар пузом (кнопка B): важкий різко відкидає легкого вперед.
## Політ: ≈3 тайли вгору й ≈11 тайлів уперед по рівному, перелітає прірву 7 тайлів на уступ на 2 вище.
const BUMP_REACH := 8.0      # на скільки перед пузом (пів тайла) дістає удар
const BUMP_VX := 320.0       # горизонтальна швидкість запущеного легкого
const BUMP_VY := 360.0       # початкова швидкість угору
const BUMP_COOLDOWN := 0.4   # пауза між ударами, с
const BUMP_STEER := 300.0    # наскільки легкий може підрулити в польоті (прискорення)
const BUMP_AIR_MULT := 0.8   # удар з голови важкого, що сам у повітрі: частка вертикальної сили (опори немає)
const POSTER_SLOWDOWN := 0.85 # скільки швидкості лишається після прориву крізь афішу

## Підкидна дошка (цирковий teeterboard, design/abilities.md). Двоє розгойдуються по черзі:
## один стоїть на нижньому краю, другий падає згори на піднятий — дошка перекидається, і того,
## хто на іншому краю, підкидає. Сила залежить від ваги того, хто впав, і висоти падіння.
## Стрибок у ритм (трохи до або одразу після поштовху) додає висоти — так амплітуда росте.
const SEESAW_RAISE := 16.0        # наскільки піднятий край вищий за нижній: 1 тайл
const SEESAW_MIN_DROP := 8.0      # з меншої висоти (пів тайла) край не перекидається: просто стаєш на нього
const SEESAW_GAIN := 0.9          # яка частка висоти падіння переходить у підкидання при рівних вагах;
                                  # менше 1 — без ритму розгойдування поволі згасає
const SEESAW_TIMING_BONUS := 9.0 # на скільки (≈0.6 тайла) вище злітає той, хто впіймав ритм стрибком.
                                  # Дошка підсилює його й у наступних поштовхах: легкий за перші вдалі
                                  # підкидання вище на ≈1.2–1.4 тайла, важкий ≈0.5–0.8
## «Храповик» ритму: вдале (з ритмом) підкидання щонайменше на крок вище за попереднє
## підкидання того самого героя з дошки — але лише коли й напарник у своєму останньому підкиданні
## впіймав ритм (ланцюжок вчасних поштовхів поспіль, справжній дует). Проспав хоч один — це
## підкидання згасає за формулою, як без ритму, а пам'ять стає фактичною (меншою) висотою.
## Зійшов з дошки — пам'ять і ланцюжок скидаються.
const SEESAW_TIMED_STEP := 19.0       # легкий з ритмом щоразу злітає вище щонайменше на ≈1.2 тайла
const SEESAW_TIMED_STEP_HEAVY := 9.6  # важкий — щонайменше на ≈0.6 тайла
const SEESAW_TIMING_EARLY := 11   # стрибок за стільки кроків (≈0.18 с) ДО поштовху ще вчасний
const SEESAW_TIMING_LATE := 11    # і стільки кроків (≈0.18 с) ПІСЛЯ, поки летиш угору.
                                  # Плейтест 1: з ±0.1 с ритм ловився надто важко
                                  # Відома асиметрія: герої рухаються по черзі (id 0, потім 1), тож коли
                                  # дошку перекидає легкий, важкий уже зробив свій рух і злітає з
                                  # наступного кроку, а легкого (від важкого) підкидає в тому ж кроці.
                                  # У кроках вікно однакове, але важкий за той самий крок пролітає на
                                  # крок менше. Різниця — 1/60 с; виправлення змінило б висоти дошки
                                  # (tests/test_reach.gd), тому поки лишаємо
## Підказка «зараз!» (плейтест 1): поки напарник падає на піднятий край, край під тобою світиться
## дедалі яскравіше, а коли стрибок уже зарахувався б у ритм — горить повністю. Лише для показу:
## на фізику не впливає, але рахується в Sim (детерміновано), щоб показ збігався з вікном.
const SEESAW_CUE_LEAD := 24       # за скільки кроків (0.4 с) до відкриття вікна підказка починає наростати
const SEESAW_MAX_RISE := 240.0    # стеля підкидання легкого: 15 тайлів над піднятим краєм (на ділі
                                  # обмежує стеля кімнати; швидкість ≈13 од./крок — без тунелювання)
const SEESAW_MAX_RISE_HEAVY := 128.0 # стеля для важкого: 8 тайлів
## Прицільний кидок: важкий хапає легкого (X), цілиться стіком, відпускає — легкий летить.
const THROW_SPEED := 520.0    # швидкість кидка. Ноги легкого над підлогою: вертикально ≈8.2 тайла, під 45° летить
                              # ≈14.9 тайла, найдалі під ≈66° — ≈15.7 (tests/test_reach.gd). Більше, ніж дає сама
                              # швидкість, бо старт з голови важкого (+1.1 тайла, і падає нижче точки кидка),
                              # а в польоті легкий кермує: на крутому куті розганяється вбік до BUMP_VX
const THROW_MIN_UP := 0.2     # мінімальна частка «вгору» в прицілі: кидати в підлогу не можна
const THROW_AIM_DEADZONE := 0.3 # стік ближче до центру — приціл не змінюється (лишається останній)
const THROW_AIM_TURN_DEG := 90.0 # клавіші й хрестовина обертають приціл з цією швидкістю, °/с:
                                 # від стартових 45° до вертикалі — за пів секунди
const THROW_PREVIEW_STEPS := 90 # на скільки кроків (1.5 с) малюємо пунктир траєкторії

## Персональні здібності на Y (ADR-0007). Важкий: гиря-підставка, легкий: батіг-підтягування.
const KETTLEBELL_SIZE := 14.0      # гиря — блок 14×14 (трохи менше тайла, щоб влазила в щілину на тайл)
const KETTLEBELL_GRAVITY := 2100.0 # гиря падає швидше за героїв: скинута в повітрі, летить попереду важкого
const KETTLEBELL_MAX_FALL := 480.0
const KETTLEBELL_FRICTION := 1200.0 # як швидко гиря зупиняється, ковзнувши по землі після батога
const KETTLEBELL_WEIGHT := 2.0     # вага на підкидній дошці: як важкий
const KETTLEBELL_REACH := 6.0      # на скільки (пів тайла) поруч важкий дотягується, щоб підняти гирю
const KETTLEBELL_PLACE_GAP := 1.0  # зазор між важким і покладеною гирею
const KETTLEBELL_DROP_SPEED := 60.0 # скинута в повітрі гиря одразу летить униз з цією швидкістю
const KETTLEBELL_CARRY_JUMP := 1.0 # множник стрибка, поки важкий несе гирю (1 — без штрафу)
const WHIP_RANGE := 64.0           # дальність батога: 4 тайли від центру легкого
const WHIP_HIT_PAD := 4.0          # наскільки батіг «пробачає» промах повз ціль (по краях її рамки)
const WHIP_COOLDOWN := 0.5         # пауза між ударами батога, с
## Приціл батога (як кидок важкого): затиснув Y — легкий стоїть і цілиться, відпустив — удар.
const WHIP_AIM_DEADZONE := 0.3     # стік ближче до центру — приціл не змінюється (лишається останній)
const WHIP_AIM_TURN_DEG := 180.0   # клавіші й хрестовина повертають приціл до натиснутого напрямку
                                   # з цією швидкістю, °/с: з горизонталі на діагональ — за ¼ с
const WHIP_TAP_STEPS := 10         # відпустив Y раніше (≈0.17 с) — швидкий удар уперед, куди дивиться
const WHIP_ASSIST_COS := 0.707     # автонаведення: ціль у межах ±45° від прицілу (косинус кута)
                                   # притягує удар до центру своєї рамки
const WHIP_PULL_TIME := 0.4        # за скільки секунд підтягнута ціль долітає до легкого
const WHIP_LAND_GAP := 2.0         # зазор між легким і тим, кого він підтягнув
const WHIP_MAX_STEP_X := 8.0       # найбільший горизонтальний зсув підтягнутого за крок (наздоганяє після стіни)
const WHIP_PULL_GRACE := 30        # скільки кроків після розрахункового часу ще чекаємо приземлення

## Ривок у повітрі (RB, лише легкий, design/abilities.md): різкий ривок строго вбік. На підйомі чи
## в верхній точці — без гравітації (зависає на висоті). Якщо легкий уже падає, ривок падіння не гасить:
## лише штовхає вбік, а вниз він летить як завжди — так ривок не рятує від запізнілого стрибка.
## Один за стрибок: відновлюється, щойно легкий стоїть на будь-якій опорі. Афіш не рве (це шолом).
## На підйомі й у верхній точці спершу мить завмирання (легкий зависає на місці, «набирає» ривок),
## далі сам ривок. На спуску завмирання немає: ривок одразу штовхає вбік, інакше легкий біля
## землі впав би за час завмирання й ривок не дав би зсуву.
const DASH_DIST := 64.0   # на скільки зсуває ривок: 4 тайли по горизонталі, висоти не додає
const DASH_STEPS := 11    # скільки кроків летить (≈0.18 с): увесь цей час легкий не падає й не кермує
const DASH_SPEED := DASH_DIST / (DASH_STEPS * STEP) # ≈349 од./с — у ≈3.3 раза швидше за біг легкого (106).
                                                    # Після ривка швидкість гасне до бігової
const DASH_FREEZE_STEPS := 3 # скільки кроків легкий завмирає перед ривком на підйомі (0.05 с): стоїть
                             # у повітрі, не кермує — пауза, щоб ривок читався як удар

## Ящики (P3, docs/design/abilities.md): лише штовхаються й тягнуться батогом, не носяться.
const CRATE_SIZE := 16.0           # ящик — рівно тайл: сходинка на 1 тайл, затуляє прірву на тайл
const CRATE_GRAVITY := KETTLEBELL_GRAVITY   # падає, як гиря: важкий дерев'яний ящик
const CRATE_MAX_FALL := KETTLEBELL_MAX_FALL
const CRATE_FRICTION := 1200.0     # як швидко ящик зупиняється, ковзнувши по землі після батога
const CRATE_WEIGHT := 2.0          # вага на підкидній дошці: як важкий і гиря
## Яку частку заходу героя в ящик забирає ящик (решту героя відштовхує назад), як у поштовхах героїв.
const CRATE_PUSH_SHARE_HEAVY := 0.5          # важкий штовхає ящик удвічі повільніше за біг (≈2.25 тайла/с)
const CRATE_PUSH_SHARE_LIGHT := PUSH_SHARE_HEAVY # легкий ледь зсуває ящик, як і важкого (≈0.3 тайла/с)
## Плити-кнопки: тіло натискає плиту, коли стоїть ногами в її клітинці й заходить на неї хоча б на
## стільки (чверть тайла) — щоб плита не спрацьовувала від самого краєчка.
const PLATE_MIN_OVERLAP := 4.0
const PLATE_WEIGHT := 1.0       # звичайну плиту тисне будь-хто: легкий (вага 1), важкий, ящик
const HEAVY_PLATE_WEIGHT := 2.0 # важку плиту (v2) тисне лише вага від 2: важкий чи ящик; легкий сам — ні
## Крихка полиця (v2, design/mechanics-v2.md 4.2, варіант N=1): тримає вагу 1 (легкого), ламається
## миттєво й назавжди від ваги 2: важкий, ящик, піраміда, легкий на ящику. Вага передається крізь стос.
const FRAGILE_BREAK_WEIGHT := 2.0
## Ліфт-противага (v2, design/mechanics-v2.md 4.1): дві платформи на одному тросі. Важча сторона (вага крізь
## стос: піраміда 3, легкий на ящику 3) їде вниз, легша вгору; рівні ваги (і порожні платформи) — до
## положення рівноваги, як на карті. Хід — LevelData.LIFT_REACH тайлів угору й униз від рівноваги.
const LIFT_SPEED := 32.0 # швидкість платформи: 2 тайли/с — від рівноваги до краю за 1 с, весь хід (4) за 2 с
const LIFT_THICK := 4.0  # товщина платформи: чверть тайла, під нею можна стояти, якщо вистачає місця
## Канат із натягом (v2, design/mechanics-v2.md 5.1): поки хтось стоїть у зоні T і тримає X, канат натягнутий
## його вагою. Натягнутий канат — підлога згори (знизу й збоку проходиш) лише для легкого. Відпустили —
## канат одразу провисає, і легкий падає (лише звичайний coyote дає мить відстрибнути).
const ROPE_TENSION_WEIGHT := 2.0 # натяг дає вага від 2: важкий натягує, легкий сам собі — ні (лише наполовину)
## Натягнутий канат тримає вагу до 1 (крізь стос): лише легкого. Важкий, ящик, легкий з ящиком на голові
## провалюються: канат під ними провисає до дна.
const ROPE_CARRY_WEIGHT := 1.0
## Правила v2 (ADR-0010): батіг чіпляється лише за кільця й підтягує легкого до кільця.
const RING_SIZE := 6.0  # рамка кільця для влучання батогом (в одиницях, по центру клітинки), плюс WHIP_HIT_PAD
const RING_GRIP := 2.0  # наприкінці підтягування голова легкого на стільки одиниць нижче центру кільця
## Позначка «гирі немає» (правила v2) у Kettlebell.holder: не в руках (≥ 0) і не на рівні (-1).
const BELL_ABSENT := -2

const EMPTY_INPUT := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false,
		"ability": false, "aim_digital": false, "dash": false}


## Спільне для всього, що рухається тайлами: героїв і гирі.
class Body:
	var x := 0.0
	var y := 0.0
	var w := 10.0
	var h := 14.0
	var vx := 0.0
	var vy := 0.0
	var prev_x := 0.0  # позиція на початку кроку (для інтерполяції рендеру)
	var prev_y := 0.0
	var on_ground := false
	var standing_on := -1 # id героя, на якому стоїть, або -1
	var on_crate := -1    # індекс ящика, на якому стоїть, або -1
	var air_top_y := 0.0  # найвища точка поточного польоту (для висоти падіння)
	var launched := false  # летить після удару пузом або кидка: не гальмує в повітрі, рве афіші
	## Політ від батога: за pull_n кроків долітає до легкого (горизонталь наздоганяє розрахункову).
	var pull_n := 0       # 0 — не летить
	var pull_k := 0       # скільки кроків уже летить
	var pull_x0 := 0.0
	var pull_dx := 0.0

	func bottom() -> float:
		return y + h

	func pulled() -> bool:
		return pull_n > 0


## Гиря важкого. Одна на рівні; holder — хто несе (лише важкий), -1 — лежить на рівні,
## BELL_ABSENT — гирі немає (правила v2).
class Kettlebell extends Body:
	var holder := -1

	func to_array() -> Array:
		return [x, y, vx, vy, on_ground, standing_on, on_crate, air_top_y, holder, pull_n, pull_k, pull_x0, pull_dx]


## Ящик (P3). Падає, стоїть на тайлах, ящиках, гирі, краях дошки й головах героїв; герої штовхають
## його збоку й стають на нього згори. home — звідки повертається, впавши в прірву.
class Crate extends Body:
	var home := Vector2.ZERO
	var moved_x := 0.0 # зсув за поточний крок (поштовхи, батіг), щоб везти тих, хто стоїть зверху

	func to_array() -> Array:
		return [x, y, vx, vy, on_ground, standing_on, on_crate, air_top_y, pull_n, pull_k, pull_x0, pull_dx]


class Player extends Body:
	var id := 0
	var body := 0
	var moved_x := 0.0 # фактичний зсув за останній крок (щоб везти того, хто стоїть зверху)
	var coyote := 0.0
	var buffer := 0.0
	var prev_jump := false
	var facing := 1
	var bump_cd := 0.0     # скільки ще чекати до наступного удару
	var prev_bump := false
	var wants_bump := false # натиснув удар у цьому кроці (обробляється після вводу всіх)
	var prev_action := false
	var wants_action := false
	var released_action := false
	var aiming := false     # важкий тримає напарника й цілиться
	var aim := Vector2.ZERO # напрям кидка (одиничний)
	var held_by := -1       # легкого тримає важкий з цим id
	var seesaw_flight := false   # летить угору після дошки: відпущений стрибок не зрізає висоту
	var seesaw_jump_from := -1   # з якого нижнього краю стрибнув: дошка * 2 + бік, або -1
	var seesaw_jump_tick := -1000 # на якому кроці стрибнув з нижнього краю (вчасний стрибок «до»)
	var seesaw_launch_tick := -1000 # на якому кроці дошка підкинула (вчасний стрибок «після»)
	var seesaw_launch_y := 0.0   # звідки підкинуло (y героя на піднятому краю)
	var seesaw_timed_rise := 0.0 # на яку висоту злетить, якщо впіймає ритм стрибком «після»
	var seesaw_memory := 0.0     # висота останнього підкидання з дошки (храповик); 0 — немає
	var seesaw_chain := false    # останнє підкидання з дошки було вчасним (ланка ланцюжка ритму)
	var seesaw_bonus_ready := false # ще можна впіймати ритм стрибком «після»
	var seesaw_launch_from := -1 # з якого краю підкинуло востаннє: дошка * 2 + бік, або -1
	var prev_ability := false
	var wants_ability := false   # натиснув Y у цьому кроці
	var whip_aiming := false     # легкий тримає Y і цілиться батогом
	var whip_aim := Vector2.ZERO # напрям прицілу батога (одиничний), до автонаведення
	var whip_hold := 0           # скільки кроків тримає Y (коротко — швидкий удар уперед)
	var whip_fire := false       # відпустив Y у цьому кроці: батіг б'є (обробляється після вводу всіх)
	var whip_cd := 0.0           # скільки ще чекати до наступного удару батогом
	var braced := false          # на початку кроку стояв на твердому (не на напарнику): опора для батога
	var firm := false            # на початку кроку мав опору для стрибка: земля або напарник, що сам стоїть
	var prev_dash := false
	var dash_ready := true       # ривок доступний: відновлюється на опорі, витрачається в повітрі
	var dash_left := 0           # кроків ривка, що лишилися (завмирання на підйомі + політ), +1 на
	                             # завершальний (гасить швидкість); 0 — не ривок. Більше за DASH_STEPS — ще завмирання
	var dash_dir := 1
	var dash_fall := false       # ривок почато на спуску: падіння триває, ривок лише штовхає вбік
	var ring_pull := -1          # v2: батіг підтягує легкого до цього кільця (індекс level.rings), або -1
	var grip_rope := -1          # v2: тримає X у зоні T цього каната (індекс level.ropes), або -1
	var on_rope := -1            # v2: стоїть на цьому канаті (індекс level.ropes), або -1
	var lift_stand := -1         # v2: наприкінці кроку їде на платформі (ліфт * 2 + бік: 0 — u, 1 — v), або -1
	var lift_air := -1           # v2: зістрибнув із цієї платформи й летить над нею — досі важить на ній, або -1

	## Чи летить ривком саме зараз (для рендеру).
	func dashing() -> bool:
		return dash_left > 1

	## Ривок у фазі завмирання: легкий висить на місці перед ривком.
	func dash_frozen() -> bool:
		return dash_left > DASH_STEPS

	func to_array() -> Array:
		return [x, y, vx, vy, on_ground, standing_on, coyote, buffer, prev_jump, facing,
				launched, bump_cd, prev_bump, prev_action, aiming, aim, held_by,
				seesaw_flight, seesaw_jump_from, seesaw_jump_tick, seesaw_launch_tick,
				seesaw_launch_y, seesaw_timed_rise, seesaw_memory, seesaw_chain, seesaw_bonus_ready,
				seesaw_launch_from,
				prev_ability, whip_cd, whip_aiming, whip_aim, whip_hold, moved_x,
				pull_n, pull_k, pull_x0, pull_dx,
				prev_dash, dash_ready, dash_left, dash_dir, dash_fall, on_crate, ring_pull,
				grip_rope, on_rope, lift_stand, lift_air]


var level: LevelData
var tick := 0
var players: Array[Player] = []
## Події останнього кроку: [{ "type": "jump"|"land"|"land_on_partner"|"fell"|"bump"|"throw"
## |"seesaw"|"seesaw_timed"|"seesaw_miss"|"poster_broken"|"star"|"exit_open"|"room_complete"
## |"kettlebell_place"|"kettlebell_drop"|"kettlebell_blocked"|"kettlebell_pickup"
## |"plate_down"|"plate_up"|"plate_latch"|"door_open"|"door_close"|"crate_land"|"crate_return"
## |"dash" (натиснув ривок)|"dash_go" (легкий рушає: після завмирання чи одразу на спуску)
## |"fragile_crack" (на цілу полицю вперше стала вага)|"fragile_break" (полиця зламалась)
## |"lift_start" / "lift_stop" (ліфт рушив / став; riders — id героїв на ньому, blocked — став не на краю)
## |"lift_push" (ліфт виштовхнув когось зі шляху)
## |"rope_grip" / "rope_release" (взявся за канат у зоні T / відпустив; index — канат)
## |"rope_taut" (канат натягнувся; id — хто тримає) / "rope_slack" (провис; id — хто тримав, riders — id тих,
## хто стояв на канаті)|...,
## "id": int, ... }]. Подіям об'єктів світу id — герой, що натиснув плиту, або -1.
## Рендер і вібрація читають їх, але не змінюють стан.
var events: Array[Dictionary] = []
var star_taken: Array[bool] = [] # за індексом level.stars
var completed := false           # обидва дійшли до відчиненого виходу
## Який край кожної підкидної дошки внизу (за індексом level.seesaws): 0 — лівий, 1 — правий.
var seesaw_down: Array[int] = []
## Підказка ритму для кожного героя (за id), рахується наприкінці кроку для рендеру; на стан не впливає.
## seesaw_window — стрибок у наступному кроці зарахувався б у ритм (вікно «до» чи «після» відкрите);
## seesaw_cue — 0..1, наростає, поки напарник (гиря, ящик) падає на піднятий край, 1 — вікно відкрите;
## seesaw_cue_edge — нижній край, на якому стоїть герой (дошка * 2 + бік), або -1.
var seesaw_window: Array[bool] = []
var seesaw_cue: Array[float] = []
var seesaw_cue_edge: Array[int] = []
## Гиря важкого (ADR-0007). На старті в руках важкого, якщо карта не кладе її символом W.
var bell := Kettlebell.new()
## Об'єкти світу (P3). Ящики — за індексом level.crate_cells, плити — level.plates, двері — level.doors.
var crates: Array[Crate] = []
var plate_down: Array[bool] = []    # плита натиснута (зокрема зафіксована «на один раз»)
var plate_latched: Array[bool] = [] # плита «на один раз» уже спрацювала — натиснута назавжди
var door_open: Array[bool] = []
## Крихкі полиці (v2) за індексом level.fragiles. broken — зламана назавжди (тайли вже порожні);
## cracked — на ній уже хтось стояв: тріщини видно й далі; load — вага на ній наприкінці кроку.
var fragile_broken: Array[bool] = []
var fragile_cracked: Array[bool] = []
var fragile_load: Array[float] = []
## Ліфти-противаги (v2) за індексом level.lifts. offset — на скільки одиниць платформа u нижче за своє
## місце на карті (v — на стільки ж вище): від -LIFT_REACH до +LIFT_REACH тайлів, 0 — рівновага.
## move — куди їхала u за останній крок: 1 — униз, -1 — угору, 0 — стоїть (рушила/стала — події).
## load — вага на платформах наприкінці кроку: [u0, v0, u1, v1, ...]. prev — offset на початку кроку
## (для інтерполяції рендеру).
var lift_offset: Array[float] = []
var lift_move: Array[int] = []
var lift_load: Array[float] = []
var lift_prev: Array[float] = []
## Канати (v2) за індексом level.ropes. tension — вага того, хто тримає канат у зоні T (0 — ніхто, 1 — легкий,
## 2 — важкий); taut — натягнутий (tension ≥ ROPE_TENSION_WEIGHT): лише тоді тримає легкого.
var rope_tension: Array[float] = []
var rope_taut: Array[bool] = []


func _init(lvl: LevelData) -> void:
	level = lvl
	for i in lvl.spawns.size():
		var p := Player.new()
		p.id = i
		p.body = i # слот 0 — важкий, слот 1 — легкий
		var b := BODIES[p.body]
		p.w = b.w
		p.h = b.h
		_place_at_spawn(p)
		players.append(p)
		seesaw_window.append(false)
		seesaw_cue.append(0.0)
		seesaw_cue_edge.append(-1)
	for i in lvl.stars.size():
		star_taken.append(false)
	for i in lvl.seesaws.size():
		seesaw_down.append(0)
	bell.w = KETTLEBELL_SIZE
	bell.h = KETTLEBELL_SIZE
	if lvl.is_v2():
		# Правила v2: гирі немає ні в руках, ні на рівні. Стоїть далеко за межами карти й ніде не діє
		bell.holder = BELL_ABSENT
		bell.x = -10.0 * TILE
		bell.y = -10.0 * TILE
	elif lvl.kettlebell_cell.x >= 0:
		var c := lvl.kettlebell_cell
		bell.x = c.x * TILE + (TILE - bell.w) / 2
		bell.y = (c.y + 1) * TILE - bell.h
	else:
		bell.holder = HEAVY
		_carry_bell(players[HEAVY])
	bell.prev_x = bell.x
	bell.prev_y = bell.y
	bell.air_top_y = bell.y
	for c in lvl.crate_cells:
		var crate := Crate.new()
		crate.w = CRATE_SIZE
		crate.h = CRATE_SIZE
		crate.x = c.x * TILE + (TILE - crate.w) / 2
		crate.y = (c.y + 1) * TILE - crate.h
		crate.home = Vector2(crate.x, crate.y)
		crate.prev_x = crate.x
		crate.prev_y = crate.y
		crate.air_top_y = crate.y
		crates.append(crate)
	for i in lvl.plates.size():
		plate_down.append(false)
		plate_latched.append(false)
	for i in lvl.doors.size():
		door_open.append(false)
	for i in lvl.fragiles.size():
		fragile_broken.append(false)
		fragile_cracked.append(false)
		fragile_load.append(0.0)
	for i in lvl.lifts.size():
		lift_offset.append(0.0)
		lift_move.append(0)
		lift_load.append_array([0.0, 0.0])
		lift_prev.append(0.0)
	for i in lvl.ropes.size():
		rope_tension.append(0.0)
		rope_taut.append(false)


## Стан об'єктів світу для знімків детермінізму (тайли дверей — у level.tiles).
func world_state() -> Array:
	return [crates.map(func(c: Crate) -> Array: return c.to_array()), plate_down, plate_latched, door_open,
			fragile_broken, fragile_cracked, fragile_load, lift_offset, lift_move, lift_load,
			rope_tension, rope_taut]


func body_of(p: Player) -> Dictionary:
	return BODIES[p.body]


func step(inputs: Array) -> void:
	events.clear()
	for p in players:
		p.prev_x = p.x
		p.prev_y = p.y
		# Опору для батога беремо до стрибка: натиснув стрибок і Y разом — батіг ще тягне
		p.braced = p.on_ground and p.standing_on == -1
	# Опору для стрибка теж беремо до вводу: інакше важкий, що стрибнув раніше в черзі,
	# забрав би опору в легкого в тому самому кроці, і результат залежав би від порядку гравців
	for p in players:
		p.firm = _has_support(p)
	bell.prev_x = bell.x
	bell.prev_y = bell.y
	for c in crates:
		c.prev_x = c.x
		c.prev_y = c.y
		c.moved_x = 0.0
	for i in lift_offset.size():
		lift_prev[i] = lift_offset[i]
	for p in players:
		var inp: Dictionary = inputs[p.id] if p.id < inputs.size() else EMPTY_INPUT
		_apply_input(p, inp)
	for p in players:
		_expire_seesaw_window(p)
	_apply_bumps()
	_apply_actions()
	_apply_abilities()
	# Натяг канатів — до руху: усі герої цього кроку бачать той самий канат, незалежно від порядку
	_update_ropes()
	# Ящики й гиря рухаються раніше за героїв: скинута в повітрі гиря встигає відлетіти з-під ніг важкого
	_move_crates()
	_move_bell()
	for p in players:
		_move(p)
	_separate_players()
	for p in players:
		_check_fall(p)
		# Фактичний зсув за крок з усіма поштовхами (його читають гиря на голові й наступний крок)
		p.moved_x = p.x - p.prev_x
	_bell_follow()
	_crates_follow()
	_check_bell_fall()
	_check_crates_fall()
	_update_fragiles()
	_update_lifts()
	_update_plates_and_doors()
	_check_goals()
	tick += 1
	_update_seesaw_cues()


func _apply_input(p: Player, inp: Dictionary) -> void:
	var b := body_of(p)
	var move := clampf(inp.get("move_x", 0.0), -1.0, 1.0)
	var jump: bool = inp.get("jump", false)
	var bump: bool = inp.get("bump", false)
	p.wants_bump = bump and not p.prev_bump
	p.prev_bump = bump
	p.bump_cd = maxf(0.0, p.bump_cd - STEP)
	var action: bool = inp.get("action", false)
	p.wants_action = action and not p.prev_action
	p.released_action = not action and p.prev_action
	p.prev_action = action
	var ability: bool = inp.get("ability", false)
	p.wants_ability = ability and not p.prev_ability
	p.prev_ability = ability
	p.whip_cd = maxf(0.0, p.whip_cd - STEP)
	if p.body == LIGHT:
		_whip_aim_input(p, inp, ability)
	if _dash_update(p, inp):
		return

	# Важкий цілиться, сам стоїть, стрибок і удар вимкнені. Приціл «залипає»: змінюється лише
	# від вводу напрямку, без нього лишається останній. Стік задає напрям прямо, клавіші й
	# хрестовина плавно обертають його
	if p.aiming:
		var my := clampf(inp.get("move_y", 0.0), -1.0, 1.0)
		if inp.get("aim_digital", false):
			p.aim = _turn_aim(p, move, my)
		elif Vector2(move, my).length() >= THROW_AIM_DEADZONE:
			p.aim = _aim_from(p, move, my)
		if p.aim.x != 0.0: # строго вгору — лишаємося обличчям туди, куди й були
			p.facing = 1 if p.aim.x > 0.0 else -1
		move = 0.0
		p.wants_bump = false
	# Легкий цілиться батогом (і в кроці удару): стоїть, стік лише повертає приціл, стрибка немає
	if p.whip_aiming or p.whip_fire:
		move = 0.0
	# Тримає канат (v2): стоїть на місці, без стрибка й удару. Відпустив X — рухається вже в цьому кроці
	var gripping := p.grip_rope != -1 and action
	if gripping:
		move = 0.0
		p.wants_bump = false
	# Легкий у руках: рухатися не може, стрибок — вирватися
	if p.held_by != -1:
		if jump and not p.prev_jump:
			_release_held(p)
		else:
			p.prev_jump = jump
			return
	# Летить від батога: без керування, рівна гравітація (так політ точно приходить до легкого)
	if p.pulled():
		p.prev_jump = jump
		p.vy += float(b.gravity) * STEP
		return

	# Горизонталь. Запущений ударом пузом летить за інерцією й лише трохи підрулює.
	if p.launched:
		var limit := maxf(BUMP_VX, absf(p.vx))
		p.vx = clampf(p.vx + move * BUMP_STEER * STEP, -limit, limit)
	elif move != 0.0:
		var accel: float = b.accel_ground if p.on_ground else b.accel_air
		p.vx = move_toward(p.vx, move * b.run_speed, accel * STEP)
		p.facing = int(signf(move))
	else:
		var decel: float = b.friction if p.on_ground else b.accel_air * 0.5
		p.vx = move_toward(p.vx, 0.0, decel * STEP)

	# Стрибок: coyote time + буфер натискання + змінна висота
	# Під час прицілу клавіша стрибка (W/↑) — це «вгору», стрибка немає
	var pressed := jump and not p.prev_jump and not p.aiming and not p.whip_aiming and not p.whip_fire \
			and not gripping
	var released := not jump and p.prev_jump
	p.prev_jump = jump
	# Coyote дає лише тверда опора: земля або напарник, що сам стоїть. Поки напарник у повітрі,
	# coyote не поповнюється (і обнуляється), а стрибок з його голови — окремий, слабший (нижче)
	if p.firm:
		p.coyote = COYOTE
	elif p.on_ground:
		p.coyote = 0.0
	else:
		p.coyote = maxf(0.0, p.coyote - STEP)
	p.buffer = BUFFER if pressed else maxf(0.0, p.buffer - STEP)
	# Стоїть на голові напарника, який летить: відштовхнутися можна, але без опори
	var air_push := not p.firm and p.on_ground and p.standing_on != -1
	if p.buffer > 0.0 and (p.coyote > 0.0 or air_push):
		var mult := _carry_jump_mult(p)
		if air_push:
			mult *= AIR_PUSH_MULT
			_recoil(players[p.standing_on])
		p.vy = -b.jump_vel * mult
		p.buffer = 0.0
		p.coyote = 0.0
		var edge := _low_edge_of(p)
		if edge != -1:
			p.seesaw_jump_from = edge
			p.seesaw_jump_tick = tick
		p.on_ground = false
		p.standing_on = -1
		events.append({"type": "jump", "id": p.id})
	# Вчасний стрибок «після»: дошка щойно підкинула, а гравець натиснув стрибок, ще летячи вгору
	if pressed and p.seesaw_bonus_ready and p.vy < 0.0 \
			and tick - p.seesaw_launch_tick <= SEESAW_TIMING_LATE:
		var rise := p.seesaw_timed_rise
		# Ланцюжок перервано (ритм не додає висоти) — політ не чіпаємо, лише зараховуємо ланку:
		# перерахунок швидкості з поточної точки дав би трохи вищий політ, ніж звичайне підкидання
		if rise > p.seesaw_memory:
			# Гравітацію цього кроку ще буде застосовано нижче — компенсуємо, щоб висота була точна
			p.vy = _seesaw_vy(p, rise) - float(b.gravity) * STEP
		p.seesaw_memory = rise
		p.seesaw_chain = true
		p.seesaw_bonus_ready = false
		p.buffer = 0.0
		events.append({"type": "seesaw_timed", "id": p.id, "rise": rise,
				"board": p.seesaw_launch_from / 2, "side": p.seesaw_launch_from % 2})
	if released and p.vy < 0.0 and not p.launched and not p.seesaw_flight:
		p.vy *= JUMP_CUT

	p.vy = minf(p.vy + _air_gravity(b, p.vy, jump) * STEP, b.max_fall)


## Гравітація героя за крок: швидше вниз, повільніше біля верхньої точки (якщо тримаєш стрибок).
## Спільна для справжнього кроку й прогнозу підказки ритму.
func _air_gravity(b: Dictionary, vy: float, jump: bool) -> float:
	var g: float = b.gravity
	if vy > 0.0:
		g *= b.fall_mult
	elif jump and absf(vy) < APEX_SPEED:
		g *= b.apex_mult
	return g


## Протидія поштовху з голови в повітрі: того, від кого відштовхнулися, відкидає вниз.
func _recoil(q: Player) -> void:
	var push := AIR_PUSH_RECOIL_HEAVY if q.body == HEAVY else AIR_PUSH_RECOIL_LIGHT
	# Легкий летів ривком: поштовх обриває ривок, інакше ривок погасив би відкидання вниз
	if q.dash_left > 0:
		_end_dash(q)
	q.vy = minf(q.vy + push, float(body_of(q).max_fall))


## Напрям кидка зі стіка. Без стіка — 45° туди, куди дивиться важкий. Завжди трохи вгору.
func _aim_from(p: Player, mx: float, my: float) -> Vector2:
	var v := Vector2(mx, my)
	if v.length() < THROW_AIM_DEADZONE:
		v = Vector2(p.facing, -1.0)
	return _clamp_aim(v.normalized(), p.facing)


## Не нижче за мінімальний кут над горизонтом (одиничний вектор; side — бік, якщо x = 0).
func _clamp_aim(v: Vector2, side: int) -> Vector2:
	if v.y > -THROW_MIN_UP:
		v.y = -THROW_MIN_UP
		v.x = signf(v.x if v.x != 0.0 else float(side)) * sqrt(1.0 - THROW_MIN_UP * THROW_MIN_UP)
	return v


## Цифровий приціл (клавіші, хрестовина): ←/→ обертають напрям по дузі ліворуч/праворуч
## (через вертикаль можна за спину), ↑ — до вертикалі, ↓ — до горизонту на поточному боці.
## Без тригонометрії (лише множення й корінь), щоб результат був однаковий на всіх платформах.
func _turn_aim(p: Player, mx: float, my: float) -> Vector2:
	var t := deg_to_rad(THROW_AIM_TURN_DEG) * STEP # тангенс кроку повороту ≈ кут у радіанах
	var v := p.aim
	if mx != 0.0:
		# Вектор, перпендикулярний прицілу, «за годинниковою» на екрані: угору → праворуч → униз
		v = (v + Vector2(-v.y, v.x) * t * mx).normalized()
	if my < 0.0 and v.x != 0.0:
		var side := signf(v.x)
		v = (v - Vector2(-v.y, v.x) * t * side * -my).normalized()
		if signf(v.x) != side or v.y > 0.0:
			v = Vector2(0.0, -1.0) # дійшли до вертикалі — далі ↑ не крутить
	elif my > 0.0:
		var side := signf(v.x) if v.x != 0.0 else float(p.facing)
		v = (v + Vector2(-v.y, v.x) * t * side * my).normalized()
	return _clamp_aim(v, p.facing)


## Тип зони, у якій герой стоїть ногами (клітинка над ногами).
func zone_of(p: Player) -> int:
	return level.zone_at(floori((p.x + p.w / 2) / TILE), floori((p.bottom() - 1.0) / TILE))


## Хто стоїть у героя на голові, або -1.
func rider_of(p: Player) -> int:
	for q in players:
		if q.standing_on == p.id:
			return q.id
	return -1


## Кого важкий може схопити для кидка: легкий поруч перед ним або на голові, обидва в зоні кидка.
func grab_target(p: Player) -> int:
	if p.body != HEAVY or not p.on_ground or p.aiming or zone_of(p) != LevelData.ZONE_THROW:
		return -1
	for q in players:
		if q != p and q.body == LIGHT and q.held_by == -1 and (q.on_ground or q.standing_on == p.id) \
				and _in_bump_reach(p, q):
			return q.id
	return -1


## Чи показувати над важким підказку X.
func can_throw(p: Player) -> bool:
	return grab_target(p) != -1


## Дія X: натиснув — схопив напарника, тримаєш — цілишся, відпустив — кинув.
## На кроці 3.2 X також застосовуватиме реквізит.
func _apply_actions() -> void:
	for p in players:
		if p.aiming:
			if p.released_action:
				_throw(p)
			continue
		if not p.wants_action:
			continue
		var t := grab_target(p)
		if t == -1:
			continue
		var q := players[t]
		q.held_by = p.id
		q.whip_aiming = false # схопили, поки цілився батогом, — без удару
		q.standing_on = -1
		q.on_ground = false
		q.launched = false
		q.vx = 0.0
		q.vy = 0.0
		p.aiming = true
		p.aim = _aim_from(p, 0.0, 0.0)
		p.vx = 0.0
		_hold_above(p, q)
		events.append({"type": "grab", "id": p.id, "target": q.id})


func _throw(p: Player) -> void:
	p.aiming = false
	var q := _held_by_player(p)
	if q == null:
		return
	q.held_by = -1
	q.vx = p.aim.x * THROW_SPEED
	q.vy = p.aim.y * THROW_SPEED
	q.launched = true
	q.coyote = 0.0
	q.buffer = 0.0
	q.facing = 1 if p.aim.x >= 0.0 else -1
	q.air_top_y = q.y
	events.append({"type": "throw", "id": p.id, "target": q.id})


func _release_held(q: Player) -> void:
	var p := players[q.held_by]
	p.aiming = false
	q.held_by = -1
	q.prev_jump = true
	q.vy = -body_of(q).jump_vel * 0.6 # зістрибує з рук
	events.append({"type": "jump", "id": q.id})


func _held_by_player(p: Player) -> Player:
	for q in players:
		if q.held_by == p.id:
			return q
	return null


## Легкий у руках — над головою важкого.
func _hold_above(p: Player, q: Player) -> void:
	q.x = p.x + (p.w - q.w) / 2
	q.y = p.y - q.h
	q.air_top_y = q.y


## Траєкторія кидка для пунктиру: та сама фізика польоту, без зміни стану (афіші не рве).
func throw_preview(p: Player) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var q := _held_by_player(p)
	if q == null:
		return pts
	var b := body_of(q)
	var x := q.x + q.w / 2
	var y := q.y + q.h / 2
	var vx := p.aim.x * THROW_SPEED
	var vy := p.aim.y * THROW_SPEED
	for i in THROW_PREVIEW_STEPS:
		var g: float = b.gravity * (b.fall_mult if vy > 0.0 else 1.0)
		vy = minf(vy + g * STEP, b.max_fall)
		x += vx * STEP
		y += vy * STEP
		var tx := floori(x / TILE)
		var ty := floori(y / TILE)
		if level.solid_at(tx, ty) and not level.poster_at(tx, ty):
			break
		if i % 3 == 0:
			pts.append(Vector2(x, y))
	return pts


# --- Персональні здібності (Y, ADR-0007) ------------------------------------

## Y: важкий кладе, піднімає або скидає гирю; легкий цвьохає батогом. Діє скрізь, без зон.
func _apply_abilities() -> void:
	for p in players:
		if p.body == LIGHT:
			if p.whip_fire:
				_whip(p)
			continue
		# Правила v2: гирі немає, Y важкого в резерві
		if not p.wants_ability or p.aiming or p.held_by != -1 or level.is_v2():
			continue
		_kettlebell_action(p)


func _kettlebell_action(p: Player) -> void:
	if bell.holder == p.id:
		var pos := _bell_place_pos(p)
		if not p.on_ground:
			# У повітрі гиря падає з-під ніг; якщо там тісно — кладемо перед собою
			var under := Vector2(p.x + (p.w - bell.w) / 2, p.bottom() + 1.0)
			if _bell_fits(under.x, under.y):
				pos = under
		if not _bell_fits(pos.x, pos.y):
			# Стіна чи напарник заважають: гиря лишається в руках, рендер і вібрація дають «туп»
			events.append({"type": "kettlebell_blocked", "id": p.id, "x": pos.x, "y": pos.y})
			return
		bell.holder = -1
		bell.x = pos.x
		bell.y = pos.y
		bell.prev_x = bell.x
		bell.prev_y = bell.y
		bell.vx = 0.0
		bell.vy = 0.0 if p.on_ground else maxf(p.vy, 0.0) + KETTLEBELL_DROP_SPEED
		bell.on_ground = false
		bell.standing_on = -1
		bell.air_top_y = bell.y
		events.append({"type": "kettlebell_place" if p.on_ground else "kettlebell_drop", "id": p.id})
	elif bell.holder == -1 and _bell_in_reach(p):
		bell.holder = p.id
		bell.pull_n = 0
		bell.standing_on = -1
		bell.on_ground = false
		_carry_bell(p)
		events.append({"type": "kettlebell_pickup", "id": p.id})


## Куди лягає гиря на землі: перед важким, на рівні його ніг.
func _bell_place_pos(p: Player) -> Vector2:
	var x := p.x + p.w + KETTLEBELL_PLACE_GAP if p.facing > 0 else p.x - KETTLEBELL_PLACE_GAP - bell.w
	return Vector2(x, p.bottom() - bell.h)


## Гиря в руках — перед важким на рівні пояса (позиція для рендеру й точки, де її кладуть).
func _carry_bell(p: Player) -> void:
	bell.x = p.x + (p.w - bell.w) / 2 + p.facing * p.w * 0.5
	bell.y = p.bottom() - bell.h - 3.0
	bell.vx = 0.0
	bell.vy = 0.0
	bell.air_top_y = bell.y


## Чи влізе гиря сюди: без тайлів, без героїв і не під піднятим краєм дошки.
func _bell_fits(x: float, y: float) -> bool:
	if _box_hits_tile(x, y, bell.w, bell.h):
		return false
	for q in players:
		if x < q.x + q.w and x + bell.w > q.x and y < q.bottom() and y + bell.h > q.y:
			return false
	for c in crates:
		if x < c.x + c.w and x + bell.w > c.x and y < c.bottom() and y + bell.h > c.y:
			return false
	for i in level.seesaws.size():
		var side := 1 - seesaw_down[i]
		var e := seesaw_edge_span(i, side)
		if x + bell.w > e.x and x < e.y and y + bell.h > seesaw_edge_top(i, side) + 0.5 \
				and y < seesaw_low_top(i):
			return false
	return true


func _bell_in_reach(p: Player) -> bool:
	return bell.x < p.x + p.w + KETTLEBELL_REACH and bell.x + bell.w > p.x - KETTLEBELL_REACH \
			and bell.y < p.bottom() + KETTLEBELL_REACH and bell.bottom() > p.y - KETTLEBELL_REACH


## Гиря тверда для героїв, коли лежить чи падає сама (не в руках і не в польоті від батога).
func _bell_solid() -> bool:
	return bell.holder == -1 and not bell.pulled()


## Чи лежить гиря на краю side дошки i на висоті top.
func _bell_on_edge(i: int, side: int, top: float) -> bool:
	return _bell_solid() and _over_edge(bell, i, side) and not _over_pivot(bell, i) \
			and absf(bell.bottom() - top) < 0.5


func _move_bell() -> void:
	if bell.holder != -1:
		return
	var was_on_ground := bell.on_ground
	var fall_speed := bell.vy
	var prev_bottom := bell.bottom()
	if bell.pulled():
		_pull_step_x(bell)
	else:
		if bell.on_ground:
			bell.vx = move_toward(bell.vx, 0.0, KETTLEBELL_FRICTION * STEP)
		_move_x(bell, bell.vx * STEP)
	bell.on_ground = false
	bell.standing_on = -1
	bell.on_crate = -1
	_move_y(bell, bell.vy * STEP)
	if bell.vy >= 0.0:
		_bell_land_on_seesaw(prev_bottom)
	var arc_done := not bell.pulled() or bell.pull_k >= bell.pull_n
	if bell.vy >= 0.0 and not bell.on_ground and arc_done:
		_land_on_crates(bell, prev_bottom)
	if bell.vy >= 0.0 and not bell.on_ground and arc_done:
		_bell_land_on_players(prev_bottom)
	if bell.pulled():
		_pull_check_end(bell)
	if bell.on_ground:
		if not was_on_ground:
			events.append({"type": "kettlebell_land", "id": HEAVY, "speed": fall_speed,
					"drop": bell.y - bell.air_top_y})
		bell.air_top_y = bell.y
	else:
		bell.air_top_y = minf(bell.air_top_y, bell.y)
	# Гравітація після руху: так само, як у героїв (між гравітацією й рухом — здібності)
	if bell.pulled():
		bell.vy += KETTLEBELL_GRAVITY * STEP
	else:
		bell.vy = minf(bell.vy + KETTLEBELL_GRAVITY * STEP, KETTLEBELL_MAX_FALL)


## Гиря стає на піднятий край дошки згори; з висоти SEESAW_MIN_DROP+ перекидає її.
func _bell_land_on_seesaw(prev_bottom: float) -> void:
	for i in level.seesaws.size():
		var side := 1 - seesaw_down[i]
		if not _over_edge(bell, i, side):
			continue
		var top := seesaw_edge_top(i, side)
		if prev_bottom <= top + 0.5 and bell.bottom() >= top - 0.01:
			bell.y = top - bell.h
			bell.vy = 0.0
			bell.on_ground = true
			var drop := bell.y - bell.air_top_y
			if drop >= SEESAW_MIN_DROP and not _crate_on_low_edge(i):
				_flip_seesaw(i, bell, drop)
			return


## Гиря падає на героя — стає йому на голову (без шкоди) і їде з ним.
## По горизонталі зважаємо й на місце героя на початку кроку: якщо його щойно перенесло дією
## (хват для кидка), гиря лишається на голові, а зсув їй додасть _bell_follow.
func _bell_land_on_players(prev_bottom: float) -> void:
	for q in players:
		var over_now := bell.x + bell.w > q.x and bell.x < q.x + q.w
		var over_before := bell.x + bell.w > q.prev_x and bell.x < q.prev_x + q.w
		if not over_now and not over_before:
			continue
		if prev_bottom <= maxf(q.y, q.prev_y) + 0.5 and bell.bottom() >= q.y:
			bell.y = q.y - bell.h
			bell.vy = 0.0
			bell.on_ground = true
			bell.standing_on = q.id
			return


## Після руху героїв: гиря в руках іде за важким, гиря на голові — за тим, на кому стоїть.
func _bell_follow() -> void:
	if bell.holder == BELL_ABSENT:
		return
	if bell.holder != -1:
		_carry_bell(players[bell.holder])
		return
	if bell.standing_on == -1:
		return
	var q := players[bell.standing_on]
	var nx := bell.x + q.moved_x
	var ny := q.y - bell.h
	if not _box_hits_tile(nx, ny, bell.w, bell.h):
		bell.x = nx
		bell.y = ny
	# Гиря вперлася (стіна, стеля), а герой пішов з-під неї — падає сама
	if bell.x + bell.w <= q.x or bell.x >= q.x + q.w:
		bell.standing_on = -1
		bell.on_ground = false


## Гиря впала в прірву — повертається в руки важкому.
func _check_bell_fall() -> void:
	if bell.holder != -1 or bell.y <= level.height * TILE + FALL_MARGIN:
		return
	bell.holder = HEAVY
	bell.pull_n = 0
	bell.standing_on = -1
	bell.on_ground = false
	_carry_bell(players[HEAVY])
	bell.prev_x = bell.x
	bell.prev_y = bell.y
	events.append({"type": "kettlebell_return", "id": HEAVY})


func _overlaps_bell(p: Body, margin_y: float) -> bool:
	return p.x + p.w > bell.x + 0.01 and p.x < bell.x + bell.w - 0.01 \
			and p.bottom() > bell.y + margin_y and p.y < bell.bottom() - margin_y


## Гиря збоку — як стіна. Якщо гиря опинилася в героєві (впала поруч, прилетіла) — виштовхуємо.
func _push_out_of_bell(p: Player, start_x: float) -> void:
	if not _bell_solid() or not _overlaps_bell(p, 0.5):
		return
	var to_left := bell.x - p.w - p.x
	var to_right := bell.x + bell.w - p.x
	var dx := 0.0
	if start_x + p.w <= bell.x + 0.5:
		dx = to_left
	elif start_x >= bell.x + bell.w - 0.5:
		dx = to_right
	else:
		dx = to_left if -to_left < to_right else to_right
	_move_x(p, dx)
	p.vx = 0.0
	p.launched = false


## Згори гиря — підлога.
func _land_on_bell(p: Player, prev_bottom: float) -> void:
	if not _bell_solid() or p.x + p.w <= bell.x or p.x >= bell.x + bell.w:
		return
	if prev_bottom <= bell.y + 0.5 and p.bottom() >= bell.y:
		p.y = bell.y - p.h
		p.vy = 0.0
		p.on_ground = true


## Знизу гиря — стеля (крім гирі, що стоїть у героя на голові: її він несе вгору).
func _bell_ceiling(p: Player, prev_top: float) -> void:
	if not _bell_solid() or bell.standing_on == p.id or p.x + p.w <= bell.x or p.x >= bell.x + bell.w:
		return
	if prev_top >= bell.bottom() - 0.5 and p.y < bell.bottom():
		p.y = bell.bottom()
		p.vy = 0.0


## Гиря на голові їде вгору разом із героєм. Уперлася в стелю — тепер вона стеля й для нього:
## герой зупиняється під нею, а не влазить у гирю (інакше наступного кроку його виштовхнуло б убік).
func _lift_bell(p: Player) -> void:
	if not _bell_solid() or bell.standing_on != p.id:
		return
	_move_y(bell, p.y - bell.h - bell.y)
	if p.y < bell.bottom():
		p.y = bell.bottom()
		p.vy = 0.0


## Приціл батога (Y): натиснув — легкий стає й цілиться, тримаєш — стік чи клавіші повертають
## приціл, відпустив — удар (whip_fire, сам удар — у _apply_abilities). Приціл «залипає»: без вводу
## напрямку лишається останній. Стартовий — уперед, куди дивиться легкий. У руках важкого не цілиться.
func _whip_aim_input(p: Player, inp: Dictionary, ability: bool) -> void:
	p.whip_fire = false
	if p.whip_aiming:
		if p.held_by != -1:
			p.whip_aiming = false # схопили — приціл скасовано без удару
			return
		if not ability:
			p.whip_aiming = false
			p.whip_fire = true
			return
		p.whip_hold += 1
		_whip_steer(p, inp)
	elif p.wants_ability and p.held_by == -1 and not p.pulled():
		p.whip_aiming = true
		p.whip_hold = 1
		p.whip_aim = Vector2(float(p.facing), 0.0)
		_whip_steer(p, inp)


## Стік задає напрям прицілу прямо (плавно, будь-який кут), клавіші й хрестовина повертають його
## до натиснутого напрямку. Легкий дивиться в бік прицілу.
func _whip_steer(p: Player, inp: Dictionary) -> void:
	var v := Vector2(clampf(inp.get("move_x", 0.0), -1.0, 1.0), clampf(inp.get("move_y", 0.0), -1.0, 1.0))
	if inp.get("aim_digital", false):
		if v != Vector2.ZERO:
			p.whip_aim = _whip_turn(p.whip_aim, v.normalized())
	elif v.length() >= WHIP_AIM_DEADZONE:
		p.whip_aim = v.normalized()
	if p.whip_aim.x != 0.0: # строго вгору чи вниз — лишаємося обличчям туди, куди й були
		p.facing = 1 if p.whip_aim.x > 0.0 else -1


## Повертає одиничний v до одиничного tgt на крок WHIP_AIM_TURN_DEG коротшим шляхом
## (протилежний — через верх). Без тригонометрії, як _turn_aim: однаково на всіх платформах.
func _whip_turn(v: Vector2, tgt: Vector2) -> Vector2:
	var t := deg_to_rad(WHIP_AIM_TURN_DEG) * STEP # тангенс кроку повороту ≈ кут у радіанах
	var cross := v.x * tgt.y - v.y * tgt.x
	if cross == 0.0 and v.dot(tgt) > 0.0:
		return tgt
	var perp := Vector2(-v.y, v.x) # «за годинниковою» на екрані: праворуч → униз
	var s := signf(cross)
	if s == 0.0: # ціль рівно позаду — повертаємо через верх
		s = -1.0 if perp.y > 0.0 else 1.0
	var nv := (v + perp * t * s).normalized()
	var ncross := nv.x * tgt.y - nv.y * tgt.x
	if cross != 0.0 and signf(ncross) != signf(cross):
		return tgt # проскочили — ставимо точно
	return nv


## Батіг: удар у напрямку прицілу (швидкий удар — уперед, куди дивиться) на WHIP_RANGE,
## з автонаведенням на ціль поруч із прицілом. Стіни й афіші зупиняють лінію.
## Влучив у напарника чи гирю — ціль летить по дузі й приземляється поруч із легким.
func _whip(p: Player) -> void:
	if p.whip_cd > 0.0:
		return
	p.whip_cd = WHIP_COOLDOWN
	var dir := _whip_assist(p, _whip_raw_dir(p))
	if dir.x != 0.0:
		p.facing = 1 if dir.x > 0.0 else -1
	var from := _whip_origin(p, dir)
	var hit := _whip_trace(p, from, dir)
	var target: Body = hit.target
	var ring: int = hit.ring
	events.append({"type": "whip", "id": p.id, "hit": target != null or ring != -1,
			"target": (target as Player).id if target is Player else -1,
			"kettlebell": target == bell, "crate": crates.find(target) if target is Crate else -1,
			"ring": ring, "from": from, "to": hit.to, "dir": dir})
	if target != null:
		_start_pull(p, target)
	elif ring != -1:
		_start_ring_pull(p, ring)


## Приціл батога для рендеру (без зміни стану): лінія від легкого до місця удару й ціль, у яку
## влучить. Порожньо, якщо легкий не цілиться або тримає Y ще коротко (вийде швидкий удар).
func whip_preview(p: Player) -> Dictionary:
	if not p.whip_aiming or p.whip_hold < WHIP_TAP_STEPS:
		return {}
	var dir := _whip_assist(p, p.whip_aim, true)
	var from := _whip_origin(p, dir)
	var hit := _whip_trace(p, from, dir, true)
	hit.from = from
	hit.dir = dir
	return hit


## Звідки б'є батіг: з руки — бічного краю тіла легкого (на висоті центру) в бік удару.
## Так легкий, що стоїть на самому краю уступу, б'є вниз-уперед повз край, не звисаючи.
## Строго вгору чи вниз — з центру. Рука всередині тіла, тож крізь стіну, біля якої
## легкий стоїть, лінія не проходить: перша ж точка вже в стіні.
func _whip_origin(p: Player, dir: Vector2) -> Vector2:
	var side := 0.0 if absf(dir.x) < 0.001 else signf(dir.x)
	return Vector2(p.x + p.w / 2 + side * p.w / 2, p.y + p.h / 2)


## Напрям удару до автонаведення: приціл, а коротке натискання — горизонтально, куди дивиться.
func _whip_raw_dir(p: Player) -> Vector2:
	if p.whip_hold < WHIP_TAP_STEPS or p.whip_aim == Vector2.ZERO:
		return Vector2(float(p.facing), 0.0)
	return p.whip_aim


## Автонаведення: серед цілей у межах ±45° від прицілу, до яких лінія від легкого дістає
## без перешкод, бере найближчу до прицілу за кутом і б'є в центр її рамки. Цілі перебираємо
## у сталому порядку (герої за id, гиря, ящики), тож рівний кут вирішується однаково.
func _whip_assist(p: Player, aim: Vector2, now := false) -> Vector2:
	var center := Vector2(p.x + p.w / 2, p.y + p.h / 2)
	var best := aim
	var best_dot := WHIP_ASSIST_COS
	if level.is_v2():
		# Правила v2: наводимося лише на кільця (у порядку level.rings)
		for r in level.rings.size():
			var rc := ring_center(r)
			var rfrom := _whip_origin(p, rc - center)
			var rd := rc - rfrom
			if rd.length() < 0.001:
				continue
			var rdir := rd.normalized()
			var rdot := aim.dot(rdir)
			if rdot < best_dot:
				continue
			if _whip_trace(p, rfrom, rdir, now).ring == r:
				best = rdir
				best_dot = rdot
		return best
	for t in _whip_targets(p, now):
		var tc := Vector2(t.x + t.w / 2, t.y + t.h / 2)
		# Рука — з того боку, де ціль; лінія від руки до центру цілі
		var from := _whip_origin(p, tc - center)
		var d := tc - from
		if d.length() < 0.001:
			continue
		var dir := d.normalized()
		var dot := aim.dot(dir)
		if dot < best_dot:
			continue
		if _whip_trace(p, from, dir, now).target == t:
			best = dir
			best_dot = dot
	return best


## Усе, що батіг може підтягнути зараз, у сталому порядку.
func _whip_targets(p: Player, now := false) -> Array[Body]:
	var out: Array[Body] = []
	for q in players:
		if q != p and _whip_can_pull(p, q, now):
			out.append(q)
	if bell.holder == -1:
		out.append(bell)
	for c in crates:
		if not c.pulled():
			out.append(c)
	return out


## Лінія батога від from у напрямку dir: до стіни чи на всю дальність.
## {to, target (Body або null), ring (індекс кільця або -1)}. У правилах v2 батіг чіпляє лише кільця.
func _whip_trace(p: Player, from: Vector2, dir: Vector2, now := false) -> Dictionary:
	var to := from
	var target: Body = null
	if level.is_v2():
		var reach2 := WHIP_RANGE - absf(from.x - (p.x + p.w / 2))
		for s in range(1, int(reach2) + 1):
			var pt := from + dir * float(s)
			if level.solid_at(floori(pt.x / TILE), floori(pt.y / TILE)):
				break
			to = pt
			for r in level.rings.size():
				if _point_near_ring(pt, r):
					return {"to": to, "target": null, "ring": r}
		return {"to": to, "target": null, "ring": -1}
	# Дальність рахуємо від центру легкого: удар з руки не додає досяжності
	var reach := WHIP_RANGE - absf(from.x - (p.x + p.w / 2))
	for s in range(1, int(reach) + 1):
		var pt := from + dir * float(s)
		if level.solid_at(floori(pt.x / TILE), floori(pt.y / TILE)):
			break
		to = pt
		for q in players:
			if q != p and _whip_can_pull(p, q, now) and _point_near(pt, q):
				target = q
				break
		if target == null and bell.holder == -1 and _point_near(pt, bell):
			target = bell
		if target == null:
			for c in crates:
				if not c.pulled() and _point_near(pt, c):
					target = c
					break
		if target != null:
			break
	return {"to": to, "target": target, "ring": -1}


## Напарника тягнемо, лише коли обоє на опорі на початку кроку: легкий на твердому (важкого
## без опори не втримати; стрибок у тому ж кроці не заважає), напарник на землі, гирі, ящику,
## дошці чи голові (у польоті батіг його не чіпляє — інакше підстрибом витягували б на 7 тайлів
## і ями та помости переставали б тримати). Напарник не цілиться кидком і вони не стоять
## один на одному. Гирю й ящики батіг тягне і в повітрі (_whip_targets, _whip_trace).
## now — для лінії прицілу між кроками: опору беремо з поточного стану, тобто ту, що стане
## опорою на початку наступного кроку (тоді й прийде удар), щоб підсвітка не брехала.
func _whip_can_pull(p: Player, q: Player, now := false) -> bool:
	var p_ok := p.on_ground and p.standing_on == -1 if now else p.braced
	var q_ok := _has_support(q) if now else q.firm
	return p_ok and q_ok and q.held_by == -1 and not q.aiming and q.standing_on != p.id


## Опора для стрибка зараз: земля, гиря, ящик, дошка або напарник, що сам стоїть (як Player.firm).
func _has_support(p: Player) -> bool:
	return p.on_ground and (p.standing_on == -1 or players[p.standing_on].on_ground)


## Центр кільця r (в одиницях): середина його клітинки.
func ring_center(r: int) -> Vector2:
	var c := level.rings[r]
	return Vector2((c.x + 0.5) * TILE, (c.y + 0.5) * TILE)


func _point_near_ring(pt: Vector2, r: int) -> bool:
	var rc := ring_center(r)
	var half := RING_SIZE / 2 + WHIP_HIT_PAD
	return absf(pt.x - rc.x) <= half and absf(pt.y - rc.y) <= half


## Куди батіг підтягує легкого до кільця r (лівий край і низ тіла): під кільце, руки на кільці.
func ring_hang_point(p: Player, r: int) -> Vector2:
	var rc := ring_center(r)
	return Vector2(rc.x - p.w / 2, rc.y + RING_GRIP + p.h)


## Правила v2: батіг влучив у кільце — легкий летить по дузі за WHIP_PULL_TIME під кільце,
## там на мить зависає (швидкість гаситься) і далі падає сам, кермуючи в повітрі.
func _start_ring_pull(p: Player, r: int) -> void:
	p.ring_pull = r
	_launch_pull(p, ring_hang_point(p, r), float(body_of(p).gravity))
	p.dash_left = 0


func _point_near(pt: Vector2, b: Body) -> bool:
	return pt.x >= b.x - WHIP_HIT_PAD and pt.x <= b.x + b.w + WHIP_HIT_PAD \
			and pt.y >= b.y - WHIP_HIT_PAD and pt.y <= b.bottom() + WHIP_HIT_PAD


## Запускає ціль по дузі: за WHIP_PULL_TIME вона долітає до точки біля ніг легкого.
func _start_pull(p: Player, t: Body) -> void:
	var land := _pull_landing(p, t)
	var g: float
	if t == bell:
		g = KETTLEBELL_GRAVITY
	elif t is Crate:
		g = CRATE_GRAVITY
	else:
		g = float(body_of(t as Player).gravity)
	_launch_pull(t, land, g)


## Запускає тіло t по дузі з гравітацією g так, щоб за WHIP_PULL_TIME його низ прийшов у land
## (land.x — лівий край, land.y — низ).
func _launch_pull(t: Body, land: Vector2, g: float) -> void:
	var n := roundi(WHIP_PULL_TIME / STEP)
	t.pull_n = n
	t.pull_k = 0
	t.pull_x0 = t.x
	t.pull_dx = land.x - t.x
	# Перший рух — у цьому ж кроці без гравітації, далі гравітація перед кожним рухом:
	# y_n = y0 + n·dt·vy0 + g·dt²·n(n−1)/2
	var dy := land.y - t.bottom()
	t.vy = (dy - g * STEP * STEP * n * (n - 1) / 2.0) / (n * STEP)
	t.vx = t.pull_dx / (n * STEP)
	t.on_ground = false
	t.standing_on = -1
	t.on_crate = -1
	t.launched = false
	t.air_top_y = t.y
	if t is Player:
		var q := t as Player
		q.seesaw_flight = false
		q.seesaw_bonus_ready = false
		q.coyote = 0.0
		q.buffer = 0.0


## Точка приземлення (лівий край і низ цілі): поруч із легким. Спершу з боку, звідки летить ціль,
## якщо там є опора (на рівному); інакше з другого боку (з уступу ціль не падає назад у прірву).
func _pull_landing(p: Player, t: Body) -> Vector2:
	var bottom := p.bottom()
	var from_side := signf(t.x + t.w / 2 - (p.x + p.w / 2))
	if from_side == 0.0:
		from_side = float(p.facing)
	for need_support in [true, false]:
		for s in [from_side, -from_side]:
			var x: float = p.x + p.w + WHIP_LAND_GAP if s > 0.0 else p.x - WHIP_LAND_GAP - t.w
			if _landing_ok(t, x, bottom, need_support):
				return Vector2(x, bottom)
	return Vector2(p.x + (p.w - t.w) / 2, p.y) # тісно з обох боків — легкому на голову


func _landing_ok(t: Body, x: float, bottom: float, need_support: bool) -> bool:
	var y := bottom - t.h
	if _box_hits_tile(x, y, t.w, t.h):
		return false
	if t != bell and _bell_solid() and x < bell.x + bell.w and x + t.w > bell.x \
			and y < bell.bottom() and bottom > bell.y:
		return false
	for c in crates:
		if c != t and not c.pulled() and x < c.x + c.w and x + t.w > c.x and y < c.bottom() and bottom > c.y:
			return false
	if not need_support:
		return true
	if _box_hits_tile(x, bottom + 0.01, t.w, 1.0):
		return true
	for c in crates:
		if c != t and not c.pulled() and x < c.x + c.w and x + t.w > c.x and absf(c.y - bottom) < 0.5:
			return true
	return t != bell and _bell_solid() and x < bell.x + bell.w and x + t.w > bell.x \
			and absf(bell.y - bottom) < 0.5


## Горизонталь польоту від батога: тягнемося до розрахункової точки цього кроку.
## Застряг об стіну — ковзає вздовж неї й наздоганяє, щойно звільниться.
func _pull_step_x(t: Body) -> void:
	t.pull_k += 1
	var want := t.pull_x0 + t.pull_dx * minf(float(t.pull_k) / t.pull_n, 1.0)
	_move_x(t, clampf(want - t.x, -WHIP_MAX_STEP_X, WHIP_MAX_STEP_X))


func _pull_check_end(t: Body) -> void:
	# Підтягування до кільця (v2): долетів під кільце — зависає на мить і далі падає сам
	if t is Player and (t as Player).ring_pull != -1:
		if (t.pull_k >= 2 and t.on_ground) or t.pull_k >= t.pull_n:
			t.pull_n = 0
			t.vx = 0.0
			t.vy = 0.0 if not t.on_ground else t.vy
			(t as Player).ring_pull = -1
		return
	if (t.pull_k >= 2 and t.on_ground) or t.pull_k >= t.pull_n + WHIP_PULL_GRACE:
		t.pull_n = 0
		t.vx = 0.0


# --- Ривок легкого (RB) ------------------------------------------------------

## RB: ривок легкого. Викликається з _apply_input до звичайного руху. true — цей крок летить
## ривком: звичайні горизонталь і стрибок пропускаються; гравітація — лише якщо ривок почато на спуску.
func _dash_update(p: Player, inp: Dictionary) -> bool:
	var dash: bool = inp.get("dash", false)
	var pressed := dash and not p.prev_dash
	p.prev_dash = dash
	if p.on_ground:
		p.dash_ready = true # підлога, голова напарника, дошка, гиря — усе це опора
	# Стіну видно з нульової швидкості лише після кроку польоту (у завмиранні швидкість і так 0)
	var hit_wall := p.vx == 0.0 and p.dash_left <= DASH_STEPS
	if p.dash_left > 1 and (p.on_ground or p.launched or p.pulled() or p.held_by != -1 or hit_wall):
		# Перервано: стіна (_move_x обнулив швидкість), опора, удар пузом чи кидок (швидкість уже
		# задали вони), батіг або руки важкого
		p.dash_left = 0
	elif p.dash_left == 1:
		_end_dash(p)
	if pressed and _can_dash(p):
		_start_dash(p, clampf(inp.get("move_x", 0.0), -1.0, 1.0))
	if p.dash_left <= 1:
		return false
	p.dash_left -= 1
	# Завмирання: стоїть на місці; далі — ривкова швидкість
	p.vx = 0.0 if p.dash_left > DASH_STEPS else p.dash_dir * DASH_SPEED
	if p.dash_left == DASH_STEPS:
		# Перший крок польоту: легкий рушає (поштовх камери, вібрація, риски)
		events.append({"type": "dash_go", "id": p.id, "dir": p.dash_dir})
	if p.dash_fall:
		# Падає далі, як без ривка (гравітація спуску)
		var b := body_of(p)
		p.vy = minf(p.vy + float(b.gravity) * b.fall_mult * STEP, float(b.max_fall))
	else:
		p.vy = 0.0
	p.prev_jump = inp.get("jump", false)
	return true


## Ривок лише в легкого, лише в повітрі, один до наступної опори; не в руках і не в польоті від батога.
func _can_dash(p: Player) -> bool:
	return p.body == LIGHT and not p.on_ground and p.dash_ready and p.dash_left == 0 \
			and p.held_by == -1 and not p.pulled() and not p.aiming and not p.whip_aiming


## Напрям — куди тиснеш стік (←/→), без стіка — куди дивишся. Політ після удару пузом, кидка
## чи дошки стає звичайним: афіш не рве, кермування як завжди.
func _start_dash(p: Player, move: float) -> void:
	p.dash_dir = int(signf(move)) if move != 0.0 else p.facing
	p.facing = p.dash_dir
	p.dash_fall = p.vy > 0.0
	# Завмирання лише на підйомі та у верхній точці; на спуску ривок летить одразу
	p.dash_left = DASH_STEPS + 1 + (0 if p.dash_fall else DASH_FREEZE_STEPS)
	p.dash_ready = false
	p.launched = false
	p.seesaw_flight = false
	p.seesaw_bonus_ready = false
	p.coyote = 0.0
	p.buffer = 0.0
	events.append({"type": "dash", "id": p.id, "dir": p.dash_dir})


## Ривок скінчився: далі звичайне падіння, горизонталь гасне до бігової.
func _end_dash(p: Player) -> void:
	p.dash_left = 0
	var run: float = body_of(p).run_speed
	p.vx = clampf(p.vx, -run, run)


## Зірки збирає будь-хто дотиком. Вихід відчиняється, коли зібрано всі,
## а номер виконано, коли обидва герої стоять у виході.
func _check_goals() -> void:
	for i in level.stars.size():
		if star_taken[i]:
			continue
		var c := level.stars[i]
		for p in players:
			if _touches_cell(p, c):
				star_taken[i] = true
				events.append({"type": "star", "id": p.id, "index": i})
				if exit_open():
					events.append({"type": "exit_open", "id": p.id})
				break
	if completed or level.exit_cells.is_empty() or not exit_open():
		return
	for p in players:
		if not p.on_ground or not level.exit_cells.any(func(c): return _touches_cell(p, c)):
			return
	completed = true
	events.append({"type": "room_complete", "id": 0})


func exit_open() -> bool:
	return not star_taken.has(false)


func _touches_cell(p: Player, c: Vector2i) -> bool:
	return p.x < (c.x + 1) * TILE and p.x + p.w > c.x * TILE \
			and p.y < (c.y + 1) * TILE and p.bottom() > c.y * TILE


## Наскільки слабшає стрибок через того, хто стоїть на голові.
func _carry_jump_mult(p: Player) -> float:
	var mult := 1.0
	for q in players:
		if q.standing_on == p.id:
			mult *= CARRY_JUMP_HEAVY if q.body == HEAVY else CARRY_JUMP_LIGHT
	if bell.holder == p.id:
		mult *= KETTLEBELL_CARRY_JUMP
	return mult


## Удар пузом: лише важкий, лише в бік, куди дивиться. Влучає в легкого перед пузом
## (на землі чи в повітрі) або в того, хто стоїть у нього на голові. Діє будь-де, без зон.
func _apply_bumps() -> void:
	for p in players:
		if not p.wants_bump or p.body != HEAVY or p.bump_cd > 0.0 or p.aiming:
			continue
		p.bump_cd = BUMP_COOLDOWN
		var target := -1
		for q in players:
			if q != p and q.body == LIGHT and _in_bump_reach(p, q):
				target = q.id
				break
		events.append({"type": "bump", "id": p.id, "target": target})
		if target == -1:
			continue
		var q := players[target]
		# З голови важкого, що сам у повітрі: опори немає — підкидає слабше, а важкого відкидає вниз
		var air := q.standing_on == p.id and not p.firm
		q.vx = p.facing * BUMP_VX
		q.vy = -BUMP_VY * (BUMP_AIR_MULT if air else 1.0)
		if air:
			_recoil(p)
		q.launched = true
		q.on_ground = false
		q.standing_on = -1
		q.coyote = 0.0
		q.buffer = 0.0
		q.facing = p.facing


func _in_bump_reach(p: Player, q: Player) -> bool:
	if q.standing_on == p.id:
		return true
	var front := (q.x + q.w / 2 - (p.x + p.w / 2)) * p.facing
	if front < 0.0:
		return false
	var overlap_y := q.y < p.bottom() and q.bottom() > p.y
	var reach_x := q.x < p.x + p.w + BUMP_REACH and q.x + q.w > p.x - BUMP_REACH
	return overlap_y and reach_x


func _move(p: Player) -> void:
	if p.held_by != -1:
		var held_x := p.x
		_hold_above(players[p.held_by], p)
		p.moved_x = p.x - held_x
		return
	# Той, хто стоїть на напарнику, їде разом з ним
	var carry := 0.0
	if p.standing_on != -1:
		carry = players[p.standing_on].moved_x
	var start_x := p.x
	if p.pulled():
		_pull_step_x(p)
	else:
		_move_x(p, p.vx * STEP + carry)
	_push_out_of_bell(p, start_x)
	_push_crates(p, start_x)
	p.moved_x = p.x - start_x

	var fall_speed := p.vy
	var was_on_ground := p.on_ground
	var prev_bottom := p.bottom()
	var prev_top := p.y
	p.on_ground = false
	p.standing_on = -1
	p.on_crate = -1
	p.on_rope = -1
	_move_y(p, p.vy * STEP)
	if p.vy < 0.0 or p.y < prev_top:
		_bell_ceiling(p, prev_top)
		_crate_ceilings(p, prev_top)
	if p.y < prev_top:
		_lift_bell(p)
		_lift_crates(p)
	if p.vy >= 0.0:
		_land_on_seesaw(p, prev_bottom)
	if p.vy >= 0.0 and not p.on_ground and not rope_taut.is_empty():
		_land_on_rope(p, prev_bottom)
	if p.vy >= 0.0 and not p.on_ground:
		_land_on_bell(p, prev_bottom)
	if p.vy >= 0.0 and not p.on_ground:
		_land_on_crates(p, prev_bottom)
	# Летячи від батога, не стає напарнику на голову посеред дуги (дуга проходить над легким)
	if p.vy >= 0.0 and not p.on_ground and (not p.pulled() or p.pull_k >= p.pull_n):
		_land_on_partner(p, prev_bottom)
	if p.seesaw_flight and (p.vy >= 0.0 or p.on_ground):
		p.seesaw_flight = false
	if p.pulled():
		_pull_check_end(p)

	if p.launched and p.on_ground:
		p.launched = false # приземлився (об стіну політ закінчує _move_x)

	if p.on_ground:
		if not was_on_ground:
			# Приземлився не на дошку — пам'ять храповика скидається: висоту не «принесеш» з іншого місця
			if not _on_seesaw(p):
				p.seesaw_memory = 0.0
				p.seesaw_chain = false
			var kind := "land_on_partner" if p.standing_on != -1 else "land"
			var drop := p.y - p.air_top_y
			events.append({"type": kind, "id": p.id, "speed": fall_speed, "drop": drop,
					"heavy": drop >= body_of(p).heavy_land_drop})
		p.air_top_y = p.y
	else:
		p.air_top_y = minf(p.air_top_y, p.y)


## Одностороння платформа: на напарника можна стати зверху, а знизу проходиш крізь нього.
func _land_on_partner(p: Player, prev_bottom: float) -> void:
	for q in players:
		if q == p or q.standing_on == p.id:
			continue
		if p.x + p.w <= q.x or p.x >= q.x + q.w:
			continue
		var top := q.y
		# Був над верхом напарника на початку кроку (з урахуванням його руху) і перетнув його
		if prev_bottom <= maxf(top, q.prev_y) + 0.5 and p.bottom() >= top:
			p.y = top - p.h
			p.vy = 0.0
			p.on_ground = true
			p.standing_on = q.id
			return


# --- Ящики, плити-кнопки й двері (P3) ------------------------------------------

## Порядок руху ящиків: спершу нижні (так верхній у стосі стає на вже зрушений нижній),
## за рівної висоти — за індексом. Детерміновано.
func _crate_order() -> Array[int]:
	var order: Array[int] = []
	for i in crates.size():
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool:
		var ba := crates[a].bottom()
		var bb := crates[b].bottom()
		return ba > bb if ba != bb else a < b)
	return order


func _move_crates() -> void:
	for i in _crate_order():
		_move_crate(i)


## Рух ящика: як у гирі — ковзання після батога, гравітація, приземлення на тайли, край дошки,
## інші ящики, гирю й голови героїв.
func _move_crate(i: int) -> void:
	var c := crates[i]
	var was_on_ground := c.on_ground
	var fall_speed := c.vy
	var prev_bottom := c.bottom()
	var start_x := c.x
	if c.pulled():
		_pull_step_x(c)
	elif c.vx != 0.0:
		if c.on_ground:
			c.vx = move_toward(c.vx, 0.0, CRATE_FRICTION * STEP)
		_move_x(c, c.vx * STEP)
		_crate_stop_at_props(c, start_x)
	c.moved_x += c.x - start_x
	c.on_ground = false
	c.standing_on = -1
	c.on_crate = -1
	_move_y(c, c.vy * STEP)
	if c.vy >= 0.0:
		_crate_land_on_seesaw(c, prev_bottom)
	var arc_done := not c.pulled() or c.pull_k >= c.pull_n
	if c.vy >= 0.0 and not c.on_ground and arc_done:
		_land_on_crates(c, prev_bottom)
	if c.vy >= 0.0 and not c.on_ground and arc_done:
		_crate_land_on_bell(c, prev_bottom)
	if c.vy >= 0.0 and not c.on_ground and arc_done:
		_crate_land_on_players(c, prev_bottom)
	if c.pulled():
		_pull_check_end(c)
	if c.on_ground:
		if not was_on_ground:
			events.append({"type": "crate_land", "id": -1, "index": i, "speed": fall_speed,
					"drop": c.y - c.air_top_y})
		c.air_top_y = c.y
	else:
		c.air_top_y = minf(c.air_top_y, c.y)
	if c.pulled():
		c.vy += CRATE_GRAVITY * STEP
	else:
		c.vy = minf(c.vy + CRATE_GRAVITY * STEP, CRATE_MAX_FALL)


## Ящик, що ковзає після батога, упирається в інші ящики й гирю, як у стіну.
func _crate_stop_at_props(c: Crate, start_x: float) -> void:
	var others: Array[Body] = []
	for o in crates:
		if o != c and not o.pulled():
			others.append(o)
	if _bell_solid():
		others.append(bell)
	for o in others:
		if not _boxes_overlap(c, o, 0.5):
			continue
		if start_x + c.w <= o.x + 0.5:
			c.x = o.x - c.w
		elif start_x >= o.x + o.w - 0.5:
			c.x = o.x + o.w
		c.vx = 0.0


func _boxes_overlap(a: Body, b: Body, margin_y: float) -> bool:
	return a.x + a.w > b.x + 0.01 and a.x < b.x + b.w - 0.01 \
			and a.bottom() > b.y + margin_y and a.y < b.bottom() - margin_y


## Згори ящик — підлога для героя, гирі чи іншого ящика (b). Не стає на ящик, що їде в нього
## на голові чи стоїть на ньому самому.
func _land_on_crates(b: Body, prev_bottom: float) -> void:
	var pid := (b as Player).id if b is Player else -1
	var self_i := crates.find(b) if b is Crate else -1
	for i in crates.size():
		var c := crates[i]
		if i == self_i or c.pulled() or (pid != -1 and c.standing_on == pid) \
				or (self_i != -1 and c.on_crate == self_i):
			continue
		if b.x + b.w <= c.x or b.x >= c.x + c.w:
			continue
		# Був над верхом ящика на початку кроку (з урахуванням його руху) і перетнув його
		if prev_bottom <= maxf(c.y, c.prev_y) + 0.5 and b.bottom() >= c.y:
			b.y = c.y - b.h
			b.vy = 0.0
			b.on_ground = true
			b.on_crate = i
			return


func _crate_land_on_bell(c: Crate, prev_bottom: float) -> void:
	if not _bell_solid() or c.x + c.w <= bell.x or c.x >= bell.x + bell.w:
		return
	if prev_bottom <= bell.y + 0.5 and c.bottom() >= bell.y:
		c.y = bell.y - c.h
		c.vy = 0.0
		c.on_ground = true


## Ящик падає на героя — стає йому на голову і їде з ним (як гиря).
func _crate_land_on_players(c: Crate, prev_bottom: float) -> void:
	for q in players:
		var over_now := c.x + c.w > q.x and c.x < q.x + q.w
		var over_before := c.x + c.w > q.prev_x and c.x < q.prev_x + q.w
		if not over_now and not over_before:
			continue
		if prev_bottom <= maxf(q.y, q.prev_y) + 0.5 and c.bottom() >= q.y:
			c.y = q.y - c.h
			c.vy = 0.0
			c.on_ground = true
			c.standing_on = q.id
			return


## Ящик стає на піднятий край дошки згори; з висоти SEESAW_MIN_DROP+ перекидає її (вага CRATE_WEIGHT).
func _crate_land_on_seesaw(c: Crate, prev_bottom: float) -> void:
	for i in level.seesaws.size():
		var side := 1 - seesaw_down[i]
		if not _over_edge(c, i, side):
			continue
		var top := seesaw_edge_top(i, side)
		if prev_bottom <= top + 0.5 and c.bottom() >= top - 0.01:
			c.y = top - c.h
			c.vy = 0.0
			c.on_ground = true
			var drop := c.y - c.air_top_y
			if drop >= SEESAW_MIN_DROP and not _bell_on_edge(i, seesaw_down[i], seesaw_low_top(i)) \
					and not _crate_on_low_edge(i):
				_flip_seesaw(i, c, drop)
			return


## Чи лежить ящик на краю side дошки i на висоті top.
func _crate_on_edge(c: Crate, i: int, side: int, top: float) -> bool:
	return not c.pulled() and _over_edge(c, i, side) and not _over_pivot(c, i) \
			and absf(c.bottom() - top) < 0.5


## Ящик на нижньому краю тримає його, як гиря: дошка не перекидається.
func _crate_on_low_edge(i: int) -> bool:
	for c in crates:
		if _crate_on_edge(c, i, seesaw_down[i], seesaw_low_top(i)):
			return true
	return false


## Ящик збоку від героя. Важкий на землі штовхає його (ящик забирає CRATE_PUSH_SHARE_HEAVY заходу),
## легкий ледь зсуває. У повітрі, у польоті (удар пузом, кидок, батіг), у ривку, а також коли
## ящик сам падає, — він як стіна.
func _push_crates(p: Player, start_x: float) -> void:
	for i in crates.size():
		var c := crates[i]
		if c.pulled() or c.standing_on == p.id or not _boxes_overlap(p, c, 0.5):
			continue
		var dir := 0.0 # куди зсувати ящик
		if start_x + p.w <= c.x + 0.5:
			dir = 1.0
		elif start_x >= c.x + c.w - 0.5:
			dir = -1.0
		else:
			dir = 1.0 if p.x + p.w / 2 < c.x + c.w / 2 else -1.0
		var overlap := p.x + p.w - c.x if dir > 0.0 else c.x + c.w - p.x
		if overlap <= 0.0:
			continue
		var can_push := p.on_ground and c.on_ground and not p.launched and not p.pulled() \
				and p.dash_left == 0 and p.held_by == -1
		var moved := 0.0
		if can_push:
			var share := CRATE_PUSH_SHARE_HEAVY if p.body == HEAVY else CRATE_PUSH_SHARE_LIGHT
			moved = absf(_push_crate(i, dir * overlap * share))
		var rest := overlap - moved
		if rest > 0.0:
			_move_x(p, -dir * rest)
		if not can_push:
			p.vx = 0.0
			p.launched = false


## Зсуває ящик i на dx разом із тим, що стоїть на ньому. Крізь стіни й гирю не проходить; ящик
## на шляху штовхає далі ланцюжком (якщо той стоїть на опорі). Повертає фактичний зсув.
func _push_crate(i: int, dx: float, depth := 0) -> float:
	var c := crates[i]
	var x0 := c.x
	_move_x(c, dx)
	var dir := signf(dx)
	for j in crates.size():
		var o := crates[j]
		if j == i or o.pulled() or o.on_crate == i or not _boxes_overlap(c, o, 0.5):
			continue
		var over := c.x + c.w - o.x if dir > 0.0 else o.x + o.w - c.x
		if over <= 0.0:
			continue
		var pushed := 0.0
		if o.on_ground and depth < crates.size():
			pushed = absf(_push_crate(j, dir * over, depth + 1))
		if over - pushed > 0.0:
			c.x -= dir * (over - pushed)
	if _bell_solid() and bell.on_crate != i and _boxes_overlap(c, bell, 0.5):
		c.x = bell.x - c.w if dir > 0.0 else bell.x + bell.w
	# Не відкочуємось назад далі, ніж стояли
	c.x = maxf(c.x, x0) if dir > 0.0 else minf(c.x, x0)
	var moved := c.x - x0
	if moved == 0.0:
		return 0.0
	c.moved_x += moved
	# Те, що стоїть на ящику, їде з ним (уперлося в стіну — лишається й далі падає саме)
	for j in crates.size():
		if crates[j].on_crate == i and not crates[j].pulled():
			_push_crate(j, moved, depth + 1)
	if _bell_solid() and bell.on_crate == i:
		_move_x(bell, moved)
	for q in players:
		if q.on_ground and q.on_crate == i and q.held_by == -1:
			_move_x(q, moved)
	return moved


## Знизу ящик — стеля (крім ящика, що стоїть у героя на голові: його він несе вгору).
func _crate_ceilings(p: Player, prev_top: float) -> void:
	for c in crates:
		if c.pulled() or c.standing_on == p.id or p.x + p.w <= c.x or p.x >= c.x + c.w:
			continue
		if prev_top >= c.bottom() - 0.5 and p.y < c.bottom():
			p.y = c.bottom()
			p.vy = 0.0


## Ящик на голові їде вгору разом із героєм (з усім, що стоїть на ньому); уперся в стелю — тепер
## він стеля й для героя.
func _lift_crates(p: Player) -> void:
	for i in crates.size():
		var c := crates[i]
		if c.pulled() or c.standing_on != p.id:
			continue
		_lift_crate(i, p.y - c.h - c.y)
		if p.y < c.bottom():
			p.y = c.bottom()
			p.vy = 0.0


func _lift_crate(i: int, dy: float, depth := 0) -> void:
	var c := crates[i]
	var y0 := c.y
	_move_y(c, dy)
	var moved := c.y - y0
	if moved == 0.0 or depth >= crates.size():
		return
	for j in crates.size():
		if crates[j].on_crate == i and not crates[j].pulled():
			_lift_crate(j, moved, depth + 1)
	if _bell_solid() and bell.on_crate == i:
		_move_y(bell, moved)


## Після руху героїв: ящик на голові їде за тим, на кому стоїть.
func _crates_follow() -> void:
	for c in crates:
		if c.standing_on == -1 or c.pulled():
			continue
		var q := players[c.standing_on]
		var nx := c.x + q.moved_x
		var ny := q.y - c.h
		if not _box_blocked(nx, ny, c.w, c.h):
			c.moved_x += nx - c.x
			c.x = nx
			c.y = ny
		# Уперся (стіна, стеля), а герой пішов з-під нього — падає сам
		if c.x + c.w <= q.x or c.x >= q.x + q.w:
			c.standing_on = -1
			c.on_ground = false


## Ящик упав у прірву — повертається на стартову клітинку, щойно вона вільна.
func _check_crates_fall() -> void:
	var limit := level.height * TILE + FALL_MARGIN
	for i in crates.size():
		var c := crates[i]
		if c.y <= limit:
			continue
		c.vx = 0.0
		c.vy = 0.0
		c.pull_n = 0
		c.standing_on = -1
		c.on_crate = -1
		c.on_ground = false
		if not _box_free(c.home.x, c.home.y, c.w, c.h, c):
			c.y = limit + 1.0 # чекає під рівнем, доки старт не звільниться
			continue
		c.x = c.home.x
		c.y = c.home.y
		c.prev_x = c.x
		c.prev_y = c.y
		c.air_top_y = c.y
		events.append({"type": "crate_return", "id": -1, "index": i})


## Чи вільний прямокутник: без тайлів, платформ ліфтів, героїв, гирі й інших ящиків (крім skip).
func _box_free(x: float, y: float, w: float, h: float, skip: Body) -> bool:
	if _box_blocked(x, y, w, h):
		return false
	var others: Array[Body] = []
	others.assign(players)
	if bell.holder == -1:
		others.append(bell)
	for c in crates:
		others.append(c)
	for o in others:
		if o != skip and x < o.x + o.w and x + w > o.x and y < o.bottom() and y + h > o.y:
			return false
	return true


# --- Вага на ділянці (спільне: плити, крихкі полиці, ліфт-противага) --------

## Вага на ділянці: сума ваг тіл, що стоять на ній ногами (stands.call(тіло) == true), у сталому
## порядку: герої за id, гиря, ящики за індексом. through_stack (v2) — разом з усім, що стоїть на них
## стосом: легкий на голові важкого дає 3, легкий на ящику — 3. Тоді рахуються лише ті, хто стоїть
## на ділянці безпосередньо (не на напарнику й не на ящику), решта — крізь них.
## Повертає { "weight": float, "first": id першого героя на ділянці, -1 — предмет, -2 — ніхто }.
func weight_on(stands: Callable, through_stack: bool) -> Dictionary:
	var total := 0.0
	var first := -2
	for p in players:
		if p.held_by != -1 or (through_stack and (p.standing_on != -1 or p.on_crate != -1)):
			continue
		if stands.call(p):
			total += _stack_weight(p, 0) if through_stack else float(body_of(p).weight)
			if first == -2:
				first = p.id
	if _bell_solid() and stands.call(bell):
		total += KETTLEBELL_WEIGHT
		if first == -2:
			first = -1
	for c in crates:
		if c.pulled() or (through_stack and (c.standing_on != -1 or c.on_crate != -1)):
			continue
		if stands.call(c):
			total += _stack_weight(c, 0) if through_stack else CRATE_WEIGHT
			if first == -2:
				first = -1
	return {"weight": total, "first": first}


## Вага тіла разом з усім, що стоїть на ньому (і тим, кого важкий тримає над головою для кидка),
## рекурсивно, у сталому порядку. depth — запобіжник від циклів.
func _stack_weight(b: Body, depth: int) -> float:
	var total := float(body_of(b as Player).weight) if b is Player else CRATE_WEIGHT
	if depth > players.size() + crates.size():
		return total
	var pid := (b as Player).id if b is Player else -1
	var ci := crates.find(b) if b is Crate else -1
	for q in players:
		if q == b:
			continue
		var rides := false
		if pid != -1:
			rides = q.held_by == pid or (q.on_ground and q.standing_on == pid)
		else:
			rides = q.held_by == -1 and q.on_ground and q.on_crate == ci
		if rides:
			total += _stack_weight(q, depth + 1)
	for o in crates:
		if o == b or o.pulled() or not o.on_ground:
			continue
		if (pid != -1 and o.standing_on == pid) or (ci != -1 and o.on_crate == ci):
			total += _stack_weight(o, depth + 1)
	return total


## Вага на плиті i. У v1 — лише ті, хто стоїть на ній ногами (як було); у v2 — крізь стос.
func plate_weight(i: int) -> Dictionary:
	var cell: Vector2i = level.plates[i].cell
	return weight_on(func(b: Body) -> bool: return _presses(b, cell), level.is_v2())


## Хто натискає плиту i: id героя, -1 — гиря чи ящик, -2 — ніхто (або замала вага на важкій плиті).
func _plate_presser(i: int) -> int:
	var need := HEAVY_PLATE_WEIGHT if level.plates[i].get("heavy", false) else PLATE_WEIGHT
	var w := plate_weight(i)
	return int(w.first) if float(w.weight) >= need else -2


## Тіло стоїть ногами в клітинці плити й заходить на неї хоча б на PLATE_MIN_OVERLAP.
func _presses(b: Body, cell: Vector2i) -> bool:
	if not b.on_ground or b.bottom() <= cell.y * TILE or b.bottom() > (cell.y + 1) * TILE + 0.5:
		return false
	var overlap := minf(b.x + b.w, (cell.x + 1) * TILE) - maxf(b.x, cell.x * TILE)
	return overlap >= PLATE_MIN_OVERLAP


## Чи натиснуті всі плити літери (двері без жодної плити не відчиняються).
func letter_pressed(letter: int) -> bool:
	var any := false
	for i in level.plates.size():
		if int(level.plates[i].letter) != letter:
			continue
		any = true
		if not plate_down[i]:
			return false
	return any


## Чи є в клітинках дверей d хтось чи щось (тоді вони не зачиняються: без розчавлювання).
func door_occupied(d: int) -> bool:
	var door: Dictionary = level.doors[d]
	var x0: float = int(door.x) * TILE
	var y0: float = int(door.y0) * TILE
	var x1 := x0 + TILE
	var y1: float = y0 + int(door.h) * TILE
	var bodies: Array[Body] = []
	bodies.assign(players)
	if bell.holder == -1: # гиря в руках — частина важкого, двері зважають на нього самого
		bodies.append(bell)
	for c in crates:
		bodies.append(c)
	for b in bodies:
		if b.x < x1 - 0.01 and b.x + b.w > x0 + 0.01 and b.y < y1 - 0.01 and b.bottom() > y0 + 0.01:
			return true
	return false


## Після руху всіх: плити натискаються й відпускаються, двері відчиняються, коли натиснуті всі плити
## їхньої літери, і зачиняються, щойно відпустили — але не на тому, хто стоїть у прорізі.
## Нові тайли дверей діють з наступного кроку.
func _update_plates_and_doors() -> void:
	for i in level.plates.size():
		var pl: Dictionary = level.plates[i]
		var presser := _plate_presser(i)
		var down := presser != -2 or plate_latched[i]
		if down and not plate_down[i]:
			var id := maxi(presser, -1)
			if pl.latch:
				plate_latched[i] = true
				events.append({"type": "plate_latch", "id": id, "index": i, "letter": pl.letter})
			else:
				events.append({"type": "plate_down", "id": id, "index": i, "letter": pl.letter})
		elif not down and plate_down[i]:
			events.append({"type": "plate_up", "id": -1, "index": i, "letter": pl.letter})
		plate_down[i] = down
	for d in level.doors.size():
		var letter: int = level.doors[d].letter
		var want_open := letter_pressed(letter)
		if want_open and not door_open[d]:
			door_open[d] = true
			level.set_door(d, false)
			events.append({"type": "door_open", "id": -1, "index": d, "letter": letter})
		elif not want_open and door_open[d] and (not door_occupied(d) or (level.is_v2() and _clear_doorway(d))):
			door_open[d] = false
			level.set_door(d, true)
			events.append({"type": "door_close", "id": -1, "index": d, "letter": letter})


## Правила v2: двері тримає лише плита. Зачиняючись, вони виштовхують усіх із прорізу (_evict).
## true — проріз вільний і двері можна зачинити; false — комусь нема куди подітися, двері лишаються
## відчиненими (без розчавлювання і без застрягання в стіні), спробуємо наступного кроку.
func _clear_doorway(d: int) -> bool:
	var door: Dictionary = level.doors[d]
	var area := Rect2(int(door.x) * TILE, int(door.y0) * TILE, TILE, int(door.h) * TILE)
	var moved := _evict(area)
	if moved.is_empty() and _bodies_in(area).size() > 0:
		return false
	for m: Dictionary in moved:
		var b: Body = m.body
		events.append({"type": "door_push", "id": (b as Player).id if b is Player else -1,
				"index": d, "crate": crates.find(b) if b is Crate else -1, "side": int(m.side)})
	return true


# --- «Виштовхни або не рухайся» (спільне: двері v2, ліфт-противага) --------

## Тіла (герої за id, далі ящики за індексом), що перетинають прямокутник area, крім skip.
func _bodies_in(area: Rect2, skip: Array[Body] = []) -> Array[Body]:
	var out: Array[Body] = []
	var all: Array[Body] = []
	all.assign(players)
	for c in crates:
		all.append(c)
	for b in all:
		if skip.has(b):
			continue
		if b.x < area.end.x - 0.01 and b.x + b.w > area.position.x + 0.01 \
				and b.y < area.end.y - 0.01 and b.bottom() > area.position.y + 0.01:
			out.append(b)
	return out


## Виштовхує з area усіх, хто її перетинає (крім skip), у сталому порядку (герої за id, далі ящики):
## по горизонталі на ближчий бік за центром тіла (рівно посередині — у бік старту героя чи дому
## ящика), а якщо там тісно (тайл, інший герой, ящик) — на інший. Усе або нічого: якщо комусь нема
## куди подітися, усіх уже зсунутих повертає назад і віддає [] — тоді той, хто штовхає (двері, ліфт),
## цього кроку не рухається. Інакше повертає [{ "body", "side": -1 | 1 }] (порожньо — нікого не було).
## Тайли area на момент виклику ще не мають бути твердими: перевірка місця — _box_free.
func _evict(area: Rect2, skip: Array[Body] = []) -> Array[Dictionary]:
	var moved: Array[Dictionary] = []
	var undo: Array[Array] = [] # [тіло, x, vx, launched]
	var mid := area.position.x + area.size.x / 2.0
	for b in _bodies_in(area, skip):
		var center := b.x + b.w / 2
		var side := -1.0 if center < mid else 1.0
		if center == mid:
			var home_x: float = level.spawns[(b as Player).id].x + TILE / 2.0 if b is Player \
					else (b as Crate).home.x + b.w / 2
			side = -1.0 if home_x <= mid else 1.0
		var placed := false
		for s: float in [side, -side]:
			var nx := area.position.x - b.w if s < 0.0 else area.end.x
			if _box_free(nx, b.y, b.w, b.h, b):
				undo.append([b, b.x, b.vx, (b as Player).launched if b is Player else false])
				b.x = nx
				b.vx = 0.0
				if b is Player:
					(b as Player).launched = false
				moved.append({"body": b, "side": int(s)})
				placed = true
				break
		if not placed:
			for k in range(undo.size() - 1, -1, -1):
				var u: Array = undo[k]
				var ub: Body = u[0]
				ub.x = u[1]
				ub.vx = u[2]
				if ub is Player:
					(ub as Player).launched = u[3]
			return []
	return moved


# --- Крихка полиця (v2) ---------------------------------------------------

## Тіло стоїть ногами на крихкій полиці f (хоч краєм).
func _on_fragile(b: Body, f: int) -> bool:
	var seg: Dictionary = level.fragiles[f]
	if not b.on_ground or absf(b.bottom() - int(seg.row) * TILE) > 0.5:
		return false
	var x0: float = int(seg.x0) * TILE
	var x1: float = x0 + int(seg.len) * TILE
	return b.x < x1 - 0.01 and b.x + b.w > x0 + 0.01


## Вага на крихкій полиці f (крізь стос).
func fragile_weight(f: int) -> Dictionary:
	return weight_on(func(b: Body) -> bool: return _on_fragile(b, f), true)


## Після руху всіх: вага на кожній цілій полиці. Будь-яка вага — тріщини (видно й надалі);
## від FRAGILE_BREAK_WEIGHT полиця ламається вся, одразу й назавжди: її тайли порожні з наступного
## кроку, тож ті, хто стояв на ній, падають. Без затримки «тріщить»: за неї важкий устиг би
## перебігти коротку полицю (4.5 тайла/с), і поріг ваги перестав би бути порогом.
func _update_fragiles() -> void:
	for f in level.fragiles.size():
		if fragile_broken[f]:
			continue
		var w := fragile_weight(f)
		var weight := float(w.weight)
		fragile_load[f] = weight
		var seg: Dictionary = level.fragiles[f]
		if weight >= FRAGILE_BREAK_WEIGHT:
			fragile_broken[f] = true
			fragile_cracked[f] = true
			fragile_load[f] = 0.0
			level.break_fragile(f)
			events.append({"type": "fragile_break", "id": int(w.first), "index": f,
					"row": int(seg.row), "x0": int(seg.x0), "len": int(seg.len), "weight": weight})
		elif weight > 0.0 and not fragile_cracked[f]:
			fragile_cracked[f] = true
			events.append({"type": "fragile_crack", "id": int(w.first), "index": f, "weight": weight})


# --- Канат із натягом (v2) -----------------------------------------------

## Канат, який герой може натягнути зараз: стоїть ногами на твердому (не на напарнику, ящику чи канаті)
## у зоні T цього каната, вільний (не в руках, не цілиться, не летить від батога, не в ривку). Або -1.
func rope_grip_target(p: Player) -> int:
	if not p.on_ground or p.standing_on != -1 or p.on_crate != -1 or p.on_rope != -1 or p.held_by != -1 \
			or p.aiming or p.pulled() or p.dash_left > 0 or zone_of(p) != LevelData.ZONE_TENSION:
		return -1
	return level.rope_of_zone_cell(floori((p.x + p.w / 2) / TILE), floori((p.bottom() - 1.0) / TILE))


## Чи показувати над героєм підказку X біля каната (стоїть у зоні T і ще не тримає).
func can_grip(p: Player) -> bool:
	return p.grip_rope == -1 and rope_grip_target(p) != -1


## Поверхня каната i (в одиницях): x — лівий край, y — правий, висота — rope_top(i).
func rope_span(i: int) -> Vector2:
	var seg: Dictionary = level.ropes[i]
	return Vector2(int(seg.x0) * TILE, (int(seg.x0) + int(seg.len)) * TILE)


func rope_top(i: int) -> float:
	return int(level.ropes[i].row) * TILE


## Хто тримає канат i: id героя з найбільшою вагою (за рівної — менший id), або -1.
func rope_holder(i: int) -> int:
	var best := -1
	for p in players:
		if p.grip_rope == i and (best == -1 or body_of(p).weight > body_of(players[best]).weight):
			best = p.id
	return best


## Хват і натяг (до руху, після вводу всіх). Натиснув X у зоні T — узявся за канат; тримає, поки тримає X і
## стоїть у зоні (зійти не може: стоїть на місці). Натяг каната — вага того, хто тримає (не стос: легкий
## із важким на голові натягує лише на 1). Плита чи ящик натягу не дають. Порядок — герої за id.
func _update_ropes() -> void:
	if rope_taut.is_empty():
		return
	var before: Array[int] = [] # хто тримав кожен канат до цього кроку (той, хто відпустив, — у події)
	for i in rope_taut.size():
		before.append(rope_holder(i))
	for p in players:
		var target := rope_grip_target(p)
		if p.grip_rope != -1 and (not p.prev_action or target != p.grip_rope):
			events.append({"type": "rope_release", "id": p.id, "index": p.grip_rope})
			p.grip_rope = -1
		if p.grip_rope == -1 and p.wants_action and target != -1:
			p.grip_rope = target
			p.vx = 0.0
			# Обличчям до свого каната (до ближчого кінця)
			var span := rope_span(target)
			var end_x := span.y if int(level.ropes[target].anchor) == 1 else span.x
			if absf(end_x - (p.x + p.w / 2)) > 0.5:
				p.facing = 1 if end_x > p.x + p.w / 2 else -1
			events.append({"type": "rope_grip", "id": p.id, "index": target})
	for i in rope_taut.size():
		var holder := rope_holder(i)
		var tension := 0.0 if holder == -1 else float(body_of(players[holder]).weight)
		rope_tension[i] = tension
		var taut := tension >= ROPE_TENSION_WEIGHT
		if taut == rope_taut[i]:
			continue
		rope_taut[i] = taut
		if taut:
			events.append({"type": "rope_taut", "id": holder, "index": i})
		else:
			var riders: Array[int] = []
			for p in players:
				if p.on_rope == i:
					riders.append(p.id)
			events.append({"type": "rope_slack", "id": before[i], "index": i, "riders": riders})


## Натягнутий канат — одностороння підлога, як піднятий край дошки: стаєш згори, знизу й збоку проходиш.
## Тримає лише вагу до ROPE_CARRY_WEIGHT крізь стос (легкий сам); важкий і ящик провалюються. Провислий
## не тримає нікого: хто стояв, наступного кроку падає.
func _land_on_rope(p: Player, prev_bottom: float) -> void:
	if p.standing_on != -1 or _stack_weight(p, 0) > ROPE_CARRY_WEIGHT:
		return
	for i in rope_taut.size():
		if not rope_taut[i]:
			continue
		var span := rope_span(i)
		if p.x + p.w <= span.x or p.x >= span.y:
			continue
		var top := rope_top(i)
		if prev_bottom <= top + 0.5 and p.bottom() >= top - 0.01:
			p.y = top - p.h
			p.vy = 0.0
			p.on_ground = true
			p.on_rope = i
			return


# --- Ліфт-противага (v2) --------------------------------------------------

## Прямокутник платформи side (0 — u, 1 — v) ліфта i за зсуву offset (u нижче на offset, v вище).
func lift_rect_at(i: int, side: int, offset: float) -> Rect2:
	var seg := level.lift_seg(i, side)
	var dy := offset if side == 0 else -offset
	return Rect2(int(seg.x0) * TILE, int(seg.row) * TILE + dy, int(seg.len) * TILE, LIFT_THICK)


## Прямокутник платформи зараз.
func lift_rect(i: int, side: int) -> Rect2:
	return lift_rect_at(i, side, lift_offset[i])


## Найбільший зсув ліфта: платформа доходить до краю шахти.
func lift_reach() -> float:
	return LevelData.LIFT_REACH * TILE


## Прямокутник перетинає якусь платформу ліфта (дотик краями не рахується).
func _box_hits_lift(x: float, y: float, w: float, h: float) -> bool:
	for i in lift_offset.size():
		for side in 2:
			var r := lift_rect(i, side)
			if x < r.end.x - 0.01 and x + w > r.position.x + 0.01 and y < r.end.y - 0.01 and y + h > r.position.y + 0.01:
				return true
	return false


## Платформа — стіна збоку для всього, що рухається: тіло, яке на початку руху було з боку від неї,
## упирається в неї (як у тайл).
func _lift_clip_x(p: Body, x0: float, dx: float) -> void:
	for i in lift_offset.size():
		for side in 2:
			var r := lift_rect(i, side)
			if p.y + p.h <= r.position.y + 0.01 or p.y >= r.end.y - 0.01:
				continue
			if dx > 0.0 and x0 + p.w <= r.position.x + 0.01 and p.x + p.w > r.position.x:
				p.x = r.position.x - p.w
			elif dx < 0.0 and x0 >= r.end.x - 0.01 and p.x < r.end.x:
				p.x = r.end.x
			else:
				continue
			p.vx = 0.0
			p.launched = false


## Згори платформа — підлога, знизу — стеля. Перевірка за перетином (тіло було з боку платформи на
## початку руху), тож навіть швидке падіння крізь тонку платформу не проскакує.
func _lift_clip_y(p: Body, y0: float, dy: float) -> void:
	for i in lift_offset.size():
		for side in 2:
			var r := lift_rect(i, side)
			if p.x + p.w <= r.position.x + 0.01 or p.x >= r.end.x - 0.01:
				continue
			if dy > 0.0 and y0 + p.h <= r.position.y + 0.01 and p.y + p.h > r.position.y:
				p.y = r.position.y - p.h
				p.vy = 0.0
				p.on_ground = true
			elif dy < 0.0 and y0 >= r.end.y - 0.01 and p.y < r.end.y:
				p.y = r.end.y
				p.vy = 0.0


## Тіло лежить на платформі (низом на її верху з допуском пів одиниці, хоча б краєм). Не на напарнику
## й не на ящику: ті їдуть як частина стосу того, на кому стоять.
func _rests_on_lift(b: Body, i: int, side: int) -> bool:
	if b.pulled() or b.standing_on != -1 or b.on_crate != -1:
		return false
	if b is Player and (b as Player).held_by != -1:
		return false
	var r := lift_rect(i, side)
	return absf(b.bottom() - r.position.y) <= 0.5 and b.x < r.end.x - 0.01 and b.x + b.w > r.position.x + 0.01


## Вага на платформі (крізь стос): рахуються ті, хто стоїть на ній ногами, і ті, хто з неї зістрибнув і ще
## летить над нею (lift_air, разом зі своїм стосом). Інакше важкий, підстрибуючи на місці, «накачував» би ліфт:
## у польоті платформа порожня й їде вгору, на приземленні осідає лише на мить.
func lift_weight(i: int, side: int) -> Dictionary:
	var res := weight_on(func(b: Body) -> bool: return b.on_ground and _rests_on_lift(b, i, side), true)
	var code := i * 2 + side
	for p in players:
		if p.lift_air == code:
			res.weight = float(res.weight) + _stack_weight(p, 0)
			if int(res.first) == -2:
				res.first = p.id
	return res


## Хто з платформи стрибнув (знявся в повітря сам): важить на ній, поки летить над нею. Перестає, щойно
## приземлився (будь-де, зокрема назад на платформу — тоді рахується як той, хто стоїть), вийшов за ширину
## платформи, опинився нижче її верху, або його кинули, збили ударом пузом (launched), схопили чи тягне
## батіг: тоді його несе чужа сила, а не власний стрибок. Оновлюється перед підрахунком ваги кроку.
func _update_lift_riders() -> void:
	for p in players:
		if p.on_ground or p.launched or p.held_by != -1 or p.pulled():
			p.lift_air = -1
		elif p.lift_stand != -1:
			p.lift_air = p.lift_stand
		if p.lift_air != -1:
			var r := lift_rect(p.lift_air / 2, p.lift_air % 2)
			if p.x >= r.end.x - 0.01 or p.x + p.w <= r.position.x + 0.01 or p.bottom() > r.position.y + 0.5:
				p.lift_air = -1
		p.lift_stand = -1
	for i in lift_offset.size():
		for side in 2:
			for b in _lift_load_bodies(i, side):
				if b is Player and (b as Player).on_ground:
					(b as Player).lift_stand = i * 2 + side


## Хто стоїть на тілі b (стос): герої, що стоять на ньому чи кого він тримає для кидка, ящики на ньому.
## Сталий порядок: герої за id, далі ящики за індексом.
func _riders_on(b: Body) -> Array[Body]:
	var out: Array[Body] = []
	var pid := (b as Player).id if b is Player else -1
	var ci := crates.find(b) if b is Crate else -1
	for q in players:
		if q == b:
			continue
		if (pid != -1 and (q.held_by == pid or q.standing_on == pid)) \
				or (ci != -1 and q.held_by == -1 and q.on_crate == ci):
			out.append(q)
	for o in crates:
		if o != b and not o.pulled() and ((pid != -1 and o.standing_on == pid) or (ci != -1 and o.on_crate == ci)):
			out.append(o)
	return out


## Усі, хто їде на платформі: ті, хто лежить на ній, і їхні стоси (від нижніх до верхніх, без повторів).
func _lift_load_bodies(i: int, side: int) -> Array[Body]:
	var out: Array[Body] = []
	for p in players:
		if _rests_on_lift(p, i, side):
			out.append(p)
	for c in crates:
		if _rests_on_lift(c, i, side):
			out.append(c)
	var k := 0
	while k < out.size():
		for r in _riders_on(out[k]):
			if not out.has(r):
				out.append(r)
		k += 1
	return out


## Після руху всіх (разом із плитами й полицями): вага на платформах вирішує, куди їде ліфт, і він
## зсувається на крок, везучи тих, хто на ньому. Важча u — u вниз, важча v — v вниз, рівно — до рівноваги.
func _update_lifts() -> void:
	var step_len := LIFT_SPEED * STEP
	_update_lift_riders()
	for i in lift_offset.size():
		var wu := lift_weight(i, 0)
		var wv := lift_weight(i, 1)
		lift_load[i * 2] = float(wu.weight)
		lift_load[i * 2 + 1] = float(wv.weight)
		var target := 0.0
		if float(wu.weight) > float(wv.weight):
			target = lift_reach()
		elif float(wv.weight) > float(wu.weight):
			target = -lift_reach()
		var off := lift_offset[i]
		var moved := 0
		var blocked := false
		if target != off:
			var next := target if absf(target - off) <= step_len else off + signf(target - off) * step_len
			if _try_move_lift(i, next):
				moved = 1 if next > off else -1
			else:
				blocked = true
		var heavier: Dictionary = wu if float(wu.weight) >= float(wv.weight) else wv
		if moved != 0 and lift_move[i] == 0:
			events.append({"type": "lift_start", "id": int(heavier.first), "index": i, "dir": moved,
					"riders": _lift_riders_ids(i)})
		elif moved == 0 and lift_move[i] != 0:
			events.append({"type": "lift_stop", "id": -1, "index": i, "blocked": blocked,
					"riders": _lift_riders_ids(i)})
		lift_move[i] = moved


## Id героїв, що їдуть на ліфті i (на будь-якій платформі, разом зі стосом).
func _lift_riders_ids(i: int) -> Array[int]:
	var ids: Array[int] = []
	for side in 2:
		for b in _lift_load_bodies(i, side):
			if b is Player:
				ids.append((b as Player).id)
	ids.sort()
	return ids


## Зсуває ліфт i до offset next разом із тими, хто на ньому. «Виштовхни або не рухайся»: платформа не
## входить у тайли; хто опиниться на шляху (над стосом при підйомі, під платформою при спуску), того
## виштовхує вбік (_evict); якщо комусь нема куди подітися чи стос уперся в стелю, увесь крок
## скасовується: ліфт стоїть, усі на своїх місцях. true — зсунувся.
func _try_move_lift(i: int, next: float) -> bool:
	var off := lift_offset[i]
	for side in 2:
		var nr := lift_rect_at(i, side, next)
		if _box_hits_tile(nr.position.x, nr.position.y, nr.size.x, nr.size.y):
			return false
	var loads: Array = [_lift_load_bodies(i, 0), _lift_load_bodies(i, 1)]
	var on_lift: Array[Body] = []
	on_lift.append_array(loads[0])
	on_lift.append_array(loads[1])
	# Знімок усіх тіл: якщо крок не вдасться, повертаємо все як було
	var all: Array[Body] = []
	all.assign(players)
	for c in crates:
		all.append(c)
	var snap: Array[Array] = []
	for b in all:
		snap.append([b.x, b.y, b.vx, b.launched])
	lift_offset[i] = next
	var ok := true
	var pushed: Array[Dictionary] = []
	for side in 2:
		var dy := (next - off) if side == 0 else (off - next)
		var load: Array[Body] = []
		load.assign(loads[side])
		var areas: Array[Rect2] = [lift_rect(i, side)]
		if dy < 0.0:
			# Угору: хто падає згори й опиниться в платформі чи стосі менше ніж за крок, той «приземляється»
			# й їде разом (а не виштовхується вбік)
			_catch_from_above(lift_rect_at(i, side, off), dy, load, on_lift)
			# Весь стос має влізти (стеля зупиняє ліфт), і він теж «штовхає» тих, хто над ним
			for b in load:
				if _box_blocked(b.x, b.y + dy, b.w, b.h):
					ok = false
					break
				areas.append(Rect2(b.x, b.y + dy, b.w, b.h))
		if not ok:
			break
		for area in areas:
			if _bodies_in(area, on_lift).is_empty():
				continue
			var moved := _evict(area, on_lift)
			if moved.is_empty():
				ok = false
				break
			pushed.append_array(moved)
		if not ok:
			break
		if dy < 0.0:
			for b in load:
				b.y += dy
		else:
			# Униз: їдуть ті, кому є куди, і ті, під ким опора теж поїхала (хто висить краєм над тайлом,
			# лишається на ньому разом із тими, хто стоїть на ньому). load упорядковано від нижніх до верхніх
			var went: Array[Body] = []
			for b in load:
				var under := _support_of(b)
				if (under == null or went.has(under)) and not _box_blocked(b.x, b.y + dy, b.w, b.h):
					b.y += dy
					went.append(b)
	if not ok:
		lift_offset[i] = off
		for k in all.size():
			var b := all[k]
			b.x = snap[k][0]
			b.y = snap[k][1]
			b.vx = snap[k][2]
			b.launched = snap[k][3]
		return false
	for m: Dictionary in pushed:
		var pb: Body = m.body
		events.append({"type": "lift_push", "id": (pb as Player).id if pb is Player else -1, "index": i,
				"crate": crates.find(pb) if pb is Crate else -1, "side": int(m.side)})
	return true


## Ліфт іде вгору на dy (< 0): тіла, що на початку кроку були над платформою (old — її прямокутник до
## зсуву) чи падають на когось зі стосу load і цього кроку опинилися б у ньому, додаються до load разом
## зі своїми стосами (on_lift теж поповнюється). Сталий порядок: герої за id, далі ящики.
func _catch_from_above(old: Rect2, dy: float, load: Array[Body], on_lift: Array[Body]) -> void:
	var others: Array[Body] = []
	others.assign(players)
	for c in crates:
		others.append(c)
	var k := -1 # -1 — сама платформа, далі — тіла стосу (список росте)
	while k < load.size():
		var r := old if k == -1 else Rect2(load[k].x, load[k].y, load[k].w, load[k].h)
		for o in others:
			if on_lift.has(o) or o.pulled() or (o is Player and (o as Player).held_by != -1):
				continue
			# Над стосом ловимо лише тих, хто падає: хто стоїть на опорі (ящик на уступі), того виштовхуємо
			if (k >= 0 and o.on_ground) or o.x >= r.end.x - 0.01 or o.x + o.w <= r.position.x + 0.01:
				continue
			if o.bottom() <= r.position.y + 0.5 and o.bottom() > r.position.y + dy + 0.01:
				var add: Array[Body] = [o]
				var j := 0
				while j < add.size():
					for q in _riders_on(add[j]):
						if not add.has(q) and not on_lift.has(q):
							add.append(q)
					j += 1
				load.append_array(add)
				on_lift.append_array(add)
		k += 1


## На кому стоїть тіло в стосі (напарник, ящик, той, хто тримає для кидка), або null.
func _support_of(b: Body) -> Body:
	if b is Player and (b as Player).held_by != -1:
		return players[(b as Player).held_by]
	if b.standing_on != -1:
		return players[b.standing_on]
	if b.on_crate != -1:
		return crates[b.on_crate]
	return null


# --- Підкидна дошка -------------------------------------------------------

## Межі краю дошки по x (в одиницях): side 0 — лівий, 1 — правий.
func seesaw_edge_span(i: int, side: int) -> Vector2:
	var s: Dictionary = level.seesaws[i]
	var pivot: int = s.pivot
	if side == 0:
		return Vector2(int(s.x0) * TILE, pivot * TILE)
	return Vector2((pivot + 1) * TILE, (int(s.x0) + int(s.len)) * TILE)


## Висота поверхні нижнього краю: на рівні підлоги під дошкою.
func seesaw_low_top(i: int) -> float:
	return (int(level.seesaws[i].row) + 1) * TILE


## Висота поверхні краю з урахуванням поточного нахилу.
func seesaw_edge_top(i: int, side: int) -> float:
	return seesaw_low_top(i) - (0.0 if seesaw_down[i] == side else SEESAW_RAISE)


func _over_edge(p: Body, i: int, side: int) -> bool:
	var e := seesaw_edge_span(i, side)
	return p.x + p.w > e.x and p.x < e.y


func _over_pivot(p: Body, i: int) -> bool:
	var px: float = int(level.seesaws[i].pivot) * TILE
	return p.x + p.w > px and p.x < px + TILE


## На якому нижньому краю стоїть герой: дошка * 2 + бік, або -1.
func _low_edge_of(p: Player) -> int:
	if p.standing_on != -1:
		return -1
	for i in level.seesaws.size():
		var side := seesaw_down[i]
		if _over_edge(p, i, side) and absf(p.bottom() - seesaw_low_top(i)) < 0.5:
			return i * 2 + side
	return -1


func _seesaw_cap(p: Player) -> float:
	return SEESAW_MAX_RISE_HEAVY if p.body == HEAVY else SEESAW_MAX_RISE


## Крок храповика: на скільки щонайменше вище злітає герой з ритмом.
func _seesaw_step(p: Player) -> float:
	return SEESAW_TIMED_STEP_HEAVY if p.body == HEAVY else SEESAW_TIMED_STEP


## Чи стоїть герой на краю дошки (будь-якому, нижньому чи піднятому).
func _on_seesaw(p: Player) -> bool:
	if p.standing_on != -1:
		return false
	for i in level.seesaws.size():
		for side in 2:
			if _over_edge(p, i, side) and absf(p.bottom() - seesaw_edge_top(i, side)) < 0.5:
				return true
	return false


## Початкова швидкість, з якою герой від точки підкидання злетить на rise (з поточної висоти).
func _seesaw_vy(p: Player, rise: float) -> float:
	var apex := p.seesaw_launch_y - rise
	return -sqrt(2.0 * float(body_of(p).gravity) * maxf(0.0, p.y - apex))


## Піднятий край — одностороння платформа: стаєш згори, знизу й збоку проходиш.
## Падіння на нього з висоти SEESAW_MIN_DROP+ перекидає дошку.
func _land_on_seesaw(p: Player, prev_bottom: float) -> void:
	if p.standing_on != -1:
		return
	for i in level.seesaws.size():
		var side := 1 - seesaw_down[i]
		if not _over_edge(p, i, side):
			continue
		var top := seesaw_edge_top(i, side)
		# Був над краєм на початку кроку і перетнув його (або стоїть на опорі тієї ж висоти)
		if prev_bottom <= top + 0.5 and p.bottom() >= top - 0.01:
			p.y = top - p.h
			p.vy = 0.0
			p.on_ground = true
			var drop := p.y - p.air_top_y
			# Гиря на нижньому краю тримає його: дошка не перекидається, просто стаєш на піднятий
			if drop >= SEESAW_MIN_DROP and not _bell_on_edge(i, seesaw_down[i], seesaw_low_top(i)) \
					and not _crate_on_low_edge(i):
				_flip_seesaw(i, p, drop)
			return


## Перекидання: той, хто впав, опиняється на тепер нижньому краю, а тих, хто на іншому, підкидає.
## Падати може й гиря (faller == bell): тоді вона підкидає з вагою KETTLEBELL_WEIGHT.
func _flip_seesaw(i: int, faller: Body, drop: float) -> void:
	var side := 1 - seesaw_down[i] # край, на який упав (був піднятий)
	var other := 1 - side
	seesaw_down[i] = side
	var low := seesaw_low_top(i)
	var high := low - SEESAW_RAISE
	var pivot_x: float = int(level.seesaws[i].pivot) * TILE
	# Той, хто впав, разом із краєм опускається; з опори зсуваємо на край
	if _over_pivot(faller, i):
		faller.x = pivot_x - faller.w if side == 0 else pivot_x + TILE
	faller.y = low - faller.h
	var is_prop := not (faller is Player) # гиря чи ящик
	var faller_weight: float
	if faller == bell:
		faller_weight = KETTLEBELL_WEIGHT
	elif faller is Crate:
		faller_weight = CRATE_WEIGHT
	else:
		faller_weight = float(body_of(faller as Player).weight)
	var faller_id: int = -1 if is_prop else (faller as Player).id
	# Ланцюжок ритму: чи впіймав ритм той, хто впав, у своєму останньому підкиданні. Гиря, ящик і герой
	# без пам'яті (застрибнув з підлоги) — початок розгойдування, ланцюжок не рвуть.
	var faller_in_rhythm: bool = is_prop or (faller as Player).seesaw_memory <= 0.0 \
			or (faller as Player).seesaw_chain
	# Гиря й ящики, що лежали на тому самому піднятому краю, опускаються разом із ним
	if faller != bell and _bell_on_edge(i, side, high):
		bell.y = low - bell.h
	for c in crates:
		if c != faller and _crate_on_edge(c, i, side, high):
			c.y = low - c.h
	var launched := false
	for q in players:
		if q == faller or q.held_by != -1:
			continue
		# Хто ще стояв на тому самому піднятому краю — опускається разом із ним
		if q.on_ground and q.standing_on == -1 and _over_edge(q, i, side) and not _over_pivot(q, i) \
				and absf(q.bottom() - high) < 0.5:
			q.y = low - q.h
			continue
		if not _over_edge(q, i, other):
			continue
		var standing := q.on_ground and q.standing_on == -1 and absf(q.bottom() - low) < 0.5
		var early := not q.on_ground and q.seesaw_jump_from == i * 2 + other \
				and tick - q.seesaw_jump_tick <= SEESAW_TIMING_EARLY
		if not standing and not early:
			continue
		var base := minf(drop * SEESAW_GAIN * faller_weight / float(body_of(q).weight), _seesaw_cap(q))
		# З ритмом — бонус і храповик: не нижче за минуле підкидання цього героя плюс крок.
		# Якщо напарник проспав (ланцюжок перервано) — згасання за формулою, як без ритму; сам
		# вчасний стрибок усе одно стає ланкою, щоб наступне підкидання напарника могло рости.
		# Перше підкидання героя (пам'яті ще немає) — звичайний ріст, щоб розгойдування стартувало.
		var timed_rise := base
		if faller_in_rhythm or q.seesaw_memory <= 0.0:
			timed_rise = minf(maxf(base + SEESAW_TIMING_BONUS, q.seesaw_memory + _seesaw_step(q)),
					_seesaw_cap(q))
		var rise := timed_rise if early else base
		q.seesaw_launch_y = high - q.h
		q.y = minf(q.y, q.seesaw_launch_y)
		q.seesaw_timed_rise = timed_rise
		q.seesaw_memory = rise
		q.seesaw_chain = early
		q.seesaw_launch_tick = tick
		q.seesaw_bonus_ready = not early
		q.seesaw_jump_from = -1
		q.seesaw_launch_from = i * 2 + other
		q.vy = _seesaw_vy(q, rise)
		q.seesaw_flight = true
		q.on_ground = false
		q.standing_on = -1
		q.launched = false
		q.coyote = 0.0
		q.buffer = 0.0
		q.air_top_y = q.y
		launched = true
		events.append({"type": "seesaw", "id": faller_id, "target": q.id, "rise": rise, "timed": early,
				"board": i, "side": other, "kettlebell": faller == bell, "crate": crates.find(faller) if faller is Crate else -1})
	if not launched:
		events.append({"type": "seesaw", "id": faller_id, "target": -1, "rise": 0.0, "timed": false,
				"board": i, "kettlebell": faller == bell, "crate": crates.find(faller) if faller is Crate else -1})


## Вікно «після» закрилося без стрибка в ритм (минуло SEESAW_TIMING_LATE кроків або політ угору
## скінчився): промах, рендер показує тьмяне згасання. Перевіряється після вводу, тож натиск
## в останньому кроці вікна ще встигає зарахуватися.
func _expire_seesaw_window(p: Player) -> void:
	if not p.seesaw_bonus_ready:
		return
	if tick - p.seesaw_launch_tick < SEESAW_TIMING_LATE and p.vy < 0.0:
		return
	p.seesaw_bonus_ready = false
	events.append({"type": "seesaw_miss", "id": p.id,
			"board": p.seesaw_launch_from / 2, "side": p.seesaw_launch_from % 2})


## Підказка ритму (лише для рендеру, стан гри не змінює). Викликається після кроку: tick — номер
## наступного кроку, у якому гравець може натиснути стрибок.
func _update_seesaw_cues() -> void:
	for p in players:
		var id := p.id
		seesaw_window[id] = false
		seesaw_cue[id] = 0.0
		seesaw_cue_edge[id] = -1
		# Натиск стрибка в наступному кроці не спрацює (приціл, руки важкого тощо) — підказки немає
		if not _jump_press_counts(p):
			continue
		# Вікно «після»: щойно підкинуло, ще летить угору — стрибок зараз зарахується
		if p.seesaw_bonus_ready and p.vy < 0.0 and tick - p.seesaw_launch_tick <= SEESAW_TIMING_LATE:
			seesaw_window[id] = true
			seesaw_cue[id] = 1.0
			continue
		if not p.on_ground:
			continue
		var edge := _low_edge_of(p)
		# Нижній край тримає вантаж — дошка не перекинеться, край не підсвічуємо
		if edge == -1 or _low_edge_loaded(edge / 2):
			continue
		seesaw_cue_edge[id] = edge
		var n := _seesaw_ticks_to_flip(edge / 2, p)
		if n == -1:
			continue
		# Стрибок у кроці tick зарахується, якщо поштовх станеться не пізніше за tick + EARLY,
		# тобто на n-му кроці прогнозу, де n ≤ EARLY + 1
		var open_at := SEESAW_TIMING_EARLY + 1
		if n <= open_at:
			seesaw_window[id] = true
			seesaw_cue[id] = 1.0
		else:
			seesaw_cue[id] = clampf(1.0 - float(n - open_at) / float(SEESAW_CUE_LEAD), 0.0, 1.0)


## Гиря чи ящик на нижньому краю дошки i: край притиснуто, дошка не перекидається.
func _low_edge_loaded(i: int) -> bool:
	return _bell_on_edge(i, seesaw_down[i], seesaw_low_top(i)) or _crate_on_low_edge(i)


## Чи натиск стрибка в наступному кроці дійде до стрибка: та сама умова, що й pressed у
## _apply_input. Цілиться кидком чи батогом (утримання Y веде або до прицілу, або до удару), у руках
## важкого, летить від батога чи ривком — стрибка немає.
func _jump_press_counts(p: Player) -> bool:
	if p.aiming or p.whip_aiming or p.held_by != -1 or p.pulled():
		return false
	# Ривок у повітрі пропускає звичайний ввід; на опорі він обірветься, і стрибок спрацює
	return not p.dashing() or p.on_ground


## Через скільки кроків (1 — у наступному) щось упаде на піднятий край дошки i так, що перекине
## її й підкине героя q; -1 — не впаде в межах підказки. Прогноз грубий: без керування в повітрі
## (напарник може відрулити), але детермінований.
func _seesaw_ticks_to_flip(i: int, q: Player) -> int:
	if _low_edge_loaded(i):
		return -1 # нижній край тримає вантаж — дошка не перекинеться
	var up := 1 - seesaw_down[i]
	var top := seesaw_edge_top(i, up)
	var horizon := SEESAW_TIMING_EARLY + 1 + SEESAW_CUE_LEAD
	var best := -1
	var fallers: Array[Body] = []
	for o in players:
		if o != q and o.held_by == -1:
			fallers.append(o)
	if bell.holder == -1:
		fallers.append(bell)
	for c in crates:
		fallers.append(c)
	for f in fallers:
		if f.on_ground or f.pulled() or not _over_edge(f, i, up) or f.bottom() > top + 0.5:
			continue
		var n := _ticks_to_land(f, top, horizon if best == -1 else best - 1)
		if n != -1:
			best = n
	return best


## Прогноз вільного падіння f до висоти top за не більше ніж max_n кроків, з тим самим порядком
## гравітації й руху, що й у Sim. -1 — не долетить або впаде з висоти, меншої за SEESAW_MIN_DROP.
## Герой: стрибок тримає так, як тримав в останньому кроці (зависання легкого у верхній точці),
## ривок на підйомі тримає висоту до кінця. Кермування не прогнозуємо.
func _ticks_to_land(f: Body, top: float, max_n: int) -> int:
	var y := f.y
	var vy := f.vy
	var apex := f.air_top_y
	var hold := false
	var dash_steps := 0
	if f is Player:
		var fp := f as Player
		hold = fp.prev_jump
		if fp.dashing() and not fp.dash_fall:
			dash_steps = fp.dash_left - 1 # стільки кроків ще летить ривком без гравітації
	for n in range(1, max_n + 1):
		var prev_bottom := y + f.h
		if f is Player:
			# Герой: гравітація у вводі, до руху
			var b := body_of(f as Player)
			if dash_steps > 0:
				dash_steps -= 1
				vy = 0.0
			else:
				vy = minf(vy + _air_gravity(b, vy, hold) * STEP, float(b.max_fall))
			y += vy * STEP
		else:
			# Гиря й ящик: рух, потім гравітація
			y += vy * STEP
			if f is Crate:
				vy = minf(vy + CRATE_GRAVITY * STEP, CRATE_MAX_FALL)
			else:
				vy = minf(vy + KETTLEBELL_GRAVITY * STEP, KETTLEBELL_MAX_FALL)
		apex = minf(apex, y)
		if vy >= 0.0 and prev_bottom <= top + 0.5 and y + f.h >= top - 0.01:
			return n if (top - f.h) - apex >= SEESAW_MIN_DROP else -1
	return -1


## Після руху: того, хто стоїть зверху, тримаємо на голові напарника,
## а тих, хто стикнувся боками, розштовхуємо (легкого — сильніше).
func _separate_players() -> void:
	for p in players:
		if p.standing_on != -1:
			var q := players[p.standing_on]
			var overlap_x := p.x + p.w > q.x and p.x < q.x + q.w
			if overlap_x:
				var target := q.y - p.h
				if not _box_blocked(p.x, target, p.w, p.h):
					p.y = target
			else:
				p.standing_on = -1
				p.on_ground = false

	if players.size() < 2:
		return
	var a := players[0]
	var b := players[1]
	if a.standing_on == b.id or b.standing_on == a.id or a.held_by != -1 or b.held_by != -1:
		return
	if a.pulled() or b.pulled(): # підтягнутий батогом пролітає повз, не штовхаючи
		return
	var overlap_x := minf(a.x + a.w, b.x + b.w) - maxf(a.x, b.x)
	var overlap_y := minf(a.bottom(), b.bottom()) - maxf(a.y, b.y)
	if overlap_x <= 0.0 or overlap_y <= 2.0:
		return
	var dir := -1.0 if a.x + a.w / 2 < b.x + b.w / 2 else 1.0 # куди штовхати a
	var share_a := PUSH_SHARE_HEAVY if a.body == HEAVY else 1.0 - PUSH_SHARE_HEAVY
	if a.body == b.body:
		share_a = 0.5
	_move_x(a, dir * overlap_x * share_a)
	_move_x(b, -dir * overlap_x * (1.0 - share_a))
	# Якщо один упирається в стіну, решту зсуву бере інший
	var left := minf(a.x + a.w, b.x + b.w) - maxf(a.x, b.x)
	if left > 0.01:
		_move_x(b, -dir * left)
		left = minf(a.x + a.w, b.x + b.w) - maxf(a.x, b.x)
		if left > 0.01:
			_move_x(a, dir * left)


func _check_fall(p: Player) -> void:
	if p.y <= level.height * TILE + FALL_MARGIN:
		return
	events.append({"type": "fell", "id": p.id})
	# Повертаємося до напарника, якщо він стоїть на твердому; інакше на старт
	var partner: Player = null
	for q in players:
		if q != p and q.on_ground and q.y <= level.height * TILE:
			partner = q
	if partner and not _box_blocked(partner.x, partner.y - p.h - 1.0, p.w, p.h):
		p.x = partner.x + (partner.w - p.w) / 2
		p.y = partner.y - p.h - 1.0
	else:
		_place_at_spawn(p)
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1
	p.pull_n = 0
	p.ring_pull = -1
	p.on_rope = -1
	p.grip_rope = -1
	p.lift_stand = -1
	p.lift_air = -1
	p.launched = false
	p.seesaw_flight = false
	p.seesaw_bonus_ready = false
	# Падіння розриває хват: хто тримав — більше не цілиться, кого тримав — летить сам
	if p.held_by != -1:
		players[p.held_by].aiming = false
		p.held_by = -1
	p.whip_aiming = false
	if p.aiming:
		p.aiming = false
		var q := _held_by_player(p)
		if q != null:
			q.held_by = -1


func _place_at_spawn(p: Player) -> void:
	var s := level.spawns[p.id]
	# Спавн задає тайл; ставимо героя на підлогу цього тайла, по центру
	p.x = s.x + (TILE - p.w) / 2
	p.y = s.y + TILE - p.h
	p.air_top_y = p.y
	p.prev_x = p.x
	p.prev_y = p.y


## Прямокутник перетинає тверді тайли чи платформу ліфта.
func _box_blocked(x: float, y: float, w: float, h: float) -> bool:
	return _box_hits_tile(x, y, w, h) or _box_hits_lift(x, y, w, h)


func _box_hits_tile(x: float, y: float, w: float, h: float) -> bool:
	for ty in range(floori(y / TILE), floori((y + h - 0.001) / TILE) + 1):
		for tx in range(floori(x / TILE), floori((x + w - 0.001) / TILE) + 1):
			if level.solid_at(tx, ty):
				return true
	return false


func _move_x(p: Body, dx: float) -> void:
	var x0 := p.x
	p.x += dx
	var top := floori(p.y / TILE)
	var bottom := floori((p.y + p.h - 0.001) / TILE)
	if dx > 0.0:
		var col := floori((p.x + p.w - 0.001) / TILE)
		if _blocked(p, col, col, top, bottom):
			p.x = col * TILE - p.w
			p.vx = 0.0
			p.launched = false
	elif dx < 0.0:
		var col := floori(p.x / TILE)
		if _blocked(p, col, col, top, bottom):
			p.x = (col + 1) * TILE
			p.vx = 0.0
			p.launched = false
	if not lift_offset.is_empty():
		_lift_clip_x(p, x0, dx)


func _move_y(p: Body, dy: float) -> void:
	var y0 := p.y
	p.y += dy
	var left := floori(p.x / TILE)
	var right := floori((p.x + p.w - 0.001) / TILE)
	if dy > 0.0:
		var row := floori((p.y + p.h - 0.001) / TILE)
		if _blocked(p, left, right, row, row):
			p.y = row * TILE - p.h
			p.vy = 0.0
			p.on_ground = true
	elif dy < 0.0:
		var row := floori(p.y / TILE)
		if _blocked(p, left, right, row, row):
			p.y = (row + 1) * TILE
			p.vy = 0.0
	if not lift_offset.is_empty():
		_lift_clip_y(p, y0, dy)


## Афіша — один аркуш: розривається вся зв'язна ділянка паперу (обхід у ширину, детермінований).
func _tear_poster(p: Player, start: Vector2i) -> void:
	var queue: Array[Vector2i] = [start]
	level.clear_tile(start.x, start.y)
	var i := 0
	while i < queue.size():
		var c := queue[i]
		i += 1
		events.append({"type": "poster_broken", "id": p.id, "tx": c.x, "ty": c.y})
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := c + d
			if level.poster_at(n.x, n.y):
				level.clear_tile(n.x, n.y)
				queue.append(n)


## Чи впирається герой у тверді тайли прямокутника [x0..x1]×[y0..y1].
## Запущений ударом пузом спершу розриває афіші на шляху й летить далі, трохи сповільнившись.
func _blocked(p: Body, x0: int, x1: int, y0: int, y1: int) -> bool:
	if p.launched:
		var smashed := false
		for ty in range(y0, y1 + 1):
			for tx in range(x0, x1 + 1):
				if level.poster_at(tx, ty):
					_tear_poster(p as Player, Vector2i(tx, ty))
					smashed = true
		if smashed:
			p.vx *= POSTER_SLOWDOWN
	for ty in range(y0, y1 + 1):
		for tx in range(x0, x1 + 1):
			if level.solid_at(tx, ty):
				return true
	return false
