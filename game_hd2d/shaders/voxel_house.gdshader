shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/reveal.gdshaderinc"

// Voxel Village buildings (scripts/voxel_houses.gd):
// - albedo_tex holds the daytime / unlit look (baked-lit windows replaced with dark reflective glass).
// - glow_tex holds the warm interior window / porch-lamp / shopfront mask (all windows eligible).
// - UV2 = (cluster_id, night_lit_probability) per discrete window/door/lamp/shopfront cluster.
// Windows stay strictly unlit during daytime (night == 0) and illuminate randomly per window per house at night.
uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap_anisotropic, repeat_enable;
uniform sampler2D glow_tex : source_color, filter_nearest_mipmap_anisotropic, repeat_enable;
global uniform float night; // 0 day .. 1 full night (sky_env.gd)

varying vec3 v_world;
varying flat vec3 v_origin;
varying flat float v_win_id;
varying flat float v_win_prob;
varying float v_gate;
varying float v_ly;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Per-house stable 25 cm cell (invariant across floating-origin shifts on journeys).
vec3 house_cell(vec3 o) {
	vec3 c = floor(o * 4.0 + 0.5);
	return vec3(mod(c.x + world_origin.x * 4.0, 4096.0), c.y, mod(c.z + world_origin.y * 4.0, 4096.0));
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_ly = VERTEX.y;
	v_origin = MODEL_MATRIX[3].xyz;
	v_win_id = UV2.x;
	v_win_prob = UV2.y;
	v_gate = reveal_sdf(v_origin);
	if (v_gate > 0.0 || reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec2 rv_m = reveal_build(v_gate, v_ly);
	if (v_gate > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 alb = texture(albedo_tex, UV).rgb;
	vec3 glow = texture(glow_tex, UV).rgb;
	float glow_k = max(glow.r, max(glow.g, glow.b));

	float lit = 0.0;
	vec3 lit_pane = glow;
	if (glow_k > 0.01 && night > 0.01) {
		vec3 hc = house_cell(v_origin);
		float wid = max(floor(v_win_id + 0.5), 1.0);
		float prob = v_win_prob > 0.01 ? v_win_prob : 0.45;
		float h_on = hash12(hc.xz * 0.37 + vec2(hc.y * 1.7 + wid * 19.31, wid * 7.13));
		float h_var = hash12(hc.zx * 0.53 + vec2(wid * 41.7, hc.y * 2.3 + 5.1));
		float is_on = step(h_on, prob);
		// Strictly zero illumination during the day; rooms turn on naturally as dusk deepens.
		float dusk_t = 0.12 + h_var * 0.30;
		lit = is_on * smoothstep(dusk_t, dusk_t + 0.28, night);

		// Per-window warmth variety; ~12% dim cool TV glow on residential windows.
		bool is_res = prob < 0.52;
		if (is_res && h_var > 0.88) {
			float gl = dot(glow, vec3(0.35, 0.50, 0.15));
			lit_pane = vec3(0.45, 0.64, 1.0) * gl * 0.85;
		} else {
			vec3 tint = mix(vec3(1.00, 0.84, 0.68), vec3(1.02, 1.06, 1.22), fract(h_var * 7.3));
			lit_pane = glow * tint;
		}
	}

	float glass_mask = smoothstep(0.02, 0.12, glow_k);
	ALBEDO = mix(alb, lit_pane, glass_mask * lit);
	METALLIC = 0.0;
	ROUGHNESS = mix(0.88, mix(0.22, 0.45, lit), glass_mask);
	SPECULAR = mix(0.25, 0.55, glass_mask * (1.0 - lit));
	EMISSION = reveal_color.rgb * rv_m.y * 1.3 + lit_pane * lit * 1.35;
}
