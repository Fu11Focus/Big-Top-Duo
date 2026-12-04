class_name GenAtoms
extends RefCounted
## Бібліотека атомів генератора P5 на механіках v2 (docs/design/generator-p5.md, розділи «Атоми v2» й ітерація 2).
##
## Атом — перевірений шматок кімнати з одним «ага»: карта (символи LevelData), два порти (вхід ліворуч, вихід праворуч),
## ключові дії (заборона BAN_* робить атом нерозв'язним), вимоги до предметів і бюджет обмежень моделі (літери дверей,
## ворота). Обидва герої входять портом ліворуч і мусять разом вийти портом праворуч.
##
## Шов між частинами стандартний (join): стовпчик тайлів від стелі до підлоги з отвором заввишки 2 на рядку порту. Рядок
## порту — рядок, де стоять ноги героя; під ним тверда підлога. Сусідні частини вирівнюються по вертикалі так, щоб вихід
## попередньої і вхід наступної були на одному рядку; решту доповнює тверде. Тож на стиках немає ні спільних уступів, ні
## стрибків через шов: між атомами — лише прохід по підлозі.
##
## Літери: кожен атом користується лише літерою a (плита a, важка плита e, двері A). Композитор перейменовує літери
## (relabel), бо літер чотири (a–d), тож атомів із дверима в кімнаті щонайбільше чотири.
##
## Детермінізм: чисті функції від параметрів; невказані параметри обирає переданий RandomNumberGenerator (лише через
## randi_range, порядок варіантів — масиви). Глобального RNG, вузлів і Dictionary-ітерації, що впливає на результат, немає.

## Версія бібліотеки: міняти, коли змінюється геометрія атома (іде у вивід генератора разом із seed).
const VERSION := 2

## Види атомів у сталому порядку (за ним композитор і тести перебирають).
const KINDS: Array[String] = ["rope", "lift", "shelf", "heavy_plate", "throw", "pyramid", "ring"]

## Глибина прірви під канатом і кільцем, тайлів: з її дна піраміда (4.6, дозвільно 5) не дістає верху.
const PIT_DEPTH := 6

## Висота вежі в атомі «піраміда», тайлів: легкий сам 3.4 не бере, з голови важкого (4.6) — так.
const PYRAMID_TOWER_H := 4
## Висота вежі в атомі «кидок», тайлів: піраміда й удар пузом з голови (до 5 дозвільно) не беруть, кидок (7–8) — так.
const THROW_TOWER_H := 7
## Висота вежі в атомі «кільце», тайлів: легкий з приступки h 1 стрибком бере 4, батогом до кільця в стрибку — 5.
const RING_TOWER_H := 5
## Ширина платформи-пасажира u, тайлів: хто ступив на неї без достатньої противаги, не встигне перебігти, поки вона
## осідає (як у «Ліфті для силача»; з шириною 3 дозвільний пошук перебігав).
const LIFT_U_WIDTH := 6
## Падіння важкого крізь крихку полицю на піднятий край дошки, тайлів: підкидає легкого на ≈8.5 (як у «Проваллі»).
const SHELF_FALL := 5


