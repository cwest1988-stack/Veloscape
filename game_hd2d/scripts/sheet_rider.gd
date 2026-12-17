extends Node3D
## PixelLab sprite-sheet rider (owner, 3 Dec 2026: "start with rear chase cam and see how it looks").
## A test (--sheet-rider): the rider is shown as pixel-art frames drawn by PixelLab (assets/sprites/pixellab_rider).
## The frames are the previous sprite's own pictures (--sprite-dump: the 3D rider rendered by the sprite camera,
## 8 crank steps, f00 = crank 135 deg) cropped to 128 px and redrawn in the PixelLab rider's style
## (edit-images-v2, edit_with_reference), so they have the game camera's perspective and an even pedal turn:
##   chase_00..07  from the chase camera, straight behind and 2.0 m up (3 Dec 2026; dump 258 px over 2.6 m;
##                  crop (21,28)-(237,244) shrunk to 128)
##   sidecam_00..07 from the side camera held square on (camera_rig lock_side), the rider's right side
##                  (dump 159 px over 2.6 m; crop (21,20)-(149,148))
## Each set is shown on a camera-facing quad exactly where the old sprite's picture sat (centred 0.92 m up).
## The frame follows the 3D rider's crank angle, so the legs turn at the real cadence and stop when it stops.
## The 3D rider and the usual sprite stay underneath (road shadow, figure_rect); the usual sprite's quad is hidden.
## The side set is mirrored when the camera is on the rider's left.

const FRAMES := 8
const SIDE_DOT := 0.55         # |camera dir . rider's right| above which the side frames are used
const CRANK0 := 135.0          # deg: the crank angle frame 0 shows, 45 deg a frame
# set: metres the 128 px frame covers, crop centre from the picture centre (camera right, up; metres)
const SETS := {
	"chase": {"file": "chase", "n": 16, "m": 216.0 / 100.22, "dx": 0.0, "dy": -7.0 / 100.22},
	# garage: the Garage preview's camera (5 m out on the rider's right, 8 deg down; dump 291 px, crop (49,46)-(265,262))
	"garage": {"file": "garage", "n": 16, "m": 216.0 / 111.6, "dx": 11.5 / 111.6, "dy": -8.5 / 111.6},
	"side": {"file": "sidecam", "n": 8, "m": 128.0 / 60.84, "dx": 5.5 / 60.84, "dy": -4.5 / 60.84},
}

var target: Rider
var cam: Camera3D
var hide_quad: Node = null     # the usual sprite (its quad is hidden every frame)
var quad: MeshInstance3D
var mat: StandardMaterial3D
var tex := {}
# Extra chase-view pictures (owner, 3 Dec 2026: "a model for a rider out the sadle, and some models so it can
# tranisition to stopping riding and puting foot on floor"), same camera, crop and size as the chase set:
#   stand_00..07  out of the saddle, the same 8 crank steps (rider.gd --pose-stand=1)
#   stop_00..05   the left foot going down: rider._stop at STOP_AT (--pose-stop=)
# Optional: without the files the seated frames are used.
const EXTRA := {"stand": 8, "stop": 6}
const ROCK_SHOW := 2.2          # how much larger than life the bike's rock under a standing rider is drawn
const STOP_AT := [0.2, 0.35, 0.5, 0.7, 0.85, 1.0]
# Rider and bike as two layers (owner, 3 Dec 2026: "extract the character separate to change bikes under ... more
# detailed bikes. Happy for it to be less pixelly"), seated chase frames only so far:
#   riderlayer_00..15            the chase frames with the bike cut away (mask = the rider drawn alone, --pose-hide=bike)
#   bikes/<bike_model>/chase_00..15  that bike drawn alone (--pose-hide=rider), the sprite's raw render at twice the
#                                detail (432 px for the same 2.16 m), not redrawn by PixelLab
# Both there for Settings.bike_model: the bike is drawn on its own quad just behind the rider's. Otherwise the
# combined frames show, as do the standing and foot-down pictures (those still have their bike drawn in).
var layer_tex := {}             # set -> the rider-alone frames ([] = none: the combined frames show)
var bike_tex := {}              # set -> Settings.bike_model's frames
const LAYERS := {"chase": "riderlayer", "garage": "garagelayer"}     # set -> the rider layer's file stem
var garage_mode := false        # garage.gd: only the "garage" set, and only while the preview is side-on
var bike_quad: MeshInstance3D
var bike_mat: StandardMaterial3D
var crank_offset := 0.0        # --sheet-crank=deg: shifts which frame a crank angle shows

