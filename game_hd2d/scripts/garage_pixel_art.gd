extends Control
## Pose 1 ("01 // FRONT VIEW") HD-2D Garage Showcase:
## Renders high-craft Male & Female pixel-art cyclists standing behind the player's
## ACTUAL 3D modeled road bike (GaragePair GLB: Original, Cannondale, Canyon, Kinesis, Wilier)
## rendered in crisp pixel-art orthographic profile with live frame paint, live rim depth
## (25..80 mm), and live black/tan tyre sidewalls, plus live shader recolouring of the
## cyclist's jersey (+ sleeve-wrapped patterns), bib shorts, helmet, eyewear, socks, shoes,
## skin, and hair over a glowing dithered pixel pedestal.

const RECOLOR_SHADER := preload("res://shaders/garage_cyclist.gdshader")
const BIKE_PIXEL_SHADER := preload("res://shaders/garage_bike_pixel.gdshader")
const GaragePair := preload("res://scripts/garage_pair.gd")

const KIT_COL := {
	"red":    Color("dc3535"),
	"blue":   Color("256ee3"),
	"navy":   Color("1e3a6e"),
	"sky":    Color("44b3eb"),
	"yellow": Color("f4c92a"),
	"green":  Color("1f874b"),
	"black":  Color("272d38"),
	"white":  Color("eef3f8"),
	"grey":   Color("8391a3"),
	"orange": Color("f07324"),
	"pink":   Color("e65d9c"),
	"purple": Color("7f47cf"),
}

const SKIN_COL := {
	"pale":   Color("f8d6c2"),
	"light":  Color("f2c49e"),
	"medium": Color("dea676"),
	"olive":  Color("cfa470"),
	"tan":    Color("c48957"),
	"brown":  Color("9a5f39"),
	"dark":   Color("6d422a"),
}

const HAIR_COL := {
	"brown":  Color("6e442a"),
	"black":  Color("272d3a"),
	"blonde": Color("e8c45c"),
	"auburn": Color("b84c24"),
	"grey":   Color("96a3b3"),
	"white":  Color("e2e8f0"),
}

const LENS_COL := {
	"standard": Color("38bbf7"),
	"smoke":    Color("384252"),
	"red":      Color("eb3b49"),
	"gold":     Color("f7bd31"),
	"green":    Color("2ec96d"),
	"purple":   Color("a060eb"),
	"clear":    Color("ccecf9"),
}

static var _tex_cache := {}

var _pedestal: Control
var _sprite: TextureRect
var _mat: ShaderMaterial
var _bike_vpc: SubViewportContainer
var _bike_vp: SubViewport
var _bike_root: Node3D
var _bike_pair: Node3D
var _bike_key := ""
var _pulse := 0.0


## Lightweight host shim supplying Rider's material colour tables to GaragePair._dress().
class _BikeDressHost extends RefCounted:
	var KIT_COLOURS: Dictionary = Rider.KIT_COLOURS
	var JERSEYS: Dictionary = Rider.JERSEYS
	var SKINS: Dictionary = Rider.SKINS
	var LENSES: Dictionary = Rider.LENSES

	func jersey_pattern_colours() -> Array:
		return [Color.WHITE, Color.WHITE, Color.BLACK]


## Dithered pixel-art glowing showcase disc beneath tyres & shoes (matching Pose 1 reference!).
class PixelPedestal extends Control:
	var pulse := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var cx := size.x * 0.50
		var cy := size.y * 0.905
		var rx := size.x * 0.36
		var ry := size.y * 0.055
		# Outer soft dark shadow ellipse
		draw_set_transform(Vector2(cx, cy + 6.0), 0.0, Vector2(1.0, ry / rx))
		draw_circle(Vector2.ZERO, rx * 1.12, Color(0.03, 0.06, 0.11, 0.58))
		# Outer glowing gold/amber aura
		var glow_a := 0.24 + 0.06 * sin(pulse * 2.4)
		draw_circle(Vector2.ZERO, rx * 1.04, Color(1.0, 0.72, 0.24, glow_a))
		# Main crisp disc
		draw_circle(Vector2.ZERO, rx * 0.92, Color(0.11, 0.16, 0.24, 0.92))
		draw_circle(Vector2.ZERO, rx * 0.78, Color(0.17, 0.24, 0.35, 0.88))
		draw_arc(Vector2.ZERO, rx * 0.92, 0, TAU, 48, Color("f7b538"), 4.0, true)
		draw_arc(Vector2.ZERO, rx * 0.76, 0, TAU, 48, Color(1.0, 0.85, 0.45, 0.45), 2.0, true)
		draw_set_transform(Vector2.ZERO)
		# Crisp pixel-art dither sparkles around outer rim
		var step := 8.0
		var x0 := int((cx - rx * 1.15) / step)
		var x1 := int((cx + rx * 1.15) / step)
		var y0 := int((cy - ry * 1.35) / step)
		var y1 := int((cy + ry * 1.35) / step)
		for gy in range(y0, y1 + 1):
			for gx in range(x0, x1 + 1):
				if ((gx + gy) & 1) != 0:
					continue
				var px := float(gx) * step
				var py := float(gy) * step
				var dx := (px - cx) / rx
				var dy := (py - cy) / ry
				var d := sqrt(dx * dx + dy * dy)
				if d >= 0.84 and d <= 1.14:
					var a := clampf((1.14 - d) / 0.30, 0.0, 1.0) * 0.55
					draw_rect(Rect2(px, py, 4.0, 4.0), Color(1.0, 0.82, 0.38, a), true)


