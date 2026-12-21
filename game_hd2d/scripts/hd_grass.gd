extends Node3D
## HD-2D verge and roadside-field grass (owner, 29 Nov 2026: "i dont like the green strip between road and
## fence/wall/trees. fill it with 3d pixel grass and weeds", "all road side fields and verges 3d grass").
## Cut-out pixel-art cards (assets/textures_hd2d/country/grass_atlas.png + grass.json, tools/make_grass_pixel_art.py,
## 32 texels per metre) that turn to face the camera (shaders/hd_grass.gdshader), two triangles each:
## - verge (tarmac edge .. 2.1 m): dense; close turf at the tarmac getting longer and weedier out to the boundary;
## - boundary foot (2.1 .. 4.4 m): long grass, seed heads, dock, nettle, campion, cow parsley, thistle (hidden inside
##   hedges / walls where there is one; at the foot of a wire fence it shows);
## - field (4.4 .. 18 m): a shorter, sparser carpet thinning out with distance from the road.
## Never on the road, side roads, junction boxes' tarmac, islands, turning loops, bridges or footways; in towns only on
## the grass verge between kerb and footway (WorldData.verge_at), none at dropped kerbs. Inside a junction box's circle
## (5 Dec 2026) the cards grow on the open ground round the box's tarmac up to its kerbs (junction_box.gd cover_ok /
## cover_y: not on the tarmac pieces + 0.5 m, nor on a town corner's pavement; none in a town box at all).
## Streaming like ground_cover.gd: CHUNK m of road per chunk, built nearest first; a chunk's build is resumable
## station by station within BUDGET_MS a frame (the whole window at once at the start of a ride). Each chunk has a
## near node (all cards, to NEAR m) and a far node (half of the cards, larger, NEAR .. FAR m).
## A child of GroundCover (setup / update from there). Switch: --no-hd-grass (main.gd). Fork-only file.

static var enabled := true
static var NO_WILD := OS.get_cmdline_user_args().has("--no-wildflowers")

const GrassShader := preload("res://shaders/hd_grass.gdshader")
const JB := preload("res://scripts/junction_box.gd")
const PPM := 32.0
const CROP_SHADE := 1.75      # (V-014) a crop card's height x this: the ground it hides behind it from 30 degrees up
const CHUNK := 16.0
const STEP := 1.0            # m between stations along the road (heights / checks per station)
static var NEAR := 100.0  # owner, 30 Nov 2026: the swap band still showed at 48 m, "make it even further away" (was 48)
#         # (visibility ranges go by each chunk's centre: at 34 m a chunk 35-50 m out showed only its far half)
static var FAR := 160.0          # (was 90; the build window `ahead` below grew to match)
# Low power mode (Settings.low(), 4 Dec 2026; owner: "trim distance"): the dense near cards to 55 m, the carpet to 110 m
const LOW_NEAR := 55.0
const LOW_FAR := 110.0
# The near / far swap (owner, 30 Nov 2026: "where it goes from low detail to high detail, flashes as it changes",
# "it appears at a set distance for every block rendered", with a 4K screen recording): the near and far nodes
# switched by each 16 m chunk's centre, so a straight cut across the verge - tall, dense, lit grass on the near side,
# the sparser, larger, darker far cards beyond - sat ~48 m out and jumped 16 m nearer each time a chunk crossed it
# (every ~1 s at speed). Now each card decides by its own distance from the camera, against a threshold that varies
# card by card over NEAR +- SWAP_BAND: the swap is a scattered band that moves smoothly with the camera.
# --grass-swap-old: as before.
const SWAP_BAND := 8.0
static var SWAP_OLD := OS.get_cmdline_user_args().has("--grass-swap-old")
const BUDGET_MS := 1.2       # (a station is ~0.5-1 ms: at 2.5 the p99 of ground cover was 4.3 ms)
const VERGE_END := 2.1       # m beyond the tarmac edge
const FOOT_END := 4.4
const WALL_END := 3.4       # m: low growth only between VERGE_END and this (walls stand 2.2-3.0 m out)
const FIELD_END := 18.0
const MOOR_END := 34.0         # (V-017) m: the moor carpet's furthest card (it thins out before that, moor_keep)
const CARD_REACH := 22.0 + MOOR_END - FIELD_END   # m: how far a chunk's cards can lie from its centre
const CROP_MAX_END := 64.0     # m: max distance a rural crop field extends to the next boundary wall/hedge/fence
const CROP_FALLBACK_END := 44.0
const BGRID_CELL := 3.5        # m: spatial hash cell for tile boundary pieces
const BOUNDARY_TYPES := ["wall", "hedge", "hedge_low", "wire_fence", "fence_rail", "fence_post"]
const WOOD_END := 14.0       # m: the wood floor cover reaches this far from the tarmac
# Bluebells beyond it (5 Dec 2026): from the road the floor near it hides behind the first trees, so a sparser carpet of
# only bluebells / wild garlic, a little larger, carries on between the trunks out to here (with the flower atlas only)
const BLUEBELL_END := 30.0
const ANCHORS := [0.12, 0.8, 1.6, 2.4, 3.4, 4.2, 5.0, 6.0, 7.0, 8.0, 12.0, 18.5]   # (4.2 / 6 / 7: road.gd's country banks end there)

var world: WorldData
var mat: ShaderMaterial
var mesh: ArrayMesh
var cells := {}
var flowers := {}
var wild := {}          # wildflower species -> [its cell names] (flowers.json; empty = no wildflowers)
var behind := 40.0
var ahead := 190.0   # was 150: must reach past FAR
var _chunks := {}        # c -> [near MultiMeshInstance3D, far MultiMeshInstance3D]
var _free: Array = []    # spare node pairs
var _job := {}           # the chunk being built: {c, d, s1, near, far}
var _logged := false
var stats := {"chunks": 0, "cards": 0, "ms": 0.0}
var wild_n := {}         # species -> wildflower cards placed so far (logged after WILD_LOG_AT chunks)
const WILD_LOG_AT := 10

func setup(w: WorldData) -> bool:
	world = w
	var dir := Settings.assets_dir().path_join("textures_hd2d").path_join("country")
	var ip := dir.path_join("grass_atlas.png")
	var jp := dir.path_join("grass.json")
	if not FileAccess.file_exists(ip) or not FileAccess.file_exists(jp):
		print("HD grass: no grass_atlas.png / grass.json: off")
		return false
	var img := Image.load_from_file(ip)
	var js = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if img == null or typeof(js) != TYPE_DICTIONARY:
		return false
	cells = js["cells"]
	flowers = js.get("flowers", {})
	# (seasons, 5 Dec 2026) heather is purple only in flower, late July to mid September; out of it its flower texels go
	# russet brown (hd_grass.gdshader kind 0.97), not missing. grass.json had it in flower all year.
	for k in ["heather_0", "heather_1", "heather_2"]:
		if flowers.has(k):
			flowers[k] = [1.55, 2.3, 3]
	# Wildflowers (5 Dec 2026, owner: "verge flowers like bluebells..etc"): PixelLab sprites in flower_atlas.png +
	# flowers.json (tools/pixel_props/flower_atlas.py), stacked under the grass atlas into one texture. Their cells
	# carry their own texels per metre (cell[4]); flowers[name][2] = 0 stems all year, 1 a bulb (the whole plant only
	# round its flowering), 2 evergreen (gorse). Alpha 200 / 254 in their texels = petal / leaf (hd_grass.gdshader).
	var fpath := dir.path_join("flower_atlas.png")
	var fjson := dir.path_join("flowers.json")
	if not NO_WILD and FileAccess.file_exists(fpath) and FileAccess.file_exists(fjson):
		var fimg := Image.load_from_file(fpath)
		var fjs = JSON.parse_string(FileAccess.get_file_as_string(fjson))
		if fimg != null and typeof(fjs) == TYPE_DICTIONARY:
			img.convert(Image.FORMAT_RGBA8)
			fimg.convert(Image.FORMAT_RGBA8)
			var h0 := img.get_height()
			var comb := Image.create(maxi(img.get_width(), fimg.get_width()), h0 + fimg.get_height(), false, Image.FORMAT_RGBA8)
			comb.blit_rect(img, Rect2i(0, 0, img.get_width(), h0), Vector2i.ZERO)
			comb.blit_rect(fimg, Rect2i(0, 0, fimg.get_width(), fimg.get_height()), Vector2i(0, h0))
			img = comb
			for k in fjs["cells"]:
				var c: Array = fjs["cells"][k]
				cells[k] = [float(c[0]), float(c[1]) + h0, float(c[2]), float(c[3]), float(c[4])]
			for k in fjs["flowers"]:
				flowers[k] = fjs["flowers"][k]
			wild = fjs.get("species", {})
			print("HD grass: %d wildflower species, %d sprites" % [wild.size(), (fjs["cells"] as Dictionary).size()])
	if Settings.lp("r"):
		NEAR = LOW_NEAR
		FAR = LOW_FAR
		ahead = FAR + 30.0
	mat = ShaderMaterial.new()
	mat.shader = GrassShader
	mat.set_shader_parameter("atlas", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("swap_on", not SWAP_OLD)
	mat.set_shader_parameter("swap_near", NEAR)
	mat.set_shader_parameter("swap_band", SWAP_BAND)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 1, 0), Vector3(-0.5, 1, 0)])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, mat)
	mesh.custom_aabb = AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.2, 1.0))
	_build_town_grid()
	print("HD grass: %d pixel cells at %d texels/m, verge to %.1f m, boundary foot to %.1f m, field carpet to %.0f m, drawn to %.0f / %.0f m" % [cells.size(), int(PPM), VERGE_END, FOOT_END, FIELD_END, NEAR, FAR])
	return true

