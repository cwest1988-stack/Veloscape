shader_type spatial;
render_mode cull_disabled, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// HD-2D: verge and roadside-field grass and weeds (scripts/hd_grass.gd; owner, 29 Nov 2026: "fill it with 3d pixel
// grass and weeds", "all road side fields and verges 3d grass"). One cut-out pixel-art cell per instance from
// grass_atlas.png (tools/make_grass_pixel_art.py, 32 texels per metre), a quad standing on its spot that turns about
// the vertical to face the camera; hard texels (texelFetch). INSTANCE_CUSTOM = the cell (x, y, w, h in atlas texels;
// w < 0 = mirrored); COLOR = (tint, flowering from / 4, flowering to / 4, kind: 0 grass, 0.5 moor grass (straw),
// 1 flower cell). Seasons from the global `season` (0 = 1 March) as hd_drystone_foot.gdshader: flowers only in
// their months, grass to straw from late September through the winter. Fork-only file.
uniform sampler2D atlas : source_color, filter_nearest;
global uniform float season;
// the near / far swap card by card (hd_grass.gd SWAP_BAND): near cards out beyond their threshold, far cards in
instance uniform float far_set = 0.0;
uniform bool swap_on = false;
uniform float swap_near = 48.0;
uniform float swap_band = 8.0;
varying flat vec4 v_cell;
varying flat vec4 v_inst;
// Crops through the year (owner, 5 Dec 2026: "make all elements have seasonal effect"). hd_grass.gd tags a crop card
// COLOR.a 0.35, g = crop / 4 (0 wheat, 1 oilseed rape, 2 sunflowers, 3 a spring crop), b = 1 the spring crop's sprout
// rows (0 its ploughed clods: the same all year). crop_state: x = how much of the card stands (its lower part: young
// plants are the grown card's stems; < 0 = not there), y = to green, z = to ripe straw, w = heads / flowers as drawn (0),
// green (1) or dead brown (2). Season units: 0 = 1 March, 1 = 1 June, 2 = 1 September, 3 = 1 December.
varying flat vec4 v_crop;

