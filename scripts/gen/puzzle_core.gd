class_name PuzzleCore
extends RefCounted
## Ядро абстрактної моделі кімнати для розв'язувача P5 (docs/design/generator-p5.md, docs/design/solver-v2-plan.md).
##
## Не симуляція: герої й предмети стоять у клітинках, рух — стрибки «вгору, вбік, униз» за таблицею досяжності
## (ReachTable), дії — значущі кроки. Механіки — v2 (ADR-0010): двері тримає лише плита з порогом ваги.
##
## Ланцюжок класів (кожен файл — своя частина, щоб механіки v2 можна було робити паралельно):
## PuzzleCore (цей файл: сітка, ворота, траєкторії, досяжність, осідання) → PuzzleMech (полиця, канат, кільця) →
## PuzzleLift (ліфт-противага) → PuzzleRelax (послаблення для евристики A*) → PuzzleModel (дії, ціль, збирання).
##
## Ворота (gate) — клітинки, тверді, поки біт воріт зачинено: двері (індекси 0…n_doors−1), далі крихкі полиці й рядки
## ліфта (додають PuzzleMech і PuzzleLift через _add_gate). Маска відчинених воріт (open) — у траєкторіях, падіннях,
## досяжності й послабленні; звідки береться біт, кожен вид воріт вирішує сам (_doors_open, _mech_open, _lift_open).
##
## Стан — PackedInt32Array (індекси S_*): клітинки героїв, маски зафіксованих плит, зібраних зірок, розірваних афіш,
## нахилу дошок, зламаних полиць, положення ліфтів, натягу канатів, клітинки ящиків.
## Детермінізм: порядок задають лише масиви; Dictionary — тільки кеші й «бачили стан», без ітерації.
##
## Два режими: консервативний (уступи з EXPECT, задумані дії) і дозвільний (+0.2 тайла, ривок, відомі класи обходів:
## важкий з голови легкого, виштовхування з прорізу на будь-який бік).

const MODE_CONSERVATIVE := 0
const MODE_PERMISSIVE := 1

const HEAVY := 0
const LIGHT := 1

const OUT := -2   # за низом карти
const NONE := -3

## Індекси стану.
const S_HEAVY := 0
const S_LIGHT := 1
const S_LATCH := 2
const S_STARS := 3
const S_TORN := 4
const S_TILT := 5
## Маска зламаних крихких полиць (PuzzleMech).
const S_BROKEN := 6
## Положення ліфтів (PuzzleLift): по 3 біти на ліфт.
const S_LIFT := 7
## Маска канатів, які зараз тримає важкий (PuzzleMech).
const S_ROPE := 8
const S_CRATES := 9
## Початок «світу» стану: усе, крім клітинок героїв (ключі кешів наступників).
const S_WORLD := S_LATCH

## Види дій (у коді дії). 11–15 зарезервовано під механіки v2, щоб PuzzleMech і PuzzleLift не ділили номери.
const A_MOVE := 1
const A_STAR := 2
const A_PUSH := 3
const A_PYRAMID := 4
const A_HEAVY_ON_LIGHT := 5
const A_THROW := 6
const A_BUMP := 7
const A_DROP_LAUNCH := 8
const A_ROCK := 9
const A_TELEPORT := 10
const A_RING := 11      # легкий батогом до кільця (PuzzleMech)
const A_BREAK := 12     # важкий чи ящик ламає крихку полицю (PuzzleMech)
const A_GRIP := 13      # важкий береться за канат у зоні T (PuzzleMech)
const A_RELEASE := 14   # важкий відпускає канат (PuzzleMech)
const A_LIFT := 15      # окремий хід ліфта, якщо знадобиться поза осіданням (PuzzleLift)
const A_NAMES := ["", "move", "star", "push", "pyramid", "heavy_on_light", "throw", "bump", "drop_launch", "rock",
		"teleport", "ring", "break", "grip", "release", "lift"]

## Заборони (маска) — для перевірки «без цього кроку не розв'язується».
const BAN_THROW := 1
const BAN_SEESAW := 2          # будь-яке підкидання дошкою
const BAN_CRATE_LAUNCH := 4    # підкидання предметом, що впав на дошку
const BAN_PUSH := 8
const BAN_PYRAMID := 16
const BAN_BUMP := 32
const BAN_TELEPORT := 64
const BAN_ROCK := 128
const BAN_RING := 256          # батіг до кільця (PuzzleMech)
const BAN_BREAK := 512         # зламати полицю (PuzzleMech)
const BAN_GRIP := 1024         # натягнути канат (PuzzleMech)
const BAN_LIFT := 2048         # будь-який хід ліфта (PuzzleLift)

## Прапорці дії: що сталося під час кроку (для метрик). 12 біт (act).
const F_LATCH := 1
const F_HATCH := 2       # предмет провалився у відчинені двері-люк
const F_LAUNCH := 4      # предмет упав на дошку й підкинув героя
const F_PRECISION := 8
const F_TIGHT := 16
const F_SYNC := 32       # обидва герої в одному вікні
const F_OUT := 64        # предмет випав за низ карти й повернувся
const F_EJECT := 128     # двері, зачиняючись, виштовхнули когось із прорізу
const F_BREAK := 256     # зламалася крихка полиця (PuzzleMech)
const F_LIFT := 512      # ліфт зрушив (PuzzleLift)

## Види траєкторій.
const K_HEAVY := 0
const K_LIGHT := 1
const K_PYRAMID := 2
const K_HEAVY_ON_LIGHT := 3
const K_THROW := 4
const K_BUMP_GROUND := 5
const K_BUMP_HEAD := 6
const K_LAUNCH := 7

## Види воріт.
const GATE_DOOR := 0
const GATE_SHELF := 1
const GATE_LIFT := 2
## Клітинка воріт у base (як тайл дверей LevelData): тверда, поки біт воріт зачинено.
const B_GATE := LevelData.DOOR
## Найбільше воріт: маска відчинених — у PackedInt32Array ключів кешів (31 біт).
const MAX_GATES := 31

## Ваги тіл для плит, полиць і ліфта, як у Sim: важкий 2, легкий 1, ящик 2 (Sim.CRATE_WEIGHT; звіряє тест).
const WEIGHT_HEAVY := 2
const WEIGHT_LIGHT := 1
const WEIGHT_CRATE := 2
## Поріг ваги звичайної (a–d) і важкої (e–h) плити, як Sim.PLATE_WEIGHT і Sim.HEAVY_PLATE_WEIGHT (звіряє тест).
const PLATE_NEED := 1
const HEAVY_PLATE_NEED := 2

## Легкий штовхає ящик повільно (0.33 тайла/с): у консервативному режимі — не далі за стільки клітинок.
const LIGHT_PUSH_MAX := 3
## Найбільше окремих афіш у кімнаті: маска розірваних — 31 біт (стан у PackedInt32Array, ключі кешів).
const MAX_POSTERS := 31
## Скільки рядків униз шукаємо приземлення від найвищої точки (вікно генерації траєкторій).
const RISE_BELOW_MAX := 6

## Результат гачків осідання (_settle_shelves, _settle_lifts, _settle_ropes): нічого не змінилось / стан розгалужено
## (гілки вже в черзі work). Будь-яке інше значення — нові прапорці (стан змінено на місці).
const SETTLE_SAME := -1
const SETTLE_BRANCHED := -2

## Траєкторії «підйом у стовпчику старту → рух убік на висоті → падіння» від кожної стартової клітинки.
class TrajTable:
	var kind := 0
	var body := 0
	var kmax := 0
	var first := PackedInt32Array()
	var count := PackedInt32Array()
	var y0 := PackedInt32Array()
	var sdm := PackedInt32Array()
	var tx := PackedInt32Array()
	var ta := PackedInt32Array()
	var tj := PackedInt32Array()
	var tk := PackedInt32Array()
	var tdir := PackedInt32Array()
	var tdm := PackedInt32Array()
	var tpm := PackedInt32Array()
	## Можливі приземлення без дверей і предметів (для швидкого відсіву): по стартах.
	var pot_first := PackedInt32Array()
	var pot := PackedInt32Array()
	## Обернений індекс: клітинка приземлення → старти, з яких туди можна долетіти.
	var rev_first := PackedInt32Array()
	var rev := PackedInt32Array()


## Ребра руху героя в одному світі (без старту): для кожної клітинки — куди веде стрибок, у порядку траєкторій.
class WorldAdj:
	var first := PackedInt32Array()   # -1 — ще не пораховано
	var count := PackedInt32Array()
	var out := PackedByteArray()
	var flat := PackedInt32Array()
	var reach := {}                   # старт → Reach
	var by_set := {}                  # відсортований список клітинок → Reach


## Досяжність одного героя в одному світі.
class Reach:
	var vis := PackedByteArray()
	var list := PackedInt32Array()
	var out := false
	## Номер досяжності в моделі (однаковий світ і старт — той самий об'єкт), для ключів кешу пар.
	var id := 0
	var unreached_done := false
	var unreached := PackedInt32Array()


var mode := MODE_CONSERVATIVE
var permissive := false
var allow_precision := true
var banned := 0

