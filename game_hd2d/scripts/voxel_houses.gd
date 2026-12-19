extends RefCounted
## Voxel Village buildings (owner, 15 Dec 2026: "Make full swap", after test pictures of their
## Voxel_Village_Asset_Pack.zip; "keep pixel trees, i only want buildings changed, remove voxel cottage style building").
## The pack's glTF models are in assets/models_voxel/<set>/ (terrace R01-R08, semi 01-08, detached D01-D08 + the
## 1930s suburban T01-T08, shop S02-S15 without the pubs, pub S01 + S05; PACK_README.txt is the pack's own notes:
## 1 voxel = 0.2 m, pivot = middle of the plot at ground level, front +Z, plots 17 m deep, shops 14 m).
## models.gd calls apply() after the house models are set up; it puts every model of a set in place of the builder's
## house types (no rebuild): lib.lod_variants[type] = the set's meshes, dealt out by scatter.gd per grid cell
## (lib meta "voxel_types": type -> cell size; terraces and cottage rows 60 m so a row keeps one look, the rest
## 14 m so neighbours differ). Each plot's front edge is on the back of the pavement (the kit card's "front"),
## centred, shrunk (to 75% at most) where it is wider than the house + garage it stands for.
## Kit garages are hidden (the plots bring their own); flats keep the game's models.
## Churches (owner: "Make voxel churches now two. 4 varieties"): assets/models_voxel/church K1 Norman gritstone tower,
## K2 Cotswold spire, K3 flint with bellcote, K4 Victorian brick (22 x 19 m churchyards, tools/voxel_cottages/cottages/churches.py).
## Bungalows (owner: "Bungalows too"): assets/models_voxel/bungalow B1-B5 (1930s hipped with bays, 1960s brick gable,
## pebbledash with porch, cream chalet with dormers, buff brick), 14 x 17 m plots with garage, drive and car, same tool.
## Cottages (owner, same day: "Ramke cottages in voxels 7 types"): assets/models_voxel/cottage C1-C5 (thatched white,
## Cotswold stone, red brick with porch, gritstone, Lakeland white) for the double-fronted / dormer cottages and
## cottage_row C6-C7 (stone row, whitewash row) for the cottage rows, made by tools/voxel_cottages/cottages/cottages.py. Point-filtered textures as the pack asks. Each mesh gets automatic levels of
## detail and is cached in Settings.cache_dir()/voxel (first start ~ a few seconds).
## --no-voxel-houses = the kit houses as before.

## m of plot width a kit card's garage adds (the builder's houses.GARAGE_SPACE)
const GARAGE_ROOM := 3.7
const SETS := {
	"terrace": "terrace", "cottage_row": "cottage_row", "cottage": "cottage", "semi": "semi", "detached": "detached", "bungalow": "bungalow", "church": "church",
	"shop": "shop", "pub": "pub",
}
const CELL_ROW := 60.0
const CELL_HOUSE := 14.0
const CACHE_V := 8  # Position-only shadow mesh (matched surface count) + UV2 window cluster IDs + exact eave-edge Christmas lights.
const PNG_V := 5    # Day/night window PNG atlas version (independent of geometry cache).
const VOXEL_SHADER := preload("res://shaders/voxel_house.gdshader")
const XMAS_LIGHTS_SHADER := preload("res://shaders/xmas_lights.gdshader")
const CELL_PX := 160
const KIND_NONE := 0
const KIND_WIN := 1
const KIND_DOOR := 2
const KIND_LAMP := 3
const KIND_SHOP := 4

static var _cache := {}
static var _mat_cache := {}                # glb path -> {"mat": ShaderMaterial, "cell_kinds": Dictionary}
static var _xmas_mat: ShaderMaterial = null
static var _canon_loaded := false
static var _canon_dark_win: Image = null   # Canonical 32x32 unlit reflective window sprite
static var _canon_lit_glow: Image = null   # Canonical 32x32 warm 4-pane night glow sprite