vec4 crop_state(float ct, float sprout, float s) {
	if (ct < 0.5) {            // winter wheat: sown in October, green all spring, gold in July, cut in mid August
		if (s >= 2.25) return vec4(0.2, 1.0, 0.0, 0.0);                                   // shoots
		if (s < 0.9) return vec4(mix(0.2, 1.0, smoothstep(0.0, 0.9, s)), 1.0, 0.0, 0.0);
		if (s < 1.8) return vec4(1.0, 1.0 - smoothstep(1.2, 1.45, s), 0.0, 0.0);
		return vec4(0.16, 0.0, 1.0, 0.0);                                                 // stubble
	}
	if (ct < 1.5) {            // oilseed rape: leafy all winter, yellow in April and May, pods, cut in July
		if (s >= 1.55 && s < 1.95) return vec4(0.14, 0.0, 1.0, 1.0);                      // stubble
		if (s >= 1.95) return vec4(0.3, 0.0, 0.0, 1.0);                                   // rosettes
		if (s < 0.15) return vec4(mix(0.3, 0.8, s / 0.15), 0.0, 0.0, 1.0);                // stems rising
		if (s < 0.85) return vec4(1.0, 0.0, 0.0, 0.0);                                    // in flower
		if (s < 1.3) return vec4(1.0, 0.0, 0.0, 1.0);                                     // green pods
		return vec4(1.0, 0.0, smoothstep(1.3, 1.5, s) * 0.8, 1.0);                        // ripening
	}
	if (ct < 2.5) {            // sunflowers: sown in May, in flower in August, heads go over, cut in October
		if (s >= 2.6 || s < 0.65) return vec4(-1.0);
		if (s < 1.5) return vec4(mix(0.15, 1.0, smoothstep(0.65, 1.5, s)), 0.0, 0.0, 1.0);
		if (s < 2.05) return vec4(1.0, 0.0, 0.0, 0.0);
		return vec4(1.0, 0.0, smoothstep(2.05, 2.4, s) * 0.6, 2.0);
	}
	if (sprout < 0.5) return vec4(1.0, 0.0, 0.0, 0.0);                                    // ploughed clods
	// a spring crop (barley): drilled in April, green in May and June, gold in July, cut in August, ploughed till spring
	if (s >= 1.85 || s < 0.4) return vec4(-1.0);
	if (s < 1.1) return vec4(mix(0.3, 1.0, smoothstep(0.4, 1.1, s)), 0.0, 0.0, 0.0);
	return vec4(1.0, 0.0, smoothstep(1.1, 1.5, s), 0.0);
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	vec3 cr = INV_VIEW_MATRIX[0].xyz;
	vec3 right = normalize(vec3(cr.x, 0.0, cr.z) + vec3(1e-5, 0.0, 0.0));
	// Gentle breeze animation: rooted at ground (VERTEX.y = 0), soft sway near the top
	float h_bend = VERTEX.y * VERTEX.y;
	// (world_origin: journeys - the seed from the true quarter-metre cell, the gusts with the origin's share, each wave
	// wrapped to whole turns on its own)
	float h_seed = fract(sin(dot(wo_cell(origin.xz, 0.25), vec2(12.9898, 78.233))) * 43758.5453);
	float phase = dot(origin.xz, vec2(0.22, 0.14)) + h_seed * 1.6;
	float po = dot(world_origin, vec2(0.22, 0.14));
	float gust = sin(TIME * 1.35 + phase + mod(po, 6.28318531)) * 0.72 + sin(TIME * 2.45 + phase * 1.7 + mod(po * 1.7, 6.28318531)) * 0.28;
	float sway = gust * h_bend * min(sy, 2.2) * 0.055;
	vec3 wp = origin + right * (VERTEX.x * sx + sway) + vec3(0.0, VERTEX.y * sy - abs(sway) * 0.12, 0.0);
	v_cell = INSTANCE_CUSTOM;
	v_inst = COLOR;
	v_crop = vec4(1.0, 0.0, 0.0, 0.0);
	if (abs(COLOR.a - 0.35) < 0.03) {
		v_crop = crop_state(floor(COLOR.g * 4.0 + 0.5), COLOR.b, mod(season, 4.0));
		wp = v_crop.x < 0.0 ? origin : origin + right * (VERTEX.x * sx + sway * v_crop.x) + vec3(0.0, VERTEX.y * sy * max(v_crop.x, 0.0), 0.0);
	}
	// wildflower bulbs (bluebell, daffodil, snowdrop, wild garlic; COLOR.a 0.9) are above ground only round their
	// flowering: leaves a few weeks before, gone a few weeks after (hd_grass.gd, flower_atlas.py mode 1)
	if (COLOR.a > 0.85 && COLOR.a < 0.95 && (season < COLOR.g * 4.0 - 0.35 || season > COLOR.b * 4.0 + 0.3)) {
		wp = origin;
	}
	if (reveal_sdf(origin) > 0.0) {
		wp = origin;
	}
	if (swap_on) {
		float h = fract(sin(dot(wo_cell(origin.xz, 0.25), vec2(12.9898, 78.233))) * 43758.5453);   // (as h_seed)
		float thr = swap_near + (h * 2.0 - 1.0) * swap_band;
		float d = distance(origin, INV_VIEW_MATRIX[3].xyz);
		if ((far_set > 0.5) == (d < thr)) {
			wp = origin;          // (collapsed to a point: nothing drawn)
		}
	}
	VERTEX = (inverse(MODEL_MATRIX) * vec4(wp, 1.0)).xyz;
}

