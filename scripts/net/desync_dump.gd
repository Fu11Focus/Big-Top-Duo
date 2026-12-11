class_name DesyncDump
extends RefCounted
## Дамп розсинхрону rollback (P7 крок 9, ADR-0015, docs/design/online-p7.md): збирає з сесії одного ПК усе, що треба,
## щоб після розсинхрону зіставити файли двох ПК і знайти перший кадр і поле стану, які розійшлися. Чиста логіка: без
## вузлів, часу рушія й файлової системи — час і шлях дає власник (main.gd), файл пише DesyncDumpFile, порівнює
## tools/desync_diff.gd (логіка порівняння — compare() тут же, щоб тестувати без файлів).
##
## Дамп — словник із простих значень JSON (to_text / parse); порядок ключів сталий, кожне поле на своєму рядку, тож
## два файли можна порівняти й звичайним diff. 64-бітні хеші — рядки з 16 шістнадцяткових цифр (у JSON числа — float).
##   format     версія формату дампу (FORMAT)
##   time       час запису (рядок від власника)
##   role       "host" / "guest"
##   versions   {protocol, godot, game, commit, data_hash}
##   session    {local_slot, input_delay, max_prediction, command_lead, hash_interval, start_room, room, room_title}
##   desync     {detected_by: "local" — цей ПК виявив сам, "partner" — дізнався з BYE(DESYNC); fault, session_fault;
##              frame — кадр розбіжності (той самий на обох ПК, якщо виявив один); local_hash, partner_hash}
##   frames     {current, confirmed, local_next, remote_confirmed, last_checked, last_checked_hash}
##   network    статистика мережі з налагоджувального HUD (RTT, пакети, відкати, зупинки, сни)
##   commands   журнал команд сесії: рядки "f=120 slot=0 PAUSE(0) apply=133"
##   inputs     {slot0, slot1}: кадр → ввід рядком "x=+127 y=+0 jump+dash"; ввід напарника, якого ще не отримано, —
##              із позначкою PREDICTED_MARK (з ним кадр симулювали); свій слот завжди справжній
##   hashes     свої хеші підтверджених кадрів: кадр → хеш
##   partner_hashes  хеші напарника для кадрів, які тут ще не підтверджені
##   states     стани після підтверджених кадрів (до STATE_FRAMES кадрів до кадру розбіжності включно): кадр →
##              {hash, room_index, paused, pause_slot, next_room_in, tick, players: [{поле: значення}], crates, world,
##              tiles: рядки карти} — поля по іменах (Sim.Player.FIELDS, Sim.Crate.FIELDS, Sim.WORLD_FIELDS)
##
## Кадр розбіжності — той, де розбіжність ПОМІТИЛИ: хеш іде в кожному пакеті INPUT лише для найновішого підтвердженого
## кадру, тож справжній перший кадр може бути на кілька кадрів раніше. Його знаходить compare() за списками hashes
## обох дампів; стани порівнюються на першому спільному кадрі, де вони різні.

## Ролі ПК у дампі (і в імені файлу).
const ROLES: Array[String] = ["host", "guest"]
## Версія формату дампу: збільшувати, коли змінюються ключі чи їхній зміст.
const FORMAT := 1
## Скільки станів підтверджених кадрів пишемо в дамп (кадр розбіжності й до 7 перед ним): розбіжність помічають на
## кілька кадрів пізніше, ніж вона сталася, а один стан — це кілька кілобайтів тексту.
const STATE_FRAMES := 8
## Позначка передбаченого вводу напарника в журналі вводу.
const PREDICTED_MARK := " (predicted)"
## Скільки відмінностей полів стану показує звіт compare() (решта — лише лічильником).
const REPORT_FIELDS := 40


# --- Збирання ---

