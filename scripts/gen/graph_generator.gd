class_name GraphGenerator
extends RefCounted
## Генератор P5 «граф спершу» (docs/design/generator-p5.md, розділ «Спринт: граф спершу»): спершу будує граф
## залежностей кімнати від цілі назад правилами-патернами переплетення, потім розкладає його в 2D-сітку відсіків
## (два яруси: манеж M унизу, колосники U угорі), потім перевіряє розв'язувачем, що кімната розв'язна, обходу немає і
## розв'язок справді проходить через задумані патерни.
##
## Граф: вузли — події чи стани («ящик 0 на плиті f», «L на колосниках над M1», «двері B відчинені», «обоє в M2»), ребра —
## «потрібно». Правила переписування (від цілі назад) розгортають потребу в підграф і нові потреби:
## - ціль: вихід у дальньому відсіку чи в кишені ліворуч від старту за замком (петля: ключі праворуч, по них іти й
##   повертатися);
## - перехід між відсіками манежу: відкрито / двері від ящика / двері від плити на колосниках (L тримає згори) /
##   замок на два ключі (ящик + L згори) / місток (L згори спускається за стіну й тисне плиту для H);
## - L на колосниках: кидок (K під отвором) у пройденому відсіку або в кишені за дверима від ящика; дорогою колосниками
##   проміжний відсік може стати канатом (H тримає X у зоні T на манежі під ним);
## - ящик на плиті: тут / скинутий з колосників (клапан) / принесений з кишені чи з дальнього відсіку (бери тут —
##   застосовуй там) / той самий ящик, що вже працює на іншій плиті в цьому відсіку (спільний ресурс).
## Палітра кімнати вмикає лише частину правил (PALETTE_PERCENT), щоб кімнати різнилися набором прийомів.
##
## Словник v2 (VERSION 2): ще два правила переходу й нове призначення каната.
## - піраміда (pyramid): плита на полиці h 4 біля стіни ближнього відсіку, легкий дістає її лише з голови важкого, а
##   потім лазом заввишки 1 над дверима йде за важким;
## - кільце (ring): місток, але плита на уступі h 4 у дальньому відсіку, куди легкий після спуску з колосників дістає
##   лише батогом до кільця в стрибку;
## - канат до зірки: зірка на колосниках за канатом, тож канат веде легкого туди, куди без нього не дістатися.
## Підвал (VERSION 3): під манежем з'являються рядки, лише якщо в кімнаті є цеглинка, якій вони потрібні:
## - ліфт-противага (lift): перехід M[c-1] → M[c] лише прорізом на висоті h4 у стіні; туди важкого піднімає платформа u,
##   коли на противазі v легкий разом з ящиком (1 + 2 > 2), ящик сам — лише рівновага («Ліфт для силача»). Колодязі
##   платформ — на 2 нижче за підлогу манежу (WELL_ROWS);
## - дошка з крихкою полицею (launch): важкий навмисно провалюється крізь полицю h3 на піднятий край дошки в підвалі, і
##   легкого з нижнього краю підкидає шахтою на колосники («Провалля»). Важкий тоді в підвалі й виходить звідти дверима,
##   які легкий тримає плитою на колосниках, і сходами в M[c] (BASEMENT_ROWS).
## Обидві дають злагодженість на відстані (CA) не канатом: легкий стоїть на противазі, поки важкий їде; падіння важкого
## у мить, коли легкий на дошці.
## Складність (difficulty, Profile): «medium» — як пул G, «hard» — глибший граф (довший шлях, більше ящиків і замків
## на два ключі) і приймаємо лише кімнати з балом ≥ HARD_MIN_SCORE і жорсткими умовами метрики (L, X, CA).
##
## Компактність (VERSION 4, плейтест 9): плита й її двері не далі за MAX_LINK_DX (обоє героїв у кадрі камери при
## найдальшому зумі), у кімнаті щонайбільше MAX_BAYS відсіків разом із кишенею (межа ширини, страховка).
##
## Відсік — 9 клітинок завширшки; стіни між відсіками — 1 клітинка (прохід заввишки 2, двері чи глуха); ярус U на 7 вище
## за M (жоден стрибок, піраміда чи ящик туди не дістає, лише кидок). Між U і M — плита-стеля завтовшки 1 з отворами
## (униз — будь-хто, ящики падають; угору — лише кидком із зони K під отвором).
##
## Детермінізм: власний RandomNumberGenerator(seed), вибір лише через randi_range, порядок — масиви; розв'язувач
## детермінований, межі пошуку — у станах. Час лише міряємо (stats). VERSION іде у вивід.

## Версія генератора: міняти, коли змінюється будь-що, що впливає на карту за тим самим seed.
const VERSION := 4

## Ширина відсіку, клітинок (без стін).
const BAY_W := 9
## Рядок ніг на колосниках U і на манежі M; рядків у карті. U на 7 вище за M: піраміда з ящика (5.8) не дістає, кидок (8.2)
## — так. Обидва яруси заввишки 6: у нижчому стрибок легкого (3.4) б'ється головою об стелю й не перелітає отвір
## завширшки 2 (перевірено в Sim).
const U_FEET := 6
const M_FEET := 13
const ROWS := 15
## Висота ярусу (рядків повітря над підлогою, разом із рядком ніг).
const TIER_H := 6
## Рядки плити-стелі між U і M (отвори вирізаються в усіх).
const SLAB_ROWS: Array[int] = [7]
## Відсіків манежу на шляху від старту до виходу (без кишені).
const PATH_MIN := 3
const PATH_MAX := 5
## Кидків (зон K під отворами) у кімнаті щонайбільше: кожен — окремий спосіб L потрапити на колосники.
const MAX_THROWS := 2
## Ящиків у кімнаті щонайбільше (кожен множить простір станів розв'язувача).
const MAX_CRATES := 2
## Літер дверей у карті чотири (a–d).
const MAX_LETTERS := 4
## Найменше патернів у кімнаті: менше — це вже не переплетення, план відкидається до розв'язування.
const MIN_PATTERNS := 3
## Найменше значущих кроків (L метрики) у прийнятій кімнаті: з L ≤ 3 кімнати на плейтестах — «занадто легко» (P4).
const MIN_L := 4
## Підвал (рядки під підлогою манежу, рядок 14). Кімната з ліфтом: колодязі платформ на 2 нижче за підлогу (рядки 15–16),
## тверде дно — рядок 17, разом WELL_ROWS. Кімната з дошкою: підвал заввишки 4 (рядки 15–18), дошка на рядку B_FEET, разом
## BASEMENT_ROWS. Глибину підібрано вимірами в Sim: падіння важкого з полиці h3 на піднятий край (7 тайлів) підкидає легкого
## на 14 тайлів, тож він вилітає з підвалу на колосники (рядок ніг 6) із запасом ≈2 тайли; з полиці в підлозі манежу чи
## h2 вистачило б лише глибшого підвалу (22+ рядків).
const WELL_ROWS := 18
const B_FEET := 18
const BASEMENT_ROWS := 20
## Найбільша висота кімнати, рядків: найдальший зум камери (GameCamera.ZOOM_MIN 0.84) вміщує 20 тайлів.
const MAX_ROWS := BASEMENT_ROWS
## Камера по горизонталі (плейтест 9). При найдальшому зумі (GameCamera.ZOOM_MIN 0.84, екран 1920 px, тайл 64 px при
## базовому масштабі) кадр уміщає 1920 / 0.84 / 64 ≈ 35.7 тайла, а рамка героїв із полями камери (MARGIN_X 192 px з кожного
## боку) — (1920 − 2 × 192) / 0.84 / 64 ≈ 28.6 тайла. Далі камера тримає середину, і герой іде до краю екрана під HUD.
## Висоту кімната не перевищує (MAX_ROWS), тож по вертикалі обмежень немає. Тест звіряє ці числа з GameCamera.
const FRAME_TILES_X := 28
## Найбільша відстань по горизонталі (тайлів) між плитою і тим, чим вона керує (двері її літери), а також між пов'язаними
## частинами механізму (канат і зона T, платформи ліфта u і v). Поки один тримає плиту, другий проходить двері й іде за
## них щонайбільше на ≈5 тайлів (до ящика в кишені), тож обидва в кадрі з запасом FRAME_TILES_X − (18 + 5) ≈ 5 тайлів на
## ширину героїв і look-ahead камери. Плита в кишеню на колосниках над M2 і далі (було до 38 тайлів) уже не ставиться.
const MAX_LINK_DX := 18
## Найбільше відсіків у кімнаті разом із кишенею: ширина ≤ 1 + 6 × (BAY_W + 1) = 61 тайл. Кишеня (кидок, ящик чи вихід
## петлі) з'являється, лише коли шлях коротший за цю межу. Пробували 5 (51 тайл): обоє героїв у кадрі й так (MAX_LINK_DX),
## а кишеня — це «бери тут — застосовуй там», плита дверей кишені, петля; без неї пул H втратив ліфт, піраміду, кільце,
## місток і петлю (бал 17.4 → 16.1), пул G — кільце й майже всі повернення по ящик. Тому межа лишилась на шляху 5 + кишеня.
const MAX_BAYS := 6
## Найбільша ширина карти, тайлів (стіни по краях і між відсіками — по 1).
const MAX_WIDTH := 1 + MAX_BAYS * (BAY_W + 1)
## Складна кімната: щонайменше такий бал метрики («Гарматне ядро II» — 13) плюс жорсткі умови PuzzleMetrics (L, X, CA).
const HARD_MIN_SCORE := 13.0
## Зсув seed RNG для складних кімнат: щоб «H7» не повторювала план «G7» з першої спроби.
const HARD_SEED_SALT := 1000003

## Ваги правил переходу між відсіками манежу й правил «ящик на плиті» — у Profile (залежать від складності).
## Відсоток кімнат-петель: вихід у кишені ліворуч від старту за замком, ключі — праворуч (іти й повертатися).
const LOOP_PERCENT := 40
## Відсоток випадків, коли проміжний відсік на шляху легкого колосниками стає канатом (якщо можна).
const ROPE_PERCENT := 50
## Відсоток випадків, коли новий кидок ставимо в кишеню за дверима від ящика (якщо кишеня вільна).
const POCKET_THROW_PERCENT := 60
## Відсоток кімнат, де зірку ставимо на колосниках за канатом (канат веде легкого до зірки, а не лише до кнопки).
const STAR_ROPE_PERCENT := 50
## Палітра кімнати: кожне правило замка й джерела ящика ввімкнене в цій кімнаті з такою ймовірністю (хоч одне з кожної
## групи лишається). Так кімнати різняться не лише випадковим вибором на кожному кроці, а й набором прийомів.
const PALETTE_PERCENT := 60
## Відсоток кімнат, які дзеркалимо (вихід ліворуч): та сама логіка, інший малюнок.
const MIRROR_PERCENT := 50

## Звіт: зсув значущих кроків по x, з якого рахуємо зміну напряму (повернення назад), клітинок — пів відсіку.
const REVERSAL_DX := 5

## Спроб на seed і ліміти станів розв'язувача (як у RoomGenerator) — для середньої складності; складна — у Profile.
const ATTEMPTS := 20
const CONS_LIMIT := 40000
const PERM_LIMIT := 60000

