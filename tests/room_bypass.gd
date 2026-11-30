extends RefCounted
## Перебір обхідних шляхів у кімнатах: дії героїв з таблиці досяжності (docs/design/reach.md),
## окрім кидка й підкидної дошки. Дії легкого — також із ривком (RB) у будь-який крок польоту.
## Дії «з ящика» (легкий чи піраміда на ящику, важкий з ящика; CRATE_*_KINDS) — окремі списки: ящик 0 кімнати
## ставиться в точку дії (перебір щедрий: чи можна дотягти ящик туди, не перевіряємо).
## Кімната — індекс Rooms.LIST або {"rows": PackedStringArray, "latch": Array} (згенеровані кімнати пулу, ітерація 4 P5).
## Ціль легкого — зірка (light_star) або клітинка (light_cell: торкнутися її, напр. над верхом вежі).
## Кожну дію пробуємо в багатьох точках біля цілі,
## з найкращим моментом натискання (перебором, як у tests/test_reach.gd) і двома способами кермування.
## Кімната вимагає задуманої дії, якщо жодна з цих спроб не дістає цілі.
##
## Не тест сам по собі (tools/test.sh запускає лише test_*.gd): його підключають test_zones,
## test_zones, test_seesaw, test_puzzles і test_room_cannonball_v2 через preload.

const T := LevelData.TILE

## Дії легкого (ціль — зірка).
enum {
	LIGHT_JUMP,     # легкий сам
	PYRAMID,        # легкий стрибає з голови важкого, що стоїть
	PYRAMID_JUMP,   # піраміда в стрибку: важкий стрибає, легкий відштовхується в момент t
	BUMP_GROUND,    # удар пузом, легкий на землі перед важким
	BUMP_HEAD,      # удар пузом з голови
	BUMP_HEAD_JUMP, # удар пузом з голови в стрибку важкого (удар у момент t)
	CRATE_LIGHT,    # легкий стрибає з ящика
	CRATE_PYRAMID,  # піраміда на ящику: важкий стоїть на ящику, легкий стрибає з його голови
}

## Дії важкого (ціль — уступ).
enum {
	HEAVY_JUMP,          # важкий сам
	HEAVY_ON_LIGHT,      # важкий стрибає з голови легкого
	HEAVY_ON_LIGHT_JUMP, # те саме, а легкий підстрибує під ним (важкий відштовхується в момент t)
	CRATE_HEAVY,         # важкий стрибає з ящика
}

const LIGHT_KINDS := [LIGHT_JUMP, PYRAMID, PYRAMID_JUMP, BUMP_GROUND, BUMP_HEAD, BUMP_HEAD_JUMP]
const HEAVY_KINDS := [HEAVY_JUMP, HEAVY_ON_LIGHT, HEAVY_ON_LIGHT_JUMP]
## Дії з ящика (лише в кімнатах, де є ящик).
const CRATE_LIGHT_KINDS := [CRATE_LIGHT, CRATE_PYRAMID]
const CRATE_HEAVY_KINDS := [CRATE_HEAVY]

const _BUMP_KINDS := [BUMP_GROUND, BUMP_HEAD, BUMP_HEAD_JUMP]
const _TIMED_KINDS := [PYRAMID_JUMP, BUMP_HEAD_JUMP]
const _HEAVY_TIMED_KINDS := [HEAVY_ON_LIGHT_JUMP]
const _KIND_NAMES := ["легкий сам", "піраміда", "піраміда в стрибку", "удар пузом з землі", "удар пузом з голови",
		"удар пузом з голови в стрибку", "легкий з ящика", "піраміда на ящику"]
const _HEAVY_KIND_NAMES := ["важкий сам", "важкий з голови легкого", "важкий з голови легкого в стрибку",
		"важкий з ящика"]

const RANGE := 8        # на скільки тайлів ліворуч і праворуч від цілі ставимо героїв
const BUMP_RANGE := 14  # удар пузом летить далеко: його пробуємо ширше
const MAX_T := 30       # найпізніший момент другої дії (кроків після стрибка важкого)
const STEER_ALWAYS := 0 # кермує до цілі одразу
const STEER_LATE := 1   # летить прямо вгору й кермує, лише почавши падати… або вже вище за ціль

