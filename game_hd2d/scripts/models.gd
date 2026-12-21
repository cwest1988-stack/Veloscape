class_name CustomModels
extends RefCounted
## Drop-in 3D models. Put .glb / .gltf / .fbx files (Sketchfab, Poly Haven, Blender exports...) into
##   assets/models/tree_broad/      broadleaf trees  (scaled to height 1, the world sizes them)
##   assets/models/tree_conifer/    conifers
##   assets/models/bush/            bushes / shrubs
##   assets/models/rock/            rocks and boulders
##   assets/models/ground_cover/    ferns, nettles, flowers shown beside the road
##   assets/models/wall/ hedge/     wall / hedge sections (use tools/prepare_wall_model.py on scans)
## Each file (or sub-folder containing one) becomes a variant. Heavy scans are simplified
## automatically to a near and a far level of detail, and cached in user://model_cache.
## A model whose material has no texture gets <same name>.png from beside it (FBX exports often
## leave the texture out); a PNG with alpha is cut out. tools/import_tree_pack.py installs the
## low-poly tree pack this way. Trees and bushes with cut-out cards get rounded "foliage" normals.

const SLOTS := {
	# Thousands of trees are drawn at once, so keep these modest.
	"tree_broad": {"fit": "height", "near": 6000, "far": 500, "foliage": true},
	"tree_conifer": {"fit": "height", "near": 5000, "far": 400, "foliage": true},
	"bush": {"fit": "height", "near": 5000, "far": 600, "foliage": true},
	"rock": {"fit": "rock", "near": 3000, "far": 300},
	"ground_cover": {"fit": "height", "near": 2500, "far": 300},
	# Roadside grass clump (Meshy, 14 Nov 2026): ground_cover.gd scatters it along the verge, short at
	# the tarmac and taller further out. Drawn ~1000-2000 times, so kept light.
	"hedge": {"fit": "box", "near": 2500, "far": 300},
	# Street furniture: stood on the foot of the post (height 1); furniture.gd scales and turns them.
	"street_light": {"fit": "prop", "near": 3000, "far": 400},
	# Just the pole (owner, 14 Nov 2026: "singular pole"): crop_abs_x keeps the triangles within
	# that distance of the centre line (model units), so the crossarm, braces and insulators go.
	"telegraph_pole": {"fit": "prop", "near": 3000, "far": 400, "crop_abs_x": 0.028},
	# Fence sections stretched over the builder's fence pieces (they replace rails and posts).
	"fence": {"fit": "box", "near": 1500, "far": 200},
	# Post-and-wire field fence, stretched over the builder's "wire" boundary pieces.
	# Roadside props placed by road_props.gd. prop = height 1 on the foot; unit = true proportions,
	# longest horizontal side 1, base on y = 0. crop_x_max keeps only triangles whose centre has
	# x below it (the Meshy road-sign model holds a give-way triangle at -x and a made-up roundel).
	"cone": {"fit": "prop", "near": 2500, "far": 300},
	"bus_stop": {"fit": "prop", "near": 3000, "far": 400},
	"drain": {"fit": "unit", "near": 2000, "far": 300},
	# (crop_x_max 0 kept only the give-way half of the old two-sign Meshy model; the pixel sign of 5 Dec 2026 is one sign)
	"give_way": {"fit": "prop", "near": 2500, "far": 300},
	# Street furniture (Meshy, 14 Nov 2026): pillar post boxes (road_props.gd at town corners, and
	# the builder's village post boxes through furniture.gd), litter bins by bus stops, and the
	# Belisha beacons and traffic signals of street_xings.gd. Fronts face +Z.
	"post_box": {"fit": "prop", "near": 3000, "far": 300},
	"litter_bin": {"fit": "prop", "near": 2000, "far": 250},
	"belisha": {"fit": "prop", "near": 2500, "far": 300},
	"traffic_light": {"fit": "prop", "near": 6000, "far": 500},
	# Pixel-art street furniture (owner, 5 Dec 2026; PixelLab picture -> Meshy -> px_bake.py, see _apply_px):
	# already real size in metres, standing on y = 0, centred, front +Z. road_props.gd places them.
	"phone_box": {"fit": "real", "near": 6000, "far": 500},
	"bench": {"fit": "real", "near": 4000, "far": 400},
	"grit_bin": {"fit": "real", "near": 3000, "far": 300},
	"street_cabinet": {"fit": "real", "near": 3000, "far": 300},
	"skip": {"fit": "real", "near": 4000, "far": 400},
	"speed_camera": {"fit": "real", "near": 3000, "far": 300},
	# black-wrapped round silage bales: furniture.gd's farmland groups, some fields silage instead of hay
	"silage_bale": {"fit": "real", "near": 2700, "far": 300},
	# batch 3 (5 Dec 2026): road_props.gd places these (bollards at town corners, lamp-box post boxes at rural side roads,
	# milestones, picnic tables in pub forecourts (scatter.gd), roadworks barriers + temporary signals with the cones,
	# chevron boards on sharp rural bends: px_chevron points right, px_chevronl left)
	"bollard": {"fit": "real", "near": 3200, "far": 300},
	"lamp_box": {"fit": "real", "near": 2500, "far": 300},
	"milestone": {"fit": "real", "near": 3300, "far": 300},
	"picnic_table": {"fit": "real", "near": 4500, "far": 300},
	"road_barrier": {"fit": "real", "near": 4500, "far": 300},
	"temp_signal": {"fit": "real", "near": 4000, "far": 300},
	"chevron": {"fit": "real", "near": 3000, "far": 300},
	# the builder's stiles (plan.py: a footpath leaving the road; scatter.py "stile" instances in the gate frame: x 0..1
	# across the gap, y 0..1 = 1.05 m, z in metres): fit "frame" maps the pixel stile into that frame
	"stile": {"fit": "frame", "near": 4500, "far": 300},
	# batch 4 (5 Dec 2026): dog-waste bins and flower planters on town pavements, log piles on woodland verges
	# (road_props.gd), wheelie bins by the drives (hd_cars.gd: px_wheeliebin black, _green, _blue, _brown)
	"dog_bin": {"fit": "real", "near": 3200, "far": 300},
	"planter": {"fit": "real", "near": 4500, "far": 300},
	"log_pile": {"fit": "real", "near": 4200, "far": 300},
	"wheelie_bin": {"fit": "real", "near": 3000, "far": 300},
	# batch 5 (5 Dec 2026): the pixel five-bar gate replaces MeshLib's block gate in hedge and fence gateways and at
	# cattle grids (the builder's field_gate frame: x 0..1 from the hinge, y 0..1 = 1.12 m; hd_walls.gd keeps its own
	# squat gate at drystone-wall gateways); an egg / honesty stall beside farm-track mouths and pheasants on rural
	# verges (road_props.gd)
	"field_gate": {"fit": "frame", "near": 4000, "far": 300},
	"egg_stall": {"fit": "real", "near": 5000, "far": 400},
	"pheasant": {"fit": "real", "near": 3500, "far": 250},
	# batch 6 (5 Dec 2026): a hanging pub sign at a front corner of each pub (scatter.gd _hd_pub_tables), the "road works"
	# warning triangle on its A-frame ahead of cone lines and a stone war memorial at the edge of each village
	# (road_props.gd); horses are a breed in the cow slot (px_horse: some fields have horses)
	"pub_sign": {"fit": "real", "near": 3500, "far": 300},
	"rw_sign": {"fit": "real", "near": 2500, "far": 250},
	"war_memorial": {"fit": "real", "near": 4500, "far": 400},
	# Livestock (tools/blender/livestock.py + tools/make_livestock_textures.py): real size in metres,
	# standing on y = 0, head towards -Z; built whole in the holo reveal. Since 5 Dec 2026 the Friesian,
	# Hereford, mule and Suffolk are pixel-art models (px_*, same pipeline as above, baked head to -Z).
	"cow": {"fit": "real", "near": 6500, "far": 900},
	"sheep": {"fit": "real", "near": 4500, "far": 700},
	# Village stone parish church (tools/blender/village_church.py): real size in metres.
	"village_church": {"fit": "none", "near": 10000, "far": 2000, "tex": 1024},
	# Farmland tractors (4 colour variants) and round hay bales (tools/blender/farm_props.py).
	"tractor": {"fit": "none", "near": 4000, "far": 400, "tex": 512},
	"hay_bale": {"fit": "none", "near": 3300, "far": 300, "tex": 256},   # (5 Dec 2026: the pixel round straw bale, px_strawbale)
	# Moorland lush pixel heather & moss cushions (tools/blender/moor_flora.py).
	"moor_heather": {"fit": "none", "near": 1000, "far": 150, "tex": 256},
	"moor_moss": {"fit": "none", "near": 1000, "far": 150, "tex": 256},
	# Moorland drystone bothy / shepherd's barn (tools/blender/moor_bothy.py).
	"moor_bothy": {"fit": "none", "near": 2000, "far": 400, "tex": 512},
	# Rural farmstead: red barn, 3 grain silos, stone farmhouse, hay bales (tools/blender/farmstead.py).
	"farmstead": {"fit": "none", "near": 4000, "far": 800, "tex": 512},
	# The inflatable arch over a climb's start (tools/make_climb_arch.py; segment_signs.gd scales it to the
	# road and writes the climb's details on it from arch.json). One at a time, so kept whole.
	"climb_arch": {"fit": "unit", "near": 9000, "far": 1500},
}
const POST_BOX_H := 1.65   # m: a pillar box with its base
## House models (tools/import_house_models.py): already real size and simplified, placed whole by
## the builder on its house plots (builder houses.py), with their own distant version in lod/far.glb.
## Each assets/models/house_<kind>/ folder is a slot; every model in it is its own instance type,
## "house_<kind>:<folder>" (the builder writes the same names), and plain "house_<kind>" is its
## first model (worlds built before a kind had several).
## house_church / house_pub (2 Dec 2026): the parish church with its walled churchyard and the village pub
## (tools/blender/village_church.py --house, village_pub.py), on the builder's landmark plots among the houses.
const HOUSE_SLOTS := ["house_terrace", "house_cottage", "house_semi", "house_detached", "house_bungalow",
	"house_flats", "house_garage", "house_shop", "house_church", "house_pub"]
