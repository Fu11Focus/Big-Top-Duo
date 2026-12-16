class_name RoomMenuView
extends Control
## Малює меню паузи й список кімнат (стан — у RoomMenu, тексти вже перекладені приходять з main.gd).
## Пункти — квитки (TicketItem): вони лише показують стан, фокус Godot не використовуємо, курсором керує RoomMenu
## (геймпад першим). У списку кімнат на корінці квитка — номер кімнати в грі. Унизу — кнопки-підказки (ButtonPrompt).

## Миша навелась на пункт index поточної сторінки (пункт паузи чи кімната); клік лівою по ньому. Логіка — RoomMenu.
signal hovered(index: int)
signal clicked(index: int)

## Ширина вікна меню, px (екран 1920 × 1080): квиток, з обох боків місце на сяйво й зсув фокусу, смуга прокрутки
## списку кімнат і відступи вікна. Вужче — список кімнат розпирав би вікно, і воно «стрибало» б між сторінками.
const PANEL_WIDTH := 848.0
## Ширина квитка паузи й квитка кімнати, px: вужчі за вікно, щоб квитку у фокусі було куди зсунутись.
const ITEM_WIDTH := 700.0
## Висота видимої частини списку кімнат, px: близько 9 рядків, решта прокручується за курсором.
const LIST_HEIGHT := 660.0
## На скільки px прокручує список кімнат один «клац» коліщатка миші (близько двох рядків).
const WHEEL_STEP := 120