static func apply(lib: MeshLib) -> void:
	if OS.get_cmdline_user_args().has("--no-voxel-houses"):
		return
	var root := Settings.assets_dir().path_join("models_voxel")
	if not DirAccess.dir_exists_absolute(root):
		return
	var t0 := Time.get_ticks_msec()
	# What each model shows (V-011, docs/british_regions.md S7: assets/models_voxel/styles.json, keys "set/file.glb"):
	# its finish, stone, church and farm tags, for worlds with British regions only (scatter.gd, furniture.gd).
	var styles := {}
	var spath := root.path_join("styles.json")
	if FileAccess.file_exists(spath):
		var sj = JSON.parse_string(FileAccess.get_file_as_string(spath))
		if typeof(sj) == TYPE_DICTIONARY and typeof((sj as Dictionary).get("models")) == TYPE_DICTIONARY:
			styles = sj["models"]
	var lists := model_lists(root)
	var vox_types := {}
	var vox_finish := {}
	# (V-011, British regions only) index-parallel to lod_variants[type]: styles.json's finish (shops, pubs, schools and
	# flats -1, dealt as before), the model's stone ("" if not stone) and church tag ("" if none)
	var vox_styled := {}
	var vox_tone := {}
	var vox_church := {}
	var swapped := 0
	var meshes_made := 0
	var keys: Array = lib.lod_variants.keys()
	keys.sort()
	for k in keys:
		var tname := str(k)
		if not tname.begins_with("house_"):
			continue
		var src := plot_sources(tname, lists, "" if tname.contains(":") else _first_folder(lib, tname))
		var set_name: String = src["set"]
		if set_name == "garage":
			var none := _nothing()
			lib.lod_variants[tname] = [none]
			lib.near[tname] = none
			continue
		var files: Array = src["files"]
		if files.is_empty():
			continue
		var card: Dictionary = src["card"]
		if set_name == "flats":
			var fl: Array = []  # Heatherwick apartments and schools use the legacy plot cards.
			var fl_tone := PackedStringArray()
			for f in files:
				var sm := _house(str(f), card)
				if sm != null:
					fl.append(sm)
					fl_tone.append("")
					meshes_made += 1
			if fl.is_empty():
				continue
			lib.near[tname] = fl[0]
			lib.lod_variants[tname] = fl
			var ff := PackedInt32Array()
			ff.resize(fl.size())
			ff.fill(-1)
			vox_finish[tname] = ff
			vox_styled[tname] = ff
			vox_tone[tname] = fl_tone
			vox_church[tname] = fl_tone
			vox_types[tname] = CELL_ROW
			swapped += 1
			continue
		var ms: Array = []
		var fams := PackedInt32Array()
		var fams_st := PackedInt32Array()
		var tones := PackedStringArray()
		var chs := PackedStringArray()
		for f in files:
			var m := _house(str(f), card)
			if m != null:
				ms.append(m)
				fams.append(-1 if set_name in ["shop", "pub"] else finish_of(str(f)))
				var sv = styles.get(str(f).get_base_dir().get_file() + "/" + str(f).get_file())
				var sty: Dictionary = sv if typeof(sv) == TYPE_DICTIONARY else {}
				fams_st.append(-1 if set_name in ["shop", "pub"] else finish_of(str(f), sty))
				tones.append(str(sty.get("tone", "")) if fams_st[-1] == FIN_STONE else "")
				chs.append(str(sty.get("church", "")))
				meshes_made += 1
		if ms.is_empty():
			continue
		lib.lod_variants[tname] = ms
		lib.near[tname] = ms[0]
		vox_finish[tname] = fams
		vox_styled[tname] = fams_st
		vox_tone[tname] = tones
		vox_church[tname] = chs
		vox_types[tname] = CELL_ROW if set_name in ["terrace", "cottage_row"] else CELL_HOUSE
		swapped += 1
	lib.set_meta("voxel_types", vox_types)
	# Farmyards (owner: "Now do farm buildings. Again several varieties"): assets/models_voxel/farm F1-F5, 26 x 18 m plots
	# centred on their middle, front +Z; furniture.gd _build_farmsteads deals one per farm.
	var farms: Array = []
	var farm_tags := PackedStringArray()     # (V-011) parallel to farms: styles.json "farm" (stone, timber, dutch, modern, brick)
	var fdir := root.path_join("farm")
	if DirAccess.dir_exists_absolute(fdir):
		var ff: Array = []
		for f in DirAccess.get_files_at(fdir):
			if f.to_lower().ends_with(".glb"):
				ff.append(fdir.path_join(f))
		ff.sort()
		for f in ff:
			var m := _house(str(f), {"width": 26.0, "front": 9.0})
			if m != null:
				farms.append(m)
				var fv = styles.get("farm/" + str(f).get_file())
				farm_tags.append(str((fv as Dictionary).get("farm", "")) if typeof(fv) == TYPE_DICTIONARY else "")
	lib.set_meta("voxel_farms", farms)
	lib.set_meta("voxel_farm_tags", farm_tags)
	lib.set_meta("voxel_finish", vox_finish)
	lib.set_meta("voxel_finish_styled", vox_styled)
	lib.set_meta("voxel_tone", vox_tone)
	lib.set_meta("voxel_church", vox_church)
	print("Voxel houses: %d house types from assets/models_voxel (%s), %d meshes, %d ms" % [swapped,
		", ".join(lists.keys().map(func(s): return "%s %d" % [s, (lists[s] as Array).size()])), meshes_made, Time.get_ticks_msec() - t0])

## The finish a model's file name gives (owner: "Make villages or areas have similar styles finishes"):
## 0 red / brown / dark brick (and brick with Tudor or tile hanging), 1 light (render, pebbledash, roughcast,
## whitewash, thatched white), 2 yellow / buff brick, 3 stone. scatter.gd _split_finish deals by area with them.
## `styled` (V-011, British worlds): the model's styles.json entry; its "finish" (red | light | yellow | stone: what the
## model shows, e.g. B2 is buff brick and K3 flint, whatever the name says) wins over the name.
const FIN_RED := 0
const FIN_LIGHT := 1
const FIN_YELLOW := 2
const FIN_STONE := 3
static func finish_of(path: String, styled := {}) -> int:
	var sf := ["red", "light", "yellow", "stone"].find(str(styled.get("finish", "")))
	if sf >= 0:
		return sf
	var n := path.get_file().to_lower()
	for w in ["stone", "grit", "cotswold"]:
		if n.contains(w):
			return FIN_STONE
	for w in ["yellow", "buff"]:
		if n.contains(w):
			return FIN_YELLOW
	for w in ["white", "render", "pebbledash", "roughcast", "cream", "thatch", "lakeland", "flint"]:
		if n.contains(w):
			return FIN_LIGHT
	return FIN_RED

## The plot models of each set under `root` (assets/models_voxel): set name -> paths. "shop" also has the convenience
## stores, "flats" the schools and apartment blocks. apply() and tests/test_water_map.gd share it.
static func model_lists(root: String) -> Dictionary:
	var lists := {}
	for sname in ["terrace", "semi", "detached", "shop", "pub", "cottage", "cottage_row", "bungalow", "church"]:
		lists[sname] = _glbs(root.path_join(sname))
	# Convenience stores (owner: "Schools, coop/Tesco express style shops"): assets/models_voxel/store V1-V3 on the shop
	# plots (the old mini-mart plots, car park in front) beside the village shops, each listed twice so about 1 in 3 shop
	# plots is a store. Schools: assets/models_voxel/school S1-S2 dealt in among the flats (same 22.8 m plot).
	var stores := _glbs(root.path_join("store"), true)
	lists["shop"] = (lists["shop"] as Array) + stores + stores
	if OS.get_cmdline_user_args().has("--test-stores"):     # testing: every shop plot a store (pictures)
		lists["shop"] = stores
	# Contemporary apartment blocks share the existing flats plots.
	lists["flats"] = _glbs(root.path_join("school"), true) + _glbs(root.path_join("apartment"), true, false)
	return lists