func update(s: float) -> void:
	if world == null or mesh == null:
		return
	_lawns_update(s)
	var t0 := Time.get_ticks_usec()
	var fp := world.first_pass(s)
	s = fp.x
	var a := s - (behind if fp.y > 0.0 else ahead)
	var b := s + (ahead if fp.y > 0.0 else behind)
	var here := int(floorf(s / CHUNK))
	var want := {}
	if world.closed:
		var nch := maxi(1, int(ceilf(world.length / CHUNK)))
		for c in range(int(floorf(a / CHUNK)), int(floorf(b / CHUNK)) + 1):
			var rc := posmod(c, nch)
			want[rc] = mini(int(want.get(rc, 1 << 30)), absi(c - here))
	else:
		for c in range(int(floorf(maxf(0.0, a) / CHUNK)), int(floorf(minf(world.length, b) / CHUNK)) + 1):
			want[c] = absi(c - here)
	for c in _chunks.keys():
		if not want.has(c):
			for n in _chunks[c]:
				(n as MultiMeshInstance3D).multimesh.instance_count = 0
				(n as MultiMeshInstance3D).visible = false
			_free.append(_chunks[c])
			_chunks.erase(c)
	if not _job.is_empty() and not want.has(int(_job["c"])):
		_job = {}
	var first := _chunks.is_empty() and _job.is_empty()
	while true:
		if _job.is_empty():
			var best := -1
			var bd := 1 << 30
			for c in want:
				if not _chunks.has(c) and int(want[c]) < bd:
					bd = int(want[c])
					best = c
			if best < 0:
				break
			_job = {"c": best, "d": maxf(best * CHUNK, world.own_lo), "s1": minf(minf((best + 1) * CHUNK, world.length), world.own_hi),
				"near": PackedFloat32Array(), "far": PackedFloat32Array()}
		while float(_job["d"]) < float(_job["s1"]):
			_station(float(_job["d"]))
			_job["d"] = float(_job["d"]) + STEP
			if not first and (Time.get_ticks_usec() - t0) / 1000.0 > BUDGET_MS:
				break
		if float(_job["d"]) >= float(_job["s1"]):
			_finish()
		if not first and (Time.get_ticks_usec() - t0) / 1000.0 > BUDGET_MS:
			break
	if not first:
		stats["ms"] = maxf(float(stats["ms"]), (Time.get_ticks_usec() - t0) / 1000.0)

func _finish() -> void:
	var c: int = _job["c"]
	var pair: Array = _free.pop_back() if not _free.is_empty() else _new_pair()
	var bufs := [_job["near"], _job["far"]]
	var n := 0
	for k in 2:
		var mmi: MultiMeshInstance3D = pair[k]
		var buf: PackedFloat32Array = bufs[k]
		mmi.multimesh.instance_count = buf.size() / 20
		if buf.size() > 0:
			mmi.multimesh.buffer = buf
		mmi.visible = buf.size() > 0
		n += buf.size() / 20
	_chunks[c] = pair
	stats["chunks"] = int(stats["chunks"]) + 1
	stats["cards"] = int(stats["cards"]) + n
	if not _logged and n > 0:
		_logged = true
		print("HD grass: first chunk at km %.2f: %d near cards, %d far" % [c * CHUNK / 1000.0, (_job["near"] as PackedFloat32Array).size() / 20, (_job["far"] as PackedFloat32Array).size() / 20])
	if int(stats["chunks"]) == WILD_LOG_AT and not wild.is_empty():
		print("HD grass: wildflowers in the first %d chunks (%d cards): %s" % [WILD_LOG_AT, int(stats["cards"]), str(wild_n)])
	_job = {}

func _new_pair() -> Array:
	var pair: Array = []
	for k in 2:
		var mmi := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = mesh
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if SWAP_OLD:
			if k == 0:
				mmi.visibility_range_end = NEAR
				mmi.visibility_range_end_margin = 4.0
			else:
				mmi.visibility_range_begin = NEAR
				mmi.visibility_range_begin_margin = 4.0
				mmi.visibility_range_end = FAR
				mmi.visibility_range_end_margin = 8.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		else:
			# the swap is made card by card in the shader (hd_grass.gdshader `far_set`); the nodes only stop drawing
			# where none of their cards can be in the band (a chunk's cards lie up to CARD_REACH m from its centre)
			mmi.set_instance_shader_parameter("far_set", float(k))
			if k == 0:
				mmi.visibility_range_end = NEAR + SWAP_BAND + CARD_REACH
			else:
				mmi.visibility_range_begin = maxf(NEAR - SWAP_BAND - CARD_REACH, 0.0)
				mmi.visibility_range_end = FAR
				mmi.visibility_range_end_margin = 8.0
				mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi)
		pair.append(mmi)
	return pair

## Pick a cell for a card e metres beyond the tarmac edge.
# ------------------------------------------------------------------ wildflowers (5 Dec 2026)
## Where each wildflower grows: habitat -> [share, [[species, weight], ...]]. A card becomes species i with chance
## share x weight_i x _drift(i) (drifts along the road, gaps between), else it stays the grass / weed pick. Every species is
## placed all year; the shader shows its flowers only in its months (bulbs disappear altogether out of season), so in any
## month a few of them are in bloom and the rest are green leaves among the grass.
const WILD := {
	"wood": [0.7, [["bluebell", 1.0], ["wildgarlic", 0.3], ["primrose", 0.15], ["snowdrop", 0.25], ["foxglove", 0.08], ["flyagaric", 0.1]]],
	# conifer plantations (hd_forestry.gd): the verge, the open grassy ride, then the needle floor under the rows
	"pine_verge": [0.12, [["foxglove", 0.5], ["willowherb", 0.4], ["campion", 0.3], ["primrose", 0.1]]],
	"ride": [0.2, [["foxglove", 1.0], ["willowherb", 0.6], ["flyagaric", 0.15]]],
	"pine": [0.08, [["flyagaric", 1.0], ["foxglove", 0.1]]],
	"wood_verge": [0.24, [["bluebell", 1.0], ["campion", 0.6], ["cowparsley", 0.5], ["foxglove", 0.3], ["primrose", 0.3], ["willowherb", 0.2]]],
	"verge_in": [0.09, [["dandelion", 0.8], ["oxeye", 0.35], ["primrose", 0.2], ["cranesbill", 0.15], ["poppy", 0.12]]],
	"verge_out": [0.22, [["cowparsley", 0.8], ["campion", 0.5], ["oxeye", 0.4], ["knapweed", 0.35], ["cranesbill", 0.35],
		["meadowsweet", 0.2], ["willowherb", 0.18], ["primrose", 0.15], ["foxglove", 0.12], ["bluebell", 0.12], ["poppy", 0.1]]],
	"wall": [0.1, [["primrose", 0.4], ["dandelion", 0.4], ["campion", 0.2]]],
	"foot": [0.25, [["cowparsley", 0.7], ["willowherb", 0.4], ["campion", 0.4], ["meadowsweet", 0.3], ["foxglove", 0.25]]],
	"field": [0.035, [["dandelion", 0.7], ["oxeye", 0.6], ["cranesbill", 0.15]]],
	"crop_edge": [0.14, [["poppy", 1.0]]],
	"moor": [0.012, [["gorse", 1.0]]],
	"town": [0.11, [["daffodil", 1.0], ["dandelion", 0.5], ["snowdrop", 0.45], ["primrose", 0.2]]],
}
## The hand-drawn flower cells that the PixelLab ones replace wherever the old picks still name them.
const SWAP_DRAWN := {"bluebell": "bluebell", "campion": "campion", "cow_parsley": "cowparsley"}

