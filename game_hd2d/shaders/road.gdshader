shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// mode 0 (route ribbon):
//   UV.x = lateral offset (m, 0 = centreline), UV.y = distance along route (m)
//   UV2.x = half width (m), UV2.y = surface (0 asphalt, 1 gravel, 2 cobbles)
// mode 1 (side-road arm at a junction, see road.gd / junctions.py):
//   UV.x = lateral offset (m, + = right looking out along the arm), UV.y = distance from the junction
//   UV2.x = distance out from the main road's edge (m), UV2.y = distance along the main road
//   COLOR.r = 1 on the verge skirt; width/surface/etc. come from instance uniforms.

uniform int mode = 0;
uniform sampler2D marks_tex : filter_nearest, repeat_disable;  // junction marks per route sample
uniform int marks_w = 0;                                        // 0 = no marks
// Where the edge line is broken across side roads' mouths, to the metre: per route sample, the
// part of the sample (0..1 from, to) with no line, left edge in RG, right edge in BA (1, 0 = none).
uniform sampler2D edge_tex : filter_nearest, repeat_disable;
uniform bool use_edge_tex = false;
uniform sampler2D class_tex : filter_nearest, repeat_disable;
uniform bool use_class_tex = false;
uniform float spacing = 2.0;
instance uniform float arm_hw = 3.0;
instance uniform float arm_surf = 0.0;
instance uniform float arm_len = 100.0;
instance uniform float arm_give_way = 0.0;
instance uniform float arm_gw_s = 4.0;
instance uniform float arm_major = 0.0;
// mode 2: the surface of a junction box / roundabout plate (road.gd _plate_at: 0 worn, 1 new, 2 gravelly, 6 old faded)
instance uniform float box_style = 0.0;
// mode 1: a side road that belongs to a junction box takes the box's surface (road.gd sets box_style too and
// arm_boxed 1), so there is no colour seam on the box circle where the two meshes meet
instance uniform float arm_boxed = 0.0;
// mode 2: 1 = a junction box's verge band round its kerbs (road.gd _box_merged; COLOR.g = metres from the kerb / 2.6),
// painted exactly like the ribbon's own verge (the road texture's shoulder and grass fading to the verge colour)
instance uniform float box_verge = 0.0;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D asphalt_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_asphalt_tex = false;
// Whole-road texture (assets/textures/road_strip_*): a top-down two-lane road, edge lines at
// x 0.089-0.109, centre dashes at 0.488-0.511, verge outside 0.089. Its plain lane (STRIP_LANE0..1)
// is stretched across each lane at any road width, mirrored for the other lane, so the tyre tracks
// sit in the lanes; markings are still painted by this shader to suit the road. strip_len = metres
// of road per repeat.
uniform sampler2D strip_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_strip = false;
uniform float strip_len = 8.0;
const float STRIP_VERGE = 0.085;
const float STRIP_LANE0 = 0.115;
const float STRIP_LANE1 = 0.484;
// Road surfaces (road.gd _surface_styles; tiles from tools/make_road_pixel_art.py, 3 m each): layers 0 worn,
// 1 new, 2 gravelly, 3 dirt and gravel, 4 loose gravel, 5 old faded, 6 repair, 7 fresh repair. style_tex: one
// texel per route sample, R = the stretch's surface (0 worn, 1 new, 2 gravelly, 3 dirt and gravel lane,
// 4 gravel edges, 5 old road works, 6 old faded), G = a joint across the road here, B = a random number.
uniform sampler2DArray road_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_road_arr = false;
uniform sampler2D style_tex : filter_nearest, repeat_disable;
uniform int style_w = 0;
// Road edges (road.gd _edge_styles): per route sample R / B = the edge's kind on the left / right (0 neat, 1 rough,
// 2 mud, 3 gravel), G / A = the width of its band beyond the tarmac / 2 m. 0 wide = no such data (all "rough").
uniform sampler2D edge_tex2 : filter_nearest, repeat_disable;
uniform int edge_w2 = 0;
uniform bool drains = true;       // painted gully gratings in built-up streets
uniform vec3 asphalt_color : source_color = vec3(0.17, 0.17, 0.18);
uniform vec3 gravel_color : source_color = vec3(0.52, 0.47, 0.40);
uniform vec3 verge_color : source_color = vec3(0.27, 0.39, 0.15);
uniform bool verge_hd = false;   // HD-2D pixel grass on the verge (hd_grass.gd): a darker, duller ground green under it

// Seasons on the road (road.gd _season_data): per route sample R/G = woods left/right, B = how readily
// water stands (dips), A = town street. Leaves in autumn in the woods, wet road and puddles in winter.
global uniform float season;
global uniform float wetness;     // weather.gd: 1 in drizzle, 0.35 damp in mist
uniform sampler2D season_tex : filter_nearest, repeat_disable;
uniform int season_w = 0;
// Fallen leaves (tools/make_leaf_texture.py): RGB colour, ALPHA = a random rank per leaf (0 = none).
uniform sampler2D leaf_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_leaf_tex = false;
uniform float leaf_m = 2.4;          // metres of ground per repeat of leaf_tex

varying vec3 v_world;
varying vec3 v_sec;     // the point in its own world's frame (model space: road meshes sit at the world's origin). A journey
                        // section ahead of the one being ridden is drawn shifted (journey.gd), and jbox is in its own frame

// Junction boxes (world.json junction_boxes): (x, z, radius, 0). Inside each circle the junction is
// drawn by its own mesh (mode 2), so the ribbon and the side roads' mouths step aside.
uniform vec4 jbox[24];
uniform int jbox_n = 0;

bool in_jbox(vec3 w) {
	for (int i = 0; i < jbox_n; i++) {
		vec2 d = w.xz - jbox[i].xy;
		if (dot(d, d) < jbox[i].z * jbox[i].z) {
			return true;
		}
	}
	return false;
}

// world_origin: journeys. In a junction box (mode 2) u / s are world x / z, so a pattern of u * f.x and s * f.y takes
// the origin's share (whole cycles dropped); nothing on the ribbon and the side roads, whose u / s are their own.
vec2 box_us(vec2 f) {
	return mode == 2 ? fract(world_origin * f) : vec2(0.0);
}
float box_s(float f) {
	return mode == 2 ? fract(world_origin.y * f) : 0.0;
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// British road repairs (owner, 20 Nov 2026: "little ways to improve immersiveness, very symbolic to
// britains roads"): returns (darken 0..1, tar 0..1 = shiny black sealant, pothole 0..1, unused).
//  - trench / patch reinstatements: a rectangle every so often (cells of 46 m along the road, 38%), one
//    lane or right across, 1.6-9 m long, newer darker tar with a thin sealed black edge;
//  - "tar snakes": shiny black crack sealing wandering along some 120 m stretches, plus sealed cracks
//    across the road;
//  - potholes near the edge (rare), dark and rough; they hold water in the wet season.
// Loose stones (single-track gravel): cells with a jittered stone each; x = the nearest stone's shade
// (0..1), y = 1 inside a stone falling to 0 in the gaps between stones, z = 1 for a pale chip.
vec3 gravel_stones(vec2 p) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	vec2 hn = vec2(0.0);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 o = vec2(float(i), float(j));
			vec2 h = hash22(ip + o);
			float d = length(o + 0.15 + h * 0.7 - fp);
			if (d < d1) { d2 = d1; d1 = d; hn = h; } else if (d < d2) { d2 = d; }
		}
	}
	return vec3(hn.x, smoothstep(0.02, 0.22, d2 - d1), step(0.8, hn.y));
}

