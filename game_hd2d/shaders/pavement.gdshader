shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// Town pavements (road.gd _pavements): granite kerb stones along the road edge, then concrete flags.
//   UV.x = metres back from the top front edge of the kerb (negative down the kerb face)
//   UV.y = distance along the route (m)

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
// The owner's pavement texture (14 Nov 2026, assets/textures/pavement_strip_albedo.png): a top-down
// strip, pavement surface at x 0..0.89, kerb stones at x 0.90..0.995 on the road side; it repeats
// along the road (two kerb stones and two paving panels per repeat).
uniform sampler2D strip_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_strip = false;
// Several pavement styles (owner's + tools/make_pavement_textures.py): one per street, UV2.y = layer.
uniform sampler2DArray strip_arr : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform int strip_layers = 0;
uniform int layer_override = -1;   // a junction's corner pavements: their street's style
// Grass for verges: the terrain's grass layer (layer 0 of its albedo array) and its tint.
uniform sampler2DArray grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_grass_tex = false;
uniform vec3 grass_tint = vec3(1.0);
// Photo paving (owner, 16 Nov 2026: "pavement and curbs. realistic, multiple textures, no grass
// showing. improve relationship with other elements"): layers made by tools/make_paving_textures.py
// from photographed ambientCG sets: 0 tarmac, 1 grey flags, 2 pale flags, 3 red block, 4 brown block,
// 5 sawn stone; 6 concrete kerb, 7 granite kerb. pave_nr = normal x, y / roughness / ambient occlusion.
// A quad's style code (UV2.y, or layer_override) = surface + 8 x kind + 32 x kerb + 64 x edging:
//   kind 0 footway; 1 a drive's crossover (paved across any verge and down the bank at the back to
//        the drive, in the footway's own paving); 2 a crossing's dropped kerb with red blister paving
//        1.2 m deep; 3 the sloping kerbs either side of 1 or 2 (paved across the verge, no more)
//   kerb 0 precast concrete (125 mm top, 915 mm stones), 1 granite (200 mm, 1.2 m)
//   edging 1 = a 50 mm concrete edging along the back of the paving
// Across (u, m from the kerb's top front edge): face u < 0 | kerb top | grass verge (UV2.x wide) |
// footway to PAVE_BACK | grass bank down to the ground (BANK_W) | skirt under the ground.
uniform bool use_photo = false;
uniform sampler2DArray pave_alb : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray pave_nr : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float pave_tile[8];
const float PAVE_BACK = 2.05;     // u at the back edge of the paving (plus the verge)
const float BANK_W = 0.5;
const float STRIP_REPEAT = 1.8;   // m of pavement per texture height (0.9 m kerb stones)
const float KERB_W = 0.16;        // m of kerb top
const float PAVE_W = 2.0;         // m from the kerb's front edge to the back of the pavement

varying vec3 v_world;
varying vec3 v_sec;     // the point in its own world's frame (model space): jbox is in that frame (journey sections, journey.gd)
varying flat float v_uv2x;   // UV2.x unblended: a corner's paving angle, the same on every pixel (world_origin's share below)

// Junction boxes (see road.gdshader): the route's pavements step aside inside them; the box's own
// corner pavements use a material with jbox_n = 0.
uniform vec4 jbox[24];
uniform int jbox_n = 0;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sec = VERTEX;
	v_uv2x = UV2.x;
}

// HD-2D: a paving photo layer read on the texel grid (each texel the photo's average over its ground).
vec4 pave_px(sampler2DArray t, vec3 uvl, float tile, float k) {
	vec4 smooth_c = texture(t, uvl);
	if (pixel_ppm <= 0.0) {
		return smooth_c;
	}
	float e = 1.0 / (pixel_ppm * tile);
	return mix(smooth_c, textureLod(t, uvl, 0.0), k);
}