## Атом: карта й опис для композитора.
class Atom:
	extends RefCounted
	## Вид (з KINDS) і параметри, з якими зібрано.
	var kind := ""
	var params := {}
	## Карта атома без зовнішніх стін ліворуч і праворуч (їх дає шов чи майданчик), символи LevelData.
	var rows := PackedStringArray()
	## Рядки портів: вхід — у колонці 0, вихід — в останній колонці; герой стоїть ногами в цьому рядку.
	var in_y := 0
	var out_y := 0
	## Ключові дії: кожна маска BAN_* сама робить атом нерозв'язним (оголошене «ага» необхідне).
	var key_bans: Array[int] = []
	## «Ага» атома словами (для звітів і документації, не для гравця).
	var aha := ""
	## Ящики: скільки лежить у самому атомі; скільки атом чекає через вхідний порт (композитор приносить з попередніх
	## частин — так ящик отримує дві ролі); яку роль ящик тут грає.
	var crates_own := 0
	var crates_in := 0
	var crate_role := ""
	## Чужий ящик ламає задум (напр., ящик ламає полицю замість важкого чи підміняє противагу): композитор не має
	## пускати сюди зайвих ящиків.
	var crate_free := false
	## Ящик з входу проходить атом до виходу, не ламаючи задуму (перевірено розв'язувачем: мінікімната з ящиком, що йде
	## крізь атом на важку плиту, — ключові дії необхідні, дозвільно не коротше; tests/test_gen_atoms.gd). Так композитор
	## дає ящику другу роль (вантаж крізь двері атома, потім плита чи противага далі).
	var crate_pass := false
	## Клітинка для зірки (координати атома; (-1, -1) — немає): на ланцюжку, куди герой потрапляє лише після «ага» атома
	## (верх вежі, дальній край прірви, уступ), тож зірка — не окрема вежа, а частина задуму.
	var star_spot := Vector2i(-1, -1)
	## Механізми з порогом ваги, що працюють у розв'язку (метрика P): «rope», «shelf», «heavy_plate», «lift».
	var mechs: Array[String] = []
	## Скільки воріт моделі займає атом (PuzzleCore.MAX_GATES = 31 на кімнату): двері — 1 за стовпчик, полиця — 1,
	## ліфт — 10 (2 платформи × 5 рядків ходу).
	var gates := 0

	func width() -> int:
		return rows[0].length() if rows.size() > 0 else 0

	func height() -> int:
		return rows.size()


## Варіанти параметрів виду: масив словників у сталому порядку (тести перебирають усі, генератор обирає з них).
static func variants(kind: String) -> Array[Dictionary]:
	match kind:
		"rope":
			return [{"len": 10}, {"len": 12}]
		"lift":
			return [{"rider": "light"}, {"rider": "heavy", "crate": "own"}, {"rider": "heavy", "crate": "in"}]
		"shelf":
			return [{"ledge": 7}, {"ledge": 8}]
		"heavy_plate":
			return [{"dist": 3, "crate": "own"}, {"dist": 3, "crate": "in"}, {"dist": 5, "crate": "own"},
					{"dist": 5, "crate": "in"}]
		"throw":
			return [{"gap": 2}, {"gap": 4}]
		"pyramid":
			return [{"approach": 3}, {"approach": 5}]
		"ring":
			return [{"space": 1}, {"space": 3}]
	return []


## Збирає атом. Невказані параметри бере з випадкового варіанта (rng із seed; без rng — перший варіант).
static func make(kind: String, rng: RandomNumberGenerator = null, params := {}) -> Atom:
	var vs := variants(kind)
	assert(vs.size() > 0, "GenAtoms: невідомий вид атома %s" % kind)
	var base: Dictionary = vs[0] if rng == null else vs[rng.randi_range(0, vs.size() - 1)]
	var p := base.duplicate()
	for k: String in params.keys():
		p[k] = params[k]
	var a := Atom.new()
	a.kind = kind
	a.params = p
	match kind:
		"rope":
			_rope(a, int(p.len))
		"lift":
			_lift(a, String(p.rider), String(p.get("crate", "")))
		"shelf":
			_shelf(a, int(p.ledge))
		"heavy_plate":
			_heavy_plate(a, int(p.dist), String(p.crate))
		"throw":
			_throw(a, int(p.gap))
		"pyramid":
			_pyramid(a, int(p.approach))
		"ring":
			_ring(a, int(p.space))
	return a


# === Атоми ========================================================================

