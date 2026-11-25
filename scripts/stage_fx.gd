class_name StageFx
extends Node2D
## Частинки поверх ігрового шару у відповідь на події симуляції: пил і тирса при приземленні,
## іскри вчасного підкидання, спалах зірки, клапті афіші, конфеті виконаного номера,
## слід кидка й удару пузом. Суто рендер: випадковість — власний RNG, на Sim не впливає.
## Координати — в одиницях симуляції, як у WorldView.

const TILE := LevelData.TILE

## Найбільше частинок одночасно: захист від перевантаження (нові просто не з'являються).
const MAX_PARTICLES := 700

## Види частинок: м'який клуб (пил, туман), іскра-риска, клапоть (конфеті, папір), зірочка.
enum Kind { PUFF, SPARK, CHIP, STAR }

# --- Приземлення ---

## Скільки клубів пилу від звичайного приземлення (на повній швидкості падіння).
const DUST_PUFFS := 5
## Скільки клубів пилу від «важкого» приземлення (з великої висоти).
const DUST_PUFFS_HEAVY := 12
## Скільки трісок тирси вилітає при «важкому» приземленні.
const SAWDUST_CHIPS := 10
## Колір пилу арени: теплий сіро-бузковий, напівпрозорий.
const DUST_COLOR := Color(0.78, 0.66, 0.82, 0.5)
## Колір тирси: тепле дерево.
const SAWDUST_COLOR := Color("d9a05b")
## Скільки секунд живе клуб пилу.
const DUST_LIFE := 0.55
## Швидкість падіння, від якої пил максимальний, од./с.
const DUST_FULL_SPEED := 400.0

# --- Іскри й зірки ---

## Скільки іскор при вчасному підкиданні дошкою.
const TIMED_SPARKS := 16
## Скільки іскор від узятої зірки.
const STAR_SPARKS := 14
## У скільки разів іскри яскравіші за білий: > 1 — світяться через glow.
const SPARK_GLOW := 2.2
## Скільки секунд живе іскра.
const SPARK_LIFE := 0.5
## Початкова швидкість іскор, од./с.
const SPARK_SPEED := 140.0
## Скільки секунд розходиться кільце-спалах від зірки.
const RING_LIFE := 0.4
## Найбільший радіус кільця-спалаху, од.
const RING_RADIUS := 22.0

# --- Об'єкти світу (P3) ---

## З якої висоти падіння (пів тайла) ящик здіймає пил.
const CRATE_DUST_DROP := 8.0
## Скільки клубів пилу від ящика, що впав на повній швидкості.
const CRATE_DUST_PUFFS := 8
## Скільки іскор від натиснутої плити і від плити «на один раз», що зафіксувалась.
const PLATE_SPARKS := 6
const PLATE_SPARKS_LATCH := 14

# --- Конфеті ---

## Скільки конфеті вистрілює кожна з двох гармат при виконаному номері.
const CONFETTI_PER_CANNON := 70
## Скільки конфеті сиплеться згори при виконаному номері.
const CONFETTI_RAIN := 60
## Скільки секунд живе конфеті.
const CONFETTI_LIFE := 2.6
## Кольори конфеті: святкова палітра дизайн-системи.
const CONFETTI_COLORS: Array[Color] = [UiTokens.NEON_PINK, UiTokens.GOLD, UiTokens.NEON_TEAL,
		UiTokens.LAMP, UiTokens.NEON_LIME, UiTokens.NEON_VIOLET]
## Конфеті трохи світиться: множник яскравості (1 — не світиться).
const CONFETTI_GLOW := 1.25
## Опір повітря для конфеті й клаптів: що більше, то повільніше й «повітряніше» падають.
const PAPER_DRAG := 2.2
## Гравітація для частинок, од./с² (м'якша за ігрову: це декор).
const FX_GRAVITY := 260.0

# --- Сліди ---

## Скільки секунд за кинутим напарником тягнеться слід.
const THROW_TRAIL_TIME := 0.55
## Скільки секунд за відкинутим пузом напарником тягнеться слід.
const BUMP_TRAIL_TIME := 0.3
## Як часто сліду додається точка, с.
const TRAIL_STEP := 0.025
## Скільки секунд живе точка сліду.
const TRAIL_LIFE := 0.3
## Скільки рисок «швидкості» від удару пузом.
const BUMP_LINES := 7

# --- Афіша ---

## Скільки клаптів паперу додається до розриву афіші (поверх клаптів WorldView).
const POSTER_SCRAPS := 14
## Колір паперу афіші (як у WorldView).
const POSTER_PAPER := Color("e8d6a8")
## Колір фарби афіші.
const POSTER_INK := Color("d0384a")

