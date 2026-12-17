class_name SharedTextures
extends RefCounted
## Builds shared textures: noise, terrain layer arrays (from downloaded CC0 PBR sets
## in assets/textures, or procedural fallbacks), road and object textures.

# "sand" (10 Dec 2026, tools/make_sand_pixel_art.py): beaches - terrain.gdshader paints the water bed as sand near the sea
const LAYERS := ["grass", "meadow", "forest_floor", "soil", "rock", "heath", "gravel", "snow", "mud", "sand"]
# Fallback colours (sRGB) when no texture files exist.
const LAYER_COLOURS := [
	Color(0.30, 0.47, 0.17), Color(0.44, 0.52, 0.24), Color(0.30, 0.24, 0.15), Color(0.38, 0.28, 0.19),
	Color(0.50, 0.48, 0.45), Color(0.42, 0.33, 0.27), Color(0.58, 0.55, 0.50), Color(0.93, 0.95, 0.98),
	Color(0.27, 0.23, 0.17), Color(0.86, 0.79, 0.62)]
# Tints applied on top of real textures (keeps the palette coherent across texture sources).
const LAYER_TEXTURE_TINT := [
	Color(0.95, 1.0, 0.92), Color(1.05, 1.0, 0.85), Color(0.9, 0.9, 0.9), Color(1, 1, 1),
	Color(1, 1, 1), Color(1.0, 0.9, 0.95), Color(1, 1, 1), Color(1, 1, 1), Color(0.9, 0.9, 0.9), Color(1, 1, 1)]
const LAYER_SCALE := [2.5, 2.5, 3.0, 3.0, 7.0, 3.0, 2.25, 6.0, 3.0, 3.0]    # HD-2D: whole texels at 24 and 32 / m (tools/make_pixel_art.py)
# Road and object textures (assets/textures/<name>_albedo / _normal), capped at 1024 px.
const EXTRAS := ["asphalt", "road_strip", "pavement_strip", "pavement_strip_1", "pavement_strip_2", "pavement_strip_3",
	"pavement_strip_4", "bark", "stone_wall", "roof_tiles", "bricks", "wood", "wall_stone", "road_leaves", "crag"]

var noise: ImageTexture
var albedo_array: Texture2DArray
var normal_array: Texture2DArray
var far_array: Texture2DArray = null    # HD-2D: the far ground tiles (null = none in this pixel-art set)
var has_albedo := false
var has_normals := false
var extra := {}     # name -> ImageTexture (asphalt, bark, roof...)
var _grass_avg := Color(0.30, 0.47, 0.17)
var _loaded := {}   # job name -> Image (filled by the worker threads)
var _mutex := Mutex.new()

