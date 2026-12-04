extends RefCounted
## Виконавець абстрактного розв'язку в Sim (generator-p5.md, ітерація 4): бере найкоротший консервативний розв'язок
## PuzzleSolver і перекладає кожен крок у ввід Sim. Загальний для всіх кроків, які трапляються в атомах v2: рух героя до
## клітинки, поштовх ящика, кидок (приціл добирається перебором), хват і відпускання каната, злам полиці з підкиданням
## легкого (кермування добирається перебором), ходи ліфта, кільце (момент прицілу в стрибку — перебором), зірка. Наприкінці обидва йдуть у вихід.
##
## Перебір іде відгалуженнями: Sim не копіюється (полиці й двері міняють тайли рівня), тож відгалуження — новий Sim, на
## якому повторено журнал вводу (детермінізм, ADR-0002).
##
## Після кожного кроку звіряємо Sim з моделлю: ящики мають стояти в тих самих клітинках, а кожен герой — у клітинці,
## досяжній у моделі з його клітинки в стані після кроку. Незбіг — запис у notes (розбіжність модель ↔ Sim), але виконання
## триває: висновок робить лише completed.
##
## Не набір тестів (ім'я не test_*): підключають тести (tests/test_generated_rooms.gd, test_room_*.gd) і
## tools/build_graph_pool.gd через preload.

const T := LevelData.TILE
const IDLE := {}
## Друкувати спроби переборів (налагодження).
static var debug := false
const HOLD := {"action": true}

## Скільки кроків Sim щонайбільше на один рух героя (≈20 с гри): довше — герой застряг.
const WALK_TICKS := 1200
## Кути кидка (градуси над горизонтом, у бік цілі), які пробуємо по черзі.
const THROW_ANGLES: Array[float] = [60.0, 65.0, 55.0, 70.0, 50.0, 75.0, 45.0, 80.0, 40.0, 85.0, 35.0, 30.0]


## Прогін одного розв'язку в Sim: журнал вводу, стан, зауваги.
class Run:
	extends RefCounted
	var rows: PackedStringArray
	var latch: Array
	var w: Sim
	var log: Array = []
	## Важкий тримає X у зоні T (між кроками grip і release): кожен крок йому подається HOLD.
	var gripping := false
	## Кільце мусить мати запас (ring_margin): інакше крок кільця не вдається, навіть якщо перебір знайшов удар.
	var ring_margin := false

	func _init(rows_: PackedStringArray, latch_: Array) -> void:
		rows = rows_
		latch = latch_
		w = Sim.new(LevelData.parse(rows, latch))

	func step(inp: Array) -> void:
		if gripping and inp[Sim.HEAVY].is_empty():
			inp = [HOLD, inp[Sim.LIGHT]]
		w.step(inp)
		log.append(inp)

	## Копія прогону з тим самим станом: новий Sim + повтор журналу.
	func fork() -> Run:
		var r := Run.new(rows, latch)
		for inp: Array in log:
			r.w.step(inp)
		r.log = log.duplicate()
		r.gripping = gripping
		r.ring_margin = ring_margin
		return r

	func settle(n := 30) -> void:
		for i in n:
			step([IDLE, IDLE])


## Підсумок прогону.
class Result:
	extends RefCounted
	var ok := false            # кімнату завершено (Sim.completed)
	var status := ""           # статус розв'язувача
	var length := -1
	var steps := 0             # кроків розв'язку (дій)
	var failed_at := -1        # номер кроку, на якому виконання не вдалося (-1 — ні)
	var failed_what := ""
	var notes := PackedStringArray() # розбіжності модель ↔ Sim і подробиці
	var log: Array = []         # журнал вводу (для повтору й золотих тестів)
	var ticks := 0
	var msec := 0


## Розв'язує кімнату моделлю (за замовчуванням консервативною; дозвільна — щоб перевірити в Sim знайдений обхід) і
## проганяє розв'язок у Sim. ring_margin — кожне кільце ще й перевіряється простими спробами гравця (ring_margin_count):
## без запасу по позиції й моменту крок кільця не вдається (так збирають пул, tools/build_graph_pool.gd).
static func play_rows(rows: PackedStringArray, latch: Array = [], limit := 200000,
		mode := PuzzleModel.MODE_CONSERVATIVE, ring_margin := false) -> Result:
	var t0 := Time.get_ticks_msec()
	var lvl := LevelData.parse(rows, latch)
	var m := PuzzleModel.new(lvl, mode, true, 0)
	var s := PuzzleSolver.new(m)
	s.max_states = limit
	s.solve()
	var res := Result.new()
	res.status = s.status
	res.length = s.length
	if s.status != PuzzleSolver.STATUS_SOLVED:
		res.failed_what = "розв'язувач: %s" % s.status
		return res
	var run := Run.new(rows, latch)
	run.ring_margin = ring_margin
	run.settle(5)
	var path := s.path()
	for i in range(1, path.size()):
		var pre: PackedInt32Array = path[i - 1][0]
		var st: PackedInt32Array = path[i][0]
		var a: int = path[i][1]
		res.steps += 1
		var why := _do(run, m, pre, st, a)
		if why != "":
			res.failed_at = i
			res.failed_what = "крок %d %s: %s" % [i, _act_text(m, a), why]
			break
		_compare(run, m, st, i, a, res.notes)
	if res.failed_at < 0:
		var why := _finish(run)
		if why != "":
			res.failed_at = path.size()
			res.failed_what = "вихід: %s" % why
	res.ok = run.w.completed
	res.log = run.log
	res.ticks = run.log.size()
	res.msec = Time.get_ticks_msec() - t0
	return res


## Повтор журналу на карті: чи кімнату завершено (золотий тест без розв'язувача й переборів).
static func replay_completes(rows: PackedStringArray, latch: Array, log: Array) -> bool:
	var w := Sim.new(LevelData.parse(rows, latch))
	for inp: Array in log:
		w.step(inp)
		if w.completed:
			return true
	return w.completed


static func _act_text(m: PuzzleModel, a: int) -> String:
	var d := PuzzleModel.act_dest(a)
	return "%s(%s,obj %d)→(%d,%d)" % [PuzzleModel.A_NAMES[PuzzleModel.act_kind(a)], ["H", "L"][PuzzleModel.act_actor(a)],
			PuzzleModel.act_obj(a), m.cx[d] if d >= 0 else -1, m.cy[d] if d >= 0 else -1]


# === Кроки ===========================================================================

