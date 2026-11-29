class_name PuzzleMech
extends PuzzleCore
## Механіки v2 у моделі розв'язувача, частина 2a (docs/design/solver-v2-plan.md, розділи 2–5): крихка полиця `=`,
## канат `~` із зоною натягу `T`, кільця `@`. Ліфт — окремий файл (PuzzleLift, 2b).
##
## Полиця — ворота (_add_gate(GATE_SHELF)): ціла — тверда, зламана (біт у S_BROKEN) — порожня. Легкому вона підлога;
## важкому й ящику — ні: клітинки над цілою полицею з підлоги важкого прибрано, ящика ціла полиця не тримає
## (PuzzleCore._obj_supported). Приземлення важкого на полицю — дія A_BREAK (ціна 1); в осіданні вага ≥ FRAGILE_BREAK
## ламає полицю (F_BREAK), і всі, хто на ній, падають. Зламана полиця — відчинена назавжди (_latched_open).
## BAN_BREAK забороняє лише дію A_BREAK (важкий ламає сам); ящик, що впав чи заїхав на полицю, ламає її й так.
##
## Канат — одностороння підлога лише для легкого, лише коли натягнутий (вид 4 у PuzzleCore._fall_entries, f_rope).
## Натягує лише важкий (S_ROPE): A_GRIP у зоні T на твердому (ціна 1), поки тримає — досяжність порожня (ні кроку, ні
## стрибка, ні дій), лише A_RELEASE (ціна 0). Важкий, що опинився поза своєю зоною, відпускає канат (_settle_ropes),
## легкий з провислого каната падає (PuzzleCore.hero_can_stand). Закинути легкого на канат ударом пузом із зони T чи
## кидком із сусідньої K і взятися — precision (A_GRIP з F_PRECISION | F_SYNC).
##
## Кільце — дія A_RING (ціна 0): легкий батогом летить під кільце й падає з кермуванням. Таблиця траєкторій
## з клітинок підлоги легкого — _build_rings; режими: консервативний — з підлоги із запасом дальності, precision — на
## межі дальності чи з повітря (стрибок і батіг), дозвільний — ще й ривок після зависання (F_TIGHT).

## Вага, від якої ламається крихка полиця, як Sim.FRAGILE_BREAK_WEIGHT (звіряє тест): важкий, ящик, легкий на ящику.
const FRAGILE_BREAK := 2
## Вага, яку тримає натягнутий канат, як Sim.ROPE_CARRY_WEIGHT (звіряє тест): лише легкий.
const ROPE_CARRY := 1
## Запас дальності батога до кільця в консервативному режимі, тайлів (задумана дія — не на межі).
const RING_RANGE_MARGIN := 0.5
## Легкий може стояти будь-де в своїй клітинці: на стільки тайлів ближче до кільця в режимі precision.
const RING_CELL_SLACK := 0.22
## Найдальше вбік після зависання під кільцем, клітинок, що перебираємо в таблиці (кермування далі не дістає).
const RING_STEER_MAX := 8
## Легкий у коді дії як «з чим» (act_obj).
const OBJ_LIGHT := 1
## Вид ребра послаблення «власний рух» (PuzzleRelax.REL_MOVE; тут — щоб PuzzleMech компілювався без PuzzleRelax).
const REL_MOVE_MECH := 0

