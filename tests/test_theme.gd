extends SceneTree
## Тема інтерфейсу (дизайн-система «Нічна вистава»): підключена глобально, зібрана з UiTokens,
## шрифти мають українські літери, фокус геймпада помітний і читабельний.

const THEME_PATH := "res://assets/theme/duo_theme.tres"
const Builder := preload("res://tools/build_theme.gd")
## Літери, яких часто бракує в «кириличних» шрифтах, і типографіка українського тексту
## (апостроф ’, лапки, №, тире). Модифікаторного апострофа ʼ (U+02BC) у Fixel немає —
## його підставляє запасний Comfortaa (fallbacks у темі), тому тут він не перевіряється.
const UKRAINIAN := "ҐЄІЇЙЩґєіїйщЬь’«»№—"
const LABEL_VARIATIONS: Array[StringName] = [&"HudSlot", &"HudHelp", &"Toast", &"Title", &"Logo", &"Heading", &"Hint", &"Caption"]
const MIN_CONTRAST := 4.5

var failures := 0


func _init() -> void:
	# 1. Тема підключена до всього UI через налаштування проєкту
	var custom: String = ProjectSettings.get_setting("gui/theme/custom", "")
	_check(custom == THEME_PATH, "gui/theme/custom = %s" % custom)
	var theme := load(THEME_PATH) as Theme
	_check(theme != null, "тема завантажується")
	if theme == null:
		_finish()
		return

	# 2. Шрифт за замовчуванням — Comfortaa потрібної ваги
	var def := theme.default_font as FontVariation
	_check(def != null and def.base_font.resource_path == UiTokens.FONT_TEXT_PATH, "шрифт за замовчуванням — Comfortaa")
	if def != null:
		var wght := TextServerManager.get_primary_interface().name_to_tag("wght")
		_check(int(def.variation_opentype.get(wght, 0)) == UiTokens.WEIGHT_TEXT, "вага тексту %d" % UiTokens.WEIGHT_TEXT)
	_check(theme.default_font_size == UiTokens.SIZE_BODY, "кегль за замовчуванням %d" % UiTokens.SIZE_BODY)

	# 3. Варіації існують і мають правильну базу
	for v in LABEL_VARIATIONS:
		_check(theme.get_type_variation_base(v) == &"Label", "варіація %s від Label" % v)
	_check(theme.get_type_variation_base(&"HudSlotHeavy") == &"HudSlot", "HudSlotHeavy від HudSlot")
	_check(theme.get_type_variation_base(&"HudSlotLight") == &"HudSlot", "HudSlotLight від HudSlot")
	for v in [&"MenuItem", &"MenuItemHeavy", &"MenuItemLight"]:
		_check(theme.get_type_variation_base(v) == &"Button", "варіація %s від Button" % v)
	for v in [&"HudPlate", &"HudPlateHeavy", &"HudPlateLight"]:
		_check(theme.get_type_variation_base(v) == &"PanelContainer", "варіація %s від PanelContainer" % v)
	_check(_font_path(theme.get_font("font", &"Toast")) == UiTokens.FONT_DISPLAY_PATH, "тост — Fixel Display")
	_check(_font_path(theme.get_font("font", &"Title")) == UiTokens.FONT_DISPLAY_PATH, "заголовок — Fixel Display")
	_check(_font_path(theme.get_font("font", &"Logo")) == UiTokens.FONT_DISPLAY_PATH, "назва гри — Fixel Display")
	_check(theme.get_font_size("font_size", &"Logo") == UiTokens.SIZE_LOGO, "назва гри — кегль %d" % UiTokens.SIZE_LOGO)
	_check(_font_path(theme.get_font("font", &"Button")) == UiTokens.FONT_DISPLAY_PATH, "кнопки — Fixel Display")
	_check(_font_path(theme.get_font("font", &"HudSlot")) == UiTokens.FONT_TEXT_PATH, "слот HUD — Comfortaa")
	_check(theme.get_color("font_color", &"HudSlotHeavy") == UiTokens.hero_text(UiTokens.HERO_HEAVY), "слот важкого кольору героя")
	_check(theme.get_color("font_color", &"HudSlotLight") == UiTokens.hero_text(UiTokens.HERO_LIGHT), "слот легкого кольору героя")

	# 4. Українські літери в обох гарнітурах
	for path in [UiTokens.FONT_TEXT_PATH, UiTokens.FONT_DISPLAY_PATH]:
		var font := load(path) as Font
		var missing := ""
		for ch in UKRAINIAN:
			if not font.has_char(ch.unicode_at(0)):
				missing += ch
		_check(missing == "", "%s має %s %s" % [path.get_file(), UKRAINIAN, ("(бракує: " + missing + ")") if missing != "" else ""])

	# 5. Фокус геймпада помітний: є окремий стиль, і текст у фокусі читабельний
	var ring := theme.get_stylebox("focus", &"Button") as StyleBoxFlat
	_check(ring != null and ring.border_width_left >= 2 and ring.border_color == UiTokens.FOCUS_RING, "кнопка: рамка фокусу бурштином")
	for v in [&"MenuItem", &"MenuItemHeavy", &"MenuItemLight"]:
		var normal := theme.get_stylebox("normal", v) as StyleBoxFlat
		var focus := theme.get_stylebox("focus", v) as StyleBoxFlat
		var hover := theme.get_stylebox("hover", v) as StyleBoxFlat
		_check(focus != null and normal != null and focus.bg_color != normal.bg_color, "%s: фокус відрізняється від звичайного" % v)
		if focus == null or normal == null or hover == null:
			continue
		var c_focus := _contrast(theme.get_color("font_focus_color", v), focus.bg_color)
		var c_hover := _contrast(theme.get_color("font_hover_color", v), hover.bg_color)
		var c_normal := _contrast(theme.get_color("font_color", v), normal.bg_color)
		_check(c_focus >= MIN_CONTRAST and c_hover >= MIN_CONTRAST and c_normal >= MIN_CONTRAST,
			"%s: контраст тексту фокус %.1f, наведення %.1f, звичайний %.1f" % [v, c_focus, c_hover, c_normal])

	# 6. Збережена тема не розійшлася з токенами (інакше: перезібрати tools/build_theme.gd)
	_check_same(theme, Builder.build())

	_finish()


