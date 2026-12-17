extends RefCounted
## HD-2D: trees and bushes as pixel sprites (owner, 28 Nov 2026: Octopath-style 2.5D).
## At load every tree / bush model is drawn once, from the side, into a small picture (PX_H pixels
## per unit of model height, lit from the upper left like a painted sprite) in a little studio of
## its own; the model is then replaced in the MeshLib by a quad carrying that picture, which
## shaders/sprite_tree.gdshader turns to face the camera. Scatter places and draws them exactly as
## it did the models (a few triangles a tree instead of thousands).
## Second round (29 Nov 2026, review R1): the picture is mipmapped too (the shader reads a bush, whose picture
## is finer than the scene's art texel, as each art texel's average); the quad has rows of vertices, so the
## shadow pass can push it back along the sun's rays further up than at its foot (no self-shadow, same ground
## shadow); bushes are marked for their crown ramp and blossom clusters.
## Test switches: --no-tree-fade (plants near the camera / in front of the rider are not dissolved),
## --bush-classic (bushes as before: the picture's own fine grid, 8 steps, speckled blossom),
## --no-sprite-push (no shadow-pass push: the old half-shadowed sprites), --tree-dump=<dir> (saves every
## picture as <dir>/<n>_tree|bush_<w>x<h>.png, to tune the shader's bush path offline).
## Seasons (owner, 5 Dec 2026: "make all elements have seasonal effect"): a broadleaf model (its leaves change with the
## season: scan.gdshader season_kind 1, models.gd) is drawn at each of SEASON_SHOTS into one strip of panels - spring
## (fresh green, blossom on some) | summer | autumn colour | late autumn (half bare) | winter (bare) - and
## sprite_tree.gdshader picks the panel by the date, each tree a few days apart. Every other picture is taken at summer.
## Each model is drawn at its own spot in the studio, so scan.gdshader's per-tree choices (blossom or not, which autumn
## colour) differ between models. Low power mode (summer only): one picture.
## PixelLab conifers (5 Dec 2026, owner: "Christmas tree farm field. Conifer forest biome"): with
## assets/textures_hd2d/trees/trees.json (tools/pixel_props/tree_sprites.py) the builder's conifer types are drawn from
## PixelLab pictures instead of the old 3D conifer models (tree_conifer_0 = Sitka / Norway spruce, tree_conifer_1 = Scots
## pine / larch; a larch's picture is a summer | autumn | winter strip the shader picks from by the season); every
## picture is also kept in `pixel_trees` for hd_forestry.gd (plantations, the Christmas tree farm).
## 6 Dec 2026 (owner: they don't match the other trees): OFF by default; the old pictures are back for the builder's conifers
## AND the plantations (`plant_species`); PixelLab only on the Christmas tree farm. --pixel-conifers = the PixelLab ones.

const PX_H := 160.0          # pixels per unit of model height (tree models are 1 unit tall)
const PX_MAX := 512
const SHADER := preload("res://shaders/sprite_tree.gdshader")
const ROWS := [0.0, 0.06, 0.15, 0.3, 0.55, 1.0]   # vertex rows up the quad (fractions of its height)
const SEASON_SHOTS := [0.5, 1.5, 2.5, 2.78, 3.5]  # spring | summer | autumn | late autumn | winter (season units)
const SUMMER := 1.5
static var _n_seasonal := 0      # models drawn in every season (for the log)