func _habitat(kerb: bool, forest: bool, moor: bool, is_crop: bool, crop: int, field: bool, e: float, pine := false) -> String:
	if kerb:
		return "town"
	if pine:
		return "pine" if e > PINE_RIDE else ("ride" if e > VERGE_END else ("pine_verge" if e > 0.5 else ""))
	if forest:
		if e > WOOD_END:
			return ""                    # (_wild_floor has chosen already)
		return "wood" if e > VERGE_END else ("wood_verge" if e > 0.5 else "")
	if moor:
		return "moor" if e > 1.0 else ""
	if is_crop:
		return "crop_edge" if (crop <= 1 and e < FOOT_END + 4.0) else ""   # wheat / rapeseed margins
	if field:
		return "field"
	if e < 0.45:
		return ""
	if e < 1.3:
		return "verge_in"
	if e < VERGE_END:
		return "verge_out"
	if e < WALL_END:
		return "wall"
	return "foot"

func _wild(rng: RandomNumberGenerator, hab: String, d: float, e: float, sd: float) -> String:
	var r := rng.randf()
	if hab == "" or not WILD.has(hab):
		return ""
	var spec: Array = WILD[hab]
	var share: float = spec[0]
	var acc := 0.0
	for it in spec[1]:
		var sp: String = it[0]
		if not wild.has(sp):
			continue
		var dr := _drift(sp, d, e, sd)
		if sp == "bluebell" and (hab == "wood" or hab == "wood_verge"):
			dr = minf(1.0, dr * 1.6 + 0.25)       # a wood in May is blue for most of its length
		elif sp == "daffodil" and hab == "town":
			dr = minf(1.0, dr * 1.5 + 0.3)        # councils plant them along most town verges
		elif sp == "snowdrop" and (hab == "town" or hab == "wood"):
			dr = minf(1.0, dr * 1.4 + 0.15)       # February clumps under trees and on town verges
		acc += share * float(it[1]) * dr
		if r < acc:
			var vs: Array = wild[sp]
			wild_n[sp] = int(wild_n.get(sp, 0)) + 1
			return vs[rng.randi() % vs.size()]
	return ""

## The wood floor beyond WOOD_END: bluebells, else wild garlic, else snowdrops, by their drifts; "" = bare floor.
func _wild_floor(rng: RandomNumberGenerator, d: float, e: float, sd: float) -> String:
	var r := rng.randf()
	var pick := ""
	if wild.has("bluebell") and r < 0.85 * minf(1.0, _drift("bluebell", d, e, sd) * 1.6 + 0.25):
		pick = "bluebell"
	elif wild.has("wildgarlic") and rng.randf() < 0.7 * _drift("wildgarlic", d, e, sd):
		pick = "wildgarlic"
	elif wild.has("snowdrop") and rng.randf() < 0.5 * _drift("snowdrop", d, e, sd):
		pick = "snowdrop"                         # (in February: the bluebells and garlic are not up yet)
	if pick == "":
		return ""
	wild_n[pick] = int(wild_n.get(pick, 0)) + 1
	var vs: Array = wild[pick]
	return vs[rng.randi() % vs.size()]

## 0 .. 1: where along the road (and a little across) a species grows: drifts some tens of metres long with bare
## stretches between, different for each species and each side.
static func _drift(sp: String, d: float, e: float, sd: float) -> float:
	var h := float(absi(hash(sp)) % 1000) / 1000.0
	var a := 0.016 + 0.028 * h
	var n := 0.5 + 0.25 * (sin(d * a + h * 17.0 + sd * 2.3 + e * 0.12) + sin(d * a * 2.6 + h * 5.3 - sd * 1.1 - e * 0.07))
	return clampf((n - 0.5) / 0.3, 0.0, 1.0)

func _pick(rng: RandomNumberGenerator, e: float, field: bool) -> String:
	var r := rng.randf()
	if field:
		if r < 0.55:
			return "turf_%d" % rng.randi_range(0, 3)
		if r < 0.84:
			return "short_%d" % rng.randi_range(0, 3)
		if r < 0.94:
			return "mid_%d" % rng.randi_range(0, 3)
		if r < 0.975:
			return "buttercup"
		return "seed_%d" % rng.randi_range(0, 1)
	if e < 0.35:
		return "turf_%d" % rng.randi_range(0, 3)
	if e < 0.9:
		return ("turf_%d" if r < 0.45 else "short_%d") % rng.randi_range(0, 3)
	if e < 1.6:
		if r < 0.06:
			return "buttercup"
		return ("short_%d" if r < 0.45 else "mid_%d") % rng.randi_range(0, 3)
	if e > VERGE_END and e < WALL_END:
		# where a drystone wall (2.6 m out) or a fence stands: low growth only, so the wall still shows
		if r < 0.05:
			return ["stitchwort", "buttercup", "dock"][rng.randi() % 3]
		return ("short_%d" if r < 0.7 else "mid_%d") % rng.randi_range(0, 3)
	if r < (0.14 if e < VERGE_END else 0.2):
		var weeds := ["dock", "nettle", "campion", "cow_parsley", "stitchwort", "seed_0", "seed_1", "thistle", "campion", "seed_0"]
		return weeds[rng.randi() % weeds.size()]
	return ("mid_%d" if r < (0.9 if e < VERGE_END else 0.6) else "long_%d") % rng.randi_range(0, 3)

## The floor between the trees of a wood (owner, 29 Nov 2026: "Same with floor between trees in forest"): shady
## grass, ferns / bracken, leaf litter, the odd bluebell; patchy (a canopy-like noise along / across the road leaves
## bare dark floor under dense cover).
func _pick_wood(rng: RandomNumberGenerator, e: float, d: float) -> String:
	var cov := 0.5 + 0.5 * sin(d * 0.21 + e * 0.9) * sin(d * 0.057 - e * 0.33 + 1.7)
	if rng.randf() < 0.1 + 0.4 * cov:
		return ""                          # dense canopy here: bare floor
	var r := rng.randf()
	if r < 0.30:
		return "fern_%d" % rng.randi_range(0, 2)
	if r < 0.50:
		return "litter_%d" % rng.randi_range(0, 1)
	if r < 0.55:
		return "bluebell"
	if r < 0.85:
		return "short_%d" % rng.randi_range(0, 3)
	return "mid_%d" % rng.randi_range(0, 3)


## A conifer plantation's floor (hd_forestry.gd): the open ride beside the road is rough grass and bracken; under the
## rows beyond PINE_RIDE the floor is mostly bare needles (the terrain's brown) with moss, ferns and litter.
const PINE_RIDE := 6.5	  # (hd_forestry.gd RIDE)
func _pick_pine(rng: RandomNumberGenerator, e: float, d: float) -> String:
	var r := rng.randf()
	if e < PINE_RIDE:
		if r < 0.22:
			return "fern_%d" % rng.randi_range(0, 2)
		if r < 0.3:
			return "litter_%d" % rng.randi_range(0, 1)
		return ("mid_%d" if r < 0.75 else "long_%d") % rng.randi_range(0, 3)
	if r < 0.62:
		return ""						  # bare needle floor
	if r < 0.76:
		return "moss_%d" % rng.randi_range(0, 1)
	if r < 0.88:
		return "litter_%d" % rng.randi_range(0, 1)
	return "fern_%d" % rng.randi_range(0, 2)


## Moorland carpet (ZONE_UPLAND): lush, knee-low sweeping drifts of purple heather, velvety olive moss,
## and wiry moor grass — matching the HD-2D pixel-art scale of the cyclist.
func _pick_moor(rng: RandomNumberGenerator, e: float, d: float) -> String:
	var drift := 0.5 + 0.5 * sin(d * 0.13 + e * 0.38) * sin(d * 0.041 - e * 0.23 + 1.1)
	var r := rng.randf()
	if e < 0.55:
		if r < 0.55:
			return "moss_%d" % rng.randi_range(0, 1)
		if r < 0.72:
			return "scrag_%d" % rng.randi_range(0, 1)
		if r < 0.88:
			return "heather_%d" % rng.randi_range(0, 2)
		return "turf_%d" % rng.randi_range(0, 3)
	if drift > 0.52:
		# Rich dark heather drift with rust-copper heather, dark moss, rushes, and granite scrags
		if r < 0.44:
			return "heather_%d" % rng.randi_range(0, 2)
		if r < 0.58:
			return "heather_rust_0"
		if r < 0.80:
			return "moss_%d" % rng.randi_range(0, 1)
		if r < 0.90:
			return "rush_0"
		return "scrag_%d" % rng.randi_range(0, 1)
	else:
		# Dark moss, spiky rushes & granite scrags between heather drifts
		if r < 0.42:
			return "moss_%d" % rng.randi_range(0, 1)
		if r < 0.58:
			return "rush_0"
		if r < 0.72:
			return "scrag_%d" % rng.randi_range(0, 1)
		if r < 0.86:
			return "heather_%d" % rng.randi_range(0, 2)
		return "heather_rust_0" if r < 0.94 else ("turf_%d" % rng.randi_range(0, 3))


