shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
#include "res://shaders/grass_season.gdshaderinc"
// V-014 bank strips (bank_mesh.gd; from rail_embankment.gdshader): the terrain's own textures projected in world
// space, the layer from COLOR.r x 10 (0 grass: a canal's grass edge, 6 gravel: its towpath); the skirts down from the
// strip's edge take side_layer. Grass follows the seasons as the terrain's does (grass_season); snow lies on the tops.
// Departure: no pixel-grid snap (terrain's px_snap) yet.

uniform sampler2DArray grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 grass_tint = vec3(1.0);
uniform vec3 gravel_tint = vec3(0.72, 0.68, 0.62);
uniform float side_layer = 1.0;
uniform float dry = 0.35;

varying vec3 v_world;
varying vec3 v_n;
varying float v_layer;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_n = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	v_layer = COLOR.r * 10.0;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	float layer = floor(v_layer + 0.5);
	vec3 nn = normalize(v_n);
	vec3 n = abs(nn);
	n = n / (n.x + n.y + n.z);
	float sc = layer > 0.5 ? 1.2 : 3.0;
	vec3 wq = wo_uv3(v_world, sc);
	vec3 a = texture(grass_tex, vec3(wq.xz, layer)).rgb;
	vec3 b = texture(grass_tex, vec3(wq.xy, side_layer)).rgb;
	vec3 c = texture(grass_tex, vec3(wq.zy, side_layer)).rgb;
	vec3 col = (a * n.y + b * n.z + c * n.x) * (layer > 0.5 ? gravel_tint : grass_tint);
	float big = texture(noise_tex, wo_f(v_world.xz, 0.021)).r;
	float small = texture(noise_tex, wo_f(v_world.xz, 0.17) + v_world.y * 0.1).r;
	if (layer < 0.5) {
		col = mix(col, col * vec3(1.15, 1.0, 0.55), smoothstep(0.55, 0.75, big) * dry);
		col = grass_season(col);
	}
	col *= 0.85 + 0.3 * small;
	float wk = winter_snow_factor(season);
	if (wk > 0.001 && nn.y > 0.55) {
		col = mix(col, ws_snow_color(v_world, nn.y), ws_top_mask(v_world, nn.y, 0.55, 0.80, season) * 0.92);
	}
	ALBEDO = col;
	ROUGHNESS = 0.96;
	SPECULAR = 0.2;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