func _finish() -> void:
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _font_path(f: Font) -> String:
	if f is FontVariation:
		return (f as FontVariation).base_font.resource_path
	return f.resource_path if f != null else ""


## Порівнює кольори, константи, кеглі, шрифти й стилі двох тем.
func _check_same(saved: Theme, built: Theme) -> void:
	var diffs: Array[String] = []
	for type in built.get_type_list():
		if saved.get_type_variation_base(type) != built.get_type_variation_base(type):
			diffs.append("%s/base_type" % type)
		for n in built.get_color_list(type):
			if not saved.get_color(n, type).is_equal_approx(built.get_color(n, type)):
				diffs.append("%s/colors/%s" % [type, n])
		for n in built.get_constant_list(type):
			if saved.get_constant(n, type) != built.get_constant(n, type):
				diffs.append("%s/constants/%s" % [type, n])
		for n in built.get_font_size_list(type):
			if saved.get_font_size(n, type) != built.get_font_size(n, type):
				diffs.append("%s/font_sizes/%s" % [type, n])
		for n in built.get_font_list(type):
			if _font_path(saved.get_font(n, type)) != _font_path(built.get_font(n, type)):
				diffs.append("%s/fonts/%s" % [type, n])
		for n in built.get_stylebox_list(type):
			var a := saved.get_stylebox(n, type) as StyleBoxFlat
			var b := built.get_stylebox(n, type) as StyleBoxFlat
			if a == null or not a.bg_color.is_equal_approx(b.bg_color) or not a.border_color.is_equal_approx(b.border_color) \
					or a.border_width_left != b.border_width_left or a.shadow_size != b.shadow_size \
					or a.corner_radius_top_left != b.corner_radius_top_left or a.content_margin_left != b.content_margin_left:
				diffs.append("%s/styles/%s" % [type, n])
	_check(diffs.is_empty() and saved.default_font_size == built.default_font_size,
		"тема в файлі збігається з UiTokens %s" % (str(diffs) if not diffs.is_empty() else ""))


## Контраст за WCAG (з урахуванням прозорості тла поверх найглибшого фону).
func _contrast(fg: Color, bg: Color) -> float:
	var back := UiTokens.BG_000.lerp(Color(bg, 1.0), bg.a)
	var front := back.lerp(Color(fg, 1.0), fg.a)
	var l1 := _luminance(front)
	var l2 := _luminance(back)
	return (maxf(l1, l2) + 0.05) / (minf(l1, l2) + 0.05)


func _luminance(c: Color) -> float:
	var lin := func(v: float) -> float:
		return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok  ", msg)
	else:
		failures += 1
		print("  FAIL ", msg)
