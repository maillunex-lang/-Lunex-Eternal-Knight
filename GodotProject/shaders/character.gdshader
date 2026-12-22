shader_type canvas_item;
// Персонаж: вспышка урона, золотая обводка цели, заморозка, свечение каста, растворение.
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform float cast_glow : hint_range(0.0, 1.0) = 0.0;
uniform float frozen : hint_range(0.0, 1.0) = 0.0;
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
uniform vec4 glow_color : source_color = vec4(1.0, 0.85, 0.4, 1.0);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void fragment() {
	vec4 col = texture(TEXTURE, UV);
	if (dissolve > 0.0) {
		float n = hash(floor(UV * 160.0));
		if (n < dissolve) discard;
		col.rgb += glow_color.rgb * smoothstep(0.12, 0.0, abs(n - dissolve)) * 1.5;
	}
	col.rgb = mix(col.rgb, vec3(0.65, 0.85, 1.0), frozen * 0.55);
	col.rgb += glow_color.rgb * cast_glow * (0.35 + 0.2 * sin(TIME * 9.0));
	col.rgb = mix(col.rgb, vec3(1.0), hit_flash);
	COLOR = col;
}