## Підсумок останньої спроби легкого (для перебору моменту ривка): кроки польоту, з яких ривок
## стартував би з верхом легкого вище низу зірки.
static var _last_high: Array[int] = []
static var _last_air := 0 # номер поточного кроку польоту (від відриву)


## Перша вдала спроба легкого дістати зірку star_i у кімнаті room, або "" — якщо жодна не дістала.
static func light_star(room: Variant, star_i: int, kinds: Array) -> String:
	var lvl := _level(room)
	return _light_target(room, lvl.stars[star_i], star_i, kinds)


## Перша вдала спроба легкого торкнутися клітинки cell (напр., над верхом вежі), або "". skip(cx, ground) — точки, з яких
## не пробувати (напр., звідки до цілі й так дійти ходою: верх вежі, що стоїть на підлозі, — теж «підлога» для _ground).
static func light_cell(room: Variant, cell: Vector2i, kinds: Array, skip := Callable()) -> String:
	return _light_target(room, cell, -1, kinds, skip)


## Карта кімнати: індекс Rooms.LIST або {"rows", "latch"}.
static func _level(room: Variant) -> LevelData:
	if room is int:
		return Rooms.load_room(room)
	var d: Dictionary = room
	return LevelData.parse(d.rows, d.get("latch", []))


## star_i ≥ 0 — ціль зірка (клітинка star), інакше — дотик до клітинки star.
static func _light_target(room: Variant, star: Vector2i, star_i: int, kinds: Array, skip := Callable()) -> String:
	var lvl := _level(room)
	var probe := Sim.new(lvl)
	if lvl.crate_cells.is_empty():
		kinds = kinds.filter(func(k: int) -> bool: return not k in CRATE_LIGHT_KINDS)
	var star_cx := (star.x + 0.5) * T
	var star_bottom := (star.y + 1) * T
	for kind: int in kinds:
		var rng := BUMP_RANGE if kind in _BUMP_KINDS else RANGE
		var ts: Array = range(0, MAX_T + 1) if kind in _TIMED_KINDS else [0]
		for k in range(-rng * 2, rng * 2 + 1):
			var cx := star_cx + k * T / 2.0
			if skip.is_valid() and skip.call(cx, _ground(probe, cx)):
				continue
			for t: int in ts:
				for steer in [STEER_ALWAYS, STEER_LATE]:
					if _light_try(room, star, star_i, kind, cx, t, steer):
						return "%s (x=%.1f тайла, t=%d)" % [_KIND_NAMES[kind], cx / T, t]
					# Ривок (RB) висоти не додає: до ривка політ той самий, а з ривком і після нього
					# легкий не вище точки, звідки рвонув. Тож пробуємо лише ті кроки польоту, де верх
					# легкого (без ривка) вище низу зірки: з нижчої точки зірки вже не торкнутися
					var highs := _last_high.duplicate()
					for d: int in highs:
						if _light_try(room, star, star_i, kind, cx, t, steer, d):
							return "%s + ривок (x=%.1f тайла, t=%d, ривок на кроці польоту %d)" % [
									_KIND_NAMES[kind], cx / T, t, d]
	return ""


## Перша вдала спроба важкого стати на поверхню на висоті top_y правіше за x_min, або "".
## skip(cx, ground) — як у light_cell.
static func heavy_ledge(room: Variant, top_y: float, x_min: float, kinds: Array, skip := Callable()) -> String:
	var lvl := _level(room)
	if lvl.crate_cells.is_empty():
		kinds = kinds.filter(func(k: int) -> bool: return k != CRATE_HEAVY)
	var probe := Sim.new(lvl)
	for kind: int in kinds:
		var ts: Array = range(0, MAX_T + 1) if kind in _HEAVY_TIMED_KINDS else [0]
		for k in range(1, RANGE * 2 + 1):
			var cx := x_min - k * T / 2.0
			if skip.is_valid() and skip.call(cx, _ground(probe, cx)):
				continue
			for t: int in ts:
				if _heavy_try(room, top_y, x_min, kind, cx, t):
					return "%s (x=%.1f тайла, t=%d)" % [_HEAVY_KIND_NAMES[kind], cx / T, t]
	return ""


