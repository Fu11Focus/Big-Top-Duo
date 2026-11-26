extends RefCounted
## Перебір обхідних шляхів у кімнатах-уроках: усі дії з таблиці досяжності (docs/design/reach.md),
## окрім кидка, батога й підкидної дошки. Стос «гиря на ящику» пробуємо лише в кімнатах з ящиком. Дії легкого — також із ривком (RB) у будь-який крок польоту.
## Кожну дію пробуємо в багатьох точках біля цілі,
## з найкращим моментом натискання (перебором, як у tests/test_reach.gd) і двома способами кермування.
## Кімната вимагає задуманої дії, якщо жодна з цих спроб не дістає цілі.
##
## Не тест сам по собі (tools/test.sh запускає лише test_*.gd): його підключають test_zones,
## test_seesaw і test_abilities через preload.

const T := LevelData.TILE

## Дії легкого (ціль — зірка).
enum {
	LIGHT_JUMP,          # легкий сам
	LIGHT_BELL,          # легкий з гирі
	PYRAMID,             # легкий стрибає з голови важкого, що стоїть
	PYRAMID_JUMP,        # піраміда в стрибку: важкий стрибає, легкий відштовхується в момент t
	PYRAMID_BELL,        # піраміда на гирі
	PYRAMID_JUMP_BELL,   # піраміда в стрибку з гирі
	BUMP_GROUND,         # удар пузом, легкий на землі перед важким
	BUMP_HEAD,           # удар пузом з голови
	BUMP_HEAD_JUMP,      # удар пузом з голови в стрибку важкого (удар у момент t)
	BUMP_HEAD_BELL,      # удар пузом з голови важкого на гирі
	BUMP_HEAD_JUMP_BELL, # те саме в стрибку з гирі
	LIGHT_STACK,         # легкий зі стосу «гиря на ящику» (потрібен ящик у кімнаті)
	PYRAMID_STACK,       # піраміда на стосі: важкий на гирі на ящику, легкий з його голови
	PYRAMID_JUMP_STACK,  # піраміда в стрибку зі стосу
}

## Дії важкого (ціль — уступ).
enum {
	HEAVY_JUMP,            # важкий сам
	HEAVY_BELL,            # важкий з гирі
	HEAVY_ON_LIGHT,        # важкий стрибає з голови легкого
	HEAVY_ON_LIGHT_JUMP,   # те саме, а легкий підстрибує під ним (важкий відштовхується в момент t)
	HEAVY_ON_LIGHT_BELL,   # важкий з голови легкого, що стоїть на гирі
	HEAVY_ON_LIGHT_JUMP_BELL,
	HEAVY_STACK,           # важкий зі стосу «гиря на ящику» (потрібен ящик у кімнаті)
	HEAVY_ON_LIGHT_STACK,  # важкий з голови легкого, що стоїть на стосі
}

const LIGHT_KINDS := [LIGHT_JUMP, LIGHT_BELL, PYRAMID, PYRAMID_JUMP, PYRAMID_BELL, PYRAMID_JUMP_BELL,
		BUMP_GROUND, BUMP_HEAD, BUMP_HEAD_JUMP, BUMP_HEAD_BELL, BUMP_HEAD_JUMP_BELL,
		LIGHT_STACK, PYRAMID_STACK, PYRAMID_JUMP_STACK]
const NO_BELL_KINDS := [LIGHT_JUMP, PYRAMID, PYRAMID_JUMP, BUMP_GROUND, BUMP_HEAD, BUMP_HEAD_JUMP]
const HEAVY_KINDS := [HEAVY_JUMP, HEAVY_BELL, HEAVY_ON_LIGHT, HEAVY_ON_LIGHT_JUMP, HEAVY_ON_LIGHT_BELL,
		HEAVY_ON_LIGHT_JUMP_BELL, HEAVY_STACK, HEAVY_ON_LIGHT_STACK]
## Дії зі стосу «гиря на ящику»: у кімнаті без ящика їх пропускаємо
const STACK_KINDS := [LIGHT_STACK, PYRAMID_STACK, PYRAMID_JUMP_STACK]
const HEAVY_STACK_KINDS := [HEAVY_STACK, HEAVY_ON_LIGHT_STACK]

