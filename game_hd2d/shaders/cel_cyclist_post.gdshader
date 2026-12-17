shader_type spatial;
// Clean 2x-supersampled Cel/Toon 2.5D Post-Shader for HD-2D Cyclist & Bike.
// Preserves real 3D wheels inside fork/stays, full 3D crankset/spider/drivetrain detail,
// plain changeable kit & frame colours, smooth anatomical cel bands, and zero white outline.
render_mode unshaded, depth_test_disabled, depth_draw_never, blend_mix, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D scr_tex : hint_screen_texture, filter_nearest, repeat_disable;
// The normals and raw roughness of the rider's picture (the marks the crisp pass goes by are raw roughness values).
// Forward+ has them as a buffer. The Compatibility renderer (the web build) has no such buffer: there sprite_rider.gd
// draws the rider a second time into a viewport of its own, every material writing its normal (octahedral, in red
// and green) and its roughness (blue) as its colour (sprite_rider.gd NR_TAIL), and this pass is compiled with
// COMPAT_NR to read that picture. nr_fetch gives the same four numbers either way.
#ifdef COMPAT_NR
uniform sampler2D nr_tex : filter_nearest, repeat_disable;
vec4 nr_fetch(ivec2 q) {
	vec3 t = texelFetch(nr_tex, q, 0).rgb;
	vec2 e = t.xy * 2.0 - 1.0;
	vec3 nn = vec3(e, 1.0 - abs(e.x) - abs(e.y));
	float k = max(-nn.z, 0.0);
	nn.x += nn.x >= 0.0 ? -k : k;
	nn.y += nn.y >= 0.0 ? -k : k;
	return vec4(normalize(nn) * 0.5 + 0.5, t.b);
}
#else
uniform sampler2D nr_tex : hint_normal_roughness_texture, filter_nearest, repeat_disable;
vec4 nr_fetch(ivec2 q) {
	return texelFetch(nr_tex, q, 0);
}
#endif
uniform sampler2D dep_tex : hint_depth_texture, filter_nearest, repeat_disable;

uniform int out_mode = 0;
uniform int bands = 5;
uniform ivec2 size_px = ivec2(512);
uniform vec2 zmap = vec2(-23.0, -17.0);
uniform vec3 sun_view = vec3(-0.42, 0.62, 0.66);
uniform vec3 up_view = vec3(0.0, 1.0, 0.0);
uniform vec3 light_col = vec3(1.0);
uniform float night = 0.0;
uniform float sun_vis = 1.0;
uniform vec3 local_col = vec3(0.0);
uniform vec3 local_view = vec3(0.0, 0.0, 1.0);
uniform vec2 contact_px[2];
uniform vec2 wheel_px[2];
uniform vec4 wheel_inv[2];
uniform vec3 kit_lab[16];
uniform vec2 ramp_mod[16];

