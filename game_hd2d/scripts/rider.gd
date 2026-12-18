class_name Rider
extends Node3D
## Procedural cyclist on a road bike, posed every frame from the ride model (RidePhysics.Model).
##  - Proportions come from the rider's height (Winter's anthropometric segment ratios). The saddle
##    is set so the knee is ~145 deg at the bottom of the stroke, as in a normal bike fit.
##  - Pedalling: legs use two-bone IK to the ankle; the foot pivots on the pedal with the measured
##    "ankling" pattern (heel lowest near 90 deg of crank, toes most pointed near 285 deg, ~24 deg
##    range).
##  - Positions: hoods, drops, upright seated climbing (hands on the tops), standing and a
##    descending tuck. When standing the hips rise forward and bob ~6 cm over the pedals (as
##    measured), and the bike rocks ~7 deg away from the downstroke pedal while the body stays
##    upright. The torso angle adapts so the hands always reach the bars.
##  - Coasts with level pedals, puts a foot down when stopped, leans into bends at
##    atan(v^2 * curvature / g), steers the front wheel and spins the wheels at road speed.
## Bike-local axes: +X right, +Y up, -Z forward; origin on the ground under the bottom bracket.

const LEAN_SHOW := 1.2           # how much larger than life the lean into a bend is drawn
const LEAN_MAX := 0.28           # rad (16 deg): the most it is drawn
const LEAN_RATE := 0.87          # rad/s (50 deg/s): fastest the rider rolls into or out of a lean
# Rocking with the pedal strokes (owner, 14 Nov 2026: "less rocking, especially out of the saddle").
const STAND_SWAY_DEG := 2.5      # bike rock away from the downstroke pedal when standing (was 7)
const SEAT_SWAY_DEG := 0.35      # the same seated, times effort (was 0.9)
const STAND_HIP_SHIFT := 0.015   # m the hips move side to side when standing (was 0.035)
const STAND_RISE := 0.06         # m the hips aim above the saddle when standing (was 0.1: bobbed ~6 cm)
const WHEEL_R := 0.34
const CRANK := 0.172
const BB := Vector3(0, 0.27, 0.0)
const REAR := Vector3(0, WHEEL_R, 0.41)
const FRONT := Vector3(0, WHEEL_R, -0.585)
const SEAT_DIR := Vector3(0, 0.9588, 0.2840)   # 73.5 deg seat tube, pointing up/back
const KNEE_BDC := 2.5307                        # 145 deg knee angle at the bottom of the stroke
const PEDAL_X := 0.128         # pedal centre from the bike's centre line (road Q-factor + spindle)
const GRAV := 9.80665
# Fit-card bikes: hip joint above / ahead of the saddle's sit point (metres at 1.78 m, x = up,
# y = forward), wanted hip setback behind the bottom bracket, and how far the post may be raised.
const HIP_SIT_CLASSIC := Vector2(0.058, 0.036)
const HIP_SIT_MESHY := Vector2(0.058, 0.036)
const SETBACK := 0.20
const POST_MAX_EXTRA := 0.14
const HAND_TO_GRIP := 0.05     # wrist to the palm centre on the grip (m at 1.78 m; classic hand)
const HOOD_SIDE := 0.02        # palm centre outboard of the hood's top line (the hood sits in the palm)
const BAR_BACK_MAX := 0.08     # most a model bike's stem is shortened (m)
const STEM_FWD_MAX := 0.08     # most it is lengthened (m; HD-2D 0.06 -> 0.08: soft elbows want a longer stem)
## Frame size from the rider's height (HD-2D; owner: "make the bike fit the rider"): the reference geometry (the
## 54 cm frames the bike models are) suits a rider of FRAME_REF_H; the fit tries the frame scale nearest
## height / FRAME_REF_H first (0.91 .. 1.09, the wheels keep their size), then the others by closeness.
const FRAME_REF_H := 1.76
## "Classic Road (GIF)" (Garage bike id "gif_road"; owner, 2 Dec 2026: "Why can't you just make it look like the pixel
## version again? Same bike and pose?"): the realistic road bike (rb_road: classic shape, shallow spoked wheels, bottle
## cage and bottle) in the GIF bike's dark charcoal (KIT_COLOURS "gif_silver" - named when it was a silver; the
## reference's frame measures rgb ~75, 74, 75 with light edges - unless a frame colour is chosen), drawn
## GIF_BIKE_SCALE x bigger against the rider - frame AND wheels - as the GIF draws it (its bike is ~10% bigger against its
## rider than a real one). Purely visual: the rider's body is built at height / GIF_BIKE_SCALE, the bike fitted to that
## body (frame size still from the real height), then the bike node - bike and rider together - is scaled up by
## GIF_BIKE_SCALE, so the rider is drawn at the real height on a bigger bike. Physics, CdA and Settings are untouched.
## On it the rider takes the GIF's longer, lower position (GIF_* fit and posture values below); other bikes keep the
## natural fit.
const GIF_BIKE := "gif_road"
const GIF_BIKE_MODEL := "rb_road"
const GIF_BIKE_SCALE := 1.05
const GIF_HIP_SIT := Vector2(0.052, 0.012)  # hips further back on the saddle
const GIF_SETBACK := 0.23
const GIF_HOOD_TORSO := 37.0                # the fit's stem for a longer, lower reach
const GIF_HOOD_ARM := 0.80                  # elbows bent as the reference (0.84 pushed the hands 3 cm too far forward)
const GIF_BACK_HOODS := 33.0
const GIF_NECK_LEAN := 48.0
const GIF_HEAD_TILT := 6.0                  # head up: the face shows under the helmet, eyes up the road
const GIF_FRAME_UP := 1.06                  # a frame size up: the reference's wheelbase is 3.03 wheel radii (rb_road 2.9)
const SPACER_MAX := 0.06       # tallest headset spacer stack the fit will use (m)
const HOOD_TORSO := 42.0       # fit: road bike-fit torso angle on hoods (40-45 deg endurance/sportive)
const HOOD_ARM := 0.965        # fit: shoulder-hood distance / arm length (HD-2D 0.915 -> 0.965: elbows softly bent, ~150 deg,
                                # owner, 2 Dec 2026: "make the bike fit the rider"; the stem is chosen for it)
const REACH_MAX := 0.98        # shoulder-hand / arm length at most (elbow ~160 deg: never locked)
const REACH_MIN := 0.80        # and at least (elbow ~106 deg)
# Waiting to start / stopped: bike lean towards the planted left foot, hips forward of the seated
# position, torso angle (deg; lowered by the reach solve if the hoods need it).
const WAIT_LEAN := 0.14        # ~8 deg
const WAIT_FWD := 0.22
const WAIT_TORSO := 62.0
const STOP_TIME := 1.0         # s to put the foot down and stand astride
const PUSH_TIME := 0.7         # s to push off: sit down, left foot up onto its pedal

var jersey := Color(0.85, 0.18, 0.15)
var ghost := false     # set before adding to the tree: draws as a translucent PR ghost
var mats := {}

# Rider dimensions (metres), set from height in _build().
var sc := 1.0
var thigh := 0.436
var shank := 0.438
var ankle_h := 0.069
var ball_back := 0.135
var heel_back := 0.06
var toe_fwd := 0.075
var upper_arm := 0.33
var forearm := 0.30          # elbow to the centre of the grip
var torso := 0.513
var shoulder_half := 0.18
var hip_half := 0.09
var neck := 0.2

# Bike fit points (bike-local).
var hip_seat := Vector3()
var saddle := Vector3()
var seat_top := Vector3()
var head_top := Vector3()
var head_bot := Vector3()
var steer_axis := Vector3.UP
var bar_centre := Vector3()   # in steer space (relative to head_bot)

# Scene parts.
var bike: Node3D
var steer_node: Node3D
var front_wheel: Node3D
var rear_wheel: Node3D
var crankset: Node3D
var pedal_l: MeshInstance3D
var pedal_r: MeshInstance3D
var parts := {}

# Animation state.
var _crank := 0.0       # right crank: 0 = top dead centre, increasing in the pedalling direction
var _spin := 0.0        # wheel rotation
var _lean := 0.0
var _stop := 1.0        # 1 = waiting astride, left foot down (a ride starts like that)
var _stop_t := 1.0      # linear timeline behind _stop (eased)
var _hip_y := -1.0
var _breath := 0.0
var _pos := {"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 0.0}

# Custom (Meshy) rider / bike models (custom_rider.gd), chosen in Settings > Rider.
const CustomRider := preload("res://scripts/custom_rider.gd")
var bb_pos := BB              # bottom bracket: the custom bike's, else the procedural frame's
var _chainring: MeshInstance3D
var _custom_bike := false
var _skel: Skeleton3D = null  # rigged custom body, posed from the joints below every frame
var _rest := {}               # its rest-pose joints
var _hood_palm := Vector3(HOOD_SIDE, -0.005, 0.0)   # palm centre from the card's hood point (x = outboard)
var _hood_grip := {}          # a model's own hoods grip (kit.json pose): {dir, thumb}, x = outboard / inward
var _palm_d := 0.0            # wrist to palm centre of that model (m)
var _j := {}                  # this frame's joints (bike space)
var _bike_data := {}          # what custom_rider.load_bike measured (empty for the classic frame)
var _grips := {}              # fit-card bike: {side: {hoods, tops, drops}} hand points (bike space)
var _sh_off := Vector2.ZERO   # Meshy body: shoulder joints off the plain shoulder line (m: along
                              # the spine, towards the chest's front)
# Where a foot meets its pedal: the game's own cranks, or a scene bike's (from its card).
var pedal_x := PEDAL_X        # pedal centre from the centre line
var crank_len := CRANK
var sole_h := 0.022           # the sole under the ball of the foot, above the pedal axle
var ball_out := 0.01          # ... and outboard of the pedal's centre
# A scene bike (custom_rider.gd "scene bikes"): its pivots {lean, crank, pedal_l, pedal_r, axle_f,
# axle_r, steering} and its clips' pedal tilt / lean tables, turned from animate().
var _sb := {}
# A rider with clips (custom_rider.gd "clips") on a bike they fit: the clips, the blend tables and
# how much of this frame is the clip (the rest is the solved pose).
var _clips := {}
var _tables := {}
var _clip_ok := false
var _clip_w := 0.0
var debug_force_ik := false   # pose studio: the solved pose where a clip would play

# HD-2D fork (build spec B.2-B.4): the pixel sprite's own rider. sprite_rider.gd sets these on ITS target
# only; ghosts and every other Rider keep true proportions, a smooth crank and real colours.
## Chibi proportions (refs show 4.8-5.8 heads to the body; the true model is 7.3): head x HD_HEAD about a
## pivot between the head joint and the chin (chosen so the chin moves at most HD_CHIN_MOVE), hands and
## their finger bones x HD_HAND about the wrist, feet x HD_FOOT about the ball of the foot (the cleat
## stays on the pedal). The bike and the rider's height stay true. `--hd-head=N` tries another head.
## Head kept at 1.38 after measuring the sprite (F1, 29 Nov 2026; heads = helmet top to lowest sole over
## helmet top to chin, from the sprite dumps; refs from behind 4.4-5.9, mean 5.1, helmet / shoulders 0.60;
## the one side-on ref ~4.1): x1.20 chase 6.05 / side 5.54 / helmet 0.53 (too narrow, < 0.55); x1.30 5.73 /
## 4.93 / 0.57; x1.38 5.41 / 4.69 / 0.62, the nearest the references in all three.
const HD_HEAD := 1.38
## Upper body to match the owner's pixel-art GIF (owner, 2 Dec 2026: "the head is at 45 degrees", then "keep tweaking
## the neck and head position to match the pixel gif ... start from the lower back and work up to shoulders neck and
## head"; measured on GIF frame 0, docs/shots/rider_head_round*.png). Bottom to top:
## - SPINE_SHARES: how the back's lean is shared down the spine (pelvis, lower spine, upper spine; the chest takes all
##   of it): low shares keep the pelvis and lower back upright and put the bend at the top - the GIF's rounded back,
##   steep low down and flat across the shoulders (kit.json says 0.407 / 0.625 / 0.844: a straight diagonal back).
## - The BIKE is fitted to the rider (owner, 2 Dec 2026: "make the bike fit the rider. looks like pure hunchback"):
##   frame scale from the height (FRAME_REF_H), saddle height from the legs (KNEE_BDC 145 deg), setback (SETBACK),
##   stem / spacers so the hoods are where a HOOD_TORSO back with HOOD_ARM-long arms (elbows ~155 deg) reaches them.
##   docs/shots/rider_fit_round*.png.
## - BACK_HOODS: the back's angle on the hoods (hips to shoulders, deg above level; the HD cyclist's kit.json says 35);
##   BACK_DROPS / TUCK / CLIMB / STAND for the other positions. The arms must still reach the bars: REACH_MAX (elbows
##   never straighter than ~142 deg) and REACH_MIN (never more bent than ~95 deg) adjust it to the bike.
## - CLAV_UP: the collarbones' turn up (radians; kit.json says 0.204): low, relaxed shoulders, never up round the ears.
## - NECK_LEAN: the neck's lean from vertical, from its base at the shoulder line to the head's joint (custom_rider
##   _solve_rig): it carries the head up and forward of the shoulders instead of out along the back.
## - HEAD_TILT: the head's own pitch (its axis forward of vertical), small so the eyes look up the road; never more
##   than the back's tilt less HEAD_UNDER_BACK, never less than HEAD_TILT_MIN.
## Every rider model (all poses go through these), Garage and ride, seated and standing. Test switches for one run:
## --spine=P,L,U, --back-hoods=DEG, --clav-up=RAD, --neck-lean=DEG, --head-tilt=DEG.
const SPINE_SHARES := Vector3(0.30, 0.55, 0.80)
const BACK_HOODS := 42.0
const BACK_DROPS := 32.0        # (the other positions' backs, deg; the arms' reach still has the last word)
const BACK_TUCK := 18.0
const BACK_CLIMB := 50.0
const BACK_STAND := 38.0
const CLAV_UP := 0.12
const NECK_LEAN := 45.0
const HEAD_TILT := 15.0
const HEAD_UNDER_BACK := 8.0
const HEAD_TILT_MIN := 0.0
## Body proportions (HD-2D; owner, 2 Dec 2026: "Side profile is still wild! How hard to just match proportions"; measured
## on GIF frame 0 aligned on the bike - wheels the same size, rear hubs together, the same crank angle -
## docs/shots/rider_proportions_overlay*.png). A purely visual change to the HD cyclist's body (physics, CdA and the
## Settings height are untouched): each bone's part of the mesh is scaled in the rest pose about its root joint
## (lengths along the bone, girth across it) and carried by its parent (_proportioned); the solver and the bike fit
## then work with the new joints, so the saddle drops to the shorter legs and the hands still reach the hoods.
## --rider-proportions=model draws the model as it is. Factors over the model's own. ALL 1.0 since the owner's "make
## the bike fit the rider" (2 Dec 2026): the HD cyclist's own body is realistic for the rider's height (thigh 0.251 H,
## shin 0.252 H, hip height 0.547 H, shoulder joints 0.217 H apart), so it is drawn as it is and the BIKE is fitted
## to it; the factors that traced the GIF (legs 0.9, chest 1.25, torso 1.06, shoulders 0.85 ...) were dropped.
static var PROP_LEG := 1.00          # thigh and shin length
static var PROP_THIGH_GIRTH := 1.00  # thigh thickness (front to back and side to side)
static var PROP_SHIN_GIRTH := 1.00
static var PROP_FOOT := 1.00
static var PROP_TORSO := 1.00        # pelvis to shoulders, along the spine
static var PROP_CHEST := 1.00        # chest and belly depth (front to back)
static var PROP_WIDTH := 1.00        # trunk width
static var PROP_BUM := 1.00          # pelvis / bum depth
static var PROP_SHOULDER := 1.00     # collarbone length
static var PROP_UARM := 1.00
static var PROP_FARM := 1.00
static var PROP_ARM_GIRTH := 1.00
static var PROP_NECK := 1.00
static var PROP_HEAD := 1.00     # the head (with its helmet and glasses), about the head's joint
static var PROP_WAIST := 1.00    # belly and mid-back depth (the two spine bones under the chest)
static var _props_on := true    # --rider-proportions=model: off
static var _spine_keep := Vector3(-1, -1, -1)     # the other bikes' spine shares while the GIF bike has its own
## The GIF figure (owner, 2 Dec 2026: "see if you can do better job"; judged in a true side-on, same-scale picture of
## the pixel sprite beside GIF frame 0, tools: scratchpad fable/side.ps1 + compose.py): on the GIF bike the rider is
## drawn a little stockier with longer arms, as the reference draws its figure - deeper chest and bum, longer forearms,
## so the elbows hang bent and the back fills out. Moderate on purpose: 1.25 on the chest with raised shoulders read as
## a hunchback. Every other bike: the model as it is (all 1.0).
const GIF_FIGURE := {"CHEST": 1.08, "WAIST": 1.12, "BUM": 1.20, "UARM": 1.05, "FARM": 1.10, "ARM_GIRTH": 1.18, "THIGH_GIRTH": 1.12,
	"SHIN_GIRTH": 1.08, "TORSO": 1.12, "LEG": 0.97, "HEAD": 1.06}
## What made the rider read as a hunchback with a long neck (owner, 2 Dec 2026: "the gif doesn't have a Hunchback or
## alien neck"): the model's shoulders sat BACK on the chest (kit.json clav 0.05 rad forward), so side-on the near
## shoulder was behind the neck - the back stood up as a hump behind it and the whole throat showed from collar to
## chin - with a small head held out on a full-length neck. The reference's near shoulder is forward, under the chin,
## and its head sits on the shoulders: GIF_CLAV_FWD turns the collarbones forward (a rider reaching for the bars),
## GIF_NECK_K shortens the neck, and the head is a little bigger (GIF_FIGURE HEAD).
const GIF_CLAV_FWD := 0.40
const GIF_NECK_K := 0.75
const GIF_ARM_POLE := Vector3(0.22, -0.8, 0.6)   # elbows hang lower (the model's own: 0.25, -0.35, 0.9: back, a little down)
const GIF_SPINE := Vector3(0.42, 0.66, 0.86)     # a straighter back than SPINE_SHARES: no flat shelf across the shoulders
static func _set_figure() -> void:
	var g: Dictionary = GIF_FIGURE if gif_pose() else {}
	PROP_LEG = float(g.get("LEG", 1.0))
	PROP_THIGH_GIRTH = float(g.get("THIGH_GIRTH", 1.0))
	PROP_SHIN_GIRTH = float(g.get("SHIN_GIRTH", 1.0))
	PROP_FOOT = float(g.get("FOOT", 1.0))
	PROP_TORSO = float(g.get("TORSO", 1.0))
	PROP_CHEST = float(g.get("CHEST", 1.0))
	PROP_WIDTH = float(g.get("WIDTH", 1.0))
	PROP_BUM = float(g.get("BUM", 1.0))
	PROP_SHOULDER = float(g.get("SHOULDER", 1.0))
	PROP_UARM = float(g.get("UARM", 1.0))
	PROP_FARM = float(g.get("FARM", 1.0))
	PROP_ARM_GIRTH = float(g.get("ARM_GIRTH", 1.0))
	PROP_NECK = float(g.get("NECK", 1.0))
	PROP_HEAD = float(g.get("HEAD", 1.0))
	PROP_WAIST = float(g.get("WAIST", 1.0))
	CustomRider.clav_fwd = GIF_CLAV_FWD if gif_pose() else -1.0
	CustomRider.arm_pole = GIF_ARM_POLE if gif_pose() else CustomRider.ARM_POLE
	if gif_pose():
		_spine_keep = CustomRider.spine_shares if _spine_keep.x < 0.0 else _spine_keep
		CustomRider.spine_shares = GIF_SPINE
	elif _spine_keep.x >= 0.0:
		CustomRider.spine_shares = _spine_keep
		_spine_keep = Vector3(-1, -1, -1)
static var _prop_cache := {}
const HD_HAND := 1.15
const HD_FOOT := 1.10
const HD_CHIN_MOVE := 0.008   # m the chin may move fore and aft when the head grows
## F2 (R1: from behind the hair and neck under the helmet were ~8 of 23 head rows, the references ~a quarter):
## the head's pivot stands HD_PIVOT_Y above the head joint (the nape hairline's height), not down at the chin.
## Grown about a point near the chin everything above it rose by (s - 1) x its height over the chin: the helmet's
## back rim ~3 cm higher, more neck under it. Now the back of the head stays where the true-size head has it and
## the extra size goes up and forward; the chin moves (s - 1) x its depth below the pivot DOWN (~3 cm: the throat
## shortens, nothing stretches). VELOSCAPE_HD_PIVOT_Y=<m> or =old tries others (pose studio tests).
const HD_PIVOT_Y := 0.005
## A still trunk for the sprite (criterion 25: helmet and back pixels the same across >= 80% of sprite
## frames): the clip's sway and head bob, about +-1 art px every crank step from the chase camera, pulled
## this share of the way to the clip's mean pose (CustomRider.steady_pose; hands and feet stay on the bike).
## Out of the saddle less, so the climbing rock still shows. Sprite instance only (hd_proportions).
const HD_STEADY := 0.85
const HD_STEADY_STAND := 0.4
## F2 (R1: "helmet shading boils on every update"; 85% steady still left the head drifting +-2 mm, so its edge
## pixels flipped): seated, the neck and head are pinned wholly to the clip's mean pose (their joints where the
## all-mean trunk puts them), so the helmet is the same picture every crank frame; standing eases to HD_STEADY_STAND.
const HD_STEADY_HEAD := 1.0
var hd_proportions := false
var hd_head := HD_HEAD
var _hd := {}                 # bone groups and pivots (_hd_setup), {} = no rigged body
var _hd_pre := {}             # this frame's bone poses before the HD scaling (debug_gaps checks the solve)
var _hd_s := {}               # bone -> the HD scale it got this frame (_hd_scale_bones)
var _prop: Array = []         # per bone [scale, offset]: the rest body -> its HD-2D proportions (_proportioned)
var _prop_pre := {}           # this frame's bone poses for the PROPORTIONED rest (what _rest's joints map with)
var _hd_on := false           # the bones carry an HD scale right now
## Crank frames: 0 = smooth; the sprite draws 8 a turn. The crank keeps its true angle (_crank); the
## DRAWN angle (_cd) steps, and everything drawn from the crank uses it: cranks, feet, clips, pedals.
var crank_steps := 0
var _cd := 0.0
## ID-coded albedo (set_sprite_ids): the kit pieces and glasses write "which piece / which detail"
## instead of a colour, for the sprite's post pass (custom_rider.gd bakes the codes into COLOR).
var sprite_ids := false
## Clive in the crisp pixel pass (sprite_rider.gd): the codes drawn as each piece's PLAIN kit colour (no photo
## texture: its painted shading banded blotchy), trim bands a tone down, hair / zip / straps / vents dark.
var sprite_plain := false
var _plain_skin_mat: ShaderMaterial = null
var _helm := {}                              # the helmet's dome at rest (_helmet_fit), for the crisp pass's clean helmet
var _plain_head_mats: Array = []             # the plain-colour piece materials that draw it (helmet, skin)
var _face_nose := Vector3(0.0, 100.0, 0.0)   # the tip of the nose at rest (found by _add_glasses), for the face's features
var sprite_clean_head := false
var skip_custom_body := false # (Gemini's riders: bespoke hd_cyclist.glb; "anim", the default, is anim_cyclist.glb)
var _sprite_view := false     # tests: the codes drawn as plain colours (pose studio --sprite-ids=view)
var _sprite_map := {}         # surface name -> piece code (anim_cyclist_sprite.json "ids")
var _tex_rider := false       # the pixel man: his own texture in the crisp pass (sprite json "textured"), no drawn face / dome / glasses
var _tex_plain := {}          # the pixel riders: piece id -> its Standard colour; drawn as the flat kit colour (sprite json "plain")
var _body_mi: MeshInstance3D = null
var _body_data := {}
var _glasses_mat: ShaderMaterial = null
var _jersey_mi: MeshInstance3D = null    # the jersey with its pattern (_add_jersey_pattern), or null (plain)
var _jersey_si := -1                     # the body surface it stands in for (hidden while the pattern shows)
var _bib_mi: MeshInstance3D = null       # the bib band under the jersey hem (_add_bib_band), or null
## F2 (R1: the bike and the black shorts merged into one near-black mass): the bike's frame paint writes its
## own code, SPRITE_PAINT_ID, in the sprite pass (a card bike's frame mesh, a scene bike's paint.nodes), so
## the post pass can give the paint its own ramp; the rest of the bike keeps its colours (read as id 12).
const SPRITE_PAINT_ID := 14
var _bike_frame_mi: MeshInstance3D = null
## F2 (R1: "flat cel shading, sprite mode drops the normal maps"): the kit's normal maps reach the sprite's
## normal buffer from a coarse mip (folds and seams stay, the weave goes). `--sprite-nmap=LOD:DEPTH` tries others.
const HD_NORMAL_LOD := 4.0
const HD_NORMAL_DEPTH := 0.6
static var _sprite_nmap := Vector2(-1.0, -1.0)
static var _mip_copies := {}   # normal texture without mipmaps -> a copy with them (textureLod needs them)
## Emitted at the end of every (re)build: the sprite re-reads sprite_wheel_parents() and re-applies
## its layers (a rebuild frees every child node, its own wheels and hub copies too).
signal rebuilt
static var _arg_hd_head := -2.0
static var _head_tilt := HEAD_TILT   # --head-tilt=DEG (tests: try another head angle)
static var _neck_lean := NECK_LEAN   # --neck-lean=DEG
static var _back_hoods := BACK_HOODS # --back-hoods=DEG
# Tests (pictures of one pose, e.g. for the PixelLab sprite sheets): --pose-stand=1 rides out of the saddle,
# --pose-stop=0..1 holds the foot-down move at that point (1 = stopped, left foot on the road).
static var _arg_stand := -1.0
static var _arg_stop := -1.0
# --pose-sweep=T: the drawn crank steps on one frame (of crank_steps, at least 8) every T seconds from 135 deg,
# whatever the cadence, so a --sprite-dump catches every step once and in order (its json lists the angles).
static var _arg_sweep := -1.0
# --pose-hide=rider | bike: only the bike / only the rider is drawn (sprite-sheet layers; custom riders with a skeleton)
static var _arg_hide := ""
var _sweep_t := 0.0

func _ready() -> void:
	if _arg_hd_head < -1.0:
		_arg_hd_head = -1.0
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--hd-head="):
				_arg_hd_head = clampf(float(a.trim_prefix("--hd-head=")), 0.5, 2.5)
			elif a.begins_with("--pose-stand="):
				_arg_stand = clampf(float(a.trim_prefix("--pose-stand=")), 0.0, 1.0)
			elif a.begins_with("--pose-hide="):
				_arg_hide = a.trim_prefix("--pose-hide=")
			elif a.begins_with("--pose-sweep="):
				_arg_sweep = maxf(float(a.trim_prefix("--pose-sweep=")), 0.05)
			elif a.begins_with("--pose-stop="):
				_arg_stop = clampf(float(a.trim_prefix("--pose-stop=")), 0.0, 1.0)
			elif a.begins_with("--head-tilt="):
				_head_tilt = clampf(float(a.trim_prefix("--head-tilt=")), 0.0, 80.0)
			elif a.begins_with("--neck-lean="):
				_neck_lean = clampf(float(a.trim_prefix("--neck-lean=")), 0.0, 90.0)
			elif a.begins_with("--back-hoods="):
				_back_hoods = clampf(float(a.trim_prefix("--back-hoods=")), 15.0, 70.0)
			elif a == "--rider-proportions=model":
				_props_on = false
			elif a.begins_with("--clav-up="):
				CustomRider.clav_up = clampf(float(a.trim_prefix("--clav-up=")), 0.0, 0.8)
			elif a.begins_with("--spine="):
				var sv := a.trim_prefix("--spine=").split(",")
				if sv.size() == 3:
					CustomRider.spine_shares = Vector3(float(sv[0]), float(sv[1]), float(sv[2]))
		if CustomRider.spine_shares.x < 0.0:
			CustomRider.spine_shares = SPINE_SHARES
		if CustomRider.clav_up < 0.0:
			CustomRider.clav_up = CLAV_UP
	if _arg_hd_head > 0.0:
		hd_head = _arg_hd_head
	mats["frame"] = _mat(KIT_COLOURS.get(frame_colour_name(), Color(0.08, 0.09, 0.11)), 0.35, 0.6)
	mats["accent"] = _mat(Color(0.9, 0.9, 0.92), 0.4, 0.3)
	mats["black"] = _mat(Color(0.03, 0.03, 0.03), 0.8, 0.0)
	mats["metal"] = _mat(Color(0.7, 0.7, 0.72), 0.3, 0.9)
	mats["chain"] = _mat(Color(0.25, 0.25, 0.26), 0.5, 0.8)
	_build(float(Settings.rider_height) / 100.0)

const JERSEYS := {"red": Color(0.80, 0.12, 0.12), "blue": Color(0.10, 0.30, 0.75), "yellow": Color(0.96, 0.80, 0.10),
	"green": Color(0.08, 0.52, 0.28), "black": Color(0.06, 0.06, 0.07), "white": Color(0.92, 0.92, 0.92),
	"orange": Color(0.95, 0.45, 0.08), "purple": Color(0.40, 0.18, 0.60), "navy": Color(0.06, 0.10, 0.28)}
const SKINS := {"pale": Color(0.96, 0.84, 0.76), "light": Color(0.93, 0.76, 0.65), "medium": Color(0.82, 0.62, 0.50),
	"olive": Color(0.74, 0.57, 0.42), "tan": Color(0.66, 0.47, 0.34), "brown": Color(0.53, 0.37, 0.26),
	"dark": Color(0.42, 0.29, 0.21)}
## Colours for bib shorts, shoes and the bike frame (Garage): the jersey colours plus a few more.
const KIT_COLOURS := {"black": Color(0.05, 0.05, 0.06), "white": Color(0.93, 0.93, 0.93), "gif_silver": Color(0.075, 0.078, 0.09),
	"grey": Color(0.42, 0.43, 0.46), "navy": Color(0.06, 0.10, 0.28), "red": Color(0.80, 0.12, 0.12),
	"blue": Color(0.10, 0.30, 0.75), "sky": Color(0.30, 0.62, 0.92), "green": Color(0.08, 0.52, 0.28),
	"yellow": Color(0.96, 0.80, 0.10), "orange": Color(0.95, 0.45, 0.08), "pink": Color(0.93, 0.38, 0.62),
	"purple": Color(0.40, 0.18, 0.60)}

## The GIF bike chosen in the Garage (Classic Road (GIF)).
static func gif_bike() -> bool:
	return Settings.bike_model == GIF_BIKE

## The GIF bike's own figure, fit and posture (the GIF_* values, the 5% bigger bike): only for the hd_cyclist builds they
## were tuned on. Clive (the animated cyclist, "anim") takes the natural fit on it as on every other bike - with the
## GIF fit he sat with his elbows at 90 degrees and his forearms level (owner, 3 Dec 2026: back to the animated cyclist;
## "work on posture, especially back, shoulders, neck and head angle"). For him the bike is the realistic road bike in
## the classic charcoal with shallow wheels (gif_bike(): model, paint, no deep wheels).
static func gif_pose() -> bool:
	return gif_bike() and not Settings.plain_rider()

## The frame colour name in use: the Garage's, or the GIF bike's own metallic grey when that bike is on "Standard".
static func frame_colour_name() -> String:
	if gif_bike() and not KIT_COLOURS.has(Settings.frame_color):
		return "gif_silver"
	return Settings.frame_color

## The chosen skin colour (the classic rider's "auto" is medium).
static func skin_colour() -> Color:
	return SKINS.get(Settings.skin_tone, SKINS["medium"])
var _look := ""

## Kit and skin: Lycra with a slight sheen, matt jersey fabric with sheen at grazing angles, skin
## with subsurface scattering, a glossy clear-coated helmet and shoes.
func _make_body_mats() -> void:
	var jc: Color = JERSEYS.get(Settings.jersey_color, JERSEYS["red"])
	var trim := Color(0.95, 0.95, 0.95) if jc.get_luminance() < 0.7 else Color(0.08, 0.08, 0.1)
	mats["jersey"] = _fabric(Color.WHITE, 0.72, 0.3)
	(mats["jersey"] as StandardMaterial3D).albedo_texture = _jersey_texture(jc, trim)
	mats["sleeve"] = _fabric(jc, 0.72, 0.3)
	mats["trim"] = _fabric(trim, 0.7, 0.3)
	# Lycra: dark charcoal with a soft sheen, so the shapes under it read (pure matt black shows
	# only a silhouette; the old glossy black made the seat look like a polished ball).
	var shorts_c := Color(0.055, 0.055, 0.062)
	if Settings.shorts_color != "black" and KIT_COLOURS.has(Settings.shorts_color):
		shorts_c = KIT_COLOURS[Settings.shorts_color]
	mats["shorts"] = _fabric(shorts_c, 0.62, 0.4)
	mats["hair"] = _fabric(Color(0.16, 0.11, 0.07), 0.8, 0.2)
	mats["gripper"] = _fabric(Color(0.14, 0.14, 0.15), 0.55, 0.2)
	mats["sock"] = _fabric(Color(0.94, 0.94, 0.93), 0.85, 0.25)
	mats["glove"] = _fabric(Color(0.05, 0.05, 0.05), 0.6, 0.2)
	var skin := StandardMaterial3D.new()
	skin.albedo_color = skin_colour()
	skin.roughness = 0.6
	skin.metallic_specular = 0.35
	skin.vertex_color_use_as_albedo = true   # sculpted limbs shade their muscles (see _limb_mesh)
	skin.subsurf_scatter_enabled = true
	skin.subsurf_scatter_strength = 0.25
	mats["skin"] = skin
	var lip := StandardMaterial3D.new()
	lip.albedo_color = skin.albedo_color.lerp(Color(0.55, 0.22, 0.2), 0.45)
	lip.roughness = 0.5
	mats["lip"] = lip
	var gloss := func(c: Color) -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.3
		m.clearcoat_enabled = true
		m.clearcoat = 0.8
		m.clearcoat_roughness = 0.15
		return m
	# Helmet: Settings.helmet_color, or "auto": white with a dark jersey, else a dark shade of it.
	var paint: Color = Color(0.95, 0.95, 0.95) if jc.get_luminance() < 0.7 else jc.darkened(0.6)
	if JERSEYS.has(Settings.helmet_color):
		paint = JERSEYS[Settings.helmet_color]
	mats["helmet"] = _helmet_material(paint, jc)
	mats["shoe"] = gloss.call(KIT_COLOURS.get(Settings.shoe_color, Color(0.95, 0.95, 0.95)) \
		if Settings.shoe_color != "white" else Color(0.95, 0.95, 0.95))
	mats["sole"] = _mat(Color(0.05, 0.05, 0.05), 0.6, 0.0)
	# The procedural frame's paint (Garage "Frame colour"; "auto" = its own dark grey).
	(mats["frame"] as StandardMaterial3D).albedo_color = KIT_COLOURS.get(frame_colour_name(), Color(0.08, 0.09, 0.11))
	mats["vent"] = _mat(Color(0.05, 0.05, 0.06), 0.8, 0.0)
	mats["lens"] = _mat(Color(0.04, 0.05, 0.08), 0.06, 0.85)
	_look = _look_key()

func _fabric(c: Color, rough: float, sheen: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic_specular = 0.3
	m.vertex_color_use_as_albedo = true
	m.rim_enabled = true
	m.rim = sheen
	m.rim_tint = 0.6
	return m

func _mat(c: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

## Rebuild after the rider's height, jersey colour or skin tone changes in the menu.
func refresh_look() -> void:
	if _look != _look_key():
		_build(float(Settings.rider_height) / 100.0)

func _look_key() -> String:
	return str(Settings.wheel_depth) + "|" + Settings.tyre_wall + "|" + "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [Settings.rider_height, Settings.jersey_color, Settings.skin_tone,
		Settings.rider_model, Settings.bike_model, Settings.helmet_color, Settings.shorts_color,
		Settings.shoe_color, Settings.frame_color, Settings.wheel_set, Settings.sock_color, Settings.glasses,
		Settings.glasses_frame, Settings.jersey_pattern, Settings.jersey_color2]

# --------------------------------------------------------------------------- geometry
const GaragePair := preload("res://scripts/garage_pair.gd")
var garage_pair: GaragePair
var garage_preview := false

func _build(height: float) -> void:
	garage_pair = null
	if GaragePair.BIKES.has(Settings.bike_model) and not skip_custom_body:
		var pair := GaragePair.new()
		if pair.build(self, garage_preview):
			for old in get_children():
				remove_child(old)
				old.queue_free()
			parts.clear()
			_sb.clear()
			_j.clear()
			_body_mi = null
			_skel = null
			steer_node = null
			_bike_data = {}
			garage_pair = pair
			bike = Node3D.new()
			add_child(bike)
			bike.add_child(pair)
			_look = _look_key()
			if ghost:
				_apply_ghost_look()
			animate({}, 0.0)
			rebuilt.emit()
			return
		pair.free()
	_set_figure()
	if gif_pose():
		height /= GIF_BIKE_SCALE        # (drawn back at the real height by the bike node's scale: see GIF_BIKE)
	for c in get_children():
		c.queue_free()
	parts.clear()
	sc = clampf(height, 1.4, 2.1) / 1.78
	var h := clampf(height, 1.4, 2.1)
	# Winter (2009) segment lengths as fractions of height.
	thigh = 0.245 * h
	shank = 0.246 * h
	ankle_h = 0.039 * h
	ball_back = 0.076 * h
	heel_back = 0.034 * h
	toe_fwd = 0.042 * h
	upper_arm = 0.186 * h
	forearm = 0.17 * h
	torso = 0.288 * h
	shoulder_half = 0.1 * h
	hip_half = 0.05 * h
	neck = 0.11 * h
	_make_body_mats()
	# A custom bike sets the bottom bracket, saddle and bars the rider is fitted to.
	bb_pos = BB
	_custom_bike = false
	_skel = null
	# The Meshy body's legs are re-solved with its own bone lengths, so fit the bike to those.
	var body_path := ""
	_sh_off = Vector2.ZERO
	_hood_palm = Vector3(HOOD_SIDE, -0.005, 0.0)
	_hood_grip = {}
	pedal_x = PEDAL_X
	crank_len = CRANK
	sole_h = 0.022
	ball_out = 0.01
	_sb = {}
	_bike_frame_mi = null
	_clips = {}
	_tables = {}
	_clip_ok = false
	_clip_w = 0.0
	_rest = {}
	_prop = []
	_prop_pre = {}
	_hd = {}
	_hd_pre = {}
	_hd_on = false
	_body_mi = null
	_body_data = {}
	_glasses_mat = null
	_jersey_mi = null
	_jersey_si = -1
	_bib_mi = null
	if Settings.rider_model != "classic" and not skip_custom_body:
		# the only riders since 6 Dec 2026: the pixel man and woman (Chris's Meshy models on Clive's skeleton)
		if Settings.rider_model == "pixel_f":
			body_path = CustomRider.find_model("rider", "pixel_cyclist_f")     # (the pixel woman, 5 Dec 2026)
		if body_path == "":
			body_path = CustomRider.find_model("rider", "pixel_cyclist_m")     # (Clive / hd_cyclist archived 6 Dec 2026)
		if body_path != "":
			var bd := CustomRider.load_body(body_path, h)
			if not bd.is_empty():
				var r: Dictionary = _proportioned(bd)["rest"]
				_clips = bd.get("clips", {})
				_tables = bd.get("tables", {})
				thigh = (r["hp_r"] as Vector3).distance_to(r["kn_r"])
				shank = (r["kn_r"] as Vector3).distance_to(r["an_r"])
				if r.has("rig"):
					# A real skeleton: its trunk length, hip width and foot too, so the fit and the
					# feet on the pedals use the model's own joints.
					torso = (r["hip_c"] as Vector3).distance_to(r["sh_c"])
					hip_half = absf((r["hp_r"] as Vector3).x - (r["hip_c"] as Vector3).x)
					ankle_h = float(r["ankle_h"])
					ball_back = float(r["ball_back"])
					toe_fwd = float(r["toe_fwd"])
					heel_back = float(r["heel_back"])
				# Arms too: its hand target is 0.045 H past the wrist (custom_rider.solve_pose).
				upper_arm = (r["sh_r"] as Vector3).distance_to(r["el_r"])
				# Its bent trunk and forward-turned collarbones put the shoulder joints elsewhere than
				# the plain shoulder line: measure where they land for a hoods torso, once.
				var a := deg_to_rad(GIF_HOOD_TORSO if gif_pose() else HOOD_TORSO)
				var u := Vector3(0, sin(a), -cos(a))
				var f := Vector3(0, -cos(a), -sin(a))
				var hp0 := Vector3(0, 1.0, 0)
				var ch := hp0 + u * torso
				var dsh := CustomRider.shoulder_of(r, hp0, ch, Vector3.RIGHT, 1.0) - ch
				shoulder_half = absf(dsh.x)
				_sh_off = Vector2(dsh.dot(u), dsh.dot(f))
				forearm = (r["el_r"] as Vector3).distance_to(r["wr_r"]) + float(r.get("palm_d", 0.045 * h))
				# Its own hoods grip (kit.json pose): where the palm sits and how the hand lies on the hood.
				if r.has("pose_hood_palm"):
					_hood_palm = r["pose_hood_palm"]
				if r.has("pose_hood_dir") and r.has("pose_hood_thumb"):
					_hood_grip = {"dir": r["pose_hood_dir"], "thumb": r["pose_hood_thumb"]}
					_palm_d = float(r.get("palm_d", 0.045 * h))
	var bike_data := {}
	_grips = {}
	if Settings.bike_model != "classic" and not skip_custom_body:
		var bp := CustomRider.find_model("bike", GIF_BIKE_MODEL if gif_bike() else Settings.bike_model)
		# 50 mm wheels on a bike that comes as a whole model with a deep-rim copy beside it (rb_road)
		if bp != "" and Settings.wheel_set == "deep" and not gif_bike() and FileAccess.file_exists(bp.get_basename() + "_deep.glb"):
			bp = bp.get_basename() + "_deep.glb"
		if bp != "":
			var an := CustomRider.analyse_bike(bp)
			if an.has("scene") and not _clips.is_empty() \
					and str((an["card"] as Dictionary).get("fit", "")) == str(_clips.get("fit", "-")):
				# The rider's clips were posed on this bike's contact points: the bike as it was modelled,
				# at his size (the whole bike, wheels and all, scales with him), with nothing moved.
				bike_data = CustomRider.build_bike(bp, an, WHEEL_R, float(_clips.get("scale", 1.0)), 0.0, 0.0, 0.0, 0.0)
				_set_pedals(bike_data)
				_clip_ok = true
			elif not an.is_empty():
				bike_data = _fit_card_bike(bp, an)
			else:
				bike_data = CustomRider.load_bike(bp, WHEEL_R, REAR.z)
	_bike_data = bike_data
	if not bike_data.is_empty():
		bb_pos = bike_data["bb"]
	_fit()
	if bike_data.has("grips"):
		# Fit-card bike: the saddle was placed for this rider; hands on the model's real grips.
		saddle = bike_data["saddle"]
		hip_seat = saddle + _hip_above_sit()
		if _clip_ok and bike_data.has("hip"):
			hip_seat = bike_data["hip"]   # where the clips seat him
		head_top = bike_data["head_top"]
		steer_axis = bike_data["steer_dir"]
		head_bot = head_top - steer_axis * 0.15
		var gr: Dictionary = bike_data["grips"]
		for s in [1.0, -1.0]:
			_grips[s] = {"hoods": (gr["hood"][s] as Vector3) + Vector3(s * _hood_palm.x, _hood_palm.y, _hood_palm.z),
				"tops": (gr["tops"][s] as Vector3) + Vector3(0, 0.012, 0),
				"drops": (gr["drops"][s] as Vector3) + Vector3(0, 0.03, -0.02)}   # palm over the bar
	elif not bike_data.is_empty():
		var top: Vector3 = bike_data["saddle"]
		saddle = top - Vector3(0, 0.04, -0.02)
		hip_seat = top + Vector3(0, 0.045 * sc, -0.03 * sc)
		# Hands on the hoods just below the bars' highest point (grips are relative to bar_centre).
		var hood: Vector3 = bike_data["bars"] + Vector3(0, -0.025, 0)
		bar_centre = hood - head_bot - Vector3(0, 0, -0.075)
	else:
		# Procedural frame: the stem is drawn to bar_centre, so fit its length to the rider's reach.
		bar_centre.z += _bar_shift(hip_seat, head_bot + _grip("hoods", 1.0), 0.10)
	bike = Node3D.new()
	add_child(bike)
	if gif_pose():
		bike.scale = Vector3.ONE * GIF_BIKE_SCALE     # (the body was built at height / GIF_BIKE_SCALE: see GIF_BIKE)
	_build_bike()
	if not bike_data.is_empty():
		_use_custom_bike(bike_data)
	_build_body()
	if body_path != "":
		_use_custom_body(body_path, h)
	if ghost:
		_apply_ghost_look()
	# Pose it straight away (else the custom body shows its T-pose until the first ride frame).
	_hip_y = -1.0
	animate({}, 0.0)
	rebuilt.emit()

## Swap the procedural frame and wheels for the custom bike (frame + two spinning wheels); the
## procedural crankset, chainring and pedals stay, at the custom bike's bottom bracket.
func _use_custom_bike(d: Dictionary) -> void:
	if d.has("scene"):
		_use_scene_bike(d)
		return
	for c in bike.get_children():
		if c != crankset and c != pedal_l and c != pedal_r and c != _chainring:
			(c as Node3D).visible = false
	if _chainring:
		_chainring.material_override = mats["chain"]   # dark, like the model's own chainring
		_chainring.visible = not d.has("grips")        # a fit-card bike keeps its modelled chainring
	var frame := MeshInstance3D.new()
	frame.mesh = d["frame"]
	bike.add_child(frame)
	_bike_frame_mi = frame
	if KIT_COLOURS.has(frame_colour_name()) and d.has("paint_ref") and not ghost:
		frame.material_override = _frame_material(d)
	if d.has("ring"):
		# The model's own chainset (rings, spider, both arms; right arm up at crank angle 0) turns
		# with the cranks in place of the two procedural arm tubes.
		for c in crankset.get_children():
			(c as Node3D).visible = false
		var ring := MeshInstance3D.new()
		ring.mesh = d["ring"]
		crankset.add_child(ring)
	# Headset spacers under a raised stem: 10 mm rings (the stack split evenly) with hairline gaps.
	var sp: Dictionary = d.get("spacer", {})
	var sp_len: float = float(sp.get("len", 0.0))
	if sp_len > 0.002:
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.05, 0.05, 0.055)
		sm.roughness = 0.4
		sm.metallic = 0.3
		var dir: Vector3 = sp["dir"]
		# The stack starts 3 mm under the cut, over the seam where the lifted stem base came away.
		var base: Vector3 = (sp["base"] as Vector3) - dir * 0.003
		sp_len += 0.003
		var n := maxi(1, int(round(sp_len / 0.01)))
		var each := sp_len / n
		var hull: PackedVector2Array = sp.get("hull", PackedVector2Array())
		if hull.size() >= 3:
			var mi := MeshInstance3D.new()
			mi.mesh = _spacer_mesh(base, dir, sp["e1"], sp["e2"], hull, n, each)
			mi.material_override = sm
			bike.add_child(mi)
		else:
			for i in n:
				var ring := _tube(bike, base + dir * (each * i + 0.0005), base + dir * (each * (i + 1) - 0.0005),
					float(sp["r"]), sm)
				(ring.mesh as CylinderMesh).radial_segments = 20
	for which in ["rear", "front"]:
		var pivot := Node3D.new()
		pivot.position = d["hub_r"] if which == "rear" else d["hub_f"]
		var w := MeshInstance3D.new()
		w.mesh = d[which]
		pivot.add_child(w)
		bike.add_child(pivot)
		if which == "rear":
			rear_wheel = pivot
		else:
			front_wheel = pivot
	_custom_bike = true

## Where the feet meet the pedals: a scene bike's own cranks and pedals (its card), else the game's.
func _set_pedals(d: Dictionary) -> void:
	pedal_x = float(d.get("pedal_x", PEDAL_X))
	crank_len = float(d.get("crank", CRANK))
	sole_h = float(d.get("sole", 0.022))
	ball_out = float(d.get("ball_out", 0.01))

## A scene bike (custom_rider.gd "scene bikes"): the whole procedural bike is hidden and the bike's
## own scene stands in its place, turned to face -Z and scaled to the frame size; animate() turns
## its pivots (_turn_scene_bike). The saddle (and its post) are moved to the fit, the cockpit takes
## a stretched copy of its mesh for a shorter / longer stem, the frame takes the Garage's colour.
func _use_scene_bike(d: Dictionary) -> void:
	for c in bike.get_children():
		(c as Node3D).visible = false
	var k: float = d["scale"]
	var card: Dictionary = d["card"]
	var holder := Node3D.new()
	holder.basis = Basis(Vector3.UP, PI).scaled(Vector3.ONE * k)
	bike.add_child(holder)
	var root := (d["scene"] as PackedScene).instantiate() as Node3D
	holder.add_child(root)
	var names := {"lean": "Lean", "crank": "Crank", "pedal_l": "Pedal_L", "pedal_r": "Pedal_R", "axle_f": "Axle_Front",
		"axle_r": "Axle_Rear", "steering": "Steering"}
	_sb = {"clips": d.get("clips", {}), "root": root, "paint": card.get("paint", {})}
	for key in names:
		var n := root.find_child(str(names[key]), true, false) as Node3D
		if n == null:
			# a scene without that pivot: a loose node stands in, so animate() needs no checks
			n = Node3D.new()
			root.add_child(n)
		_sb[key] = n
	# Saddle to the fit (the rider's own axes -> the scene's, which faces the other way and is scaled).
	var slide: Vector3 = d.get("slide", Vector3.ZERO)
	if slide.length() > 0.0005:
		var sp := Vector3(-slide.x, slide.y, -slide.z) / k
		var seat_nodes: Array = card.get("saddle_nodes", ["Saddle"])
		for nn in seat_nodes:
			var node := root.find_child(str(nn), true, false) as Node3D
			if node == null:
				continue
			if sp.y > 0.004 and str(nn) == str(card.get("post_node", "")) and seat_nodes.size() > 1:
				# A raised post would show its lower end: a second post stays where it was (the two
				# overlap, and read as one longer post).
				var twin := node.duplicate() as Node3D
				node.get_parent().add_child(twin)
			node.position += sp
	if d.has("cockpit_mesh"):
		var ck := root.find_child("Cockpit", true, false) as MeshInstance3D
		if ck != null:
			ck.mesh = d["cockpit_mesh"]
	# Garage > Wheels: the bike's 50 mm carbon pair in place of its standard wheels.
	if Settings.wheel_set == "deep" and d.has("wheels_deep"):
		for part in [["front", "Wheel_Front"], ["rear", "Wheel_Rear"]]:
			var wn := root.find_child(str(part[1]), true, false) as MeshInstance3D
			if wn != null:
				wn.mesh = (d["wheels_deep"] as Dictionary)[part[0]]
	if KIT_COLOURS.has(frame_colour_name()) and not ghost:
		_paint_scene_bike(root, card.get("paint", {}))
	_custom_bike = true

## A textured scene bike's paint recoloured: texels close to the frame's own paint colour take the
## chosen colour (lettering and bare metal keep theirs), except inside the card's "keep" boxes (the
## mesh's own space): parts modelled into the frame that happen to be the paint's colour, such as a
## black derailleur on a black frame.
const SCENE_PAINT_SHADER := "
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D orm_tex : filter_linear_mipmap;
uniform bool use_normal = false;
uniform bool use_orm = false;
uniform float rough = 0.5;
uniform vec3 paint_ref = vec3(0.06);     // the frame's own paint (sRGB)
uniform float paint_ref_l = 0.005;       // its brightness (linear)
uniform vec3 tint : source_color = vec3(1.0);
uniform int n_keep = 0;
uniform vec3 keep_lo[6];
uniform vec3 keep_hi[6];
// HD-2D sprite pass (F2, rider.gd _sprite_paint): paint texels write the paint code, id SPRITE_PAINT_ID 14 =
// ((14 + 0.5) / 16, (0 + 0.5) / 8, 0.5), the rest their own colour, as the kit's PIECE_SHADER writes its codes
uniform bool sprite_ids = false;
uniform bool sprite_view = false;
varying vec3 lp;
// nr_srgb: on the Compatibility renderer (SRGB_IN, set where the shader is made: _srgb_in) hinted colours and textures
// arrive still sRGB-coded. They are decoded here, the work is done in linear light as on Forward+, and ALBEDO is
// coded again at the end (sprite_rider.gd _nr_code reads the nr_srgb mark and decodes it for the sprite's cameras).
vec3 s2l_(vec3 v) {
	return mix(v / 12.92, pow((max(v, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), v));
}
vec3 l2s_(vec3 v) {
	v = max(v, vec3(0.0));
	return mix(v * 12.92, 1.055 * pow(v, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), v));
}
void vertex() {
	lp = VERTEX;
}
void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb;
	vec3 tint_l = tint;
#ifdef SRGB_IN
	c = s2l_(c);
	tint_l = s2l_(tint);
#endif
	vec3 srgb = pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
	float w = 1.0 - smoothstep(0.10, 0.20, distance(srgb, paint_ref));
	for (int i = 0; i < n_keep; i++) {
		vec3 d = max(keep_lo[i] - lp, lp - keep_hi[i]);
		w *= smoothstep(-0.003, 0.003, max(d.x, max(d.y, d.z)));
	}
	if (sprite_ids) {
		ALBEDO = w > 0.5 ? (sprite_view ? vec3(1.0, 0.0, 1.0) : vec3(0.90625, 0.0625, 0.5)) : c;
		ROUGHNESS = w > 0.5 ? 0.3 : rough;
		if (use_normal && w <= 0.5) {
			NORMAL_MAP = texture(normal_tex, UV).rgb;
		}
	} else {
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = mix(c, tint_l * clamp((l + 0.03) / (paint_ref_l + 0.03), 0.4, 1.6), w);
	if (use_normal) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
	}
	if (use_orm) {
		vec3 o = texture(orm_tex, UV).rgb;
		ROUGHNESS = mix(o.g, 0.3, w);
		METALLIC = o.b * (1.0 - w);
	} else {
		ROUGHNESS = mix(rough, 0.3, w);
	}
	}
