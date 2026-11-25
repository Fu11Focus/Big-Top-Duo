class_name HoldIndicator
extends Control
## Індикатор утримання кнопки в HUD: кільце, що заповнюється, і підпис поруч.
## Суто рендер: progress виставляє main.gd з InputManager.restart_progress().

## Радіус кільця, px.
const RING_RADIUS := 22.0
## Товщина кільця, px.
const RING_WIDTH := 7.0
## Скільки відрізків у повному колі: плавність дуги.
const RING_SEGMENTS := 48
## Відстань між кільцем і підписом, px.
const LABEL_GAP := UiTokens.SPACE_3
## Висота рядка індикатора, px (кільце з контуром + запас).
const ROW_HEIGHT := 64.0

## Заповнення 0..1. При 0 індикатор схований.
var progress := 0.0:
	set(value):
		progress = clampf(value, 0.0, 1.0)
		visible = progress > 0.0
		queue_redraw()

var _label: Label


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(0.0, ROW_HEIGHT)
	_label = Label.new()
	_label.theme_type_variation = &"HudSlot"
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.position = Vector2(2.0 * RING_RADIUS + LABEL_GAP, 0.0)
	_label.size = Vector2(0.0, ROW_HEIGHT)
	add_child(_label)
	visible = false


## Підпис біля кільця (уже перекладений текст).
func set_text(text: String) -> void:
	_label.text = text
	_label.reset_size()
	_label.size.y = ROW_HEIGHT
	custom_minimum_size.x = _label.position.x + _label.size.x
	size = custom_minimum_size


func _draw() -> void:
	var center := Vector2(RING_RADIUS, ROW_HEIGHT * 0.5)
	# Темна підкладка й порожня доріжка — кільце читається на будь-якому фоні
	draw_arc(center, RING_RADIUS, 0.0, TAU, RING_SEGMENTS, UiTokens.SHADOW, RING_WIDTH + UiTokens.TEXT_OUTLINE_THIN, true)
	draw_arc(center, RING_RADIUS, 0.0, TAU, RING_SEGMENTS, UiTokens.BG_300, RING_WIDTH, true)
	if progress > 0.0:
		# Заповнення від верхньої точки за годинниковою стрілкою
		var start := -PI * 0.5
		var points := maxi(2, int(ceil(RING_SEGMENTS * progress)) + 1)
		draw_arc(center, RING_RADIUS, start, start + TAU * progress, points, UiTokens.AMBER, RING_WIDTH, true)
