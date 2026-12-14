extends SceneTree
## Збирає тему інтерфейсу assets/theme/duo_theme.tres із токенів UiTokens.
## Запуск: godot --headless --path . --script res://tools/build_theme.gd
## Тему не правлять руками: міняють токен у scripts/ui_tokens.gd і перезбирають.
## tests/test_theme.gd перевіряє, що збережена тема збігається з токенами.

const OUT_PATH := "res://assets/theme/duo_theme.tres"


func _init() -> void:
	var theme := build()
	DirAccess.make_dir_recursive_absolute(OUT_PATH.get_base_dir())
	var err := ResourceSaver.save(theme, OUT_PATH)
	if err != OK:
		push_error("Не вдалося зберегти тему: %s" % error_string(err))
		quit(1)
		return
	print("OK: тему збережено в %s" % OUT_PATH)
	quit(0)


## Будує тему з токенів. Статична, щоб тест міг порівняти з нею збережений файл.
static func build() -> Theme:
	var t := Theme.new()
	var text := _text_font(UiTokens.WEIGHT_TEXT)
	var text_bold := _text_font(UiTokens.WEIGHT_TEXT_BOLD)
	var display := _display_font()

	t.default_font = text
	t.default_font_size = UiTokens.SIZE_BODY

	_labels(t, text, text_bold, display)
	_buttons(t, display)
	_panels(t)
	return t


# --- Шрифти ---

static func _text_font(weight: int) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = load(UiTokens.FONT_TEXT_PATH)
	var wght := TextServerManager.get_primary_interface().name_to_tag("wght")
	f.variation_opentype = {wght: weight}
	return f


static func _display_font() -> FontVariation:
	var f := FontVariation.new()
	var base: FontFile = load(UiTokens.FONT_DISPLAY_PATH)
	f.base_font = base
	# Запасний шрифт для символів, яких немає у Fixel.
	f.fallbacks = [load(UiTokens.FONT_TEXT_PATH)]
	return f


# --- Написи ---

static func _labels(t: Theme, text: Font, text_bold: Font, display: Font) -> void:
	t.set_color("font_color", "Label", UiTokens.INK_100)
	t.set_color("font_outline_color", "Label", UiTokens.SHADOW)
	t.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0))
	t.set_constant("outline_size", "Label", 0)

	# Плашка гравця в HUD: роль і пристрій. Колір героя — у варіаціях Heavy/Light.
	_label_variation(t, "HudSlot", text_bold, UiTokens.SIZE_HUD_SLOT, UiTokens.INK_100, UiTokens.TEXT_OUTLINE)
	t.set_type_variation("HudSlotHeavy", "HudSlot")
	t.set_color("font_color", "HudSlotHeavy", UiTokens.hero_text(UiTokens.HERO_HEAVY))
	t.set_type_variation("HudSlotLight", "HudSlot")
	t.set_color("font_color", "HudSlotLight", UiTokens.hero_text(UiTokens.HERO_LIGHT))

	# Рядок допомоги внизу екрана: службовий, приглушений, але читабельний поверх тайлів.
	_label_variation(t, "HudHelp", text, UiTokens.SIZE_CAPTION, UiTokens.INK_300, UiTokens.TEXT_OUTLINE_THIN)
	# Повідомлення посеред екрана (назва кімнати, перемога).
	_label_variation(t, "Toast", display, UiTokens.SIZE_TOAST, UiTokens.INK_100, UiTokens.TEXT_OUTLINE)
	# Назва розділу-номера.
	_label_variation(t, "Title", display, UiTokens.SIZE_TITLE, UiTokens.GOLD, UiTokens.TEXT_OUTLINE)
	# Назва гри в головному меню.
	_label_variation(t, "Logo", display, UiTokens.SIZE_LOGO, UiTokens.GOLD, UiTokens.TEXT_OUTLINE)
	# Заголовок вікна меню.
	_label_variation(t, "Heading", display, UiTokens.SIZE_HEADING, UiTokens.INK_100, 0)
	# Підпис поруч із кнопкою-підказкою (ButtonPrompt): «Вибрати», «Назад».
	_label_variation(t, "Hint", text_bold, UiTokens.SIZE_HINT, UiTokens.INK_100, 0)
	# Службовий підпис (seed, «незабаром» біля недоступного пункту).
	_label_variation(t, "Caption", text, UiTokens.SIZE_CAPTION, UiTokens.INK_300, 0)


