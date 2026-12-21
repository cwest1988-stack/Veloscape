shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"

// Per-chunk data (from the world builder)
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D weights_a : filter_linear_mipmap, repeat_disable;   // R forest, G farmland, B rock, A heath
uniform sampler2D weights_b : filter_linear_mipmap, repeat_disable;   // R meadow, G gravel, B park, A mud
uniform float chunk_size = 512.0;
uniform float tex_n = 257.0;
uniform float skirt_depth = 15.0;
uniform float canopy = 0.0;          // 1 = no instanced trees here: draw forests as a raised canopy
// Road ceiling (builder ceiling.py): the highest the ground may be under a road, per texel
// (huge where there's no road). ceil_k = texels between mesh vertices at this LOD.
uniform sampler2D ceiling_tex : filter_nearest, repeat_disable;
uniform bool has_ceiling = false;
uniform int ceil_k = 1;
// (V-014 natural channels, water_banks.gd chan_ceiling) a carved stream's water level - 0.15 at the texels under its
// ribbon (huge elsewhere). Where vertices are chan_k >= 2 texels apart each takes the lowest within +-chan_k, so a
// narrow channel stays open at the far LODs; nearer, the carved heights alone (its banks keep their shape).
uniform sampler2D chan_tex : filter_nearest, repeat_disable;
uniform bool has_chan = false;
uniform int chan_k = 1;

// Shared material layers: 0 grass, 1 meadow, 2 forest floor, 3 soil, 4 rock, 5 heath, 6 gravel, 7 snow, 8 mud
uniform sampler2DArray albedo_array : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_array : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_albedo = false;
uniform bool use_normals = false;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 layer_tint[10];
uniform float layer_scale[10];
uniform float snowline = 2400.0;
uniform float sea_level = -10000.0;   // worlds with the sea (world.json terrain sea_level): the water bed near it is sand
uniform vec3 canopy_color = vec3(0.035, 0.07, 0.025);
// HD-2D far ground tiles (textures.gd far_array, tools/make_pixel_art.py <layer>_far.png): FAR_PPM texels per
// metre, one far tile = FAR_K near tiles across. Drawn texel by texel where the near grid has faded (its texels
// under a screen pixel), so a lawn seen from the drone still shows clumps and flecks (R1 review: it was a smooth
// mipmapped green). The far grid lines up with the near one (8 divides 24 and 32).
uniform sampler2DArray far_array : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_far = false;
const float FAR_PPM = 8.0;
const float FAR_K = 3.0;

// The time of year (main.gd _apply_season; 0 = 1 March, 1 = 1 June, 2 = 1 September, 3 = 1 December). Owner, 5 Dec 2026:
// "make all elements have seasonal effect": grass is fresher in spring, a little sun-dried in late summer, duller and
// greyer through the winter; the field patchwork follows a farming year (grass_season, the crops below).
global uniform float season;

#include "res://shaders/grass_season.gdshaderinc"

varying vec3 v_world;
varying vec2 v_uv;
varying float v_canopy;

vec2 tex_uv(vec2 local) {
	return local / chunk_size * ((tex_n - 1.0) / tex_n) + vec2(0.5 / tex_n);
}

