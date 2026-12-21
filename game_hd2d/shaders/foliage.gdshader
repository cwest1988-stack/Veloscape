shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// Leaf cards for trees, bushes and hedges. Instance colour tints the foliage.

uniform sampler2D leaf_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 base_color : source_color = vec3(0.32, 0.45, 0.16);
uniform float wind_strength = 1.0;
uniform float translucency = 0.35;
uniform float alpha_cut = 0.45;
uniform float fade_distance = 0.0;   // >0: dissolve out towards this distance (ground cover)
uniform bool up_normals = false;      // light like the ground (grass)

varying vec3 v_normal_view;
varying float v_height;
varying float v_gate;

void vertex() {
	v_height = VERTEX.y;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float phase = dot(NODE_POSITION_WORLD.xz + MODEL_MATRIX[3].xz, vec2(0.071, 0.053));
	// world_origin: journeys - both positions move with the scene, so the origin's share counts twice (each wave wrapped
	// to whole turns on its own)
	float po = dot(world_origin, vec2(0.071, 0.053)) * 2.0;
	float sway = sin(TIME * 1.3 + phase + mod(po, 6.28318531)) * 0.6
		+ sin(TIME * 2.7 + phase * 1.7 + mod(po * 1.7, 6.28318531) + wp.y * 0.3) * 0.4;
	float bend = smoothstep(0.2, 1.0, VERTEX.y) * 0.012 * wind_strength;
	VERTEX.x += sway * bend;
	VERTEX.z += sway * bend * 0.6;
	// Small leaf flutter.
	VERTEX += NORMAL * sin(TIME * 5.0 + wo_phase(wp.xz, vec2(2.1, 1.7))) * 0.004 * wind_strength;
	v_normal_view = up_normals ? normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz) : normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// Plants appear whole once their base is inside the corridor (no floating slices).
	v_gate = reveal_sdf(MODEL_MATRIX[3].xyz);
	if (v_gate > 0.0 || reveal_cull_vertex((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec3 rv_wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float rsdf = v_gate;
	// VR materialise: the plant builds up from the ground as the corridor reaches it.
	vec2 rv_m = reveal_build(rsdf, v_height);
	if (rv_m.x < 0.5) {
		discard;
	}
	vec2 p = UV * 64.0;
	vec2 dx = dFdx(p);
	vec2 dy = dFdy(p);
	vec2 uv = pixel_ppm > 0.0 ? px_aa_point(p, dx, dy) / 64.0 : UV;
	vec4 leaf = textureGrad(leaf_tex, uv, dFdx(UV), dFdy(UV));
	// Alpha scissor with alpha-to-coverage: smooth leaf edges when MSAA is on.
	ALPHA = leaf.a;
	if (fade_distance > 0.0) {
		ALPHA *= 1.0 - smoothstep(fade_distance * 0.6, fade_distance, length(VERTEX));
	}
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(leaf_tex, 0));
	// Darker, cooler foliage deep inside / lower in the crown.
	float inner = mix(0.62, 1.0, smoothstep(0.25, 0.95, v_height));
	ALBEDO = px_quant(leaf.rgb * base_color * COLOR.rgb * inner, floor(p), 1.0 - px_aa_fade(dx, dy));
	NORMAL = v_normal_view;
	ROUGHNESS = 0.8;
	SPECULAR = 0.25;
	BACKLIGHT = base_color * COLOR.rgb * translucency;
	EMISSION += reveal_color.rgb * rv_m.y * 1.2;
}