#ifdef SRGB_IN
	ALBEDO = l2s_(ALBEDO);
#endif
}
"
static var _scene_paint_shader: Shader = null

## The Compatibility renderer (the web build) hands a shader its hinted (source_color) colours and textures still
## sRGB-coded; the paint shaders take SRGB_IN there and decode them. (4 Dec 2026: in a browser the paint was never
## found, so a Garage frame colour did not take.)
static func _srgb_in(code: String) -> String:
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		return code
	return code.replace("shader_type spatial;", "shader_type spatial;\n#define SRGB_IN")

## F2: a plain material writing the paint code (a scene bike whose paint is a named plain-colour material).
static var _paint_code_mat: ShaderMaterial = null
static func _paint_code_material() -> ShaderMaterial:
	if _paint_code_mat == null:
		var sh := Shader.new()
		sh.code = "shader_type spatial;
render_mode cull_disabled;
void fragment() { ALBEDO = vec3(%.6f, 0.0625, 0.5); ROUGHNESS = 0.3; }
" % ((SPRITE_PAINT_ID + 0.5) / 16.0)
		_paint_code_mat = ShaderMaterial.new()
		_paint_code_mat.shader = sh
	return _paint_code_mat

## Garage "Frame colour" on a scene bike. A bike of plain-colour materials names its paint material
## (card paint.materials): every surface that uses it takes the colour. A textured bike names the
## nodes that carry paint (paint.nodes), the paint's own colour (paint.ref, sRGB) and, per node, the
## boxes that keep their colours (paint.keep: [x0, y0, z0, x1, y1, z1] in that mesh's space).
## `sprite` (F2): for the pixel sprite's pass instead: paint writes SPRITE_PAINT_ID (the Garage colour, if any,
## is the post pass's business: kit_lab[14]), the keep boxes are left out (see _sprite_paint).
func _paint_scene_bike(root: Node3D, paint: Dictionary, sprite := false) -> void:
	var ref: Array = paint.get("ref", [0.06, 0.06, 0.06])
	var ref_c := Color(float(ref[0]), float(ref[1]), float(ref[2]))
	var colour: Color = KIT_COLOURS.get(frame_colour_name(), ref_c.srgb_to_linear())
	var by_name: Array = paint.get("materials", [])
	var painted := {}
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(si) as BaseMaterial3D
			if src == null or not (src.resource_name in by_name):
				continue
			if not painted.has(src):
				if sprite:
					painted[src] = _paint_code_material()
				else:
					var m := src.duplicate() as BaseMaterial3D
					m.albedo_color = colour
					painted[src] = m
			mi.set_surface_override_material(si, painted[src])
	var keep_all: Dictionary = paint.get("keep", {})
	for nn in (paint.get("nodes", []) as Array):
		var mi := root.find_child(str(nn), true, false) as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(si) as BaseMaterial3D
			if src == null or src.albedo_texture == null:
				continue
			if _scene_paint_shader == null:
				_scene_paint_shader = Shader.new()
				_scene_paint_shader.code = _srgb_in(SCENE_PAINT_SHADER)
			var sm := ShaderMaterial.new()
			sm.shader = _scene_paint_shader
			sm.set_shader_parameter("albedo_tex", src.albedo_texture)
			sm.set_shader_parameter("rough", src.roughness)
			if src.normal_enabled and src.normal_texture != null:
				sm.set_shader_parameter("normal_tex", src.normal_texture)
				sm.set_shader_parameter("use_normal", true)
			if src.roughness_texture != null:
				sm.set_shader_parameter("orm_tex", src.roughness_texture)
				sm.set_shader_parameter("use_orm", true)
			sm.set_shader_parameter("paint_ref", Vector3(ref_c.r, ref_c.g, ref_c.b))
			sm.set_shader_parameter("paint_ref_l", ref_c.srgb_to_linear().get_luminance())
			sm.set_shader_parameter("tint", colour)
			sm.set_shader_parameter("sprite_ids", sprite)
			sm.set_shader_parameter("sprite_view", _sprite_view)
			var lo: Array = []
			var hi: Array = []
			for b in ([] if sprite else (keep_all.get(str(nn), []) as Array)):
				if (b as Array).size() == 6 and lo.size() < 6:
					lo.append(Vector3(float(b[0]), float(b[1]), float(b[2])))
					hi.append(Vector3(float(b[3]), float(b[4]), float(b[5])))
			sm.set_shader_parameter("n_keep", lo.size())
			while lo.size() < 6:
				lo.append(Vector3.ZERO)
				hi.append(Vector3.ZERO)
			sm.set_shader_parameter("keep_lo", lo)
			sm.set_shader_parameter("keep_hi", hi)
			mi.set_surface_override_material(si, sm)

## A scene bike's clip table (card "clips": pedal_l / pedal_r = that pedal's toes-down tilt, lean = the
## bike's lean to the right, degrees) at a phase (0..1, 0 = the LEFT pedal at the top), seated blended
## to standing by `stand`.
func _clip_table(what: String, phase: float, stand: float) -> float:
	var clips: Dictionary = _sb.get("clips", {})
	var out := 0.0
	for key in ["seated", "standing"]:
		var w := (1.0 - stand) if key == "seated" else stand
		var c: Dictionary = clips.get(key, {})
		var vals: Array = c.get(what, [])
		if w <= 0.0 or vals.is_empty():
			continue
		var x := fposmod(phase, 1.0) * vals.size()
		var i0 := int(x) % vals.size()
		out += w * lerpf(float(vals[i0]), float(vals[(i0 + 1) % vals.size()]), x - floorf(x))
	return out

## A scene bike's pivots for this frame, in its own axes (x = the rider's left, z = forward): wheels,
## cranks (its angle 0 = the LEFT pedal at the top), bars, and the pedals flat under the shoes - by the
## clips' own tilt where a clip is playing, by the solved foot's otherwise. The standing clip rocks
## the bike through its Lean pivot.
func _turn_scene_bike(steer: float, feet: Dictionary) -> void:
	var th := fposmod(_cd + PI, TAU)
	(_sb["axle_f"] as Node3D).rotation.x = _spin
	(_sb["axle_r"] as Node3D).rotation.x = _spin
	(_sb["crank"] as Node3D).rotation.x = th
	(_sb["steering"] as Node3D).rotation.y = -steer
	var stand := smoothstep(0.15, 0.85, float(_pos["stand"]))
	var ph := th / TAU
	var tilt_l: float = (feet[-1.0] as Dictionary)["alpha"]
	var tilt_r: float = (feet[1.0] as Dictionary)["alpha"]
	if _clip_w > 0.0:
		tilt_l = lerpf(tilt_l, deg_to_rad(_clip_table("pedal_l", ph, stand)), _clip_w)
		tilt_r = lerpf(tilt_r, deg_to_rad(_clip_table("pedal_r", ph, stand)), _clip_w)
	(_sb["pedal_l"] as Node3D).rotation = Vector3(-th + tilt_l, 0, 0)
	(_sb["pedal_r"] as Node3D).rotation = Vector3(-th + tilt_r, 0, 0)
	(_sb["lean"] as Node3D).rotation.z = deg_to_rad(_clip_table("lean", ph, stand)) * _clip_w

