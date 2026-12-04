class_name PuzzleMetrics
extends RefCounted
## Метрики складності розв'язку (docs/design/generator-p5.md, «Метрика складності»), пораховані на
## знайденому найкоротшому розв'язку абстрактної моделі:
## L — значущі кроки: скільки рішень гравцям треба придумати (див. _is_decision: одне використання ліфта — одне рішення,
## кільце, без якого не дістати, — рішення; ціна розв'язку в розв'язувачі — cost, вона буває іншою: довгий ритм, кожен хід
## ліфта, кільце за 0); R — найбільше різних ролей
## одного предмета; N — скільки різних предметів працює в розв'язку; T — хибні гілки (незворотний крок,
## після якого цілі не досягти) і їхня глибина; V — частка хибних гілок із видимою причиною (плита «на один
## раз» чи люк); X — перехресні залежності через спільний предмет; C — дії вдвох (синхронні дії й рух,
## можливий лише завдяки напарнику на плиті, на платформі ліфта чи на канаті); CA — злагодженість на відстані: синхронні
## дії, де герої не тримають один одного (предмет чи герой падає на дошку й підкидає іншого, розгойдування), хват каната,
## після якого легкий іде туди, куди без натягу не дійти, і рух, можливий лише завдяки вазі напарника на ліфті;
## D — невикористані плити й видимі предмети на один використаний; P — залежність від властивостей: скільки механізмів
## із порогом ваги (канат, крихка полиця, важка плита, ліфт) працює в розв'язку, тобто скільки разів гравцям треба
## вирішити «хто це робить», і вирішує вага, а не дієслово героя (див. _props).
## Бал і жорсткі умови «складної» кімнати відкалібровано на плейтестах 2–5 (таблиця в generator-p5.md).

## Ліміт станів для перевірки «гілка мертва» (повний перебір із відсівом евристикою).
const DEAD_LIMIT := 800
## Ліміт станів для оцінки глибини мертвої гілки.
const DEPTH_LIMIT := 400
## Глибина, вище якої вважаємо «дуже глибоко» (обрізаємо). Має бути більша за T_MAX_OK, щоб це помітити.
const DEPTH_CAP := 6
## Безкоштовний у розв'язувачі крок, який усе ж окреме рішення: він запускає незворотну подію механізму, яку гравці
## мусять задумати (предмет крізь люк, підкидання дошкою, зламана полиця). Напр., «Гарматне ядро II»: легкий сходить з плити
## — люк скидає ядро на дошку, і та підкидає важкого. Стати на плиту — не рішення (план P5 v2: «звичайна плита = 0»),
## навіть на плиту «на один раз». Хід ліфта — окремо: рішення лише на початку використання (_lift_step_decision).
const EVENT_FLAGS := PuzzleModel.F_LAUNCH | PuzzleModel.F_HATCH | PuzzleModel.F_BREAK
## Надбавка до ціни кроку, що зрушив ліфт (PuzzleLift._emit): вона позначає подію, а не окрему дію гравця.
const LIFT_SURCHARGE := 1

## Ваги балу. Кожна одиниця балу — приблизно «одна річ, яку гравцям треба придумати».
## Значущий крок: одна дія, яку треба знайти й виконати.
const W_STEP := 1.0
## Перехресна залежність (предмет потрібен двом підцілям): треба тримати в голові порядок.
## Вага 1, а не 2: з одним предметом у кімнаті переплетення вимушене й видне (плейтест 4, «Два рейси»).
const W_CROSS := 1.0
## Кожен предмет розв'язку понад перший: питання «що куди», яке з одним предметом не постає.
const W_EXTRA_OBJ := 1.0
## Дія вдвох (синхронна дія чи рух завдяки напарнику): друга людина потрібна, а не лише друга пара рук.
const W_COOP := 1.0
## Механізм, де роль визначає вага (P): ще одне питання «хто з двох це робить», відповідь на яке не підказує дієслово.
## Вага 1: на кожен механізм питання одне — з двома героями роль одного визначає роль іншого (хто тримає канат, той
## по ньому не йде).
const W_PROP := 1.0

