extends Node3D
## THE DEFAULT SINCE 2 DEC 2026 = the "smooth pixel" look (owner: "i still really dont like the pixel sprite model,
## especially when zoomed out. it looks like an animated model but pixelated ... it needs to fit the 2.5 pixel theme
## better", with a reference picture: a natural, detailed rider with soft painterly shading, small pixels about the
## size of the world's texels, no outline, smooth movement, readable kit). Why the old sprite read as "an animated
## model but pixelated": it WAS one - the 3D model flattened to 3-4 hard light bands, ringed by a dark outline and
## inner ink lines, on a 300-line grid (4 real px per art pixel at 1080p, 6-7 at 4K, the same size however far
## away), redrawn ~12 times a second in 4 deg turn steps with 8 crank frames. Zoomed out (drone, side, chase from
## further back) the world's own texels shrink to 1-2 px and its grid fades, but the rider kept its 4-7 px blocks:
## a 20-40 px tall blob of bands and outline that stood out from everything round it.
## The smooth look (_setup_smooth / _smooth; shaders/rider_smooth.gdshader):
## - the 3D rider and bike (still on layer 12, still the road shadow through the twins) are rendered EVERY frame by
##   the orthographic sprite camera, LIT by the scene's own light: the sun through RiderSun (a copy that lights only
##   layer 12, its strength times the shade probe's sun_vis, so tree shade still darkens the rider; no shadows of
##   its own: a second shadowed directional light would halve the world's shadow map), the world's ambient and sky
##   reflections (copied every frame into the sprite camera's Environment), street and bike lamps as they are;
##   into an HDR SubViewport with a linear tone curve, so the picture is linear scene light;
## - art pixel = the world's texel at the rider's distance on screen, at most real height / ART_LINES_SMOOTH
##   (540: 2 real px at 1080p, 4 at 3840 x 1949), at least 1 real px: as the camera pulls back the rider's pixels
##   shrink with the world's, so a small rider stays a clean small figure;
## - each art pixel is the average of SS_SMOOTH x SS_SMOOTH samples (3 x 3), and its coverage is its opacity: soft
##   gradients with all their tones, edges, spokes and cables that don't crawl, no outline, no light bands;
## - the display writes that light straight into the world's picture: the world's exposure, bloom, AgX, grade and
##   retro tint apply to the rider exactly as to the road round it;
## - cranks, steering, lean, camera turns: continuous (rider.crank_steps 0, no render triggers or steps);
## - the bike's real wheels; the bike lamps' glowing boxes are drawn in the sprite (layer 12).
## Kit: the Garage colours are the rider's own materials (rider.gd _colour_pieces), plus the jersey pattern
## (rider.gd _add_jersey_pattern: plain / hoops / chest band / sash, Settings.jersey_pattern / jersey_color2).
## Flags: --sprite-chunky = the chunky pixel sprite below as it was (bands, outline, stepped frames);
## --sprite-lines=N (art grid, default 540 lines), --sprite-ss=N (samples per art pixel each way, 1-4);
## --sprite-classic = the first sprite; --no-sprite-rider = the plain 3D rider. Not in the smooth look: --sprite-dump,
## --sprite-debug, --bands, --sprite-calib, the side camera's boost (all chunky only).
## ---------------------------------------------------------------------------------------------------------------
## --sprite-chunky: the rider as a pixel sprite (owner, 28 Nov 2026: "OCTOPATH TRAVELLER STYLE 2.5d PIXEL ART";
## build spec B.1 / B.4 / B.5 / B.8).
## The 3D rider and bike stay as they are (pose, pedalling, the shadow on the road) but sit on render layer 12,
## which the main camera doesn't draw. A small SubViewport draws just them, from the main camera's direction,
## with an orthographic camera and DEBUG_DRAW_UNSHADED: the kit writes CODES ("which piece, which detail",
## rider.gd set_sprite_ids), the bike its own colours. A full-viewport quad (shaders/sprite_rider_post.gdshader)
## turns code + normal + depth into the finished pixel art: banded hue-shifted tones lit by the scene's sun,
## a rim light, inner lines, a coloured outline. A quad facing the main camera shows that picture
## (shaders/sprite_rider.gdshader) with every art pixel exactly n x n real screen pixels.
## Sizes (B.1): n = real screen pixels per art pixel = the frame height / 360, rounded (3 at 900p and 1080p,
## 6 at 4K); art pixels per metre follow the camera's distance; the picture is PX x PX art pixels covering SPAN m.
## Renders (B.4): on a crank step (rider.gd draws 8 a turn), a camera turn of 3 deg, a change of position
## (stand, stop, tuck, drops, lean in 4 deg steps, steering in 2 deg), a 2% change of distance, at least every
## 0.25 s and at most every 0.05 s: the rider moves in animation frames like a sprite.
## --sprite-classic (and any renderer but Forward+, e.g. the lite / Android build) keeps the first sprite:
## a lit 84 px render shown with a 1 px dark outline and 9 brightness steps.
## Bike (B.6): the real wheels only cast the road shadow (SHADOWS_ONLY); a still copy of their middle (hub,
## rotor, cassette: every triangle within HUB_REACH of the axle) keeps the detail, and the sprite draws its own
## wheels sized in ART pixels (tyre 2, sidewall 1, rim 1 or the deep rim, 8 spokes 1 wide, a hub dot 3 across),
## coded as piece 13 for pass 1; above STROBE_V the spokes jump 0 / 22.5 deg each sprite frame (the old
## cartoon trick: two frames read as a turning wheel; real spokes at 12 frames a second only shimmer).
## figure_rect(): where the rider and bike are on screen, for main.gd's tilt-shift band (A.8 / B.8).
## Tests: --bands=4|5|6 (tones per ramp), --sprite-dump=<dir> (the first 24 sprite frames at 1 pixel per art
## pixel + an ID sidecar each, for tools/hd2d_check.py --sprite; --sprite-dump-after=<s> of the rider at full
## size first, default 4: past the intro and the push-off), --sprite-debug=normals|bands|raw|rough|pieces,
## --key-gain=N, --real-wheels (the bike's own wheels in the sprite, as part 1 had them), --no-sun-probe (sun_vis
## held at 1), --sun-vis=V (sun_vis forced to V, 0..1: pictures of the shade look anywhere).
## Fix round 2 (review R1):
## - The sprite camera looks along the REAL ray from the main camera to the rider (it copied the main camera's axis,
##   so the chase rider, 13 deg left of and 9 deg below the axis, was drawn from dead behind); the quad showing it
##   stays square to the main camera.
## - The display takes each texel from the screen position (FRAGCOORD), not from the quad's UVs: the quad's corners
##   are pulled along their own view rays by different amounts, which bent the perspective-correct UVs and slipped
##   the art grid by a pixel in a patch at the quad's middle (1080p) and every ~33 rows at 3840 x 1949.
## - Shade and night (the sprite ignored tree shade and street lamps): a shade probe (_probe_*) gives pass 1 sun_vis,
##   and the strongest street lamp / bike lamp at the rider gives it local_col / local_view. The bike lamps' glowing
##   boxes are drawn as pixel art in the display (the quad, drawn nearer, covered the rear lamp).
## - Side camera: the figure is drawn at least FIG_MIN_SIDE art px tall (_boost).

const LAYER := 1 << 11          # render layer 12: the 3D rider and bike, drawn only by the sprite camera
const POST_LAYER := 1 << 16     # layer 17: pass 1's quad, seen only by the sprite camera
const ID_LAYER := 1 << 17       # layer 18: the same pass writing IDs, seen only by the dump's ID camera
const PROBE_LAYER := 1 << 18    # layer 19: the shade probe's depth-reading quad, seen only by the probe camera
const NR_FLAG := 1 << 15        # layer 16: no object is on it. A camera that draws it and NOT layer 1 is the
                                # Compatibility renderer's normal + roughness camera (see NR_TAIL)
const SPAN := 2.6               # metres the picture covers (bike length and rider height fit)
const ART_LINES := 300.0        # true HD-2D / Octopath chunky pixel-art sprite grid (~n=4 at 1080p)
const PX_MIN := 64
const PX_MAX := 720             # (320 until 3 Dec 2026: the finer grid of the detailed look wants up to ~560)
const PX_HYST := 4              # resize only when the wanted size moves by more than this
const DEPTH_TOL := 0.03         # re-render on a 3% change of distance
# deg: steps of the view the picture is drawn from, as the RIDER sees it (see _process). 4 until 5 Dec 2026 (then in
# the world's frame: "crisp sprite-sheet angle steps"); round a roundabout, now in the rider's frame (Demo Loop km
# 7.6, --turn-log): 4 deg drew him up to 4.4 deg off (mean 2.4) in 5 jumps of 4 deg on the way in and out; 1.5 deg,
# mean 0.7 off, steps of 1-3 deg at the sprite's own cadence. A steady turn or a straight draws no steps at all.
const TURN_TOL := 1.5
const MIN_GAP := 0.08           # s between renders (~12 fps sprite cadence)
const MAX_GAP := 0.22           # s between renders, at most
const CRANK_STEPS := 8          # classic 8-frame pixel-art pedalling sprite cycle
const CAM_OUT := 20.0           # the sprite camera stands this far out along the view, near 17 / far 23
# B.8 / criteria 19, 30: the sprite's palette is final, but the quad is drawn into the world's picture, which then
# gets exposure 1.3, the bloom, AgX, contrast / saturation and the retro tint: on screen the black shorts read
# slate, #cc1f1f as #f8391c and the white helmet ece7da as e2d2bb. The display shader runs that chain backwards
# (sprite_rider.gdshader `comp`, numbers set every frame by _scene_chain() from the live Environment and retro
# filter), so the palette comes out on screen as designed, whites through a soft shoulder (WHITE_KNEE /
# WHITE_SLOPE, linear luminance) to sit level with a lit white uPVC frame and under the bloom threshold.
# --sprite-comp=0 shows the old uncompensated picture; --key-gain=N scales the palette.
const KEY_GAIN := 1.0
const WHITE_KNEE := 0.40
const WHITE_SLOPE := 0.45
const GLOW_EST := 0.005         # light the screen-mode bloom adds round the rider (measured on the shorts: 0.005-0.01)
const AGX_CROSS := 0.18         # Godot's allenwp curve: its crossover point (toe below, shoulder above)
const SHADER := preload("res://shaders/sprite_rider.gdshader")
# the smooth look (the default; see the top of this file)
const SMOOTH_SHADER := preload("res://shaders/rider_smooth.gdshader")
const ART_LINES_CRISP := 540.0  # --sprite-crisp: the chunky sprite's look at this grid
const ART_LINES_CLIVE := 975.0  # Clive (owner's reference, 3 Dec 2026: ~145 art px per metre): 2 real px an art px at 4K
const ART_LINES_SMOOTH := 540.0 # art pixel at most real height / this (2 real px at 1080p)
const SS_SMOOTH := 3            # samples per art pixel, each way
const PX_MAX_SMOOTH := 480      # art pixels across the picture at most
const N_HYST := 0.75            # the art pixel changes size only when the world's texel is this far from it (px)
const SHADE_SUN := 0.06         # RiderSun's share of the sun in full shade (sun_vis 0)
const SPRITE_AO := 1.4          # the sprite's own ambient occlusion (--sprite-ao=N, 0 off)
const LAMP_CAP := 1.6           # most light a lamp copy gives the rider (energy units at the chest; the noon sun is 1.35)
const SpriteParts := preload("res://scripts/sprite_parts.gd")
const POST_PATH := "res://shaders/cel_cyclist_post.gdshader"   # 2x supersampled cel/toon 3D pass
const DEBUG_MODES := {"normals": 2, "bands": 3, "raw": 4, "rough": 5, "pieces": 6}
# the first sprite (classic)
const CLASSIC_PX := 84
const CLASSIC_FPS := 12.0
# the kit's own colours (Garage "auto" / "black" / "white" = the pack's: plain light-blue jersey, black bib
# shorts, white helmet, socks and shoes, medium skin; tools/plain_kit.py), gloves charcoal (spec B.3)
const OWN_JERSEY := Color(0.37, 0.69, 0.86)
const OWN_SHORTS := Color(0.085, 0.085, 0.095)
const OWN_WHITE := Color(0.93, 0.93, 0.93)
const OWN_LENS := Color(0.30, 0.34, 0.85)       # the model's blue-violet mirror
const GLOVES := Color(0.16, 0.16, 0.18)
const STRAPS := Color(0.10, 0.11, 0.15)
const HAIR := Color(0.173, 0.129, 0.098)        # id 15: warm dark brown (#2c2119)
const FRAME_PAINT := Color(0.10, 0.10, 0.11)    # id 14 when the bike names no paint
# Shade probe (fix plan sprite 1). The world has no physics shapes, so the "rays" towards the sun are drawn: an
# orthographic camera PROBE_REACH m up the sun's direction looks back at the rider (cull mask = everything the game
# draws except the rider's own layers), and a full-viewport quad writes the depth it found as 16 bits in R / G. Each
# probe point (helmet, chest, back, hip, both hubs) is lit when nothing in its 3 x 3 pixel window (9 cm pixels)
# lies more than PROBE_EPS nearer the sun than the point. Read back with RenderingDevice.texture_get_data_async (no
# stall), PROBE_GAP s apart; the share lit is eased (SUN_EASE, ~0.2 s to settle) into sun_vis for pass 1.
const PROBE_PX := 32
const PROBE_SPAN := 3.0         # m the probe picture covers (the whole rider and bike from any sun direction)
const PROBE_REACH := 60.0       # m towards the sun that count (also within the near LODs' visibility ranges)
const PROBE_GAP := 0.1
const PROBE_EPS := 0.15
const SUN_EASE := 0.07          # s: time constant of sun_vis
const PROBE_SHADER := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, blend_mix, cull_disabled, shadows_disabled, fog_disabled;
// HD-2D shade probe (sprite_rider.gd): the depth the probe camera found, in two bytes: R = 16 + whole 239ths, G = 16
// + the 239ths of the rest. The values are pre-linearised so that the viewport's sRGB encoding stores exactly those
// bytes; bytes under 16 are never used (there the exact sRGB curve and the approximation Godot's tone map may use
// part ways, the straight segment).
uniform sampler2D dep_tex : hint_depth_texture, filter_nearest, repeat_disable;
void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}
float lin(float byte) {
	return pow((byte / 255.0 + 0.055) / 1.055, 2.4);
}
void fragment() {
	float d = clamp(texelFetch(dep_tex, ivec2(FRAGCOORD.xy), 0).r, 0.0, 1.0);
	float v = d * 238.999;
	float hi = floor(v);
	float lo = clamp(floor((v - hi) * 239.0), 0.0, 238.0);
	ALBEDO = vec3(lin(16.0 + hi), lin(16.0 + lo), 0.0);
}
"""
# Local light (night): the strongest street lamp or bike lamp at the rider's chest, as Godot lights it (range
# fall-off, spot cone, distance fade), times the scene's exposure, over LOCAL_REF = the day's sun on screen (sun
# energy at noon 1.35 x the day's exposure 1.3): local_col 1 = as bright on the rider as the day's sun.
const LOCAL_REF := 1.35 * 1.3
const LOCAL_MAX := 3.0
const LIGHTS_EVERY := 2.0       # s between looks for the lamps (furniture rebuilds them with each world)
# The bike lamps (main.gd _place_bike_lamps: glowing boxes on the bars and under the saddle) as pixel art: the
# display paints each box's art pixels (its projected box, rounded) in the lamp's colour through the palette
# compensation, with one hot pixel written LAMP_HOT x brighter (it blooms); seen from its own side only.
const LAMP_HOT := 4.0
# Side camera (criterion 17): side-on the riding figure was 79-80 art px. It is drawn at least FIG_MIN_SIDE art px
# tall (figure_rect, outline not counted), up to BOOST_MAX x the world's size, anchored at the tyres' contacts so
# they still meet the road; the boost moves only in steps of BOOST_STEP (each change is a re-render).
const FIG_MIN_SIDE := 82.0
const BOOST_MAX := 1.08
const BOOST_STEP := 0.01
# the sprite's own wheels (B.6)
const HUB_REACH := 0.115        # m: the real wheel's triangles wholly this close to the axle are kept (still)
const HUB_KEEP := 0.026         # m: the same for the crisp wheels (the hub shell only: rotor and cassette are drawn)
const TURN_STEP := 0.698        # rad (40 deg): the rim decals and rotor arms step this far a sprite frame at speed
const HUB_DISC_X := 0.03        # m: the drawn hub dot sits this far out each side (the hub flanges)
const WHEEL_TOL := 0.05         # rebuild the drawn wheels when the art pixel size changes by 5%
const STROBE_V := 1.0           # m/s: above this the spokes alternate 0 / 22.5 deg a sprite frame
const WHEEL_SEGS := 96
# Pass 1 reads piece 13 as a drawn wheel, its detail code: 0 tyre, 1 sidewall, 2 spokes, 3 hub, 4 rim.
const WHEEL_SHADER := """
shader_type spatial;
render_mode cull_disabled, shadows_disabled;
// HD-2D sprite parts & wheel shader (sprite_rider.gd, sprite_parts.gd): writes piece id (default 13 when
// COLOR.b <= 0.01, else floor(COLOR.b * 16.0)) + detail/part in COLOR.r * 8. Flat parts (COLOR.g > 0.5)
// flip their normal toward the viewer so thin discs, spokes and glasses arms light cleanly from both sides.
varying flat float v_id;
varying flat float v_det;
varying flat float v_flat;
void vertex() {
	v_id = COLOR.b > 0.01 ? floor(COLOR.b * 16.0) : 13.0;
	v_det = floor(COLOR.r * 8.0 + 0.5);
	v_flat = COLOR.g;
}
void fragment() {
	ALBEDO = vec3((v_id + 0.5) / 16.0, (v_det + 0.5) / 8.0, 0.5);
	ROUGHNESS = (v_id == 5.0 || v_id == 8.0) ? 0.2 : 0.6;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	if (v_flat > 0.5 && dot(NORMAL, VIEW) < 0.0) {
		NORMAL = -NORMAL;
	}
}
"""

# Pass 1b, the second clean-up (criterion 26: <= 2 lone pixels). Pass 1 cleans each pixel against its
# neighbours' tones BEFORE their own clean-up, so a pixel it fixed can be left alone again when the neighbour it
# copied is changed too (13-17 lone pixels a frame were left, most where the drivetrain meets the feet and
# cranks). This runs on pass 1's finished colours in a small 2D viewport (vp_clean, drawn the frame after vp: the
# renderer draws a child viewport BEFORE its parent, so as vp's child it showed the render before - measured on the
# dump): a pixel whose colour matches none of its 8 neighbours takes the colour most of its NON-lone
# neighbours share (so the colour it takes stays, and no neighbour that matched it can lose its match: it had
# none). On the figure's edge (a pixel beside empty space: the outline) a neighbour that is also on the edge is
# preferred, so the outline stays closed. Alpha is copied unchanged; colours are copied exactly (8-bit values in,
# the same 8-bit values out). id_mode (the dump's sidecar): the same choice, made on the colours, copies the
# chosen neighbour's IDS, so the sidecar still names each pixel's material.
const CLEAN_SHADER := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D src : filter_nearest;
uniform sampler2D ids : filter_nearest;
uniform bool id_mode = false;
uniform ivec2 size_px = ivec2(256);
uniform vec2 contact_px[2];
uniform bool ink = false;                        // crisp: the outer outline in the reference's ink colour
uniform vec3 ink_col = vec3(0.082, 0.086, 0.102);

vec4 sub_at(ivec2 sp, ivec2 src_sz) {
	if (sp.x < 0 || sp.y < 0 || sp.x >= src_sz.x || sp.y >= src_sz.y) {
		return vec4(0.0);
	}
	return texelFetch(src, sp, 0);
}

// Sample a 2x2 supersampled cell -> (rgb average of opaque subpixels, count 0..4)
vec4 cell_2x2(ivec2 p, ivec2 src_sz) {
	if (p.x < 0 || p.y < 0 || p.x >= size_px.x || p.y >= size_px.y) {
		return vec4(0.0);
	}
	ivec2 b = p * 2;
	vec3 s = vec3(0.0);
	float cnt = 0.0;
	for (int dy = 0; dy <= 1; dy++) {
		for (int dx = 0; dx <= 1; dx++) {
			vec4 v = sub_at(b + ivec2(dx, dy), src_sz);
			if (v.a > 0.5) {
				s += v.rgb;
				cnt += 1.0;
			}
		}
	}
	return cnt > 0.0 ? vec4(s / cnt, cnt) : vec4(0.0);
}

const ivec2 CARD[4] = ivec2[4](ivec2(0, -1), ivec2(0, 1), ivec2(-1, 0), ivec2(1, 0));
// crisp: a cell one cell wide (empty on both sides, left / right or above / below): a spoke, a cable. No outline is
// drawn beside those (a 1 px spoke with an outline either side was a 3 px wedge: the wheels read as dark sunbursts)
bool line_like(ivec2 q, ivec2 src_sz) {
	bool l = cell_2x2(q + ivec2(-1, 0), src_sz).a >= 1.0;
	bool r = cell_2x2(q + ivec2(1, 0), src_sz).a >= 1.0;
	bool u = cell_2x2(q + ivec2(0, -1), src_sz).a >= 1.0;
	bool d = cell_2x2(q + ivec2(0, 1), src_sz).a >= 1.0;
	return (!l && !r) || (!u && !d);
}
const ivec2 RING8[8] = ivec2[8](ivec2(0, -1), ivec2(0, 1), ivec2(-1, 0), ivec2(1, 0),
	ivec2(-1, -1), ivec2(1, -1), ivec2(-1, 1), ivec2(1, 1));

void fragment() {
	ivec2 src_sz = size_px * 2;
	ivec2 p = ivec2(UV * vec2(size_px));
	vec4 c = cell_2x2(p, src_sz);
	if (c.a >= 2.0) {
		// Solid figure / frame / rim / crankset cell
		COLOR = vec4(c.rgb, 1.0);
	} else if (c.a >= 1.0) {
		// Thin 1-subpixel feature (real 3D bicycle spokes / chain!): keep if connected to any neighbour
		bool linked = false;
		for (int i = 0; i < 8; i++) {
			if (cell_2x2(p + RING8[i], src_sz).a >= 1.0) {
				linked = true;
				break;
			}
		}
		COLOR = linked ? vec4(c.rgb, 1.0) : vec4(0.0);
	} else {
		// Exterior transparent cell: draw crisp 1-art-px dark contour around solid surfaces (never around thin spokes!)
		bool near_ground = distance(vec2(p) + 0.5, contact_px[0]) < 3.5 || distance(vec2(p) + 0.5, contact_px[1]) < 3.5;
		vec3 nb_col = vec3(0.0);
		bool hit = false;
		if (!near_ground) {
			for (int i = 0; i < 4; i++) {
				vec4 nb = cell_2x2(p + CARD[i], src_sz);
				if (nb.a >= 2.0 && !(ink && line_like(p + CARD[i], src_sz))) {
					nb_col = nb.rgb;
					hit = true;
					break;
				}
			}
		}
		if (hit) {
			vec3 dark_out = clamp(nb_col * 0.34 + vec3(0.028, 0.032, 0.044), vec3(0.04), vec3(0.24));
			if (ink) {
				dark_out = mix(ink_col, nb_col * 0.30, 0.12);
			}
			COLOR = vec4(dark_out, 1.0);
		} else {
			COLOR = vec4(0.0);
		}
	}
}
"""