vec4 road_repairs(float u, float s, float hw, float au, float dist) {
	vec4 r = vec4(0.0);
	float cell = floor(s / 46.0);
	vec2 h1 = hash22(vec2(cell, 7.31));
	vec2 h2 = hash22(vec2(cell, 19.7));
	if (h1.x < 0.38) {
		float c = (cell + 0.2 + 0.6 * h1.y) * 46.0;
		float len = mix(1.6, 9.0, h2.x);
		float u0, u1;
		if (h2.y < 0.45) {            // one lane
			u0 = h2.y < 0.22 ? -hw + 0.25 : 0.05;
			u1 = h2.y < 0.22 ? -0.05 : hw - 0.25;
		} else if (h2.y < 0.8) {      // a strip across the road (a pipe or cable trench)
			u0 = -hw + 0.1;
			u1 = hw - 0.1;
			len = mix(0.7, 1.4, h2.x);
		} else {                      // a small square by the edge (a utility cover dig)
			float sd = h1.y < 0.5 ? -1.0 : 1.0;
			u0 = sd < 0.0 ? -hw + 0.3 : hw - 1.6;
			u1 = u0 + 1.3;
			len = 1.3;
		}
		float ds = abs(s - c) - len * 0.5;
		float du = max(u0 - u, u - u1);
		float d = max(ds, du);                  // < 0 inside the patch
		if (d < 0.0) {
			r.x = max(r.x, 0.26 + 0.08 * h1.y);
		}
		float band = 1.0 - smoothstep(0.02, 0.05, abs(d));
		r.y = max(r.y, band * (1.0 - smoothstep(60.0, 120.0, dist)));
	}
	// tar snakes on some stretches
	float st = floor(s / 120.0);
	vec2 h3 = hash22(vec2(st, 3.3));
	if (h3.x < 0.45 && dist < 90.0) {
		float wig = texture(noise_tex, vec2(u * 0.35 + h3.y * 9.0, s * 0.045)).r;
		float wig2 = texture(noise_tex, vec2(u * 0.6 + 5.1, s * 0.07 + h3.y * 3.0)).r;
		float line = 1.0 - smoothstep(0.004, 0.012, abs(wig - 0.5));
		float line2 = 1.0 - smoothstep(0.004, 0.011, abs(wig2 - 0.5));
		float keep = smoothstep(0.35, 0.6, texture(noise_tex, vec2(s * 0.013 + h3.y, u * 0.05)).r);
		// transverse sealed cracks every few metres
		float tc = fract(s / mix(3.5, 7.0, h3.y) + (texture(noise_tex, vec2(u * 0.4, s * 0.02)).r - 0.5) * 0.12);
		float trans = (1.0 - smoothstep(0.003, 0.009, abs(tc - 0.5) * mix(3.5, 7.0, h3.y) / 7.0)) * step(0.5, h3.y);
		r.y = max(r.y, max(max(line, line2) * keep, trans * 0.85) * (1.0 - smoothstep(45.0, 90.0, dist)));
	}
	// potholes near the edge
	float pc = floor(s / 23.0);
	vec2 h4 = hash22(vec2(pc, 41.9));
	if (h4.x < 0.07) {
		float side = h4.y < 0.5 ? -1.0 : 1.0;
		vec2 c = vec2(side * (hw - 0.35 - 0.4 * h4.y), (pc + 0.5) * 23.0);
		vec2 q = vec2(u, s) - c;
		float rr = mix(0.18, 0.42, fract(h4.y * 7.3));
		float wob = (texture(noise_tex, vec2(u, s) * 1.7).r - 0.5) * 0.12;
		float e = length(q * vec2(1.0, 0.75)) - rr + wob;
		r.z = 1.0 - smoothstep(-0.02, 0.02, e);
		r.x = max(r.x, (1.0 - smoothstep(0.0, 0.08, e)) * 0.15);   // a darker ring of loose stuff round it
	}
	return r;
}


vec3 road_px(vec2 us, float layer, float k) {
	vec3 uv = vec3(us / 3.0, layer);
#ifdef LOW_POWER
	// Low power mode (Settings.low()): the tile's exact texel near by, its mipmapped read where the grid has gone, both
	// only in the band between (as terrain.gdshader px_layer_lp)
	if (k > 0.996) {
		return textureLod(road_arr, uv, 0.0).rgb;
	}
	vec3 lp_m = texture(road_arr, uv).rgb;
	if (k < 0.004) {
		return lp_m;
	}
	return mix(lp_m, textureLod(road_arr, uv, 0.0).rgb, k);
#else
	return mix(texture(road_arr, uv).rgb, textureLod(road_arr, uv, 0.0).rgb, k);
#endif
}

// Old road works (surface 5): x = the tile layer of the reinstatement here (0 = none), y = 1 on its sealed
// edge. A service trench runs along the road for whole 70 m stretches (60% of them), and every 13 m of road
// has up to two patches: a lane's width, a narrow trench across, or a small square (a cover dig), each in
// repair tarmac, the newest near black, the oldest bleached.
vec2 road_works(float u, float s, float hw) {
	vec2 r = vec2(0.0);
	vec2 ht = hash22(vec2(floor(s / 70.0), 5.7));
	if (ht.x < 0.6) {
		float d = abs(u - (ht.y - 0.5) * 1.3 * hw) - (0.22 + 0.25 * ht.x);
		if (d < 0.0) {
			r = vec2(6.0, step(-0.045, d));
		}
	}
	float cell = floor(s / 13.0);
	for (int k = 0; k < 2; k++) {
		vec2 h1 = hash22(vec2(cell, 3.1 + float(k) * 17.0));
		vec2 h2 = hash22(vec2(cell, 9.4 + float(k) * 29.0));
		if (h1.x < 0.7) {
			float len = mix(1.4, 5.5, h2.x);
			float u0 = -hw + 0.2;
			float u1 = -0.05;
			if (h2.y > 0.85) {
				u0 = (h1.y - 0.5) * 1.5 * hw - 0.55;
				u1 = u0 + 1.1;
				len = 1.1;
			} else if (h2.y > 0.7) {
				u1 = hw - 0.2;
				len = mix(0.6, 1.3, h2.x);
			} else if (h2.y > 0.35) {
				u0 = 0.05;
				u1 = hw - 0.2;
			}
			float d = max(abs(s - (cell + 0.25 + 0.5 * h1.y) * 13.0) - len * 0.5, max(u0 - u, u - u1));
			if (d < 0.0) {
				r = vec2(h1.y < 0.4 ? 7.0 : (h1.y < 0.8 ? 6.0 : 5.0), step(-0.045, d));
			}
		}
	}
	return r;
}

// What lies in an edge's band: 1 bare earth, 2 dark wet mud, 3 loose stone.
vec3 edge_col(int kind, vec2 us, float k, float n) {
	if (!use_road_arr) {
		return kind == 3 ? vec3(0.5, 0.47, 0.42) : vec3(0.3, 0.25, 0.19) * (kind == 2 ? 0.6 : 1.0);
	}
	if (kind == 3) {
		return road_px(us, 4.0, k) * 0.92;
	}
	vec3 d = road_px(us + vec2(0.9, 1.7), 3.0, k);
	return kind == 2 ? d * vec3(0.5, 0.45, 0.4) * (0.75 + 0.5 * n) : d * 0.8;
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sec = VERTEX;
}