## Піраміда: полиця h 4 біля стіни ближнього відсіку (рядок тайлів полиці, зсуви її клітинок, плита на ній). Легкий сам
## бере 3, з ящика 4.4 (тож у цьому відсіку ящиків не буває), з голови важкого 4.6. Лаз заввишки 1 у стіні — на рядку
## ніг на полиці: ним легкий іде за важким, коли той уже пройшов двері.
const LEDGE_ROW := 10
const LEDGE_OFFS: Array[int] = [6, 7, 8]
const LEDGE_PLATE := 7
## Кільце: полиця h 4 (тонка, на рядку LEDGE_ROW, під нею прохід до правої стіни) біля правої стіни дальнього відсіку,
## плита на ній, і кільце під самою стелею над першою клітинкою полиці. Легкий висне під кільцем низом тіла на 9 од. вище
## за полицю і падає на неї без кермування (у Sim кільце в ніші стелі не годиться: дуга батога б'є легкого головою об
## край ніші). Легкий сам стрибком бере 3, батогом до кільця в стрибку — 4. З колосників кільця не видно (плита-стеля).
## Отвір у стелі — якнайдалі від полиці. Підлога під полицею вільна (ящик там дав би легкому 4.4 до полиці).
## Увага (плейтест G6): з підлоги кільце не дістати (81 од. по вертикалі проти дальності 64, і полиця під кільцем закриває
## лінію знизу), тож лише батіг у стрибку, а з одним пальцем на A і Y (WHIP_TAP_STEPS, падіння під час прицілу) вікно —
## кілька кадрів. Інших розкладок у цій висоті ярусу немає: кільце збоку від полиці — легкий висне за 3.5 од. від її краю й
## не долітає (а модель взагалі не бачить кермування на тому самому рядку). Збирач пулу відкидає такі кімнати перевіркою
## запасу (tests/pool_sim.gd, ring_margin_count), доки не змінено керування батогом.
const RING_LEDGE_OFFS: Array[int] = [7, 8]
const RING_PLATE := 8
const RING_OFF := 7
const RING_ROW := 8
const RING_HOLE := 3
## Рядок лазу в стіні над дверима (піраміда): рядок ніг легкого на полиці.
const GAP_ROW := LEDGE_ROW - 1

## Ліфт-противага (lift) у ближньому відсіку: v — колонки 0–1 (урівень з підлогою в рівновазі, униз на 2), u — колонки 3–8
## (завширшки 6, як атом lift: хто ступив на порожню u вгорі, не встигне перебігти, поки вона осідає). Угорі u на h2, з неї
## важкий бере проріз у стіні на h4 (2 тайли при стрибку 2.32); з рівноваги проріз на 4 вище — не дістати. Проріз заввишки 2
## (рядки LIFT_GAP_ROWS) над глухою стіною.
const LIFT_V_OFFS: Array[int] = [0, 1]
const LIFT_U_OFFS: Array[int] = [3, 4, 5, 6, 7, 8]
const LIFT_GAP_ROWS: Array[int] = [M_FEET - 5, M_FEET - 4]
## Ящик-противага, скинутий з колосників у отвір над v: ящик на колосниках у цій колонці (отвір — колонки 0–1).
const LIFT_DROP_OFF := 2

## Дошка з крихкою полицею (launch) у ближньому відсіку, колонки від лівої стіни: сходинка h1 (1), вежа h3 (2–3), полиця
## h3 над піднятим краєм дошки (4–5, під нею жолоб у підвал), стінка шахти з лазом заввишки 1 над полицею (6), шахта над
## нижнім краєм (7–8) від дошки до отвору в стелі. Дошка — колонки 4–8 у підвалі. Легкий лазом над полицею падає шахтою на
## дошку, важкий з вежі ступає на полицю й провалюється. Двері з підвалу в M[c] — у стіні між відсіками, на рівні підвалу.
const LAUNCH_STEP := 1
const LAUNCH_TOWER: Array[int] = [2, 3]
const LAUNCH_SHELF: Array[int] = [4, 5]
const LAUNCH_WALL := 6
const LAUNCH_SHAFT := 7
## Рядок полиці (h3) і лазу над нею.
const LAUNCH_SHELF_ROW := M_FEET - 2
## Сходи з підвалу в M[c]: сходинка h2 (колонка 2) і h4 (колонки 3…), отвір у підлозі манежу над ними (колонки 2–3).
const STAIRS_LOW := 2
const STAIRS_HIGH := 3


## Профіль складності: ваги правил, розмір графа й умова прийняття. profile("medium") — як пул G (зі словником v2),
## profile("hard") — глибший граф: довший шлях, більше ящиків, замки на два ключі частіше, відкриті переходи рідко;
## приймаємо лише «складні» за метрикою з балом ≥ HARD_MIN_SCORE.
class Profile:
	extends RefCounted
	var name := "medium"
	var path_min := PATH_MIN
	var path_max := PATH_MAX
	var max_crates := MAX_CRATES
	## Відсіків разом із кишенею щонайбільше (ширина кімнати, MAX_BAYS).
	var max_bays := MAX_BAYS
	var min_patterns := MIN_PATTERNS
	var min_l := MIN_L
	var attempts := ATTEMPTS
	var cons_limit := CONS_LIMIT
	var hard := false
	## Відсоток: проміжний відсік колосників стає канатом; зірка — за канатом (канат — єдине джерело CA у словнику).
	var rope_pct := ROPE_PERCENT
	var star_rope_pct := STAR_ROPE_PERCENT
	## Ваги правил переходу: [назва, вага] у сталому порядку.
	var w_pass: Array = []
	## Ваги джерел ящика.
	var w_crate: Array = []


## Профіль за назвою складності (невідома — «medium»).
static func profile(difficulty: String) -> Profile:
	var pr := Profile.new()
	if difficulty == "hard":
		pr.name = "hard"
		pr.path_min = 4
		pr.path_max = 5
		pr.max_crates = 3
		pr.min_patterns = 5
		pr.min_l = 5
		pr.attempts = 400
		pr.cons_limit = 80000
		pr.hard = true
		# Жорстка умова CA ≥ 1: її дають канат, ліфт-противага й дошка з полицею. Канат — не єдине джерело, тож його вже не
		# форсуємо (у VERSION 2 було 90%, і всі складні кімнати трималися на канаті; з 45% і 25% канат лишався єдиним джерелом
		# CA у 64% і 62% складних: ліфт і дошка вписуються рідше, ніж канат)
		pr.rope_pct = 10
		pr.star_rope_pct = 10
		pr.w_pass = [["open", 1], ["hold_up", 2], ["bridge", 2], ["crate_door", 2], ["and", 5], ["pyramid", 3],
				["ring", 3], ["lift", 10], ["launch", 10]]
		pr.w_crate = [["here", 1], ["drop", 3], ["pocket", 3], ["far", 4], ["shared", 8]]
	else:
		# Словник v2 частіше, схема «замок на два ключі + клапан» рідше: у пулі G вона була в більшості кімнат
		pr.w_pass = [["open", 2], ["hold_up", 2], ["bridge", 3], ["crate_door", 3], ["and", 3], ["pyramid", 6],
				["ring", 6], ["lift", 4], ["launch", 4]]
		pr.w_crate = [["here", 2], ["drop", 2], ["pocket", 3], ["far", 3], ["shared", 6]]
		pr.rope_pct = 60
	return pr


static func _w(list: Array, name: String) -> int:
	for o: Array in list:
		if String(o[0]) == name:
			return int(o[1])
	return 0

## Слоти відсіку (зсув від лівої стіни): важка плита біля лівої стіни (двері до кишені), важка плита біля правої стіни й
## сходинка між нею та стіною (див. _put_heavy_plate); вихід 2 × 2 біля правої стіни.
const SLOT_LEFT_PLATE := 1
const SLOT_RIGHT_PLATE := 7
const SLOT_RIGHT_STEP := 8
const SLOT_EXIT: Array[int] = [7, 8]
## Вихід у кишені (кімната-петля) — біля лівої стіни.
const SLOT_EXIT_POCKET: Array[int] = [0, 1]
## Лівий край отвору в стелі (отвір завширшки 2).
const HOLE_OFFSETS: Array[int] = [3, 4]


## Відсік: манеж (M) і колосники над ним (U).
class Bay:
	extends RefCounted
	var m_used := false
	var u_used := false
	## Плита-стеля над манежем: "solid", "hole" (отвір униз), "throw" (отвір + зона K під ним).
	var v := "solid"
	var hole := -1
	## В отвір над цим відсіком легкий скидає ящик (тоді тут не може бути кидка: ящик упав би важкому на голову).
	var drop := false
	## Колосники над відсіком — канат замість підлоги (коридор заввишки 1 над канатом, зона T на манежі під ним).
	var u_rope := false
	## Особливий відсік: "" | "pyramid" (полиця h 4 біля правої стіни) | "ring" (полиця h 4 і кільце під стелею). У відсіку з
	## пірамідою не буває ні кидка, ні отворів у стелі (легкий упав би на полицю згори).
	var special := ""
	## Під відсіком сходи з підвалу (за дверима дошки з полицею).
	var stairs := false
	var no_hole := false
	var no_throw := false
	## Символи на підлозі манежу й колосників за зсувом (порожній рядок — вільно).
	var m_slots := PackedStringArray()
	var u_slots := PackedStringArray()

	func _init() -> void:
		m_slots.resize(BAY_W)
		u_slots.resize(BAY_W)


## План кімнати: граф залежностей + абстрактна розкладка у відсіки (до малювання карти).
class Plan:
	extends RefCounted
	var path_len := 0
	var prof: Profile = null
	## Відсіки за індексом колонки + 1 (індекс 0 — кишеня ліворуч від старту, колонка -1).
	var bays: Array[Bay] = []
	## Стіни: індекс j — між колонками j-1 і j (j = 0 — між кишенею й стартом). {m: "wall"|"open"|"door", u: "wall"|"open",
	## letter, sill (двері на порозі — сходинці біля важкої плити)}
	var walls: Array[Dictionary] = []
	var letters := 0
	var throws: Array[int] = []      # колонки з кидком
	var launches: Array[int] = []    # колонки з дошкою й полицею (легкого підкидає на колосники)
	## Підвал: 0 — немає, 1 — колодязі ліфта, 2 — підвал з дошкою.
	var depth := 0
	var crates: Array[Dictionary] = []   # {id, col, tier, off, node, plates: [[col, off]]}
	var pocket := ""                 # "" | "throw" | "fetch" | "exit"
	## Вимкнені в цій кімнаті правила (палітра, PALETTE_PERCENT).
	var off_rules: PackedStringArray = []
	var loop := false                # вихід у кишені ліворуч від старту
	var ropes := 0
	## Граф: вузли [{text}], ребра [від, до] = «від потребує до».
	var nodes: Array[Dictionary] = []
	var edges: Array[Vector2i] = []
	var both_node: Dictionary = {}   # колонка → вузол «обоє в M[c]» (лише пошук, без ітерації)
	var light_node: Dictionary = {}  # колонка кидка → вузол «L на колосниках»
	var start_node := -1
	## Патерни: [{kind, …}] (координати — колонка й зсув; у клітинки карти переводить render)
	var patterns: Array[Dictionary] = []
	## Правила, що спрацювали (підпис графа для звіту різноманіття).
	var rules: PackedStringArray = []
	var failed := ""

	func bay(c: int) -> Bay:
		return bays[c + 1]

	## Рядків у карті: з підвалом більше.
	func rows() -> int:
		return BASEMENT_ROWS if depth >= 2 else (WELL_ROWS if depth == 1 else ROWS)

	func node(text: String) -> int:
		nodes.append({"text": text})
		return nodes.size() - 1

	func need(from: int, to: int) -> void:
		var e := Vector2i(from, to)
		if from >= 0 and to >= 0 and from != to and not edges.has(e):
			edges.append(e)


# === Вхід =============================================================================

