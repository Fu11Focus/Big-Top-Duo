extends SceneTree
## Спайк (не продакшн, у гру не вбудовано): референси пози для AI-перемальовування кадрів бігу важкого.
## Ставить HeavyRig у цільові пози процедурного бігу (8 рівномірних фаз циклу, HeavyRig.pose_run: таз
## за циклом — нижче в «низу», вище в польоті, коли обидві стопи над лінією підлоги) і рендерить кожну
## у SubViewport двічі: кольорова карта частин (пласкі кольори, тонкий чорний контур) і звичайний
## вигляд рига (текстури частин), обидва на рівному сірому #808080 без контурного світла hero_rim,
## з тонкою темнішою лінією підлоги (FLOOR_COLOR), щоб було видно підскок і фазу польоту.
## Поза береться цільова (target_pose), без згладжування переходів, тож кадри «чисті».
##
## Запуск:   tools/pose_refs.sh  (або напряму:
##           godot --path . --script res://tools/pose_refs.gd -- --out DIR [--parts DIR_ЧАСТИН_HI])
## --parts — тека з частинами в повній роздільності (process_parts.py з OUTPUT_SCALE = 1); без неї
## арт-варіант малюється ігровими частинами (≈200 px заввишки, на полотні розмиті).
## Тексту на кадрах немає навмисно: легенда кольорів — у PARTS_COLORS нижче.

const CANVAS := Vector2i(1024, 1280)
const BG := Color("#808080")
## Найвища фігура серед кадрів, px полотна (від лінії ніг до маківки).
const FIG_H := 1020.0
## Лінія підлоги (підошва опорної стопи), px від верху полотна; її колір і товщина.
const FLOOR_Y := 1190.0
const FLOOR_COLOR := Color("#6c6c6c")
const FLOOR_PX := 3.0
## Товщина контуру частин на карті, px полотна.
const LINE_PX := 3.0
## Суперсемплінг: рендер у SS разів більший і зменшення (2D MSAA у Compatibility не підтримується).
const SS := 2
const SHEET_COLS := 4
const SHEET_SCALE := 0.5

## Кольори карти частин: [ближня, дальня]. Ближні — яскраві, дальні — темніші відтінки того ж.
const PARTS_COLORS := {
	"head": [Color("#ffe14d"), Color("#ffe14d")],          # жовтий
	"torso": [Color("#3d7bff"), Color("#3d7bff")],         # синій
	"hips": [Color("#a04dff"), Color("#a04dff")],          # фіолетовий
	"upper_arm": [Color("#ff2d2d"), Color("#7a1010")],     # червоний
	"forearm": [Color("#ff9a1f"), Color("#7a4a08")],       # помаранчевий
	"hand": [Color("#ff6fd8"), Color("#7a2a66")],          # рожевий
	"thigh": [Color("#2be05a"), Color("#0f6b28")],         # зелений
	"shin": [Color("#19d3e6"), Color("#08646e")],          # блакитний
	"foot": [Color("#f5f5f5"), Color("#3a3a3a")],          # білий / темно-сірий
}

## Порядок шарів для референсу (від дальнього до ближнього). Відрізняється від HeavyRig.LAYERS:
## у ригу голова під тулубом і передпліччя дальньої руки під плечем — для референсу це не важливо,
## але ближня рука має бути повністю над тулубом, дальня — повністю за тулубом і тазом.
const REF_LAYERS: Array[String] = [
	"upper_arm_far", "forearm_far", "hand_far",
	"thigh_far", "foot_far", "shin_far",
	"hips",
	"thigh_near", "foot_near", "shin_near",
	"torso", "head",
	"upper_arm_near", "forearm_near", "hand_near",
]

## Фази кадрів у частках циклу рига (HeavyRig.pose_run), кожні 1/8 циклу. Кадр 1 — контакт ближньої
## ноги п'ятою, 2 — «низ» (присід на опорі), 3 — «прохід» (перекат на носок), 4 — політ (обидві стопи
## над підлогою, таз угорі), 5–8 — те саме для дальньої ноги.
const PHASE_START := 0.0

## Скільки кадрів чекати, поки в'юпорт перемалюється, перш ніж записати знімок попри все.
const MAX_RETRIES := 120
## Цикл «плавний», якщо найбільша зміна кута кістки на кроці 8 → 1 не більша за найбільший
## крок між сусідніми кадрами всередині циклу помножений на цей запас.
const LOOP_TOLERANCE := 1.05

const FLAT_SHADER := """
shader_type canvas_item;
// Пласка заливка частини за альфою текстури і контур по її краю (у текселях).
uniform vec4 fill : source_color = vec4(1.0);
uniform vec4 line : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float line_texels = 1.0;

float mask_at(sampler2D tex, vec2 uv) {
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return 0.0;
	}
	// textureLod: у циклі й після розгалуження неявний mip-рівень береться з хибних похідних
	// і на краю квадрата спрайта вилазить рамка
	return smoothstep(0.35, 0.65, textureLod(tex, uv, 0.0).a);
}

void fragment() {
	float m = mask_at(TEXTURE, UV);
	float around = 1.0;
	for (int i = 0; i < 16; i++) {
		float ang = float(i) * 0.392699;
		around = min(around, mask_at(TEXTURE, UV + vec2(cos(ang), sin(ang)) * line_texels * TEXTURE_PIXEL_SIZE));
	}
	vec3 rgb = mix(line.rgb, fill.rgb, around);
	COLOR = vec4(rgb, m);
}
"""

