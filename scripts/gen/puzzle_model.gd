class_name PuzzleModel
extends RefCounted
## Абстрактна модель кімнати для розв'язувача P5 (docs/design/generator-p5.md, ітерація 1).
##
## Не симуляція: герої й предмети стоять у клітинках, рух — стрибки «вгору, вбік, униз» за таблицею
## досяжності (ReachTable), дії — значущі кроки (штовхнути ящик, покласти гирю, батіг, піраміда, кидок,
## удар пузом, дошка, падіння в прірву). Двері відчинені, коли натиснуті плити або проріз зайнятий.
##
## Стан — PackedInt32Array (індекси S_*): клітинки героїв, гиря (або в руках), маски зафіксованих плит,
## зібраних зірок, розірваних афіш, нахилу дошок, клітинки ящиків.
## Детермінізм: порядок задають лише масиви; Dictionary — тільки кеші й «бачили стан», без ітерації.
##
## Два режими: консервативний (уступи з EXPECT, задумані дії) і дозвільний (+0.2 тайла, ривок,
## відомі класи обходів: стос стрибком, «посадка після батога з обох боків», важкий з голови легкого,
## проштовхування крізь проріз, заклинювання шлюзу).

const MODE_CONSERVATIVE := 0
const MODE_PERMISSIVE := 1

const HEAVY := 0
const LIGHT := 1

const BELL_HELD := -1
const OUT := -2   # за низом карти
const NONE := -3

## Індекси стану.
const S_HEAVY := 0
const S_LIGHT := 1
const S_BELL := 2
const S_LATCH := 3
const S_STARS := 4
const S_TORN := 5
const S_TILT := 6
const S_CRATES := 7

## Види дій (у коді дії).
const A_MOVE := 1
const A_STAR := 2
const A_PUSH := 3
const A_BELL_PICK := 4
const A_BELL_PLACE := 5
const A_STACK := 6
const A_WHIP := 7
const A_PYRAMID := 8
const A_HEAVY_ON_LIGHT := 9
const A_THROW := 10
const A_BUMP := 11
const A_DROP_LAUNCH := 12
const A_ROCK := 13
const A_TELEPORT := 14
const A_WEDGE := 15
const A_PUSH_THROUGH := 16
const A_NAMES := ["", "move", "star", "push", "bell_pick", "bell_place", "stack", "whip", "pyramid",
		"heavy_on_light", "throw", "bump", "drop_launch", "rock", "teleport", "wedge", "push_through"]

## Заборони (маска) — для перевірки «без цього кроку не розв'язується».
const BAN_WHIP := 1
const BAN_WHIP_DOORWAY := 2   # батіг, коли легкий стоїть у прорізі дверей
const BAN_THROW := 4
const BAN_SEESAW := 8         # будь-яке підкидання дошкою
const BAN_CRATE_LAUNCH := 16  # підкидання предметом, що впав на дошку
const BAN_PUSH := 32
const BAN_BELL := 64          # покласти гирю
const BAN_PYRAMID := 128
const BAN_BUMP := 256
const BAN_TELEPORT := 512
const BAN_WEDGE := 1024
const BAN_STACK := 2048
const BAN_ROCK := 4096
const BAN_PUSH_THROUGH := 8192
const BAN_OBJ_DOORWAY := 16384        # предмет у проріз одиночних дверей (не шлюзу) — тримати двері
const BAN_WHIP_HEAVY_DOORWAY := 32768 # легкий з прорізу тягне батогом важкого
const BAN_WHIP_HEAVY := 65536          # будь-який батіг по важкому (батіг по предметах лишається)

## Прапорці дії: що сталося під час кроку (для метрик).
const F_LATCH := 1
const F_HATCH := 2       # предмет провалився у відчинені двері-люк
const F_LAUNCH := 4      # предмет упав на дошку й підкинув героя
const F_PRECISION := 8
const F_TIGHT := 16
const F_SYNC := 32       # обидва герої в одному вікні
const F_DOORWAY := 64    # батіг з прорізу
const F_OUT := 128       # предмет випав за низ карти й повернувся

## Види траєкторій.
const K_HEAVY := 0
const K_LIGHT := 1
const K_PYRAMID := 2
const K_HEAVY_ON_LIGHT := 3
const K_THROW := 4
const K_BUMP_GROUND := 5
const K_BUMP_HEAD := 6
const K_LAUNCH := 7
## Політ важкого під батогом (лише послаблення евристики): підйом у стовпчику, убік до whip_dx + 1, падіння.
const K_WHIP := 8

## Легкий штовхає ящик повільно (0.33 тайла/с): у консервативному режимі — не далі за стільки клітинок.
const LIGHT_PUSH_MAX := 3
## Найбільша ширина камери між брамами одного шлюзу, клітинок (для заклинювання).
const LOCK_GAP_MAX := 3
## Найбільше окремих афіш у кімнаті: маска розірваних — 31 біт (стан у PackedInt32Array, ключі кешів).
const MAX_POSTERS := 31
## Скільки рядків униз шукаємо приземлення від найвищої точки (вікно генерації траєкторій).
const RISE_BELOW_MAX := 6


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
## Клітинка гирі на старті (W корпусу v1), (-1, -1) — у руках важкого. LevelData гирі не знає.
var bell_cell := Vector2i(-1, -1)
var W := 0
var H := 0
var N := 0
var base := PackedByteArray()
var cx := PackedInt32Array()
var cy := PackedInt32Array()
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
var start_state := PackedInt32Array()
var spot := PackedByteArray()        # цікаві місця для предметів
var bell_spot := PackedByteArray()   # куди має сенс класти гирю: механізми й уступи (без «паркування»)
var locks: Array[PackedInt32Array] = []  # шлюзи: індекси дверей зліва направо
var lock_cell := PackedByteArray()       # клітинки брам і камер шлюзів

var floor_ok: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var f_open: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var f_closed: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var f_torn: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var f_intact: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var pin: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var scc: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var scc_cells: Array = [[], []]
var scc_reps: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## По областях (див. _build_scc_guard): двері й афіші під клітинками області, слід ребер області.
var _scc_doors: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_posters: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_foot: Array = [[], []]
var _scc_edges: Array = [[], []]
var _scc_e_src: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_e_dst: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_e_fp_first: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _scc_e_fp: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Кеш _canon_parts: [тіло, область, двері, афіші, предмети у сліді] → {клітинка → представник}.
var _canon_cache := {}
var star_touch: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var exit_floor: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var exit_list: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Евристика A*: нижня межа значущих кроків (див. «Послаблена задача»). H_INF — ціль недосяжна.
const H_INF := 1 << 20

var tables := {}
var _fall_off := PackedInt32Array()
var _fall_flat := PackedInt32Array()
## Світ героя (тіло, двері, афіші, предмети) → ребра руху й досяжності за стартом.
var _adj_cache := {}
var _reach_seq := 0
var _mark := PackedInt32Array()
var _mark_gen := 0
var _pair_cache := {}
var _conc_cache := {}
## Правило 6 (puzzles-p4b.md): легкий перелазить через важкого в прорізі заввишки 2, тож тіло важкого
## тримає двері для легкого. Вимикається, щоб перевірити, чи потрібен інший крок, коли цього немає.
var body_hold := true:
	set(value):
		if value == body_hold:
			return
		body_hold = value
		if _built:
			# Інші правила дверей: усе, що залежить від досяжностей (і їхніх номерів), рахується заново,
			# послаблення — теж. Кеші траєкторій і видимості (_conc_cache, _los_cache) мають повний ключ, але й
			# їх скидаємо, щоб прогін після перемикання не залежав від історії.
			_clear_caches()
			_build_relaxed_doors()
var _built := false


## Скидає всі кеші пошуку, що залежать від правил дверей і досяжностей.
func _clear_caches() -> void:
	_adj_cache.clear()
	_succ_cache.clear()
	_pair_cache.clear()
	_single_cache.clear()
	_drop_cache.clear()
	_conc_cache.clear()
	_los_cache.clear()


# Уступи й параметри режиму
var ledge_heavy := 2
var ledge_light := 3
var ledge_pyramid := 4
var ledge_bump_ground := 3
var ledge_bump_head := 4
var whip_dx := 4
var whip_ledge := 4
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
## Скільки станів відкинуто при осіданні: предмет опинився в клітинці героя (гирю поклали на легкого, батіг чи падіння
## опустили предмет на героя) — модель такого не описує. Раніше такі стани вичерпували запобіжник і йшли далі неосілими.
var settle_invalid := 0

## Запобіжники _settle: скільки гілок (підкидань) і скільки змін в одній гілці щонайбільше.
const SETTLE_BRANCHES_MAX := 64
const SETTLE_STEPS_MAX := 24


## bell_cell_ — клітинка гирі на старті (символ W корпусу v1, V1Corpus.model), (-1, -1) — гиря в руках важкого.
func _init(lvl: LevelData, mode_: int, allow_precision_ := true, banned_ := 0, bell_cell_ := Vector2i(-1, -1)) -> void:
	level = lvl
	bell_cell = bell_cell_
	mode = mode_
	permissive = mode_ == MODE_PERMISSIVE
	allow_precision = allow_precision_
	banned = banned_
	ledge_heavy = ReachTable.ledge(["heavy"], permissive)
	ledge_light = ReachTable.ledge(["light"], permissive)
	ledge_pyramid = ReachTable.ledge(["pyramid", "pyramid_jump"] if permissive else ["pyramid"], permissive)
	ledge_bump_ground = ReachTable.ledge(["bump.ground"], permissive)
	ledge_bump_head = ReachTable.ledge(["bump.head", "bump.head_jump"] if permissive else ["bump.head"], permissive)
	whip_dx = ReachTable.whip_cells(permissive)
	whip_ledge = int(ReachTable.value("whip.ledge_stand"))
	dash = ReachTable.DASH_CELLS if permissive else 0
	bump_ground_dist = floori(float(ReachTable.value("bump.ground.dist")))
	bump_head_dist = floori(float(ReachTable.value("bump.head.dist")))
	for rise in range(0, 12):
		var best := 0
		for dx in range(0, 16):
			if ReachTable.throw_rise(dx) >= rise:
				best = dx
		_throw_dx.append(best)
	_build_grid()
	_build_falls()
	_build_floors()
	_build_tables()
	_build_locks()
	_build_scc()
	_build_spots()
	_build_bell_spots()
	_build_relaxed()
	_build_start()
	_built = true


# === Побудова =====================================================================

func _build_grid() -> void:
	W = level.width
	H = level.height
	N = W * H
	base = level.tiles.duplicate()
	cx.resize(N)
	cy.resize(N)
	door_at.resize(N)
	door_at.fill(-1)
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
		for y in range(int(dd.y0), int(dd.y0) + int(dd.h)):
			door_at[y * W + int(dd.x)] = d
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
			if sb == LevelData.EMPTY:
				continue
			ok[c] = 1
			fo[c] = _acc_dm
			ft[c] = _acc_pm
			if sb == LevelData.DOOR:
				fc[c] = 1 << door_at[s]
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
	if b == HEAVY and not _cell_static(x, y - 1, tear):
		return false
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
	if t == LevelData.DOOR:
		_acc_dm |= 1 << door_at[c]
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
				var l := _land(t.tx[i], t.ta[i], open_all, -1, PackedInt32Array(), -1)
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
			var jr := (3 - r) if r > 0 else (3 + int(-r / 2.0))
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
		K_WHIP:
			return whip_dx + 1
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
		K_WHIP:
			return whip_dx + 1
	return 0


## Куди впаде тіло з клітинки (x, a): рядок, де стане, або OUT. Двері: відчинені — пролітає, зачинені — опора.
## Предмети (objs) — опора поверх статичного приземлення. bell — клітинка гирі (для важкого не потрібна тут).
func _land(x: int, a: int, open: int, torn: int, objs: PackedInt32Array, _bell: int) -> int:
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
## вид 0 тверде, 1 двері, 2 афіша, 3 за низом карти.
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
		if t == LevelData.DOOR:
			out.append_array([y, 1, door_at[s]])
		elif t == LevelData.POSTER:
			out.append_array([y, 2, poster_at[s]])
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
			if plate_at[c] >= 0 or (edge_at[c] >= 0 and edge_outer(c) == c):
				p[c] = 1
			if door_at[c] >= 0 or (b == HEAVY and c >= W and door_at[c - W] >= 0):
				p[c] = 1
		pin[b] = p
		var t: TrajTable = tables[K_HEAVY if b == HEAVY else K_LIGHT]
		# Граф: лише клітинки, дійсні при зачинених дверях
		var adj: Array[PackedInt32Array] = []
		adj.resize(N)
		for c in N:
			var nb := PackedInt32Array()
			if floor_ok[b][c] and f_open[b][c] == 0 and f_torn[b][c] == 0 and t.first[c] >= 0:
				for i in range(t.first[c], t.first[c] + t.count[c]):
					if t.tdm[i] != 0 or t.tpm[i] != 0:
						continue
					var l := _land(t.tx[i], t.ta[i], 0, 0, PackedInt32Array(), -1)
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
			var l := _land(t.tx[i], t.ta[i], 0, 0, PackedInt32Array(), -1)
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
		if base[c + W] == LevelData.DOOR:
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
		spot[c] = 1 if interesting and not lock_cell[c] else 0


func _build_bell_spots() -> void:
	bell_spot.resize(N)
	for c in N:
		if not spot[c]:
			continue
		var mech := plate_at[c] >= 0 or door_at[c] >= 0 or edge_at[c] >= 0 \
				or (cy[c] + 1 < H and base[c + W] == LevelData.DOOR)
		var x := cx[c]
		var y := cy[c]
		for s: int in [-1, 1]:
			if x + s < 0 or x + s >= W:
				continue
			for k in range(2, 7):
				if _solid_static(x, y - k + 1):
					break
				if not _solid_static(x + s, y - k) and _solid_static(x + s, y - k + 1):
					mech = true
					break
		bell_spot[c] = 1 if mech else 0