var level: LevelData
var W := 0
var H := 0
var N := 0
var base := PackedByteArray()
var cx := PackedInt32Array()
var cy := PackedInt32Array()
## Ворота: клітинка → номер воріт (-1 — немає); по воротах — вид, номер у своєму виді (двері, полиця, рядок ліфта),
## клітинки.
var gate_at := PackedInt32Array()
var n_gates := 0
var gate_kind := PackedInt32Array()
var gate_ref := PackedInt32Array()
var gate_cells: Array[PackedInt32Array] = []
## Маска воріт-дверей (двері — перші n_doors воріт).
var door_mask := 0
## Ворота, які не заважають голові важкого (верхній клітинці його тіла): рядки ліфта. Платформа — брус чверть тайла по
## верху клітинки, а важкий заввишки 1.125 тайла, тож під платформою його голова вміщається (Sim: LIFT_THICK, BODIES).
## Задає PuzzleLift до _build_falls.
var head_free_gates := 0
## Ворота, крізь які бачить батіг (лінія до кільця): рядки ліфта. У Sim батіг б'є крізь платформи (Sim._whip_trace
## перевіряє лише тайли). Задає PuzzleLift до _build_mech_tables.
var whip_through_gates := 0
## Клітинка → двері (лише двері, для правил плит і метрик), -1 — немає.
var door_at := PackedInt32Array()
var poster_at := PackedInt32Array()
var n_doors := 0
var door_letter := PackedInt32Array()
var door_x := PackedInt32Array()
var door_y0 := PackedInt32Array()
var door_h := PackedInt32Array()
var n_posters := 0
var n_plates := 0
var plate_cell := PackedInt32Array()
var plate_letter := PackedInt32Array()
## Поріг ваги плити: PLATE_NEED чи HEAVY_PLATE_NEED.
var plate_need := PackedInt32Array()
var plate_latch_mask := 0
var plate_at := PackedInt32Array()
var letter_plates := PackedInt32Array([0, 0, 0, 0])
var star_cell := PackedInt32Array()
var all_stars := 0
var zone_throw := PackedByteArray()
var seesaw_row := PackedInt32Array()
var seesaw_pivot := PackedInt32Array()
var edge_at := PackedInt32Array()   # клітинка → дошка*2 + бік, або -1
var n_crates := 0
var crate_home := PackedInt32Array()
## Канати (заповнює PuzzleMech): клітинка каната (повітря, поверхня — її верх) → номер каната, -1 — немає; порожньо —
## канатів немає. f_rope — для легкого: клітинка над канатом → маска канатів, що мають бути натягнуті, щоб там стояти.
var rope_at := PackedInt32Array()
var f_rope := PackedInt32Array()
var start_state := PackedInt32Array()
var spot := PackedByteArray()        # цікаві місця для предметів

var floor_ok: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
## По клітинках підлоги: маска воріт, які тіло займає (мають бути відчинені), і воріт під ногами (мають бути зачинені).
var f_open: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var f_closed: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var f_torn: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var f_intact: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var pin: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var scc: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var scc_cells: Array = [[], []]
var scc_reps: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## По областях (див. _build_scc_guard): ворота й афіші під клітинками області, слід ребер області.
var _scc_doors: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_posters: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_foot: Array = [[], []]
var _scc_edges: Array = [[], []]
var _scc_e_src: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_e_dst: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_e_fp_first: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_e_fp: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Кеш _canon_parts: [тіло, область, ворота, афіші, предмети у сліді] → {клітинка → представник}.
var _canon_cache := {}
var star_touch: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var exit_floor: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var exit_list: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Евристика A*: нижня межа значущих кроків (PuzzleRelax). H_INF — ціль недосяжна.
const H_INF := 1 << 20

var tables := {}
var _fall_off := PackedInt32Array()
var _fall_flat := PackedInt32Array()
## Світ героя (тіло, ворота, афіші, канати, предмети) → ребра руху й досяжності за стартом.
var _adj_cache := {}
var _reach_seq := 0
var _mark := PackedInt32Array()
var _mark_gen := 0
var _conc_cache := {}
var _los_cache := {}

# Уступи й параметри режиму
var ledge_heavy := 2
var ledge_light := 3
var ledge_pyramid := 4
var ledge_bump_ground := 3
var ledge_bump_head := 4
var dash := 0
var bump_ground_dist := 11
var bump_head_dist := 12

# Накопичувачі генерації (без виділень пам'яті в гарячих циклах)
var _acc_dm := 0
var _acc_pm := 0
var _launch_steer := 0
var _throw_dx := PackedInt32Array()  # підйом (від підлоги важкого) → найдальший кидок, клітинок
var spawn_cell := PackedInt32Array([0, 0])

## Статистика для звіту.
var reach_calls := 0
var reach_hits := 0
## Скільки разів осідання стану не зійшлося (вичерпано запобіжник): стан лишився неосілим або гілки підкидань
## відкинуто. Має бути 0; інакше модель могла пропустити чи вигадати перехід.
var settle_overflows := 0
## Скільки станів відкинуто при осіданні: предмет опинився в клітинці героя (падіння опустило предмет на героя) —
## модель такого не описує.
var settle_invalid := 0

## Запобіжники _settle: скільки гілок (підкидань) і скільки змін в одній гілці щонайбільше.
const SETTLE_BRANCHES_MAX := 64
const SETTLE_STEPS_MAX := 24


# === Побудова =====================================================================

func _build_grid() -> void:
	W = level.width
	H = level.height
	N = W * H
	base = level.tiles.duplicate()
	# Крихкі полиці ворота реєструє PuzzleMech (_build_mech); доти — тверді, як ціла полиця
	for c in N:
		if base[c] == LevelData.FRAGILE:
			base[c] = LevelData.SOLID
	cx.resize(N)
	cy.resize(N)
	door_at.resize(N)
	door_at.fill(-1)
	gate_at.resize(N)
	gate_at.fill(-1)
	poster_at.resize(N)
	poster_at.fill(-1)
	plate_at.resize(N)
	plate_at.fill(-1)
	edge_at.resize(N)
	edge_at.fill(-1)
	zone_throw.resize(N)
	for c in N:
		cx[c] = c % W
		cy[c] = int(float(c) / W)
		if level.zones[c] == LevelData.ZONE_THROW:
			zone_throw[c] = 1
	n_doors = level.doors.size()
	for d in n_doors:
		var dd: Dictionary = level.doors[d]
		door_letter.append(int(dd.letter))
		door_x.append(int(dd.x))
		door_y0.append(int(dd.y0))
		door_h.append(int(dd.h))
		var cells := PackedInt32Array()
		for y in range(int(dd.y0), int(dd.y0) + int(dd.h)):
			door_at[y * W + int(dd.x)] = d
			cells.append(y * W + int(dd.x))
		# Двері — перші ворота: номер воріт = номер дверей
		_add_gate(GATE_DOOR, d, cells)
	door_mask = (1 << n_doors) - 1
	# Афіші: зв'язні ділянки паперу (розривається вся ділянка)
	for c in N:
		if base[c] != LevelData.POSTER or poster_at[c] >= 0:
			continue
		var queue := PackedInt32Array([c])
		poster_at[c] = n_posters
		var i := 0
		while i < queue.size():
			var q := queue[i]
			i += 1
			for n in [q - 1, q + 1, q - W, q + W]:
				if n >= 0 and n < N and absi(cx[n] - cx[q]) <= 1 and base[n] == LevelData.POSTER and poster_at[n] < 0:
					poster_at[n] = n_posters
					queue.append(n)
		n_posters += 1
	# Маска розірваних афіш — у молодших 32 бітах ключів (gen_concrete, _pair_landings) і в int32 стану
	assert(n_posters <= MAX_POSTERS, "PuzzleModel: афіш більше за MAX_POSTERS")
	n_plates = level.plates.size()
	for i in n_plates:
		var pl: Dictionary = level.plates[i]
		var cell: Vector2i = pl.cell
		var c := cell.y * W + cell.x
		plate_cell.append(c)
		plate_letter.append(int(pl.letter))
		plate_need.append(HEAVY_PLATE_NEED if pl.get("heavy", false) else PLATE_NEED)
		plate_at[c] = i
		letter_plates[int(pl.letter)] |= 1 << i
		if pl.latch:
			plate_latch_mask |= 1 << i
	for s: Vector2i in level.stars:
		star_cell.append(s.y * W + s.x)
	all_stars = (1 << star_cell.size()) - 1
	for i in level.seesaws.size():
		var ss: Dictionary = level.seesaws[i]
		assert(i < 32, "PuzzleModel: дошок більше за 32 (ключ кешу _max_drop)")
		seesaw_row.append(int(ss.row))
		seesaw_pivot.append(int(ss.pivot))
		for x in range(int(ss.x0), int(ss.x0) + int(ss.len)):
			if x != int(ss.pivot):
				edge_at[int(ss.row) * W + x] = i * 2 + (0 if x < int(ss.pivot) else 1)
	n_crates = level.crate_cells.size()
	for cc: Vector2i in level.crate_cells:
		crate_home.append(cc.y * W + cc.x)


## Тип клітинки: поза картою збоку й згори — тверде, знизу — прірва.
func _solid_static(x: int, y: int) -> bool:
	if x < 0 or x >= W or y < 0:
		return true
	if y >= H:
		return false
	return base[y * W + x] == LevelData.SOLID


## Стіна на шляху того, хто лізе напарнику на голову (PuzzleModel._can_mount, PuzzleMech._mount_ok): тверде або
## зачинені в open двері. Полиці й рядки ліфта — ні: вони горизонтальні, збоку не відгороджують.
func _mount_wall(x: int, y: int, open: int) -> bool:
	if _solid_static(x, y):
		return true
	if y >= H:
		return false
	var q := y * W + x
	return base[q] == B_GATE and gate_kind[gate_at[q]] == GATE_DOOR and (open >> gate_at[q]) & 1 == 0


func _build_floors() -> void:
	for b in 2:
		var ok := PackedByteArray()
		ok.resize(N)
		var fo := PackedInt32Array()
		fo.resize(N)
		var fc := PackedInt32Array()
		fc.resize(N)
		var ft := PackedInt32Array()
		ft.resize(N)
		var fi := PackedInt32Array()
		fi.resize(N)
		var ex := PackedByteArray()
		ex.resize(N)
		var exl := PackedInt32Array()
		for c in N:
			var x := cx[c]
			var y := cy[c]
			if y + 1 >= H:
				continue
			_acc_dm = 0
			_acc_pm = 0
			if not _clear_static(b, x, y, false):
				continue
			var s := c + W
			var sb := base[s]
			# Канат (повітря) — підлога лише для легкого, лише коли натягнутий (f_rope, PuzzleMech)
			if sb == LevelData.EMPTY and not (b == LIGHT and not rope_at.is_empty() and rope_at[s] >= 0):
				continue
			ok[c] = 1
			fo[c] = _acc_dm
			ft[c] = _acc_pm
			if sb == B_GATE:
				fc[c] = 1 << gate_at[s]
			elif sb == LevelData.POSTER:
				fi[c] = 1 << poster_at[s]
			for e: Vector2i in level.exit_cells:
				if e.x == x and (e.y == y or (b == HEAVY and e.y == y - 1)):
					ex[c] = 1
			if ex[c]:
				exl.append(c)
		floor_ok[b] = ok
		f_open[b] = fo
		f_closed[b] = fc
		f_torn[b] = ft
		f_intact[b] = fi
		exit_floor[b] = ex
		exit_list[b] = exl
		# Зірки, яких герой торкається з цієї клітинки (стоячи або стрибком на місці)
		var touch := PackedInt32Array()
		touch.resize(N)
		var up := (1 if b == HEAVY else 0) + (ledge_heavy if b == HEAVY else ledge_light)
		for si in star_cell.size():
			var sx := cx[star_cell[si]]
			var sy := cy[star_cell[si]]
			for y in range(sy, mini(H, sy + up + 1)):
				var c := y * W + sx
				if _solid_static(sx, y):
					break
				if ok[c]:
					touch[c] |= 1 << si
		star_touch[b] = touch


