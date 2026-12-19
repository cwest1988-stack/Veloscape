extends Node
## HD-2D drystone walls (owner, 29 Nov 2026: "i want the exact same pixel style heges and walls. make them", with
## ref 12: honey Cotswold drystone walls of chunky rounded stones in rough courses, deep dark joints, a coping of
## rounded upright stones that makes a row of rounded teeth on the skyline, long grass and flowers at the foot).
##
## The builder's "wall" pieces (box fit: X = the piece, ~3 m, following the slope; Y = height; Z = depth 0.8 m;
## sunk 0.15 m) are joined end to end into RUNS and built per scatter cell on a worker thread:
## - the body: one swept mesh per run, battered (0.8 m at the foot, 0.5 m at the top), mitred round bends, its foot
##   following the tile heights, its top a smooth height from the world position (the builder's heights jump
##   +-12% from piece to piece); the face texture runs along the run's length, so pieces join without seams;
## - the coping: rounded upright stones (MultiMesh, three shapes) 0.15-0.24 m along, 0.20-0.27 m tall, across the
##   wall top, each leaning and toned a little on its own; drawn within COPE_NEAR of the rider - beyond that the
##   body grows a painted coping band (one shader, hd_drystone.gdshader, chooses per fragment);
## - foot plants: long grass, campion, stitchwort, buttercup, nettles and moss on both sides (hd_drystone_foot),
##   never on a road or in a junction box; within FOOT_NEAR of the rider.
## apply() also gives MeshLib's "wall" material (furniture.gd: stone bridges, side-road bridges, cattle-grid wing
## walls) and the stone gateposts the same stone. Pixel art: tools/make_wall_pixel_art.py ->
## assets/textures_hd2d/country (wall_*, wfoot_*). Switches: --no-hd-walls (the old wall), --wall-stone=<family> (any
## family in wall.json; default lime). British worlds (V-011, world.regions) build each cell's walls, its gate pillars,
## bridges and cattle-grid walls in the local stone (family_at); --wall-stone still puts one stone everywhere.
## Fork-only file. Scatter._add_type hands "wall" pieces here (add); a node of this script (a child of the
## Scatter, made by add) finishes the jobs.

const DrystoneShader := preload("res://shaders/hd_drystone.gdshader")
const FootShader := preload("res://shaders/hd_drystone_foot.gdshader")

const PPM := 32.0
const SINK := 0.15            # the builder stands walls this far into the ground (the datum: face v = 0)
# GIF pass (owner, 29 Nov 2026, approved Blender voxel sample HW_preview/turnaround_vs_gif.png): a vertical slab
# 14 texels thick, the face tile's 31 lower rows as the coursed body, a dark packing 7 texels tall inset 2 texels on
# top, upright coping stones (one block per upright listed in wall.json, painted from the coping strip) and an end
# cap stone at each open end; the far version draws the strip itself on the inset band (same u: near / far agree).
const BODY_H := 31.0 / 32.0   # datum -> top of the coursed body (m): the face tile's rows 1..31 (row 0 = top joint)
const BODY_VAR := 0.0
const THICK := 14.0 / 32.0    # the wall's thickness (the end tiles' width)
const INSET := 2.0 / 32.0     # the packing / far band's inset from each face
const PACK_H := 7.0 / 32.0    # dark packing between the uprights
const BAND_H := 16.0 / 32.0   # the far version's coping band (the strip's height)
const CAP_W := 9.0 / 32.0
const COPE_W := Vector2(0.16, 0.25)
const COPE_H := 0.265         # (bridge copings) mean height (m)
const COPE_GAP := Vector2(0.018, 0.04)
const COPE_NEAR := 110.0      # m from the rider (x the prop lod, at least COPE_MIN): coping stones; band beyond
const COPE_MIN := 90.0
const FOOT_NEAR := 70.0       # m: foot plants
const CHUNK := 128.0          # m: coping and foot plants are cut into squares of this (visibility ranges)
const SUB := 1.0              # m: cross-sections along a piece, so the foot follows the ground
const MAX_TURN := 2.0         # rad: sharper than this at a shared end and the pieces are separate runs
const FOOT_STEP := Vector2(0.09, 0.17)

# Gateways and collapsed sections (owner, 29 Nov 2026, two 360 GIFs: a wooden five-bar gate between two square stone
# pillars, and a wall with a stepped V gap where stones have fallen; "Add these occasionally"):
# - the builder's stone "gatepost" (only at wall gateways) becomes a pillar of big pixel stones with a cap stone, and
#   its "field_gate" a pixel five-bar gate with X braces and black strap hinges (hd_drystone_gate.gdshader). The
#   builder put only 5 gates in walls on New file 1, so a few more are made in long FIELD walls (>= 25 m from the
#   road): one wall piece becomes the opening, at most one per scatter cell (GATE_P);
# - about one wall piece in BREAK_EVERY (one per 32 m square at most, inside its middle, never in a run's first or
#   last two pieces, so never by a gateway) collapses: a stepped V in the body, no coping over it, fallen coping
#   stones on the steps and at the foot on the side away from the road (never on a road).
# Switches: --no-wall-gates, --no-wall-breaks.
const GateShader := preload("res://shaders/hd_drystone_gate.gdshader")
const GATE_P := 0.5
const GATE_ROAD := 25.0
const BREAK_EVERY := 34.0
const BREAK_CELL := 32.0
const GATE_L0 := 2.8          # the gate mesh's stile widths assume a gate this long (m)
const GATE_H := 1.4           # the gateway's gate (the GIF's squat gate: ~1.4 m tall, 2.4-3.0 m wide)
const GATE_W := Vector2(2.4, 3.0)
const PILLAR_D := 0.5         # pillar depth across the wall (m); its width along the wall grows with the opening
static var gates_on := true
static var breaks_on := true
static var pillar_mesh: ArrayMesh = null
static var gate_mesh: ArrayMesh = null
static var rubble_mesh: ArrayMesh = null
static var old_gate_mesh: Mesh = null   # the builder's field_gate mesh (kept for hedge and fence gates)
static var watch := {}        # tile node id -> {node, ends, hide, until}: builder posts / gates to square or hide

static var enabled := true
static var family := "lime"
## British regions (V-011, docs/british_regions.md S6): each village has one stone, and its field walls, gate pillars,
## bridges and cattle-grid walls are built of it. apply() makes a set for every stone family with pixel art in
## wall.json; family_at() picks one by place (world.regions). `family` stays the stone of worlds without regions
## (MeshLib's "wall" material and "gatepost" are its); --wall-stone=<fam> (`forced`) puts every wall in that stone.
static var forced := ""
static var sets := {}         # family -> {body, cope, proj, cope_mesh, pillar_mesh, rubble_mesh}
static var _pillar_set := {}  # every family's gateway pillar mesh -> true (_square)
# Building stones without wall art of their own, and the family that stands in for them (when wall.json has no art
# for the stone itself).
const STONE_ART := {"sand": "lime", "slate": "grit", "granite": "lime", "redsand": "cots", "whin": "grit"}
static var _ok := false
static var mats := {}         # "body", "cope", "proj", "foot"
static var cope_meshes: Array = []   # [the unit block] (uprights and caps)
static var uprights: Array = []      # per strip variant: [[x0, w, h, notch bits], ...] (texels)
static var caps: Array = []          # [[cx, cw, ch, bits, ex, ew], x2] (caps atlas texels)
static var foot_mesh: ArrayMesh = null
static var foot_cells := {}   # name -> [x, y, w, h]
static var counts := {"jobs": 0, "pieces": 0, "runs": 0, "stones": 0, "foot": 0, "ms": 0.0}
static var _logged := 0

var jobs: Array = []          # [Job, tile node, cell, scatter]

static func configure(on: bool, fam: String) -> void:
	enabled = on
	# any family wall.json lists (tools/make_wall_pixel_art.py FAMILIES), and the first three always
	var known := ["lime", "cots", "grit"]
	var mpath := Settings.assets_dir().path_join("textures_hd2d/country/wall.json")
	if FileAccess.file_exists(mpath):
		var meta = JSON.parse_string(FileAccess.get_file_as_string(mpath))
		if typeof(meta) == TYPE_DICTIONARY and typeof((meta as Dictionary).get("families")) == TYPE_DICTIONARY:
			for k in meta["families"]:
				if not (str(k) in known):
					known.append(str(k))
	family = fam if fam in known else "lime"
	# (main.gd passes "lime" when no --wall-stone was given, so whether one was is read here: a chosen stone is used
	# everywhere, British regions or not)
	forced = ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--wall-stone="):
			forced = family

static func extras(gates: bool, breaks: bool) -> void:
	gates_on = gates
	breaks_on = breaks

static func active() -> bool:
	return enabled and _ok

static func _img(path: String, mips: bool) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var im := Image.load_from_file(path)
	if im == null or im.is_empty():
		return null
	im.convert(Image.FORMAT_RGBA8)
	if mips:
		im.generate_mipmaps()
	return im

static func _tex(path: String, mips: bool) -> ImageTexture:
	var im := _img(path, mips)
	return ImageTexture.create_from_image(im) if im != null else null

## At start-up, after the models (main.gd): textures, materials, meshes; MeshLib's wall stone and gateposts.
static func apply(lib: MeshLib) -> void:
	if not enabled:
		print("HD walls: off (--no-hd-walls): the old wall")
		return
	var dir := Settings.assets_dir().path_join("textures_hd2d/country")
	var meta = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("wall.json")))
	if typeof(meta) != TYPE_DICTIONARY or not (meta as Dictionary).has("uprights"):
		print("HD walls: no pixel art in %s (tools/make_wall_pixel_art.py): the old wall" % dir)
		return
	var art := _family_art(dir, meta, family)
	if art.is_empty():
		print("HD walls: no pixel art in %s (tools/make_wall_pixel_art.py): the old wall" % dir)
		return
	uprights = meta["uprights"]
	caps = meta["caps"]
	var cope: ShaderMaterial = art["cope"]
	var proj: ShaderMaterial = art["proj"]
	var foot := ShaderMaterial.new()
	foot.shader = FootShader
	var fi := _img(dir.path_join("wfoot_atlas.png"), false)
	foot.set_shader_parameter("atlas", ImageTexture.create_from_image(fi) if fi != null else null)
	foot.set_shader_parameter("foot_near", FOOT_NEAR)
	mats = {"body": art["body"], "cope": cope, "proj": proj, "foot": foot}
	var fj = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("wfoot.json")))
	foot_cells = (fj as Dictionary)["cells"] if typeof(fj) == TYPE_DICTIONARY else {}
	cope_meshes = [art["cope_mesh"]]
	foot_mesh = _foot_quad(foot)
	# MeshLib's wall stone (furniture.gd's bridges, side-road bridges and cattle-grid wing walls read it) and the
	# stone gateposts at wall gateways get the same pixel stone.
	lib.materials["wall_old"] = lib.materials["wall"]
	lib.materials["wall"] = proj
	lib.near["gatepost"] = art["pier_mesh"]
	var wim: Image = null
	if gates_on or breaks_on:
		wim = _img(dir.path_join("gate_wood.png"), false)
		var gp := _pillar_mat(dir, family, wim)
		if gp != null:
			var gg: ShaderMaterial = gp.duplicate()
			gg.set_shader_parameter("mode", 1)
			var gr: ShaderMaterial = gp.duplicate()
			gr.set_shader_parameter("mode", 2)
			rubble_mesh = _block_mesh(gr)
			if gates_on:
				pillar_mesh = _pillar_mesh(gp)
				gate_mesh = _gate_mesh(gg)
				old_gate_mesh = lib.near.get("field_gate")
				# the builder's stone gateposts (only at walls) become pillars, squared to their wall by _square();
				# its field_gate mesh is kept: hedge and fence gates stay as they were, and the gates at wall
				# gateways are hidden by _square() and drawn here squat, as in the GIF
				lib.near["gatepost"] = pillar_mesh
				print("HD walls: gateways: stone pillars + squat pixel five-bar gates (--no-wall-gates turns them off)")
		else:
			gates_on = false
			breaks_on = false
			print("HD walls: no gateway art (gate_pillar_*.png / gate_wood.png): no gateways or collapses")
	if breaks_on:
		print("HD walls: collapsed sections about 1 piece in %d (--no-wall-breaks turns them off)" % int(BREAK_EVERY))
	_ok = true
	print("HD walls: drystone '%s' at %d texels/m: wall runs (voxel-relief body, upright coping, end caps, foot plants), gateposts, and via MeshLib's wall material furniture bridges, side-road bridges and cattle-grid walls" % [family, int(PPM)])
	_other_families(dir, meta, lib, wim)

