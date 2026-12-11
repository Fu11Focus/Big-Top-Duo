class_name PacketSeq
extends RefCounted
## Облік номерів пакетів INPUT напарника (u16 seq, протокол v3+): унікальні, повтори й надто старі, частка втрат.
## Спільний для Lockstep (P6) і RollbackNet (P7). На гру не впливає — лише налагоджувальний HUD і тести.
## Чиста логіка: без вузлів, часу й мережі.

## Скільки останніх номерів пакетів пам'ятаємо, щоб відрізнити повтор від запізнілого (біти int64).
const WINDOW := 64

## Пакети напарника: унікальні, повтори (той самий номер удруге) і запізнілі понад WINDOW (не враховані).
var unique := 0
var duplicate := 0
var too_old := 0

## Найбільший номер (розгорнутий за модулем 2^16), перший і вікно отриманих: біт i — пакет _top − i уже був.
var _top := -1
var _first := -1
var _window := 0


## Облік номера пакета напарника (u16 за модулем): унікальний, повтор чи надто старий.
func track(seq: int) -> void:
	if _top < 0:
		_top = seq
		_first = seq
		_window = 1
		unique = 1
		return
	# Різниця з найбільшим за модулем 2^16 у межах −32768..32767
	var delta := ((seq - (_top & 0xffff) + 0x8000) & 0xffff) - 0x8000
	if delta > 0:
		_window = (_window << delta) | 1 if delta < WINDOW else 1
		_top += delta
		unique += 1
		return
	var back := -delta
	if back >= WINDOW:
		too_old += 1
	elif (_window & (1 << back)) != 0:
		duplicate += 1
	else:
		_window |= 1 << back
		unique += 1
		# Запізнілий пакет, відправлений раніше за перший отриманий: розширюємо облік назад, інакше він рахувався б
		# унікальним поза очікуваним діапазоном і занижував би втрату
		_first = mini(_first, _top - back)


## Частка загублених пакетів напарника, 0..1 (з початку сесії; запізнілі, що таки дійшли, втратою не рахуються;
## пакети з номером до першого отриманого не рахуються ні в очікуваних, ні в унікальних).
func loss() -> float:
	if _top < 0:
		return 0.0
	var expected := _top - _first + 1
	return clampf(float(expected - unique) / float(expected), 0.0, 1.0)