static func _glbs(dir: String, check := false, sorted := true) -> Array:
	var files: Array = []
	if check and not DirAccess.dir_exists_absolute(dir):
		return files
	for f in DirAccess.get_files_at(dir):
		if f.to_lower().ends_with(".glb"):
			files.append(dir.path_join(f))
	if sorted:
		files.sort()
	return files

## What stands in for a builder house type ("house_<kind>:<folder>"): {"set": the voxel set (or "garage", "flats"),
## "files": its plot models (none: the type keeps its kit model), "card": the kit card its plots are fitted to}.
## `first_folder`: the folder to read the card from when the type has none. `assets` as _card.
static func plot_sources(tname: String, lists: Dictionary, first_folder := "", assets := "") -> Dictionary:
	var slot := tname.get_slice(":", 0)
	var folder := tname.get_slice(":", 1) if tname.contains(":") else ""
	var kind := slot.substr(6)
	var set_name := kind
	if kind == "cottage":
		set_name = "cottage_row" if folder.contains("row") else "cottage"
	var files: Array = []
	if kind == "flats":
		files = lists.get("flats", [])
	elif SETS.has(set_name):
		files = lists.get(SETS[set_name], [])
	var card := {}
	if not files.is_empty():
		card = _card(slot, folder if folder != "" else first_folder, assets)
	return {"set": set_name, "files": files, "card": card}

## How _house fits a plot model (its box `ab`) to a kit card: Vector2(uniform scale, z shift). The front edge of the plot
## goes on z = card front (the back of the pavement), centred in x, shrunk (to 75% at most) where the plot is wider than
## the house (+ garage space) it stands for.
static func plot_fit(ab: AABB, card: Dictionary) -> Vector2:
	var want_w := float(card.get("width", 0.0))
	if bool(card.get("garage", false)):
		want_w += GARAGE_ROOM
	var want := want_w if want_w > 0.0 else ab.size.x
	var s := clampf(want / ab.size.x, 0.75, 1.0)
	return Vector2(s, float(card.get("front", 0.0)) - s * (ab.position.z + ab.size.z))

## The ground a plot made by _house covers in the house frame (x across; z: from the back of the plot to its front edge,
## the back of the pavement). Rect2 position = (x0, z0). tests/test_water_map.gd keeps houses out of the water with it.
static func plot_rect(ab: AABB, card: Dictionary) -> Rect2:
	var f := plot_fit(ab, card)
	return Rect2(f.x * ab.position.x, f.x * ab.position.z + f.y, f.x * ab.size.x, f.x * ab.size.z)

static func _first_folder(lib: MeshLib, slot: String) -> String:
	for k in lib.lod_variants.keys():
		if str(k).begins_with(slot + ":"):
			return str(k).get_slice(":", 1)
	return ""

## The kit card (house.json) of a house type's model: assets/models_hd2d first, then assets/models. `assets`: the assets
## folder ("" = Settings.assets_dir(); tests have no Settings).
static func _card(slot: String, folder: String, assets := "") -> Dictionary:
	if assets == "":
		assets = Settings.assets_dir()
	for root in [assets.path_join("models_hd2d"), assets.path_join("models")]:
		var p: String = root.path_join(slot).path_join(folder).path_join("house.json")
		if FileAccess.file_exists(p):
			var c = JSON.parse_string(FileAccess.get_file_as_string(p))
			if typeof(c) == TYPE_DICTIONARY:
				return c
	return {}

