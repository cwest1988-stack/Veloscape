shader_type spatial;
render_mode cull_disabled, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// HD-2D: a tree or bush as a pixel sprite (scripts/sprite_trees.gd makes the picture from the 3D
// model once, at load). The quad stands on the plant's spot and turns about the vertical to face the
// camera (in the shadow pass it faces the sun, so the shadow is the whole silhouette); hard pixels, a
// dark outline one pixel wide, colours in a few steps. Lit softly by the scene (its own shading is
// painted in the picture: light from the upper left).
// Second round (29 Nov 2026, review R1):
// - near the camera, or standing between the camera and the rider, a plant dissolves in a screen-space
//   ordered dither (owner's side views were filled by 11-16 px tree blocks, the rider hidden); its shadow stays;
// - in the sun's shadow pass the quad is pushed back along the sun's rays, so the camera-facing quad is no
//   longer half shadowed by its own sun-facing twin (that was the hard straight light / shade cut through the
//   middle of every bush and tree); a point moved along a sun ray casts its shadow on the same spot;
// - never finer than the scene's art texel (the houses' 32 / m): a garden bush's picture is 160 texels per metre
//   (0.6 cm, under a screen pixel: "speckle confetti"), so it is read on that coarser grid, each texel the
//   picture's average over it;
// - bushes: a 3-tone crown ramp (lit yellow-green top and rim, mid, dark cool base) broken into leaf clumps, the
//   mid tone a 1-2 texel band round them in place of a cut; blossom in clusters of 2 x 2 texels and more on ~5%
//   of the crown, and fewer bushes in flower.
uniform sampler2D tex : source_color, filter_nearest;
uniform sampler2D tex_avg : source_color, filter_linear_mipmap, repeat_disable;   // the same picture, mipmapped
uniform vec2 px_size = vec2(96.0, 112.0);
uniform vec3 quad = vec3(0.5, 0.0, 1.0);        // the quad's half width, foot and top (model units)
uniform float art_ppm = 32.0;                   // the scene's art texel per metre (0 = the picture's own grid)
uniform bool bush = false;                      // a bush: crown ramp and clustered blossom
uniform bool fade = true;                       // dissolve near the camera / in front of the rider
uniform float near_gone = 6.5;                  // nearer than this to the camera (m): not drawn ...
uniform float near_full = 8.5;                  // ... further than this: drawn whole
uniform float rider_r = 1.4;                    // the rider's radius for "in front of the rider" (m)
uniform float shadow_push = 1.25;               // shadow-pass push along the sun's rays, x the quad's half width
uniform vec3 outline = vec3(0.012, 0.028, 0.02);
// (5 Dec 2026, hd_forestry.gd) a larch: `panels` 3 = its summer | autumn | winter pictures side by side in `tex`, each with a
// 1-texel clear gutter, the panel picked by the season (px_size is one panel). 1 = an ordinary picture.
// (5 Dec 2026, seasons) `panels` 5 = a broadleaf tree's spring | summer | autumn | late autumn | winter pictures
// (sprite_trees.gd SEASON_SHOTS, no gutters: neighbours outside a panel count as empty, `inside`).
uniform float panels = 1.0;
global uniform float season;
varying flat float v_panel;
// bushes through the year: x leaf cover (1 .. 0 bare twigs), y autumn colour, z spring freshness, w 0 deciduous /
// 1 + winter dullness for an evergreen (holly, privet, laurel: about a quarter of them)
varying flat vec4 v_bush;
varying flat float v_bloom;     // 1 = blossom time (April to mid July) for flowering shrubs and trees
// Instance colour alpha codes from hd_forestry.gd (the Christmas tree farm; rgb is not a tint on trees): 0.75 = a tree
// that is cut at season 4 x r and stays gone until the spring replanting (0.55); 0.8 = its stump, shown only then;
// 0.85 = Christmas-time dressing (the sign, netted trees), shown only from late November to early January.
varying flat float v_hide;
varying float v_gate;
varying vec4 v_inst;      // instance colour: alpha 0.5 = a flowering shrub, rgb its petals (scatter _hd_gardens)
varying flat float v_keep;      // 1 drawn whole .. 0 dissolved
varying flat vec2 v_grid;       // texels across / up the quad as drawn
varying flat float v_seed;      // a random number per plant