func build(assets_dir: String, resolution: int) -> void:
	noise = _noise_texture(512, 7, 0.012)
	var tex_dir := assets_dir.path_join("textures")
	# Every texture is decoded, resized and mipmapped on the worker threads at once (one after another
	# this took ~3.4 s of the start-up for 40 images at 2048 px).
	var jobs: Array = []
	for name in LAYERS:
		jobs.append([name + "_albedo", resolution, false])
		jobs.append([name + "_normal", resolution, true])
		jobs.append([name + "_far", mini(resolution, 512), false])     # HD-2D far tiles (textures_px only)
	for name in EXTRAS:
		jobs.append([name + "_albedo", mini(resolution, 1024), false])
		# Only these prop materials bind detail_normal_tex (meshlib.gd).
		if name in ["wall_stone", "bricks", "crag"]:
			jobs.append([name + "_normal", mini(resolution, 1024), true])
	_loaded.clear()
	var u0 := Time.get_ticks_usec()
	if px_set() != "":
		var ppm_arg := px_set()
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--ppm="):
				ppm_arg = a.get_slice("=", 1)
		print("Textures: pixel-art set textures_px%s / paving_px%s, texel grid %s / m%s" % [px_set(), px_set(), ppm_arg,
			"" if ppm_arg == px_set() else " (WARNING: --ppm overrides it; the tiles are made at %s / m)" % px_set()])
	var gid := WorkerThreadPool.add_group_task(func(i: int):
		var jb: Array = jobs[i]
		var img := _load(tex_dir, str(jb[0]), int(jb[1]), bool(jb[2]))
		_mutex.lock()
		_loaded[str(jb[0])] = img
		_mutex.unlock(), jobs.size(), -1, true, "textures")
	WorkerThreadPool.wait_for_group_task_completion(gid)
	print("Textures: %d images at %d px loaded on worker threads in %d ms" % [jobs.size(), resolution, (Time.get_ticks_usec() - u0) / 1000])
	var albedos: Array[Image] = []
	var normals: Array[Image] = []
	var all_albedo := true
	var all_normal := true
	for name in LAYERS:
		var a: Image = _loaded.get(name + "_albedo")
		var n: Image = _loaded.get(name + "_normal")
		all_albedo = all_albedo and a != null
		all_normal = all_normal and n != null
		albedos.append(a)
		normals.append(n)
	if albedos[0] != null:
		var small: Image = albedos[0].duplicate()
		small.clear_mipmaps()
		small.resize(8, 8, Image.INTERPOLATE_BILINEAR)
		var acc := Color(0, 0, 0)
		for y in 8:
			for x in 8:
				acc += small.get_pixel(x, y)
		_grass_avg = Color(acc.r / 64.0, acc.g / 64.0, acc.b / 64.0) * LAYER_TEXTURE_TINT[0]
	if all_albedo:
		albedo_array = Texture2DArray.new()
		albedo_array.create_from_images(albedos)
		has_albedo = true
	if all_albedo and all_normal:
		normal_array = Texture2DArray.new()
		normal_array.create_from_images(normals)
		has_normals = true
	# HD-2D far ground tiles (tools/make_pixel_art.py <layer>_far.png: 8 texels per metre, three near tiles
	# across): terrain.gdshader draws them where the near texels are under a screen pixel, so the drone sees
	# clumps of turf instead of a smooth mipmapped average (R1 review: "smooth noise with no clump structure").
	var fars: Array[Image] = []
	for name in LAYERS:
		var f: Image = _loaded.get(name + "_far")
		if f == null:
			fars.clear()
			break
		fars.append(f)
	if all_albedo and fars.size() == LAYERS.size():
		far_array = Texture2DArray.new()
		far_array.create_from_images(fars)
	# road_strip: a top-down photo-style texture of a whole two-lane road (edge line, lane, centre
	# line, verge), mapped per lane by road.gdshader when present.
	for name in EXTRAS:
		var img: Image = _loaded.get(name + "_albedo")
		if img:
			extra[name] = ImageTexture.create_from_image(img)
		var nimg: Image = _loaded.get(name + "_normal")
		if nimg:
			extra[name + "_normal"] = ImageTexture.create_from_image(nimg)
	_loaded.clear()
	print("Textures: terrain layers %s, normals %s, extras %s" % [has_albedo, has_normals, extra.keys()])

## Average colour of the grass texture, so grass blades match the ground.
func grass_colour() -> Color:
	return _grass_avg * 1.15

func terrain_params() -> Dictionary:
	apply_px_grid()     # (called at every world load, after main._ready has set the default grid)
	var tints: Array = []
	var scales: Array = []
	for i in LAYERS.size():
		var c: Color = LAYER_TEXTURE_TINT[i] if has_albedo else LAYER_COLOURS[i]
		var lin := c.srgb_to_linear() if not has_albedo else c
		tints.append(Vector4(lin.r, lin.g, lin.b, 1.0))
		scales.append(LAYER_SCALE[i])
	var p := {
		"noise_tex": noise,
		"use_albedo": has_albedo,
		"use_normals": has_normals,
		"layer_tint": tints,
		"layer_scale": scales,
	}
	if has_albedo:
		p["albedo_array"] = albedo_array
	if has_normals:
		p["normal_array"] = normal_array
	if far_array != null:
		p["far_array"] = far_array
		p["use_far"] = true
	return p

## HD-2D road option (spec C6 b): which pixel-art set the loaders read. "" = assets/textures_px and
## textures/paving_px (24 texels per metre); --px-set=32 = textures_px32 and paving_px32 (made by
## tools/make_pixel_art.py --ppm 32). road.gd's paving loader asks here as well.
static func px_set() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--px-set="):
			var v := a.get_slice("=", 1)
			return "" if v == "24" else v
	return ""

