extends RefCounted
## Custom (Meshy) rider and bike models for rider.gd, from unrigged glTF/FBX.
##
## Body (assets/models/rider/<name>/): a T-posed humanoid facing +Z (arms out along X). It's turned
## to face -Z, scaled to the rider's height, cut down to BODY_TRIS triangles and given an 18-bone
## skeleton (pelvis, lower back, chest, head, collarbones, upper/fore arms, hands, thighs, shins,
## feet). Each vertex follows a chain of bones, blended smoothly across wide joint windows. Arm
## joints are found from the mesh (narrowest points), the rest from measurements plus Winter ratios.
## rider.gd hands over its joints every frame and solve_pose() turns them into bone transforms: the
## spine bends over three bones, and the limbs are re-solved with the model's own lengths.
##
## Bikes (assets/models/bike/<name>/): side-on along X with the front at -X, drive side -Z. The
## wheel radius and hubs come from the front/rear-most tyre points, the bottom bracket from the
## chainring, the saddle and bars from the highest points behind / ahead of it. Turned to face -Z,
## scaled to rider.gd's wheel size with the rear hub on rider.gd's, and split into the frame and two
## wheels (spun about their hubs). The model's cranks are cut out: rider.gd's animated crankset
## takes their place, so the feet stay on the pedals.
## Results are cached in user://model_cache. Use via preload("res://scripts/custom_rider.gd").

const BONES := ["pelvis", "spine", "chest", "head",
	"clav_r", "uarm_r", "farm_r", "hand_r", "clav_l", "uarm_l", "farm_l", "hand_l",
	"thigh_r", "shin_r", "foot_r", "thigh_l", "shin_l", "foot_l", "fing_r", "fing_l", "hiph_r", "hiph_l"]
const FING := {true: 18, false: 19}   # finger bone per side (right = true)
const HIPH := {true: 20, false: 21}   # half-way hip bone per side: half the thigh's turn
const FINGER_CURL := 1.15             # radians the fingers curl round the hoods / bar (~66 deg)
const ARM_POLE := Vector3(0.25, -0.35, 0.9)   # elbow bend direction (x times side): back, down, a bit out
const BODY_TRIS := 40000
const BODY_TEX := 2048
const CACHE_VERSION := 11   # body cache (bikes are split fresh each load: they're small); 11 = HD-2D fork: sprite codes baked in

## Path of the model file for a slot ("rider" / "bike") and name ("cyclist", "giant_tcr"...), or "".
static func find_model(slot: String, model_name: String) -> String:
	var base := Settings.assets_dir().path_join("models").path_join(slot)
	for dname in ["meshy_" + model_name, model_name]:
		var d := DirAccess.open(base.path_join(dname))
		if d == null:
			continue
		for f in d.get_files():
			if f.get_extension().to_lower() in ["glb", "gltf", "fbx"]:
				return base.path_join(dname).path_join(f)
	return ""

static func _load_merged(path: String) -> ArrayMesh:
	var fbx := path.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.base_path = path.get_base_dir()
	if doc.append_from_file(path, state) != OK:
		push_warning("Could not read model %s" % path)
		return null
	var scene := doc.generate_scene(state)
	if scene == null:
		return null
	var m := CustomModels._merge(scene)
	scene.free()
	return m

static func _cap_to(tex: Texture2D, n: int) -> Texture2D:
	if tex == null or maxi(tex.get_width(), tex.get_height()) <= n:
		return tex
	var img := tex.get_image()
	if img == null:
		return tex
	if img.is_compressed():
		img.decompress()
	var k := float(n) / maxi(img.get_width(), img.get_height())
	img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## A bike whose fit card names its textures ("albedo", optional "orm": G = roughness, B = metallic),
## files beside the model (the realistic road bike, tools/blender/road_bike.py): a full PBR material,
## so paint, carbon, rubber and bare metal each look their part from one atlas.
static func _card_material(path: String, card: Dictionary) -> StandardMaterial3D:
	var dir := path.get_base_dir()
	var m := StandardMaterial3D.new()
	m.roughness = 0.75
	var load_tex := func(file: String) -> Texture2D:
		var img := Image.load_from_file(dir.path_join(file))
		if img == null or img.is_empty():
			return null
		img.generate_mipmaps()
		return ImageTexture.create_from_image(img)
	var alb: Texture2D = load_tex.call(str(card["albedo"]))
	if alb == null:
		push_warning("Bike texture %s not found beside %s" % [str(card["albedo"]), path])
		return m
	m.albedo_texture = alb
	if card.has("orm"):
		var orm: Texture2D = load_tex.call(str(card["orm"]))
		if orm != null:
			m.roughness = 1.0
			m.roughness_texture = orm
			m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
			m.metallic = 1.0
			m.metallic_texture = orm
			m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
			m.set_meta("orm", orm)
	return m

## A plain lit material keeping the model's texture (at most n px).
static func _material(src: Material, n: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.roughness = 0.75
	if src is BaseMaterial3D:
		var b := src as BaseMaterial3D
		m.albedo_color = b.albedo_color
		m.albedo_texture = _cap_to(b.albedo_texture, n)
	return m

static func _median(a: PackedFloat32Array, fallback := 0.0) -> float:
	if a.is_empty():
		return fallback
	var s := a.duplicate()
	s.sort()
	return s[s.size() / 2]

static func _smooth01(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

# --------------------------------------------------------------------------- body
## {mesh: skinned ArrayMesh in the rider's rest frame (feet on y = 0, facing -Z), rest: joints}
static var _bodies := {}       # in-memory: the ghost pool shares one body per height

static func load_body(path: String, height: float) -> Dictionary:
	var stamp := FileAccess.get_modified_time(path)
	# The rig script's own date is in the key too, so editing the weights rebuilds the cached body.
	var rig_stamp := FileAccess.get_modified_time("res://scripts/custom_rider.gd")
	# ... and the model's kit.json (design tweaks baked into the cached body), when it has one.
	var kit_path := path.get_base_dir().path_join("kit.json")
	var kit_stamp := FileAccess.get_modified_time(kit_path) if FileAccess.file_exists(kit_path) else 0
	# ... and the skeleton donor's file, for a model that borrows one (kit.json "rig_from").
	var donor_stamp := 0
	if kit_stamp != 0:
		var donor := find_model("rider", str(_kit_of(path).get("rig_from", "")))
		if donor != "":
			donor_stamp = FileAccess.get_modified_time(donor)
	# ... and its colour texture when that is a PNG beside the model (repainted textures used to be
	# ignored until something else changed: the cached body holds the texture and the kit masks).
	var png_path := path.get_basename() + ".png"
	var tex_stamp := FileAccess.get_modified_time(png_path) if FileAccess.file_exists(png_path) else 0
	# ... and (HD-2D fork) the sprite rules baked into it (assets/models_hd2d/rider/<model>_sprite.json)
	var sprite_path := _sprite_path(path)
	var sprite_stamp := FileAccess.get_modified_time(sprite_path) if FileAccess.file_exists(sprite_path) else 0
	var key := ("%s|%d|%.3f|%d|%d|%d|%d|%d|%d" % [path, stamp, height, CACHE_VERSION, rig_stamp, kit_stamp,
		donor_stamp, tex_stamp, sprite_stamp]).md5_text()
	if Settings.lite:
		# (the lite build: portable, so a body cached on the PC matches on the device; see Settings.file_stamp)
		key = ("%s|%.3f|%d|%s|%s|%s" % [Settings.file_stamp(path), height, CACHE_VERSION,
			Settings.file_stamp(kit_path), Settings.file_stamp(png_path), Settings.file_stamp(sprite_path)]).md5_text()
	if _bodies.has(key):
		return _bodies[key]
	var got := _load_body(path, height, key)
	if not got.is_empty():
		_add_clips(path, got, height)
		_bodies[key] = got
	return got

## Keep only the newest few cached bodies: each is ~20 MB, and a new one is written whenever the
## model, the rig code, the kit or the rider's height changes.
static func _prune_body_cache(keep: int = 4) -> void:
	var d := DirAccess.open(Settings.cache_dir())
	if d == null:
		return
	var items: Array = []
	for f in d.get_files():
		if f.begins_with("body_") and f.ends_with(".res"):
			items.append([FileAccess.get_modified_time(Settings.cache_dir().path_join(f)), f])
	items.sort_custom(func(a, b): return int(a[0]) > int(b[0]))
	for i in range(keep, items.size()):
		var f: String = items[i][1]
		d.remove(f)
		d.remove(f.get_basename() + ".json")
		d.remove(f.get_basename() + "_kit.png")
		d.remove(f.get_basename() + "_skin.png")

static func _load_body(path: String, height: float, key: String) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(Settings.cache_dir())
	var mpath := Settings.cache_dir().path_join("body_%s.res" % key)
	var jpath := Settings.cache_dir().path_join("body_%s.json" % key)
	if ResourceLoader.exists(mpath) and FileAccess.file_exists(jpath):
		var cm: ArrayMesh = ResourceLoader.load(mpath)
		var cj = JSON.parse_string(FileAccess.get_file_as_string(jpath))
		if cm != null and typeof(cj) == TYPE_DICTIONARY:
			var rest := {}
			for k in cj:
				var a: Array = cj[k]
				rest[k] = Vector3(a[0], a[1], a[2]) if a.size() == 3 else a[0]
			var cached := {"mesh": cm, "rest": rest, "bones": RIG_BONES if rest.has("rig") else BONES}
			var kpath := Settings.cache_dir().path_join("body_%s_kit.png" % key)
			if FileAccess.file_exists(kpath):
				var kimg := Image.load_from_file(kpath)
				if kimg != null:
					cached["kit_mask_tex"] = ImageTexture.create_from_image(kimg)
			var spath := Settings.cache_dir().path_join("body_%s_skin.png" % key)
			if FileAccess.file_exists(spath):
				var simg := Image.load_from_file(spath)
				if simg != null:
					cached["skin_mask_tex"] = ImageTexture.create_from_image(simg)
			return cached
	# A model that comes with its own skeleton and skin weights uses them (nothing guessed); one
	# without, whose kit.json names a rigged donor, gets the donor's skeleton and weights.
	var rig := _load_rigged(path, height)
	if rig.is_empty() and _kit_of(path).has("rig_from"):
		rig = _load_transferred(path, height, _kit_of(path))
	if not rig.is_empty():
		ResourceSaver.save(rig["mesh"], mpath, ResourceSaver.FLAG_COMPRESS)
		var rjs := {}
		var rrest: Dictionary = rig["rest"]
		for k in rrest:
			var rv = rrest[k]
			rjs[k] = [rv.x, rv.y, rv.z] if rv is Vector3 else [rv]
		var rf := FileAccess.open(jpath, FileAccess.WRITE)
		if rf:
			rf.store_string(JSON.stringify(rjs))
			rf.close()
		if rig.has("kit_mask"):
			(rig["kit_mask"] as Image).save_png(Settings.cache_dir().path_join("body_%s_kit.png" % key))
		if rig.has("skin_mask"):
			(rig["skin_mask"] as Image).save_png(Settings.cache_dir().path_join("body_%s_skin.png" % key))
		_prune_body_cache()
		return rig
	var src := _load_merged(path)
	if src == null or src.get_surface_count() == 0:
		return {}
	# Facing -Z, feet on y = 0, centred, the rider's height plus a helmet.
	var aabb := src.get_aabb()
	var c := aabb.get_center()
	var s := height * 1.025 / maxf(aabb.size.y, 0.001)
	var xf := Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * s), Vector3.ZERO) \
		* Transform3D(Basis(), Vector3(-c.x, -aabb.position.y, -c.z))
	var placed := ArrayMesh.new()
	for i in src.get_surface_count():
		var st := SurfaceTool.new()
		st.append_from(src, i, xf)
		placed.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
		placed.surface_set_material(i, src.surface_get_material(i))
	var mesh := CustomModels._simplify(placed, BODY_TRIS)
	var verts := PackedVector3Array()
	for i in mesh.get_surface_count():
		verts.append_array(mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX])
	var rest := _measure_body(verts, height)
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		var vs: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones := PackedInt32Array()
		var weights := PackedFloat32Array()
		bones.resize(vs.size() * 4)
		weights.resize(vs.size() * 4)
		for k in vs.size():
			var bw := _weights(vs[k], rest, height)
			bones[k * 4] = int(bw[0])
			bones[k * 4 + 1] = int(bw[1])
			weights[k * 4] = 1.0 - float(bw[2])
			weights[k * 4 + 1] = float(bw[2])
		arrays[Mesh.ARRAY_BONES] = bones
		arrays[Mesh.ARRAY_WEIGHTS] = weights
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(i, _material(mesh.surface_get_material(i), BODY_TEX))
	ResourceSaver.save(out, mpath, ResourceSaver.FLAG_COMPRESS)
	var js := {}
	for k in rest:
		var v = rest[k]
		js[k] = [v.x, v.y, v.z] if v is Vector3 else [v]
	var f := FileAccess.open(jpath, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(js))
		f.close()
	_prune_body_cache()
	return {"mesh": out, "rest": rest, "bones": BONES}

## Rest-pose joints of the T-posed body (feet on y = 0, facing -Z, +X = the rider's right).
## The arm joints are found from the mesh: the elbow and wrist are the narrowest points along the
## arm, the shoulder is placed in from the elbow by the Winter upper-arm : forearm ratio.
static func _measure_body(vs: PackedVector3Array, H: float) -> Dictionary:
	var arm_y_s := PackedFloat32Array()
	var arm_z := PackedFloat32Array()
	var leg_x := PackedFloat32Array()
	var hip_x := PackedFloat32Array()
	var hip_z := PackedFloat32Array()
	var torso_z := PackedFloat32Array()
	var head_z := PackedFloat32Array()
	var knee_z := PackedFloat32Array()
	var ankle_z := PackedFloat32Array()
	var toe_z := 0.0
	var tip := 0.0
	for v in vs:
		var ax := absf(v.x)
		tip = maxf(tip, ax)
		if ax > 0.36 * H:
			arm_y_s.append(v.y)
			arm_z.append(v.z)
		if v.y > 0.15 * H and v.y < 0.35 * H:
			leg_x.append(ax)
		if v.y > 0.40 * H and v.y < 0.47 * H and ax > 0.02 * H:
			hip_x.append(ax)
			hip_z.append(v.z)
		if v.y > 0.60 * H and v.y < 0.75 * H and ax < 0.1 * H:
			torso_z.append(v.z)
		if v.y > 0.9 * H:
			head_z.append(v.z)
		if absf(v.y - 0.285 * H) < 0.02 * H:
			knee_z.append(v.z)
		if absf(v.y - 0.039 * H) < 0.015 * H:
			ankle_z.append(v.z)
		if v.y < 0.03 * H:
			toe_z = minf(toe_z, v.z)
	var ay := _median(arm_y_s, 0.8 * H)
	# Arm thickness (vertical extent) along |x|, in 0.005 H bins.
	var nb := int(ceil(tip / (0.005 * H))) + 1
	var lo_y := PackedFloat32Array()
	var hi_y := PackedFloat32Array()
	lo_y.resize(nb)
	hi_y.resize(nb)
	lo_y.fill(1e9)
	hi_y.fill(-1e9)
	for v in vs:
		var ax := absf(v.x)
		if ax > 0.05 * H and v.y > ay - 0.14 * H and v.y < ay + 0.07 * H:
			var b := int(ax / (0.005 * H))
			lo_y[b] = minf(lo_y[b], v.y)
			hi_y[b] = maxf(hi_y[b], v.y)
	var narrowest := func(a: float, b: float, fallback: float) -> float:
		var best := 1e9
		var at := fallback
		for i in range(int(a / (0.005 * H)), mini(int(b / (0.005 * H)), nb - 2)):
			if hi_y[i] < -1e8 or hi_y[i + 1] < -1e8 or (i > 0 and hi_y[i - 1] < -1e8):
				continue
			var e := (hi_y[i - 1] - lo_y[i - 1] + hi_y[i] - lo_y[i] + hi_y[i + 1] - lo_y[i + 1]) / 3.0
			if e < best:
				best = e
				at = (i + 0.5) * 0.005 * H
		return at
	var wrist: float = narrowest.call(0.34 * H, 0.43 * H, 0.40 * H)
	var elbow: float = narrowest.call(0.22 * H, minf(0.30 * H, wrist - 0.08 * H), 0.26 * H)
	var sx := clampf(elbow - (wrist - elbow) * (0.186 / 0.146), 0.06 * H, 0.11 * H)
	# Crotch: lowest height with body between the legs.
	var crotch := 0.47 * H
	var yy := 0.36 * H
	while yy < 0.58 * H:
		var hit := false
		for v in vs:
			if absf(v.x) < 0.012 * H and absf(v.y - yy) < 0.006 * H:
				hit = true
				break
		if hit:
			crotch = yy
			break
		yy += 0.006 * H
	var lx := _median(leg_x, 0.06 * H)
	var hx := clampf(_median(hip_x, 0.05 * H), 0.035 * H, 0.08 * H)
	var az := _median(arm_z)
	var hz := _median(hip_z)
	var tz := _median(torso_z)
	var kz := _median(knee_z)
	var anz := _median(ankle_z)
	var r := {
		"H": H, "arm_y": ay, "sx": sx, "elbow_x": elbow, "wrist_x": wrist, "tip_x": tip, "crotch": crotch,
		"hip_c": Vector3(0, 0.53 * H, hz), "spine": Vector3(0, 0.60 * H, lerpf(hz, tz, 0.5)),
		"chest_p": Vector3(0, 0.69 * H, tz), "sh_c": Vector3(0, ay, az),
		"neck": Vector3(0, ay + 0.03 * H, lerpf(az, _median(head_z, az), 0.5)),
		"head": Vector3(0, 0.928 * H, _median(head_z)),
	}
	for sd in [1.0, -1.0]:
		var n := "r" if sd > 0 else "l"
		r["cl_" + n] = Vector3(sd * 0.015 * H, ay, az)
		r["sh_" + n] = Vector3(sd * sx, ay, az)
		r["el_" + n] = Vector3(sd * elbow, ay, az)
		r["wr_" + n] = Vector3(sd * wrist, ay, az)
		r["hp_" + n] = Vector3(sd * hx, 0.53 * H, hz)
		r["kn_" + n] = Vector3(sd * lx, 0.285 * H, kz)
		r["an_" + n] = Vector3(sd * lx, 0.039 * H, anz)
		r["toe_" + n] = Vector3(sd * lx, 0.012 * H, minf(toe_z, anz - 0.1 * H))
		# Knuckle line: fingers are the last ~0.049 H of the hand (Meshy glove: 8.5 cm at 1.75 m).
		r["kn_hand_" + n] = Vector3(sd * (tip - 0.049 * H), ay, az)
	print("Rider rig: shoulder %.3f elbow %.3f wrist %.3f tip %.3f (x, m); arm height %.3f crotch %.3f" % [sx, elbow, wrist, tip, ay, crotch])
	return r

## Blend weight towards the next bone across a joint window [a, b] (0 before a, 1 after b).
static func _win(t: float, a: float, b: float) -> float:
	return _smooth01((t - a) / maxf(b - a, 1e-4))

## [bone a, bone b, weight of b] for a rest-pose vertex. Each body region (trunk, arm, leg) has a
## chain of bones blended smoothly across wide joint windows; the windows scale with the body.
static func _weights(v: Vector3, r: Dictionary, H: float) -> Array:
	var ax := absf(v.x)
	var right := v.x >= 0.0
	var ay: float = r["arm_y"]
	var sx: float = r["sx"]
	var crotch: float = r["crotch"]
	var hip_y: float = (r["hip_c"] as Vector3).y
	var cl := 4 if right else 8          # clavicle; +1 upper arm, +2 forearm, +3 hand
	var th := 12 if right else 15        # thigh; +1 shin, +2 foot
	# Head first (helmet, face, jaw: all rigid; the helmet is wider than the arm test's inner edge),
	# then a narrow neck blend below it.
	if v.y > 0.855 * H and ax < 0.1 * H:
		return [3, 3, 0.0]
	if v.y > 0.81 * H and ax < 0.035 * H:
		return [2, 3, _win(v.y, 0.81 * H, 0.855 * H)]
	# Arms (T-pose: out along X above the armpit).
	if ax > sx - 0.03 * H and v.y > ay - 0.085 * H:
		var elb: float = r["elbow_x"]
		var wr: float = r["wrist_x"]
		# Fingers (beyond the knuckle line, not the thumb at the front edge of the hand).
		if r.has("kn_hand_r"):
			var knx: float = absf((r["kn_hand_r"] as Vector3).x)
			var thumb_z: float = (r["wr_r"] as Vector3).z - 0.023 * H
			if ax > knx - 0.006 * H and v.z > thumb_z:
				return [cl + 3, FING[right], _win(ax, knx - 0.006 * H, knx + 0.006 * H)]
		if ax < sx + 0.04 * H:
			return [cl, cl + 1, _win(ax, sx - 0.02 * H, sx + 0.04 * H)]
		if ax < elb - 0.03 * H:
			return [cl + 1, cl + 1, 0.0]
		if ax < elb + 0.03 * H:
			return [cl + 1, cl + 2, _win(ax, elb - 0.03 * H, elb + 0.03 * H)]
		if ax < wr - 0.015 * H:
			return [cl + 2, cl + 2, 0.0]
		return [cl + 2, cl + 3, _win(ax, wr - 0.015 * H, wr + 0.015 * H)]
	# Legs: below the crotch, and the sides of the hips up to the hip joints (faded out towards the
	# middle, so the two thighs never tear the crotch apart).
	if v.y < hip_y + 0.02 * H and (v.y < crotch or ax > 0.02 * H):
		var knee: float = (r["kn_r"] as Vector3).y
		var ankle: float = (r["an_r"] as Vector3).y
		# Top of the leg: the pelvis -> thigh blend band depends on front / back. The buttock side
		# stays with the pelvis down to the gluteal fold (the seat keeps its shape on the saddle);
		# the groin side follows the thigh up to the hip crease. Blended through the half-way hip
		# bone, so each step spans half the hip's bend and the thigh doesn't pinch thin.
		var hz: float = (r["hp_r"] as Vector3).z
		var back := _smooth01((v.z - hz) / (0.08 * H) + 0.5)
		var y0 := lerpf(crotch - 0.04 * H, crotch - 0.07 * H, back)
		var y1 := lerpf(hip_y + 0.02 * H, crotch + 0.04 * H, back)
		if v.y > y0:
			var w := 1.0 - _win(v.y, y0, y1)
			if v.y > crotch:
				w *= _smooth01((ax - 0.02 * H) / (0.04 * H))
			var hh: int = HIPH[right]
			if w < 0.5:
				return [0, hh, w * 2.0]
			return [hh, th, (w - 0.5) * 2.0]
		if v.y > knee + 0.035 * H:
			return [th, th, 0.0]
		if v.y > knee - 0.035 * H:
			return [th, th + 1, 1.0 - _win(v.y, knee - 0.035 * H, knee + 0.035 * H)]
		if v.y > ankle + 0.03 * H:
			return [th + 1, th + 1, 0.0]
		return [th + 1, th + 2, 1.0 - _win(v.y, ankle - 0.01 * H, ankle + 0.03 * H)]
	# Upper chest towards the shoulders follows the collarbone.
	if v.y > ay - 0.11 * H and ax > 0.035 * H:
		return [2, cl, _win(ax, 0.035 * H, sx - 0.02 * H)]
	# Trunk: pelvis -> lower back -> chest.
	if v.y < 0.66 * H:
		return [0, 1, _win(v.y, 0.555 * H, 0.625 * H)]
	return [1, 2, _win(v.y, 0.655 * H, 0.725 * H)]

## Orthonormal frame with y along bone direction d and x towards ref.
static func frame(d: Vector3, ref: Vector3) -> Basis:
	var y := d.normalized()
	var x := ref - y * y.dot(ref)
	if x.length() < 1e-3:
		x = y.cross(Vector3.FORWARD)
	x = x.normalized()
	return Basis(x, y, x.cross(y))

## Bone transform taking the rest pivot/direction/reference to the current ones (rigid).
static func pose_bone(rest_pivot: Vector3, rest_dir: Vector3, rest_ref: Vector3,
		cur_pivot: Vector3, cur_dir: Vector3, cur_ref: Vector3) -> Transform3D:
	var rot := frame(cur_dir, cur_ref) * frame(rest_dir, rest_ref).transposed()
	return Transform3D(rot, cur_pivot - rot * rest_pivot)

## Two-bone IK: middle joint for root a, end c, lengths l1/l2, bending towards `pole`.
static func _ik(a: Vector3, c: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d := c - a
	var dist := clampf(d.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.001)
	var dir := d.normalized()
	var x := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var hgt := sqrt(maxf(l1 * l1 - x * x, 0.0))
	var bend := (pole - dir * dir.dot(pole)).normalized()
	return a + dir * x + bend * hgt

## Which way a middle joint sticks out from the line root -> end (fallback: pole).
static func _bend_dir(root: Vector3, mid: Vector3, end: Vector3, pole: Vector3) -> Vector3:
	var line := (end - root).normalized()
	var off := (mid - root) - line * line.dot(mid - root)
	return off.normalized() if off.length() > 1e-4 else pole

## Bone transforms (BONES order) for this frame, from rider.gd's joints `j` (bike space):
## hip, chest (shoulder centre), lat, head_basis, hand/an/toe/up + r|l. The spine bends over three
## bones (pelvis 45%, lower back 75%, chest 100% of the trunk's lean, so the back rounds and the
## seat stays on the saddle), the collarbones bring the shoulders forward, and arms and legs are
## re-solved with the model's own segment lengths from its own shoulders and hips, so every joint
## stays joined.
const CLAV_FWD := 0.2443   # 14 deg: collarbones turned forward about the spine (shoulders reach)

## Where the posed body's shoulder joint lands (side s) for rider.gd's hip, shoulder centre and lateral
## axis: the same trunk chain and collarbone turn as solve_pose. rider.gd measures this once per body.
static func shoulder_of(R: Dictionary, hip: Vector3, chest: Vector3, lat: Vector3, s: float) -> Vector3:
	var t := _trunk_rig(R, hip, chest, lat) if R.has("rig") else _trunk(R, hip, chest, lat)
	var xc: Transform3D = t[t.size() - 1]
	var n := "r" if s > 0 else "l"
	var rcl := xc.basis * _clav_basis(R, s)
	var k: Vector3 = R["cl_" + n]
	return Transform3D(rcl, (xc * k) - rcl * k) * (R["sh_" + n] as Vector3)

## Pelvis, lower back and chest transforms bending the trunk from hip to the shoulder centre.
static func _trunk(R: Dictionary, hip: Vector3, target: Vector3, lat: Vector3) -> Array:
	var hip_c: Vector3 = R["hip_c"]
	var sp: Vector3 = R["spine"]
	var cp: Vector3 = R["chest_p"]
	var shc: Vector3 = R["sh_c"]
	var total := frame(target - hip, lat) * frame(shc - hip_c, Vector3.RIGHT).transposed()
	var xp := Transform3D()
	var xs := Transform3D()
	var xc := Transform3D()
	for _it in 4:
		var q := total.get_rotation_quaternion()
		var rp := Basis(Quaternion.IDENTITY.slerp(q, 0.45))
		var rs := Basis(Quaternion.IDENTITY.slerp(q, 0.75))
		var rc := Basis(q)
		xp = Transform3D(rp, hip - rp * hip_c)
		xs = Transform3D(rs, (xp * sp) - rs * sp)
		xc = Transform3D(rc, (xs * cp) - rc * cp)
		var got := (xc * shc) - hip
		var want := target - hip
		var axis := got.cross(want)
		if axis.length() < 1e-6:
			break
		total = Basis(axis.normalized(), got.angle_to(want)) * total
	return [xp, xs, xc]

static func solve_pose(R: Dictionary, j: Dictionary) -> Array:
	if R.has("rig"):
		return _solve_rig(R, j)
	var H: float = R["H"]
	var hip: Vector3 = j["hip"]
	var lat: Vector3 = j["lat"]
	# The bent trunk chain, its shoulder line aimed at rider.gd's.
	var tr := _trunk(R, hip, j["chest"], lat)
	var xp: Transform3D = tr[0]
	var xs: Transform3D = tr[1]
	var xc: Transform3D = tr[2]
	var out := {"pelvis": xp, "spine": xs, "chest": xc}
	var hb: Basis = j["head_basis"]
	var neck: Vector3 = R["neck"]
	out["head"] = Transform3D(hb, (xc * neck) - hb * neck)
	for s in [1.0, -1.0]:
		var n := "r" if s > 0 else "l"
		# Collarbone: the chest's turn plus ~14 degrees forward (shoulders reach for the bars).
		var rcl := xc.basis * Basis(Vector3.UP, s * CLAV_FWD)
		var k: Vector3 = R["cl_" + n]
		var xcl := Transform3D(rcl, (xc * k) - rcl * k)
		out["clav_" + n] = xcl
		var sh_r: Vector3 = R["sh_" + n]
		var el_r: Vector3 = R["el_" + n]
		var wr_r: Vector3 = R["wr_" + n]
		var sh := xcl * sh_r
		var hand: Vector3 = j["hand" + n]
		var wrist := hand + (sh - hand).normalized() * 0.045 * H
		# Elbows bend back and down, tucked in a little (ARM_POLE), not flared out.
		var apole := Vector3(s * ARM_POLE.x, ARM_POLE.y, ARM_POLE.z)
		var el := _ik(sh, wrist, sh_r.distance_to(el_r), el_r.distance_to(wr_r), apole)
		var b := _bend_dir(sh, el, wrist, apole)
		var ax := Vector3(s, 0, 0)
		# Hand roll from rider.gd's thumb direction (T-pose: palm down, thumb forward = -Z): on the
		# hoods thumb up on top of the hood and palm in, on the tops thumb in and palm down. The
		# forearm takes half the roll (pronation happens along it), so the wrist doesn't twist.
		var thumb: Vector3 = j.get("thumb" + n, -b)
		var froll := (-b).lerp(thumb.normalized(), 0.5)
		out["uarm_" + n] = pose_bone(sh_r, ax, Vector3.BACK, sh, el - sh, b)
		out["farm_" + n] = pose_bone(el_r, ax, Vector3.FORWARD, el, wrist - el, froll)
		out["hand_" + n] = pose_bone(wr_r, ax, Vector3.FORWARD, wrist, hand - wrist, thumb)
		# Fingers: the hand's transform, curled about the knuckle line towards the palm (-Y in the
		# T-pose; the rest axis is Z, so the tips go down whichever side).
		var xh: Transform3D = out["hand_" + n]
		var kk: Vector3 = R.get("kn_hand_" + n, wr_r)
		var curl: float = j.get("curl", FINGER_CURL)
		var rz := Basis(Vector3.BACK, -s * curl)
		out["fing_" + n] = xh * Transform3D(rz, kk - rz * kk)
		# Leg from the (tilted) pelvis's hip joint to the ankle on the pedal.
		var hp_r: Vector3 = R["hp_" + n]
		var kn_r: Vector3 = R["kn_" + n]
		var an_r: Vector3 = R["an_" + n]
		var toe_r: Vector3 = R["toe_" + n]
		var hp := xp * hp_r
		var an: Vector3 = j["an" + n]
		var lpole := Vector3(s * 0.12, 0.2, -1.0)
		var kn := _ik(hp, an, hp_r.distance_to(kn_r), kn_r.distance_to(an_r), lpole)
		var kb := _bend_dir(hp, kn, an, lpole)
		an = kn + (an - kn).normalized() * kn_r.distance_to(an_r)
		var xt := pose_bone(hp_r, kn_r - hp_r, Vector3.FORWARD, hp, kn - hp, kb)
		out["thigh_" + n] = xt
		# Half-way hip bone: half the turn from pelvis to thigh, about the hip joint.
		var rh := xp.basis.orthonormalized().slerp(xt.basis.orthonormalized(), 0.5)
		out["hiph_" + n] = Transform3D(rh, hp - rh * hp_r)
		out["shin_" + n] = pose_bone(kn_r, an_r - kn_r, Vector3.FORWARD, kn, an - kn, kb)
		var toe: Vector3 = j["toe" + n]
		out["foot_" + n] = pose_bone(an_r, toe_r - an_r, Vector3.UP, an, toe - an, j["up" + n])
	var arr: Array = []
	for bname in BONES:
		arr.append(out[bname])
	return arr

# --------------------------------------------------------------------------- pre-rigged body
# A body that arrives already rigged (a Mixamo-style skeleton with skin weights: Meshy's own
# rigging, the Mixamo auto-rigger, AccuRIG ...) keeps its own joints and weights; nothing is guessed.
# The mesh is baked into the rider's rest frame (feet on y = 0, facing -Z) and bound to a FLAT
# skeleton (RIG_BONES, identity binds), so a bone's pose is simply "rest space -> posed space",
# exactly as for the guessed rig. _solve_rig() fills those poses from rider.gd's joints.
const RIG_BONES := ["pelvis", "spine", "spine1", "chest", "neck", "head",
	"clav_r", "uarm_r", "farm_r", "hand_r", "clav_l", "uarm_l", "farm_l", "hand_l",
	"thigh_r", "shin_r", "foot_r", "thigh_l", "shin_l", "foot_l",
	"th1_r", "th2_r", "th3_r", "ix1_r", "ix2_r", "ix3_r", "md1_r", "md2_r", "md3_r",
	"rg1_r", "rg2_r", "rg3_r", "pk1_r", "pk2_r", "pk3_r",
	"th1_l", "th2_l", "th3_l", "ix1_l", "ix2_l", "ix3_l", "md1_l", "md2_l", "md3_l",
	"rg1_l", "rg2_l", "rg3_l", "pk1_l", "pk2_l", "pk3_l", "hiph_r", "hiph_l"]
## Mixamo bone names (prefix and side removed) -> flat bone. The toe follows the foot (a stiff shoe).
const RIG_CORE := {"Hips": "pelvis", "Spine": "spine", "Spine1": "spine1", "Spine2": "chest", "Neck": "neck",
	"Head": "head"}
const RIG_SIDE := {"Shoulder": "clav", "Arm": "uarm", "ForeArm": "farm", "Hand": "hand", "UpLeg": "thigh",
	"Leg": "shin", "Foot": "foot", "ToeBase": "foot",
	"HandThumb1": "th1", "HandThumb2": "th2", "HandThumb3": "th3",
	"HandIndex1": "ix1", "HandIndex2": "ix2", "HandIndex3": "ix3",
	"HandMiddle1": "md1", "HandMiddle2": "md2", "HandMiddle3": "md3",
	"HandRing1": "rg1", "HandRing2": "rg2", "HandRing3": "rg3",
	"HandPinky1": "pk1", "HandPinky2": "pk2", "HandPinky3": "pk3"}
## Share of the trunk's lean taken by pelvis, lower spine, upper spine and chest (the back rounds).
const RIG_FRACS := [0.5, 0.7, 0.88, 1.0]
## HD-2D neck (_solve_rig, rider.gd NECK_LEAN): the neck's base (c7) sits this share of the way from the shoulders' centre
## up to the rig's Neck joint, on the rest neck line.
const NECK_BASE := 0.25
const RIG_CLAV := 0.38                   # collarbones turned forward (rad, ~22 deg): shoulders reach
const RIG_FINGER := [0.6, 0.45, 0.25]    # curl at the three finger joints (rad) round a bar
const RIG_THUMB := [0.45, 0.3, 0.2]      # the thumb closing under it

## Godot's humanoid profile names (SkeletonProfileHumanoid; the owner's animated cyclist uses them)
## read as the Mixamo names the rest of this code asks for: spine bones, and per side the limbs and
## the three joints of each finger.
const HUMANOID_CORE := {"Chest": "Spine1", "UpperChest": "Spine2"}
const HUMANOID_SIDE := {"UpperLeg": "UpLeg", "LowerLeg": "Leg", "Toes": "ToeBase", "UpperArm": "Arm", "LowerArm": "ForeArm",
	"ThumbMetacarpal": "HandThumb1", "ThumbProximal": "HandThumb2", "ThumbDistal": "HandThumb3",
	"IndexProximal": "HandIndex1", "IndexIntermediate": "HandIndex2", "IndexDistal": "HandIndex3",
	"MiddleProximal": "HandMiddle1", "MiddleIntermediate": "HandMiddle2", "MiddleDistal": "HandMiddle3",
	"RingProximal": "HandRing1", "RingIntermediate": "HandRing2", "RingDistal": "HandRing3",
	"LittleProximal": "HandPinky1", "LittleIntermediate": "HandPinky2", "LittleDistal": "HandPinky3"}

static func _rig_strip(bone_name: String) -> String:
	for pre in ["mixamorig:", "mixamorig_", "mixamorig"]:
		if bone_name.begins_with(pre):
			return bone_name.substr(pre.length())
	if HUMANOID_CORE.has(bone_name):
		return HUMANOID_CORE[bone_name]
	for side in ["Left", "Right"]:
		if bone_name.begins_with(side) and HUMANOID_SIDE.has(bone_name.substr(side.length())):
			return side + str(HUMANOID_SIDE[bone_name.substr(side.length())])
	return bone_name

## Flat bone for a skeleton bone name ("" = none of ours).
static func _rig_bone_for(bone_name: String) -> String:
	var n := _rig_strip(bone_name)
	if RIG_CORE.has(n):
		return RIG_CORE[n]
	for side in [["Right", "_r"], ["Left", "_l"]]:
		if n.begins_with(side[0]):
			var rest_name := n.substr(str(side[0]).length())
			if RIG_SIDE.has(rest_name):
				return str(RIG_SIDE[rest_name]) + str(side[1])
	return ""

static func _node_global(n: Node3D, root: Node) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p != null and p != root.get_parent():
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf

## {mesh, rest, bones} from a rigged model file, or {} when the file has no skinned mesh.
static func _load_rigged(path: String, height: float) -> Dictionary:
	var fbx := path.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.base_path = path.get_base_dir()
	# 8 = generate tangents (for the model's normal map) where the file has none.
	if doc.append_from_file(path, state, 8) != OK:
		return {}
	var scene := doc.generate_scene(state)
	if scene == null:
		return {}
	# The texture can be a PNG beside the model under the model's own name (Meshy's rigged FBX
	# exports come with the texture as a separate file).
	var png := path.get_basename() + ".png"
	if FileAccess.file_exists(png):
		var tex: ImageTexture = null
		for n in scene.find_children("*", "MeshInstance3D", true, false):
			var m := n as MeshInstance3D
			if m.mesh == null:
				continue
			for si in m.mesh.get_surface_count():
				var mat := m.get_active_material(si)
				if mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture != null:
					continue
				if tex == null:
					var img := Image.load_from_file(png)
					if img == null:
						break
					img.generate_mipmaps()
					tex = ImageTexture.create_from_image(img)
				var sm := StandardMaterial3D.new()
				sm.albedo_texture = tex
				m.set_surface_override_material(si, sm)
	var kit := _kit_of(path)
	var sprite := sprite_rules(path)
	if not sprite.is_empty():
		kit = kit.duplicate()
		kit["sprite"] = sprite   # (HD-2D fork: the sprite's piece / detail codes, _sprite_bake)
	var out := _rig_from_scene(scene, height, kit)
	scene.free()
	_own_kit_masks(path, out)
	return out

## HD-2D fork: the pixel sprite's rules for a rider model, from assets/models_hd2d/rider/<model folder>_sprite.json
## (fork-only: the shared kit.json is not touched), or {}. See _sprite_bake.
static func sprite_rules(path: String) -> Dictionary:
	var fp := _sprite_path(path)
	if not FileAccess.file_exists(fp):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(fp))
	return d if typeof(d) == TYPE_DICTIONARY else {}