## Статична перевірка: тіло в клітинці не впирається в тверде. Двері й афіші — у накопичувачі.
func _clear_static(b: int, x: int, y: int, tear: bool) -> bool:
	if not _cell_static(x, y, tear):
		return false
	if b == HEAVY:
		var feet := _acc_dm
		if not _cell_static(x, y - 1, tear):
			return false
		_acc_dm = feet | (_acc_dm & ~head_free_gates)
	return true


func _cell_static(x: int, y: int, tear: bool) -> bool:
	if x < 0 or x >= W or y < 0:
		return false
	if y >= H:
		return true
	var c := y * W + x
	var t := base[c]
	if t == LevelData.SOLID:
		return false
	if t == B_GATE:
		_acc_dm |= 1 << gate_at[c]
	elif t == LevelData.POSTER:
		_acc_pm |= 1 << poster_at[c]
	return true


func _build_tables() -> void:
	tables[K_HEAVY] = _make_table(K_HEAVY, HEAVY, ledge_heavy)
	tables[K_LIGHT] = _make_table(K_LIGHT, LIGHT, ledge_light)
	tables[K_PYRAMID] = _make_table(K_PYRAMID, LIGHT, ledge_pyramid - 1)
	if permissive:
		tables[K_HEAVY_ON_LIGHT] = _make_table(K_HEAVY_ON_LIGHT, HEAVY, ledge_heavy)
	tables[K_THROW] = _make_table(K_THROW, LIGHT, ReachTable.throw_rise(0) - 1)
	tables[K_BUMP_GROUND] = _make_table(K_BUMP_GROUND, LIGHT, ledge_bump_ground)
	tables[K_BUMP_HEAD] = _make_table(K_BUMP_HEAD, LIGHT, ledge_bump_head - 1)


## Стартові клітинки таблиці: де стоїть «опора» (герой або напарник) і з якого ряду стартує тіло.
func _make_table(kind: int, body: int, kmax: int) -> TrajTable:
	var t := TrajTable.new()
	t.kind = kind
	t.body = body
	t.kmax = kmax
	t.first.resize(N)
	t.first.fill(-1)
	t.count.resize(N)
	t.y0.resize(N)
	t.sdm.resize(N)
	t.pot_first.resize(N + 1)
	var tear := kind == K_THROW or kind == K_BUMP_GROUND or kind == K_BUMP_HEAD
	for c in N:
		t.pot_first[c] = t.pot.size()
		var x := cx[c]
		var y := cy[c]
		var y0 := y
		match kind:
			K_HEAVY, K_BUMP_GROUND:
				if not floor_ok[HEAVY if kind == K_HEAVY else LIGHT][c]:
					continue
			K_LIGHT:
				if not floor_ok[LIGHT][c]:
					continue
			K_PYRAMID, K_BUMP_HEAD:
				if not floor_ok[HEAVY][c]:
					continue
				y0 = y - 1
			K_THROW:
				if not floor_ok[HEAVY][c] or not zone_throw[c]:
					continue
				y0 = y - 1
			K_HEAVY_ON_LIGHT:
				if not floor_ok[LIGHT][c]:
					continue
				y0 = y - 1
				_acc_dm = 0
				_acc_pm = 0
				if not _clear_static(HEAVY, x, y0, false):
					continue
				t.sdm[c] = _acc_dm
		t.y0[c] = y0
		t.first[c] = t.tx.size()
		_gen_static(t, x, y0, tear)
		t.count[c] = t.tx.size() - t.first[c]
		# Можливі приземлення (усі двері відчинені й зачинені, без предметів) — для відсіву
		var seen := {}
		for i in range(t.first[c], t.first[c] + t.count[c]):
			for open_all in [0, -1]:
				var l := _land(t.tx[i], t.ta[i], open_all, -1, PackedInt32Array())
				if l >= 0 and not seen.has(l) and t.tj[i] <= _jmax(kind, t.tk[i], y0 - cy[l]):
					seen[l] = true
					t.pot.append(l)
	t.pot_first[N] = t.pot.size()
	var cnt := PackedInt32Array()
	cnt.resize(N + 1)
	for c in N:
		for pi in range(t.pot_first[c], t.pot_first[c + 1]):
			cnt[t.pot[pi] + 1] += 1
	for c in N:
		cnt[c + 1] += cnt[c]
	t.rev_first = cnt.duplicate()
	t.rev.resize(t.pot.size())
	var fill := cnt.duplicate()
	for c in N:
		for pi in range(t.pot_first[c], t.pot_first[c + 1]):
			var l := t.pot[pi]
			t.rev[fill[l]] = c
			fill[l] += 1
	return t


func _gen_static(t: TrajTable, x0: int, y0: int, tear: bool) -> void:
	var rise_dm := 0
	var rise_pm := 0
	for k in range(0, t.kmax + 1):
		if k > 0:
			_acc_dm = 0
			_acc_pm = 0
			if not _clear_static(t.body, x0, y0 - k, tear):
				break
			rise_dm |= _acc_dm
			rise_pm |= _acc_pm
		var a := y0 - k
		var jup := _jupper(t.kind, k)
		for s: int in [-1, 1]:
			var dm := rise_dm
			var pm := rise_pm
			for j in range(1, jup + 1):
				var x := x0 + s * j
				_acc_dm = 0
				_acc_pm = 0
				if not _clear_static(t.body, x, a, tear):
					break
				dm |= _acc_dm
				pm |= _acc_pm
				t.tx.append(x)
				t.ta.append(a)
				t.tj.append(j)
				t.tk.append(k)
				t.tdir.append(s)
				t.tdm.append(dm)
				t.tpm.append(pm)


## Важкий на уступ 2 (на межі стрибка): на скільки клітинок убік від краю, з якого стрибає, щонайдалі. Sim з розбігу:
## прірва 2 (зсув 3) ще бере (вимір на чистій карті); модель бере на клітинку менше — запас на неточний розбіг.
## Задуманий розв'язок «Ліфта для силача»: сходи з підлоги на уступ через траншею в клітинку (зсув 2).
const HEAVY_RISE2_DX := 2


## Найдальший зсув по горизонталі, клітинок, для траєкторії з підйомом k і чистим підйомом r (r < 0 — спуск).
func _jmax(kind: int, k: int, r: int) -> int:
	match kind:
		K_LIGHT, K_PYRAMID:
			if k == 0:
				return 1 + dash
			var jk := 3 if k == 1 else (4 if k == 2 else 5)
			var jr := (5 - r) if r > 0 else (5 + int(-r / 2.0))
			return mini(jk, jr) + dash
		K_HEAVY, K_HEAVY_ON_LIGHT:
			if k == 0:
				return 1
			var jk := 2 if k == 1 else 3
			# Уступ 2 — через прірву в клітинку (HEAVY_RISE2_DX): у Sim з розбігу важкий бере його навіть через 2
			var jr := maxi(3 - r, HEAVY_RISE2_DX) if r > 0 else (3 + int(-r / 2.0))
			return mini(jk, jr)
		K_THROW:
			if k == 0:
				return 0
			return _throw_dx[clampi(r + 1, 0, _throw_dx.size() - 1)] if r + 1 >= 0 else _throw_dx[0]
		K_BUMP_GROUND:
			return bump_ground_dist
		K_BUMP_HEAD:
			return bump_head_dist
		K_LAUNCH:
			return _launch_steer
	return 0


func _jupper(kind: int, k: int) -> int:
	match kind:
		K_LIGHT, K_PYRAMID:
			return 1 + dash if k == 0 else 8 + dash
		K_HEAVY, K_HEAVY_ON_LIGHT:
			return 1 if k == 0 else 5
		K_THROW:
			return 0 if k == 0 else 15
		K_BUMP_GROUND:
			return bump_ground_dist
		K_BUMP_HEAD:
			return bump_head_dist
		K_LAUNCH:
			return _launch_steer
	return 0


## Куди впаде тіло з клітинки (x, a): рядок, де стане, або OUT. Ворота: відчинені — пролітає, зачинені — опора.
## Предмети (objs) — опора поверх статичного приземлення. rope — маска натягнутих канатів, що тримають це тіло (лише
## легкого; важкий і ящик проходять крізь канат — для них 0).
func _land(x: int, a: int, open: int, torn: int, objs: PackedInt32Array, rope := 0) -> int:
	if a < 0:
		return NONE
	var e := _fall_flat
	var i := _fall_off[a * W + x] if a < H else -1
	if i < 0:
		return OUT
	var y1 := OUT
	while true:
		var y := e[i]
		var kind := e[i + 1]
		var idx := e[i + 2]
		i += 3
		if kind == 0:
			y1 = y
			break
		if kind == 1:
			if (open >> idx) & 1 == 0:
				y1 = y
				break
		elif kind == 2:
			if (torn >> idx) & 1 == 0:
				y1 = y
				break
		elif kind == 4:
			if (rope >> idx) & 1:
				y1 = y
				break
		elif kind == 3:
			y1 = OUT
			break
	var limit := y1 if y1 != OUT else H
	var best := -1
	for o in objs:
		if cx[o] == x and cy[o] > a and cy[o] <= limit:
			if best < 0 or cy[o] < cy[best]:
				best = o
	if best >= 0:
		return best - W
	if y1 == OUT:
		return OUT
	return y1 * W + x


## Таблиця падінь для всіх клітинок: _fall_off[клітинка] — початок записів у _fall_flat.
func _build_falls() -> void:
	_fall_off.resize(N)
	for c in N:
		_fall_off[c] = _fall_flat.size()
		_fall_flat.append_array(_fall_entries(cx[c], cy[c]))