void vertex() {
	v_uv = tex_uv(VERTEX.xz);
	float h = textureLod(height_tex, v_uv, 0.0).r;
	if (has_chan && chan_k >= 2) {
		ivec2 hsz = textureSize(chan_tex, 0);
		ivec2 h0 = ivec2(round(v_uv * vec2(hsz) - 0.5));
		float hmin = 1.0e9;
		for (int dz = -chan_k; dz <= chan_k; dz++) {
			for (int dx = -chan_k; dx <= chan_k; dx++) {
				hmin = min(hmin, texelFetch(chan_tex, clamp(h0 + ivec2(dx, dz), ivec2(0), hsz - 1), 0).r);
			}
		}
		h = min(h, hmin);     // (before the canopy's raise: a stream in a wood stays under its trees)
	}
	float forest = textureLod(weights_a, v_uv, 0.0).r;
	v_canopy = canopy * smoothstep(0.3, 0.75, forest);
	h += v_canopy * 13.0;
	if (has_ceiling && ceil_k == 0) {
		// A prefiltered value per grid vertex, including duplicate skirt vertices.
		ivec2 size_px = textureSize(ceiling_tex, 0);
		ivec2 coord = ivec2(round(VERTEX.xz / chunk_size * vec2(size_px - ivec2(1))));
		h = min(h, texelFetch(ceiling_tex, coord, 0).r);
	} else if (has_ceiling) {
		// Keep roads clear at every LOD: this vertex takes the lowest ceiling within +-ceil_k
		// texels. A triangle covering any road point then has all three corners below that
		// point's road, so the terrain between them can't rise through the road (or a forest
		// canopy cover it).
		ivec2 csz = textureSize(ceiling_tex, 0);
		ivec2 c0 = ivec2(round(v_uv * vec2(csz) - 0.5));
		float cmin = 1.0e9;
		for (int dz = -ceil_k; dz <= ceil_k; dz++) {
			for (int dx = -ceil_k; dx <= ceil_k; dx++) {
				ivec2 q = clamp(c0 + ivec2(dx, dz), ivec2(0), csz - 1);
				cmin = min(cmin, texelFetch(ceiling_tex, q, 0).r);
			}
		}
		h = min(h, cmin);
	}
	VERTEX.y = h - UV2.x * skirt_depth;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// (world_origin: journeys - p = the point in cells with the origin's share of a cell, wo_uv; k = its whole cells, wo_k:
// the cells are hashed by their true index. 120 m cells: the index stays small, so it is not wrapped)
void worley(vec2 p, vec2 k, out float f1, out float f2, out float id) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	f1 = 9.0; f2 = 9.0; id = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = hash22(ip + g + k) * 0.8 + 0.1;
			vec2 r = g + o - fp;
			// Squash cells a little so fields look rectangular-ish rather than round.
			float d = max(abs(r.x), abs(r.y)) * 0.6 + length(r) * 0.4;
			if (d < f1) { f2 = f1; f1 = d; id = hash22(ip + g + k + 17.0).x; }
			else if (d < f2) { f2 = d; }
		}
	}
}

vec3 layer_albedo(int i, vec2 xz, float dist, out vec3 nrm) {
	float s = layer_scale[i];
	vec3 c;
	nrm = vec3(0.0, 0.0, 1.0);
	// (world_origin: journeys - every read takes the origin's share: wo_uv)
	if (use_albedo) {
		vec3 a = texture(albedo_array, vec3(wo_uv(xz, s), float(i))).rgb;
		vec3 b = texture(albedo_array, vec3(wo_uv(xz, s * 5.3) + 0.37, float(i))).rgb;
		c = mix(a, b, 0.25 + 0.35 * smoothstep(20.0, 150.0, dist));
		if (use_normals) {
			nrm = texture(normal_array, vec3(wo_uv(xz, s), float(i))).xyz * 2.0 - 1.0;
		}
	} else {
		float n1 = texture(noise_tex, wo_uv(xz, s * 6.0)).r;
		float n2 = texture(noise_tex, wo_uv(xz, s * 1.3) + 0.5).r;
		float n3 = texture(noise_tex, wo_uv(xz, s * 0.35) + 0.25).r;
		c = vec3(0.62 + 0.45 * n1 + 0.25 * (n2 - 0.5) + 0.22 * (n3 - 0.5) * (1.0 - smoothstep(10.0, 60.0, dist)));
		// fake micro-normal from noise
		float e = 0.004;
		float dx = texture(noise_tex, wo_uv(xz, s * 0.35) + vec2(e, 0.0) + 0.25).r - n3;
		float dz = texture(noise_tex, wo_uv(xz, s * 0.35) + vec2(0.0, e) + 0.25).r - n3;
		nrm = normalize(vec3(-dx * 18.0, -dz * 18.0, 1.0));
	}
	return c * layer_tint[i].rgb;
}

