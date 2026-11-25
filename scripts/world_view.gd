class_name WorldView
extends Node2D
## Малює рівень і героїв зі стану Sim. Нічого в Sim не змінює.
## Позиції інтерполюються між кроками симуляції, тож рух плавний на 120+ Гц.
## Герої — тимчасові фігурки з присіданням і розтягуванням (squash & stretch),
## поки немає фінального арту (ADR-0005).

const TILE := LevelData.TILE
## Скільки пікселів в одиниці симуляції (тайл 16 од. = 64 px при 1080p).
const PX_PER_UNIT := 4.0

const COLOR_TILE := Color("2a1a3d")
const COLOR_TILE_DARK := Color("1c1433")
const COLOR_EDGE := Color("ffb347")
const COLOR_POSTER := Color("e8d6a8")     # папір афіші
const COLOR_POSTER_INK := Color("d0384a") # смуги фарби на афіші
const DEBRIS_LIFE := 0.8                  # скільки секунд летять клапті афіші
const DEBRIS_GRAVITY := 260.0

var sim: Sim
var colors: Array[Color] = []
var active: Array[bool] = [false, false]

## Візуальний стан героїв: масштаб squash & stretch, що пружно повертається до 1.
var _squash: Array[Vector2] = []
var _squash_vel: Array[Vector2] = []
## Клапті розірваних афіш: { pos, vel, rot, spin, life }. Суто візуальні, на Sim не впливають.
var _debris: Array[Dictionary] = []


func _ready() -> void:
	scale = Vector2(PX_PER_UNIT, PX_PER_UNIT)
	for p in sim.players:
		_squash.append(Vector2.ONE)
		_squash_vel.append(Vector2.ZERO)


## Позиція героя між попереднім і поточним кроком симуляції.
func interpolated_pos(p: Sim.Player) -> Vector2:
	var t := Engine.get_physics_interpolation_fraction()
	return Vector2(lerpf(p.prev_x, p.x, t), lerpf(p.prev_y, p.y, t))


## Реакція на події симуляції (викликається після кожного кроку).
func on_events(events: Array[Dictionary]) -> void:
	for e in events:
		var id: int = e.id
		match e.type:
			"jump":
				_squash[id] = Vector2(0.75, 1.3)
			"land", "land_on_partner":
				var k := clampf(float(e.speed) / 400.0, 0.15, 1.0)
				_squash[id] = Vector2(1.0 + 0.45 * k, 1.0 - 0.4 * k)
			"fell":
				_squash[id] = Vector2(0.5, 1.6)
			"bump":
				_squash[id] = Vector2(1.35, 0.8) # важкий випинає пузо
				if e.target != -1:
					_squash[e.target] = Vector2(1.4, 0.65)
			"poster_broken":
				_spawn_debris(e.tx, e.ty)


func _spawn_debris(tx: int, ty: int) -> void:
	# Розкид клаптів — рендер, тож тут можна звичайну випадковість
	for i in 6:
		_debris.append({
			"pos": Vector2((tx + randf()) * TILE, (ty + randf()) * TILE),
			"vel": Vector2(randf_range(-40, 90), randf_range(-110, -20)),
			"rot": randf() * TAU, "spin": randf_range(-12, 12),
			"life": DEBRIS_LIFE,
			"color": COLOR_POSTER if i % 2 == 0 else COLOR_POSTER_INK,
		})


func _process(delta: float) -> void:
	# Пружина: масштаб повертається до (1, 1) з легким «перескоком»
	for i in _squash.size():
		var force := (Vector2.ONE - _squash[i]) * 320.0 - _squash_vel[i] * 18.0
		_squash_vel[i] += force * delta
		_squash[i] += _squash_vel[i] * delta
	for d in _debris:
		d.vel.y += DEBRIS_GRAVITY * delta
		d.pos += d.vel * delta
		d.rot += d.spin * delta
		d.life -= delta
	_debris = _debris.filter(func(d): return d.life > 0.0)
	queue_redraw()


func _draw() -> void:
	_draw_tiles()
	for p in sim.players:
		_draw_player(p)
	for d in _debris:
		draw_set_transform(d.pos, d.rot)
		draw_rect(Rect2(-2, -1.5, 4, 3), Color(d.color, clampf(d.life / 0.3, 0.0, 1.0)))
	draw_set_transform(Vector2.ZERO)