const vec3 LUMA = vec3(0.30, 0.59, 0.11);
const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
const float FLOWER_SHARE = 0.45;    // of the bushes scatter puts in flower (55%), this share keeps its flowers

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	v_inst = COLOR;
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	vec3 cr = INV_VIEW_MATRIX[0].xyz;
	vec3 right = normalize(vec3(cr.x, 0.0, cr.z) + vec3(1e-5, 0.0, 0.0));
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 wp = origin + right * VERTEX.x * sx + up * VERTEX.y * sy;
	float yb = origin.y + quad.y * sy;
	float yt = origin.y + quad.z * sy;
	// the texel grid: the picture's own, or the art texel where the picture is finer than that
	vec2 g = max(vec2(2.0 * quad.x * sx, yt - yb) * art_ppm, vec2(4.0));
	v_grid = art_ppm > 0.0 ? min(px_size, g) : px_size;
	v_seed = hash21(wo_cell(origin.xz, 0.25) + 0.37);      // (world_origin: journeys)
	v_keep = 1.0;
	v_panel = 0.0;
	float ls = mod(season + (v_seed - 0.5) * 0.16, 4.0);
	if (panels > 4.5) {
		// broadleaf: leaves out (and blossom) from early April, autumn colour from late September, half bare in
		// November, bare from December (each tree a few days apart)
		v_panel = (ls >= 3.0 || ls < 0.4) ? 4.0 : (ls >= 2.72 ? 3.0 : (ls >= 2.3 ? 2.0 : (ls < 0.85 ? 0.0 : 1.0)));
	} else if (panels > 1.5) {
		// larch: needles out in April, gold from mid October, bare from late November (each tree a few days apart)
		v_panel = (ls >= 2.9 || ls < 0.3) ? 2.0 : (ls >= 2.45 ? 1.0 : 0.0);
	}
	float bs = mod(season + (v_seed - 0.5) * 0.2, 4.0);
	v_bloom = (bs > 0.25 && bs < 1.4) ? 1.0 : 0.0;
	v_bush = vec4(1.0, 0.0, 0.0, 0.0);
	if (bush) {
		float fresh = smoothstep(0.3, 0.5, bs) * (1.0 - smoothstep(0.8, 1.05, bs));
		if (fract(v_seed * 7.13) < 0.28) {
			float dull = bs >= 2.0 ? smoothstep(2.7, 3.1, bs) : 1.0 - smoothstep(0.15, 0.45, bs);
			v_bush = vec4(1.0, 0.0, fresh * 0.5, 1.0 + dull);
		} else {
			float cover = bs < 2.0 ? smoothstep(0.3, 0.6, bs) : 1.0 - smoothstep(2.62, 3.0, bs);
			v_bush = vec4(cover, bs >= 2.0 ? smoothstep(2.15, 2.5, bs) : 0.0, fresh, 0.0);
		}
	}
	v_hide = 0.0;
	if (abs(COLOR.a - 0.75) < 0.015 || abs(COLOR.a - 0.8) < 0.015) {
		bool gone = season >= COLOR.r * 4.0 || season < 0.55;
		v_hide = (abs(COLOR.a - 0.75) < 0.015) == gone ? 1.0 : 0.0;
	} else if (abs(COLOR.a - 0.85) < 0.015) {
		v_hide = (season >= 2.75 && season < 3.32) ? 0.0 : 1.0;
	}
	if (PROJECTION_MATRIX[3][3] > 0.5) {
		// the sun's shadow pass (an orthographic camera looking along its rays): back along the rays, by up to
		// shadow_push x the half width but never so far that a point goes under the ground it shades (a point
		// moved along a sun ray casts its shadow on the same spot), so the plant's camera-facing quad stays in
		// front of this one and is not shadowed by itself. (The quad has rows of vertices: sprite_trees.gd.)
		vec3 away = -INV_VIEW_MATRIX[2].xyz;
		float sine = max(-away.y, 0.05);
		wp += away * min(shadow_push * quad.x * sx, max(wp.y - yb, 0.0) / sine * 0.9);
	} else if (fade) {
		// (1) near the camera: by the distance to the quad (it faces the camera across the view)
		vec3 cam = INV_VIEW_MATRIX[3].xyz;
		vec3 fw = -INV_VIEW_MATRIX[2].xyz;
		vec2 ff = normalize(fw.xz + vec2(1e-5, 0.0));
		float hd = dot(origin.xz - cam.xz, ff);
		float dy = max(max(yb - cam.y, cam.y - yt), 0.0);
		v_keep = smoothstep(near_gone, near_full, length(vec2(max(hd, 0.0), dy)));
		// (2) in front of the rider: nearer than them and its quad's outline on screen over the rider
		// (reveal_center = the road at the rider, set by main.gd every frame)
		vec3 rp = reveal_center.xyz + vec3(0.0, 0.9, 0.0);
		float front = smoothstep(0.5, 1.5, dot(rp.xz - cam.xz, ff) - hd);
		if (front > 0.0) {
			mat4 pv = PROJECTION_MATRIX * VIEW_MATRIX;
			vec4 rc = pv * vec4(rp, 1.0);
			bool ok = rc.w > 0.5;
			vec2 lo = vec2(1e9);
			vec2 hi = vec2(-1e9);
			for (int i = 0; i < 4; i++) {
				vec3 cp = origin + right * (quad.x * sx * (i % 2 == 0 ? -1.0 : 1.0)) + up * ((i < 2 ? quad.y : quad.z) * sy);
				vec4 cc = pv * vec4(cp, 1.0);
				ok = ok && cc.w > 0.2;
				vec2 nd = cc.xy / max(cc.w, 0.2);
				lo = min(lo, nd);
				hi = max(hi, nd);
			}
			if (ok) {
				vec2 r = rc.xy / rc.w;
				vec2 rr = rider_r / rc.w * vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1]);
				vec2 q = max(lo - r, r - hi) / rr;          // outside the outline by this many rider radii
				v_keep = min(v_keep, 1.0 - front * (1.0 - smoothstep(1.0, 1.6, max(q.x, q.y))));
			}
		}
	}
	v_gate = reveal_sdf(origin);
	if (v_gate > 0.0 || v_hide > 0.5) {
		wp = origin;
	}
	VERTEX = (inverse(MODEL_MATRIX) * vec4(wp, 1.0)).xyz;
}