## Полиці: номер воріт і клітинки над полицею (ноги того, хто на ній стоїть); клітинка → полиця під ногами, або -1.
var shelf_gate := PackedInt32Array()
var shelf_top: Array[PackedInt32Array] = []
var shelf_top_at := PackedInt32Array()
var n_ropes := 0
## Клітинка → канат, за який важкий тут може взятися (зона T, стоїть на твердому), або -1.
var rope_grip_at := PackedInt32Array()
## Кільця: траєкторії з клітинок підлоги легкого (ring_first[c] — початок, -1 — немає). По траєкторії: стовпчик, куди
## легкий кермує, рядок зависання, стовпчик кільця, зсув убік, ворота й афіші на лінії батога й шляху, режим (0 —
## консервативний, F_PRECISION).
var ring_first := PackedInt32Array()
var ring_count := PackedInt32Array()
var _r_x := PackedInt32Array()
var _r_a := PackedInt32Array()
var _r_rx := PackedInt32Array()
var _r_j := PackedInt32Array()
var _r_dm := PackedInt32Array()
var _r_pm := PackedInt32Array()
var _r_tier := PackedInt32Array()
## Падіння після зависання під кільцем, рядків → на скільки клітинок убік легкий долітає кермуванням.
var _ring_steer := PackedInt32Array()
## Досяжність важкого, що тримає канат: порожня (він не рухається й нічого не робить, крім A_RELEASE).
var _held_reach: Reach = null


## Чи вміє модель механіки 2a цієї карти: полиці, канати й кільця — так.
static func mech_supported(_lvl: LevelData) -> bool:
	return true


## Ворота-полиці й канати. Викликає PuzzleModel._init після _build_grid, до _build_falls.
func _build_mech() -> void:
	shelf_top_at.resize(N)
	shelf_top_at.fill(-1)
	for i in level.fragiles.size():
		var f: Dictionary = level.fragiles[i]
		var cells := PackedInt32Array()
		var tops := PackedInt32Array()
		for x in range(int(f.x0), int(f.x0) + int(f.len)):
			var c := int(f.row) * W + x
			cells.append(c)
			if c >= W:
				tops.append(c - W)
				shelf_top_at[c - W] = i
		shelf_gate.append(_add_gate(GATE_SHELF, i, cells))
		shelf_top.append(tops)
	n_ropes = level.ropes.size()
	assert(n_ropes <= 31, "PuzzleMech: канатів більше за 31 (маска S_ROPE)")
	if n_ropes > 0:
		rope_at.resize(N)
		rope_at.fill(-1)
		f_rope.resize(N)
		for k in n_ropes:
			var r: Dictionary = level.ropes[k]
			for x in range(int(r.x0), int(r.x0) + int(r.len)):
				var c := int(r.row) * W + x
				rope_at[c] = k
				if c >= W:
					f_rope[c - W] |= 1 << k


## Після підлог і таблиць: важкий не стоїть на цілій полиці, клітинки хвату, таблиця кілець.
func _build_mech_tables() -> void:
	for tops in shelf_top:
		for c in tops:
			floor_ok[HEAVY][c] = 0
	rope_grip_at.resize(N)
	rope_grip_at.fill(-1)
	for c in N:
		if level.zones[c] == LevelData.ZONE_TENSION and floor_ok[HEAVY][c]:
			rope_grip_at[c] = level.rope_of_zone_cell(cx[c], cy[c])
	_held_reach = Reach.new()
	_held_reach.vis.resize(N)
	_held_reach.unreached_done = true
	_reach_seq += 1
	_held_reach.id = _reach_seq
	_build_rings()


func _start_mech(st: PackedInt32Array) -> void:
	st[S_BROKEN] = 0
	st[S_ROPE] = 0


## Ворота-полиці, відчинені в стані: зламані.
func _mech_open(st: PackedInt32Array) -> int:
	var m := 0
	var br := st[S_BROKEN]
	if br == 0:
		return 0
	for i in shelf_gate.size():
		if (br >> i) & 1:
			m |= 1 << shelf_gate[i]
	return m


## Відчинені назавжди: двері з зафіксованими плитами й зламані полиці (полиця не відновлюється).
func _latched_open(st: PackedInt32Array) -> int:
	return super(st) | _mech_open(st)


## Важкий, що тримає канат, стоїть на місці й нічого не робить — досяжність порожня.
func reach_of(st: PackedInt32Array, body: int) -> Reach:
	if body == HEAVY and st[S_ROPE] != 0:
		return _held_reach
	return super(st, body)


## Клітинка того, хто тримає канат, важить: зійде — канат провисне.
func pin_relevant(st: PackedInt32Array, b: int, c: int) -> bool:
	if b == HEAVY and st[S_ROPE] != 0:
		return true
	return super(st, b, c)