static func _sprite_path(path: String) -> String:
	return Settings.assets_dir().path_join("models_hd2d").path_join("rider").path_join(path.get_base_dir().get_file() + "_sprite.json")

## A model that brings its own kit masks uses them instead of the ones guessed from its colours:
## <model>_kit.png (R jersey, G helmet, B bib shorts, A shoes), <model>_skin.png and <model>_kit.json
## {jersey_ref, helmet_ref, shorts_ref, shoe_ref, skin_ref [r, g, b]} = the mean (linear) brightness
## of each, all written by the model's painter (tools/make_rider_texture.py): exact and at the
## texture's own size, so the Garage's colours end cleanly at every trim line.
static func _own_kit_masks(path: String, out: Dictionary) -> void:
	var kpng := path.get_basename() + "_kit.png"
	var kjs := path.get_basename() + "_kit.json"
	if out.is_empty() or not FileAccess.file_exists(kpng) or not FileAccess.file_exists(kjs):
		return
	var kimg := Image.load_from_file(kpng)
	var kd = JSON.parse_string(FileAccess.get_file_as_string(kjs))
	if kimg == null or typeof(kd) != TYPE_DICTIONARY:
		return
	kimg.convert(Image.FORMAT_RGBA8)
	var rest: Dictionary = out["rest"]
	out["kit_mask"] = kimg
	out["kit_mask_tex"] = ImageTexture.create_from_image(kimg)
	rest["kit_jersey_ref"] = float(kd.get("jersey_ref", 0.6))
	rest["kit_helmet_ref"] = float(kd.get("helmet_ref", 0.6))
	rest["kit_shorts_ref"] = float(kd.get("shorts_ref", 0.02))
	rest["kit_shoe_ref"] = float(kd.get("shoe_ref", 0.6))
	var sr: Array = kd.get("skin_ref", [0.6, 0.35, 0.22])
	if sr.size() == 3:
		rest["kit_skin_ref"] = Vector3(float(sr[0]), float(sr[1]), float(sr[2]))
	var spng := path.get_basename() + "_skin.png"
	if FileAccess.file_exists(spng):
		var simg := Image.load_from_file(spng)
		if simg != null:
			simg.convert(Image.FORMAT_L8)
			out["skin_mask"] = simg
			out["skin_mask_tex"] = ImageTexture.create_from_image(simg)
	print("Rider kit: masks from %s" % kpng.get_file())

## Optional kit.json beside a rider model: design tweaks applied when the body is built.
##   "jersey_hem": {"back": 0.64, "front": 0.606, "from": 0.565, "legs_from": 0.556,
##                  "band": 0.008, "band_colour": [r, g, b]}
## Heights are fractions of the rider's height in the T-pose. The jersey ends at `back` (at the
## spine) .. `front` (at the navel), blended round the body; whatever is jersey-coloured between
## `from` and that line is repainted as shorts, with an optional hem band of `band` metres above
## it. The thigh bones' pull on the skin fades from full at `legs_from` to nothing at the hem, so
## the jersey never rides up and down with the legs.
static func _kit_of(path: String) -> Dictionary:
	var fp := path.get_base_dir().path_join("kit.json")
	if not FileAccess.file_exists(fp):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(fp))
	return d if typeof(d) == TYPE_DICTIONARY else {}

## Height (m, rest frame) of the jersey hem at a point round the body: x sideways, dz = z minus the
## body axis (the rest frame faces -Z, so the back is +dz). Cosine blend from back to front.
static func _hem_y(hem: Dictionary, height: float, x: float, dz: float) -> float:
	var c := dz / maxf(Vector2(x, dz).length(), 1e-4)
	return height * lerpf(float(hem["front"]), float(hem["back"]), 0.5 + 0.5 * c)

static func _lum(c: Vector3) -> float:
	return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z

## Repaint the model's colour texture so the jersey ends at the kit's hem line: every texel of the
## torso between `from` and the hem that is jersey-coloured becomes shorts-coloured (keeping the
## painted-in shading), with an optional hem band above. Works texel by texel through the mesh's
## own UVs (each triangle drawn into the texture with its rest-pose position), plus a few texels of
## padding round every UV island so no light seam shows where islands meet.
static func _repaint_kit(mesh: ArrayMesh, hem: Dictionary, height: float, axis_z: float) -> void:
	var y_from: float = float(hem.get("from", 0.565)) * height
	var band: float = float(hem.get("band", 0.0))
	var y_top: float = maxf(float(hem["back"]), float(hem["front"])) * height + band + 0.02
	var bca: Array = hem.get("band_colour", [0.6, 0.6, 0.64])
	var band_col := Vector3(float(bca[0]), float(bca[1]), float(bca[2]))
	const PAD := 2.5      # texels of padding round each island
	const CELL := 16      # coarse grid cell (texels)
	for si in mesh.get_surface_count():
		var mat := mesh.surface_get_material(si) as StandardMaterial3D
		if mat == null or mat.albedo_texture == null:
			continue
		var img := mat.albedo_texture.get_image()
		if img == null:
			continue
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGB8)
		var w := img.get_width()
		var h := img.get_height()
		var data := img.get_data()
		var arr := mesh.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		# The kit's two colours, from the model itself: light = jersey, dark = shorts.
		var jsum := Vector3.ZERO
		var ssum := Vector3.ZERO
		var jn := 0
		var sn := 0
		for q in vs.size():
			var v := vs[q]
			if v.y < 0.47 * height or v.y > 0.72 * height or absf(v.x) > 0.16 * height:
				continue
			var o := (clampi(int(uvs[q].y * h), 0, h - 1) * w + clampi(int(uvs[q].x * w), 0, w - 1)) * 3
			var c := Vector3(data[o], data[o + 1], data[o + 2]) / 255.0
			var l := _lum(c)
			if l > 0.5:
				jsum += c
				jn += 1
			elif l < 0.2:
				ssum += c
				sn += 1
		if jn == 0 or sn == 0:
			continue
		var shorts := ssum / sn
		var jl := _lum(jsum / jn)
		# Triangles in the band, and a coarse grid of where they are in the texture.
		var gw := w / CELL + 1
		var gh := h / CELL + 1
		var grid := PackedByteArray()
		grid.resize(gw * gh)
		var in_band := PackedByteArray()
		in_band.resize(idx.size() / 3)
		for t in range(0, idx.size() - 2, 3):
			var a := vs[idx[t]]
			var b := vs[idx[t + 1]]
			var c := vs[idx[t + 2]]
			if maxf(a.y, maxf(b.y, c.y)) < y_from - 0.01 or minf(a.y, minf(b.y, c.y)) > y_top \
					or absf(a.x) > 0.2 * height:
				continue
			in_band[t / 3] = 1
			var ua := uvs[idx[t]]
			var ub := uvs[idx[t + 1]]
			var uc := uvs[idx[t + 2]]
			var gx0 := clampi(int((minf(ua.x, minf(ub.x, uc.x)) * w - PAD) / CELL), 0, gw - 1)
			var gx1 := clampi(int((maxf(ua.x, maxf(ub.x, uc.x)) * w + PAD) / CELL), 0, gw - 1)
			var gy0 := clampi(int((minf(ua.y, minf(ub.y, uc.y)) * h - PAD) / CELL), 0, gh - 1)
			var gy1 := clampi(int((maxf(ua.y, maxf(ub.y, uc.y)) * h + PAD) / CELL), 0, gh - 1)
			for gy in range(gy0, gy1 + 1):
				for gx in range(gx0, gx1 + 1):
					grid[gy * gw + gx] = 1
		# Pass 0 marks every texel that lies inside a triangle near the band (and repaints the
		# band's own); pass 1 repaints the padding round the band's triangles, never a texel that
		# belongs to another triangle.
		var covered := PackedByteArray()
		covered.resize(w * h)
		var painted := 0
		for pass_i in 2:
			var pad := 0.0 if pass_i == 0 else PAD
			for t in range(0, idx.size() - 2, 3):
				var band_tri: bool = in_band[t / 3] != 0
				if pass_i == 1 and not band_tri:
					continue
				var pa := Vector2(uvs[idx[t]].x * w, uvs[idx[t]].y * h)
				var pb := Vector2(uvs[idx[t + 1]].x * w, uvs[idx[t + 1]].y * h)
				var pc := Vector2(uvs[idx[t + 2]].x * w, uvs[idx[t + 2]].y * h)
				var x0 := clampi(int(floor(minf(pa.x, minf(pb.x, pc.x)) - pad)), 0, w - 1)
				var x1 := clampi(int(ceil(maxf(pa.x, maxf(pb.x, pc.x)) + pad)), 0, w - 1)
				var y0 := clampi(int(floor(minf(pa.y, minf(pb.y, pc.y)) - pad)), 0, h - 1)
				var y1 := clampi(int(ceil(maxf(pa.y, maxf(pb.y, pc.y)) + pad)), 0, h - 1)
				if not band_tri:
					# Only worth marking where a band triangle's padding could reach.
					var near := false
					for gy in range(y0 / CELL, y1 / CELL + 1):
						for gx in range(x0 / CELL, x1 / CELL + 1):
							if grid[gy * gw + gx] != 0:
								near = true
								break
						if near:
							break
					if not near:
						continue
				var area2 := (pb - pa).cross(pc - pa)
				if absf(area2) < 1e-6:
					continue
				# Barycentric tolerance for `pad` texels outside each edge.
				var e0 := -pad * (pc - pb).length() / absf(area2)
				var e1 := -pad * (pa - pc).length() / absf(area2)
				var e2 := -pad * (pb - pa).length() / absf(area2)
				var a := vs[idx[t]]
				var b := vs[idx[t + 1]]
				var c := vs[idx[t + 2]]
				for py in range(y0, y1 + 1):
					for px in range(x0, x1 + 1):
						var p := Vector2(px + 0.5, py + 0.5)
						var l0 := (pb - p).cross(pc - p) / area2
						if l0 < e0:
							continue
						var l1 := (pc - p).cross(pa - p) / area2
						if l1 < e1:
							continue
						var l2 := 1.0 - l0 - l1
						if l2 < e2:
							continue
						var ti := py * w + px
						if covered[ti] != 0:
							continue
						covered[ti] = 1
						if not band_tri:
							continue
						var pos := a * l0 + b * l1 + c * l2
						if pos.y < y_from:
							continue
						var hy := _hem_y(hem, height, pos.x, pos.z - axis_z)
						if pos.y > hy + band + 0.004:
							continue
						var o := ti * 3
						var col := Vector3(data[o], data[o + 1], data[o + 2]) / 255.0
						var lum := _lum(col)
						if lum < 0.3:
							continue   # already shorts (or the zip)
						var shade := clampf(lum / jl, 0.55, 1.25)
						var res := col
						if band > 0.0:
							# 0 inside the hem band, 1 above it.
							res = (band_col * shade).lerp(col, _smooth01((pos.y - (hy + band - 0.002)) / 0.004))
						# 1 below the hem line, 0 above.
						res = res.lerp(shorts * shade, 1.0 - _smooth01((pos.y - (hy - 0.002)) / 0.004))
						data[o] = clampi(int(res.x * 255.0 + 0.5), 0, 255)
						data[o + 1] = clampi(int(res.y * 255.0 + 0.5), 0, 255)
						data[o + 2] = clampi(int(res.z * 255.0 + 0.5), 0, 255)
						painted += 1
		var out_img := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
		out_img.generate_mipmaps()
		mat.albedo_texture = ImageTexture.create_from_image(out_img)
		print("Rider kit: jersey hem repainted at %.3f (back) .. %.3f (front) m, %d texels" % [
			float(hem["back"]) * height, float(hem["front"]) * height, painted])

# --------------------------------------------------------------------------- skeleton transfer
# A rider model without a skeleton whose kit.json names a rigged donor ("rig_from": a model name in
# assets/models/rider, e.g. "cyclist_rigged") gets the donor's skeleton and skin weights. Both
# bodies must be in a T-pose facing the same way (Meshy's: +Z). Each is measured part by part
# (_body_profile: arm height and span, armpit, crotch, and per height the centre / half-width /
# centre z / half-depth of each leg and of the trunk and head); every vertex of the new body is
# mapped to the matching spot on the donor (_map_pt) and takes the blended weights of the donor's
# nearest skin points, and the donor's joints are mapped back into the new body. The result is a
# skinned scene that goes through _rig_from_scene like any rigged file (kit hem, hip weights ...).
const PROF_N := 200

static func _load_transferred(path: String, height: float, kit: Dictionary) -> Dictionary:
	var donor_path := find_model("rider", str(kit.get("rig_from", "")))
	if donor_path == "" or donor_path == path:
		return {}
	var fbx := donor_path.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.base_path = donor_path.get_base_dir()
	if doc.append_from_file(donor_path, state) != OK:
		return {}
	var dscene := doc.generate_scene(state)
	if dscene == null:
		return {}
	var out := _transfer_onto(path, dscene, height, kit)
	dscene.free()
	return out

static func _transfer_onto(path: String, dscene: Node, height: float, kit: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	# Donor: its skinned mesh in the rest pose (scene space), four influences per vertex.
	var dmi: MeshInstance3D = null
	var dsk: Skeleton3D = null
	for n in dscene.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.skin == null or m.mesh == null:
			continue
		var s := m.get_node_or_null(m.skeleton) as Skeleton3D
		if s == null:
			s = m.get_parent() as Skeleton3D
		if s != null and (dmi == null or CustomModels._tris(m.mesh) > CustomModels._tris(dmi.mesh)):
			dmi = m
			dsk = s
	if dmi == null:
		return {}
	var dgs := _node_global(dsk, dscene)
	var dskin := dmi.skin
	var bind_bone := PackedInt32Array()
	var bind_mat: Array = []
	for b in dskin.get_bind_count():
		var bi := dskin.get_bind_bone(b)
		if bi < 0:
			bi = dsk.find_bone(dskin.get_bind_name(b))
		bind_bone.append(maxi(bi, 0))
		bind_mat.append(dgs * dsk.get_bone_global_rest(maxi(bi, 0)) * dskin.get_bind_pose(b))
	var dv := PackedVector3Array()
	var db := PackedInt32Array()
	var dw := PackedFloat32Array()
	for si in dmi.mesh.get_surface_count():
		var arr := dmi.mesh.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones = arr[Mesh.ARRAY_BONES]
		var wts = arr[Mesh.ARRAY_WEIGHTS]
		if bones == null or wts == null or vs.is_empty():
			continue
		var per: int = bones.size() / vs.size()
		for q in vs.size():
			var acc := Vector3.ZERO
			var picked: Array = []
			for k in per:
				var w: float = wts[q * per + k]
				if w > 0.0:
					acc += ((bind_mat[int(bones[q * per + k])] as Transform3D) * vs[q]) * w
					picked.append([w, int(bones[q * per + k])])
			picked.sort_custom(func(x, y): return float(x[0]) > float(y[0]))
			dv.append(acc)
			for k in 4:
				db.append(int(picked[k][1]) if k < picked.size() else 0)
				dw.append(float(picked[k][0]) if k < picked.size() else 0.0)
	# The new body, as the game reads it.
	var src := _load_merged(path)
	if src == null or src.get_surface_count() == 0 or dv.is_empty():
		return {}
	# Both bodies normalised: height 1, feet on 0, centred in x and z.
	var da := AABB(dv[0], Vector3.ZERO)
	for v in dv:
		da = da.expand(v)
	var sa := src.get_aabb()
	var d_lo := Vector3(da.get_center().x, da.position.y, da.get_center().z)
	var s_lo := Vector3(sa.get_center().x, sa.position.y, sa.get_center().z)
	var d_h := maxf(da.size.y, 1e-4)
	var s_h := maxf(sa.size.y, 1e-4)
	var dn := PackedVector3Array()
	dn.resize(dv.size())
	for i in dv.size():
		dn[i] = (dv[i] - d_lo) / d_h
	var sv := PackedVector3Array()
	for si in src.get_surface_count():
		sv.append_array(src.surface_get_arrays(si)[Mesh.ARRAY_VERTEX])
	var sn := PackedVector3Array()
	sn.resize(sv.size())
	for i in sv.size():
		sn[i] = (sv[i] - s_lo) / s_h
	var dp := _body_profile(dn)
	# A coarse body is measured from points spread over its triangles: its vertices alone leave
	# most height bins with a few points each, and the widths come out far too small.
	var sp := _body_profile(_dense_cloud(src, s_lo, s_h))
	# VELOSCAPE_RIG_DEBUG=1 prints both bodies' measurements (pose_shots.py passes the environment on).
	if OS.get_environment("VELOSCAPE_RIG_DEBUG") != "":
		for pr in [["donor", dp], ["new", sp]]:
			var p: Dictionary = pr[1]
			print("RIGDBG %s crotch %.3f arm_y %.3f armpit %.3f tip %.3f arm_z %.3f" % [pr[0], p["crotch"], p["arm_y"], p["armpit"], p["tip"], p["arm_z"]])
			for y in [0.05, 0.15, 0.25, 0.35, 0.42, 0.46, 0.5, 0.52, 0.55, 0.58, 0.62, 0.66, 0.7, 0.74, 0.78, 0.82, 0.86, 0.9, 0.95]:
				var t := _prof_at(p, 2, y)
				var l := _prof_at(p, 0, y)
				print("RIGDBG %s y %.2f trunk cx %.3f hw %.3f cz %.3f hd %.3f | leg+ cx %.3f hw %.3f cz %.3f hd %.3f" % [pr[0], y, t.x, t.y, t.z, t.w, l.x, l.y, l.z, l.w])
	# Donor skin points in a grid (every second one is plenty), for the nearest-point lookups.
	const CELL := 0.01
	var grid := {}
	for i in range(0, dn.size(), 2):
		var c := Vector3i(floori(dn[i].x / CELL), floori(dn[i].y / CELL), floori(dn[i].z / CELL))
		if not grid.has(c):
			grid[c] = []
		(grid[c] as Array).append(i)
	# Weights of every new vertex: the donor's four nearest points at the mapped spot, blended.
	var nb := PackedInt32Array()
	var nw := PackedFloat32Array()
	nb.resize(sv.size() * 4)
	nw.resize(sv.size() * 4)
	for q in sv.size():
		var p := _map_pt(sn[q], sp, dp)
		var cc := Vector3i(floori(p.x / CELL), floori(p.y / CELL), floori(p.z / CELL))
		var near: Array = []    # [d2, index], the four nearest
		for r in [1, 3]:
			near.clear()
			for gx in range(cc.x - r, cc.x + r + 1):
				for gy in range(cc.y - r, cc.y + r + 1):
					for gz in range(cc.z - r, cc.z + r + 1):
						var cell = grid.get(Vector3i(gx, gy, gz))
						if cell == null:
							continue
						for i in cell:
							var d2 := p.distance_squared_to(dn[i])
							if near.size() < 4:
								near.append([d2, i])
								near.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
							elif d2 < float(near[3][0]):
								near[3] = [d2, i]
								near.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
			if near.size() >= 4:
				break
		var acc := {}
		for e in near:
			var wp := 1.0 / (sqrt(float(e[0])) + 0.004)
			var i: int = e[1]
			for k in 4:
				var w := dw[i * 4 + k]
				if w > 0.0:
					acc[db[i * 4 + k]] = float(acc.get(db[i * 4 + k], 0.0)) + w * wp
		var keys := acc.keys()
		keys.sort_custom(func(x, y): return float(acc[x]) > float(acc[y]))
		var tot := 0.0
		for k in mini(4, keys.size()):
			tot += float(acc[keys[k]])
		for k in 4:
			if k < keys.size() and tot > 0.0:
				nb[q * 4 + k] = int(keys[k])
				nw[q * 4 + k] = float(acc[keys[k]]) / tot
			else:
				nb[q * 4 + k] = 0
				nw[q * 4 + k] = 1.0 if (k == 0 and tot <= 0.0) else 0.0
	# The donor's skeleton with its joints moved into the new body (rest rotations identity, skin
	# binds = the inverse rest, so the new mesh is already in its bind pose).
	var root := Node3D.new()
	var nsk := Skeleton3D.new()
	root.add_child(nsk)
	var ng: Array = []
	for i in dsk.get_bone_count():
		var gd: Vector3 = dgs * dsk.get_bone_global_rest(i).origin
		ng.append(_map_pt((gd - d_lo) / d_h, dp, sp) * s_h + s_lo)
		nsk.add_bone(dsk.get_bone_name(i))
	for i in dsk.get_bone_count():
		var pi := dsk.get_bone_parent(i)
		nsk.set_bone_parent(i, pi)
		var o: Vector3 = (ng[i] as Vector3) - ((ng[pi] as Vector3) if pi >= 0 else Vector3.ZERO)
		nsk.set_bone_rest(i, Transform3D(Basis(), o))
	var nskin := Skin.new()
	for b in bind_bone.size():
		nskin.add_bind(bind_bone[b], Transform3D(Basis(), -(ng[bind_bone[b]] as Vector3)))
	var mesh := ArrayMesh.new()
	var off := 0
	for si in src.get_surface_count():
		var arr := src.surface_get_arrays(si)
		var n: int = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		arr[Mesh.ARRAY_BONES] = nb.slice(off * 4, (off + n) * 4)
		arr[Mesh.ARRAY_WEIGHTS] = nw.slice(off * 4, (off + n) * 4)
		off += n
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mat := src.surface_get_material(si)
		# The texture can be a PNG beside the model under the model's own name.
		if not (mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture != null):
			var png := path.get_basename() + ".png"
			if FileAccess.file_exists(png):
				var img := Image.load_from_file(png)
				if img != null:
					var sm := StandardMaterial3D.new()
					sm.albedo_texture = ImageTexture.create_from_image(img)
					mat = sm
		mesh.surface_set_material(si, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.skin = nskin
	nsk.add_child(mi)
	mi.skeleton = NodePath("..")
	print("Rider rig: skeleton and weights transferred from %s onto %s (%d vertices, %d ms)" % [
		dmi.name, path.get_file(), sv.size(), Time.get_ticks_msec() - t0])
	var out := _rig_from_scene(root, height, kit)
	root.free()
	return out

## Shape of a T-posed body in normalised coordinates (height 1, feet on 0, centred): arm height,
## arm centre depth, span, armpit and crotch, and per height bin the centre x / half-width /
## centre z / half-depth of each leg (below the crotch; channel 0 = +x, 1 = -x) and of the trunk
## and head (channel 2, above it).
static func _body_profile(vs: PackedVector3Array) -> Dictionary:
	var arm_ys := PackedFloat32Array()
	var arm_zs := PackedFloat32Array()
	var tip := 0.0
	for v in vs:
		var ax := absf(v.x)
		tip = maxf(tip, ax)
		if ax > 0.3:
			arm_ys.append(v.y)
			arm_zs.append(v.z)
	var arm_y := _median(arm_ys, 0.8)
	var arm_z := _median(arm_zs, 0.0)
	var armpit := 0.05
	var crotch := 0.6
	for v in vs:
		var ax := absf(v.x)
		if v.y > arm_y - 0.12 and v.y < arm_y - 0.07 and ax < 0.25:
			armpit = maxf(armpit, ax)
		if ax < 0.006 and v.y > 0.3 and v.y < crotch:
			crotch = v.y
	var mnx := PackedFloat32Array()
	var mxx := PackedFloat32Array()
	var mnz := PackedFloat32Array()
	var mxz := PackedFloat32Array()
	mnx.resize(3 * PROF_N)
	mxx.resize(3 * PROF_N)
	mnz.resize(3 * PROF_N)
	mxz.resize(3 * PROF_N)
	mnx.fill(1e9)
	mxx.fill(-1e9)
	mnz.fill(1e9)
	mxz.fill(-1e9)
	for v in vs:
		var ax := absf(v.x)
		var ch := -1
		if v.y < crotch:
			if ax < 0.3:
				ch = 0 if v.x >= 0.0 else 1
		elif ax <= (armpit if absf(v.y - arm_y) < 0.08 else 0.3):
			ch = 2
		if ch < 0:
			continue
		var o := ch * PROF_N + clampi(int(v.y * PROF_N), 0, PROF_N - 1)
		mnx[o] = minf(mnx[o], v.x)
		mxx[o] = maxf(mxx[o], v.x)
		mnz[o] = minf(mnz[o], v.z)
		mxz[o] = maxf(mxz[o], v.z)
	# Per channel and bin: Vector4(centre x, half-width, centre z, half-depth); empty bins take the
	# nearest filled one.
	var prof: Array = []
	for ch in 3:
		var row: Array = []
		row.resize(PROF_N)
		for b in PROF_N:
			var o := ch * PROF_N + b
			if mxx[o] > -1e8:
				row[b] = Vector4((mnx[o] + mxx[o]) * 0.5, maxf((mxx[o] - mnx[o]) * 0.5, 0.004),
					(mnz[o] + mxz[o]) * 0.5, maxf((mxz[o] - mnz[o]) * 0.5, 0.004))
		var last = null
		for b in PROF_N:
			if row[b] != null:
				last = row[b]
			elif last != null:
				row[b] = last
		last = null
		for b in range(PROF_N - 1, -1, -1):
			if row[b] != null:
				last = row[b]
			elif last != null:
				row[b] = last
		for b in PROF_N:
			if row[b] == null:
				row[b] = Vector4(0, 0.05, 0, 0.05)
		# Light smoothing over +-2 bins (1 cm): the outline of a body, not of single vertices.
		var sm: Array = []
		sm.resize(PROF_N)
		for b in PROF_N:
			var acc := Vector4.ZERO
			var cnt := 0
			for k in range(maxi(b - 2, 0), mini(b + 3, PROF_N)):
				acc += row[k]
				cnt += 1
			sm[b] = acc / cnt
		prof.append(sm)
	return {"arm_y": arm_y, "arm_z": arm_z, "tip": tip, "armpit": armpit, "crotch": crotch, "prof": prof}

## Points spread over every triangle of a mesh (about every 0.004 of the body's height),
## normalised like the body: (v - lo) / h.
static func _dense_cloud(m: ArrayMesh, lo: Vector3, h: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for si in m.get_surface_count():
		var arr := m.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.is_empty():
			idx.resize(vs.size())
			for q in vs.size():
				idx[q] = q
		for t in range(0, idx.size() - 2, 3):
			var a := (vs[idx[t]] - lo) / h
			var b := (vs[idx[t + 1]] - lo) / h
			var c := (vs[idx[t + 2]] - lo) / h
			var l := maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a)))
			var n := clampi(int(ceil(l / 0.004)), 1, 16)
			for i in n + 1:
				for j in n + 1 - i:
					out.append(a + (b - a) * (float(i) / n) + (c - a) * (float(j) / n))
	return out