const _BELL_KINDS := [LIGHT_BELL, PYRAMID_BELL, PYRAMID_JUMP_BELL, BUMP_HEAD_BELL, BUMP_HEAD_JUMP_BELL]
const _TIMED_KINDS := [PYRAMID_JUMP, PYRAMID_JUMP_BELL, BUMP_HEAD_JUMP, BUMP_HEAD_JUMP_BELL, PYRAMID_JUMP_STACK]
const _HEAVY_BELL_KINDS := [HEAVY_BELL, HEAVY_ON_LIGHT_BELL, HEAVY_ON_LIGHT_JUMP_BELL]
const _HEAVY_TIMED_KINDS := [HEAVY_ON_LIGHT_JUMP, HEAVY_ON_LIGHT_JUMP_BELL]
const _KIND_NAMES := ["легкий сам", "легкий з гирі", "піраміда", "піраміда в стрибку", "піраміда на гирі",
		"піраміда в стрибку з гирі", "удар пузом з землі", "удар пузом з голови",
		"удар пузом з голови в стрибку", "удар пузом з голови на гирі", "удар пузом з голови в стрибку з гирі",
		"легкий зі стосу", "піраміда на стосі", "піраміда в стрибку зі стосу"]
const _HEAVY_KIND_NAMES := ["важкий сам", "важкий з гирі", "важкий з голови легкого",
		"важкий з голови легкого в стрибку", "важкий з голови легкого на гирі",
		"важкий з голови легкого в стрибку на гирі", "важкий зі стосу", "важкий з голови легкого на стосі"]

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
static func light_star(room: int, star_i: int, kinds: Array) -> String:
	var lvl := Rooms.load_room(room)
	var star: Vector2i = lvl.stars[star_i]
	var star_cx := (star.x + 0.5) * T
	var star_bottom := (star.y + 1) * T
	for kind: int in kinds:
		if kind in STACK_KINDS and lvl.crate_cells.is_empty():
			continue
		var rng := BUMP_RANGE if kind in [BUMP_GROUND, BUMP_HEAD, BUMP_HEAD_JUMP, BUMP_HEAD_BELL,
				BUMP_HEAD_JUMP_BELL] else RANGE
		var ts: Array = range(0, MAX_T + 1) if kind in _TIMED_KINDS else [0]
		for k in range(-rng * 2, rng * 2 + 1):
			var cx := star_cx + k * T / 2.0
			for t: int in ts:
				for steer in [STEER_ALWAYS, STEER_LATE]:
					if _light_try(room, star_i, kind, cx, t, steer):
						return "%s (x=%.1f тайла, t=%d)" % [_KIND_NAMES[kind], cx / T, t]
					# Ривок (RB) висоти не додає: до ривка політ той самий, а з ривком і після нього
					# легкий не вище точки, звідки рвонув. Тож пробуємо лише ті кроки польоту, де верх
					# легкого (без ривка) вище низу зірки: з нижчої точки зірки вже не торкнутися
					var highs := _last_high.duplicate()
					for d: int in highs:
						if _light_try(room, star_i, kind, cx, t, steer, d):
							return "%s + ривок (x=%.1f тайла, t=%d, ривок на кроці польоту %d)" % [
									_KIND_NAMES[kind], cx / T, t, d]
	return ""


## Перша вдала спроба важкого стати на поверхню на висоті top_y правіше за x_min, або "".
static func heavy_ledge(room: int, top_y: float, x_min: float, kinds: Array) -> String:
	var no_crate := Rooms.load_room(room).crate_cells.is_empty()
	for kind: int in kinds:
		if kind in HEAVY_STACK_KINDS and no_crate:
			continue
		var ts: Array = range(0, MAX_T + 1) if kind in _HEAVY_TIMED_KINDS else [0]
		for k in range(1, RANGE * 2 + 1):
			var cx := x_min - k * T / 2.0
			for t: int in ts:
				if _heavy_try(room, top_y, x_min, kind, cx, t):
					return "%s (x=%.1f тайла, t=%d)" % [_HEAVY_KIND_NAMES[kind], cx / T, t]
	return ""


# --- Спроби --------------------------------------------------------------------

