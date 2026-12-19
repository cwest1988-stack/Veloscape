shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// HD-2D pixel hedgerows (owner, 29 Nov 2026: "i want the exact same pixel style heges and walls. make them", with
// the overgrown hawthorn / hazel lane of reference picture 11). scripts/hedge_rows.gd builds, per run of hedge:
//   body   the swept hedge (CUSTOM0.z = -1): UV = metres along the run / round its arch, read on the art's texel
//          grid (32 / m, the house kit's) from hedge_tile.png: leaf rosettes in three layers over a near-black
//          interior, a winter tangle of twigs under them;
//   cards  quads baked into the same mesh (VERTEX = the card's foot, CUSTOM0.xy = the corner's offset in metres,
//          z = kind, w = a random number; UV = atlas texel of the corner) that turn about the vertical to face the
//          camera: leafy clumps and tall shoots along the top and the upper faces (the ragged outline), and the
//          plants along the hedge's feet (long grass, nettles, cow parsley, brambles, flowers).
// The art holds CODES (tools/make_hedge_pixel_art.py): R tone x 32 (+8 = a twig under this leaf), G class x 16,
// B the leaf cluster's own random number, A drawn. The colour comes from hedge_pal.png: palette x 12 + month
// (0 = March) by the global season, every cluster a little ahead or behind (so leaves turn and fall cluster by
// cluster), the species by world-space patches (hawthorn with hazel, field maple and holly; privet for gardens).
// Light per texel (the house kit's px_light_offset), the sun in hard steps (light()), no specular.

global uniform float season;
uniform sampler2D body_tex : filter_nearest, repeat_enable;
uniform sampler2D body_low_tex : filter_nearest, repeat_enable;
uniform sampler2D cards_tex : filter_nearest, repeat_disable;
uniform sampler2D cards_cov : filter_linear_mipmap, repeat_disable;   // the same atlas, mipmapped: coverage far off
uniform sampler2D pal : source_color, filter_nearest, repeat_disable;
uniform bool evergreen = false;       // a garden hedge: privet, neat
uniform float art_ppm = 32.0;
uniform float tile_texels = 64.0;
uniform vec2 atlas_size = vec2(512.0, 512.0);
uniform float gain = 1.2;             // albedo x this (calibrated against the reference in game)
uniform float sat = 0.8;             // saturation kept: the scene's grade (warmth, +16% saturation) made the
                                      // palette's olives mustard; the reference's hedges are a muted sage / khaki
uniform float shadow_push = 0.35;     // m: the sun-facing twin of a card is pushed back along the sun's rays

const int C_HOLE = 0;
const int C_LEAF = 1;
const int C_TWIG = 2;
const int C_SPOT = 3;
const int C_IVY = 4;
const int C_GRASS = 5;
const int C_NETTLE = 6;
const int C_UMBEL = 7;
const int C_STEM = 8;
const int C_BLEAF = 9;
const int C_CANE = 10;
const int C_BFRUIT = 11;
const int C_PINK = 12;
const int C_YELLOW = 13;
const int C_WHITE = 14;
const int C_OUTLINE = 15;
// palette rows (hedge_art.json "palettes")
const int P_HOLE = 0;
const int P_HAW = 1;
const int P_HAZ = 2;
const int P_MAP = 3;
const int P_HOLLY = 4;
const int P_IVY = 5;
const int P_TWIG = 6;
const int P_PRIVET = 7;
const int P_SPOT = 8;
const int P_GRASS = 9;
const int P_NETTLE = 10;
const int P_UMBEL = 11;
const int P_STEM = 12;
const int P_BLEAF = 13;
const int P_CANE = 14;
const int P_BFRUIT = 15;
const int P_PINK = 16;
const int P_YELLOW = 17;
const int P_WHITE = 18;
const int P_OUTLINE = 19;
const int P_DEAD = 20;
// card kinds (CUSTOM0.z; hedge_rows.gd)
const float K_LEAF = 0.0;
const float K_PRIVET = 1.0;
const float K_GRASS = 2.0;
const float K_NETTLE = 3.0;
const float K_UMBEL = 4.0;
const float K_BRAMBLE = 5.0;
const float K_FLOWERS = 6.0;
const float K_SPRAY = 7.0;