static func _prof_at(p: Dictionary, ch: int, y: float) -> Vector4:
	var row: Array = (p["prof"] as Array)[ch]
	var f := clampf(y * PROF_N - 0.5, 0.0, PROF_N - 1.0)
	var i := mini(int(f), PROF_N - 2)
	return (row[i] as Vector4).lerp(row[i + 1], f - i)

## A point of body a (normalised) to the matching point of body b, region by region: arms by their
## span from the armpit, legs by height up to the crotch and offset from the leg's own centre line,
## trunk and head by height (crotch -> arm line -> crown) and offset from the trunk's centre.
static func _map_pt(v: Vector3, a: Dictionary, b: Dictionary) -> Vector3:
	var ax := absf(v.x)
	var sgn := 1.0 if v.x >= 0.0 else -1.0
	var a_arm: float = a["arm_y"]
	var b_arm: float = b["arm_y"]
	var a_cr: float = a["crotch"]
	var b_cr: float = b["crotch"]
	if v.y > a_cr and ax > float(a["armpit"]) and absf(v.y - a_arm) < 0.1:
		var u := (ax - float(a["armpit"])) / maxf(float(a["tip"]) - float(a["armpit"]), 1e-4)
		return Vector3(sgn * (float(b["armpit"]) + u * (float(b["tip"]) - float(b["armpit"]))),
			b_arm + (v.y - a_arm), float(b["arm_z"]) + (v.z - float(a["arm_z"])))
	var ch := 2
	var yb: float
	if v.y < a_cr:
		ch = 0 if v.x >= 0.0 else 1
		yb = v.y * b_cr / maxf(a_cr, 1e-4)
	elif v.y <= a_arm:
		yb = b_cr + (v.y - a_cr) * (b_arm - b_cr) / maxf(a_arm - a_cr, 1e-4)
	else:
		yb = b_arm + (v.y - a_arm) * (1.0 - b_arm) / maxf(1.0 - a_arm, 1e-4)
	var pa := _prof_at(a, ch, v.y)
	var pb := _prof_at(b, ch, yb)
	return Vector3(pb.x + (v.x - pa.x) * pb.y / pa.y, yb, pb.z + (v.z - pa.z) * pb.w / pa.w)

## Where the kit and skin are in the body's colour texture, for recolouring them in the game (Garage:
## jersey, helmet, bib shorts, shoes, skin). Two masks at half the texture's resolution:
##   kit  RGBA8: R = jersey, G = helmet, B = bib shorts, A = shoes
##   skin L8
## A texel counts for a part when its colour fits and it lies on one of that part's triangles:
##   jersey   light, unsaturated (white / cream kit), on the torso, collar and sleeves (rest-pose
##            height 0.50-0.89 H)
##   helmet   light, unsaturated, on the top of the head (above 0.915 H)
##   shoes    light, unsaturated, on a triangle the foot bones carry (the black soles stay)
##   shorts   dark, unsaturated, between the knees and the waist (0.34-0.68 H; the jersey's lower
##            part repainted as shorts by the kit hem is dark too by now)
##   skin     skin-coloured (warm hue, some saturation, not too dark: hair stays) anywhere but the shoes
## Also each part's mean colour (linear) as the reference for keeping the texture's shading.
## foot: the flat bone indices of the two feet (shoe triangles), or empty.
static func _kit_mask(mesh: ArrayMesh, height: float, foot: Array = []) -> Dictionary:
	if mesh.get_surface_count() == 0:
		return {}
	var mat := mesh.surface_get_material(0) as BaseMaterial3D
	if mat == null or mat.albedo_texture == null:
		return {}
	var img := mat.albedo_texture.get_image()
	if img == null:
		return {}
	if img.is_compressed():
		img.decompress()
	img = img.duplicate()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var mw := maxi(w / 2, 1)
	var mh := maxi(h / 2, 1)
	var mask := PackedByteArray()
	mask.resize(mw * mh * 4)
	var smask := PackedByteArray()
	smask.resize(mw * mh)
	var sums := [0.0, 0.0, 0.0, 0.0]
	var counts := [0, 0, 0, 0, 0]
	var skin_sum := Vector3.ZERO
	var arr := mesh.surface_get_arrays(0)
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var bones = arr[Mesh.ARRAY_BONES]
	var wts = arr[Mesh.ARRAY_WEIGHTS]
	var per: int = bones.size() / vs.size() if bones != null and wts != null and vs.size() > 0 else 0
	# How much of each vertex the feet carry.
	var foot_w := PackedFloat32Array()
	foot_w.resize(vs.size())
	if per > 0 and not foot.is_empty():
		for q in vs.size():
			var f := 0.0
			for k in per:
				if foot.has(int(bones[q * per + k])):
					f += float(wts[q * per + k])
			foot_w[q] = f
	const PAD := 1.5
	for t in range(0, idx.size() - 2, 3):
		var cy := (vs[idx[t]].y + vs[idx[t + 1]].y + vs[idx[t + 2]].y) / 3.0
		var shoe := (foot_w[idx[t]] + foot_w[idx[t + 1]] + foot_w[idx[t + 2]]) / 3.0 > 0.5
		# Which light part this triangle can hold (0 jersey, 1 helmet, 3 shoe; -1 none) and whether
		# it can hold shorts.
		var light := -1
		if shoe:
			light = 3
		elif cy > 0.50 * height and cy < 0.89 * height:
			light = 0
		elif cy > 0.915 * height:
			light = 1
		var shorts := not shoe and cy > 0.34 * height and cy < 0.68 * height
		var pa := Vector2(uvs[idx[t]].x * mw, uvs[idx[t]].y * mh)
		var pb := Vector2(uvs[idx[t + 1]].x * mw, uvs[idx[t + 1]].y * mh)
		var pc := Vector2(uvs[idx[t + 2]].x * mw, uvs[idx[t + 2]].y * mh)
		var area2 := (pb - pa).cross(pc - pa)
		if absf(area2) < 1e-6:
			continue
		var e0 := -PAD * (pc - pb).length() / absf(area2)
		var e1 := -PAD * (pa - pc).length() / absf(area2)
		var e2 := -PAD * (pb - pa).length() / absf(area2)
		var x0 := clampi(int(floor(minf(pa.x, minf(pb.x, pc.x)) - PAD)), 0, mw - 1)
		var x1 := clampi(int(ceil(maxf(pa.x, maxf(pb.x, pc.x)) + PAD)), 0, mw - 1)
		var y0 := clampi(int(floor(minf(pa.y, minf(pb.y, pc.y)) - PAD)), 0, mh - 1)
		var y1 := clampi(int(ceil(maxf(pa.y, maxf(pb.y, pc.y)) + PAD)), 0, mh - 1)
		for py in range(y0, y1 + 1):
			for px in range(x0, x1 + 1):
				var p := Vector2(px + 0.5, py + 0.5)
				var l0 := (pb - p).cross(pc - p) / area2
				if l0 < e0:
					continue
				var l1 := (pc - p).cross(pa - p) / area2
				if l1 < e1 or 1.0 - l0 - l1 < e2:
					continue
				# Colour of the matching full-resolution texel.
				var o := (mini(py * 2, h - 1) * w + mini(px * 2, w - 1)) * 3
				var r := data[o] / 255.0
				var g := data[o + 1] / 255.0
				var b := data[o + 2] / 255.0
				var mx := maxf(r, maxf(g, b))
				var mn := minf(r, minf(g, b))
				var sat := (mx - mn) / maxf(mx, 1e-4)
				var lum := 0.2126 * r + 0.7152 * g + 0.0722 * b
				var lin := Vector3(pow(r, 2.2), pow(g, 2.2), pow(b, 2.2))
				var llum := 0.2126 * lin.x + 0.7152 * lin.y + 0.0722 * lin.z
				var mi := py * mw + px
				var ch := -1
				if light >= 0 and lum >= 0.42 and sat <= 0.28:
					ch = light
				elif shorts and lum < 0.2 and sat < 0.35:
					ch = 2
				if ch >= 0:
					if mask[mi * 4 + ch] == 0:
						mask[mi * 4 + ch] = 255
						sums[ch] += llum
						counts[ch] += 1
					continue
				# Skin: warm (red >= green >= blue, hue under ~50 deg), some saturation, not dark.
				if not shoe and smask[mi] == 0 and r >= g and g >= b and sat > 0.18 and sat < 0.8 \
						and lum > 0.22 and (g - b) <= 0.9 * (r - b) + 0.02:
					smask[mi] = 255
					skin_sum += lin
					counts[4] += 1
	var kit_img := Image.create_from_data(mw, mh, false, Image.FORMAT_RGBA8, mask)
	var skin_img := Image.create_from_data(mw, mh, false, Image.FORMAT_L8, smask)
	print("Rider kit: mask texels jersey %d, helmet %d, shorts %d, shoes %d, skin %d (%d x %d)" % [
		counts[0], counts[1], counts[2], counts[3], counts[4], mw, mh])
	return {"img": kit_img, "skin_img": skin_img,
		"jersey_ref": sums[0] / maxf(counts[0], 1), "helmet_ref": sums[1] / maxf(counts[1], 1),
		"shorts_ref": sums[2] / maxf(counts[2], 1), "shoe_ref": sums[3] / maxf(counts[3], 1),
		"skin_ref": skin_sum / maxf(counts[4], 1) if counts[4] > 0 else Vector3(0.6, 0.35, 0.22)}

