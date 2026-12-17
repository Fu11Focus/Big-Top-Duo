class_name InputManager
extends Node
## Ввід. Кожен "пристрій" (геймпад або половина клавіатури) займає вільний слот
## натисканням кнопки стрибка. Гра бачить лише нейтральний ввід
## { move_x, move_y, jump, bump, action, ability, aim_digital, dash }.
## Пізніше мережевий гравець стане ще одним джерелом такого самого вводу (ADR-0003).
## Клавіші фізичні: працює незалежно від розкладки (укр/англ).

signal slots_changed
## Хтось із гравців протримав Back (геймпад) або R (клавіатура) HoldButton.HOLD_TIME: кімнату — спочатку.
signal restart_requested

## Сімейство геймпада: визначає підписи кнопок у підказках (ADR-0005).
enum PadFamily { XBOX, PLAYSTATION, NINTENDO, GENERIC }

const VENDOR_MICROSOFT := 0x045E
const VENDOR_SONY := 0x054C
const VENDOR_NINTENDO := 0x057E

## Підписи кнопок за позицією: [нижня, права, ліва, верхня, «назад», «старт», правий бампер].
## Godot (SDL) нумерує кнопки за позицією, тож на Nintendo нижня кнопка — «B».
## Це написи на самих кнопках (латиницею), а не текст для перекладу.
const BUTTON_LABELS := {
	PadFamily.XBOX: ["A", "B", "X", "Y", "View", "Menu", "RB"],
	PadFamily.PLAYSTATION: ["✕", "○", "□", "△", "Share", "Options", "R1"],
	PadFamily.NINTENDO: ["B", "A", "Y", "X", "−", "+", "R"],
	PadFamily.GENERIC: ["A", "B", "X", "Y", "Back", "Start", "RB"],
}
## Місце кнопки в рядку BUTTON_LABELS.
const BUTTON_LABEL_INDEX := {
	JOY_BUTTON_A: 0,
	JOY_BUTTON_B: 1,
	JOY_BUTTON_X: 2,
	JOY_BUTTON_Y: 3,
	JOY_BUTTON_BACK: 4,
	JOY_BUTTON_START: 5,
	JOY_BUTTON_RIGHT_SHOULDER: 6,
}
## Напис на лівому стіку (у підказках — усередині значка стіка).
const LEFT_STICK_LABEL := "L"
## Кнопки геймпада для дій героя: стрибок, удар пузом, дія в зоні, здібність, ривок (RB / R1 / R), Back
## (коротко — вийти зі слота, тримати — перезапуск кімнати). Рух — лівий стік або хрестовина.
## Єдине джерело: звідси читає і опитування (_read_all), і екран керування (ControlsScreen).
const PAD_BUTTONS := {
	"jump": JOY_BUTTON_A,
	"bump": JOY_BUTTON_B,
	"action": JOY_BUTTON_X,
	"ability": JOY_BUTTON_Y,
	"dash": JOY_BUTTON_RIGHT_SHOULDER,
	"leave": JOY_BUTTON_BACK,
}
## Кнопки геймпада в меню: вибрати, назад, пауза (відкрити / закрити меню).
const PAD_MENU_BUTTONS := {
	"confirm": JOY_BUTTON_A,
	"back": JOY_BUTTON_B,
	"toggle": JOY_BUTTON_START,
}
## Написи на клавішах, які не збігаються з назвою клавіші в рушії (стрілки тут — лише запасний текст:
## у підказках їх малює ButtonPrompt лініями).
const KEY_LABELS := {
	KEY_SPACE: "Space",
	KEY_ENTER: "Enter",
	KEY_BACKSPACE: "Backspace",
	KEY_ESCAPE: "Esc",
	KEY_SLASH: "/",
	KEY_PERIOD: ".",
	KEY_SEMICOLON: ";",
	KEY_UP: "Up",
	KEY_DOWN: "Down",
	KEY_LEFT: "Left",
	KEY_RIGHT: "Right",
}
## Онлайн: назва клавіатури в HUD, коли обидві її половини — один пристрій гравця (ключ перекладу).
const KEYBOARD_WHOLE_NAME := "device.keyboard"
## Ключі перекладу назв геймпадів (locale/*.po).
const FAMILY_NAMES := {
	PadFamily.XBOX: "device.pad.xbox",
	PadFamily.PLAYSTATION: "device.pad.playstation",
	PadFamily.NINTENDO: "device.pad.nintendo",
	PadFamily.GENERIC: "device.pad.generic",
}

