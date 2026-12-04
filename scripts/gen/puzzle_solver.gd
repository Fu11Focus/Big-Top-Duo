class_name PuzzleSolver
extends RefCounted
## Пошук розв'язку в абстрактній моделі (PuzzleModel): найкоротший за значущими кроками.
## Рух героїв — безкоштовний (ціна 0), дії — 1 і більше (довгий ритм дошки). Алгоритм Діала:
## черги за ціною — масиви, порядок вставки детермінований; Dictionary лише для «бачили стан».
## MAX_STATES обмежує пошук, щоб не зависати: тоді status = STATUS_LIMIT (відповіді немає).

const STATUS_SOLVED := "solved"
## Розв'язку немає в межах пошуку: без cost_bound — немає розв'язку дешевшого за MAX_COST (і ліміт станів не
## вичерпано); з cost_bound пошук натомість повертає STATUS_NONE_WITHIN. Точна межа доведення — у proven_within.
## Генератор: «не розв'язується» = STATUS_UNSOLVABLE, але кімнату з розв'язком довшим за MAX_COST модель теж так
## назве (для кімнат P5 із L 5–9 це не трапляється; довші — і так поза коридором метрики).
const STATUS_UNSOLVABLE := "unsolvable"
const STATUS_LIMIT := "limit"
## Доведено, що розв'язку довжиною ≤ cost_bound немає (A*: усі стани з g + h ≤ межі розкрито).
const STATUS_NONE_WITHIN := "none_within"

## Скільки станів щонайбільше розкриваємо (запобіжник від зависання).
const MAX_STATES := 60000
## Найбільша ціна шляху, яку розглядаємо.
const MAX_COST := 48

var model: PuzzleModel
var max_states := MAX_STATES
## Стан, з якого шукати (порожній — старт кімнати).
var start := PackedInt32Array()
## Найбільша довжина розв'язку, яку шукаємо (-1 — без межі). Із межею «не знайдено» означає доведену
## відсутність розв'язку такої довжини: евристика — нижня межа, тож стани з g + h > межі не потрібні.
var cost_bound := -1
## Зберігати всі ребра (для метрик хибних гілок). Повний обхід не зупиняється на цілі.
var keep_graph := false

var status := ""
var length := -1
var expanded := 0
var msec := 0
## Для STATUS_UNSOLVABLE і STATUS_NONE_WITHIN: доведено, що розв'язку ціною ≤ proven_within немає (-1 — інакше).
var proven_within := -1
## Скільки разів за цей пошук осідання стану в моделі вичерпало запобіжник (PuzzleModel.settle_overflows).
## Не 0 — відповідь під сумнівом: модель могла загубити чи вигадати перехід.
var settle_overflows := 0
var states: Array[PackedInt32Array] = []
var dist := PackedInt32Array()
var parent := PackedInt32Array()
var parent_act := PackedInt64Array()
var goal_id := -1
var goal_ids := PackedInt32Array()
## Граф (лише з keep_graph): для кожного стану — масиви сусідів, цін і кодів дій.
var out_to: Array[PackedInt32Array] = []
var out_cost: Array[PackedInt32Array] = []
var out_act: Array[PackedInt64Array] = []

var _ids := {}


func _init(m: PuzzleModel) -> void:
	model = m


## Ключ стану для «бачили» (вміст масиву).
static func key_of(st: PackedInt32Array) -> Variant:
	return st


func _add(st: PackedInt32Array, d: int, par: int, a: int) -> int:
	var k: Variant = key_of(st)
	if _ids.has(k):
		var id: int = _ids[k]
		if d < dist[id]:
			dist[id] = d
			parent[id] = par
			parent_act[id] = a
			return id
		return -1 - id
	var id := states.size()
	_ids[k] = id
	states.append(st)
	dist.append(d)
	parent.append(par)
	parent_act.append(a)
	if keep_graph:
		out_to.append(PackedInt32Array())
		out_cost.append(PackedInt32Array())
		out_act.append(PackedInt64Array())
	return id


