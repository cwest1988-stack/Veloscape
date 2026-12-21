shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/reveal.gdshaderinc"
// Lakes and rivers: depth-tinted, animated ripples, fresnel reflection of the sky.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;
uniform vec3 shallow_color : source_color = vec3(0.16, 0.24, 0.22);
uniform vec3 deep_color : source_color = vec3(0.03, 0.07, 0.09);
uniform float flow_speed = 0.0;   // rivers flow along UV.y
// (V-014) a small stream in its shallow channel (water.gd stream_mat): read as at least min_depth deep, so it is water's
// colour, not the pale shallows; less foam, more opaque. The defaults leave lakes, rivers and the canal as they were.
uniform float min_depth = 0.0;
uniform float foam_k = 1.0;
uniform float alpha_min = 0.55;
// ... and where it runs into a wider river (water.gd: UV.x 0 -> 1 over its last FADE_LEN m) it fades to that river's
// look, fade_color its shallows, so no line where the two meet.
uniform bool fade_on = false;
uniform vec3 fade_color : source_color = vec3(0.22, 0.27, 0.22);

varying vec3 v_world;
varying float v_fade;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_fade = fade_on ? clamp(UV.x, 0.0, 1.0) : 0.0;
}

void fragment() {
	vec3 rv_wp = v_world;
	float rsdf = reveal_sdf(rv_wp);
	vec2 rv_m = reveal_materialise(rv_wp, rsdf, length(fwidth(rv_wp)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec2 p = v_world.xz;
	vec2 flow = vec2(0.0, TIME * flow_speed);
	float t = TIME * 0.03;
	// (world_origin: journeys - the ripples take the origin's share)
	float h1 = texture(noise_tex, wo_f(p, 0.045) + vec2(t, t * 0.7) + flow * 0.05).r;
	float h2 = texture(noise_tex, wo_f(p, 0.11) - vec2(t * 1.3, -t) + flow * 0.1).r;
	float h3 = texture(noise_tex, wo_f(p, 0.37) + vec2(-t * 2.1, t * 1.7)).r;
	float e = 0.01;
	float hx = texture(noise_tex, wo_f(p + vec2(e * 20.0, 0.0), 0.11) - vec2(t * 1.3, -t) + flow * 0.1).r;
	float hz = texture(noise_tex, wo_f(p + vec2(0.0, e * 20.0), 0.11) - vec2(t * 1.3, -t) + flow * 0.1).r;
	vec3 n = normalize(vec3((h2 - hx) * 3.0 + (h1 - 0.5) * 0.3, 1.0, (h2 - hz) * 3.0 + (h3 - 0.5) * 0.3));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	// Water depth from the depth buffer.
	float depth_raw = texture(depth_texture, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, depth_raw, 1.0);
	vec4 view = INV_PROJECTION_MATRIX * ndc;
	view.xyz /= view.w;
	float water_depth = clamp(-view.z - (-VERTEX.z), 0.0, 50.0);
	float dt = 1.0 - exp(-max(water_depth, min_depth * (1.0 - v_fade)) * 0.35);
	ALBEDO = mix(mix(shallow_color, fade_color, v_fade), deep_color, dt);
	ALPHA = clamp(max(mix(alpha_min, 0.55, v_fade), 0.55 + dt * 0.45), 0.0, 0.97);
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.65;
	// Foam line at the shore.
	float foam = (1.0 - smoothstep(0.0, 0.35, water_depth)) * smoothstep(0.4, 0.7, h3);
	ALBEDO = mix(ALBEDO, vec3(0.8), foam * 0.5 * mix(foam_k, 1.0, v_fade));
	EMISSION += reveal_color.rgb * rv_m.y;
}
