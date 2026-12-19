// Seasonal grass colour (moved from terrain.gdshader for V-014's bank strips, unchanged). Include after
// `global uniform float season;`.
vec3 grass_season(vec3 c) {
	float s = mod(season, 4.0);
	float wk = max(smoothstep(2.6, 3.05, s), 1.0 - smoothstep(0.05, 0.35, s));     // winter
	float au = smoothstep(1.95, 2.35, s) * (1.0 - smoothstep(2.6, 3.05, s));        // autumn
	float dr = smoothstep(1.3, 1.6, s) * (1.0 - smoothstep(1.95, 2.3, s));          // late summer
	float sp = smoothstep(0.2, 0.45, s) * (1.0 - smoothstep(0.75, 1.0, s));         // spring
	float l = dot(c, vec3(0.30, 0.59, 0.11));
	c = mix(c, vec3(l) * vec3(1.08, 1.0, 0.72), 0.42 * wk + 0.22 * au) * (1.0 - 0.12 * wk);
	c = mix(c, c * vec3(1.06, 1.0, 0.86), dr);
	return c * mix(vec3(1.0), vec3(1.0, 1.07, 0.9), sp);
}
