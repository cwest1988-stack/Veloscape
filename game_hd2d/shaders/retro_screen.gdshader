shader_type canvas_item;
// Screen filter: now just a slight film grain (owner, 20 Nov 2026: "remove PS2 effect and add slight
// grain"; the "PS2" scanlines, colour fringing and vignette of 14 Nov 2026 are off: scan, fringe_px and
// vignette default to 0, the code is kept) over the 3D picture. Drawn on a CanvasLayer under the HUD and menus
// (main.gd), so text and panels stay crisp. strength 0..1 scales the grain / scanline / fringe /
// vignette part.
// Also a colour grade (tint, saturation, contrast, lift, posterize) and an optional painterly
// filter (a Kuwahara filter: flattens detail into soft patches of colour, keeps edges), used by the
// art-style looks (main.gd --look=). All neutral by default.

// LOW_POWER (settings.gd _low_shaders): no reduced copies of the screen are made, and the tilt-shift reads 8 taps.
#ifdef LOW_POWER
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
#else
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
#endif
uniform float strength = 1.0;
uniform float grain = 0.022;        // grain amplitude at full strength (slight)
uniform float scan = 0.0;           // how much darker the gaps between scanlines are
uniform float lines = 480.0;        // scanlines over the screen height (a PS2 picture was 448-480)
uniform float fringe_px = 0.0;      // red / blue offset, pixels at 1080p
uniform float vignette = 0.0;
uniform float vignette_from = 0.35;  // where the vignette starts (0.35 = from near the middle; main.gd 0.55 for HD-2D)
// Colour grade.
uniform vec3 tint = vec3(1.0);       // multiplies the picture (warm / cool)
uniform float saturation = 1.0;
uniform float contrast = 1.0;
uniform float lift = 0.0;            // raises the shadows
uniform float posterize = 0.0;       // colour levels per channel (0 = off): chunky colour banding
// Painterly filter: radius in pixels at 1080p (0 = off).
uniform float paint_radius = 0.0;

// HD-2D tilt-shift (owner, 28 Nov 2026: "add tilt shift like 2.5 games do"): the picture is sharp in a
// band across the screen at the rider's height and blurs more and more towards the top and the bottom,
// like a miniature photographed with a tilted lens. On top of the camera's own depth of field.
uniform float tilt = 0.0;          // blur radius at the far top / bottom, pixels at 1080p (0 = off)
uniform float tilt_y = 0.62;       // the middle of the sharp band (0 top .. 1 bottom): the rider on screen
uniform float tilt_band = 0.12;    // half the band's height (below tilt_y), as a share of the screen
uniform float tilt_fall = 0.36;    // how far beyond the band the blur takes to reach full strength
// (build spec A.8 / B.8) main.gd sets the band from the rider sprite's rectangle on screen, so the whole rider
// and bike stay sharp: tilt_band below the middle, tilt_band_up above it (< 0 = the first look, 1.9 x
// tilt_band). tilt_up_k scales the blur above the band (1 = as before; A/B 0.4, --tilt-up=N).
uniform float tilt_band_up = -1.0;
uniform float tilt_up_k = 1.0;

// HD-2D PIXEL ART (owner, 28 Nov 2026: "i wanted pixel 2.5 what are these textures?"): the whole 3D
// picture is redrawn on ONE grid of square pixels, the same size everywhere on screen (rider, houses,
// trees, road alike), `pix` of them down the screen's height, each the scene's colour at its middle
// brought to a small palette (brightness in `pix_steps` steps with a little ordered dither, colour in
// coarse steps). The tilt-shift blur below is applied AFTER this, so the pixels are crisp in the sharp
// band and melt smoothly outside it.
uniform float pix = 0.0;           // pixels down the screen height (0 = off)
uniform float pix_steps = 28.0;
uniform float pix_dither = 0.10;

vec3 pix_at(vec2 uv, vec2 px) {
	float bs = max(1.0, floor(1.0 / (px.y * pix) + 0.5));       // one pixel's size in screen pixels
	vec2 cell = floor(uv / (px * bs));
	// (four reads of the SHARP picture inside the pixel: the engine's reduced copies of the screen are
	// pre-blurred, which made every pixel a sample of a blurred picture)
	vec2 mid = (cell + 0.5) * bs * px;
	vec2 q = bs * px * 0.25;
	vec3 c = (textureLod(screen_tex, mid + vec2(-q.x, -q.y), 0.0).rgb + textureLod(screen_tex, mid + vec2(q.x, -q.y), 0.0).rgb
		+ textureLod(screen_tex, mid + vec2(-q.x, q.y), 0.0).rgb + textureLod(screen_tex, mid + vec2(q.x, q.y), 0.0).rgb) * 0.25;
	float l = max(dot(c, vec3(0.30, 0.59, 0.11)), 1e-4);
	float bayer = (mod(mod(cell.x, 2.0) * 2.0 + mod(cell.y, 2.0) * 3.0, 4.0) + 0.5) / 4.0;
	float lq = floor(l * pix_steps + 0.5 + (bayer - 0.5) * pix_dither) / pix_steps;
	c *= lq / l;
	c = floor(c * 38.0 + 0.5) / 38.0;
	float l2 = dot(c, vec3(0.30, 0.59, 0.11));
	return clamp(mix(vec3(l2), c, 1.14), 0.0, 1.0);
}

vec3 screen_at(vec2 uv, vec2 px, float lod) {
	return pix > 0.0 ? pix_at(uv, px) : textureLod(screen_tex, uv, lod).rgb;
}

