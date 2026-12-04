class_name NetTransport
extends RefCounted
## Абстрактний транспорт онлайну P6 (ADR-0014): один кінець з'єднання з напарником. Без вузлів сцени й без часу
## рушія, щоб Lockstep і сесію можна було ганяти headless (LoopbackTransport) і на ENet (крок 7) однаково.
##
## Два канали: ненадійний (ввід із надлишком: пакет може загубитися, прийти двічі чи не в порядку) і надійний
## (керування: без втрат і в порядку, але теж із затримкою).


## Відправляє пакет напарнику. reliable — надійним каналом (керування), інакше ненадійним (INPUT).
func send(_bytes: PackedByteArray, _reliable: bool) -> void:
	push_error("NetTransport.send: абстрактний метод")


## Пакети, що прийшли від напарника з минулого виклику, у порядку прибуття.
func poll() -> Array[PackedByteArray]:
	push_error("NetTransport.poll: абстрактний метод")
	return []
