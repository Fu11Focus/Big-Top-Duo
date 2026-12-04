class_name PuzzleLift
extends PuzzleMech
## Ліфт-противага `u`/`v` у моделі розв'язувача, частина 2b (docs/design/solver-v2-plan.md, розділи 2–5;
## docs/design/abilities.md, «Ліфт-противага»). Полиця, канат і кільця — PuzzleMech (2a).
##
## Абстракція:
## - кожна платформа — 5 «воріт» (рядки шахти); зачинений (твердий) той рядок, де платформа зараз. Тоді підлога на
##   платформі, стеля під нею й падіння проходять через звичайні ворота ядра без нового коду;
## - положення — S_LIFT, по LIFT_BITS біт на ліфт: зсув u від −LIFT_REACH до +LIFT_REACH (u нижче на зсув, v вище),
##   як Sim.lift_offset у тайлах;
## - осідання (_settle_lifts): ціль = LIFT_REACH × знак(вага u − вага v) (вага крізь стос, weight_on), ліфт іде
##   по рядку, везе пасажирів зі стосом, виштовхує вбік тих, хто під платформою, а якщо нікуди чи стос уперся в стелю —
##   стоїть. Проміжні положення ±1 з'являються лише від блокування;
## - «шпильки»: клітинки над шахтою — окремі стани героя (pin_relevant), з них немає ребер в областях (_scc_cut), а там,
##   де вага героя зрушила б ліфт, — і в досяжності (_adj_stop): ступив — це окремий перехід із осіданням;
## - перехід, що зрушив ліфт, — F_LIFT і +1 до ціни (_emit);
## - голова важкого під платформою вміщається (head_free_gates): брус платформи — чверть тайла по верху клітинки.
##
## Режими: консервативний — лише рівноважні положення, атомарно (ступив — ліфт осів); дозвільний — ще й «ступив і
## побіг, поки осідає» (LIFT_LAG, F_TIGHT) і, якщо lift_air_weight вимкнено, старе «накачування» стрибками.

## Скільки бітів S_LIFT на один ліфт (зсув + LIFT_REACH: 0…4).
const LIFT_BITS := 3
## Рядків у шахті однієї платформи: хід угору й униз від рівноваги плюс сама рівновага.
const LIFT_ROWS := 2 * LevelData.LIFT_REACH + 1
## Дозвільний режим, «ступив і побіг»: на скільки клітинок від місця, де герой ступив на платформу, що осідає під ним,
## він ще встигає відштовхнутися зі старої висоти. Sim: платформа йде 2 тайли/с (Sim.LIFT_SPEED), важкий біжить
## ≈4.5 тайла/с — за 2 клітинки вона осідає менш ніж на тайл (уступ ще бере). Правило 3 кімнат із ліфтом: платформа
## завширшки 2 — встигає, 6 — ні.
const LIFT_LAG := 2
## Зсув поля «платформа, яку герой тримає» в _reach_extra (нижче — маска платформ, по 2 біти на ліфт).
const LIFT_HELD_SHIFT := 20

## Чи важить герой на платформі, поки летить над нею після стрибка (Sim.lift_weight, Player.lift_air). true — як у Sim.
## false — старе правило: у стрибку платформа порожня й їде вгору, тож дозвільний пошук знаходить «накачування»
## (фікстура). Перемкнув після побудови — виклич _clear_caches().
var lift_air_weight := true

var n_lifts := 0
## [ліфт × 2 + бік] (бік 0 — u, 1 — v): рядок платформи в рівновазі, перша колонка, ширина.
var lift_row := PackedInt32Array()
var lift_x0 := PackedInt32Array()
var lift_len := PackedInt32Array()
## [ліфт × 5 + зсув + LIFT_REACH] → маска воріт, зачинених за цього зсуву (рядки обох платформ).
var lift_closed := PackedInt32Array()
## Усі ворота-рядки ліфтів.
var lift_gates_all := 0
## Клітинка шахти → ліфт × 2 + бік, або -1.
var lift_cell_side := PackedInt32Array()
## Клітинки, де тіло стоїть ногами на якомусь рядку шахти (над воротами ліфта): «шпильки».
var lift_pin := PackedByteArray()
## Індекси тіл у стані: герої за id, далі ящики (сталий порядок, як у Sim).
var _bodies := PackedInt32Array()