## House-kit models (tools/blender/house_kit.py, folders "kit_*"): drawn with the house-kit shader,
## which picks wall / roof finishes per house from the builder's instance colour.
const KIT_SHADER := preload("res://shaders/house_kit.gdshader")
static var _kit_mat: ShaderMaterial = null
const HOUSE_CFG := {"fit": "none", "near": 400000, "far": 4000, "tex": 2048}
## HD-2D fork (28 Nov 2026): the house kit re-exported for the fork only (tools/blender/house_kit.py --hd2d)
## into assets/models_hd2d/house_<kind>/kit_*/ (near + lod/far.glb, same house.json): finer part IDs 13-49
## and a second UV layer holding each polygon's size and position (hd2d.json beside each model). Preferred
## over assets/models for every kit_* folder; --no-hd-kit loads the main game's kit models instead.
const HD_MODELS := "models_hd2d"
## GLTFDocument import flag IMPORT_FORCE_DISABLE_MESH_COMPRESSION: without it UV2 (up to ~2048) arrives as
## 16-bit and floor() / fract() of it - the HD-2D kit's polygon size and position - break.
const GLTF_FLAGS := 64
const CACHE_VERSION := 14   # (14: HD-2D kit models, uncompressed import)
const KIT_TREE_NEAR := 170.0   # m: tree-kit trees show their detailed version within this (x quality lod)
const MAX_TEX := 1024   # model textures are scaled down to this (Meshy exports 2048 px each)
const MODEL_EXTS := ["glb", "gltf", "fbx"]
const SCAN_SHADER := preload("res://shaders/scan.gdshader")

var _scenery := {}
var _scenery_dir := ""
var variants := {}   # slot -> Array[{name, near: ArrayMesh, far: ArrayMesh}]