// a point of the panel (0..1 across it) in the texture (the whole strip)
vec2 pu(vec2 c) {
	return vec2((c.x + v_panel) / panels, c.y);
}

// outside the picture is empty: the texture repeats, so the texel above the top row used to be read from the
// bottom row (the PixelLab pictures are cropped to the tree: the trunk's foot drew a dark bar over the tip)
float inside(vec2 c) {
	return step(0.0, c.x) * step(c.x, 1.0) * step(0.0, c.y) * step(c.y, 1.0);
}

float alpha_at(vec2 c) {
	return step(0.5, textureLod(tex, pu(c), 0.0).a) * inside(c);
}

float alpha_avg(vec2 c, float lod) {
	return step(0.5, textureLod(tex_avg, pu(c), lod).a) * inside(c);
}

void fragment() {
	if (v_gate > 0.0 || v_hide > 0.5) {
		discard;
	}
	if (v_keep < 0.999) {
		// dissolving: a 4 x 4 ordered dither on the screen's pixels
		ivec2 bq = ivec2(mod(FRAGCOORD.xy, 4.0));
		if ((BAYER[bq.x + bq.y * 4] + 0.5) / 16.0 >= v_keep) {
			discard;
		}
	}
	bool coarse = v_grid.y < px_size.y * 0.95;
	vec2 grid = coarse ? v_grid : px_size;
	vec2 t = 1.0 / grid;
	vec2 gc = floor(UV * grid);
	vec2 c = (gc + 0.5) * t;
	vec4 s;
	float a;
	float n;
	float a_up;      // the texel above (UV y runs down the picture) ...
	float a_up2;     // two texels above (for multi-pixel winter snow caps on tree boughs/crowns)
	float a_left;    // ... and to the left: the crown's lit rim
	if (coarse) {
		// the art texel = the picture's average over it (its mip level), cut at half cover
		float lod = log2(max(px_size.y / grid.y, 1.0));
		s = textureLod(tex_avg, pu(c), lod);
		a = step(0.5, s.a);
		a_up = alpha_avg(c - vec2(0.0, t.y), lod);
		a_up2 = alpha_avg(c - vec2(0.0, 2.0 * t.y), lod);
		a_left = alpha_avg(c - vec2(t.x, 0.0), lod);
		n = max(max(alpha_avg(c + vec2(t.x, 0.0), lod), a_left), max(alpha_avg(c + vec2(0.0, t.y), lod), a_up));
	} else {
		s = textureLod(tex, pu(c), 0.0);
		a = step(0.5, s.a);
		a_up = alpha_at(c - vec2(0.0, t.y));
		a_up2 = alpha_at(c - vec2(0.0, 2.0 * t.y));
		a_left = alpha_at(c - vec2(t.x, 0.0));
		n = max(max(alpha_at(c + vec2(t.x, 0.0)), a_left), max(alpha_at(c + vec2(0.0, t.y)), a_up));
	}
	// a bare larch (the winter panel of a 3-panel strip) is a haze of fine twigs, and a bare bush a tangle: no outline
	bool no_line = (panels > 1.5 && panels < 3.5 && v_panel > 1.5) || (bush && v_bush.w < 0.5 && v_bush.x < 0.5);
	if (a < 0.5 && (n < 0.5 || no_line)) {
		discard;
	}
	vec3 col = s.rgb / max(s.a, 0.5);
	if (bush) {
		// Crown ramp (tuned offline on the baked pictures, scratchpad F2_trees\emu_bush.py): lit top and left, mid,
		// dark cool base. Leaf clumps of 2-3 texels (value noise on the texel grid, per plant) break the tones up, so
		// the mid tone is a 1-2 texel band round the lit clumps rather than a straight cut; the crown's top / left
		// edge texels catch the light (a painted rim); the picture's own light and dark leaves nudge a texel a little.
		// Each tone keeps 30% of the texel's own hue, then 10% towards grey (the averaged greens came out acid).
		vec4 mean = textureLod(tex_avg, vec2(0.5), 14.0);
		vec3 mc = mean.rgb / max(mean.a, 0.02);
		float ml = max(dot(mc, LUMA), 1e-4);
		float tl = max(dot(col, LUMA), 1e-4);
		float hgt = 1.0 - (gc.y + 0.5) * t.y;
		float lft = 0.5 - (gc.x + 0.5) * t.x;
		vec2 so = gc + v_seed * 100.0;
		float nz = 0.7 * rv_noise(so / 1.8) + 0.3 * rv_noise(so / 0.9 + vec2(7.0, 3.0));
		float v = hgt * 0.85 + lft * 0.30 + (nz - 0.5) * 0.68 + clamp(tl / ml - 1.0, -0.6, 0.6) * 0.15;
		bool rim = a > 0.5 && (a_up < 0.5 || a_left < 0.5);
		vec3 hue = mix(mc / ml, col / tl, 0.3) * 0.9 + 0.1;
		// the year (v_bush): fresher in spring; amber, red or yellow in autumn; evergreens a little duller in winter
		vec3 aucol = v_seed < 0.4 ? vec3(1.6, 0.85, 0.25) : (v_seed < 0.7 ? vec3(1.9, 0.55, 0.3) : vec3(1.3, 1.05, 0.3));
		hue = mix(hue, aucol, v_bush.y);
		hue = mix(hue, vec3(0.95, 1.12, 0.55), 0.35 * v_bush.z);
		if (v_bush.w > 0.5) {
			ml *= 1.0 - 0.16 * (v_bush.w - 1.0);
			hue = mix(hue, vec3(1.0), 0.12 * (v_bush.w - 1.0));
		}
		if (v > 0.55 || (rim && v > 0.40)) {
			col = hue * ml * 2.6 * vec3(1.18, 1.10, 0.55);        // lit: warm yellow-green
		} else if (v > 0.37) {
			col = hue * ml * 1.05;                                // mid
		} else {
			col = hue * ml * 0.36 * vec3(0.86, 0.96, 1.12);        // dark base: cooler
		}
		// leaves fall clump by clump (2 x 2 texels), leaving a see-through tangle of twigs, denser low down
		if (v_bush.w < 0.5 && a > 0.5 && hash21(floor(gc / 2.0) + v_seed * 57.0) > v_bush.x) {
			if (hash21(gc + v_seed * 13.0) < 0.36 + 0.3 * (1.0 - hgt)) {
				col = v > 0.5 ? vec3(0.15, 0.115, 0.095) : vec3(0.07, 0.056, 0.05);
			} else {
				discard;
			}
		}
		// Blossom: rounded clusters (2 x 2 texels, some with one more on top or to the side) on about one 4 x 4
		// cell in five, more on the lit top, on fewer bushes than scatter puts in flower; the bottom-right texel of
		// a cluster in the petals' shade. Mauve is the rarest colour (white in its place on most of them).
		if (abs(v_inst.a - 0.5) < 0.06 && v_seed < FLOWER_SHARE && a > 0.5 && v_bloom > 0.5 && v_bush.x > 0.99) {
			vec2 cell = floor(gc / 4.0);
			float hc = hash21(cell + v_seed * 31.0);
			if (hc < 0.2 * (0.35 + 1.3 * hgt)) {
				vec2 o = floor(vec2(hash21(cell + 1.7), hash21(cell + 3.1)) * 2.99);
				vec2 lc = gc - cell * 4.0 - o;
				bool in2 = lc.x >= 0.0 && lc.x < 2.0 && lc.y >= 0.0 && lc.y < 2.0;
				float he = hash21(cell + 5.3);
				bool extra = (he < 0.25 && lc.x == 0.0 && lc.y == -1.0) || (he > 0.75 && lc.x == 2.0 && lc.y == 0.0);
				if (in2 || extra) {
					vec3 petal = v_inst.rgb;
					if (petal.b > petal.r && v_seed < FLOWER_SHARE * 0.6) {
						petal = vec3(0.92, 0.92, 0.86);
					}
					petal = petal * petal;
					col = (lc.x == 1.0 && lc.y == 1.0) ? petal * 0.6 : petal * (0.9 + 0.25 * hgt);
				}
			}
		}
	} else {
		if (panels > 4.5 && v_panel > 1.5 && v_panel < 3.5) {
			// autumn: each tree its own shade (a model's pictures give one colour to all of its trees)
			col *= v_seed < 0.34 ? vec3(1.0) : (v_seed < 0.67 ? vec3(1.08, 0.84, 0.78) : vec3(0.97, 1.06, 0.74));
		}
		vec3 g = sqrt(max(col, vec3(0.0)));
		float l = max(dot(g, LUMA), 1e-4);
		float lq = floor(l * 8.0 + 0.5) / 8.0;
		g *= lq / l;
		g = mix(g, g * vec3(0.88, 0.96, 1.12), 1.0 - smoothstep(0.15, 0.4, lq));     // cooler shadows
		g = mix(g, g * vec3(1.08, 1.03, 0.88), smoothstep(0.5, 0.8, lq));            // warmer lights
		g = mix(vec3(dot(g, LUMA)), g, 1.25);
		col = max(g, vec3(0.0)) * max(g, vec3(0.0));
		if (abs(v_inst.a - 0.5) < 0.06 && a > 0.5 && v_bloom > 0.5 && col.g > col.r * 1.05) {
			// blossom (a tree with a flowering instance colour): clusters of petal-coloured pixels over the leaves
			vec2 fc = floor(UV * px_size / 2.0);
			float fh = fract(sin(dot(fc, vec2(12.9898, 78.233))) * 43758.5453);
			if (fh > 0.74) {
				col = v_inst.rgb * v_inst.rgb * (0.8 + 0.4 * fract(fh * 17.0));
			}
		}
	}
	// Winter snow resting on top of tree crowns, conifer boughs, bare branches, and bushes
	float t_wk = winter_snow_factor(season);
	if (t_wk > 0.001 && a > 0.5) {
		float hgt_t = 1.0 - (gc.y + 0.5) * t.y;
		float cl_n = hash21(floor(gc / 2.0) + v_seed * 23.7);
		float snow_k = 0.0;
		if (bush) {
			bool top_cap = (a_up < 0.5 || a_up2 < 0.5) && hgt_t > 0.32;
			bool upper_clump = hgt_t > 0.54 && cl_n > 0.42;
			snow_k = t_wk * (top_cap ? 0.92 : (upper_clump ? 0.72 : 0.0));
		} else {
			bool evergreen_tree = (panels < 1.5) || (panels > 4.5 && v_panel < 3.5);
			bool is_foliage = (col.g >= col.r * 0.88) && (hgt_t > 0.14);
			if (evergreen_tree && is_foliage) {
				// Lush pixel snow resting on top edges AND tiered bough ledges of conifers/evergreens
				float lum_t = dot(col, LUMA);
				bool top_rim = (a_up < 0.5 || a_up2 < 0.5);
				bool bough_top = (lum_t > 0.09 && cl_n > 0.42 && hgt_t > 0.22);
				snow_k = t_wk * (top_rim ? 0.94 : (bough_top ? 0.78 : 0.0));
			} else if (hgt_t > 0.28) {
				// Bare winter deciduous / larch branches: crisp snow sitting along top branch edges
				bool top_branch = (a_up < 0.5) || (a_up2 < 0.5 && cl_n > 0.35 && hgt_t > 0.42);
				snow_k = t_wk * (top_branch ? 0.88 : 0.0);
			}
		}
		if (snow_k > 0.001) {
			vec3 snow_c = (a_up < 0.5) ? vec3(0.90, 0.94, 0.99) : vec3(0.74, 0.82, 0.92);
			col = mix(col, snow_c, snow_k);
		}
	}
	ALBEDO = a > 0.5 ? col : outline;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	// lit like a surface facing up and a little towards the viewer, so the sun and shade wash over it evenly
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz + vec3(0.0, 0.0, 0.7));
}
