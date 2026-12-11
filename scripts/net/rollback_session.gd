class_name RollbackSession
extends RefCounted
## Ядро rollback-неткоду для одного ПК (P7 крок 3, ADR-0015, docs/design/online-p7.md). Чиста логіка: без вузлів,
## часу рушія, вводу й мережі. Керує одним GameFlow: передбачає ввід напарника, відкочується до першого хибно
## передбаченого кадру й повторює кадри вже зі справжнім вводом.
##
## Кадр — номер кроку GameFlow у сесії (як у Lockstep). current_frame — наступний кадр, який буде симульовано.
## Свій ввід, поданий на тіку, планується на кадр current_frame + input_delay (add_local_input); перші input_delay
## кадрів обидва ПК заповнюють нейтральним вводом — вони підтверджені наперед.
##
## Передбачення вводу напарника: якщо справжній ввід кадру вже прийшов (зокрема не по порядку) — він, інакше повтор
## найновішого вже отриманого вводу з кадром < f (як «останнє отримане» в GGPO; не далі за _remote_contig), той самий
## словник. Ввід зберігається квантованим
## (NetProtocol.quantize_input), тож передбачений і підтверджений порівнюються бітово так само, як їх бачить мережа.
##
## Відкат: якщо підтверджений ввід кадру F, уже симульованого, відрізняється від того, з яким F симулювали, —
## на початку advance() стан повертається зі знімка F (GameFlow.load_state) і кадри F..current_frame−1 повторюються.
## Знімок стану на ПОЧАТКУ кожного кадру лежить у кільці (_snaps). Далі current_frame + max_prediction не забігаємо:
## кадр можна симулювати, лише якщо current_frame ≤ remote_confirmed() + max_prediction, інакше advance() — «стоп».
##
## Команди сесії (ADR-0015: не передбачаються, лише підтверджені кадри): команди, додані до вводу кадру F (будь-якого
## слота), застосовуються до GameFlow на кадрі F + command_lead (= max_prediction + 1). Через ліміт передбачення кадр F
## гарантовано підтверджено до симуляції F + command_lead, тож команди відомі точно, а в повторі застосовуються так
## само, як уперше. Порядок — як у GameFlow.step_frame (слот 0, потім слот 1).
##
## Побічні ефекти: кожен симульований кадр (і новий, і повтор) кладе в effects запис {frame, replay, confirmed, result
## (результат GameFlow.step_frame), events (копія sim.events, якщо Sim ступив)}. Без дедупу: що показувати, вирішує
## FramePresenter (крок 6). confirmed = true означає остаточний прогін кадру: він уже ніколи не повториться.
##
## Хеші: після кожного кадру (кратного hash_interval) рахується GameFlow.state_hash(); для звірки між ПК віддається
## лише хеш підтвердженого кадру (confirmed_frame / confirmed_hash) — коли ввід обох відомий і можливий повтор уже
## зроблено. Хеші передбачених кадрів назовні не виходять.
##
## Порушення інваріантів (знімка кадру відкату вже немає в кільці; команди непідтвердженого кадру — так буває, якщо
## параметри сесії на двох ПК різні чи хтось змінив їх посеред гри) не пропускаються мовчки й у release: сесія
## переходить у стан fault (Fault, fault_frame), push_error, і далі advance() лише повертає false. Мережевий шар
## (RollbackNet) показує це так само, як розсинхрон.
##
## Типовий цикл на тіку 60 Гц: add_remote_input() для всього, що прийшло; якщо wants_local_input() — add_local_input();
## advance(); забрати take_effects(); якщо sim_replaced — перечитати flow.sim.

## Порушення інваріанту сесії: стан далі не можна вважати правильним.
enum Fault { NONE, SNAPSHOT_LOST, UNCONFIRMED_COMMANDS }