## Генерує кімнату за seed. opts: difficulty ("medium" | "hard", профіль Profile), attempts (з профілю), verify (true —
## дорогі фільтри: дозвільний не коротший і нокаути патернів), check_all (дорогі фільтри для всіх кандидатів — для звіту).
## Повертає {ok, seed, version, difficulty, rows, latch, graph, patterns, rules, solution, length, metrics, score, realized,
## attempt, mirrored, stats}. ok = false — жодна спроба не пройшла фільтрів.
## Складна й середня кімнати за тим самим seed різні: seed RNG складної зсунуто (HARD_SEED_SALT).
static func generate(seed: int, opts: Dictionary = {}) -> Dictionary:
	var prof := profile(String(opts.get("difficulty", "medium")))
	var attempts := int(opts.get("attempts", prof.attempts))
	var verify := bool(opts.get("verify", true))
	var check_all := bool(opts.get("check_all", false))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed + (HARD_SEED_SALT if prof.hard else 0)
	var t0 := Time.get_ticks_msec()
	var stats := {"attempts": attempts, "planned": 0, "l0": 0, "solved": 0, "realized": 0, "verified": 0, "checked": 0,
			"perm_fail": 0, "knock_fail": 0, "limit": 0, "msec": 0, "cons_ms": 0, "verify_ms": 0, "fail_why": []}
	var cands: Array = []   # [ранг, спроба, план, рядки, розв'язок, метрика, реалізовані, дзеркало, патерни в клітинках]
	for i in attempts:
		var plan := compose(rng, prof)
		var mirror := rng.randi_range(0, 99) < MIRROR_PERCENT
		if plan == null:
			continue
		stats.planned += 1
		var rows := render(plan)
		var pats := patterns_in_cells(plan)
		if mirror:
			rows = mirror_rows(rows)
			pats = mirror_patterns(pats, rows[0].length())
		if not RoomGenerator.check_l0(rows).is_empty():
			(stats.fail_why as Array).append("l0")
			continue
		# Страховка до розкладки: плита й її двері (канат і T, u і v) мають уміщатися в кадр (MAX_LINK_DX)
		if max_link_dx(rows) > MAX_LINK_DX:
			(stats.fail_why as Array).append("link")
			continue
		stats.l0 += 1
		var tc := Time.get_ticks_msec()
		var s := _solve(rows, PuzzleModel.MODE_CONSERVATIVE, 0, -1, prof.cons_limit)
		stats.cons_ms += Time.get_ticks_msec() - tc
		if s.status != PuzzleSolver.STATUS_SOLVED:
			if s.status == PuzzleSolver.STATUS_LIMIT:
				stats.limit += 1
			(stats.fail_why as Array).append("cons:" + s.status)
			continue
		stats.solved += 1
		var real := realized(s, pats)
		if real.missing.size() > 0:
			(stats.fail_why as Array).append("pattern:" + ",".join(real.missing))
			continue
		stats.realized += 1
		var mt := PuzzleMetrics.compute(s, false)
		if mt.L < prof.min_l:
			(stats.fail_why as Array).append("L=%d" % mt.L)
			continue
		if prof.hard and (not mt.hard or mt.score < HARD_MIN_SCORE):
			(stats.fail_why as Array).append("hard:%.0f,%s" % [mt.score, ",".join(mt.hard_missing)])
			continue
		cands.append([rank_score(mt, real), i, plan, rows, s, mt, real, mirror, pats])
	cands.sort_custom(func(x: Array, y: Array) -> bool:
		return x[0] > y[0] or (x[0] == y[0] and x[1] < y[1]))
	var best: Array = []
	for c: Array in cands:
		if not best.is_empty() and not check_all:
			break
		var why := ""
		if verify:
			var tv := Time.get_ticks_msec()
			why = verify_room(c[3], c[4], c[8])
			stats.verify_ms += Time.get_ticks_msec() - tv
		stats.checked += 1
		if why == "":
			stats.verified += 1
			if best.is_empty():
				best = c
		elif why.begins_with("perm"):
			stats.perm_fail += 1
			(stats.fail_why as Array).append(why)
		else:
			stats.knock_fail += 1
			(stats.fail_why as Array).append(why)
	stats.msec = Time.get_ticks_msec() - t0
	var out := {"ok": not best.is_empty(), "seed": seed, "version": VERSION, "difficulty": prof.name,
			"rows": PackedStringArray(), "latch": [],
			"graph": PackedStringArray(), "patterns": [], "rules": PackedStringArray(), "solution": PackedStringArray(),
			"length": -1, "metrics": null, "score": 0.0, "rank": 0.0, "realized": {}, "attempt": -1, "mirrored": false,
			"stats": stats}
	if best.is_empty():
		return out
	var plan: Plan = best[2]
	var bs: PuzzleSolver = best[4]
	out.rows = best[3]
	out.graph = graph_text(plan)
	out.patterns = best[8]
	out.rules = plan.rules
	out.solution = bs.describe()
	out.length = bs.length
	out.metrics = best[5]
	out.score = (best[5] as PuzzleMetrics).score
	out.rank = best[0]
	out.realized = best[6]
	out.attempt = best[1]
	out.mirrored = best[7]
	return out


## Бал вибору серед кандидатів: бал метрики + 1 за кожен різний реалізований вид патерну (переплетення — те, заради чого
## спринт; бал метрики сам по собі його не бачить).
static func rank_score(mt: PuzzleMetrics, real: Dictionary) -> float:
	return mt.score + float((real.kinds as PackedStringArray).size())


# === Граф: правила від цілі назад =========================================================

## Будує план: граф залежностей від цілі назад і його розкладку у відсіки. null — правила не вклалися в обмеження
## (літери, ящики, кидки) чи патернів замало.
static func compose(rng: RandomNumberGenerator, prof: Profile = null) -> Plan:
	var p := Plan.new()
	p.prof = prof if prof != null else profile("medium")
	p.path_len = rng.randi_range(p.prof.path_min, p.prof.path_max)
	# Петля — вихід у кишені, тож лише коли кишеня вміщається в ширину кімнати (RNG тягнемо завжди: план за seed сталий)
	p.loop = rng.randi_range(0, 99) < LOOP_PERCENT and _pocket_fits(p)
	for group: Array in [["crate_door", "hold_up", "and", "bridge", "pyramid", "ring", "lift", "launch"],
			["here", "drop", "pocket", "far", "shared"]]:
		var kept := 0
		for r: String in group:
			if rng.randi_range(0, 99) < PALETTE_PERCENT:
				kept += 1
			else:
				p.off_rules.append(r)
		if kept == 0:
			p.off_rules.remove_at(p.off_rules.find(group[rng.randi_range(0, group.size() - 1)]))
	for c in range(-1, p.path_len):
		p.bays.append(Bay.new())
	for j in p.path_len:
		p.walls.append({"m": "wall", "u": "wall", "letter": -1, "sill": false, "gap": -1})
	p.bay(0).m_used = true
	var exit_col := -1 if p.loop else p.path_len - 1
	p.bay(exit_col).m_used = true
	for off in (SLOT_EXIT_POCKET if p.loop else SLOT_EXIT):
		p.bay(exit_col).m_slots[off] = "E"
	if p.loop:
		p.pocket = "exit"
		p.patterns.append({"kind": "loop"})
	p.start_node = p.node("старт: обоє в M0")
	p.both_node[0] = p.start_node
	var goal := p.node("ЦІЛЬ: обоє у виході (%s) і зірка взята" % _bay_name(exit_col))
	p.need(goal, _need_both(p, rng, exit_col))
	if p.failed != "":
		return null
	p.need(goal, _place_star(p, rng))
	if p.failed != "":
		return null
	_place_spawns(p)
	if p.failed != "" or p.patterns.size() < p.prof.min_patterns:
		return null
	# Складна кімната мусить мати злагодженість на відстані (CA ≥ 1, PuzzleMetrics): без каната, ліфта чи дошки її немає
	# звідки взятися, тож такий план відкидаємо ще до розв'язування (дешево, тому й спроб у профілі hard більше)
	if p.prof.hard and not p.patterns.any(func(q: Dictionary) -> bool:
			return String(q.kind) in ["rope", "lift", "launch"]):
		return null
	return p


## Назва відсіку манежу у графі: M0 — старт, M-1 — кишеня ліворуч від старту.
static func _bay_name(c: int) -> String:
	return "M%d" % c


## «Обоє в M[c]»: правило переходу з сусіднього відсіку ближче до старту й рекурсія до старту. Звичайний перехід — з
## M[c-1] праворуч (стіна c, плита біля правої стіни ближнього відсіку); у кімнаті-петлі вихід у кишені ліворуч від старту
## (c = -1): перехід із M0 ліворуч (стіна 0, плита біля лівої стіни M0), а ключі можуть лежати праворуч — по них іти й
## повертатися. no_sill — перехід має пропускати ящик (без порога-сходинки). Повертає вузол.
static func _need_both(p: Plan, rng: RandomNumberGenerator, c: int, no_sill := false) -> int:
	if p.both_node.has(c):
		return p.both_node[c]
	var n := p.node("обоє в %s" % _bay_name(c))
	p.both_node[c] = n
	p.bay(c).m_used = true
	var near := 0 if c < 0 else c - 1
	var wall := 0 if c < 0 else c
	var side := "left" if c < 0 else "right"
	# Кидок для цього переходу — у будь-якому відсіку, де обоє бувають до нього: ліворуч (звичайно) чи будь-де (петля)
	var hi := p.path_len - 1 if c < 0 else c - 1
	p.need(n, _need_both(p, rng, near))
	var opts: Array = []
	for o: Array in p.prof.w_pass:
		var r := String(o[0])
		if int(o[1]) <= 0:
			continue
		if r == "open" and c < 0:
			continue   # вихід у кишені без замка — не петля
		if (r == "crate_door" or r == "and") and no_sill:
			continue
		if r in ["pyramid", "ring", "lift", "launch"] and not _special_ok(p, r, near, c, no_sill):
			continue
		opts.append(o)
	var rule := _pick(rng, _palette(p, opts)) if p.letters < MAX_LETTERS else "open"
	var w: Dictionary = p.walls[wall]
	if rule == "open":
		w.m = "open"
		p.rules.append("open")
		return n
	if rule == "lift":
		_rule_lift(p, rng, n, near, c, wall, hi)
		return n
	if rule == "bridge" or rule == "pyramid" or rule == "ring" or rule == "launch":
		w.oneway = true
	var letter := p.letters
	p.letters += 1
	w.m = "door"
	w.letter = letter
	var dn := p.node("двері %s відчинені (між %s і %s)" % [LevelData.DOOR_CHARS[letter], _bay_name(near), _bay_name(c)])
	p.need(n, dn)
	p.rules.append(rule + ("@loop" if c < 0 else ""))
	var up_cols: Array[int] = [near, c]
	match rule:
		"crate_door":
			var q := _put_heavy_plate(p, near, side, letter)
			p.need(dn, _need_crate(p, rng, near, q, side))
			p.patterns.append({"kind": "crate_door", "door_col": wall, "letter": letter, "plate": [near, "M", q]})
		"hold_up":
			var up := up_cols[rng.randi_range(0, 1)]
			var off := _put_u_plate(p, up, letter, wall)
			var ln := p.node("L тримає плиту %s на колосниках над %s" % [LevelData.PLATE_CHARS[letter], _bay_name(up)])
			p.need(dn, ln)
			p.need(ln, _need_light_u(p, rng, up, hi))
			p.need(n, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "hold_above", "door_col": wall, "letter": letter, "plate": [up, "U", off]})
		"and":
			var q := _put_heavy_plate(p, near, side, letter)
			var up := up_cols[rng.randi_range(0, 1)]
			var off := _put_u_plate(p, up, letter, wall)
			var ln := p.node("L тримає плиту %s на колосниках над %s" % [LevelData.PLATE_CHARS[letter], _bay_name(up)])
			p.need(dn, ln)
			p.need(dn, _need_crate(p, rng, near, q, side))
			p.need(ln, _need_light_u(p, rng, up, hi))
			p.need(n, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "and_lock", "door_col": wall, "letter": letter, "plate": [up, "U", off],
					"heavy": [near, "M", q]})
		"bridge":
			var off := _free_m(p, c, [2, 3, 4, 5, 6])
			if off < 0:
				p.failed = "bridge: немає місця"
				return n
			p.bay(c).m_slots[off] = LevelData.PLATE_CHARS[letter]
			var ln := p.node("L спустився в %s і тисне плиту %s" % [_bay_name(c), LevelData.PLATE_CHARS[letter]])
			p.need(dn, ln)
			p.need(ln, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "bridge", "door_col": wall, "letter": letter, "plate": [c, "M", off]})
		"pyramid":
			# Полиця h 4 біля правої стіни ближнього відсіку, плита на ній; лаз над дверима — за важким
			var b := p.bay(near)
			b.special = "pyramid"
			b.no_hole = true
			b.no_throw = true
			for o in LEDGE_OFFS:
				b.m_slots[o] = "-"
			w.gap = GAP_ROW
			# Ящик крізь ці двері назад не пронести: легкий тримає плиту лише з голови важкого, а той — по той бік
			w.no_cargo = true
			var ln := p.node("L з голови H на полиці в %s тисне плиту %s (піраміда)" % [_bay_name(near),
					LevelData.PLATE_CHARS[letter]])
			var bn := p.node("H стоїть опорою піраміди в %s" % _bay_name(near))
			p.need(dn, ln)
			p.need(ln, bn)
			p.need(n, p.node("L лазом над дверима йде за H у %s" % _bay_name(c)))
			p.patterns.append({"kind": "pyramid", "door_col": wall, "letter": letter,
					"plate": [near, str(GAP_ROW), LEDGE_PLATE]})
			b.m_slots[LEDGE_PLATE] = "-" + LevelData.PLATE_CHARS[letter]
		"ring":
			# Місток, але плита на полиці h 4, куди легкий дістає лише кільцем
			var b := p.bay(c)
			b.special = "ring"
			if b.v == "solid":
				b.v = "hole"
				b.hole = RING_HOLE
			for o in RING_LEDGE_OFFS:
				b.m_slots[o] = "-"
			b.m_slots[RING_PLATE] = "-" + LevelData.PLATE_CHARS[letter]
			var ln := p.node("L на полиці в %s (кільцем) тисне плиту %s" % [_bay_name(c), LevelData.PLATE_CHARS[letter]])
			p.need(dn, ln)
			p.need(ln, _need_descent(p, rng, c, hi))
			p.patterns.append({"kind": "ring", "door_col": wall, "letter": letter,
					"plate": [c, str(GAP_ROW), RING_PLATE]})
		"launch":
			_rule_launch(p, rng, n, dn, near, c, wall, letter, hi)
	return n


