// Shared HD-2D Winter Snow helpers (season 0=Spring, 1=Summer, 2=Autumn, 3=Winter).
// Include in any spatial shader that declares `global uniform float season;` (and reveal.gdshaderinc if using world_origin).

float winter_snow_factor(float sea) {
	float s = mod(sea + 4.0, 4.0);
	// Smooth ramp into December snow (2.88 -> 3.12), full snow across winter, melt late Feb (3.82 -> 3.98).
	return smoothstep(2.88, 3.12, s) * (1.0 - smoothstep(3.82, 3.98, s));
}

float ws_hash2(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Smooth world-space drift noise for organic snow edges.
float ws_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(ws_hash2(mod(i, 4096.0)), ws_hash2(mod(i + vec2(1.0, 0.0), 4096.0)), f.x),
		mix(ws_hash2(mod(i + vec2(0.0, 1.0), 4096.0)), ws_hash2(mod(i + vec2(1.0, 1.0), 4096.0)), f.x),
		f.y
	);
}

// Crisp HD-2D snow albedo (pixel-snapped 24 ppm cool-white drift with subtle sparkle).
vec3 ws_snow_color(vec3 wp, float up_n) {
	vec2 cell = floor(wp.xz * 12.0);
	float drift = ws_noise(wp.xz * 0.35 + vec2(wp.y * 0.17, -wp.y * 0.11));
	float grain = ws_hash2(mod(cell, 4096.0));
	// Linear-space crisp winter snow: soft cool-blue tint in shallow shadow, bright snow-white on sunlit tops.
	vec3 c_cool = vec3(0.68, 0.76, 0.88);
	vec3 c_bright = vec3(0.90, 0.94, 0.99);
	float t = clamp(0.45 + 0.35 * up_n + (drift - 0.5) * 0.32 + (grain - 0.5) * 0.10, 0.0, 1.0);
	// Quantize gently into 4 pixel-art tones
	t = floor(t * 4.0 + 0.5) / 4.0;
	return mix(c_cool, c_bright, t);
}

// Computes snow coverage [0..1] on upward-facing surfaces with organic drifted edges.
float ws_top_mask(vec3 wp, float up_n, float min_up, float full_up, float sea) {
	float wk = winter_snow_factor(sea);
	if (wk <= 0.001) {
		return 0.0;
	}
	float d = ws_noise(wp.xz * 0.55 + vec2(wp.y * 0.4, 3.1));
	float bias = (d - 0.5) * 0.18;
	return wk * smoothstep(min_up + bias, full_up + bias, up_n);
}
