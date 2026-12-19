shader_type spatial;
render_mode cull_back, diffuse_burley;
// (HD-2D: the garden walls light like the house kit, Lambert (build spec D7: Burley's view term lit their copings a
// different way from the houses beside them); every other prop kind keeps Burley. Both are written out in light()
// at the end, which replaces render_mode's diffuse model.)
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// Shared shader for opaque props: bark, distant tree crowns, rocks, dry-stone walls,
// fences, house walls and roofs. `kind` selects the procedural pattern.
//  0 plain (instance colour * base), 1 bark, 2 rock, 3 dry-stone wall, 4 house wall,
//  5 roof, 6 wood, 7 far foliage, 8 flat-roof building, 9 sign face, 10 crag (photo cliff rock)

uniform int kind = 0;
uniform vec3 base_color : source_color = vec3(1.0);
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_detail = false;
uniform float detail_scale = 2.0;
// Dry-stone walls with a real texture (assets/textures/wall_stone_*): metres per texture repeat.
uniform sampler2D detail_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_detail_normal = false;
uniform bool normal_flip_y = false;
uniform float wall_tex_size = 1.8;
uniform bool coping = false;      // garden walls: the top 12% of the mesh is a grey coping
uniform float damp = 0.55;        // how much greener/darker the bottom of the wall gets
uniform float coping_y = 0.88;    // local height where the coping (pier: the cap) starts

// ---- HD-2D front-garden walls and their piers (build spec A.7) ----
// With the house kit's pixel-art tiles loaded (models.gd _garden_px sets brick_px) the brick is the houses'
// own red-brick tile wall_0 - its three variants and five palette-shift layers - at house_ppm, so a course is
// the same 3 texels as on the house behind it. The coping / pier cap is drawn texel by texel from palette
// row 34 (stone dressings). Courses are level in world space (rows from world y, columns along the face), so
// they run on unbroken from one wall piece to the next.
uniform bool brick_px = false;
uniform bool pier = false;              // garden_pier: square brick pier, cap slab, weathered top (meshlib)
uniform float cap_top = 1.0;            // local top of the coping / cap slab's sides (pier: its weathered top starts)
uniform vec2 cop_mid = vec2(0.5075, 0.44);  // local |x|, |z| between the brick body's end / side faces and the coping's
uniform float foot_sink = 0.1;          // how far the builder sinks walls and piers into the ground
uniform float house_ppm = 32.0;
uniform sampler2DArray walls_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 walls_px_size = vec2(192.0, 96.0);
uniform sampler2D palettes : source_color, filter_nearest;

varying vec3 v_local0;
varying vec3 v_scale;
varying vec3 v_lnormal;
varying vec3 v_world0;
varying vec3 v_origin;
varying float v_gate;
varying flat vec2 v_dirx;   // garden walls: the piece's run (MODEL_MATRIX is the instance's only in vertex())
varying float v_spec;       // the material's SPECULAR, for light() (fragment -> light)
varying float v_shade;      // 1 on the garden walls' pixel-art faces: their shade is steered as the houses' (light())

// world_origin: journeys. The origin's share (metres) along a face's horizontal tangent t: taken along the piece's own
// run (dirx) or square to it when t is one of those (the same on every pixel: t comes from the view-space normal, which
// wobbles a hair from frame to frame, and times 1e5 m of origin that would shimmer), else along t itself. (Only a hair
// of wobble may snap: a face truly a little off the axis would jump at every section cut.)
float pr_wo_along(vec2 t, vec2 dirx) {
	vec2 ax = abs(dot(t, dirx)) > 0.7 ? dirx : vec2(-dirx.y, dirx.x);
	float ad = dot(t, ax);
	return dot(world_origin, abs(ad) > 0.99999 ? ax * sign(ad) : t);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// Returns (edge distance, cell id)
vec2 stones(vec2 p) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	float f1 = 9.0, f2 = 9.0, id = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = hash22(ip + g);
			vec2 r = g + o - fp;
			float d = dot(r, r);
			if (d < f1) { f2 = f1; f1 = d; id = o.x; } else if (d < f2) { f2 = d; }
		}
	}
	return vec2(sqrt(f2) - sqrt(f1), id);
}

const int GW_DEBUG = 0;   // 1 = garden-wall brick rows: shadow line magenta, -2 red, -1 green, foot blue; 2 = coping rows

// Garden-wall brick: the palette shift of texel row r. The coping's shadow: a solid shadow line in the brick's
// darkest tone (GW_LINE: a palette shift alone left the bed joints light - mortar has only one step below its
// own - and the band broke up into brick and mortar), then a row at -2 and one at -1. r_cop = the lowest row of
// the line: the row holding the coping's underside, and the one below too when less than 3/4 of a texel of it
// shows (the courses are level in world space, so the coping cuts the top row anywhere; this way 0.75-1.75
// texels of line always show, minus what the coping's overhang hides from above). The foot (the rows within
// 9 cm of the ground, r < r_foot) a step darker, like the houses' splash-back.
const float GW_LINE = -9.0;

float gw_shift(float r, float r_cop, float r_foot) {
	float b = r_cop - r;
	float sh = b <= 0.0 ? GW_LINE : (b <= 1.0 ? -2.0 : (b <= 2.0 ? -1.0 : 0.0));
	return r < r_foot ? min(sh, -1.0) : sh;
}

