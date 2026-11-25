class_name Sim
extends RefCounted
## Ігрова симуляція: чиста логіка без вузлів сцени, без годинника і без випадковості.
## Однаковий стан + однаковий ввід = однаковий результат. Це основа для онлайн-гри (ADR-0002).
## Ввід кожного гравця: { "move_x": -1..1, "jump": bool, "bump": bool }.
## Рівень (`level`) теж частина стану: афіші розриваються під час гри.
## Одиниці: тайл = 16 одиниць. Рендер масштабує їх у пікселі (ADR-0005).

const TILE := LevelData.TILE
const STEP := 1.0 / 60.0

const HEAVY := 0
const LIGHT := 1

## Профілі тіл. Числа підібрані так, щоб:
## важкий застрибував на 2 тайли, але не на 3; легкий — на 3, але не на 4;
## легкий зі спини важкого — на 4+ тайли (піраміда).
const BODIES: Array[Dictionary] = [
	{ # Важкий акробат: «нижній» у дуеті
		"name": "heavy",
		"w": 12.0, "h": 18.0,
		"run_speed": 88.0,      # одиниць/с по землі
		"accel_ground": 950.0,  # як швидко розганяється (повільніше — відчуття ваги)
		"accel_air": 650.0,     # керованість у повітрі
		"friction": 1500.0,     # як швидко зупиняється
		"jump_vel": 340.0,      # початкова швидкість стрибка
		"gravity": 1450.0,
		"fall_mult": 1.4,       # падає швидше, ніж злітає: відчуття ваги
		"apex_mult": 1.0,       # без «зависання» у верхній точці
		"max_fall": 430.0,
		"heavy_land_drop": 56.0, # з якої висоти падіння (3.5 тайла) приземлення «важке»: вібрація, трясіння
	},
	{ # Легкий акробат: «верхній» у дуеті
		"name": "light",
		"w": 9.0, "h": 13.0,
		"run_speed": 132.0,
		"accel_ground": 1600.0,
		"accel_air": 1100.0,
		"friction": 1900.0,
		"jump_vel": 380.0,
		"gravity": 1250.0,
		"fall_mult": 1.3,
		"apex_mult": 0.55,      # «зависає» у верхній точці, якщо тримати стрибок
		"max_fall": 380.0,
		"heavy_land_drop": 64.0, # 4 тайли
	},
]

const APEX_SPEED := 45.0  # нижче цієї вертикальної швидкості вважаємо, що герой у верхній точці
const JUMP_CUT := 0.45    # відпустив стрибок раніше — нижчий стрибок
const COYOTE := 0.1       # можна стрибнути ще трохи після сходу з краю
const BUFFER := 0.12      # натискання трохи до приземлення теж спрацює
const PUSH_SHARE_HEAVY := 0.05 # при зіткненні боками важкий зсувається на 5%, легкий на 95%:
                               # легкий ледь-ледь пхає важкого (≈0.4 тайла/с), важкий штовхає майже не гальмуючи
## Стрибок з напарником на голові слабший (множник початкової швидкості; висота ∝ квадрату).
const CARRY_JUMP_LIGHT := 0.78 # несеш легкого: важкий стрибає на ≈1.4 тайла замість 2.3 — сходинку 2 не взяти
const CARRY_JUMP_HEAVY := 0.55 # несеш важкого: легкий ледве підскакує, ≈1 тайл замість 3.4
const FALL_MARGIN := 64.0      # наскільки нижче рівня вважаємо, що герой упав

## Удар пузом (кнопка B): важкий різко відкидає легкого вперед.
## Політ: ≈3 тайли вгору й ≈11 тайлів уперед по рівному, перелітає прірву 7 тайлів на уступ на 2 вище.
const BUMP_REACH := 8.0      # на скільки перед пузом (пів тайла) дістає удар
const BUMP_VX := 320.0       # горизонтальна швидкість запущеного легкого
const BUMP_VY := 360.0       # початкова швидкість угору
const BUMP_COOLDOWN := 0.4   # пауза між ударами, с
const BUMP_STEER := 300.0    # наскільки легкий може підрулити в польоті (прискорення)
const POSTER_SLOWDOWN := 0.85 # скільки швидкості лишається після прориву крізь афішу

const EMPTY_INPUT := {"move_x": 0.0, "jump": false, "bump": false}


