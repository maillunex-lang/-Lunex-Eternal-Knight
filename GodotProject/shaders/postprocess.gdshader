shader_type canvas_item;
// Кинематографичная виньетка и тёплый грейдинг поверх сцены (CanvasLayer ColorRect).
uniform float vignette : hint_range(0.0, 1.0) = 0.42;
uniform vec4 tint : source_color = vec4(1.0, 0.96, 0.88, 1.0);

void fragment() {
	vec2 d = UV - vec2(0.5);
	float v = smoothstep(0.95, 0.35, length(d) * 1.35);
	COLOR = vec4(tint.rgb * 0.08, (1.0 - v) * vignette);
}
