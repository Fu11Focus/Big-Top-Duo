extends RefCounted
## Сценарний детермінований ввід героїв для тестів і інструментів детермінізму (tools/det_vector.gd,
## tests/test_lockstep.gd). Без RNG рушія й без тригонометрії: власний лінійний конгруентний генератор на цілих і стік
## лише з раціональних значень (k / 8, k / 3), тож журнал однаковий на будь-якій платформі. Сценарій перемикає «наміри»
## героїв (біг, стрибки, приціл кидка стіком і хрестовиною, батіг, ривок, удар, X біля каната, дійти до цілі), щоб
## зачепити механіки: ліфти, канати, полиці, ящики, кільця, дошки.
##
## Один екземпляр — один потік випадковості: det_vector веде обох героїв одним екземпляром (порядок викликів 0, 1),
## онлайн-тест дає кожному ПК свій екземпляр лише для свого героя.

var _rng_state := 0
var _intents: Array[Dictionary] = [{}, {}]


func _init(seed_value: int) -> void:
	_rng_state = seed_value


## Ввід героя p на кроці t за поточним станом w (намір оновлюється, коли попередній скінчився).
func input_for(t: int, w: Sim, p: int) -> Dictionary:
	if _intents[p].is_empty() or t >= int(_intents[p].until):
		_intents[p] = _new_intent(t, w, p)
	return _input_of(_intents[p], t, w, p)


## Лінійний конгруентний генератор (31 біт): цілочисельний, однаковий на всіх платформах.
func _rand(n: int) -> int:
	_rng_state = (_rng_state * 1103515245 + 12345) & 0x7fffffff
	return (_rng_state >> 8) % n


## Раціональне значення стіка: k / 8 або k / 3 (без тригонометрії).
func _stick() -> float:
	if _rand(2) == 0:
		return float(_rand(17) - 8) / 8.0
	return float(_rand(7) - 3) / 3.0


## Цікаві цілі кімнати для наміру «дійти»: кільця, зони натягу T, плити, ящики, напарник.
## Повертає [x, y] в одиницях (центр клітинки чи тіла).
func _targets(w: Sim, p: int) -> Array:
	var out: Array = []
	for c: Vector2i in w.level.rings:
		out.append([(c.x + 0.5) * Sim.TILE, (c.y + 0.5) * Sim.TILE, "ring"])
	for r: Dictionary in w.level.ropes:
		var z: Rect2i = r.zone
		out.append([(z.position.x + 0.5) * Sim.TILE, (z.position.y + 0.5) * Sim.TILE, "grip"])
	for pl: Dictionary in w.level.plates:
		var c: Vector2i = pl.cell
		out.append([(c.x + 0.5) * Sim.TILE, (c.y + 0.5) * Sim.TILE, "stand"])
	for cr: Sim.Crate in w.crates:
		out.append([cr.x + cr.w / 2, cr.y, "stand"])
	for a: Dictionary in w.level.zone_areas:
		if int(a.kind) == LevelData.ZONE_THROW: # зона кидка: важкий іде туди, легкий — до напарника
			var z: Rect2i = a.rect
			out.append([(z.position.x + 0.5) * Sim.TILE, (z.position.y + 0.5) * Sim.TILE, "stand"])
	var q := w.players[1 - p]
	out.append([q.x + q.w / 2, q.y, "partner"])
	out.append([q.x + q.w / 2, q.y, "partner"])
	return out


## Новий намір героя на кілька десятків кроків.
func _new_intent(t: int, w: Sim, p: int) -> Dictionary:
	var kind := _rand(12)
	var it := {"kind": kind, "until": t + 8 + _rand(53), "mx": float(_rand(3) - 1), "my": 0.0,
			"jump_every": 0, "start": t}
	match kind:
		0, 1: # біг з рідкими чи частими стрибками
			if it.mx == 0.0:
				it.mx = 1.0 if _rand(2) == 0 else -1.0
			it.jump_every = [0, 9, 17, 31][_rand(4)]
		2: # приціл кидка стіком (X затиснуто), відпустити — кидок
			it.mx = _stick()
			it.my = _stick()
		3: # приціл кидка хрестовиною
			it.mx = float(_rand(3) - 1)
			it.my = float(_rand(3) - 1)
		4: # батіг стіком (Y затиснуто), відпустити — удар
			it.mx = _stick()
			it.my = _stick()
		5: # батіг хрестовиною
			it.mx = float(_rand(3) - 1)
			it.my = float(_rand(3) - 1)
		6: # стрибок і ривок у повітрі
			it.until = t + 30
		7: # удар пузом і стояння
			it.until = t + 12
		8: # тримати X (канат, хват) і стояти
			pass
		_: # дійти до цілі (з підскоками через перешкоди) і там діяти: батіг у кільце, X у зоні T, хват напарника
			var tg: Array = _targets(w, p)
			it.target = tg[_rand(tg.size())]
			it.until = t + 120 + _rand(240)
			it.arrived = -1
	return it