// HD-2D: a ground layer painted in tones of its own colour: broad patches, small clumps, and
// 1 x 2 texel blade / pebble marks close up.
vec3 px_ground(int i, vec2 xz, float k) {
	vec3 base = (use_albedo ? textureLod(albedo_array, vec3(0.5, 0.5, float(i)), 12.0).rgb : vec3(0.62)) * layer_tint[i].rgb;
	vec2 cl = wo_texel(xz, pixel_ppm);        // (world_origin: journeys - the true texel, and the noise's share)
	float tone = 0.5 + (texture(noise_tex, wo_uv(xz, 7.0)).r - 0.5) * 0.7 + (texture(noise_tex, wo_uv(xz, 1.1) + 0.37).r - 0.5) * 0.8;
	float h = px_hash(vec2(cl.x, floor(cl.y / 2.0)));
	tone += (h > 0.9 ? 0.3 : (h < 0.12 ? -0.3 : 0.0)) * k;
	if (i <= 1 && k > 0.6) {
		float fl = px_hash(cl + 91.7);          // lawns and meadows: the odd buttercup and daisy texel
		if (fl > 0.9935) {
			return vec3(0.62, 0.50, 0.05);
		} else if (fl > 0.989) {
			return vec3(0.60, 0.60, 0.52);
		}
	}
	return base * mix(0.66, 1.34, clamp(tone, 0.0, 1.0)) * vec3(1.06, 1.04, 0.92);
}

// How much of the far grid shows here (px_k for FAR_PPM): 1 while a far texel covers a screen pixel or more.
float far_k(vec2 m) {
	vec2 fw = fwidth(m) * FAR_PPM;
	float area = sqrt(max(fw.x * fw.y, 1e-12));
	return (1.0 - smoothstep(0.75, 1.2, area)) * (1.0 - smoothstep(2.2, 3.6, max(fw.x, fw.y)));
}

// HD-2D pixel-art ground: a layer's tile read texel by texel (k = how much of the near grid shows); where the
// near texels have shrunk under a pixel, its far tile (fxz = the point snapped to the far grid by fk), and below
// that the far tile's mipmaps. A broad soft tone (the far tile's small mips at another scale) breaks up repeats.
vec3 px_layer(int i, vec2 xz, float k, vec2 fxz, float fk, out vec3 nrm) {
	nrm = vec3(0.0, 0.0, 1.0);
	if (!use_albedo) {
		return px_ground(i, xz, k);
	}
	float s = layer_scale[i];
	vec3 uvl = vec3(wo_uv(xz, s), float(i));      // (world_origin: journeys - wo_uv on every read)
	vec3 a = mix(texture(albedo_array, uvl).rgb, textureLod(albedo_array, uvl, 0.0).rgb, k);
	vec3 b;
	vec3 bm;
	if (use_far) {
		vec3 fuv = vec3(wo_uv(fxz, s * FAR_K), float(i));
		vec3 f = mix(texture(far_array, fuv).rgb, textureLod(far_array, fuv, 0.0).rgb, fk);
		a = mix(f, a, k);
		b = textureLod(far_array, vec3(wo_uv(xz, s * 7.1) + 0.37, float(i)), 5.0).rgb;
		bm = textureLod(far_array, vec3(0.5, 0.5, float(i)), 12.0).rgb;
	} else {
		b = textureLod(albedo_array, vec3(wo_uv(xz, s * 5.3) + 0.37, float(i)), 2.0).rgb;
		bm = textureLod(albedo_array, vec3(0.5, 0.5, float(i)), 12.0).rgb;
	}
	if (use_normals) {
		nrm = mix(texture(normal_array, uvl), textureLod(normal_array, uvl, 0.0), k).xyz * 2.0 - 1.0;
	}
	return mix(a, a * (b / max(bm, vec3(0.02))), 0.35) * layer_tint[i].rgb;
}