var target: Rider               # the Rider
var cam: Camera3D               # the game's camera
var sky: SkyEnv                 # its sun (the key light) and night
var vp: SubViewport
var scam: Camera3D
var quad: MeshInstance3D
var mat: ShaderMaterial         # display (pass 2)
var post_mat: ShaderMaterial    # pass 1
var classic := false
var bands := 5
var key_gain := 1.0
var comp := true                # --sprite-comp=0: no compensation for the world's picture chain
var _t := 1.0                  # classic: time since the last render
var _px := 0                    # picture size (art pixels)
var _n := 0                     # real pixels per art pixel
var _art_r := 1.0               # art pixels per metre at the last render
var _d_r := 0.0                 # camera distance at the last render
var _b_r := Basis()             # the sprite camera's orientation
var _tb_r := Basis()            # the target rider's orientation at the last render
var _q_r := Quaternion.IDENTITY # the view the picture is drawn from, in the rider's own frame (held in TURN_TOL steps)
static var _turn_tol := -1.0    # testing: --turn-tol=<deg> (else TURN_TOL)
var _shine := 1.0               # the crisp pass's sun glint and rim light (cel_cyclist_post.gdshader SHINE): --shine=, --rim=
var _rim := 1.0
var _since := 1e3               # s since the last render
var _tlog_path = null             # testing: --turn-log=<file.csv> (null: not looked for yet)
var _tlog: FileAccess = null
var _tlog_t := 0.0
var _tlog_tb := Basis()           # the rider's basis when the picture shown was drawn
var _force := true
var _key := []                  # pose key at the last render
var _cd_r := -1.0               # drawn crank angle at the last render
var _wheels: Array = []         # rider.gd sprite_wheel_parents()
var real_wheels := false        # --real-wheels: the bike's own wheels in the sprite (part 1)
var crisp_wheels := false       # crisp: pixel-art wheels sized in art pixels (_build_wheels_crisp)
const SPOKE_FACING := 0.42      # |wheel axle . view direction| above which the spokes are drawn (1 = side-on, 0 = edge-on)
const SPOKE_MIN_PX := 13.0      # and only on a wheel at least this many art pixels in radius
var _crisp_wheel_mat: ShaderMaterial = null
var _sw: Array = []             # the drawn wheels: {e (the _wheels entry), holder, ring, pivot, spokes, r_in}
var _sw_art := 0.0              # art pixels per metre they were built for
var _sw_depth := ""             # Settings.wheel_depth they were built for
var _wheel_mat: ShaderMaterial
var _drive := {}                # SpriteParts drivetrain {root, crank, ped_r, ped_l, art}
var _spin_prev := 0.0
var _wheel_v := 0.0             # m/s at the tyre (from the wheels' turning)
var _strobe := false
var _rect := Vector2(-1, -1)    # figure_rect(): top / bottom as shares of the screen height
var _renders := 0
var _report_t := 0.0
var _said := false
# --sprite-dump
var _dump_dir := ""
var _dump_after := 1.0
var _dump_n := 0
var _dump_max := 24            # --sprite-dump-n=N frames (24; 46 covers 16 crank steps at --pose-sweep=0.5)
var _dump_cd := []              # the drawn crank angle (deg) at each saved frame
var _dump_wait := false
var _full_t := 0.0              # s the rider has been at full size (the dump waits --sprite-dump-after)
var vp_id: SubViewport
var scam_id: Camera3D
var id_mat: ShaderMaterial
var _dump_stage := 0            # 1: the ID clean-up renders this frame, 2: save next frame
# pass 1b (CLEAN_SHADER): the cleaned picture the display shows, and the dump's cleaned ID sidecar
var vp_clean: SubViewport
var vp_id_clean: SubViewport
var _clean_due := false         # vp rendered last frame: vp_clean renders this frame
# --sprite-calib[=2]: the quad shows a chart of known colours instead of the rider (measuring the world's
# exposure / glow / tone curve / grade for the display's compensation); its screen box is printed
var calib := 0
var _calib_said := false
var _calib_t := 0.0
var _calib_mode := -1
# fix round 2
var _live_states: Array = []    # main.gd's states in which the sprite renders freely (LOADING, RIDE, PAUSED)
var _origin := Vector2(-1, -1)  # the quad's top-left corner in real screen pixels (the display's texel grid)
var _boost := 1.0               # side camera: sprite size / the world's size (_side_boost)
var _show_next := {}            # display uniforms that belong to the picture just rendered (shown a frame later)
var vp_probe: SubViewport       # the shade probe (PROBE_SHADER)
var scam_probe: Camera3D
var _probe_on := true           # false: --no-sun-probe, the classic sprite, or no async readback
var _probe_t := 1e3
var _probe_state := 0           # 0 idle, 1 rendered this frame (read next frame), 2 waiting for the data
var _probe_wait := 0.0
var _probe_pts: Array = []      # per point of the last probe render: [pixel Vector2, distance from the camera, weight]
var _probe_data := PackedByteArray()
var _sun_target := 1.0
var sun_vis := 1.0              # 0 the rider in full shade .. 1 in the sun (eased): pass 1's uniform
var _sun_force := -1.0          # --sun-vis=V
var _lights: Array = []         # Light3D: the street lamps and the bike's lamps
var _lights_t := 1e3
var _local_c := Vector3.ZERO    # local light colour x strength (linear; 1 = the day's sun)
var _local_d := Vector3.UP      # towards that light (world)
var _lamp_meshes: Array = []    # main's glowing lamp boxes: [MeshInstance3D, linear colour, front?]
var crisp := false              # --sprite-crisp (chunky's look at ART_LINES_CRISP)
var _chunky_lines := ART_LINES  # the chunky / crisp art grid
var art_lines_override := 0.0   # > 0 overrides ART_LINES / ART_LINES_SMOOTH (e.g. inside the Garage SubViewport)
# the smooth look (the default)
var chunky := false             # --sprite-chunky: the chunky pixel sprite
var smooth := false             # not classic and not chunky
var _lines := ART_LINES_SMOOTH  # --sprite-lines
var _ss := SS_SMOOTH            # --sprite-ss
var _ppm_world := 24.0          # the world's texels per metre (main.gd's pixel_ppm, --ppm)
var _key_k := 1.0               # --sprite-key: RiderSun x this (tests)
var _rider_sun: DirectionalLight3D = null

func setup(rider: Rider, main_cam: Camera3D, sky_env: SkyEnv = null, args: Dictionary = {}) -> void:
	target = rider
	cam = main_cam
	sky = sky_env
	process_priority = 100       # after main has moved the rider and the camera
	# THE PIXEL-ART PASS IN A BROWSER (owner, 4 Dec 2026: "push all this to cloudflare" - Clive's pixel look had been
	# Forward+ only, and the web build is the Compatibility renderer). Pass 1 reads the picture's normals and raw
	# roughness, which only Forward+ keeps as a buffer. Elsewhere the rider is now drawn a SECOND time, by a camera
	# of its own (scam_nr, in vp_nr, a viewport INSIDE vp so that it is drawn first), with every material writing its
	# normal and roughness as its colour: _nr_ready adds that branch to each material's shader, keyed on the camera's
	# layers (NR_FLAG), so the same objects in the same pose give both pictures in one frame.
	# --no-compat-crisp = the first sprite there, as before.
	compat = RenderingServer.get_current_rendering_method() != "forward_plus"
	classic = args.has("sprite-classic") or (compat and args.has("no-compat-crisp"))
	# --sprite-crisp (owner, 2 Dec 2026, with a GIF of a hand-drawn pixel-art cyclist: "Like this"): the chunky
	# pipeline - hard art pixels, tone bands, the coloured outline and inner lines - at the smooth look's fine
	# grid (ART_LINES_CRISP: 2 real px an art pixel at 1080p), so it reads as clean pixel art, not blocks.
	# The default since 2 Dec 2026 (owner: "Can this be the pixel rider in game too"); --sprite-smooth = the soft
	# smooth-pixel look, --sprite-chunky = the old big-block sprite.
	crisp = not args.has("sprite-smooth") and not args.has("sprite-chunky")
	_shine = clampf(float(args.get("shine", "1.0")), 0.0, 3.0)
	_rim = clampf(float(args.get("rim", "1.0")), 0.0, 3.0)
	chunky = args.has("sprite-chunky") or crisp
	smooth = not classic and not chunky
	_chunky_lines = maxf(float(str(args.get("sprite-lines", str((ART_LINES_CLIVE if Settings.plain_rider() else ART_LINES_CRISP) if crisp else ART_LINES)))), 60.0)
	_lines_auto = crisp and not args.has("sprite-lines")
	chain_style = str(args.get("chain", ""))
	bands = clampi(int(args.get("bands", "5")), 4, 6)
	key_gain = float(args.get("key-gain", str(KEY_GAIN)))
	comp = str(args.get("sprite-comp", "1")) != "0"
	real_wheels = not args.has("fake-wheels")
	# crisp: the sprite draws its own pixel-art wheels (the reference GIF: a thin black tyre, a thin light rim,
	# ~20 fine spokes; the bike models' deep rims and 24-32 spokes, each with an outline, read as a dark sunburst).
	# --real-wheels keeps the bike's own.
	crisp_wheels = crisp and not classic and not args.has("real-wheels")
	vp = _viewport()
	add_child(vp)
	scam = _camera(LAYER | POST_LAYER)
	vp.add_child(scam)
	if classic:
		vp.size = Vector2i(CLASSIC_PX, CLASSIC_PX)
		# its own surroundings: an even grey-white ambient light and no haze or tone curve, so the sprite's
		# colours stay clean wherever the rider is (the sun and its shadows still fall on it)
		scam.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		scam.environment.ambient_light_color = Color(0.74, 0.75, 0.80)
		scam.environment.ambient_light_energy = 1.0
	elif smooth:
		_setup_smooth(args)
	else:
		vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
		if crisp:
			# the bike's own texture (logos, decals) is read through its mipmaps (_bike_mips), a touch sharp (--sprite-mip=N)
			vp.texture_mipmap_bias = float(str(args.get("sprite-mip", "-0.5")))
		var post_shader: Shader = load(POST_PATH)
		if compat:
			var csh := Shader.new()
			csh.code = post_shader.code.replace("shader_type spatial;", "shader_type spatial;\n#define COMPAT_NR")
			post_shader = csh
			vp_nr = _viewport()
			vp_nr.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
			vp.add_child(vp_nr)
			scam_nr = _camera(LAYER | NR_FLAG)
			vp_nr.add_child(scam_nr)
		post_mat = _post(scam, POST_LAYER, post_shader)
		if compat:
			post_mat.set_shader_parameter("nr_tex", vp_nr.get_texture())
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--nr-dump="):          # tests: pass 1's picture (and the normal + roughness one) as PNGs, once
				_nr_dump = a.trim_prefix("--nr-dump=")
			elif a == "--nr-raw":                    # ... with pass 1 itself left out: the raw colour picture
				(scam.get_child(scam.get_child_count() - 1) as Node3D).visible = false
		post_mat.set_shader_parameter("out_mode", int(DEBUG_MODES.get(str(args.get("sprite-debug", "")), 0)))
		if args.has("sprite-dump"):
			_dump_dir = str(args["sprite-dump"])
			_dump_after = float(args.get("sprite-dump-after", "4"))
			_dump_max = int(args.get("sprite-dump-n", "24"))
			DirAccess.make_dir_recursive_absolute(_dump_dir)
			vp_id = _viewport()
			vp_id.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
			vp_id.render_target_update_mode = SubViewport.UPDATE_DISABLED
			add_child(vp_id)
			scam_id = _camera(LAYER | ID_LAYER)
			vp_id.add_child(scam_id)
			id_mat = _post(scam_id, ID_LAYER, post_shader)
			id_mat.set_shader_parameter("out_mode", 1)
			if compat:
				id_mat.set_shader_parameter("nr_tex", vp_nr.get_texture())
			vp_id_clean = _clean_viewport(vp_id)
			DirAccess.make_dir_recursive_absolute(_dump_dir.path_join("raw"))
		vp_clean = _clean_viewport(null)
	cam.cull_mask &= ~(LAYER | POST_LAYER | ID_LAYER | PROBE_LAYER)
	# the shade probe (fix plan sprite 1): sees what the game's camera sees, minus the rider's own layers
	# (not in the Compatibility renderer: it reads its picture back without a stall, which needs a RenderingDevice)
	_probe_on = not classic and not compat and not args.has("no-sun-probe")
	if args.has("sun-vis"):
		_sun_force = clampf(float(str(args["sun-vis"])), 0.0, 1.0)
		sun_vis = _sun_force
	if _probe_on:
		vp_probe = _viewport()
		vp_probe.size = Vector2i(PROBE_PX, PROBE_PX)
		vp_probe.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
		vp_probe.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp_probe)
		scam_probe = _camera(cam.cull_mask | PROBE_LAYER)
		scam_probe.size = PROBE_SPAN
		scam_probe.near = 0.05
		scam_probe.far = PROBE_REACH + 4.0
		vp_probe.add_child(scam_probe)
		var psh := Shader.new()
		psh.code = PROBE_SHADER
		_post(scam_probe, PROBE_LAYER, psh)
	# main.gd's states in which the sprite renders freely (elsewhere: only when the view or the pose changes)
	var p := get_parent()
	if p != null and p.get_script() != null:
		var st = (p.get_script() as Script).get_script_constant_map().get("State")
		if st is Dictionary:
			for nm in ["LOADING", "RIDE", "PAUSED"]:
				if (st as Dictionary).has(nm):
					_live_states.append(int(st[nm]))
	quad = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	quad.mesh = qm
	mat = ShaderMaterial.new()
	mat.shader = SMOOTH_SHADER if smooth else SHADER
	mat.set_shader_parameter("tex", vp_clean.get_texture() if vp_clean != null else vp.get_texture())
	if smooth:
		mat.set_shader_parameter("ss", _ss)
	mat.set_shader_parameter("classic", classic)
	if not smooth:
		mat.set_shader_parameter("compat", compat and not classic)
	mat.set_shader_parameter("px", float(CLASSIC_PX))
	mat.set_shader_parameter("key_gain", key_gain)
	quad.material_override = mat
	mat.set_shader_parameter("white_knee", WHITE_KNEE)
	mat.set_shader_parameter("white_slope", WHITE_SLOPE)
	if args.has("sprite-calib"):
		calib = clampi(int(str(args["sprite-calib"])), 1, 3)
		mat.set_shader_parameter("calib", calib)
		mat.set_shader_parameter("calib_tex", _calib_chart(calib))
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.top_level = true
	add_child(quad)
	# the sprite's own rider: chibi head, hands and feet (spec B.2), 8 crank frames a turn, kit as codes
	# (--sprite-classic keeps the first sprite's rider: true proportions, smooth cranks)
	if not classic:
		rider.skip_custom_body = false
		rider.sprite_ids = false
		rider.hd_proportions = false
		rider.crank_steps = 0 if smooth else int(args.get("crank-steps", str(CRANK_STEPS)))     # (smooth: the cranks turn continuously)
		if rider.garage_pair != null:
			pass # The complete bike and rider already have their own skeleton.
		elif rider.get("_body_mi") == null:
			rider._build(float(Settings.rider_height) / 100.0)
		else:
			rider._hd_setup(rider._body_mi.mesh as ArrayMesh, rider._body_data)
		# Clive (the animated cyclist) in the crisp pass: each kit piece in its plain colour (rider.gd sprite_plain)
		_model_auto = crisp and not args.has("clive-photo")
		if crisp and Settings.plain_rider() and not args.has("clive-photo"):
			rider.sprite_plain = true
			rider.set_sprite_ids(true)
	rider.rebuilt.connect(_on_rebuilt)
	_on_rebuilt()
	if smooth:
		print("Sprite rider: smooth pixels (lit, every frame, %d x %d samples an art pixel, art grid %.0f lines; --sprite-chunky = the old sprite)" % [_ss, _ss, art_lines_override if art_lines_override > 0.0 else _lines])
	else:
		print("Sprite rider: %s, %d bands" % ["classic (first sprite)" if classic else "pixel-art pass", bands])