## A plot model in the house frame: front edge of the plot on z = card front (the back of the pavement),
## centred in x, shrunk uniformly where the plot is wider than the house (+ garage space) it stands for.
static func _house(path: String, card: Dictionary) -> ArrayMesh:
	var want_w := float(card.get("width", 0.0))
	if bool(card.get("garage", false)):
		want_w += GARAGE_ROOM
	var front := float(card.get("front", 0.0))
	var key := "%s|%.2f|%.2f" % [path, want_w, front]
	if _cache.has(key):
		return _cache[key]
	var cdir := Settings.cache_dir().path_join("voxel")
	DirAccess.make_dir_recursive_absolute(cdir)
	var stamp := str(FileAccess.get_modified_time(path))
	var base := path.get_file().get_basename()
	var cfile := cdir.path_join("%s_%s_w%d_f%d_v%d.res" % [base, stamp, int(want_w * 100.0), int(front * 100.0), (CACHE_V + 100) if Settings.lite else CACHE_V])
	var day_png := cdir.path_join("%s_%s_v%d_day.png" % [base, stamp, PNG_V])
	var glow_png := cdir.path_join("%s_%s_v%d_glow.png" % [base, stamp, PNG_V])
	var m: ArrayMesh = null
	var shmat: ShaderMaterial = null
	if FileAccess.file_exists(cfile):
		m = ResourceLoader.load(cfile, "", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh
	if FileAccess.file_exists(day_png) and FileAccess.file_exists(glow_png):
		shmat = _load_cached_material(path, day_png, glow_png)
	if m == null or shmat == null:
		var src := CustomModels._read_mesh(path)
		if src == null:
			push_warning("Voxel houses: could not read " + path)
			_cache[key] = null
			return null
		var info := _build_material_for_path(path, src, day_png, glow_png)
		shmat = info["mat"] as ShaderMaterial
		if m == null:
			var fit := plot_fit(src.get_aabb(), card)
			m = _lod_mesh(src, Transform3D(Basis.from_scale(Vector3(fit.x, fit.x, fit.x)), Vector3(0.0, 0.0, fit.y)), info["cell_kinds"], shmat != null)
			ResourceSaver.save(m, cfile)
	if shmat != null and m.get_surface_count() > 0:
		m.surface_set_material(0, shmat)
	for si in m.get_surface_count():
		if m.surface_get_name(si) == "xmas_lights":
			m.surface_set_material(si, _get_xmas_mat())
			continue
		var mat := m.surface_get_material(si) as BaseMaterial3D
		if mat != null:
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m

static func _get_xmas_mat() -> ShaderMaterial:
	if _xmas_mat == null:
		_xmas_mat = ShaderMaterial.new()
		_xmas_mat.shader = XMAS_LIGHTS_SHADER
	return _xmas_mat

static func _load_cached_material(path: String, day_png: String, glow_png: String) -> ShaderMaterial:
	if _mat_cache.has(path):
		return (_mat_cache[path] as Dictionary).get("mat") as ShaderMaterial
	var day_img := Image.load_from_file(day_png)
	var glow_img := Image.load_from_file(glow_png)
	if day_img == null or glow_img == null:
		return null
	day_img.generate_mipmaps()
	glow_img.generate_mipmaps()
	var shmat := ShaderMaterial.new()
	shmat.shader = VOXEL_SHADER
	shmat.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(day_img))
	shmat.set_shader_parameter("glow_tex", ImageTexture.create_from_image(glow_img))
	_mat_cache[path] = {"mat": shmat, "cell_kinds": {}}
	return shmat

static func _build_material_for_path(path: String, src: ArrayMesh, day_png: String, glow_png: String) -> Dictionary:
	if _mat_cache.has(path) and not ((_mat_cache[path] as Dictionary).get("cell_kinds", {}) as Dictionary).is_empty():
		return _mat_cache[path]
	var src_mat := src.surface_get_material(0) if src.get_surface_count() > 0 else null
	var prep := _prepare_window_material(src_mat, day_png, glow_png)
	_mat_cache[path] = prep
	return prep

## The model moved into place, with levels of detail made by Godot's mesh simplifier (picked by distance on screen).
static func _lod_mesh(src: ArrayMesh, t: Transform3D, cell_kinds: Dictionary, strip_mat0: bool) -> ArrayMesh:
	var im := ImporterMesh.new()
	var nb := t.basis.inverse().transposed()
	var xmas_arr: Array = []
	for si in src.get_surface_count():
		var arr := src.surface_get_arrays(si)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for i in v.size():
			v[i] = t * v[i]
		arr[Mesh.ARRAY_VERTEX] = v
		if arr[Mesh.ARRAY_NORMAL] != null:
			var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			for i in n.size():
				n[i] = (nb * n[i]).normalized()
			arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_TANGENT] = null
		if si == 0 and not cell_kinds.is_empty() and arr[Mesh.ARRAY_TEX_UV] != null:
			arr[Mesh.ARRAY_TEX_UV2] = _assign_window_uv2(v, arr[Mesh.ARRAY_TEX_UV], arr[Mesh.ARRAY_INDEX], cell_kinds)
		if si == 0 and arr[Mesh.ARRAY_NORMAL] != null:
			xmas_arr = _build_xmas_lights_arrays(v, arr[Mesh.ARRAY_NORMAL], arr[Mesh.ARRAY_INDEX])
		var out_mat: Material = null if (si == 0 and strip_mat0) else src.surface_get_material(si)
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, out_mat)
	im.generate_lods(25.0, 60.0, [])
	var model := im.get_mesh()
	if not Settings.lite:
		model.shadow_mesh = _shadow_mesh(im)
	if not xmas_arr.is_empty():
		var xi := model.get_surface_count()
		model.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, xmas_arr)
		model.surface_set_name(xi, "xmas_lights")
		model.surface_set_material(xi, _get_xmas_mat())
		if model.shadow_mesh != null:
			# Godot 4 requires shadow_mesh to have the same surface count as model; add a zero-area dummy surface so bulbs cast no shadow.
			var empty_arr := []
			empty_arr.resize(Mesh.ARRAY_MAX)
			empty_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
			empty_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
			model.shadow_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, empty_arr)
	return model