## (V-017) 0 .. 1: the share of the moor carpet that stands e m beyond the tarmac at road distance d on side sd. Owner,
## 21 Dec 2026: "feather the edge of the heather ... a gradual fade away, not a clear line" (it stopped dead at FIELD_END
## all along the road, a straight line across the hillside). The fade's middle wanders 14-26 m out along the road (two
## slow waves, each side its own), it is 6-12 m wide, and clumps a few metres across stand past it while gaps open
## before it. 1 inside the fade's start (never nearer than 8 m), 0 by MOOR_END - 2 m.
static func moor_keep(d: float, sd: float, e: float) -> float:
	var mid := 20.0 + 6.0 * sin(d * 0.031 + sd * 2.3) * sin(d * 0.0087 + 1.3 + sd)
	var half := 4.5 + 1.5 * sin(d * 0.053 + sd * 0.7)
	var t := clampf((e - (mid - half)) / (2.0 * half), 0.0, 1.0)
	if t <= 0.0:
		return 1.0
	var keep := 1.0 - t * t * (3.0 - 2.0 * t)
	var clump := 0.5 + 0.5 * sin(d * 0.37 + e * 0.61 + sd) * sin(d * 0.19 - e * 0.83 + 2.0)
	return clampf(keep * (0.55 + 0.9 * clump), 0.0, 1.0)


## Deterministic rural field variant per ~180 m parcel on each side of the road:
## 0 = golden wheat, 1 = oilseed rape, 2 = sunflowers, 3 = ploughed soil + sprouts, 4 = grass with bales,
## 5 = a Christmas tree farm (hd_forestry.gd plants it; here it is a grass field).
## 6 = no farm field there (mark_farmland below; needs the world `w` whose road distance d is).
## British worlds (w.regions, V-011) follow the builder's fields instead of the hash: _field_regional.
static func field_variant(d: float, sd: float, w: WorldData = null) -> int:
	if w != null and w.nofarm_n > 0:
		var nf = w.nofarm.get(-1 if sd < 0.0 else 1)
		if nf != null and (nf as PackedByteArray)[clampi(roundi(d / NOFARM_STEP), 0, w.nofarm_n - 1)] == 1:
			return 6
	if w != null and w.regions != null:
		return _field_regional(d, sd, w)
	var parcel := int(floor(d / 180.0))
	if xmas_parcel(parcel, sd):
		return 5
	return int(abs(parcel * 73856093 ^ (19349663 if sd > 0.0 else 83492791))) % 5

## British regions (V-011, docs/british_regions.md S6): the roadside field as the builder planned it. Sheep and cattle
## fields (roadside "pasture_left" / "pasture_right", WorldRegions.pasture_at) are grass (4). A field with no stock (or a
## world without stock runs) is grass too above the region's arable_max or where it keeps almost no arable land
## (stock_arable < 0.15: the dales, the Lakes), else wheat (0), rape (1) or ploughed soil (3) by its arable_mix. Never
## sunflowers (2): Britain grows none along its lanes. Christmas trees (5) only on arable parcels below the tree limit,
## decided for the whole parcel at its middle, as hd_forestry.gd plants the whole parcel. The parcel (180 m, as before)
## gives the crop and the height and region that decide it; the stock runs give the field edges within it. Pure reads:
## journey sections call it from a worker thread.
const STOCK_ARABLE_MIN := 0.15
const ARABLE_MIX := {"wheat": 0.5, "rape": 0.15, "ploughed": 0.35}   # a region without "arable_mix"

static func _field_regional(d: float, sd: float, w: WorldData) -> int:
	var parcel := int(floor(d / 180.0))
	var mid := minf((float(parcel) + 0.5) * 180.0, w.length)
	var i := clampi(int(mid / w.spacing), 0, maxi(w.route_n - 1, 0))
	var rec: Dictionary = {}
	if w.route_n > 0:
		rec = w.regions.region_at(w.route[i * WorldData.ROUTE_STRIDE], w.route[i * WorldData.ROUTE_STRIDE + 2])
	var h := w.elevation_at(mid) if w.route_n > 1 else 0.0
	var mid_stock: int = w.regions.pasture_at(mid, sd)
	if xmas_parcel(parcel, sd) and mid_stock <= 0 and h < float(rec.get("tree_limit", 1.0e9)):
		return 5
	var stock: int = w.regions.pasture_at(d, sd)
	if stock > 0:
		return 4
	var hv := absi(parcel * 73856093 ^ (19349663 if sd > 0.0 else 83492791))
	if rec.is_empty():
		# (a parcel off the regions: the hash of before, its sunflowers ploughed)
		var v := hv % 5
		return 3 if v == 2 else v
	if h > float(rec.get("arable_max", 1.0e9)) or float(rec.get("stock_arable", 1.0)) < STOCK_ARABLE_MIN:
		return 4
	var mix = rec.get("arable_mix")
	if typeof(mix) != TYPE_DICTIONARY:
		mix = ARABLE_MIX
	var wh := maxf(float((mix as Dictionary).get("wheat", 0.0)), 0.0)
	var ra := maxf(float((mix as Dictionary).get("rape", 0.0)), 0.0)
	var pl := maxf(float((mix as Dictionary).get("ploughed", 0.0)), 0.0)
	var tot := wh + ra + pl
	if tot <= 0.0:
		return 4
	var u := float(hv % 10007) / 10007.0 * tot
	return 0 if u < wh else (1 if u < wh + ra else 3)

## Christmas tree farms (owner, 5 Dec 2026; hd_forestry.gd): in about XMAS_SHARE % of the 8-parcel (1.44 km) blocks of
## road on each side, one parcel or two neighbouring ones (callers check the zone: rural, no pavement).
const XMAS_SHARE := 22
static var NO_XMAS := OS.get_cmdline_user_args().has("--no-xmas-farm") or OS.get_cmdline_user_args().has("--no-forestry")
## Each route gets its own farms (main._load_world: set_world_seed(folder name)); without it every route had its farms at
## the same km.
static var XMAS_SEED := 0

static func set_world_seed(world_name: String) -> void:
	XMAS_SEED = absi(hash(world_name)) % 100003

## Map land that is no farm field (9 Dec 2026, Coast to Coast: wheat, ploughed soil and sunflowers grew on Whitehaven's
## gardens and parks and on Roker's cliff-top park, and the sunflowers ran on into the sea - the parcels above are a hash
## of road distance and knew nothing of the map). Per NOFARM_STEP of road on each side the builder's land cover is read
## across the field (NOFARM_E m beyond the road's edge, WorldData.farmable); where at least half of it is water, mown park
## / gardens or built-up ground, field_variant gives 6 = no field there: plain grass, no crops, bales, tractors or
## Christmas trees, and houses / livestock / trees are not kept out (in_crop_field). main._load_world calls this for every
## world, after set_world_seed, and journey.gd _build for each section it builds in the background. The marks are kept
## on the WorldData (`nofarm`, `nofarm_n`), so every section of a journey has its own (a shared table would have been
## swapped for the next section's while the rider was still in the old one). --no-farm-check = the old fields everywhere.
const NOFARM_STEP := 10.0
const NOFARM_E := [8.0, 16.0, 26.0, 40.0]
static var NO_FARM_CHECK := OS.get_cmdline_user_args().has("--no-farm-check")

static func mark_farmland(w: WorldData) -> void:
	if w == null:
		return
	w.nofarm = {}
	w.nofarm_n = 0
	if w.route_n < 3 or NO_FARM_CHECK:
		return
	var tab := {}                   # side (-1 / 1) -> PackedByteArray, 1 = no field, per NOFARM_STEP of road
	var t0 := Time.get_ticks_msec()
	var n := int(ceilf(w.length / NOFARM_STEP)) + 1
	var marked := {}
	var runs := []
	for sd: int in [-1, 1]:
		var arr := PackedByteArray()
		arr.resize(n)
		var cnt := 0
		var run0 := -1.0
		for k in n:
			var s := minf(float(k) * NOFARM_STEP, w.length)
			var pose := w.pose_at(s)
			var base: Vector3 = pose["pos"]
			var right: Vector3 = (pose["flat_forward"] as Vector3).cross(Vector3.UP).normalized() * float(sd)
			var hw: float = pose["half_width"]
			var bad := 0
			for e: float in NOFARM_E:
				var p := base + right * (hw + e)
				if not w.farmable(p.x, p.z):
					bad += 1
			var no := bad * 2 >= NOFARM_E.size()
			if no:
				arr[k] = 1
				cnt += 1
				if run0 < 0.0:
					run0 = s
			if (not no or k == n - 1) and run0 >= 0.0:
				if s - run0 >= 100.0 and runs.size() < 12:
					runs.append("km %.2f-%.2f %s" % [run0 / 1000.0, s / 1000.0, "L" if sd < 0 else "R"])
				run0 = -1.0
		tab[sd] = arr
		marked[sd] = cnt
	w.nofarm = tab
	w.nofarm_n = n
	print("HD fields%s: no farm field on %.1f km left / %.1f km right of %.1f km (map water, parks / gardens, built-up), %d ms; longest stretches %s"
		% [(" s%02d" % w.j_index) if not w.journey.is_empty() else "", marked[-1] * NOFARM_STEP / 1000.0,
		marked[1] * NOFARM_STEP / 1000.0, w.length / 1000.0, Time.get_ticks_msec() - t0, str(runs)])

