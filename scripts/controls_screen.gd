class_name ControlsScreen
extends RefCounted
## Екран керування (логіка, без вузлів сцени; малює ControlsView): перелік дій гравця зі значками кнопок пристрою,
## з якого екран відкрили — геймпад (Xbox / PlayStation / Nintendo / загальний) або клавіатура (обидві розкладки:
## WASD і стрілки). Прив'язки не дублюються: значки збираються з InputManager.PAD_BUTTONS, PAD_MENU_BUTTONS,
## KEYBOARDS, RESTART_KEY і MENU_KEYS — зміниться прив'язка там, зміниться й екран.
## Де дія лише одного героя (удар пузом — важкий; батіг до кілець і ривок у повітрі — легкий; правила Sim), рядок
## це позначає. Закривається кнопкою «Назад» (B / Backspace) або request_back (миша, Esc).
##
## Підключення (головне меню, пауза):
##   controls.open(device, input.menu_buttons(), input.menu_devices())
##   view.show_controls(controls.model(input))
##   щотік: if controls.update(input.menu_buttons(), input.menu_devices()).type == "close": view.hide()
##   view.back_clicked.connect(controls.request_back)

## Розкладка екрана: один стовпець кнопок геймпада або два стовпці клавіш (по одному на половину клавіатури).
enum Layout { PAD, KEYBOARD }

## Дія доступна обом героям.
const HERO_BOTH := -1
const TITLE_KEY := "menu.controls.title"
## Позначка рядка «лише цей герой»: Sim.HEAVY / Sim.LIGHT → ключ перекладу.
const HERO_KEYS := {
	Sim.HEAVY: "menu.controls.hero.heavy",
	Sim.LIGHT: "menu.controls.hero.light",
}
## Дії гравця в порядку показу: id (він же ключ прив'язки в InputManager, крім move / restart / pause), ключ
## перекладу назви (keyboard_key — інша назва для клавіатури, де дія працює інакше), герой (HERO_BOTH — обидва).
## «leave»: коротке Back на геймпаді звільняє героя цього геймпада (випадкове натискання «губить» героя — тому
## рядок є на екрані); на клавіатурі такої дії немає, натомість Esc звільняє обох героїв (InputManager.poll). Хто що вміє — з Sim: удар пузом лише важкий, батіг (здібність)
## і ривок у повітрі лише легкий; дія в зоні — обидва.
const ACTIONS: Array[Dictionary] = [
	{"id": "move", "key": "menu.controls.move", "hero": HERO_BOTH},
	{"id": "jump", "key": "menu.controls.jump", "hero": HERO_BOTH},
	{"id": "bump", "key": "menu.controls.bump", "hero": Sim.HEAVY},
	{"id": "action", "key": "menu.controls.action", "hero": HERO_BOTH},
	{"id": "ability", "key": "menu.controls.ability", "hero": Sim.LIGHT},
	{"id": "dash", "key": "menu.controls.dash", "hero": Sim.LIGHT},
	{"id": "restart", "key": "menu.controls.restart", "hero": HERO_BOTH},
	{"id": "leave", "key": "menu.controls.leave", "keyboard_key": "menu.controls.leave_all", "hero": HERO_BOTH},
	{"id": "pause", "key": "menu.controls.pause", "hero": HERO_BOTH},
]

## Пристрій, з якого відкрили екран: InputManager.MENU_KEYBOARD, "padN" або "" / миша (тоді — типовий вибір).
var device := ""
var _open := false
var _input := MenuInput.new()
var _back_requested := false


## Відкрити екран. opened_by — пристрій, що вибрав пункт «Керування» (MenuInput.pressed_by, RoomMenu.opened_by).
## buttons / devices — кнопки меню цієї миті: утримувані не діють, доки їх не відпустять (інакше B, яким сюди
## прийшли, одразу закрив би екран).
func open(opened_by: String = "", buttons: Dictionary = {}, devices: Dictionary = {}) -> void:
	device = opened_by
	_open = true
	_back_requested = false
	_input.prime(buttons, devices)


func close() -> void:
	_open = false
	_back_requested = false


func is_open() -> bool:
	return _open


## «Назад» не кнопкою меню (клік по підказці, Esc): спрацьовує в наступному update.
func request_back() -> void:
	if _open:
		_back_requested = true


## Один кадр (60 Гц): кнопки меню зведені й по пристроях → {"type": "none" | "close"}. Після "close" екран уже
## закритий (is_open() == false); вузол ховає той, хто підключив.
func update(buttons: Dictionary, devices: Dictionary = {}) -> Dictionary:
	if not _open:
		return {"type": "none"}
	var pressed := _input.edges(buttons, devices)
	if pressed.back or _back_requested:
		close()
		return {"type": "close"}
	return {"type": "none"}