# === Осідання =======================================================================

## Вага ≥ FRAGILE_BREAK на цілій полиці ламає її всю й назавжди (F_BREAK); хто стояв, падає далі в осіданні.
func _settle_shelves(st: PackedInt32Array, _work: Array, flags: int) -> int:
	for i in shelf_gate.size():
		if (st[S_BROKEN] >> i) & 1:
			continue
		if weight_on(st, shelf_top[i]) >= FRAGILE_BREAK:
			st[S_BROKEN] |= 1 << i
			return flags | F_BREAK
	return SETTLE_SAME


## Важкий тримає канат, лише стоячи в його зоні на твердому: зрушив (падіння, виштовхування, будь-яка дія) —
## відпустив. Легкий з провислого каната падає далі в осіданні (hero_can_stand).
func _settle_ropes(st: PackedInt32Array, _work: Array, flags: int) -> int:
	if st[S_ROPE] == 0:
		return SETTLE_SAME
	var h := st[S_HEAVY]
	var keep := 0
	if h >= 0 and rope_grip_at[h] >= 0 and hero_can_stand(st, HEAVY, h, open_global(st)) \
			and not (cy[h] + 1 < H and _has_obj(st, h + W)):
		keep = 1 << rope_grip_at[h]
	var nr := st[S_ROPE] & keep
	if nr == st[S_ROPE]:
		return SETTLE_SAME
	st[S_ROPE] = nr
	return flags


# === Дії =============================================================================

## Наступники механік 2a: A_RELEASE, A_BREAK, A_GRIP (і закидання на канат), A_RING.
func _succ_mech(st: PackedInt32Array, rh: Reach, rl: Reach, out: Array) -> void:
	if st[S_ROPE] != 0:
		for k in n_ropes:
			if (st[S_ROPE] >> k) & 1:
				var s2 := st.duplicate()
				s2[S_ROPE] &= ~(1 << k)
				_emit(out, s2, 0, A_RELEASE, HEAVY, -1, st[S_HEAVY], 0)
	else:
		if not (banned & BAN_BREAK) and st[S_BROKEN] != (1 << shelf_gate.size()) - 1:
			_succ_break(st, rh, out)
		if n_ropes > 0 and not (banned & BAN_GRIP):
			_succ_grip(st, rh, out)
			if allow_precision:
				_succ_rope_toss(st, rh, rl, out)
	if ring_first.size() > 0 and not level.rings.is_empty() and not (banned & BAN_RING):
		_succ_ring(st, rl, out)


## Важкий стрибає чи ступає на цілу полицю (там він не стоїть — полиця ламається, осідання опускає його далі).
func _succ_break(st: PackedInt32Array, rh: Reach, out: Array) -> void:
	var open := open_for(st, HEAVY)
	var torn := st[S_TORN]
	var objs := objs_of(st)
	var t: TrajTable = tables[K_HEAVY]
	var seen := {}
	var order := PackedInt32Array()
	for c in rh.list:
		if t.first[c] >= 0 and floor_ok[HEAVY][c]:
			for ti in range(t.first[c], t.first[c] + t.count[c]):
				if (t.tdm[ti] & ~open) != 0 or (t.tpm[ti] & ~torn) != 0:
					continue
				if objs.size() > 0 and _path_blocked(t, ti, objs, cx[c], cy[c]):
					continue
				var l := _land(t.tx[ti], t.ta[ti], open, torn, objs)
				if l < 0 or seen.has(l) or not _shelf_intact_under(st, l):
					continue
				if t.tj[ti] > _jmax(K_HEAVY, t.tk[ti], cy[c] - cy[l]):
					continue
				seen[l] = true
				order.append(l)
		elif hero_can_stand(st, HEAVY, c, open):
			for res: Array in gen_concrete(K_HEAVY, HEAVY, ledge_heavy, cx[c], cy[c], open, torn, objs):
				var l: int = res[0]
				if l >= 0 and not seen.has(l) and _shelf_intact_under(st, l):
					seen[l] = true
					order.append(l)
	for l in order:
		var s2 := st.duplicate()
		s2[S_HEAVY] = l
		_emit(out, s2, 1, A_BREAK, HEAVY, -1, l, F_BREAK)


