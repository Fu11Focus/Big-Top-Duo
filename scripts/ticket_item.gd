class_name TicketItem
extends Control
## Пункт меню «Квиток» (дизайн-система, компонент MenuItem): квиток із півкруглими вирізами з боків, ліворуч корінець
## із номером пункту за пунктирною лінією відриву, далі назва. Стани: звичайний; у фокусі (заливка кольором фокусу,
## нахил, зсув праворуч, сяйво); натиснутий (корінець «відривається»); недоступний (тьмяний, праворуч пояснення).
## Довга назва переноситься, квиток росте у висоту.
##
## Лише малює: який пункт у фокусі, натиснутий чи недоступний, вирішує логіка меню (MainMenu, RoomMenu), а View
## передає сюди. Фокус Godot і мишу не використовує. Нахил і зсув — лише в малюванні: прямокутник вузла стоїть на
## місці, тож миша влучає в незсунутий рядок і фокус не «тікає» з-під курсора.

## На скільки трикутників ділиться чверть кола сяйва довкола кута квитка.
const GLOW_FAN_STEPS := 9

## Найменший знаменник бісектриси в offset_outline: гостріший кут зсувається не далі, ніж учетверо від заданого.
const MITER_MIN := 0.25

## «Менше руху» (UiMotion.reduced, налаштування гравця): без нахилу, зсуву й відриву корінця — лише зміна кольору;
## натиснутий квиток замість відриву корінця на мить світлішає (UiTokens.TICKET_PRESS_FLASH).

var _number := 1
var _text := ""
var _reason := ""
var _disabled := false
var _font_size := UiTokens.SIZE_MENU_ITEM
var _width := 0.0
var _focused := false
var _accent := UiTokens.AMBER
var _glow := UiTokens.GLOW_AMBER
var _torn := false
## Плавні частки станів 0..1: фокус (із «перескоком» трохи за 1) і відрив корінця.
var _focus_t := 0.0
var _tear_t := 0.0
var _focus_tween: Tween
var _tear_tween: Tween


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED or what == NOTIFICATION_ENTER_TREE:
		_update_size()
	elif what == NOTIFICATION_TRANSLATION_CHANGED:
		queue_redraw() # знак номера на корінці — з перекладу


## Вміст: номер на корінці, назва (вже перекладена), пояснення праворуч і чи пункт недоступний.
func set_content(number: int, text: String, reason: String = "", disabled: bool = false) -> void:
	if number == _number and text == _text and reason == _reason and disabled == _disabled:
		return
	_number = number
	_text = text
	_reason = reason
	_disabled = disabled
	_update_size()


## Ширина квитка, px (усі квитки одного меню — однакові) і кегль назви.
func set_ticket_size(width: float, font_size: int = UiTokens.SIZE_MENU_ITEM) -> void:
	_width = width
	_font_size = font_size
	_update_size()


## Фокус: курсор меню на цьому пункті. accent і glow — колір фокусу й сяйва (бурштин або колір героя гравця).
func set_focused(on: bool, accent: Color = UiTokens.AMBER, glow: Color = UiTokens.GLOW_AMBER) -> void:
	if accent != _accent or glow != _glow:
		_accent = accent
		_glow = glow
		queue_redraw()
	if on == _focused:
		return
	_focused = on
	_update_z()
	_focus_tween = _animate(_focus_tween, "_focus_t", 1.0 if on else 0.0, UiTokens.TICKET_FOCUS_TIME, Tween.TRANS_BACK)
	queue_redraw()


## Натиснутий: корінець відривається (і повертається, якщо пункт лишився на екрані).
func set_torn(on: bool) -> void:
	if on == _torn:
		return
	_torn = on
	_update_z()
	_tear_tween = _animate(_tear_tween, "_tear_t", 1.0 if on else 0.0, UiTokens.TICKET_TEAR_TIME, Tween.TRANS_QUAD)
	queue_redraw()


## Миттєво доводить анімації фокусу й відриву до кінця (меню щойно відкрили: гравець має бачити готовий стан,
## а не як корінець прилітає назад із минулого разу).
func snap() -> void:
	if _focus_tween != null:
		_focus_tween.kill()
		_focus_tween = null
	if _tear_tween != null:
		_tear_tween.kill()
		_tear_tween = null
	_focus_t = 1.0 if _focused else 0.0
	_tear_t = 1.0 if _torn else 0.0
	queue_redraw()


