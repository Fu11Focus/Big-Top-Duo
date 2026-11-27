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

## Легкий штовхає ящик повільно (0.33 тайла/с): у консервативному режимі — не далі за стільки клітинок.
const LIGHT_PUSH_MAX := 3
## Найбільша ширина камери між брамами одного шлюзу, клітинок (для заклинювання).
const LOCK_GAP_MAX := 3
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


## Досяжність одного героя в одному світі.
class Reach:
	var vis := PackedByteArray()
	var list := PackedInt32Array()
	var out := false
	var key: Variant = null
	var drop_cache := {}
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
var star_touch: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var exit_floor: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var exit_list: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Евристика A*: нижня межа значущих кроків у послабленій задачі (усі двері відчинені, афіші розірвані,
## предмети ставляться будь-де безкоштовно). h_exit[тіло][клітинка], h_star[тіло][зірка][клітинка].
const H_INF := 1 << 20
var h_exit: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var h_star: Array = [[], []]

var tables := {}
var _fall_off := PackedInt32Array()
var _fall_flat := PackedInt32Array()
var _reach_cache := {}
var _pair_cache := {}
var _conc_cache := {}
## Правило 6 (puzzles-p4b.md): легкий перелазить через важкого в прорізі заввишки 2, тож тіло важкого
## тримає двері для легкого. Вимикається, щоб перевірити, чи потрібен інший крок, коли цього немає.
var body_hold := true
## Зводити області, між якими герой ходить через предмети чи назавжди відчинені двері (менше станів).
var dyn_merge := false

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


func _init(lvl: LevelData, mode_: int, allow_precision_ := true, banned_ := 0) -> void:
	level = lvl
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
	whip_ledge = int(ReachTable.VALUES["whip.ledge_stand"])
	dash = ReachTable.DASH_CELLS if permissive else 0
	bump_ground_dist = floori(float(ReachTable.VALUES["bump.ground.dist"]))
	bump_head_dist = floori(float(ReachTable.VALUES["bump.head.dist"]))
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


## Послаблена задача для евристики. Ребра ціною 0: власний рух (і з предмета-сходинки), ціною 1:
## піраміда на предметі, батіг (важкого), кидок, дошка, удар пузом, падіння в прірву (на напарника будь-де).
func _build_relaxed() -> void:
	var objs := PackedInt32Array()
	for b in 2:
		var adj0: Array[PackedInt32Array] = []
		var adj1: Array[PackedInt32Array] = []
		adj0.resize(N)
		adj1.resize(N)
		var out_cells := PackedInt32Array()
		for c in N:
			if not floor_ok[b][c]:
				continue
			var x := cx[c]
			var y := cy[c]
			var e0 := PackedInt32Array()
			var e1 := PackedInt32Array()
			var own := ledge_heavy if b == HEAVY else ledge_light
			var kind := K_HEAVY if b == HEAVY else K_LIGHT
			var fell := false
			for v in range(0, 2):
				# v = 1: стоїть на предметі (на тайл вище)
				if v == 1 and not _relax_clear(b, x, y - 1):
					continue
				for r: Array in gen_concrete(kind, b, own, x, y - v, -1, -1, objs, -1):
					if r[0] == OUT:
						fell = true
					elif floor_ok[b][r[0]]:
						e0.append(r[0])
			if b == LIGHT:
				# Піраміда на важкому, що стоїть на предметі
				if _relax_clear(LIGHT, x, y - 1) and _relax_clear(LIGHT, x, y - 2):
					for r: Array in gen_concrete(K_PYRAMID, LIGHT, ledge_pyramid - 1, x, y - 2, -1, -1, objs, -1):
						if r[0] >= 0 and floor_ok[b][r[0]]:
							e1.append(r[0])
				if zone_throw[c] and floor_ok[HEAVY][c]:
					for v in range(1, 3):
						for r: Array in gen_concrete(K_THROW, LIGHT, ReachTable.throw_rise(0) - 1, x, y - v, -1, -1, objs, -1):
							if r[0] >= 0 and floor_ok[b][r[0]]:
								e1.append(r[0])
				for r: Array in gen_concrete(K_BUMP_GROUND, LIGHT, ledge_bump_ground, x, y, -1, -1, objs, -1):
					if r[0] >= 0 and floor_ok[b][r[0]]:
						e1.append(r[0])
				for r: Array in gen_concrete(K_BUMP_HEAD, LIGHT, ledge_bump_head - 1, x, y - 1, -1, -1, objs, -1):
					if r[0] >= 0 and floor_ok[b][r[0]]:
						e1.append(r[0])
			else:
				# Батіг: важкий стає поруч із легким, що стоїть не вище за уступ батога (+предмет під важким)
				var up := whip_ledge + 1 + (1 if permissive else 0)
				for dy in range(-up, 4):
					for dx in range(-whip_dx - 1, whip_dx + 2):
						var xx := x + dx
						var yy := y + dy
						if xx < 0 or xx >= W or yy < 0 or yy >= H:
							continue
						var t := yy * W + xx
						if floor_ok[HEAVY][t]:
							e1.append(t)
			if edge_at[c] >= 0:
				_launch_steer = ReachTable.LAUNCH_STEER_LIGHT if b == LIGHT else ReachTable.LAUNCH_STEER_HEAVY
				var cap := floori(float(ReachTable.VALUES["seesaw.cap.light" if b == LIGHT else "seesaw.cap.heavy"]))
				for r: Array in gen_concrete(K_LAUNCH, b, cap, x, y, -1, -1, objs, -1):
					if r[0] >= 0 and floor_ok[b][r[0]]:
						e1.append(r[0])
				_launch_steer = 0
			adj0[c] = e0
			adj1[c] = e1
			if fell:
				out_cells.append(c)
		h_exit[b] = _relaxed_dist(b, adj0, adj1, out_cells, exit_list[b])
		var per: Array = []
		for si in star_cell.size():
			var tgt := PackedInt32Array()
			for c in N:
				if star_touch[b][c] & (1 << si):
					tgt.append(c)
			per.append(_relaxed_dist(b, adj0, adj1, out_cells, tgt))
		h_star[b] = per


func _relax_clear(b: int, x: int, y: int) -> bool:
	if _solid_static(x, y) or y < 0:
		return false
	return b == LIGHT or not _solid_static(x, y - 1)


## Зворотний пошук 0-1 від цілей: скільки дій ціною 1 щонайменше до цілі з кожної клітинки.
## Падіння в прірву (out_cells) веде на напарника будь-куди: з такої клітинки щонайбільше 1 + найменше з усіх.
func _relaxed_dist(b: int, adj0: Array[PackedInt32Array], adj1: Array[PackedInt32Array],
		out_cells: PackedInt32Array, targets: PackedInt32Array) -> PackedInt32Array:
	var radj0: Array[PackedInt32Array] = []
	var radj1: Array[PackedInt32Array] = []
	radj0.resize(N)
	radj1.resize(N)
	for c in N:
		for t in adj0[c]:
			var l0 := radj0[t]
			l0.append(c)
			radj0[t] = l0
		for t in adj1[c]:
			var l1 := radj1[t]
			l1.append(c)
			radj1[t] = l1
	var dist := PackedInt32Array()
	dist.resize(N)
	dist.fill(H_INF)
	var cur := PackedInt32Array()
	for t in targets:
		dist[t] = 0
		cur.append(t)
	var level := 0
	var best_any := H_INF
	while cur.size() > 0:
		# Ціна 0: розширюємо поточний рівень
		var i := 0
		while i < cur.size():
			var c := cur[i]
			i += 1
			for p in radj0[c]:
				if dist[p] > level:
					dist[p] = level
					cur.append(p)
		best_any = mini(best_any, level)
		var nxt := PackedInt32Array()
		for c in cur:
			for p in radj1[c]:
				if dist[p] > level + 1:
					dist[p] = level + 1
					nxt.append(p)
		# Прірва: з клітинок падіння — на напарника, тобто до будь-якої клітинки з відомою відстанню
		for c in out_cells:
			if dist[c] > level + 1:
				dist[c] = level + 1
				nxt.append(c)
		cur = nxt
		level += 1
		if level > 30:
			break
	return dist


## Нижня межа значущих кроків до цілі зі стану (A*). H_INF — ціль недосяжна навіть у послабленні.
func heuristic(st: PackedInt32Array) -> int:
	var hc := st[S_HEAVY]
	var lc := st[S_LIGHT]
	var hh := _h_at(h_exit[HEAVY], hc)
	var hl := _h_at(h_exit[LIGHT], lc)
	if hh >= H_INF or hl >= H_INF:
		return H_INF
	var h := hh + hl
	for si in star_cell.size():
		if st[S_STARS] & (1 << si):
			continue
		var sv := mini(_h_at(h_star[HEAVY][si], hc), _h_at(h_star[LIGHT][si], lc))
		if sv >= H_INF:
			return H_INF
		h = maxi(h, sv)
	return h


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
	var kb := level.kettlebell_cell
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
						out.append([OUT, pm])
					continue
				if j > _jmax(kind, k, y0 - cy[l]):
					continue
				var key := l * 64 + pm
				if not seen.has(key):
					seen[key] = true
					out.append([l, pm])
	return out


# === Досяжність ===================================================================

func _world_key(body: int, open: int, torn: int, st: PackedInt32Array, start: int) -> Variant:
	var arr := PackedInt32Array([body, open, torn, st[S_BELL], start])
	for i in n_crates:
		arr.append(st[S_CRATES + i])
	return arr


## Досяжність героя body у стані st (кешується за світом і стартом).
func reach_of(st: PackedInt32Array, body: int) -> Reach:
	var open := open_for(st, body)
	return reach_in(st, body, st[body], open)


func reach_in(st: PackedInt32Array, body: int, start: int, open: int) -> Reach:
	reach_calls += 1
	var torn := st[S_TORN]
	var key: Variant = _world_key(body, open, torn, st, start)
	if _reach_cache.has(key):
		reach_hits += 1
		return _reach_cache[key]
	var r := Reach.new()
	r.key = key
	r.vis.resize(N)
	if start < 0:
		_reach_cache[key] = r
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
			if t.first[c] >= 0 and floor_ok[body][c]:
				var y0 := cy[c]
				for ti in range(t.first[c], t.first[c] + t.count[c]):
					if (t.tdm[ti] & ~open) != 0 or (t.tpm[ti] & ~torn) != 0:
						continue
					if objs.size() > 0 and _path_blocked(t, ti, objs, cx[c], cy[c]):
						continue
					var l := _land(t.tx[ti], t.ta[ti], open, torn, objs, bell)
					if l == OUT:
						r.out = true
						continue
					if l < 0 or r.vis[l]:
						continue
					if t.tj[ti] > _jmax(t.kind, t.tk[ti], y0 - cy[l]):
						continue
					if not floor_ok[body][l] and not _top_ok(st, body, l, open, torn, objs):
						continue
					r.vis[l] = 1
					r.list.append(l)
			elif hero_can_stand(st, body, c, open):
				for res: Array in gen_concrete(t.kind, body, t.kmax, cx[c], cy[c], open, torn, objs, bell):
					var l: int = res[0]
					if l == OUT:
						r.out = true
						continue
					if not r.vis[l] and hero_can_stand(st, body, l, open):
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
	_reach_cache[key] = r
	return r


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
	while work.size() > 0 and guard_total < 64:
		guard_total += 1
		var item: Array = work.pop_back()
		var st: PackedInt32Array = item[0]
		var flags: int = item[1]
		var branched := false
		for guard in 24:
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
				if l == OUT:
					var p := st[1 - b]
					st[b] = p if hero_can_stand(st, b, p, open) else spawn_cell[b]
				elif l >= 0:
					st[b] = l
				changed = true
				break
			if changed:
				continue
			# Герой на піднятому краю дошки (застрибнув) перекидає її, якщо на нижньому краю нікого й нічого
			_seesaw_hop(st)
			for b in 2:
				if st[b] >= 0:
					st[S_STARS] |= star_touch[b][st[b]]
			break
		if branched:
			continue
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
func _canon(st: PackedInt32Array) -> void:
	for b in 2:
		var c := st[b]
		if c >= 0 and edge_at[c] >= 0:
			var o := edge_outer(c)
			if not _has_obj(st, o) and not (b == HEAVY and _has_obj(st, o - W)):
				st[b] = o
			continue
		if c >= 0 and lock_cell[c]:
			c = _lock_exit(st, b, c)
			st[b] = c
		if c < 0 or pin_relevant(st, b, c) or scc[b][c] < 0:
			continue
		if not floor_ok[b][c]:
			continue
		var lst: PackedInt32Array = scc_cells[b][scc[b][c]]
		for q in lst:
			if not _has_obj(st, q) and not (b == HEAVY and _has_obj(st, q - W)):
				st[b] = q
				break
		# Області, між якими герой зараз ходить туди й назад (через ящик, відчинені двері), — одна позиція
		# (лише через двері, відчинені назавжди: інакше губимо, з якого боку герой, коли двері зачиняться)
		if not dyn_merge:
			continue
		c = st[b]
		var perm_open := open_for(st, b) & _latched_open(st)
		var r := reach_in(st, b, c, perm_open)
		for q in scc_reps[b]:
			if q >= c:
				break
			if not r.vis[q]:
				continue
			var s2 := st.duplicate()
			s2[b] = q
			if reach_in(s2, b, q, perm_open).vis[c]:
				st[b] = q
				break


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
			var r2 := reach_of(s2, 1 - first)
			for e2 in exit_list[1 - first]:
				if r2.vis[e2]:
					return true
			break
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
		_succ_whip_heavy(st, combos, rh, out)
	if not (banned & BAN_PYRAMID):
		_succ_pyramid(st, combos, rh, rl, out)
	if permissive:
		_succ_heavy_on_light(st, combos, rh, rl, out)
	if allow_precision and not (banned & BAN_THROW):
		_succ_throw(st, combos, rh, rl, out)
	if allow_precision and not (banned & BAN_BUMP):
		_succ_bump(st, combos, rh, rl, out)
	if not (banned & BAN_SEESAW) and seesaw_row.size() > 0:
		_succ_drop_launch(st, combos, out)
		if allow_precision and not (banned & BAN_ROCK):
			_succ_rock(st, combos, out)
	if not (banned & BAN_TELEPORT):
		_succ_teleport(st, rh, rl, out)
	if permissive and not (banned & BAN_WEDGE):
		_succ_wedge(st, rh, rl, out)
	return out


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
	return [[rh, single(st[S_LIGHT])], [single(st[S_HEAVY]), rl], [hi, li]]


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
	r.key = PackedInt32Array([-7, c])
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
			# Звідти можна повернутися — та сама позиція (досяжність однакова)
			var s1 := st.duplicate()
			s1[b] = c
			target = not reach_in(s1, b, c, open_for(s1, b) & _latched_open(s1)).vis[st[b]]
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
	var key: Variant = [kind, base_r.key, new_r.key, mount_r.key]
	if _pair_cache.has(key):
		return _pair_cache[key]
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
				var k2 := a * N * 8 + l * 8 + mini(pm, 7)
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
				var k2 := a * N * 8 + l * 8 + mini(int(r2[1]), 7)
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
			var key := int(p[0]) * N * 8 + int(p[1]) * 8 + mini(int(p[2]), 7)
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


## Найбільше падіння героя (тайли) на піднятий край side дошки i з будь-якої клітинки досяжності r.
func _max_drop(st: PackedInt32Array, body: int, r: Reach, i: int, side: int) -> Array:
	var key := i * 2 + side
	if r.drop_cache.has(key):
		return r.drop_cache[key]
	var t: TrajTable = tables[K_HEAVY if body == HEAVY else K_LIGHT]
	var open := open_for(st, body)
	var torn := st[S_TORN]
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
	r.drop_cache[key] = res
	return res


## Герой падає на піднятий край, напарник на нижньому краю злітає.
func _succ_drop_launch(st: PackedInt32Array, combos: Array, out: Array) -> void:
	var objs := objs_of(st)
	var seen := {}
	var full: Array = [reach_of(st, HEAVY), reach_of(st, LIGHT)]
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
				var drop: Array = _max_drop(st, dropper, rd, i, up)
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
					var values: Array = ReachTable.VALUES["seesaw.duo.light" if flier == LIGHT else "seesaw.duo.heavy"]
					var best_cost := {}
					var order := PackedInt32Array()
					var last_ledge := -1
					for n in values.size():
						var h := float(values[n])
						var ledge := floori(h + (ReachTable.PERMISSIVE_TOL if permissive else 0.0))
						if ledge == last_ledge:
							continue
						last_ledge = ledge
						var cost := ReachTable.rock_cost(n + 1)
						for l in launch_landings(s1, flier, c, h):
							if best_cost.has(l) or (full[flier] as Reach).vis[l]:
								continue
							best_cost[l] = cost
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