## Клітинка l — над цілою полицею (ноги на полиці).
func _shelf_intact_under(st: PackedInt32Array, l: int) -> bool:
	var i := shelf_top_at[l]
	return i >= 0 and (st[S_BROKEN] >> i) & 1 == 0


## Важкий береться за канат: перша (за номером) клітинка зони T каната в його досяжності, де він стоїть на твердому.
## Котра саме клітинка зони — не важить (канонізація T).
func _succ_grip(st: PackedInt32Array, rh: Reach, out: Array) -> void:
	for k in n_ropes:
		for g in rh.list:
			if rope_grip_at[g] != k or not _can_grip(st, g, k):
				continue
			var s2 := st.duplicate()
			s2[S_HEAVY] = g
			s2[S_ROPE] = 1 << k
			_emit(out, s2, 1, A_GRIP, HEAVY, -1, g, 0)
			break


## Важкий у клітинці g може взятися за канат k: стоїть на твердому (не на ящику).
func _can_grip(st: PackedInt32Array, g: int, k: int) -> bool:
	var s2 := st.duplicate()
	s2[S_HEAVY] = g
	s2[S_ROPE] = 1 << k
	return hero_can_stand(s2, HEAVY, g, open_global(s2)) and not (cy[g] + 1 < H and _has_obj(st, g + W))


## Закинути легкого на канат і взятися (precision, синхронно): удар пузом із клітинки зони T (із землі — легкий
## поруч перед важким; з голови) чи кидок із сусідньої клітинки K (важкий потім ступає в T і береться). Легкий
## приземляється на канат, поки той натягується.
func _succ_rope_toss(st: PackedInt32Array, rh: Reach, rl: Reach, out: Array) -> void:
	var torn := st[S_TORN]
	var objs := objs_of(st)
	for k in n_ropes:
		var rope := 1 << k
		for g in rh.list:
			if rope_grip_at[g] != k or not _can_grip(st, g, k):
				continue
			var s_t := st.duplicate()
			s_t[S_HEAVY] = g
			s_t[S_LIGHT] = NONE
			s_t[S_ROPE] = rope
			var open := open_global(s_t)
			var found := PackedInt32Array()   # [клітинка, розірвані афіші, опора, ...]
			if not (banned & BAN_BUMP):
				for d: int in [-1, 1]:
					var x := cx[g] + d
					if x < 0 or x >= W:
						continue
					var a := g + d
					if not rl.vis[a] or not floor_ok[LIGHT][a]:
						continue
					for res: Array in gen_concrete(K_BUMP_GROUND, LIGHT, ledge_bump_ground, cx[a], cy[a], open, torn,
							objs, rope):
						# Важкий позаду легкого: легкий летить від нього
						var l: int = res[0]
						if l >= 0 and signi(cx[l] - cx[a]) == d:
							_toss_add(found, res, a, k)
				if _mount_ok(rl, g, open):
					for res: Array in gen_concrete(K_BUMP_HEAD, LIGHT, ledge_bump_head - 1, cx[g], cy[g] - 1, open, torn,
							objs, rope):
						_toss_add(found, res, g, k)
			if not (banned & BAN_THROW):
				for d: int in [-1, 1]:
					var x := cx[g] + d
					if x < 0 or x >= W:
						continue
					var q := g + d
					if not zone_throw[q] or not rh.vis[q] or not floor_ok[HEAVY][q] or not _mount_ok(rl, q, open):
						continue
					for res: Array in gen_concrete(K_THROW, LIGHT, ReachTable.throw_rise(0) - 1, cx[q], cy[q] - 1, open,
							torn, objs, rope):
						_toss_add(found, res, q, k)
			for i in range(0, found.size(), 3):
				var s2 := s_t.duplicate()
				s2[S_LIGHT] = found[i]
				s2[S_TORN] |= found[i + 1]
				_emit(out, s2, 1, A_GRIP, HEAVY, OBJ_LIGHT, found[i], F_PRECISION | F_SYNC, found[i + 2])