## Послаблена задача для евристики A* (нижня межа значущих кроків, docs/design/generator-p5.md).
##
## Для кожного героя — граф клітинок: афіші розірвані, предмети ніде не заважають, двері прохідні, а зачинені
## ще й підлога (приземлитися можна на будь-яку з них). Ребро — стрибок чи дія: ціна (скільки значущих кроків),
## висота стосу предметів під героєм у джерелі (v), маска дверей, крізь які летить герой. Види:
## - REL_MOVE (ціна 0): власний стрибок (зі стосу теж); «залізти на голову» основи з ±2 клітинок;
## - REL_TRANS (1): переносить напарник чи батіг: піраміда, кидок, удар пузом, батіг по важкому, важкий на легкому;
## - REL_LAUNCH (1–4): дошку гойдають герої (падіння напарника, ритм: ціна росте з висотою, як у rock_cost);
## - REL_LAUNCH_OBJ (0): дошку гойдає предмет, що впав на піднятий край з висоти щонайменше F.
## Падіння в прірву — на напарника будь-куди (ціна 1).
##
## Кожна платна дія або переносить одного героя, або переносить предмет (поштовх, гиря, батіг по предмету, стос,
## заклинювання). Нехай розв'язок має r платних перенесень предметів. Тоді нових місць предметів ≤ r, і ребро
## доступне, лише якщо його «потреба» ≤ r:
## - стос: v мінус предмети, що там уже можуть бути без платних дій (лежать або впадуть по стовпчику);
## - двері: 1, якщо їх не відчинити без нових предметів (плит більше, ніж напарник і власна плита поруч,
##   немає предмета в прорізі, легкий не перелазить через важкого);
## - дошка від предмета: скільки перенесень, щоб підняти предмет над піднятим краєм на F (ящик — батогом щонайбільше
##   на whip_ledge за раз; гиря — важкий заносить за одну дію; 0, якщо вже висить над краєм);
## стос і двері додаються (різні предмети), якщо стос не на плиті чи в прорізі цих дверей.
## A(r) — сума часток героїв (_rel_bound) у такому графі, межа — min по r від r + A(r).
const REL_MOVE := 0
const REL_TRANS := 1
const REL_LAUNCH := 2
const REL_LAUNCH_OBJ := 3
## Найбільша глибина зворотного пошуку послаблення (дій), далі — «недосяжно».
const REL_LEVEL_MAX := 64
## «Не падає за низ карти» у _rel_out_v.
const REL_NO_OUT := 99
## Скільки перенесень понад висоту стосу перебираємо в межі (далі — статична нижня межа).
const REL_R_EXTRA := 4

## Режими графа (_rel_csr): нижня межа (стоси до k скрізь, двері прохідні, дошка безкоштовна);
## «строгий» (без предметів: двері лише ті, що відчиняють герої, дошка від героїв); за r і маскою вільних дверей.
const CSR_LB := 0
const CSR_STRICT := 1
const CSR_R := 2


## Розкладка предметів, досяжна без платних дій, і все, що з неї випливає для меж (кеш за станом предметів).
class RelCfg:
	var cells := PackedInt32Array()     # клітинка × 8 + найвищий стос, що там може бути
	var vc_max := 0
	var free := PackedInt32Array([0, 0])  # маска дверей, які кожен герой проходить без нових предметів
	## По предметах (0 — гиря, 1 + i — ящик i): [бік дошки × (F_MAX + 1) + F] → найменше перенесень, щоб цей предмет
	## упав на бік з висоти F, і маски вільних дверей без цього предмета (він піде з плити чи прорізу).
	var lift: Array[PackedInt32Array] = []
	var free_wo: Array[PackedInt32Array] = []
	var extra: Array = []                # [r][тіло] → [зворотні ребра (ціль → [джерело, ціна, ...]), падіння]
	var tabs: Array = []                 # [r][тіло][ціль] → відстані (порожньо — ще не рахували)
	var m_extra := {}                    # обов'язкові двері: [маска літер, r, тіло] → як extra
	var m_tabs := {}                     # [маска літер, r, тіло, ціль] → відстані


var rel_vmax := 1
var rel_rmax := 1
## Ребра послаблення по тілах.
var _rel_src: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _rel_dst: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _rel_cls: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _rel_cost: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _rel_v: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _rel_dm: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Для REL_LAUNCH_OBJ: бік дошки × (F_MAX + 1) + F; інакше: 1 — стос на плиті чи в прорізі своїх дверей.
var _rel_aux: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Найнижчий стос у клітинці, з якого герой може впасти за низ карти (0 — і без предметів).
var _rel_out_v: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Номери ребер зі стосу за клітинкою-джерелом і ребер REL_LAUNCH_OBJ.
var _rel_stack_e: Array = [[], []]
var _rel_lobj_e: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Цілі по тілах: 0 — вихід, 1 + i — зірка i.
var _rel_targets: Array = [[], []]
## Клітинки боків дошок (дошка × 2 + бік) і найбільше падіння предмета на кожен бік.
var _side_cells: Array[PackedInt32Array] = []
var _f_max := 0
## Маска дверей, які кожен герой проходить без предметів (герої, плита поруч, перелаз).
var _door_free0 := PackedInt32Array([0, 0])
var _has_pit := false
## Статичні таблиці [тіло][ціль]: rel_k[k] — нижня межа «стоси до k»; rel_strict — без предметів.
var rel_k: Array = []
var rel_strict: Array = [[], []]
var _csr_cache := {}
var _cfg_cache := {}
## Обов'язкові двері (див. _mandatory): літери, для яких останньому, хто проходить, потрібен предмет-тримач;
## [літера] → маска дверей, клітинки-тримачі (плити без фіксації й прорізи), таблиці виходу без цих дверей.
var _m_letters := PackedInt32Array()
var _m_doors := PackedInt32Array([0, 0, 0, 0])
var _m_places: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
var _m_tabs: Array = [null, null, null, null]
## Статистика для звіту.
var cfg_built := 0


func _build_relaxed() -> void:
	rel_vmax = 1 + n_crates
	rel_rmax = rel_vmax + REL_R_EXTRA
	for c in N:
		if base[c] != LevelData.SOLID and _fall_entries_out(c):
			_has_pit = true
			break
	_side_cells.resize(seesaw_row.size() * 2)
	for i in _side_cells.size():
		_side_cells[i] = PackedInt32Array()
	for c in N:
		if edge_at[c] >= 0:
			_side_cells[edge_at[c]].append(c)
	for sc in _side_cells:
		for e in sc:
			_f_max = maxi(_f_max, _col_free(e) - 1)
	for b in 2:
		_rel_out_v[b].resize(N)
		_rel_out_v[b].fill(REL_NO_OUT)
		var se: Array = []
		se.resize(N)
		for c in N:
			se[c] = PackedInt32Array()
		_rel_stack_e[b] = se
		var targets: Array = [exit_list[b]]
		for si in star_cell.size():
			var tgt := PackedInt32Array()
			for c in N:
				if star_touch[b][c] & (1 << si):
					tgt.append(c)
			targets.append(tgt)
		_rel_targets[b] = targets
	for b in 2:
		for c in N:
			if floor_ok[b][c]:
				_rel_cell(b, c)
	if permissive:
		# Важкий з голови легкого (легкий у c на v предметах): вузол c у графі важкого, туди — з сусідніх клітинок
		for c in N:
			if not floor_ok[LIGHT][c]:
				continue
			for v in range(0, rel_vmax + 1):
				if v > 0 and not _rel_stack_ok(LIGHT, cx[c], cy[c], v):
					break
				_rel_gen_add(HEAVY, c, K_HEAVY, ledge_heavy, cx[c], cy[c] - v - 1, REL_TRANS, 1, v)
			_rel_mount(HEAVY, c)
	rel_k.resize(rel_vmax + 1)
	for k in rel_vmax + 1:
		rel_k[k] = [[], []]
	for b in 2:
		for k in range(1, rel_vmax + 1):
			var csr := _rel_csr(b, CSR_LB, k, 0)
			var kt: Array = []
			for tgt: PackedInt32Array in _rel_targets[b]:
				kt.append(_rel_bfs(csr, {}, PackedInt32Array(), tgt))
			rel_k[k][b] = kt
	_build_relaxed_doors()


## Частина послаблення, що залежить від правил дверей (body_hold): вільні без предметів двері, «строгі» таблиці,
## обов'язкові двері. Скидає кеші, що від цього залежать.
func _build_relaxed_doors() -> void:
	_csr_cache.clear()
	_cfg_cache.clear()
	_m_letters.clear()
	for b in 2:
		_door_free0[b] = _door_free(b, PackedInt32Array())
		var csr_s := _rel_csr(b, CSR_STRICT, 0, _door_free0[b])
		var st_t: Array = []
		for tgt: PackedInt32Array in _rel_targets[b]:
			st_t.append(_rel_bfs(csr_s, {}, PackedInt32Array(), tgt))
		rel_strict[b] = st_t
	_build_mandatory()


## Літери дверей, для яких останній, хто проходить, не обійдеться без предмета-тримача: тіла не перелазять одне через
## одного (body_hold і прорізи ≥ 2 — «естафета»), а плит без фіксації більше, ніж може натиснути напарник, що вже по
## той бік і далі не повертається (з плити дійде до виходу без цих дверей), разом з власною плитою поруч із дверима.
## Заклинювання й проштовхування (дозвільний) обходять це однією дією — тоді облік вимкнено.
func _build_mandatory() -> void:
	if permissive and ((locks.size() > 0 and not (banned & BAN_WEDGE)) or (body_hold and not (banned & BAN_PUSH_THROUGH))):
		return
	for letter in 4:
		var dmask := 0
		var tall := false
		for d in n_doors:
			if door_letter[d] == letter:
				dmask |= 1 << d
				if door_h[d] >= 2:
					tall = true
		if dmask == 0 or (body_hold and tall):
			continue
		var plates := letter_plates[letter]
		if plates != 0 and (plates & ~plate_latch_mask) == 0:
			continue   # лише плити з фіксацією: натиснув раз — відчинено назавжди
		var tabs: Array = [null, null]
		for b in 2:
			var csr := _rel_csr(b, CSR_LB, rel_vmax, dmask)
			tabs[b] = _rel_bfs(csr, {}, PackedInt32Array(), _rel_targets[b][0])
		var places := PackedInt32Array()
		var np := PackedInt32Array()
		for p in n_plates:
			if (plates & (1 << p)) and not (plate_latch_mask & (1 << p)):
				np.append(plate_cell[p])
				places.append(plate_cell[p])
		for c in N:
			if door_at[c] >= 0 and (dmask & (1 << door_at[c])):
				places.append(c)
		var solo := false
		for last in 2:
			var other := 1 - last
			var far := PackedByteArray()
			far.resize(np.size())
			var adj := PackedByteArray()
			adj.resize(np.size())
			var tab_o: PackedInt32Array = tabs[other]
			for i in np.size():
				far[i] = 1 if floor_ok[other][np[i]] and tab_o[np[i]] < H_INF else 0
				for d in n_doors:
					if (dmask & (1 << d)) and absi(door_x[d] - cx[np[i]]) == 1 and cy[np[i]] >= door_y0[d] and cy[np[i]] < door_y0[d] + door_h[d]:
						adj[i] = 1
			if np.size() == 1 and (far[0] or adj[0]):
				solo = true
			elif np.size() == 2 and ((far[0] and adj[1]) or (far[1] and adj[0])):
				solo = true
		if solo:
			continue
		_m_letters.append(letter)
		_m_doors[letter] = dmask
		_m_places[letter] = places
		_m_tabs[letter] = tabs


## Маска літер обов'язкових дверей стану: хтось із героїв мусить їх пройти (без них вихід недосяжний навіть у
## найслабшому послабленні), а предметів, що можуть без платних дій лежати на їхніх плитах чи в прорізах, немає.
## Останнє проходження цих дверей (хоч би хто йшов) потребує тримача: напарник, що вже не повертається, на дальній плиті
## чи власна плита поруч не допоможуть (_build_mandatory). Кожна така літера — окреме місце, куди якась платна дія має
## покласти предмет.
func _mandatory(st: PackedInt32Array, cfg: RelCfg) -> int:
	var mm := 0
	for letter in _m_letters:
		var covered := false
		for qv in cfg.cells:
			if _m_places[letter].has(qv >> 3):
				covered = true
				break
		if covered:
			continue
		var tabs: Array = _m_tabs[letter]
		if _h_at(tabs[HEAVY], st[S_HEAVY]) >= H_INF or _h_at(tabs[LIGHT], st[S_LIGHT]) >= H_INF:
			mm |= 1 << letter
	return mm


## Чи веде падіння з клітинки c за низ карти (прірва), хоч би й крізь відчинені двері.
func _fall_entries_out(c: int) -> bool:
	var i := _fall_off[c]
	while true:
		var fk := _fall_flat[i + 1]
		if fk == 3:
			return true
		if fk == 0:
			return false
		i += 3
	return false


## Скільки вільних (не твердих) клітинок над c у стовпчику.
func _col_free(c: int) -> int:
	var n := 0
	var y := cy[c] - 1
	while y >= 0 and not _solid_static(cx[c], y):
		n += 1
		y -= 1
	return n


func _rel_add(b: int, src: int, dst: int, cls: int, cost: int, v: int, dm: int, aux: int) -> void:
	# Двері, у прорізі яких герой уже стоїть, він тримає сам
	dm &= ~f_open[b][src]
	var e := _rel_src[b].size()
	_rel_src[b].append(src)
	_rel_dst[b].append(dst)
	_rel_cls[b].append(cls)
	_rel_cost[b].append(cost)
	_rel_v[b].append(v)
	_rel_dm[b].append(dm)
	if cls != REL_LAUNCH_OBJ and v > 0 and dm != 0 and _rel_shared(src, dm):
		aux = 1
	_rel_aux[b].append(aux)
	if v > 0:
		var lst: PackedInt32Array = _rel_stack_e[b][src]
		lst.append(e)
		_rel_stack_e[b][src] = lst
	if cls == REL_LAUNCH_OBJ:
		_rel_lobj_e[b].append(e)


## Стос у c може сам тримати двері з маски dm: c — плита їхньої літери або проріз.
func _rel_shared(c: int, dm: int) -> bool:
	for d in n_doors:
		if not (dm & (1 << d)):
			continue
		if door_at[c] == d or (plate_at[c] >= 0 and plate_letter[plate_at[c]] == door_letter[d]):
			return true
	return false


