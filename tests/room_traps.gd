extends RefCounted
## Оцінка пасток рішення ручної кімнати (ADR-0013): скільки на оптимальному шляху «правдоподібних хибних ходів».
## Не набір тестів (ім'я не test_*): підключають тести ручних складних кімнат через preload. У метрику scripts/gen не
## вбудовано свідомо: це оцінка для дизайнера, а не для генератора.
##
## Як рахуємо. Розв'язувач обходить УВЕСЬ простір станів моделі (keep_graph, без зупинки на цілі), далі зворотний
## Дейкстра від усіх цільових станів дає точну ціну до цілі d(s) для кожного стану. Для кожного стану s оптимальної гри
## (на будь-якому найкоротшому шляху: ціна від старту + d(s) = L, тож і після безкоштовних ходів на кшталт «стати на
## плиту») і кожного ходу s → s' з ціною c рахуємо втрату c + d(s') − d(s). Хід — «правдоподібний хибний», якщо:
## - він дає видимий прогрес: нова натиснута плита (герой чи ящик став на плиту), нові відчинені двері, зламана крихка
##   полиця, герой пройшов дверима (перетнув колонку дверей, обидва кінці ходу на висоті прорізу) чи ящик так само
##   пройшов дверима геть від свого старту;
## - і після нього кімната нерозв'язна (d(s') = ∞) або втрата ≥ LOSS_MIN.
## Той самий хід (той самий герой чи ящик, та сама дія, та сама клітинка призначення) у кількох станах шляху — одна
## пастка (traps), а всі пари «стан шляху, хід» — у raw.
##
## Межі оцінки: модель макро-ходова (рух героя — ціна 0, поштовх ящика на будь-яку відстань — 1, кільце — 0), тож
## «зайва прогулянка» туди й назад нічого не коштує, і пастку, яку виправляє один поштовх, оцінка з LOSS_MIN 2 не бачить
## (для неї — analyze(..., 1)). «Правдоподібність» оцінка не зважує: поштовх ящика легким (0.3 тайла/с) і випадкові
## «переборщив на клітинку» рахуються нарівні із задуманими пастками, тож число — верхня межа, а не оцінка гравця.

## Найменша втрата (у ціні розв'язувача), з якої хибний хід вважаємо пасткою (за замовчуванням; analyze бере й іншу).
const LOSS_MIN := 2
## Ліміт станів повного обходу (кімнати ADR-0013 мають тисячі станів).
const LIMIT := 200000
const INF := 1 << 30


## Підсумок оцінки.
class Report:
	extends RefCounted
	var ok := false                 # обхід повний, розв'язок є
	var why := ""                   # чому не ok
	var length := -1                # ціна найкоротшого розв'язку
	var states := 0                 # станів у повному обході
	var traps: Array[String] = []   # різні пастки (опис ходу й наслідок)
	var raw := 0                    # пари «стан шляху, хибний хід»
	var dead := 0                   # з них — після яких кімната нерозв'язна

	func summary() -> String:
		return "пасток %d (пар «стан, хід» %d, з них нерозв'язних %d), L=%d, станів %d" % [traps.size(), raw, dead,
				length, states]


static func analyze(rows: PackedStringArray, latch: Array = [], mode := PuzzleModel.MODE_CONSERVATIVE,
		loss_min := LOSS_MIN) -> Report:
	var rep := Report.new()
	var lvl := LevelData.parse(rows, latch)
	var m := PuzzleModel.new(lvl, mode, true, 0)
	var s := PuzzleSolver.new(m)
	s.max_states = LIMIT
	s.keep_graph = true
	s.solve(false)
	rep.states = s.states.size()
	if s.status == PuzzleSolver.STATUS_LIMIT:
		rep.why = "обхід не вмістився в %d станів" % LIMIT
		return rep
	if s.goal_id < 0:
		rep.why = "розв'язку немає (%s)" % s.status
		return rep
	rep.length = s.length
	var d := _dist_to_goal(s)
	# Стани оптимальної гри: на якомусь найкоротшому шляху (ціна від старту + ціна до цілі = L). Ходи без ціни (стати на
	# плиту, перейти) лишають гру оптимальною, тож пастку, до якої веде такий хід, теж бачимо.
	var seen := {}
	for id in s.states.size():
		if d[id] >= INF or s.dist[id] + d[id] != s.length or s.out_to[id].is_empty():
			continue
		var st: PackedInt32Array = s.states[id]
		for k in s.out_to[id].size():
			var to := s.out_to[id][k]
			var c := s.out_cost[id][k]
			var lost := INF if d[to] >= INF else c + d[to] - d[id]
			if lost < loss_min:
				continue
			var st2: PackedInt32Array = s.states[to]
			var a := s.out_act[id][k]
			var what := _progress(m, st, st2, PuzzleModel.act_kind(a) != PuzzleModel.A_PUSH)
			if what == "":
				continue
			rep.raw += 1
			if lost >= INF:
				rep.dead += 1
			var key := "%s %d %d" % [_subject(a), PuzzleModel.act_kind(a), PuzzleModel.act_dest(a)]
			if seen.has(key):
				continue
			seen[key] = true
			rep.traps.append("%s: %s ⇒ %s (уперше після %d з %d ціни)" % [_act_text(m, a), what,
					"нерозв'язно" if lost >= INF else "+%d" % lost, s.dist[id], s.length])
	rep.ok = true
	return rep


