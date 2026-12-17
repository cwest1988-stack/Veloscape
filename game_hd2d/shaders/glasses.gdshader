shader_type spatial;
render_mode cull_disabled;
// Cycling glasses on the rider (rider.gd _add_glasses; the owner's Meshy "SunGod Velans"-style model,
// assets/models/glasses/meshy_glasses). The texture is a blue-violet mirror lens in a black frame: lens
// texels are the bright or coloured ones, frame texels the dark grey ones. Garage > Glasses tints the
// lens (lens_mode 1: lens_tint x the texture's brightness, mirror-glossy) and Glasses frame the frame.

uniform sampler2D tex : source_color, filter_linear_mipmap;
uniform int lens_mode = 0;              // 0 as modelled, 1 tinted
uniform vec3 lens_tint : source_color = vec3(0.2);
uniform bool frame_custom = false;
uniform vec3 frame_col : source_color = vec3(0.05);
// HD-2D sprite pass (rider.gd set_sprite_ids): the piece code instead of a colour, as the kit's
// PIECE_SHADER writes it: ALBEDO = ((id + 0.5) / 16, (detail + 0.5) / 8, 0.5), lens id 8, frame id 9.
uniform bool sprite_ids = false;
uniform bool sprite_view = false;       // tests: the codes as plain colours (the kit's palette)
// Clive in the crisp pixel pass (rider.gd sprite_plain): plain lens / frame colours (linear) instead of codes
uniform bool sprite_plain = false;
uniform vec3 plain_lens = vec3(0.08, 0.10, 0.70);
uniform vec3 plain_frame = vec3(0.004);
uniform bool plain_all = true;          // the whole pair in the lens colour: one clear band from temple to nose
// The CLEAN pair (owner, 4 Dec 2026: 'now sun glasses', after the helmet 'as sharp and clean as possible'). In the
// crisp pass the pair was one lumpy blue band, arm and all, in three blotchy tones with a dark rim eating the lens.
// Now: lens and frame are told apart for certain (the texture read unblurred - its lens islands are vivid, its
// frame dark grey; at the sprite's size the mipmaps mixed the two - and everything behind the lens is arm);
// the frame, its thick temple piece and the arm are the frame colour in one flat dark tone; the lens is ONE flat
// tone with a glint drawn as a whole-pixel diagonal stroke, counted in art pixels from the lens's middle on the
// picture (as the helmet's vents are: rider.gd PIECE_SHADER). Marked for the crisp pass with roughness 0.58 and
// the tone it is to take in the normal's x (cel_cyclist_post.gdshader gls): no lines inside the pair or round it.
uniform bool plain_clean = true;
uniform vec3 gl_lo = vec3(-1.455, 0.0, -3.1);     // the model's own bounds (rider.gd _add_glasses); its lens front is max z
uniform vec3 gl_hi = vec3(1.455, 1.04, 0.0);
uniform float glint_w = 0.16;           // the glint's width, as a share of the lens's height (at least one art pixel)
uniform float glint_at = 0.0;           // where it crosses the lens: art-pixel rows above (+) the lens's middle, as a share of its height
uniform float tone_lens = -9.0;         // the lens's tone and the glint's, -2 (darkest) .. 2 (lightest) of the lens colour's five.
uniform float tone_glint = 2.0;         // -9 = by the colour: a deep lens (one step down; gold and clear, the light ones, as they
                                        // are) and the brightest glint. Mid tone + one step up read pastel and soft.
uniform bool nose_piece = false;        // the nose pads: from the side they showed behind the lens as a lump on its back edge
varying vec3 v_m;

void vertex() {
	v_m = VERTEX;
}

