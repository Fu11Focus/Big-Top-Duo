extends SceneTree
## Порівняння двох дампів розсинхрону (P7 крок 9, docs/design/online-p7.md): файли user://desync/*.json з двох ПК →
## перший кадр, де розійшлися хеші підтверджених кадрів і ввід, і поля стану Sim, що відрізняються на першому
## спільному кадрі з різним станом. Уся логіка — DesyncDump.compare (tests/test_desync_dump.gd).
##
## Запуск: godot --headless --path . --script res://tools/desync_diff.gd -- <дамп хоста> <дамп гостя>
## Код виходу: 0 — порівняно, 2 — хибні аргументи, файл не розібрався або це не дамп розсинхрону.


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		print("usage: godot --headless --path . --script res://tools/desync_diff.gd -- <dump A> <dump B>")
		quit(2)
		return
	var dumps: Array[Dictionary] = []
	for path in args:
		var dump := DesyncDumpFile.read(path)
		if dump.is_empty():
			print("cannot read desync dump: %s" % path)
			quit(2)
			return
		dumps.append(dump)
	print("A: %s" % args[0])
	print("B: %s" % args[1])
	var result := DesyncDump.compare(dumps[0], dumps[1])
	for line in result.lines:
		print(line)
	quit(0 if result.error == "" else 2)
