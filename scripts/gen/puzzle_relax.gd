class_name PuzzleRelax
extends PuzzleLift
## Послаблена задача для евристики A* (нижня межа значущих кроків, docs/design/generator-p5.md, solver-v2-plan.md, розділ 3).
##
## Для кожного героя — граф клітинок: афіші розірвані, предмети ніде не заважають, ворота прохідні, а зачинені
## ще й підлога (приземлитися можна на будь-які з них). Ребро — стрибок чи дія: ціна (скільки значущих кроків),
## висота стосу предметів під героєм у джерелі (v), маска воріт, крізь які летить герой. Види:
## - REL_MOVE (ціна 0): власний стрибок (зі стосу теж); «залізти на голову» основи з ±2 клітинок;
## - REL_TRANS (1): переносить напарник: піраміда, кидок, удар пузом, важкий на легкому;
## - REL_LAUNCH (1–4): дошку гойдають герої (падіння напарника, ритм: ціна росте з висотою, як у rock_cost);
## - REL_LAUNCH_OBJ (0): дошку гойдає предмет, що впав на піднятий край з висоти щонайменше F.
## Падіння в прірву — на напарника будь-куди (ціна 1).
##
## Кожна платна дія або переносить одного героя, або переносить предмет (поштовх). Нехай розв'язок має r платних
## перенесень предметів. Тоді нових місць предметів ≤ r, і ребро доступне, лише якщо його «потреба» ≤ r:
## - стос: v мінус предмети, що там уже можуть бути без платних дій (лежать або впадуть по стовпчику);
## - двері: 1, якщо їх не відчинити без нових предметів (_door_free: непокритих плит більше, ніж може натиснути
##   напарник; важку плиту легкий сам не тисне);
## - дошка від предмета: скільки перенесень, щоб предмет опинився над піднятим краєм на F (0, якщо вже висить над
##   краєм; 1, якщо лежить не нижче; вище підняти ящик може лише механіка — _rel_rise_cost);
## стос і двері додаються (різні предмети), якщо стос не на плиті чи в прорізі цих дверей.
## A(r) — сума часток героїв (_rel_bound) у такому графі, межа — min по r від r + A(r).
## Ворота, що не двері (полиці, рядки ліфта), у послабленні завжди прохідні (_door_free їх додає); механіки
## додають свої ребра в _rel_mech і _rel_lift.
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
	var free := PackedInt32Array([0, 0])  # маска воріт, які кожен герой проходить без нових предметів
	## По ящиках: [бік дошки × (F_MAX + 1) + F] → найменше перенесень, щоб цей ящик упав на бік з висоти F, і маски
	## вільних воріт без цього ящика (він піде з плити).
	var raise: Array[PackedInt32Array] = []
	var free_wo: Array[PackedInt32Array] = []
	var extra: Array = []                # [r][тіло] → [зворотні ребра (ціль → [джерело, ціна, ...]), падіння]
	var tabs: Array = []                 # [r][тіло][ціль] → відстані (порожньо — ще не рахували)
	var m_extra := {}                    # обов'язкові двері: [маска літер, r, тіло] → як extra
	var m_tabs := {}                     # [маска літер, r, тіло, ціль] → відстані


var rel_vmax := 0
var rel_rmax := 1
# rel_r_cap і _rel_rise_cost оголошено в PuzzleLift (він їх задає).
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
## Маска воріт, які кожен герой проходить без предметів (напарник на плиті; ворота, що не двері).
var _door_free0 := PackedInt32Array([0, 0])
var _has_pit := false
## Статичні таблиці [тіло][ціль]: rel_k[k] — нижня межа «стоси до k»; rel_strict — без предметів.
var rel_k: Array = []
var rel_strict: Array = [[], []]
var _csr_cache := {}
var _cfg_cache := {}
## Обов'язкові двері (див. _mandatory): літери, для яких останньому, хто проходить, потрібен предмет-тримач;
## [літера] → маска дверей, клітинки-тримачі (плити без фіксації; прорізи — щедро, на випадок заклинювання),
## таблиці виходу без цих дверей.
var _m_letters := PackedInt32Array()
var _m_doors := PackedInt32Array([0, 0, 0, 0])
var _m_places: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
var _m_tabs: Array = [null, null, null, null]
## Статистика для звіту.
var cfg_built := 0


