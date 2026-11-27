class_name PuzzleMetrics
extends RefCounted
## Метрики складності розв'язку (docs/design/generator-p5.md, «Метрика складності»), пораховані на
## знайденому найкоротшому розв'язку абстрактної моделі:
## L — значущі кроки; R — найбільше різних ролей одного предмета; T — хибні гілки (незворотний крок,
## після якого цілі не досягти) і їхня глибина; V — частка незворотних помилок із видимою причиною
## (кольорова плита чи люк); X — перехресні залежності через спільний предмет; C — місця злагодженості;
## D — приманки (невикористані плити й предмети на один використаний).

## Ліміт станів для перевірки «гілка мертва» (повний перебір із відсівом евристикою).
const DEAD_LIMIT := 800
## Ліміт станів для оцінки глибини мертвої гілки.
const DEPTH_LIMIT := 400
## Глибина, вище якої вважаємо «дуже глибоко» (обрізаємо).
const DEPTH_CAP := 6

var L := 0
var R := 0
var T := 0
var T23 := 0
var T_max := 0
var V := 1.0
var X := 0
var C := 0
var D := 0.0
var score := 0.0
var roles := {}        # предмет → масив ролей (для звіту)
var branches: Array[String] = []


## Метрики розв'язку solver (має бути розв'язано). with_branches — рахувати T і V (повільно).
static func compute(solver: PuzzleSolver, with_branches := true) -> PuzzleMetrics:
	var pm := PuzzleMetrics.new()
	var m := solver.model
	var path := solver.path()
	pm.L = solver.length
	var role_sets := {}   # предмет → {роль: true}
	var mech_sets := {}   # предмет → {механізм: true}
	var used_objs := {}
	var used_plates := {}
	for i in range(1, path.size()):
		var p: PackedInt32Array = path[i - 1][0]
		var s: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		var cost: int = path[i][2]
		var kind := PuzzleModel.act_kind(a)
		var flags := PuzzleModel.act_flags(a)
		var obj := PuzzleModel.act_obj(a)
		var aux := PuzzleModel.act_aux(a)
		for pi in m.n_plates:
			if m.pressed(s, -1) & (1 << pi):
				used_plates[pi] = true
		# Переміщення предметів
		for o in _objects(m):
			var from := _pos(p, o)
			var to := _pos(s, o)
			if from == to:
				continue
			used_objs[o] = true
			if to >= 0 and m.plate_at[to] >= 0:
				_add(role_sets, mech_sets, o, "plate", "L%d" % m.plate_letter[m.plate_at[to]])
			if to >= 0 and m.door_at[to] >= 0:
				_add(role_sets, mech_sets, o, "holder", "L%d" % m.door_letter[m.door_at[to]])
			if (flags & PuzzleModel.F_LAUNCH) and to >= 0 and m.edge_at[to] >= 0:
				_add(role_sets, mech_sets, o, "ballast", "seesaw%d" % (m.edge_at[to] >> 1))
			if kind == PuzzleModel.A_WHIP and obj == o:
				_add(role_sets, mech_sets, o, "cargo", "")
			for d in _doors_crossed(m, from, to):
				_add(role_sets, mech_sets, o, "cargo", "L%d" % m.door_letter[d])
			var unblock := _unblock_mech(m, path, i, from)
			if unblock != "":
				_add(role_sets, mech_sets, o, "unblock", unblock)
		# Предмет як опора дії (піраміда, батіг по важкому, кидок)
		if aux >= 0 and aux + m.W < m.N and kind in [PuzzleModel.A_PYRAMID, PuzzleModel.A_WHIP, PuzzleModel.A_THROW]:
			for o in _objects(m):
				if _pos(p, o) == aux + m.W or _pos(s, o) == aux + m.W:
					_add(role_sets, mech_sets, o, "step", "climb")
					used_objs[o] = true
		# Вільний рух, можливий лише завдяки предмету (сходинка) або напарнику на плиті/в прорізі
		if cost == 0 and (kind == PuzzleModel.A_MOVE or kind == PuzzleModel.A_STAR):
			var b := PuzzleModel.act_actor(a)
			var target := PuzzleModel.act_dest(a)
			for o in _objects(m):
				var c := _pos(p, o)
				if c < 0:
					continue
				var q := p.duplicate()
				_set_pos(q, o, -5)
				if not m.reach_in(q, b, p[b], m.open_for(q, b)).vis[target]:
					_add(role_sets, mech_sets, o, "step", "climb")
					used_objs[o] = true
			var partner := p[1 - b]
			if partner >= 0 and (m.plate_at[partner] >= 0 or m.door_at[partner] >= 0):
				var q2 := p.duplicate()
				q2[1 - b] = PuzzleModel.NONE
				if not m.reach_in(q2, b, p[b], m.open_for(q2, b)).vis[target]:
					pm.C += 1
		if flags & PuzzleModel.F_SYNC:
			pm.C += 1
	for o: int in role_sets:
		var rs: Dictionary = role_sets[o]
		pm.roles[o] = rs.keys()
		pm.R = maxi(pm.R, rs.size())
	for o: int in mech_sets:
		pm.X += maxi(0, (mech_sets[o] as Dictionary).size() - 1)
	var unused := 0
	for pi in m.n_plates:
		if not used_plates.has(pi):
			unused += 1
	for o in _objects(m):
		if not used_objs.has(o):
			unused += 1
	pm.D = float(unused) / maxf(1.0, float(used_plates.size() + used_objs.size()))
	if with_branches:
		_branches(pm, solver, path)
	pm.score = pm.L + 2.0 * pm.X + maxf(0.0, pm.R - 1.0) + pm.C + mini(pm.T23, 2)
	return pm