static func _rig_from_scene(scene: Node, height: float, kit: Dictionary = {}) -> Dictionary:
	var mi: MeshInstance3D = null
	var sk: Skeleton3D = null
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.skin == null or m.mesh == null:
			continue
		var s := m.get_node_or_null(m.skeleton) as Skeleton3D
		if s == null:
			s = m.get_parent() as Skeleton3D
		if s != null and (mi == null or CustomModels._tris(m.mesh) > CustomModels._tris(mi.mesh)):
			mi = m
			sk = s
	if mi == null or _rig_find(sk, "Hips") < 0 or _rig_find(sk, "LeftUpLeg") < 0 or _rig_find(sk, "LeftArm") < 0:
		return {}
	var gs := _node_global(sk, scene)
	# Every skinned mesh on that skeleton, for a model whose kit.json says so ("all_meshes": a rider
	# that comes as separate kit pieces; each becomes a surface named after its node); else only the
	# biggest one.
	var pieces: Array = [mi]
	if kit.get("all_meshes", false):
		pieces = []
		for n in scene.find_children("*", "MeshInstance3D", true, false):
			var m := n as MeshInstance3D
			if m.skin == null or m.mesh == null:
				continue
			var s := m.get_node_or_null(m.skeleton) as Skeleton3D
			if s == null:
				s = m.get_parent() as Skeleton3D
			# (kit.json "hide": pieces that are only for when another piece is taken off)
			if s == sk and not (str(m.name) in (kit.get("hide", []) as Array)):
				pieces.append(m)
	var nb := 0
	# Rest-pose vertices in the scene's space, surface by surface.
	var surfs: Array = []
	var lo := Vector3(1e9, 1e9, 1e9)
	var hi := -lo
	for piece in pieces:
		var pm := piece as MeshInstance3D
		var skin := pm.skin
		# Each skin bind: its rest matrix (identity when the mesh is modelled in the rest pose, as usual)
		# and the flat bone it drives (the bone itself or its nearest ancestor we pose).
		var pnb := skin.get_bind_count()
		nb = maxi(nb, pnb)
		var bind_flat := PackedInt32Array()
		bind_flat.resize(pnb)
		var bind_mat: Array = []
		var baked := true
		for b in pnb:
			var bi := skin.get_bind_bone(b)
			if bi < 0:
				bi = sk.find_bone(skin.get_bind_name(b))
			var m := gs * sk.get_bone_global_rest(maxi(bi, 0)) * skin.get_bind_pose(b)
			bind_mat.append(m)
			if not m.is_equal_approx(Transform3D.IDENTITY):
				baked = false
			var fi := -1
			var cur := bi
			while cur >= 0 and fi < 0:
				fi = RIG_BONES.find(_rig_bone_for(sk.get_bone_name(cur)))
				cur = sk.get_bone_parent(cur)
			bind_flat[b] = maxi(fi, 0)
		for si in pm.mesh.get_surface_count():
			if pm.mesh.surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arr := pm.mesh.surface_get_arrays(si)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var tg: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
			var bones = arr[Mesh.ARRAY_BONES]
			var wts = arr[Mesh.ARRAY_WEIGHTS]
			if bones == null or wts == null or vs.is_empty():
				continue
			var per: int = bones.size() / vs.size()
			var pv := PackedVector3Array()
			var pn := PackedVector3Array()
			pv.resize(vs.size())
			pn.resize(ns.size())
			for q in vs.size():
				var p := vs[q]
				var nrm: Vector3 = ns[q] if q < ns.size() else Vector3.UP
				if not baked:
					var acc := Vector3.ZERO
					var nacc := Vector3.ZERO
					for k in per:
						var w: float = wts[q * per + k]
						if w > 0.0:
							var bm: Transform3D = bind_mat[int(bones[q * per + k])]
							acc += (bm * p) * w
							nacc += (bm.basis * nrm) * w
					p = acc
					nrm = nacc.normalized()
				pv[q] = p
				if q < ns.size():
					pn[q] = nrm
				lo = lo.min(p)
				hi = hi.max(p)
			var mat: Material = pm.get_active_material(si)
			if mat == null:
				mat = pm.mesh.surface_get_material(si)
			surfs.append({"v": pv, "n": pn, "t": tg, "uv": arr[Mesh.ARRAY_TEX_UV], "idx": arr[Mesh.ARRAY_INDEX],
				"bones": bones, "wts": wts, "per": per, "mat": mat, "flat": bind_flat, "name": str(pm.name)})
	if surfs.is_empty():
		return {}
	# A jersey cut shorter at the back (kit.json "jersey_cut"), with what it uncovers brought in.
	if kit.has("jersey_cut"):
		var hips_at: Vector3 = gs * sk.get_bone_global_rest(_rig_find(sk, "Hips")).origin
		_cut_jersey(surfs, kit["jersey_cut"], float(kit.get("model_height", (hi.y - lo.y) / 1.025)), hips_at)
	if kit.has("drop_bands"):
		_drop_bands(surfs, kit["drop_bands"], float(kit.get("model_height", (hi.y - lo.y) / 1.025)))
	if kit.has("wrap"):
		_wrap_to_skin(surfs, kit["wrap"])
	if kit.has("sprite"):
		_sprite_bake(surfs, kit["sprite"], sk, gs, float(kit.get("model_height", (hi.y - lo.y) / 1.025)), kit)
	# Placement into the rider's rest frame: turned to face -Z, feet on y = 0, centred, the rider's
	# height plus a helmet (the same as the unrigged body).
	var c := (lo + hi) * 0.5
	var sc_k := height * 1.025 / maxf(hi.y - lo.y, 0.001)
	var turn := Basis(Vector3.UP, PI)
	var xf := Transform3D(turn.scaled(Vector3.ONE * sc_k), Vector3.ZERO) * Transform3D(Basis(), Vector3(-c.x, -lo.y, -c.z))
	if kit.has("model_height"):
		# A model that brings clips keeps its own origin and its true scale (kit.json "model_height" =
		# its barefoot height as modelled): the clips are posed about that origin, on a bike of that size.
		sc_k = height / maxf(float(kit["model_height"]), 0.5)
		xf = Transform3D(turn.scaled(Vector3.ONE * sc_k), Vector3.ZERO)
	var keep_weights: bool = kit.get("keep_weights", false)
	# Kit design (kit.json): where the jersey ends, and the legs' pull on the skin fading out below it.
	var hem: Dictionary = kit.get("jersey_hem", {})
	var has_hem := hem.has("back") and hem.has("front")
	var axis_z: float = (xf * (gs * sk.get_bone_global_rest(_rig_find(sk, "Hips")).origin)).z
	var legs_from: float = float(hem.get("legs_from", 0.556)) * height
	var th_r := RIG_BONES.find("thigh_r")
	var th_l := RIG_BONES.find("thigh_l")
	var hh_r := RIG_BONES.find("hiph_r")
	var hh_l := RIG_BONES.find("hiph_l")
	# A rigid head (kit.json "rigid_head": {"chin": [y, z], "nape": [y, z], "blend": m}; metres at the model's
	# height, from the Head joint, z < 0 in front). Clive's rig has its Head joint at nose height, so his whole face
	# hung half on the neck: leaning forward with the head up dragged the jaw back and flattened the profile, and
	# the glasses (fixed to the head bone) no longer sat on the nose. Everything above the line from under the chin
	# to the nape now follows the head bone alone; below it the model's own weights return over "blend".
	var rh: Dictionary = kit.get("rigid_head", {})
	var rh_on := rh.has("chin") and rh.has("nape") and _rig_find(sk, "Head") >= 0
	var rh_head := RIG_BONES.find("head")
	var rh_neck := RIG_BONES.find("neck")
	var rh_a := Vector2.ZERO
	var rh_slope := 0.0
	var rh_blend := 0.05
	var rh_n := 0
	if rh_on:
		var rh_hp: Vector3 = xf * (gs * sk.get_bone_global_rest(_rig_find(sk, "Head")).origin)
		var rh_c: Array = rh["chin"]
		var rh_b: Array = rh["nape"]
		rh_a = Vector2(rh_hp.y + float(rh_c[0]) * sc_k, rh_hp.z + float(rh_c[1]) * sc_k)
		var rh_e := Vector2(rh_hp.y + float(rh_b[0]) * sc_k, rh_hp.z + float(rh_b[1]) * sc_k)
		rh_slope = (rh_e.x - rh_a.x) / maxf(rh_e.y - rh_a.y, 0.01)
		rh_blend = maxf(float(rh.get("blend", 0.05)) * sc_k, 0.005)
	var placed := ArrayMesh.new()
	var mats: Array = []
	var surf_names: Array = []
	for sd in surfs:
		var pv: PackedVector3Array = sd["v"]
		var pn: PackedVector3Array = sd["n"]
		var tg: PackedFloat32Array = sd["t"]
		var per: int = sd["per"]
		var bones = sd["bones"]
		var wts = sd["wts"]
		var bind_flat: PackedInt32Array = sd["flat"]
		var nv := pv.size()
		var ob := PackedInt32Array()
		var ow := PackedFloat32Array()
		ob.resize(nv * 4)
		ow.resize(nv * 4)
		for q in nv:
			pv[q] = xf * pv[q]
			if q < pn.size():
				pn[q] = turn * pn[q]
			if tg.size() == nv * 4:
				var tv := turn * Vector3(tg[q * 4], tg[q * 4 + 1], tg[q * 4 + 2])
				tg[q * 4] = tv.x
				tg[q * 4 + 1] = tv.y
				tg[q * 4 + 2] = tv.z
			# Weights onto the flat bones: merge influences that land on the same bone (foot + toe),
			# keep the four largest, normalise.
			var fb: Array = []
			var fw: Array = []
			for k in per:
				var w: float = wts[q * per + k]
				if w <= 0.0:
					continue
				var f: int = bind_flat[int(bones[q * per + k])]
				var at := fb.find(f)
				if at >= 0:
					fw[at] = float(fw[at]) + w
				else:
					fb.append(f)
					fw.append(w)
			var total := 0.0
			for k in 4:
				var best := -1
				for m in fb.size():
					if best < 0 or float(fw[m]) > float(fw[best]):
						best = m
				if best >= 0 and float(fw[best]) > 0.0:
					ob[q * 4 + k] = int(fb[best])
					ow[q * 4 + k] = float(fw[best])
					total += float(fw[best])
					fw[best] = -1.0
				else:
					ob[q * 4 + k] = 0
					ow[q * 4 + k] = 0.0
			if total > 0.0:
				for k in 4:
					ow[q * 4 + k] /= total
			else:
				ow[q * 4] = 1.0
			# Hips. Two changes to the weights of any vertex a thigh bone pulls on:
			# (1) The thighs let go of the skin towards the jersey hem (an auto-rig spreads them up
			#     to the waist, which drags the bottom of the jersey up and down with every pedal
			#     stroke): full pull at legs_from, none from 1 cm below the hem (1 - t^2: gentle at
			#     first, so the seat still follows the leg). What they give up goes to the vertex's
			#     other bones in proportion (to the pelvis if it has none).
			# (2) The blend between a thigh and the rest of the body goes THROUGH the half-way hip
			#     bone (half the thigh's turn about the hip joint): rest -> half-way -> thigh. Each
			#     step then spans half the bend, so a raised thigh doesn't fold or pinch the seat.
			var wr := 0.0
			var wl := 0.0
			for k in 4:
				if ob[q * 4 + k] == th_r:
					wr += ow[q * 4 + k]
				elif ob[q * 4 + k] == th_l:
					wl += ow[q * 4 + k]
			# (a model whose hip weights were tuned by hand keeps them: kit.json "keep_weights")
			if wr + wl > 0.0 and not keep_weights:
				var w_before := wr + wl
				if has_hem and pv[q].y > legs_from:
					var hy := _hem_y(hem, height, pv[q].x, pv[q].z - axis_z)
					var tt := clampf((pv[q].y - legs_from) / maxf(hy - 0.01 - legs_from, 0.01), 0.0, 1.0)
					wr *= 1.0 - tt * tt
					wl *= 1.0 - tt * tt
				# The vertex's other bones: the trunk side (pelvis, spine ...: the half-way blend is
				# with these) and the lower leg (shin, foot: left exactly as they are, the knee is
				# not the hip's business).
				var nb_: Array = []
				var nw_: Array = []
				var up_at: Array = []    # which entries of nb_ / nw_ are trunk bones
				var up_sum := 0.0
				for k in 4:
					var bi := ob[q * 4 + k]
					if bi == th_r or bi == th_l or ow[q * 4 + k] <= 0.0:
						continue
					nb_.append(bi)
					nw_.append(ow[q * 4 + k])
					if bi < th_r:   # RIG_BONES lists the trunk and arms before the legs
						up_at.append(nb_.size() - 1)
						up_sum += ow[q * 4 + k]
				var t_sum := wr + wl
				var up_new := up_sum + (w_before - t_sum)   # the trunk takes what the thighs let go
				var up_final := maxf(up_new - t_sum, 0.0)
				if up_sum > 1e-5:
					for m in up_at:
						nw_[m] = float(nw_[m]) * up_final / up_sum
				elif up_final > 0.0:
					nb_.append(0)   # pelvis
					nw_.append(up_final)
				if t_sum > 1e-6:
					var f := minf(up_new / t_sum, 1.0)   # share of each thigh that goes half way
					for side in [[th_r, hh_r, wr], [th_l, hh_l, wl]]:
						var w_side: float = side[2]
						if w_side <= 0.0:
							continue
						if f > 0.0:
							nb_.append(side[1])
							nw_.append(2.0 * f * w_side)
						if f < 1.0:
							nb_.append(side[0])
							nw_.append(w_side * (1.0 - f))
				var got := 0.0
				for k in 4:
					var best := -1
					for m in nb_.size():
						if float(nw_[m]) > 0.0 and (best < 0 or float(nw_[m]) > float(nw_[best])):
							best = m
					if best >= 0:
						ob[q * 4 + k] = int(nb_[best])
						ow[q * 4 + k] = float(nw_[best])
						got += float(nw_[best])
						nw_[best] = -1.0
					else:
						ob[q * 4 + k] = 0
						ow[q * 4 + k] = 0.0
				if got > 1e-6:
					for k in 4:
						ow[q * 4 + k] /= got
			if rh_on:
				var rh_t := smoothstep(-rh_blend, 0.0, pv[q].y - (rh_a.x + rh_slope * (pv[q].z - rh_a.y)))
				if rh_t > 0.0:
					var rh_w := 0.0       # what the head and the neck hold of this vertex now
					var rh_at := -1
					var rh_least := 0
					for k in 4:
						if ob[q * 4 + k] == rh_head and ow[q * 4 + k] > 0.0:
							rh_at = k
						if ob[q * 4 + k] == rh_head or ob[q * 4 + k] == rh_neck:
							rh_w += ow[q * 4 + k]
						if ow[q * 4 + k] < ow[q * 4 + rh_least]:
							rh_least = k
					if rh_w > 0.5:        # (a hand held up by the head is not the head)
						if rh_at < 0:
							rh_at = rh_least
							ob[q * 4 + rh_at] = rh_head
							ow[q * 4 + rh_at] = 0.0
						var rh_sum := 0.0
						for k in 4:
							if k != rh_at:
								ow[q * 4 + k] *= 1.0 - rh_t
								rh_sum += ow[q * 4 + k]
						ow[q * 4 + rh_at] = 1.0 - rh_sum
						rh_n += 1
		var na := []
		na.resize(Mesh.ARRAY_MAX)
		na[Mesh.ARRAY_VERTEX] = pv
		if pn.size() == nv:
			na[Mesh.ARRAY_NORMAL] = pn
		if tg.size() == nv * 4:
			na[Mesh.ARRAY_TANGENT] = tg
		na[Mesh.ARRAY_TEX_UV] = sd["uv"]
		if sd.has("col"):
			na[Mesh.ARRAY_COLOR] = sd["col"]   # (HD-2D: the sprite codes; no material uses COLOR otherwise)
		na[Mesh.ARRAY_BONES] = ob
		na[Mesh.ARRAY_WEIGHTS] = ow
		na[Mesh.ARRAY_INDEX] = sd["idx"]
		placed.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, na)
		mats.append(sd["mat"])
		surf_names.append(sd["name"])
	if rh_on:
		print("Rigid head: %d vertices above the chin-to-nape line follow the head bone alone" % rh_n)
	for i in placed.get_surface_count():
		placed.surface_set_material(i, mats[i])
	# Game-ready detail (the simplifier only re-indexes, so every vertex keeps its weights), then
	# only the vertices still used. A model already at game detail is kept as it is ("keep_mesh").
	var keep_mesh: bool = kit.get("keep_mesh", false)
	var slim: ArrayMesh = placed if keep_mesh else CustomModels._simplify(placed, BODY_TRIS)
	var mesh := ArrayMesh.new()
	var toe_z := {1.0: 0.0, -1.0: 0.0}
	var heel_z := {1.0: 0.0, -1.0: 0.0}
	var tex_cap: int = int(kit.get("texture_px", BODY_TEX))
	for i in slim.get_surface_count():
		var arrs := _compact_arrays(slim.surface_get_arrays(i))
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _material_rig(slim.surface_get_material(i), tex_cap,
			arrs[Mesh.ARRAY_TANGENT] != null, kit.has("pieces"), int(kit.get("normal_px", tex_cap))))
		# Kit pieces: the surface carries its mesh's name, which is how rider.gd finds the jersey, the
		# helmet ... to recolour them.
		if kit.has("pieces") and i < surf_names.size() and slim.get_surface_count() == surf_names.size():
			mesh.surface_set_name(mesh.get_surface_count() - 1, str(surf_names[i]))
		for v in (arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			if v.y < 0.07 * height:
				var sd := 1.0 if v.x > 0.0 else -1.0
				toe_z[sd] = minf(toe_z[sd], v.z)
				heel_z[sd] = maxf(heel_z[sd], v.z)
	if has_hem:
		_repaint_kit(mesh, hem, height, axis_z)
	# Joints: the skeleton's own rest positions, in the same frame.
	var P := func(suffix: String) -> Vector3:
		var bi := _rig_find(sk, suffix)
		return xf * (gs * sk.get_bone_global_rest(bi).origin) if bi >= 0 else Vector3.ZERO
	var rest := {"rig": 1.0, "H": height}
	rest["spine"] = P.call("Spine")
	rest["spine1"] = P.call("Spine1")
	rest["chest_p"] = P.call("Spine2")
	rest["neck"] = P.call("Neck")
	rest["head_p"] = P.call("Head")
	var top: Vector3 = P.call("HeadTop_End") if _rig_find(sk, "HeadTop_End") >= 0 else (rest["head_p"] as Vector3) + Vector3(0, 0.2 * sc_k, 0)
	rest["head"] = ((rest["head_p"] as Vector3) + top) * 0.5
	# The model's Left is the rider's left: -X once it faces -Z.
	for side in [["Right", "r", 1.0], ["Left", "l", -1.0]]:
		var mx: String = side[0]
		var n: String = side[1]
		var sd: float = side[2]
		rest["cl_" + n] = P.call(mx + "Shoulder")
		rest["sh_" + n] = P.call(mx + "Arm")
		rest["el_" + n] = P.call(mx + "ForeArm")
		rest["wr_" + n] = P.call(mx + "Hand")
		rest["hp_" + n] = P.call(mx + "UpLeg")
		rest["kn_" + n] = P.call(mx + "Leg")
		rest["an_" + n] = P.call(mx + "Foot")
		var tb: Vector3 = P.call(mx + "ToeBase") if _rig_find(sk, mx + "ToeBase") >= 0 else (rest["an_" + n] as Vector3) + Vector3(0, 0, -0.1 * sc_k)
		var an: Vector3 = rest["an_" + n]
		# Sole points under the foot (the model stands on y = 0): ball of the foot under the toe
		# joint, toe tip and heel from the shoe's own extent.
		rest["ball_" + n] = Vector3(an.x, 0.0, tb.z)
		rest["toe_" + n] = Vector3(an.x, 0.0, minf(float(toe_z[sd]), tb.z - 0.03 * sc_k))
		rest["heel_" + n] = Vector3(an.x, 0.0, maxf(float(heel_z[sd]), an.z + 0.02 * sc_k))
		if kit.get("true_feet", false):
			# A model that stands with its feet turned out (kit.json "true_feet"): the ball of the foot
			# is under the toe joint itself, toe and heel lie along the foot's own line, and _solve_rig
			# turns the foot back by foot_yaw so the shoe points straight ahead on the pedal.
			var yaw := atan2(tb.x - an.x, an.z - tb.z)   # + = toes towards +X
			var f0 := Vector3(sin(yaw), 0.0, -cos(yaw))
			var ball := Vector3(tb.x, 0.0, tb.z)
			var d_toe := maxf(0.03 * sc_k, (tb.z - float(toe_z[sd])) / maxf(cos(yaw), 0.5))
			var d_heel := maxf(0.02 * sc_k, (float(heel_z[sd]) - an.z) / maxf(cos(yaw), 0.5))
			rest["foot_yaw_" + n] = yaw
			rest["ball_" + n] = ball
			rest["toe_" + n] = ball + f0 * d_toe
			rest["heel_" + n] = Vector3(an.x, 0.0, an.z) - f0 * d_heel
		for fk in RIG_SIDE:
			var flat: String = RIG_SIDE[fk]
			if flat.length() == 3 and flat != "clav":   # th1 .. pk3
				rest[flat + "_" + n] = P.call(mx + str(fk)) if _rig_find(sk, mx + str(fk)) >= 0 else rest["wr_" + n]
	rest["hip_c"] = ((rest["hp_r"] as Vector3) + (rest["hp_l"] as Vector3)) * 0.5
	rest["sh_c"] = ((rest["sh_r"] as Vector3) + (rest["sh_l"] as Vector3)) * 0.5
	# Wrist to the centre of the palm (where the bar sits), and the foot's measurements for rider.gd.
	rest["palm_d"] = 0.55 * (rest["wr_r"] as Vector3).distance_to(rest["md1_r"])
	var an_r: Vector3 = rest["an_r"]
	rest["ankle_h"] = an_r.y
	rest["ball_back"] = absf(an_r.z - (rest["ball_r"] as Vector3).z)
	rest["toe_fwd"] = absf((rest["ball_r"] as Vector3).z - (rest["toe_r"] as Vector3).z)
	rest["heel_back"] = absf((rest["heel_r"] as Vector3).z - an_r.z)
	if rest.has("foot_yaw_r"):
		# (turned-out feet: the same three lengths along the foot's own line)
		var ground_an := Vector3(an_r.x, 0.0, an_r.z)
		rest["ball_back"] = ground_an.distance_to(rest["ball_r"])
		rest["toe_fwd"] = (rest["ball_r"] as Vector3).distance_to(rest["toe_r"])
		rest["heel_back"] = ground_an.distance_to(rest["heel_r"])
	print("Rider rig: pre-rigged body, %d skeleton bones, %d skin binds -> %d flat bones; %d triangles; shoulder %.3f elbow %.3f wrist %.3f hip %.3f knee %.3f ankle %.3f (m)" % [
		sk.get_bone_count(), nb, RIG_BONES.size(), CustomModels._tris(mesh), (rest["sh_r"] as Vector3).x,
		(rest["el_r"] as Vector3).x, (rest["wr_r"] as Vector3).x, (rest["hp_r"] as Vector3).y,
		(rest["kn_r"] as Vector3).y, an_r.y])
	# Pose tweaks of this model (kit.json "pose": numbers and [x, y, z] lists; see _solve_rig and
	# rider.gd), kept with the joints as pose_<name>.
	var pose_kit: Dictionary = kit.get("pose", {})
	for pk in pose_kit:
		var pv = pose_kit[pk]
		if pv is Array and (pv as Array).size() == 3:
			rest["pose_" + str(pk)] = Vector3(float(pv[0]), float(pv[1]), float(pv[2]))
		elif pv is float or pv is int:
			rest["pose_" + str(pk)] = float(pv)
	var out := {"mesh": mesh, "rest": rest, "bones": RIG_BONES}
	# Where the kit and skin are, so the game can recolour them (Garage: jersey, helmet, bib shorts,
	# shoes, skin).
	# (a rider that comes as separate kit pieces needs no masks: each piece is its own surface)
	var km := {} if kit.has("pieces") else _kit_mask(mesh, height, [RIG_BONES.find("foot_r"), RIG_BONES.find("foot_l")])
	if not km.is_empty():
		rest["kit_jersey_ref"] = km["jersey_ref"]
		rest["kit_helmet_ref"] = km["helmet_ref"]
		rest["kit_shorts_ref"] = km["shorts_ref"]
		rest["kit_shoe_ref"] = km["shoe_ref"]
		rest["kit_skin_ref"] = km["skin_ref"]
		out["kit_mask"] = km["img"]
		out["kit_mask_tex"] = ImageTexture.create_from_image(km["img"])
		out["skin_mask"] = km["skin_img"]
		out["skin_mask_tex"] = ImageTexture.create_from_image(km["skin_img"])
	return out

## kit.json "jersey_cut" for a rider made of kit pieces: the jersey ends higher at the back.
##   {"cut": ["Jersey"], "under": ["BibShorts_UnderJersey", "Body_UnderJersey"], "back": 0.547,
##    "side": 0.522, "side_deg": 80, "margin": 0.02}
## Heights are fractions of the model's height, in its T-pose. The line the jersey ends at is `back`
## at the spine, falling smoothly to `side` by `side_deg` degrees round the body and staying there to
## the front; where the jersey already ends above the line nothing changes. The surfaces in "cut" lose
## everything below the line; those in "under" (the layers that are worn under the jersey: only what
## it uncovers is wanted, the rest could poke through the cloth) keep only what is below the line plus
## `margin` metres, so the jersey's new edge overlaps them. `surfs` are _rig_from_scene's surfaces, in
## the model's own space (it faces +Z, so its back is -Z); `hips` is the body's axis there.
## kit.json "drop_bands": [{pieces: [surface names], from, to}] (fractions of the rider's height, T-pose):
## triangles of those surfaces lying wholly inside the height band are removed. For skin that is always
## under the kit: the animated cyclist's "Body" has a strip round the hips under the bib shorts that
## poked through them as pale shards and a chevron-shaped fleck when he pedalled (owner, 20 Nov 2026:
## "jersey and legs still have weird clipping").
static func _drop_bands(surfs: Array, bands: Array, model_h: float) -> void:
	for band in bands:
		var names: Array = band.get("pieces", [])
		var y0 := float(band.get("from", 0.0)) * model_h
		var y1 := float(band.get("to", 0.0)) * model_h
		for sd in surfs:
			if not (str((sd as Dictionary).get("name", "")) in names):
				continue
			var vs: PackedVector3Array = sd["v"]
			var idx: PackedInt32Array = sd["idx"] if sd["idx"] != null else PackedInt32Array()
			if idx.is_empty():
				idx.resize(vs.size())
				for q in vs.size():
					idx[q] = q
			var out := PackedInt32Array()
			var gone := 0
			for f in range(0, idx.size() - 2, 3):
				var inside := true
				for k in 3:
					var y := vs[idx[f + k]].y
					if y < y0 or y > y1:
						inside = false
						break
				if inside:
					gone += 1
				else:
					out.append(idx[f])
					out.append(idx[f + 1])
					out.append(idx[f + 2])
			sd["idx"] = out
			print("Rider kit: %s: %d hidden triangles removed (%.2f-%.2f m)" % [str(sd.get("name", "")), gone, y0, y1])

static func _cut_jersey(surfs: Array, cut: Dictionary, model_h: float, hips: Vector3) -> void:
	var back_y := float(cut.get("back", 0.547)) * model_h
	var side_y := float(cut.get("side", 0.522)) * model_h
	var side_a := deg_to_rad(float(cut.get("side_deg", 80.0)))
	var front_y := float(cut.get("front", cut.get("side", 0.522))) * model_h    # the hem at the navel (default: as the sides)
	var margin := float(cut.get("margin", 0.02))
	var cut_names: Array = cut.get("cut", ["Jersey"])
	var under_names: Array = cut.get("under", [])
	var keep: Array = []
	for sd in surfs:
		var nm := str((sd as Dictionary).get("name", ""))
		var way := 0.0   # +1 = a piece that is cut, -1 = a layer under it
		if nm in cut_names:
			way = 1.0
		elif nm in under_names:
			way = -1.0
		if way != 0.0:
			var vs: PackedVector3Array = sd["v"]
			var dist := PackedFloat32Array()
			dist.resize(vs.size())
			for q in vs.size():
				var p := vs[q]
				var ang := atan2(absf(p.x - hips.x), -(p.z - hips.z))       # 0 at the spine .. PI at the navel
				var tt := clampf(ang / side_a, 0.0, 1.0)
				var line := back_y - (back_y - side_y) * tt * tt * (3.0 - 2.0 * tt)
				if ang > side_a:
					var tf := clampf((ang - side_a) / maxf(PI - side_a, 0.01), 0.0, 1.0)
					line = side_y + (front_y - side_y) * tf * tf * (3.0 - 2.0 * tf)
				# the jersey keeps what is above the line; an under layer what is below it + margin
				dist[q] = (p.y - line) if way > 0.0 else (line + margin - p.y)
			_clip_surface(sd, dist)
			if bool(cut.get("no_leg_weights", false)) and (way > 0.0 or bool(cut.get("under_band", false))):
				# how far every vertex of the cut piece (the new hem's included) is from the hem line, into
				# the piece: up for the jersey, down for a layer under it (0 for its strip above the line)
				var v2: PackedVector3Array = sd["v"]
				var d2 := PackedFloat32Array()
				d2.resize(v2.size())
				for q in v2.size():
					var p2 := v2[q]
					var a2 := atan2(absf(p2.x - hips.x), -(p2.z - hips.z))
					var t2 := clampf(a2 / side_a, 0.0, 1.0)
					var l2 := back_y - (back_y - side_y) * t2 * t2 * (3.0 - 2.0 * t2)
					if a2 > side_a:
						var f2 := clampf((a2 - side_a) / maxf(PI - side_a, 0.01), 0.0, 1.0)
						l2 = side_y + (front_y - side_y) * f2 * f2 * (3.0 - 2.0 * f2)
					d2[q] = (p2.y - l2) if way > 0.0 else maxf(l2 - p2.y, 0.0)
				_off_the_legs(sd, d2, float(cut.get("hem_band", 0.08)), way > 0.0)
				# ... and the hem stands a few millimetres off the shorts (they follow the thigh and pressed
				# through the bottom edge at the hip as dark nicks): out along the normal, most at the hem
				var hem_out := float(cut.get("hem_out", 0.0))
				var n2: PackedVector3Array = sd["n"]
				if way > 0.0 and hem_out > 0.0 and n2.size() == v2.size():
					var band2 := float(cut.get("hem_band", 0.08))
					for q in v2.size():
						if d2[q] < band2:
							var tq := clampf(d2[q] / band2, 0.0, 1.0)
							v2[q] += n2[q] * hem_out * (1.0 - tq * tq * (3.0 - 2.0 * tq))
					sd["v"] = v2
		if not (sd["idx"] as PackedInt32Array).is_empty():
			keep.append(sd)
	# "leg_band": {"pieces": [...], "full": 0.02, "none": 0.07} - the top of the shorts stays with the hips
	if cut.has("leg_band"):
		var lb: Dictionary = cut["leg_band"]
		var lb_names: Array = lb.get("pieces", [])
		for sd in keep:
			if not (str((sd as Dictionary).get("name", "")) in lb_names):
				continue
			var v3: PackedVector3Array = sd["v"]
			var depth := PackedFloat32Array()
			depth.resize(v3.size())
			for q in v3.size():
				depth[q] = _hem_at(v3[q], hips, back_y, side_y, front_y, side_a) - v3[q].y
			_leg_band(sd, depth, float(lb.get("full", 0.02)), float(lb.get("none", 0.07)))
	surfs.clear()
	surfs.append_array(keep)

## kit.json "wrap": [{"piece": "Helmet", "to": "Body", "off": 0.003}] - the loose parts of a piece (every
## connected part but its biggest: a helmet's straps, buckle and dividers; the shell is the biggest) lie on
## the skin and move with it: each of their vertices takes the bone weights of the nearest vertex of `to`
## and is lifted to at least `off` metres above the skin there (the model's own size, rest pose).
## Why (owner, 21 Nov 2026: "chin strap clips face"): the pack's straps sit ~2 mm off the face and hang
## from the head bone alone, while the skin of the jaw and under the chin also follows the neck. Head up
## on the bike, a quarter of the strap was under the skin (up to 14 mm): it vanished into the cheek and
## only the buckle stuck out of the chin.
static func _wrap_to_skin(surfs: Array, wraps: Array) -> void:
	for wrap in wraps:
		var piece: Dictionary = {}
		var skin: Dictionary = {}
		for sd in surfs:
			var nm := str((sd as Dictionary).get("name", ""))
			if nm == str(wrap.get("piece", "")):
				piece = sd
			elif nm == str(wrap.get("to", "")):
				skin = sd
		if piece.is_empty() or skin.is_empty():
			continue
		var off := float(wrap.get("off", 0.003))
		var pv: PackedVector3Array = piece["v"]
		var idx := PackedInt32Array()
		if piece["idx"] != null:
			idx = piece["idx"]
		if idx.is_empty():
			idx.resize(pv.size())
			for q in pv.size():
				idx[q] = q
		# connected parts (vertices at the same place are one: seams): union-find over the triangles
		var weld := {}
		var parent: Array = []
		parent.resize(pv.size())
		for q in pv.size():
			var key := Vector3i((pv[q] * 2000.0).round())
			if not weld.has(key):
				weld[key] = q
			parent[q] = weld[key]
		for f in range(0, idx.size() - 2, 3):
			var ra := _uf_find(parent, idx[f])
			for k in [1, 2]:
				var rb := _uf_find(parent, idx[f + k])
				if rb != ra:
					parent[rb] = ra
		var sizes := {}
		for q in pv.size():
			var r := _uf_find(parent, q)
			sizes[r] = int(sizes.get(r, 0)) + 1
		var shell := -1
		for r in sizes:
			if shell < 0 or int(sizes[r]) > int(sizes[shell]):
				shell = r
		var loose := PackedInt32Array()
		var lo := Vector3(INF, INF, INF)
		var hi := -lo
		for q in pv.size():
			if _uf_find(parent, q) != shell:
				loose.append(q)
				lo = lo.min(pv[q])
				hi = hi.max(pv[q])
		if loose.is_empty():
			continue
		# the skin's triangles near them, in a grid (by their middles; they are under a centimetre)
		var sv: PackedVector3Array = skin["v"]
		var sn: PackedVector3Array = skin["n"]
		var sper: int = skin["per"]
		var sbones = skin["bones"]
		var swts = skin["wts"]
		var sflat: PackedInt32Array = skin["flat"]
		var sidx := PackedInt32Array()
		if skin["idx"] != null:
			sidx = skin["idx"]
		const CELL := 0.02
		var grid := {}
		var near := AABB(lo, hi - lo).grow(0.05)
		for f in range(0, sidx.size() - 2, 3):
			var mid := (sv[sidx[f]] + sv[sidx[f + 1]] + sv[sidx[f + 2]]) / 3.0
			if near.has_point(mid):
				var ck := Vector3i((mid / CELL).floor())
				if not grid.has(ck):
					grid[ck] = PackedInt32Array()
				var cell: PackedInt32Array = grid[ck]
				cell.append(f)
				grid[ck] = cell
		var pper: int = piece["per"]
		var pbones := PackedInt32Array(piece["bones"])
		var pwts := PackedFloat32Array(piece["wts"])
		var pflat: Array = Array(piece["flat"] as PackedInt32Array)
		var wrapped := 0
		var lifted := 0
		var most := 0.0
		for q in loose:
			var p := pv[q]
			var best := -1
			var best_d := INF
			var best_w := Vector3.ZERO
			var c0 := Vector3i((p / CELL).floor())
			for reach in [1, 3]:
				for dx in range(-reach, reach + 1):
					for dy in range(-reach, reach + 1):
						for dz in range(-reach, reach + 1):
							var ck2 := c0 + Vector3i(dx, dy, dz)
							if not grid.has(ck2):
								continue
							for f in (grid[ck2] as PackedInt32Array):
								var bw := _tri_weights(p, sv[sidx[f]], sv[sidx[f + 1]], sv[sidx[f + 2]])
								var cp := sv[sidx[f]] * bw.x + sv[sidx[f + 1]] * bw.y + sv[sidx[f + 2]] * bw.z
								var d := p.distance_squared_to(cp)
								if d < best_d:
									best_d = d
									best = f
									best_w = bw
				if best >= 0:
					break
			if best < 0:
				continue
			var corners := [sidx[best], sidx[best + 1], sidx[best + 2]]
			var shares := [best_w.x, best_w.y, best_w.z]
			var on_skin := sv[corners[0]] * best_w.x + sv[corners[1]] * best_w.y + sv[corners[2]] * best_w.z
			# clear of the skin: `off` above it along the skin's own (smooth) normal there
			if sn.size() == sv.size():
				var nrm := (sn[corners[0]] * best_w.x + sn[corners[1]] * best_w.y + sn[corners[2]] * best_w.z).normalized()
				var h := (p - on_skin).dot(nrm)
				if h < off and h > -0.02:
					var up := minf(off - h, 0.02)
					pv[q] = p + nrm * up
					lifted += 1
					most = maxf(most, up)
			# the skin's bone weights there (its three corners' shares), in this piece's own bind numbers
			var fb: Array = []
			var fw: Array = []
			for c3 in 3:
				var sq: int = corners[c3]
				for k in sper:
					var w: float = float(swts[sq * sper + k]) * float(shares[c3])
					if w <= 0.0:
						continue
					var flat_bone: int = sflat[int(sbones[sq * sper + k])]
					var at := pflat.find(flat_bone)
					if at < 0:
						pflat.append(flat_bone)
						at = pflat.size() - 1
					var have := fb.find(at)
					if have >= 0:
						fw[have] = float(fw[have]) + w
					else:
						fb.append(at)
						fw.append(w)
			if fb.is_empty():
				continue
			var total := 0.0
			for k in pper:
				var top := -1
				for m in fb.size():
					if float(fw[m]) > 0.0 and (top < 0 or float(fw[m]) > float(fw[top])):
						top = m
				if top >= 0:
					pbones[q * pper + k] = int(fb[top])
					pwts[q * pper + k] = float(fw[top])
					total += float(fw[top])
					fw[top] = -1.0
				else:
					pbones[q * pper + k] = 0
					pwts[q * pper + k] = 0.0
			if total > 0.0:
				for k in pper:
					pwts[q * pper + k] /= total
			wrapped += 1
		piece["v"] = pv
		piece["bones"] = pbones
		piece["wts"] = pwts
		piece["flat"] = PackedInt32Array(pflat)
		print("Rider kit: %s: %d strap vertices follow the %s (%d lifted clear of it, most %.1f mm)" % [
			str(piece.get("name", "")), wrapped, str(skin.get("name", "")).to_lower(), lifted, most * 1000.0])

## The point of triangle abc nearest to p, as the three corners' shares (they add up to 1).
static func _tri_weights(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return Vector3(1, 0, 0)
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return Vector3(0, 1, 0)
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		var v1 := d1 / maxf(d1 - d3, 1e-12)
		return Vector3(1.0 - v1, v1, 0)
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return Vector3(0, 0, 1)
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		var w1 := d2 / maxf(d2 - d6, 1e-12)
		return Vector3(1.0 - w1, 0, w1)
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		var w2 := (d4 - d3) / maxf((d4 - d3) + (d5 - d6), 1e-12)
		return Vector3(0, 1.0 - w2, w2)
	var den := 1.0 / maxf(va + vb + vc, 1e-18)
	var v := vb * den
	var w := vc * den
	return Vector3(1.0 - v - w, v, w)

static func _uf_find(parent: Array, x: int) -> int:
	while int(parent[x]) != x:
		parent[x] = parent[int(parent[x])]
		x = int(parent[x])
	return x

## The height of the jersey's hem line at a point of the model (see _cut_jersey).
static func _hem_at(p: Vector3, hips: Vector3, back_y: float, side_y: float, front_y: float, side_a: float) -> float:
	var ang := atan2(absf(p.x - hips.x), -(p.z - hips.z))       # 0 at the spine .. PI at the navel
	var tt := clampf(ang / side_a, 0.0, 1.0)
	var line := back_y - (back_y - side_y) * tt * tt * (3.0 - 2.0 * tt)
	if ang > side_a:
		var tf := clampf((ang - side_a) / maxf(PI - side_a, 0.01), 0.0, 1.0)
		line = side_y + (front_y - side_y) * tf * tf * (3.0 - 2.0 * tf)
	return line

## kit.json jersey_cut "leg_band": the shorts just under the jersey's hem stay with the hips. `depth` = how
## far each vertex is below the hem line (m, the model's own size; negative above it): down to `full` the
## leg bones' pull all goes to the pelvis, from `none` on it is as the model was made, eased between.
## Why (owner, 20 Nov 2026: "keep moving jersey up, so none of it gets clipped by legs"): the pack wore a
## long jersey and graded everything under it onto the thighs. With the jersey cut short that band of the
## shorts is in view, and with a knee up it was carried 5-12 cm up and outwards - over the jersey's hem,
## which stays with the hips. It looked as if the leg cut the jersey; no hem height cured it (measured
## with tools/kit_clip_check.py: the buried points were always AT the hem, wherever it was put).
static func _leg_band(sd: Dictionary, depth: PackedFloat32Array, full: float, none: float) -> void:
	var legs := {}
	for nm in ["thigh_r", "shin_r", "foot_r", "thigh_l", "shin_l", "foot_l", "hiph_r", "hiph_l"]:
		var bi := RIG_BONES.find(nm)
		if bi >= 0:
			legs[bi] = true
	var flat: PackedInt32Array = sd["flat"]
	var pelvis := flat.find(RIG_BONES.find("pelvis"))
	if pelvis < 0:
		return
	var per: int = sd["per"]
	var bones := PackedInt32Array(sd["bones"])
	var wts := PackedFloat32Array(sd["wts"])
	var moved := 0
	for q in range(0, bones.size(), per):
		var vq := q / per
		if vq >= depth.size() or depth[vq] >= none:
			continue
		var tb := clampf((depth[vq] - full) / maxf(none - full, 0.001), 0.0, 1.0)
		var keep_f := tb * tb * (3.0 - 2.0 * tb)
		var w_move := 0.0
		var at_pelvis := -1
		var least := -1
		for k in per:
			var bq := bones[q + k]
			if bq == pelvis:
				at_pelvis = k
			elif bq >= 0 and bq < flat.size() and legs.has(flat[bq]) and wts[q + k] > 0.0:
				w_move += wts[q + k] * (1.0 - keep_f)
				wts[q + k] *= keep_f
				if least < 0 or wts[q + k] < wts[q + least]:
					least = k
		if w_move <= 0.0:
			continue
		moved += 1
		if at_pelvis < 0:
			for k in per:                      # a free slot takes the pelvis
				if wts[q + k] <= 0.0:
					at_pelvis = k
					bones[q + k] = pelvis
					wts[q + k] = 0.0
					break
		if at_pelvis < 0 and least >= 0:       # none free: the leg bone left with least gives its slot up
			at_pelvis = least
			bones[q + least] = pelvis
		if at_pelvis >= 0:
			wts[q + at_pelvis] += w_move
	sd["bones"] = bones
	sd["wts"] = wts
	print("Rider kit: %s: its top band stays with the hips (%d vertices)" % [str(sd.get("name", "")), moved])

## A cut jersey hangs from the trunk only: whatever pull the leg bones had on its vertices goes to the
## pelvis. (The pack graded the jersey's long tail onto the thighs; cut short, the new hem ran through
## the middle of that grading, neighbouring hem vertices followed the thigh by very different amounts,
## and at the hip of a raised leg the hem was pulled out into long shards. Owner, 20 Nov 2026: "jersey
## and legs still have weird clipping".)
## Also the hem itself: within `band` metres above the hem line (above[q] = each vertex's height above
## it) the other bones' pull fades out towards the pelvis too, all of it at the hem, so the bottom edge
## moves as one piece with the hips. (Leg weights gone, neighbouring hem vertices still disagreed about
## pelvis / spine, and bent over on the bike small slivers still hung from the hem at the hips.)
## The layers under the jersey get the same band (legs_off false: below it they keep following the legs):
## their strip above the hem line is what fills the gap when the hem lifts, and it has to stay under the
## hem - following the thigh, its pale bib top slid out from under the jersey at the hips as white slivers.
static func _off_the_legs(sd: Dictionary, above := PackedFloat32Array(), band := 0.0, legs_off := true) -> void:
	var legs := {}
	for nm in ["thigh_r", "shin_r", "foot_r", "thigh_l", "shin_l", "foot_l", "hiph_r", "hiph_l"]:
		var bi := RIG_BONES.find(nm)
		if bi >= 0:
			legs[bi] = true
	# (at this stage a surface's bone numbers are the skin's own binds; "flat" maps a bind to its flat bone)
	var flat: PackedInt32Array = sd["flat"]
	var pelvis := flat.find(RIG_BONES.find("pelvis"))
	if pelvis < 0:
		return
	var per: int = sd["per"]
	var bones := PackedInt32Array(sd["bones"])
	var wts := PackedFloat32Array(sd["wts"])
	var moved := 0
	for q in range(0, bones.size(), per):
		var w_leg := 0.0
		var at_pelvis := -1
		for k in per:
			var bq := bones[q + k]
			if legs_off and bq >= 0 and bq < flat.size() and legs.has(flat[bq]) and wts[q + k] > 0.0:
				w_leg += wts[q + k]
				wts[q + k] = 0.0
			elif bq == pelvis:
				at_pelvis = k
		# the hem band: a share of every other bone's pull goes to the pelvis as well
		var vq := q / per
		if band > 0.0 and vq < above.size() and above[vq] < band:
			var tb := clampf(above[vq] / band, 0.0, 1.0)
			var keep_f := tb * tb * (3.0 - 2.0 * tb)
			for k in per:
				if bones[q + k] != pelvis and wts[q + k] > 0.0:
					w_leg += wts[q + k] * (1.0 - keep_f)
					wts[q + k] *= keep_f
		if w_leg <= 0.0:
			continue
		moved += 1
		if at_pelvis >= 0:
			wts[q + at_pelvis] += w_leg
		else:
			for k in per:                      # the first free slot takes the pelvis
				if wts[q + k] <= 0.0:
					bones[q + k] = pelvis
					wts[q + k] = w_leg
					break
	sd["bones"] = bones
	sd["wts"] = wts
	print("Rider kit: %s hangs from the trunk (%d vertices re-weighted to the pelvis)" % [str(sd.get("name", "")), moved])

## Cuts a surface of _rig_from_scene (v, n, t, uv, idx, bones, wts, per) where dist changes sign:
## triangles with dist >= 0 at every corner stay, those below go, and those across the line are cut
## along it, the new corners taking their position, normal, tangent, texture coordinate and skin
## weights from the two ends of the edge they sit on. Vertices no longer used are left in the arrays
## (the caller compacts them).
static func _clip_surface(sd: Dictionary, dist: PackedFloat32Array) -> void:
	var vs: PackedVector3Array = sd["v"]
	var ns: PackedVector3Array = sd["n"]
	var tg: PackedFloat32Array = sd["t"]
	var uvs: PackedVector2Array = sd["uv"] if sd["uv"] != null else PackedVector2Array()
	var per: int = sd["per"]
	var bones := PackedInt32Array(sd["bones"])
	var wts := PackedFloat32Array(sd["wts"])
	var idx: PackedInt32Array = sd["idx"] if sd["idx"] != null else PackedInt32Array()
	var nv0 := vs.size()
	if idx.is_empty():
		idx.resize(nv0)
		for q in nv0:
			idx[q] = q
	var has_n := ns.size() == nv0
	var has_t := tg.size() == nv0 * 4
	var has_uv := uvs.size() == nv0
	# Edges that cross the line, each once: [kept end, dropped end]; the vertex made on edge number e
	# is nv0 + e. (They are made after the triangles are sorted out: a lambda may only add to the
	# Array and the Dictionary here, packed arrays it would grow are its own copies.)
	var made := {}
	var edges: Array = []
	var out := PackedInt32Array()
	var cross := func(i: int, j: int) -> int:
		var key := i * 2097152 + j
		if made.has(key):
			return made[key]
		var at := nv0 + edges.size()
		edges.append([i, j])
		made[key] = at
		return at
	for f in range(0, idx.size() - 2, 3):
		var tri := [idx[f], idx[f + 1], idx[f + 2]]
		var inside := 0
		for q in tri:
			if dist[q] >= 0.0:
				inside += 1
		if inside == 3:
			out.append(tri[0])
			out.append(tri[1])
			out.append(tri[2])
		elif inside == 1:
			# turn the triangle so its one kept corner comes first: that corner and the two crossings
			var r := 0
			while dist[tri[r]] < 0.0:
				r += 1
			var a: int = tri[r]
			var b: int = tri[(r + 1) % 3]
			var c: int = tri[(r + 2) % 3]
			out.append(a)
			out.append(cross.call(a, b))
			out.append(cross.call(a, c))
		elif inside == 2:
			# its one dropped corner first: the other two and the two crossings make a quad
			var r := 0
			while dist[tri[r]] >= 0.0:
				r += 1
			var a: int = tri[r]
			var b: int = tri[(r + 1) % 3]
			var c: int = tri[(r + 2) % 3]
			var ab: int = cross.call(b, a)
			var ca: int = cross.call(c, a)
			out.append(ab)
			out.append(b)
			out.append(c)
			out.append(ab)
			out.append(c)
			out.append(ca)
	for e in edges:
		var i: int = e[0]
		var j: int = e[1]
		var t := clampf(dist[i] / maxf(dist[i] - dist[j], 1e-9), 0.0, 1.0)
		vs.append(vs[i].lerp(vs[j], t))
		if has_n:
			ns.append(ns[i].lerp(ns[j], t).normalized())
		if has_t:
			var tv := Vector3(tg[i * 4], tg[i * 4 + 1], tg[i * 4 + 2]).lerp(Vector3(tg[j * 4], tg[j * 4 + 1], tg[j * 4 + 2]), t).normalized()
			tg.append(tv.x)
			tg.append(tv.y)
			tg.append(tv.z)
			tg.append(tg[i * 4 + 3])
		if has_uv:
			uvs.append(uvs[i].lerp(uvs[j], t))
		# Skin weights: both ends' bones, weighted by where the new corner is; the heaviest `per` kept.
		var bw := {}
		for k in per:
			var bi := bones[i * per + k]
			bw[bi] = float(bw.get(bi, 0.0)) + wts[i * per + k] * (1.0 - t)
			var bj := bones[j * per + k]
			bw[bj] = float(bw.get(bj, 0.0)) + wts[j * per + k] * t
		var total := 0.0
		var picked: Array = []
		for k in per:
			var best := -1
			for bkey in bw:
				if float(bw[bkey]) > 0.0 and (best < 0 or float(bw[bkey]) > float(bw[best])):
					best = bkey
			if best < 0:
				picked.append([0, 0.0])
			else:
				picked.append([best, float(bw[best])])
				total += float(bw[best])
				bw[best] = -1.0
		for k in per:
			bones.append(int(picked[k][0]))
			wts.append(float(picked[k][1]) / total if total > 0.0 else (1.0 if k == 0 else 0.0))
	sd["v"] = vs
	sd["n"] = ns
	sd["t"] = tg
	sd["uv"] = uvs if has_uv else sd["uv"]
	sd["bones"] = bones
	sd["wts"] = wts
	sd["idx"] = out

# --------------------------------------------------------------------------- HD-2D sprite codes
## HD-2D fork (build spec B.3; owner, 28 Nov 2026: Octopath-style pixel rider): every triangle of the kit
## gets a piece code and a detail code for the pixel sprite, so its post pass can colour by material and
## draw what the references show (sleeve hems, collar, pocket band, socks apart from the shoes and a dark
## sole, gloves, helmet vents). Rules: assets/models_hd2d/rider/<model>_sprite.json (sprite_rules),
## measured here in the model's own T-pose space (facing +Z, x = the rider's left, metres at its own size).
## Bands are CUT into the mesh along their edges (_code_cut keeps both sides), so the codes are flat per
## triangle; texture-dark details (zip, hair, strap webbing) go by whole triangles. Code = id x 8 + detail,
## stored in COLOR as ((id + 0.5) / 16, (detail + 0.5) / 8, 0.5) for rider.gd's PIECE_SHADER in sprite mode
## (no other material reads COLOR). Ids: 1 jersey, 2 shorts, 3 socks, 4 shoes, 5 helmet shell, 6 skin,
## 7 gloves, 8 lens and 9 glasses frame (glasses.gdshader), 10 helmet straps and foam, 11 sole. Details:
## 0 base, 1 trim band (a tone down), 2 dark detail (the darkest tone), 3 sole.
static func _sprite_bake(surfs: Array, sp: Dictionary, sk: Skeleton3D, gs: Transform3D, model_h: float, kit: Dictionary) -> void:
	var t_start := Time.get_ticks_msec()
	var J := func(suffix: String) -> Vector3:
		var bi := _rig_find(sk, suffix)
		return gs * sk.get_bone_global_rest(bi).origin if bi >= 0 else Vector3.ZERO
	var ids: Dictionary = sp.get("ids", {})
	var by_name := {}
	for sd in surfs:
		var nm := str((sd as Dictionary).get("name", ""))
		by_name[nm] = sd
		var tc := PackedInt32Array()
		tc.resize(_tri_idx(sd).size() / 3)
		tc.fill(int(ids.get(nm, 0)) * 8)
		sd["tcode"] = tc
	var hips: Vector3 = J.call("Hips")
	var report := PackedStringArray()
	var neck_segs: Array = []   # the jersey's open edge round the neck (for the collar on the neck skin)
	# Jersey: the zip (texture-dark, front only) first, so it runs through the bands; then hem band, cuffs,
	# collar and the rear pocket band (detail 1), each only on plain jersey.
	var jr: Dictionary = sp.get("jersey", {})
	var js: Dictionary = by_name.get(str(jr.get("piece", "Jersey")), {})
	if not js.is_empty():
		var jb := int(ids.get(str(js["name"]), 1)) * 8
		if jr.has("zip_dark"):
			var front := func(c: Vector3) -> bool: return atan2(absf(c.x - hips.x), -(c.z - hips.z)) > 2.0
			report.append("zip %d" % _code_dark(js, float(jr["zip_dark"]), jb, jb + 2, front))
		var cut: Dictionary = kit.get("jersey_cut", {})
		if jr.has("hem_band") and not cut.is_empty():
			# (the same hem line _cut_jersey cut along, the band above it)
			var by := float(cut.get("back", 0.547)) * model_h
			var sy := float(cut.get("side", 0.522)) * model_h
			var fy := float(cut.get("front", cut.get("side", 0.522))) * model_h
			var sa := deg_to_rad(float(cut.get("side_deg", 80.0)))
			var band := float(jr["hem_band"])
			var f_hem := func(p: Vector3, _n: Vector3) -> float: return _hem_at(p, hips, by, sy, fy, sa) + band - p.y
			report.append("hem %d" % _code_cut(js, _dist_of(js, f_hem), jb, jb + 1))
		if jr.has("cuff"):
			# each sleeve's end: the furthest the jersey reaches along that arm (T-pose: arms straight out)
			var arms: Array = []
			for side in ["Right", "Left"]:
				var sh: Vector3 = J.call(side + "Arm")
				var dir := ((J.call(side + "Hand") as Vector3) - sh).normalized()
				var smax := -1e9
				for p in (js["v"] as PackedVector3Array):
					var s := (p - sh).dot(dir)
					if s > 0.05 and (p - sh - dir * s).length() < 0.14:
						smax = maxf(smax, s)
				if smax > 0.0:
					arms.append([sh, dir, smax - float(jr["cuff"])])
			var f_cuff := func(p: Vector3, _n: Vector3) -> float:
				var d := -1.0
				for a in arms:
					d = maxf(d, (p - (a[0] as Vector3)).dot(a[1]) - float(a[2]))
				return d
			# (F2, criterion 33: "the cuff only shows on the lit arm": one tone down vanished on the shaded arm, so
			# the cuff is the ramp's darkest tone, cuff_detail 2)
			report.append("cuffs %d" % _code_cut(js, _dist_of(js, f_cuff), jb, jb + int(jr.get("cuff_detail", 1))))
		if jr.has("collar"):
			# the neck opening: the jersey's own open edge near the neck (edges of one triangle only), and the
			# band = within `collar` of it, measured in 3D (a ring of each direction's highest point was too
			# rough: the band came out a hairline)
			var nk: Vector3 = J.call("Neck")
			var at_neck := func(p: Vector3) -> bool: return Vector2(p.x - nk.x, p.z - nk.z).length() < 0.13 and p.y > nk.y - 0.08
			var segs := _open_edges(js, at_neck)
			neck_segs = segs
			var collar := float(jr["collar"])
			var f_col := func(p: Vector3, _n: Vector3) -> float:
				if Vector2(p.x - nk.x, p.z - nk.z).length() > 0.16 or p.y < nk.y - 0.12:
					return -1.0
				var bd := INF
				for sg in segs:
					var a: Vector3 = sg[0]
					var ab: Vector3 = sg[1] - a
					var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-12), 0.0, 1.0)
					bd = minf(bd, p.distance_to(a + ab * t))
				return collar - bd
			if not segs.is_empty():
				report.append("collar %d (%d edge pieces)" % [_code_cut(js, _dist_of(js, f_col), jb, jb + 1), segs.size()])
		if jr.has("pocket_band"):
			# across the back (within pocket_deg of the spine), between two heights: the pockets' top edge
			var pkb: Array = jr["pocket_band"]
			var y0 := float(pkb[0]) * model_h
			var y1 := float(pkb[1]) * model_h
			var pa := deg_to_rad(float(jr.get("pocket_deg", 60.0)))
			var f_lo := func(p: Vector3, _n: Vector3) -> float: return p.y - y0
			var f_hi := func(p: Vector3, _n: Vector3) -> float: return y1 - p.y
			var f_back := func(p: Vector3, _n: Vector3) -> float: return (pa - atan2(absf(p.x - hips.x), -(p.z - hips.z))) * 0.1
			report.append("pockets %d" % _code_region(js, [f_lo, f_hi, f_back], jb, jb + 1))
	# Socks: the top `cuff` metres of each sock (detail cuff_detail, 1 unless given). F2 (owner's references:
	# short race socks; ours read as "white boots", sock / bare shin ~2.0 against ~0.6 in 10.jpg): the top
	# `lower` metres of each sock are drawn as skin, and the cuff sits under that.
	var so: Dictionary = sp.get("socks", {})
	var ss: Dictionary = by_name.get(str(so.get("piece", "Socks")), {})
	if not ss.is_empty() and so.has("cuff"):
		var sb := int(ids.get(str(ss["name"]), 3)) * 8
		var top := {true: -1e9, false: -1e9}
		for p in (ss["v"] as PackedVector3Array):
			top[p.x > hips.x] = maxf(float(top[p.x > hips.x]), p.y)
		var low := float(so.get("lower", 0.0))
		if low > 0.0:
			var f_low := func(p: Vector3, _n: Vector3) -> float: return p.y - (float(top[p.x > hips.x]) - low)
			var skin_c := int(ids.get(str((sp.get("skin", {}) as Dictionary).get("piece", "Body")), 6)) * 8
			report.append("sock tops as skin %d" % _code_cut(ss, _dist_of(ss, f_low), sb, skin_c))
		var cf := float(so["cuff"]) + low
		var f_sock := func(p: Vector3, _n: Vector3) -> float: return p.y - (float(top[p.x > hips.x]) - cf)
		report.append("sock cuffs %d" % _code_cut(ss, _dist_of(ss, f_sock), sb, sb + int(so.get("cuff_detail", 1))))
	# Shoes: the sole (its own id, detail 3) and strap lines across the upper (detail 2).
	var sh_r: Dictionary = sp.get("shoes", {})
	var hs: Dictionary = by_name.get(str(sh_r.get("piece", "Shoes")), {})
	if not hs.is_empty():
		var hb := int(ids.get(str(hs["name"]), 4)) * 8
		var feet: Array = []
		for side in ["Right", "Left"]:
			var an: Vector3 = J.call(side + "Foot")
			var tb: Vector3 = J.call(side + "ToeBase")
			feet.append({"an": an, "f": Vector3(tb.x - an.x, 0.0, tb.z - an.z).normalized(), "ymin": 1e9, "smin": 1e9, "smax": -1e9})
		var foot_of := func(p: Vector3) -> Dictionary:
			var a0: Vector3 = feet[0]["an"]
			var a1: Vector3 = feet[1]["an"]
			return feet[0] if absf(p.x - a0.x) < absf(p.x - a1.x) else feet[1]
		for p in (hs["v"] as PackedVector3Array):
			var fd: Dictionary = foot_of.call(p)
			var s := (p - (fd["an"] as Vector3)).dot(fd["f"])
			fd["ymin"] = minf(float(fd["ymin"]), p.y)
			fd["smin"] = minf(float(fd["smin"]), s)
			fd["smax"] = maxf(float(fd["smax"]), s)
		if sh_r.has("sole"):
			var sole_h := float(sh_r["sole"])
			var f_sole := func(p: Vector3, _n: Vector3) -> float: return float((foot_of.call(p) as Dictionary)["ymin"]) + sole_h - p.y
			report.append("soles %d" % _code_cut(hs, _dist_of(hs, f_sole), hb, int(sh_r.get("sole_id", 11)) * 8 + 3))
		if sh_r.has("straps"):
			var shw := float(sh_r.get("strap_w", 0.012)) * 0.5
			var above := float(sh_r.get("strap_above", 0.035))
			# the upper first (a temporary code), then each strap's two edges inside it
			var f_up := func(p: Vector3, _n: Vector3) -> float: return p.y - (float((foot_of.call(p) as Dictionary)["ymin"]) + above)
			_code_cut(hs, _dist_of(hs, f_up), hb, 126)
			var n_st := 0
			for t in (sh_r["straps"] as Array):   # along the shoe, heel 0 .. toe 1
				var at_s := func(p: Vector3) -> float:
					var fd: Dictionary = foot_of.call(p)
					return (p - (fd["an"] as Vector3)).dot(fd["f"]) - lerpf(float(fd["smin"]), float(fd["smax"]), float(t))
				var f_a := func(p: Vector3, _n: Vector3) -> float: return float(at_s.call(p)) + shw
				var f_b := func(p: Vector3, _n: Vector3) -> float: return shw - float(at_s.call(p))
				n_st += _code_region(hs, [f_a, f_b], 126, hb + 2)
			_relabel(hs, 126, hb)
			report.append("straps %d" % n_st)
		if sh_r.has("collar"):
			# F1 (criterion 33, "socks separated from shoes"): a dark line round the shoe's opening (its open
			# edges above collar_above), so a white sock and a white shoe no longer run into one another
			var c_above := float(sh_r.get("collar_above", 0.04))
			var keep_c := func(p: Vector3) -> bool: return p.y > float((foot_of.call(p) as Dictionary)["ymin"]) + c_above
			var csegs := _open_edges(hs, keep_c)
			var cw := float(sh_r["collar"])
			var f_col := func(p: Vector3, _n: Vector3) -> float:
				if p.y < float((foot_of.call(p) as Dictionary)["ymin"]) + c_above - cw:
					return -1.0
				return cw - _seg_dist(p, csegs)
			if not csegs.is_empty():
				report.append("shoe collars %d (%d edge pieces)" % [_code_cut(hs, _dist_of(hs, f_col), hb, hb + 2), csegs.size()])
		if sh_r.has("rim"):
			# F2 (R1: white socks in white shoes read as "tall white boots"; "the shoe-opening line all round,
			# not only side-on"): the shoe's open edges lie 6 cm up, inside it under the sock, so the line is
			# the shoe's own top edge round the ankle instead: per 15 deg about the ankle's upright line, the
			# highest shoe point within rim_r of it (heel ~10 cm, ankle bones ~7.5, tongue ~11), smoothed, and
			# the top `rim` metres under that in the shoe's darkest tone
			var rw := float(sh_r["rim"])
			var rr := float(sh_r.get("rim_r", 0.09))
			var nb := 24
			for fd in feet:
				var tops: Array = []
				tops.resize(nb)
				tops.fill(-1e9)
				fd["rim"] = tops
			var ang := func(p: Vector3, fd: Dictionary) -> float:
				var an: Vector3 = fd["an"]
				return fposmod(atan2(p.x - an.x, p.z - an.z) + PI, TAU) / TAU * float(nb)
			for p in (hs["v"] as PackedVector3Array):
				var fd: Dictionary = foot_of.call(p)
				var an: Vector3 = fd["an"]
				if Vector2(p.x - an.x, p.z - an.z).length() < rr:
					var b := int(ang.call(p, fd)) % nb
					(fd["rim"] as Array)[b] = maxf(float((fd["rim"] as Array)[b]), p.y)
			for fd in feet:
				var t: Array = fd["rim"]
				var lo_top := 1e9
				for v in t:
					if float(v) > -1e8:
						lo_top = minf(lo_top, float(v))
				var sm: Array = []
				for b in nb:
					var va := float(t[(b + nb - 1) % nb])
					var vb := float(t[b])
					var vc := float(t[(b + 1) % nb])
					sm.append(((va if va > -1e8 else lo_top) + 2.0 * (vb if vb > -1e8 else lo_top) + (vc if vc > -1e8 else lo_top)) * 0.25)
				fd["rim"] = sm
			var f_rim := func(p: Vector3, _n: Vector3) -> float:
				var fd: Dictionary = foot_of.call(p)
				var an: Vector3 = fd["an"]
				var u := float(ang.call(p, fd)) - 0.5
				var b0 := int(floor(u))
				var t: Array = fd["rim"]
				var top := lerpf(float(t[posmod(b0, nb)]), float(t[posmod(b0 + 1, nb)]), u - floor(u))
				return minf(p.y - (top - rw), rr - Vector2(p.x - an.x, p.z - an.z).length())
			report.append("shoe rims %d" % _code_cut(hs, _dist_of(hs, f_rim), hb, hb + 2))
	# Skin: hair and brows (texture-dark above the neck, detail 2); the hands from just behind the wrist
	# joint are gloves (their own id: dark race mitts in the references).
	var sk_r: Dictionary = sp.get("skin", {})
	var bs: Dictionary = by_name.get(str(sk_r.get("piece", "Body")), {})
	if not bs.is_empty():
		var bb := int(ids.get(str(bs["name"]), 6)) * 8
		if sk_r.has("hair_dark"):
			# F2 (R1: hair as the skin's darkest tone read as a crimson "balaclava" under the helmet): hair has
			# its own id (hair_id, 15: a dark warm-brown ramp in the post pass), and only above hair_line
			# [behind, at the sides] metres relative to the head joint, so 2-3 art px of nape skin show under it
			# from behind (the hair ran down to the collar); darker texels below the line are plain skin.
			var neck_y: float = (J.call("Neck") as Vector3).y
			var head_j: Vector3 = J.call("Head")
			var hl: Array = sk_r.get("hair_line", [])
			var above_line := func(c: Vector3) -> bool:
				if c.y <= neck_y:
					return false
				if hl.size() < 2:
					return true
				var a := atan2(absf(c.x - head_j.x), -(c.z - head_j.z))   # 0 behind, PI in front
				return c.y > head_j.y + lerpf(float(hl[0]), float(hl[1]), smoothstep(0.6, 1.6, a))
			var hcode := int(sk_r["hair_id"]) * 8 if sk_r.has("hair_id") else bb + 2
			report.append("hair %d" % _code_dark(bs, float(sk_r["hair_dark"]), bb, hcode, above_line))
		if sk_r.has("glove_back"):
			var hands: Array = []
			for side in ["Right", "Left"]:
				var wr: Vector3 = J.call(side + "Hand")
				hands.append([wr, (wr - (J.call(side + "ForeArm") as Vector3)).normalized()])
			var gb := float(sk_r["glove_back"])
			var f_glove := func(p: Vector3, _n: Vector3) -> float:
				var d := -1.0
				for h in hands:
					d = maxf(d, (p - (h[0] as Vector3)).dot(h[1]) + gb)
				return d
			report.append("gloves %d" % _code_cut(bs, _dist_of(bs, f_glove), -1, int(sk_r.get("glove_id", 7)) * 8))
		if jr.has("collar_neck") and not neck_segs.is_empty():
			# F1 (criterion 33, "a collar" in the chase crop): the jersey's own neck edge lies on the far side
			# of the rounded upper back from the chase camera (the jersey seen from behind starts 16 cm down
			# the back), so the collar is a standing one painted on the neck skin: within collar_neck [behind,
			# in front] metres above the jersey's neck edge, in the jersey's trim tone. From behind it is the
			# 1-2 art px band at the top of the jersey; side-on a race collar at the base of the neck.
			var cn: Array = jr["collar_neck"]
			var nk2: Vector3 = J.call("Neck")
			var trim := int(ids.get(str(jr.get("piece", "Jersey")), 1)) * 8 + 1
			var f_cn := func(p: Vector3, _n: Vector3) -> float:
				if Vector2(p.x - nk2.x, p.z - nk2.z).length() > 0.13 or p.y < nk2.y - 0.10:
					return -1.0
				var lim := lerpf(float(cn[0]), float(cn[1]), smoothstep(0.9, 2.4, atan2(absf(p.x - nk2.x), -(p.z - nk2.z))))
				return lim - _seg_dist(p, neck_segs)
			report.append("collar on the neck %d" % _code_cut(bs, _dist_of(bs, f_cn), -1, trim))
	# Helmet: straps, buckle and dividers (every part but the shell) and the dark foam / underside are one
	# fixed near-black id; the scalp under the shell takes the shell's id ("cover"); vent slots over the crown
	# and along the sides (detail 2, "slots").
	var hr: Dictionary = sp.get("helmet", {})
	var hm: Dictionary = by_name.get(str(hr.get("piece", "Helmet")), {})
	if not hm.is_empty():
		var h5 := int(ids.get(str(hm["name"]), 5)) * 8
		var dark := int(hr.get("dark_id", 10)) * 8
		# (detail 1 on the dark id marks these loose parts - straps, buckle, cradle - apart from the shell's own dark
		# paint, for the crisp pass's clean helmet; rider.gd's PIECE_SHADER reads it and passes detail 0 on)
		report.append("helmet loose parts %d" % _code_loose(hm, h5, dark + 1))
		if hr.has("foam_dark"):
			var any := func(_c: Vector3) -> bool: return true
			report.append("helmet dark %d" % _code_dark(hm, float(hr["foam_dark"]), h5, dark, any))
		if hr.has("slots") or hr.has("cover"):
			# The shell's extent and highest point (its crown), then per 1 cm column (x, z) the lowest and
			# highest shell point: what lies above a column's lowest shell point is inside the helmet, which
			# the chase and side cameras (both looking down) see only through its real vent holes.
			var idx := _tri_idx(hm)
			var tc: PackedInt32Array = hm["tcode"]
			var hv: PackedVector3Array = hm["v"]
			var lo := Vector3(INF, INF, INF)
			var hi := -lo
			var crown := Vector3(0, -INF, 0)
			for f in tc.size():
				if tc[f] == h5:
					for k in 3:
						var p := hv[idx[f * 3 + k]]
						lo = lo.min(p)
						hi = hi.max(p)
						if p.y > crown.y:
							crown = p
			var cx := (lo.x + hi.x) * 0.5
			if hr.has("cover") and not bs.is_empty():
				# F1 (criterion 23, "no round dark blob reading as an eye"): the hair and scalp under the shell
				# (above the lowest shell point of their 1 cm column, so inside the helmet) take the shell's code.
				# The chase and side cameras both look down, so they see that skin only through the helmet's real
				# vent holes, where it showed as stray dark dots (the side view's "eye"); the painted slots below
				# are the vents now. The hair below the rim (the nape) stays.
				var cols := _shell_columns(hm, lo - Vector3(0.03, 0, 0.03), hi + Vector3(0.03, 0, 0.03))
				var margin := float(hr["cover"])
				var bv: PackedVector3Array = bs["v"]
				var bidx := _tri_idx(bs)
				var btc: PackedInt32Array = bs["tcode"]
				var neck_y2: float = (J.call("Neck") as Vector3).y
				var n_scalp := 0
				var hair_id := int(sk_r.get("hair_id", 6))
				for f in btc.size():
					if int(btc[f]) / 8 != 6 and int(btc[f]) / 8 != hair_id:
						continue
					var c := (bv[bidx[f * 3]] + bv[bidx[f * 3 + 1]] + bv[bidx[f * 3 + 2]]) / 3.0
					if c.y < neck_y2:
						continue
					var lh := _column_at(cols, c)
					if lh.y > lh.x and c.y > lh.x + margin and c.y < lh.y:
						btc[f] = h5
						n_scalp += 1
				bs["tcode"] = btc
				report.append("scalp under the helmet %d" % n_scalp)
			if hr.has("slots"):
				# F1 (criterion 23: "vents as 2-4 parallel dark dashes 1 px wide", chase and side): straight
				# slots cut into the shell, each a convex region. Crown slots ({x, w, z, ny, drop}) run fore and
				# aft over the top and down the back at x from the middle (the chase camera sees them as upright
				# dashes); side slots ({side, w, z, nx}) run fore and aft along both sides at `side` below the
				# crown, front half only (the side camera sees them as level dashes; from behind they are round
				# the corner). z = [front, back] from the crown (+ = forward, model space faces +Z).
				# Every cut is boxed to its slot (_boxed: the first function -1 outside, the rest +1), or each
				# slot's planes would split triangles right across the shell (33k triangles grew to 141k).
				# F2 (R1: "a smooth lilac egg", the 1 px dashes were lost; criterion 23 and 10.jpg's helmet: two
				# staggered rows of dark openings with lit ridges): the crown slots are 3 wide openings over the top
				# and "rear" slots ({rear: x offset, w, y: [top, bottom] below the crown, nz: faces turned at least
				# this far backwards}) 4 openings in the back wall (from behind the top is foreshortened to ~6 art
				# px; the back is a near-upright wall, z alone cannot place anything on it). `lip` (metres): a strip
				# just behind / under the opening coded detail 4, which rider.gd's PIECE_SHADER draws with its
				# normal turned up (a lit lip under each vent; detail 4 never reaches the post pass).
				var n_v := 0
				var n_lip := 0
				var m := 0.015
				for sl in (hr["slots"] as Array):
					var w := float(sl.get("w", 0.014)) * 0.5
					var lip := float(sl.get("lip", 0.0))
					if sl.has("rear"):
						var xr := cx + float(sl["rear"])
						var yt := crown.y - float((sl["y"] as Array)[0])
						var yb := crown.y - float((sl["y"] as Array)[1])
						var nz := float(sl.get("nz", 0.4))
						var zmax := crown.z - 0.06
						var g_l := func(p: Vector3, _n: Vector3) -> float: return p.x - (xr - w)
						var g_r := func(p: Vector3, _n: Vector3) -> float: return (xr + w) - p.x
						var g_t := func(p: Vector3, _n: Vector3) -> float: return yt - p.y
						var g_b := func(p: Vector3, _n: Vector3) -> float: return p.y - yb
						var g_n := func(p: Vector3, n: Vector3) -> float: return minf(zmax - p.z, (-n.z - nz) * 0.05)
						var rl := Vector3(xr - w - m, yb - lip - m, -1e9)
						var rh := Vector3(xr + w + m, yt + m, zmax + m)
						n_v += _code_region(hm, [_boxed(g_l, rl, rh, -1.0), _boxed(g_r, rl, rh, 1.0), _boxed(g_t, rl, rh, 1.0),
							_boxed(g_b, rl, rh, 1.0), _boxed(g_n, rl, rh, 1.0)], h5, h5 + 2)
						if lip > 0.0:
							var g_la := func(p: Vector3, _n: Vector3) -> float: return yb - p.y
							var g_lb := func(p: Vector3, _n: Vector3) -> float: return p.y - (yb - lip)
							n_lip += _code_region(hm, [_boxed(g_l, rl, rh, -1.0), _boxed(g_r, rl, rh, 1.0), _boxed(g_la, rl, rh, 1.0),
								_boxed(g_lb, rl, rh, 1.0), _boxed(g_n, rl, rh, 1.0)], h5, h5 + 4)
						continue
					var zf := crown.z + float((sl["z"] as Array)[0])
					var zb := crown.z + float((sl["z"] as Array)[1])
					var f_zf := func(p: Vector3, _n: Vector3) -> float: return zf - p.z
					var f_zb := func(p: Vector3, _n: Vector3) -> float: return p.z - zb
					if sl.has("side"):
						var yc := crown.y - float(sl["side"])
						var nx := float(sl.get("nx", 0.35))
						var f_lo := func(p: Vector3, _n: Vector3) -> float: return p.y - (yc - w)
						var f_hi := func(p: Vector3, _n: Vector3) -> float: return (yc + w) - p.y
						for s in [1.0, -1.0]:
							var f_s := func(p: Vector3, n: Vector3) -> float: return minf((p.x - cx) * s - 0.03, (n.x * s - nx) * 0.05)
							var bl := Vector3(cx + 0.03 - m if s > 0.0 else -1e9, yc - w - m, zb - m)
							var bh := Vector3(1e9 if s > 0.0 else cx - 0.03 + m, yc + w + m, zf + m)
							n_v += _code_region(hm, [_boxed(f_lo, bl, bh, -1.0), _boxed(f_hi, bl, bh, 1.0), _boxed(f_zf, bl, bh, 1.0),
								_boxed(f_zb, bl, bh, 1.0), _boxed(f_s, bl, bh, 1.0)], h5, h5 + 2)
					else:
						var xc := cx + float(sl["x"])
						var ny := float(sl.get("ny", -0.2))
						var ylo := crown.y - float(sl.get("drop", 0.12))
						var f_l := func(p: Vector3, _n: Vector3) -> float: return p.x - (xc - w)
						var f_r := func(p: Vector3, _n: Vector3) -> float: return (xc + w) - p.x
						var f_y := func(p: Vector3, n: Vector3) -> float: return minf(p.y - ylo, (n.y - ny) * 0.05)
						var bl := Vector3(xc - w - m, ylo - m, zb - m)
						var bh := Vector3(xc + w + m, crown.y + m, zf + m)
						n_v += _code_region(hm, [_boxed(f_l, bl, bh, -1.0), _boxed(f_r, bl, bh, 1.0), _boxed(f_zf, bl, bh, 1.0),
							_boxed(f_zb, bl, bh, 1.0), _boxed(f_y, bl, bh, 1.0)], h5, h5 + 2)
						if lip > 0.0:
							# the strip just behind the opening (from the chase camera: under it)
							var bl2 := Vector3(xc - w - m, ylo - m, zb - lip - m)
							var f_in := func(p: Vector3, _n: Vector3) -> float: return zb - p.z
							var f_out := func(p: Vector3, _n: Vector3) -> float: return p.z - (zb - lip)
							n_lip += _code_region(hm, [_boxed(f_l, bl2, bh, -1.0), _boxed(f_r, bl2, bh, 1.0), _boxed(f_in, bl2, bh, 1.0),
								_boxed(f_out, bl2, bh, 1.0), _boxed(f_y, bl2, bh, 1.0)], h5, h5 + 4)
				report.append("vent slots %d, lips %d (crown at %s)" % [n_v, n_lip, str(crown.snapped(Vector3.ONE * 0.001))])
			if hr.has("under"):
				# F2 (R1: "a 2x1 light glint in the dark foam band can read as an eye"): shell triangles facing
				# down (the rim's underside, seen from behind under the back wall) take the dark parts' id
				var under := float(hr["under"])
				var n_u := 0
				var hn: PackedVector3Array = hm["n"]
				var tcu: PackedInt32Array = hm["tcode"]
				var idu := _tri_idx(hm)
				for f in tcu.size():
					if tcu[f] / 8 == h5 / 8 and hn.size() > idu[f * 3 + 2]:
						var nn := hn[idu[f * 3]] + hn[idu[f * 3 + 1]] + hn[idu[f * 3 + 2]]
						if nn.normalized().y < under:
							tcu[f] = dark
							n_u += 1
				hm["tcode"] = tcu
				report.append("helmet underside %d" % n_u)
	# Codes to vertex colours (a vertex where two codes meet becomes two), and the tally per piece.
	var tally := PackedStringArray()
	for sd in surfs:
		var counts := {}
		for c in (sd["tcode"] as PackedInt32Array):
			counts[c] = int(counts.get(c, 0)) + 1
		var parts := PackedStringArray()
		for c in counts:
			parts.append("%d.%d:%d" % [int(c) / 8, int(c) % 8, int(counts[c])])
		tally.append("%s {%s}" % [str(sd.get("name", "")), ", ".join(parts)])
		_codes_to_colours(sd)
	print("Rider sprite codes (%d ms): %s" % [Time.get_ticks_msec() - t_start, ", ".join(report)])
	print("Rider sprite codes per piece (id.detail:triangles): %s" % "; ".join(tally))