## Виконує один крок розв'язку. "" — вдалося, інакше — чому ні.
static func _do(run: Run, m: PuzzleModel, pre: PackedInt32Array, st: PackedInt32Array, a: int) -> String:
	var kind := PuzzleModel.act_kind(a)
	var actor := PuzzleModel.act_actor(a)
	var d := PuzzleModel.act_dest(a)
	var dest := Vector2i(m.cx[d], m.cy[d]) if d >= 0 else Vector2i(-1, -1)
	match kind:
		PuzzleModel.A_MOVE, PuzzleModel.A_STAR:
			if not walk(run, actor, dest, m, st):
				return "%s не дійшов до (%d,%d), стоїть у %s" % [["важкий", "легкий"][actor], dest.x, dest.y,
						cell_of(run.w.players[actor])]
		PuzzleModel.A_PUSH:
			var ci := PuzzleModel.act_obj(a) - PuzzleModel.OBJ_CRATE
			var want := Vector2i(m.cx[st[PuzzleModel.S_CRATES + ci]], m.cy[st[PuzzleModel.S_CRATES + ci]])
			var why := push(run, ci, dest, want, actor)
			if why != "":
				return why
		PuzzleModel.A_THROW:
			var why := throw_to(run, dest, Vector2i(m.cx[st[Sim.LIGHT]], m.cy[st[Sim.LIGHT]]), m, st)
			if why != "":
				return why
		PuzzleModel.A_PYRAMID:
			var aux := PuzzleModel.act_aux(a)
			var base := Vector2i(m.cx[aux], m.cy[aux]) if aux >= 0 else cell_of(run.w.players[Sim.HEAVY])
			var why := pyramid(run, base, Vector2i(m.cx[st[Sim.LIGHT]], m.cy[st[Sim.LIGHT]]), dest, m, st)
			if why != "":
				return why
		PuzzleModel.A_GRIP:
			if not grip(run, dest):
				return "важкий не взявся за канат у (%d,%d)" % [dest.x, dest.y]
		PuzzleModel.A_RELEASE:
			run.gripping = false
			run.settle(2)
		PuzzleModel.A_BREAK:
			var why := break_shelf(run, m, pre, st, dest)
			if why != "":
				return why
		PuzzleModel.A_RING:
			var why := ring_to(run, m, st, a)
			if why != "":
				return why
		_:
			return "дію %s виконавець ще не вміє" % PuzzleModel.A_NAMES[kind]
	return ""


## Клітинка тіла в моделі: колонка центру й рядок над ногами.
static func cell_of(b: Sim.Body) -> Vector2i:
	return Vector2i(floori((b.x + b.w / 2) / T), floori((b.bottom() - 1.0) / T))


## Герой іде до клітинки: до її центру по x, уперся — підстрибує, у польоті тримає стрибок. Дійшов, якщо стоїть у тій
## самій колонці й рядку. Способи переходу обривів (WALK_MODES) пробуються по черзі на відгалуженнях.
## m і st — модель і стан після кроку: тоді дійти можна й у будь-яку клітинку регіону героя в st (ліфт осів під ним).
static func walk(run: Run, who: int, cell: Vector2i, m: PuzzleModel = null, st := PackedInt32Array(),
		ticks := WALK_TICKS) -> bool:
	var want := Vector2i(m.cx[st[who]], m.cy[st[who]]) if m != null else cell
	# Клітинка на платформі ліфта — окремий стан моделі (вага на платформі важить): тоді лише точно туди
	var pinned := m != null and m.pin_relevant(st, who, st[who])
	var done := func(got: Vector2i) -> bool:
		return got == cell or got == want or (m != null and not pinned and _same_region(m, st, who, got, want))
	if _walk_modes(run, who, cell, ticks, done):
		return true
	# Запасний варіант для 2D-кімнат (GraphGenerator): пряма хода не знає, що до клітинки треба спуститися отвором чи
	# обійти яму. Маршрут по сітці тайлів — і хода від точки до точки
	var pts := route(run.w, who, cell_of(run.w.players[who]), cell)
	if pts.size() < 2:
		return false
	var f := run.fork()
	for i in range(1, pts.size()):
		var wp: Vector2i = pts[i]
		var last := i == pts.size() - 1
		# Проміжна точка: годиться й клітинка над нею — там стоїть той, хто перестрибнув напарника й став йому на голову
		# (модель тіл не зіштовхує, напарник буває в проході); далі хода йде вже з голови
		var exact := func(got: Vector2i) -> bool: return got == wp or got == wp + Vector2i(0, -1)
		if not _walk_modes(f, who, wp, ticks, done if last else exact):
			if debug:
				print("    route %s→%s: застряг на %s, стоїть у %s" % [["H", "L"][who], cell, wp, cell_of(f.w.players[who])])
			return false
	run.w = f.w
	run.log = f.log
	return true


static func _walk_modes(run: Run, who: int, cell: Vector2i, ticks: int, done: Callable) -> bool:
	for mode in WALK_MODES:
		var f := run.fork()
		var ok := _walk_mode(f, who, cell, mode, ticks, done)
		if debug:
			print("    walk %s→%s mode %d: %s" % [["H", "L"][who], cell, mode, cell_of(f.w.players[who])])
		if ok:
			run.w = f.w
			run.log = f.log
			return true
	return false