## Ліфт-противага (перехід near → c): стіна c глуха, лише проріз на h4; важкого туди піднімає u, коли на v легкий разом з
## ящиком. Ящик на v — з самого старту (падає на v на першому кадрі, як у «Ліфті для силача») або його скидає легкий з
## колосників в отвір над v (клапан). Легкий іде слідом порожньою u: ящик тримає її вгорі. Назад крізь проріз не пройти.
static func _rule_lift(p: Plan, rng: RandomNumberGenerator, n: int, near: int, c: int, wall: int, hi: int) -> void:
	if p.crates.size() >= p.prof.max_crates:
		p.failed = "ліфт: ящиків забагато"
		return
	var w: Dictionary = p.walls[wall]
	w.m = "lift"
	w.oneway = true
	w.no_cargo = true
	var b := p.bay(near)
	b.special = "lift"
	b.no_hole = true
	b.no_throw = true
	for o in BAY_W:
		b.m_slots[o] = "-"
	p.depth = maxi(p.depth, 1)
	p.rules.append("lift")
	var drop := not p.off_rules.has("drop") and rng.randi_range(0, 99) < 50
	var cn := -1
	var cell: Array = []
	if drop:
		b.v = "hole"
		b.hole = LIFT_V_OFFS[0]
		b.u_used = true
		b.drop = true
		b.u_slots[LIFT_DROP_OFF] = "O"
		cn = p.node("L зіштовхує ящик %d з колосників в отвір на противагу v у %s" % [p.crates.size(), _bay_name(near)])
		p.need(cn, _need_light_u(p, rng, near, hi, "crate"))
		cell = [near, "U", LIFT_DROP_OFF]
		p.patterns.append({"kind": "valve_drop", "crate": p.crates.size(), "col": near})
	else:
		b.m_slots[LIFT_V_OFFS[0]] = "O"
		cn = p.node("ящик %d на противазі v у %s (з самого старту)" % [p.crates.size(), _bay_name(near)])
		p.need(cn, p.start_node)
		cell = [near, "M", LIFT_V_OFFS[0]]
	p.crates.append({"id": p.crates.size(), "home": near, "tier": String(cell[1]), "col": near, "off": int(cell[2]),
			"node": cn, "plates": []})
	var hn := p.node("H ліфтом на проріз h4 між %s і %s: L з ящиком на противазі (1 + 2 > 2)" % [_bay_name(near),
			_bay_name(c)])
	p.need(hn, cn)
	p.need(hn, _need_both(p, rng, near))
	p.need(n, hn)
	p.need(n, p.node("L слідом порожньою u (ящик тримає її вгорі) у %s" % _bay_name(c)))
	p.patterns.append({"kind": "lift", "door_col": wall, "vcrate": cell, "src": "drop" if drop else "start"})


## Дошка з крихкою полицею (перехід near → c): у near сходинка, вежа h3, полиця над піднятим краєм дошки в підвалі, шахта
## над нижнім краєм до колосників. Стіна c на манежі глуха, двері — у підвалі; плиту дверей легкий тримає на колосниках,
## куди його підкинуло. Важкий підвалом і сходами виходить у M[c], легкий спускається в M[c] з колосників.
static func _rule_launch(p: Plan, rng: RandomNumberGenerator, n: int, dn: int, near: int, c: int, wall: int,
		letter: int, hi: int) -> void:
	var w: Dictionary = p.walls[wall]
	w.m = "launch"
	w.no_cargo = true
	var b := p.bay(near)
	b.special = "launch"
	b.no_hole = true
	b.no_throw = true
	b.v = "hole"
	b.hole = LAUNCH_SHAFT
	b.u_used = true
	for o in range(1, BAY_W):
		b.m_slots[o] = "-"
	var bc := p.bay(c)
	bc.stairs = true
	bc.no_throw = true
	bc.m_slots[STAIRS_LOW] = "-"
	bc.m_slots[STAIRS_HIGH] = "-"
	p.depth = 2
	p.launches.append(near)
	var ln := p.node("H провалюється крізь полицю в %s, і дошка підкидає L з нижнього краю на колосники" % _bay_name(near))
	p.need(ln, _need_both(p, rng, near))
	p.light_node[near] = ln
	var up: int = [near, c][rng.randi_range(0, 1)]
	var off := _put_u_plate(p, up, letter, wall)
	var pn := p.node("L тримає плиту %s на колосниках над %s, H підвалом до дверей" % [LevelData.PLATE_CHARS[letter],
			_bay_name(up)])
	p.need(dn, pn)
	p.need(pn, _need_light_u(p, rng, up, hi))
	p.need(n, _need_descent(p, rng, c, hi))
	p.patterns.append({"kind": "launch", "door_col": wall, "letter": letter, "plate": [up, "U", off]})


## Чи можна в переході near → c поставити особливий відсік rule (pyramid, ring). Лише звичайний перехід праворуч у
## кімнаті без петлі (назад крізь ці двері не пройти) і без вимоги пропускати ящик. Піраміда: ближній відсік без отвору
## в стелі, кидка й предметів біля правої стіни (там полиця). Кільце: дальній відсік без каната й скидання, отвір у стелі
## далеко від полиці, біля правої стіни вільно.
static func _special_ok(p: Plan, rule: String, near: int, c: int, no_sill: bool) -> bool:
	# Двері піраміди й кільця тримає легкий, що лишився по той бік: назад крізь них не пройти, тож у петлі їм не місце
	if c <= 0 or near < 0 or no_sill or p.loop:
		return false
	var bn := p.bay(near)
	var bc := p.bay(c)
	match rule:
		"pyramid":
			if bn.special != "" or bn.v != "solid" or bn.drop or bn.u_rope:
				return false
			for o in LEDGE_OFFS:
				if bn.m_slots[o] != "":
					return false
			return true
		"ring":
			if bc.special != "" or bc.u_rope or bc.drop:
				return false
			if bc.v != "solid" and bc.hole + 1 >= RING_OFF:
				return false
			for o in RING_LEDGE_OFFS:
				if bc.m_slots[o] != "":
					return false
			return true
		"lift", "launch":
			# Ліфт і дошка займають увесь ближній відсік (крім колонки 0 у дошки), тож не в стартовому (там герої)
			if near < 1 or bn.special != "" or bn.v != "solid" or bn.drop or bn.u_rope:
				return false
			# Не одразу за іншим ліфтом чи дошкою: важкий падає з прорізу h4 просто на противагу, і цеглинки злипаються
			if String((p.walls[near] as Dictionary).m) in ["lift", "launch"]:
				return false
			for o in range(0 if rule == "lift" else 1, BAY_W):
				if bn.m_slots[o] != "":
					return false
			if rule == "launch" and (bc.special != "" or bc.stairs or bc.m_slots[STAIRS_LOW] != "" or
					bc.m_slots[STAIRS_HIGH] != "" or bc.v == "throw"):
				return false
			return true
	return false


## «L спускається в M[c] з колосників»: отвір у стелі над M[c], а на колосники L потрапляє кидком у відсіку з колонкою
## ≤ hi (обоє бувають там до переходу в M[c]). Повертає вузол.
static func _need_descent(p: Plan, rng: RandomNumberGenerator, c: int, hi: int) -> int:
	var b := p.bay(c)
	if b.no_hole:
		p.failed = "спуск: у відсіку піраміда"
		return -1
	if b.v == "solid":
		b.v = "hole"
		b.hole = HOLE_OFFSETS[rng.randi_range(0, HOLE_OFFSETS.size() - 1)]
	var n := p.node("L спускається отвором у %s" % _bay_name(c))
	p.need(n, _need_light_u(p, rng, c, hi, "descent"))
	return n


## «L на колосниках над M[col]»: кидок у відсіку манежу з колонкою з [0, hi] (обоє там бувають до цього переходу) чи в
## кишені. Відкриває колосники від кидка до col (дорогою може стати канат). Повертає вузол.
static func _need_light_u(p: Plan, rng: RandomNumberGenerator, col: int, hi: int, purpose := "plate",
		force_rope := false) -> int:
	var k := -2
	var lo := _oneway_lo(p, hi)
	# Дошка з полицею, яка вже закидає легкого на колосники в цьому діапазоні, — спершу вона (кидок там зайвий)
	for t in p.launches:
		if t <= hi and t >= lo:
			k = t
			break
	for t in p.throws:
		if k != -2:
			break
		if t <= hi and t >= lo and (t >= 0 or p.pocket == "throw"):
			k = t
			break
	if k == -2:
		if p.throws.size() >= MAX_THROWS:
			p.failed = "кидків забагато"
			return -1
		var can_pocket := p.pocket == "" and _pocket_fits(p) and p.letters < MAX_LETTERS and \
				p.crates.size() < p.prof.max_crates and lo <= 0
		var cols: Array[int] = []
		for c in range(maxi(0, lo), maxi(0, hi) + 1):
			# Кидок у відсіку з кільцем закинув би легкого просто на полицю
			if not p.bay(c).drop and not p.bay(c).u_rope and not p.bay(c).no_throw and p.bay(c).special != "ring":
				cols.append(c)
		if can_pocket and rng.randi_range(0, 99) < POCKET_THROW_PERCENT:
			k = -1
		elif cols.is_empty():
			p.failed = "кидок: немає відсіку"
			return -1
		elif p.loop and cols.size() > 1:
			# Петля: кидок праворуч від старту, щоб по ключі довелося йти й повертатися
			k = cols[rng.randi_range(1, cols.size() - 1)]
		else:
			k = cols[rng.randi_range(0, cols.size() - 1)]
		_make_throw(p, rng, k)
		if p.failed != "":
			return -1
	var rope := _open_u(p, rng, k, col, hi, force_rope, purpose)
	var base: int = p.light_node.get(k, -1)
	if rope < 0:
		return base
	var n := p.node("L на колосниках над %s (через канат)" % _bay_name(col))
	p.need(n, base)
	p.need(n, rope)
	return n