## `progress` (optional) is called with (sprites drawn, sprites in all) after each one, for the loading bar.
static func build(host: Node, lib: MeshLib, progress := Callable()) -> void:
	var opts0 := _options()
	var pix := _pixel_conifers(opts0)     # builder conifer type -> [PixelLab sprite meshes] (empty: none / --old-conifers)
	# 1. every model to draw, once each, in the order they were always drawn (each one's studio spot comes from it)
	var jobs: Array = []      # [mesh, is_bush, seasonal]
	var seen := {}
	var want := func(mesh, is_bush: bool, seasonal: bool) -> void:
		if not (mesh is Mesh) or (mesh as Mesh).has_meta("hd_sprite"):
			return
		var key: int = (mesh as Mesh).get_instance_id()
		if seen.has(key):
			return
		seen[key] = true
		jobs.append([mesh, is_bush, seasonal])
	for tname in lib.near.keys():
		if (str(tname).begins_with("tree_") or str(tname) == "bush") and not pix.has(tname):
			want.call(lib.near[tname], str(tname) == "bush", str(tname) != "bush" and _is_seasonal(lib.near[tname]))
	for tname in lib.tree_variants.keys():
		if not pix.has(tname):
			for v in lib.tree_variants[tname]:
				want.call(v["near"], false, _is_seasonal(v["near"]))
	if lib.variant_meshes.has("bush"):
		for bm in lib.variant_meshes["bush"]:
			want.call(bm, true, false)
	# 2. photograph them
	var done := {}        # model mesh id -> its sprite mesh
	var opts := _options()
	await _shoot_all(host, jobs, done, opts, progress)
	RenderingServer.global_shader_parameter_set("season", SUMMER)      # (main._apply_season sets the real one next)
	# 3. the sprites take the models' places
	var got := func(mesh) -> Mesh:
		if not (mesh is Mesh):
			return null
		if (mesh as Mesh).has_meta("hd_sprite"):
			return mesh
		return done.get((mesh as Mesh).get_instance_id(), null)
	for tname in lib.near.keys():
		if (str(tname).begins_with("tree_") or str(tname) == "bush") and not pix.has(tname):
			var sm: Mesh = got.call(lib.near[tname])
			if sm != null:
				lib.near[tname] = sm
				if lib.far.has(tname):
					lib.far[tname] = sm
	for tname in lib.tree_variants.keys():
		if pix.has(tname):
			continue
		for v in lib.tree_variants[tname]:
			var sv: Mesh = got.call(v["near"])
			if sv != null:
				v["near"] = sv
				v["far"] = sv
	if lib.variant_meshes.has("bush"):
		var bl: Array = []
		for bm in lib.variant_meshes["bush"]:
			var sb: Mesh = got.call(bm)
			bl.append(sb if sb != null else bm)
		lib.variant_meshes["bush"] = bl
	plant_species = {}
	var spruce: Array = []
	var pine: Array = []
	for tname in ["tree_conifer_0", "tree_conifer_1"]:
		if pix.has(tname) or not lib.tree_variants.has(tname):
			continue
		for v in lib.tree_variants[tname]:
			var m = v["near"]
			if not (m is Mesh) or not (m as Mesh).has_meta("hd_sprite"):
				continue
			var nm := "old_%d" % (spruce.size() + pine.size())
			pixel_trees[nm] = m
			(pine if str(v.get("name", "")).contains("pine") else spruce).append(nm)
	if spruce.is_empty():
		spruce = pine
	if pine.is_empty():
		pine = spruce
	if not spruce.is_empty():
		plant_species = {"sitka": spruce, "norway": spruce, "youngspruce": spruce, "scots": pine, "larch": pine}
		print("Sprite trees: old conifer pictures for plantations: %d spruce / fir, %d pine" % [spruce.size(), pine.size()])
	for tname in pix:
		var ml: Array = pix[tname]
		lib.near[tname] = ml[0]
		lib.far[tname] = ml[0]
		lib.tree_variants[tname] = ml.map(func(m): return {"near": m, "far": m, "name": "pixellab"})
	if not pix.is_empty():
		print("Sprite trees: PixelLab conifers %s (%d pictures in all)" % [str(pix.keys().map(func(k): return "%s x%d" % [k, (pix[k] as Array).size()])), pixel_trees.size()])
	print("Sprite trees: %d models drawn as pixel sprites, %d of them in %d seasons (art texel %s / m%s%s%s)" % [done.size(), _n_seasonal,
		SEASON_SHOTS.size(), str(opts["ppm"]), "" if opts["fade"] else ", no fade", ", classic bushes" if opts["classic"] else "",
		"" if opts["push"] > 0.0 else ", no shadow push"])