## Послаблення (PuzzleRelax), оголошено тут, бо задає ліфт. rel_r_cap — скільки перенесень перебираємо в межі
## r + A(r): ліфт переносить кілька предметів одразу, тож «нових місць ≤ r» не тримається, і після r_cap — найслабша
## межа (-1 — без обмеження). _rel_rise_cost — скільки перенесень коштує підняти ящик вище, ніж він лежить (H_INF —
## неможливо; ліфт робить це можливим).
var rel_r_cap := -1
var _rel_rise_cost := H_INF


## Чи вміє модель ліфти цієї карти. Так: усі ліфти LevelData.
static func lift_supported(_lvl: LevelData) -> bool:
	return true


## Ворота й дані ліфтів. Викликає PuzzleModel._init після _build_mech, до _build_falls.
func _build_lift() -> void:
	n_lifts = level.lifts.size()
	assert(n_lifts * LIFT_BITS <= 31 and n_lifts * 2 <= LIFT_HELD_SHIFT, "PuzzleLift: забагато ліфтів для S_LIFT")
	lift_cell_side.resize(N)
	lift_cell_side.fill(-1)
	lift_pin.resize(N)
	var gate_of := PackedInt32Array()
	for i in n_lifts:
		for side in 2:
			var seg := level.lift_seg(i, side)
			lift_row.append(int(seg.row))
			lift_x0.append(int(seg.x0))
			lift_len.append(int(seg.len))
			for k in LIFT_ROWS:
				var y := int(seg.row) - LevelData.LIFT_REACH + k
				var cells := PackedInt32Array()
				for x in range(int(seg.x0), int(seg.x0) + int(seg.len)):
					var c := y * W + x
					cells.append(c)
					lift_cell_side[c] = i * 2 + side
					if y > 0:
						lift_pin[c - W] = 1
				var g := _add_gate(GATE_LIFT, i * 10 + side * LIFT_ROWS + k, cells)
				gate_of.append(g)
				lift_gates_all |= 1 << g
	for i in n_lifts:
		for o in range(-LevelData.LIFT_REACH, LevelData.LIFT_REACH + 1):
			var m := 0
			for side in 2:
				var k := (o if side == 0 else -o) + LevelData.LIFT_REACH
				m |= 1 << gate_of[(i * 2 + side) * LIFT_ROWS + k]
			lift_closed.append(m)
	head_free_gates |= lift_gates_all
	whip_through_gates |= lift_gates_all
	_bodies = PackedInt32Array([S_HEAVY, S_LIGHT])
	for oi in level.crate_cells.size():
		_bodies.append(S_CRATES + oi)
	if n_lifts > 0:
		rel_r_cap = 1
		_rel_rise_cost = 1


## Таблиці траєкторій ліфтів: окремих не треба (платформа — ворота).
func _build_lift_tables() -> void:
	pass


## Положення ліфтів у стартовому стані: усі в рівновазі, як на карті (далі осідання).
func _start_lift(st: PackedInt32Array) -> void:
	var v := 0
	for i in n_lifts:
		v |= LevelData.LIFT_REACH << (LIFT_BITS * i)
	st[S_LIFT] = v


# === Стан ліфта ======================================================================

## Зсув ліфта i у стані: −LIFT_REACH…+LIFT_REACH (u нижче на стільки тайлів, v вище).
func lift_offset(st: PackedInt32Array, i: int) -> int:
	return ((st[S_LIFT] >> (LIFT_BITS * i)) & 7) - LevelData.LIFT_REACH


func _set_offset(st: PackedInt32Array, i: int, o: int) -> void:
	var sh := LIFT_BITS * i
	st[S_LIFT] = (st[S_LIFT] & ~(7 << sh)) | ((o + LevelData.LIFT_REACH) << sh)


## Рядок платформи side ліфта i за зсуву o (клітинки воріт; тіла на ній стоять рядком вище).
func _plat_row(i: int, side: int, o: int) -> int:
	var k := i * 2 + side
	return lift_row[k] + (o if side == 0 else -o)


func _lift_open(st: PackedInt32Array) -> int:
	if n_lifts == 0:
		return 0
	var closed := 0
	for i in n_lifts:
		closed |= lift_closed[i * LIFT_ROWS + lift_offset(st, i) + LevelData.LIFT_REACH]
	return lift_gates_all & ~closed


