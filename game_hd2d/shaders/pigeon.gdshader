shader_type spatial;
#include "res://shaders/pixel.gdshaderinc"
// Pigeons (pigeons.gd): one MultiMesh per flock. UV2.x marks the wings: -1 left, +1 right, 0 body.
// INSTANCE_CUSTOM.x = how far the wings are spread (0 folded on the back, 1 open),
// INSTANCE_CUSTOM.y = the flap angle (radians, + = up), INSTANCE_CUSTOM.z = head bob (m, pecking).
// UV.x = 1 on the head (it bobs). COLOR = the bird's own colour (instance colour).

uniform vec3 shoulder = vec3(0.0, 0.135, -0.02);

varying vec3 v_tint;
varying float v_part;
varying vec2 v_feather;

void vertex() {
	vec4 c = INSTANCE_CUSTOM;
	float side = UV2.x;
	v_part = UV.y;
	// Anchor the feather pattern before the wings fold and flap.
	v_feather = vec2(abs(side) > 0.5 ? abs(VERTEX.x) : VERTEX.y, VERTEX.z);
	if (abs(side) > 0.5) {
		vec3 p = VERTEX - shoulder;
		// folded: the wing tucked along the back (squashed in to the body, a little behind)
		vec3 folded = vec3(p.x * 0.12, p.y * 0.4 + 0.012, p.z * 0.85 + abs(p.x) * 0.9);
		vec3 q = mix(folded, p, c.x);
		float a = c.y * side;              // flap: rotate about the body's long axis
		q = vec3(q.x * cos(a) - q.y * sin(a) * side * side, q.x * sin(a) + q.y * cos(a), q.z);
		VERTEX = q + shoulder;
	}
	if (UV.x > 0.5) {
		VERTEX.y -= c.z;
		VERTEX.z -= c.z * 0.6;
	}
	v_tint = COLOR.rgb;
}

void fragment() {
	vec3 col = v_tint;
	// head and neck darker with a green / purple sheen; dark wing bars; pale rump
	if (v_part > 2.5) col = vec3(0.02, 0.02, 0.022);                      // beak / eye
	else if (v_part > 1.5) col = v_tint * 0.55 + vec3(0.02, 0.05, 0.03) * (0.5 + 0.5 * sin(v_feather.x * 40.0));
	else if (v_part > 0.5) col = v_tint * 0.7;                            // wing feathers
	vec2 cell = px_cell(v_feather * 2.0);
	float k = px_k(v_feather * 2.0);
	if (v_part > 0.5 && v_part < 1.5) {
		float bars = step(3.0, mod(cell.x + floor(cell.y * 0.5), 4.0));
		col *= 1.0 - 0.32 * bars * k;
	}
	ALBEDO = px_quant(col, cell, k);
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
}