## A model whose leaf surfaces change with the season (models.gd sets scan.gdshader season_kind 1 on broadleaf trees).
static func _is_seasonal(mesh) -> bool:
	if not (mesh is Mesh) or Settings.low():
		return false
	for si in (mesh as Mesh).get_surface_count():
		var sm := (mesh as Mesh).surface_get_material(si) as ShaderMaterial
		if sm == null:
			continue
		var k = sm.get_shader_parameter("season_kind")
		if k is int and k == 1:
			return true
	return false

## Test switches and the art texel (the houses' house_ppm: --house-ppm=N, default 32, as models.gd).
static func _options() -> Dictionary:
	var o := {"ppm": 32.0, "fade": true, "classic": false, "push": 1.25, "dump": "", "old_conifers": true}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--house-ppm="):
			o["ppm"] = clampf(float(a.get_slice("=", 1)), 8.0, 128.0)
		elif a == "--no-tree-fade":
			o["fade"] = false
		elif a == "--bush-classic":
			o["classic"] = true
		elif a == "--no-sprite-push":
			o["push"] = 0.0
		elif a.begins_with("--tree-dump="):
			o["dump"] = a.trim_prefix("--tree-dump=")
		elif a == "--pixel-conifers":
			o["old_conifers"] = false
	return o

## ----------------------------------------------------------------------------------- PixelLab tree pictures
static var pixel_trees := {}        # sprite name ("sitka_0", "fir2m_3", ...) -> its quad mesh (height 1, foot at 0)
static var pixel_species := {}      # species -> [sprite names]
static var _pix_loaded := false
## Plantation species -> [sprite names] of the OLD conifer pictures (the game's own Retro World models drawn as sprites), so
## plantations match the rest of the trees (owner, 6 Dec 2026: "not a fan of the new pine trees, they dont match the trees
## already in game (okay for xmas tree farm)"). Empty with --pixel-conifers: plantations then use the PixelLab pictures.
static var plant_species := {}
const TREE_DIR := "textures_hd2d/trees"
## Which PixelLab species stand in for each builder conifer type.
const PIXEL_CONIFERS := {"tree_conifer_0": ["sitka", "norway"], "tree_conifer_1": ["scots", "larch"]}

## Loads every picture in trees.json once (into pixel_trees); true if there are any.
static func load_pixel_trees(opts := {}) -> bool:
	if _pix_loaded:
		return not pixel_species.is_empty()
	_pix_loaded = true
	var dir := Settings.assets_dir().path_join(TREE_DIR)
	var jp := dir.path_join("trees.json")
	if not FileAccess.file_exists(jp):
		return false
	var j = JSON.parse_string(FileAccess.get_file_as_string(jp))
	if not (j is Dictionary):
		return false
	if opts.is_empty():
		opts = _options()
	var seasonal: Dictionary = j.get("seasonal", {})
	for nm in (j.get("sprites", {}) as Dictionary).keys():
		var panels := int(seasonal.get(nm, 1))
		var img := Image.load_from_file(dir.path_join(("%s_strip.png" if panels > 1 else "%s.png") % nm))
		if img == null or img.is_empty():
			continue
		pixel_trees[nm] = image_sprite(img, opts, panels)
	pixel_species = j.get("species", {})
	return not pixel_species.is_empty()

## Builder conifer type -> [meshes] from the PixelLab pictures ({} when there are none or --old-conifers).
static func _pixel_conifers(opts: Dictionary) -> Dictionary:
	if opts.get("old_conifers", false) or not load_pixel_trees(opts):
		return {}
	var out := {}
	for tname in PIXEL_CONIFERS:
		var ml: Array = []
		for sp in PIXEL_CONIFERS[tname]:
			for nm in pixel_species.get(sp, []):
				if pixel_trees.has(nm):
					ml.append(pixel_trees[nm])
		if not ml.is_empty():
			out[tname] = ml
	return out