class Player:
	var id := 0
	var body := 0
	var x := 0.0
	var y := 0.0
	var w := 10.0
	var h := 14.0
	var vx := 0.0
	var vy := 0.0
	var prev_x := 0.0  # позиція на початку кроку (для інтерполяції рендеру)
	var prev_y := 0.0
	var moved_x := 0.0 # фактичний зсув за останній крок (щоб везти того, хто стоїть зверху)
	var on_ground := false
	var standing_on := -1 # id напарника, на якому стоїть, або -1
	var air_top_y := 0.0  # найвища точка поточного польоту (для висоти падіння)
	var coyote := 0.0
	var buffer := 0.0
	var prev_jump := false
	var facing := 1
	var launched := false  # летить після удару пузом: не гальмує в повітрі, рве афіші
	var bump_cd := 0.0     # скільки ще чекати до наступного удару
	var prev_bump := false
	var wants_bump := false # натиснув удар у цьому кроці (обробляється після вводу всіх)

	func bottom() -> float:
		return y + h

	func to_array() -> Array:
		return [x, y, vx, vy, on_ground, standing_on, coyote, buffer, prev_jump, facing,
				launched, bump_cd, prev_bump]


var level: LevelData
var tick := 0
var players: Array[Player] = []
## Події останнього кроку: [{ "type": "jump"|"land"|"land_on_partner"|"fell"|"bump"|"poster_broken", "id": int, ... }].
## Рендер і вібрація читають їх, але не змінюють стан.
var events: Array[Dictionary] = []


func _init(lvl: LevelData) -> void:
	level = lvl
	for i in lvl.spawns.size():
		var p := Player.new()
		p.id = i
		p.body = i # слот 0 — важкий, слот 1 — легкий
		var b := BODIES[p.body]
		p.w = b.w
		p.h = b.h
		_place_at_spawn(p)
		players.append(p)


func body_of(p: Player) -> Dictionary:
	return BODIES[p.body]


func step(inputs: Array) -> void:
	events.clear()
	for p in players:
		p.prev_x = p.x
		p.prev_y = p.y
	for p in players:
		var inp: Dictionary = inputs[p.id] if p.id < inputs.size() else EMPTY_INPUT
		_apply_input(p, inp)
	_apply_bumps()
	for p in players:
		_move(p)
	_separate_players()
	for p in players:
		_check_fall(p)
	tick += 1


func _apply_input(p: Player, inp: Dictionary) -> void:
	var b := body_of(p)
	var move := clampf(inp.get("move_x", 0.0), -1.0, 1.0)
	var jump: bool = inp.get("jump", false)
	var bump: bool = inp.get("bump", false)
	p.wants_bump = bump and not p.prev_bump
	p.prev_bump = bump
	p.bump_cd = maxf(0.0, p.bump_cd - STEP)

	# Горизонталь. Запущений ударом пузом летить за інерцією й лише трохи підрулює.
	if p.launched:
		p.vx = clampf(p.vx + move * BUMP_STEER * STEP, -BUMP_VX, BUMP_VX)
	elif move != 0.0:
		var accel: float = b.accel_ground if p.on_ground else b.accel_air
		p.vx = move_toward(p.vx, move * b.run_speed, accel * STEP)
		p.facing = int(signf(move))
	else:
		var decel: float = b.friction if p.on_ground else b.accel_air * 0.5
		p.vx = move_toward(p.vx, 0.0, decel * STEP)

	# Стрибок: coyote time + буфер натискання + змінна висота
	var pressed := jump and not p.prev_jump
	var released := not jump and p.prev_jump
	p.prev_jump = jump
	p.coyote = COYOTE if p.on_ground else maxf(0.0, p.coyote - STEP)
	p.buffer = BUFFER if pressed else maxf(0.0, p.buffer - STEP)
	if p.buffer > 0.0 and p.coyote > 0.0:
		p.vy = -b.jump_vel * _carry_jump_mult(p)
		p.buffer = 0.0
		p.coyote = 0.0
		p.on_ground = false
		p.standing_on = -1
		events.append({"type": "jump", "id": p.id})
	if released and p.vy < 0.0 and not p.launched:
		p.vy *= JUMP_CUT

	# Гравітація: швидше вниз, повільніше біля верхньої точки (якщо тримаєш стрибок)
	var g: float = b.gravity
	if p.vy > 0.0:
		g *= b.fall_mult
	elif jump and absf(p.vy) < APEX_SPEED:
		g *= b.apex_mult
	p.vy = minf(p.vy + g * STEP, b.max_fall)