## Миттєво скидає квиток у звичайний стан: без фокусу, корінець на місці, без анімації (меню закрили).
func reset() -> void:
	_focused = false
	_torn = false
	_update_z()
	snap()


## Колір фокусу для слота героя (Sim.HEAVY / Sim.LIGHT); інше — бурштин (меню не належить жодному гравцю).
static func slot_accent(slot: int) -> Color:
	match slot:
		0:
			return UiTokens.HERO_HEAVY
		1:
			return UiTokens.HERO_LIGHT
	return UiTokens.AMBER


## Сяйво фокусу для слота героя: той самий колір, прозорість як у бурштинового сяйва.
static func slot_glow(slot: int) -> Color:
	match slot:
		0:
			return Color(UiTokens.HERO_HEAVY, UiTokens.GLOW_AMBER.a)
		1:
			return UiTokens.GLOW_TEAL
	return UiTokens.GLOW_AMBER


func is_focused() -> bool:
	return _focused


func is_torn() -> bool:
	return _torn


## Колір фокусу, яким зараз малюється квиток (для тестів і View).
func accent() -> Color:
	return _accent


## Частки анімацій 0..1 (для тестів): наскільки квиток уже нахилено у фокус і наскільки відірвано корінець.
func focus_amount() -> float:
	return _focus_t


func tear_amount() -> float:
	return _tear_t


## Ширина, що лишається назві пункту, px (для тестів і розкладки).
func label_width() -> float:
	return _label_width()


## Кольори, якими малюється квиток зараз (для тестів): заливка, назва й пояснення недоступного пункту.
## Недоступний квиток тьмяніє (заливка, корінець, назва), а пояснення лишається читабельним.
func fill_color() -> Color:
	var fill := _accent if _focused else UiTokens.BG_200
	if _torn and UiMotion.reduced:
		# «Менше руху»: корінець не відривається, натискання видно спалахом — квиток на мить світлішає
		fill = fill.lerp(UiTokens.INK_100, UiTokens.TICKET_PRESS_FLASH)
	return _dimmed(fill)


func ink_color() -> Color:
	return _dimmed(UiTokens.BG_000 if _focused else UiTokens.INK_200)


## Напис праворуч: пояснення недоступного пункту або значення налаштування. На квитку у фокусі — кольором назви
## (на заливці фокусу сірий не читається).
func reason_color() -> Color:
	return UiTokens.BG_000 if _focused else UiTokens.INK_300


func _dimmed(color: Color) -> Color:
	return Color(color, color.a * UiTokens.INACTIVE_ALPHA) if _disabled else color


## Квиток у фокусі або натиснутий малюється поверх сусідів: нахилені кути й сяйво не ховаються під наступний квиток.
func _update_z() -> void:
	z_index = 1 if _focused or _torn else 0


func _animate(old: Tween, property: String, target: float, seconds: float, trans: Tween.TransitionType) -> Tween:
	if old != null:
		old.kill()
	if not is_inside_tree() or UiMotion.reduced:
		set(property, target)
		return null
	var tween := create_tween()
	tween.tween_method(func(v: float) -> void:
		set(property, v)
		queue_redraw(), float(get(property)), target, seconds).set_trans(trans).set_ease(Tween.EASE_OUT)
	return tween


func _title_font() -> Font:
	return get_theme_font(&"font", &"MenuItem")


func _stub_font() -> Font:
	return get_theme_font(&"font", &"HudSlot")


func _reason_font() -> Font:
	return get_theme_font(&"font", &"Caption")


## Де починається назва (за корінцем і лінією відриву), px від лівого краю.
func _label_left() -> float:
	return _perf_x() + UiTokens.TICKET_PERF_WIDTH + UiTokens.SPACE_3


## Лінія відриву: x її лівого краю.
func _perf_x() -> float:
	return UiTokens.SPACE_3 + UiTokens.TICKET_STUB_WIDTH + UiTokens.SPACE_2