static func xmas_parcel(parcel: int, sd: float) -> bool:
	if NO_XMAS:
		return false
	var block := floori(float(parcel) / 8.0)
	var h := absi(((block + XMAS_SEED) * 2654435761) ^ (1597334677 if sd > 0.0 else 381201580))
	if h % 100 >= XMAS_SHARE:
		return false
	var k := (h / 100) % 7
	var i := parcel - block * 8
	return i == k or ((h / 700) % 2 == 0 and i == k + 1)

## Plantation runs (hd_forestry.gd `plantations`, world meta "hd_plantations": side -> [s0, s1, ...]).
func _pine(d: float, sd: float) -> bool:
	var pl: Dictionary = world.get_meta("hd_plantations", {})
	var runs = pl.get(-1 if sd < 0.0 else 1)
	if runs == null:
		return false
	var k := 0
	while k < (runs as PackedFloat32Array).size():
		if d >= runs[k] and d <= runs[k + 1]:
			return true
		k += 2
	return false


const CROP_CELL := 32.0
const CROP_REACH := CROP_MAX_END + 6.0

static func _ensure_boundary_tile(w: WorldData, ij: Vector2i) -> Dictionary:
	if not w.has_meta("hd_bgrid"):
		w.set_meta("hd_bgrid", {})
		w.set_meta("hd_bgrid_tiles", {})
	var grid: Dictionary = w.get_meta("hd_bgrid")
	var loaded: Dictionary = w.get_meta("hd_bgrid_tiles")
	if loaded.has(ij):
		return grid
	loaded[ij] = true
	if not w.tile_exists(ij):
		return grid
	var path := w.tile_path(ij, ".inst")
	if not FileAccess.file_exists(path):
		return grid
	var bytes := FileAccess.get_file_as_bytes(path)
	var raw := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE)
	var o := 0
	var ntypes := raw.decode_u32(o)
	o += 4
	var ox := float(ij.x) * w.tile_size
	var oz := float(ij.y) * w.tile_size
	for _t in ntypes:
		var nlen := raw.decode_u8(o)
		o += 1
		var tname := raw.slice(o, o + nlen).get_string_from_utf8()
		o += nlen
		var count := raw.decode_u32(o)
		o += 4
		var st := raw.decode_u32(o)
		o += 4
		o += 16
		var blen := count * st * 4
		if tname in BOUNDARY_TYPES and count > 0:
			var data := raw.slice(o, o + blen).to_float32_array()
			for i in count:
				var b := i * st
				var wx := ox + data[b + 3]
				var wz := oz + data[b + 11]
				grid[Vector2i(floori(wx / BGRID_CELL), floori(wz / BGRID_CELL))] = true
		o += blen
	return grid

## Raymarch outward from the road edge (past the roadside verge/hedge at ~2-5 m) to the next
## field boundary wall, hedge, or fence, capped at CROP_MAX_END (fallback CROP_FALLBACK_END).
static func crop_boundary_dist(w: WorldData, base: Vector3, side_dir: Vector3, hw: float) -> float:
	var ts := w.tile_size
	var e := 7.5
	while e <= CROP_MAX_END:
		var px := base.x + side_dir.x * (hw + e)
		var pz := base.z + side_dir.z * (hw + e)
		var ij := Vector2i(floori(px / ts), floori(pz / ts))
		var grid := _ensure_boundary_tile(w, ij)
		if grid.has(Vector2i(floori(px / BGRID_CELL), floori(pz / BGRID_CELL))):
			return maxf(FIELD_END * 0.6, e - 1.0)
		if e > 10.0 and w.on_road(px, pz, 2.0):
			return maxf(FIELD_END * 0.6, e - 2.0)
		e += 2.0
	return CROP_FALLBACK_END

static func _crop_grid(w: WorldData) -> Dictionary:
	if not w.has_meta("hd_crop_grid"):
		var S := WorldData.ROUTE_STRIDE
		var g := {}
		for i in w.route_n:
			var b := i * S
			if w.route[b + 6] > 0.5:
				continue
			var reach := w.route[b + 4] + CROP_REACH
			var rx := w.route[b]
			var rz := w.route[b + 2]
			for cx in range(floori((rx - reach) / CROP_CELL), floori((rx + reach) / CROP_CELL) + 1):
				for cz in range(floori((rz - reach) / CROP_CELL), floori((rz + reach) / CROP_CELL) + 1):
					var key := Vector2i(cx, cz)
					if not g.has(key):
						g[key] = PackedInt32Array()
					var arr: PackedInt32Array = g[key]
					arr.append(i)
					g[key] = arr
		w.set_meta("hd_crop_grid", g)
	return w.get_meta("hd_crop_grid")

## Nearest route edge point for world position (x, z) within CROP_REACH m of the road.
static func nearest_road_edge(w: WorldData, x: float, z: float) -> Dictionary:
	if w == null or w.route_n < 3:
		return {"ok": false}
	var S := WorldData.ROUTE_STRIDE
	var grid := _crop_grid(w)
	var cell = grid.get(Vector2i(floori(x / CROP_CELL), floori(z / CROP_CELL)))
	if cell == null:
		return {"ok": false}
	var best := -1
	var bd := 1e18
	for i in (cell as PackedInt32Array):
		var b := i * S
		var dx := w.route[b] - x
		var dz := w.route[b + 2] - z
		var d2 := dx * dx + dz * dz
		if d2 < bd:
			bd = d2
			best = i
	if best < 0:
		return {"ok": false}
	var b0 := best * S
	var rx := float(w.route[b0])
	var rz := float(w.route[b0 + 2])
	var hw := float(w.route[b0 + 4])
	var s := float(w.route[b0 + 7])
	var i_prev := maxi(best - 1, 0)
	var i_next := mini(best + 1, w.route_n - 1)
	var fx := float(w.route[i_next * S] - w.route[i_prev * S])
	var fz := float(w.route[i_next * S + 2] - w.route[i_prev * S + 2])
	var flen := sqrt(fx * fx + fz * fz)
	if flen < 1e-4:
		return {"ok": false}
	fx /= flen
	fz /= flen
	# right = flat_forward.cross(UP) = (-fz, 0, fx)
	var rvx := -fz
	var rvz := fx
	var lat := (x - rx) * rvx + (z - rz) * rvz
	var sd := 1.0 if lat >= 0.0 else -1.0
	var off := absf(lat) - hw
	var ex := rx + rvx * sd * (hw + 0.5)
	var ez := rz + rvz * sd * (hw + 0.5)
	var d_vec := Vector3(x - ex, 0.0, z - ez)
	var d_len := d_vec.length()
	if d_len < 0.05:
		return {"ok": false}
	return {"ok": true, "s": s, "sd": sd, "off": off, "hw": hw, "edge": Vector3(ex, 0.0, ez), "dir": d_vec / d_len}

## True when world point (x, z) lies inside a wheat (0), rapeseed (1), sunflower (2),
## or (when include_ploughed is true) ploughed (3) farmland field alongside the route.
static func in_crop_field(w: WorldData, x: float, z: float, include_ploughed := false) -> bool:
	var nr := nearest_road_edge(w, x, z)
	if not bool(nr["ok"]):
		return false
	var s: float = nr["s"]
	var sd: float = nr["sd"]
	if w.zone_at(s, sd) != WorldData.ZONE_RURAL or w.pavement_at(s, sd):
		return false
	var crop := field_variant(s, sd, w)
	var is_arable := (crop == 0 or crop == 1 or crop == 2 or (include_ploughed and crop == 3) or crop == 5)
	if not is_arable:
		return false
	var off: float = nr["off"]
	if off < 1.5 or off > CROP_MAX_END:
		return false
	var edge_w: Vector3 = nr["edge"]
	var hw: float = nr["hw"]
	var dir_w: Vector3 = nr["dir"]
	var base_w := edge_w - dir_w * (hw + 0.5)
	var max_off := crop_boundary_dist(w, base_w, dir_w, hw)
	return off <= max_off + 1.5


func _pick_crop(rng: RandomNumberGenerator, crop: int) -> String:
	match crop:
		0:
			return "wheat_%d" % rng.randi_range(0, 1)
		1:
			return "rape_%d" % rng.randi_range(0, 2)
		2:
			return "sunflower_%d" % rng.randi_range(0, 2)
		3:
			return "crop_row_0" if rng.randf() < 0.38 else "plough_0"
	return "turf_%d" % rng.randi_range(0, 3)