const DEADZONE := 0.3
## Онлайн («керує останній пристрій», follow_last_device): наскільки треба відхилити стік (0..1, сире значення осі),
## щоб геймпад перебрав керування героєм. Помітно більше за мертву зону: дрейф і тремтіння стіка, що лежить на столі,
## героя в гравця не забирають; свідомий рух стіка — забирає одразу.
const SWITCH_STICK := 0.5
## Те саме в одиницях обробленої осі (після мертвої зони й розтягування, як у _axis).
const SWITCH_AXIS := (SWITCH_STICK - DEADZONE) / (1.0 - DEADZONE)
## Кнопки пристрою, нове натискання яких в онлайні робить його активним: усі дії героя, Back і Start («pause»).
const SWITCH_BUTTONS: Array[String] = ["jump", "bump", "action", "ability", "dash", "leave", "pause"]
## Осі пристрою, свідоме відхилення яких (SWITCH_AXIS) робить його активним: стік, хрестовина, клавіші руху.
const SWITCH_AXES: Array[String] = ["move_x", "move_y"]
## Дублікати одного фізичного геймпада: DualShock 3 на macOS видно як два пристрої
## («PS3 Controller» від Sony і «HID» від Apple, з різними назвами й GUID), обидва шлють ті самі натискання.
## Тому дублікат розпізнаємо не за назвою, а за поведінкою: другий пристрій стає «тінню» основного й не займає слот.
## Вікно, кадрів (60 Гц): якщо стрибок на двох геймпадах натиснули з різницею не більше цього числа кадрів
## і решта кнопок збігається, — це один геймпад. ~100 мс. Якщо так влучать двоє людей, другий просто натисне ще раз.
const SHADOW_WINDOW_FRAMES := 6
## Скільки кадрів поспіль кнопки тіні й основного мають різнитися, щоб тінь стала окремим геймпадом.
## ~170 мс: прощає запізнення одного інтерфейсу драйвера, але швидко відпускає справжній другий геймпад.
const SHADOW_DESYNC_FRAMES := 10
## Кнопки, за якими порівнюємо тінь з основним (осі не порівнюємо: калібрування інтерфейсів може різнитися).
const SHADOW_BUTTONS: Array[String] = ["jump", "bump", "action", "ability", "dash", "leave"]
## Клавіша перезапуску кімнати (фізична, тримати): не зайнята жодною половиною клавіатури.
const RESTART_KEY := KEY_R
## Вібрація геймпада на вибір пункту меню («відрив корінця» квитка): сила 0..1 і тривалість, с — короткий «клац».
const MENU_RUMBLE_STRENGTH := 0.3
const MENU_RUMBLE_TIME := 0.1
## Клавіші паузи в грі (фізичні), у порядку показу на екрані керування; перша — у підказці «Пауза й керування».
## P — ще й кнопка меню «toggle» (MENU_KEYS: закриває паузу звідусіль, у головному меню вибирає пункт). Esc у грі
## відкриває паузу, а у відкритій паузі й у меню означає «Назад» (GameScreen і app.gd ловлять її подією клавіші),
## тому в MENU_KEYS її немає.
const PAUSE_KEYS: Array[Key] = [KEY_ESCAPE, KEY_P]
## Назви клавіш клавіатури для кнопок-підказок меню (вибрати, назад).
const MENU_CONFIRM_KEY_LABEL := "Enter"
const MENU_BACK_KEY_LABEL := "Backspace"
## Меню паузи з клавіатури (фізичні клавіші): відкрити/закрити, вгору, вниз, вибрати, назад.
## Esc тут немає (див. PAUSE_KEYS); P і Backspace не зайняті жодною половиною клавіатури.
const MENU_KEYS := {
	"toggle": [KEY_P],
	"up": [KEY_UP, KEY_W],
	"down": [KEY_DOWN, KEY_S],
	"left": [KEY_LEFT, KEY_A],
	"right": [KEY_RIGHT, KEY_D],
	"confirm": [KEY_ENTER, KEY_SPACE],
	"back": [KEY_BACKSPACE],
}
## Ідентифікатор клавіатури серед пристроїв меню (menu_devices): обидві половини клавіатури — один пристрій.
const MENU_KEYBOARD := "kb"
## Наскільки треба відхилити стік, щоб курсор меню зрушив (0..1): більше за мертву зону, щоб не бігав сам.
const MENU_STICK := 0.5
## Ривок (dash): F для WASD і «;» для стрілок. Shift/Ctrl не беремо: фізичні KEY_SHIFT/KEY_CTRL
## не розрізняють лівий і правий, тож ривок одного гравця спрацьовував би від клавіші іншого.
const KEYBOARDS := {
	"kb1": {"name": "device.keyboard.wasd", "left": [KEY_A], "right": [KEY_D], "jump": [KEY_W, KEY_SPACE], "bump": [KEY_S], "action": [KEY_E], "ability": [KEY_Q], "dash": [KEY_F], "jump_label": "Space", "action_label": "E"},
	"kb2": {"name": "device.keyboard.arrows", "left": [KEY_LEFT], "right": [KEY_RIGHT], "jump": [KEY_UP, KEY_ENTER], "bump": [KEY_DOWN], "action": [KEY_SLASH], "ability": [KEY_PERIOD], "dash": [KEY_SEMICOLON], "jump_label": "Enter", "action_label": "/"},
}

