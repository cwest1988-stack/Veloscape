shader_type spatial;
render_mode cull_disabled, diffuse_burley;
#include "res://shaders/reveal.gdshaderinc"
// Flat road paint (crossing stripes, zig-zags, stop and give-way lines) and the lit lamps of traffic
// lights and Belisha beacons (street_xings.gd). In the holo style it only shows inside the reveal
// corridor, like the rest of the scenery.

uniform vec3 color : source_color = vec3(0.85, 0.85, 0.8);
uniform float roughness = 0.6;
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 0.0;

varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (reveal_sdf(v_world) > 0.0) {
		discard;
	}
	ALBEDO = color;
	ROUGHNESS = roughness;
	EMISSION = emission_color * emission_energy;
}
