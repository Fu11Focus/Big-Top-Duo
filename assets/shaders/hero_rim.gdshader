// Контурне світло героя для CanvasGroup (art-direction: «герої — найяскравіші, з легким контурним
// світлом»). CanvasGroup спершу малює всі частини рига в один буфер, тож обвідка йде по зовнішньому
// силуету, а не по кожній частині окремо. Колір і товщину задає HeavyRig.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
// Колір обвідки; альфа — наскільки вона густа
uniform vec4 rim_color : source_color = vec4(1.0, 0.83, 0.43, 0.7);
// Товщина обвідки в пікселях екрана
uniform float rim_width = 1.4;

void fragment() {
	vec4 c = textureLod(screen_texture, SCREEN_UV, 0.0);
	if (c.a > 0.0001) {
		c.rgb /= c.a; // буфер групи з premultiplied alpha
	}
	// Найбільша непрозорість навколо: де поруч силует, а тут ні — там обвідка
	float around = 0.0;
	for (int i = 0; i < 8; i++) {
		float ang = float(i) * 0.785398;
		vec2 off = vec2(cos(ang), sin(ang)) * rim_width * SCREEN_PIXEL_SIZE;
		around = max(around, textureLod(screen_texture, SCREEN_UV + off, 0.0).a);
	}
	float rim = clamp(around - c.a, 0.0, 1.0) * rim_color.a;
	float a = c.a + rim * (1.0 - c.a);
	vec3 rgb = a > 0.0001 ? (c.rgb * c.a + rim_color.rgb * rim * (1.0 - c.a)) / a : vec3(0.0);
	COLOR *= vec4(rgb, a);
}
