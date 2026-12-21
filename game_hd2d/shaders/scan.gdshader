shader_type spatial;
render_mode cull_disabled, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// Generic PBR shader for imported glTF models (scans, Sketchfab...) so they follow the world style.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool use_albedo_tex = false;
uniform bool use_normal_tex = false;
uniform bool use_rough_tex = false;
uniform float roughness = 0.8;
uniform float alpha_cut = 0.0;   // > 0: alpha scissor (leaves)
uniform bool painted_grid = false;
uniform float px_texels = 160.0;  // HD-2D: texels across the model's texture (its painted resolution)
uniform bool whole_instance = true;   // false for wall sections (sliced at the reveal edge)
// Cut-out leaf cards (low-poly trees and bushes): normals bent outwards from the canopy centre so
// the crossed cards light like a rounded crown, with some light coming through the leaves.
uniform bool foliage = false;
// House models: a slight tint per house from the instance colour (sRGB; builder scatter._emit_model).
uniform bool instance_tint = false;
// Seasons on drop-in tree models (owner, 15 Nov 2026): 1 = deciduous leaves (spring green, autumn
// colours, thinning and falling in winter), 0 = no change (conifers, everything else).
uniform int season_kind = 0;
global uniform float season;
// Night glow map (tools/make_window_glow.py, <model>_glow.png): R / G = window glass in two groups,
// each lit or dark per building at night; B = always lit, showing the texture (shop front, sign).
uniform sampler2D glow_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_glow = false;
global uniform float night;
varying float v_inst_h;