## Наскільки слабшає стрибок через того, хто стоїть на голові.
func _carry_jump_mult(p: Player) -> float:
	var mult := 1.0
	for q in players:
		if q.standing_on == p.id:
			mult *= CARRY_JUMP_HEAVY if q.body == HEAVY else CARRY_JUMP_LIGHT
	return mult


## Удар пузом: лише важкий, лише в бік, куди дивиться. Влучає в легкого перед пузом
## (на землі чи в повітрі) або в того, хто стоїть у нього на голові. Діє будь-де, без зон.
func _apply_bumps() -> void:
	for p in players:
		if not p.wants_bump or p.body != HEAVY or p.bump_cd > 0.0:
			continue
		p.bump_cd = BUMP_COOLDOWN
		var target := -1
		for q in players:
			if q != p and q.body == LIGHT and _in_bump_reach(p, q):
				target = q.id
				break
		events.append({"type": "bump", "id": p.id, "target": target})
		if target == -1:
			continue
		var q := players[target]
		q.vx = p.facing * BUMP_VX
		q.vy = -BUMP_VY
		q.launched = true
		q.on_ground = false
		q.standing_on = -1
		q.coyote = 0.0
		q.buffer = 0.0
		q.facing = p.facing


func _in_bump_reach(p: Player, q: Player) -> bool:
	if q.standing_on == p.id:
		return true
	var front := (q.x + q.w / 2 - (p.x + p.w / 2)) * p.facing
	if front < 0.0:
		return false
	var overlap_y := q.y < p.bottom() and q.bottom() > p.y
	var reach_x := q.x < p.x + p.w + BUMP_REACH and q.x + q.w > p.x - BUMP_REACH
	return overlap_y and reach_x


func _move(p: Player) -> void:
	# Той, хто стоїть на напарнику, їде разом з ним
	var carry := 0.0
	if p.standing_on != -1:
		carry = players[p.standing_on].moved_x
	var start_x := p.x
	_move_x(p, p.vx * STEP + carry)
	p.moved_x = p.x - start_x

	var fall_speed := p.vy
	var was_on_ground := p.on_ground
	var prev_bottom := p.bottom()
	p.on_ground = false
	p.standing_on = -1
	_move_y(p, p.vy * STEP)
	if p.vy >= 0.0 and not p.on_ground:
		_land_on_partner(p, prev_bottom)

	if p.launched and (p.on_ground or p.vx == 0.0):
		p.launched = false # приземлився або вперся в стіну

	if p.on_ground:
		if not was_on_ground:
			var kind := "land_on_partner" if p.standing_on != -1 else "land"
			var drop := p.y - p.air_top_y
			events.append({"type": kind, "id": p.id, "speed": fall_speed, "drop": drop,
					"heavy": drop >= body_of(p).heavy_land_drop})
		p.air_top_y = p.y
	else:
		p.air_top_y = minf(p.air_top_y, p.y)


## Одностороння платформа: на напарника можна стати зверху, а знизу проходиш крізь нього.
func _land_on_partner(p: Player, prev_bottom: float) -> void:
	for q in players:
		if q == p or q.standing_on == p.id:
			continue
		if p.x + p.w <= q.x or p.x >= q.x + q.w:
			continue
		var top := q.y
		# Був над верхом напарника на початку кроку (з урахуванням його руху) і перетнув його
		if prev_bottom <= maxf(top, q.prev_y) + 0.5 and p.bottom() >= top:
			p.y = top - p.h
			p.vy = 0.0
			p.on_ground = true
			p.standing_on = q.id
			return