# --- Спроби --------------------------------------------------------------------

## dash_at — на якому кроці польоту (від відриву) легкий робить ривок у бік зірки; -1 — без ривка.
## Після спроби в _last_high — кроки польоту, з яких ривок стартував би вище низу зірки.
static func _light_try(room: Variant, star: Vector2i, star_i: int, kind: int, cx: float, t: int, steer: int,
		dash_at := -1) -> bool:
	_last_high = []
	_last_air = 0
	var w := Sim.new(_level(room))
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var star_cx := (star.x + 0.5) * T
	var star_bottom := (star.y + 1) * T
	var dir := 1 if star_cx >= cx else -1
	var ground := _ground(w, cx)
	if is_nan(ground):
		return false
	var stand := ground
	match kind:
		LIGHT_JUMP:
			if not _place(w, light, cx, stand):
				return false
			_park(w, heavy, cx)
		BUMP_GROUND:
			if not _place(w, light, cx, stand):
				return false
			var hx := cx - dir * (light.w / 2 + heavy.w / 2 + 0.5)
			if not _place(w, heavy, hx, stand):
				return false
		CRATE_LIGHT, CRATE_PYRAMID:
			if not _place_crate(w, cx, stand):
				return false
			_park(w, heavy, cx)
			_settle(w, 2)
			var top := w.crates[0].y
			if kind == CRATE_LIGHT:
				if not _place(w, light, cx, top - 0.5):
					return false
			else:
				if not _place(w, heavy, cx, top - 0.5):
					return false
				_settle(w, 2)
				if not _place(w, light, cx, heavy.y - 0.5):
					return false
		_:
			if not _place(w, heavy, cx, stand):
				return false
			_settle(w, 2)
			if not _place(w, light, cx, heavy.y - 0.5):
				return false
	_settle(w, 6)
	if kind in [PYRAMID, PYRAMID_JUMP, BUMP_HEAD, BUMP_HEAD_JUMP, CRATE_PYRAMID] and light.standing_on != heavy.id:
		return false
	if kind == CRATE_LIGHT and light.on_crate != 0 or kind == CRATE_PYRAMID and heavy.on_crate != 0:
		return false
	heavy.facing = dir
	var is_bump := kind in _BUMP_KINDS
	var heavy_jumps := kind in [PYRAMID_JUMP, BUMP_HEAD_JUMP]
	var gone := false # легкий уже відірвався (стрибнув або його запустили)
	for i in 240:
		var hin := _in()
		var lin := _in()
		if heavy_jumps:
			hin.jump = true
		if is_bump:
			hin.bump = i == t
			hin.move_x = 0.0
		elif i >= t:
			lin.jump = true
		if gone:
			lin.jump = true
			var dx := star_cx - (light.x + light.w / 2)
			var go := steer == STEER_ALWAYS or light.vy >= 0.0 or light.bottom() < star_bottom
			lin.move_x = clampf(dx / 4.0, -1.0, 1.0) if go else 0.0
			if _last_air == dash_at:
				lin.dash = true
				lin.move_x = signf(dx) if dx != 0.0 else float(light.facing)
			_last_air += 1
		w.step([hin, lin])
		if star_i >= 0 and w.star_taken[star_i] or star_i < 0 and w._touches_cell(light, star):
			return true
		if not gone:
			gone = light.launched or (not light.on_ground and light.standing_on == -1 and light.vy < 0.0)
		# Звідси стартував би ривок наступного кроку польоту
		if gone and light.y < star_bottom:
			_last_high.append(_last_air)
		if _last_air == 0:
			if i > MAX_T + 10 and not gone:
				return false
			continue
		# Падає нижче зірки — вище вже не злетить (повторно не стрибаємо)
		if light.vy > 0.0 and light.y > star_bottom:
			return false
		if light.on_ground and i > t + 3:
			return false
	return false


