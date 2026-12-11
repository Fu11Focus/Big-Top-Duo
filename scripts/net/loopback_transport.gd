class_name LoopbackTransport
extends NetTransport
## Транспорт у пам'яті для headless-тестів онлайну (крок 5 P6): пара з'єднаних кінців зі спільним каналом, який
## моделює затримку, джитер, втрату й перемішування пакетів. Час керує тест: Link.set_time_usec / advance_usec;
## часу рушія тут немає. Випадковість — лише RandomNumberGenerator каналу із seed: той самий сценарій відправок дає
## ту саму долю кожного пакета.
##
## Ненадійний канал: кожен пакет окремо може загубитися (loss) і отримує затримку latency ± jitter, тож пакети
## перемішуються самі. Надійний канал: без втрат і строго в порядку відправки (пакет не обганяє попередній),
## затримка та сама.
##
## Режим «реле поверх TCP» (Link.set_relay; так ходить трафік через реле Tailscale DERP, коли пряме з'єднання не
## встановилось): усі пакети в кожен бік — одним потоком, строго по порядку, без втрат, але з періодичними сплесками
## затримки (head-of-line: TCP перевідправляє загублений сегмент, і все, що надіслано за цей час, чекає й потім
## приходить пачкою). Сплески в кожен бік — свої, розклад береться з того самого RNG каналу. Поки режим не ввімкнено,
## RNG використовується так само, як раніше, тож наявні сценарії не змінюються. Ті самі сплески без реле (Wi-Fi,
## перевантажений маршрут; втрати й перемішування лишаються) — Link.set_bursts.

