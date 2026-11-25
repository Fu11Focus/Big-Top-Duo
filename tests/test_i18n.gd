extends SceneTree
## Мультимовність (ADR-0006): переклади повні й узгоджені, у коді немає тексту для гравця.

const LOCALES := ["uk", "en"]
const KEY_PATTERN := "^(lang|hud|device|menu|ui|game|room)\\.[a-z0-9_.]+$"

var failures := 0


func _init() -> void:
	var catalogs := {}
	for loc in LOCALES:
		catalogs[loc] = _parse_po("res://locale/%s.po" % loc)
		_check(not catalogs[loc].is_empty(), "locale/%s.po читається і не порожній" % loc)

	# 1. Однаковий набір ключів у всіх мовах, без порожніх перекладів
	var base: Dictionary = catalogs[LOCALES[0]]
	for loc in LOCALES:
		var cat: Dictionary = catalogs[loc]
		var missing := base.keys().filter(func(k): return not cat.has(k))
		var extra := cat.keys().filter(func(k): return not base.has(k))
		var empty := cat.keys().filter(func(k): return String(cat[k]).strip_edges() == "")
		_check(missing.is_empty() and extra.is_empty(), "%s: ті самі ключі, що й %s %s" % [loc, LOCALES[0], _fmt(missing, extra)])
		_check(empty.is_empty(), "%s: немає порожніх перекладів %s" % [loc, str(empty) if not empty.is_empty() else ""])

	# 2. Плейсхолдери {назва} однакові в усіх мовах
	var placeholder := RegEx.create_from_string("\\{[a-z_]+\\}")
	for key in base:
		var expected := _placeholders(placeholder, base[key])
		for loc in LOCALES:
			var got := _placeholders(placeholder, catalogs[loc].get(key, ""))
			if got != expected:
				_check(false, "%s / %s: плейсхолдери %s замість %s" % [loc, key, got, expected])

	# 3. Ключі в коді існують у перекладах; 4. у рядках коду немає кирилиці
	var key_re := RegEx.create_from_string(KEY_PATTERN)
	var used := 0
	for path in _scripts():
		for lit in _string_literals(FileAccess.get_file_as_string(path)):
			if key_re.search(lit):
				used += 1
				_check_silent(base.has(lit), "%s: ключ «%s» є в перекладах" % [path, lit])
			if _has_cyrillic(lit):
				_check(false, "%s: текст для гравця напряму в коді: «%s» (винеси в locale/*.po)" % [path, lit])
	_check(used > 0, "у коді знайдено %d використань ключів, усі є в перекладах" % used)

	# 3а. Назви кімнат беруться через Rooms.title_key: кожна кімната й пісочниця мають назву в усіх мовах
	var room_keys: Array[String] = ["room.sandbox.title"]
	for i in Rooms.count():
		room_keys.append(Rooms.title_key(i))
	var rooms_ok := true
	for key in room_keys:
		for loc in LOCALES:
			var has: bool = catalogs[loc].has(key)
			rooms_ok = rooms_ok and has
			_check_silent(has, "%s: назва кімнати «%s» є в перекладах" % [loc, key])
	_check(rooms_ok, "назви %d кімнат і пісочниці є в усіх мовах" % Rooms.count())

	# 5. Рушій справді підхоплює переклади
	TranslationServer.set_locale("uk")
	var uk := TranslationServer.translate("hud.role.heavy")
	TranslationServer.set_locale("en")
	var en := TranslationServer.translate("hud.role.heavy")
	_check(uk == "Важкий" and en == "Heavy", "Godot перекладає ключ (uk: %s, en: %s)" % [uk, en])

	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


## Мінімальний розбір .po: msgid → msgstr (з багаторядковими рядками).
func _parse_po(path: String) -> Dictionary:
	var out := {}
	var text := FileAccess.get_file_as_string(path)
	var current := ""
	var id := ""
	var str_val := ""
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("msgid "):
			if id != "":
				out[id] = str_val
			id = _unquote(line.substr(6))
			str_val = ""
			current = "id"
		elif line.begins_with("msgstr "):
			str_val = _unquote(line.substr(7))
			current = "str"
		elif line.begins_with("\""):
			if current == "id":
				id += _unquote(line)
			elif current == "str":
				str_val += _unquote(line)
	if id != "":
		out[id] = str_val
	return out


func _unquote(s: String) -> String:
	s = s.strip_edges()
	return s.substr(1, s.length() - 2).c_unescape() if s.length() >= 2 else ""


func _scripts() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open("res://scripts")
	for f in dir.get_files():
		if f.ends_with(".gd"):
			out.append("res://scripts/" + f)
	return out


## Рядкові літерали GDScript без коментарів.
func _string_literals(src: String) -> Array[String]:
	var out: Array[String] = []
	var i := 0
	var n := src.length()
	while i < n:
		var c := src[i]
		if c == "#":
			while i < n and src[i] != "\n":
				i += 1
		elif c == "\"" or c == "'":
			var quote := c
			var j := i + 1
			var buf := ""
			while j < n and src[j] != quote and src[j] != "\n":
				if src[j] == "\\" and j + 1 < n:
					buf += src[j + 1]
					j += 2
					continue
				buf += src[j]
				j += 1
			out.append(buf)
			i = j + 1
		else:
			i += 1
	return out


func _has_cyrillic(s: String) -> bool:
	for ch in s:
		var code := ch.unicode_at(0)
		if code >= 0x0400 and code <= 0x04FF:
			return true
	return false


func _placeholders(re: RegEx, s: String) -> Array:
	var found := re.search_all(s).map(func(m): return m.get_string())
	found.sort()
	return found


func _fmt(missing: Array, extra: Array) -> String:
	var parts := []
	if not missing.is_empty():
		parts.append("бракує %s" % str(missing))
	if not extra.is_empty():
		parts.append("зайві %s" % str(extra))
	return "(" + ", ".join(parts) + ")" if not parts.is_empty() else ""


func _check_silent(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		printerr("  ✗ ", msg)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