## Шукає розв'язок: A* з евристикою моделі (узгоджена нижня межа), черги за f = g + h — масиви.
## stop_at_goal = false — обійти все досяжне (до ліміту), для метрик; тоді евристику не застосовуємо,
## окрім відсіву станів, з яких ціль недосяжна навіть у послабленні (use_h = false вимикає й це).
func solve(stop_at_goal := true, use_h := true) -> String:
	var so0 := model.settle_overflows
	_search(stop_at_goal, use_h)
	settle_overflows = model.settle_overflows - so0
	if status == STATUS_UNSOLVABLE or status == STATUS_NONE_WITHIN:
		proven_within = MAX_COST if cost_bound < 0 else mini(cost_bound, MAX_COST)
	return status


func _search(stop_at_goal: bool, use_h: bool) -> String:
	var t0 := Time.get_ticks_msec()
	states.clear()
	dist.clear()
	parent.clear()
	parent_act.clear()
	out_to.clear()
	out_cost.clear()
	out_act.clear()
	goal_ids.clear()
	_ids.clear()
	goal_id = -1
	expanded = 0
	length = -1
	proven_within = -1
	var hval := PackedInt32Array()
	var buckets: Array[PackedInt32Array] = []
	buckets.resize(MAX_COST + 1)
	for i in buckets.size():
		buckets[i] = PackedInt32Array()
	var st0 := start if start.size() > 0 else model.start_state
	var s0 := _add(st0, 0, -1, 0)
	var h0 := model.heuristic(st0) if use_h else 0
	hval.append(h0)
	status = STATUS_UNSOLVABLE
	if h0 >= PuzzleModel.H_INF and stop_at_goal:
		msec = Time.get_ticks_msec() - t0
		return status
	buckets[mini(h0, MAX_COST) if stop_at_goal else 0].append(s0)
	var done := PackedByteArray()
	var top := MAX_COST if cost_bound < 0 else mini(cost_bound, MAX_COST)
	# Перша ціль, вставлена в кожну чергу f (порядок вставки). Звичайний A* розкрив би її першою з цілей
	# черги f, тож відповідь та сама, але без розкриття решти станів черги перед нею.
	var goal_in := PackedInt32Array()
	goal_in.resize(MAX_COST + 1)
	goal_in.fill(-1)
	for f in top + 1:
		if stop_at_goal and goal_in[f] >= 0 and dist[goal_in[f]] + hval[goal_in[f]] == f:
			return _finish_goal(goal_in[f], t0)
		var bi := 0
		while bi < buckets[f].size():
			var id := buckets[f][bi]
			bi += 1
			if done.size() < states.size():
				done.resize(states.size())
			var fid := dist[id] + (hval[id] if stop_at_goal else 0)
			if done[id] or fid != f:
				continue
			done[id] = 1
			var st := states[id]
			if model.is_goal(st):
				goal_ids.append(id)
				if goal_id < 0:
					goal_id = id
					length = dist[id]
					status = STATUS_SOLVED
				if stop_at_goal:
					msec = Time.get_ticks_msec() - t0
					return status
				continue
			expanded += 1
			if expanded > max_states:
				if goal_id < 0:
					status = STATUS_LIMIT
				msec = Time.get_ticks_msec() - t0
				return status
			for sc: Array in model.successors(st):
				var c: int = dist[id] + int(sc[1])
				if c > MAX_COST:
					continue
				var nid := _add(sc[0], c, id, int(sc[2]))
				var real := nid if nid >= 0 else -1 - nid
				if hval.size() < states.size():
					hval.append(model.heuristic(sc[0]) if use_h else 0)
				if keep_graph:
					out_to[id].append(real)
					out_cost[id].append(int(sc[1]))
					out_act[id].append(int(sc[2]))
				if nid < 0:
					continue
				if hval[nid] >= PuzzleModel.H_INF:
					continue
				# Pathmax: межа нащадка не нижча за межу батька мінус ціна кроку (теж нижня межа), тож f не
				# спадає вздовж шляху й стан не потрапить у вже пройдену чергу
				if stop_at_goal and hval[nid] < hval[id] - int(sc[1]):
					hval[nid] = hval[id] - int(sc[1])
				var nf := c + (hval[nid] if stop_at_goal else 0)
				if nf > top:
					continue
				if done.size() > nid:
					done[nid] = 0
				buckets[nf].append(nid)
				if stop_at_goal and goal_in[nf] < 0 and hval[nid] == 0 and model.is_goal(sc[0]):
					goal_in[nf] = nid
					if nf == f:
						return _finish_goal(nid, t0)
	if cost_bound >= 0 and status == STATUS_UNSOLVABLE:
		status = STATUS_NONE_WITHIN
	msec = Time.get_ticks_msec() - t0
	return status


