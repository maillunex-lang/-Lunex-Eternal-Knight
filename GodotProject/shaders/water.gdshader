shader_type canvas_item;
// Магическая вода: течение, блики, искры.
uniform vec4 deep : source_color = vec4(0.05, 0.25, 0.55, 0.85);
uniform vec4 shallow : source_color = vec4(0.35, 0.75, 1.0, 0.85);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
		mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	float n = noise(UV * 14.0 + vec2(TIME * 0.25, TIME * 0.12));
	float n2 = noise(UV * 30.0 - vec2(TIME * 0.4, 0.0));
	vec4 col = mix(deep, shallow, n * 0.7 + n2 * 0.3);
	col.rgb += vec3(1.0, 0.95, 0.8) * smoothstep(0.88, 1.0, n2) * 0.6;
	float edge = smoothstep(0.0, 0.18, UV.x) * smoothstep(1.0, 0.82, UV.x)
		* smoothstep(0.0, 0.25, UV.y) * smoothstep(1.0, 0.75, UV.y);
	col.a *= edge;
	COLOR = col;
}
