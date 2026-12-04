extends RefCounted
## Спільні хелпери керування Sim у сценарних тестах (через preload): ходити, стрибати, тримати X, ставити тіло.
## Узяті зі сценаріїв кімнат (tests/test_room_*.gd), узагальнені: другий герой отримує свій ввід на кожен крок
## (напр., тримає X у зоні натягу). Не набір тестів (ім'я не test_*).

const T := LevelData.TILE
const IDLE := {}


## Герой p іде до центру cx (одиниці Sim); уперся в стіну — підстрибує, у польоті тримає стрибок. other — ввід
## другого героя на кожен крок. Повертає, чи дійшов (стоїть на землі в межах пів одиниці).
static func go(w: Sim, p: Sim.Player, cx: float, ticks: int, other := {}) -> bool:
	for i in ticks:
		var dx := cx - (p.x + p.w / 2)
		if absf(dx) < 0.5 and p.on_ground and absf(p.vx) < 1.0:
			return true
		var mv := clampf(dx / 6.0, -1.0, 1.0) if absf(dx) > 0.3 else 0.0
		var stuck := absf(p.moved_x) < 0.05 and absf(dx) > 4.0
		var inp := [other, other]
		inp[p.id] = {"move_x": mv, "jump": (p.on_ground and stuck) or (not p.on_ground and p.vy < 0.0)}
		w.step(inp)
	return false


## Стрибок з місця з рухом у бік dir (−1, 0, 1): тримає стрибок, поки летить угору, і рух до приземлення (щонайбільше
## ticks кроків). other — ввід другого героя.
static func hop(w: Sim, p: Sim.Player, dir: float, ticks := 90, other := {}) -> void:
	var left := false
	for i in ticks:
		var inp := [other, other]
		inp[p.id] = {"move_x": dir, "jump": p.on_ground and not left or (not p.on_ground and p.vy < 0.0)}
		w.step(inp)
		if not p.on_ground:
			left = true
		elif left:
			break


## n кроків з однаковим вводом (за замовчуванням обидва стоять).
static func run(w: Sim, n: int, inputs: Array = [IDLE, IDLE]) -> void:
	for i in n:
		w.step(inputs)


static func settle(w: Sim, n := 30) -> void:
	run(w, n)


## Ставить тіло центром у cx ногами на bottom (одиниці Sim).
static func place(p: Sim.Body, cx: float, bottom: float) -> void:
	p.x = cx - p.w / 2
	p.y = bottom - p.h - 0.5
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1


## Центр тіла по x у тайлах.
static func cx_tiles(p: Sim.Body) -> float:
	return (p.x + p.w / 2) / T


## Рядок, на верху якого стоять ноги (bottom / TILE).
static func feet_row(p: Sim.Body) -> float:
	return p.bottom() / T
