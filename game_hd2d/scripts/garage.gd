extends Control
## Garage page of the start menu: the rider on their bike in a live 3D preview (side-on and
## pedalling, like the side camera in a ride; drag to turn, it drifts back), with selectors for the
## rider, kit and bike either side. Choices are saved in Settings straight away and the ride's rider
## is rebuilt through `changed` (menu.settings_changed). Kit colours: jersey, helmet, bib shorts,
## shoes and skin on every rider, and the bike's frame paint; wheels on the two size-54 bikes (their
## 50 mm carbon pair). Hair is listed as coming soon (it needs models or textures).
## Use via preload("res://scripts/garage.gd").

signal changed

# Only these (owner, 20 Nov 2026; Settings.RIDER_MODELS / BIKE_MODELS): the others are in archive/.
# HD-2D, 30 Nov 2026 (owner: "revert back to animated cyclist model over new gemini model"): the animated cyclist
# first and the default; Gemini's three builds after it.
# 3 Dec 2026 (owner: "go all the way back to animated cyclist model, lets call him clive"): the animated cyclist is
# first again, named Clive.
const RIDERS := [["pixel_m", "Pixel man"], ["pixel_f", "Pixel woman"]]   # (6 Dec 2026: the only two left)
const BIKES := [["supersix_54", "Cannondale"], ["rb_road", "Veloscape Original"], ["canyon_endurace", "Canyon Endurace"], ["kinesis_aithein", "Kinesis Aithein"], ["wilier", "Wilier"], ["gif_road", "Classic Road (GIF)"]]
const JERSEYS := ["red", "blue", "navy", "yellow", "green", "black", "white", "orange", "purple"]
const SKINS := ["auto", "pale", "light", "medium", "olive", "tan", "brown", "dark"]
const SHORTS := ["black", "navy", "grey", "white", "red", "blue", "sky", "green", "yellow", "orange", "pink", "purple"]
const SHOES := ["white", "black", "grey", "navy", "red", "blue", "sky", "green", "yellow", "orange", "pink", "purple"]
const FRAMES := ["auto", "black", "white", "grey", "navy", "red", "blue", "sky", "green", "yellow", "orange", "pink", "purple"]
const SOON := ["Hair"]

const SpriteRider := preload("res://scripts/sprite_rider.gd")
const GARAGE_FOV := 23.5          # deg: the preview camera (5 m out; 22 until the rider sat up, 2 Dec 2026)
const GARAGE_ART_TALL := 240.0    # art pixels from the tyres to the helmet, as the ride's chase view draws the rider
const GARAGE_FIG_H := 1.35        # m: tyres to helmet of a rider on the hoods
const STAGE_R := 1.08             # m: the round stage (the bike is 1.7 m long)

var _vp: SubViewport
var _pivot: Node3D
var _rider: Node3D
var _sprite: Node3D
var _sheet = null               # sheet_rider.gd (--sheet-rider)
var _box: SubViewportContainer
var _yaw := 0.0
var _art_tall := GARAGE_ART_TALL
var _test_side := false        # --garage-side
var _test_crank := -1.0        # --garage-crank=<deg>
var _view := "side"            # the preview's two views: "side" (the drive side, square-on) or "rear" (from behind)
var _view_btns := {}
var _kit_note: Label
var focus_first: Control
var _apply_in := -1.0          # s until a pending height change is applied (debounced)

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# test hook: --garage-yaw=<deg> holds the preview turned by that much (pictures at other angles)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--garage-art="):      # (tests: another art grid, art pixels from tyres to helmet)
			_art_tall = maxf(float(a.trim_prefix("--garage-art=")), 40.0)
		if a.begins_with("--garage-yaw="):
			_yaw = deg_to_rad(float(a.trim_prefix("--garage-yaw=")))
		if a == "--garage-view=rear":
			_view = "rear"
			_yaw = PI * 0.5
		# test hooks for like-for-like pictures against a reference: --garage-side = a level, exactly side-on camera
		# (the sprite camera is orthographic along it); --garage-crank=<deg> holds the right crank there (0 = pedal at the top)
		if a == "--garage-side":
			_test_side = true
		if a.begins_with("--garage-crank="):
			_test_crank = float(a.trim_prefix("--garage-crank="))
	_build_preview()
	_build_panels()
	visibility_changed.connect(_update_preview_activity)
	_update_preview_activity()

