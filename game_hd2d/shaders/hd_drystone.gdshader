shader_type spatial;
render_mode cull_back, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// HD-2D drystone walls (scripts/hd_walls.gd). GIF pass (owner, 29 Nov 2026: a 360 GIF of a grey mossy pixel drystone
// wall, "Copy this"; the Blender voxel sample scratchpad HW_preview/turnaround_vs_gif.png approved "as it is"): grey
// mottled stones, near-black joints, moss, upright coping stones, end caps, stones and joints with ONE voxel of relief.
// Authored tiles at 32 texels per metre (tools/make_wall_pixel_art.py -> assets/textures_hd2d/country): face tiles
// 192 x 32 and end tiles 14 x 32 whose ALPHA is the relief (255 stone face, 140 moss in a joint = half a texel in,
// 0 joint floor = one texel in), coping strips 192 x 16, caps atlas, coping tops. Near by, the relief is marched
// texel by texel (a stone's side wall shows where the view ray meets it, lit by its own normal); every texel is one
// palette colour, Lambert, the sun's shadow in steps. Fork-only file.
//   mode 0  a wall run (hd_walls.gd body mesh): UV = (metres along the run, metres up from the datum 0.15 m under the
//           ground), UV2 = (part, body height here); parts 0 / 5 the two faces, 1 a lid (body top, packing top),
//           2 / 7 the start's / end's end face (UV = metres across, up). A face above the body top is the inset band:
//           dark packing up to pack_h near by, the coping strip beyond cope_near.
//           COLOR = ((strip variant + 0.5) / 4, run seed, 0, 1).
//   mode 1  a coping block (MultiMesh, unit box): instance colour r = (x0 + 0.5) / 256 (strip / caps atlas column),
//           g = (strip variant + 0.5) / 8 (caps: (end sprite x + 0.5) / 256), b 0 upright / 0.5 left cap / 0.75 right
//           cap; collapsed beyond cope_near.
//   mode 2  anything else built of the wall stone (bridges, cattle-grid wing walls, gateposts: the material that
//           replaces MeshLib's "wall"): the face tile projected in world space, tops = coping top.

uniform int mode = 0;
uniform sampler2DArray face_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray end_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray strip_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D caps_tex : source_color, filter_nearest, repeat_disable;
uniform sampler2D ctop_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float n_face = 4.0;
uniform vec2 face_size = vec2(192.0, 32.0);
uniform vec2 end_size = vec2(14.0, 32.0);
uniform vec2 strip_size = vec2(192.0, 16.0);
uniform vec2 ctop_size = vec2(32.0, 16.0);
uniform float ppm = 32.0;
uniform float band_h = 0.5;
uniform float pack_h = 0.21875;
uniform float cope_near = 110.0;
uniform float relief_k = 1.0;                   // 0 = flat faces
uniform vec3 pack_col : source_color = vec3(0.08);
uniform vec3 top_col : source_color = vec3(0.15);
uniform vec3 base_color : source_color = vec3(1.0);   // (furniture.gd sets it on its copies; not used here)
uniform bool debug_parts = false;
uniform float shade_tint = 0.3;

