class_name CorrectionSmoother
extends RefCounted
## Згладжування виправлень після відкату (P7 крок 7, ADR-0015) — стандартний «зсув візуальної похибки» rollback-ігор.
## Коли справжній ввід напарника розійшовся з передбаченим, відкат і повтор за один тік переносять тіла туди, де вони
## мали б бути насправді. Щоб герой не телепортувався, рендер малює «позиція симуляції + зсув»: зсув — це різниця між
## тим, де тіло щойно малювали, і його виправленою позицією; далі він експоненційно згасає до нуля. Дуже велика
## похибка (повернення на старт, інша кімната) показується одразу, без ковзання через пів екрана.
##
## Лише рендер: Sim про зсуви не знає, на детермінізм вони не впливають. Свій герой майже не має похибки (його ввід
## не передбачається), тож це переважно для героя напарника і того, що він штовхає.
##
## Порядок на тіку (main.gd, tests/rollback_lab.gd): capture(sim) до кроку джерела кадрів; after_tick(план
## FramePresenter, flow.sim) після нього; decay(delta) — щокадру рендера (WorldView._process). Нова кімната — reset().
## Без відкату виправлення рівно нульове: позиція тіла на початку нового кроку (prev) — це та сама позиція, яку
## запам'ятав capture.
##
## Виняток із «prev = позиція до кроку» — повернення тіла, що впало: Sim переписує prev героя (_check_fall) і ящика
## (повернення на старт) на нове місце, тож без жодного відкату «похибка» дорівнює відстані від місця падіння до
## місця повернення. Вона завжди більша за Sim.FALL_MARGIN (тіло на стільки нижче рівня, а повертається всередину
## рівня), тому, поки SNAP_DISTANCE ≤ Sim.FALL_MARGIN, такий зсув відкидається як «завеликий» і повернення виглядає
## стрибком, як і локально. Збільшуючи SNAP_DISTANCE понад FALL_MARGIN, цей випадок треба обробити окремо
## (tests/test_correction_smoother.gd це перевіряє).

## Як швидко згасає зсув, 1/с: за 100 мс лишається ≈22% похибки, за 150 мс — ≈10% (за кадр 60 Гц тіло проходить
## ≈22% зсуву). Менше — виправлення пливе довше й герой напарника «ковзає»; більше — видно стрибок.
const DECAY_RATE := 15.0
## Похибка, більша за стільки одиниць Sim (4 тайли), не згладжується: герой одразу з'являється на правильному місці.
## Передбачення на 12 кадрів бігу чи стрибка помиляється щонайбільше на ≈2 тайли; далі — це вже падіння в прірву й
## повернення на старт, яке має виглядати як стрибок.
const SNAP_DISTANCE := 4.0 * Sim.TILE
## Менший за це зсув (одиниць Sim, ≈0,04 px) вважаємо нулем.
const EPSILON := 0.01

## Поточні зсуви героїв (за індексом Sim.players) і ящиків (Sim.crates), одиниць Sim.
var player_offsets: Array[Vector2] = []
var crate_offsets: Array[Vector2] = []
## Позиції тіл перед тіком (capture).
var _before_players: Array[Vector2] = []
var _before_crates: Array[Vector2] = []
var _captured := false


## Нова кімната чи нова сесія: зсувів немає.
func reset() -> void:
	player_offsets.clear()
	crate_offsets.clear()
	_before_players.clear()
	_before_crates.clear()
	_captured = false


## Перед тіком джерела кадрів: де тіла зараз (стан після останнього показаного кадру).
func capture(sim: Sim) -> void:
	_before_players.clear()
	_before_crates.clear()
	for p in sim.players:
		_before_players.append(Vector2(p.x, p.y))
	for c in sim.crates:
		_before_crates.append(Vector2(c.x, c.y))
	_captured = true


## Після тіку: якщо відкат змінив минуле, різниця між запам'ятаною позицією і виправленою додається до зсуву.
## stepped — чи Sim ступив на цьому тіку новий кадр: тоді виправлена позиція того самого моменту — це prev (початок
## нового кроку), інакше (зупинка, пауза) — поточна.
func correct(sim: Sim, stepped: bool) -> void:
	if not _captured:
		return
	_captured = false
	if sim.players.size() != _before_players.size() or sim.crates.size() != _before_crates.size():
		reset() # інша кімната: порівнювати нема з чим
		return
	_fit(player_offsets, sim.players.size())
	_fit(crate_offsets, sim.crates.size())
	for i in sim.players.size():
		var p := sim.players[i]
		var now := Vector2(p.prev_x, p.prev_y) if stepped else Vector2(p.x, p.y)
		player_offsets[i] = _add(player_offsets[i], _before_players[i] - now)
	for i in sim.crates.size():
		var c := sim.crates[i]
		var now := Vector2(c.prev_x, c.prev_y) if stepped else Vector2(c.x, c.y)
		crate_offsets[i] = _add(crate_offsets[i], _before_crates[i] - now)


## Кінець тіку за планом FramePresenter.present (plan.room, plan.frames) і sim після тіку (flow.sim): нова кімната
## (Room.ROOM) — зсуви скидаються без порівняння; та сама кімната, зокрема з новим об'єктом Sim після відкату через
## межу кімнати (Room.REBIND), — запам'ятані позиції порівнюються з тілами sim (тіла — за індексом, не за об'єктом).
## Повертає, чи Sim ступив на цьому тіку новий кадр (для WorldView.hold_interpolation).
func after_tick(plan: Dictionary, sim: Sim) -> bool:
	var stepped := false
	for fr: Dictionary in plan.frames:
		if fr.stepped:
			stepped = true
	if int(plan.room) == FramePresenter.Room.ROOM:
		reset()
	else:
		correct(sim, stepped)
	return stepped


## Згасання зсувів за delta секунд рендера.
func decay(delta: float) -> void:
	var k := exp(-DECAY_RATE * delta)
	for i in player_offsets.size():
		player_offsets[i] = _shrink(player_offsets[i], k)
	for i in crate_offsets.size():
		crate_offsets[i] = _shrink(crate_offsets[i], k)


## Зсув героя з індексом i (нуль, якщо такого немає).
func player_offset(i: int) -> Vector2:
	return player_offsets[i] if i >= 0 and i < player_offsets.size() else Vector2.ZERO


## Зсув ящика з індексом i.
func crate_offset(i: int) -> Vector2:
	return crate_offsets[i] if i >= 0 and i < crate_offsets.size() else Vector2.ZERO


## Чи є зараз хоч один ненульовий зсув (для тестів і налагодження).
func is_active() -> bool:
	for o in player_offsets:
		if o != Vector2.ZERO:
			return true
	for o in crate_offsets:
		if o != Vector2.ZERO:
			return true
	return false


static func _add(offset: Vector2, error: Vector2) -> Vector2:
	if error == Vector2.ZERO:
		return offset
	var out := offset + error
	# Завелика похибка — показати правильне місце одразу
	return Vector2.ZERO if out.length() > SNAP_DISTANCE else out


static func _shrink(offset: Vector2, k: float) -> Vector2:
	var out := offset * k
	return Vector2.ZERO if out.length() < EPSILON else out


static func _fit(arr: Array[Vector2], n: int) -> void:
	if arr.size() != n:
		arr.resize(n)
		arr.fill(Vector2.ZERO)