## Дамп сесії session (режим rollback: session.rollback із розпочатою RollbackSession; інакше {}).
## source — джерело кадрів гри (статистика зупинок і вирівнювання; може бути null).
## info — те, чого чиста логіка не знає: {time: String, game: String, commit: String, room_title: String}.
static func build(session: NetSession, source: RollbackFrameSource = null, info: Dictionary = {}) -> Dictionary:
	if session == null or session.rollback == null or session.rollback.session == null:
		return {}
	var net := session.rollback
	var rs := net.session
	var flow := rs.flow
	var local := net.fault != RollbackNet.Fault.NONE
	var frame := net.fault_frame if local else session.partner_desync_frame
	var hashes := net.local_hashes()
	var local_hash: int = net.desync_local_hash if net.fault == RollbackNet.Fault.DESYNC else int(hashes.get(frame, 0))
	var partner_hash := net.desync_remote_hash if local else session.partner_desync_hash
	var out := {}
	out["format"] = FORMAT
	out["time"] = String(info.get("time", ""))
	out["role"] = "host" if session.is_host else "guest"
	out["versions"] = {"protocol": NetProtocol.PROTOCOL_VERSION, "godot": session.godot_version,
			"game": String(info.get("game", "")), "commit": String(info.get("commit", "")),
			"data_hash": hex(session.data_hash_value)}
	out["session"] = {"local_slot": net.local_slot, "input_delay": rs.input_delay, "max_prediction": rs.max_prediction,
			"command_lead": rs.command_lead, "hash_interval": rs.hash_interval, "start_room": session.room_index,
			"room": flow.room_index, "room_title": String(info.get("room_title", ""))}
	out["desync"] = {"detected_by": "local" if local else "partner", "fault": RollbackNet.Fault.keys()[net.fault],
			"session_fault": RollbackSession.Fault.keys()[net.session_fault], "frame": frame,
			"local_hash": hex(local_hash), "partner_hash": hex(partner_hash)}
	out["frames"] = {"current": rs.current_frame, "confirmed": rs.confirmed_frame(), "local_next": rs.local_next(),
			"remote_confirmed": rs.remote_confirmed(), "last_checked": net.last_checked_frame,
			"last_checked_hash": hex(net.last_checked_hash)}
	out["network"] = _network(session, source)
	out["commands"] = _commands(rs)
	out["inputs"] = _inputs(rs)
	out["hashes"] = _hash_map(hashes)
	out["partner_hashes"] = _hash_map(net.pending_remote_hashes())
	out["states"] = _states(net, frame, hashes)
	return out


## Ім'я файлу дампу: час, роль і кадр розбіжності ("desync_2026-12-11T14-03-22_host_f001234.json").
static func file_name(dump: Dictionary) -> String:
	var time := String(dump.get("time", "")).replace(":", "-").replace(" ", "_").validate_filename()
	var desync: Variant = dump.get("desync", {})
	var frame_value: Variant = (desync as Dictionary).get("frame", -1) if desync is Dictionary else -1
	var frame := int(frame_value) if frame_value is int or frame_value is float else -1
	# Роль — лише відомі значення: ім'я файлу не складається з довільного тексту дампу
	var role := str(dump.get("role", ""))
	return "desync_%s_%s_f%06d.json" % [time, role if ROLES.has(role) else "unknown", maxi(frame, 0)]


## Текст дампу (JSON із відступами, порядок ключів як у словнику, числа з повною точністю).
static func to_text(dump: Dictionary) -> String:
	return JSON.stringify(dump, "\t", false, true) + "\n"


## Дамп із тексту файлу; {} — не розібрався.
static func parse(text: String) -> Dictionary:
	var v: Variant = JSON.parse_string(text)
	return v if v is Dictionary else {}


## 64-бітне число → 16 шістнадцяткових цифр (як беззнакове).
static func hex(v: int) -> String:
	return "%08x%08x" % [(v >> 32) & 0xffff_ffff, v & 0xffff_ffff]


