class_name RoleSelectView
extends Control
## Екран вибору ролі онлайн-сесії (крок 7 P6): дві картки «Важкий» / «Легкий», позначки, хто на якій стоїть і хто
## закріпив, рядок стану й підказка. Лише малює: стан — у NetSession, тексти вже перекладені приходять з main.gd.
## Як і меню паузи, кнопки лише показують стан (без фокусу й миші): підсвічена картка — курсор цього ПК.

## Миша навелась на картку ролі role (Sim.HEAVY / Sim.LIGHT); клік лівою по ній. Що з цим робити, вирішує main.gd
## (курсор і закріплення ролі в NetSession — як ←/→ і A).
signal hovered(role: int)
signal clicked(role: int)

## Ширина вікна, px (екран 1920 × 1080).
const PANEL_WIDTH := 900.0
## Ширина картки ролі, px.
const CARD_WIDTH := 360.0

var _title: Label
var _role_buttons: Array[Button] = []
## Картки ролей цілком (назва й позначки під нею) — зона влучання миші.
var _cards: Array[Control] = []
var _marks: Array[Label] = []
var _status: Label
var _hint: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = UiTokens.SHADOW
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = PANEL_WIDTH
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_4)
	panel.add_child(box)
	_title = Label.new()
	_title.theme_type_variation = &"Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", UiTokens.SPACE_5)
	box.add_child(row)
	for role in 2:
		var card := VBoxContainer.new()
		card.custom_minimum_size.x = CARD_WIDTH
		card.add_theme_constant_override("separation", UiTokens.SPACE_2)
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(card)
		_cards.append(card)
		var b := Button.new()
		b.theme_type_variation = &"MenuItem"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(b)
		_role_buttons.append(b)
		var mark := Label.new()
		mark.theme_type_variation = &"Heading"
		mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		mark.custom_minimum_size.y = UiTokens.SIZE_HEADING * 2 # порожня позначка не стискає картку
		mark.add_theme_color_override("font_color",
				UiTokens.hero_text(UiTokens.HERO_HEAVY if role == Sim.HEAVY else UiTokens.HERO_LIGHT))
		card.add_child(mark)
		_marks.append(mark)
	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	_hint = Label.new()
	_hint.theme_type_variation = &"Caption"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_hint)
	visible = false


func _input(event: InputEvent) -> void:
	var kind := MenuPointer.kind(event)
	if kind == MenuPointer.Kind.NONE or not is_visible_in_tree():
		return
	var role := MenuPointer.index_at(_cards, (event as InputEventMouse).position)
	if role < 0:
		return
	if kind == MenuPointer.Kind.CLICK:
		clicked.emit(role)
	else:
		hovered.emit(role)


## Прямокутник картки ролі на екрані (для тестів).
func card_rect(role: int) -> Rect2:
	return _cards[role].get_global_rect()


## Незмінні тексти (уже перекладені): заголовок, назви ролей у порядку слотів Sim, підказка.
func set_texts(title: String, role_names: Array[String], hint: String) -> void:
	_title.text = title
	for i in _role_buttons.size():
		_role_buttons[i].text = role_names[i]
	_hint.text = hint


## Стан: роль під курсором цього ПК (−1 — ролі ще не обирають), позначки під кожною роллю, рядок стану.
## dim_roles — картки неактивні (ще з'єднуємось).
func show_state(cursor: int, marks: Array[String], status: String, dim_roles: bool) -> void:
	for i in _role_buttons.size():
		_role_buttons[i].button_pressed = i == cursor
		_role_buttons[i].modulate.a = UiTokens.INACTIVE_ALPHA if dim_roles else 1.0
		_marks[i].text = marks[i]
	_status.text = status