## Ребра послаблення з клітинки підлоги c героя b.
func _rel_cell(b: int, c: int) -> void:
	var x := cx[c]
	var y := cy[c]
	var own := ledge_heavy if b == HEAVY else ledge_light
	var kind := K_HEAVY if b == HEAVY else K_LIGHT
	# Власний стрибок: з підлоги і зі стосу з v предметів (предмети в c, c − W, …; герой над ними)
	for v in range(0, rel_vmax + 1):
		if v > 0 and not _rel_stack_ok(b, x, y, v):
			break
		var g := _gen_relaxed(kind, b, own, x, y - v)
		for k in range(0, g.size(), 2):
			if g[k] == OUT:
				_rel_out_v[b][c] = mini(_rel_out_v[b][c], v)
			elif floor_ok[b][g[k]] and g[k] != c:
				_rel_add(b, c, g[k], REL_MOVE, 0, v, g[k + 1], 0)
	if b == LIGHT:
		for v in range(0, rel_vmax + 1):
			# Основа — важкий у c (на v предметах), легкий стартує з його голови
			if (v == 0 and floor_ok[HEAVY][c]) or (v > 0 and _rel_stack_ok(HEAVY, x, y, v)):
				_rel_gen_add(LIGHT, c, K_PYRAMID, ledge_pyramid - 1, x, y - v - 1, REL_TRANS, 1, v)
				_rel_gen_add(LIGHT, c, K_BUMP_HEAD, ledge_bump_head - 1, x, y - v - 1, REL_TRANS, 1, v)
				if zone_throw[c]:
					_rel_gen_add(LIGHT, c, K_THROW, ReachTable.throw_rise(0) - 1, x, y - v - 1, REL_TRANS, 1, v)
			# Удар пузом із землі: легкий сам у c (на v предметах)
			if v == 0 or _rel_stack_ok(LIGHT, x, y, v):
				_rel_gen_add(LIGHT, c, K_BUMP_GROUND, ledge_bump_ground, x, y - v, REL_TRANS, 1, v)
		_rel_mount(LIGHT, c)
	else:
		# Батіг: важкий летить, як у _whip_flight, — угору у своєму стовпчику не вище за уступ батога, убік до
		# клітинки поруч із легким, далі падає (з підлоги чи зі стосу у c)
		var up := whip_ledge + (1 if permissive else 0)
		for v in range(0, rel_vmax + 1):
			if v > 0 and not _rel_stack_ok(HEAVY, x, y, v):
				break
			_rel_gen_add(HEAVY, c, K_WHIP, up, x, y - v, REL_TRANS, 1, v)
	if edge_at[c] >= 0:
		_rel_launch(b, c)


## Ребра дошки з краю c: від героїв — ярусами ціни (падіння напарника з найвищої точки над піднятим краєм і ритм:
## rock_cost за циклами), від предмета — за висотою падіння F на піднятий край.
func _rel_launch(b: int, c: int) -> void:
	var x := cx[c]
	var y := cy[c]
	var raised := edge_at[c] ^ 1
	var col := 0
	for e in _side_cells[raised]:
		col = maxi(col, _col_free(e))
	var tol := ReachTable.PERMISSIVE_TOL if permissive else 0.0
	_launch_steer = ReachTable.LAUNCH_STEER_LIGHT if b == LIGHT else ReachTable.LAUNCH_STEER_HEAVY
	var seen := PackedInt32Array()
	var duo: Array = ReachTable.value("seesaw.duo.light" if b == LIGHT else "seesaw.duo.heavy")
	var h := ReachTable.hero_drop_height(float(col), b == LIGHT)
	var n := 0
	for tier in range(1, 5):
		while n < duo.size() and ReachTable.rock_cost(n + 1) <= tier:
			h = maxf(h, float(duo[n]))
			n += 1
		var g := _gen_relaxed(K_LAUNCH, b, floori(h + tol), x, y)
		for k in range(0, g.size(), 2):
			if g[k] >= 0 and floor_ok[b][g[k]] and g[k] != c and not _rel_seen(seen, g[k], g[k + 1]):
				seen.append_array([g[k], g[k + 1]])
				_rel_add(b, c, g[k], REL_LAUNCH, tier, 0, g[k + 1], 0)
	seen.clear()
	for f in range(1, col):
		var hf := ReachTable.crate_drop_height(float(f), b == LIGHT)
		var g := _gen_relaxed(K_LAUNCH, b, floori(hf + tol), x, y)
		for k in range(0, g.size(), 2):
			if g[k] >= 0 and floor_ok[b][g[k]] and g[k] != c and not _rel_seen(seen, g[k], g[k + 1]):
				seen.append_array([g[k], g[k + 1]])
				_rel_add(b, c, g[k], REL_LAUNCH_OBJ, 0, 0, g[k + 1], raised * (_f_max + 1) + f)
	_launch_steer = 0


func _rel_seen(seen: PackedInt32Array, l: int, dm: int) -> bool:
	for k in range(0, seen.size(), 2):
		if seen[k] == l and (seen[k + 1] & ~dm) == 0:
			return true
	return false


func _rel_gen_add(b: int, c: int, kind: int, kmax: int, x: int, y0: int, cls: int, cost: int, v: int) -> void:
	if y0 < 0 or _solid_static(x, y0):
		return
	var g := _gen_relaxed(kind, b, kmax, x, y0)
	for k in range(0, g.size(), 2):
		if g[k] >= 0 and floor_ok[b][g[k]] and g[k] != c:
			_rel_add(b, c, g[k], cls, cost, v, g[k + 1], 0)


## Стос із v предметів у c (стовпчик x, від рядка y вгору) і герой b над ним вміщаються.
func _rel_stack_ok(b: int, x: int, y: int, v: int) -> bool:
	for k in v:
		if _solid_static(x, y - k):
			return false
	return not _solid_static(x, y - v) and (b == LIGHT or not _solid_static(x, y - v - 1))


## Герой mover може стати на голову основи в c з сусідньої клітинки (±2, ±1 ряд, без стіни на висоті голови):
## ребро ціною 0 до c, звідки в графі mover виходять ребра спільних дій.
func _rel_mount(mover: int, c: int) -> void:
	var hy := cy[c] - 1
	for dy in range(-1, 2):
		for dx in range(-2, 3):
			if dx == 0 and dy == 0:
				continue
			var x := cx[c] + dx
			var y := cy[c] + dy
			if x < 0 or x >= W or y < 0 or y >= H:
				continue
			var u := y * W + x
			if not floor_ok[mover][u]:
				continue
			var ok := true
			var dm := 0
			var s := signi(cx[c] - x)
			var xx := x
			while xx != cx[c] and ok:
				xx += s
				if _solid_static(xx, hy) or (mover == HEAVY and _solid_static(xx, hy - 1)):
					ok = false
				else:
					# Двері на висоті голови між ними: крізь зачинені не залізти
					dm |= maxi(0, _rel_clear(mover, xx, hy))
			if ok:
				_rel_add(mover, u, c, REL_MOVE, 0, 0, dm, 0)


## Маска дверей, які зайняло б тіло в (x, y), або -1 — тверде (низ карти прохідний).
func _rel_clear(body: int, x: int, y: int) -> int:
	if x < 0 or x >= W or y < 0:
		return -1
	if y >= H:
		return 0
	var c := y * W + x
	if base[c] == LevelData.SOLID:
		return -1
	var m := (1 << door_at[c]) if door_at[c] >= 0 else 0
	if body == HEAVY:
		if y - 1 < 0:
			return -1
		var u := c - W
		if base[u] == LevelData.SOLID:
			return -1
		if door_at[u] >= 0:
			m |= 1 << door_at[u]
	return m