## Жорсткі умови «складної» кімнати (P4b і генератор P5): усі разом, бал сам по собі не вирішує.
## Щонайменше значущих кроків: P4 з 2–4 кроками всі «занадто легкі» (плейтест 2), ціль P4b 5–7.
const HARD_MIN_STEPS := 5
## Щонайменше перехресних залежностей: підцілі мають переплітатися, а не йти по черзі.
const HARD_MIN_CROSS := 1
## Щонайменше місць злагодженості на відстані: «Два рейси» v2 з одним «ага» і CA=0 — «дуже легко»
## (плейтест 4), «Гарматне ядро» з підкиданням ящиком — «складніше й цікаво» (плейтест 3). У кооперативі
## складність, яку не розв'яже одна голова, — момент, коли обидва діють разом, кожен на своєму місці.
const HARD_MIN_APART := 1
## Найглибша хибна гілка, яку ще терпимо: глибше гравці надто довго «прогресують», не знаючи про програш.
## Це попередження, а не умова: глибоких гілок у даних калібрування ще немає (лише «Противага», де гілку
## видно, а кімната «занадто легка»), тож поріг з плану не перевірено плейтестом.
const T_MAX_OK := 4

var L := 0
var cost := 0
var R := 0
var N := 0
var T := 0
var T23 := 0
var T_max := 0
var V := 1.0
var X := 0
var C := 0
var CA := 0
## З них: хват каната, після якого легкий іде туди, куди без натягу не дійти; рух завдяки вазі напарника на ліфті.
var CA_rope := 0
var CA_lift := 0
var D := 0.0
## Залежність від властивостей і самі механізми («rope0», «shelf0», «heavy_plateA», «lift0») — для звіту.
var P := 0
var props: Array[String] = []
var score := 0.0
## Чи кімната «складна» (усі жорсткі умови) і які умови не виконано (для звіту).
var hard := false
var hard_missing: Array[String] = []
var warnings: Array[String] = []
var roles := {}        # предмет → масив ролей (для звіту)
var branches: Array[String] = []