## Канат через прірву. Легкий сходить на канат (на 1 нижче за ближній край) і йде ним у коридорі заввишки 1, поки важкий
## тримає X у зоні T на ближньому краї. Стрибнути в коридорі нікуди, а вхід у коридор нижчий за край, тож удар пузом із
## краю впирається в стіну. Канат довший за ривок (8). На тому боці легкий стає на плиту a, двері A на дні прірви
## випускають важкого до сходів. Важкий падає в прірву крізь початок каната. Сходинок назад немає: опора на рівні каната
## під коридором дала б удар пузом крізь коридор (канат для польоту — повітря), тож важкий, що впав зарано, — глухий
## кут (видимий: легкий лишився нагорі, канат ніхто не тримає).
static func _rope(a: Atom, rope_len: int) -> void:
	var xf := 3 + rope_len          # перша колонка дальнього боку
	var w := xf + 8
	var fy := 3                     # рядок ніг на канаті й дальньому краї
	var bottom := fy + PIT_DEPTH    # рядок ніг на дні прірви
	var g := _grid(w, bottom + 2)
	_box(g, 0, 1, 2, 2, ".")        # ближній край заввишки 2
	_put(g, 1, 2, "T")
	_put(g, 2, 2, "T")
	_box(g, 3, 1, 3, fy, ".")       # стовпчик над початком каната: звідси легкий сходить на канат, важкий падає
	_box(g, 3, fy + 1, xf - 1, fy + 1, "~")
	_box(g, 4, fy, xf - 1, fy, ".") # коридор заввишки 1 над канатом
	_box(g, 3, fy + 2, xf - 1, bottom, ".")
	_pit_far(g, xf, fy, bottom)
	a.rows = _rows(g)
	a.in_y = 2
	a.out_y = fy
	a.key_bans = [PuzzleModel.BAN_GRIP]
	a.aha = "канат «для легкого», а натягує його важкий; легкий іде, поки важкий тримає"
	a.crate_free = true
	a.star_spot = Vector2i(xf + 1, fy)
	a.mechs = ["rope"]
	a.gates = 1


## Ліфт-противага: противага v — колодязь у підлозі (урівень з нею в рівновазі, униз на 2, тож хто там сам, вибирається),
## пасажир u — завширшки 6 (хто ступив на неї без противаги, не встигне перебігти, поки вона осідає), урівень з підлогою.
##
## rider = "light": легкий їде вгору, лише коли на противазі важкий (2 > 1), і з верху u (h 2) бере вежу h 5; за вежею тисне
## плиту a, і двері A (у стіні перед ліфтом і у вежі) пускають важкого. До ліфта легкий потрапляє щілиною заввишки 1 над
## дверима: важкий не може стати на u, доки двері зачинені, тож піраміда з платформи (дозвільно з рівноваги вона дістала б
## вежу) неможлива.
## rider = "heavy": вежа h 4 (важкий і з ящика бере лише 3). Підняти важкого може лише легкий разом з ящиком на противазі
## (3 > 2), ящик сам — лише рівновага. Легкий потім сам: ящик тримає порожню u угорі, з неї вежа на 2. crate = "own" —
## ящик лежить в атомі, "in" — приходить через вхід.
static func _lift(a: Atom, rider: String, crate: String) -> void:
	var heavy := rider == "heavy"
	var w := (5 if heavy else 6) + LIFT_U_WIDTH + 5
	var h := 14
	var gy := 9                         # рядок ніг на головній підлозі
	var g := _grid(w, h)
	_box(g, 0, 1, w - 1, gy, ".")
	_put(g, 2, gy + 1, "v")
	_put(g, 3, gy + 1, "v")
	_box(g, 2, gy + 2, 3, gy + 3, ".")
	var ux := 5 if heavy else 6         # перша колонка u
	var tx := ux + LIFT_U_WIDTH         # вежа
	for x in range(ux, tx):
		_put(g, x, gy + 1, "u")
	_box(g, ux, gy + 2, tx - 1, gy + 3, ".")
	var top := gy - (4 if heavy else 5)   # рядок ніг на вежі
	if heavy:
		_box(g, tx, top + 1, tx, gy, "#")
		if crate == "own":
			_put(g, 1, gy, "O")
	else:
		_box(g, tx, top + 1, tx, gy - 2, "#")
		_box(g, tx, gy - 1, tx, gy, "A")
		# Стіна перед ліфтом: двері A біля підлоги, над ними щілина заввишки 1 для легкого
		_box(g, 5, 1, 5, gy - 3, "#")
		_box(g, 5, gy - 1, 5, gy, "A")
		_put(g, tx + 2, gy, "a")
	a.rows = _rows(g)
	a.in_y = gy
	a.out_y = gy
	a.mechs = ["lift"]
	a.gates = 10 if heavy else 12
	a.crate_free = heavy
	# Ліфт ящик не пропускає: ящик на платформі сам рушає ліфт і осідає в шахту (Sim, generator-p5.md, ітерація 4;
	# PuzzleModel._succ_push). До ітерації 4 ліфт для легкого був транзитним — так модель помилково везла ящик крізь v і u.
	a.crate_pass = false
	a.star_spot = Vector2i(tx, top)
	if heavy:
		a.key_bans = [PuzzleModel.BAN_LIFT, PuzzleModel.BAN_PUSH]
		a.aha = "ящик сам на противазі — лише рівновага; важкого піднімає легкий, ставши на ящик (1 + 2 > 2)"
		a.crates_own = 1 if crate == "own" else 0
		a.crates_in = 0 if crate == "own" else 1
		a.crate_role = "counterweight"
	else:
		a.key_bans = [PuzzleModel.BAN_LIFT]
		a.aha = "легкий їде вгору, коли на противагу стає важкий; сам легкий ліфт не зрушить"