varying vec3 v_world;
varying flat float v_kind;
varying flat float v_rnd;
varying float v_h;
varying flat float v_tint;
varying float v_bulge;

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float h31(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

// world_origin: journeys. Every noise here is of WORLD position, so it is value noise at the true lattice cell:
// p = the point in cells with the origin's share of a cell (wo_uv3), k = its whole cells (wo_k3), x / z wrapped to
// 4096 for the hash (y never moves). The same as hedge_row.gdshader.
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

// -1..1: big lumps (~2.4 m), bushes (~0.9 m) and small clumps (~0.4 m): the same as hedge_row.gdshader (p = a world
// position)
float bulge(vec3 p) {
	return (vnoise3_k(wo_uv3(p, 2.4), wo_k3(2.4)) - 0.5) * 2.0 * 0.42 + (vnoise3_k(wo_uv3(p, 0.9) + 11.3, wo_k3(0.9)) - 0.5) * 2.0 * 0.40
		+ (vnoise3_k(wo_uv3(p, 0.4) - 5.7, wo_k3(0.4)) - 0.5) * 2.0 * 0.18;
}

void vertex() {
	v_kind = CUSTOM0.z;
	v_rnd = CUSTOM0.w;
	v_h = UV2.y;
	v_tint = COLOR.r;
	vec3 org = MODEL_MATRIX[3].xyz;            // the tile node only moves (no turn or scale)
	vec3 wp = VERTEX + org;
	vec3 wn = normalize(NORMAL);
	float amp = COLOR.a * 0.5;
	if (v_kind < -0.5) {
		float foot = smoothstep(0.0, 0.18, v_h);
		float b = bulge(wp);
		v_bulge = b;
		vec3 t1 = normalize(abs(wn.y) < 0.9 ? cross(wn, vec3(0, 1, 0)) : cross(wn, vec3(1, 0, 0)));
		vec3 t2 = cross(wn, t1);
		float e = 0.25;
		float g1 = (bulge(wp + t1 * e) - b) / e * amp * foot;
		float g2 = (bulge(wp + t2 * e) - b) / e * amp * foot;
		wp += wn * b * amp * foot;
		NORMAL = normalize(wn - t1 * g1 - t2 * g2);
	} else {
		bool plant = v_kind >= K_GRASS - 0.5 && v_kind < K_FLOWERS + 0.5;
		if (!plant) {
			// a card on the hedge moves with the body's bulge where it stands
			float b = bulge(wp);
			v_bulge = b;
			wp += wn * b * amp * smoothstep(0.0, 0.3, v_h);
		} else {
			v_bulge = 0.0;
		}
		vec3 cr = INV_VIEW_MATRIX[0].xyz;
		vec3 right = normalize(vec3(cr.x, 0.0, cr.z) + vec3(1e-5, 0.0, 0.0));
		float cx = CUSTOM0.x;
		float cy = CUSTOM0.y;
		if (plant || v_kind > K_SPRAY - 0.5) {
			// sway in whole texels, the top most (the art stays crisp)
			float top = clamp(UV2.x, 0.0, 1.0);
			cx += round(sin(TIME * 1.6 + v_rnd * 40.0 + wo_phase(wp.xz, vec2(0.35, 0.2))) * 1.4 * top) / art_ppm;
		}
		wp += right * cx + vec3(0.0, cy, 0.0);
		if (PROJECTION_MATRIX[3][3] > 0.5) {
			// the sun's shadow pass: back along the rays, so the camera-facing card is not shadowed by its own twin
			vec3 away = -INV_VIEW_MATRIX[2].xyz;
			wp += away * shadow_push;
		}
	}
	v_world = wp;
	if (reveal_cull_vertex(wp)) {
		wp = org;
	}
	VERTEX = wp - org;
}

vec4 pc(int p, int m, int t) {
	return texelFetch(pal, ivec2(clamp(t, 0, 7), p * 12 + m), 0);
}

int month_of(float x) {
	return int(mod(floor(x), 12.0));
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	bool body = v_kind < -0.5;
	// texel coordinates (body: metres along / round the hedge x 32; card: atlas texels), and their derivatives
	// taken here, outside any branch
	vec2 p = body ? UV * art_ppm : UV;
	vec2 dpx = dFdx(p);
	vec2 dpy = dFdy(p);
	vec3 dvx = dFdx(VERTEX);
	vec3 dvy = dFdy(VERTEX);
	vec2 wpx = abs(dpx) + abs(dpy);
	// 1 while a texel covers about a pixel or more (by its AREA, and never when one side is far under a pixel: a
	// surface seen edge-on would otherwise draw its texels as long streaks)
	float area = sqrt(max(wpx.x * wpx.y, 1e-12));
	float fine = (1.0 - smoothstep(0.8, 1.3, area)) * (1.0 - smoothstep(2.0, 3.2, max(wpx.x, wpx.y)));
	if (body) {
		// the body seen nearly edge-on (its top from the chase camera, a face running away): its texels would be thin
		// streaks; there it is the dark inside of the hedge between the cards, its mean colour
		fine *= 1.0 - smoothstep(3.0, 5.5, max(wpx.x, wpx.y) / max(min(wpx.x, wpx.y), 1e-4));
	}
	vec4 code;
	if (body) {
		ivec2 bt = ivec2(mod(floor(p), vec2(tile_texels)));
		code = evergreen ? texelFetch(body_low_tex, bt, 0) : texelFetch(body_tex, bt, 0);
	} else {
		code = texelFetch(cards_tex, ivec2(floor(p)), 0);
		float cov = texture(cards_cov, p / atlas_size).a;
		if ((fine > 0.5 ? code.a : cov) < 0.5) {
			discard;
		}
	}
	int R = int(code.r * 255.0 + 0.5);
	int cls = int(code.g * 255.0 + 0.5) / 16;
	int tone = R / 32;
	bool under = ((R / 8) % 4) >= 1;
	float crnd = code.b;

	// which plant this bit of hedge is: mostly hawthorn, patches of hazel and field maple, some holly; the edges
	// of a patch run between leaf clusters (each cluster's own number moves it a little)
	// (world_origin: journeys - the patches, ivy and the stretch's timing with the origin's share)
	float zone = vnoise3_w(v_world, vec3(0.16, 0.05, 0.16), 3.7) + (crnd - 0.5) * 0.10;
	float zone2 = vnoise3_w(v_world, vec3(0.21, 0.05, 0.21), -8.1) + (crnd - 0.5) * 0.06;
	int sp = P_HAW;
	if (evergreen || v_kind == K_PRIVET) {
		sp = P_PRIVET;
	} else if (zone2 > 0.80) {
		sp = P_HOLLY;
	} else if (zone > 0.70) {
		sp = P_HAZ;
	} else if (zone < 0.24) {
		sp = P_MAP;
	}
	float ivy_k = vnoise3_w(v_world, vec3(0.35, 0.5, 0.35), 21.0);
	float local = h21(wo_cell(v_world.xz, 6.0)) - 0.5;            // each stretch a little ahead or behind
	float mf = mod(season, 4.0) * 3.0 + local * 0.5;           // months since 1 March
	int m = month_of(mf);
	int ml = month_of(mf + (crnd - 0.5) * 1.4);                // this leaf cluster's month

	vec4 c = vec4(0.0);
	bool drawn = true;
	if (cls == C_IVY && ivy_k > 0.62 && sp != P_PRIVET) {
		c = pc(P_IVY, m, tone);
	} else if (cls == C_LEAF || cls == C_IVY || cls == C_SPOT || cls == C_OUTLINE) {
		c = cls == C_OUTLINE ? pc(P_OUTLINE, m, 0) : pc(sp, ml, tone);
		if (cls == C_SPOT && sp == P_HAW) {
			vec4 s2 = pc(P_SPOT, ml, tone);
			if (s2.a > 0.5 && c.a > 0.5 || s2.a > 0.5 && ml >= 9) {
				c = s2;       // May blossom; haws stay on the bare twigs into winter
			}
		}
		// the cluster's leaves are off: a few dried ones hang on, else the twig under them, else the hedge's inside
		vec4 leaf_now = pc(sp, ml, tone);
		if (leaf_now.a < 0.5 && !(cls == C_SPOT && c.a > 0.5 && ml >= 9)) {
			if (crnd < 0.11 && cls != C_OUTLINE) {
				c = pc(P_DEAD, m, tone);
			} else if (under) {
				c = pc(P_TWIG, m, tone - 1);
			} else if (body) {
				c = pc(P_HOLE, m, min(tone, 1));
			} else {
				drawn = false;
			}
		}
	} else if (cls == C_HOLE) {
		c = pc(P_HOLE, m, tone);
	} else if (cls == C_TWIG) {
		c = pc(P_TWIG, m, tone);
	} else {
		int pp = cls == C_GRASS ? P_GRASS : cls == C_NETTLE ? P_NETTLE : cls == C_UMBEL ? P_UMBEL : cls == C_STEM ? P_STEM
			: cls == C_BLEAF ? P_BLEAF : cls == C_CANE ? P_CANE : cls == C_BFRUIT ? P_BFRUIT : cls == C_PINK ? P_PINK
			: cls == C_YELLOW ? P_YELLOW : P_WHITE;
		c = pc(pp, cls == C_GRASS || cls == C_CANE ? m : ml, tone);
		if (c.a < 0.5) {
			// out of season: flowers go; a dead nettle / cow parsley keeps its stalk as dry stem
			if (cls == C_NETTLE || cls == C_UMBEL) {
				c = pc(P_STEM, m, tone - 1);
				drawn = crnd < 0.5;
			} else {
				drawn = false;
			}
		}
	}
	if (!drawn) {
		discard;
	}
	// far away (a texel under a pixel): the season's mean colour, so nothing shimmers
	vec3 col = c.rgb;
	if (fine < 0.999) {
		int fp = body ? sp : (v_kind == K_GRASS || v_kind == K_FLOWERS) ? P_GRASS : v_kind == K_NETTLE ? P_NETTLE
			: v_kind == K_UMBEL ? P_STEM : v_kind == K_BRAMBLE ? P_BLEAF : sp;
		vec4 mean = texelFetch(pal, ivec2(body ? 8 : 9, fp * 12 + m), 0);
		if (!body && mean.a < 0.5) {
			mean = texelFetch(pal, ivec2(9, P_TWIG * 12 + m), 0);
		}
		col = mix(mean.rgb, col, fine);
	}
	col *= gain * mix(0.92, 1.06, v_tint);
	col = max(mix(vec3(dot(col, vec3(0.2126, 0.7152, 0.0722))), col, sat), vec3(0.0));
	// the hedge's foot is in its own shade (cheap occlusion), in whole steps
	if (body) {
		col *= v_h < 0.12 ? 0.62 : (v_h < 0.3 ? 0.82 : 1.0);
	}
	// Winter snow cap along the top of hedgerows and frosted top shoots/plants
	float h_wk = winter_snow_factor(season);
	if (h_wk > 0.001 && cls != C_HOLE && cls != C_OUTLINE) {
		vec3 wn_h = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		float h_sn = 0.0;
		if (body) {
			float top_s = smoothstep(0.30, 0.72, wn_h.y) * smoothstep(0.42, 0.78, v_h);
			float drift_s = smoothstep(0.22, 0.70, crnd + (v_h - 0.5) * 0.5);
			h_sn = h_wk * clamp(top_s * 0.94 + smoothstep(0.72, 0.94, v_h) * drift_s * 0.85, 0.0, 0.94);
		} else {
			bool is_foot_plant = v_kind >= K_GRASS - 0.5 && v_kind < K_FLOWERS + 0.5;
			if (is_foot_plant) {
				h_sn = h_wk * smoothstep(0.35, 0.85, UV2.x) * 0.78;
			} else {
				h_sn = h_wk * smoothstep(0.50, 0.82, v_h) * smoothstep(0.25, 0.75, UV2.x) * 0.88;
			}
		}
		if (h_sn > 0.001) {
			col = mix(col, ws_snow_color(v_world, max(wn_h.y, 0.65)), h_sn);
		}
	}
	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	// each leaf cluster catches the light at its own angle: its normal turned by its own number (so the sun's steps
	// fall cluster by cluster, not across them); Godot flips NORMAL on a back face, these point out of the hedge
	// whichever side shows, so that is undone
	vec3 jit = vec3(fract(crnd * 13.71), fract(crnd * 7.37 + 0.3), fract(crnd * 3.19 + 0.6)) - 0.5;
	vec3 vn = normalize(NORMAL + (VIEW_MATRIX * vec4(jit, 0.0)).xyz * (body ? 0.4 : 0.32));
	if (!FRONT_FACING) {
		vn = -vn;
	}
	NORMAL = vn;
	LIGHT_VERTEX = VERTEX + px_light_offset(p, dpx, dpy, dvx, dvy) + px_shadow_lift(vn, VERTEX);
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}

// The sun in hard steps (a pixel artist's three tones of light), its shadow in three flat steps (px_shadow_step),
// and the cool shade tint of the house kit (keep equal to house_kit.gdshader's SHADE_TINT).
const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float st = ndl < 0.0 ? 0.0 : (ndl < 0.3 ? 0.4 : (ndl < 0.62 ? 0.72 : 1.0));
	float att = LIGHT_IS_DIRECTIONAL ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += st * att * LIGHT_COLOR / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		DIFFUSE_LIGHT += SHADE_TINT * sun * (1.0 - clamp(st * att * 3.0, 0.0, 1.0)) * 0.4;
	}
}