## Ширина тексту пояснення, px: якщо воно цілим уміщається в один рядок поруч із назвою — його ширина; інакше не
## більша за TICKET_REASON_MAX_SHARE ширини квитка (довше переноситься). Якщо через
## пояснення назва пункту перестала б уміщатись в один рядок, пояснення звужується (і переноситься саме), щоб назва
## лишилась цілою, а квиток — тієї ж висоти, що сусідні; вужчим за своє найдовше слово воно не стає.
func _reason_text_width() -> float:
	if _reason == "":
		return 0.0
	var font := _reason_font()
	var one_line := font.get_string_size(_reason, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTokens.SIZE_CAPTION).x
	var limit := minf(one_line, _width * UiTokens.TICKET_REASON_MAX_SHARE)
	var title := _title_font().get_string_size(_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x
	var room := _width - _label_left() - UiTokens.SPACE_4 - UiTokens.SPACE_3 - ceilf(title)
	# Коротке пояснення з кількох слів («запустіть Steam») трохи ширше за частку квитка, але поруч із назвою в
	# один рядок уміщається цілком: тоді не переносимо. Частка обмежує лише те, що цілим не влазить
	if one_line <= floorf(room):
		return ceilf(one_line)
	if room < limit:
		var word := 0.0
		for part in _reason.split(" ", false):
			word = maxf(word, font.get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTokens.SIZE_CAPTION).x)
		if floorf(room) >= word + 1.0:
			limit = floorf(room)
	return ceilf(limit)


func _reason_size() -> Vector2:
	if _reason == "":
		return Vector2.ZERO
	return _reason_font().get_multiline_string_size(_reason, HORIZONTAL_ALIGNMENT_RIGHT, _reason_text_width(),
			UiTokens.SIZE_CAPTION)


## Місце, яке пояснення забирає в назви: його текст і відступ від назви.
func _reason_width() -> float:
	if _reason == "":
		return 0.0
	return _reason_text_width() + UiTokens.SPACE_3


func _label_width() -> float:
	return maxf(1.0, _width - _label_left() - UiTokens.SPACE_4 - _reason_width())


func _label_size() -> Vector2:
	return _title_font().get_multiline_string_size(_text, HORIZONTAL_ALIGNMENT_LEFT, _label_width(), _font_size)


## Розмір квитка: задана ширина; висота — за назвою (переноситься на кілька рядків), не нижча за корінець.
func _update_size() -> void:
	if _width <= 0.0 or not is_inside_tree():
		return
	var stub_h := _stub_font().get_height(UiTokens.SIZE_TICKET_SIGN) + _stub_font().get_height(UiTokens.SIZE_TICKET_NUMBER)
	var h := maxf(maxf(_label_size().y, stub_h), _reason_size().y) + 2.0 * UiTokens.TICKET_PAD_V
	custom_minimum_size = Vector2(_width, ceilf(h))
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	var motion := 0.0 if UiMotion.reduced else _focus_t
	var tear := 0.0 if UiMotion.reduced else _tear_t
	var pivot := size * 0.5
	var angle := deg_to_rad(UiTokens.TICKET_FOCUS_TILT) * motion
	var whole := Transform2D().translated(-pivot).rotated(angle) \
			.translated(pivot + Vector2(UiTokens.TICKET_FOCUS_SHIFT * motion, 0.0))
	draw_set_transform_matrix(whole)
	var fill := fill_color()
	var ink := ink_color()
	var stub_ink := _dimmed(UiTokens.BG_000 if _focused else UiTokens.INK_300)
	var perf := _dimmed(UiTokens.BG_000 if _focused else UiTokens.BG_300)
	var perf_x := _perf_x()
	if _focused:
		# Сяйво довкола квитка; коли корінець відірвано — лише довкола правої частини, що лишилась на місці
		var glow_left := perf_x + UiTokens.TICKET_PERF_WIDTH if tear > 0.0 else 0.0
		_draw_glow(Rect2(glow_left, 0.0, w - glow_left, h), tear <= 0.0, true)
	var stub_xf := whole
	if tear <= 0.0:
		_draw_smooth_polygon(shape(Rect2(0, 0, w, h), true, true), fill)
		# Пунктир лінії відриву
		var mid_x := perf_x + UiTokens.TICKET_PERF_WIDTH * 0.5
		var half_w := UiTokens.TICKET_PERF_WIDTH * 0.5
		var dashes := dash_spans(UiTokens.SPACE_2, h - UiTokens.SPACE_2, UiTokens.TICKET_PERF_DASH)
		for i in range(0, dashes.size(), 2):
			_draw_smooth_polygon(PackedVector2Array([Vector2(mid_x - half_w, dashes[i]),
					Vector2(mid_x + half_w, dashes[i]), Vector2(mid_x + half_w, dashes[i + 1]),
					Vector2(mid_x - half_w, dashes[i + 1])]), perf)
	else:
		# Корінець відірвано: квиток — права частина, корінець відсунуто ліворуч із зазором і повернуто
		var cut := perf_x + UiTokens.TICKET_PERF_WIDTH
		_draw_smooth_polygon(shape(Rect2(cut, 0, w - cut, h), false, true), fill)
		var stub_pivot := Vector2(cut * 0.5, h * 0.5)
		var offset := Vector2(-UiTokens.TICKET_TEAR_GAP, 0.0) + UiTokens.TICKET_TEAR_SHIFT
		stub_xf = whole * Transform2D().translated(-stub_pivot).rotated(deg_to_rad(UiTokens.TICKET_TEAR_TILT) * tear) \
				.translated(stub_pivot + offset * tear)
		draw_set_transform_matrix(stub_xf)
		_draw_smooth_polygon(shape(Rect2(0, 0, cut, h), true, false), fill)
	# Корінець: «№» і номер під ним, по центру
	draw_set_transform_matrix(stub_xf)
	var stub_font := _stub_font()
	var sign_h := stub_font.get_height(UiTokens.SIZE_TICKET_SIGN)
	var number_h := stub_font.get_height(UiTokens.SIZE_TICKET_NUMBER)
	var top := (h - sign_h - number_h) * 0.5
	var stub_left := float(UiTokens.SPACE_3)
	draw_string(stub_font, Vector2(stub_left, top + stub_font.get_ascent(UiTokens.SIZE_TICKET_SIGN)),
			tr("ui.ticket.number_sign"),
			HORIZONTAL_ALIGNMENT_CENTER, UiTokens.TICKET_STUB_WIDTH, UiTokens.SIZE_TICKET_SIGN, stub_ink)
	draw_string(stub_font, Vector2(stub_left, top + sign_h + stub_font.get_ascent(UiTokens.SIZE_TICKET_NUMBER)),
			"%02d" % _number, HORIZONTAL_ALIGNMENT_CENTER, UiTokens.TICKET_STUB_WIDTH, UiTokens.SIZE_TICKET_NUMBER, stub_ink)
	# Назва (переноситься) і пояснення недоступного пункту праворуч
	draw_set_transform_matrix(whole)
	var font := _title_font()
	var label := _label_size()
	draw_multiline_string(font, Vector2(_label_left(), (h - label.y) * 0.5 + font.get_ascent(_font_size)), _text,
			HORIZONTAL_ALIGNMENT_LEFT, _label_width(), _font_size, -1, ink)
	if _reason != "":
		var reason_font := _reason_font()
		var reason_w := _reason_text_width()
		draw_multiline_string(reason_font, Vector2(w - UiTokens.SPACE_4 - reason_w,
				(h - _reason_size().y) * 0.5 + reason_font.get_ascent(UiTokens.SIZE_CAPTION)), _reason,
				HORIZONTAL_ALIGNMENT_RIGHT, reason_w, UiTokens.SIZE_CAPTION, -1, reason_color())
	draw_set_transform_matrix(Transform2D())