## Підставний перелік підключених геймпадів для тестів і знімання кадрів (номери пристроїв; null — справжній із
## рушія): підказки, екран керування й меню тоді не залежать від того, що підключено до ПК, де йде прогін.
static var pads_override: Variant = null

var slots: Array[String] = ["", ""]
## Фільтр пристроїв (CLI --device, онлайн на одному ПК): "" — усі; інакше лише цей пристрій (kb1, kb2, padN) керує
## героєм і меню. Відфільтрований пристрій сам займає слот 0, щойно з'являється (без натискання стрибка).
var device_filter := ""
## Онлайн (на цьому ПК один гравець): героєм керує пристрій, з якого було останнє значуще натискання
## (_fresh_press) — клавіатура чи будь-який геймпад; він тримає слот 0, попередній перестає керувати одразу.
## Локальна гра (false) прив'язує пристрої до слотів стрибком, як завжди. Вмикати через set_follow_last_device.
## Клавіатура в цьому режимі — один пристрій: обидві половини зливаються (_merge_keyboards), гравець вільно
## змішує WASD + Space зі стрілками + Enter.
var follow_last_device := false
## Онлайн: половина клавіатури, під чиїм id живе злита клавіатура (слот, підпис кнопки дії над героєм). Це половина,
## з якої клавіатура перебрала керування; поки клавіатура активна, вона не міняється — підписи не мерехтять
## при змішаній грі.
var _kb_face := "kb1"
## Онлайн: стан кожної половини клавіатури в попередньому кадрі (щоб знати, з якої половини взяли керування).
var _kb_prev := {}
var _devices := {}
var _prev := {}
## Back кожного геймпада: коротке натискання — вийти зі слота, утримання — перезапуск кімнати.
var _back_buttons := {}
## R на клавіатурі: утримання — перезапуск кімнати (спільна для обох половин клавіатури).
var _restart_key := HoldButton.new()
## Тіні: id дубліката → id основного пристрою. Тінь не приєднується і не показується в підказках.
var _shadows := {}
## Скільки кадрів поспіль кнопки тіні розходяться з основним.
var _shadow_desync := {}
## Номер кадру опитування, на якому кожен пристрій востаннє натиснув стрибок (для пошуку дублікатів).
var _jump_pressed_at := {}
var _frame := 0


## Підключені геймпади (номери пристроїв): єдине місце, де їх питають у рушія (або підставний перелік тесту).
static func connected_pads() -> Array[int]:
	if pads_override != null:
		var fake: Array[int] = []
		fake.assign(pads_override as Array)
		return fake
	return Input.get_connected_joypads()