varying vec3 v_world;
varying vec3 v_wn;
varying vec3 v_tint;
varying float v_gate;
varying float v_ly;   // height in the model's own space (0..1 for trees, plants, props)

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_ly = VERTEX.y;
	v_inst_h = fract(sin(dot(wo_cell(MODEL_MATRIX[3].xz, 0.25), vec2(12.9898, 78.233))) * 43758.5453);   // (world_origin: journeys)
	// COLOR = vertex colour x MultiMesh instance colour; the converted house GLBs have no vertex colours.
	v_tint = instance_tint ? pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2)) : vec3(1.0);
	if (foliage) {
		// Models are normalised to height 1 standing on the origin; the trunk keeps its own normals.
		vec3 outward = normalize(VERTEX - vec3(0.0, 0.35, 0.0));   // a little below mid-crown: biased up to the sky
		NORMAL = normalize(mix(NORMAL, outward, 0.8 * smoothstep(0.1, 0.3, VERTEX.y)));
	}
	v_gate = whole_instance ? reveal_sdf(MODEL_MATRIX[3].xyz) : -1e6;
	if (v_gate > 0.0 || reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	float rsdf = whole_instance ? v_gate : reveal_sdf(v_world);
	// VR materialise: models build up from the ground; wall/hedge sections assemble voxel by voxel.
	float rv_aa = length(fwidth(v_world));
	vec2 rv_m = whole_instance ? reveal_build(rsdf, v_ly) : reveal_materialise(v_world, rsdf, rv_aa);
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec4 c = albedo_color;
	float pk = 0.0;
	vec2 pcell = vec2(0.0);
	if (use_albedo_tex) {
		if (painted_grid && pixel_ppm > 0.0) {
			// Read the actual painted grid, including non-square signs and leaf cards.
			vec2 size = vec2(textureSize(albedo_tex, 0));
			vec2 p = UV * size;
			vec2 dx = dFdx(p);
			vec2 dy = dFdy(p);
			c *= textureGrad(albedo_tex, px_aa_point(p, dx, dy) / size, dx / size, dy / size);
		} else if (pixel_ppm > 0.0) {
			// HD-2D: the model's texture read on a coarse grid, each texel the average of what it covers
			float ptx = alpha_cut > 0.0 ? px_texels * 0.5 : px_texels;      // leaves: bigger clusters of pixels
			vec2 fw = fwidth(UV) * ptx;
			pk = 1.0 - smoothstep(0.7, 1.15, max(fw.x, fw.y));
			pcell = floor(UV * ptx);
			float lod = log2(max(float(textureSize(albedo_tex, 0).x) / ptx, 1.0));
			c *= mix(texture(albedo_tex, UV), textureLod(albedo_tex, (pcell + 0.5) / ptx, lod), pk);
		} else {
			c *= texture(albedo_tex, UV);
		}
	} else if (pixel_ppm > 0.0) {
		// Untextured metalwork and lamp posts: small flecks in the paint.
		vec2 plane = vec2(v_world.x + v_world.z, v_world.y);
		pcell = px_cell(plane);
		pk = px_k(plane);
		c.rgb *= 1.0 + pk * (floor(px_hash(pcell) * 4.0) - 1.5) * 0.055;
	}
	float cut = alpha_cut;
	if (season_kind == 1 && alpha_cut > 0.0) {
		// each tree a little early or late; leaves within it by a texture-space hash
		float s = mod(season + (v_inst_h - 0.5) * 0.16 + 4.0, 4.0);
		float lh = fract(sin(dot(floor(UV * 24.0), vec2(41.3, 289.1))) * 43758.5453);
		float lum = dot(c.rgb, vec3(0.30, 0.59, 0.11));
		float pick = fract(v_inst_h * 7.31);
		// summer (owner: "greener for summer"): a rich, saturated green
		float summer = smoothstep(0.7, 1.1, s) * (1.0 - smoothstep(1.9, 2.2, s));
		c.rgb = mix(c.rgb, vec3(0.16, 0.42, 0.08) * lum * 2.6, 0.55 * summer);
		// spring: fresh yellow-green, and blossom on some trees (owner: "hints of blossom")
		float spring = 1.0 - smoothstep(0.35, 0.95, s);
		c.rgb = mix(c.rgb, vec3(0.62, 0.80, 0.22) * lum * 2.4, 0.65 * spring);
		float bloom = step(0.86, lh) * step(pick, 0.45) * smoothstep(0.15, 0.3, s) * (1.0 - smoothstep(0.65, 0.85, s));
		vec3 petal = fract(v_inst_h * 3.7) < 0.5 ? vec3(0.95, 0.93, 0.88) : vec3(0.95, 0.66, 0.74);
		c.rgb = mix(c.rgb, petal * (0.75 + 0.5 * lum), bloom);
		// autumn (owner: "more orange and red"): orange, red, amber and russet trees, leaf by leaf
		vec3 au = pick < 0.35 ? vec3(0.95, 0.36, 0.04) : pick < 0.6 ? vec3(0.80, 0.10, 0.03)
			: pick < 0.82 ? vec3(0.90, 0.62, 0.06) : vec3(0.62, 0.20, 0.05);
		float turn = smoothstep(1.95 + lh * 0.35, 2.25 + lh * 0.35, s) * (1.0 - smoothstep(3.95, 4.0, s));
		c.rgb = mix(c.rgb, au * (0.35 + lum * 2.4), turn);
		// leaf fall from late autumn, all gone in winter, back from early spring
		float fallen = s >= 2.0 ? smoothstep(2.55 + lh * 0.4, 2.65 + lh * 0.4, s)
			: 1.0 - smoothstep(0.05 + lh * 0.3, 0.15 + lh * 0.3, s);
		if (fallen > 0.5) {
			discard;
		}
	}
	if (season_kind == 2) {
		// moor heather (models.gd, seasons 5 Dec 2026): purple only in flower, late July to mid September; out of it the
		// flower heads are russet brown and the plant a little duller through the winter
		float s = mod(season + (v_inst_h - 0.5) * 0.16 + 4.0, 4.0);
		float bloom = smoothstep(1.55, 1.7, s) * (1.0 - smoothstep(2.15, 2.35, s));
		float lum = dot(c.rgb, vec3(0.30, 0.59, 0.11));
		if (c.b > c.g * 1.05 && c.r > c.g * 1.05) {
			c.rgb = mix(vec3(lum) * vec3(1.08, 0.8, 0.6) * 0.85, c.rgb, bloom);
		}
		float wk = max(smoothstep(2.6, 3.05, s), 1.0 - smoothstep(0.05, 0.35, s));
		c.rgb = mix(c.rgb, vec3(lum) * vec3(1.15, 0.95, 0.75), 0.3 * wk) * (1.0 - 0.1 * wk);
	}
	if (alpha_cut > 0.0) {
		ALPHA = c.a;
		ALPHA_SCISSOR_THRESHOLD = cut;
	}
	vec3 out_alb = px_quant(c.rgb * v_tint, pcell, pk);
	float out_rough = roughness * (use_rough_tex ? texture(rough_tex, UV).g : 1.0);
	float out_spec = 0.4;
	// Winter snow sitting on the tops of all 3D custom assets (bus stops, phone boxes, post boxes, bins,
	// benches, bales, tractors, churches, boulders, hedges, conifers, heather, etc.)
	float sc_wk = winter_snow_factor(season);
	if (sc_wk > 0.001) {
		vec3 sw = normalize(v_wn);
		float min_u = foliage ? 0.35 : 0.48;
		float sc_sn = ws_top_mask(v_world, sw.y, min_u, min_u + 0.28, season) * (foliage ? 0.85 : 0.92);
		if (sc_sn > 0.001) {
			out_alb = mix(out_alb, ws_snow_color(v_world, max(sw.y, 0.55)), sc_sn);
			out_rough = mix(out_rough, 0.72, sc_sn);
			out_spec = mix(out_spec, 0.30, sc_sn);
		}
	}
	ALBEDO = out_alb;
	if (foliage) {
		// Two-sided cards: the renderer flips back-face normals; keep the rounded outward normal.
		if (!FRONT_FACING) {
			NORMAL = -NORMAL;
		}
		BACKLIGHT = c.rgb * 0.35;
	}
	ROUGHNESS = out_rough;
	SPECULAR = out_spec;
	if (use_normal_tex && pixel_ppm <= 0.0) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
	}
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
	if (use_glow) {
		vec3 g = texture(glow_tex, UV).rgb;
		// Glass: by day a darker, glossier pane; at night a warm lit room behind it (each group of
		// windows on or off per building; a few with only the blue of a television).
		float glass = max(g.r, g.g);
		float on_a = step(fract(v_inst_h * 13.7), 0.62);
		float on_b = step(fract(v_inst_h * 29.3), 0.5);
		float lit = (g.r * on_a + g.g * on_b) * night;
		float lum = dot(c.rgb, vec3(0.30, 0.59, 0.11));
		vec3 lamp = fract(v_inst_h * 5.1) > 0.88 ? vec3(0.35, 0.45, 0.8) * 0.5 : vec3(1.0, 0.68, 0.36);
		ALBEDO = mix(ALBEDO, ALBEDO * 0.45, glass * (1.0 - 0.5 * night));
		ROUGHNESS = mix(ROUGHNESS, 0.08, glass);
		SPECULAR = mix(SPECULAR, 0.6, glass);
		EMISSION += lamp * (0.2 + 0.9 * lum) * lit * 0.7;
		EMISSION += c.rgb * g.b * night * 1.6;
	}
}