## Затримка свого вводу за замовчуванням, кадрів (≈33 мс): решту затримки мережі маскує передбачення.
const INPUT_DELAY := 2
## На скільки кадрів максимум симулюємо наперед без вводу напарника (200 мс). Далі гра стоїть, як у lockstep.
## 8 кадрів (типове значення GGPO) вистачало лише на рівну мережу: при RTT ≈ 120 мс підтверджений кадр і так відстає
## на 4–5 кадрів, і кожен сплеск затримки понад ≈50 мс (Wi-Fi, реле) упирав гру в ліміт — у плейтесті 2026-12-10 це
## 24 зупинки за 10 с. 12 кадрів переживають сплески до ≈120 мс при RTT 120 мс і дають запас для RTT 200–250 мс
## (tools/net_lab.gd). Ціна: глибший відкат (12 кадрів ≈ 1 мс) і довша затримка команд сесії (COMMAND_LEAD).
const MAX_PREDICTION := 12
## Через скільки кадрів після кадру вводу застосовується команда сесії (MAX_PREDICTION + 1 кадр). Від натискання до
## спрацювання паузи, рестарту чи вибору кімнати минає input_delay + COMMAND_LEAD = 14–16 кадрів ≈ 233–267 мс, зате
## команди ніколи не передбачаються й не перетинають відкат. Меншим за ліміт передбачення + 1 його не зробити: кадр
## F + command_lead не можна симулювати, доки кадр F не підтверджено, тож command_lead і є лімітом передбачення.
const COMMAND_LEAD := MAX_PREDICTION + 1
## Скільки останніх хешів кадрів тримаємо (кільце): з запасом більше за вікно передбачення, щоб власник встиг
## забрати хеші всіх нових підтверджених кадрів навіть після довгої зупинки.
const HASH_RING := 64
## Як часто рахувати хеш стану за замовчуванням: частота протоколу (NetProtocol.HASH_INTERVAL); інше значення —
## лише для офлайн-тестів ядра.
const DEFAULT_HASH_INTERVAL := NetProtocol.HASH_INTERVAL
## Скільки останніх команд сесії (пауза, перезапуск, вибір кімнати) пам'ятаємо для дампу розсинхрону: команди рідкісні,
## тож це хвилини гри — більше, ніж вікно історії вводу.
const COMMAND_LOG := 64

var flow: GameFlow
var local_slot := 0
var remote_slot := 1
var input_delay := INPUT_DELAY
var max_prediction := MAX_PREDICTION
var command_lead := COMMAND_LEAD
var hash_interval := DEFAULT_HASH_INTERVAL
## Наступний кадр до симуляції (скільки кадрів симульовано).
var current_frame := 0

## Лічильники для HUD і тестів.
var rollbacks := 0
## Скільки кадрів повторено після відкатів усього.
var replayed_frames := 0
## Найбільша глибина відкату (current_frame − F), кадрів.
var max_depth := 0
## Скільки викликів advance() повернули «стоп» (ліміт передбачення чи немає свого вводу).
var stall_frames := 0
## Скільки відкатів повернули іншу кімнату (GameFlow.load_state перебудував Sim).
var room_rebuilds := 0
## Порушення інваріанту (Fault) і кадр, на якому його виявлено (−1 — немає). Після нього сесія стоїть.
var fault := Fault.NONE
var fault_frame := -1
## За останній advance(): GameFlow.sim замінено (відкат через межу кімнати чи зміна кімнати) — малюванню перечитати.
var sim_replaced := false

## Записи симульованих кадрів з останнього take_effects() (див. опис класу).
var effects: Array[Dictionary] = []

## Ввід за кадрами (кадр → квантований ввід) і команди (кадр → [{cmd, arg}]) кожного слота: [слот 0, слот 1].
var _inputs: Array[Dictionary] = [{}, {}]
var _commands: Array[Dictionary] = [{}, {}]
## Наступний свій кадр, на який буде запланований ввід.
var _local_next := 0
## Найдальший кадр напарника, до якого маємо весь ввід поспіль.
var _remote_contig := -1
## Ввід напарника, з яким кожен симульований кадр симулювали востаннє (кадр → ввід): для пошуку розбіжності.
var _used_remote := {}
## Найраніший симульований кадр, де підтверджений ввід напарника не збігся з використаним (−1 — немає).
var _first_wrong := -1
## Кільце знімків стану на початку кадру: _snaps[f % n] = знімок, _snap_frames[f % n] = f.
var _snaps: Array = []
var _snap_frames := PackedInt64Array()
## Кільце хешів стану після кадру: _hashes[f % HASH_RING] = хеш, _hash_frames — номер кадру (−1 — порожньо).
var _hashes := PackedInt64Array()
var _hash_frames := PackedInt64Array()
var _neutral := NetProtocol.quantize_input({})
## Журнал останніх команд сесії обох слотів у порядку надходження: [{frame, slot, cmd, arg}] (лише для дампу
## розсинхрону; на гру не впливає).
var _command_log: Array[Dictionary] = []