## Контур квитка в прямокутнику rect: півкруглий виріз посередині лівого та/або правого боку.
static func shape(rect: Rect2, left_cut: bool, right_cut: bool) -> PackedVector2Array:
	var r := minf(UiTokens.TICKET_CUT_RADIUS, rect.size.y * 0.5)
	var mid := rect.position.y + rect.size.y * 0.5
	var points := PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y)])
	if right_cut:
		_arc(points, Vector2(rect.end.x, mid), r, -PI * 0.5, -PI * 1.5)
	points.append(rect.end)
	points.append(Vector2(rect.position.x, rect.end.y))
	if left_cut:
		_arc(points, Vector2(rect.position.x, mid), r, PI * 0.5, -PI * 0.5)
	return points


static func _arc(points: PackedVector2Array, center: Vector2, radius: float, from: float, to: float) -> void:
	const STEPS := 24
	for i in STEPS + 1:
		var a := lerpf(from, to, float(i) / STEPS)
		points.append(center + Vector2(cos(a), sin(a)) * radius)


## Штрихи пунктиру між from і to (пари «початок, кінець»): штрих і проміжок завдовжки dash, перший і останній штрихи
## впираються в кінці відрізка — та сама розкладка, що в draw_dashed_line із вирівнюванням.
static func dash_spans(from: float, to: float, dash: float) -> PackedFloat32Array:
	var length := to - from
	if dash <= 0.0 or length < dash:
		return PackedFloat32Array([from, to]) if length > 0.0 else PackedFloat32Array()
	var steps := ceili(length / dash)
	if steps % 2 == 0:
		steps -= 1
	var start := from + (length - steps * dash) * 0.5
	var spans := PackedFloat32Array()
	for i in range(0, steps, 2):
		spans.append(from if i == 0 else start + i * dash)
		spans.append(to if i == steps - 1 else start + (i + 1) * dash)
	return spans