var _out := "art/source/characters/heavy/pose-refs"
var _parts_dir := ""
var _rig: HeavyRig
var _vp: SubViewport
var _stage: Node2D
var _shader: Shader
var _hi := {}              # ім'я текстури → [Texture2D hi, множник hi/ігрова]
var _poses: Array = []     # по кадру: Dictionary ім'я → Transform2D спрайта у px ігрових текстур
var _scale := 1.0
var _origin := Vector2.ZERO
var _jobs: Array = []      # [кадр, "parts"/"art"]
var _wait := 0
var _sheet: Image
var _angles: Array = []    # по кадру: Dictionary кістка → кут цільової пози, рад (для перевірки циклу)
var _last_data := PackedByteArray()  # попередній знімок в'юпорта: кожна задача мусить дати новий кадр
var _retries := 0
var _hashes := {}          # шлях файлу → md5 знімка


func _initialize() -> void:
	_parse_args()
	_shader = Shader.new()
	_shader.code = FLAT_SHADER
	_rig = HeavyRig.new()
	_rig.visible = false
	root.add_child(_rig)
	_load_hi_parts()
	for i in 8:
		_poses.append(_pose_xforms(PHASE_START + i / 8.0))
	_fit()

	_vp = SubViewport.new()
	_vp.size = CANVAS * SS
	_vp.transparent_bg = false
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	var bg := ColorRect.new()
	bg.color = BG
	bg.size = Vector2(CANVAS * SS)
	_vp.add_child(bg)
	var floor_line := ColorRect.new()
	floor_line.color = FLOOR_COLOR
	floor_line.position = Vector2(0.0, (FLOOR_Y - FLOOR_PX / 2.0) * SS)
	floor_line.size = Vector2(CANVAS.x * SS, FLOOR_PX * SS)
	_vp.add_child(floor_line)
	_stage = Node2D.new()
	_stage.scale = Vector2.ONE * SS
	_vp.add_child(_stage)

	_sheet = Image.create_empty(int(CANVAS.x * SHEET_SCALE) * SHEET_COLS,
			int(CANVAS.y * SHEET_SCALE) * ceili(8.0 / SHEET_COLS), false, Image.FORMAT_RGBA8)
	DirAccess.make_dir_recursive_absolute(_out)
	for i in 8:
		_jobs.append([i, "parts"])
		_jobs.append([i, "art"])
	_build(_jobs[0])
	_wait = 3


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1]
				i += 1
			"--parts":
				_parts_dir = args[i + 1]
				i += 1
		i += 1


## Частини в повній роздільності: та сама обрізка, що й ігрові, лише без зменшення.
func _load_hi_parts() -> void:
	if _parts_dir == "":
		return
	for n: String in _rig._sprites:
		var lo: Texture2D = _rig._sprites[n].texture
		var tex_name := lo.resource_path.get_file()
		var img := Image.load_from_file(_parts_dir.path_join(tex_name))
		if img == null:
			printerr("Немає частини %s у %s — беру ігрову" % [tex_name, _parts_dir])
			continue
		img.generate_mipmaps()
		_hi[n] = [ImageTexture.create_from_image(img), Vector2(img.get_size()) / lo.get_size()]


## Поза бігу на частці циклу u: трансформи спрайтів у просторі тіла рига (px ігрових текстур, 0 — підлога).
func _pose_xforms(u: float) -> Dictionary:
	_rig.pose_run(u)
	_angles.append(_rig._pose.duplicate())
	var d := {}
	for n: String in _rig._sprites:
		d[n] = (_rig._sprites[n] as Sprite2D).transform
	return d


## Спільний масштаб і зсув для всіх кадрів: найвища фігура — FIG_H, ноги на FLOOR_Y,
## таз (початок координат рига по x) на одній вертикалі, загальний обрис по центру полотна.
func _fit() -> void:
	var r := Rect2()
	var first := true
	for d: Dictionary in _poses:
		for n: String in d:
			var size: Vector2 = (_rig._sprites[n] as Sprite2D).texture.get_size()
			for c: Vector2 in [Vector2.ZERO, Vector2(size.x, 0.0), size, Vector2(0.0, size.y)]:
				var p: Vector2 = (d[n] as Transform2D) * c
				if first:
					r = Rect2(p, Vector2.ZERO)
					first = false
				else:
					r = r.expand(p)
	_scale = FIG_H / -r.position.y
	_scale = minf(_scale, (CANVAS.x - 60.0) / r.size.x)
	_origin = Vector2(CANVAS.x / 2.0 - (r.position.x + r.size.x / 2.0) * _scale, FLOOR_Y)
	print("обрис усіх кадрів: %s px текстур, масштаб ×%.2f" % [r, _scale])