## Приземлення траєкторій виду kind від (x0, y0) у послабленні: [клітинка, маска дверей, ...] (OUT — за низ карти).
## Двері й афіші прохідні (крізь двері — їхній біт у масці), приземлитися можна на будь-які по дорозі вниз.
func _gen_relaxed(kind: int, body: int, kmax: int, x0: int, y0: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var rise := 0
	for k in range(0, kmax + 1):
		if k > 0:
			var m := _rel_clear(body, x0, y0 - k)
			if m < 0:
				break
			rise |= m
		var a := y0 - k
		var jup := _jupper(kind, k)
		for s: int in [-1, 1]:
			var hm := rise
			for j in range(1, jup + 1):
				var x := x0 + s * j
				var m2 := _rel_clear(body, x, a)
				if m2 < 0:
					break
				hm |= m2
				var i := _fall_off[a * W + x]
				var fm := hm
				while true:
					var yy := _fall_flat[i]
					var fk := _fall_flat[i + 1]
					var idx := _fall_flat[i + 2]
					i += 3
					if fk == 3:
						_rel_put(out, OUT, 0)
						break
					var l := yy * W + x
					if j <= _jmax(kind, k, y0 - yy):
						_rel_put(out, l, fm | f_open[body][l])
					if fk == 0:
						break
					if fk == 1:
						fm |= 1 << idx
	return out


## Додає [клітинка, маска], якщо немає такої самої клітинки з меншою (підмножиною) маскою.
func _rel_put(out: PackedInt32Array, l: int, dm: int) -> void:
	for k in range(0, out.size(), 2):
		if out[k] == l and (out[k + 1] & ~dm) == 0:
			return
	out.append_array([l, dm])


## Потреба ребра в нових предметах при масці вільних дверей free (без дошки від предмета).
func _rel_need(b: int, e: int, v: int, free: int) -> int:
	var dn := 1 if (_rel_dm[b][e] & ~free) != 0 else 0
	if _rel_aux[b][e] == 1:
		return maxi(v, dn)
	return v + dn


## Зворотні ребра (CSR) графа: [first, джерела, ціни, клітинки падіння за низ карти].
## CSR_LB: стоси до r скрізь, двері прохідні (крім маски free — для обов'язкових дверей), дошка безкоштовна. CSR_STRICT: без стосів, двері — лише free,
## дошка від героїв за ярусами. CSR_R: ребра з потребою ≤ r при вільних дверях free, дошка від героїв за ярусами
## (дошка від предмета й стоси в розкладці — додаткові ребра RelCfg).
func _rel_csr(b: int, mode: int, r: int, free: int) -> Array:
	var key := PackedInt32Array([b, mode, r, free])
	if _csr_cache.has(key):
		return _csr_cache[key]
	var src := _rel_src[b]
	var dst := _rel_dst[b]
	var cls := _rel_cls[b]
	var cst := _rel_cost[b]
	var vv := _rel_v[b]
	var n := src.size()
	var cost := PackedInt32Array()
	cost.resize(n)
	var first := PackedInt32Array()
	first.resize(N + 1)
	for e in n:
		var cc := -1
		match mode:
			CSR_LB:
				if vv[e] <= r and (_rel_dm[b][e] & free) == 0:
					cc = 0 if cls[e] == REL_LAUNCH or cls[e] == REL_LAUNCH_OBJ else cst[e]
			CSR_STRICT:
				if vv[e] == 0 and cls[e] != REL_LAUNCH_OBJ and (_rel_dm[b][e] & ~free) == 0:
					cc = cst[e]
			CSR_R:
				if cls[e] != REL_LAUNCH_OBJ and _rel_need(b, e, vv[e], free) <= r:
					cc = cst[e]
		cost[e] = cc
		if cc >= 0:
			first[dst[e] + 1] += 1
	for c in N:
		first[c + 1] += first[c]
	var fl := PackedInt32Array()
	var fc := PackedInt32Array()
	fl.resize(first[N])
	fc.resize(first[N])
	var p := first.duplicate()
	for e in n:
		if cost[e] >= 0:
			fl[p[dst[e]]] = src[e]
			fc[p[dst[e]]] = cost[e]
			p[dst[e]] += 1
	var outs := PackedInt32Array()
	var vo := r if mode != CSR_STRICT else 0
	for c in N:
		if _rel_out_v[b][c] <= vo:
			outs.append(c)
	var res := [first, fl, fc, outs]
	_csr_cache[key] = res
	return res


## Зворотний пошук від цілей (черги за ціною, ціни ребер 0–4): скільки значущих кроків щонайменше до цілі з кожної
## клітинки. extra — додаткові зворотні ребра (ціль → [джерело, ціна, ...]), extra_out — додаткові клітинки
## падіння за низ карти. Падіння в прірву — на напарника будь-куди: щонайбільше 1.
func _rel_bfs(csr: Array, extra: Dictionary, extra_out: PackedInt32Array, targets: PackedInt32Array) -> PackedInt32Array:
	var first: PackedInt32Array = csr[0]
	var fl: PackedInt32Array = csr[1]
	var fc: PackedInt32Array = csr[2]
	var out_cells: PackedInt32Array = csr[3]
	var dist := PackedInt32Array()
	dist.resize(N)
	dist.fill(H_INF)
	var buckets: Array[PackedInt32Array] = []
	buckets.resize(REL_LEVEL_MAX + 6)
	for t in targets:
		if dist[t] > 0:
			dist[t] = 0
			buckets[0].append(t)
	if targets.size() > 0:
		for c in out_cells:
			if dist[c] > 1:
				dist[c] = 1
				buckets[1].append(c)
		for c in extra_out:
			if dist[c] > 1:
				dist[c] = 1
				buckets[1].append(c)
	var has_x := extra.size() > 0
	for level in REL_LEVEL_MAX + 1:
		var i := 0
		while i < buckets[level].size():
			var c := buckets[level][i]
			i += 1
			if dist[c] != level:
				continue
			for k in range(first[c], first[c + 1]):
				var p := fl[k]
				var nd := level + fc[k]
				if dist[p] > nd:
					dist[p] = nd
					buckets[nd].append(p)
			if has_x and extra.has(c):
				var xs: PackedInt32Array = extra[c]
				for k in range(0, xs.size(), 2):
					var p := xs[k]
					var nd := level + xs[k + 1]
					if dist[p] > nd:
						dist[p] = nd
						buckets[nd].append(p)
	for c in N:
		if dist[c] > REL_LEVEL_MAX:
			dist[c] = H_INF
	return dist


## Маска дверей, які герой b проходить без нових предметів, коли предмети можуть бути в клітинках cells
## (клітинка × 8 + стос): легкий перелазить через важкого в прорізі заввишки ≥ 2 (важкий у дозвільному режимі
## проштовхує легкого); предмет у прорізі; плит без предметів не більше, ніж напарник і власна плита поруч.
func _door_free(b: int, cells: PackedInt32Array) -> int:
	var free := 0
	var push_through := permissive and body_hold and not (banned & BAN_PUSH_THROUGH)
	for d in n_doors:
		if body_hold and door_h[d] >= 2 and (b == LIGHT or push_through):
			free |= 1 << d
			continue
		var held := false
		for qv in cells:
			if door_at[qv >> 3] == d:
				held = true
		if held:
			free |= 1 << d
			continue
		var need := letter_plates[door_letter[d]]
		if need == 0:
			continue
		var uncovered := 0
		var adj := false
		for p in n_plates:
			if not (need & (1 << p)) or (plate_latch_mask & (1 << p)):
				continue
			var covered := false
			for qv in cells:
				if (qv >> 3) == plate_cell[p]:
					covered = true
			if covered:
				continue
			uncovered += 1
			var pc := plate_cell[p]
			if absi(door_x[d] - cx[pc]) == 1 and cy[pc] >= door_y0[d] and cy[pc] < door_y0[d] + door_h[d]:
				adj = true
		if uncovered <= 1 + (1 if adj else 0):
			free |= 1 << d
	return free


## Розкладка предметів стану (кеш): клітинки, де предмети лежать і куди впадуть по стовпчику (ящик, що може
## випасти за низ карти, — ще й дім), вільні двері, підйом предметів над дошками.
func _cfg_of(st: PackedInt32Array) -> RelCfg:
	var key := st.slice(S_BELL, S_BELL + 1)
	for i in n_crates:
		key.append(st[S_CRATES + i])
	var cfg: RelCfg = _cfg_cache.get(key)
	if cfg != null:
		return cfg
	cfg = RelCfg.new()
	cfg.cells = _cfg_cells(st, -2)
	for qv in cfg.cells:
		cfg.vc_max = maxi(cfg.vc_max, qv & 7)
	for b in 2:
		cfg.free[b] = _door_free(b, cfg.cells)
	var stride := _f_max + 1
	for oi in range(-1, n_crates):
		var wo := _cfg_cells(st, oi)
		cfg.free_wo.append(PackedInt32Array([_door_free(HEAVY, wo), _door_free(LIGHT, wo)]))
		var lf := PackedInt32Array()
		lf.resize(_side_cells.size() * stride)
		lf.fill(H_INF)
		var c := st[S_BELL] if oi < 0 else st[S_CRATES + oi]
		for side in _side_cells.size():
			for f in range(1, stride):
				var best := _lift(c, oi, side, f)
				if oi >= 0 and _has_pit:
					best = mini(best, 1 + _lift(crate_home[oi], oi, side, f))
				lf[side * stride + f] = best
		cfg.lift.append(lf)
	cfg.extra.resize(rel_rmax)
	cfg.tabs.resize(rel_rmax)
	for r in rel_rmax:
		cfg.extra[r] = [null, null]
		var per_b: Array = [[], []]
		for b in 2:
			var lst: Array = []
			lst.resize(_rel_targets[b].size())
			for k in lst.size():
				lst[k] = PackedInt32Array()
			per_b[b] = lst
		cfg.tabs[r] = per_b
	_cfg_cache[key] = cfg
	return cfg


## Клітинки розкладки (× 8 + стос), відсортовано; skip — предмет, якого не рахуємо (-1 гиря, i ящик, -2 — усі).
func _cfg_cells(st: PackedInt32Array, skip: int) -> PackedInt32Array:
	var cells := PackedInt32Array()
	var cnt := PackedInt32Array()
	for oi in range(-1, n_crates):
		var c := st[S_BELL] if oi < 0 else st[S_CRATES + oi]
		if c < 0 or oi == skip:
			continue
		var q := c
		while true:
			_cfg_bump(cells, cnt, q)
			if cy[q] + 1 >= H:
				if oi >= 0:
					_cfg_bump(cells, cnt, crate_home[oi])
				break
			if base[q + W] == LevelData.SOLID:
				break
			q += W
	var out := PackedInt32Array()
	for i in cells.size():
		var q := cells[i]
		var n := 0
		for j in cells.size():
			if cx[cells[j]] == cx[q] and cy[cells[j]] <= cy[q]:
				n += cnt[j]
		out.append(q * 8 + mini(n, 7))
	out.sort()
	return out


func _cfg_bump(cells: PackedInt32Array, cnt: PackedInt32Array, q: int) -> void:
	var i := cells.find(q)
	if i < 0:
		cells.append(q)
		cnt.append(1)
	else:
		cnt[i] += 1


## Скільки перенесень щонайменше, щоб предмет з клітинки c (oi = -1 — гиря, c < 0 — у руках) упав на бік side дошки
## з висоти ≥ f: уже висить над краєм — 0; гирю важкий заносить за одну дію; ящик батіг піднімає щонайбільше на
## whip_ledge рядків за раз (і хоч одна дія, щоб опинитися над краєм).
func _lift(c: int, oi: int, side: int, f: int) -> int:
	var best := H_INF
	for e in _side_cells[side]:
		var col := _col_free(e)
		if f > col - 1:
			continue
		var yt := cy[e] - 1 - f
		if c >= 0 and cx[c] == cx[e] and cy[c] <= yt and cy[c] >= cy[e] - col:
			return 0
		if oi < 0:
			best = mini(best, 1)
			continue
		if c < 0:
			continue
		var up := cy[c] - yt
		best = mini(best, 1 if up <= 0 else maxi(1, ceili(float(up) / float(whip_ledge))))
	return best


## Додаткові ребра графа A(r) розкладки cfg для тіла b: стоси в клітинках розкладки й дошка від предмета.
func _cfg_extra(cfg: RelCfg, r: int, b: int, mm := 0) -> Array:
	var ex: Variant = cfg.extra[r][b] if mm == 0 else cfg.m_extra.get(Vector3i(mm, r, b))
	if ex != null:
		return ex
	var xs := {}
	var xo := PackedInt32Array()
	var dm_add := _m_mask_doors(mm)
	var free := cfg.free[b] | dm_add
	for qv in cfg.cells:
		var q := qv >> 3
		var vc := qv & 7
		if _rel_out_v[b][q] > r and _rel_out_v[b][q] <= vc + r:
			xo.append(q)
		for e in _rel_stack_e[b][q]:
			if _rel_cls[b][e] == REL_LAUNCH_OBJ:
				continue
			var need := _rel_need(b, e, maxi(0, _rel_v[b][e] - vc), free)
			if need <= r:
				_rel_xadd(xs, _rel_dst[b][e], q, _rel_cost[b][e])
	# Дошка від предмета: предмет іде зі свого місця, тож двері рахуємо без нього
	for e in _rel_lobj_e[b]:
		var need := H_INF
		for o in cfg.lift.size():
			var lift := cfg.lift[o][_rel_aux[b][e]]
			if lift < H_INF:
				need = mini(need, lift + (1 if (_rel_dm[b][e] & ~(cfg.free_wo[o][b] | dm_add)) != 0 else 0))
		if need <= r:
			_rel_xadd(xs, _rel_dst[b][e], _rel_src[b][e], 0)
	if mm != 0:
		# Тримач на плиті чи в прорізі обов'язкових дверей може бути й сходинкою: там бюджет стосу ширший
		var nm := _popcount(mm)
		for letter in 4:
			if not (mm & (1 << letter)):
				continue
			for q in _m_places[letter]:
				if _rel_out_v[b][q] > r and _rel_out_v[b][q] <= r + nm:
					xo.append(q)
				for e in _rel_stack_e[b][q]:
					if _rel_cls[b][e] != REL_LAUNCH_OBJ and _rel_need(b, e, _rel_v[b][e], free) <= r + nm:
						_rel_xadd(xs, _rel_dst[b][e], q, _rel_cost[b][e])
	var res := [xs, xo]
	if mm == 0:
		cfg.extra[r][b] = res
	else:
		cfg.m_extra[Vector3i(mm, r, b)] = res
	return res


func _m_mask_doors(mm: int) -> int:
	var dm := 0
	for letter in 4:
		if mm & (1 << letter):
			dm |= _m_doors[letter]
	return dm


static func _popcount(x: int) -> int:
	var n := 0
	while x != 0:
		x &= x - 1
		n += 1
	return n


func _rel_xadd(xs: Dictionary, dst: int, src: int, cost: int) -> void:
	var lst: PackedInt32Array = xs.get(dst, PackedInt32Array())
	lst.append_array([src, cost])
	xs[dst] = lst


## Таблиця A(r) розкладки cfg для тіла b і цілі ti (кеш).
func _cfg_table(cfg: RelCfg, r: int, b: int, ti: int, mm := 0) -> PackedInt32Array:
	var mkey := Vector4i(mm, r, b, ti)
	var tab: PackedInt32Array = cfg.tabs[r][b][ti] if mm == 0 else cfg.m_tabs.get(mkey, PackedInt32Array())
	if tab.size() > 0:
		return tab
	cfg_built += 1
	var ex := _cfg_extra(cfg, r, b, mm)
	tab = _rel_bfs(_rel_csr(b, CSR_R, r, cfg.free[b] | _m_mask_doors(mm)), ex[0], ex[1], _rel_targets[b][ti])
	if mm == 0:
		cfg.tabs[r][b][ti] = tab
	else:
		cfg.m_tabs[mkey] = tab
	return tab


## Межа за таблицями: кожну зірку збирає хтось один; частка героя — найбільша з його відстаней (до виходу й до своїх
## зірок); кожна дія переносить не більше одного героя — частки додаються. tabs — [тіло][ціль]; або, якщо cfg задано,
## таблиці A(r) розкладки (рахуються ліниво).
func _rel_bound(st: PackedInt32Array, tabs: Array, cfg: RelCfg = null, r := 0, mm := 0) -> int:
	var hc := st[S_HEAVY]
	var lc := st[S_LIGHT]
	var hh := _h_at(_cfg_table(cfg, r, HEAVY, 0, mm) if cfg != null else tabs[HEAVY][0], hc)
	if hh >= H_INF:
		return H_INF
	var hl := _h_at(_cfg_table(cfg, r, LIGHT, 0, mm) if cfg != null else tabs[LIGHT][0], lc)
	if hl >= H_INF:
		return H_INF
	var sh := PackedInt32Array()
	var sl := PackedInt32Array()
	for si in star_cell.size():
		if st[S_STARS] & (1 << si):
			continue
		var a := _h_at(_cfg_table(cfg, r, HEAVY, 1 + si, mm) if cfg != null else tabs[HEAVY][1 + si], hc)
		var b := _h_at(_cfg_table(cfg, r, LIGHT, 1 + si, mm) if cfg != null else tabs[LIGHT][1 + si], lc)
		if a >= H_INF and b >= H_INF:
			return H_INF
		sh.append(a)
		sl.append(b)
	var k := sh.size()
	if k == 0:
		return hh + hl
	if k > 10:
		# Забагато зірок для перебору розподілу: слабша межа
		var m := hh + hl
		for j in k:
			m = maxi(m, mini(sh[j], sl[j]))
		return m
	var best := H_INF
	for mask in 1 << k:
		var mh := hh
		var ml := hl
		for j in k:
			if mask & (1 << j):
				mh = maxi(mh, sh[j])
			else:
				ml = maxi(ml, sl[j])
		best = mini(best, mh + ml)
	return best


## Нижня межа значущих кроків до цілі зі стану (A*). H_INF — ціль недосяжна навіть у послабленні.
func heuristic(st: PackedInt32Array) -> int:
	# Найслабша межа: стоси будь-які, двері прохідні, дошка безкоштовна — нижче за неї жодне r + A(r)
	var lb0 := _rel_bound(st, rel_k[rel_vmax])
	if lb0 >= H_INF:
		return H_INF
	var cfg: RelCfg = null
	var bm := 0
	if _m_letters.size() > 0:
		cfg = _cfg_of(st)
		var mm := _mandatory(st, cfg)
		if mm != 0:
			# Обов'язкові двері: nm окремих місць для тримачів, решта бюджету r — на стоси, двері й дошку
			var nm := _popcount(mm)
			bm = rel_rmax + nm + lb0
			for r in rel_rmax:
				if nm + r + lb0 >= bm:
					break
				if r + nm + _rel_bound(st, rel_k[mini(rel_vmax, r + nm + cfg.vc_max)]) >= bm:
					continue
				bm = mini(bm, nm + r + _rel_bound(st, [], cfg, r, mm))
	# A(0) не більша за межу без предметів — якщо та дорівнює lb0, більшого не вийде
	if _rel_bound(st, rel_strict) <= lb0:
		return maxi(lb0, bm)
	if cfg == null:
		cfg = _cfg_of(st)
	# Заклинювання (дозвільний) переносить кілька предметів однією дією — тоді «нових місць ≤ r» не тримається,
	# і після першого перенесення беремо найслабшу межу
	var r_cap := 1 if permissive and locks.size() > 0 and not (banned & BAN_WEDGE) else rel_rmax
	var best := r_cap + lb0
	for r in r_cap:
		if r + lb0 >= best or best <= bm:
			break
		if r > 0 and r + _rel_bound(st, rel_k[mini(rel_vmax, r + cfg.vc_max)]) >= best:
			continue
		best = mini(best, r + _rel_bound(st, [], cfg, r))
	return maxi(best, bm)


## Значення в клітинці; герой на предметі — як на клітинці під предметом (ще нижче — 0, безпечно).
func _h_at(d: PackedInt32Array, c: int) -> int:
	if c < 0:
		return 0
	var q := c
	while q < N:
		if floor_ok[HEAVY][q] or floor_ok[LIGHT][q]:
			return d[q]
		q += W
	return 0


## Шлюзи: двері однієї літери, однакової висоти, поруч (камери ≤ LOCK_GAP_MAX), щонайменше дві брами.
func _build_locks() -> void:
	lock_cell.resize(N)
	var used := PackedByteArray()
	used.resize(n_doors)
	for d in n_doors:
		if used[d]:
			continue
		var group := PackedInt32Array([d])
		used[d] = 1
		var last := d
		for e in range(d + 1, n_doors):
			if used[e] or door_letter[e] != door_letter[d] or door_y0[e] != door_y0[d] or door_h[e] != door_h[d]:
				continue
			if door_x[e] - door_x[last] <= LOCK_GAP_MAX + 1 and door_x[e] > door_x[last]:
				group.append(e)
				used[e] = 1
				last = e
		if group.size() >= 2:
			locks.append(group)
			# Брами й камери шлюзу: тримати одну браму марно (інші зачиняться), у камері — пастка
			for y in range(door_y0[d], door_y0[d] + door_h[d]):
				for x in range(door_x[group[0]], door_x[group[group.size() - 1]] + 1):
					lock_cell[y * W + x] = 1


func _build_start() -> void:
	var st := PackedInt32Array()
	st.resize(S_CRATES + n_crates)
	for b in 2:
		var s: Vector2 = level.spawns[b]
		st[b] = int(s.y / LevelData.TILE) * W + int(s.x / LevelData.TILE)
		spawn_cell[b] = st[b]
	var kb := bell_cell
	st[S_BELL] = kb.y * W + kb.x if kb.x >= 0 else BELL_HELD
	for i in n_crates:
		st[S_CRATES + i] = crate_home[i]
	var out: Array = []
	_settle(st, 0, out)
	start_state = out[0][0] if out.size() > 0 else st


# === Стан і двері ================================================================

func objs_of(st: PackedInt32Array) -> PackedInt32Array:
	var o := PackedInt32Array()
	if st[S_BELL] >= 0:
		o.append(st[S_BELL])
	for i in n_crates:
		if st[S_CRATES + i] >= 0:
			o.append(st[S_CRATES + i])
	return o


func _has_obj(st: PackedInt32Array, c: int) -> bool:
	if st[S_BELL] == c:
		return true
	for i in n_crates:
		if st[S_CRATES + i] == c:
			return true
	return false


## Натиснуті плити (маска): зафіксовані, герої, гиря, ящики. exclude — герой, якого не рахуємо.
func pressed(st: PackedInt32Array, exclude: int) -> int:
	var m := st[S_LATCH]
	for i in n_plates:
		var c := plate_cell[i]
		if (exclude != HEAVY and st[S_HEAVY] == c) or (exclude != LIGHT and st[S_LIGHT] == c) or _has_obj(st, c):
			m |= 1 << i
	return m


func _letter_ok(pressed_mask: int, letter: int) -> bool:
	var need := letter_plates[letter]
	return need != 0 and (pressed_mask & need) == need


func _occupies(st: PackedInt32Array, who: int, d: int) -> bool:
	var c := st[who]
	if c < 0:
		return false
	if door_at[c] == d:
		return true
	return who == HEAVY and c >= W and door_at[c - W] == d


func _obj_in_door(st: PackedInt32Array, d: int) -> bool:
	if st[S_BELL] >= 0 and door_at[st[S_BELL]] == d:
		return true
	for i in n_crates:
		var c := st[S_CRATES + i]
		if c >= 0 and door_at[c] == d:
			return true
	return false


## Відчинені двері для всіх (предмети, падіння): плити або будь-хто в прорізі.
func open_global(st: PackedInt32Array) -> int:
	var pm := pressed(st, -1)
	var open := 0
	for d in n_doors:
		if _letter_ok(pm, door_letter[d]) or _obj_in_door(st, d) or _occupies(st, HEAVY, d) or _occupies(st, LIGHT, d):
			open |= 1 << d
	return open


## Які двері може пройти герой mover: власну вагу на плиті не рахуємо (зійде — двері зачиняться),
## крім кроку з плити просто в сусідній проріз; легкий перелазить через важкого в прорізі заввишки ≥ 2;
## важкий через легкого в прорізі не проходить (див. дію «проштовхнути»).
func open_for(st: PackedInt32Array, mover: int) -> int:
	var pm := pressed(st, mover)
	var own_plate := plate_at[st[mover]] if st[mover] >= 0 else -1
	var open := 0
	for d in n_doors:
		var letter := door_letter[d]
		var is_open := _letter_ok(pm, letter) or _obj_in_door(st, d) or _occupies(st, mover, d)
		if not is_open and body_hold and _occupies(st, 1 - mover, d) and mover == LIGHT and door_h[d] >= 2:
			is_open = true
		if not is_open and own_plate >= 0 and plate_letter[own_plate] == letter \
				and _letter_ok(pm | (1 << own_plate), letter) and absi(door_x[d] - cx[plate_cell[own_plate]]) == 1 \
				and cy[plate_cell[own_plate]] >= door_y0[d] and cy[plate_cell[own_plate]] < door_y0[d] + door_h[d]:
			is_open = true
		if is_open:
			open |= 1 << d
	return open


## Опора під предметом у клітинці c (без самого предмета).
func _obj_supported(st: PackedInt32Array, c: int, open: int) -> bool:
	if cy[c] + 1 >= H:
		return false
	var s := c + W
	var t := base[s]
	if t == LevelData.SOLID:
		return true
	if t == LevelData.DOOR and (open >> door_at[s]) & 1 == 0:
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
		if body == HEAVY and not _cell_c(cx[c], cy[c] - 1, open, torn, objs, false) and st[S_BELL] != c + W:
			return false
		return true
	if floor_ok[body][c]:
		return (f_open[body][c] & ~open) == 0 and (f_closed[body][c] & open) == 0 \
				and (f_torn[body][c] & ~torn) == 0 and (f_intact[body][c] & torn) == 0
	return false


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
	if t == LevelData.DOOR and (open >> door_at[c]) & 1 == 0:
		return false
	if t == LevelData.POSTER and (torn >> poster_at[c]) & 1 == 0:
		if not tear:
			return false
		_acc_pm |= 1 << poster_at[c]
	if objs.has(c):
		return false
	return true


func _clear_c(body: int, x: int, y: int, open: int, torn: int, objs: PackedInt32Array, bell: int, tear: bool) -> bool:
	if not _cell_c(x, y, open, torn, objs, tear):
		return false
	if body == HEAVY and not _cell_c(x, y - 1, open, torn, objs, tear):
		# Важкий на гирі: гиря 14/16 тайла, тож над нею вистачає одного ряду (18 + 14 = 32)
		if bell < 0 or bell != (y + 1) * W + x:
			return false
	return true


## Приземлення траєкторій виду kind від (x0, y0) у конкретному світі: [[клітинка, розірвані афіші], ...].
func gen_concrete(kind: int, body: int, kmax: int, x0: int, y0: int, open: int, torn: int,
		objs: PackedInt32Array, bell: int) -> Array:
	var ck := PackedInt32Array([kind, body, kmax, x0, y0, open, torn, bell, _launch_steer])
	ck.append_array(objs)
	if _conc_cache.has(ck):
		return _conc_cache[ck]
	var out := _gen_concrete_raw(kind, body, kmax, x0, y0, open, torn, objs, bell)
	_conc_cache[ck] = out
	return out


func _gen_concrete_raw(kind: int, body: int, kmax: int, x0: int, y0: int, open: int, torn: int,
		objs: PackedInt32Array, bell: int) -> Array:
	var out: Array = []
	var tear := kind == K_THROW or kind == K_BUMP_GROUND or kind == K_BUMP_HEAD
	var seen := {}
	var rise_pm := 0
	for k in range(0, kmax + 1):
		if k > 0:
			_acc_pm = 0
			if not _clear_c(body, x0, y0 - k, open, torn, objs, bell, tear):
				break
			rise_pm |= _acc_pm
		var a := y0 - k
		var jup := _jupper(kind, k)
		for s: int in [-1, 1]:
			var pm := rise_pm
			for j in range(1, jup + 1):
				var x := x0 + s * j
				_acc_pm = 0
				if not _clear_c(body, x, a, open, torn | pm, objs, bell, tear):
					break
				pm |= _acc_pm
				var l := _land(x, a, open, torn | pm, objs, bell)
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
	var wk := PackedInt32Array([body, open, torn, st[S_BELL]])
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
	var bell := st[S_BELL]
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
				_adj_build(wa, st, body, c, open, torn, objs, bell, t)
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
				var hit := false
				for res: Array in gen_concrete(t.kind, body, t.kmax, cx[v], cy[v], open, torn, objs, bell):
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
		objs: PackedInt32Array, bell: int, t: TrajTable) -> void:
	var f0 := wa.flat.size()
	wa.first[c] = f0
	_mark_gen += 1
	if _mark.size() < N:
		_mark.resize(N)
	var g := _mark_gen
	if t.first[c] >= 0 and floor_ok[body][c]:
		var y0 := cy[c]
		for ti in range(t.first[c], t.first[c] + t.count[c]):
			if (t.tdm[ti] & ~open) != 0 or (t.tpm[ti] & ~torn) != 0:
				continue
			if objs.size() > 0 and _path_blocked(t, ti, objs, cx[c], cy[c]):
				continue
			var l := _land(t.tx[ti], t.ta[ti], open, torn, objs, bell)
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
		for res: Array in gen_concrete(t.kind, body, t.kmax, cx[c], cy[c], open, torn, objs, bell):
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
	if body == HEAVY and not _cell_c(cx[l], cy[l] - 1, open, torn, objs, false) and st[S_BELL] != l + W:
		return false
	return true