var view: WorldView
## Частинки: { kind, pos, vel, life, max_life, size, color, grav, drag, rot, spin, grow }.
var _parts: Array[Dictionary] = []
## Кільця-спалахи: { pos, life, color }.
var _rings: Array[Dictionary] = []
## Активні сліди: { id, time, next, color }.
var _trails: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	scale = Vector2(WorldView.PX_PER_UNIT, WorldView.PX_PER_UNIT)
	_rng.randomize() # рендер: детермінізм не потрібен


func reset() -> void:
	_parts.clear()
	_rings.clear()
	_trails.clear()


func on_events(events: Array[Dictionary]) -> void:
	var sim := view.sim
	for e in events:
		match e.type:
			"land", "land_on_partner":
				var p: Sim.Player = sim.players[e.id]
				var k := clampf(float(e.speed) / DUST_FULL_SPEED, 0.2, 1.0)
				var feet := Vector2(p.x + p.w / 2, p.bottom())
				if e.get("heavy", false):
					_dust(feet, DUST_PUFFS_HEAVY, 1.0, p.w)
					_sawdust(feet, SAWDUST_CHIPS)
				else:
					_dust(feet, roundi(DUST_PUFFS * k), k, p.w)
			"jump":
				var pj: Sim.Player = sim.players[e.id]
				if pj.held_by == -1:
					_dust(Vector2(pj.x + pj.w / 2, pj.bottom()), 2, 0.4, pj.w)
			"seesaw":
				if e.target != -1 and e.timed:
					_sparks(_feet(sim.players[e.target]), TIMED_SPARKS, UiTokens.GOLD)
			"seesaw_timed":
				_sparks(_feet(sim.players[e.id]), TIMED_SPARKS, UiTokens.GOLD)
			"star":
				var c: Vector2i = sim.level.stars[e.index]
				var center := (Vector2(c) + Vector2(0.5, 0.5)) * TILE
				_sparks(center, STAR_SPARKS, UiTokens.GOLD, true)
				_rings.append({"pos": center, "life": RING_LIFE, "color": UiTokens.GOLD})
			"exit_open":
				for cell in sim.level.exit_cells:
					_sparks((Vector2(cell) + Vector2(0.5, 0.5)) * TILE, 5, WorldView.COLOR_EXIT_OPEN, true)
			"room_complete":
				_confetti()
			"poster_broken":
				_poster_scraps(e.tx, e.ty)
			"throw":
				_trails.append({"id": e.target, "time": THROW_TRAIL_TIME, "next": 0.0,
						"color": view.colors[e.target]})
			"bump":
				if e.target != -1:
					var a: Sim.Player = sim.players[e.id]
					var b: Sim.Player = sim.players[e.target]
					_bump_lines(a, b)
					_trails.append({"id": e.target, "time": BUMP_TRAIL_TIME, "next": 0.0,
							"color": view.colors[e.target]})
			"kettlebell_land":
				if e.get("drop", 0.0) >= TILE:
					var bell := sim.bell
					_dust(Vector2(bell.x + bell.w / 2, bell.y + bell.h), 6, 0.8, bell.w)
			"crate_land":
				if e.get("drop", 0.0) >= CRATE_DUST_DROP:
					var crate: Sim.Crate = sim.crates[e.index]
					var kc := clampf(float(e.speed) / DUST_FULL_SPEED, 0.3, 1.0)
					_dust(Vector2(crate.x + crate.w / 2, crate.bottom()), roundi(CRATE_DUST_PUFFS * kc), kc, crate.w)
			"plate_down", "plate_latch":
				var cell: Vector2i = sim.level.plates[e.index].cell
				var spot := Vector2((cell.x + 0.5) * TILE, (cell.y + 1) * TILE - 3.0)
				var pc: Color = WorldView.LETTER_COLORS[int(e.letter)]
				var latch: bool = e.type == "plate_latch"
				_sparks(spot, PLATE_SPARKS_LATCH if latch else PLATE_SPARKS, pc, latch)
				if latch:
					_rings.append({"pos": spot, "life": RING_LIFE, "color": pc})


func _feet(p: Sim.Player) -> Vector2:
	return Vector2(p.x + p.w / 2, p.bottom())


func _add(part: Dictionary) -> void:
	if _parts.size() < MAX_PARTICLES:
		_parts.append(part)


func _part(kind: Kind, pos: Vector2, vel: Vector2, life: float, size: float, color: Color) -> Dictionary:
	return {"kind": kind, "pos": pos, "vel": vel, "life": life, "max_life": life, "size": size,
			"color": color, "grav": 0.0, "drag": 0.0, "rot": 0.0, "spin": 0.0, "grow": 0.0}