## A region function (for _code_region) that is itself only inside the box lo..hi and `outside` elsewhere,
## so the cut along its zero line stays near one small region instead of crossing the whole surface.
static func _boxed(f: Callable, lo: Vector3, hi: Vector3, outside: float) -> Callable:
	return func(p: Vector3, n: Vector3) -> float:
		if p.x < lo.x or p.y < lo.y or p.z < lo.z or p.x > hi.x or p.y > hi.y or p.z > hi.z:
			return outside
		return f.call(p, n)

## Distance from p to the nearest of the segments [[a, b], ...] (_open_edges' output); INF if none.
static func _seg_dist(p: Vector3, segs: Array) -> float:
	var bd := INF
	for sg in segs:
		var a: Vector3 = sg[0]
		var ab: Vector3 = (sg[1] as Vector3) - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-12), 0.0, 1.0)
		bd = minf(bd, p.distance_to(a + ab * t))
	return bd

## A surface's triangle indices (a list of every vertex in turn when it has none, stored back).
static func _tri_idx(sd: Dictionary) -> PackedInt32Array:
	var idx: PackedInt32Array = sd["idx"] if sd["idx"] != null else PackedInt32Array()
	if idx.is_empty():
		var nv := (sd["v"] as PackedVector3Array).size()
		idx.resize(nv)
		for q in nv:
			idx[q] = q
		sd["idx"] = idx
	return idx

## The triangles of a convex region (every f in fns >= 0) whose code is `from` take the code `to`. Cut
## along each boundary in turn: one cut along min(f, ...) misses a band narrower than the triangles that
## span it (no corner inside), which left the pocket band as a few specks.
static func _code_region(sd: Dictionary, fns: Array, from: int, to: int) -> int:
	var temp := 127   # (id 15, detail 7: no piece uses it)
	_code_cut(sd, _dist_of(sd, fns[0]), from, temp)
	for i in range(1, fns.size()):
		var f: Callable = fns[i]
		var outside := func(p: Vector3, n: Vector3) -> float: return -float(f.call(p, n))
		_code_cut(sd, _dist_of(sd, outside), temp, from)
	return _relabel(sd, temp, to)

## A surface's open edges (used by one triangle only; vertices at one place count as one: seams) whose
## two ends pass `keep`, as [[a, b], ...] positions.
static func _open_edges(sd: Dictionary, keep: Callable) -> Array:
	var vs: PackedVector3Array = sd["v"]
	var idx := _tri_idx(sd)
	var weld := {}
	var wid := PackedInt32Array()
	wid.resize(vs.size())
	for q in vs.size():
		var key := Vector3i((vs[q] * 2000.0).round())
		if not weld.has(key):
			weld[key] = q
		wid[q] = weld[key]
	var count := {}
	for f in range(0, idx.size() - 2, 3):
		for k in 3:
			var a := wid[idx[f + k]]
			var b := wid[idx[f + (k + 1) % 3]]
			var key := mini(a, b) * 2097152 + maxi(a, b)
			count[key] = int(count.get(key, 0)) + 1
	var out: Array = []
	for key in count:
		if int(count[key]) == 1:
			var a := vs[int(key) / 2097152]
			var b := vs[int(key) % 2097152]
			if keep.call(a) and keep.call(b):
				out.append([a, b])
	return out

## Every triangle with code a takes code b; returns how many.
static func _relabel(sd: Dictionary, a: int, b: int) -> int:
	var tc: PackedInt32Array = sd["tcode"]
	var n := 0
	for k in tc.size():
		if tc[k] == a:
			tc[k] = b
			n += 1
	sd["tcode"] = tc
	return n

## f(position, normal) at every vertex of a surface.
static func _dist_of(sd: Dictionary, f: Callable) -> PackedFloat32Array:
	var vs: PackedVector3Array = sd["v"]
	var ns: PackedVector3Array = sd["n"]
	var out := PackedFloat32Array()
	out.resize(vs.size())
	for q in vs.size():
		out[q] = f.call(vs[q], ns[q] if q < ns.size() else Vector3.UP)
	return out

## Cuts every triangle of a surface that crosses dist = 0 along the line, keeping BOTH sides (unlike
## _clip_surface, which drops one), and gives the triangles on the dist >= 0 side whose code is `from`
## (any code: -1) the code `to`. New corners take position, normal, tangent, texture coordinate and skin
## weights from their edge's two ends, exactly as _clip_surface's do. Returns how many triangles (before
## cutting) took the new code.
static func _code_cut(sd: Dictionary, dist: PackedFloat32Array, from: int, to: int) -> int:
	var vs: PackedVector3Array = sd["v"]
	var ns: PackedVector3Array = sd["n"]
	var tg: PackedFloat32Array = sd["t"]
	var uvs: PackedVector2Array = sd["uv"] if sd["uv"] != null else PackedVector2Array()
	var per: int = sd["per"]
	var bones := PackedInt32Array(sd["bones"])
	var wts := PackedFloat32Array(sd["wts"])
	var idx := _tri_idx(sd)
	var tc: PackedInt32Array = sd["tcode"]
	var nv0 := vs.size()
	var has_n := ns.size() == nv0
	var has_t := tg.size() == nv0 * 4
	var has_uv := uvs.size() == nv0
	# one new corner per crossed edge, shared by the triangles on both sides (lambda: Array / Dictionary only)
	var made := {}
	var edges: Array = []
	var cross := func(i: int, j: int) -> int:
		var key := mini(i, j) * 2097152 + maxi(i, j)
		if made.has(key):
			return made[key]
		var at := nv0 + edges.size()
		edges.append([mini(i, j), maxi(i, j)])
		made[key] = at
		return at
	var out := PackedInt32Array()
	var oc := PackedInt32Array()
	var recoded := 0
	for f in tc.size():
		var tri := [idx[f * 3], idx[f * 3 + 1], idx[f * 3 + 2]]
		var c0 := tc[f]
		var cin := to if (from < 0 or c0 == from) else c0
		var ins := [dist[tri[0]] >= 0.0, dist[tri[1]] >= 0.0, dist[tri[2]] >= 0.0]
		var n_in := int(ins[0]) + int(ins[1]) + int(ins[2])
		if cin != c0 and n_in > 0:
			recoded += 1
		if n_in == 3 or n_in == 0:
			out.append(tri[0])
			out.append(tri[1])
			out.append(tri[2])
			oc.append(cin if n_in == 3 else c0)
			continue
		# the corner alone on its side first: it and the two crossings make a triangle, the rest a quad
		var r := 0
		while bool(ins[r]) != (n_in == 1):
			r += 1
		var a: int = tri[r]
		var b: int = tri[(r + 1) % 3]
		var c: int = tri[(r + 2) % 3]
		var ab: int = cross.call(a, b)
		var ac: int = cross.call(a, c)
		var lone := cin if bool(ins[r]) else c0
		var rest := c0 if bool(ins[r]) else cin
		out.append_array(PackedInt32Array([a, ab, ac, ab, b, c, ab, c, ac]))
		oc.append_array(PackedInt32Array([lone, rest, rest]))
	for e in edges:
		var i: int = e[0]
		var j: int = e[1]
		var den := dist[i] - dist[j]
		var t := clampf(dist[i] / den, 0.0, 1.0) if absf(den) > 1e-12 else 0.5
		vs.append(vs[i].lerp(vs[j], t))
		if has_n:
			ns.append(ns[i].lerp(ns[j], t).normalized())
		if has_t:
			var tv := Vector3(tg[i * 4], tg[i * 4 + 1], tg[i * 4 + 2]).lerp(Vector3(tg[j * 4], tg[j * 4 + 1], tg[j * 4 + 2]), t).normalized()
			tg.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tg[i * 4 + 3]]))
		if has_uv:
			uvs.append(uvs[i].lerp(uvs[j], t))
		var bw := {}
		for k in per:
			var bi := bones[i * per + k]
			bw[bi] = float(bw.get(bi, 0.0)) + wts[i * per + k] * (1.0 - t)
			var bj := bones[j * per + k]
			bw[bj] = float(bw.get(bj, 0.0)) + wts[j * per + k] * t
		var total := 0.0
		var picked: Array = []
		for k in per:
			var best := -1
			for bkey in bw:
				if float(bw[bkey]) > 0.0 and (best < 0 or float(bw[bkey]) > float(bw[best])):
					best = bkey
			if best < 0:
				picked.append([0, 0.0])
			else:
				picked.append([best, float(bw[best])])
				total += float(bw[best])
				bw[best] = -1.0
		for k in per:
			bones.append(int(picked[k][0]))
			wts.append(float(picked[k][1]) / total if total > 0.0 else (1.0 if k == 0 else 0.0))
	sd["v"] = vs
	sd["n"] = ns
	sd["t"] = tg
	sd["uv"] = uvs if has_uv else sd["uv"]
	sd["bones"] = bones
	sd["wts"] = wts
	sd["idx"] = out
	sd["tcode"] = oc
	return recoded

