shader_type spatial;
render_mode cull_back, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// HD-2D wall gateways (scripts/hd_walls.gd; owner, 29 Nov 2026: 360 GIF of a wooden five-bar gate hung between two
// square stone pillars of the wall's stone, "Add these occasionally"). Fork-only file. Pixel art at 32 texels per
// metre from tools/make_wall_pixel_art.py (gate_pillar_<family>.png, gate_wood.png), read texel by texel.
//   mode 0  a stone pillar (the builder's "gatepost", unit box 0.45 x 1.35 x 0.45 m): UV2.x 0 body, 1 cap stone.
//           The mesh reaches above the box: body 44 texels, cap 7 (top 1.6 m over the base). Atlas rows counted up
//           from the bottom: 0..43 four body faces (cells 18 wide), 46..52 cap sides, 54..70 the cap top (17 x 17).
//   mode 1  the five-bar gate (the builder's "field_gate": x along from the hinge 0..1 = its length, y up 0..1 =
//           1.12 m, z across in metres): UV2 = the piece's centre (unit frame), CUSTOM0 = (along direction in the unit
//           frame, the piece's thickness in unit units across it, kind 0 timber / 1 iron strap). Instance colour
//           grey = a galvanised gate (the builder makes 30% grey).
//   mode 2  a rubble block of a collapsed wall section (unit box, hd_walls.gd): pillar-stone texels from an offset
//           in the instance colour (r, g), a dark rim, lit top.

uniform int mode = 0;
uniform sampler2D pillar_tex : source_color, filter_nearest, repeat_disable;
uniform sampler2D wood_tex : source_color, filter_nearest, repeat_enable;
uniform float ppm = 32.0;
uniform float body_frac = 1.0233;    // 44 / 43 (the pillar stands taller than the builder's 1.35 m box)
uniform float shade_tint = 0.3;