## Вага на платформі side ліфта i за зсуву o (крізь стос, як Sim.weight_on); exclude — герой, якого не рахуємо.
func _side_weight(st: PackedInt32Array, i: int, side: int, o: int, exclude := -1) -> int:
	var k := i * 2 + side
	var y := _plat_row(i, side, o) - 1
	var total := 0
	for x in range(lift_x0[k], lift_x0[k] + lift_len[k]):
		total += _weight_at(st, y * W + x, exclude)
	return total


## Куди їде ліфт i: важча u — униз (+LIFT_REACH), важча v — угору (−LIFT_REACH), рівно — рівновага (Sim._update_lifts).
## exclude — герой, якого не рахуємо; add_w додається на бік add_side (так, ніби там став герой).
func _lift_target(st: PackedInt32Array, i: int, exclude := -1, add_side := -1, add_w := 0) -> int:
	var o := lift_offset(st, i)
	var wu := _side_weight(st, i, 0, o, exclude) + (add_w if add_side == 0 else 0)
	var wv := _side_weight(st, i, 1, o, exclude) + (add_w if add_side == 1 else 0)
	return LevelData.LIFT_REACH * signi(wu - wv)


## Чи зрушить якийсь ліфт у стані st (ціль осідання не та, де ліфт стоїть). Для поштовху (PuzzleModel._succ_push): ящик, що
## заїхав на платформу (чи той, хто штовхає, ступив на неї або зійшов), рушає ліфт уже під час поштовху. Sim: платформа
## йде 2 тайли/с (Sim.LIFT_SPEED), важкий штовхає ящик 2.25 тайла/с (CRATE_PUSH_SHARE_HEAVY) — ящик не встигає з'їхати з
## платформи, осідає разом із нею й упирається в стіну шахти (tests/test_generated_rooms.gd, фікстура в solver_fixtures).
func push_moves_lift(st: PackedInt32Array) -> bool:
	for i in n_lifts:
		if _lift_target(st, i) != lift_offset(st, i):
			return true
	return false


## На якій платформі (ліфт × 2 + бік) стоїть тіло з ногами в c — прямо чи на стосі ящиків, або -1.
func _riding_side(st: PackedInt32Array, c: int) -> int:
	if c < 0:
		return -1
	var q := c + W
	while q < N and _has_obj(st, q):
		q += W
	if q >= N:
		return -1
	var sc := lift_cell_side[q]
	if sc < 0 or cy[q] != _plat_row(sc >> 1, sc & 1, lift_offset(st, sc >> 1)):
		return -1
	return sc


## Ліфт, на платформі якого стоїть (зі стосом) тіло з клітинки c, або -1. Для метрик (PuzzleMetrics).
func lift_under(st: PackedInt32Array, c: int) -> int:
	if n_lifts == 0:
		return -1
	var sc := _riding_side(st, c)
	return sc >> 1 if sc >= 0 else -1


# === Досяжність і «шпильки» ============================================================

## Що змінює ребра руху героя body (ключ кешу досяжності): біти 0…19 — платформи (ліфт × 2 + бік), на які ступати —
## окремий перехід, бо його вага (без стосу) зрушила б ліфт (платформа, на якій він уже стоїть, — ні: ліфт уже осів під
## ним); біти від LIFT_HELD_SHIFT — 1 + платформа, яку він тримає своєю вагою (без нього ліфт поїде), або 0. Зійти з
## такої платформи — теж окремий перехід: далі вже інший світ (інакше герой, зійшовши, ходив би світом, де ліфт стоїть).
func _reach_extra(st: PackedInt32Array, body: int) -> int:
	if n_lifts == 0 or st[body] < 0:
		return 0
	var wb := WEIGHT_HEAVY if body == HEAVY else WEIGHT_LIGHT
	var m := 0
	var held := false
	for i in n_lifts:
		var now := _lift_target(st, i)
		if _lift_target(st, i, body) != now:
			held = true
		for side in 2:
			if _lift_target(st, i, body, side, wb) != now:
				m |= 1 << (i * 2 + side)
	if held:
		var sc := _riding_side(st, st[body])
		if sc >= 0:
			m |= (sc + 1) << LIFT_HELD_SHIFT
	return m


func _adj_stop(st: PackedInt32Array, _body: int, c: int, extra: int) -> bool:
	var sc := _riding_side(st, c)
	if sc >= 0 and (extra >> sc) & 1 == 1:
		return true
	var held := (extra >> LIFT_HELD_SHIFT) - 1
	return held >= 0 and sc != held