## Квантований ввід → рядок "x=+127 y=+0 jump+dash" (осі в кроках протоколу, далі натиснуті кнопки; "-" — жодної).
static func input_text(inp: Dictionary) -> String:
	var pressed := PackedStringArray()
	for b: String in NetProtocol.BUTTONS:
		if bool(inp.get(b, false)):
			pressed.append(b)
	return "x=%+d y=%+d %s" % [NetProtocol.quantize_axis(float(inp.get("move_x", 0.0))),
			NetProtocol.quantize_axis(float(inp.get("move_y", 0.0))), "+".join(pressed) if not pressed.is_empty() else "-"]


## Стан GameFlow.save_state() → словник із полями по іменах. width — ширина рівня в тайлах (0 — невідома: тайли
## одним рядком).
static func state_dict(state: Array, width: int = 0) -> Dictionary:
	var snap: Array = state[4]
	var out := {"room_index": state[0], "paused": state[1], "pause_slot": state[2], "next_room_in": state[3]}
	out["tick"] = snap[Sim.SNAP_TICK]
	var players: Array = []
	for p: Array in snap[Sim.SNAP_PLAYERS]:
		players.append(_named(p, Sim.Player.FIELDS))
	out["players"] = players
	var crates: Array = []
	for c: Array in snap[Sim.SNAP_CRATES]:
		crates.append(_named(c, Sim.Crate.FIELDS))
	out["crates"] = crates
	out["world"] = _named(snap[Sim.SNAP_WORLD], Sim.WORLD_FIELDS)
	out["tiles"] = _tile_rows(snap[Sim.SNAP_TILES], width)
	return out


static func _network(session: NetSession, source: RollbackFrameSource) -> Dictionary:
	var net := session.rollback
	var st := net.session.stats()
	var out := {"rtt_ms": session.rtt_ms, "rtt_avg_ms": session.rtt_avg_ms, "jitter_ms": session.jitter_ms,
			"local_frame_advantage": session.local_frame_advantage,
			"remote_frame_advantage": session.remote_frame_advantage,
			"packets_received": net.rx_seq.unique, "packets_duplicate": net.rx_seq.duplicate,
			"packets_rejected": net.packets_rejected, "packet_loss": net.packet_loss(),
			"rollbacks": st.rollbacks, "replayed_frames": st.replayed, "max_rollback_depth": st.max_depth,
			"session_stalls": st.stalls, "room_rebuilds": st.rebuilds}
	if source != null:
		var w := source.stats()
		out["window_ticks"] = w.ticks
		out["window_stalls"] = w.stalls
		out["window_stall_ticks"] = w.stall_ticks
		out["window_longest_stall"] = w.longest
		out["window_sleeps"] = w.sleeps
		out["window_sleep_ticks"] = w.sleep_ticks
		out["total_sleep_ticks"] = source.total_sleep_ticks
		out["sync_recommendations"] = source.sync.recommendations
		out["sync_last_recommendation"] = source.sync.last_recommendation
		out["sync_last_recommendation_frame"] = source.sync.last_recommendation_frame
	return out


static func _commands(rs: RollbackSession) -> Array:
	var out: Array = []
	for c: Dictionary in rs.command_log():
		var cmd := int(c.cmd)
		var cmd_name: String = NetProtocol.Cmd.keys()[cmd] if cmd >= 0 and cmd < NetProtocol.Cmd.size() else str(cmd)
		out.append("f=%d slot=%d %s(%d) apply=%d" % [int(c.frame), int(c.slot), cmd_name, int(c.arg),
				int(c.frame) + rs.command_lead])
	return out


static func _inputs(rs: RollbackSession) -> Dictionary:
	var slots: Array[Dictionary] = [{}, {}]
	for e: Dictionary in rs.input_log():
		var key := str(int(e.frame))
		if not (e.local as Dictionary).is_empty():
			slots[rs.local_slot][key] = input_text(e.local)
		if not (e.remote as Dictionary).is_empty():
			slots[rs.remote_slot][key] = input_text(e.remote) + ("" if e.remote_confirmed else PREDICTED_MARK)
	return {"slot0": slots[0], "slot1": slots[1]}