func _draw_tiles() -> void:
	var level := sim.level
	var cam := get_viewport().get_camera_2d()
	var view_size := get_viewport_rect().size / PX_PER_UNIT
	var center := (cam.get_screen_center_position() / PX_PER_UNIT) if cam else view_size / 2
	var top_left := center - view_size / 2
	var x0 := maxi(0, floori(top_left.x / TILE) - 1)
	var y0 := maxi(0, floori(top_left.y / TILE) - 1)
	var x1 := mini(level.width - 1, ceili((top_left.x + view_size.x) / TILE) + 1)
	var y1 := mini(level.height - 1, ceili((top_left.y + view_size.y) / TILE) + 1)

	for ty in range(y0, y1 + 1):
		for tx in range(x0, x1 + 1):
			if not level.solid_at(tx, ty):
				continue
			var pos := Vector2(tx * TILE, ty * TILE)
			if level.poster_at(tx, ty):
				_draw_poster(pos, ty)
				continue
			var exposed_top := not level.solid_at(tx, ty - 1) or level.poster_at(tx, ty - 1)
			draw_rect(Rect2(pos, Vector2(TILE, TILE)), COLOR_TILE if exposed_top else COLOR_TILE_DARK)
			if exposed_top:
				draw_rect(Rect2(pos, Vector2(TILE, 1.0)), COLOR_EDGE)
				draw_rect(Rect2(pos + Vector2(0, 1.0), Vector2(TILE, 1.5)), Color(COLOR_EDGE, 0.25))


## Тимчасова афіша: папір із косими смугами фарби, поки немає арту.
func _draw_poster(pos: Vector2, ty: int) -> void:
	draw_rect(Rect2(pos + Vector2(2, 0), Vector2(TILE - 4, TILE)), COLOR_POSTER)
	var stripe := 3.0 + (ty % 2) * 5.0
	draw_rect(Rect2(pos + Vector2(2, stripe), Vector2(TILE - 4, 3)), COLOR_POSTER_INK)
	draw_rect(Rect2(pos + Vector2(2, 0), Vector2(1, TILE)), Color(0, 0, 0, 0.25))


func _draw_player(p: Sim.Player) -> void:
	var c := colors[p.id]
	var alpha := 1.0 if active[p.id] else 0.35
	var pos := interpolated_pos(p)
	var feet := pos + Vector2(p.w / 2, p.h)
	var s := _squash[p.id]
	# У повітрі легко витягуємо за вертикальною швидкістю
	if not p.on_ground:
		var stretch := clampf(absf(p.vy) / 900.0, 0.0, 0.18)
		s *= Vector2(1.0 - stretch * 0.6, 1.0 + stretch)
	var w := p.w * s.x
	var h := p.h * s.y
	var heavy := p.body == Sim.HEAVY

	# Тінь під ногами
	draw_set_transform(feet, 0.0, Vector2(1.0, 0.3))
	draw_circle(Vector2.ZERO, w * 0.6, Color(0, 0, 0, 0.35 * alpha), true, -1.0, true)
	draw_set_transform(Vector2.ZERO)

	# Тулуб (важкий — ширший, з плечима; легкий — тонший)
	var head_r := w * (0.32 if heavy else 0.42)
	var body_h := h - head_r * 1.8
	var body_top := feet.y - body_h
	var shoulder := w * (0.5 if heavy else 0.36)
	var waist := w * (0.36 if heavy else 0.26)
	var body := PackedVector2Array([
		Vector2(feet.x - shoulder, body_top), Vector2(feet.x + shoulder, body_top),
		Vector2(feet.x + waist, feet.y), Vector2(feet.x - waist, feet.y),
	])
	draw_colored_polygon(body, Color(c, alpha))
	# Смужка костюма
	draw_line(Vector2(feet.x - shoulder * 0.8, body_top + body_h * 0.35),
			Vector2(feet.x + shoulder * 0.8, body_top + body_h * 0.35), Color(1, 1, 1, 0.5 * alpha), 0.8, true)

	# Голова
	var head := Vector2(feet.x + p.facing * w * 0.05, body_top - head_r * 0.85)
	draw_circle(head, head_r, Color(c.lightened(0.25), alpha), true, -1.0, true)
	# Очі дивляться туди, куди герой рухається
	var eye_dx := p.facing * head_r * 0.35
	for side in [-1.0, 1.0]:
		var eye := head + Vector2(eye_dx + side * head_r * 0.32, -head_r * 0.05)
		draw_circle(eye, head_r * 0.2, Color(1, 1, 1, alpha), true, -1.0, true)
		draw_circle(eye + Vector2(p.facing * head_r * 0.07, 0), head_r * 0.1, Color(0.05, 0.04, 0.1, alpha), true, -1.0, true)
