shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// Railway embankments (rail_bridges.gd): the terrain's own grass texture projected three ways in world
// space (the sides are steep), rougher and drier in patches like an unmown railway bank; takes part in
// the holo reveal like the terrain.

uniform sampler2DArray grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 grass_tint = vec3(1.0);
uniform float layer = 0.0;          // terrain texture layer: 0 grass (banks), 6 gravel (ballast)
uniform float side_layer = 1.0;
uniform float dry = 0.6;

varying vec3 v_world;
varying vec3 v_n;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_n = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 n = abs(normalize(v_n));
	n = n / (n.x + n.y + n.z);
	float sc = layer > 0.5 ? 1.2 : 3.0;
	vec3 wq = wo_uv3(v_world, sc);      // (world_origin: journeys - every projection takes the origin's share)
	vec3 a = texture(grass_tex, vec3(wq.xz, layer)).rgb;
	vec3 b = texture(grass_tex, vec3(wq.xy, side_layer)).rgb;
	vec3 c = texture(grass_tex, vec3(wq.zy, side_layer)).rgb;
	vec3 col = (a * n.y + b * n.z + c * n.x) * grass_tint;
	float big = texture(noise_tex, wo_f(v_world.xz, 0.021)).r;
	float small = texture(noise_tex, wo_f(v_world.xz, 0.17) + v_world.y * 0.1).r;
	col = mix(col, col * vec3(1.15, 1.0, 0.55), smoothstep(0.55, 0.75, big) * dry);   // dry tussocks
	col *= 0.85 + 0.3 * small;
	vec2 plane = n.y >= max(n.x, n.z) ? v_world.xz : (n.x > n.z ? v_world.zy : v_world.xy);
	ALBEDO = px_quant(col, px_cell(plane), px_k(plane));
	ROUGHNESS = 0.96;
	SPECULAR = 0.2;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