## One stone family's wall art (wall_face / wall_end / wall_cope _<fam>_v*, wall_caps / wall_ctop _<fam>, the palette
## in wall.json): the body, coping and projected (bridges) materials, the coping block and the plain pier; {} when any
## of it is missing.
static func _family_art(dir: String, meta: Dictionary, fam: String) -> Dictionary:
	var fams = meta.get("families")
	if typeof(fams) != TYPE_DICTIONARY or not (fams as Dictionary).has(fam):
		return {}
	var imgs_of := {"face": [], "end": [], "strip": []}
	for k in [["face", "wall_face_%s_v%d.png", int(meta.get("n_face", 4))], ["end", "wall_end_%s_v%d.png", int(meta.get("n_end", 2))],
			["strip", "wall_cope_%s_v%d.png", 4]]:
		for v in int(k[2]):
			var im := _img(dir.path_join(str(k[1]) % [fam, v]), true)
			if im == null:
				return {}
			(imgs_of[k[0]] as Array).append(im)
	var arrs := {}
	for k in imgs_of:
		var imgs: Array[Image] = []
		imgs.assign(imgs_of[k])
		var ta := Texture2DArray.new()
		ta.create_from_images(imgs)
		arrs[k] = ta
	var capi := _img(dir.path_join("wall_caps_%s.png" % fam), true)
	var ctopi := _img(dir.path_join("wall_ctop_%s.png" % fam), true)
	if capi == null or ctopi == null:
		return {}
	var pal: Array = fams[fam]["palette"]
	var body := ShaderMaterial.new()
	body.shader = DrystoneShader
	body.set_shader_parameter("face_tex", arrs["face"])
	body.set_shader_parameter("end_tex", arrs["end"])
	body.set_shader_parameter("strip_tex", arrs["strip"])
	body.set_shader_parameter("caps_tex", ImageTexture.create_from_image(capi))
	body.set_shader_parameter("ctop_tex", ImageTexture.create_from_image(ctopi))
	body.set_shader_parameter("n_face", float((imgs_of["face"] as Array).size()))
	body.set_shader_parameter("face_size", Vector2((imgs_of["face"][0] as Image).get_width(), (imgs_of["face"][0] as Image).get_height()))
	body.set_shader_parameter("end_size", Vector2((imgs_of["end"][0] as Image).get_width(), (imgs_of["end"][0] as Image).get_height()))
	body.set_shader_parameter("pack_col", Color.html(str(pal[0])))
	body.set_shader_parameter("top_col", Color.html(str(pal[1])))
	body.set_shader_parameter("ppm", PPM)
	body.set_shader_parameter("band_h", BAND_H)
	body.set_shader_parameter("pack_h", PACK_H)
	body.set_shader_parameter("debug_parts", OS.get_cmdline_user_args().has("--wall-debug"))
	var cope: ShaderMaterial = body.duplicate()
	cope.set_shader_parameter("mode", 1)
	var proj: ShaderMaterial = body.duplicate()
	proj.set_shader_parameter("mode", 2)
	return {"body": body, "cope": cope, "proj": proj, "cope_mesh": _block_mesh(cope), "pier_mesh": _pier_mesh(proj)}

## The gateway material of a family (its gate_pillar_<fam>.png, the shared gate_wood.png), null without both.
static func _pillar_mat(dir: String, fam: String, wim: Image) -> ShaderMaterial:
	var pim := _img(dir.path_join("gate_pillar_%s.png" % fam), false)
	if pim == null or wim == null:
		return null
	var gp := ShaderMaterial.new()
	gp.shader = GateShader
	gp.set_shader_parameter("pillar_tex", ImageTexture.create_from_image(pim))
	gp.set_shader_parameter("wood_tex", ImageTexture.create_from_image(wim))
	gp.set_shader_parameter("mode", 0)
	return gp

## British regions (V-011): a set for every other stone family with complete art in wall.json (sand, slate, granite,
## redsand and whin once tools/make_wall_pixel_art.py has made them): its own body, coping, bridge material, gateway
## pillar and rubble (the oak gate is the same everywhere). The configured family's set is the very objects above,
## so worlds without regions draw exactly what they did.
static func _other_families(dir: String, meta: Dictionary, lib: MeshLib, wim: Image) -> void:
	sets = {family: {"body": mats["body"], "cope": mats["cope"], "proj": mats["proj"], "cope_mesh": cope_meshes[0],
		"pillar_mesh": lib.near["gatepost"], "rubble_mesh": rubble_mesh}}
	_pillar_set = {}
	if pillar_mesh != null:
		_pillar_set[pillar_mesh] = true
	var names: Array = (meta["families"] as Dictionary).keys()
	names.sort()
	var made := PackedStringArray([family])
	var t0 := Time.get_ticks_msec()
	for fv in names:
		var fam := str(fv)
		if sets.has(fam):
			continue
		var art := _family_art(dir, meta, fam)
		if art.is_empty():
			continue
		var pil: Mesh = art["pier_mesh"]
		var rub: Mesh = rubble_mesh
		if gates_on or breaks_on:
			var gp := _pillar_mat(dir, fam, wim)
			if gp != null:
				var gr: ShaderMaterial = gp.duplicate()
				gr.set_shader_parameter("mode", 2)
				rub = _block_mesh(gr)
				if gates_on:
					pil = _pillar_mesh(gp)
			elif gates_on:
				pil = pillar_mesh       # (no pillar art for this stone: the configured stone's pillars)
		if gates_on and pil != null:
			_pillar_set[pil] = true
		sets[fam] = {"body": art["body"], "cope": art["cope"], "proj": art["proj"], "cope_mesh": art["cope_mesh"],
			"pillar_mesh": pil, "rubble_mesh": rub}
		made.append(fam)
	print("HD walls: stone families with art: %s (%d ms); British regions take each village's stone, other worlds '%s'%s"
		% [", ".join(made), Time.get_ticks_msec() - t0, family, " (--wall-stone: everywhere)" if forced != "" else ""])

## The wall family at (x, z) (route coordinates): --wall-stone if given; else the stone of the village / region there
## (world.regions), or the family standing in for it (STONE_ART) when the stone has no art of its own; else, and in
## every world without regions, the configured family. A pure lookup (journey sections call it from a worker thread).
static func family_at(world: WorldData, x: float, z: float) -> String:
	if forced != "" or world == null or world.regions == null:
		return family
	var st := str(world.regions.stone_at(x, z))
	if sets.has(st):
		return st
	var alt := str(STONE_ART.get(st, ""))
	return alt if sets.has(alt) else family

## The bridge / cattle-grid wall material (the projected wall stone) at (x, z); null when the HD walls are off.
static func proj_for(world: WorldData, x: float, z: float) -> Material:
	if not active():
		return null
	return (sets.get(family_at(world, x, z), {}) as Dictionary).get("proj", mats.get("proj"))

## The builder "gatepost" mesh (a gateway pillar, or the plain pier with --no-wall-gates) in the stone at (x, z); null
## when the HD walls are off.
static func pillar_for(world: WorldData, x: float, z: float) -> Mesh:
	if not active():
		return null
	return (sets.get(family_at(world, x, z), {}) as Dictionary).get("pillar_mesh")

## Scatter._add_type: a cell's wall pieces (tile-local, MultiMesh row layout + colour). Built on a worker thread.
static func add(sc: Node, node: Node3D, cell: Dictionary, buf: PackedFloat32Array, n: int) -> void:
	var p: Node = sc.get_node_or_null("HdWalls")
	if p == null:
		p = load("res://scripts/hd_walls.gd").new()
		p.name = "HdWalls"
		sc.add_child(p)
		var lod := Settings.lod_for("prop", sc.preset)
		var cn := maxf(COPE_MIN, COPE_NEAR * lod)
		for k in ["body", "cope", "proj"]:
			(mats[k] as ShaderMaterial).set_shader_parameter("cope_near", cn)
			for fam in sets:           # (every stone family's: British regions)
				((sets[fam] as Dictionary)[k] as ShaderMaterial).set_shader_parameter("cope_near", cn)
		(mats["foot"] as ShaderMaterial).set_shader_parameter("foot_near", maxf(50.0, FOOT_NEAR * minf(lod, 1.0)))
	var w: WorldData = sc.world
	w.on_road(0.0, 0.0)          # (builds its lookup grid here, never on the worker)
	var ts := w.tile_size
	var ij := Vector2i(roundi(node.position.x / ts), roundi(node.position.z / ts))
	var job := Job.new()
	job.buf = buf
	job.n = n
	job.origin = node.position
	job.heights = w.load_tile_heights(ij)
	job.hn = w.hi_n
	job.hres = w.hi_res
	job.world = w
	job.foot_cells = foot_cells
	job.uprights = uprights
	job.caps = caps
	job.sub = ts * 0.5
	job.gates_on = gates_on and gate_mesh != null
	job.breaks_on = breaks_on
	job.family = family
	if w.regions != null and n > 0:
		# British regions: the cell's walls in the stone of the village / region round their middle
		var mx := 0.0
		var mz := 0.0
		for i in n:
			mx += buf[i * 16 + 3]
			mz += buf[i * 16 + 11]
		job.family = family_at(w, node.position.x + mx / n, node.position.z + mz / n)
	if job.heights.size() != job.hn * job.hn:
		job.heights = PackedFloat32Array()
	job.task = WorkerThreadPool.add_task(job.run, false, "hd walls %s" % ij)
	p.jobs.append([job, node, cell, sc])

var _scan_t := 0.0

func _process(dt: float) -> void:
	_scan_t += dt
	if _scan_t > 0.5 and not watch.is_empty():
		_scan_t = 0.0
		_square()
	if jobs.is_empty():
		return
	var keep: Array = []
	for jn in jobs:
		var job: Job = jn[0]
		if not WorkerThreadPool.is_task_completed(job.task):
			keep.append(jn)
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		var node = jn[1]
		if not is_instance_valid(node) or not (node as Node3D).is_inside_tree():
			continue
		_finish(job, node, jn[2], jn[3])
	jobs = keep