func _init(flow_value: GameFlow, local_slot_value: int, input_delay_value: int = INPUT_DELAY,
		max_prediction_value: int = MAX_PREDICTION, hash_interval_value: int = DEFAULT_HASH_INTERVAL) -> void:
	assert(local_slot_value == 0 or local_slot_value == 1, "RollbackSession: слот 0 або 1")
	assert(input_delay_value >= 0 and max_prediction_value >= 1, "RollbackSession: затримка ≥ 0, передбачення ≥ 1")
	flow = flow_value
	local_slot = local_slot_value
	remote_slot = 1 - local_slot_value
	input_delay = input_delay_value
	max_prediction = max_prediction_value
	command_lead = max_prediction + 1
	hash_interval = maxi(hash_interval_value, 1)
	# Глибина відкату ≤ max_prediction, плюс поточний кадр і запас
	var n := max_prediction + 2
	_snaps.resize(n)
	_snap_frames.resize(n)
	_snap_frames.fill(-1)
	_hashes.resize(HASH_RING)
	_hash_frames.resize(HASH_RING)
	_hash_frames.fill(-1)
	# Перші input_delay кадрів обидва ПК знають наперед: нейтральний ввід
	for f in input_delay:
		for slot in 2:
			_inputs[slot][f] = _neutral
			_commands[slot][f] = []
	_local_next = input_delay
	_remote_contig = input_delay - 1


# --- Ввід ---

## Чи чекає сесія свого вводу на кадр current_frame + input_delay (на кожен кадр — рівно один раз).
func wants_local_input() -> bool:
	return _local_next <= current_frame + input_delay


## Свій ввід і команди сесії ([{cmd, arg}]) на наступний незаповнений кадр — при виклику щотіку перед advance() це
## рівно current_frame + input_delay. Повертає номер кадру або −1, якщо ввід на цей кадр уже є (сесія стоїть).
func add_local_input(inp: Dictionary, commands: Array = []) -> int:
	if not wants_local_input():
		return -1
	var f := _local_next
	_inputs[local_slot][f] = NetProtocol.quantize_input(inp)
	_commands[local_slot][f] = _clean_commands(commands)
	_log_commands(f, local_slot)
	_local_next += 1
	return f


## Підтверджений ввід напарника на кадр frame (може приходити із запізненням, пачками, дублікатами й не по порядку).
## Старе й дублікати ігноруються. Якщо кадр уже симульовано з іншим вводом — наступний advance() відкотиться.
## Кадри далі за current_frame + history_frames() теж відкидаються (зіпсований пакет не лишає сміття назавжди):
## напарник не може планувати ввід далі за current_frame + 2·input_delay + max_prediction + 3 (він симулює не далі за
## наш ввід + max_prediction), а history_frames() з запасом більше. Повертає true, якщо ввід новий.
func add_remote_input(frame: int, inp: Dictionary, commands: Array = []) -> bool:
	if frame <= _remote_contig or frame > current_frame + history_frames() or _inputs[remote_slot].has(frame):
		return false
	var q := NetProtocol.quantize_input(inp)
	_inputs[remote_slot][frame] = q
	_commands[remote_slot][frame] = _clean_commands(commands)
	_log_commands(frame, remote_slot)
	if frame < current_frame and _used_remote.has(frame) and _used_remote[frame] != q:
		_first_wrong = frame if _first_wrong < 0 else mini(_first_wrong, frame)
	while _inputs[remote_slot].has(_remote_contig + 1):
		_remote_contig += 1
	return true


## Останній кадр напарника, до якого маємо весь ввід поспіль.
func remote_confirmed() -> int:
	return _remote_contig


## Наступний свій кадр, на який буде запланований ввід.
func local_next() -> int:
	return _local_next


## Скільки останніх кадрів історії вводу тримаємо (свій ввід для перевідправки, команди й ввід для повтору).
func history_frames() -> int:
	return 2 * max_prediction + input_delay + command_lead + 4


## Свій квантований ввід і команди на кадр frame ({} — немає): для пакета напарнику.
func local_frame(frame: int) -> Dictionary:
	if not _inputs[local_slot].has(frame):
		return {}
	return {"input": _inputs[local_slot][frame], "commands": _commands[local_slot][frame]}


# --- Кадри ---

## Чи можна симулювати current_frame: є свій ввід і не перевищено ліміт передбачення.
func can_advance() -> bool:
	return _inputs[local_slot].has(current_frame) and current_frame <= _remote_contig + max_prediction