varying vec3 v_world;
varying vec3 v_wn;
varying vec3 v_ln;
varying vec3 v_loc;
varying vec3 v_box;
varying vec3 v_sc;
varying flat vec4 v_inst;
varying flat vec4 v_c0;
varying flat vec2 v_c2;
varying flat float v_part;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_ln = NORMAL;
	v_sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_box = VERTEX;
	v_loc = VERTEX * v_sc;
	v_inst = COLOR;
	v_c0 = CUSTOM0;
	v_c2 = UV2;
	v_part = UV2.x;
	if (reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

vec4 atlas(int x, int row) {
	return texelFetch(pillar_tex, ivec2(x, 71 - row), 0);
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 an = abs(v_ln);
	vec3 col = vec3(0.1);
	if (mode == 0) {
		bool cap = v_part > 0.5;
		float w = cap ? 17.0 : 15.0;
		float hm = v_sc.y;
		if (an.y > max(an.x, an.z)) {
			if (v_ln.y > 0.0 && cap) {
				// (a pillar widened along its wall repeats the cap slab, 17 texels + a joint)
				int ni = max(int(round(v_sc.x * 1.1334 * ppm)), 1);
				int nj = max(int(round(v_sc.z * 1.1334 * ppm)), 1);
				int i = clamp(int(floor((v_box.x / 1.1334 + 0.5) * float(ni))), 0, ni - 1);
				int j = clamp(int(floor((v_box.z / 1.1334 + 0.5) * float(nj))), 0, nj - 1);
				i = ni <= 18 ? i * 17 / ni : i % 18;
				j = nj <= 18 ? j * 17 / nj : j % 18;
				col = (i > 16 || j > 16) ? atlas(0, 0).rgb : atlas(i, 54 + j).rgb;
			} else {
				col = atlas(0, 0).rgb * 0.5;
			}
		} else {
			int cell = 0;
			float h = v_box.x;
			if (an.z > an.x) {
				cell = v_ln.z < 0.0 ? 0 : 2;
				h = v_ln.z < 0.0 ? v_box.x : -v_box.x;
			} else {
				cell = v_ln.x < 0.0 ? 1 : 3;
				h = v_ln.x < 0.0 ? -v_box.z : v_box.z;
			}
			float half_w = cap ? 0.5667 : 0.5;
			// texel columns across this face; a face wider than one pillar stone repeats it with a joint between
			float fw = (an.z > an.x ? v_sc.x : v_sc.z) * half_w * 2.0;
			int n = max(int(round(fw * ppm)), 1);
			int tx = clamp(int(floor((h / half_w * 0.5 + 0.5) * float(n))), 0, n - 1);
			tx = float(n) <= w + 1.0 ? min(tx * int(w) / n, int(w) - 1) : tx % (int(w) + 1);
			int row;
			if (cap) {
				row = 46 + clamp(int(floor((v_box.y - body_frac) * hm * ppm)), 0, 6);
			} else {
				row = clamp(int(floor(v_box.y * hm * ppm)), 0, 43);
			}
			col = atlas(cell * 18 + tx, row).rgb;
		}
	} else if (mode == 2) {
		// a rubble block (unit box): the inside of a big pillar stone, texel by texel, from an offset of its own
		// (instance colour r, g); a darker rim of one texel round each face, lit tops, dark undersides
		vec2 q;
		vec2 fs;
		if (an.y > max(an.x, an.z)) {
			q = vec2(v_box.x + 0.5, v_box.z + 0.5) * v_sc.xz;
			fs = v_sc.xz;
		} else if (an.z > an.x) {
			q = vec2(v_box.x + 0.5, v_box.y) * v_sc.xy;
			fs = v_sc.xy;
		} else {
			q = vec2(v_box.z + 0.5, v_box.y) * v_sc.zy;
			fs = v_sc.zy;
		}
		ivec2 t = max(ivec2(floor(q * ppm)), ivec2(0));
		ivec2 nt = max(ivec2(round(fs * ppm)), ivec2(1));
		int ox = int(floor(v_inst.r * 64.0));
		int oy = int(floor(v_inst.g * 64.0));
		int tx = 1 + (t.x + ox) % 13;
		int ty = 1 + (t.y + oy) % 6;
		col = atlas(tx, ty).rgb;
		bool rim = t.x <= 0 || t.y <= 0 || t.x >= nt.x - 1 || t.y >= nt.y - 1;
		if (an.y > max(an.x, an.z)) {
			col = v_ln.y > 0.0 ? col * 1.12 : col * 0.4;
		}
		if (rim) {
			col *= (v_ln.y > 0.5 && t.y >= nt.y - 1) ? 1.15 : 0.62;
		}
	} else {
		vec2 dir = normalize(v_c0.xy * v_sc.xy + vec2(1e-6));
		vec2 nrm = vec2(-dir.y, dir.x);
		vec2 nu = vec2(-v_c0.y, v_c0.x);
		float thick = max(v_c0.z * length(normalize(nu + vec2(1e-6)) * v_sc.xy), 0.01);
		vec2 rel = v_loc.xy - v_c2 * v_sc.xy;
		float along = dot(v_loc.xy, dir);
		float across = dot(rel, nrm);
		float af = clamp(0.5 - across / thick, 0.0, 0.999);
		bool iron = v_c0.w > 0.5;
		if (an.z > 0.5) {
			int r = iron ? (af < 0.34 ? 7 : 6) : int(floor(af * 6.0));
			col = texelFetch(wood_tex, ivec2(int(floor(along * ppm)) & 63, r), 0).rgb;
		} else {
			// the pieces' edges: lit tops, dark undersides
			int r = iron ? 7 : (v_ln.y > 0.3 ? 0 : (v_ln.y < -0.3 ? 5 : 4));
			col = texelFetch(wood_tex, ivec2(int(floor(along * ppm)) & 63, r), 0).rgb;
		}
		float mx = max(v_inst.r, max(v_inst.g, v_inst.b));
		float sat = (mx - min(v_inst.r, min(v_inst.g, v_inst.b))) / max(mx, 1e-3);
		if (!iron && sat < 0.1) {
			float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
			col = vec3(l) * vec3(1.55, 1.62, 1.68);     // a galvanised gate: the same grain in cool grey
		}
	}
	float gt_wk = winter_snow_factor(season);
	if (gt_wk > 0.001) {
		vec3 gt_wn = normalize(v_wn);
		float gt_sn = ws_top_mask(v_world, gt_wn.y, 0.48, 0.75, season) * 0.92;
		if (gt_sn > 0.001) {
			col = mix(col, ws_snow_color(v_world, max(gt_wn.y, 0.6)), gt_sn);
		}
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(v_wn), 0.0)).xyz);
	LIGHT_VERTEX = VERTEX + px_shadow_lift(NORMAL, VERTEX);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}

// As hd_drystone.gdshader's light(): Lambert, the sun's shadow in flat steps, the cool shade tint.
const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);
const float SHADE_TINT_SAT = 0.4;

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float att = LIGHT_IS_DIRECTIONAL ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		float sat = (mx - min(ALBEDO.r, min(ALBEDO.g, ALBEDO.b))) / max(mx, 1e-3);
		float neutral = 1.0 - smoothstep(0.25, 0.45, sat);
		DIFFUSE_LIGHT += SHADE_TINT * shade_tint * sun * shade * mix(SHADE_TINT_SAT, 1.0, neutral) * smoothstep(0.06, 0.25, mx);
	}
}
