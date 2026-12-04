class_name RoomMenuView
extends Control
## Малює меню паузи й список кімнат (стан — у RoomMenu, тексти вже перекладені приходять з main.gd).
## Кнопки лише показують стан: фокус Godot і мишу не використовуємо, курсором керує RoomMenu (геймпад першим),
## тож підсвічений пункт — це натиснута toggle-кнопка зі стилем MenuItem.

## Ширина вікна меню, px (екран 1920 × 1080).
const PANEL_WIDTH := 820.0
## Висота видимої частини списку кімнат, px: близько 10 рядків, решта прокручується за курсором.
const LIST_HEIGHT := 660.0

var _title: Label
var _pause_box: VBoxContainer
var _pause_buttons: Array[Button] = []
var _scroll: ScrollContainer
var _list: VBoxContainer
var _room_buttons: Array[Button] = []
var _hint: Label
var _pause_title := ""
var _rooms_title := ""
var _shown_page := -1
var _shown_cursor := -1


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
	box.add_theme_constant_override("separation", UiTokens.SPACE_3)
	panel.add_child(box)
	_title = Label.new()
	_title.theme_type_variation = &"Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_pause_box = VBoxContainer.new()
	_pause_box.add_theme_constant_override("separation", UiTokens.SPACE_3)
	box.add_child(_pause_box)
	for i in RoomMenu.PAUSE_KEYS.size():
		var b := _item_button()
		_pause_box.add_child(b)
		_pause_buttons.append(b)
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size.y = LIST_HEIGHT
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_scroll.add_child(_list)
	_hint = Label.new()
	_hint.theme_type_variation = &"Caption"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_hint)
	visible = false


## Тексти меню (уже перекладені): назви пунктів паузи, заголовки сторінок, підказка.
func set_texts(pause_title: String, rooms_title: String, pause_items: Array[String], hint: String) -> void:
	_pause_title = pause_title
	_rooms_title = rooms_title
	for i in _pause_buttons.size():
		_pause_buttons[i].text = pause_items[i]
	_hint.text = hint
	_shown_page = -1


## Список кімнат: підписи пунктів і назва блоку кожного (заголовок блоку з'являється там, де блок змінюється).
func set_rooms(items: Array[String], blocks: Array[String]) -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_room_buttons.clear()
	var last_block := ""
	for i in items.size():
		if blocks[i] != last_block:
			last_block = blocks[i]
			var header := Label.new()
			header.theme_type_variation = &"Heading"
			header.text = last_block
			header.add_theme_color_override("font_color", UiTokens.GOLD)
			_list.add_child(header)
		var b := _item_button()
		b.text = items[i]
		b.add_theme_font_size_override("font_size", UiTokens.SIZE_HEADING)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_list.add_child(b)
		_room_buttons.append(b)
	_shown_page = -1


## Показує стан меню: сторінку й підсвічений пункт; список прокручується за курсором.
func show_menu(menu: RoomMenu) -> void:
	visible = menu.is_open()
	if not visible:
		_shown_page = -1
		return
	var rooms := menu.page == RoomMenu.Page.ROOMS
	var cursor := menu.room_cursor if rooms else menu.pause_cursor
	if menu.page == _shown_page and cursor == _shown_cursor:
		return
	_shown_page = menu.page
	_shown_cursor = cursor
	_title.text = _rooms_title if rooms else _pause_title
	_pause_box.visible = not rooms
	_scroll.visible = rooms
	for i in _pause_buttons.size():
		_pause_buttons[i].button_pressed = not rooms and i == menu.pause_cursor
	for i in _room_buttons.size():
		_room_buttons[i].button_pressed = rooms and i == menu.room_cursor
	if rooms and menu.room_cursor < _room_buttons.size():
		_follow.call_deferred(_room_buttons[menu.room_cursor])


## Прокручує список так, щоб пункт під курсором стояв посередині (після розкладки кадру): видно сусідів згори й знизу.
func _follow(target: Control) -> void:
	if is_instance_valid(target):
		_scroll.scroll_vertical = int(target.position.y + target.size.y * 0.5 - _scroll.size.y * 0.5)


## Пункт меню «квиток»: натиснутий стан = підсвічений курсором; без фокусу й миші.
func _item_button() -> Button:
	var b := Button.new()
	b.theme_type_variation = &"MenuItem"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return b
