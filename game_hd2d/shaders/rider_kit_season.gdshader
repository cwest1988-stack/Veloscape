shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Seasonal cold-weather kit shader for Garage v14 Rider meshes (scripts/garage_pair.gd):
// - Spring & Summer (season < 2.0): bare forearms/legs (skin_col) and normal socks (sock_col).
// - Autumn & Winter (season >= 2.0): full-length jersey sleeves (matching jersey colour & pattern)
//   and full-length cycling bib tights extending seamlessly down to the shoes (matching BibShorts).
// Vertex COLOR (baked from Skeleton3D arm/leg bone weights):
//   COLOR.r > 0.5 -> arm skin (becomes long jersey sleeve in Autumn/Winter)
//   COLOR.g > 0.5 -> leg skin (becomes long cycling tights in Autumn/Winter)
//   COLOR.b       -> normalized distance along forearm (0 at short-sleeve hem .. 1 at wrist)
global uniform float season;

uniform bool is_sock_part = false;
uniform vec3 base_col : source_color = vec3(0.92, 0.75, 0.64); // skin_col on Body, sock_col on Socks/Cuff
uniform vec3 jersey_base : source_color = vec3(0.10, 0.30, 0.75);
uniform vec3 jersey_stripe : source_color = vec3(0.93, 0.93, 0.93);
uniform vec3 jersey_accent : source_color = vec3(0.06, 0.10, 0.28);
uniform int pattern_kind = 0; // 0=plain, 1=hoops, 2=chest, 3=sash, 4=team
uniform vec3 tights_col : source_color = vec3(0.05, 0.05, 0.06);
uniform float base_roughness = 0.78;

varying vec4 v_tag;

void vertex() {
	v_tag = COLOR;
}

void fragment() {
	float sea = mod(season + 4.0, 4.0);
	bool cold = (sea >= 2.0 && sea < 3.98); // Autumn (2.0..3.0) & Winter (3.0..3.98)

	vec3 col = base_col;
	float rough = base_roughness;

	if (cold) {
		if (is_sock_part || v_tag.g > 0.5) {
			// Full-length thermal cycling bib tights down to the shoe collar
			col = tights_col;
			rough = 0.82;
		} else if (v_tag.r > 0.5) {
			// Long-sleeve jersey down to the gloves (continuing jersey colour & pattern)
			float t = v_tag.b;
			col = jersey_base;
			if (pattern_kind == 1 && fract(t * 3.5 + 0.15) < 0.36) {
				col = jersey_stripe;
			} else if (pattern_kind == 2 && t > 0.68 && t < 0.84) {
				col = jersey_stripe;
			} else if (pattern_kind == 3 && t > 0.80) {
				col = jersey_stripe;
			} else if (pattern_kind == 4) {
				if (t > 0.78) {
					col = jersey_accent;
				} else if (t > 0.66) {
					col = jersey_stripe;
				}
			}
			rough = 0.80;
		}
	}

	ALBEDO = col;
	ROUGHNESS = rough;
}