varying vec3 v_world;
varying vec3 v_wn;
varying flat vec3 v_wnf;        // v_wn unblended, the same on every pixel of a face (mode 2: world_origin's share)
varying flat vec4 v_inst;
varying vec3 v_loc;
varying vec3 v_box;
varying vec3 v_sc;
varying vec3 v_ln;
varying float v_spec;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_wnf = v_wn;
	v_inst = COLOR;
	v_ln = NORMAL;
	v_loc = VERTEX;
	v_box = VERTEX;
	v_sc = vec3(1.0);
	if (mode == 1) {
		v_sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
		v_loc = VERTEX * v_sc;
		// (from the rider, not the camera: the same blocks in the sun's shadow pass)
		if (distance(MODEL_MATRIX[3].xyz, reveal_center.xyz) > cope_near) {
			VERTEX = vec3(0.0);
		}
	}
	if (reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

vec4 aa2(sampler2D t, vec2 p, vec2 dpx, vec2 dpy, vec2 size) {
	vec2 pu = px_aa_point(p, dpx, dpy);
	return textureGrad(t, fract(pu / size), dpx / size, dpy / size);
}

int imod(int a, int m) {
	return ((a % m) + m) % m;
}

// The face tile layer of the 6 m tile a texel column lies in (four variants share a seam band: any follows any).
int face_layer(float tx, float seed, bool back) {
	float t = floor(tx / face_size.x);
	int l = int(floor(px_hash(vec2(t * 1.37 + 5.0, seed * 157.0 + 3.0)) * n_face));
	l = clamp(l, 0, int(n_face) - 1);
	return back ? imod(l + 2, int(n_face)) : l;
}

// The texel of a face (which 0) or end (which 1) at texel coordinates p (x along, y up from the datum).
vec4 tile_texel(vec2 p, int which, float seed, bool back, float end_layer) {
	int ty = 31 - imod(int(floor(p.y)), 32);
	if (which == 0) {
		int tx = imod(int(floor(p.x)), int(face_size.x));
		return texelFetch(face_tex, ivec3(tx, ty, face_layer(p.x, seed, back)), 0);
	}
	int ex = clamp(int(floor(p.x)), 0, int(end_size.x) - 1);
	return texelFetch(end_tex, ivec3(ex, ty, int(end_layer)), 0);
}

float relief_depth(float a) {
	return a > 0.8 ? 0.0 : (a > 0.35 ? 0.5 : 1.0);
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 wn = normalize(v_wn);
	// kind 0 coursed face, 1 lid, 2 the inset band (packing / far coping strip), 3 an end face, 4 coping top,
	// 5 coping block
	int kind = 0;
	int part = 0;
	vec2 q = UV;
	vec2 p_o = vec2(0.0);           // mode 2: world_origin's share of p (texels, whole tiles dropped)
	float seed = 0.0;
	bool back = false;
	float end_layer = 0.0;
	if (mode == 0) {
		part = int(UV2.x + 0.5);
		seed = v_inst.g;
		back = part == 5;
		if (part == 1) {
			kind = 1;
		} else if (part == 3) {
			kind = 4;               // the open top of a collapsed section (hd_walls.gd breaks): coping-top stone
		} else if (part == 2 || part == 7) {
			kind = 3;
			end_layer = part == 7 ? 1.0 : 0.0;
		} else if (UV.y > UV2.y + 0.004) {
			kind = 2;
		}
	} else if (mode == 1) {
		kind = 5;
		vec3 an = abs(v_ln);
		q = an.z > max(an.x, an.y) ? v_loc.xy : (an.y > an.x ? v_loc.xz : v_loc.zy);
	} else {
		if (abs(wn.y) < 0.7) {
			vec3 tg = normalize(cross(vec3(0.0, 1.0, 0.0), wn));
			q = vec2(dot(v_world, tg), v_world.y + 0.15);
			// world_origin: journeys - the origin's share along tg, from the unblended normal on a flat face (a hair of
			// wobble from pixel to pixel x 1e5 m of origin would scatter the texels), else from tg; whole tiles dropped
			vec3 tf = normalize(cross(vec3(0.0, 1.0, 0.0), normalize(v_wnf)));
			p_o.x = mod(dot(world_origin, dot(tf, tg) > 0.99999 ? tf.xz : tg.xz), face_size.x / ppm) * ppm;
		} else {
			kind = wn.y > 0.0 ? 4 : 1;
			q = v_world.xz;
			p_o = mod(world_origin, ctop_size / ppm) * ppm;     // (whole tiles at 32 / m: 0, kept for uniformity)
		}
	}
	vec2 dqx = dFdx(q);
	vec2 dqy = dFdy(q);
	vec2 dpx = dqx * ppm;
	vec2 dpy = dqy * ppm;
	vec3 dvx = dFdx(VERTEX);
	vec3 dvy = dFdy(VERTEX);
	vec3 dwx = dFdx(v_world);
	vec3 dwy = dFdy(v_world);
	vec2 p = q * ppm + p_o;
	vec2 wpx = abs(dpx) + abs(dpy);
	float tpp = max(wpx.x, wpx.y);                      // texels per screen pixel
	bool near = distance(v_world, reveal_center.xyz) < cope_near;
	// the face's frame from the screen derivatives (no tangents in the meshes): T along p.x, B along p.y
	vec3 dp2perp = cross(dwy, wn);
	vec3 dp1perp = cross(wn, dwx);
	vec3 Tn = normalize(dp2perp * dqx.x + dp1perp * dqy.x + vec3(1e-7));
	vec3 Bn = normalize(dp2perp * dqx.y + dp1perp * dqy.y + vec3(1e-7));
	vec3 col = top_col;
	vec3 nw = wn;
	if (kind == 0 || kind == 3) {
		int which = kind == 0 ? 0 : 1;
		if (mode == 2) {
			col = px_aa(face_tex, vec2(p.x, -p.y), vec2(dpx.x, -dpx.y), vec2(dpy.x, -dpy.y), face_size, 0.0).rgb;
		} else if (tpp < 0.9 && relief_k > 0.0) {
			// one texel of relief: march the view ray down into the tile's height field
			vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
			vec2 vt = -vec2(dot(V, Tn), dot(V, Bn)) / max(dot(V, wn), 0.12) * relief_k;
			float d0 = relief_depth(tile_texel(p, which, seed, back, end_layer).a);
			vec2 hit = p;
			int side = 0;
			if (d0 > 0.0) {
				hit = p + vt * d0;
				int n = clamp(int(ceil(length(vt) * 3.0)), 2, 12);
				vec2 prev = p;
				for (int i = 1; i <= n; i++) {
					float z = float(i) / float(n);
					vec2 s = p + vt * z;
					float d = relief_depth(tile_texel(s, which, seed, back, end_layer).a);
					if (d <= z + 1e-4) {
						vec2 cs = floor(s);
						vec2 cp = floor(prev);
						if (cs.x != cp.x) {
							side = 1;
						} else if (cs.y != cp.y) {
							side = 2;
						}
						hit = s;
						break;
					}
					prev = s;
				}
			}
			col = tile_texel(hit, which, seed, back, end_layer).rgb;
			if (side == 1) {
				nw = -sign(vt.x) * Tn;
			} else if (side == 2) {
				nw = -sign(vt.y) * Bn;
			}
		} else if (which == 0) {
			float lay = float(face_layer(p.x, seed, back));
			col = px_aa(face_tex, vec2(p.x, -p.y), vec2(dpx.x, -dpx.y), vec2(dpy.x, -dpy.y), face_size, lay).rgb;
		} else {
			col = px_aa(end_tex, vec2(clamp(p.x, 0.0, end_size.x - 0.01), -p.y), vec2(dpx.x, -dpx.y), vec2(dpy.x, -dpy.y), end_size, end_layer).rgb;
		}
	} else if (kind == 2) {
		float r = floor(p.y - UV2.y * ppm);
		vec4 sc = vec4(0.0);
		if (!near) {
			float lay = clamp(floor(v_inst.r * 4.0), 0.0, 3.0);
			sc = px_aa(strip_tex, vec2(p.x, -(p.y - UV2.y * ppm)), vec2(dpx.x, -dpx.y), vec2(dpy.x, -dpy.y), strip_size, lay);
		}
		if (sc.a > 0.5) {
			col = sc.rgb;
		} else if (r < pack_h * ppm) {
			col = pack_col;
		} else {
			discard;
		}
	} else if (kind == 1) {
		col = pack_col;
	} else if (kind == 4) {
		col = aa2(ctop_tex, p, dpx, dpy, ctop_size).rgb;
	} else if (kind == 5) {
		// a coping block: an upright from the strip or an end cap from the caps atlas, texel by texel
		int x0 = int(floor(v_inst.r * 256.0));
		bool cap = v_inst.b > 0.25;
		bool cap_r = v_inst.b > 0.6;
		int sv = int(floor(v_inst.g * 8.0));
		int ex = int(floor(v_inst.g * 256.0));
		int wt = max(int(round(v_sc.x * ppm)), 1);
		int ht = max(int(round(v_sc.y * ppm)), 1);
		int dt = max(int(round(v_sc.z * ppm)), 1);
		int tx = clamp(int(floor((v_box.x + 0.5) * float(wt))), 0, wt - 1);
		int ty = clamp(int(floor(v_box.y * float(ht))), 0, ht - 1);
		int tz = clamp(int(floor((v_box.z + 0.5) * float(dt))), 0, dt - 1);
		vec3 an = abs(v_ln);
		vec4 c;
		if (an.y > max(an.x, an.z)) {
			c = v_ln.y > 0.0 ? texelFetch(ctop_tex, ivec2(imod(x0 + tx, 32), imod(tz, 16)), 0) : vec4(pack_col, 1.0);
			c.a = 1.0;
		} else {
			int cx = x0 + tx;
			if (an.x > an.z) {
				cx = v_ln.x < 0.0 ? x0 : x0 + wt - 1;
			}
			bool outward = cap && an.x > an.z && ((v_ln.x < 0.0 && !cap_r) || (v_ln.x > 0.0 && cap_r));
			if (outward) {
				c = texelFetch(caps_tex, ivec2(ex + clamp(cap_r ? dt - 1 - tz : tz, 0, 13), 15 - ty), 0);
			} else if (cap) {
				c = texelFetch(caps_tex, ivec2(cx, 15 - ty), 0);
			} else {
				c = texelFetch(strip_tex, ivec3(cx, 15 - ty, sv), 0);
			}
		}
		if (c.a < 0.5) {
			discard;
		}
		col = c.rgb;
	}
	if (debug_parts) {
		col = kind == 0 ? vec3(0.6) : kind == 1 ? vec3(0.0, 0.0, 1.0) : kind == 2 ? vec3(1.0, 0.0, 0.0)
			: kind == 3 ? vec3(1.0, 1.0, 0.0) : vec3(0.0, 1.0, 0.0);
	}
	// Winter snow resting on top of drystone walls & coping stones
	float ds_wk = winter_snow_factor(season);
	if (ds_wk > 0.001 && !debug_parts) {
		float ds_sn = ws_top_mask(v_world, nw.y, 0.45, 0.72, season) * 0.93;
		if (kind == 4) {
			ds_sn = max(ds_sn, ds_wk * 0.90);
		} else if (kind == 5 && v_ln.y > 0.45) {
			ds_sn = max(ds_sn, ds_wk * 0.92);
		} else if (kind == 5 && v_box.y > 0.84) {
			// Crisp 2-texel snow overhang along the upper lip of coping blocks
			ds_sn = max(ds_sn, ds_wk * smoothstep(0.84, 0.96, v_box.y) * 0.85);
		}
		if (ds_sn > 0.001) {
			col = mix(col, ws_snow_color(v_world, max(nw.y, 0.65)), ds_sn);
		}
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	// light per texel (the texel's middle), lifted off the face against shadow acne
	LIGHT_VERTEX = VERTEX + px_light_offset(p, dpx, dpy, dvx, dvy) + px_shadow_lift(NORMAL, VERTEX);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.12;
	v_spec = 0.12;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}

// As house_kit.gdshader's light(): Lambert, the sun's shadow in three flat steps, Schlick-GGX specular, and the
// cool shade tint (keep SHADE_TINT / SHADE_TINT_SAT equal to house_kit.gdshader's and props.gdshader's).
const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);
const float SHADE_TINT_SAT = 0.4;

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float att = LIGHT_IS_DIRECTIONAL ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	if (v_spec > 0.0 && ndl > 0.0) {
		vec3 hv = normalize(VIEW + LIGHT);
		float ndh = clamp(dot(NORMAL, hv), 0.0, 1.0);
		float ndv = clamp(dot(NORMAL, VIEW), 1e-3, 1.0);
		float a = max(ROUGHNESS * ROUGHNESS, 1e-3);
		float a2 = a * a;
		float dd = ndh * ndh * (a2 - 1.0) + 1.0;
		float dist = a2 / (PI * dd * dd);
		float vis = 0.5 / mix(2.0 * ndl * ndv, ndl + ndv, a);
		float f0 = 0.16 * v_spec * v_spec;
		float fr = f0 + (clamp(f0 * 16.5, 0.0, 1.0) - f0) * pow(1.0 - clamp(dot(LIGHT, hv), 0.0, 1.0), 5.0);
		SPECULAR_LIGHT += ndl * dist * vis * fr * att * LIGHT_COLOR * SPECULAR_AMOUNT;
	}
	if (LIGHT_IS_DIRECTIONAL) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		float sat = (mx - min(ALBEDO.r, min(ALBEDO.g, ALBEDO.b))) / max(mx, 1e-3);
		float neutral = 1.0 - smoothstep(0.25, 0.45, sat);
		DIFFUSE_LIGHT += SHADE_TINT * shade_tint * sun * shade * mix(SHADE_TINT_SAT, 1.0, neutral) * smoothstep(0.06, 0.25, mx);
	}
}
