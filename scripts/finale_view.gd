class_name FinaleView
extends Control
## Малює фінальний екран (стан — у FinaleMenu, тексти вже перекладені приходять із main.gd): подяка-заголовок,
## короткий рядок тексту, один квиток «У головне меню» (TicketItem) і кнопка-підказка (ButtonPrompt).
## Тло — щойно пройдена остання кімната під густим затемненням: гра на час фіналу лишає на екрані її останній кадр
## (main.gd), тож першої кімнати, куди формально перейшла симуляція, не видно. Власних декоративних анімацій екран
## не має; квиток у режимі «менше руху» не рухається сам (TicketItem, UiMotion).
## Квиток лише показує стан: фокус Godot не використовуємо. Клік мишею по квитку віддаємо сигналом.

## Клік лівою по квитку.
signal clicked

## Наскільки затемнено сцену за фіналом (0 — не затемнено, 1 — суцільне тло): текст має читатися на будь-якій
## кімнаті, а сцена — лише вгадуватися.
const DIM_ALPHA := 0.86
## Найбільша ширина рядка тексту під заголовком, px екрана 1920 × 1080: довший переноситься.
const TEXT_WIDTH := 1000.0
## Ширина квитка, px: як у меню паузи.
const ITEM_WIDTH := RoomMenuView.ITEM_WIDTH

var _title: Label
var _text: Label
var _ticket: TicketItem
var _prompts: HBoxContainer
## Щойно показано: квиток одразу в готовому стані, без переходу фокусу.
var _fresh := true


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = Color(UiTokens.BG_000, DIM_ALPHA)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_6)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(box)
	_title = Label.new()
	_title.theme_type_variation = &"Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_text = Label.new()
	_text.theme_type_variation = &"Toast"
	_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size.x = TEXT_WIDTH
	box.add_child(_text)
	_ticket = TicketItem.new()
	_ticket.set_ticket_size(ITEM_WIDTH)
	_ticket.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(_ticket)
	_prompts = ButtonPrompt.row([])
	_prompts.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(_prompts)
	visible = false


func _input(event: InputEvent) -> void:
	if MenuPointer.kind(event) != MenuPointer.Kind.CLICK or not is_visible_in_tree():
		return
	if _ticket.get_global_rect().has_point((event as InputEventMouse).position):
		clicked.emit()


## Тексти (уже перекладені): заголовок, рядок під ним, назва пункту, кнопки-підказки (описи для ButtonPrompt.row).
func set_texts(title: String, text: String, item: String, prompts: Array[Dictionary]) -> void:
	_title.text = title
	_text.text = text
	_ticket.set_content(1, item)
	ButtonPrompt.fill_row(_prompts, prompts)


## Показує стан: екран видно, поки фінал відкрито; квиток у фокусі, у натиснутого відривається корінець.
func show_menu(menu: FinaleMenu) -> void:
	if not menu.is_open():
		visible = false
		_fresh = true
		return
	visible = true
	_ticket.set_focused(true)
	_ticket.set_torn(menu.pressed)
	if _fresh:
		_ticket.snap()
	_fresh = false


func ticket() -> TicketItem:
	return _ticket


## Тексти, що зараз на екрані (для тестів).
func title_text() -> String:
	return _title.text


func body_text() -> String:
	return _text.text


func prompt_row() -> HBoxContainer:
	return _prompts
