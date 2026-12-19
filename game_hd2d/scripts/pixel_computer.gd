extends Control
## Hammerhead Karoo 3–inspired chunky pixel-art cycling head unit.
## Features a 4x integer-pixel octagonal beveled chassis (84x128 art pixels),
## pure bitmap pixel-art typography (PixelFont), pixelated live GPS map,
## Daylight / Dark LCD themes, auto-CLIMBER drawer, and a dedicated pixel Settings Cog
## button that opens the Options & Data Field Modifier.
## Use with preload("res://scripts/pixel_computer.gd").

signal camera_pressed
signal camera_action(action: String, scale: float)
signal pause_pressed
signal trainer_pressed
signal settings_pressed
signal edit_toggled(editing: bool)
signal field_slot_clicked(screen_idx: int, slot_idx: int)
signal map_zoom_cycled
signal map_zoom_stepped(dir: int)
signal screen_changed(screen_idx: int)

const PixelFont := preload("res://scripts/pixel_font.gd")
const PixelShell := preload("res://scripts/pixel_shell.gd")

const CONFIG_PATH := "user://karoo_hud.json"
const CONFIG_VERSION := 4

# Chunky integer-pixel art grid (rendered at 3x / 4x / 5x with NEAREST filtering!)
const SHELL_W := 84
const SHELL_H := 128
# Transparent LCD screen cutout inside SHELL_W x SHELL_H art pixels
const SCR_X0 := 11
const SCR_Y0 := 16
const SCR_X1 := 73
const SCR_Y1 := 106

const ACCENT := Color("f0a52a")
const GOOD := Color("2eb864")

const LAYOUTS := {
	"map_6": {
		"name": "MAP + 6 FIELDS",
		"slots": 6,
		"desc": "Live pixel GPS route map on top with 6 high-contrast data fields below",
	},
	"stats_all": {
		"name": "ALL RIDE STATS (18)",
		"slots": 18,
		"desc": "Complete 3x6 live ride telemetry dashboard with every ride stat on screen",
	},
	"hero_4_prof": {
		"name": "HERO + 4 + PROFILE",
		"slots": 6,
		"desc": "1 big hero field, 2x2 grid, and a bottom elevation profile strip",
	},
	"grid_8": {
		"name": "8-FIELD PRO (2X4)",
		"slots": 8,
		"desc": "Eight balanced data cells in two columns",
	},
	"grid_6": {
		"name": "6-FIELD CLASSIC (2X3)",
		"slots": 6,
		"desc": "Six large, easy-to-read data cells",
	},
	"grid_4": {
		"name": "4-FIELD BIG (2X2)",
		"slots": 4,
		"desc": "Four extra-large high-visibility data cells",
	},
	"map_2": {
		"name": "LARGE MAP + 2",
		"slots": 2,
		"desc": "Large GPS route map on top with 2 customizable fields below",
	},
	"climber_2": {
		"name": "CLIMBER + 2 FIELDS",
		"slots": 2,
		"desc": "Full Karoo CLIMBER profile, 100m grade tiles, and 2 fields",
	},
	"graph_4": {
		"name": "WORKOUT / GRAPH + 4",
		"slots": 4,
		"desc": "Workout interval chart or power zone graph with 4 fields below",
	},
}

const LAYOUT_ORDER := ["map_6", "stats_all", "hero_4_prof", "grid_8", "grid_6", "grid_4", "map_2", "climber_2", "graph_4"]

const FIELD_CATALOG := [
	{"id": "power_3s", "label": "PWR", "full": "POWER 3S", "cat": "POWER", "zone": true},
	{"id": "power_now", "label": "PWR", "full": "POWER INST", "cat": "POWER", "zone": true},
	{"id": "power_avg", "label": "AVG P", "full": "AVG POWER", "cat": "POWER", "zone": false},
	{"id": "power_np", "label": "NP", "full": "NORM POWER", "cat": "POWER", "zone": false},
	{"id": "power_max", "label": "MAX P", "full": "MAX POWER", "cat": "POWER", "zone": false},
	{"id": "wkg", "label": "W/KG", "full": "W / KG", "cat": "POWER", "zone": true},
	{"id": "ftp_pct", "label": "%FTP", "full": "% FTP", "cat": "POWER", "zone": true},
	{"id": "if_val", "label": "IF", "full": "INTENSITY IF", "cat": "POWER", "zone": false},
	{"id": "tss", "label": "TSS", "full": "STRESS TSS", "cat": "POWER", "zone": false},
	{"id": "power_graph", "label": "GRAPH", "full": "PWR GRAPH", "cat": "POWER", "zone": true},
	{"id": "speed", "label": "SPD", "full": "SPEED", "cat": "SPEED", "zone": false},
	{"id": "speed_avg", "label": "AVG S", "full": "AVG SPEED", "cat": "SPEED", "zone": false},
	{"id": "distance", "label": "DIST", "full": "DISTANCE", "cat": "SPEED", "zone": false},
	{"id": "dist_rem", "label": "REM", "full": "TO FINISH", "cat": "SPEED", "zone": false},
	{"id": "lap", "label": "LAP", "full": "LAP", "cat": "SPEED", "zone": false},
	{"id": "grade", "label": "GRAD", "full": "GRADE", "cat": "CLIMB", "zone": true},
	{"id": "elevation", "label": "ELEV", "full": "CLIMBED", "cat": "CLIMB", "zone": false},
	{"id": "elev_profile", "label": "PROF", "full": "PROFILE", "cat": "CLIMB", "zone": false},
	{"id": "next_event", "label": "NEXT", "full": "NEXT UP", "cat": "CLIMB", "zone": false},
	{"id": "hr", "label": "HR", "full": "HEART RATE", "cat": "BODY", "zone": true},
	{"id": "hr_avg", "label": "AVG HR", "full": "AVG HR", "cat": "BODY", "zone": false},
	{"id": "hr_max", "label": "MAX HR", "full": "MAX HR", "cat": "BODY", "zone": false},
	{"id": "cadence", "label": "CAD", "full": "CADENCE", "cat": "BODY", "zone": false},
	{"id": "cadence_avg", "label": "AVG C", "full": "AVG CADENCE", "cat": "BODY", "zone": false},
	{"id": "time", "label": "TIME", "full": "RIDE TIME", "cat": "RIDE", "zone": false},
	{"id": "trainer", "label": "TRN", "full": "TRAINER", "cat": "RIDE", "zone": false},
	{"id": "coins", "label": "COINS", "full": "RIDE COINS", "cat": "RIDE", "zone": false},
	{"id": "kj", "label": "WORK", "full": "WORK (KJ)", "cat": "RIDE", "zone": false},
]

const POSITIONS := ["bottom_right", "bottom_left", "top_right"]
const SIZES := ["compact", "standard", "large"]

static var _shell_tex: ImageTexture = null
static var _pixel_map_mat: ShaderMaterial = null

var config := {}
var screen_idx := 0
var edit_mode := false
var camera_panel_open := false
var cam_info := {"mode": "chase", "dist": 6.6, "height": 2.0, "side": 0.0, "yaw": 0.0, "locked": false}
var _hold_cam_action := ""
var _hold_delay := 0.0
var field_edit_active := false    # true when DATA FIELDS tab is active in the modifier modal
var selected_edit_slot := -1
var climber_drawer_dismissed := false
var climber_drawer_expanded := false

var state: RideState = null
var world: WorldData = null
var metrics := {
	"avg_p": 0.0, "np": 0.0, "max_p": 0.0, "avg_hr": 0.0, "max_hr": 0.0,
	"avg_cad": 0.0, "avg_spd": 0.0, "kj": 0.0, "if_val": 0.0, "tss": 0.0,
	"coins": 0, "coin_mult": 1.0,
	"power_hist": PackedFloat32Array(),
}
var toast_text := ""
var toast_alpha := 0.0
var profile_window_m := 0.0
var street_name := ""

var map_view: HudPanels.MapView
var _map_box: SubViewportContainer
var _map_vp: SubViewport
var _overlay: Control
var _hit_rects: Array = []
var _hover_key := ""
var _pulse := 0.0
var _last_climb_name := ""


static func default_config() -> Dictionary:
	return {
		"v": CONFIG_VERSION,
		"theme": "day",
		"position": "bottom_right",
		"size": "standard",
		"grid_lines": true,
		"zone_colors": true,
		"auto_climber": true,
		"pixel_map": true,
		"screens": [
			{
				"name": "MAP",
				"layout": "map_6",
				"fields": ["speed", "power_3s", "hr", "cadence", "distance", "grade"],
			},
			{
				"name": "STATS",
				"layout": "stats_all",
				"fields": [
					"time", "distance", "elevation",
					"speed", "speed_avg", "grade",
					"power_3s", "power_avg", "power_np",
					"power_max", "wkg", "kj",
					"hr", "hr_avg", "cadence",
					"if_val", "tss", "coins",
				],
			},
			{
				"name": "RIDE",
				"layout": "hero_4_prof",
				"fields": ["power_3s", "speed", "grade", "hr", "cadence", "elev_profile"],
			},
			{
				"name": "CLIMB",
				"layout": "climber_2",
				"fields": ["power_3s", "hr"],
			},
			{
				"name": "POWER",
				"layout": "graph_4",
				"fields": ["power_3s", "power_avg", "hr", "cadence"],
			},
		],
	}


## Chunky 84x128 integer-pixel octagonal beveled chassis texture (scaled 4x = 336x512 NEAREST).
static func _get_shell_texture() -> ImageTexture:
	if _shell_tex == null:
		_shell_tex = PixelShell.get_shell_texture(SHELL_W, SHELL_H, SCR_X0, SCR_Y0, SCR_X1, SCR_Y1)
	return _shell_tex