func _viewport() -> SubViewport:
	var v := SubViewport.new()
	v.size = Vector2i(PX_MIN, PX_MIN)
	v.transparent_bg = true
	v.msaa_3d = Viewport.MSAA_DISABLED
	v.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	v.use_taa = false
	v.use_debanding = false
	v.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	v.scaling_3d_scale = 1.0
	v.render_target_update_mode = SubViewport.UPDATE_ONCE
	return v

## Pass 1b: a 2D viewport whose one ColorRect runs CLEAN_SHADER over vp's picture (the colours decide); with
## `ids_vp` it copies that viewport's IDs instead (the dump's sidecar). Drawn the frame after vp (_clean_now).
func _clean_viewport(ids_vp: SubViewport) -> SubViewport:
	var v := SubViewport.new()
	v.disable_3d = true
	v.transparent_bg = true
	v.size = vp.size
	v.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var sh := Shader.new()
	sh.code = CLEAN_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("src", vp.get_texture())
	if ids_vp != null:
		m.set_shader_parameter("ids", ids_vp.get_texture())
		m.set_shader_parameter("id_mode", true)
	m.set_shader_parameter("ink", crisp)
	var r := ColorRect.new()
	r.color = Color.WHITE
	r.material = m
	v.add_child(r)
	add_child(v)
	return v

## Pass 1b's viewport follows vp's size; draw it this frame (vp's picture is from an earlier frame).
func _clean_now(v: SubViewport) -> void:
	if v == null:
		return
	var out_sz := Vector2i(maxi(_px, PX_MIN), maxi(_px, PX_MIN))
	v.size = out_sz
	var r := v.get_child(0) as ColorRect
	r.position = Vector2.ZERO
	r.size = Vector2(out_sz)
	var cm := r.material as ShaderMaterial
	cm.set_shader_parameter("size_px", out_sz)
	var cps := PackedVector2Array([Vector2(-1e4, -1e4), Vector2(-1e4, -1e4)])
	var ci := 0
	for p in _contacts():
		if ci < 2:
			cps[ci] = scam.unproject_position(p) * 0.5
		ci += 1
	cm.set_shader_parameter("contact_px", cps)
	v.render_target_update_mode = SubViewport.UPDATE_ONCE

func _camera(mask: int) -> Camera3D:
	var c := Camera3D.new()
	c.projection = Camera3D.PROJECTION_ORTHOGONAL
	c.size = SPAN
	c.near = CAM_OUT - 3.0
	c.far = CAM_OUT + 3.0
	c.cull_mask = mask
	c.attributes = CameraAttributesPractical.new()   # no depth blur, plain exposure
	# no haze, no glow and a straight tone curve: pass 1's palette comes out as written
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0, 0)
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.tonemap_exposure = 1.0
	c.environment = e
	return c

## Pass 1: a quad over the whole sprite viewport (its vertex shader puts it there), drawn after everything.
func _post(c: Camera3D, layer: int, shader: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	m.render_priority = 127
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	mi.mesh = qm
	mi.material_override = m
	mi.layers = layer
	mi.extra_cull_margin = 16384.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(0, 0, -CAM_OUT)
	c.add_child(mi)
	return m

func _layers(n: Node) -> void:
	if n is VisualInstance3D:
		(n as VisualInstance3D).layers = SHADOW_LAYER if n.name.begins_with(SHADOW_NAME) else LAYER
	for c in n.get_children():
		_layers(c)

## Criterion 28: the road shadow. A camera that doesn't draw a layer also leaves that layer out of its shadow
## pass (Godot 4 culls shadow casters with the camera's mask), so the hidden rider on layer 12 cast no shadow
## at all. Each of its meshes that casts one gets a twin: the same mesh, skin and skeleton (so it bends with
## the pose), shadows only, on a layer the game's camera draws, as a child of the original (it moves and hides
## with it). The sprite's own wheels and hub copy cast none; the real wheels (shadows only) get twins too.
const SHADOW_LAYER := 1
const SHADOW_NAME := "SpriteShadow"
func _shadow_twins(n: Node) -> void:
	var kids := n.get_children()
	if n is MeshInstance3D and not n.name.begins_with(SHADOW_NAME):
		var mi := n as MeshInstance3D
		if mi.mesh != null and mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF and not mi.has_node(SHADOW_NAME):
			var tw := MeshInstance3D.new()
			tw.name = SHADOW_NAME
			tw.mesh = mi.mesh
			tw.skin = mi.skin
			tw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			tw.layers = SHADOW_LAYER
			mi.add_child(tw)
			if not mi.skeleton.is_empty() and mi.has_node(mi.skeleton):
				tw.skeleton = tw.get_path_to(mi.get_node(mi.skeleton))
	for c in kids:
		_shadow_twins(c)

## The Rider rebuilt itself (a new look): every child node is new. Its sprite settings carry over (rider.gd).
func _on_rebuilt() -> void:
	if _model_auto:
		var clive := Settings.plain_rider()
		if target.sprite_plain != clive:
			target.sprite_plain = clive
			target.set_sprite_ids(clive)
		if _lines_auto:
			_chunky_lines = ART_LINES_CLIVE if clive else ART_LINES_CRISP
	_nr_set.clear()       # (a rebuild sets materials on the meshes again: every stand-in goes back on)
	_wheels = target.sprite_wheel_parents() if target.has_method("sprite_wheel_parents") else []
	_sw.clear()
	_drive = {}
	if target.garage_pair != null:
		_chain_mi = null   # Its wheels and drivetrain are part of the skinned model.
	elif not classic and (not real_wheels or crisp_wheels):
		_bike_parts()
	_shadow_twins(target)
	_layers(target)
	_nr_due = true
	_force = true

## --- The Compatibility renderer's normal + roughness picture (see setup) ---
var compat := false
var vp_nr: SubViewport = null
var scam_nr: Camera3D = null
var _nr_due := true
var _nr_dump := ""
var _nr_n := 0
const NR_RECHECK := 45          # renders between looks for materials that arrived without a rebuild
var _nr_std := {}               # BaseMaterial3D instance id -> its stand-in ShaderMaterial
var _nr_std_sh := {}            # stand-in shader code -> Shader
var _nr_set := {}               # "instance:surface" -> the material the stand-in was made from
var _nr_seen := {}              # BaseMaterial3D instance id -> the colour, texture and roughness its stand-in was last given
## The rider model can change after setup (Garage > Character). Clive's plain kit colours (and with them his clean
## helmet and glasses) and his finer art grid go with the model, so _on_rebuilt looks again. (Until 4 Dec 2026 they
## were decided once in setup: a rider picked afterwards came out white, Clive picked afterwards kept his photo look.)
var _model_auto := false
var _lines_auto := false
## Written into each material's shader. A camera that draws layer 16 and not layer 1 (scam_nr) gets the normal (view
## space, octahedral, red and green) and the raw roughness (blue) as the colour; the sprite's other cameras (no
## layer 1 either) get the colour picture.
## COLOUR SPACES, MEASURED (4 Dec 2026). Forward+: a shader works in linear light (source_color uniforms and textures
## arrive linear) and the unshaded viewport stores linear_to_srgb(ALBEDO). The Compatibility renderer: a shader works
## in sRGB (source_color uniforms and textures arrive AS STORED, undecoded), and the engine then turns ALBEDO into
## linear with a cubic approximation, c (c (0.3053 c + 0.6822) + 0.0125), and stores the exact linear_to_srgb of
## that: nearly what was written, 3-4 steps of 255 low in the darks (a black of 22 came out 18). So here every
## material hands nr_out_ the LINEAR value it means and nr_out_ solves that cubic backwards (Newton, 4 steps): the
## viewport then stores exactly what Forward+'s would. Pass 1 (COMPAT_NR) decodes what it reads and sends its own
## result out the same way. The kit's shaders give linear colours on both renderers (their palette comes in as
## plain numbers, _plain_palette); a stand-in (below) takes no source_color hints and decodes for itself.
const NR_HELPER := """
vec3 nr_pack_(vec3 n, float r) {
	n = normalize(n);
	vec2 e = n.xy / (abs(n.x) + abs(n.y) + abs(n.z));
	if (n.z < 0.0) {
		e = (1.0 - abs(e.yx)) * vec2(e.x >= 0.0 ? 1.0 : -1.0, e.y >= 0.0 ? 1.0 : -1.0);
	}
	return vec3(e * 0.5 + 0.5, clamp(r, 0.0, 1.0));
}
vec3 nr_s2l_(vec3 c) {
	return mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}
vec3 nr_out_(vec3 lin) {
	lin = clamp(lin, vec3(0.0), vec3(1.0));
	vec3 x = mix(lin * 12.92, 1.055 * pow(lin, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), lin));
	for (int i = 0; i < 4; i++) {
		vec3 f = x * (x * (x * 0.305306011 + 0.682171111) + 0.012522878) - lin;
		vec3 df = x * (x * 0.915918033 + 1.364342222) + 0.012522878;
		x = clamp(x - f / df, vec3(0.0), vec3(1.0));
	}
	return x;
}
"""
const NR_TAIL := """
	if ((CAMERA_VISIBLE_LAYERS & uint(1)) == uint(0)) {
		if ((CAMERA_VISIBLE_LAYERS & uint(32768)) != uint(0)) {
			ALBEDO = nr_out_(nr_s2l_(nr_pack_(NORMAL, ROUGHNESS)));
		} else {
			ALBEDO = nr_out_(ALBEDO);
		}
	}
"""
const NR_TAIL_BLEND := """
	if ((CAMERA_VISIBLE_LAYERS & uint(1)) == uint(0)) {
		if ((CAMERA_VISIBLE_LAYERS & uint(32768)) != uint(0)) {
			discard;
		}
		ALBEDO = nr_out_(ALBEDO);
	}
"""

## A spatial shader's code with the branch added at the end of fragment() ("" if it has none to add it to).
## `blend`: an alpha-blended material is not in Forward+'s buffer either, so it leaves that picture alone.
static func _nr_code(code: String, blend: bool) -> String:
	if code.contains("nr_pack_(") or not code.contains("shader_type spatial"):
		return ""
	var at := code.find("void fragment()")
	if at < 0:
		return code + NR_HELPER + "\nvoid fragment() {" + (NR_TAIL_BLEND if blend else NR_TAIL) + "}\n"
	var i := code.find("{", at)
	if i < 0:
		return ""
	var depth := 0
	var n := code.length()
	var end := -1
	while i < n:
		var ch := code[i]
		if ch == "/" and i + 1 < n and code[i + 1] == "/":
			i = code.find("\n", i)
			if i < 0:
				break
			continue
		if ch == "/" and i + 1 < n and code[i + 1] == "*":
			i = code.find("*/", i)
			if i < 0:
				break
			i += 2
			continue
		if ch == "{":
			depth += 1
		elif ch == "}":
			depth -= 1
			if depth == 0:
				end = i
				break
		i += 1
	if end < 0:
		return ""
	var tail := NR_TAIL_BLEND if blend else NR_TAIL
	if code.contains("nr_srgb"):     # (a shader whose ALBEDO is sRGB-coded on this renderer: rider.gd's jersey and paint shaders)
		tail = tail.replace("nr_out_(ALBEDO)", "nr_out_(nr_s2l_(ALBEDO))")
	return code.substr(0, at) + NR_HELPER + code.substr(at, end - at) + tail + code.substr(end)

## A StandardMaterial3D cannot be given the branch (GDScript cannot reach its generated shader), so it gets a
## stand-in: a small shader with what the unshaded picture and the buffer take from it - colour x texture (its
## filter, UV scale and offset), vertex colour, roughness (x its texture's channel), cut-out or blended alpha,
## which faces are drawn. Forward+'s unshaded picture is the bare colour (measured: metallic, occlusion and the
## rest play no part). Not its normal map (Forward+'s buffer has it; the pass's lines are a touch plainer here).
## Its colour comes in LINEAR, as plain numbers, and its texture is decoded here: no source_color hints (see above).
const NR_STD := """shader_type spatial;
render_mode CULL;
uniform vec4 albedo = vec4(1.0);
uniform sampler2D texture_albedo : FILTER, repeat_enable;
uniform bool use_tex = false;
uniform bool use_vcol = false;
uniform bool vcol_srgb = false;
uniform float roughness = 1.0;
uniform sampler2D texture_roughness : hint_roughness_g, FILTER, repeat_enable;
uniform vec4 rough_ch = vec4(0.0);
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);
uniform float scissor = 0.5;
NR_HELPER
void vertex() {
	UV = UV * uv1_scale.xy + uv1_offset.xy;
}
void fragment() {
	vec4 c = albedo;
	if (use_tex) {
		vec4 t = texture(texture_albedo, UV);
		c *= vec4(nr_s2l_(t.rgb), t.a);
	}
	if (use_vcol) {
		c *= vec4(vcol_srgb ? nr_s2l_(COLOR.rgb) : COLOR.rgb, COLOR.a);
	}
	ALBEDO = c.rgb;
	ROUGHNESS = roughness * (dot(rough_ch, vec4(1.0)) > 0.5 ? dot(texture(texture_roughness, UV), rough_ch) : 1.0);
ALPHA_LINES
NR_TAIL
}
"""

func _nr_stand_in(bm: BaseMaterial3D) -> ShaderMaterial:
	var cull := "cull_back"
	if bm.cull_mode == BaseMaterial3D.CULL_DISABLED:
		cull = "cull_disabled"
	elif bm.cull_mode == BaseMaterial3D.CULL_FRONT:
		cull = "cull_front"
	var filt := "filter_linear_mipmap"
	match bm.texture_filter:
		BaseMaterial3D.TEXTURE_FILTER_NEAREST:
			filt = "filter_nearest"
		BaseMaterial3D.TEXTURE_FILTER_LINEAR:
			filt = "filter_linear"
		BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS:
			filt = "filter_nearest_mipmap"
		BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC:
			filt = "filter_nearest_mipmap_anisotropic"
		BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC:
			filt = "filter_linear_mipmap_anisotropic"
	var blend := bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA
	var alpha := ""
	if blend:
		alpha = "	ALPHA = c.a;"
	elif bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		alpha = "	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = scissor;"
	var code := NR_STD.replace("CULL", cull).replace("FILTER", filt).replace("NR_HELPER", NR_HELPER).replace("ALPHA_LINES", alpha).replace("NR_TAIL", NR_TAIL_BLEND if blend else NR_TAIL)
	if not _nr_std_sh.has(code):
		var sh := Shader.new()
		sh.code = code
		sh.set_meta("nr_ok", true)
		_nr_std_sh[code] = sh
	var sm := ShaderMaterial.new()
	sm.shader = _nr_std_sh[code]
	sm.render_priority = bm.render_priority
	var lin := bm.albedo_color.srgb_to_linear()
	sm.set_shader_parameter("albedo", Vector4(lin.r, lin.g, lin.b, lin.a))
	if bm.albedo_texture != null:
		sm.set_shader_parameter("texture_albedo", bm.albedo_texture)
		sm.set_shader_parameter("use_tex", true)
	sm.set_shader_parameter("use_vcol", bm.vertex_color_use_as_albedo)
	sm.set_shader_parameter("vcol_srgb", bm.vertex_color_is_srgb)
	if _nr_dump != "":
		print("NR_STD '%s' albedo %s tex %s vcol %s srgb %s rough %.2f tex %s normal %s transp %d" % [bm.resource_name, bm.albedo_color, bm.albedo_texture != null, bm.vertex_color_use_as_albedo, bm.vertex_color_is_srgb, bm.roughness, bm.roughness_texture != null, bm.normal_enabled, bm.transparency])
	sm.set_shader_parameter("roughness", bm.roughness)
	if bm.roughness_texture != null:
		var ch := Vector4(1, 0, 0, 0)
		match bm.roughness_texture_channel:
			BaseMaterial3D.TEXTURE_CHANNEL_GREEN:
				ch = Vector4(0, 1, 0, 0)
			BaseMaterial3D.TEXTURE_CHANNEL_BLUE:
				ch = Vector4(0, 0, 1, 0)
			BaseMaterial3D.TEXTURE_CHANNEL_ALPHA:
				ch = Vector4(0, 0, 0, 1)
			BaseMaterial3D.TEXTURE_CHANNEL_GRAYSCALE:
				ch = Vector4(0.333, 0.333, 0.334, 0)
		sm.set_shader_parameter("texture_roughness", bm.roughness_texture)
		sm.set_shader_parameter("rough_ch", ch)
	sm.set_shader_parameter("uv1_scale", bm.uv1_scale)
	sm.set_shader_parameter("uv1_offset", bm.uv1_offset)
	if bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		sm.set_shader_parameter("scissor", bm.alpha_scissor_threshold)
	return sm

## Every mesh the sprite camera draws: a ShaderMaterial's shader gets the branch (in place: the same shader on a
## ghost rider or in the main picture never meets that camera); a StandardMaterial3D gets its stand-in, set on the
## mesh at the RenderingServer only (get_active_material and the like still give the bike's real material).
func _nr_ready(n: Node) -> void:
	if n is MeshInstance3D and not n.name.begins_with(SHADOW_NAME):
		var mi := n as MeshInstance3D
		if mi.mesh != null and (mi.layers & LAYER) != 0:
			if mi.material_override != null:
				_nr_apply(mi, -1, mi.material_override)
			else:
				for si in mi.mesh.get_surface_count():
					_nr_apply(mi, si, mi.get_active_material(si))
	for c in n.get_children():
		_nr_ready(c)

func _nr_apply(mi: MeshInstance3D, si: int, m: Material) -> void:
	if m is ShaderMaterial:
		var sh := (m as ShaderMaterial).shader
		if sh != null and not sh.has_meta("nr_ok"):
			sh.set_meta("nr_ok", true)
			var pc := _nr_code(sh.code, false)
			if pc != "":
				sh.code = pc
	elif m is BaseMaterial3D:
		var bm := m as BaseMaterial3D
		var id := bm.get_instance_id()
		if _nr_std.has(id):
			_nr_sync(bm, _nr_std[id])
		var key := "%d:%d" % [mi.get_instance_id(), si]
		if int(_nr_set.get(key, 0)) == id:
			return
		if not _nr_std.has(id):
			_nr_std[id] = _nr_stand_in(bm)
		var rid := (_nr_std[id] as ShaderMaterial).get_rid()
		if si < 0:
			RenderingServer.instance_geometry_set_material_override(mi.get_instance(), rid)
		else:
			RenderingServer.instance_set_surface_override_material(mi.get_instance(), si, rid)
		_nr_set[key] = id

## A stand-in follows its material's colour, texture and roughness when they are changed in place after it was made
## (looked at when the meshes are gone over: after a rebuild and every NR_RECHECK renders).
func _nr_sync(bm: BaseMaterial3D, sm: ShaderMaterial) -> void:
	var now := [bm.albedo_color, bm.albedo_texture, bm.roughness]
	var id := bm.get_instance_id()
	if _nr_seen.has(id) and _nr_seen[id] == now:
		return
	_nr_seen[id] = now
	var lin := bm.albedo_color.srgb_to_linear()
	sm.set_shader_parameter("albedo", Vector4(lin.r, lin.g, lin.b, lin.a))
	sm.set_shader_parameter("texture_albedo", bm.albedo_texture)
	sm.set_shader_parameter("use_tex", bm.albedo_texture != null)
	sm.set_shader_parameter("roughness", bm.roughness)

func _nr_free() -> void:
	_nr_std.clear()
	_nr_seen.clear()
	_nr_std_sh.clear()
	_nr_set.clear()

func _ensure_wheel_mat() -> void:
	if _wheel_mat == null:
		var sh := Shader.new()
		sh.code = WHEEL_SHADER
		_wheel_mat = ShaderMaterial.new()
		_wheel_mat.shader = sh

func _shadow_only_tree(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	if n is MeshInstance3D and not n.name.begins_with(SHADOW_NAME):
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	for c in n.get_children():
		_shadow_only_tree(c)

## B.6: the real wheels & cranks only cast the road shadow; the sprite's own crisp wheels (tucked inside the
## fork & stays) and 5-arm cutout drivetrain stand in their place.
func _bike_parts() -> void:
	_sw_art = 0.0
	_ensure_wheel_mat()
	if not crisp_wheels:
		_shadow_only_tree(target.get("crankset"))
		_shadow_only_tree(target.get("pedal_l"))
		_shadow_only_tree(target.get("pedal_r"))
		_shadow_only_tree(target.get("_chainring"))
		var sb = target.get("_sb")
		if sb is Dictionary:
			for k in ["crank", "pedal_l", "pedal_r"]:
				if (sb as Dictionary).has(k):
					_shadow_only_tree(sb[k])
	for e in _wheels:
		var parent := e["parent"] as Node3D
		if parent == null:
			continue
		for old in parent.get_children():     # (from an earlier call with no rebuild between; clean before adding)
			if old.name.begins_with("SpriteWheel") or old.name.begins_with("SpriteHub"):
				parent.remove_child(old)
				old.queue_free()
	for e in _wheels:
		var parent := e["parent"] as Node3D
		var spin := e["spin"] as Node3D
		if parent == null or spin == null:
			continue
		for m in e["meshes"]:
			var mi := m as MeshInstance3D
			if mi == null:
				continue
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			if crisp_wheels:
				# the real wheel's middle stays in the picture, still: hub shell and cassette (and the disc rotor,
				# except on the GIF bike: a rim-brake bike)
				_hub_copy(mi, spin, parent, HUB_KEEP / maxf(float(e["unit_m"]), 1e-6))
		var holder := Node3D.new()
		holder.name = "SpriteWheel_%s" % e["which"]
		holder.transform = Transform3D(_axis_basis(e["axis"]), e["hub"])
		parent.add_child(holder)
		var ring := _wheel_mi()
		holder.add_child(ring)
		var piv := Node3D.new()
		holder.add_child(piv)
		var spokes := _wheel_mi()
		piv.add_child(spokes)
		# the parts that are seen to turn (rim decals, rotor arms and slots): at the wheel's own angle
		var turn := Node3D.new()
		holder.add_child(turn)
		var parts := _wheel_mi()
		turn.add_child(parts)
		_sw.append({"e": e, "holder": holder, "ring": ring, "pivot": piv, "spokes": spokes, "r_in": 0.0, "turn": turn, "parts": parts})
	_chain_node()
	if crisp and target.get("bike") is Node3D:
		_bike_mips(target.get("bike") as Node3D)

## Crisp: the bike's own textures get a mipmap chain (a scene bike's are loaded without one) and are read with it,
## anisotropic (a tube's texture is squeezed towards its edges; plain mipmaps turned the down-tube logo thin and grey):
## a logo or decal is averaged down to the sample instead of being picked from single texels - the small decal on the
## seat tube was black-and-white speckle and the logo's letters were ragged (owner, 3 Dec 2026: "keep reviewing and
## refining"). Tried: mipmap bias 1 / 0.5 / 0 / -0.6 / -1.2 without anisotropy all gave the same thin grey logo.
func _bike_mips(n: Node) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mi := n as MeshInstance3D
		for si in mi.mesh.get_surface_count():
			var bm := mi.get_active_material(si) as BaseMaterial3D
			if bm == null or bm.albedo_texture == null:
				continue
			var t2: Texture2D = Rider._with_mips(bm.albedo_texture)
			if t2 != bm.albedo_texture:
				bm.albedo_texture = t2
			if bm.texture_filter != BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC:
				bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	for c in n.get_children():
		_bike_mips(c)

func _wheel_mi() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.material_override = _wheel_mat
	if crisp_wheels:
		if _crisp_wheel_mat == null:
			var sh := Shader.new()
			sh.code = CRISP_WHEEL_SHADER
			_crisp_wheel_mat = ShaderMaterial.new()
			_crisp_wheel_mat.shader = sh
		mi.material_override = _crisp_wheel_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 1.0
	return mi

## A frame whose x is the axle: the drawn wheel lies in its y-z plane.
static func _axis_basis(axis: Vector3) -> Basis:
	var x := axis.normalized()
	var y := Vector3.UP - x * x.dot(Vector3.UP)
	if y.length() < 1e-3:
		y = Vector3.FORWARD - x * x.dot(Vector3.FORWARD)
	y = y.normalized()
	return Basis(x, y, x.cross(y))

## The wheel's middle as a still mesh under its parent: every triangle whose three corners are within `lim`
## (parent units) of the axle - hub shell, flanges, disc rotor, cassette. The spokes reach further and are left
## out. Same vertex arrays, fewer indices; the wheel's own materials.
func _hub_copy(m: MeshInstance3D, spin: Node3D, parent: Node3D, lim: float) -> void:
	if m.mesh == null:
		return
	var rel := Transform3D.IDENTITY
	var n: Node = m
	while n != null and n != spin:
		rel = (n as Node3D).transform * rel
		n = n.get_parent()
	var am := ArrayMesh.new()
	var mats: Array = []
	for si in m.mesh.get_surface_count():
		if m.mesh is ArrayMesh and (m.mesh as ArrayMesh).surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arr := m.mesh.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] != null:
			idx = arr[Mesh.ARRAY_INDEX]
		else:
			idx.resize(vs.size())
			for i in vs.size():
				idx[i] = i
		var near := PackedByteArray()
		near.resize(vs.size())
		for i in vs.size():
			var p := rel * vs[i]
			near[i] = 1 if p.y * p.y + p.z * p.z < lim * lim else 0
		var keep := PackedInt32Array()
		for t in range(0, idx.size() - 2, 3):
			if near[idx[t]] == 1 and near[idx[t + 1]] == 1 and near[idx[t + 2]] == 1:
				keep.append(idx[t])
				keep.append(idx[t + 1])
				keep.append(idx[t + 2])
		if keep.is_empty():
			continue
		arr[Mesh.ARRAY_INDEX] = keep
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mats.append(m.get_active_material(si))
	if am.get_surface_count() == 0:
		return
	var hub := MeshInstance3D.new()
	hub.name = "SpriteHub"
	hub.mesh = am
	for i in mats.size():
		hub.set_surface_override_material(i, mats[i])
	hub.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the spin node's place without its turn (and the mesh's own place under it)
	hub.transform = Transform3D(Basis.from_scale(spin.scale), spin.position) * rel
	parent.add_child(hub)

