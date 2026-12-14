class_name MenuBackdrop
extends Node2D
## Тло головного меню: нерухома сцена гри в нічній атмосфері (ті самі WorldView і Atmosphere, що в грі: купол,
## прожектори, туман), над якою MainMenuView кладе затемнення й пункти. Sim тут лише як стан для малювання:
## він не крокує й вводу не отримує. Нового арту немає.
##
## Сцена — своя арена, а не кімната гри: значно ширша й вища за кадр, тож стін, стелі й країв кімнати на екрані
## немає за жодного розміру вікна (екран завжди 1920 × 1080: stretch aspect = keep). У кадрі лише підлога, двоє
## акробатів і підкидна дошка — ліворуч; праву частину, за назвою гри й пунктами, лишено порожньою.

## Ширина й висота арени, тайлів.
const ARENA_WIDTH := 44
const ARENA_HEIGHT := 18
## Стовпчики арени: важкий акробат, лівий край підкидної дошки (5 тайлів), легкий акробат.
const HEAVY_COLUMN := 12
const SEESAW_COLUMN := 14
const LIGHT_COLUMN := 20
## Скільки тайлів арени видно по ширині екрана: менше — сцена більша.
const VISIBLE_TILES_X := 19.0
## Перший видимий стовпчик арени (лівий край кадру).
const VIEW_LEFT_COLUMN := 11.0
## Яку частку тайла підлоги видно внизу кадру (під ногами героїв).
const FLOOR_VISIBLE := 1.0

var view: WorldView
var atmosphere: Atmosphere
var camera: Camera2D
var _room := Vector2.ZERO


func _ready() -> void:
	var sim := Sim.new(LevelData.parse(_arena_rows()))
	_room = Vector2(sim.level.width, sim.level.height) * LevelData.TILE * WorldView.PX_PER_UNIT
	view = WorldView.new()
	view.sim = sim
	view.colors = [UiTokens.HERO_HEAVY, UiTokens.HERO_LIGHT]
	view.active = [true, true]
	view.hold_interpolation = true # Sim стоїть: герої на місці, без інтерполяції між кроками
	add_child(view)
	atmosphere = Atmosphere.new()
	atmosphere.view = view
	add_child(atmosphere)
	camera = Camera2D.new()
	add_child(camera)
	_fit_camera()
	get_viewport().size_changed.connect(_fit_camera)


## Кадр: VISIBLE_TILES_X тайлів по ширині від VIEW_LEFT_COLUMN, унизу — смужка підлоги.
func _fit_camera() -> void:
	var screen := get_viewport_rect().size
	var tile := LevelData.TILE * WorldView.PX_PER_UNIT
	var z := screen.x / (VISIBLE_TILES_X * tile)
	camera.zoom = Vector2(z, z)
	var half := screen / z * 0.5
	var floor_top := (ARENA_HEIGHT - 2) * tile
	camera.position = Vector2(VIEW_LEFT_COLUMN * tile + half.x, floor_top + FLOOR_VISIBLE * tile - half.y)


## Текстова карта арени (легенда — LevelData): стіни по краях, два ряди підлоги, на підлозі герої й дошка.
static func _arena_rows() -> PackedStringArray:
	var rows := PackedStringArray()
	var wall := "#".repeat(ARENA_WIDTH)
	var empty := "#" + ".".repeat(ARENA_WIDTH - 2) + "#"
	rows.append(wall)
	for i in ARENA_HEIGHT - 4:
		rows.append(empty)
	var stage := empty
	stage[HEAVY_COLUMN] = "1"
	stage[LIGHT_COLUMN] = "2"
	for i in 5:
		stage[SEESAW_COLUMN + i] = "S"
	rows.append(stage)
	rows.append(wall)
	rows.append(wall)
	return rows
