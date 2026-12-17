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

const SETS := {
	"terrace": "terrace", "cottage_row": "cottage_row", "cottage": "cottage", "semi": "semi", "detached": "detached", "bungalow": "bungalow", "church": "church",
	"shop": "shop", "pub": "pub",
}
const CELL_ROW := 60.0
const CELL_HOUSE := 14.0
const CACHE_V := 3  # Includes a position-only shadow mesh with matching LODs.

static var _cache := {}

static func apply(lib: MeshLib) -> void:
	if OS.get_cmdline_user_args().has("--no-voxel-houses"):
		return
	var root := Settings.assets_dir().path_join("models_voxel")
	if not DirAccess.dir_exists_absolute(root):
		return
	var t0 := Time.get_ticks_msec()
	var lists := {}
	for sname in ["terrace", "semi", "detached", "shop", "pub", "cottage", "cottage_row", "bungalow", "church"]:
		var files: Array = []
		var dir := root.path_join(sname)
		for f in DirAccess.get_files_at(dir):
			if f.to_lower().ends_with(".glb"):
				files.append(dir.path_join(f))
		files.sort()
		lists[sname] = files
	# Convenience stores (owner: "Schools, coop/Tesco express style shops"): assets/models_voxel/store V1-V3 on the shop
	# plots (the old mini-mart plots, car park in front) beside the village shops, each listed twice so about 1 in 3 shop
	# plots is a store. Schools: assets/models_voxel/school S1-S2 dealt in among the flats (same 22.8 m plot).
	var stores: Array = []
	var sdir := root.path_join("store")
	if DirAccess.dir_exists_absolute(sdir):
		for f in DirAccess.get_files_at(sdir):
			if f.to_lower().ends_with(".glb"):
				stores.append(sdir.path_join(f))
		stores.sort()
	lists["shop"] = (lists.get("shop", []) as Array) + stores + stores
	if OS.get_cmdline_user_args().has("--test-stores"):     # testing: every shop plot a store (pictures)
		lists["shop"] = stores
	var schools: Array = []
	var cdir2 := root.path_join("school")
	if DirAccess.dir_exists_absolute(cdir2):
		for f in DirAccess.get_files_at(cdir2):
			if f.to_lower().ends_with(".glb"):
				schools.append(cdir2.path_join(f))
		schools.sort()
	# Contemporary apartment blocks share the existing flats plots.
	var apartment_dir := root.path_join("apartment")
	if DirAccess.dir_exists_absolute(apartment_dir):
		for filename in DirAccess.get_files_at(apartment_dir):
			if filename.to_lower().ends_with(".glb"):
				schools.append(apartment_dir.path_join(filename))
	var vox_types := {}
	var vox_finish := {}
	var swapped := 0
	var meshes_made := 0
	var keys: Array = lib.lod_variants.keys()
	keys.sort()
	for k in keys:
		var tname := str(k)
		if not tname.begins_with("house_"):
			continue
		var slot := tname.get_slice(":", 0)
		var folder := tname.get_slice(":", 1) if tname.contains(":") else ""
		var kind := slot.substr(6)
		if kind == "garage":
			var none := _nothing()
			lib.lod_variants[tname] = [none]
			lib.near[tname] = none
			continue
		var set_name := kind
		if kind == "cottage":
			set_name = "cottage_row" if folder.contains("row") else "cottage"
		if kind == "flats":
			if schools.is_empty():
				continue
			if folder == "":
				folder = _first_folder(lib, slot)
			var fcard := _card(slot, folder)
			var fl: Array = []  # Heatherwick apartments and schools use the legacy plot cards.
			for f in schools:
				var sm := _house(str(f), fcard)
				if sm != null:
					fl.append(sm)
					meshes_made += 1
			if fl.is_empty():
				continue
			lib.near[tname] = fl[0]
			lib.lod_variants[tname] = fl
			var ff := PackedInt32Array()
			ff.resize(fl.size())
			ff.fill(-1)
			vox_finish[tname] = ff
			vox_types[tname] = CELL_ROW
			swapped += 1
			continue
		if not SETS.has(set_name):
			continue
		var files: Array = lists.get(SETS[set_name], [])
		if files.is_empty():
			continue
		if folder == "":
			folder = _first_folder(lib, slot)
		var card := _card(slot, folder)
		var ms: Array = []
		var fams := PackedInt32Array()
		for f in files:
			var m := _house(str(f), card)
			if m != null:
				ms.append(m)
				fams.append(-1 if set_name in ["shop", "pub"] else finish_of(str(f)))
				meshes_made += 1
		if ms.is_empty():
			continue
		lib.lod_variants[tname] = ms
		lib.near[tname] = ms[0]
		vox_finish[tname] = fams
		vox_types[tname] = CELL_ROW if set_name in ["terrace", "cottage_row"] else CELL_HOUSE
		swapped += 1
	lib.set_meta("voxel_types", vox_types)
	# Farmyards (owner: "Now do farm buildings. Again several varieties"): assets/models_voxel/farm F1-F5, 26 x 18 m plots
	# centred on their middle, front +Z; furniture.gd _build_farmsteads deals one per farm.
	var farms: Array = []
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
	lib.set_meta("voxel_farms", farms)
	lib.set_meta("voxel_finish", vox_finish)
	print("Voxel houses: %d house types from assets/models_voxel (%s), %d meshes, %d ms" % [swapped,
		", ".join(lists.keys().map(func(s): return "%s %d" % [s, (lists[s] as Array).size()])), meshes_made, Time.get_ticks_msec() - t0])