## B.6: the drawn wheels for `art` art pixels per metre (a = one art pixel): tyre 2a (black, a rounded tread
## max(28 mm, 2.5a) wide, so from behind it is a 2-3 px bar lit on one edge), a lighter sidewall ring 1a, the rim
## 1a (deep wheels: 0.06 m, at least 2a), 8 spokes 1.2a wide, a hub dot 3a across. Built in each wheel's parent
## units (x = the axle).
func _build_wheels(art: float) -> void:
	if crisp_wheels:
		_build_wheels_crisp(art)
		return
	_sw_art = art
	for w in _sw:
		var e: Dictionary = w["e"]
		var u := maxf(float(e["unit_m"]), 1e-6)
		var a := 1.0 / art / u
		var r := float(e["radius"])
		var rim_m := float(e["rim_m"])
		var rim := a if rim_m < 0.05 else maxf(rim_m / u, 2.2 * a)
		# Realistic narrow road wheel profile so the wheel sits cleanly INSIDE the fork blades, chainstays & seatstays!
		var ht := 0.011 / u                        # 22 mm road tyre tread width
		var hx_side := 0.006 / u                   # sidewall & rim tucked on the centre plane
		var hx_rim := 0.004 / u
		var hx_hub := 0.012 / u
		var r_side := r - 1.8 * a
		var r_rim := r_side - 0.9 * a
		var r_in := r_rim - rim
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		# tread: rounded across (normals lean out at the edges), so the lit edge comes from the sun's side
		var prof := [[-ht, -0.85], [-ht * 0.35, -0.3], [ht * 0.35, 0.3], [ht, 0.85]]
		for k in prof.size() - 1:
			_band(st, prof[k][0], prof[k + 1][0], r, prof[k][1], prof[k + 1][1], 0)
		for sx in [-1.0, 1.0]:
			_annulus(st, sx * ht * 0.85, r_side, r, sx, 0)            # tyre side
			_annulus(st, sx * hx_side, r_rim, r_side, sx, 1)          # sidewall
			_annulus(st, sx * hx_rim, r_in, r_rim, sx, 4)             # rim
			_annulus(st, sx * hx_hub, 0.0, 1.15 * a, sx, 3)           # compact hub cap
		(w["ring"] as MeshInstance3D).mesh = st.commit()
		var sp := SurfaceTool.new()
		sp.begin(Mesh.PRIMITIVE_TRIANGLES)
		var hw := 0.68 * a
		var r0 := maxf(0.018 / u, 1.15 * a)
		for j in 8:
			var th := TAU * j / 8.0
			var d := Vector3(0, cos(th), sin(th))
			var q := Vector3(0, -sin(th), cos(th)) * hw
			var pts := [d * r0 - q, d * r_in - q, d * r_in + q, d * r0 + q]
			for i in [0, 1, 2, 0, 2, 3]:
				sp.set_color(Color(2.0 / 8.0, 1, 0))
				sp.set_normal(Vector3.RIGHT)
				sp.add_vertex(pts[i])
		(w["spokes"] as MeshInstance3D).mesh = sp.commit()
		w["r_in"] = r_in + 0.5 * a
	_drive = SpriteParts.build_drivetrain(target, _wheels, art, _wheel_mat)
	_layers(target)

## Crisp: the wheels as the reference GIF draws them, in their real colours (the cel pass shades them), sized for
## `art` art pixels per metre (a = one art pixel): a black tyre 27 mm / at least 2a thick, a thin rim (silver on the
## GIF bike, dark on the others; 50 mm deep with the Garage's deep wheels) at least 1a, N fine spokes 1a wide (20, or
## 16 in deep rims) that the clean-up pass leaves without an outline, a small hub. Flat faces: their normal is the
## axle, so each ring is one tone.
const CRISP_WHEEL_SHADER := """
shader_type spatial;
render_mode cull_disabled, shadows_disabled;
void fragment() {
	if (COLOR.a < 0.5) {
		// a spoke: drawn on the first of each art pixel's 2 x 2 samples only (see _spokes_now)
		ivec2 f = ivec2(FRAGCOORD.xy);
		if ((f.x & 1) != 0 || (f.y & 1) != 0) {
			discard;
		}
	}
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.6;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
"""
const RIM_DECALS := false       # (owner, 3 Dec 2026: "ignore decals on wheels for now")
func _wheel_key() -> String:
	return "%s:%s" % [Settings.wheel_depth, Settings.tyre_wall]

func _build_wheels_crisp(art: float) -> void:
	_sw_art = art
	_sw_depth = _wheel_key()
	var gif := Rider.gif_bike()
	var tan := str(Settings.tyre_wall) == "tan"
	var c_wall := Color(0.76, 0.60, 0.40).srgb_to_linear()
	var depth_m := 0.012 if gif else Settings.wheel_depth_mm() / 1000.0
	var carbon := depth_m >= 0.03 and not gif
	var c_tyre := Color(0.035, 0.035, 0.04).srgb_to_linear()
	var c_rim := (Color(0.13, 0.13, 0.15) if carbon else Color(0.62, 0.64, 0.68)).srgb_to_linear()
	var c_edge := (Color(0.36, 0.37, 0.40) if carbon else Color(0.82, 0.84, 0.87)).srgb_to_linear()
	var c_hub := (Color(0.42, 0.44, 0.48) if gif else Color(0.17, 0.17, 0.19)).srgb_to_linear()
	var c_steel := Color(0.72, 0.74, 0.78).srgb_to_linear()
	var c_steel_d := Color(0.34, 0.36, 0.40).srgb_to_linear()
	var c_dark := Color(0.09, 0.09, 0.10).srgb_to_linear()
	var c_decal := Color(0.93, 0.93, 0.93).srgb_to_linear()
	var fwd := -target.global_transform.basis.z.normalized()
	var right := fwd.cross(Vector3.UP)
	for w in _sw:
		var e: Dictionary = w["e"]
		var u := maxf(float(e["unit_m"]), 1e-6)
		var a := 1.0 / art / u
		var r := float(e["radius"])
		var hbx := (w["holder"] as Node3D).global_transform.basis.x.normalized()
		var drive := 1.0 if hbx.dot(right) >= 0.0 else -1.0       # the holder's x towards the drive side (rider's right)
		w["fwd"] = 1.0 if hbx.dot(Vector3.UP.cross(fwd)) >= 0.0 else -1.0   # a forward-rolling wheel turns this way
		var rear := str(e["which"]).to_lower().begins_with("r")
		var tt := minf(maxf(0.027 / u, 2.0 * a), 0.25 * r)
		var rd := maxf(depth_m / u, 1.1 * a)
		var r_t := r - tt
		var r_in := maxf(r_t - rd, 0.35 * r)
		var ht := maxf(0.0125 / u, 1.25 * a)
		var hr := ht * 0.8
		var edge := a if (r_t - r_in) >= 2.6 * a else 0.0     # a lighter line along the rim's inner edge
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_c_band(st, -ht, ht, r, c_tyre, 1.0)
		_c_band(st, -hr, hr, r_in, c_rim, -1.0)
		var r_hub := maxf(0.019 / u, 1.3 * a)
		for sx: float in [-1.0, 1.0]:
			if tan and tt >= 2.5 * a:
				# tan walls: the tread stays black, the sidewall below it tan
				_c_annulus(st, sx * ht, r - 0.42 * tt, r, sx, c_tyre)
				_c_annulus(st, sx * ht, r_t, r - 0.42 * tt, sx, c_wall)
			else:
				_c_annulus(st, sx * ht, r_t, r, sx, c_tyre)
			_c_annulus(st, sx * hr, r_in + edge, r_t, sx, c_rim)
			if edge > 0.0:
				_c_annulus(st, sx * hr, r_in, r_in + edge, sx, c_edge)
			_c_annulus(st, sx * (0.034 / u), 0.0, r_hub, sx, c_hub)
		var tn := SurfaceTool.new()
		tn.begin(Mesh.PRIMITIVE_TRIANGLES)
		var turning := false
		if not gif and r * u > 0.2:
			# the disc rotor (non-drive side): a steel braking ring, a dark carrier; its arms and slots turn
			var xr := -drive * 0.046 / u
			_c_annulus(st, xr, 0.058 / u, 0.081 / u, drive, c_steel)
			_c_annulus(st, xr, 0.0, 0.024 / u, drive, c_dark)
			for j in 6:
				var th := TAU * j / 6.0
				_c_radial(tn, xr, th, 0.022 / u, 0.060 / u, 0.0055 / u, c_steel_d)
				for sx: float in [-1.0, 1.0]:
					_c_radial(tn, xr + sx * 0.0025 / u, th + TAU / 12.0, 0.064 / u, 0.075 / u, 0.004 / u, c_steel_d)
			turning = true
		if rear and r * u > 0.2:
			# the cassette (drive side): stepped steel sprockets and a dark lockring
			var cogs := [0.054, 0.047, 0.040, 0.033, 0.026, 0.019]
			for ci in cogs.size():
				_c_annulus(st, drive * (0.036 + 0.0035 * ci) / u, 0.0, float(cogs[ci]) / u, drive, c_steel_d if ci % 2 == 0 else c_steel)
			_c_annulus(st, drive * 0.058 / u, 0.0, 0.011 / u, drive, c_dark)
		if RIM_DECALS and carbon and (r_t - r_in) >= 3.0 * a:
			# the rim's decals: three word-marks of five blocks, on both faces, turning with the wheel
			var d0 := r_in + edge + 0.24 * (r_t - r_in - edge)
			var d1 := r_t - 0.24 * (r_t - r_in - edge)
			for g in 3:
				for b in 5:
					var t0 := TAU * g / 3.0 + deg_to_rad(8.0 * b)
					for sx: float in [-1.0, 1.0]:
						_c_arc(tn, sx * (hr + 0.0015 / u), t0, t0 + deg_to_rad(5.5), d0, d1, sx, c_decal)
			turning = true
		(w["ring"] as MeshInstance3D).mesh = st.commit()
		if w.get("parts") is MeshInstance3D:
			(w["parts"] as MeshInstance3D).mesh = tn.commit() if turning else null
		w["r_hub"] = r_hub
		w["r_in"] = r_in + 0.3 * a
		w["n_spokes"] = 16 if depth_m >= 0.045 else 20
	_layers(target)

## THE DRAWN CHAIN (owner, 3 Dec 2026: "make chain look more like a chain too, just looks like blobs"). The model's own
## chain is a thin strip that the pixel grid broke into blobs, so the crisp pass draws its own over it, as a pixel
## artist would: a band two art pixels wide of light plates with a dark gap at every pin, running from the top of the
## sprocket to the chainring, round its front, back along the bottom to the lower jockey wheel, round it, across to the
## front of the upper one and up on to the sprocket (_belt). It is rasterised here, in the sprite's own pixels, and
## built as one tiny quad on the FIRST sample of each art pixel it covers (so a link over open air stays without an
## outline, like a spoke); its material marks it for pass 1 (a normal facing away from the camera, roughness 0.90 on a
## plate / 0.86 on a gap), which draws it in exactly two tones. The links step one art pixel along the chain every time
## the cranks move, and stop when they stop.
## CHAIN_FIT, measured from each bike model (metres): the chain's radius on the sprocket and on the chainring, the two
## jockey wheels from the rear axle (forward, up) - upper, then lower - and the chain's radius round them.
const CHAIN_FIT := {
	"supersix_54": [0.0408, 0.1058, Vector2(0.0456, -0.1029), Vector2(0.0237, -0.1861), 0.0235],
	"canyon_endurace": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"canyon_ultimate": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"canyon_aeroad": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"ribble_ultra_slr": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"ribble_ultra_road": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"specialized_tarmac_sl9": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"specialized_aethos_2": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"specialized_roubaix": [0.0425, 0.1094, Vector2(0.0462, -0.1044), Vector2(0.0251, -0.1886), 0.0243],
	"kinesis_aithein": [0.0433, 0.1117, Vector2(0.0465, -0.1046), Vector2(0.0243, -0.1926), 0.0249],
	"rb_road": [0.0418, 0.1081, Vector2(0.0441, -0.1050), Vector2(0.0215, -0.1902), 0.0247],
}
const CHAIN_X := 0.052          # the drawn chain's plane: metres to the drive side (just outside the model's own chain)
const CHAIN_PITCH := 4.0        # art pixels a link: three light (the plates), one dark (the gap at the pin)
const CHAIN_MIN_ART := 60.0     # no drawn chain under this many art pixels per metre (the links would be mush)
const CHAIN_WIDE_ART := 105.0   # two art pixels wide from this scale up, one below
const CHAIN_FACING := 0.9       # only seen from the drive side, near side-on
const CRISP_CHAIN_SHADER := """
shader_type spatial;
render_mode cull_disabled, shadows_disabled;
void fragment() {
	ALBEDO = vec3(0.0);
	ROUGHNESS = COLOR.a > 0.88 ? 0.90 : 0.86;
	NORMAL = vec3(0.0, 0.0, -1.0);
}
"""
var _chain_mi: MeshInstance3D
var _chain_mat: ShaderMaterial
var _chain_ph := 0              # the links' step along the chain: one art pixel a crank frame
var _chain_cd := 0.0            # the crank angle at the last step
var chain_style := ""           # --chain=<wide 0|1|2>:<pitch px>: a trial of the chain's look