## Build a lightweight 3D pixel-bulb surface strung strictly along the house's exact front roofline eaves
## and porch canopy edges (interpolated directly along real horizontal roof edges so bulbs span entire
## greedy-meshed terraces cleanly and can never float above roofs).
static func _build_xmas_lights_arrays(v: PackedVector3Array, n: PackedVector3Array, idx) -> Array:
	var tri_count: int = (idx.size() / 3) if idx != null else (v.size() / 3)
	if tri_count == 0:
		return []
	var max_y := 0.0
	var min_x := 1e9
	var max_x := -1e9
	for p in v:
		if p.y >= 2.2:
			max_y = maxf(max_y, p.y)
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
	if max_y < 3.0 or (max_x - min_x) < 2.0:
		return []
	var step_x := 0.30
	var main_min_y := 3.6 if max_y >= 5.8 else 2.30
	var main_max_y := max_y - 0.45
	# Sample every horizontal edge of every upward-facing roof triangle across ALL X bins it spans.
	# Each entry stores an exact coupled Vector2(y, z) point directly on a real roof edge!
	var tier0 := {}  # bin -> Vector2(eave_y, front_z)
	var tier1 := {}  # bin -> Vector2(porch_y, front_z)
	for t in tri_count:
		var i0: int = idx[t * 3] if idx != null else t * 3
		var i1: int = idx[t * 3 + 1] if idx != null else t * 3 + 1
		var i2: int = idx[t * 3 + 2] if idx != null else t * 3 + 2
		var ny := (n[i0].y + n[i1].y + n[i2].y) / 3.0
		if ny < 0.45:
			continue
		var pts := [v[i0], v[i1], v[i2]]
		for e in 3:
			var a: Vector3 = pts[e]
			var b: Vector3 = pts[(e + 1) % 3]
			if absf(a.y - b.y) > 0.18:
				continue
			var ey := 0.5 * (a.y + b.y)
			if ey < 2.25 or ey > main_max_y:
				continue
			var dx := absf(b.x - a.x)
			if dx < 0.12:
				continue
			var bx0 := int(floor(minf(a.x, b.x) / step_x))
			var bx1 := int(floor(maxf(a.x, b.x) / step_x))
			for bx in range(bx0, bx1 + 1):
				var px := (float(bx) + 0.5) * step_x
				var u := clampf((px - a.x) / (b.x - a.x), 0.0, 1.0)
				var py := lerpf(a.y, b.y, u)
				var pz := lerpf(a.z, b.z, u)
				if py >= main_min_y:
					if not tier0.has(bx):
						tier0[bx] = Vector2(py, pz)
					else:
						var cur: Vector2 = tier0[bx]
						# Prefer frontmost roof edge (largest Z); break ties by lowest eave height
						if pz > cur.y + 0.06 or (absf(pz - cur.y) <= 0.06 and py < cur.x):
							tier0[bx] = Vector2(py, pz)
				elif py <= 3.55:
					if not tier1.has(bx):
						tier1[bx] = Vector2(py, pz)
					else:
						var cur1: Vector2 = tier1[bx]
						if pz > cur1.y + 0.06 or (absf(pz - cur1.y) <= 0.06 and py < cur1.x):
							tier1[bx] = Vector2(py, pz)
	if tier0.size() < 4:
		return []
	# Find the front eave line reference Z and Y (75th-percentile frontmost Z, median Y among front bins)
	var zs: Array = []
	for k in tier0.keys():
		zs.append((tier0[k] as Vector2).y)
	zs.sort()
	var front_z: float = zs[int(zs.size() * 0.75)]
	var ys: Array = []
	for k in tier0.keys():
		var pt: Vector2 = tier0[k]
		if pt.y >= front_z - 0.8:
			ys.append(pt.x)
	if ys.is_empty():
		return []
	ys.sort()
	var eave_y_ref: float = ys[int(ys.size() * 0.5)]
	var bv := PackedVector3Array()
	var bn := PackedVector3Array()
	var bc := PackedColorArray()
	var bi := PackedInt32Array()
	var bulb_idx := 0
	var keys0: Array = tier0.keys()
	keys0.sort()
	for k in keys0:
		var pt: Vector2 = tier0[k]
		# Keep only true front eave line (exclude chimneys/upper roof steps & rear extensions)
		if pt.y < front_z - 1.2 or absf(pt.x - eave_y_ref) > 1.1:
			continue
		if not tier0.has(int(k) - 1) and not tier0.has(int(k) + 1):
			continue
		var px := (float(int(k)) + 0.5) * step_x
		var sag := 0.055 * absf(sin(px * 1.65))
		var pos := Vector3(px, pt.x - 0.05 - sag, pt.y + 0.09)
		_append_bulb_box(bv, bn, bc, bi, pos, 0.058, bulb_idx, 0.0)
		bulb_idx += 1
	var keys1: Array = tier1.keys()
	keys1.sort()
	for k in keys1:
		var pt1: Vector2 = tier1[k]
		if pt1.y < front_z + 0.10:
			continue
		if not tier1.has(int(k) - 1) and not tier1.has(int(k) + 1):
			continue
		var px1 := (float(int(k)) + 0.5) * step_x
		var sag1 := 0.04 * absf(sin(px1 * 2.0))
		var pos1 := Vector3(px1, pt1.x - 0.045 - sag1, pt1.y + 0.085)
		_append_bulb_box(bv, bn, bc, bi, pos1, 0.052, bulb_idx, 1.0)
		bulb_idx += 1
	if bv.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = bv
	arr[Mesh.ARRAY_NORMAL] = bn
	arr[Mesh.ARRAY_COLOR] = bc
	arr[Mesh.ARRAY_INDEX] = bi
	return arr

static func _append_bulb_box(bv: PackedVector3Array, bn: PackedVector3Array, bc: PackedColorArray, bi: PackedInt32Array, c: Vector3, hs: float, id: int, tier: float) -> void:
	var col := Color(float(id % 256) / 255.0, tier, fposmod(sin(float(id) * 12.9898 + 3.1) * 43758.5453, 1.0), 1.0)
	var faces := [
		[Vector3(0, 0, 1),  Vector3(-hs, -hs, hs),  Vector3(hs, -hs, hs),  Vector3(hs, hs, hs),  Vector3(-hs, hs, hs)],
		[Vector3(0, 0, -1), Vector3(hs, -hs, -hs),  Vector3(-hs, -hs, -hs), Vector3(-hs, hs, -hs), Vector3(hs, hs, -hs)],
		[Vector3(1, 0, 0),  Vector3(hs, -hs, hs),   Vector3(hs, -hs, -hs), Vector3(hs, hs, -hs), Vector3(hs, hs, hs)],
		[Vector3(-1, 0, 0), Vector3(-hs, -hs, -hs), Vector3(-hs, -hs, hs), Vector3(-hs, hs, hs), Vector3(-hs, hs, -hs)],
		[Vector3(0, 1, 0),  Vector3(-hs, hs, hs),   Vector3(hs, hs, hs),   Vector3(hs, hs, -hs), Vector3(-hs, hs, -hs)],
		[Vector3(0, -1, 0), Vector3(-hs, -hs, -hs), Vector3(hs, -hs, -hs), Vector3(hs, -hs, hs), Vector3(-hs, -hs, hs)],
	]
	for f in faces:
		var base := bv.size()
		var nrm: Vector3 = f[0]
		for k in range(1, 5):
			bv.append(c + (f[k] as Vector3))
			bn.append(nrm)
			bc.append(col)
		bi.append(base); bi.append(base + 1); bi.append(base + 2)
		bi.append(base); bi.append(base + 2); bi.append(base + 3)

