extends SceneTree
## Вектор детермінізму між платформами (P6, ADR-0014): той самий сценарний журнал вводу на всіх ручних кімнатах
## (Rooms.LIST) і тестовому рівні, DET_TICKS кроків на кожній; друкує state_hash по кімнатах і загальний.
## Запустити на двох машинах (macOS ARM, Windows/Linux x86) і порівняти вивід: рядки мають збігтися побайтово.
##
## Ввід — без RNG рушія й без тригонометрії: власний лінійний конгруентний генератор на цілих і стік лише з
## раціональних значень (k / 8, k / 3), тож журнал однаковий на будь-якій платформі. Сценарій перемикає «наміри»
## героїв (біг, стрибки, приціл кидка стіком і хрестовиною, батіг, ривок, удар, X біля каната), щоб зачепити
## механіки: ліфти, канати, полиці, ящики, кільця, дошки.
##
## Запуск: godot --headless --path . --script res://tools/det_vector.gd [-- verbose]
## verbose — ще й хеш кожні CHECK_EVERY кроків і хеші груп (знайти, де й що розійшлося першим).

const DET_TICKS := 3600   # кроків на кімнату (1 хв гри)
const CHECK_EVERY := 600  # verbose: проміжний хеш кожні стільки кроків
const SEED := 20261204
## Події, які рахуємо, щоб бачити, що сценарій справді зачепив механіки.
const COUNTED := ["jump", "grab", "throw", "whip", "whip_hit", "dash", "bump", "seesaw", "crate_land", "lift_start", "rope_taut",
		"fragile_break", "plate_down", "door_open", "poster_broken", "star"]

var _rng_state := 0


func _init() -> void:
	var verbose := OS.get_cmdline_user_args().has("verbose")
	print("det_vector: Godot %s, %s %s, ticks=%d" % [Engine.get_version_info().string, OS.get_name(),
			Engine.get_architecture_name(), DET_TICKS])
	var total := 0
	var levels: Array[Dictionary] = [{"name": "test_level", "lvl": LevelData.test_level()}]
	for i in Rooms.count():
		levels.append({"name": Rooms.title_key(i), "lvl": Rooms.load_room(i)})
	var hash_usec := 0
	var hash_calls := 0
	for k in levels.size():
		var w := Sim.new(levels[k].lvl)
		_rng_state = SEED + k * 7919
		var intents: Array[Dictionary] = [{}, {}]
		var chain := 0
		var counts := {}
		for t in DET_TICKS:
			var inputs: Array = []
			for p in w.players.size():
				if intents[p].is_empty() or t >= int(intents[p].until):
					intents[p] = _new_intent(t, w, p)
				inputs.append(_input_of(intents[p], t, w, p))
			w.step(inputs)
			for e: Dictionary in w.events:
				counts[e.type] = int(counts.get(e.type, 0)) + 1
				if e.type == "whip" and e.hit:
					counts["whip_hit"] = int(counts.get("whip_hit", 0)) + 1
			var t0 := Time.get_ticks_usec()
			var h := w.state_hash()
			hash_usec += Time.get_ticks_usec() - t0
			hash_calls += 1
			chain = Sim.hash_value([chain, h])
			if verbose and (t + 1) % CHECK_EVERY == 0:
				print("  %s t=%d state=%s %s" % [levels[k].name, t + 1, _hex(h), _groups_text(w)])
		var final := w.state_hash()
		total = Sim.hash_value([total, chain])
		var ev := PackedStringArray()
		for c: String in COUNTED:
			if counts.has(c):
				ev.append("%s:%d" % [c, counts[c]])
		print("%-28s state=%s chain=%s  [%s]" % [levels[k].name, _hex(final), _hex(chain), " ".join(ev)])
	print("TOTAL %s" % _hex(total))
	print("state_hash: %.1f мкс у середньому (%d викликів)" % [float(hash_usec) / hash_calls, hash_calls])
	quit(0)


func _groups_text(w: Sim) -> String:
	var g := w.group_hashes()
	var parts := PackedStringArray()
	for name: String in Sim.SNAP_GROUPS:
		parts.append("%s=%s" % [name, _hex(g[name])])
	return " ".join(parts)


## 64-бітний хеш як 16 шістнадцяткових цифр без знака.
func _hex(h: int) -> String:
	return "%08x%08x" % [(h >> 32) & 0xffffffff, h & 0xffffffff]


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