## The texel grid a pixel-art set needs: the road, pavement, ground and wall shaders snap to the shader global
## pixel_ppm (main.gd sets 24, or --ppm=N) and read one texel of the tile per grid square, so a 32 / m tile is
## only drawn texel for texel on a 32 / m grid (on the 24 grid it lost every fourth texel and the paving's
## texel centres missed). --px-set=32 therefore puts the grid at 32 unless --ppm=N is given as well. Note the
## hedges' far body reads its leaves on this grid too; the houses have their own (house_ppm).
static func apply_px_grid() -> void:
	var s := px_set()
	if not s.is_valid_int():
		return
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ppm="):
			return
	RenderingServer.global_shader_parameter_set("pixel_ppm", float(s))

func _load(dir: String, base: String, res: int, is_normal: bool) -> Image:
	# HD-2D (Octopath-style pixel art): a texture's pixel-art tile (assets/textures_px, made by
	# tools/make_pixel_art.py) is used when there is one, enlarged WITHOUT smoothing so every texel
	# stays a hard-edged square on the surface.
	var pxp := dir.get_base_dir().path_join("textures_px" + px_set()).path_join(base + ".png")
	if FileAccess.file_exists(pxp):
		var pimg := Image.load_from_file(pxp)
		if pimg != null and not pimg.is_empty():
			pimg.convert(Image.FORMAT_RGBA8)
			pimg.resize(res, res, Image.INTERPOLATE_NEAREST)
			pimg.generate_mipmaps(is_normal)
			return pimg
	for ext in [".jpg", ".png", ".jpeg", ".webp"]:
		var path := dir.path_join(base + ext)
		if FileAccess.file_exists(path):
			var img := Image.load_from_file(path)
			if img == null or img.is_empty():
				continue
			if img.is_compressed():
				img.decompress()
			img.convert(Image.FORMAT_RGBA8)
			if img.get_width() != res or img.get_height() != res:
				img.resize(res, res, Image.INTERPOLATE_LANCZOS)
			img.generate_mipmaps(is_normal)
			return img
	return null

static func _noise_texture(size: int, seed: int, freq: float) -> ImageTexture:
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.seed = seed
	fn.frequency = freq
	fn.fractal_type = FastNoiseLite.FRACTAL_FBM
	fn.fractal_octaves = 5
	var img := fn.get_seamless_image(size, size, false, false, 0.1, true)
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## Leaf-cluster alpha texture drawn procedurally: many small overlapping leaves.
static func leaf_texture(size: int, seed: int, conifer: bool) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var cx := size * 0.5
	var count := 260 if not conifer else 420
	for k in count:
		# Leaves cluster towards the centre of the card, thinning at the edge.
		var r := sqrt(rng.randf()) * size * 0.46
		var a := rng.randf() * TAU
		var px := cx + cos(a) * r
		var py := cx + sin(a) * r * (0.75 if conifer else 1.0)
		var shade := rng.randf_range(0.55, 1.0)
		var col := Color(shade * rng.randf_range(0.85, 1.0), shade, shade * rng.randf_range(0.7, 0.95), 1.0)
		var ang := rng.randf() * TAU if not conifer else rng.randf_range(-0.4, 0.4) + PI * 0.5 * float(rng.randi() % 2)
		var lw := rng.randf_range(size * 0.018, size * 0.03) if not conifer else size * 0.006
		var ll := rng.randf_range(size * 0.035, size * 0.06) if not conifer else rng.randf_range(size * 0.05, size * 0.09)
		_draw_leaf(img, px, py, ang, ll, lw, col)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

static func _draw_leaf(img: Image, px: float, py: float, ang: float, l: float, w: float, col: Color) -> void:
	var s := img.get_width()
	var ca := cos(ang)
	var sa := sin(ang)
	var ext := int(ceil(l))
	for dy in range(-ext, ext + 1):
		for dx in range(-ext, ext + 1):
			var x := int(px) + dx
			var y := int(py) + dy
			if x < 0 or y < 0 or x >= s or y >= s:
				continue
			var u := (dx * ca + dy * sa) / l
			var v := (-dx * sa + dy * ca) / w
			if u * u + v * v <= 1.0:
				var c := col
				c.v *= 0.85 + 0.15 * (1.0 - absf(v))   # midrib highlight
				img.set_pixel(x, y, c)