## Після руху: того, хто стоїть зверху, тримаємо на голові напарника,
## а тих, хто стикнувся боками, розштовхуємо (легкого — сильніше).
func _separate_players() -> void:
	for p in players:
		if p.standing_on != -1:
			var q := players[p.standing_on]
			var overlap_x := p.x + p.w > q.x and p.x < q.x + q.w
			if overlap_x:
				var target := q.y - p.h
				if not _box_hits_tile(p.x, target, p.w, p.h):
					p.y = target
			else:
				p.standing_on = -1
				p.on_ground = false

	if players.size() < 2:
		return
	var a := players[0]
	var b := players[1]
	if a.standing_on == b.id or b.standing_on == a.id:
		return
	var overlap_x := minf(a.x + a.w, b.x + b.w) - maxf(a.x, b.x)
	var overlap_y := minf(a.bottom(), b.bottom()) - maxf(a.y, b.y)
	if overlap_x <= 0.0 or overlap_y <= 2.0:
		return
	var dir := -1.0 if a.x + a.w / 2 < b.x + b.w / 2 else 1.0 # куди штовхати a
	var share_a := PUSH_SHARE_HEAVY if a.body == HEAVY else 1.0 - PUSH_SHARE_HEAVY
	if a.body == b.body:
		share_a = 0.5
	_move_x(a, dir * overlap_x * share_a)
	_move_x(b, -dir * overlap_x * (1.0 - share_a))
	# Якщо один упирається в стіну, решту зсуву бере інший
	var left := minf(a.x + a.w, b.x + b.w) - maxf(a.x, b.x)
	if left > 0.01:
		_move_x(b, -dir * left)
		left = minf(a.x + a.w, b.x + b.w) - maxf(a.x, b.x)
		if left > 0.01:
			_move_x(a, dir * left)


func _check_fall(p: Player) -> void:
	if p.y <= level.height * TILE + FALL_MARGIN:
		return
	events.append({"type": "fell", "id": p.id})
	# Повертаємося до напарника, якщо він стоїть на твердому; інакше на старт
	var partner: Player = null
	for q in players:
		if q != p and q.on_ground and q.y <= level.height * TILE:
			partner = q
	if partner and not _box_hits_tile(partner.x, partner.y - p.h - 1.0, p.w, p.h):
		p.x = partner.x + (partner.w - p.w) / 2
		p.y = partner.y - p.h - 1.0
	else:
		_place_at_spawn(p)
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


func _place_at_spawn(p: Player) -> void:
	var s := level.spawns[p.id]
	# Спавн задає тайл; ставимо героя на підлогу цього тайла, по центру
	p.x = s.x + (TILE - p.w) / 2
	p.y = s.y + TILE - p.h
	p.air_top_y = p.y
	p.prev_x = p.x
	p.prev_y = p.y


func _box_hits_tile(x: float, y: float, w: float, h: float) -> bool:
	for ty in range(floori(y / TILE), floori((y + h - 0.001) / TILE) + 1):
		for tx in range(floori(x / TILE), floori((x + w - 0.001) / TILE) + 1):
			if level.solid_at(tx, ty):
				return true
	return false


func _move_x(p: Player, dx: float) -> void:
	p.x += dx
	var top := floori(p.y / TILE)
	var bottom := floori((p.y + p.h - 0.001) / TILE)
	if dx > 0.0:
		var col := floori((p.x + p.w - 0.001) / TILE)
		if _blocked(p, col, col, top, bottom):
			p.x = col * TILE - p.w
			p.vx = 0.0
	elif dx < 0.0:
		var col := floori(p.x / TILE)
		if _blocked(p, col, col, top, bottom):
			p.x = (col + 1) * TILE
			p.vx = 0.0


func _move_y(p: Player, dy: float) -> void:
	p.y += dy
	var left := floori(p.x / TILE)
	var right := floori((p.x + p.w - 0.001) / TILE)
	if dy > 0.0:
		var row := floori((p.y + p.h - 0.001) / TILE)
		if _blocked(p, left, right, row, row):
			p.y = row * TILE - p.h
			p.vy = 0.0
			p.on_ground = true
	elif dy < 0.0:
		var row := floori(p.y / TILE)
		if _blocked(p, left, right, row, row):
			p.y = (row + 1) * TILE
			p.vy = 0.0


## Чи впирається герой у тверді тайли прямокутника [x0..x1]×[y0..y1].
## Запущений ударом пузом спершу розриває афіші на шляху й летить далі, трохи сповільнившись.
func _blocked(p: Player, x0: int, x1: int, y0: int, y1: int) -> bool:
	if p.launched:
		var smashed := false
		for ty in range(y0, y1 + 1):
			for tx in range(x0, x1 + 1):
				if level.poster_at(tx, ty):
					level.clear_tile(tx, ty)
					smashed = true
					events.append({"type": "poster_broken", "id": p.id, "tx": tx, "ty": ty})
		if smashed:
			p.vx *= POSTER_SLOWDOWN
	for ty in range(y0, y1 + 1):
		for tx in range(x0, x1 + 1):
			if level.solid_at(tx, ty):
				return true
	return false
