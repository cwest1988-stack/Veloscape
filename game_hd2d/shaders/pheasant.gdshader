shader_type spatial;
// Pheasants (pheasants.gd): one MultiMesh per group, the same rig as pigeon.gdshader.
// UV2.x marks the wings: -1 left, +1 right, 0 body. INSTANCE_CUSTOM.x = wings spread (0 folded, 1 open),
// .y = flap angle (radians), .z = head bob (m). UV.x = 1 on the head and neck (it bobs).
// UV.y = part: 0 body, 1 wing, 2 head / neck, 3 beak, 4 red face wattle, 5 white neck ring, 6 tail.
// COLOR.a = 1 a cock (copper, bottle-green head, red face, white collar), 0 a hen (mottled buff).

uniform vec3 shoulder = vec3(0.0, 0.30, 0.02);

varying float v_part;
varying float v_cock;
varying vec3 v_local;
varying float v_seed;

void vertex() {
	vec4 c = INSTANCE_CUSTOM;
	float side = UV2.x;
	v_part = UV.y;
	v_cock = COLOR.a;
	v_seed = COLOR.r;
	v_local = VERTEX;
	if (abs(side) > 0.5) {
		vec3 p = VERTEX - shoulder;
		vec3 folded = vec3(p.x * 0.14, p.y * 0.4 + 0.02, p.z * 0.85 + abs(p.x) * 0.8);
		vec3 q = mix(folded, p, c.x);
		float a = c.y * side;
		q = vec3(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a), q.z);
		VERTEX = q + shoulder;
	}
	if (UV.x > 0.5) {
		VERTEX.y -= c.z;
		VERTEX.z += c.z * 0.5;
	}
}

float h3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

void fragment() {
	// little scale-like flecks (feathers) in model space
	vec3 cell = floor(v_local * vec3(55.0, 55.0, 40.0));
	float fleck = h3(cell + v_seed * 13.0);
	vec3 col;
	float rough = 0.8;
	float spec = 0.3;
	if (v_cock > 0.5) {
		vec3 copper = vec3(0.42, 0.13, 0.04);          // linear: a rich copper-chestnut
		col = copper * (0.75 + 0.5 * fleck);
		if (fleck > 0.82) col = vec3(0.03, 0.02, 0.015);                        // dark tips on the flanks
		if (v_part > 5.5) col = mix(vec3(0.25, 0.16, 0.07), vec3(0.03, 0.025, 0.02), step(0.5, fract(v_local.z * 26.0)));  // barred tail
		else if (v_part > 4.5) col = vec3(0.85, 0.85, 0.82);                    // white collar
		else if (v_part > 3.5) col = vec3(0.55, 0.02, 0.02);                    // red face
		else if (v_part > 2.5) col = vec3(0.45, 0.38, 0.22);                    // pale horn beak
		else if (v_part > 1.5) {                                                 // bottle-green head, purple sheen
			col = mix(vec3(0.01, 0.06, 0.03), vec3(0.05, 0.01, 0.07), 0.5 + 0.5 * sin(v_local.y * 60.0));
			rough = 0.35;
			spec = 0.6;
		} else if (v_part > 0.5) col = mix(vec3(0.20, 0.17, 0.10), copper * 0.7, fleck);   // wings: duller
	} else {
		vec3 buff = vec3(0.30, 0.20, 0.10);
		col = buff * (0.8 + 0.35 * fleck);
		if (fleck > 0.7) col = vec3(0.07, 0.05, 0.03);                          // dark mottles
		if (v_part > 5.5) col = mix(vec3(0.28, 0.19, 0.10), vec3(0.06, 0.04, 0.03), step(0.6, fract(v_local.z * 20.0)));
		else if (v_part > 3.5) col = buff;
		else if (v_part > 2.5) col = vec3(0.4, 0.34, 0.22);
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
}
