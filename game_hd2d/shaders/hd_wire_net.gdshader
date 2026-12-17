shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, diffuse_lambert, shadows_disabled;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// HD-2D stock fence wires (scripts/hd_wire.gd): the square netting, the barbed top wire and a snapped barbed wire's
// curled end, read texel by texel from wire_net.png / wire_barb.png (tools/make_wire_pixel_art.py): a texel is wire
// or nothing. Beyond fade_near the netting melts into a faint grey veil (its average cover) by fade_far, so it never
// shimmers once a texel is under a pixel. Fork-only.
//   UV = metres (along the piece, up from the strip's foot); UV2.x = 0 netting, 1 torn netting, 2 barbed wire,
//   3 a curled end (UV within its 0.25 m square sprite).

uniform sampler2D net_tex : source_color, filter_nearest, repeat_disable;
uniform sampler2D barb_tex : source_color, filter_nearest, repeat_disable;
uniform float ppm = 32.0;
uniform float fade_near = 28.0;
uniform float fade_far = 44.0;
uniform float veil = 0.22;
uniform vec3 veil_col : source_color = vec3(0.42, 0.43, 0.42);

varying vec3 v_world;
varying vec3 v_wn;
varying flat float v_kind;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_kind = UV2.x;
	if (reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

int imod(int a, int m) {
	return ((a % m) + m) % m;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	int kind = int(v_kind + 0.5);
	ivec2 t = ivec2(floor(UV * ppm));
	vec4 c;
	if (kind <= 1) {
		int ty = clamp(33 - t.y, 0, 33) + (kind == 1 ? 34 : 0);
		c = texelFetch(net_tex, ivec2(imod(t.x, 64), ty), 0);
	} else if (kind == 2) {
		c = texelFetch(barb_tex, ivec2(imod(t.x, 32), clamp(4 - t.y, 0, 4)), 0);
	} else {
		c = texelFetch(barb_tex, ivec2(clamp(t.x, 0, 7), 15 - clamp(t.y, 0, 7)), 0);
	}
	float f = smoothstep(fade_near, fade_far, distance(v_world, CAMERA_POSITION_WORLD));
	float a = c.a > 0.5 ? 1.0 : 0.0;
	if (f <= 0.0 && a < 0.5) {
		discard;
	}
	vec3 n = normalize(v_wn);
	if (!FRONT_FACING) {
		n = -n;
	}
	n = normalize(mix(n, vec3(0.0, 1.0, 0.0), 0.6));   // (a round wire: lit mostly from above whichever side you see)
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = mix(a > 0.5 ? c.rgb : veil_col, veil_col, f);
	ALPHA = mix(a, kind == 3 ? 0.0 : veil, f);
	ROUGHNESS = 0.6;
	SPECULAR = 0.3;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