func load_all(models_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(Settings.cache_dir())
	_scenery_dir = models_dir.get_base_dir().path_join("models_hd2d/scenery")
	var manifest := _scenery_dir.path_join("maps.json")
	_scenery.clear()
	var args_px := OS.get_cmdline_user_args()
	if FileAccess.file_exists(manifest) and not args_px.has("--original-scenery") and not args_px.has("--ppm=0"):
		var maps = JSON.parse_string(FileAccess.get_file_as_string(manifest))
		if maps is Dictionary:
			_scenery = maps
	var slots := SLOTS.duplicate()
	for hs in HOUSE_SLOTS:
		slots[hs] = HOUSE_CFG
	var args := OS.get_cmdline_user_args()
	var hd_dir := "" if args.has("--no-hd-kit") else models_dir.get_base_dir().path_join(HD_MODELS)
	var hd_count := 0
	for slot in slots:
		var files := _find_files(models_dir.path_join(slot))
		var list: Array = []
		for f0 in files:
			var f: String = f0
			if hd_dir != "" and slot in HOUSE_SLOTS and f.get_base_dir().get_file().begins_with("kit_"):
				# the fork's own copy of this kit model (same folder name, so the builder's instance types match)
				var hd := hd_dir.path_join(slot).path_join(f.get_base_dir().get_file()).path_join(f.get_file())
				if FileAccess.file_exists(hd):
					f = hd
					hd_count += 1
			var v := _load_model(f, slots[slot], slot)
			if not v.is_empty():
				v["folder"] = f.get_base_dir().get_file()
				v["path"] = f
				# Realistic tree-kit trees are heavier (~7-9k triangles of twig cards): Scatter switches
				# them to their far version sooner (scatter.gd, x the quality's lod).
				if FileAccess.file_exists(f.get_base_dir().path_join("tree.json")):
					v["near_dist"] = KIT_TREE_NEAR
				_apply_px(v, f.get_base_dir().path_join("px.json"))
				list.append(v)
				print("Model %s: %s (near %d tris, far %d tris)%s" % [slot, f.get_file(), v["near_tris"], v["far_tris"],
					" HD-2D kit" if f.contains("/" + HD_MODELS + "/") else ""])
				if args.has("--kit-uv2-debug") and str(v["folder"]).begins_with("kit_"):
					_kit_uv2_report(v)
		if not list.is_empty():
			variants[slot] = list
	if hd_dir != "":
		print("House kit: %d HD-2D models from %s" % [hd_count, hd_dir])

## --kit-uv2-debug: what a kit model's meshes carry, read back from the model cache on disk (so the cache is
## shown to keep it): the UV2 range, the range of its fractions (the HD-2D kit writes W + 0.002 + 0.996 fu,
## so 0.002-0.998 when the floats survived), the first values, and the part IDs in UV.x (metres + 100 x part).
static func _kit_uv2_report(v: Dictionary) -> void:
	for key in ["near", "far"]:
		var mesh := ResourceLoader.load(str(v.get("cache_" + key, "")), "", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh
		if mesh == null:
			print("KIT_UV2 %s %s: cache file not readable" % [v["folder"], key])
			continue
		var lo := Vector2(INF, INF)
		var hi := -lo
		var flo := Vector2(INF, INF)
		var fhi := -flo
		var outside := 0
		var n := 0
		var first := PackedStringArray()
		var parts := {}
		for si in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(si)
			for t in (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array):
				parts[int(floor(t.x / 100.0 + 0.5))] = true
			if arr[Mesh.ARRAY_TEX_UV2] == null:
				continue
			for q in (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array):
				n += 1
				lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
				hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
				var fr := Vector2(q.x - floor(q.x), q.y - floor(q.y))
				flo = Vector2(minf(flo.x, fr.x), minf(flo.y, fr.y))
				fhi = Vector2(maxf(fhi.x, fr.x), maxf(fhi.y, fr.y))
				if minf(fr.x, fr.y) < 0.0019 or maxf(fr.x, fr.y) > 0.9981:
					outside += 1
				if first.size() < 4:
					first.append("(%.4f, %.4f)" % [q.x, q.y])
		var pk := parts.keys()
		pk.sort()
		print("KIT_UV2 %s %s: %d UV2 values, x %.3f..%.3f, y %.3f..%.3f, fractions x %.4f..%.4f y %.4f..%.4f (%d outside 0.002-0.998), first %s; parts %s" % [
			v["folder"], key, n, lo.x, hi.x, lo.y, hi.y, flo.x, fhi.x, flo.y, fhi.y, outside, " ".join(first), pk])

## Pixel-art props (owner, 5 Dec 2026: "make the most of [Meshy and PixelLab] making things you see on a british
## road/street/lane"): PixelLab picture -> Meshy model -> re-unwrapped and baked onto an even texel grid, cut to a
## small palette (scratchpad px/px_bake.py). Their px.json gives px_texels = the texture's own size, so the scan
## shader reads every texel of the pixel art exactly (the default 160 across the whole atlas blurs or repeats them).
static func _apply_px(v: Dictionary, pxj: String) -> void:
	if not FileAccess.file_exists(pxj):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(pxj))
	if typeof(d) != TYPE_DICTIONARY or not (d as Dictionary).has("px_texels"):
		return
	v["px"] = d
	for key in ["near", "far"]:
		var m := v.get(key) as ArrayMesh
		if m == null:
			continue
		for i in m.get_surface_count():
			var sm := m.surface_get_material(i) as ShaderMaterial
			if sm != null:
				sm.set_shader_parameter("px_texels", float(d["px_texels"]))

func has(slot: String) -> bool:
	return variants.has(slot)

func count(slot: String) -> int:
	return variants.get(slot, []).size()

## The seasonal vegetation kit (folders "veg_*", tools/blender/vegetation_kit.py): one shared material
## per reveal mode on the shared atlas, coloured by the global `season` (shaders/season.gdshader).
const SEASON_SHADER := preload("res://shaders/season.gdshader")
static var _season_mats := {}

static func _season_material(whole: bool) -> ShaderMaterial:
	if _season_mats.has(whole):
		return _season_mats[whole]
	var m := ShaderMaterial.new()
	m.shader = SEASON_SHADER
	m.set_shader_parameter("whole_instance", whole)
	var path := Settings.assets_dir().path_join("textures").path_join("vegetation_atlas.png")
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null:
			img.generate_mipmaps()
			m.set_shader_parameter("atlas", ImageTexture.create_from_image(img))
	_season_mats[whole] = m
	return m

func _apply_season_kit() -> void:
	for slot in variants:
		var cfg: Dictionary = SLOTS.get(slot, {})
		var whole := not (str(cfg.get("fit", "")) in ["box", "none"])
		for v in variants[slot]:
			if not str(v.get("folder", "")).begins_with("veg_"):
				continue
			# veg.json height_factor: a box-fit model standing taller than the builder's box (the tall
			# clipped hedge); its meshes are stretched upwards once, here.
			var hf := 1.0
			var card_path := str(v.get("path", "")).get_base_dir().path_join("veg.json")
			if FileAccess.file_exists(card_path):
				var card = JSON.parse_string(FileAccess.get_file_as_string(card_path))
				if card is Dictionary:
					hf = float(card.get("height_factor", 1.0))
			for key in ["near", "far"]:
				var mesh := v[key] as ArrayMesh
				if absf(hf - 1.0) > 0.01 and not v.get("_hf_done_" + key, false):
					_stretch_y(mesh, hf)
					v["_hf_done_" + key] = true
				for si in mesh.get_surface_count():
					mesh.surface_set_material(si, _season_material(whole))
				if OS.get_cmdline_user_args().has("--veg-debug"):
					var arr := mesh.surface_get_arrays(0)
					var kinds := {}
					if arr[Mesh.ARRAY_TEX_UV2] != null:
						for p in (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array):
							kinds[int(round(p.x))] = true
					var uy := Vector2(9, -9)
					for p in (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array):
						uy = Vector2(minf(uy.x, p.y), maxf(uy.y, p.y))
					print("VEG %s %s %s kinds %s uv.y %s" % [slot, v["folder"], key, kinds.keys(), uy])

## Stretch a mesh upwards in place (y x k; normals left as they are, near enough for foliage).
static func _stretch_y(mesh: ArrayMesh, k: float) -> void:
	var surfs: Array = []
	for i in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(i)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for q in vs.size():
			vs[q].y *= k
		arr[Mesh.ARRAY_VERTEX] = vs
		surfs.append([arr, mesh.surface_get_material(i)])
	mesh.clear_surfaces()
	for sf in surfs:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sf[0])
		mesh.surface_set_material(mesh.get_surface_count() - 1, sf[1])

## True when under 1% of a texture's texels are see-through (alpha < 0.5): a bark or solid texture,
## whatever alpha mode its material claims. Sampled every 4th texel.
static func _mostly_opaque(tex) -> bool:
	if not (tex is Texture2D):
		return false
	var img: Image = (tex as Texture2D).get_image()
	if img == null or img.is_empty():
		return false
	if img.is_compressed():
		img = img.duplicate()
		img.decompress()
	var holes := 0
	var total := 0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			total += 1
			if img.get_pixel(x, y).a < 0.5:
				holes += 1
	return total > 0 and float(holes) / total < 0.01

