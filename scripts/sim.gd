class_name Sim
extends RefCounted
## Ігрова симуляція: чиста логіка без вузлів сцени, без годинника і без випадковості.
## Однаковий стан + однаковий ввід = однаковий результат. Це основа для онлайн-гри.
## Ввід кожного гравця: { "move_x": -1..1, "jump": bool }.

const TILE := LevelData.TILE
const STEP := 1.0 / 60.0

const GRAVITY := 1400.0
const MAX_FALL := 420.0
const RUN_SPEED := 120.0
const ACCEL_GROUND := 1400.0
const ACCEL_AIR := 900.0
const FRICTION := 1800.0
const JUMP_VEL := 370.0
const JUMP_CUT := 0.45   # відпустив стрибок раніше — нижчий стрибок
const COYOTE := 0.1      # можна стрибнути ще трохи після сходу з краю
const BUFFER := 0.12     # натискання трохи до приземлення теж спрацює

const EMPTY_INPUT := {"move_x": 0.0, "jump": false}


class Player:
	var id := 0
	var x := 0.0
	var y := 0.0
	var w := 10.0
	var h := 14.0
	var vx := 0.0
	var vy := 0.0
	var on_ground := false
	var coyote := 0.0
	var buffer := 0.0
	var prev_jump := false
	var facing := 1

	func to_array() -> Array:
		return [x, y, vx, vy, on_ground, coyote, buffer, prev_jump, facing]


var level: LevelData
var tick := 0
var players: Array[Player] = []


func _init(lvl: LevelData) -> void:
	level = lvl
	for i in lvl.spawns.size():
		var p := Player.new()
		p.id = i
		p.x = lvl.spawns[i].x
		p.y = lvl.spawns[i].y
		players.append(p)


func step(inputs: Array) -> void:
	for p in players:
		var inp: Dictionary = inputs[p.id] if p.id < inputs.size() else EMPTY_INPUT
		_update_player(p, inp)
	tick += 1


func _update_player(p: Player, inp: Dictionary) -> void:
	var move := clampf(inp.get("move_x", 0.0), -1.0, 1.0)
	var jump: bool = inp.get("jump", false)

	# Горизонталь
	if move != 0.0:
		var accel := ACCEL_GROUND if p.on_ground else ACCEL_AIR
		p.vx = move_toward(p.vx, move * RUN_SPEED, accel * STEP)
		p.facing = int(signf(move))
	else:
		var decel := FRICTION if p.on_ground else ACCEL_AIR * 0.5
		p.vx = move_toward(p.vx, 0.0, decel * STEP)

	# Стрибок: coyote time + буфер натискання + змінна висота
	var pressed := jump and not p.prev_jump
	var released := not jump and p.prev_jump
	p.prev_jump = jump
	p.coyote = COYOTE if p.on_ground else maxf(0.0, p.coyote - STEP)
	p.buffer = BUFFER if pressed else maxf(0.0, p.buffer - STEP)
	if p.buffer > 0.0 and p.coyote > 0.0:
		p.vy = -JUMP_VEL
		p.buffer = 0.0
		p.coyote = 0.0
	if released and p.vy < 0.0:
		p.vy *= JUMP_CUT

	p.vy = minf(p.vy + GRAVITY * STEP, MAX_FALL)

	_move_x(p, p.vx * STEP)
	p.on_ground = false
	_move_y(p, p.vy * STEP)

	# Впав у прірву — повернення на старт (пізніше: до напарника)
	if p.y > level.height * TILE + 64:
		p.x = level.spawns[p.id].x
		p.y = level.spawns[p.id].y
		p.vx = 0.0
		p.vy = 0.0


func _move_x(p: Player, dx: float) -> void:
	p.x += dx
	var top := floori(p.y / TILE)
	var bottom := floori((p.y + p.h - 0.001) / TILE)
	if dx > 0.0:
		var col := floori((p.x + p.w - 0.001) / TILE)
		for ty in range(top, bottom + 1):
			if level.solid_at(col, ty):
				p.x = col * TILE - p.w
				p.vx = 0.0
				return
	elif dx < 0.0:
		var col := floori(p.x / TILE)
		for ty in range(top, bottom + 1):
			if level.solid_at(col, ty):
				p.x = (col + 1) * TILE
				p.vx = 0.0
				return


func _move_y(p: Player, dy: float) -> void:
	p.y += dy
	var left := floori(p.x / TILE)
	var right := floori((p.x + p.w - 0.001) / TILE)
	if dy > 0.0:
		var row := floori((p.y + p.h - 0.001) / TILE)
		for tx in range(left, right + 1):
			if level.solid_at(tx, row):
				p.y = row * TILE - p.h
				p.vy = 0.0
				p.on_ground = true
				return
	elif dy < 0.0:
		var row := floori(p.y / TILE)
		for tx in range(left, right + 1):
			if level.solid_at(tx, row):
				p.y = (row + 1) * TILE
				p.vy = 0.0
				return
