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
	## Пакети в польоті до кінця 0 і 1: [{at, seq, bytes}], відсортовані за (at, seq).
	var _queues: Array = [[], []]
	## Час прибуття останнього надійного пакета до кожного кінця: наступний не може прийти раніше.
	var _reliable_last: Array[int] = [0, 0]
	var _seq := 0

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

	func _send(to: int, bytes: PackedByteArray, reliable: bool) -> void:
		sent += 1
		if reliable:
			var at := maxi(now_usec + _delay(), _reliable_last[to])
			_reliable_last[to] = at
			_enqueue(to, at, bytes)
			return
		if loss > 0.0 and rng.randf() < loss:
			lost += 1
			return
		_enqueue(to, now_usec + _delay(), bytes)
		if duplicate_chance > 0.0 and rng.randf() < duplicate_chance:
			_enqueue(to, now_usec + _delay(), bytes)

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