// One row's read of brick finish `fin` (variant, shift), or the solid shadow line (that finish's t0).
vec3 gw_row(vec2 p, vec2 dpx, vec2 dpy, float fin, float variant, float sh) {
	if (sh <= GW_LINE) {
		return texelFetch(palettes, ivec2(0, int(fin)), 0).rgb;
	}
	return px_aa(walls_px, p, dpx, dpy, walls_px_size, (fin * 3.0 + variant) * 5.0 + 3.0 + sh).rgb;   // layer = (tile x 3 + variant) x 5 + shift + 3
}

// The brick at texel p, with the palette shift of the row each side of the nearest row edge (as house_kit.gdshader's
// px_rows: where they differ the two blend, wy = the upper row's weight - only once a texel is under ~1.6 px).
vec3 gw_brick(vec2 p, vec2 dpx, vec2 dpy, float fin, float variant, float sh_lo, float sh_hi, float wy) {
	vec3 hi = gw_row(p, dpx, dpy, fin, variant, sh_hi);
	if (sh_lo == sh_hi || wy >= 1.0) {
		return hi;
	}
	return mix(gw_row(p, dpx, dpy, fin, variant, sh_lo), hi, wy);
}

// x mod m for whole numbers x, m, exactly. (GLSL's mod divides, and the GPU's division can land a hair under an
// exact multiple - mod(60.0, 30.0) came out 30 - which lost every coping joint; floor((x + 0.5) / m) cannot.)
float gw_imod(float x, float m) {
	return x - m * floor((x + 0.5) / m);
}

// The coping / pier cap: the ramp slot (palette row 34) of texel t on a face n rows tall (rows stretched to
// whole texels from the coping's bottom edge). face 0 = a side, 1 = the top, 2 = the underside.
//   wall coping: top t6 (a joint every 30 texels t4); sides t4 with the lit arris row t5 and a bottom row t3
//   (joints t2); underside t1.  Pier cap: top t5, sides t3 with a dark drip row t1 at the bottom.
int gw_cap_slot(ivec2 t, int n, int face, bool joints) {
	bool joint = joints && gw_imod(float(t.x), 30.0) == 0.0;
	int ty = clamp(t.y, 0, max(n - 1, 0));
	if (face == 2) {
		return 1;
	}
	if (pier) {
		return face == 1 ? 5 : (ty == 0 ? 1 : 3);
	}
	if (face == 1) {
		return joint ? 4 : 6;
	}
	if (joint) {
		return 2;
	}
	return (ty == n - 1 && n >= 3) ? 5 : (ty == 0 ? 3 : 4);
}

vec3 gw_cap_tone(ivec2 t, int n, int face, bool joints) {
	if (GW_DEBUG == 2) {
		// the coping's rule: joints blue, bottom row red, top row green, the top face yellow, underside magenta
		bool jt = joints && gw_imod(float(t.x), 30.0) == 0.0;
		int ty = clamp(t.y, 0, max(n - 1, 0));
		return jt ? vec3(0.0, 0.0, 1.0) : face == 1 ? vec3(1.0, 1.0, 0.0) : face == 2 ? vec3(1.0, 0.0, 1.0)
			: ty == 0 ? vec3(1.0, 0.0, 0.0) : ty == n - 1 ? vec3(0.0, 1.0, 0.0) : vec3(0.3);
	}
	return texelFetch(palettes, ivec2(gw_cap_slot(t, n, face, joints), 34), 0).rgb;
}

