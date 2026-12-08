class_name LagTransport
extends NetTransport
## Штучна мережа для ручної перевірки онлайну (крок 7 P6, CLI --lag / --jitter / --loss): обгортка над справжнім
## транспортом, що затримує вихідні пакети на lag ± jitter і губить частку loss ненадійних. Надійні не губляться
## й не обганяють одне одного (як справжній надійний канал). Затримується лише відправлення: щоб відчути RTT 2×lag,
## задайте ті самі прапорці обом вікнам.
##
## Тут дозволено час рушія (типовий годинник — Time.get_ticks_usec) і власний RNG без фіксованого seed: це інструмент
## для людини, а не частина детермінованої симуляції. Тест підставляє свій годинник і seed.
##
## Відкладені пакети йдуть у мережу на найближчому poll() чи send() після свого часу (крок гри — 1/60 с, тож похибка
## до одного тіку).

var inner: NetTransport
var latency_usec := 0
var jitter_usec := 0
## Частка загублених ненадійних пакетів, 0..1.
var loss := 0.0
## Callable без аргументів → поточний час, мкс.
var clock: Callable = Time.get_ticks_usec
var rng := RandomNumberGenerator.new()
## Лічильники для налагодження.
var sent := 0
var lost := 0
## Пакети в дорозі: [{at, seq, bytes, reliable}], відсортовані за (at, seq).
var _queue: Array[Dictionary] = []
var _reliable_last := 0
var _seq := 0


func _init(inner_transport: NetTransport, lag_ms: float = 0.0, jitter_ms: float = 0.0, loss_value: float = 0.0) -> void:
	inner = inner_transport
	latency_usec = roundi(lag_ms * 1000.0)
	jitter_usec = roundi(jitter_ms * 1000.0)
	loss = clampf(loss_value, 0.0, 1.0)
	rng.randomize()
	# Методи, а не лямбди: лямбда тримала б посилання на себе й утворила цикл inner ↔ обгортка
	inner.connected.connect(_on_inner_connected)
	inner.disconnected.connect(_on_inner_disconnected)


func _on_inner_connected() -> void:
	connected.emit()


func _on_inner_disconnected() -> void:
	disconnected.emit()


func send(bytes: PackedByteArray, reliable: bool) -> void:
	var now: int = clock.call()
	sent += 1
	if not reliable and loss > 0.0 and rng.randf() < loss:
		lost += 1
		_flush(now)
		return
	var delay := latency_usec
	if jitter_usec > 0:
		delay += rng.randi_range(-jitter_usec, jitter_usec)
	var at := now + maxi(delay, 0)
	if reliable:
		at = maxi(at, _reliable_last)
		_reliable_last = at
	var item := {"at": at, "seq": _seq, "bytes": bytes.duplicate(), "reliable": reliable}
	_seq += 1
	var i := _queue.size()
	while i > 0 and int(_queue[i - 1].at) > at:
		i -= 1
	_queue.insert(i, item)
	_flush(now)


func poll() -> Array[PackedByteArray]:
	_flush(clock.call())
	return inner.poll()


func _flush(now: int) -> void:
	while not _queue.is_empty() and int(_queue[0].at) <= now:
		var item: Dictionary = _queue.pop_front()
		inner.send(item.bytes, item.reliable)


## Досилає те, чому вже час, і просить справжній транспорт відправити чергу одразу.
func flush() -> void:
	_flush(clock.call())
	inner.flush()


## Скільки пакетів ще в дорозі.
func in_flight() -> int:
	return _queue.size()


func is_peer_connected() -> bool:
	return inner.is_peer_connected()


## Закриття: усе, що ще в дорозі, досилаємо одразу (зокрема BYE), далі закриваємо справжній транспорт.
func close() -> void:
	for item in _queue:
		inner.send(item.bytes, item.reliable)
	_queue.clear()
	inner.close()
