class_name ButtonPrompt
extends Control
## Кнопка-підказка (дизайн-система, компонент ButtonPrompt): значок кнопки геймпада або клавіші й короткий підпис дії
## («Вибрати», «Назад»). Значок відповідає підключеному геймпаду: Xbox і загальний — літери A B X Y, Nintendo — літери
## за позицією, PlayStation — фігури ✕ ○ □ △, намальовані лініями (у шрифтах їх немає). Клавіатура — прямокутна
## клавіша з назвою. Значки монохромні: фірмових кольорів кнопок немає, вони сперечались би з кольорами зон.

enum Glyph { LETTER, CROSS, CIRCLE, SQUARE, TRIANGLE, KEY }

## Фігури PlayStation за позицією кнопки: нижня, права, ліва, верхня.
const PLAYSTATION_SHAPES := {
	JOY_BUTTON_A: Glyph.CROSS,
	JOY_BUTTON_B: Glyph.CIRCLE,
	JOY_BUTTON_X: Glyph.SQUARE,
	JOY_BUTTON_Y: Glyph.TRIANGLE,
}
## Рядок підказок: відступ між сусідніми підказками, px.
const ROW_GAP := UiTokens.SPACE_4

var _glyph := Glyph.LETTER
var _glyph_text := ""
var _label := ""
## Тло клавіші клавіатури (одне на вузол, а не нове щокадру малювання).
var _key_box := StyleBoxFlat.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_key_box.bg_color = UiTokens.BG_200
	_key_box.set_corner_radius_all(UiTokens.RADIUS_SM)
	_key_box.set_border_width_all(UiTokens.PROMPT_RING_WIDTH)
	_key_box.border_color = UiTokens.INK_300
	_key_box.anti_aliasing = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED or what == NOTIFICATION_ENTER_TREE:
		_update_size()


## Значок кнопки геймпада: {"glyph": Glyph, "text": літера (для LETTER)}. label — напис кнопки цієї родини
## геймпадів (InputManager.pad_button_label), family — InputManager.PadFamily.
static func pad_glyph(family: int, button: JoyButton, label: String) -> Dictionary:
	if family == InputManager.PadFamily.PLAYSTATION and PLAYSTATION_SHAPES.has(button):
		return {"glyph": PLAYSTATION_SHAPES[button], "text": ""}
	return {"glyph": Glyph.LETTER, "text": label}


## Значок клавіші клавіатури з назвою (Enter, Space, Backspace).
static func key_glyph(key_name: String) -> Dictionary:
	return {"glyph": Glyph.KEY, "text": key_name}


## Опис підказки дії для рядка (row): кнопка button підключеного геймпада (pad ≥ 0, InputManager.hint_pad) або,
## без геймпада, клавіша key_name. label — уже перекладений підпис дії. device — пристрій, чиї значки показати
## (той, хто відкрив паузу): InputManager.MENU_KEYBOARD — клавіші, "padN" — кнопки цього геймпада; "" — типовий вибір.
static func for_action(input: InputManager, button: JoyButton, key_name: String, label: String,
		device: String = "") -> Dictionary:
	var pad := input.hint_pad()
	if device == InputManager.MENU_KEYBOARD:
		pad = -1
	elif device.begins_with("pad") and Input.get_connected_joypads().has(device.substr(3).to_int()):
		pad = device.substr(3).to_int()
	var out := key_glyph(key_name) if pad < 0 \
			else pad_glyph(input.pad_family(pad), button, input.pad_button_label(pad, button))
	out["label"] = label
	return out


## Рядок підказок із описів [{glyph, text, label}] (label — уже перекладений підпис дії).
static func row(prompts: Array[Dictionary]) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", ROW_GAP)
	fill_row(box, prompts)
	return box


## Замінює підказки в рядку (змінилась мова чи підключили інший геймпад).
static func fill_row(box: HBoxContainer, prompts: Array[Dictionary]) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	for p in prompts:
		var prompt := ButtonPrompt.new()
		prompt.set_prompt(p.glyph, p.text, p.label)
		box.add_child(prompt)


func set_prompt(glyph: Glyph, glyph_text: String, label: String) -> void:
	_glyph = glyph
	_glyph_text = glyph_text
	_label = label
	_update_size()


func glyph() -> Glyph:
	return _glyph


func glyph_text() -> String:
	return _glyph_text


func _glyph_font() -> Font:
	return get_theme_font(&"font", &"Heading")


func _label_font() -> Font:
	return get_theme_font(&"font", &"Hint")