## Викликати раз на крок симуляції перед читанням вводу.
func poll() -> void:
	var before_slots := slots.duplicate()
	var devices := _read_all()
	if follow_last_device:
		devices = _merge_keyboards(devices)
	var restart := false
	_frame += 1
	if device_filter != "" and devices.has(device_filter) and slots[0] == "" and slots[1] == "":
		slots[0] = device_filter
	_update_shadows(devices)
	# Спершу фіксуємо всі натискання стрибка цього кадру, щоб дублікат розпізнавався незалежно від порядку
	var pressed_jump := {}
	# Онлайн: пристрої, з яких цього кадру було значуще натискання (до того як цикл оновить _prev)
	var fresh: Array[String] = []
	if follow_last_device:
		for id: String in _sorted_ids(devices):
			if _fresh_press(devices[id], _prev.get(id, {})):
				fresh.append(id)
	for id: String in devices:
		if devices[id].jump and not _prev.get(id, {}).get("jump", false):
			pressed_jump[id] = true
			_jump_pressed_at[id] = _frame
	for id: String in _sorted_ids(devices):
		var s: Dictionary = devices[id]
		var slot := slots.find(id)
		if slot == -1 and not _shadows.has(id) and pressed_jump.has(id):
			var primary := _find_primary(id, devices)
			if primary != "":
				_shadows[id] = primary
				_shadow_desync[id] = 0
		if _shadows.has(id):
			_prev[id] = s
			continue # тінь — той самий фізичний геймпад: не приєднується й не має власного Back
		if slot == -1 and pressed_jump.has(id) and not follow_last_device:
			var free := slots.find("")
			if free != -1:
				slots[free] = id
				s.joined_now = true
				_rumble(id, 0.4, 0.15)
		_prev[id] = s
		if id.begins_with("pad"):
			var back: HoldButton = _back_buttons.get(id, HoldButton.new())
			_back_buttons[id] = back
			match back.update(s.leave, _step()):
				HoldButton.Event.TAP:
					# Вийти зі слота — на відпусканні короткого натискання (див. HoldButton)
					if slot != -1:
						slots[slot] = ""
				HoldButton.Event.HOLD:
					if slot != -1: # перезапускає лише гравець, а не вільний геймпад
						restart = true
	for id: String in _back_buttons.keys():
		if not devices.has(id) or _shadows.has(id):
			_back_buttons.erase(id)
	if follow_last_device:
		_follow_fresh(fresh)
	# Відключені пристрої забуваємо: перепідключений геймпад починає з чистого стану
	for id: String in _prev.keys():
		if not devices.has(id):
			_prev.erase(id)
			_jump_pressed_at.erase(id)
	var restart_key := _keyboard_allowed() and Input.is_physical_key_pressed(RESTART_KEY)
	if _restart_key.update(restart_key, _step()) == HoldButton.Event.HOLD:
		restart = true

	# Геймпад відключився — звільняємо слот
	for i in slots.size():
		if slots[i] != "" and not devices.has(slots[i]):
			slots[i] = ""

	_devices = devices
	if slots != before_slots:
		slots_changed.emit()
	if restart:
		restart_requested.emit()


## Онлайн: вмикає чи вимикає режим «керує останній пристрій». Уже приєднаний пристрій лишається активним (у слоті 0):
## на цьому ПК один гравець, другий слот порожній.
func set_follow_last_device(on: bool) -> void:
	if follow_last_device == on:
		return
	follow_last_device = on
	if not on:
		return
	var before := slots.duplicate()
	slots = [slots[local_slot()] if local_slot() >= 0 else "", ""]
	# Клавіатура стає одним пристроєм під id приєднаної половини (без неї — першої); попередній стан зливаємо так само,
	# щоб клавіша, затиснута на іншій половині, не здалась новим натисканням
	if KEYBOARDS.has(slots[0]):
		_kb_face = slots[0]
	_kb_prev = {}
	for id: String in KEYBOARDS:
		if _prev.has(id):
			_kb_prev[id] = _prev[id]
	if _kb_prev.size() > 1:
		var merged := _merged_keyboard(_kb_prev)
		for id: String in KEYBOARDS:
			_prev.erase(id)
		_prev[_kb_face] = merged
	if slots != before:
		slots_changed.emit()


## Чи є на пристрої нове значуще натискання проти попереднього кадру: щойно натиснута кнопка (SWITCH_BUTTONS) або
## вісь, що перейшла поріг SWITCH_AXIS. Утримання, відпускання й дрейф стіка під порогом — ні.
static func _fresh_press(now: Dictionary, before: Dictionary) -> bool:
	for key in SWITCH_BUTTONS:
		if bool(now.get(key, false)) and not bool(before.get(key, false)):
			return true
	for key in SWITCH_AXES:
		if absf(float(now.get(key, 0.0))) >= SWITCH_AXIS and absf(float(before.get(key, 0.0))) < SWITCH_AXIS:
			return true
	return false


## Онлайн: обидві половини клавіатури → один пристрій під id _kb_face. Поки клавіатура не активна, _kb_face — половина
## з новим натисканням (вона й дасть підпис кнопки дії); активна клавіатура id не міняє. З фільтром --device половина
## одна — зливати нічого.
func _merge_keyboards(devices: Dictionary) -> Dictionary:
	var halves := {}
	for id: String in KEYBOARDS:
		if devices.has(id):
			halves[id] = devices[id]
	if halves.size() < 2:
		_kb_prev = halves
		return devices
	if not KEYBOARDS.has(slots[0]):
		for id: String in halves:
			if id != _kb_face and _fresh_press(halves[id], _kb_prev.get(id, {})) \
					and not _fresh_press(halves[_kb_face], _kb_prev.get(_kb_face, {})):
				if _prev.has(_kb_face):
					_prev[id] = _prev[_kb_face]
				_kb_face = id
				break
	_kb_prev = halves
	var out := devices.duplicate()
	for id: String in halves:
		out.erase(id)
	out[_kb_face] = _merged_keyboard(halves)
	return out