func _chain_node() -> void:
	var bk = target.get("bike")
	_chain_mi = null
	if not (bk is Node3D) or not is_instance_valid(bk):
		return
	for old in (bk as Node3D).get_children():
		if old.name.begins_with("SpriteChain"):
			(bk as Node3D).remove_child(old)
			old.queue_free()
	if not crisp_wheels:
		return
	if _chain_mat == null:
		var sh := Shader.new()
		sh.code = CRISP_CHAIN_SHADER
		_chain_mat = ShaderMaterial.new()
		_chain_mat.shader = sh
	_chain_mi = MeshInstance3D.new()
	_chain_mi.name = "SpriteChain"
	_chain_mi.top_level = true
	_chain_mi.material_override = _chain_mat
	_chain_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_chain_mi.extra_cull_margin = 2.0
	_chain_mi.mesh = ArrayMesh.new()
	(bk as Node3D).add_child(_chain_mi)

## A belt round circles, each [centre (Vector2), radius, sense (1 = clockwise with x to the right and y up, -1 the
## other way)], in the order the belt runs. Returns [points, length]: the points `step` apart, five numbers each
## (x, y, the normal to the left of travel x, y, the distance along).
static func _belt(circ: Array, step: float) -> Array:
	var n := circ.size()
	var tang := []
	for i in n:
		var a: Vector2 = circ[i][0]
		var b: Vector2 = circ[(i + 1) % n][0]
		var ra := float(circ[i][1]) * float(circ[i][2])
		var rb := float(circ[(i + 1) % n][1]) * float(circ[(i + 1) % n][2])
		var dv := b - a
		var dist := dv.length()
		if dist < 1e-6 or absf(ra - rb) >= dist:
			return [PackedFloat32Array(), 0.0]
		var e := dv / dist
		var sn := -(ra - rb) / dist
		var cs := sqrt(maxf(1.0 - sn * sn, 0.0))
		var d := e * cs + Vector2(-e.y, e.x) * sn
		var pd := Vector2(-d.y, d.x)
		tang.append([a + pd * ra, b + pd * rb, d])
	var out := PackedFloat32Array()
	var s := 0.0
	for i in n:
		var c: Vector2 = circ[i][0]
		var r := float(circ[i][1])
		var sen := float(circ[i][2])
		var d_in: Vector2 = tang[(i + n - 1) % n][2]
		var d_out: Vector2 = tang[i][2]
		var n_in := Vector2(-d_in.y, d_in.x) * sen
		var n_out := Vector2(-d_out.y, d_out.x) * sen
		var a0 := atan2(n_in.y, n_in.x)
		var a1 := atan2(n_out.y, n_out.x)
		var da := fposmod((a0 - a1) if sen > 0.0 else (a1 - a0), TAU)
		var m := maxi(1, int(da * r / step))
		for q in m:
			var ang := a0 - sen * da * float(q) / float(m)
			out.append(c.x + r * cos(ang))
			out.append(c.y + r * sin(ang))
			out.append(cos(ang) * sen)
			out.append(sin(ang) * sen)
			out.append(s + da * r * float(q) / float(m))
		s += da * r
		var p0: Vector2 = tang[i][0]
		var p1: Vector2 = tang[i][1]
		var len := (p1 - p0).length()
		m = maxi(1, int(len / step))
		for q in m:
			var t := float(q) / float(m)
			out.append(lerpf(p0.x, p1.x, t))
			out.append(lerpf(p0.y, p1.y, t))
			out.append(-d_out.y)
			out.append(d_out.x)
			out.append(s + len * t)
		s += len
	return [out, s]

## The chain for this render: `art` art pixels per metre, the sprite camera at `centre` looking along -_b_r.z.
func _chain_now(art: float, centre: Vector3) -> void:
	if _chain_mi == null or not is_instance_valid(_chain_mi) or not _chain_mi.is_inside_tree():
		return
	var am := _chain_mi.mesh as ArrayMesh
	if am == null:
		am = ArrayMesh.new()
		_chain_mi.mesh = am
	am.clear_surfaces()
	_chain_mi.global_transform = Transform3D.IDENTITY
	var bike = target.get("bike")
	if not crisp_wheels or Rider.gif_bike() or not CHAIN_FIT.has(str(Settings.bike_model)) or art < CHAIN_MIN_ART \
			or not (bike is Node3D) or not (target.get("bb_pos") is Vector3):
		return
	var hub_ok := false
	var hub := Vector3.ZERO
	var u := 1.0
	for sw in _sw:
		var hh := sw["holder"] as Node3D
		if hh != null and is_instance_valid(hh) and hh.is_inside_tree() and str((sw["e"] as Dictionary)["which"]).to_lower().begins_with("r"):
			hub = hh.global_transform.origin
			u = maxf(float((sw["e"] as Dictionary)["unit_m"]), 1e-6)
			hub_ok = true
	if not hub_ok:
		return
	var bt := (bike as Node3D).global_transform
	var bb := bt.basis.orthonormalized()
	var ex := _b_r.x.normalized()
	var ey := _b_r.y.normalized()
	var ez := _b_r.z.normalized()
	if bb.x.dot(ez) < CHAIN_FACING:
		return
	var fwd := -bb.z
	var up := bb.y
	var fit: Array = CHAIN_FIT[str(Settings.bike_model)]
	var bbw: Vector3 = bt * (target.get("bb_pos") as Vector3)
	var ring := Vector2((bbw - hub).dot(fwd), (bbw - hub).dot(up))
	var rp := float(fit[4]) * u
	var circ := [[Vector2.ZERO, float(fit[0]) * u, 1.0], [ring, float(fit[1]) * u, 1.0],
		[(fit[3] as Vector2) * u, rp, 1.0], [(fit[2] as Vector2) * u, rp, -1.0]]
	var belt := _belt(circ, 0.2 / art)
	var pts: PackedFloat32Array = belt[0]
	var total := float(belt[1]) * art
	if pts.is_empty() or total < 12.0:
		return
	# the links step along with the cranks
	if absf(wrapf(float(target._cd) - _chain_cd, -PI, PI)) > 1e-4:
		_chain_ph += 1
		_chain_cd = float(target._cd)
	var wide := art >= CHAIN_WIDE_ART
	var pitch := CHAIN_PITCH
	if chain_style != "":
		var cs := chain_style.split(":")
		wide = int(cs[0]) >= 2
		if cs.size() > 1 and float(cs[1]) >= 2.0:
			pitch = float(cs[1])
	var n_links := maxi(2, int(round(total / pitch)))
	var pp := total / float(n_links)
	var gap := 1.0 / pp
	# plane -> sprite: art pixel coordinates of the plane's origin and of one metre forward / up in it
	var o := hub + bb.x * (CHAIN_X * u) - centre
	var hp := float(_px) * 0.5
	var a0 := Vector2(o.dot(ex) * art + hp, hp - o.dot(ey) * art)
	var au := Vector2(fwd.dot(ex), -fwd.dot(ey)) * art
	var av := Vector2(up.dot(ex), -up.dot(ey)) * art
	var z0 := o.dot(ez)
	var zu := fwd.dot(ez)
	var zv := up.dot(ez)
	var cells := {}
	var offs := [0.5, -0.5] if wide else [0.0]
	for i in range(0, pts.size(), 5):
		var px := pts[i]
		var py := pts[i + 1]
		var p2 := a0 + au * px + av * py
		var n2 := (au * pts[i + 2] + av * pts[i + 3]) / art
		# (a pixel takes the tone of the first point that lands in it, half a pixel before its middle: judged there)
		var dark := fposmod((pts[i + 4] * art + 0.5 - float(_chain_ph)) / pp, 1.0) < gap
		for of: float in offs:
			var q := p2 + n2 * of
			var cell := Vector2i(int(floor(q.x)), int(floor(q.y)))
			if not cells.has(cell):
				cells[cell] = Vector2(z0 + zu * px + zv * py, 1.0 if dark else 0.0)
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var cols := PackedColorArray()
	var h := 0.22 / art
	var c_plate := Color(0.5, 0.5, 0.5, 1.0)
	var c_gap := Color(0.5, 0.5, 0.5, 0.5)
	for cell: Vector2i in cells:
		var v: Vector2 = cells[cell]
		var p := centre + ex * ((float(cell.x) + 0.25 - hp) / art) + ey * ((hp - float(cell.y) - 0.25) / art) + ez * v.x
		var quad := [p - ex * h - ey * h, p + ex * h - ey * h, p + ex * h + ey * h, p - ex * h + ey * h]
		for k in [0, 1, 2, 0, 2, 3]:
			vs.append(quad[k])
			ns.append(ez)
			cols.append(c_gap if v.y > 0.5 else c_plate)
	if vs.is_empty():
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = ns
	arr[Mesh.ARRAY_COLOR] = cols
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

## One drawn wheel's spokes for this render (phase: the strobe's turn): each a quad in the wheel's plane whose width is
## exactly ONE art pixel across its minor screen axis; with CRISP_WHEEL_SHADER's rule for spokes (vertex alpha 0: only
## the first sample of each art pixel is drawn) every spoke comes out as a clean one-pixel line, one pixel a step.
## (Before: 0.56 art px wide quads, any of the four samples: doubled pixels at every step read as dashes and barbs.)
func _spokes_now(sw: Dictionary, art: float, phase: float) -> void:
	var mi := sw["spokes"] as MeshInstance3D
	if mi == null or not is_instance_valid(mi):
		return
	var gb := (sw["holder"] as Node3D).global_transform.basis
	var ex := _b_r.x.normalized()
	var ey := _b_r.y.normalized()
	var n_sp := int(sw.get("n_spokes", 20))
	var r0 := float(sw.get("r_hub", 0.0))
	var r1 := float(sw.get("r_in", 0.0))
	if r1 <= r0:
		return
	var col := Color(0.12, 0.125, 0.14, 0.0)
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var cs := PackedColorArray()
	for j in n_sp:
		var th := TAU * j / float(n_sp) + phase
		var d := Vector3(0, cos(th), sin(th))
		var q := Vector3(0, -sin(th), cos(th))
		var dw := gb * d
		var qw := gb * q
		var s := Vector2(dw.dot(ex), dw.dot(ey)) * art
		var t := Vector2(qw.dot(ex), qw.dot(ey)) * art
		var cr := absf(s.x * t.y - s.y * t.x)
		if cr < 1e-9:
			continue
		var h := q * (0.51 * maxf(absf(s.x), absf(s.y)) / cr)
		var pts := [d * r0 - h, d * r1 - h, d * r1 + h, d * r0 + h]
		for i in [0, 1, 2, 0, 2, 3]:
			vs.append(pts[i])
			ns.append(Vector3.RIGHT)
			cs.append(col)
	var am := mi.mesh as ArrayMesh
	if am == null:
		am = ArrayMesh.new()
		mi.mesh = am
	am.clear_surfaces()
	if vs.is_empty():
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = ns
	arr[Mesh.ARRAY_COLOR] = cs
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

## A flat bar along the radius at angle th, from r0 to r1, half width hw, at axle position x (seen from both sides).
func _c_radial(st: SurfaceTool, x: float, th: float, r0: float, r1: float, hw: float, col: Color) -> void:
	var d := Vector3(0, cos(th), sin(th))
	var q := Vector3(0, -sin(th), cos(th)) * hw
	var pts := [d * r0 - q, d * r1 - q, d * r1 + q, d * r0 + q]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_color(col)
		st.set_normal(Vector3.RIGHT)
		st.add_vertex((pts[i] as Vector3) + Vector3(x, 0, 0))

## A flat piece of a ring: angles t0..t1, radii r0..r1, at axle position x, facing nx.
func _c_arc(st: SurfaceTool, x: float, t0: float, t1: float, r0: float, r1: float, nx: float, col: Color) -> void:
	var c0 := Vector3(0, cos(t0), sin(t0))
	var c1 := Vector3(0, cos(t1), sin(t1))
	var pts := [c0 * r0, c0 * r1, c1 * r1, c1 * r0]
	for k in [0, 1, 2, 0, 2, 3]:
		st.set_color(col)
		st.set_normal(Vector3(nx, 0, 0))
		st.add_vertex((pts[k] as Vector3) + Vector3(x, 0, 0))

func _c_annulus(st: SurfaceTool, x: float, r0: float, r1: float, nx: float, col: Color) -> void:
	for i in WHEEL_SEGS:
		var t0 := TAU * i / WHEEL_SEGS
		var t1 := TAU * (i + 1) / WHEEL_SEGS
		var c0 := Vector3(0, cos(t0), sin(t0))
		var c1 := Vector3(0, cos(t1), sin(t1))
		var pts := [c0 * r0, c0 * r1, c1 * r1, c1 * r0]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal(Vector3(nx, 0, 0))
			st.add_vertex((pts[k] as Vector3) + Vector3(x, 0, 0))

## A band round the axle at radius r from x0 to x1, its normals pointing out (dir 1) or in to the axle (-1).
func _c_band(st: SurfaceTool, x0: float, x1: float, r: float, col: Color, dir: float) -> void:
	for i in WHEEL_SEGS:
		var t0 := TAU * i / WHEEL_SEGS
		var t1 := TAU * (i + 1) / WHEEL_SEGS
		var c0 := Vector3(0, cos(t0), sin(t0))
		var c1 := Vector3(0, cos(t1), sin(t1))
		var pts := [c0 * r + Vector3(x0, 0, 0), c0 * r + Vector3(x1, 0, 0), c1 * r + Vector3(x1, 0, 0), c1 * r + Vector3(x0, 0, 0)]
		var nrm := [c0 * dir, c0 * dir, c1 * dir, c1 * dir]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal(nrm[k])
			st.add_vertex(pts[k])

## A flat ring at axle position x (wheel-local), radii r0..r1, facing +x or -x; detail code det.
func _annulus(st: SurfaceTool, x: float, r0: float, r1: float, nx: float, det: int) -> void:
	var col := Color(det / 8.0, 1, 0)       # (g 1: flat, its normal turns to the viewer)
	for i in WHEEL_SEGS:
		var t0 := TAU * i / WHEEL_SEGS
		var t1 := TAU * (i + 1) / WHEEL_SEGS
		var c0 := Vector3(0, cos(t0), sin(t0))
		var c1 := Vector3(0, cos(t1), sin(t1))
		var pts := [Vector3(x, 0, 0) + c0 * r0, Vector3(x, 0, 0) + c0 * r1, Vector3(x, 0, 0) + c1 * r1, Vector3(x, 0, 0) + c1 * r0]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal(Vector3(nx, 0, 0))
			st.add_vertex(pts[k])

## A strip of the tread at radius r from axle position x0 to x1, normals leaning n0 / n1 along the axle.
func _band(st: SurfaceTool, x0: float, x1: float, r: float, n0: float, n1: float, det: int) -> void:
	var col := Color(det / 8.0, 0, 0)
	for i in WHEEL_SEGS:
		var t0 := TAU * i / WHEEL_SEGS
		var t1 := TAU * (i + 1) / WHEEL_SEGS
		var c0 := Vector3(0, cos(t0), sin(t0))
		var c1 := Vector3(0, cos(t1), sin(t1))
		var pts := [c0 * r + Vector3(x0, 0, 0), c0 * r + Vector3(x1, 0, 0), c1 * r + Vector3(x1, 0, 0), c1 * r + Vector3(x0, 0, 0)]
		var nrm := [(c0 * sqrt(1.0 - n0 * n0) + Vector3(n0, 0, 0)), (c0 * sqrt(1.0 - n1 * n1) + Vector3(n1, 0, 0)),
			(c1 * sqrt(1.0 - n1 * n1) + Vector3(n1, 0, 0)), (c1 * sqrt(1.0 - n0 * n0) + Vector3(n0, 0, 0))]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal((nrm[k] as Vector3).normalized())
			st.add_vertex(pts[k])

