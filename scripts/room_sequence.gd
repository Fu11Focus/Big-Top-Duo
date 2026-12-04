class_name RoomSequence
extends RefCounted
## Послідовність кімнат у грі — крива складності (рішення про закриття P5, ADR-0013): спершу навчальні ручні кімнати,
## далі середні (пул G графового генератора й наостанок «Живий ключ»), далі складні ручні кімнати за наростанням.
## Rooms.LIST не переставляємо: тести звертаються до кімнат за індексом, а порядок гри живе тут.
## Старий атомний пул (RoomPool.PATH) і пул H (RoomPool.GRAPH_HARD_PATH, заморожено ADR-0013) у послідовність не
## входять; розробник може дописати їх у кінець окремим блоком (main.gd, INCLUDE_FROZEN_POOLS).
##
## Детермінізм для онлайну: кімнату визначає номер у послідовності, а послідовність — лише Rooms.LIST і файли пулів.

enum Block { TUTORIAL, MEDIUM, HARD, FROZEN }

## Ключі перекладу назв блоків (у списку кімнат меню паузи).
const BLOCK_KEYS := {
	Block.TUTORIAL: "menu.rooms.block.tutorial",
	Block.MEDIUM: "menu.rooms.block.medium",
	Block.HARD: "menu.rooms.block.hard",
	Block.FROZEN: "menu.rooms.block.frozen",
}

## Навчальні й легкі ручні кімнати P4 — у цьому порядку на початку гри.
const TUTORIAL_TITLES: Array[String] = [
	"room.seesaw.title", "room.throw.title", "room.poster.title", "room.plate.title", "room.two_plates.title",
	"room.swap.title", "room.ticket.title", "room.counterweight.title", "room.lift_strongman.title",
	"room.chasm.title", "room.cannonball_v2.title",
]
## Ручні кімнати наприкінці середнього блоку, після пулу G. «Живий ключ» — плейтест 10: сильна середня.
const MEDIUM_TAIL_TITLES: Array[String] = ["room.living_key.title"]
## Складні ручні кімнати за наростанням: метрика 15 → 16 → 17 → 18 і задум. «Еквілібристи» — одна ідея (вага як ресурс)
## у найменшій кімнаті; «Подвійний замок» — дві половини з ключами навхрест; «Зміна варти» — п'ять ролей одного ящика
## й дві зміни варти; «Під куполом» — найбільше механік (ліфт, кільце, канат, полиця), плейтест 11: складна — фінал.
const HARD_TITLES: Array[String] = [
	"room.equilibrists.title", "room.double_lock.title", "room.guard_change.title", "room.big_top.title",
]

## Записи послідовності: {"block": Block, "hand": індекс у Rooms.LIST або -1, "pool": індекс у pool або -1}.
var entries: Array[Dictionary] = []
## Кімнати пулів, що увійшли в послідовність (пул G і, за бажання, заморожені — підряд).
var pool := RoomPool.new()
## Що не так (ключ назви без кімнати в Rooms.LIST тощо). Порожньо — усе гаразд.
var errors: PackedStringArray = []


## Збирає послідовність: навчальні → пул G + «Живий ключ» → складні → (frozen — лише для розробника).
static func build(graph_pool: RoomPool, frozen: Array[RoomPool] = []) -> RoomSequence:
	var seq := RoomSequence.new()
	seq._add_hand(TUTORIAL_TITLES, Block.TUTORIAL)
	seq._add_pool(graph_pool, Block.MEDIUM)
	seq._add_hand(MEDIUM_TAIL_TITLES, Block.MEDIUM)
	seq._add_hand(HARD_TITLES, Block.HARD)
	for p in frozen:
		seq._add_pool(p, Block.FROZEN)
	return seq


## Індекс кімнати в Rooms.LIST за ключем назви або -1.
static func hand_index(title: String) -> int:
	for i in Rooms.count():
		if Rooms.title_key(i) == title:
			return i
	return -1


func _add_hand(titles: Array[String], block: Block) -> void:
	for t in titles:
		var i := hand_index(t)
		if i < 0:
			errors.append("sequence: no room with title %s" % t)
			continue
		entries.append({"block": block, "hand": i, "pool": -1})


func _add_pool(p: RoomPool, block: Block) -> void:
	if p == null:
		return
	errors.append_array(p.errors)
	var first := pool.size()
	pool.append_pool(p)
	for i in p.size():
		entries.append({"block": block, "hand": -1, "pool": first + i})


## Скільки кімнат у послідовності (номер size() у main.gd — пісочниця).
func size() -> int:
	return entries.size()


func block(index: int) -> Block:
	return entries[index].block


## Чи кімната з пулу генератора (а не ручна).
func is_generated(index: int) -> bool:
	return int(entries[index].pool) >= 0


## Індекс ручної кімнати в Rooms.LIST або -1 для кімнати пулу.
func hand_at(index: int) -> int:
	return int(entries[index].hand)


## Seed кімнати пулу для показу гравцю (з префіксом, напр. «G7») або "" для ручної.
func seed_text(index: int) -> String:
	return pool.seed_label(int(entries[index].pool)) if is_generated(index) else ""


func load_level(index: int) -> LevelData:
	return pool.load_room(int(entries[index].pool)) if is_generated(index) else Rooms.load_room(hand_at(index))


## Назва кімнати: ключ перекладу й параметри для String.format (у кімнати пулу — seed).
func title_key(index: int) -> String:
	return Rooms.GENERATED_TITLE_KEY if is_generated(index) else Rooms.title_key(hand_at(index))


func title_params(index: int) -> Dictionary:
	return {"seed": seed_text(index)} if is_generated(index) else {}