## Найлівіший відсік, куди обоє ще можуть повернутися, коли вже пройшли до колонки hi: за односторонніми дверима
## (піраміда, кільце, місток — плиту тримає легкий по той бік, і назад удвох не пройти) повернення немає.
static func _oneway_lo(p: Plan, hi: int) -> int:
	var lo := -1
	for j in range(1, mini(hi, p.path_len - 1) + 1):
		if bool((p.walls[j] as Dictionary).get("oneway", false)):
			lo = j
	return lo


## Кидок у колонці k: отвір у стелі, зона K під ним, колосники над k. Кидок у кишені — двері від ящика на плиті біля лівої
## стіни старту.
static func _make_throw(p: Plan, rng: RandomNumberGenerator, k: int) -> void:
	var b := p.bay(k)
	if b.v == "throw":
		return
	if b.drop or b.u_rope or b.no_throw:
		p.failed = "кидок: відсік зайнятий"
		return
	if b.v == "solid":
		b.hole = HOLE_OFFSETS[rng.randi_range(0, HOLE_OFFSETS.size() - 1)]
	b.v = "throw"
	for off in [b.hole, b.hole + 1]:
		if b.m_slots[off] != "":
			p.failed = "кидок: зона K зайнята"
			return
		b.m_slots[off] = "K"
	b.u_used = true
	p.throws.append(k)
	p.throws.sort()
	var tn := p.node("кидок у %s: H кидає L на колосники" % _bay_name(k))
	var ln := p.node("L на колосниках (від кидка в %s)" % _bay_name(k))
	p.light_node[k] = ln
	p.need(ln, tn)
	p.patterns.append({"kind": "throw", "col": k})
	if k >= 0:
		p.need(tn, _need_both(p, rng, k))
		return
	# Кишеня з кидком: двері від ящика на важкій плиті біля лівої стіни M0
	p.pocket = "throw"
	b.m_used = true
	var letter := p.letters
	p.letters += 1
	var w: Dictionary = p.walls[0]
	w.m = "door"
	w.letter = letter
	var dn := p.node("двері %s до кишені відчинені" % LevelData.DOOR_CHARS[letter])
	p.need(tn, dn)
	p.need(tn, p.start_node)
	var q := _put_heavy_plate(p, 0, "left", letter)
	p.need(dn, _need_crate(p, rng, 0, q, "left"))
	p.rules.append("pocket_throw")
	p.patterns.append({"kind": "crate_door", "door_col": 0, "letter": letter, "plate": [0, "M", q]})


## Колосники від колонки a до b: відсіки U задіяні, стіни між ними відчинені (прохід заввишки 2). Проміжний відсік, ще не
## задіяний на колосниках, може стати канатом (легкий іде ним, поки важкий тримає X у зоні T на манежі під ним) — якщо
## обоє бувають у ньому до цього переходу (колонка ≤ hi). Повертає вузол «H тримає канат» чи -1.
static func _open_u(p: Plan, rng: RandomNumberGenerator, a: int, b: int, hi: int, force_rope := false,
		purpose := "") -> int:
	var lo := mini(a, b)
	var top := maxi(a, b)
	var rope_node := -1
	for c in range(lo + 1, top):
		var bay := p.bay(c)
		if p.ropes > 0 or bay.u_used or bay.v != "solid" or c > hi or c < 0 or bay.no_hole or bay.special != "":
			continue
		if rng.randi_range(0, 99) >= (100 if force_rope else p.prof.rope_pct):
			continue
		var zone := -1
		for o in [3, 2, 4]:
			if bay.m_slots[o] == "" and bay.m_slots[o + 1] == "" and bay.m_slots[o + 2] == "":
				zone = o
				break
		if zone < 0:
			continue
		bay.u_rope = true
		p.ropes += 1
		for o in range(zone, zone + 3):
			bay.m_slots[o] = "T"
		var tn := p.node("H тримає канат у зоні T (%s), L іде канатом над ним" % _bay_name(c))
		p.need(tn, _need_both(p, rng, c))
		p.rules.append("rope")
		p.patterns.append({"kind": "rope", "col": c, "purpose": purpose})
		rope_node = tn
	for c in range(lo, top + 1):
		p.bay(c).u_used = true
	for j in range(lo + 1, top + 1):
		(p.walls[j] as Dictionary).u = "open"
	return rope_node


## «Ящик на важкій плиті (col, q)»: тут / скинутий з колосників / з кишені / здалеку (з відсіку праворуч — іти й повертатися)
## / спільний з іншою плитою цього відсіку. Повертає вузол.
static func _need_crate(p: Plan, rng: RandomNumberGenerator, col: int, q: int, side: String) -> int:
	var shared := -1
	for i in p.crates.size():
		var cr: Dictionary = p.crates[i]
		if int(cr.home) == col and (cr.plates as Array).size() == 1:
			shared = i
			break
	var opts: Array = []
	if shared >= 0:
		opts.append(["shared", 0])
	var wc := p.prof.w_crate
	if shared >= 0:
		opts[0][1] = _w(wc, "shared")
	if p.crates.size() < p.prof.max_crates:
		var bc := p.bay(col)
		if p.bay(col).special != "pyramid":
			opts.append(["here", _w(wc, "here")])
		if bc.v != "throw" and not bc.u_rope and not bc.no_hole and bc.special == "":
			opts.append(["drop", _w(wc, "drop")])
		if col == 0 and p.pocket == "" and _pocket_fits(p) and p.letters < MAX_LETTERS and _pocket_plate_cols(p) > 0:
			opts.append(["pocket", _w(wc, "pocket")])
		if side == "left" and col + 1 < p.path_len:
			opts.append(["far", _w(wc, "far")])
	if opts.is_empty():
		p.failed = "ящиків забагато"
		return -1
	var how := _pick(rng, _palette(p, opts))
	var pn := p.node("ящик на важкій плиті %s (%s)" % [p.bay(col).m_slots[q], _bay_name(col)])
	if how == "far":
		# Ящик у відсіку праворуч: переходи до нього мають пропускати ящик (без порога); не вийшло — ящик тут
		var j := rng.randi_range(col + 1, p.path_len - 1)
		_need_both(p, rng, j, true)
		var ok := true
		for wj in range(col + 1, j + 1):
			var wd: Dictionary = p.walls[wj]
			if String(wd.m) == "wall" or bool(wd.sill) or bool(wd.get("no_cargo", false)):
				ok = false
		var off := _free_m(p, j, [4, 3, 5, 2, 6])
		if ok and off >= 0 and p.bay(j).special == "":
			p.rules.append("crate_far")
			p.bay(j).m_slots[off] = "O"
			var cn := p.node("H приносить ящик %d з %s назад у %s" % [p.crates.size(), _bay_name(j), _bay_name(col)])
			p.need(cn, _need_both(p, rng, j))
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "M", "col": j, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			p.patterns.append({"kind": "fetch_return", "crate": p.crates.size() - 1, "door_col": col + 1})
			return pn
		how = "here"
	p.rules.append("crate_" + how)
	match how:
		"shared":
			var cr: Dictionary = p.crates[shared]
			(cr.plates as Array).append([col, q])
			p.need(pn, int(cr.node))
			p.patterns.append({"kind": "shared_crate", "crate": shared, "plates": cr.plates.duplicate(true)})
			return pn
		"here":
			var off := _free_m(p, col, [3, 4, 5, 2, 6] if side == "right" else [4, 5, 3, 6, 2])
			if off < 0:
				p.failed = "ящик: немає місця"
				return pn
			p.bay(col).m_slots[off] = "O"
			var cn := p.node("ящик %d у %s" % [p.crates.size(), _bay_name(col)])
			p.need(cn, p.start_node)
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "M", "col": col, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			return pn
		"drop":
			var b := p.bay(col)
			if b.v == "solid":
				b.v = "hole"
				b.hole = HOLE_OFFSETS[rng.randi_range(0, HOLE_OFFSETS.size() - 1)]
			b.u_used = true
			b.drop = true
			# Ящик на колосниках поруч з отвором, з боку, звідки його треба штовхати до плити
			var prefs: Array = [b.hole - 1, b.hole + 2] if side == "right" else [b.hole + 2, b.hole - 1]
			var off := -1
			for o: int in prefs:
				if o >= 0 and o < BAY_W and b.u_slots[o] == "":
					off = o
					break
			if off < 0:
				p.failed = "скидання: немає місця"
				return pn
			b.u_slots[off] = "O"
			var cn := p.node("L зіштовхує ящик %d з колосників в отвір над %s" % [p.crates.size(), _bay_name(col)])
			p.need(cn, _need_light_u(p, rng, col, maxi(col, 0) if not p.loop else p.path_len - 1, "crate"))
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "U", "col": col, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			p.patterns.append({"kind": "valve_drop", "crate": p.crates.size() - 1, "col": col})
			return pn
		"pocket":
			p.pocket = "fetch"
			var pb := p.bay(-1)
			pb.m_used = true
			var off := 5
			pb.m_slots[off] = "O"
			var letter := p.letters
			p.letters += 1
			var w: Dictionary = p.walls[0]
			w.m = "door"
			w.letter = letter
			# Плиту дверей кишені легкий тримає на колосниках не далі за MAX_LINK_DX від дверей (важкий тим часом у кишені)
			var up := rng.randi_range(0, _pocket_plate_cols(p) - 1)
			var uoff := _put_u_plate(p, up, letter, 0)
			var dn := p.node("двері %s до кишені відчинені" % LevelData.DOOR_CHARS[letter])
			var ln := p.node("L тримає плиту %s на колосниках над M%d" % [LevelData.PLATE_CHARS[letter], up])
			p.need(dn, ln)
			p.need(ln, _need_light_u(p, rng, up, 0))
			var cn := p.node("H приносить ящик %d з кишені в M0" % p.crates.size())
			p.need(cn, dn)
			p.crates.append({"id": p.crates.size(), "home": col, "tier": "M", "col": -1, "off": off, "node": cn,
					"plates": [[col, q]]})
			p.need(pn, cn)
			p.patterns.append({"kind": "fetch_return", "crate": p.crates.size() - 1, "door_col": 0})
			p.patterns.append({"kind": "hold_above", "door_col": 0, "letter": letter, "plate": [up, "U", uoff]})
			return pn
	return pn


## Зірка: на колосниках (задіяний відсік U, якнайдалі від першого кидка); без колосників — у відсіку манежу перед виходом.
static func _place_star(p: Plan, rng: RandomNumberGenerator) -> int:
	var cols: Array[int] = []
	for c in range(-1, p.path_len):
		if p.bay(c).u_used and not p.bay(c).u_rope:
			cols.append(c)
	if cols.is_empty():
		var sc := maxi(0, p.path_len - 2)
		var off := _free_m(p, sc, [4, 3, 5, 2, 6])
		if off < 0:
			p.failed = "зірка: немає місця"
			return -1
		p.bay(sc).m_slots[off] = "*"
		return p.node("зірка в M%d" % sc)
	var t0: int = p.throws[0] if p.throws.size() > 0 else 0
	# Канат до зірки: зірка на ще не задіяних колосниках за проміжним відсіком-канатом (якщо такий відсік є)
	if p.ropes == 0 and p.throws.size() > 0 and rng.randi_range(0, 99) < p.prof.star_rope_pct:
		var n_rope := _star_beyond_rope(p, rng)
		if n_rope >= 0:
			return n_rope
		if p.failed != "":
			return -1
	var far := cols[0]
	for c in cols:
		if absi(c - t0) > absi(far - t0) or (absi(c - t0) == absi(far - t0) and rng.randi_range(0, 1) == 0):
			far = c
	var b := p.bay(far)
	var off := -1
	for o in [1, 7, 2, 6, 0, 8]:
		if b.u_slots[o] == "" and not _over_hole(b, o):
			off = o
			break
	if off < 0:
		p.failed = "зірка: немає місця на колосниках"
		return -1
	b.u_slots[off] = "*"
	var n := p.node("зірка на колосниках над %s" % _bay_name(far))
	if p.light_node.has(t0):
		p.need(n, p.light_node[t0])
	return n


