shader_type sky;
render_mode use_debanding;
// Physically based daylight sky (realistic lighting, step 1; 16 Nov 2026). Rayleigh + Mie single
// scattering in the style of Godot's PhysicalSkyMaterial, so the sky's colour, its brightness and the
// light it gives the world (ambient + reflections come from this sky's radiance) all follow the sun.
// Clouds come from the cloud panorama (sky_env.gd _cloud_panorama), lit by the sun's colour.
//
// Holo style: the BACKGROUND is the dark VR void, but the radiance cubemap (AT_CUBEMAP_PASS, what lights
// the world) is still the daylight sky, so the revealed corridor is lit like a real day instead of by
// a flat grey ambient colour.

uniform sampler2D cloud_tex : source_color, filter_linear, repeat_enable;
uniform float cloud_alpha = 0.6;
uniform float rayleigh = 2.0;
uniform vec4 rayleigh_color : source_color = vec4(0.26, 0.41, 0.58, 1.0);
uniform float mie = 0.005;
uniform float mie_eccentricity = 0.8;
uniform vec4 mie_color : source_color = vec4(0.69, 0.729, 0.812, 1.0);
uniform float turbidity = 6.0;               // clean country air (Godot's default 10 is hazy)
uniform float sky_saturation = 1.7;          // the scattering result is pale; a clear sky is a deeper blue
uniform float sun_disk_scale = 1.0;
// Units: the sun light gives a white surface facing it LIGHT0_ENERGY of brightness; a clear sky's
// radiance should then average ~0.2 of that (so its light on flat ground is about a fifth of the sun's
// at 45 deg), hence exposure 0.1 on the scattering result (as Godot's physical sky had).
uniform vec4 ground_color : source_color = vec4(0.17, 0.19, 0.11, 1.0);   // albedo of grass / fields from above
// HD-2D (R1 review, 29 Nov 2026): in the light the sky GIVES (the radiance cubemap: ambient + reflections) the
// ground is this neutral, faintly cool grey instead, so shade on honey stone and stone flags stays warm-neutral
// or cool rather than olive. The ground you see below the horizon keeps ground_color. (sky_env --light=r1 sets
// it back to ground_color.)
uniform vec4 bounce_color : source_color = vec4(0.165, 0.168, 0.18, 1.0);
// HD-2D: sky_env dims the sun light by this (its KEY: more fill, less key) but the sky is drawn as for the full sun.
uniform float sun_k = 1.0;
uniform float exposure = 0.1;
uniform float overcast = 0.0;                 // 0 clear .. 1 grey: flattens the sky towards cloud grey
uniform bool holo = false;
uniform vec4 holo_top : source_color = vec4(0.004, 0.006, 0.014, 1.0);
uniform vec4 holo_horizon : source_color = vec4(0.015, 0.03, 0.05, 1.0);
uniform vec4 holo_cloud : source_color = vec4(0.25, 0.45, 0.6, 1.0);
// Night (17 Nov 2026): the directional light is the moon then, so the daylight term follows sun_dir,
// not LIGHT0; the night sky (dark blue, a little town glow low down, stars, the moon) fades in by night.
uniform vec3 sun_dir = vec3(0.3, 0.6, 0.4);
uniform vec3 moon_dir = vec3(0.42, 0.62, 0.66);
uniform float night = 0.0;
// Low power mode (sky_env.gd, Settings.lp("a")): rgb = its one flat haze colour, a = how strongly the foot of the sky
// takes it (0 = not at all: every other mode). Full below `low_haze_y.x` (sine of the height above the horizon), none
// above `low_haze_y.y`.
uniform vec4 low_haze : source_color = vec4(0.0);
uniform vec2 low_haze_y = vec2(0.05, 0.20);

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