static func _heavy_try(room: Variant, top_y: float, x_min: float, kind: int, cx: float, t: int) -> bool:
	var w := Sim.new(_level(room))
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var ground := _ground(w, cx)
	if is_nan(ground):
		return false
	var stand := ground
	match kind:
		HEAVY_JUMP:
			if not _place(w, heavy, cx, stand):
				return false
			_park(w, light, cx)
		CRATE_HEAVY:
			if not _place_crate(w, cx, stand):
				return false
			_park(w, light, cx)
			_settle(w, 2)
			if not _place(w, heavy, cx, w.crates[0].y - 0.5):
				return false
		_:
			if not _place(w, light, cx, stand):
				return false
			_settle(w, 2)
			if not _place(w, heavy, cx, light.y - 0.5):
				return false
	_settle(w, 6)
	if kind in [HEAVY_ON_LIGHT, HEAVY_ON_LIGHT_JUMP] and heavy.standing_on != light.id:
		return false
	if kind == CRATE_HEAVY and heavy.on_crate != 0:
		return false
	var light_jumps := kind in _HEAVY_TIMED_KINDS
	for i in 240:
		var lin := _in()
		var hin := _in()
		if light_jumps:
			lin.jump = true
		if i >= t:
			hin.jump = true
			hin.move_x = 1.0 if heavy.vy >= 0.0 or heavy.bottom() < top_y else 0.0
		w.step([hin, lin])
		if heavy.on_ground and absf(heavy.bottom() - top_y) < 0.5 and heavy.x >= x_min - 0.5:
			return true
		if i > t + 5 and heavy.on_ground and heavy.standing_on == -1:
			return false
	return false


# --- Допоміжне -----------------------------------------------------------------

## Підлога під точкою: верх найнижчої суцільної ділянки тайлів (плаваючі уступи над нею не рахуються)
## або поверхня краю дошки. NAN — тут не стати (опора дошки, стіна).
static func _ground(w: Sim, cx: float) -> float:
	for i in w.level.seesaws.size():
		var pivot_x: float = int(w.level.seesaws[i].pivot) * T
		if cx > pivot_x - 8.0 and cx < pivot_x + T + 8.0:
			return NAN
		for side in 2:
			var e := w.seesaw_edge_span(i, side)
			if cx > e.x and cx < e.y:
				return w.seesaw_edge_top(i, side)
	var col := floori(cx / T)
	if col <= 0 or col >= w.level.width - 1:
		return NAN
	var row := w.level.height - 1
	while row > 0 and w.level.solid_at(col, row):
		row -= 1
	return (row + 1) * T


## Ставить героя центром у cx ногами на bottom. false — там тверде.
static func _place(w: Sim, p: Sim.Player, cx: float, bottom: float) -> bool:
	p.x = cx - p.w / 2
	p.y = bottom - p.h
	p.vx = 0.0
	p.vy = 0.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.air_top_y = p.y
	p.on_ground = false
	p.standing_on = -1
	return not w._box_hits_tile(p.x, p.y, p.w, p.h)


## Ставить ящик 0 центром у cx на bottom. false — там тверде.
static func _place_crate(w: Sim, cx: float, bottom: float) -> bool:
	var c := w.crates[0]
	c.x = cx - c.w / 2
	c.y = bottom - c.h
	c.vx = 0.0
	c.vy = 0.0
	c.prev_x = c.x
	c.prev_y = c.y
	c.air_top_y = c.y
	c.on_ground = false
	return not w._box_hits_tile(c.x, c.y, c.w, c.h)


## Відводить героя, що не бере участі, подалі від точки дії (на його спавн або в протилежний бік).
static func _park(w: Sim, p: Sim.Player, cx: float) -> void:
	if absf(p.x + p.w / 2 - cx) > 3 * T:
		return
	for k in [6, -6, 10, -10]:
		var x: float = cx + k * T
		var g := _ground(w, x)
		if not is_nan(g) and _place(w, p, x, g):
			return


static func _settle(w: Sim, n: int) -> void:
	for i in n:
		w.step([_in(), _in()])


static func _in() -> Dictionary:
	return {"move_x": 0.0, "move_y": 0.0, "jump": false, "bump": false, "action": false, "ability": false,
			"dash": false}