## Метрики розв'язку solver (має бути розв'язано). with_branches — рахувати T і V (повільно).
static func compute(solver: PuzzleSolver, with_branches := true) -> PuzzleMetrics:
	var pm := PuzzleMetrics.new()
	var m := solver.model
	var path := solver.path()
	pm.cost = solver.length
	var role_sets := {}   # предмет → {роль: true}
	var mech_sets := {}   # предмет → {механізм: true}
	var used_objs := {}
	var used_plates := {}
	var grip_counted := false   # хват каната вже дав CA (рахуємо раз на хват)
	var prop_set := {}          # механізм із порогом ваги → true (P)
	var lift_use := {}          # ліфти поточного використання (див. _is_decision) → true
	for i in range(1, path.size()):
		var p: PackedInt32Array = path[i - 1][0]
		var s: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		var cost: int = path[i][2]
		var kind := PuzzleModel.act_kind(a)
		var flags := PuzzleModel.act_flags(a)
		var aux := PuzzleModel.act_aux(a)
		if _is_decision(m, p, s, a, cost, lift_use):
			pm.L += 1
		if kind == PuzzleModel.A_GRIP:
			grip_counted = false
		_props(m, p, s, flags, prop_set)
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
			# Механізми v2: противага на ліфті, ящик ламає полицю (важка плита — як плита, за літерою)
			var lift := m.lift_under(s, to) if to >= 0 else -1
			if lift >= 0:
				_add(role_sets, mech_sets, o, "counterweight", "lift%d" % lift)
			if flags & PuzzleModel.F_BREAK and kind == PuzzleModel.A_PUSH and PuzzleModel.act_obj(a) == o:
				_add(role_sets, mech_sets, o, "breaker", "shelf")
			if (flags & PuzzleModel.F_LAUNCH) and to >= 0 and m.edge_at[to] >= 0:
				_add(role_sets, mech_sets, o, "ballast", "seesaw%d" % (m.edge_at[to] >> 1))
			for d in _doors_crossed(m, from, to):
				_add(role_sets, mech_sets, o, "cargo", "L%d" % m.door_letter[d])
			var unblock := _unblock_mech(m, path, i, from)
			if unblock != "":
				_add(role_sets, mech_sets, o, "unblock", unblock)
		# Предмет як опора дії (піраміда, кидок)
		if aux >= 0 and aux + m.W < m.N and kind in [PuzzleModel.A_PYRAMID, PuzzleModel.A_THROW]:
			for o in _objects(m):
				if _pos(p, o) == aux + m.W or _pos(s, o) == aux + m.W:
					_add(role_sets, mech_sets, o, "step", "climb")
					used_objs[o] = true
		# Вільний рух, можливий лише завдяки предмету (сходинка) або напарнику на плиті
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
			if partner >= 0 and m.plate_at[partner] >= 0:
				var q2 := p.duplicate()
				q2[1 - b] = PuzzleModel.NONE
				if not m.reach_in(q2, b, p[b], m.open_for(q2, b)).vis[target]:
					pm.C += 1
			# Канат: легкий іде туди, куди без натягу не дійти (раз на хват)
			if b == PuzzleModel.LIGHT and p[PuzzleModel.S_ROPE] != 0 and not grip_counted:
				var q3 := p.duplicate()
				q3[PuzzleModel.S_ROPE] = 0
				if not m.reach_in(q3, b, p[b], m.open_for(q3, b)).vis[target]:
					grip_counted = true
					pm.C += 1
					pm.CA += 1
					pm.CA_rope += 1
		# Ліфт: рух (і хват, до якого герой дійшов сам), можливий лише завдяки вазі напарника на платформі
		# Опора піраміди чи кидка теж іде до місця дії сама, і цей підхід буває можливим лише завдяки напарнику на ліфті
		# (графовий генератор: важкий ліфтом на проріз h4, поки легкий з ящиком на противазі, а наступна дія — піраміда)
		if kind in [PuzzleModel.A_MOVE, PuzzleModel.A_STAR, PuzzleModel.A_GRIP, PuzzleModel.A_PYRAMID, PuzzleModel.A_THROW]:
			var b2 := PuzzleModel.act_actor(a)
			if kind == PuzzleModel.A_PYRAMID or kind == PuzzleModel.A_THROW:
				b2 = PuzzleModel.HEAVY
			if s[b2] != p[b2] and _needs_partner_lift(m, p, b2, s[b2]):
				pm.C += 1
				pm.CA += 1
				pm.CA_lift += 1
				prop_set["lift%d" % m.lift_under(p, p[1 - b2])] = true
		if flags & PuzzleModel.F_SYNC:
			pm.C += 1
			# Кидок і удар пузом — герої тримають один одного (комбо з уроку); решта синхронних дій —
			# підкидання дошкою й розгойдування: кожен на своєму місці, але в одне вікно
			if kind != PuzzleModel.A_THROW and kind != PuzzleModel.A_BUMP:
				pm.CA += 1
	for o: int in role_sets:
		var rs: Dictionary = role_sets[o]
		pm.roles[o] = rs.keys()
		pm.R = maxi(pm.R, rs.size())
	for o: int in mech_sets:
		pm.X += maxi(0, (mech_sets[o] as Dictionary).size() - 1)
	pm.N = used_objs.size()
	var unused := 0
	for pi in m.n_plates:
		if not used_plates.has(pi):
			unused += 1
		elif m.plate_need[pi] > PuzzleModel.WEIGHT_LIGHT:
			# Важка плита: легкий сам її не тисне — тримає важкий чи ящик
			prop_set["heavy_plate%c" % (65 + m.plate_letter[pi])] = true
	for o in _objects(m):
		if not used_objs.has(o):
			unused += 1
	pm.D = float(unused) / maxf(1.0, float(used_plates.size() + used_objs.size()))
	if with_branches:
		_branches(pm, solver, path)
	for k: String in prop_set:
		pm.props.append(k)
	pm.props.sort()
	pm.P = pm.props.size()
	pm.score = W_STEP * pm.L + W_CROSS * pm.X + W_EXTRA_OBJ * maxi(0, pm.N - 1) + W_COOP * pm.C + W_PROP * pm.P
	if pm.L < HARD_MIN_STEPS:
		pm.hard_missing.append("L<%d" % HARD_MIN_STEPS)
	if pm.X < HARD_MIN_CROSS:
		pm.hard_missing.append("X<%d" % HARD_MIN_CROSS)
	if pm.CA < HARD_MIN_APART:
		pm.hard_missing.append("CA<%d" % HARD_MIN_APART)
	pm.hard = pm.hard_missing.is_empty()
	if pm.T_max > T_MAX_OK:
		pm.warnings.append("хибна гілка глибиною %d > %d" % [pm.T_max, T_MAX_OK])
	return pm


