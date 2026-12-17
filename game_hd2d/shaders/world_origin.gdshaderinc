// Patterns that stay put when a journey moves the scene (scripts/journey.gd, 9 Dec 2026).
//
// A journey (the Coast to Coast ...) is ridden as a chain of sections; at each section's cut the WHOLE scene is moved
// by whole 512 m terrain tiles so the section being ridden stays at the origin (float precision), and the global
// `world_origin` (metres; .x = world X, .y = world Z) grows by the same amount. So (world position + world_origin)
// is where a point really is, the same before and after the move. Anything painted, displaced or chosen from WORLD
// position (hashes, noise, world-projected textures, wind phases) goes through these helpers, or it jumps at the cut.
// On every ordinary route world_origin is 0 and the helpers give the old values (hash inputs excepted: wo_cell /
// wo_texel wrap, so those random draws differ from before, alike in look).
//
// world_origin can reach ~200 km: added straight to a position, float32 would keep only ~1 cm of it, so the helpers
// keep the large part apart (a texture repeats; a lattice index is a whole number, exact in float32 below 2^24).
#ifndef WORLD_ORIGIN_INC
#define WORLD_ORIGIN_INC

global uniform vec2 world_origin;

// World x/z p (metres) as a pattern coordinate in units of `scale` metres: p / scale + the origin's fraction.
// For a REPEATING texture: texture(t, wo_uv(p, s)) shows the same as texture(t, (p + origin) / s).
vec2 wo_uv(vec2 p, float scale) {
	return p / scale + fract(world_origin / scale);
}

// The same with a frequency (cycles per metre) instead of a size: p * f + the origin's fraction.
// texture(noise_tex, p * 0.045 + c) -> texture(noise_tex, wo_f(p, 0.045) + c).
vec2 wo_f(vec2 p, float f) {
	return p * f + fract(world_origin * f);
}

// The whole-cell part that goes with wo_uv / wo_f: a lattice index = floor(wo_uv(p, s)) + wo_k(s)
// (or floor(wo_f(p, f)) + wo_kf(f)). Needed by procedural lattice noise, whose cells are NOT a repeating texture.
vec2 wo_k(float scale) {
	return floor(world_origin / scale);
}
vec2 wo_kf(float f) {
	return floor(world_origin * f);
}

// A cell index of `scale`-metre cells, safe to hash: the true (journey-wide) index wrapped to 0..4095.
vec2 wo_cell(vec2 p, float scale) {
	return mod(floor(wo_uv(p, scale)) + wo_k(scale), 4096.0);
}

// A texel index on a grid of ppm texels per metre (pixel.gdshaderinc's grid), safe to hash, wrapped to 0..4095.
// Exact: origin x ppm is a whole number (the origin moves in whole 512 m, ppm x 512 is whole).
vec2 wo_texel(vec2 p, float ppm) {
	return mod(floor(p * ppm) + floor(world_origin * ppm + 0.5), 4096.0);
}

// 3D versions for noise over world xyz (y is never moved).
vec3 wo_uv3(vec3 p, float scale) {
	vec2 f = fract(world_origin / scale);
	return p / scale + vec3(f.x, 0.0, f.y);
}
vec3 wo_f3(vec3 p, float f) {
	vec2 o = fract(world_origin * f);
	return p * f + vec3(o.x, 0.0, o.y);
}
vec3 wo_k3(float scale) {
	vec2 k = floor(world_origin / scale);
	return vec3(k.x, 0.0, k.y);
}
vec3 wo_kf3(float f) {
	vec2 k = floor(world_origin * f);
	return vec3(k.x, 0.0, k.y);
}

// A phase for sin / cos waves along world x/z: dot(p, k) + the origin's share, wrapped to one turn.
// sin(t + dot(p.xz, k)) -> sin(t + wo_phase(p.xz, k)).
float wo_phase(vec2 p, vec2 k) {
	return dot(p, k) + mod(dot(world_origin, k), 6.28318531);
}

#endif