func _build_relaxed() -> void:
	rel_vmax = n_crates
	rel_rmax = rel_vmax + REL_R_EXTRA
	if rel_r_cap < 0:
		rel_r_cap = rel_rmax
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
	for b in 2:
		_rel_mech(b)
		_rel_lift(b)
	rel_k.resize(rel_vmax + 1)
	for k in rel_vmax + 1:
		rel_k[k] = [[], []]
	for b in 2:
		for k in range(0, rel_vmax + 1):
			var csr := _rel_csr(b, CSR_LB, k, 0)
			var kt: Array = []
			for tgt: PackedInt32Array in _rel_targets[b]:
				kt.append(_rel_bfs(csr, {}, PackedInt32Array(), tgt))
			rel_k[k][b] = kt
	_build_relaxed_doors()


## Частина послаблення, що залежить від правил дверей: вільні без предметів ворота, «строгі» таблиці, обов'язкові
## двері. Скидає кеші, що від цього залежать (викликати заново, якщо правило моделі перемкнули після побудови).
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


## Літери дверей, для яких останній, хто проходить, не обійдеться без предмета-тримача: двері тримає лише плита
## (ADR-0010), а плит без фіксації більше, ніж може натиснути напарник, що вже по той бік і далі не повертається
## (з плити дійде до виходу без цих дверей). Важку плиту напарник тримає, лише якщо він важкий.
func _build_mandatory() -> void:
	for letter in 4:
		var dmask := 0
		for d in n_doors:
			if door_letter[d] == letter:
				dmask |= 1 << d
		if dmask == 0:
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
		var np_need := PackedInt32Array()
		for p in n_plates:
			if (plates & (1 << p)) and not (plate_latch_mask & (1 << p)):
				np.append(plate_cell[p])
				np_need.append(plate_need[p])
				places.append(plate_cell[p])
		# Прорізи — щедро: тіло, якому тісно з обох боків, заклинює двері (_doors_jammed)
		for c in N:
			if door_at[c] >= 0 and (dmask & (1 << door_at[c])):
				places.append(c)
		var solo := false
		for last in 2:
			var other := 1 - last
			var tab_o: PackedInt32Array = tabs[other]
			if np.size() == 1 and floor_ok[other][np[0]] and tab_o[np[0]] < H_INF \
					and (other == HEAVY or np_need[0] <= WEIGHT_LIGHT):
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
## не допоможе (_build_mandatory). Кожна така літера — окреме місце, куди якась платна дія має покласти предмет.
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
	# Ворота, у прорізі яких герой уже стоїть, — щедро прохідні: двері могли заклинитися (тісно з обох боків)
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


## Стос у c може сам тримати двері з маски dm: c — плита їхньої літери або (щедро, заклинювання) проріз.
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


## Маска воріт, які зайняло б тіло в (x, y), або -1 — тверде (низ карти прохідний).
func _rel_clear(body: int, x: int, y: int) -> int:
	if x < 0 or x >= W or y < 0:
		return -1
	if y >= H:
		return 0
	var c := y * W + x
	if base[c] == LevelData.SOLID:
		return -1
	var m := (1 << gate_at[c]) if gate_at[c] >= 0 else 0
	if body == HEAVY:
		if y - 1 < 0:
			return -1
		var u := c - W
		if base[u] == LevelData.SOLID:
			return -1
		if gate_at[u] >= 0:
			m |= 1 << gate_at[u]
	return m


## Приземлення траєкторій виду kind від (x0, y0) у послабленні: [клітинка, маска воріт, ...] (OUT — за низ карти).
## Ворота й афіші прохідні (крізь ворота — їхній біт у масці), приземлитися можна на будь-які по дорозі вниз.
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


