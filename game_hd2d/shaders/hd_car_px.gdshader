shader_type spatial;
render_mode cull_back;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
global uniform float season;
// HD-2D: the pixel-art parked cars (scripts/hd_cars.gd, art from tools/make_car_pixel_art.py). The atlas holds each car
// drawn in side / front / rear / top views at 32 texels per metre, read texel by texel; alpha 1 = paint, drawn in grey
// tones around paint_base, which take the car's paint colour (instance custom data, linear); alpha 0.5 = glass. Light as the pixel walls:
// Lambert with the sun's shadow in three flat steps, a little specular on the paint. Fork-only file.
uniform sampler2D atlas : source_color, filter_nearest_mipmap, repeat_disable;
uniform float paint_base = 0.342;     // linear value of the atlas's plain paint grey (sRGB 0.62)
uniform float shade_tint = 0.3;
varying vec3 v_paint;
varying float v_matt;
varying float v_gate;
varying float v_spec;
varying vec3 v_world;
varying vec3 v_wn;

void vertex() {
	v_paint = INSTANCE_CUSTOM.rgb;
	v_matt = INSTANCE_CUSTOM.a;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_gate = reveal_sdf(MODEL_MATRIX[3].xyz);
	if (v_gate > 0.0) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	if (v_gate > 0.0) {
		discard;
	}
	vec4 t = texture(atlas, UV);
	float pa = step(0.75, t.a);                        // alpha 1 = paint
	float gl = step(0.25, t.a) * (1.0 - pa);           // alpha 0.5 = glass
	vec3 col = mix(t.rgb, clamp(t.rgb * v_paint / paint_base, vec3(0.0), vec3(1.0)), pa);
	// Winter snow resting on parked car roofs, bonnets, and boots
	float car_wk = winter_snow_factor(season);
	float car_sn = 0.0;
	if (car_wk > 0.001 && gl < 0.5) {
		vec3 cw = normalize(v_wn);
		car_sn = ws_top_mask(v_world, cw.y, 0.62, 0.85, season) * 0.86;
		col = mix(col, ws_snow_color(v_world, cw.y), car_sn);
	}
	// glass: half its colour as a flat glow, so the up- and forward-facing steps of a screen read as one pane
	ALBEDO = col * (1.0 - 0.55 * gl);
	EMISSION = col * 0.30 * gl;
	ROUGHNESS = mix(mix(mix(0.85, mix(0.42, 0.8, v_matt), pa), 0.4, gl), 0.72, car_sn);
	v_spec = max(mix(0.35, 0.15, v_matt) * pa, 0.25 * gl);
	SPECULAR = v_spec;
	LIGHT_VERTEX = VERTEX + px_shadow_lift(NORMAL, VERTEX);
}

const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);
const float SHADE_TINT_SAT = 0.4;

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float att = LIGHT_IS_DIRECTIONAL ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	if (v_spec > 0.0 && ndl > 0.0) {
		vec3 hv = normalize(VIEW + LIGHT);
		float ndh = clamp(dot(NORMAL, hv), 0.0, 1.0);
		float ndv = clamp(dot(NORMAL, VIEW), 1e-3, 1.0);
		float a = max(ROUGHNESS * ROUGHNESS, 1e-3);
		float a2 = a * a;
		float dd = ndh * ndh * (a2 - 1.0) + 1.0;
		float dist = a2 / (PI * dd * dd);
		float vis = 0.5 / mix(2.0 * ndl * ndv, ndl + ndv, a);
		float f0 = 0.16 * v_spec * v_spec;
		float fr = f0 + (clamp(f0 * 16.5, 0.0, 1.0) - f0) * pow(1.0 - clamp(dot(LIGHT, hv), 0.0, 1.0), 5.0);
		SPECULAR_LIGHT += ndl * dist * vis * fr * att * LIGHT_COLOR * SPECULAR_AMOUNT;
	}
	if (LIGHT_IS_DIRECTIONAL) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		float sat = (mx - min(ALBEDO.r, min(ALBEDO.g, ALBEDO.b))) / max(mx, 1e-3);
		float neutral = 1.0 - smoothstep(0.25, 0.45, sat);
		DIFFUSE_LIGHT += SHADE_TINT * shade_tint * sun * shade * mix(SHADE_TINT_SAT, 1.0, neutral) * smoothstep(0.06, 0.25, mx);
	}
}