# === Осідання стану ==============================================================

## Після дії: плити «на один раз», двері, падіння предметів (люки, дошка), падіння героїв, зірки.
## Підкидання дошкою розгалужує стан (куди долетів герой) — out отримує [стан, прапорці].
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
			# Предмети без опори падають
			for oi in range(-1, n_crates):
				var idx := S_BELL if oi < 0 else S_CRATES + oi
				var c := st[idx]
				if c < 0 or _obj_supported(st, c, open):
					continue
				var below := c + W
				if cy[c] + 1 < H and base[below] == LevelData.DOOR:
					flags |= F_HATCH
				var others := objs_of(st)
				others.remove_at(others.find(c))
				var l := _land(cx[c], cy[c], open, st[S_TORN], others, -1)
				changed = true
				if l == OUT:
					flags |= F_OUT
					if oi < 0:
						st[idx] = BELL_HELD
					else:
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
				var l := _land(cx[c], cy[c], open, st[S_TORN], objs_of(st), st[S_BELL])
				if l == c or _has_obj(st, c) or (b == HEAVY and c >= W and _has_obj(st, c - W)):
					# Предмет у клітинці героя (поклали чи впав на нього) або герой застряг: модель такого стану не
					# описує — відкидаємо гілку, а не віддаємо неосілий стан
					invalid = true
					break
				if l == OUT:
					var p := st[1 - b]
					st[b] = p if hero_can_stand(st, b, p, open) else spawn_cell[b]
				elif l >= 0:
					st[b] = l
				changed = true
				break
			if invalid:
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
	for res: Array in gen_concrete(K_LAUNCH, body, ledge, cx[start], cy[start], open, st[S_TORN], objs_of(st), st[S_BELL]):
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
	for res: Array in gen_concrete(K_LAUNCH, body, ledge, cx[start], cy[start], open, st[S_TORN], objs_of(st), st[S_BELL]):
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


## Чи важить зараз, що герой стоїть саме тут: плита (ще не зафіксована), проріз дверей, які можуть
## зачинитися, край дошки. Інакше позиція зводиться до області.
func pin_relevant(st: PackedInt32Array, b: int, c: int) -> bool:
	if not pin[b][c]:
		return false
	if edge_at[c] >= 0:
		return true
	var pl := plate_at[c]
	if pl >= 0 and (st[S_LATCH] >> pl) & 1 == 0:
		return true
	var d := door_at[c] if door_at[c] >= 0 else (door_at[c - W] if b == HEAVY and c >= W else -1)
	if d < 0 or lock_cell[c]:
		return false
	# Двері, відчинені назавжди зафіксованими плитами, тримати не треба
	return not _letter_ok(st[S_LATCH], door_letter[d])


## Герой у брамі чи камері шлюзу виходить на ближчий бік, куди зараз може пройти (інакше — у пастці).
func _lock_exit(st: PackedInt32Array, b: int, c: int) -> int:
	for g in locks:
		var x0 := door_x[g[0]]
		var x1 := door_x[g[g.size() - 1]]
		var row := door_y0[g[0]] + door_h[g[0]] - 1
		if cx[c] < x0 or cx[c] > x1 or cy[c] != row:
			continue
		var left := row * W + x0 - 1
		var right := row * W + x1 + 1
		var r := reach_in(st, b, c, open_for(st, b))
		var order := [left, right] if cx[c] - x0 <= x1 - cx[c] else [right, left]
		for o: int in order:
			if r.vis[o]:
				return o
	return c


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
		if c >= 0 and lock_cell[c]:
			c = _lock_exit(st, b, c)
			st[b] = c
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
		if st[S_BELL] >= 0 and fp[st[S_BELL]]:
			objs.append(st[S_BELL])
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
	s0[S_BELL] = NONE
	for i in n_crates:
		s0[S_CRATES + i] = NONE
	s0[1 - b] = NONE
	return s0


func settle_new(st: PackedInt32Array, flags: int) -> Array:
	var out: Array = []
	_settle(st, flags, out)
	return out


# === Ціль ========================================================================

func is_goal(st: PackedInt32Array) -> bool:
	if st[S_STARS] != all_stars:
		return false
	for first in 2:
		var r1 := reach_of(st, first)
		for e in exit_list[first]:
			if not r1.vis[e]:
				continue
			var s2 := st.duplicate()
			s2[first] = e
			# Не лише перша клітинка виходу: інша може бути плитою чи прорізом і відчинити двері напарнику
			var r2 := reach_of(s2, 1 - first)
			for e2 in exit_list[1 - first]:
				if r2.vis[e2]:
					return true
	return false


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


## Допоміжна клітинка: опора піраміди чи кидка, звідки летів важкий під батогом (-4 — немає).
static func act_aux(a: int) -> int:
	return ((a >> 40) & 0xFFFF) - 4


## Предмети в коді дії: -1 нічого, 0 важкий, 1 легкий, 2 гиря, 3+i ящик i.
const OBJ_BELL := 2
const OBJ_CRATE := 3


# === Наступники ==================================================================

## Усі наступники стану: [[стан, ціна, код дії], ...]. Порядок генерації детермінований.
func successors(st: PackedInt32Array) -> Array:
	var out: Array = []
	_cur_pre = st
	var rh := reach_of(st, HEAVY)
	var rl := reach_of(st, LIGHT)
	var combos := _combos(st, rh, rl)
	_succ_moves(st, HEAVY, rh, out)
	_succ_moves(st, LIGHT, rl, out)
	if permissive and body_hold and not (banned & BAN_PUSH_THROUGH):
		_succ_push_through(st, out)
	_succ_bell(st, rh, out)
	if not (banned & BAN_PUSH):
		_succ_push(st, HEAVY, rh, out)
		_succ_push(st, LIGHT, rl, out)
	if not (banned & BAN_WHIP):
		_succ_whip(st, rh, rl, out)
	# Дії, після яких обидва герої стоять у нових клітинках, залежать лише від решти стану й досяжностей
	# (не від того, де саме герої стояли) — кешуємо готові наступники за цим ключем; порядок той самий.
	var ck := st.slice(S_BELL)
	ck.append_array([rh.id, rl.id])
	for cmb: Array in combos:
		ck.append_array([(cmb[0] as Reach).id, (cmb[1] as Reach).id])
	ck.append(0)
	var grp: Array = _succ_cache.get(ck, [])
	if grp.is_empty() and not _succ_cache.has(ck):
		if not (banned & BAN_WHIP):
			_succ_whip_heavy(st, combos, rh, grp)
		if not (banned & BAN_PYRAMID):
			_succ_pyramid(st, combos, rh, rl, grp)
		if permissive:
			_succ_heavy_on_light(st, combos, rh, rl, grp)
		if allow_precision and not (banned & BAN_THROW):
			_succ_throw(st, combos, rh, rl, grp)
		_succ_cache[ck] = grp
	out.append_array(grp)
	if allow_precision and not (banned & BAN_BUMP):
		# Удар пузом із землі лишає важкого на місці — його клітинка в ключі
		ck[ck.size() - 1] = 1 + st[S_HEAVY]
		grp = _succ_cache.get(ck, [])
		if grp.is_empty() and not _succ_cache.has(ck):
			_succ_bump(st, combos, rh, rl, grp)
			_succ_cache[ck] = grp
		out.append_array(grp)
	ck[ck.size() - 1] = -1
	grp = _succ_cache.get(ck, [])
	if grp.is_empty() and not _succ_cache.has(ck):
		if not (banned & BAN_SEESAW) and seesaw_row.size() > 0:
			_succ_drop_launch(st, combos, grp)
			if allow_precision and not (banned & BAN_ROCK):
				_succ_rock(st, combos, grp)
		if not (banned & BAN_TELEPORT):
			_succ_teleport(st, rh, rl, grp)
		_succ_cache[ck] = grp
	out.append_array(grp)
	if permissive and not (banned & BAN_WEDGE):
		_succ_wedge(st, rh, rl, out)
	return out