## Tarmac of the side roads (arm grids without their verge columns), so their grass verges get cards too.
var _tarmac := {}      # arm poly dictionary id -> [rect, tarmac polygon]
func _on_arm_tarmac(arms: Array, p: Vector2) -> bool:
	for a in arms:
		if not (a["rect"] as Rect2).has_point(p):
			continue
		var key: int = hash(Vector2(float(a["s"]), (a["rect"] as Rect2).position.x))
		if not _tarmac.has(key):
			_tarmac[key] = _tarmac_poly(a)
		var tp: PackedVector2Array = _tarmac[key]
		if tp.size() >= 3 and Geometry2D.is_point_in_polygon(p, tp):
			return true
	return false

## The outline of an arm's tarmac: its grid's second and second-last columns (the outer columns are the verge skirt),
## grown 0.15 m outwards so cards do not stand on the very edge.
func _tarmac_poly(a: Dictionary) -> PackedVector2Array:
	var s: float = a["s"]
	var cols := world.junction_cols
	var st := world.junction_stride
	for arm in world.junction_arms:
		if absf(float(arm["s"]) - s) > 0.01:
			continue
		var rows := int(arm["rows"])
		var o := int(arm["offset"])
		if rows < 2 or cols < 4 or (o + rows * cols) * st > world.junction_verts.size():
			continue
		var poly := PackedVector2Array()
		for rr in rows:
			var bi := (o + rr * cols + 1) * st
			poly.append(Vector2(world.junction_verts[bi], world.junction_verts[bi + 2]))
		for rr in range(rows - 1, -1, -1):
			var bi := (o + rr * cols + cols - 2) * st
			poly.append(Vector2(world.junction_verts[bi], world.junction_verts[bi + 2]))
		var grown := Geometry2D.offset_polygon(poly, 0.15)
		if not grown.is_empty():
			var g0: PackedVector2Array = grown[0]
			return g0
		return poly
	var ap: PackedVector2Array = a["poly"]
	return ap

## One station: the cards from d to d + STEP on both sides.
const HdIndustry := preload("res://scripts/hd_industry.gd")

