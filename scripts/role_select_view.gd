class_name RoleSelectView
extends Control
## Екран вибору ролі онлайн-сесії (крок 7 P6; вигляд «Квиток» — P8 крок 4): два квитки «Важкий» / «Легкий»
## (TicketItem), позначки, хто на якій ролі стоїть і хто закріпив, рядок стану й кнопки-підказки (ButtonPrompt).
## Лише малює: стан — у NetSession, тексти вже перекладені приходять з main.gd. Квиток у фокусі — курсор цього ПК,
## кольором героя цієї ролі; у закріпленої ролі відірвано корінець. Фокус Godot не використовуємо.

## Миша навелась на картку ролі role (Sim.HEAVY / Sim.LIGHT); клік лівою по ній. Що з цим робити, вирішує main.gd
## (курсор і закріплення ролі в NetSession — як ←/→ і A).
signal hovered(role: int)
signal clicked(role: int)

## Ширина вікна, px (екран 1920 × 1080).
const PANEL_WIDTH := 900.0
## Ширина картки ролі (квитка), px.
const CARD_WIDTH := 360.0

var _title: Label
var _tickets: Array[TicketItem] = []
## Картки ролей цілком (квиток і позначки під ним) — зона влучання миші.
var _cards: Array[Control] = []
var _marks: Array[Label] = []
var _status: Label
var _prompts: HBoxContainer
var _role_names: Array[String] = ["", ""]
var _dim := false
var _prompt_labels: Array[String] = []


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
		var t := TicketItem.new()
		t.set_ticket_size(CARD_WIDTH)
		card.add_child(t)
		_tickets.append(t)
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
	_prompts = ButtonPrompt.row([])
	_prompts.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(_prompts)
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


## Квиток ролі role (для тестів).
## Підказка дії на екрані ролей (опис для ButtonPrompt.row): роль вільна — A з підписом lock_label («Закріпити»);
## уже закріплена — B з підписом unlock_label («Скасувати»). Одна з двох, не обидві.
static func action_prompt(input: InputManager, locked: bool, lock_label: String, unlock_label: String) -> Dictionary:
	if locked:
		return ButtonPrompt.for_action(input, JOY_BUTTON_B, InputManager.MENU_BACK_KEY_LABEL, unlock_label)
	return ButtonPrompt.for_action(input, JOY_BUTTON_A, InputManager.MENU_CONFIRM_KEY_LABEL, lock_label)


## Підписи показаних кнопок-підказок зліва направо (для тестів).
func prompt_labels() -> Array[String]:
	return _prompt_labels.duplicate()


func ticket(role: int) -> TicketItem:
	return _tickets[role]


## Незмінні тексти (уже перекладені): заголовок, назви ролей у порядку слотів Sim, кнопки-підказки (описи для
## ButtonPrompt.row).
func set_texts(title: String, role_names: Array[String], prompts: Array[Dictionary]) -> void:
	_prompt_labels = []
	for p in prompts:
		_prompt_labels.append(String(p.label))
	_title.text = title
	_role_names = role_names.duplicate()
	ButtonPrompt.fill_row(_prompts, prompts)
	_update_tickets()


## Стан: роль під курсором цього ПК (−1 — ролі ще не обирають), позначки під кожною роллю, рядок стану.
## dim_roles — квитки неактивні (ще з'єднуємось). locked — роль, яку цей ПК закріпив (−1 — ще ні): її корінець
## відірвано.
func show_state(cursor: int, marks: Array[String], status: String, dim_roles: bool, locked: int = -1) -> void:
	if dim_roles != _dim:
		_dim = dim_roles
		_update_tickets()
	for i in _tickets.size():
		_tickets[i].set_focused(i == cursor, TicketItem.slot_accent(i), TicketItem.slot_glow(i))
		_tickets[i].set_torn(i == locked)
		_marks[i].text = marks[i]
	_status.text = status


func _update_tickets() -> void:
	for i in _tickets.size():
		_tickets[i].set_content(i + 1, _role_names[i], "", _dim)