func apply(lib: MeshLib) -> void:
	_apply_season_kit()
	# Broadleaf tree models' cut-out leaf surfaces change with the seasons (scan.gdshader season_kind).
	for v in variants.get("tree_broad", []):
		for key in ["near", "far"]:
			var mesh := v[key] as ArrayMesh
			for si in mesh.get_surface_count():
				var sm := mesh.surface_get_material(si) as ShaderMaterial
				if sm != null and sm.shader == SCAN_SHADER and sm.get_shader_parameter("alpha_cut") != null and float(sm.get_shader_parameter("alpha_cut")) > 0.0:
					# The Retro World oaks mark their BARK as alpha-blended too (owner, 15 Nov 2026: "some
					# autumn trees dont have trunks and branches and are just leaves": the trunk took the
					# autumn colour and fell with the leaves). A texture with next to no transparent
					# texels is bark: drawn solid, not seasonal.
					if _mostly_opaque(sm.get_shader_parameter("albedo_tex")):
						sm.set_shader_parameter("alpha_cut", 0.0)
						if key == "near":
							print("Tree %s: surface %d is solid bark (not seasonal)" % [v.get("name", "?"), si])
						continue
					sm.set_shader_parameter("season_kind", 1)
	# The builder places 3 broadleaf and 2 conifer tree types; every model is used by dealing the
	# variants out between them (Scatter then splits each type's instances over its share).
	for slot in ["tree_broad", "tree_conifer"]:
		if not has(slot):
			continue
		var v: Array = variants[slot]
		var types := 3 if slot == "tree_broad" else 2
		for i in types:
			var mine: Array = []
			for k in range(i, maxi(v.size(), types), types):
				mine.append(v[k % v.size()])
			var tname := "%s_%d" % [slot, i]
			lib.near[tname] = mine[0]["near"]
			lib.far[tname] = mine[0]["far"]
			if mine.size() > 1:
				lib.tree_variants[tname] = mine
	# Bushes and rocks can have any number of variants: Scatter splits instances between them.
	if has("bush"):
		lib.variant_meshes["bush"] = variants["bush"].map(func(x): return x["near"])
	if has("rock"):
		lib.variant_meshes["rock"] = variants["rock"].map(func(x): return x["near"])
	for slot in ["cow", "sheep"]:      # one breed per herd (scatter.gd HERD_CELL)
		if has(slot):
			lib.variant_meshes[slot] = variants[slot].map(func(x): return x["near"])
	# Walls/hedges: detailed scans close up, procedural boxes in the distance.
	for slot in ["wall", "hedge"]:
		if has(slot):
			lib.lod_variants[slot] = variants[slot].map(func(x): return x["near"])
	# A fence model covers each fence piece whole, so the separate posts go.
	if has("fence"):
		lib.lod_variants["fence_rail"] = variants["fence"].map(func(x): return x["near"])
		lib.near.erase("fence_post")
	# Front-garden hedges (builder "hedge_low"): the leafy hedge model(s), not the stone-bank ones.
	if has("hedge"):
		var leafy: Array = variants["hedge"].filter(func(x): return str(x["name"]).contains("hedgerow"))
		if leafy.is_empty():
			leafy = variants["hedge"]
		lib.lod_variants["hedge_low"] = leafy.map(func(x): return x["near"])
		if lib.near.has("hedge"):
			lib.near["hedge_low"] = lib.near["hedge"]
	if has("wire_fence"):
		lib.lod_variants["wire_fence"] = variants["wire_fence"].map(func(x): return x["near"])
	# Houses: the model close up, its own distant version beyond (Scatter's near / far groups).
	for slot in HOUSE_SLOTS:
		if has(slot):
			for k in variants[slot].size():
				var v: Dictionary = variants[slot][k]
				if str(v["folder"]).begins_with("kit_"):
					var km := _kit_material()
					for mesh in [v["near"], v["far"]]:
						for si in (mesh as ArrayMesh).get_surface_count():
							(mesh as ArrayMesh).surface_set_material(si, km)
				else:
					_tint_houses(v["near"])
					_tint_houses(v["far"])
					_glow_houses(str(v.get("path", "")), [v["near"], v["far"]])
				var tname: String = "%s:%s" % [slot, v["folder"]]
				lib.lod_variants[tname] = [v["near"]]
				lib.near[tname] = v["far"]
				if k == 0:
					lib.lod_variants[slot] = [v["near"]]
					lib.near[slot] = v["far"]
	_garden_px(lib)
	# Bus shelters: their glass panes get real glass (see-through, reflective; _split_glass).
	if has("bus_stop"):
		for v in variants["bus_stop"]:
			for key in ["near", "far"]:
				var ng := _split_glass(v[key], v.has("px"))
				if key == "near":
					print("Model bus_stop: %d glass triangles" % ng)
	# The climb start arch, with its card (where the opening, banner and boards are, in the unit fit).
	if has("climb_arch"):
		var av: Dictionary = variants["climb_arch"][0]
		var cp2 := str(av.get("path", "")).get_base_dir().path_join("arch.json")
		var card2 = JSON.parse_string(FileAccess.get_file_as_string(cp2)) if FileAccess.file_exists(cp2) else null
		if typeof(card2) == TYPE_DICTIONARY:
			lib.near["climb_arch"] = av["near"]
			lib.set_meta("climb_arch_card", card2)
	# The builder's village post boxes (furniture.gd, MeshLib's real-size box) use the model too.
	if has("post_box"):
		lib.near["post_box"] = _scaled(variants["post_box"][0]["near"], POST_BOX_H)
	if has("village_church"):
		lib.near["village_church"] = variants["village_church"][0]["near"]
	if has("tractor"):
		var t_meshes: Array = []
		for tv in variants["tractor"]:
			t_meshes.append(tv["near"])
		lib.set_meta("tractors", t_meshes)
	if has("hay_bale"):
		lib.near["hay_bale"] = variants["hay_bale"][0]["near"]
	if has("silage_bale"):
		lib.near["silage_bale"] = variants["silage_bale"][0]["near"]
	if has("picnic_table"):
		lib.near["picnic_table"] = variants["picnic_table"][0]["near"]
	if has("stile"):
		lib.near["stile"] = variants["stile"][0]["near"]
	if has("field_gate"):
		lib.near["field_gate"] = variants["field_gate"][0]["near"]
	if has("pub_sign"):
		lib.near["pub_sign"] = variants["pub_sign"][0]["near"]
	if has("wheelie_bin"):
		var wb := {}
		for wv in variants["wheelie_bin"]:
			var wn := str(wv.get("name", ""))
			wb["green" if wn.contains("green") else "blue" if wn.contains("blue") else "brown" if wn.contains("brown") else "black"] = wv["near"]
		lib.set_meta("wheelie_bins", wb)
	if has("moor_bothy"):
		lib.near["moor_bothy"] = variants["moor_bothy"][0]["near"]
	if has("farmstead"):
		lib.near["farmstead"] = variants["farmstead"][0]["near"]
	for slot in ["moor_heather", "moor_moss"]:
		if has(slot):
			var arr: Array = []
			for mv in variants[slot]:
				arr.append(mv["near"])
				if slot == "moor_heather":
					# purple only in flower (scan.gdshader season_kind 2; seasons, 5 Dec 2026)
					for key in ["near", "far"]:
						var hm := mv.get(key) as ArrayMesh
						if hm == null:
							continue
						for si in hm.get_surface_count():
							var hsm := hm.surface_get_material(si) as ShaderMaterial
							if hsm != null and hsm.shader == SCAN_SHADER:
								hsm.set_shader_parameter("season_kind", 2)
			lib.set_meta(slot, arr)
	# Street lights / telegraph poles: furniture.gd places these instead of its procedural ones.
	for slot in ["street_light", "telegraph_pole"]:
		if has(slot):
			var m: ArrayMesh = variants[slot][0]["near"]
			lib.near[slot] = m
			lib.prop_top[slot] = _top_offset(m)
	# Every street-light model with its card (tools/blender/street_lights.py writes light.json: real
	# height, style, which way the arm reaches); furniture.gd picks one style per built-up stretch.
	lib.street_lights = []
	if has("street_light"):
		for v in variants["street_light"]:
			var card := {}
			var cp := str(v.get("path", "")).get_base_dir().path_join("light.json")
			if FileAccess.file_exists(cp):
				var parsed = JSON.parse_string(FileAccess.get_file_as_string(cp))
				if typeof(parsed) == TYPE_DICTIONARY:
					card = parsed
			var near_m: ArrayMesh = v["near"]
			var far_m: ArrayMesh = v["far"]
			var h := float(card.get("height", 6.5))
			# A ready-made far version (lod/far.glb) is read as stored, in metres, while the near
			# mesh is fitted to height 1 on the foot of the column: bring it to the same frame.
			if far_m.get_aabb().size.y > 1.5:
				far_m = _scaled(far_m, 1.0 / maxf(h, 0.1))
			var arm := _top_offset(near_m)
			var ca = card.get("arm", null)
			if typeof(ca) == TYPE_ARRAY and (ca as Array).size() == 3:
				arm = Vector3(float(ca[0]), 0.0, float(ca[2]))
			lib.street_lights.append({"near": near_m, "far": far_m, "height": h, "arm": arm,
				"style": str(card.get("style", "")), "name": str(v["folder"]), "reach": float(card.get("reach", 1.2))})
	# The Voxel Village buildings in place of the kit houses, pubs and shops (voxel_houses.gd; --no-voxel-houses = as before)
	preload("res://scripts/voxel_houses.gd").apply(lib)

## Glass for a model that paints its panes into its texture (the Meshy bus shelter: pale, mottled,
## unsaturated grey): triangles facing sideways whose texture there is light and grey - and not in
## the end 14% of the model's width where its flag pole and sign stand - move to a second surface
## drawn with GLASS_SHADER. Returns how many triangles became glass.
const GLASS_SHADER := preload("res://shaders/glass.gdshader")