vec3 srgb_lin(vec3 c) {
	return mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 lin_srgb(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

// The rider's raw colour picture, linear. Forward+ hands it over as linear light. In the Compatibility renderer the
// screen is the viewport's 8-bit picture, which sprite_rider.gd (nr_out_, see NR_HELPER there) makes hold the same
// sRGB-coded colours as Forward+'s viewport; it is decoded here, and this pass's own result goes out through the
// same nr_out_ sum (compat_out, the end of fragment), so the next pass gets what it gets from Forward+.
vec3 scr_fetch(ivec2 q) {
#ifdef COMPAT_NR
	return srgb_lin(texelFetch(scr_tex, q, 0).rgb);
#else
	return texelFetch(scr_tex, q, 0).rgb;
#endif
}

// (Compatibility renderer) what to write as ALBEDO so that the viewport stores linear_to_srgb(lin): the engine first
// turns ALBEDO into linear with the cubic below, so that cubic is solved backwards (sprite_rider.gd nr_out_).
vec3 compat_out(vec3 lin) {
	lin = clamp(lin, vec3(0.0), vec3(1.0));
	vec3 x = lin_srgb(lin);
	for (int i = 0; i < 4; i++) {
		vec3 f = x * (x * (x * 0.305306011 + 0.682171111) + 0.012522878) - lin;
		vec3 df = x * (x * 0.915918033 + 1.364342222) + 0.012522878;
		x = clamp(x - f / df, vec3(0.0), vec3(1.0));
	}
	return x;
}

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

bool valid_px(ivec2 q) {
	return q.x >= 0 && q.y >= 0 && q.x < size_px.x && q.y < size_px.y;
}

// ---------------------------------------------------------------------------------------------------------------
// CRISP (sprite_rider.gd `crisp`, the default rider since 2 Dec 2026; owner's reference: a hand-drawn pixel-art
// cyclist GIF, docs/shots/reference_rider_owner.gif). Everything is decided per ART PIXEL (a 2 x 2 cell of this
// supersampled picture), so the clean-up pass's 2 x 2 average gets four equal values and every art pixel is one
// flat palette colour: no in-between blends. Per art pixel:
// - its representative = the nearest of its four samples (a spoke in front wins over the frame behind);
// - a five-tone ramp built in OKLab from the piece's own colour (the Garage colour is the middle tone of a mid
//   colour, the lit tone of a light one; vivid and very dark kit a little muted, black lifted to a dark slate, as
//   the reference draws them): deep shadow / shadow / mid / light / highlight, shadows cooler, lights warmer;
// - INK LINES like a drawing: dark ink where this art pixel is in front of its neighbour by more than ink_z (every
//   limb, body part and tube in front of another gets its own contour), a crease line where the surface folds
//   sharply (normals > ~60 deg apart, on the darker side), and a seam (the piece's own darkest tone) where two
//   materials meet (jersey / skin, glove / sleeve, sock / shoe), on the darker side; the figure's outer outline is
//   drawn by the clean-up pass (an ink pixel outside the silhouette);
// - small highlight pixels where the light glints (helmet, shoulders, thighs, tubes).
uniform bool crisp = false;
uniform bool widen_thin = false;
uniform float cell_m = 0.008;                    // metres per art pixel (sprite_rider.gd)
uniform vec3 ink_srgb = vec3(0.082, 0.086, 0.102);   // the reference's line colour, rgb(21, 22, 26)
uniform float key_side = -0.25;                  // the key light's sideways lean (view x)
uniform bool edge_light = true;
// SHINE (owner, 5 Dec 2026: "is it possible to make the cyclist a little more 'shiney' he seems really flat in this
// world"): the crisp pass lights him mostly from above whatever the sun does, so from the chase camera his back was
// nearly all one middle tone. Two touches tie him to the world's sun, both whole tones of his own ramp (no blends):
// a GLINT where the real sun would gleam off him (the half-way direction between sun and camera, on the smoothed
// normal: strongest on the helmet's shell and dark lycra, softer on the jersey, faint on skin), and a RIM of light
// one art pixel wide along his outline on the sun's side. shine / rim_light scale them (sprite_rider.gd --shine=,
// --rim=; 0 = the look before).
uniform float shine = 1.0;
uniform float rim_light = 1.0;

vec3 lin_oklab(vec3 c) {
	c = max(c, vec3(0.0));
	float l = pow(0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b, 1.0 / 3.0);
	float m = pow(0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b, 1.0 / 3.0);
	float s = pow(0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b, 1.0 / 3.0);
	return vec3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
		1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
		0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s);
}

vec3 oklab_lin(vec3 lab) {
	float l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
	float m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
	float s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
	l = l * l * l;
	m = m * m * m;
	s = s * s * s;
	return max(vec3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
		-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
		-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), vec3(0.0));
}

float dep_at(ivec2 q) {
	return valid_px(q) ? texelFetch(dep_tex, q, 0).r : 0.0;
}

// The art pixel's representative sample: the nearest (reverse Z: largest depth) of its 2 x 2; d = 0 when empty.
ivec2 rep_of(ivec2 c, out float d) {
	ivec2 best = c * 2;
	d = 0.0;
	for (int k = 0; k < 4; k++) {
		ivec2 q = c * 2 + ivec2(k & 1, k >> 1);
		float dq = dep_at(q);
		if (dq > d) {
			d = dq;
			best = q;
		}
	}
	return best;
}

vec3 nrm_at(ivec2 q) {
	return normalize(nr_fetch(q).xyz * 2.0 - 1.0);
}

// THE DRAWN CHAIN (owner, 3 Dec 2026: "make chain look more like a chain, just looks like blobs"): sprite_rider.gd
// _chain_now draws its own chain, one small quad on the first sample of each art pixel it covers; its material marks
// it with a normal facing AWAY from the camera (no seen surface has one) and its roughness says which part of a link
// the pixel is: 0.90 a plate, 0.86 the dark gap at a pin. Drawn in exactly those two tones: no ramp, no lines.
bool chain_at(ivec2 q, out vec3 lab_c) {
	lab_c = vec3(0.0);
	vec4 nr = nr_fetch(q);
	if (nr.z * 2.0 - 1.0 > -0.9) {
		return false;
	}
	if (abs(nr.w - 0.90) < 0.013) {
		lab_c = vec3(0.71, 0.0, 0.004);
		return true;
	}
	if (abs(nr.w - 0.86) < 0.013) {
		lab_c = vec3(0.235, 0.0, -0.008);
		return true;
	}
	return false;
}

vec3 chain_col(vec3 lab_c) {
	vec3 col = clamp(lin_srgb(oklab_lin(lab_c)), vec3(0.0), vec3(1.0));
	col *= mix(0.76, 1.0, clamp(sun_vis, 0.0, 1.0)) * mix(1.0, 0.56, clamp(night, 0.0, 1.0))
		* mix(vec3(0.90, 0.94, 1.04), light_col, clamp(sun_vis, 0.0, 1.0));
	return srgb_lin(clamp(col, vec3(0.0), vec3(1.0)));
}