## A picture (foot = its bottom row) as a sprite quad 1 unit tall standing on y 0. `panels` > 1: the picture is that many
## same-size panels side by side (a larch's seasons), the quad as wide as one.
static func image_sprite(img: Image, opts: Dictionary, panels := 1) -> Mesh:
	var sz := Vector2i(img.get_width() / maxi(panels, 1), img.get_height())
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	var w := float(sz.x) / float(sz.y) * 0.5
	var m := _quad_mesh(tex, sz, w, 0.0, 1.0, opts, false)
	if panels > 1:
		(m.surface_get_material(0) as ShaderMaterial).set_shader_parameter("panels", float(panels))
	return m

## The studio. Up to POOL models at a time, each in a viewport of its own with its own orthographic camera (one small world
## for all; every model at its own spot, so scan.gdshader's per-tree choices - blossom or not, which autumn colour - differ
## between models), photographed together: once at summer, or at each of SEASON_SHOTS for a seasonal model. (One model at a
## time cost two frames a picture, about a second of loading with the season strips, 5 Dec 2026.)
const POOL := 8
static func _shoot_all(host: Node, jobs: Array, done: Dictionary, opts: Dictionary, progress: Callable) -> void:
	if jobs.is_empty():
		return
	var world := World3D.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0, 0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.50, 0.56, 0.66)
	e.ambient_light_energy = 1.0
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var slots: Array = []     # [viewport, camera, mesh instance]
	for k in mini(POOL, jobs.size()):
		var vp := SubViewport.new()
		vp.world_3d = world
		vp.transparent_bg = true
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		host.add_child(vp)
		var cam := Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.near = 0.1
		cam.far = 50.0
		cam.keep_aspect = Camera3D.KEEP_HEIGHT
		cam.environment = e
		vp.add_child(cam)
		var mi := MeshInstance3D.new()
		vp.add_child(mi)
		if k == 0:
			var sun := DirectionalLight3D.new()
			sun.rotation_degrees = Vector3(-48.0, -38.0, 0.0)     # from the upper left, a little in front
			sun.light_energy = 1.25
			sun.light_color = Color(1.0, 0.96, 0.86)
			vp.add_child(sun)
		slots.append([vp, cam, mi])
	var b := 0
	while b < jobs.size():
		var nb := mini(POOL, jobs.size() - b)
		var fr: Array = []            # per slot: [size in texels, picture height, model box, pictures] or null
		var any_seasonal := false
		for k in nb:
			var job: Array = jobs[b + k]
			var mesh := job[0] as Mesh
			var mi := slots[k][2] as MeshInstance3D
			var ab: AABB = mesh.get_aabb()
			var half := maxf(maxf(absf(ab.position.x), absf(ab.end.x)), maxf(absf(ab.position.z), absf(ab.end.z))) * 1.03
			var h := ab.size.y * 1.03
			if half <= 0.001 or h <= 0.001:
				mi.mesh = null
				fr.append(null)
				continue
			var sz := Vector2i(clampi(int(ceil(2.0 * half * PX_H)), 8, PX_MAX), clampi(int(ceil(h * PX_H)), 8, PX_MAX))
			(slots[k][0] as SubViewport).size = sz
			mi.mesh = mesh
			var off := float(b + k) * 23.7 + 3.1
			mi.position = Vector3(off, 0.0, 0.0)
			var cam := slots[k][1] as Camera3D
			cam.size = h
			cam.position = Vector3(off, ab.position.y + ab.size.y * 0.5, ab.end.z + 6.0)
			fr.append([sz, h, ab, []])
			any_seasonal = any_seasonal or bool(job[2])
		var shots: Array = SEASON_SHOTS if any_seasonal else [SUMMER]
		for sv in shots:
			RenderingServer.global_shader_parameter_set("season", float(sv))
			var on: Array[int] = []
			for k in nb:
				if fr[k] != null and (bool(jobs[b + k][2]) or float(sv) == SUMMER):
					(slots[k][0] as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
					on.append(k)
			if on.is_empty():
				continue
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			for k in on:
				(fr[k][3] as Array).append((slots[k][0] as SubViewport).get_texture().get_image())
		for k in nb:
			if fr[k] != null:
				var job: Array = jobs[b + k]
				done[(job[0] as Mesh).get_instance_id()] = _finish(fr[k][3], fr[k][0], fr[k][1], fr[k][2], opts, bool(job[1]), b + k)
			if progress.is_valid():
				progress.call(b + k + 1, jobs.size())
		b += nb
	for s in slots:
		(s[0] as Node).queue_free()

## A model's pictures (one, or the season panels side by side) -> its sprite quad.
static func _finish(imgs: Array, sz: Vector2i, h: float, ab: AABB, opts: Dictionary, is_bush: bool, idx: int) -> Mesh:
	var img: Image = imgs[0]
	if imgs.size() > 1:
		# the season panels side by side (sprite_tree.gdshader `panels`; px_size stays one panel)
		img = Image.create_empty(sz.x * imgs.size(), sz.y, false, (imgs[0] as Image).get_format())
		for k in imgs.size():
			img.blit_rect(imgs[k], Rect2i(Vector2i.ZERO, sz), Vector2i(k * sz.x, 0))
	if str(opts["dump"]) != "":
		img.save_png(str(opts["dump"]).path_join("%02d_%s_%dx%d.png" % [idx, "bush" if is_bush else "tree", sz.x, sz.y]))
	img.generate_mipmaps()           # (level 0 is what the trees draw; the shader's art-texel averages read the rest)
	var tex := ImageTexture.create_from_image(img)
	# the quad: its foot on the model's base, as wide and tall as the picture
	var w := h * float(sz.x) / float(sz.y) * 0.5
	var y0 := ab.position.y + ab.size.y * 0.5 - h * 0.5
	var y1 := y0 + h
	var out := _quad_mesh(tex, sz, w, y0, y1, opts, is_bush)
	if imgs.size() > 1:
		(out.surface_get_material(0) as ShaderMaterial).set_shader_parameter("panels", float(imgs.size()))
		_n_seasonal += 1
	return out

## The sprite quad (half width w, from y0 to y1) carrying picture `tex` of `sz` texels, with its material.
static func _quad_mesh(tex: Texture2D, sz: Vector2i, w: float, y0: float, y1: float, opts: Dictionary, is_bush: bool) -> ArrayMesh:
	var h := y1 - y0
	var classic: bool = opts["classic"] and is_bush
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("tex", tex)
	mat.set_shader_parameter("tex_avg", tex)
	mat.set_shader_parameter("px_size", Vector2(sz))
	mat.set_shader_parameter("quad", Vector3(w, y0, y1))
	mat.set_shader_parameter("art_ppm", 0.0 if classic else float(opts["ppm"]))
	mat.set_shader_parameter("bush", is_bush and not classic)
	mat.set_shader_parameter("fade", opts["fade"])
	mat.set_shader_parameter("shadow_push", opts["push"])
	# rows of vertices up the quad (the shadow pass pushes each row by its own height: sprite_tree.gdshader)
	var vs := PackedVector3Array()
	var uvs := PackedVector2Array()
	var nrm := PackedVector3Array()
	var idx := PackedInt32Array()
	for r in ROWS.size():
		var f: float = ROWS[r]
		var y := lerpf(y0, y1, f)
		vs.append_array(PackedVector3Array([Vector3(-w, y, 0), Vector3(w, y, 0)]))
		uvs.append_array(PackedVector2Array([Vector2(0, 1.0 - f), Vector2(1, 1.0 - f)]))
		nrm.append_array(PackedVector3Array([Vector3.BACK, Vector3.BACK]))
		if r > 0:
			var b := (r - 1) * 2
			idx.append_array(PackedInt32Array([b, b + 2, b + 3, b, b + 3, b + 1]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	out.surface_set_material(0, mat)
	# room for the shadow-pass push (along the sun's rays, up to shadow_push x the half width)
	var pw := w * (1.0 + float(opts["push"]))
	out.custom_aabb = AABB(Vector3(-pw, y0 - w * float(opts["push"]), -pw), Vector3(2.0 * pw, h + w * float(opts["push"]), 2.0 * pw))
	out.set_meta("hd_sprite", true)
	return out
