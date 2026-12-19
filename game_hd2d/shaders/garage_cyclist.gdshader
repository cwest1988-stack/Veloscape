shader_type canvas_item;

// Live part-recolor shader for Pose 1 Garage pixel-art cyclists (garage_female.png / garage_male.png).
// mask_tex.r encodes part ID * (25/255):
//   1=Jersey, 2=Bibs, 3=Helmet, 4=GlassesLens, 6=Socks, 7=Shoes, 8=Skin, 9=Hair
// mask_tex.g > 0.5 marks Jersey sleeves/arms so stripey patterns wrap cleanly down both arms!
// In Autumn & Winter (global season >= 2.0), forearms extend into long jersey sleeves and legs/socks into long tights!
uniform sampler2D mask_tex : filter_nearest;
global uniform float season;

uniform vec3 jersey_col = vec3(0.15, 0.44, 0.90);
uniform vec3 pattern_col = vec3(0.94, 0.96, 0.98);
uniform int jersey_pattern = 0; // 0=plain, 1=hoops, 2=chest, 3=sash, 4=team

uniform vec3 bib_col = vec3(0.14, 0.17, 0.22);
uniform vec3 helmet_col = vec3(0.93, 0.95, 0.97);
uniform bool tint_helmet = false;

uniform vec3 lens_col = vec3(0.22, 0.72, 0.96);
uniform bool tint_lens = false;

uniform vec3 sock_col = vec3(0.94, 0.96, 0.98);
uniform vec3 shoe_col = vec3(0.94, 0.96, 0.98);

uniform vec3 skin_col = vec3(0.93, 0.72, 0.56);
uniform bool tint_skin = false;

uniform vec3 hair_col = vec3(0.45, 0.28, 0.17);
uniform bool tint_hair = false;

// Remap a cel-shaded pixel's value to a new target color while keeping crisp highlight/shadow contrast.
vec3 shade_recolor(vec3 target, float lum, float ref_mid, float hi_boost) {
	float k = clamp(lum / max(ref_mid, 0.05), 0.18, 1.55);
	vec3 c = target * k;
	if (k > 1.05) {
		c = mix(c, vec3(1.0), clamp((k - 1.05) * hi_boost, 0.0, 0.55));
	}
	return clamp(c, 0.0, 1.0);
}

void fragment() {
	vec4 src = texture(TEXTURE, UV);
	if (src.a < 0.02) {
		discard;
	}
	vec2 m = texture(mask_tex, UV).rg;
	int part = int(floor(m.r * 255.0 / 25.0 + 0.5));
	float sea = mod(season + 4.0, 4.0);
	bool cold_kit = (sea >= 2.0 && sea < 3.98);
	// In Autumn & Winter, extend jersey sleeves down the forearms to the gloves, and bib tights down to the shoes!
	bool cold_forearm = cold_kit && (part == 8) && (UV.y >= 0.34 && UV.y <= 0.515) && (abs(UV.x - 0.50) > 0.085);
	bool cold_leg = cold_kit && ((part == 8 && UV.y >= 0.58) || part == 6);
	bool is_sleeve = ((m.g > 0.5) && (UV.y < 0.40)) || cold_forearm;
	float lum = dot(src.rgb, vec3(0.299, 0.587, 0.114));
	vec3 out_rgb = src.rgb;

	if (part == 1 || cold_forearm) {
		// Jersey + live cycling patterns (hoops / chest band / diagonal sash / team)
		// Wrapped seamlessly onto BOTH torso AND arms/sleeves (including full-length forearms in Autumn/Winter)!
		vec3 target = jersey_col;
		// Torso vertical UV range: collar ~0.225 down to waist hem ~0.470
		float ty = clamp((UV.y - 0.225) / 0.245, 0.0, 1.0);
		float tx = (UV.x - 0.50) * 3.8;
		// Sleeve axis coordinate: matches ty at the shoulder seam and continues down the forearms
		float dx_arm = max(abs(UV.x - 0.50) - 0.075, 0.0);
		float arm_t = ((UV.y - 0.225) * 0.95 + dx_arm * 0.34) / 0.245;

		if (jersey_pattern == 1) {
			// Classic brevet hoops across torso AND wrapping down both arms to the cuffs
			float stripe_coord = is_sleeve ? arm_t : ty;
			if (mod(floor(stripe_coord * 9.0), 2.0) > 0.5) {
				target = pattern_col;
			}
		} else if (jersey_pattern == 2) {
			// Bold chest band + matching sleeve armband on both arms
			if (!is_sleeve && ty >= 0.28 && ty <= 0.50) {
				target = pattern_col;
			} else if (is_sleeve && arm_t >= 0.36 && arm_t <= 0.52) {
				target = pattern_col;
			}
		} else if (jersey_pattern == 3) {
			// Diagonal race sash across torso + sleeve cuff trim
			float d = tx + (ty - 0.45) * 1.45;
			if (!cold_forearm && d >= -0.19 && d <= 0.19) {
				target = pattern_col;
			} else if (is_sleeve && (cold_kit ? (arm_t >= 1.08 && arm_t <= 1.24) : (arm_t >= 0.55))) {
				target = pattern_col;
			}
		} else if (jersey_pattern == 4) {
			// Team shoulders + upper sleeves + cuff accent + bib-colored waist
			if ((!is_sleeve && ty < 0.26) || (is_sleeve && arm_t < 0.30)) {
				target = pattern_col;
			} else if (is_sleeve && (cold_kit ? (arm_t >= 1.08 && arm_t <= 1.24) : (arm_t > 0.56))) {
				target = pattern_col;
			} else if (!is_sleeve && ty > 0.74) {
				target = bib_col;
			}
		}
		out_rgb = shade_recolor(target, lum, cold_forearm ? 0.72 : 0.54, 0.30);
	} else if (part == 2 || cold_leg) {
		// Bib shorts (and full-length cycling tights down to shoes in Autumn/Winter)
		float ref_m = (part == 2) ? 0.25 : ((part == 6) ? 0.86 : 0.72);
		out_rgb = shade_recolor(bib_col, lum, ref_m, 0.22);
	} else if (part == 3) {
		if (tint_helmet) {
			out_rgb = shade_recolor(helmet_col, lum, 0.80, 0.45);
		}
	} else if (part == 4) {
		if (tint_lens) {
			out_rgb = shade_recolor(lens_col, lum, 0.55, 0.55);
		}
	} else if (part == 6) {
		out_rgb = shade_recolor(sock_col, lum, 0.86, 0.30);
	} else if (part == 7) {
		out_rgb = shade_recolor(shoe_col, lum, 0.82, 0.35);
	} else if (part == 8) {
		if (tint_skin) {
			out_rgb = shade_recolor(skin_col, lum, 0.72, 0.22);
		}
	} else if (part == 9) {
		if (tint_hair) {
			out_rgb = shade_recolor(hair_col, lum, 0.34, 0.25);
		}
	}

	COLOR = vec4(out_rgb, src.a);
}
