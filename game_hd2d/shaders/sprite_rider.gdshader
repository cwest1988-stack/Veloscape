shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, shadows_disabled, fog_disabled;
// HD-2D: the rider's pixel sprite on screen (scripts/sprite_rider.gd; build spec B.4 pass 2 / B.8).
// `tex` is the sprite picture, already finished by pass 1 (shaders/sprite_rider_post.gdshader: tones, lines,
// outline, clean-up; the second clean-up pass in sprite_rider.gd). This only shows it: nearest texels (the quad
// is exactly PX x n real pixels with its corner on a whole pixel, so every art pixel is n x n screen pixels),
// opaque where alpha > 0.5, and drawn `pull` metres nearer along each view ray, so the road doesn't cut off the
// tyres while the picture stays where it is.
// The palette is final, but the quad is drawn INTO the world's picture, which then gets exposure (1.3), the
// screen-mode bloom, the AgX tone curve, contrast 1.07 / saturation 1.16 and the warm retro tint (1.06, 1, 0.91):
// black shorts came out slate, #cc1f1f as #f8391c (orange) and the white helmet beige (criteria 19 / 30). So
// `comp` runs that chain BACKWARDS (Godot 4.7.2's own tonemap code, read out of the engine: AgX = inset matrix,
// allenwp curve, outset matrix; then Godot's sRGB approximation, contrast and saturation): the colour written is
// the one that comes out of the chain as the palette colour. Checked with --sprite-calib=3 (a chart of known
// sRGB targets: on screen they read back within a few levels). Measured too: the bloom adds ~0.005 of light
// round the rider (glow_est). Whites first go through a soft shoulder (white_knee / white_slope on linear
// luminance): lit white kit level with a lit white uPVC frame in the same shot (criterion 30), and the light
// it needs stays round the bloom threshold (no halo round a white sock).
// classic = the first sprite (sprite_rider.gd --sprite-classic, and the lite / Compatibility path): a lit
// render with a dark 1 px outline and 9 brightness steps done here.
// Fix round 2: the texel comes from the SCREEN position, not the quad's UVs (fix plan sprite 3). Each corner is
// pulled along its own view ray, so off the screen's axis the four corners get different w and perspective-correct
// UVs bent across the quad: a patch at the quad's middle sat on a grid 1 px off at 1080p, and at 3840 x 1949 a row
// in ~33 was 6 px. Art pixel (i, j) is now exactly real pixels origin_px + n_px * (i, j) .. + n_px, whatever the
// geometry does (the pull still moves the depth). The bike lamps are painted here too (lamp_rect / lamp_col):
// their glowing boxes in the world sat behind this quad, which is drawn nearer than the rider.
uniform sampler2D tex : source_color, filter_nearest;
// The Compatibility renderer (the web build) works its shaders in sRGB, not linear light: `tex` arrives as stored
// (undecoded) and the engine turns the ALBEDO written here into linear with a cubic approximation before it lights
// and tone-maps. So there the picture is decoded here and the result goes out through that cubic solved backwards
// (compat_out; sprite_rider.gd NR_HELPER has the measurements): the same light reaches the same chain.
uniform bool compat = false;
uniform float key_gain = 1.0;               // scales the palette (linear) before the compensation
uniform float pull = 0.0;
uniform bool classic = false;
uniform float px = 84.0;
uniform vec3 outline = vec3(0.012, 0.010, 0.022);
uniform int calib = 0;                      // --sprite-calib: 1 / 2 a chart of linear values as is, 3 sRGB targets
uniform sampler2D calib_tex : filter_nearest;
// the world's picture chain, set every frame by sprite_rider.gd from the Environment and the retro filter
uniform bool comp = true;
uniform float exposure = 1.3;
uniform vec4 agx = vec4(1.25, 0.534, 1.0, 1.0);   // allenwp curve: contrast, toe a, slope, w (from agx contrast / white)
uniform float con = 1.07;
uniform float sat = 1.16;
uniform vec3 tint = vec3(1.06, 1.0, 0.91);
uniform float glow_est = 0.005;
uniform float white_knee = 0.40;
uniform float white_slope = 0.45;
uniform float hdr_max = 1.6;                // cap on the light written (after exposure): a colour AgX can't show
                                            // (pure cyan, pure red) would need thousands and bloom over everything
