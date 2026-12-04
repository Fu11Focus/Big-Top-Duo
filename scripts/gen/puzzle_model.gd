class_name PuzzleModel
extends PuzzleRelax
## Абстрактна модель кімнати для розв'язувача P5 (docs/design/generator-p5.md, docs/design/solver-v2-plan.md): верх
## ланцюжка PuzzleCore → PuzzleMech → PuzzleLift → PuzzleRelax → PuzzleModel. Тут — збирання моделі, дії (наступники)
## і ціль. Геометрія, ворота, досяжність і осідання — PuzzleCore; механіки v2 — PuzzleMech і PuzzleLift; евристика —
## PuzzleRelax.
##
## Дії — значущі кроки: штовхнути ящик, піраміда, кидок, удар пузом, важкий на легкому (дозвільний), дошка (падіння
## напарника й ритм), падіння в прірву (телепорт до напарника), дії механік v2 (_succ_mech, _succ_lift).

var _pair_cache := {}


## lvl — карта (LevelData.parse); кімнати з механіками, яких модель ще не знає, — uses_unsupported.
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
	_build_mech()
	_build_lift()
	_build_falls()
	_build_floors()
	_build_tables()
	_build_mech_tables()
	_build_lift_tables()
	_build_scc()
	_build_spots()
	_build_relaxed()
	_build_start()


## Чи є в карті механіки, яких модель ще не вміє (тоді кімнату розв'язувач пропускає). Кожна частина механік v2
## прибирає свій пропуск у своєму файлі (PuzzleMech.mech_supported, PuzzleLift.lift_supported).
static func uses_unsupported(lvl: LevelData) -> bool:
	return not PuzzleMech.mech_supported(lvl) or not PuzzleLift.lift_supported(lvl)


## Скидає всі кеші пошуку, що залежать від правил моделі й досяжностей, і перебудовує правила послаблення. Для
## перемикачів правил після побудови (напр., lift_air_weight у PuzzleLift): прогін після перемикання не залежить від
## історії.
func _clear_caches() -> void:
	_adj_cache.clear()
	_succ_cache.clear()
	_pair_cache.clear()
	_single_cache.clear()
	_drop_cache.clear()
	_conc_cache.clear()
	_los_cache.clear()
	_canon_cache.clear()
	_build_relaxed_doors()


## Міняє заборону дій (BAN_*) у вже побудованій моделі: генератор перевіряє кілька ключових дій на одній карті, а побудова
## моделі великої кімнати — сотні мілісекунд. Заборона лише прибирає наступників (евристика лишається нижньою межею), тож
## після скидання кешів і старту прогін той самий, що й на новій моделі з цією забороною.
func set_banned(ban: int) -> void:
	banned = ban
	_clear_caches()
	_build_start()


func _build_start() -> void:
	var st := PackedInt32Array()
	st.resize(S_CRATES + n_crates)
	for b in 2:
		var s: Vector2 = level.spawns[b]
		st[b] = int(s.y / LevelData.TILE) * W + int(s.x / LevelData.TILE)
		spawn_cell[b] = st[b]
	for i in n_crates:
		st[S_CRATES + i] = crate_home[i]
	_start_mech(st)
	_start_lift(st)
	var out: Array = []
	_settle(st, 0, out)
	start_state = out[0][0] if out.size() > 0 else st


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
			# Не лише перша клітинка виходу: інша може бути плитою й відчинити двері напарнику
			var r2 := reach_of(s2, 1 - first)
			for e2 in exit_list[1 - first]:
				if r2.vis[e2]:
					return true
	return false


# === Наступники ==================================================================

## Усі наступники стану: [[стан, ціна, код дії], ...]. Порядок генерації детермінований.
func successors(st: PackedInt32Array) -> Array:
	var out: Array = []
	var rh := reach_of(st, HEAVY)
	var rl := reach_of(st, LIGHT)
	var combos := _combos(st, rh, rl)
	_succ_moves(st, HEAVY, rh, out)
	_succ_moves(st, LIGHT, rl, out)
	if not (banned & BAN_PUSH):
		_succ_push(st, HEAVY, rh, out)
		_succ_push(st, LIGHT, rl, out)
	_succ_mech(st, rh, rl, out)
	_succ_lift(st, rh, rl, out)
	# Дії, після яких обидва герої стоять у нових клітинках, залежать лише від решти стану й досяжностей
	# (не від того, де саме герої стояли) — кешуємо готові наступники за цим ключем; порядок той самий.
	var ck := st.slice(S_WORLD)
	ck.append_array([rh.id, rl.id])
	for cmb: Array in combos:
		ck.append_array([(cmb[0] as Reach).id, (cmb[1] as Reach).id])
	ck.append(0)
	var grp: Array = _succ_cache.get(ck, [])
	if grp.is_empty() and not _succ_cache.has(ck):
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
	return out


## Кеш наступників, що не залежать від клітинок героїв (див. successors).
var _succ_cache := {}