func _scc_cut(_b: int, c: int) -> bool:
	return n_lifts > 0 and lift_pin[c] == 1


## Платформа: важить, на якій саме (вага), тож герой на ній — окремий стан.
func pin_relevant(st: PackedInt32Array, b: int, c: int) -> bool:
	if n_lifts > 0 and lift_pin[c] and _riding_side(st, c) >= 0:
		return true
	return super(st, b, c)


## Герой b тримає ліфт: без його ваги ліфт поїхав би.
func _holds_mech(st: PackedInt32Array, b: int) -> bool:
	if n_lifts == 0 or st[b] < 0:
		return false
	for i in n_lifts:
		if _lift_target(st, i, b) != _lift_target(st, i):
			return true
	return false


## Як у ядрі, а героя на платформі — до найлівішої клітинки, куди він тією самою платформою дійде (вага та сама).
func _canon(st: PackedInt32Array) -> void:
	super(st)
	if n_lifts == 0:
		return
	var open := -1
	for b in 2:
		var c := st[b]
		if c < 0 or c + W >= N or lift_cell_side[c + W] < 0 or _riding_side(st, c) < 0:
			continue
		var sc := lift_cell_side[c + W]
		if open < 0:
			open = open_global(st)
		var q := c
		while cx[q] > lift_x0[sc] and hero_can_stand(st, b, q - 1, open):
			q -= 1
		st[b] = q


## Цікаві місця для ящика: ще й клітинки над шахтами та поруч із ними (ящик на платформі важить; зсунутий з неї — ні).
func _build_spots() -> void:
	super()
	for k in lift_row.size():
		for y in range(lift_row[k] - LevelData.LIFT_REACH - 1, lift_row[k] + LevelData.LIFT_REACH):
			if y < 0:
				continue
			for x in range(lift_x0[k] - 1, lift_x0[k] + lift_len[k] + 1):
				if x >= 0 and x < W and base[y * W + x] != LevelData.SOLID:
					spot[y * W + x] = 1


# === Осідання ===========================================================================

## Ліфти в осіданні: перший ліфт, якому є куди їхати й ніщо не заважає, — на рядок до цілі (F_LIFT). Ядро викликає
## гачок знову, доки ліфти не стануть (кожен крок — новий підрахунок ваги, як у Sim щокроку).
func _settle_lifts(st: PackedInt32Array, _work: Array, flags: int) -> int:
	for i in n_lifts:
		var o := lift_offset(st, i)
		var t := _lift_target(st, i)
		if t != o and _lift_step(st, i, signi(t - o)):
			return flags | F_LIFT
	return SETTLE_SAME


## Тіла на платформі side ліфта i за зсуву o: ті, хто стоїть на ній ногами, і їхні стоси (від нижніх до верхніх).
func _riders(st: PackedInt32Array, i: int, side: int, o: int) -> PackedInt32Array:
	var k := i * 2 + side
	var y := _plat_row(i, side, o) - 1
	var out := PackedInt32Array()
	for idx in _bodies:
		var c := st[idx]
		if c >= 0 and cy[c] == y and cx[c] >= lift_x0[k] and cx[c] < lift_x0[k] + lift_len[k]:
			out.append(idx)
	var j := 0
	while j < out.size():
		var top := st[out[j]] - _body_h(out[j]) * W
		for idx in _bodies:
			if st[idx] >= 0 and st[idx] == top and not out.has(idx):
				out.append(idx)
		j += 1
	return out


## Чи займає якесь тіло (крім skip) клітинку q (ноги чи голова важкого).
func _taken(st: PackedInt32Array, q: int, skip: PackedInt32Array) -> bool:
	for idx in _bodies:
		var c := st[idx]
		if c < 0 or skip.has(idx):
			continue
		if c == q or (idx == S_HEAVY and c - W == q):
			return true
	return false