var _title: Label
var _pause_box: VBoxContainer
var _pause_tickets: Array[Control] = []
var _scroll: ScrollContainer
var _list: VBoxContainer
var _room_tickets: Array[Control] = []
var _prompts: HBoxContainer
var _pause_title := ""
var _pause_items: Array[String] = []
var _confirm_text := ""
var _rooms_title := ""
var _shown_page := -1
var _shown_cursor := -1
## Колір фокусу й сяйва: бурштин або колір героя гравця, що відкрив паузу (set_focus_slot).
var _accent := UiTokens.AMBER
var _glow := UiTokens.GLOW_AMBER
## Курсор списку кімнат щойно перевела миша: список за ним не прокручуємо (інакше він тікав би з-під миші).
## Живе рівно до найближчого show_menu.
var _pointer_moved := false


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
	_pause_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(_pause_box)
	for i in RoomMenu.PAUSE_KEYS.size():
		var t := _ticket(UiTokens.SIZE_MENU_ITEM)
		_pause_box.add_child(t)
		_pause_tickets.append(t)
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size.y = LIST_HEIGHT
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_scroll)
	# Поля довкола списку: вікно прокрутки обрізає вміст, а квитку у фокусі потрібне місце на зсув і сяйво
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Квитки кімнат стоять врівень із квитками паузи (по центру вікна): праворуч від них поле й смуга прокрутки,
	# ліворуч — поле такої самої сумарної ширини
	var side := UiTokens.TICKET_GLOW_SIZE + UiTokens.TICKET_FOCUS_SHIFT
	var bar := int(_scroll.get_v_scroll_bar().get_combined_minimum_size().x)
	margin.add_theme_constant_override("margin_left", side + bar)
	margin.add_theme_constant_override("margin_right", side)
	margin.add_theme_constant_override("margin_top", UiTokens.TICKET_GLOW_SIZE)
	margin.add_theme_constant_override("margin_bottom", UiTokens.TICKET_GLOW_SIZE)
	_scroll.add_child(margin)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	margin.add_child(_list)
	_prompts = ButtonPrompt.row([])
	_prompts.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(_prompts)
	visible = false


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var rooms := _scroll.visible
	var wheel := event as InputEventMouseButton
	if rooms and wheel != null and wheel.pressed \
			and (wheel.button_index == MOUSE_BUTTON_WHEEL_UP or wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		_scroll.scroll_vertical += WHEEL_STEP if wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN else -WHEEL_STEP
		return
	var kind := MenuPointer.kind(event)
	if kind == MenuPointer.Kind.NONE:
		return
	var point := (event as InputEventMouse).position
	var index := MenuPointer.index_at(_room_tickets, point, _scroll.get_global_rect()) if rooms \
			else MenuPointer.index_at(_pause_tickets, point)
	if index < 0:
		return
	# Лише коли миша справді переводить курсор на інший пункт: над поточним вона нічого не змінює,
	# і наступний крок геймпада має прокрутити список як завжди
	_pointer_moved = rooms and index != _shown_cursor
	if kind == MenuPointer.Kind.CLICK:
		clicked.emit(index)
	else:
		hovered.emit(index)


## Тексти меню (уже перекладені): назви пунктів паузи, заголовки сторінок, кнопки-підказки (описи для
## ButtonPrompt.row); confirm_text — напис на пункті, що чекає підтвердження другим натисканням.
func set_texts(pause_title: String, rooms_title: String, pause_items: Array[String], prompts: Array[Dictionary],
		confirm_text: String) -> void:
	_pause_title = pause_title
	_rooms_title = rooms_title
	_pause_items = pause_items.duplicate()
	_confirm_text = confirm_text
	ButtonPrompt.fill_row(_prompts, prompts)
	_shown_page = -1


## Список кімнат: назви кімнат (номер — на корінці квитка) і назва блоку кожної (заголовок блоку з'являється там,
## де блок змінюється).
func set_rooms(items: Array[String], blocks: Array[String]) -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_room_tickets.clear()
	var last_block := ""
	for i in items.size():
		if blocks[i] != last_block:
			last_block = blocks[i]
			var header := Label.new()
			header.theme_type_variation = &"Heading"
			header.text = last_block
			header.add_theme_color_override("font_color", UiTokens.GOLD)
			_list.add_child(header)
		var t := _ticket(UiTokens.SIZE_HEADING)
		t.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN # лівий край заданий полем: не залежить від смуги прокрутки
		t.set_content(i + 1, items[i])
		_list.add_child(t)
		_room_tickets.append(t)
	_shown_page = -1


## Чиїм кольором підсвічувати фокус: слот героя (Sim.HEAVY / Sim.LIGHT) або −1 — бурштин (RoomMenu.focus_slot).
func set_focus_slot(slot: int) -> void:
	_accent = TicketItem.slot_accent(slot)
	_glow = TicketItem.slot_glow(slot)


## Показує стан меню: сторінку, квиток у фокусі, відрив корінця натиснутого; список прокручується за курсором.
func show_menu(menu: RoomMenu) -> void:
	var by_pointer := _pointer_moved
	_pointer_moved = false
	# Керування й налаштування — окремі екрани (ControlsView, SettingsScreen) на місці цього вікна: тут нічого не показуємо
	var shown := menu.is_open() and not menu.in_subpage()
	var opening := not visible and shown
	var closing := visible and not menu.is_open()
	visible = shown
	if not visible:
		_shown_page = -1
		if closing:
			# Наступного разу меню відкриється з чистого стану: без корінця, що прилітає назад, і переходу фокусу
			for t in _pause_tickets:
				(t as TicketItem).reset()
			for t in _room_tickets:
				(t as TicketItem).reset()
		return
	var rooms := menu.page == RoomMenu.Page.ROOMS
	var cursor := menu.room_cursor if rooms else menu.pause_cursor
	var moved := menu.page != _shown_page or cursor != _shown_cursor
	_shown_page = menu.page
	_shown_cursor = cursor
	_title.text = _rooms_title if rooms else _pause_title
	_pause_box.visible = not rooms
	_scroll.visible = rooms
	for i in _pause_tickets.size():
		var t := pause_ticket(i)
		t.set_content(menu.number(i), _confirm_text if i == menu.armed else _pause_items[i])
		t.set_focused(not rooms and i == menu.pause_cursor, _accent, _glow)
		t.set_torn(not rooms and i == menu.pressed_item)
		if opening:
			t.snap()
	for i in _room_tickets.size():
		var t := room_ticket(i)
		t.set_focused(rooms and i == menu.room_cursor, _accent, _glow)
		t.set_torn(rooms and i == menu.pressed_item)
	if rooms and moved and menu.room_cursor < _room_tickets.size() and not by_pointer:
		_follow.call_deferred(_room_tickets[menu.room_cursor])


## Квиток пункту паузи index і квиток кімнати index.
func pause_ticket(index: int) -> TicketItem:
	return _pause_tickets[index] as TicketItem


func room_ticket(index: int) -> TicketItem:
	return _room_tickets[index] as TicketItem


## Наскільки прокручено список кімнат, px (для тестів).
func scroll_offset() -> int:
	return _scroll.scroll_vertical


## Прямокутник вікна прокрутки списку кімнат на екрані.
func list_rect() -> Rect2:
	return _scroll.get_global_rect()


## Прокручує список так, щоб пункт під курсором стояв посередині (після розкладки кадру): видно сусідів згори й знизу.
func _follow(target: Control) -> void:
	if is_instance_valid(target):
		var y := target.global_position.y - _list.get_parent_control().global_position.y
		_scroll.scroll_vertical = int(y + target.size.y * 0.5 - _scroll.size.y * 0.5)


func _ticket(font_size: int) -> TicketItem:
	var t := TicketItem.new()
	t.set_ticket_size(ITEM_WIDTH, font_size)
	t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return t