func _input_of(it: Dictionary, t: int, w: Sim, pi: int) -> Dictionary:
	var k: int = it.kind
	var dt: int = t - int(it.start)
	var last: bool = t + 1 >= int(it.until)
	var inp := Sim.EMPTY_INPUT.duplicate()
	match k:
		0, 1:
			inp.move_x = it.mx
			var every: int = it.jump_every
			inp.jump = every > 0 and dt % every < int(every / 2.0)
		2, 3:
			inp.action = not last
			inp.move_x = it.mx
			inp.move_y = it.my
			inp.aim_digital = k == 3
		4, 5:
			inp.ability = not last
			inp.move_x = it.mx
			inp.move_y = it.my
			inp.aim_digital = k == 5
		6:
			inp.jump = dt < 14
			inp.move_x = it.mx
			inp.dash = dt >= 10 and dt < 13
		7:
			inp.bump = dt < 2
		8:
			inp.action = true
		_:
			_seek(it, t, w, pi, inp, last)
	return inp


## Намір «дійти й діяти». Лише арифметика над станом Sim (без тригонометрії): однаково на всіх платформах.
func _seek(it: Dictionary, t: int, w: Sim, pi: int, inp: Dictionary, last: bool) -> void:
	var p := w.players[pi]
	var tg: Array = it.target
	if tg[2] == "partner": # напарник рухається — ціль оновлюємо
		var q := w.players[1 - pi]
		tg = [q.x + q.w / 2, q.y, "partner"]
	var dx: float = float(tg[0]) - (p.x + p.w / 2)
	var dy: float = float(tg[1]) - (p.y + p.h / 2)
	var near := absf(dx) < 6.0 if tg[2] != "ring" else (absf(dx) < 48.0 and dy < 0.0 and dy > -64.0)
	if int(it.arrived) < 0:
		if near:
			it.arrived = t
		else:
			inp.move_x = signf(dx)
			# Уперся (стіна, уступ) — підскок; на землі зрідка стрибок і так
			inp.jump = (p.vx == 0.0 and p.on_ground) or (p.on_ground and (t / 13) % 5 == 0)
			return
	var at: int = t - int(it.arrived)
	match tg[2]:
		"ring": # батіг у бік кільця, стік — пропорційно до зсуву (раціональні частки)
			inp.ability = at < 20 and not last
			inp.move_x = clampf(dx / 48.0, -1.0, 1.0)
			inp.move_y = clampf(dy / 48.0, -1.0, 1.0)
			inp.jump = at < 6
		"grip":
			inp.action = not last
		"partner": # важкий хапає й цілиться вгору-вперед, відпускає — кидок; легкий стрибає на голову
			if p.body == Sim.HEAVY:
				inp.action = at < 50 and not last
				inp.move_x = 3.0 / 8.0 * float(p.facing)
				inp.move_y = -7.0 / 8.0
			else:
				inp.jump = at % 20 < 8
		_: # стоїть на цілі; важкий тут ще й пробує схопити напарника (у зоні кидка) і цілиться: то стіком,
			# то хрестовиною
			if p.body == Sim.HEAVY:
				var cycle: int = at / 60
				inp.action = at % 60 < 45 and not last
				inp.aim_digital = cycle % 2 == 1
				if inp.aim_digital:
					inp.move_x = float((cycle / 2) % 3 - 1)
					inp.move_y = float((at / 7) % 3 - 1)
				else:
					inp.move_x = float((at / 5) % 9 - 4) / 4.0
					inp.move_y = float((at / 11) % 7 - 6) / 3.0