## Маршрут героя по сітці тайлів (стан дверей і полиць — поточний у Sim): хода, сходинки й стрибки на уступ, стрибки
## через ями, падіння. Повертає точки маршруту від from до to: клітинки, де змінюється рядок, і ціль ([] — маршруту немає).
## Пошук у ширину, сусіди в сталому порядку; Dictionary — лише «бачили» й батьки (без ітерації).
static func route(w: Sim, who: int, from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var lvl := w.level
	var hc := ceili(w.players[who].h / T)
	var up := 3 if who == Sim.LIGHT else 2
	var gap := 3 if who == Sim.LIGHT else 2
	# Ящики — як тверді клітинки (на них можна стати, крізь них — ні)
	var boxes := {}
	for c in w.crates:
		boxes[cell_of(c)] = true
	var solid := func(x: int, y: int) -> bool:
		return lvl.solid_at(x, y) or boxes.has(Vector2i(x, y))
	var free := func(x: int, y0: int, y1: int) -> bool:
		for y in range(y0, y1 + 1):
			if solid.call(x, y):
				return false
		return true
	var stand := func(x: int, y: int) -> bool:
		return free.call(x, y - hc + 1, y) and solid.call(x, y + 1) and y + 1 < lvl.height
	if not stand.call(from.x, from.y) or not stand.call(to.x, to.y):
		return []
	var par := {from: from}
	var queue: Array[Vector2i] = [from]
	var qi := 0
	while qi < queue.size():
		var c: Vector2i = queue[qi]
		qi += 1
		if c == to:
			break
		var nexts: Array[Vector2i] = []
		for dir in [-1, 1]:
			var nx: int = c.x + dir
			if free.call(nx, c.y - hc + 1, c.y):
				if stand.call(nx, c.y):
					nexts.append(Vector2i(nx, c.y))
				else:
					var yy := c.y + 1
					while yy < lvl.height - 1 and free.call(nx, yy, yy) and not stand.call(nx, yy):
						yy += 1
					if stand.call(nx, yy):
						nexts.append(Vector2i(nx, yy))
				for d in range(2, gap + 1):
					var tx: int = c.x + dir * d
					var clear := true
					for k in range(1, d):
						if not free.call(c.x + dir * k, c.y - hc, c.y):
							clear = false
					if clear and stand.call(tx, c.y):
						nexts.append(Vector2i(tx, c.y))
			for k in range(1, up + 1):
				if free.call(c.x, c.y - k - hc + 1, c.y) and stand.call(nx, c.y - k):
					nexts.append(Vector2i(nx, c.y - k))
		for n in nexts:
			if not par.has(n):
				par[n] = c
				queue.append(n)
	if not par.has(to):
		return []
	var cells: Array[Vector2i] = [to]
	while cells[0] != from:
		cells.push_front(par[cells[0]])
	var out: Array[Vector2i] = [from]
	for i in range(1, cells.size()):
		var prev: Vector2i = cells[i - 1]
		var cur: Vector2i = cells[i]
		var nxt: Vector2i = cells[i + 1] if i + 1 < cells.size() else cur
		if i == cells.size() - 1 or cur.y != prev.y or nxt.y != cur.y or absi(nxt.x - cur.x) > 1:
			if out[-1] != cur:
				out.append(cur)
	return out


## Способи переходу обриву, коли ціль не нижча: 0 — стрибок з розбігу біля краю; 1 — не стрибати (зійти вниз, напр.,
## на голову напарника); 2 — зупинитися на останньому тайлі й стрибнути з місця (на платформу ліфта, що піднялась над
## вузьким уступом); 3 — стрибок з розбігу раніше, за тайл до краю (через яму завширшки 2).
const WALK_MODES: Array[int] = [0, 1, 2, 3]


static func _walk_mode(run: Run, who: int, cell: Vector2i, mode: int, ticks: int, done: Callable) -> bool:
	var p := run.w.players[who]
	var cx := (cell.x + 0.5) * T
	var still := 0
	var hopped_at := Vector2i(-1, -1)
	for i in ticks:
		var dx := cx - (p.x + p.w / 2)
		if absf(dx) < 1.5 and p.on_ground and absf(p.vx) < 1.0:
			if done.call(cell_of(p)) and _lifts_still(run.w):
				return true
			# Над клітинкою чи під нею: стрибок на місці (ціль на уступі) або чекаємо (ліфт везе)
			still += 1
			if still > 90 and cell_of(p).y > cell.y:
				hop(run, who, 0.0)
				still = 0
			elif still > 240:
				return false
		var mv := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
		# Перші кроки герой ще розганяється (moved_x ≈ 0): це не «застряг», інакше стрибок з місця на старті ходи падає в
		# отвір у підлозі за 2 клітинки (графові кімнати, GraphGenerator)
		var stuck := i > 3 and absf(p.moved_x) < 0.05 and absf(dx) > 4.0
		# Попереду обрив, а ціль не нижче: стрибаємо (на платформу ліфта, що піднялась, чи через яму), а не падаємо
		var edge := false
		if mode != 1 and p.on_ground and absf(dx) > 8.0 and cell.y <= cell_of(p).y:
			edge = not _ground_ahead(run.w, p, signf(mv), 20.0 if mode == 3 else 8.0)
		if edge and mode == 2 and hopped_at != cell_of(p):
			hopped_at = cell_of(p)
			_walk_x(run, who, (cell_of(p).x + 0.5) * T, 120)
			hop(run, who, signf(mv))
			continue
		var inp: Array = [IDLE, IDLE]
		var over := _partner_ahead(run, who, mv) or _crate_ahead(run.w, p, mv)
		inp[who] = {"move_x": mv, "jump": (p.on_ground and (stuck or edge or over)) or (not p.on_ground and p.vy < 0.0)}
		run.step(inp)
	return p.on_ground and done.call(cell_of(p))


## Ящик просто попереду на тій самій висоті: рух — не поштовх (модель штовхає лише окремою дією), тож перестрибуємо.
static func _crate_ahead(w: Sim, p: Sim.Body, mv: float) -> bool:
	if absf(mv) < 0.3:
		return false
	for c in w.crates:
		var gap := (c.x + c.w / 2 - (p.x + p.w / 2)) * signf(mv) - (p.w + c.w) / 2
		if gap > -2.0 and gap < 3.0 and absf(c.bottom() - p.bottom()) < 4.0:
			return true
	return false


## Усі ліфти стоять (герой дійшов, коли платформа під ним осіла).
static func _lifts_still(w: Sim) -> bool:
	return not w.lift_move.any(func(v: int) -> bool: return v != 0)


## Чи є опора (тайл, платформа ліфта чи ящик) під тілом, зсунутим на ahead одиниць у бік dir.
static func _ground_ahead(w: Sim, p: Sim.Body, dir: float, ahead: float) -> bool:
	if dir == 0.0:
		return true
	var x := p.x + dir * ahead
	var y := p.bottom() + 0.5
	if w._box_hits_tile(x, y, p.w, 2.0) or w._box_hits_lift(x, y, p.w, 2.0):
		return true
	for c in w.crates:
		if x < c.x + c.w and x + p.w > c.x and absf(c.y - p.bottom()) < 2.0:
			return true
	return false


## Напарник стоїть просто попереду на тій самій висоті: модель тіл не зіштовхує, тож у Sim його перестрибуємо (інакше
## штовхнули б, напр., з зони T).
static func _partner_ahead(run: Run, who: int, mv: float) -> bool:
	if absf(mv) < 0.3:
		return false
	var p := run.w.players[who]
	var q := run.w.players[1 - who]
	var gap := (q.x + q.w / 2 - (p.x + p.w / 2)) * signf(mv) - (p.w + q.w) / 2
	return gap > -2.0 and gap < 6.0 and absf(q.bottom() - p.bottom()) < 4.0 and p.standing_on != q.id


## Стрибок з місця з рухом dir; тримає стрибок, поки летить угору.
static func hop(run: Run, who: int, dir: float, ticks := 90) -> void:
	var p := run.w.players[who]
	var left := false
	for i in ticks:
		var inp: Array = [IDLE, IDLE]
		inp[who] = {"move_x": dir, "jump": p.on_ground and not left or (not p.on_ground and p.vy < 0.0)}
		run.step(inp)
		if not p.on_ground:
			left = true
		elif left:
			break


## Герой who штовхає ящик ci, поки той не стане в колонці dest (want — клітинка ящика після кроку в моделі: туди він
## може ще й упасти). Легкий штовхає повільно (Sim.CRATE_PUSH_SHARE_LIGHT), тож і кроків йому більше.
static func push(run: Run, ci: int, dest: Vector2i, want: Vector2i, who := Sim.HEAVY) -> String:
	var w := run.w
	var h := w.players[who]
	var c := w.crates[ci]
	var tx := (dest.x + 0.5) * T
	var ccx := c.x + c.w / 2
	if absf(tx - ccx) < 1.0:
		return ""
	var dir := 1.0 if tx > ccx else -1.0
	var hcx := h.x + h.w / 2
	if signf(hcx - ccx) == dir:
		# Той, хто штовхає, з того боку, куди штовхати. Спершу — ходою з переборами обривів на клітинку з другого боку (за
		# ящиком може бути отвір у підлозі, куди його й штовхають: GraphGenerator), на відгалуженні; не вийшло — перестрибує
		# ящик з місця, як раніше
		var f := run.fork()
		var behind := cell_of(c) - Vector2i(int(dir), 0)
		if walk(f, who, behind) and signf(f.w.players[who].x + h.w / 2 - (f.w.crates[ci].x + c.w / 2)) != dir:
			run.w = f.w
			run.log = f.log
			return push(run, ci, dest, want, who)
		_walk_x(run, who, ccx + dir * (c.w / 2 + h.w / 2 + 8.0))
		for k in 3:
			hop(run, who, -dir)
			hcx = h.x + h.w / 2
			if signf(hcx - (c.x + c.w / 2)) != dir:
				break
		if signf(hcx - (c.x + c.w / 2)) == dir:
			return "%s не перестрибнув ящик %d" % [["важкий", "легкий"][who], ci]
	# Підхід — ходою з переборами обривів (до клітинки поруч із ящиком), далі точно впритул
	walk(run, who, cell_of(c) - Vector2i(int(dir), 0))
	w = run.w
	h = w.players[who]
	c = w.crates[ci]
	var side := c.x + c.w / 2 - dir * (c.w / 2 + h.w / 2 + 0.5)
	_walk_x(run, who, side)
	var y0 := c.y
	var stall := 0
	var limit := WALK_TICKS if who == Sim.HEAVY else WALK_TICKS * 4
	for i in limit:
		ccx = c.x + c.w / 2
		var left := (tx - ccx) * dir
		# Ящик має впасти (модель чекає його нижче): дотискаємо, доки не впаде — у Sim він падає, лише цілком зійшовши з опори
		if (left < 0.7 and want.y <= dest.y) or c.y > y0 + 4.0 or left < -12.0:
			break
		var before := c.x
		var inp: Array = [{"move_x": dir}, _clear_path(run, ci, dir)] if who == Sim.HEAVY else [IDLE, {"move_x": dir}]
		run.step(inp)
		if absf(c.x - before) < 0.01:
			stall += 1
			if stall > 60:
				break
		else:
			stall = 0
	run.settle(60)
	var got := cell_of(c)
	if got != want:
		return "ящик %d став у %s, а модель чекає %s" % [ci, got, want]
	return ""


## Ввід легкого, поки важкий штовхає ящик ci у бік dir: стоїть на шляху ящика (модель тіла героїв і ящиків одне через
## одне не штовхає) — застрибує на ящик і їде на ньому; уже на ящику чи не на шляху — стоїть.
static func _clear_path(run: Run, ci: int, dir: float) -> Dictionary:
	var c := run.w.crates[ci]
	var l := run.w.players[Sim.LIGHT]
	if l.on_crate == ci:
		return {}
	var gap := (l.x + l.w / 2 - (c.x + c.w / 2)) * dir - (c.w + l.w) / 2
	var level := absf(l.bottom() - c.bottom()) < 4.0
	if l.on_ground and level and gap > -2.0 and gap < 10.0:
		return {"move_x": -dir * 0.5, "jump": true}
	if not l.on_ground:
		var dx := c.x + c.w / 2 - (l.x + l.w / 2)
		return {"move_x": clampf(dx / 4.0, -1.0, 1.0), "jump": l.vy < 0.0}
	return {}


## Іде до x (одиниці Sim) без вимоги рядка: для підходу до ящика й зони кидка.
static func _walk_x(run: Run, who: int, x: float, ticks := WALK_TICKS) -> bool:
	var p := run.w.players[who]
	for i in ticks:
		var dx := x - (p.x + p.w / 2)
		if absf(dx) < 0.6 and p.on_ground and absf(p.vx) < 1.0:
			return true
		var mv := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.2 else 0.0
		# Перші кроки герой ще розганяється (moved_x ≈ 0): це не «застряг», інакше стрибок з місця на старті ходи падає в
		# отвір у підлозі за 2 клітинки (графові кімнати, GraphGenerator)
		var stuck := i > 3 and absf(p.moved_x) < 0.05 and absf(dx) > 4.0
		var inp: Array = [IDLE, IDLE]
		inp[who] = {"move_x": mv, "jump": (p.on_ground and (stuck or _partner_ahead(run, who, mv)))
				or (not p.on_ground and p.vy < 0.0)}
		run.step(inp)
	return false


## Хват: важкий іде в клітинку зони T і тримає X до кроку release.
static func grip(run: Run, cell: Vector2i) -> bool:
	if not walk(run, Sim.HEAVY, cell):
		return false
	run.step([HOLD, IDLE])
	run.gripping = true
	return run.w.rope_taut.has(true)


## Кидок: важкий стає в зону кидка ближче до напарника, легкий перед ним (з боку цілі), приціл перебором кутів, легкий у
## польоті кермує до цілі. Ціль — клітинка dest (land — клітинка легкого в моделі після кидка, той самий регіон).
static func throw_to(run: Run, dest: Vector2i, land: Vector2i, m: PuzzleModel, st: PackedInt32Array) -> String:
	var w := run.w
	var h := w.players[Sim.HEAVY]
	var l := w.players[Sim.LIGHT]
	# Зона кидка — біля клітинки важкого в моделі після кроку (туди він іде кидати), а не біля того, де стоїть зараз: у
	# графових кімнатах зон кілька, і до потрібної важкий іноді доходить лише ліфтом, поки легкий на противазі
	var hc := Vector2i(m.cx[st[Sim.HEAVY]], m.cy[st[Sim.HEAVY]]) if st[Sim.HEAVY] >= 0 else cell_of(h)
	var zone := _throw_zone_near(w, hc)
	if zone.x < 0:
		return "немає зони кидка"
	var dir := 1.0 if dest.x > zone.x else -1.0
	# Важкий у клітинці зони, найдальшій від цілі: легкому лишається місце перед ним
	var zx := zone.x
	while w.level.zone_at(zx - int(dir), zone.y) == LevelData.ZONE_THROW:
		zx -= int(dir)
	if not walk(run, Sim.HEAVY, Vector2i(zx, zone.y)) or not _walk_x(run, Sim.HEAVY, (zx + 0.5) * T):
		return "важкий не дійшов до зони кидка"
	# Легкий спершу ходою (з переборами обривів) до клітинки перед важким, далі точно перед ним
	walk(run, Sim.LIGHT, Vector2i(zx + int(dir), zone.y))
	w = run.w
	h = w.players[Sim.HEAVY]
	l = w.players[Sim.LIGHT]
	var target := (zx + 0.5) * T + dir * (h.w / 2 + l.w / 2 + 2.0)
	for i in 600:
		var lc := l.x + l.w / 2
		if absf(lc - target) < 1.5 and l.on_ground and l.standing_on == -1:
			break
		var dx := target - lc
		var stuck := absf(l.moved_x) < 0.05 and absf(dx) > 4.0
		var mv := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
		run.step([IDLE, {"move_x": mv, "jump": (l.on_ground and (stuck or _partner_ahead(run, Sim.LIGHT, mv)))
				or (not l.on_ground and l.vy < 0.0)}])
	run.settle(5)
	# Обличчям до цілі: крок руху в той бік (важкий ледь зсувається)
	if h.facing != int(dir):
		run.step([{"move_x": dir * 0.2}, IDLE])
		run.settle(3)
	if not w.can_throw(h):
		return "важкий не може схопити легкого (зона %s, важкий %s, легкий %s)" % [Vector2i(zx, zone.y), cell_of(h),
				cell_of(l)]
	var tried := PackedStringArray()
	for steer in [0, 1, 2]:
		for ang: float in THROW_ANGLES:
			var f := run.fork()
			_throw_once(f, ang, dir, dest, steer)
			var got := cell_of(f.w.players[Sim.LIGHT])
			# Долетів туди, звідки ходою дійде до клітинки моделі (напр., на вежу, а не під неї)
			if f.w.players[Sim.LIGHT].on_ground and _reaches(m, st, Sim.LIGHT, got, land):
				run.w = f.w
				run.log = f.log
				if got != land and not walk(run, Sim.LIGHT, land, m, st):
					return "після кидка легкий не дійшов з %s до %s" % [got, land]
				return ""
			tried.append("%d°/%d→%s" % [ang, steer, got])
	return "жоден кут кидка не доніс легкого до (%d,%d): %s" % [dest.x, dest.y, ", ".join(tried)]


## steer: 0 — кермує до цілі весь політ; 1 — лише на спуску чи вище за ціль; 2 — лише на спуску.
static func _throw_once(run: Run, ang: float, dir: float, dest: Vector2i, steer: int) -> void:
	var l := run.w.players[Sim.LIGHT]
	var aim := Vector2(cos(deg_to_rad(ang)) * dir, -sin(deg_to_rad(ang)))
	run.step([HOLD, IDLE])
	for i in 6:
		run.step([{"action": true, "move_x": aim.x, "move_y": aim.y}, IDLE])
	run.step([IDLE, IDLE])
	var tx := (dest.x + 0.5) * T
	var bottom := (dest.y + 1) * T
	for i in 300:
		var dx := tx - (l.x + l.w / 2)
		var go := steer == 0 or l.vy >= 0.0 or (steer == 1 and l.bottom() < bottom)
		run.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if go else 0.0, "jump": true}])
		if l.on_ground and i > 5:
			break
	run.settle(10)