static func _to_rgba8(tex: Texture2D) -> Image:
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null:
		return null
	img = img.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img

## Grab the pack's canonical 32x32 dark reflective window sprite and 32x32 lit glow mask once lazily.
static func _ensure_canon_sprites() -> void:
	if _canon_loaded:
		return
	_canon_loaded = true
	var ref_path := Settings.assets_dir().path_join("models_voxel/semi/01_Red_Brick_Classic.glb")
	if not FileAccess.file_exists(ref_path):
		return
	var ref_mesh := CustomModels._read_mesh(ref_path)
	if ref_mesh == null or ref_mesh.get_surface_count() == 0:
		return
	var smat := ref_mesh.surface_get_material(0) as StandardMaterial3D
	if smat == null:
		return
	var alb := _to_rgba8(smat.albedo_texture)
	var em := _to_rgba8(smat.emission_texture)
	if alb == null or em == null or alb.get_width() != 1280 or alb.get_height() != 1280:
		return
	var cls := _classify_atlas(alb, em)
	for entry in cls["dark_wins"]:
		if bool(entry["framed"]):
			_canon_dark_win = alb.get_region(Rect2i(int(entry["x"]), int(entry["y"]), 32, 32))
			break
	if not (cls["lit_wins"] as Array).is_empty():
		var lw: Dictionary = cls["lit_wins"][0]
		_canon_lit_glow = em.get_region(Rect2i(int(lw["x"]), int(lw["y"]), 32, 32))

## Inspect the 8x8 (160x160) atlas cells of a voxel building to classify every window, door, lantern, and shopfront.
static func _classify_atlas(alb: Image, em: Image) -> Dictionary:
	var dark_wins: Array = []
	var lit_wins: Array = []
	var lit_doors: Array = []
	var full_ems: Array = []
	var shops: Array = []
	for r in 8:
		for c in 8:
			var x0 := c * CELL_PX
			var y0 := r * CELL_PX
			var ec := em.get_pixel(x0 + 80, y0 + 80)
			if ec.r + ec.g + ec.b > 0.08:
				full_ems.append({"r": r, "c": c, "x": x0, "y": y0})
				continue
			var cc := alb.get_pixel(x0 + 80, y0 + 80)
			if cc.r + cc.g + cc.b >= 0.03:
				continue
			var c00 := alb.get_pixel(x0 + 2, y0 + 2)
			var c88 := alb.get_pixel(x0 + 8, y0 + 8)
			if c00.r + c00.g + c00.b + c88.r + c88.g + c88.b < 0.05:
				continue
			var top_glow := 0
			var bot_glow := 0
			var far_glow := 0
			var far_pix := 0
			var blue_pix := 0
			for yy in range(0, 60, 2):
				for xx in range(0, 60, 2):
					var cp := alb.get_pixel(x0 + xx, y0 + yy)
					var ep := em.get_pixel(x0 + xx, y0 + yy)
					var is_c := cp.r + cp.g + cp.b > 0.04
					var is_e := ep.r + ep.g + ep.b > 0.08
					if xx >= 34 or yy >= 34:
						if is_c:
							far_pix += 1
						if is_e:
							far_glow += 1
					else:
						if is_e:
							if yy < 16:
								top_glow += 1
							else:
								bot_glow += 1
						if is_c and cp.b > cp.r + 0.047 and cp.b > 0.29:
							blue_pix += 1
			if far_glow > 5:
				shops.append({"r": r, "c": c, "x": x0, "y": y0})
			elif top_glow >= 25 and bot_glow >= 15:
				lit_wins.append({"r": r, "c": c, "x": x0, "y": y0})
			elif top_glow + bot_glow >= 4:
				lit_doors.append({"r": r, "c": c, "x": x0, "y": y0})
			elif far_pix == 0 and blue_pix >= 20:
				var mid := alb.get_pixel(x0 + 15, y0 + 15)
				dark_wins.append({"r": r, "c": c, "x": x0, "y": y0, "framed": mid.r > mid.b + 0.05})
	return {"dark_wins": dark_wins, "lit_wins": lit_wins, "lit_doors": lit_doors, "full_ems": full_ems, "shops": shops}