## Клуби пилу розлітаються вбоки від ніг і повільно розпливаються.
func _dust(feet: Vector2, count: int, k: float, width: float) -> void:
	for i in count:
		var side := -1.0 if i % 2 == 0 else 1.0
		var pos := feet + Vector2(side * _rng.randf_range(0.0, width * 0.5), -_rng.randf_range(0.0, 2.0))
		var vel := Vector2(side * _rng.randf_range(20.0, 60.0) * (0.5 + k), -_rng.randf_range(4.0, 22.0) * k)
		var part := _part(Kind.PUFF, pos, vel, DUST_LIFE * _rng.randf_range(0.7, 1.3),
				_rng.randf_range(2.5, 4.5) * (0.6 + 0.6 * k), DUST_COLOR)
		part.drag = 5.0
		part.grow = 6.0
		part.grav = -10.0 # пил ледь здіймається
		_add(part)


## Тріски тирси: підскакують угору й падають.
func _sawdust(feet: Vector2, count: int) -> void:
	for i in count:
		var vel := Vector2(_rng.randf_range(-70.0, 70.0), -_rng.randf_range(60.0, 130.0))
		var part := _part(Kind.CHIP, feet + Vector2(_rng.randf_range(-4.0, 4.0), -1.0), vel,
				_rng.randf_range(0.5, 0.8), _rng.randf_range(0.8, 1.4), SAWDUST_COLOR.darkened(_rng.randf() * 0.3))
		part.grav = FX_GRAVITY * 1.6
		part.drag = 0.8
		part.rot = _rng.randf() * TAU
		part.spin = _rng.randf_range(-15.0, 15.0)
		_add(part)


## Іскри (світні риски) і, за бажання, зірочки, що розлітаються колом.
func _sparks(center: Vector2, count: int, color: Color, with_stars := false) -> void:
	for i in count:
		var dir := Vector2.from_angle(TAU * i / count + _rng.randf_range(-0.2, 0.2))
		if not with_stars:
			dir.y = -absf(dir.y) * 1.2 # від дошки — віялом угору
		var speed := SPARK_SPEED * _rng.randf_range(0.6, 1.2)
		var part := _part(Kind.SPARK, center, dir * speed, SPARK_LIFE * _rng.randf_range(0.7, 1.2),
				_rng.randf_range(0.6, 1.0), Atmosphere.hdr(color, SPARK_GLOW))
		part.drag = 3.5
		part.grav = FX_GRAVITY * 0.5
		_add(part)
	if with_stars:
		for i in 5:
			var vel := Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(20.0, 60.0)
			var star := _part(Kind.STAR, center, vel, 0.7, _rng.randf_range(1.6, 2.4), Atmosphere.hdr(color, SPARK_GLOW * 0.8))
			star.drag = 2.0
			star.spin = _rng.randf_range(-6.0, 6.0)
			star.grav = -8.0
			_add(star)


## Конфеті: дві гармати з кутів підлоги стріляють навскіс до центру, і ще дощ згори.
func _confetti() -> void:
	var level := view.sim.level
	var w := level.width * TILE
	var floor_y := (level.height - 2) * TILE
	for side in [-1.0, 1.0]:
		var origin := Vector2(TILE * 1.5 if side < 0.0 else w - TILE * 1.5, floor_y)
		for i in CONFETTI_PER_CANNON:
			var ang := deg_to_rad(_rng.randf_range(55.0, 80.0))
			var dir := Vector2(-side * cos(ang), -sin(ang))
			_add(_confetti_piece(origin, dir * _rng.randf_range(220.0, 420.0)))
	for i in CONFETTI_RAIN:
		var pos := Vector2(_rng.randf_range(TILE, w - TILE), TILE + _rng.randf_range(-TILE * 2.0, TILE))
		_add(_confetti_piece(pos, Vector2(_rng.randf_range(-20.0, 20.0), _rng.randf_range(0.0, 30.0))))


func _confetti_piece(pos: Vector2, vel: Vector2) -> Dictionary:
	var c: Color = CONFETTI_COLORS[_rng.randi() % CONFETTI_COLORS.size()]
	var part := _part(Kind.CHIP, pos, vel, CONFETTI_LIFE * _rng.randf_range(0.7, 1.2),
			_rng.randf_range(1.2, 2.0), Atmosphere.hdr(c, CONFETTI_GLOW))
	part.grav = FX_GRAVITY * 0.55
	part.drag = PAPER_DRAG
	part.rot = _rng.randf() * TAU
	part.spin = _rng.randf_range(-9.0, 9.0)
	return part