## Піраміда: важкий стає в клітинку base, легкий вилазить йому на голову і стрибає до dest (land — клітинка легкого в
## моделі після кроку). Як вилізти й як кермувати — перебором на відгалуженнях.
static func pyramid(run: Run, base: Vector2i, land: Vector2i, dest: Vector2i, m: PuzzleModel,
		st: PackedInt32Array) -> String:
	if not walk(run, Sim.HEAVY, base):
		return "важкий не дійшов до опори піраміди %s" % base
	var dir := 1.0 if dest.x >= base.x else -1.0
	# Легкий — на клітинку позаду важкого (з боку, протилежного цілі) і стрибком на голову
	var mounted: Run = null
	for side in [-dir, dir]:
		var f := run.fork()
		walk(f, Sim.LIGHT, base + Vector2i(int(side), 0))
		_onto_head(f)
		if f.w.players[Sim.LIGHT].standing_on == Sim.HEAVY:
			mounted = f
			break
	if mounted == null:
		return "легкий не виліз на голову важкому в %s" % base
	var tried := PackedStringArray()
	for steer in [0, 1, 2]:
		var f := mounted.fork()
		_jump_to(f, Sim.LIGHT, dest, steer)
		var got := cell_of(f.w.players[Sim.LIGHT])
		if f.w.players[Sim.LIGHT].on_ground and _reaches(m, st, Sim.LIGHT, got, land):
			run.w = f.w
			run.log = f.log
			if got != land and not walk(run, Sim.LIGHT, land, m, st):
				return "після піраміди легкий не дійшов з %s до %s" % [got, land]
			return ""
		tried.append("%d→%s" % [steer, got])
	return "піраміда не донесла легкого до %s: %s" % [land, ", ".join(tried)]