## Стан злитої клавіатури: кнопки — АБО; осі — сума половин, обмежена до −1..1. Протилежні напрямки з різних половин
## (A + стрілка вправо) гасять одне одного, як A + D на одній половині: герой стоїть, доки одну з клавіш не відпустять.
static func _merged_keyboard(halves: Dictionary) -> Dictionary:
	var out := {}
	for id: String in halves:
		var s: Dictionary = halves[id]
		for key: String in s:
			if s[key] is bool:
				out[key] = bool(out.get(key, false)) or bool(s[key])
			else:
				out[key] = clampf(float(out.get(key, 0.0)) + float(s[key]), -1.0, 1.0)
	return out


## Онлайн: активним стає пристрій зі значущим натисканням цього кадру (fresh — у сталому порядку _sorted_ids).
## Якщо натиснули й на активному — він лишається; з кількох інших бере останній у порядку, тобто геймпад перед
## клавіатурою. Тіні (дублікати геймпада) не рахуються. Стрибок у кадрі перемикання не глушиться: натиснув — стрибнув.
func _follow_fresh(fresh: Array[String]) -> void:
	var pick := ""
	for id in fresh:
		if _shadows.has(id):
			continue
		if id == slots[0]:
			return
		pick = id
	if pick == "":
		return
	slots[0] = pick
	slots[1] = ""


## Заповнення індикатора перезапуску 0..1: найдовше утримання серед Back гравців і клавіші R.
func restart_progress() -> float:
	var best := _restart_key.progress()
	for id: String in _back_buttons:
		if slots.has(id):
			best = maxf(best, (_back_buttons[id] as HoldButton).progress())
	return best


## Чи є пристрій тінню (дублікатом) іншого геймпада.
func is_shadow(id: String) -> bool:
	return _shadows.has(id)


## Звільняє тіні, чий основний пристрій відключився або чиї кнопки розійшлися з основним.
func _update_shadows(devices: Dictionary) -> void:
	for id: String in _shadows.keys():
		var primary: String = _shadows[id]
		if not devices.has(id) or not devices.has(primary):
			_release_shadow(id)
			continue
		if _same_buttons(devices[id], devices[primary]):
			_shadow_desync[id] = 0
			continue
		_shadow_desync[id] += 1
		if _shadow_desync[id] >= SHADOW_DESYNC_FRAMES:
			_release_shadow(id)


## Звільняє тінь. Приєднатися колишня тінь зможе лише новим натисканням стрибка: затиснутий
## стрибок не рахується, тож дублікат, що на мить розійшовся з основним, не вскочить у вільний слот.
func _release_shadow(id: String) -> void:
	_shadows.erase(id)
	_shadow_desync.erase(id)


## Основний пристрій для дубліката id: інший геймпад, на якому стрибок натиснуто майже одночасно
## і всі кнопки збігаються. Із двох одночасних основним стає менший id. "" — дубліката немає.
func _find_primary(id: String, devices: Dictionary) -> String:
	if not id.begins_with("pad"):
		return ""
	var s: Dictionary = devices[id]
	for other: String in _sorted_ids(devices):
		if other == id or _shadows.has(other) or not other.begins_with("pad"):
			continue
		if not _same_buttons(s, devices[other]):
			continue
		var at: int = _jump_pressed_at.get(other, -1000000)
		if _frame - at > SHADOW_WINDOW_FRAMES:
			continue
		# Одночасне натискання: основний — менший id; інакше основний той, хто натиснув раніше
		if at < _frame or _pad_number(other) < _pad_number(id):
			return other
	return ""


static func _same_buttons(a: Dictionary, b: Dictionary) -> bool:
	for key in SHADOW_BUTTONS:
		if a.get(key, false) != b.get(key, false):
			return false
	return true


## Ідентифікатори пристроїв у сталому порядку: клавіатури, далі геймпади за зростанням номера.
static func _sorted_ids(devices: Dictionary) -> Array[String]:
	var ids: Array[String] = []
	ids.assign(devices.keys())
	ids.sort_custom(func(a: String, b: String) -> bool:
		if a.begins_with("pad") != b.begins_with("pad"):
			return not a.begins_with("pad")
		if a.begins_with("pad"):
			return _pad_number(a) < _pad_number(b)
		return a < b)
	return ids


static func _pad_number(id: String) -> int:
	return int(id.substr(3))


## Тривалість одного опитування, с: poll() викликається раз на фізичний кадр.
func _step() -> float:
	return 1.0 / Engine.physics_ticks_per_second