static func _load_tex(filename: String) -> Texture2D:
	if _tex_cache.has(filename):
		return _tex_cache[filename]
	var res_path := "res://assets/ui/garage/" + filename
	var tex: Texture2D = null
	if ResourceLoader.exists(res_path):
		var r = load(res_path)
		if r is Texture2D:
			tex = r
	if tex == null:
		var abs_path := ProjectSettings.globalize_path(res_path)
		if FileAccess.file_exists(abs_path):
			var img := Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				tex = ImageTexture.create_from_image(img)
	_tex_cache[filename] = tex
	return tex


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pedestal = PixelPedestal.new()
	_pedestal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_pedestal)

	_mat = ShaderMaterial.new()
	_mat.shader = RECOLOR_SHADER

	_sprite = TextureRect.new()
	_sprite.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sprite.offset_bottom = -38.0
	_sprite.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_sprite.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_sprite.material = _mat
	_sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_sprite)

	_build_bike_viewport()
	visibility_changed.connect(_sync_viewport_active)
	rebuild()


func _build_bike_viewport() -> void:
	# Foreground pixel-art 3D bike stage aligned so tyres sit on the pedestal plane (y ~ 674)
	# and saddle / drop bars reach the Pose 1 cyclist's gloved hands (y ~ 370..410).
	_bike_vpc = SubViewportContainer.new()
	_bike_vpc.position = Vector2(56, 316)
	_bike_vpc.size = Vector2(668, 404)
	_bike_vpc.stretch = true
	_bike_vpc.stretch_shrink = 2
	_bike_vpc.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_bike_vpc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bike_mat := ShaderMaterial.new()
	bike_mat.shader = BIKE_PIXEL_SHADER
	_bike_vpc.material = bike_mat
	add_child(_bike_vpc)

	_bike_vp = SubViewport.new()
	_bike_vp.own_world_3d = true
	_bike_vp.transparent_bg = true
	_bike_vp.msaa_3d = Viewport.MSAA_DISABLED
	_bike_vp.handle_input_locally = false
	_bike_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_bike_vpc.add_child(_bike_vp)

	# Bright, crisp studio lighting so all frame paints & carbon details pop cleanly
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.92, 0.93, 0.96)
	env.ambient_light_energy = 0.82
	var we := WorldEnvironment.new()
	we.environment = env
	_bike_vp.add_child(we)

	var key := DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.98, 0.95)
	key.light_energy = 1.95
	key.rotation_degrees = Vector3(-32, 68, 0)
	_bike_vp.add_child(key)

	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.84, 0.90, 1.0)
	fill.light_energy = 0.65
	fill.rotation_degrees = Vector3(-18, 120, 0)
	_bike_vp.add_child(fill)

	var rim := DirectionalLight3D.new()
	rim.light_color = Color(1.0, 0.92, 0.78)
	rim.light_energy = 0.70
	rim.rotation_degrees = Vector3(-45, -75, 0)
	_bike_vp.add_child(rim)

	# Pure orthographic side-on camera from drive side (+X):
	# Rear wheel on LEFT (+Z = +0.41), front wheel + bars on RIGHT (-Z = -0.576),
	# midpoint Z = -0.083, tyres bottom at Y = 0.0, saddle/hoods top at Y ~ 0.96..1.00.
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.32
	cam.near = 0.2
	cam.far = 20.0
	cam.position = Vector3(4.0, 0.52, -0.083)
	cam.look_at_from_position(Vector3(4.0, 0.52, -0.083), Vector3(0.0, 0.52, -0.083), Vector3.UP)
	cam.current = true
	_bike_vp.add_child(cam)

	_bike_root = Node3D.new()
	_bike_vp.add_child(_bike_root)


func _sync_viewport_active() -> void:
	if _bike_vp == null:
		return
	var vis := is_visible_in_tree()
	_bike_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if vis else SubViewport.UPDATE_DISABLED


func _process(dt: float) -> void:
	if not is_visible_in_tree():
		return
	_pulse += dt
	if _pedestal != null:
		_pedestal.pulse = _pulse
		_pedestal.queue_redraw()