// the texel grid in real screen pixels (sprite_rider.gd, every frame); n_px 0 = use the UVs (first frames)
uniform vec2 origin_px = vec2(0.0);         // the quad's top-left corner
uniform float n_px = 0.0;                   // real pixels per art pixel
uniform float quad_art = 64.0;              // the quad's size in art pixels (the picture may still be the last size)
uniform vec2 screen_px = vec2(1920.0, 1080.0);   // the frame's real size (FRAGCOORD may be at a 3D scale)
// the bike lamps of the picture shown: art-pixel box [x0, y0, x1, y1) (x1 <= x0: off) and linear colour
uniform vec4 lamp_rect[2];
uniform vec3 lamp_col[2];
uniform float lamp_hot = 4.0;               // the hot pixel's light over the palette colour (it blooms)

// Godot 4.7.2 tonemap.glsl: the AgX matrices, inverted (GLSL mat3 is column by column)
const mat3 INSET_INV = mat3(vec3(2.114473395, -0.370504268, -0.165931398), vec3(-1.027378470, 1.552926184, -0.254715528),
	vec3(-0.087094925, -0.182421916, 1.420646926));
const mat3 OUTSET_INV = mat3(vec3(0.570774518, 0.130619007, 0.089066981), vec3(0.377615922, 0.842960637, 0.187404665),
	vec3(0.051609560, 0.026420356, 0.723528354));
const float CROSS = 0.18;        // allenwp: crossover point (toe below, shoulder above)

void vertex() {
	// move each vertex along its own view ray: the projection is unchanged, only the depth moves
	vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float l = max(length(v), 1e-4);
	v *= max(l - pull, 0.05) / l;
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
}

