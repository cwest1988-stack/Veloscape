shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_always, shadows_disabled, fog_disabled;
// HD-2D rider, the "smooth pixel" look (scripts/sprite_rider.gd, the default since 2 Dec 2026; owner: "i still
// really dont like the pixel sprite model ... it needs to fit the 2.5 pixel theme better").
// `tex` is the 3D rider and bike rendered THIS frame by an orthographic camera in a small HDR SubViewport, lit by
// the scene's own light (the sun through a copy that follows the shade probe, the sky's ambient, street and bike
// lamps), at `ss` x `ss` samples per art pixel. Values are linear scene light before exposure, exactly what a
// world surface writes, so the world's exposure, bloom, tone curve, grade and retro tint treat the rider like
// everything round it (no palette compensation as in the chunky sprite).
// Here each screen pixel finds its art pixel (the quad's corner sits on a whole real pixel: art pixel (i, j) =
// real pixels origin_px + n_px * (i, j) .. + n_px), averages that art pixel's ss x ss samples (premultiplied by
// their coverage) and draws the art pixel as one flat colour. The share of samples the rider covers is the art
// pixel's opacity, eased between cov_lo and cov_hi: edges, spokes and cables are soft at the art grid instead of
// a hard staircase that crawls as the rider moves, and there is no outline. Drawn `pull` metres nearer along each
// view ray (as the chunky sprite), so the road never cuts the tyres; depth is written for the depth of field.
uniform sampler2D tex : filter_nearest, repeat_disable;
uniform float pull = 0.0;
uniform int ss = 3;                          // samples per art pixel, each way
uniform vec2 origin_px = vec2(0.0);          // the quad's top-left corner (real pixels)
uniform float n_px = 0.0;                    // real pixels per art pixel (0: use the UVs, first frames)
uniform float quad_art = 64.0;               // the quad's size in art pixels
uniform vec2 screen_px = vec2(1920.0, 1080.0);
uniform float cov_lo = 0.10;                 // coverage under this: nothing drawn
uniform float cov_hi = 0.60;                 // coverage over this: opaque
uniform float hdr_max = 64.0;                // (a stray sample can't flood the bloom)

void vertex() {
	vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float l = max(length(v), 1e-4);
	v *= max(l - pull, 0.05) / l;
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
}

void fragment() {
	ivec2 ts = textureSize(tex, 0);
	int k = max(ss, 1);
	ivec2 art_sz = ts / k;
	ivec2 ip = ivec2(floor(UV * vec2(art_sz)));
	if (n_px > 0.5) {
		vec2 f = FRAGCOORD.xy * screen_px / VIEWPORT_SIZE;
		ip = ivec2(floor((f - origin_px) / n_px)) - (ivec2(int(round(quad_art))) - art_sz) / 2;
	}
	if (any(lessThan(ip, ivec2(0))) || any(greaterThanEqual(ip, art_sz))) {
		discard;
	}
	vec3 acc = vec3(0.0);
	float a = 0.0;
	for (int j = 0; j < k; j++) {
		for (int i = 0; i < k; i++) {
			vec4 s = texelFetch(tex, ip * k + ivec2(i, j), 0);
			float sa = clamp(s.a, 0.0, 1.0);
			acc += min(s.rgb, vec3(hdr_max)) * sa;
			a += sa;
		}
	}
	float cov = a / float(k * k);
	if (cov < cov_lo) {
		discard;
	}
	ALBEDO = acc / max(a, 1e-4);
	ALPHA = smoothstep(cov_lo, cov_hi, cov);
}
