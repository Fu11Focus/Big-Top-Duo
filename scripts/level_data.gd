class_name LevelData
extends RefCounted
## Сітка тайлів рівня. TEST_LEVEL — ручна арена для тюнінгу руху (етап 2):
## сходинка 2 тайли (обидва), уступ 3 (легкий), стіна 4 (піраміда), тунель 1 тайл (легкий), прірви 2 і 3,
## паперова стіна-афіша праворуч (розбиває легкий, запущений ударом пузом).
## Символи: # — тверде, P — афіша, 1/2 — спавни. На етапі 4 рівні будуватиме генератор.

const TILE := 16

const EMPTY := 0
const SOLID := 1
## Паперова стіна-афіша: тверда, але розривається, коли в неї влітає запущений герой.
const POSTER := 2

const TEST_LEVEL: PackedStringArray = [
	"############################################################",
	"#..........................................................#",
	"#..........................................................#",
	"#..........................................................#",
	"#..........................................................#",
	"#..........................................................#",
	"#...................####...................................#",
	"#..........................................................#",
	"#.....####..........................#####..................#",
	"#..........................................................#",
	"#.........................####......................#####..#",
	"#...............####......####.........................P...#",
	"#.........####..####......######..########.............P...#",
	"#..1.2....####..####......######.......................P...#",
	"######################..#####################...############",
	"######################..#####################...############",
	"######################..#####################...############",
]

var width := 0
var height := 0
var tiles := PackedByteArray()
var spawns: Array[Vector2] = []


static func parse(rows: PackedStringArray) -> LevelData:
	var lvl := LevelData.new()
	lvl.height = rows.size()
	lvl.width = rows[0].length()
	lvl.tiles.resize(lvl.width * lvl.height)
	lvl.spawns.resize(2)
	for ty in lvl.height:
		for tx in lvl.width:
			var ch := rows[ty][tx]
			if ch == "#":
				lvl.tiles[ty * lvl.width + tx] = SOLID
			elif ch == "P":
				lvl.tiles[ty * lvl.width + tx] = POSTER
			elif ch == "1" or ch == "2":
				lvl.spawns[int(ch) - 1] = Vector2(tx * TILE, ty * TILE) # лівий верхній кут тайла спавну
	return lvl


static func test_level() -> LevelData:
	return parse(TEST_LEVEL)


func solid_at(tx: int, ty: int) -> bool:
	if tx < 0 or tx >= width or ty < 0:
		return true
	if ty >= height:
		return false # знизу прірва
	return tiles[ty * width + tx] != EMPTY


func poster_at(tx: int, ty: int) -> bool:
	if tx < 0 or tx >= width or ty < 0 or ty >= height:
		return false
	return tiles[ty * width + tx] == POSTER


## Прибирає тайл (розірвана афіша). Викликає лише Sim: рівень — частина стану симуляції.
func clear_tile(tx: int, ty: int) -> void:
	tiles[ty * width + tx] = EMPTY
