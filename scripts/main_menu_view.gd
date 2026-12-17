class_name MainMenuView
extends Control
## Малює головне меню (стан — у MainMenu, тексти вже перекладені приходять з app.gd): назва гри, пункти-«квитки»
## (TicketItem), кнопки-підказки (ButtonPrompt) й версія внизу. Квитки лише показують стан: фокус Godot не
## використовуємо, курсором керує MainMenu (геймпад першим). Мишу перекладаємо в індекси пунктів (MenuPointer) і
## віддаємо сигналами — логіка в MainMenu.

## Миша навелась на пункт index (справжній рух миші).
signal hovered(index: int)
## Клік лівою по пункту index.
signal clicked(index: int)

## Наскільки затемнено арену за меню (0 — не затемнено, 1 — суцільне тло): пункти мають читатися, а арена — вгадуватися.
const DIM_ALPHA := 0.5
## Відступ колонки меню від правого краю екрана, px (екран 1920 × 1080): ліву половину лишаємо сцені з героями.
const COLUMN_RIGHT := 150.0
## Ширина пункту-квитка, px (усі квитки меню однакові; довга назва переноситься). Не вужче 584: стільки треба,
## щоб «Грати онлайн» і причина «запустіть Steam» стали в один рядок (вужчий квиток переносить причину на два).
const ITEM_WIDTH := 592.0

var _title: Label
var _items_box: VBoxContainer
var _tickets: Array[Control] = []
var _prompts: HBoxContainer
var _version: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = Color(UiTokens.BG_000, DIM_ALPHA)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	column.offset_right = -COLUMN_RIGHT
	column.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", UiTokens.SPACE_6)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(column)
	_title = Label.new()
	_title.theme_type_variation = &"Logo"
	column.add_child(_title)
	_items_box = VBoxContainer.new()
	_items_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_items_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_items_box)

	_prompts = ButtonPrompt.row([])
	_prompts.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_prompts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompts.offset_left = UiTokens.SPACE_6
	_prompts.offset_bottom = -UiTokens.SPACE_6
	add_child(_prompts)
	_version = Label.new()
	_version.theme_type_variation = &"HudHelp"
	_version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_version.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_version.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_version.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_version.offset_right = -UiTokens.SPACE_6
	_version.offset_bottom = -UiTokens.SPACE_6
	add_child(_version)


func _input(event: InputEvent) -> void:
	var kind := MenuPointer.kind(event)
	if kind == MenuPointer.Kind.NONE or not is_visible_in_tree():
		return
	var index := MenuPointer.index_at(_tickets, (event as InputEventMouse).position)
	if index < 0:
		return
	if kind == MenuPointer.Kind.CLICK:
		clicked.emit(index)
	else:
		hovered.emit(index)


## Тексти меню (уже перекладені): назва гри; пункти згори донизу — {number, text, reason, disabled} (reason —
## пояснення недоступного пункту); кнопки-підказки (описи для ButtonPrompt.row); версія ("" — не показувати).
func set_texts(title: String, items: Array[Dictionary], prompts: Array[Dictionary], version: String) -> void:
	_title.text = title
	ButtonPrompt.fill_row(_prompts, prompts)
	_version.text = version
	_version.visible = version != ""
	if items.size() != _tickets.size():
		_rebuild(items.size())
	for i in items.size():
		var item := items[i]
		ticket(i).set_content(item.number, item.text, item.get("reason", ""), item.get("disabled", false))


## Показує стан меню: квиток під курсором у фокусі (рівно один), у вибраного відривається корінець.
func show_menu(menu: MainMenu) -> void:
	for i in _tickets.size():
		ticket(i).set_focused(i == menu.cursor)
		ticket(i).set_torn(i == menu.chosen)


## Квиток пункту index.
func ticket(index: int) -> TicketItem:
	return _tickets[index] as TicketItem


func _rebuild(count: int) -> void:
	for c in _items_box.get_children():
		_items_box.remove_child(c)
		c.queue_free()
	_tickets.clear()
	for i in count:
		var t := TicketItem.new()
		t.set_ticket_size(ITEM_WIDTH)
		t.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_items_box.add_child(t)
		_tickets.append(t)