## Ввід гравця для Sim: канонічний (NetProtocol.quantize_input) — рівно ключі Sim.EMPTY_INPUT, осі квантовані до int8.
func player_input(slot: int) -> Dictionary:
	var id := slots[slot]
	var s: Dictionary = _devices.get(id, {})
	# У кадрі приєднання не передаємо стрибок, щоб персонаж не підскакував
	if s.is_empty() or s.get("joined_now", false):
		return NetProtocol.quantize_input(Sim.EMPTY_INPUT)
	# Квантування після мертвої зони й розтягування (_axis) — єдине місце: осі стають q/127, як і в онлайні (ADR-0014)
	return NetProtocol.quantize_input(s)


## Кнопки меню, утримувані зараз будь-яким пристроєм (меню керує будь-хто, навіть не приєднаний; з фільтром
## --device — лише він): {up, down, left, right, confirm, back, toggle}. Геймпад: хрестовина / лівий стік, A, B, Start.
## Клавіатура — MENU_KEYS. Читається напряму з Input: меню не належить симуляції й у Sim не потрапляє.
func menu_buttons() -> Dictionary:
	return merge_menu_devices(menu_devices())


## Ті самі кнопки меню окремо по пристроях: "kb" — клавіатура, "padN" — геймпад N. Меню рахує фронти для кожного
## пристрою окремо (MenuInput): кнопка чи вісь, що «залипла» на одному, не заважає іншому.
func menu_devices() -> Dictionary:
	var out := {}
	if _keyboard_allowed():
		var kb := {}
		for b: String in MENU_KEYS:
			kb[b] = _held(MENU_KEYS[b])
		out[MENU_KEYBOARD] = kb
	for d in connected_pads():
		if not _device_allowed("pad%d" % d):
			continue
		var x := Input.get_joy_axis(d, JOY_AXIS_LEFT_X)
		var y := Input.get_joy_axis(d, JOY_AXIS_LEFT_Y)
		out["pad%d" % d] = {
			"up": Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_UP) or y < -MENU_STICK,
			"down": Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_DOWN) or y > MENU_STICK,
			"left": Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_LEFT) or x < -MENU_STICK,
			"right": Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_RIGHT) or x > MENU_STICK,
			"confirm": Input.is_joy_button_pressed(d, PAD_MENU_BUTTONS.confirm),
			"back": Input.is_joy_button_pressed(d, PAD_MENU_BUTTONS.back),
			"toggle": Input.is_joy_button_pressed(d, PAD_MENU_BUTTONS.toggle),
		}
	return out


## Зводить кнопки меню всіх пристроїв (menu_devices) в один набір: кнопка утримується, якщо її тримає хоч один.
static func merge_menu_devices(devices: Dictionary) -> Dictionary:
	var out := {}
	for b: String in MENU_KEYS:
		out[b] = false
	for id: String in devices:
		var state: Dictionary = devices[id]
		for b: String in MENU_KEYS:
			out[b] = out[b] or bool(state.get(b, false))
	return out


## Гра щойно почалась (з головного меню), а кнопки ще тримають: стрибок, утриманий від початку, не приєднує пристрій
## до слота — приєднання лише новим натисканням. Викликати раз, до першого poll().
func prime() -> void:
	_prev = _read_all()


func is_active(slot: int) -> bool:
	return slots[slot] != ""


## Онлайн: на цьому ПК один гравець — перший зайнятий слот (−1 — ніхто ще не приєднався).
func local_slot() -> int:
	return 0 if slots[0] != "" else (1 if slots[1] != "" else -1)


## Онлайн: ввід гравця цього ПК (першого зайнятого слота), канонічний; нейтральний, якщо ніхто не приєднався.
func local_input() -> Dictionary:
	var slot := local_slot()
	return player_input(slot) if slot >= 0 else NetProtocol.quantize_input(Sim.EMPTY_INPUT)


## Комбінація геймпада, що перемикає налагоджувальний HUD онлайну: обидва стіки натиснуті (L3 + R3) на будь-якому
## дозволеному геймпаді. Натискання стіків у грі більше ніде не використовується, тож випадково не спрацює.
func debug_combo_held() -> bool:
	for d in connected_pads():
		if _device_allowed("pad%d" % d) and Input.is_joy_button_pressed(d, JOY_BUTTON_LEFT_STICK) \
				and Input.is_joy_button_pressed(d, JOY_BUTTON_RIGHT_STICK):
			return true
	return false


## Коротка вібрація геймпадів, якими щойно вибрали пункт меню (ids — з MenuInput.pressed_by; клавіатура й миша
## не вібрують).
func rumble_menu(ids: Array[String]) -> void:
	for id in ids:
		_rumble(id, MENU_RUMBLE_STRENGTH, MENU_RUMBLE_TIME)


