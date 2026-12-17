shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
// Scanning light arch across the holo corridor where the generated world begins ahead
// (reveal_fx.gd builds the arch-shaped mesh: vertical legs up to `spring`, then an elliptical top).
// A glowing rim runs up both legs and over the top with pulses travelling along it; inside, the
// ground line is bright, scan lines rise, a sweep band climbs and a faint grid fades upwards.
// Additive, so it only ever adds light.

uniform vec4 tint : source_color = vec4(0.35, 0.9, 1.0, 1.0);
uniform float strength = 1.0;
uniform vec2 size = vec2(28.0, 12.0);   // arch width and height in metres (set every frame)
uniform float spring = 0.45;           // springing height as a fraction of the height

float arch_top(float u) {
	float x = u - 0.5;
	return spring + (1.0 - spring) * sqrt(max(0.0, 1.0 - 4.0 * x * x));
}

void fragment() {
	vec2 uv = vec2(UV.x, 1.0 - UV.y);   // v = 0 at the ground, 1 at the crown
	float top = arch_top(uv.x);
	// Distance to the arch outline in metres: the legs sideways, the curved top roughly square to it.
	float d_side = min(uv.x, 1.0 - uv.x) * size.x;
	float slope = abs(arch_top(uv.x + 0.002) - arch_top(uv.x - 0.002)) / 0.004 * size.y / size.x;
	float d_top = (top - uv.y) * size.y / sqrt(1.0 + slope * slope);
	float d_edge = uv.y < spring ? min(d_side, d_top) : d_top;
	// Path length along the outline (0 at the left foot) for pulses running round the arch.
	float along = uv.y < spring && d_side < d_top ? (uv.x < 0.5 ? uv.y * size.y : -uv.y * size.y)
			: (uv.x - 0.5) * size.x;
	float rim = exp(-d_edge * 1.6) * 1.7 + exp(-d_edge * 0.35) * 0.16;
	float pulse = pow(max(sin(abs(along) * 0.45 - TIME * 4.0), 0.0), 12.0) * exp(-d_edge * 1.4) * 0.9;
	float inner = smoothstep(0.0, 1.5, d_edge);   // the interior effects stop just inside the rim
	float ground = exp(-uv.y * 10.0);
	float body = exp(-uv.y * 3.0) * 0.05;
	float lines = pow(max(sin(uv.y * 90.0 - TIME * 7.0), 0.0), 16.0) * exp(-uv.y * 2.2) * 0.40;
	float sweep_y = fract(TIME * 0.45);
	float sweep = (1.0 - smoothstep(0.0, 0.03, abs(uv.y - sweep_y))) * (1.0 - sweep_y) * 0.5;
	vec2 gf = abs(fract(vec2(uv.x * 36.0, uv.y * 12.0)) - 0.5);
	float grid = step(0.47, max(gf.x, gf.y)) * exp(-uv.y * 3.0) * 0.10;
	float feet = smoothstep(0.0, 0.06, uv.x) * smoothstep(0.0, 0.06, 1.0 - uv.x);
	float flick = 0.88 + 0.12 * sin(TIME * 13.0 + uv.x * 40.0);
	float fill = (ground * 0.85 * feet + body + lines + sweep + grid) * inner;
	ALBEDO = tint.rgb * (fill + rim + pulse) * flick * strength;
}