## px: a pixel-art shelter (5 Dec 2026): its glass is a pale blue-grey (a little bluer than red) and there is no
## flag pole at one end to leave out.
static func _split_glass(mesh: ArrayMesh, px := false) -> int:
	if mesh == null or mesh.get_surface_count() != 1:
		return 0
	var mat := mesh.surface_get_material(0) as ShaderMaterial
	if mat == null:
		return 0
	var tex: Texture2D = mat.get_shader_parameter("albedo_tex")
	if tex == null:
		return 0
	var img := tex.get_image()
	if img == null:
		return 0
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	var iw := img.get_width()
	var ih := img.get_height()
	var arr := mesh.surface_get_arrays(0)
	var V: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var T: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	if T.is_empty():
		return 0
	var I: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	if I.is_empty():
		I.resize(V.size())
		for k in V.size():
			I[k] = k
	var ab := mesh.get_aabb()
	var pole_x := ab.position.x + ab.size.x * 0.14 if not px else -1e9
	var sample := func(uv: Vector2) -> Color:
		return img.get_pixel(posmod(int(uv.x * iw), iw), posmod(int(uv.y * ih), ih))
	var st_a := SurfaceTool.new()
	st_a.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_g := SurfaceTool.new()
	st_g.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ng := 0
	for t in range(0, I.size() - 2, 3):
		var a := I[t]
		var b := I[t + 1]
		var c := I[t + 2]
		var fn := (V[b] - V[a]).cross(V[c] - V[a])
		var glass := false
		if fn.length() > 1e-9 and absf(fn.normalized().y) < 0.5 and minf(V[a].x, minf(V[b].x, V[c].x)) > pole_x:
			var lum := 0.0
			var sat := 0.0
			for uv in [(T[a] + T[b] + T[c]) / 3.0, T[a], T[b], T[c]]:
				var col: Color = sample.call(uv)
				lum += (col.r + col.g + col.b) / 3.0
				sat += maxf(col.r, maxf(col.g, col.b)) - minf(col.r, minf(col.g, col.b))
			glass = lum / 4.0 > 0.55 and sat / 4.0 < 0.16
			if px:
				var c0: Color = sample.call((T[a] + T[b] + T[c]) / 3.0)
				glass = lum / 4.0 > 0.38 and lum / 4.0 < 0.85 and sat / 4.0 < 0.22 and c0.b - c0.r > 0.06
		var st := st_g if glass else st_a
		if glass:
			ng += 1
		for k in [a, b, c]:
			if not N.is_empty():
				st.set_normal(N[k])
			st.set_uv(T[k])
			st.add_vertex(V[k])
	if ng == 0:
		return 0
	mesh.clear_surfaces()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st_a.commit_to_arrays())
	mesh.surface_set_material(0, mat)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st_g.commit_to_arrays())
	var gm := ShaderMaterial.new()
	gm.shader = GLASS_SHADER
	gm.set_shader_parameter("albedo_tex", tex)
	gm.set_shader_parameter("use_albedo_tex", true)
	mesh.surface_set_material(1, gm)
	return ng

## A copy of a mesh scaled uniformly (materials kept).
static func _scaled(mesh: ArrayMesh, k: float) -> ArrayMesh:
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(i)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for q in vs.size():
			vs[q] *= k
		arr[Mesh.ARRAY_VERTEX] = vs
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(i), arr)
		out.surface_set_material(i, mesh.surface_get_material(i))
	return out

## The house-kit material: wall and roof finish layers from assets/textures/house_kit (wall_N.png,
## roof_N.png, 1.8 m tiles; tools/make_house_textures.py), shared by every kit model.
static func _kit_material() -> ShaderMaterial:
	if _kit_mat != null:
		return _kit_mat
	_kit_mat = ShaderMaterial.new()
	_kit_mat.shader = KIT_SHADER
	var dir := Settings.assets_dir().path_join("textures").path_join("house_kit")
	for fs in [["wall", "walls", "wall_layers"], ["roof", "roofs", "roof_layers"]]:
		var imgs: Array[Image] = []
		var size := 0
		for i in 16:
			var path := dir.path_join("%s_%d.png" % [fs[0], i])
			if not FileAccess.file_exists(path):
				break
			var img := Image.load_from_file(path)
			if img == null:
				break
			img.convert(Image.FORMAT_RGBA8)
			if size == 0:
				size = img.get_width()
			if img.get_width() != size or img.get_height() != size:
				img.resize(size, size, Image.INTERPOLATE_LANCZOS)
			img.generate_mipmaps()
			imgs.append(img)
		if imgs.is_empty():
			continue
		var arr := Texture2DArray.new()
		arr.create_from_images(imgs)
		_kit_mat.set_shader_parameter(fs[1], arr)
		_kit_mat.set_shader_parameter(fs[2], float(imgs.size()))
	_kit_px(_kit_mat)
	# the photo finishes only as the fallback: with the pixel-art tiles (px_art) on the HD kit models the shader
	# never reads them (walls / roofs always tiled, every other part drawn by rule on the UV2 grid), so their arrays
	# are not loaded (review R1). (--no-hd-kit: the main game's models have no UV2 and their stone dressings still
	# read the wall layers, so the photo set stays loaded for that test.)
	if _kit_mat.get_shader_parameter("px_art") != true or OS.get_cmdline_user_args().has("--no-hd-kit"):
		_kit_photo(_kit_mat)
	return _kit_mat

## HD-2D pixel-art house tiles (assets/textures/house_kit_px, tools/make_house_pixel_art.py; its kit_px.json
## is the authority on sizes, files and layer order). Each family - walls, roofs, tile hanging, plinth,
## soldier course, ridge - becomes one Texture2DArray holding every tile's five palette-shift layers, cut
## from its shift/<file>.png (the layers stacked top to bottom in the order -3, -2, -1, 0, +1; image row 0 of
## each = texel row 0 = the wall foot or the eaves course, so v = rows up / height):
##     layer = (tile index x variants + variant) x 5 + (shift + 3)
## plus palettes.png (16 x 40) and parts.png (128 x 64) as plain textures (the shader reads them with
## texelFetch). Sets px_art (the shader's pixel-art branch; --no-house-px leaves it off) and house_ppm
## (texels per metre, --house-ppm=N, default the tiles' own 32), and <array>_size = a tile's size in texels.
const PX_ARRAYS := [["walls", "walls_px"], ["roofs", "roofs_px"], ["hang", "hang_px"], ["plinth", "plinth_px"],
	["soldier", "soldier_px"], ["ridge", "ridge_px"]]

static func _kit_px(mat: ShaderMaterial) -> void:
	var dir := Settings.assets_dir().path_join("textures").path_join("house_kit_px")
	var jp := dir.path_join("kit_px.json")
	if not FileAccess.file_exists(jp) or OS.get_cmdline_user_args().has("--no-house-px"):
		return
	var card = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if not (card is Dictionary) or not (card.get("arrays") is Dictionary):
		push_warning("House kit pixel art: %s is not readable" % jp)
		return
	var nshift: int = (card.get("shifts", [-3, -2, -1, 0, 1]) as Array).size()
	var made := {}
	var counts := PackedStringArray()
	for pa in PX_ARRAYS:
		var spec: Dictionary = card["arrays"].get(pa[0], {})
		var sz: Array = spec.get("size", [])
		if sz.size() != 2:
			push_warning("House kit pixel art: no size for %s" % pa[0])
			return
		var w := int(sz[0])
		var h := int(sz[1])
		var imgs: Array[Image] = []
		for f in spec.get("files", []):
			var strip := Image.load_from_file(dir.path_join("shift").path_join(str(f)))
			if strip == null or strip.get_width() != w or strip.get_height() != h * nshift:
				push_warning("House kit pixel art: shift/%s is missing or not %d x %d" % [f, w, h * nshift])
				return
			strip.convert(Image.FORMAT_RGBA8)
			for k in nshift:
				var layer := strip.get_region(Rect2i(0, k * h, w, h))
				layer.generate_mipmaps()
				imgs.append(layer)
		if imgs.is_empty() or imgs.size() != int(spec.get("layers", imgs.size())):
			push_warning("House kit pixel art: %s has %d layers, kit_px.json says %s" % [pa[0], imgs.size(), spec.get("layers")])
			return
		var arr := Texture2DArray.new()
		if arr.create_from_images(imgs) != OK:
			push_warning("House kit pixel art: could not make the %s array" % pa[0])
			return
		made[pa[1]] = arr
		made[pa[1] + "_size"] = Vector2(w, h)
		counts.append("%s %d" % [pa[0], imgs.size()])
	for f in ["palettes.png", "parts.png"]:
		var img := Image.load_from_file(dir.path_join(f))
		if img == null or img.is_empty():
			push_warning("House kit pixel art: %s is missing" % f)
			return
		img.convert(Image.FORMAT_RGBA8)
		made["palettes" if f == "palettes.png" else "parts_px"] = ImageTexture.create_from_image(img)
	var ppm := float(card.get("ppm", 32))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--house-ppm="):
			ppm = clampf(float(a.get_slice("=", 1)), 8.0, 128.0)
	for k in made:
		mat.set_shader_parameter(k, made[k])
	mat.set_shader_parameter("house_ppm", ppm)
	mat.set_shader_parameter("px_art", true)
	var pal := made["palettes"] as Texture2D
	var prt := made["parts_px"] as Texture2D
	print("House kit: pixel-art tiles (layers: %s; palettes %dx%d, parts %dx%d), house_ppm %s" % [", ".join(counts),
		pal.get_width(), pal.get_height(), prt.get_width(), prt.get_height(), str(ppm)])