## Приземлення res ([клітинка, афіші, підйом]) — на канаті k: додає [клітинка, афіші, опора], без повторів клітинки.
func _toss_add(found: PackedInt32Array, res: Array, base_cell: int, k: int) -> void:
	var l: int = res[0]
	if l < 0 or (f_rope[l] >> k) & 1 == 0:
		return
	for i in range(0, found.size(), 3):
		if found[i] == l:
			return
	found.append_array([l, int(res[1]), base_cell])


## Легкий (досяжність r) може стати на голову напарника в c: поруч (±2 клітинки, ±1 ряд) і без стіни між ними на висоті
## голови (як PuzzleModel._can_mount для легкого; зачинені в open двері — теж стіна).
func _mount_ok(r: Reach, c: int, open: int) -> bool:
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
				if _mount_wall(xx, hy, open):
					ok = false
			if ok:
				return true
	return false


## Легкий батогом до кільця з клітинки своєї досяжності й далі вниз із кермуванням (ціна 0). Кожна нова клітинка —
## один раз, з найпростішим режимом (консервативний < precision < ривок).
func _succ_ring(st: PackedInt32Array, rl: Reach, out: Array) -> void:
	var open := open_for(st, LIGHT)
	var torn := st[S_TORN]
	var objs := objs_of(st)
	var rope := st[S_ROPE]
	var best := {}
	var order := PackedInt32Array()
	var aux := {}
	for c in rl.list:
		if ring_first[c] < 0 or not floor_ok[LIGHT][c]:
			continue
		for e in range(ring_first[c], ring_first[c] + ring_count[c]):
			var fl := _r_tier[e]
			if fl != 0 and not allow_precision:
				continue
			if (_r_dm[e] & ~open) != 0 or (_r_pm[e] & ~torn) != 0:
				continue
			if objs.size() > 0 and _ring_blocked(e, objs):
				continue
			var l := _land(_r_x[e], _r_a[e], open, torn, objs, rope)
			if l < 0 or rl.vis[l]:
				continue
			var steer := _ring_steer[mini(cy[l] - _r_a[e], _ring_steer.size() - 1)]
			if _r_j[e] > steer:
				if not permissive or _r_j[e] > steer + dash:
					continue
				fl |= F_TIGHT
			if best.has(l):
				if _popcount_m(fl) < _popcount_m(int(best[l])):
					best[l] = fl
					aux[l] = c
				continue
			if not hero_can_stand(st, LIGHT, l, open):
				continue
			best[l] = fl
			aux[l] = c
			order.append(l)
	for l in order:
		var s2 := st.duplicate()
		s2[S_LIGHT] = l
		_emit(out, s2, 0, A_RING, LIGHT, -1, l, int(best[l]), int(aux[l]))


static func _popcount_m(x: int) -> int:
	var n := 0
	while x != 0:
		x &= x - 1
		n += 1
	return n


## Предмет у клітинці зависання чи на шляху вбік від неї.
func _ring_blocked(e: int, objs: PackedInt32Array) -> bool:
	var a := _r_a[e]
	var x0 := mini(_r_rx[e], _r_x[e])
	var x1 := maxi(_r_rx[e], _r_x[e])
	for o in objs:
		if cy[o] == a and cx[o] >= x0 and cx[o] <= x1:
			return true
	return false


# === Кільця: таблиця траєкторій ===================================================