## A stack of n spacers shaped like the head tube's outline (hull, in the plane (e1, e2) square to
## the steering axis), each `each` metres tall with a 1 mm hairline gap, standing on `base`.
func _spacer_mesh(base: Vector3, dir: Vector3, e1: Vector3, e2: Vector3, hull: PackedVector2Array, n: int,
		each: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c2 := Vector2.ZERO
	for q in hull:
		c2 += q
	c2 /= hull.size()
	var tri := func(a: Vector3, b: Vector3, c: Vector3, nrm: Vector3) -> void:
		# Godot's front faces are clockwise seen from the normal side.
		if (b - a).cross(c - a).dot(nrm) > 0.0:
			var t := b
			b = c
			c = t
		for p in [a, b, c]:
			st.set_normal(nrm)
			st.add_vertex(p)
	var at := func(q: Vector2, h: float) -> Vector3:
		return base + e1 * q.x + e2 * q.y + dir * h
	var m := hull.size()
	for i in n:
		var h0 := each * i + 0.0005
		var h1 := each * (i + 1) - 0.0005
		for j in m:
			var qa := hull[j]
			var qb := hull[(j + 1) % m]
			var mid := (qa + qb) * 0.5 - c2
			var edge := qb - qa
			var out2 := Vector2(edge.y, -edge.x).normalized()
			if out2.dot(mid) < 0.0:
				out2 = -out2
			var nrm: Vector3 = (e1 * out2.x + e2 * out2.y).normalized()
			var a0: Vector3 = at.call(qa, h0)
			var b0: Vector3 = at.call(qb, h0)
			var a1: Vector3 = at.call(qa, h1)
			var b1: Vector3 = at.call(qb, h1)
			tri.call(a0, b0, b1, nrm)
			tri.call(a0, b1, a1, nrm)
			# Top and bottom faces (fans from the centre).
			tri.call(at.call(c2, h1), a1, b1, dir)
			tri.call(at.call(c2, h0), a0, b0, -dir)
	return st.commit()

## Rig the custom body and hide the procedural one (its parts are still posed, just not drawn).
func _use_custom_body(path: String, h: float) -> void:
	var data := CustomRider.load_body(path, h)
	if data.is_empty():
		return
	for p in parts.values():
		(p as Node3D).visible = false
	var pd := _proportioned(data)
	_rest = pd["rest"]
	_prop = pd["prop"]
	_prop_pre = {}
	# A flat skeleton (no parents, identity binds): each bone's pose is "rest space -> posed space".
	# The bone list is the guessed rig's or the pre-rigged body's.
	var names: Array = data.get("bones", CustomRider.BONES)
	_skel = Skeleton3D.new()
	for b in names:
		_skel.add_bone(b)
	bike.add_child(_skel)
	var skin := Skin.new()
	for i in names.size():
		skin.add_bind(i, Transform3D.IDENTITY)
	var mi := MeshInstance3D.new()
	mi.mesh = data["mesh"]
	mi.skin = skin
	_skel.add_child(mi)
	mi.skeleton = NodePath("..")
	_tex_rider = bool(CustomRider.sprite_rules(path).get("textured", false))
	_tex_plain = {}
	var plain_rules: Variant = CustomRider.sprite_rules(path).get("plain", {})
	if plain_rules is Dictionary:
		for k in plain_rules:
			_tex_plain[int(k)] = Color.html(str(plain_rules[k]))
	if not ghost and names.has("head") and not _tex_rider:
		# (the nose tip also places the plain-colour face's features: found with or without glasses - without them
		# Clive's face was blank, 3 Dec 2026)
		_face_nose = _nose_tip(mi.mesh as ArrayMesh, data)
		_helm = _helmet_fit(mi.mesh as ArrayMesh, data)
	elif not ghost and names.has("head") and bool(CustomRider.sprite_rules(path).get("clean_helmet", false)) and not OS.get_cmdline_user_args().has("--helmet-clean=0"):
		# a pixel rider's helmet drawn as Clive's clean shell (owner, 6 Dec 2026: "helmet ... still a bit glitchy"):
		# sprite json "clean_helmet"; the face stays the model's own texture
		_helm = _helmet_fit(mi.mesh as ArrayMesh, data)
	if not ghost and Settings.glasses != "none" and names.has("head") and not data.get("own_glasses", false) and not _tex_rider:
		_add_glasses(mi.mesh as ArrayMesh, data)
	if data.has("kit_mask_tex"):
		mi.material_override = _kit_material(data)
	elif data.has("pieces") and not ghost:
		# (a ghost is drawn in one translucent material anyway; recoloured pieces under it only made
		# the renderer complain about freed materials when the ghost went away)
		_colour_pieces(mi, data)
	_body_mi = mi
	_body_data = data
	if mi.material_override == null:
		_add_jersey_pattern(mi, data)
		_add_bib_band(mi, data)
	_sprite_map = CustomRider.sprite_rules(path).get("ids", {})
	_hd_setup(mi.mesh as ArrayMesh, data)
	if sprite_ids:
		_apply_sprite_ids()

## Jersey patterns (HD-2D, 2 Dec 2026; owner: "i want a level of customization"; Garage > Pattern / Pattern colour,
## Settings.jersey_pattern / jersey_color2). The body's jersey surface is copied once per body into a mesh of its
## own with each vertex's REST position in UV2 (x = height up the jersey, 0 hem .. 1 collar; y = across the body in
## metres, the sleeves beyond SLEEVE_X): skinning moves the vertices before a shader sees them, so the rest pose has
## to travel with the mesh. That copy is skinned to the same skeleton and drawn with JERSEY_SHADER; the body's own
## jersey surface is hidden. Colours (jersey_pattern_colours): the jersey colour, the pattern colour ("auto" =
## white on a dark jersey, navy on a light one) and the bib shorts' colour as the third (navy / black / grey when
## it would match one of the others).
const SLEEVE_X := 0.20          # m: rest |x| beyond this is sleeve (the torso is at most 0.195 wide each side)
## A clean hem (owner: "the Hoops pattern's bottom edge at the shorts is ragged"; it was ragged on a plain jersey
## too, only less visible). The HD cyclist's jersey mesh (hd_cyclist.glb) has a SAWTOOTH hem: its lowest vertices
## alternate 2-3 cm up and down (0.932 / 0.960 m at the back sides, 1.000 / 1.018 at the sides), and the bib shorts'
## top cuts through it. On that body (kit with its own glasses, data.own_glasses) the jersey copy is used for a plain
## jersey too, and JERSEY_SHADER cuts its hem on a smooth line - HEM_FRONT_T of the jersey's height (t, 0 = its
## lowest vertex .. 1 its top) round the front and sides, HEM_BACK_T at the back, eased between HEM_A0 and HEM_A1
## (angle round the torso from the front, in degrees) - always over the shorts' top edge (they reach 1.017-1.042 m in
## front, 0.960 at the back), and stands the jersey out by JERSEY_GROW (HEM_GROW more near the hem) so the shorts
## can't show through it.
const JERSEY_GROW := 0.004
const HEM_GROW := 0.010
const HEM_FRONT_T := 0.158      # 1.016 m on the 0.932 .. 1.463 m jersey
const HEM_BACK_T := 0.034       # 0.950 m (was 0.049 = 0.958 m, 2 mm over the shorts: out of the saddle the hips rock and a
                                # sliver of skin showed at the back of the waist; the mesh's sawtooth notches below 0.960 m are
                                # under one art pixel deep)
const HEM_A0 := 100.0
const HEM_A1 := 115.0
const CUFF_X := 0.275           # m: and beyond this the sleeve's cuff (the sleeve ends at 0.31)
const JERSEY_SHADER := "
shader_type spatial;
render_mode cull_back;
// nr_srgb: these colours come in hinted, so on the Compatibility renderer ALBEDO here is sRGB-coded; sprite_rider.gd
// _nr_code reads this mark and decodes it for the sprite's cameras (4 Dec 2026: the jersey came out pale in a browser)
uniform vec3 c1 : source_color = vec3(0.8, 0.12, 0.12);
uniform vec3 c2 : source_color = vec3(0.93);
uniform vec3 c3 : source_color = vec3(0.06, 0.10, 0.28);
uniform int pattern = 1;            // 0 plain, 1 hoops, 2 chest band, 3 sash, 4 team
uniform float sleeve_x = 0.20;
uniform float cuff_x = 0.275;
uniform float height_m = 0.53;      // the jersey's height in the rest pose
uniform float rough = 0.72;
uniform float grow = 0.0;           // m: the jersey stands this far out of the body (JERSEY_GROW)
uniform bool hem_on = false;        // the clean hem cut (UV.x = angle round the torso from the front / 180 deg)
uniform vec4 hem = vec4(0.158, 0.049, 0.556, 0.639);   // front t, back t, from angle, to angle (HEM_* / 180)
uniform float hem_grow = 0.0;
float hem_t(float a) {
	return mix(hem.x, hem.y, smoothstep(hem.z, hem.w, a));
}
void vertex() {
	float g = grow;
	if (hem_on && abs(UV2.y) < sleeve_x) {
		g += hem_grow * (1.0 - smoothstep(hem_t(UV.x), hem_t(UV.x) + 0.22, UV2.x));
	}
	VERTEX += NORMAL * g;
}
void fragment() {
	float t = UV2.x;
	float x = UV2.y;
	float ax = abs(x);
	if (hem_on && ax < sleeve_x && t < hem_t(UV.x)) {
		discard;
	}
	vec3 c = c1;
	if (pattern == 0) {
		c = c1;
	} else if (pattern == 4) {
		// Team (the kit in the reference GIF): shoulders, upper chest and sleeves in the pattern colour, a white
		// band low on each sleeve over a cuff in the jersey colour, a white piping line under the yoke, the body in
		// the jersey colour
		if (ax > sleeve_x) {
			c = ax > cuff_x + 0.008 ? c1 : (ax > cuff_x - 0.022 ? vec3(0.93) : c2);
		} else {
			c = t > 0.66 ? c2 : (t > 0.635 ? vec3(0.93) : c1);
		}
	} else if (ax > sleeve_x) {
		c = ax > cuff_x ? c2 : c1;
	} else if (pattern == 1) {
		// hoops: jersey colour, pattern colour, the third colour, pattern colour, jersey colour
		c = t < 0.34 ? c1 : (t < 0.45 ? c2 : (t < 0.61 ? c3 : (t < 0.72 ? c2 : c1)));
	} else if (pattern == 2) {
		// a broad chest band in the pattern colour, edged with the third colour
		if (t > 0.55 && t < 0.80) {
			c = (t < 0.585 || t > 0.765) ? c3 : c2;
		}
	} else if (pattern == 3) {
		// a sash from one shoulder to the other hip, edged with the third colour
		float ad = abs((t - 0.5) * height_m - 1.25 * x);
		c = ad < 0.05 ? c2 : (ad < 0.068 ? c3 : c1);
	}
	ALBEDO = c;
	ROUGHNESS = rough;
}
"
static var _jersey_shader: Shader = null

## [jersey colour, pattern colour, third colour] (sRGB), from Settings.
static func jersey_pattern_colours() -> Array:
	var c1: Color = JERSEYS.get(Settings.jersey_color, Color(0.18, 0.28, 0.52))
	var c2: Color = KIT_COLOURS["white"] if c1.get_luminance() < 0.6 else KIT_COLOURS["navy"]
	if KIT_COLOURS.has(Settings.jersey_color2):
		c2 = KIT_COLOURS[Settings.jersey_color2]
	var c3: Color = KIT_COLOURS.get(Settings.shorts_color, KIT_COLOURS["black"])
	for alt in [KIT_COLOURS["navy"], KIT_COLOURS["black"], KIT_COLOURS["grey"]]:
		if _col_d(c3, c1) > 0.25 and _col_d(c3, c2) > 0.25:
			break
		c3 = alt
	return [c1, c2, c3]

static func _col_d(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()

static func _hidden_material() -> StandardMaterial3D:
	var hm := StandardMaterial3D.new()
	hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	hm.alpha_scissor_threshold = 0.5
	hm.albedo_color = Color(0, 0, 0, 0)
	return hm

func _add_jersey_pattern(mi: MeshInstance3D, data: Dictionary) -> void:
	var pat := Settings.JERSEY_PATTERNS.find(str(Settings.jersey_pattern))
	var hem_body: bool = data.get("own_glasses", false)     # the HD cyclist: a plain jersey gets the clean hem too
	if ghost or pat < 0 or (pat == 0 and not hem_body) or _skel == null or not data.has("pieces"):
		return
	var mesh := mi.mesh as ArrayMesh
	if mesh == null:
		return
	var si := -1
	for i in mesh.get_surface_count():
		if str((data["pieces"] as Dictionary).get(mesh.surface_get_name(i), "")) == "jersey":
			si = i
			break
	if si < 0:
		return
	if not (data.get("jersey_rest_mesh") is ArrayMesh):
		var arr := mesh.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if vs.is_empty():
			return
		var y0 := INF
		var y1 := -INF
		for v in vs:
			y0 = minf(y0, v.y)
			y1 = maxf(y1, v.y)
		var uv2 := PackedVector2Array()
		uv2.resize(vs.size())
		for i in vs.size():
			uv2[i] = Vector2((vs[i].y - y0) / maxf(y1 - y0, 1e-3), vs[i].x)
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		# UV: x = the angle round the torso from its front / 180 deg (the clean hem's line). The torso's middle
		# (z) at the hem, and which way is the front: the side where the hem is higher (a jersey's drop tail).
		var zmin := INF
		var zmax := -INF
		for v in vs:
			if absf(v.x) < SLEEVE_X and v.y < y0 + 0.2 * (y1 - y0):
				zmin = minf(zmin, v.z)
				zmax = maxf(zmax, v.z)
		var cz := (zmin + zmax) * 0.5 if zmax > zmin else 0.0
		var low_f := INF
		var low_b := INF
		for v in vs:
			if absf(v.x) < 0.05:
				if v.z > cz:
					low_f = minf(low_f, v.y)
				else:
					low_b = minf(low_b, v.y)
		var fs := 1.0 if low_f >= low_b else -1.0
		var uv := PackedVector2Array()
		uv.resize(vs.size())
		for i in vs.size():
			uv[i] = Vector2(absf(atan2(vs[i].x, (vs[i].z - cz) * fs)) / PI, 0.0)
		arr[Mesh.ARRAY_TEX_UV] = uv
		var jm := ArrayMesh.new()
		jm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, mesh.surface_get_format(si) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
		data["jersey_rest_mesh"] = jm
		data["jersey_rest_h"] = y1 - y0
	if _jersey_shader == null:
		_jersey_shader = Shader.new()
		_jersey_shader.code = JERSEY_SHADER
	var sm := ShaderMaterial.new()
	sm.shader = _jersey_shader
	var cols := jersey_pattern_colours()
	sm.set_shader_parameter("c1", cols[0])
	sm.set_shader_parameter("c2", cols[1])
	sm.set_shader_parameter("c3", cols[2])
	sm.set_shader_parameter("pattern", pat)
	sm.set_shader_parameter("sleeve_x", SLEEVE_X)
	sm.set_shader_parameter("cuff_x", CUFF_X)
	sm.set_shader_parameter("height_m", float(data.get("jersey_rest_h", 0.53)))
	sm.set_shader_parameter("grow", JERSEY_GROW)
	sm.set_shader_parameter("hem_on", hem_body)
	sm.set_shader_parameter("hem", Vector4(HEM_FRONT_T, HEM_BACK_T, HEM_A0 / 180.0, HEM_A1 / 180.0))
	sm.set_shader_parameter("hem_grow", HEM_GROW)
	var jmi := MeshInstance3D.new()
	jmi.name = "JerseyPattern"
	jmi.mesh = data["jersey_rest_mesh"]
	jmi.skin = mi.skin
	jmi.material_override = sm
	_skel.add_child(jmi)
	jmi.skeleton = NodePath("..")
	mi.set_surface_override_material(si, _hidden_material())
	_jersey_mi = jmi
	_jersey_si = si

## The bib band (owner, 2 Dec 2026: "Check rider moving and out the saddle"). Out of the saddle the pelvis turns under
## the spine and the waist opens between the jersey's hem and the shorts' top edge. The HD cyclist is HOLLOW under its
## clothes (no skin there), so the gap is a hole: whatever is in front of the rider shows through it (an arm, a thigh,
## the road), a few pixels of the wrong colour at the back of the waist. A lower hem cannot close it (the jersey
## mesh's sawtooth notches reach 0.960 m, the shorts' own top edge). Real bib shorts carry on up under the jersey, so
## the top of the shorts (everything above BIB_FROM, rest height) is drawn once more BIB_UP higher and BIB_IN in from
## its surface, with the same bones: a taller waistband under the jersey (which stands 4-14 mm out there). Hidden with
## the jersey copy in the ID-coded sprite looks.
const BIB_FROM := 0.90
const BIB_UP := 0.03
const BIB_IN := 0.003

func _add_bib_band(mi: MeshInstance3D, data: Dictionary) -> void:
	if ghost or _skel == null or not data.get("own_glasses", false) or not data.has("pieces"):
		return
	var mesh := mi.mesh as ArrayMesh
	if mesh == null:
		return
	if not data.has("bib_rest_mesh"):
		data["bib_rest_mesh"] = null
		var si := -1
		for i in mesh.get_surface_count():
			if str((data["pieces"] as Dictionary).get(mesh.surface_get_name(i), "")) == "shorts":
				si = i
				break
		if si >= 0:
			var arr := mesh.surface_get_arrays(si)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var n := vs.size()
			if n > 0 and arr[Mesh.ARRAY_NORMAL] != null and arr[Mesh.ARRAY_BONES] != null and arr[Mesh.ARRAY_WEIGHTS] != null:
				var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				var bs: Array = Array(arr[Mesh.ARRAY_BONES])
				var ws: Array = Array(arr[Mesh.ARRAY_WEIGHTS])
				var per: int = bs.size() / n
				var ind := PackedInt32Array()
				if arr[Mesh.ARRAY_INDEX] != null and (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() > 0:
					ind = arr[Mesh.ARRAY_INDEX]
				else:
					ind.resize(n)
					for i in n:
						ind[i] = i
				var remap := {}
				var o_v := PackedVector3Array()
				var o_n := PackedVector3Array()
				var o_b := PackedInt32Array()
				var o_w := PackedFloat32Array()
				var o_i := PackedInt32Array()
				var top := -INF
				for t in range(0, ind.size() - 2, 3):
					if vs[ind[t]].y < BIB_FROM or vs[ind[t + 1]].y < BIB_FROM or vs[ind[t + 2]].y < BIB_FROM:
						continue
					for k in 3:
						var vi: int = ind[t + k]
						if not remap.has(vi):
							remap[vi] = o_v.size()
							# up, and in level (not along a normal that points up or down at the waistband's rim)
							var flat := Vector3(ns[vi].x, 0.0, ns[vi].z)
							if flat.length() > 0.01:
								flat = flat.normalized()
							o_v.append(vs[vi] + Vector3(0.0, BIB_UP, 0.0) - flat * BIB_IN)
							o_n.append(ns[vi])
							top = maxf(top, vs[vi].y)
							for q in per:
								o_b.append(int(bs[vi * per + q]))
								o_w.append(float(ws[vi * per + q]))
						o_i.append(int(remap[vi]))
				if o_i.size() >= 3:
					var out := []
					out.resize(Mesh.ARRAY_MAX)
					out[Mesh.ARRAY_VERTEX] = o_v
					out[Mesh.ARRAY_NORMAL] = o_n
					out[Mesh.ARRAY_BONES] = o_b
					out[Mesh.ARRAY_WEIGHTS] = o_w
					out[Mesh.ARRAY_INDEX] = o_i
					var bm := ArrayMesh.new()
					bm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out, [], {}, mesh.surface_get_format(si) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
					data["bib_rest_mesh"] = bm
					print("Bib band: %d triangles of the shorts above %.2f m (their top %.3f m) drawn %.0f mm higher" % [o_i.size() / 3, BIB_FROM, top, BIB_UP * 1000.0])
	if not (data["bib_rest_mesh"] is ArrayMesh):
		if not data.has("bib_none_said"):
			data["bib_none_said"] = true
			print("Bib band: none (no shorts surface with weights above %.2f m)" % BIB_FROM)
		return
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.10, 0.12, 0.18)
	if Settings.shorts_color != "black":
		pm.albedo_color = KIT_COLOURS.get(Settings.shorts_color, Color(0.10, 0.12, 0.18))
	pm.roughness = 0.72
	var bmi := MeshInstance3D.new()
	bmi.name = "BibBand"
	bmi.mesh = data["bib_rest_mesh"]
	bmi.skin = mi.skin
	bmi.material_override = pm
	bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_skel.add_child(bmi)
	bmi.skeleton = NodePath("..")
	_bib_mi = bmi

## Lens colours for Garage > Glasses (besides "standard", the model's own blue mirror, and "none").
const LENSES := {"smoke": Color(0.10, 0.10, 0.11), "red": Color(0.75, 0.12, 0.08), "gold": Color(0.85, 0.58, 0.12),
	"green": Color(0.10, 0.55, 0.25), "purple": Color(0.45, 0.15, 0.70), "clear": Color(0.75, 0.78, 0.80)}

## Cycling glasses (owner, 20 Nov 2026: "add socks and glasses, allow colours to change"): the Meshy model
## in assets/models/glasses (any size: it is scaled to the head from its own bounds; its lens faces +Z)
## rides on the head bone, turned to face -Z like the body. Where it sits comes from the body's own face in
## the rest pose: the nose tip (frontmost skin of the head) and the head's width at eye height, so it fits
## whatever height the rider is. Lens and frame colours through glasses.gdshader.
## The tip of the nose in the rest pose (facing -Z): the frontmost skin of the head near the middle; y = 100 when the
## body has no face to find.
func _nose_tip(mesh: ArrayMesh, data: Dictionary) -> Vector3:
	var none := Vector3(0.0, 100.0, 0.0)
	if mesh == null or not data.has("rest"):
		return none
	var rest: Dictionary = data["rest"]
	var head_y: float = (rest["head_p"] as Vector3).y if rest.has("head_p") else 1.62
	var nose := Vector3(0, 0, 1e9)
	for si in mesh.get_surface_count():
		if str((data.get("pieces", {}) as Dictionary).get(mesh.surface_get_name(si), "")) != "skin":
			continue
		var va: PackedVector3Array = mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
		for v in va:
			if v.y > head_y and v.y < head_y + 0.14 and v.z < nose.z and absf(v.x) < 0.02:
				nose = v
	return nose if nose.z < 1e8 else none

## THE CLEAN HELMET (owner, 4 Dec 2026: "work on the helmet to make it as sharp and clean as possible"). The model's
## helmet is a real one: dozens of small vent holes, ribs, dark paint inside them, a cradle and scalp showing through.
## At ~25 art pixels tall all that came out as scratchy dotted lines and speckle. In the crisp pixel pass it is now
## drawn as a pixel artist would: ONE smooth dome in clean tone bands, a few bold dark vents, a clean rim.
##   _helmet_fit (here): the shell's dome at rest - it is very nearly an ellipsoid - and its rim line along the helmet.
##   PIECE_SHADER helm_*: every fragment of the helmet's shell (and of the scalp seen through its holes) above the rim
##     line takes the shell's plain colour and the ELLIPSOID's normal (so the tones run in smooth bands and nothing
##     inside creases), marked with roughness 0.93; the vents are drawn by formula on the dome (HELM_SLOTS,
##     HELM_PORTS), marked as the drawn chain's dark tone.
##   cel_cyclist_post.gdshader crisp_pass: no lines between two helmet pixels.
## Vents, in the dome's own measure (along it -1 its front .. 1 its back; height 0 its middle .. 1 its crown; across
## 0 its middle .. 1 its side), both sides alike:
##   HELM_BARS  dashes for a camera at the side, each [height, from, to, half height]: two staggered rows, like
##              brickwork. They are a PATTERN ON THE PICTURE, set out in whole art pixels from the dome's centre
##              (height in its half height, from / to in its half length, towards its back), not slots on the dome:
##              level and the same size from any side camera and whatever the head's tilt;
##   HELM_SLOTS for a camera behind: a slot over the crown, each [half width (0 = two pixels), from, to, lowest height];
##   HELM_PORTS for a camera behind: upright ports in the back wall, each [across, half width, bottom, top] (whole
##              pixels across, alike both sides). Side-on the outer pair showed as slanting strokes: not drawn there.
const HELM_BARS := [[0.66, -0.41, -0.08, 0.053], [0.66, 0.08, 0.41, 0.053], [0.34, -0.62, -0.30, 0.053], [0.34, -0.16, 0.16, 0.053],
	[0.34, 0.30, 0.62, 0.053]]
const HELM_SLOTS := [[0.0, -0.45, 0.35, 0.55]]
const HELM_PORTS := [[0.21, 0.06, 0.03, 0.45], [0.56, 0.06, 0.03, 0.45]]
const HELM_RIM_N := 16

func _helmet_fit(mesh: ArrayMesh, data: Dictionary) -> Dictionary:
	if mesh == null or not data.has("pieces"):
		return {}
	var pts := PackedVector3Array()
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for si in mesh.get_surface_count():
		if str((data["pieces"] as Dictionary).get(mesh.surface_get_name(si), "")) != "helmet":
			continue
		var arr := mesh.surface_get_arrays(si)
		if arr[Mesh.ARRAY_COLOR] == null:
			continue                    # (no sprite codes: the shell cannot be told from its straps)
		var va: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		for vi in va.size():
			if absf(cols[vi].b - 0.5) < 0.1 and int(cols[vi].r * 16.0) == 5:
				pts.append(va[vi])
				lo = lo.min(va[vi])
				hi = hi.max(va[vi])
	if pts.size() < 200 or hi.z - lo.z < 0.1:
		return {}
	# the top and the rim per slice along the helmet
	var n := HELM_RIM_N
	var top := PackedFloat32Array()
	var rim := PackedFloat32Array()
	top.resize(n)
	rim.resize(n)
	top.fill(-INF)
	rim.fill(INF)
	for p in pts:
		var k := clampi(int((p.z - lo.z) / (hi.z - lo.z) * n), 0, n - 1)
		top[k] = maxf(top[k], p.y)
		rim[k] = minf(rim[k], p.y)
	# the top line is very nearly an ellipse: least squares of top = cy + ry * sqrt(1 - u * u), u = -1 .. 1 along it
	var sx := 0.0
	var sy := 0.0
	var sxx := 0.0
	var sxy := 0.0
	var m := 0.0
	for k in n:
		var u := (k + 0.5) / n * 2.0 - 1.0
		if absf(u) > 0.92 or top[k] < -1e8:
			continue
		var s := sqrt(1.0 - u * u)
		sx += s
		sy += top[k]
		sxx += s * s
		sxy += s * top[k]
		m += 1.0
	if m < 4.0 or absf(m * sxx - sx * sx) < 1e-9:
		return {}
	var ry := (m * sxy - sx * sy) / (m * sxx - sx * sx)
	var cy := (sy - ry * sx) / m
	if ry < 0.03:
		return {}
	for k in n:
		if rim[k] > 1e8:
			rim[k] = cy
	# behind its lowest point at the back the shell tucks UNDER itself: the last slices hold only the upper part of the
	# back wall, so their lowest point is not the rim (the wall's foot counted as underside: dark patches low on the
	# dome from behind). The rim line stays level from that lowest point to the back.
	var kb := n / 2
	for k in range(n / 2, n):
		if rim[k] < rim[kb]:
			kb = k
	for k in range(kb, n):
		rim[k] = rim[kb]
	var c := Vector3((lo.x + hi.x) * 0.5, cy, (lo.z + hi.z) * 0.5)
	var r := Vector3((hi.x - lo.x) * 0.5, ry, (hi.z - lo.z) * 0.5)
	print("Clean helmet: dome centre %s, radii %s (from %d shell vertices)" % [str(c.snapped(Vector3.ONE * 0.001)),
		str(r.snapped(Vector3.ONE * 0.001)), pts.size()])
	return {"c": c, "r": r, "z": Vector2(lo.z, hi.z), "rim": rim}

func _helm_uniforms(sm: ShaderMaterial) -> void:
	var slots: Array = HELM_SLOTS
	var ports: Array = HELM_PORTS
	var bars: Array = HELM_BARS
	for a in OS.get_cmdline_user_args():
		if a == "--helmet-clean=0":            # tests: the helmet as the model has it
			return
		if a.begins_with("--helmet-vents="):    # tests: other vents, "<bar>,<bar>;<slot>,<slot>;<port>,<port>", each a:b:c:d
			var parts := a.trim_prefix("--helmet-vents=").split(";")
			var lists := [[], [], []]
			for pi in mini(parts.size(), 3):
				for one in parts[pi].split(",", false):
					var f := one.split_floats(":")
					if f.size() == 4:
						(lists[pi] as Array).append([f[0], f[1], f[2], f[3]])
			bars = lists[0]
			slots = lists[1]
			ports = lists[2]
		if a.begins_with("--helmet-face="):     # tests: vents only where the dome faces the camera at least this much
			sm.set_shader_parameter("helm_face", float(a.trim_prefix("--helmet-face=")))
	var sv := PackedVector4Array()
	var pv := PackedVector4Array()
	var bv := PackedVector4Array()
	for i in 8:
		bv.append(Vector4(bars[i][0], bars[i][1], bars[i][2], bars[i][3]) if i < bars.size() else Vector4.ZERO)
	for i in 4:
		sv.append(Vector4(slots[i][0], slots[i][1], slots[i][2], slots[i][3]) if i < slots.size() else Vector4.ZERO)
	for i in 4:
		pv.append(Vector4(ports[i][0], ports[i][1], ports[i][2], ports[i][3]) if i < ports.size() else Vector4.ZERO)
	sm.set_shader_parameter("helm_c", _helm["c"])
	sm.set_shader_parameter("helm_r", _helm["r"])
	sm.set_shader_parameter("helm_z", _helm["z"])
	sm.set_shader_parameter("helm_rim", _helm["rim"])
	sm.set_shader_parameter("helm_bars", bv)
	sm.set_shader_parameter("helm_slots", sv)
	sm.set_shader_parameter("helm_ports", pv)
	_plain_head_mats.append(sm)

func _add_glasses(mesh: ArrayMesh, data: Dictionary) -> void:
	var gp := CustomRider.find_model("glasses", "glasses")
	if gp == "" or mesh == null:
		print("Glasses: no model in assets/models/glasses")
		return
	var gm: Mesh = CustomRider._first_mesh(gp)
	if gm == null:
		print("Glasses: could not read " + gp)
		return
	# the face in the rest pose (facing -Z): skin surfaces only
	var rest: Dictionary = data["rest"]
	var head_y: float = (rest["head_p"] as Vector3).y if rest.has("head_p") else 1.62
	var nose := Vector3(0, 0, 1e9)
	var pts := PackedVector3Array()
	for si in mesh.get_surface_count():
		var nm := mesh.surface_get_name(si)
		if str((data.get("pieces", {}) as Dictionary).get(nm, "")) != "skin":
			continue
		var va: PackedVector3Array = mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
		for v in va:
			if v.y > head_y and absf(v.x) < 0.11:
				pts.append(v)
				if v.y < head_y + 0.14 and v.z < nose.z and absf(v.x) < 0.02:
					nose = v
	if pts.is_empty() or nose.z > 1e8:
		print("Glasses: no face found on this body")
		return
	_face_nose = nose
	var eye_y := nose.y + 0.042         # eyes about 4 cm above the tip of the nose
	var half_w := 0.0
	for v in pts:
		if absf(v.y - eye_y) < 0.012 and v.z < nose.z + 0.09:
			half_w = maxf(half_w, absf(v.x))
	half_w = clampf(half_w, 0.06, 0.085)
	var box := gm.get_aabb()
	var sc := (2.0 * half_w + 0.014) / maxf(box.size.x, 1e-3)
	# lens 60% of the way up the frame at eye height, its front 7 mm behind the tip of the nose (clear of it)
	# (turned 180 deg about Y: model (x, y, z) -> (-x * sc, y * sc, -z * sc) + origin; its lens front is max z)
	var origin := Vector3((box.position.x + box.size.x * 0.5) * sc, eye_y - (box.position.y + 0.58 * box.size.y) * sc,
		nose.z + 0.007 + box.end.z * sc)
	var gl := MeshInstance3D.new()
	gl.mesh = gm
	gl.transform = Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * sc), origin)   # its lens is at +Z: turned to face -Z
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/glasses.gdshader")
	var png := gp.get_basename() + ".png"
	if FileAccess.file_exists(png):
		var img := Image.load_from_file(png)
		img.generate_mipmaps()
		mat.set_shader_parameter("tex", ImageTexture.create_from_image(img))
	if LENSES.has(Settings.glasses):
		mat.set_shader_parameter("lens_mode", 1)
		mat.set_shader_parameter("lens_tint", LENSES[Settings.glasses])
	if Settings.glasses_frame != "black" and KIT_COLOURS.has(Settings.glasses_frame):
		mat.set_shader_parameter("frame_custom", true)
		mat.set_shader_parameter("frame_col", KIT_COLOURS[Settings.glasses_frame])
	mat.set_shader_parameter("gl_lo", box.position)       # (the clean pair in the crisp pass: where its lens and arms are)
	mat.set_shader_parameter("gl_hi", box.end)
	for a in OS.get_cmdline_user_args():
		if a == "--glasses-clean=0":                       # tests: the pair as it was (one band in the lens colour)
			mat.set_shader_parameter("plain_clean", false)
		elif a.begins_with("--glasses-tones="):            # tests: <lens tone>:<glint tone>, -2 .. 2
			var gt2 := a.trim_prefix("--glasses-tones=").split_floats(":")
			if gt2.size() > 1:
				mat.set_shader_parameter("tone_lens", gt2[0])
				mat.set_shader_parameter("tone_glint", gt2[1])
		elif a == "--glasses-nose=1":                      # tests: keep the nose pads
			mat.set_shader_parameter("nose_piece", true)
		elif a.begins_with("--glasses-glint="):            # tests: the glint's <width>:<height on the lens>
			var gp2 := a.trim_prefix("--glasses-glint=").split_floats(":")
			if gp2.size() > 0:
				mat.set_shader_parameter("glint_w", gp2[0])
			if gp2.size() > 1:
				mat.set_shader_parameter("glint_at", gp2[1])
	gl.material_override = mat
	_glasses_mat = mat
	var att := BoneAttachment3D.new()
	att.bone_name = "head"
	_skel.add_child(att)
	att.add_child(gl)

## A rider made of kit pieces (kit.json "pieces": surface name -> jersey / helmet / shorts / shoes /
## socks / skin; one surface each, with its own colour, normal and roughness maps). A piece keeps its
## own material unless the Garage gives that part a colour; then it is drawn through PIECE_SHADER:
## the chosen colour times the texture's brightness against the piece's usual brightness, so the
## printed design and the painted shading stay as light and dark. Skin: per channel against the mean
## skin colour, and only on skin-coloured texels (hair, brows, eyes and lips keep theirs).
## Settings as for the other model riders: jersey_color / helmet_color ("auto" = the model's own),
## shorts_color ("black" = own), shoe_color ("white" = own), skin_tone ("auto" = own).
const PIECE_SHADER := "
shader_type spatial;
render_mode CULL;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D orm_tex : filter_linear_mipmap;
uniform bool use_normal = false;
uniform bool use_orm = false;
uniform float rough = 0.7;
uniform int mode = 1;                       // 1 light kit, 2 dark kit (bib shorts), 3 skin
uniform vec3 tint : source_color = vec3(1.0);
uniform float ref_l = 0.5;                  // the piece's usual brightness (linear)
uniform vec3 ref_c = vec3(0.5, 0.3, 0.2);   // skin: its mean colour (linear)
// HD-2D sprite pass (rider.gd set_sprite_ids): ALBEDO = ((id + 0.5) / 16, (detail + 0.5) / 8, 0.5), the
// codes baked into COLOR (r = id / 16, g = detail / 8, b = 0.5 marks a baked mesh) by custom_rider.gd;
// a mesh without them falls back to this surface's sprite_id with detail 0.
uniform bool sprite_ids = false;
uniform int sprite_id = 0;
uniform bool sprite_view = false;           // tests: the codes as plain colours instead
uniform bool sprite_plain = false;          // crisp pixel pass: the piece's plain kit colour (linear) by id
uniform bool plain_tex = false;             // the pixel man: his own texture (bit id of tex_own set) or the kit colour x its brightness
uniform int tex_own = 0;
uniform int tex_plain = 0;                  // the pixel riders: piece ids drawn as the plain kit colour, texture ignored
uniform float tex_ref = 0.5;                // this piece's usual brightness (linear, 70th percentile): that brightness = the kit colour
uniform vec3 plain_pal[16];
uniform float face_y = 100.0;               // plain: skin above this rest height keeps the face's drawn features
uniform float face_lod = 2.5;
uniform vec3 face_nose = vec3(0.0, 100.0, 0.0);   // the tip of the nose at rest (rider.gd _face_nose)
uniform bool face_eyes = true;              // off under glasses: the white of the eye showed as a speck behind the lens
uniform mat4 face_inv = mat4(1.0);          // the head's posed-to-rest transform (rider.gd plain_face_update)
uniform float nose_out = 0.0;               // plain: the nose brought this far forward at its tip (0 since the head is rigid: its own nose shows)
uniform vec2 face_k = vec2(0.62, 0.14);     // feature line below this share of the skin's brightness; lips this much redder
// plain: the clean helmet (rider.gd _helmet_fit) - the shell's dome at rest: its centre (y >= 50: none), its radii,
// where it starts and ends along the head, its rim's height in 16 slices along that; the head's rest-to-posed
// transform; the vents drawn on it
uniform vec3 helm_c = vec3(0.0, 100.0, 0.0);
uniform vec3 helm_r = vec3(0.11, 0.12, 0.14);
uniform vec2 helm_z = vec2(0.0, 0.3);
uniform float helm_rim[16];
uniform mat4 face_fwd = mat4(1.0);
uniform vec4 helm_bars[8];
uniform vec4 helm_slots[4];
uniform vec4 helm_ports[4];
uniform float helm_face = 0.42;             // vents only where the dome faces the camera this much (no slivers on its edge)
uniform vec3 head_cut = vec3(0.0, 10.0, 0.0);
varying vec3 v_rest;
// F2: the piece's normal map from a coarse mip in the sprite pass (folds and seams reach the post pass's
// normal buffer, the fabric weave does not); a helmet vent's lit lip (baked detail 4) is passed on as
// detail 0 with its normal turned up, so it bands lighter than the shell round it.
uniform float sprite_nlod = 4.0;
uniform float sprite_ndepth = 0.6;
const vec3 SPRITE_PAL[16] = vec3[16](vec3(0.5), vec3(0.15, 0.45, 0.95), vec3(0.2, 0.2, 0.25), vec3(0.95, 0.95, 0.82),
	vec3(0.9, 0.2, 0.15), vec3(0.6, 0.95, 1.0), vec3(0.85, 0.62, 0.48), vec3(0.1, 0.6, 0.2), vec3(0.5, 0.2, 0.9),
	vec3(1.0, 0.5, 0.0), vec3(0.03), vec3(0.35, 0.15, 0.05), vec3(0.5), vec3(0.5), vec3(1.0, 0.0, 1.0), vec3(0.42, 0.22, 0.08));