## Кеш наступників, що не залежать від клітинок героїв (див. successors).
var _succ_cache := {}


## Узгоджені пари позицій для спільних дій: напарник стоїть, а я йду куди можу (з його допомогою),
## або обидва йдуть, не покладаючись одне на одного (плити й прорізи, які тримав напарник, не рахуємо).
## Кожен елемент — [досяжність важкого, досяжність легкого].
func _combos(st: PackedInt32Array, rh: Reach, rl: Reach) -> Array:
	# Якщо ніхто не стоїть на плиті чи в прорізі, напарник нічого не тримає: повні досяжності незалежні
	var helps := false
	for b in 2:
		var c := st[b]
		if c >= 0 and (plate_at[c] >= 0 or door_at[c] >= 0 or (b == HEAVY and c >= W and door_at[c - W] >= 0)):
			helps = true
	if not helps:
		return [[rh, rl]]
	var hi := reach_indep(st, HEAVY)
	var li := reach_indep(st, LIGHT)
	# Третій елемент — «незалежна» пара: кожен рахує двері без напарника (див. _succ_drop_launch)
	return [[rh, single(st[S_LIGHT])], [single(st[S_HEAVY]), rl], [hi, li, true]]


func reach_indep(st: PackedInt32Array, body: int) -> Reach:
	var s2 := st.duplicate()
	s2[1 - body] = NONE
	return reach_in(s2, body, st[body], open_for(s2, body))


var _single_cache := {}


## «Досяжність» з однієї клітинки (герой лишається, де стоїть).
func single(c: int) -> Reach:
	if _single_cache.has(c):
		return _single_cache[c]
	var r := Reach.new()
	r.vis.resize(N)
	if c >= 0:
		r.vis[c] = 1
		r.list.append(c)
	_reach_seq += 1
	r.id = _reach_seq
	r.unreached_done = true
	_single_cache[c] = r
	return r


func _emit(out: Array, st: PackedInt32Array, cost: int, kind: int, actor: int, obj: int, dest: int, flags: int,
		aux := -4) -> void:
	for r: Array in settle_new(st, flags):
		if (banned & BAN_OBJ_DOORWAY) and _obj_into_doorway(_cur_pre, r[0]):
			continue
		out.append([r[0], cost, act(kind, actor, obj, dest, r[1], aux)])


var _cur_pre := PackedInt32Array()


## Предмет опинився в прорізі одиночних дверей (висотою до 3), де його не було.
func _obj_into_doorway(pre: PackedInt32Array, post: PackedInt32Array) -> bool:
	for idx in range(S_BELL, S_BELL + 1):
		var c := post[idx]
		if c >= 0 and c != pre[idx] and door_at[c] >= 0 and not lock_cell[c] and door_h[door_at[c]] <= 3:
			return true
	for i in n_crates:
		var c := post[S_CRATES + i]
		if c >= 0 and c != pre[S_CRATES + i] and door_at[c] >= 0 and not lock_cell[c] and door_h[door_at[c]] <= 3:
			return true
	return false


func _succ_moves(st: PackedInt32Array, b: int, r: Reach, out: Array) -> void:
	var seen_scc := {}
	var stars := st[S_STARS]
	# Двері, відчинені назавжди (вони завжди й серед open_for), і світ без предметів — для «звідти можна повернутися»
	var latched := -1
	var bare := PackedInt32Array()
	var r0: Reach = null
	for c in r.list:
		if c == st[b]:
			continue
		var target := false
		var kind := A_MOVE
		if pin[b][c] and pin_relevant(st, b, c):
			target = true
		elif star_touch[b][c] & ~stars:
			target = true
			kind = A_STAR
		elif scc[b][c] >= 0 and floor_ok[b][c] and not pin[b][c] and not lock_cell[c] and not seen_scc.has(scc[b][c]):
			seen_scc[scc[b][c]] = true
			# Звідти можна повернутися — та сама позиція (досяжність однакова). Але лише якщо так буде й далі:
			# двері — тільки відчинені назавжди, а туди й назад — і з предметами, і без них. Інакше перехід окремий:
			# напарник може забрати предмет-сходинку (чи поставити предмет-перепону), і тоді важливо, з якого боку герой.
			# (Досяжність залежить від світу й старту, а не від клітинки героя в стані.)
			if latched < 0:
				latched = _latched_open(st)
				bare = _bare_world(st, b)
				r0 = reach_in(bare, b, st[b], latched)
			target = not reach_in(st, b, c, latched).vis[st[b]] or not r0.vis[c] \
					or not reach_in(bare, b, c, latched).vis[st[b]]
		if not target:
			continue
		var s2 := st.duplicate()
		s2[b] = c
		_emit(out, s2, 0, kind, b, -1, c, 0)


## Важкий входить у проріз, який тримає легкий, і виштовхує його вперед (дозвільний режим).
func _succ_push_through(st: PackedInt32Array, out: Array) -> void:
	var lc := st[S_LIGHT]
	if lc < 0 or door_at[lc] < 0:
		return
	var d := door_at[lc]
	var open := open_for(st, HEAVY)
	if (open >> d) & 1:
		return
	var r := reach_in(st, HEAVY, st[S_HEAVY], open | (1 << d))
	if not r.vis[lc] or not floor_ok[HEAVY][lc]:
		return
	var s := 1 if cx[st[S_HEAVY]] < cx[lc] else -1
	var nl := lc + s
	var s2 := st.duplicate()
	s2[S_HEAVY] = lc
	s2[S_LIGHT] = nl
	if not hero_can_stand(s2, LIGHT, nl, open_global(s2)):
		return
	_emit(out, s2, 0, A_PUSH_THROUGH, HEAVY, LIGHT, lc, F_TIGHT)


func _succ_bell(st: PackedInt32Array, rh: Reach, out: Array) -> void:
	var bell := st[S_BELL]
	if bell >= 0:
		# Підняти (безкоштовно): важкий поруч на тому ж рядку
		for s: int in [-1, 1]:
			var c := bell + s
			if cx[bell] + s < 0 or cx[bell] + s >= W:
				continue
			if rh.vis[c]:
				var s2 := st.duplicate()
				s2[S_BELL] = BELL_HELD
				s2[S_HEAVY] = c
				_emit(out, s2, 0, A_BELL_PICK, HEAVY, OBJ_BELL, c, 0)
				break
		return
	if banned & BAN_BELL:
		return
	var open := open_for(st, HEAVY)
	var objs := objs_of(st)
	var seen := {}
	for f in rh.list:
		for s: int in [-1, 1]:
			var x := cx[f] + s
			if x < 0 or x >= W:
				continue
			var t := f + s
			if not _cell_c(x, cy[f], open, st[S_TORN], objs, false):
				continue
			var pre := _land(x, cy[f], open_global(st), st[S_TORN], objs, -1)
			if pre < 0 or not (bell_spot[pre] or (cy[pre] + 1 < H and objs.has(pre + W))):
				continue
			var pkey := pre * 2 * N + (f if pin[HEAVY][f] else N + maxi(scc[HEAVY][f], 0))
			if seen.has(pkey):
				continue
			seen[pkey] = true
			var s2 := st.duplicate()
			s2[S_BELL] = t
			s2[S_HEAVY] = f
			for res: Array in settle_new(s2, 0):
				var s3: PackedInt32Array = res[0]
				var b := s3[S_BELL]
				if b < 0:
					continue
				if not (bell_spot[b] or (cy[b] + 1 < H and _has_obj(s3, b + W))):
					continue
				if (banned & BAN_OBJ_DOORWAY) and _obj_into_doorway(st, s3):
					continue
				out.append([s3, 1, act(A_BELL_PLACE, HEAVY, OBJ_BELL, b, res[1])])
		# Стос стрибком: важкий на ящику скидає гирю під себе (дозвільний, tight)
		if permissive and not (banned & BAN_STACK) and cy[f] + 1 < H and _has_obj(st, f + W) and st[S_BELL] == BELL_HELD:
			if _cell_c(cx[f], cy[f] - 2, open, st[S_TORN], objs, false):
				var s2 := st.duplicate()
				s2[S_BELL] = f
				s2[S_HEAVY] = f - W
				_emit(out, s2, 1, A_STACK, HEAVY, OBJ_BELL, f, F_TIGHT)


func _succ_push(st: PackedInt32Array, m: int, r: Reach, out: Array) -> void:
	for i in n_crates:
		var c0 := st[S_CRATES + i]
		if c0 < 0:
			continue
		for s: int in [-1, 1]:
			var p0 := c0 - s
			if cx[c0] - s < 0 or cx[c0] - s >= W or not r.vis[p0]:
				continue
			var s2 := st.duplicate()
			var cc := c0
			var steps := 0
			var last_rec := -1
			# Один крок фіксуємо, лише коли ящик сходить з механізму (плита, проріз, люк, дошка)
			var off_mech := plate_at[c0] >= 0 or door_at[c0] >= 0 or edge_at[c0] >= 0 \
					or (cy[c0] + 1 < H and base[c0 + W] == LevelData.DOOR)
			while true:
				var nx := cx[cc] + s
				if nx < 0 or nx >= W:
					break
				var nc := cc + s
				var open := open_global(s2)
				var t := base[nc]
				if t == LevelData.SOLID:
					break
				if t == LevelData.POSTER and (s2[S_TORN] >> poster_at[nc]) & 1 == 0:
					break
				if t == LevelData.DOOR and (open >> door_at[nc]) & 1 == 0:
					break
				if _has_obj(s2, nc):
					break
				# Той, хто штовхає, займає клітинку ящика
				if m == HEAVY:
					var up := cc - W
					if cy[cc] < 1 or base[up] == LevelData.SOLID:
						break
					if base[up] == LevelData.DOOR and (open >> door_at[up]) & 1 == 0:
						break
					if base[up] == LevelData.POSTER and (s2[S_TORN] >> poster_at[up]) & 1 == 0:
						break
				if m == LIGHT and not permissive and steps >= LIGHT_PUSH_MAX:
					break
				s2[S_CRATES + i] = nc
				s2[m] = cc
				cc = nc
				steps += 1
				var supported := _obj_supported(s2, nc, open_global(s2))
				if not supported:
					var nb := _hole_far_side(s2, nc, s)
					if nb >= 0:
						# Отвір завширшки 1: ящик (рівно тайл) переїжджає його й лягає на той бік, а не падає
						# (правило 4 puzzles-p4b.md, перевірено в Sim); той, хто штовхає, лишається перед отвором
						s2[S_CRATES + i] = nb
						_emit(out, s2, 1, A_PUSH, m, OBJ_CRATE + i, nb, 0)
						last_rec = -2
						break
				if not supported or spot[nc] or (steps == 1 and off_mech):
					last_rec = steps
					_emit(out, s2.duplicate(), 1, A_PUSH, m, OBJ_CRATE + i, nc, 0)
				if not supported:
					break
			if steps > 0 and last_rec != steps and last_rec != -2 and (spot[cc] or edge_at[cc] >= 0):
				_emit(out, s2, 1, A_PUSH, m, OBJ_CRATE + i, cc, 0)


## Ящик у клітинці c без опори, штовхнутий у бік s: якщо це отвір завширшки 1, а за ним на тому самому рядку
## вільна клітинка з опорою, повертає її (ящик переїде отвір), інакше -1 (ящик падає; за отвором стіна —
## теж падає, так зроблено скидання в «Квитку» й «Противазі»).
func _hole_far_side(st: PackedInt32Array, c: int, s: int) -> int:
	var x := cx[c] + s
	if x < 0 or x >= W:
		return -1
	var nb := c + s
	var open := open_global(st)
	var t := base[nb]
	if t == LevelData.SOLID or _has_obj(st, nb):
		return -1
	if t == LevelData.DOOR and (open >> door_at[nb]) & 1 == 0:
		return -1
	if t == LevelData.POSTER and (st[S_TORN] >> poster_at[nb]) & 1 == 0:
		return -1
	return nb if _obj_supported(st, nb, open) else -1


## Батіг: легкий на опорі тягне важкого, гирю чи ящик. Ціль лягає поруч з легким з боку, звідки летить,
## якщо там є опора; інакше з другого боку (дозвільний режим — будь-який бік, навіть без опори).
func _succ_whip(st: PackedInt32Array, rh: Reach, rl: Reach, out: Array) -> void:
	var open_l := open_for(st, LIGHT)
	var targets := PackedInt32Array()   # клітинка цілі
	var tobj := PackedInt32Array()      # предмет: OBJ_BELL / OBJ_CRATE+i
	if st[S_BELL] >= 0:
		targets.append(st[S_BELL])
		tobj.append(OBJ_BELL)
	for i in n_crates:
		if st[S_CRATES + i] >= 0:
			targets.append(st[S_CRATES + i])
			tobj.append(OBJ_CRATE + i)
	var seen := {}
	# Гирю легкий не штовхає: якщо важкий не може її взяти, і переставити по рівному — корисно
	var bell_stuck := st[S_BELL] >= 0
	if bell_stuck:
		for s: int in [-1, 1]:
			var n := st[S_BELL] + s
			if cx[st[S_BELL]] + s >= 0 and cx[st[S_BELL]] + s < W and rh.vis[n]:
				bell_stuck = false
	for lc in rl.list:
		if not floor_ok[LIGHT][lc] and not (cy[lc] + 1 < H and _has_obj(st, lc + W)):
			continue
		var doorway := door_at[lc] >= 0
		if doorway and (banned & BAN_WHIP_DOORWAY):
			continue
		var fl := F_DOORWAY if doorway else 0
		for ti in targets.size():
			var tc := targets[ti]
			if tc == lc + W:
				continue  # предмет під ногами легкого
			var dx := absi(cx[tc] - cx[lc])
			var rr := cy[tc] - cy[lc]
			if not _whip_in_range(dx, rr) or not _los(lc, tc, open_l, st[S_TORN]):
				continue
			for land in _whip_landings(st, lc, tc, tobj[ti], -1):
				var s2 := st.duplicate()
				s2[S_LIGHT] = lc
				_set_obj(s2, tobj[ti], land)
				# Куди предмет упаде (до осідання): відсів марних і повторів
				var others := objs_of(s2)
				others.remove_at(others.find(land))
				var pre := _land(cx[land], cy[land], open_global(s2), st[S_TORN], others, -1)
				var free_move := bell_stuck and tobj[ti] == OBJ_BELL
				if pre >= 0 and edge_at[pre] < 0 and not free_move and not _whip_obj_useful(tc, pre):
					continue
				var lcls := lc if pin_relevant(st, LIGHT, lc) or scc[LIGHT][lc] < 0 else N + scc[LIGHT][lc]
				var key := (tobj[ti] * N + pre + 4) * 2 * N + lcls
				if seen.has(key):
					continue
				seen[key] = true
				for r: Array in settle_new(s2, fl):
					var s3: PackedInt32Array = r[0]
					var fin := s3[S_BELL] if tobj[ti] == OBJ_BELL else s3[S_CRATES + tobj[ti] - OBJ_CRATE]
					if fin >= 0 and fin != tc and not free_move and not _whip_obj_useful(tc, fin) \
							and not (int(r[1]) & (F_LAUNCH | F_HATCH)):
						continue
					if (banned & BAN_OBJ_DOORWAY) and _obj_into_doorway(st, s3):
						continue
					out.append([s3, 1, act(A_WHIP, LIGHT, tobj[ti], land, r[1], lc)])


