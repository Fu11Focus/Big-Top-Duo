extends SceneTree
## Знімає кадр гри без Movie Maker: запускає головну сцену, чекає N кадрів і зберігає
## вміст в'юпорта в PNG. Movie Maker у рендерері Compatibility з HDR 2D кодує кадр у sRGB
## удруге (кольори вицвітають), а текстура в'юпорта тут уже правильна.
## Запуск: godot --path . --fixed-fps 60 --script res://tools/screenshot.gd -- [кадрів] [файл]

var _frames := 90
var _out := "build/screenshot.png"
var _count := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_frames = maxi(1, args[0].to_int())
	if args.size() > 1:
		_out = args[1]
	var scene: PackedScene = load(ProjectSettings.get_setting("application/run/main_scene"))
	root.add_child(scene.instantiate())


func _process(_delta: float) -> bool:
	_count += 1
	if _count < _frames:
		return false
	var img := root.get_texture().get_image()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var err := img.save_png(_out)
	if err != OK:
		printerr("Не вдалося зберегти %s: %d" % [_out, err])
	return true
