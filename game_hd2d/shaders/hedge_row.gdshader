shader_type spatial;
render_mode cull_disabled, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// Continuous hedges (game/scripts/hedge_rows.gd; owner, 15 Nov 2026: "start again with hedges and
// hedgerows, it should be a solid seamless bush, instead it just looks individual blocks with gaps").
// Two kinds of surface in one mesh (UV2.x: 0..1 = the solid core, 1..2 = a leaf card; the fraction
// is a random number per card):
//   core  the hedge's body swept along the whole run: opaque, the leaf texture tiled over it in
//         metres (UV), its gaps drawn as deep shade, so there is never a hole or a seam
//   card  leaf clusters lying on the surface, cut out of the same texture with a ragged edge, so the
//         outline is leafy rather than a smooth tube
// Both are pushed in and out along their normal by world-space noise (vertex shader), the same
// noise wherever a run is cut into pieces, chunks or tiles, so the bulges carry on across them.
// UV2.y = height up the hedge (0 foot .. 1 top) for shading; COLOR.rgb = per-run brightness,
// COLOR.a = bulge amplitude / 0.5 m. The global `season` (0 spring .. 3 winter) colours it as a mixed
// hawthorn hedgerow with patches of hazel, field maple and holly (evergreen = privet garden hedges).

global uniform float season;
uniform sampler2D leaves : filter_linear_mipmap_anisotropic, repeat_enable;   // tools/make_hedge_texture.py
uniform bool evergreen = false;
uniform float tile_m = 0.9;          // metres of hedge per texture repeat
uniform float card_tile = 0.42;      // a card shows this much of the texture
uniform sampler2D sprays : filter_linear_mipmap_anisotropic, repeat_disable;   // 2 x 2 sprigs (hedge_sprays.png)
uniform sampler2D clusters : filter_linear_mipmap_anisotropic, repeat_disable;  // 2 x 2 leaf clumps (hedge_clusters.png)
// Photo sprigs (tools/make_hedge_twigs.py; UV2.x 4.. = hawthorn atlas a, 5.. = hazel atlas b): 4 x 4
// sprigs in true colour, and their masks (R leaf, G that leaf's own number, B stem also under leaves),
// each mask bound twice: nearest for close up (whole leaves turn and fall), mipmapped for far away.
uniform sampler2D twigs_a : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D twigs_b : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D twig_mask_a : filter_linear_mipmap, repeat_disable;
uniform sampler2D twig_mask_b : filter_linear_mipmap, repeat_disable;
uniform sampler2D twig_mask_a_n : filter_nearest, repeat_disable;
uniform sampler2D twig_mask_b_n : filter_nearest, repeat_disable;
uniform float twig_px = 2048.0;
uniform bool twig_mode = false;      // the near mesh is photo sprigs over a dark core (hedge_rows.gd)