static func _objects(m: PuzzleModel) -> PackedInt32Array:
	var o := PackedInt32Array([PuzzleModel.OBJ_BELL])
	for i in m.n_crates:
		o.append(PuzzleModel.OBJ_CRATE + i)
	return o


static func _pos(st: PackedInt32Array, o: int) -> int:
	return st[PuzzleModel.S_BELL] if o == PuzzleModel.OBJ_BELL else st[PuzzleModel.S_CRATES + o - PuzzleModel.OBJ_CRATE]


static func _set_pos(st: PackedInt32Array, o: int, c: int) -> void:
	if o == PuzzleModel.OBJ_BELL:
		st[PuzzleModel.S_BELL] = c
	else:
		st[PuzzleModel.S_CRATES + o - PuzzleModel.OBJ_CRATE] = c


static func _add(role_sets: Dictionary, mech_sets: Dictionary, o: int, role: String, mech: String) -> void:
	if not role_sets.has(o):
		role_sets[o] = {}
		mech_sets[o] = {}
	(role_sets[o] as Dictionary)[role] = true
	if mech != "":
		(mech_sets[o] as Dictionary)[mech] = true


## Двері, крізь які предмет пройшов по горизонталі (стовпчик дверей між «звідки» і «куди»).
static func _doors_crossed(m: PuzzleModel, from: int, to: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if from < 0 or to < 0:
		return out
	var x0 := mini(m.cx[from], m.cx[to])
	var x1 := maxi(m.cx[from], m.cx[to])
	var y0 := mini(m.cy[from], m.cy[to])
	var y1 := maxi(m.cy[from], m.cy[to])
	for d in m.n_doors:
		if m.door_x[d] > x0 and m.door_x[d] < x1 and m.door_y0[d] <= y1 and m.door_y0[d] + m.door_h[d] - 1 >= y0:
			out.append(d)
	return out


## Предмет зійшов з люка, який пізніше в розв'язку відчиняється, або з краю дошки, яка потім підкидає.
static func _unblock_mech(m: PuzzleModel, path: Array, i: int, from: int) -> String:
	if from < 0:
		return ""
	if m.cy[from] + 1 < m.H and m.base[from + m.W] == LevelData.DOOR:
		var d := m.door_at[from + m.W]
		for j in range(i, path.size()):
			if m.open_global(path[j][0]) & (1 << d):
				return "L%d" % m.door_letter[d]
	if m.edge_at[from] >= 0:
		for j in range(i, path.size()):
			if PuzzleModel.act_flags(path[j][1]) & PuzzleModel.F_LAUNCH:
				return "seesaw%d" % (m.edge_at[from] >> 1)
	return ""


## Хибні гілки: з кожного стану розв'язку — незворотні кроки (плита «на один раз», провал у люк,
## предмет за низом карти, підкидання), після яких цілі не досягти. Глибина — скільки значущих кроків
## ще можна зробити в мертвій гілці (оцінка перебором з лімітом).
static func _branches(pm: PuzzleMetrics, solver: PuzzleSolver, path: Array) -> void:
	var m := solver.model
	var seen := {}
	var explained := 0
	for i in range(0, path.size() - 1):
		var st: PackedInt32Array = path[i][0]
		var next: PackedInt32Array = path[i + 1][0]
		for sc: Array in m.successors(st):
			var s2: PackedInt32Array = sc[0]
			if s2 == next:
				continue
			var a: int = sc[2]
			var flags := PuzzleModel.act_flags(a)
			var instant := m.heuristic(s2) >= PuzzleModel.H_INF
			if not instant and not (flags & (PuzzleModel.F_LATCH | PuzzleModel.F_HATCH | PuzzleModel.F_OUT | PuzzleModel.F_LAUNCH)):
				continue
			var key := "%d:%d:%d" % [PuzzleModel.act_kind(a), PuzzleModel.act_obj(a), PuzzleModel.act_dest(a)]
			if seen.has(key):
				continue
			if not instant and not _dead(m, s2):
				continue
			seen[key] = true
			var depth := _depth(m, s2)
			pm.T += 1
			pm.T_max = maxi(pm.T_max, depth)
			if depth >= 2 and depth <= 3:
				pm.T23 += 1
			if flags & (PuzzleModel.F_LATCH | PuzzleModel.F_HATCH):
				explained += 1
			var d := PuzzleModel.act_dest(a)
			pm.branches.append("%s→(%d,%d) глибина %d" % [PuzzleModel.A_NAMES[PuzzleModel.act_kind(a)],
					m.cx[d] if d >= 0 else -1, m.cy[d] if d >= 0 else -1, depth])
	pm.V = float(explained) / pm.T if pm.T > 0 else 1.0


static func _with_start(m: PuzzleModel, st: PackedInt32Array) -> PuzzleSolver:
	var s := PuzzleSolver.new(m)
	s.start = st
	return s


static func _dead(m: PuzzleModel, st: PackedInt32Array) -> bool:
	var s := _with_start(m, st)
	s.max_states = DEAD_LIMIT
	return s.solve() == PuzzleSolver.STATUS_UNSOLVABLE


static func _depth(m: PuzzleModel, st: PackedInt32Array) -> int:
	var s := _with_start(m, st)
	s.max_states = DEPTH_LIMIT
	s.solve(false, false)
	var best := 0
	for d in s.dist:
		best = maxi(best, d)
	return mini(best, DEPTH_CAP)


func summary() -> String:
	return "L=%d R=%d T=%d(2–3: %d, max %d) V=%.2f X=%d C=%d D=%.2f бал=%.1f" % [L, R, T, T23, T_max, V, X, C, D, score]