void vertex() {
	v_rest = VERTEX;
	if (sprite_plain && sprite_id == 6 && face_nose.y < 50.0 && nose_out > 0.0) {
		// a nose in profile: the skin round the tip is drawn forward, most at the tip, fading up the bridge,
		// to the sides and back into the face (v_rest stays as it was, so the drawn features keep their places)
		vec3 nd = (face_inv * vec4(VERTEX, 1.0)).xyz - face_nose;
		float nk = (1.0 - smoothstep(0.004, 0.020, abs(nd.x))) * (1.0 - smoothstep(0.0, 0.028, nd.z))
			* smoothstep(-0.016, -0.004, nd.y) * (1.0 - smoothstep(0.0, 0.040, nd.y));
		VERTEX += (inverse(face_inv) * vec4(0.0, 0.0, -1.0, 0.0)).xyz * nose_out * nk;
	}
}
void fragment() {
	vec2 px_dx = dFdx(VERTEX.xy);              // one sample across / down the picture, in view space and on the body
	vec2 px_dy = dFdy(VERTEX.xy);              // (for the helmet's vents, which are set out in whole art pixels)
	vec3 px_rx = dFdx(v_rest);
	vec3 px_ry = dFdy(v_rest);
	if (sprite_ids) {
		int id = sprite_id;
		int det = 0;
		if (abs(COLOR.b - 0.5) < 0.1) {
			id = int(COLOR.r * 16.0);
			det = int(COLOR.g * 8.0);
		}
		bool strap = id == 10 && det == 1;      // (the helmet's loose parts, told from its shell's dark paint: custom_rider.gd)
		if (strap) {
			det = 0;
		}
		if (head_cut.x > 0.5) {
			if (sprite_id == 5) {
				discard;
			}
			if (sprite_id == 6 && abs(v_rest.x) < 0.12 && v_rest.y > (head_cut.y - 0.026) + 0.45 * (v_rest.z - head_cut.z)) {
				discard;
			}
			if (sprite_id == 6) {
				if (id != 7 && id != 3) {
					id = 6;
				}
				det = 0;
			} else if (sprite_id == 1) {
				id = 1;
				if (det == 2) {
					det = 0;
				}
			} else if (sprite_id == 2) {
				id = 2;
				det = 0;
			} else if (sprite_id == 3) {
				id = 3;
				if (det == 2) {
					det = 1;
				}
			} else if (sprite_id == 4) {
				if (id == 11) {
					det = 0;
				} else {
					id = 4;
					det = 0;
				}
			}
		}
		bool lip = det == 4;
		vec3 code = vec3((float(id) + 0.5) / 16.0, ((lip ? 0.0 : float(det)) + 0.5) / 8.0, 0.5);
		if (sprite_view) {
			code = SPRITE_PAL[clamp(id, 0, 15)];
			code = det == 1 ? code * 0.45 : (det == 2 ? vec3(1.0, 0.9, 0.0) : (det == 3 ? vec3(0.55, 0.25, 0.05)
				: (lip ? vec3(1.0, 1.0, 0.55) : code)));
		}
		bool dome = false;                      // the clean helmet's shell, and a vent drawn on it
		bool under = false;                     // the shell below its rim: one flat dark underside
		bool vent = false;
		vec3 dome_n = vec3(0.0, 0.0, 1.0);
		if (sprite_plain) {
			vec3 pc = plain_pal[clamp(id, 0, 15)];
			if (plain_tex && ((tex_plain >> clamp(id, 0, 15)) & 1) == 0) {
				vec3 tc = texture(albedo_tex, UV).rgb;
				if (((tex_own >> clamp(id, 0, 15)) & 1) == 1) {
					pc = tc;
				} else {
					pc *= clamp(dot(tc, vec3(0.2126, 0.7152, 0.0722)) / max(tex_ref, 0.01), 0.0, 1.6);
				}
			}
			if (helm_c.y < 50.0 && (strap || sprite_id == 5 || id == 5)) {
				// the helmet's shell - and the scalp behind its holes - above the rim line: one smooth dome
				vec3 hr = (face_inv * vec4(v_rest, 1.0)).xyz;
				float ht = clamp((hr.z - helm_z.x) / (helm_z.y - helm_z.x), 0.0, 1.0) * 16.0 - 0.5;
				int hk = clamp(int(floor(ht)), 0, 14);
				float rim = mix(helm_rim[hk], helm_rim[hk + 1], clamp(ht - float(hk), 0.0, 1.0));
				// (the straps and the cradle INSIDE the shell show through its real holes as dark specks on the dome, and
				// a fixing stands a pixel proud of it: above the rim, in or just on the dome, they are dome too)
				vec3 hq0 = (hr - helm_c) / helm_r;
				if (hr.y > rim + 0.003 && (!strap || dot(hq0, hq0) < 1.8)) {
					dome = true;
					// what is drawn is the IDEAL dome, not this fragment's own place on the real shell (its ribs, channels
					// and holes would break every band and vent up again): the sight line through the fragment is
					// followed to where it meets the ellipsoid, and that point gives the tone and the vents
					// (all of it worked out for the MIDDLE of this art pixel - 2 x 2 samples - so its samples agree)
					vec2 hoff = floor(FRAGCOORD.xy * 0.5) * 2.0 + 1.0 - FRAGCOORD.xy;
					vec3 hq = ((face_inv * vec4(v_rest + px_rx * hoff.x + px_ry * hoff.y, 1.0)).xyz - helm_c) / helm_r;
					vec3 he = normalize(mat3(face_inv) * (transpose(mat3(MODEL_MATRIX)) * (mat3(INV_VIEW_MATRIX) * VIEW)));
					vec3 hk3 = he / helm_r;
					float qa = dot(hk3, hk3);
					float qb = dot(hq, hk3);
					float qd = qb * qb - qa * (dot(hq, hq) - 1.0);
					hq = normalize(hq + hk3 * ((-qb + sqrt(max(qd, 0.0))) / qa));   // (a sight line that misses it: its edge)
					dome_n = normalize(mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * (mat3(face_fwd) * normalize(hq / helm_r))));
					pc = plain_pal[5];
					id = 5;
					det = 0;
					// The vents are set out in WHOLE ART PIXELS counted from the dome's centre on the picture (hg: right,
					// up), so every one is a clean block of pixels that moves a whole pixel at a time, the same from any
					// camera height and whatever the head's tilt. (Slots modelled on the dome itself came out as slanting
					// zig-zags side-on - the head tips forward on the bike - and as curved 'eyebrows' from the ride's
					// side camera, which looks down.)
					// (Counted from numbers every fragment shares - the picture's size and projection, and this
					// fragment's own whole pixel - never from its interpolated position: sizes rounded per fragment
					// came out one pixel different here and there, a ragged top row on a vent.)
					float hppm = abs(PROJECTION_MATRIX[0][0]) * VIEWPORT_SIZE.x * 0.25 * length(MODEL_MATRIX[0].xyz);   // art pixels per metre of the model
					vec3 hcv = (VIEW_MATRIX * (MODEL_MATRIX * (face_fwd * vec4(helm_c, 1.0)))).xyz;
					vec4 hcp = PROJECTION_MATRIX * vec4(hcv, 1.0);
					vec2 hcs = hcp.xy / hcp.w * 0.5 + 0.5;                  // the dome's centre on the picture, 0..1
					vec2 hsg = vec2(px_dx.x < 0.0 ? -1.0 : 1.0, px_dy.y < 0.0 ? -1.0 : 1.0);   // which way view x / y run on it
					if (PROJECTION_MATRIX[0][0] * hsg.x < 0.0) { hcs.x = 1.0 - hcs.x; }
					if (PROJECTION_MATRIX[1][1] * hsg.y < 0.0) { hcs.y = 1.0 - hcs.y; }
					vec2 hg = (floor(FRAGCOORD.xy * 0.5) + floor(0.5 - hcs * VIEWPORT_SIZE * 0.5) + 0.5) * hsg;
					if (abs(he.x) > abs(he.z)) {
						// side-on: level dashes; helm_bars = [height, from, to, half height] in the dome's own half
						// height / half length, from .. to counted towards its back
						float hback = sign((mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * (mat3(face_fwd) * vec3(0.0, 0.0, 1.0)))).x);
						vec2 hs = vec2(helm_r.z, helm_r.y) * hppm;
						for (int i = 0; i < 8; i++) {
							vec4 ba = helm_bars[i];
							float k0 = round((ba.x - ba.w) * hs.y);
							float j0 = round(ba.y * hs.x);
							if (ba.w > 0.0 && hg.y > k0 && hg.y < k0 + max(round(2.0 * ba.w * hs.y), 1.0)
									&& hg.x * hback > j0 && hg.x * hback < j0 + max(round((ba.z - ba.y) * hs.x), 2.0)) {
								vent = true;                         // (as many whole pixels long and high as its size comes to)
							}
						}
					} else if (he.z > 0.0 && dome_n.z > helm_face) {
						// from behind: upright ports in the back wall (whole pixels across, the same both sides), and
						// a slot over the crown
						float hx = helm_r.x * hppm;
						for (int i = 0; i < 4; i++) {
							vec4 po = helm_ports[i];
							float x0 = round((po.x - po.y) * hx);
							if (po.y > 0.0 && hq.z > 0.45 && abs(hg.x) > x0 && abs(hg.x) < x0 + max(round(2.0 * po.y * hx), 1.0)
									&& hq.y > po.z && hq.y < po.w) {
								vent = true;
							}
							vec4 sl = helm_slots[i];
							if (sl.w > 0.0 && abs(hg.x) < max(round(sl.x * hx), 1.0) && hq.z > sl.y && hq.z < sl.z && hq.y > sl.w) {
								vent = true;
							}
						}
					}
					dome_n.z = abs(dome_n.z);                // (the far wall seen through a real hole shades as the near one)
				} else if (strap) {
					under = true;                            // the straps and the cradle: one flat dark tone
				} else if (sprite_id != 5) {
					pc = plain_pal[15];                      // scalp coded as shell that shows under the rim: hair
					id = 15;
					det = 0;
				} else {
					// the shell below its rim line - its lip, its foam, its inside: one flat dark underside (white lip,
					// dark foam and the lines between them were a jumble under the back of the helmet)
					under = true;
					pc = plain_pal[10];
					id = 10;
					det = 0;
				}
			}
			if (dome) {
				det = 0;
			} else if (det == 1) {
				pc = pc * 0.40;                                  // trim band: collar, cuffs, hem, sock cuffs
			} else if (det == 2) {
				pc = id == 6 ? plain_pal[15] : (id == 5 ? pc * 0.30 : pc * 0.10 + vec3(0.006));   // hair and brows / helmet vents / zip, straps
			} else if (det == 3) {
				pc = vec3(0.022, 0.022, 0.026);                  // sole
			} else if (id == 6 && face_nose.y < 50.0) {
				// the face's features, drawn where they are on the head at rest (face_inv takes this fragment back
				// there; the face looks along -Z, so d.z > 0 is behind the tip of the nose): the mouth's line, the
				// lips, the nostrils, and - seen without glasses - the eyes and brows. (The model's own texture is
				// too soft for these at sprite size: tried by brightness against the skin's mean, nothing came out.)
				vec3 fr = (face_inv * vec4(v_rest, 1.0)).xyz;
				vec3 d = fr - face_nose;
				float my = d.y + 0.031;
				if (fr.y > face_y) {
					if (abs(d.x) < 0.040 && d.z < 0.035 && abs(my) < 0.0032) {
						pc *= vec3(0.30, 0.15, 0.15);                    // the mouth: a dark line back from the lips
					} else if (abs(d.x) < 0.024 && d.z < 0.031 && my > 0.0 && my < 0.0090) {
						pc *= vec3(0.80, 0.50, 0.50);                    // the upper lip
					} else if (abs(d.x) < 0.024 && d.z < 0.031 && my < 0.0 && my > -0.0105) {
						pc *= vec3(1.0, 0.64, 0.62);                     // the lower lip, lighter
					} else if (abs(d.x) < 0.020 && d.z < 0.030 && my <= -0.0105 && my > -0.0165) {
						pc *= 0.78;                                      // the shade under it, over the chin
					} else if (length(vec3(abs(d.x) - 0.011, d.y + 0.012, d.z - 0.016)) < 0.0068) {
						pc *= 0.38;
					} else if (face_eyes && abs(d.y - 0.043) < 0.0050 && d.z > 0.036 && d.z < 0.056 && abs(d.x) > 0.012 && abs(d.x) < 0.056) {
						// the eye, placed to show side-on: the dark of it a pixel back from the profile, the white behind
						pc = d.z < 0.0465 ? vec3(0.03, 0.025, 0.022) : vec3(0.80, 0.78, 0.74);
					} else if (abs(d.x) < 0.056 && abs(d.y - 0.061) < 0.0038 && d.z < 0.048) {
						pc = plain_pal[15];
					}
				}
			}
			code = pc;
		}
		ALBEDO = code;
		ROUGHNESS = (sprite_plain && id == 6) ? 0.97 : 0.6;   // (0.97 marks skin for the crisp pass: softer modelling)
		if (vent) {
			ALBEDO = vec3(0.0);                      // (marked for the crisp pass as the drawn chain is, with its own
			ROUGHNESS = 0.82;                        // roughness: one flat dark tone, no ramp, no lines)
			NORMAL = vec3(0.0, 0.0, -1.0);
		} else if (dome) {
			ROUGHNESS = 0.93;                        // (marks the clean helmet for the crisp pass: no lines inside it)
			NORMAL = dome_n;
		} else if (under) {
			ROUGHNESS = 0.93;                        // (part of the clean helmet: no lines between it and the dome)
			NORMAL = vec3(0.0, -0.6, 0.8);           // (facing down: its shadow tone all over)
		} else if (lip) {
			NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, 0.85));
		} else if (use_normal) {
			NORMAL_MAP = textureLod(normal_tex, UV, sprite_nlod).rgb;
			NORMAL_MAP_DEPTH = sprite_ndepth;
		}
	} else {
	vec3 c = texture(albedo_tex, UV).rgb;
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	if (mode == 1) {
		c = tint * clamp(l / ref_l, 0.0, 1.35);
	} else if (mode == 2) {
		c = tint * clamp((l + 0.03) / (ref_l + 0.03), 0.4, 1.6);
	} else {
		vec3 s = pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
		float mx = max(s.r, max(s.g, s.b));
		float mn = min(s.r, min(s.g, s.b));
		float sat = (mx - mn) / max(mx, 0.001);
		float sl = dot(s, vec3(0.299, 0.587, 0.114));
		float w = step(s.g, s.r) * step(s.b, s.g + 0.02) * smoothstep(0.14, 0.22, sat)
			* (1.0 - smoothstep(0.72, 0.85, sat)) * smoothstep(0.20, 0.28, sl);
		c = mix(c, clamp(c * tint / max(ref_c, vec3(0.01)), 0.0, 1.0), w);
	}
	ALBEDO = c;
	if (use_normal) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
	}
	if (use_orm) {
		vec3 o = texture(orm_tex, UV).rgb;
		ROUGHNESS = o.g;
		METALLIC = o.b;
	} else {
		ROUGHNESS = rough;
	}
	}
}
"
static var _piece_shaders := {}

func _colour_pieces(mi: MeshInstance3D, data: Dictionary) -> void:
	var pieces: Dictionary = data["pieces"]
	var mesh := mi.mesh as ArrayMesh
	if mesh == null:
		return
	if data.get("own_glasses", false):
		# Plain solid changeable kit surfaces (hd_cyclist.glb)
		var plain_cols := {
			"jersey": JERSEYS.get(Settings.jersey_color, Color(0.18, 0.28, 0.52)),
			"helmet": JERSEYS.get(Settings.helmet_color, Color(0.16, 0.24, 0.46)),
			"shorts": Color(0.10, 0.12, 0.18) if Settings.shorts_color == "black" else KIT_COLOURS.get(Settings.shorts_color, Color(0.10, 0.12, 0.18)),
			"shoes": Color(0.84, 0.86, 0.90) if Settings.shoe_color == "white" else KIT_COLOURS.get(Settings.shoe_color, Color(0.84, 0.86, 0.90)),
			"socks": Color(0.92, 0.93, 0.95) if Settings.sock_color == "white" else KIT_COLOURS.get(Settings.sock_color, Color(0.92, 0.93, 0.95)),
			"gloves": Color(0.16, 0.21, 0.34),
			"hair": Color(0.27, 0.18, 0.13),
			"dark": Color(0.08, 0.09, 0.12),
			"glasses_frame": Color(0.07, 0.08, 0.10) if Settings.glasses_frame == "black" else KIT_COLOURS.get(Settings.glasses_frame, Color(0.07, 0.08, 0.10)),
			"glasses_lens": LENSES.get(Settings.glasses, Color(0.16, 0.21, 0.30)),
		}
		var plain_rough := {"helmet": 0.34, "shoes": 0.42, "glasses_lens": 0.12, "glasses_frame": 0.35, "dark": 0.78}
		for si in mesh.get_surface_count():
			var part := str(pieces.get(mesh.surface_get_name(si), ""))
			if part == "glasses_lens" or part == "glasses_frame":
				if Settings.glasses == "none":
					var hm := StandardMaterial3D.new()
					hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
					hm.alpha_scissor_threshold = 0.5
					hm.albedo_color = Color(0, 0, 0, 0)
					mi.set_surface_override_material(si, hm)
					continue
			if plain_cols.has(part):
				var pm := StandardMaterial3D.new()
				pm.albedo_color = plain_cols[part]
				pm.roughness = float(plain_rough.get(part, 0.72))
				if part == "glasses_lens" or part == "glasses_frame" or part == "dark":
					pm.cull_mode = BaseMaterial3D.CULL_DISABLED
				mi.set_surface_override_material(si, pm)
				continue
			if part == "skin" and SKINS.has(Settings.skin_tone):
				var src_s := mesh.surface_get_material(si) as BaseMaterial3D
				if src_s != null and src_s.albedo_texture != null:
					if not data.has("piece_refs"):
						data["piece_refs"] = {}
					var refs_s: Dictionary = data["piece_refs"]
					if not refs_s.has("skin"):
						refs_s["skin"] = _piece_ref(mesh, si, src_s.albedo_texture, true)
					if not _piece_shaders.has("cull_back"):
						var sh_s := Shader.new()
						sh_s.code = PIECE_SHADER.replace("render_mode CULL;", "render_mode cull_back;")
						_piece_shaders["cull_back"] = sh_s
					var sm_s := ShaderMaterial.new()
					sm_s.shader = _piece_shaders["cull_back"]
					sm_s.set_shader_parameter("albedo_tex", src_s.albedo_texture)
					sm_s.set_shader_parameter("rough", 0.68)
					sm_s.set_shader_parameter("mode", 3)
					sm_s.set_shader_parameter("tint", SKINS[Settings.skin_tone])
					sm_s.set_shader_parameter("ref_l", maxf(float(refs_s["skin"]["l"]), 0.02))
					sm_s.set_shader_parameter("ref_c", refs_s["skin"]["c"])
					mi.set_surface_override_material(si, sm_s)
		return
	# part -> [colour or null, shader mode]
	var want := {
		"jersey": [JERSEYS.get(Settings.jersey_color), 1],
		"helmet": [JERSEYS.get(Settings.helmet_color), 1],
		"shorts": [KIT_COLOURS.get(Settings.shorts_color) if Settings.shorts_color != "black" else null, 2],
		"shoes": [KIT_COLOURS.get(Settings.shoe_color) if Settings.shoe_color != "white" else null, 1],
		"socks": [KIT_COLOURS.get(Settings.sock_color) if Settings.sock_color != "white" else null, 1],
		"skin": [SKINS.get(Settings.skin_tone), 3],
	}
	if not data.has("piece_refs"):
		data["piece_refs"] = {}   # measured once per body, shared by every rider that wears it
	var refs: Dictionary = data["piece_refs"]
	for si in mesh.get_surface_count():
		var part := str(pieces.get(mesh.surface_get_name(si), ""))
		if not want.has(part) or want[part][0] == null:
			continue
		var src := mesh.surface_get_material(si) as BaseMaterial3D
		if src == null or src.albedo_texture == null:
			continue
		var mode: int = want[part][1]
		if not refs.has(part):
			refs[part] = _piece_ref(mesh, si, src.albedo_texture, mode == 3)
		var cull := "cull_disabled" if src.cull_mode == BaseMaterial3D.CULL_DISABLED else "cull_back"
		if not _piece_shaders.has(cull):
			var sh := Shader.new()
			sh.code = PIECE_SHADER.replace("render_mode CULL;", "render_mode %s;" % cull)
			_piece_shaders[cull] = sh
		var sm := ShaderMaterial.new()
		sm.shader = _piece_shaders[cull]
		sm.set_shader_parameter("albedo_tex", src.albedo_texture)
		sm.set_shader_parameter("rough", src.roughness)
		if src.normal_enabled and src.normal_texture != null:
			sm.set_shader_parameter("normal_tex", src.normal_texture)
			sm.set_shader_parameter("use_normal", true)
		if src.roughness_texture != null:
			sm.set_shader_parameter("orm_tex", src.roughness_texture)
			sm.set_shader_parameter("use_orm", true)
		sm.set_shader_parameter("mode", mode)
		sm.set_shader_parameter("tint", want[part][0])
		var ref: Dictionary = refs[part]
		sm.set_shader_parameter("ref_l", maxf(float(ref["l"]), 0.02))
		sm.set_shader_parameter("ref_c", ref["c"])
		mi.set_surface_override_material(si, sm)

## A kit piece's usual colour, from its texture where the mesh uses it (a sample of its vertices'
## UVs): l = the brightness of its lighter half (linear; a design's main colour, not its shadows and
## dark trim), c = the mean colour (linear), of skin-coloured texels only when `skin`.
func _piece_ref(mesh: ArrayMesh, si: int, tex: Texture2D, skin: bool) -> Dictionary:
	var img := tex.get_image()
	var out := {"l": 0.5, "c": Vector3(0.5, 0.3, 0.2)}
	if img == null:
		return out
	if img.is_compressed():
		img.decompress()
	var uvs = mesh.surface_get_arrays(si)[Mesh.ARRAY_TEX_UV]
	if uvs == null or (uvs as PackedVector2Array).is_empty():
		return out
	var uv: PackedVector2Array = uvs
	var w := img.get_width()
	var h := img.get_height()
	var step := maxi(1, uv.size() / 3000)
	var lums := PackedFloat32Array()
	var sum := Vector3.ZERO
	var n := 0
	for q in range(0, uv.size(), step):
		var c := img.get_pixel(clampi(int(fposmod(uv[q].x, 1.0) * w), 0, w - 1), clampi(int(fposmod(uv[q].y, 1.0) * h), 0, h - 1))
		if skin:
			var mx := maxf(c.r, maxf(c.g, c.b))
			var sat := (mx - minf(c.r, minf(c.g, c.b))) / maxf(mx, 0.001)
			if not (c.r >= c.g and c.g + 0.02 >= c.b and sat > 0.2 and sat < 0.75 and c.get_luminance() > 0.28):
				continue
		var lin := c.srgb_to_linear()
		lums.append(0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b)
		sum += Vector3(lin.r, lin.g, lin.b)
		n += 1
	if n == 0:
		return out
	lums.sort()
	out["l"] = lums[int(lums.size() * 0.7)]
	out["c"] = sum / n
	return out

## Meshy body material with its kit and skin recoloured: the model's own texture, and where the kit
## mask says jersey (R), helmet (G), bib shorts (B) or shoes (A), or the skin mask says skin, the
## chosen colour, keeping the texture's shading (brightness against that part's mean). Settings:
## jersey_color, helmet_color ("auto" = the model's), shorts_color ("black" = the model's),
## shoe_color ("white" = the model's), skin_tone ("auto" = the model's).
const KIT_SHADER := "
shader_type spatial;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform bool use_normal = false;
uniform sampler2D kit_mask : filter_linear;
uniform sampler2D skin_mask : filter_linear;
uniform vec3 jersey_tint : source_color = vec3(1.0);
uniform vec3 helmet_tint : source_color = vec3(1.0);
uniform vec3 shorts_tint : source_color = vec3(1.0);
uniform vec3 shoe_tint : source_color = vec3(1.0);
uniform vec3 skin_tint : source_color = vec3(1.0);
uniform bool tint_jersey = false;
uniform bool tint_helmet = false;
uniform bool tint_shorts = false;
uniform bool tint_shoes = false;
uniform bool tint_skin = false;
uniform float jersey_ref = 0.6;
uniform float helmet_ref = 0.6;
uniform float shorts_ref = 0.02;
uniform float shoe_ref = 0.6;
uniform vec3 skin_ref = vec3(0.5, 0.3, 0.2);
uniform float rough = 0.7;
void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb;
	vec4 m = texture(kit_mask, UV);
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	vec3 base = c;
	if (tint_skin) {
		// Per channel against the skin's mean: its painted variation (cheeks, shading) stays.
		c = mix(c, clamp(base * skin_tint / max(skin_ref, vec3(0.01)), 0.0, 1.0), texture(skin_mask, UV).r);
	}
	if (tint_shorts) {
		// Black Lycra has little painted shading: a soft ratio, so a light colour doesn't go blotchy.
		c = mix(c, shorts_tint * clamp((l + 0.03) / (shorts_ref + 0.03), 0.4, 1.6), m.b);
	}
	if (tint_shoes) {
		c = mix(c, shoe_tint * clamp(l / shoe_ref, 0.0, 1.25), m.a);
	}
	if (tint_jersey) {
		c = mix(c, jersey_tint * clamp(l / jersey_ref, 0.0, 1.25), m.r);
	}
	if (tint_helmet) {
		// Where the two masks meet in the texture atlas, the jersey wins.
		c = mix(c, helmet_tint * clamp(l / helmet_ref, 0.0, 1.25), m.g * (1.0 - m.r));
	}
	ALBEDO = c;
	ROUGHNESS = rough;
	if (use_normal) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
	}
}
"
static var _kit_shader: Shader = null

func _kit_material(data: Dictionary) -> ShaderMaterial:
	if _kit_shader == null:
		_kit_shader = Shader.new()
		_kit_shader.code = KIT_SHADER
	var sm := ShaderMaterial.new()
	sm.shader = _kit_shader
	var mesh: Mesh = data["mesh"]
	var src := mesh.surface_get_material(0) as BaseMaterial3D
	if src != null:
		sm.set_shader_parameter("albedo_tex", src.albedo_texture)
		sm.set_shader_parameter("rough", src.roughness)
		if src.normal_enabled and src.normal_texture != null:
			sm.set_shader_parameter("normal_tex", src.normal_texture)
			sm.set_shader_parameter("use_normal", true)
	sm.set_shader_parameter("kit_mask", data["kit_mask_tex"])
	var r: Dictionary = data["rest"]
	sm.set_shader_parameter("jersey_ref", maxf(float(r.get("kit_jersey_ref", 0.6)), 0.05))
	sm.set_shader_parameter("helmet_ref", maxf(float(r.get("kit_helmet_ref", 0.6)), 0.05))
	sm.set_shader_parameter("tint_jersey", JERSEYS.has(Settings.jersey_color))
	sm.set_shader_parameter("jersey_tint", JERSEYS.get(Settings.jersey_color, Color.WHITE))
	sm.set_shader_parameter("tint_helmet", JERSEYS.has(Settings.helmet_color))
	sm.set_shader_parameter("helmet_tint", JERSEYS.get(Settings.helmet_color, Color.WHITE))
	sm.set_shader_parameter("shorts_ref", maxf(float(r.get("kit_shorts_ref", 0.02)), 0.001))
	sm.set_shader_parameter("tint_shorts", Settings.shorts_color != "black" and KIT_COLOURS.has(Settings.shorts_color))
	sm.set_shader_parameter("shorts_tint", KIT_COLOURS.get(Settings.shorts_color, Color.WHITE))
	sm.set_shader_parameter("shoe_ref", maxf(float(r.get("kit_shoe_ref", 0.6)), 0.05))
	sm.set_shader_parameter("tint_shoes", Settings.shoe_color != "white" and KIT_COLOURS.has(Settings.shoe_color))
	sm.set_shader_parameter("shoe_tint", KIT_COLOURS.get(Settings.shoe_color, Color.WHITE))
	if data.has("skin_mask_tex") and SKINS.has(Settings.skin_tone):
		sm.set_shader_parameter("skin_mask", data["skin_mask_tex"])
		sm.set_shader_parameter("skin_ref", r.get("kit_skin_ref", Vector3(0.5, 0.3, 0.2)))
		sm.set_shader_parameter("skin_tint", skin_colour())
		sm.set_shader_parameter("tint_skin", true)
	return sm

## Model bike frame recoloured (Garage "Frame colour"): on frame-paint triangles (vertex colour R,
## custom_rider.build_bike) the texels close to the frame's own paint colour take the chosen colour,
## keeping their shading; decals, cables and grey parts keep theirs. The paint is a little glossier.
const FRAME_SHADER := "
shader_type spatial;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform vec3 paint_ref = vec3(0.1);      // the frame's own paint (sRGB)
uniform float paint_ref_l = 0.01;        // its brightness (linear)
uniform bool use_ref2 = false;           // a two-tone frame's second colour
uniform vec3 paint_ref2 = vec3(0.1);
uniform float paint_ref2_l = 0.01;
uniform vec3 tint : source_color = vec3(1.0);
uniform float rough = 0.75;
uniform sampler2D orm_tex : filter_linear_mipmap;   // G roughness, B metallic (a card bike's ORM atlas)
uniform bool use_orm = false;
uniform bool hue_match = false;          // a card's paint_hue: match the paint by its hue, any shade
// HD-2D sprite pass (F2, rider.gd _sprite_paint): the paint share (w below) over a half writes the paint code,
// id 14 = ((14 + 0.5) / 16, (0 + 0.5) / 8, 0.5); decals, cables and bare parts keep their own colour
uniform bool sprite_ids = false;
uniform bool sprite_view = false;
// nr_srgb: on the Compatibility renderer (SRGB_IN, set where the shader is made: _srgb_in) hinted colours and textures
// arrive still sRGB-coded. They are decoded here, the work is done in linear light as on Forward+, and ALBEDO is
// coded again at the end (sprite_rider.gd _nr_code reads the nr_srgb mark and decodes it for the sprite's cameras).
vec3 s2l_(vec3 v) {
	return mix(v / 12.92, pow((max(v, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), v));
}
vec3 l2s_(vec3 v) {
	v = max(v, vec3(0.0));
	return mix(v * 12.92, 1.055 * pow(v, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), v));
}
void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb;
	vec3 tint_l = tint;
#ifdef SRGB_IN
	c = s2l_(c);
	tint_l = s2l_(tint);
#endif
	vec3 srgb = pow(max(c, vec3(0.0)), vec3(1.0 / 2.2));
	float w1 = 1.0 - smoothstep(0.10, 0.20, distance(srgb, paint_ref));
	if (hue_match) {
		// a photo-like texture: the paint in every shade (highlights to deep shadow) has the same hue
		float mx = max(srgb.r, max(srgb.g, srgb.b));
		float sat = (mx - min(srgb.r, min(srgb.g, srgb.b))) / max(mx, 1e-3);
		vec3 dir_c = srgb / max(mx, 1e-3);
		vec3 dir_p = paint_ref / max(max(paint_ref.r, max(paint_ref.g, paint_ref.b)), 1e-3);
		w1 = (1.0 - smoothstep(0.18, 0.32, distance(dir_c, dir_p))) * smoothstep(0.30, 0.45, sat) * smoothstep(0.06, 0.12, mx);
	}
	float w2 = use_ref2 ? 1.0 - smoothstep(0.10, 0.20, distance(srgb, paint_ref2)) : 0.0;
	float w = COLOR.r * max(w1, w2);
	// Shading against whichever of the frame's colours this texel is nearer.
	float ref_l = w2 > w1 ? paint_ref2_l : paint_ref_l;
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	vec3 p = tint_l * clamp((l + 0.03) / (ref_l + 0.03), 0.4, 1.6);
	ALBEDO = mix(c, p, w);
	if (use_orm) {
		// A card bike's atlas: flat paint with a pale logo on it. Texels along the logo's soft edge
		// are part paint, part ink; recolour the paint share (else the old paint fringes the letters).
		vec3 ink = vec3(0.925, 0.925, 0.9);
		vec3 dln = ink - paint_ref;
		float a = clamp(dot(srgb - paint_ref, dln) / max(dot(dln, dln), 1e-4), 0.0, 1.0);
		float on_line = 1.0 - smoothstep(0.06, 0.14, distance(srgb, paint_ref + dln * a));
		ALBEDO = mix(c, mix(tint_l, pow(ink, vec3(2.2)), a), COLOR.r * on_line);
		w = COLOR.r * on_line * (1.0 - a);
		vec3 o = texture(orm_tex, UV).rgb;
		ROUGHNESS = mix(o.g, 0.25, w);
		METALLIC = o.b * (1.0 - w);
	} else {
		ROUGHNESS = mix(rough, 0.32, w);
	}
	if (sprite_ids) {
		ALBEDO = w > 0.5 ? (sprite_view ? vec3(1.0, 0.0, 1.0) : vec3(0.90625, 0.0625, 0.5)) : c;
	}
#ifdef SRGB_IN
	ALBEDO = l2s_(ALBEDO);
#endif
}
"
static var _frame_shader: Shader = null