vec3 srgb_enc(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

// The allenwp curve backwards, per channel (y < 1).
float curve_inv(float y) {
	y = clamp(y, 0.0, 0.9999);
	if (y < CROSS) {
		return pow(agx.y * y / (1.0 - y), 1.0 / agx.x);       // toe: y = x^c / (x^c + a)
	}
	float yy = y - CROSS;                                     // shoulder: a quadratic in x - CROSS
	float a = agx.z / agx.w;
	float b = agx.z * (1.0 - yy / (1.0 - CROSS));
	return CROSS + (-b + sqrt(b * b + 4.0 * a * yy)) / (2.0 * a);
}

// The light to write so that the world's chain shows the linear palette colour `lin` on screen.
vec3 to_scene(vec3 lin) {
	vec3 t = srgb_enc(lin) / tint;                            // the sRGB value wanted before the retro tint
	float m = (t.r + t.g + t.b) / 3.0;
	t = m + (t - m) / sat;                                   // saturation (about the mean, in sRGB)
	t = 0.5 + (t - 0.5) / con;                               // contrast
	vec3 l = mix(vec3(0.0), pow((max(t, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(1e-4), t));
	vec3 y = OUTSET_INV * l;                                  // AgX outset
	vec3 h = INSET_INV * vec3(curve_inv(y.r), curve_inv(y.g), curve_inv(y.b));
	// the bloom adds glow_est (screen mode, after exposure): take it off, but never below 0 (fix plan sprite 12)
	return clamp(h - glow_est, vec3(0.0), vec3(hdr_max)) / exposure;
}

vec3 show(vec3 lin) {
	lin *= key_gain;
	float yl = dot(lin, vec3(0.2126, 0.7152, 0.0722));
	if (yl > white_knee) {                                    // the white shoulder (luminance only, hue kept)
		lin *= (white_knee + (yl - white_knee) * white_slope) / yl;
	}
	return comp ? to_scene(lin) : lin;
}

float alpha_at(vec2 c) {
	return step(0.5, texture(tex, c).a);
}

vec3 compat_out(vec3 lin) {
	lin = clamp(lin, vec3(0.0), vec3(4.0));
	vec3 x = pow(lin, vec3(1.0 / 2.2));
	for (int i = 0; i < 5; i++) {
		vec3 f = x * (x * (x * 0.305306011 + 0.682171111) + 0.012522878) - lin;
		vec3 df = x * (x * 0.915918033 + 1.364342222) + 0.012522878;
		x = clamp(x - f / df, vec3(0.0), vec3(3.0));
	}
	return x;
}

void fragment() {
	if (calib == 3) {
		ALBEDO = comp ? to_scene(texture(calib_tex, UV).rgb) : texture(calib_tex, UV).rgb;   // round trip, no shoulder
	} else if (calib > 0) {
		ALBEDO = texture(calib_tex, UV).rgb;
	} else if (!classic) {
		ivec2 ts = textureSize(tex, 0);
		ivec2 ip = ivec2(floor(UV * vec2(ts)));
		if (n_px > 0.5) {
			// the art pixel under this screen pixel; a picture of another size (for a frame after a resize) is
			// centred in the quad
			vec2 f = FRAGCOORD.xy * screen_px / VIEWPORT_SIZE;
			ip = ivec2(floor((f - origin_px) / n_px)) - (ivec2(int(round(quad_art))) - ts) / 2;
		}
		// a bike lamp: front is a neat bar, rear (i == 1) is a crisp round LED disc with a glowing centre
		vec2 c = vec2(ip) + 0.5;
		int lamp = -1;
		for (int i = 0; i < 2; i++) {
			vec4 r = lamp_rect[i];
			if (r.z > r.x && c.x > r.x && c.x < r.z && c.y > r.y && c.y < r.w) {
				if (i == 1) {
					vec2 ctr = 0.5 * vec2(r.x + r.z, r.y + r.w);
					vec2 rad = max(0.5 * vec2(r.z - r.x, r.w - r.y), vec2(1.0));
					vec2 d = (c - ctr) / rad;
					if (dot(d, d) <= 1.02) {
						lamp = i;
					}
				} else {
					lamp = i;
				}
			}
		}
		if (lamp >= 0) {
			vec4 r = lamp_rect[lamp];
			vec2 hot = (lamp == 1)
				? (floor(0.5 * vec2(r.x + r.z, r.y + r.w)) + 0.5)
				: (floor(vec2(0.5 * (r.x + r.z), r.y + (r.w - r.y) / 3.0)) + 0.5);
			bool is_hot = (r.z - r.x) * (r.w - r.y) >= 3.0 && all(lessThan(abs(c - hot), vec2(0.75)));
			ALBEDO = is_hot ? lamp_col[lamp] * lamp_hot / exposure : show(lamp_col[lamp]);
		} else {
			if (any(lessThan(ip, ivec2(0))) || any(greaterThanEqual(ip, ts))) {
				discard;
			}
			vec4 s = texelFetch(tex, ip, 0);
			if (s.a < 0.5) {
				discard;
			}
			if (compat) {
				s.rgb = mix(s.rgb / 12.92, pow((s.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), s.rgb));
			}
			ALBEDO = show(s.rgb);
		}
	} else {
		vec2 t = vec2(1.0 / px);
		vec2 c = (floor(UV * px) + 0.5) * t;
		vec4 s = texture(tex, c);
		float a = step(0.5, s.a);
		float n = max(max(alpha_at(c + vec2(t.x, 0.0)), alpha_at(c - vec2(t.x, 0.0))), max(alpha_at(c + vec2(0.0, t.y)), alpha_at(c - vec2(0.0, t.y))));
		if (a < 0.5 && n < 0.5) {
			discard;
		}
		vec3 col = s.rgb / max(s.a, 0.5);
		// a few steps of brightness, a little more colour and contrast (the picture was tone-mapped once already)
		vec3 g = sqrt(max(col, vec3(0.0)));
		float l = max(dot(g, vec3(0.30, 0.59, 0.11)), 1e-4);
		float lq = floor(l * 9.0 + 0.5) / 9.0;
		g *= lq / l;
		g = mix(vec3(dot(g, vec3(0.30, 0.59, 0.11))), g, 1.12);
		g = clamp((g - 0.5) * 1.06 + 0.5, 0.0, 1.0);
		col = g * g;
		ALBEDO = a > 0.5 ? col : outline;
	}
	if (compat && !classic) {
		ALBEDO = compat_out(ALBEDO);
	}
}