## Онлайн: вібрація геймпада гравця цього ПК.
func rumble_local(strength: float, seconds: float) -> void:
	var slot := local_slot()
	if slot >= 0:
		rumble_slot(slot, strength, seconds)


## Чи читаємо пристрій id з урахуванням фільтра --device.
func _device_allowed(id: String) -> bool:
	return device_filter == "" or device_filter == id


## Чи читаємо клавіатуру взагалі (для спільних клавіш: меню, R, Esc): без фільтра або з фільтром kb1/kb2.
func keyboard_allowed() -> bool:
	return _keyboard_allowed()


func _keyboard_allowed() -> bool:
	return device_filter == "" or KEYBOARDS.has(device_filter)


## Геймпад, чиї підписи кнопок показувати в підказках меню: з фільтром --device — лише він (клавіатурний фільтр —
## жоден, підписи типові), без фільтра — перший підключений; онлайн (follow_last_device) — активний пристрій гравця
## (поки нічого не натиснуто — як без нього). −1 — немає.
func hint_pad() -> int:
	var pads := connected_pads()
	# Онлайн: підказки — активного пристрою (клавіатура — клавіші, навіть коли геймпад підключено)
	if follow_last_device and slots[0] != "":
		var active := _pad_number(slots[0]) if slots[0].begins_with("pad") else -1
		return active if pads.has(active) else -1
	if device_filter == "":
		return pads[0] if not pads.is_empty() else -1
	if device_filter.begins_with("pad") and pads.has(device_filter.substr(3).to_int()):
		return device_filter.substr(3).to_int()
	return -1


## Перекладена назва пристрою слота або "" для вільного слота.
func slot_name(slot: int) -> String:
	var id := slots[slot]
	if id == "":
		return ""
	if KEYBOARDS.has(id):
		# Онлайн клавіатура — один пристрій із двох половин (з фільтром --device половина одна — її назва)
		if follow_last_device and device_filter == "":
			return tr(KEYBOARD_WHOLE_NAME)
		return tr(KEYBOARDS[id].name)
	return tr(FAMILY_NAMES[pad_family(int(id.substr(3)))])


## Підпис кнопки дії (X) для пристрою слота: для підказки над героєм.
func action_label(slot: int) -> String:
	var id := slots[slot]
	if KEYBOARDS.has(id):
		return KEYBOARDS[id].action_label
	if id.begins_with("pad"):
		return pad_button_label(int(id.substr(3)), PAD_BUTTONS.action)
	return ""


## Онлайн: підписи кнопки дії над героями [роль 0, роль 1] — лише над своїм героєм (local_role),
## над героєм напарника порожньо (кульку там не малюємо). Роль поза 0..1 (ще немає START) — обидва порожні.
static func online_action_labels(local_role: int, local_label: String) -> Array[String]:
	var out: Array[String] = ["", ""]
	if local_role == 0 or local_role == 1:
		out[local_role] = local_label
	return out


## Підказка, як приєднатися: кнопки підключених, але ще не зайнятих геймпадів + клавіатура.
func join_hint() -> String:
	var parts: Array[String] = []
	for d in connected_pads():
		if slots.has("pad%d" % d) or _shadows.has("pad%d" % d) or not _device_allowed("pad%d" % d):
			continue
		var label := pad_button_label(d, PAD_BUTTONS.jump)
		if not parts.has(label):
			parts.append(label)
	for id: String in KEYBOARDS:
		if not slots.has(id) and _device_allowed(id):
			parts.append(KEYBOARDS[id].jump_label)
	return " / ".join(parts)


func pad_button_label(device: int, button: JoyButton) -> String:
	return family_button_label(pad_family(device), button)


## Напис на кнопці геймпада цієї родини (A, ✕, RB, R1, Menu, Options…); "?" — кнопки немає в BUTTON_LABELS.
static func family_button_label(family: int, button: JoyButton) -> String:
	if not BUTTON_LABEL_INDEX.has(button):
		return "?"
	return BUTTON_LABELS[family][BUTTON_LABEL_INDEX[button]]


## Напис на клавіші клавіатури для підказок (латиницею, як на клавіші): A, Space, Enter, /, ;.
static func key_label(key: Key) -> String:
	return KEY_LABELS[key] if KEY_LABELS.has(key) else OS.get_keycode_string(key)