func setup(rider: Rider, main_cam: Camera3D, sprite: Node, args: Dictionary) -> bool:
	target = rider
	cam = main_cam
	hide_quad = sprite
	crank_offset = deg_to_rad(float(args.get("sheet-crank", "0")))
	var dir := Settings.assets_dir().path_join("sprites/pixellab_rider")
	for kind in SETS:
		tex[kind] = []
		for k in int(SETS[kind]["n"]):
			var img := Image.load_from_file(dir.path_join("%s_%02d.png" % [SETS[kind]["file"], k]))
			if img == null or img.is_empty():
				push_warning("Sheet rider: missing %s frame %d in %s" % [kind, k, dir])
				return false
			(tex[kind] as Array).append(ImageTexture.create_from_image(img))
	for kind in EXTRA:
		var list := []
		for k in int(EXTRA[kind]):
			var img := Image.load_from_file(dir.path_join("%s_%02d.png" % [kind, k]))
			if img == null or img.is_empty():
				list = []
				break
			list.append(ImageTexture.create_from_image(img))
		tex[kind] = list
	_load_layers()
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	quad = MeshInstance3D.new()
	quad.mesh = qm
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mat = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.5
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material_override = mat
	add_child(quad)
	bike_quad = MeshInstance3D.new()
	bike_quad.mesh = qm
	bike_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bike_mat = StandardMaterial3D.new()
	bike_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bike_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	bike_mat.alpha_scissor_threshold = 0.5
	bike_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	bike_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	bike_quad.material_override = bike_mat
	bike_quad.visible = false
	add_child(bike_quad)
	if "lock_side" in cam:
		cam.lock_side = true          # the side frames are one fixed angle
	process_priority = 100                     # after the usual sprite, so its quad stays hidden
	print("Sheet rider: PixelLab frames from %s%s" % [dir, (", bike layer '%s'" % Settings.bike_model) if not (bike_tex.get("garage" if garage_mode else "chase", []) as Array).is_empty() else ", no separate bike layer for '%s'" % Settings.bike_model])
	return true

## The rider-alone and bike-alone frames of each layered set, for the bike chosen now (the Garage calls this again
## when the bike changes).
func _load_layers() -> void:
	var dir := Settings.assets_dir().path_join("sprites/pixellab_rider")
	var bdir := dir.path_join("bikes").path_join(Settings.bike_model)
	for kind in LAYERS:
		var ll := []
		var bl := []
		for k in int(SETS[kind]["n"]):
			var bp := bdir.path_join("%s_%02d.png" % [SETS[kind]["file"], k])
			var li := Image.load_from_file(dir.path_join("%s_%02d.png" % [LAYERS[kind], k]))
			var bi: Image = Image.load_from_file(bp) if FileAccess.file_exists(bp) else null
			if li == null or li.is_empty() or bi == null or bi.is_empty():
				ll = []
				bl = []
				break
			bi.generate_mipmaps()
			ll.append(ImageTexture.create_from_image(li))
			bl.append(ImageTexture.create_from_image(bi))
		layer_tex[kind] = ll
		bike_tex[kind] = bl