static func _label_variation(t: Theme, type: StringName, font: Font, size: int, color: Color, outline: int) -> void:
	t.set_type_variation(type, "Label")
	t.set_font("font", type, font)
	t.set_font_size("font_size", type, size)
	t.set_color("font_color", type, color)
	t.set_constant("outline_size", type, outline)


# --- Кнопки ---

static func _buttons(t: Theme, display: Font) -> void:
	# Базова кнопка: фокус — рамка й сяйво поверх будь-якого стану (геймпад першим).
	t.set_font("font", "Button", display)
	t.set_font_size("font_size", "Button", UiTokens.SIZE_HEADING)
	t.set_stylebox("normal", "Button", _box(UiTokens.BG_200, UiTokens.RADIUS_MD, UiTokens.SPACE_3, UiTokens.SPACE_2))
	t.set_stylebox("hover", "Button", _box(UiTokens.BG_300, UiTokens.RADIUS_MD, UiTokens.SPACE_3, UiTokens.SPACE_2))
	t.set_stylebox("pressed", "Button", _box(UiTokens.AMBER, UiTokens.RADIUS_MD, UiTokens.SPACE_3, UiTokens.SPACE_2))
	t.set_stylebox("hover_pressed", "Button", _box(UiTokens.AMBER, UiTokens.RADIUS_MD, UiTokens.SPACE_3, UiTokens.SPACE_2))
	t.set_stylebox("disabled", "Button", _box(Color(UiTokens.BG_200, UiTokens.INACTIVE_ALPHA), UiTokens.RADIUS_MD, UiTokens.SPACE_3, UiTokens.SPACE_2))
	t.set_stylebox("focus", "Button", _focus_ring(UiTokens.FOCUS_RING, UiTokens.GLOW_AMBER, UiTokens.RADIUS_MD))
	t.set_color("font_color", "Button", UiTokens.INK_100)
	t.set_color("font_hover_color", "Button", UiTokens.INK_100)
	t.set_color("font_focus_color", "Button", UiTokens.INK_100)
	t.set_color("font_pressed_color", "Button", UiTokens.BG_000)
	t.set_color("font_hover_pressed_color", "Button", UiTokens.BG_000)
	t.set_color("font_disabled_color", "Button", Color(UiTokens.INK_200, UiTokens.INACTIVE_ALPHA))
	t.set_color("font_outline_color", "Button", UiTokens.SHADOW)
	t.set_constant("outline_size", "Button", 0)

	# Пункт меню «Квиток». Фокус = заливка бурштином; наведення мишею виглядає так само,
	# бо меню переводить фокус під курсор, і текст завжди лишається темним на світлому.
	# Вирізи-півкола й корінець з номером StyleBoxFlat не вміє: їх домалює меню (етап 8).
	_menu_item(t, "MenuItem", UiTokens.AMBER, UiTokens.GLOW_AMBER)
	# Фокус конкретного гравця: те саме кольором його героя.
	_menu_item(t, "MenuItemHeavy", UiTokens.HERO_HEAVY, Color(UiTokens.HERO_HEAVY, UiTokens.GLOW_AMBER.a))
	_menu_item(t, "MenuItemLight", UiTokens.HERO_LIGHT, UiTokens.GLOW_TEAL)