func _process(dt: float) -> void:
	if target == null or cam == null or not is_instance_valid(target):
		return
	var on := target.visible and target.is_inside_tree()
	quad.visible = on
	if not on:
		return
	if classic:
		_classic(dt)
		return
	if smooth:
		_smooth(dt)
		return
	_since += dt
	_lights_t += dt
	if _clean_due:
		_clean_due = false
		_clean_now(vp_clean)
		for key in _show_next:          # (the lamps etc. of the picture that shows from this frame)
			mat.set_shader_parameter(key, _show_next[key])
	if _dump_wait:
		_save_dump()
	var live := _live()
	_hide_lamp_boxes()
	var k := target.scale.y
	_full_t = _full_t + dt if k >= 0.999 else 0.0
	var centre := target.global_position + target.global_transform.basis.y.normalized() * 0.92 * k
	if live:
		_probe_step(dt)
	var b := cam.global_transform.basis.orthonormalized()
	var fwd := -b.z
	var d := maxf((centre - cam.global_position).dot(fwd), 0.5)
	# B.1: sizes from the REAL frame height (the canvas is stretched: logical 1920 x 1080)
	var real := _real_size()
	var logical := get_viewport().get_visible_rect().size
	var lines_ref := art_lines_override if art_lines_override > 0.0 else _chunky_lines
	var n := maxi(2, int(floor(real.y / lines_ref + 0.5)))
	var ppm := real.y / (2.0 * tan(deg_to_rad(cam.fov) * 0.5) * d)    # real px per metre at the rider
	_side_boost(real, n)
	var art := ppm / float(n) * _boost
	var want := clampi(int(ceil(SPAN * art)), PX_MIN, PX_MAX)
	if _px == 0 or absi(want - _px) > PX_HYST or n != _n:
		_px = want
		_n = n
		_force = true
	# the quad: PX x n real pixels, square to the camera, its corner on a whole real pixel. When the picture shown
	# is larger than the world (a side boost; or the distance changed since it was drawn) its centre moves so the
	# tyres' contacts stay where the world has them.
	var w := float(_px * n) / ppm
	var c0 := centre
	var bp := _art_r * float(n) / ppm if _d_r > 0.0 else 1.0     # the picture's scale over the world's
	if absf(bp - 1.0) > 1e-3:
		var cps := _contacts()
		if cps.size() >= 2:
			var o: Vector3 = ((cps[0] as Vector3) + (cps[1] as Vector3)) * 0.5 - centre
			o -= fwd * o.dot(fwd)
			c0 = centre + o * (1.0 - bp)
	var tl := c0 - b.x * (w * 0.5) + b.y * (w * 0.5)
	var rs := real / logical
	var c := c0
	# (only a corner in front of the camera can be projected: on the way in it can sit on the camera's plane,
	# where unproject_position fails; the display then reads its UVs, n_px 0, for those frames)
	var ahead := (tl - cam.global_position).dot(fwd) > 0.05
	var sp := cam.unproject_position(tl) * rs if ahead else _origin
	_origin = sp
	if ahead and (centre - cam.global_position).dot(fwd) > 1.0:    # (not while the camera is still on its way in)
		var off := sp.round() - sp
		c += b.x * (off.x / ppm) - b.y * (off.y / ppm)
		_origin = sp.round()
	quad.global_transform = Transform3D(Basis(b.x * w, b.y * w, b.z), c)
	mat.set_shader_parameter("pull", _pull(c, fwd))
	# the display's texel grid (fix plan sprite 3): art pixel (i, j) covers real pixels origin + n * (i, j) .. + n
	mat.set_shader_parameter("origin_px", _origin)
	mat.set_shader_parameter("n_px", float(n) if ahead else 0.0)
	mat.set_shader_parameter("quad_art", float(_px))
	mat.set_shader_parameter("screen_px", real)
	_scene_chain()
	_report(dt, d, art)
	if calib > 0:
		_calib_t += dt
		var cm := int(cam.get("mode")) if cam.get("mode") != null else -1
		if _calib_said and cm != _calib_mode:      # (again for each camera --shots cycles to)
			_calib_said = false
			_calib_t = 6.0
		if not _calib_said and _calib_t > 8.0:
			_calib_said = true
			_calib_mode = cm
			var p0 := cam.unproject_position(c - b.x * (w * 0.5) + b.y * (w * 0.5)) * rs
			var p1 := cam.unproject_position(c + b.x * (w * 0.5) - b.y * (w * 0.5)) * rs
			print("CALIB quad %.1f %.1f %.1f %.1f cells %d order %d camera %d" % [p0.x, p0.y, p1.x, p1.y, CALIB_N, calib, _calib_mode])
	# the drawn wheels: sized for this art pixel, and how fast they turn (for the spoke strobe)
	if not _sw.is_empty():
		if _sw_art <= 0.0 or absf(art - _sw_art) > WHEEL_TOL * _sw_art or (crisp_wheels and _sw_depth != _wheel_key()):
			_build_wheels(art)
			_force = true
		var spn: float = target._spin
		var om := absf(wrapf(spn - _spin_prev, -PI, PI)) / maxf(dt, 1e-3)
		_spin_prev = spn
		_wheel_v = lerpf(_wheel_v, om * float((_sw[0]["e"] as Dictionary)["radius_m"]), 1.0 - exp(-6.0 * dt))
	# render now? The sprite camera looks along the real ray from the main camera to the rider (fix plan sprite 2:
	# copying the main camera's axis drew an off-axis rider from the wrong angle). That view is held in the RIDER'S
	# frame, in steps of TURN_TOL, and turns with him at every render (5 Dec 2026, owner: "going around roundabouts is
	# really janky"): it was held in the world's frame, so on a steady turn, rider and chase camera turning together,
	# the held view fell behind by up to TURN_TOL and caught up a render or two later, and the drawn rider twitched
	# ~3 deg back and forth five times a second (measured round a Demo Loop roundabout; on a gentle bend it drifted
	# 4 deg and snapped back). Now a steady turn draws him at a steady angle, and the sun on him still moves.
	var rb := b
	var ray := centre - cam.global_position
	if ray.length() > 0.1 and absf(ray.normalized().dot(b.y)) < 0.99:
		rb = Basis.looking_at(ray, b.y)
	var tb := target.global_transform.basis.orthonormalized()
	var tq := tb.get_rotation_quaternion()
	var q_now := (tq.inverse() * rb.get_rotation_quaternion()).normalized()
	if _turn_tol < 0.0:
		_turn_tol = TURN_TOL
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--turn-tol="):
				_turn_tol = maxf(float(a.trim_prefix("--turn-tol=")), 0.0)
	var turned := rad_to_deg(_q_r.angle_to(q_now)) > _turn_tol
	if turned:
		_force = true
	var key := _pose_key()
	var due := _force or turned or key != _key
	if live:      # (riding: also every crank frame, a change of distance and at least every MAX_GAP)
		due = due or absf(target._cd - _cd_r) > 1e-4 or absf(d - _d_r) > DEPTH_TOL * _d_r or _since >= MAX_GAP
	var draw_now := due and _since >= MIN_GAP and not _dump_wait
	var q_draw := q_now if turned or _force else _q_r
	if _tlog_path == null or _tlog != null:
		_turn_log(dt, draw_now, rb, tb, Basis(tq * q_draw) if draw_now else _b_r)
	if not draw_now:
		return
	_q_r = q_draw
	_b_r = Basis(tq * _q_r).orthonormalized()
	_tb_r = tb
	_force = false
	_key = key
	_cd_r = target._cd
	_d_r = d
	_art_r = art
	_since = 0.0
	_layers(target)
	if target.has_method("plain_face_update"):
		target.plain_face_update()
	# spoke strobe: two frames, 0 and 22.5 deg (half the gap between 8 spokes), while the wheels turn
	_strobe = not _strobe if _wheel_v > STROBE_V else false
	for sw in _sw:
		var piv := sw["pivot"] as Node3D
		if is_instance_valid(piv):
			piv.rotation.x = 0.0 if crisp_wheels else ((PI / float(sw.get("n_spokes", 8))) if _strobe else 0.0)
			if crisp_wheels:
				# Spokes only where they can be drawn as lines: not seen near edge-on (the chase camera: 20 spokes
				# squeezed into a 6 px wide ellipse were black-and-white speckle that boiled as the wheel turned),
				# not on a wheel under SPOKE_MIN_PX art pixels in radius (the drone: mush). The tyre, rim and hub stay.
				var ax := (sw["holder"] as Node3D).global_transform.basis.x.normalized()
				var facing := absf(ax.dot(_b_r.z.normalized()))
				var r_px := float((sw["e"] as Dictionary)["radius_m"]) * art * (Rider.GIF_BIKE_SCALE if Rider.gif_bike() else 1.0)
				piv.visible = facing > SPOKE_FACING and r_px >= SPOKE_MIN_PX
				if piv.visible:
					_spokes_now(sw, art, (PI / float(sw.get("n_spokes", 20))) if _strobe else 0.0)
				var turn = sw.get("turn")
				if turn is Node3D and is_instance_valid(turn):
					var ta := fposmod(absf(float(target._spin)), TAU)
					if _wheel_v > STROBE_V:
						ta = fposmod(float(sw.get("turn_a", 0.0)) + TURN_STEP, TAU)
					sw["turn_a"] = ta
					(turn as Node3D).rotation.x = float(sw.get("fwd", 1.0)) * ta
	_chain_now(art, centre)
	if _drive.has("crank") and is_instance_valid(_drive["crank"]):
		(_drive["crank"] as Node3D).rotation.x = -target._cd
		if is_instance_valid(_drive.get("ped_r")):
			(_drive["ped_r"] as Node3D).rotation.x = target._cd
		if is_instance_valid(_drive.get("ped_l")):
			(_drive["ped_l"] as Node3D).rotation.x = target._cd
	vp.size = Vector2i(_px * 2, _px * 2)
	scam.size = float(_px) / art
	scam.global_transform = Transform3D(_b_r, centre + _b_r.z * CAM_OUT)
	if vp_nr != null:
		vp_nr.size = vp.size
		scam_nr.size = scam.size
		scam_nr.global_transform = scam.global_transform
		_nr_n += 1
		if _nr_due or _nr_n % NR_RECHECK == 0:
			_nr_due = false
			_nr_ready(target)
	_local_light(centre)
	_uniforms(post_mat, vp)
	_show_next = _lamp_uniforms()
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if vp_nr != null:
		vp_nr.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _nr_dump != "" and _renders == 40:
		if vp_nr != null:
			vp_nr.get_texture().get_image().save_png(_nr_dump.path_join("nr.png"))
		vp.get_texture().get_image().save_png(_nr_dump.path_join("pass1.png"))
	_clean_due = true
	_renders += 1
	if _dump_dir != "" and _dump_n < _dump_max and _full_t >= _dump_after:
		vp_id.size = vp.size
		scam_id.size = scam.size
		scam_id.global_transform = scam.global_transform
		_uniforms(id_mat, vp_id)
		vp_id.render_target_update_mode = SubViewport.UPDATE_ONCE
		_dump_wait = true
		_dump_stage = 0

## --turn-log=<file.csv> (testing): per frame, the yaw and pitch (deg) of the real ray to the rider and of the view
## the picture shown was drawn from, the rider's yaw now and when drawn, lean, steer, clip weight. The picture's
## error is (shown_yaw - view_yaw) - (rider_yaw - ray_yaw): how far the drawn rider is turned from the true one.
func _turn_log(dt: float, draw_now: bool, rb: Basis, tb: Basis, vb: Basis) -> void:
	if _tlog_path == null:
		_tlog_path = ""
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--turn-log="):
				_tlog_path = a.trim_prefix("--turn-log=").replace(".csv", "_%d.csv" % (get_instance_id() % 10000))
				_tlog = FileAccess.open(_tlog_path, FileAccess.WRITE)
				if _tlog != null:
					_tlog.store_line("who,t,drawn,ray_yaw,view_yaw,rider_yaw,shown_yaw,ray_pitch,view_pitch,lean,steer,clip_w")
		if _tlog == null:
			return
	if draw_now:
		_tlog_tb = tb
	var steer_a := 0.0
	if target.steer_node != null and is_instance_valid(target.steer_node):
		var sq := target.steer_node.basis.get_rotation_quaternion()
		if sq.get_angle() > 1e-4:
			steer_a = sq.get_angle() * signf(sq.get_axis().dot(target.steer_axis))
	_tlog_t += dt
	_tlog.store_line("%s,%.4f,%d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f" % ["%s/%s/%d" % [get_parent().name if get_parent() else "-", target.name, get_instance_id() % 10000], _tlog_t, int(draw_now),
		rad_to_deg(atan2(rb.z.x, rb.z.z)), rad_to_deg(atan2(vb.z.x, vb.z.z)),
		rad_to_deg(atan2(tb.z.x, tb.z.z)), rad_to_deg(atan2(_tlog_tb.z.x, _tlog_tb.z.z)),
		rad_to_deg(asin(clampf(rb.z.y, -1.0, 1.0))), rad_to_deg(asin(clampf(vb.z.y, -1.0, 1.0))),
		rad_to_deg(float(target._lean)), rad_to_deg(steer_a), float(target._clip_w)])
	if int(_tlog_t * 60.0) % 60 == 0:
		_tlog.flush()
## True in main.gd's riding states (LOADING, RIDE, PAUSED; or when main has no such states): the sprite renders on
## every trigger and the shade probe runs. Elsewhere (menu, summary) only a turn of the view, a resize or a change
## of pose re-renders it (fix plan sprite 12).
func _live() -> bool:
	if _live_states.is_empty():
		return true
	var st = get_parent().get("state") if get_parent() != null else null
	return st == null or _live_states.has(int(st))

## Criterion 17, side camera: the boost that draws the figure at least FIG_MIN_SIDE art px tall (from figure_rect,
## which main.gd called this frame before us), held in BOOST_STEP steps; 1 in every other camera.
func _side_boost(real: Vector2, n: int) -> void:
	var want := 1.0
	if cam.get("mode") != null and int(cam.get("mode")) == CameraRig.Mode.SIDE and _rect.x > -0.5 and _rect.y > _rect.x:
		var fig := (_rect.y - _rect.x) * real.y / float(n)      # art px the world gives the figure
		if fig > 10.0:
			want = clampf(FIG_MIN_SIDE / fig, 1.0, BOOST_MAX)
	if want <= 1.0:
		_boost = 1.0
	elif want > _boost or want < _boost - 2.0 * BOOST_STEP:
		_boost = minf(ceil(want / BOOST_STEP) * BOOST_STEP, BOOST_MAX)

## The shade probe, once a frame: ease sun_vis, read back the last probe picture, start the next.
func _probe_step(dt: float) -> void:
	if _sun_force >= 0.0:
		sun_vis = _sun_force
		return
	sun_vis = lerpf(sun_vis, _sun_target, 1.0 - exp(-dt / SUN_EASE))
	if not _probe_on:
		return
	if not _probe_data.is_empty():
		_probe_read(_probe_data)
		_probe_data = PackedByteArray()
		_probe_state = 0
	if _probe_state == 1:
		# rendered last frame: ask for its pixels (they arrive a few frames later, without a stall)
		var rd := RenderingServer.get_rendering_device()
		var rid := RenderingServer.texture_get_rd_texture(vp_probe.get_texture().get_rid())
		if rd == null or not rid.is_valid() or not rd.has_method("texture_get_data_async"):
			_probe_off("no RenderingDevice texture read-back")
			return
		var cb := Callable(self, "_probe_got")
		RenderingServer.call_on_render_thread(func() -> void: rd.texture_get_data_async(rid, 0, cb))
		_probe_state = 2
		_probe_wait = 0.0
	elif _probe_state == 2:
		_probe_wait += dt
		if _probe_wait > 1.0:      # (lost: start again)
			_probe_state = 0
	_probe_t += dt
	if _probe_state == 0 and _probe_t >= PROBE_GAP:
		_probe_t = 0.0
		_probe_render()

func _probe_got(data: PackedByteArray) -> void:
	set_deferred("_probe_data", data)

func _probe_off(why: String) -> void:
	_probe_on = false
	_sun_target = 1.0
	print("Sprite: shade probe off (%s): sun_vis stays 1" % why)

## Points of the rider the shade is measured at (world) and their weights: helmet, chest, back, hip, both hubs.
func _probe_points() -> Array:
	var out: Array = []
	var k := target.scale.y
	var up := target.global_transform.basis.y.normalized()
	var top = _helmet_top()
	if top is Vector3:
		out.append([(top as Vector3) - up * 0.08 * k, 1.0])
	var bk = target.get("bike")
	if bk is Node3D and target._j.has("chest") and target._j.has("hip"):
		var g := (bk as Node3D).global_transform
		var ch: Vector3 = g * (target._j["chest"] as Vector3)
		var hp: Vector3 = g * (target._j["hip"] as Vector3)
		out.append([ch, 1.0])
		out.append([(ch + hp) * 0.5, 1.0])
		out.append([hp, 1.0])
	else:
		for h in [1.3, 1.1, 0.95]:
			out.append([target.global_position + up * float(h) * k, 1.0])
	for e in _wheels:
		var par := e["parent"] as Node3D
		if par != null and is_instance_valid(par) and par.is_inside_tree():
			out.append([par.global_transform * (e["hub"] as Vector3), 0.5])
	return out

## Point the probe camera back down the sun's direction at the rider and draw it (read next frame).
func _probe_render() -> void:
	var sun: DirectionalLight3D = sky.sun if sky != null else null
	if sun == null or not sun.is_visible_in_tree() or not sun.shadow_enabled or sun.light_energy <= 0.0:
		_sun_target = 1.0         # (no sun shadows in the world: nothing to be in the shade of)
		return
	var to_sun := sun.global_transform.basis.z.normalized()    # (sky_env: the light's +Z points at the sun)
	var pts := _probe_points()
	if pts.is_empty():
		return
	var c := Vector3.ZERO
	for p in pts:
		c += p[0] as Vector3
	c /= float(pts.size())
	var up := Vector3.UP if absf(to_sun.y) < 0.98 else Vector3.FORWARD
	scam_probe.cull_mask = (cam.cull_mask & ~(LAYER | POST_LAYER | ID_LAYER)) | PROBE_LAYER
	scam_probe.global_transform = Transform3D(Basis.looking_at(-to_sun, up), c + to_sun * PROBE_REACH)
	_probe_pts.clear()
	for p in pts:
		var q: Vector3 = p[0]
		_probe_pts.append([scam_probe.unproject_position(q), PROBE_REACH - (q - c).dot(to_sun), float(p[1])])
	vp_probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	_probe_state = 1

## The probe picture's bytes (RGBA8, row by row): each point's share of its 3 x 3 window with nothing nearer the
## sun than the point, weighted -> the target sun_vis.
func _probe_read(data: PackedByteArray) -> void:
	var w := PROBE_PX
	if data.size() < w * w * 4:
		_probe_off("probe picture of %d bytes" % data.size())
		return
	var near := scam_probe.near
	var far := scam_probe.far
	var tot := 0.0
	var wsum := 0.0
	for p in _probe_pts:
		var px: Vector2 = p[0]
		var z: float = p[1]
		var cx := int(floor(px.x))
		var cy := int(floor(px.y))
		var lit := 0.0
		var cnt := 0.0
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var x := cx + dx
				var y := cy + dy
				if x < 0 or y < 0 or x >= w or y >= w:
					continue
				var i := (y * w + x) * 4
				var dep := 0.0                   # (nothing drawn there, or a stray byte: the far plane)
				if data[i] >= 16:
					dep = (float(data[i] - 16) + (float(maxi(data[i + 1] - 16, 0)) + 0.5) / 239.0) / 239.0
				var zs := far - dep * (far - near)    # reversed Z, orthographic: linear
				lit += 1.0 if zs >= z - PROBE_EPS else 0.0
				cnt += 1.0
		if cnt > 0.0:
			tot += float(p[2]) * lit / cnt
			wsum += float(p[2])
	_sun_target = tot / wsum if wsum > 0.0 else 1.0

## Night (fix plan sprite 1): the strongest street lamp / bike lamp at the rider's chest -> _local_c (linear colour
## x strength, 1 = the day's sun on screen) and _local_d (towards it, world). Godot's own light fall-off.
func _local_light(centre: Vector3) -> void:
	_local_c = Vector3.ZERO
	_best_lamp = null
	if _lights_t >= LIGHTS_EVERY or _lights.is_empty():
		_lights_t = 0.0
		_lights.clear()
		var p := get_parent()
		var f = p.get("furniture") if p != null else null
		if f is Node and f.get("_lamps") is Array:
			for l in f.get("_lamps"):
				if l is Light3D and is_instance_valid(l):
					_lights.append(l)
		var vo = p.get("velodrome_outdoor") if p != null else null
		if vo is Node and vo.get("_lamps") is Array:
			for l in vo.get("_lamps"):
				if l is Light3D and is_instance_valid(l):
					_lights.append(l)
		var bl = p.get("bike_lamps") if p != null else null
		if bl is Node:
			for l in (bl as Node).get_children():
				if l is SpotLight3D or l is OmniLight3D:
					_lights.append(l)
	var at := centre + target.global_transform.basis.y.normalized() * 0.25 * target.scale.y   # (the chest)
	var best := 0.0
	var best_l: Light3D = null
	for l0 in _lights:
		if not is_instance_valid(l0):
			continue
		var l := l0 as Light3D
		if l.light_energy <= 0.0 or not l.is_visible_in_tree():
			continue
		var lp := l.global_position
		var rel := at - lp
		var dist := rel.length()
		var rng := (l as SpotLight3D).spot_range if l is SpotLight3D else (l as OmniLight3D).omni_range
		if dist >= rng or dist < 1e-3:
			continue
		var dec := (l as SpotLight3D).spot_attenuation if l is SpotLight3D else (l as OmniLight3D).omni_attenuation
		var nd := pow(dist / rng, 4.0)
		var att := pow(maxf(1.0 - nd, 0.0), 2.0) * pow(dist, -dec)
		if l is SpotLight3D:
			var sl := l as SpotLight3D
			var scos := rel.dot(-l.global_transform.basis.z.normalized()) / dist
			var cut := cos(deg_to_rad(sl.spot_angle))
			if scos <= cut:
				continue
			att *= 1.0 - pow((1.0 - scos) / (1.0 - cut), sl.spot_angle_attenuation)
		if l.distance_fade_enabled:
			var dc := (lp - cam.global_position).length()
			att *= clampf(1.0 - (dc - l.distance_fade_begin) / maxf(l.distance_fade_length, 0.01), 0.0, 1.0)
		var s := l.light_energy * att
		if s > best:
			best = s
			best_l = l
	_best_lamp = best_l
	_best_lamp_s = best
	if best_l == null:
		return
	var ex := 1.0
	if sky != null and sky.env != null:
		ex = sky.env.tonemap_exposure
	var cat := cam.attributes as CameraAttributesPractical
	if cat != null:
		ex *= cat.exposure_multiplier
	var lc := best_l.light_color.srgb_to_linear()
	var top := maxf(maxf(lc.r, lc.g), maxf(lc.b, 1e-3))
	var k := minf(best * ex / LOCAL_REF, LOCAL_MAX)
	_local_c = Vector3(lc.r, lc.g, lc.b) / top * k
	_local_d = (best_l.global_position - at).normalized()

