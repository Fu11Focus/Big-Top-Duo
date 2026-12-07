class_name NetTransport
extends RefCounted
## Абстрактний транспорт онлайну P6 (ADR-0014): один кінець з'єднання з напарником. Без вузлів сцени й без часу
## рушія, щоб Lockstep і сесію можна було ганяти headless (LoopbackTransport) і на ENet (ENetTransport) однаково.
##
## Два канали: ненадійний (ввід із надлишком: пакет може загубитися, прийти двічі чи не в порядку) і надійний
## (керування: без втрат і в порядку, але теж із затримкою).
##
## З'єднання: is_peer_connected() і сигнали connected / disconnected. Сигнали випромінюються лише всередині poll()
## (або методів керування в тестах), тож власник обробляє їх у своєму кроці, а не будь-коли.

## Напарник під'єднався (ENet: рукостискання ENet завершене). Далі можна слати пакети.
signal connected
## З'єднання з напарником розірване (або так і не встановилося).
signal disconnected


## Відправляє пакет напарнику. reliable — надійним каналом (керування), інакше ненадійним (INPUT).
func send(_bytes: PackedByteArray, _reliable: bool) -> void:
	push_error("NetTransport.send: абстрактний метод")


## Пакети, що прийшли від напарника з минулого виклику, у порядку прибуття.
func poll() -> Array[PackedByteArray]:
	push_error("NetTransport.poll: абстрактний метод")
	return []


## Чи з'єднано з напарником зараз.
func is_peer_connected() -> bool:
	return true


## Закриває з'єднання, намагаючись спершу дослати вже відправлене (BYE).
func close() -> void:
	pass