void crisp_pass(ivec2 p, out vec3 alb, out float alpha) {
	alb = vec3(0.0);
	alpha = 0.0;
	vec3 spoke = srgb_lin(mix(ink_srgb, vec3(0.50, 0.51, 0.55), 0.38));
	if (dep_at(p) <= 1e-6) {
		// A pin-hole right through the clean helmet (two of the real shell's vent holes in line: open air a pixel or
		// two wide, which the clean-up pass outlined as a dark speck on the dome): an empty sample with the helmet
		// within 4 art pixels of it to the left, right, above and below is drawn as the helmet beside it. So is a
		// nick in the dome's top line (the real shell's groove along its crown, from behind): the helmet within 2
		// art pixels to the left, right and below.
		const ivec2 D4[4] = ivec2[4](ivec2(-1, 0), ivec2(1, 0), ivec2(0, 1), ivec2(0, -1));   // left, right, below, above
		ivec2 c0 = p / 2;
		ivec2 fill = ivec2(-1);
		bool closed = true;
		{
			float d0;
			ivec2 r0 = rep_of(c0, d0);
			if (d0 > 1e-6) {
				vec4 n0q = nr_fetch(r0);
				if (abs(n0q.w - 0.93) < 0.012 || (n0q.z * 2.0 - 1.0 < -0.9 && abs(n0q.w - 0.82) < 0.013)) {
					fill = r0;                           // (the rest of this art pixel is helmet: as that)
				}
			}
		}
		bool near3 = true;
		bool above = false;
		for (int k = 0; k < 4 && closed; k++) {
			bool hit = false;
			int at = 9;
			for (int s = 1; s <= 4; s++) {
				float dd;
				ivec2 rr = rep_of(c0 + D4[k] * s, dd);
				if (dd <= 1e-6) continue;
				vec4 nq = nr_fetch(rr);
				hit = abs(nq.w - 0.93) < 0.012 || (nq.z * 2.0 - 1.0 < -0.9 && abs(nq.w - 0.82) < 0.013);
				if (hit && fill.x < 0) {
					fill = rr;
				}
				at = s;
				break;
			}
			if (k < 3) {
				closed = hit;                            // (left, right and below are needed either way)
				near3 = near3 && at <= 2;
			} else {
				above = hit;
			}
		}
		if (closed && (above || near3) && fill.x >= 0) {
			p = fill;
		}
	}
	if (dep_at(p) <= 1e-6) {
		// (the clean-up pass draws the outline per art pixel) - but a thin line beside this empty sample (a spoke,
		// a cable: one sample wide) is widened into it, mid-dark grey, so it stays unbroken at the art pixel size
		// (one side only, the sample to the left or above: the line becomes 2 samples = 1 art pixel wide)
		// (off since the pixel-art wheels, 2 Dec 2026: a widened spoke straddling two art pixels drew 2 px wide; the
		// clean-up pass keeps a one-sample line as one unbroken art pixel anyway)
		const ivec2 N2[2] = ivec2[2](ivec2(-1, 0), ivec2(0, -1));
		for (int k = 0; k < 2 && widen_thin; k++) {
			ivec2 q = p + N2[k];
			if (dep_at(q) <= 1e-6) continue;
			bool thin_x = dep_at(q + ivec2(-1, 0)) <= 1e-6 && dep_at(q + ivec2(1, 0)) <= 1e-6;
			bool thin_y = dep_at(q + ivec2(0, -1)) <= 1e-6 && dep_at(q + ivec2(0, 1)) <= 1e-6;
			if (thin_x || thin_y) {
				alb = spoke;
				alpha = 1.0;
				return;
			}
		}
		return;
	}
	{
		bool thin_x = dep_at(p + ivec2(-1, 0)) <= 1e-6 && dep_at(p + ivec2(1, 0)) <= 1e-6;
		bool thin_y = dep_at(p + ivec2(0, -1)) <= 1e-6 && dep_at(p + ivec2(0, 1)) <= 1e-6;
		// (the drawn chain over open air: a lone sample too, in its own tone)
		vec3 ch_lab;
		if (chain_at(p, ch_lab)) {
			alb = chain_col(ch_lab);
			alpha = 1.0;
			return;
		}
		if (thin_x || thin_y) {
			alb = spoke;
			alpha = 1.0;
			return;
		}
	}
	ivec2 c = p / 2;
	float dr;
	ivec2 r = rep_of(c, dr);
	{
		// the clean helmet's vents (rider.gd PIECE_SHADER: a normal facing away, as the drawn chain's mark, with
		// roughness 0.82): an art pixel is a vent when at least two of its four samples are - one flat dark tone -
		// and otherwise none of it is (its tone then comes from a sample of the shell)
		int nv = 0;
		ivec2 alt = r;
		float alt_d = 0.0;
		for (int k = 0; k < 4; k++) {
			ivec2 q = c * 2 + ivec2(k & 1, k >> 1);
			float dq = dep_at(q);
			if (dq <= 1e-6) continue;
			vec4 nq4 = nr_fetch(q);
			if (nq4.z * 2.0 - 1.0 < -0.9 && abs(nq4.w - 0.82) < 0.013) {
				nv++;
			} else if (dq > alt_d) {
				alt = q;
				alt_d = dq;
			}
		}
		if (nv >= 2 || (nv > 0 && alt_d <= 1e-6)) {
			alb = chain_col(vec3(0.27, 0.0, -0.015));
			alpha = 1.0;
			return;
		}
		if (nv > 0) {
			r = alt;
			dr = alt_d;
		}
	}
	float zr = mix(zmap.x, zmap.y, dr);
	float ink_z = max(0.03, 3.0 * cell_m);
	vec3 base_l = scr_fetch(r);
	vec3 lab = lin_oklab(base_l);
	vec4 nr0 = nr_fetch(r);
	vec3 n0 = normalize(nr0.xyz * 2.0 - 1.0);
	bool helm = abs(nr0.w - 0.93) < 0.012;
	bool gls = abs(nr0.w - 0.58) < 0.008;          // the clean glasses (glasses.gdshader plain_clean)
	float ro = nr0.w > 0.5 ? (1.0 - nr0.w) : nr0.w;
	float rough = clamp(ro / (127.0 / 255.0), 0.05, 1.0);
	{
		// (the drawn chain in front of this art pixel: the whole pixel is the link's tone)
		vec3 ch_lab;
		if (chain_at(r, ch_lab)) {
			alb = chain_col(ch_lab);
			alpha = 1.0;
			return;
		}
	}
	// the normal smoothed over the same surface round the art pixel (3 x 3 art pixels, same depth and colour):
	// clean tone clusters instead of per-facet speckle, yet an arm 6 art pixels thick still turns from lit to shade
	vec3 n_sum = n0 * 2.0;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			if (dx == 0 && dy == 0) continue;
			ivec2 q = r + ivec2(dx, dy) * 2;
			float qd = dep_at(q);
			if (qd <= 1e-6) continue;
			if (abs(mix(zmap.x, zmap.y, qd) - zr) > ink_z * 0.6) continue;
			if (distance(lin_oklab(scr_fetch(q)), lab) > 0.06) continue;
			vec3 nq = nrm_at(q);
			if (nq.z < -0.9) continue;           // (the drawn chain's mark, not a surface)
			n_sum += nq;
		}
	}
	// and EXAGGERATED, as a pixel artist rounds the forms: seen side-on nearly every visible normal faces the camera
	// (a limb's top or underside is only its outer pixel), so the screen-plane part is scaled up: limbs, torso and
	// tubes turn from lit to shade across their whole width
	// (skin - marked by its roughness 0.97, rider.gd PIECE_SHADER sprite_plain - is modelled more softly: a face tilted
	// down a little was all deep shadow)
	bool skin = rough > 0.95 || rough < 0.08;      // (0.97, or 0.06 if the engine hands the roughness over already decoded)
	vec3 n = normalize(n_sum);
	n = normalize(vec3(n.xy * (skin ? 1.25 : 2.3), max(n.z, 0.0)));
	// the reference's modelling: lit mostly from ABOVE (a little from the sun's side), so a limb or the torso seen
	// side-on is lit along its top, middle tone across its face, shadow along its underside (the chunky look's
	// frontal key lit every surface facing the camera alike: one flat tone)
	// (key_side: from the rider's front in the side view - 3 Dec 2026, the face was all shadow lit from behind)
	vec3 s_dir = normalize(normalize(sun_view) * 0.35 + up_view * 0.9 + vec3(key_side, 0.0, 0.12));
	vec3 sky_dir = normalize(up_view + vec3(0.0, 0.35, 0.55));
	vec3 key_dir = normalize(mix(sky_dir, s_dir, clamp(sun_vis, 0.15, 1.0)));
	// (skin is lit more from the viewer's side: a cheek leaning a little down still takes its middle tone)
	float ndl = dot(n, skin ? normalize(key_dir + vec3(0.0, 0.0, 0.6)) : key_dir) * 0.5 + 0.5;
	ndl = clamp(ndl * 0.85 + (dot(n, normalize(up_view + vec3(0.0, 0.0, 0.25))) * 0.5 + 0.5) * 0.15, 0.0, 1.0);
	if (skin) {
		ndl = mix(ndl, 0.60, 0.38);          // (its tones kept nearer the middle: three soft tones, as the reference's skin)
	}
	// the lines
	const ivec2 DIRS[4] = ivec2[4](ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1));
	bool ink = false;
	bool crease = false;
	bool seam = false;
	bool top_edge = false;                   // nothing, or something well behind, above this art pixel
	bool rim_e = false;                      // an edge of the figure (or of a part in front) facing the sun
	vec3 sv = normalize(sun_view);
	vec2 sun2 = vec2(sv.x, -sv.y);           // (the sun's way across the picture: y down)
	bool rim_ok = rim_light > 0.0 && length(sun2) > 0.3 && sun_vis > 0.35;
	sun2 = normalize(sun2 + vec2(1e-5));
	float l0 = dot(n0, key_dir);
	for (int k = 0; k < 4; k++) {
		float dn;
		ivec2 rn = rep_of(c + DIRS[k], dn);
		if (dn <= 1e-6) {
			top_edge = top_edge || k == 2;
			rim_e = rim_e || (rim_ok && dot(vec2(DIRS[k]), sun2) > 0.35);
			continue;
		}
		float zn = mix(zmap.x, zmap.y, dn);
		if (k == 2 && zr - zn > 0.008) {
			top_edge = true;
		}
		vec4 nrn = nr_fetch(rn);
		if (helm) {
			// the clean helmet (rider.gd PIECE_SHADER marks its dome with roughness 0.93 and its vents as the drawn
			// chain's dark tone): one smooth shell - no line inside it, whatever the real shell's holes and ribs do
			if (abs(nrn.w - 0.93) < 0.012 || nrn.z * 2.0 - 1.0 < -0.9) continue;
		}
		// the clean glasses (glasses.gdshader marks the pair with roughness 0.58, and the tone each pixel takes in its
		// normal's x): no line inside the pair, and no crease or seam between it and the face either - the lens is
		// only a few art pixels across and keeps its colour right to its edge (a dark rim left a speck of colour)
		bool glsn = abs(nrn.w - 0.58) < 0.008;
		if (gls && glsn) continue;
		if (zr - zn > ink_z) {
			rim_e = rim_e || (rim_ok && dot(vec2(DIRS[k]), sun2) > 0.35);
			ink = true;                          // this art pixel is in front of its neighbour: a contour
			continue;
		}
		if (zn - zr > ink_z) continue;           // the neighbour is in front: its contour, not ours
		if (gls || glsn) continue;
		// creases and seams only where they draw: not on a small, far figure (they turned it to dark mush), and
		// not between two dark pieces (cassette, chain, tyre and black frame: speckle, not lines)
		vec3 labn = lin_oklab(scr_fetch(rn));
		if (cell_m > 0.02 || max(lab.x, labn.x) < 0.33) continue;
		bool tie_side = (k == 1 || k == 3);
		vec3 nn = nrm_at(rn);
		if (dot(n0, nn) < 0.45) {
			float ln = dot(nn, key_dir);
			if (l0 < ln - 0.03 || (abs(l0 - ln) <= 0.03 && tie_side)) {
				crease = true;
			}
		}
		vec3 dl = (lab - labn) * vec3(1.0, 1.4, 1.4);
		if (length(dl) > 0.13 && (lab.x < labn.x - 0.01 || (abs(lab.x - labn.x) <= 0.01 && tie_side))) {
			seam = true;
		}
	}
	// the ramp
	// vivid and dark colours a little muted, as the reference's are (its red C 0.15, navy 0.04, skin 0.07 against
	// the kit's 0.20 / 0.09 / 0.07): skin and soft colours keep theirs
	float C0 = length(lab.yz);
	vec2 ab = lab.yz * mix(1.0, 0.72, smoothstep(0.075, 0.14, C0)) * mix(1.0, 0.72, 1.0 - smoothstep(0.20, 0.45, lab.x));
	float C = length(ab);
	float neutral = 1.0 - smoothstep(0.02, 0.06, C);
	// very dark pieces (black tyres, a black frame, navy) are drawn as dark greys / slates that still show their
	// form, as a pixel artist draws black: the middle tone is lifted over half way to L 0.42 (navy 0.24 -> 0.34,
	// black 0.10 -> 0.28: the reference's navy sits at 0.34, its tyres at 0.26-0.32), with no more colour than it had
	float L = lab.x < 0.42 ? mix(lab.x, 0.42, 0.55) : lab.x;
	ab *= lab.x / max(L, 1e-3);
	float sh = clamp(0.26 * L + 0.035, 0.07, 0.24);
	// (a dark piece's lit tone stays a dark colour: from the chase camera a rider's back faces the light, and a full
	// step up turned a navy jersey pale slate; the reference's navy is lit 0.40, glints 0.53)
	float li = clamp(0.30 * (1.0 - L), 0.035, 0.20) * mix(1.0, 0.85, neutral * (1.0 - smoothstep(0.2, 0.45, L)))
		* mix(0.55, 1.0, smoothstep(0.30, 0.60, L));
	// light pieces (skin, white socks, a white helmet): their own colour is the LIT tone and the middle tone sits
	// below it (the reference's skin: lit 0.82, middle 0.70, shadows 0.47-0.60); mid colours keep theirs as the
	// middle tone (its red: middle 0.52 = the kit red)
	// (a vivid mid colour's lit tone stays that colour: red's went salmon - the reference's red runs L 0.39-0.65,
	// median 0.52)
	li *= mix(1.0, 0.55, smoothstep(0.07, 0.13, C) * (1.0 - smoothstep(0.60, 0.75, L)));
	float kl = smoothstep(0.55, 0.80, L);
	float mid = L - kl * 0.55 * sh;
	li = mix(li, 0.55 * sh, kl);
	// (the darkest fill stays above the ink, L 0.17-0.20, so lines read as lines)
	vec3 t0 = vec3(max(mid - 1.15 * sh, 0.175), ab * 1.12 + vec2(-0.004, -0.022));
	vec3 t1 = vec3(max(mid - mix(0.55, 0.6, kl) * sh, 0.215), ab * 1.10 + vec2(-0.003, -0.013));
	vec3 t2 = vec3(mid, ab);
	vec3 t3 = vec3(min(mid + li, 0.965), ab * 0.96 + vec2(0.002, 0.008));
	vec3 t4 = vec3(min(t3.x + max(0.35 * (0.98 - t3.x), 0.06), 0.985), ab * 0.55 + vec2(0.002, 0.010));
	// (no dither on the band edges any more, 3 Dec 2026: a 2 x 2 ordered dither per art pixel was meant as a pixel-art
	// touch, but a FLAT face - chainring, tyre wall, rotor - whose light fell on a band edge got it over the whole face,
	// a dot grid like a fly screen, and skin, whose tones lie close together, got checkerboard patches on knees and
	// calves. Clean tone clusters instead, as the owner's reference sprites have.)
	float qv = ndl;
	int ti = 0;
	if (qv > 0.32 || skin) ti = 1;
	if (qv > (skin ? 0.47 : 0.52)) ti = 2;
	// (a dark piece - navy, black - takes its lit tone only where it faces the light squarely: over half a navy
	// back in the lit tone read pale slate; the reference's navy stays deep with small lights)
	// (a neutral dark - a black frame, tyres - does take a sheen along its top, as the reference's tubes do)
	float t3_at = mix(mix(0.87, 0.80, neutral), 0.76, smoothstep(0.28, 0.50, L));
	if (qv > (skin ? 0.69 : t3_at) && sun_vis > 0.25) ti = 3;
	// a highlight where the light glints (any material, matt fabric needs a sharper glint): on the smoothed
	// normal, so it comes as a small clean cluster, not speckle
	vec3 h_dir = normalize(key_dir + vec3(0.0, 0.0, 1.0));
	float spec = pow(max(dot(n, h_dir), 0.0), mix(24.0, 48.0, rough));
	// (only inside a surface - all four samples of the art pixel on it - so glints are small clean spots, never
	// speckle along edges, spokes and cogs)
	bool inside = true;
	for (int k = 0; k < 4; k++) {
		float dq = dep_at(c * 2 + ivec2(k & 1, k >> 1));
		inside = inside && dq > 1e-6 && abs(mix(zmap.x, zmap.y, dq) - zr) < ink_z * 0.5;
	}
	if (inside && qv > 0.78 && spec > mix(0.58, 0.78, rough) && sun_vis > 0.35) ti = 4;
	// a dark, colourless part (frame tube, crank arm, saddle, tyre, bars) catches the light along its top edge, as a
	// pixel artist draws black parts: the crank arm shows on the chainring, a tube on the tube behind it
	if (top_edge && edge_light && lab.x < 0.40 && neutral > 0.5 && cell_m <= 0.012 && sun_vis > 0.25) ti = 3;
	// SHINE (see the uniforms), on the rider only (the kit's pieces - rider.gd PIECE_SHADER writes roughness 0.6 for
	// them in the crisp pass - skin and the clean helmet; the bike's thin parts turned to speckle). Where this pass's own
	// light peaks on each rounded form (the half-way direction above: from the chase camera the upper back, each side of
	// the shorts, the calves, the helmet) or the real sun would gleam (with the sun ahead of him, his edges on its side):
	// a SHEEN tone between the lit tone and the highlight (a vivid kit colour's lit tone is nearly its middle tone, so a
	// step up to it showed nothing), and the highlight itself at its heart (inside a surface). By material: the helmet's
	// shell and dark lycra glossiest, the rest of the kit less, skin only its lit tone.
	vec3 o = ti == 0 ? t0 : (ti == 1 ? t1 : (ti == 2 ? t2 : (ti == 3 ? t3 : t4)));
	bool kitp = abs(nr0.w - 0.6) < 0.012 || skin || helm;
	if (shine > 0.0 && sun_vis > 0.35 && kitp && ti >= 2) {
		vec3 h_sun = normalize(sv + vec3(0.0, 0.0, 1.0));
		bool dark = lab.x < 0.40 && neutral > 0.5;
		// (cosines to the half-way direction: the sheen above the first, the highlight above the second)
		vec2 g_at = helm ? vec2(0.85, 0.912) : (skin ? vec2(0.935, 2.0) : (dark ? vec2(0.87, 0.94) : vec2(0.895, 0.955)));
		float g = max(dot(n, h_dir), dot(n, h_sun) - 0.02) + (shine - 1.0) * 0.04;
		// (the sheen keeps the piece's colour, a touch warmer - a red jersey's went pink - and the highlight at its heart
		// is the ramp's own; the helmet's is near white, as a glossy shell's)
		vec3 t_sh = vec3(mix(t3.x, t4.x, 0.5), t3.yz * 0.95 + vec2(0.004, 0.010));
		vec3 t_gl = helm ? vec3(0.975, 0.0, 0.004) : t4;
		if (inside && g > g_at.y) {
			o = t_gl;
		} else if (g > g_at.x) {
			o = skin ? t3 : (ti == 4 ? t4 : t_sh);
		}
	}
	// the RIM: one art pixel along the sun's side of the rider's outline, at least the lit tone
	if (rim_e && kitp && ti < 3) {
		o = t3;
	}
	if (gls) {
		// the clean glasses: the tone the pair asked for (-2 .. 2 as its normal's x: frame, lens, glint), not the light's
		o = n0.x > 0.40 ? t4 : (n0.x > 0.15 ? t3 : (n0.x < -0.40 ? t0 : (n0.x < -0.15 ? t1 : t2)));
	}
	vec3 col = clamp(lin_srgb(oklab_lin(o)), vec3(0.0), vec3(1.0));
	// tree / building shade and night street lamps (as the chunky look)
	float shade_mul = mix(0.76, 1.0, clamp(sun_vis, 0.0, 1.0)) * mix(1.0, 0.56, clamp(night, 0.0, 1.0));
	vec3 shade_cool = mix(vec3(0.90, 0.94, 1.04), light_col, clamp(sun_vis, 0.0, 1.0));
	col *= shade_mul * shade_cool;
	if (dot(local_col, local_col) > 1e-5) {
		float l_ndl = max(dot(n, normalize(local_view)), 0.0);
		col += lin_srgb(oklab_lin(t2)) * lin_srgb(local_col) * (0.45 * step(0.35, l_ndl));
	}
	if (ink || crease) {
		// inner lines a touch lighter than the outer outline (the clean-up pass draws that in ink_srgb), tinted by
		// the piece, as the reference's lines between parts are dark maroon / dark navy / dark brown
		vec3 inkl = lin_oklab(srgb_lin(ink_srgb));
		inkl.x = max(inkl.x, 0.20);
		inkl.yz += ab * 0.28;
		if (!ink) {
			inkl.x = mix(inkl.x, t0.x, 0.35);
		}
		col = lin_srgb(oklab_lin(inkl));
	} else if (seam) {
		col = lin_srgb(oklab_lin(vec3(max(t0.x - 0.07, 0.13), t0.yz)));
	}
	alb = srgb_lin(clamp(col, vec3(0.0), vec3(1.0)));
	alpha = 1.0;
}

