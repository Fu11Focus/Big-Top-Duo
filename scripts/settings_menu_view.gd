class_name SettingsMenuView
extends Control
## Малює екран налаштувань (стан — у SettingsMenu, тексти вже перекладені приходять із SettingsScreen): заголовок,
## пункти-«квитки» (TicketItem) зі значенням праворуч («Українська», «Увімк.»), кнопки-підказки (ButtonPrompt).
## Квитки лише показують стан: фокус Godot не використовуємо, курсором керує SettingsMenu (геймпад першим). Мишу
## перекладаємо в індекси пунктів (MenuPointer) і віддаємо сигналами; клік по підказці «Назад» — те саме, що B.
##
## Дві розкладки одного екрана (in_panel, задати до входу в дерево): з головного меню — колонка праворуч поверх арени,
## там само, де пункти головного меню й екрана «Грати онлайн»; з паузи — вікно по центру поверх гри, як меню паузи.

## Миша навелась на пункт index (справжній рух миші); клік лівою по ньому.
signal hovered(index: int)
signal clicked(index: int)
## Клік лівою по кнопці-підказці «Назад».
signal back_clicked

## Розкладка паузи: вікно по центру (false — колонка головного меню).
var in_panel := false
var _title: Label
var _items_box: VBoxContainer
var _tickets: Array[Control] = []
var _prompts: HBoxContainer
## Індекс підказки «Назад» у рядку підказок (−1 — такої немає).
var _back_prompt := -1
## Колір фокусу й сяйва: бурштин або колір героя гравця, що відкрив паузу (set_focus_slot).
var _accent := UiTokens.AMBER
var _glow := UiTokens.GLOW_AMBER
## Щойно показано: квитки одразу в готовому стані, без переходу фокусу.
var _fresh := true


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = UiTokens.SHADOW if in_panel else Color(UiTokens.BG_000, MainMenuView.DIM_ALPHA)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_title = Label.new()
	_title.theme_type_variation = &"Title"
	_items_box = VBoxContainer.new()
	_items_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_items_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompts = ButtonPrompt.row([])
	if in_panel:
		var center := CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(center)
		var panel := PanelContainer.new()
		panel.custom_minimum_size.x = RoomMenuView.PANEL_WIDTH
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		center.add_child(panel)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", UiTokens.SPACE_3)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(box)
		_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(_title)
		box.add_child(_items_box)
		_prompts.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_child(_prompts)
		return
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	column.offset_right = -MainMenuView.COLUMN_RIGHT
	column.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", UiTokens.SPACE_6)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(column)
	_title.custom_minimum_size.x = MainMenuView.ITEM_WIDTH
	column.add_child(_title)
	column.add_child(_items_box)
	_prompts.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_prompts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompts.offset_left = UiTokens.SPACE_6
	_prompts.offset_bottom = -UiTokens.SPACE_6
	add_child(_prompts)


func _input(event: InputEvent) -> void:
	var kind := MenuPointer.kind(event)
	if kind == MenuPointer.Kind.NONE or not is_visible_in_tree():
		return
	var point := (event as InputEventMouse).position
	if kind == MenuPointer.Kind.CLICK and back_prompt_rect().has_point(point):
		back_clicked.emit()
		return
	var index := MenuPointer.index_at(_tickets, point)
	if index < 0:
		return
	if kind == MenuPointer.Kind.CLICK:
		clicked.emit(index)
	else:
		hovered.emit(index)


## Вміст екрана (тексти вже перекладені): {title, logo (назва гри з головного меню — лише щоб колонка стояла там
## само, де в ньому), items: [{number, text, value}] (value — поточне значення праворуч, "" — без нього),
## prompts: [опис ButtonPrompt із полем action: "confirm" | "back"]}.
func set_model(model: Dictionary) -> void:
	_title.text = model.title
	if not in_panel:
		# Колонка головного меню завширшки з назву гри, квитки стоять по її лівому краю: лишаємо їх на тому самому місці
		var logo_width := get_theme_font(&"font", &"Logo").get_string_size(String(model.get("logo", "")),
				HORIZONTAL_ALIGNMENT_LEFT, -1, get_theme_font_size(&"font_size", &"Logo")).x
		_title.custom_minimum_size.x = maxf(MainMenuView.ITEM_WIDTH, ceilf(logo_width))
	var prompts: Array[Dictionary] = []
	prompts.assign(model.prompts)
	ButtonPrompt.fill_row(_prompts, prompts)
	_back_prompt = -1
	for i in prompts.size():
		if prompts[i].get("action", "") == "back":
			_back_prompt = i
	var items: Array = model.items
	if items.size() != _tickets.size():
		_rebuild(items.size())
	for i in items.size():
		var item: Dictionary = items[i]
		ticket(i).set_content(item.number, item.text, item.get("value", ""))


## Чиїм кольором підсвічувати фокус: слот героя (Sim.HEAVY / Sim.LIGHT) або −1 — бурштин (RoomMenu.focus_slot).
func set_focus_slot(slot: int) -> void:
	_accent = TicketItem.slot_accent(slot)
	_glow = TicketItem.slot_glow(slot)


## Екран щойно показано знову: квитки без слідів минулого разу (корінець на місці, фокус без переходу).
func reset() -> void:
	_fresh = true
	for t in _tickets:
		(t as TicketItem).reset()


## Показує стан меню: квиток під курсором у фокусі (рівно один), у натиснутого відривається корінець.
func show_menu(menu: SettingsMenu) -> void:
	for i in _tickets.size():
		ticket(i).set_focused(i == menu.cursor, _accent, _glow)
		ticket(i).set_torn(i == menu.pressed_item)
		if _fresh:
			ticket(i).snap()
	_fresh = false


## Квиток пункту index.
func ticket(index: int) -> TicketItem:
	return _tickets[index] as TicketItem


func ticket_count() -> int:
	return _tickets.size()


## Текст заголовка, що зараз на екрані (для тестів).
func title_text() -> String:
	return _title.text


## Прямокутник кнопки-підказки «Назад» на екрані (без площі — підказки немає).
func back_prompt_rect() -> Rect2:
	if _back_prompt < 0 or _back_prompt >= _prompts.get_child_count():
		return Rect2()
	return (_prompts.get_child(_back_prompt) as Control).get_global_rect()


func _rebuild(count: int) -> void:
	for c in _items_box.get_children():
		_items_box.remove_child(c)
		c.queue_free()
	_tickets.clear()
	for i in count:
		var t := TicketItem.new()
		t.set_ticket_size(RoomMenuView.ITEM_WIDTH if in_panel else MainMenuView.ITEM_WIDTH)
		t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if in_panel else Control.SIZE_SHRINK_BEGIN
		_items_box.add_child(t)
		_tickets.append(t)
	_fresh = true