func _frame_material(d: Dictionary) -> ShaderMaterial:
	if _frame_shader == null:
		_frame_shader = Shader.new()
		_frame_shader.code = _srgb_in(FRAME_SHADER)
	var sm := ShaderMaterial.new()
	sm.shader = _frame_shader
	var src := (d["frame"] as Mesh).surface_get_material(0) as BaseMaterial3D
	if src != null:
		sm.set_shader_parameter("albedo_tex", src.albedo_texture)
		sm.set_shader_parameter("rough", src.roughness)
		if src.has_meta("orm"):
			sm.set_shader_parameter("orm_tex", src.get_meta("orm"))
			sm.set_shader_parameter("use_orm", true)
	var pr: Color = d["paint_ref"]
	sm.set_shader_parameter("paint_ref", Vector3(pr.r, pr.g, pr.b))
	sm.set_shader_parameter("paint_ref_l", float(d.get("paint_ref_l", 0.01)))
	if d.has("paint_ref2"):
		var p2: Color = d["paint_ref2"]
		sm.set_shader_parameter("use_ref2", true)
		sm.set_shader_parameter("paint_ref2", Vector3(p2.r, p2.g, p2.b))
		sm.set_shader_parameter("paint_ref2_l", float(d["paint_ref2_l"]))
	sm.set_shader_parameter("tint", KIT_COLOURS.get(frame_colour_name(), pr.srgb_to_linear()))
	sm.set_shader_parameter("hue_match", bool(d.get("paint_hue", false)))
	return sm

## Pose the custom body's bones from this frame's joints (_j, filled in by animate()).
func _pose_body() -> void:
	if _skel == null or _j.is_empty():
		return
	if _clip_ok and _clip_w > 0.0:
		# The clips, at the cranks' angle (their phase 0 = the LEFT pedal at the top; _cd is the right
		# one's, as drawn): seated, blended to out of the saddle, then to the solved pose by what is left.
		var ph := fposmod((_cd + PI) / TAU, 1.0)
		var stand := smoothstep(0.15, 0.85, float(_pos["stand"]))
		var pose: Dictionary
		if stand >= 1.0 and _clips.has("standing"):
			pose = CustomRider.clip_pose(_clips, "standing", ph)
		else:
			pose = CustomRider.clip_pose(_clips, "seated", ph)
			if stand > 0.0 and _clips.has("standing"):
				pose = CustomRider.blend_pose(_tables, pose, CustomRider.clip_pose(_clips, "standing", ph), stand)
		if hd_proportions:
			pose = _hd_steady(pose, stand)
		if _clip_w < 1.0:
			pose = CustomRider.blend_pose(_tables, CustomRider.pose_of(CustomRider.solve_pose(_rest, _j)), pose, _clip_w)
		var q: Array = pose["q"]
		var o: PackedVector3Array = pose["o"]
		for i in q.size():
			_skel.set_bone_pose_position(i, o[i])
			_skel.set_bone_pose_rotation(i, q[i])
	else:
		var xfs: Array = CustomRider.solve_pose(_rest, _j)
		for i in xfs.size():
			var t: Transform3D = xfs[i]
			_skel.set_bone_pose_position(i, t.origin)
			_skel.set_bone_pose_rotation(i, t.basis.get_rotation_quaternion())
	_hd_scale_bones()
	_prop_apply()

## HD-2D (F1): the clip pose with its trunk steadied for the sprite: pulled towards the clip's mean pose
## (seated and standing means blended as the clips are), HD_STEADY seated easing to HD_STEADY_STAND.
func _hd_steady(pose: Dictionary, stand: float) -> Dictionary:
	var mean := CustomRider.clip_mean(_clips, _tables, "seated")
	if stand > 0.0 and _clips.has("standing"):
		var ms := CustomRider.clip_mean(_clips, _tables, "standing")
		var sq: Array = ms["q"]
		var q: Array = []
		for i in (mean["q"] as Array).size():
			q.append(((mean["q"] as Array)[i] as Quaternion).slerp(sq[i], stand))
		mean = {"q": q, "pelvis_at": (mean["pelvis_at"] as Vector3).lerp(ms["pelvis_at"], stand)}
	return CustomRider.steady_pose(_tables, pose, mean, lerpf(HD_STEADY, HD_STEADY_STAND, stand),
		lerpf(HD_STEADY_HEAD, HD_STEADY_STAND, stand))

## HD-2D body proportions (PROP_*): the rest body -> its proportioned rest, per bone A(v) = S v + c (S a scale per
## rest axis: the rest pose is a T-pose facing -Z, legs and trunk along Y, arms along X). Each bone is scaled about
## its root joint and carried to where its parent puts that joint, so neighbouring parts still meet; then the whole
## body is lowered so the soles are on the ground again. Returns {rest: the proportioned joints (what the solver and
## the fit use), prop: per bone [S, c] (bones in the body's order)}; the body itself (mesh, rest) is not touched.
## Only for a rigged body without clips (the HD cyclist); otherwise the body as it is.
static func _proportioned(bd: Dictionary) -> Dictionary:
	var R: Dictionary = bd.get("rest", {})
	var names: Array = bd.get("bones", [])
	if not _props_on or not R.has("rig") or not (bd.get("clips", {}) as Dictionary).is_empty() or not names.has("thigh_r"):
		return {"rest": R, "prop": []}
	if [PROP_LEG, PROP_THIGH_GIRTH, PROP_SHIN_GIRTH, PROP_FOOT, PROP_TORSO, PROP_CHEST, PROP_WIDTH, PROP_BUM, PROP_SHOULDER,
			PROP_UARM, PROP_FARM, PROP_ARM_GIRTH, PROP_NECK, PROP_HEAD, PROP_WAIST].all(func(v): return is_equal_approx(float(v), 1.0)):
		return {"rest": R, "prop": []}      # (all 1: the model as it is)
	var key := str([R.get("hip_c"), R.get("kn_r"), R.get("sh_r"), R.get("H"), PROP_LEG, PROP_THIGH_GIRTH,
		PROP_SHIN_GIRTH, PROP_FOOT, PROP_TORSO, PROP_CHEST, PROP_WIDTH, PROP_BUM, PROP_SHOULDER, PROP_UARM, PROP_FARM,
		PROP_ARM_GIRTH, PROP_NECK, PROP_HEAD, PROP_WAIST])
	if _prop_cache.has(key):
		return _prop_cache[key]
	var trunk := Vector3(PROP_WIDTH, PROP_TORSO, PROP_CHEST)
	var pel := Vector3(PROP_WIDTH, PROP_TORSO, PROP_BUM)
	var thigh_s := Vector3(PROP_THIGH_GIRTH, PROP_LEG, PROP_THIGH_GIRTH)
	var arm_g := PROP_ARM_GIRTH
	# bone -> [root joint, parent bone, scale]
	var waist := Vector3(PROP_WIDTH, PROP_TORSO, PROP_CHEST * PROP_WAIST)
	var spec := {"pelvis": ["hip_c", "", pel], "spine": ["spine", "pelvis", waist], "spine1": ["spine1", "spine", waist],
		"chest": ["chest_p", "spine1", trunk], "neck": ["neck", "chest", Vector3(1, PROP_NECK, 1)],
		"head": ["head_p", "neck", Vector3.ONE * PROP_HEAD]}
	for n in ["r", "l"]:
		spec["clav_" + n] = ["cl_" + n, "chest", Vector3(PROP_SHOULDER, PROP_TORSO, PROP_CHEST)]
		spec["uarm_" + n] = ["sh_" + n, "clav_" + n, Vector3(PROP_UARM, arm_g, arm_g)]
		spec["farm_" + n] = ["el_" + n, "uarm_" + n, Vector3(PROP_FARM, arm_g, arm_g)]
		spec["hand_" + n] = ["wr_" + n, "farm_" + n, Vector3.ONE]
		for f in ["th", "ix", "md", "rg", "pk"]:
			for k in 3:
				spec["%s%d_%s" % [f, k + 1, n]] = ["wr_" + n, "farm_" + n, Vector3.ONE]
		spec["thigh_" + n] = ["hp_" + n, "pelvis", thigh_s]
		spec["hiph_" + n] = ["hp_" + n, "pelvis", (pel + thigh_s) * 0.5]
		spec["shin_" + n] = ["kn_" + n, "thigh_" + n, Vector3(PROP_SHIN_GIRTH, PROP_LEG, PROP_SHIN_GIRTH)]
		spec["foot_" + n] = ["an_" + n, "shin_" + n, Vector3.ONE * PROP_FOOT]
	var A := {}
	var todo: Array = spec.keys()
	while not todo.is_empty():
		var left: Array = []
		for b in todo:
			var e: Array = spec[b]
			var par: String = e[1]
			if par != "" and not A.has(par):
				left.append(b)
				continue
			var J: Vector3 = R.get(e[0], Vector3.ZERO)
			var S: Vector3 = e[2]
			var Jn := J if par == "" else (A[par][0] as Vector3) * J + (A[par][1] as Vector3)
			A[b] = [S, Jn - S * J]
		if left.size() == todo.size():
			break
		todo = left
	# soles back on the ground
	var ball: Vector3 = R.get("ball_r", Vector3.ZERO)
	var g: float = ((A["foot_r"][0] as Vector3) * ball + (A["foot_r"][1] as Vector3)).y - ball.y
	for b in A:
		A[b][1] = (A[b][1] as Vector3) - Vector3(0, g, 0)
	var R2 := R.duplicate()
	for k in R:
		if R[k] is Vector3 and not str(k).begins_with("pose_"):
			var ob := _prop_owner(str(k))
			if ob != "" and A.has(ob):
				R2[k] = (A[ob][0] as Vector3) * (R[k] as Vector3) + (A[ob][1] as Vector3)
	for k in ["ankle_h", "ball_back", "heel_back", "toe_fwd"]:
		if R.has(k):
			R2[k] = float(R[k]) * PROP_FOOT
	var prop: Array = []
	for b in names:
		prop.append(A.get(b, [Vector3.ONE, Vector3.ZERO]))
	var out := {"rest": R2, "prop": prop}
	_prop_cache[key] = out
	print("HD rider proportions: thigh %.3f -> %.3f m, shin %.3f -> %.3f, trunk %.3f -> %.3f, shoulders %.3f -> %.3f (--rider-proportions=model: off)" % [
		(R["hp_r"] as Vector3).distance_to(R["kn_r"]), (R2["hp_r"] as Vector3).distance_to(R2["kn_r"]),
		(R["kn_r"] as Vector3).distance_to(R["an_r"]), (R2["kn_r"] as Vector3).distance_to(R2["an_r"]),
		(R["hip_c"] as Vector3).distance_to(R["sh_c"]), (R2["hip_c"] as Vector3).distance_to(R2["sh_c"]),
		(R["sh_r"] as Vector3).distance_to(R["sh_l"]), (R2["sh_r"] as Vector3).distance_to(R2["sh_l"])])
	return out

## Which bone carries a rest joint (its own root joint goes with its parent: the same point either way).
static func _prop_owner(k: String) -> String:
	var sd := k.right(1)
	if k == "hip_c" or k == "spine" or k.begins_with("hp_"):
		return "pelvis"
	if k == "spine1":
		return "spine"
	if k == "chest_p":
		return "spine1"
	if k == "sh_c" or k == "neck" or k.begins_with("cl_"):
		return "chest"
	if k == "head_p":
		return "neck"
	if k == "head":
		return "head"
	for pre in [["kn_", "thigh_"], ["an_", "shin_"], ["ball_", "foot_"], ["heel_", "foot_"], ["toe_", "foot_"],
			["sh_", "clav_"], ["el_", "uarm_"], ["wr_", "farm_"]]:
		if k.begins_with(str(pre[0])) and k.length() == str(pre[0]).length() + 1:
			return str(pre[1]) + sd
	for f in ["th", "ix", "md", "rg", "pk"]:
		if k.begins_with(f) and k.length() == 5:
			return "hand_" + sd
	return ""

## The proportions on the posed skeleton (after the HD scaling): a bone posed q, o (mapping the PROPORTIONED rest)
## with HD scale s gets scale S s and position o + s q c, so it maps the model's own rest mesh.
func _prop_apply() -> void:
	_prop_pre = {}
	if _prop.is_empty() or _skel == null:
		return
	for i in mini(_prop.size(), _skel.get_bone_count()):
		var e: Array = _prop[i]
		var S: Vector3 = e[0]
		var c: Vector3 = e[1]
		var s := float(_hd_s.get(i, 1.0))
		var q := _skel.get_bone_pose_rotation(i)
		var o := _skel.get_bone_pose_position(i)
		_prop_pre[i] = Transform3D(Basis(q).scaled(Vector3.ONE * s), o)
		_skel.set_bone_pose_scale(i, S * s)
		_skel.set_bone_pose_position(i, o + (q * c) * s)

## HD-2D: the bone groups _hd_scale_bones grows, and their pivots in the rest frame. Head: about a point
## between the head joint and the chin, as near the head joint as lets the chin move <= HD_CHIN_MOVE (the
## nearer the chin, the more the nape stretches). The chin is measured on the body's own face.
func _hd_setup(mesh: ArrayMesh, data: Dictionary) -> void:
	_hd = {}
	if _skel == null or mesh == null or not _rest.has("rig") or not _rest.has("head_p"):
		return
	var head_p: Vector3 = _rest["head_p"]
	var head_m := head_p        # (the head joint on the model's own mesh: the face is looked for there)
	var hb0 := _skel.find_bone("head")
	if hb0 >= 0 and hb0 < _prop.size():
		head_m = (head_p - (_prop[hb0][1] as Vector3)) / (_prop[hb0][0] as Vector3)
	var nose := Vector3(0, 0, 1e9)
	var face := PackedVector3Array()
	for si in mesh.get_surface_count():
		if str((data.get("pieces", {}) as Dictionary).get(mesh.surface_get_name(si), "")) != "skin":
			continue
		for v in (mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			if absf(v.x) < 0.02 and v.y > head_m.y - 0.08 and v.y < head_m.y + 0.16:
				face.append(v)
				if v.y > head_m.y and v.z < nose.z:
					nose = v
	# the chin: the lowest point of the face's middle line no more than 4.5 cm behind the tip of the nose
	var chin := Vector3(0, 1e9, 0)
	for v in face:
		if absf(v.x) < 0.015 and v.z < nose.z + 0.045 and v.y < nose.y - 0.02 and v.y < chin.y:
			chin = v
	if nose.z > 1e8 or chin.y > 1e8:
		print("HD rider: no face found, proportions left as they are")
		return
	var hb := _skel.find_bone("head")
	if hb >= 0 and hb < _prop.size():
		chin = (_prop[hb][0] as Vector3) * chin + (_prop[hb][1] as Vector3)     # (into the proportioned rest)
	var d := head_p.distance_to(chin)
	var w := 1.0
	if hd_head > 1.0:
		w = clampf(1.0 - HD_CHIN_MOVE / maxf((hd_head - 1.0) * d, 1e-4), 0.5, 1.0)
	var pivot := head_p.lerp(chin, w)
	var py_arg := OS.get_environment("VELOSCAPE_HD_PIVOT_Y")
	if py_arg != "old":
		pivot.y = head_p.y + (float(py_arg) if py_arg.is_valid_float() else HD_PIVOT_Y)
	var groups: Array = [{"bones": PackedInt32Array([_skel.find_bone("head")]), "pivot_bone": _skel.find_bone("head"),
		"pivot": pivot, "s": "head"}]
	for n in ["r", "l"]:
		var hand := PackedInt32Array([_skel.find_bone("hand_" + n)])
		for f in ["th", "ix", "md", "rg", "pk"]:
			for k in 3:
				var bi := _skel.find_bone("%s%d_%s" % [f, k + 1, n])
				if bi >= 0:
					hand.append(bi)
		# about the palm (where it holds the bar: debug_joints' palm point), not the wrist: grown about the
		# wrist the palm sat 7-8 mm off the grip (F1); now it stays on it and the wrist sinks that much
		# into the cuff of the forearm instead
		var wr: Vector3 = _rest["wr_" + n]
		var along := Vector3(1.0 if n == "r" else -1.0, 0, 0)
		if _rest.has("md1_" + n):
			along = ((_rest["md1_" + n] as Vector3) - wr).normalized()
		var palm := wr + along * float(_rest.get("palm_d", 0.045 * float(_rest["H"])))
		groups.append({"bones": hand, "pivot_bone": hand[0], "pivot": palm, "s": "hand"})
		groups.append({"bones": PackedInt32Array([_skel.find_bone("foot_" + n)]), "pivot_bone": _skel.find_bone("foot_" + n),
			"pivot": _rest["ball_" + n], "s": "foot"})
	for g in groups:
		if (g["bones"] as PackedInt32Array).has(-1):
			print("HD rider: a bone is missing, proportions left as they are")
			return
	_hd = {"groups": groups, "chin": chin, "head_w": w}
	print("HD rider: chin at %s (%.3f m from the head joint), head pivot %.2f of the way to the chin, at %s (head joint %s)" % [
		str(chin), d, w, str(pivot), str(head_p)])

## HD-2D: grows the head, hands (with their fingers) and feet of the posed skeleton when hd_proportions is
## on, each about its posed pivot: origin o -> P + s (o - P) and scale s, so the bone's whole shape grows
## about P (the skeleton is flat, every bone in rest -> posed space, so each one is set on its own). Runs
## right after the bones were posed this frame (their scale is then left from the frame before; ignored).
func _hd_scale_bones() -> void:
	_hd_pre = {}
	_hd_s = {}
	if not hd_proportions or _hd.is_empty():
		if _hd_on:
			for g in (_hd.get("groups", []) as Array):
				for bi in (g["bones"] as PackedInt32Array):
					_skel.set_bone_pose_scale(bi, Vector3.ONE)
			_hd_on = false
		return
	for g in (_hd["groups"] as Array):
		var s: float = hd_head if g["s"] == "head" else (HD_HAND if g["s"] == "hand" else HD_FOOT)
		var pb: int = g["pivot_bone"]
		var pivot: Vector3 = _skel.get_bone_pose_rotation(pb) * (g["pivot"] as Vector3) + _skel.get_bone_pose_position(pb)
		for bi in (g["bones"] as PackedInt32Array):
			var o := _skel.get_bone_pose_position(bi)
			_hd_pre[bi] = Transform3D(Basis(_skel.get_bone_pose_rotation(bi)), o)
			_skel.set_bone_pose_position(bi, pivot + (o - pivot) * s)
			_skel.set_bone_pose_scale(bi, Vector3.ONE * s)
			_hd_s[bi] = s
	_hd_on = true

## HD-2D (spec B.3): the ID-coded albedo on or off for this rider (the sprite's target only; a ghost keeps
## its look). `view` = the codes drawn as plain colours, for checking the bands in the pose studio.
func set_sprite_ids(on: bool, view := false) -> void:
	sprite_ids = on and not ghost
	_sprite_view = view
	if _body_mi == null:
		return
	if sprite_ids:
		_apply_sprite_ids()
	else:
		for si in _body_mi.mesh.get_surface_count():
			_body_mi.set_surface_override_material(si, null)
		if _body_data.has("pieces"):
			_colour_pieces(_body_mi, _body_data)
		if _jersey_mi != null and is_instance_valid(_jersey_mi) and _jersey_si >= 0:
			_body_mi.set_surface_override_material(_jersey_si, _hidden_material())
			_jersey_mi.visible = true
		if _bib_mi != null and is_instance_valid(_bib_mi):
			_bib_mi.visible = true
		if _glasses_mat != null:
			_glasses_mat.set_shader_parameter("sprite_ids", false)
		_sprite_paint(false)

func _apply_sprite_ids() -> void:
	var mesh := _body_mi.mesh as ArrayMesh
	if mesh == null:
		return
	_plain_head_mats.clear()
	for si in mesh.get_surface_count():
		var src := mesh.surface_get_material(si) as BaseMaterial3D
		var cull := "cull_disabled" if src != null and src.cull_mode == BaseMaterial3D.CULL_DISABLED else "cull_back"
		if not _piece_shaders.has(cull):
			var sh := Shader.new()
			sh.code = PIECE_SHADER.replace("render_mode CULL;", "render_mode %s;" % cull)
			_piece_shaders[cull] = sh
		var sm := ShaderMaterial.new()
		sm.shader = _piece_shaders[cull]
		sm.set_shader_parameter("sprite_ids", true)
		sm.set_shader_parameter("sprite_view", _sprite_view)
		sm.set_shader_parameter("sprite_id", int(_sprite_map.get(mesh.surface_get_name(si), 0)))
		if sprite_plain:
			sm.set_shader_parameter("sprite_plain", true)
			sm.set_shader_parameter("plain_pal", _plain_palette())
			if _tex_rider and src != null and src.albedo_texture != null:
				# the pixel man: every piece reads his texture; a kit colour that is not Standard tints it by brightness
				sm.set_shader_parameter("plain_tex", true)
				sm.set_shader_parameter("albedo_tex", _with_mips(src.albedo_texture))
				sm.set_shader_parameter("tex_own", _tex_own_mask())
				sm.set_shader_parameter("tex_plain", _tex_plain_mask())
				var sid := int(_sprite_map.get(mesh.surface_get_name(si), 0))
				sm.set_shader_parameter("tex_ref", float(_piece_ref(mesh, si, src.albedo_texture, sid == 6)["l"]))
			if not _helm.is_empty() and int(_sprite_map.get(mesh.surface_get_name(si), 0)) in ([5] if _tex_rider else [5, 6]):
				_helm_uniforms(sm)                   # (the clean helmet: its shell, and the scalp seen through its holes)
			if src != null and src.albedo_texture != null and int(_sprite_map.get(mesh.surface_get_name(si), 0)) == 6:
				if not _body_data.has("piece_refs"):
					_body_data["piece_refs"] = {}
				var refs_f: Dictionary = _body_data["piece_refs"]
				if not refs_f.has("skin"):
					refs_f["skin"] = _piece_ref(mesh, si, src.albedo_texture, true)
				var hp_f: Vector3 = (_body_data.get("rest", {}) as Dictionary).get("head_p", Vector3(0.0, 1.639, 0.002))
				sm.set_shader_parameter("albedo_tex", _with_mips(src.albedo_texture))
				sm.set_shader_parameter("ref_c", (refs_f["skin"] as Dictionary)["c"])
				sm.set_shader_parameter("face_y", hp_f.y - 0.095)   # (down to the chin: mouth, lips, the shade under them)
				_plain_skin_mat = sm
				sm.set_shader_parameter("face_nose", _face_nose)
				sm.set_shader_parameter("face_eyes", _glasses_mat == null)
				for a in OS.get_cmdline_user_args():     # tests: --face=<feature share>:<lip red>:<lod>
					if a.begins_with("--face="):
						var fp := a.trim_prefix("--face=").split(":")
						sm.set_shader_parameter("face_k", Vector2(float(fp[0]), float(fp[1]) if fp.size() > 1 else 0.14))
						if fp.size() > 2:
							sm.set_shader_parameter("face_lod", float(fp[2]))
					elif a.begins_with("--nose="):       # tests: how far the nose is brought forward, metres
						sm.set_shader_parameter("nose_out", float(a.trim_prefix("--nose=")))
		if sprite_clean_head and _skel != null:
			var hp: Vector3 = (_body_data.get("rest", {}) as Dictionary).get("head_p", Vector3(0.0, 1.639, 0.002))
			sm.set_shader_parameter("head_cut", Vector3(1.0, hp.y, hp.z))
		# F2: the piece's own normal map, read at a coarse mip (disabled when sprite_clean_head is active so
		# noisy photogrammetry normal maps do not speckle the pixel-art bands)
		if not sprite_clean_head and src != null and src.normal_enabled and src.normal_texture != null:
			sm.set_shader_parameter("normal_tex", _with_mips(src.normal_texture))
			sm.set_shader_parameter("use_normal", true)
			var nm := _nmap_args()
			sm.set_shader_parameter("sprite_nlod", nm.x)
			sm.set_shader_parameter("sprite_ndepth", nm.y)
		_body_mi.set_surface_override_material(si, sm)
	if _glasses_mat != null:
		_glasses_mat.set_shader_parameter("sprite_ids", true)
		_glasses_mat.set_shader_parameter("sprite_view", _sprite_view)
		if sprite_plain:
			var pal := _plain_palette()
			_glasses_mat.set_shader_parameter("sprite_plain", true)
			_glasses_mat.set_shader_parameter("plain_lens", pal[8])
			_glasses_mat.set_shader_parameter("plain_frame", pal[9])
	if _jersey_mi != null and is_instance_valid(_jersey_mi):
		_jersey_mi.visible = false        # (the body's own jersey surface carries the codes)
	if _bib_mi != null and is_instance_valid(_bib_mi):
		_bib_mi.visible = false
	if not sprite_plain:                  # (plain colours: the bike keeps its own look, logos and all)
		_sprite_paint(true)

## sprite_plain: the head's posed-to-rest transform, so the skin's material can tell the face (rest heights above the
## neck) in any pose; called by the sprite pass before each render.
func plain_face_update() -> void:
	if _skel == null or not is_instance_valid(_skel) or (_plain_skin_mat == null and _plain_head_mats.is_empty()):
		return
	var hb_i := _skel.find_bone("head")
	if hb_i < 0:
		return
	var fwd: Transform3D = _skel.get_bone_global_pose(hb_i) * _skel.get_bone_global_rest(hb_i).affine_inverse()
	var inv := fwd.affine_inverse()
	if _plain_skin_mat != null:
		_plain_skin_mat.set_shader_parameter("face_inv", inv)
	for hm in _plain_head_mats:            # (the clean helmet's materials: both ways)
		(hm as ShaderMaterial).set_shader_parameter("face_inv", inv)
		(hm as ShaderMaterial).set_shader_parameter("face_fwd", fwd)

## The pixel man: which piece ids show his texture as it is (bit per id) - those whose Garage colour is Standard; gloves,
## straps and hair always.
func _tex_plain_mask() -> int:
	var m := 0
	for k in _tex_plain:
		m |= 1 << clampi(int(k), 0, 15)
	return m

func _tex_own_mask() -> int:
	var own := [Settings.jersey_color == "auto", Settings.shorts_color == "black", Settings.sock_color == "white",
		Settings.shoe_color == "white", Settings.helmet_color == "auto", Settings.skin_tone == "auto", true,
		Settings.glasses == "standard" or Settings.glasses == "none"]
	var m := (1 << 7) | (1 << 10) | (1 << 11) | (1 << 15)
	for i in own.size():
		if own[i]:
			m |= 1 << (i + 1)
	return m

## The plain kit colours by piece id (linear), for sprite_plain: 1 jersey, 2 shorts, 3 socks, 4 shoes, 5 helmet,
## 6 skin, 7 gloves, 8 lens, 9 glasses frame, 10 / 11 straps, 15 hair (the ids of anim_cyclist_sprite.json).
func _plain_palette() -> PackedVector3Array:
	var white := Color(0.93, 0.93, 0.93)
	var cols := []
	cols.resize(16)
	cols.fill(white)
	cols[1] = JERSEYS.get(Settings.jersey_color, Color(0.37, 0.69, 0.86))
	cols[2] = Color(0.085, 0.085, 0.095) if Settings.shorts_color == "black" else KIT_COLOURS.get(Settings.shorts_color, Color(0.085, 0.085, 0.095))
	cols[3] = white if Settings.sock_color == "white" else KIT_COLOURS.get(Settings.sock_color, white)
	cols[4] = white if Settings.shoe_color == "white" else KIT_COLOURS.get(Settings.shoe_color, white)
	cols[5] = JERSEYS.get(Settings.helmet_color, white)
	cols[6] = skin_colour() if SKINS.has(Settings.skin_tone) else SKINS["medium"]
	cols[7] = Color(0.16, 0.16, 0.18)
	cols[8] = LENSES.get(Settings.glasses, Color(0.30, 0.34, 0.85))
	cols[9] = KIT_COLOURS.get(Settings.glasses_frame, KIT_COLOURS["black"])
	cols[10] = Color(0.10, 0.11, 0.15)
	cols[11] = Color(0.10, 0.11, 0.15)
	cols[15] = Color(0.173, 0.129, 0.098)
	if _tex_rider:
		# a pixel rider's plain pieces: Standard = the rider's own colour
		if Settings.jersey_color == "auto" and _tex_plain.has(1):
			cols[1] = _tex_plain[1]
		if Settings.shorts_color == "black" and _tex_plain.has(2):
			cols[2] = _tex_plain[2]
		# (6 Dec 2026, kit tidy: socks, shoes, sole and hair can be plain too; Standard = the json's colour)
		if Settings.sock_color == "white" and _tex_plain.has(3):
			cols[3] = _tex_plain[3]
		if Settings.shoe_color == "white" and _tex_plain.has(4):
			cols[4] = _tex_plain[4]
		if Settings.helmet_color == "auto" and _tex_plain.has(5):
			cols[5] = _tex_plain[5]
		for k in [10, 11, 15]:
			if _tex_plain.has(k):
				cols[k] = _tex_plain[k]
	var out := PackedVector3Array()
	for c in cols:
		var l: Color = (c as Color).srgb_to_linear()
		out.append(Vector3(l.r, l.g, l.b))
	return out

## F2: HD_NORMAL_LOD / HD_NORMAL_DEPTH, or --sprite-nmap=LOD:DEPTH (tests).
static func _nmap_args() -> Vector2:
	if _sprite_nmap.x < 0.0:
		_sprite_nmap = Vector2(HD_NORMAL_LOD, HD_NORMAL_DEPTH)
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--sprite-nmap="):
				var p := a.trim_prefix("--sprite-nmap=").split(":")
				_sprite_nmap = Vector2(float(p[0]), float(p[1]) if p.size() > 1 else HD_NORMAL_DEPTH)
	return _sprite_nmap

## F2: a texture with a mipmap chain (a model's texture loaded without one is copied once, mipmapped), so the
## sprite pass's textureLod can read a coarse level.
static func _with_mips(tex: Texture2D) -> Texture2D:
	if _mip_copies.has(tex):
		return _mip_copies[tex]
	var img := tex.get_image()
	var out := tex
	if img != null and not img.has_mipmaps():
		if img.is_compressed():
			img.decompress()
		img.generate_mipmaps()
		out = ImageTexture.create_from_image(img)
	_mip_copies[tex] = out
	return out

## F2: the bike's frame paint as SPRITE_PAINT_ID in the sprite pass (on), or its own look again (off). A card bike
## (rb_road, the frame bikes): its frame mesh through FRAME_SHADER, paint = its painted triangles (vertex colour
## R) and the texels of the frame's paint colour. A scene bike (SuperSix 54): its card's paint.nodes through
## SCENE_PAINT_SHADER, paint = the texels of paint.ref (the card's "keep" boxes are not used: they no longer
## match the cut-down frame, and a two-coded chainstay read worse than the odd black leftover in the paint).
func _sprite_paint(on: bool) -> void:
	if ghost:
		return
	var garage := KIT_COLOURS.has(frame_colour_name())
	if _bike_frame_mi != null and is_instance_valid(_bike_frame_mi) and _bike_data.has("paint_ref"):
		if on or garage:
			var fm := _frame_material(_bike_data)
			fm.set_shader_parameter("sprite_ids", on)
			fm.set_shader_parameter("sprite_view", _sprite_view)
			_bike_frame_mi.material_override = fm
		else:
			_bike_frame_mi.material_override = null
	if _sb.has("root") and is_instance_valid(_sb["root"]):
		var paint: Dictionary = _sb.get("paint", {})
		if paint.get("nodes", []).is_empty():
			return
		if not on:
			for nn in (paint.get("nodes", []) as Array):
				var mi := (_sb["root"] as Node3D).find_child(str(nn), true, false) as MeshInstance3D
				if mi != null and mi.mesh != null:
					for si in mi.mesh.get_surface_count():
						mi.set_surface_override_material(si, null)
			if garage:
				_paint_scene_bike(_sb["root"], paint)
			return
		_paint_scene_bike(_sb["root"], paint, true)

## HD-2D (spec B.6), for the pixel sprite: where each wheel is, so it can draw its own wheel and copy the
## hub detail there. One Dictionary per wheel, rear first:
##   which "rear" / "front"; spin = the node that turns with the wheel (its MeshInstance3D descendants,
##   `meshes`, are the real wheel: the sprite sets them to shadows only); parent = the node it hangs from
##   (does not turn with the wheel, leans and steers with the bike: put the sprite wheel and hub copy
##   here); hub = the hub centre and axis = the axle's direction, both in parent's space; radius = the
##   tyre's outer radius in parent units, radius_m the same in metres (bike space, rider at full size),
##   unit_m = metres per parent unit; rim_m = rim depth (0.06 with the "50 mm" wheels, else 0.03).
## Call it after `rebuilt` (a rebuild frees the wheels and everything hung on them).
func sprite_wheel_parents() -> Array:
	if garage_pair != null:
		return garage_pair.wheel_contacts()
	var out: Array = []
	var spins := [["rear", rear_wheel], ["front", front_wheel]]
	if not _sb.is_empty():
		spins = [["rear", _sb["axle_r"]], ["front", _sb["axle_f"]]]
	var r_m := float(_bike_data.get("wheel_r", WHEEL_R)) if _custom_bike else WHEEL_R
	for e in spins:
		var spin := e[1] as Node3D
		if spin == null or spin.get_parent() == null:
			continue
		var parent := spin.get_parent() as Node3D
		# metres (the bike node's frame) per unit of the parent's frame: the scene bike is scaled
		var xf := Transform3D.IDENTITY
		var n: Node = parent
		while n != null and n != bike:
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var unit := xf.basis.x.length()
		var meshes: Array = []
		if spin is MeshInstance3D:
			meshes.append(spin)
		meshes.append_array(spin.find_children("*", "MeshInstance3D", true, false))
		out.append({"which": e[0], "spin": spin, "parent": parent, "hub": spin.position,
			"axis": spin.transform.basis.x.normalized(), "radius": r_m / maxf(unit, 1e-6), "radius_m": r_m,
			"unit_m": unit, "rim_m": 0.06 if Settings.wheel_set == "deep" else 0.03, "meshes": meshes})
	return out

## HD-2D facts for the pose studio: the scale factors, the head pivot, and how far each grown bone's own
## joint now sits from its parent's (by design: the head grows about a point nearer the chin, the feet
## about the ball of the foot; the skin between follows both bones, so it stretches rather than tears).
func debug_hd() -> Dictionary:
	if _hd.is_empty():
		return {}
	var out := {"on": _hd_on, "head": hd_head, "hand": HD_HAND, "foot": HD_FOOT, "head_w": _hd["head_w"], "chin_rest": _hd["chin"]}
	if _hd_on:
		out["chin_posed"] = _bone_xf("head") * (_hd["chin"] as Vector3)
		out["chin_unscaled"] = _bone_xf("head", true) * (_hd["chin"] as Vector3)
		out["chin_move_mm"] = snappedf((out["chin_posed"] as Vector3).distance_to(out["chin_unscaled"]) * 1000.0, 0.1)
		var hp: Vector3 = _rest["head_p"]
		out["head_joint_mm"] = snappedf((_bone_xf("head") * hp).distance_to(_bone_xf("neck") * hp) * 1000.0, 0.1)
		for n in ["r", "l"]:
			var an: Vector3 = _rest["an_" + n]
			out["ankle_%s_mm" % n] = snappedf((_bone_xf("foot_" + n) * an).distance_to(_bone_xf("shin_" + n) * an) * 1000.0, 0.1)
			var wr: Vector3 = _rest["wr_" + n]
			out["wrist_%s_mm" % n] = snappedf((_bone_xf("hand_" + n) * wr).distance_to(_bone_xf("farm_" + n) * wr) * 1000.0, 0.1)
	return out

## Translucent cyan hologram for the PR ghost: one see-through glowing material on every part.
func _apply_ghost_look() -> void:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.45, 0.85, 1.0, 0.38)
	m.emission_enabled = true
	m.emission = Color(0.25, 0.7, 1.0)
	m.emission_energy_multiplier = 0.8
	m.rim_enabled = true
	m.rim = 0.8
	m.cull_mode = BaseMaterial3D.CULL_BACK
	for n in find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## Hip joint centre (mid-pelvis) relative to the saddle's sit point: above the sit bones and a little
