class_name EdgeMarkers
extends Control
## Індикатори героїв поза кадром (HUD-шар): стрілка кольору героя на краю екрана, що дивиться
## в його бік. Чим далі герой, тим менша й прозоріша стрілка. Позиції рахує
## GameCamera.offscreen_marker; цей вузол лише малює. Суто рендер.

## Відступ індикатора від лівого/правого краю екрана, px: безпечна зона, як у HUD.
const INSET_X := UiTokens.SPACE_6
## Відступ від верхнього краю, px: нижче слотів гравців.
const INSET_TOP := 128.0
## Відступ від нижнього краю, px: вище рядка допомоги.
const INSET_BOTTOM := 96.0
## Довжина стрілки (від основи до вістря), px, коли герой щойно вийшов за кадр.
const ARROW_LENGTH := 44.0
## Ширина основи стрілки, px.
const ARROW_WIDTH := 40.0
## Радіус кружечка кольору героя біля основи стрілки, px.
const DOT_RADIUS := 13.0
## Товщина темного контуру, px: стрілка читається на будь-якому фоні.
const OUTLINE := 4.0
## На якій відстані за кадром (px світу) стрілка стає найменшою (≈12 тайлів).
const FAR_DISTANCE := 768.0
## Найменший розмір стрілки (частка), коли герой дуже далеко.
const FAR_SCALE := 0.65

## Поточні індикатори: { pos, dir, distance, color }.
var _markers: Array[Dictionary] = []


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Де можна малювати індикатори на екрані розміром screen.
static func area(screen: Vector2) -> Rect2:
	return Rect2(INSET_X, INSET_TOP, screen.x - 2.0 * INSET_X, screen.y - INSET_TOP - INSET_BOTTOM)


## points — центри героїв (px світу), яких стежимо; colors — їхні кольори.
func update_markers(points: Array[Vector2], colors: Array[Color], cam: GameCamera) -> void:
	var screen := get_viewport_rect().size
	var zone := area(screen)
	_markers.clear()
	for i in points.size():
		var m := GameCamera.offscreen_marker(points[i], cam.position, cam.zoom.x, screen, zone)
		if not m.is_empty():
			m.color = colors[i]
			_markers.append(m)
	queue_redraw()


func _draw() -> void:
	for m in _markers:
		var dir: Vector2 = m.dir
		var far := clampf(float(m.distance) / FAR_DISTANCE, 0.0, 1.0)
		var k := lerpf(1.0, FAR_SCALE, far)
		var color: Color = m.color
		# Вістря на краю області, тіло стрілки — всередину екрана
		var tip: Vector2 = m.pos
		var base := tip - dir * ARROW_LENGTH * k
		var side := dir.orthogonal() * ARROW_WIDTH * k / 2.0
		var tri := PackedVector2Array([tip, base + side, base - side])
		var dot := base - dir * DOT_RADIUS * k * 0.6
		var shadow := UiTokens.SHADOW
		draw_circle(dot, DOT_RADIUS * k + OUTLINE, shadow)
		draw_colored_polygon(_grow(tri, OUTLINE), shadow)
		draw_colored_polygon(tri, color)
		draw_circle(dot, DOT_RADIUS * k, color.lightened(UiTokens.HERO_TEXT_LIGHTEN))


## Трикутник, розширений від свого центру на d px (контур).
static func _grow(tri: PackedVector2Array, d: float) -> PackedVector2Array:
	var c := (tri[0] + tri[1] + tri[2]) / 3.0
	var out := PackedVector2Array()
	for p in tri:
		out.append(p + (p - c).normalized() * d * 1.6)
	return out
