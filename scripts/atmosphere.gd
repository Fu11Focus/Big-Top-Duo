class_name Atmosphere
extends Node2D
## Світло й атмосфера «теплого нічного цирку» (ADR-0005, docs/art/art-direction.md):
## сяйво (glow) через WorldEnvironment, фон із гірляндами, прожекторами й туманом (Backdrop)
## і частинки на події симуляції (StageFx). Суто рендер: читає стан Sim через WorldView
## і нічого в ньому не змінює, тож детермінізм не зачіпає.
##
## Події кадрів подає main.gd (on_events) — лише показані кадри: без повторів після відкату rollback (P7) і без
## повторного читання тих самих sim.events на тіках, коли Sim не ступив (пауза, очікування напарника).
##
## Сяйво: рендерер Compatibility + rendering/viewport/hdr_2d. Колір із каналом > 1
## (див. Atmosphere.hdr()) світиться, усе ≤ 1 — ні. Тож світиться лише те, що ми самі
## зробили яскравішим за білий: неон зон, зірки, вихід, гірлянди, іскри.

## Сила сяйва: наскільки яскравим ореолом обростають HDR-кольори (0 — без сяйва).
const GLOW_INTENSITY := 4.0
## Розмах сяйва: множник ваги всіх рівнів розмиття (більше — ширший і густіший ореол).
const GLOW_STRENGTH := 1.0
## Поріг сяйва: світиться лише те, що яскравіше за це значення. 1.0 — «яскравіше за білий»,
## тож звичайні тайли, фон і герої не розпливаються.
const GLOW_THRESHOLD := 1.0
## Вага рівнів розмиття сяйва, від найвужчого (1) до найширшого (7). Широкі рівні (6–7)
## вимкнені: дають смуги на темному тлі й коштують дорожче.
const GLOW_LEVELS: Array[float] = [0.3, 0.6, 1.0, 1.0, 0.7, 0.3, 0.0]

var view: WorldView
var backdrop: Backdrop
var fx: StageFx
var _sim: Sim


func _ready() -> void:

	var env := Environment.new()
	env.background_mode = Environment.BG_CANVAS
	env.glow_enabled = true
	env.glow_intensity = GLOW_INTENSITY
	env.glow_strength = GLOW_STRENGTH
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = GLOW_THRESHOLD
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	for i in GLOW_LEVELS.size():
		env.set_glow_level(i, GLOW_LEVELS[i])
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	backdrop = Backdrop.new()
	backdrop.view = view
	backdrop.z_index = -20 # позаду ігрового шару
	add_child(backdrop)

	fx = StageFx.new()
	fx.view = view
	fx.z_index = 20 # поверх ігрового шару
	add_child(fx)
	_sim = view.sim


## Події показаного кадру (main.gd, після кроку Sim).
func on_events(events: Array[Dictionary]) -> void:
	_check_room()
	fx.on_events(events)


## view.sim — новий об'єкт тієї самої кімнати (відкат rollback через перезапуск): частинки й фон не скидаємо.
func adopt_sim() -> void:
	_sim = view.sim


func _physics_process(_delta: float) -> void:
	_check_room()


## Нова кімната (view.sim замінено): старі частинки й сліди не переносимо.
func _check_room() -> void:
	if view.sim != _sim:
		_sim = view.sim
		fx.reset()
		backdrop.reset()


## Колір, яскравіший за білий у k разів (альфа не змінюється): при k > 1 він світиться.
static func hdr(c: Color, k: float) -> Color:
	return Color(c.r * k, c.g * k, c.b * k, c.a)