## Легкий поруч із важким стрибає йому на голову (кермує до центру важкого).
static func _onto_head(run: Run) -> void:
	var h := run.w.players[Sim.HEAVY]
	var l := run.w.players[Sim.LIGHT]
	var left := false
	for i in 120:
		var dx := h.x + h.w / 2 - (l.x + l.w / 2)
		run.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0), "jump": not left or l.vy < 0.0}])
		if not l.on_ground:
			left = true
		elif left:
			break
	run.settle(10)


## Стрибок героя з місця (з голови напарника) до клітинки dest; steer — як у _throw_once.
static func _jump_to(run: Run, who: int, dest: Vector2i, steer: int) -> void:
	var p := run.w.players[who]
	var tx := (dest.x + 0.5) * T
	var bottom := (dest.y + 1) * T
	var left := false
	for i in 300:
		var dx := tx - (p.x + p.w / 2)
		var go := steer == 0 or p.vy >= 0.0 or (steer == 1 and p.bottom() < bottom)
		var inp: Array = [IDLE, IDLE]
		inp[who] = {"move_x": clampf(dx / 4.0, -1.0, 1.0) if go else 0.0, "jump": not left or p.vy < 0.0}
		run.step(inp)
		if not p.on_ground:
			left = true
		elif left and i > 5:
			break
	run.settle(10)


static func _throw_zone_near(w: Sim, from: Vector2i) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := 1 << 30
	for y in w.level.height:
		for x in w.level.width:
			if w.level.zone_at(x, y) == LevelData.ZONE_THROW:
				var dd := absi(x - from.x) + 4 * absi(y - from.y)
				if dd < bd:
					bd = dd
					best = Vector2i(x, y)
	return best


## Злам полиці: важкий іде на полицю (dest), провалюється; якщо в моделі цей крок підкидає легкого дошкою, легкий у
## польоті кермує до своєї клітинки після кроку (кермування — перебором).
static func break_shelf(run: Run, m: PuzzleModel, pre: PackedInt32Array, st: PackedInt32Array,
		dest: Vector2i) -> String:
	var launched := st[Sim.LIGHT] != pre[Sim.LIGHT]
	var land := Vector2i(m.cx[st[Sim.LIGHT]], m.cy[st[Sim.LIGHT]])
	var hland := Vector2i(m.cx[st[Sim.HEAVY]], m.cy[st[Sim.HEAVY]])
	var tried := PackedStringArray()
	for steer in [0, 1, 2]:
		var f := run.fork()
		_break_once(f, dest, land, steer if launched else -1)
		var lgot := cell_of(f.w.players[Sim.LIGHT])
		var hgot := cell_of(f.w.players[Sim.HEAVY])
		var ok_l := not launched or _reaches(m, st, Sim.LIGHT, lgot, land)
		var ok_h := _reaches(m, st, Sim.HEAVY, hgot, hland)
		if f.w.fragile_broken.has(true) and ok_l and ok_h:
			run.w = f.w
			run.log = f.log
			# Підкинутий легкий міг сісти вище (на уступ), звідки ходою дійде до клітинки моделі: доходимо
			if launched and lgot != land and not walk(run, Sim.LIGHT, land, m, st):
				return "після підкидання легкий не дійшов з %s до %s" % [lgot, land]
			return ""
		tried.append("кермування %d: легкий %s, важкий %s, полиця %s" % [steer, lgot, hgot,
				"зламана" if f.w.fragile_broken.has(true) else "ціла"])
		if not launched:
			break
	return "злам полиці не дав стану моделі (легкий → %s, важкий → %s): %s" % [land, hland, "; ".join(tried)]