## Чи крок — окреме рішення гравців (L):
## - дія: ціна > 0 без надбавки за хід ліфта (довгий ритм ×n — теж одне рішення), або безкоштовний крок із незворотною
##   подією механізму (EVENT_FLAGS);
## - кільце (A_RING, у розв'язувачі ціна 0), якщо легкий без нього туди не дістає (_ring_needed): як піраміда чи кидок, це
##   ключова дія, яку треба придумати; кільце, до якого легкий злетів, хоча міг дійти, — рух, а не рішення;
## - хід ліфта без іншого рішення (крок, вартість якого — лише надбавка F_LIFT, найчастіше рух: ступив на платформу чи
##   зійшов з неї) — рішення, лише якщо починає нове використання ліфта (_lift_step_decision).
## lift_use — ліфти поточного використання, функція його оновлює.
static func _is_decision(m: PuzzleModel, p: PackedInt32Array, s: PackedInt32Array, a: int, cost: int,
		lift_use: Dictionary) -> bool:
	var kind := PuzzleModel.act_kind(a)
	var flags := PuzzleModel.act_flags(a)
	var lift_moved := (flags & PuzzleModel.F_LIFT) != 0 and kind != PuzzleModel.A_LIFT
	var own_cost := cost - (LIFT_SURCHARGE if lift_moved else 0)
	var own := own_cost > 0 or (flags & EVENT_FLAGS) != 0 \
			or (kind == PuzzleModel.A_RING and _ring_needed(m, p, PuzzleModel.act_dest(a)))
	if own:
		# Нове рішення закриває попереднє використання ліфта; якщо воно саме зрушило ліфт (напр., ящик заштовхнуто на
		# платформу), подальші ходи того ліфта без нового рішення — частина цього рішення
		lift_use.clear()
		for i in _lifts_moved(m, p, s):
			lift_use[i] = true
		return true
	if not lift_moved:
		return false
	return _lift_step_decision(m, p, s, lift_use)


## Одне використання ліфта — одне рішення. Використання — послідовні кроки, що зрушують той самий ліфт, без іншого
## рішення між ними: ступив на противагу (легкий поїхав угору), зійшов з неї (ліфт повернувся), перейшов платформу, що
## осідає під ним, — це один задум «ліфт везе легкого», а не чотири. Перший такий крок — рішення, решта ходів того
## самого ліфта до наступного рішення — ні. Хід іншого ліфта — окреме використання. «Гарматне ядро II»: ящик на противагу
## (ліфт), легкий штовхає ядро (рішення), ящик з противаги (ліфт) — два використання, бо між ними є рішення.
static func _lift_step_decision(m: PuzzleModel, p: PackedInt32Array, s: PackedInt32Array, lift_use: Dictionary) -> bool:
	var fresh := false
	for i in _lifts_moved(m, p, s):
		if not lift_use.has(i):
			lift_use[i] = true
			fresh = true
	return fresh


