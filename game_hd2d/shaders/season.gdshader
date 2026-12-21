shader_type spatial;
render_mode cull_disabled, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// The seasonal vegetation kit (tools/blender/vegetation_kit.py; owner, 15 Nov 2026: "change in
// seasons mode"). One atlas (assets/textures/vegetation_atlas.png) for every model; UV2.x says what a
// face is, UV2.y is a random number per leaf cluster / stone. The global `season` runs 0 spring,
// 1 summer, 2 autumn, 3 winter (4 = spring again); each plant is offset a little (from where it
// stands) so a wood doesn't change in lockstep.
//   broadleaf / birch / hawthorn: young green -> deep green -> yellow, orange, red -> leaves fall, the
//     card shows bare twigs; hawthorn blossoms white in May and keeps red haws into winter
//   bramble: semi-evergreen, purple-red in autumn, blackberries late summer
//   holly: evergreen, glossy, red berries in winter;  conifers: evergreen
//   bark and stone: their own colour; moss on stone; frost and snow on top in winter

global uniform float season;
uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool whole_instance = true;

varying vec3 v_world;
varying float v_gate;
varying float v_ly;
varying float v_kind;
varying float v_rnd;
varying float v_inst;
varying vec3 v_tint;

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_ly = VERTEX.y;
	v_kind = UV2.x;
	v_rnd = UV2.y;
	v_inst = h21(wo_cell(MODEL_MATRIX[3].xz, 0.25));      // (world_origin: journeys)
	v_tint = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	v_gate = whole_instance ? reveal_sdf(MODEL_MATRIX[3].xyz) : -1e6;
	if (v_gate > 0.0 || reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

float bell(float x, float c, float w) {
	float d = abs(x - c);
	return 1.0 - smoothstep(w * 0.5, w, d);
}

void fragment() {
	float rsdf = whole_instance ? v_gate : reveal_sdf(v_world);
	vec2 rv_m = whole_instance ? reveal_build(rsdf, v_ly) : reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	int kind = int(round(v_kind));
	// a hedge's solid core (UV2.x 9): coloured like hawthorn through the seasons, but never cut out
	bool core = kind == 9;
	if (core) {
		kind = 4;
	}
	float r = v_rnd;
	float s = mod(season + (v_inst - 0.5) * 0.14 + 4.0, 4.0);
	vec2 p = UV * 512.0;
	vec2 dx = dFdx(p);
	vec2 dy = dFdy(p);
	vec2 uv = pixel_ppm > 0.0 ? px_aa_point(p, dx, dy) / 512.0 : UV;
	vec4 tex = textureGrad(atlas, uv, dx / 512.0, dy / 512.0);
	vec3 col = tex.rgb;
	float thr = 0.5;
	float rough = 0.85;
	bool leafy = (kind == 1 || kind == 4 || kind == 5 || kind == 6 || kind == 7 || kind == 2) && !core;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// the leaf textures are grey: their brightness (hedges sit in full sun along the road: dimmer)
	// a card on the small-leaf hedge part of the atlas (hedgerows and bushes, whatever the species)
	bool hedge_card = uv.x > 0.5 && uv.y > 0.75;
	float lum = tex.r * (hedge_card ? 0.75 : 1.15);
	if (core) {
		// the leaf texture's holes read as deep shade inside the hedge
		lum = mix(0.22, tex.r * 0.75, tex.a);
	}

	if (kind == 1 || kind == 4 || kind == 5) {
		// deciduous
		float early = kind == 5 ? -0.12 : 0.0;
		float leaf_out = 0.04 + r * 0.22 + early;
		float drop = 2.6 + r * 0.42 + early;
		bool leaves = s >= leaf_out && s < drop;
		vec3 young = vec3(0.60, 0.72, 0.26);
		vec3 summer = kind == 4 ? vec3(0.22, 0.38, 0.11) : vec3(0.25, 0.41, 0.13);
		vec3 green = s < 1.0 ? mix(young, summer, smoothstep(0.15, 0.9, s)) : mix(summer, summer * vec3(1.05, 0.92, 0.85), smoothstep(1.2, 2.0, s));
		float pick = fract(r * 7.31 + v_inst);
		vec3 autumn = kind == 5 ? vec3(0.86, 0.68, 0.14) : kind == 4 ? vec3(0.62, 0.16, 0.07)
			: pick < 0.4 ? vec3(0.74, 0.60, 0.13) : pick < 0.75 ? vec3(0.72, 0.36, 0.08) : vec3(0.48, 0.24, 0.10);
		float turn = 2.0 + r * 0.45 + early;
		col = mix(green, autumn, smoothstep(turn, turn + 0.35, s)) * lum;
		col *= mix(vec3(1.0), v_tint * 1.15, 0.5);
		thr = 0.45 + 0.35 * smoothstep(drop - 0.3, drop, s) + 0.4 * (1.0 - smoothstep(leaf_out, leaf_out + 0.3, s));
		if (!leaves && hedge_card) {
			// a bare hawthorn hedge is a dense mass of dull brown twigs: the leaf card's shape, thinned
			col = vec3(0.075, 0.055, 0.040) * (0.7 + 0.6 * lum);   // linear colour (dark twiggy brown)
			thr = 0.72;
		} else if (!leaves) {
			// bare tree: the same card shows twigs
			tex = textureGrad(atlas, uv + vec2(0.5, 0.0), dx / 512.0, dy / 512.0);
			col = tex.rgb;
			// only some cards carry twigs (every card's crossed planes read as starbursts)
			thr = r < 0.45 ? 0.5 : 1.1;
		}
		if (kind == 4) {
			// May blossom, red haws from late summer into winter
			vec2 cell = floor(uv * vec2(260.0, 520.0));
			float dotm = step(0.80, h21(cell)) * step(0.5, tex.a);
			col = mix(col, vec3(0.96, 0.94, 0.90), dotm * bell(s, 0.68, 0.3) * float(leaves));
			float haw = step(0.96, h21(cell + 17.0)) * step(0.5, tex.a);
			col = mix(col, vec3(0.32, 0.02, 0.015), haw * smoothstep(1.9, 2.2, s) * (1.0 - smoothstep(3.6, 3.8, s)));
		}
	} else if (kind == 6) {
		// bramble: keeps most leaves; reddens in autumn; blackberries
		vec3 g = vec3(0.20, 0.33, 0.12);
		col = mix(g, vec3(0.30, 0.13, 0.11), smoothstep(2.2, 2.8, s) * (1.0 - smoothstep(3.7, 3.95, s))) * lum;
		thr = 0.5 + 0.2 * smoothstep(2.8, 3.2, s) * (1.0 - smoothstep(3.8, 3.99, s));
		vec2 cell = floor(uv * vec2(260.0, 520.0));
		float b = step(0.9, h21(cell + 5.0)) * step(0.5, tex.a);
		col = mix(col, mix(vec3(0.5, 0.05, 0.08), vec3(0.05, 0.03, 0.06), smoothstep(1.7, 2.1, s)), b * bell(s, 2.0, 0.6));
	} else if (kind == 7) {
		// holly: evergreen, glossy, red berries in winter
		col = vec3(0.09, 0.20, 0.07) * lum;
		rough = 0.35;
		vec2 cell = floor(uv * vec2(260.0, 520.0));
		float b = step(0.9, h21(cell + 9.0)) * step(0.5, tex.a);
		col = mix(col, vec3(0.75, 0.05, 0.04), b * max(smoothstep(2.6, 3.0, s), 1.0 - smoothstep(0.1, 0.4, s)));
	} else if (kind == 2) {
		col = vec3(0.13, 0.24, 0.10) * lum * (s > 3.0 ? 0.9 : 1.0) * mix(vec3(1.0), v_tint * 1.15, 0.4);
	} else if (kind == 3) {
		col = tex.rgb * (0.85 + 0.3 * r);
		float moss = smoothstep(0.3, 0.8, wn.y) * smoothstep(0.45, 0.8, h21(wo_texel(v_world.xz, 6.0) + r));   // (world_origin)
		col = mix(col, vec3(0.20, 0.30, 0.10) * (0.8 + 0.4 * r), moss * (0.35 + 0.15 * bell(s, 0.2, 1.4)));
	}
	// frost and snow on top in winter
	float w = winter_snow_factor(season);
	float up = smoothstep(0.30, 0.78, wn.y);
	if (w > 0.001) {
		vec3 s_col = ws_snow_color(v_world, wn.y);
		if (kind == 3) {
			col = mix(col, s_col, w * up * 0.92);
		} else if (kind == 0 || kind == 8) {
			col = mix(col, s_col, w * smoothstep(0.45, 0.88, wn.y) * 0.78);
		} else if (kind == 2 || kind == 7 || kind == 6 || core) {
			col = mix(col, s_col, w * smoothstep(0.40, 0.85, wn.y) * 0.82);
		} else {
			col = mix(col, s_col, w * smoothstep(0.50, 0.90, wn.y) * 0.65);
		}
	}
	if (leafy) {
		ALPHA = tex.a;
		ALPHA_SCISSOR_THRESHOLD = thr;
		if (!FRONT_FACING) {
			NORMAL = -NORMAL;
		}
		BACKLIGHT = col * 0.35;
	}
	// Hedge / bush cards all face up into the sun with nothing shading them: darker overall, and
	// darker still lower down and inside (a cheap occlusion from the model-space height, 0..1 for the
	// stretched hedge pieces, metres for bushes).
	if (hedge_card) {
		float hgt = whole_instance ? clamp(v_ly / 1.8, 0.0, 1.0) : clamp(v_ly, 0.0, 1.0);
		col *= 0.55 * (0.45 + 0.55 * hgt);
	}
	ALBEDO = px_quant(col, floor(p), 1.0 - px_aa_fade(dx, dy));
	// Leaf cards have their normals bent up and out of the crown, so the sky's Fresnel reflection hit
	// them at grazing angles and washed hedges out to pastel: leaves are almost unreflective.
	ROUGHNESS = leafy ? 1.0 : rough;
	SPECULAR = kind == 7 ? 0.25 : (leafy ? 0.04 : 0.3);
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