## Визначає тип геймпада за USB vendor id, а якщо його немає — за назвою.
func pad_family(device: int) -> PadFamily:
	if pads_override != null:
		return PadFamily.GENERIC # підставний геймпад тесту: рушій про нього нічого не знає
	var info := Input.get_joy_info(device)
	var vendor := int(str(info.get("vendor_id", "0")))
	match vendor:
		VENDOR_MICROSOFT: return PadFamily.XBOX
		VENDOR_SONY: return PadFamily.PLAYSTATION
		VENDOR_NINTENDO: return PadFamily.NINTENDO
	return family_from_name(Input.get_joy_name(device))


static func family_from_name(raw_name: String) -> PadFamily:
	var n := raw_name.to_lower()
	for key in ["xbox", "xinput", "microsoft"]:
		if key in n:
			return PadFamily.XBOX
	for key in ["playstation", "dualsense", "dualshock", "ps3", "ps4", "ps5", "sony"]:
		if key in n:
			return PadFamily.PLAYSTATION
	for key in ["nintendo", "switch", "pro controller", "joy-con"]:
		if key in n:
			return PadFamily.NINTENDO
	return PadFamily.GENERIC


## Вібрація геймпада гравця (клавіатура ігнорується).
func rumble_slot(slot: int, strength: float, seconds: float) -> void:
	_rumble(slots[slot], strength, seconds)


func _read_all() -> Dictionary:
	var out := {}
	for id: String in KEYBOARDS:
		if not _device_allowed(id):
			continue
		var map: Dictionary = KEYBOARDS[id]
		var move := (1.0 if _held(map.right) else 0.0) - (1.0 if _held(map.left) else 0.0)
		# Вертикаль клавіатури (для прицілу кидка): клавіша стрибка — вгору, клавіша удару — вниз
		var move_y := (1.0 if _held(map.bump) else 0.0) - (1.0 if _held(map.jump) else 0.0)
		# Клавіші — цифровий напрямок: приціл кидка обертається плавно, а не стрибає між 8 напрямками
		out[id] = {"move_x": move, "move_y": move_y, "jump": _held(map.jump), "bump": _held(map.bump),
				"action": _held(map.action), "ability": _held(map.ability), "aim_digital": true, "dash": _held(map.dash), "leave": false}

	for d in connected_pads():
		if not _device_allowed("pad%d" % d):
			continue
		var move := _axis(d, JOY_AXIS_LEFT_X)
		var dpad := false # хрестовина, як і клавіші, — цифровий напрямок
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_LEFT):
			move = -1.0
			dpad = true
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_RIGHT):
			move = 1.0
			dpad = true
		var move_y := _axis(d, JOY_AXIS_LEFT_Y)
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_UP):
			move_y = -1.0
			dpad = true
		if Input.is_joy_button_pressed(d, JOY_BUTTON_DPAD_DOWN):
			move_y = 1.0
			dpad = true
		out["pad%d" % d] = {
			"move_x": move,
			"move_y": move_y,
			"jump": Input.is_joy_button_pressed(d, PAD_BUTTONS.jump),
			"bump": Input.is_joy_button_pressed(d, PAD_BUTTONS.bump),
			"action": Input.is_joy_button_pressed(d, PAD_BUTTONS.action),
			"ability": Input.is_joy_button_pressed(d, PAD_BUTTONS.ability),
			"aim_digital": dpad,
			"dash": Input.is_joy_button_pressed(d, PAD_BUTTONS.dash), # RB / R1 / R
			"leave": Input.is_joy_button_pressed(d, PAD_BUTTONS.leave),
			# Start у Sim не йде (меню читає його окремо): тут лише як ознака, що геймпад узяли в руки (SWITCH_BUTTONS)
			"pause": Input.is_joy_button_pressed(d, PAD_MENU_BUTTONS.toggle),
		}
	return out


## Вісь стіка з мертвою зоною, розтягнута до -1..1.
func _axis(device: int, axis: JoyAxis) -> float:
	var a := Input.get_joy_axis(device, axis)
	if absf(a) <= DEADZONE:
		return 0.0
	return (a - signf(a) * DEADZONE) / (1.0 - DEADZONE)


func _held(keys: Array) -> bool:
	for k in keys:
		if Input.is_physical_key_pressed(k):
			return true
	return false


## Вібрація йде й на тіні геймпада: це той самий фізичний пристрій, і невідомо, через який інтерфейс
## драйвер приймає вібрацію.
func _rumble(id: String, strength: float, seconds: float) -> void:
	if not id.begins_with("pad"):
		return
	Input.start_joy_vibration(_pad_number(id), strength * 0.5, strength, seconds)
	for shadow: String in _shadows:
		if _shadows[shadow] == id:
			Input.start_joy_vibration(_pad_number(shadow), strength * 0.5, strength, seconds)