## Маска воріт, які герой b проходить без нових предметів, коли предмети можуть бути в клітинках cells
## (клітинка × 8 + стос). Двері: непокритих предметами плит без фіксації немає, або одна, і її тримає напарник
## (важку — лише важкий); щедро — предмет у прорізі (заклинювання). Ворота, що не двері, — завжди.
func _door_free(b: int, cells: PackedInt32Array) -> int:
	var free := ((1 << n_gates) - 1) & ~door_mask
	var partner := 1 - b
	for d in n_doors:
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
		var partner_can := true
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
			if partner == LIGHT and plate_need[p] > WEIGHT_LIGHT:
				partner_can = false
		if uncovered == 0 or (uncovered == 1 and partner_can):
			free |= 1 << d
	return free


## Розкладка предметів стану (кеш): клітинки, де предмети лежать і куди впадуть по стовпчику (ящик, що може
## випасти за низ карти, — ще й дім), вільні ворота, підйом предметів над дошками.
func _cfg_of(st: PackedInt32Array) -> RelCfg:
	var key := st.slice(S_CRATES)
	var cfg: RelCfg = _cfg_cache.get(key)
	if cfg != null:
		return cfg
	cfg = RelCfg.new()
	cfg.cells = _cfg_cells(st, -1)
	for qv in cfg.cells:
		cfg.vc_max = maxi(cfg.vc_max, qv & 7)
	for b in 2:
		cfg.free[b] = _door_free(b, cfg.cells)
	var stride := _f_max + 1
	for oi in n_crates:
		var wo := _cfg_cells(st, oi)
		cfg.free_wo.append(PackedInt32Array([_door_free(HEAVY, wo), _door_free(LIGHT, wo)]))
		var lf := PackedInt32Array()
		lf.resize(_side_cells.size() * stride)
		lf.fill(H_INF)
		var c := st[S_CRATES + oi]
		for side in _side_cells.size():
			for f in range(1, stride):
				var best := _rel_raise(c, side, f)
				if _has_pit:
					best = mini(best, 1 + _rel_raise(crate_home[oi], side, f))
				lf[side * stride + f] = best
		cfg.raise.append(lf)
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


## Клітинки розкладки (× 8 + стос), відсортовано; skip — ящик, якого не рахуємо (-1 — рахуємо всі).
func _cfg_cells(st: PackedInt32Array, skip: int) -> PackedInt32Array:
	var cells := PackedInt32Array()
	var cnt := PackedInt32Array()
	for oi in n_crates:
		var c := st[S_CRATES + oi]
		if c < 0 or oi == skip:
			continue
		var q := c
		while true:
			_cfg_bump(cells, cnt, q)
			if cy[q] + 1 >= H:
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


## Скільки перенесень щонайменше, щоб ящик з клітинки c упав на бік side дошки з висоти ≥ f: уже висить над краєм — 0;
## лежить не нижче точки падіння — 1 (зіштовхнути); нижче — _rel_rise_cost (без ліфта ящик угору не підняти).
func _rel_raise(c: int, side: int, f: int) -> int:
	var best := H_INF
	for e in _side_cells[side]:
		var col := _col_free(e)
		if f > col - 1:
			continue
		var yt := cy[e] - 1 - f
		if c >= 0 and cx[c] == cx[e] and cy[c] <= yt and cy[c] >= cy[e] - col:
			return 0
		if c < 0:
			continue
		var up := cy[c] - yt
		best = mini(best, 1 if up <= 0 else _rel_rise_cost)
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
		for o in cfg.raise.size():
			var rs := cfg.raise[o][_rel_aux[b][e]]
			if rs < H_INF:
				need = mini(need, rs + (1 if (_rel_dm[b][e] & ~(cfg.free_wo[o][b] | dm_add)) != 0 else 0))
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
	# Дія, що переносить кілька предметів одразу (ліфт), ламає «нових місць ≤ r» — тоді після r_cap беремо найслабшу межу
	var r_cap := mini(rel_r_cap, rel_rmax)
	if _m_letters.size() > 0:
		cfg = _cfg_of(st)
		var mm := _mandatory(st, cfg)
		if mm != 0:
			# Обов'язкові двері: nm окремих місць для тримачів, решта бюджету r — на стоси, двері й дошку
			var nm := _popcount(mm)
			bm = r_cap + nm + lb0
			for r in r_cap:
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