## Траєкторії «батіг до кільця → зависання під ним → падіння з кермуванням» з кожної клітинки підлоги легкого.
## Дальність і точка зависання — як у Sim (_whip_trace, ring_hang_point), кермування — за фізикою тіла легкого.
func _build_rings() -> void:
	ring_first.resize(N)
	ring_first.fill(-1)
	ring_count.resize(N)
	if level.rings.is_empty():
		return
	_build_ring_steer()
	var j_max := RING_STEER_MAX + (ReachTable.DASH_CELLS if permissive else 0)
	for c in N:
		if not floor_ok[LIGHT][c]:
			continue
		ring_first[c] = _r_x.size()
		for rc: Vector2i in level.rings:
			if rc.y + 1 >= H:
				continue
			var ring := rc.y * W + rc.x
			var a := rc.y + 1
			_acc_dm = 0
			_acc_pm = 0
			if not _cell_static(rc.x, a, false):
				continue
			var hang_dm := _acc_dm
			var hang_pm := _acc_pm
			var hit := _ring_hit(c, ring)
			if hit.is_empty():
				continue
			for s: int in [-1, 1]:
				var dm: int = hang_dm | int(hit[1])
				var pm: int = hang_pm | int(hit[2])
				for j in range(0 if s < 0 else 1, j_max + 1):
					var x := rc.x + s * j
					if j > 0:
						_acc_dm = 0
						_acc_pm = 0
						if not _cell_static(x, a, false):
							break
						dm |= _acc_dm
						pm |= _acc_pm
					_r_x.append(x)
					_r_a.append(a)
					_r_rx.append(rc.x)
					_r_j.append(j)
					_r_dm.append(dm)
					_r_pm.append(pm)
					_r_tier.append(int(hit[0]))
		ring_count[c] = _r_x.size() - ring_first[c]


## Чи дістає легкий із клітинки підлоги c батогом кільце: [режим (0 або F_PRECISION), ворота, афіші на лінії й підйомі]
## або [] — ні. Консервативно — стоячи, із запасом RING_RANGE_MARGIN; precision — на межі дальності чи з будь-якої
## висоти власного стрибка (батіг у повітрі).
func _ring_hit(c: int, ring: int) -> Array:
	var x := cx[c]
	var y := cy[c]
	var tile := float(LevelData.TILE)
	if _ring_in_range(x, y, ring, RING_RANGE_MARGIN * tile) and _los_static(c, ring):
		return [0, _acc_dm, _acc_pm]
	var rise_dm := 0
	var rise_pm := 0
	for k in range(0, ledge_light + 1):
		if k > 0:
			_acc_dm = 0
			_acc_pm = 0
			if not _cell_static(x, y - k, false):
				break
			rise_dm |= _acc_dm
			rise_pm |= _acc_pm
		if not _ring_in_range(x, y - k, ring, -RING_CELL_SLACK * tile):
			continue
		if _los_static(c - k * W, ring):
			return [F_PRECISION, _acc_dm | rise_dm, _acc_pm | rise_pm]
	return []


## Кільце в межах дальності батога від легкого, що стоїть ногами в клітинці (x, y): від руки (бічний край тіла з боку
## кільця) до рамки кільця не далі за WHIP_RANGE мінус відступ руки від центру й мінус margin (одиниці Sim).
func _ring_in_range(x: int, y: int, ring: int, margin: float) -> bool:
	var tile := float(LevelData.TILE)
	var lb: Dictionary = Sim.BODIES[LIGHT]
	var bw := float(lb.w)
	var bh := float(lb.h)
	var px := (x + 0.5) * tile
	var py := (y + 1) * tile - bh / 2.0
	var rcx := (cx[ring] + 0.5) * tile
	var rcy := (cy[ring] + 0.5) * tile
	var hand := 0.0 if absf(rcx - px) < 0.001 else signf(rcx - px) * bw / 2.0
	var d := Vector2(rcx - px - hand, rcy - py).length()
	var half := Sim.RING_SIZE / 2.0 + Sim.WHIP_HIT_PAD
	return d - half <= Sim.WHIP_RANGE - absf(hand) - margin