## Крихка полиця над дошкою. Легкий лазом заввишки 1 падає шахтою на правий край дошки (той осідає, лівий піднімається).
## Важкий навмисно ламає полицю над лівим краєм і падає на 5 — легкого підкидає шахтою на уступ h ledge, звідти він
## спускається до плити a, і двері A випускають важкого з камери.
static func _shelf(a: Atom, ledge: int) -> void:
	var w := 13
	var gy := 10                          # рядок дошки (ноги на нижньому краї)
	var up := gy - SHELF_FALL - 1         # рядок ніг у верхній кімнаті (піднятий край — на 1 вище за нижній)
	var lg := gy - ledge                  # рядок ніг на уступі
	var h := gy + 2
	var g := _grid(w, h)
	_box(g, 0, up - 1, 5, up, ".")        # верхня кімната заввишки 2
	_put(g, 6, up, ".")                   # лаз заввишки 1 у шахту
	_box(g, 4, up + 1, 5, up + 1, "=")    # полиця над лівим краєм дошки
	_box(g, 4, up + 2, 8, gy, ".")        # камера
	_box(g, 7, 1, 8, gy, ".")             # шахта над правим краєм
	_box(g, 9, 1, w - 1, lg, ".")         # над уступом і зоною виходу
	_box(g, 10, lg + 1, w - 1, gy, ".")
	for x in range(4, 9):
		_put(g, x, gy, "S")
	_box(g, 9, gy - 1, 9, gy, "A")
	_put(g, 11, gy, "a")
	a.rows = _rows(g)
	a.in_y = up
	a.out_y = gy
	a.key_bans = [PuzzleModel.BAN_BREAK, PuzzleModel.BAN_SEESAW]
	a.aha = "тріщини лякають, але провалитися мусить саме важкий: його падіння підкидає легкого"
	a.crate_free = true
	a.star_spot = Vector2i(9, lg)
	a.mechs = ["shelf"]
	a.gates = 2


