shader_type spatial;
render_mode cull_disabled, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// HD-2D: a parked car (scripts/hd_cars.gd). Each part's colour is its vertex colour; vertex alpha 1 =
// bodywork, which takes the car's paint colour from the instance's custom data. Flat colours in the
// palette's steps; paint and glass have a little shine.
varying vec3 v_col;
varying float v_body;
varying float v_gate;

void vertex() {
	v_body = COLOR.a;
	v_col = mix(COLOR.rgb, COLOR.rgb * INSTANCE_CUSTOM.rgb, COLOR.a);
	v_gate = reveal_sdf(MODEL_MATRIX[3].xyz);
	if (v_gate > 0.0) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	if (v_gate > 0.0) {
		discard;
	}
	ALBEDO = px_quant(v_col, vec2(0.0), 1.0);
	ROUGHNESS = mix(0.25, 0.38, v_body);
	SPECULAR = 0.5;
}