void fragment() {
	vec2 cs = abs(v_cell.zw);
	vec2 uv = vec2(v_cell.z < 0.0 ? 1.0 - UV.x : UV.x, UV.y);
	uv.y = 1.0 - (1.0 - uv.y) * clamp(v_crop.x, 0.0, 1.0);      // a young crop: the lower part of the card
	vec2 tx = min(floor(uv * cs), cs - 1.0);
	vec4 s = texelFetch(atlas, ivec2(v_cell.xy + tx), 0);
	if (s.a < 0.5) {
		discard;
	}
	vec3 col = s.rgb;
	bool flower_cell = v_inst.a > 0.75;
	bool petal;
	if (s.a < 0.998) {
		// PixelLab wildflowers (flower_atlas.py): the texel's alpha says it: 200 = petal / flower head, 254 = leaf, stem
		petal = flower_cell && s.a < 0.9;
	} else {
		// petals: any texel that is not green, and the white / cream ones (umbels, stitchwort) too
		petal = flower_cell && (!(col.g >= col.r && col.g >= col.b) || (max(col.r, max(col.g, col.b)) - min(col.r, min(col.g, col.b)) < 0.1 && col.g > 0.4));
	}
	bool evergreen = v_inst.a > 0.75 && v_inst.a < 0.85;      // gorse
	bool heather = v_inst.a > 0.955 && v_inst.a < 0.985;      // kind 0.97: dead flower heads out of season
	if (petal) {
		float f0 = v_inst.g * 4.0;
		float f1 = v_inst.b * 4.0;
		if ((season < f0 || season > f1) && heather) {
			float lh = dot(col, vec3(0.30, 0.59, 0.11));
			col = vec3(lh) * vec3(1.08, 0.8, 0.6) * 0.85;
		} else if (season < f0 || season > f1) {
			if (!evergreen) {
				discard;
			}
			// gorse out of flower: the flower texels take the bush's own dark spiny green (no holes)
			float l0 = dot(col, vec3(0.30, 0.59, 0.11));
			col = vec3(l0) * vec3(0.16, 0.2, 0.06) + vec3(0.004, 0.006, 0.0);
		}
	} else if (abs(v_inst.a - 0.35) < 0.03) {
		// a crop card through its year (v_crop)
		float l = dot(col, vec3(0.30, 0.59, 0.11));
		bool head = !(col.g >= col.r && col.g >= col.b);       // ears, flowers, seed heads: not green
		if (head && v_crop.w > 0.5) {
			col = v_crop.w < 1.5 ? vec3(l) * vec3(0.35, 0.6, 0.2) : vec3(l) * vec3(0.5, 0.3, 0.16);
		}
		col = mix(col, vec3(l) * vec3(0.3, 0.55, 0.17), v_crop.y);      // young green (the gold card's light x a leaf green)
		col = mix(col, vec3(l) * vec3(1.45, 1.2, 0.62) + vec3(0.008, 0.006, 0.0), v_crop.z);
		if (!head) {
			// leaves and stems toned like the grass; the ears / flowers keep their own colour (as before the seasons)
			float l2 = dot(col, vec3(0.30, 0.59, 0.11));
			col = mix(vec3(l2), col, 0.82) * vec3(0.98, 0.92, 0.84);
		}
	} else {
		float k = smoothstep(2.05, 2.75, season) * (1.0 - smoothstep(3.80, 3.98, season));
		if (evergreen) {
			k = 0.0;
		}
		if (abs(v_inst.a - 0.5) < 0.06) {
			k = max(k, 0.6);        // wiry moor grass is straw-coloured all year
		}
		float l = dot(col, vec3(0.30, 0.59, 0.11));
		vec3 straw = vec3(l) * vec3(1.45, 1.2, 0.62) + vec3(0.008, 0.006, 0.0);
		bool wood = v_inst.a > 0.05 && v_inst.a < 0.2;
		if (wood) {
			// bracken and woodland grass die back rusty brown
			straw = vec3(l) * vec3(1.85, 1.0, 0.45);
		}
		// not every blade turns at once: the darkest stay green longest
		// (late autumn verges stay partly green: dead tops over green; each clump its own share)
		col = mix(col, straw, k * mix(0.3, 0.8, smoothstep(0.03, 0.12, l)) * mix(0.55, 1.0, fract(v_inst.r * 53.0)));
		// toned toward the walls' olive greens (less yellow-lime in full sun)
		float l2 = dot(col, vec3(0.30, 0.59, 0.11));
		col = mix(vec3(l2), col, 0.82) * vec3(0.98, 0.92, 0.84);
		if (wood) {
			col *= 0.72;      // under the trees
		}
	}
	// Winter frost & snow resting on grass/reed/crop tips so roadside verges match the snowy ground
	float g_wk = winter_snow_factor(season);
	if (g_wk > 0.001) {
		float tip = smoothstep(0.75, 0.12, UV.y); // UV.y = 0 at top of blade, 1 at root
		float sn_k = g_wk * mix(0.32, 0.86, tip) * mix(0.65, 1.0, fract(v_inst.r * 31.7));
		col = mix(col, vec3(0.84, 0.89, 0.96), sn_k);
	}
	ALBEDO = col * v_inst.r;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	// lit like a surface facing up and a little towards the viewer (as the wall foot plants)
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz + vec3(0.0, 0.0, 0.7));
}
