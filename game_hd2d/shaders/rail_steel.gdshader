shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
// Railway bridge steelwork (rail_bridges.gd): the plate girders' paint, weathered: faded and patchy,
// flaking to rust in places, rust running down in streaks, rows of rivet heads along the top and
// bottom of each girder web and up each stiffener line. deck_y / girder_h place the rivet rows.

uniform vec3 paint : source_color = vec3(0.12, 0.22, 0.16);
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float deck_y = 0.0;
uniform float girder_h = 1.75;
uniform float age = 0.5;            // 0 fresh paint .. 1 neglected (disused lines)

varying vec3 v_world;
varying vec3 v_n;
varying flat vec3 v_nf;     // the face's normal unblended, the same on every pixel (world_origin's share below)

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_n = NORMAL;
	v_nf = NORMAL;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	vec3 n = normalize(v_n);
	bool vert = abs(n.y) < 0.7;
	vec3 t = vert ? normalize(vec3(-n.z, 0.0, n.x)) : vec3(1.0, 0.0, 0.0);
	float u = dot(v_world, t);
	// world_origin: journeys - the origin's share along u (metres), from the unblended normal on a flat face (a hair of
	// wobble from pixel to pixel x 1e5 m of origin would scatter the rivets), else from t
	vec3 nf = normalize(v_nf);
	vec3 tf = abs(nf.y) < 0.7 ? normalize(vec3(-nf.z, 0.0, nf.x)) : vec3(1.0, 0.0, 0.0);
	float uo = dot(world_origin, dot(tf, t) > 0.99999 ? tf.xz : t.xz);
	float yr = v_world.y - deck_y;
	vec3 col = paint;
	float blot = texture(noise_tex, vec2(u * 0.11 + fract(uo * 0.11), yr * 0.21) + wo_f(v_world.xz, 0.013)).r;
	col *= 0.82 + 0.4 * blot;                                                     // faded, patchy paint
	// paint lost to rust in broad patches, mostly low down where water sits on the bottom flange
	float low = (1.0 - smoothstep(0.15, 0.9, yr)) * step(0.0, yr);        // (not the cross girders under the deck)
	float patchn = texture(noise_tex, vec2(u * 0.09 + fract(uo * 0.09), yr * 0.16) + 3.7).r * 0.7
		+ texture(noise_tex, vec2(u * 0.35 + fract(uo * 0.35), yr * 0.5) + 1.1).r * 0.3;
	float flake = smoothstep(0.62 - 0.1 * age, 0.72 - 0.1 * age, patchn + low * 0.12) * (0.3 + 0.7 * low) * (yr < 0.0 ? 0.45 : 1.0);
	vec3 rust = vec3(0.17, 0.08, 0.04) * (0.75 + 0.5 * texture(noise_tex, vec2(u * 0.7 + fract(uo * 0.7), yr * 0.7)).r);
	// rust streaks running down from the bottom flange and the rivet rows
	float streak = smoothstep(0.55, 0.85, texture(noise_tex, vec2(u * 2.3 + fract(uo * 2.3), 0.37)).r)
		* (0.4 + 0.6 * texture(noise_tex, vec2(u * 2.3 + fract(uo * 2.3), yr * 0.25)).r);
	col = mix(col, col * vec3(0.8, 0.62, 0.45), streak * (0.25 + 0.45 * age));
	col = mix(col, rust, flake * (0.35 + 0.4 * age));
	float rough = mix(0.55, 0.92, flake);
	if (vert && yr > -0.05 && yr < girder_h + 0.1) {
		// rivet heads: rows near the top and bottom of the web, 110 mm apart
		float rowd = min(abs(yr - 0.11), abs(yr - (girder_h - 0.11)));
		float cu = (fract(u / 0.11 + fract(uo / 0.11)) - 0.5) * 0.11;
		float d = length(vec2(cu, rowd));
		float aa = max(fwidth(u) * 1.2, 0.002);
		float head = 1.0 - smoothstep(0.010 - aa, 0.012 + aa, d);
		float ring = (1.0 - smoothstep(0.012, 0.017 + aa, d)) - head;
		float seen = 1.0 - smoothstep(0.006, 0.02, fwidth(u));                    // gone at a distance
		col = mix(col, col * 1.35 + 0.02, head * seen);
		col *= 1.0 - 0.35 * ring * seen;
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(t * (cu / 0.012) * head * 0.6, 0.0)).xyz * seen);
	}
	vec2 plane = vec2(u + mod(uo, 64.0), yr);
	ALBEDO = px_quant(col, px_cell(plane), px_k(plane));
	ROUGHNESS = rough;
	SPECULAR = 0.35;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3;
}
