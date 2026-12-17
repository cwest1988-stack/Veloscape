// Veloscape HD-2D: pixel-art surfaces on the 3D world (owner, 28 Nov 2026: "2.5d think octopath
// traveler / final fantasy style. really focus on the pixel style 2.5d visuals").
// Every surface works its COLOUR out on a grid of square texels in its own texture space
// (pixel_ppm texels per metre: road and pavement along / across the road, walls along / up the wall,
// the ground in world x / z), in a few tones per material with a little ordered dither, as a pixel
// artist would paint it; the LIGHT (sun, shadows, lamps, bloom, depth of field) stays per screen pixel.
// Where a texel would be smaller than a screen pixel the grid fades out (px_k), or it would shimmer.
global uniform float pixel_ppm;      // texels per metre (0 = the grid is off)

float px_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// The texel a point (metres) lies in.
vec2 px_cell(vec2 m) {
	return floor(m * pixel_ppm);
}

// How much of the grid shows here: 1 close up .. 0 where a texel is about a screen pixel or less.
float px_k(vec2 m) {
	if (pixel_ppm <= 0.0) {
		return 0.0;
	}
	// (by the texel's AREA on screen, so a roof or a road seen at a slant keeps its pattern, until
	// one side of the texel is far under a pixel)
	vec2 fw = fwidth(m) * pixel_ppm;
	float area = sqrt(max(fw.x * fw.y, 1e-12));
	return (1.0 - smoothstep(0.75, 1.2, area)) * (1.0 - smoothstep(2.2, 3.6, max(fw.x, fw.y)));
}

// A point moved to the middle of its texel (by k).
vec2 px_snap(vec2 m, float k) {
	return mix(m, (floor(m * pixel_ppm) + 0.5) / pixel_ppm, k);
}

// A colour brought to the palette: brightness in steps (a touch of 2 x 2 ordered dither between
// neighbouring steps), shadows a little cooler, lights a little warmer, slightly richer colour.
vec3 px_quant_d(vec3 c, vec2 cell, float k, float steps, float dither) {
	if (pixel_ppm <= 0.0) {
		return c;
	}
	vec3 g = sqrt(max(c, vec3(0.0)));
	float l = max(dot(g, vec3(0.30, 0.59, 0.11)), 1e-4);
	float bayer = (mod(mod(cell.x, 2.0) * 2.0 + mod(cell.y, 2.0) * 3.0, 4.0) + 0.5) / 4.0;
	float lq = floor(l * steps + 0.5 + (bayer - 0.5) * dither * k) / steps;
	lq = mix(l, lq, k);
	vec3 q = g * (lq / l);
	q = mix(q, q * vec3(0.90, 0.95, 1.12), (1.0 - smoothstep(0.12, 0.42, lq)) * 0.8);
	q = mix(q, q * vec3(1.07, 1.02, 0.90), smoothstep(0.55, 0.9, lq) * 0.8);
	float l2 = dot(q, vec3(0.30, 0.59, 0.11));
	q = max(mix(vec3(l2), q, 1.22), vec3(0.0));
	return q * q;
}

vec3 px_quant(vec3 c, vec2 cell, float k) {
	return px_quant_d(c, cell, k, 18.0, 0.08);     // (photo textures: many gentle steps)
}

// ---- authored pixel-art tiles (HD-2D build spec A.6; first used by house_kit.gdshader) ----
// A texel is drawn as a hard square and only blends into its neighbour within about one screen pixel of
// their shared edge, so edges stay crisp without crawling as the camera moves; once a texel is smaller
// than a screen pixel (per axis, so a wall seen at a slant keeps hard rows) the read turns into an
// ordinary filtered, mipmapped one. p = texel coordinates (texel k spans k .. k + 1); dpx / dpy =
// dFdx / dFdy of p, which the CALLER takes at the top of fragment(): derivatives inside a branch that
// differs between neighbouring pixels (one part beside another) are undefined.
//
// The blend across an edge (HSG, 29 Nov 2026; criterion 3, "4-9 colours on a lit wall", measured 19-21): while a
// texel covers more than ~1.6 screen pixels there is NO blend - every texel is one flat colour and an edge falls
// between two pixels, as in drawn pixel art. The old one-pixel ramp put an in-between pixel on every texel edge,
// and with texels 2-4 px wide that was a third of the wall and half its colours. The ramp comes back as a texel
// shrinks towards ~1.2 px (w = texels per pixel 0.6 .. 0.85), where a hard edge would start to crawl.
vec2 px_aa_ramp(vec2 w) {
	return w * smoothstep(vec2(0.6), vec2(0.85), w);
}

// The weight of the texel above (or right of) an edge, d texels from it, w texels per pixel across it.
float px_aa_w(float d, float w) {
	return clamp(d / max(w * smoothstep(0.6, 0.85, w), 1e-5) + 0.5, 0.0, 1.0);
}

vec2 px_aa_point(vec2 p, vec2 dpx, vec2 dpy) {
	vec2 w = abs(dpx) + abs(dpy);
	vec2 s = floor(p + 0.5);                                    // the nearest texel edge
	vec2 pa = s + clamp((p - s) / max(px_aa_ramp(w), vec2(1e-5)), -0.5, 0.5); // texel centre, or the ramp across the edge
	return mix(pa, p, smoothstep(vec2(0.7), vec2(1.0), w));
}