func _process(_dt: float) -> void:
	if target == null or not is_instance_valid(target) or cam == null or quad == null:
		return
	var usual: Node3D = null             # the usual sprite's picture
	if hide_quad != null and is_instance_valid(hide_quad) and "quad" in hide_quad and hide_quad.quad != null:
		usual = hide_quad.quad
		usual.visible = false
	var on := target.visible and target.is_inside_tree()
	quad.visible = on
	if not on:
		bike_quad.visible = false
		return
	var pos := target.global_position
	var fwd := -target.global_transform.basis.z
	fwd.y = 0.0
	var to_cam := cam.global_position - pos
	to_cam.y = 0.0
	if to_cam.length_squared() < 1e-6 or fwd.length_squared() < 1e-6:
		return
	fwd = fwd.normalized()
	to_cam = to_cam.normalized()
	var side_dot := to_cam.dot(fwd.cross(Vector3.UP))
	var kind := "side" if absf(side_dot) > SIDE_DOT else "chase"
	if garage_mode:
		kind = "garage"
		if side_dot < 0.992:               # turned (dragged) more than ~7 deg off side-on: the usual sprite shows
			quad.visible = false
			bike_quad.visible = false
			if usual != null:
				usual.visible = true
			return
	var st: Dictionary = SETS[kind]
	# facing the camera fully, where the 3D-rendered sprite's picture sat
	var b := cam.global_transform.basis.orthonormalized()
	var k := target.scale.y
	var flip := kind == "side" and side_dot < 0.0      # the side frames show the rider's right side
	var dx := float(st["dx"]) * (-1.0 if flip else 1.0)
	var c := pos + target.global_transform.basis.y.normalized() * 0.92 * k + (b.x * dx + b.y * float(st["dy"])) * k
	var m := float(st["m"]) * k
	if kind == "chase":
		# lean into bends: the picture turns about the tyres' contact point, as the 3D rider's bike does
		var foot := pos
		var lean := float(target.get("_lean")) * signf(b.z.dot(-fwd) + 1e-6) * -1.0
		# Out of the saddle the 3D bike rocks under the rider (owner, 3 Dec 2026: "the out the saddle animation
		# doesn't look good enough"; the redrawn frames came back nearly upright): the picture takes the 3D bike's
		# real tilt as the camera sees it (lean + rock), times ROCK_SHOW. Not while a foot-down picture shows:
		# those have the waiting lean drawn in.
		var tilt_node: Node3D = target.get("bike")
		var sb = target.get("_sb")
		if sb is Dictionary and sb.get("lean") is Node3D:
			tilt_node = sb["lean"]
		if tilt_node != null and is_instance_valid(tilt_node) and float(target.get("_stop")) <= 0.1:
			var up := tilt_node.global_transform.basis.y.normalized()
			var seen := atan2(up.dot(b.x), up.dot(b.y))      # + = the top tips to the right of the picture
			var base := float(target.get("_lean")) * signf(b.z.dot(-fwd) + 1e-6)
			lean = -(base + (seen - base) * ROCK_SHOW)
		b = b.rotated(b.z.normalized(), lean)
		c = foot + (c - foot).rotated(b.z.normalized(), lean)
	quad.global_transform = Transform3D(b.scaled(Vector3(m, m, m)), c)
	var a := fposmod(float(target.get("_crank")) - deg_to_rad(CRANK0) - crank_offset, TAU)
	# (frame 0 of every set = crank 135 deg; chase has 16 steps a turn since 3 Dec 2026: "More frames in the sitting
	# pedal loop", taken with rider.gd --pose-sweep so no step is skipped)
	var nf := int(st["n"])
	var frame := int(floor(a / TAU * nf + 0.5)) % nf
	var pic: Texture2D = tex[kind][frame]
	if kind == "chase":
		var stop := float(target.get("_stop"))
		var pos_d = target.get("_pos")
		var stand := smoothstep(0.15, 0.85, float(pos_d["stand"])) if pos_d is Dictionary else 0.0
		if stop > 0.1 and not (tex["stop"] as Array).is_empty():
			var best := 0                      # the picture drawn nearest this point of the move
			for i in STOP_AT.size():
				if absf(float(STOP_AT[i]) - stop) < absf(float(STOP_AT[best]) - stop):
					best = i
			pic = tex["stop"][best]
		elif stand > 0.5 and not (tex["stand"] as Array).is_empty():
			pic = tex["stand"][int(floor(a / TAU * 8.0 + 0.5)) % 8]
	var layered := false
	if LAYERS.has(kind) and pic == tex[kind][frame] and not (layer_tex[kind] as Array).is_empty():
		layered = true
		pic = layer_tex[kind][frame]
		bike_mat.albedo_texture = bike_tex[kind][frame]
		var qt := quad.global_transform
		qt.origin -= b.z.normalized() * 0.04      # just behind the rider's picture
		bike_quad.global_transform = qt
	bike_quad.visible = layered
	mat.albedo_texture = pic
	mat.uv1_scale = Vector3(-1.0 if flip else 1.0, 1.0, 1.0)
	mat.uv1_offset = Vector3(1.0 if flip else 0.0, 0.0, 0.0)