## Gives the triangles with code `from` whose texture is darker than `factor` x that piece's median (the
## texture's brightness, Rec.709 on its sRGB values, averaged over four points of the triangle) and whose
## middle passes `keep` the code `to`. Returns how many.
static func _code_dark(sd: Dictionary, factor: float, from: int, to: int, keep: Callable) -> int:
	var mat = sd.get("mat")
	if not (mat is BaseMaterial3D) or (mat as BaseMaterial3D).albedo_texture == null or sd["uv"] == null:
		return 0
	var img := (mat as BaseMaterial3D).albedo_texture.get_image()
	if img == null or img.is_empty():
		return 0
	if img.is_compressed():
		img.decompress()
	var uvs: PackedVector2Array = sd["uv"]
	var vs: PackedVector3Array = sd["v"]
	var idx := _tri_idx(sd)
	var tc: PackedInt32Array = sd["tcode"]
	var w := img.get_width()
	var h := img.get_height()
	var lum := PackedFloat32Array()
	lum.resize(tc.size())
	var pool := PackedFloat32Array()
	for f in tc.size():
		var u0 := uvs[idx[f * 3]]
		var u1 := uvs[idx[f * 3 + 1]]
		var u2 := uvs[idx[f * 3 + 2]]
		var mid := (u0 + u1 + u2) / 3.0
		var acc := 0.0
		for u in [mid, mid.lerp(u0, 0.5), mid.lerp(u1, 0.5), mid.lerp(u2, 0.5)]:
			var c := img.get_pixel(clampi(int(fposmod((u as Vector2).x, 1.0) * w), 0, w - 1),
				clampi(int(fposmod((u as Vector2).y, 1.0) * h), 0, h - 1))
			acc += 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
		lum[f] = acc * 0.25
		if tc[f] == from:
			pool.append(lum[f])
	var med := _median(pool, 0.5)
	var srt := pool.duplicate()
	srt.sort()
	if not srt.is_empty():
		print("Rider sprite codes: %s brightness median %.3f, 2/5/10/20/30%% %.3f %.3f %.3f %.3f %.3f (cut at %.3f)" % [
			str(sd.get("name", "")), med, srt[int(srt.size() * 0.02)], srt[int(srt.size() * 0.05)], srt[int(srt.size() * 0.1)],
			srt[int(srt.size() * 0.2)], srt[int(srt.size() * 0.3)], factor * med])
	var n := 0
	for f in tc.size():
		if tc[f] == from and lum[f] < factor * med:
			if keep.call((vs[idx[f * 3]] + vs[idx[f * 3 + 1]] + vs[idx[f * 3 + 2]]) / 3.0):
				tc[f] = to
				n += 1
	sd["tcode"] = tc
	return n

## Every connected part of a surface but its biggest (vertices at one place count as joined: seams) gets
## the code `to` where its code is `from`: a helmet's straps, buckle and dividers apart from its shell.
static func _code_loose(sd: Dictionary, from: int, to: int) -> int:
	var pv: PackedVector3Array = sd["v"]
	var idx := _tri_idx(sd)
	var tc: PackedInt32Array = sd["tcode"]
	var weld := {}
	var parent: Array = []
	parent.resize(pv.size())
	for q in pv.size():
		var key := Vector3i((pv[q] * 2000.0).round())
		if not weld.has(key):
			weld[key] = q
		parent[q] = weld[key]
	for f in range(0, idx.size() - 2, 3):
		var ra := _uf_find(parent, idx[f])
		for k in [1, 2]:
			var rb := _uf_find(parent, idx[f + k])
			if rb != ra:
				parent[rb] = ra
	var sizes := {}
	for f in tc.size():
		var r := _uf_find(parent, idx[f * 3])
		sizes[r] = int(sizes.get(r, 0)) + 1
	var shell := -1
	for r in sizes:
		if shell < 0 or int(sizes[r]) > int(sizes[shell]):
			shell = r
	var n := 0
	var st := PackedInt32Array()   # (the shell's triangles, for the sprite bake's helmet cover: _shell_columns)
	for f in tc.size():
		if _uf_find(parent, idx[f * 3]) == shell:
			st.append(f)
		elif tc[f] == from:
			tc[f] = to
			n += 1
	sd["tcode"] = tc
	sd["shell_tris"] = st
	var big: Array = sizes.values()
	big.sort()
	big.reverse()
	print("Rider sprite codes: %s has %d parts (triangles: %s)" % [str(sd.get("name", "")), sizes.size(), str(big.slice(0, 6))])
	return n

## HD-2D (F1, the sprite bake's helmet cover): per 1 cm column (x, z) the lowest and highest point of the
## helmet's shell (its biggest part: _code_loose's "shell_tris"), each widened to the 5 x 5 columns round it,
## so a vent hole a column or two across still counts as covered. Box lo..hi (only x and z are used).
static func _shell_columns(sd: Dictionary, lo: Vector3, hi: Vector3) -> Dictionary:
	var cell := 0.01
	var nx := int(ceil((hi.x - lo.x) / cell)) + 1
	var nz := int(ceil((hi.z - lo.z) / cell)) + 1
	var cmin := PackedFloat32Array()
	var cmax := PackedFloat32Array()
	cmin.resize(nx * nz)
	cmax.resize(nx * nz)
	cmin.fill(INF)
	cmax.fill(-INF)
	var vs: PackedVector3Array = sd["v"]
	var idx := _tri_idx(sd)
	for f in (sd.get("shell_tris", PackedInt32Array()) as PackedInt32Array):
		for k in 3:
			var p := vs[idx[f * 3 + k]]
			var i := clampi(int((p.x - lo.x) / cell), 0, nx - 1) + clampi(int((p.z - lo.z) / cell), 0, nz - 1) * nx
			cmin[i] = minf(cmin[i], p.y)
			cmax[i] = maxf(cmax[i], p.y)
	var wmin := cmin.duplicate()
	var wmax := cmax.duplicate()
	for z in nz:
		for x in nx:
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					var xx := x + dx
					var zz := z + dz
					if xx >= 0 and xx < nx and zz >= 0 and zz < nz:
						wmin[x + z * nx] = minf(wmin[x + z * nx], cmin[xx + zz * nx])
						wmax[x + z * nx] = maxf(wmax[x + z * nx], cmax[xx + zz * nx])
	return {"lo": lo, "cell": cell, "nx": nx, "nz": nz, "min": wmin, "max": wmax}

## _shell_columns' (lowest, highest) shell point over the column of p, or (0, -1) outside the helmet.
static func _column_at(cols: Dictionary, p: Vector3) -> Vector2:
	var lo: Vector3 = cols["lo"]
	var cell: float = cols["cell"]
	var x := int(floor((p.x - lo.x) / cell))
	var z := int(floor((p.z - lo.z) / cell))
	var nx: int = cols["nx"]
	if x < 0 or z < 0 or x >= nx or z >= int(cols["nz"]):
		return Vector2(0, -1)
	var mn: float = (cols["min"] as PackedFloat32Array)[x + z * nx]
	var mx: float = (cols["max"] as PackedFloat32Array)[x + z * nx]
	return Vector2(mn, mx) if mx >= mn else Vector2(0, -1)

## The triangle codes into vertex colours: each vertex once per code its triangles carry (so every triangle
## is one flat code), r = (id + 0.5) / 16, g = (detail + 0.5) / 8, b = 0.5 (a baked mesh).
static func _codes_to_colours(sd: Dictionary) -> void:
	var vs: PackedVector3Array = sd["v"]
	var ns: PackedVector3Array = sd["n"]
	var tg: PackedFloat32Array = sd["t"]
	var uvs: PackedVector2Array = sd["uv"] if sd["uv"] != null else PackedVector2Array()
	var per: int = sd["per"]
	var bones = sd["bones"]
	var wts = sd["wts"]
	var idx := _tri_idx(sd)
	var tc: PackedInt32Array = sd["tcode"]
	var nv0 := vs.size()
	var has_n := ns.size() == nv0
	var has_t := tg.size() == nv0 * 4
	var has_uv := uvs.size() == nv0
	var remap := {}
	var ov := PackedVector3Array()
	var on := PackedVector3Array()
	var ot := PackedFloat32Array()
	var ou := PackedVector2Array()
	var ob := PackedInt32Array()
	var ow := PackedFloat32Array()
	var col := PackedColorArray()
	var oi := PackedInt32Array()
	oi.resize(idx.size())
	for f in tc.size():
		var code := tc[f]
		for k in 3:
			var q := idx[f * 3 + k]
			var key := q * 128 + code
			var at: int = remap.get(key, -1)
			if at < 0:
				at = ov.size()
				remap[key] = at
				ov.append(vs[q])
				if has_n:
					on.append(ns[q])
				if has_t:
					ot.append_array(tg.slice(q * 4, q * 4 + 4))
				if has_uv:
					ou.append(uvs[q])
				for e in per:
					ob.append(int(bones[q * per + e]))
					ow.append(float(wts[q * per + e]))
				col.append(Color((code / 8 + 0.5) / 16.0, (code % 8 + 0.5) / 8.0, 0.5, 1.0))
			oi[f * 3 + k] = at
	sd["v"] = ov
	sd["n"] = on if has_n else ns
	sd["t"] = ot if has_t else tg
	sd["uv"] = ou if has_uv else sd["uv"]
	sd["bones"] = ob
	sd["wts"] = ow
	sd["idx"] = oi
	sd["col"] = col

## Index of the skeleton bone whose name (prefix removed) is `suffix`, or -1.
static func _rig_find(sk: Skeleton3D, suffix: String) -> int:
	for i in sk.get_bone_count():
		if _rig_strip(sk.get_bone_name(i)) == suffix:
			return i
	return -1

## Surface arrays with only the vertices its triangles use (a simplified mesh keeps them all).
static func _compact_arrays(arr: Array) -> Array:
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	if idx.is_empty():
		return arr
	var remap := PackedInt32Array()
	remap.resize(vs.size())
	remap.fill(-1)
	var used := PackedInt32Array()
	var nidx := PackedInt32Array()
	nidx.resize(idx.size())
	for t in idx.size():
		var q := idx[t]
		if remap[q] < 0:
			remap[q] = used.size()
			used.append(q)
		nidx[t] = remap[q]
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var nv := used.size()
	var pv := PackedVector3Array()
	pv.resize(nv)
	for k in nv:
		pv[k] = vs[used[k]]
	out[Mesh.ARRAY_VERTEX] = pv
	if arr[Mesh.ARRAY_NORMAL] != null:
		var src_n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var pn := PackedVector3Array()
		pn.resize(nv)
		for k in nv:
			pn[k] = src_n[used[k]]
		out[Mesh.ARRAY_NORMAL] = pn
	if arr[Mesh.ARRAY_TEX_UV] != null:
		var src_u: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var pu := PackedVector2Array()
		pu.resize(nv)
		for k in nv:
			pu[k] = src_u[used[k]]
		out[Mesh.ARRAY_TEX_UV] = pu
	if arr[Mesh.ARRAY_TANGENT] != null:
		var src_t: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		var pt := PackedFloat32Array()
		pt.resize(nv * 4)
		for k in nv:
			for e in 4:
				pt[k * 4 + e] = src_t[used[k] * 4 + e]
		out[Mesh.ARRAY_TANGENT] = pt
	if arr[Mesh.ARRAY_COLOR] != null:
		var src_c: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var pc := PackedColorArray()
		pc.resize(nv)
		for k in nv:
			pc[k] = src_c[used[k]]
		out[Mesh.ARRAY_COLOR] = pc
	if arr[Mesh.ARRAY_BONES] != null and arr[Mesh.ARRAY_WEIGHTS] != null:
		var src_b: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var src_w: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		var pb := PackedInt32Array()
		var pw := PackedFloat32Array()
		pb.resize(nv * 4)
		pw.resize(nv * 4)
		for k in nv:
			for e in 4:
				pb[k * 4 + e] = src_b[used[k] * 4 + e]
				pw[k * 4 + e] = src_w[used[k] * 4 + e]
		out[Mesh.ARRAY_BONES] = pb
		out[Mesh.ARRAY_WEIGHTS] = pw
	out[Mesh.ARRAY_INDEX] = nidx
	return out

## Lit material keeping the model's colour texture and, when the mesh has tangents, its normal map.
## `full` (a rider made of kit pieces, each with its own maps): the roughness / metallic map and the
## model's choice of one- or two-sided faces are kept too; nn = the normal map's size limit.
static func _material_rig(src: Material, n: int, tangents: bool, full := false, nn := 0) -> StandardMaterial3D:
	var m := _material(src, n)
	m.roughness = 0.7
	if tangents and src is BaseMaterial3D and (src as BaseMaterial3D).normal_texture != null:
		m.normal_enabled = true
		m.normal_texture = _cap_to((src as BaseMaterial3D).normal_texture, nn if nn > 0 else n)
	if full and src is BaseMaterial3D:
		var b := src as BaseMaterial3D
		m.resource_name = b.resource_name
		m.cull_mode = b.cull_mode
		if b.roughness_texture != null:
			m.roughness = b.roughness
			m.roughness_texture = _cap_to(b.roughness_texture, n)
			m.roughness_texture_channel = b.roughness_texture_channel
		if b.metallic_texture != null:
			m.metallic = b.metallic
			# (the same image as the roughness map in a glTF file: capped once, shared)
			m.metallic_texture = m.roughness_texture if b.metallic_texture == b.roughness_texture else _cap_to(b.metallic_texture, n)
			m.metallic_texture_channel = b.metallic_texture_channel
	return m

## Trunk chain of the pre-rigged body: pelvis, lower spine, upper spine, chest, each turning about
## its own joint by a growing share of the lean, iterated until the shoulder centre lines up.
static func _trunk_rig(R: Dictionary, hip: Vector3, target: Vector3, lat: Vector3) -> Array:
	var piv := [R["hip_c"], R["spine"], R["spine1"], R["chest_p"]]
	var shc: Vector3 = R["sh_c"]
	var total := frame(target - hip, lat) * frame(shc - (piv[0] as Vector3), Vector3.RIGHT).transposed()
	var xs: Array = [Transform3D(), Transform3D(), Transform3D(), Transform3D()]
	# A model may carry its own shares (kit.json pose "spine": pelvis, lower, upper spine; the chest
	# takes all of it): a flatter back leaves the neck less far to bend.
	var fracs: Array = RIG_FRACS
	if R.has("pose_spine"):
		var sp: Vector3 = R["pose_spine"]
		fracs = [sp.x, sp.y, sp.z, 1.0]
	if spine_shares.x >= 0.0:
		fracs = [spine_shares.x, spine_shares.y, spine_shares.z, 1.0]      # (HD-2D: rider.gd SPINE_SHARES)
	for _it in 4:
		var q := total.get_rotation_quaternion()
		var prev := Transform3D()
		for b in 4:
			var rb := Basis(Quaternion.IDENTITY.slerp(q, float(fracs[b])))
			var p: Vector3 = piv[b]
			var o: Vector3 = hip if b == 0 else prev * p
			prev = Transform3D(rb, o - rb * p)
			xs[b] = prev
		var got: Vector3 = (xs[3] as Transform3D) * shc - hip
		var want := target - hip
		var axis := got.cross(want)
		if axis.length() < 1e-6:
			break
		total = Basis(axis.normalized(), got.angle_to(want)) * total
	return xs

## A collarbone's turn in the chest's frame: forward (shoulders reach for the bars) and, for a model
## that says so (kit.json pose "clav": [forward, up, 0] radians), up towards the ears, as the
## shoulders of a rider leaning on the bars are.
static var clav_up := -1.0      # HD-2D (rider.gd CLAV_UP): the collarbones' turn up, over the model's own (radians)
static var spine_shares := Vector3(-1, -1, -1)   # HD-2D (rider.gd SPINE_SHARES): pelvis / lower / upper spine shares
static var arm_pole := ARM_POLE   # HD-2D (rider.gd GIF_ARM_POLE): the elbows' bend direction for the HD cyclist's pose
static var clav_fwd := -1.0     # HD-2D (rider.gd GIF_CLAV_FWD): the collarbones' turn forward, over the model's own (radians)
static func _clav_basis(R: Dictionary, s: float) -> Basis:
	if R.has("pose_clav"):
		var cv: Vector3 = R["pose_clav"]
		var cu: float = clav_up if clav_up >= 0.0 else cv.y
		var cf: float = clav_fwd if clav_fwd >= 0.0 else cv.x
		return Basis(Vector3.UP, s * cf) * Basis(Vector3.BACK, s * cu)
	return Basis(Vector3.UP, s * (RIG_CLAV if R.has("rig") else CLAV_FWD))

## Fingers and thumb of a model that brings its own grip (kit.json "pose", radians):
##   fc_ix / fc_md / fc_rg / fc_pk = the curl at a finger's three joints with the hands on the hoods,
##   fb_* the same round the bar (drops and tops); fc_th / fb_th = the thumb turning under the palm
##   at its three joints; th_fwd = the thumb swung forward beside the index finger; close = how far
##   the fanned-out fingers of the rest pose close up (0..1).
## Each finger curls about its OWN knuckle axis (square to the finger and to the palm): a relaxed
## hand's fingers fan out by up to 30 degrees, and curled about one fixed axis they twist sideways.
static func _curl_fingers(R: Dictionary, out: Dictionary, xh: Transform3D, n: String, s: float, hood_w: float) -> void:
	var wr: Vector3 = R["wr_" + n]
	var along := ((R["md1_" + n] as Vector3) - wr).normalized()
	var across := ((R["ix1_" + n] as Vector3) - (R["pk1_" + n] as Vector3)).normalized()
	# Out of the palm: down in the T-pose (the palms face the ground).
	var pn := along.cross(across).normalized()
	if pn.y > 0.0:
		pn = -pn
	var md_dir := ((R["md2_" + n] as Vector3) - (R["md1_" + n] as Vector3)).normalized()
	var md_flat := (md_dir - pn * md_dir.dot(pn)).normalized()
	var close: float = float(R.get("pose_close", 0.0))
	for f in ["ix", "md", "rg", "pk"]:
		var on_hood: Vector3 = R["pose_fc_" + f]
		var ang: Vector3 = (R.get("pose_fb_" + f, on_hood) as Vector3).lerp(on_hood, hood_w)
		var pts: Array = [R[f + "1_" + n], R[f + "2_" + n], R[f + "3_" + n]]
		var d := ((pts[1] as Vector3) - (pts[0] as Vector3)).normalized()
		var ax := d.cross(pn).normalized()
		var flat := (d - pn * d.dot(pn)).normalized()
		var swing := flat.signed_angle_to(md_flat, pn) * close
		var prev := xh
		for seg in 3:
			var p: Vector3 = pts[seg]
			var rb := Basis(ax, ang[seg])
			if seg == 0:
				rb = Basis(pn, swing) * rb
			prev = prev * Transform3D(rb, p - rb * p)
			out["%s%d_%s" % [f, seg + 1, n]] = prev
	var th_hood: Vector3 = R.get("pose_fc_th", Vector3(0.45, 0.3, 0.2))
	var th: Vector3 = (R.get("pose_fb_th", th_hood) as Vector3).lerp(th_hood, hood_w)
	var th_fwd: float = float(R.get("pose_th_fwd", 0.0))
	var prev_t := xh
	for seg in 3:
		var key := "th%d_%s" % [seg + 1, n]
		var p: Vector3 = R.get(key, wr)
		var rb := Basis(along, -s * th[seg])
		if seg == 0:
			rb = Basis(pn, s * th_fwd) * rb
		prev_t = prev_t * Transform3D(rb, p - rb * p)
		out[key] = prev_t

## Bone poses (RIG_BONES order) of the pre-rigged body for this frame, from rider.gd's joints.
static func _solve_rig(R: Dictionary, j: Dictionary) -> Array:
	var hip: Vector3 = j["hip"]
	var lat: Vector3 = j["lat"]
	var tr := _trunk_rig(R, hip, j["chest"], lat)
	var xp: Transform3D = tr[0]
	var xc: Transform3D = tr[3]
	var out := {"pelvis": xp, "spine": tr[1], "spine1": tr[2], "chest": xc}
	# Neck: half way between the chest's turn and the head's (a model whose Neck joint is at the
	# base of the neck gives its own share, kit.json pose "neck_share"). Head: looks where rider.gd says.
	var hb: Basis = (j["head_basis"] as Basis).orthonormalized()
	var rn := Basis(xc.basis.orthonormalized().get_rotation_quaternion().slerp(hb.get_rotation_quaternion(),
		float(R.get("pose_neck_share", 0.5))))
	var np: Vector3 = R["neck"]
	var xn := Transform3D(rn, (xc * np) - rn * np)
	var hpv: Vector3 = R["head_p"]
	if j.has("neck_lean"):
		# HD-2D (owner, 2 Dec 2026: "keep tweaking the neck and head position to match the pixel gif"): the neck
		# leans on its own. This rig's Neck joint sits just 2.5 cm under the head's, so turning it moved the head
		# nowhere: the head simply rode on the chest, out along the line of the back (low, far forward, the neck
		# hidden). Now the neck runs from its base at the shoulder line (c7: the rest neck line, NECK_BASE of the
		# way from the shoulders' centre up to the Neck joint, carried by the chest) to the head's joint, leaning
		# j.neck_lean from vertical towards the front; the Neck bone turns half way to the head and moves with
		# its top, so the skin of the neck stretches between the chest and it.
		var shc_r: Vector3 = R["sh_c"]
		var c7r := Vector3(np.x, lerpf(shc_r.y, np.y, NECK_BASE), np.z)
		var c7 := xc * c7r
		var lat_v: Vector3 = (j["lat"] as Vector3).normalized()
		var fwd := Vector3.FORWARD - lat_v * Vector3.FORWARD.dot(lat_v)
		fwd = fwd.normalized()
		var up := lat_v.cross(fwd).normalized()
		var lean: float = j["neck_lean"]
		var ph := c7 + (up * cos(lean) + fwd * sin(lean)) * c7r.distance_to(hpv) * float(j.get("neck_k", 1.0))
		rn = Basis(xc.basis.orthonormalized().get_rotation_quaternion().slerp(hb.get_rotation_quaternion(), 0.5))
		xn = Transform3D(rn, ph - rn * hpv)
		out["neck"] = xn
		out["head"] = Transform3D(hb, ph - hb * hpv)
	else:
		out["neck"] = xn
		out["head"] = Transform3D(hb, (xn * hpv) - hb * hpv)
	var curl_k: float = float(j.get("curl", FINGER_CURL)) / FINGER_CURL
	var palm_d: float = R["palm_d"]
	for s in [1.0, -1.0]:
		var n := "r" if s > 0 else "l"
		# Collarbone: the chest's turn plus RIG_CLAV forward (shoulders reach for the bars).
		var rcl := xc.basis * _clav_basis(R, s)
		var k: Vector3 = R["cl_" + n]
		var xcl := Transform3D(rcl, (xc * k) - rcl * k)
		out["clav_" + n] = xcl
		var sh_r: Vector3 = R["sh_" + n]
		var el_r: Vector3 = R["el_" + n]
		var wr_r: Vector3 = R["wr_" + n]
		var sh := xcl * sh_r
		var hand: Vector3 = j["hand" + n]
		# The hand lies on from the arm, or (rider.gd "hdir": a model with its own hoods grip) along
		# the hood, by how much the hands are on the hoods.
		var hdir := (hand - sh).normalized()
		var hood_w := clampf(float(j.get("hood_w", 1.0)), 0.0, 1.0)
		if j.has("hdir" + n):
			hdir = hdir.slerp((j["hdir" + n] as Vector3).normalized(), hood_w)
		var wrist := hand - hdir * palm_d
		var apole := Vector3(s * arm_pole.x, arm_pole.y, arm_pole.z)
		var el := _ik(sh, wrist, sh_r.distance_to(el_r), el_r.distance_to(wr_r), apole)
		var b := _bend_dir(sh, el, wrist, apole)
		var thumb: Vector3 = j.get("thumb" + n, -b)
		var froll := (-b).lerp(thumb.normalized(), 0.5)
		out["uarm_" + n] = pose_bone(sh_r, el_r - sh_r, Vector3.BACK, sh, el - sh, b)
		out["farm_" + n] = pose_bone(el_r, wr_r - el_r, Vector3.FORWARD, el, wrist - el, froll)
		var xh := pose_bone(wr_r, (R["md1_" + n] as Vector3) - wr_r, Vector3.FORWARD, wrist, hand - wrist, thumb)
		out["hand_" + n] = xh
		# A model with its own grip (kit.json pose "fc_md" ...): every finger about its own knuckles.
		if R.has("pose_fc_md"):
			_curl_fingers(R, out, xh, n, s, hood_w)
		# Fingers curl towards the palm about each joint (the rest axis is Z, so the tips go down
		# whichever side); the thumb closes under the bar about the hand's long axis.
		for f in ([] if R.has("pose_fc_md") else ["ix", "md", "rg", "pk"]):
			var prev := xh
			for seg in 3:
				var key := "%s%d_%s" % [f, seg + 1, n]
				var p: Vector3 = R.get(key, wr_r)
				var rb := Basis(Vector3.BACK, -s * float(RIG_FINGER[seg]) * curl_k)
				prev = prev * Transform3D(rb, p - rb * p)
				out[key] = prev
		var prev_t := xh
		for seg in (0 if R.has("pose_fc_md") else 3):
			var key := "th%d_%s" % [seg + 1, n]
			var p: Vector3 = R.get(key, wr_r)
			var rb := Basis(Vector3.RIGHT, -float(RIG_THUMB[seg]) * curl_k)
			prev_t = prev_t * Transform3D(rb, p - rb * p)
			out[key] = prev_t
		# Leg: the shoe sits on the pedal by the ball of the foot (sole frame from rider.gd), the
		# ankle follows from the model's own foot, the knee from two-bone IK with its own lengths.
		var hp_r: Vector3 = R["hp_" + n]
		var kn_r: Vector3 = R["kn_" + n]
		var an_r: Vector3 = R["an_" + n]
		var hp := xp * hp_r
		var up: Vector3 = (j["up" + n] as Vector3).normalized()
		var fwd: Vector3 = j["fwd" + n]
		fwd = (fwd - up * up.dot(fwd)).normalized()
		var rf := Basis(fwd.cross(up), up, -fwd)
		if R.has("foot_yaw_" + n):
			# (a model whose feet are turned out in its rest pose: turned back, the shoe points ahead)
			rf = rf * Basis(Vector3.UP, float(R["foot_yaw_" + n]))
		var ball_r: Vector3 = R["ball_" + n]
		var xfoot := Transform3D(rf, (j["ball" + n] as Vector3) - rf * ball_r)
		var an := xfoot * an_r
		var l2 := kn_r.distance_to(an_r)
		var lpole := Vector3(s * 0.12, 0.2, -1.0)
		var kn := _ik(hp, an, hp_r.distance_to(kn_r), l2, lpole)
		var kb := _bend_dir(hp, kn, an, lpole)
		var an2 := kn + (an - kn).normalized() * l2   # a leg at full stretch lifts the shoe, never tears
		xfoot.origin += an2 - an
		var xt := pose_bone(hp_r, kn_r - hp_r, Vector3.FORWARD, hp, kn - hp, kb)
		out["thigh_" + n] = xt
		# Half-way hip bone: half the turn from pelvis to thigh, about the hip joint.
		var rh := xp.basis.orthonormalized().slerp(xt.basis.orthonormalized(), 0.5)
		out["hiph_" + n] = Transform3D(rh, hp - rh * hp_r)
		out["shin_" + n] = pose_bone(kn_r, an_r - kn_r, Vector3.FORWARD, kn, an2 - kn, kb)
		out["foot_" + n] = xfoot
	var arr: Array = []
	for bname in RIG_BONES:
		arr.append(out[bname])
	return arr

# --------------------------------------------------------------------------- clips
# A rider that brings clips (the owner's animated cyclist: seated pedalling and climbing out of the
# saddle, one pedal revolution each, baked by tools/import_cyclist_pack.py). They are played through
# the same flat bones as the posed riders: a pose is {q: Array of Quaternion, o: PackedVector3Array},
# one "rest space -> posed space" rotation and origin per RIG_BONES entry. A clip only fits a bike
# with the contact points it was posed on (kit.json clips "fit" = the bike card's "fit"); rider.gd
# blends to the solved pose (solve_pose) for everything the clips don't cover.

## Reads the model's clips (kit.json "clips": {file, fit, seated, standing}) into
## got["clips"] = {frames, fit, seated: {q, o}, standing: {q, o}} (frames x bones entries each, in this
## body's rest frame and size) and got["tables"] (blend_pose's parent / pivot lists); also
## got["pieces"] = kit.json "pieces" (surface name -> kit part) for a rider made of kit pieces.
static func _add_clips(path: String, got: Dictionary, height: float) -> void:
	var kit := _kit_of(path)
	if kit.has("pieces"):
		got["pieces"] = kit["pieces"]
	if kit.get("own_glasses", false):
		got["own_glasses"] = true
	var R: Dictionary = got["rest"]
	var spec: Dictionary = kit.get("clips", {})
	if spec.is_empty() or not R.has("rig"):
		return
	var fpath := path.get_base_dir().path_join(str(spec.get("file", "")))
	var f := FileAccess.open(fpath, FileAccess.READ)
	if f == null:
		push_warning("Rider clips %s not found" % fpath)
		return
	if f.get_buffer(4).get_string_from_ascii() != "VCLP":
		push_warning("Rider clips %s: not a clips file" % fpath)
		return
	var hlen := f.get_32()
	var head = JSON.parse_string(f.get_buffer(hlen).get_string_from_utf8())
	if typeof(head) != TYPE_DICTIONARY:
		return
	var data := f.get_buffer(f.get_length() - f.get_position()).to_float32_array()
	var names: Array = head["bones"]
	var frames := int(head["frames"])
	var nfile := names.size()
	var nb := RIG_BONES.size()
	# File bone -> flat bone; the first that maps wins (the foot, not its toes).
	var src := PackedInt32Array()
	src.resize(nb)
	src.fill(-1)
	for i in nfile:
		var fi := RIG_BONES.find(_rig_bone_for(str(names[i])))
		if fi >= 0 and src[fi] < 0:
			src[fi] = i
	# The file is in the model's own space (x = the rider's left, z = forward); the rest frame is that
	# turned to face -Z and scaled to the rider (kit.json "model_height").
	var k := height / maxf(float(kit.get("model_height", height)), 0.5)
	var turn := Basis(Vector3.UP, PI)
	var pelvis := RIG_BONES.find("pelvis")
	var out := {"frames": frames, "fit": str(spec.get("fit", "")), "scale": k}
	for c in (head["clips"] as Array):
		var off := int(c["offset"])
		var qs: Array = []
		var os := PackedVector3Array()
		qs.resize(frames * nb)
		os.resize(frames * nb)
		for fr in frames:
			var row := fr * nb
			for b in nb:
				var s := src[b]
				if s < 0:
					qs[row + b] = Quaternion.IDENTITY
					os[row + b] = Vector3.ZERO
					continue
				var a := off + (fr * nfile + s) * 12
				var bs := Basis(Vector3(data[a], data[a + 1], data[a + 2]), Vector3(data[a + 3], data[a + 4], data[a + 5]),
					Vector3(data[a + 6], data[a + 7], data[a + 8]))
				qs[row + b] = (turn * bs * turn).orthonormalized().get_rotation_quaternion()
				os[row + b] = turn * Vector3(data[a + 9], data[a + 10], data[a + 11]) * k
			# Half-way hip bones (not in the file): half the turn from pelvis to thigh, about the hip joint.
			for n in ["r", "l"]:
				var th := row + RIG_BONES.find("thigh_" + n)
				var hp_r: Vector3 = R["hp_" + n]
				var rh: Quaternion = (qs[row + pelvis] as Quaternion).slerp(qs[th], 0.5)
				var hh := row + RIG_BONES.find("hiph_" + n)
				qs[hh] = rh
				os[hh] = (qs[th] as Quaternion) * hp_r + os[th] - rh * hp_r
		out[str(c.get("key", c.get("name", "")))] = {"q": qs, "o": os}
	if out.has("seated"):
		got["clips"] = out
		got["tables"] = _blend_tables(R)
		print("Rider clips: %s, %d frames each, fit '%s'" % [fpath.get_file(), frames, str(out["fit"])])

## For blend_pose: each flat bone's parent (-1 = the pelvis) and the rest position of the joint it
## turns about (which its parent carries).
static func _blend_tables(R: Dictionary) -> Dictionary:
	var nb := RIG_BONES.size()
	var parent := PackedInt32Array()
	var piv := PackedVector3Array()
	parent.resize(nb)
	parent.fill(-1)
	piv.resize(nb)
	# [bone, parent, the rest joint it turns about]
	var links: Array = [["pelvis", "", "hip_c"], ["spine", "pelvis", "spine"], ["spine1", "spine", "spine1"],
		["chest", "spine1", "chest_p"], ["neck", "chest", "neck"], ["head", "neck", "head_p"]]
	for n in ["r", "l"]:
		links.append(["clav_" + n, "chest", "cl_" + n])
		links.append(["uarm_" + n, "clav_" + n, "sh_" + n])
		links.append(["farm_" + n, "uarm_" + n, "el_" + n])
		links.append(["hand_" + n, "farm_" + n, "wr_" + n])
		links.append(["thigh_" + n, "pelvis", "hp_" + n])
		links.append(["shin_" + n, "thigh_" + n, "kn_" + n])
		links.append(["foot_" + n, "shin_" + n, "an_" + n])
		links.append(["hiph_" + n, "pelvis", "hp_" + n])
		for fg in ["th", "ix", "md", "rg", "pk"]:
			links.append(["%s1_%s" % [fg, n], "hand_" + n, "%s1_%s" % [fg, n]])
			links.append(["%s2_%s" % [fg, n], "%s1_%s" % [fg, n], "%s2_%s" % [fg, n]])
			links.append(["%s3_%s" % [fg, n], "%s2_%s" % [fg, n], "%s3_%s" % [fg, n]])
	for l in links:
		var i := RIG_BONES.find(str(l[0]))
		parent[i] = RIG_BONES.find(str(l[1])) if str(l[1]) != "" else -1
		piv[i] = R.get(str(l[2]), Vector3.ZERO)
	return {"parent": parent, "piv": piv}