## Важка плита й двері. Двері A тримає лише важка плита e: легкий сам не тисне, а хто стоїть на плиті, той не пройде (двері
## тримає лише плита, у прорізі виштовхують). Тож на плиту — ящик. dist — від ящика (чи входу) до плити.
## Двері стоять за сходинкою h 1 одразу за плитою: ящик з плити далі не заштовхнути, тож крізь двері він не проходить.
## Без сходинки важкий, ставши на плиту, штовхав ящик у проріз, і двері, зачиняючись за ним, викидали ящик на дальній бік
## (ближній зайнятий важким; перевірено в Sim, tests/test_gen_atoms.gd) — ящик діставав другу роль одним поштовхом.
## Правило дизайну: ящик не має діставати до прорізу дверей, біля яких на їхній плиті може стати той, хто штовхає.
## Варіант «плита в лазі, ящик дотискає легкий» відкинуто: дозвільно легкий штовхає ящик скільки завгодно (повільно, але
## можна), і внесок важкого стає необов'язковим.
static func _heavy_plate(a: Atom, dist: int, crate: String) -> void:
	var px := 2 + dist              # плита
	var dx := px + 2                # двері (між ними сходинка h 1)
	var gy := 4                     # рядок ніг біля плити
	var g := _grid(dx + 3, gy + 2)
	_box(g, 0, 1, dx - 1, gy, ".")
	_put(g, px + 1, gy, "#")        # сходинка
	_box(g, dx, gy - 2, dx, gy - 1, "A")
	_box(g, dx + 1, 1, dx + 2, gy - 1, ".")
	_put(g, px, gy, "e")
	if crate == "own":
		_put(g, 2, gy, "O")
	a.in_y = gy
	a.out_y = gy - 1
	a.rows = _rows(g)
	a.key_bans = [PuzzleModel.BAN_PUSH]
	a.aha = "легкий важку плиту не тисне, а хто на плиті, той не пройде: тисне ящик"
	a.crates_own = 1 if crate == "own" else 0
	a.crates_in = 0 if crate == "own" else 1
	a.crate_role = "plate"
	a.mechs = ["heavy_plate"]
	a.gates = 1


## Вікно кидка. Вежа h 7 за gap клітинок від зони K: туди лише кидок важкого. Легкий за вежею тисне плиту a, двері A
## біля підлоги пускають важкого.
static func _throw(a: Atom, gap: int) -> void:
	var gy := 10
	var tx := 5 + gap
	var w := tx + 6
	var g := _grid(w, gy + 2)
	_box(g, 0, 1, w - 1, gy, ".")
	for x in range(2, 5):
		_put(g, x, gy, "K")
	_tower(g, tx, gy, THROW_TOWER_H)
	_put(g, tx + 4, gy, "a")
	a.rows = _rows(g)
	a.in_y = gy
	a.out_y = gy
	a.key_bans = [PuzzleModel.BAN_THROW]
	a.aha = "вежу h 7 не взяти ні пірамідою, ні ударом пузом — лише кидком із зони"
	a.crate_pass = true
	a.star_spot = Vector2i(tx + 1, gy - THROW_TOWER_H)
	a.gates = 1


## Уступ для піраміди. Вежа h 4: легкий сам 3.4 не бере, з голови важкого бере. Ящик дав би те саме (4.4), тому атом
## без ящиків. Легкий за вежею тисне плиту a, двері A пускають важкого.
static func _pyramid(a: Atom, approach: int) -> void:
	var gy := 7
	var tx := approach
	var w := tx + 6
	var g := _grid(w, gy + 2)
	_box(g, 0, 1, w - 1, gy, ".")
	_tower(g, tx, gy, PYRAMID_TOWER_H)
	_put(g, tx + 4, gy, "a")
	a.rows = _rows(g)
	a.in_y = gy
	a.out_y = gy
	a.key_bans = [PuzzleModel.BAN_PYRAMID | PuzzleModel.BAN_BUMP]
	a.aha = "уступ на 4: легкий сам не дістає, з голови важкого — так (піраміда; дозвільно й удар пузом з голови)"
	a.crate_free = true
	a.star_spot = Vector2i(tx + 1, gy - PYRAMID_TOWER_H)
	a.gates = 1