## steer: -1 — легкий стоїть; 0 — кермує до цілі весь політ; 1 — лише на спуску чи вище за ціль; 2 — лише на спуску.
static func _break_once(run: Run, dest: Vector2i, land: Vector2i, steer: int) -> void:
	var w := run.w
	var h := w.players[Sim.HEAVY]
	var l := w.players[Sim.LIGHT]
	var hx := (dest.x + 0.5) * T
	var tx := (land.x + 0.5) * T
	var bottom := (land.y + 1) * T
	var flying := false
	var broke_at := -1
	for i in WALK_TICKS:
		var hin := {}
		# Важкий іде на полицю, доки не провалиться (полиця може зламатися, поки він ще стоїть краєм на твердому)
		if broke_at < 0 or h.on_ground and h.bottom() <= (dest.y + 1) * T + 0.5:
			var dx := hx - (h.x + h.w / 2)
			var stuck := absf(h.moved_x) < 0.05 and absf(dx) > 4.0
			hin = {"move_x": clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0,
					"jump": (h.on_ground and stuck) or (not h.on_ground and h.vy < 0.0)}
		if broke_at < 0 and w.fragile_broken.has(true):
			broke_at = i
		var lin := {}
		if steer >= 0:
			if not flying and not l.on_ground and l.vy < 0.0:
				flying = true
			if flying:
				var dx := tx - (l.x + l.w / 2)
				var go := steer == 0 or l.vy >= 0.0 or (steer == 1 and l.bottom() < bottom)
				lin = {"move_x": clampf(dx / 4.0, -1.0, 1.0) if go else 0.0, "jump": true}
		run.step([hin, lin])
		if broke_at >= 0 and i > broke_at + 30 and h.on_ground and (steer < 0 or (flying and l.on_ground)):
			break
	run.settle(20)


## Кільце: легкий іде до клітинки, з якої модель б'є батогом (aux), стрибає й у стрибку цілиться батогом у кільце (тримає Y
## з нахилом стіка до кільця довше за швидкий удар), відпускає — летить під кільце й падає з кермуванням до своєї клітинки
## після кроку. Коли почати цілитися в стрибку (і чи стрибати взагалі) і як кермувати — перебором на відгалуженнях.
static func ring_to(run: Run, m: PuzzleModel, st: PackedInt32Array, a: int) -> String:
	var aux := PuzzleModel.act_aux(a)
	var land := Vector2i(m.cx[st[Sim.LIGHT]], m.cy[st[Sim.LIGHT]])
	var from := Vector2i(m.cx[aux], m.cy[aux]) if aux >= 0 else cell_of(run.w.players[Sim.LIGHT])
	if not walk(run, Sim.LIGHT, from):
		return "легкий не дійшов до точки батога %s, стоїть у %s" % [from, cell_of(run.w.players[Sim.LIGHT])]
	var ring := -1
	var bd := 1 << 30
	for i in run.w.level.rings.size():
		var rc: Vector2i = run.w.level.rings[i]
		var dd := absi(rc.x - from.x) + absi(rc.y - from.y)
		if dd < bd:
			bd = dd
			ring = i
	if ring < 0:
		return "у кімнаті немає кільця"
	if run.ring_margin:
		var mg := ring_margin_count(run, ring, land, m, st)
		if mg.x < RING_MARGIN_MIN:
			return "кільце без запасу: найкраща позиція біля %s дала %d/%d простих спроб (треба %d)" % [from, mg.x, mg.y,
					RING_MARGIN_MIN]
	var tried := PackedStringArray()
	for start in RING_AIM_STARTS:
		for steer in [0, 1, 2]:
			var f := run.fork()
			var hit := _ring_once(f, ring, land, start, steer)
			var got := cell_of(f.w.players[Sim.LIGHT])
			# Став на самий край полиці (центр тіла ще над сусідньою клітинкою) — теж годиться: далі ходою
			var edge := got.y == land.y and absi(got.x - land.x) <= 1
			if hit and f.w.players[Sim.LIGHT].on_ground and (edge or _reaches(m, st, Sim.LIGHT, got, land)):
				run.w = f.w
				run.log = f.log
				if got != land and not walk(run, Sim.LIGHT, land, m, st):
					return "після кільця легкий не дійшов з %s до %s" % [got, land]
				return ""
			tried.append("%d/%d→%s%s" % [start, steer, got, "" if hit else " (промах)"])
	return "кільце не донесло легкого до %s: %s" % [land, ", ".join(tried)]


## Коли (крок стрибка) легкий починає цілитися батогом: -1 — стоячи, без стрибка.
## Пізній приціл першим: раніший удар тягне легкого під полицю, і він б'ється в її низ.
const RING_AIM_STARTS: Array[int] = [12, 15, 9, 18, 6, 3, 0, -1]


## Один спроба кільця: стрибок (start ≥ 0 — з якого кроку стрибка тримати Y), приціл до кільця WHIP_TAP_STEPS + 2 кроків,
## удар, політ під кільце, падіння з кермуванням (steer — як у _throw_once). true — батіг влучив у кільце.
static func _ring_once(run: Run, ring: int, land: Vector2i, start: int, steer: int) -> bool:
	var w := run.w
	var l := w.players[Sim.LIGHT]
	var hold := Sim.WHIP_TAP_STEPS + 2
	var aimed := 0
	var t := 0
	var hit := false
	while t < 120 and aimed <= hold:
		var inp := {}
		if start >= 0:
			inp["jump"] = t == 0 or (not l.on_ground and l.vy < 0.0)
		if (start < 0 and t >= 0) or (start >= 0 and t >= start):
			var rc := w.ring_center(ring)
			var d := (rc - Vector2(l.x + l.w / 2, l.y + l.h / 2)).normalized()
			# Останній крок — відпустити Y (удар)
			if aimed < hold:
				inp["ability"] = true
				inp["move_x"] = d.x
				inp["move_y"] = d.y
			aimed += 1
		run.step([IDLE, inp])
		t += 1
		if l.ring_pull >= 0:
			hit = true
	var tx := (land.x + 0.5) * T
	var bottom := (land.y + 1) * T
	for i in 240:
		if l.ring_pull >= 0:
			hit = true
		var dx := tx - (l.x + l.w / 2)
		var go := not l.pulled() and (steer == 0 or l.vy >= 0.0 or (steer == 1 and l.bottom() < bottom))
		run.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if go else 0.0}])
		if l.on_ground and i > 5 and not l.pulled():
			break
	run.settle(10)
	return hit


## Запас кільця: прості спроби гравця з геймпадом. Великий палець один на A і Y: стрибок (тримає A k кроків, 0 — без
## стрибка), відпускає A, наступного кроку тисне Y і веде стік за кільцем, тримає h кроків, відпускає (удар), далі кермує до
## своєї клітинки. Позиції — зсуви від центру клітинки. Кільце з запасом — є клітинка поруч із точкою батога, де вдалася
## щонайменше RING_MARGIN_MIN спроб із сітки.
const RING_MARGIN_JUMP: Array[int] = [0, 12, 16, 20]
const RING_MARGIN_HOLD: Array[int] = [12, 15]
const RING_MARGIN_DX: Array[float] = [-5.0, 0.0, 5.0]
## Скільки клітинок убік від точки батога моделі пробуємо як позицію гравця.
const RING_MARGIN_CELLS := 2
## Скільки спроб із сітки (4 × 2 × 3 = 24) має вдатися з однієї клітинки: половина.
const RING_MARGIN_MIN := 12