## The builder's stone gateposts stand square to north / south and its gates are long and low: in every watched tile,
## a gatepost or field gate at a gateway this script drew (job.hide) is hidden, and any other gatepost next to a wall
## end (job.ends: [position, outward direction]) is turned square to that wall. Scatter makes its MultiMeshes in
## its own time, so a tile is looked at twice a second for 20 s after its walls were built.
static func _square() -> void:
	var now := Time.get_ticks_msec()
	var gone: Array = []
	for id in watch:
		var wd: Dictionary = watch[id]
		var node = wd["node"]
		if not is_instance_valid(node) or now > int(wd["until"]):
			gone.append(id)
			continue
		var ends: Array = wd["ends"]
		var hide: Array = wd["hide"]
		for ch in (node as Node).get_children():
			var mmi := ch as MultiMeshInstance3D
			if mmi == null or mmi.has_meta("hdw") or mmi.multimesh == null:
				continue
			var mm := mmi.multimesh
			var is_post := _pillar_set.has(mm.mesh)    # (any stone family's pillar: British regions)
			var is_gate := old_gate_mesh != null and mm.mesh == old_gate_mesh
			if not is_post and not is_gate:
				continue
			for i in mm.instance_count:
				var tr := mm.get_instance_transform(i)
				var o := tr.origin
				var o2 := Vector2(o.x, o.z)
				var hid := false
				for h: Vector3 in hide:
					if o2.distance_to(Vector2(h.x, h.z)) < (0.95 if is_gate else 0.6):
						hid = true
						break
				if hid:
					if tr.basis != Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO):
						mm.set_instance_transform(i, Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), o))
					continue
				if not is_post:
					continue
				var best := 0.8
				var dir := Vector3.ZERO
				for e in ends:
					var p: Vector3 = e[0]
					var dd := o2.distance_to(Vector2(p.x, p.z))
					if dd < best:
						best = dd
						dir = e[1]
				if dir != Vector3.ZERO:
					var X := dir * 0.45
					var Z := Vector3(-dir.z, 0.0, dir.x) * 0.45
					var nb := Basis(X, Vector3(0.0, 1.35, 0.0), Z)
					if not tr.basis.is_equal_approx(nb):
						mm.set_instance_transform(i, Transform3D(nb, o))
	for id in gone:
		watch.erase(id)

func _exit_tree() -> void:
	for jn in jobs:
		WorkerThreadPool.wait_for_task_completion((jn[0] as Job).task)
	jobs.clear()

func _finish(job: Job, node: Node3D, cell: Dictionary, sc: Node) -> void:
	var lod := Settings.lod_for("prop", sc.preset)
	# British regions: the set of the job's stone family ({}: the configured family, the objects used before regions)
	var fs: Dictionary = sets.get(job.family, {}) if job.family != family else {}
	var cope_mesh: Mesh = cope_meshes[0] if fs.is_empty() else fs["cope_mesh"]
	var pil_mesh: Mesh = pillar_mesh if fs.is_empty() else fs["pillar_mesh"]
	var rub_mesh: Mesh = rubble_mesh if fs.is_empty() else fs["rubble_mesh"]
	if job.body != null:
		job.body.surface_set_material(0, mats["body"] if fs.is_empty() else fs["body"])
		var mi := MeshInstance3D.new()
		mi.mesh = job.body
		mi.visible = false
		node.add_child(mi)
		sc._prop_range(mi, "wall")
		(cell["props"] as Array).append(mi)
	var cr := maxf(COPE_MIN, COPE_NEAR * lod) + CHUNK * 0.75
	for ck in job.cope:
		var per: Array = job.cope[ck]
		for v in per.size():
			var b: PackedFloat32Array = per[v]
			if b.is_empty():
				continue
			var mmi := _mmi(node, cope_meshes[v] if fs.is_empty() else cope_mesh, b, b.size() / 16, false, true)
			mmi.visibility_range_end = cr
			(cell["props"] as Array).append(mmi)
	var fr := FOOT_NEAR + CHUNK * 0.75
	for ck in job.foot:
		var fb: PackedFloat32Array = job.foot[ck]
		if fb.is_empty():
			continue
		var fm := _mmi(node, foot_mesh, fb, fb.size() / 20, true, false)
		fm.visibility_range_end = fr
		(cell["props"] as Array).append(fm)
	# gateways (pillars squared to the wall, squat gates) and collapse rubble made here
	for k in [["pillars", pil_mesh, 450.0], ["gates", gate_mesh, 450.0]]:
		var gb: PackedFloat32Array = job.get(k[0])
		if gb.is_empty() or k[1] == null:
			continue
		var gm := _mmi(node, k[1], gb, gb.size() / 16, false, true)
		gm.visibility_range_end = float(k[2])
		gm.set_meta("hdw", true)
		(cell["props"] as Array).append(gm)
	if rub_mesh != null:
		for ck in job.rubble:
			var rb: PackedFloat32Array = job.rubble[ck]
			if rb.is_empty():
				continue
			var rm := _mmi(node, rub_mesh, rb, rb.size() / 16, false, true)
			rm.visibility_range_end = cr
			rm.set_meta("hdw", true)
			(cell["props"] as Array).append(rm)
	# the builder's posts / gates near this job's wall ends: squared or hidden by _square() as scatter makes them
	if gates_on and (not job.ends.is_empty() or not job.hide.is_empty()):
		var id := node.get_instance_id()
		if not watch.has(id):
			watch[id] = {"node": node, "ends": [], "hide": []}
		var wd: Dictionary = watch[id]
		(wd["ends"] as Array).append_array(job.ends)
		(wd["hide"] as Array).append_array(job.hide)
		wd["until"] = Time.get_ticks_msec() + 20000
	for ln in job.log_lines:
		print(ln)
	counts["gates"] = int(counts.get("gates", 0)) + job.gates.size() / 16
	counts["breaks"] = int(counts.get("breaks", 0)) + int(job.stats.get("breaks", 0))
	if (int(counts["jobs"]) + 1) % 5 == 0:
		print("HD walls totals: %d wall pieces, %d collapsed, %d gateways made" % [int(counts["pieces"]) + job.n, counts["breaks"], counts["gates"]])
	cell["show"] = null           # the next LOD pass shows what was just made (made hidden)
	counts["jobs"] += 1
	counts["pieces"] += job.n
	counts["runs"] += int(job.stats.get("runs", 0))
	counts["stones"] += int(job.stats.get("stones", 0))
	counts["foot"] += int(job.stats.get("foot", 0))
	counts["ms"] += float(job.stats.get("ms", 0.0))
	if _logged < 4:
		_logged += 1
		print("HD walls cell at %s: %s" % [node.position, job.stats])

## Coping stones along the stone bridges' parapets as on the walls (furniture.gd _bridge_mesh: parapet inner face at
## half width + 0.25 m, outer + 0.7 m, its top 1.0 m over the road; ref 12's bridge has the same coping as the walls).
## Called by furniture._build_bridges.
static func bridge_copings(world: WorldData, parent: Node3D) -> void:
	if not active() or world.bridges.is_empty():
		return
	var bufs: Array = [PackedFloat32Array()]
	var count := 0
	var by_fam := {}       # British regions: each bridge's stones in its own stone family (else all the configured one)
	for b in world.bridges:
		if not world.owns_s(float(b.get("s", 0.0))):
			continue
		var s0 := float(b["s0"])
		var s1 := float(b["s1"])
		var fam := family
		if world.regions != null:
			var bp: Vector3 = world.pose_at(float(b.get("s", (s0 + s1) * 0.5)))["pos"]
			fam = family_at(world, bp.x, bp.z)
		bufs[0] = by_fam.get(fam, PackedFloat32Array())
		by_fam.erase(fam)      # (one owner of the packed array while it grows: no copy per append)
		for side: float in [-1.0, 1.0]:
			var sv := (hash(Vector3i(roundi(s0 * 10.0), roundi(s1 * 10.0), int(side))) & 0xFFFF) % uprights.size()
			var list: Array = uprights[sv]
			var t := 0
			var done := false
			while not done:
				for up in list:
					var ua := s0 + (t * 192.0 + float(up[0])) / PPM
					var w := float(up[1]) / PPM
					if ua + w > s1:
						done = true
						break
					var pose := world.pose_at(ua + w * 0.5)
					var flat: Vector3 = pose["flat_forward"]
					var r := flat.cross(Vector3.UP)
					var c: Vector3 = pose["pos"]
					var hw: float = pose["half_width"]
					var q := c + r * side * (hw + 0.475)
					var X := flat * w
					var Y := Vector3.UP * float(up[2]) / PPM
					var Zb := r * 0.47
					var O := Vector3(q.x, c.y + 1.0 - 0.02, q.z)
					var arr: PackedFloat32Array = bufs[0]
					bufs[0] = PackedFloat32Array()
					arr.append_array(PackedFloat32Array([X.x, Y.x, Zb.x, O.x, X.y, Y.y, Zb.y, O.y, X.z, Y.z, Zb.z, O.z,
						(float(up[0]) + 0.5) / 256.0, (float(sv) + 0.5) / 8.0, 0.0, 1.0]))
					bufs[0] = arr
					count += 1
				t += 1
		by_fam[fam] = bufs[0]
		bufs[0] = PackedFloat32Array()
	for fam in by_fam:
		var arr: PackedFloat32Array = by_fam[fam]
		if not arr.is_empty():
			var cm: Mesh = cope_meshes[0] if fam == family else (sets[fam] as Dictionary)["cope_mesh"]
			var mmi := _mmi(parent, cm, arr, arr.size() / 16, false, true)
			mmi.visible = true
	print("HD walls: %d coping stones on %d bridges' parapets" % [count, world.bridges.size()])

static func _mmi(node: Node3D, mesh: Mesh, buf: PackedFloat32Array, n: int, custom: bool, shadows: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = n
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	node.add_child(mmi)
	return mmi

# ------------------------------------------------------------------ meshes made once
## The coping block in the unit box (x along the wall -0.5..0.5, y 0..1, z across -0.5..0.5): one upright or end cap
## per instance, painted from the coping strip / caps atlas by hd_drystone.gdshader (mode 1, instance colour =
## r (x0 + 0.5) / 256 in the strip (caps: cx), g (strip variant + 0.5) / 8 (caps: (ex + 0.5) / 256), b 0 upright,
## 0.5 left cap, 0.75 right cap).
static func _block_mesh(mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	MeshLib._box(st, Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 1.0, 0.5))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, mat)
	return mesh

## The foot plants' card: x -0.5..0.5, y 0..1 (UV y runs down the picture); the shader turns it to the camera.
static func _foot_quad(mat: Material) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 1, 0), Vector3(-0.5, 1, 0)])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, mat)
	mesh.custom_aabb = AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.0, 1.0))   # (it turns about the vertical)
	return mesh