static func _get_pixel_map_mat() -> ShaderMaterial:
	if _pixel_map_mat != null:
		return _pixel_map_mat
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float pixel_size = 3.0;
void fragment() {
	vec2 tsz = vec2(textureSize(TEXTURE, 0));
	vec2 steps = max(tsz / pixel_size, vec2(1.0));
	vec2 puv = (floor(UV * steps) + 0.5) / steps;
	vec4 c = texture(TEXTURE, puv);
	// Slight crisp retro LCD palette quantization
	c.rgb = floor(c.rgb * 18.0 + 0.5) / 18.0;
	COLOR = c;
}
"""
	_pixel_map_mat = ShaderMaterial.new()
	_pixel_map_mat.shader = sh
	_pixel_map_mat.set_shader_parameter("pixel_size", 3.0)
	return _pixel_map_mat


func _ready() -> void:
	load_config()
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	# Live GPS map inside a SubViewportContainer so we can pixelate the map cleanly!
	_map_box = SubViewportContainer.new()
	_map_box.stretch = true
	_map_box.visible = false
	_map_box.clip_contents = true
	_map_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map_box.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_map_box)

	_map_vp = SubViewport.new()
	_map_vp.transparent_bg = true
	_map_vp.handle_input_locally = false
	_map_vp.gui_disable_input = true
	_map_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_map_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	_map_box.add_child(_map_vp)

	map_view = HudPanels.MapView.new()
	map_view.clip_contents = true
	map_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map_view.zoom_m = float(Settings.hud_map_zoom) if float(Settings.hud_map_zoom) > 0.0 else 1000.0
	_map_vp.add_child(map_view)

	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)

	mouse_exited.connect(func():
		_hover_key = ""
		_hold_cam_action = ""
		queue_redraw())


func load_config() -> void:
	config = default_config()
	if FileAccess.file_exists(CONFIG_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
		if parsed is Dictionary and int(parsed.get("v", 1)) >= CONFIG_VERSION:
			for k in ["theme", "position", "size", "grid_lines", "zone_colors", "auto_climber", "pixel_map", "camera_custom"]:
				if parsed.has(k):
					config[k] = parsed[k]
			if config.get("camera_custom") is Dictionary:
				set_camera_info(config["camera_custom"], false)
			if parsed.get("screens") is Array and not (parsed["screens"] as Array).is_empty():
				var clean: Array = []
				for s in parsed["screens"]:
					if s is Dictionary and LAYOUTS.has(str(s.get("layout", ""))):
						var lay := str(s["layout"])
						var need := int(LAYOUTS[lay]["slots"])
						var flds: Array = []
						for f in (s.get("fields", []) as Array):
							flds.append(str(f))
						while flds.size() < need:
							flds.append("power_3s")
						clean.append({
							"name": str(s.get("name", "SCREEN")).to_upper().left(10),
							"layout": lay,
							"fields": flds.slice(0, need),
						})
				if not clean.is_empty():
					config["screens"] = clean
		else:
			save_config()
	screen_idx = clampi(screen_idx, 0, screens().size() - 1)


func save_config() -> void:
	config["v"] = CONFIG_VERSION
	var f := FileAccess.open(CONFIG_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(config, "\t"))
		f.close()


func reset_config() -> void:
	config = default_config()
	screen_idx = 0
	selected_edit_slot = -1
	save_config()
	_sync_map_rect()
	queue_redraw()


func is_day_theme() -> bool:
	return str(config.get("theme", "day")) == "day"


func screens() -> Array:
	return config.get("screens", [])


func current_screen() -> Dictionary:
	var sc := screens()
	if sc.is_empty():
		return default_config()["screens"][0]
	screen_idx = clampi(screen_idx, 0, sc.size() - 1)
	return sc[screen_idx]


## Exact integer pixel multiples (3x / 4x / 5x) so every pixel block is razor sharp!
func unit_size_px() -> Vector2:
	match str(config.get("size", "standard")):
		"compact":
			return Vector2(SHELL_W * 3, SHELL_H * 3)    # 252 x 384 (exact 3x!)
		"large":
			return Vector2(SHELL_W * 5, SHELL_H * 5)    # 420 x 640 (exact 5x!)
		_:
			return Vector2(SHELL_W * 4, SHELL_H * 4)    # 336 x 512 (exact 4x!)


func next_screen(delta := 1) -> void:
	var n := screens().size()
	if n <= 1:
		return
	screen_idx = posmod(screen_idx + delta, n)
	selected_edit_slot = -1
	_sync_map_rect()
	screen_changed.emit(screen_idx)
	queue_redraw()


func set_screen_index(idx: int) -> void:
	var n := screens().size()
	if n == 0:
		return
	screen_idx = clampi(idx, 0, n - 1)
	selected_edit_slot = -1
	_sync_map_rect()
	screen_changed.emit(screen_idx)
	queue_redraw()


func set_screen_layout(idx: int, layout_id: String) -> void:
	if not LAYOUTS.has(layout_id) or idx < 0 or idx >= screens().size():
		return
	var sc: Dictionary = screens()[idx]
	sc["layout"] = layout_id
	var need := int(LAYOUTS[layout_id]["slots"])
	var flds: Array = sc.get("fields", [])
	var fallbacks := ["speed", "power_3s", "hr", "cadence", "distance", "grade", "elevation", "time"]
	while flds.size() < need:
		flds.append(fallbacks[flds.size() % fallbacks.size()])
	sc["fields"] = flds.slice(0, need)
	selected_edit_slot = -1
	save_config()
	_sync_map_rect()
	queue_redraw()


func set_field(idx: int, slot: int, field_id: String) -> void:
	if idx < 0 or idx >= screens().size():
		return
	var sc: Dictionary = screens()[idx]
	var flds: Array = sc.get("fields", [])
	if slot >= 0 and slot < flds.size():
		flds[slot] = field_id
		save_config()
		queue_redraw()


func add_screen() -> void:
	if screens().size() >= 8:
		return
	var num := screens().size() + 1
	screens().append({
		"name": "CUSTOM %d" % num,
		"layout": "grid_6",
		"fields": ["speed", "power_3s", "hr", "cadence", "distance", "grade"],
	})
	screen_idx = screens().size() - 1
	selected_edit_slot = -1
	save_config()
	_sync_map_rect()
	screen_changed.emit(screen_idx)
	queue_redraw()


func delete_current_screen() -> void:
	if screens().size() <= 1:
		return
	screens().remove_at(screen_idx)
	screen_idx = clampi(screen_idx, 0, screens().size() - 1)
	selected_edit_slot = -1
	save_config()
	_sync_map_rect()
	screen_changed.emit(screen_idx)
	queue_redraw()


func set_edit_mode(on: bool) -> void:
	if edit_mode == on:
		return
	edit_mode = on
	field_edit_active = on
	if not edit_mode:
		selected_edit_slot = -1
	edit_toggled.emit(edit_mode)
	_sync_map_rect()
	queue_redraw()


func set_camera_panel_open(on: bool) -> void:
	if camera_panel_open == on:
		return
	camera_panel_open = on
	_hold_cam_action = ""
	_sync_map_rect()
	queue_redraw()


func set_camera_info(info: Dictionary, persist := false) -> void:
	for k in ["mode", "dist", "height", "side", "yaw", "locked"]:
		if info.has(k):
			cam_info[k] = info[k]
	if persist:
		config["camera_custom"] = cam_info.duplicate()
		save_config()
	queue_redraw()


func saved_camera_state() -> Dictionary:
	var d = config.get("camera_custom")
	return d if d is Dictionary else {}


func set_field_edit_active(on: bool) -> void:
	field_edit_active = on and edit_mode
	if not field_edit_active:
		selected_edit_slot = -1
	queue_redraw()


func set_world_data(w: WorldData) -> void:
	world = w
	if map_view != null:
		map_view.set_world(w)
		var is_velo := w != null and (w.kind == "velodrome" or str(w.manifest.get("kind", "")) == "velodrome")
		var velo_zoom := 235.0 if (w != null and w.length > 350.0) else 135.0
		map_view.zoom_m = velo_zoom if is_velo else (float(Settings.hud_map_zoom) if float(Settings.hud_map_zoom) > 0.0 else 1000.0)
		map_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_sync_map_rect()
	queue_redraw()


func _process(dt: float) -> void:
	if not is_visible_in_tree():
		return
	_pulse += dt
	if _hold_cam_action != "":
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_hold_cam_action = ""
		else:
			_hold_delay -= dt
			if _hold_delay <= 0.0:
				camera_action.emit(_hold_cam_action, dt * 4.5)
	var climb_name := ""
	if state != null and state.current_climb is Dictionary:
		climb_name = str(state.current_climb.get("name", ""))
	if climb_name != _last_climb_name:
		_last_climb_name = climb_name
		climber_drawer_dismissed = false
		climber_drawer_expanded = false
	if _map_box != null and _map_box.visible and map_view != null and state != null:
		map_view.pos = state.pos
		map_view.pos_s = state.route_s
		map_view.advance(dt)
		map_view.queue_redraw()
	if field_edit_active or toast_alpha > 0.0:
		queue_redraw()


func _sx() -> float:
	return size.x / float(SHELL_W)


func _sy() -> float:
	return size.y / float(SHELL_H)


func _screen_rect() -> Rect2:
	return Rect2(
		roundf(float(SCR_X0) * _sx()),
		roundf(float(SCR_Y0) * _sy()),
		roundf(float(SCR_X1 - SCR_X0) * _sx()),
		roundf(float(SCR_Y1 - SCR_Y0) * _sy()))


func activate_workout_screen() -> void:
	var scs := screens()
	for i in scs.size():
		if str((scs[i] as Dictionary).get("layout", "")) == "graph_4":
			set_screen_index(i)
			return


func _has_active_workout() -> bool:
	return state != null and state.workout is Dictionary and (state.workout as Dictionary).get("session") != null


func _content_rect() -> Rect2:
	var sr := _screen_rect()
	var top_bar := roundf(6.0 * _sy())
	var wk_ribbon := 0.0
	if _has_active_workout() and str(current_screen().get("layout", "")) != "graph_4":
		wk_ribbon = roundf(6.5 * _sy())
	return Rect2(sr.position.x, sr.position.y + top_bar + wk_ribbon, sr.size.x, sr.size.y - top_bar - wk_ribbon)


func _is_climber_drawer_active() -> bool:
	if edit_mode or camera_panel_open or climber_drawer_dismissed:
		return false
	if not bool(config.get("auto_climber", true)):
		return false
	if str(current_screen().get("layout", "")) == "climber_2":
		return false
	return state != null and state.current_climb is Dictionary


func _sync_map_rect() -> void:
	if _map_box == null or map_view == null:
		return
	var lay := str(current_screen().get("layout", ""))
	var is_map := lay == "map_6" or lay == "map_2"
	var show_map := is_map and not camera_panel_open and not (climber_drawer_expanded and _is_climber_drawer_active())
	_map_box.visible = show_map
	if show_map:
		var cr := _content_rect()
		var frac := 0.44 if lay == "map_6" else 0.64
		var mh := roundf(cr.size.y * frac)
		_map_box.position = cr.position
		_map_box.size = Vector2(cr.size.x, mh)
		_map_box.material = _get_pixel_map_mat() if bool(config.get("pixel_map", true)) else null
		map_view.position = Vector2.ZERO
		map_view.size = Vector2(cr.size.x, mh)
		map_view.queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var pos := (event as InputEventMouseMotion).position
		var found := ""
		for h in _hit_rects:
			if (h["rect"] as Rect2).has_point(pos):
				found = "%s:%d" % [str(h["kind"]), int(h["idx"])]
				break
		if found != _hover_key:
			_hover_key = found
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if found != "" else Control.CURSOR_ARROW
			queue_redraw()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			if mb.button_index == MOUSE_BUTTON_LEFT and _hold_cam_action != "":
				_hold_cam_action = ""
				queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			var dir := 1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1
			if camera_panel_open:
				camera_action.emit("zoom_in" if dir > 0 else "zoom_out", 1.0)
			elif _map_box != null and _map_box.visible and Rect2(_map_box.position, _map_box.size).has_point(mb.position):
				map_zoom_stepped.emit(dir)
			else:
				next_screen(-1 if dir > 0 else 1)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			for i in range(_hit_rects.size() - 1, -1, -1):
				var h: Dictionary = _hit_rects[i]
				if (h["rect"] as Rect2).has_point(mb.position):
					_handle_hit(str(h["kind"]), int(h["idx"]))
					accept_event()
					return


func _handle_hit(kind: String, idx: int) -> void:
	match kind:
		"prev_screen":
			camera_panel_open = false
			next_screen(-1)
		"next_screen":
			camera_panel_open = false
			next_screen(1)
		"dot":
			camera_panel_open = false
			set_screen_index(idx)
		"edit":
			set_edit_mode(not edit_mode)
		"trainer":
			trainer_pressed.emit()
		"camera":
			set_camera_panel_open(not camera_panel_open)
		"cam_done":
			set_camera_panel_open(false)
		"cam_preset_chase":
			camera_action.emit("preset:chase", 1.0)
		"cam_preset_side":
			camera_action.emit("preset:side", 1.0)
		"cam_preset_custom":
			camera_action.emit("preset:custom", 1.0)
		"cam_lock":
			camera_action.emit("toggle_lock", 1.0)
		"cam_reset":
			camera_action.emit("reset", 1.0)
		"cam_up", "cam_down", "cam_left", "cam_right", "cam_twist_l", "cam_twist_r", "cam_zin", "cam_zout":
			var act: String = str({
				"cam_up": "up", "cam_down": "down",
				"cam_left": "left", "cam_right": "right",
				"cam_twist_l": "twist_left", "cam_twist_r": "twist_right",
				"cam_zin": "zoom_in", "cam_zout": "zoom_out",
			}[kind])
			camera_action.emit(act, 1.0)
			if not bool(cam_info.get("locked", false)):
				_hold_cam_action = act
				_hold_delay = 0.24
		"pause":
			pause_pressed.emit()
		"settings":
			settings_pressed.emit()
		"map":
			map_zoom_cycled.emit()
		"drawer_toggle":
			climber_drawer_expanded = not climber_drawer_expanded
			_sync_map_rect()
			queue_redraw()
		"drawer_close":
			climber_drawer_dismissed = true
			climber_drawer_expanded = false
			_sync_map_rect()
			queue_redraw()
		"slot":
			if field_edit_active:
				selected_edit_slot = idx
				field_slot_clicked.emit(screen_idx, idx)
				queue_redraw()
			else:
				var flds: Array = current_screen().get("fields", [])
				if idx >= 0 and idx < flds.size() and str(flds[idx]) == "elev_profile":
					profile_window_m = 0.0 if profile_window_m > 0.0 else 5000.0
					queue_redraw()


# --------------------------------------------------------------------------- drawing
func _px_rect(r: Rect2, fill: Color, border := Color(0, 0, 0, 0), bw := 2.0) -> void:
	var rr := Rect2(r.position.round(), r.size.round())
	draw_rect(rr, fill)
	if border.a > 0.01 and bw > 0.0:
		draw_rect(rr, border, false, bw)


func _draw() -> void:
	_hit_rects.clear()
	_sync_map_rect()

	var sx := _sx()
	var sy := _sy()
	var sr := _screen_rect()
	var cr := _content_rect()
	var day := is_day_theme()

	# 0. Chunky 84x128 integer-pixel octagonal hardware chassis (NEAREST filtered)
	draw_texture_rect(_get_shell_texture(), Rect2(Vector2.ZERO, size), false)

	# 1. Interactive hit areas + hover highlight for the 4 chunky pixel side hardware buttons
	var side_specs := [
		[Rect2(1 * sx, 32 * sy, 3 * sx, 19 * sy), "prev_screen", 0],
		[Rect2(1 * sx, 79 * sy, 3 * sx, 20 * sy), "edit", 0],
		[Rect2(size.x - 4 * sx, 32 * sy, 3 * sx, 19 * sy), "next_screen", 0],
		[Rect2(size.x - 4 * sx, 79 * sy, 3 * sx, 20 * sy), "pause", 0],
	]
	for sp in side_specs:
		var r: Rect2 = sp[0]
		_hit_rects.append({"rect": r.grow(4.0), "kind": str(sp[1]), "idx": int(sp[2])})
		var key := "%s:%d" % [str(sp[1]), int(sp[2])]
		if _hover_key == key or (str(sp[1]) == "edit" and edit_mode):
			draw_rect(r, Color(ACCENT, 0.62))

	# 2. LCD Background fill
	draw_rect(sr, Color("eef4f8") if day else Color("101720"))

	# 3. Top slate-blue Karoo status bar with pixel icons & pixel clock
	var top_bar_h := roundf(6.0 * sy)
	_draw_status_bar(Rect2(sr.position.x, sr.position.y, sr.size.x, top_bar_h))

	# 3b. Persistent compact ERG Workout Ribbon when a workout is active on any non-workout screen
	if _has_active_workout() and str(current_screen().get("layout", "")) != "graph_4":
		_draw_workout_ribbon(Rect2(sr.position.x, sr.position.y + top_bar_h, sr.size.x, cr.position.y - (sr.position.y + top_bar_h)))

	# 4. Active Screen Layout
	var sc := current_screen()
	var lay := str(sc.get("layout", "map_6"))
	var flds: Array = sc.get("fields", [])
	var drawer_on := _is_climber_drawer_active()

	if camera_panel_open:
		_draw_camera_panel(cr)
	elif not (drawer_on and climber_drawer_expanded):
		match lay:
			"map_6":
				_draw_layout_map_grid(cr, flds, 0.44, 2, 3)
			"stats_all":
				_draw_layout_grid(cr, flds, 3, 6)
			"map_2":
				_draw_layout_map_grid(cr, flds, 0.64, 2, 1)
			"hero_4_prof":
				_draw_layout_hero_4_prof(cr, flds)
			"grid_8":
				_draw_layout_grid(cr, flds, 2, 4)
			"grid_6":
				_draw_layout_grid(cr, flds, 2, 3)
			"grid_4":
				_draw_layout_grid(cr, flds, 2, 2)
			"climber_2":
				_draw_layout_climber_2(cr, flds)
			"graph_4":
				_draw_layout_graph_4(cr, flds)

	# 5. Chunky pixel-art bezel control bar (including dedicated Settings Cog button!)
	var chin_y := sr.end.y + roundf(1.8 * sy)
	var chin_h := clampf(roundf(6.5 * sy), 20.0, 32.0)
	_draw_bezel_controls(Rect2(sr.position.x, chin_y, sr.size.x, chin_h))

	# 6. Overlay redraw (draws pixel map nav pill, CLIMBER drawer, toast, edit banner ABOVE map)
	if _overlay != null:
		_overlay.queue_redraw()


func _draw_overlay() -> void:
	if _overlay == null:
		return
	var sr := _screen_rect()
	var cr := _content_rect()
	var drawer_on := _is_climber_drawer_active()
	var px_ui := maxf(1.0, roundf(_sx() * 0.5))

	# Crisp pixel map divider + compact pixel nav pill over live pixelated map
	if _map_box != null and _map_box.visible:
		var mr := Rect2(_map_box.position, _map_box.size)
		_overlay.draw_line(Vector2(mr.position.x, mr.end.y), Vector2(mr.end.x, mr.end.y), Color("526578"), 2.0)
		var pill_w := clampf(roundf(mr.size.x * 0.48), 96.0, 148.0)
		var pill_h := roundf(10.0 * px_ui)
		var pill := Rect2(roundf(mr.position.x + (mr.size.x - pill_w) * 0.5), mr.position.y + 4.0, pill_w, pill_h)
		_overlay.draw_rect(pill, Color(0.18, 0.25, 0.34, 0.94))
		_overlay.draw_rect(pill, Color("0f141a"), false, 2.0)
		PixelFont.draw_icon_centered(_overlay, "turn_left", Rect2(pill.position.x + 2, pill.position.y, 18, pill.size.y), maxf(1.0, px_ui * 0.85), Color.WHITE)
		var bar_r := Rect2(pill.position.x + 22.0, pill.position.y + 4.0, pill.size.x - 28.0, pill.size.y - 8.0)
		if street_name != "":
			var st_px := maxf(1.0, floorf(_sx() * 0.35))
			var st_txt := PixelFont.fit(street_name.to_upper(), st_px, bar_r.size.x)
			PixelFont.draw(_overlay, Vector2(bar_r.position.x, pill.position.y + roundf((pill.size.y - 7.0 * st_px) * 0.5)), st_txt, st_px, Color("eaf2fa"))
		else:
			var prog := 0.25
			if state != null and state.total_distance > 1.0:
				prog = clampf(state.progress_dist / state.total_distance, 0.15, 1.0)
			_overlay.draw_rect(bar_r, Color("485d73"))
			_overlay.draw_rect(Rect2(bar_r.position, Vector2(roundf(bar_r.size.x * prog), bar_r.size.y)), Color("eaf2fa"))
			_overlay.draw_rect(bar_r, Color("141c24"), false, 2.0)

	# Auto-CLIMBER drawer (drawn above map_view)
	if drawer_on:
		if climber_drawer_expanded:
			_draw_climber_panel_on(_overlay, cr, true)
		else:
			var dh := roundf(cr.size.y * 0.52)
			_draw_climber_panel_on(_overlay, Rect2(cr.position.x, cr.end.y - dh, cr.size.x, dh), true)

	# Toast notification banner inside top of LCD
	if toast_alpha > 0.01 and toast_text != "":
		var tr := Rect2(cr.position.x + 4, cr.position.y + 4, cr.size.x - 8, 22)
		_overlay.draw_rect(tr, Color(0.11, 0.17, 0.24, 0.96 * toast_alpha))
		_overlay.draw_rect(tr, Color(ACCENT, toast_alpha), false, 2.0)
		var t_px := maxf(1.0, floorf(_sx() * 0.4))
		var t_txt := PixelFont.fit(toast_text.to_upper(), t_px, tr.size.x - 10)
		PixelFont.draw(_overlay, Vector2(tr.position.x + 5, tr.position.y + roundf((tr.size.y - 7.0 * t_px) * 0.5)), t_txt, t_px, Color(1, 1, 1, toast_alpha))

	# Active field-swap badge tucked cleanly in dark upper glass bezel (zero field overlap!)
	if field_edit_active:
		var er := Rect2(sr.position.x + 4, sr.position.y - 22, sr.size.x - 8, 18)
		_overlay.draw_rect(er, Color(0.95, 0.66, 0.16, 0.98))
		_overlay.draw_rect(er, Color("0f141a"), false, 2.0)
		var e_px := maxf(1.0, floorf(_sx() * 0.38))
		PixelFont.draw(_overlay, Vector2(er.position.x, er.position.y + roundf((er.size.y - 7.0 * e_px) * 0.5)),
			"TAP FIELD TO MODIFY", e_px, Color("0f141a"), HORIZONTAL_ALIGNMENT_CENTER, er.size.x)


func _draw_status_bar(r: Rect2) -> void:
	var px := maxf(1.0, roundf(_sx() * 0.5))    # 2px at standard 4x scale
	draw_rect(r, Color("384d61") if is_day_theme() else Color("17222f"))
	# Stepped diagonal glass reflection
	draw_colored_polygon(PackedVector2Array([
		r.position,
		r.position + Vector2(roundf(r.size.x * 0.62), 0),
		r.position + Vector2(roundf(r.size.x * 0.54), r.size.y),
		r.position + Vector2(0, r.size.y),
	]), Color(1, 1, 1, 0.06))
	draw_rect(Rect2(r.position.x, r.end.y - 2.0, r.size.x, 2.0), Color("1b2733"))

	# Chunky pixel battery icon (left)
	var bx := r.position.x + 6.0
	var by := r.position.y + roundf((r.size.y - 5.0 * px) * 0.5)
	draw_rect(Rect2(bx, by, 9.0 * px, 5.0 * px), Color("243444"))
	draw_rect(Rect2(bx, by, 9.0 * px, 5.0 * px), Color("dce6f0"), false, px)
	draw_rect(Rect2(bx + 9.0 * px, by + px, px, 3.0 * px), Color("dce6f0"))
	draw_rect(Rect2(bx + px, by + px, 5.0 * px, 3.0 * px), Color("eef6ff"))

	# Chunky pixel signal / satellite icon
	PixelFont.draw_icon_centered(self, "signal", Rect2(bx + 12.0 * px, r.position.y, 9.0 * px, r.size.y), px, Color("dce6f0"))

	# Center: crisp pixel screen label
	var sc_name := str(current_screen().get("name", "MAP")).to_upper()
	var mid_px := maxf(1.0, floorf(_sx() * 0.40))
	var mid_txt := "%s %dCR" % [sc_name, int(metrics.get("coins", 0))]
	var mid_w := r.size.x - 108.0 * (_sx() / 4.0)
	if mid_w > 32.0:
		PixelFont.draw(self, Vector2(r.position.x + 48.0 * (_sx() / 4.0), r.position.y + roundf((r.size.y - 7.0 * mid_px) * 0.5)),
			PixelFont.fit(mid_txt, mid_px, mid_w), mid_px, Color("d4e2ef"), HORIZONTAL_ALIGNMENT_CENTER, mid_w)

	# Right: crisp pixel clock (e.g. "10:24" or "0:10:24")
	var clock_txt := ""
	if state != null and state.elapsed_time > 0.5:
		clock_txt = HudKit.time_text(state.elapsed_time)
	else:
		var dt := Time.get_time_dict_from_system()
		clock_txt = "%02d:%02d" % [int(dt["hour"]), int(dt["minute"])]
	var clk_px := px
	PixelFont.draw(self, Vector2(r.position.x, r.position.y + roundf((r.size.y - 7.0 * clk_px) * 0.5)),
		clock_txt, clk_px, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 6.0)


func _draw_bezel_controls(r: Rect2) -> void:
	# Left: chunky pixel page arrows + square pixel page dots
	# Right: prominent pixel SETTINGS COG button + pixel Trainer / Camera / Pause icon buttons!
	var k := _sx() / 4.0
	var px := maxf(1.0, roundf(2.0 * k))
	var bh := clampf(roundf(r.size.y), 20.0, 32.0)
	var cy := roundf(r.position.y)
	var x := roundf(r.position.x)

	var arr_w := roundf(20.0 * k)
	_draw_icon_btn(Rect2(x, cy, arr_w, bh), "left", "prev_screen", 0, false, px)
	x += arr_w + roundf(4.0 * k)

	var n := screens().size()
	var dot_sz := roundf(6.0 * k)
	var dot_step := roundf(9.0 * k)
	for i in n:
		var dr := Rect2(x, cy + roundf((bh - dot_sz) * 0.5), dot_sz, dot_sz)
		draw_rect(dr, ACCENT if i == screen_idx else Color("4a5766"))
		_hit_rects.append({"rect": dr.grow(3.0), "kind": "dot", "idx": i})
		x += dot_step

	_draw_icon_btn(Rect2(x + roundf(1.0 * k), cy, arr_w, bh), "right", "next_screen", 0, false, px)

	# Right cluster: Pause, Camera, Trainer, and the chunky Settings COG button!
	var rx := roundf(r.end.x)
	var btn_w := roundf(26.0 * k)
	var cog_w := roundf(30.0 * k)
	var gap := roundf(4.0 * k)
	var pause_icon := "play" if (state != null and state.paused) else "pause"
	var right_btns := [
		[pause_icon, "pause", btn_w, state != null and state.paused],
		["cam", "camera", btn_w, camera_panel_open],
		["bolt", "trainer", btn_w, false],
		["cog", "edit", cog_w, edit_mode],
	]
	for b in right_btns:
		var bw := float(b[2])
		rx -= bw
		var br := Rect2(rx, cy, bw, bh)
		_draw_icon_btn(br, str(b[0]), str(b[1]), 0, bool(b[3]), px)
		if str(b[1]) == "camera" and bool(cam_info.get("locked", false)):
			var ds := maxf(4.0, roundf(4.0 * k))
			draw_rect(Rect2(br.end.x - ds - 2.0, br.position.y + 2.0, ds, ds), GOOD)
		rx -= gap


func _draw_icon_btn(r: Rect2, icon_name: String, kind: String, idx: int, active := false, px := 2.0) -> void:
	var key := "%s:%d" % [kind, idx]
	var hov := _hover_key == key
	var is_cog := kind == "edit"
	var fill := ACCENT if active else (Color("354354") if hov else (Color("24303e") if is_cog else Color("1c242e")))
	var border := Color("ffe082") if (active or hov) else (Color("6f8399") if is_cog else Color("3c4857"))
	var fg := Color("0f141a") if active else (Color("ffd66b") if is_cog else Color("e0ebf5"))
	_px_rect(r, fill, border, 2.0)
	PixelFont.draw_icon_centered(self, icon_name, r, px, fg)
	_hit_rects.append({"rect": r, "kind": kind, "idx": idx})


# --------------------------------------------------------------------------- layouts
func _draw_layout_map_grid(cr: Rect2, flds: Array, map_frac: float, cols: int, rows: int) -> void:
	var mh := roundf(cr.size.y * map_frac)
	var mr := Rect2(cr.position.x, cr.position.y, cr.size.x, mh)
	var day := is_day_theme()
	draw_rect(mr, Color("cde3be") if day else Color("101924"))
	if day:
		draw_rect(Rect2(mr.position.x, mr.position.y + roundf(mh * 0.14), mr.size.x, roundf(mh * 0.34)), Color("bfd9af"))
		draw_rect(Rect2(mr.position.x, mr.position.y + roundf(mh * 0.62), mr.size.x, roundf(mh * 0.24)), Color("b4d1a3"))
	_hit_rects.append({"rect": mr, "kind": "map", "idx": 0})

	var grid_r := Rect2(cr.position.x, cr.position.y + mh, cr.size.x, cr.size.y - mh)
	_draw_layout_grid(grid_r, flds, cols, rows)


func _draw_layout_hero_4_prof(cr: Rect2, flds: Array) -> void:
	var hero_h := roundf(cr.size.y * 0.28)
	var prof_h := roundf(cr.size.y * 0.25)
	var mid_h := cr.size.y - hero_h - prof_h
	var row_h := roundf(mid_h * 0.5)
	var col_w := roundf(cr.size.x * 0.5)

	_draw_field_slot(Rect2(cr.position.x, cr.position.y, cr.size.x, hero_h), 0, _fld(flds, 0), true)
	var y1 := cr.position.y + hero_h
	_draw_field_slot(Rect2(cr.position.x, y1, col_w, row_h), 1, _fld(flds, 1))
	_draw_field_slot(Rect2(cr.position.x + col_w, y1, cr.size.x - col_w, row_h), 2, _fld(flds, 2))
	var y2 := y1 + row_h
	_draw_field_slot(Rect2(cr.position.x, y2, col_w, row_h), 3, _fld(flds, 3))
	_draw_field_slot(Rect2(cr.position.x + col_w, y2, cr.size.x - col_w, row_h), 4, _fld(flds, 4))
	var y3 := y2 + row_h
	_draw_field_slot(Rect2(cr.position.x, y3, cr.size.x, cr.end.y - y3), 5, _fld(flds, 5))


func _draw_layout_grid(cr: Rect2, flds: Array, cols: int, rows: int) -> void:
	var cw := cr.size.x / float(cols)
	var ch := cr.size.y / float(rows)
	var idx := 0
	for r in rows:
		for c in cols:
			var x0 := roundf(cr.position.x + float(c) * cw)
			var y0 := roundf(cr.position.y + float(r) * ch)
			var x1 := roundf(cr.position.x + float(c + 1) * cw)
			var y1 := roundf(cr.position.y + float(r + 1) * ch)
			_draw_field_slot(Rect2(x0, y0, x1 - x0, y1 - y0), idx, _fld(flds, idx), rows <= 2 and cr.size.y > 180.0)
			idx += 1


func _draw_layout_climber_2(cr: Rect2, flds: Array) -> void:
	var ch := roundf(cr.size.y * 0.70)
	_draw_climber_panel(Rect2(cr.position.x, cr.position.y, cr.size.x, ch), false)
	var by := cr.position.y + ch
	var bh := cr.end.y - by
	var cw := roundf(cr.size.x * 0.5)
	_draw_field_slot(Rect2(cr.position.x, by, cw, bh), 0, _fld(flds, 0))
	_draw_field_slot(Rect2(cr.position.x + cw, by, cr.size.x - cw, bh), 1, _fld(flds, 1))


func _draw_layout_graph_4(cr: Rect2, flds: Array) -> void:
	var gh := roundf(cr.size.y * 0.44)
	var gr := Rect2(cr.position.x, cr.position.y, cr.size.x, gh)
	if state != null and state.workout is Dictionary:
		_draw_workout_panel(gr, state.workout)
	else:
		_draw_power_graph_panel(gr)
	var grid_r := Rect2(cr.position.x, cr.position.y + gh, cr.size.x, cr.size.y - gh)
	_draw_layout_grid(grid_r, flds, 2, 2)


func _fld(flds: Array, i: int) -> String:
	return str(flds[i]) if i < flds.size() else "power_3s"


# --------------------------------------------------------------------------- pixel field renderer
func _draw_field_slot(r: Rect2, slot_idx: int, field_id: String, large := false) -> void:
	var day := is_day_theme()
	var data := _eval_field(field_id)
	var zone_col: Color = data.get("zone_color", Color(0, 0, 0, 0))
	var use_zone: bool = bool(config.get("zone_colors", true)) and zone_col.a > 0.01
	var show_grid: bool = bool(config.get("grid_lines", true))

	var is_sel_edit := field_edit_active and selected_edit_slot == slot_idx
	var key := "slot:%d" % slot_idx
	var hov := _hover_key == key

	var bg := Color("f0f5f9") if day else Color("141d28")
	if use_zone:
		bg = bg.lerp(zone_col, 0.08 if day else 0.22)
	if hov and field_edit_active:
		bg = bg.darkened(0.09) if day else bg.lightened(0.14)

	var grid_col := Color("8ca0b4") if day else Color("2b3c50")
	var border := Color(0, 0, 0, 0)
	var bw := 0.0
	if is_sel_edit:
		border = Color("e89614")
		bw = 4.0
	elif field_edit_active:
		var a := 0.62 + 0.32 * sin(_pulse * 5.0 + float(slot_idx))
		border = Color(0.95, 0.65, 0.12, a)
		bw = 2.0
	elif show_grid:
		border = grid_col
		bw = 2.0

	_px_rect(r, bg, border, bw)

	# Chunky 4px top zone color bar
	if use_zone:
		draw_rect(Rect2(r.position.x + 2, r.position.y + 2, r.size.x - 4, 4.0), zone_col)

	_hit_rects.append({"rect": r, "kind": "slot", "idx": slot_idx})

	if field_id == "elev_profile":
		_draw_inline_profile(r)
		return
	if field_id == "power_graph":
		_draw_power_graph_panel(r, true)
		return

	# Pure bitmap pixel typography: label top-left, unit top-right, HUGE chunky 6x8 pixel value!
	var lbl := str(data.get("label", field_id.to_upper()))
	var unit := str(data.get("unit", ""))
	var val := str(data.get("value", "--"))
	var sub := str(data.get("sub", ""))
	var top_right := unit if unit != "" else sub

	var lbl_col := Color("101720") if day else Color("9db2c8")
	var unit_col := Color("273545") if day else Color("8da5bd")
	var val_col := Color("090d12") if day else Color("f6faff")
	if field_id == "grade" and use_zone and not day:
		val_col = zone_col.lightened(0.25)

	var compact := r.size.y < 68.0
	var lbl_px := 1.0 if r.size.x < 96.0 else 2.0
	var pad_x := 6.0
	var top_y := r.position.y + (7.0 if use_zone else 5.0)
	PixelFont.draw(self, Vector2(r.position.x + pad_x, top_y), lbl, lbl_px, lbl_col)
	if top_right != "":
		var unit_px := 1.0 if (compact and PixelFont.measure(top_right, 2.0) > r.size.x * 0.44) else lbl_px
		PixelFont.draw(self, Vector2(r.position.x + pad_x, top_y), top_right, unit_px, unit_col,
			HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - pad_x * 2.0)

	# Choose the largest exact integer pixel scale (2..6) that fits comfortably inside the cell!
	var avail_h := r.size.y - (7.0 * lbl_px + (16.0 if large else 10.0))
	var max_px := clampi(int(floor(avail_h / 8.0)), 1, 6 if large else 4)
	var val_px := float(max_px)
	var avail_w := r.size.x - pad_x * 2.0
	var use_big := val_px >= 2.0 and r.size.x >= 92.0
	while val_px > 2.0 and PixelFont.measure(val, val_px, use_big) > avail_w:
		val_px -= 1.0
	if use_big and PixelFont.measure(val, val_px, true) > avail_w:
		use_big = false
		val_px = 2.0 if PixelFont.measure(val, 2.0, false) <= avail_w else 1.0
	elif not use_big:
		val_px = 2.0 if (avail_h >= 16.0 and PixelFont.measure(val, 2.0, false) <= avail_w) else 1.0

	var val_h := (8.0 if use_big else 7.0) * val_px
	var val_y := r.end.y - val_h - (10.0 if large else 4.0)
	PixelFont.draw(self, Vector2(r.position.x + pad_x, val_y), val, val_px, val_col,
		HORIZONTAL_ALIGNMENT_RIGHT, avail_w, use_big)

	# Chunky pixel power zone bar along bottom of Hero cells
	if large and (field_id == "power_3s" or field_id == "power_now" or field_id == "ftp_pct") and state != null:
		var p_val := float(state.power3s) if state.power3s != null else state.power
		var frac := clampf(p_val / maxf(float(Settings.ftp) * 1.4, 1.0), 0.0, 1.0)
		var bar_r := Rect2(r.position.x + 6, r.end.y - 7, r.size.x - 12, 4)
		draw_rect(bar_r, Color(0, 0, 0, 0.14) if day else Color(1, 1, 1, 0.14))
		var fw := floorf(bar_r.size.x * frac / 4.0) * 4.0
		draw_rect(Rect2(bar_r.position, Vector2(fw, bar_r.size.y)), zone_col if use_zone else ACCENT)


func eval_stat(field_id: String) -> Dictionary:
	return _eval_field(field_id)


func _eval_field(field_id: String) -> Dictionary:
	var imp := HudKit.imperial()
	var st := state
	var ftp := maxf(float(Settings.ftp), 1.0)
	var mhr := maxf(float(Settings.max_hr), 1.0)
	match field_id:
		"power_3s":
			var p = st.power3s if st != null else null
			var z: int = st.zone if st != null else 0
			return {"label": "PWR", "value": str(p) if p != null else "--", "unit": "W",
				"sub": "Z%d" % z if z > 0 else "",
				"zone_color": UIWidgets.POWER_ZONE_COLORS[clampi(z - 1, 0, 5)] if z > 0 else Color(0, 0, 0, 0)}
		"power_now":
			var pw := int(round(st.power)) if st != null else 0
			var z := UIWidgets.power_zone(float(pw), ftp) if pw > 0 else 0
			return {"label": "PWR", "value": str(pw) if st != null else "--", "unit": "W",
				"zone_color": UIWidgets.POWER_ZONE_COLORS[clampi(z - 1, 0, 5)] if z > 0 else Color(0, 0, 0, 0)}
		"power_avg":
			var ap := int(round(float(metrics.get("avg_p", 0.0))))
			return {"label": "AVG P", "value": str(ap) if ap > 0 else "--", "unit": "W"}
		"power_np":
			var np := int(round(float(metrics.get("np", 0.0))))
			return {"label": "NP", "value": str(np) if np > 0 else "--", "unit": "W"}
		"power_max":
			var mp := int(round(float(metrics.get("max_p", 0.0))))
			return {"label": "MAX P", "value": str(mp) if mp > 0 else "--", "unit": "W"}
		"if_val":
			var iv := float(metrics.get("if_val", 0.0))
			return {"label": "IF", "value": ("%.2f" % iv) if iv > 0.001 else "--", "unit": ""}
		"tss":
			var tv := int(round(float(metrics.get("tss", 0.0))))
			return {"label": "TSS", "value": str(tv) if tv > 0 else "--", "unit": ""}
		"wkg":
			var wkg = st.wkg if st != null else null
			var z: int = st.zone if st != null else 0
			return {"label": "W/KG", "value": "%.2f" % float(wkg) if wkg != null else "--", "unit": "W/kg",
				"zone_color": UIWidgets.POWER_ZONE_COLORS[clampi(z - 1, 0, 5)] if z > 0 else Color(0, 0, 0, 0)}
		"ftp_pct":
			var p = st.power3s if st != null else null
			var z: int = st.zone if st != null else 0
			var pct := int(round(float(p) / ftp * 100.0)) if p != null else 0
			return {"label": "%FTP", "value": ("%d%%" % pct) if p != null else "--", "unit": "%",
				"zone_color": UIWidgets.POWER_ZONE_COLORS[clampi(z - 1, 0, 5)] if z > 0 else Color(0, 0, 0, 0)}
		"speed":
			var spd := (st.speed * (2.23694 if imp else 3.6)) if st != null else 0.0
			return {"label": "SPD", "value": "%.1f" % spd, "unit": "mph" if imp else "km/h"}
		"speed_avg":
			var aspd := float(metrics.get("avg_spd", 0.0))
			return {"label": "AVG S", "value": "%.1f" % aspd, "unit": "mph" if imp else "km/h"}
		"distance":
			var dm := (st.progress_dist if st.journey else st.distance) if st != null else 0.0
			return {"label": "DIST", "value": "%.1f" % HudKit.dist(dm), "unit": HudKit.dist_unit()}
		"dist_rem":
			var rem := maxf(0.0, st.total_distance - st.progress_dist) if st != null else 0.0
			return {"label": "REM", "value": "%.1f" % HudKit.dist(rem), "unit": HudKit.dist_unit()}
		"lap":
			var lap_s := str(st.lap + 1) if (st != null and st.laps_shown) else "1"
			return {"label": "LAP", "value": lap_s, "unit": st.leg if st != null else ""}
		"grade":
			var g := (st.gradient * 100.0) if st != null else 0.0
			return {"label": "GRAD", "value": "%.1f%%" % g, "unit": "",
				"zone_color": UIWidgets.grade_color(st.gradient) if st != null else Color(0, 0, 0, 0)}
		"elevation":
			var gain := (st.elevation_gain * (3.28084 if imp else 1.0)) if st != null else 0.0
			return {"label": "ELEV", "value": "%d" % int(round(gain)), "unit": "ft" if imp else "m"}
		"next_event":
			if st != null and st.next is Dictionary and not st.next.is_empty():
				return {"label": "NEXT", "value": HudKit.dist_text(float(st.next.get("dist", 0.0))), "unit": str(st.next.get("kind", "")).left(3).to_upper()}
			return {"label": "NEXT", "value": "--", "unit": ""}
		"hr":
			var hr = st.hr if st != null else null
			var col := Color(0, 0, 0, 0)
			if hr != null and float(hr) > 0.0:
				var f := float(hr) / mhr
				var zi := 4
				for i in UIWidgets.HR_ZONE_TOPS.size():
					if f < float(UIWidgets.HR_ZONE_TOPS[i]):
						zi = i
						break
				col = UIWidgets.HR_ZONE_COLORS[zi]
			return {"label": "HR", "value": str(hr) if hr != null else "--", "unit": "bpm", "zone_color": col}
		"hr_avg":
			var ahr := int(round(float(metrics.get("avg_hr", 0.0))))
			return {"label": "AVG HR", "value": str(ahr) if ahr > 0 else "--", "unit": "bpm"}
		"hr_max":
			var mx := int(round(float(metrics.get("max_hr", 0.0))))
			return {"label": "MAX HR", "value": str(mx) if mx > 0 else "--", "unit": "bpm"}
		"cadence":
			var cad = st.cadence if st != null else null
			return {"label": "CAD", "value": str(int(round(float(cad)))) if cad != null else "--", "unit": "rpm"}
		"cadence_avg":
			var acad := int(round(float(metrics.get("avg_cad", 0.0))))
			return {"label": "AVG C", "value": str(acad) if acad > 0 else "--", "unit": "rpm"}
		"time":
			return {"label": "TIME", "value": HudKit.time_text(st.elapsed_time) if st != null else "0:00", "unit": ""}
		"trainer":
			var m := str(st.trainer.get("mode", "SIM")) if st != null else "SIM"
			var sub := ""
			if st != null:
				if m == "ERG":
					sub = "%dW" % int(round(float(st.trainer.get("erg_watts", 0))))
				elif m == "SIM":
					sub = "%d%%" % int(round(float(st.trainer.get("difficulty", 0.5)) * 100.0))
			return {"label": "TRN", "value": m, "unit": sub}
		"coins":
			return {"label": "COINS", "value": str(int(metrics.get("coins", 0))), "unit": "CR"}
		"kj":
			return {"label": "WORK", "value": "%d" % int(round(float(metrics.get("kj", 0.0)))), "unit": "kJ"}
		_:
			return {"label": field_id.to_upper(), "value": "--", "unit": ""}


# --------------------------------------------------------------------------- chunky pixel graphical widgets
func _draw_inline_profile(r: Rect2) -> void:
	var day := is_day_theme()
	PixelFont.draw(self, Vector2(r.position.x + 6, r.position.y + 5),
		"PROFILE 5KM" if profile_window_m > 0.0 else "ELEV PROFILE",
		1.0 if r.size.x < 160.0 else 2.0, Color("141c24") if day else Color("9db2c8"))
	if world == null or world.route_n < 2 or world.length <= 1.0:
		return
	var pos_s := state.progress_dist if state != null else 0.0
	var s0 := 0.0
	var s1 := world.length
	if profile_window_m > 0.0:
		s0 = maxf(0.0, pos_s - profile_window_m * 0.15)
		s1 = minf(world.length, s0 + profile_window_m)
	var plot := Rect2(r.position.x + 6, r.position.y + 22, r.size.x - 12, maxf(20.0, r.size.y - 28))
	_draw_grade_profile(plot, s0, s1, pos_s)


func _draw_grade_profile(plot: Rect2, s0: float, s1: float, pos_s: float, ci: Control = null) -> void:
	var target: Control = ci if ci != null else self
	var day := is_day_theme()
	target.draw_rect(plot, Color("dbe5ef") if day else Color("0d141d"))
	if world == null or world.route_n < 2 or world.length <= 1.0:
		return
	var col_w := 4.0
	var n := maxi(12, int(floor(plot.size.x / col_w)))
	var lo := INF
	var hi := -INF
	for i in n:
		var e := world.elevation_at(lerpf(s0, s1, (float(i) + 0.5) / float(n)))
		lo = minf(lo, e)
		hi = maxf(hi, e)
	var span := maxf(hi - lo, 25.0)
	lo -= span * 0.08
	span *= 1.18
	for i in n:
		var s := lerpf(s0, s1, (float(i) + 0.5) / float(n))
		var e := world.elevation_at(s)
		var bh := maxf(4.0, roundf(clampf((e - lo) / span, 0.0, 1.0) * (plot.size.y - 4.0) / 2.0) * 2.0)
		var col := UIWidgets.grade_color(world.grade_at(s))
		col.a = 0.96 if s <= pos_s else 0.70
		var bx := plot.position.x + float(i) * col_w
		var bw := minf(col_w, plot.end.x - bx)
		target.draw_rect(Rect2(bx, plot.end.y - bh, bw, bh), col)
		target.draw_rect(Rect2(bx, plot.end.y - bh, bw, 2.0), Color("101720") if day else Color(1, 1, 1, 0.85))
	var t := clampf((pos_s - s0) / maxf(s1 - s0, 1.0), 0.0, 1.0)
	var rx := roundf(plot.position.x + t * plot.size.x)
	var re := world.elevation_at(pos_s)
	var ry := plot.end.y - roundf(clampf((re - lo) / span, 0.0, 1.0) * (plot.size.y - 4.0))
	target.draw_rect(Rect2(rx - 1, plot.position.y, 2, plot.size.y), Color("10161e") if day else Color(1, 1, 1, 0.85))
	target.draw_rect(Rect2(rx - 4, ry - 4, 8, 8), ACCENT)
	target.draw_rect(Rect2(rx - 4, ry - 4, 8, 8), Color("10161e") if day else Color.WHITE, false, 2.0)


func _draw_climber_panel(r: Rect2, as_drawer: bool) -> void:
	_draw_climber_panel_on(self, r, as_drawer)


func _draw_climber_panel_on(ci: Control, r: Rect2, as_drawer: bool) -> void:
	var day := is_day_theme()
	var rr := Rect2(r.position.round(), r.size.round())
	ci.draw_rect(rr, Color("edf2f7") if day else Color("111a25"))
	ci.draw_rect(rr, ACCENT if as_drawer else Color("6c8094"), false, 2.0)
	var hdr := Rect2(r.position.x, r.position.y, r.size.x, 22)
	ci.draw_rect(hdr, Color("2e4052") if day else Color("1b2a3b"))
	var climb = state.current_climb if state != null else null
	var title := "CLIMBER"
	if climb is Dictionary:
		title = str(climb.get("name", "ACTIVE CLIMB")).to_upper()
	elif world != null and not world.climbs.is_empty():
		title = "UPCOMING CLIMB"
	var h_px := 1.0 if r.size.x < 190.0 else 2.0
	var title_fit := PixelFont.fit("▲ " + title, h_px, hdr.size.x - (56.0 if as_drawer else 12.0))
	PixelFont.draw(ci, Vector2(hdr.position.x + 6, hdr.position.y + roundf((hdr.size.y - 7.0 * h_px) * 0.5)), title_fit, h_px, Color("ffd66b"))

	if as_drawer:
		for bspec in [
			[Rect2(hdr.end.x - 48, hdr.position.y + 2, 20, 18), "down" if climber_drawer_expanded else "up", "drawer_toggle"],
			[Rect2(hdr.end.x - 24, hdr.position.y + 2, 20, 18), "close", "drawer_close"],
		]:
			var br: Rect2 = bspec[0]
			var key := "%s:0" % str(bspec[2])
			var hov := _hover_key == key
			ci.draw_rect(br, Color("303b48") if hov else Color("1d242d"))
			ci.draw_rect(br, Color("ffd66b") if hov else Color("3a4554"), false, 2.0)
			PixelFont.draw_icon_centered(ci, str(bspec[1]), br, 2.0, Color("dce6f0"))
			_hit_rects.append({"rect": br, "kind": str(bspec[2]), "idx": 0})

	var kpi_y := hdr.end.y + 4.0
	var rem_m := 0.0
	var avg_g := 0.0
	var cur_g := (state.gradient * 100.0) if state != null else 0.0
	var s0 := 0.0
	var s1 := world.length if world != null else 1000.0
	var pos_s := state.progress_dist if state != null else 0.0
	var gain_rem := 0.0

	if climb is Dictionary:
		rem_m = float(climb.get("remaining_dist", 0.0))
		avg_g = float(climb.get("avg_grade", 0.0)) * 100.0
		if climb.has("start") and climb.has("end"):
			s0 = float(climb["start"]) + state.profile_off
			s1 = float(climb["end"]) + state.profile_off
		else:
			s0 = maxf(0.0, pos_s - float(climb.get("length", 1000.0)) * float(climb.get("progress", 0.0)))
			s1 = pos_s + rem_m
	elif world != null and not world.climbs.is_empty():
		var picked: Dictionary = world.climbs[0]
		for c in world.climbs:
			if float(c.get("end", 0.0)) > pos_s:
				picked = c
				break
		s0 = float(picked.get("start", 0.0))
		s1 = float(picked.get("end", 1000.0))
		rem_m = maxf(0.0, s1 - pos_s)
		avg_g = float(picked.get("avg_grade", 0.0)) * 100.0

	if world != null and world.route_n >= 2 and s1 > s0:
		gain_rem = maxf(0.0, world.elevation_at(s1) - world.elevation_at(clampf(pos_s, s0, s1)))

	var imp := HudKit.imperial()
	var fg := Color("0d131a") if day else Color("f4f8fc")
	var sub_fg := Color("445566") if day else Color("8ca3ba")
	var kpis := [
		["TOP", HudKit.dist_text(rem_m).replace(" ", ""), fg],
		["GAIN", "+%d%s" % [int(round(gain_rem * (3.28084 if imp else 1.0))), "ft" if imp else "m"], fg],
		["AVG", "%.1f%%" % avg_g, Color("b86b00") if day else ACCENT],
		["NOW", "%+.1f%%" % cur_g, UIWidgets.grade_color(cur_g / 100.0).darkened(0.18 if day else -0.15)],
	]
	var kw := (r.size.x - 8.0) / 4.0
	for i in 4:
		var kx := r.position.x + 4.0 + float(i) * kw
		PixelFont.draw(ci, Vector2(kx, kpi_y), str(kpis[i][0]), 1.0, sub_fg, HORIZONTAL_ALIGNMENT_CENTER, kw)
		var v_txt := str(kpis[i][1])
		var v_px := 2.0 if PixelFont.measure(v_txt, 2.0) <= kw - 2.0 else 1.0
		PixelFont.draw(ci, Vector2(kx, kpi_y + 11.0), v_txt, v_px, kpis[i][2], HORIZONTAL_ALIGNMENT_CENTER, kw)

	var strip_h := 22.0
	var strip_y := r.end.y - strip_h - 4.0
	if climb is Dictionary and climb.get("rows") is Array and not (climb["rows"] as Array).is_empty():
		var stand_r := Rect2(r.position.x + 6, strip_y - 20, r.size.x - 12, 17)
		var delta = climb.get("delta_vs_best")
		var d_txt := (" (%+.1fs)" % float(delta)) if delta != null else ""
		ci.draw_rect(stand_r, Color("dce6f0") if day else Color("1a2636"))
		ci.draw_rect(stand_r, Color("7f93a8"), false, 2.0)
		var pos_col: Color = Color("167a3e") if (day and delta != null and float(delta) <= 0.0) else (GOOD if (delta != null and float(delta) <= 0.0) else (Color("b86b00") if day else ACCENT))
		PixelFont.draw(ci, Vector2(stand_r.position.x + 5, stand_r.position.y + 5),
			"POS %d/%d%s" % [int(climb.get("position", 1)), int(climb.get("field", 1)), d_txt], 1.0, pos_col)
		strip_y -= 22.0

	var prof_top := kpi_y + 30.0
	var prof_h := maxf(30.0, strip_y - prof_top - 4.0)
	if world != null and world.route_n >= 2 and s1 > s0:
		_draw_grade_profile(Rect2(r.position.x + 6, prof_top, r.size.x - 12, prof_h), s0, s1, pos_s, ci)

	var tile_y := r.end.y - strip_h - 4.0
	var tw := floorf((r.size.x - 12.0 - 12.0) / 5.0)
	for i in 5:
		var g_seg := 0.0
		if world != null and world.route_n >= 2 and world.length > 10.0:
			var a_s := clampf(pos_s + float(i) * 100.0, 0.0, world.length - 1.0)
			var b_s := clampf(a_s + 100.0, a_s + 1.0, world.length)
			g_seg = (world.elevation_at(b_s) - world.elevation_at(a_s)) / maxf(b_s - a_s, 1.0)
		var tr := Rect2(r.position.x + 6.0 + float(i) * (tw + 3.0), tile_y, tw, strip_h)
		var tc := UIWidgets.grade_color(g_seg)
		ci.draw_rect(tr, tc.darkened(0.18))
		ci.draw_rect(tr, Color("101720"), false, 2.0)
		var gt := "%+.0f%%" % (g_seg * 100.0)
		var g_px := 2.0 if PixelFont.measure(gt, 2.0) <= tr.size.x - 4.0 else 1.0
		PixelFont.draw(ci, Vector2(tr.position.x, tr.position.y + roundf((tr.size.y - 7.0 * g_px) * 0.5)), gt, g_px, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, tr.size.x)


func _draw_power_graph_panel(r: Rect2, inline := false) -> void:
	var day := is_day_theme()
	if not inline:
		_px_rect(r, Color("eef4f8") if day else Color("141d28"), Color("8ca0b4") if day else Color("2b3c50"), 2.0)
	PixelFont.draw(self, Vector2(r.position.x + 6, r.position.y + 5), "PWR ZONES", 2.0, Color("141d28") if day else Color("9db2c8"))
	var ftp := maxf(float(Settings.ftp), 1.0)
	PixelFont.draw(self, Vector2(r.position.x + 6, r.position.y + 5), "FTP %dW" % int(ftp), 1.0,
		Color("b86b00") if day else ACCENT, HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 12)
	var plot := Rect2(r.position.x + 6, r.position.y + 22, r.size.x - 12, maxf(24.0, r.size.y - 28))
	draw_rect(plot, Color("dbe5ef") if day else Color("0c131c"))
	var hist: PackedFloat32Array = metrics.get("power_hist", PackedFloat32Array())
	var hi := ftp * 1.4
	var window := 120
	var start := maxi(0, hist.size() - window)
	for i in range(start, hist.size()):
		hi = maxf(hi, hist[i] * 1.1)
	var n := hist.size() - start
	var bar_w := maxf(2.0, floorf(plot.size.x / 60.0))
	var cols := maxi(1, int(floor(plot.size.x / bar_w)))
	for ci_i in cols:
		var h_i := start + int(float(ci_i) / float(cols) * float(n))
		if h_i >= hist.size():
			continue
		var p := hist[h_i]
		var z := UIWidgets.power_zone(p, ftp)
		var bh := roundf(clampf(p / hi, 0.0, 1.0) * plot.size.y / 2.0) * 2.0
		draw_rect(Rect2(plot.position.x + float(ci_i) * bar_w, plot.end.y - bh, maxf(bar_w - 1.0, 2.0), bh),
			UIWidgets.POWER_ZONE_COLORS[clampi(z - 1, 0, 5)])
	var y_ftp := roundf(plot.end.y - clampf(ftp / hi, 0.0, 1.0) * plot.size.y)
	var dx := plot.position.x
	while dx < plot.end.x:
		draw_rect(Rect2(dx, y_ftp, minf(6.0, plot.end.x - dx), 2.0), Color(0.1, 0.14, 0.2, 0.72) if day else Color(1, 1, 1, 0.65))
		dx += 10.0


func _draw_workout_ribbon(r: Rect2) -> void:
	if not _has_active_workout():
		return
	var wk: Dictionary = state.workout
	var cur_d: Dictionary = wk.get("current", {}) if wk.get("current") is Dictionary else {}
	var tgt := float(wk.get("target", -1.0))
	var rem_s := maxf(0.0, float(cur_d.get("remaining", 0.0)))
	var step_lbl := str(cur_d.get("label", "WORKOUT")).to_upper()
	var erg_txt := ("ERG %dW" % int(round(tgt))) if tgt >= 0.0 else "FREE"
	draw_rect(r, Color("182636"))
	draw_rect(Rect2(r.position.x, r.end.y - 2.0, r.size.x, 2.0), ACCENT)
	var px := maxf(1.0, floorf(_sx() * 0.35))
	var ty := r.position.y + roundf((r.size.y - 7.0 * px) * 0.5)
	PixelFont.draw(self, Vector2(r.position.x + 5.0, ty), erg_txt, px, Color("ffd66b"))
	var time_txt := HudKit.time_text(rem_s)
	PixelFont.draw(self, Vector2(r.position.x, ty), time_txt, px, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 5.0)
	var mid_x := r.position.x + PixelFont.measure(erg_txt, px) + 12.0
	var mid_w := r.size.x - (mid_x - r.position.x) - PixelFont.measure(time_txt, px) - 10.0
	if mid_w > 24.0:
		PixelFont.draw(self, Vector2(mid_x, ty), PixelFont.fit(step_lbl, px, mid_w), px, Color("9bd2ff"), HORIZONTAL_ALIGNMENT_CENTER, mid_w)


func _draw_workout_panel(r: Rect2, wk: Dictionary) -> void:
	var day := is_day_theme()
	_px_rect(r, Color("eef4f8") if day else Color("141d28"), ACCENT, 2.0)
	var sess = wk.get("session")
	var cur_d: Dictionary = wk.get("current", {}) if wk.get("current") is Dictionary else {}
	var tgt := float(wk.get("target", -1.0))
	var live_p := state.power if state != null else 0.0
	var step_lbl := str(cur_d.get("label", "WORKOUT")).to_upper()
	var wk_title := str(sess.def.get("name", "WORKOUT")).to_upper() if sess != null else "WORKOUT"
	var rem_s := maxf(0.0, float(cur_d.get("remaining", 0.0)))
	var started := state != null and state.started

	# Top workout header strip: workout name + ERG AUTO badge
	var hdr := Rect2(r.position.x + 2, r.position.y + 2, r.size.x - 4, 20)
	draw_rect(hdr, Color("1d2d40"))
	var badge_txt := "ERG AUTO" if tgt >= 0.0 else "SIM FREE"
	var badge_col := GOOD if (tgt >= 0.0 and Devices.trainer_controllable()) else ACCENT
	var bw := PixelFont.measure(badge_txt, 1.0) + 10.0
	var br := Rect2(hdr.end.x - bw - 3.0, hdr.position.y + 3.0, bw, hdr.size.y - 6.0)
	draw_rect(br, badge_col)
	PixelFont.draw(self, Vector2(br.position.x, br.position.y + 3.0), badge_txt, 1.0, Color("0d131a"), HORIZONTAL_ALIGNMENT_CENTER, br.size.x)
	var title_w := br.position.x - hdr.position.x - 8.0
	PixelFont.draw(self, Vector2(hdr.position.x + 5.0, hdr.position.y + 6.0),
		PixelFont.fit(wk_title, 1.0, title_w), 1.0, Color("ffd66b"))

	# Step name + countdown timer + Live / Target Watts
	var y1 := hdr.end.y + 4.0
	var fg := Color("0c1218") if day else Color.WHITE
	var sub_fg := Color("3b4d60") if day else Color("9db2c8")
	PixelFont.draw(self, Vector2(r.position.x + 6, y1), PixelFont.fit(step_lbl, 1.0, r.size.x * 0.56), 1.0, sub_fg)
	var status_txt := HudKit.time_text(rem_s) if started else "PEDAL TO GO"
	PixelFont.draw(self, Vector2(r.position.x + 6, y1), status_txt, 1.0,
		Color("b86b00") if day else ACCENT, HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 12)

	var y2 := y1 + 11.0
	var tgt_txt := ("%d/%dW" % [int(round(live_p)), int(round(tgt))]) if tgt >= 0.0 else ("%dW FREE" % int(round(live_p)))
	var on_tgt := tgt >= 0.0 and absf(live_p - tgt) <= maxf(12.0, tgt * 0.08)
	var p_col := Color("127a3d") if (day and on_tgt) else (GOOD if on_tgt else fg)
	PixelFont.draw(self, Vector2(r.position.x + 6, y2), tgt_txt, 2.0, p_col, HORIZONTAL_ALIGNMENT_LEFT, -1.0, true)

	# Next interval preview right-aligned
	var nxt = cur_d.get("next")
	if nxt is Array and (nxt as Array).size() >= 4:
		var nf := float((nxt as Array)[1])
		var nxt_txt := ("NXT %dW" % int(round(nf * float(Settings.ftp) * float(sess.intensity)))) if (nf >= 0.0 and sess != null) else "NXT FREE"
		PixelFont.draw(self, Vector2(r.position.x + 6, y2 + 5.0), nxt_txt, 1.0, sub_fg, HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 12)

	# Workout color-coded interval block chart
	if sess != null:
		var plot := Rect2(r.position.x + 6, y2 + 20.0, r.size.x - 12, maxf(24.0, r.end.y - (y2 + 25.0)))
		draw_rect(plot, Color("dbe5ef") if day else Color("0c131c"))
		var total := maxf(float(sess.total), 1.0)
		var maxf_ := 1.35
		for st in sess.steps:
			maxf_ = maxf(maxf_, maxf(float(st[1]), float(st[2])) + 0.1)
		var t := 0.0
		var cur_idx := int(cur_d.get("index", -1))
		for i in sess.steps.size():
			var st: Array = sess.steps[i]
			var x0 := roundf(plot.position.x + t / total * plot.size.x)
			var x1 := roundf(plot.position.x + (t + float(st[0])) / total * plot.size.x)
			var f0 := maxf(0.40, float(st[1]))
			var f1 := maxf(0.40, float(st[2]))
			var y0 := roundf(plot.end.y - f0 / maxf_ * plot.size.y)
			var y1p := roundf(plot.end.y - f1 / maxf_ * plot.size.y)
			var col: Color = UIWidgets.POWER_ZONE_COLORS[UIWidgets.power_zone((f0 + f1) * 50.0, 100.0) - 1]
			col.a = 1.0 if i == cur_idx else (0.90 if t + float(st[0]) <= float(sess.elapsed) else 0.50)
			draw_colored_polygon(PackedVector2Array([Vector2(x0, plot.end.y), Vector2(x0, y0), Vector2(x1, y1p), Vector2(x1, plot.end.y)]), col)
			t += float(st[0])
		# FTP dashed reference line
		var y_ftp := roundf(plot.end.y - (1.0 / maxf_) * plot.size.y)
		var dx := plot.position.x
		while dx < plot.end.x:
			draw_rect(Rect2(dx, y_ftp, minf(4.0, plot.end.x - dx), 1.0), Color(0, 0, 0, 0.45) if day else Color(1, 1, 1, 0.45))
			dx += 8.0
		# Live playhead line
		var xp := roundf(plot.position.x + clampf(float(sess.elapsed) / total, 0.0, 1.0) * plot.size.x)
		draw_rect(Rect2(xp - 1, plot.position.y, 2, plot.size.y), Color("10161e") if day else Color.WHITE)


# --------------------------------------------------------------------------- on-device camera placement panel
func _draw_cam_btn(r: Rect2, kind: String, text := "", icon_name := "", active := false, locked_dim := false, accent_col := ACCENT) -> void:
	var day := is_day_theme()
	var key := "%s:0" % kind
	var hov := _hover_key == key
	var held := _hold_cam_action != "" and kind.begins_with("cam_") and (
		(kind == "cam_up" and _hold_cam_action == "up")
		or (kind == "cam_down" and _hold_cam_action == "down")
		or (kind == "cam_left" and _hold_cam_action == "left")
		or (kind == "cam_right" and _hold_cam_action == "right")
		or (kind == "cam_twist_l" and _hold_cam_action == "twist_left")
		or (kind == "cam_twist_r" and _hold_cam_action == "twist_right")
		or (kind == "cam_zin" and _hold_cam_action == "zoom_in")
		or (kind == "cam_zout" and _hold_cam_action == "zoom_out"))
	var fill: Color
	var border: Color
	var fg: Color
	if active or held:
		fill = accent_col
		border = Color("0f141a") if day else Color.WHITE
		fg = Color("0f141a")
	elif locked_dim:
		fill = Color("d5dde6") if day else Color("17202b")
		border = Color("a2b0be") if day else Color("2b3847")
		fg = Color("7b8b9c") if day else Color("54667a")
	else:
		fill = (Color("d7e4f2") if hov else Color("f7fbff")) if day else (Color("2b3d52") if hov else Color("1c2938"))
		border = ACCENT if hov else (Color("5a7086") if day else Color("43586e"))
		fg = Color("0e1620") if day else Color("edf4fc")
	_px_rect(r, fill, border, 2.0)

	var k := _sx() / 4.0
	var ipx := maxf(1.0, roundf(1.8 * k))
	var tpx := maxf(1.0, floorf(1.3 * k))
	if icon_name != "" and text != "":
		var iw := 14.0 * k
		var tw := PixelFont.measure(text, tpx)
		var tot := iw + 4.0 * k + tw
		var x0 := roundf(r.position.x + (r.size.x - tot) * 0.5)
		PixelFont.draw_icon_centered(self, icon_name, Rect2(x0, r.position.y, iw, r.size.y), ipx, fg)
		var ty := roundf(r.position.y + (r.size.y - 7.0 * tpx) * 0.5)
		PixelFont.draw(self, Vector2(x0 + iw + 4.0 * k, ty), text, tpx, fg)
	elif icon_name != "":
		PixelFont.draw_icon_centered(self, icon_name, r, maxf(2.0, roundf(2.2 * k)), fg)
	elif text != "":
		var px_fit := tpx
		if PixelFont.measure(text, px_fit) > r.size.x - 6.0:
			px_fit = 1.0
		var ty := roundf(r.position.y + (r.size.y - 7.0 * px_fit) * 0.5)
		PixelFont.draw(self, Vector2(r.position.x, ty), text, px_fit, fg, HORIZONTAL_ALIGNMENT_CENTER, r.size.x)
	_hit_rects.append({"rect": r, "kind": kind, "idx": 0})


func _draw_camera_panel(cr: Rect2) -> void:
	var day := is_day_theme()
	var k := _sx() / 4.0
	var pad := roundf(6.0 * k)
	var gap := roundf(5.0 * k)
	var locked := bool(cam_info.get("locked", false))
	var mode_s := str(cam_info.get("mode", "chase")).to_lower()
	var dist_v := float(cam_info.get("dist", 6.6))
	var ht_v := float(cam_info.get("height", 2.0))
	var side_v := float(cam_info.get("side", 0.0))
	var yaw_v := float(cam_info.get("yaw", 0.0))

	draw_rect(cr, Color("e6eef6") if day else Color("111a24"))
	var x := cr.position.x + pad
	var w := cr.size.x - pad * 2.0
	var y := cr.position.y + pad

	# 1. Header bar: CAMERA PLACEMENT + LOCKED / FREE status pill
	var hdr_h := roundf(22.0 * k)
	var hdr := Rect2(x, y, w, hdr_h)
	draw_rect(hdr, Color("243547") if day else Color("1a2838"))
	draw_rect(hdr, GOOD if locked else ACCENT, false, 2.0)
	var hpx := maxf(1.0, floorf(1.3 * k))
	var hty := roundf(hdr.position.y + (hdr_h - 7.0 * hpx) * 0.5)
	PixelFont.draw(self, Vector2(hdr.position.x + 6.0, hty), "CAMERA PLACE", hpx, Color.WHITE)
	var st_txt := "LOCKED" if locked else "FREE"
	var st_w := PixelFont.measure(st_txt, 1.0) + 10.0
	var st_r := Rect2(hdr.end.x - st_w - 4.0, hdr.position.y + 4.0, st_w, hdr_h - 8.0)
	draw_rect(st_r, GOOD if locked else ACCENT)
	PixelFont.draw(self, Vector2(st_r.position.x, roundf(st_r.position.y + (st_r.size.y - 7.0) * 0.5)),
		st_txt, 1.0, Color("0f141a"), HORIZONTAL_ALIGNMENT_CENTER, st_r.size.x)
	y += hdr_h + gap

	# 2. Preset Strip: [ CHASE ] [ SIDE ] [ CUSTOM ]
	var pre_h := roundf(24.0 * k)
	var pw := floorf((w - gap * 2.0) / 3.0)
	_draw_cam_btn(Rect2(x, y, pw, pre_h), "cam_preset_chase", "CHASE", "", mode_s == "chase", false)
	_draw_cam_btn(Rect2(x + pw + gap, y, pw, pre_h), "cam_preset_side", "SIDE", "", mode_s == "side", false)
	_draw_cam_btn(Rect2(x + (pw + gap) * 2.0, y, w - (pw + gap) * 2.0, pre_h), "cam_preset_custom", "CUSTOM", "",
		mode_s == "custom", false, GOOD if locked else ACCENT)
	y += pre_h + gap

	# 3. Visual Top-Down Camera Radar + Live Telemetry Readouts
	var info_h := roundf(62.0 * k)
	var info_r := Rect2(x, y, w, info_h)
	_px_rect(info_r, Color("d8e4f0") if day else Color("0d141d"), Color("7890a8") if day else Color("2c3e52"), 2.0)

	# Left: mini top-down radar showing rider (center) + live camera position & angle!
	var rad_sz := info_h - 8.0
	var rad_r := Rect2(info_r.position.x + 4.0, info_r.position.y + 4.0, rad_sz, rad_sz)
	draw_rect(rad_r, Color("203042") if day else Color("14202e"))
	draw_rect(rad_r, Color("4a637d"), false, 1.5)
	var rcx := rad_r.position.x + rad_r.size.x * 0.5
	var rcy := rad_r.position.y + rad_r.size.y * 0.5
	# Subtle road lane lines (vertical = direction of travel UP)
	draw_line(Vector2(rcx, rad_r.position.y + 2.0), Vector2(rcx, rad_r.end.y - 2.0), Color(1, 1, 1, 0.14), 1.0)
	draw_line(Vector2(rad_r.position.x + 2.0, rcy), Vector2(rad_r.end.x - 2.0, rcy), Color(1, 1, 1, 0.10), 1.0)
	# Rider triangle pointing UP (forward)
	draw_colored_polygon(PackedVector2Array([
		Vector2(rcx, rcy - 5.0 * k),
		Vector2(rcx - 4.0 * k, rcy + 4.0 * k),
		Vector2(rcx + 4.0 * k, rcy + 4.0 * k),
	]), Color("eaf4ff"))
	# Live camera dot & sightline relative to rider
	var rad_yaw := deg_to_rad(90.0 if mode_s == "side" else (0.0 if mode_s == "chase" else yaw_v))
	var rad_dist := (10.5 if mode_s == "side" else (6.6 if mode_s == "chase" else dist_v))
	var rad_side := (0.0 if mode_s != "custom" else side_v)
	var orbit_2d := Vector2(sin(rad_yaw), cos(rad_yaw))    # 0 deg = behind (+Y down), +90 deg = right (+X)
	var right_2d := Vector2(cos(rad_yaw), -sin(rad_yaw))   # screen-right perpendicular to look ray
	var norm_d := clampf(rad_dist / 16.0, 0.28, 0.88)
	var cam_2d := Vector2(rcx, rcy) + (orbit_2d * norm_d + right_2d * clampf(rad_side / 14.0, -0.5, 0.5)) * (rad_sz * 0.44)
	cam_2d.x = clampf(cam_2d.x, rad_r.position.x + 4.0, rad_r.end.x - 4.0)
	cam_2d.y = clampf(cam_2d.y, rad_r.position.y + 4.0, rad_r.end.y - 4.0)
	var cam_col := GOOD if locked else ACCENT
	draw_line(cam_2d, Vector2(rcx, rcy), Color(cam_col.r, cam_col.g, cam_col.b, 0.72), 2.0)
	draw_rect(Rect2(roundf(cam_2d.x - 3.0 * k), roundf(cam_2d.y - 3.0 * k), roundf(6.0 * k), roundf(6.0 * k)), cam_col)

	# Right: crisp live position & twist readouts
	var rx := rad_r.end.x + 8.0 * k
	var rw := info_r.end.x - rx - 6.0
	var fg := Color("0f1822") if day else Color("f0f6fc")
	var sub := Color("3b5066") if day else Color("8da4bc")
	var rows_info := [
		["HEIGHT", "%.1fM" % (4.2 if mode_s == "side" else (2.0 if mode_s == "chase" else ht_v))],
		["SIDE", "%+.1fM" % (0.0 if mode_s != "custom" else side_v)],
		["TWIST", "%+.0f DEG" % (90.0 if mode_s == "side" else (0.0 if mode_s == "chase" else yaw_v))],
		["DIST", "%.1fM" % rad_dist],
	]
	var row_step := (info_h - 8.0) / 4.0
	for i in 4:
		var ry := roundf(info_r.position.y + 5.0 + float(i) * row_step)
		PixelFont.draw(self, Vector2(rx, ry), str(rows_info[i][0]), 1.0, sub)
		PixelFont.draw(self, Vector2(rx, ry), str(rows_info[i][1]), 1.0, fg, HORIZONTAL_ALIGNMENT_RIGHT, rw)
	y += info_h + gap

	# Compute remaining space cleanly for D-Pad (3 rows) + Twist Row + Lock/Done Row
	var bot_h := roundf(34.0 * k)
	var twist_h := roundf(32.0 * k)
	var dpad_avail := maxf(84.0, cr.end.y - pad - y - bot_h - twist_h - gap * 2.0)
	var drow_h := floorf((dpad_avail - gap * 2.0) / 3.0)
	var dcol_w := floorf((w - gap * 2.0) / 3.0)
	var c2_w := w - (dcol_w + gap) * 2.0

	# 4. Move Camera D-Pad: UP / DOWN / LEFT / RIGHT + Zoom (- / +) & RESET
	# Row 1: [ - OUT ]  [ ▲ UP ]  [ + IN ]
	_draw_cam_btn(Rect2(x, y, dcol_w, drow_h), "cam_zout", "- OUT", "", false, locked)
	_draw_cam_btn(Rect2(x + dcol_w + gap, y, dcol_w, drow_h), "cam_up", "", "up", false, locked)
	_draw_cam_btn(Rect2(x + (dcol_w + gap) * 2.0, y, c2_w, drow_h), "cam_zin", "+ IN", "", false, locked)
	y += drow_h + gap

	# Row 2: [ ◄ LEFT ]  [ RESET ]  [ ► RIGHT ]
	_draw_cam_btn(Rect2(x, y, dcol_w, drow_h), "cam_left", "", "left", false, locked)
	_draw_cam_btn(Rect2(x + dcol_w + gap, y, dcol_w, drow_h), "cam_reset", "RESET", "", false, false)
	_draw_cam_btn(Rect2(x + (dcol_w + gap) * 2.0, y, c2_w, drow_h), "cam_right", "", "right", false, locked)
	y += drow_h + gap

	# Row 3: [ MOVE LABEL ]  [ ▼ DOWN ]  [ HOLD OK ]
	var hint_c := Color("495e74") if day else Color("7c92a8")
	PixelFont.draw(self, Vector2(x, roundf(y + (drow_h - 7.0) * 0.5)), "HOLD TO", 1.0, hint_c, HORIZONTAL_ALIGNMENT_CENTER, dcol_w)
	_draw_cam_btn(Rect2(x + dcol_w + gap, y, dcol_w, drow_h), "cam_down", "", "down", false, locked)
	PixelFont.draw(self, Vector2(x + (dcol_w + gap) * 2.0, roundf(y + (drow_h - 7.0) * 0.5)), "GLIDE", 1.0, hint_c, HORIZONTAL_ALIGNMENT_CENTER, c2_w)
	y += drow_h + gap

	# 5. Twist Row: [ ↺ TWIST L ]  [ TWIST R ↻ ]
	var tw_w := floorf((w - gap) * 0.5)
	_draw_cam_btn(Rect2(x, y, tw_w, twist_h), "cam_twist_l", "TWIST L", "twist_l", false, locked)
	_draw_cam_btn(Rect2(x + tw_w + gap, y, w - tw_w - gap, twist_h), "cam_twist_r", "TWIST R", "twist_r", false, locked)
	y += twist_h + gap

	# 6. Bottom Lock & Done Row: [ 🔒 LOCK CAM / LOCKED ]  [ DONE ]
	var lock_w := floorf(w * 0.64)
	var done_w := w - lock_w - gap
	_draw_cam_btn(
		Rect2(x, y, lock_w, bot_h),
		"cam_lock",
		"LOCKED" if locked else "LOCK CAM",
		"lock" if locked else "unlock",
		locked, false, GOOD)
	_draw_cam_btn(Rect2(x + lock_w + gap, y, done_w, bot_h), "cam_done", "DONE", "", false, false)