// HD-2D "realistic pixel textures" (owner, 28 Nov 2026): the road photo read on the texel grid, each
// texel the average of the photo over the ground it covers (eu = one texel across, in strip u).
vec3 strip_px(vec2 uv, float eu, float k) {
#ifdef LOW_POWER
	if (pixel_ppm > 0.0 && k > 0.996) {
		return textureGrad(strip_tex, uv, vec2(eu, 0.0), vec2(0.0, 1.0 / (pixel_ppm * strip_len))).rgb;
	}
#endif
	vec3 smooth_c = texture(strip_tex, uv).rgb;
	if (pixel_ppm <= 0.0) {
		return smooth_c;
	}
	return mix(smooth_c, textureGrad(strip_tex, uv, vec2(eu, 0.0), vec2(0.0, 1.0 / (pixel_ppm * strip_len))).rgb, k);
}

// How far a point on the ribbon's edge lies inside a side road's mouth on its side (owner, 9 Dec 2026: "really look
// at the road markings and layouts"): 1 between the mouth's corners (edge_tex, the edge line's breaks), easing to 0
// over MOUTH_NEAT_FADE beyond them. The ragged edge and its earth / mud / gravel band lay right across the mouth, in
// front of the side road's tarmac; the edge runs straight there now.
const float MOUTH_NEAT_FADE = 1.5;
float mouth_neat(float s, float u) {
	if (!use_edge_tex || marks_w <= 0) {
		return 0.0;
	}
	float fi = s / spacing;
	int i0 = int(fi);
	float f0 = fract(fi);
	float best = 1e6;
	for (int k = -1; k <= 1; k++) {
		int i = i0 + k;
		if (i < 0) {
			continue;
		}
		vec4 m = texelFetch(edge_tex, ivec2(i % marks_w, i / marks_w), 0);
		float a = u < 0.0 ? m.r : m.b;
		float b = u < 0.0 ? m.g : m.a;
		if (b > a) {
			best = min(best, max(max(float(k) + a - f0, f0 - float(k) - b), 0.0) * spacing);
		}
	}
	return 1.0 - smoothstep(0.0, MOUTH_NEAT_FADE, best);
}