## Розмір значка: коло кнопки або клавіша завширшки з назву.
func _icon_size() -> Vector2:
	if _glyph != Glyph.KEY:
		return Vector2(UiTokens.PROMPT_BUTTON_SIZE, UiTokens.PROMPT_BUTTON_SIZE)
	var text_w := _glyph_font().get_string_size(_glyph_text, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTokens.SIZE_PROMPT_GLYPH).x
	return Vector2(ceilf(text_w) + 2.0 * UiTokens.SPACE_3, UiTokens.PROMPT_KEY_HEIGHT)


func _update_size() -> void:
	if not is_inside_tree():
		return
	var label := _label_font().get_string_size(_label, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTokens.SIZE_HINT)
	var icon := _icon_size()
	custom_minimum_size = Vector2(icon.x + UiTokens.SPACE_2 + ceilf(label.x), maxf(UiTokens.PROMPT_BUTTON_SIZE, label.y))
	queue_redraw()


func _draw() -> void:
	var icon := _icon_size()
	var top := (size.y - icon.y) * 0.5
	var center := Vector2(icon.x * 0.5, size.y * 0.5)
	var font := _glyph_font()
	var text_y := center.y - font.get_height(UiTokens.SIZE_PROMPT_GLYPH) * 0.5 + font.get_ascent(UiTokens.SIZE_PROMPT_GLYPH)
	if _glyph == Glyph.KEY:
		draw_style_box(_key_box, Rect2(0, top, icon.x, icon.y))
		# Нижня «грань» клавіші
		var inset := float(UiTokens.PROMPT_RING_WIDTH)
		draw_rect(Rect2(inset + UiTokens.RADIUS_SM * 0.5, top + icon.y - inset - UiTokens.PROMPT_KEY_EDGE,
				icon.x - 2.0 * inset - UiTokens.RADIUS_SM, UiTokens.PROMPT_KEY_EDGE), UiTokens.BG_300)
		draw_string(font, Vector2(0, text_y - UiTokens.PROMPT_KEY_EDGE * 0.5), _glyph_text, HORIZONTAL_ALIGNMENT_CENTER,
				icon.x, UiTokens.SIZE_PROMPT_GLYPH, UiTokens.INK_100)
	else:
		var radius := UiTokens.PROMPT_BUTTON_SIZE * 0.5
		draw_circle(center, radius, UiTokens.BG_200, true, -1.0, true)
		draw_arc(center, radius - UiTokens.PROMPT_RING_WIDTH * 0.5, 0.0, TAU, 48, UiTokens.INK_300,
				UiTokens.PROMPT_RING_WIDTH, true)
		_draw_shape(center, font, text_y)
	var label_font := _label_font()
	var label_y := size.y * 0.5 - label_font.get_height(UiTokens.SIZE_HINT) * 0.5 + label_font.get_ascent(UiTokens.SIZE_HINT)
	draw_string(label_font, Vector2(icon.x + UiTokens.SPACE_2, label_y), _label, HORIZONTAL_ALIGNMENT_LEFT, -1,
			UiTokens.SIZE_HINT, UiTokens.INK_100)


## Літера або фігура PlayStation у колі кнопки. Фігури — у квадраті PROMPT_SHAPE_SIZE, як у макеті (поле 20 × 20).
func _draw_shape(center: Vector2, font: Font, text_y: float) -> void:
	var s := UiTokens.PROMPT_SHAPE_SIZE / 20.0
	var o := center - Vector2(10, 10) * s
	var ink := UiTokens.INK_100
	var stroke := UiTokens.PROMPT_SHAPE_STROKE
	match _glyph:
		Glyph.LETTER:
			draw_string(font, Vector2(center.x - UiTokens.PROMPT_BUTTON_SIZE * 0.5, text_y), _glyph_text,
					HORIZONTAL_ALIGNMENT_CENTER, UiTokens.PROMPT_BUTTON_SIZE, UiTokens.SIZE_PROMPT_GLYPH, ink)
		Glyph.CROSS:
			draw_line(o + Vector2(4, 4) * s, o + Vector2(16, 16) * s, ink, stroke, true)
			draw_line(o + Vector2(16, 4) * s, o + Vector2(4, 16) * s, ink, stroke, true)
		Glyph.CIRCLE:
			draw_arc(center, 6.5 * s, 0.0, TAU, 40, ink, stroke, true)
		Glyph.SQUARE:
			draw_polyline(PackedVector2Array([o + Vector2(4, 4) * s, o + Vector2(16, 4) * s, o + Vector2(16, 16) * s,
					o + Vector2(4, 16) * s, o + Vector2(4, 4) * s]), ink, stroke, true)
		Glyph.TRIANGLE:
			draw_polyline(PackedVector2Array([o + Vector2(10, 3.5) * s, o + Vector2(17, 16) * s, o + Vector2(3, 16) * s,
					o + Vector2(10, 3.5) * s]), ink, stroke, true)