## Контур points (за годинниковою стрілкою на екрані, як у shape), зсунутий на distance назовні (від'ємне —
## всередину): кожна вершина їде вздовж бісектриси так, щоб обидва її ребра відійшли рівно на distance.
static func offset_outline(points: PackedVector2Array, distance: float) -> PackedVector2Array:
	var count := points.size()
	var result := PackedVector2Array()
	result.resize(count)
	for i in count:
		var point := points[i]
		# Найближчі сусіди, що не збігаються з вершиною (виріз на всю висоту дає подвійні точки)
		var before := point
		var after := point
		for k in range(1, count):
			before = points[(i - k + count) % count]
			if not before.is_equal_approx(point):
				break
		for k in range(1, count):
			after = points[(i + k) % count]
			if not after.is_equal_approx(point):
				break
		var dir_in := (point - before).normalized()
		var dir_out := (after - point).normalized()
		var normal_in := Vector2(dir_in.y, -dir_in.x)
		var normal_out := Vector2(dir_out.y, -dir_out.x)
		# На дуже гострому куті бісектриса тікала б у нескінченність: обмежуємо
		var miter := (normal_in + normal_out) / maxf(1.0 + normal_in.dot(normal_out), MITER_MIN)
		result[i] = point + miter * distance
	return result


## Скільки одиниць малювання квитка припадає на один піксель екрана (вікно розтягує гру, меню може масштабувати вузол).
func _pixel_size() -> float:
	if not is_inside_tree():
		return 1.0
	var scale_now := (get_viewport().get_final_transform() * get_global_transform_with_canvas()).get_scale()
	var s := minf(absf(scale_now.x), absf(scale_now.y))
	return 1.0 / s if s > 0.001 else 1.0


## Залитий багатокутник із гладким краєм. Рендерер Compatibility не згладжує 2D (MSAA 2D у ньому не працює), тож
## згладжуємо самі: довкола контуру йде смужка завширшки в піксель екрана, де колір плавно сходить у прозорий.
## Смужка лежить порівну по обидва боки справжнього краю і не перекриває заливку — розмір квитка не міняється,
## а напівпрозорий (недоступний) квиток не дістає темнішої облямівки.
func _draw_smooth_polygon(points: PackedVector2Array, color: Color) -> void:
	var half := _pixel_size() * 0.5
	var inner := offset_outline(points, -half)
	var indices := Geometry2D.triangulate_polygon(inner)
	if indices.is_empty():
		draw_colored_polygon(points, color)
		return
	var count := points.size()
	var vertices := inner.duplicate()
	vertices.append_array(offset_outline(points, half))
	var colors := PackedColorArray()
	colors.resize(count * 2)
	var clear := Color(color, 0.0)
	for i in count:
		colors[i] = color
		colors[count + i] = clear
	for i in count:
		var j := (i + 1) % count
		indices.append_array(PackedInt32Array([i, count + i, count + j, i, count + j, j]))
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), indices, vertices, colors)


## Сяйво довкола квитка з вирізами: сітка трикутників, де сила сяйва в кожній точці — 1 на краю квитка і спадає
## до 0 на відстані glow_size від нього. Іде за справжнім контуром: у вирізі сяйво світить від дуги всередину отвору
## (посередині отвору слабше), а не лишає темну пляму. Повертає points, alphas (сила 0..1) та indices.
static func glow_mesh(rect: Rect2, left_cut: bool, right_cut: bool, glow_size: float) -> Dictionary:
	var points := PackedVector2Array()
	var alphas := PackedFloat32Array()
	var indices := PackedInt32Array()
	var top_right := Vector2(rect.end.x, rect.position.y)
	var bottom_left := Vector2(rect.position.x, rect.end.y)
	_glow_quad(points, alphas, indices, rect.position, top_right, Vector2.UP, glow_size)
	_glow_quad(points, alphas, indices, bottom_left, rect.end, Vector2.DOWN, glow_size)
	_glow_fan(points, alphas, indices, rect.position, Vector2.LEFT, Vector2.UP, glow_size, 0.0)
	_glow_fan(points, alphas, indices, top_right, Vector2.RIGHT, Vector2.UP, glow_size, 0.0)
	_glow_fan(points, alphas, indices, rect.end, Vector2.RIGHT, Vector2.DOWN, glow_size, 0.0)
	_glow_fan(points, alphas, indices, bottom_left, Vector2.LEFT, Vector2.DOWN, glow_size, 0.0)
	_glow_side(points, alphas, indices, rect, false, left_cut, glow_size)
	_glow_side(points, alphas, indices, rect, true, right_cut, glow_size)
	return {"points": points, "alphas": alphas, "indices": indices}