## Узгоджені пари позицій для спільних дій: напарник стоїть, а я йду куди можу (з його допомогою),
## або обидва йдуть, не покладаючись одне на одного (плити, які тримав напарник, не рахуємо).
## Кожен елемент — [досяжність важкого, досяжність легкого].
func _combos(st: PackedInt32Array, rh: Reach, rl: Reach) -> Array:
	# Якщо ніхто не стоїть на плиті, напарник нічого не тримає: повні досяжності незалежні (заклинені двері тримає
	# той, хто в прорізі, — це рідкість, тоді досяжності просто ширші)
	var helps := false
	var held := false
	for b in 2:
		var c := st[b]
		if c >= 0 and plate_at[c] >= 0:
			helps = true
		if c >= 0 and _holds_mech(st, b):
			held = true
	if not helps and not held:
		return [[rh, rl]]
	if held:
		# Хтось тримає механізм своєю вагою (ліфт): «незалежна» пара рахувала б світ, ніби механізм лишився, де був
		return [[rh, single(st[S_LIGHT])], [single(st[S_HEAVY]), rl]]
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
		elif scc[b][c] >= 0 and floor_ok[b][c] and not pin[b][c] and not seen_scc.has(scc[b][c]):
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
					or (cy[c0] + 1 < H and door_at[c0 + W] >= 0)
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
				if t == B_GATE and (open >> gate_at[nc]) & 1 == 0:
					break
				if _has_obj(s2, nc):
					break
				# Той, хто штовхає, займає клітинку ящика
				if m == HEAVY:
					var up := cc - W
					if cy[cc] < 1 or base[up] == LevelData.SOLID:
						break
					if base[up] == B_GATE and ((open | head_free_gates) >> gate_at[up]) & 1 == 0:
						break
					if base[up] == LevelData.POSTER and (s2[S_TORN] >> poster_at[up]) & 1 == 0:
						break
				if m == LIGHT and not permissive and steps >= LIGHT_PUSH_MAX:
					break
				s2[S_CRATES + i] = nc
				s2[m] = cc
				cc = nc
				steps += 1
				# Той, хто штовхає, зійшов з плити — її двері зачиняються й виштовхують усіх із прорізу (Sim:
				# _clear_doorway): ящик у прорізі — на вільний бік (ближній зайнятий тим, хто штовхає, тож на дальній), а
				# той, хто штовхає, у прорізі — назад. Поштовх на цьому кінчається: далі в зачинені двері не пройти. Без
				# цього модель везла ящик крізь двері важкої плити разом із важким одним поштовхом.
				var open2 := open_global(s2)
				if _door_closed_at(nc, open2) or _door_closed_at(s2[m], open2):
					_emit(out, s2, 1, A_PUSH, m, OBJ_CRATE + i, nc, 0)
					last_rec = -2
					break
				# Ящик (чи той, хто штовхає) зрушив вагою ліфт: платформа рушає одразу (2 тайли/с, ящик іде 2.25), ящик
				# осідає з нею й упирається в стіну шахти. Поштовх кінчається тут, далі — осідання (PuzzleLift).
				# Перевірено в Sim (generator-p5.md, ітерація 4): без цього модель везла ящик крізь v і u ліфта для легкого.
				if push_moves_lift(s2):
					_emit(out, s2, 1, A_PUSH, m, OBJ_CRATE + i, nc, 0)
					last_rec = -2
					break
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


## Клітинка c — проріз дверей, зачинених в open.
func _door_closed_at(c: int, open: int) -> bool:
	return door_at[c] >= 0 and base[c] == B_GATE and (open >> gate_at[c]) & 1 == 0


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
	if t == B_GATE and (open >> gate_at[nb]) & 1 == 0:
		return -1
	if t == LevelData.POSTER and (st[S_TORN] >> poster_at[nb]) & 1 == 0:
		return -1
	return nb if _obj_supported(st, nb, open) else -1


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
## і без стіни між ними на висоті голови. Стіна — і зачинені двері (open — ворота світу, де герой стоїть у c).
func _can_mount(r: Reach, c: int, body: int, open: int) -> bool:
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
				if _mount_wall(xx, hy, open) or (body == HEAVY and _mount_wall(xx, hy - 1, open)):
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
	var key := PackedInt32Array([kind, base_r.id, new_r.id, mount_r.id])
	key.append_array(_world_key(st))
	var hit: Variant = _pair_cache.get(key)
	if hit != null:
		return hit
	var t: TrajTable = tables[kind]
	var fly_body := t.body
	var torn := st[S_TORN]
	var objs := objs_of(st)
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
		# Світ польоту: опора стоїть в a, той, хто злітає, — на ній (плит не тисне)
		var sa := st.duplicate()
		sa[base_body] = a
		sa[fly_body] = NONE
		var open := open_global(sa)
		if kind != K_BUMP_GROUND and not _can_mount(mount_r, a, fly_body, open):
			continue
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
				var l := _land(t.tx[ti], t.ta[ti], open, torn | (pm if tear else 0), objs)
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
			for r2: Array in gen_concrete(kind, fly_body, kmax, cx[a], y0, open, torn, objs):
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
			var l := _land(t.tx[ti], t.ta[ti], open, torn, objs)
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


## Кеш _max_drop: світ стану (_world_key) → {ключ досяжності, краю, тіла й воріт → [падіння, клітинка]}.
var _drop_cache := {}


func _drop_world(st: PackedInt32Array) -> Dictionary:
	var wk := _world_key(st)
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
			for res: Array in gen_concrete(kind, b, kmax, cx[p], cy[p] - 1, open, st[S_TORN], objs_of(st)):
				var l: int = res[0]
				if l < 0 or r.vis[l] or seen.has(l) or not hero_can_stand(s2, b, l, open):
					continue
				seen[l] = true
				var s3 := s2.duplicate()
				s3[b] = l
				_emit(out, s3, 1, A_TELEPORT, b, -1, l, 0)