## Найкраща клітинка біля легкого (він уже в точці батога): Vector2i(вдалих спроб, усього спроб у сітці).
static func ring_margin_count(run: Run, ring: int, land: Vector2i, m: PuzzleModel, st: PackedInt32Array) -> Vector2i:
	var base := cell_of(run.w.players[Sim.LIGHT])
	var total := RING_MARGIN_JUMP.size() * RING_MARGIN_HOLD.size() * RING_MARGIN_DX.size()
	var best := 0
	for d in range(0, RING_MARGIN_CELLS * 2 + 1):
		var dc := (d + 1) / 2 * (1 if d % 2 == 1 else -1) # 0, +1, −1, +2, −2
		var cell := base + Vector2i(dc, 0)
		var at := run.fork()
		if dc != 0 and not walk(at, Sim.LIGHT, cell, null, PackedInt32Array(), 300):
			continue
		var ok := 0
		for k in RING_MARGIN_JUMP:
			for h in RING_MARGIN_HOLD:
				for dx in RING_MARGIN_DX:
					var f := at.fork()
					if _ring_simple(f, ring, land, (cell.x + 0.5) * T + dx, k, h) and _ring_landed(f, m, st, land):
						ok += 1
		best = maxi(best, ok)
		if best >= RING_MARGIN_MIN:
			break
	return Vector2i(best, total)


## Одна проста спроба (див. RING_MARGIN_JUMP): підійти центром до x, стрибок k кроків, Y h кроків, кермування. true — влучив.
static func _ring_simple(run: Run, ring: int, land: Vector2i, x: float, k: int, h: int) -> bool:
	var w := run.w
	var l := w.players[Sim.LIGHT]
	for i in 60:
		var dx := x - (l.x + l.w / 2)
		if absf(dx) <= 0.5 and absf(l.vx) < 1.0 and l.on_ground:
			break
		run.step([IDLE, {"move_x": clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.5 else 0.0}])
	run.settle(5)
	var hit := false
	var y_at := k + 1 if k > 0 else 0
	for t in y_at + h + 1:
		var inp := {}
		if t < k:
			inp["jump"] = true
		if t >= y_at and t < y_at + h:
			# Гравець веде стік за кільцем (бачить пунктир прицілу)
			var dir := (w.ring_center(ring) - Vector2(l.x + l.w / 2, l.y + l.h / 2)).normalized()
			inp["ability"] = true
			inp["move_x"] = dir.x
			inp["move_y"] = dir.y
		run.step([IDLE, inp])
		if l.ring_pull >= 0:
			hit = true
	var tx := (land.x + 0.5) * T
	for i in 240:
		if l.ring_pull >= 0:
			hit = true
		var dx := tx - (l.x + l.w / 2)
		run.step([IDLE, {"move_x": clampf(dx / 4.0, -1.0, 1.0) if not l.pulled() else 0.0}])
		if l.on_ground and i > 5 and not l.pulled():
			break
	run.settle(10)
	return hit


## Після кільця легкий стоїть там, куди вела дія (або на краю тієї самої полиці, або звідти дійде моделлю).
static func _ring_landed(run: Run, m: PuzzleModel, st: PackedInt32Array, land: Vector2i) -> bool:
	var l := run.w.players[Sim.LIGHT]
	var got := cell_of(l)
	return l.on_ground and ((got.y == land.y and absi(got.x - land.x) <= 1) or _reaches(m, st, Sim.LIGHT, got, land))


## Чи клітинка got того самого регіону, що й want, для героя body у стані моделі st (досяжні одна з одної).
static func _same_region(m: PuzzleModel, st: PackedInt32Array, body: int, got: Vector2i, want: Vector2i) -> bool:
	return _reaches(m, st, body, got, want) and _reaches(m, st, body, want, got)


## Чи герой body з клітинки from дійде в моделі до клітинки to (світ — стан st).
static func _reaches(m: PuzzleModel, st: PackedInt32Array, body: int, from: Vector2i, to: Vector2i) -> bool:
	if from == to:
		return true
	if from.x < 0 or from.y < 0 or from.x >= m.W or from.y >= m.H:
		return false
	var s2 := st.duplicate()
	s2[body] = from.y * m.W + from.x
	return m.reach_of(s2, body).vis[to.y * m.W + to.x] == 1


# === Звірка й вихід ===================================================================

## Звіряє Sim з моделлю після кроку i: ящики в тих самих клітинках, герої — досяжні з клітинок стану.
static func _compare(run: Run, m: PuzzleModel, st: PackedInt32Array, i: int, a: int, notes: PackedStringArray) -> void:
	for ci in m.n_crates:
		var want := Vector2i(m.cx[st[PuzzleModel.S_CRATES + ci]], m.cy[st[PuzzleModel.S_CRATES + ci]])
		var got := cell_of(run.w.crates[ci])
		if got != want:
			notes.append("після кроку %d %s: ящик %d у Sim %s, у моделі %s" % [i, _act_text(m, a), ci, got, want])
	for b in 2:
		var want := Vector2i(m.cx[st[b]], m.cy[st[b]])
		var got := cell_of(run.w.players[b])
		if not _reaches(m, st, b, got, want):
			notes.append("після кроку %d %s: %s у Sim %s, у моделі регіон %s" % [i, _act_text(m, a),
					["важкий", "легкий"][b], got, want])


## Обидва в вихід: по черзі, поки кімнату не завершено.
static func _finish(run: Run) -> String:
	var w := run.w
	run.gripping = false
	var exits := w.level.exit_cells
	if exits.is_empty():
		return "немає виходу"
	var ex: Vector2i = exits[0]
	for c: Vector2i in exits:
		if c.x > ex.x or (c.x == ex.x and c.y > ex.y):
			ex = c
	var ex2 := Vector2i(ex.x - 1, ex.y)
	for k in 3:
		for who in [Sim.HEAVY, Sim.LIGHT]:
			walk(run, who, ex if who == Sim.HEAVY else ex2)
			run.settle(10)
			if run.w.completed:
				return ""
	return "обоє не дійшли до виходу (важкий %s, легкий %s, вихід %s)" % [cell_of(run.w.players[0]),
			cell_of(run.w.players[1]), ex]


# === Розкладка атомів і цілі перебору обходів ==================================================

## Розкладка кімнати пулу за записом (атоми, майданчик, зірка): [{kind, params, x0, y0, atom, star}] — де в карті лежить кожен
## атом (ліва колонка й зсув рядків атома в карті). Відновлюється так само, як композитор складає карту
## (RoomGenerator._compose), і звіряється з рядками запису; не збіглося — порожньо.
static func layout(entry: Dictionary) -> Array:
	var rows := PackedStringArray(entry.rows)
	for start_crates in [0, 1]:
		var parts: Array = [GenAtoms.start_pad(start_crates)]
		var out: Array = []
		for a: Dictionary in entry.atoms:
			if bool(a.get("depot_before", false)):
				parts.append(RoomGenerator._depot(1))
			var at := GenAtoms.make(String(a.kind), null, a.params)
			var r := GenAtoms.with_star(at) if bool(a.get("star", false)) else at.rows.duplicate()
			if int(a.get("letter", -1)) >= 0:
				r = GenAtoms.relabel(r, int(a.letter))
			var b := GenAtoms.Atom.new()
			b.kind = at.kind
			b.rows = r
			b.in_y = at.in_y
			b.out_y = at.out_y
			parts.append(b)
			out.append({"kind": at.kind, "params": at.params, "atom": at, "part": parts.size() - 1,
					"star": bool(a.get("star", false))})
		var star_atom: bool = (entry.atoms as Array).any(func(a: Dictionary) -> bool: return bool(a.get("star", false)))
		parts.append(GenAtoms.exit_pad(not star_atom))
		if GenAtoms.join(parts) != rows:
			continue
		# Зсуви як у GenAtoms.join: по x — ширини частин і шви, по y — вирівнювання портів
		var offs := PackedInt32Array()
		var off := 0
		var lo := 0
		for i in parts.size():
			if i > 0:
				off += int(parts[i - 1].out_y) - int(parts[i].in_y)
			offs.append(off)
			lo = mini(lo, off)
		var xs := PackedInt32Array()
		var x := 0
		for i in parts.size():
			if i > 0:
				x += 1
			xs.append(x)
			x += (parts[i].rows as PackedStringArray)[0].length()
		for o: Dictionary in out:
			o.x0 = xs[int(o.part)]
			o.y0 = offs[int(o.part)] - lo
		return out
	return []