## Ліфти, що зрушили на кроці p → s.
static func _lifts_moved(m: PuzzleModel, p: PackedInt32Array, s: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in m.n_lifts:
		if m.lift_offset(p, i) != m.lift_offset(s, i):
			out.append(i)
	return out


## Кільце потрібне: клітинки, куди легкий приземлився, без кільця (лише ходою й стрибками з того самого стану) не
## досягти.
static func _ring_needed(m: PuzzleModel, p: PackedInt32Array, dest: int) -> bool:
	var b := PuzzleModel.LIGHT
	if dest < 0 or p[b] < 0:
		return false
	return not m.reach_in(p, b, p[b], m.open_for(p, b)).vis[dest]


## P: механізми з порогом ваги, які спрацювали на кроці p → s. Дієслово в них спільне (стати, взятися, пройти), а
## результат залежить від того, хто це робить, і рахуємо лише ті, де легкий (вага 1) і важкий (вага 2) дають різне:
## - канат: натягує лише вага ≥ 2 (Sim.ROPE_TENSION_WEIGHT; дії «легкий тримає» в моделі немає), іде ним лише
##   вага ≤ ROPE_CARRY — хват і хода разом одне питання «хто тримає»;
## - крихка полиця: ламає вага ≥ FRAGILE_BREAK (важкий чи ящик), легкий проходить по ній;
## - ліфт: куди їде, вирішує порівняння ваг на платформах (хід ліфта; рух завдяки вазі напарника — у compute);
## - важка плита — у compute, за використаними плитами (поріг plate_need > ваги легкого).
## Не рахуємо: звичайну плиту (тисне будь-хто), дошку (хто летить, підказує ціль, а не вага; вага лише міняє висоту), дії
## з дієсловом одного героя — кидок, удар пузом, піраміда, ривок: це ролі, які гравці вчать разом із дією, а не
## властивості, які треба розгадати.
static func _props(m: PuzzleModel, p: PackedInt32Array, s: PackedInt32Array, flags: int, out: Dictionary) -> void:
	var gripped := s[PuzzleModel.S_ROPE] & ~p[PuzzleModel.S_ROPE]
	var broken := s[PuzzleModel.S_BROKEN] & ~p[PuzzleModel.S_BROKEN]
	for k in m.n_ropes:
		if gripped & (1 << k):
			out["rope%d" % k] = true
	if PuzzleModel.FRAGILE_BREAK > PuzzleModel.WEIGHT_LIGHT:
		for k in m.shelf_gate.size():
			if broken & (1 << k):
				out["shelf%d" % k] = true
	if flags & PuzzleModel.F_LIFT:
		for i in m.n_lifts:
			if m.lift_offset(p, i) != m.lift_offset(s, i):
				out["lift%d" % i] = true


## Герой b дійшов до target лише завдяки вазі напарника на платформі ліфта: без напарника (ліфт заново осідає)
## target недосяжна в жодній гілці осідання.
static func _needs_partner_lift(m: PuzzleModel, p: PackedInt32Array, b: int, target: int) -> bool:
	var partner := p[1 - b]
	if partner < 0 or m.lift_under(p, partner) < 0:
		return false
	var q := p.duplicate()
	q[1 - b] = PuzzleModel.NONE
	for br: Array in m.settle_new(q, 0):
		var q2: PackedInt32Array = br[0]
		if q2[b] >= 0 and m.reach_in(q2, b, q2[b], m.open_for(q2, b)).vis[target]:
			return false
	return true


static func _objects(m: PuzzleModel) -> PackedInt32Array:
	var o := PackedInt32Array()
	for i in m.n_crates:
		o.append(PuzzleModel.OBJ_CRATE + i)
	return o


static func _pos(st: PackedInt32Array, o: int) -> int:
	return st[PuzzleModel.S_CRATES + o - PuzzleModel.OBJ_CRATE]


static func _set_pos(st: PackedInt32Array, o: int, c: int) -> void:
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
	if m.cy[from] + 1 < m.H and m.door_at[from + m.W] >= 0:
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
	var prop_list := " (%s)" % ", ".join(props) if P > 0 else ""
	return "L=%d R=%d N=%d T=%d(2–3: %d, max %d) V=%.2f X=%d C=%d CA=%d P=%d%s D=%.2f бал=%.1f %s" % [L, R, N, T, T23,
			T_max, V, X, C, CA, P, prop_list, D, score, "складна" if hard else "не складна (%s)" % ", ".join(hard_missing)]
