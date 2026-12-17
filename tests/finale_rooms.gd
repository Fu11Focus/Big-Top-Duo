extends RoomSequence
## Коротка послідовність кімнат для тестів фіналу й знімання кадрів (GameScreen.sequence_override): кімнати, які
## «проходяться самі» (обидва герої падають зі спавну просто на вихід, зірок немає), і кімнати, які самі не
## проходяться (вихід далеко). Назви й блоки — від першої ручної кімнати: тут вони не важливі.
## Приклад: FinaleRooms.make([true, false, true]) — перша й остання кімнати проходяться самі.

## Проходиться сама: за кілька кадрів обидва герої стоять на клітинках виходу.
const AUTO_ROOM: PackedStringArray = [
	"##############",
	"#............#",
	"#....1..2....#",
	"#....E..E....#",
	"##############",
]
## Сама не проходиться: вихід у дальньому куті.
const OPEN_ROOM: PackedStringArray = [
	"##############",
	"#............#",
	"#..1..2......#",
	"#...........E#",
	"##############",
]

## Чи кімната index проходиться сама.
var auto: Array[bool] = []


static func make(rooms: Array[bool]) -> RoomSequence:
	var seq := new()
	seq.auto = rooms.duplicate()
	for i in rooms.size():
		seq.entries.append({"block": Block.TUTORIAL, "hand": 0, "pool": -1})
	return seq


func load_level(index: int) -> LevelData:
	return LevelData.parse(AUTO_ROOM if auto[index] else OPEN_ROOM)
