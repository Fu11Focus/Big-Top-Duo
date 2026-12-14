class_name NetCli
extends RefCounted
## Аргументи командного рядка онлайну P6 (ADR-0014: підключення в прототипі лише з CLI — тимчасовий виняток із
## правила «геймпад спершу»). Читаються після «--»: godot --path . -- --host 7777 --device kb1
##
##   --host [PORT]          стати хостом на порту (типово DEFAULT_PORT)
##   --join HOST[:PORT]     під'єднатися до хоста
##   --device ID            читати лише цей пристрій: kb1 (WASD), kb2 (стрілки), pad0, pad1…
##                          (щоб два вікна на одному ПК не керувалися тим самим геймпадом)
##   --lag MS --jitter MS   штучна затримка відправлення пакетів і її розкид, мс
##   --loss P               частка загублених ненадійних пакетів, 0..1
##   --room N               хост: номер кімнати в послідовності, з якої почати (з 0)
##   --delay N              хост: затримка вводу N кадрів замість автовибору за RTT (1..MAX_DELAY; у rollback — не
##                          більше RollbackNet.MAX_INPUT_DELAY)
##   --lockstep             хост: грати lockstep P6 замість rollback P7 (для порівняння); гість режим бере зі START
##   --game                 одразу в локальну гру, повз головне меню (tools/screenshot.sh, розробка)
##   --steam-host           онлайн через Steam (P8, dev-прапорець до появи екрана «Грати онлайн»): створити лобі на
##                          двох і чекати друга; --room, --delay, --lockstep, --lag… діють так само
##   --steam-invite NICK    разом із --steam-host: запросити друга, чий нік у Steam починається з NICK
##   --steam-join           онлайн через Steam: чекати запрошення друга й увійти в його лобі
##                          (запуск зі Steam із «+connect_lobby <id>» входить у лобі й без прапорців)
##
## Будь-який із цих прапорців — шлях розробника: гра стартує одразу в кімнаті, без головного меню (direct).
## Без прапорців (звичайний запуск гравцем) — головне меню.
##
## Невідомі аргументи пропускаємо мовчки: інші інструменти (tools/screenshot.gd) теж читають аргументи після «--».

## Порт за замовчуванням.
const DEFAULT_PORT := 7777
## Найбільша затримка вводу, яку можна задати вручну, кадрів (більше не вміщається в пакет INPUT із надлишком).
const MAX_DELAY := NetProtocol.MAX_FRAMES_PER_PACKET - 1
## Усі відомі прапорці: будь-який із них веде одразу в гру, повз головне меню.
const FLAGS: Array[String] = ["--host", "--join", "--device", "--lag", "--jitter", "--loss", "--room", "--delay",
		"--lockstep", "--game", "--steam-host", "--steam-invite", "--steam-join"]


## Розбирає аргументи. Повертає {mode: "" | "host" | "join", address, port, device, lag_ms, jitter_ms, loss, room,
## delay (0 — автовибір за RTT), lockstep (bool: хост грає lockstep замість rollback), steam: "" | "host" | "join",
## steam_invite (початок ніка друга), direct (bool: був хоч один відомий прапорець — стартуємо одразу в гру, без
## головного меню), errors: Array[String]}. mode "" — локальна гра або Steam (steam не порожній).
static func parse(args: PackedStringArray) -> Dictionary:
	var out := {"mode": "", "address": "", "port": DEFAULT_PORT, "device": "", "lag_ms": 0.0, "jitter_ms": 0.0,
			"loss": 0.0, "room": 0, "delay": 0, "lockstep": false, "steam": "", "steam_invite": "",
			"direct": false, "errors": [] as Array[String]}
	var errors: Array[String] = out.errors
	var steam_conflict := false
	var i := 0
	while i < args.size():
		var a := args[i]
		var next := args[i + 1] if i + 1 < args.size() else ""
		var has_value := next != "" and not next.begins_with("--")
		if FLAGS.has(a):
			out.direct = true
		match a:
			"--host":
				out.mode = "host"
				if has_value:
					i += 1
					if not next.is_valid_int() or not _port_ok(next.to_int()):
						errors.append("--host: хибний порт «%s»" % next)
					else:
						out.port = next.to_int()
			"--join":
				out.mode = "join"
				if not has_value:
					errors.append("--join: потрібна адреса HOST[:PORT]")
				else:
					i += 1
					var parts := next.rsplit(":", true, 1)
					out.address = parts[0]
					if parts.size() == 2:
						if not parts[1].is_valid_int() or not _port_ok(parts[1].to_int()):
							errors.append("--join: хибний порт «%s»" % parts[1])
						else:
							out.port = parts[1].to_int()
					if String(out.address).is_empty():
						errors.append("--join: порожня адреса")
			"--device":
				i += 1
				if not has_value or not is_valid_device(next):
					errors.append("--device: очікується kb1, kb2 або padN, а не «%s»" % next)
				else:
					out.device = next
			"--lag", "--jitter":
				i += 1
				if not has_value or not next.is_valid_float() or next.to_float() < 0.0:
					errors.append("%s: очікується число мс ≥ 0" % a)
				else:
					out["lag_ms" if a == "--lag" else "jitter_ms"] = next.to_float()
			"--loss":
				i += 1
				if not has_value or not next.is_valid_float() or next.to_float() < 0.0 or next.to_float() > 1.0:
					errors.append("--loss: очікується частка 0..1")
				else:
					out.loss = next.to_float()
			"--room":
				i += 1
				if not has_value or not next.is_valid_int() or next.to_int() < 0:
					errors.append("--room: очікується номер кімнати ≥ 0")
				else:
					out.room = next.to_int()
			"--delay":
				i += 1
				if not has_value or not next.is_valid_int() or next.to_int() < 1 or next.to_int() > MAX_DELAY:
					errors.append("--delay: очікується кількість кадрів 1..%d" % MAX_DELAY)
				else:
					out.delay = next.to_int()
			"--lockstep":
				out.lockstep = true
			"--steam-host", "--steam-join":
				var steam_mode := "host" if a == "--steam-host" else "join"
				if out.steam != "" and out.steam != steam_mode:
					steam_conflict = true
				out.steam = steam_mode
			"--steam-invite":
				i += 1
				if not has_value:
					errors.append("--steam-invite: expected the beginning of a friend's Steam name")
				else:
					out.steam_invite = next
		i += 1
	if steam_conflict:
		errors.append("--steam-host and --steam-join cannot be combined")
		out.steam = ""
		out.steam_invite = ""
		return out
	if out.steam != "" and out.mode != "":
		errors.append("--steam-host / --steam-join cannot be combined with --host / --join")
		out.steam = ""
	if out.steam_invite != "" and out.steam != "host":
		errors.append("--steam-invite needs --steam-host")
		out.steam_invite = ""
	return out


## Чи є id пристроєм InputManager: kb1, kb2 або padN.
static func is_valid_device(id: String) -> bool:
	if id == "kb1" or id == "kb2":
		return true
	return id.begins_with("pad") and id.length() > 3 and id.substr(3).is_valid_int() and id.substr(3).to_int() >= 0


static func _port_ok(port: int) -> bool:
	return port >= 1 and port <= 65535