static func _menu_item(t: Theme, type: StringName, accent: Color, glow: Color) -> void:
	t.set_type_variation(type, "Button")
	t.set_font_size("font_size", type, UiTokens.SIZE_MENU_ITEM)
	var h := UiTokens.SPACE_4
	var v := UiTokens.TICKET_PAD_V
	var lit := _box(accent, UiTokens.RADIUS_SM, h, v)
	lit.shadow_color = glow
	lit.shadow_size = UiTokens.GLOW_SIZE
	t.set_stylebox("normal", type, _box(UiTokens.BG_200, UiTokens.RADIUS_SM, h, v))
	t.set_stylebox("hover", type, lit)
	t.set_stylebox("focus", type, lit)
	t.set_stylebox("pressed", type, lit)
	t.set_stylebox("hover_pressed", type, lit)
	t.set_stylebox("disabled", type, _box(Color(UiTokens.BG_200, UiTokens.INACTIVE_ALPHA), UiTokens.RADIUS_SM, h, v))
	t.set_color("font_color", type, UiTokens.INK_200)
	t.set_color("font_hover_color", type, UiTokens.BG_000)
	t.set_color("font_focus_color", type, UiTokens.BG_000)
	t.set_color("font_pressed_color", type, UiTokens.BG_000)
	t.set_color("font_hover_pressed_color", type, UiTokens.BG_000)
	t.set_color("font_disabled_color", type, Color(UiTokens.INK_200, UiTokens.INACTIVE_ALPHA))


# --- Панелі ---

static func _panels(t: Theme) -> void:
	# Вікно меню.
	t.set_stylebox("panel", "PanelContainer", _box(UiTokens.BG_100, UiTokens.RADIUS_LG, UiTokens.SPACE_5, UiTokens.SPACE_5))
	# Плашка HUD: напівпрозоре глибоке тло з фіолетовою тінню; кромка ліворуч — колір героя.
	_hud_plate(t, "HudPlate", Color(0, 0, 0, 0))
	_hud_plate(t, "HudPlateHeavy", UiTokens.HERO_HEAVY)
	_hud_plate(t, "HudPlateLight", UiTokens.HERO_LIGHT)


static func _hud_plate(t: Theme, type: StringName, edge: Color) -> void:
	var box := _box(Color(UiTokens.BG_000, UiTokens.PLATE_ALPHA), UiTokens.RADIUS_MD, UiTokens.SPACE_3, UiTokens.SPACE_3)
	box.shadow_color = UiTokens.SHADOW
	box.shadow_size = UiTokens.GLOW_SIZE
	box.shadow_offset = Vector2(0, UiTokens.SPACE_2)
	if edge.a > 0.0:
		box.border_width_left = 4
		box.border_color = edge
	t.set_type_variation(type, "PanelContainer")
	t.set_stylebox("panel", type, box)


# --- Допоміжні ---

static func _box(color: Color, radius: int, pad_h: int, pad_v: int) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = color
	b.set_corner_radius_all(radius)
	b.content_margin_left = pad_h
	b.content_margin_right = pad_h
	b.content_margin_top = pad_v
	b.content_margin_bottom = pad_v
	b.anti_aliasing = true
	return b


## Рамка фокусу: без заливки, щоб накладатися на будь-який стан кнопки.
static func _focus_ring(color: Color, glow: Color, radius: int) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.draw_center = false
	b.set_border_width_all(UiTokens.FOCUS_RING_WIDTH)
	b.border_color = color
	b.set_corner_radius_all(radius)
	b.expand_margin_left = UiTokens.FOCUS_RING_WIDTH
	b.expand_margin_right = UiTokens.FOCUS_RING_WIDTH
	b.expand_margin_top = UiTokens.FOCUS_RING_WIDTH
	b.expand_margin_bottom = UiTokens.FOCUS_RING_WIDTH
	b.shadow_color = glow
	b.shadow_size = UiTokens.GLOW_SIZE
	return b