## План кадру: спершу відкат і повтор, якщо підтверджений ввід напарника розійшовся з передбаченим, далі крок
## current_frame. Повертає false («стоп»), якщо поточний кадр симулювати не можна (повтор однаково виконується,
## щоб підтверджені хеші йшли далі).
func advance() -> bool:
	sim_replaced = false
	if fault != Fault.NONE:
		return false
	if _first_wrong >= 0:
		_rollback(_first_wrong)
		_first_wrong = -1
		if fault != Fault.NONE:
			return false
	if not can_advance():
		stall_frames += 1
		return false
	if not _simulate(current_frame, false):
		return false
	current_frame += 1
	_prune()
	return true


## Останній кадр, де відомий ввід обох і стан остаточний (повтор, якщо був потрібен, уже зроблено); −1 — немає
## (зокрема після помилки сесії: її стан уже не остаточний, хеші назовні не віддаються).
func confirmed_frame() -> int:
	if fault != Fault.NONE:
		return -1
	var f := mini(_remote_contig, current_frame - 1)
	if _first_wrong >= 0:
		f = mini(f, _first_wrong - 1)
	return f


## Хеш GameFlow.state_hash() після підтвердженого кадру frame. 0 — кадр не підтверджено, хеш на ньому не рахується
## (hash_interval) або він уже вийшов з кільця (HASH_RING).
func confirmed_hash(frame: int) -> int:
	if frame < 0 or frame > confirmed_frame():
		return 0
	var i := frame % HASH_RING
	return _hashes[i] if _hash_frames[i] == frame else 0


## Чи рахується хеш на кадрі frame.
func wants_hash(frame: int) -> bool:
	return frame % hash_interval == 0


## Забирає накопичені записи симульованих кадрів.
func take_effects() -> Array[Dictionary]:
	var out := effects
	effects = []
	return out


## Лічильники одним словником (HUD, тести).
func stats() -> Dictionary:
	return {"frame": current_frame, "confirmed": confirmed_frame(), "rollbacks": rollbacks,
			"replayed": replayed_frames, "max_depth": max_depth, "stalls": stall_frames, "rebuilds": room_rebuilds,
			"fault": fault}


# --- Діагностика (дамп розсинхрону, P7 крок 9) ---

## Стан GameFlow (формат GameFlow.save_state) ПІСЛЯ кадру frame: знімок початку кадру frame + 1 з кільця або, якщо
## frame — останній симульований кадр, копія поточного стану. [] — знімка вже немає в кільці, кадр ще не симульовано
## або сесія зупинена помилкою (поточний стан тоді може бути посеред повтору). Остаточний він лише для підтвердженого
## кадру (frame ≤ confirmed_frame()): знімки передбачених кадрів ще можуть переписатись відкатом.
func state_after(frame: int) -> Array:
	var g := frame + 1
	if g < 0 or g > current_frame:
		return []
	if g == current_frame:
		return flow.save_state() if fault == Fault.NONE else []
	var i := g % _snaps.size()
	return _snaps[i] if _snap_frames[i] == g else []


## Журнал вводу за вікно історії (history_frames() кадрів до поточного і заплановані наперед): [{frame, simulated,
## local — свій квантований ввід ({} — ще немає), remote — ввід напарника ({} — невідомий і кадр не симульовано),
## remote_confirmed — справжній ввід напарника (false — передбачений, з яким кадр симулювали)}], за зростанням кадру.
func input_log() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var to := maxi(_local_next, current_frame)
	for f in range(maxi(0, current_frame - history_frames()), to):
		var confirmed: bool = _inputs[remote_slot].has(f)
		var remote: Dictionary = _inputs[remote_slot][f] if confirmed else _used_remote.get(f, {})
		out.append({"frame": f, "simulated": f < current_frame, "local": _inputs[local_slot].get(f, {}),
				"remote": remote, "remote_confirmed": confirmed})
	return out


## Останні команди сесії обох слотів (не більше COMMAND_LOG): [{frame — кадр вводу, slot, cmd, arg}]; застосовуються
## на кадрі frame + command_lead.
func command_log() -> Array[Dictionary]:
	return _command_log.duplicate(true)


# --- Внутрішнє ---

## Дописує команди кадру frame слота slot у журнал для дампу.
func _log_commands(frame: int, slot: int) -> void:
	for c: Dictionary in _commands[slot][frame]:
		_command_log.append({"frame": frame, "slot": slot, "cmd": int(c.cmd), "arg": int(c.arg)})
	while _command_log.size() > COMMAND_LOG:
		_command_log.pop_front()