#ifdef LOW_POWER
// Low power mode (Settings.low(), 4 Dec 2026): px_layer's picture from fewer texture reads. Near by (k = 1) only the
// tile's exact texel is read, where the near grid has gone (k = 0) only the far tile, and both only in the band
// between; normal maps only where the near grid shows. The mipmapped reads sit inside branches: their screen
// gradients are only undefined on the one-pixel line where k (or fk) crosses a threshold, and there the read
// weighs under half a percent.
vec3 px_layer_lp(int i, vec2 xz, float k, vec2 fxz, float fk, out vec3 nrm) {
	nrm = vec3(0.0, 0.0, 1.0);
	if (!use_albedo) {
		return px_ground(i, xz, k);
	}
	float s = layer_scale[i];
	vec3 uvl = vec3(wo_uv(xz, s), float(i));      // (world_origin: journeys - wo_uv on every read)
	vec3 a = vec3(0.0);
	if (k > 0.004) {
		a = textureLod(albedo_array, uvl, 0.0).rgb;
		if (use_normals) {
			nrm = mix(nrm, textureLod(normal_array, uvl, 0.0).xyz * 2.0 - 1.0, k);
		}
	}
	if (k < 0.996) {
		if (!use_far || k > 0.004) {
			a = mix(texture(albedo_array, uvl).rgb, a, k);
		}
		if (use_far) {
			vec3 fuv = vec3(wo_uv(fxz, s * FAR_K), float(i));
			vec3 f = vec3(0.0);
			if (fk > 0.004) {
				f = textureLod(far_array, fuv, 0.0).rgb;
			}
			if (fk < 0.996) {
				f = mix(texture(far_array, fuv).rgb, f, fk);
			}
			a = k > 0.004 ? mix(f, a, k) : f;
		}
	}
	vec3 b;
	vec3 bm;
	if (use_far) {
		b = textureLod(far_array, vec3(wo_uv(xz, s * 7.1) + 0.37, float(i)), 5.0).rgb;
		bm = textureLod(far_array, vec3(0.5, 0.5, float(i)), 12.0).rgb;
	} else {
		b = textureLod(albedo_array, vec3(wo_uv(xz, s * 5.3) + 0.37, float(i)), 2.0).rgb;
		bm = textureLod(albedo_array, vec3(0.5, 0.5, float(i)), 12.0).rgb;
	}
	return mix(a, a * (b / max(bm, vec3(0.02))), 0.35) * layer_tint[i].rgb;
}
#endif
void fragment() {
	float texel = 1.0 / tex_n;
	float cell = chunk_size / (tex_n - 1.0);
	float hl = texture(height_tex, v_uv - vec2(texel, 0.0)).r;
	float hr = texture(height_tex, v_uv + vec2(texel, 0.0)).r;
	float hd = texture(height_tex, v_uv - vec2(0.0, texel)).r;
	float hu = texture(height_tex, v_uv + vec2(0.0, texel)).r;
	vec3 n = normalize(vec3(hl - hr, 2.0 * cell, hd - hu));

	float rsdf = reveal_sdf(v_world);
	// VR materialise front: ground whose voxel hasn't arrived yet stays holographic void.
	float rv_aa = length(fwidth(v_world));
	vec2 gc = v_world.xz / 8.0;
	vec2 gfw = max(fwidth(gc), vec2(1e-4));
	float hc = v_world.y / 4.0;
	float hfw = max(fwidth(hc), 1e-4);
	vec2 rv_m = rsdf > 0.0 ? vec2(0.0) : reveal_materialise(v_world, rsdf, rv_aa);
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		// Holographic terrain outside the corridor: black with anti-aliased grid and contour lines.
		float od = max(rsdf, 0.0);
		float dc = length(v_world - reveal_center.xyz);
		float fade = 1.0 - smoothstep(60.0, 1100.0, dc);
		vec2 gl = abs(fract(gc - 0.5) - 0.5) / gfw;
		float grid = 1.0 - min(min(gl.x, gl.y), 1.0);
		float cl = abs(fract(hc - 0.5) - 0.5) / hfw;
		float contour = 1.0 - min(cl, 1.0);
		// A soft glow hugging the corridor so the void doesn't start abruptly.
		float near_glow = exp(-od * 0.6) * 0.1;
		// Lines fade in a few metres away from the corridor so the reveal edge stays crisp.
		fade *= smoothstep(0.0, 6.0, od) * 0.8 + 0.2;
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
		EMISSION = reveal_color.rgb * ((grid * 0.16 + contour * 0.42) * fade + near_glow + rv_m.y);
	} else {
		vec2 xz = v_world.xz;
		float dist = length(v_world - CAMERA_POSITION_WORLD);
		// HD-2D: the ground is painted on a texel grid in world x / z (land cover read at the texel too)
		float pk = px_k(xz);
		float fk = use_far ? far_k(xz) : 0.0;
		vec2 fxz = mix(xz, (floor(xz * FAR_PPM) + 0.5) / FAR_PPM, fk);
		vec2 pcell = px_cell(xz);
		vec2 pxz = px_snap(xz, pk);
		vec2 wuv = v_uv + (pxz - xz) * ((tex_n - 1.0) / tex_n / chunk_size);
		xz = pxz;
		vec4 wa = texture(weights_a, wuv);
		vec4 wb = texture(weights_b, wuv);
		float macro = texture(noise_tex, wo_uv(xz, 1100.0)).r;          // (world_origin: journeys)
		float mid = texture(noise_tex, wo_uv(xz, 130.0) + 0.3).r;
		float slope = 1.0 - n.y;

		float w[10];
		w[0] = max(0.0, 1.0 - (wa.r + wa.g + wa.b + wa.a + wb.r + wb.g + wb.a));
		w[1] = wb.r;
		w[2] = wa.r;
		w[3] = 0.0;
		w[4] = wa.b;
		w[5] = wa.a;
		w[6] = wb.g;
		w[7] = 0.0;
		w[8] = wb.a;
		// beaches (10 Dec 2026): the water bed (and the map's beaches, which the builder puts with it in worlds with the sea)
		// is sand from the waterline up to a few metres above the sea's level, and mud higher up / inland and under the
		// water (the water is see-through: a sand floor made Whitehaven's harbour read as dry sand; sea_level -10000: no sea)
		float sy = v_world.y + (mid - 0.5) * 1.5;
		float sandk = smoothstep(sea_level - 0.5, sea_level + 0.15, v_world.y) * (1.0 - smoothstep(sea_level + 3.5, sea_level + 6.0, sy));
		w[9] = w[8] * sandk;
		w[8] *= 1.0 - sandk;
		float farm = wa.g;

		// Steep ground shows rock; high ground holds snow.
		float rs = smoothstep(0.30, 0.50, slope + (mid - 0.5) * 0.18);
		float snow = smoothstep(snowline - 60.0, snowline + 60.0, v_world.y + (mid - 0.5) * 140.0) * (1.0 - smoothstep(0.38, 0.6, slope));
		float keep = (1.0 - rs) * (1.0 - snow);
		for (int i = 0; i < 10; i++) { w[i] *= keep; }
		farm *= keep;
		w[4] += rs * (1.0 - snow);
		w[7] += snow;

		// Grass is greener in damp hollows, drier on exposed tops (cheap moisture proxy from macro noise).
		vec3 col = vec3(0.0);
		vec3 nt = vec3(0.0);
		float tw = 0.0;
		for (int i = 0; i < 10; i++) {
			if (w[i] > 0.015) {
				vec3 ln = vec3(0.0, 0.0, 1.0);
#ifdef LOW_POWER
				vec3 c;
				if (pixel_ppm > 0.0) {
					c = px_layer_lp(i, xz, pk, fxz, fk, ln);
				} else {
					c = layer_albedo(i, xz, dist, ln);
				}
#else
				vec3 c = pixel_ppm > 0.0 ? px_layer(i, xz, pk, fxz, fk, ln) : layer_albedo(i, xz, dist, ln);
#endif
				if (i == 0) {
					// drier on exposed tops, greener in hollows (HD-2D: a gentler olive-gold swing; the pixel-art turf
					// carries its own colour, and the old blue-green end made lawns lime)
					c *= pixel_ppm > 0.0 ? mix(vec3(1.05, 1.0, 0.88), vec3(0.95, 1.01, 0.97), macro)
						: mix(vec3(1.08, 1.0, 0.82), vec3(0.88, 1.04, 0.92), macro);
				}
				if (i <= 1) {
					c = grass_season(c);        // lawns, verges, meadows
				}
				col += c * w[i];
				nt += ln * w[i];
				tw += w[i];
			}
		}

		// Patchwork fields: each Worley cell gets a crop.
		float f1, f2, fid;
#ifndef LOW_POWER
		worley(wo_uv(xz, 120.0), wo_k(120.0), f1, f2, fid);
		float edge = 1.0 - smoothstep(0.0, 0.05, f2 - f1);
#endif
		if (farm > 0.015) {
#ifdef LOW_POWER
			worley(wo_uv(xz, 120.0), wo_k(120.0), f1, f2, fid);      // (low power: the field pattern only where there are fields)
			float edge = 1.0 - smoothstep(0.0, 0.05, f2 - f1);
#endif
			int crop = int(fid * 6.0);
			int base_layer = 0;
			vec3 tint = vec3(1.0);
			float rows = 0.0;
			// the farming year, each field a few days apart (cs): 0 / 5 pasture, 4 a hay meadow, 1 a spring crop
			// (ploughed in winter), 2 winter cereal (green, gold, stubble, ploughed, new shoots), 3 maize (bare till May)
			float cs = mod(season + (fract(fid * 17.31) - 0.5) * 0.12, 4.0);
			if (crop == 0) { base_layer = 0; tint = vec3(0.95, 1.06, 0.86); }
			else if (crop == 1) {
				rows = 1.0;
				if (cs >= 0.45 && cs < 1.95) { base_layer = 0; tint = vec3(0.78, 1.12, 0.58); }
				else { base_layer = 3; tint = vec3(0.95); }
			}
			else if (crop == 2) {
				rows = 1.0;
				if (cs < 1.85) { base_layer = 1; tint = mix(vec3(0.8, 1.12, 0.6), vec3(1.45, 1.18, 0.55), smoothstep(1.2, 1.45, cs)); }
				else if (cs < 2.3) { base_layer = 1; tint = vec3(1.32, 1.2, 0.8); }          // stubble
				else if (cs < 2.95) { base_layer = 3; tint = vec3(1.0); }                    // ploughed, drilled
				else { base_layer = 3; tint = vec3(0.85, 1.1, 0.7); }                        // new shoots
			}
			else if (crop == 3) {
				base_layer = 3; tint = vec3(1.0); rows = 1.0;
				if (cs >= 0.6 && cs < 2.3) {
					base_layer = 0;
					tint = mix(vec3(0.85, 1.05, 0.7), vec3(0.72, 1.1, 0.5), smoothstep(0.6, 1.1, cs));
					tint = mix(tint, vec3(1.15, 1.05, 0.7), smoothstep(2.0, 2.3, cs));
				}
			}
			else if (crop == 4) { base_layer = 1; tint = vec3(1.2, 1.1, 0.78); }
			else { base_layer = 0; tint = vec3(0.86, 1.0, 0.8); }
			vec3 ln = vec3(0.0, 0.0, 1.0);
#ifdef LOW_POWER
			vec3 c;
			if (pixel_ppm > 0.0) {
				c = px_layer_lp(base_layer, xz, pk, fxz, fk, ln) * tint;
			} else {
				c = layer_albedo(base_layer, xz, dist, ln) * tint;
			}
#else
			vec3 c = (pixel_ppm > 0.0 ? px_layer(base_layer, xz, pk, fxz, fk, ln) : layer_albedo(base_layer, xz, dist, ln)) * tint;
#endif
			if (crop == 0 || crop == 4 || crop == 5) {
				c = grass_season(c);
				if (crop == 4 && cs > 1.08 && cs < 1.4) {          // the hay cut: pale rows drying in June
					float l = dot(c, vec3(0.30, 0.59, 0.11));
					c = mix(c, vec3(l) * vec3(1.25, 1.15, 0.7), 0.35);
					rows = 1.0;
				}
			}
			float ang = fid * 43.0;
			float d = dot(xz, vec2(cos(ang), sin(ang)));
			float dw = dot(world_origin, vec2(cos(ang), sin(ang)));     // (world_origin: journeys - whole turns dropped)
			float stripe = 0.5 + 0.5 * sin(d * 6.2831 / 0.9 + mod(dw * 6.2831 / 0.9, 6.28318531));
			float wide = 0.5 + 0.5 * sin(d * 6.2831 / 12.0 + mod(dw * 6.2831 / 12.0, 6.28318531));
			c *= 1.0 + rows * ((stripe - 0.5) * 0.18 * (1.0 - smoothstep(25.0, 140.0, dist)) + (wide - 0.5) * 0.08);
			c *= 1.0 - 0.3 * edge;
			col += c * farm;
			nt += ln * farm;
			tw += farm;
		}
		col /= max(tw, 1e-3);
		nt = normalize(nt / max(tw, 1e-3));

		// Distant forests read as dark, lumpy canopy.
		if (v_canopy > 0.0) {
			float lump = texture(noise_tex, wo_uv(xz, 22.0)).r * 0.6 + texture(noise_tex, wo_uv(xz, 70.0)).r * 0.4;
			vec3 ccol = canopy_color * (0.6 + 0.9 * lump);
			float c_wk = winter_snow_factor(season);
			if (c_wk > 0.001) {
				ccol = mix(ccol, ws_snow_color(v_world, 0.85), c_wk * smoothstep(0.38, 0.78, lump) * 0.82);
			}
			col = mix(col, ccol, v_canopy);
		}
		col *= 0.86 + 0.28 * macro;

		// Winter blanket of snow across countryside terrain, fields, meadows, and hills (steep cliffs stay rock).
		float wk_ter = winter_snow_factor(season);
		float ter_snow = snow;
		if (wk_ter > 0.001) {
			float drift_n = ws_noise(xz * 0.045 + vec2(3.7, 9.1)) * 0.6 + mid * 0.4;
			float slope_keep = 1.0 - smoothstep(0.28, 0.54, slope + (mid - 0.5) * 0.16);
			// Slightly thinner under deep woodland floor (w[2]) and on sandy beach tide line (w[9]).
			float cover = (1.0 - w[2] * 0.24) * (1.0 - w[9] * 0.65);
			float w_amt = wk_ter * slope_keep * cover * mix(0.76, 0.97, smoothstep(0.18, 0.82, drift_n));
			vec3 sc = ws_snow_color(v_world, n.y);
			col = mix(col, sc, w_amt);
			ter_snow = max(ter_snow, w_amt);
		}

		float nstr = 0.7 * (1.0 - smoothstep(40.0, 260.0, dist));
		vec3 tng = normalize(vec3(n.y, -n.x, 0.0));
		vec3 bit = normalize(cross(tng, n));
		vec3 nf = normalize(n + (tng * nt.x - bit * nt.y) * nstr);

		ALBEDO = px_quant(col, pcell, pk);
		ROUGHNESS = mix(0.95, 0.62, ter_snow);
		SPECULAR = 0.3;
		NORMAL = normalize((VIEW_MATRIX * vec4(nf, 0.0)).xyz);

		EMISSION = reveal_color.rgb * rv_m.y * 1.1;
	}
}