## The finish a model's file name gives (owner: "Make villages or areas have similar styles finishes"):
## 0 red / brown / dark brick (and brick with Tudor or tile hanging), 1 light (render, pebbledash, roughcast,
## whitewash, thatched white), 2 yellow / buff brick, 3 stone. scatter.gd _split_finish deals by area with them.
const FIN_RED := 0
const FIN_LIGHT := 1
const FIN_YELLOW := 2
const FIN_STONE := 3
static func finish_of(path: String) -> int:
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

static func _first_folder(lib: MeshLib, slot: String) -> String:
	for k in lib.lod_variants.keys():
		if str(k).begins_with(slot + ":"):
			return str(k).get_slice(":", 1)
	return ""

static func _card(slot: String, folder: String) -> Dictionary:
	for root in [Settings.assets_dir().path_join("models_hd2d"), Settings.assets_dir().path_join("models")]:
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
		want_w += 3.7
	var front := float(card.get("front", 0.0))
	var key := "%s|%.2f|%.2f" % [path, want_w, front]
	if _cache.has(key):
		return _cache[key]
	var cdir := Settings.cache_dir().path_join("voxel")
	DirAccess.make_dir_recursive_absolute(cdir)
	var stamp := str(FileAccess.get_modified_time(path))
	var cfile := cdir.path_join("%s_%s_w%d_f%d_v%d.res" % [path.get_file().get_basename(), stamp, int(want_w * 100.0), int(front * 100.0), 2 if Settings.lite else CACHE_V])
	var m: ArrayMesh = null
	if FileAccess.file_exists(cfile):
		m = ResourceLoader.load(cfile, "", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh
	if m == null:
		var src := CustomModels._read_mesh(path)
		if src == null:
			push_warning("Voxel houses: could not read " + path)
			_cache[key] = null
			return null
		var ab := src.get_aabb()
		var want := want_w if want_w > 0.0 else ab.size.x
		var s := clampf(want / ab.size.x, 0.75, 1.0)
		var z := front - s * (ab.position.z + ab.size.z)
		m = _lod_mesh(src, Transform3D(Basis.from_scale(Vector3(s, s, s)), Vector3(0.0, 0.0, z)))
		ResourceSaver.save(m, cfile)
	for si in m.get_surface_count():
		var mat := m.surface_get_material(si) as BaseMaterial3D
		if mat != null:
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m

## The model moved into place, with levels of detail made by Godot's mesh simplifier (picked by distance on screen).
static func _lod_mesh(src: ArrayMesh, t: Transform3D) -> ArrayMesh:
	var im := ImporterMesh.new()
	var nb := t.basis.inverse().transposed()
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
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, src.surface_get_material(si))
	im.generate_lods(25.0, 60.0, [])
	var model := im.get_mesh()
	if not Settings.lite:
		model.shadow_mesh = _shadow_mesh(im)
	return model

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