## Що показати зараз (для ControlsView.show_controls): значки пристрою, з якого відкрили екран.
func model(input: InputManager) -> Dictionary:
	var target := device_layout(input, device)
	return build(target.layout, target.family)


## Чиї значки показати для пристрою device_id: клавіатура — клавіші; "padN" підключеного геймпада — його родина;
## інакше (миша, невідомо) — як у кнопок-підказок меню: перший підключений геймпад, а без нього клавіатура.
## {layout: Layout, family: InputManager.PadFamily}.
static func device_layout(input: InputManager, device_id: String) -> Dictionary:
	var pad := input.hint_pad()
	if device_id == InputManager.MENU_KEYBOARD:
		pad = -1
	elif device_id.begins_with("pad") and Input.get_connected_joypads().has(device_id.substr(3).to_int()):
		pad = device_id.substr(3).to_int()
	if pad < 0:
		return {"layout": Layout.KEYBOARD, "family": InputManager.PadFamily.GENERIC}
	return {"layout": Layout.PAD, "family": input.pad_family(pad)}


## Вміст екрана без стану: {layout, family, title: ключ, headers: [ключі назв стовпців], rows: [{id, key, hero,
## hero_key ("" — обидва герої), shared (bool: одна клавіша на обидві половини клавіатури), columns: [[значок…]…]}],
## back: значок кнопки «Назад»}. Значки — описи ButtonPrompt {glyph, text}. Тексти — ключі перекладу.
static func build(layout: Layout, family: int) -> Dictionary:
	var keyboards: Array = InputManager.KEYBOARDS.keys()
	var headers: Array[String] = []
	if layout == Layout.PAD:
		headers.append(InputManager.FAMILY_NAMES[family])
	else:
		for id: String in keyboards:
			headers.append(InputManager.KEYBOARDS[id].name)
	var rows: Array[Dictionary] = []
	for a in ACTIONS:
		var id: String = a.id
		var columns: Array = []
		var shared := false
		if layout == Layout.PAD:
			columns.append(_pad_glyphs(id, family))
		elif not _shared_keys(id).is_empty():
			shared = true
			columns.append(_key_glyphs(_shared_keys(id)))
		else:
			for kb: String in keyboards:
				var map: Dictionary = InputManager.KEYBOARDS[kb]
				columns.append(_key_glyphs(map.left + map.right if id == "move" else map[id]))
		var key: String = a.get("keyboard_key", a.key) if layout == Layout.KEYBOARD else a.key
		rows.append({"id": id, "key": key, "hero": a.hero, "hero_key": HERO_KEYS.get(a.hero, ""), "shared": shared,
				"columns": columns})
	var back: Dictionary = ButtonPrompt.family_glyph(family, InputManager.PAD_MENU_BUTTONS.back) \
			if layout == Layout.PAD else ButtonPrompt.key_code_glyph(InputManager.MENU_KEYS.back[0])
	return {"layout": layout, "family": family, "title": TITLE_KEY, "headers": headers, "rows": rows, "back": back}


## Значки геймпада для дії id: рух — стік і хрестовина; перезапуск — Back (тримати), вихід зі слота — той самий
## Back (коротко); пауза — Start; решта — кнопка
## з InputManager.PAD_BUTTONS.
static func _pad_glyphs(id: String, family: int) -> Array[Dictionary]:
	match id:
		"move":
			return [ButtonPrompt.stick_glyph(), ButtonPrompt.dpad_glyph()]
		"restart", "leave":
			return [ButtonPrompt.family_glyph(family, InputManager.PAD_BUTTONS.leave)]
		"pause":
			return [ButtonPrompt.family_glyph(family, InputManager.PAD_MENU_BUTTONS.toggle)]
	return [ButtonPrompt.family_glyph(family, InputManager.PAD_BUTTONS[id])]


## Клавіші, спільні для обох половин клавіатури (одна комірка на обидва стовпці): перезапуск, звільнення героїв,
## пауза. Порожньо — дія має свою клавішу в кожній половині.
static func _shared_keys(id: String) -> Array:
	match id:
		"restart":
			return [InputManager.RESTART_KEY]
		"leave":
			return [InputManager.RESET_SLOTS_KEY]
		"pause":
			return InputManager.MENU_KEYS.toggle
	return []


static func _key_glyphs(keys: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k: Key in keys:
		out.append(ButtonPrompt.key_code_glyph(k))
	return out