## A clip's pose at a crank phase (0..1 of a revolution; 0 = the LEFT pedal at the top, moving forward).
static func clip_pose(clips: Dictionary, key: String, phase: float) -> Dictionary:
	var c: Dictionary = clips[key]
	var n := int(clips["frames"])
	var nb := RIG_BONES.size()
	var x := fposmod(phase, 1.0) * n
	var i0 := int(x) % n
	var i1 := (i0 + 1) % n
	var f := x - floorf(x)
	var qs: Array = c["q"]
	var os: PackedVector3Array = c["o"]
	var q: Array = []
	var o := PackedVector3Array()
	q.resize(nb)
	o.resize(nb)
	var a := i0 * nb
	var b := i1 * nb
	for i in nb:
		q[i] = (qs[a + i] as Quaternion).slerp(qs[b + i], f)
		o[i] = os[a + i].lerp(os[b + i], f)
	return {"q": q, "o": o}

## solve_pose()'s transforms as a pose.
static func pose_of(xfs: Array) -> Dictionary:
	var q: Array = []
	var o := PackedVector3Array()
	q.resize(xfs.size())
	o.resize(xfs.size())
	for i in xfs.size():
		var t: Transform3D = xfs[i]
		q[i] = t.basis.orthonormalized().get_rotation_quaternion()
		o[i] = t.origin
	return {"q": q, "o": o}

## Pose a (w = 0) blended to pose b (w = 1). Rotations blend bone by bone; positions are rebuilt down
## the skeleton from the pelvis, so no joint comes apart on the way (hands and feet may drift off
## their contacts a little in between).
static func blend_pose(tables: Dictionary, a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	if w <= 0.0:
		return a
	if w >= 1.0:
		return b
	var parent: PackedInt32Array = tables["parent"]
	var piv: PackedVector3Array = tables["piv"]
	var aq: Array = a["q"]
	var bq: Array = b["q"]
	var ao: PackedVector3Array = a["o"]
	var bo: PackedVector3Array = b["o"]
	var nb := parent.size()
	var q: Array = []
	var o := PackedVector3Array()
	q.resize(nb)
	o.resize(nb)
	for i in nb:
		var qi: Quaternion = (aq[i] as Quaternion).slerp(bq[i], w)
		var p := piv[i]
		var at: Vector3
		if parent[i] < 0:
			at = ((aq[i] as Quaternion) * p + ao[i]).lerp((bq[i] as Quaternion) * p + bo[i], w)
		else:
			at = (q[parent[i]] as Quaternion) * p + o[parent[i]]
		q[i] = qi
		o[i] = at - qi * p
	return {"q": q, "o": o}

## HD-2D fork (F1: the pixel sprite's own rider; criterion 25, "helmet and back pixels identical across
## >= 80% of consecutive sprite frames"): a clip's pose averaged over its revolution, the still point
## steady_pose pulls the trunk towards. Per bone the rotation is the normalised sum of the frames'
## quaternions (signs aligned); only the pelvis keeps a position (its joint's mean place), the rest is
## rebuilt down the skeleton by steady_pose. Cached in the clips dictionary.
static func clip_mean(clips: Dictionary, tables: Dictionary, key: String) -> Dictionary:
	var mk := "mean_" + key
	if clips.has(mk):
		return clips[mk]
	var c: Dictionary = clips[key]
	var n := int(clips["frames"])
	var nb := RIG_BONES.size()
	var qs: Array = c["q"]
	var os: PackedVector3Array = c["o"]
	var q: Array = []
	q.resize(nb)
	for b in nb:
		var ref: Quaternion = qs[b]
		var sum := Vector4.ZERO
		for fr in n:
			var qi: Quaternion = qs[fr * nb + b]
			if qi.dot(ref) < 0.0:
				qi = -qi
			sum += Vector4(qi.x, qi.y, qi.z, qi.w)
		sum = sum.normalized()
		q[b] = Quaternion(sum.x, sum.y, sum.z, sum.w)
	var pi := RIG_BONES.find("pelvis")
	var hc: Vector3 = (tables["piv"] as PackedVector3Array)[pi]
	var at := Vector3.ZERO
	for fr in n:
		at += (qs[fr * nb + pi] as Quaternion) * hc + os[fr * nb + pi]
	clips[mk] = {"q": q, "pelvis_at": at / float(n)}
	return clips[mk]

## HD-2D fork (F1): `pose` with its trunk (pelvis, the three spine bones, neck, head, collarbones) pulled
## `k` of the way towards `mean` (clip_mean, or two of them blended), so the clip's sway and head bob
## (seated: head +-15 mm across, 10 mm up and down = about +-1 art px from the chase camera, every crank
## step) shrinks to a fraction of an art pixel. The arms and legs are then re-aimed (_reaim_limb) so the
## hands and feet stay exactly where the clip has them, and the half-way hip bones are rebuilt as the clip
## file's import makes them. Every joint stays joined (positions rebuilt from each bone's parent).
## F2: `k_head` (default k) for the neck and head: above k the neck stays on the chest's joint but is aimed so
## the head joint goes towards where the all-mean trunk (k = 1) puts it, and the head turns to the mean, so at 1
## the head is the same every frame to a fraction of a millimetre (the sprite's helmet stops boiling) and no
## joint parts (moving the neck's root there instead left it 2 mm off the chest's joint).
static func steady_pose(tables: Dictionary, pose: Dictionary, mean: Dictionary, k: float, k_head := -1.0) -> Dictionary:
	if k <= 0.0 and k_head <= 0.0:
		return pose
	if k_head < 0.0:
		k_head = k
	var parent: PackedInt32Array = tables["parent"]
	var piv: PackedVector3Array = tables["piv"]
	var q: Array = (pose["q"] as Array).duplicate()
	var o: Array = Array(pose["o"] as PackedVector3Array)   # (a plain Array: _reaim_limb writes into it)
	var mq: Array = mean["q"]
	var pi := RIG_BONES.find("pelvis")
	var hc := piv[pi]
	# the all-mean chain's bone origins (pelvis at its mean place, every trunk bone at its mean turn)
	var mo := {pi: (mean["pelvis_at"] as Vector3) - (mq[pi] as Quaternion) * hc}
	for nm in ["spine", "spine1", "chest", "neck", "head"]:
		var i := RIG_BONES.find(nm)
		mo[i] = (mq[parent[i]] as Quaternion) * piv[i] + (mo[parent[i]] as Vector3) - (mq[i] as Quaternion) * piv[i]
	var at: Vector3 = ((q[pi] as Quaternion) * hc + (o[pi] as Vector3)).lerp(mean["pelvis_at"], k)
	q[pi] = (q[pi] as Quaternion).slerp(mq[pi], k)
	o[pi] = at - (q[pi] as Quaternion) * hc
	for nm in ["spine", "spine1", "chest", "neck", "head", "clav_r", "clav_l"]:
		var i := RIG_BONES.find(nm)
		var p := piv[i]
		var par := parent[i]
		var kk := k_head if nm == "neck" or nm == "head" else k
		var j_at: Vector3 = (q[par] as Quaternion) * p + (o[par] as Vector3)
		q[i] = (q[i] as Quaternion).slerp(mq[i], kk)
		if nm == "neck" and kk > k:
			# the head joint this neck would carry, turned onto the line to its all-mean place (lerped)
			var ph := piv[RIG_BONES.find("head")]
			var cur: Vector3 = (q[i] as Quaternion) * (ph - p)
			var tgt: Vector3 = (mq[i] as Quaternion) * ph + (mo[i] as Vector3)
			var aim: Vector3 = (j_at + cur).lerp(tgt, (kk - k) / maxf(1.0 - k, 1e-6)) - j_at
			if aim.length() > 1e-6 and cur.length() > 1e-6:
				q[i] = (Quaternion(cur.normalized(), aim.normalized()) * (q[i] as Quaternion)).normalized()
		o[i] = j_at - (q[i] as Quaternion) * p
	for n in ["r", "l"]:
		_reaim_limb(q, o, pose, tables, RIG_BONES.find("uarm_" + n), RIG_BONES.find("farm_" + n), RIG_BONES.find("hand_" + n))
		_reaim_limb(q, o, pose, tables, RIG_BONES.find("thigh_" + n), RIG_BONES.find("shin_" + n), RIG_BONES.find("foot_" + n))
		var th := RIG_BONES.find("thigh_" + n)
		var hh := RIG_BONES.find("hiph_" + n)
		var rh: Quaternion = (q[pi] as Quaternion).slerp(q[th], 0.5)
		o[hh] = (q[th] as Quaternion) * piv[th] + (o[th] as Vector3) - rh * piv[th]
		q[hh] = rh
	return {"q": q, "o": PackedVector3Array(o)}

## steady_pose's limb: bones a (upper arm / thigh) and b (forearm / shin) re-aimed from a's new root joint
## (its steadied parent carries it) to the end joint c (wrist / ankle) where `pose` has it, by two-bone IK
## bending the way the pose bends; each bone turns by the shortest arc from its posed direction, so the
## clip's own twist stays. c (hand / foot) and everything below it are left as posed.
static func _reaim_limb(q: Array, o: Array, pose: Dictionary, tables: Dictionary, a: int, b: int, c: int) -> void:
	var parent: PackedInt32Array = tables["parent"]
	var piv: PackedVector3Array = tables["piv"]
	var pq: Array = pose["q"]
	var po: PackedVector3Array = pose["o"]
	var pa := piv[a]
	var pb := piv[b]
	var pc := piv[c]
	var root: Vector3 = (q[parent[a]] as Quaternion) * pa + (o[parent[a]] as Vector3)
	var root0: Vector3 = (pq[a] as Quaternion) * pa + po[a]
	var mid0: Vector3 = (pq[a] as Quaternion) * pb + po[a]
	var end: Vector3 = (pq[c] as Quaternion) * pc + po[c]
	var line := (end - root0).normalized()
	var pole := (mid0 - root0) - line * line.dot(mid0 - root0)
	var mid := _ik(root, end, pa.distance_to(pb), pb.distance_to(pc), pole)
	var r1 := Quaternion((mid0 - root0).normalized(), (mid - root).normalized())
	q[a] = (r1 * (pq[a] as Quaternion)).normalized()
	o[a] = root - (q[a] as Quaternion) * pa
	var r2 := Quaternion((end - mid0).normalized(), (end - mid).normalized())
	q[b] = (r2 * (pq[b] as Quaternion)).normalized()
	o[b] = mid - (q[b] as Quaternion) * pb

# --------------------------------------------------------------------------- bikes
# A Meshy bike with a fit card (assets/models/bike/<name>/fit.json, see tools/bike_fit_cards.py) is
# analysed once (analyse_bike: triangles sorted into frame / wheels / saddle+post / removed cranks,
# in the card's "bike axes" model units, levelled), then built for a rider (build_bike):
#  - the frame is scaled to a reference 54 cm road bike (wheelbase REF_WHEELBASE and bottom-bracket
#    drop REF_BB_DROP, least squares), times an optional size factor for very short or tall riders;
#  - both wheels are drawn at the same radius (the wheel_r passed in, Rider.WHEEL_R), each scaled
#    about its own hub; the ground is where the wheels touch;
#  - the saddle and the top of the seatpost slide along the post axis (dt, metres; the post stretches)
#    and the saddle slides on its rails (dz, metres, + = back);
#  - the origin is on the ground under the bottom bracket, forward = -Z, like the classic frame.
# Both results are cached (per bike / per fit), so a pool of riders shares them.

const REF_WHEELBASE := 0.98
const REF_BB_DROP := 0.07
static var _analysis := {}     # model path -> analysis
static var _built := {}        # model path|fit key -> built bike

static func fit_card(path: String) -> Dictionary:
	var fp := path.get_base_dir().path_join("fit.json")
	if not FileAccess.file_exists(fp):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(fp))
	return d if typeof(d) == TYPE_DICTIONARY else {}

static func _v3(a) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))

## Analysis of a bike with a fit card (cached): {card, tris: {frame, front, rear, saddle, post}
## (each [verts, normals, uvs], bike-axes model units, levelled), mat, s_ref, and landmarks}.
## Empty when the bike has no card.
static func analyse_bike(path: String) -> Dictionary:
	if _analysis.has(path):
		return _analysis[path]
	var card := fit_card(path)
	if card.is_empty():
		return {}
	if card.get("scene", false):
		return _scene_analyse(path, card)
	var src := _load_merged(path)
	if src == null or src.get_surface_count() == 0:
		return {}
	var lev := Basis(Vector3.RIGHT, deg_to_rad(-float(card.get("pitch_deg_nose_up", 0.0))))
	var L := func(a) -> Vector3: return lev * _v3(a)
	var wf: Dictionary = card["wheel_front"]
	var wr: Dictionary = card["wheel_rear"]
	var hub_f: Vector3 = L.call(wf["hub"])
	var hub_r: Vector3 = L.call(wr["hub"])
	var bb: Vector3 = L.call(card["bb"])
	var sp: Dictionary = card["seatpost"]
	var post_p: Vector3 = L.call(sp["point"])
	var post_d: Vector3 = (lev * _v3(sp["dir_up"])).normalized()
	var post_r: float = float(sp["radius"])
	var box: Dictionary = sp["saddle_box"]
	var cranks: Array = card.get("cranks", [])
	# Wheel membership tests (before levelling: the card's tests are in unlevelled bike axes).
	var in_wheel := func(v: Vector3, w: Dictionary) -> bool:
		var hub := _v3(w["hub"])
		var d := Vector2(v.y - hub.y, v.z - hub.z).length()
		var dx := absf(v.x - float(w["plane_x"]))
		var ring: Array = w["ring_d_dx"]
		var spk: Array = w["spokes_dmin_dx"]
		var core: Array = w["core_d_dx"]
		return (d >= float(ring[0]) and d <= float(ring[1]) and dx <= float(ring[2])) \
			or (d >= float(spk[0]) and d <= float(w["r"]) and dx <= float(spk[1])) \
			or (d <= float(core[0]) and dx <= float(core[1]))
	var in_crank := func(v: Vector3) -> bool:
		for c in cranks:
			var rel := v - _v3(c["centre"])
			var ok := true
			for i in 3:
				if absf(rel.dot(_v3(c["axes"][i]))) > float(c["half"][i]) + float(c["pad"]):
					ok = false
					break
			if ok:
				return true
		return false
	# The chainring (and its spider) is never removed with a crank arm: a triangle wholly inside
	# the ring's own slab (card "chainring": x_range, r about the BB) stays. The arm boxes of the
	# first three cards overlap that slab, and without this they cut a piece out of the ring and
	# most of the spider.
	var ring: Dictionary = card.get("chainring", {})
	var ring_x: Array = ring.get("x_range", [])
	var ring_r: float = float(ring.get("r", 0.0))
	var bb0 := _v3(card["bb"])
	var in_ring := func(v: Vector3) -> bool:
		return ring_x.size() == 2 and v.x >= float(ring_x[0]) - 0.0005 and v.x <= float(ring_x[1]) + 0.0005 \
			and Vector2(v.y - bb0.y, v.z - bb0.z).length() <= ring_r
	# "chainset": slabs about the bottom bracket (x range, radius) holding the rings and spider and
	# each crank arm, modelled with the right arm UP. A triangle wholly inside one slab turns with the
	# cranks (part "ring"); cards without it keep their static chainring.
	var sets: Array = card.get("chainset", [])
	var in_set := func(a: Vector3, b: Vector3, c: Vector3) -> bool:
		for sl in sets:
			var xr: Array = sl["x_range"]
			var rr := float(sl["r"])
			var ok := true
			for v in [a, b, c]:
				if v.x < float(xr[0]) - 0.0003 or v.x > float(xr[1]) + 0.0003 \
						or Vector2(v.y - bb0.y, v.z - bb0.z).length() > rr:
					ok = false
					break
			if ok:
				return true
		return false
	# "paint_uv": the texture rectangles that are frame paint; the frame colour then goes exactly
	# there instead of where the geometric guess (_not_frame_paint) says.
	var paint_uv: Array = card.get("paint_uv", [])
	var in_paint := func(uv: Vector2) -> bool:
		for r in paint_uv:
			if uv.x >= float(r[0]) and uv.x <= float(r[2]) and uv.y >= float(r[1]) and uv.y <= float(r[3]):
				return true
		return false
	var pp0 := _v3(sp["point"])
	var pd0 := _v3(sp["dir_up"]).normalized()
	var in_post := func(v: Vector3) -> bool:
		var t := (v - pp0).dot(pd0)
		var perp := ((v - pp0) - pd0 * t).length()
		return t >= -0.005 and perp <= post_r + 0.002 and absf(v.x) <= 0.02
	var in_saddle := func(v: Vector3) -> bool:
		return v.y >= float(box["y_min"]) and v.z > float(box["z_min"]) and absf(v.x) < float(box["x_max"])
	const PART_NAMES := ["frame", "front", "rear", "saddle", "post"]
	var parts_by_id: bool = bool(card.get("parts_uv2", false))
	var removed := 0
	var mat: Material = null
	# Pass 1: classify every triangle (-1 = removed crank). Pass 2 fills local packed arrays per part
	# (packed arrays inside an Array are copy-on-write, so appending through it would be lost).
	var surf := []   # per surface: [bike-axes verts, normals, uvs, indices, class per triangle]
	if card.has("albedo"):
		mat = _card_material(path, card)
	for si in src.get_surface_count():
		var arr := src.surface_get_arrays(si)
		if mat == null:
			mat = _material(src.surface_get_material(si), 1024)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.is_empty():
			idx.resize(vs.size())
			for q in vs.size():
				idx[q] = q
		var bv := PackedVector3Array()
		bv.resize(vs.size())
		for q in vs.size():
			bv[q] = Vector3(-vs[q].z, vs[q].y, vs[q].x)
		var cls := PackedInt32Array()
		cls.resize(idx.size() / 3)
		# "parts_uv2": the model says what every triangle is (UV2.x: 0 frame, 1 front wheel, 2 rear wheel,
		# 3 saddle, 4 seatpost, 5 a fixed part that is not frame paint, 6 chainset, 7 the bar and stem), as
		# the bikes built up by tools/make_frame_bike.py do; nothing is guessed from where a triangle lies.
		var uv2s: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2] if arr[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		var by_id: bool = parts_by_id and uv2s.size() == vs.size()
		for t in range(0, idx.size() - 2, 3):
			if by_id:
				cls[t / 3] = clampi(roundi(uv2s[idx[t]].x), 0, 7)
				continue
			var a := bv[idx[t]]
			var b := bv[idx[t + 1]]
			var c := bv[idx[t + 2]]
			var part := 0
			var ring_tri: bool = in_ring.call(a) and in_ring.call(b) and in_ring.call(c)
			# "chainset_uv": only triangles textured from that rectangle can be the chainset (a frame
			# assembled from two models: its bottom bracket shell and stays must not turn with the cranks)
			var cs_uv_ok := true
			if card.has("chainset_uv") and not uvs.is_empty():
				var cr: Array = card["chainset_uv"]
				var u0: Vector2 = uvs[idx[t]]
				cs_uv_ok = u0.x >= float(cr[0]) and u0.x <= float(cr[2]) and u0.y >= float(cr[1]) and u0.y <= float(cr[3])
			if not sets.is_empty() and cs_uv_ok and in_set.call(a, b, c):
				part = 6   # the chainset: turns with the cranks
			elif in_crank.call(a) and in_crank.call(b) and in_crank.call(c) and not ring_tri:
				removed += 1
				part = -1
			elif ring_tri:
				part = 5   # frame part, but not frame paint (chainring and spider)
			elif cs_uv_ok and in_wheel.call(a, wf) and in_wheel.call(b, wf) and in_wheel.call(c, wf):
				part = 1   # (with "chainset_uv", only the wheels' own half of the texture can be wheel)
			elif cs_uv_ok and in_wheel.call(a, wr) and in_wheel.call(b, wr) and in_wheel.call(c, wr):
				part = 2
			elif in_saddle.call(a) and in_saddle.call(b) and in_saddle.call(c):
				part = 3
			elif in_post.call(a) and in_post.call(b) and in_post.call(c):
				part = 4
			cls[t / 3] = part
		surf.append([bv, ns, uvs, idx, cls])
	var parts := {}
	if not sets.is_empty() or parts_by_id:
		var rv := PackedVector3Array()
		var rn := PackedVector3Array()
		var ru := PackedVector2Array()
		for sd in surf:
			var bv6: PackedVector3Array = sd[0]
			var ns6: PackedVector3Array = sd[1]
			var uvs6: PackedVector2Array = sd[2]
			var idx6: PackedInt32Array = sd[3]
			var cls6: PackedInt32Array = sd[4]
			for ti in cls6.size():
				if cls6[ti] != 6:
					continue
				for q in [idx6[ti * 3], idx6[ti * 3 + 1], idx6[ti * 3 + 2]]:
					rv.append(lev * bv6[q])
					rn.append(lev * (Vector3(-ns6[q].z, ns6[q].y, ns6[q].x) if not ns6.is_empty() else Vector3.UP))
					ru.append(uvs6[q] if not uvs6.is_empty() else Vector2.ZERO)
		parts["ring"] = [rv, rn, ru]
	for pi in PART_NAMES.size():
		var pv := PackedVector3Array()
		var pn := PackedVector3Array()
		var pu := PackedVector2Array()
		var pf := PackedFloat32Array()   # 1 = may be frame paint (frame triangles but the chainring)
		var pk := PackedFloat32Array()   # 1 = the bar and stem ("parts_uv2" class 7): what a stem change moves
		for sd in surf:
			var bv: PackedVector3Array = sd[0]
			var ns: PackedVector3Array = sd[1]
			var uvs: PackedVector2Array = sd[2]
			var idx: PackedInt32Array = sd[3]
			var cls: PackedInt32Array = sd[4]
			for ti in cls.size():
				if cls[ti] != pi and not (pi == 0 and (cls[ti] == 5 or cls[ti] == 7)):
					continue
				var is_paint := cls[ti] == 0
				if not paint_uv.is_empty():
					is_paint = cls[ti] == 0 and not uvs.is_empty() and in_paint.call(
						(uvs[idx[ti * 3]] + uvs[idx[ti * 3 + 1]] + uvs[idx[ti * 3 + 2]]) / 3.0)
				for q in [idx[ti * 3], idx[ti * 3 + 1], idx[ti * 3 + 2]]:
					pv.append(lev * bv[q])
					pn.append(lev * (Vector3(-ns[q].z, ns[q].y, ns[q].x) if not ns.is_empty() else Vector3.UP))
					pu.append(uvs[q] if not uvs.is_empty() else Vector2.ZERO)
					pf.append(1.0 if is_paint else 0.0)
					pk.append(1.0 if cls[ti] == 7 else 0.0)
		parts[PART_NAMES[pi]] = [pv, pn, pu, pf, pk]
	# Reference scale: wheelbase and bottom-bracket drop (BB below the hub line), least squares.
	var wb := absf(hub_r.z - hub_f.z)
	var drop := (hub_f.y + hub_r.y) * 0.5 - bb.y
	var s_ref := (wb * REF_WHEELBASE + drop * REF_BB_DROP) / maxf(wb * wb + drop * drop, 1e-6)
	var g: Dictionary = card["grips"]
	var an := {"card": card, "tris": parts, "mat": mat, "s_ref": s_ref, "removed": removed,
		"hub_f": hub_f, "hub_r": hub_r, "wheel_rf": float(wf["r"]), "wheel_rr": float(wr["r"]), "bb": bb,
		"post_p": post_p, "post_d": post_d, "post_exposed": float(sp["exposed"]),
		"sit": L.call(card["saddle"]["sit"]), "nose": L.call(card["saddle"]["nose_top"]),
		"tail": L.call(card["saddle"]["tail_top"]),
		"standover": L.call(card["standover"]), "head_top": L.call(card["head_top"]),
		"steer_dir": (lev * _v3(card["steer_dir_up"])).normalized()}
	for k in g:
		an["grip_" + str(k)] = L.call(g[k])
	an["wheels_model"] = str(card.get("wheels", "")) == "model"
	an["spacer_hull"] = _spacer_outline(parts["frame"][0], an["head_top"], an["steer_dir"], s_ref)
	an["ring_card"] = ring_x.size() == 2
	an["paint_uv"] = not paint_uv.is_empty()
	an["parts_by_id"] = parts_by_id
	an["plane_f"] = float(wf["plane_x"])
	an["plane_r"] = float(wr["plane_x"])
	_frame_paint(an, s_ref)
	_analysis[path] = an
	return an

## Garage "Frame colour": which frame triangles are painted frame (not the stem, spacers, bars and
## levers, nor the chainring; saddle, post and wheels are separate parts already) and the frame's
## own paint colour, the colour covering the most frame area (texels are sampled at triangle
## centroids, binned 8 levels per channel), plus a second one on a two-tone frame (at least a fifth
## of the frame). The game recolours texels near those colours on those triangles, so decals,
## cables and grey parts keep theirs.
## What the frame paint test needs (model units for a frame drawn at scale s).
static func _paint_ctx(an: Dictionary, s: float) -> Dictionary:
	var sd: Vector3 = an["steer_dir"]
	return {"ht": an["head_top"], "sd": sd, "fwd": (Vector3.FORWARD - sd * Vector3.FORWARD.dot(sd)).normalized(),
		"cy_tyre": (an["hub_f"] as Vector3).y + float(an["wheel_rf"]) * 1.08,
		"hub_f": an["hub_f"], "hub_r": an["hub_r"], "bb": an["bb"], "ring_card": an.get("ring_card", false),
		"r_axis": 0.06 / s, "r_eps": 0.002 / s, "r_hub": 0.10 / s, "r_mech": 0.23 / s, "mech_fwd": 0.04 / s, "drop": 0.015 / s,
		"r_ring": 0.115 / s, "x_ring": 0.03 / s,
		"plane_f": float(an.get("plane_f", 0.0)), "plane_r": float(an.get("plane_r", 0.0)),
		"r_spoke_f": float(an["wheel_rf"]) * 0.92, "r_spoke_r": float(an["wheel_rr"]) * 0.92, "x_spoke": 0.03 / s}

## True where a frame-part point is not frame paint: the stem, spacers, bars and levers; round the
## hubs (hub shells, rotors, cassette, calipers); spokes; the rear mech hanging below the rear hub
## (kept black, owner, 14 Nov 2026);
## the chainring and spider on the drive side (+x).
static func _not_frame_paint(v: Vector3, c: Dictionary) -> bool:
	var rel: Vector3 = v - (c["ht"] as Vector3)
	var sd: Vector3 = c["sd"]
	var ta := rel.dot(sd)
	var radial_v := rel - sd * ta
	var ahead := radial_v.dot(c["fwd"])
	var r_axis: float = c["r_axis"]
	if ta >= -float(c["r_eps"]) and (radial_v.length() < r_axis or ahead > 0.0):
		return true    # stem, spacers and whatever sits above the head-tube top ahead of it
	if ahead > r_axis and v.y > float(c["cy_tyre"]):
		return true    # bars and levers ahead of the head tube
	var hf: Vector3 = c["hub_f"]
	var hr: Vector3 = c["hub_r"]
	var df := Vector2(v.y - hf.y, v.z - hf.z).length()
	var dr := Vector2(v.y - hr.y, v.z - hr.z).length()
	if df < float(c["r_hub"]) or dr < float(c["r_hub"]):
		return true    # hub shells, rotors, cassette, calipers
	# Spokes a card's wheel test missed (left on the frame): inside the rim, close to the wheel's plane.
	if (df < float(c["r_spoke_f"]) and absf(v.x - float(c["plane_f"])) < float(c["x_spoke"])) \
			or (dr < float(c["r_spoke_r"]) and absf(v.x - float(c["plane_r"])) < float(c["x_spoke"])):
		return true
	if dr < float(c["r_mech"]) and v.y < hr.y - float(c["drop"]) and v.z > hr.z - float(c["mech_fwd"]):
		return true    # rear mech and its cage (behind / below the rear hub; the chainstays come in from the front)
	var bb: Vector3 = c["bb"]
	if v.x > float(c["x_ring"]) and Vector2(v.y - bb.y, v.z - bb.z).length() < float(c["r_ring"]):
		return true    # chainring and spider (a card's ring slab doesn't always hold all of it)
	var dbb := Vector2(v.y - bb.y, v.z - bb.z).length()
	if v.x > 0.022 * float(c["x_ring"]) / 0.03 and dbb > 0.09 * float(c["x_ring"]) / 0.03 and dbb < 0.22 * float(c["x_ring"]) / 0.03 \
			and v.y > bb.y + 0.07 * float(c["x_ring"]) / 0.03 and v.z > bb.z - 0.02 * float(c["x_ring"]) / 0.03:
		return true    # front mech on the seat tube, drive side
	return false

## A triangle is frame paint when its middle is: a fork leg or stay is often one long triangle from
## the crown or BB down to the dropout, and testing its corners lost the whole leg.
static func _paint_tri(a: Vector3, b: Vector3, c: Vector3, ctx: Dictionary) -> bool:
	return not _not_frame_paint((a + b + c) / 3.0, ctx)

static func _frame_paint(an: Dictionary, s: float) -> void:
	an["paint_ref"] = Color(0.1, 0.1, 0.1)
	an["paint_ref_l"] = 0.01
	var mat := an["mat"] as BaseMaterial3D
	if mat == null or mat.albedo_texture == null:
		return
	var img := mat.albedo_texture.get_image()
	if img == null:
		return
	if img.is_compressed():
		img.decompress()
	img = img.duplicate()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var ctx := _paint_ctx(an, s)
	var fr: Array = an["tris"]["frame"]
	var vs: PackedVector3Array = fr[0]
	var uvs: PackedVector2Array = fr[2]
	var pf: PackedFloat32Array = fr[3]
	var area := {}
	var col := {}
	for q in range(0, vs.size() - 2, 3):
		if pf[q] < 0.5:
			continue
		var a := vs[q]
		var b := vs[q + 1]
		var c := vs[q + 2]
		if not an.get("paint_uv", false) and not _paint_tri(a, b, c, ctx):
			continue
		var ar := (b - a).cross(c - a).length()
		var uv := (uvs[q] + uvs[q + 1] + uvs[q + 2]) / 3.0
		var px := clampi(int(fposmod(uv.x, 1.0) * w), 0, w - 1)
		var py := clampi(int(fposmod(uv.y, 1.0) * h), 0, h - 1)
		var o := (py * w + px) * 3
		var k := (data[o] >> 5) * 64 + (data[o + 1] >> 5) * 8 + (data[o + 2] >> 5)
		area[k] = float(area.get(k, 0.0)) + ar
		col[k] = (col.get(k, Vector3.ZERO) as Vector3) + Vector3(data[o], data[o + 1], data[o + 2]) / 255.0 * ar
	var best := -1
	for k in area:
		if best < 0 or float(area[k]) > float(area[best]):
			best = k
	if best < 0:
		return
	var m: Vector3 = (col[best] as Vector3) / float(area[best])
	an["paint_ref"] = Color(m.x, m.y, m.z)
	an["paint_ref_l"] = 0.2126 * pow(m.x, 2.2) + 0.7152 * pow(m.y, 2.2) + 0.0722 * pow(m.z, 2.2)
	var tot := 0.0
	for k in area:
		tot += float(area[k])
	# A two-tone frame: a second colour covering at least a fifth of the frame is paint too.
	var second := -1
	for k in area:
		if k != best and float(area[k]) >= 0.2 * tot and (second < 0 or float(area[k]) > float(area[second])):
			second = k
	if second >= 0 and bool((an.get("card", {}) as Dictionary).get("paint_two_tone", true)):
		var m2: Vector3 = (col[second] as Vector3) / float(area[second])
		an["paint_ref2"] = Color(m2.x, m2.y, m2.z)
		an["paint_ref2_l"] = 0.2126 * pow(m2.x, 2.2) + 0.7152 * pow(m2.y, 2.2) + 0.0722 * pow(m2.z, 2.2)
	var keys := area.keys()
	keys.sort_custom(func(x, y): return float(area[x]) > float(area[y]))
	var top := []
	for k in keys.slice(0, 5):
		var mk: Vector3 = (col[k] as Vector3) / float(area[k])
		top.append("%s %.0f%%" % [Color(mk.x, mk.y, mk.z).to_html(false), 100.0 * float(area[k]) / maxf(tot, 1e-9)])
	print("Bike frame paint: %s%s (colours by frame area: %s)" % [an["paint_ref"].to_html(false),
		(" + " + (an["paint_ref2"] as Color).to_html(false)) if an.has("paint_ref2") else "", ", ".join(top)])

## Outline of the head tube / stem base where spacers go: the frame cut by the plane square to the
## steering axis at the head-tube top, as a convex 2D hull (model units) in the plane's axes
## (x, steer x x). The cut is traced into closed loops (segments joined through the mesh edges
## they cross); the loop round the steering axis is the head tube, small separate loops are cables.
static func _spacer_outline(fv: PackedVector3Array, ht: Vector3, sd: Vector3, s_ref: float) -> PackedVector2Array:
	var e1 := Vector3.RIGHT
	var e2 := sd.cross(e1).normalized()
	var r_max := 0.1 / s_ref
	var point := {}     # edge key -> 2D cut point
	var parent := {}    # union-find over edge keys
	var find := func(k: String) -> String:
		var r := k
		while parent[r] != r:
			r = parent[r]
		parent[k] = r
		return r
	var ekey := func(a: Vector3, b: Vector3) -> String:
		var ka := "%d,%d,%d" % [roundi(a.x * 1e5), roundi(a.y * 1e5), roundi(a.z * 1e5)]
		var kb := "%d,%d,%d" % [roundi(b.x * 1e5), roundi(b.y * 1e5), roundi(b.z * 1e5)]
		return ka + "|" + kb if ka < kb else kb + "|" + ka
	for t in range(0, fv.size() - 2, 3):
		var keys: Array = []
		for e in 3:
			var a := fv[t + e]
			var b := fv[t + (e + 1) % 3]
			var da := (a - ht).dot(sd)
			var db := (b - ht).dot(sd)
			if (da < 0.0) == (db < 0.0):
				continue
			var rel := a.lerp(b, da / (da - db)) - ht
			var q := Vector2(rel.dot(e1), rel.dot(e2))
			if q.length() > r_max:
				continue
			var k: String = ekey.call(a, b)
			if not point.has(k):
				point[k] = q
				parent[k] = k
			keys.append(k)
		if keys.size() == 2:
			var ra: String = find.call(keys[0])
			var rb: String = find.call(keys[1])
			if ra != rb:
				parent[ra] = rb
	if point.size() < 3:
		return PackedVector2Array()
	var loops := {}
	for k in point:
		var r: String = find.call(k)
		if not loops.has(r):
			loops[r] = PackedVector2Array()
		var arr: PackedVector2Array = loops[r]
		arr.append(point[k])
		loops[r] = arr
	# The loop whose outline surrounds the axis (the origin), the biggest such; else the biggest.
	var best := PackedVector2Array()
	var best_round := false
	for r in loops:
		var pts: PackedVector2Array = loops[r]
		if pts.size() < 3:
			continue
		var hull := _hull2d(pts)
		var around := Geometry2D.is_point_in_polygon(Vector2.ZERO, hull)
		if (around and not best_round) or (around == best_round and pts.size() > best.size()):
			best = pts
			best_round = around
	return _hull2d(best)

## Convex hull (counter-clockwise) of 2D points: Andrew's monotone chain.
static func _hull2d(p: PackedVector2Array) -> PackedVector2Array:
	var a := Array(p)
	a.sort_custom(func(u, v): return u.x < v.x or (u.x == v.x and u.y < v.y))
	if a.size() < 3:
		return PackedVector2Array(a)
	var lower: Array = []
	for q in a:
		while lower.size() >= 2 and (lower[lower.size() - 1] - lower[lower.size() - 2]).cross(q - lower[lower.size() - 2]) <= 0.0:
			lower.pop_back()
		lower.append(q)
	var upper: Array = []
	for i in range(a.size() - 1, -1, -1):
		var q: Vector2 = a[i]
		while upper.size() >= 2 and (upper[upper.size() - 1] - upper[upper.size() - 2]).cross(q - upper[upper.size() - 2]) <= 0.0:
			upper.pop_back()
		upper.append(q)
	lower.pop_back()
	upper.pop_back()
	return PackedVector2Array(lower + upper)

## Model (bike axes, levelled) -> rider space (metres; origin on the ground under the BB).
static func _bike_xf(an: Dictionary, s: float, wheel_r: float) -> Transform3D:
	var hub_y: float = ((an["hub_f"] as Vector3).y + (an["hub_r"] as Vector3).y) * 0.5
	var bb: Vector3 = an["bb"]
	var r_draw := (_wheel_draw_r(an, s, wheel_r, "front") + _wheel_draw_r(an, s, wheel_r, "rear")) * 0.5
	return Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3(-bb.x * s, r_draw - hub_y * s, -bb.z * s))

