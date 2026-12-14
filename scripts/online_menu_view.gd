class_name OnlineMenuView
extends Control
## Малює екран «Грати онлайн» (стан — в OnlineMenu, тексти вже перекладені приходять з app.gd): заголовок сторінки,
## рядок стану (чекаємо друга, запрошення, помилка), пункти-«квитки» (TicketItem; на сторінці друзів — список із
## прокруткою за курсором), кнопки-підказки (ButtonPrompt) внизу. Стоїть там само, де колонка головного меню, поверх
## тієї ж арени (MenuBackdrop). Квитки лише показують стан: фокус Godot не використовуємо, курсором керує OnlineMenu
## (геймпад першим). Мишу перекладаємо в індекси пунктів (MenuPointer) і віддаємо сигналами; клік по підказці
## «Назад» — те саме, що B.

## Миша навелась на пункт index (справжній рух миші); клік лівою по ньому.
signal hovered(index: int)
signal clicked(index: int)
## Клік лівою по кнопці-підказці «Назад».
signal back_clicked

## Найбільша висота видимої частини списку пунктів, px (екран 1920 × 1080): близько шести друзів, решта
## прокручується за курсором.
const LIST_MAX_HEIGHT := 520.0
## На скільки px прокручує список один «клац» коліщатка миші (близько півтора рядка).
const WHEEL_STEP := 120