func _station(d: float) -> void:
	if world.on_bridge(d) or world.in_turnaround(d, 2.0) or world.in_flare(d):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = int(d * 10.0) * 7919 + 13
	var pose := world.pose_at(d)
	var flat: Vector3 = pose["flat_forward"]
	var right := flat.cross(Vector3.UP).normalized()
	var hw: float = pose["half_width"]
	var base: Vector3 = pose["pos"]
	var wmc := world.water_map()
	var arms := world.arms_between(d - 1.0, d + STEP + 1.0)
	# junction boxes whose circle this station's cards could reach (a crop field runs out to CROP_MAX_END)
	var bnear := JB.cover_near(world, Vector2(base.x, base.z), hw + CROP_MAX_END + 2.0)
	# spots road_props.gd keeps clear (5 Dec 2026: grit bins and memorial benches on the verge were lost in the long
	# grass): world meta "grass_clear", 4 m cells -> [[x, z, r], ...]
	var gclear: Dictionary = world.get_meta("grass_clear", {})
	var near: PackedFloat32Array = _job["near"]
	var far: PackedFloat32Array = _job["far"]
	_job["near"] = PackedFloat32Array()
	_job["far"] = PackedFloat32Array()
	for side in [-1.0, 1.0]:
		var sd: float = side
		var zone := world.zone_at(d, sd)
		var town := zone == WorldData.ZONE_TOWN
		var moor := zone == WorldData.ZONE_UPLAND
		var forest := zone == WorldData.ZONE_FOREST
		var pine := forest and _pine(d, sd)	   # a conifer plantation (hd_forestry.gd)
		var pav := world.pavement_at(d, sd)
		var crop := field_variant(d, sd, world) if (zone == WorldData.ZONE_RURAL and not pav) else 4
		var e_lo := 0.12
		var e_hi := FIELD_END
		var kerb := false
		if town:
			var tv := world.verge_at(d, sd)
			if not pav or tv < 0.4 or world.drop_kind_at(d, sd, 0.5) > 0:
				continue
			e_lo = 0.25
			e_hi = tv - 0.05
			kerb = true
		elif pav:
			e_lo = 3.0                       # a footway outside a village and its bank
		if forest:
			e_hi = minf(e_hi, WOOD_END)      # the wood's floor near the road (_pick_wood)
			if wild.has("bluebell") and not pine:
				e_hi = BLUEBELL_END          # (beyond WOOD_END: bluebells / wild garlic only, _wild_floor)
		elif zone == WorldData.ZONE_RURAL and not pav and crop < 4:
			e_hi = crop_boundary_dist(world, base, right * sd, hw)
		elif moor:
			e_hi = MOOR_END                  # (V-017) thinned out to nothing by moor_keep
		e_hi = minf(e_hi, HdIndustry.grass_end(world, d, sd))   # an industrial yard's fence (hd_industry.gd)
		if e_hi <= e_lo:
			continue
		# heights at the anchors (ground, or the road ribbon's verge where that is higher)
		var hs := PackedFloat32Array()
		for ea in ANCHORS:
			var e: float = ea
			var p: Vector3 = base + right * sd * (hw + e)
			var h := Road._gh(world, p.x, p.z) - 0.01
			# (the ribbon's verge as road.gd draws it, a grass bank on a steep country hillside included;
			# VERGE_NONE beyond the ribbon: the ground alone)
			var rib := Road.verge_y(world, d, sd, e)
			h = maxf(h, base.y + rib - 0.005)
			hs.append(h)
		# rows across
		var e2 := e_lo
		while e2 < e_hi:
			var field := e2 >= FOOT_END
			var is_crop := field and crop < 4
			var is_sunf := is_crop and crop == 2
			var is_rape := is_crop and crop == 1
			var row_step := 0.17 if e2 < VERGE_END else (0.32 if not field else (0.36 if moor else (1.30 if is_sunf else (0.52 if is_rape else (0.36 if is_crop else 0.5)))))
			if is_crop and e2 > FIELD_END:
				row_step *= lerpf(1.0, 2.2, smoothstep(FIELD_END, CROP_MAX_END, e2))
			var per_m := 4.0 if e2 < VERGE_END else (2.6 if not field else 1.5)
			if kerb:
				row_step = 0.16
				per_m = 4.0
			if field:
				per_m *= 2.1 if moor else (0.50 if is_sunf else (1.35 if is_rape else (2.0 if is_crop else (1.6 if forest else lerpf(1.0, 0.35, smoothstep(9.0, FIELD_END, e2))))))
				if is_crop and e2 > FIELD_END:
					per_m *= lerpf(1.0, 0.55, smoothstep(FIELD_END, CROP_MAX_END, e2))
			elif moor:
				per_m *= 1.35
			if forest and e2 > WOOD_END:
				row_step = 0.7
				per_m = 1.3
			var n := int(per_m * STEP + rng.randf())
			for q in n:
				var e := clampf(e2 + rng.randf_range(-0.4, 0.4) * row_step, e_lo, e_hi)
				var along := (float(q) + rng.randf()) / maxf(per_m, 0.01)
				var mk := 1.0
				if moor and not kerb and e > FOOT_END:
					mk = moor_keep(d + along, sd, e)
					if rng.randf() >= mk:
						continue
				var nm := ""
				if kerb:
					nm = ("lawn_daisy_%d" % rng.randi_range(0, 1)) if rng.randf() < 0.12 else ("lawn_%d" % rng.randi_range(0, 3))   # mown
				elif pine and e > VERGE_END:
					nm = _pick_pine(rng, e, d)
					if nm == "":
						continue
				elif forest and e > WOOD_END:
					nm = _wild_floor(rng, d, e, sd)
					if nm == "":
						continue
				elif forest and e > VERGE_END:
					nm = _pick_wood(rng, e, d)
					if nm == "":
						continue
				elif moor:
					nm = _pick_moor(rng, e, d)
				elif is_crop:
					nm = _pick_crop(rng, crop)
				else:
					nm = _pick(rng, e, field)
				if not wild.is_empty():
					var wn := _wild(rng, _habitat(kerb, forest, moor, is_crop, crop, field, e, pine), d, e, sd)
					if wn != "":
						nm = wn
					elif SWAP_DRAWN.has(nm) and wild.has(SWAP_DRAWN[nm]):
						var vs: Array = wild[SWAP_DRAWN[nm]]
						nm = vs[rng.randi() % vs.size()]
				# (V-014) no crop in a river's or stream's bank strip (its clearance past the drawn edge, where the banks'
				# bushes and fences go), nor so near it that the card, turned to the camera, hides the water behind it:
				# CROP_SHADE x its height (seen from 30 degrees up, the drone's view) and half its width further out (tall
				# rapeseed hid half a stream at Sogocycle km 5.76). Field grass and its flowers there: a field margin
				if is_crop:
					var cc: Array = cells.get(nm, [])
					var reach := 0.0
					if not cc.is_empty():
						var cpm: float = float(cc[4]) if cc.size() > 4 else PPM
						reach = (float(cc[3]) * CROP_SHADE + float(cc[2]) * 0.5 * (1.45 if e > FIELD_END else 1.0)) * 1.15 / cpm
					if wmc.ribbon_near(base.x + right.x * sd * (hw + e) + flat.x * along,
							base.z + right.z * sd * (hw + e) + flat.z * along, reach, true) >= 0:
						nm = _pick(rng, e, true)
				var cell: Array = cells.get(nm, [])
				if cell.is_empty():
					continue
				# a crop card (not a margin flower): hd_grass.gdshader grows, ripens and harvests it through the year
				var crop_card: bool = is_crop and (nm.begins_with("wheat_") or nm.begins_with("rape_") or nm.begins_with("sunflower_")
					or nm == "crop_row_0" or nm == "plough_0")
				var wild_cell := cell.size() > 4
				var cppm: float = float(cell[4]) if wild_cell else PPM
				var cw := float(cell[2]) / cppm
				var ch := float(cell[3]) / cppm
				if wild_cell:
					var wsz := rng.randf_range(0.85, 1.15) * (1.5 if (forest and e > WOOD_END) else 1.0)
					cw *= wsz
					ch *= wsz
				if is_crop and e > FIELD_END:
					cw *= lerpf(1.0, 1.45, smoothstep(FIELD_END, CROP_MAX_END, e))
				# a card turns to face the camera: seen from behind it reaches cw / 2 across, so near the
				# tarmac its middle stays at least that far off the edge (else it hangs over the road)
				if kerb:
					# a narrow town verge: the card is narrowed to fit between the kerb and the footway
					e = clampf(e, e_lo, e_hi)
					cw = minf(cw, maxf(0.2, 2.0 * minf(e - 0.12, e_hi + 0.05 - e)))
				elif e < 1.5:
					# (3 Dec 2026, "make the transition from road to grass less perfect": the cards stopped on one
					# neat line. Now some lean out over the tarmac's edge, more on some stretches than others, and
					# here and there the first row is missing so the worn earth lip shows.)
					# By the road's edge kind there (road.gd _edge_styles): neat = the old tidy line; rough = as above;
					# mud / gravel = nothing grows in the band (a ragged inner line).
					var eb: Vector2 = Road.edge_band(world, d + along, sd)
					if eb.x < 0.5:
						e = maxf(e, cw * 0.5 - 0.05)
					else:
						if eb.x > 1.5 and e < eb.y * rng.randf_range(0.75, 1.05):
							continue
						var wander := 0.5 + 0.5 * sin((d + along) * 0.9 + sd * 1.7) * sin((d + along) * 0.23 + 2.1)
						if e < 0.35 and wander < 0.2 and rng.randf() < 0.75:
							continue
						e = maxf(maxf(e, cw * 0.5 - 0.05 - (0.03 + 0.24 * wander) * rng.randf()), 0.05)
				var p: Vector3 = base + right * sd * (hw + e) + flat * along
				if e < 6.0:
					if world.on_road(p.x, p.z, 0.04 if e < 0.5 else 0.1):
						continue
				elif world.on_road(p.x, p.z, 0.2):
					continue
				# in a junction box: up to the kerbs, not on its tarmac or a town corner's pavement; nothing in a town box
				var bk := -1
				if not bnear.is_empty():
					bk = JB.cover_box(world, bnear, p.x, p.z)
					if bk >= 0 and (kerb or not JB.cover_ok(world, bk, p.x, p.z)):
						continue
				if not arms.is_empty() and _on_arm_tarmac(arms, Vector2(p.x, p.z)):
					continue
				if world.on_island(p.x, p.z) or world.on_turnaround(p.x, p.z, 0.4):
					continue
				if not gclear.is_empty() and gclear.has(Vector2i(floori(p.x / 4.0), floori(p.z / 4.0))):
					var hit := false
					for c in gclear[Vector2i(floori(p.x / 4.0), floori(p.z / 4.0))]:
						if Vector2(p.x - float(c[0]), p.z - float(c[1])).length() < float(c[2]):
							hit = true
							break
					if hit:
						continue
				# nothing grows on the water (9 Dec 2026, Coast to Coast: a sunflower field ran out into the sea at Roker),
				# nor (V-014) so near a ribbon's edge that the card, turned to the camera, hangs over it
				if world.in_water(p.x, p.z) or wmc.ribbon_near(p.x, p.z, cw * 0.5) >= 0:
					continue
				# Each card stands on the real ground under it (the tile heights at its own point), or on the
				# ribbon's verge where the ribbon is there and higher (verge, falling fold, bank). It used to be
				# interpolated between the anchors, and beyond 2.3 m the ribbon counted as -0.32 m everywhere, so on a
				# hillside falling away the field grass floated out at road level (owner: "a floating layer of grass").
				var y := base.y + WorldData.KERB_H + 0.005
				if not kerb:
					y = Road._gh(world, p.x, p.z) - 0.01
					if bk >= 0 and JB.cover_inside(world, bk, p.x, p.z):
						# inside a box the ribbon (and its verge) is not drawn: the ground, or the box's verge band
						# where that stands above it (a bank down from the kerb); NAN = nothing under it but a drop
						y = JB.cover_y(world, bk, p.x, p.z, y)
						if is_nan(y):
							continue
					else:
						var rib_c := Road.verge_y(world, d + along, sd, e)
						if rib_c > Road.VERGE_NONE * 0.5:
							y = maxf(y, world.elevation_at(d + along) + rib_c - 0.005)
				if not kerb and e > 2.6 and _slope(hs, e) > 0.9:
					continue                     # crag / bare rock ground (ground_cover ROCK_NY: steeper than ~45 deg)
				if absf(y - base.y) > 8.0:
					continue
				var sy := 1.0
				if kerb:
					sy = rng.randf_range(0.85, 1.15)           # mown town verge (lawn cells are 15 cm)
				elif moor:
					sy = rng.randf_range(0.72, 1.05) * lerpf(0.7, 1.0, mk)   # (V-017) lower towards the carpet's edge
				elif forest and e > VERGE_END:
					sy = rng.randf_range(0.8, 1.1)
				elif is_sunf:
					sy = rng.randf_range(0.96, 1.18)
				elif is_crop:
					sy = rng.randf_range(0.88, 1.08)
				elif field:
					sy = rng.randf_range(0.7, 1.0) * lerpf(1.0, 0.6, smoothstep(10.0, FIELD_END, e))
				elif e > 1.2 and e < WALL_END and not flowers.has(nm):
					sy = rng.randf_range(0.65, 0.85)          # lower in front of / at a wall, so its face shows
				if wild_cell:
					sy = 1.0
				var kind := 0.0
				var f0 := 0.0
				var f1 := 0.0
				# (crops come first: grass.json also lists them as flowers in bloom all year, [0, 4])
				if crop_card:
					kind = 0.35
					f0 = float(crop)                          # (stored / 4: the crop 0..3)
					f1 = 4.0 if nm == "crop_row_0" else 0.0   # the spring crop's sprout rows (its clods: 0)
				elif flowers.has(nm):
					kind = 1.0
					f0 = float(flowers[nm][0])
					f1 = float(flowers[nm][1])
					var fm: Array = flowers[nm]
					if fm.size() > 2:
						kind = [1.0, 0.9, 0.8, 0.97][clampi(int(fm[2]), 0, 3)]
				elif moor and not nm.begins_with("moss_") and nm != "rush_0":
					kind = 0.5
				elif forest:
					kind = 0.12                  # shaded wood floor: darker; bracken goes rusty in autumn
				var tint := rng.randf_range(0.78, 0.94)
				var mirror := -1.0 if rng.randf() < 0.5 else 1.0
				var rec := PackedFloat32Array([cw, 0.0, 0.0, p.x, 0.0, ch * sy, 0.0, y, 0.0, 0.0, cw, p.z,
					tint, f0 / 4.0, f1 / 4.0, kind, float(cell[0]), float(cell[1]), float(cell[2]) * mirror, float(cell[3])])
				near.append_array(rec)
				# the far version: half of the cards, half as wide again (fewer, bigger)
				if rng.randf() < 0.5:
					var fk := 1.3 if wild_cell else 1.5
					rec[0] = cw * fk
					rec[5] = ch * sy * 1.3
					rec[10] = cw * fk
					far.append_array(rec)
			e2 += row_step
	_job["near"] = near
	_job["far"] = far

static func _slope(hs: PackedFloat32Array, e: float) -> float:
	var k := 0
	while k < ANCHORS.size() - 2 and e > float(ANCHORS[k + 1]):
		k += 1
	return absf(hs[k + 1] - hs[k]) / maxf(float(ANCHORS[k + 1]) - float(ANCHORS[k]), 0.1)