void vertex() {
	v_local0 = VERTEX;
	v_scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_lnormal = NORMAL;
	v_world0 = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_origin = MODEL_MATRIX[3].xyz;
	v_dirx = normalize(MODEL_MATRIX[0].xz + vec2(1e-6, 0.0));
	v_gate = -1e6;
	if (kind == 1 || kind == 2 || kind == 7 || kind == 10) {
		v_gate = reveal_sdf(MODEL_MATRIX[3].xyz);
	}
	if (v_gate > 0.0 || reveal_cull_vertex((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz)) {
		VERTEX = vec3(0.0);
	}
}

// 2D coordinate in metres on the face we are shading.
vec2 face_uv(vec3 loc) {
	vec3 p = loc * v_scale;
	vec3 an = abs(v_lnormal);
	if (an.y > an.x && an.y > an.z) return p.xz;
	if (an.x > an.z) return vec2(p.z, p.y);
	return vec2(p.x, p.y);
}

void fragment() {
	// HD-2D: each face is painted on a texel grid in its own plane (metres along / up it): the point is
	// moved to the middle of its texel, so everything below works its colour out per texel
	vec3 an0 = abs(v_lnormal);
	vec3 pl0 = v_local0 * v_scale;
	bool top0 = an0.y > an0.x && an0.y > an0.z;
	vec2 fuv0 = top0 ? pl0.xz : (an0.x > an0.z ? vec2(pl0.z, pl0.y) : vec2(pl0.x, pl0.y));
	float pk = px_k(fuv0);
	vec2 pcell = px_cell(fuv0);
	vec2 dl0 = px_snap(fuv0, pk) - fuv0;
	vec3 dloc = (top0 ? vec3(dl0.x, 0.0, dl0.y) : (an0.x > an0.z ? vec3(0.0, dl0.y, dl0.x) : vec3(dl0.x, dl0.y, 0.0))) / max(v_scale, vec3(1e-4));
	vec3 v_local = v_local0 + dloc;
	vec3 v_world = v_world0 + (MODEL_MATRIX * vec4(dloc, 0.0)).xyz;
	vec3 rv_wp = v_world0;
	bool whole = kind == 1 || kind == 2 || kind == 7 || kind == 10;
	float rsdf = whole ? v_gate : reveal_sdf(rv_wp);
	// VR materialise: whole objects build up from the ground, the rest assembles voxel by voxel.
	float rv_aa = length(fwidth(rv_wp));
	vec2 rv_m = whole ? reveal_build(rsdf, v_local.y) : reveal_materialise(rv_wp, rsdf, rv_aa);
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	// Instance colours are authored in sRGB; lighting happens in linear space.
	vec3 tint = pow(COLOR.rgb, vec3(2.2)) * base_color;
	vec3 col = tint;
	float rough = 0.9;
	float spec = 0.3;
	bool px_done = false;     // an authored pixel-art palette (garden walls): no re-quantising at the end
	float n_big = texture(noise_tex, wo_f(v_world.xz, 0.05) + v_world.y * 0.03).r;      // (world_origin: journeys)
	float n_small = texture(noise_tex, wo_f(v_world.xz, 0.6) + v_world.y * 0.4).r;
	if (kind == 1) {
		// Bark: vertical furrows.
		float a = atan(v_local.x, v_local.z);
		float f = texture(noise_tex, vec2(a * 0.35, v_local.y * 0.6 * v_scale.y * 0.1)).r;
		col = tint * (0.55 + 0.7 * f);
		if (use_detail) col = texture(detail_tex, vec2(a * 0.5, v_local.y * v_scale.y * 0.25)).rgb * tint * 1.6;
	} else if (kind == 2) {
		vec3 p = wo_f3(v_world, 0.35);      // (world_origin: journeys)
		float tri = texture(noise_tex, p.xz).r * 0.5 + texture(noise_tex, p.xy).r * 0.25 + texture(noise_tex, p.zy).r * 0.25;
		col = tint * (0.55 + 0.75 * tri) * mix(vec3(0.95, 0.97, 1.0), vec3(1.05, 1.0, 0.92), n_big);
		// Lichen / moss on upward faces.
		float up = smoothstep(0.55, 0.9, normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz).y);
		col = mix(col, vec3(0.30, 0.36, 0.16), up * smoothstep(0.45, 0.7, n_small) * 0.6);
		if (use_detail) col *= texture(detail_tex, wo_f(v_world.xz, 0.25)).rgb * 1.5;
	} else if (kind == 10) {
		// Roadside crag: photographed cliff rock projected three ways in world space (blocks overlap
		// and stretch, so their own UVs can't be used), weathered: lichen-pale on the faces, darker
		// and damp down the joints and near the foot, moss and grass on the ledges and the top.
		vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 bw = pow(abs(wn), vec3(4.0));
		bw /= (bw.x + bw.y + bw.z);
		float ts = 1.0 / 3.2;      // metres per repeat
		vec3 wts = wo_f3(v_world, ts);      // (world_origin: journeys)
		vec2 uvx = wts.zy * vec2(1.0, -1.0);
		vec2 uvy = wts.xz;
		vec2 uvz = wts.xy * vec2(1.0, -1.0);
		vec3 rock = vec3(0.35);
		if (use_detail) {
			rock = texture(detail_tex, uvx).rgb * bw.x + texture(detail_tex, uvy).rgb * bw.y + texture(detail_tex, uvz).rgb * bw.z;
		}
		// Pale, lichen-grey upland rock (owner's photo, 17 Nov 2026): the dark photo (mean linear
		// 0.075) brought up to ~0.26, mostly grey with a little warmth, its cracks kept dark.
		vec3 rel = pow(COLOR.rgb, vec3(2.2));
		float rl = dot(rock, vec3(0.333));
		vec3 grey = mix(vec3(rl), rock, 0.35) / 0.075 * 0.26;
		col = grey * vec3(1.04, 1.0, 0.93) * rel * (0.85 + 0.3 * n_big);
		// Lichen: big pale crusts and small yellow-green spots, not in the cracks.
		float lich = smoothstep(0.55, 0.75, texture(noise_tex, wo_f3(v_world, 0.33).xy + wo_f3(v_world, 0.27).zx).r);
		col = mix(col, vec3(0.42, 0.42, 0.38) * (0.9 + 0.2 * n_small), lich * 0.55 * smoothstep(0.03, 0.08, rl));
		float spot = smoothstep(0.72, 0.8, texture(noise_tex, wo_f3(v_world, 2.1).zy + wo_f3(v_world, 1.7).xy).r);
		col = mix(col, vec3(0.30, 0.32, 0.16), spot * 0.5);
		// Rain streaks down the face.
		float streak = texture(noise_tex, vec2(dot(v_world.xz, vec2(0.71, 0.7)) * 0.9 + fract(dot(world_origin, vec2(0.71, 0.7)) * 0.9), v_world.y * 0.04)).r;
		col *= mix(0.78, 1.08, smoothstep(0.25, 0.75, streak));
		// Damp, greener foot.
		float foot = 1.0 - smoothstep(0.0, 0.3, v_local.y);
		col = mix(col, col * vec3(0.62, 0.72, 0.5), foot * 0.5);
		// Moss and turf on the top (where the block meets the slope above), only patches on the
		// narrow ledges between beds; dull, dark greens and browns (lime caps read as plastic).
		float upf = smoothstep(0.6, 0.9, wn.y);
		float patch = smoothstep(0.42, 0.62, n_small * 0.55 + n_big * 0.6);
		float topk = smoothstep(0.55, 0.75, v_local.y);
		vec3 moss = mix(vec3(0.10, 0.12, 0.04), vec3(0.20, 0.20, 0.07), n_small);
		moss = mix(moss, vec3(0.16, 0.12, 0.07), smoothstep(0.5, 0.8, n_big) * 0.6);   // dead bracken / heath
		col = mix(col, moss, upf * mix(patch * 0.55, mix(0.6, 0.95, patch), topk));
		if (use_detail_normal && pixel_ppm <= 0.0) {
			vec3 nx = texture(detail_normal_tex, uvx).xyz * 2.0 - 1.0;
			vec3 ny = texture(detail_normal_tex, uvy).xyz * 2.0 - 1.0;
			vec3 nz = texture(detail_normal_tex, uvz).xyz * 2.0 - 1.0;
			// Whiteout blend of the three tangent-space normals into world space.
			vec3 wx = vec3(0.0, nx.y, nx.x) * 1.0;
			vec3 wy = vec3(ny.x, 0.0, ny.y);
			vec3 wz = vec3(nz.x, nz.y, 0.0);
			vec3 wn2 = normalize(wn + (wx * bw.x + wy * bw.y + wz * bw.z) * 0.9);
			NORMAL = normalize((VIEW_MATRIX * vec4(wn2, 0.0)).xyz);
		}
		rough = 0.92;
		spec = 0.25;
	} else if (kind == 9) {
		// Road sign face: the builder's drawn sign image, slightly glossy like reflective sheeting.
		col = texture(detail_tex, pixel_ppm > 0.0 ? (floor(UV * 44.0) + 0.5) / 44.0 : UV).rgb;
		rough = 0.45;
		spec = 0.5;
	} else if (kind == 3 && brick_px) {
		// HD-2D front-garden wall / gate pier (build spec A.7). Coordinates and their derivatives first (inside the
		// per-face branches below they would be undefined): brick texels along the face (u, left to right seen
		// from outside) and up in WORLD y, so courses stay level and run on across piece joints; the coping's
		// joints along the wall's own line; its rows stretched to whole texels from its bottom edge.
		float ppm = house_ppm;
		vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 an = abs(v_lnormal);
		bool up_face = an.y > an.x && an.y > an.z;
		vec3 tg = up_face ? vec3(1.0, 0.0, 0.0) : normalize(cross(vec3(0.0, 1.0, 0.0), wn));
		vec2 dir_x = v_dirx;                // the wall piece's run
		// world_origin: journeys - the origin's share in texels, whole repeats dropped: the brick tile's width x the
		// variant hash's 1009 (bricks start every 8 texels; the tile is whole bricks), and the coping's 30 (its joints)
		float bo = mod(up_face ? world_origin.x : pr_wo_along(tg.xz, dir_x), walls_px_size.x * 1009.0 / ppm) * ppm;
		vec2 co = mod(vec2(dot(world_origin, dir_x), dot(world_origin, vec2(-dir_x.y, dir_x.x))), 30.0 / ppm) * ppm;
		vec2 bp = vec2(dot(v_world0, tg) * ppm + bo, v_world0.y * ppm);
		bool along = up_face || abs(dot(tg.xz, dir_x)) > 0.7;
		float cn = max(round((cap_top - coping_y) * v_scale.y * ppm), 1.0);
		vec2 cp = vec2(along ? dot(v_world0.xz, dir_x) * ppm + co.x : bp.x,
			up_face ? dot(v_world0.xz, vec2(-dir_x.y, dir_x.x)) * ppm + co.y : (v_local0.y - coping_y) / (cap_top - coping_y) * cn);
		vec2 dbx = dFdx(bp);
		vec2 dby = dFdy(bp);
		vec2 dcx = dFdx(cp);
		vec2 dcy = dFdy(cp);
		vec3 dvx = dFdx(VERTEX);            // (the light per texel, as on the houses: px_light_offset)
		vec3 dvy = dFdy(VERTEX);
		// which piece of the mesh: coping / cap (the side faces stand further out than the brick body's), or brick
		bool cop = false;
		if (coping) {
			if (up_face) {
				cop = true;
			} else if (an.y > 0.5) {
				cop = v_local0.y > coping_y * 0.5;          // the coping's underside (the body's foot is buried)
			} else {
				cop = an.x > an.z ? abs(v_local0.x) > cop_mid.x : abs(v_local0.z) > cop_mid.y;
			}
		}
		if (cop) {
			int face = up_face ? 1 : (an.y > 0.5 ? 2 : 0);
			int n = int(cn);
			bool joints = !pier && along;
			ivec2 t00;
			vec2 w4 = px_aa_taps(cp, dcx, dcy, t00);
			col = mix(mix(gw_cap_tone(t00, n, face, joints), gw_cap_tone(t00 + ivec2(1, 0), n, face, joints), w4.x),
				mix(gw_cap_tone(t00 + ivec2(0, 1), n, face, joints), gw_cap_tone(t00 + ivec2(1, 1), n, face, joints), w4.x), w4.y);
			// once a texel is under a screen pixel the rule fades into the face's main tone (no moire)
			int mean_slot = face == 2 ? 1 : (pier ? (face == 1 ? 5 : 3) : (face == 1 ? 6 : 4));
			col = mix(col, texelFetch(palettes, ivec2(mean_slot, 34), 0).rgb, px_aa_fade(dcx, dcy));
			LIGHT_VERTEX = VERTEX + px_light_offset(cp, dcx, dcy, dvx, dvy) + px_shadow_lift(NORMAL, VERTEX);
		} else {
			// Brick: rows from world y. The coping's bottom straight above this point (the instance's Y axis is
			// upright, so local y maps to metres up exactly) and the ground (the base + the builder's sink).
			float base_y = v_world0.y - v_local0.y * v_scale.y;
			float r_cop = coping ? floor((v_world0.y + (coping_y - v_local0.y) * v_scale.y) * ppm - 0.75) : 1e9;
			float r_foot = floor((base_y + foot_sink + 0.09) * ppm);
			float s = floor(bp.y + 0.5);                       // the nearest row edge: rows s - 1 and s meet there
			float wy = px_aa_w(bp.y - s, abs(dbx.y) + abs(dby.y));
			float shh = gw_shift(s, r_cop, r_foot);
			float shl = gw_shift(s - 1.0, r_cop, r_foot);
			// Which brick. Always wall_0 red brick today: the builder writes no house finish into a garden wall, and
			// at km 8.62 the red walls stand in front of dark Victorian Flemish-bond houses (wall_1) - the "brighter,
			// more orange" walls of the C7 review are that, not light: with both drawn plain grey, house front and
			// garden wall measure 199,174,146 / 198,173,145 in the same shot (HSG, 29 Nov 2026). Ready for the
			// builder to say: an instance colour alpha under 1 = (the house's wall finish + 0.5) / 16, used when
			// it is a brick finish (0 red, 1 dark Victorian, 2 buff, 8 painted).
			float fin = COLOR.a < 0.99 ? floor(COLOR.a * 16.0) : 0.0;
			fin = (fin == 1.0 || fin == 2.0 || fin == 8.0) ? fin : 0.0;
			LIGHT_VERTEX = VERTEX + px_light_offset(bp, dbx, dby, dvx, dvy) + px_shadow_lift(NORMAL, VERTEX);
			// Each BRICK takes one of the three variants (a hash of its course and its place in it; kit_px.json
			// "courses": bed joint at row 3c, perpends at 7 mod 8 on even courses and 3 mod 8 on odd ones, so a
			// brick starts at 8k, or 8k + 4), so a long street of walls never repeats the 6 m tile. Far off, where
			// a pixel spans several bricks, that would turn into per-pixel noise: it eases into variant 0.
			float course = floor((floor(bp.y) + 0.5) / 3.0);
			float k = floor((floor(bp.x) - gw_imod(course, 2.0) * 4.0) / 8.0);
			float hb = px_hash(vec2(mod(k, 1009.0), mod(course, 997.0)) + vec2(0.5, 17.5));
			float variant = fin == 1.0 ? 0.0 : min(floor(hb * 3.0), 2.0);   // (Flemish bond: bricks of 4 and 8, one variant)
			vec2 bw = abs(dbx) + abs(dby);
			float far_k = smoothstep(0.6, 1.0, max(bw.x, bw.y));
			col = gw_brick(bp, dbx, dby, fin, variant, shl, shh, wy);
			if (far_k > 0.0 && variant != 0.0) {
				col = mix(col, gw_brick(bp, dbx, dby, fin, 0.0, shl, shh, wy), far_k);
			}
			if (GW_DEBUG == 1) {
				float rr = floor(bp.y);
				float sd = gw_shift(rr, r_cop, r_foot);
				col = sd <= GW_LINE ? vec3(1.0, 0.0, 1.0) : sd <= -2.0 ? vec3(1.0, 0.0, 0.0)
					: (sd <= -1.0 ? (rr < r_foot ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0)) : col * 0.3);
			}
		}
		px_done = true;
		rough = 0.9;
		spec = 0.03;
	} else if (kind == 3 && use_detail) {
		// Photo stone texture projected in world space, so neighbouring wall pieces line up.
		vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		vec3 tg = vec3(1.0, 0.0, 0.0);
		vec3 bt = vec3(0.0, 0.0, -1.0);
		vec2 wuv = v_world.xz;
		vec2 wom = world_origin;            // world_origin: journeys - its share along wuv (metres)
		if (abs(wn.y) < 0.75) {
			tg = normalize(cross(vec3(0.0, 1.0, 0.0), wn));
			bt = vec3(0.0, 1.0, 0.0);
			wuv = vec2(dot(v_world, tg), -v_world.y);
			wom = vec2(pr_wo_along(tg.xz, v_dirx), 0.0);
		}
		wuv /= wall_tex_size;
		vec2 wuo = fract(wom / wall_tex_size);
		vec3 stone = texture(detail_tex, wuv + wuo).rgb;
		if (pixel_ppm > 0.0) {
			// the wall's photo on the texel grid (each texel its average); brick 1.25x life size so a
			// course is 3 texels
			// (the pixel-art tiles: garden-wall brick 3.5 x 1.75 m = 84 x 42 texels, field-wall stone 44 texels)
			vec2 wm = wuv * wall_tex_size;
			vec2 tuv = coping ? wm / vec2(3.5, 1.75) + fract(wom / vec2(3.5, 1.75)) : wm / (44.0 / 24.0) + fract(wom / (44.0 / 24.0));
			stone = mix(stone, textureLod(detail_tex, tuv, 0.0).rgb, pk);
		}
		// Instance colour relative to the default wall colour: keeps per-piece and garden-wall variation.
		vec3 rel = pow(COLOR.rgb / vec3(0.47, 0.45, 0.40), vec3(2.2));
		col = stone * mix(vec3(1.0), rel, 0.6) * (0.88 + 0.24 * n_big);
		// Damp, greener stones near the ground.
		col = mix(col, col * vec3(0.72, 0.88, 0.58), (1.0 - smoothstep(0.0, 0.45, v_local.y)) * damp);
		if (coping && v_local.y > coping_y - 0.005) {
			col = vec3(0.30, 0.29, 0.27) * (0.8 + 0.3 * n_small) * (0.9 + 0.2 * n_big);
		}
		if (use_detail_normal && pixel_ppm <= 0.0) {
			vec3 nt = texture(detail_normal_tex, wuv + wuo).xyz * 2.0 - 1.0;
			if (normal_flip_y) nt.y = -nt.y;
			vec3 wn2 = normalize(tg * nt.x + bt * nt.y + wn * max(nt.z, 0.2));
			NORMAL = normalize((VIEW_MATRIX * vec4(wn2, 0.0)).xyz);
		}
		rough = 0.93;
		spec = 0.25;
	} else if (kind == 3) {
		// Coursed dry-stone: flat stones laid in rough horizontal rows.
		vec2 fuv = face_uv(v_local);
		float row = floor(fuv.y * 7.0);
		vec2 uv = vec2(fuv.x * 2.4 + row * 0.37, fuv.y * 7.0);
		vec2 s = stones(uv * vec2(1.0, 1.0));
		float gap = smoothstep(0.03, 0.16, s.x);
		vec3 stone = tint * (0.62 + 0.55 * s.y) * (0.8 + 0.35 * n_small);
		col = mix(vec3(0.02, 0.02, 0.018), stone, gap);
		// Green weathering near the ground.
		col = mix(col, col * vec3(0.75, 0.9, 0.6), (1.0 - smoothstep(0.0, 0.5, v_local.y)) * 0.5);
	} else if (kind == 4 || kind == 8) {
		vec2 uv = face_uv(v_local);
		vec3 an = abs(v_lnormal);
		col = tint * (0.9 + 0.2 * n_small);
		if (kind == 8 && an.y > 0.5) {
			col = vec3(0.16, 0.16, 0.17) * (0.8 + 0.4 * n_small);
		} else if (an.y < 0.5) {
			float facelen = (an.x > an.z) ? v_scale.z : v_scale.x;
			float h = v_scale.y;
			float x = uv.x + facelen * 0.5;
			float y = uv.y;
			float floor_h = 2.9;
			float ly = mod(y - 0.9, floor_h);
			float fl = floor((y - 0.9) / floor_h);
			bool in_range;
			float wxm;
			bool door;
			vec3 door_col = vec3(0.18, 0.12, 0.08);
			// Terrace rows (instance alpha = number of houses / 32, set by the builder's roadside
			// frontage): two window bays per house, front door 30% in, mirrored in pairs.
			float units = COLOR.a < 0.45 ? max(1.0, floor(COLOR.a * 32.0 + 0.5)) : 0.0;
			// Other wall styles in the alpha (builder scatter.py STYLE_*): 0.5 garage, 0.6 blank
			// (porches, paving slabs), 0.7 block of flats.
			int style = (COLOR.a >= 0.45 && COLOR.a < 0.99) ? int(floor((COLOR.a - 0.45) * 10.0)) : -1;
			if (units > 0.0 && an.z > an.x) {
				float uw = facelen / units;
				float ui = clamp(floor(x / uw), 0.0, units - 1.0);
				float ux = x - ui * uw;
				if (mod(ui, 2.0) > 0.5) ux = uw - ux;
				float c1 = abs(ux - uw * 0.3);
				wxm = min(c1, abs(ux - uw * 0.72));
				in_range = y > 0.9 && y < h - 0.6 && fl >= 0.0;
				door = v_lnormal.z > 0.0 && c1 < 0.5 && y > 0.4 && y < 2.45;
				// Each house paints its own front door.
				vec2 oc = wo_cell(v_origin.xz, 0.25);          // (world_origin: journeys)
				float dh = fract(sin(ui * 12.9898 + oc.x * 0.731 + oc.y * 0.317) * 43758.5453);
				door_col = dh < 0.22 ? vec3(0.06, 0.18, 0.10) : dh < 0.44 ? vec3(0.06, 0.09, 0.22)
					: dh < 0.62 ? vec3(0.38, 0.05, 0.05) : dh < 0.8 ? vec3(0.03, 0.03, 0.03) : door_col;
			} else if (style == 0) {
				// Garage: no windows, an up-and-over door filling most of the front.
				in_range = false;
				wxm = 9.0;
				float dw = min(1.2, facelen * 0.5 - 0.3);
				door = (an.z > an.x) && v_lnormal.z > 0.0 && abs(x - facelen * 0.5) < dw && y > 0.42 && y < 2.45;
				vec2 oc = wo_cell(v_origin.xz, 0.25);          // (world_origin: journeys)
				float gh = fract(sin(oc.x * 0.731 + oc.y * 0.317) * 43758.5453);
				door_col = gh < 0.45 ? vec3(0.80, 0.80, 0.77) : gh < 0.65 ? vec3(0.07, 0.16, 0.10)
					: gh < 0.85 ? vec3(0.10, 0.10, 0.11) : vec3(0.30, 0.18, 0.10);
				door_col *= 0.84 + 0.16 * step(0.1, fract((y - 0.42) / 0.5));   // panel lines
			} else if (style == 1) {
				in_range = false;
				wxm = 9.0;
				door = false;
			} else if (style == 3) {
				// Farm barn (builder STYLE_BARN): no windows; a tall sliding-door opening in the middle
				// of the front, half of it open onto the dark inside.
				in_range = false;
				wxm = 9.0;
				float dw = min(2.6, facelen * 0.28);
				door = (an.z > an.x) && v_lnormal.z > 0.0 && abs(x - facelen * 0.5) < dw && y > 0.25 && y < min(4.4, h - 0.5);
				bool open = x > facelen * 0.5 - dw * 0.1;
				door_col = open ? vec3(0.012, 0.012, 0.011) * (1.0 + 2.0 * smoothstep(1.2, 0.25, y))
					: tint * 0.7 * (0.82 + 0.18 * step(0.5, fract(x / 0.15)));
			} else {
				float spacing = 2.9;
				float nwin = max(1.0, floor((facelen - 1.2) / spacing));
				float x0 = (facelen - nwin * spacing) * 0.5;
				float wx = x - x0;
				float cellx = floor(wx / spacing);
				float lx = wx - cellx * spacing;
				in_range = cellx >= 0.0 && cellx < nwin && y > 0.9 && y < h - 0.6 && fl >= 0.0;
				wxm = abs(lx - spacing * 0.5);
				door = (an.z > an.x) && v_lnormal.z > 0.0 && abs(x - facelen * 0.5) < 0.5 && y > 0.4 && y < 2.4 && fl < 0.5;
			}
			bool win = in_range && wxm < 0.5 && ly > 0.25 && ly < 1.45;
			bool frame = in_range && wxm < 0.6 && ly > 0.15 && ly < 1.55;
			if (door) { col = door_col * (0.8 + 0.3 * n_small); rough = 0.6; }
			else if (win) { col = vec3(0.05, 0.07, 0.09); rough = 0.08; spec = 0.8; }
			else if (frame) { col = vec3(0.85, 0.85, 0.82); }
			else if (style == 2 && y > 0.9 && ly > 2.5 && ly < 2.74) {
				col = mix(col, vec3(0.80, 0.79, 0.75), 0.6);   // flats: a light band at every floor
			}
			else if (style == 3) {
				if (y < 1.5) {
					// concrete blockwork to 1.5 m: courses of 225 mm, blocks of 450 mm, half-bonded
					float crs = floor(y / 0.225);
					float bx = fract(x / 0.45 + 0.5 * mod(crs, 2.0));
					float joint = smoothstep(0.0, 0.02, fract(y / 0.225)) * smoothstep(0.0, 0.02, bx);
					col = vec3(0.40, 0.39, 0.37) * (0.86 + 0.2 * n_small) * mix(0.7, 1.0, joint);
				} else {
					// profiled steel sheet / boarding above: ribs every 200 mm, rust and algae streaks
					float rib = 0.5 + 0.5 * sin(x * 31.4159);
					col = tint * (0.78 + 0.26 * rib) * (0.9 + 0.2 * n_big);
					float streak = texture(noise_tex, vec2(x * 0.9 + wo_f(v_origin.xz, 1.0).x, y * 0.05)).r;   // (world_origin)
					col = mix(col, vec3(0.30, 0.16, 0.08), smoothstep(0.62, 0.8, streak) * 0.35);
					col = mix(col, col * vec3(0.7, 0.85, 0.6), smoothstep(2.6, 1.5, y) * 0.35);
					rough = 0.55;
				}
			}
			// Grime at the base.
			col *= mix(0.75, 1.0, smoothstep(0.0, 1.2, y));
		}
	} else if (kind == 5) {
		// Roof tiles / slates in level courses on every face. `ru` runs along the face, `rv` down
		// its slope (height above the eaves stretched by the face's own pitch): the main slopes
		// run along X, hip ends and gable ends along Z. (The courses used to be measured as a
		// radius from the ridge line, which drew rings on the gable ends and hips.)
		vec3 p = v_local * v_scale;
		vec3 ln = abs(v_lnormal);
		float ru = p.x;
		float run = 0.5 * v_scale.z;
		if (ln.x > ln.z) {
			ru = p.z;
			run = ln.y > 0.1 ? 0.3 * v_scale.x : 0.0;   // hip end (ridge = middle 40%) / upright gable end
		}
		float rv = p.y * length(vec2(v_scale.y, run)) / max(v_scale.y, 0.01);
		float course = fract(rv * 3.2);
		float tile = fract(ru * 2.6 + floor(rv * 3.2) * 0.5);
		float gaps = smoothstep(0.0, 0.08, course) * smoothstep(0.0, 0.05, tile) * smoothstep(1.0, 0.95, tile);
		col = tint * (0.7 + 0.3 * gaps) * (0.85 + 0.3 * n_small);
		rough = 0.75;
		if (use_detail) {
			// The photo gives only the pattern (courses, slate edges): its brightness against its own
			// average (the smallest mip). The colour is the builder's. The photo is nearly black
			// (3% average), and multiplying the colour by it made every roof black.
			vec2 ruv = vec2(ru, rv) / detail_scale;
			vec3 lw = vec3(0.2126, 0.7152, 0.0722);
			float lum = dot(texture(detail_tex, ruv).rgb, lw);
			float avg = dot(textureLod(detail_tex, ruv, 20.0).rgb, lw);
			col = tint * clamp(lum / max(avg, 0.004), 0.45, 1.7) * (0.92 + 0.16 * n_big);
		}
		if (COLOR.a < 0.9) {
			// Barn roof (builder: roof colour alpha 0.5): corrugated fibre-cement / steel sheets, ribs
			// running down the slope, sheet laps every 1.8 m, lichen and rust in patches.
			float rib = 0.5 + 0.5 * sin(ru * 43.0);
			float lap = smoothstep(0.0, 0.03, fract(rv / 1.8));
			col = tint * (0.78 + 0.24 * rib) * mix(0.72, 1.0, lap) * (0.88 + 0.24 * n_big);
			col = mix(col, vec3(0.42, 0.40, 0.26), smoothstep(0.55, 0.75, n_small) * 0.3);
			col = mix(col, vec3(0.30, 0.15, 0.07), smoothstep(0.7, 0.85, n_big) * 0.3);
			rough = 0.7;
		}
	} else if (kind == 6) {
		vec2 uv = face_uv(v_local);
		float g = texture(noise_tex, vec2(uv.x * 0.15, uv.y * 3.0)).r;
		col = tint * (0.7 + 0.5 * g);
	} else if (kind == 7) {
		// Distant tree crown: lumpy colour variation, darker underneath.
		col = tint * (0.55 + 0.6 * n_small) * mix(0.55, 1.0, smoothstep(0.2, 0.9, v_local.y));
		rough = 0.85;
	}
	// Winter snow resting on tops of all props, roofs, garden wall copings, rocks, fences, and furniture
	float pr_wk = winter_snow_factor(season);
	if (pr_wk > 0.001 && kind != 9) {
		vec3 pr_wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		float min_u = (kind == 5 || kind == 7 || kind == 8) ? 0.30 : 0.46;
		float pr_sn = ws_top_mask(v_world, pr_wn.y, min_u, min_u + 0.28, season) * 0.92;
		if (pr_sn > 0.001) {
			col = mix(col, ws_snow_color(v_world, max(pr_wn.y, 0.5)), pr_sn);
			rough = mix(rough, 0.72, pr_sn);
			spec = mix(spec, 0.30, pr_sn);
		}
	}
	ALBEDO = (kind == 9 || px_done) ? col : px_quant(col, pcell, pk);
	ROUGHNESS = rough;
	SPECULAR = spec;
	v_spec = spec;
	v_shade = px_done ? 1.0 : 0.0;
	EMISSION += reveal_color.rgb * rv_m.y * 1.3;
}