## Відкат до кадру frame і повтор до current_frame − 1.
func _rollback(frame: int) -> void:
	var i := frame % _snaps.size()
	if _snap_frames[i] != frame:
		_fail(Fault.SNAPSHOT_LOST, frame)
		return
	var depth := current_frame - frame
	rollbacks += 1
	replayed_frames += depth
	max_depth = maxi(max_depth, depth)
	if flow.load_state(_snaps[i]):
		room_rebuilds += 1
		sim_replaced = true
	for f in range(frame, current_frame):
		if not _simulate(f, true):
			return


## Симулює кадр f: знімок стану на початку, ввід (передбачений чи підтверджений), команди з кадру f − command_lead,
## крок GameFlow, хеш і запис ефектів. false — кадр не симульовано: команди кадру f − command_lead ще не підтверджені
## (Fault.UNCONFIRMED_COMMANDS; при правильних параметрах неможливо, бо ліміт передбачення < command_lead).
func _simulate(f: int, replay: bool) -> bool:
	if f - command_lead > _remote_contig:
		_fail(Fault.UNCONFIRMED_COMMANDS, f - command_lead)
		return false
	var si := f % _snaps.size()
	_snaps[si] = flow.save_state()
	_snap_frames[si] = f
	var remote := _remote_input(f)
	_used_remote[f] = remote
	var inputs: Array = [{}, {}]
	inputs[local_slot] = _inputs[local_slot][f]
	inputs[remote_slot] = remote
	var result := flow.step_frame({"inputs": inputs, "commands": _commands_at(f - command_lead)})
	if result.room_started:
		sim_replaced = true
	if wants_hash(f):
		var hi := f % HASH_RING
		_hashes[hi] = flow.state_hash()
		_hash_frames[hi] = f
	var events: Array[Dictionary] = []
	if result.stepped:
		events = flow.sim.events.duplicate(true)
	effects.append({"frame": f, "replay": replay, "confirmed": f <= _remote_contig, "result": result,
			"events": events})
	return true


## Ввід напарника на кадр f: справжній, якщо вже прийшов, інакше найновіший отриманий з кадром < f. Пошук униз до
## _remote_contig — не більше max_prediction + 1 кроків (f ≤ _remote_contig + max_prediction).
func _remote_input(f: int) -> Dictionary:
	var known: Dictionary = _inputs[remote_slot]
	if known.has(f):
		return known[f]
	for g in range(f - 1, _remote_contig - 1, -1):
		if known.has(g):
			return known[g]
	return _neutral


## Команди сесії, додані до вводу кадру f, у форматі GameFlow.step_frame: [{slot, cmd, arg}], слот 0, потім слот 1.
## Кадр f на момент виклику завжди підтверджений (перевіряє _simulate).
func _commands_at(f: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if f < 0:
		return out
	for slot in 2:
		for c: Dictionary in _commands[slot].get(f, []):
			out.append({"slot": slot, "cmd": int(c.cmd), "arg": int(c.get("arg", 0))})
	return out


## Перше порушення інваріанту: запам'ятати, повідомити в журнал і зупинити сесію.
func _fail(kind: Fault, frame: int) -> void:
	if fault != Fault.NONE:
		return
	fault = kind
	fault_frame = frame
	push_error("RollbackSession: %s на кадрі %d (поточний %d) — сесію зупинено" % [Fault.keys()[kind], frame,
			current_frame])


## Команди без NONE у вигляді [{cmd, arg}] (копія: власник може змінювати свій масив далі).
static func _clean_commands(commands: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in commands:
		var cmd := int(c.get("cmd", NetProtocol.Cmd.NONE))
		if cmd != NetProtocol.Cmd.NONE:
			out.append({"cmd": cmd, "arg": int(c.get("arg", 0))})
	return out


## Прибирає історію, яка вже не знадобиться. Найглибший повтор — кадр current_frame − max_prediction, і йому потрібні
## команди кадру на command_lead раніше; передбачення бере ввід кадру _remote_contig (він завжди новіший). Свій ввід
## тримаємо довше (history_frames()): напарник може ще не мати наших кадрів аж до current_frame − 2·max_prediction −
## input_delay − 2 (він симулює не далі за наш ввід + max_prediction), і власник пакетів має змогу їх перевідправити.
func _prune() -> void:
	var old := current_frame - history_frames() - 1
	if old < 0:
		return
	# Щокадру прибирається рівно один найстаріший кадр (current_frame росте на 1), тож обходу словників не треба
	for slot in 2:
		_inputs[slot].erase(old)
		_commands[slot].erase(old)
	_used_remote.erase(old)