## Convert a GLB's always-emissive StandardMaterial3D into our day/night random-window ShaderMaterial.
static func _prepare_window_material(src_mat: Material, day_png: String, glow_png: String) -> Dictionary:
	var smat := src_mat as StandardMaterial3D
	if smat == null or smat.albedo_texture == null or smat.emission_texture == null:
		return {"mat": null, "cell_kinds": {}}
	var alb := _to_rgba8(smat.albedo_texture)
	var em := _to_rgba8(smat.emission_texture)
	if alb == null or em == null or alb.get_width() != 1280 or alb.get_height() != 1280:
		return {"mat": null, "cell_kinds": {}}
	_ensure_canon_sprites()
	var cls := _classify_atlas(alb, em)
	var dark_wins: Array = cls["dark_wins"]
	var lit_wins: Array = cls["lit_wins"]
	var lit_doors: Array = cls["lit_doors"]
	var full_ems: Array = cls["full_ems"]
	var shops: Array = cls["shops"]

	# Prefer this model's own 32x32 dark window & lit glow sprites, falling back to canonical copies.
	var dark_ref: Image = _canon_dark_win
	for dw in dark_wins:
		if bool(dw["framed"]):
			dark_ref = alb.get_region(Rect2i(int(dw["x"]), int(dw["y"]), 32, 32))
			break
	var glow_ref: Image = _canon_lit_glow
	if not lit_wins.is_empty():
		var lw0: Dictionary = lit_wins[0]
		glow_ref = em.get_region(Rect2i(int(lw0["x"]), int(lw0["y"]), 32, 32))

	var cell_kinds := {}
	# 1. Baked-lit 32x32 windows -> dark reflective blue glass by day, warm 4-pane glow at night.
	for lw in lit_wins:
		var x0 := int(lw["x"])
		var y0 := int(lw["y"])
		if dark_ref != null:
			alb.blit_rect(dark_ref, Rect2i(0, 0, 32, 32), Vector2i(x0, y0))
		cell_kinds[int(lw["r"]) * 8 + int(lw["c"])] = KIND_WIN

	# 2. Originally-dark 32x32 windows -> keep dark glass by day, add warm glow mask so they can light up at night!
	for dw in dark_wins:
		var x0 := int(dw["x"])
		var y0 := int(dw["y"])
		if bool(dw["framed"]) and glow_ref != null:
			em.blit_rect(glow_ref, Rect2i(0, 0, 32, 32), Vector2i(x0, y0))
		else:
			# Frameless modern shop/cafe blue glass pane: warm interior glow across the pane
			em.fill_rect(Rect2i(x0 + 1, y0 + 1, 30, 30), Color(0.82, 0.62, 0.30, 1.0))
		cell_kinds[int(dw["r"]) * 8 + int(dw["c"])] = KIND_WIN

	# 3. Front doors with small lit glass panes -> replace bright yellow glass in daytime albedo with dark reflective glass.
	for ld in lit_doors:
		var x0 := int(ld["x"])
		var y0 := int(ld["y"])
		for yy in 32:
			for xx in 32:
				var ep := em.get_pixel(x0 + xx, y0 + yy)
				if ep.r + ep.g + ep.b > 0.08:
					var streak := ((xx + yy) % 7 == 0)
					alb.set_pixel(x0 + xx, y0 + yy, Color(0.28, 0.38, 0.50, 1.0) if streak else Color(0.10, 0.16, 0.24, 1.0))
		cell_kinds[int(ld["r"]) * 8 + int(ld["c"])] = KIND_DOOR

	# 4. Full 160x160 emissive tiles (porch lanterns / light boxes) -> unlit frosted glass by day, warm lantern at night.
	for fe in full_ems:
		var x0 := int(fe["x"])
		var y0 := int(fe["y"])
		alb.fill_rect(Rect2i(x0, y0, CELL_PX, CELL_PX), Color(0.56, 0.59, 0.62, 1.0))
		cell_kinds[int(fe["r"]) * 8 + int(fe["c"])] = KIND_LAMP

	# 5. Shopfront / pub display windows -> natural shaded interior glass by day, warmly lit at night.
	for sp in shops:
		var x0 := int(sp["x"])
		var y0 := int(sp["y"])
		for yy in 60:
			for xx in 60:
				var ep := em.get_pixel(x0 + xx, y0 + yy)
				if ep.r + ep.g + ep.b > 0.08:
					var cp := alb.get_pixel(x0 + xx, y0 + yy)
					alb.set_pixel(x0 + xx, y0 + yy, Color(cp.r * 0.34, cp.g * 0.40, cp.b * 0.52, 1.0))
		cell_kinds[int(sp["r"]) * 8 + int(sp["c"])] = KIND_SHOP

	alb.save_png(day_png)
	em.save_png(glow_png)
	alb.generate_mipmaps()
	em.generate_mipmaps()
	var shmat := ShaderMaterial.new()
	shmat.shader = VOXEL_SHADER
	shmat.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(alb))
	shmat.set_shader_parameter("glow_tex", ImageTexture.create_from_image(em))
	return {"mat": shmat, "cell_kinds": cell_kinds}

static func _uf_find(parent: PackedInt32Array, x: int) -> int:
	var r := x
	while parent[r] != r:
		r = parent[r]
	var cur := x
	while parent[cur] != r:
		var nxt := parent[cur]
		parent[cur] = r
		cur = nxt
	return r

