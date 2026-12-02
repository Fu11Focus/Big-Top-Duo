class_name GameCamera
extends Camera2D
## Спільна камера на обох героїв із динамічним зумом (етап 7). Суто рендер: читає позиції
## героїв, які їй передає main.gd, і нічого не змінює в Sim, тож детермінізм не зачіпає.
##
## Як працює:
## - ціль (compute_target, чиста функція): рамка навколо героїв, яких стежимо, має влізти
##   в екран без полів (MARGIN_*); зум найбільший, що це дозволяє, у межах [ZOOM_MIN, ZOOM_MAX];
##   центр — середина рамки з легким зсувом у бік руху (look-ahead), притиснутий до меж кімнати;
## - плавність (follow): позиція й зум тягнуться до цілі експоненційно, зум повільніше;
##   наближення має гістерезис, тож дрібні рухи не змушують камеру «дихати»;
## - якщо герої розійшлися далі, ніж уміщає ZOOM_MIN, камера тримається середини, а героя
##   поза кадром показує EdgeMarkers (offscreen_marker, чиста функція).
## Усі відстані — у пікселях світу (одиниці Sim × PX_PER_UNIT), поля й відступи — в пікселях екрана.

## Найближчий зум (герої поруч): у скільки разів більше, ніж базовий масштаб (30 × 17 тайлів
## на екрані). 1.8 — важкий займає ≈1/8 висоти екрана, як на style frames.
const ZOOM_MAX := 1.8
## Найдальший зум: трохи далі за базовий масштаб, щоб графова кімната з підвалом (GraphGenerator.MAX_ROWS = 20 рядків:
## колосники, манеж, підвал) уміщалася в кадр по висоті цілком: 1080 / (20 × 64) ≈ 0.84. Тайл тоді ≈54 px на екрані
## 1080p (замість 64). Далі — індикатор героя на краю екрана.
const ZOOM_MIN := 0.84
## Поле від героїв до лівого/правого краю екрана, px екрана (≈3 тайли при базовому масштабі).
const MARGIN_X := 192.0
## Поле від героїв до верхнього краю, px екрана: більше, бо вгорі слоти гравців і тости.
const MARGIN_TOP := 208.0
## Поле від героїв до нижнього краю, px екрана: рядок допомоги внизу.
const MARGIN_BOTTOM := 144.0
## Наскільки далеко вперед (по горизонталі) камера заглядає в бік руху: швидкість × цей час, с.
const LOOKAHEAD_TIME := 0.3
## Найбільший зсув look-ahead, px світу (≈1.25 тайла): камера лише трохи «веде» вперед.
const LOOKAHEAD_MAX := 80.0
## Look-ahead не виштовхує героїв ближче за стільки px екрана до краю кадру.
const LOOKAHEAD_EDGE_KEEP := 96.0
## Як швидко камера доганяє героїв по горизонталі (1/с; більше — жорсткіше).
const POS_SMOOTH_X := 6.0
## Як швидко камера доганяє героїв по вертикалі: м'якше, щоб стрибки не смикали кадр.
const POS_SMOOTH_Y := 3.5
## Як швидко змінюється сам look-ahead (1/с): розворот героя не смикає камеру.
const LOOKAHEAD_SMOOTH := 2.5
## Як швидко камера віддаляється, коли герої розходяться (1/с).
const ZOOM_OUT_SMOOTH := 3.0
## Як швидко камера наближається, коли герої зійшлися (1/с): повільно, без ривків.
const ZOOM_IN_SMOOTH := 1.0
## Гістерезис наближення: камера наближається, лише коли можна наблизитись щонайменше на стільки.
## Віддаляється одразу — герої не мають виходити з кадру.
const ZOOM_HYSTERESIS := 0.12
## Аварійне віддалення: навіть під час плавного зуму герої не підходять до краю ближче
## за цю частку полів (швидкий ривок не виносить героя з кадру).
const EMERGENCY_MARGIN_SHARE := 0.4

## Поточна ціль зуму з гістерезисом (до неї плавно тягнеться zoom).
var _held_zoom := ZOOM_MAX
## Згладжений look-ahead, px світу.
var _look := Vector2.ZERO
## Згладжений центр кадру до притискання до меж кімнати, px світу.
var _center := Vector2.ZERO


func _init() -> void:
	position_smoothing_enabled = false # згладжуємо самі: позицію й зум узгоджено


## Одразу стає на героїв без пролітання (нова кімната, старт).
## screen — розмір екрана (px), room — розмір кімнати (px світу).
func snap(boxes: Array[Rect2], room: Vector2, screen: Vector2) -> void:
	var t := compute_target(boxes, Vector2.ZERO, room, screen)
	_held_zoom = t.zoom
	_look = Vector2.ZERO
	_center = t.center
	zoom = Vector2(t.zoom, t.zoom)
	position = t.center


