shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/reveal.gdshaderinc"
// Glass panes split out of a model (models.gd _split_glass; owner, 15 Nov 2026: "i want the glass to
// look more like glass in houses and bus stops"): see-through with a slight green edge tint, a
// Fresnel reflection of sky and ground (strong at grazing angles, faint head-on), a tight gloss
// highlight, and the painted texture kept only as faint smears. Whole instances build up in the holo
// reveal like the rest of the model (scan.gdshader).

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_albedo_tex = false;
uniform vec3 tint : source_color = vec3(0.50, 0.64, 0.62);

varying vec3 v_world;
varying float v_gate;
varying float v_ly;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_ly = VERTEX.y;
	v_gate = reveal_sdf(MODEL_MATRIX[3].xyz);
	if (v_gate > 0.0 || reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

vec3 fake_env(vec3 r) {
	vec3 sky = mix(vec3(0.62, 0.68, 0.72), vec3(0.30, 0.44, 0.64), clamp(r.y * 1.6, 0.0, 1.0));
	vec3 ground = vec3(0.17, 0.17, 0.15);
	return r.y >= 0.0 ? sky : mix(ground, sky * 0.7, smoothstep(-0.18, 0.0, r.y));
}

void fragment() {
	vec2 rv_m = reveal_build(v_gate, v_ly);
	if (v_gate > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 vdir = normalize(v_world - CAMERA_POSITION_WORLD);
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (dot(wn, vdir) > 0.0) {
		wn = -wn;
	}
	float ndv = abs(dot(vdir, wn));
	float fres = 0.05 + 0.95 * pow(1.0 - ndv, 5.0);
	vec3 refl = fake_env(reflect(vdir, wn));
	float smear = 0.0;
	if (use_albedo_tex) {
		vec3 t = texture(albedo_tex, UV).rgb;
		smear = clamp((dot(t, vec3(0.33)) - 0.72) * 1.6, 0.0, 1.0) * 0.18;
	}
	ALBEDO = mix(tint * 0.18, refl, clamp(fres + 0.12, 0.0, 1.0)) + vec3(smear);
	ALPHA = clamp(0.16 + fres * 0.7 + smear, 0.0, 0.92);
	ROUGHNESS = 0.04;
	METALLIC = 0.0;
	SPECULAR = 0.8;
	EMISSION = refl * fres * 0.18 + reveal_color.rgb * rv_m.y * 1.3;
}