## Зірка за канатом: для кожного кидка t найдальший від нього відсік, над яким колосники ще не задіяні, і між ними — відсік-канат m
## (колосники не задіяні, стеля суцільна). Важкий тримає канат на манежі під m, поки легкий на колосниках від кидка t, тож
## між t і m не має бути односторонніх дверей (_oneway_lo). -1 — такого немає.
static func _star_beyond_rope(p: Plan, rng: RandomNumberGenerator) -> int:
	var hi := _last_col(p)
	var best := -2
	var best_t := -2
	for t in p.throws:
		for c in range(0, hi + 1):
			var b := p.bay(c)
			if b.u_used or absi(c - t) < 2 or not b.m_used:
				continue
			# Перший придатний проміжний відсік (його й обере _open_u)
			var m := -2
			for x in range(mini(c, t) + 1, maxi(c, t)):
				var mb := p.bay(x)
				if not mb.u_used and mb.v == "solid" and not mb.no_hole and mb.special == "" and mb.m_used and x >= 0:
					m = x
					break
			if m == -2 or _oneway_lo(p, m) > t or (t < 0 and p.pocket != "throw"):
				continue
			if best == -2 or absi(c - t) > absi(best - best_t):
				best = c
				best_t = t
	if best == -2:
		return -1
	var rope := _open_u(p, rng, best_t, best, hi, true, "star")
	if rope < 0:
		return -1
	var b := p.bay(best)
	var off := -1
	for o in [1, 7, 2, 6, 0, 8]:
		if b.u_slots[o] == "" and not _over_hole(b, o):
			off = o
			break
	if off < 0:
		p.failed = "зірка: немає місця на колосниках"
		return -1
	b.u_slots[off] = "*"
	var n := p.node("зірка на колосниках над %s (за канатом)" % _bay_name(best))
	p.need(n, p.light_node[best_t])
	p.need(n, rope)
	return n


## Герої на старті: дві вільні клітинки манежу M0.
static func _place_spawns(p: Plan) -> void:
	var b := p.bay(0)
	var got: Array[int] = []
	for o in [2, 3, 4, 5, 6, 1, 0, 7, 8]:
		if b.m_slots[o] == "":
			got.append(o)
		if got.size() == 2:
			break
	if got.size() < 2:
		p.failed = "старт: немає місця"
		return
	got.sort()
	b.m_slots[got[0]] = "2"
	b.m_slots[got[1]] = "1"


## Важка плита біля стіни відсіку. Праворуч — зі сходинкою між плитою й стіною: ящик зі сходинки до прорізу не дістане,
## тож двері його не викинуть на дальній бік, а сходинка стає порогом дверей (двері на рядок вище за підлогу, інакше
## важкий зі сходинки під притолоку не пролізе; як в атомі heavy_plate). Ліворуч (двері до кишені) — без сходинки: ящик,
## що спершу тисне цю плиту, важкий потім штовхає праворуч на другу плиту (спільний ресурс), а для цього треба стати
## ліворуч від ящика; ящик, викинутий дверима в кишеню, там нічого не відчиняє.
static func _put_heavy_plate(p: Plan, col: int, side: String, letter: int) -> int:
	var b := p.bay(col)
	var off := SLOT_RIGHT_PLATE if side == "right" else SLOT_LEFT_PLATE
	if b.m_slots[off] != "" or (side == "right" and b.m_slots[SLOT_RIGHT_STEP] != ""):
		p.failed = "важка плита: слот зайнятий"
		return off
	b.m_slots[off] = LevelData.HEAVY_PLATE_CHARS[letter]
	if side == "right":
		b.m_slots[SLOT_RIGHT_STEP] = "#"
		(p.walls[col + 1] as Dictionary).sill = true
	return off


## Плита на колосниках над M[col], яка відчиняє двері в стіні wall: лише в клітинці не далі за MAX_LINK_DX від дверей
## (той, хто тримає, і той, хто проходить, мають бути в одному кадрі камери).
static func _put_u_plate(p: Plan, col: int, letter: int, wall: int) -> int:
	var b := p.bay(col)
	b.u_used = true
	for o in [7, 1, 6, 2, 8, 0]:
		if b.u_slots[o] == "" and not _over_hole(b, o) and _link_dx(col, o, wall) <= MAX_LINK_DX:
			b.u_slots[o] = LevelData.PLATE_CHARS[letter]
			return o
	p.failed = "плита на колосниках: немає місця"
	return -1


## Відстань по горизонталі (тайлів) від клітинки (col, off) до стіни wall (стіна j — між відсіками j-1 і j). Від
## розкладки карти й дзеркала не залежить: відсіки однакові завширшки.
static func _link_dx(col: int, off: int, wall: int) -> int:
	return absi(col * (BAY_W + 1) + off - (wall * (BAY_W + 1) - 1))


## Чи вміщається кишеня ліворуч від старту в ширину кімнати (Profile.max_bays відсіків разом із нею).
static func _pocket_fits(p: Plan) -> bool:
	return p.path_len + 1 <= p.prof.max_bays


## Скільки відсіків від старту (M0, M1, …) можуть тримати плиту дверей кишені на колосниках: найближча до дверей клітинка
## відсіку не далі за MAX_LINK_DX (M0 — завжди, M1 — так, M2 — уже ні).
static func _pocket_plate_cols(p: Plan) -> int:
	var n := 0
	while n < p.path_len - 1 and _link_dx(n, 0, 0) <= MAX_LINK_DX:
		n += 1
	return n


static func _over_hole(b: Bay, o: int) -> bool:
	return b.v != "solid" and (o == b.hole or o == b.hole + 1)


static func _free_m(p: Plan, col: int, prefs: Array) -> int:
	var b := p.bay(col)
	for o: int in prefs:
		if b.m_slots[o] == "":
			return o
	return -1


## Варіанти без вимкнених палітрою кімнати; якщо палітра вимкнула всі — усі (щоб правило лишалося застосовним).
static func _palette(p: Plan, opts: Array) -> Array:
	var out: Array = []
	for o: Array in opts:
		if not p.off_rules.has(String(o[0])):
			out.append(o)
	return out if not out.is_empty() else opts


## Зважений вибір: opts — [[назва, вага], ...] у сталому порядку.
static func _pick(rng: RandomNumberGenerator, opts: Array) -> String:
	var total := 0
	for o: Array in opts:
		total += int(o[1])
	var r := rng.randi_range(0, total - 1)
	for o: Array in opts:
		r -= int(o[1])
		if r < 0:
			return String(o[0])
	return String(opts[0][0])


# === Розкладка: план → карта ==============================================================

## Перша колонка карти, з якої починається відсік у порядку малювання (кишеня є лише, якщо задіяна).
static func _first_col(p: Plan) -> int:
	return -1 if p.bay(-1).m_used else 0


## Ліва клітинка інтер'єру відсіку колонки c на карті.
static func bay_x(p: Plan, c: int) -> int:
	return 1 + (c - _first_col(p)) * (BAY_W + 1)


## Остання задіяна колонка манежу (у кімнаті-петлі відсіки праворуч можуть лишитися незадіяними — їх не малюємо).
static func _last_col(p: Plan) -> int:
	var last := 0
	for c in p.path_len:
		if p.bay(c).m_used:
			last = c
	return last


## Малює карту: відсіки, стіни (проходи, двері), стелю з отворами, канати, предмети.
static func render(p: Plan) -> PackedStringArray:
	var c0 := _first_col(p)
	var c1 := _last_col(p)
	var w := 1 + (c1 - c0 + 1) * (BAY_W + 1)
	var g: Array[String] = []
	for y in p.rows():
		g.append("#".repeat(w))
	for c in range(c0, c1 + 1):
		var b := p.bay(c)
		var x0 := bay_x(p, c)
		if b.m_used:
			_box(g, x0, M_FEET - TIER_H + 1, x0 + BAY_W - 1, M_FEET, ".")
		if b.u_rope:
			# Канат: коридор заввишки 1 над ним (стрибнути нікуди), під ним відкрито до манежу
			_box(g, x0, U_FEET, x0 + BAY_W - 1, U_FEET, ".")
			for y in SLAB_ROWS:
				_box(g, x0, y, x0 + BAY_W - 1, y, ".")
			_box(g, x0, SLAB_ROWS[0], x0 + BAY_W - 1, SLAB_ROWS[0], LevelData.ROPE_CHAR)
		elif b.u_used:
			_box(g, x0, U_FEET - TIER_H + 1, x0 + BAY_W - 1, U_FEET, ".")
		if b.v != "solid" and b.u_used and not b.u_rope:
			for y in SLAB_ROWS:
				_box(g, x0 + b.hole, y, x0 + b.hole + 1, y, ".")
		_render_special(g, b, x0)
		for o in BAY_W:
			var ch := b.m_slots[o]
			if ch == "E":
				_put(g, x0 + o, M_FEET - 1, "E")
				_put(g, x0 + o, M_FEET, "E")
			elif ch != "" and not ch.begins_with("-"):
				_put(g, x0 + o, M_FEET, ch)
			if b.u_slots[o] != "" and not b.u_slots[o].begins_with("-"):
				_put(g, x0 + o, U_FEET, b.u_slots[o])
		# Стіна ліворуч від відсіку (між c-1 і c)
		if c > c0:
			var wd: Dictionary = p.walls[c]
			var xw := x0 - 1
			match String(wd.m):
				"open":
					_box(g, xw, M_FEET - 1, xw, M_FEET, ".")
				"door":
					var lift := 1 if bool(wd.sill) else 0
					_box(g, xw, M_FEET - 1 - lift, xw, M_FEET - lift, LevelData.DOOR_CHARS[int(wd.letter)])
				"lift":
					_box(g, xw, LIFT_GAP_ROWS[0], xw, LIFT_GAP_ROWS[-1], ".")
				"launch":
					_box(g, xw, B_FEET - 1, xw, B_FEET, LevelData.DOOR_CHARS[int(wd.letter)])
			if int(wd.get("gap", -1)) >= 0:
				_put(g, xw, int(wd.gap), ".")
			var prev := p.bay(c - 1)
			if String(wd.u) == "open" and b.u_used and prev.u_used:
				var corridor := b.u_rope or prev.u_rope
				# Отвір у стелі впритул до стіни (шахта дошки, отвір над противагою ліфта): у прорізі заввишки 2 легкий
				# б'ється головою й не перестрибує отвір, тож прохід на всю висоту ярусу
				var tall := not corridor and ((b.v != "solid" and b.hole == 0) or (prev.v != "solid" and
						prev.hole + 1 == BAY_W - 1))
				_box(g, xw, U_FEET - TIER_H + 1 if tall else (U_FEET if corridor else U_FEET - 1), xw, U_FEET, ".")
	return PackedStringArray(g)