## Шапка (заголовок і рядок стану) з полями з боків; її найменша ширина тримає колонку там, де вона в головному меню.
var _head: MarginContainer
var _title: Label
var _status: Label
var _scroll: ScrollContainer
var _margin: MarginContainer
var _list: VBoxContainer
var _tickets: Array[Control] = []
var _prompts: HBoxContainer
## Індекс підказки «Назад» у рядку підказок (−1 — такої немає).
var _back_prompt := -1
## Відбиток показаної моделі: однакову вдруге не розкладаємо.
var _model_hash := 0
var _shown_page := -1
var _shown_cursor := -1
## Курсор щойно перевела миша: список за ним не прокручуємо (інакше він тікав би з-під миші).
var _pointer_moved := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = Color(UiTokens.BG_000, MainMenuView.DIM_ALPHA)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	# Поля довкола квитків: вікно прокрутки обрізає вміст, а квитку у фокусі потрібне місце на зсув і сяйво.
	# Заголовок і рядок стану мають той самий лівий відступ, щоб стояти врівень із квитками.
	var side := UiTokens.TICKET_GLOW_SIZE + UiTokens.TICKET_FOCUS_SHIFT
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	column.offset_right = -(MainMenuView.COLUMN_RIGHT - side)
	column.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", UiTokens.SPACE_3)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(column)
	_head = MarginContainer.new()
	_head.add_theme_constant_override("margin_left", side)
	_head.add_theme_constant_override("margin_right", side)
	_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_head)
	var head_box := VBoxContainer.new()
	head_box.add_theme_constant_override("separation", UiTokens.SPACE_3)
	head_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_head.add_child(head_box)
	_title = Label.new()
	_title.theme_type_variation = &"Title"
	_title.custom_minimum_size.x = MainMenuView.ITEM_WIDTH
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head_box.add_child(_title)
	_status = Label.new()
	_status.custom_minimum_size.x = MainMenuView.ITEM_WIDTH
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head_box.add_child(_status)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_scroll)
	_margin = MarginContainer.new()
	_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_margin.add_theme_constant_override("margin_left", side)
	_margin.add_theme_constant_override("margin_right", side)
	_margin.add_theme_constant_override("margin_top", UiTokens.TICKET_GLOW_SIZE)
	_margin.add_theme_constant_override("margin_bottom", UiTokens.TICKET_GLOW_SIZE)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.add_child(_margin)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(_list)

	_prompts = ButtonPrompt.row([])
	_prompts.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_prompts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompts.offset_left = UiTokens.SPACE_6
	_prompts.offset_bottom = -UiTokens.SPACE_6
	add_child(_prompts)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var wheel := event as InputEventMouseButton
	if wheel != null and wheel.pressed \
			and (wheel.button_index == MOUSE_BUTTON_WHEEL_UP or wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		_scroll.scroll_vertical += WHEEL_STEP if wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN else -WHEEL_STEP
		return
	var kind := MenuPointer.kind(event)
	if kind == MenuPointer.Kind.NONE:
		return
	var point := (event as InputEventMouse).position
	if kind == MenuPointer.Kind.CLICK and _back_prompt >= 0 and _back_prompt < _prompts.get_child_count() \
			and (_prompts.get_child(_back_prompt) as Control).get_global_rect().has_point(point):
		back_clicked.emit()
		return
	var index := MenuPointer.index_at(_tickets, point, _scroll.get_global_rect())
	if index < 0:
		return
	_pointer_moved = index != _shown_cursor
	if kind == MenuPointer.Kind.CLICK:
		clicked.emit(index)
	else:
		hovered.emit(index)


## Вміст сторінки (тексти вже перекладені): {page: OnlineMenu.Page, title, logo (назва гри з головного меню — лише
## для вирівнювання колонки з ним), status ("" — без рядка стану), items:
## [{number, text, reason}], compact (bool: дрібніші квитки — список друзів), prompts: [опис ButtonPrompt із полем
## action: "confirm" | "back"]}. Однакову модель удруге не розкладає, тож можна подавати щокадру.
func set_model(model: Dictionary) -> void:
	var model_hash := model.hash()
	if model_hash == _model_hash:
		return
	_model_hash = model_hash
	_title.text = model.title
	# Колонка головного меню завширшки з назву гри, квитки стоять по її лівому краю: тут лишаємо їх на тому самому
	# місці, щоб перехід між екранами не «стрибав»
	var logo_width := get_theme_font(&"font", &"Logo").get_string_size(String(model.get("logo", "")),
			HORIZONTAL_ALIGNMENT_LEFT, -1, get_theme_font_size(&"font_size", &"Logo")).x
	_head.custom_minimum_size.x = ceilf(logo_width) + 2.0 * (UiTokens.TICKET_GLOW_SIZE + UiTokens.TICKET_FOCUS_SHIFT)
	_status.text = model.status
	_status.visible = model.status != ""
	var prompts: Array[Dictionary] = []
	prompts.assign(model.prompts)
	ButtonPrompt.fill_row(_prompts, prompts)
	_back_prompt = -1
	for i in prompts.size():
		if prompts[i].get("action", "") == "back":
			_back_prompt = i
	var items: Array = model.items
	var page_changed := int(model.page) != _shown_page
	if items.size() != _tickets.size():
		_rebuild(items.size())
	for i in items.size():
		var item: Dictionary = items[i]
		ticket(i).set_ticket_size(MainMenuView.ITEM_WIDTH,
				UiTokens.SIZE_HEADING if model.get("compact", false) else UiTokens.SIZE_MENU_ITEM)
		ticket(i).set_content(item.number, item.text, item.get("reason", ""))
		if page_changed:
			ticket(i).reset() # нова сторінка: без корінця, що прилітає назад, і переходу фокусу з минулої
	if page_changed:
		_shown_page = int(model.page)
		_shown_cursor = -1
		_scroll.scroll_vertical = 0
	_fit()
	_fit.call_deferred()


## Показує стан меню: квиток під курсором у фокусі (рівно один), у натиснутого відривається корінець; список
## прокручується за курсором.
func show_menu(menu: OnlineMenu) -> void:
	var by_pointer := _pointer_moved
	_pointer_moved = false
	var first := _shown_cursor < 0
	for i in _tickets.size():
		ticket(i).set_focused(i == menu.cursor)
		ticket(i).set_torn(i == menu.pressed_item)
		if first:
			ticket(i).snap()
	if menu.cursor != _shown_cursor and menu.cursor < _tickets.size() and not by_pointer:
		_follow.call_deferred(_tickets[menu.cursor])
	_shown_cursor = menu.cursor


## Квиток пункту index.
func ticket(index: int) -> TicketItem:
	return _tickets[index] as TicketItem


func ticket_count() -> int:
	return _tickets.size()


## Текст заголовка й рядка стану, що зараз на екрані (для тестів).
func title_text() -> String:
	return _title.text


func status_text() -> String:
	return _status.text if _status.visible else ""


## Прямокутник вікна прокрутки списку на екрані й наскільки його прокручено, px (для тестів).
func list_rect() -> Rect2:
	return _scroll.get_global_rect()


func scroll_offset() -> int:
	return _scroll.scroll_vertical


## Прямокутник кнопки-підказки «Назад» на екрані (без площі — підказки немає).
func back_prompt_rect() -> Rect2:
	if _back_prompt < 0 or _back_prompt >= _prompts.get_child_count():
		return Rect2()
	return (_prompts.get_child(_back_prompt) as Control).get_global_rect()


## Висота вікна списку: за вмістом, але не вища за LIST_MAX_HEIGHT (далі — прокрутка).
func _fit() -> void:
	_scroll.visible = not _tickets.is_empty()
	_scroll.custom_minimum_size.y = minf(_margin.get_combined_minimum_size().y, LIST_MAX_HEIGHT)


## Прокручує список так, щоб пункт під курсором стояв посередині (після розкладки кадру).
func _follow(target: Control) -> void:
	if is_instance_valid(target):
		var y := target.global_position.y - _margin.global_position.y
		_scroll.scroll_vertical = int(y + target.size.y * 0.5 - _scroll.size.y * 0.5)


func _rebuild(count: int) -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_tickets.clear()
	for i in count:
		var t := TicketItem.new()
		t.set_ticket_size(MainMenuView.ITEM_WIDTH)
		t.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_list.add_child(t)
		_tickets.append(t)
