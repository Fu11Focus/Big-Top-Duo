class_name ControlsView
extends Control
## Малює екран керування (вміст — ControlsScreen.build / model, тут лише переклад і розкладка): заголовок, таблиця
## «дія — значки кнопок» (ButtonPrompt без підпису) з позначкою героя кольором цього героя, унизу кнопка-підказка
## «Назад». Геймпад — один стовпець значків, клавіатура — два (WASD і стрілки); клавіша, спільна для обох половин
## (перезапуск, пауза), стоїть посередині між стовпцями. Нічого не вибирається: фокусу й курсора немає.
## Власне затемнення суцільніше, ніж у меню: екран відкривають і поверх гри (пауза), і поверх арени (головне меню),
## крізь нього нічого не має читатися. Мишу, поки екран видно, забирає собі (вузол має стояти в дереві після меню,
## поверх якого відкритий): клік по підказці «Назад» — back_clicked.

## Клік лівою по кнопці-підказці «Назад».
signal back_clicked

## Наскільки екран керування затемнює те, що під ним (гру чи меню): 0 — не затемнює, 1 — суцільне тло.
const DIM_ALPHA := 0.92
## Ширина стовпця з назвою дії, px (екран 1920 × 1080): найдовша назва («Перезапуск кімнати (тримати)») в один рядок.
const NAME_WIDTH := 460.0
## Ширина стовпця з позначкою героя («лише важкий»), px.
const HERO_WIDTH := 200.0
## Ширина одного стовпця значків, px: уміщує найширший набір (W і Space, ↑ і Enter).
const GLYPH_WIDTH := 260.0

var _title: Label
var _header: HBoxContainer
var _rows: VBoxContainer
var _prompts: HBoxContainer
var _model := {}
var _row_box := StyleBoxFlat.new()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row_box.bg_color = UiTokens.BG_200
	_row_box.set_corner_radius_all(UiTokens.RADIUS_MD)
	_row_box.content_margin_left = UiTokens.SPACE_4
	_row_box.content_margin_right = UiTokens.SPACE_4
	_row_box.content_margin_top = UiTokens.SPACE_2
	_row_box.content_margin_bottom = UiTokens.SPACE_2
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
	box.add_theme_constant_override("separation", UiTokens.SPACE_3)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(box)
	_title = Label.new()
	_title.theme_type_variation = &"Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_header = _line()
	var header_margin := MarginContainer.new()
	header_margin.add_theme_constant_override("margin_left", UiTokens.SPACE_4)
	header_margin.add_theme_constant_override("margin_right", UiTokens.SPACE_4)
	header_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_margin.add_child(_header)
	box.add_child(header_margin)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_rows)
	_prompts = ButtonPrompt.row([])
	_prompts.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_prompts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompts.offset_left = UiTokens.SPACE_6
	_prompts.offset_bottom = -UiTokens.SPACE_6
	add_child(_prompts)
	visible = false


func _notification(what: int) -> void:
	# Мову змінили, поки екран відкритий (налаштування): ті самі рядки — новою мовою
	if what == NOTIFICATION_TRANSLATION_CHANGED and _rows != null and not _model.is_empty():
		_fill()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var kind := MenuPointer.kind(event)
	if kind == MenuPointer.Kind.NONE:
		return
	# Меню під екраном керування миші не бачить
	get_viewport().set_input_as_handled()
	if kind == MenuPointer.Kind.CLICK and back_prompt_rect().has_point((event as InputEventMouse).position):
		back_clicked.emit()


## Показати екран із вмістом model (ControlsScreen.model або build). Ховати — hide().
func show_controls(model: Dictionary) -> void:
	_model = model
	_fill()
	visible = true


## Текст заголовка, що зараз на екрані (для тестів).
func title_text() -> String:
	return _title.text


func row_count() -> int:
	return _rows.get_child_count()


## Назва дії в рядку index, як її бачить гравець (для тестів).
func row_text(index: int) -> String:
	return (_rows.get_child(index).get_meta(&"name_label") as Label).text


## Позначка героя в рядку index ("" — дія обох героїв).
func row_hero_text(index: int) -> String:
	return (_rows.get_child(index).get_meta(&"hero_label") as Label).text


## Значки рядка index по порядку (усі стовпці підряд).
func row_glyphs(index: int) -> Array[ButtonPrompt]:
	var out: Array[ButtonPrompt] = []
	out.assign(_rows.get_child(index).find_children("*", "ButtonPrompt", true, false))
	return out


## Назви стовпців значків (назва геймпада або двох половин клавіатури), як їх бачить гравець.
func header_texts() -> Array[String]:
	var out: Array[String] = []
	for i in range(2, _header.get_child_count()):
		out.append((_header.get_child(i) as Label).text)
	return out


## Прямокутник кнопки-підказки «Назад» на екрані (без площі — підказки немає).
func back_prompt_rect() -> Rect2:
	if _prompts.get_child_count() == 0:
		return Rect2()
	return (_prompts.get_child(0) as Control).get_global_rect()


func _fill() -> void:
	_title.text = tr(_model.title)
	var back: Dictionary = (_model.back as Dictionary).merged({"label": tr("ui.prompt.back")})
	var prompts: Array[Dictionary] = [back]
	ButtonPrompt.fill_row(_prompts, prompts)
	_clear(_header)
	_header.add_child(_cell(NAME_WIDTH))
	_header.add_child(_cell(HERO_WIDTH))
	for key: String in _model.headers:
		var head := Label.new()
		head.theme_type_variation = &"Caption"
		head.text = tr(key)
		head.custom_minimum_size.x = GLYPH_WIDTH
		head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_header.add_child(head)
	_clear(_rows)
	var columns: int = (_model.headers as Array).size()
	for row: Dictionary in _model.rows:
		_rows.add_child(_row(row, columns))


func _row(row: Dictionary, columns: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _row_box)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := _line()
	panel.add_child(line)
	var name_label := Label.new() # основний текст теми (body): читається з дивана
	name_label.text = tr(row.key)
	name_label.custom_minimum_size.x = NAME_WIDTH
	line.add_child(name_label)
	var hero_label := Label.new()
	hero_label.theme_type_variation = &"Hint"
	hero_label.custom_minimum_size.x = HERO_WIDTH
	if row.hero_key != "":
		hero_label.text = tr(row.hero_key)
		hero_label.add_theme_color_override("font_color",
				UiTokens.hero_text(UiTokens.HERO_HEAVY if row.hero == Sim.HEAVY else UiTokens.HERO_LIGHT))
	line.add_child(hero_label)
	panel.set_meta(&"name_label", name_label)
	panel.set_meta(&"hero_label", hero_label)
	var cells: Array = row.columns
	for glyphs: Array in cells:
		# Спільна клавіша обох половин клавіатури — одна комірка на всю ширину стовпців, посередині
		var span := columns if row.shared else 1
		var cell := _line()
		cell.alignment = BoxContainer.ALIGNMENT_CENTER
		cell.add_theme_constant_override("separation", UiTokens.SPACE_2)
		cell.custom_minimum_size.x = GLYPH_WIDTH * span + UiTokens.SPACE_3 * (span - 1)
		for g: Dictionary in glyphs:
			var prompt := ButtonPrompt.new()
			prompt.set_prompt(g.glyph, g.text, "")
			cell.add_child(prompt)
		line.add_child(cell)
	return panel


func _line() -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", UiTokens.SPACE_3)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


func _cell(width: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size.x = width
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _clear(box: Control) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