## Сяйво вздовж лівого чи правого боку квитка; з вирізом — ще й в отворі та перед ним.
static func _glow_side(points: PackedVector2Array, alphas: PackedFloat32Array, indices: PackedInt32Array, rect: Rect2,
		right: bool, cut: bool, glow_size: float) -> void:
	var x := rect.end.x if right else rect.position.x
	var normal := Vector2.RIGHT if right else Vector2.LEFT
	var top := Vector2(x, rect.position.y)
	var bottom := Vector2(x, rect.end.y)
	if not cut:
		_glow_quad(points, alphas, indices, top, bottom, normal, glow_size)
		return
	var r := minf(UiTokens.TICKET_CUT_RADIUS, rect.size.y * 0.5)
	var center := Vector2(x, rect.position.y + rect.size.y * 0.5)
	var upper := center + Vector2.UP * r
	var lower := center + Vector2.DOWN * r
	_glow_quad(points, alphas, indices, top, upper, normal, glow_size)
	_glow_quad(points, alphas, indices, lower, bottom, normal, glow_size)
	# Перед отвором найближчий край квитка — кути виріза: два віяла, що сходяться посередині отвору
	_glow_fan(points, alphas, indices, upper, normal, Vector2.DOWN, glow_size, r)
	_glow_fan(points, alphas, indices, lower, normal, Vector2.UP, glow_size, r)
	# В отворі сяйво йде від дуги до центру
	var first := points.size()
	points.append(center)
	alphas.append(clampf(1.0 - r / glow_size, 0.0, 1.0))
	if right:
		_arc(points, center, r, -PI * 0.5, -PI * 1.5)
	else:
		_arc(points, center, r, PI * 0.5, -PI * 0.5)
	for i in range(first + 1, points.size()):
		alphas.append(1.0)
		if i + 1 < points.size():
			indices.append_array(PackedInt32Array([first, i, i + 1]))


## Смуга сяйва вздовж прямого краю from–to: повна сила на краю, нуль на відстані glow_size у бік normal.
static func _glow_quad(points: PackedVector2Array, alphas: PackedFloat32Array, indices: PackedInt32Array,
		from: Vector2, to: Vector2, normal: Vector2, glow_size: float) -> void:
	var first := points.size()
	points.append_array(PackedVector2Array([from, to, to + normal * glow_size, from + normal * glow_size]))
	alphas.append_array(PackedFloat32Array([1.0, 1.0, 0.0, 0.0]))
	indices.append_array(PackedInt32Array([first, first + 1, first + 2, first, first + 2, first + 3]))


## Чверть кола сяйва довкола кута center: від напрямку dir_from до dir_to. clip > 0 обрізає віяло на відстані clip
## у бік dir_to (половина отвору виріза: далі ближчий уже другий його кут).
static func _glow_fan(points: PackedVector2Array, alphas: PackedFloat32Array, indices: PackedInt32Array,
		center: Vector2, dir_from: Vector2, dir_to: Vector2, glow_size: float, clip: float) -> void:
	var first := points.size()
	points.append(center)
	alphas.append(1.0)
	for k in GLOW_FAN_STEPS + 1:
		var angle := PI * 0.5 * k / GLOW_FAN_STEPS
		var reach := glow_size
		if clip > 0.0 and sin(angle) * glow_size > clip:
			reach = clip / sin(angle)
		points.append(center + (dir_from * cos(angle) + dir_to * sin(angle)) * reach)
		alphas.append(1.0 - reach / glow_size)
		if k > 0:
			indices.append_array(PackedInt32Array([first, first + k, first + k + 1]))


func _draw_glow(rect: Rect2, left_cut: bool, right_cut: bool) -> void:
	var mesh := glow_mesh(rect, left_cut, right_cut, UiTokens.TICKET_GLOW_SIZE)
	var alphas: PackedFloat32Array = mesh["alphas"]
	var colors := PackedColorArray()
	colors.resize(alphas.size())
	for i in alphas.size():
		colors[i] = Color(_glow, _glow.a * alphas[i])
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), mesh["indices"], mesh["points"], colors)