## Особливі відсіки: полиця піраміди з плитою, уступ з плитою й кільце (плита — у m_slots як «-літера»).
static func _render_special(g: Array[String], b: Bay, x0: int) -> void:
	match b.special:
		"pyramid":
			_box(g, x0 + LEDGE_OFFS[0], LEDGE_ROW, x0 + LEDGE_OFFS[-1], LEDGE_ROW, "#")
			_put(g, x0 + LEDGE_PLATE, LEDGE_ROW - 1, b.m_slots[LEDGE_PLATE].substr(1))
		"ring":
			_box(g, x0 + RING_LEDGE_OFFS[0], LEDGE_ROW, x0 + RING_LEDGE_OFFS[-1], LEDGE_ROW, "#")
			_put(g, x0 + RING_PLATE, LEDGE_ROW - 1, b.m_slots[RING_PLATE].substr(1))
			_put(g, x0 + RING_OFF, RING_ROW, LevelData.RING_CHAR)
		"lift":
			# Платформи на рядку підлоги (урівень з нею в рівновазі), під ними колодязі на 2 вниз
			for o in LIFT_V_OFFS:
				_put(g, x0 + o, M_FEET + 1, "v")
			for o in LIFT_U_OFFS:
				_put(g, x0 + o, M_FEET + 1, "u")
			_box(g, x0 + LIFT_V_OFFS[0], M_FEET + 2, x0 + LIFT_V_OFFS[-1], M_FEET + 3, ".")
			_box(g, x0 + LIFT_U_OFFS[0], M_FEET + 2, x0 + LIFT_U_OFFS[-1], M_FEET + 3, ".")
		"launch":
			_put(g, x0 + LAUNCH_STEP, M_FEET, "#")
			_box(g, x0 + LAUNCH_TOWER[0], LAUNCH_SHELF_ROW, x0 + LAUNCH_TOWER[-1], M_FEET, "#")
			_box(g, x0 + LAUNCH_SHELF[0], LAUNCH_SHELF_ROW, x0 + LAUNCH_SHELF[-1], LAUNCH_SHELF_ROW, LevelData.FRAGILE_CHAR)
			# Жолоб під полицею й шахта над нижнім краєм — крізь підлогу манежу в підвал
			_box(g, x0 + LAUNCH_SHELF[0], M_FEET + 1, x0 + LAUNCH_SHELF[-1], M_FEET + 1, ".")
			_box(g, x0 + LAUNCH_SHAFT, M_FEET + 1, x0 + LAUNCH_SHAFT + 1, M_FEET + 1, ".")
			# Стінка шахти з лазом заввишки 1 над полицею
			_box(g, x0 + LAUNCH_WALL, M_FEET - TIER_H + 1, x0 + LAUNCH_WALL, M_FEET, "#")
			_put(g, x0 + LAUNCH_WALL, LAUNCH_SHELF_ROW - 1, ".")
			_box(g, x0 + LAUNCH_SHELF[0], M_FEET + 2, x0 + BAY_W - 1, B_FEET, ".")
			_box(g, x0 + LAUNCH_SHELF[0], B_FEET, x0 + BAY_W - 1, B_FEET, "S")
	if b.stairs:
		# Підвал від дверей до сходів: прохід (колонки 0–1), сходинка h2 (колонка STAIRS_LOW), далі тверде h4 і отвір у
		# підлозі манежу над сходами
		_box(g, x0, M_FEET + 2, x0 + STAIRS_LOW - 1, B_FEET, ".")
		_box(g, x0 + STAIRS_LOW, M_FEET + 2, x0 + STAIRS_LOW, B_FEET - 2, ".")
		_box(g, x0 + STAIRS_LOW, M_FEET + 1, x0 + STAIRS_HIGH, M_FEET + 1, ".")


## Пов'язані частини механізмів на карті й відстань між ними по горизонталі, тайлів: [{what, dx}]. Плита літери й двері
## тієї ж літери (dx — до найдальшої клітинки дверей), k-тий канат «~» і k-та ділянка зони T, k-та платформа «u» і k-та «v»
## (ряди в порядку читання, як у LevelData). Для перевірки, що обоє героїв, які діють разом, уміщаються в кадр камери.
static func links(rows: PackedStringArray) -> Array:
	var out: Array = []
	for i in LevelData.PLATE_CHARS.length():
		var doors: Array[int] = []
		var plates: Array[int] = []
		for line in rows:
			for x in line.length():
				var ch := line[x]
				if ch == LevelData.DOOR_CHARS[i]:
					doors.append(x)
				elif ch == LevelData.PLATE_CHARS[i] or ch == LevelData.HEAVY_PLATE_CHARS[i]:
					plates.append(x)
		if doors.is_empty():
			continue
		for px in plates:
			var dx := 0
			for d in doors:
				dx = maxi(dx, absi(px - d))
			out.append({"what": "%s→%s" % [LevelData.PLATE_CHARS[i], LevelData.DOOR_CHARS[i]], "dx": dx})
	for pair: Array in [[LevelData.ROPE_CHAR, LevelData.TENSION_CHAR], ["u", "v"]]:
		var ra := _runs(rows, String(pair[0]))
		var rb := _runs(rows, String(pair[1]))
		for k in mini(ra.size(), rb.size()):
			var a: Vector2i = ra[k]
			var b: Vector2i = rb[k]
			out.append({"what": "%s↔%s" % [pair[0], pair[1]], "dx": maxi(absi(a.y - b.x), absi(b.y - a.x))})
	return out


## Найбільша відстань між пов'язаними частинами механізмів на карті (links), тайлів; 0 — пов'язаних немає.
static func max_link_dx(rows: PackedStringArray) -> int:
	var m := 0
	for l: Dictionary in links(rows):
		m = maxi(m, int(l.dx))
	return m