func _build(job: Array) -> void:
	for c in _stage.get_children():
		c.free()
	var pose: Dictionary = _poses[job[0]]
	var parts: bool = job[1] == "parts"
	for n: String in REF_LAYERS:
		var lo: Sprite2D = _rig._sprites[n]
		var spr := Sprite2D.new()
		spr.centered = false
		spr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		var xf := Transform2D(0.0, Vector2.ONE * _scale, 0.0, _origin) * (pose[n] as Transform2D)
		var tex: Texture2D = lo.texture
		if _hi.has(n):
			tex = _hi[n][0]
			var k: Vector2 = _hi[n][1]
			xf = xf * Transform2D(0.0, Vector2.ONE / k, 0.0, Vector2.ZERO)
		spr.texture = tex
		spr.transform = xf
		if parts:
			var mat := ShaderMaterial.new()
			mat.shader = _shader
			var key := n.trim_suffix("_near").trim_suffix("_far")
			var far := n.ends_with("_far")
			mat.set_shader_parameter(&"fill", PARTS_COLORS[key][1 if far else 0])
			# Скільки px полотна в текселі цієї текстури — щоб контур був однаковий для всіх частин
			mat.set_shader_parameter(&"line_texels", LINE_PX / xf.get_scale().x)
			spr.material = mat
		_stage.add_child(spr)


func _process(_delta: float) -> bool:
	if _wait > 0:
		_wait -= 1
		return false
	var img := _vp.get_texture().get_image()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	# Захист від застиглого рендеру: якщо вікно на кілька кадрів перестало малюватися (macOS
	# призупиняє невидимі/неактивні вікна), get_image() повертає старий кадр і він тихо записується
	# під іменем наступного (так кадри 7 і 8 колись вийшли однаковими). Сусідні задачі завжди
	# різні (parts/art чергуються), тож однаковий знімок означає «ще не перемалювалося» — чекаємо.
	var data := img.get_data()
	if data == _last_data:
		_retries += 1
		if _retries > MAX_RETRIES:
			printerr("УВАГА: в'юпорт не оновився за %d кадрів, %s може бути хибним" % [MAX_RETRIES, str(_jobs[0])])
		else:
			return false
	_retries = 0
	_last_data = data
	var job: Array = _jobs.pop_front()
	img.resize(CANVAS.x, CANVAS.y, Image.INTERPOLATE_LANCZOS)
	var path := _out.path_join("pose_%02d_%s.png" % [job[0] + 1, job[1]])
	img.save_png(path)
	_hashes[path] = _md5(img.get_data())
	print(path)
	if job[1] == "parts":
		var small := img.duplicate() as Image
		small.resize(int(CANVAS.x * SHEET_SCALE), int(CANVAS.y * SHEET_SCALE), Image.INTERPOLATE_LANCZOS)
		var col: int = job[0] % SHEET_COLS
		var row: int = job[0] / SHEET_COLS
		_sheet.blit_rect(small, Rect2i(Vector2i.ZERO, small.get_size()),
				Vector2i(col * small.get_width(), row * small.get_height()))
	if _jobs.is_empty():
		var sheet_path := _out.path_join("pose_sheet_parts.png")
		_sheet.save_png(sheet_path)
		print(sheet_path)
		_verify()
		return true
	_build(_jobs[0])
	_wait = 2
	return false


func _md5(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(data)
	return ctx.finish().hex_encode()


## Найбільша зміна кута кістки між двома позами, °.
func _pose_step(a: Dictionary, b: Dictionary) -> float:
	var m := 0.0
	for n: String in a:
		m = maxf(m, absf(rad_to_deg(angle_difference(float(a[n]), float(b[n])))))
	return m


## Перевірка результату: усі 16 знімків попарно різні (інакше — застиглий рендер чи плато пози),
## і крок 8 → 1 не різкіший за кроки всередині циклу (цикл замикається плавно).
func _verify() -> void:
	var by_hash := {}
	var ok := true
	for path: String in _hashes:
		var h: String = _hashes[path]
		if by_hash.has(h):
			printerr("УВАГА: %s і %s попіксельно однакові" % [by_hash[h], path])
			ok = false
		else:
			by_hash[h] = path
	var steps: Array[float] = []
	for i in 8:
		steps.append(_pose_step(_angles[i], _angles[(i + 1) % 8]))
	var inner := 0.0
	for i in 7:
		inner = maxf(inner, steps[i])
	for i in 8:
		if steps[i] < 0.5:
			printerr("УВАГА: пози кадрів %d і %d майже однакові (%.2f°)" % [i + 1, (i + 1) % 8 + 1, steps[i]])
			ok = false
	print("крок пози між кадрами, ° (найбільша зміна кута кістки): %s" % [steps.map(func(v: float) -> String: return "%.1f" % v)])
	if steps[7] > inner * LOOP_TOLERANCE:
		printerr("УВАГА: стик 8 → 1 різкіший (%.1f°) за кроки всередині циклу (до %.1f°)" % [steps[7], inner])
		ok = false
	if ok:
		print("перевірка: усі %d знімків різні, цикл 8 → 1 замикається плавно" % _hashes.size())