## Цілі перебору обходів у Sim для кімнати пулу (generator-p5.md, ітерація 4): місця, куди герой має потрапляти лише
## задуманою дією атома. [{who: "light"|"heavy", what, ban, cell (легкий: торкнутися) | top_y і x_min (важкий: стати)}];
## ban — ключові дії атома (BAN_*), без яких ціль має бути недосяжна.
## Кидок — верх вежі (лише кидком); ліфт для легкого — верх вежі (лише ліфтом); ліфт для важкого — верх вежі для важкого;
## полиця — уступ (лише підкиданням); канат — дальній край (лише натягнутим канатом, зокрема ривок і удар пузом через
## прірву) і камера за дверима на дні прірви («по низу», шляхом важкого); зірка — лише задуманою дією свого атома.
static func bypass_targets(entry: Dictionary) -> Array:
	var out: Array = []
	var lvl := LevelData.parse(PackedStringArray(entry.rows), entry.get("latch", []))
	for o: Dictionary in layout(entry):
		var at: GenAtoms.Atom = o.atom
		var x0: int = o.x0
		var y0: int = o.y0
		var ban := 0
		for b in at.key_bans:
			ban |= b
		match at.kind:
			"throw":
				var tx := x0 + 5 + int(at.params.gap)
				var top := y0 + 10 - GenAtoms.THROW_TOWER_H + 1
				out.append({"who": "light", "what": "кидок: верх вежі", "cell": Vector2i(tx + 1, top - 1), "ban": ban})
				out.append({"who": "heavy", "what": "кидок: верх вежі", "top_y": top * T, "x_min": tx * T, "ban": ban})
			"lift":
				var heavy := String(at.params.rider) == "heavy"
				var tx := x0 + (5 if heavy else 6) + GenAtoms.LIFT_U_WIDTH
				var top := y0 + 9 - (4 if heavy else 5) + 1
				if heavy:
					out.append({"who": "heavy", "what": "ліфт для важкого: верх вежі", "top_y": top * T, "x_min": tx * T,
							"ban": ban})
				else:
					out.append({"who": "light", "what": "ліфт для легкого: верх вежі", "cell": Vector2i(tx, top - 1),
							"ban": ban})
			"shelf":
				var lg := 10 - int(at.params.ledge)
				out.append({"who": "light", "what": "полиця: уступ", "cell": Vector2i(x0 + 9, y0 + lg), "ban": ban})
			"rope":
				var xf := x0 + 3 + int(at.params.len)
				out.append({"who": "light", "what": "канат: дальній край", "cell": Vector2i(xf + 1, y0 + 3), "ban": ban})
				# «По низу» (плейтест): камера за дверима на дні прірви — шлях важкого до сходів; легкому без каната
				# туди не можна (двері тримає плита на дальньому краї). Перебір довгий (≈25 с), тож лише в повільному режимі
				out.append({"who": "light", "what": "канат: камера за дверима на дні", "ban": ban, "slow_only": true,
						"cell": Vector2i(xf + 1, y0 + 3 + GenAtoms.PIT_DEPTH)})
		# Зірка в атомі — лише задуманою дією цього атома
		if bool(o.star):
			for st: Vector2i in lvl.stars:
				out.append({"who": "light", "what": "зірка %s" % st, "cell": st, "ban": ban})
	if not (entry.atoms as Array).any(func(a: Dictionary) -> bool: return bool(a.get("star", false))):
		for st: Vector2i in lvl.stars:
			out.append({"who": "light", "what": "зірка %s (біля виходу)" % st, "cell": st, "ban": 0})
	return out


## Фільтр точок перебору обходів для цілі tg (skip для room_bypass): пробуємо лише точки, куди герой дістається в моделі
## без ключових дій атома (tg.ban; дозвільно, усі стани, досяжні з ними забороненими), і не ті, звідки до цілі й так
## дійти ходою (та сама ділянка: верх вежі, що стоїть на підлозі, для room_bypass._ground — теж «підлога»). Так перебір
## не ставить героя туди, куди він потрапляє лише після задуманої дії (напр., за вежу).
static func placement_skip(entry: Dictionary, tg: Dictionary) -> Callable:
	var lvl := LevelData.parse(PackedStringArray(entry.rows), entry.get("latch", []))
	var who := Sim.LIGHT if tg.who == "light" else Sim.HEAVY
	var allowed := reachable_without(lvl, int(tg.ban), who)
	var m := PuzzleModel.new(lvl, PuzzleModel.MODE_PERMISSIVE, true, 0)
	var goal: Vector2i = tg.cell if tg.has("cell") else Vector2i(-1, -1)
	return func(cx: float, ground: float) -> bool:
		if is_nan(ground):
			return true
		var c := Vector2i(floori(cx / T), floori((ground - 1.0) / T))
		if c.x < 0 or c.y < 0 or c.x >= m.W or c.y >= m.H or allowed[c.y * m.W + c.x] == 0:
			return true
		var st := m.start_state.duplicate()
		st[who] = c.y * m.W + c.x
		var r := m.reach_of(st, who)
		if goal.x >= 0:
			return r.vis[goal.y * m.W + goal.x] == 1
		# Важкий: ціль — поверхня на висоті top_y правіше за x_min; досяжна ходою будь-яка її клітинка
		var gy := int(float(tg.top_y) / T) - 1
		for x in range(int(float(tg.x_min) / T), m.W):
			if gy >= 0 and r.vis[gy * m.W + x] == 1:
				return true
		return false


## Клітинки, де герой who буває в моделі (дозвільно) без дій ban: об'єднання досяжностей усіх станів, досяжних із
## забороною (повний обхід до ліміту станів).
static func reachable_without(lvl: LevelData, ban: int, who: int, limit := 60000) -> PackedByteArray:
	var m := PuzzleModel.new(lvl, PuzzleModel.MODE_PERMISSIVE, true, ban)
	var s := PuzzleSolver.new(m)
	s.max_states = limit
	s.solve(false, false)
	var out := PackedByteArray()
	out.resize(m.W * m.H)
	for st: PackedInt32Array in s.states:
		if st[who] < 0:
			continue
		for c in m.reach_of(st, who).list:
			out[c] = 1
	return out