## dash_at — на якому кроці польоту (від відриву) легкий робить ривок у бік зірки; -1 — без ривка.
## Після спроби в _last_high — кроки польоту, з яких ривок стартував би вище низу зірки.
static func _light_try(room: int, star_i: int, kind: int, cx: float, t: int, steer: int, dash_at := -1) -> bool:
	_last_high = []
	_last_air = 0
	var w := Sim.new(Rooms.load_room(room))
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var star: Vector2i = w.level.stars[star_i]
	var star_cx := (star.x + 0.5) * T
	var star_bottom := (star.y + 1) * T
	var dir := 1 if star_cx >= cx else -1
	var ground := _ground(w, cx)
	if is_nan(ground):
		return false
	var stand := ground
	if kind in _BELL_KINDS:
		if not _put_bell(w, cx, ground):
			return false
		stand = w.bell.y
	elif kind in STACK_KINDS:
		if not _put_stack(w, cx, ground):
			return false
		stand = w.bell.y
	match kind:
		LIGHT_JUMP, LIGHT_BELL, LIGHT_STACK:
			if not _place(w, light, cx, stand):
				return false
			_park(w, heavy, cx)
		BUMP_GROUND:
			if not _place(w, light, cx, stand):
				return false
			var hx := cx - dir * (light.w / 2 + heavy.w / 2 + 0.5)
			if not _place(w, heavy, hx, stand):
				return false
		_:
			if not _place(w, heavy, cx, stand):
				return false
			_settle(w, 2)
			if not _place(w, light, cx, heavy.y - 0.5):
				return false
	_settle(w, 6)
	if kind in [PYRAMID, PYRAMID_JUMP, PYRAMID_BELL, PYRAMID_JUMP_BELL, BUMP_HEAD, BUMP_HEAD_JUMP,
			BUMP_HEAD_BELL, BUMP_HEAD_JUMP_BELL, PYRAMID_STACK, PYRAMID_JUMP_STACK] and light.standing_on != heavy.id:
		return false
	heavy.facing = dir
	var is_bump := kind in [BUMP_GROUND, BUMP_HEAD, BUMP_HEAD_JUMP, BUMP_HEAD_BELL, BUMP_HEAD_JUMP_BELL]
	var heavy_jumps := kind in [PYRAMID_JUMP, PYRAMID_JUMP_BELL, BUMP_HEAD_JUMP, BUMP_HEAD_JUMP_BELL, PYRAMID_JUMP_STACK]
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
		if w.star_taken[star_i]:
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


static func _heavy_try(room: int, top_y: float, x_min: float, kind: int, cx: float, t: int) -> bool:
	var w := Sim.new(Rooms.load_room(room))
	var heavy := w.players[Sim.HEAVY]
	var light := w.players[Sim.LIGHT]
	var ground := _ground(w, cx)
	if is_nan(ground):
		return false
	var stand := ground
	if kind in _HEAVY_BELL_KINDS:
		if not _put_bell(w, cx, ground):
			return false
		stand = w.bell.y
	elif kind in HEAVY_STACK_KINDS:
		if not _put_stack(w, cx, ground):
			return false
		stand = w.bell.y
	match kind:
		HEAVY_JUMP, HEAVY_BELL, HEAVY_STACK:
			if not _place(w, heavy, cx, stand):
				return false
			_park(w, light, cx)
		_:
			if not _place(w, light, cx, stand):
				return false
			_settle(w, 2)
			if not _place(w, heavy, cx, light.y - 0.5):
				return false
	_settle(w, 6)
	if kind in [HEAVY_ON_LIGHT, HEAVY_ON_LIGHT_JUMP, HEAVY_ON_LIGHT_BELL, HEAVY_ON_LIGHT_JUMP_BELL, HEAVY_ON_LIGHT_STACK] \
			and heavy.standing_on != light.id:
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


## Кладе гирю центром у cx на висоту ground. false — не влазить.
static func _put_bell(w: Sim, cx: float, ground: float) -> bool:
	var b := w.bell
	b.holder = -1
	b.pull_n = 0
	b.x = cx - b.w / 2
	b.y = ground - b.h
	b.vx = 0.0
	b.vy = 0.0
	b.prev_x = b.x
	b.prev_y = b.y
	b.air_top_y = b.y
	b.on_ground = false
	b.standing_on = -1
	return not w._box_hits_tile(b.x, b.y, b.w, b.h)


## Стос «гиря на ящику»: перший ящик кімнати центром у cx на висоту ground, гиря на ньому
## (у грі важкий стрибає над ящиком і скидає гирю з-під ніг). false — не влазить або ящика немає.
static func _put_stack(w: Sim, cx: float, ground: float) -> bool:
	if w.crates.is_empty():
		return false
	var c := w.crates[0]
	c.pull_n = 0
	c.x = cx - c.w / 2
	c.y = ground - c.h
	c.vx = 0.0
	c.vy = 0.0
	c.prev_x = c.x
	c.prev_y = c.y
	c.air_top_y = c.y
	c.on_ground = false
	c.standing_on = -1
	c.on_crate = -1
	if w._box_hits_tile(c.x, c.y, c.w, c.h):
		return false
	return _put_bell(w, cx, c.y)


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