## Плавно веде камеру за героями. velocity — середня швидкість героїв, яких стежимо, px світу/с.
func follow(boxes: Array[Rect2], velocity: Vector2, room: Vector2, screen: Vector2, delta: float) -> void:
	var look_goal := Vector2(clampf(velocity.x * LOOKAHEAD_TIME, -LOOKAHEAD_MAX, LOOKAHEAD_MAX), 0.0)
	_look = _look.lerp(look_goal, _blend(LOOKAHEAD_SMOOTH, delta))
	var t := compute_target(boxes, _look, room, screen)
	var goal_zoom: float = t.zoom
	if goal_zoom < _held_zoom or goal_zoom > _held_zoom + ZOOM_HYSTERESIS or goal_zoom >= ZOOM_MAX:
		_held_zoom = goal_zoom
	var z := zoom.x
	z = lerpf(z, _held_zoom, _blend(ZOOM_OUT_SMOOTH if _held_zoom < z else ZOOM_IN_SMOOTH, delta))
	z = minf(z, maxf(ZOOM_MIN, fit_zoom(boxes, screen, EMERGENCY_MARGIN_SHARE)))
	zoom = Vector2(z, z)
	# Центр рахуємо під поточний зум (а не цільовий), щоб поля були правильні вже зараз
	var goal := compute_center(boxes, _look, z, screen)
	_center.x = lerpf(_center.x, goal.x, _blend(POS_SMOOTH_X, delta))
	_center.y = lerpf(_center.y, goal.y, _blend(POS_SMOOTH_Y, delta))
	position = clamp_center(_center, z, room, screen)


## Трясіння в пікселях екрана (зсув не залежить від зуму).
func shake(amount: Vector2) -> void:
	offset = amount / zoom.x


## Частка шляху до цілі за кадр для експоненційного згладжування (не залежить від FPS).
static func _blend(rate: float, delta: float) -> float:
	return 1.0 - exp(-rate * delta)


## Рамка, що охоплює всі прямокутники героїв.
static func bounds(boxes: Array[Rect2]) -> Rect2:
	var r := boxes[0]
	for b in boxes:
		r = r.merge(b)
	return r


## Найбільший зум, за якого рамка героїв влазить в екран із полями (частка margin_share від MARGIN_*).
## Без обмеження ZOOM_MIN/ZOOM_MAX.
static func fit_zoom(boxes: Array[Rect2], screen: Vector2, margin_share := 1.0) -> float:
	var box := bounds(boxes)
	var avail := Vector2(screen.x - 2.0 * MARGIN_X * margin_share,
			screen.y - (MARGIN_TOP + MARGIN_BOTTOM) * margin_share)
	var z := INF
	if box.size.x > 0.0:
		z = minf(z, avail.x / box.size.x)
	if box.size.y > 0.0:
		z = minf(z, avail.y / box.size.y)
	return z


## Центр кадру для заданого зуму: середина рамки героїв (з урахуванням нерівних полів угорі
## й унизу) плюс look-ahead, але так, щоб look-ahead не виштовхнув героїв за край.
static func compute_center(boxes: Array[Rect2], look: Vector2, z: float, screen: Vector2) -> Vector2:
	var box := bounds(boxes)
	# Рамка героїв стоїть посередині безпечної області: поле вгорі більше, тож трохи нижче центру екрана
	var base := box.get_center() - Vector2(0.0, (MARGIN_TOP - MARGIN_BOTTOM) / 2.0) / z
	var center := base + look
	var half := screen / (2.0 * z) - Vector2(LOOKAHEAD_EDGE_KEEP, LOOKAHEAD_EDGE_KEEP) / z
	for a in 2:
		var lo := box.end[a] - half[a]
		var hi := box.position[a] + half[a]
		center[a] = clampf(center[a], minf(lo, base[a]), maxf(hi, base[a]))
	return center


## Ціль камери: { center: Vector2, zoom: float }. Чиста функція (тестується в tests/test_camera.gd).
## boxes — прямокутники героїв, яких стежимо (px світу), look — зсув look-ahead,
## room — розмір кімнати (px світу), screen — розмір екрана (px).
static func compute_target(boxes: Array[Rect2], look: Vector2, room: Vector2, screen: Vector2) -> Dictionary:
	var z := clampf(fit_zoom(boxes, screen), ZOOM_MIN, ZOOM_MAX)
	var center := clamp_center(compute_center(boxes, look, z, screen), z, room, screen)
	return {"center": center, "zoom": z}


## Притискає центр до меж кімнати: кадр не показує поза кімнатою. Якщо кімната по осі менша
## за кадр при цьому зумі — центруємо її.
static func clamp_center(center: Vector2, z: float, room: Vector2, screen: Vector2) -> Vector2:
	var half := screen / (2.0 * z)
	var c := center
	for a in 2:
		if room[a] <= half[a] * 2.0:
			c[a] = room[a] / 2.0
		else:
			c[a] = clampf(c[a], half[a], room[a] - half[a])
	return c


## Видимий прямокутник світу (px світу) для центру й зуму.
static func visible_rect(center: Vector2, z: float, screen: Vector2) -> Rect2:
	var size := screen / z
	return Rect2(center - size / 2.0, size)


## Індикатор героя поза кадром. point — центр героя (px світу), area — де на екрані можна
## малювати індикатор (px екрана, з відступами від країв і HUD).
## Повертає {} якщо герой у кадрі, інакше { pos: точка на краю area (px екрана),
## dir: одиничний напрям до героя, distance: відстань від краю кадру до героя, px світу }.
static func offscreen_marker(point: Vector2, center: Vector2, z: float, screen: Vector2, area: Rect2) -> Dictionary:
	var s := (point - center) * z + screen / 2.0
	if Rect2(Vector2.ZERO, screen).has_point(s):
		return {}
	var mid := area.get_center()
	var d := s - mid
	var t := INF
	for a in 2:
		if absf(d[a]) > 0.0001:
			var edge := (area.end[a] if d[a] > 0.0 else area.position[a]) - mid[a]
			t = minf(t, edge / d[a])
	var vis := visible_rect(center, z, screen)
	var nearest := Vector2(clampf(point.x, vis.position.x, vis.end.x), clampf(point.y, vis.position.y, vis.end.y))
	return {"pos": mid + d * t, "dir": d.normalized(), "distance": point.distance_to(nearest)}
