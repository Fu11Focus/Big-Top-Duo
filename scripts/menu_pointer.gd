class_name MenuPointer
extends RefCounted
## Миша в меню (додаток до геймпада й клавіатури): перекладає події миші над списком пунктів в індекси.
## View (MainMenuView, RoomMenuView, RoleSelectView) лише питає, над яким пунктом подія, і передає індекс логіці
## меню (pointer_hover / pointer_click). Реагуємо лише на справжні події — рух і клік: нерухомий курсор над пунктом
## не перебиває курсор меню, яким керують із геймпада.

enum Kind { NONE, MOVE, CLICK }


## Що за подія миші: рух (наведення), клік лівою кнопкою чи щось стороннє.
static func kind(event: InputEvent) -> Kind:
	if event is InputEventMouseMotion:
		return Kind.MOVE
	var button := event as InputEventMouseButton
	if button != null and button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
		return Kind.CLICK
	return Kind.NONE


## Індекс видимого пункту під точкою point (координати полотна) або −1. Зона влучання — прямокутник вузла пункту:
## квиток у фокусі зсувається й нахиляється лише в малюванні, тож рядок під мишею не «тікає». clip — прямокутник,
## поза яким пунктів не видно (вікно прокрутки списку); без площі — не обрізати.
static func index_at(items: Array[Control], point: Vector2, clip: Rect2 = Rect2()) -> int:
	if clip.has_area() and not clip.has_point(point):
		return -1
	for i in items.size():
		if items[i].is_visible_in_tree() and items[i].get_global_rect().has_point(point):
			return i
	return -1


## Чи показувати курсор миші: у меню — завжди; під час гри — поки миша рухалась не давніше ніж hide_after секунд тому.
static func cursor_visible(in_menu: bool, idle_seconds: float, hide_after: float) -> bool:
	return in_menu or idle_seconds < hide_after