## Батіг по важкому: узгоджені пари позицій, ціль кладемо туди, куди важкий сам не дійде.
func _succ_whip_heavy(st: PackedInt32Array, combos: Array, rh: Reach, out: Array) -> void:
	if banned & BAN_WHIP_HEAVY:
		return
	var whip_mark := PackedByteArray()
	whip_mark.resize(N)
	var any := false
	for u in _unreached(rh, HEAVY, st):
		for s: int in [-1, 1]:
			if cx[u] - s >= 0 and cx[u] - s < W:
				whip_mark[u - s] = 1
				any = true
	if not any:
		return
	var seen := {}
	for cmb: Array in combos:
		var hset: Reach = cmb[0]
		var lset: Reach = cmb[1]
		for lc in lset.list:
			if not whip_mark[lc]:
				continue
			if not floor_ok[LIGHT][lc] and not (cy[lc] + 1 < H and _has_obj(st, lc + W)):
				continue
			var doorway := door_at[lc] >= 0
			if doorway and (banned & (BAN_WHIP_DOORWAY | BAN_WHIP_HEAVY_DOORWAY)):
				continue
			var fl := F_DOORWAY if doorway else 0
			var sl := st.duplicate()
			sl[S_LIGHT] = lc
			sl[S_HEAVY] = NONE
			var open_l := open_global(sl)
			for dy in range(-3, whip_ledge + 1):
				var y := cy[lc] + dy
				if y < 0 or y >= H:
					continue
				for ddx in range(-whip_dx, whip_dx + 1):
					var x := cx[lc] + ddx
					if x < 0 or x >= W:
						continue
					var hc := y * W + x
					if not hset.vis[hc] or not _whip_in_range(absi(ddx), dy):
						continue
					if not _los(lc, hc, open_l, st[S_TORN]) and not (hc >= W and _los(lc, hc - W, open_l, st[S_TORN])):
						continue
					var sh := st.duplicate()
					sh[S_HEAVY] = hc
					for land in _whip_landings(sh, lc, hc, HEAVY, hc):
						if rh.vis[land]:
							continue
						var key := lc * N + land
						if seen.has(key):
							continue
						seen[key] = true
						var s2 := st.duplicate()
						s2[S_LIGHT] = lc
						s2[S_HEAVY] = land
						_emit(out, s2, 1, A_WHIP, LIGHT, HEAVY, land, fl, hc)


## Батіг по предмету має сенс, якщо предмет ляже в цікаве місце, змінить рівень або перелетить
## яму чи двері; переставити його по рівній підлозі — те саме, що штовхнути.
func _whip_obj_useful(from: int, to: int) -> bool:
	if spot[to] or cy[to] < cy[from]:
		return true
	var s := signi(cx[to] - cx[from])
	var x := cx[from]
	while x != cx[to]:
		x += s
		var c := cy[from] * W + x
		if door_at[c] >= 0 or cy[from] + 1 >= H or base[c + W] != LevelData.SOLID:
			return true
	return false


func _set_obj(st: PackedInt32Array, obj: int, c: int) -> void:
	if obj == OBJ_BELL:
		st[S_BELL] = c
	elif obj >= OBJ_CRATE:
		st[S_CRATES + obj - OBJ_CRATE] = c
	elif obj == HEAVY or obj == LIGHT:
		st[obj] = c


func _whip_in_range(dx: int, r: int) -> bool:
	if r > whip_ledge or r < -3:
		return false
	return dx <= whip_dx - maxi(0, absi(r) - 1)


## Пряма лінія від руки легкого до цілі не перетинає твердого. Легкий може стояти на самому краю своєї
## клітинки (звисати над уступом), ціль ловиться з запасом по краях — тож пробуємо кілька точок.
func _los(a: int, b: int, open: int, torn: int) -> bool:
	var key := a + N * (b + N * (open | (torn << n_doors)))
	var hit: Variant = _los_cache.get(key)
	if hit != null:
		return hit
	var ok := _los_raw(a, b, open, torn)
	_los_cache[key] = ok
	return ok


var _los_cache := {}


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
		if not _cell_c(x, y, open, torn, PackedInt32Array(), false):
			return false
	return true