## Stone gatepost (builder "gatepost", 0.45 x 1.35 x 0.45 at wall gateways): a pier of the wall stone with a cap
## stone, wider than the pier, and a rounded top.
static func _pier_mesh(mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	MeshLib._box(st, Vector3(-0.5, 0, -0.5), Vector3(0.5, 0.86, 0.5))
	MeshLib._box(st, Vector3(-0.56, 0.86, -0.56), Vector3(0.56, 0.93, 0.56))
	var r0 := 0.56
	var r1 := 0.3
	var y0 := 0.93
	var y1 := 1.0
	var lo := [Vector3(-r0, y0, -r0), Vector3(r0, y0, -r0), Vector3(r0, y0, r0), Vector3(-r0, y0, r0)]
	var hi := [Vector3(-r1, y1, -r1), Vector3(r1, y1, -r1), Vector3(r1, y1, r1), Vector3(-r1, y1, r1)]
	for i in 4:
		var a: Vector3 = lo[i]
		var b: Vector3 = lo[(i + 1) % 4]
		var c: Vector3 = hi[(i + 1) % 4]
		var d: Vector3 = hi[i]
		var nrm := (b - a).cross(d - a).normalized()
		if nrm.y < 0.0:
			nrm = -nrm
		MeshLib._quad(st, a, b, c, d, nrm)
	MeshLib._quad(st, hi[0], hi[1], hi[2], hi[3], Vector3.UP)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, mat)
	return mesh

## The gateway pillar in the builder's gatepost box (0.45 x 1.35 x 0.45, base 0.1 m in the ground): a body of big
## stones 44 texels tall and a cap stone 7 texels tall, one texel proud all round (UV2.x 0 body / 1 cap): its top
## ~1.5 m over the ground, ~0.3 m over the coping, as in the GIF.
static func _pillar_mesh(mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bf := 44.0 / 43.0          # (taller than the builder's box: the GIF's pillars stand over the coping)
	st.set_uv2(Vector2(0.0, 0.0))
	MeshLib._box(st, Vector3(-0.5, 0.0, -0.5), Vector3(0.5, bf, 0.5))
	st.set_uv2(Vector2(1.0, 0.0))
	MeshLib._box(st, Vector3(-0.5667, bf, -0.5667), Vector3(0.5667, 51.0 / 43.0, 0.5667))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, mat)
	return mesh

