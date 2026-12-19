shader_type spatial;
render_mode cull_disabled, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// HD-2D industrial units (scripts/hd_industry.gd; owner, 6 Dec 2026: "could it add warehouse/factories?"). Pixel-art tiles
// from tools/make_industrial_pixel_art.py (assets/textures_hd2d/industrial, 160 x 160 texels = 5 m at 32 / m), read texel
// by texel (px_aa), light worked out per texel, the sun's shadow in three flat steps (as the cars and walls). Fork-only.
//   UV  = metres (u along the face, v up from the face's foot; yard: world x / z)
//   UV2 = (layer, mode): mode 0 a repeating tile; 1 a decal at the bottom left of its layer (doors: texels outside the
//         drawing or with alpha < 0.5 are dropped); 2 a wall: bricks (layer `brick_layer`) up to `plinth` m, the cladding
//         layer above, a dark drip line and grime towards the foot; 3 plain COLOR.rgb (lorry cabs, wheels, flashings);
//         4 a repeating tile with alpha (palisade fence: cut out)
uniform sampler2DArray tiles : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float ppm = 32.0;
uniform float tile_size = 160.0;
uniform float brick_layer = 6.0;
uniform float plinth = 1.2;
uniform float shade_tint = 0.3;

varying vec3 v_world;
varying vec3 v_wn;
varying vec2 v_mode;
varying vec3 v_col;
varying float v_spec;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_mode = UV2;
	v_col = COLOR.rgb;
	if (reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	if (reveal_sdf(v_world) > 0.0) {
		discard;
	}
	int mode = int(round(v_mode.y));
	float layer = v_mode.x;
	vec2 p = UV * ppm;                       // texel coordinates, y up
	vec2 dpx = dFdx(p);
	vec2 dpy = dFdy(p);
	vec3 col;
	float alpha = 1.0;
	float spec = 0.08;
	float rough = 0.85;
	if (mode == 3) {
		col = v_col;
		spec = 0.15;
		rough = 0.6;
	} else {
		float ly = layer;
		if (mode == 2 && UV.y < plinth) {
			ly = brick_layer;
		}
		if (mode == 1 && (p.x < 0.0 || p.y < 0.0 || p.x >= tile_size || p.y >= tile_size)) {
			discard;
		}
		// the tiles are drawn top row first: flip so v counts up from the foot
		vec2 q = vec2(p.x, tile_size - p.y);
		vec4 t = px_aa(tiles, q, vec2(dpx.x, -dpx.y), vec2(dpy.x, -dpy.y), vec2(tile_size), ly);
		col = t.rgb;
		alpha = t.a;
		if ((mode == 1 || mode == 4) && alpha < 0.5) {
			discard;
		}
		if (mode == 2) {
			// a dark drip line on the brick's top course, and weathering towards the foot of the cladding
			float tp = floor(p.y);
			if (abs(tp - floor(plinth * ppm)) < 0.5) {
				col *= 0.55;
			}
			float g = clamp(1.0 - (UV.y - plinth) / 1.6, 0.0, 1.0) * step(plinth, UV.y);
			col *= 1.0 - 0.12 * floor(g * 3.0) / 3.0;
			spec = 0.18;
			rough = 0.55;
		}
		if (int(round(layer)) == 4) {            // roof sheets
			spec = 0.2;
			rough = 0.5;
		}
	}
	float ind_wk = winter_snow_factor(season);
	if (ind_wk > 0.001) {
		vec3 iwn = normalize(v_wn);
		float ind_sn = ws_top_mask(v_world, iwn.y, 0.38, 0.70, season) * 0.90;
		if (ind_sn > 0.001) {
			col = mix(col, ws_snow_color(v_world, max(iwn.y, 0.6)), ind_sn);
			rough = mix(rough, 0.72, ind_sn);
			spec = mix(spec, 0.25, ind_sn);
		}
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	v_spec = spec;
	SPECULAR = spec;
	LIGHT_VERTEX = VERTEX + px_light_offset(p, dpx, dpy, dFdx(VERTEX), dFdy(VERTEX)) + px_shadow_lift(NORMAL, VERTEX);
}

const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float att = LIGHT_IS_DIRECTIONAL ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	if (v_spec > 0.0 && ndl > 0.0) {
		vec3 hv = normalize(VIEW + LIGHT);
		float ndh = clamp(dot(NORMAL, hv), 0.0, 1.0);
		SPECULAR_LIGHT += pow(ndh, mix(8.0, 64.0, 1.0 - ROUGHNESS)) * v_spec * att * LIGHT_COLOR * 0.25;
	}
	if (LIGHT_IS_DIRECTIONAL) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		DIFFUSE_LIGHT += SHADE_TINT * shade_tint * sun * shade * smoothstep(0.06, 0.25, mx);
	}
}