// Light per texel (HSG, 29 Nov 2026): the view-space offset from this fragment to the middle of its texel, for
// LIGHT_VERTEX = VERTEX + this. Shadows, lamps and fog are then worked out once per texel, so the soft edge of a
// tree's or an eave's shadow steps texel by texel instead of shading across them (another source of extra colours
// on a lit wall). p = texel coordinates on a flat face; dpx / dpy their screen derivatives and dvx / dvy those of
// VERTEX, all taken at the top of fragment(). Fades out as a texel shrinks to a pixel; zero edge-on.
vec3 px_light_offset(vec2 p, vec2 dpx, vec2 dpy, vec3 dvx, vec3 dvy) {
	float det = dpx.x * dpy.y - dpy.x * dpx.y;
	vec2 w = abs(dpx) + abs(dpy);
	if (abs(det) < 1e-9 || max(w.x, w.y) > 1.2) {
		return vec3(0.0);
	}
	vec2 d = floor(p) + 0.5 - p;                                // to the texel's middle, in texels
	float a = (d.x * dpy.y - dpy.x * d.y) / det;                // ... in screen pixels: d = dpx a + dpy b
	float b = (dpx.x * d.y - d.x * dpx.y) / det;
	return (dvx * a + dvy * b) * (1.0 - smoothstep(0.85, 1.2, max(w.x, w.y)));
}

// The sun's shadow in three flat steps, for a light() function (house shader track, 29 Nov 2026; HD-2D review:
// "per-screen-pixel grain wherever a wall is in partial shadow", 25% lone pixels on a white render front). Godot's
// soft directional shadow turns its sample disc by a hash of the SCREEN pixel, so even with the light worked out at
// the texel's middle (px_light_offset) ATTENUATION differs from pixel to pixel across a penumbra: a checker of warm
// and blue-grey pixels. Stepped to 0 / 0.5 / 1 the penumbra reads as one half-shade band of whole texels, as a
// pixel artist paints a soft shadow; only a texel sitting right on a step can still split. (sky_env.gd now gives the
// HD-2D sun hard shadows, which are one value per texel anyway; the steps still matter for --light=r1's soft ones, the
// blend between two shadow cascades and the fade at the shadows' far edge.)
const float PX_SHADOW_LO = 0.25;
const float PX_SHADOW_HI = 0.75;
float px_shadow_step(float a) {
	return a < PX_SHADOW_LO ? 0.0 : (a > PX_SHADOW_HI ? 1.0 : 0.5);
}

// ... and a lift for the shadow lookup, added to LIGHT_VERTEX: the point is moved off the face along its normal (n, view
// space) by 2 cm plus 1.2 mm per metre away (the shadow map's texels grow with distance, cascade by cascade). With hard
// sun shadows the walls the low sun grazes caught their own shadow in diagonal stripes ("acne", 29 Nov 2026: bands of lit
// and shaded texels across every render front in the chase view; with the soft filter the same thing was the per-pixel
// speckle). A few centimetres of offset is invisible at house scale.
vec3 px_shadow_lift(vec3 n, vec3 v) {
	return n * (0.02 + 0.0012 * max(-v.z, 0.0));
}

// One layer of a tile array read that way (the sampler wants filter_linear_mipmap(_anisotropic) and
// repeat_enable; size = the tile's size in texels).
vec4 px_aa(sampler2DArray t, vec2 p, vec2 dpx, vec2 dpy, vec2 size, float layer) {
	vec2 pu = px_aa_point(p, dpx, dpy);
	return textureGrad(t, vec3(fract(pu / size), layer), dpx / size, dpy / size);
}

// Procedural parts (glass, frames, doors: one tone per texel from a rule) are anti-aliased the same way
// with four taps: the texels round p and their weights,
//     colour = mix(mix(c(t00), c(t00 + (1, 0)), w.x), mix(c(t00 + (0, 1)), c(t00 + (1, 1)), w.x), w.y)
// (PX_AA4 below writes that out for a function c(ivec2)). Inside a texel a weight is 0 or 1, so only one
// texel counts; across an edge it ramps over one screen pixel - only once a texel is under ~1.6 px (px_aa_ramp).
vec2 px_aa_taps(vec2 p, vec2 dpx, vec2 dpy, out ivec2 t00) {
	vec2 w = abs(dpx) + abs(dpy);
	vec2 s = floor(p + 0.5);
	t00 = ivec2(s) - ivec2(1);
	return clamp((p - s) / max(px_aa_ramp(w), vec2(1e-5)) + 0.5, 0.0, 1.0);
}
#define PX_AA4(F, T, W) mix(mix(F(T), F((T) + ivec2(1, 0)), (W).x), mix(F((T) + ivec2(0, 1)), F((T) + ivec2(1, 1)), (W).x), (W).y)

// How far a procedural pattern should have faded into its part's mean tone: 0 while a texel covers a
// screen pixel or more, 1 once it is well under one (spec A.5: smoothstep(0.6, 1.0, fwidth)), so the
// rule never aliases into moire in the distance (tiles fade through their mipmaps instead).
float px_aa_fade(vec2 dpx, vec2 dpy) {
	vec2 w = abs(dpx) + abs(dpy);
	return smoothstep(0.6, 1.0, max(w.x, w.y));
}