func _poster_scraps(tx: int, ty: int) -> void:
	var center := (Vector2(tx, ty) + Vector2(0.5, 0.5)) * TILE
	for i in POSTER_SCRAPS:
		var vel := Vector2(_rng.randf_range(-60.0, 120.0), _rng.randf_range(-140.0, -20.0))
		var part := _part(Kind.CHIP, center + Vector2(_rng.randf_range(-6, 6), _rng.randf_range(-6, 6)), vel,
				_rng.randf_range(0.8, 1.4), _rng.randf_range(1.2, 2.4), POSTER_PAPER if i % 3 else POSTER_INK)
		part.grav = FX_GRAVITY
		part.drag = PAPER_DRAG
		part.rot = _rng.randf() * TAU
		part.spin = _rng.randf_range(-10.0, 10.0)
		_add(part)
	_dust(center + Vector2(0, TILE / 2.0), 6, 0.9, TILE)


## Удар пузом: риски «швидкості» від точки зіткнення в бік відкинутого.
func _bump_lines(a: Sim.Player, b: Sim.Player) -> void:
	var dir := signf((b.x + b.w / 2) - (a.x + a.w / 2))
	if dir == 0.0:
		dir = float(a.facing)
	var contact := Vector2(a.x + a.w / 2 + dir * a.w / 2, a.y + a.h * 0.55)
	for i in BUMP_LINES:
		var vel := Vector2(dir, _rng.randf_range(-0.5, 0.5)).normalized() * _rng.randf_range(80.0, 160.0)
		var part := _part(Kind.SPARK, contact, vel, 0.22, 0.7, Atmosphere.hdr(UiTokens.INK_100, 1.3))
		part.drag = 6.0
		_add(part)
	_dust(contact + Vector2(0, a.h * 0.4), 3, 0.6, a.w)


func _process(delta: float) -> void:
	for p in _parts:
		p.vel *= maxf(0.0, 1.0 - float(p.drag) * delta)
		p.vel.y += float(p.grav) * delta
		p.pos += p.vel * delta
		p.rot += float(p.spin) * delta
		p.size += float(p.grow) * delta
		p.life -= delta
	_parts = _parts.filter(func(p: Dictionary) -> bool: return p.life > 0.0)
	for r in _rings:
		r.life -= delta
	_rings = _rings.filter(func(r: Dictionary) -> bool: return r.life > 0.0)
	# Сліди: поки летить, позаду лишаються світні точки в кольорі героя
	for t in _trails:
		t.time -= delta
		t.next -= delta
		if t.next <= 0.0:
			t.next = TRAIL_STEP
			var p: Sim.Player = view.sim.players[t.id]
			var center := view.interpolated_pos(p) + Vector2(p.w / 2, p.h / 2)
			var dot := _part(Kind.PUFF, center, Vector2.ZERO, TRAIL_LIFE, p.w * 0.45,
					Color(Atmosphere.hdr(t.color, 1.15), 0.35))
			dot.grow = -p.w * 0.8
			_add(dot)
	_trails = _trails.filter(func(t: Dictionary) -> bool: return t.time > 0.0)
	queue_redraw()


func _draw() -> void:
	var soft := Backdrop.soft_dot()
	for p in _parts:
		var k: float = clampf(float(p.life) / float(p.max_life), 0.0, 1.0) # 1 → 0
		var c: Color = p.color
		var pos: Vector2 = p.pos
		var size: float = maxf(0.0, p.size)
		match p.kind:
			Kind.PUFF:
				draw_texture_rect(soft, Rect2(pos - Vector2(size, size), Vector2(size, size) * 2.0), false,
						Color(c, c.a * k))
			Kind.SPARK:
				var tail: Vector2 = p.vel * 0.03
				draw_line(pos - tail, pos, Color(c, minf(1.0, k * 1.5)), size, true)
			Kind.CHIP:
				# Клапоть крутиться: ширина «мерехтить» від повороту, як справжній папірець
				var flip := absf(cos(float(p.rot) * 1.3))
				draw_set_transform(pos, p.rot)
				draw_rect(Rect2(-size / 2, -size * 0.3 * (0.3 + flip), size, size * 0.6 * (0.3 + flip)),
						Color(c, clampf(k * 3.0, 0.0, 1.0)))
				draw_set_transform(Vector2.ZERO)
			Kind.STAR:
				draw_colored_polygon(_star(pos, size, size * 0.45, p.rot), Color(c, clampf(k * 2.0, 0.0, 1.0)))
	for r in _rings:
		var k2: float = 1.0 - float(r.life) / RING_LIFE # 0 → 1
		draw_arc(r.pos, 3.0 + RING_RADIUS * k2, 0.0, TAU, 32,
				Color(Atmosphere.hdr(r.color, SPARK_GLOW), 1.0 - k2), 1.2 * (1.0 - k2) + 0.3, true)


func _star(center: Vector2, outer: float, inner: float, rot: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in 10:
		var r := outer if k % 2 == 0 else inner
		var a := rot + k * PI / 5.0 - PI / 2.0
		pts.append(center + Vector2(cos(a), sin(a)) * r)
	return pts