## HD-2D (build spec A.7): front-garden walls and their gate piers wear the house kit's red-brick pixel tile
## (wall_0: its three variants and five palette-shift layers) at house_ppm, so their courses are the same
## 3 texels as the houses' and the colours the same palette (props.gdshader brick_px; palettes.png row 34 for
## the coping and pier caps). Without the pixel-art tiles (--no-house-px) they keep the older look.
static func _garden_px(lib: MeshLib) -> void:
	var km := _kit_material()
	if km.get_shader_parameter("px_art") != true:
		return
	var n := 0
	for mname in ["garden_wall", "garden_pier"]:
		var m := lib.materials.get(mname) as ShaderMaterial
		if m == null:
			continue
		for key in ["walls_px", "walls_px_size", "palettes", "house_ppm"]:
			m.set_shader_parameter(key, km.get_shader_parameter(key))
		m.set_shader_parameter("brick_px", true)
		n += 1
	print("Garden walls: pixel-art brick wall_0 at house_ppm %s (%d materials)" % [str(km.get_shader_parameter("house_ppm")), n])

## HD-2D: the photo finishes (assets/textures/house_kit_photo, tools/make_house_photo_textures.py):
## colour + normal arrays in place of the drawn tiles, and each layer's size in metres.
static func _kit_photo(mat: ShaderMaterial) -> void:
	var pdir := Settings.assets_dir().path_join("textures").path_join("house_kit_photo")
	var jp := pdir.path_join("kit_photo.json")
	if not FileAccess.file_exists(jp):
		return
	var card = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if not (card is Dictionary):
		return
	var sets: Array = []
	for fs in [["wall", "walls", "wall_layers", "walls_n", "wall_tile", 16], ["roof", "roofs", "roof_layers", "roofs_n", "roof_tile", 8]]:
		var sizes: Array = card.get(fs[4], [])
		var cols: Array[Image] = []
		var nrms: Array[Image] = []
		for i in sizes.size():
			var ext := "png" if FileAccess.file_exists(pdir.path_join("%s_%d.png" % [fs[0], i])) else "jpg"   # (png = pixel art)
			var ci := Image.load_from_file(pdir.path_join("%s_%d.%s" % [fs[0], i, ext]))
			var ni := Image.load_from_file(pdir.path_join("%s_%d_n.%s" % [fs[0], i, ext]))
			if ci == null or ni == null:
				return
			ci.convert(Image.FORMAT_RGBA8)
			ci.generate_mipmaps()
			ni.convert(Image.FORMAT_RGBA8)
			ni.generate_mipmaps()
			cols.append(ci)
			nrms.append(ni)
		if cols.is_empty():
			return
		var tiles := PackedVector2Array()
		for i in int(fs[5]):
			var sz: Array = sizes[mini(i, sizes.size() - 1)]
			tiles.append(Vector2(float(sz[0]), float(sz[1])))
		var ca := Texture2DArray.new()
		ca.create_from_images(cols)
		var na := Texture2DArray.new()
		na.create_from_images(nrms)
		sets.append([fs, ca, na, tiles, cols.size()])
	for st in sets:
		var fs2: Array = st[0]
		mat.set_shader_parameter(fs2[1], st[1])
		mat.set_shader_parameter(fs2[3], st[2])
		mat.set_shader_parameter(fs2[2], float(st[4]))
		mat.set_shader_parameter(fs2[4], st[3])
	mat.set_shader_parameter("photo", true)
	print("House kit: photo finishes (%s)" % [pdir.get_file()])

## A textured building model with a night glow map beside it (<model>_glow.png, made by
## tools/make_window_glow.py: R / G window glass, B always-lit shop front and sign) lights up at night.
static func _glow_houses(model_path: String, meshes: Array) -> void:
	if model_path == "":
		return
	var gp := model_path.get_basename() + "_glow.png"
	if not FileAccess.file_exists(gp):
		return
	var img := Image.load_from_file(gp)
	if img == null or img.is_empty():
		return
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	for mesh in meshes:
		for i in (mesh as ArrayMesh).get_surface_count():
			var m := (mesh as ArrayMesh).surface_get_material(i) as ShaderMaterial
			if m != null and m.shader == SCAN_SHADER:
				m.set_shader_parameter("glow_tex", tex)
				m.set_shader_parameter("use_glow", true)
	print("Night windows: %s" % gp.get_file())

## House models take a slight tint per house from the builder's instance colour (scan.gdshader).
static func _tint_houses(mesh: ArrayMesh) -> void:
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as ShaderMaterial
		if m != null:
			m.set_shader_parameter("instance_tint", true)

## Where the top of a prop leans out from its foot (x, z at the top 12%): the street light's arm.
static func _top_offset(mesh: ArrayMesh) -> Vector3:
	var acc := Vector3.ZERO
	var n := 0
	for s in mesh.get_surface_count():
		var vs: PackedVector3Array = mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
		for v in vs:
			if v.y > 0.88:
				acc += v
				n += 1
	return Vector3(acc.x, 0, acc.z) / maxf(n, 1)