vec3 tilt_blur(vec2 uv, vec2 px, float r) {
#ifdef LOW_POWER
	vec3 acc_lp = textureLod(screen_tex, uv, 0.0).rgb;
	for (int i = 0; i < 8; i++) {
		float a = float(i) * 2.399963;
		float rr = sqrt((float(i) + 0.5) / 8.0) * r;
		acc_lp += textureLod(screen_tex, uv + vec2(cos(a), sin(a)) * rr * px, 0.0).rgb;
	}
	return acc_lp / 9.0;
#else
	// 16 taps on a golden-angle spiral (without the pixel grid each is read from a softer copy of the screen)
	vec3 acc = screen_at(uv, px, 0.0);
	float lod = log2(max(r * 0.4, 1.0));
	for (int i = 0; i < 16; i++) {
		float a = float(i) * 2.399963;
		float rr = sqrt((float(i) + 0.5) / 16.0) * r;
		acc += screen_at(uv + vec2(cos(a), sin(a)) * rr * px, px, lod);
	}
	return acc / 17.0;
#endif
}

float hash(vec2 p) {
	p = fract(p * vec2(443.897, 441.423));
	p += dot(p, p.yx + 19.19);
	return fract((p.x + p.y) * p.x);
}

// Kuwahara filter: the mean of whichever of the four quadrants round the pixel varies least.
vec3 kuwahara(vec2 uv, vec2 px, float r) {
	vec3 best = vec3(0.0);
	float best_v = 1e9;
	int n = int(clamp(r, 1.0, 6.0));
	float step_px = r / float(n);
	for (int q = 0; q < 4; q++) {
		vec2 dir = vec2(q == 0 || q == 3 ? -1.0 : 1.0, q < 2 ? -1.0 : 1.0);
		vec3 m = vec3(0.0);
		vec3 m2 = vec3(0.0);
		float cnt = 0.0;
		for (int i = 0; i <= n; i++) {
			for (int j = 0; j <= n; j++) {
				vec3 c = texture(screen_tex, uv + dir * vec2(float(i), float(j)) * step_px * px).rgb;
				m += c;
				m2 += c * c;
				cnt += 1.0;
			}
		}
		m /= cnt;
		vec3 v3 = m2 / cnt - m * m;
		float v = v3.r + v3.g + v3.b;
		if (v < best_v) {
			best_v = v;
			best = m;
		}
	}
	return best;
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = SCREEN_PIXEL_SIZE;
	float k = clamp(strength, 0.0, 1.0);
	float scale1080 = 1.0 / (px.y * 1080.0);   // pixels at this resolution per pixel at 1080p
	float edge = length(uv - 0.5) * 1.4;
	vec3 c;
	if (paint_radius > 0.0) {
		c = kuwahara(uv, px, paint_radius * scale1080);
	} else {
		if (pix > 0.0) {
			// The grid supplies the entire colour, so skip the unfiltered screen reads.
			c = pix_at(uv, px);
		} else {
			// A hint of colour fringing: red and blue sampled a fraction of a pixel apart, more at the edges.
			float off = fringe_px * k * (0.4 + edge) * px.x * scale1080;
#ifdef LOW_POWER
			c = textureLod(screen_tex, uv, 0.0).rgb;
#else
			c.r = texture(screen_tex, uv + vec2(off, 0.0)).r;
			c.g = texture(screen_tex, uv).g;
			c.b = texture(screen_tex, uv - vec2(off, 0.0)).b;
#endif
		}
		if (tilt > 0.0) {
			float dy = uv.y - tilt_y;
			float up = tilt_band_up >= 0.0 ? tilt_band_up : tilt_band * 1.9;
			float tk = dy < 0.0 ? smoothstep(up, up + tilt_fall * 1.3, -dy) * tilt_up_k
				: smoothstep(tilt_band, tilt_band + tilt_fall, dy);
			float tr = tilt * scale1080 * tk;
			if (tr > 0.5) {
				c = tilt_blur(uv, px, tr);
			}
		}
	}
	// Colour grade.
	c *= tint;
	float lum = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(vec3(lum), c, saturation);
	c = (c - 0.5) * contrast + 0.5;
	c = c + lift * (1.0 - c);
	c = max(c, vec3(0.0));
	if (posterize > 0.0) {
		c = floor(c * posterize + 0.5) / posterize;
	}
	if (scan != 0.0) {
		// Scanlines: a soft cosine across each line, so it never aliases into bands.
		float y = uv.y * lines;
		float sl = 1.0 - scan * k * (0.5 + 0.5 * cos(y * 6.2831853));
		c *= sl;
	}
	if (grain != 0.0) {
		// Film grain: changes 24 times a second, strongest in the mid-tones (as on a CRT / video).
		float t = floor(TIME * 24.0);
		float n = hash(floor(FRAGCOORD.xy / 1.5) + vec2(t * 17.0, t * 31.0)) - 0.5;
		float l = dot(c, vec3(0.299, 0.587, 0.114));
		c += n * grain * k * (0.35 + 0.65 * (1.0 - abs(l * 2.0 - 1.0)));
	}
	// Gentle vignette.
	c *= 1.0 - vignette * k * smoothstep(vignette_from, 0.95, edge);
		if (pix > 0.0) {
		vec3 haze = textureLod(screen_tex, uv, 5.6).rgb;
		float v = dot(c,vec3(.28,.55,.17));
		c = mix(vec3(v), c, 1.125);
		c += vec3(.048,.032,.102) * (1.0-smoothstep(.03,.56,v));
		c += vec3(.07,.041,-.002)*smoothstep(.35,.92,v);
		c += max(haze-vec3(.47,.48,.55),vec3(0.0))*.32;
		c = floor(c*39.0+.5)/39.0;
	}
	COLOR = vec4(c, 1.0);
}