// The light, written out. A light() function replaces Godot's lighting for EVERY prop kind, so it has to say how each
// lights (integration review, 29 Nov 2026: the first version moved field walls, barns, crags, signs and bark from
// Burley to Lambert along with the garden walls, and only the garden walls had been judged):
// - the garden walls' pixel-art faces (v_shade): as house_kit.gdshader's light() - Lambert diffuse, the sun's shadow
//   in three flat steps (px_shadow_step: Godot's soft shadow jitters per screen pixel), and the same steered shade
//   (their copings, pier caps and brick in shade go the houses' cool grey, not the sky-and-grass green grey);
// - everything else exactly as before the HD-2D build: Godot's own Burley diffuse (render_mode diffuse_burley, as the
//   main game's props.gdshader), written out from its scene shader.
// Both get Godot's Schlick-GGX specular from SPECULAR / ROUGHNESS. Keep SHADE_TINT and SHADE_TINT_SAT equal to
// house_kit.gdshader's.
const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);
const float SHADE_TINT_SAT = 0.4;

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	bool gw = v_shade > 0.5;
	float att = (LIGHT_IS_DIRECTIONAL && gw) ? px_shadow_step(ATTENUATION) : ATTENUATION;
	vec3 hv = normalize(VIEW + LIGHT);
	float ndv = clamp(dot(NORMAL, VIEW), 1e-4, 1.0);
	if (gw) {
		DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	} else {
		// Burley (Godot 4: FD90 - 1 = 2 LdotH^2 roughness - 0.5, times the two Schlick terms)
		float ldh = clamp(dot(LIGHT, hv), 0.0, 1.0);
		float fd90 = 2.0 * ldh * ldh * ROUGHNESS - 0.5;
		float fdv = 1.0 + fd90 * pow(1.0 - ndv, 5.0);
		float fdl = 1.0 + fd90 * pow(1.0 - ndl, 5.0);
		DIFFUSE_LIGHT += fdv * fdl * ndl * att * LIGHT_COLOR / PI;
	}
	if (v_spec > 0.0 && ndl > 0.0) {
		float ndh = clamp(dot(NORMAL, hv), 0.0, 1.0);
		float a = max(ROUGHNESS * ROUGHNESS, 1e-3);
		float a2 = a * a;
		float dd = ndh * ndh * (a2 - 1.0) + 1.0;
		float dist = a2 / (PI * dd * dd);
		float vis = 0.5 / mix(2.0 * ndl * max(ndv, 1e-3), ndl + max(ndv, 1e-3), a);
		float f0 = 0.16 * v_spec * v_spec;
		float fr = f0 + (clamp(f0 * 16.5, 0.0, 1.0) - f0) * pow(1.0 - clamp(dot(LIGHT, hv), 0.0, 1.0), 5.0);
		SPECULAR_LIGHT += ndl * dist * vis * fr * att * LIGHT_COLOR * SPECULAR_AMOUNT;
	}
	if (LIGHT_IS_DIRECTIONAL && gw) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		float sat = (mx - min(ALBEDO.r, min(ALBEDO.g, ALBEDO.b))) / max(mx, 1e-3);
		float neutral = 1.0 - smoothstep(0.25, 0.45, sat);
		DIFFUSE_LIGHT += SHADE_TINT * sun * shade * mix(SHADE_TINT_SAT, 1.0, neutral) * smoothstep(0.06, 0.25, mx);
	}
}