func _update_preview_activity() -> void:
	# Nested rider viewports can keep rendering even when the Garage page is hidden.
	_vp.process_mode = Node.PROCESS_MODE_INHERIT if is_visible_in_tree() else Node.PROCESS_MODE_DISABLED

func _build_preview() -> void:
	var box := SubViewportContainer.new()
	box.stretch = true
	UIWidgets.place(box, 0.5, 0.5, -520, -360, 1040, 700)
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	box.gui_input.connect(_on_preview_input)
	add_child(box)
	move_child(box, 0)      # (under the panels when it is rebuilt after them)
	_box = box
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	box.add_child(_vp)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_CLEAR_COLOR
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.6, 0.68)
	e.ambient_light_energy = 0.6
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.tonemap_exposure = 1.0
	env.environment = e
	_vp.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38, 52, 0)
	key.light_energy = 1.25
	key.shadow_enabled = true
	_vp.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, -140, 0)
	rim.light_energy = 0.55
	rim.light_color = Color(0.7, 0.85, 1.0)
	_vp.add_child(rim)
	# A round stage under the bike, with a soft accent ring.
	var stage := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = STAGE_R - 0.05      # (smaller since the closer view: it must fit the preview box)
	cyl.bottom_radius = STAGE_R
	cyl.height = 0.06
	cyl.radial_segments = 64
	stage.mesh = cyl
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(0.09, 0.1, 0.12)
	sm.roughness = 0.55
	stage.material_override = sm
	stage.position = Vector3(0, -0.03, -0.09)
	_vp.add_child(stage)
	var ring := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = STAGE_R - 0.04
	tor.outer_radius = STAGE_R
	tor.rings = 64
	ring.mesh = tor
	var rm := StandardMaterial3D.new()
	rm.albedo_color = UIWidgets.accent()
	rm.emission_enabled = true
	rm.emission = UIWidgets.accent()
	rm.emission_energy_multiplier = 0.9
	ring.material_override = rm
	ring.position = Vector3(0, 0.0, -0.09)
	_vp.add_child(ring)
	_pivot = Node3D.new()
	_vp.add_child(_pivot)
	_rider = Rider.new()
	_rider.garage_preview = true
	_pivot.add_child(_rider)
	_rider.position = Vector3(0, 0, 0.09)   # centre the bike over the stage (rear hub at +0.41, front at -0.585)
	var cam := Camera3D.new()
	# Owner, 2 Dec 2026: "Show pixel model in garage" (chose "the rider at exactly the detail it has in the ride, blown
	# up with hard square pixels"): a closer view (fov 22, was 30) so the rider fills ~70% of the preview's height, and
	# the art grid set so the figure is GARAGE_ART_TALL art pixels tall - what the chase camera shows in a ride at the
	# default grid - each art pixel ~4 screen pixels at 1080p instead of ~2.8, so the pixel art reads as pixels.
	cam.fov = GARAGE_FOV
	cam.current = true
	_vp.add_child(cam)
	# (aimed 16 cm higher and a little wider since the rider sits up like the owner's GIF, head carried on the neck, 2 Dec 2026: the
	# helmet went over the top of the preview)
	cam.look_at_from_position(Vector3(5.0, 1.46, -0.09), Vector3(0, 0.88, -0.09), Vector3.UP)
	if _test_side:
		cam.look_at_from_position(Vector3(5.0, 0.92, -0.09), Vector3(0, 0.92, -0.09), Vector3.UP)
	# The rider as the ride shows it (owner, 30 Nov 2026: "show pixel version of animated cyclist in garage").
	_sprite = SpriteRider.new()
	var view_h := 2.0 * 5.0 * tan(deg_to_rad(GARAGE_FOV * 0.5))     # metres the preview shows top to bottom
	_sprite.art_lines_override = _art_tall * view_h / GARAGE_FIG_H
	_vp.add_child(_sprite)
	var sargs := {"no-sun-probe": "1", "sprite-comp": "0"}
	if OS.get_cmdline_user_args().has("--sprite-chunky"):
		sargs["sprite-chunky"] = "1"       # (the old chunky sprite here too, as in the ride)
	if OS.get_cmdline_user_args().has("--sprite-smooth"):
		sargs["sprite-smooth"] = "1"       # (crisp is the default, as in the ride)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--garage-dump="):
			sargs["sprite-dump"] = a.trim_prefix("--garage-dump=")     # (tests: the sprite's own frames, with alpha)
			sargs["sprite-dump-after"] = "3"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--garage-dump-after="):
			sargs["sprite-dump-after"] = a.trim_prefix("--garage-dump-after=")
		if a.begins_with("--sprite-dump-n="):
			sargs["sprite-dump-n"] = a.trim_prefix("--sprite-dump-n=")
		if a.begins_with("--crank-steps="):
			sargs["crank-steps"] = a.trim_prefix("--crank-steps=")   # (sprite-sheet captures, with --pose-sweep)
	_sprite.setup(_rider, cam, null, sargs)
	# The PixelLab sprite-sheet rider here too (--sheet-rider; owner, 3 Dec 2026: "Same for Side view for in garage"):
	# the pixel rider over the chosen bike while the preview is side-on; turned, the usual sprite shows.
	_sheet = null
	if OS.get_cmdline_user_args().has("--sheet-rider"):
		_sheet = preload("res://scripts/sheet_rider.gd").new()
		_sheet.garage_mode = true
		_vp.add_child(_sheet)
		if not _sheet.setup(_rider, cam, _sprite, {}):
			_sheet.queue_free()
			_sheet = null

