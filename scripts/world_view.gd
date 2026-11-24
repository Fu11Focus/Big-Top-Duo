class_name WorldView
extends Node2D
## Малює рівень і гравців зі стану симуляції. Поки що прямокутники, спрайти з'являться пізніше.

const TILE := LevelData.TILE
const COLOR_GROUND := Color("3a3f6b")
const COLOR_GRASS := Color("6fd18a")

var sim: Sim
var colors: Array[Color] = []
var active: Array[bool] = [false, false]


func _draw() -> void:
	var level := sim.level
	var cam := get_viewport().get_camera_2d()
	var view_size := get_viewport_rect().size
	var center := cam.get_screen_center_position() if cam else view_size / 2
	var top_left := center - view_size / 2
	var x0 := maxi(0, floori(top_left.x / TILE) - 1)
	var y0 := maxi(0, floori(top_left.y / TILE) - 1)
	var x1 := mini(level.width - 1, ceili((top_left.x + view_size.x) / TILE) + 1)
	var y1 := mini(level.height - 1, ceili((top_left.y + view_size.y) / TILE) + 1)

	for ty in range(y0, y1 + 1):
		for tx in range(x0, x1 + 1):
			if level.tiles[ty * level.width + tx] != 1:
				continue
			var pos := Vector2(tx * TILE, ty * TILE)
			draw_rect(Rect2(pos, Vector2(TILE, TILE)), COLOR_GROUND)
			if ty == 0 or level.tiles[(ty - 1) * level.width + tx] != 1:
				draw_rect(Rect2(pos, Vector2(TILE, 3)), COLOR_GRASS)

	for p in sim.players:
		var c := colors[p.id]
		c.a = 1.0 if active[p.id] else 0.35
		var pos := Vector2(roundf(p.x), roundf(p.y))
		draw_rect(Rect2(pos, Vector2(p.w, p.h)), c)
		var eye_x := pos.x + (5.0 if p.facing > 0 else 1.0)
		var eye := Color(1, 1, 1, c.a)
		draw_rect(Rect2(eye_x, pos.y + 4, 2, 3), eye)
		draw_rect(Rect2(eye_x + 3, pos.y + 4, 2, 3), eye)