void fragment() {
	bool box = mode == 2;
	bool bverge = box && box_verge > 0.5;
	// Inside the revealed corridor a junction box replaces the ribbon / mouths under it; outside it
	// (the holo void) the plain dark ribbon shows and the box doesn't (it was a black slab there).
	bool revealed = reveal_sdf(v_world) <= 0.0;
	if (box ? !revealed : (revealed && in_jbox(v_sec))) {
		discard;
	}
	bool arm = mode == 1;
	float u = UV.x;
	float s = UV.y;
	float hw = arm ? arm_hw : UV2.x;
	float surf = arm ? arm_surf : UV2.y;
	if (box) {
		// A junction box: plain carriageway everywhere (its kerbs are pavement meshes, its paint is
		// street_xings.gd's), textured in world space so it matches the roads running into it.
		u = v_world.x;
		s = v_world.z;
		hw = bverge ? 1.0 : 1.0e7;      // never a verge, wherever in the world it is (unless it is the verge band)
		surf = 0.0;
	}
	// HD-2D: the surface is painted on a texel grid along (s) and across (u) the road
	float pk = px_k(vec2(u, s));
	vec2 pcell = px_cell(vec2(u, s));
	vec2 pus = px_snap(vec2(u, s), pk);
	u = pus.x;
	s = pus.y;
	// world_origin: journeys. In a box: which side of world x = 0 (the right lane's offset, the gutters), and the 3 m
	// tarmac tiles' coordinates with the origin's share
	float su = box ? u + world_origin.x : u;
	vec2 us_t = vec2(u, s) + (box ? mod(world_origin, 3.0) : vec2(0.0));
	float skirt = arm ? COLOR.r : 0.0;
	float au = abs(u);
	if (bverge) {
		au = hw + COLOR.g * 2.6;     // as far out from the edge as the band is from the box's kerb
	}
	float dist = length(v_world - CAMERA_POSITION_WORLD);
	if (arm) {
		// Side roads end cleanly (no dithered fade: the ground showed through as specks of grass).
		// Gravel / dirt tracks get a tarmac apron across the mouth, carrying the give-way line.
		if (surf > 0.5 && UV2.x < 5.0 + (texture(noise_tex, vec2(u * 0.4, s * 0.3)).r - 0.5) * 1.6) {
			surf = 0.0;
		}
	}
	float rsdf = reveal_sdf(v_world);
	float ufw = fwidth(u);
	// VR materialise front: road voxels that haven't arrived stay the dark holographic ribbon.
	vec2 rv_m = rsdf > 0.0 ? vec2(0.0) : reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		// Beyond the corridor: a dark ribbon with glowing edges leading the way.
		if (au > hw + 0.25 || skirt > 0.01) {
			discard;
		}
		float fade = 1.0 - smoothstep(150.0, 3000.0, dist);
		float fw = max(ufw * 1.5, 0.04);
		float edge = 1.0 - min(abs(au - (hw - 0.1)) / fw, 1.0);
		float pulse = 0.6 + 0.4 * sin(s * 0.08 - TIME * 3.0);
		ALBEDO = vec3(0.012, 0.014, 0.018);
		ROUGHNESS = 0.35;
		SPECULAR = 0.5;
		// No markings out here: just the glowing outline of the road.
		EMISSION = reveal_color.rgb * ((edge * 3.2 * pulse + 0.03) * fade + rv_m.y);
	} else {
		float n1 = texture(noise_tex, vec2(u * 0.08, s * 0.02) + box_us(vec2(0.08, 0.02))).r;
		float n2 = texture(noise_tex, vec2(u * 0.9, s * 0.35) + box_us(vec2(0.9, 0.35))).r;
		float n3 = texture(noise_tex, vec2(u * 3.1, s * 2.7) + box_us(vec2(3.1, 2.7))).r;
		// A ragged tarmac edge (owner, 3 Dec 2026: "make the transition from road to grass less perfect"): outside
		// towns the edge is eaten back by up to ~0.25 m - it wanders over ~10 m, is nibbled over a metre or two,
		// breaks away more on some stretches, and crumbles texel by texel; the verge's worn earth lip fills the bite.
		float hwv = hw;
		// 1 inside a side road's mouth on this side, easing out beyond its corners (mouth_neat): no ragged edge, edge
		// band, swept gravel or mud across the mouth there
		float mneat = mode == 0 ? mouth_neat(s, u) : 0.0;
		// Town streets carry double yellow lines OR a white edge line, never both (owner, 3 Dec 2026: "have double
		// yellows and white lines, one or the other, can be varied"): by the stretch's random number (style_tex B),
		// 68% of stretches yellows, the rest white.
		float town_f = 0.0;
		bool yellows = true;
		if (mode == 0 && style_w > 0) {
			int li = int(s / spacing);
			yellows = texelFetch(style_tex, ivec2(li % style_w, li / style_w), 0).b >= 0.32;
		}
		int ekind = 1;
		float eband = 0.0;
		if (mode == 0 && edge_w2 > 0) {
			float efi = s / spacing;
			int e0 = int(efi);
			vec4 ea = texelFetch(edge_tex2, ivec2(e0 % edge_w2, e0 / edge_w2), 0);
			vec4 eb2 = texelFetch(edge_tex2, ivec2((e0 + 1) % edge_w2, (e0 + 1) / edge_w2), 0);
			ekind = int((u < 0.0 ? ea.r : ea.b) * 255.0 + 0.5);
			eband = mix(u < 0.0 ? ea.g : ea.a, u < 0.0 ? eb2.g : eb2.a, fract(efi)) * 2.0;
		}
		if (mode == 0 && pixel_ppm > 0.0) {
			float town_e = 0.0;
			if (season_w > 0) {
				int ti = int(s / spacing);
				town_e = texelFetch(season_tex, ivec2(ti % season_w, ti / season_w), 0).a;
				town_f = town_e;
			}
			float side_o = u < 0.0 ? 0.0 : 0.41;
			float wob = texture(noise_tex, vec2(s * 0.09 + side_o, 0.27 + side_o)).r;
			float wob2 = texture(noise_tex, vec2(s * 0.43 + side_o, 0.71 - side_o)).r;
			float bite = smoothstep(0.55, 0.75, texture(noise_tex, vec2(s * 0.031 + side_o, 0.5)).r);
			// (neat edges stay straight; rough ones are broken back half as far again)
			hwv = hw - (wob * 0.11 + wob2 * 0.07 + bite * 0.12 * wob2 + (px_hash(pcell + 71.0) - 0.5) * 0.09 * pk) * (1.0 - town_e)
				* (ekind == 0 ? 0.0 : (ekind == 1 ? 1.5 : 0.8));
			hwv = mix(hwv, hw, mneat);
		}
		vec3 col;
		float rough = 0.85;
		vec4 repair = vec4(0.0);
		if (arm ? skirt > 0.02 : au > hwv) {
			// Verge: grass right up to the tarmac, with only a thin worn lip at the edge.
			float t = arm ? smoothstep(0.0, 0.3, skirt + (n2 - 0.5) * 0.25) : smoothstep(hw + 0.02, hw + 0.3, au + (n2 - 0.5) * 0.3);
			col = mix(vec3(0.33, 0.29, 0.22), verge_color, t) * (0.8 + 0.4 * n2);
			if (use_strip && !arm && (!box || bverge)) {
				// The road texture's gravel shoulder and grass, fading to the terrain's verge colour.
				float vt = clamp((au - hw) / 1.35, 0.0, 1.0);
				vec3 sv = strip_px(vec2(mix(STRIP_VERGE, 0.004, vt), s / strip_len + (su > 0.0 ? 0.37 : 0.0) + box_s(1.0 / strip_len)), 0.06 / max(pixel_ppm, 1.0), pk);
				col = mix(sv, col, smoothstep(0.5, 1.0, vt));
			}
			if (verge_hd) {
				float vl = dot(col, vec3(0.30, 0.59, 0.11));
				col = mix(col, mix(vec3(vl), col, 0.65) * vec3(0.62, 0.6, 0.55), t);
			}
			if (mode == 0 && ekind > 0 && pixel_ppm > 0.0) {
				// the edge's band before the grass: a ragged lip of earth (rough), mud, or a gravel shoulder
				float eo = au - hwv;
				float bw = ekind == 1 ? 0.3 * (0.35 + 1.3 * n1) : eband;
				float rag = px_hash(pcell + 83.0);
				float g = mix(clamp(1.2 - eo / max(bw, 0.01), 0.0, 1.0), step(eo, bw * (0.7 + 0.55 * rag * rag)), pk);
				col = mix(col, edge_col(ekind, vec2(u, s), pk, n2), g * step(0.02, bw));
			}
		} else if (surf < 0.5) {
			vec3 base = asphalt_color;
#ifdef LOW_POWER
			if (!(use_road_arr && pixel_ppm > 0.0)) {      // (low power: the stretch's own surface below replaces all of this)
#endif
			if (use_strip) {
				// The road texture's lane, centre (0) to edge (1), the right lane mirrored and offset.
				float lane = clamp(au / max(hw, 0.5), 0.0, 1.0);
				if (box) {
					// the lane texture mirrored every 3.5 m in world space (world_origin: journeys - the mirror is even, so
					// shifting u by the origin's share of its 7 m period keeps it where it was)
					lane = 1.0 - abs(1.0 - mod(abs(u + mod(world_origin.x, 7.0)) / 3.5, 2.0));
				} else if (arm) {
					// A side road's mouth flares wider than the arm: carry the lane texture on across the
					// flare, mirrored at each lane width. Clamped, the corner wedges were one column of
					// the texture smeared into stripes (owner: "inside corners of side roads look rough").
					lane = 1.0 - abs(1.0 - mod(au / max(hw, 0.5), 2.0));
				}
				base = strip_px(vec2(mix(STRIP_LANE1, STRIP_LANE0, lane), s / strip_len + (su > 0.0 ? 0.37 : 0.0) + box_s(1.0 / strip_len)),
					abs(STRIP_LANE1 - STRIP_LANE0) / (max(pixel_ppm, 1.0) * max(hw, 0.5)), pk) * (pixel_ppm > 0.0 ? 1.25 : 1.0);
				if (pixel_ppm > 0.0 && use_asphalt_tex) {
					// HD-2D: the pixel-art tarmac tile (3 m = 72 texels), read texel by texel along / across the road
					vec2 auv = us_t / 3.0;
					base = mix(texture(asphalt_tex, auv).rgb, textureLod(asphalt_tex, auv, 0.0).rgb, pk);
				}
			} else {
				if (use_asphalt_tex) {
					base = texture(asphalt_tex, us_t / 3.0).rgb;
				} else {
					base *= 0.8 + 0.35 * n3 + 0.15 * n2;
				}
				// Patch repairs and polished wheel tracks (the road texture has its own).
				float track = exp(-pow((au - hw * 0.5) / 0.35, 2.0));
				base *= 1.0 + track * 0.08;
			}
#ifdef LOW_POWER
			}
#endif
			// the stretch's own surface
			bool styled = use_road_arr && pixel_ppm > 0.0;
			int style = 0;
			float sjoin = 0.0;
			if (styled && mode == 0 && style_w > 0) {
				int si = int(s / spacing);
				vec4 sv = texelFetch(style_tex, ivec2(si % style_w, si / style_w), 0);
				style = int(sv.r * 255.0 + 0.5);
				sjoin = step(0.5, sv.g) * step(fract(s / spacing) * spacing, 0.085);
			} else if (styled && (box || (arm && arm_boxed > 0.5))) {
				style = int(box_style + 0.5);
			}
			if (styled) {
				base = road_px(us_t, style == 1 ? 1.0 : (style == 2 ? 2.0 : (style == 3 ? 3.0 : (style == 6 ? 5.0 : 0.0))), pk);
			}
			float patch = smoothstep(0.62, 0.66, texture(noise_tex, vec2(u * 0.05 + 3.1, s * 0.008) + box_us(vec2(0.05, 0.008))).r) * (style == 1 ? 0.0 : 1.0);
			// HD-2D (R1 review: the tarmac read as brown camouflage): the pixel-art tile carries the grain, so the
			// wear is only faint and broad here: big patches 7% darker (was 18%), the wheel tracks polished 5% lighter
			// (stepped texel by texel, as u is snapped), repairs two thirds as dark
			bool px_road = pixel_ppm > 0.0 && use_asphalt_tex;
			base *= 1.0 - patch * (px_road ? 0.07 : 0.18);
			if (px_road && !box) {
				base *= 1.0 + 0.05 * exp(-pow((au - hw * 0.5) / 0.45, 2.0));
			}
			if (style == 5) {
				vec2 rw = road_works(u, s, hw);
				if (rw.x > 0.5) {
					base = road_px(vec2(u, s) + vec2(1.31, 0.77) * rw.x, rw.x, pk);
				}
				base = mix(base, vec3(0.03, 0.03, 0.034), rw.y * 0.8 * (0.35 + 0.65 * pk));
			}
			if (style == 6 && dist < 90.0) {
				// old faded tarmac: open cracks wandering along and across it
				float c1 = texture(noise_tex, vec2(u * 0.31 + 2.3, s * 0.052) + box_us(vec2(0.31, 0.052))).r;
				float c2 = texture(noise_tex, vec2(u * 0.07 + 6.1, s * 0.19) + box_us(vec2(0.07, 0.19))).r;
				float crack = max(1.0 - smoothstep(0.004, 0.011, abs(c1 - 0.5)), (1.0 - smoothstep(0.003, 0.008, abs(c2 - 0.47)))
					* smoothstep(0.4, 0.6, texture(noise_tex, vec2(s * 0.011 + box_s(0.011), 0.37)).r));
				base = mix(base, base * 0.5, crack * (1.0 - smoothstep(45.0, 90.0, dist)));
			}
			if (!box && style != 1 && style != 3) {
				repair = road_repairs(u, s, hw, au, dist);
				base *= 1.0 - repair.x * (px_road ? 0.65 : 1.0);
				base = mix(base, vec3(0.025, 0.025, 0.028), repair.y * 0.85);      // sealant
				base = mix(base, base * 0.35 + vec3(0.02, 0.018, 0.016), repair.z); // pothole
			}
			// Narrow & rough country lanes: heavy loose gravel and grit swept thickly along both edges,
			// piled down the central crown between the darker worn wheel tracks, and scattered across
			// the rough surface dressing. Strongest on single-track lanes (hw < 2.5 m), tapering off by 3.25 m.
			float st_gravel = 0.0;
			float single_t = (box || arm) ? 0.0 : 1.0 - smoothstep(2.15, 2.65, hw);
			float rough_lane = (box || arm) ? 0.0 : 1.0 - smoothstep(2.55, 3.25, hw);
			float st = max(single_t, rough_lane * 0.68) * ((style == 1 || style == 3) ? 0.0 : 1.0);
			if (st > 0.0) {
				float wt = exp(-pow((au - hw * 0.5) / max(hw * 0.16, 0.22), 2.0));   // the wheel tracks
				float edge_g = smoothstep(hw - (1.05 + 0.35 * single_t) - n2 * 0.42, hw - 0.10, au) * (1.0 - mneat);
				float mid_g = (1.0 - smoothstep(0.18, 0.58 + n1 * 0.36, au)) * (0.55 + 0.45 * single_t);
				float scatter_g = smoothstep(0.46, 0.74, texture(noise_tex, vec2(u * 1.45 + 3.7, s * 0.38)).r) * (0.42 + 0.35 * single_t);
				float patchy = smoothstep(0.20, 0.65, texture(noise_tex, vec2(u * 0.6 + 7.3, s * 0.11)).r);
				float g = clamp(max(max(edge_g * (0.80 + 0.20 * patchy), mid_g * (0.65 + 0.35 * patchy)), scatter_g) * (1.0 - wt * 0.72), 0.0, 1.0);
				// round stones of two sizes (~2.5 and ~5 cm) at random places, dark gaps between; an
				// average colour further off (single stones shimmer under a pixel)
				float near = 1.0 - smoothstep(14.0, 34.0, dist);
				vec3 gs = vec3(0.5, 0.7, 0.0);
				vec3 gb = vec3(0.5, 0.7, 0.0);
				if (near > 0.0) {
					gs = gravel_stones(vec2(u, s) / 0.032);
					gb = gravel_stones(vec2(u, s) / 0.062 + 17.3);
				}
				float big = step(0.48, texture(noise_tex, vec2(u * 2.3, s * 1.9)).r);
				vec3 st3 = mix(gs, gb, big);
				vec3 grav_near = gravel_color * mix(0.62, 1.38, st3.x) * mix(0.45, 1.05, st3.y);
				vec3 grav = mix(gravel_color * 0.90, grav_near, near) * (0.85 + 0.3 * n3);
				// the rest: rough surface dressing with pale loose stone chips pressed in, darker in the tracks
				vec3 dressed = mix(base, gravel_color * 1.18 + vec3(0.04, 0.036, 0.03), (gs.z * gs.y * near * 0.85 + (1.0 - near) * 0.18) * (0.55 + 0.45 * single_t));
				vec3 lane_col = mix(dressed, base * 0.82, wt * 0.58);
				base = mix(base, mix(lane_col, grav, g), st);
				st_gravel = g * st;
			}
				if (styled && mode == 0 && (style == 4 || style == 2 || style == 3)) {
				// loose gravel swept to the edges: solid at the edge, scattering inwards texel by texel
				// (wide on "gravel edges", a thin line on gravelly tarmac and dirt lanes)
				float ed = hw - au;
				float nw = texture(noise_tex, vec2(s * 0.021 + (u < 0.0 ? 0.0 : 0.37), 0.13)).r;
				float wid = style == 4 ? mix(0.5, 1.5, nw) : mix(0.1, 0.42, nw);
				float rag = px_hash(pcell + 11.0);
				float g = mix(clamp(1.0 - ed / (wid * 0.8), 0.0, 1.0), step(ed, wid * (0.3 + 0.95 * rag * rag)), pk) * (1.0 - mneat);
				if (style == 4) {
					g = max(g, step(0.988, px_hash(pcell + 23.0)) * pk);     // stray stones kicked across the road
				}
				base = mix(base, road_px(vec2(u, s), 4.0, pk), g);
				st_gravel = max(st_gravel, g);
			}
			if (style == 3) {
				// a dirt and gravel lane: the wheel tracks packed darker, loose stone and a strip of grass
				// (in patches) along the crown between them
				float wt = exp(-pow((au - hw * 0.5) / max(hw * 0.17, 0.24), 2.0));
				base *= 1.0 - 0.13 * wt;
				float hh = px_hash(pcell + 31.0);
				float crown_g = (1.0 - smoothstep(0.25, 0.7 + 0.3 * n1, au)) * 0.5;
				base = mix(base, road_px(vec2(u, s), 4.0, pk), mix(crown_g, step(1.0 - crown_g, hh), pk));
				float grassy = (1.0 - smoothstep(0.16, 0.42 + 0.3 * n2, au)) * smoothstep(0.3, 0.42, texture(noise_tex, vec2(s * 0.017, 0.61)).r) * 0.85;
				float gh = px_hash(pcell + 47.0);
				base = mix(base, verge_color * (verge_hd ? 0.62 : 0.85) * (0.75 + 0.5 * px_hash(pcell + 53.0)), mix(grassy * 0.7, step(1.0 - grassy, gh), pk));
				st_gravel = max(st_gravel, 0.8);
			}
			base = mix(base, vec3(0.03, 0.03, 0.034), sjoin * 0.75 * (style == 3 ? 0.0 : 1.0));
			if (mode == 0 && ekind >= 2 && eband > 0.05) {
				// mud / stones carried a little way onto the tarmac
				float rg = px_hash(pcell + 91.0);
				float sp = step(hwv - au, (ekind == 2 ? 0.55 : 0.4) * rg * rg * rg) * pk * (1.0 - mneat);
				base = mix(base, edge_col(ekind, vec2(u, s), pk, n2), sp * 0.9);
				st_gravel = max(st_gravel, sp);
			}
			col = base;
			// Markings (fade out in the distance to avoid shimmer).
			float fade = 1.0 - smoothstep(250.0, 600.0, dist);
			float paint = 0.0;
			if (box) {
				paint = 0.0;
			} else if (arm) {
				// UK minor road at a give-way junction.
				float dm = UV2.x;
				float um = UV2.y;
				if (arm_give_way > 0.5) {
					// Double broken give-way line along the main road's edge.
					// It runs from the arm's centre line right to the corner of the mouth (the mouth flares
					// wider than the arm; the tarmac's own edge ends the line at the kerb). It used to stop
					// at the arm's own lane width, metres short of the corner. The other half of the mouth
					// gets the broken edge-of-carriageway line (0.6 m marks, 0.3 m gaps) to its corner.
					float lines = step(0.15, dm) * step(dm, 0.35) + step(0.65, dm) * step(dm, 0.85);
					float dashes = step(fract(um / 0.9), 0.62);
					float lane = (hw > 2.7) ? step(0.0, u) : 1.0;
					paint = max(paint, lines * dashes * lane);
					if (hw > 2.7 && u < 0.0) {
						paint = max(paint, step(0.15, dm) * step(dm, 0.30) * step(fract(um / 0.9), 0.667));
					}
					// Give-way triangle (outline) in the approach lane: base towards the junction, point towards the
					// approaching driver, so it reads like the sign (TSRGD diagram 1023). It was the other way round
					// (owner, 6 Dec 2026: "give way signs point wrong way").
					float tl = s - (arm_gw_s + 9.0);
					if (hw > 2.2 && tl > 0.0 && tl < 3.75) {
						float half_w = 0.75 * (1.0 - tl / 3.75);
						float lu = abs(u - hw * 0.5);
						if (lu < half_w && (lu > half_w - 0.17 || tl < 0.17)) {
							paint = 1.0;
						}
					}
				}
				// Centre line: 4 m dashes with 5 m gaps.
				if (hw > 2.7 && dm > 1.2) {
					paint = max(paint, step(au, 0.06) * step(fract(s / 9.0), 0.44));
				}
				// Main-road continuation arm: carry solid white edge lines & cat's eyes past the junction.
				if (arm_major > 0.5 && arm_give_way < 0.5 && dm > 0.6) {
					if (hw > 3.1) {
						paint = max(paint, step(hw - 0.40, au) * step(au, hw - 0.25));
					}
					if (hw > 2.7 && au < 0.07 && abs(fract(s / 18.0) - 0.7) * 18.0 < 0.07) {
						col = vec3(0.10, 0.10, 0.10);
						paint = max(paint, step(au, 0.035) * step(abs(fract(s / 18.0) - 0.7) * 18.0, 0.035) * 0.9);
					}
				}
			} else {
				vec4 mk = vec4(0.0);
				float rc = 3.0;
				if (marks_w > 0) {
					int i = int(s / spacing);
					ivec2 mp = ivec2(i % marks_w, i / marks_w);
					mk = texelFetch(marks_tex, mp, 0);
					if (use_class_tex) {
						rc = floor(texelFetch(class_tex, mp, 0).r * 4.0 + 0.5);
					}
				}
				// Edge line, broken across side roads' mouths.
				float no_edge = (u < 0.0) ? mk.r : mk.g;
				if (use_edge_tex && marks_w > 0) {
					int ei = int(s / spacing);
					vec4 eb = texelFetch(edge_tex, ivec2(ei % marks_w, ei / marks_w), 0);
					float fs = fract(s / spacing);
					no_edge = (u < 0.0) ? step(eb.r, fs) * step(fs, eb.g) : step(eb.b, fs) * step(fs, eb.a);
				}
				// Edge lines on B-roads and A-roads only (rc >= 3, hw > 3.35 m).
				bool white_edge = town_f > 0.5 ? (!yellows && hw > 2.6) : (rc >= 2.5 && hw > 3.35);
				float edge_line = (white_edge && no_edge < 0.5) ? (step(hw - 0.42, au) * step(au, hw - 0.27)) : 0.0;
				// Centre line on local/tertiary, B-roads and A-roads only (rc >= 2); residential side streets have none.
				float dash = (mk.b > 0.5) ? step(fract(s / 9.0), 0.67) : step(fract(s / 9.0), 0.38);
				float centre = (rc >= 1.5 && hw > 2.7) ? step(au, 0.06) * dash : 0.0;
				paint = max(edge_line, centre);
				// A crossing's zig-zag area (street_xings.gd paints those): no edge or centre line.
				if (mk.a > 0.5) {
					paint = 0.0;
				}
				// Cat's eyes on B-roads and A-roads only (rc >= 3): never on residential side streets.
				if (mk.a < 0.5 && rc >= 2.5 && hw > 3.2 && au < 0.07 && abs(fract(s / 18.0) - 0.7) * 18.0 < 0.07) {
					col = vec3(0.10, 0.10, 0.10);
					paint = max(paint, step(au, 0.035) * step(abs(fract(s / 18.0) - 0.7) * 18.0, 0.035) * 0.9);
				}
			}
			// (new tarmac: fresh unworn paint; old faded: a third of it worn away; dirt lanes: none)
			paint *= fade * (pixel_ppm > 0.0 ? (px_hash(pcell + 5.0) > (style == 1 ? -1.0 : (style == 6 ? 0.3 : 0.06)) ? 1.0 : 0.4) : 0.75 + 0.25 * n3);
			if (!arm && !box && town_f>0.5) {
				float block = floor(s/27.0);
				float wear = px_hash(floor(vec2(u,s)*7.0));
				paint *= 0.79 + 0.2*wear;
				float seams = abs(mod(s,27.0)-5.0-16.0*px_hash(vec2(block,2.0)));
				float kerb = hw-au;
				if (kerb>0.18 && kerb<1.42 && seams<0.92+0.06*wear && px_hash(vec2(block,sign(u)))<0.54) {
					float edge = min(min(kerb-0.18,1.42-kerb),0.96-seams);
					col *= mix(1.0,edge<0.06 ? 0.43 : 0.72+0.11*wear,1.0-smoothstep(22.0,70.0,dist));
				}
			}
			paint *= style == 3 ? 0.0 : 1.0;
			col = mix(col, vec3(0.85, 0.85, 0.80), paint);
			rough = mix(0.82, 0.6, paint);
			rough = mix(rough, 0.32, repair.y);      // tar sealant has a sheen
			rough = mix(rough, 0.97, repair.z);
			rough = mix(rough, 0.95, st_gravel);     // loose gravel on single track
			// Darker band at the very edge where gravel collects.
			if (!box) {
				col *= mix(0.85, 1.0, smoothstep(hw, hw - 0.15, au));
			}
		} else if (surf < 1.5) {
			col = gravel_color * (0.72 + 0.45 * n3 + 0.2 * n2);
			float g_near = 1.0 - smoothstep(14.0, 36.0, dist);
			if (g_near > 0.0) {
				vec3 gs = gravel_stones(vec2(u, s) / 0.036);
				vec3 gb = gravel_stones(vec2(u, s) / 0.072 + 11.7);
				float big = step(0.45, texture(noise_tex, vec2(u * 2.1, s * 1.7)).r);
				vec3 st3 = mix(gs, gb, big);
				vec3 stones = gravel_color * mix(0.58, 1.42, st3.x) * mix(0.42, 1.08, st3.y);
				col = mix(col, stones, g_near * 0.82);
			}
			float track = exp(-pow((au - hw * 0.55) / 0.32, 2.0));
			col *= 1.0 - track * 0.16;
			// Paler loose gravel heaped along the centre crown and edges of a rough track
			float crown = hw < 2.6 ? smoothstep(0.45, 0.1, au + (n2 - 0.5) * 0.3) : 0.0;
			col = mix(col, col * 1.14, crown);
			rough = 0.96;
		} else {
			vec2 p = vec2(u, s) * vec2(5.5, 4.5);
			vec2 ip = floor(p + vec2(floor(p.y) * 0.5, 0.0));
			vec2 fp = fract(p + vec2(floor(p.y) * 0.5, 0.0));
			float edge = min(min(fp.x, 1.0 - fp.x), min(fp.y, 1.0 - fp.y));
			col = vec3(0.42, 0.40, 0.38) * (0.75 + 0.4 * hash22(ip).x) * mix(0.3, 1.0, smoothstep(0.0, 0.12, edge));
			rough = 0.7;
		}
		// ---- Seasons on the road surface ----
		float sea = mod(season + 4.0, 4.0);
		vec4 sd = vec4(0.0);
		if (mode == 0 && season_w > 0) {
			float fi = s / spacing;
			int i0 = int(fi);
			vec4 a0 = texelFetch(season_tex, ivec2(i0 % season_w, i0 / season_w), 0);
			vec4 a1 = texelFetch(season_tex, ivec2((i0 + 1) % season_w, (i0 + 1) / season_w), 0);
			sd = mix(a0, a1, fract(fi));
		}
		float woods = (u < 0.0) ? sd.r : sd.g;
		float spec = 0.35;
		float wtrack = exp(-pow((au - hw * 0.5) / 0.45, 2.0));          // the wheel tracks
		bool tarmac = bverge ? false : (box || (arm ? skirt < 0.02 : au < hw));
		if (pixel_ppm > 0.0 && mode == 0 && sd.a > 0.5 && au < hw && surf < 0.5 && yellows) {
			// HD-2D British street: double yellow lines along both kerbs in built-up streets - broken across
			// side roads' mouths like the edge line (owner, 2 Dec 2026: "double yellow lines and white lines
			// at road side that dont break for junction markings"), and not inside a crossing's zig-zags.
			float ey = hw - au;
			float no_y = 0.0;
			if (marks_w > 0) {
				int yi = int(s / spacing);
				ivec2 ymp = ivec2(yi % marks_w, yi / marks_w);
				vec4 ymk = texelFetch(marks_tex, ymp, 0);
				no_y = max((u < 0.0) ? ymk.r : ymk.g, ymk.a);
				if (use_edge_tex) {
					vec4 yeb = texelFetch(edge_tex, ymp, 0);
					float yfs = fract(s / spacing);
					no_y = max((u < 0.0) ? step(yeb.r, yfs) * step(yfs, yeb.g) : step(yeb.b, yfs) * step(yfs, yeb.a), ymk.a);
				}
			}
			if (no_y < 0.5 && ((ey > 0.09 && ey < 0.18) || (ey > 0.27 && ey < 0.36))) {
				col = mix(col, vec3(0.76, 0.51, 0.048), px_hash(pcell + 2.0) > 0.105 ? 0.88 : 0.35);
			}
		}
		if (drains && pixel_ppm > 0.0 && mode == 0 && sd.a > 0.5 && au < hw && surf < 0.5) {
			// Gully gratings in built-up streets (owner, 3 Dec 2026, with a photo of a square cast-iron grating set
			// flush in the tarmac at the edge line: "add drains in urban and subruban areas"). One every 13 m of
			// street, alternate sides, a few metres either way; 11 x 11 texels (46 cm at 24 / m): a dark sealed
			// joint, an iron rim, then two columns of four slots between bars. It interrupts the yellow lines as in
			// the photo. Not across side roads' mouths or in a crossing's zig-zags.
			float dc = floor(s / 13.0);
			vec2 dh = hash22(vec2(dc, 61.3));
			float dctr = (floor(((dc + 0.5) * 13.0 + (dh.x - 0.5) * 6.0) * pixel_ppm) + 0.5) / pixel_ppm;
			bool dleft = mod(dc, 2.0) < 0.5;
			float dj = floor((s - dctr) * pixel_ppm + 5.5);
			float di = floor((hw - 0.10 - au) * pixel_ppm);
			if (dleft == (u < 0.0) && dj >= 0.0 && dj <= 10.0 && di >= 0.0 && di <= 10.0) {
				float clear = 1.0;
				if (marks_w > 0) {
					int gi = int(dctr / spacing);
					vec4 gm = texelFetch(marks_tex, ivec2(gi % marks_w, gi / marks_w), 0);
					float gmouth = dleft ? gm.r : gm.g;
					if (use_edge_tex) {
						// (the per-sample flags are coarse: the exact breaks are in edge_tex, from < to = a mouth here)
						vec4 ge = texelFetch(edge_tex, ivec2(gi % marks_w, gi / marks_w), 0);
						gmouth = dleft ? step(ge.r, ge.g - 0.001) : step(ge.b, ge.a - 0.001);
					}
					clear = 1.0 - step(0.5, max(gmouth, gm.a));
				}
				if (clear > 0.5) {
					vec3 gcol = vec3(0.022, 0.022, 0.026);                          // the sealed joint round it
					float grough = 0.6;
					if (di >= 1.0 && di <= 9.0 && dj >= 1.0 && dj <= 9.0) {
						bool rim = di == 1.0 || di == 9.0 || dj == 1.0 || dj == 9.0;
						bool bar = di == 5.0 || mod(dj, 2.0) > 0.5;
						if (rim || bar) {
							// cast iron, a touch of rust, the rim and alternate bars catching the light
							gcol = vec3(0.17, 0.155, 0.145) * (rim ? 1.25 : (mod(dj, 4.0) > 2.5 ? 1.1 : 0.9)) * (0.9 + 0.2 * px_hash(pcell + 19.0));
							grough = 0.45;
						} else {
							gcol = vec3(0.006, 0.006, 0.008);                           // a slot: the dark below
							grough = 0.9;
						}
					}
					col = mix(mix(col, vec3(0.07, 0.066, 0.062), 0.8), gcol, pk);
					rough = mix(rough, grough, pk);
				}
			}
		}
		// Autumn leaves in the woods (owner: "in autumn i want leaves on the road when in wooded areas"):
		// from late September, thickest Oct-Nov, browning and sodden into December, gone by January.
		// They drift to the edges and the verge, the tyres keep the wheel tracks clearer, and they lie in
		// patches. Whole leaves come and go with the density (the texture's alpha is a rank per leaf).
		float leafy = smoothstep(1.9, 2.25, sea) * (1.0 - smoothstep(2.95, 3.3, sea));
		float sodden = smoothstep(2.55, 3.05, sea);
		if (use_leaf_tex && leafy > 0.0) {
			float edge_bias = smoothstep(hw * 0.2, hw + 0.15, au);
			// (world_origin: journeys - the noise, the leaves and the turned second layer take the origin's share)
			float patchn = texture(noise_tex, wo_f(v_world.xz, 0.045) + vec2(2.7, 8.1)).r;
			float dens = clamp(woods * leafy * (0.22 + 0.78 * edge_bias) * (1.0 - 0.7 * wtrack * (1.0 - edge_bias))
				* (0.45 + 1.1 * patchn), 0.0, 1.0);
			vec2 lp = v_world.xz / leaf_m;
			vec4 l1 = texture(leaf_tex, wo_uv(v_world.xz, leaf_m));
			mat2 lrot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
			vec4 l2 = texture(leaf_tex, lrot * lp * 1.27 + vec2(0.31, 0.57) + fract(lrot * (world_origin / leaf_m) * 1.27));
			float thr = 1.0 - dens * 0.85;
			float m1 = step(thr, l1.a) * step(0.03, l1.a);
			float m2 = step(thr + 0.3, l2.a) * step(0.03, l2.a);    // a second layer where they lie thick
			vec3 lc = mix(l2.rgb, l1.rgb, m1);
			float lm = max(m1, m2);
			lc = mix(lc, lc * vec3(0.5, 0.4, 0.32), sodden * 0.75);     // brown and sodden later on
			// Far away the per-leaf test shimmers (mipmaps blur the ranks): blend in their average instead.
			float far_k = smoothstep(18.0, 45.0, dist);
			vec3 avg = mix(vec3(0.36, 0.15, 0.05), vec3(0.17, 0.08, 0.03), sodden * 0.75);
			vec3 near_c = mix(col, lc, lm);
			vec3 far_c = mix(col, avg, dens * 0.7);
			col = mix(near_c, far_c, far_k);
			rough = mix(rough, 0.8, mix(lm, dens * 0.7, far_k));
		}
		// Winter (owner: "i want wet road with puddles and standing water in winter"): from late November
		// to the end of February the road is wet (darker, with a sheen), puddles lie in patches, along the
		// kerb and in the gutters, and dips in the road fill right across with standing water.
		float wet = max(smoothstep(2.75, 3.05, sea) * (1.0 - smoothstep(3.85, 3.98, sea)), wetness);
		if (wet > 0.0) {
			// Puddles run as channels along the edges, in the gutter (owner: "make the puddles run along
			// the edges of the road rather than the middle, like channels near the gutter. at random
			// intervals"): each side switches on and off in stretches (a 1D noise along the road, read
			// on a slanted path through the texture so it doesn't repeat), the width varies along it
			// (0.25-0.9 m, wider in dips and on town streets) with a ragged inner edge. Only a deep dip
			// still fills right across.
			float pool = (mode == 0) ? sd.b : 0.35;
			// (world_origin: journeys - box: su and box_s; world x / z noise: wo_f)
			float side_k = (su < 0.0) ? 0.0 : 0.53;
			float run = texture(noise_tex, vec2(s * 0.0061 + box_s(0.0061) + side_k, s * 0.0011 + box_s(0.0011) + side_k * 0.7)).r;
			float on = smoothstep(0.5, 0.55, run + pool * 0.25 + sd.a * 0.06);
			float wid = mix(0.25, 0.9, texture(noise_tex, vec2(s * 0.029 + box_s(0.029) + side_k, s * 0.004 + box_s(0.004) + 0.71)).r)
				* (0.7 + 0.5 * pool + 0.2 * sd.a);
			float edge_d = hw - au;                                   // metres in from the edge
			float wob = (texture(noise_tex, wo_f(v_world.xz, 0.35) + vec2(0.7, 4.4)).r - 0.5) * 0.3;
			float chan_d = edge_d + wob - wid;                         // < 0 inside the channel
			float channel = on * (1.0 - smoothstep(-0.03, 0.03, chan_d)) * step(-0.02, edge_d);
			float pn = texture(noise_tex, wo_f(v_world.xz, 0.09) + vec2(7.3, 1.9)).r;
			float across = smoothstep(0.8, 0.84, pool + (pn - 0.5) * 0.35);
			float puddle = max(max(channel, across), repair.z) * wet * ((tarmac && !box) ? 1.0 : 0.0);
			float damp_edge = max(on * (1.0 - smoothstep(0.0, 0.25, chan_d)) * step(-0.02, edge_d),
				smoothstep(0.7, 0.8, pool + (pn - 0.5) * 0.35)) * wet;  // darker wet rim
			col *= mix(1.0, tarmac ? 0.6 : 0.78, wet);
			col *= 1.0 - damp_edge * 0.25;
			rough = mix(rough, tarmac ? 0.5 : 0.7, wet);          // damp, not glassy: the puddles stand out
			col = mix(col, col * 0.18 + vec3(0.003, 0.004, 0.006), puddle);
			rough = mix(rough, 0.0, puddle);                     // still water: a mirror
			spec = mix(mix(spec, 0.4, wet), 0.75, puddle);
		}
		// Winter snow drifts along road shoulders / kerb edges (keeping main tyre tracks & centre clear!)
		float r_wk = winter_snow_factor(sea);
		if (r_wk > 0.001) {
			float sh_n = ws_noise(v_world.xz * 0.55 + vec2(1.7, 6.3));
			float shoulder_w = mix(0.28, 0.78, sh_n);
			float edge_snow = 1.0 - smoothstep(shoulder_w * 0.45, shoulder_w, max(hw - au, 0.0));
			// Extra snow accumulation on grass verges outside the tarmac (au > hw)
			float verge_snow = smoothstep(hw - 0.05, hw + 0.12, au);
			// Light wind-blown snow dusting between tyre tracks on country lanes
			float mid_dust = (1.0 - wtrack) * smoothstep(0.55, 0.88, sh_n) * (1.0 - sd.a * 0.65) * 0.28;
			float r_sn = r_wk * clamp(max(max(edge_snow * 0.88, verge_snow * 0.94), mid_dust), 0.0, 0.94);
			if (r_sn > 0.001) {
				col = mix(col, ws_snow_color(v_world, 1.0), r_sn);
				rough = mix(rough, 0.72, r_sn);
				spec = mix(spec, 0.30, r_sn);
			}
		}
		ALBEDO = px_quant_d(col, pcell, pk, 24.0, 0.1);    // (finer steps: 9 flattened the dark tarmac's grain)
		ROUGHNESS = rough;
		SPECULAR = spec;
		EMISSION = reveal_color.rgb * rv_m.y * 1.2;
	}
}