## ahead of them. The Meshy body's pelvis sits differently on its hip joints from the classic one.
func _hip_above_sit() -> Vector3:
	if Settings.rider_model != "classic" and not skip_custom_body:
		var hs := GIF_HIP_SIT if gif_pose() else HIP_SIT_MESHY
		return Vector3(0, hs.x * sc, -hs.y * sc)
	return Vector3(0, HIP_SIT_CLASSIC.x * sc, -HIP_SIT_CLASSIC.y * sc)

## Fit a bike that has a fit card to this rider and build it: the saddle slides along the seatpost
## until the knee is at KNEE_BDC at the bottom of the stroke, and along its rails (±4 cm) towards a
## hip joint SETBACK behind the bottom bracket; only if the post can't go low / high enough is the
## frame made a size smaller / bigger (k 0.91..1.09 around the reference 54 cm geometry).
func _fit_card_bike(bp: String, an: Dictionary) -> Dictionary:
	var target := sqrt(thigh * thigh + shank * shank - 2.0 * thigh * shank * cos(KNEE_BDC))
	var off := _hip_above_sit()
	var best := {}
	var k_pref := clampf(float(Settings.rider_height) / 100.0 / FRAME_REF_H * (GIF_FRAME_UP if gif_pose() else 1.0), 0.91, 1.09)
	var sizes: Array = [1.0, 0.97, 1.03, 0.94, 1.06, 0.91, 1.09]
	sizes.sort_custom(func(a, b): return absf(float(a) - k_pref) < absf(float(b) - k_pref))
	for k in sizes:
		var p0 := CustomRider.fit_points(an, WHEEL_R, k, 0.0, 0.0)
		bb_pos = p0["bb"]
		_set_pedals(p0)   # a scene bike brings its own cranks and pedals, scaled with the frame
		var post_max: float = float(p0.get("post_max_extra", POST_MAX_EXTRA))
		var ankle: Vector3 = _foot(1.0, PI, 0.0)["ankle"]
		var exposed: float = p0["post_exposed"]
		var dt := 0.0
		var dz := 0.0
		for _it in 4:
			var lo := -0.4
			var hi := 0.4
			for _i in 30:
				dt = (lo + hi) * 0.5
				var hip: Vector3 = (CustomRider.fit_points(an, WHEEL_R, k, dt, dz)["sit"] as Vector3) + off + Vector3(hip_half, 0, 0)
				if hip.distance_to(ankle) > target:
					hi = dt
				else:
					lo = dt
			var hp: Vector3 = (CustomRider.fit_points(an, WHEEL_R, k, dt, dz)["sit"] as Vector3) + off
			var lim := CustomRider.dz_limits(an, WHEEL_R, k, dt)
			dz = clampf(dz + ((GIF_SETBACK if gif_pose() else SETBACK) * sc - (hp.z - bb_pos.z)), lim.x, lim.y)
		var ok := dt >= -(exposed - 0.03) and dt <= post_max
		var miss := maxf(-(exposed - 0.03) - dt, dt - post_max)
		# (Frame size follows the saddle only. Choosing it for reach too was tried, Nov 2026: for a
		# short-armed rider on the aero bikes the problem is the saddle-to-bar DROP, and a smaller
		# frame lowers the bars further; that needs a stem rise, not a frame size.)
		if ok:
			best = {"k": k, "dt": dt, "dz": dz}
			break
		if best.is_empty() or miss < float(best["miss"]):
			best = {"k": k, "dt": clampf(dt, -(exposed - 0.03), post_max), "dz": dz, "miss": miss}
	# Reach from the rider's own arms (a fitter's stem choice): the hoods go where the shoulders of a
	# HOOD_TORSO-degree torso reach them with the elbows slightly bent (HOOD_ARM x arm length). The
	# cockpit moves at most 6 cm forward (longer stem) / 8 cm back (shorter).
	var pf := CustomRider.fit_points(an, WHEEL_R, float(best["k"]), float(best["dt"]), float(best["dz"]))
	var hip_f: Vector3 = (pf["sit"] as Vector3) + off
	var hood_f: Vector3 = (pf["hood"] as Vector3) + Vector3(0, 0.01 + _hood_palm.y + 0.005, _hood_palm.z)
	# Spacers: when even the shortest stem leaves the hoods out of reach (usually the bars are too
	# LOW for the rider's arms), stack 5 mm spacers under the stem until they come within reach.
	# They lift the bars up the steering axis, which also brings them back a little.
	var steer: Vector3 = an["steer_dir"]
	var rise := 0.0
	var need := _bar_need(hip_f, hood_f)
	# (a scene bike takes no spacers: its stem only gets shorter or longer)
	while need > BAR_BACK_MAX + 0.005 and rise < SPACER_MAX - 1e-4 and not pf.has("no_spacers"):
		rise = minf(rise + 0.005, SPACER_MAX)
		need = _bar_need(hip_f, hood_f + steer * rise)
	var bar_dz := clampf(need, -STEM_FWD_MAX, BAR_BACK_MAX)
	var d := CustomRider.build_bike(bp, an, WHEEL_R, float(best["k"]), float(best["dt"]), float(best["dz"]),
		snappedf(bar_dz, 0.001), snappedf(rise, 0.001))
	if OS.get_cmdline_user_args().has("--fit-log"):
		print("Bike fit: frame %.2f (wanted %.2f), post %+.0f mm, saddle %+.0f mm, stem %+.0f mm (need %+.0f), spacers %.0f mm" % [
			float(best["k"]), k_pref, float(best["dt"]) * 1000.0, float(best["dz"]) * 1000.0, -bar_dz * 1000.0, -need * 1000.0, rise * 1000.0])
	bb_pos = d["bb"]
	_set_pedals(d)
	return d

## How far to move the bars back (+) / forward (-) so the hood hand point is where this rider's
## shoulders reach it on the hoods (HOOD_TORSO torso, HOOD_ARM x arm length): a fitter's stem choice.
## Shoulders include the measured Meshy offset. Clamped to -fwd_max..+8 cm (a model bike's stem only
## stretches well by ~6 cm; the procedural stem is a tube and can take more).
func _bar_shift(hip: Vector3, hood: Vector3, fwd_max := 0.06) -> float:
	return clampf(_bar_need(hip, hood), -fwd_max, BAR_BACK_MAX)

## The same, unclamped: how far the bars would have to move for this rider's reach.
func _bar_need(hip: Vector3, hood: Vector3) -> float:
	var a := deg_to_rad(GIF_HOOD_TORSO if gif_pose() else HOOD_TORSO)
	var sh := hip + Vector3(0, sin(a), -cos(a)) * (torso + _sh_off.x) + Vector3(shoulder_half, 0, 0) \
		+ Vector3(0, -cos(a), -sin(a)) * _sh_off.y
	# (a model with its own hoods grip: measured to the wrist, the hand lies along the hood)
	var hw := hood + _hood_wrist(1.0)
	var arm_len := upper_arm + forearm - (0.0 if _hood_grip.is_empty() else _palm_d)
	var d2 := pow((GIF_HOOD_ARM if gif_pose() else HOOD_ARM) * arm_len, 2.0) - pow(sh.y - hw.y, 2.0) - pow(sh.x - hw.x, 2.0)
	var want_z := sh.z - sqrt(maxf(d2, 0.0))
	return want_z - hw.z

## A model with its own hoods grip keeps its hand along the hood, so on the hoods its arm ends at the
## WRIST: the vector from the palm point back to the wrist (s = side). Zero for the other riders.
func _hood_wrist(s: float) -> Vector3:
	if _hood_grip.is_empty():
		return Vector3.ZERO
	var gd: Vector3 = _hood_grip["dir"]
	return -Vector3(s * gd.x, gd.y, gd.z).normalized() * _palm_d

## Saddle height from the knee angle at the bottom of the stroke; bars scale with the rider.
func _fit() -> void:
	var target := sqrt(thigh * thigh + shank * shank - 2.0 * thigh * shank * cos(KNEE_BDC))
	var foot := _foot(1.0, PI, 0.0)
	var ankle: Vector3 = foot["ankle"]
	var lo := 0.4
	var hi := 1.1
	for _i in 30:
		var mid := (lo + hi) * 0.5
		var hip := bb_pos + SEAT_DIR * mid + Vector3(hip_half, 0.085 * sc, -0.02 * sc)
		if hip.distance_to(ankle) > target:
			hi = mid
		else:
			lo = mid
	var l := (lo + hi) * 0.5
	saddle = bb_pos + SEAT_DIR * l
	hip_seat = saddle + Vector3(0, 0.085 * sc, -0.02 * sc)
	seat_top = bb_pos + SEAT_DIR * minf(0.53 * sc, l - 0.1)
	head_top = bb_pos + Vector3(0, 0.565 * sc, -0.385 * sc)
	head_bot = head_top + Vector3(0, -0.15 * sc, -0.046 * sc)
	steer_axis = (head_top - head_bot).normalized()
	bar_centre = (head_top - head_bot) + Vector3(0, 0.035, -0.10 * sc)