vec3 night_sky(vec3 dir, float cloud_a, bool detail) {
	float up = clamp(dir.y, 0.0, 1.0);
	vec3 c = mix(vec3(0.0040, 0.0058, 0.0110), vec3(0.0010, 0.0016, 0.0042), pow(up, 0.45));
	c += vec3(0.010, 0.0065, 0.0035) * exp(-up * 14.0);                 // sodium glow of distant towns
	// twilight: an orange-to-blue afterglow over where the sun went down, fading as it sinks
	vec3 sd0 = normalize(sun_dir);
	float tw = smoothstep(-0.22, -0.01, sd0.y);
	float tow = max(dot(normalize(vec2(dir.x, dir.z) + 1e-5), normalize(vec2(sd0.x, sd0.z) + 1e-5)), 0.0);
	c += (vec3(0.10, 0.045, 0.015) * exp(-up * 9.0) * pow(tow, 2.0) + vec3(0.010, 0.016, 0.03) * exp(-up * 3.0)) * tw * tw;
	float m = dot(dir, normalize(moon_dir));
	c += vec3(0.010, 0.012, 0.018) * pow(max(m, 0.0), 24.0);            // haze round the moon
	if (detail) {
		vec3 sd = dir * 260.0;
		vec3 cell = floor(sd);
		float h = hash13(cell);
		if (h > 0.9935) {
			vec3 o = vec3(hash13(cell + 7.1), hash13(cell + 3.3), hash13(cell + 5.9)) * 0.6 + 0.2;
			float d = length(fract(sd) - o);
			float b = (h - 0.9935) / 0.0065;
			c += vec3(0.85, 0.9, 1.0) * smoothstep(0.22, 0.0, d) * (0.02 + 0.22 * b * b) * smoothstep(0.02, 0.15, up);
		}
		c += vec3(0.80, 0.82, 0.88) * smoothstep(0.99985, 0.99992, m) * 1.4;   // the moon's disc
	}
	// clouds: dark, faintly moonlit, hiding the stars
	c = mix(c, vec3(0.010, 0.011, 0.015) + vec3(0.006, 0.004, 0.002) * exp(-up * 6.0), cloud_a);
	return c;
}

const vec3 UP = vec3(0.0, 1.0, 0.0);
const float RAYLEIGH_ZENITH = 8.4e3;
const float MIE_ZENITH = 1.25e3;
const float SUN_ENERGY = 1000.0;