## Статична лінія батога від клітинки a до кільця b (як PuzzleCore._los_raw): ворота й афіші на лінії — у _acc_dm,
## _acc_pm (мають бути відчинені й розірвані). Перша прохідна з кількох ліній (тіло й ціль — з запасом по краях).
func _los_static(a: int, b: int) -> bool:
	var sx := signf(cx[b] - cx[a])
	for oa: float in [0.0, 0.45 * sx]:
		for ob: float in [0.0, -0.45 * sx]:
			_acc_dm = 0
			_acc_pm = 0
			if _los_static_line(a, b, float(cx[a]) + 0.5 + oa, float(cx[b]) + 0.5 + ob):
				_acc_dm &= ~whip_through_gates   # платформа ліфта батогу не заважає
				return true
	return false


func _los_static_line(a: int, b: int, x0: float, x1: float) -> bool:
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
		if not _cell_static(x, y, false):
			return false
	return true


## Кермування після зависання: падіння з місця (швидкість погашено) з гравітацією падіння легкого й межею швидкості,
## убік — розгін у повітрі до бігової швидкості. Клітинка вбік зараховується, коли центр тіла доходить до краю
## сусідньої клітинки (тоді легкий майже всім тілом над уступом). Низ тіла при зависанні — на RING_GRIP + h
## нижче центру кільця, тобто (TILE − RING_GRIP − h + TILE/2) над підлогою рядка під кільцем.
func _build_ring_steer() -> void:
	var tile := float(LevelData.TILE)
	var lb: Dictionary = Sim.BODIES[LIGHT]
	var g := float(lb.gravity) * float(lb.fall_mult)
	var vmax := float(lb.max_fall)
	var run := float(lb.run_speed)
	var acc := float(lb.accel_air)
	var gap := 2.0 * tile - (tile / 2.0 + Sim.RING_GRIP + float(lb.h))
	var t_vmax := vmax / g
	var y_vmax := 0.5 * g * t_vmax * t_vmax
	var t_run := run / acc
	_ring_steer.clear()
	for d in H + 1:
		var fall := d * tile + gap
		var t := sqrt(2.0 * fall / g) if fall <= y_vmax else t_vmax + (fall - y_vmax) / vmax
		var dx := 0.5 * acc * t * t if t <= t_run else 0.5 * acc * t_run * t_run + run * (t - t_run)
		_ring_steer.append(clampi(floori((dx + float(lb.w) / 2.0) / tile), 0, RING_STEER_MAX))


# === Послаблення =====================================================================

## Ребра послаблення: кільця для легкого (ціна 0, приземлитися можна на будь-яку опору по дорозі вниз). Канат і полиця
## окремих ребер не потребують: канат у падіннях — вид 4, на якому послаблення дає стати легкому (ціна 0), полиця —
## ворота, у послабленні завжди прохідні (важкий пролітає крізь неї, предмет може бути будь-де в стовпчику під нею).
func _rel_mech(b: int) -> void:
	if b != LIGHT or ring_first.size() == 0 or level.rings.is_empty():
		return
	for c in N:
		if ring_first[c] < 0:
			continue
		for e in range(ring_first[c], ring_first[c] + ring_count[c]):
			if _r_tier[e] != 0 and not allow_precision:
				continue
			var x := _r_x[e]
			var a := _r_a[e]
			var i := _fall_off[a * W + x]
			var fm := _r_dm[e]
			while true:
				var yy := _fall_flat[i]
				var fk := _fall_flat[i + 1]
				var idx := _fall_flat[i + 2]
				i += 3
				if fk == 3:
					break
				var l := yy * W + x
				var steer := _ring_steer[mini(yy - a, _ring_steer.size() - 1)] + dash
				if _r_j[e] <= steer and floor_ok[LIGHT][l] and l != c:
					_rel_add(LIGHT, c, l, REL_MOVE_MECH, 0, 0, fm | f_open[LIGHT][l], 0)
				if fk == 0:
					break
				if fk == 1:
					fm |= 1 << idx


## Додає ребро послаблення (перевизначає PuzzleRelax; тут — порожній гачок, щоб PuzzleMech компілювався сам).
func _rel_add(_b: int, _src: int, _dst: int, _cls: int, _cost: int, _v: int, _dm: int, _aux: int) -> void:
	pass