## Послідовність можливих опор у стовпчику x, починаючи з рядка a: [рядок, вид, індекс] —
## вид 0 тверде, 1 ворота, 2 афіша, 3 за низом карти, 4 канат (одностороння підлога для легкого, PuzzleMech).
func _fall_entries(x: int, a: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var y := a
	while true:
		if y + 1 >= H:
			out.append_array([y, 3, 0])
			break
		var s := (y + 1) * W + x
		var t := base[s]
		if t == LevelData.SOLID:
			out.append_array([y, 0, 0])
			break
		if t == B_GATE:
			out.append_array([y, 1, gate_at[s]])
		elif t == LevelData.POSTER:
			out.append_array([y, 2, poster_at[s]])
		elif not rope_at.is_empty() and rope_at[s] >= 0:
			out.append_array([y, 4, rope_at[s]])
		y += 1
	return out


## Сильнозв'язні області руху (двері зачинені, афіші цілі, без предметів): герой у такій області
## може стати будь-де, тож позицію «вільного» героя зводимо до однієї клітинки області.
func _build_scc() -> void:
	for b in 2:
		var p := PackedByteArray()
		p.resize(N)
		for c in N:
			if not floor_ok[b][c]:
				continue
			# Важить, де саме стоїть герой: плита (вага), край дошки, механіки (_scc_cut). Проріз дверей — ні: тіло двері
			# не тримає
			if plate_at[c] >= 0 or (edge_at[c] >= 0 and edge_outer(c) == c) or _scc_cut(b, c):
				p[c] = 1
		pin[b] = p
		var t: TrajTable = tables[K_HEAVY if b == HEAVY else K_LIGHT]
		# Граф: лише клітинки, дійсні при зачинених дверях
		var adj: Array[PackedInt32Array] = []
		adj.resize(N)
		for c in N:
			var nb := PackedInt32Array()
			if floor_ok[b][c] and f_open[b][c] == 0 and f_torn[b][c] == 0 and t.first[c] >= 0 and not _scc_cut(b, c):
				for i in range(t.first[c], t.first[c] + t.count[c]):
					if t.tdm[i] != 0 or t.tpm[i] != 0:
						continue
					var l := _land(t.tx[i], t.ta[i], 0, 0, PackedInt32Array())
					if l < 0 or t.tj[i] > _jmax(t.kind, t.tk[i], cy[c] - cy[l]):
						continue
					if f_open[b][l] != 0 or f_torn[b][l] != 0:
						continue
					nb.append(l)
			adj[c] = nb
		var ids := _tarjan(adj, b)
		scc[b] = ids
		var lists: Array = []
		var n_ids := 0
		for c in N:
			n_ids = maxi(n_ids, ids[c] + 1)
		lists.resize(n_ids)
		for i in n_ids:
			lists[i] = PackedInt32Array()
		for c in N:
			if ids[c] >= 0 and not p[c]:
				var l: PackedInt32Array = lists[ids[c]]
				l.append(c)
				lists[ids[c]] = l
		scc_cells[b] = lists
		var reps := PackedInt32Array()
		for i in lists.size():
			var l: PackedInt32Array = lists[i]
			if l.size() > 0:
				reps.append(l[0])
		reps.sort()
		scc_reps[b] = reps
		_build_scc_guard(b, t, ids, n_ids)


## Для _canon: ребра всередині кожної статичної області і від чого вони залежать. Ребро ламається, якщо відчинили двері
## чи розірвали афішу під клітинкою приземлення (підлоги немає) або предмет потрапив у його «слід»: клітинки підйому,
## польоту, падіння й приземлення (там _path_blocked і _land зупинили б стрибок). Ребра з дверима чи афішами на шляху в
## область не входять, тож інші двері й афіші ребер області не ламають.
func _build_scc_guard(b: int, t: TrajTable, ids: PackedInt32Array, n_ids: int) -> void:
	var dm := PackedInt32Array()
	dm.resize(n_ids)
	var pm := PackedInt32Array()
	pm.resize(n_ids)
	var foot: Array[PackedByteArray] = []
	foot.resize(n_ids)
	var edges: Array[PackedInt32Array] = []
	edges.resize(n_ids)
	for i in n_ids:
		foot[i] = PackedByteArray()
		foot[i].resize(N)
		edges[i] = PackedInt32Array()
	var e_src := PackedInt32Array()
	var e_dst := PackedInt32Array()
	var e_fp_first := PackedInt32Array()
	var e_fp := PackedInt32Array()
	var tall := 1 if b == HEAVY else 0
	var mark := PackedInt32Array()
	mark.resize(N)
	mark.fill(-1)
	for c in N:
		var id := ids[c]
		if id < 0:
			continue
		dm[id] |= f_closed[b][c]
		pm[id] |= f_intact[b][c]
		var fp: PackedByteArray = foot[id]
		fp[c] = 1
		if tall and c >= W:
			fp[c - W] = 1
		if t.first[c] < 0:
			foot[id] = fp
			continue
		for i in range(t.first[c], t.first[c] + t.count[c]):
			if t.tdm[i] != 0 or t.tpm[i] != 0:
				continue
			var l := _land(t.tx[i], t.ta[i], 0, 0, PackedInt32Array())
			if l < 0 or l == c or ids[l] != id or t.tj[i] > _jmax(t.kind, t.tk[i], cy[c] - cy[l]):
				continue
			var e := e_src.size()
			e_src.append(c)
			e_dst.append(l)
			e_fp_first.append(e_fp.size())
			edges[id].append(e)
			var x0 := cx[c]
			var a := t.ta[i]
			var top := maxi(a - tall, 0)
			var cells := PackedInt32Array()
			for y in range(top, cy[c]):
				cells.append(y * W + x0)
			var s := signi(t.tx[i] - x0)
			var x := x0
			while x != t.tx[i]:
				x += s
				for y in range(top, a + 1):
					cells.append(y * W + x)
			for y in range(top, cy[l] + 1):
				cells.append(y * W + t.tx[i])
			if tall and l >= W:
				cells.append(l - W)
			cells.append(l)
			for q in cells:
				if mark[q] != e:
					mark[q] = e
					e_fp.append(q)
					fp[q] = 1
		foot[id] = fp
	e_fp_first.append(e_fp.size())
	_scc_doors[b] = dm
	_scc_posters[b] = pm
	_scc_foot[b] = foot
	_scc_edges[b] = edges
	_scc_e_src[b] = e_src
	_scc_e_dst[b] = e_dst
	_scc_e_fp_first[b] = e_fp_first
	_scc_e_fp[b] = e_fp


## Представник кожної клітинки області sid героя b у світі, де частина її ребер зламана (open — відчинені двері, torn —
## розірвані афіші, objs — предмети у сліді області): зв'язні туди й назад частини області лише по цілих ребрах, у кожній —
## найменша клітинка без предмета з scc_cells (не «шпилька»), або -1. Цілі ребра є й у поточному світі, тож перенесення
## до представника не веде крізь предмет; предмети-сходинки й відчинені двері можуть з'єднати більше — тоді лише зайві стани.
func _canon_parts(b: int, sid: int, open: int, torn: int, objs: PackedInt32Array) -> Dictionary:
	var key := PackedInt32Array([b, sid, open, torn])
	key.append_array(objs)
	var hit: Variant = _canon_cache.get(key)
	if hit != null:
		return hit
	var blocked := PackedByteArray()
	blocked.resize(N)
	for o in objs:
		blocked[o] = 1
	var e_src: PackedInt32Array = _scc_e_src[b]
	var e_dst: PackedInt32Array = _scc_e_dst[b]
	var e_fp_first: PackedInt32Array = _scc_e_fp_first[b]
	var e_fp: PackedInt32Array = _scc_e_fp[b]
	var adj: Array[PackedInt32Array] = []
	adj.resize(N)
	for c in N:
		adj[c] = PackedInt32Array()
	for e in _scc_edges[b][sid]:
		var l := e_dst[e]
		if (f_closed[b][l] & open) != 0 or (f_intact[b][l] & torn) != 0:
			continue
		var ok := true
		for k in range(e_fp_first[e], e_fp_first[e + 1]):
			if blocked[e_fp[k]]:
				ok = false
				break
		if ok:
			adj[e_src[e]].append(l)
	var comp := _tarjan(adj, b)
	var rep_of := {}
	var first := {}
	var ids: PackedInt32Array = scc[b]
	for c in N:
		if ids[c] != sid:
			continue
		var k := comp[c]
		if not first.has(k):
			first[k] = -1
		if first[k] < 0 and not pin[b][c] and not blocked[c] and not (b == HEAVY and c >= W and blocked[c - W]):
			first[k] = c
	for c in N:
		if ids[c] == sid:
			rep_of[c] = first[comp[c]]
	_canon_cache[key] = rep_of
	return rep_of


## Ітеративний Тарʼян (детермінований порядок обходу за номером клітинки).
func _tarjan(adj: Array[PackedInt32Array], b: int) -> PackedInt32Array:
	var index := PackedInt32Array()
	index.resize(N)
	index.fill(-1)
	var low := PackedInt32Array()
	low.resize(N)
	var on_stack := PackedByteArray()
	on_stack.resize(N)
	var comp := PackedInt32Array()
	comp.resize(N)
	comp.fill(-1)
	var stack := PackedInt32Array()
	var counter := 0
	var n_comp := 0
	for root in N:
		if index[root] >= 0 or not floor_ok[b][root] or f_open[b][root] != 0 or f_torn[b][root] != 0:
			continue
		var work := PackedInt32Array([root, 0])
		index[root] = counter
		low[root] = counter
		counter += 1
		stack.append(root)
		on_stack[root] = 1
		while work.size() > 0:
			var v := work[work.size() - 2]
			var ei := work[work.size() - 1]
			var nbs: PackedInt32Array = adj[v]
			if ei < nbs.size():
				work[work.size() - 1] = ei + 1
				var w := nbs[ei]
				if index[w] < 0:
					index[w] = counter
					low[w] = counter
					counter += 1
					stack.append(w)
					on_stack[w] = 1
					work.append_array([w, 0])
				elif on_stack[w]:
					low[v] = mini(low[v], index[w])
			else:
				work.resize(work.size() - 2)
				if work.size() > 0:
					var u := work[work.size() - 2]
					low[u] = mini(low[u], low[v])
				if low[v] == index[v]:
					while true:
						var x := stack[stack.size() - 1]
						stack.resize(stack.size() - 1)
						on_stack[x] = 0
						comp[x] = n_comp
						if x == v:
							break
					n_comp += 1
	return comp


## Цікаві місця для ящика й гирі: плити, прорізи й клітинки поруч, люки, дошки, уступи (сходинка).
func _build_spots() -> void:
	spot.resize(N)
	for c in N:
		var x := cx[c]
		var y := cy[c]
		if base[c] == LevelData.SOLID or y + 1 >= H:
			continue
		var interesting := plate_at[c] >= 0 or door_at[c] >= 0 or edge_at[c] >= 0
		if door_at[c + W] >= 0:
			interesting = true
		for s: int in [-1, 1]:
			var n := c + s
			if x + s < 0 or x + s >= W:
				continue
			if door_at[n] >= 0:
				interesting = true
			# Уступ поруч: стовпчик x+s має верх на 2..6 вище, а над клітинкою вільно
			for k in range(1, 7):
				if _solid_static(x, y - k):
					break
				if k >= 2 and not _solid_static(x + s, y - k) and _solid_static(x + s, y - k + 1):
					interesting = true
					break
			# Уступ через клітинку (HEAVY_RISE2_DX): з ящика важкий бере уступ 2 через вільний стовпчик x+s
			var far := x + 2 * s
			if not interesting and far >= 0 and far < W and not _solid_static(x, y - 1) and not _solid_static(x, y - 2):
				var gap_free := true
				for k in range(1, 4):
					if _solid_static(x + s, y - k):
						gap_free = false
				if gap_free and not _solid_static(far, y - 3) and _solid_static(far, y - 2):
					interesting = true
		spot[c] = 1 if interesting else 0


# === Ворота ======================================================================

## Реєструє ворота: клітинки стають B_GATE у base. Повертає номер воріт. Викликати до _build_falls.
func _add_gate(kind: int, ref: int, cells: PackedInt32Array) -> int:
	var g := n_gates
	assert(g < MAX_GATES, "PuzzleModel: воріт більше за MAX_GATES")
	n_gates += 1
	gate_kind.append(kind)
	gate_ref.append(ref)
	gate_cells.append(cells)
	for c in cells:
		gate_at[c] = g
		base[c] = B_GATE
	return g


## Гачок PuzzleMech: маска відчинених воріт-полиць (і будь-яких інших воріт механік 2a) у стані.
func _mech_open(_st: PackedInt32Array) -> int:
	return 0


## Гачок PuzzleLift: маска відчинених воріт-рядків ліфта в стані.
func _lift_open(_st: PackedInt32Array) -> int:
	return 0


## Гачок механік: число, що разом зі світом визначає ребра руху героя body (входить у ключ кешу досяжності); 0 — нічого.
## PuzzleLift: маска платформ, які вага героя зрушила б.
func _reach_extra(_st: PackedInt32Array, _body: int) -> int:
	return 0


## Гачок механік: з клітинки c герой далі не йде (стати сюди можна — це окремий перехід, бо світ зміниться).
## extra — значення _reach_extra для цього світу.
func _adj_stop(_st: PackedInt32Array, _body: int, _c: int, _extra: int) -> bool:
	return false


## Гачок механік: клітинка c — «шпилька», і з неї в графі областей (_build_scc) немає ребер (PuzzleLift: платформи).
func _scc_cut(_b: int, _c: int) -> bool:
	return false


## Гачок механік: герой b, зійшовши з місця, змінить світ напарника (PuzzleLift: тримає ліфт своєю вагою), тож спільні
## дії рахуються, як із плитою (_combos).
func _holds_mech(_st: PackedInt32Array, _b: int) -> bool:
	return false


# === Стан, вага й двері ==========================================================

func objs_of(st: PackedInt32Array) -> PackedInt32Array:
	var o := PackedInt32Array()
	for i in n_crates:
		if st[S_CRATES + i] >= 0:
			o.append(st[S_CRATES + i])
	return o


func _has_obj(st: PackedInt32Array, c: int) -> bool:
	for i in n_crates:
		if st[S_CRATES + i] == c:
			return true
	return false


## Ключ «світу» для кешів: усе, від чого залежать тверді клітинки й опори, крім героїв і зірок.
func _world_key(st: PackedInt32Array) -> PackedInt32Array:
	var k := PackedInt32Array([st[S_LATCH], st[S_TORN], st[S_BROKEN], st[S_LIFT], st[S_ROPE]])
	k.append_array(st.slice(S_CRATES))
	return k


## Вага тіла з індексом стану idx (S_HEAVY, S_LIGHT, S_CRATES + i).
func _body_weight(idx: int) -> int:
	if idx == S_HEAVY:
		return WEIGHT_HEAVY
	if idx == S_LIGHT:
		return WEIGHT_LIGHT
	return WEIGHT_CRATE


## Скільки клітинок заввишки тіло: важкий 2, легкий і ящик 1.
func _body_h(idx: int) -> int:
	return 2 if idx == S_HEAVY else 1


## Вага на ділянці, як Sim.weight_on: сума ваг тіл, що стоять ногами в одній з клітинок cells (клітинка «ніг» —
## клітинка тіла в стані), разом з усім, що стоїть на них стосом (легкий на ящику — 3, легкий на голові важкого — 3).
## exclude — герой (S_HEAVY / S_LIGHT), якого не рахуємо разом з його стосом. Порядок сумування не важить (цілі).
func weight_on(st: PackedInt32Array, cells: PackedInt32Array, exclude := -1) -> int:
	var total := 0
	for c in cells:
		total += _weight_at(st, c, exclude)
	return total


## Вага тіл, що стоять ногами в клітинці c (зі стосом).
func _weight_at(st: PackedInt32Array, c: int, exclude := -1) -> int:
	if c < 0:
		return 0
	var total := 0
	for idx in S_CRATES + n_crates:
		if idx >= S_LIGHT + 1 and idx < S_CRATES:
			continue
		if idx != exclude and st[idx] == c:
			total += _stack_w(st, idx, exclude, 0)
	return total


## Вага тіла idx разом з тими, хто стоїть на ньому (рекурсивно; depth — запобіжник).
func _stack_w(st: PackedInt32Array, idx: int, exclude: int, depth: int) -> int:
	var total := _body_weight(idx)
	var top := st[idx] - _body_h(idx) * W
	if top < 0 or depth > 2 + n_crates:
		return total
	for j in S_CRATES + n_crates:
		if (j >= S_LIGHT + 1 and j < S_CRATES) or j == idx or j == exclude:
			continue
		if st[j] == top:
			total += _stack_w(st, j, exclude, depth + 1)
	return total


## Натиснуті плити (маска): зафіксовані й ті, де вага (крізь стос) не менша за поріг плити. exclude — герой, якого
## не рахуємо (зійде з плити — вага зникне).
func pressed(st: PackedInt32Array, exclude: int) -> int:
	var m := st[S_LATCH]
	for i in n_plates:
		if (m >> i) & 1 == 0 and _weight_at(st, plate_cell[i], exclude) >= plate_need[i]:
			m |= 1 << i
	return m


func _letter_ok(pressed_mask: int, letter: int) -> bool:
	var need := letter_plates[letter]
	return need != 0 and (pressed_mask & need) == need


## Двері, відчинені плитами (усі плити літери натиснуті).
func _doors_open(pressed_mask: int) -> int:
	var open := 0
	for d in n_doors:
		if _letter_ok(pressed_mask, door_letter[d]):
			open |= 1 << d
	return open


## Тіла в прорізі дверей d (індекси стану): герої за id, далі ящики за індексом, як у Sim.
func _door_occupants(st: PackedInt32Array, d: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for idx in S_CRATES + n_crates:
		if idx >= S_LIGHT + 1 and idx < S_CRATES:
			continue
		var c := st[idx]
		if c < 0:
			continue
		if door_at[c] == d or (idx == S_HEAVY and c >= W and door_at[c - W] == d):
			out.append(idx)
	return out


## Куди двері d можуть виштовхнути тіло idx: вільні клітинки поруч із прорізом на рядку його ніг, у порядку
## переваги — спершу бік старту героя чи дому ящика (у моделі тіло рівно посередині прорізу), потім інший.
## open — ворота без заклинювання (тісно, якщо там стіна, зачинені ворота, афіша, ящик чи інший герой).
func _eject_sides(st: PackedInt32Array, idx: int, d: int, open: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var c := st[idx]
	var home := spawn_cell[idx] if idx <= S_LIGHT else crate_home[idx - S_CRATES]
	var first := -1 if cx[home] <= door_x[d] else 1
	for s: int in [first, -first]:
		var x := door_x[d] + s
		if x < 0 or x >= W:
			continue
		var t := cy[c] * W + x
		if _fits_body(st, idx, t, open):
			out.append(t)
	return out


## Тіло idx уміщається в клітинці t (без себе самого): не тверде, ворота відчинені, афіша розірвана, без ящиків і
## без іншого героя.
func _fits_body(st: PackedInt32Array, idx: int, t: int, open: int) -> bool:
	for k in _body_h(idx):
		var q := t - k * W
		if q < 0:
			return false
		var b := base[q]
		if b == LevelData.SOLID:
			return false
		if b == B_GATE and ((open | (head_free_gates if k > 0 else 0)) >> gate_at[q]) & 1 == 0:
			return false
		if b == LevelData.POSTER and (st[S_TORN] >> poster_at[q]) & 1 == 0:
			return false
		for j in S_CRATES + n_crates:
			if (j >= S_LIGHT + 1 and j < S_CRATES) or j == idx or st[j] < 0:
				continue
			for kk in _body_h(j):
				if st[j] - kk * W == q:
					return false
	return true


## Двері, які лишаються відчиненими цього кроку, хоч плити їх уже не тримають: у прорізі тіло, якому тісно з обох
## боків (Sim: двері не розчавлюють і не ховають у стіну). closed — двері, зачинені плитами; open — решта воріт.
func _doors_jammed(st: PackedInt32Array, closed: int, open: int) -> int:
	var jam := 0
	for d in n_doors:
		if (closed >> d) & 1 == 0:
			continue
		for idx in _door_occupants(st, d):
			if _eject_sides(st, idx, d, open).is_empty():
				jam |= 1 << d
				break
	return jam


## Відчинені ворота для всіх (предмети, падіння): двері від плит, заклинені двері, полиці, рядки ліфта.
func open_global(st: PackedInt32Array) -> int:
	return _open_with(st, pressed(st, -1))


## Які ворота може пройти герой mover: власну вагу на плиті не рахуємо (зійде — двері зачиняться й виштовхнуть).
func open_for(st: PackedInt32Array, mover: int) -> int:
	return _open_with(st, pressed(st, mover))


func _open_with(st: PackedInt32Array, pm: int) -> int:
	var doors := _doors_open(pm)
	var rest := _mech_open(st) | _lift_open(st)
	return doors | rest | _doors_jammed(st, door_mask & ~doors, doors | rest)


## Опора під предметом у клітинці c (без самого предмета).
func _obj_supported(st: PackedInt32Array, c: int, open: int) -> bool:
	if cy[c] + 1 >= H:
		return false
	var s := c + W
	var t := base[s]
	if t == LevelData.SOLID:
		return true
	# Ціла крихка полиця ящика не тримає: вага 2 її ламає (осідання — PuzzleMech._settle_shelves)
	if t == B_GATE and (open >> gate_at[s]) & 1 == 0 and gate_kind[gate_at[s]] != GATE_SHELF:
		return true
	if t == LevelData.POSTER and (st[S_TORN] >> poster_at[s]) & 1 == 0:
		return true
	return _has_obj(st, s)


## Чи може герой body стояти в клітинці c у світі (open, torn, предмети).
func hero_can_stand(st: PackedInt32Array, body: int, c: int, open: int) -> bool:
	if c < 0:
		return false
	var torn := st[S_TORN]
	if _has_obj(st, c) or (body == HEAVY and c >= W and _has_obj(st, c - W)):
		return false
	# На предметі (зокрема на предметі в прорізі дверей)
	if cy[c] + 1 < H and _has_obj(st, c + W):
		var objs := objs_of(st)
		if not _cell_c(cx[c], cy[c], open, torn, objs, false):
			return false
		if body == HEAVY and not _cell_c(cx[c], cy[c] - 1, open | head_free_gates, torn, objs, false):
			return false
		return true
	if floor_ok[body][c]:
		return (f_open[body][c] & ~open) == 0 and (f_closed[body][c] & open) == 0 \
				and (f_torn[body][c] & ~torn) == 0 and (f_intact[body][c] & torn) == 0 \
				and (body != LIGHT or f_rope.is_empty() or (f_rope[c] & ~st[S_ROPE]) == 0)
	return false


## Пряма лінія від a до b не перетинає твердого (для кілець, PuzzleMech). Тіло може стояти на самому краю своєї
## клітинки, ціль ловиться з запасом по краях — тож пробуємо кілька точок.
func _los(a: int, b: int, open: int, torn: int) -> bool:
	var key := Vector4i(a, b, open, torn)
	var hit: Variant = _los_cache.get(key)
	if hit != null:
		return hit
	var ok := _los_raw(a, b, open, torn)
	_los_cache[key] = ok
	return ok


func _los_raw(a: int, b: int, open: int, torn: int) -> bool:
	var sx := signf(cx[b] - cx[a])
	for oa: float in [0.0, 0.45 * sx]:
		for ob: float in [0.0, -0.45 * sx]:
			if _los_line(a, b, float(cx[a]) + 0.5 + oa, float(cx[b]) + 0.5 + ob, open, torn):
				return true
	return false


func _los_line(a: int, b: int, x0: float, x1: float, open: int, torn: int) -> bool:
	var y0 := float(cy[a]) + 0.5
	var y1 := float(cy[b]) + 0.5
	var n := maxi(absi(cx[b] - cx[a]), absi(cy[b] - cy[a])) * 4
	for i in range(1, n):
		var t := float(i) / n
		var x := floori(x0 + (x1 - x0) * t)
		var y := floori(y0 + (y1 - y0) * t)
		var c := y * W + x
		if c == a or c == b:
			continue
		if not _cell_c(x, y, open | whip_through_gates, torn, PackedInt32Array(), false):
			return false
	return true


# === Конкретний світ: прохідність і генерація траєкторій ========================

func _cell_c(x: int, y: int, open: int, torn: int, objs: PackedInt32Array, tear: bool) -> bool:
	if x < 0 or x >= W or y < 0:
		return false
	if y >= H:
		return true
	var c := y * W + x
	var t := base[c]
	if t == LevelData.SOLID:
		return false
	if t == B_GATE and (open >> gate_at[c]) & 1 == 0:
		return false
	if t == LevelData.POSTER and (torn >> poster_at[c]) & 1 == 0:
		if not tear:
			return false
		_acc_pm |= 1 << poster_at[c]
	if objs.has(c):
		return false
	return true


func _clear_c(body: int, x: int, y: int, open: int, torn: int, objs: PackedInt32Array, tear: bool) -> bool:
	if not _cell_c(x, y, open, torn, objs, tear):
		return false
	if body == HEAVY and not _cell_c(x, y - 1, open | head_free_gates, torn, objs, tear):
		return false
	return true


## Приземлення траєкторій виду kind від (x0, y0) у конкретному світі: [[клітинка, розірвані афіші], ...].
## rope — натягнуті канати, що тримають тіло (лише легкого, див. _land).
func gen_concrete(kind: int, body: int, kmax: int, x0: int, y0: int, open: int, torn: int,
		objs: PackedInt32Array, rope := 0) -> Array:
	var ck := PackedInt32Array([kind, body, kmax, x0, y0, open, torn, _launch_steer, rope])
	ck.append_array(objs)
	if _conc_cache.has(ck):
		return _conc_cache[ck]
	var out := _gen_concrete_raw(kind, body, kmax, x0, y0, open, torn, objs, rope)
	_conc_cache[ck] = out
	return out


func _gen_concrete_raw(kind: int, body: int, kmax: int, x0: int, y0: int, open: int, torn: int,
		objs: PackedInt32Array, rope := 0) -> Array:
	var out: Array = []
	var tear := kind == K_THROW or kind == K_BUMP_GROUND or kind == K_BUMP_HEAD
	var seen := {}
	var rise_pm := 0
	for k in range(0, kmax + 1):
		if k > 0:
			_acc_pm = 0
			if not _clear_c(body, x0, y0 - k, open, torn, objs, tear):
				break
			rise_pm |= _acc_pm
		var a := y0 - k
		var jup := _jupper(kind, k)
		for s: int in [-1, 1]:
			var pm := rise_pm
			for j in range(1, jup + 1):
				var x := x0 + s * j
				_acc_pm = 0
				if not _clear_c(body, x, a, open, torn | pm, objs, tear):
					break
				pm |= _acc_pm
				var l := _land(x, a, open, torn | pm, objs, rope)
				if l < 0:
					if l == OUT and not seen.has(-1):
						seen[-1] = true
						out.append([OUT, pm, k])
					continue
				if j > _jmax(kind, k, y0 - cy[l]):
					continue
				var key := (l << 32) | pm
				if not seen.has(key):
					seen[key] = true
					out.append([l, pm, k])
	return out


# === Досяжність ===================================================================

## Досяжність героя body у стані st (кешується за світом і стартом).
func reach_of(st: PackedInt32Array, body: int) -> Reach:
	var open := open_for(st, body)
	return reach_in(st, body, st[body], open)


func reach_in(st: PackedInt32Array, body: int, start: int, open: int) -> Reach:
	reach_calls += 1
	var torn := st[S_TORN]
	# Гачок механік: що ще змінює ребра руху в цьому світі (PuzzleLift: платформи, які вага героя зрушила б)
	var extra := _reach_extra(st, body)
	var wk := PackedInt32Array([body, open, torn, st[S_ROPE], extra])
	for ci in n_crates:
		wk.append(st[S_CRATES + ci])
	var wa: WorldAdj = _adj_cache.get(wk)
	if wa == null:
		wa = WorldAdj.new()
		wa.first.resize(N)
		wa.first.fill(-1)
		wa.count.resize(N)
		wa.out.resize(N)
		_adj_cache[wk] = wa
	var cached: Reach = wa.reach.get(start)
	if cached != null:
		reach_hits += 1
		return cached
	var r := Reach.new()
	_reach_seq += 1
	r.id = _reach_seq
	r.vis.resize(N)
	wa.reach[start] = r
	if start < 0:
		return r
	var objs := objs_of(st)
	var t: TrajTable = tables[K_HEAVY if body == HEAVY else K_LIGHT]
	r.vis[start] = 1
	r.list.append(start)
	var i := 0
	var tops_done := false
	while true:
		while i < r.list.size():
			var c := r.list[i]
			i += 1
			if wa.first[c] < 0:
				_adj_build(wa, st, body, c, open, torn, objs, t, extra)
			if wa.out[c]:
				r.out = true
			var f0 := wa.first[c]
			for k in range(f0, f0 + wa.count[c]):
				var l := wa.flat[k]
				if not r.vis[l]:
					r.vis[l] = 1
					r.list.append(l)
		if tops_done:
			break
		tops_done = true
		# Вершини предметів, на які статичні траєкторії не ведуть (напр., важкий на гирю в низькому прорізі)
		var added := false
		for o in objs:
			var top := o - W
			if top < 0 or r.vis[top] or not hero_can_stand(st, body, top, open):
				continue
			var n := r.list.size()
			for vi in n:
				var v := r.list[vi]
				if absi(cx[v] - cx[top]) > 4 or cy[v] - cy[top] > 6 or cy[top] - cy[v] > 4:
					continue
				if extra != 0 and _adj_stop(st, body, v, extra):
					continue
				var hit := false
				for res: Array in gen_concrete(t.kind, body, t.kmax, cx[v], cy[v], open, torn, objs):
					if res[0] == top:
						hit = true
						break
				if hit:
					r.vis[top] = 1
					r.list.append(top)
					added = true
					break
		if added:
			tops_done = false
		else:
			break
	# Та сама множина клітинок з іншого старту — той самий об'єкт, щоб кеші наступників і пар спрацьовували для героя
	# будь-де в області. Список — за зростанням клітинок: порядок залежить лише від множини, а не від того, з якого старту
	# її порахували вперше (інакше результат пошуку залежав би від попередніх запитів до моделі)
	var sk := r.list.duplicate()
	sk.sort()
	var same: Reach = wa.by_set.get(sk)
	if same != null:
		wa.reach[start] = same
		return same
	r.list = sk
	wa.by_set[sk] = r
	return r


## Ребра руху з клітинки c у світі wa (не залежать від старту): куди приземлюється стрибок, у порядку
## траєкторій, без повторів; out — чи веде якась траєкторія за низ карти. Порядок той самий, що й у
## прямому обході траєкторій, тож список досяжності з кешем ребер не змінюється.
func _adj_build(wa: WorldAdj, st: PackedInt32Array, body: int, c: int, open: int, torn: int,
		objs: PackedInt32Array, t: TrajTable, extra := 0) -> void:
	var f0 := wa.flat.size()
	wa.first[c] = f0
	if extra != 0 and _adj_stop(st, body, c, extra):
		wa.count[c] = 0   # сюди можна стати, але далі — уже інший світ (гачок механік)
		return
	_mark_gen += 1
	if _mark.size() < N:
		_mark.resize(N)
	var g := _mark_gen
	var rope := st[S_ROPE] if body == LIGHT else 0
	if t.first[c] >= 0 and floor_ok[body][c]:
		var y0 := cy[c]
		for ti in range(t.first[c], t.first[c] + t.count[c]):
			if (t.tdm[ti] & ~open) != 0 or (t.tpm[ti] & ~torn) != 0:
				continue
			if objs.size() > 0 and _path_blocked(t, ti, objs, cx[c], cy[c]):
				continue
			var l := _land(t.tx[ti], t.ta[ti], open, torn, objs, rope)
			if l == OUT:
				wa.out[c] = 1
				continue
			if l < 0 or l == c or _mark[l] == g:
				continue
			if t.tj[ti] > _jmax(t.kind, t.tk[ti], y0 - cy[l]):
				continue
			if not floor_ok[body][l] and not _top_ok(st, body, l, open, torn, objs):
				continue
			_mark[l] = g
			wa.flat.append(l)
	elif hero_can_stand(st, body, c, open):
		for res: Array in gen_concrete(t.kind, body, t.kmax, cx[c], cy[c], open, torn, objs, rope):
			var l: int = res[0]
			if l == OUT:
				wa.out[c] = 1
				continue
			if l != c and _mark[l] != g and hero_can_stand(st, body, l, open):
				_mark[l] = g
				wa.flat.append(l)
	wa.count[c] = wa.flat.size() - f0




## Чи перетинає траєкторія (підйом у стовпчику x0 від y0 до ряду a, далі вбік до tx) клітинку предмета.
func _path_blocked(t: TrajTable, ti: int, objs: PackedInt32Array, x0: int, y0: int) -> bool:
	var a := t.ta[ti]
	var tx := t.tx[ti]
	var top := a - (1 if t.body == HEAVY else 0)
	var dx := tx - x0
	for o in objs:
		var ox := cx[o]
		var oy := cy[o]
		if ox == x0 and oy >= top and oy <= y0 - 1:
			return true
		if oy >= top and oy <= a and (ox - x0) * dx > 0 and absi(ox - x0) <= absi(dx):
			return true
	return false


func _top_ok(st: PackedInt32Array, body: int, l: int, open: int, torn: int, objs: PackedInt32Array) -> bool:
	if cy[l] + 1 >= H or not objs.has(l + W):
		return false
	if body == HEAVY and not _cell_c(cx[l], cy[l] - 1, open | head_free_gates, torn, objs, false):
		return false
	return true

# === Осідання стану ==============================================================

## Після дії: плити «на один раз», двері (виштовхування з прорізу), полиці, ліфти, канати (гачки PuzzleMech і
## PuzzleLift), падіння предметів (люки, дошка), падіння героїв, зірки. Усе атомарно, до нерухомої точки.
## Підкидання дошкою й виштовхування на обидва боки (дозвільний) розгалужують стан — out отримує [стан, прапорці].
func _settle(st0: PackedInt32Array, flags0: int, out: Array) -> void:
	var work: Array = [[st0, flags0]]
	var guard_total := 0
	while work.size() > 0:
		if guard_total >= SETTLE_BRANCHES_MAX:
			settle_overflows += 1
			break
		guard_total += 1
		var item: Array = work.pop_back()
		var st: PackedInt32Array = item[0]
		var flags: int = item[1]
		var branched := false
		var settled := false
		var invalid := false
		for guard in SETTLE_STEPS_MAX:
			var changed := false
			var pm := pressed(st, -1)
			var nl := st[S_LATCH] | (pm & plate_latch_mask)
			if nl != st[S_LATCH]:
				st[S_LATCH] = nl
				flags |= F_LATCH
			var open := open_global(st)
			# Зачинені двері виштовхують усіх із прорізу (заклинені лишаються відчиненими — вони вже в open)
			var ej := _settle_eject(st, open, flags, work)
			if ej == SETTLE_BRANCHED:
				branched = true
				break
			if ej != SETTLE_SAME:
				flags = ej
				continue
			# Механіки v2: кожен гачок або нічого не змінює, або змінює стан і повертає нові прапорці
			var hk := _settle_shelves(st, work, flags)
			if hk == SETTLE_SAME:
				hk = _settle_lifts(st, work, flags)
			if hk == SETTLE_SAME:
				hk = _settle_ropes(st, work, flags)
			if hk == SETTLE_BRANCHED:
				branched = true
				break
			if hk != SETTLE_SAME:
				flags = hk
				continue
			# Предмети без опори падають
			for oi in n_crates:
				var idx := S_CRATES + oi
				var c := st[idx]
				if c < 0 or _obj_supported(st, c, open):
					continue
				var below := c + W
				if cy[c] + 1 < H and door_at[below] >= 0:
					flags |= F_HATCH
				var others := objs_of(st)
				others.remove_at(others.find(c))
				var l := _land(cx[c], cy[c], open, st[S_TORN], others)
				changed = true
				if l == OUT:
					flags |= F_OUT
					st[idx] = crate_home[oi]
					break
				var fall_rows := cy[l] - cy[c]
				st[idx] = l
				if edge_at[l] >= 0:
					var res := _seesaw_landing(st, l, float(fall_rows) - 1.0, -1, flags)
					if res.size() > 0:
						for r: Variant in res:
							if r is Array:
								work.append(r)
						branched = true
				break
			if branched:
				break
			if changed:
				continue
			# Герої без опори падають (на напарника, якщо за низ карти)
			for b in 2:
				var c := st[b]
				if c < 0 or hero_can_stand(st, b, c, open):
					continue
				var l := _land(cx[c], cy[c], open, st[S_TORN], objs_of(st), st[S_ROPE] if b == LIGHT else 0)
				if l == c or _has_obj(st, c) or (b == HEAVY and c >= W and _has_obj(st, c - W)):
					# Предмет у клітинці героя (впав на нього) або герой застряг: модель такого стану не
					# описує — відкидаємо гілку, а не віддаємо неосілий стан
					invalid = true
					break
				if l == OUT:
					var p := st[1 - b]
					st[b] = p if hero_can_stand(st, b, p, open) else spawn_cell[b]
				elif l >= 0:
					st[b] = l
					# Герой упав на піднятий край дошки (напр., крізь зламану полицю) — напарника на нижньому краю
					# підкидає, як і від предмета
					if edge_at[l] >= 0:
						var res := _seesaw_landing(st, l, float(cy[l] - cy[c]) - 1.0, b, flags)
						if res.size() > 0:
							for r: Variant in res:
								if r is Array:
									work.append(r)
							branched = true
				changed = true
				break
			if invalid or branched:
				break
			if changed:
				continue
			# Герой на піднятому краю дошки (застрибнув) перекидає її, якщо на нижньому краю нікого й нічого
			_seesaw_hop(st)
			for b in 2:
				if st[b] >= 0:
					st[S_STARS] |= star_touch[b][st[b]]
			settled = true
			break
		if branched:
			continue
		if invalid:
			settle_invalid += 1
			continue
		if not settled:
			settle_overflows += 1
		_canon(st)
		out.append([st, flags])


## Виштовхування з прорізу (Sim: двері лише від плити, «виштовхни або не рухайся»): кожні двері, зачинені в open, з
## тілом у прорізі — тіло на бік поруч (_eject_sides). Консервативно — на бік старту героя чи дому ящика, а якщо там
## тісно — на інший; дозвільно — на обидва вільні боки (гілки, інший бік з F_TIGHT: у грі тіло рідко рівно посередині).
## Тісно з обох боків — двері заклинені й уже відчинені в open. Повертає SETTLE_SAME, нові прапорці або SETTLE_BRANCHED.
func _settle_eject(st: PackedInt32Array, open: int, flags: int, work: Array) -> int:
	for d in n_doors:
		if (open >> d) & 1:
			continue
		var occ := _door_occupants(st, d)
		if occ.is_empty():
			continue
		var idx := occ[0]
		var sides := _eject_sides(st, idx, d, open)
		if sides.is_empty():
			continue   # не буває: такі двері заклинені й відчинені
		if permissive and sides.size() > 1:
			for k in range(sides.size() - 1, -1, -1):
				var s2 := st.duplicate()
				s2[idx] = sides[k]
				work.append([s2, flags | F_EJECT | (F_TIGHT if k > 0 else 0)])
			return SETTLE_BRANCHED
		st[idx] = sides[0]
		return flags | F_EJECT
	return SETTLE_SAME


## Гачок PuzzleMech: крихкі полиці в осіданні (вага ≥ FRAGILE_BREAK_WEIGHT ламає полицю, біт у S_BROKEN).
## Повертає SETTLE_SAME, нові прапорці (стан змінено на місці) або SETTLE_BRANCHED (гілки додано в work).
func _settle_shelves(_st: PackedInt32Array, _work: Array, _flags: int) -> int:
	return SETTLE_SAME


## Гачок PuzzleLift: ліфти в осіданні (ціль за вагою, рух із пасажирами, виштовхування, зупинка). Як _settle_shelves.
func _settle_lifts(_st: PackedInt32Array, _work: Array, _flags: int) -> int:
	return SETTLE_SAME


## Гачок PuzzleMech: канати в осіданні (відпустили — легкий з каната падає). Як _settle_shelves.
func _settle_ropes(_st: PackedInt32Array, _work: Array, _flags: int) -> int:
	return SETTLE_SAME


## Предмет (who = -1) або герой упав на край дошки з fall тайлів. Якщо край був піднятий, а на нижньому
## краю немає предметів, дошка перекидається, і герой на нижньому краю злітає (розгалуження за приземленням).
## Повертає [] — без підкидання (стан змінено на місці), або список [стан, прапорці].
func _seesaw_landing(st: PackedInt32Array, cell: int, fall: float, dropper: int, flags: int) -> Array:
	var e := edge_at[cell]
	var i := e >> 1
	var side := e & 1
	var down := (st[S_TILT] >> i) & 1
	if side == down or fall < 0.5:
		return []
	# Нижній край зайнятий предметом — дошку заблоковано
	var objs := objs_of(st)
	for o in objs:
		if o != cell and edge_at[o] >= 0 and (edge_at[o] >> 1) == i and (edge_at[o] & 1) == down:
			return []
	st[S_TILT] = (st[S_TILT] & ~(1 << i)) | (side << i)
	var res: Array = []
	for b in 2:
		var hc := st[b]
		if b == dropper or hc < 0 or edge_at[hc] < 0 or (edge_at[hc] >> 1) != i or (edge_at[hc] & 1) != down:
			continue
		if banned & (BAN_SEESAW | (BAN_CRATE_LAUNCH if dropper < 0 else 0)):
			return ["banned"]
		var h := ReachTable.crate_drop_height(fall, b == LIGHT) if dropper < 0 \
				else ReachTable.hero_drop_height(fall, dropper == HEAVY)
		for l in launch_landings(st, b, hc, h):
			var s2 := st.duplicate()
			s2[b] = l
			res.append([s2, flags | F_LAUNCH | F_SYNC])
		if res.is_empty():
			res.append([st, flags | F_LAUNCH | F_SYNC])
		return res
	return []


func _seesaw_hop(st: PackedInt32Array) -> void:
	for b in 2:
		var c := st[b]
		if c < 0 or edge_at[c] < 0:
			continue
		var i := edge_at[c] >> 1
		var side := edge_at[c] & 1
		var down := (st[S_TILT] >> i) & 1
		if side == down:
			continue
		var p := st[1 - b]
		if p >= 0 and edge_at[p] == i * 2 + down:
			continue
		var busy := false
		for o in objs_of(st):
			if edge_at[o] == i * 2 + down:
				busy = true
		if not busy:
			st[S_TILT] = (st[S_TILT] & ~(1 << i)) | (side << i)


## Куди долітає герой, підкинутий дошкою на h тайлів з краю start (кермування вбік обмежене).
func launch_landings(st: PackedInt32Array, body: int, start: int, h: float) -> PackedInt32Array:
	var ledge := floori(h + (ReachTable.PERMISSIVE_TOL if permissive else 0.0))
	_launch_steer = ReachTable.LAUNCH_STEER_LIGHT if body == LIGHT else ReachTable.LAUNCH_STEER_HEAVY
	var open := open_global(st)
	var out := PackedInt32Array()
	for res: Array in gen_concrete(K_LAUNCH, body, ledge, cx[start], cy[start], open, st[S_TORN], objs_of(st)):
		var l: int = res[0]
		if l >= 0 and l != start and hero_can_stand(st, body, l, open) and not out.has(l):
			out.append(l)
	return out


## Як launch_landings, але одним проходом до висоти ledge: [клітинка, підйом k, ...] у тому самому порядку
## (траєкторії з меншим k ідуть раніше, тож приземлення нижчих висот — на початку).
func _launch_landings_k(st: PackedInt32Array, body: int, start: int, ledge: int) -> PackedInt32Array:
	_launch_steer = ReachTable.LAUNCH_STEER_LIGHT if body == LIGHT else ReachTable.LAUNCH_STEER_HEAVY
	var open := open_global(st)
	var out := PackedInt32Array()
	for res: Array in gen_concrete(K_LAUNCH, body, ledge, cx[start], cy[start], open, st[S_TORN], objs_of(st)):
		var l: int = res[0]
		if l >= 0 and l != start and hero_can_stand(st, body, l, open):
			var dup := false
			for k in range(0, out.size(), 2):
				if out[k] == l:
					dup = true
					break
			if not dup:
				out.append_array([l, int(res[2])])
	return out


## Чи важить зараз, що герой стоїть саме тут: плита (ще не зафіксована), край дошки. Інакше позиція зводиться до
## області. Проріз дверей не важить: тіло двері не тримає (ADR-0010).
func pin_relevant(st: PackedInt32Array, b: int, c: int) -> bool:
	if not pin[b][c]:
		return false
	if edge_at[c] >= 0:
		return true
	var pl := plate_at[c]
	return pl >= 0 and (st[S_LATCH] >> pl) & 1 == 0


## Двері, відчинені назавжди (усі плити літери зафіксовані).
func _latched_open(st: PackedInt32Array) -> int:
	var m := 0
	for d in n_doors:
		if _letter_ok(st[S_LATCH], door_letter[d]):
			m |= 1 << d
	return m


## Зовнішня клітинка того самого краю дошки (усі клітинки краю для героя рівноцінні).
func edge_outer(c: int) -> int:
	var e := edge_at[c]
	var i := e >> 1
	var row := seesaw_row[i]
	var piv := seesaw_pivot[i]
	var x := cx[c]
	var dirx := -1 if (e & 1) == 0 else 1
	while x + dirx >= 0 and x + dirx < W and edge_at[row * W + x + dirx] == e:
		x += dirx
	return row * W + x


## «Вільного» героя переносимо в представника його області (порядок клітинок — детермінований).
## Статичні області (scc) пораховані без предметів, із зачиненими дверима й цілими афішами, тож у поточному світі
## герой туди може й не дійти (предмет перегородив коридор, двері відчинилися під ногами). Переносимо, лише коли в
## поточному світі жодне ребро області не зламане (_build_scc_guard): тоді вся область зв'язна туди й назад, досяжність
## та сама — той самий стан. Інакше — до представника частини області, зв'язної туди й назад по цілих ребрах
## (_canon_parts), а якщо в ній немає вільної клітинки — герой лишається, де стоїть.
func _canon(st: PackedInt32Array) -> void:
	for b in 2:
		var c := st[b]
		if c >= 0 and edge_at[c] >= 0:
			var o := edge_outer(c)
			if o != c and _edge_walk(st, b, c, o):
				st[b] = o
			continue
		if c < 0 or pin_relevant(st, b, c) or scc[b][c] < 0:
			continue
		if not floor_ok[b][c]:
			continue
		var sid := scc[b][c]
		var lst: PackedInt32Array = scc_cells[b][sid]
		if lst.is_empty():
			continue
		# Що в поточному світі може зламати ребра області: предмети в її сліді, відчинені двері й розірвані афіші під нею
		var fp: PackedByteArray = _scc_foot[b][sid]
		var objs := PackedInt32Array()
		for i in n_crates:
			if st[S_CRATES + i] >= 0 and fp[st[S_CRATES + i]]:
				objs.append(st[S_CRATES + i])
		var torn := st[S_TORN] & _scc_posters[b][sid]
		var open := open_for(st, b) & _scc_doors[b][sid] if _scc_doors[b][sid] != 0 else 0
		if objs.is_empty() and torn == 0 and open == 0:
			st[b] = lst[0]   # нічого не зламано — уся область зв'язна, як у статиці
			continue
		var q: int = _canon_parts(b, sid, open, torn, objs).get(c, -1)
		if q >= 0:
			st[b] = q


## Герой переходить краєм дошки з c у o (той самий край, той самий ряд) і назад: між ними (й над ними для важкого)
## немає предметів — просто йде, інакше перевіряємо досяжністю.
func _edge_walk(st: PackedInt32Array, b: int, c: int, o: int) -> bool:
	var s := signi(o - c)
	var x := c
	while x != o:
		x += s
		if _has_obj(st, x) or (b == HEAVY and _has_obj(st, x - W)):
			return _mutual(st, b, c, o) and not _has_obj(st, o) and not (b == HEAVY and _has_obj(st, o - W))
	return true


## Герой body ходить між клітинками a і q туди й назад у світі стану st (двері — як для нього зараз).
func _mutual(st: PackedInt32Array, b: int, a: int, q: int) -> bool:
	var sa := st.duplicate()
	sa[b] = a
	if not reach_in(sa, b, a, open_for(sa, b)).vis[q]:
		return false
	var sq := st.duplicate()
	sq[b] = q
	return reach_in(sq, b, q, open_for(sq, b)).vis[a] == 1


## Стан без предметів і без напарника (для досяжності героя b у світі, який не зміниться, хоч би що зробив
## напарник з предметами).
func _bare_world(st: PackedInt32Array, b: int) -> PackedInt32Array:
	var s0 := st.duplicate()
	for i in n_crates:
		s0[S_CRATES + i] = NONE
	s0[1 - b] = NONE
	return s0


func settle_new(st: PackedInt32Array, flags: int) -> Array:
	var out: Array = []
	_settle(st, flags, out)
	return out


## Дія: осідає стан і додає в out усі гілки [стан, ціна, код дії].
func _emit(out: Array, st: PackedInt32Array, cost: int, kind: int, actor: int, obj: int, dest: int, flags: int,
		aux := -4) -> void:
	for r: Array in settle_new(st, flags):
		out.append([r[0], cost, act(kind, actor, obj, dest, r[1], aux)])


# === Код дії =====================================================================

## Код дії: вид, хто, з чим, куди, прапорці (для відновлення розв'язку й метрик).
static func act(kind: int, actor: int, obj: int, dest: int, flags: int, aux := -4) -> int:
	return kind | (actor << 5) | ((obj + 2) << 7) | (flags << 12) | ((dest + 4) << 24) | ((aux + 4) << 40)


static func act_kind(a: int) -> int:
	return a & 31


static func act_actor(a: int) -> int:
	return (a >> 5) & 3


static func act_obj(a: int) -> int:
	return ((a >> 7) & 31) - 2


static func act_flags(a: int) -> int:
	return (a >> 12) & 4095


static func act_dest(a: int) -> int:
	return ((a >> 24) & 0xFFFF) - 4


## Допоміжна клітинка: опора піраміди чи кидка (-4 — немає).
static func act_aux(a: int) -> int:
	return ((a >> 40) & 0xFFFF) - 4


## Предмети в коді дії: -1 нічого, 0 важкий, 1 легкий, 2+i ящик i.
const OBJ_CRATE := 2