void fragment() {
	for (int i = 0; i < jbox_n; i++) {
		vec2 d = v_sec.xz - jbox[i].xy;
		if (dot(d, d) < jbox[i].z * jbox[i].z) {
			discard;
		}
	}
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	float u = UV.x;
	float s = UV.y;
	float pk = px_k(vec2(u, s));
	vec2 pcell = px_cell(vec2(u, s));
	vec2 pus = px_snap(vec2(u, s), pk);
	u = pus.x;
	s = pus.y;
	float n1 = texture(noise_tex, vec2(u * 0.6, s * 0.25)).r;
	float n2 = texture(noise_tex, vec2(u * 3.0, s * 2.2)).r;
	vec3 col;
	if (use_photo) {
		float code = layer_override >= 0 ? float(layer_override) : floor(UV2.y + 0.5);
		float buff = floor(code / 128.0);              // tactile paving in buff (uncontrolled crossing), not red
		code -= buff * 128.0;
		float edging = floor(code / 64.0);
		code -= edging * 64.0;
		float ksel = floor(code / 32.0);
		code -= ksel * 32.0;
		float kind = floor(code / 8.0);
		float surf = code - kind * 8.0;
		// Junction corners (road.gd _pave_line) send UV2.x = -(angle + 10): no verge, and the paving
		// laid "planar": in straight courses square to the main road (angle = its direction), cut by
		// the kerb's curve. Following the kerb, the courses bent round every corner like a racetrack.
		float pvw = UV2.x;
		bool planar = pvw < -1.0;
		float pang = -pvw - 10.0;
		if (planar) {
			pvw = 0.0;
		}
		float kw = ksel > 0.5 ? 0.2 : 0.125;
		float back = PAVE_BACK + pvw;
		bool paved = kind > 0.5;                       // paved across the verge
		// kerb stones: each its own piece of the photo and a slightly different tone, thin joints
		float kl = ksel > 0.5 ? 1.2 : 0.915;
		float ki = floor(s / kl);
		float kh = fract(sin(ki * 12.9898 + ksel * 4.1) * 43758.5453);
		float jd = (0.5 - abs(fract(s / kl) - 0.5)) * kl;
		float jw = pixel_ppm > 0.0 ? 0.55 / pixel_ppm : max(0.004, fwidth(s) * 0.8);
		float joint = 1.0 - smoothstep(jw, jw * 2.0, jd);
		float klayer = 6.0 + ksel;
		vec2 kuv = vec2(s + kh * 3.7, u + kh * 1.3) / pave_tile[int(klayer)];
		// the footway surface, laid square to the kerb, starting at the back of the kerb
		float uf = (!paved && u >= kw + pvw) ? u - pvw : u;
		// A drive's crossover keeps the street's own paving (owner, 20 Nov 2026: "dont lose pavement
		// texture when a drive crosses it"; it used to swap flags for plain tarmac).
		float sl = surf;
		vec2 suv = vec2(s, uf - kw) / pave_tile[int(sl)];
		vec2 pc = vec2(s, u);
		vec2 pco = vec2(0.0);
		if (planar) {
			vec2 pd = vec2(cos(pang), sin(pang));
			pc = vec2(dot(v_world.xz, pd), dot(v_world.xz, vec2(-pd.y, pd.x)));
			// world_origin: journeys - the origin's share in the courses' frame, from the unblended angle (a hair of
			// wobble from pixel to pixel x 1e5 m of origin would break the courses up), whole repeats dropped
			float pa = -v_uv2x - 10.0;
			vec2 pf = vec2(cos(pa), sin(pa));
			vec2 po = vec2(dot(world_origin, pf), dot(world_origin, vec2(-pf.y, pf.x)));
			suv = pc / pave_tile[int(sl)] + fract(po / pave_tile[int(sl)]);
			pco = mod(po, 0.4);
		}
		vec4 ka = pave_px(pave_alb, vec3(kuv, klayer), pave_tile[int(klayer)], pk);
		vec4 kn = pave_px(pave_nr, vec3(kuv, klayer), pave_tile[int(klayer)], pk);
		vec4 sa = pave_px(pave_alb, vec3(suv, sl), pave_tile[int(sl)], pk);
		vec4 sn = pave_px(pave_nr, vec3(suv, sl), pave_tile[int(sl)], pk);
		vec2 tuv = vec2(s, uf) / 0.9;
		float tl = dot(texture(pave_alb, vec3(tuv, 6.0)).rgb, vec3(0.3, 0.59, 0.11));
		vec3 g = use_grass_tex ? texture(grass_tex, vec3(wo_uv(v_world.xz, 3.0), 0.0)).rgb * grass_tint : vec3(0.27, 0.40, 0.15);
		if (pixel_ppm > 0.0 && use_grass_tex) {
			// the grass photo on the world's texel grid, like the lawns it joins
			float gk = px_k(v_world.xz);
			vec3 guv = vec3(wo_uv(px_snap(v_world.xz, gk), 2.5), 0.0);   // (world_origin: journeys)
			g = mix(texture(grass_tex, guv).rgb, textureLod(grass_tex, guv, 0.0).rgb, gk) * grass_tint;   // (mipmapped once the texels are under a pixel: no shimmer)
		}
		bool is_kerb = u < kw;
		bool is_edge = edging > 0.5 && u > back - 0.055 && u <= back;
		bool is_verge = !paved && pvw > 0.05 && u >= kw && u < kw + pvw;
		bool is_bank = u > back && u <= back + BANK_W && kind != 1.0;   // a drive's crossover runs on down to the drive
		bool is_skirt = u > back + BANK_W;
		vec3 nm = vec3(0.0, 0.0, 1.0);
		float rough = 0.9;
		float ao = 1.0;
		float spec = 0.3;
		if (is_skirt) {
			col = vec3(0.045, 0.038, 0.028);
		} else if (is_bank) {
			// turf up to the back of the paving: darker right under its edge
			// (toned to the lawns and fields it joins: straight from the texture it was a lime rim)
			col = g * vec3(0.66, 0.62, 0.7) * (0.85 + 0.2 * n1) * mix(0.6, 1.0, smoothstep(back, back + 0.07, u));
			rough = 0.95;
			spec = 0.2;
		} else if (is_verge) {
			col = g * (0.88 + 0.24 * n1);
			// soil shows along the kerb and the footway's edge
			col *= mix(0.6, 1.0, smoothstep(0.0, 0.05, min(u - kw, kw + pvw - u)));
			rough = 0.95;
			spec = 0.2;
		} else if (is_kerb || is_edge) {
			col = ka.rgb * (0.92 + 0.14 * kh) * (1.0 - 0.55 * joint);
			if (u < 0.0) {
				// the face: road dirt and tyre black towards the channel
				col *= mix(0.5, 0.95, smoothstep(-0.14, -0.015, u));
			}
			nm = vec3(kn.rg * 2.0 - 1.0, 1.0) * vec3(1.0 - joint, 1.0 - joint, 1.0);
			rough = kn.b;
			ao = kn.a * (1.0 - 0.5 * joint);
		} else {
			col = sa.rgb;
			nm = vec3(sn.rg * 2.0 - 1.0, 1.0);
			rough = sn.b;
			ao = sn.a;
			float t = uf - kw;
			if (kind == 2.0 && t > 0.0 && t < (buff > 0.5 ? 0.8 : 1.2)) {
				// blister paving: 400 mm slabs, 6 x 6 domes of 25 mm at 67 mm centres; red 1.2 m deep at
				// controlled crossings, buff 0.8 m at the others
				vec3 base = buff > 0.5 ? vec3(0.50, 0.38, 0.19) : vec3(0.40, 0.085, 0.055);
				const float P = 0.4 / 6.0;
				vec2 tq = planar ? pc + pco : vec2(t, s);      // (pco: world_origin's share, whole 0.4 m slabs dropped)
				vec2 cell = fract(tq / P) - 0.5;
				float d = length(cell) * P;
				float aa = max(0.0015, fwidth(s) * 0.7);
				float seen = 1.0 - smoothstep(P * 0.25, P * 0.7, fwidth(s));      // domes blur out far away
				float dome = (1.0 - smoothstep(0.0125 - aa, 0.0125 + aa, d)) * seen;
				float ring = smoothstep(0.0125, 0.0125 + aa * 2.0, d) * (1.0 - smoothstep(0.017, 0.024, d)) * seen;
				vec2 sj = (0.5 - abs(fract(tq / 0.4) - 0.5)) * 0.4;
				float tj = 1.0 - smoothstep(aa * 1.5, aa * 3.0, min(sj.x, sj.y));
				col = base * (0.55 + 0.9 * tl) * (1.0 + 0.16 * dome) * (1.0 - 0.3 * ring) * (1.0 - 0.45 * tj);
				nm = normalize(vec3(-normalize(cell + 1e-5) * ring * 0.9, 1.0));
				rough = 0.82;
				ao = 1.0 - 0.3 * ring;
			}
			// dirt gathers against the kerb and along the back edge
			col *= mix(0.86, 1.0, smoothstep(0.0, 0.07, t));
		}
		if (!is_skirt && !is_bank && u >= 0.0) {
			// the open joint behind the kerb, and the edge between verge and footway
			float gap = 1.0 - smoothstep(0.003, 0.008, abs(u - kw));
			if (!paved && pvw > 0.05) {
				gap = max(gap, 1.0 - smoothstep(0.004, 0.012, abs(u - kw - pvw)));
			}
			col *= 1.0 - 0.5 * gap;
			// broad, faint patches (wear, damp, repairs) so no street is one flat tone
			col *= 0.94 + 0.12 * texture(noise_tex, vec2(s * 0.031, u * 0.11 + 0.37)).r;
		}
		// normal map without stored tangents: the surface's own s (texture x) and u (texture y) axes
		vec3 dp1 = dFdx(VERTEX);
		vec3 dp2 = dFdy(VERTEX);
		vec2 fr = (planar && !is_kerb && !is_edge) ? pc : vec2(s, u);
		vec2 du1 = dFdx(fr);
		vec2 du2 = dFdy(fr);
		vec3 nn = normalize(NORMAL);
		if (is_bank) {
			// lit like the lawn it runs into, not as a slope catching the sun
			nn = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		}
		vec3 dp2p = cross(dp2, nn);
		vec3 dp1p = cross(nn, dp1);
		vec3 tt = dp2p * du1.x + dp1p * du2.x;
		vec3 bb = dp2p * du1.y + dp1p * du2.y;
		float inv = inversesqrt(max(max(dot(tt, tt), dot(bb, bb)), 1e-12));
		NORMAL = normalize(tt * inv * nm.x - bb * inv * nm.y + nn * nm.z);
		// Winter snow on town pavements: full snow on grass verges & banks, drifted snow edges on footway/kerb
		float p_wk = winter_snow_factor(season);
		if (p_wk > 0.001 && !is_skirt && u >= -0.02) {
			float p_n = ws_noise(v_world.xz * 0.48 + vec2(5.1, 2.3));
			float sn_p = 0.0;
			if (is_verge || is_bank) {
				sn_p = p_wk * mix(0.82, 0.96, p_n);
			} else {
				// Drifted snow hugging the kerb edge & garden wall edge, lighter dusted footpath along the middle
				float edge_k = max(1.0 - smoothstep(0.0, 0.42, u), smoothstep(back - 0.55, back, u));
				sn_p = p_wk * clamp(edge_k * 0.85 + smoothstep(0.38, 0.82, p_n) * 0.42, 0.0, 0.90);
			}
			col = mix(col, ws_snow_color(v_world, 1.0), sn_p);
			rough = mix(rough, 0.72, sn_p);
			spec = mix(spec, 0.34, sn_p);
		}
		ALBEDO = px_quant(col, pcell, pk);
		ROUGHNESS = clamp(rough, 0.45, 1.0);
		SPECULAR = spec;
		AO = ao;
		AO_LIGHT_AFFECT = 0.5;
		EMISSION = reveal_color.rgb * rv_m.y * 1.2;
	} else {
	// A grass verge between the kerb and the footway (UV2.x = its width; road.gd _pavements).
	float vw = UV2.x;
	if (vw > 0.05 && u > KERB_W && u < KERB_W + vw) {
		vec3 g = use_grass_tex ? texture(grass_tex, vec3(wo_uv(v_world.xz, 3.0), 0.0)).rgb * grass_tint : vec3(0.27, 0.40, 0.15);
		if (pixel_ppm > 0.0 && use_grass_tex) {
			// the grass photo on the world's texel grid, like the lawns it joins
			float gk = px_k(v_world.xz);
			vec3 guv = vec3(wo_uv(px_snap(v_world.xz, gk), 2.5), 0.0);   // (world_origin: journeys)
			g = mix(texture(grass_tex, guv).rgb, textureLod(grass_tex, guv, 0.0).rgb, gk) * grass_tint;   // (mipmapped once the texels are under a pixel: no shimmer)
		}
		float p_wk2 = winter_snow_factor(season);
		vec3 vg = g * (0.88 + 0.24 * n1);
		if (p_wk2 > 0.001) {
			vg = mix(vg, ws_snow_color(v_world, 1.0), p_wk2 * 0.92);
		}
		ALBEDO = vg;
		ROUGHNESS = 0.95;
		SPECULAR = 0.2;
		EMISSION = reveal_color.rgb * rv_m.y * 1.2;
	} else {
	if (vw > 0.05 && u >= KERB_W + vw) {
		u -= vw;              // the footway beyond the verge: as if it began at the kerb
	}
	if (use_strip) {
		float tx;
		float shade = 1.0;
		if (u < 0.0) {
			tx = 0.95;                                       // kerb face: the kerb stones, a little darker
			shade = 0.78;
		} else if (u < KERB_W) {
			tx = mix(0.993, 0.903, u / KERB_W);               // kerb top
		} else {
			tx = mix(0.89, 0.005, clamp((u - KERB_W) / (PAVE_W - KERB_W), 0.0, 1.0));
			if (u > PAVE_W) {
				shade = 0.7;                                  // the skirt down at the back
			}
		}
		vec3 st = strip_layers > 0
			? texture(strip_arr, vec3(tx, s / STRIP_REPEAT, clamp(layer_override >= 0 ? float(layer_override) : floor(UV2.y + 0.5), 0.0, float(strip_layers - 1)))).rgb
			: texture(strip_tex, vec2(tx, s / STRIP_REPEAT)).rgb;
		col = st * shade * (0.92 + 0.16 * n1);
	} else if (u < 0.16) {
		// Kerb stones, 0.9 m long, with thin joints.
		float j = 1.0 - smoothstep(0.0, 0.02, abs(fract(s / 0.9 + 0.5) - 0.5) * 0.9);
		col = vec3(0.47, 0.47, 0.46) * (0.8 + 0.3 * n2) * (1.0 - 0.5 * j);
	} else {
		// Concrete flags 0.6 m across by 0.9 m along, laid in staggered rows, weathered.
		float row = floor((u - 0.16) / 0.6);
		vec2 g = vec2((u - 0.16) / 0.6, s / 0.9 + row * 0.5);
		vec2 f = abs(fract(g) - 0.5);
		float jx = 1.0 - smoothstep(0.0, 0.02, (0.5 - f.x) * 0.6);
		float jy = 1.0 - smoothstep(0.0, 0.02, (0.5 - f.y) * 0.9);
		col = vec3(0.58, 0.57, 0.54) * (0.82 + 0.25 * n1 + 0.1 * n2) * (1.0 - 0.45 * max(jx, jy));
	}
	// Age individual flags, with occasional replacement slabs and sealed utility cuts.
	if (u > 0.0 && u < PAVE_W) {
		vec2 slab = floor(vec2((u-KERB_W)/0.61, s/0.91));
		float age = px_hash(slab+17.0);
		float grit = px_hash(floor(vec2(u,s)*18.0));
		float wear = 1.0-smoothstep(20.0,65.0,length(VERTEX));
		vec3 tint = mix(vec3(0.78,0.73,0.66),vec3(1.12,1.09,1.01),age);
		col *= mix(vec3(1.0),tint*mix(0.94,1.05,grit),wear*0.81);
		float run = floor(s/19.0);
		float cut = abs(mod(s,19.0)-3.0-11.0*px_hash(vec2(run,11.0)))+0.045*grit;
		if (u > KERB_W && cut < 0.31 && px_hash(vec2(run,7.0))<0.52) {
			col = mix(col,vec3(0.125,0.12,0.122)*(0.83+0.26*grit),wear*(cut>0.26 ? 0.94:0.66));
		}
		if (u > PAVE_W-0.15 && grit>0.62) col *= mix(vec3(1.0),vec3(0.47,0.62,0.31),wear);
	}
	float p_wk3 = winter_snow_factor(season);
	if (p_wk3 > 0.001 && u >= -0.02) {
		float p_n3 = ws_noise(v_world.xz * 0.48 + vec2(5.1, 2.3));
		float edge_k3 = max(1.0 - smoothstep(0.0, 0.42, u), smoothstep(PAVE_W - 0.55, PAVE_W, u));
		float sn_p3 = p_wk3 * clamp(edge_k3 * 0.85 + smoothstep(0.38, 0.82, p_n3) * 0.40, 0.0, 0.90);
		col = mix(col, ws_snow_color(v_world, 1.0), sn_p3);
	}
	ALBEDO = col;
	ROUGHNESS = 0.88;
	SPECULAR = 0.3;
	EMISSION = reveal_color.rgb * rv_m.y * 1.2;
	}
	}
}
