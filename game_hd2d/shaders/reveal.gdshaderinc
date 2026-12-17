// "Holo reveal" world style: realistic scenery exists only in a corridor that follows the road
// around the rider; everything else is a dark void with holographic outlines.
// Globals are declared in project.godot [shader_globals] and updated every frame by main.gd.
// (Every world shader includes this file, so it brings the journey helpers with it: world_origin.gdshaderinc.)
#include "res://shaders/world_origin.gdshaderinc"
global uniform sampler2D reveal_path : filter_nearest, repeat_disable; // 32x1 RGBA32F: xyz point, w = metres from rider along route
global uniform vec4 reveal_params;   // x: corridor half width (m), y: ahead (m), z: behind (m), w: 1 = holo style on
global uniform vec4 reveal_center;   // xyz: rider position
global uniform vec4 reveal_color : source_color;

float rv_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float rv_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(rv_hash(i), rv_hash(i + vec2(1.0, 0.0)), f.x),
		mix(rv_hash(i + vec2(0.0, 1.0)), rv_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

bool reveal_on() {
	return reveal_params.w > 0.5;
}

float reveal_reach() {
	return max(reveal_params.y, reveal_params.z) + reveal_params.x + 14.0;
}

// Signed distance (m) to the edge of the revealed corridor: negative inside, positive outside.
float reveal_sdf(vec3 wp) {
	if (!reveal_on()) {
		return -1e6;
	}
	float d0 = distance(wp.xz, reveal_center.xz);
	if (d0 > reveal_reach()) {
		return d0;
	}
	float best = 1e9;
	float best_s = 0.0;
	vec4 a = texelFetch(reveal_path, ivec2(0, 0), 0);
	for (int i = 1; i < 32; i++) {
		vec4 b = texelFetch(reveal_path, ivec2(i, 0), 0);
		vec2 ab = b.xz - a.xz;
		float t = clamp(dot(wp.xz - a.xz, ab) / max(dot(ab, ab), 1e-4), 0.0, 1.0);
		float d = distance(wp.xz, a.xz + ab * t);
		if (d < best) {
			best = d;
			best_s = mix(a.w, b.w, t);
		}
		a = b;
	}
	// Organic, slowly shifting boundary.
	float n = rv_noise(wp.xz * 0.45 + vec2(wp.y * 0.3, TIME * 0.15)) * 2.0 - 1.0;
	float lateral = best - reveal_params.x + n * 0.9;
	float along = max(best_s - reveal_params.y, -reveal_params.z - best_s) + n * 2.0;
	return max(lateral, along);
}

// Hexagonal "materialising" edge. Returns emission strength (0 deep inside).
float reveal_edge(vec3 wp, float sdf) {
	float band = 1.0 - smoothstep(0.0, 1.8, -sdf);
	if (band <= 0.0) {
		return 0.0;
	}
	vec2 p = wp.xz * 1.5 + vec2(0.0, wp.y * 1.5);
	vec2 r = vec2(1.0, 1.7320508);
	vec2 h = r * 0.5;
	vec2 g1 = mod(p, r) - h;
	vec2 g2 = mod(p - h, r) - h;
	vec2 g = dot(g1, g1) < dot(g2, g2) ? g1 : g2;
	vec2 cell = p - g;
	vec2 ag = abs(g);
	float hex_d = 0.5 - max(dot(ag, normalize(vec2(1.0, 1.7320508))), ag.x);
	float lines = 1.0 - smoothstep(0.0, 0.05, hex_d);
	float flick = step(0.62, fract(rv_hash(cell) + TIME * 0.9));
	float rim = 1.0 - smoothstep(0.0, 0.35, -sdf);
	return band * (lines * 1.4 + flick * 0.6) + rim * 2.5;
}

// --- VR "materialise" front ------------------------------------------------------------------
// Where the generated world meets the void, surfaces assemble from glowing voxels: within RV_ZONE
// metres inside the corridor edge each RV_VOX voxel arrives at its own moment (random order),
// flashing as it lands; until then only its wireframe shows. Scan lines rise through the zone.
const float RV_ZONE = 4.5;
const float RV_VOX = 0.5;

float rv_hash3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

// sdf from reveal_sdf (<= 0 inside); aa = metres per pixel here (length(fwidth(world pos))).
// Returns x = 1 where this pixel's voxel has materialised (draw the real surface), 0 where it
// hasn't (draw only the glow: callers discard, or show the holo void for the ground);
// y = emission strength.
vec2 reveal_materialise(vec3 wp, float sdf, float aa) {
	if (!reveal_on()) {
		return vec2(1.0, 0.0);
	}
	float depth = -sdf;
	float rim = 1.0 - smoothstep(0.0, 0.3, depth);
	if (depth >= RV_ZONE) {
		return vec2(1.0, 0.0);
	}
	float m = clamp(depth / RV_ZONE, 0.0, 1.0);
	vec3 q = wp / RV_VOX;
	float h = rv_hash3(floor(q));
	float arrive = m * 1.3 - 0.2 + 0.04 * sin(TIME * 3.0 + h * 40.0);
	// Voxel grid lines where the surface crosses voxel faces, at least ~1.5 px wide, fading out
	// where voxels get too small on screen to read.
	vec3 f = abs(fract(q) - 0.5);
	float face = max(f.x, max(f.y, f.z));
	float w = clamp(aa / RV_VOX * 1.5, 0.015, 0.2);
	float grid = smoothstep(0.5 - w, 0.5 - w * 0.25, face) * (1.0 - smoothstep(0.1, 0.35, aa / RV_VOX));
	// Rising scan lines.
	float scan = pow(max(sin(wp.y * 3.2 - TIME * 6.5), 0.0), 30.0);
	if (h > arrive) {
		float flick = 0.55 + 0.45 * step(0.5, fract(h * 7.3 + TIME * 1.9));
		return vec2(0.0, grid * 1.8 * flick + scan * 0.6 + rim * 2.0 + 0.03);
	}
	float flash = 1.0 - smoothstep(0.0, 0.16, arrive - h);
	float fade = 1.0 - m;
	return vec2(1.0, flash * 1.6 + grid * 0.9 * fade + scan * 0.9 * fade + rim * 2.0);
}

// Whole objects (trees, bushes, rocks, plants) build up from the ground behind a glowing line as
// the corridor reaches them, instead of popping in. gate = reveal_sdf at the object's origin;
// ly = this pixel's height in the object's own space (models are 0..1 tall). Returns x = 1 keep /
// 0 discard (not built yet), y = emission strength.
const float RV_BUILD = 6.0;
vec2 reveal_build(float gate, float ly) {
	if (!reveal_on()) {
		return vec2(1.0, 0.0);
	}
	float depth = -gate;
	if (depth >= RV_BUILD) {
		return vec2(1.0, 0.0);
	}
	float m = clamp(depth / RV_BUILD, 0.0, 1.0);
	float top = m * 1.25 - 0.08;
	if (ly > top) {
		return vec2(0.0, 0.0);
	}
	float line = 1.0 - smoothstep(0.0, 0.07, top - ly);
	float scan = pow(max(sin(ly * 60.0 - TIME * 8.0), 0.0), 20.0) * (1.0 - m);
	return vec2(1.0, line * 3.2 + scan * 0.6 + (1.0 - m) * 0.35);
}

// Collapse geometry far outside the corridor in the vertex shader (saves fragment work).
bool reveal_cull_vertex(vec3 wp) {
	return reveal_on() && distance(wp.xz, reveal_center.xz) > reveal_reach() + 25.0;
}