func _finish_goal(id: int, t0: int) -> String:
	goal_ids.append(id)
	goal_id = id
	length = dist[id]
	status = STATUS_SOLVED
	msec = Time.get_ticks_msec() - t0
	return status


## Шлях від старту до цілі: [[стан, код дії, ціна кроку], ...] (перший — старт, код 0).
func path(to_id := -1) -> Array:
	var id := goal_id if to_id < 0 else to_id
	var out: Array = []
	while id >= 0:
		var p := parent[id]
		var c := dist[id] - (dist[p] if p >= 0 else 0)
		out.push_front([states[id], parent_act[id], c])
		id = p
	return out


## Лише значущі кроки розв'язку (ціна > 0), людською мовою для звіту. Якщо крок підкинув героя дошкою
## (предмет упав на край), дописуємо, куди той долетів: «⇒ launch(H)→(x,y)», інакше підкидання не видно.
func describe(to_id := -1) -> PackedStringArray:
	var out := PackedStringArray()
	var prev := PackedInt32Array()
	for step: Array in path(to_id):
		var st: PackedInt32Array = step[0]
		var a: int = step[1]
		var pre := prev
		prev = st
		if a == 0:
			continue
		var cost: int = step[2]
		var k := PuzzleModel.act_kind(a)
		if cost == 0:
			continue
		var d := PuzzleModel.act_dest(a)
		var obj := PuzzleModel.act_obj(a)
		var what := ""
		match obj:
			0: what = "heavy"
			1: what = "light"
			_: what = "crate%d" % (obj - PuzzleModel.OBJ_CRATE) if obj >= PuzzleModel.OBJ_CRATE else ""
		var line := "%s(%s%s)→(%d,%d)%s" % [PuzzleModel.A_NAMES[k], ["H", "L"][PuzzleModel.act_actor(a)],
				("," + what) if what != "" else "", model.cx[d] if d >= 0 else -1, model.cy[d] if d >= 0 else -1,
				(" ×%d" % cost) if cost > 1 else ""]
		if PuzzleModel.act_flags(a) & PuzzleModel.F_LAUNCH and pre.size() > 0:
			for b in 2:
				if b != PuzzleModel.act_actor(a) and st[b] != pre[b] and st[b] >= 0:
					line += " ⇒ launch(%s)→(%d,%d)" % [["H", "L"][b], model.cx[st[b]], model.cy[st[b]]]
		out.append(line)
	return out


## Зручна обгортка: розв'язати кімнату з карти (LevelData.parse; механіки, яких модель ще не вміє, —
## PuzzleModel.uses_unsupported).
static func solve_rows(rows: PackedStringArray, latch: Array, mode: int, precision := true, ban := 0,
		limit := MAX_STATES) -> PuzzleSolver:
	var m := PuzzleModel.new(LevelData.parse(rows, latch), mode, precision, ban)
	var s := PuzzleSolver.new(m)
	s.max_states = limit
	s.solve()
	return s
