shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/reveal.gdshaderinc"

// Winter Christmas fairy lights strung along eaves, gables, and porches of ~55% of Voxel Village houses.
// Completely hidden outside winter (VERTEX collapsed in vertex shader -> zero fragment cost).
// COLOR.r = normalized bulb index along house, COLOR.g = tier (0=eave, 1=porch/lower), COLOR.b = per-bulb random seed.
global uniform float season;
global uniform float night;

varying flat vec3 v_bulb_col;
varying flat float v_twinkle;
varying flat float v_active;
varying float v_gate;

float xh12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 x_house_cell(vec3 o) {
	vec3 c = floor(o * 4.0 + 0.5);
	return vec3(mod(c.x + world_origin.x * 4.0, 4096.0), c.y, mod(c.z + world_origin.y * 4.0, 4096.0));
}

void vertex() {
	float s = mod(season + 4.0, 4.0);
	float winter_on = step(2.86, s) * step(s, 3.96);
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 hc = x_house_cell(origin);
	float h_house = xh12(hc.xz * 0.43 + vec2(hc.y * 1.9 + 13.7, 7.31));
	float h_style = xh12(hc.zx * 0.71 + vec2(29.3, hc.y * 2.1 + 3.7));
	// ~55% of houses put up Christmas lights; porch/lower tier on ~65% of decorated houses.
	bool decorated = (winter_on > 0.5) && (h_house < 0.55);
	if (COLOR.g > 0.5 && h_house > 0.36) {
		decorated = false;
	}
	v_gate = reveal_sdf(origin);
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (!decorated || v_gate > 0.0 || reveal_cull_vertex(wp)) {
		VERTEX = vec3(0.0);
		v_active = 0.0;
		v_bulb_col = vec3(0.0);
		v_twinkle = 0.0;
	} else {
		v_active = 1.0;
		int bi = int(floor(COLOR.r * 255.0 + 0.5));
		// Three authentic festive palettes:
		//  - Classic Multicolour (~50%): crimson red, warm gold, emerald green, royal blue, festive magenta
		//  - Warm Golden Fairy Lights (~35%): cozy warm white & champagne gold
		//  - Frosty Ice Blue & Snow White (~15%): crisp winter fairy lights
		vec3 col = vec3(1.0, 0.82, 0.45);
		if (h_style < 0.50) {
			int k = bi % 5;
			if (k == 0) {
				col = vec3(1.00, 0.14, 0.10);      // festive red
			} else if (k == 1) {
				col = vec3(1.00, 0.80, 0.14);      // warm gold
			} else if (k == 2) {
				col = vec3(0.12, 0.96, 0.28);      // holly green
			} else if (k == 3) {
				col = vec3(0.16, 0.54, 1.00);      // winter blue
			} else {
				col = vec3(0.98, 0.22, 0.84);      // festive magenta
			}
		} else if (h_style < 0.85) {
			col = (bi % 2 == 0) ? vec3(1.00, 0.84, 0.46) : vec3(1.00, 0.95, 0.78);
		} else {
			col = (bi % 2 == 0) ? vec3(0.38, 0.82, 1.00) : vec3(0.92, 0.97, 1.00);
		}
		v_bulb_col = col;
		// Gentle festive twinkle wave per bulb
		float phase = COLOR.b * 40.0 + float(bi) * 1.9 + h_style * 12.0;
		v_twinkle = 0.78 + 0.22 * sin(TIME * 2.8 + phase);
	}
}

void fragment() {
	if (v_active < 0.5 || v_gate > 0.0) {
		discard;
	}
	// Crisp bright bulbs visible by winter day, richly glowing with warm bloom at dusk & night!
	float boost = mix(1.35, 4.2, smoothstep(0.05, 0.75, night));
	ALBEDO = v_bulb_col * boost * v_twinkle;
}