static func _find_files(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.get_extension().to_lower() in MODEL_EXTS:
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		var sd := DirAccess.open(dir.path_join(sub))
		if sd == null:
			continue
		for f in sd.get_files():
			if f.get_extension().to_lower() in MODEL_EXTS:
				out.append(dir.path_join(sub).path_join(f))
				break
	out.sort()
	return out

func _load_model(path: String, cfg: Dictionary, slot: String) -> Dictionary:
	var stamp := FileAccess.get_modified_time(path)
	var far_file := path.get_base_dir().path_join("lod/far.glb")   # a ready-made distant version
	if FileAccess.file_exists(far_file):
		stamp += FileAccess.get_modified_time(far_file)
	else:
		far_file = ""
	var key := ("%s|%d|%s|%d" % [path, stamp, str(cfg), CACHE_VERSION]).md5_text()
	if Settings.lite:
		# (the lite build: portable keys, so a cache made on the PC matches on the device; Settings.file_stamp)
		key = ("%s|%s|%s|%d" % [Settings.file_stamp(path), Settings.file_stamp(far_file) if far_file != "" else "",
			str(cfg), CACHE_VERSION]).md5_text()
	# The filenames are content hashes. Rebuild only models whose paint changed.
	var paint: Array = _scenery.get(slot + "/" + path.get_file().get_basename(), [])
	if not paint.is_empty():
		key = (key + JSON.stringify(paint)).md5_text()
	var near_p := Settings.cache_dir().path_join("%s_near.res" % key)
	var far_p := Settings.cache_dir().path_join("%s_far.res" % key)
	if ResourceLoader.exists(near_p) and ResourceLoader.exists(far_p):
		var n: ArrayMesh = ResourceLoader.load(near_p)
		var f: ArrayMesh = ResourceLoader.load(far_p)
		if n and f:
			return {"name": path.get_file(), "near": n, "far": f, "near_tris": _tris(n), "far_tris": _tris(f),
				"cache_near": near_p, "cache_far": far_p}
	var fbx := path.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.base_path = path.get_base_dir()
	if doc.append_from_file(path, state, GLTF_FLAGS) != OK:
		push_warning("Could not read model %s" % path)
		return {}
	var scene := doc.generate_scene(state)
	if scene == null:
		return {}
	var merged := _merge(scene)
	scene.free()
	if merged == null or merged.get_surface_count() == 0:
		return {}
	_attach_texture(merged, path)
	if cfg.has("crop_x_max"):
		merged = _crop_x(merged, float(cfg["crop_x_max"]))
	if cfg.has("crop_abs_x"):
		merged = _crop_x(merged, float(cfg["crop_abs_x"]), true)
	var src_aabb := merged.get_aabb()
	# Realistic tree-kit models (tools/blender/tree_kit.py, a tree.json beside them): built to their
	# own budget out of twig cards, which Godot's simplifier would shred: used as they are.
	var kit_tree := FileAccess.file_exists(path.get_base_dir().path_join("tree.json"))
	merged = _normalise(merged, cfg["fit"])
	_convert_materials(merged, not (cfg["fit"] in ["box", "none"]), bool(cfg.get("foliage", false)),
		mini(int(cfg.get("tex", MAX_TEX)), 512 if Settings.lite else 1 << 20))
	# Apply before simplification so both LODs share the same cutouts and colours.
	var painted := _paint_scenery(merged, paint)
	# Props, walls, hedges and fences are seen close up and have thin parts: keep at least 45% of
	# their triangles near the camera (the first simplification level, which still looks right).
	var keep := 0.45 if cfg["fit"] in ["prop", "box", "unit", "frame"] else 0.0
	var near_m := merged if kit_tree else _simplify(merged, int(cfg["near"]), keep)
	var far_m: ArrayMesh = null
	if far_file != "":
		far_m = _read_mesh(far_file)
		if far_m != null and cfg["fit"] == "height":
			# The far version is stored in the model's own units: fit it exactly as the near one was
			# (height 1, standing on the origin), not by its own (slightly different) bounds.
			var s := 1.0 / maxf(src_aabb.size.y, 0.001)
			var c := src_aabb.get_center()
			var xf := Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3(-c.x, -src_aabb.position.y, -c.z) * s)
			var fitted := ArrayMesh.new()
			for i in far_m.get_surface_count():
				var st := SurfaceTool.new()
				st.append_from(far_m, i, xf)
				fitted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
				fitted.surface_set_material(i, far_m.surface_get_material(i))
			far_m = fitted
		if far_m != null and merged.get_surface_count() > 0:
			for i in far_m.get_surface_count():
				# the same textures, surface by surface (tree kit: 0 bark, 1 twigs; houses have one)
				far_m.surface_set_material(i, merged.surface_get_material(mini(i, merged.get_surface_count() - 1)))
	if far_m == null:
		far_m = _simplify(merged, int(cfg["far"]))
	if painted:
		ResourceSaver.save(near_m, near_p, ResourceSaver.FLAG_COMPRESS)
		ResourceSaver.save(far_m, far_p, ResourceSaver.FLAG_COMPRESS)
	return {"name": path.get_file(), "near": near_m, "far": far_m, "near_tris": _tris(near_m), "far_tris": _tris(far_m),
		"cache_near": near_p, "cache_far": far_p}

## Surface order comes from tools/export_scenery.gd. Fall back to the original
## materials on incomplete installs and retry next time instead of caching a partial set.
func _paint_scenery(mesh: ArrayMesh, maps: Array) -> bool:
	if maps.is_empty():
		return true
	if maps.size() != mesh.get_surface_count():
		return false
	var images := {}
	for i in maps.size():
		if maps[i] == "":
			continue
		var img := Image.load_from_file(_scenery_dir.path_join(maps[i]))
		if img == null or img.is_empty() or not mesh.surface_get_material(i) is ShaderMaterial:
			return false
		img.generate_mipmaps()
		images[i] = ImageTexture.create_from_image(img)
	for i in images:
		var mat := mesh.surface_get_material(i) as ShaderMaterial
		mat.set_shader_parameter("albedo_tex", images[i])
		mat.set_shader_parameter("painted_grid", true)
	return true

## The merged mesh of a model file, as stored (no fitting, no materials changed), or null.
static func _read_mesh(path: String) -> ArrayMesh:
	var fbx := path.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	state.base_path = path.get_base_dir()
	if doc.append_from_file(path, state, GLTF_FLAGS) != OK:
		return null
	var scene := doc.generate_scene(state)
	if scene == null:
		return null
	var m := _merge(scene)
	scene.free()
	return m if m != null and m.get_surface_count() > 0 else null

## Flatten every mesh in the scene into one ArrayMesh, one surface per material.
## Files that bundle levels of detail (nodes named ..._LOD0, _LOD1... with billboards, often laid
## out side by side, as in the 3D Retro World pack) keep only the most detailed level: the one with
## the most triangles (one Retro World birch labels its billboard LOD0).
static func _merge(scene: Node) -> ArrayMesh:
	var groups := {}   # material -> SurfaceTool
	var order: Array = []
	var nodes := scene.find_children("*", "MeshInstance3D", true, false)
	var lod := RegEx.create_from_string("(?i)lod(\\d)")
	var level_tris := {}
	for node in nodes:
		var m := lod.search(String(node.name))
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if m == null or mesh == null:
			continue
		var lv := int(m.get_string(1))
		var t := 0
		for s in mesh.get_surface_count():
			var n: int = mesh.surface_get_array_index_len(s)
			t += (n if n > 0 else mesh.surface_get_array_len(s)) / 3
		level_tris[lv] = int(level_tris.get(lv, 0)) + t
	var keep_level := -1
	for lv in level_tris:
		if keep_level < 0 or int(level_tris[lv]) > int(level_tris[keep_level]):
			keep_level = lv
	for node in nodes:
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		if keep_level >= 0:
			var m2 := lod.search(String(mi.name))
			if m2 == null or int(m2.get_string(1)) != keep_level:
				continue
		var xf := mi.transform
		var p := mi.get_parent()
		while p != null and p != scene.get_parent():
			if p is Node3D:
				xf = (p as Node3D).transform * xf
			p = p.get_parent()
		for s in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var mat: Material = mi.get_active_material(s)
			if mat == null:
				mat = mi.mesh.surface_get_material(s)
			if not groups.has(mat):
				var st := SurfaceTool.new()
				groups[mat] = st
				order.append(mat)
			(groups[mat] as SurfaceTool).append_from(mi.mesh, s, xf)
	var out := ArrayMesh.new()
	for mat in order:
		var st: SurfaceTool = groups[mat]
		var arrays := st.commit_to_arrays()
		if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
			continue
		if arrays[Mesh.ARRAY_NORMAL] == null:
			# Some exports (e.g. scans) have no normals: generate smooth ones.
			var fix := SurfaceTool.new()
			fix.create_from_arrays(arrays)
			fix.generate_normals()
			arrays = fix.commit_to_arrays()
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, mat)
	return out

## Materials without a texture get <model name>.png from beside the model, cut out if it has alpha.
static func _attach_texture(mesh: ArrayMesh, path: String) -> void:
	var png := path.get_basename() + ".png"
	if not FileAccess.file_exists(png):
		return
	var tex: ImageTexture = null
	var alpha := false
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		var bm := m as BaseMaterial3D
		if m == null:
			bm = StandardMaterial3D.new()
			mesh.surface_set_material(i, bm)
		elif bm == null or bm.albedo_texture != null:
			continue
		if tex == null:
			var img := Image.load_from_file(png)
			if img == null or img.is_empty():
				return
			alpha = img.detect_alpha() != Image.ALPHA_NONE
			img.generate_mipmaps()
			tex = ImageTexture.create_from_image(img)
		bm.albedo_texture = tex
		bm.albedo_color = Color.WHITE
		if alpha:
			bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			bm.alpha_scissor_threshold = 0.4