float hg(float c, float g) {
	return 0.0795774715459 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

vec3 daylight(vec3 dir, vec3 to_sun, float sun_e, vec3 sun_col, float sun_size, bool disk) {
	float zenith_angle = clamp(dot(UP, to_sun), -1.0, 1.0);
	float energy = max(0.0, 1.0 - exp(-((PI * 0.5) - acos(zenith_angle)))) * SUN_ENERGY * sun_e;
	float sun_fade = 1.0 - clamp(1.0 - exp(to_sun.y), 0.0, 1.0);
	vec3 rb = (rayleigh - (1.0 - sun_fade)) * rayleigh_color.rgb * 0.0001;
	vec3 mb = turbidity * mie * mie_color.rgb * 0.000434;
	float zen = acos(max(0.0, dot(UP, dir)));
	float mass = 1.0 / (cos(zen) + 0.15 * pow(93.885 - degrees(zen), -1.253));
	vec3 ext = exp(-(rb * RAYLEIGH_ZENITH * mass + mb * MIE_ZENITH * mass));
	float ct = dot(dir, to_sun);
	float rp = (3.0 / (16.0 * PI)) * (1.0 + pow(ct * 0.5 + 0.5, 2.0));
	vec3 br = rb * rp;
	vec3 bm = mb * hg(ct, mie_eccentricity);
	vec3 lin = pow(energy * ((br + bm) / (rb + mb)) * (1.0 - ext), vec3(1.5));
	lin *= mix(vec3(1.0), pow(energy * ((br + bm) / (rb + mb)) * ext, vec3(0.5)),
		clamp(pow(1.0 - zenith_angle, 5.0), 0.0, 1.0));
	vec3 l0 = 0.1 * ext;
	if (disk) {
		float c0 = cos(sun_size * sun_disk_scale);
		float c1 = cos(sun_size * sun_disk_scale * 0.5);
		l0 += energy * 19000.0 * ext * smoothstep(c0, c1, ct) * sun_col;
	}
	vec3 col = (lin + l0) * 0.04;
	col = pow(col, vec3(1.0 / (1.2 + 1.2 * sun_fade)));
	float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
	col = max(mix(vec3(lum), col, sky_saturation), vec3(0.0));
	return col * exposure;
}

void sky() {
	vec3 to_sun = normalize(sun_dir);
	bool sun_up = to_sun.y > 0.0;
	float sun_e = (LIGHT0_ENABLED && sun_up) ? LIGHT0_ENERGY / max(sun_k, 0.05) : 1.0;
	vec3 sun_col = (LIGHT0_ENABLED && sun_up) ? LIGHT0_COLOR : vec3(1.0, 0.6, 0.4);
	vec3 dir = EYEDIR;
	if (holo && !AT_CUBEMAP_PASS) {
		float t = pow(clamp(dir.y, 0.0, 1.0), 0.5);
		vec3 c = mix(holo_horizon.rgb, holo_top.rgb, t);
		if (dir.y < 0.0) {
			c = mix(holo_horizon.rgb, vec3(0.0), clamp(-dir.y * 6.0, 0.0, 1.0));
		}
		vec4 cl = texture(cloud_tex, SKY_COORDS);
		c = mix(c, holo_cloud.rgb * 0.12, cl.a * 0.12);
		COLOR = c;
	} else {
		vec3 d = vec3(dir.x, max(dir.y, 0.0), dir.z);
		float sun_size = LIGHT0_ENABLED ? max(LIGHT0_SIZE, 0.0093) : 0.0093;   // the real sun is 0.53 deg
		vec3 sky_c = daylight(normalize(d + vec3(0.0, 0.0001, 0.0)), to_sun, sun_e, sun_col, sun_size, !AT_CUBEMAP_PASS);
		// Overcast: the sky goes towards a flat cloud grey lit by the sun and sky together.
		// Overcast: a flat grey that keeps giving light when the sun itself is dimmed by the cloud.
		vec3 grey = vec3(0.80, 0.82, 0.86) * (0.08 + 0.32 * clamp(to_sun.y * 2.0, 0.0, 1.0));
		sky_c = mix(sky_c, grey, overcast * 0.85);
		// Clouds: lit by the sun's colour (a lit cloud is a few times brighter than blue sky), brighter
		// towards the sun (forward scattering), greyer when the cover is thick.
		vec4 cl = texture(cloud_tex, SKY_COORDS);
		float a = clamp(cl.a * cloud_alpha, 0.0, 1.0);
		float toward = pow(max(dot(dir, to_sun), 0.0), 8.0);
		vec3 lit = sun_col * sun_e * (0.45 + 0.4 * toward) * cl.rgb * clamp(to_sun.y * 3.0 + 0.15, 0.1, 1.0) + sky_c * 0.5;
		lit = mix(lit, grey * 0.9, overcast);
		vec3 c = mix(sky_c, lit, a * smoothstep(0.0, 0.03, dir.y));
		if (dir.y < 0.0) {
			// Below the horizon: the sunlit ground (its colour bounces up into shadows and under eaves),
			// fading into the horizon haze.
			vec3 irr = sun_col * sun_e * clamp(to_sun.y, 0.0, 1.0) + vec3(0.22);
			vec3 g = (AT_CUBEMAP_PASS ? bounce_color.rgb : ground_color.rgb) * irr;
			c = mix(sky_c * 0.9, g, smoothstep(0.0, 0.08, -dir.y));
		}
		if (night > 0.0) {
			vec3 nd = vec3(dir.x, max(dir.y, 0.0), dir.z);
			vec3 nc = night_sky(normalize(nd + vec3(0.0, 0.0001, 0.0)), a * smoothstep(0.0, 0.03, dir.y), !AT_CUBEMAP_PASS);
			if (dir.y < 0.0) {
				nc = mix(nc, vec3(0.002, 0.0025, 0.003), smoothstep(0.0, 0.08, -dir.y));
			}
			c = c * (1.0 - night * 0.9) + nc * night;
		}
		if (low_haze.a > 0.0 && !AT_CUBEMAP_PASS) {
			c = mix(c, low_haze.rgb, low_haze.a * (1.0 - smoothstep(low_haze_y.x, low_haze_y.y, dir.y)));
		}
		COLOR = c;
	}
}