## main.gd's glowing lamp boxes (children of its bike_lamps) are hidden from the game's camera: the quad, drawn
## nearer, covered them anyway. The display paints them as pixel art instead (_lamp_uniforms).
func _hide_lamp_boxes() -> void:
	if not _lamp_meshes.is_empty():
		return
	var bl = get_parent().get("bike_lamps") if get_parent() != null else null
	if not (bl is Node3D):
		return
	for mi in (bl as Node3D).get_children():
		if mi is MeshInstance3D and (mi as MeshInstance3D).mesh != null:
			var m := mi as MeshInstance3D
			var mat := m.material_override as StandardMaterial3D
			if mat == null or not mat.emission_enabled:
				continue
			var col := mat.albedo_color
			m.visible = false
			# (the front lamp sits ahead of the rider: -Z)
			_lamp_meshes.append([m, col.srgb_to_linear(), m.position.z < 0.0])

## The lamps of the picture just rendered, for the display: each box's art pixels (rounded projected corners) and
## colour, or off (the lamps are off by day; a lamp shows only from its own side).
func _lamp_uniforms() -> Dictionary:
	var rects := PackedVector4Array([Vector4(0, 0, -1, -1), Vector4(0, 0, -1, -1)])
	var cols := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
	var bl = get_parent().get("bike_lamps") if get_parent() != null else null
	var on: bool = bl is Node3D and (bl as Node3D).is_visible_in_tree()
	var i := 0
	for e in _lamp_meshes:
		var m := e[0] as MeshInstance3D
		if i >= 2 or not on or m == null or not is_instance_valid(m) or not m.is_inside_tree():
			continue
		var g := m.global_transform
		var face := g.basis.z.normalized() * (-1.0 if e[2] else 1.0)
		if (cam.global_position - g.origin).normalized().dot(face) < -0.15:
			i += 1
			continue
		var sz := m.mesh.get_aabb().size * 0.5
		var lo := Vector2(1e9, 1e9)
		var hi := Vector2(-1e9, -1e9)
		for cx in [-1.0, 1.0]:
			for cy in [-1.0, 1.0]:
				for cz in [-1.0, 1.0]:
					var q := scam.unproject_position(g * Vector3(sz.x * float(cx), sz.y * float(cy), sz.z * float(cz))) * 0.5
					lo = lo.min(q)
					hi = hi.max(q)
		var x0 := roundf(lo.x)
		var y0 := roundf(lo.y)
		rects[i] = Vector4(x0, y0, maxf(roundf(hi.x), x0 + 1.0), maxf(roundf(hi.y), y0 + 1.0))
		var lc: Color = e[1]
		cols[i] = Vector3(lc.r, lc.g, lc.b)
		i += 1
	return {"lamp_rect": rects, "lamp_col": cols}

## The frame's size in real pixels. The window's own size: with the canvas stretched, the root viewport's
## get_texture().get_size() reported 1334 x 750 for a 1600 x 900 window (its screenshot was 1600 x 900), so
## the sprite came out 2.4 px per art pixel. (Inside a SubViewport: that viewport's size.)
func _real_size() -> Vector2:
	var v := get_viewport()
	if v is Window:
		return Vector2((v as Window).size)
	return Vector2((v as SubViewport).size) if v is SubViewport else v.get_visible_rect().size

## Pass 1's per-render uniforms (spec B.4 step 6).
func _uniforms(m: ShaderMaterial, v: SubViewport) -> void:
	var inv := _b_r.inverse()
	var sun_dir := Vector3(-0.3, 0.5, 0.4).normalized()
	var lc := Color(1, 1, 1)
	var night := 0.0
	if sky != null and sky.sun != null:
		# sky_env.gd points the light's -Z away from the sun, so +Z points at it
		sun_dir = inv * sky.sun.global_transform.basis.z.normalized()
		lc = sky.sun.light_color
		night = sky.night_k
	else:
		sun_dir = inv * (cam.global_transform.basis * sun_dir)
	var top := maxf(maxf(lc.r, lc.g), maxf(lc.b, 1e-3))
	m.set_shader_parameter("bands", bands)
	# crisp: pass 1 (cel_cyclist_post.gdshader, POST_PATH) draws per art pixel with ink lines; cell_m = metres per
	# art pixel (its line thresholds). (ink_outline / crisp_shade belong to sprite_rider_post.gdshader, which no
	# script loads any more: kept for it.)
	m.set_shader_parameter("crisp", crisp)
	m.set_shader_parameter("cell_m", 1.0 / maxf(_art_r, 1.0))
	m.set_shader_parameter("ink_outline", crisp)
	m.set_shader_parameter("crisp_shade", crisp)
	m.set_shader_parameter("size_px", v.size)
	m.set_shader_parameter("zmap", Vector2(-scam.far, -scam.near))
	m.set_shader_parameter("sun_view", sun_dir.normalized())
	m.set_shader_parameter("up_view", (inv * Vector3.UP).normalized())
	m.set_shader_parameter("light_col", Vector3(lc.r, lc.g, lc.b) / top)
	m.set_shader_parameter("night", night)
	# shade and local light (fix plan sprite 1; pass 1 declares these with neutral defaults)
	m.set_shader_parameter("sun_vis", sun_vis)
	m.set_shader_parameter("local_col", _local_c)
	m.set_shader_parameter("local_view", (inv * _local_d).normalized())
	var cps := PackedVector2Array([Vector2(-1e4, -1e4), Vector2(-1e4, -1e4)])
	var cam_v := scam if v == vp else scam_id
	var i := 0
	for p in _contacts():
		if i < 2:
			cps[i] = cam_v.unproject_position(p)
		i += 1
	m.set_shader_parameter("contact_px", cps)
	# the drawn wheels' insides (the spoke area) as ellipses on the sprite: pass 1 draws no outline in them, so
	# spokes, hub and the frame seen through a wheel aren't ringed in dark (B.6). Per wheel: the hub (px) and
	# the inverse of the 2 x 2 map from the disc (inner rim = radius 1) to sprite pixels; 0 = edge-on / none.
	var wc := PackedVector2Array([Vector2(-1e4, -1e4), Vector2(-1e4, -1e4)])
	var wm := PackedVector4Array([Vector4.ZERO, Vector4.ZERO])
	var j := 0
	for sw in _sw:
		var h := sw["holder"] as Node3D
		if j >= 2 or h == null or not is_instance_valid(h) or not h.is_inside_tree():
			continue
		var g := h.global_transform
		var ri: float = sw["r_in"]
		var c0 := cam_v.unproject_position(g.origin)
		var pu := cam_v.unproject_position(g * Vector3(0, ri, 0)) - c0
		var pv := cam_v.unproject_position(g * Vector3(0, 0, ri)) - c0
		var det := pu.x * pv.y - pu.y * pv.x
		if absf(det) > 4.0:
			wc[j] = c0
			wm[j] = Vector4(pv.y, -pv.x, -pu.y, pu.x) / det
		j += 1
	m.set_shader_parameter("wheel_px", wc)
	m.set_shader_parameter("wheel_inv", wm)
	m.set_shader_parameter("key_side", 0.30 if Settings.plain_rider() else -0.25)
	m.set_shader_parameter("shine", _shine)
	m.set_shader_parameter("rim_light", _rim)
	var kc := _kit_colours()
	m.set_shader_parameter("kit_lab", kc[0])
	m.set_shader_parameter("ramp_mod", kc[1])

## Where each tyre meets the road (world), rear first: the hub, one radius down the leaning frame's up (the
## rear wheel's parent: the front wheel's own parent tips back with the steering axis, ~18 deg, which put its
## contact 4 px behind the tyre side-on).
func _contacts() -> Array:
	var out: Array = []
	var up := Vector3.ZERO
	for e in _wheels:
		var par := e["parent"] as Node3D
		if par == null or not is_instance_valid(par) or not par.is_inside_tree():
			continue
		var g := par.global_transform
		if up == Vector3.ZERO:
			up = g.basis.y.normalized()
		out.append(g * (e["hub"] as Vector3) - up * float(e["radius"]) * g.basis.y.length())
	return out

## B.8: how far nearer the quad is drawn, so the road doesn't cut the tyres: enough to bring both contact
## points and the back of the rear tyre (at hub height) in front of the quad's plane, 0.1-0.8 m.
func _pull(c: Vector3, fwd: Vector3) -> float:
	var pts := _contacts()
	if not _wheels.is_empty():
		var e: Dictionary = _wheels[0]
		var par := e["parent"] as Node3D
		if par != null and is_instance_valid(par) and par.is_inside_tree():
			var g := par.global_transform
			pts.append(g * (e["hub"] as Vector3) + target.global_transform.basis.z.normalized() * float(e["radius"]) * g.basis.y.length())
	var lo := 0.0
	for p in pts:
		lo = minf(lo, ((p as Vector3) - c).dot(fwd))
	return clampf(0.1 - lo, 0.1, 0.8)

## Where the rider and bike are on the main camera's screen: (top, bottom) as shares of the frame height, or
## (-1, -1). From the tyres (bottoms, tops, fronts, backs) and the helmet's top; main.gd puts the tilt-shift's
## sharp band round it (spec A.8 / B.8, criterion 32: no blur on the wheels). Call it after the camera has
## moved this frame.
func figure_rect() -> Vector2:
	if target == null or cam == null or not is_instance_valid(target) or not target.visible or not target.is_inside_tree():
		return Vector2(-1, -1)
	var k := target.scale.y
	var up := target.global_transform.basis.y.normalized()
	var fwd := -target.global_transform.basis.z.normalized()
	var pts: Array = []
	for e in _wheels:
		var par := e["parent"] as Node3D
		if par == null or not is_instance_valid(par) or not par.is_inside_tree():
			continue
		var g := par.global_transform
		var hub: Vector3 = g * (e["hub"] as Vector3)
		var r := float(e["radius"]) * g.basis.y.length()
		for o in [up, -up, fwd, -fwd]:
			pts.append(hub + (o as Vector3) * r)
	var top = _helmet_top()
	if top is Vector3:
		pts.append(top + up * 0.03 * k)
	else:
		var bk = target.get("bike")
		if bk is Node3D and target._j.has("head"):
			# the head joint (bike space) and the grown helmet above it (~0.22 m up in chase at x1.38)
			var hs := float(target.get("hd_head")) / 1.38 if target.get("hd_head") != null else 1.0
			pts.append((bk as Node3D).global_transform * (target._j["head"] as Vector3) + up * (0.25 * hs + 0.04) * k)
		else:
			pts.append(target.global_position + up * 1.9 * k)
	var vh := maxf(get_viewport().get_visible_rect().size.y, 1.0)
	var lo := 1e9
	var hi := -1e9
	for p in pts:
		if cam.is_position_behind(p):
			return Vector2(-1, -1)
		var y := cam.unproject_position(p).y / vh
		lo = minf(lo, y)
		hi = maxf(hi, y)
	_rect = Vector2(lo, hi)
	return _rect

## The top of the helmet as posed this frame (world), or null: the rest body's highest point (the helmet's
## crown, from the mesh's bounds) above the head joint, carried by the head bone's pose. The rigged body's
## skeleton is flat - each bone's pose takes a rest-space point straight to its posed place - and the pose
## includes the sprite's chibi head scale (rider.gd hd_head), so this follows tuck, standing, stopping and any
## head size. (figure_rect used a fixed 0.25 m over the head joint, measured once in the chase riding pose.)
## Held still the crown is the head's top point; pitched by a it sits up to r (1 - cos a) under the true top,
## ~2 cm at 30 deg: figure_rect adds 3 cm.
var _crown := Vector3.INF       # rest-space crown, measured once per body
var _crown_mesh: Mesh = null
func _helmet_top():
	if target.garage_pair != null:
		return target.garage_pair.crown()
	var sk = target.get("_skel")
	var mi = target.get("_body_mi")
	var rest = target.get("_rest")
	if not (sk is Skeleton3D) or not (mi is MeshInstance3D) or not (rest is Dictionary) or not (rest as Dictionary).has("head_p"):
		return null
	var skel := sk as Skeleton3D
	var hb := skel.find_bone("head")
	var m := (mi as MeshInstance3D).mesh
	if hb < 0 or m == null or not skel.is_inside_tree():
		return null
	if m != _crown_mesh:
		_crown_mesh = m
		var hp: Vector3 = rest["head_p"]
		_crown = Vector3(hp.x, m.get_aabb().end.y, hp.z)
	return skel.global_transform * (skel.get_bone_global_pose(hb) * _crown)

## What decides the pose for the render triggers: standing, stopped, tuck, drops (quarters), lean in 4 deg
## steps, steering in 2 deg steps.
func _pose_key() -> Array:
	var p: Dictionary = target._pos
	var steer := 0.0
	if target._sb.has("steering"):
		steer = -float((target._sb["steering"] as Node3D).rotation.y)
	elif target.steer_node != null and is_instance_valid(target.steer_node):
		var q := target.steer_node.basis.get_rotation_quaternion()
		if q.get_angle() > 1e-4:
			steer = q.get_angle() * signf(q.get_axis().dot(target.steer_axis))
	return [roundi(float(p["stand"]) * 4.0), roundi(target._stop * 4.0), roundi(float(p["tuck"]) * 4.0),
		roundi(float(p["drops"]) * 4.0), roundi(rad_to_deg(target._lean) / 1.5), roundi(rad_to_deg(steer) / 2.0)]

## B.4 / B.7: the Garage colours per piece id as OKLab (ids 1 jersey, 2 shorts, 3 socks, 4 shoes, 5 helmet,
## 6 skin, 7 gloves, 8 lens, 9 glasses frame, 10 straps, 11 sole, 14 frame paint, 15 hair), and per id a ramp
## change: shoes the same
## colour as the socks (within OKLab 0.05) are drawn 10% darker and 4 deg cooler, so the two read apart.
func _kit_colours() -> Array:
	var cols := []
	cols.resize(16)
	cols.fill(OWN_WHITE)
	cols[1] = Rider.JERSEYS.get(Settings.jersey_color, OWN_JERSEY)
	cols[2] = OWN_SHORTS if Settings.shorts_color == "black" else Rider.KIT_COLOURS.get(Settings.shorts_color, OWN_SHORTS)
	cols[3] = OWN_WHITE if Settings.sock_color == "white" else Rider.KIT_COLOURS.get(Settings.sock_color, OWN_WHITE)
	cols[4] = OWN_WHITE if Settings.shoe_color == "white" else Rider.KIT_COLOURS.get(Settings.shoe_color, OWN_WHITE)
	cols[5] = Rider.JERSEYS.get(Settings.helmet_color, OWN_WHITE)
	cols[6] = Rider.SKINS.get(Settings.skin_tone, Rider.SKINS["medium"])
	cols[7] = GLOVES
	cols[8] = Rider.LENSES.get(Settings.glasses, OWN_LENS)
	cols[9] = Rider.KIT_COLOURS.get(Settings.glasses_frame, Rider.KIT_COLOURS["black"])
	cols[10] = STRAPS
	cols[11] = STRAPS
	cols[14] = _frame_paint()
	cols[15] = HAIR
	var labs := PackedVector3Array()
	var mods := PackedVector2Array()
	for col in cols:
		labs.append(oklab(col))
		mods.append(Vector2(1, 0))
	if labs[4].distance_to(labs[3]) < 0.05:
		mods[4] = Vector2(0.90, 4.0)
	return [labs, mods]

## Id 14: the bike's frame paint (sRGB): the Garage frame colour when one is chosen, else the paint the bike's own
## data names (a scene bike's card "paint.ref", a model bike's measured paint_ref), else a dark grey.
func _frame_paint() -> Color:
	if Rider.KIT_COLOURS.has(Rider.frame_colour_name()):
		return Rider.KIT_COLOURS[Rider.frame_colour_name()]
	var d = target.get("_bike_data") if target != null else null
	if d is Dictionary:
		if (d as Dictionary).get("paint_ref") is Color:
			return d["paint_ref"]
		var card = (d as Dictionary).get("card")
		if card is Dictionary and (card as Dictionary).get("paint") is Dictionary:
			var ref = card["paint"].get("ref")
			if ref is Array and (ref as Array).size() >= 3:
				return Color(float(ref[0]), float(ref[1]), float(ref[2]))
	return FRAME_PAINT

static func _lin(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

## sRGB colour -> OKLab (Björn Ottosson's matrices; the shader has the same).
static func oklab(c: Color) -> Vector3:
	var r := _lin(c.r)
	var g := _lin(c.g)
	var b := _lin(c.b)
	var l := pow(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b, 1.0 / 3.0)
	var m := pow(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b, 1.0 / 3.0)
	var s := pow(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b, 1.0 / 3.0)
	return Vector3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
		1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
		0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)

## --sprite-dump: the picture and its ID sidecar of the render made last frame (1 pixel per art pixel,
## before key_gain and the world's tone curve).
## Frame after the render: the ID sidecar's clean-up (it needs vp's and vp_id's finished pictures); the frame
## after that: save the cleaned picture (what the display shows), its cleaned sidecar, and pass 1's own picture in
## raw/ (to see what pass 1b changed).
func _save_dump() -> void:
	if _dump_stage == 0:
		_dump_stage = 1
		vp_id.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_clean_now(vp_id_clean)
		return
	_dump_wait = false
	vp_id_clean.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var stem := _dump_dir.path_join("f%02d" % _dump_n)
	vp_clean.get_texture().get_image().save_png(stem + ".png")
	vp_id_clean.get_texture().get_image().save_png(stem + "_id.png")
	vp.get_texture().get_image().save_png(_dump_dir.path_join("raw").path_join("f%02d.png" % _dump_n))
	vp_id.get_texture().get_image().save_png(_dump_dir.path_join("raw").path_join("f%02d_id.png" % _dump_n))
	_dump_cd.append(snappedf(rad_to_deg(target._cd), 0.1))
	_dump_n += 1
	if _dump_n == _dump_max:
		var meta := {"n": _n, "px": _px, "art_ppm": _art_r, "bands": bands, "depth": _d_r,
			"camera": int(cam.get("mode")) if cam.get("mode") != null else -1, "crank_steps": CRANK_STEPS,
			"boost": _boost, "sun_vis": sun_vis, "local_col": [_local_c.x, _local_c.y, _local_c.z],
			"figure_rect": [_rect.x, _rect.y], "cranks": _dump_cd}
		var f := FileAccess.open(_dump_dir.path_join("sprite_dump.json"), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(meta, " "))
		print("Sprite dump: 24 frames in %s" % _dump_dir)