## Swap imported StandardMaterial3Ds for our scan shader so models follow the world style.
## foliage: cut-out leaf cards on trees, bushes and plants get rounded canopy lighting.
static func _convert_materials(mesh: ArrayMesh, whole_instance: bool, foliage := false, max_tex := MAX_TEX) -> void:
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		if not (m is BaseMaterial3D):
			continue
		var bm := m as BaseMaterial3D
		var sm := ShaderMaterial.new()
		sm.shader = SCAN_SHADER
		sm.set_shader_parameter("albedo_color", bm.albedo_color)
		sm.set_shader_parameter("whole_instance", whole_instance)
		sm.set_shader_parameter("foliage", foliage and bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
		if bm.albedo_texture:
			sm.set_shader_parameter("albedo_tex", _cap(bm.albedo_texture, false, max_tex))
			sm.set_shader_parameter("use_albedo_tex", true)
		if bm.normal_enabled and bm.normal_texture:
			sm.set_shader_parameter("normal_tex", _cap(bm.normal_texture, true, max_tex))
			sm.set_shader_parameter("use_normal_tex", true)
		if bm.roughness_texture:
			sm.set_shader_parameter("rough_tex", _cap(bm.roughness_texture, false, max_tex))
			sm.set_shader_parameter("use_rough_tex", true)
		sm.set_shader_parameter("roughness", bm.roughness)
		if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			sm.set_shader_parameter("alpha_cut", maxf(bm.alpha_scissor_threshold, 0.4))
		mesh.surface_set_material(i, sm)

## A texture no bigger than MAX_TEX (thousands of instances share it, but memory still adds up).
static func _cap(tex: Texture2D, is_normal: bool, max_tex := MAX_TEX) -> Texture2D:
	if tex == null or maxi(tex.get_width(), tex.get_height()) <= max_tex:
		return tex
	var img := tex.get_image()
	if img == null:
		return tex
	if img.is_compressed():
		img.decompress()
	var k := float(max_tex) / maxi(img.get_width(), img.get_height())
	img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps(is_normal)
	return ImageTexture.create_from_image(img)

## Scale/translate so trees stand at the origin with height 1; rocks fit a unit footprint.
## Keep only the triangles whose centre has x < x_max (model space); with `both`, |x| < x_max.
static func _crop_x(mesh: ArrayMesh, x_max: float, both := false) -> ArrayMesh:
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		var vs: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.is_empty():
			for k in vs.size():
				idx.append(k)
		var keep := PackedInt32Array()
		for t in range(0, idx.size() - 2, 3):
			var cx := (vs[idx[t]].x + vs[idx[t + 1]].x + vs[idx[t + 2]].x) / 3.0
			if (absf(cx) if both else cx) < x_max:
				keep.append_array([idx[t], idx[t + 1], idx[t + 2]])
		if keep.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(i))
	return out

static func _normalise(mesh: ArrayMesh, fit: String) -> ArrayMesh:
	if fit == "none" or fit == "real":
		return mesh   # already real size and in place (house models, livestock)
	var aabb := mesh.get_aabb()
	var s := 1.0
	var off := Vector3.ZERO
	var centre := aabb.get_center()
	if fit == "box":
		# Fill the unit box exactly (x -0.5..0.5 with a little overlap, y 0..1, z -0.5..0.5):
		# the builder's per-segment transform then stretches it to each wall segment.
		var sc := Vector3(1.06 / maxf(aabb.size.x, 0.001), 1.0 / maxf(aabb.size.y, 0.001), 1.0 / maxf(aabb.size.z, 0.001))
		var xfb := Transform3D(Basis.from_scale(sc), Vector3(-centre.x * sc.x, -aabb.position.y * sc.y, -centre.z * sc.z))
		var outb := ArrayMesh.new()
		for i in mesh.get_surface_count():
			var stb := SurfaceTool.new()
			stb.append_from(mesh, i, xfb)
			outb.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, stb.commit_to_arrays())
			outb.surface_set_material(i, mesh.surface_get_material(i))
		return outb
	if fit == "frame":
		# x 0..1 (stretched across the opening), y 0..1, z centred and left in metres (the builder's gate frame)
		var scf := Vector3(1.0 / maxf(aabb.size.x, 0.001), 1.0 / maxf(aabb.size.y, 0.001), 1.0)
		var xff := Transform3D(Basis.from_scale(scf), Vector3(-aabb.position.x * scf.x, -aabb.position.y * scf.y, -centre.z))
		var outf := ArrayMesh.new()
		for i in mesh.get_surface_count():
			var stf := SurfaceTool.new()
			stf.append_from(mesh, i, xff)
			outf.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, stf.commit_to_arrays())
			outf.surface_set_material(i, mesh.surface_get_material(i))
		return outf
	if fit == "rock":
		s = 1.0 / maxf(maxf(aabb.size.x, aabb.size.z), 0.001)
		# Base sits a little above the origin: the builder sinks rocks into the ground.
		off = Vector3(-centre.x, -aabb.position.y, -centre.z) * s + Vector3(0, 0.2, 0)
	elif fit == "prop":
		# Height 1 with the foot of the post (the lowest 4% of the model) on the origin, not the
		# middle of the bounding box (a street light's arm would pull that sideways).
		s = 1.0 / maxf(aabb.size.y, 0.001)
		var foot := Vector3.ZERO
		var nf := 0
		for i in mesh.get_surface_count():
			var vs: PackedVector3Array = mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
			for v in vs:
				if v.y < aabb.position.y + aabb.size.y * 0.04:
					foot += v
					nf += 1
		foot = foot / maxf(nf, 1) if nf > 0 else centre
		off = Vector3(-foot.x, -aabb.position.y, -foot.z) * s
	elif fit == "unit":
		# True proportions: longest horizontal side 1, base on y = 0, centred in x and z.
		s = 1.0 / maxf(maxf(aabb.size.x, aabb.size.z), 0.001)
		off = Vector3(-centre.x, -aabb.position.y, -centre.z) * s
	else:
		s = 1.0 / maxf(aabb.size.y, 0.001)
		off = Vector3(-centre.x, -aabb.position.y, -centre.z) * s
	var xf := Transform3D(Basis.from_scale(Vector3.ONE * s), off)
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var st := SurfaceTool.new()
		st.append_from(mesh, i, xf)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
		out.surface_set_material(i, mesh.surface_get_material(i))
	return out

## Reduce to roughly `budget` triangles using Godot's mesh simplifier, but never below `min_keep`
## of the original triangles: the simplifier's deeper levels tear thin parts apart (a Meshy street
## light lost the bottom of its post, fence rails vanished, wall stones split into slivers).
static func _simplify(mesh: ArrayMesh, budget: int, min_keep := 0.0) -> ArrayMesh:
	var total := _tris(mesh)
	if total <= budget:
		return mesh
	var im := ImporterMesh.new()
	for i in mesh.get_surface_count():
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(i), [], {}, mesh.surface_get_material(i))
	im.generate_lods(25.0, 60.0, [])
	var max_lods := 0
	for i in im.get_surface_count():
		max_lods = maxi(max_lods, im.get_surface_lod_count(i))
	var pick := -1 if min_keep > 0.0 else max_lods - 1   # -1 = keep the full mesh
	for l in max_lods:
		var t := 0
		for i in im.get_surface_count():
			var li := mini(l, im.get_surface_lod_count(i) - 1)
			t += im.get_surface_lod_indices(i, li).size() / 3 if li >= 0 else mesh.surface_get_array_index_len(i) / 3
		if t < min_keep * total:
			break
		pick = l
		if t <= budget:
			break
	if pick < 0:
		return mesh
	var out := ArrayMesh.new()
	for i in im.get_surface_count():
		var arrays := im.get_surface_arrays(i)
		var li := mini(pick, im.get_surface_lod_count(i) - 1)
		if li >= 0:
			arrays[Mesh.ARRAY_INDEX] = im.get_surface_lod_indices(i, li)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(i, im.get_surface_material(i))
	return out

static func _tris(mesh: Mesh) -> int:
	var t := 0
	for i in mesh.get_surface_count():
		var n: int = mesh.surface_get_array_index_len(i)
		t += (n if n > 0 else mesh.surface_get_array_len(i)) / 3
	return t