## Зсуває ліфт i на рядок у бік d (u униз при d > 0) разом із пасажирами. «Виштовхни або не рухайся» (Sim._try_move_lift):
## униз — тих, хто під платформою (крім голови важкого), вбік (_evict_cell); угору — стос не може влізти в тверде чи
## в інше тіло. Не вийшло — стан не змінено, false.
func _lift_step(st: PackedInt32Array, i: int, d: int) -> bool:
	var o := lift_offset(st, i)
	var w := st.duplicate()
	_set_offset(w, i, o + d)
	var open := open_global(w)
	var torn := w[S_TORN]
	var riders: Array[PackedInt32Array] = [_riders(st, i, 0, o), _riders(st, i, 1, o)]
	var all_r := riders[0].duplicate()
	all_r.append_array(riders[1])
	var no_objs := PackedInt32Array()
	for side in 2:
		var dy := d if side == 0 else -d
		var k := i * 2 + side
		if dy < 0:
			# Угору: кожна нова клітинка стосу — або чиясь із пасажирів, або вільна
			for idx in riders[side]:
				for h in _body_h(idx):
					var nq := st[idx] - (h + 1) * W
					if nq < 0:
						return false
					if _taken_by(st, nq, all_r):
						continue
					if _taken(st, nq, all_r):
						return false
					var op := open | (head_free_gates if h > 0 else 0)
					if not _cell_c(cx[nq], cy[nq], op, torn, no_objs, false):
						return false
		else:
			# Униз: хто стоїть у рядку, куди заходить платформа, — убік
			var y := _plat_row(i, side, o) + 1
			for idx in _bodies:
				var c := w[idx]
				if c < 0 or all_r.has(idx) or cy[c] != y or cx[c] < lift_x0[k] or cx[c] >= lift_x0[k] + lift_len[k]:
					continue
				var t := _evict_cell(w, idx, k, open)
				if t < 0:
					return false
				w[idx] = t
	for side in 2:
		var dy := d if side == 0 else -d
		for idx in riders[side]:
			w[idx] = st[idx] + dy * W
	for j in st.size():
		st[j] = w[j]
	return true


## Чи займає клітинку q хтось із тіл list.
func _taken_by(st: PackedInt32Array, q: int, list: PackedInt32Array) -> bool:
	for idx in list:
		var c := st[idx]
		if c >= 0 and (c == q or (idx == S_HEAVY and c - W == q)):
			return true
	return false


## Куди платформа k (ліфт × 2 + бік) виштовхує тіло idx з-під себе (Sim._evict): на ближчий за центром бік від середини
## платформи, рівно посередині — у бік старту героя чи дому ящика; там тісно — на інший. -1 — нікуди.
func _evict_cell(st: PackedInt32Array, idx: int, k: int, open: int) -> int:
	var c := st[idx]
	var mid2 := 2 * lift_x0[k] + lift_len[k]
	var cen2 := 2 * cx[c] + 1
	var first := -1 if cen2 < mid2 else 1
	if cen2 == mid2:
		var home := spawn_cell[idx] if idx <= S_LIGHT else crate_home[idx - S_CRATES]
		first = -1 if 2 * cx[home] + 1 <= mid2 else 1
	for s: int in [first, -first]:
		var x := lift_x0[k] - 1 if s < 0 else lift_x0[k] + lift_len[k]
		if x < 0 or x >= W:
			continue
		var t := cy[c] * W + x
		if _fits_body(st, idx, t, open):
			return t
	return -1


# === Переходи =========================================================================

## Перехід, що зрушив ліфт, коштує на 1 більше (F_LIFT; окрема значуща подія — і для допустимості евристики: дія ліфта
## не збігається з перенесеннями, які рахує послаблення). BAN_LIFT — такі переходи відкидаємо.
func _emit(out: Array, st: PackedInt32Array, cost: int, kind: int, actor: int, obj: int, dest: int, flags: int,
		aux := -4) -> void:
	for r: Array in settle_new(st, flags):
		var f: int = r[1]
		var c := cost
		if f & F_LIFT and not (flags & F_LIFT):
			if banned & BAN_LIFT:
				continue
			c += 1
		out.append([r[0], c, act(kind, actor, obj, dest, f, aux)])


## Наступники ліфтів (лише дозвільний режим): «ступив і побіг» і, з вимкненим lift_air_weight, «накачування».
func _succ_lift(st: PackedInt32Array, rh: Reach, rl: Reach, out: Array) -> void:
	if n_lifts == 0 or not permissive or banned & BAN_LIFT:
		return
	for b in 2:
		var r := rh if b == HEAVY else rl
		_succ_run(st, b, r, out)
		if not lift_air_weight:
			_succ_pump(st, b, r, out)