## Кадр → хеш рядком, за зростанням кадру.
static func _hash_map(hashes: Dictionary) -> Dictionary:
	var frames: Array = hashes.keys()
	frames.sort()
	var out := {}
	for f: int in frames:
		out[str(f)] = hex(hashes[f])
	return out


## До STATE_FRAMES станів підтверджених кадрів, найближчих до кадру розбіжності frame (не пізніших за нього; якщо
## таких немає або кадр невідомий — найновіші, що є).
static func _states(net: RollbackNet, frame: int, hashes: Dictionary) -> Dictionary:
	var states := net.confirmed_states()
	var frames: Array = states.keys()
	frames.sort()
	var picked: Array = frames.filter(func(f: int) -> bool: return f <= frame) if frame >= 0 else []
	if picked.is_empty():
		picked = frames
	picked = picked.slice(maxi(0, picked.size() - STATE_FRAMES))
	var flow := net.session.flow
	var out := {}
	for f: int in picked:
		var state: Array = states[f]
		var width := flow.sim.level.width if int(state[0]) == flow.room_index else 0
		var d := {"hash": hex(int(hashes.get(f, 0)))}
		d.merge(state_dict(state, width))
		out[str(f)] = d
	return out


static func _named(values: Array, names: Array[String]) -> Dictionary:
	var out := {}
	for i in values.size():
		out[names[i] if i < names.size() else "field_%d" % i] = _plain(values[i])
	return out


## Значення стану → значення JSON (вектори — масиви, масиви — рекурсивно).
static func _plain(v: Variant) -> Variant:
	match typeof(v):
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [v.x, v.y]
		TYPE_ARRAY:
			var items: Array = []
			for item: Variant in v:
				items.append(_plain(item))
			return items
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING:
			return v
		_:
			return var_to_str(v)


## Тайли рівня рядками карти: символ на тайл (цифра виду тайла, далі літери), по width у рядку.
static func _tile_rows(tiles: PackedByteArray, width: int) -> Array:
	var line := ""
	for t in tiles:
		line += String.num_int64(mini(t, 35), 36)
	if width <= 0:
		return [line]
	var rows: Array = []
	for i in range(0, line.length(), width):
		rows.append(line.substr(i, width))
	return rows


# --- Порівняння двох дампів ---