# ------------------------------------------------------------------ front-garden lawns
## Owner, 29 Nov 2026: "short 3d grass at street and garden roadside". The builder already lays garden lawn patches
## (instance type lawn_grass in the tiles' .inst files: 0.45-0.8 m patches on a 1.1 m grid, kept off paths, drives,
## buildings and garden walls; scatter.gd does not draw them in the fork). Every patch within LAWN_BACK m of a built-up
## road (beyond its half width) gets LAWN_PER short mown-lawn cards (lawn_*, a few with daisies). Tiles within LAWN_TILE_R
## of the rider are read on a worker thread; the cards are grouped in LAWN_CELL m squares, each drawn to LAWN_NEAR m.
const LAWN_BACK := 17.0       # m beyond the road's half width (verge + footway + ~12 m of front garden)
const LAWN_CELL := 32.0
const LAWN_PER := 10          # cards per builder lawn patch
const LAWN_NEAR := 60.0
const LAWN_TILE_R := 420.0
const TGRID := 16.0
var _tgrid := {}              # Vector2i(16 m cell) -> PackedInt32Array of built-up route samples within reach
var _lawn_tiles := {}         # Vector2i tile -> {"task", "out"} while reading, then {"nodes": [...]}
var _lawn_logged := false

func _build_town_grid() -> void:
	_tgrid.clear()
	var S := WorldData.ROUTE_STRIDE
	var tmp := {}
	for i in world.route_n:
		var sv: float = world.route[i * S + 7]
		if world.zone_at(sv, -1.0) != WorldData.ZONE_TOWN and world.zone_at(sv, 1.0) != WorldData.ZONE_TOWN:
			continue
		var x: float = world.route[i * S]
		var z: float = world.route[i * S + 2]
		var reach: float = world.route[i * S + 4] + LAWN_BACK
		for cx in range(floori((x - reach) / TGRID), floori((x + reach) / TGRID) + 1):
			for cz in range(floori((z - reach) / TGRID), floori((z + reach) / TGRID) + 1):
				var k := Vector2i(cx, cz)
				var arr: PackedInt32Array = tmp.get(k, PackedInt32Array())
				arr.append(i)
				tmp[k] = arr
	_tgrid = tmp

func _lawns_update(s: float) -> void:
	if _tgrid.is_empty() or not cells.has("lawn_0"):
		return
	var pos: Vector3 = world.pose_at(world.first_pass(s).x)["pos"]
	var ts := world.tile_size
	var r := int(ceilf(LAWN_TILE_R / ts))
	var here := Vector2i(floori(pos.x / ts), floori(pos.z / ts))
	var p2 := Vector2(pos.x, pos.z)
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var ij := here + Vector2i(dx, dz)
			if _lawn_tiles.has(ij) or not world.tile_exists(ij) or not world.owns_tile(ij):
				continue
			var c := Vector2((ij.x + 0.5) * ts, (ij.y + 0.5) * ts)
			if c.distance_to(p2) > LAWN_TILE_R + ts * 0.71:
				continue
			var out := {}
			var org := Vector3(ij.x * ts, 0.0, ij.y * ts)
			_lawn_tiles[ij] = {"task": WorkerThreadPool.add_task(_read_lawns.bind(world.tile_path(ij, ".inst"), org, out)), "out": out}
	for ij in _lawn_tiles.keys():
		var lt: Dictionary = _lawn_tiles[ij]
		var c := Vector2((ij.x + 0.5) * ts, (ij.y + 0.5) * ts)
		if lt.has("task"):
			if not WorkerThreadPool.is_task_completed(int(lt["task"])):
				continue
			WorkerThreadPool.wait_for_task_completion(int(lt["task"]))
			var nodes: Array = []
			var res: Dictionary = lt["out"]
			var bufs: Dictionary = res.get("cells", {})
			var n := 0
			for k in bufs:
				var buf: PackedFloat32Array = bufs[k]
				var mmi := MultiMeshInstance3D.new()
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.use_colors = true
				mm.use_custom_data = true
				mm.mesh = mesh
				mm.instance_count = buf.size() / 20
				mm.buffer = buf
				mmi.multimesh = mm
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mmi.visibility_range_end = LAWN_NEAR
				mmi.visibility_range_end_margin = 6.0
				mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				add_child(mmi)
				nodes.append(mmi)
				n += mm.instance_count
			_lawn_tiles[ij] = {"nodes": nodes}
			if not _lawn_logged and n > 0:
				_lawn_logged = true
				print("HD grass: garden lawns, tile %s: %d cards in %d squares (of %d builder lawn patches in the tile)" % [str(ij), n, nodes.size(), int(res.get("seen", 0))])
		elif c.distance_to(p2) > LAWN_TILE_R + ts * 1.2:
			for nd in lt["nodes"]:
				(nd as Node).queue_free()
			_lawn_tiles.erase(ij)

## Worker thread: the lawn_grass patches of one tile near a built-up road -> card buffers per LAWN_CELL square.
## (Reads only: the tile file, world.route, world.water_map(), _tgrid, cells, flowers.)
func _read_lawns(path: String, org: Vector3, out: Dictionary) -> void:
	if not FileAccess.file_exists(path):
		return
	var bytes := FileAccess.get_file_as_bytes(path)
	var raw := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE)
	var o := 0
	var ntypes := raw.decode_u32(o)
	o += 4
	var data := PackedFloat32Array()
	var stride := 16
	for t in ntypes:
		var nlen := raw.decode_u8(o)
		o += 1
		var tname := raw.slice(o, o + nlen).get_string_from_utf8()
		o += nlen
		var count := raw.decode_u32(o)
		o += 4
		var st := raw.decode_u32(o)
		o += 4
		o += 16
		if tname == "lawn_grass":
			data = raw.slice(o, o + count * st * 4).to_float32_array()
			stride = st
			break
		o += count * st * 4
	var S := WorldData.ROUTE_STRIDE
	var route := world.route
	var lc: Array = []
	for k in 4:
		lc.append(cells.get("lawn_%d" % k, []))
	var dz0: Array = cells.get("lawn_daisy_0", [])
	var dz1: Array = cells.get("lawn_daisy_1", [])
	var f: Array = flowers.get("lawn_daisy_0", [0.15, 2.45])
	var rng := RandomNumberGenerator.new()
	var bufs := {}
	var n := data.size() / stride
	out["seen"] = n
	var wmap := world.water_map()
	for i in n:
		var b := i * stride
		var x := org.x + data[b + 3]
		var y := data[b + 7]
		var z := org.z + data[b + 11]
		var cand = _tgrid.get(Vector2i(floori(x / TGRID), floori(z / TGRID)))
		if cand == null:
			continue
		var ok := false
		for si in (cand as PackedInt32Array):
			var rb: int = si * S
			var ddx := route[rb] - x
			var ddz := route[rb + 2] - z
			var lim := route[rb + 4] + LAWN_BACK
			if ddx * ddx + ddz * ddz < lim * lim:
				ok = true
				break
		if not ok:
			continue
		if wmap.in_water(x, z, y):
			continue        # (V-013) none in the water the game draws: worlds built before it kept lawns out of canals
		var xa := Vector2(data[b], data[b + 8])
		var size := xa.length()        # the patch's X axis = its size
		rng.seed = hash(Vector2i(roundi(x * 4.0), roundi(z * 4.0)))
		var key := Vector2i(floori(x / LAWN_CELL), floori(z / LAWN_CELL))
		var buf: PackedFloat32Array = bufs.get(key, PackedFloat32Array())
		bufs.erase(key)
		# the patches stand on a 1.1 m grid: LAWN_PER cards spread over the cell round each one, so the lawn closes up
		var ux := xa.normalized()
		var uz := Vector2(-ux.y, ux.x)
		var half := clampf(size * 0.75, 0.3, 0.55)
		for q in LAWN_PER:
			var o2 := ux * rng.randf_range(-half, half) + uz * rng.randf_range(-half, half)
			var px := x + o2.x
			var pz := z + o2.y
			var daisy := rng.randf() < 0.14
			var cell: Array = lc[rng.randi() % 4]
			if daisy:
				cell = dz0 if rng.randf() < 0.5 else dz1
			if cell.is_empty():
				continue
			var cw := float(cell[2]) / PPM
			var ch := float(cell[3]) / PPM * rng.randf_range(0.8, 1.15)
			var f0 := float(f[0]) / 4.0 if daisy else 0.0
			var f1 := float(f[1]) / 4.0 if daisy else 0.0
			var mir := -1.0 if rng.randf() < 0.5 else 1.0
			buf.append_array(PackedFloat32Array([cw, 0.0, 0.0, px, 0.0, ch, 0.0, y + 0.01, 0.0, 0.0, cw, pz,
				rng.randf_range(0.82, 0.96), f0, f1, 1.0 if daisy else 0.0,
				float(cell[0]), float(cell[1]), float(cell[2]) * mir, float(cell[3])]))
		bufs[key] = buf
	out["cells"] = bufs
