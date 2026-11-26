extends SceneTree
## Аудит обходів у наявних кімнатах (Rooms) за трьома правилами Sim, які раніше не враховували:
## 1) двері тримає будь-що в прорізі, зокрема гиря чи ящик (Sim.door_occupied);
## 2) падіння за низ карти телепортує героя на голову напарника (Sim._check_fall);
## 3) стос «гиря на ящику» (опора ≈1.9 тайла, виміри в tests/test_reach.gd, stack.*).
## Тести фіксують ПОТОЧНУ поведінку: «варіант відтворюється» — зелений, доки дизайнер не вирішить
## закрити його геометрією. Тоді перевірку перевертають (див. коментар біля кожної).
## Запуск: tools/test.sh

const T := LevelData.TILE
const IDLE := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false}
const ABILITY := {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": true}
const RB := preload("res://tests/room_bypass.gd")

var failures := 0


func _init() -> void:
	_test_heavy_over_bell_in_door()
	_test_heavy_not_over_crate_in_door()
	_test_plate_bell_in_gate()
	_test_ticket_crate_in_gate()
	_test_no_fall_pits()
	_test_stack_buildable()
	_test_stack_rooms_bypass()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


# --- 1. Предмет у прорізі ----------------------------------------------------

## «Кнопка», брама 1 (колонка 17, заввишки 2 тайли): гиря 14 + важкий 18 = 32 — рівно проріз.
## Знахідка: важкий проходить браму поверху гирі, навіть коли гиря цілком у прорізі (підскакує, б'ється
## головою об стіну над брамою рівно на висоті верху гирі й стає на неї). Гиря лишається в прорізі,
## тож брама відчинена для обох — одна гиря в брамі замінює вагу на плиті для цієї брами.
func _test_heavy_over_bell_in_door() -> void:
	for inside in [false, true]:
		var w := Sim.new(Rooms.load_room(_room("room.plate.title")))
		var heavy := w.players[0]
		var light := w.players[1]
		_settle(w)
		var plate: Vector2i = w.level.plates[0].cell
		_place(light, (plate.x + 0.5) * T, 12 * T)
		_place(heavy, 15 * T, 12 * T)
		_settle(w)
		# Гиря лягає за 1 од. перед важким: виступає наполовину (x = 17T − 7) або цілком у прорізі (17T + 1)
		var bell_x := 17 * T + 1.0 if inside else 17 * T - 7.0
		_walk_to(w, heavy, bell_x - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2, 300)
		_face(w, heavy, 1)
		w.step([ABILITY, IDLE])
		_settle(w, 10)
		_walk_to(w, heavy, 14 * T, 300)
		_walk_to(w, light, 6 * T, 300)
		var held: bool = w.door_open[0] and not w.plate_down[0]
		_walk_jump(w, heavy, 20 * T, 600)
		var passed := heavy.x > 18 * T
		var what := "цілком у прорізі" if inside else "виступає з прорізу"
		_check(held, "гиря %s тримає браму 1 без ваги на плиті" % what)
		# Якщо механіку чи брами змінять, щоб важкий не проходив, — перевернути на not passed
		_check(passed and w.door_occupied(0) and w.door_open[0],
				"знахідка: гиря %s — важкий проходить браму поверху (x=%.1f тайла), брама лишається відчиненою" % [
				what, heavy.x / T])


## Ящик (16) + важкий (18) = 34 > 32: поверх ящика в прорізі важкий не пролазить — він проштовхує ящик
## крізь браму, і та зачиняється за ними. Легкий (13) перелазить ящик, і ящик лишається в прорізі.
func _test_heavy_not_over_crate_in_door() -> void:
	for who in [0, 1]:
		var w := Sim.new(Rooms.load_room(_room("room.plate.title")))
		var heavy := w.players[0]
		var light := w.players[1]
		_settle(w)
		var plate: Vector2i = w.level.plates[0].cell
		_place(light, (plate.x + 0.5) * T, 12 * T)
		_place(heavy, 15 * T, 12 * T)
		_settle(w)
		_put_crate(w, w.crates[0], 17 * T + 4.0) # ящик виступає з прорізу на чверть — є на що стати
		_settle(w, 5)
		var p := w.players[who]
		if who == 1:
			_place(light, 14 * T, 12 * T) # легкий зійшов з плити; браму тримає ящик
			_place(heavy, 6 * T, 12 * T)
		else:
			_walk_to(w, light, 6 * T, 300)
		_settle(w, 10)
		var held: bool = w.door_open[0] and not w.plate_down[0]
		_walk_jump(w, p, 20 * T, 600)
		var passed := p.x > 18 * T
		var crate_stays := w.door_occupied(0) and w.door_open[0]
		if who == 1:
			_check(held and passed and crate_stays, "ящик у брамі 1: легкий перелазить, ящик лишається в прорізі")
		else:
			_check(held and passed and not crate_stays and w.crates[0].x >= 18 * T,
					"ящик у брамі 1: важкий проштовхує його крізь браму, брама за ними зачиняється")


## «Кнопка» без ваги на плиті: легкий тримає плиту, важкий ставить гирю в браму 2 і повертається
## тримати браму 1 тілом; легкий проходить браму 1 (важкий звільняє проріз, коли там уже легкий),
## перестрибує гирю в брамі 2, важкий підбирає гирю — брама 2 тримається на ньому — і виходить.
## Знахідка аудиту: шлюз тримає предмет у прорізі так само, як на плиті. Предметів потрібно стільки ж
## (один), тож урок «вагу на плиту» не ламається, лише має другий розв'язок.
func _test_plate_bell_in_gate() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.plate.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	var plate: Vector2i = w.level.plates[0].cell
	_place(light, (plate.x + 0.5) * T, 12 * T)
	_place(heavy, 15 * T, 12 * T)
	_settle(w)
	_check(w.door_open[0] and w.door_open[1], "«Кнопка»: легкий на плиті — шлюз відчинений")
	# Гиря в браму 2 (колонка 23): кладемо цілком у проріз
	_walk_to(w, heavy, 23 * T + 1.0 - Sim.KETTLEBELL_PLACE_GAP - heavy.w / 2, 600)
	_face(w, heavy, 1)
	w.step([ABILITY, IDLE])
	_settle(w, 10)
	_check(w.bell.holder == -1 and w.door_occupied(1), "гиря лежить у брамі 2")
	# Важкий стає в браму 1 з боку шлюзу (заходить у проріз на 4 од.)
	_walk_to(w, heavy, 18 * T + 2.0, 600)
	_check(w.door_occupied(0), "важкий тримає браму 1 тілом")
	# Легкий іде праворуч; важкий рушає, щойно легкий у прорізі брами 1
	var gate1_held := true
	for i in 900:
		var l_in := _walk(light, 27 * T + 8)
		var stuck := light.on_ground and absf(light.moved_x) < 0.05 and light.x < 26 * T
		l_in.jump = stuck or (not light.on_ground and light.vy < 0.0)
		var h_in := IDLE
		if light.x + light.w > 17 * T + 1.0:
			h_in = _walk(heavy, w.bell.x - heavy.w / 2 - 1.0)
		w.step([h_in, l_in])
		if light.x < 18 * T and light.x + light.w > 16 * T:
			gate1_held = gate1_held and w.door_open[0]
		if light.x > 26 * T and light.on_ground:
			break
	_check(not w.plate_down[0], "плита відпущена: шлюз тримають лише важкий і гиря")
	_check(gate1_held and light.x > 24 * T, "легкий пройшов обидві брами (x=%.1f тайла)" % (light.x / T))
	# Важкий підбирає гирю з прорізу й виходить сам
	_walk_to(w, heavy, w.bell.x - heavy.w / 2 - 1.0, 300)
	_face(w, heavy, 1)
	w.step([ABILITY, IDLE])
	_settle(w, 5)
	_check(w.bell.holder == heavy.id and w.door_open[1], "важкий підняв гирю, брама 2 відчинена на ньому")
	_walk_to(w, light, 27 * T + 8 + 6, 300)
	_walk_to(w, heavy, 27 * T + 8 - 6, 600)
	_settle(w, 10)
	_check(w.star_taken[0] and w.completed, "знахідка: «Кнопка» пройдена без ваги на плиті (гиря в брамі)")


## «Неочевидний квиток»: ящик не на d, а в брамі 2 шлюзу D. Важкий на d, легкий заштовхує ящик у браму 2
## (повільно, ≈0.3 тайла/с), повертається тримати браму 1 тілом; важкий іде з d у браму 1, легкий
## перелазить ящик (13 + 16 < 32), важкий виштовхує ящик з брами 2 і виходить слідом.
## Ящик однаково потрібен, тож пастка c не ламається; змінюється лише фраза «ящик на d».
func _test_ticket_crate_in_gate() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.ticket.title")))
	var heavy := w.players[0]
	var light := w.players[1]
	_settle(w)
	var d_i := _plate_index(w.level, 3)
	var d: Vector2i = w.level.plates[d_i].cell
	var crate := w.crates[0]
	_ticket_to_deck(w)
	_push_crate(w, heavy, crate, 34.5 * T)
	_check(crate.x + crate.w <= 35 * T + 0.01, "ящик доштовхано до зачиненої брами 1 (x=%.2f тайла)" % (crate.x / T))
	_walk_to(w, heavy, (d.x + 0.5) * T, 600)
	_check(w.plate_down[d_i] and w.door_open[2] and w.door_open[3], "важкий на d — шлюз відчинений")
	_light_to_deck(w)
	# Легкий (перестрибнувши важкого) пхає ящик у браму 2
	for i in 3000:
		if crate.x + crate.w / 2 >= 38.5 * T - 0.5:
			break
		var l_in := _walk(light, crate.x - light.w / 2 + 2.0)
		l_in.move_x = 1.0
		var behind_heavy := light.x < heavy.x + heavy.w + 1.0
		l_in.jump = (behind_heavy and light.on_ground) or (not light.on_ground and light.vy < 0.0)
		w.step([IDLE, l_in])
	_settle(w, 10)
	_check(absf(crate.x + crate.w / 2 - 38.5 * T) < 1.0 and w.door_occupied(3), "легкий заштовхав ящик у браму 2")
	# Легкий тримає браму 1 тілом, важкий сходить з d і заходить у браму 1
	_walk_to(w, light, 35.5 * T, 600)
	_walk_to(w, heavy, 36 * T, 900)
	_check(not w.plate_down[d_i] and w.door_open[2] and w.door_open[3], "d відпущена; браму 1 тримає важкий, браму 2 — ящик")
	# Легкий перелазить ящик у брамі 2 і відходить до стіни праворуч
	_walk_jump(w, light, 42.5 * T, 900)
	_check(light.x > 39 * T, "легкий переліз ящик у брамі 2 (x=%.1f тайла)" % (light.x / T))
	# Важкий виштовхує ящик з брами 2
	_walk_to(w, heavy, 39.5 * T + 0.5, 900)
	_settle(w, 10)
	var past := heavy.x >= 39 * T - 0.01 and light.x > 39 * T
	_check(past and not w.plate_down[d_i], "знахідка: обидва за шлюзом D, ящик не на d (важкий x=%.2f тайла)" % (heavy.x / T))


# --- 2. Прірви за низ карти ----------------------------------------------------

## Телепорт на голову напарника (Sim._check_fall) спрацьовує лише, коли герой падає нижче рівня.
## Жодна кімната не має прорізу в нижньому рядку чи в бічних стінах: прірв за край немає, обходу
## телепортом теж. (Двері в нижньому рядку чи краю рахуємо прорізом: вони відчиняються.)
func _test_no_fall_pits() -> void:
	for r in Rooms.count():
		var lvl := Rooms.load_room(r)
		var closed := true
		for x in lvl.width:
			closed = closed and _rock(lvl, x, lvl.height - 1) and _rock(lvl, x, 0)
		for y in lvl.height:
			closed = closed and _rock(lvl, 0, y) and _rock(lvl, lvl.width - 1, y)
		_check(closed, "%s: рамка карти суцільна — падати за край нікуди" % Rooms.title_key(r))


# --- 3. Стос «гиря на ящику» ------------------------------------------------------

## Стос складається за правилами гри: важкий стрибає над ящиком і скидає гирю з-під ніг — вона лягає
## на ящик; тоді важкий стає на стос (≈1.9 тайла) зі звичайного стрибка.
func _test_stack_buildable() -> void:
	var w := Sim.new(Rooms.load_room(_room("room.plate.title")))
	var heavy := w.players[0]
	_settle(w)
	var crate := w.crates[0]
	var cx := crate.x + crate.w / 2
	_place(w.players[1], 14 * T, 12 * T)
	# Важкий застрибує на ящик, тоді підстрибує на місці й у верхній точці скидає гирю з-під ніг
	_walk_to(w, heavy, cx - 2 * T, 300)
	for i in 120:
		var h_in := _walk(heavy, cx)
		h_in.jump = (heavy.on_ground and heavy.bottom() > crate.y + 1.0) or (not heavy.on_ground and heavy.vy < 0.0)
		w.step([h_in, IDLE])
		if heavy.on_ground and absf(heavy.bottom() - crate.y) < 0.5 and absf(heavy.x + heavy.w / 2 - cx) < 1.0:
			break
	_settle(w, 10)
	_check(heavy.on_ground and absf(heavy.bottom() - crate.y) < 0.5, "важкий стоїть на ящику")
	var dropped := false
	for i in 90:
		var h_in := {"move_x": 0.0, "jump": i < 30, "ability": false}
		if not dropped and not heavy.on_ground and heavy.vy > -60.0:
			h_in.ability = true
			dropped = true
		w.step([h_in, IDLE])
	_settle(w, 30)
	var stack := (crate.bottom() - w.bell.y) / T
	_check(w.bell.holder == -1 and w.bell.on_crate == 0 and absf(stack - 30.0 / T) < 0.01,
			"гиря, скинута в стрибку над ящиком, лягла на ящик (стос %.2f тайла)" % stack)
	_check(heavy.on_ground and absf(heavy.bottom() - w.bell.y) < 0.5, "важкий приземлився на стос «гиря на ящику»")


## Перебір room_bypass зі стосом у кімнатах, де є і ящик, і гиря. Цілі тут не висотні (зірки на підлозі
## за брамами або в замкненій камері), тож висота стосу (піраміда 6, легкий 5, важкий 4) обходу не дає:
## брами «Кнопки», «Обміну постами» й «Квитка» мають стіну до стелі, а в «Противазі» гиря в камері.
## Перевіряємо, що стос не перелізе стіни над брамами: важкий і легкий зі стосу не дістають стелі.
func _test_stack_rooms_bypass() -> void:
	var gates := {"room.plate.title": 0, "room.swap.title": 1, "room.ticket.title": 3} # літера шлюзу
	for title: String in gates:
		var lvl := Rooms.load_room(_room(title))
		var sealed := true
		for dr in lvl.doors.filter(func(d): return d.letter == gates[title]):
			for y in range(1, int(dr.y0)):
				sealed = sealed and lvl.solid_at(dr.x, y)
		_check(sealed and not lvl.crate_cells.is_empty(), "%s: стіни над брамами до стелі — стос їх не перелізе" % title)
	# «Противага»: зірку дістає лише дошка; стос неможливий, поки гиря в замкненій камері
	var cw := Rooms.load_room(_room("room.counterweight.title"))
	var bell := cw.kettlebell_cell
	_check(bell.x >= 0 and bell.y <= 5, "«Противага»: гиря в камері із зіркою — стосу до зірки немає з чого скласти")
	# Навіть якби гиря була під рукою: перебір room_bypass зі стосом зірки в камері не дістає
	var found: String = RB.light_star(_room("room.counterweight.title"), 0, RB.STACK_KINDS)
	_check(found == "", "«Противага»: стос «гиря на ящику» (перебір room_bypass) зірки не дістає%s" % (
			"" if found == "" else " — ОБХІД: " + found))
	# Кімнати з висотними цілями (Кидок 6, Довіра 6 над уступом) — без ящика: стос там не складеш.
	# Якщо ящик колись з'явиться, піраміда на стосі (уступ 6) їх обійде
	for title in ["room.throw.title", "room.trust.title", "room.kettlebell.title", "room.whip.title", "room.seesaw.title"]:
		var l := Rooms.load_room(_room(title))
		_check(l.crate_cells.is_empty(), "%s: ящика немає — стос (піраміда на стосі, уступ 6) неможливий" % title)


# --- Допоміжне -------------------------------------------------------------

func _rock(lvl: LevelData, x: int, y: int) -> bool:
	return lvl.solid_at(x, y) and not lvl.door_at(x, y) and not lvl.poster_at(x, y)


func _room(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


func _plate_index(lvl: LevelData, letter: int) -> int:
	for i in lvl.plates.size():
		if lvl.plates[i].letter == letter:
			return i
	return -1


func _name(p: Sim.Player) -> String:
	return "важкий" if p.body == Sim.HEAVY else "легкий"


func _settle(w: Sim, n := 30) -> void:
	for i in n:
		w.step([IDLE, IDLE])


## Ставить героя центром у cx ногами на bottom.
func _place(p: Sim.Player, cx: float, bottom: float) -> void:
	p.x = cx - p.w / 2
	p.y = bottom - p.h - 0.5
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


## Ставить ящик лівим краєм у x на підлогу «Кнопки».
func _put_crate(w: Sim, c: Sim.Crate, x: float) -> void:
	c.x = x
	c.y = 12 * T - c.h
	c.vx = 0.0
	c.vy = 0.0
	c.prev_x = c.x
	c.prev_y = c.y
	c.on_ground = false


func _walk(p: Sim.Player, cx: float) -> Dictionary:
	var dx := cx - (p.x + p.w / 2)
	var move := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
	return {"move_x": move, "jump": false, "bump": false, "action": false, "ability": false}


func _walk_to(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		inp[p.id] = _walk(p, cx)
		w.step(inp)
		if absf(p.x + p.w / 2 - cx) < 0.5 and absf(p.vx) < 1.0 and p.on_ground:
			break
	_settle(w, 5)


## Іде до cx; уперся (або ледь зсуває ящик) — стрибає (і тримає стрибок на підйомі).
func _walk_jump(w: Sim, p: Sim.Player, cx: float, ticks: int) -> void:
	for i in ticks:
		var inp := [IDLE, IDLE]
		var s := _walk(p, cx)
		var stuck := p.on_ground and absf(p.moved_x) < 0.5 and absf(cx - (p.x + p.w / 2)) > 4.0
		s.jump = stuck or (not p.on_ground and p.vy < 0.0)
		inp[p.id] = s
		w.step(inp)
		if absf(p.x + p.w / 2 - cx) < 0.5 and p.on_ground:
			break
	_settle(w, 5)


func _face(w: Sim, p: Sim.Player, dir: int) -> void:
	var inp := [IDLE, IDLE]
	inp[p.id] = {"move_x": dir * 0.05}
	w.step(inp)
	_settle(w, 5)


## Важкий штовхає ящик праворуч, доки центр ящика не дійде до x (або ящик не впреться).
func _push_crate(w: Sim, heavy: Sim.Player, c: Sim.Crate, x: float) -> void:
	var still := 0
	for i in 1500:
		if c.x + c.w / 2 >= x - 0.5 and c.on_ground and not c.pulled():
			break
		var inp := {"move_x": 1.0}
		if heavy.on_crate == w.crates.find(c):
			inp = {"move_x": -1.0}
		elif heavy.x + heavy.w > c.x + 2.0:
			inp = {"move_x": -1.0, "jump": true}
		w.step([inp, IDLE])
		still = still + 1 if absf(c.x - c.prev_x) < 0.01 and heavy.on_ground else 0
		if still > 60:
			break
	_settle(w, 10)


## «Квиток»: важкий з підлоги старту на поміст h 2 (як у tests/test_puzzles.gd).
func _ticket_to_deck(w: Sim) -> void:
	var heavy := w.players[0]
	for i in 300:
		if heavy.on_ground and absf(heavy.bottom() - 10 * T) < 0.5:
			break
		var jump := (heavy.on_ground and heavy.x >= 13 * T - 1.0) or (not heavy.on_ground and heavy.vy < 0.0)
		w.step([{"move_x": 1.0, "jump": jump}, IDLE])
	_settle(w, 10)


func _light_to_deck(w: Sim) -> void:
	var light := w.players[1]
	for i in 300:
		if light.on_ground and absf(light.bottom() - 10 * T) < 0.5 and light.x > 16 * T:
			break
		var jump := (light.on_ground and light.x >= 13 * T - 1.0) or (not light.on_ground and light.vy < 0.0)
		w.step([IDLE, {"move_x": 1.0, "jump": jump}])
	_settle(w, 5)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