## Порівнює дампи двох ПК (розібрані з файлів чи щойно зібрані). Повертає:
##   meta         відмінності версій і параметрів сесії: [{path, a, b}] (мають бути порожні)
##   hash_frame   перший кадр, де хеші обох ПК різні (−1 — серед спільних кадрів таких немає)
##   last_equal_frame  останній спільний кадр з однаковими хешами перед hash_frame (−1 — немає)
##   input_frame  перший кадр, де справжній (не передбачений) ввід одного слота на двох ПК різний (−1 — немає)
##   input_slot   слот цього вводу (−1)
##   commands_only_a / commands_only_b  команди сесії, які є лише в одному з журналів
##   state_frame  перший спільний кадр зі станами, де стани різні (−1 — немає спільних або всі однакові)
##   state_frames_common  скільки спільних кадрів зі станами
##   fields       поля стану, що відрізняються на state_frame: [{path, a, b}]
##   lines        звіт рядками (англійською, для консолі)
##   error        "" або чому дамп не схожий на дамп (validate): тоді решта порожня, а lines — це повідомлення
static func compare(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {"meta": [], "hash_frame": -1, "last_equal_frame": -1, "input_frame": -1, "input_slot": -1,
			"commands_only_a": [], "commands_only_b": [], "state_frame": -1, "state_frames_common": 0, "fields": [],
			"lines": PackedStringArray(), "error": ""}
	var problems := PackedStringArray()
	for pair: Array in [["A", a], ["B", b]]:
		var problem := validate(pair[1])
		if problem != "":
			problems.append("%s is not a desync dump: %s" % [pair[0], problem])
	if not problems.is_empty():
		out.error = "; ".join(problems)
		out.lines = problems
		return out
	var meta: Array = out.meta
	for section: String in ["versions", "session"]:
		_diff(section, a.get(section, {}), b.get(section, {}), meta)
	# Свій слот у двох ПК різний за задумом
	out.meta = meta.filter(func(d: Dictionary) -> bool: return d.path != "session.local_slot")
	# Хеші підтверджених кадрів
	var ha: Dictionary = a.get("hashes", {})
	var hb: Dictionary = b.get("hashes", {})
	for f in _common_frames(ha, hb):
		if str(ha[str(f)]) != str(hb[str(f)]):
			out.hash_frame = f
			break
		out.last_equal_frame = f
	# Ввід: кожен слот окремо, лише справжній з обох боків
	for slot in 2:
		var key := "slot%d" % slot
		var ia: Dictionary = (a.get("inputs", {}) as Dictionary).get(key, {})
		var ib: Dictionary = (b.get("inputs", {}) as Dictionary).get(key, {})
		for f in _common_frames(ia, ib):
			var va := str(ia[str(f)])
			var vb := str(ib[str(f)])
			if va.ends_with(PREDICTED_MARK) or vb.ends_with(PREDICTED_MARK) or va == vb:
				continue
			if int(out.input_frame) < 0 or f < int(out.input_frame):
				out.input_frame = f
				out.input_slot = slot
			break
	var ca: Array = a.get("commands", [])
	var cb: Array = b.get("commands", [])
	out.commands_only_a = ca.filter(func(c: Variant) -> bool: return not cb.has(c))
	out.commands_only_b = cb.filter(func(c: Variant) -> bool: return not ca.has(c))
	# Стани: перший спільний кадр, де вони різні
	var sa: Dictionary = a.get("states", {})
	var sb: Dictionary = b.get("states", {})
	var common := _common_frames(sa, sb)
	out.state_frames_common = common.size()
	for f in common:
		var fields: Array = []
		_diff("", sa[str(f)], sb[str(f)], fields)
		if not fields.is_empty():
			out.state_frame = f
			out.fields = fields
			break
	out.lines = _report(a, b, out, common)
	return out


## Чи схожий словник на дамп (чужий чи зіпсований JSON не має валити порівняння): "" — так, інакше що не так
## (англійською, для консолі). Перевіряє типи верхнього рівня й один рівень углиб там, де compare() його читає.
static func validate(dump: Dictionary) -> String:
	if dump.is_empty():
		return "empty or not a JSON object"
	var format: Variant = dump.get("format")
	if not (format is int or format is float) or int(format) != FORMAT:
		return "unsupported \"format\" %s (expected %d)" % [str(format), FORMAT]
	for key: String in ["versions", "session", "desync", "inputs", "hashes", "states"]:
		if not dump.get(key) is Dictionary:
			return "\"%s\" must be an object" % key
	if not dump.get("commands") is Array:
		return "\"commands\" must be an array"
	for key: String in ["slot0", "slot1"]:
		if not (dump.inputs as Dictionary).get(key) is Dictionary:
			return "\"inputs.%s\" must be an object" % key
	for key: Variant in dump.states:
		if not dump.states[key] is Dictionary:
			return "\"states.%s\" must be an object" % str(key)
	return ""


## Спільні ключі-кадри двох словників за зростанням.
static func _common_frames(a: Dictionary, b: Dictionary) -> Array[int]:
	var out: Array[int] = []
	for k: Variant in a:
		# Лише ключі-числа ("120"): сміттєвий ключ зіпсованого файлу не є кадром
		if b.has(k) and str(k).is_valid_int() and str(int(str(k))) == str(k):
			out.append(int(str(k)))
	out.sort()
	return out


## Рекурсивно збирає відмінності двох значень JSON у out: [{path, a, b}] (відсутнє значення — null).
static func _diff(path: String, a: Variant, b: Variant, out: Array) -> void:
	if a is Dictionary and b is Dictionary:
		var keys: Array = (a as Dictionary).keys()
		for k: Variant in b:
			if not keys.has(k):
				keys.append(k)
		for k: Variant in keys:
			_diff(str(k) if path == "" else "%s.%s" % [path, k], (a as Dictionary).get(k), (b as Dictionary).get(k), out)
		return
	if a is Array and b is Array:
		for i in maxi((a as Array).size(), (b as Array).size()):
			_diff("%s[%d]" % [path, i], a[i] if i < (a as Array).size() else null,
					b[i] if i < (b as Array).size() else null, out)
		return
	var numbers := (a is int or a is float) and (b is int or b is float)
	# Числа після JSON — float, у щойно зібраному дампі — int: порівнюємо за значенням
	var same: bool = float(a) == float(b) if numbers else typeof(a) == typeof(b) and a == b
	if not same:
		out.append({"path": path, "a": a, "b": b})


static func _report(a: Dictionary, b: Dictionary, r: Dictionary, common_states: Array[int]) -> PackedStringArray:
	var lines := PackedStringArray()
	var da: Dictionary = a.get("desync", {})
	var db: Dictionary = b.get("desync", {})
	lines.append("A: %s, desync frame %s (%s, %s), local hash %s, partner hash %s" % [a.get("role", "?"),
			_num(da.get("frame", -1)), da.get("detected_by", "?"), da.get("fault", "?"), da.get("local_hash", "?"),
			da.get("partner_hash", "?")])
	lines.append("B: %s, desync frame %s (%s, %s), local hash %s, partner hash %s" % [b.get("role", "?"),
			_num(db.get("frame", -1)), db.get("detected_by", "?"), db.get("fault", "?"), db.get("local_hash", "?"),
			db.get("partner_hash", "?")])
	if a.get("role", "") == b.get("role", "?"):
		lines.append("WARNING: both dumps have the same role, expected one host and one guest")
	for d: Dictionary in r.meta:
		lines.append("SETUP DIFFERS: %s: A = %s, B = %s" % [d.path, _value(d.a), _value(d.b)])
	if int(r.hash_frame) >= 0:
		lines.append("First frame with different confirmed hashes: %d (last equal: %d)" % [r.hash_frame,
				r.last_equal_frame])
	else:
		lines.append("No different hashes among common confirmed frames (last equal: %d)" % r.last_equal_frame)
	if int(r.input_frame) >= 0:
		var key := str(int(r.input_frame))
		var slot_key := "slot%d" % int(r.input_slot)
		lines.append("First frame with different confirmed inputs: %d (slot %d): A = %s, B = %s" % [r.input_frame,
				r.input_slot, a.inputs[slot_key][key], b.inputs[slot_key][key]])
	else:
		lines.append("Confirmed inputs are the same in the common window")
	for c: Variant in r.commands_only_a:
		lines.append("Session command only in A: %s" % c)
	for c: Variant in r.commands_only_b:
		lines.append("Session command only in B: %s" % c)
	if common_states.is_empty():
		lines.append("No common frames with a state dump, fields cannot be compared")
	elif int(r.state_frame) < 0:
		lines.append("States are identical at all %d common frames (%d..%d)" % [common_states.size(), common_states[0],
				common_states[-1]])
	else:
		var fields: Array = r.fields
		lines.append("First common frame with different state: %d (%d common frames %d..%d), %d fields differ:" % [
				r.state_frame, common_states.size(), common_states[0], common_states[-1], fields.size()])
		for i in mini(fields.size(), REPORT_FIELDS):
			var d: Dictionary = fields[i]
			lines.append("  %s: A = %s, B = %s" % [d.path, _value(d.a), _value(d.b)])
		if fields.size() > REPORT_FIELDS:
			lines.append("  ... and %d more" % (fields.size() - REPORT_FIELDS))
	return lines


static func _value(v: Variant) -> String:
	return JSON.stringify(v, "", false, true)


static func _num(v: Variant) -> String:
	return str(int(v)) if v is int or v is float else str(v)