## A click on the preview swaps between its two views.
func _on_preview_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
			and (ev as InputEventMouseButton).pressed:
		_set_view("rear" if _view == "side" else "side")

func _set_view(v: String) -> void:
	_view = v
	_yaw = PI * 0.5 if v == "rear" else 0.0      # (the camera stands on +X; the rider faces -Z, turned to face -X)
	for k in _view_btns:
		(_view_btns[k] as Button).set_pressed_no_signal(k == v)

func _process(dt: float) -> void:
	if _apply_in > 0.0:
		_apply_in -= dt
		if _apply_in <= 0.0:
			_apply()
	if not is_visible_in_tree() or _rider == null:
		return
	_pivot.rotation.y = _yaw
	var st := {"cadence": 82.0, "coasting": false, "speed": 8.5, "curvature": 0.0, "effort": 0.75,
		"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 0.0}
	if _test_crank >= 0.0:
		_rider.debug_pose(st, _test_crank)
	else:
		_rider.animate(st, dt)

func _build_panels() -> void:
	# Left: the rider and their kit.
	var left := _panel(0.0, 80, 160, 400, 640)
	var rider_lbl := UIWidgets.ink_label("RIDER", 14, UIWidgets.accent())
	rider_lbl.add_theme_font_override("font", HudKit.bold())
	left.add_child(rider_lbl)
	focus_first = _selector(left, "Character", "rider_model", _riders().map(func(r): return r[0]), _riders().map(func(r): return r[1]))
	# (owner, 6 Dec 2026: "remove bike size and weight options": height lives on the Settings page only, bike weight stays 8.5 kg)
	left.add_child(_gap(10))
	var kit_lbl := UIWidgets.ink_label("KIT", 14, UIWidgets.accent())
	kit_lbl.add_theme_font_override("font", HudKit.bold())
	left.add_child(kit_lbl)
	# ("auto" = the rider's own jersey: the animated cyclist's plain blue one, tools/plain_kit.py)
	var helmets: Array = ["auto"] + JERSEYS
	_selector(left, "Jersey", "jersey_color", helmets, helmets.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	# (HD-2D, 2 Dec 2026: jersey patterns, rider.gd _add_jersey_pattern; the third colour is the bib shorts')
	_selector(left, "Pattern", "jersey_pattern", Settings.JERSEY_PATTERNS, ["Plain", "Hoops", "Chest band", "Sash", "Team"])
	var pcols: Array = ["auto"] + SHORTS
	_selector(left, "Pattern colour", "jersey_color2", pcols, pcols.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(left, "Helmet", "helmet_color", helmets, helmets.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(left, "Bib shorts", "shorts_color", SHORTS, SHORTS.map(func(s): return s.capitalize()))
	_selector(left, "Shoes", "shoe_color", SHOES, SHOES.map(func(s): return s.capitalize()))
	_selector(left, "Socks", "sock_color", SHOES, SHOES.map(func(s): return s.capitalize()))
	var lenses: Array = ["standard", "smoke", "red", "gold", "green", "purple", "clear", "none"]
	_selector(left, "Glasses", "glasses", lenses, lenses.map(func(s): return "Blue mirror" if s == "standard" else ("No glasses" if s == "none" else s.capitalize())))
	_selector(left, "Glasses frame", "glasses_frame", SHOES, SHOES.map(func(s): return s.capitalize()))
	_selector(left, "Skin", "skin_tone", SKINS, SKINS.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_kit_note = UIWidgets.ink_label("", 14, UIWidgets.INK_MUTED)
	_kit_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	left.add_child(_kit_note)
	left.add_child(_gap(6))
	for s in SOON:
		var h := HBoxContainer.new()
		var l := UIWidgets.ink_label(s, 18, Color(0.32, 0.36, 0.42, 0.7))
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(l)
		h.add_child(UIWidgets.ink_label("coming soon", 14, UIWidgets.INK_MUTED))
		left.add_child(h)
	# Right: the bike.
	# (owner, 20 Nov 2026: "all bike and outfit change in garage, none in the settings")
	var right := _panel(1.0, -480, 160, 400, 400)
	var bike_lbl := UIWidgets.ink_label("BIKE", 14, UIWidgets.accent())
	bike_lbl.add_theme_font_override("font", HudKit.bold())
	right.add_child(bike_lbl)
	_selector(right, "Bike", "bike_model", BIKES.map(func(b): return b[0]), BIKES.map(func(b): return b[1]))
	_selector(right, "Frame colour", "frame_color", FRAMES, FRAMES.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(right, "Wheel depth", "wheel_depth", Settings.WHEEL_DEPTHS, Settings.WHEEL_DEPTHS.map(func(d): return "%s mm" % d))
	_selector(right, "Tyres", "tyre_wall", ["black", "tan"], ["Black", "Tan wall"])
	# two views only (owner, 3 Dec 2026: "even in garage i only want two views. side and rear"): no turning by hand
	var views := HBoxContainer.new()
	views.add_theme_constant_override("separation", 8)
	UIWidgets.place(views, 0.5, 1.0, -124, -96, 248, 42)
	var grp := ButtonGroup.new()
	for v in [["side", "Side view"], ["rear", "Rear view"]]:
		var vb := Button.new()
		vb.text = v[1]
		vb.toggle_mode = true
		vb.button_group = grp
		vb.button_pressed = _view == v[0]
		vb.custom_minimum_size = Vector2(120, 40)
		vb.pressed.connect(_set_view.bind(v[0]))
		views.add_child(vb)
		_view_btns[v[0]] = vb
	add_child(views)
	_update_note()

func _panel(ax: float, x: float, y: float, w: float, h: float) -> VBoxContainer:
	var p := PanelContainer.new()
	UIWidgets.place(p, ax, 0.0, x, y, w, h)
	add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	p.add_child(v)
	return v

func _gap(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c

## "Title   <  Value  >" row cycling through `values` (saved to Settings[key]); returns the left button.
## The riders on offer in this build (Settings.rider_models(): no Clive in the web build).
func _riders() -> Array:
	return RIDERS.filter(func(r): return Settings.rider_models().has(r[0]))

func _selector(parent: Container, title: String, key: String, values: Array, labels: Array) -> Button:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	var l := UIWidgets.ink_label(title, 18)
	l.custom_minimum_size = Vector2(120, 0)
	h.add_child(l)
	var prev := Button.new()
	prev.text = "<"
	prev.custom_minimum_size = Vector2(40, 40)
	h.add_child(prev)
	var val := UIWidgets.ink_label("", 19, UIWidgets.INK, HORIZONTAL_ALIGNMENT_CENTER)
	val.add_theme_font_override("font", HudKit.bold())
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	val.clip_text = true
	h.add_child(val)
	var nxt := Button.new()
	nxt.text = ">"
	nxt.custom_minimum_size = Vector2(40, 40)
	h.add_child(nxt)
	parent.add_child(h)
	var show := func() -> void:
		var i := maxi(0, values.find(str(Settings.get(key))))
		val.text = str(labels[i])
		# (long names in smaller type, so they are not cut off between the two buttons)
		var n := str(labels[i]).length()
		val.add_theme_font_size_override("font_size", 19 if n <= 14 else (16 if n <= 18 else 14))
	show.call()
	var step := func(d: int) -> void:
		var i := maxi(0, values.find(str(Settings.get(key))))
		Settings.set(key, values[posmod(i + d, values.size())])
		Settings.save_settings()
		show.call()
		_apply()
	prev.pressed.connect(step.bind(-1))
	nxt.pressed.connect(step.bind(1))
	return prev

func _apply() -> void:
	_rider.refresh_look()
	if _sheet != null and is_instance_valid(_sheet):
		_sheet._load_layers()          # (the bike may have changed)
	_update_note()
	changed.emit()

func _update_note() -> void:
	if _kit_note:
		_kit_note.text = "Choose Side view or Rear view below the bike. Team colours use your bib shorts as the third colour."
