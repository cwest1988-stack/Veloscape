shader_type spatial;
render_mode cull_back, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// HD-2D stock fence posts (scripts/hd_wire.gd; owner, 29 Nov 2026, a 360 GIF of a wire stock fence, "Add wire fence").
// A unit box (x, z -0.5..0.5, y 0..1) scaled to the post (7 texels square, from 0.1 m in the ground to 1.28 m over
// it); wire_post.png (tools/make_wire_pixel_art.py) read texel by texel: faces in cells 8 wide, rows counted up from
// the foot (image row 51 - r), the top 7 x 7 at the image's top left. Lit like hd_drystone.gdshader. Fork-only.

uniform sampler2D post_tex : source_color, filter_nearest, repeat_disable;
uniform float ppm = 32.0;
uniform float shade_tint = 0.3;

varying vec3 v_world;
varying vec3 v_wn;
varying vec3 v_ln;
varying vec3 v_box;
varying vec3 v_sc;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_ln = NORMAL;
	v_box = VERTEX;
	v_sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	if (reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 an = abs(v_ln);
	vec3 col;
	if (an.y > max(an.x, an.z)) {
		int i = clamp(int(floor((v_box.x + 0.5) * 7.0)), 0, 6);
		int j = clamp(int(floor((v_box.z + 0.5) * 7.0)), 0, 6);
		col = v_ln.y > 0.0 ? texelFetch(post_tex, ivec2(i, j), 0).rgb : vec3(0.05);
	} else {
		int cell;
		float h;
		if (an.z > an.x) {
			cell = v_ln.z < 0.0 ? 0 : 2;
			h = v_ln.z < 0.0 ? v_box.x : -v_box.x;
		} else {
			cell = v_ln.x < 0.0 ? 1 : 3;
			h = v_ln.x < 0.0 ? -v_box.z : v_box.z;
		}
		int tx = clamp(int(floor((h + 0.5) * 7.0)), 0, 6);
		int r = clamp(int(floor(v_box.y * v_sc.y * ppm)), 0, 43);
		col = texelFetch(post_tex, ivec2(cell * 8 + tx, 51 - r), 0).rgb;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(v_wn), 0.0)).xyz);
	LIGHT_VERTEX = VERTEX + px_shadow_lift(NORMAL, VERTEX);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}

const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);
const float SHADE_TINT_SAT = 0.4;

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float att = LIGHT_IS_DIRECTIONAL ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		float sat = (mx - min(ALBEDO.r, min(ALBEDO.g, ALBEDO.b))) / max(mx, 1e-3);
		float neutral = 1.0 - smoothstep(0.25, 0.45, sat);
		DIFFUSE_LIGHT += SHADE_TINT * shade_tint * sun * shade * mix(SHADE_TINT_SAT, 1.0, neutral) * smoothstep(0.06, 0.25, mx);
	}
}