## Group adjacent window/door/lantern/shopfront triangles into discrete clusters and encode (cluster_id, prob) in UV2.
static func _assign_window_uv2(v: PackedVector3Array, uv: PackedVector2Array, idx, cell_kinds: Dictionary) -> PackedVector2Array:
	var uv2 := PackedVector2Array()
	uv2.resize(v.size())
	uv2.fill(Vector2.ZERO)
	var tri_count: int = (idx.size() / 3) if idx != null else (v.size() / 3)
	var wins: Array = []   # {i0, i1, i2, kind, min_p, max_p}
	for t in tri_count:
		var i0: int = idx[t * 3] if idx != null else t * 3
		var i1: int = idx[t * 3 + 1] if idx != null else t * 3 + 1
		var i2: int = idx[t * 3 + 2] if idx != null else t * 3 + 2
		var u_avg := (uv[i0].x + uv[i1].x + uv[i2].x) / 3.0
		var v_avg := (uv[i0].y + uv[i1].y + uv[i2].y) / 3.0
		var col := clampi(int(floor(u_avg * 8.0)), 0, 7)
		var row := clampi(int(floor(v_avg * 8.0)), 0, 7)
		var kind: int = cell_kinds.get(row * 8 + col, KIND_NONE)
		if kind == KIND_NONE:
			continue
		var p0 := v[i0]
		var p1 := v[i1]
		var p2 := v[i2]
		var mn := Vector3(minf(p0.x, minf(p1.x, p2.x)), minf(p0.y, minf(p1.y, p2.y)), minf(p0.z, minf(p1.z, p2.z)))
		var mx := Vector3(maxf(p0.x, maxf(p1.x, p2.x)), maxf(p0.y, maxf(p1.y, p2.y)), maxf(p0.z, maxf(p1.z, p2.z)))
		wins.append({"i0": i0, "i1": i1, "i2": i2, "kind": kind, "mn": mn, "mx": mx})
	var n := wins.size()
	if n == 0:
		return uv2
	var parent := PackedInt32Array()
	parent.resize(n)
	for i in n:
		parent[i] = i
	# Spatial hash grid (cell = 1.6 m) so clustering stays O(n) even on large apartment blocks.
	var grid := {}
	const GCELL := 1.6
	for i in n:
		var a: Dictionary = wins[i]
		var ak: int = a["kind"]
		var pad_xz := 1.2 if ak == KIND_SHOP else (0.35 if ak == KIND_LAMP else 0.45)
		var pad_y := 0.60 if ak == KIND_SHOP else (0.35 if ak == KIND_LAMP else 0.25)
		var amn: Vector3 = a["mn"]
		var amx: Vector3 = a["mx"]
		var gx0 := floori((amn.x - pad_xz) / GCELL)
		var gx1 := floori((amx.x + pad_xz) / GCELL)
		var gy0 := floori((amn.y - pad_y) / GCELL)
		var gy1 := floori((amx.y + pad_y) / GCELL)
		var gz0 := floori((amn.z - pad_xz) / GCELL)
		var gz1 := floori((amx.z + pad_xz) / GCELL)
		for gx in range(gx0, gx1 + 1):
			for gy in range(gy0, gy1 + 1):
				for gz in range(gz0, gz1 + 1):
					var gk := Vector3i(gx, gy, gz)
					if grid.has(gk):
						var bucket: PackedInt32Array = grid[gk]
						for j in bucket:
							var b: Dictionary = wins[j]
							if int(b["kind"]) != ak:
								continue
							var bmn: Vector3 = b["mn"]
							var bmx: Vector3 = b["mx"]
							if amn.x - pad_xz <= bmx.x and amx.x + pad_xz >= bmn.x \
									and amn.y - pad_y <= bmx.y and amx.y + pad_y >= bmn.y \
									and amn.z - pad_xz <= bmx.z and amx.z + pad_xz >= bmn.z:
								var ra := _uf_find(parent, i)
								var rb := _uf_find(parent, j)
								if ra != rb:
									parent[rb] = ra
		for gx in range(floori(amn.x / GCELL), floori(amx.x / GCELL) + 1):
			for gy in range(floori(amn.y / GCELL), floori(amx.y / GCELL) + 1):
				for gz in range(floori(amn.z / GCELL), floori(amx.z / GCELL) + 1):
					var ck := Vector3i(gx, gy, gz)
					if not grid.has(ck):
						grid[ck] = PackedInt32Array([i])
					else:
						var bk: PackedInt32Array = grid[ck]
						bk.append(i)
						grid[ck] = bk
	var root_to_id := {}
	var next_id := 1
	for i in n:
		var r := _uf_find(parent, i)
		if not root_to_id.has(r):
			root_to_id[r] = next_id
			next_id += 1
		var cid := float(root_to_id[r])
		var k: int = wins[i]["kind"]
		var prob := 0.45 if k == KIND_WIN else (0.45 if k == KIND_DOOR else (0.62 if k == KIND_LAMP else 0.80))
		var val := Vector2(cid, prob)
		uv2[int(wins[i]["i0"])] = val
		uv2[int(wins[i]["i1"])] = val
		uv2[int(wins[i]["i2"])] = val
	return uv2

static func _shadow_indices(indices: PackedInt32Array, lookup: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(indices.size())
	for i in indices.size():
		out[i] = lookup[indices[i]]
	return out

## Weld seams created by UVs and normals only in the depth mesh. Preserve each
## surface, triangle winding and LOD so the shadow follows the visible geometry.
static func _shadow_mesh(mesh: ImporterMesh) -> ArrayMesh:
	var proxy := ArrayMesh.new()
	for si in mesh.get_surface_count():
		var arrays := mesh.get_surface_arrays(si)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var lookup := PackedInt32Array()
		var unique := PackedVector3Array()
		var seen := {}
		for p in v:
			if not seen.has(p):
				seen[p] = unique.size()
				unique.append(p)
			lookup.append(seen[p])
		var result := []
		result.resize(Mesh.ARRAY_MAX)
		result[Mesh.ARRAY_VERTEX] = unique
		if arrays[Mesh.ARRAY_INDEX] != null:
			result[Mesh.ARRAY_INDEX] = _shadow_indices(arrays[Mesh.ARRAY_INDEX], lookup)
		else:
			result[Mesh.ARRAY_INDEX] = lookup
		var lods := {}
		for level in mesh.get_surface_lod_count(si):
			var edge := mesh.get_surface_lod_size(si, level)
			lods[edge] = _shadow_indices(mesh.get_surface_lod_indices(si, level), lookup)
		proxy.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, result, [], lods)
	return proxy

static func _nothing() -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

