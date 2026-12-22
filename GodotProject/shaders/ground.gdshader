shader_type canvas_item;
// Живая земля: лёгкое дыхание света, золотые блики, туманные края чанка.
uniform vec4 tint : source_color = vec4(1.0);
uniform float glow_strength : hint_range(0.0, 1.0) = 0.18;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
		mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	vec4 col = texture(TEXTURE, UV) * tint;
	float n = noise(UV * 24.0 + TIME * 0.05);
	float sparkle = smoothstep(0.92, 1.0, noise(UV * 90.0 - TIME * 0.15));
	col.rgb *= 0.94 + n * 0.12;
	col.rgb += vec3(1.0, 0.85, 0.45) * sparkle * glow_strength;
	// Без затемнения краёв тайла: текстура бесшовная, сетка швов недопустима.
	// Анти-повтор: крупная шумовая модуляция поверх тайлинга.
	col.rgb *= 0.96 + noise(UV * 3.0 + 7.3) * 0.08;
	COLOR = col;
}