void fragment() {
	vec2 px_dx = dFdx(VERTEX.xy);          // (only for which way view x / y run on the picture)
	vec2 px_dy = dFdy(VERTEX.xy);
	vec3 c = texture(tex, UV).rgb;
	float l = dot(c, vec3(0.3, 0.59, 0.11));
	float sat = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
	bool lens = sat > 0.16 || l > 0.32;
	if (sprite_ids) {
		// (only the animated cyclist's sprite pass sets sprite_ids, and it reads the glasses' codes: lens 8,
		// frame 9; Gemini's 30 Nov discard here took the glasses out of that sprite, so it is gone again)
		float id = lens ? 8.0 : 9.0;
		c = vec3((id + 0.5) / 16.0, 0.5 / 8.0, 0.5);
		if (sprite_view) {
			c = lens ? vec3(0.5, 0.2, 0.9) : vec3(1.0, 0.5, 0.0);
		}
		if (sprite_plain) {
			// (the mirror lens's dark reflections are lens too: from the side the lens was a small patch in a black mass)
			c = (lens || sat > 0.07 || l > 0.10 || plain_all) ? plain_lens : plain_frame;
		}
		ROUGHNESS = 0.6;
		if (sprite_plain && plain_clean) {
			float hw = max((gl_hi.x - gl_lo.x) * 0.5, 1e-4);
			float cx = (gl_lo.x + gl_hi.x) * 0.5;
			vec3 t0 = textureLod(tex, UV, 0.0).rgb;
			float sat0 = max(t0.r, max(t0.g, t0.b)) - min(t0.r, min(t0.g, t0.b));
			bool is_lens = (sat0 > 0.16 || dot(t0, vec3(0.3, 0.59, 0.11)) > 0.32)
				&& (gl_hi.z - v_m.z) < 0.56 * hw;        // (behind the lens it is all arm, whatever the texture says; side-on
			                                          // the shield reaches 0.53 half widths back - at 0.38 its back was frame)
			if (!is_lens && (gl_hi.z - v_m.z) < 0.56 * hw && v_m.y < gl_lo.y + 0.24 * hw) {
				is_lens = true;      // the dark rim along the lens's bottom edge: lens (side-on it was a lump on the lens's back edge)
			}
			float tone = tone_lens > -5.0 ? tone_lens : (dot(plain_lens, vec3(0.3, 0.59, 0.11)) > 0.3 ? 0.0 : -1.0);   // (plain_lens is linear: gold 0.39, clear 0.56, the rest under 0.17)
			if (!is_lens && !nose_piece && abs(v_m.x - cx) < 0.30 * hw && v_m.y < gl_lo.y + 0.47 * hw) {
				discard;
			}
			if (is_lens) {
				c = plain_lens;
				// the glint: art pixels from the middle of the lens on the camera's side (hg: right, up), a stroke
				// rising towards the rider's front. All from numbers every fragment shares (see the helmet's vents).
				float ppm = abs(PROJECTION_MATRIX[0][0]) * VIEWPORT_SIZE.x * 0.25 * length(MODEL_MATRIX[0].xyz);
				vec3 vm = transpose(mat3(MODEL_MATRIX)) * (mat3(INV_VIEW_MATRIX) * VIEW);
				float side = abs(vm.x) > abs(vm.z) ? sign(vm.x) : 0.0;
				vec3 am = vec3(cx + side * 0.90 * hw, gl_lo.y + 0.36 * hw, gl_hi.z - 0.26 * hw);
				vec4 ap = PROJECTION_MATRIX * (VIEW_MATRIX * (MODEL_MATRIX * vec4(am, 1.0)));
				vec2 ac = ap.xy / ap.w * 0.5 + 0.5;
				vec2 sg = vec2(px_dx.x < 0.0 ? -1.0 : 1.0, px_dy.y < 0.0 ? -1.0 : 1.0);
				if (PROJECTION_MATRIX[0][0] * sg.x < 0.0) { ac.x = 1.0 - ac.x; }
				if (PROJECTION_MATRIX[1][1] * sg.y < 0.0) { ac.y = 1.0 - ac.y; }
				vec2 hg = (floor(FRAGCOORD.xy * 0.5) + floor(0.5 - ac * VIEWPORT_SIZE * 0.5) + 0.5) * sg;
				float fx = (mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * vec3(0.0, 0.0, 1.0))).x < 0.0 ? -1.0 : 1.0;
				float lens_h = 0.62 * hw * ppm;                    // the lens's height side-on, art pixels
				float e = hg.y - hg.x * fx - round(glint_at * lens_h);   // 0 on the diagonal through the middle, + above it
				if (e > -0.5 && e < max(round(glint_w * lens_h), 1.0) - 0.5) {
					tone = tone_glint;
				}
			} else {
				c = plain_frame;
				tone = dot(plain_frame, vec3(0.3, 0.59, 0.11)) < 0.05 ? -2.0 : 0.0;   // a black frame: the darkest tone
			}
			ROUGHNESS = 0.58;
			NORMAL = normalize(vec3(0.3 * tone, 0.0, 1.0));
		}
	} else if (lens) {
		if (lens_mode == 1) {
			c = lens_tint * (0.45 + 1.1 * l);
		}
		ROUGHNESS = 0.06;
		METALLIC = 0.55;
		SPECULAR = 0.9;
	} else {
		if (frame_custom) {
			c = frame_col * (0.55 + 3.0 * l);
		}
		ROUGHNESS = 0.32;
		SPECULAR = 0.5;
	}
	ALBEDO = c;
}