## Кільце: висота лише для легкого. Вежа h 5 у ділянці лише для легкого: вона на 2 нижче за вхід, туди веде щілина
## заввишки 1 над дверима A. Піраміди тут немає (важкий не зайде, доки двері зачинені), а сам легкий стрибком бере 3, з
## приступки h 1 — 4. Кільце над краєм вежі: батогом у стрибку з приступки легкий підтягується під нього й з кермуванням
## стає на вежу. За вежею — плита a, обидві двері A пускають важкого. space — скільки клітинок між стіною й приступкою.
## Ділянка нижча за вхід: так зібрано, поки модель (PuzzleModel._can_mount) не бачила зачинених дверей між важким і
## головою легкого й дозвільно «саджала» важкого легкому на голову крізь двері. Баг виправлено (фікстура
## MOUNT_THROUGH_DOOR у tests/solver_fixtures.gd — колишній варіант урівень), геометрію лишено: вона перевірена.
static func _ring(a: Atom, space: int) -> void:
	var gy := 7                     # рядок ніг біля входу
	var ry := gy + 2                # рядок ніг у ділянці легкого
	var sx := 4 + space             # приступка h 1
	var tx := sx + 2                # вежа
	var w := tx + 4
	var g := _grid(w, ry + 2)
	_box(g, 0, 1, 2, gy, ".")
	_box(g, 3, gy - 2, 3, gy - 2, ".")   # щілина
	_box(g, 3, gy - 1, 3, gy, "A")
	_box(g, 4, 1, w - 1, ry, ".")
	_put(g, sx, ry, "#")
	_put(g, tx - 1, ry - RING_TOWER_H - 2, "@")   # висить на рядок вище за вежу, падає на неї з кермуванням
	_box(g, tx, ry - RING_TOWER_H + 1, tx, ry - 2, "#")
	_box(g, tx, ry - 1, tx, ry, "A")
	_put(g, tx + 2, ry, "a")
	a.rows = _rows(g)
	a.in_y = gy
	a.out_y = ry
	a.key_bans = [PuzzleModel.BAN_RING]
	a.aha = "вежу h 5 легкий бере лише батогом до кільця в стрибку; важкий сюди не зайде, піраміди немає"
	a.crate_free = true
	a.star_spot = Vector2i(tx, ry - RING_TOWER_H)
	a.gates = 2


# === Спільні шматки ===============================================================

## Вежа заввишки th у колонках tx..tx+2 з підлоги рядка gy: двері A біля підлоги в колонці tx, прохід під вежею, праворуч
## — зона виходу.
static func _tower(g: Array[String], tx: int, gy: int, th: int) -> void:
	_box(g, tx, gy - th + 1, tx + 2, gy - 2, "#")
	_box(g, tx, gy - 1, tx, gy, "A")


## Дальній бік прірви (колонки xf..xf+7): край на рядку ніг fy з плитою a, під ним двері A на дні прірви (рядок ніг
## bottom = fy + PIT_DEPTH), прохід і сходи по 2 від дна до виходу на рядку fy в останній колонці.
static func _pit_far(g: Array[String], xf: int, fy: int, bottom: int) -> void:
	assert(bottom - fy == PIT_DEPTH, "GenAtoms: сходи розраховано на глибину PIT_DEPTH")
	var xs := xf + 4
	_box(g, xf, fy, xf + 3, fy, ".")
	_box(g, xf + 1, fy - 1, xf + 3, fy - 1, ".")
	_put(g, xf + 2, fy, "a")
	_box(g, xf, bottom - 1, xf, bottom, "A")
	_box(g, xf + 1, bottom - 1, xf + 3, bottom, ".")
	_box(g, xs, fy - 1, xs, bottom, ".")
	_box(g, xs + 1, fy - 1, xs + 1, bottom - 2, ".")
	_box(g, xs + 2, fy - 1, xs + 2, bottom - 4, ".")
	_box(g, xs + 3, fy - 1, xs + 3, fy, ".")


# === Шов, майданчики, перейменування літер ===========================================

