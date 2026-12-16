class_name SettingsScreen
extends Control
## Екран налаштувань цілком: логіка (SettingsMenu), малювання (SettingsMenuView) і самі налаштування (автозавантаження
## Settings). Один і той самий екран у двох місцях: головне меню (app.gd, колонка поверх арени) і пауза (main.gd,
## вікно поверх гри; in_panel). Власник раз на кадр фізики викликає update(); true — гравець пішов «Назад».
##
## Зміна діє одразу й одразу зберігається (Settings); змінилась мова чи значення — екран перемальовує тексти сам.
## Налаштування локальні: в онлайні напарнику нічого не надсилається, команд сесії екран не дає.

## Кнопки меню й значки підказок — з цього InputManager (задати до входу в дерево).
var input: InputManager
## Розкладка паузи: вікно по центру (false — колонка головного меню). Задати до входу в дерево.
var in_panel := false
var menu := SettingsMenu.new()
var view: SettingsMenuView
## Пристрій, чиї значки кнопок показати (той, хто відкрив паузу); "" — типовий вибір.
var _device := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.toggle_confirms = not in_panel # у паузі Start закриває паузу (RoomMenu), а не вибирає пункт
	view = SettingsMenuView.new()
	view.in_panel = in_panel
	add_child(view)
	view.hovered.connect(menu.pointer_hover)
	view.clicked.connect(menu.pointer_click)
	view.back_clicked.connect(menu.pointer_back)
	Settings.changed.connect(_update_texts)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	visible = false


func is_open() -> bool:
	return menu.is_open()


## Показати екран. device — пристрій, що відкрив (значки його кнопок); slot — слот героя, чиїм кольором фокус
## (−1 — бурштин).
func open(device: String = "", slot: int = -1) -> void:
	_device = device
	menu.open(input.menu_buttons(), input.menu_devices())
	view.set_focus_slot(slot)
	view.reset()
	visible = true
	_update_texts()
	view.show_menu(menu)


## Сховати екран без дії «Назад» (паузу закрили цілком, гра скінчилась).
func close() -> void:
	menu.close()
	visible = false


## Esc: те саме, що B.
func request_back() -> void:
	menu.request_back()


## Кадр фізики (60 Гц): кнопки → курсор і зміни налаштувань. true — гравець пішов «Назад», екран сховано.
func update() -> bool:
	if not menu.is_open():
		return false
	var was_pressed := menu.pressed_item
	var action := menu.update(input.menu_buttons(), input.menu_devices())
	if menu.pressed_item >= 0 and was_pressed < 0:
		input.rumble_menu(menu.pressed_by) # корінець квитка відірвано: «клац» у руках того, хто вибрав
	match action.type:
		"language":
			Settings.cycle_language()
		"fullscreen":
			Settings.set_fullscreen(not Settings.fullscreen)
		"reduced_motion":
			Settings.set_reduced_motion(not Settings.reduced_motion)
		"back":
			visible = false
			return true
	view.show_menu(menu)
	return false


## Поточне значення пункту, уже перекладене ("" — пункт без значення).
func value_text(item: int) -> String:
	match item:
		SettingsMenu.Item.LANGUAGE:
			return tr("lang.name")
		SettingsMenu.Item.FULLSCREEN:
			return _on_off(Settings.fullscreen)
		SettingsMenu.Item.REDUCED_MOTION:
			return _on_off(Settings.reduced_motion)
	return ""


func _on_off(on: bool) -> String:
	return tr("menu.settings.on" if on else "menu.settings.off")


func _on_joy_connection_changed(_device_index: int, _connected: bool) -> void:
	_update_texts()


## Перекладені тексти: заголовок, пункти зі значеннями, підказки «Вибрати» й «Назад» (кнопки геймпада або клавіші).
func _update_texts() -> void:
	if view == null or not visible:
		return
	var items: Array[Dictionary] = []
	for i in menu.items.size():
		items.append({"number": menu.number(i), "text": tr(menu.item_key(i)), "value": value_text(menu.items[i])})
	var prompts: Array[Dictionary] = [
		ButtonPrompt.for_action(input, JOY_BUTTON_A, InputManager.MENU_CONFIRM_KEY_LABEL, tr("ui.prompt.select"),
				_device).merged({"action": "confirm"}),
		ButtonPrompt.for_action(input, JOY_BUTTON_B, InputManager.MENU_BACK_KEY_LABEL, tr("ui.prompt.back"),
				_device).merged({"action": "back"})]
	view.set_model({"title": tr("menu.settings.title"), "logo": tr("game.title"), "items": items, "prompts": prompts})