## Де ляже ціль батога. hero_cell ≥ 0 — ціль важкий (клітинка, звідки летить).
func _whip_landings(st: PackedInt32Array, lc: int, tc: int, obj: int, hero_cell: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var side := signi(cx[tc] - cx[lc])
	var sides := PackedInt32Array([side, -side]) if side != 0 else PackedInt32Array([1, -1])
	# Світ польоту: ціль знялася з місця (плита під нею відпущена), легкий у lc
	var s2 := st.duplicate()
	s2[S_LIGHT] = lc
	_set_obj(s2, obj, -5 if obj != HEAVY else NONE)
	var open := open_global(s2)
	var torn := st[S_TORN]
	var objs := objs_of(s2)
	var body := HEAVY if obj == HEAVY else -1
	var supported := PackedInt32Array()
	var bare := PackedInt32Array()
	for s in sides:
		var x := cx[lc] + s
		if x < 0 or x >= W:
			continue
		var c := lc + s
		var fits := _cell_c(x, cy[lc], open, torn, objs, false)
		if body == HEAVY:
			fits = fits and _cell_c(x, cy[lc] - 1, open, torn, objs, false)
		if not fits:
			continue
		var stop := _whip_flight(tc, c, body, open, torn, objs)
		if stop < 0:
			continue
		if stop != c:
			if not out.has(stop):
				out.append(stop)
			continue
		var sup := false
		if cy[c] + 1 < H:
			var t := base[c + W]
			sup = t == LevelData.SOLID or (t == LevelData.DOOR and (open >> door_at[c + W]) & 1 == 0) \
					or (t == LevelData.POSTER and (torn >> poster_at[c + W]) & 1 == 0) or objs.has(c + W)
		if sup:
			supported.append(c)
		else:
			bare.append(c)
	if permissive:
		for c in supported:
			if not out.has(c):
				out.append(c)
		for c in bare:
			if not out.has(c):
				out.append(c)
	elif supported.size() > 0:
		if not out.has(supported[0]):
			out.append(supported[0])
	elif bare.size() > 0 and out.is_empty():
		out.append(bare[0])
	return out


## Політ цілі батога: підйом у стовпчику цілі до рядка посадки, далі вбік (або вбік, потім униз).
## Повертає клітинку, де ціль зупиниться (посадка або перша опора під низькою стелею), або -1 — не долетить.
func _whip_flight(from: int, to: int, body: int, open: int, torn: int, objs: PackedInt32Array) -> int:
	var fx := cx[from]
	var fy := cy[from]
	var tx := cx[to]
	var ty := cy[to]
	var s := signi(tx - fx)
	if fy > ty:
		for y in range(fy - 1, ty - 1, -1):
			if not _fits(fx, y, body, open, torn, objs):
				return -1
		var ceiling := false
		var x := fx
		while x != tx:
			x += s
			if not _fits(x, ty, body, open, torn, objs):
				return -1
			if _solid_static(x, ty - (2 if body == HEAVY else 1)):
				ceiling = true
		if ceiling:
			# Низька стеля: ціль не летить дугою й зупиняється на першій опорі (правило 11)
			x = fx
			while x != tx:
				x += s
				if ty + 1 < H and (base[(ty + 1) * W + x] != LevelData.EMPTY or objs.has((ty + 1) * W + x)):
					return ty * W + x
		return to
	var x2 := fx
	while x2 != tx:
		x2 += s
		if not _fits(x2, fy, body, open, torn, objs):
			return -1
	for y in range(fy + 1, ty + 1):
		if not _fits(tx, y, body, open, torn, objs):
			return -1
	return to


func _fits(x: int, y: int, body: int, open: int, torn: int, objs: PackedInt32Array) -> bool:
	if not _cell_c(x, y, open, torn, objs, false):
		return false
	if body == HEAVY and not _cell_c(x, y - 1, open, torn, objs, false):
		return false
	return true


## Клітинки підлоги, яких герой у цьому світі не досягає (для відсіву парних дій).
func _unreached(r: Reach, body: int, st: PackedInt32Array) -> PackedInt32Array:
	if not r.unreached_done:
		r.unreached_done = true
		var ok := floor_ok[body]
		var objs := objs_of(st)
		for c in N:
			if ok[c] and not r.vis[c] and not objs.has(c) and not (body == HEAVY and objs.has(c - W)):
				r.unreached.append(c)
	return r.unreached


## Чи може напарник (тіло body) залізти на голову героя, що стоїть у c: поруч (±2 клітинки, ±1 ряд)
## і без стіни між ними на висоті голови.
func _can_mount(r: Reach, c: int, body: int) -> bool:
	if r.vis[c]:
		return true
	var hy := cy[c] - 1
	for dy in range(-1, 2):
		for dx in range(-2, 3):
			var x := cx[c] + dx
			var y := cy[c] + dy
			if x < 0 or x >= W or y < 0 or y >= H or not r.vis[y * W + x]:
				continue
			var ok := true
			var s := signi(cx[c] - x)
			var xx := x
			while xx != cx[c] and ok:
				xx += s
				if _solid_static(xx, hy) or (body == HEAVY and _solid_static(xx, hy - 1)):
					ok = false
			if ok:
				return true
	return false


## Пара «опора — той, хто злітає»: для кожної опори a в base_r (напарник з mount_r може залізти),
## приземлення траєкторій таблиці kind, яких злітаючий сам не досягає (new_r — його повна досяжність).
## Результат: [[опора, приземлення, розірвані афіші], ...].
func _pair_landings(st: PackedInt32Array, kind: int, base_r: Reach, new_r: Reach, base_body: int,
		mount_r: Reach, zone_only: bool) -> Array:
	# Ключ: досяжності (номери не повторюються; досяжність new_r — це й афіші та предмети стану) і зафіксовані плити
	# (від них залежать двері в світі польоту). Масив, а не упаковане число: номерів досяжностей буває понад 2^20.
	var key := PackedInt32Array([kind, base_r.id, new_r.id, mount_r.id, st[S_LATCH], st[S_TORN], st[S_BELL]])
	key.append_array(st.slice(S_CRATES))
	var hit: Variant = _pair_cache.get(key)
	if hit != null:
		return hit
	var t: TrajTable = tables[kind]
	var fly_body := t.body
	var torn := st[S_TORN]
	var objs := objs_of(st)
	var bell := st[S_BELL]
	var res: Array = []
	var seen := {}
	var tear := kind == K_THROW or kind == K_BUMP_GROUND or kind == K_BUMP_HEAD
	var full := tear and n_posters > 0 and torn != (1 << n_posters) - 1
	# Відсів через обернений індекс: лише старти, звідки можна долетіти до недосяжного
	var mark := PackedByteArray()
	mark.resize(N)
	if not full:
		for u in _unreached(new_r, fly_body, st):
			for k in range(t.rev_first[u], t.rev_first[u + 1]):
				mark[t.rev[k]] = 1
	for a in base_r.list:
		if zone_only and not zone_throw[a]:
			continue
		var static_base := floor_ok[base_body][a]
		if static_base and not full and not mark[a]:
			continue
		if kind != K_BUMP_GROUND and not _can_mount(mount_r, a, fly_body):
			continue
		# Світ польоту: опора стоїть в a, той, хто злітає, — на ній (плит не тисне)
		var sa := st.duplicate()
		sa[base_body] = a
		sa[fly_body] = NONE
		var open := open_global(sa)
		if static_base and t.first[a] >= 0:
			if (t.sdm[a] & ~open) != 0:
				continue
			var y0 := t.y0[a]
			for ti in range(t.first[a], t.first[a] + t.count[a]):
				if (t.tdm[ti] & ~open) != 0:
					continue
				var pm := t.tpm[ti] & ~torn
				if not tear and pm != 0:
					continue
				if kind == K_BUMP_GROUND:
					# Важкий стоїть позаду легкого (з протилежного польоту боку)
					var hx := cx[a] - t.tdir[ti]
					if hx < 0 or hx >= W or not mount_r.vis[a - t.tdir[ti]]:
						continue
				if objs.size() > 0 and _path_blocked(t, ti, objs, cx[a], y0):
					continue
				var l := _land(t.tx[ti], t.ta[ti], open, torn | (pm if tear else 0), objs, bell)
				if l < 0:
					continue
				if t.tj[ti] > _jmax(kind, t.tk[ti], y0 - cy[l]):
					continue
				if new_r.vis[l] and pm == 0:
					continue
				var k2 := ((a * N + l) << 32) | pm
				if seen.has(k2):
					continue
				seen[k2] = true
				res.append([a, l, pm if tear else 0])
		elif not static_base and hero_can_stand(st, base_body, a, open):
			# Опора стоїть на предметі — траєкторії рахуємо в конкретному світі
			var y0 := cy[a] if kind == K_BUMP_GROUND else cy[a] - 1
			var kmax := t.kmax
			var near := full
			for u in _unreached(new_r, fly_body, st):
				if cy[u] >= y0 - kmax and absi(cx[u] - cx[a]) <= _jupper(kind, kmax) + 1:
					near = true
					break
			if not near:
				continue
			for r2: Array in gen_concrete(kind, fly_body, kmax, cx[a], y0, open, torn, objs, bell):
				var l: int = r2[0]
				if l < 0 or (new_r.vis[l] and r2[1] == 0):
					continue
				var k2 := ((a * N + l) << 32) | int(r2[1])
				if seen.has(k2):
					continue
				seen[k2] = true
				res.append([a, l, r2[1]])
	_pair_cache[key] = res
	return res


## Спільна дія «опора + той, хто злітає» по всіх узгоджених парах позицій.
func _succ_pair(st: PackedInt32Array, combos: Array, kind: int, base_body: int, new_r: Reach, zone_only: bool,
		act_kind: int, actor: int, flags: int, out: Array) -> void:
	var fly_body := 1 - base_body
	var seen := {}
	for cmb: Array in combos:
		var base_r: Reach = cmb[base_body]
		var mount_r: Reach = cmb[fly_body]
		if kind == K_BUMP_GROUND:
			# Легкий стоїть на землі перед важким: «опора» — клітинка легкого
			base_r = cmb[LIGHT]
			mount_r = cmb[HEAVY]
		for p: Array in _pair_landings(st, kind, base_r, new_r, LIGHT if kind == K_BUMP_GROUND else base_body,
				mount_r, zone_only):
			var key := ((int(p[0]) * N + int(p[1])) << 32) | int(p[2])
			if seen.has(key):
				continue
			seen[key] = true
			var s2 := st.duplicate()
			if kind != K_BUMP_GROUND:
				s2[base_body] = p[0]
			s2[fly_body] = p[1]
			s2[S_TORN] |= int(p[2])
			_emit(out, s2, 1, act_kind, actor, fly_body, p[1], flags, int(p[0]))


func _succ_pyramid(st: PackedInt32Array, combos: Array, _rh: Reach, rl: Reach, out: Array) -> void:
	_succ_pair(st, combos, K_PYRAMID, HEAVY, rl, false, A_PYRAMID, LIGHT, 0, out)


func _succ_heavy_on_light(st: PackedInt32Array, combos: Array, rh: Reach, _rl: Reach, out: Array) -> void:
	_succ_pair(st, combos, K_HEAVY_ON_LIGHT, LIGHT, rh, false, A_HEAVY_ON_LIGHT, HEAVY, F_TIGHT, out)


func _succ_throw(st: PackedInt32Array, combos: Array, _rh: Reach, rl: Reach, out: Array) -> void:
	_succ_pair(st, combos, K_THROW, HEAVY, rl, true, A_THROW, HEAVY, F_PRECISION | F_SYNC, out)


func _succ_bump(st: PackedInt32Array, combos: Array, _rh: Reach, rl: Reach, out: Array) -> void:
	# Консервативно удар пузом — задумана дія лише там, де рве афішу; деінде це клас обходів (дозвільний)
	if not permissive and (n_posters == 0 or st[S_TORN] == (1 << n_posters) - 1):
		return
	_succ_pair(st, combos, K_BUMP_GROUND, HEAVY, rl, false, A_BUMP, HEAVY, F_PRECISION | F_SYNC, out)
	_succ_pair(st, combos, K_BUMP_HEAD, HEAVY, rl, false, A_BUMP, HEAVY, F_PRECISION | F_SYNC, out)


## Найбільше падіння героя (тайли) на піднятий край side дошки i з будь-якої клітинки досяжності r у світі
## (двері open, афіші й предмети стану st). Кеш — за всім, від чого залежить відповідь: dc — кеш світу афіш і
## предметів (_drop_world), у ньому ключ — список клітинок (r.id), край, тіло й двері. Світ обов'язково в ключі:
## single() — спільний об'єкт для всіх світів.
func _max_drop(st: PackedInt32Array, body: int, r: Reach, i: int, side: int, open: int, dc: Dictionary) -> Array:
	var key := i * 2 + side
	var torn := st[S_TORN]
	var ck := ((r.id * 128 + key * 2 + body) << 32) | open
	var hit: Variant = dc.get(ck)
	if hit != null:
		return hit
	var t: TrajTable = tables[K_HEAVY if body == HEAVY else K_LIGHT]
	var objs := objs_of(st)
	var best := -1.0
	var best_cell := -1
	for c in r.list:
		if t.first[c] < 0 or not floor_ok[body][c]:
			continue
		for ti in range(t.first[c], t.first[c] + t.count[c]):
			if (t.tdm[ti] & ~open) != 0 or (t.tpm[ti] & ~torn) != 0:
				continue
			var l := _land(t.tx[ti], t.ta[ti], open, torn, objs, st[S_BELL])
			if l < 0 or edge_at[l] != key:
				continue
			if t.tj[ti] > _jmax(t.kind, t.tk[ti], cy[c] - cy[l]):
				continue
			if objs.size() > 0 and _path_blocked(t, ti, objs, cx[c], cy[c]):
				continue
			# Піднятий край на тайл вищий за клітинку краю в моделі
			var fall := float(cy[l] - 1 - t.ta[ti])
			if fall > best:
				best = fall
				best_cell = l
	var res := [best, best_cell]
	dc[ck] = res
	return res


## Кеш _max_drop: [афіші, гиря, ящики] → {ключ досяжності, краю, тіла й дверей → [падіння, клітинка]}.
var _drop_cache := {}


func _drop_world(st: PackedInt32Array) -> Dictionary:
	var wk := PackedInt32Array([st[S_TORN], st[S_BELL]])
	wk.append_array(st.slice(S_CRATES))
	var dc: Variant = _drop_cache.get(wk)
	if dc == null:
		dc = {}
		_drop_cache[wk] = dc
	return dc


## Герой падає на піднятий край, напарник на нижньому краю злітає.
func _succ_drop_launch(st: PackedInt32Array, combos: Array, out: Array) -> void:
	var objs := objs_of(st)
	var seen := {}
	var full: Array = [reach_of(st, HEAVY), reach_of(st, LIGHT)]
	var dc := _drop_world(st)
	# Двері для того, хто падає, — у тому самому світі, у якому рахували його досяжність: у «незалежній» парі
	# напарник нічого не тримає (reach_indep, open_ind), інакше стоїть, де стоїть
	var open_now := PackedInt32Array([open_for(st, HEAVY), open_for(st, LIGHT)])
	var open_ind := PackedInt32Array([0, 0])
	if combos.size() > 2:
		for d in 2:
			var sd := st.duplicate()
			sd[1 - d] = NONE
			open_ind[d] = open_for(sd, d)
	for i in seesaw_row.size():
		var down := (st[S_TILT] >> i) & 1
		var up := 1 - down
		var blocked := false
		for o in objs:
			if edge_at[o] == i * 2 + down:
				blocked = true
		if blocked:
			continue
		for cmb: Array in combos:
			for dropper in 2:
				var flier := 1 - dropper
				var rd: Reach = cmb[dropper]
				var rf: Reach = cmb[flier]
				var drop: Array = _max_drop(st, dropper, rd, i, up,
						open_ind[dropper] if cmb.size() > 2 else open_now[dropper], dc)
				if float(drop[0]) < 1.0:
					continue
				var h := ReachTable.hero_drop_height(float(drop[0]), dropper == HEAVY)
				for c in rf.list:
					if edge_at[c] != i * 2 + down:
						continue
					var s1 := st.duplicate()
					s1[flier] = c
					s1[dropper] = int(drop[1])
					s1[S_TILT] = (st[S_TILT] & ~(1 << i)) | (up << i)
					for l in launch_landings(s1, flier, c, h):
						if (full[flier] as Reach).vis[l]:
							continue
						var key := dropper * N * N + c * N + l
						if seen.has(key):
							continue
						seen[key] = true
						var s2 := s1.duplicate()
						s2[flier] = l
						_emit(out, s2, 1, A_DROP_LAUNCH, dropper, flier, l, F_LAUNCH | F_SYNC)


## Розгойдування вдвох у ритм (precision): ціна росте з кількістю циклів.
func _succ_rock(st: PackedInt32Array, combos: Array, out: Array) -> void:
	var objs := objs_of(st)
	var seen := {}
	var full: Array = [reach_of(st, HEAVY), reach_of(st, LIGHT)]
	for i in seesaw_row.size():
		var blocked := false
		for o in objs:
			if edge_at[o] >= 0 and (edge_at[o] >> 1) == i:
				blocked = true
		if blocked:
			continue
		for cmb: Array in combos:
			for flier in 2:
				var other := 1 - flier
				var rf: Reach = cmb[flier]
				var ro: Reach = cmb[other]
				for c in rf.list:
					if edge_at[c] < 0 or (edge_at[c] >> 1) != i:
						continue
					var side := edge_at[c] & 1
					var oc := -1
					for q in ro.list:
						if edge_at[q] == i * 2 + (1 - side):
							oc = q
							break
					if oc < 0:
						continue
					var s1 := st.duplicate()
					s1[flier] = c
					s1[other] = oc
					var values: Array = ReachTable.value("seesaw.duo.light" if flier == LIGHT else "seesaw.duo.heavy")
					var tol := ReachTable.PERMISSIVE_TOL if permissive else 0.0
					var best_cost := {}
					var order := PackedInt32Array()
					# Один прохід до найвищого циклу: приземлення з підйомом k уперше з'являється на першому циклі,
					# чий уступ ≥ k (порядок той самий, що й цикл за циклом)
					var lk := _launch_landings_k(s1, flier, c, floori(float(values[values.size() - 1]) + tol))
					for li in range(0, lk.size(), 2):
						var l := lk[li]
						if best_cost.has(l) or (full[flier] as Reach).vis[l]:
							continue
						var n := 0
						while n < values.size() and floori(float(values[n]) + tol) < lk[li + 1]:
							n += 1
						if n >= values.size():
							continue
						best_cost[l] = ReachTable.rock_cost(n + 1)
						order.append(l)
					for l in order:
						var key := flier * N * N + c * N + l
						if seen.has(key):
							continue
						seen[key] = true
						var s2 := s1.duplicate()
						s2[flier] = l
						_emit(out, s2, int(best_cost[l]), A_ROCK, other, flier, l, F_PRECISION | F_SYNC)


## Падіння за низ карти: герой з'являється на голові напарника (Sim._check_fall). Напарник може стати
## будь-де у своїй досяжності — пробуємо клітинки, яких той, хто падає, сам не досягає.
func _succ_teleport(st: PackedInt32Array, rh: Reach, rl: Reach, out: Array) -> void:
	for b in 2:
		var r := rh if b == HEAVY else rl
		if not r.out:
			continue
		var pr := rl if b == HEAVY else rh
		var seen := {}
		for p in pr.list:
			if r.vis[p]:
				continue
			var s2 := st.duplicate()
			s2[b] = p
			s2[1 - b] = p
			var open := open_global(s2)
			if hero_can_stand(s2, b, p, open):
				var k := p
				if not seen.has(k):
					seen[k] = true
					_emit(out, s2, 1, A_TELEPORT, b, -1, p, 0)
				continue
			# Тісно (напр., легкий у лазі) — з голови напарника одразу стрибок
			var kind := K_PYRAMID if b == LIGHT else K_HEAVY
			var kmax := (ledge_pyramid - 1) if b == LIGHT else ledge_heavy
			for res: Array in gen_concrete(kind, b, kmax, cx[p], cy[p] - 1, open, st[S_TORN], objs_of(st), st[S_BELL]):
				var l: int = res[0]
				if l < 0 or r.vis[l] or seen.has(l) or not hero_can_stand(s2, b, l, open):
					continue
				seen[l] = true
				var s3 := s2.duplicate()
				s3[b] = l
				_emit(out, s3, 1, A_TELEPORT, b, -1, l, 0)


## Заклинювання шлюзу (дозвільний): тримачі в брамах, той, хто знімає вантаж з плити, проходить останнім.
## Шлюз пройдено всією групою, якщо тримачів (усі тіла групи, крім того, хто знімає) не менше, ніж брам.
func _succ_wedge(st: PackedInt32Array, rh: Reach, rl: Reach, out: Array) -> void:
	var pm := pressed(st, -1)
	for g in locks:
		var d0 := g[0]
		var d1 := g[g.size() - 1]
		var letter := door_letter[d0]
		if not _letter_ok(pm, letter):
			continue
		var row := door_y0[d0] + door_h[d0] - 1
		var left := row * W + door_x[d0] - 1
		var right := row * W + door_x[d1] + 1
		for side: int in [-1, 1]:
			var near := left if side < 0 else right
			var far := right if side < 0 else left
			var dirx := -side
			if not rh.vis[near] or not rl.vis[near]:
				continue
			# Предмети групи: ящики на тому ж рядку з цього боку, гиря в руках або досяжна (не на плиті шлюзу)
			var party := 2
			var crates_in := PackedInt32Array()
			for i in n_crates:
				var c := st[S_CRATES + i]
				if c < 0 or cy[c] != row:
					continue
				if (side < 0 and cx[c] < door_x[d0]) or (side > 0 and cx[c] > door_x[d1]):
					if plate_at[c] >= 0 and plate_letter[plate_at[c]] == letter:
						continue
					if rh.vis[c - dirx] or rh.vis[c + dirx]:
						crates_in.append(i)
						party += 1
			var bell := st[S_BELL]
			var bell_in := bell == BELL_HELD or (bell >= 0 and (rh.vis[bell - 1] or rh.vis[bell + 1]))
			if bell_in:
				party += 1
			# Хто знімає вантаж: гиря на плиті — важкий забирає її з собою (не тримач)
			var bell_is_weight := bell >= 0 and plate_at[bell] >= 0 and plate_letter[plate_at[bell]] == letter
			var holders := party - 1 - (1 if bell_is_weight and bell_in else 0)
			if holders < g.size():
				continue
			var s2 := st.duplicate()
			var x := cx[far]
			s2[S_HEAVY] = far
			s2[S_LIGHT] = far
			if bell_in:
				s2[S_BELL] = BELL_HELD
			var ok := true
			for k in crates_in.size():
				var cc := row * W + x + dirx * (k + 1)
				if x + dirx * (k + 1) < 0 or x + dirx * (k + 1) >= W or base[cc] == LevelData.SOLID:
					ok = false
					break
				s2[S_CRATES + crates_in[k]] = cc
			if not ok or not floor_ok[HEAVY][far]:
				continue
			_emit(out, s2, g.size(), A_WEDGE, HEAVY, -1, far, F_TIGHT)
