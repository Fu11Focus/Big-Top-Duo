extends SceneTree
## Вектор детермінізму між платформами (P6, ADR-0014): той самий сценарний журнал вводу на всіх ручних кімнатах
## (Rooms.LIST) і тестовому рівні, DET_TICKS кроків на кожній; друкує state_hash по кімнатах і загальний.
## Запустити на двох машинах (macOS ARM, Windows/Linux x86) і порівняти вивід: рядки мають збігтися побайтово.
##
## Ввід — сценарний генератор tests/scripted_input.gd (без RNG рушія й тригонометрії, однаковий на будь-якій платформі).
##
## Запуск: godot --headless --path . --script res://tools/det_vector.gd [-- verbose]
## verbose — ще й хеш кожні CHECK_EVERY кроків і хеші груп (знайти, де й що розійшлося першим).

const DET_TICKS := 3600   # кроків на кімнату (1 хв гри)
const CHECK_EVERY := 600  # verbose: проміжний хеш кожні стільки кроків
const SEED := 20261204
## Події, які рахуємо, щоб бачити, що сценарій справді зачепив механіки.
const COUNTED := ["jump", "grab", "throw", "whip", "whip_hit", "dash", "bump", "seesaw", "crate_land", "lift_start", "rope_taut",
		"fragile_break", "plate_down", "door_open", "poster_broken", "star"]

const ScriptedInput := preload("res://tests/scripted_input.gd")


func _init() -> void:
	var verbose := OS.get_cmdline_user_args().has("verbose")
	print("det_vector: Godot %s, %s %s, ticks=%d" % [Engine.get_version_info().string, OS.get_name(),
			Engine.get_architecture_name(), DET_TICKS])
	var total := 0
	var levels: Array[Dictionary] = [{"name": "test_level", "lvl": LevelData.test_level()}]
	for i in Rooms.count():
		levels.append({"name": Rooms.title_key(i), "lvl": Rooms.load_room(i)})
	var hash_usec := 0
	var hash_calls := 0
	for k in levels.size():
		var w := Sim.new(levels[k].lvl)
		var scripted := ScriptedInput.new(SEED + k * 7919)
		var chain := 0
		var counts := {}
		for t in DET_TICKS:
			var inputs: Array = []
			for p in w.players.size():
				inputs.append(scripted.input_for(t, w, p))
			w.step(inputs)
			for e: Dictionary in w.events:
				counts[e.type] = int(counts.get(e.type, 0)) + 1
				if e.type == "whip" and e.hit:
					counts["whip_hit"] = int(counts.get("whip_hit", 0)) + 1
			var t0 := Time.get_ticks_usec()
			var h := w.state_hash()
			hash_usec += Time.get_ticks_usec() - t0
			hash_calls += 1
			chain = Sim.hash_value([chain, h])
			if verbose and (t + 1) % CHECK_EVERY == 0:
				print("  %s t=%d state=%s %s" % [levels[k].name, t + 1, _hex(h), _groups_text(w)])
		var final := w.state_hash()
		total = Sim.hash_value([total, chain])
		var ev := PackedStringArray()
		for c: String in COUNTED:
			if counts.has(c):
				ev.append("%s:%d" % [c, counts[c]])
		print("%-28s state=%s chain=%s  [%s]" % [levels[k].name, _hex(final), _hex(chain), " ".join(ev)])
	print("TOTAL %s" % _hex(total))
	print("state_hash: %.1f мкс у середньому (%d викликів)" % [float(hash_usec) / hash_calls, hash_calls])
	quit(0)


func _groups_text(w: Sim) -> String:
	var g := w.group_hashes()
	var parts := PackedStringArray()
	for name: String in Sim.SNAP_GROUPS:
		parts.append("%s=%s" % [name, _hex(g[name])])
	return " ".join(parts)


## 64-бітний хеш як 16 шістнадцяткових цифр без знака.
func _hex(h: int) -> String:
	return "%08x%08x" % [(h >> 32) & 0xffffffff, h & 0xffffffff]
