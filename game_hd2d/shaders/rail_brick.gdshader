shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// Railway bridge abutments and end walls (rail_bridges.gd): a 1.8 m brick tile (the house kit's dark
// Victorian brick) projected in world space along the wall's own face, turned to Staffordshire blue
// engineering brick on most bridges (`blue`), with soot and water staining running down from under the
// deck (deck_y), green algae where it stays damp, the odd white bloom of salts; dark coping on the tops.

uniform sampler2D brick_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float tile = 1.8;
uniform vec3 tint = vec3(0.78, 0.72, 0.74);
uniform float blue = 1.0;
uniform float deck_y = 0.0;

varying vec3 v_world;
varying vec3 v_n;
varying flat vec3 v_nf;     // the face's normal unblended, the same on every pixel (world_origin's share below)

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_n = NORMAL;
	v_nf = NORMAL;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 n = normalize(v_n);
	vec3 col;
	if (abs(n.y) > 0.7) {
		col = vec3(0.16, 0.155, 0.14) * (0.8 + 0.4 * texture(noise_tex, wo_f(v_world.xz, 0.7)).r);   // weathered coping on top (world_origin: journeys)
	} else {
		vec3 t = normalize(vec3(-n.z, 0.0, n.x));            // along the face
		float u = dot(v_world, t);
		// world_origin: journeys - the origin's share along the face (metres), from the unblended normal on a flat face
		// (a hair of wobble from pixel to pixel x 1e5 m of origin would break the bricks up), else from t
		vec3 nf = normalize(v_nf);
		vec3 tf = normalize(vec3(-nf.z, 0.0, nf.x));
		float uo = dot(world_origin, dot(tf, t) > 0.99999 ? tf.xz : t.xz);
		vec2 uv = vec2(u, v_world.y) / tile;
		vec2 brick_uv = uv + vec2(fract(uo / tile), 0.0);
		if (pixel_ppm > 0.0) {
			brick_uv = px_snap(brick_uv * tile, px_k(uv * tile)) / tile;
		}
		col = textureGrad(brick_tex, brick_uv, dFdx(uv), dFdy(uv)).rgb * tint;
		float l = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, vec3(l) * vec3(0.78, 0.86, 1.08) * 0.9, blue * 0.75);     // blue engineering brick
		col *= 0.8 + 0.35 * texture(noise_tex, uv * 0.13 + vec2(fract(uo / tile * 0.13), 0.0)).r;
		// staining running down from the deck: soot black, damp green lower down, in streaks
		float below = deck_y - v_world.y;
		float sk = texture(noise_tex, vec2(u * 0.9 + fract(uo * 0.9), 0.21)).r;
		float run = (1.5 + 3.5 * sk) * texture(noise_tex, vec2(u * 0.35 + fract(uo * 0.35), 0.73)).r;
		float stain = (1.0 - smoothstep(0.0, run + 0.3, below)) * smoothstep(0.35, 0.65, sk) * step(-0.2, below);
		col = mix(col, vec3(0.03, 0.03, 0.028), stain * 0.75);
		float alg = smoothstep(0.6, 0.8, texture(noise_tex, vec2(u * 0.4 + fract(uo * 0.4), v_world.y * 0.3) + 1.3).r) * smoothstep(1.0, 3.0, below);
		col = mix(col, col * vec3(0.7, 1.0, 0.55), alg * 0.5);
		float salt = smoothstep(0.86, 0.95, texture(noise_tex, vec2(u * 0.05 + fract(uo * 0.05), v_world.y * 0.08) + 7.1).r);
		col = mix(col, vec3(0.5, 0.5, 0.48), salt * 0.25 * smoothstep(0.5, 2.5, below));
	}
	float rb_wk = winter_snow_factor(season);
	if (rb_wk > 0.001 && n.y > 0.55) {
		float rb_sn = ws_top_mask(v_world, n.y, 0.55, 0.80, season) * 0.92;
		col = mix(col, ws_snow_color(v_world, n.y), rb_sn);
	}
	vec2 plane = abs(n.y) > 0.7 ? v_world.xz : vec2(dot(v_world, normalize(vec3(-n.z, 0.0, n.x))), v_world.y);
	ALBEDO = px_quant(col, px_cell(plane), px_k(plane));
	ROUGHNESS = 0.9;
	SPECULAR = 0.25;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