## The five-bar gate in the builder's field_gate frame (x 0..1 along from the hinge = its length, y 0..1 = 1.12 m,
## z across in metres): hinge stile, latch stile, five bars (the top one deeper), two braces crossing in an X on the
## front, two black strap hinges round the top and second bars. UV2 = each piece's centre, CUSTOM0 = (direction,
## thickness across it, kind); hd_drystone_gate.gdshader paints the grain along each piece.
static func _gate_mesh(mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	var H := GATE_H
	var L := GATE_L0
	var hs := 0.14 / L
	var ls := 0.10 / L
	_gbox(st, Vector2(0.0, 0.05 / H), Vector2(hs, 1.0), 0.035, Vector2(0, 1), hs, 0.0)
	_gbox(st, Vector2(1.0 - ls, 0.05 / H), Vector2(1.0, 0.98), 0.03, Vector2(0, 1), ls, 0.0)
	var bars := [0.17, 0.36, 0.55, 0.74, 0.93]
	for k in bars.size():
		var t: float = (0.14 if k == 4 else 0.11) / H
		var f: float = bars[k]
		_gbox(st, Vector2(hs, f - t * 0.5), Vector2(1.0 - ls, f + t * 0.5), 0.025, Vector2(1, 0), t, 0.0)
	_gbrace(st, Vector2(hs, 0.17), Vector2(0.62, 0.93), 0.09, H, L)
	_gbrace(st, Vector2(0.38, 0.93), Vector2(1.0 - ls, 0.17), 0.09, H, L)
	for f: float in [0.93, 0.36]:
		var t := 0.06 / H
		_gbox(st, Vector2(0.0, f - t * 0.5), Vector2(0.55 / L, f + t * 0.5), 0.055, Vector2(1, 0), t, 1.0)
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	mesh.surface_set_material(0, mat)
	return mesh

static func _gbox(st: SurfaceTool, a: Vector2, b: Vector2, hz: float, dir: Vector2, thick: float, kind: float) -> void:
	st.set_uv2((a + b) * 0.5)
	st.set_custom(0, Color(dir.x, dir.y, thick, kind))
	MeshLib._box(st, Vector3(a.x, a.y, -hz), Vector3(b.x, b.y, hz))

## A brace from p to q (unit frame) t metres wide, on the gate's front face (-z), as an oriented box.
static func _gbrace(st: SurfaceTool, p: Vector2, q: Vector2, t: float, H: float, L: float) -> void:
	var pm := Vector2(p.x * L, p.y * H)
	var qm := Vector2(q.x * L, q.y * H)
	var d := (qm - pm).normalized()
	var n := Vector2(-d.y, d.x) * t * 0.5
	var nu := Vector2(n.x / L, n.y / H)
	var du := q - p
	st.set_uv2((p + q) * 0.5)
	st.set_custom(0, Color(du.normalized().x, du.normalized().y, (nu * 2.0).length(), 0.0))
	var z0 := -0.045          # (through the gate, proud of the bars on both sides: the X shows from either side)
	var z1 := 0.045
	var c := [p - nu, q - nu, q + nu, p + nu]
	var v := []
	for zz in [z0, z1]:
		for k in 4:
			var cc: Vector2 = c[k]
			v.append(Vector3(cc.x, cc.y, zz))
	# faces: front (-z), back (+z), and the four sides; normals from the geometry
	var faces := [[0, 1, 2, 3], [5, 4, 7, 6], [0, 4, 5, 1], [1, 5, 6, 2], [2, 6, 7, 3], [3, 7, 4, 0]]
	var ctr := Vector3((p.x + q.x) * 0.5, (p.y + q.y) * 0.5, (z0 + z1) * 0.5)
	for fc in faces:
		var a: Vector3 = v[fc[0]]
		var b: Vector3 = v[fc[1]]
		var cq: Vector3 = v[fc[2]]
		var dq: Vector3 = v[fc[3]]
		var nrm := ((a + b + cq + dq) * 0.25 - ctr)
		nrm = Vector3(nrm.x * L, nrm.y * H, nrm.z).normalized()
		if fc == faces[0]:
			nrm = Vector3.FORWARD
		elif fc == faces[1]:
			nrm = Vector3.BACK
		# wind clockwise seen from outside (Godot front faces)
		var g := (b - a).cross(cq - a)
		if g.dot(nrm) > 0.0:
			MeshLib._quad(st, a, dq, cq, b, nrm)
		else:
			MeshLib._quad(st, a, b, cq, dq, nrm)

# ------------------------------------------------------------------ the worker's job
## Vertex buffer (methods append to its own arrays: packed arrays held in an Array would be copied on every append).
class Buf:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()

	func add(p: Vector3, nr: Vector3, t: Vector2, t2: Vector2, c: Color) -> int:
		v.append(p)
		n.append(nr)
		uv.append(t)
		uv2.append(t2)
		col.append(c)
		return v.size() - 1

	## a quad a b c d (in order round it), front side towards `out`
	func quad(a: int, b: int, c: int, d: int, out: Vector3) -> void:
		var g := (v[b] - v[a]).cross(v[c] - v[a])
		if g.length_squared() < 1e-12:
			g = (v[c] - v[a]).cross(v[d] - v[a])
		# Godot's front faces are clockwise seen from the front: (b - a) x (c - a) points away from the viewer
		if g.dot(out) > 0.0:
			idx.append(a); idx.append(c); idx.append(b)
			idx.append(a); idx.append(d); idx.append(c)
		else:
			idx.append(a); idx.append(b); idx.append(c)
			idx.append(a); idx.append(c); idx.append(d)

	func arrays() -> Array:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		arr[Mesh.ARRAY_COLOR] = col
		arr[Mesh.ARRAY_INDEX] = idx
		return arr

class Job:
	extends RefCounted
	var buf := PackedFloat32Array()
	var n := 0
	var origin := Vector3.ZERO     # the tile node's position: pieces are tile-local
	var heights := PackedFloat32Array()
	var hn := 257
	var hres := 2.0
	var world: WorldData
	var foot_cells := {}
	var uprights: Array = []
	var caps: Array = []
	var sub := 128.0              # the scatter cells' size (m): runs are cut at their edges
	var _ui := 0
	var task := -1
	var body: ArrayMesh = null
	var cope := {}                 # Vector2i chunk -> [PackedFloat32Array] (16 floats a block)
	var foot := {}                 # Vector2i chunk -> PackedFloat32Array (20 floats a plant)
	var stats := {}
	var gates_on := true
	var breaks_on := true
	var pillars := PackedFloat32Array()   # gateways made here: pillar / gate instances (16 floats each)
	var gates := PackedFloat32Array()
	var rubble := {}                    # Vector2i chunk -> PackedFloat32Array (16 floats a block)
	var ends: Array = []                # open wall ends [position, outward direction] (tile-local)
	var hide: Array = []                # builder posts / gate hinges at gateways drawn here
	var log_lines: Array = []
	var family := ""                    # the stone family it is drawn in (_finish: British regions)

	# noise, deterministic in world x / z (so neighbouring cells agree)
	static func _h2(x: int, z: int, s: int) -> float:
		var h := (x * 73856093) ^ (z * 19349663) ^ (s * 83492791)
		h = (h ^ (h >> 13)) * 1274126177
		h = h ^ (h >> 16)
		return float(h & 0xFFFF) / 65535.0

	static func vnoise(x: float, z: float, scale: float, s: int) -> float:
		var fx := x / scale
		var fz := z / scale
		var ix := floori(fx)
		var iz := floori(fz)
		var tx := fx - ix
		var tz := fz - iz
		tx = tx * tx * (3.0 - 2.0 * tx)
		tz = tz * tz * (3.0 - 2.0 * tz)
		return lerpf(lerpf(_h2(ix, iz, s), _h2(ix + 1, iz, s), tx), lerpf(_h2(ix, iz + 1, s), _h2(ix + 1, iz + 1, s), tx), tz)

	func ground(x: float, z: float) -> float:
		if heights.is_empty():
			return 0.0
		var fx := clampf(x / hres, 0.0, hn - 1.001)
		var fz := clampf(z / hres, 0.0, hn - 1.001)
		var x0 := int(fx)
		var z0 := int(fz)
		var tx := fx - x0
		var tz := fz - z0
		var a := lerpf(heights[z0 * hn + x0], heights[z0 * hn + x0 + 1], tx)
		var b := lerpf(heights[(z0 + 1) * hn + x0], heights[(z0 + 1) * hn + x0 + 1], tx)
		return lerpf(a, b, tz)

	func run() -> void:
		var t0 := Time.get_ticks_usec()
		var A := PackedVector3Array()
		var B := PackedVector3Array()
		var DEP := PackedFloat32Array()
		var keys := {}
		for i in n:
			var o := i * 16
			var X := Vector3(buf[o], buf[o + 4], buf[o + 8])
			var Z := Vector3(buf[o + 2], buf[o + 6], buf[o + 10])
			var O := Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
			var a := O - X * 0.5
			var b := O + X * 0.5
			A.append(a)
			B.append(b)
			DEP.append(THICK)   # (the approved sample: one thickness, 14 texels; the builder's 0.8 m is not used)
			for e in 2:
				var p := a if e == 0 else b
				var k := Vector2i(roundi(p.x * 20.0), roundi(p.z * 20.0))
				if not keys.has(k):
					keys[k] = []
				(keys[k] as Array).append(i * 2 + e)
		# links between ends that meet (two ends only, and not folding back on itself)
		var link := PackedInt32Array()
		link.resize(n * 2)
		link.fill(-1)
		for k in keys:
			var l: Array = keys[k]
			if l.size() != 2:
				continue
			var e0: int = l[0]
			var e1: int = l[1]
			if e0 / 2 == e1 / 2:
				continue
			var o0 := _out_dir(A, B, e0)
			var o1 := _out_dir(A, B, e1)
			# continuing through the joint: in along o0, out along -o1; turn = angle between o0 and -o1
			if o0.angle_to(-o1) > MAX_TURN or o0.angle_to(-o1) < -MAX_TURN:
				continue
			link[e0] = e1
			link[e1] = e0
		var used := PackedByteArray()
		used.resize(n)
		var runs: Array = []
		for pass_i in 2:
			for i in n:
				if used[i]:
					continue
				var ent := 0
				if pass_i == 0:
					if link[i * 2] < 0:
						ent = 0
					elif link[i * 2 + 1] < 0:
						ent = 1
					else:
						continue
				var run: Array = []
				var cur := i
				var closed := false
				while true:
					used[cur] = 1
					run.append(Vector2i(cur, ent))
					var nx := link[cur * 2 + (1 - ent)]
					if nx < 0:
						break
					if used[nx / 2]:
						closed = nx / 2 == run[0].x
						break
					cur = nx / 2
					ent = nx % 2
				runs.append([run, closed])
		if gates_on:
			runs = _make_gateway(runs, A, B)
			_gateways(runs, A, B)
		var brk := {}
		if breaks_on:
			brk = _pick_breaks(runs, A, B)
		var bb := Buf.new()
		var stones := 0
		var plants := 0
		for r in runs:
			var res := _build_run(r[0], bool(r[1]), A, B, DEP, bb, brk)
			stones += res.x
			plants += res.y
		if bb.v.size() > 0:
			body = ArrayMesh.new()
			body.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bb.arrays())
		stats = {"pieces": n, "runs": runs.size(), "tris": bb.idx.size() / 3, "stones": stones, "foot": plants,
			"breaks": brk.size(), "gates": gates.size() / 16, "ms": snappedf((Time.get_ticks_usec() - t0) / 1000.0, 0.1)}

	func _ends(pe: Vector2i, A: PackedVector3Array, B: PackedVector3Array) -> Array:
		return [A[pe.x], B[pe.x]] if pe.y == 0 else [B[pe.x], A[pe.x]]

	## A gateway in a long FIELD wall (the builder made only a handful, all by the road): one piece of a run of 10+
	## (not its first / last three) at least GATE_ROAD m from the road becomes the opening: pillars on both ends,
	## a gate across (a quarter stand open into the side away from the road). At most one per job (scatter cell).
	func _make_gateway(runs: Array, A: PackedVector3Array, B: PackedVector3Array) -> Array:
		var best := -1
		var best_ri := -1
		var best_h := 2.0
		var best_w := Vector2.ZERO
		for ri in runs.size():
			var run: Array = runs[ri][0]
			if run.size() < 10:
				continue
			for k in range(3, run.size() - 3):
				var pe: Vector2i = run[k]
				var e := _ends(pe, A, B)
				var a: Vector3 = e[0]
				var b: Vector3 = e[1]
				var L := Vector2(b.x - a.x, b.z - a.z).length()
				if L < 2.6 or L > 4.6:
					continue
				var wx := origin.x + (a.x + b.x) * 0.5
				var wz := origin.z + (a.z + b.z) * 0.5
				var h := _h2(roundi(wx * 2.0), roundi(wz * 2.0), 911)
				if h >= best_h:
					continue
				if world.on_road(wx, wz, GATE_ROAD) or world.in_box(wx, wz, 5.0):
					continue
				best_h = h
				best = k
				best_ri = ri
				best_w = Vector2(wx, wz)
		if best < 0:
			return runs
		if _h2(roundi(best_w.x), roundi(best_w.y), 912) >= GATE_P:
			return runs
		var run: Array = runs[best_ri][0]
		var closed: bool = runs[best_ri][1]
		var e := _ends(run[best], A, B)
		var a: Vector3 = e[0]
		var b: Vector3 = e[1]
		var out: Array = runs.duplicate()
		out.remove_at(best_ri)
		if closed:
			out.append([run.slice(best + 1) + run.slice(0, best), false])
		else:
			out.append([run.slice(0, best), false])
			out.append([run.slice(best + 1), false])
		log_lines.append("HD walls: gateway made in a field wall at (%.1f, %.1f)" % [origin.x + (a.x + b.x) * 0.5, origin.z + (a.z + b.z) * 0.5])
		return out

	## Wall gateways: every pair of open wall ends (not cut at a cell edge) 2.4-5.5 m apart that face each other
	## across the gap - the builder's field gates in walls, the openings _make_gateway makes - gets the GIF's gateway.
	## All open ends go into `ends` (the builder's other stone posts are squared to them).
	func _gateways(runs: Array, A: PackedVector3Array, B: PackedVector3Array) -> void:
		var E: Array = []      # [position, outward direction]
		for r in runs:
			if bool(r[1]):
				continue
			var run: Array = r[0]
			var e0 := _ends(run[0], A, B)
			var e1 := _ends(run[run.size() - 1], A, B)
			var p0: Vector3 = e0[0]
			var q0: Vector3 = e0[1]
			var p1: Vector3 = e1[1]
			var q1: Vector3 = e1[0]
			for pe in [[p0, Vector3(p0.x - q0.x, 0.0, p0.z - q0.z).normalized()], [p1, Vector3(p1.x - q1.x, 0.0, p1.z - q1.z).normalized()]]:
				var p: Vector3 = pe[0]
				var fx := fposmod(p.x, sub)
				var fz := fposmod(p.z, sub)
				if minf(fx, sub - fx) < 1.6 or minf(fz, sub - fz) < 1.6:
					continue
				E.append(pe)
		ends = E
		var used := {}
		for i in E.size():
			if used.has(i):
				continue
			var best := -1
			var bd := 5.5
			var pi: Vector3 = E[i][0]
			var di: Vector3 = E[i][1]
			for j in E.size():
				if j == i or used.has(j):
					continue
				var pj: Vector3 = E[j][0]
				var dj: Vector3 = E[j][1]
				var g := Vector3(pj.x - pi.x, 0.0, pj.z - pi.z)
				var dl := g.length()
				if dl < 2.4 or dl > bd:
					continue
				g /= dl
				if di.dot(g) > 0.8 and dj.dot(-g) > 0.8:
					best = j
					bd = dl
			if best >= 0:
				used[i] = true
				used[best] = true
				_gateway(pi, E[best][0])

	## The GIF's gateway across the opening a..b (wall ends): two square stone pillars, as wide along the wall as
	## needed for the gate between them to keep the GIF's squat shape (GATE_W wide, GATE_H tall), and the gate,
	## shut, or (a quarter of them) standing open into the side away from the road.
	func _gateway(a: Vector3, b: Vector3) -> void:
		var al := Vector3(b.x - a.x, 0.0, b.z - a.z)
		var W := al.length()
		al /= W
		var s3 := Vector3(-al.z, 0.0, al.x)
		var g := clampf(W + 0.5 - 2.0 * 0.5, GATE_W.x, GATE_W.y)
		var pw := clampf((W + 0.5 - g) * 0.5, 0.5, 1.2)
		g = W + 0.5 - 2.0 * pw
		if g < 1.6:
			return
		var c0 := a - al * 0.25 + al * pw * 0.5
		var c1 := b + al * 0.25 - al * pw * 0.5
		for c: Vector3 in [c0, c1]:
			var X := al * pw
			var Z := s3 * PILLAR_D
			var y := minf(ground(c.x - al.x * pw * 0.4, c.z - al.z * pw * 0.4), ground(c.x + al.x * pw * 0.4, c.z + al.z * pw * 0.4))
			pillars.append_array(PackedFloat32Array([X.x, 0.0, Z.x, c.x, 0.0, 1.35, 0.0, y - 0.1,
				X.z, 0.0, Z.z, c.z, 0.62, 0.59, 0.53, 1.0]))
		var hinge := a - al * 0.25 + al * (pw + 0.02)
		var length := g - 0.04
		var d := al
		var wx := origin.x + hinge.x
		var wz := origin.z + hinge.z
		if _h2(roundi(wx), roundi(wz), 913) < 0.25:
			var away := s3 * float(_far_side(wx, wz, s3))
			var ang := deg_to_rad(70.0 + 25.0 * _h2(roundi(wx), roundi(wz), 914))
			d = al * cos(ang) + away * sin(ang)
		# the gate follows the ground's slope (owner: "make gate follow gradient of road"): sheared like the walls -
		# uprights vertical, its bars rising with the ground from hinge to latch - and lifted by any hump between,
		# so its foot keeps the same small gap all along
		var ya := ground(hinge.x, hinge.z)
		var lt := hinge + d * length
		var yb := ground(lt.x, lt.z)
		var lift := 0.0
		for k in range(1, 8):
			var f := k / 8.0
			var pm := hinge + d * length * f
			lift = maxf(lift, ground(pm.x, pm.z) - lerpf(ya, yb, f))
		var X := d * length + Vector3(0.0, yb - ya, 0.0)
		var Z := Vector3(-d.z, 0.0, d.x)
		gates.append_array(PackedFloat32Array([X.x, 0.0, Z.x, hinge.x, X.y, GATE_H, 0.0, ya + lift + 0.03,
			X.z, 0.0, Z.z, hinge.z, 0.50, 0.40, 0.29, 1.0]))
		hide.append(a)
		hide.append(b)
		hide.append(a + al * 0.15)
		hide.append(b - al * 0.15)
		if log_lines.size() < 60:
			log_lines.append("HD walls: gateway at (%.1f, %.1f), opening %.2f m, gate %.2f m, pillars %.2f m" % [origin.x + (a.x + b.x) * 0.5, origin.z + (a.z + b.z) * 0.5, W, g, pw])
	## +1 / -1: which side of a wall at (wx, wz) (across direction s3) is further from the road.
	func _far_side(wx: float, wz: float, s3: Vector3) -> int:
		var sc := [0, 0]
		for si in 2:
			var sg := -1.0 if si == 0 else 1.0
			var px := wx + s3.x * sg * 1.5
			var pz := wz + s3.z * sg * 1.5
			var m := 0
			for mg: float in [0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0]:
				if world.on_road(px, pz, mg):
					break
				m += 1
			sc[si] = m
		return 1 if sc[1] >= sc[0] else -1

	## Collapsed pieces: in every BREAK_CELL m square (by piece middle) at most one, from the pieces in its middle
	## 20 x 20 m (so two are never closer than 12 m), with a chance of (pieces in the square) / BREAK_EVERY; never in a
	## run of fewer than five pieces or in its first / last two (gateways and wall ends), never a piece under 2.4 m.
	func _pick_breaks(runs: Array, A: PackedVector3Array, B: PackedVector3Array) -> Dictionary:
		var cells := {}    # Vector2i -> [count, best piece, best hash]
		for r in runs:
			var run: Array = r[0]
			var closed: bool = r[1]
			# metres along the run to each piece's middle (keep 8 m from open ends: gateways, wall ends)
			var cum := PackedFloat32Array()
			var tot := 0.0
			for k in run.size():
				var pk: Vector2i = run[k]
				var lk := Vector2(B[pk.x].x - A[pk.x].x, B[pk.x].z - A[pk.x].z).length()
				cum.append(tot + lk * 0.5)
				tot += lk
			for k in run.size():
				var pe: Vector2i = run[k]
				var mx := origin.x + (A[pe.x].x + B[pe.x].x) * 0.5
				var mz := origin.z + (A[pe.x].z + B[pe.x].z) * 0.5
				var ck := Vector2i(floori(mx / BREAK_CELL), floori(mz / BREAK_CELL))
				if not cells.has(ck):
					cells[ck] = [0, -1, 2.0]
				var c: Array = cells[ck]
				var lpe := Vector2(B[pe.x].x - A[pe.x].x, B[pe.x].z - A[pe.x].z).length()
				c[0] = float(c[0]) + lpe / 3.0        # (in 3 m pieces: the builder's field walls; roadside ones are 2 m)
				if run.size() < 4 or k < 2 or k > run.size() - 3:
					continue
				if not closed and (cum[k] < 8.0 or tot - cum[k] < 8.0):
					continue
				if Vector2(B[pe.x].x - A[pe.x].x, B[pe.x].z - A[pe.x].z).length() < 1.9:   # (roadside pieces are ~2 m)
					continue
				var fx := fposmod(mx, BREAK_CELL)
				var fz := fposmod(mz, BREAK_CELL)
				if fx < 6.0 or fx > BREAK_CELL - 6.0 or fz < 6.0 or fz > BREAK_CELL - 6.0:
					continue
				var h := _h2(roundi(mx * 4.0), roundi(mz * 4.0), 931)
				if h < float(c[2]):
					c[1] = pe.x
					c[2] = h
		var out := {}
		for ck in cells:
			var c: Array = cells[ck]
			if int(c[1]) < 0:
				continue
			# (x 1.8: only some squares have a piece in their middle that may collapse)
			if _h2(ck.x, ck.y, 932) < minf(1.3 * float(c[0]) / BREAK_EVERY, 0.95):
				out[int(c[1])] = true
		return out

	## A collapse's staircase V across a piece L m long: [[u0, u1, top over the datum (m)], ...] from the piece's
	## start, plus [c0, c1] the part with no coping (widened later to whole coping stones). The V is about 1.2 m
	## across at the top and 10-13 texels deep, in 3-texel steps (the GIF's ~36 x 12 texel gap).
	## u moved out of any coping upright it falls in (dir -1: to the upright's start, +1: to its end), so a collapse's
	## no-coping stretch ends in a gap between stones (else the dark packing shows beside a missing stone).
	func _cope_edge(u: float, variant: int, dir: int) -> float:
		var list: Array = uprights[variant]
		var tt := floori(u * PPM / 192.0)
		for t: int in [tt - 1, tt, tt + 1]:
			var base: float = t * 192.0 / PPM
			for up in list:
				var a := base + float(up[0]) / PPM
				var b := a + float(up[1]) / PPM
				if u > a and u < b:
					return a - 0.5 / PPM if dir < 0 else b + 0.5 / PPM
		return u

	static func _break_steps(L: float, sd: int) -> Array:
		# the GIF's collapse: a V about half the wall deep or more (16-21 texels of the 31 to the body top) and
		# 1.5-2 m across at the top on a 3 m piece (a 2 m roadside piece: as wide as fits), with ragged steps: each
		# 2-5 texel column group drops on its own by 0-4 texels more or less, in 2-texel steps
		var kw := clampf((L - 0.25) / 2.0, 0.6, 1.0)
		var c := L * 0.5 + (_h2(sd, 1, 941) - 0.5) * 0.25 * kw
		var depth := 16.0 + floorf(_h2(sd, 2, 942) * 6.0)
		var hvl := (0.78 + 0.18 * _h2(sd, 3, 943)) * kw
		var hvr := (0.78 + 0.18 * _h2(sd, 4, 944)) * kw
		hvl = minf(hvl, c - 0.1)
		hvr = minf(hvr, L - c - 0.1)
		var x0 := floori((c - hvl) * PPM)
		var x1 := ceili((c + hvr) * PPM)
		var cols := []
		var gx := x0
		var jit := 0.0
		var gi := 0
		for x in range(x0, x1):
			if x >= gx:
				gi += 1
				gx = x + 2 + int(_h2(sd, gi, 945) * 4.0)
				jit = (_h2(sd, gi, 946) - 0.45) * 8.0
			var u := (x + 0.5) / PPM
			var t := (c - u) / hvl if u < c else (u - c) / hvr
			var drop := depth * pow(maxf(0.0, 1.0 - t), 0.65)
			if t < 0.97:
				drop = clampf(drop + jit * minf(1.0, (1.0 - t) * 3.0), 1.0, depth + 2.0)
			drop = 2.0 * roundf(drop / 2.0)
			cols.append(31.0 - drop)
		var steps := []
		var s0 := x0
		for i in range(1, cols.size() + 1):
			if i == cols.size() or cols[i] != cols[i - 1]:
				steps.append([float(s0) / PPM, float(x0 + i) / PPM, float(cols[i - 1]) / PPM])
				s0 = x0 + i
		return [steps, [c - hvl - 0.1, c + hvr + 0.1]]

	static func _out_dir(A: PackedVector3Array, B: PackedVector3Array, e: int) -> Vector2:
		var i := e / 2
		var d := Vector2(B[i].x - A[i].x, B[i].z - A[i].z).normalized()
		return d if e % 2 == 1 else -d

	## One run: its cross-sections (every SUB metres and at every joint), the body mesh, its coping stones and foot
	## plants. Returns (stones, plants).
	func _build_run(run: Array, closed: bool, A: PackedVector3Array, B: PackedVector3Array, DEP: PackedFloat32Array, bb: Buf, brk: Dictionary = {}) -> Vector2i:
		# the run's random choices come from its first point (as before; made first now: a collapse needs the strip)
		var p00: Vector3 = _ends(run[0], A, B)[0]
		var rng := RandomNumberGenerator.new()
		var wx0 := origin.x + p00.x
		var wz0 := origin.z + p00.z
		rng.seed = hash(Vector3i(roundi(wx0 * 10.0), roundi(wz0 * 10.0), 77))
		var variant := rng.randi() % maxi(1, uprights.size())
		var seed := rng.randf()
		var u0 := floorf(rng.randf() * 192.0) / PPM        # slide the face texture by whole texels
		# cross-section samples
		var P := PackedVector3Array()     # x, datum (ground - SINK), z
		var SD := PackedVector2Array()    # the direction of the segment that starts here (last: the one ending here)
		var D := PackedFloat32Array()     # depth
		var TOP := PackedFloat32Array()   # body top over the datum (BODY_H; lower in a collapse)
		var NB := PackedByteArray()       # 1 = no coping band / packing here (a collapse)
		var zones: Array = []             # collapses: [u0, u1 (no coping), piece direction, u of the V's middle]
		var upos := u0                    # u at the piece's start
		for ri in run.size():
			var pe: Vector2i = run[ri]
			var pa := A[pe.x] if pe.y == 0 else B[pe.x]
			var pb := B[pe.x] if pe.y == 0 else A[pe.x]
			var L := Vector2(pb.x - pa.x, pb.z - pa.z).length()
			var d := Vector2(pb.x - pa.x, pb.z - pa.z) / maxf(L, 1e-4)
			var k := maxi(1, ceili(L / SUB))
			var start := P.size()
			# sample list along the piece: [t, top, no band]
			var ts: Array = []
			if brk.has(pe.x):
				var sd := hash(Vector2i(roundi((origin.x + pa.x) * 4.0), roundi((origin.z + pa.z) * 4.0)))
				var bs := _break_steps(L, sd)
				var steps: Array = bs[0]
				var cz: Array = bs[1]
				var c0 := _cope_edge(upos + float(cz[0]), variant, -1) - upos
				var c1 := _cope_edge(upos + float(cz[1]), variant, 1) - upos
				# the no-coping stretch ends in a gap between coping stones INSIDE the piece (moved inwards past the
				# stone at the piece's end if need be; the V is then trimmed to it): no dark packing shows
				if c0 < 0.03:
					c0 = _cope_edge(upos + 0.03, variant, 1) - upos
				if c1 > L - 0.03:
					c1 = _cope_edge(upos + L - 0.03, variant, -1) - upos
				c0 = clampf(c0, 0.02, L - 0.02)
				c1 = clampf(c1, 0.02, L - 0.02)
				var kept: Array = []
				for st in steps:
					var sa := maxf(float(st[0]), c0 + 0.03)
					var sb := minf(float(st[1]), c1 - 0.03)
					if sb > sa + 0.01:
						kept.append([sa, sb, float(st[2])])
				if kept.is_empty() or c1 - c0 < 0.8:
					kept = []
				steps = kept
				if not steps.is_empty():
					var eps := 0.0008
					var tops := func(u: float) -> float:
						for st in steps:
							if u >= float(st[0]) and u < float(st[1]):
								return float(st[2])
						return BODY_H
					var bounds := [c0, c1]
					for st in steps:
						bounds.append(float(st[0]))
						bounds.append(float(st[1]))
					bounds.sort()
					for j in range(0 if ri == 0 else 1, k + 1):
						var u := L * float(j) / k
						if u < c0 - 0.05 or u > c1 + 0.05:
							ts.append([u / L, BODY_H, 0])
					var last := -1.0
					for bu: float in bounds:
						if bu - last < 0.002 or bu <= 0.0 or bu >= L:
							continue
						last = bu
						var ina := bu - eps > c0 and bu - eps < c1
						var inb := bu + eps > c0 and bu + eps < c1
						ts.append([(bu - eps) / L, tops.call(bu - eps), 1 if ina else 0])
						ts.append([(bu + eps) / L, tops.call(bu + eps), 1 if inb else 0])
					ts.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
					zones.append([upos + c0, upos + c1, d, upos + (float(steps[0][0]) + float(steps[steps.size() - 1][1])) * 0.5, start])
			if ts.is_empty():
				for j in range(0 if ri == 0 else 1, k + 1):
					ts.append([float(j) / k, BODY_H, 0])
			for tv in ts:
				var t: float = tv[0]
				var x := lerpf(pa.x, pb.x, t)
				var z := lerpf(pa.z, pb.z, t)
				P.append(Vector3(x, ground(x, z) - SINK, z))
				SD.append(d)
				D.append(DEP[pe.x])
				TOP.append(float(tv[1]))
				NB.append(int(tv[2]))
			# (the segment starting at a joint belongs to the next piece: its direction is set on the next pass)
			if ri > 0:
				SD[start - 1] = d
			upos += L
		var m := P.size()
		if m < 2:
			return Vector2i.ZERO
		# per sample: arc length, across vector (mitred), heights
		var U := PackedFloat32Array()
		var S := PackedVector2Array()
		var HB := PackedFloat32Array()
		var u := u0
		for k in m:
			if k > 0:
				u += Vector2(P[k].x - P[k - 1].x, P[k].z - P[k - 1].z).length()
			U.append(u)
			var dn := SD[k]
			var dp := SD[k - 1] if k > 0 else (SD[m - 2] if closed else dn)
			if k == m - 1:
				dn = SD[m - 1] if not closed else SD[0]
				dp = SD[m - 1]
			var avg := (dp + dn)
			if avg.length_squared() < 1e-6:
				avg = dn
			avg = avg.normalized()
			var cosh := clampf(avg.dot(dn), 0.5, 1.0)
			S.append(Vector2(-avg.y, avg.x) / cosh)
			HB.append(TOP[k] + BODY_VAR * (vnoise(origin.x + P[k].x, origin.z + P[k].z, 14.0, 3) * 2.0 - 1.0))
		var colr := Color((variant + 0.5) / 4.0, seed, 0.0, 1.0)
		# an open end on a scatter cell's edge carries on in the next cell: no end face, no cap there
		var cont := [false, false]
		if not closed:
			for e in 2:
				var pe := P[0] if e == 0 else P[m - 1]
				var fx := fposmod(pe.x, sub)
				var fz := fposmod(pe.z, sub)
				cont[e] = minf(fx, sub - fx) < 1.6 or minf(fz, sub - fz) < 1.6
		# ---- the body (vertical slab THICK thick): per side foot / body top (face), and the inset band from the body
		# top to BAND_H above it (dark packing near by, the coping strip far away); lids at the body top (full width)
		# and the packing top (inset); the ends to the body top
		var side_ix: Array = [PackedInt32Array(), PackedInt32Array()]    # 4 vertices per sample per side
		var lid1 := PackedInt32Array()
		var lid2 := PackedInt32Array()
		var Ytop := PackedFloat32Array()
		var hh := THICK * 0.5
		var hi := hh - INSET
		for k in m:
			var c := P[k]
			var s3 := Vector3(S[k].x, 0.0, S[k].y)
			var ytop := c.y + HB[k]
			Ytop.append(ytop)
			for si in 2:
				var sg := -1.0 if si == 0 else 1.0
				var part := 0.0 if si == 0 else 5.0
				var fx := c.x + s3.x * hh * sg
				var fz := c.z + s3.z * hh * sg
				var ybot := minf(c.y, ground(fx, fz) - 0.08)
				var nrm := (s3 * sg).normalized()
				var arr: PackedInt32Array = side_ix[si]
				arr.append(bb.add(Vector3(fx, ybot, fz), nrm, Vector2(U[k], ybot - c.y), Vector2(part, HB[k]), colr))
				arr.append(bb.add(Vector3(fx, ytop, fz), nrm, Vector2(U[k], HB[k]), Vector2(part, HB[k]), colr))
				arr.append(bb.add(Vector3(c.x + s3.x * hi * sg, ytop, c.z + s3.z * hi * sg), nrm, Vector2(U[k], HB[k]), Vector2(part, HB[k]), colr))
				var bnd := 0.0 if NB[k] else BAND_H
				arr.append(bb.add(Vector3(c.x + s3.x * hi * sg, ytop + bnd, c.z + s3.z * hi * sg), nrm, Vector2(U[k], HB[k] + bnd), Vector2(part, HB[k]), colr))
				side_ix[si] = arr
			var lpart := 3.0 if NB[k] else 1.0      # (3: the open top of a collapse, painted as coping-top stone)
			var pk := 0.0 if NB[k] else PACK_H
			lid1.append(bb.add(Vector3(c.x - s3.x * hh, ytop, c.z - s3.z * hh), Vector3.UP, Vector2(U[k], -hh), Vector2(lpart, HB[k]), colr))
			lid1.append(bb.add(Vector3(c.x + s3.x * hh, ytop, c.z + s3.z * hh), Vector3.UP, Vector2(U[k], hh), Vector2(lpart, HB[k]), colr))
			lid2.append(bb.add(Vector3(c.x - s3.x * hi, ytop + pk, c.z - s3.z * hi), Vector3.UP, Vector2(U[k], -hi), Vector2(1.0, HB[k]), colr))
			lid2.append(bb.add(Vector3(c.x + s3.x * hi, ytop + pk, c.z + s3.z * hi), Vector3.UP, Vector2(U[k], hi), Vector2(1.0, HB[k]), colr))
		for k in range(1, m):
			var s3 := Vector3(S[k].x, 0.0, S[k].y)
			for si in 2:
				var sg := -1.0 if si == 0 else 1.0
				var arr: PackedInt32Array = side_ix[si]
				var a0 := (k - 1) * 4
				var a1 := k * 4
				bb.quad(arr[a0], arr[a1], arr[a1 + 1], arr[a0 + 1], s3 * sg)
				bb.quad(arr[a0 + 2], arr[a1 + 2], arr[a1 + 3], arr[a0 + 3], s3 * sg)
			if U[k] - U[k - 1] < 0.003:
				# a step in a collapse: the riser between the two tops, painted as an end face (stones in section)
				var dy := Ytop[k - 1] - Ytop[k]
				if absf(dy) > 0.001:
					var c := P[k]
					var d3 := Vector3(SD[k].x, 0.0, SD[k].y) * (1.0 if dy > 0.0 else -1.0)
					var y0 := minf(Ytop[k - 1], Ytop[k])
					var y1 := maxf(Ytop[k - 1], Ytop[k])
					var ids: Array = []
					for sg: float in [-1.0, 1.0]:
						for yy: float in [y0, y1]:
							ids.append(bb.add(Vector3(c.x + s3.x * hh * sg, yy, c.z + s3.z * hh * sg), d3,
								Vector2(hh + sg * hh, yy - c.y), Vector2(2.0, yy - c.y), colr))
					bb.quad(ids[0], ids[2], ids[3], ids[1], d3)
				continue
			bb.quad(lid1[(k - 1) * 2], lid1[k * 2], lid1[k * 2 + 1], lid1[(k - 1) * 2 + 1], Vector3.UP)
			bb.quad(lid2[(k - 1) * 2], lid2[k * 2], lid2[k * 2 + 1], lid2[(k - 1) * 2 + 1], Vector3.UP)
		if not closed:
			for ei in 2:
				if cont[ei]:
					continue
				var e := 0 if ei == 0 else m - 1
				var t3 := Vector3(SD[e].x, 0.0, SD[e].y) * (-1.0 if e == 0 else 1.0)
				var l: PackedInt32Array = side_ix[0]
				var rr: PackedInt32Array = side_ix[1]
				var ids: Array = []
				# the end's own vertices: UV = (metres across 0..THICK, up), UV2.x 2 = the start's end tile, 7 the end's
				for si in 2:
					var arr: PackedInt32Array = l if si == 0 else rr
					var sg := -1.0 if si == 0 else 1.0
					var ac := hh + sg * hh * (1.0 if e == 0 else -1.0)
					for j in 2:
						var vp: Vector3 = bb.v[arr[e * 4 + j]]
						var vv: float = bb.uv[arr[e * 4 + j]].y
						ids.append(bb.add(vp, t3, Vector2(ac, vv), Vector2(2.0 if e == 0 else 7.0, HB[e]), colr))
				bb.quad(ids[0], ids[2], ids[3], ids[1], t3)
		# ---- coping: one block per upright of the run's strip (at the same u as the far band draws it), end caps
		var stones := 0
		_ui = 0
		var list: Array = uprights[variant]
		var lo := U[0] + (0.0 if closed or cont[0] else CAP_W + 1.0 / PPM)
		var hi_u := U[m - 1] - (0.0 if closed or cont[1] else CAP_W + 1.0 / PPM)
		var tt := floori(U[0] * PPM / 192.0)
		while tt * 192.0 / PPM <= hi_u:
			var base := tt * 192.0 / PPM
			for up in list:
				var ua := base + float(up[0]) / PPM
				var w := float(up[1]) / PPM
				if ua < lo or ua + w > hi_u:
					continue
				var gone := false
				for zn in zones:
					if ua + w > float(zn[0]) + 0.002 and ua < float(zn[1]) - 0.002:
						gone = true
				if gone:
					continue
				_block(ua + w * 0.5, w, float(up[2]) / PPM, Color((float(up[0]) + 0.5) / 256.0, (variant + 0.5) / 8.0, 0.0, 1.0), P, U, Ytop, SD, m)
				stones += 1
			tt += 1
		if not closed and caps.size() >= 2:
			for ei in 2:
				if cont[ei]:
					continue
				var cp: Array = caps[ei]
				var cw := float(cp[1]) / PPM
				var uc := U[0] + cw * 0.5 if ei == 0 else U[m - 1] - cw * 0.5
				_block(uc, cw, float(cp[2]) / PPM, Color((float(cp[0]) + 0.5) / 256.0, (float(cp[4]) + 0.5) / 256.0, 0.5 if ei == 0 else 0.75, 1.0), P, U, Ytop, SD, m)
				stones += 1
		# ---- collapses: fallen coping stones on the steps and at the foot (the side away from the road)
		for zn in zones:
			stones += _rubble(zn, P, U, Ytop, SD, m)
		# ---- foot plants on both sides
		var plants := 0
		if not foot_cells.is_empty():
			plants = _foot(P, SD, D, U, m, rng, zones)
		return Vector2i(stones, plants)

	## A collapse's fallen coping stones (zn = [u0, u1, piece direction, u of the V's middle, its first sample]):
	## 2-4 tipped over on the steps of the V, 2-3 on the ground at the foot on the side away from the road (never on a
	## road or in a junction box). Coping blocks painted from the run's strip, so they match the stones still up.
	func _fallen(zn: Array, variant: int, P: PackedVector3Array, U: PackedFloat32Array, Ytop: PackedFloat32Array, SD: PackedVector2Array, m: int) -> int:
		var list: Array = uprights[variant]
		var umid: float = zn[3]
		var i0: int = mini(int(zn[4]), m - 1)
		var dd: Vector2 = zn[2]
		var d3 := Vector3(dd.x, 0.0, dd.y)
		var s3 := Vector3(-dd.y, 0.0, dd.x)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(Vector2i(roundi((origin.x + P[i0].x) * 8.0), roundi((origin.z + P[i0].z) * 8.0)))
		var far := _far_side(origin.x + P[i0].x, origin.z + P[i0].z, s3)
		var spots: Array = []
		for k in rng.randi_range(2, 4):
			spots.append([umid + rng.randf_range(-0.55, 0.55), rng.randf_range(-0.07, 0.07), true])
		for k in rng.randi_range(2, 3):
			spots.append([umid + rng.randf_range(-0.6, 0.6), far * (THICK * 0.5 + rng.randf_range(0.15, 0.6)), false])
		var n := 0
		for sp in spots:
			var u: float = sp[0]
			var i := 0
			while i < m - 2 and U[i + 1] <= u:
				i += 1
			var f := clampf((u - U[i]) / maxf(U[i + 1] - U[i], 1e-4), 0.0, 1.0)
			var off: float = sp[1]
			var px := lerpf(P[i].x, P[i + 1].x, f) + s3.x * off
			var pz := lerpf(P[i].z, P[i + 1].z, f) + s3.z * off
			var y := 0.0
			if sp[2]:
				y = Ytop[i] if U[i + 1] - U[i] >= 0.003 else Ytop[i + 1]
			else:
				var wx := origin.x + px
				var wz := origin.z + pz
				if world.on_road(wx, wz, 0.35) or world.in_box(wx, wz, 0.5) or world.on_turnaround(wx, wz):
					continue
				y = ground(px, pz)
			var up: Array = list[rng.randi() % list.size()]
			var w := float(up[1]) / PPM
			var h := float(up[2]) / PPM
			var tip := rng.randf_range(1.35, 1.75) * (1.0 if rng.randf() < 0.5 else -1.0)
			var yaw := rng.randf_range(-0.5, 0.5) if sp[2] else rng.randf_range(-PI, PI)
			var rb := Basis(Vector3.UP, yaw) * Basis(s3, tip)
			var X := rb * (d3 * w)
			var Y := rb * (Vector3.UP * h)
			var Zb := rb * (s3 * THICK * 0.8)
			# (centred on the spot; its lowest corner just in the ground / on the step)
			var O := Vector3(px - Y.x * 0.5, y + w * 0.5 * absf(sin(tip)) - 0.015 + maxf(-Y.y, 0.0), pz - Y.z * 0.5)
			var ck := Vector2i(floori(px / CHUNK), floori(pz / CHUNK))
			if not cope.has(ck):
				cope[ck] = [PackedFloat32Array()]
			var per: Array = cope[ck]
			var pa: PackedFloat32Array = per[0]
			per[0] = PackedFloat32Array()
			pa.append_array(PackedFloat32Array([X.x, Y.x, Zb.x, O.x, X.y, Y.y, Zb.y, O.y, X.z, Y.z, Zb.z, O.z,
				(float(up[0]) + 0.5) / 256.0, (variant + 0.5) / 8.0, 0.0, 1.0]))
			per[0] = pa
			n += 1
		if log_lines.size() < 40:
			log_lines.append("HD walls: collapsed section at (%.1f, %.1f), %d fallen stones" % [origin.x + P[i0].x, origin.z + P[i0].z, n])
		return n

	## A collapse's rubble (zn = [u0, u1, piece direction, u of the V's middle, first sample]): loose stone blocks of
	## mixed sizes packed into the V (some stacked), and tumbled in a heap at the foot on the side away from the road
	## (a few close in on the road side when there is room; never on a road or in a junction box). Gate shader mode 2.
	func _rubble(zn: Array, P: PackedVector3Array, U: PackedFloat32Array, Ytop: PackedFloat32Array, SD: PackedVector2Array, m: int) -> int:
		var u0: float = zn[0]
		var u1: float = zn[1]
		var umid: float = zn[3]
		var i0: int = mini(int(zn[4]), m - 1)
		var dd: Vector2 = zn[2]
		var d3 := Vector3(dd.x, 0.0, dd.y)
		var s3 := Vector3(-dd.y, 0.0, dd.x)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(Vector3i(roundi((origin.x + P[i0].x) * 8.0), roundi((origin.z + P[i0].z) * 8.0), 5))
		var far := float(_far_side(origin.x + P[i0].x, origin.z + P[i0].z, s3))
		var n := 0
		var spots: Array = []     # [u, across, kind 0 in the V / 1 foot]
		var u := u0 + 0.04
		while u < u1 - 0.06:
			spots.append([u, rng.randf_range(-0.12, 0.12), 0])
			if rng.randf() < 0.55:
				spots.append([u + rng.randf_range(-0.04, 0.04), rng.randf_range(-0.1, 0.1), 0])
			u += rng.randf_range(0.11, 0.2)
		var hw := (u1 - u0) * 0.5 + 0.25
		for k in rng.randi_range(9, 15):
			var a := rng.randf_range(-1.0, 1.0)
			spots.append([umid + a * absf(a) * hw, far * (THICK * 0.5 + 0.04 + pow(rng.randf(), 1.7) * 0.85), 1])
		for k in rng.randi_range(2, 4):
			spots.append([umid + rng.randf_range(-0.6, 0.6) * hw, -far * (THICK * 0.5 + 0.04 + rng.randf() * 0.35), 1])
		var tops := {}            # (pile height already used at a spot, by 8 cm cell)
		for sp in spots:
			var su: float = sp[0]
			var i := 0
			while i < m - 2 and U[i + 1] <= su:
				i += 1
			var f := clampf((su - U[i]) / maxf(U[i + 1] - U[i], 1e-4), 0.0, 1.0)
			var off: float = sp[1]
			var px := lerpf(P[i].x, P[i + 1].x, f) + s3.x * off
			var pz := lerpf(P[i].z, P[i + 1].z, f) + s3.z * off
			var y := 0.0
			if int(sp[2]) == 0:
				y = Ytop[i] if U[i + 1] - U[i] >= 0.003 else Ytop[i + 1]
			else:
				var wx := origin.x + px
				var wz := origin.z + pz
				if world.on_road(wx, wz, 0.5) or world.in_box(wx, wz, 0.6) or world.on_turnaround(wx, wz):
					continue
				y = ground(px, pz)
			var big := int(sp[2]) == 1 and rng.randf() < 0.35
			var w := rng.randf_range(0.13, 0.3) * (1.25 if big else 1.0)
			var h := rng.randf_range(0.07, 0.15) * (1.2 if big else 1.0)
			var dep := rng.randf_range(0.14, 0.34)
			var key := Vector2i(roundi(px / 0.08), roundi(pz / 0.08))
			var y0 := y + float(tops.get(key, 0.0))
			tops[key] = float(tops.get(key, 0.0)) + h * 0.7
			var yaw := rng.randf_range(-0.4, 0.4) if int(sp[2]) == 0 else rng.randf_range(-PI, PI)
			var rb := Basis(Vector3.UP, yaw) * Basis(d3, rng.randf_range(-0.18, 0.18)) * Basis(s3, rng.randf_range(-0.15, 0.15))
			var X := rb * (d3 * w)
			var Y := rb * (Vector3.UP * h)
			var Zb := rb * (s3 * dep)
			var O := Vector3(px, y0 - 0.02, pz)
			var ck := Vector2i(floori(px / CHUNK), floori(pz / CHUNK))
			var rbuf: PackedFloat32Array = rubble.get(ck, PackedFloat32Array())
			rubble.erase(ck)
			rbuf.append_array(PackedFloat32Array([X.x, Y.x, Zb.x, O.x, X.y, Y.y, Zb.y, O.y, X.z, Y.z, Zb.z, O.z,
				rng.randf(), rng.randf(), 0.0, 1.0]))
			rubble[ck] = rbuf
			n += 1
		if log_lines.size() < 60:
			log_lines.append("HD walls: collapsed section at (%.1f, %.1f), %d rubble stones" % [origin.x + P[i0].x, origin.z + P[i0].z, n])
		return n

	## One coping block (upright or cap) centred at arc length uc along the run, w long, h tall, across the wall.
	func _block(uc: float, w: float, h: float, col: Color, P: PackedVector3Array, U: PackedFloat32Array, Ytop: PackedFloat32Array, SD: PackedVector2Array, m: int) -> void:
		while _ui < m - 2 and U[_ui + 1] < uc:
			_ui += 1
		var ui := _ui
		var f := clampf((uc - U[ui]) / maxf(U[ui + 1] - U[ui], 1e-4), 0.0, 1.0)
		var px := lerpf(P[ui].x, P[ui + 1].x, f)
		var pz := lerpf(P[ui].z, P[ui + 1].z, f)
		var yt := lerpf(Ytop[ui], Ytop[ui + 1], f)
		var slope := (Ytop[ui + 1] - Ytop[ui]) / maxf(U[ui + 1] - U[ui], 1e-3)
		var dd := SD[ui]
		var d3 := Vector3(dd.x, 0.0, dd.y)
		var s3 := Vector3(-dd.y, 0.0, dd.x)
		var X := d3 * w
		var Y := Vector3.UP * h
		var Zb := s3 * THICK
		var O := Vector3(px, yt - absf(slope) * w * 0.5 - 0.004, pz)
		var ck := Vector2i(floori(px / CHUNK), floori(pz / CHUNK))
		if not cope.has(ck):
			cope[ck] = [PackedFloat32Array()]
		var per: Array = cope[ck]
		var pa: PackedFloat32Array = per[0]
		per[0] = PackedFloat32Array()     # (drop the Array's reference first: else every append copies it)
		pa.append_array(PackedFloat32Array([X.x, Y.x, Zb.x, O.x, X.y, Y.y, Zb.y, O.y, X.z, Y.z, Zb.z, O.z, col.r, col.g, col.b, col.a]))
		per[0] = pa

	const KINDS := [["grass_long_0", 0.15], ["grass_long_1", 0.15], ["grass_long_2", 0.12], ["grass_mid_0", 0.11],
		["grass_mid_1", 0.11], ["campion", 0.07], ["stitchwort", 0.06], ["buttercup", 0.05], ["cow_parsley", 0.025],
		["nettle", 0.04], ["dock", 0.05], ["moss_mat", 0.05]]
	const BLOOM := {"campion": [0.6, 2.2], "stitchwort": [0.3, 1.4], "buttercup": [0.65, 1.95], "cow_parsley": [0.3, 1.35]}

	func _foot(P: PackedVector3Array, SD: PackedVector2Array, D: PackedFloat32Array, U: PackedFloat32Array, m: int, rng: RandomNumberGenerator, zones: Array = []) -> int:
		var plants := 0
		for si in 2:
			var sg := -1.0 if si == 0 else 1.0
			var ui := 0
			var uc := U[0] + rng.randf_range(0.0, 0.2)
			while uc < U[m - 1]:
				while ui < m - 2 and U[ui + 1] < uc:
					ui += 1
				var f := clampf((uc - U[ui]) / maxf(U[ui + 1] - U[ui], 1e-4), 0.0, 1.0)
				var dd := SD[ui]
				var s2 := Vector2(-dd.y, dd.x) * sg
				var hb := lerpf(D[ui], D[ui + 1], f) * 0.5
				var off := hb - 0.07 + pow(rng.randf(), 1.6) * 0.42
				var px := lerpf(P[ui].x, P[ui + 1].x, f) + s2.x * off
				var pz := lerpf(P[ui].z, P[ui + 1].z, f) + s2.y * off
				uc += rng.randf_range(FOOT_STEP.x, FOOT_STEP.y)
				var wx := origin.x + px
				var wz := origin.z + pz
				var patch := vnoise(wx, wz, 4.5, 21)
				if rng.randf() > 0.45 + 0.6 * patch:
					continue
				if world.on_road(wx, wz, 0.25) or world.in_box(wx, wz, 0.5) or world.on_turnaround(wx, wz):
					continue
				var in_gap := false
				for zn in zones:
					if uc > float(zn[0]) - 0.45 and uc < float(zn[1]) + 0.45:
						in_gap = true      # (no plants in a collapse or over its rubble)
				if in_gap:
					continue
				var r := rng.randf()
				var name: String = "grass_mid_0"
				for kd in KINDS:
					r -= float(kd[1])
					if r <= 0.0:
						name = kd[0]
						break
				if not foot_cells.has(name):
					continue
				var cell: Array = foot_cells[name]
				var sc := rng.randf_range(0.92, 1.1) * (1.08 if patch > 0.6 and name.begins_with("grass_long") else 1.0)
				var sx := float(cell[2]) / PPM * sc
				var sy := float(cell[3]) / PPM * sc
				var y := ground(px, pz) - 0.03
				var bl: Array = BLOOM.get(name, [0.0, 0.0])
				var ck := Vector2i(floori(px / CHUNK), floori(pz / CHUNK))
				var fb: PackedFloat32Array = foot.get(ck, PackedFloat32Array())
				foot.erase(ck)                  # (drop the dictionary's reference first: else every append copies it)
				var mir := -1.0 if rng.randf() < 0.5 else 1.0
				fb.append_array(PackedFloat32Array([sx, 0.0, 0.0, px, 0.0, sy, 0.0, y, 0.0, 0.0, 1.0, pz,
					rng.randf_range(0.86, 1.04), float(bl[0]) / 4.0, float(bl[1]) / 4.0, 1.0 if BLOOM.has(name) else 0.0,
					float(cell[0]), float(cell[1]), float(cell[2]) * mir, float(cell[3])]))
				foot[ck] = fb
				plants += 1
		return plants