void fragment() {
	ivec2 p = ivec2(FRAGCOORD.xy);
	float d = valid_px(p) ? texelFetch(dep_tex, p, 0).r : 0.0;
	if (crisp) {
		vec3 alb_c;
		float a_c;
		crisp_pass(p, alb_c, a_c);
		ALBEDO = alb_c;
		ALPHA = a_c;
	} else if (d <= 1e-6) {
		// True pixel-art 1 px outer silhouette outline (4-neighbour check, dark ink tinted by neighbour)
		bool hit = false;
		vec3 nb_col = vec3(0.0);
		float nb_w = 0.0;
		const ivec2 OFFS[4] = ivec2[4](ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1));
		for (int k = 0; k < 4; k++) {
			ivec2 q = p + OFFS[k];
			if (!valid_px(q)) continue;
			if (texelFetch(dep_tex, q, 0).r > 1e-6) {
				hit = true;
				nb_col += clamp(lin_srgb(scr_fetch(q)), vec3(0.0), vec3(1.0));
				nb_w += 1.0;
			}
		}
		if (hit) {
			vec3 avg_nb = nb_col / max(nb_w, 1.0);
			vec3 ink = mix(vec3(0.075, 0.082, 0.115), avg_nb * 0.24, 0.35);
			ALBEDO = srgb_lin(ink);
			ALPHA = 1.0;
		} else {
			ALBEDO = vec3(0.0);
			ALPHA = 0.0;
		}
	} else {
		float z = mix(zmap.x, zmap.y, d);
		vec3 base_lin = scr_fetch(p);
		vec3 base = clamp(lin_srgb(base_lin), vec3(0.0), vec3(1.0));

		vec4 nr0 = nr_fetch(p);
		vec3 n0 = normalize(nr0.xyz * 2.0 - 1.0);
		float ro = nr0.w > 0.5 ? (1.0 - nr0.w) : nr0.w;
		float rough = clamp(ro / (127.0 / 255.0), 0.05, 1.0);

		// Average normals over nearby same-surface pixels for clean, stable pixel-art clusters
		vec3 n_sum = n0 * 1.5;
		bool crease = false;
		for (int dy = -1; dy <= 1; dy++) {
			for (int dx = -1; dx <= 1; dx++) {
				if (dx == 0 && dy == 0) continue;
				ivec2 q = p + ivec2(dx, dy);
				if (!valid_px(q)) continue;
				float qd = texelFetch(dep_tex, q, 0).r;
				if (qd <= 1e-6) continue;
				float qz = mix(zmap.x, zmap.y, qd);
				if (abs(qz - z) < 0.028) {
					vec3 qb = lin_srgb(scr_fetch(q));
					if (distance(qb, base) < 0.20) {
						vec3 qn = normalize(nr_fetch(q).xyz * 2.0 - 1.0);
						n_sum += qn;
					}
				} else if ((dx == 0 || dy == 0) && (z - qz) > 0.042) {
					crease = true;
				}
			}
		}
		vec3 n = normalize(n_sum);

		// Crisp pixel-art key light
		vec3 s_dir = normalize(sun_view + vec3(-0.16, 0.30, 0.48));
		vec3 sky_dir = normalize(up_view + vec3(0.0, 0.35, 0.55));
		vec3 key_dir = normalize(mix(sky_dir, s_dir, clamp(sun_vis, 0.15, 1.0)));

		float ndl = dot(n, key_dir) * 0.5 + 0.5;
		ndl = clamp(ndl * 0.88 + (dot(n, normalize(up_view + vec3(0.0, 0.0, 0.25))) * 0.5 + 0.5) * 0.14, 0.0, 1.0);

		// Subtle 2x2 ordered Bayer dither on band boundaries + HARD step() quantization (true sprite shading!)
		float bayer = (float(((p.x & 1) ^ (p.y & 1)) * 2 + (p.y & 1)) - 1.5) * 0.022;
		float q_ndl = ndl + bayer;
		float b1 = step(0.32, q_ndl);
		float b2 = step(0.54, q_ndl);
		float b3 = step(0.78, q_ndl) * step(0.25, sun_vis);

		float vmax = max(base.r, max(base.g, base.b));
		vec3 col;
		if (vmax < 0.19) {
			vec3 tint = base + vec3(0.04, 0.045, 0.062);
			vec3 c0 = clamp(tint * 0.85 + vec3(0.045, 0.050, 0.070), vec3(0.0), vec3(0.14));
			vec3 c1 = clamp(tint * 1.15 + vec3(0.085, 0.095, 0.128), vec3(0.0), vec3(0.24));
			vec3 c2 = clamp(tint * 1.45 + vec3(0.135, 0.150, 0.195), vec3(0.0), vec3(0.34));
			vec3 c3 = clamp(tint * 1.75 + vec3(0.205, 0.225, 0.285), vec3(0.0), vec3(0.46));
			col = mix(c0, c1, b1);
			col = mix(col, c2, b2);
			col = mix(col, c3, b3);
		} else {
			vec3 c0 = mix(base * vec3(0.52, 0.55, 0.66), vec3(0.36, 0.39, 0.48) * vmax, 0.22);
			vec3 c1 = base * vec3(0.77, 0.79, 0.86);
			vec3 c2 = base;
			vec3 c3 = clamp(mix(base * 1.15 + vec3(0.040, 0.034, 0.020), vec3(0.99, 0.98, 0.94), 0.14), vec3(0.0), vec3(1.0));
			col = mix(c0, c1, b1);
			col = mix(col, c2, b2);
			col = mix(col, c3, b3);
		}

		// Hard pixel-art specular glint on goggle lens, helmet ribs, crankset, rotors & cassette
		if (rough < 0.44) {
			vec3 h_dir = normalize(key_dir + vec3(0.0, 0.08, 1.0));
			float spec = pow(max(dot(n, h_dir), 0.0), mix(36.0, 12.0, rough));
			float spec_px = step(0.58, spec) * step(0.35, sun_vis);
			col = clamp(col + vec3(0.26, 0.27, 0.30) * spec_px, vec3(0.0), vec3(1.0));
		}

		// Tree/building shade & night street-lamp lighting
		float shade_mul = mix(0.76, 1.0, clamp(sun_vis, 0.0, 1.0)) * mix(1.0, 0.56, clamp(night, 0.0, 1.0));
		vec3 shade_cool = mix(vec3(0.90, 0.94, 1.04), light_col, clamp(sun_vis, 0.0, 1.0));
		col *= shade_mul * shade_cool;

		if (dot(local_col, local_col) > 1e-5) {
			float l_ndl = max(dot(n, normalize(local_view)), 0.0);
			col += base * lin_srgb(local_col) * (0.45 * step(0.35, l_ndl));
		}

		// Crisp 1 px interior ink line separating overlapping limbs, helmet, fork & stays
		if (crease) {
			col = mix(vec3(0.075, 0.082, 0.115), col * 0.46, 0.55);
		}

		ALBEDO = srgb_lin(clamp(col, vec3(0.0), vec3(1.0)));
		ALPHA = 1.0;
	}
#ifdef COMPAT_NR
	ALBEDO = compat_out(ALBEDO);
#endif
}