func _rebuild_bike() -> void:
	if _bike_root == null:
		return
	var want_key := "%s|%s|%s|%s" % [Settings.bike_model, Settings.frame_color, Settings.wheel_depth, Settings.tyre_wall]
	if want_key == _bike_key and _bike_pair != null:
		return
	_bike_key = want_key

	if _bike_pair != null:
		_bike_pair.queue_free()
		_bike_pair = null

	var pair := GaragePair.new()
	_bike_root.add_child(pair)
	var host := _BikeDressHost.new()
	if not pair.build(host, true):
		pair.queue_free()
		return

	# Show ONLY the modeled 3D Bike mesh (hide the 3D Rider, RoadHelmet, RoadGlasses meshes)
	for mi in pair.find_children("*", "MeshInstance3D", true, false):
		var m_inst := mi as MeshInstance3D
		if m_inst != null:
			m_inst.visible = (m_inst.name == "Bike")

	# Keep the bike strictly upright in rest pose (zero rider-lean tilt)
	if pair.rig != null:
		pair.rig.reset_bone_poses()

	_bike_pair = pair
	_sync_viewport_active()


func rebuild() -> void:
	if _sprite == null or _mat == null:
		return
	var female: bool = Settings.rider_model == "pixel_f"
	var stem := "garage_female" if female else "garage_male"
	_sprite.texture = _load_tex(stem + ".png")
	_mat.set_shader_parameter("mask_tex", _load_tex(stem + "_mask.png"))

	# Jersey & Pattern (now wrapping seamlessly onto BOTH sleeves/arms!)
	var j_col: Color = KIT_COL.get(Settings.jersey_color, KIT_COL["blue"])
	if Settings.jersey_color == "auto":
		j_col = KIT_COL["blue"]
	var p_col: Color = KIT_COL.get(Settings.jersey_color2, Color("eef3f8") if j_col.get_luminance() < 0.45 else Color("1e3a6e"))
	if Settings.jersey_color2 == "auto":
		p_col = Color("eef3f8") if j_col.get_luminance() < 0.45 else Color("1e3a6e")
	var pat_i := Settings.JERSEY_PATTERNS.find(Settings.jersey_pattern)
	if pat_i < 0:
		pat_i = 0
	_mat.set_shader_parameter("jersey_col", Vector3(j_col.r, j_col.g, j_col.b))
	_mat.set_shader_parameter("pattern_col", Vector3(p_col.r, p_col.g, p_col.b))
	_mat.set_shader_parameter("jersey_pattern", pat_i)

	# Bib shorts
	var b_col: Color = KIT_COL.get(Settings.shorts_color, KIT_COL["black"])
	_mat.set_shader_parameter("bib_col", Vector3(b_col.r, b_col.g, b_col.b))

	# Helmet
	var use_h := Settings.helmet_color != "auto" and KIT_COL.has(Settings.helmet_color)
	var h_col: Color = KIT_COL.get(Settings.helmet_color, Color("eef3f8"))
	_mat.set_shader_parameter("tint_helmet", use_h)
	_mat.set_shader_parameter("helmet_col", Vector3(h_col.r, h_col.g, h_col.b))

	# Glasses lens (keep original holographic mirror rainbow on "standard")
	var use_l := Settings.glasses != "standard" and LENS_COL.has(Settings.glasses)
	var l_col: Color = LENS_COL.get(Settings.glasses, LENS_COL["standard"])
	_mat.set_shader_parameter("tint_lens", use_l)
	_mat.set_shader_parameter("lens_col", Vector3(l_col.r, l_col.g, l_col.b))

	# Socks & Shoes
	var sk_col: Color = KIT_COL.get(Settings.sock_color, KIT_COL["white"])
	var sh_col: Color = KIT_COL.get(Settings.shoe_color, KIT_COL["white"])
	_mat.set_shader_parameter("sock_col", Vector3(sk_col.r, sk_col.g, sk_col.b))
	_mat.set_shader_parameter("shoe_col", Vector3(sh_col.r, sh_col.g, sh_col.b))

	# Skin & Hair
	var use_skin := Settings.skin_tone != "auto" and SKIN_COL.has(Settings.skin_tone)
	var sn_col: Color = SKIN_COL.get(Settings.skin_tone, Color("f2c49e"))
	_mat.set_shader_parameter("tint_skin", use_skin)
	_mat.set_shader_parameter("skin_col", Vector3(sn_col.r, sn_col.g, sn_col.b))

	var hair_key := str(Settings.get("hair_color")) if Settings.get("hair_color") != null else "brown"
	var use_hair := hair_key != "brown" and HAIR_COL.has(hair_key)
	var hr_col: Color = HAIR_COL.get(hair_key, HAIR_COL["brown"])
	_mat.set_shader_parameter("tint_hair", use_hair)
	_mat.set_shader_parameter("hair_col", Vector3(hr_col.r, hr_col.g, hr_col.b))

	# Rebuild the player's actual 3D modeled bike in front of the cyclist
	_rebuild_bike()