## Radius a wheel is drawn at. Normally the game's standard wheel (wheel_r) whatever the model's
## size; a card with "wheels": "model" keeps the model's own proportion (its wheels scaled with the
## frame), for a frame that hugs its tyres so closely that a standard wheel would cut into it. The
## tyres still touch the ground: the whole bike sits that much lower.
static func _wheel_draw_r(an: Dictionary, s: float, wheel_r: float, part: String) -> float:
	if an.get("wheels_model", false):
		return float(an["wheel_rf" if part == "front" else "wheel_rr"]) * s
	# A smaller frame (k < 1) gets proportionally smaller wheels, so its tyres never cut into it.
	return wheel_r * minf(s / float(an["s_ref"]), 1.0)

## Where the saddle's sit point ends up for a fit (rider space): frame size factor k, post slide dt
## (metres along the post axis, + = up), rail slide dz (metres, + = back). Also the post direction.
static func fit_points(an: Dictionary, wheel_r: float, k: float, dt: float, dz: float) -> Dictionary:
	if an.has("scene"):
		var pd: Vector3 = an["post_d"]
		return {"sit": (an["sit"] as Vector3) * k + pd * dt + Vector3(0, 0, dz), "post_dir": pd,
			"bb": (an["bb"] as Vector3) * k, "hood": (an["grip_hood_right"] as Vector3) * k,
			"post_exposed": float(an["post_exposed"]) * k, "scale": k,
			# what a scene bike sets that the game otherwise fixes: how far its post can come out, and
			# where its pedals are
			"post_max_extra": maxf(float(an["post_inside"]) * k - 0.015, 0.0), "no_spacers": true,
			"pedal_x": float(an["pedal_x"]) * k, "crank": float(an["crank"]) * k, "sole": float(an["sole"]) * k,
			"ball_out": float(an["ball_out"]) * k}
	var s: float = float(an["s_ref"]) * k
	var xf := _bike_xf(an, s, wheel_r)
	var d: Vector3 = an["post_d"]
	return {"sit": xf * (an["sit"] as Vector3) + d * dt + Vector3(0, 0, dz), "post_dir": d,
		"bb": xf * (an["bb"] as Vector3), "hood": xf * (an["grip_hood_right"] as Vector3),
		"post_exposed": float(an["post_exposed"]) * s, "scale": s}

const RAIL := 0.035   # saddle slide on its rails (m each way); more than that leans the post
const SPACER_R := 0.0175   # headset spacer radius (m): a 1 1/8" steerer's spacers are ~35 mm across

## How far the saddle may move back (+) / forward (-) for a fit: the rails, plus leaning the exposed
## post up to 80% of the way to vertical (forward) or 3 cm back.
static func dz_limits(an: Dictionary, wheel_r: float, k: float, dt: float) -> Vector2:
	if an.has("scene"):
		return Vector2(-RAIL, RAIL)   # the rails only: a scene bike's post is not leaned
	var e: float = maxf(float(an["post_exposed"]) * float(an["s_ref"]) * k + dt, 0.0)
	var run: float = absf((an["post_d"] as Vector3).z) * e
	return Vector2(-(RAIL + 0.8 * run), RAIL + 0.03)

## Bike built for one fit (cached). Returns {frame, front, rear: ArrayMesh (wheels about their hub),
## hub_f, hub_r, bb, saddle (sit point on the saddle top), nose, tail, bars (bar clamp), bar_half,
## grips: {hood/tops/drops: {1.0: right, -1.0: left}}, standover, head_top, steer_dir, scale}.
static func build_bike(path: String, an: Dictionary, wheel_r: float, k: float, dt: float, dz: float,
		bar_dz: float = 0.0, rise: float = 0.0) -> Dictionary:
	var key := "%s|%.3f|%.3f|%.3f|%.3f|%.3f|%.3f" % [path, wheel_r, k, dt, dz, bar_dz, rise]
	if _built.has(key):
		return _built[key]
	if an.has("scene"):
		_built[key] = _scene_build(an, k, dt, dz, bar_dz)
		return _built[key]
	var s: float = float(an["s_ref"]) * k
	var xf := _bike_xf(an, s, wheel_r)
	# Cockpit (stem + bars): frame vertices ahead of the head-tube top and above the tyre move back by
	# bar_dz (+ = a shorter stem, - = longer), blended in over the first 6 cm ahead of the head tube
	# (stem height only; lower parts there, the fork crown, stay; bars and levers move whole).
	var ht: Vector3 = an["head_top"]
	var cz0: float = ht.z
	var cz1: float = ht.z - 0.06 / s
	var cy_stem: float = ht.y - 0.02 / s
	var cy_tyre: float = (an["hub_f"] as Vector3).y + float(an["wheel_rf"]) * 1.08
	# Spacers: `rise` metres of headset spacers lift the whole stem, bars and levers up the steering
	# axis (so they also come back a little, as on a real bike). What rises: everything above the
	# head-tube top's plane (square to the steering axis) that isn't behind the stem, plus the
	# cockpit ahead and above the tyre, except the head tube and fork round the axis below the plane.
	var sd: Vector3 = an["steer_dir"]
	var r_eps: float = 0.002 / s
	var r_axis: float = 0.06 / s
	var pd: Vector3 = an["post_d"]
	var pp: Vector3 = an["post_p"]
	var exposed: float = float(an["post_exposed"])
	var hubs := {"front": xf * (an["hub_f"] as Vector3), "rear": xf * (an["hub_r"] as Vector3)}
	var radii := {"front": float(an["wheel_rf"]), "rear": float(an["wheel_rr"])}
	var out := {}
	var tris: Dictionary = an["tris"]
	var frame_st := SurfaceTool.new()
	frame_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part in ["frame", "saddle", "post", "front", "rear"]:
		var arrs: Array = tris[part]
		var vs: PackedVector3Array = arrs[0]
		var ns: PackedVector3Array = arrs[1]
		var uvs: PackedVector2Array = arrs[2]
		var st := frame_st
		var wheel: bool = part == "front" or part == "rear"
		if wheel:
			st = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var hub_m: Vector3 = an["hub_f"] if part == "front" else an["hub_r"]
		var pf: PackedFloat32Array = arrs[3] if arrs.size() > 3 else PackedFloat32Array()
		var pk: PackedFloat32Array = arrs[4] if arrs.size() > 4 else PackedFloat32Array()
		var by_id: bool = bool(an.get("parts_by_id", false))
		var paint := 0.0
		var pctx := _paint_ctx(an, s)
		for q in vs.size():
			var v := vs[q]
			if not wheel and q % 3 == 0:
				# Vertex colour R: 1 on painted frame triangles (Garage "Frame colour").
				paint = 0.0
				if part == "frame" and q + 2 < vs.size() and pf.size() == vs.size() and pf[q] > 0.5 \
						and (an.get("paint_uv", false) or _paint_tri(vs[q], vs[q + 1], vs[q + 2], pctx)):
					paint = 1.0
			if not wheel:
				st.set_color(Color(paint, 0.0, 0.0))
			var p: Vector3
			if wheel:
				# Each wheel at the common radius about its own hub; vertices relative to the hub.
				p = (v - hub_m) * (_wheel_draw_r(an, s, wheel_r, part) / float(radii[part]))
			else:
				p = xf * v
				var cockpit := v.z < cz0 and (v.y > cy_stem or (v.y > cy_tyre and v.z < cz1))
				if by_id:
					# the model says which triangles are the bar and stem (a fat head tube's front face
					# lies in the guessed zone too, and was dragged out into fins with the stem)
					cockpit = pk.size() == vs.size() and pk[q] > 0.5
				if part == "frame" and bar_dz != 0.0 and cockpit:
					var tt := clampf((cz0 - v.z) / (cz0 - cz1), 0.0, 1.0)
					p.z += bar_dz * tt * tt * (3.0 - 2.0 * tt)
				if part == "frame" and rise > 0.0:
					var ta := (v - ht).dot(sd)
					var radial := ((v - ht) - sd * ta).length()
					# Above the cut: the stem clamp all round the axis (an aero clamp reaches well
					# behind it), and anything further forward.
					var above := ta >= -r_eps and (radial < r_axis or v.z < cz0)
					var head_tube := ta < -r_eps and radial < r_axis
					if (cockpit if by_id else (above or (cockpit and not head_tube))):
						p += sd * rise
				if part == "saddle":
					p += pd * dt + Vector3(0, 0, dz)
				elif part == "post":
					# The exposed post shortens / stretches with dt and leans by the part of dz the
					# rails can't take (its foot stays in the seat tube).
					var t := (v - pp).dot(pd)
					var f := clampf(t / maxf(exposed, 1e-4), 0.0, 1.0)
					p += (pd * dt + Vector3(0, 0, dz - clampf(dz, -RAIL, RAIL))) * f
			st.set_normal(ns[q])
			st.set_uv(uvs[q])
			st.add_vertex(p)
		if wheel:
			var m := st.commit()
			if m.get_surface_count() > 0:
				m.surface_set_material(0, an["mat"])
			out[part] = m
	var fm := frame_st.commit()
	if fm.get_surface_count() > 0:
		fm.surface_set_material(0, an["mat"])
	out["frame"] = fm
	if tris.has("ring") and not (tris["ring"][0] as PackedVector3Array).is_empty():
		# The chainset, relative to the bottom bracket: rider.gd hangs it on the turning crankset.
		var ring_st := SurfaceTool.new()
		ring_st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rvs: PackedVector3Array = tris["ring"][0]
		var rns: PackedVector3Array = tris["ring"][1]
		var ruv: PackedVector2Array = tris["ring"][2]
		var bb_m: Vector3 = xf * (an["bb"] as Vector3)
		for q in rvs.size():
			ring_st.set_normal(rns[q])
			ring_st.set_uv(ruv[q])
			ring_st.add_vertex(xf * rvs[q] - bb_m)
		var rm := ring_st.commit()
		rm.surface_set_material(0, an["mat"])
		out["ring"] = rm
	out["hub_f"] = hubs["front"]
	out["hub_r"] = hubs["rear"]
	out["bb"] = xf * (an["bb"] as Vector3)
	var slide := pd * dt + Vector3(0, 0, dz)
	out["saddle"] = xf * (an["sit"] as Vector3) + slide
	out["nose"] = xf * (an["nose"] as Vector3) + slide
	out["tail"] = xf * (an["tail"] as Vector3) + slide
	var bar_shift := Vector3(0, 0, bar_dz) + sd * rise
	out["bars"] = xf * (an["grip_bar_clamp"] as Vector3) + bar_shift
	var grips := {}
	for kind in ["hood", "tops", "drops"]:
		grips[kind] = {1.0: xf * (an["grip_%s_right" % kind] as Vector3) + bar_shift,
			-1.0: xf * (an["grip_%s_left" % kind] as Vector3) + bar_shift}
	out["grips"] = grips
	out["bar_half"] = absf((grips["hood"][1.0] as Vector3).x - (grips["hood"][-1.0] as Vector3).x) * 0.5
	out["standover"] = xf * (an["standover"] as Vector3)
	out["head_top"] = xf * (an["head_top"] as Vector3)
	out["steer_dir"] = an["steer_dir"]
	out["scale"] = s
	out["wheel_r"] = _wheel_draw_r(an, s, wheel_r, "rear")   # for the wheels' spin rate
	out["post_exposed"] = exposed * s + dt
	out["fit"] = Vector3(k, dt, dz)   # frame size factor, post slide, saddle slide (for debug_info)
	out["paint_ref"] = an.get("paint_ref", Color(0.1, 0.1, 0.1))
	out["paint_ref_l"] = an.get("paint_ref_l", 0.01)
	if an.has("paint_ref2"):
		out["paint_ref2"] = an["paint_ref2"]
		out["paint_ref2_l"] = an["paint_ref2_l"]
	out["paint_hue"] = bool((an.get("card", {}) as Dictionary).get("paint_hue", false))
	out["bar_dz"] = bar_dz
	# The spacer stack rider.gd draws: from the head-tube top up the steering axis.
	out["rise"] = rise
	# Its outline is the head tube's own at the cut (aero bikes get aero spacers), 1 mm proud so the
	# stretched faces of the lifted stem base stay hidden inside it.
	var hull_m := PackedVector2Array()
	var src_hull: PackedVector2Array = an.get("spacer_hull", PackedVector2Array())
	if src_hull.size() >= 3:
		var c := Vector2.ZERO
		for q in src_hull:
			c += q * s
		c /= src_hull.size()
		for q in src_hull:
			var qm := q * s
			hull_m.append(c + (qm - c) * (1.0 + 0.001 / maxf((qm - c).length(), 1e-4)))
	out["spacer"] = {"base": out["head_top"], "dir": sd, "len": rise, "r": SPACER_R * k,
		"e1": Vector3.RIGHT, "e2": sd.cross(Vector3.RIGHT).normalized(), "hull": hull_m}
	_built[key] = out
	return out

# --------------------------------------------------------------------------- scene bikes
# A bike that arrives as a jointed scene (fit card "scene": true; the owner's bikes-and-rider pack,
# installed by tools/import_cyclist_pack.py): every part is its own node under pivots - Lean (tips
# the bike about the line its tyres stand on), Crank (-> Crankset, Pedal_L, Pedal_R), Axle_Front /
# Axle_Rear (-> the wheels), SteeringAxis > Steering (-> Fork, Cockpit, Axle_Front). Nothing is cut
# up: rider.gd instances the scene (turned to face -Z, scaled by the frame size factor) and turns the
# pivots itself. The card's points are in the pack's axes (x = the rider's left, z = forward); here
# they become rider.gd's (+X right, -Z forward), at scale 1.

static func _scene_analyse(path: String, card: Dictionary) -> Dictionary:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.base_path = path.get_base_dir()
	if doc.append_from_file(path, state, 8) != OK:
		push_warning("Could not read bike %s" % path)
		return {}
	var scene := doc.generate_scene(state)
	if scene == null:
		return {}
	# (the bike's own clips are in the card as tables; rider.gd turns the pivots from those)
	for ap in scene.find_children("*", "AnimationPlayer", true, false):
		ap.get_parent().remove_child(ap)
		ap.free()
	var an := {"scene": true, "card": card, "s_ref": 1.0}
	# The cockpit's mesh and the steering frame it is modelled in, for a stem made longer / shorter.
	var ck := scene.find_child("Cockpit", true, false) as MeshInstance3D
	var sa := scene.find_child("SteeringAxis", true, false) as Node3D
	if ck != null and sa != null:
		an["cockpit"] = ck.mesh
		an["steer_basis"] = _node_global(sa, scene).basis.orthonormalized()
	for n in scene.find_children("*", "", true, false):
		n.owner = scene
	var ps := PackedScene.new()
	var err := ps.pack(scene)
	scene.free()
	if err != OK:
		push_warning("Could not pack bike scene %s" % path)
		return {}
	an["packed"] = ps
	# Card point (pack axes) -> rider.gd's axes; the fallbacks are already in rider.gd's.
	var G := func(key: String, fallback: Vector3) -> Vector3:
		if not card.has(key):
			return fallback
		var v := _v3(card[key])
		return Vector3(-v.x, v.y, -v.z)
	an["bb"] = G.call("bb", Vector3(0, 0.27, 0))
	an["hub_f"] = G.call("front_axle", Vector3(0, 0.34, -0.577))
	an["hub_r"] = G.call("rear_axle", Vector3(0, 0.34, 0.404))
	var sit: Vector3 = G.call("saddle_top", Vector3(0, 0.956, 0.203))
	an["sit"] = sit
	an["nose"] = G.call("saddle_nose", sit + Vector3(0, -0.006, -0.165))
	an["tail"] = G.call("saddle_tail", sit + Vector3(0, 0.006, 0.1))
	an["hip"] = G.call("hip", sit + Vector3(0, 0.095, 0.012))
	an["post_d"] = (G.call("seat_dir", Vector3(0, 0.9588, 0.284)) as Vector3).normalized()
	an["post_exposed"] = float(card.get("post_exposed", 0.12))
	an["post_inside"] = float(card.get("post_inside", 0.05))
	for kind in ["hood", "tops", "drops"]:
		# (the card gives the left one)
		var p: Vector3 = G.call(kind, Vector3(-0.2, 0.9, -0.55))
		an["grip_%s_left" % kind] = Vector3(-absf(p.x), p.y, p.z)
		an["grip_%s_right" % kind] = Vector3(absf(p.x), p.y, p.z)
	var head_top: Vector3 = G.call("head_top", Vector3(0, 0.81, -0.386))
	an["grip_bar_clamp"] = G.call("bar_clamp", head_top + Vector3(0, 0.06, -0.085))
	an["head_top"] = head_top
	var sdir: Vector3 = (G.call("steer_dir", Vector3(0, 0.9563, 0.2924)) as Vector3).normalized()
	an["steer_dir"] = sdir
	an["steer_pivot"] = G.call("steer_pivot", head_top - sdir * 0.14)
	an["standover"] = G.call("standover", Vector3(0, 0.77, -0.02))
	an["wheel_rf"] = float(card.get("wheel_r", 0.34))
	an["wheel_rr"] = float(card.get("wheel_r", 0.34))
	an["crank"] = float(card.get("crank", 0.1725))
	an["pedal_x"] = float(card.get("pedal_x", 0.135))
	an["sole"] = float(card.get("sole_above_axle", 0.014))
	an["ball_out"] = float(card.get("ball_out", 0.0126))
	an["clips"] = card.get("clips", {})
	# Its other wheel pair, when it has one (wheels/wheel_front_50.glb and wheel_rear_50.glb: the same
	# tyre, hub and radius with a 50 mm carbon rim; Garage > Wheels, Settings.wheel_set "deep").
	var deep := {}
	for part in [["front", "wheel_front_50.glb"], ["rear", "wheel_rear_50.glb"]]:
		var wm := _first_mesh(path.get_base_dir().path_join("wheels").path_join(str(part[1])))
		if wm != null:
			deep[part[0]] = wm
	if deep.size() == 2:
		an["wheels_deep"] = deep
	_analysis[path] = an
	print("Bike scene: %s (%s)" % [path.get_file(), str(card.get("label", ""))])
	return an

## The first mesh in a model file (a single part, such as a wheel), with its materials; null if none.
static func _first_mesh(path: String) -> Mesh:
	if not FileAccess.file_exists(path):
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.base_path = path.get_base_dir()
	if doc.append_from_file(path, state, 8) != OK:
		return null
	var scene := doc.generate_scene(state)
	if scene == null:
		return null
	var out: Mesh = null
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		out = (n as MeshInstance3D).mesh
		break
	scene.free()
	return out

## A scene bike for one fit: the scene itself plus where things are for this rider (rider.gd's axes,
## metres): frame size factor k (the whole bike, wheels and all), the saddle moved along its post
## (dt) and rails (dz), the bars moved back (bar_dz, + = a shorter stem). Same keys as build_bike's
## result where they mean the same, and: scene (PackedScene), slide (the saddle's move), hip (the
## pack rider's hip joints when seated), pedal_x / crank / sole / ball_out, clips (pedal tilt and bike
## lean tables), clip_fit (the card's "fit" while nothing has been moved, else "").
static func _scene_build(an: Dictionary, k: float, dt: float, dz: float, bar_dz: float) -> Dictionary:
	var card: Dictionary = an["card"]
	var pd: Vector3 = an["post_d"]
	var slide := pd * dt + Vector3(0, 0, dz)
	var bar_shift := Vector3(0, 0, bar_dz)
	var out := {"scene": an["packed"], "card": card, "scale": k, "slide": slide, "bar_dz": bar_dz, "rise": 0.0}
	out["hub_f"] = (an["hub_f"] as Vector3) * k
	out["hub_r"] = (an["hub_r"] as Vector3) * k
	out["bb"] = (an["bb"] as Vector3) * k
	out["saddle"] = (an["sit"] as Vector3) * k + slide
	out["nose"] = (an["nose"] as Vector3) * k + slide
	out["tail"] = (an["tail"] as Vector3) * k + slide
	out["hip"] = (an["hip"] as Vector3) * k + slide
	out["bars"] = (an["grip_bar_clamp"] as Vector3) * k + bar_shift
	var grips := {}
	for kind in ["hood", "tops", "drops"]:
		grips[kind] = {1.0: (an["grip_%s_right" % kind] as Vector3) * k + bar_shift,
			-1.0: (an["grip_%s_left" % kind] as Vector3) * k + bar_shift}
	out["grips"] = grips
	out["bar_half"] = absf((grips["hood"][1.0] as Vector3).x)
	out["standover"] = (an["standover"] as Vector3) * k
	out["head_top"] = (an["head_top"] as Vector3) * k
	out["steer_dir"] = an["steer_dir"]
	out["wheel_r"] = float(an["wheel_rr"]) * k
	out["post_exposed"] = float(an["post_exposed"]) * k + dt
	out["fit"] = Vector3(k, dt, dz)
	out["pedal_x"] = float(an["pedal_x"]) * k
	out["crank"] = float(an["crank"]) * k
	out["sole"] = float(an["sole"]) * k
	out["ball_out"] = float(an["ball_out"]) * k
	out["clips"] = an["clips"]
	if an.has("wheels_deep"):
		out["wheels_deep"] = an["wheels_deep"]
	var moved := absf(dt) > 0.0005 or absf(dz) > 0.0005 or absf(bar_dz) > 0.0005
	out["clip_fit"] = "" if moved else str(card.get("fit", ""))
	# A shorter / longer stem: the cockpit's vertices move along the bike (in the steering node's own
	# frame), blended in over the middle of the stem, so the clamp stays on the steerer.
	if absf(bar_dz) > 0.0005 and an.has("cockpit") and card.has("bar_clamp") and card.has("steer_pivot"):
		var sb: Basis = an["steer_basis"]
		var local := sb.inverse() * Vector3(0, 0, -bar_dz / k)   # rider space back = the pack's -z
		var zc: float = (sb.inverse() * (_v3(card["bar_clamp"]) - _v3(card["steer_pivot"]))).z
		out["cockpit_mesh"] = _shift_mesh(an["cockpit"], local, 0.25 * zc, 0.75 * zc)
	return out

## A copy of the mesh with its vertices moved by `off`, none of it at z <= z0, all of it from z1 on.
static func _shift_mesh(src: Mesh, off: Vector3, z0: float, z1: float) -> ArrayMesh:
	var out := ArrayMesh.new()
	for si in src.get_surface_count():
		var arr := src.surface_get_arrays(si)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for q in vs.size():
			var t := clampf((vs[q].z - z0) / maxf(z1 - z0, 1e-4), 0.0, 1.0)
			vs[q] += off * (t * t * (3.0 - 2.0 * t))
		arr[Mesh.ARRAY_VERTEX] = vs
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		out.surface_set_material(si, src.surface_get_material(si))
		if src is ArrayMesh:
			out.surface_set_name(si, (src as ArrayMesh).surface_get_name(si))
	return out

## Old entry point, kept for bikes without a fit card (extreme-vertex guesses; less accurate).
static func load_bike(path: String, wheel_r: float, rear_z: float) -> Dictionary:
	return _load_bike_legacy(path, wheel_r, rear_z)
# --------------------------------------------------------------------------- bikes without a fit card
## Bike model fitted to rider.gd: {frame, front, rear: ArrayMesh (wheels about their hub),
## hub_f, hub_r, bb, saddle, bars: Vector3 in rider space, bar_half: float}.
static func _load_bike_legacy(path: String, wheel_r: float, rear_z: float) -> Dictionary:
	var src := _load_merged(path)
	if src == null or src.get_surface_count() == 0:
		return {}
	var all := PackedVector3Array()
	for i in src.get_surface_count():
		all.append_array(src.surface_get_arrays(i)[Mesh.ARRAY_VERTEX])
	var ground := 1e9
	var i0 := 0
	var i1 := 0
	for k in all.size():
		ground = minf(ground, all[k].y)
		if all[k].x < all[i0].x:
			i0 = k
		if all[k].x > all[i1].x:
			i1 = k
	var r := all[i0].y - ground             # front tyre's front-most point is at hub height
	var hub_f := Vector2(all[i0].x + r, ground + r)
	var hub_r := Vector2(all[i1].x - r, ground + r)   # same wheel size front and rear
	var lo := minf(hub_f.x, hub_r.x)
	var hi := maxf(hub_f.x, hub_r.x)
	var bx := PackedFloat32Array()
	var by := PackedFloat32Array()
	for v in all:
		if v.x > lo + 0.25 * (hi - lo) and v.x < hi - 0.15 * (hi - lo) and v.y < ground + 1.1 * r and v.y > ground + 0.3 * r:
			bx.append(v.x)
			by.append(v.y)
	var bb := Vector2(_median(bx, (lo + hi) * 0.5), _median(by, ground + r * 0.8))
	var saddle := Vector3(0, -1e9, 0)
	var bars := Vector3(0, -1e9, 0)
	for v in all:
		if v.x > bb.x and v.x < bb.x + 0.6 * (hub_r.x - bb.x) and v.y > saddle.y:
			saddle = v
		if v.x < bb.x and v.y > bars.y:
			bars = v
	var bar_half := 0.0
	for v in all:
		if v.x < bb.x - 0.1 * r and v.y > bars.y - 0.15 * r:
			bar_half = maxf(bar_half, absf(v.z))
	var k := r / 0.21                       # model units of a ~0.21 radius wheel
	var ring_z := PackedFloat32Array()
	for v in all:
		var d := Vector2(v.x, v.y).distance_to(hub_f)
		if d > 0.85 * r and d < r:
			ring_z.append(v.z)
	var wheel_z := _median(ring_z)
	var s := wheel_r / r
	var off := Vector3(0, -ground * s, rear_z - hub_r.x * s)
	var to_rider := func(p: Vector3) -> Vector3: return Vector3(-p.z, p.y, p.x) * s + off
	var hubf3: Vector3 = to_rider.call(Vector3(hub_f.x, hub_f.y, wheel_z))
	var hubr3: Vector3 = to_rider.call(Vector3(hub_r.x, hub_r.y, wheel_z))
	# Tyre and rim (outer ring) may be a little wider; nearer the hub only what's right in the wheel
	# plane (spokes, hub shell) spins, so brake calipers and fork ends stay put.
	var in_wheel := func(v: Vector3, hub: Vector2) -> bool:
		var d := Vector2(v.x, v.y).distance_to(hub)
		var dz := absf(v.z - wheel_z)
		return d <= 1.04 * r and ((d >= 0.8 * r and dz <= 0.026 * k) or dz <= 0.014 * k)
	var in_crank := func(v: Vector3) -> bool:
		return Vector2(v.x, v.y).distance_to(bb) <= 0.135 * k and absf(v.z - wheel_z) >= 0.022 * k
	var sts := [SurfaceTool.new(), SurfaceTool.new(), SurfaceTool.new()]   # frame, front, rear
	for st in sts:
		(st as SurfaceTool).begin(Mesh.PRIMITIVE_TRIANGLES)
	var mat: Material = null
	for si in src.get_surface_count():
		var arr := src.surface_get_arrays(si)
		if mat == null:
			mat = _material(src.surface_get_material(si), 1024)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.is_empty():
			idx.resize(vs.size())
			for q in vs.size():
				idx[q] = q
		for t in range(0, idx.size() - 2, 3):
			var tri := [idx[t], idx[t + 1], idx[t + 2]]
			var part := 0
			if in_crank.call(vs[tri[0]]) and in_crank.call(vs[tri[1]]) and in_crank.call(vs[tri[2]]):
				continue    # the model's cranks: rider.gd's animated crankset replaces them
			if in_wheel.call(vs[tri[0]], hub_f) and in_wheel.call(vs[tri[1]], hub_f) and in_wheel.call(vs[tri[2]], hub_f):
				part = 1
			elif in_wheel.call(vs[tri[0]], hub_r) and in_wheel.call(vs[tri[1]], hub_r) and in_wheel.call(vs[tri[2]], hub_r):
				part = 2
			var st: SurfaceTool = sts[part]
			var centre: Vector3 = [Vector3.ZERO, hubf3, hubr3][part]
			for q in tri:
				if not ns.is_empty():
					var n: Vector3 = ns[q]
					st.set_normal(Vector3(-n.z, n.y, n.x))
				if not uvs.is_empty():
					st.set_uv(uvs[q])
				st.add_vertex((to_rider.call(vs[q]) as Vector3) - centre)
	var meshes := []
	for st in sts:
		var m := (st as SurfaceTool).commit()
		if m.get_surface_count() > 0:
			m.surface_set_material(0, mat)
		meshes.append(m)
	return {"frame": meshes[0], "front": meshes[1], "rear": meshes[2], "hub_f": hubf3, "hub_r": hubr3,
		"bb": to_rider.call(Vector3(bb.x, bb.y, wheel_z)), "saddle": to_rider.call(saddle),
		"bars": to_rider.call(Vector3(bars.x, bars.y, wheel_z)), "bar_half": bar_half * s}
