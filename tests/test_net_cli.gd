extends SceneTree
## Аргументи командного рядка онлайну (P6 крок 7): --host, --join, --device, --lag/--jitter/--loss, --room, --delay,
## --lockstep (P7 крок 5: хост грає lockstep замість rollback);
## хибні значення дають помилку, невідомі аргументи пропускаються, без аргументів — локальна гра.
## Запуск: godot --headless --path . --script res://tests/test_net_cli.gd

var failures := 0


func _init() -> void:
	var none := NetCli.parse(PackedStringArray())
	_check(none.mode == "" and none.device == "" and none.errors.is_empty(), "без аргументів — локальна гра")
	var shot := NetCli.parse(PackedStringArray(["90", "build/screenshot.png"]))
	_check(shot.mode == "" and shot.errors.is_empty(), "аргументи tools/screenshot.gd не заважають")
	var h := NetCli.parse(PackedStringArray(["--host", "7777", "--device", "kb1"]))
	_check(h.mode == "host" and h.port == 7777 and h.device == "kb1" and h.errors.is_empty(), "--host 7777 --device kb1")
	var hd := NetCli.parse(PackedStringArray(["--host", "--device", "pad1"]))
	_check(hd.mode == "host" and hd.port == NetCli.DEFAULT_PORT and hd.device == "pad1" and hd.errors.is_empty(),
			"--host без порту — типовий порт")
	var j := NetCli.parse(PackedStringArray(["--join", "127.0.0.1:7778", "--device", "kb2", "--lag", "50", "--jitter",
			"10.5", "--loss", "0.1"]))
	_check(j.mode == "join" and j.address == "127.0.0.1" and j.port == 7778 and j.device == "kb2" and j.lag_ms == 50.0
			and j.jitter_ms == 10.5 and is_equal_approx(j.loss, 0.1) and j.errors.is_empty(), "--join з портом і штучною мережею")
	var jp := NetCli.parse(PackedStringArray(["--join", "100.64.0.7"]))
	_check(jp.address == "100.64.0.7" and jp.port == NetCli.DEFAULT_PORT and jp.errors.is_empty(), "--join без порту")
	var r := NetCli.parse(PackedStringArray(["--host", "--room", "5"]))
	_check(r.room == 5 and r.errors.is_empty(), "--room 5")
	_check(r.delay == 0, "без --delay — автовибір затримки за RTT (0)")
	var dl := NetCli.parse(PackedStringArray(["--host", "--delay", "6"]))
	_check(dl.delay == 6 and dl.errors.is_empty(), "--delay 6")
	_check(not none.lockstep and not h.lockstep, "без --lockstep — rollback (lockstep = false)")
	var ls := NetCli.parse(PackedStringArray(["--host", "7777", "--lockstep", "--delay", "4"]))
	_check(ls.mode == "host" and ls.port == 7777 and ls.lockstep and ls.delay == 4 and ls.errors.is_empty(),
			"--host 7777 --lockstep --delay 4")
	var lsj := NetCli.parse(PackedStringArray(["--lockstep", "--join", "127.0.0.1"]))
	_check(lsj.mode == "join" and lsj.lockstep and lsj.address == "127.0.0.1" and lsj.errors.is_empty(),
			"--lockstep перед --join не з'їдає адресу")
	# Головне меню: без прапорців — меню, з будь-яким прапорцем розробника — одразу гра (direct)
	_check(not none.direct and not shot.direct, "без прапорців (і з аргументами screenshot.gd) — головне меню")
	_check(h.direct and j.direct and r.direct and ls.direct, "--host / --join / --room / --lockstep — одразу в гру")
	var g := NetCli.parse(PackedStringArray(["90", "build/screenshot.png", "--game"]))
	_check(g.direct and g.mode == "" and g.errors.is_empty(), "--game — одразу в локальну гру")
	_check(NetCli.parse(PackedStringArray(["--device", "kb1"])).direct, "--device — теж шлях розробника")
	var sh := NetCli.parse(PackedStringArray(["--steam-host", "--steam-invite", "Ab"]))
	var sj := NetCli.parse(PackedStringArray(["--steam-join"]))
	_check(sh.direct and sh.steam == "host" and sh.steam_invite == "Ab" and sh.errors.is_empty(),
			"--steam-host --steam-invite — одразу в гру, повз меню")
	_check(sj.direct and sj.steam == "join" and sj.errors.is_empty(), "--steam-join — одразу в гру, повз меню")
	var bad := [
		["--host", "70000"], ["--join"], ["--join", "host:abc"], ["--device", "kb3"], ["--device", "pad"],
		["--lag", "-5"], ["--loss", "1.5"], ["--room", "x"], ["--jitter"], ["--delay", "0"], ["--delay", "16"],
		["--delay"],
	]
	for args: Array in bad:
		var res := NetCli.parse(PackedStringArray(args))
		_check(not res.errors.is_empty(), "хибні аргументи %s дають помилку" % str(args))
	_check(NetCli.is_valid_device("pad0") and NetCli.is_valid_device("pad12") and not NetCli.is_valid_device("padx")
			and not NetCli.is_valid_device("kb"), "перевірка ідентифікатора пристрою")
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ ", what)
