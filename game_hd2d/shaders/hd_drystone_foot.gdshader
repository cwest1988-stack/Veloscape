shader_type spatial;
render_mode cull_disabled, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// HD-2D: the plants along a drystone wall's feet (scripts/hd_walls.gd; ref 12: long grass, campion, white stitchwort,
// buttercups, nettles at the foot of every wall). One cut-out pixel-art cell per instance from wfoot_atlas.png
// (tools/make_wall_pixel_art.py, 32 texels per metre), a quad standing on its spot that turns about the vertical to
// face the camera; hard texels (texelFetch). INSTANCE_CUSTOM = the cell (x, y, w, h in atlas texels; w < 0 =
// mirrored); COLOR = (tint, flowering from, flowering to (season / 4), 1 = a flower cell). Seasons from the global
// `season` (0 = 1 March): the flowers show only in their months; the grass goes to straw from late September and
// stays straw through the winter. Fades out towards foot_near from the rider. Fork-only file.
uniform sampler2D atlas : source_color, filter_nearest;
uniform float foot_near = 70.0;
global uniform float season;
varying flat vec4 v_cell;
varying flat vec4 v_inst;
varying flat float v_keep;

const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	vec3 cr = INV_VIEW_MATRIX[0].xyz;
	vec3 right = normalize(vec3(cr.x, 0.0, cr.z) + vec3(1e-5, 0.0, 0.0));
	vec3 wp = origin + right * VERTEX.x * sx + vec3(0.0, VERTEX.y * sy, 0.0);
	v_cell = INSTANCE_CUSTOM;
	v_inst = COLOR;
	float d = distance(origin, reveal_center.xyz);
	v_keep = 1.0 - smoothstep(foot_near * 0.8, foot_near, d);
	if (v_keep <= 0.0 || reveal_sdf(origin) > 0.0) {
		wp = origin;
	}
	VERTEX = (inverse(MODEL_MATRIX) * vec4(wp, 1.0)).xyz;
}

void fragment() {
	if (v_keep < 0.999) {
		ivec2 bq = ivec2(mod(FRAGCOORD.xy, 4.0));
		if ((BAYER[bq.x + bq.y * 4] + 0.5) / 16.0 >= v_keep) {
			discard;
		}
	}
	vec2 cs = abs(v_cell.zw);
	vec2 uv = vec2(v_cell.z < 0.0 ? 1.0 - UV.x : UV.x, UV.y);
	vec2 tx = min(floor(uv * cs), cs - 1.0);
	vec4 s = texelFetch(atlas, ivec2(v_cell.xy + tx), 0);
	if (s.a < 0.5) {
		discard;
	}
	vec3 col = s.rgb;
	bool flower_cell = v_inst.a > 0.5;
	bool petal = flower_cell && !(col.g >= col.r && col.g >= col.b);
	if (petal) {
		float f0 = v_inst.g * 4.0;
		float f1 = v_inst.b * 4.0;
		if (season < f0 || season > f1) {
			discard;
		}
	} else {
		// grass: summer green -> straw (late September on) -> pale straw through the winter -> green from March
		float k = smoothstep(2.05, 2.75, season) * (1.0 - smoothstep(3.80, 3.98, season));
		float l = dot(col, vec3(0.30, 0.59, 0.11));
		vec3 straw = vec3(l) * vec3(1.55, 1.25, 0.62) + vec3(0.010, 0.008, 0.0);
		col = mix(col, straw, k * 0.8);
	}
	float f_wk = winter_snow_factor(season);
	if (f_wk > 0.001) {
		float tip = smoothstep(0.75, 0.12, UV.y);
		col = mix(col, vec3(0.84, 0.89, 0.96), f_wk * mix(0.35, 0.88, tip));
	}
	ALBEDO = col * v_inst.r;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	// lit like a surface facing up and a little towards the viewer (sprite_tree.gdshader)
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz + vec3(0.0, 0.0, 0.7));
}