## Суцільні ряди символу ch у порядку читання: [Vector2i(перша x, остання x)].
static func _runs(rows: PackedStringArray, ch: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for line in rows:
		var x := 0
		while x < line.length():
			if line[x] != ch:
				x += 1
				continue
			var x0 := x
			while x < line.length() and line[x] == ch:
				x += 1
			out.append(Vector2i(x0, x - 1))
	return out


## Дзеркало карти по горизонталі (вихід ліворуч): логіка та сама, малюнок інший.
static func mirror_rows(rows: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for line in rows:
		var r := ""
		for i in range(line.length() - 1, -1, -1):
			r += line[i]
		out.append(r)
	return out


## Патерни плану в клітинках карти: плити — Vector2i, двері — колонка стіни; ящики — індекс у LevelData (порядок читання).
static func patterns_in_cells(p: Plan) -> Array:
	var rows := render(p)
	var crate_cells: Array[Vector2i] = []
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] == "O":
				crate_cells.append(Vector2i(x, y))
	var out: Array = []
	for pat: Dictionary in p.patterns:
		var q := pat.duplicate(true)
		if pat.has("door_col"):
			q.door_x = bay_x(p, int(pat.door_col)) - 1
		for key in ["plate", "heavy", "vcrate"]:
			if pat.has(key):
				var a: Array = pat[key]
				q[key] = _cell(p, int(a[0]), String(a[1]), int(a[2]))
		if pat.has("plates"):
			var cells: Array = []
			for a: Array in pat.plates:
				cells.append(_cell(p, int(a[0]), "M", int(a[1])))
			q.plates = cells
		if pat.has("crate"):
			var cr: Dictionary = p.crates[int(pat.crate)]
			var cc := _cell(p, int(cr.col), String(cr.tier), int(cr.off))
			q.crate = crate_cells.find(cc)
		if pat.has("col"):
			q.x = bay_x(p, int(pat.col))
		out.append(q)
	return out


static func mirror_patterns(pats: Array, w: int) -> Array:
	var out: Array = []
	for pat: Dictionary in pats:
		var q := pat.duplicate(true)
		if q.has("door_x"):
			q.door_x = w - 1 - int(q.door_x)
		for key in ["plate", "heavy", "vcrate"]:
			if q.has(key):
				var v: Vector2i = q[key]
				q[key] = Vector2i(w - 1 - v.x, v.y)
		if q.has("plates"):
			var cells: Array = []
			for v: Vector2i in q.plates:
				cells.append(Vector2i(w - 1 - v.x, v.y))
			q.plates = cells
		if q.has("x"):
			q.x = w - 1 - int(q.x) - (BAY_W - 1)
		out.append(q)
	# Індекс ящика (crate) у дзеркалі не перераховуємо: realized шукає за клітинками будь-який ящик
	return out


## Клітинка карти: tier «U» — рядок ніг на колосниках, «M» — на манежі, число — сам рядок (полиця, уступ).
static func _cell(p: Plan, col: int, tier: String, off: int) -> Vector2i:
	var y := U_FEET if tier == "U" else (M_FEET if tier == "M" else int(tier))
	return Vector2i(bay_x(p, col) + off, y)


## Граф залежностей словами: «вузол ← потрібні вузли», від цілі вглиб.
static func graph_text(p: Plan) -> PackedStringArray:
	var out := PackedStringArray()
	for i in p.nodes.size():
		var reqs := PackedStringArray()
		for e in p.edges:
			if e.x == i:
				reqs.append("n%d" % e.y)
		out.append("n%d %s%s" % [i, p.nodes[i].text, (" ← " + ", ".join(reqs)) if reqs.size() > 0 else ""])
	return out


static func _put(g: Array[String], x: int, y: int, ch: String) -> void:
	g[y] = g[y].substr(0, x) + ch + g[y].substr(x + 1)


static func _box(g: Array[String], x0: int, y0: int, x1: int, y1: int, ch: String) -> void:
	for y in range(y0, y1 + 1):
		g[y] = g[y].substr(0, x0) + ch.repeat(x1 - x0 + 1) + g[y].substr(x1 + 1)


# === Перевірка: розв'язок іде через патерни ====================================================

## Які патерни реалізовано в розв'язку s (консервативному, найкоротшому). Повертає {kinds, missing, detail}:
## kinds — різні види реалізованих патернів (+ role_swap, якщо L і H допомагають одне одному по черзі), missing — описи
## нереалізованих. Перевірки за станами шляху:
## - throw / rope: у розв'язку є кидок / хват каната;
## - crate_door / bridge / hold_above / and_lock: важкий перетинає стовпчик дверей, поки плити замка натиснуті саме тим, ким
##   задумано (ящик на важкій плиті; L на плиті згори чи за стіною);
## - shared_crate: той самий ящик стоїть на обох плитах (у різний час);
## - valve_drop: ящик з колосників опинився на манежі;
## - fetch_return: ящик з кишені пройшов її двері, а H побував у кишені й повернувся.
static func realized(s: PuzzleSolver, pats: Array) -> Dictionary:
	var m := s.model
	var path := s.path()
	var kinds := PackedStringArray()
	var missing := PackedStringArray()
	var helps: Array[String] = []   # хто кому допоміг, у порядку кроків розв'язку («H>L», «L>H»)
	var crate_cells := _crate_cells_along(m, path)
	for pat: Dictionary in pats:
		var ok := false
		match String(pat.kind):
			"throw":
				ok = _has_action(path, PuzzleModel.A_THROW)
			"rope":
				ok = _has_action(path, PuzzleModel.A_GRIP)
			"crate_door":
				ok = _cross_with(m, path, int(pat.door_x), [[pat.plate, "crate"]], helps, "")
			"bridge", "hold_above":
				ok = _cross_with(m, path, int(pat.door_x), [[pat.plate, "light"]], helps, "L>H")
			"and_lock":
				ok = _cross_with(m, path, int(pat.door_x), [[pat.plate, "light"], [pat.heavy, "crate"]], helps, "L>H")
			"pyramid":
				ok = (_has_action(path, PuzzleModel.A_PYRAMID) or _has_action(path, PuzzleModel.A_BUMP)) and \
						_cross_with(m, path, int(pat.door_x), [[pat.plate, "light"]], helps, "L>H")
			"ring":
				ok = _has_action(path, PuzzleModel.A_RING) and \
						_cross_with(m, path, int(pat.door_x), [[pat.plate, "light"]], helps, "L>H")
			"lift":
				ok = _lift_counterweight(m, path, int(pat.door_x))
				if ok:
					helps.append("L>H")
			"launch":
				ok = _launch_break(path) and _cross_with(m, path, int(pat.door_x), [[pat.plate, "light"]], helps, "L>H",
						B_FEET)

			"shared_crate":
				var cells: Array = pat.plates
				for ci in crate_cells.size():
					var seen := 0
					for v: Vector2i in cells:
						if (crate_cells[ci] as Array).has(v):
							seen += 1
					if seen == cells.size():
						ok = true
			"valve_drop":
				for ci in crate_cells.size():
					var trail: Array = crate_cells[ci]
					if trail.size() > 0 and (trail[0] as Vector2i).y <= U_FEET and (trail[-1] as Vector2i).y >= M_FEET:
						ok = true
			"loop":
				# Петля — властивість розкладки: вихід у кишені за замком, ключі праворуч; розв'язна кімната її реалізує
				ok = true
			"fetch_return":
				var dx := int(pat.door_x)
				for ci in crate_cells.size():
					var trail: Array = crate_cells[ci]
					if trail.size() > 0 and _side(trail[0].x, dx) != _side(trail[-1].x, dx):
						ok = true
		if ok:
			if not kinds.has(String(pat.kind)):
				kinds.append(String(pat.kind))
		else:
			missing.append(String(pat.kind))
	# Обмін ролями: кидок (H допомагає L) і після нього L тримає замок для H — чи навпаки
	var first_throw := -1
	for i in path.size():
		if PuzzleModel.act_kind(int(path[i][1])) == PuzzleModel.A_THROW:
			first_throw = i
			break
	if first_throw >= 0 and helps.has("L>H"):
		kinds.append("role_swap")
	return {"kinds": kinds, "missing": missing}


## Ліфт-противага в розв'язку: є стан, у якому легкий стоїть на ящику, що стоїть на платформі ліфта, і важкий тоді досягає
## дальнього боку стіни dx (прорізу на h4 і відсіку за ним).
static func _lift_counterweight(m: PuzzleModel, path: Array, dx: int) -> bool:
	for step: Array in path:
		var st: PackedInt32Array = step[0]
		var l := st[PuzzleModel.S_LIGHT]
		if l < 0 or st[PuzzleModel.S_HEAVY] < 0 or l + m.W >= m.N:
			continue
		var on_crate := false
		for i in range(PuzzleModel.S_CRATES, st.size()):
			if st[i] == l + m.W and m.lift_under(st, st[i]) >= 0:
				on_crate = true
		if not on_crate:
			continue
		var r := m.reach_of(st, PuzzleModel.HEAVY)
		for y in range(M_FEET - TIER_H + 1, M_FEET + 1):
			if dx + 1 < m.W and r.vis[y * m.W + dx + 1] == 1:
				return true
	return false


## Дошка з полицею в розв'язку: важкий ламає полицю, і цей крок підкидає легкого.
static func _launch_break(path: Array) -> bool:
	for i in range(1, path.size()):
		var a: int = path[i][1]
		if PuzzleModel.act_kind(a) != PuzzleModel.A_BREAK or PuzzleModel.act_actor(a) != PuzzleModel.HEAVY:
			continue
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		if st[PuzzleModel.S_LIGHT] != pre[PuzzleModel.S_LIGHT]:
			return true
	return false


static func _has_action(path: Array, kind: int) -> bool:
	for st: Array in path:
		if PuzzleModel.act_kind(int(st[1])) == kind:
			return true
	return false


## Клітинки кожного ящика вздовж шляху (без повторів поспіль): [[Vector2i, ...], ...].
static func _crate_cells_along(m: PuzzleModel, path: Array) -> Array:
	var st0: PackedInt32Array = path[0][0]
	var n := st0.size() - PuzzleModel.S_CRATES
	var out: Array = []
	for i in n:
		out.append([])
	for step: Array in path:
		var st: PackedInt32Array = step[0]
		for i in n:
			var c := st[PuzzleModel.S_CRATES + i]
			if c < 0:
				continue
			var v := Vector2i(m.cx[c], m.cy[c])
			var trail: Array = out[i]
			if trail.is_empty() or trail[-1] != v:
				trail.append(v)
	return out


## Чи є стан шляху (зокрема останній: вихід розв'язувач перевіряє досяжністю, без окремого кроку), у якому кожна клітинка з
## cells ([[Vector2i, хто], ...]) зайнята тим, ким задумано («crate» — якийсь ящик, «light» — легкий), і важкий досягає
## обох боків стовпчика дверей dx. Позиція героя в стані — представник його ділянки, тож перетин бачимо за досяжністю, а
## не за координатою. help — що дописати в helps, коли знайдено.
static func _cross_with(m: PuzzleModel, path: Array, dx: int, cells: Array, helps: Array[String], help: String,
		feet := M_FEET) -> bool:
	for step: Array in path:
		var st: PackedInt32Array = step[0]
		if st[PuzzleModel.S_HEAVY] < 0:
			continue
		var all := true
		for cw: Array in cells:
			if not _occupied_by(m, st, cw[0], String(cw[1])):
				all = false
		if not all:
			continue
		var r := m.reach_of(st, PuzzleModel.HEAVY)
		if _reaches_column(m, r.vis, dx - 1, feet) and _reaches_column(m, r.vis, dx + 1, feet):
			if help != "":
				helps.append(help)
			return true
	return false


## Чи досяжна якась клітинка стовпчика x біля підлоги (рядки від порога дверей до рядка ніг feet: манеж чи підвал).
static func _reaches_column(m: PuzzleModel, vis: PackedByteArray, x: int, feet := M_FEET) -> bool:
	if x < 0 or x >= m.W:
		return false
	for y in range(feet - 2, feet + 1):
		if vis[y * m.W + x] == 1:
			return true
	return false


static func _occupied_by(m: PuzzleModel, st: PackedInt32Array, v: Vector2i, who: String) -> bool:
	var c := v.y * m.W + v.x
	if who == "light":
		return st[PuzzleModel.S_LIGHT] == c
	for i in range(PuzzleModel.S_CRATES, st.size()):
		if st[i] == c:
			return true
	return false


static func _side(x: int, dx: int) -> int:
	return -1 if x < dx else 1


# === Дорогі фільтри ======================================================================

## Дозвільний пошук не коротший за консервативний, і кожен патерн потрібен (нокаути, дозвільно — навіть «шахрай» без
## нього не пройде): заборона кидка, прибрані ящики, замуровані двері кожного замка. Повертає "" чи причину.
static func verify_room(rows: PackedStringArray, s: PuzzleSolver, pats: Array) -> String:
	var perm := PuzzleModel.new(LevelData.parse(rows), PuzzleModel.MODE_PERMISSIVE, true, 0)
	if s.length > 0 and _run(perm, s.length - 1, PERM_LIMIT).status != PuzzleSolver.STATUS_NONE_WITHIN:
		return "perm"
	for k in knockouts(rows, pats):
		var r := _solve(k.rows, PuzzleModel.MODE_PERMISSIVE, int(k.ban), -1, PERM_LIMIT)
		if r.status != PuzzleSolver.STATUS_UNSOLVABLE:
			return "knock:%s:%s" % [k.what, r.status]
	return ""


## Нокаути патернів: [{what, rows, ban}] — без чого кімната має стати нерозв'язною.
static func knockouts(rows: PackedStringArray, pats: Array) -> Array:
	var out: Array = []
	var kinds := {}
	var doors: Array[int] = []
	for pat: Dictionary in pats:
		kinds[String(pat.kind)] = true
		if pat.has("letter") and not doors.has(int(pat.letter)):
			doors.append(int(pat.letter))
	# Ключова дія кожної цеглинки: без неї кімната нерозв'язна (порядок сталий)
	for kb: Array in [["throw", PuzzleModel.BAN_THROW], ["rope", PuzzleModel.BAN_GRIP],
			["pyramid", PuzzleModel.BAN_PYRAMID | PuzzleModel.BAN_BUMP], ["ring", PuzzleModel.BAN_RING]]:
		if kinds.has(String(kb[0])):
			out.append({"what": String(kb[0]), "rows": rows, "ban": int(kb[1])})
	# Ліфт: без ящика-противаги (лише його) кімната нерозв'язна; ящик, скинутий з колосників, — ще й без ходу ліфта
	# (ящик на v зі старту ліфт уже зрушив: заморожений угорі ліфт сам пустив би важкого, тож BAN_LIFT там не нокаут)
	for pat: Dictionary in pats:
		if String(pat.kind) == "lift":
			var v: Vector2i = pat.vcrate
			var no_cw := rows.duplicate()
			no_cw[v.y] = no_cw[v.y].substr(0, v.x) + "." + no_cw[v.y].substr(v.x + 1)
			out.append({"what": "lift_crate", "rows": no_cw, "ban": 0})
			if String(pat.src) == "drop":
				out.append({"what": "lift", "rows": rows, "ban": PuzzleModel.BAN_LIFT})
	# Дошка з полицею: без підкидання дошкою й з цілою (твердою) полицею кімната нерозв'язна
	if kinds.has("launch"):
		out.append({"what": "launch", "rows": rows, "ban": PuzzleModel.BAN_SEESAW})
		var sealed_shelf := PackedStringArray()
		for line in rows:
			sealed_shelf.append(line.replace(LevelData.FRAGILE_CHAR, "#"))
		out.append({"what": "shelf", "rows": sealed_shelf, "ban": 0})
	if "".join(rows).contains("O"):
		var no_crates := PackedStringArray()
		for line in rows:
			no_crates.append(line.replace("O", "."))
		out.append({"what": "crates", "rows": no_crates, "ban": 0})
	for l in doors:
		var sealed := PackedStringArray()
		for line in rows:
			sealed.append(line.replace(LevelData.DOOR_CHARS[l], "#"))
		out.append({"what": "door_" + LevelData.DOOR_CHARS[l], "rows": sealed, "ban": 0})
	return out


static func _solve(rows: PackedStringArray, mode: int, ban: int, bound: int, limit: int) -> PuzzleSolver:
	return _run(PuzzleModel.new(LevelData.parse(rows), mode, true, ban), bound, limit)


static func _run(m: PuzzleModel, bound: int, limit: int) -> PuzzleSolver:
	var s := PuzzleSolver.new(m)
	s.max_states = limit
	s.cost_bound = bound
	s.solve()
	return s


# === Підписи для звіту різноманіття ==========================================================

## Набір механізмів карти (за символами): однаковий спосіб рахувати для графових кімнат і кімнат з атомів.
static func mechanism_set(rows: PackedStringArray) -> PackedStringArray:
	var j := "".join(rows)
	var out := PackedStringArray()
	var marks := [["K", "throw"], ["u", "lift"], ["~", "rope"], ["=", "shelf"], ["S", "seesaw"], ["@", "ring"],
			["O", "crate"]]
	for mk: Array in marks:
		if j.contains(String(mk[0])):
			out.append(String(mk[1]))
	for ch in "efgh":
		if j.contains(ch):
			out.append("heavy_plate")
			break
	for ch in "abcd":
		if j.contains(ch):
			out.append("plate")
			break
	return out


## Підпис розв'язку: значущі кроки (ціна > 0) словами «дія.хто» — однаковий для графових кімнат і кімнат з атомів.
static func solution_signature(s: PuzzleSolver) -> String:
	var out := PackedStringArray()
	for step: Array in s.path():
		var a: int = step[1]
		if a == 0 or int(step[2]) == 0:
			continue
		out.append("%s.%s" % [PuzzleModel.A_NAMES[PuzzleModel.act_kind(a)], ["H", "L"][PuzzleModel.act_actor(a)]])
	return " ".join(out)


## Повернення назад у розв'язку: скільки разів значущі кроки змінюють напрям руху вздовж кімнати (крок по x між сусідніми
## значущими кроками щонайменше REVERSAL_DX). У коридорі з атомів дії йдуть зліва направо, тож повернень майже немає.
static func reversals(s: PuzzleSolver) -> int:
	var m := s.model
	var xs: Array[int] = []
	for step: Array in s.path():
		var a: int = step[1]
		if a == 0 or int(step[2]) == 0:
			continue
		var d := PuzzleModel.act_dest(a)
		if d >= 0:
			xs.append(m.cx[d])
	var n := 0
	var dir := 0
	var last := xs[0] if xs.size() > 0 else 0
	for x in xs:
		if absi(x - last) < REVERSAL_DX:
			continue
		var nd := 1 if x > last else -1
		if dir != 0 and nd != dir:
			n += 1
		dir = nd
		last = x
	return n


## Каркас карти: лише тверде й порожнє (предмети, плити, зони стерто) — підпис розкладки для звіту різноманіття.
static func skeleton(rows: PackedStringArray) -> String:
	var out := PackedStringArray()
	for line in rows:
		var r := ""
		for ch in line:
			r += "#" if ch == "#" else ("D" if "ABCD".contains(ch) else ("~" if ch == "~" else "."))
		out.append(r)
	return "\n".join(out).md5_text()