## Спільний канал пари кінців: годинник, черги в польоті, налаштування мережі й лічильники.
class Link:
	extends RefCounted
	## Затримка в один бік, мкс.
	var latency_usec := 0
	## Розкид затримки ± навколо latency_usec, мкс (рівномірно).
	var jitter_usec := 0
	## Частка загублених пакетів ненадійного каналу, 0..1.
	var loss := 0.0
	## Частка пакетів ненадійного каналу, що приходять двічі (дубль має свою затримку), 0..1.
	var duplicate_chance := 0.0
	var now_usec := 0
	var rng := RandomNumberGenerator.new()
	## Лічильники для статистики тесту.
	var sent := 0
	var lost := 0
	var delivered := 0
	## Реле поверх TCP (set_relay): усі пакети по порядку (in_order) і сплески затримки: пауза між сплесками
	## spike_gap_min..max і тривалість spike_min..max, мкс (0 — без сплесків). Лічильник запланованих сплесків — для тесту.
	var in_order := false
	var spike_gap_min_usec := 0
	var spike_gap_max_usec := 0
	var spike_min_usec := 0
	var spike_max_usec := 0
	var spikes := 0
	## Пакети в польоті до кінця 0 і 1: [{at, seq, bytes}], відсортовані за (at, seq).
	var _queues: Array = [[], []]
	## Час прибуття останнього надійного пакета до кожного кінця: наступний не може прийти раніше.
	var _reliable_last: Array[int] = [0, 0]
	## Реле: час прибуття останнього пакета до кожного кінця (потік по порядку), початок і кінець поточного чи
	## наступного сплеску в кожен бік (−1 — розклад ще не почато).
	var _ordered_last: Array[int] = [0, 0]
	var _spike_start: Array[int] = [-1, -1]
	var _spike_end: Array[int] = [-1, -1]
	var _seq := 0

	## Вмикає режим реле поверх TCP: по порядку, без втрат, сплески затримки тривалістю spike_min..spike_max мс
	## раз на gap_min..gap_max мс у кожен бік.
	func set_relay(gap_min_ms: float, gap_max_ms: float, spike_min_ms: float, spike_max_ms: float) -> void:
		in_order = true
		loss = 0.0
		spike_gap_min_usec = roundi(gap_min_ms * 1000.0)
		spike_gap_max_usec = roundi(gap_max_ms * 1000.0)
		spike_min_usec = roundi(spike_min_ms * 1000.0)
		spike_max_usec = roundi(spike_max_ms * 1000.0)

	## Сплески без реле (Wi-Fi, перевантажений маршрут): ненадійні пакети, як і раніше, губляться й перемішуються, але
	## раз на gap_min..gap_max мс у кожен бік усе, надіслане за spike_min..spike_max мс, приходить пачкою після сплеску.
	func set_bursts(gap_min_ms: float, gap_max_ms: float, spike_min_ms: float, spike_max_ms: float) -> void:
		spike_gap_min_usec = roundi(gap_min_ms * 1000.0)
		spike_gap_max_usec = roundi(gap_max_ms * 1000.0)
		spike_min_usec = roundi(spike_min_ms * 1000.0)
		spike_max_usec = roundi(spike_max_ms * 1000.0)

	func set_time_usec(t: int) -> void:
		assert(t >= now_usec, "LoopbackTransport: час не йде назад")
		now_usec = t

	func advance_usec(dt: int) -> void:
		set_time_usec(now_usec + dt)

	func _delay() -> int:
		var d := latency_usec
		if jitter_usec > 0:
			d += rng.randi_range(-jitter_usec, jitter_usec)
		return maxi(d, 0)

	## Найраніший час прибуття пакета, надісланого зараз до кінця to, через сплеск: усе, надіслане під час сплеску,
	## приходить разом після його кінця (+ звичайна затримка); поза сплеском — 0.
	func _spike_release(to: int) -> int:
		if spike_max_usec <= 0:
			return 0
		if _spike_start[to] < 0:
			_schedule_spike(to, now_usec)
		while now_usec >= _spike_end[to]:
			_schedule_spike(to, _spike_end[to])
		if now_usec >= _spike_start[to]:
			return _spike_end[to] + latency_usec
		return 0

	func _schedule_spike(to: int, after: int) -> void:
		_spike_start[to] = after + rng.randi_range(spike_gap_min_usec, spike_gap_max_usec)
		_spike_end[to] = _spike_start[to] + rng.randi_range(spike_min_usec, spike_max_usec)
		spikes += 1

	func _send(to: int, bytes: PackedByteArray, reliable: bool) -> void:
		sent += 1
		if in_order:
			# Реле поверх TCP: один потік у кожен бік — без втрат, не обганяє попередній, сплески затримують усе
			var t := maxi(maxi(now_usec + _delay(), _spike_release(to)), _ordered_last[to])
			_ordered_last[to] = t
			_enqueue(to, t, bytes)
			return
		if reliable:
			var at := maxi(now_usec + _delay(), _reliable_last[to])
			_reliable_last[to] = at
			_enqueue(to, at, bytes)
			return
		if loss > 0.0 and rng.randf() < loss:
			lost += 1
			return
		# Сплеск (set_bursts) затримує пакет до свого кінця; без сплесків _spike_release — 0 і RNG не чіпає
		_enqueue(to, maxi(now_usec + _delay(), _spike_release(to)), bytes)
		if duplicate_chance > 0.0 and rng.randf() < duplicate_chance:
			_enqueue(to, maxi(now_usec + _delay(), _spike_release(to)), bytes)

	func _enqueue(to: int, at: int, bytes: PackedByteArray) -> void:
		var q: Array = _queues[to]
		var item := {"at": at, "seq": _seq, "bytes": bytes.duplicate()}
		_seq += 1
		# Вставка за часом прибуття; рівні — у порядку відправки (seq зростає)
		var i := q.size()
		while i > 0 and int(q[i - 1].at) > at:
			i -= 1
		q.insert(i, item)

	func _poll(to: int) -> Array[PackedByteArray]:
		var q: Array = _queues[to]
		var out: Array[PackedByteArray] = []
		while not q.is_empty() and int(q[0].at) <= now_usec:
			out.append(q.pop_front().bytes)
		delivered += out.size()
		return out

	## Скільки пакетів ще в польоті (до обох кінців).
	func in_flight() -> int:
		return (_queues[0] as Array).size() + (_queues[1] as Array).size()


var _link: Link
var _side := 0
## Стан з'єднання цього кінця: у пам'яті кінці з'єднані одразу; тест може «розірвати» з'єднання (set_peer_connected).
var _connected := true


func _init(link: Link, side: int) -> void:
	_link = link
	_side = side


## Пара з'єднаних кінців [0, 1] зі спільним каналом. Затримка й розкид — у мілісекундах в один бік.
static func create_pair(seed_value: int, latency_ms: float = 0.0, jitter_ms: float = 0.0,
		loss: float = 0.0) -> Array[LoopbackTransport]:
	var link := Link.new()
	link.rng.seed = seed_value
	link.latency_usec = roundi(latency_ms * 1000.0)
	link.jitter_usec = roundi(jitter_ms * 1000.0)
	link.loss = loss
	return [LoopbackTransport.new(link, 0), LoopbackTransport.new(link, 1)]


## Спільний канал (годинник і налаштування) — для тесту.
func link() -> Link:
	return _link


func send(bytes: PackedByteArray, reliable: bool) -> void:
	if not _connected:
		return
	_link._send(1 - _side, bytes, reliable)


func is_peer_connected() -> bool:
	return _connected


## Для тестів: розриває (false) або відновлює (true) з'єднання цього кінця й випромінює відповідний сигнал.
func set_peer_connected(value: bool) -> void:
	if value == _connected:
		return
	_connected = value
	if value:
		connected.emit()
	else:
		disconnected.emit()


func poll() -> Array[PackedByteArray]:
	return _link._poll(_side)