## Склеює частини зліва направо стандартним швом (див. опис класу). parts — масив Atom (або будь-що з rows, in_y, out_y).
## Повертає карту без зовнішніх стін ліворуч і праворуч — їх дають майданчики старту й виходу.
static func join(parts: Array) -> PackedStringArray:
	var offs := PackedInt32Array()
	var off := 0
	for i in parts.size():
		if i > 0:
			off += int(parts[i - 1].out_y) - int(parts[i].in_y)
		offs.append(off)
	var lo := 0
	var hi := 0
	for i in parts.size():
		lo = mini(lo, offs[i])
		hi = maxi(hi, offs[i] + (parts[i].rows as PackedStringArray).size())
	var h := hi - lo
	var out: Array[String] = []
	out.resize(h)
	out.fill("")
	for i in parts.size():
		var r: PackedStringArray = parts[i].rows
		var w: int = r[0].length()
		if i > 0:
			var sy := offs[i - 1] - lo + int(parts[i - 1].out_y)
			for y in h:
				out[y] += "." if (y == sy or y == sy - 1) else "#"
		for y in h:
			var ly := y - (offs[i] - lo)
			out[y] += r[ly] if ly >= 0 and ly < r.size() else "#".repeat(w)
	return PackedStringArray(out)


## Майданчик старту: зовнішня стіна, обидва герої, за потреби ящики попереду (важкий штовхає їх у вхідний порт).
static func start_pad(crates := 0) -> Atom:
	var a := Atom.new()
	a.kind = "start"
	var floor_row := "#21." + "O.".repeat(crates)
	var w := floor_row.length()
	a.rows = PackedStringArray(["#".repeat(w), "#" + ".".repeat(w - 1), floor_row, "#".repeat(w)])
	a.in_y = 2
	a.out_y = 2
	a.crates_own = crates
	return a


## Майданчик виходу: зірка (star = false — без неї: зірку ставить композитор в атомі), вихід 2 × 2, зовнішня стіна.
static func exit_pad(star := true) -> Atom:
	var a := Atom.new()
	a.kind = "exit"
	a.rows = PackedStringArray(["#####", "..EE#", (".*EE#" if star else "..EE#"), "#####"])
	a.in_y = 2
	a.out_y = 2
	return a


## Мінікімната для перевірки атома: старт (з ящиком, якщо атом чекає його через вхід) + атом + вихід.
static func mini_room(a: Atom) -> PackedStringArray:
	return join([start_pad(a.crates_in), a, exit_pad()])


## Карта атома з зіркою в star_spot (атом без місця для зірки — без змін).
static func with_star(a: Atom) -> PackedStringArray:
	var out := a.rows.duplicate()
	if a.star_spot.x >= 0:
		var line: String = out[a.star_spot.y]
		out[a.star_spot.y] = line.substr(0, a.star_spot.x) + "*" + line.substr(a.star_spot.x + 1)
	return out


## Перейменовує літеру a атома на літеру з індексом letter (0 — a, 1 — b…): плита, важка плита й двері.
static func relabel(rows: PackedStringArray, letter: int) -> PackedStringArray:
	var out := PackedStringArray()
	for line in rows:
		out.append(line.replace("a", LevelData.PLATE_CHARS[letter]).replace("e", LevelData.HEAVY_PLATE_CHARS[letter]) \
				.replace("A", LevelData.DOOR_CHARS[letter]))
	return out


# === Сітка ==========================================================================

static func _grid(w: int, h: int) -> Array[String]:
	var g: Array[String] = []
	for y in h:
		g.append("#".repeat(w))
	return g


static func _put(g: Array[String], x: int, y: int, ch: String) -> void:
	g[y] = g[y].substr(0, x) + ch + g[y].substr(x + 1)


## Заповнює прямокутник (включно з краями) символом ch.
static func _box(g: Array[String], x0: int, y0: int, x1: int, y1: int, ch: String) -> void:
	for y in range(y0, y1 + 1):
		g[y] = g[y].substr(0, x0) + ch.repeat(x1 - x0 + 1) + g[y].substr(x1 + 1)


static func _rows(g: Array[String]) -> PackedStringArray:
	return PackedStringArray(g)