varying vec3 v_world;
varying float v_kind;
varying float v_rnd;
varying float v_h;
varying vec3 v_tint;
varying float v_bulge;

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float h31(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

// world_origin: journeys. Every noise here is of WORLD position, so it is value noise at the true lattice cell:
// p = the point in cells with the origin's share of a cell (wo_uv3 / wo_f3), k = its whole cells (wo_k3 / wo_kf3),
// x / z wrapped to 4096 for the hash (y never moves).
float h31w(vec3 i) {
	return h31(vec3(mod(i.x, 4096.0), i.y, mod(i.z, 4096.0)));
}

float vnoise3_k(vec3 p, vec3 k) {
	vec3 i = floor(p) + k;
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(h31w(i), h31w(i + vec3(1, 0, 0)), f.x), mix(h31w(i + vec3(0, 1, 0)), h31w(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(h31w(i + vec3(0, 0, 1)), h31w(i + vec3(1, 0, 1)), f.x), mix(h31w(i + vec3(0, 1, 1)), h31w(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

// vnoise3_k of world point p at frequencies f (x and z alike) plus a lattice offset c (the old p * f + c)
float vnoise3_w(vec3 p, vec3 f, float c) {
	vec2 o = world_origin * f.x;
	return vnoise3_k(p * f + vec3(fract(o.x), 0.0, fract(o.y)) + c, vec3(floor(o.x), 0.0, floor(o.y)));
}

// -1..1: big lumps (~2.4 m), bushes (~0.9 m) and small clumps (~0.4 m); p = a world position
float bulge(vec3 p) {
	return (vnoise3_k(wo_uv3(p, 2.4), wo_k3(2.4)) - 0.5) * 2.0 * 0.42 + (vnoise3_k(wo_uv3(p, 0.9) + 11.3, wo_k3(0.9)) - 0.5) * 2.0 * 0.40
		+ (vnoise3_k(wo_uv3(p, 0.4) - 5.7, wo_k3(0.4)) - 0.5) * 2.0 * 0.18;
}

void vertex() {
	v_kind = UV2.x;
	v_h = UV2.y;
	v_tint = COLOR.rgb;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float amp = COLOR.a * 0.5;
	// feet stay put (the bottom row is under the ground)
	float foot = smoothstep(0.0, 0.18, v_h);
	float b = bulge(wp);
	v_bulge = b;
	vec3 disp = wn * b * amp * foot;
	// tilt the normal by the bulge's slope (finite differences along two directions across the normal)
	vec3 t1 = normalize(abs(wn.y) < 0.9 ? cross(wn, vec3(0, 1, 0)) : cross(wn, vec3(1, 0, 0)));
	vec3 t2 = cross(wn, t1);
	float e = 0.25;
	float g1 = (bulge(wp + t1 * e) - b) / e * amp * foot;
	float g2 = (bulge(wp + t2 * e) - b) / e * amp * foot;
	vec3 n2 = normalize(wn - t1 * g1 - t2 * g2);
	// the hedge meshes hang off Scatter's tile nodes, which only move (no turn or scale): model space
	// differs from world space by a translation
	wp += disp;
	v_world = wp;
	VERTEX += disp;
	NORMAL = n2;
	v_rnd = fract(UV2.x);
	if ((UV2.x >= 2.0 && UV2.x < 3.0) || UV2.x >= 4.0) {
		// sprigs sway in the wind, the tip (UV.y 0) most
		float tip = 1.0 - UV.y;
		vec3 sway = vec3(sin(TIME * 1.6 + wo_phase(wp.xz, vec2(0.7, 0.3))), 0.0, cos(TIME * 1.3 + wo_phase(wp.xz, vec2(-0.2, 0.6)))) * 0.045 * tip * tip;
		VERTEX += sway;
		v_world += sway;
	}
	if (reveal_cull_vertex(wp)) {
		VERTEX = vec3(0.0);
	}
}

float bell(float x, float c, float w) {
	return 1.0 - smoothstep(w * 0.5, w, abs(x - c));
}

// A deciduous hedge plant's leaf colour through the year (sp 0 hawthorn, 1 hazel, 2 field maple);
// amt = how much leaf is on (1 in leaf, 0 bare). In autumn each plant (a patch of a few metres)
// leans to its own colour and every leaf turns at its own time, so a turning hedge is speckled.
vec3 decid(int sp, float s, float r, float plant, float leaf_h, out float amt) {
	float leaf_out = 0.05 + r * 0.18 + (sp == 1 ? -0.06 : 0.0);
	float drop = 2.62 + r * 0.38 + (sp == 0 ? 0.08 : 0.0);
	amt = smoothstep(leaf_out - 0.05, leaf_out + 0.2, s) * (1.0 - smoothstep(drop - 0.25, drop + 0.05, s));
	vec3 young = sp == 1 ? vec3(0.40, 0.56, 0.14) : vec3(0.32, 0.50, 0.11);
	vec3 summer = sp == 1 ? vec3(0.15, 0.29, 0.06) : sp == 2 ? vec3(0.13, 0.27, 0.05) : vec3(0.095, 0.22, 0.04);
	vec3 green = s < 1.0 ? mix(young, summer, smoothstep(0.15, 0.85, s)) : mix(summer, summer * vec3(1.08, 0.95, 0.80), smoothstep(1.3, 2.0, s));
	vec3 autumn;
	if (sp == 1) {
		autumn = mix(vec3(0.62, 0.48, 0.10), vec3(0.50, 0.36, 0.08), plant);
	} else if (sp == 2) {
		autumn = mix(vec3(0.72, 0.52, 0.08), vec3(0.66, 0.30, 0.06), smoothstep(0.3, 0.7, plant));
	} else {
		// hawthorn turns a muted brownish red / ochre in a British hedge (realistic world, 16 Nov 2026:
		// the brighter rust read as a painted wall)
		autumn = mix(vec3(0.40, 0.14, 0.06), vec3(0.44, 0.26, 0.09), smoothstep(0.25, 0.55, plant));
		autumn = mix(autumn, vec3(0.38, 0.30, 0.11), smoothstep(0.6, 0.85, plant));
	}
	autumn *= 0.85 + 0.3 * leaf_h;
	float turn = 2.0 + plant * 0.3 + (leaf_h - 0.5) * 0.55;
	return mix(green, autumn, smoothstep(turn, turn + 0.2, s));
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	bool twigc = v_kind >= 4.0;     // a photo sprig (atlas a hawthorn, 5.. = atlas b hazel)
	bool shell = !twigc && v_kind >= 3.0;     // a leaf shell: v_rnd = its depth, 0.25 innermost .. 0.98 the surface
	bool card = !shell && v_kind >= 1.0;
	bool spray = card && !twigc && v_kind >= 2.0;     // a drawn sprig (1 of 4 in the sprays atlas)
	float cam_d = length(v_world - CAMERA_POSITION_WORLD);
	if (card) {
		// a card seen edge-on smears its leaves into streaks (looking along the hedge): drop it
		vec3 gn = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
		if (abs(dot(gn, VIEW)) < (twigc ? 0.22 : 0.4)) {
			discard;
		}
	}
	// texture: the core and shells in metres (each shell its own offset), a card a patch of it
	vec2 tuv = card ? UV * (card_tile / tile_m) + vec2(v_rnd * 7.3, v_rnd * 3.1) : UV / tile_m;
	if (pixel_ppm > 0.0 && !card) {
		tuv = px_snap(UV, px_k(UV)) / tile_m;        // HD-2D: the photographed leaves read per texel
	}
	if (shell) {
		tuv += vec2(v_rnd * 3.7, v_rnd * 1.9);
	}
	vec3 tex;
	float spray_a = 0.0;
	vec4 pc = vec4(0.0);      // a photo sprig's colour and its mask
	vec3 mk = vec3(0.0);
	float tpx = 0.0;          // texels per pixel on a sprig (> 1: too far to see single leaves)
	if (twigc) {
		float cid = floor(v_rnd * 15.999);
		float mirror = step(0.5, fract(v_rnd * 37.0));
		vec2 cuv = clamp(UV, 0.004, 0.996);
		cuv.x = mix(cuv.x, 1.0 - cuv.x, mirror);
		vec2 suv = (vec2(mod(cid, 4.0), floor(cid / 4.0)) + cuv) * 0.25;
		tpx = max(length(dFdx(suv)), length(dFdy(suv))) * twig_px;
		bool hz = v_kind >= 5.0;
		if (hz) {
			pc = texture(twigs_b, suv);
			mk = tpx > 1.3 ? texture(twig_mask_b, suv).rgb : texture(twig_mask_b_n, suv).rgb;
		} else {
			pc = texture(twigs_a, suv);
			mk = tpx > 1.3 ? texture(twig_mask_a, suv).rgb : texture(twig_mask_a_n, suv).rgb;
		}
		tex = vec3(0.7 * step(0.5, mk.r), 1.0, 0.0);
		tuv = UV * 2.2 + v_rnd * 5.0;
	} else if (spray) {
		float cid = floor(v_rnd * 3.999);
		vec2 suv = vec2(mod(cid, 2.0), floor(cid / 2.0)) * 0.5 + clamp(UV, 0.004, 0.996) * 0.5;
		vec4 st = texture(sprays, suv);
		tex = vec3(st.r, st.b, st.g);     // brightness, leaf coverage, whole twig
		spray_a = st.a;
		tuv = UV * 1.7 + v_rnd * 5.0;     // for blossom / haws cells
	} else if (card) {
		// a leaf clump (like a tree crown's cards)
		float cid = floor(v_rnd * 3.999);
		vec2 cuv = vec2(mod(cid, 2.0), floor(cid / 2.0)) * 0.5 + clamp(UV, 0.004, 0.996) * 0.5;
		vec4 ct = texture(clusters, cuv);
		tex = vec3(ct.r, ct.a, ct.g);     // brightness, cut-out, twigs
		tuv = UV * 2.2 + v_rnd * 5.0;     // for blossom / haws cells
	} else {
		tex = texture(leaves, tuv).rgb;
	}
	float lum = tex.r;
	float cover = tex.g;
	float twig = tex.b;

	// which plant this bit of hedge is: mostly hawthorn, with patches (a few metres) of hazel,
	// field maple and holly, blended over a metre or two (a hard switch drew block edges); a privet
	// garden hedge is one evergreen
	float zone = vnoise3_w(v_world, vec3(0.16, 0.05, 0.16), 3.7);
	float zone2 = vnoise3_w(v_world, vec3(0.21, 0.05, 0.21), -8.1);
	float w_hz = evergreen ? 0.0 : smoothstep(0.64, 0.80, zone);
	float w_mp = evergreen ? 0.0 : 1.0 - smoothstep(0.18, 0.34, zone);
	float w_ht = clamp(1.0 - w_hz - w_mp, 0.0, 1.0);
	float w_hl = evergreen ? 0.0 : smoothstep(0.78, 0.88, zone2);
	float local = h21(wo_cell(v_world.xz, 6.0)) - 0.5;     // each stretch a little ahead or behind (world_origin: journeys)
	float s = mod(season + local * 0.14 + 4.0, 4.0);
	// per card, or smoothly varying over the core (a hash per block made square patches in autumn)
	float r = vnoise3_k(wo_uv3(v_world, 1.3) + 4.2, wo_k3(1.3));
	r = card ? mix(r, v_rnd, 0.35) : r;
	float plant = vnoise3_w(v_world, vec3(0.38, 0.3, 0.38), -2.6);
	float leaf_h = twigc ? mk.g : h21(floor(tuv * 40.0) + floor(v_rnd * 50.0));

	vec3 col;
	float leaf_amt;       // 1 in leaf, 0 bare
	if (evergreen) {
		col = vec3(0.11, 0.21, 0.07) * mix(vec3(1.0), vec3(1.05, 1.0, 0.9), smoothstep(2.9, 3.4, s) * (1.0 - smoothstep(3.8, 3.99, s)));
		leaf_amt = 1.0;
	} else {
		float a0, a1, a2;
		col = decid(0, s, r, plant, leaf_h, a0) * w_ht + decid(1, s, r, plant, leaf_h, a1) * w_hz
			+ decid(2, s, r, plant, leaf_h, a2) * w_mp;
		leaf_amt = a0 * w_ht + a1 * w_hz + a2 * w_mp;
		// holly: evergreen, glossy
		col = mix(col, vec3(0.07, 0.16, 0.05), w_hl);
		leaf_amt = mix(leaf_amt, 1.0, w_hl);
	}
	col *= mix(vec3(1.0), v_tint, 0.6) * 0.8;     // a hedge in leaf is a mid-dark green, not lime
	vec3 shade_col = vec3(0.020, 0.028, 0.012);      // deep inside the hedge (linear)
	vec3 twig_col = vec3(0.19, 0.17, 0.15);          // bare hawthorn twigs: grey-brown (was a warmer rust)
	// ivy climbing through the hedge: evergreen patches that show once the leaves are off
	float ivy = smoothstep(0.66, 0.74, vnoise3_w(v_world, vec3(0.35, 0.5, 0.35), 21.0)) * (1.0 - w_hl) * float(!evergreen);
	float thr;
	if (twigc) {
		// A photo sprig: its leaves keep their own photographed colours. The season only shifts them
		// (towards its colour for this species, each leaf at its own time) and drops whole leaves one
		// by one, leaving the stems; evergreen garden hedges and holly patches stay as they are.
		int sp = v_kind >= 5.0 ? 1 : 0;
		float amt, amt_ref;
		vec3 cs = decid(sp, s, r, plant, leaf_h, amt);
		vec3 ref = decid(sp, 1.5, r, plant, leaf_h, amt_ref);
		// ivy through the hedge: some sprigs in its patches stay dark green all year
		bool ivy_on = ivy > 0.5 && fract(v_rnd * 91.0) < 0.38;
		bool keep_all = evergreen || w_hl > 0.5 || ivy_on;
		leaf_amt = keep_all ? 1.0 : amt;
		bool is_leaf = mk.r > 0.5;
		bool leaf_on = keep_all || mk.g * 0.96 + 0.02 < amt;
		// a few dried leaves hang on after the rest have gone
		bool dried = !leaf_on && fract(mk.g * 7.31 + v_rnd * 3.0) < 0.07;
		float a_thr = mix(0.5, 0.22, smoothstep(1.0, 4.0, tpx));
		if (is_leaf && (leaf_on || dried) && pc.a >= a_thr) {
			vec3 photo = pc.rgb;
			float pl = dot(photo, vec3(0.3, 0.59, 0.11));
			// how far the season's colour is from summer's: 0 = pure photo
			float k = keep_all ? 0.0 : clamp(distance(normalize(cs + 1e-4), normalize(ref + 1e-4)) * 3.5, 0.0, 1.0);
			vec3 seasonal = cs * (pl / 0.12) * 0.55;
			col = mix(photo, seasonal, k) * mix(vec3(1.0), v_tint, 0.5);
			if (dried) {
				col = vec3(0.24, 0.15, 0.07) * (pl / 0.12);
			} else if (ivy_on && amt < 0.5) {
				col = photo * vec3(0.38, 0.55, 0.40);
			}
			col = mix(col, col * vec3(0.55, 0.75, 0.6), w_hl);          // holly: darker, bluer green
			if (evergreen) {
				col *= vec3(0.82, 0.9, 0.8);
			}
		} else if (mk.b > 0.5 && (tpx < 3.0 || leaf_amt < 0.5)) {
			col = twig_col * 0.75;
			tex.r = 0.0;
		} else {
			discard;
		}
		// the foot of a sprig is inside the hedge, in the shade of the others
		col *= mix(0.42, 1.0, smoothstep(0.85, 0.3, UV.y));
	} else if (spray) {
		// leaves take the season's colour, the twig stays brown; bare, only the twig is left
		bool bare = leaf_amt < 0.5;
		bool is_twig = bare ? twig > 0.3 : (twig > 0.5 && cover < 0.5);
		if ((bare ? twig : spray_a) < (bare ? 0.3 : 0.5)) {
			discard;
		}
		// new growth towards a sprig's tip: lighter, and coppery on hawthorn in spring and summer
		float tipk = smoothstep(0.35, 0.0, UV.y) * leaf_amt * (1.0 - smoothstep(1.8, 2.1, s)) * (1.0 - w_hl);
		vec3 fresh = mix(col * vec3(1.6, 1.5, 1.2), vec3(0.42, 0.20, 0.07), step(0.72, h21(floor(tuv * 9.0))) * w_ht);
		vec3 leafc = mix(col, fresh, tipk * 0.7);
		col = is_twig ? twig_col * (bare ? 1.0 : 0.8 + 0.6 * lum) : leafc * (0.35 + 0.9 * lum);
	} else if (card) {
		// a clump: its leaves cut out; bare, only its twigs (and any ivy) are left
		float a = cover;
		thr = 0.5;
		if (leaf_amt < 0.5) {
			a = max(twig, ivy * cover);
			thr = 0.35;
			col = mix(twig_col * (0.5 + 0.4 * lum), vec3(0.05, 0.11, 0.035) * (0.4 + 0.9 * lum), ivy * step(twig, 0.3));
		} else {
			col *= 0.25 + 1.0 * lum;
		}
		if (a < thr) {
			discard;
		}
	} else if (shell) {
		// a leaf shell: the texture's front leaves, in clumps, thinner towards the surface so you see
		// down into the layers below; far away (leaves under a pixel) it closes up into a leafy skin.
		// Bare: only the twigs of every layer are left, a see-through tangle.
		float t = v_rnd;
		float near_k = 1.0 - smoothstep(10.0, 34.0, cam_d);
		float clump = vnoise3_k(wo_uv3(v_world, 0.32) + t * 13.0, wo_k3(0.32));
		bool leaf_px = cover > mix(0.3, 0.8, near_k) && clump > mix(0.0, mix(0.10, 0.36, t), near_k);
		// leaves fall one by one
		bool on = vnoise3_k(wo_uv3(v_world, 0.06) + 7.0 + t * 5.0, wo_k3(0.06)) < leaf_amt * 1.2 - 0.1;
		bool tw = twig > 0.45 && leaf_amt < 0.9;
		float iv = ivy * step(0.8, cover) * step(0.5, clump);
		if (leaf_px && (on || w_hl > 0.5)) {
			col *= (0.30 + 0.85 * lum) * mix(0.5, 1.0, t * t);
		} else if (iv > 0.5 && leaf_amt < 0.5) {
			col = vec3(0.05, 0.11, 0.035) * (0.4 + 0.9 * lum);
		} else if (tw) {
			col = twig_col * (0.6 + 0.5 * t);
		} else {
			discard;
		}
	} else {
		// the core: leaves with dark gaps; bare, a dense brown mass of twigs over the shade
		// Behind photo sprigs (twig mode, near mesh) it is only the dark inside of the hedge and, bare,
		// a tangle of inner twigs: no ivy, dried leaves or lingering leaves painted on its smooth body
		// (that showed through the bare sprigs as a dark green slug); the sprigs carry those.
		bool inner = twig_mode && v_rnd < 0.3;
		vec3 leafy = mix(shade_col, col * (0.30 + 0.85 * lum), smoothstep(0.08, 0.25, lum));
		// a bare hedge is a dense tangle of grey-brown twigs with dim gaps, not a dark slab
		vec3 bare = mix(vec3(0.045, 0.040, 0.036), twig_col * (0.8 + 0.5 * lum), clamp(twig * 2.0, 0.0, 1.0));
		// dried leaves hang on through late autumn and winter (hawthorn, beech, oak in the hedge): the
		// photo leaves of the texture, browned, over about half the face, so it reads as a hedge, not soil
		// only the front leaves of the texture, in clumps (~a quarter of the face): the texture is
		// leaves everywhere, and taking them all made the bare hedge a solid wall again
		float dry = smoothstep(0.7, 0.82, lum) * smoothstep(0.56, 0.68, vnoise3_k(wo_uv3(v_world, 0.14) + 3.3, wo_k3(0.14)))
			* (1.0 - smoothstep(0.4, 0.8, twig)) * float(!inner);
		vec3 dry_col = mix(vec3(0.24, 0.15, 0.07), vec3(0.30, 0.22, 0.11), r) * (0.55 + 0.6 * lum);
		bare = mix(bare, dry_col, dry * 0.65);
		float ivy_c = inner ? 0.0 : ivy;
		bare = mix(bare, vec3(0.05, 0.11, 0.035) * (0.4 + 0.9 * lum), ivy_c * smoothstep(0.08, 0.25, lum));
		col = mix(bare, leafy, leaf_amt);
		// See-through when bare (owner, 16 Nov 2026: "see-through hedges"): a leafless hedge is a
		// tangle of twigs with sky and field showing through, not a solid body. As the leaves go, the
		// core keeps only its twigs, dried leaves, ivy and holly; both faces of the swept body are
		// cut the same way, so you see through the whole hedge. Near the camera only: further off the
		// twigs are finer than a pixel (the mipmap averages them out) and the hedge stays solid,
		// which is how a bare hedge reads at a distance anyway.
		float dist = length(v_world - CAMERA_POSITION_WORLD);
		float need = smoothstep(0.97, 0.6, leaf_amt) * (1.0 - smoothstep(40.0, 70.0, dist)) * 0.5;
		// while the leaves fall, each leaf (a ~6 cm noise cell) stays until its turn
		float leafkeep = step(vnoise3_k(wo_uv3(v_world, 0.06) + 7.0, wo_k3(0.06)), leaf_amt * 1.2 - 0.1) * smoothstep(0.08, 0.25, lum) * float(!inner);
		float solid = max(max(clamp(twig * 1.5, 0.0, 1.0), dry * 0.9), max(ivy_c * smoothstep(0.08, 0.25, lum), inner ? 0.0 : w_hl));
		solid = max(solid, leafkeep);
		if (need > 0.001 && solid < need) {
			discard;
		}
		if (v_rnd < 0.3) {
			col *= mix(0.75, 0.3, leaf_amt);     // behind the sprigs: the dark inside in leaf, inner twigs when bare
		}
	}
	if (!evergreen && leaf_amt > 0.5) {
		// May blossom on hawthorn, red haws from late summer into winter
		// blossom comes in sprays: clusters of florets on some branches, not an even speckle
		vec2 cell = floor(tuv * 34.0);
		float spray = smoothstep(0.5, 0.72, vnoise3_k(wo_f3(v_world, 1.7) + 6.0, wo_kf3(1.7)));
		vec2 fc = fract(tuv * 34.0) - 0.5 + (vec2(h21(cell + 3.1), h21(cell + 7.7)) - 0.5) * 0.3;
		float floret = 1.0 - smoothstep(0.22, 0.34, length(fc));        // round, not square cells
		float dotm = step(0.45, h21(cell)) * floret * step(0.45, lum) * spray;
		col = mix(col, vec3(0.90, 0.88, 0.84), dotm * bell(s, 0.68, 0.32) * w_ht);
	}
	if (!evergreen) {
		vec2 cell = floor(tuv * 90.0);
		float haw = step(0.965, h21(cell + 17.0)) * step(0.3, lum + twig);
		col = mix(col, vec3(0.30, 0.02, 0.015), haw * w_ht * smoothstep(1.9, 2.2, s) * (1.0 - smoothstep(3.6, 3.8, s)));
	}
	if (w_hl > 0.01) {
		vec2 cell = floor(tuv * 80.0);
		float b = step(0.97, h21(cell + 9.0)) * step(0.5, lum) * step(0.5, w_hl);
		col = mix(col, vec3(0.62, 0.04, 0.03), b * max(smoothstep(2.6, 3.0, s), 1.0 - smoothstep(0.1, 0.4, s)));
	}
	// lower down and inside the hedge is darker (cheap occlusion), lumps that bulge out a little lighter
	col *= twigc ? 0.72 + 0.28 * smoothstep(0.0, 0.7, v_h) : 0.50 + 0.50 * smoothstep(0.0, 0.85, v_h);
	// hollows between the clumps are deep shade, the clumps standing out catch the light
	col *= mix(card ? 0.6 : (shell ? 0.62 : 0.45), card ? 1.1 : 1.12, smoothstep(-0.65, 0.65, v_bulge));
	// frost on top in winter
	float w = smoothstep(3.0, 3.25, s) * (1.0 - smoothstep(3.8, 3.97, s));
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	col = mix(col, vec3(0.45, 0.48, 0.52), w * smoothstep(0.7, 0.98, abs(wn.y)) * (card ? 0.08 : 0.0));
	// clumps of leaves catch the light at their own angles: tilt the normal by small-scale noise, so
	// the core doesn't shade like a smooth tube
	vec3 vn = NORMAL;
	vec3 q = wo_uv3(v_world, 0.22);
	vec3 kq = wo_k3(0.22);
	vec3 jit = vec3(vnoise3_k(q, kq), vnoise3_k(q + 17.1, kq), vnoise3_k(q - 9.4, kq)) - 0.5;
	vn = normalize(vn + (VIEW_MATRIX * vec4(jit, 0.0)).xyz * (card ? 0.35 : 1.1));
	// Godot flips NORMAL on back faces of a double-sided mesh; these normals are authored to point
	// out of the hedge whichever side a triangle shows, so undo that
	if (!FRONT_FACING) {
		vn = -vn;
	}
	if (pixel_ppm > 0.0) {
		col = px_quant(col, px_cell(UV), px_k(UV));
	}
	NORMAL = vn;
	ALBEDO = col;
	ROUGHNESS = mix(1.0, 0.45, w_hl);
	SPECULAR = mix(0.04, 0.2, w_hl);
	BACKLIGHT = card ? col * 0.25 : col * 0.08;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