## Точна ціна до цілі для кожного стану повного обходу (зворотний Дейкстра; INF — ціль недосяжна).
static func _dist_to_goal(s: PuzzleSolver) -> PackedInt32Array:
	var n := s.states.size()
	var rin: Array[PackedInt32Array] = []
	var rcost: Array[PackedInt32Array] = []
	rin.resize(n)
	rcost.resize(n)
	for i in n:
		rin[i] = PackedInt32Array()
		rcost[i] = PackedInt32Array()
	for i in n:
		for k in s.out_to[i].size():
			var j := s.out_to[i][k]
			rin[j].append(i)
			rcost[j].append(s.out_cost[i][k])
	var d := PackedInt32Array()
	d.resize(n)
	d.fill(INF)
	# Ціни малі (≤ MAX_COST), тож черги за ціною — масиви, як у PuzzleSolver
	var buckets: Array[PackedInt32Array] = []
	buckets.resize(PuzzleSolver.MAX_COST * 4 + 2)
	for i in buckets.size():
		buckets[i] = PackedInt32Array()
	for g in s.goal_ids:
		d[g] = 0
		buckets[0].append(g)
	for c in buckets.size():
		var bi := 0
		while bi < buckets[c].size():
			var i := buckets[c][bi]
			bi += 1
			if d[i] != c:
				continue
			for k in rin[i].size():
				var j := rin[i][k]
				var nc := c + rcost[i][k]
				if nc < d[j] and nc < buckets.size():
					d[j] = nc
					buckets[nc].append(j)
	# Стани, яких обхід не розкрив (відсіяні евристикою як безнадійні), лишаються з INF — це й правда «ціль недосяжна»
	return d


## Хто робить видимий прогрес: ящик, якщо хід — поштовх, інакше герой (той самий прогрес тим самим — одна пастка).
static func _subject(a: int) -> String:
	var obj := PuzzleModel.act_obj(a)
	if PuzzleModel.act_kind(a) == PuzzleModel.A_PUSH and obj >= PuzzleModel.OBJ_CRATE:
		return "ящик%d" % (obj - PuzzleModel.OBJ_CRATE)
	return ["H", "L"][PuzzleModel.act_actor(a)]


## Видимий прогрес ходу st → st2 (опис) або "" — ходу не видно. Прохід дверима: героя — лише коли хід його власний
## (doors_pass; поштовх, що завів важкого за двері, — це прохід ящика), ящика — завжди.
static func _progress(m: PuzzleModel, st: PackedInt32Array, st2: PackedInt32Array,
		doors_pass: bool) -> String:
	var out := PackedStringArray()
	var p1 := m.pressed(st, -1)
	var p2 := m.pressed(st2, -1)
	for i in m.n_plates:
		if (p2 >> i) & 1 and not (p1 >> i) & 1:
			var c := m.plate_cell[i]
			out.append("плита (%d,%d) натиснута" % [m.cx[c], m.cy[c]])
	var o1 := m._doors_open(p1)
	var o2 := m._doors_open(p2)
	if o2 & ~o1:
		out.append("двері відчиняються")
	if st2[PuzzleModel.S_BROKEN] & ~st[PuzzleModel.S_BROKEN]:
		out.append("полиця зламана")
	var bodies: Array[int] = []
	if doors_pass:
		bodies.append_array([PuzzleModel.S_HEAVY, PuzzleModel.S_LIGHT])
	for i in m.n_crates:
		bodies.append(PuzzleModel.S_CRATES + i)
	for b in bodies:
		var a := st[b]
		var c := st2[b]
		if a < 0 or c < 0:
			continue
		for dd: Dictionary in m.level.doors:
			var dx := int(dd.x)
			var y0 := int(dd.y0)
			var y1 := y0 + int(dd.h) - 1
			if (m.cx[a] < dx) == (m.cx[c] < dx) or m.cx[a] == dx or m.cx[c] == dx:
				continue
			# Крізь проріз, а не над стіною чи з падінням: обидва кінці ходу на висоті дверей
			if m.cy[a] < y0 or m.cy[a] > y1 or m.cy[c] < y0 or m.cy[c] > y1:
				continue
			if b >= PuzzleModel.S_CRATES:
				# Ящик, заштовхнутий назад на той бік дверей, де він лежав на старті, — не прогрес
				var home := m.crate_home[b - PuzzleModel.S_CRATES]
				if (m.cx[home] < dx) == (m.cx[c] < dx):
					continue
			out.append("%s пройшов двері" % (["важкий", "легкий"][b] if b < 2 else "ящик%d" % (b - PuzzleModel.S_CRATES)))
			break
	return ", ".join(out)


static func _act_text(m: PuzzleModel, a: int) -> String:
	var k := PuzzleModel.act_kind(a)
	var d := PuzzleModel.act_dest(a)
	var obj := PuzzleModel.act_obj(a)
	var what := ""
	if obj >= PuzzleModel.OBJ_CRATE:
		what = ",ящик%d" % (obj - PuzzleModel.OBJ_CRATE)
	return "%s(%s%s)→(%d,%d)" % [PuzzleModel.A_NAMES[k], ["H", "L"][PuzzleModel.act_actor(a)], what,
			m.cx[d] if d >= 0 else -1, m.cy[d] if d >= 0 else -1]
