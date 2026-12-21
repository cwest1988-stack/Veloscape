shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// V-014 bank walls (bank_mesh.gd; from rail_brick.gdshader). UV2.x is the part: 0 the wall face, the house kit's
// brick (1.8 m tile) run along the face by UV.x (metres along the run) and up by height, red, or Staffordshire blue
// engineering brick (`blue`), dark and green with damp near the waterline (UV2.y: height above the water);
// 1 the stone coping, COLOR the local stone's tint, slabs jointed every 0.9 m along UV.x; 2 a culvert mouth, near black.
// Snow lies on the coping in winter.

uniform sampler2D brick_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float tile = 1.8;
uniform vec3 red_tint = vec3(1.08, 0.80, 0.70);
uniform float blue = 0.0;

varying vec3 v_world;
varying vec3 v_n;
varying vec2 v_uv;
varying vec2 v_part;
varying vec3 v_col;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_n = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	v_uv = UV;
	v_part = UV2;
	v_col = COLOR.rgb;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 n = normalize(v_n);
	float part = floor(v_part.x + 0.5);
	vec3 col;
	if (part > 1.5) {
		col = vec3(0.025, 0.026, 0.024);
	} else if (part > 0.5) {
		float nz = texture(noise_tex, v_world.xz * 0.9).r;
		col = v_col * (0.82 + 0.3 * nz);
		float jl = fract(v_uv.x / 0.9);
		float jd = min(jl, 1.0 - jl) * 0.9;            // metres to the nearest slab joint
		col *= mix(0.55, 1.0, smoothstep(0.008, 0.02, jd));
		col = mix(col, col * vec3(0.8, 0.86, 0.7), smoothstep(0.62, 0.8, texture(noise_tex, v_world.xz * 0.11 + 3.1).r) * 0.5);
	} else {
		vec2 uv = vec2(v_uv.x, v_uv.y) / tile;
		vec2 brick_uv = uv;
		if (pixel_ppm > 0.0) {
			brick_uv = px_snap(brick_uv * tile, px_k(uv * tile)) / tile;
		}
		col = textureGrad(brick_tex, brick_uv, dFdx(uv), dFdy(uv)).rgb * red_tint;
		float l = dot(col, vec3(0.3, 0.59, 0.11));
		col = mix(col, vec3(l) * vec3(0.78, 0.86, 1.08) * 0.9, blue * 0.8);
		col *= 0.82 + 0.3 * texture(noise_tex, uv * 0.13).r;
		// damp and algae at the waterline, darker below it
		float above = v_part.y;
		float streak = texture(noise_tex, vec2(v_uv.x * 0.7, 0.37)).r;
		float damp = 1.0 - smoothstep(0.0, 0.18 + 0.35 * streak, above);
		col = mix(col, col * vec3(0.5, 0.62, 0.42), damp * 0.75);
		col *= mix(0.55, 1.0, smoothstep(-0.4, 0.0, above));
		float salt = smoothstep(0.86, 0.95, texture(noise_tex, vec2(v_uv.x * 0.05, v_world.y * 0.08) + 7.1).r);
		col = mix(col, vec3(0.5, 0.5, 0.48), salt * 0.2);
	}
	float wk = winter_snow_factor(season);
	if (wk > 0.001 && n.y > 0.55) {
		col = mix(col, ws_snow_color(v_world, n.y), ws_top_mask(v_world, n.y, 0.55, 0.80, season) * 0.92);
	}
	vec2 plane = v_uv;
	ALBEDO = px_quant(col, px_cell(plane), px_k(plane));
	ROUGHNESS = 0.9;
	SPECULAR = 0.25;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