func _report(dt: float, d: float, art: float) -> void:
	_report_t += dt
	if not _said and _renders > 0:
		_said = true
		print("Sprite: n %d real px per art px (frame %s real, %s logical), %d x %d art px, %.1f art px per metre at %.2f m"
			% [_n, str(_real_size()), str(get_viewport().get_visible_rect().size), _px, _px, art, d])
	if _report_t >= 5.0:
		print("Sprite: %.1f renders a second, n %d, %d art px, %.1f art px per metre, pull %.2f m, sun (view) %s, figure %.3f-%.3f of the height, wheels %.1f m/s, sun_vis %.2f (probe %.2f), local light %s, boost %.2f, origin %s"
			% [_renders / _report_t, _n, _px, art, float(mat.get_shader_parameter("pull")),
			str(post_mat.get_shader_parameter("sun_view")), _rect.x, _rect.y, _wheel_v, sun_vis, _sun_target,
			str(_local_c), _boost, str(_origin)])
		_report_t = 0.0
		_renders = 0

## --sprite-calib: CALIB_N x CALIB_N patches of known linear values (what the display writes into the world's
## picture): 24 greys 0.002-2.0 (log steps), a 6 x 6 x 6 cube 1.6 x u^2.2 (u 0, 0.2 .. 1), the rest 0.2 grey.
## Order 2 = the same patches reversed (their neighbours change: tells glow spill from the patch's own value).
## Order 3 = TARGETS for the display's compensation (sprite_rider.gdshader to_scene): 24 greys and a 6 x 6 x 6
## cube of sRGB levels 0, 0.2 .. 1 (stored linear); on screen each should read back as that sRGB colour.
const CALIB_N := 16
func _calib_chart(order: int) -> ImageTexture:
	var vals: Array = []
	if order == 3:
		for i in 24:
			var v := _lin(i / 23.0)
			vals.append(Color(v, v, v))
		for r in 6:
			for g in 6:
				for bb in 6:
					vals.append(Color(_lin(r / 5.0), _lin(g / 5.0), _lin(bb / 5.0)))
	else:
		for i in 24:
			vals.append(Color(1, 1, 1) * 0.002 * pow(1000.0, i / 23.0))
		for r in 6:
			for g in 6:
				for bb in 6:
					vals.append(Color(1.6 * pow(r / 5.0, 2.2), 1.6 * pow(g / 5.0, 2.2), 1.6 * pow(bb / 5.0, 2.2)))
	while vals.size() < CALIB_N * CALIB_N:
		vals.append(Color(0.2, 0.2, 0.2))
	if order == 2:
		vals.reverse()
	var im := Image.create(CALIB_N, CALIB_N, false, Image.FORMAT_RGBF)
	for i in vals.size():
		im.set_pixel(i % CALIB_N, i / CALIB_N, vals[i])
	return ImageTexture.create_from_image(im)

## The world's picture chain that the display undoes (sprite_rider.gdshader `comp`), from the live settings:
## exposure (and the camera's multiplier), AgX's two settings turned into the allenwp curve's numbers as Godot
## 4.7 does it (toe a so the curve passes CROSS -> CROSS, the slope there, w so `white` maps to 1), contrast and
## saturation, and the retro filter's tint. Off when the tone curve isn't AgX (nothing else is undone).
func _scene_chain() -> void:
	var env: Environment = sky.env if sky != null else null
	var on := comp and env != null and env.tonemap_mode == Environment.TONE_MAPPER_AGX
	mat.set_shader_parameter("comp", on)
	if not on:
		return
	var e := env.tonemap_exposure
	var at := cam.attributes as CameraAttributesPractical
	if at != null:
		e *= at.exposure_multiplier
	var c := env.tonemap_agx_contrast
	var a := (1.0 / AGX_CROSS - 1.0) * pow(AGX_CROSS, c)
	var den := pow(AGX_CROSS, c) + a
	var k := c * pow(AGX_CROSS, c - 1.0) * a / (den * den)
	var w := k * pow(env.tonemap_agx_white - AGX_CROSS, 2.0) / (1.0 - AGX_CROSS)
	mat.set_shader_parameter("exposure", e)
	mat.set_shader_parameter("agx", Vector4(c, a, k, w))
	mat.set_shader_parameter("con", env.adjustment_contrast if env.adjustment_enabled else 1.0)
	mat.set_shader_parameter("sat", env.adjustment_saturation if env.adjustment_enabled else 1.0)
	# (the bloom round the rider follows the light: little at night)
	mat.set_shader_parameter("glow_est", GLOW_EST * (1.0 - 0.8 * (sky.night_k if sky != null else 0.0)))
	var tint := Vector3.ONE
	var r = get_parent().get("retro") if get_parent() != null else null
	if r is CanvasLayer and (r as CanvasLayer).visible and (r as CanvasLayer).get_child_count() > 0:
		var rm := ((r as CanvasLayer).get_child(0) as CanvasItem).material as ShaderMaterial
		if rm != null and rm.get_shader_parameter("tint") is Vector3:
			tint = rm.get_shader_parameter("tint")
	mat.set_shader_parameter("tint", tint)

## The smooth look's sprite viewport (see the top of this file): HDR (linear scene light, nothing clamped), no
## lamp shadow atlas (the lamps still light the rider; their shadows inside the rider aren't worth a shadow pass a
## frame), drawn only when _smooth asks; the camera sees the rider's layer alone, lit (no debug draw, no pass 1).
func _setup_smooth(args: Dictionary) -> void:
	vp.use_hdr_2d = true
	vp.positional_shadow_atlas_size = 0
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)   # (its cost, in the 5 s line)
	scam.cull_mask = LAYER
	_lines = maxf(float(str(args.get("sprite-lines", str(ART_LINES_SMOOTH)))), 60.0)
	_ss = clampi(int(str(args.get("sprite-ss", str(SS_SMOOTH)))), 1, 4)
	_ppm_world = maxf(float(str(args.get("ppm", "24"))), 1.0)
	_key_k = maxf(float(str(args.get("sprite-key", "1.0"))), 0.0)
	# soft occlusion in the folds (under the arms, between the legs, under the helmet's rim): the gentle dark that
	# gives the figure its form (the world has none in HD-2D: on the texels it made halos); --sprite-ao=0 off
	var ao := float(str(args.get("sprite-ao", str(SPRITE_AO))))
	if ao > 0.0:
		var e := scam.environment
		e.ssao_enabled = true
		e.ssao_radius = 0.22
		e.ssao_intensity = ao
		e.ssao_power = 1.5
		e.ssao_detail = 0.5
		e.ssao_horizon = 0.06
		e.ssao_sharpness = 0.98
		e.ssao_light_affect = 0.15
		e.ssao_ao_channel_affect = 0.0

## The smooth look, once a frame: the art pixel size, the quad on the screen's pixel grid, the sprite camera along
## the real ray to the rider, its light and ambient brought up to date, and a render of this frame's pose.
func _smooth(dt: float) -> void:
	_report_t += dt
	_lights_t += dt
	if not _shown():
		return
	var live := _live()
	_lamps_to_layer()
	var k := target.scale.y
	var centre := target.global_position + target.global_transform.basis.y.normalized() * 0.92 * k
	if live:
		_probe_step(dt)
	var b := cam.global_transform.basis.orthonormalized()
	var fwd := -b.z
	var d := maxf((centre - cam.global_position).dot(fwd), 0.5)
	var real := _real_size()
	var logical := get_viewport().get_visible_rect().size
	var ppm := real.y / (2.0 * tan(deg_to_rad(cam.fov) * 0.5) * d)    # real px per metre at the rider
	# the art pixel: the world's texel on screen at the rider's distance, between 1 real px and real / lines
	var lines := art_lines_override if art_lines_override > 0.0 else _lines
	var n_max := maxi(1, int(floor(real.y / lines + 0.5)))
	var texel := ppm / _ppm_world
	var n := clampi(int(floor(texel + 0.5)), 1, n_max)
	if _n > 0 and n != _n and _n <= n_max and absf(texel - float(_n)) < N_HYST:
		n = _n
	var art := ppm / float(n)
	var want := clampi(int(ceil(SPAN * art)), PX_MIN, PX_MAX_SMOOTH)
	if _px == 0 or absi(want - _px) > PX_HYST or n != _n:
		_px = want
		_n = n
	# the quad: PX x n real pixels, square to the camera, its corner on a whole real pixel (as the chunky sprite)
	var w := float(_px * n) / ppm
	var tl := centre - b.x * (w * 0.5) + b.y * (w * 0.5)
	var rs := real / logical
	var c := centre
	var ahead := (tl - cam.global_position).dot(fwd) > 0.05
	var sp := cam.unproject_position(tl) * rs if ahead else _origin
	_origin = sp
	if ahead and (centre - cam.global_position).dot(fwd) > 1.0:
		var off := sp.round() - sp
		c += b.x * (off.x / ppm) - b.y * (off.y / ppm)
		_origin = sp.round()
	quad.global_transform = Transform3D(Basis(b.x * w, b.y * w, b.z), c)
	mat.set_shader_parameter("pull", _pull(c, fwd))
	mat.set_shader_parameter("origin_px", _origin)
	mat.set_shader_parameter("n_px", float(n) if ahead else 0.0)
	mat.set_shader_parameter("quad_art", float(_px))
	mat.set_shader_parameter("screen_px", real)
	# the sprite camera looks along the real ray from the game's camera to the rider (fix round 2), every frame
	var rb := b
	var ray := centre - cam.global_position
	if ray.length() > 0.1 and absf(ray.normalized().dot(b.y)) < 0.99:
		rb = Basis.looking_at(ray, b.y)
	_b_r = rb
	_art_r = art
	_d_r = d
	vp.size = Vector2i(_px * _ss, _px * _ss)
	scam.size = float(_px) / art
	scam.global_transform = Transform3D(rb, centre + rb.z * CAM_OUT)
	_layers(target)          # (the Rider makes new parts when its look changes)
	_sun_sync()
	_lamp_sync(centre)
	_env_sync()
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_renders += 1
	if not _said:
		_said = true
		print("Sprite (smooth): n %d real px per art px (frame %s real; world texel %.1f px, at most %d), %d x %d art px x %d samples, %.1f art px per metre at %.2f m"
			% [n, str(real), texel, n_max, _px, _px, _ss, art, d])
	if _report_t >= 5.0:
		var vrid := vp.get_viewport_rid()
		print("Sprite (smooth): %.1f renders a second, n %d (world texel %.1f px), %d art px, %.1f art px per metre, pull %.2f m, figure %.3f-%.3f of the height, sun_vis %.2f (probe %.2f), sprite render GPU %.2f ms CPU %.2f ms"
			% [_renders / _report_t, n, texel, _px, art, float(mat.get_shader_parameter("pull")), _rect.x, _rect.y, sun_vis, _sun_target,
			RenderingServer.viewport_get_measured_render_time_gpu(vrid), RenderingServer.viewport_get_measured_render_time_cpu(vrid)])
		_report_t = 0.0
		_renders = 0

## False while the viewport this sprite draws into is hidden (the Garage's preview stays built during a ride: its
## sprite would render every frame for nobody).
func _shown() -> bool:
	var v := get_viewport()
	if v is SubViewport:
		if (v as SubViewport).render_target_update_mode == SubViewport.UPDATE_DISABLED:
			return false
		var p := v.get_parent()
		if p is CanvasItem and not (p as CanvasItem).is_visible_in_tree():
			return false
	return true

## The rider's lights. Godot culls LIGHTS with the camera's cull mask too (a light's own `layers` against it): the
## sprite camera sees layer 12 alone, so the scene's sun, the street lamps and the Garage's lights (all on layer 1)
## never reach it. Each gets a copy on layer 12 that lights layer 12 only (light_cull_mask) - which also means the
## game's camera never has to consider them:
## - RiderSun: the scene's sun (or the moon: sky_env's one light), its strength times the shade probe (sun_vis), so
##   tree shade darkens the rider. No shadows: the directional shadow atlas is shared between shadowed directional
##   lights (a second one would halve the world's); the rider's own self-shadowing is the price.
## - in the Garage (no SkyEnv): a copy of each directional light of its world (key and rim).
## - at night: a copy of the strongest street / bike lamp at the rider (_local_light finds it), no shadows.
## The originals lose layer 12 from their light_cull_mask (put back in _exit_tree), so nothing lights it twice.
var _light_pairs: Array = []    # [source DirectionalLight3D, its copy, is the scene's sun]
var _masked: Array = []         # the sources whose light_cull_mask lost layer 12
var _lamp_copy: Light3D = null
var _best_lamp: Light3D = null  # _local_light's strongest lamp this frame (or null)
var _best_lamp_s := 0.0         # its light at the rider's chest (energy x fall-off)

func _sun_sync() -> void:
	if _light_pairs.is_empty():
		var srcs: Array = []
		if sky != null:
			if sky.sun != null:
				srcs.append(sky.sun)
		else:
			for n in get_viewport().get_children():
				if n is DirectionalLight3D:
					srcs.append(n)
		for src in srcs:
			var cp := DirectionalLight3D.new()
			cp.name = "RiderSun"
			cp.layers = LAYER
			cp.light_cull_mask = LAYER
			cp.shadow_enabled = false
			cp.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY      # (no second sun in the sky)
			cp.light_volumetric_fog_energy = 0.0
			add_child(cp)
			_light_pairs.append([src, cp, sky != null])
	for pr in _light_pairs:
		var src := pr[0] as DirectionalLight3D
		var cp := pr[1] as DirectionalLight3D
		if src == null or not is_instance_valid(src):
			cp.visible = false
			continue
		if (src.light_cull_mask & LAYER) != 0:
			src.light_cull_mask &= ~LAYER
			_masked.append(src)
		var k := lerpf(SHADE_SUN, 1.0, clampf(sun_vis, 0.0, 1.0)) * _key_k if pr[2] else 1.0
		cp.global_transform = src.global_transform
		cp.light_color = src.light_color
		cp.light_energy = src.light_energy * k
		cp.light_indirect_energy = src.light_indirect_energy
		cp.light_specular = src.light_specular
		cp.light_angular_distance = src.light_angular_distance
		cp.visible = src.is_visible_in_tree()
		if pr[2]:
			_rider_sun = cp

## Night: the strongest lamp at the rider, copied onto layer 12 (see above).
func _lamp_sync(centre: Vector3) -> void:
	_local_light(centre)
	var l := _best_lamp
	if l == null or not is_instance_valid(l):
		if _lamp_copy != null:
			_lamp_copy.visible = false
		return
	var spot := l is SpotLight3D
	if _lamp_copy == null or (_lamp_copy is SpotLight3D) != spot:
		if _lamp_copy != null:
			_lamp_copy.queue_free()
		_lamp_copy = SpotLight3D.new() if spot else OmniLight3D.new()
		_lamp_copy.name = "RiderLamp"
		_lamp_copy.layers = LAYER
		_lamp_copy.light_cull_mask = LAYER
		_lamp_copy.shadow_enabled = false
		_lamp_copy.light_volumetric_fog_energy = 0.0
		add_child(_lamp_copy)
	if (l.light_cull_mask & LAYER) != 0:
		l.light_cull_mask &= ~LAYER
		_masked.append(l)
	_lamp_copy.global_transform = l.global_transform
	_lamp_copy.light_color = l.light_color
	# (capped: 3 m under a lantern the rider got 4-6 x the noon sun and glowed; the old sprite capped it too)
	_lamp_copy.light_energy = l.light_energy * minf(1.0, LAMP_CAP / maxf(_best_lamp_s, 1e-3))
	_lamp_copy.light_indirect_energy = l.light_indirect_energy
	_lamp_copy.light_specular = l.light_specular
	if spot:
		var a := l as SpotLight3D
		var b := _lamp_copy as SpotLight3D
		b.spot_range = a.spot_range
		b.spot_attenuation = a.spot_attenuation
		b.spot_angle = a.spot_angle
		b.spot_angle_attenuation = a.spot_angle_attenuation
	else:
		var a := l as OmniLight3D
		var b := _lamp_copy as OmniLight3D
		b.omni_range = a.omni_range
		b.omni_attenuation = a.omni_attenuation
	_lamp_copy.visible = true

func _exit_tree() -> void:
	_nr_free()
	for src in _masked:
		if src != null and is_instance_valid(src):
			(src as Light3D).light_cull_mask |= LAYER
	_masked.clear()

## The sprite camera's Environment takes the world's ambient light and sky reflections (sky_env changes them with
## the time of day, the weather and night), keeping its own transparent background, linear tone curve, exposure 1
## and no glow, fog or screen effects: the picture is the light a world surface would get before the world's chain.
## In the Garage (no SkyEnv): its own WorldEnvironment's.
func _env_sync() -> void:
	var e := scam.environment
	var src: Environment = null
	if sky != null and sky.get("env") is Environment:
		src = sky.env
	else:
		var wd := get_viewport().find_world_3d()
		if wd != null:
			src = wd.environment
	if src == null:
		e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		e.ambient_light_color = Color(0.6, 0.62, 0.68)
		e.ambient_light_energy = 0.8
		return
	var bg_sky := src.background_mode == Environment.BG_SKY and src.sky != null
	if e.sky != src.sky:
		e.sky = src.sky
	e.sky_rotation = src.sky_rotation
	var amb := src.ambient_light_source
	if amb == Environment.AMBIENT_SOURCE_BG:
		amb = Environment.AMBIENT_SOURCE_SKY if bg_sky else Environment.AMBIENT_SOURCE_DISABLED
	e.ambient_light_source = amb
	e.ambient_light_color = src.ambient_light_color
	e.ambient_light_energy = src.ambient_light_energy
	e.ambient_light_sky_contribution = src.ambient_light_sky_contribution
	var refl := src.reflected_light_source
	if refl == Environment.REFLECTION_SOURCE_BG:
		refl = Environment.REFLECTION_SOURCE_SKY if bg_sky else Environment.REFLECTION_SOURCE_DISABLED
	e.reflected_light_source = refl

## The bike lamps' glowing boxes (main.gd _place_bike_lamps) go on the rider's layer: the sprite draws them (their
## emission blooms in the world's chain), the game's camera doesn't (the quad, drawn nearer, would cover them).
func _lamps_to_layer() -> void:
	var bl = get_parent().get("bike_lamps") if get_parent() != null else null
	if not (bl is Node3D):
		return
	for mi in (bl as Node3D).get_children():
		if mi is MeshInstance3D and (mi as MeshInstance3D).layers != LAYER:
			(mi as MeshInstance3D).layers = LAYER

## The first sprite (--sprite-classic, lite): a lit 84 px render 12 times a second, quad at true size.
func _classic(dt: float) -> void:
	var k := target.scale.y
	var centre := target.global_position + target.global_transform.basis.y.normalized() * 0.92 * k
	var b := cam.global_transform.basis
	quad.global_transform = Transform3D(b.scaled(Vector3(SPAN * k, SPAN * k, SPAN * k)), centre)
	_t += dt
	if _t >= 1.0 / CLASSIC_FPS:
		_t = 0.0
		_layers(target)          # (the Rider rebuilds its parts when its look changes)
		scam.size = SPAN * maxf(k, 0.05)
		scam.global_transform = Transform3D(b, centre + b.z * CAM_OUT)
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