func _tube(parent: Node3D, a: Vector3, b: Vector3, r: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = 1.0
	cm.radial_segments = 10
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	_place(mi, a, b)
	return mi

static func _place(mi: Node3D, a: Vector3, b: Vector3) -> void:
	var d := b - a
	var l := d.length()
	if l < 1e-4:
		return
	var y := d / l
	var x := y.cross(Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT).normalized()
	var z := x.cross(y).normalized()
	mi.transform = Transform3D(Basis(x, y * l, z), (a + b) * 0.5)

func _ball(parent: Node3D, p: Vector3, r: float, mat: Material, squash := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2
	sm.radial_segments = 16
	sm.rings = 8
	mi.mesh = sm
	mi.material_override = mat
	mi.position = p
	mi.scale = squash
	parent.add_child(mi)
	return mi

func _box(parent: Node3D, p: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = p
	parent.add_child(mi)
	return mi

func _disc(parent: Node3D, p: Vector3, r: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = 0.006
	cm.radial_segments = 28
	mi.mesh = cm
	mi.material_override = mat
	mi.rotation = Vector3(0, 0, PI * 0.5)
	mi.position = p
	parent.add_child(mi)
	return mi

func _wheel(parent: Node3D, center: Vector3) -> Node3D:
	var w := Node3D.new()
	w.position = center
	parent.add_child(w)
	var tyre := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = WHEEL_R - 0.028
	tm.outer_radius = WHEEL_R
	tm.rings = 32
	tm.ring_segments = 8
	tyre.mesh = tm
	tyre.material_override = mats["black"]
	tyre.rotation = Vector3(0, 0, PI * 0.5)
	w.add_child(tyre)
	var rim := MeshInstance3D.new()
	var rm := TorusMesh.new()
	rm.inner_radius = WHEEL_R - 0.07
	rm.outer_radius = WHEEL_R - 0.026
	rm.rings = 32
	rm.ring_segments = 6
	rim.mesh = rm
	rim.material_override = mats["frame"]
	rim.rotation = Vector3(0, 0, PI * 0.5)
	rim.scale = Vector3(1, 0.35, 1)
	w.add_child(rim)
	for k in 12:
		var a := TAU * k / 12.0
		_tube(w, Vector3(0, 0, 0), Vector3(0, sin(a), cos(a)) * (WHEEL_R - 0.06), 0.0018, mats["metal"])
	_tube(w, Vector3(-0.05, 0, 0), Vector3(0.05, 0, 0), 0.02, mats["metal"])
	return w

func _build_bike() -> void:
	var f: Material = mats["frame"]
	rear_wheel = _wheel(bike, REAR)
	_tube(bike, bb_pos, seat_top, 0.017, f)
	_tube(bike, seat_top, head_top + Vector3(0, -0.02, 0), 0.016, f)
	_tube(bike, bb_pos, head_bot, 0.022, f)
	_tube(bike, head_bot, head_top, 0.022, f)
	for s in [-1.0, 1.0]:
		_tube(bike, bb_pos + Vector3(s * 0.02, 0, 0), REAR + Vector3(s * 0.06, 0, 0), 0.011, f)
		_tube(bike, seat_top + Vector3(s * 0.01, -0.03, 0), REAR + Vector3(s * 0.06, 0, 0), 0.009, f)
	# Seatpost and saddle.
	_tube(bike, seat_top, saddle, 0.013, mats["black"])
	_box(bike, saddle + Vector3(0, 0.02, -0.02), Vector3(0.13, 0.04, 0.27), mats["black"])
	# Drivetrain: chainring, cassette, chain and rear mech.
	_chainring = _disc(bike, bb_pos + Vector3(0.055, 0, 0), 0.105, mats["metal"])
	_disc(bike, REAR + Vector3(0.062, 0, 0), 0.055, mats["metal"])
	_tube(bike, bb_pos + Vector3(0.058, 0.105, 0), REAR + Vector3(0.062, 0.055, 0), 0.004, mats["chain"])
	var pulley := REAR + Vector3(0.066, -0.095, -0.035)
	_tube(bike, bb_pos + Vector3(0.058, -0.105, 0), pulley, 0.004, mats["chain"])
	_tube(bike, pulley, REAR + Vector3(0.062, -0.055, 0), 0.004, mats["chain"])
	_box(bike, REAR + Vector3(0.07, -0.06, -0.015), Vector3(0.012, 0.09, 0.03), mats["black"])
	# Front end: fork, wheel, stem and bars turn about the steering axis.
	steer_node = Node3D.new()
	steer_node.position = head_bot
	bike.add_child(steer_node)
	var fr := FRONT - head_bot
	for s in [-1.0, 1.0]:
		_tube(steer_node, Vector3(s * 0.02, 0, 0), fr + Vector3(s * 0.05, 0, 0), 0.012, f)
	front_wheel = _wheel(steer_node, fr)
	var top := head_top - head_bot
	_tube(steer_node, top, top + Vector3(0, 0.035, 0.01), 0.016, mats["black"])
	_tube(steer_node, top + Vector3(0, 0.03, 0.01), bar_centre, 0.014, mats["black"])
	_tube(steer_node, bar_centre + Vector3(-0.21, 0, 0), bar_centre + Vector3(0.21, 0, 0), 0.012, mats["black"])
	for s in [-1.0, 1.0]:
		var a := bar_centre + Vector3(s * 0.21, 0, 0)
		var b := a + Vector3(0, -0.02, -0.07)
		var c := b + Vector3(0, -0.11, 0.02)
		var d := c + Vector3(0, -0.02, 0.07)
		_tube(steer_node, a, b, 0.012, mats["black"])
		_tube(steer_node, b, c, 0.012, mats["black"])
		_tube(steer_node, c, d, 0.012, mats["black"])
		_tube(steer_node, b, b + Vector3(0, 0.05, -0.01), 0.016, mats["black"])  # hoods
	# Brake calipers.
	_box(bike, REAR + Vector3(0, WHEEL_R + 0.01, -0.02), Vector3(0.05, 0.03, 0.03), mats["metal"])
	_box(steer_node, fr + Vector3(0, WHEEL_R + 0.01, 0.02), Vector3(0.05, 0.03, 0.03), mats["metal"])
	# Crankset: right arm points up at crank angle 0, left arm down.
	crankset = Node3D.new()
	crankset.position = bb_pos
	bike.add_child(crankset)
	_tube(crankset, Vector3(0.07, 0, 0), Vector3(0.085, CRANK, 0), 0.012, mats["black"])
	_tube(crankset, Vector3(-0.07, 0, 0), Vector3(-0.085, -CRANK, 0), 0.012, mats["black"])
	pedal_l = _box(bike, Vector3.ZERO, Vector3(0.09, 0.015, 0.07), mats["black"])
	pedal_r = _box(bike, Vector3.ZERO, Vector3(0.09, 0.015, 0.07), mats["black"])
	# Cleats: the ball of the foot rides 2.2 cm above the pedal axle (_foot), as on a road pedal;
	# this block fills the space between pedal and sole, so a shoe never looks as if it floats.
	_box(pedal_l, Vector3(-0.01, 0.0145, 0), Vector3(0.05, 0.014, 0.062), mats["chain"])
	_box(pedal_r, Vector3(0.01, 0.0145, 0), Vector3(0.05, 0.014, 0.062), mats["chain"])

## Hand position on the bars (steer space), for one side.
func _grip(kind: String, s: float) -> Vector3:
	if _grips.has(s):
		# Fit-card bike: the model's own grip points (bike space; steer space = bike space - head_bot,
		# a custom bike never steers).
		var g: Dictionary = _grips[s]
		return (g.get(kind, g["hoods"]) as Vector3) - head_bot
	match kind:
		"drops":
			return bar_centre + Vector3(s * 0.21, -0.125, -0.045)
		"tops":
			return bar_centre + Vector3(s * 0.12, 0.012, 0.0)
		_:
			return bar_centre + Vector3(s * 0.205, 0.0, -0.075)

## Body shapes. Every limb is one smooth tube along a bone, sculpted two ways:
##  - PROFILE_*: oval cross-sections [t, half-width, half-depth, depth offset] in metres for a 1.78 m
##    rider, t = 0 at the first joint. Local z = sideways x bone direction: the front of the thigh and
##    shin, the biceps side of the arm, the back of the pelvis / torso / neck / head. The offset moves
##    a section along z (a rounded back, calves to -z, the chin forward).
##  - MUSCLES_*: bulges (and grooves, with a negative height) added on top:
##    [t, spread along t, angle (deg), spread (deg), height (m)]. Angle 0 = +x (the outside of a RIGHT
##    limb; left limbs are mirrored), 90 = +z, 180 = the inside, 270 = -z.

## Trunk: ONE shape from the saddle (t = 0) to the shoulders, so the back runs into the seat with no
## join (a separate pelvis ball / block always looked wrong). Its axis runs from under the pelvis to
## the shoulder line; the depth offsets carry the pelvis tilt and the arc of the spine (most at the
## waist, t 0.29). Hip joints at t 0.09, waist 0.29, shoulder blades 0.81. Bib shorts to t 0.25.
const PROFILE_TRUNK := [[0.0, 0.098, 0.056, 0.0], [0.045, 0.138, 0.082, 0.024], [0.09, 0.158, 0.097, 0.046],
	[0.19, 0.155, 0.1, 0.058], [0.29, 0.146, 0.098, 0.064], [0.42, 0.146, 0.106, 0.056], [0.6, 0.162, 0.118, 0.042],
	[0.8, 0.182, 0.124, 0.03], [0.92, 0.178, 0.112, 0.018], [0.97, 0.158, 0.095, 0.009], [1.0, 0.12, 0.075, 0.0]]
const MUSCLES_TRUNK := [
	[0.09, 0.07, 56.0, 22.0, 0.01], [0.09, 0.07, 124.0, 22.0, 0.01],      # glutes
	[0.07, 0.08, 90.0, 6.0, -0.012],                                        # the cleft between them
	[0.1, 0.06, 0.0, 30.0, 0.004], [0.1, 0.06, 180.0, 30.0, 0.004],       # hips
	[0.36, 0.13, 74.0, 9.0, 0.005], [0.36, 0.13, 106.0, 9.0, 0.005],      # lower-back muscles
	[0.6, 0.25, 90.0, 5.0, -0.006],                                         # spine groove
	[0.64, 0.11, 22.0, 20.0, 0.008], [0.64, 0.11, 158.0, 20.0, 0.008],    # lats
	[0.81, 0.065, 52.0, 18.0, 0.009], [0.81, 0.065, 128.0, 18.0, 0.009],  # shoulder blades
	[0.81, 0.065, 246.0, 22.0, 0.009], [0.81, 0.065, 294.0, 22.0, 0.009], # chest
	[0.81, 0.085, 270.0, 5.0, -0.004],                                      # breastbone
	[0.45, 0.12, 270.0, 38.0, 0.006],                                       # belly
	[0.97, 0.05, 90.0, 38.0, 0.01]]                                         # trapezius towards the neck
const PROFILE_THIGH := [[0.0, 0.082, 0.09, 0.0], [0.2, 0.08, 0.092, 0.004], [0.5, 0.069, 0.08, 0.007],
	[0.75, 0.057, 0.064, 0.005], [0.9, 0.052, 0.055, 0.002], [1.0, 0.051, 0.053, 0.0]]
const MUSCLES_THIGH := [
	[0.38, 0.22, 90.0, 24.0, 0.008],      # rectus femoris (front)
	[0.5, 0.2, 28.0, 28.0, 0.011],        # vastus lateralis (the outer sweep)
	[0.8, 0.085, 140.0, 22.0, 0.015],     # vastus medialis (teardrop above the inner knee)
	[0.76, 0.08, 45.0, 20.0, 0.009],      # outer quad above the knee
	[0.9, 0.04, 90.0, 12.0, -0.004],      # the dip above the kneecap between them
	[0.45, 0.22, 305.0, 22.0, 0.008],     # hamstrings, outer
	[0.45, 0.22, 235.0, 22.0, 0.008],     # hamstrings, inner
	[0.5, 0.25, 270.0, 7.0, -0.004],      # groove between the hamstrings
	[0.2, 0.15, 180.0, 32.0, 0.007],      # adductors (inner upper thigh)
	[0.55, 0.25, 350.0, 9.0, -0.003],     # flat band down the outside
	[0.97, 0.05, 90.0, 24.0, 0.005]]      # towards the kneecap
const PROFILE_SHIN := [[0.0, 0.049, 0.051, 0.0], [0.15, 0.047, 0.053, -0.006], [0.32, 0.044, 0.054, -0.01],
	[0.55, 0.036, 0.042, -0.006], [0.78, 0.028, 0.032, -0.001], [0.92, 0.027, 0.033, 0.0], [1.0, 0.03, 0.037, 0.0]]
const MUSCLES_SHIN := [
	[0.28, 0.1, 226.0, 23.0, 0.019],      # calf, inner head (bigger, lower)
	[0.23, 0.09, 312.0, 21.0, 0.014],     # calf, outer head
	[0.3, 0.12, 268.0, 6.0, -0.005],      # groove between the heads
	[0.42, 0.03, 270.0, 40.0, -0.004],    # where the calf ends and the tendon begins
	[0.48, 0.1, 200.0, 24.0, 0.004], [0.48, 0.1, 340.0, 24.0, 0.004],     # soleus either side
	[0.3, 0.15, 55.0, 20.0, 0.005],       # tibialis anterior (front, outside the shin bone)
	[0.5, 0.25, 122.0, 16.0, -0.003],     # flat inner face of the shin bone
	[0.86, 0.09, 270.0, 11.0, 0.006],     # Achilles tendon
	[0.88, 0.07, 226.0, 13.0, -0.004], [0.88, 0.07, 314.0, 13.0, -0.004], # hollows beside it
	[0.975, 0.025, 0.0, 20.0, 0.007], [0.955, 0.025, 180.0, 20.0, 0.008], # ankle bones
	[0.04, 0.04, 90.0, 22.0, 0.004]]      # below the kneecap
const PROFILE_UPPER_ARM := [[0.0, 0.054, 0.056, 0.0], [0.2, 0.049, 0.053, 0.0], [0.5, 0.044, 0.048, 0.0],
	[0.7, 0.04, 0.043, 0.0], [0.88, 0.036, 0.038, 0.0], [1.0, 0.035, 0.036, 0.0]]
const MUSCLES_UPPER_ARM := [
	[0.14, 0.12, 0.0, 55.0, 0.006],       # deltoid running down the outside
	[0.55, 0.16, 90.0, 32.0, 0.008],      # biceps
	[0.4, 0.15, 300.0, 26.0, 0.007],      # triceps, outer head
	[0.36, 0.15, 240.0, 24.0, 0.005],     # triceps, long head
	[0.98, 0.05, 270.0, 24.0, 0.005]]     # point of the elbow
## Forearm from the elbow to the wrist (the hand is its own part), glove cuff at the end.
const PROFILE_FOREARM := [[0.0, 0.037, 0.036, 0.0], [0.18, 0.04, 0.037, 0.0], [0.45, 0.035, 0.031, 0.0],
	[0.8, 0.028, 0.021, 0.0], [1.0, 0.027, 0.02, 0.0]]
const MUSCLES_FOREARM := [
	[0.2, 0.13, 45.0, 32.0, 0.007],       # brachioradialis / extensors (outer top)
	[0.25, 0.14, 215.0, 32.0, 0.006],     # flexors (inner underside)
	[0.96, 0.03, 320.0, 20.0, 0.004]]     # wrist bone
const PROFILE_NECK := [[0.0, 0.068, 0.06, 0.004], [0.35, 0.056, 0.054, 0.0], [1.0, 0.052, 0.05, 0.0]]
const MUSCLES_NECK := [[0.5, 0.3, 215.0, 14.0, 0.004], [0.5, 0.3, 325.0, 14.0, 0.004], [0.5, 0.12, 270.0, 12.0, 0.004]]
const PROFILE_COLLAR := [[0.0, 0.08, 0.07, 0.004], [0.6, 0.069, 0.063, 0.0], [1.0, 0.065, 0.06, 0.0]]
## Road shoe from heel (t = 0) to toe; local z is up. The offsets keep the sole flat on the line the
## shoe is placed on (4.6 cm under the axis at the heel, 2.6 cm at the toe): narrow heel, instep
## highest at a third, widest at the ball, low toe box.
const PROFILE_SHOE := [[0.0, 0.03, 0.034, -0.012], [0.12, 0.036, 0.04, -0.0036], [0.35, 0.041, 0.04, 0.001],
	[0.6, 0.047, 0.037, 0.003], [0.78, 0.048, 0.03, 0.0], [0.93, 0.044, 0.024, -0.0034], [1.0, 0.037, 0.02, -0.006]]
const MUSCLES_SHOE := [
	[0.5, 0.025, 90.0, 55.0, 0.003],      # strap across the instep
	[0.3, 0.06, 90.0, 28.0, 0.004],       # tongue / top of the foot
	[0.06, 0.06, 0.0, 30.0, 0.003], [0.06, 0.06, 180.0, 30.0, 0.003]]   # heel cup
## Head from chin (t = 0) to crown, 0.235 m tall: narrow jaw and chin forward, widest at the temples.
## The face is at 270 deg (-z).
const PROFILE_HEAD := [[0.0, 0.03, 0.025, -0.07], [0.1, 0.05, 0.055, -0.045], [0.22, 0.064, 0.075, -0.02],
	[0.38, 0.072, 0.088, -0.006], [0.55, 0.077, 0.095, 0.0], [0.75, 0.079, 0.097, 0.006], [0.9, 0.064, 0.08, 0.01],
	[1.0, 0.025, 0.03, 0.01]]
const MUSCLES_HEAD := [
	[0.6, 0.035, 270.0, 38.0, 0.005],                                       # brow
	[0.47, 0.05, 228.0, 15.0, 0.006], [0.47, 0.05, 312.0, 15.0, 0.006],     # cheekbones
	[0.07, 0.05, 270.0, 20.0, 0.007],                                       # chin
	[0.27, 0.06, 270.0, 24.0, 0.004],                                       # mouth area
	[0.2, 0.07, 200.0, 16.0, 0.005], [0.2, 0.07, 340.0, 16.0, 0.005],       # corners of the jaw
	[0.36, 0.06, 240.0, 12.0, -0.003], [0.36, 0.06, 300.0, 12.0, -0.003]]   # hollows of the cheeks
const PELVIS_TILT := 0.38      # the pelvis sits this much more upright than the trunk (rad, ~22 deg)

static var _limb_cache := {}   # shape hash -> [ArrayMesh (no materials), [material key per surface]]

## A sculpted limb as a MeshInstance3D, not yet in the tree. The mesh is built once per shape and
## rider size and shared by every rider (the ghost pool too); each instance sets its own materials.
func _limb_mi(profile: Array, bands: Array, caps: Vector2, sole := "", muscles: Array = [], mirror := false) -> MeshInstance3D:
	var key: int = [profile, bands, caps, sole, muscles, mirror, snappedf(sc, 0.0005)].hash()
	if not _limb_cache.has(key):
		if _limb_cache.size() > 240:
			_limb_cache.clear()
		_limb_cache[key] = _limb_mesh(profile, bands, caps, sole, muscles, mirror)
	var entry: Array = _limb_cache[key]
	var mi := MeshInstance3D.new()
	mi.mesh = entry[0]
	var keys: Array = entry[1]
	for i in keys.size():
		mi.set_surface_override_material(i, mats[keys[i]])
	return mi

func _limb(profile: Array, bands: Array, caps: Vector2, sole := "", muscles: Array = [], mirror := false) -> MeshInstance3D:
	var mi := _limb_mi(profile, bands, caps, sole, muscles, mirror)
	bike.add_child(mi)
	return mi

func _build_body() -> void:
	var r := sc
	# Trunk: seat, hips, back and chest in one sculpted shape (placed by animate()).
	parts["torso"] = _limb(PROFILE_TRUNK, [[0.0, 0.25, "shorts"], [0.25, 1.0, "jersey"]], Vector2(0.05, 0.08), "", MUSCLES_TRUNK)
	parts["neck"] = _limb(PROFILE_NECK, [[0.0, 1.0, "skin"]], Vector2(0.02, 0.02), "", MUSCLES_NECK)
	# Jersey collar: a short ring round the base of the neck, over the join of neck and torso.
	parts["collar"] = _limb(PROFILE_COLLAR, [[0.0, 1.0, "trim"]], Vector2(-1.0, -1.0))
	# Head, facing local -Z: sculpted skull and face, nose, lips, ears, hair, helmet and glasses.
	var head := Node3D.new()
	bike.add_child(head)
	parts["head"] = head
	var skull := _limb_mi(PROFILE_HEAD, [[0.0, 1.0, "skin"]], Vector2(0.03, 0.04), "", MUSCLES_HEAD)
	skull.scale = Vector3(1, 0.235 * r, 1)
	head.add_child(skull)
	# Nose (bridge, tip, nostrils) and lips.
	_seg(head, Vector3(0, 0.004, -0.092) * r, Vector3(0, -0.02, -0.106) * r, 0.0095 * r, mats["skin"])
	_ball(head, Vector3(0, -0.024, -0.108) * r, 0.0125 * r, mats["skin"], Vector3(1.0, 0.85, 1.0))
	for nx in [-1.0, 1.0]:
		_ball(head, Vector3(nx * 0.011, -0.029, -0.099) * r, 0.0085 * r, mats["skin"], Vector3(1.0, 0.8, 1.0))
	_ball(head, Vector3(0, -0.05, -0.089) * r, 0.022 * r, mats["lip"], Vector3(1.1, 0.2, 0.5))
	_ball(head, Vector3(0, -0.058, -0.087) * r, 0.02 * r, mats["lip"], Vector3(1.0, 0.24, 0.5))
	var hair := MeshInstance3D.new()
	var hsm := SphereMesh.new()
	hsm.radius = 0.1 * r
	hsm.height = 0.1 * r
	hsm.is_hemisphere = true
	hair.mesh = hsm
	hair.material_override = mats["hair"]
	hair.rotation.x = PI * 0.5
	hair.position = Vector3(0, 0.022, 0.012) * r
	hair.scale = Vector3(0.84, 1.02, 1.0)
	head.add_child(hair)
	for ex in [-0.08, 0.08]:
		_ball(head, Vector3(ex, 0.0, 0.012) * r, 0.022 * r, mats["skin"], Vector3(0.45, 1.0, 0.8))
	_build_helmet(head, r)
	# Wrap-around glasses: the front of a flattened ellipsoid hugging the face, plus the arms.
	_ball(head, Vector3(0, 0.006, -0.036) * r, 0.1 * r, mats["lens"], Vector3(0.86, 0.2, 0.67))
	for gx in [-0.079, 0.079]:
		_box(head, Vector3(gx, 0.012, -0.03) * r, Vector3(0.005, 0.007, 0.1) * r, mats["vent"])
	# Chin straps from in front of the ears to under the jaw.
	for sx in [-1.0, 1.0]:
		_tube(head, Vector3(sx * 0.078, 0.034, -0.022) * r, Vector3(sx * 0.03, -0.105, -0.045) * r, 0.0035 * r, mats["vent"])
		_tube(head, Vector3(sx * 0.078, 0.03, 0.042) * r, Vector3(sx * 0.03, -0.105, -0.045) * r, 0.0035 * r, mats["vent"])
	for s in [-1.0, 1.0]:
		var left: bool = s < 0.0
		parts["delt%d" % s] = _ball(bike, Vector3.ZERO, 0.057 * r, mats["sleeve"], Vector3(0.9, 1.0, 1.05))
		parts["upper_arm%d" % s] = _limb(PROFILE_UPPER_ARM, [[0.0, 0.42, "sleeve"], [0.42, 0.47, "trim"], [0.47, 1.0, "skin"]],
			Vector2(0.08, 0.06), "", MUSCLES_UPPER_ARM, left)
		parts["elbow%d" % s] = _ball(bike, Vector3.ZERO, 0.035 * r, mats["skin"])
		parts["forearm%d" % s] = _limb(PROFILE_FOREARM, [[0.0, 0.86, "skin"], [0.86, 1.0, "glove"]], Vector2(0.05, 0.05),
			"", MUSCLES_FOREARM, left)
		parts["hand%d" % s] = _build_hand(s, r)
		parts["thigh%d" % s] = _limb(PROFILE_THIGH, [[0.0, 0.68, "shorts"], [0.68, 0.75, "gripper"], [0.75, 1.0, "skin"]],
			Vector2(0.08, 0.06), "", MUSCLES_THIGH, left)
		# Knee: one rounded joint, set a little forward of the joint centre by animate() so the front
		# reads as the kneecap (a separate kneecap piece looked like a stuck-on pad).
		parts["knee%d" % s] = _ball(bike, Vector3.ZERO, 0.051 * r, mats["skin"], Vector3(1.06, 1.0, 1.0))
		parts["shin%d" % s] = _limb(PROFILE_SHIN, [[0.0, 0.78, "skin"], [0.78, 1.0, "sock"]], Vector2(0.05, 0.04),
			"", MUSCLES_SHIN, left)
		# Shoe: dark heel cup, white upper, black sole, and a closure dial on the outside of the
		# instep (a child of the stretched shoe, so its length is scaled back to stay round).
		var shoe := _limb(PROFILE_SHOE, [[0.0, 0.1, "sole"], [0.1, 1.0, "shoe"]], Vector2(0.05, 0.045), "sole", MUSCLES_SHOE, left)
		var shoe_len := (heel_back + ball_back + toe_fwd)
		_ball(shoe, Vector3(s * 0.03 * r, -0.07, 0.031 * r), 0.011 * r, mats["vent"], Vector3(0.9, 0.9 / shoe_len, 0.55))
		parts["shoe%d" % s] = shoe

## Gloved hand gripping the bar, built once in its own frame and placed by animate():
## origin = wrist, -Z = along the hand (fingers), +Y = thumb side, palm towards -s X (so the palm
## faces in on the hoods for both hands). A fingerless race mitt: gloved palm and first finger
## segments, bare finger ends, each finger curled round the bar.
func _build_hand(s: float, r: float) -> Node3D:
	var hand := Node3D.new()
	bike.add_child(hand)
	var palm := -s
	_ball(hand, Vector3(s * 0.004, 0, -0.05) * r, 0.05 * r, mats["glove"], Vector3(0.36, 0.88, 1.02))
	# Fingers: [y across the knuckles, proximal length, distal length, radius] (index .. little).
	var fingers := [[0.028, 0.045, 0.042, 0.0095], [0.009, 0.05, 0.046, 0.0098], [-0.011, 0.047, 0.043, 0.0093],
		[-0.029, 0.037, 0.034, 0.0085]]
	var curl1 := deg_to_rad(48.0)
	var curl2 := deg_to_rad(62.0)
	var dirf := func(a: float) -> Vector3: return Vector3(0, 0, -1) * cos(a) + Vector3(palm, 0, 0) * sin(a)
	for f in fingers:
		var k := Vector3(s * 0.006, float(f[0]), -0.094) * r
		var p1: Vector3 = k + (dirf.call(curl1 * 0.6) as Vector3) * float(f[1]) * r
		var p2: Vector3 = p1 + (dirf.call(curl1 + curl2) as Vector3) * float(f[2]) * r
		_seg(hand, k, p1, float(f[3]) * r, mats["glove"])
		_seg(hand, p1, p2, float(f[3]) * 0.92 * r, mats["skin"])
	# Thumb: from the base of the palm over the top of the bar / hood, curling round it.
	var t0 := Vector3(palm * 0.008, 0.033, -0.03) * r
	var t1 := t0 + Vector3(palm * 0.45, 0.42, -0.79).normalized() * 0.042 * r
	var t2 := t1 + Vector3(palm * 0.8, 0.05, -0.6).normalized() * 0.034 * r
	_seg(hand, t0, t1, 0.0115 * r, mats["glove"])
	_seg(hand, t1, t2, 0.0105 * r, mats["skin"])
	return hand

## A capsule from a to b (radius r), not stretched: for fingers.
func _seg(parent: Node3D, a: Vector3, b: Vector3, r: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = r
	cm.height = (b - a).length() + 2.0 * r
	cm.radial_segments = 10
	cm.rings = 2
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	var y := (b - a).normalized()
	var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
	mi.transform = Transform3D(Basis(x, y, x.cross(y)), (a + b) * 0.5)
	return mi

## Road helmet (owner, Nov 2026: the old white dish "looks crap, try make something slicker"): one
## sculpted aero shell in the head frame (facing -Z, origin at the middle of the skull, metres at
## 1.78 m; the node is scaled with the rider). A teardrop in plan with a low brow, a long tail that
## drops over the back of the head and a rim that rolls under. The paint, the dark lower edge, the
## accent stripe and the vents (crisp edges, a lit wall and a dark floor; the mesh itself stays
## smooth) are all drawn by HELMET_SHADER from the vent centre lines (_make_helmet_segs) and
## UV.x = distance up the shell from the beltline (m, negative on the roll below it), UV.y = 0 at
## the front centre .. 1 at the tail.
const HELMET_HALF_W := 0.094                   # at the beltline (the widest contour)
const HELMET_FRONT := 0.112                    # the beltline reaches this far ahead of the skull centre (brow)
const HELMET_REAR := 0.162                     # and this far behind it (tail)
const HELMET_CROWN := Vector3(0, 0.137, 0.0)
const HELMET_TUCK := 0.075                     # the rim rolls in by this fraction below the beltline
const HELMET_NU := 128                         # columns round the shell
const HELMET_NT := 36                          # rows, beltline to crown
const HELMET_NB := 6                           # rows, rim to beltline
## Vents: [half (1 front, -1 rear), mirrored, [x, t, radius] ...]: x = sideways from the centre
## line, t = 0 at the beltline .. 1 at the crown. Slots running front to back, a little narrower
## towards the crown. (Rear: long slots only. Two short ones over a low centre port read as a face
## from the chase camera.)
const HELMET_VENTS := [
	[1.0, false, [0.0, 0.10, 0.0080], [0.0, 0.44, 0.0060]],
	[1.0, true, [0.026, 0.10, 0.0086], [0.027, 0.45, 0.0076], [0.028, 0.78, 0.0054]],
	[1.0, true, [0.056, 0.14, 0.0076], [0.061, 0.46, 0.0055]],
	[-1.0, true, [0.023, 0.78, 0.0050], [0.020, 0.50, 0.0066], [0.018, 0.25, 0.0072]],
	[-1.0, true, [0.052, 0.50, 0.0050], [0.047, 0.27, 0.0062]],
]
const HELMET_SHADER := "
shader_type spatial;
uniform vec3 paint : source_color = vec3(0.95, 0.95, 0.95);
uniform vec3 accent : source_color = vec3(0.45, 0.2, 0.75);
uniform int seg_n = 0;
uniform vec3 seg_a[64];
uniform vec3 seg_b[64];
uniform float seg_r[64];
uniform vec3 lamp_p[3];   // the rear light: a short bar across the tail
varying vec3 lp;

// Signed distance to the nearest vent (negative inside) and the direction away from its centre line.
float vent_field(vec3 p, out vec3 away) {
	float d = 1.0;
	away = vec3(0.0, 1.0, 0.0);
	for (int i = 0; i < seg_n; i++) {
		vec3 ab = seg_b[i] - seg_a[i];
		float h = clamp(dot(p - seg_a[i], ab) / max(dot(ab, ab), 1e-9), 0.0, 1.0);
		vec3 q = p - seg_a[i] - ab * h;
		float l = length(q);
		if (l - seg_r[i] < d) {
			d = l - seg_r[i];
			away = q / max(l, 1e-6);
		}
	}
	return d;
}

float seg_dist(vec3 p, vec3 a, vec3 b) {
	vec3 ab = b - a;
	return length(p - a - ab * clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-9), 0.0, 1.0));
}

void vertex() {
	lp = VERTEX;
}

void fragment() {
	const float BEVEL = 0.0028;   // width of the wall that drops into a vent
	vec3 away;
	float d = vent_field(lp, away);
	float aa = max(fwidth(d), 0.00005);
	float inside = 1.0 - smoothstep(-aa, aa, d);
	float floor_m = 1.0 - smoothstep(-BEVEL - aa, -BEVEL + aa, d);
	float wall = inside * (1.0 - floor_m);
	float belt = UV.x;
	float tail = UV.y;
	float ab = max(fwidth(belt), 0.00005);
	float lower = 1.0 - smoothstep(-0.002 - ab, -0.002 + ab, belt);
	float w = 0.003 + 0.008 * smoothstep(0.15, 1.0, tail);
	float band = smoothstep(0.004 - ab, 0.004 + ab, belt) * (1.0 - smoothstep(0.004 + w - ab, 0.004 + w + ab, belt));
	vec3 col = mix(paint, accent, band);
	col = mix(col, vec3(0.03, 0.03, 0.035), lower);
	col *= 1.0 - 0.22 * wall;
	col = mix(col, vec3(0.014, 0.014, 0.016), floor_m);
	// The wall of a vent leans in towards its centre line, so it catches the light on one side.
	vec3 av = mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * away);
	av -= NORMAL * dot(av, NORMAL);
	NORMAL = normalize(NORMAL - 1.5 * wall * av / max(length(av), 1e-5));
	float dl = min(seg_dist(lp, lamp_p[0], lamp_p[1]), seg_dist(lp, lamp_p[1], lamp_p[2])) - 0.0034;
	float al = max(fwidth(dl), 0.00005);
	float lamp = 1.0 - smoothstep(-al, al, dl);
	col = mix(col, vec3(0.5, 0.02, 0.02), lamp);
	EMISSION = vec3(1.0, 0.07, 0.04) * 0.8 * lamp;
	float matte = max(floor_m, lower) * (1.0 - lamp);
	ALBEDO = col;
	ROUGHNESS = mix(0.18, 0.85, matte);
	SPECULAR = mix(0.5, 0.25, matte);
	CLEARCOAT = 0.9 * (1.0 - matte);
	CLEARCOAT_ROUGHNESS = 0.06;
}
"

static var _helmet_mesh: ArrayMesh = null
static var _helmet_shader: Shader = null
static var _helmet_segs: Array = []   # [segment starts, segment ends, radii] of the vent centre lines

func _build_helmet(head: Node3D, r: float) -> void:
	if _helmet_mesh == null:
		_helmet_mesh = _make_helmet_mesh()
	var shell := MeshInstance3D.new()
	shell.mesh = _helmet_mesh
	shell.material_override = mats["helmet"]
	shell.scale = Vector3.ONE * r
	head.add_child(shell)

## Helmet paint: gloss shell in `paint`, a stripe in `accent` that widens towards the tail, matt
## black lower edge and vents, and a small red light on the tail.
static func _helmet_material(paint: Color, accent: Color) -> ShaderMaterial:
	if _helmet_shader == null:
		_helmet_shader = Shader.new()
		_helmet_shader.code = HELMET_SHADER
	if _helmet_segs.is_empty():
		_helmet_segs = _make_helmet_segs()
	var m := ShaderMaterial.new()
	m.shader = _helmet_shader
	m.set_shader_parameter("paint", paint)
	m.set_shader_parameter("accent", accent)
	m.set_shader_parameter("seg_n", (_helmet_segs[0] as PackedVector3Array).size())
	m.set_shader_parameter("seg_a", _helmet_segs[0])
	m.set_shader_parameter("seg_b", _helmet_segs[1])
	m.set_shader_parameter("seg_r", _helmet_segs[2])
	m.set_shader_parameter("lamp_p", PackedVector3Array([_helmet_at(-0.012, 0.12, -1.0), _helmet_at(0.0, 0.12, -1.0),
		_helmet_at(0.012, 0.12, -1.0)]))
	return m

## The beltline at azimuth phi (0 = front centre, + = the rider's right):
## [x, z, height, the rim's drop below it, the squareness of the dome above it].
static func _helmet_belt(phi: float) -> Array:
	var s := sin(phi)
	var c := cos(phi)
	var f := 0.5 * (1.0 - c)
	var e := 2.0 / (2.3 if c > 0.0 else 1.88)
	var x := HELMET_HALF_W * signf(s) * pow(absf(s), e)
	var z := (-HELMET_FRONT if c > 0.0 else HELMET_REAR) * pow(absf(c), e)
	var y := 0.040 - 0.038 * smoothstep(0.45, 1.0, f)
	var drop := 0.012 + 0.004 * smoothstep(0.5, 1.0, f)
	var m := 2.3 - (0.25 if c > 0.0 else 0.4) * c * c
	return [x, z, y, drop, m]

## A point of the shell. row 0..1: beltline to crown; -1..0: rim to beltline (the rim rolls under);
## -2..-1: the underside, from the rim in towards the head.
static func _helmet_point(phi: float, row: float) -> Vector3:
	var b: Array = _helmet_belt(phi)
	var bx: float = b[0]
	var bz: float = b[1]
	var by: float = b[2]
	if row >= 0.0:
		var al := minf(row, 1.0) * PI * 0.5
		var e: float = 2.0 / float(b[4])
		var h := pow(maxf(cos(al), 0.0), e)
		var v := pow(maxf(sin(al), 0.0), e)
		return Vector3(bx * h, by + (HELMET_CROWN.y - by) * v, HELMET_CROWN.z + (bz - HELMET_CROWN.z) * h)
	var q := minf(-row, 1.0) * PI * 0.5
	var k := 1.0 - HELMET_TUCK * (1.0 - cos(q))
	var y := by - float(b[3]) * sin(q)
	if row < -1.0:
		var u := clampf(-row - 1.0, 0.0, 1.0)
		k = lerpf(k, 0.6, u)
		y += 0.004 * u
	return Vector3(bx * k, y, bz * k)

## The shell point at height t (0 beltline .. 1 crown) that is x to the side of the centre line, on
## the front (half > 0) or the rear half.
static func _helmet_at(x: float, t: float, half: float) -> Vector3:
	var lo := 0.0
	var hi := PI * 0.5
	for _k in 32:
		var mid := (lo + hi) * 0.5
		if _helmet_point(mid if half > 0.0 else PI - mid, t).x < absf(x):
			lo = mid
		else:
			hi = mid
	var a := (lo + hi) * 0.5
	var p := _helmet_point(a if half > 0.0 else PI - a, t)
	if x < 0.0:
		p.x = -p.x
	return p

## Vent centre lines as short 3D segments lying on the shell, each with its own radius.
static func _make_helmet_segs() -> Array:
	var sa := PackedVector3Array()
	var sb := PackedVector3Array()
	var sr := PackedFloat32Array()
	const SUB := 5
	for vent: Array in HELMET_VENTS:
		var half: float = vent[0]
		var pts: Array = vent.slice(2)
		var sides: Array = [1.0, -1.0] if bool(vent[1]) else [1.0]
		for side: float in sides:
			for k in pts.size() - 1:
				var p0: Array = pts[k]
				var p1: Array = pts[k + 1]
				var prev := _helmet_at(float(p0[0]) * side, float(p0[1]), half)
				for q in range(1, SUB + 1):
					var f := float(q) / SUB
					var cur := _helmet_at(lerpf(float(p0[0]), float(p1[0]), f) * side, lerpf(float(p0[1]), float(p1[1]), f), half)
					if sa.size() < 64:
						sa.append(prev)
						sb.append(cur)
						sr.append(lerpf(float(p0[2]), float(p1[2]), f - 0.5 / SUB))
					prev = cur
	return [sa, sb, sr]

## The shell as a smooth mesh (the shader draws the vents): rings from the inner edge of the
## underside, round the rim, up to the crown.
static func _make_helmet_mesh() -> ArrayMesh:
	var rows: Array[float] = [-2.0, -1.5]
	for k in HELMET_NB + 1:
		rows.append(-1.0 + float(k) / HELMET_NB)
	for k in range(1, HELMET_NT + 1):
		rows.append(float(k) / HELMET_NT)
	var nu := HELMET_NU
	var nr := rows.size()
	var belt_row := 2 + HELMET_NB
	var pv := PackedVector3Array()
	var pn := PackedVector3Array()
	var pu := PackedVector2Array()
	pv.resize(nu * nr)
	pn.resize(nu * nr)
	pu.resize(nu * nr)
	for j in nr:
		for i in nu:
			pv[j * nu + i] = _helmet_point(-PI + TAU * i / nu, rows[j])
	for i in nu:
		var tail := absf(-PI + TAU * i / nu) / PI
		pu[belt_row * nu + i] = Vector2(0.0, tail)
		var acc := 0.0
		for j in range(belt_row + 1, nr):
			acc += pv[j * nu + i].distance_to(pv[(j - 1) * nu + i])
			pu[j * nu + i] = Vector2(acc, tail)
		acc = 0.0
		for j in range(belt_row - 1, -1, -1):
			acc -= pv[j * nu + i].distance_to(pv[(j + 1) * nu + i])
			pu[j * nu + i] = Vector2(acc, tail)
	var ref := Vector3(0, 0.06, 0.02)
	for j in nr:
		for i in nu:
			var du := pv[j * nu + (i + 1) % nu] - pv[j * nu + (i + nu - 1) % nu]
			var dv := pv[mini(j + 1, nr - 1) * nu + i] - pv[maxi(j - 1, 0) * nu + i]
			var n := du.cross(dv)
			if n.length_squared() < 1e-14:
				n = Vector3.UP
			n = n.normalized()
			if n.dot(pv[j * nu + i] - ref) < 0.0:
				n = -n
			pn[j * nu + i] = n
	var lst: Array = []
	for j in nr - 1:
		for i in nu:
			var a := j * nu + i
			var b := j * nu + (i + 1) % nu
			var c := (j + 1) * nu + (i + 1) % nu
			var d := (j + 1) * nu + i
			_tri_i(lst, pv, pn, a, b, c)
			if j < nr - 2:   # the top ring closes on the crown: one triangle per column
				_tri_i(lst, pv, pn, a, c, d)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pv
	arr[Mesh.ARRAY_NORMAL] = pn
	arr[Mesh.ARRAY_TEX_UV] = pu
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array(lst)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh

## Sculpted limb mesh along local +Y from -0.5 (t = 0, first joint) to +0.5 (t = 1), stretched to the
## bone length when placed (_orient). Returns [ArrayMesh without materials, [material key per surface]].
##  - Oval cross-sections from `profile` (x sideways, z front/back, plus a z offset), with `muscles`
##    (bulges / grooves, see MUSCLES_*) added along the radius; `mirror` flips them for a left limb.
##  - Kit `bands` ([[t0, t1, material], ...]) split it into surfaces; `sole`: material for the
##    underside (shoes). Rounded ends reach `caps` (in t) past each joint.
##  - UV: u around (0 = +x side, 0.25 = +z, 0.75 = -z); v = 0.1 + 0.9 (1 - t) on the side wall and
##    0.1 -> 0 over the end cap, so a jersey's collar stripe (v < 0.04) is a ring round the neck.
##  - Normals come from the sculpted surface itself; vertex colours are a touch lighter on a bulge
##    and darker in a groove, which helps the shapes read in flat light.
func _limb_mesh(profile: Array, bands: Array, caps: Vector2, sole: String, muscles: Array, mirror: bool) -> Array:
	const SEGS := 28
	const CAP_RINGS := 5
	const SHADE_GAIN := 7.0
	var ts: Array = []
	for k in 41:
		ts.append(k / 40.0)
	for p in profile:
		ts.append(float(p[0]))
	for b in bands:
		ts.append(float(b[0]))
		ts.append(float(b[1]))
	ts.sort()
	# Rings: [y, t, radius factor (caps close to a point), texture v, y of the ring's centre].
	# A negative cap leaves that end open (a collar or cuff: a ring, not a closed shape).
	var rings: Array = []
	for j in (CAP_RINGS if caps.x >= 0.0 else 0):   # start cap, pole first
		var phi := PI * 0.5 * j / CAP_RINGS
		rings.append([-0.5 - caps.x * cos(phi), 0.0, maxf(sin(phi), 0.08), 1.0, -0.5])
	var last := -1.0
	for tv in ts:
		var t: float = tv
		if t - last < 1e-4 or t < 0.0 or t > 1.0:
			continue
		last = t
		rings.append([t - 0.5, t, 1.0, 0.1 + 0.9 * (1.0 - t), t - 0.5])
	for j in range((CAP_RINGS if caps.y >= 0.0 else 0) - 1, -1, -1):   # end cap, pole last
		var phi := PI * 0.5 * j / CAP_RINGS
		rings.append([0.5 + caps.y * cos(phi), 1.0, maxf(sin(phi), 0.08), 0.1 * sin(phi), 0.5])
	var nr := rings.size()
	var cols := SEGS + 1   # the seam column is doubled so u runs 0..1
	var pv := PackedVector3Array()
	var pn := PackedVector3Array()
	var pu := PackedVector2Array()
	var pc := PackedColorArray()
	pv.resize(nr * cols)
	pn.resize(nr * cols)
	pu.resize(nr * cols)
	pc.resize(nr * cols)
	var zos := PackedFloat32Array()
	zos.resize(nr)
	# Muscles: angles in radians (mirrored for a left limb), heights scaled with the rider.
	var mus: Array = []
	for m in muscles:
		var ang := deg_to_rad(float(m[2]))
		if mirror:
			ang = PI - ang
		mus.append([float(m[0]), float(m[1]), ang, deg_to_rad(float(m[3])), float(m[4]) * sc])
	for i in nr:
		var rg: Array = rings[i]
		var t: float = rg[1]
		var f: float = rg[2]
		var pr := _profile_at(profile, t) * sc
		zos[i] = pr.z
		var mw: Array = []   # muscles reaching this ring: [angle, spread, height here]
		for m in mus:
			var dt: float = (t - float(m[0])) / float(m[1])
			var h: float = float(m[4]) * exp(-0.5 * dt * dt) * f
			if absf(h) > 1e-5:
				mw.append([m[2], m[3], h])
		var bs := PackedFloat32Array()
		bs.resize(SEGS)
		var mean := 0.0
		for k in SEGS:
			var a := TAU * k / SEGS
			var b := 0.0
			for w in mw:
				var da: float = wrapf(a - float(w[0]), -PI, PI) / float(w[1])
				b += float(w[2]) * exp(-0.5 * da * da)
			bs[k] = b
			mean += b / SEGS
		for k in cols:
			var a := TAU * (k % SEGS) / SEGS
			var b: float = bs[k % SEGS]
			var vi := i * cols + k
			pv[vi] = Vector3(cos(a) * (pr.x * f + b), float(rg[0]), sin(a) * (pr.y * f + b) + pr.z)
			pu[vi] = Vector2(float(k) / SEGS, float(rg[3]))
			# Shade against the ring's average: muscle bellies a touch lighter, the gaps darker.
			var c := clampf(1.0 + SHADE_GAIN * (b - mean) / sc, 0.8, 1.07)
			pc[vi] = Color(c, c, c)
	# Normals from the surface: across the ring x along the limb, pointing away from the axis.
	for i in nr:
		var il := maxi(i - 1, 0)
		var ih := mini(i + 1, nr - 1)
		var centre := Vector3(0, float(rings[i][4]), zos[i])
		for k in SEGS:
			var p := pv[i * cols + k]
			var ta := pv[i * cols + (k + 1) % SEGS] - pv[i * cols + (k + SEGS - 1) % SEGS]
			var tl := pv[ih * cols + k] - pv[il * cols + k]
			var n := tl.cross(ta)
			var out := p - centre
			if n.length_squared() < 1e-16:
				n = out
			elif n.dot(out) < 0.0:
				n = -n
			pn[i * cols + k] = n.normalized()
		pn[i * cols + SEGS] = pn[i * cols]
	# Triangles, sorted into a surface per material.
	var tris := {}
	var order: Array = []
	for i in nr - 1:
		var tm: float = (float(rings[i][1]) + float(rings[i + 1][1])) * 0.5
		var band_mat: String = str(bands[0][2]) if tm <= 0.0 else str(bands[bands.size() - 1][2])
		for b in bands:
			if tm >= float(b[0]) and tm <= float(b[1]):
				band_mat = str(b[2])
				break
		for k in SEGS:
			var key := band_mat
			if sole != "" and sin(TAU * (k + 0.5) / SEGS) < -0.55:
				key = sole
			if not tris.has(key):
				tris[key] = []
				order.append(key)
			var lst: Array = tris[key]
			var q0 := i * cols + k
			var q1 := i * cols + k + 1
			var q2 := (i + 1) * cols + k + 1
			var q3 := (i + 1) * cols + k
			_tri_i(lst, pv, pn, q0, q1, q2)
			_tri_i(lst, pv, pn, q0, q2, q3)
	var mesh := ArrayMesh.new()
	for key in order:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = pv
		arr[Mesh.ARRAY_NORMAL] = pn
		arr[Mesh.ARRAY_TEX_UV] = pu
		arr[Mesh.ARRAY_COLOR] = pc
		arr[Mesh.ARRAY_INDEX] = PackedInt32Array(tris[key])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return [mesh, order]

## One indexed triangle; front faces are clockwise in Godot, so swap two corners if needed.
static func _tri_i(lst: Array, pv: PackedVector3Array, pn: PackedVector3Array, a: int, b: int, c: int) -> void:
	if (pv[b] - pv[a]).cross(pv[c] - pv[a]).dot(pn[a] + pn[b] + pn[c]) > 0.0:
		lst.append(a)
		lst.append(c)
		lst.append(b)
	else:
		lst.append(a)
		lst.append(b)
		lst.append(c)

## (half-width, half-depth, depth offset) at t: a smooth curve through the profile's sections
## (Catmull-Rom; the old ease-in / ease-out between sections left a flat spot at every one, which
## showed as ripples down a long shape such as the back).
static func _profile_at(profile: Array, t: float) -> Vector3:
	var n := profile.size()
	var i := 0
	while i < n - 2 and t > float(profile[i + 1][0]):
		i += 1
	var p1 := _profile_row(profile[i])
	var p2 := _profile_row(profile[i + 1])
	var t1 := float(profile[i][0])
	var t2 := float(profile[i + 1][0])
	var span := maxf(t2 - t1, 1e-4)
	var f := clampf((t - t1) / span, 0.0, 1.0)
	# Tangents from the neighbouring sections (one-sided at the ends), in units of this span.
	var m1 := (p2 - p1)
	var m2 := (p2 - p1)
	if i > 0:
		m1 = (p2 - _profile_row(profile[i - 1])) * (span / maxf(t2 - float(profile[i - 1][0]), 1e-4))
	if i < n - 2:
		m2 = (_profile_row(profile[i + 2]) - p1) * (span / maxf(float(profile[i + 2][0]) - t1, 1e-4))
	var f2 := f * f
	var f3 := f2 * f
	var out := p1 * (2.0 * f3 - 3.0 * f2 + 1.0) + m1 * (f3 - 2.0 * f2 + f) + p2 * (-2.0 * f3 + 3.0 * f2) + m2 * (f3 - f2)
	return Vector3(maxf(out.x, 0.004), maxf(out.y, 0.004), out.z)

static func _profile_row(row: Array) -> Vector3:
	return Vector3(float(row[1]), float(row[2]), float(row[3]) if row.size() > 3 else 0.0)

## Jersey print in torso UV space (u = 0.25 back centre, 0.75 chest, 0/0.5 the sides; v = 0 at the
## collar, 0.84 at the hem): dark side panels, a chest band all the way round, collar, zip and the
## three rear pockets.
func _jersey_texture(base: Color, trim: Color) -> ImageTexture:
	const S := 512
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	img.fill(base)
	var panel := base.darkened(0.45)
	var rect := func(u0: float, v0: float, u1: float, v1: float, c: Color) -> void:
		img.fill_rect(Rect2i(int(u0 * S), int(v0 * S), maxi(1, int((u1 - u0) * S)), maxi(1, int((v1 - v0) * S))), c)
	rect.call(0.0, 0.1, 0.07, 1.0, panel)
	rect.call(0.93, 0.1, 1.0, 1.0, panel)
	rect.call(0.43, 0.1, 0.57, 1.0, panel)
	rect.call(0.0, 0.25, 1.0, 0.295, trim)
	# (No collar stripe here: the collar is its own ring; on the shoulder cap a stripe turned into
	# a spiky star round the neck.)
	rect.call(0.0, 0.745, 1.0, 1.0, base.darkened(0.25))   # hem (the jersey ends at v 0.775)
	rect.call(0.746, 0.0, 0.754, 0.52, Color(0.12, 0.12, 0.13))
	rect.call(0.742, 0.04, 0.758, 0.07, Color(0.75, 0.75, 0.78))
	rect.call(0.12, 0.56, 0.38, 0.74, base.darkened(0.12))
	for pu in [0.12, 0.207, 0.293, 0.378]:
		rect.call(pu, 0.56, pu + 0.004, 0.74, base.darkened(0.4))
	rect.call(0.12, 0.56, 0.382, 0.566, base.darkened(0.4))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## Place a limb between joints a and b. `lat` is the sideways direction, so oval sections keep
## their width and depth the right way round; w scales the cross-section (breathing).
static func _orient(n: Node3D, a: Vector3, b: Vector3, lat: Vector3, w := 1.0) -> void:
	var d := b - a
	var l := d.length()
	if l < 1e-4:
		return
	var y := d / l
	var x := lat - y * y.dot(lat)
	if x.length() < 1e-3:
		x = y.cross(Vector3.FORWARD)
	x = x.normalized()
	var z := x.cross(y)
	n.transform = Transform3D(Basis(x * w, y * l, z * w), (a + b) * 0.5)

# --------------------------------------------------------------------------- IK helpers
## Two-bone IK: middle joint for root a, end c, segment lengths l1/l2, bending towards `pole`.
static func _ik(a: Vector3, c: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d := c - a
	var dist := clampf(d.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.001)
	var dir := d.normalized()
	var x := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var hgt := sqrt(maxf(l1 * l1 - x * x, 0.0))
	var bend := (pole - dir * dir.dot(pole)).normalized()
	return a + dir * x + bend * hgt

## Waiting to start: standing astride the top tube just ahead of the saddle nose, hips over the
## bottom bracket, held up by the nearly straight planted left leg (ground ankle ga, bike space), the
## crotch clear of the top tube, never higher than seated.
func _wait_hip(ga: Vector3) -> Vector3:
	var z := minf(hip_seat.z - WAIT_FWD * sc, bb_pos.z + 0.03 * sc)
	var nose_z: float = (_bike_data.get("nose", Vector3(0, 0, hip_seat.z - 0.2 * sc)) as Vector3).z
	z = minf(z, nose_z - 0.04 * sc)
	var l := 0.97 * (thigh + shank)
	var dxz := Vector2(-hip_half - ga.x, z - ga.z).length()
	var y := ga.y + sqrt(maxf(l * l - dxz * dxz, 0.0))
	var top_y: float = (_bike_data.get("standover", Vector3(0, 0.78 * sc, 0)) as Vector3).y
	y = clampf(y, top_y + 0.09 * sc, hip_seat.y - 0.02 * sc)
	return Vector3(hip_seat.x, y, z)

## Shoulder-to-hand distance for a torso angle: x = the further side, y = the nearer.
func _reach(hip: Vector3, alpha: float, body_roll: float, hands: Dictionary) -> Vector2:
	var sm := hip + _rot_z(Vector3(0, sin(alpha), -cos(alpha)) * (torso + _sh_off.x)
		+ Vector3(0, -cos(alpha), -sin(alpha)) * _sh_off.y, body_roll)
	var far := 0.0
	var near := 99.0
	for s in [1.0, -1.0]:
		var dd := (sm + _rot_z(Vector3(s * shoulder_half, 0, 0), body_roll)).distance_to(hands[s])
		far = maxf(far, dd)
		near = minf(near, dd)
	return Vector2(far, near)

## Foot on the pedal for one side (s = +1 right / -1 left) at crank angle phi (0 = top).
func _foot(s: float, phi: float, stand: float) -> Dictionary:
	var pedal := bb_pos + Vector3(s * pedal_x, cos(phi) * crank_len, -sin(phi) * crank_len)
	# Ankling: toes-down angle relative to level, ~1 deg near 90 deg crank, ~25 deg near 285 deg.
	var alpha := deg_to_rad(13.0 + 12.0 * cos(phi - deg_to_rad(285.0)) + 7.0 * stand)
	var fwd := Vector3(0, -sin(alpha), -cos(alpha))
	var up := Vector3(0, cos(alpha), -sin(alpha))
	var ball := pedal + Vector3(s * ball_out, sole_h, 0)
	var ankle := ball - fwd * ball_back + up * ankle_h
	return {"pedal": pedal, "alpha": alpha, "ankle": ankle, "heel": ankle - fwd * heel_back - up * ankle_h * 0.85,
		"toe": ball + fwd * toe_fwd, "up": up}

static func _rot_z(v: Vector3, a: float) -> Vector3:
	return Vector3(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a), v.z)

func _toward_angle(cur: float, target: float, rate: float) -> float:
	var d := wrapf(target - cur, -PI, PI)
	return fposmod(cur + d * minf(1.0, rate), TAU)

## World transform of the rocking/leaning bike frame (used by main.gd bike lamps so front/rear lights rock with the frame).
func frame_world_transform() -> Transform3D:
	if garage_pair != null:
		return garage_pair.frame_world_transform(bike)
	var lean_node = _sb.get("lean")
	if lean_node is Node3D and is_instance_valid(lean_node):
		return (lean_node as Node3D).global_transform
	if bike != null and is_instance_valid(bike):
		return bike.global_transform
	return global_transform


# --------------------------------------------------------------------------- animation
## st: cadence (rpm), coasting (bool), speed (m/s), curvature (1/m, + right), effort (power/FTP),
## stand/tuck/drops/climb (0..1 targets from the ride model).
func animate(st: Dictionary, dt: float) -> void:
	var cad: float = st.get("cadence", 0.0)
	var v: float = st.get("speed", 0.0)
	var coasting: bool = st.get("coasting", false)
	var kappa: float = st.get("curvature", 0.0)
	var effort: float = st.get("effort", 0.5)
	var kp := 1.0 - exp(-3.0 * dt)
	for key in _pos:
		_pos[key] = lerpf(_pos[key], float(st.get(key, 0.0)), kp)
	if _arg_stand >= 0.0 and not ghost:
		_pos["stand"] = _arg_stand
	var stand: float = _pos["stand"]
	var tuck: float = _pos["tuck"]
	var drops: float = _pos["drops"]
	# (a rider with clips climbs seated on the hoods, as his seated clip has him, not on the bar tops)
	var climb: float = 0.0 if _clip_ok else float(_pos["climb"])
	var stopped := v < 0.35 and (coasting or cad < 5.0)
	# Put a foot down over STOP_TIME; push off (sit down, left foot up to its pedal) in PUSH_TIME.
	_stop_t = move_toward(_stop_t, 1.0 if stopped else 0.0, dt / (STOP_TIME if stopped else PUSH_TIME))
	if _arg_stop >= 0.0 and not ghost:
		_stop_t = _arg_stop
		stopped = true
		coasting = true
	_stop = _stop_t * _stop_t * (3.0 - 2.0 * _stop_t)

	if garage_pair != null:
		var target_roll := clampf(atan(v * v * kappa / GRAV) * LEAN_SHOW, -LEAN_MAX, LEAN_MAX)
		_lean = move_toward(_lean, lerpf(_lean, target_roll, 1.0 - exp(-4.0 * dt)), LEAN_RATE * dt)
		bike.rotation.z = -_lean
		garage_pair.step(cad, v, coasting, stand, dt)
		_cd = TAU * garage_pair.phase
		_spin = garage_pair.roll
		return
	# Cranks: pedalling, or freewheeling to level pedals (right foot ready at 60 deg when stopped).
	if not coasting and cad > 3.0 and _stop < 0.5:
		_crank = fposmod(_crank + cad / 60.0 * TAU * dt, TAU)
	else:
		var tgt := deg_to_rad(60.0)
		if not stopped:
			tgt = PI * 0.5 if absf(wrapf(PI * 0.5 - _crank, -PI, PI)) < PI * 0.5 else PI * 1.5
		_crank = _toward_angle(_crank, tgt, dt * 3.0)
	_spin = fposmod(_spin + v / (float(_bike_data.get("wheel_r", WHEEL_R)) * (bike.scale.y if bike != null else 1.0)) * dt, TAU)
	rear_wheel.rotation.x = -_spin
	front_wheel.rotation.x = -_spin
	# The drawn crank (HD-2D sprite: crank_steps frames a turn; stopped, the cranks are still anyway and
	# keep their exact angle, so the waiting foot stays at 2 o'clock).
	_cd = _crank
	if crank_steps > 0 and _stop < 0.5:
		_cd = fposmod(snappedf(_crank, TAU / crank_steps), TAU)
	if _arg_sweep > 0.0 and not ghost:
		_sweep_t += dt
		_cd = fposmod(deg_to_rad(135.0) + TAU / float(maxi(crank_steps, 8)) * floorf(_sweep_t / _arg_sweep), TAU)
		_crank = _cd
	crankset.rotation.x = -_cd
	if _arg_hide != "" and not ghost and bike != null and _skel != null:
		# (only ever hides: some of the bike's children are spare parts that are hidden anyway)
		for c in bike.get_children():
			if c is Node3D and (c == _skel) == (_arg_hide == "rider"):
				(c as Node3D).visible = false
	var sin_r := sin(_cd)

	# Lean into bends, plus sway: ~7 deg away from the downstroke pedal when standing, ~1 deg seated.
	# Eased, and never rolling faster than LEAN_RATE: through a quick left-right the lean used to
	# flip at up to 80 deg/s.
	# LEAN_SHOW (owner, 3 Dec 2026: "a slight lean left and right animation for corners"): the true lean on an
	# ordinary bend is only 2-5 deg, too little to see from the chase camera, so it is drawn larger (capped).
	var lean_to := clampf(atan(v * v * kappa / GRAV) * LEAN_SHOW, -LEAN_MAX, LEAN_MAX)
	_lean = move_toward(_lean, lerpf(_lean, lean_to, 1.0 - exp(-4.0 * dt)), LEAN_RATE * dt)
	var pedalling := 0.0 if coasting else clampf(cad / 80.0, 0.0, 1.2)
	# Toned down (owner, 14 Nov 2026: "less rocking, especially out of the saddle"): was 7 / 0.9 deg.
	var sway := -deg_to_rad(STAND_SWAY_DEG) * stand * sin_r * pedalling
	sway -= deg_to_rad(SEAT_SWAY_DEG) * (1.0 - stand) * sin_r * pedalling * clampf(effort, 0.3, 1.5)
	# Steering: geometric angle for the bend, plus a little counter-steer with the standing rock.
	var steer := atan(0.995 * kappa) * (1.0 - _stop) + deg_to_rad(0.6) * stand * sin_r * pedalling
	if _custom_bike and _sb.is_empty():
		steer = 0.0   # a model bike's bars are part of its (fixed) frame; a scene bike's turn
	# A rider with clips: how much of this frame is the clip. The solved pose takes over as he stops
	# (foot down), goes to the drops or tucks, and while the bars are turned (a clip holds the hands
	# where the hoods are with the bars straight).
	_clip_w = 0.0
	if _clip_ok and not debug_force_ik:
		var low := clampf(drops + tuck, 0.0, 1.0) * (1.0 - stand)
		_clip_w = 1.0 - maxf(maxf(smoothstep(0.0, 0.25, _stop), smoothstep(0.0, 0.35, low)),
			smoothstep(deg_to_rad(1.0), deg_to_rad(3.5), absf(steer)))
	# (the standing clip rocks the bike itself, through the scene bike's Lean pivot)
	var roll := _lean + sway * (1.0 - _clip_w) - WAIT_LEAN * _stop
	bike.rotation.z = -roll
	steer_node.basis = Basis(steer_axis, -steer)

	# Feet on the pedals (the left foot goes to the ground when stopped).
	var feet := {1.0: _foot(1.0, _cd, stand), -1.0: _foot(-1.0, fposmod(_cd + PI, TAU), stand)}
	# Waiting: the bike leans WAIT_LEAN towards the left foot, planted beside the bottom bracket.
	var th := WAIT_LEAN
	var ground_y := (ankle_h + 0.30 * sc * sin(th)) / cos(th)
	var ga := Vector3(-0.30 * sc, ground_y, bb_pos.z + 0.02)
	if _stop > 0.01:
		var lf: Dictionary = feet[-1.0]
		var fl := Vector3(0, 0, -1)
		var gf := {"pedal": lf["pedal"], "alpha": 0.0, "ankle": ga, "heel": ga + Vector3(0, -ankle_h * 0.85, heel_back),
			"toe": ga + Vector3(0, -ankle_h, 0) + fl * (ball_back + toe_fwd), "up": Vector3.UP}
		# The foot travels up and out on an arc between pedal and road, clear of the crank and stays.
		var lift := Vector3(-0.05 * sc, 0.09 * sc, 0) * sin(PI * _stop)
		for key in ["ankle", "heel", "toe", "up"]:
			lf[key] = (lf[key] as Vector3).lerp(gf[key], _stop) + (lift if key != "up" else Vector3.ZERO)
		feet[-1.0] = lf

	# Hips: on the saddle; standing moves them forward and up, limited by leg reach (that gives the
	# measured ~6 cm bob as each foot passes the bottom); stopped slides forward onto the top tube.
	var hip := hip_seat
	if stand > 0.01:
		var hs := hip_seat + Vector3(STAND_HIP_SHIFT * sin_r * pedalling, 0.0, -0.2 * sc)
		var reach_y := 99.0
		for s in [1.0, -1.0]:
			var ank: Vector3 = (feet[s] as Dictionary)["ankle"]
			var dxz := Vector2(hs.x + s * hip_half - ank.x, hs.z - ank.z).length()
			var l := 0.985 * (thigh + shank)
			reach_y = minf(reach_y, ank.y + sqrt(maxf(l * l - dxz * dxz, 0.0)))
		# Aim lower than full stretch: the leg-reach limit (which made a ~6 cm bob each stroke) then
		# only trims the top of the stroke.
		hs.y = minf(hip_seat.y + STAND_RISE * sc, reach_y)
		hip = hip_seat.lerp(hs, stand)
	if _stop > 0.001:
		hip = hip.lerp(_wait_hip(ga), _stop)
	if _hip_y < 0.0:
		_hip_y = hip.y
	_hip_y = lerpf(_hip_y, hip.y, 1.0 - exp(-14.0 * dt))
	hip.y = _hip_y

	# Torso: angle by position, rolled to stay upright against the bike's rock, adjusted so the
	# arms reach the bars without locking out or cramping.
	var body_roll := 0.7 * sway
	# (a model may give its own torso angle on the hoods, kit.json pose "hoods_torso": the animated
	# cyclist's clips have him at 39 degrees; the other positions keep their difference from the hoods)
	var hoods_a := float(_rest.get("pose_hoods_torso", 37.0))
	if _skel != null:
		hoods_a = GIF_BACK_HOODS if gif_pose() else _back_hoods
	var pa := [28.0 - 37.0, 15.0 - 37.0, 49.0 - 37.0, 32.0 - 37.0]    # drops, tuck, climb, stand: from the hoods
	if _skel != null:
		pa = [BACK_DROPS - hoods_a, BACK_TUCK - hoods_a, BACK_CLIMB - hoods_a, BACK_STAND - hoods_a]
	var alpha := deg_to_rad(hoods_a + float(pa[0]) * drops + float(pa[1]) * tuck
		+ float(pa[2]) * climb + float(pa[3]) * stand + (WAIT_TORSO - hoods_a) * _stop)
	var w_drop := clampf(drops + tuck, 0.0, 1.0)
	var w_top := clampf(climb, 0.0, 1.0 - w_drop)
	var hands := {}
	for s in [1.0, -1.0]:
		var g: Vector3 = _grip("hoods", s) * (1.0 - w_drop - w_top) + _grip("drops", s) * w_drop + _grip("tops", s) * w_top
		hands[s] = head_bot + steer_node.basis * g
	var arm := upper_arm + forearm
	# The arms' end points for the reach: the palm, or towards the wrist as the hands are on the hoods
	# for a model whose hand lies along the hood there.
	var w_hoods := clampf(1.0 - w_drop - w_top, 0.0, 1.0)
	var ends := {}
	for s in [1.0, -1.0]:
		ends[s] = (hands[s] as Vector3) + _hood_wrist(s) * w_hoods
	if not _hood_grip.is_empty():
		arm -= _palm_d * w_hoods
	var shoulder_mid := Vector3()
	# Keep the position's torso angle unless the hands are out of reach (lower it just enough for an
	# elbow of ~152 deg: shoulder-hand = REACH_MAX x arm) or cramped (raise it until ~106 deg).
	var reach := _reach(hip, alpha, body_roll, ends)
	var a_lo := alpha
	var a_hi := alpha
	var want := -1.0
	if reach.x > REACH_MAX * arm:
		a_lo = deg_to_rad(6.0)
		want = REACH_MAX * arm
	elif reach.y < REACH_MIN * arm:
		a_hi = deg_to_rad(70.0)
		want = REACH_MIN * arm
	if want > 0.0:
		var use_far := reach.x > REACH_MAX * arm
		for _i in 14:
			var mid := (a_lo + a_hi) * 0.5
			var r := _reach(hip, mid, body_roll, ends)
			if (r.x if use_far else r.y) > want:
				a_hi = mid
			else:
				a_lo = mid
		alpha = (a_lo + a_hi) * 0.5
	shoulder_mid = hip + _rot_z(Vector3(0, sin(alpha), -cos(alpha)) * torso, body_roll)
	# Torso from the hips to just past the shoulder line; the chest swells a little with each breath.
	var lat := _rot_z(Vector3.RIGHT, body_roll)
	var spine := (shoulder_mid - hip).normalized()
	_breath = fposmod(_breath + dt * (14.0 + 18.0 * clampf(effort, 0.0, 1.5)) / 60.0 * TAU, TAU)
	var bs := 1.0 + 0.02 * sin(_breath) * clampf(effort + 0.3, 0.3, 1.5)
	# The trunk's axis starts under the pelvis, which sits more upright than the back (PELVIS_TILT).
	var ap := minf(alpha + PELVIS_TILT, 1.5)
	var pdir := _rot_z(Vector3(0, sin(ap), -cos(ap)), body_roll)
	_orient(parts["torso"], hip - pdir * 0.07 * sc, shoulder_mid + spine * 0.05 * sc, lat, bs)
	_j["hip"] = hip
	_j["chest"] = shoulder_mid
	_j["lat"] = lat
	# Head looks up the road.
	var head := shoulder_mid + _rot_z(Vector3(0, sin(alpha + 0.65), -cos(alpha + 0.65)) * neck, body_roll * 0.5)
	_orient(parts["neck"], shoulder_mid, head, lat)
	var ndir := (head - shoulder_mid).normalized()
	_orient(parts["collar"], shoulder_mid - ndir * 0.01 * sc, shoulder_mid + ndir * 0.035 * sc, lat)
	# The head's tilt (HD-2D; owner, 2 Dec 2026: "Rider always has really weird neck. Can you adjust head angle so
	# the head is at 45 degrees"): its axis leans HEAD_TILT forward from vertical, carrying on the line of the back,
	# instead of sitting upright on a flat back with the neck bent sharply up under it (kit.json pose "head_pitch"
	# 0.36 held it at ~20 deg: a crick at the base of the skull). Never further forward than the back itself, less
	# HEAD_UNDER_BACK (sitting up, standing on the pedals), and at least HEAD_TILT_MIN.
	var back_tilt := PI * 0.5 - alpha
	var ht := GIF_HEAD_TILT if gif_pose() else _head_tilt
	var tilt := clampf(back_tilt - deg_to_rad(HEAD_UNDER_BACK), deg_to_rad(minf(HEAD_TILT_MIN, ht)), deg_to_rad(ht))
	var head_down := tan(tilt)
	var hz := -Vector3(0, -head_down, -1).normalized()
	var hy := (Vector3.UP - hz * hz.dot(Vector3.UP)).normalized()
	(parts["head"] as Node3D).transform = Transform3D(Basis(hy.cross(hz), hy, hz), head)
	_j["head"] = head
	_j["head_basis"] = Basis(hy.cross(hz), hy, hz)
	_j["neck_lean"] = deg_to_rad(GIF_NECK_LEAN if gif_pose() else _neck_lean)
	_j["neck_k"] = GIF_NECK_K if gif_pose() else 1.0
	# Arms: sleeve, bare forearm and gloved hand wrapped round the bar.
	for s in [1.0, -1.0]:
		var sh := shoulder_mid + _rot_z(Vector3(s * shoulder_half, 0, 0), body_roll)
		var hand: Vector3 = hands[s]
		var elbow := _ik(sh, hand, upper_arm, forearm,
			Vector3(s * CustomRider.ARM_POLE.x, CustomRider.ARM_POLE.y, CustomRider.ARM_POLE.z))
		_orient(parts["upper_arm%d" % s], sh, elbow, lat)
		var an_ := "r" if s > 0 else "l"
		_j["sh" + an_] = sh
		_j["el" + an_] = elbow
		_j["hand" + an_] = hand
		# Thumb direction (hand roll): handshake grip on the hoods and drops (thumb up on top, palm
		# in), palm down with the thumb in along the bar on the tops. Used by both bodies.
		var thumb := Vector3(-s * 0.35, 1.0, 0.1).lerp(Vector3(-s, 0.2, -0.25), w_top)
		# A model with its own hoods grip: the hand lies along the hood, rolled as its kit.json says.
		var w_hood := clampf(1.0 - w_drop - w_top, 0.0, 1.0)
		_j["hood_w"] = w_hood
		if not _hood_grip.is_empty():
			var gt: Vector3 = _hood_grip["thumb"]
			var gd: Vector3 = _hood_grip["dir"]
			thumb = thumb.lerp(Vector3(-s * gt.x, gt.y, gt.z), w_hood)
			_j["hdir" + an_] = Vector3(s * gd.x, gd.y, gd.z)
		_j["thumb" + an_] = thumb
		# Forearm to the wrist, then the hand (its palm centre on the grip point).
		var fdir := (hand - elbow).normalized()
		var wrist := hand - fdir * HAND_TO_GRIP * sc
		_orient(parts["forearm%d" % s], elbow, wrist, lat)
		var ty := (thumb - fdir * fdir.dot(thumb)).normalized()
		var tz := -fdir
		(parts["hand%d" % s] as Node3D).transform = Transform3D(Basis(ty.cross(tz), ty, tz), wrist)
		(parts["delt%d" % s] as Node3D).position = sh
		(parts["elbow%d" % s] as Node3D).position = elbow
	# Legs.
	for s in [1.0, -1.0]:
		var ft: Dictionary = feet[s]
		var hp := hip + _rot_z(Vector3(s * hip_half, 0, 0), body_roll * 0.4)
		var ankle: Vector3 = ft["ankle"]
		var knee := _ik(hp, ankle, thigh, shank, Vector3(s * 0.12, 0.2, -1.0))
		_orient(parts["thigh%d" % s], hp, knee, Vector3.RIGHT)
		_orient(parts["shin%d" % s], knee, ankle, Vector3.RIGHT)
		var ln_ := "r" if s > 0 else "l"
		_j["hp" + ln_] = hp
		_j["kn" + ln_] = knee
		_j["an" + ln_] = ankle
		_j["toe" + ln_] = ft["toe"]
		_j["up" + ln_] = ft["up"]
		# Sole frame for a pre-rigged body's shoe: the direction along the sole and the ball of the
		# foot on it (works for a foot on the pedal, on the ground, or between the two).
		var sole_up: Vector3 = ft["up"]
		var sole_fwd := ((ft["toe"] as Vector3) - ankle + sole_up * ankle_h).normalized()
		_j["fwd" + ln_] = sole_fwd
		_j["ball" + ln_] = ankle - sole_up * ankle_h + sole_fwd * ball_back
		# The knee sits a little forward of the joint centre (half way between the thigh's and the
		# shin's fronts), so its front reads as the kneecap.
		var kf := (Vector3.RIGHT.cross((knee - hp).normalized()) + Vector3.RIGHT.cross((ankle - knee).normalized())).normalized()
		(parts["knee%d" % s] as Node3D).position = knee + kf * 0.007 * sc
		var fup: Vector3 = ft["up"]
		_orient(parts["shoe%d" % s], (ft["heel"] as Vector3) + fup * 0.046 * sc, (ft["toe"] as Vector3) + fup * 0.026 * sc, Vector3.RIGHT)
		var pm: MeshInstance3D = pedal_r if s > 0 else pedal_l
		pm.position = ft["pedal"]
		pm.rotation = Vector3(-float(ft["alpha"]), 0, 0)
	if not _sb.is_empty():
		_turn_scene_bike(steer, feet)
	_pose_body()

# --------------------------------------------------------------------------- debug / pose studio
# Test API used by pose_studio.gd (tools/pose_shots.py). Keep these working when the rig changes:
# the pose studio is how the rig is checked.

## Jump straight to a pose with no easing. st as for animate(); crank_deg is the right crank
## (0 = right pedal at the top, 90 = forward); stop = 1 for the stopped / waiting pose.
func debug_pose(st: Dictionary, crank_deg: float, stop := 0.0) -> void:
	if garage_pair != null:
		garage_pair.display = false
		garage_pair.step(80, 8, false, float(st.get("stand", 0)), 0, fposmod(crank_deg + 90.0, 360.0)/360.0)
		return
	for key in _pos:
		_pos[key] = float(st.get(key, 0.0))
	_stop = stop
	_stop_t = stop
	_crank = deg_to_rad(crank_deg)
	_hip_y = -1.0
	var v: float = st.get("speed", 0.0)
	_lean = clampf(atan(v * v * float(st.get("curvature", 0.0)) / GRAV), -0.7, 0.7)
	animate(st, 0.0)

## A bone's pose; `pre` = as solved, before the HD-2D scaling (for bones it grew this frame).
func _bone_xf(bone: String, pre := false) -> Transform3D:
	var i: int = _skel.find_bone(bone) if _skel != null else -1
	if pre and _hd_pre.has(i):
		return _hd_pre[i]
	if _prop_pre.has(i):
		return _prop_pre[i]
	return _skel.get_bone_pose(i) if i >= 0 else Transform3D.IDENTITY

## Named joints and contact points of the current pose, in bike space (the `bike` node's local
## frame, which rolls with lean): pelvis (hip centre), hip_r/l, knee_r/l, ankle_r/l, toe_r/l, chest
## (shoulder centre), neck, shoulder_r/l, elbow_r/l, wrist_r/l, palm_r/l, head; contacts: bb, saddle
## (top of the saddle), pedal_r/l (pedal axle centres), grip_r/l (where the palms should be).
func debug_joints() -> Dictionary:
	var out := {}
	if _j.is_empty():
		return out
	if _skel != null:
		var map := {"pelvis": ["pelvis", "hip_c"], "chest": ["chest", "sh_c"], "neck": ["chest", "neck"], "head": ["head", "head"]}
		for sd in ["r", "l"]:
			map["hip_" + sd] = ["pelvis", "hp_" + sd]
			map["knee_" + sd] = ["thigh_" + sd, "kn_" + sd]
			map["ankle_" + sd] = ["shin_" + sd, "an_" + sd]
			map["toe_" + sd] = ["foot_" + sd, "toe_" + sd]
			map["shoulder_" + sd] = ["clav_" + sd, "sh_" + sd]
			map["elbow_" + sd] = ["uarm_" + sd, "el_" + sd]
			map["wrist_" + sd] = ["farm_" + sd, "wr_" + sd]
		for k in map:
			var m: Array = map[k]
			out[k] = _bone_xf(str(m[0])) * (_rest[m[1]] as Vector3)
		var hh: float = float(_rest.get("palm_d", 0.045 * float(_rest["H"])))
		for sd in ["r", "l"]:
			var wr: Vector3 = _rest["wr_" + sd]
			var along := Vector3(1.0 if sd == "r" else -1.0, 0, 0)
			if _rest.has("md1_" + sd):
				along = ((_rest["md1_" + sd] as Vector3) - wr).normalized()
			out["palm_" + sd] = _bone_xf("hand_" + sd) * (wr + along * hh)
	else:
		out["pelvis"] = _j["hip"]
		out["chest"] = _j["chest"]
		out["neck"] = _j["chest"]
		out["head"] = _j["head"]
		for sd in ["r", "l"]:
			out["hip_" + sd] = _j["hp" + sd]
			out["knee_" + sd] = _j["kn" + sd]
			out["ankle_" + sd] = _j["an" + sd]
			out["toe_" + sd] = _j["toe" + sd]
			out["shoulder_" + sd] = _j["sh" + sd]
			out["elbow_" + sd] = _j["el" + sd]
			out["wrist_" + sd] = _j["hand" + sd]
			out["palm_" + sd] = _j["hand" + sd]
	out["bb"] = bb_pos
	out["saddle"] = saddle + Vector3(0, 0.04, -0.02)
	out["pedal_r"] = _foot(1.0, _cd, 0.0)["pedal"]
	out["pedal_l"] = _foot(-1.0, fposmod(_cd + PI, TAU), 0.0)["pedal"]
	out["grip_r"] = _j["handr"]
	out["grip_l"] = _j["handl"]
	if _skel != null and _rest.has("ball_r"):
		# the ball of each foot as the (grown) shoe has it, and where the cleat should be (HD-2D check)
		for sd in ["r", "l"]:
			out["ball_" + sd] = _bone_xf("foot_" + sd) * (_rest["ball_" + sd] as Vector3)
			out["ballt_" + sd] = _j.get("ball" + sd, out["ball_" + sd])
	return out

## Rig consistency (custom rig): how far apart (m) two neighbouring bones put the joint they share.
## Anything over a few millimetres is a dislocated joint.
func debug_gaps() -> Dictionary:
	var out := {}
	if _skel == null:
		return out
	var pairs := [["spine", "pelvis", "spine"], ["chest", "spine", "chest_p"], ["head", "chest", "neck"]]
	if _rest.has("rig"):
		pairs = [["spine", "pelvis", "spine"], ["spine1", "spine", "spine1"], ["chest", "spine1", "chest_p"],
			["neck", "chest", "neck"], ["head", "neck", "head_p"]]
	for sd in ["r", "l"]:
		pairs.append(["clav_" + sd, "chest", "cl_" + sd])
		pairs.append(["uarm_" + sd, "clav_" + sd, "sh_" + sd])
		pairs.append(["farm_" + sd, "uarm_" + sd, "el_" + sd])
		pairs.append(["hand_" + sd, "farm_" + sd, "wr_" + sd])
		pairs.append(["thigh_" + sd, "pelvis", "hp_" + sd])
		pairs.append(["shin_" + sd, "thigh_" + sd, "kn_" + sd])
		pairs.append(["foot_" + sd, "shin_" + sd, "an_" + sd])
	# (the bones as solved: the HD-2D growth of head, hands and feet moves their joints on purpose, see
	# debug_hd for by how much)
	for p in pairs:
		var q: Vector3 = _rest[p[2]]
		out["%s>%s" % [p[1], p[0]]] = (_bone_xf(str(p[0]), true) * q).distance_to(_bone_xf(str(p[1]), true) * q)
	return out

## Extra facts for the pose studio's metrics file: what the bike loader measured, rig constants.
func debug_info() -> Dictionary:
	var out := {"custom_bike": _custom_bike, "custom_body": _skel != null, "bb": bb_pos, "hip_seat": hip_seat,
		"saddle_top": saddle + Vector3(0, 0.04, -0.02), "sc": sc, "thigh": thigh, "shank": shank}
	out["sh_off"] = Vector3(_sh_off.x, _sh_off.y, shoulder_half)
	out["head_top"] = head_top
	for k in ["hub_f", "hub_r", "bb", "saddle", "bars", "bar_half", "fit", "scale", "post_exposed", "bar_dz", "rise"]:
		if _bike_data.has(k):
			out["bike_" + k] = _bike_data[k]
	if _skel != null:
		for k in _rest:
			out["rest_" + str(k)] = _rest[k]
	return out

## The posed body as numbers, for tools/kit_clip_check.py (pose studio --pose-dump): per surface of the
## body mesh the vertices in the rest pose and as posed (the `bike` node's frame), the posed normals and
## the triangle indices. File: u32 header length, the header as JSON ({height, surfaces: [{name, verts,
## indices}]}), then per surface rest (float32 x 3), posed, normals, indices (int32), little-endian.
func debug_skin_dump(path: String) -> bool:
	if _skel == null:
		return false
	var mi: MeshInstance3D = null
	for c in _skel.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).skin != null:
			mi = c
			break
	if mi == null or not (mi.mesh is ArrayMesh):
		return false
	var mesh := mi.mesh as ArrayMesh
	var poses: Array[Transform3D] = []
	for i in _skel.get_bone_count():
		poses.append(_skel.get_bone_pose(i))
	var surfaces: Array = []
	var blobs: Array[PackedByteArray] = []
	# HD-2D fork (F2): the sprite codes too, one byte per vertex (id x 8 + detail, from the baked COLOR; 255 = not
	# baked), in a sidecar <path>.codes, surfaces in order, so a skin dump can be judged per art pixel offline
	var codes := PackedByteArray()
	for s in mesh.get_surface_count():
		var arr: Array = mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cs := PackedByteArray()
		cs.resize(v.size())
		cs.fill(255)
		if arr[Mesh.ARRAY_COLOR] != null:
			var col: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			for q in mini(col.size(), v.size()):
				if absf(col[q].b - 0.5) < 0.1:
					cs[q] = clampi(int(col[q].r * 16.0), 0, 15) * 8 + clampi(int(col[q].g * 8.0), 0, 7)
		codes.append_array(cs)
		var n := PackedVector3Array()
		if arr[Mesh.ARRAY_NORMAL] != null:
			n = arr[Mesh.ARRAY_NORMAL]
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] != null:
			idx = arr[Mesh.ARRAY_INDEX]
		else:
			idx.resize(v.size())
			for q in v.size():
				idx[q] = q
		var bones: Variant = arr[Mesh.ARRAY_BONES]
		var wts: Variant = arr[Mesh.ARRAY_WEIGHTS]
		var posed := PackedVector3Array()
		posed.resize(v.size())
		var pn := PackedVector3Array()
		pn.resize(v.size())
		var per: int = 0
		if bones != null and v.size() > 0:
			per = int(bones.size() / v.size())
		for q in v.size():
			var acc := Vector3.ZERO
			var accn := Vector3.ZERO
			var wsum := 0.0
			for k in per:
				var w: float = float(wts[q * per + k])
				if w <= 0.0:
					continue
				var bi: int = int(bones[q * per + k])
				if bi < 0 or bi >= poses.size():
					continue
				var xf: Transform3D = poses[bi]
				acc += (xf * v[q]) * w
				if q < n.size():
					accn += (xf.basis * n[q]) * w
				wsum += w
			posed[q] = acc / wsum if wsum > 0.0 else v[q]
			pn[q] = accn.normalized() if accn.length() > 0.0 else Vector3.UP
		surfaces.append({"name": mesh.surface_get_name(s), "verts": v.size(), "indices": idx.size()})
		blobs.append(v.to_byte_array())
		blobs.append(posed.to_byte_array())
		blobs.append(pn.to_byte_array())
		blobs.append(idx.to_byte_array())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	# the leg joints, in the rest pose and as posed (hip and knee: the thighs' axes)
	var joints := {}
	for sd in ["r", "l"]:
		for jn in [["hp_" + sd, "thigh_" + sd], ["kn_" + sd, "thigh_" + sd]]:
			if _rest.has(jn[0]):
				var rp: Vector3 = _rest[jn[0]]
				var pp: Vector3 = _bone_xf(str(jn[1])) * rp
				joints[jn[0]] = [rp.x, rp.y, rp.z, pp.x, pp.y, pp.z]
	# (F2) the head joint and the HD head pivot / chin, rest and posed by the head bone
	for jn in ["head_p", "neck"]:
		if _rest.has(jn):
			var rp: Vector3 = _rest[jn]
			var pp: Vector3 = _bone_xf("head") * rp
			joints[jn] = [rp.x, rp.y, rp.z, pp.x, pp.y, pp.z]
	if not _hd.is_empty():
		for jn in ["chin", "pivot"]:
			var rp: Vector3 = _hd["chin"] if jn == "chin" else ((_hd["groups"] as Array)[0] as Dictionary)["pivot"]
			var pp: Vector3 = _bone_xf("head") * rp
			joints["hd_" + jn] = [rp.x, rp.y, rp.z, pp.x, pp.y, pp.z]
	var bones := {}
	for bn in ["thigh_r", "thigh_l", "pelvis", "head", "neck"]:
		var bx := _bone_xf(bn)
		bones[bn] = [bx.basis.x.x, bx.basis.x.y, bx.basis.x.z, bx.basis.y.x, bx.basis.y.y, bx.basis.y.z,
			bx.basis.z.x, bx.basis.z.y, bx.basis.z.z, bx.origin.x, bx.origin.y, bx.origin.z]
	var head := JSON.stringify({"height": float(_rest.get("H", 0.0)), "surfaces": surfaces, "joints": joints,
		"bones": bones}).to_utf8_buffer()
	f.store_32(head.size())
	f.store_buffer(head)
	for b in blobs:
		f.store_buffer(b)
	f.close()
	var fc := FileAccess.open(path + ".codes", FileAccess.WRITE)
	if fc != null:
		fc.store_buffer(codes)
		fc.close()
	return true

## The bike alone (the rider's body hidden), level, cranks at crank_deg: for checking a bike model
## and its fit card without legs in the way.
func debug_bike_only(crank_deg := 90.0) -> void:
	debug_pose({"coasting": true, "cadence": 0.0, "speed": 0.0}, crank_deg, 0.0)
	if _skel != null:
		_skel.visible = false
	for p in parts.values():
		(p as Node3D).visible = false

## Bind pose (the model's own T-pose) for inspecting the rig; `show_bike` false hides the bike.
## Returns false when there is no custom body (the classic rider has no bind pose).
func debug_rest_pose(show_bike := false) -> bool:
	if _skel == null:
		return false
	_skel.visible = true
	for i in _skel.get_bone_count():
		_skel.set_bone_pose_position(i, Vector3.ZERO)
		_skel.set_bone_pose_rotation(i, Quaternion.IDENTITY)
		_skel.set_bone_pose_scale(i, Vector3.ONE)
	_hd_on = false
	bike.rotation = Vector3.ZERO
	if not show_bike:
		for c in bike.get_children():
			if c != _skel and c is Node3D:
				(c as Node3D).visible = false
	return true