## «Ступив і побіг»: герой ступає на платформу, яку його вага зрушила б, і, поки вона осідає, пробігає до LIFT_LAG
## клітинок і стрибає зі старої висоти (F_TIGHT). Приземлення — ті, яких він інакше не досягає.
func _succ_run(st: PackedInt32Array, b: int, r: Reach, out: Array) -> void:
	var extra := _reach_extra(st, b)
	if extra == 0:
		return
	var open := open_for(st, b)
	var torn := st[S_TORN]
	var objs := objs_of(st)
	var kind := K_HEAVY if b == HEAVY else K_LIGHT
	var kmax := ledge_heavy if b == HEAVY else ledge_light
	var seen := {}
	for e in r.list:
		var sc := _riding_side(st, e)
		if sc < 0 or (extra >> sc) & 1 == 0 or lift_cell_side[e + W] != sc:
			continue
		var s0 := st.duplicate()
		for dir: int in [-1, 1]:
			var q := e
			for step in LIFT_LAG + 1:
				if step > 0:
					var nq := q + dir
					if cx[q] + dir < 0 or cx[q] + dir >= W or lift_cell_side[nq + W] != sc:
						break
					s0[b] = nq
					if not hero_can_stand(s0, b, nq, open):
						break
					q = nq
				if step == 0 and dir == 1:
					continue   # стрибок із самої клітинки входу вже розглянуто
				for res: Array in gen_concrete(kind, b, kmax, cx[q], cy[q], open, torn, objs):
					var l: int = res[0]
					if l < 0 or r.vis[l] or seen.has(l) or _riding_side(st, l) == sc:
						continue
					var s2 := st.duplicate()
					s2[b] = l
					if not hero_can_stand(s2, b, l, open):
						continue
					seen[l] = true
					_emit(out, s2, 1, A_LIFT, b, -1, l, F_LIFT | F_TIGHT)


## «Накачування» (старе правило, lift_air_weight = false): герой підстрибує на платформі, у стрибку вона порожня й
## іде вгору, і так до положення, як без нього. Звідти — стрибок туди, куди інакше не дістати (F_TIGHT).
func _succ_pump(st: PackedInt32Array, b: int, r: Reach, out: Array) -> void:
	var sc := _riding_side(st, st[b])
	if sc < 0:
		return
	var i := sc >> 1
	var side := sc & 1
	var t := _lift_target(st, i, b)
	var o := lift_offset(st, i)
	var d := signi(t - o)
	# Накачує лише вгору для себе: u угору — зсув меншає, v угору — більшає
	if d == 0 or (d > 0) != (side == 1):
		return
	var sp := st.duplicate()
	var seen := {}
	while lift_offset(sp, i) != t:
		if not _lift_step(sp, i, d):
			break
		var rp := reach_in(sp, b, sp[b], open_for(sp, b))
		for l in rp.list:
			if r.vis[l] or seen.has(l) or _riding_side(sp, l) == sc:
				continue
			seen[l] = true
			var s2 := sp.duplicate()
			s2[b] = l
			_emit(out, s2, 1, A_LIFT, b, -1, l, F_LIFT | F_TIGHT)


# === Послаблення ========================================================================

## Заглушка: справжнє — PuzzleRelax._rel_add (перевизначає; виклик з _rel_lift іде туди).
func _rel_add(_b: int, _src: int, _dst: int, _cls: int, _cost: int, _v: int, _dm: int, _aux: int) -> void:
	pass


## Ребра послаблення ліфтів для тіла b: на платформі герой їде на будь-який її рядок даром (REL_MOVE = 0, ціна 0) —
## рядки й так підлога, а шахта прохідна як ворота, але вгору вузькою шахтою стрибком не вилізти.
func _rel_lift(b: int) -> void:
	for k in lift_row.size():
		var cells := PackedInt32Array()
		for y in range(lift_row[k] - LevelData.LIFT_REACH - 1, lift_row[k] + LevelData.LIFT_REACH):
			for x in range(lift_x0[k], lift_x0[k] + lift_len[k]):
				if y < 0 or not floor_ok[b][y * W + x]:
					continue
				if b == HEAVY and (y < 1 or _solid_static(x, y - 1)):
					continue
				cells.append(y * W + x)
		for a in cells:
			for c in cells:
				if a != c:
					_rel_add(b, a, c, 0, 0, 0, 0, 0)
