class_name Menu
extends Control
## City hub and menu pages. Route previews use the saved course and elevation samples.
##  - Title screen: logo, main menu (Ride / Routes / Workouts / Devices / Settings / Quit), device
##    status and a card for the selected route (satellite map + elevation profile).
##  - Ride: route summary, free ride or workout, start point, world style, START RIDE.
##  - Routes: library, details, GPX import (runs the Python builder with a progress overlay).
##  - Workouts: built-in and .zwo workouts with a power chart.
##  - Devices: Bluetooth trainer / power meter / heart-rate pairing.
##  - Settings: rider, trainer, graphics and environment.
## Keyboard: arrows / Tab move, Enter chooses, Esc goes back.

signal start_ride(world_dir: String, workout: Dictionary, start_km: float)
signal preview_world(world_dir: String)
signal settings_changed
signal recovery_choice(what: String)   # "resume", "save" or "discard" a ride the game didn't end properly

const SegLib := preload("res://scripts/segments.gd")
const Intervals := preload("res://scripts/intervals.gd")
const ClimbsPage := preload("res://scripts/climbs_page.gd")
const ChallengeLib := preload("res://scripts/challenges.gd")
const Osk := preload("res://scripts/osk.gd")
const MenuArt := preload("res://scripts/menu_art.gd")
const Badges := preload("res://scripts/badges.gd")
const GtUI := preload("res://scripts/gt_ui.gd")
const GoRidePage := preload("res://scripts/go_ride_page.gd")
const GoClimbPage := preload("res://scripts/go_climb_page.gd")
const JourneysPage := preload("res://scripts/journeys_page.gd")
var osk: PanelContainer      # the on-screen keyboard (text boxes work without a real one)
var _gt_headers: Array = []
var _city_page: Control
var _go_ride_page: Control
var _go_climb_page: Control
var _journeys_page: Control

const TAGLINE := "Ride your own roads, rebuilt in HD-2D"
const DESCRIPTIONS := {
	"RIDE": "Choose a route, import a GPX file, and set up your ride",
	"CLIMBS": "The UK's top 100 road climbs: earn summit badges",
	"GARAGE": "Choose your rider, kit, and bike",
	"SHOP": "Spend Ride Coins on jerseys, frames, and flair",
	"QUESTS": "Distance, climb, and route challenges",
	"SETTINGS": "Rider, trainer, graphics, and world style",
	"QUIT": "Exit Veloscape HD-2D",
}

var worlds: Array = []
var workouts: Array = []
var selected_world := -1
var selected_workout := -1          # -1 = free ride
var world_data: WorldData           # route samples for maps, profiles and segment editing

var _menu_backdrop: Control
var _pages := {}
var _page := ""
var _shade_full: ColorRect
var _shade_left: TextureRect
var _focus_first := {}              # page -> Control to focus when shown

# Title screen.
var _title_box: Control
var _menu_desc: Label
var _status_l: Label
var _status_dot: Label
var _card_name: Label
var _card_stats: Label
var _card_profile: UIWidgets.Profile
var _card_map: UIWidgets.MiniMap
var _climbs_card_sub: Label
var _quests_card_sub: Label
var _shop_card_sub: Label
var _anim_cards: Array = []        # [{atlas, cols, rows, fw, fh, fps, t}] for live in-game card previews
var _quests_list_box: VBoxContainer
var _quests_coins_l: Label
var _shop_coins_l: Label
var _shop_grid_box: GridContainer

# Ride page.
var start_spin: SpinBox
var start_btn: Button
var _ride_name: Label
var _ride_stats: Label
var _ride_profile: UIWidgets.Profile
var _ride_map: UIWidgets.MiniMap
var _ride_mode: Label
var _ride_device: Label

# Routes page.
var world_list: ItemList
var info_l: Label
var _routes_profile: UIWidgets.Profile
var _routes_map: UIWidgets.MiniMap

# Segments page.
var _segs: Array = []
var _seg_tree: Tree
var _seg_profile: RangeProfile
var _seg_map: SegmentMap
var _seg_name: LineEdit
var _seg_start: SpinBox
var _seg_end: SpinBox
var _seg_info: Label
var _seg_route: Label
var _seg_mode: Label
var _seg_upd: Button
var _seg_sel := -1
var _seg_a := 0.0          # the stretch being made or edited, metres
var _seg_b := 0.0
var _seg_lock := false     # rebuilding the record table: ignore its selection signal
var _ride_segs: Label
var _open_segments_after_build := false

# Workouts page.
var workout_list: ItemList
var _wk_name: Label
var _wk_desc: Label
var _wk_chart: UIWidgets.WorkoutChart

# Devices page.
var status_l: Label
var device_box: VBoxContainer
var scan_list: ItemList
var scan_devices: Array = []

# GPX import.
var _after_build_world := ""   # a climb being built from the Climbs page: its world folder name (then: Ride page)
var _lead_box: VBoxContainer   # Ride page: the lead-in choice (climb routes only)
var _lead_spin: SpinBox
var _start_box: VBoxContainer  # Ride page: "Start at (km)" (other routes)
var build_overlay: PanelContainer
var build_bar: ProgressBar
var build_l: Label
var build_log: Label
var file_dialog: FileDialog
var _thread: Thread
var _build_lines: Array = []
var _build_mutex := Mutex.new()
var _build_done := false
var _build_ok := false
var _build_pid := -1            # the builder's process (Cancel kills it)
var _build_cancel := false
var _build_t0 := 0              # msec the build started
var _build_last := 0            # msec of the builder's last line
var _build_stage := ""          # its last progress message
var build_cancel_btn: Button

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = _make_theme()
	# Keep a static backdrop behind the translucent settings and Garage panels.
	_menu_backdrop = GtUI.Backdrop.new("hub_map.jpg", 0.4, 0.2)
	add_child(_menu_backdrop)
	_shade_left = TextureRect.new()
	var grad := Gradient.new()
	grad.set_color(0, Color(0.02, 0.03, 0.05, 0.62))
	grad.set_color(1, Color(0.02, 0.03, 0.05, 0.72))
	grad.add_point(0.14, Color(0.02, 0.03, 0.05, 0.14))
	grad.add_point(0.80, Color(0.02, 0.03, 0.05, 0.16))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.width = 4
	gt.height = 512
	gt.fill_from = Vector2(0.0, 0.0)
	gt.fill_to = Vector2(0.0, 1.0)
	_shade_left.texture = gt
	_shade_left.stretch_mode = TextureRect.STRETCH_SCALE
	_shade_left.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_shade_left.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shade_left)
	_shade_full = ColorRect.new()
	_shade_full.color = Color(0.05, 0.08, 0.13, 0.64)
	_shade_full.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade_full.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shade_full)

	_build_title()
	_build_city()
	_build_city_destinations()
	_build_progression_store()
	_build_ride()
	_build_garage()
	_build_routes()
	_build_journeys()
	_build_climbs()
	_build_quests()
	_build_shop()
	_build_segments()
	_build_workouts()
	_build_devices()
	_build_settings()
	_build_import()
	# On-screen keyboard, over everything; it opens when one of the text boxes is clicked.
	osk = Osk.new()
	add_child(osk)
	for le in _text_boxes:
		osk.watch(le)
	_pad_spins(self)
	visibility_changed.connect(func(): if visible: _show_page("city"))
	Devices.scan_result.connect(_on_scan)
	Devices.log_message.connect(func(m): status_l.text = m)
	_load_workouts()
	refresh_worlds()
	_show_page("city")

# --------------------------------------------------------------------------- theme & helpers
func _make_theme() -> Theme:
	var th := UIWidgets.make_menu_theme()
	var focus: HudKit.SlantBox = UIWidgets.button_boxes()["focus"]
	var list_bg := UIWidgets.slant_box(UIWidgets.GLASS_INSET, 10, 8, 10, 8, 0.0)
	th.set_stylebox("panel", "ItemList", list_bg)
	var list_focus := focus.copy()
	list_focus.max_lean = 0.0
	list_focus.grow = 0.0
	th.set_stylebox("focus", "ItemList", list_focus)
	var sel := UIWidgets.slant_box(Color(1, 1, 1, 0.92), 0, 0, 0, 0)
	sel.line = Color(0, 0, 0, 0)
	sel.accent_mask = 1
	var hov := UIWidgets.slant_box(Color(1, 1, 1, 0.07), 0, 0, 0, 0)
	hov.bottom = Color(1, 1, 1, 0.9)
	hov.bottom_w = 2.0
	hov.accent_mask = 4
	th.set_stylebox("selected", "ItemList", sel)
	th.set_stylebox("selected_focus", "ItemList", sel)
	th.set_stylebox("hovered", "ItemList", hov)
	th.set_stylebox("hovered_selected", "ItemList", sel)
	th.set_stylebox("hovered_selected_focus", "ItemList", sel)
	th.set_font_size("font_size", "ItemList", 18)
	th.set_constant("v_separation", "ItemList", 10)
	th.set_color("font_color", "ItemList", UIWidgets.INK)
	th.set_color("font_selected_color", "ItemList", Color.WHITE)
	th.set_color("font_hovered_color", "ItemList", Color.WHITE)
	th.set_font_size("font_size", "Button", 18)
	th.set_font_size("font_size", "OptionButton", 18)
	th.set_font_size("font_size", "LineEdit", 18)
	return th

func _page_root(name: String) -> Control:
	var c := Control.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.visible = false
	add_child(c)
	_pages[name] = c
	return c

## Shared Grand Tour page header + footer bar for all sub-pages.
func _header(page: Control, title: String) -> void:
	var hb := GtUI.HeaderBar.new(title, true, false)
	hb.action_requested.connect(func(act: String):
		if act == "back":
			_back())
	page.add_child(hb)
	_gt_headers.append(hb)

	var fb := GtUI.FooterBar.new(title, "USE MOUSE, KEYBOARD OR CONTROLLER TO NAVIGATE", false)
	fb.hint_pressed.connect(func(id: String):
		if id == "back":
			_back())
	page.add_child(fb)
	fb.set_hints([
		["ESC", "BACK TO HOME", "back"],
	])

func _refresh_gt_headers() -> void:
	for h in _gt_headers:
		if h.is_visible_in_tree():
			h.refresh_status()

## A warm cream card placed on the page with anchors; returns its content box.
func _card(page: Control, ax: float, ay: float, x: float, y: float, w: float, h: float) -> VBoxContainer:
	var p := PanelContainer.new()
	UIWidgets.place(p, ax, ay, x, y, w, h)
	page.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	return v

func _small(text: String) -> Label:
	var l := UIWidgets.ink_label(text, 14, UIWidgets.accent())
	l.add_theme_font_override("font", HudKit.bold())
	return l

func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c

func _row(text: String, ctrl: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	var l := UIWidgets.ink_label(text, 18)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	ctrl.custom_minimum_size = Vector2(190, 0)
	h.add_child(ctrl)
	return h

func _setting_spin(text: String, key: String, lo: float, hi: float, step: float, display_scale := 1.0) -> HBoxContainer:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = float(Settings.get(key)) * display_scale
	s.value_changed.connect(func(v):
		var val = v / display_scale
		if typeof(Settings.get(key)) == TYPE_INT:
			val = int(val)
		Settings.set(key, val)
		Settings.save_settings()
		settings_changed.emit())
	return _row(text, s)

func _setting_choice(text: String, key: String, options: Array, labels: Array = []) -> HBoxContainer:
	var o := OptionButton.new()
	for k in options.size():
		o.add_item(str(labels[k]) if k < labels.size() else str(options[k]).capitalize())
	o.select(maxi(0, options.find(str(Settings.get(key)))))
	o.item_selected.connect(func(i):
		Settings.set(key, options[i])
		Settings.save_settings()
		settings_changed.emit())
	return _row(text, o)

func _big_button(text: String, primary := false) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_override("font", HudKit.num())
	b.add_theme_font_size_override("font_size", 26)
	b.custom_minimum_size = Vector2(0, 60)
	if primary:
		UIWidgets.style_primary_button(b)
	return b

var _text_boxes: Array = []   # every LineEdit of the menu (the on-screen keyboard watches them)

func _show_page(name: String) -> void:
	if name == "climbs":
		name = "top_climbs"
	if not _pages.has(name):
		return
	if osk != null and osk.visible:
		osk.close()
	_page = name
	if name != "segments":
		_segments_back = ""
	for k in _pages:
		(_pages[k] as Control).visible = k == name
	var full_art_pages := ["city", "routes", "journeys", "top_climbs", "velodrome", "coffee", "progression_store"]
	_menu_backdrop.visible = not (name in full_art_pages) and not overlay
	_shade_left.visible = name == "title"
	_shade_full.visible = name != "title" and not (name in full_art_pages)
	var pg: Control = _pages[name]
	pg.modulate.a = 0.35
	pg.position.x = 10.0
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(pg, "modulate:a", 1.0, 0.14)
	tw.tween_property(pg, "position:x", 0.0, 0.14)
	if name == "city":
		if is_instance_valid(_city_page):
			_city_page.call("refresh_meta")
	elif name == "routes":
		if is_instance_valid(_go_ride_page):
			_go_ride_page.call("refresh_meta")
	elif name == "journeys":
		if is_instance_valid(_journeys_page):
			_journeys_page.call("refresh")
	elif name == "top_climbs":
		if is_instance_valid(_go_climb_page):
			_go_climb_page.call("refresh", worlds)
	elif name == "velodrome" or name == "coffee":
		if city_destinations.has(name):
			city_destinations[name].refresh(name, worlds, workouts)
	elif name == "progression_store":
		if is_instance_valid(progression_store):
			progression_store.refresh()
	elif name == "garage":
		if is_instance_valid(progression_garage):
			progression_garage.call("refresh_unlocked")
	elif name == "title":
		_refresh_title_meta()
	elif name == "ride":
		_update_ride_page()
	elif name == "quests":
		_refresh_quests()
	elif name == "shop":
		_refresh_shop()
	elif name == "segments":
		_load_segments()
	_refresh_gt_headers()
	var f: Control = _focus_first.get(name)
	if name == "routes":
		f = _go_ride_page.focus_first
	elif name == "journeys":
		f = _journeys_page.focus_first
	elif name == "top_climbs":
		f = _go_climb_page.focus_first
	if f is SpinBox:
		f = (f as SpinBox).get_line_edit()
	if is_instance_valid(f) and is_inside_tree():
		f.call_deferred("grab_focus")

## Game controller (9 Dec 2026): number boxes step with left / right on the d-pad or stick (up / down move on).
func _pad_spins(n: Node) -> void:
	for ch in n.get_children():
		if ch is SpinBox:
			var sb := ch as SpinBox
			var le := sb.get_line_edit()
			le.gui_input.connect(func(e: InputEvent):
				if not (e is InputEventJoypadButton or e is InputEventJoypadMotion):
					return
				var d := 0.0
				if e.is_action_pressed("ui_left"):
					d = -1.0
				elif e.is_action_pressed("ui_right"):
					d = 1.0
				if d != 0.0:
					sb.value += d * (sb.step if sb.step > 0.0 else 1.0)
					le.accept_event())
		else:
			_pad_spins(ch)

func _unhandled_input(event: InputEvent) -> void:
	if not visible or build_overlay.visible:
		return
	if event.is_action_pressed("ui_cancel"):
		if _page != "city":
			_back()
		get_viewport().set_input_as_handled()

## Opened over a paused ride (owner, 15 Nov 2026: "allow access to devices from paused menu in
## ride"): just that page; BACK / Esc closes the menu and returns to the ride (overlay_closed).
signal overlay_closed
var overlay := false

func open_overlay(page: String) -> void:
	overlay = true
	visible = true            # (showing the menu opens its title page first)
	_show_page(page)

func _back() -> void:
	if _page == "progression_store" and is_instance_valid(progression_store) and progression_store.go_back():
		return
	if _page == "segments" and _segments_back != "":
		_show_page(_segments_back)
		return
	if overlay:
		overlay = false
		visible = false
		overlay_closed.emit()
	else:
		_show_page("city")

# --------------------------------------------------------------------------- title screen
const ProgressionStore := preload("res://scripts/progression_store.gd")
var progression_store: ProgressionStore
var progression_store_title: Label
var progression_garage: Control

func _build_progression_store() -> void:
	var page := _page_root("progression_store")
	page.add_child(GtUI.Backdrop.new("hub_map.jpg", 0.78, 0.45, Color(0.55, 0.62, 0.72)))
	_header(page, "BIKE & GEAR SHOPS")
	var scroll := ScrollContainer.new()
	UIWidgets.place(scroll, 0.0, 0.0, 80, 128, 1760, 884)
	page.add_child(scroll)
	progression_store = ProgressionStore.new()
	progression_store.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	progression_store.wallet_changed.connect(_refresh_gt_headers)
	progression_store.open_garage_requested.connect(func():
		progression_garage.call("refresh_unlocked")
		_show_page("garage"))
	scroll.add_child(progression_store)

func _open_progression_store(store: String, brand := "") -> void:
	progression_store.open_department(store, brand)
	_show_page("progression_store")

const CityDestination := preload("res://scripts/city_destination.gd")
var city_destinations := {}
var city_wallet: Label
var selected_velodrome_slug := "velodrome-lee-valley"
var _segments_back := ""   # (V-023) the page Back returns to from the segment page ("coffee" from its EDIT ON MAP)

func _build_city_destinations() -> void:
	for key in ["velodrome", "coffee"]:
		var page := _page_root(key)
		var bg_file := "velodrome_bg.jpg" if key == "velodrome" else "coffee_bg.jpg"
		page.add_child(GtUI.Backdrop.new(bg_file, 0.72, 0.30, Color(0.84, 0.88, 0.94)))
		_header(page, {"velodrome": "VELODROME", "coffee": "COFFEE SHOP"}[key])
		var scroll := ScrollContainer.new()
		UIWidgets.place(scroll, 0.0, 0.0, 90, 132, 1740, 880)
		page.add_child(scroll)
		var panel := CityDestination.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(panel)
		panel.built_in_requested.connect(func(): _show_page("top_climbs"))
		panel.workouts_requested.connect(func(): _show_page("workouts"))
		panel.challenges_requested.connect(func(): _open_progression_store("challenges"))
		panel.velodrome_venue_changed.connect(func(slug: String):
			selected_velodrome_slug = slug)
		panel.velodrome_free_ride_requested.connect(func(slug: String):
			selected_velodrome_slug = slug
			selected_workout = -1
			start_ride.emit(_velodrome_world_dir(slug), {}, 0.0))
		panel.velodrome_workout_requested.connect(func(wk_idx: int, slug: String):
			selected_velodrome_slug = slug
			if wk_idx >= 0 and wk_idx < workouts.size():
				selected_workout = wk_idx
				start_ride.emit(_velodrome_world_dir(slug), workouts[wk_idx], 0.0))
		panel.climb_requested.connect(func(path: String, start_m: float, end_m: float):
			start_ride.emit(path, {"isolated_climb_end": end_m}, maxf(0.0, start_m - 1.0) / 1000.0))
		panel.segment_edit_requested.connect(func(wdir: String):
			for i in worlds.size():
				if str(worlds[i].get("dir", "")) == wdir:
					_select_world(i)
					_show_page("segments")
					_segments_back = "coffee"
					return)
		city_destinations[key] = panel

func _open_city_destination(destination: String) -> void:
	match destination:
		"garage":
			if progression_garage != null:
				progression_garage.call("refresh_unlocked")
			_show_page("garage")
		"ride":
			_show_page("routes")
		"journeys":
			_show_page("journeys")
		"top_climbs":
			_show_page("top_climbs")
		"velodrome", "coffee":
			_show_page(destination)
		_:
			_open_progression_store(destination)

func _on_city_tool(action: String) -> void:
	match action:
		"shops":
			_open_progression_store("bikes")
		"devices":
			_show_page("devices")
		"settings":
			_show_page("settings")
		"quit":
			_on_menu("QUIT")

func _build_city() -> void:
	var page := _page_root("city")
	var city = preload("res://progression_city.tscn").instantiate()
	_city_page = city
	page.add_child(city)
	city.destination.connect(_open_city_destination)
	city.tool_action.connect(_on_city_tool)
	_focus_first["city"] = city.focus_first


func _build_journeys() -> void:
	var page := _page_root("journeys")
	_journeys_page = JourneysPage.new()
	page.add_child(_journeys_page)
	_journeys_page.back_requested.connect(_back)
	_journeys_page.start_journey_requested.connect(func(jy: Dictionary, d: float):
		_start_journey(jy, d))

func _build_title() -> void:
	var pg := _page_root("title")

	# Top bar: quick nav tabs on the left, device status + Quit power button on the right (slanted, as the ride screen).
	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 8)
	UIWidgets.place(top_bar, 0.0, 0.0, 56, 28, 860, 44)
	pg.add_child(top_bar)
	for nav in [["QUICK RIDE", "QUICK_RIDE", true], ["WORKOUTS", "WORKOUTS", false], ["DEVICES", "DEVICES", false], ["SETTINGS", "SETTINGS", false]]:
		top_bar.add_child(_top_nav_btn(str(nav[0]), str(nav[1]), bool(nav[2])))

	var top_right := HBoxContainer.new()
	top_right.alignment = BoxContainer.ALIGNMENT_END
	top_right.add_theme_constant_override("separation", 8)
	UIWidgets.place(top_right, 1.0, 0.0, -780, 28, 724, 44)
	pg.add_child(top_right)

	var dev_pill := PanelContainer.new()
	dev_pill.custom_minimum_size = Vector2(0, 42)
	var dev_sb := UIWidgets.slant_box(UIWidgets.GLASS_BTN, 18, 6, 18, 6)
	dev_sb.edge = Color(1, 1, 1, 1)
	dev_sb.edge_w = 4.0
	dev_sb.accent_mask = 2
	var dev_hv := dev_sb.copy()
	dev_hv.fill = UIWidgets.GLASS_HOV
	dev_hv.bottom = Color(1, 1, 1, 1)
	dev_hv.bottom_w = 3.0
	dev_hv.accent_mask = 2 | 4
	dev_pill.add_theme_stylebox_override("panel", dev_sb)

	var st := HBoxContainer.new()
	st.alignment = BoxContainer.ALIGNMENT_CENTER
	st.add_theme_constant_override("separation", 6)
	st.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_dot = UIWidgets.label("●", 18, UIWidgets.MUTED)
	_status_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	st.add_child(_status_dot)
	_status_l = UIWidgets.label("No trainer", 16, UIWidgets.TEXT)
	_status_l.add_theme_font_override("font", HudKit.bold())
	_status_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	st.add_child(_status_l)
	dev_pill.add_child(st)

	var dev_btn := Button.new()
	dev_btn.flat = true
	dev_btn.tooltip_text = "Open Devices"
	var empty_sb := StyleBoxEmpty.new()
	dev_btn.add_theme_stylebox_override("normal", empty_sb)
	dev_btn.add_theme_stylebox_override("hover", empty_sb)
	dev_btn.add_theme_stylebox_override("pressed", empty_sb)
	dev_btn.add_theme_stylebox_override("focus", UIWidgets.focus_ring())
	dev_btn.mouse_entered.connect(func(): dev_pill.add_theme_stylebox_override("panel", dev_hv))
	dev_btn.mouse_exited.connect(func(): dev_pill.add_theme_stylebox_override("panel", dev_sb))
	dev_btn.focus_entered.connect(func(): dev_pill.add_theme_stylebox_override("panel", dev_hv))
	dev_btn.focus_exited.connect(func(): dev_pill.add_theme_stylebox_override("panel", dev_sb))
	dev_btn.pressed.connect(func(): _on_menu("DEVICES"))
	dev_pill.add_child(dev_btn)
	top_right.add_child(dev_pill)

	var pwr_btn := Button.new()
	pwr_btn.custom_minimum_size = Vector2(50, 42)
	pwr_btn.tooltip_text = "Quit Veloscape HD-2D"
	pwr_btn.pressed.connect(func(): _on_menu("QUIT"))
	var pwr_sb := UIWidgets.slant_box(UIWidgets.GLASS_BTN, 8, 6, 8, 6)
	var pwr_hv := pwr_sb.copy()
	pwr_hv.fill = Color(HudKit.RED, 0.92)
	pwr_hv.line = Color(1, 1, 1, 0.45)
	pwr_btn.add_theme_stylebox_override("normal", pwr_sb)
	pwr_btn.add_theme_stylebox_override("hover", pwr_hv)
	pwr_btn.add_theme_stylebox_override("focus", UIWidgets.focus_ring())
	pwr_btn.add_theme_stylebox_override("pressed", pwr_hv)
	var pwr_tex := TextureRect.new()
	pwr_tex.texture = MenuArt.card_art("power")
	pwr_tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	pwr_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pwr_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pwr_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pwr_tex.offset_left = 13
	pwr_tex.offset_top = 10
	pwr_tex.offset_right = -13
	pwr_tex.offset_bottom = -10
	pwr_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pwr_btn.add_child(pwr_tex)
	top_right.add_child(pwr_btn)

	# Centre bento grid (1220 x 560). Every card leans on ONE shared slant through the grid's middle (BENTO_MID), so
	# the edges of cards above and beside each other stay on the same lines.
	var grid := Control.new()
	UIWidgets.place(grid, 0.5, 0.5, -610, -295, 1220, 560)
	_title_box = grid
	pg.add_child(grid)

	var col_fg := UIWidgets.TEXT
	var col_sub := Color(0.74, 0.79, 0.84)

	var ride_card := _bento_card(grid, Rect2(0, 0, 272, 560), "RIDE", "RIDE",
		"Choose a route, import a GPX file, or build a road to ride.",
		"primary", Color.WHITE, Color(1.0, 1.0, 1.0, 0.92), "ride", "tall")
	_focus_first["title"] = ride_card

	var climbs_res := _bento_card_with_sub(grid, Rect2(288, 0, 272, 560), "CLIMBS", "CLIMBS",
		"Challenge the UK's top 100 road climbs and earn summit badges.",
		"glass", col_fg, col_sub, "climbs", "tall")
	_climbs_card_sub = climbs_res["sub"]

	_bento_card(grid, Rect2(576, 0, 644, 176), "GARAGE", "GARAGE",
		"Customise your cyclist, jersey, helmet, shoes, and bike.",
		"glass", col_fg, col_sub, "garage", "wide")

	var quests_res := _bento_card_with_sub(grid, Rect2(576, 192, 644, 176), "QUESTS", "QUESTS",
		"Complete distance, elevation, and climb challenges for Ride Coins.",
		"glass", col_fg, col_sub, "quests", "wide")
	_quests_card_sub = quests_res["sub"]

	var shop_res := _bento_card_with_sub(grid, Rect2(576, 384, 204, 176), "SHOP", "SHOP",
		"Kit, frames & flair.",
		"glass", col_fg, col_sub, "shop", "small")
	_shop_card_sub = shop_res["sub"]

	_bento_card(grid, Rect2(796, 384, 204, 176), "SETTINGS", "SETTINGS",
		"Trainer, graphics & HUD.",
		"glass", col_fg, col_sub, "settings", "small")

	_bento_card(grid, Rect2(1016, 384, 204, 176), "QUIT", "QUIT",
		"Save and exit.",
		"quit", col_fg, col_sub, "quit", "small")

	# Hover description line neatly tucked just under the grid.
	_menu_desc = UIWidgets.label(DESCRIPTIONS["RIDE"], 16, Color(0.92, 0.94, 0.96, 0.85), HORIZONTAL_ALIGNMENT_CENTER)
	_menu_desc.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_menu_desc.add_theme_constant_override("shadow_offset_x", 1)
	_menu_desc.add_theme_constant_override("shadow_offset_y", 1)
	UIWidgets.place(_menu_desc, 0.5, 0.5, -500, 282, 1000, 26)
	pg.add_child(_menu_desc)

	# Bottom-left: compact Selected Route card (clickable -> Quick Ride setup), a slanted ride-screen panel.
	var rcard := Button.new()
	UIWidgets.place(rcard, 0.0, 1.0, 64, -132, 540, 100)
	rcard.tooltip_text = "Open ride setup for this route"
	rcard.pressed.connect(func(): _on_menu("QUICK_RIDE"))
	var r_sb := UIWidgets.slant_box(UIWidgets.GLASS, 0, 0, 0, 0)
	r_sb.edge = Color(1, 1, 1, 1)
	r_sb.edge_w = 5.0
	r_sb.accent_mask = 2
	r_sb.shadow = 8.0
	var r_hv := r_sb.copy()
	r_hv.fill = Color(0.07, 0.085, 0.115, 0.92)
	r_hv.line = Color(1, 1, 1, 0.26)
	r_hv.bottom = Color(1, 1, 1, 1)
	r_hv.bottom_w = 3.0
	r_hv.accent_mask = 2 | 4
	rcard.add_theme_stylebox_override("normal", r_sb)
	rcard.add_theme_stylebox_override("hover", r_hv)
	rcard.add_theme_stylebox_override("focus", UIWidgets.focus_ring())
	rcard.add_theme_stylebox_override("pressed", r_hv)
	pg.add_child(rcard)

	var rhb := HBoxContainer.new()
	rhb.add_theme_constant_override("separation", 12)
	rhb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rhb.offset_left = 20
	rhb.offset_top = 10
	rhb.offset_right = -16
	rhb.offset_bottom = -10
	rhb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rcard.add_child(rhb)

	_card_map = UIWidgets.MiniMap.new()
	_card_map.custom_minimum_size = Vector2(80, 80)
	_card_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rhb.add_child(_card_map)

	var rinfo := VBoxContainer.new()
	rinfo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rinfo.add_theme_constant_override("separation", 2)
	rinfo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rhb.add_child(rinfo)
	var rtag := UIWidgets.label("SELECTED ROUTE", 12, HudKit.LABEL)
	rtag.add_theme_font_override("font", HudKit.lbl())
	rtag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rinfo.add_child(rtag)
	_card_name = UIWidgets.label("", 24, UIWidgets.TEXT)
	_card_name.add_theme_font_override("font", HudKit.num())
	_card_name.clip_text = true
	_card_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rinfo.add_child(_card_name)
	_card_stats = UIWidgets.label("", 13, UIWidgets.MUTED)
	_card_stats.clip_text = true
	_card_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rinfo.add_child(_card_stats)

	_card_profile = UIWidgets.Profile.new()
	_card_profile.custom_minimum_size = Vector2(146, 80)
	_card_profile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rhb.add_child(_card_profile)

	# Bottom-centre: VELOSCAPE, the TV stripe and a slanted HD-2D chip.
	var brand := VBoxContainer.new()
	brand.alignment = BoxContainer.ALIGNMENT_CENTER
	brand.add_theme_constant_override("separation", 5)
	brand.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UIWidgets.place(brand, 0.5, 1.0, -220, -126, 440, 100)
	pg.add_child(brand)
	var logo := UIWidgets.label("VELOSCAPE", 50, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	logo.add_theme_font_override("font", HudKit.num())
	logo.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	logo.add_theme_constant_override("shadow_offset_x", 2)
	logo.add_theme_constant_override("shadow_offset_y", 2)
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand.add_child(logo)
	var stripe_wrap := CenterContainer.new()
	stripe_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand.add_child(stripe_wrap)
	var stripe := UIWidgets.Stripe.new()
	stripe.custom_minimum_size = Vector2(236, 5)
	stripe_wrap.add_child(stripe)
	var badge_wrap := CenterContainer.new()
	badge_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand.add_child(badge_wrap)
	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bsb := UIWidgets.slant_box(Color(0.035, 0.042, 0.065, 0.86), 16, 2, 16, 2)
	bsb.edge = Color(1, 1, 1, 1)
	bsb.edge_w = 4.0
	bsb.accent_mask = 2
	badge.add_theme_stylebox_override("panel", bsb)
	badge_wrap.add_child(badge)
	var btxt := UIWidgets.label("HD-2D", 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	btxt.add_theme_font_override("font", HudKit.lbl())
	btxt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(btxt)

	# Bottom-right: direct Quick Ride CTA button + tagline.
	var br := VBoxContainer.new()
	br.alignment = BoxContainer.ALIGNMENT_END
	br.add_theme_constant_override("separation", 8)
	UIWidgets.place(br, 1.0, 1.0, -364, -124, 300, 92)
	pg.add_child(br)
	var ver := UIWidgets.label(TAGLINE, 14, Color(0.88, 0.91, 0.95, 0.8), HORIZONTAL_ALIGNMENT_RIGHT)
	ver.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	ver.add_theme_constant_override("shadow_offset_x", 1)
	ver.add_theme_constant_override("shadow_offset_y", 1)
	br.add_child(ver)
	var qbtn := _big_button("QUICK RIDE", true)
	qbtn.custom_minimum_size = Vector2(300, 54)
	qbtn.add_theme_font_size_override("font_size", 26)
	qbtn.pressed.connect(func(): _on_menu("QUICK_RIDE"))
	br.add_child(qbtn)

	_refresh_title_meta()


func _top_nav_btn(text: String, action: String, highlight := false) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 42)
	b.add_theme_font_override("font", HudKit.num())
	b.add_theme_font_size_override("font_size", 24)
	var bb := UIWidgets.button_boxes(18, 4, 18, 4)
	var norm: HudKit.SlantBox = bb["normal"]
	var hov: HudKit.SlantBox = bb["hover"]
	if highlight:
		norm = bb["pressed"]
		hov = norm.copy()
		hov.bottom = Color.WHITE
		hov.bottom_w = 3.0
		hov.line = Color(1, 1, 1, 0.6)
	else:
		norm.fill = Color(0.035, 0.042, 0.065, 0.62)
	b.add_theme_stylebox_override("normal", norm)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("focus", bb["focus"])
	b.add_theme_stylebox_override("pressed", hov)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.pressed.connect(func(): _on_menu(action))
	return b


func _bento_card(parent: Control, rect: Rect2, action: String, title: String, desc: String,
		look: String, fg: Color, sub_fg: Color, art_kind: String, layout: String) -> Button:
	return _bento_card_with_sub(parent, rect, action, title, desc, look, fg, sub_fg, art_kind, layout)["btn"]


const BENTO_MID := 280.0      # the bento grid's middle height: every card's slant passes through the same lines

## Draws a card's parallelogram as a mask (clip_children): its children (the live clip and its scrim) only show inside.
class CardMask extends Control:
	var box: HudKit.SlantBox
	var inset_left := 0.0
	var inset_bottom := 5.0       # leave room for the hover underline

	func _draw() -> void:
		var q := box.quad(Rect2(Vector2.ZERO, size))
		var f := inset_bottom / maxf(size.y, 1.0)
		q[2] = q[2].lerp(q[1], f)
		q[3] = q[3].lerp(q[0], f)
		q[0].x += inset_left
		q[3].x += inset_left
		draw_colored_polygon(q, Color.WHITE)


## A title-screen card in the ride screen's look. `look`: "primary" (accent card), "glass" (dark glass, accent edge bar),
## "quit" (dark glass, red edge bar). The card leans with the grid (BENTO_MID), its text follows the slant.
func _bento_card_with_sub(parent: Control, rect: Rect2, action: String, title: String, desc: String,
		look: String, fg: Color, sub_fg: Color, art_kind: String, layout: String) -> Dictionary:
	var sk := HudKit.SKEW
	var cy := rect.position.y + rect.size.y * 0.5
	var b := Button.new()
	b.position = rect.position + Vector2((BENTO_MID - cy) * sk, 0.0)
	b.size = rect.size
	b.pivot_offset = rect.size * 0.5
	var h := rect.size.y
	var lean := h * 0.5 * sk
	var edge_w := 0.0 if look == "primary" else 6.0
	var at_y := func(y: float) -> float: return (h * 0.5 - y) * sk     # where the left edge is at height y

	var norm := UIWidgets.slant_box(UIWidgets.GLASS, 0, 0, 0, 0)
	norm.shadow = 10.0
	norm.line = Color(1, 1, 1, 0.14)
	if look == "primary":
		norm.fill = Color(1, 1, 1, 1)
		norm.line = Color(1, 1, 1, 0.34)
		norm.accent_mask = 1
	else:
		norm.edge = HudKit.RED if look == "quit" else Color(1, 1, 1, 1)
		norm.edge_w = edge_w
		norm.accent_mask = 0 if look == "quit" else 2
	var hov := norm.copy()
	hov.line_w = 1.5
	hov.shadow = 14.0
	hov.bottom_w = 5.0
	if look == "primary":
		hov.line = Color(1, 1, 1, 0.85)
		hov.bottom = Color.WHITE
	else:
		hov.fill = Color(0.07, 0.085, 0.115, 0.92)
		hov.line = Color(1, 1, 1, 0.30)
		hov.bottom = HudKit.RED if look == "quit" else Color(1, 1, 1, 1)
		if look != "quit":
			hov.accent_mask = 2 | 4
	b.add_theme_stylebox_override("normal", norm)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("focus", UIWidgets.focus_ring())
	b.add_theme_stylebox_override("pressed", hov)

	var pad := (24.0 if layout != "small" else 18.0) + edge_w
	var title_sz := 40 if layout == "tall" else (36 if layout == "wide" else 28)
	var desc_sz := 15 if layout != "small" else 13

	# For the tall RIDE and CLIMBS hero cards, display real in-game HD-2D animated clips
	# full-bleed inside the card (clipped to its slanted shape) with a top scrim so the title & subtitle stay crisp.
	var live_anim := false
	if layout == "tall" and (art_kind == "ride" or art_kind == "climbs"):
		var anim_path := Settings.assets_dir().path_join("textures_hd2d/ui/menu_%s_anim.png" % art_kind)
		if FileAccess.file_exists(anim_path):
			var img := Image.load_from_file(anim_path)
			if img != null and not img.is_empty():
				live_anim = true
				var sheet_tex := ImageTexture.create_from_image(img)
				var cols := 4
				var rows := 3
				var fw := img.get_width() / cols
				var fh := img.get_height() / rows
				var at := AtlasTexture.new()
				at.atlas = sheet_tex
				at.region = Rect2(0, 0, fw, fh)
				var clip := CardMask.new()
				clip.box = norm
				clip.inset_left = edge_w
				clip.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
				clip.position = Vector2.ZERO
				clip.size = rect.size
				clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
				b.add_child(clip)

				var art_bg := TextureRect.new()
				art_bg.texture = at
				art_bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				art_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				art_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
				art_bg.position = Vector2(-lean, 74.0)
				art_bg.size = Vector2(rect.size.x + lean * 2.0, rect.size.y - 74.0)
				art_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
				clip.add_child(art_bg)

				# Top scrim blending the card's own colour into the live clip
				var top_col := HudKit.accent() if look == "primary" else Color(0.035, 0.042, 0.065)
				var grad := Gradient.new()
				grad.offsets = PackedFloat32Array([0.0, 0.24, 0.44, 1.0])
				grad.colors = PackedColorArray([
					Color(top_col, 0.98),
					Color(top_col, 0.90),
					Color(top_col, 0.0),
					Color(0.0, 0.0, 0.0, 0.0),
				])
				var gtex := GradientTexture2D.new()
				gtex.gradient = grad
				gtex.fill_from = Vector2(0.5, 0.0)
				gtex.fill_to = Vector2(0.5, 1.0)
				gtex.width = 8
				gtex.height = 128
				var scrim := TextureRect.new()
				scrim.texture = gtex
				scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				scrim.stretch_mode = TextureRect.STRETCH_SCALE
				scrim.position = Vector2(-lean, 0.0)
				scrim.size = Vector2(rect.size.x + lean * 2.0, rect.size.y)
				scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
				clip.add_child(scrim)

				_anim_cards.append({
					"atlas": at, "cols": cols, "rows": rows,
					"fw": fw, "fh": fh, "fps": 8.0,
					"t": 0.0 if art_kind == "ride" else 0.6,
				})

	var ty := 16.0 if layout != "small" else 12.0
	var ttl := UIWidgets.label(title, title_sz, fg)
	ttl.add_theme_font_override("font", HudKit.num())
	ttl.position = Vector2(pad + at_y.call(ty), ty)
	ttl.size = Vector2(rect.size.x - pad * 2.0, 44.0)
	ttl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if live_anim:
		ttl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
		ttl.add_theme_constant_override("shadow_offset_x", 1)
		ttl.add_theme_constant_override("shadow_offset_y", 2)
	b.add_child(ttl)

	var dy := 64.0 if layout != "small" else 46.0
	var dh := 96.0 if layout == "tall" else 64.0
	var dlbl := UIWidgets.label(desc, desc_sz, sub_fg)
	dlbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	dlbl.position = Vector2(pad + at_y.call(dy), dy)
	dlbl.size = Vector2(((rect.size.x - pad * 2.0) if layout != "wide" else 310.0) - dh * sk, dh)
	dlbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if live_anim:
		dlbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
		dlbl.add_theme_constant_override("shadow_offset_x", 1)
		dlbl.add_theme_constant_override("shadow_offset_y", 1)
	b.add_child(dlbl)

	if not live_anim:
		var art := TextureRect.new()
		art.texture = MenuArt.card_art(art_kind)
		art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if layout == "tall":
			art.position = Vector2(0.0, rect.size.y - 210.0)
			art.size = Vector2(rect.size.x, 210.0)
			art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		elif layout == "wide":
			art.position = Vector2(rect.size.x - 284.0, 12.0)
			art.size = Vector2(268.0, rect.size.y - 24.0)
		else:
			art.position = Vector2(18.0 + edge_w + at_y.call(rect.size.y - 46.0), rect.size.y - 82.0)
			art.size = Vector2(rect.size.x - 36.0 - edge_w, 72.0)
		b.add_child(art)

	var hover_fn := func(on: bool):
		if on and DESCRIPTIONS.has(action):
			_menu_desc.text = DESCRIPTIONS[action]
		var tw := b.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(b, "scale", Vector2(1.018, 1.018) if on else Vector2.ONE, 0.12)
	b.mouse_entered.connect(func(): hover_fn.call(true))
	b.mouse_exited.connect(func(): hover_fn.call(false))
	b.focus_entered.connect(func(): hover_fn.call(true))
	b.focus_exited.connect(func(): hover_fn.call(false))
	b.pressed.connect(_on_menu.bind(action))
	parent.add_child(b)
	return {"btn": b, "sub": dlbl}


func _refresh_title_meta() -> void:
	var earned := Badges.load_all().size()
	if _climbs_card_sub != null:
		_climbs_card_sub.text = "Challenge the UK's top 100 climbs.\n%d / 100 summit badges earned." % earned
	var qs := _quest_summary()
	if _quests_card_sub != null:
		_quests_card_sub.text = "%d / %d challenges completed · %d Ride Coins available to spend." % [
			int(qs["done"]), int(qs["total"]), int(qs["coins"])]
		# a journey under way comes first (challenges.gd)
		for jy in ChallengeLib.journeys():
			var pj := ChallengeLib.progress(str(jy["id"]))
			var tot := maxf(float(jy["info"].get("total", 0.0)), 1.0)
			_quests_card_sub.text = "%s: %d%% ridden.
" % [str(jy["info"].get("name", "Journey")),
				int(floor(clampf(float(pj.get("d", 0.0)), 0.0, tot) / tot * 100.0))] + _quests_card_sub.text
			break
	if _shop_card_sub != null:
		_shop_card_sub.text = "%d Ride Coins\nKit & flair." % int(qs["coins"])


func _on_menu(item: String) -> void:
	match item:
		"RIDE":
			_show_page("routes")
		"QUICK_RIDE":
			_show_page("ride")
		"GARAGE":
			_show_page("garage")
		"ROUTES":
			_show_page("routes")
		"CLIMBS":
			_show_page("climbs")
		"QUESTS":
			_show_page("quests")
		"SHOP":
			_show_page("shop")
		"WORKOUTS":
			_show_page("workouts")
		"DEVICES":
			_show_page("devices")
		"SETTINGS":
			_show_page("settings")
		"QUIT":
			Devices.stop_bridge()
			get_tree().quit()

## Update the maps without building ride scenery.
func show_world(w: WorldData) -> void:
	world_data = w
	for p in [_card_profile, _ride_profile, _routes_profile]:
		if p != null:
			(p as UIWidgets.Profile).world = w
			(p as Control).queue_redraw()
	for m in [_card_map, _ride_map, _routes_map]:
		if m != null:
			(m as UIWidgets.MiniMap).show_start(w)
	if is_instance_valid(_go_ride_page):
		_go_ride_page.call("set_minimap_world", w)

func _route_stats(w: Dictionary) -> String:
	var r: Dictionary = w["route"]
	var climbs: Array = r.get("climbs", [])
	return "%.1f km   +%d m   %d climb%s   %s" % [r["length"] / 1000.0, int(r.get("ascent", 0)), climbs.size(),
		"" if climbs.size() == 1 else "s",
		"out and back" if str(r.get("kind", "")) == "out_and_back" else ("loop" if r.get("closed", false) else "point to point")]

# --------------------------------------------------------------------------- garage page
const GarageLib := preload("res://scripts/garage.gd")

func _build_garage() -> void:
	var pg := _page_root("garage")
	_header(pg, "GARAGE")
	var g: Control = GarageLib.new()
	progression_garage = g
	pg.add_child(g)
	g.changed.connect(func(): settings_changed.emit())
	var shops_btn := Button.new()
	shops_btn.text = "BIKE & GEAR SHOPS  ▸"
	GtUI.style_pill_button(shops_btn, true, 18)
	shops_btn.pressed.connect(func(): _open_progression_store("bikes"))
	UIWidgets.place(shops_btn, 0.5, 0.0, -130, 96, 260, 40)
	pg.add_child(shops_btn)
	_focus_first["garage"] = g.focus_first

# --------------------------------------------------------------------------- ride page
func _build_ride() -> void:
	var pg := _page_root("ride")
	_header(pg, "RIDE")
	var left := _card(pg, 0.0, 0.0, 80, 160, 1010, 760)
	left.add_child(_small("ROUTE"))
	_ride_name = UIWidgets.ink_label("", 42, UIWidgets.INK)
	_ride_name.add_theme_font_override("font", HudKit.num())
	_ride_name.clip_text = true
	left.add_child(_ride_name)
	_ride_stats = UIWidgets.ink_label("", 20, UIWidgets.INK_MUTED)
	left.add_child(_ride_stats)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 16)
	left.add_child(hb)
	_ride_map = UIWidgets.MiniMap.new()
	_ride_map.custom_minimum_size = Vector2(400, 400)
	_ride_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(_ride_map)
	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 10)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(info)
	_start_box = VBoxContainer.new()
	info.add_child(_start_box)
	_start_box.add_child(UIWidgets.ink_label("Start at (km)", 18, UIWidgets.INK_MUTED))
	start_spin = SpinBox.new()
	start_spin.step = 0.1
	start_spin.min_value = 0.0
	start_spin.custom_minimum_size = Vector2(200, 0)
	_start_box.add_child(start_spin)
	# A climb (Climbs page): how much of its generated warm-up road to ride first (owner, 20 Nov 2026).
	_lead_box = VBoxContainer.new()
	_lead_box.visible = false
	info.add_child(_lead_box)
	_lead_box.add_child(UIWidgets.ink_label("Warm-up lead-in before the climb (km)", 18, UIWidgets.INK_MUTED))
	_lead_spin = SpinBox.new()
	_lead_spin.min_value = 0.0
	_lead_spin.max_value = 15.0
	_lead_spin.step = 0.5
	_lead_spin.value = float(Settings.lead_in_km)
	_lead_spin.custom_minimum_size = Vector2(200, 0)
	_lead_spin.value_changed.connect(func(v): Settings.lead_in_km = v; Settings.save_settings())
	_lead_box.add_child(_lead_spin)
	var change := Button.new()
	change.text = "Choose route..."
	change.pressed.connect(func(): _show_page("routes"))
	info.add_child(change)
	info.add_child(_spacer(10))
	info.add_child(_small("SEGMENTS"))
	_ride_segs = UIWidgets.ink_label("", 17, UIWidgets.INK_MUTED)
	_ride_segs.autowrap_mode = TextServer.AUTOWRAP_WORD
	info.add_child(_ride_segs)
	var segb := Button.new()
	segb.text = "Segments and PRs..."
	segb.pressed.connect(func(): _show_page("segments"))
	info.add_child(segb)
	_ride_profile = UIWidgets.Profile.new()
	_ride_profile.custom_minimum_size = Vector2(0, 200)
	_ride_profile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(_ride_profile)

	var right := _card(pg, 1.0, 0.0, -820, 160, 740, 760)
	right.add_child(_small("HOW DO YOU WANT TO RIDE?"))
	_ride_mode = UIWidgets.ink_label("", 28, UIWidgets.INK)
	_ride_mode.add_theme_font_override("font", HudKit.num())
	_ride_mode.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_ride_mode)
	var mb := HBoxContainer.new()
	mb.add_theme_constant_override("separation", 10)
	right.add_child(mb)
	var free := Button.new()
	free.text = "Free ride"
	free.pressed.connect(func(): selected_workout = -1; _update_ride_page())
	mb.add_child(free)
	var wk := Button.new()
	wk.text = "Choose a workout..."
	wk.pressed.connect(func(): _show_page("workouts"))
	mb.add_child(wk)
	right.add_child(_spacer(14))
	right.add_child(_small("WORLD"))
	right.add_child(_setting_spin("Trainer difficulty (%)", "trainer_difficulty", 0, 100, 5, 100.0))
	right.add_child(_lp_fixed(_setting_spin("Time of day (h, 21+ = night)", "time_of_day", 0, 24, 0.5)))
	right.add_child(_spacer(14))
	right.add_child(_small("DEVICES"))
	_ride_device = UIWidgets.ink_label("", 18, UIWidgets.INK_MUTED)
	_ride_device.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_ride_device)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(spacer)
	start_btn = _big_button("START RIDE", true)
	start_btn.custom_minimum_size = Vector2(0, 84)
	start_btn.add_theme_font_size_override("font_size", 34)
	start_btn.pressed.connect(_on_start)
	right.add_child(start_btn)
	_focus_first["ride"] = start_btn

func _update_ride_page() -> void:
	if selected_world >= 0 and selected_world < worlds.size():
		var w: Dictionary = worlds[selected_world]
		_ride_name.text = str(w["name"])
		_ride_stats.text = _route_stats(w)
		var r: Dictionary = w["route"]
		start_spin.max_value = maxf(0.0, r["length"] / 1000.0 - 0.2)
		var cl = w.get("climb")
		_lead_box.visible = typeof(cl) == TYPE_DICTIONARY
		_start_box.visible = not _lead_box.visible
		if _lead_box.visible:
			_lead_spin.max_value = floorf(float(cl.get("lead_in_m", 15000.0)) / 500.0) * 0.5
		var segs := SegLib.load_for(str(w["dir"]))
		var with_pr := 0
		for sg in segs:
			if typeof(sg.get("pr")) == TYPE_DICTIONARY:
				with_pr += 1
		if segs.is_empty():
			_ride_segs.text = "None yet. Add some to set PRs and race your ghost."
		else:
			_ride_segs.text = "%d segment%s, %d with a PR: your ghost races you on those." % [segs.size(), "" if segs.size() == 1 else "s", with_pr]
	else:
		_ride_name.text = "No route yet"
		_ride_stats.text = "Choose RIDE on the menu to import a GPX file."
	if selected_workout < 0:
		_ride_mode.text = "Free ride: the trainer follows the gradient"
	else:
		var wk: Dictionary = workouts[selected_workout]
		_ride_mode.text = "Workout: %s   ·   Venue: Lee Valley VeloPark, London (250m)" % wk["name"]
	start_btn.disabled = worlds.is_empty()

func _is_velodrome(w: Dictionary) -> bool:
	if str(w.get("kind", "")) == "velodrome":
		return true
	var r = w.get("route")
	return typeof(r) == TYPE_DICTIONARY and str((r as Dictionary).get("kind", "")) == "velodrome"

func _velodrome_world_dir(slug := "") -> String:
	var want := slug if slug != "" else selected_velodrome_slug
	for w in worlds:
		if str(w.get("dir", "")).get_file() == want:
			return str(w["dir"])
	return Settings.worlds_dir().path_join(want)

func _on_start() -> void:
	if selected_workout >= 0 and selected_workout < workouts.size():
		start_ride.emit(_velodrome_world_dir(), workouts[selected_workout], 0.0)
		return
	if selected_world < 0 or selected_world >= worlds.size():
		return
	var wk := {}
	var km := start_spin.value
	var cl = worlds[selected_world].get("climb")
	if typeof(cl) == TYPE_DICTIONARY:
		km = maxf(0.0, float(cl.get("start_s", 0.0)) / 1000.0 - _lead_spin.value - 0.03)   # (30 m before the gate at least)
	start_ride.emit(worlds[selected_world]["dir"], wk, km)

# --------------------------------------------------------------------------- routes & climbs pages
## GO CLIMB: unified Grand Tour alpine switchback page (UK Top 100 climbs + detected route climbs).
func _build_climbs() -> void:
	var pg := _page_root("top_climbs")
	_go_climb_page = GoClimbPage.new()
	pg.add_child(_go_climb_page)
	_go_climb_page.back_requested.connect(_back)
	_go_climb_page.build_requested.connect(_build_climb)
	_go_climb_page.ride_world_requested.connect(_ride_world)
	_go_climb_page.route_climb_requested.connect(func(path: String, start_m: float, end_m: float):
		start_ride.emit(path, {"isolated_climb_end": end_m}, maxf(0.0, start_m - 1.0) / 1000.0))


# --------------------------------------------------------------------------- quests & shop pages
func _quest_entries() -> Array:
	var badges := Badges.load_all()
	var n_badges := badges.size()
	var n_rides := 0
	var rdir := Settings.rides_dir()
	var da := DirAccess.open(rdir)
	if da != null:
		da.list_dir_begin()
		var f := da.get_next()
		while f != "":
			if not da.current_is_dir() and f.to_lower().ends_with(".tcx"):
				n_rides += 1
			f = da.get_next()
		da.list_dir_end()
	var n_routes := _route_rows.size()
	var n_prs := 0
	for w in worlds:
		for sg in SegLib.load_for(str(w["dir"])):
			if typeof(sg.get("pr")) == TYPE_DICTIONARY:
				n_prs += 1
	return [
		{"title": "First Spin", "desc": "Complete and save your first ride.", "cur": mini(n_rides, 1), "goal": 1, "coins": 100},
		{"title": "Regular Rider", "desc": "Log 5 saved rides in your Rides folder.", "cur": mini(n_rides, 5), "goal": 5, "coins": 250},
		{"title": "Route Explorer", "desc": "Build or collect 3 routes in your Ride library.", "cur": mini(n_routes, 3), "goal": 3, "coins": 150},
		{"title": "First Summit", "desc": "Reach the summit of any UK Top 100 climb.", "cur": mini(n_badges, 1), "goal": 1, "coins": 200},
		{"title": "Mountain Goat", "desc": "Earn 5 UK Top 100 climb badges.", "cur": mini(n_badges, 5), "goal": 5, "coins": 500},
		{"title": "Segment Chaser", "desc": "Set a personal record on a saved segment.", "cur": mini(n_prs, 1), "goal": 1, "coins": 150},
	]


func _quest_summary() -> Dictionary:
	var entries := _quest_entries()
	var done := 0
	var coins := Badges.load_all().size() * 50
	for q in entries:
		if int(q["cur"]) >= int(q["goal"]):
			done += 1
			coins += int(q["coins"])
	return {"done": done, "total": entries.size(), "coins": coins}


func _build_quests() -> void:
	var pg := _page_root("quests")
	_header(pg, "QUESTS")
	_quests_coins_l = UIWidgets.label("", 24, UIWidgets.accent(), HORIZONTAL_ALIGNMENT_RIGHT)
	_quests_coins_l.add_theme_font_override("font", HudKit.num())
	UIWidgets.place(_quests_coins_l, 1.0, 0.0, -560, 38, 480, 40)
	pg.add_child(_quests_coins_l)

	var left := _card(pg, 0.0, 0.0, 80, 160, 1140, 760)
	left.add_child(_small("ACTIVE CHALLENGES"))
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(sc)
	_quests_list_box = VBoxContainer.new()
	_quests_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quests_list_box.add_theme_constant_override("separation", 12)
	sc.add_child(_quests_list_box)

	var right := _card(pg, 1.0, 0.0, -640, 160, 560, 760)
	right.add_child(_small("REWARDS & PROGRESSION"))
	var art := TextureRect.new()
	art.texture = MenuArt.card_art("quests")
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.custom_minimum_size = Vector2(0, 180)
	right.add_child(art)
	var info := UIWidgets.ink_label("Complete rides, segment PRs, and UK Top 100 climb badges to earn Ride Coins for the Shop.", 19, UIWidgets.INK_MUTED)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(info)
	var sp := Control.new()
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(sp)
	var shop_btn := _big_button("VISIT SHOP", true)
	shop_btn.pressed.connect(func(): _show_page("shop"))
	right.add_child(shop_btn)
	_focus_first["quests"] = shop_btn


func _refresh_quests() -> void:
	if _quests_list_box == null:
		return
	for c in _quests_list_box.get_children():
		c.queue_free()
	var qs := _quest_summary()
	_quests_coins_l.text = "%d RIDE COINS   ·   %d / %d COMPLETE" % [int(qs["coins"]), int(qs["done"]), int(qs["total"])]
	# Journeys first (the Coast to Coast ...): one long road, ridden a bit at a time (challenges.gd, journey.gd).
	var first_go: Button = null
	for jy in ChallengeLib.journeys():
		var row := _journey_row(jy)
		_quests_list_box.add_child(row)
		if first_go == null:
			first_go = row.get_meta("go")
	if first_go != null:
		_focus_first["quests"] = first_go
	for q in _quest_entries():
		var cur := int(q["cur"])
		var goal := int(q["goal"])
		var finished := cur >= goal
		var row_box := PanelContainer.new()
		var sb := UIWidgets.slant_box(UIWidgets.GLASS_INSET, 22, 14, 18, 14, 0.0)
		sb.edge = Color("34c77b") if finished else Color(1, 1, 1, 0.18)
		sb.edge_w = 5.0
		row_box.add_theme_stylebox_override("panel", sb)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 16)
		row_box.add_child(hb)
		var txt := VBoxContainer.new()
		txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		txt.add_theme_constant_override("separation", 4)
		hb.add_child(txt)
		var t_lbl := UIWidgets.ink_label(str(q["title"]), 24, Color("34c77b") if finished else UIWidgets.INK)
		t_lbl.add_theme_font_override("font", HudKit.num())
		txt.add_child(t_lbl)
		txt.add_child(UIWidgets.ink_label(str(q["desc"]), 16, UIWidgets.INK_MUTED))
		var bar := ProgressBar.new()
		bar.max_value = float(goal)
		bar.value = float(cur)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 10)
		txt.add_child(bar)
		var right_col := VBoxContainer.new()
		right_col.alignment = BoxContainer.ALIGNMENT_CENTER
		right_col.custom_minimum_size = Vector2(180, 0)
		hb.add_child(right_col)
		var stat := UIWidgets.ink_label("DONE" if finished else ("%d / %d" % [cur, goal]), 22, Color("34c77b") if finished else UIWidgets.INK, HORIZONTAL_ALIGNMENT_RIGHT)
		stat.add_theme_font_override("font", HudKit.num())
		right_col.add_child(stat)
		var coin_lbl := UIWidgets.ink_label("+%d Coins" % int(q["coins"]), 15, UIWidgets.accent(), HORIZONTAL_ALIGNMENT_RIGHT)
		coin_lbl.add_theme_font_override("font", HudKit.bold())
		right_col.add_child(coin_lbl)
		_quests_list_box.add_child(row_box)


## One journey on the QUESTS page (owner, 9 Dec 2026: "be able to complete 100% of the route ... jump on at any time
## and resume where i was"): how far along it you are, RESUME (or START), START OVER (asks again first) and, once the
## finish has been reached, a COMPLETE mark. RESUME starts the section that owns that point at that point.
func _journey_row(jy: Dictionary) -> Control:
	var info: Dictionary = jy["info"]
	var id := str(jy["id"])
	var total := maxf(float(info.get("total", 0.0)), 1.0)
	var p := ChallengeLib.progress(id)
	var d := clampf(float(p.get("d", 0.0)), 0.0, total)
	var done: bool = p.get("done", false)
	var at_end := d >= total - ChallengeLib.END_MARGIN
	var pct := d / total * 100.0
	var green := Color("34c77b")
	var row_box := PanelContainer.new()
	var sb := UIWidgets.slant_box(UIWidgets.GLASS_INSET, 24, 18, 20, 18, 0.0)
	sb.edge = green if done else UIWidgets.accent()
	sb.edge_w = 6.0
	row_box.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	row_box.add_child(hb)
	var txt := VBoxContainer.new()
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	txt.add_theme_constant_override("separation", 6)
	hb.add_child(txt)
	var tag := UIWidgets.ink_label("JOURNEY" + ("  ·  COMPLETE" if done else ""), 14, green if done else UIWidgets.accent())
	tag.add_theme_font_override("font", HudKit.bold())
	txt.add_child(tag)
	var t_lbl := UIWidgets.ink_label(str(info.get("name", id)).to_upper(), 32, UIWidgets.INK)
	t_lbl.add_theme_font_override("font", HudKit.num())
	txt.add_child(t_lbl)
	var imp := HudKit.imperial()
	var unit := 1609.344 if imp else 1000.0
	var un := "mi" if imp else "km"
	var where := ""
	if str(info.get("from", "")) != "" and str(info.get("to", "")) != "":
		where = "%s to %s  ·  " % [str(info["from"]), str(info["to"])]
	var len_s := ("%.0f" if total / unit >= 100.0 else "%.1f") % (total / unit)
	var sub := UIWidgets.ink_label("%s%s %s  ·  %s climbing  ·  one road, stop and carry on whenever you like" % [where, len_s, un,
		("%d ft" % int(float(info.get("ascent", 0.0)) * 3.28084)) if imp else ("%d m" % int(info.get("ascent", 0.0)))], 16, UIWidgets.INK_MUTED)
	# wraps rather than widening the list (9 Dec 2026: the real C2C's "Whitehaven to Sunderland" made this line wider than
	# the panel, and every quest row's right-hand column - DONE, 1 / 5, +100 Coins - went out of sight)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	txt.add_child(sub)
	var bar := ProgressBar.new()
	bar.max_value = 100.0
	bar.value = pct
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 14)
	txt.add_child(bar)
	var status := "%.1f of %.1f %s ridden  ·  %d%%" % [d / unit, total / unit, un, int(floor(pct))]
	if p.has("updated") and d > 0.0:
		var dd := Time.get_datetime_dict_from_unix_time(int(float(p["updated"])))
		var months := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
		status += "  ·  last ridden %d %s" % [int(dd["day"]), months[clampi(int(dd["month"]) - 1, 0, 11)]]
	var st_lbl := UIWidgets.ink_label(status, 18, UIWidgets.INK)
	st_lbl.add_theme_font_override("font", HudKit.bold())
	txt.add_child(st_lbl)
	var right_col := VBoxContainer.new()
	right_col.alignment = BoxContainer.ALIGNMENT_CENTER
	right_col.custom_minimum_size = Vector2(250, 0)
	right_col.add_theme_constant_override("separation", 10)
	hb.add_child(right_col)
	var go := _big_button("START" if d <= 0.0 else ("RIDE AGAIN" if at_end else "RESUME"), true)
	go.pressed.connect(func():
		if at_end:
			ChallengeLib.start_over(id)
		_start_journey(jy, 0.0 if at_end else d))
	right_col.add_child(go)
	row_box.set_meta("go", go)
	if d > 0.0 and not at_end:
		var over := Button.new()
		over.text = "Start over"
		over.custom_minimum_size = Vector2(0, 44)
		over.add_theme_font_size_override("font_size", 18)
		over.pressed.connect(func():
			if not over.has_meta("armed"):
				over.set_meta("armed", true)
				over.text = "Press again: back to the start"
				for k in ["font_color", "font_hover_color", "font_pressed_color"]:
					over.add_theme_color_override(k, Color("c0392b"))
				return
			ChallengeLib.start_over(id)
			_refresh_quests()
			var f = _focus_first.get("quests")       # (the pressed button has gone: keep pad / keyboard focus)
			if f is Control:
				(f as Control).call_deferred("grab_focus"))
		right_col.add_child(over)
	return row_box

## Ride a journey from distance d (m from its start): the section that owns d, at that point.
func _start_journey(jy: Dictionary, d: float) -> void:
	var at := ChallengeLib.section_at(str(jy["dir"]), jy["info"], d)
	if at.is_empty():
		return
	print("Journey %s: starting at km %.2f (section %s, its km %.3f)" % [str(jy["id"]), d / 1000.0, str(at["dir"]).get_file(), float(at["s"]) / 1000.0])
	start_ride.emit(str(at["dir"]), {}, float(at["s"]) / 1000.0)

func _build_shop() -> void:
	var pg := _page_root("shop")
	_header(pg, "SHOP")
	_shop_coins_l = UIWidgets.label("", 24, UIWidgets.accent(), HORIZONTAL_ALIGNMENT_RIGHT)
	_shop_coins_l.add_theme_font_override("font", HudKit.num())
	UIWidgets.place(_shop_coins_l, 1.0, 0.0, -560, 38, 480, 40)
	pg.add_child(_shop_coins_l)

	var main_card := _card(pg, 0.0, 0.0, 80, 160, 1760, 760)
	var top_hb := HBoxContainer.new()
	top_hb.add_theme_constant_override("separation", 18)
	main_card.add_child(top_hb)
	var art := TextureRect.new()
	art.texture = MenuArt.card_art("shop")
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.custom_minimum_size = Vector2(128, 80)
	top_hb.add_child(art)
	var head_txt := VBoxContainer.new()
	head_txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_hb.add_child(head_txt)
	head_txt.add_child(_small("VILLAGE BIKE SHOP · COMING SOON"))
	var shop_intro := UIWidgets.ink_label("Unlockable pixel jerseys, carbon wheelsets, frames, and roadside flair are in development. Earn Ride Coins in Quests now — free kit customisation is already available in the Garage.", 18, UIWidgets.INK_MUTED)
	shop_intro.autowrap_mode = TextServer.AUTOWRAP_WORD
	head_txt.add_child(shop_intro)
	var garage_btn := _big_button("OPEN GARAGE", true)
	garage_btn.custom_minimum_size = Vector2(240, 56)
	garage_btn.pressed.connect(func(): _show_page("garage"))
	top_hb.add_child(garage_btn)
	_focus_first["shop"] = garage_btn

	main_card.add_child(_spacer(8))
	_shop_grid_box = GridContainer.new()
	_shop_grid_box.columns = 3
	_shop_grid_box.add_theme_constant_override("h_separation", 18)
	_shop_grid_box.add_theme_constant_override("v_separation", 18)
	_shop_grid_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_card.add_child(_shop_grid_box)


func _refresh_shop() -> void:
	if _shop_grid_box == null:
		return
	var qs := _quest_summary()
	_shop_coins_l.text = "%d RIDE COINS" % int(qs["coins"])
	for c in _shop_grid_box.get_children():
		c.queue_free()
	var items := [
		["Heritage Wool Jersey", "Classic cream & amber stripes for countryside loops.", 150, "garage"],
		["50 mm Carbon Wheelset", "Deep-section aero wheels (available now in Garage).", 300, "garage"],
		["Peak District Cap", "Retro casquette unlocked via UK Top 100 climbs.", 200, "climbs"],
		["Golden Frame Paint", "Metallic bronze/gold finish for your road bike.", 450, "garage"],
		["Lantern Bell & Bag", "Touring saddlebag and warm evening headlamp glow.", 120, "quests"],
		["Village Banner Flair", "Custom roadside arches on your saved segments.", 500, "quests"],
	]
	for it in items:
		var p := PanelContainer.new()
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var sb := UIWidgets.slant_box(UIWidgets.GLASS_INSET, 24, 18, 18, 18, 0.0)
		sb.edge = Color(1, 1, 1, 0.18)
		sb.edge_w = 5.0
		p.add_theme_stylebox_override("panel", sb)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 8)
		p.add_child(v)
		v.add_child(_small("%d RIDE COINS" % int(it[2])))
		var nm := UIWidgets.ink_label(str(it[0]), 28, UIWidgets.INK)
		nm.add_theme_font_override("font", HudKit.num())
		v.add_child(nm)
		var desc := UIWidgets.ink_label(str(it[1]), 16, UIWidgets.INK_MUTED)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD
		desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		v.add_child(desc)
		var tag := UIWidgets.ink_label("LOCKED · COMING SOON", 13, UIWidgets.INK_MUTED)
		tag.add_theme_font_override("font", HudKit.bold())
		v.add_child(tag)
		_shop_grid_box.add_child(p)

## Select the route in this folder and open the Ride page (a climb from the Climbs page).
func _ride_world(wdir: String) -> void:
	for i in worlds.size():
		if str(worlds[i]["dir"]).simplify_path() == wdir.simplify_path():
			_select_world(i)
			_show_page("ride")
			return
	refresh_worlds()

## Climbs (the UK top-100 worlds, world.json "climb") have their own page and stay out of the Routes
## list (owner, 20 Nov 2026: "keep climbs separate from 'Routes'"). `worlds` still holds every world, so
## a climb can be the selected one; _route_rows maps a row of the Routes list to its index in `worlds`.
var _route_rows: Array = []

static func _is_climb(w: Dictionary) -> bool:
	return (w.get("climb") is Dictionary and not (w["climb"] as Dictionary).is_empty()) 		or str(w.get("dir", "")).get_file().begins_with("climb-")

func _select_world(i: int) -> void:
	if world_list != null:
		var row := _route_rows.find(i)
		if row >= 0:
			world_list.select(row)
		else:
			world_list.deselect_all()
	_on_world_selected(i)

func _build_routes() -> void:
	var pg := _page_root("routes")
	_go_ride_page = GoRidePage.new()
	pg.add_child(_go_ride_page)
	_go_ride_page.back_requested.connect(_back)
	_go_ride_page.world_selected.connect(func(wi: int): _select_world(wi))
	_go_ride_page.start_ride_requested.connect(func(wi: int):
		_select_world(wi)
		selected_workout = -1
		start_spin.value = 0.0
		_on_start())
	_go_ride_page.setup_ride_requested.connect(func(wi: int):
		_select_world(wi)
		_show_page("ride"))
	_go_ride_page.import_requested.connect(func(off: bool): _on_import(off))
	_go_ride_page.refresh_requested.connect(refresh_worlds)
	_go_ride_page.segments_requested.connect(func(): _show_page("segments"))
	_go_ride_page.workouts_requested.connect(func(): _show_page("workouts"))

# --------------------------------------------------------------------------- crash recovery
var _recover_root: ColorRect       # dims the menu and takes its clicks until the rider has chosen
var _recover_box: PanelContainer
var _recover_msg: Label
var _recover_btns: HBoxContainer

## A ride was left unfinished by a crash (main._offer_recovery): ask what to do with it.
## info: route, distance (m), time (s), when ("2026-11-12 17:40").
func offer_recovery(info: Dictionary) -> void:
	if is_instance_valid(_recover_root):
		_recover_root.queue_free()
	_recover_root = ColorRect.new()
	_recover_root.color = Color(0.0, 0.01, 0.02, 0.6)
	_recover_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_recover_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_recover_root)
	_recover_box = PanelContainer.new()
	var sb := UIWidgets.panel_box(30, 22, 24, 24)
	sb.fill = Color(0.035, 0.042, 0.065, 0.96)
	sb.bottom = Color(1, 1, 1, 1)
	sb.bottom_w = 4.0
	sb.accent_mask = 2 | 4
	sb.shadow = 14.0
	_recover_box.add_theme_stylebox_override("panel", sb)
	UIWidgets.place(_recover_box, 0.5, 0.5, -400, -150, 800, 0)
	_recover_box.grow_vertical = Control.GROW_DIRECTION_END
	_recover_root.add_child(_recover_box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_recover_box.add_child(v)
	var rec_tag := UIWidgets.ink_label("YOUR LAST RIDE DIDN'T FINISH PROPERLY", 14, UIWidgets.accent())
	rec_tag.add_theme_font_override("font", HudKit.bold())
	v.add_child(rec_tag)
	var rec_ttl := UIWidgets.ink_label(str(info.get("route", "")), 36, UIWidgets.INK)
	rec_ttl.add_theme_font_override("font", HudKit.num())
	v.add_child(rec_ttl)
	var secs := int(float(info.get("time", 0.0)))
	v.add_child(UIWidgets.ink_label("%.1f km in %d:%02d:%02d, last saved %s" % [float(info.get("distance", 0.0)) / 1000.0,
		secs / 3600, (secs / 60) % 60, secs % 60, str(info.get("when", ""))], 20, UIWidgets.INK_MUTED))
	_recover_msg = UIWidgets.ink_label("Resume puts you back on the road where it stopped, with the ride so far kept.", 17, UIWidgets.INK_MUTED)
	_recover_msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	_recover_msg.custom_minimum_size = Vector2(740, 0)
	v.add_child(_recover_msg)
	_recover_btns = HBoxContainer.new()
	_recover_btns.add_theme_constant_override("separation", 12)
	v.add_child(_recover_btns)
	var resume := _big_button("RESUME RIDE", true)
	resume.custom_minimum_size = Vector2(300, 62)
	resume.pressed.connect(func():
		_recover_root.visible = false
		recovery_choice.emit("resume"))
	_recover_btns.add_child(resume)
	var save := _big_button("Save it as it is")
	save.pressed.connect(func(): recovery_choice.emit("save"))
	_recover_btns.add_child(save)
	var discard := _big_button("Discard")
	discard.pressed.connect(func():
		if discard.text == "Discard":
			discard.text = "Discard for good?"   # second press does it
		else:
			_recover_root.visible = false
			recovery_choice.emit("discard"))
	_recover_btns.add_child(discard)
	resume.call_deferred("grab_focus")

## How saving (and uploading) the recovered ride went: shown in the recovery box, with a Close button.
func recovery_message(text: String) -> void:
	if not is_instance_valid(_recover_root) or not _recover_root.visible:
		return
	_recover_msg.add_theme_color_override("font_color", UIWidgets.INK)
	# The upload's answer goes under the "Saved: ..." line rather than replacing it.
	_recover_msg.text = (_recover_msg.text + "\n" + text) if _recover_msg.text.begins_with("Saved: ") and not text.begins_with("Saved: ") else text
	if text.contains("could not"):
		return   # the choices stay
	if _recover_btns.get_child_count() != 1:
		for c in _recover_btns.get_children():
			c.queue_free()
		var ok := _big_button("Close")
		ok.custom_minimum_size = Vector2(200, 62)
		ok.pressed.connect(func(): _recover_root.visible = false)
		_recover_btns.add_child(ok)

func refresh_worlds() -> void:
	world_data = null
	worlds = WorldData.list_worlds(Settings.worlds_dir())
	if world_list != null:
		world_list.clear()
	_route_rows = []
	for i in worlds.size():
		var w: Dictionary = worlds[i]
		if _is_climb(w) or _is_velodrome(w):
			continue
		var r: Dictionary = w["route"]
		_route_rows.append(i)
		if world_list != null:
			world_list.add_item("%s    |    %.1f km   +%d m" % [w["name"], r["length"] / 1000.0, int(r.get("ascent", 0))])
	if worlds.is_empty():
		selected_world = -1
		if info_l != null:
			info_l.text = "No routes yet. Import a GPX file (Strava, Komoot, RideWithGPS, Garmin...)."
		_card_name.text = "No route yet"
		_card_stats.text = "Choose RIDE to import a GPX file"
		start_btn.disabled = true
		if is_instance_valid(_go_ride_page):
			_go_ride_page.call("set_routes", worlds, _route_rows, -1)
		return
	# Keep the last route ridden / chosen selected (a climb too: it just isn't in the Routes list).
	var pick: int = _route_rows[0] if not _route_rows.is_empty() else 0
	for i in worlds.size():
		if str(worlds[i]["dir"]).get_file() == Settings.last_world:
			pick = i
	if is_instance_valid(_go_ride_page):
		_go_ride_page.call("set_routes", worlds, _route_rows, pick)
	_select_world(pick)
	start_btn.disabled = false

func _on_world_selected(i: int) -> void:
	selected_world = i
	var w: Dictionary = worlds[i]
	var r: Dictionary = w["route"]
	var src: Dictionary = w.get("sources", {})
	if info_l != null:
		info_l.text = "%s\n%s\n%d-%d m altitude, steepest %.0f%%\nTerrain: %s.  Map data: %s." % [
			w["name"], _route_stats(w), int(r.get("min_ele", 0)), int(r.get("max_ele", 0)), r.get("max_grade", 0) * 100.0,
			src.get("elevation", "?"), "OpenStreetMap" if src.get("osm", false) else "procedural"]
	_card_name.text = str(w["name"])
	_card_stats.text = _route_stats(w)
	start_spin.max_value = maxf(0.0, r["length"] / 1000.0 - 0.2)
	if Settings.last_world != str(w["dir"]).get_file():
		Settings.last_world = str(w["dir"]).get_file()
		Settings.save_settings()
	if world_data == null or world_data.dir != str(w["dir"]):
		preview_world.emit(w["dir"])

# --------------------------------------------------------------------------- segments page
## Elevation profile you can drag across to pick or fine-tune a segment; saved segments are drawn
## on it, and the point under the mouse on the route map shows as a dashed line.
class RangeProfile extends Control:
	signal range_changed(s0: float, s1: float)
	signal hovered(s: float)              # route distance under the mouse, -1 = none
	var world: WorldData
	var segs: Array = []
	var sel := -1
	var s0 := 0.0
	var s1 := 0.0
	var hover_s := -1.0
	var _drag := false
	var _anchor := 0.0

	func _init() -> void:
		mouse_exited.connect(func():
			show_hover(-1.0)
			hovered.emit(-1.0))

	## Show route distance s as a dashed line (-1 = none); no signal back.
	func show_hover(s: float) -> void:
		if absf(s - hover_s) > 0.01:
			hover_s = s
			queue_redraw()

	func _x_to_s(x: float) -> float:
		return clampf(x / maxf(size.x, 1.0), 0.0, 1.0) * (world.length if world else 0.0)

	func _s_to_x(s: float) -> float:
		return s / maxf(world.length, 1.0) * size.x

	func _gui_input(e: InputEvent) -> void:
		if world == null:
			return
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
			_drag = e.pressed
			if e.pressed:
				_anchor = _x_to_s(e.position.x)
				s0 = _anchor
				s1 = _anchor
				queue_redraw()
			elif absf(s1 - s0) > 20.0:
				range_changed.emit(minf(s0, s1), maxf(s0, s1))
		elif e is InputEventMouseMotion:
			var s := _x_to_s(e.position.x)
			show_hover(s)
			hovered.emit(s)
			if _drag:
				s0 = minf(_anchor, s)
				s1 = maxf(_anchor, s)
				queue_redraw()
				range_changed.emit(s0, s1)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.35))
		if world == null:
			return
		var font := get_theme_default_font()
		var w := size.x
		var h := size.y - 34.0
		var n := int(w / 3.0)
		var lo := INF
		var hi := -INF
		for i in n + 1:
			var e := world.elevation_at(world.length * i / n)
			lo = minf(lo, e)
			hi = maxf(hi, e)
		var span := maxf(hi - lo, 40.0)
		lo -= span * 0.08
		span *= 1.2
		var prev := Vector2.ZERO
		for i in n + 1:
			var s := world.length * i / n
			var p := Vector2(w * i / n, h - (world.elevation_at(s) - lo) / span * (h - 10.0))
			if i > 0:
				var col := UIWidgets.grade_color(world.grade_at(s))
				col.a = 0.8
				draw_polygon(PackedVector2Array([prev, p, Vector2(p.x, h), Vector2(prev.x, h)]), PackedColorArray([col, col, col, col]))
			prev = p
		# Saved segments as bars under the profile.
		for k in segs.size():
			var sg: Dictionary = segs[k]
			var x0 := _s_to_x(float(sg["start"]))
			var x1 := _s_to_x(float(sg["end"]))
			var c := UIWidgets.accent() if k == sel else Color(0.45, 0.78, 1.0)   # SegmentMap.SEG_COL
			draw_rect(Rect2(x0, h + 6.0, maxf(x1 - x0, 2.0), 8.0), c)
			draw_string(font, Vector2(x0 + 2, h + 30.0), str(sg["name"]), HORIZONTAL_ALIGNMENT_LEFT, maxf(x1 - x0 + 120.0, 60.0), 13, Color(1, 1, 1, 0.75))
		# Current selection.
		if s1 > s0:
			var a := _s_to_x(s0)
			var b := _s_to_x(s1)
			draw_rect(Rect2(a, 0, b - a, h), Color(1, 1, 1, 0.14))
			draw_line(Vector2(a, 0), Vector2(a, h), UIWidgets.accent(), 2.0)
			draw_line(Vector2(b, 0), Vector2(b, h), UIWidgets.accent(), 2.0)
		# km ticks.
		var step := 1000.0 if world.length < 30000.0 else 5000.0
		var km := 0.0
		while km <= world.length:
			var x := _s_to_x(km)
			draw_line(Vector2(x, h - 6.0), Vector2(x, h), Color(1, 1, 1, 0.4), 1.0)
			draw_string(font, Vector2(x + 2, h - 8.0), "%d" % int(km / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.5))
			km += step
		# The point under the mouse (here or on the map).
		if hover_s >= 0.0:
			var xh := _s_to_x(hover_s)
			draw_dashed_line(Vector2(xh, 0), Vector2(xh, h), Color(1, 1, 1, 0.85), 1.5, 5.0)
			var txt := "%.2f km   %d m" % [hover_s / 1000.0, int(round(world.elevation_at(hover_s)))]
			var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
			var tx := xh + 6.0 if xh + 6.0 + tw < w else xh - 6.0 - tw
			draw_string(font, Vector2(tx, 15.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.95))


## Route map for picking segments: click the road where a segment starts, then where it finishes.
## Saved segments are drawn in colour with a tag (name and record time); clicking a tag selects that
## segment. Scroll to zoom about the mouse, drag to move the map, right-click to cancel a pick.
## Where the road is ridden more than once (out-and-back, crossings) the start takes the first pass
## (click the start again for the next one) and the finish the first pass after the start.
class SegmentMap extends Control:
	signal start_picked(s: float)
	signal range_picked(s0: float, s1: float)
	signal pick_cancelled(s0: float, s1: float)   # the selection from before the pick
	signal segment_clicked(k: int)
	signal hovered(s: float)                      # route distance under the mouse, -1 = off the road

	const PICK_PX := 22.0                 # how close to the road (pixels) a click must land
	const SAME_PX := 4.0                  # passes this much further than the closest count as the same spot
	const MIN_LEN := 50.0                 # shortest segment, metres
	const MAX_PX_PER_M := 2.5             # deepest zoom
	const MAX_PTS := 8000                 # route points kept for drawing and picking
	const SEG_COL := Color(0.45, 0.78, 1.0)

	var world: WorldData
	var segs: Array = []
	var records: Array = []               # per segment: its record as text ("6:42.3", "no time yet")
	var sel := -1
	var s0 := 0.0                         # the selection shown (when s1 > s0), or the start being picked
	var s1 := 0.0
	var picking := false                  # the start is chosen; the next click on the road is the finish
	var hover_s := -1.0
	var _pts := PackedVector2Array()      # route x/z
	var _ss := PackedFloat32Array()       # route distance of each point
	var _bounds := Rect2()
	var _zoom := 1.0
	var _center := Vector2.ZERO           # world x/z in the middle of the map
	var _scr := PackedVector2Array()      # _pts on screen for the view in _scr_view
	var _scr_view: Array = []
	var _sat: Texture2D
	var _sat_rect := Rect2()
	var _sat_credit := ""
	var _mouse := Vector2(-1, -1)
	var _hover_dirty := false
	var _pressing := false
	var _panned := false
	var _press := Vector2.ZERO
	var _last := Vector2.ZERO
	var _tags: Array = []                 # [Rect2, segment index] from the last draw
	var _start_passes: Array = []         # route distances where the road passes the start click
	var _start_k := 0
	var _before := Vector2.ZERO           # selection before the pick began (restored on cancel)
	var _tag_box: StyleBoxFlat

	func _init() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_STOP
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_tag_box = StyleBoxFlat.new()
		_tag_box.bg_color = Color(0.035, 0.042, 0.065, 0.92)
		_tag_box.set_corner_radius_all(0)
		_tag_box.border_width_left = 4
		_tag_box.border_width_top = 1
		_tag_box.border_width_right = 1
		_tag_box.border_width_bottom = 1
		mouse_exited.connect(func():
			_mouse = Vector2(-1, -1)
			_set_hover(-1.0))

	static func dist_txt(m: float) -> String:
		return "%d m" % int(round(m)) if m < 1000.0 else "%.2f km" % (m / 1000.0)

	func set_world(w: WorldData) -> void:
		world = w
		_pts.clear()
		_ss.clear()
		_sat = null
		picking = false
		hover_s = -1.0
		_scr_view = []
		if w == null or w.route_n < 2:
			queue_redraw()
			return
		var step := maxi(1, ceili(float(w.route_n) / MAX_PTS))
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		var i := 0
		while true:
			var p := Vector2(w.route[i * WorldData.ROUTE_STRIDE], w.route[i * WorldData.ROUTE_STRIDE + 2])
			_pts.append(p)
			_ss.append(minf(i * w.spacing, w.length))
			mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.y))
			mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.y))
			if i == w.route_n - 1:
				break
			i = mini(i + step, w.route_n - 1)
		_bounds = Rect2(mn, mx - mn)
		_load_satellite(w)
		fit_all()

	func _load_satellite(w: WorldData) -> void:
		var jp := w.dir.path_join("satellite.json")
		if not FileAccess.file_exists(jp):
			return
		var m = JSON.parse_string(FileAccess.get_file_as_string(jp))
		if typeof(m) != TYPE_DICTIONARY:
			return
		var img := Image.new()
		if img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(w.dir.path_join(str(m.get("file", "satellite.jpg"))))) != OK:
			return
		img.generate_mipmaps()
		_sat = ImageTexture.create_from_image(img)
		var x0: float = m["x0"]
		var z0: float = m["z0"]
		var x1: float = m["x1"]
		var z1: float = m["z1"]
		_sat_rect = Rect2(Vector2(x0, z0), Vector2(x1 - x0, z1 - z0))
		_sat_credit = str(m.get("attribution", ""))

	# ---- view
	func _fit_scale() -> float:
		var pad := 36.0
		return maxf(minf((size.x - pad * 2.0) / maxf(_bounds.size.x, 1.0), (size.y - pad * 2.0) / maxf(_bounds.size.y, 1.0)), 1e-4)

	func _scale() -> float:
		return _fit_scale() * _zoom

	func _max_zoom() -> float:
		return maxf(1.0, MAX_PX_PER_M / _fit_scale())

	func _map(p: Vector2) -> Vector2:
		return size * 0.5 + (p - _center) * _scale()

	func _unmap(q: Vector2) -> Vector2:
		return _center + (q - size * 0.5) / _scale()

	func _clamp_center() -> void:
		if _zoom <= 1.0001:
			_center = _bounds.get_center()
		else:
			_center = _center.clamp(_bounds.position, _bounds.end)

	func fit_all() -> void:
		_zoom = 1.0
		_center = _bounds.get_center()
		_hover_dirty = true
		queue_redraw()

	func _zoom_at(q: Vector2, f: float) -> void:
		var wp := _unmap(q)
		_zoom = clampf(_zoom * f, 1.0, _max_zoom())
		_center = wp - (q - size * 0.5) / _scale()
		_clamp_center()
		_hover_dirty = true
		queue_redraw()

	## World x/z box round route distances a..b.
	func _box(a: float, b: float) -> Rect2:
		var i0 := clampi(_ss.bsearch(a) - 1, 0, _pts.size() - 1)
		var i1 := clampi(_ss.bsearch(b), 0, _pts.size() - 1)
		var r := Rect2(_pts[i0], Vector2.ZERO)
		for i in range(i0, i1 + 1):
			r = r.expand(_pts[i])
		return r

	## Zoom in on route distances a..b.
	func frame(a: float, b: float) -> void:
		if _pts.size() < 2:
			return
		var r := _box(a, b)
		var want := minf((size.x - 140.0) / maxf(r.size.x, 1.0), (size.y - 140.0) / maxf(r.size.y, 1.0))
		_zoom = clampf(want / _fit_scale(), 1.0, _max_zoom())
		_center = r.get_center()
		_clamp_center()
		_hover_dirty = true
		queue_redraw()

	## Move the map just enough to show route distances a..b (zooming out if they don't fit).
	func reveal(a: float, b: float) -> void:
		if _pts.size() < 2 or size.x < 2.0:
			return
		var r := _box(a, b)
		var view := Rect2(_unmap(Vector2(40, 40)), (size - Vector2(80, 80)) / _scale())
		if view.encloses(r):
			return
		var need := minf((size.x - 140.0) / maxf(r.size.x, 1.0), (size.y - 140.0) / maxf(r.size.y, 1.0)) / _fit_scale()
		_zoom = clampf(minf(_zoom, need), 1.0, _max_zoom())
		_center = r.get_center()
		_clamp_center()
		_hover_dirty = true
		queue_redraw()

	func _screen() -> PackedVector2Array:
		var view := [size, _zoom, _center]
		if view != _scr_view:
			_scr_view = view
			var sc := _scale()
			var half := size * 0.5
			_scr.resize(_pts.size())
			for i in _pts.size():
				_scr[i] = half + (_pts[i] - _center) * sc
		return _scr

	func _screen_at(s: float) -> Vector2:
		var scr := _screen()
		var i := clampi(_ss.bsearch(s) - 1, 0, _ss.size() - 2)
		var t := clampf((s - _ss[i]) / maxf(_ss[i + 1] - _ss[i], 1e-3), 0.0, 1.0)
		return scr[i].lerp(scr[i + 1], t)

	# ---- picking
	## Where the road passes within PICK_PX of screen point q: one [route distance, squared pixel
	## distance] per pass (the closest point of each run of nearby road), in route order.
	func _passes(q: Vector2) -> Array:
		var scr := _screen()
		var out: Array = []
		var lim := PICK_PX * PICK_PX
		var best_d := INF
		var best_s := -1.0
		for i in scr.size() - 1:
			var a := scr[i]
			var b := scr[i + 1]
			var near := false
			if not (minf(a.x, b.x) > q.x + PICK_PX or maxf(a.x, b.x) < q.x - PICK_PX
					or minf(a.y, b.y) > q.y + PICK_PX or maxf(a.y, b.y) < q.y - PICK_PX):
				var ab := b - a
				var t := clampf((q - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
				var d := (a + ab * t).distance_squared_to(q)
				if d <= lim:
					near = true
					if d < best_d:
						best_d = d
						best_s = lerpf(_ss[i], _ss[i + 1], t)
			if not near and best_s >= 0.0:
				out.append([best_s, best_d])
				best_d = INF
				best_s = -1.0
		if best_s >= 0.0:
			out.append([best_s, best_d])
		return out

	## The passes (route distances, in route order) about as close to the click as the closest one:
	## the same bit of road ridden more than once.
	func _same_spot(ps: Array) -> Array:
		var dmin := INF
		for p in ps:
			dmin = minf(dmin, sqrt(float(p[1])))
		var out: Array = []
		for p in ps:
			if sqrt(float(p[1])) <= dmin + SAME_PX:
				out.append(float(p[0]))
		return out

	## The pass a click means: the first one (in route order) of those at the closest spot, only
	## counting passes after route distance `after`. -1 = none.
	func _choose(ps: Array, after := -INF) -> float:
		var cand: Array = ps.filter(func(p): return float(p[0]) > after)
		if cand.is_empty():
			return -1.0
		return float(_same_spot(cand)[0])

	func _hover_pick(q: Vector2) -> float:
		var ps := _passes(q)
		if ps.is_empty():
			return -1.0
		if picking:
			var e := _choose(ps, s0 + 1.0)
			return e if e >= 0.0 else _choose(ps)
		return _choose(ps)

	func _click(q: Vector2) -> void:
		for t in range(_tags.size() - 1, -1, -1):          # the tag drawn on top first
			if (_tags[t][0] as Rect2).has_point(q):
				picking = false
				segment_clicked.emit(int(_tags[t][1]))
				return
		var ps := _passes(q)
		if ps.is_empty():
			return
		if picking and _start_passes.size() > 1 and q.distance_to(_screen_at(s0)) <= PICK_PX:
			# The start clicked again where the road is ridden more than once: its next pass.
			_start_k = (_start_k + 1) % _start_passes.size()
			s0 = float(_start_passes[_start_k])
			s1 = s0
			start_picked.emit(s0)
		elif not picking:
			_before = Vector2(s0, s1)
			_start_passes = _same_spot(ps)
			_start_k = 0
			s0 = float(_start_passes[0])
			s1 = s0
			picking = true
			start_picked.emit(s0)
		else:
			var e := _choose(ps, s0 + 1.0)
			if e < 0.0:
				e = _choose(ps)        # only passes before the start: the segment runs from here to it
			var a := minf(s0, e)
			var b := maxf(s0, e)
			if b - a < MIN_LEN:
				return
			picking = false
			s0 = a
			s1 = b
			range_picked.emit(a, b)
		_hover_dirty = true
		queue_redraw()

	func cancel_pick() -> void:
		if picking:
			picking = false
			s0 = _before.x
			s1 = _before.y
			queue_redraw()
			pick_cancelled.emit(s0, s1)

	func _gui_input(e: InputEvent) -> void:
		if _pts.size() < 2:
			return
		if e is InputEventMouseButton:
			var mb := e as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					_zoom_at(mb.position, 1.25 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 0.8)
				accept_event()
			elif mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_pressing = true
					_panned = false
					_press = mb.position
					_last = mb.position
				elif _pressing:
					_pressing = false
					if _panned:
						_panned = false
					else:
						_click(mb.position)
					_hover_dirty = true
				accept_event()
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				if mb.pressed:
					cancel_pick()
				accept_event()
		elif e is InputEventMouseMotion:
			var mm := e as InputEventMouseMotion
			_mouse = mm.position
			if _pressing:
				if not _panned and mm.position.distance_to(_press) > 6.0:
					_panned = true
				if _panned:
					_center -= (mm.position - _last) / _scale()
					_last = mm.position
					_clamp_center()
					queue_redraw()
			_hover_dirty = true
		elif e is InputEventMagnifyGesture:
			_zoom_at((e as InputEventMagnifyGesture).position, (e as InputEventMagnifyGesture).factor)
			accept_event()

	func _process(_dt: float) -> void:
		if not _hover_dirty or not is_visible_in_tree():
			return
		_hover_dirty = false
		var s := -1.0
		var on_tag := false
		if _mouse.x >= 0.0 and not _panned and _pts.size() >= 2:
			for t in _tags:
				if (t[0] as Rect2).has_point(_mouse):
					on_tag = true
			if not on_tag:
				s = _hover_pick(_mouse)
		_set_hover(s)
		mouse_default_cursor_shape = Control.CURSOR_DRAG if _panned else (
			Control.CURSOR_POINTING_HAND if on_tag or s >= 0.0 else Control.CURSOR_ARROW)

	func _set_hover(s: float) -> void:
		if absf(s - hover_s) > 0.01:
			hover_s = s
			queue_redraw()
			hovered.emit(s)

	## Show route distance s (the point under the mouse on the profile, -1 = none); no signal back.
	func show_hover(s: float) -> void:
		if absf(s - hover_s) > 0.01:
			hover_s = s
			queue_redraw()

	# ---- drawing
	func _draw() -> void:
		var font := get_theme_default_font()
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.04, 0.65))
		_tags.clear()
		if world == null or _pts.size() < 2:
			draw_string(font, Vector2(0, size.y * 0.5), "No route selected", HORIZONTAL_ALIGNMENT_CENTER, size.x, 22, UIWidgets.MUTED)
			return
		if _sat:
			var a := _map(_sat_rect.position)
			var dst := Rect2(a, _map(_sat_rect.end) - a)
			var vis := dst.intersection(Rect2(Vector2.ZERO, size))
			if vis.has_area():
				var tsz := Vector2(_sat.get_width(), _sat.get_height())
				draw_texture_rect_region(_sat, vis, Rect2((vis.position - a) / dst.size * tsz, vis.size / dst.size * tsz), Color(0.78, 0.78, 0.78))
		var scr := _screen()
		draw_polyline(scr, Color(0, 0, 0, 0.6), 7.0, true)
		draw_polyline(scr, Color(0.95, 0.95, 0.95, 0.9), 3.0, true)
		if world.kind != "out_and_back":   # there both directions share the road
			_draw_arrows(scr)
		draw_circle(scr[0], 7.0, Color(0, 0, 0, 0.6))
		draw_circle(scr[0], 5.0, Color(0.3, 0.9, 0.4))
		for k in segs.size():
			if k != sel:
				_draw_stretch(float(segs[k]["start"]), float(segs[k]["end"]), SEG_COL, 6.0)
		if sel >= 0 and sel < segs.size():
			_draw_stretch(float(segs[sel]["start"]), float(segs[sel]["end"]), UIWidgets.accent(), 8.0)
		# The stretch being picked (start to the mouse) or edited.
		if picking:
			if hover_s >= 0.0 and absf(hover_s - s0) > 1.0:
				_draw_stretch(minf(s0, hover_s), maxf(s0, hover_s), Color(UIWidgets.accent(), 0.7), 8.0)
			_flag(_screen_at(s0), Color(0.3, 0.9, 0.4), "S", font)
		elif s1 - s0 >= 1.0:
			if not _is_saved(s0, s1):
				_draw_stretch(s0, s1, UIWidgets.accent(), 8.0)
			_flag(_screen_at(s0), Color(0.3, 0.9, 0.4), "S", font)
			_flag(_screen_at(s1), Color(0.95, 0.3, 0.3), "F", font)
		for k in segs.size():
			if k != sel:
				_draw_tag(k, font)
		if sel >= 0 and sel < segs.size():
			_draw_tag(sel, font)
		if hover_s >= 0.0:
			_draw_hover(font)
		_draw_overlay(font)

	func _is_saved(a: float, b: float) -> bool:
		return sel >= 0 and sel < segs.size() and absf(float(segs[sel]["start"]) - a) < 1.0 and absf(float(segs[sel]["end"]) - b) < 1.0

	func _draw_stretch(a: float, b: float, col: Color, w: float) -> void:
		var scr := _screen()
		var pts := PackedVector2Array([_screen_at(a)])
		var i := _ss.bsearch(a, false)
		while i < _ss.size() and _ss[i] < b:
			pts.append(scr[i])
			i += 1
		pts.append(_screen_at(b))
		draw_polyline(pts, Color(0, 0, 0, 0.65), w + 4.0, true)
		draw_polyline(pts, col, w, true)

	## Small chevrons along the road in the riding direction.
	func _draw_arrows(scr: PackedVector2Array) -> void:
		var acc := 0.0
		var view := Rect2(Vector2.ZERO, size)
		for i in range(1, scr.size()):
			var d := scr[i].distance_to(scr[i - 1])
			acc += d
			if acc < 120.0 or d < 0.01:
				continue
			acc = 0.0
			var p := scr[i]
			if not view.has_point(p):
				continue
			var f := (scr[i] - scr[i - 1]) / d
			var sd := Vector2(-f.y, f.x)
			draw_polyline(PackedVector2Array([p - f * 6.0 + sd * 6.0, p + f * 2.0, p - f * 6.0 - sd * 6.0]), Color(0.08, 0.09, 0.1, 0.95), 2.5, true)

	func _flag(p: Vector2, col: Color, letter: String, font: Font) -> void:
		draw_circle(p, 12.0, Color(0, 0, 0, 0.7))
		draw_circle(p, 10.0, col)
		draw_string(font, p + Vector2(-10.0, font.get_ascent(14) * 0.5 - 1.0), letter, HORIZONTAL_ALIGNMENT_CENTER, 20, 14, Color(0.05, 0.05, 0.05))

	## A segment's tag (name and record) beside the middle of its stretch, with a leader line.
	func _draw_tag(k: int, font: Font) -> void:
		var sg: Dictionary = segs[k]
		var a := float(sg["start"])
		var b := float(sg["end"])
		var m := (a + b) * 0.5
		var p := _screen_at(m)
		if not Rect2(Vector2.ZERO, size).has_point(p):
			return
		var d := _screen_at(minf(m + 15.0, b)) - _screen_at(maxf(m - 15.0, a))
		var n := Vector2(-d.y, d.x).normalized() if d.length() > 0.5 else Vector2(0, -1)
		if n.y > 0.0:
			n = -n
		var nm := str(sg["name"])
		var rec := str(records[k]) if k < records.size() else ""
		var fs := 15
		var nw := font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var rw := font.get_string_size(rec, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var sz := Vector2(nw + rw + 32.0, 28.0)
		var r := Rect2(p + n * 34.0 - sz * 0.5, sz)
		r.position = r.position.clamp(Vector2(4, 4), size - sz - Vector2(4, 4))
		var col := UIWidgets.accent() if k == sel else SEG_COL
		draw_line(p, r.get_center(), Color(col, 0.9), 2.0, true)
		_tag_box.border_color = col
		draw_style_box(_tag_box, r)
		var base := r.position.y + 14.0 + font.get_ascent(fs) * 0.5 - 1.0
		draw_string(font, Vector2(r.position.x + 10.0, base), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UIWidgets.TEXT)
		draw_string(font, Vector2(r.position.x + 22.0 + nw, base), rec, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		_tags.append([r, k])

	func _draw_hover(font: Font) -> void:
		var p := _screen_at(hover_s)
		draw_circle(p, 8.0, Color(0, 0, 0, 0.7))
		draw_circle(p, 6.0, UIWidgets.accent() if picking else Color.WHITE)
		var txt := "%.2f km   %d m" % [hover_s / 1000.0, int(round(world.elevation_at(hover_s)))]
		if picking and absf(hover_s - s0) > 1.0:
			var dl := absf(hover_s - s0)
			var gain := world.elevation_at(maxf(s0, hover_s)) - world.elevation_at(minf(s0, hover_s))
			txt = "%s   %+.1f%%" % [dist_txt(dl), gain / dl * 100.0]
		_banner(font, p + Vector2(16, -42), [txt], 15, false, true)

	func _draw_overlay(font: Font) -> void:
		var lines: Array = ["Click the road where a segment starts.", "Click a tag to select a saved segment."]
		if picking:
			lines = ["Start at %.2f km. Now click where it finishes." % (s0 / 1000.0)]
			if _start_passes.size() > 1:
				lines.append("The road is ridden %d times here: click the start again for pass %d." % [_start_passes.size(), (_start_k + 1) % _start_passes.size() + 1])
			lines.append("Right-click to cancel.")
		_banner(font, Vector2(10, 10), lines, 16)
		_banner(font, Vector2(size.x - 10, size.y - 38), ["Scroll to zoom, drag to move"], 14, true)
		if _sat and _sat_credit != "":
			draw_string(font, Vector2(10, size.y - 12), _sat_credit, HORIZONTAL_ALIGNMENT_LEFT, size.x * 0.5, 11, Color(1, 1, 1, 0.65))
		var nx := Vector2(size.x - 26, 30)
		draw_colored_polygon(PackedVector2Array([nx + Vector2(0, -14), nx + Vector2(7, 4), nx + Vector2(-7, 4)]), Color(1, 1, 1, 0.85))
		draw_string(font, nx + Vector2(-10, 24), "N", HORIZONTAL_ALIGNMENT_CENTER, 20, 14, Color(1, 1, 1, 0.85))

	## Lines of text on a dark box at pos (its top-right corner when `right`), kept on the map.
	func _banner(font: Font, pos: Vector2, lines: Array, fs: int, right := false, keep_in := false) -> void:
		var w := 0.0
		for l in lines:
			w = maxf(w, font.get_string_size(str(l), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
		var lh := fs + 8.0
		var r := Rect2(pos, Vector2(w + 20.0, lines.size() * lh + 8.0))
		if right:
			r.position.x -= r.size.x
		if keep_in:
			r.position = r.position.clamp(Vector2(4, 4), size - r.size - Vector2(4, 4))
		draw_rect(r, Color(0.02, 0.03, 0.05, 0.8))
		for i in lines.size():
			draw_string(font, r.position + Vector2(10, 4 + i * lh + (lh + font.get_ascent(fs)) * 0.5 - 2.0), str(lines[i]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UIWidgets.TEXT if i == 0 else UIWidgets.MUTED)


func _build_segments() -> void:
	var pg := _page_root("segments")
	_header(pg, "SEGMENTS")
	# Left: the route map. Click the start, then the finish.
	var mc := _card(pg, 0.0, 0.0, 80, 150, 900, 830)
	var mh := HBoxContainer.new()
	mh.add_theme_constant_override("separation", 10)
	mc.add_child(mh)
	_seg_route = UIWidgets.ink_label("", 26, UIWidgets.INK)
	_seg_route.add_theme_font_override("font", HudKit.num())
	_seg_route.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seg_route.clip_text = true
	mh.add_child(_seg_route)
	var zsel := Button.new()
	zsel.text = "Zoom to segment"
	zsel.pressed.connect(func():
		if _seg_range_ok():
			_seg_map.frame(_seg_a, _seg_b))
	mh.add_child(zsel)
	var zall := Button.new()
	zall.text = "Whole route"
	zall.pressed.connect(func(): _seg_map.fit_all())
	mh.add_child(zall)
	_seg_map = SegmentMap.new()
	_seg_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_seg_map.start_picked.connect(_seg_map_start)
	_seg_map.range_picked.connect(_seg_map_range)
	_seg_map.pick_cancelled.connect(func(a, b): _set_seg_range(a, b))
	_seg_map.segment_clicked.connect(_seg_selected)
	_seg_map.hovered.connect(func(s): _seg_profile.show_hover(s))
	mc.add_child(_seg_map)

	# Right, top: the elevation profile (drag across it to pick or fine-tune).
	var pc := _card(pg, 1.0, 0.0, -920, 150, 840, 220)
	pc.add_child(_small("ELEVATION   ·   drag across it to pick or fine-tune"))
	_seg_profile = RangeProfile.new()
	_seg_profile.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_seg_profile.range_changed.connect(func(a, b):
		_seg_map.picking = false
		_set_seg_range(a, b))
	_seg_profile.hovered.connect(func(s): _seg_map.show_hover(s))
	pc.add_child(_seg_profile)

	# Right, middle: name and range of the segment being made or edited.
	var ec := _card(pg, 1.0, 0.0, -920, 385, 840, 220)
	_seg_mode = _small("NEW SEGMENT")
	ec.add_child(_seg_mode)
	_seg_name = LineEdit.new()
	_seg_name.placeholder_text = "Name, e.g. Winnats Pass"
	_seg_name.text_submitted.connect(_seg_name_entered)
	_text_boxes.append(_seg_name)
	ec.add_child(_row("Name", _seg_name))
	_seg_name.custom_minimum_size = Vector2(560, 0)
	var se := HBoxContainer.new()
	se.add_theme_constant_override("separation", 12)
	ec.add_child(se)
	_seg_start = SpinBox.new()
	_seg_start.step = 0.01
	_seg_start.custom_minimum_size = Vector2(170, 0)
	_seg_start.value_changed.connect(func(_v): _seg_spin_changed())
	var sl := UIWidgets.ink_label("Start (km)", 18)
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	se.add_child(sl)
	se.add_child(_seg_start)
	_seg_end = SpinBox.new()
	_seg_end.step = 0.01
	_seg_end.custom_minimum_size = Vector2(170, 0)
	_seg_end.value_changed.connect(func(_v): _seg_spin_changed())
	var el := UIWidgets.ink_label("End (km)", 18)
	el.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	el.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	se.add_child(el)
	se.add_child(_seg_end)
	_seg_info = UIWidgets.ink_label("", 17, UIWidgets.INK_MUTED)
	_seg_info.clip_text = true
	ec.add_child(_seg_info)
	var bb := HBoxContainer.new()
	bb.add_theme_constant_override("separation", 10)
	ec.add_child(bb)
	var save := Button.new()
	save.text = "Save new segment"
	save.pressed.connect(_seg_save_new)
	bb.add_child(save)
	_seg_upd = Button.new()
	_seg_upd.text = "Save changes"
	_seg_upd.pressed.connect(_seg_update)
	bb.add_child(_seg_upd)
	var climbs := Button.new()
	climbs.text = "Add detected climbs"
	climbs.pressed.connect(_seg_add_climbs)
	bb.add_child(climbs)

	# Right, bottom: every segment with its record; the selected one opens to its five best rides.
	var rc := _card(pg, 1.0, 0.0, -920, 620, 840, 360)
	rc.add_child(_small("RECORDS   ·   select a segment to see its five best rides"))
	_seg_tree = Tree.new()
	_seg_tree.columns = 7
	_seg_tree.column_titles_visible = true
	_seg_tree.hide_root = true
	_seg_tree.select_mode = Tree.SELECT_ROW
	_seg_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var titles := ["SEGMENT", "DISTANCE", "AVG", "RECORD", "POWER", "DATE", "RIDES"]
	var widths := [0, 104, 76, 100, 78, 84, 62]
	for c in titles.size():
		_seg_tree.set_column_title(c, titles[c])
		_seg_tree.set_column_title_alignment(c, HORIZONTAL_ALIGNMENT_LEFT if c == 0 else HORIZONTAL_ALIGNMENT_RIGHT)
		_seg_tree.set_column_expand(c, c == 0)
		_seg_tree.set_column_clip_content(c, true)
		if c > 0:
			_seg_tree.set_column_custom_minimum_width(c, widths[c])
	_style_tree(_seg_tree)
	_seg_tree.item_selected.connect(_seg_tree_selected)
	rc.add_child(_seg_tree)
	_focus_first["segments"] = _seg_tree
	var rb := HBoxContainer.new()
	rb.add_theme_constant_override("separation", 10)
	rc.add_child(rb)
	var reset := Button.new()
	reset.text = "Reset record"
	reset.pressed.connect(_seg_reset_pr)
	rb.add_child(reset)
	var del := Button.new()
	del.text = "Delete segment"
	del.pressed.connect(_seg_delete)
	rb.add_child(del)
	var ride := _big_button("RIDE", true)
	ride.custom_minimum_size = Vector2(0, 48)
	ride.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ride.pressed.connect(func(): _show_page("ride"))
	rb.add_child(ride)

## The record table's look (matches the menu's lists).
func _style_tree(t: Tree) -> void:
	t.add_theme_stylebox_override("panel", UIWidgets.slant_box(UIWidgets.GLASS_INSET, 6, 6, 6, 6, 0.0))
	var focus: HudKit.SlantBox = UIWidgets.button_boxes()["focus"].copy()
	focus.max_lean = 0.0
	focus.grow = 0.0
	t.add_theme_stylebox_override("focus", focus)
	var sel := UIWidgets.slant_box(Color(1, 1, 1, 0.92), 0, 0, 0, 0)
	sel.line = Color(0, 0, 0, 0)
	sel.accent_mask = 1
	t.add_theme_stylebox_override("selected", sel)
	t.add_theme_stylebox_override("selected_focus", sel)
	var hov := UIWidgets.slant_box(Color(1, 1, 1, 0.07), 0, 0, 0, 0)
	hov.line = Color(0, 0, 0, 0)
	t.add_theme_stylebox_override("hovered", hov)
	t.add_theme_stylebox_override("cursor", StyleBoxEmpty.new())
	t.add_theme_stylebox_override("cursor_unfocused", StyleBoxEmpty.new())
	var title := StyleBoxFlat.new()
	title.bg_color = Color(0, 0, 0, 0)
	title.border_width_bottom = 1
	title.border_color = UIWidgets.CREAM_BORDER
	title.content_margin_left = 6
	title.content_margin_right = 6
	title.content_margin_top = 4
	title.content_margin_bottom = 6
	for k in ["title_button_normal", "title_button_hover", "title_button_pressed"]:
		t.add_theme_stylebox_override(k, title)
	t.add_theme_font_size_override("font_size", 18)
	t.add_theme_font_size_override("title_button_font_size", 13)
	t.add_theme_color_override("font_color", UIWidgets.INK)
	t.add_theme_color_override("font_selected_color", Color.WHITE)
	t.add_theme_color_override("title_button_color", HudKit.LABEL)
	t.add_theme_constant_override("v_separation", 8)
	t.add_theme_constant_override("h_separation", 6)
	t.add_theme_constant_override("item_margin", 22)
	t.add_theme_constant_override("draw_relationship_lines", 0)
	t.add_theme_constant_override("draw_guides", 0)

func _load_segments() -> void:
	_seg_profile.world = world_data
	if _seg_map.world != world_data:
		_seg_map.set_world(world_data)
	_segs = SegLib.load_for(world_data.dir) if world_data else []
	_seg_route.text = ("%s   (%.1f km)" % [world_data.name, world_data.length / 1000.0]) if world_data else "No route selected"
	var max_km := world_data.length / 1000.0 if world_data else 0.0
	_seg_start.max_value = max_km
	_seg_end.max_value = max_km
	_seg_sel = -1
	_seg_name.text = ""
	_seg_map.picking = false
	_refresh_seg_list()
	_set_seg_range(0.0, 0.0)

func _refresh_seg_list() -> void:
	_seg_lock = true
	_seg_tree.clear()
	var root := _seg_tree.create_item()
	var records: Array = []
	var picked: TreeItem = null
	for k in _segs.size():
		var sg: Dictionary = _segs[k]
		var a := float(sg["start"])
		var b := float(sg["end"])
		var rides := SegLib.best_rides(sg)
		var it := _seg_tree.create_item(root)
		it.set_metadata(0, k)
		it.set_text(0, str(sg["name"]))
		it.set_text(1, SegmentMap.dist_txt(b - a))
		if world_data:
			it.set_text(2, "%.1f%%" % ((world_data.elevation_at(b) - world_data.elevation_at(a)) / maxf(b - a, 1.0) * 100.0))
		if rides.is_empty():
			it.set_text(3, "–")
			it.set_custom_color(3, UIWidgets.INK_MUTED)
			records.append("no time yet")
		else:
			var best: Dictionary = rides[0]
			it.set_text(3, SegLib.fmt_time(float(best["time"])))
			it.set_custom_color(3, UIWidgets.accent())
			it.set_text(4, "%d W" % int(best.get("power", 0)))
			it.set_text(5, SegLib.ride_label(best))
			records.append(SegLib.fmt_time(float(best["time"])))
		it.set_text(6, str(maxi(int(sg.get("attempts", 0)), rides.size())))
		for c in range(1, 7):
			it.set_text_alignment(c, HORIZONTAL_ALIGNMENT_RIGHT)
		# The five best rides under it.
		for j in mini(rides.size(), 5):
			var r: Dictionary = rides[j]
			var ch := _seg_tree.create_item(it)
			ch.set_metadata(0, k)
			var gap := float(r["time"]) - float(rides[0]["time"])
			ch.set_text(0, "%s    %s" % [SegLib.ordinal(j + 1), "record" if j == 0 else "+%.1f s" % gap])
			ch.set_text(3, SegLib.fmt_time(float(r["time"])))
			ch.set_text(4, "%d W" % int(r.get("power", 0)))
			ch.set_text(5, SegLib.ride_label(r))
			for c in 7:
				ch.set_custom_color(c, UIWidgets.INK_MUTED)
				if c > 0:
					ch.set_text_alignment(c, HORIZONTAL_ALIGNMENT_RIGHT)
		it.collapsed = k != _seg_sel
		if k == _seg_sel:
			picked = it
	if picked:
		picked.select(0)
		# Show its best rides under it too: scroll to the last of them, then back up to the segment
		# if the group doesn't fit.
		var kids := picked.get_children()
		if not kids.is_empty():
			_seg_tree.scroll_to_item(kids[kids.size() - 1])
		_seg_tree.scroll_to_item(picked)
	else:
		_seg_tree.deselect_all()
	_seg_lock = false
	_seg_profile.segs = _segs
	_seg_profile.sel = _seg_sel
	_seg_profile.queue_redraw()
	_seg_map.segs = _segs
	_seg_map.records = records
	_seg_map.sel = _seg_sel
	_seg_map.queue_redraw()
	_seg_mode.text = ("SELECTED   ·   %s" % str(_segs[_seg_sel]["name"])) if _seg_sel >= 0 and _seg_sel < _segs.size() else "NEW SEGMENT"
	_seg_upd.disabled = _seg_sel < 0

func _seg_tree_selected() -> void:
	if _seg_lock:
		return
	var it := _seg_tree.get_selected()
	if it == null:
		return
	var k := int(it.get_metadata(0))
	if k != _seg_sel:
		_seg_selected.call_deferred(k)   # rebuilding the tree inside its own signal isn't safe

func _seg_selected(k: int) -> void:
	if k < 0 or k >= _segs.size():
		return
	_seg_sel = k
	var sg: Dictionary = _segs[k]
	_seg_name.text = str(sg["name"])
	_seg_map.picking = false
	_refresh_seg_list()
	_set_seg_range(float(sg["start"]), float(sg["end"]))
	_seg_map.reveal(_seg_a, _seg_b)

## Start clicked on the map: wait for the finish.
func _seg_map_start(s: float) -> void:
	_seg_info.text = "Start at %.2f km. Now click the road where it finishes." % (s / 1000.0)

## Start and finish clicked on the map: a new segment, ready to name.
func _seg_map_range(a: float, b: float) -> void:
	if _seg_sel >= 0:
		_seg_sel = -1
		_seg_name.text = ""
		_refresh_seg_list()
	_set_seg_range(a, b)
	_seg_name.grab_focus()

func _seg_spin_changed() -> void:
	_seg_map.picking = false
	_set_seg_range(_seg_start.value * 1000.0, _seg_end.value * 1000.0, false)

## The stretch being made or edited, in metres (the km boxes round to 10 m, so it's kept here).
func _set_seg_range(a: float, b: float, boxes := true) -> void:
	_seg_a = a
	_seg_b = b
	if boxes:
		_seg_start.set_value_no_signal(a / 1000.0)
		_seg_end.set_value_no_signal(b / 1000.0)
	_seg_profile.s0 = a
	_seg_profile.s1 = b
	_seg_profile.queue_redraw()
	if not _seg_map.picking:
		_seg_map.s0 = a
		_seg_map.s1 = b
	_seg_map.queue_redraw()
	_update_seg_info()

func _update_seg_info() -> void:
	if world_data == null:
		_seg_info.text = ""
		return
	var a := _seg_a
	var b := _seg_b
	if b - a < 50.0:
		_seg_info.text = "Click the road on the map where it starts, then where it finishes."
		return
	var gain := world_data.elevation_at(b) - world_data.elevation_at(a)
	var t := "%s, %+d m, average %.1f%%" % [SegmentMap.dist_txt(b - a), int(round(gain)), gain / (b - a) * 100.0]
	if _seg_sel >= 0 and _seg_sel < _segs.size():
		var sg: Dictionary = _segs[_seg_sel]
		var n := SegLib.best_rides(sg).size()
		if n > 0 and (absf(float(sg["start"]) - a) > 1.0 or absf(float(sg["end"]) - b) > 1.0):
			t += ".  Saving moves it and clears its %d timed ride%s." % [n, "" if n == 1 else "s"]
	elif _seg_name.text.strip_edges() == "":
		t += ".  Name it if you like, then Save new segment."
	_seg_info.text = t

func _seg_range_ok() -> bool:
	return world_data != null and _seg_b - _seg_a >= 50.0

func _seg_name_entered(_t: String) -> void:
	if _seg_sel >= 0:
		_seg_update()
	else:
		_seg_save_new()

func _seg_save_new() -> void:
	if not _seg_range_ok():
		return
	var nm := _seg_name.text.strip_edges()
	if nm == "":
		nm = "Segment %d" % (_segs.size() + 1)
	var sg := SegLib.make(nm, _seg_a, _seg_b)
	_segs.append(sg)
	_segs.sort_custom(func(a, b): return float(a["start"]) < float(b["start"]))
	SegLib.save_for(world_data.dir, _segs)
	_seg_selected(_segs.find(sg))

func _seg_update() -> void:
	if _seg_sel < 0 or not _seg_range_ok():
		return
	var sg: Dictionary = _segs[_seg_sel]
	var moved := absf(float(sg["start"]) - _seg_a) > 1.0 or absf(float(sg["end"]) - _seg_b) > 1.0
	if _seg_name.text.strip_edges() != "":
		sg["name"] = _seg_name.text.strip_edges()
	if moved:
		sg["start"] = snappedf(_seg_a, 0.1)
		sg["end"] = snappedf(_seg_b, 0.1)
		sg["pr"] = null   # a different stretch of road: the old PR and past rides no longer apply
		sg["attempts"] = 0
		sg.erase("history")
	_segs.sort_custom(func(a, b): return float(a["start"]) < float(b["start"]))
	SegLib.save_for(world_data.dir, _segs)
	_seg_selected(_segs.find(sg))

func _seg_add_climbs() -> void:
	if world_data == null:
		return
	for c in SegLib.from_climbs(world_data):
		var dup := false
		for sg in _segs:
			if absf(float(sg["start"]) - float(c["start"])) < 30.0 and absf(float(sg["end"]) - float(c["end"])) < 30.0:
				dup = true
		if not dup:
			_segs.append(c)
	var keep: Dictionary = _segs[_seg_sel] if _seg_sel >= 0 else {}
	_segs.sort_custom(func(a, b): return float(a["start"]) < float(b["start"]))
	_seg_sel = _segs.find(keep) if not keep.is_empty() else -1
	SegLib.save_for(world_data.dir, _segs)
	_refresh_seg_list()

func _seg_reset_pr() -> void:
	if _seg_sel < 0:
		return
	_segs[_seg_sel]["pr"] = null
	_segs[_seg_sel]["attempts"] = 0
	(_segs[_seg_sel] as Dictionary).erase("history")   # the past rides that the race ghosts replay
	SegLib.save_for(world_data.dir, _segs)
	_refresh_seg_list()

func _seg_delete() -> void:
	if _seg_sel < 0:
		return
	_segs.remove_at(_seg_sel)
	_seg_sel = -1
	SegLib.save_for(world_data.dir, _segs)
	_refresh_seg_list()
	_update_seg_info()

# --------------------------------------------------------------------------- workouts page
func _build_workouts() -> void:
	var pg := _page_root("workouts")
	_header(pg, "WORKOUTS")
	var left := _card(pg, 0.0, 0.0, 80, 160, 640, 760)
	left.add_child(_small("CHOOSE"))
	workout_list = ItemList.new()
	workout_list.max_text_lines = 2
	workout_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	workout_list.item_selected.connect(_on_workout_selected)
	workout_list.item_activated.connect(func(_i): _use_workout())
	left.add_child(workout_list)
	_focus_first["workouts"] = workout_list
	var hint := UIWidgets.ink_label("All structured workouts take place inside Lee Valley VeloPark, London (250 m banked indoor velodrome). Put Zwift .zwo files in the workouts folder to add more.", 16, UIWidgets.INK_MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	left.add_child(hint)

	var right := _card(pg, 1.0, 0.0, -1190, 160, 1110, 760)
	right.add_child(_small("WORKOUT  ·  LEE VALLEY VELOPARK, LONDON"))
	_wk_name = UIWidgets.ink_label("", 40, UIWidgets.INK)
	_wk_name.add_theme_font_override("font", HudKit.num())
	right.add_child(_wk_name)
	_wk_desc = UIWidgets.ink_label("", 20, UIWidgets.INK_MUTED)
	_wk_desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_wk_desc)
	_wk_chart = UIWidgets.WorkoutChart.new()
	_wk_chart.custom_minimum_size = Vector2(0, 300)
	_wk_chart.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(_wk_chart)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(spacer)
	var use := _big_button("START WORKOUT IN LEE VALLEY VELODROME", true)
	use.pressed.connect(_use_workout)
	right.add_child(use)

func _load_workouts() -> void:
	workouts = Workouts.builtin()
	var wdir := Settings.data_root().path_join("workouts")
	if DirAccess.dir_exists_absolute(wdir):
		workouts.append_array(Workouts.load_zwo_folder(wdir))
	workout_list.clear()
	workout_list.add_item("Free ride    |    follow the gradient")
	for w in workouts:
		var total := 0.0
		for st in w["steps"]:
			total += float(st[0])
		workout_list.add_item("%s    |    %d min" % [w["name"], int(round(total / 60.0))])
	workout_list.select(0)
	_on_workout_selected(0)

func _on_workout_selected(i: int) -> void:
	if i == 0:
		_wk_name.text = "Free ride"
		_wk_desc.text = "No targets: ride the route, and the trainer simulates the gradient (scaled by trainer difficulty)."
		_wk_chart.session = null
	else:
		var w: Dictionary = workouts[i - 1]
		var sess := Workouts.Session.new(w)
		_wk_name.text = str(w["name"])
		_wk_desc.text = "%s\n%d min, targets based on your FTP of %d W." % [w.get("desc", ""), int(round(sess.total / 60.0)), Settings.ftp]
		_wk_chart.session = sess
		_wk_chart.ftp = float(Settings.ftp)
	_wk_chart.queue_redraw()

func _use_workout() -> void:
	var sel := workout_list.get_selected_items()
	selected_workout = (sel[0] - 1) if not sel.is_empty() else -1
	if selected_workout >= 0 and selected_workout < workouts.size():
		start_ride.emit(_velodrome_world_dir(), workouts[selected_workout], 0.0)
	else:
		_show_page("ride")

# --------------------------------------------------------------------------- devices page
func _build_devices() -> void:
	var pg := _page_root("devices")
	_header(pg, "DEVICES")
	var left := _card(pg, 0.0, 0.0, 80, 160, 760, 760)
	left.add_child(_small("CONNECTED"))
	device_box = VBoxContainer.new()
	left.add_child(device_box)
	device_box.add_child(UIWidgets.ink_label("", 20))
	left.add_child(_spacer(10))
	left.add_child(_small("HOW IT WORKS"))
	var help := UIWidgets.ink_label("Veloscape talks to smart trainers (FTMS), power meters and heart-rate straps through its "
		+ "Bluetooth bridge. Wake the trainer by pedalling, make sure no other app (Zwift, phone apps) is connected to it, "
		+ "then scan and pick a role for each device. A power meter is only found while its cranks are turning, and a heart-rate strap while you are wearing it.\n\nThe rider only moves when power comes in. No trainer? In the ride, press Trainer and "
		+ "drag Power (it starts at 0 W); on a keyboard Up and Down do the same.\n\nZwift Click, Play or Ride controller: press a button to wake it, "
		+ "scan, select it and choose Use as controller (a Click v2 or Play is two devices: add both). + and - work as Up and Down: "
		+ "the ERG target, a workout's intensity, or a little more / less resistance in SIM mode. A = Enter, B = Back, Y = camera, Z = trainer panel.",
		18, UIWidgets.INK_MUTED)
	if OS.has_feature("web"):
		# Browser version: Web Bluetooth (tools/web/veloscape_bt.js) instead of the bridge program.
		help.text = ("In the browser Veloscape talks to smart trainers (FTMS), power meters and heart-rate straps "
			+ "with the browser's own Bluetooth: Chrome or Edge on a PC, Mac or Android (iPad and iPhone browsers can't). "
			+ "Wake the trainer by pedalling and close any other app connected to it. SCAN opens the browser's device "
			+ "list: pick one device, then choose its role here. Scan again for the next one. A power meter only shows "
			+ "while its cranks turn, a heart-rate strap while you wear it.

The rider only moves when power comes in. "
			+ "No trainer? In the ride, press Trainer and drag Power.

Zwift controllers work with the PC version only.")
	help.autowrap_mode = TextServer.AUTOWRAP_WORD
	left.add_child(help)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(spacer)
	status_l = UIWidgets.ink_label("", 18, UIWidgets.INK)
	status_l.autowrap_mode = TextServer.AUTOWRAP_WORD
	left.add_child(status_l)

	var right := _card(pg, 1.0, 0.0, -1000, 160, 920, 760)
	right.add_child(_small("SCAN"))
	var sb := _big_button("SCAN FOR BLUETOOTH DEVICES", true)
	sb.pressed.connect(func(): status_l.text = "Scanning..."; Devices.scan())
	right.add_child(sb)
	_focus_first["devices"] = sb
	scan_list = ItemList.new()
	scan_list.max_text_lines = 2
	scan_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(scan_list)
	var cb := HBoxContainer.new()
	cb.add_theme_constant_override("separation", 10)
	right.add_child(cb)
	for role in ["trainer", "power", "hr", "controller"]:
		var b := Button.new()
		b.text = {"trainer": "Use as trainer", "power": "Use as power meter", "hr": "Use as heart rate",
			"controller": "Use as controller"}[role]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_on_connect.bind(role))
		cb.add_child(b)
	var fb := Button.new()
	fb.text = "Forget all devices"
	fb.pressed.connect(func():
		Devices.forget_devices()
		status_l.text = "All devices forgotten. Scan to set them up again.")
	right.add_child(fb)

func _on_scan(devices: Array) -> void:
	scan_devices = devices
	scan_list.clear()
	for d in devices:
		var rssi := str(d.get("rssi", ""))   # (the browser's device picker gives no signal strength)
		scan_list.add_item("%s    |    %s%s" % [d["name"], ", ".join(d["roles"]), ("    %s dBm" % rssi) if rssi != "" else ""])
	status_l.text = "Found %d fitness devices. Select one and choose its role." % devices.size() if devices.size() > 0 else "No devices found. Wake the trainer (pedal) and make sure no other app is connected."

func _on_connect(role: String) -> void:
	var sel := scan_list.get_selected_items()
	if sel.is_empty():
		status_l.text = "Select a device from the scan list first."
		return
	var d: Dictionary = scan_devices[sel[0]]
	if role == "controller":
		# A Zwift Click v2 or Play is two devices (two pods / pads): the second one joins the first.
		var first = Devices.status.get("controller")
		if first != null and str(first.get("address", "")) != str(d["address"]):
			role = "controller2"
	Devices.connect_device(role, d["address"], d["name"])
	status_l.text = "Connecting %s as %s..." % [d["name"], role]

func _device_lines() -> Array:
	var lines: Array = []
	if not Devices.bridge_alive:
		lines.append("Bluetooth not available: keyboard rider" if OS.has_feature("web") else "Bluetooth bridge not running: keyboard rider")
	else:
		for role in ["trainer", "power", "hr", "controller", "controller2"]:
			var st = Devices.status.get(role)
			if st != null:
				var ctl := " (control)" if role == "trainer" and st.get("control", false) else ""
				if st.has("battery"):
					ctl += " (battery %d%%)" % int(st["battery"])
				if st.get("locked", false):
					ctl += " (locked: Y on the right pod shifts down)"
				lines.append("%s: %s - %s%s" % [role.capitalize().replace("2", " 2"), st.get("name", "?"), st.get("state", "?"), ctl])
		if lines.is_empty():
			lines.append("Bluetooth ready. Scan to pair devices." if OS.has_feature("web") else "Bluetooth bridge running. Scan to pair devices.")
	return lines

# --------------------------------------------------------------------------- settings page
func _build_settings() -> void:
	var pg := _page_root("settings")
	_header(pg, "SETTINGS")
	var c1 := _card(pg, 0.0, 0.0, 80, 160, 560, 760)
	c1.add_child(_small("RIDER"))
	var w := _setting_spin("Weight (kg)", "rider_mass", 35, 160, 0.5)
	c1.add_child(w)
	_focus_first["settings"] = w.get_child(1)
	c1.add_child(_setting_spin("Height (cm)", "rider_height", 140, 210, 1))
	c1.add_child(_setting_spin("FTP (W)", "ftp", 50, 600, 1))
	# The bike, its weight and the rider's kit are set in the Garage only (owner, 20 Nov 2026: "all bike
	# and outfit change in garage, none in the settings").
	var gnote := UIWidgets.ink_label("Bike and kit: in the Garage.", 16, UIWidgets.INK_MUTED)
	gnote.autowrap_mode = TextServer.AUTOWRAP_WORD
	c1.add_child(gnote)
	c1.add_child(_spacer(16))
	c1.add_child(_small("TRAINER"))
	c1.add_child(_setting_spin("Trainer difficulty (%)", "trainer_difficulty", 0, 100, 5, 100.0))
	c1.add_child(_setting_check("Brake when I stop pedalling", "stop_brake"))
	c1.add_child(_setting_check("Feel gentle hills", "trainer_fill"))
	var note := UIWidgets.ink_label("Difficulty scales the gradient sent to a smart trainer. 50% halves how steep climbs feel. Feel gentle hills: on a trainer with a lot of drag of its own (rollers especially) small slopes change nothing; this measures that drag as you ride and puts every hill on top of it.", 16, UIWidgets.INK_MUTED)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD
	c1.add_child(note)
	# Low power mode (owner, 4 Dec 2026: "summer only, no night mode, just 1 time of day, trim distance"): for small PCs
	# with built-in graphics. Settings.low_power is read once at start-up (Settings.low()). It sits in this card because
	# the GRAPHICS card is full (one more row pushed its last line off the bottom of the page).
	c1.add_child(_spacer(16))
	c1.add_child(_small("LOW POWER MODE"))
	c1.add_child(_setting_check("Low power mode", "low_power"))
	var lpn := UIWidgets.ink_label("For small PCs without a graphics card. Always a clear summer afternoon, with a shorter view and lighter effects, so the game runs faster. Applies the next time the game starts.", 16, UIWidgets.INK_MUTED)
	lpn.autowrap_mode = TextServer.AUTOWRAP_WORD
	c1.add_child(lpn)

	var c2 := _card(pg, 0.0, 0.0, 670, 160, 580, 760)
	c2.add_child(_small("GRAPHICS"))
	var q := OptionButton.new()
	for k in ["low", "medium", "high", "ultra"]:
		q.add_item(k.capitalize())
	q.select(["low", "medium", "high", "ultra"].find(Settings.quality))
	q.item_selected.connect(func(i): Settings.quality = ["low", "medium", "high", "ultra"][i]; Settings.save_settings())
	c2.add_child(_lp_fixed(_row("Quality", q), "Low power mode uses its own quality level"))
	var seas := OptionButton.new()
	var seas_keys := ["auto", "spring", "summer", "autumn", "winter"]
	for k in ["Auto (today's date)", "Spring", "Summer", "Autumn", "Winter"]:
		seas.add_item(k)
	seas.select(maxi(0, seas_keys.find(Settings.season_mode)))
	seas.item_selected.connect(func(i): Settings.season_mode = seas_keys[i]; Settings.save_settings(); settings_changed.emit())
	c2.add_child(_lp_fixed(_row("Season", seas)))
	var wth := OptionButton.new()
	var wth_keys := ["auto", "clear", "cloudy", "drizzle", "mist"]
	for k in ["Auto (changes each ride)", "Clear", "Cloudy", "Drizzle", "Valley mist"]:
		wth.add_item(k)
	wth.select(maxi(0, wth_keys.find(Settings.weather)))
	wth.item_selected.connect(func(i): Settings.weather = wth_keys[i]; Settings.save_settings())
	c2.add_child(_lp_fixed(_row("Weather", wth)))
	var ups := OptionButton.new()
	var ups_keys := ["off", "quality", "balanced", "performance"]
	for k in ["Off (full resolution)", "FSR 2 Quality (67%)", "FSR 2 Balanced (59%)", "FSR 2 Performance (50%)"]:
		ups.add_item(k)
	ups.select(maxi(0, ups_keys.find(Settings.upscale)))
	ups.item_selected.connect(func(i): Settings.upscale = ups_keys[i]; Settings.save_settings(); settings_changed.emit())
	c2.add_child(_row("Upscaling", ups))
	var gio := OptionButton.new()
	gio.add_item("Off")
	gio.add_item("On (light bounces, costs frame rate)")
	gio.select(1 if Settings.gi == "on" else 0)
	gio.item_selected.connect(func(i): Settings.gi = "on" if i == 1 else "off"; Settings.save_settings(); settings_changed.emit())
	c2.add_child(_row("Global illumination", gio))
	c2.add_child(_setting_check("Film grain", "retro_filter"))
	c2.add_child(_setting_spin("Grain strength (%)", "retro_strength", 0, 100, 5, 100.0))
	c2.add_child(_setting_spin("Reveal ahead (m)", "reveal_ahead", 10, 300, 1))
	c2.add_child(_setting_spin("Reveal behind (m)", "reveal_behind", 5, 150, 1))
	c2.add_child(_setting_spin("Reveal beside road (m)", "reveal_side", 1, 50, 1))
	var qn := UIWidgets.ink_label("Quality applies the next time a route loads.", 16, UIWidgets.INK_MUTED)
	qn.autowrap_mode = TextServer.AUTOWRAP_WORD
	c2.add_child(qn)
	# Intervals.icu: send each finished ride to the rider's own account (intervals.gd).
	c2.add_child(_spacer(10))
	c2.add_child(_small("INTERVALS.ICU"))
	c2.add_child(_setting_check("Upload rides automatically", "intervals_auto"))
	var icu_key := LineEdit.new()
	icu_key.secret = true
	icu_key.placeholder_text = "paste your API key"
	icu_key.text = Settings.intervals_api_key
	icu_key.text_changed.connect(func(t):
		Settings.intervals_api_key = t.strip_edges()
		Settings.save_settings())
	c2.add_child(_row("API key", icu_key))
	_text_boxes.append(icu_key)
	icu_key.custom_minimum_size = Vector2(300, 0)
	var icu_id := LineEdit.new()
	icu_id.placeholder_text = "blank = my own"
	icu_id.text = Settings.intervals_athlete_id
	icu_id.text_changed.connect(func(t):
		Settings.intervals_athlete_id = t.strip_edges()
		Settings.save_settings())
	c2.add_child(_row("Athlete ID", icu_id))
	_text_boxes.append(icu_id)
	icu_id.custom_minimum_size = Vector2(300, 0)
	var icu_res := UIWidgets.ink_label("The key is on intervals.icu under Settings > Developer Settings.", 16, UIWidgets.INK_MUTED)
	icu_res.autowrap_mode = TextServer.AUTOWRAP_WORD
	var icu := Intervals.new()
	add_child(icu)
	icu.finished.connect(func(ok, msg):
		icu_res.text = msg
		icu_res.add_theme_color_override("font_color", Color("1f7a44") if ok else Color("c0392b")))
	var icu_test := Button.new()
	icu_test.text = "Test connection"
	icu_test.pressed.connect(func():
		icu_res.text = "Asking Intervals.icu..."
		icu_res.add_theme_color_override("font_color", UIWidgets.INK_MUTED)
		icu.test(Settings.intervals_athlete_id, Settings.intervals_api_key))
	c2.add_child(icu_test)
	c2.add_child(icu_res)

	var c3 := _card(pg, 1.0, 0.0, -580, 160, 500, 760)
	c3.add_child(_small("ENVIRONMENT"))
	c3.add_child(_lp_fixed(_setting_spin("Time of day (h, 21+ = night)", "time_of_day", 0, 24, 0.5)))
	c3.add_child(_setting_spin("Cloud cover (%)", "clouds", 0, 100, 5, 100.0))
	# The ride screen (hud.gd). The same settings are behind the cog on the ride screen itself.
	c3.add_child(_spacer(16))
	c3.add_child(_small("RIDE SCREEN"))
	c3.add_child(_setting_choice("Units", "units", ["metric", "imperial"]))
	c3.add_child(_setting_check("Minimap", "hud_minimap"))
	var mz := OptionButton.new()
	var mz_now := 0
	for i in HudPanels.MapView.ZOOMS.size():
		mz.add_item(HudPanels.MapView.ZOOM_NAMES[i])
		if absf(float(HudPanels.MapView.ZOOMS[i]) - float(Settings.hud_map_zoom)) < 1.0:
			mz_now = i
	mz.select(mz_now)
	mz.item_selected.connect(func(i):
		Settings.hud_map_zoom = float(HudPanels.MapView.ZOOMS[i])
		Settings.save_settings())
	c3.add_child(_row("Minimap zoom", mz))
	c3.add_child(_setting_check("Climb card", "hud_climb_card"))
	c3.add_child(_setting_check("Rolling charts", "hud_charts"))
	c3.add_child(_setting_spin("Panel opacity (%)", "hud_opacity", 60, 100, 2, 100.0))
	var acc := OptionButton.new()
	for nm in HudKit.ACCENT_NAMES:
		acc.add_item(nm)
	var cur := HudKit.ACCENTS.find(str(Settings.hud_accent).to_upper())
	if cur < 0:
		acc.add_item("Custom")
		cur = HudKit.ACCENTS.size()
	acc.select(cur)
	acc.item_selected.connect(func(i):
		if i < HudKit.ACCENTS.size():
			Settings.hud_accent = HudKit.ACCENTS[i]
			Settings.save_settings())
	c3.add_child(_row("Accent colour", acc))
	var fnt := OptionButton.new()
	var fnt_labels := [
		"Oxanium Tech (crisp cycling HUD)",
		"Clean Sans (Barlow + Inter)",
		"Jersey 15 (chunky pixel)",
		"Classic 5x7 LCD (retro computer)",
	]
	for fl in fnt_labels:
		fnt.add_item(fl)
	fnt.select(maxi(0, Settings.UI_FONTS.find(str(Settings.ui_font))))
	fnt.item_selected.connect(func(i):
		Settings.ui_font = Settings.UI_FONTS[i]
		Settings.save_settings()
		HudKit.apply_font_choice()
		settings_changed.emit()
		queue_redraw())
	c3.add_child(_row("Typeface", fnt))

# Low power mode keeps one clear summer afternoon: the rows it overrides are greyed out while it is on.
func _lp_fixed(row: HBoxContainer, tip := "Low power mode: always a clear summer afternoon") -> HBoxContainer:
	if Settings.low():
		row.modulate.a = 0.45
		row.tooltip_text = tip
		for c in row.get_children():
			if c is SpinBox:
				(c as SpinBox).editable = false
			elif c is BaseButton:
				(c as BaseButton).disabled = true
	return row
func _setting_check(text: String, key: String) -> HBoxContainer:
	var b := CheckButton.new()
	b.button_pressed = bool(Settings.get(key))
	b.toggled.connect(func(on):
		Settings.set(key, on)
		Settings.save_settings()
		settings_changed.emit())
	return _row(text, b)

# --------------------------------------------------------------------------- GPX import
func _build_import() -> void:
	build_overlay = PanelContainer.new()
	var bsb := UIWidgets.panel_box(30, 20, 24, 22)
	bsb.fill = Color(0.035, 0.042, 0.065, 0.96)
	bsb.bottom = Color(1, 1, 1, 1)
	bsb.bottom_w = 4.0
	bsb.accent_mask = 2 | 4
	bsb.shadow = 14.0
	build_overlay.add_theme_stylebox_override("panel", bsb)
	UIWidgets.place(build_overlay, 0.5, 0.5, -440, -130, 880, 260)
	build_overlay.visible = false
	add_child(build_overlay)
	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 10)
	build_overlay.add_child(bv)
	build_l = UIWidgets.ink_label("Building world...", 28, UIWidgets.INK)
	build_l.add_theme_font_override("font", HudKit.num())
	bv.add_child(build_l)
	build_bar = ProgressBar.new()
	build_bar.custom_minimum_size = Vector2(840, 28)
	build_bar.max_value = 1.0
	bv.add_child(build_bar)
	build_log = UIWidgets.ink_label("", 15, UIWidgets.INK_MUTED)
	build_log.autowrap_mode = TextServer.AUTOWRAP_WORD
	build_log.custom_minimum_size = Vector2(840, 130)
	bv.add_child(build_log)
	# Cancel (owner, 16 Nov 2026: "uploading gpx gets stuck"): stops the builder; nothing is written
	# over a world that already exists until the builder finishes.
	build_cancel_btn = Button.new()
	build_cancel_btn.text = "Cancel"
	build_cancel_btn.custom_minimum_size = Vector2(160, 40)
	build_cancel_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	build_cancel_btn.pressed.connect(_cancel_build)
	bv.add_child(build_cancel_btn)
	file_dialog = FileDialog.new()
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.filters = PackedStringArray(["*.gpx ; GPX routes"])
	file_dialog.use_native_dialog = true
	file_dialog.size = Vector2i(900, 600)
	add_child(file_dialog)

func _on_import(offline := false) -> void:
	if _thread != null:
		return
	for c in file_dialog.file_selected.get_connections():
		file_dialog.file_selected.disconnect(c["callable"])
	file_dialog.file_selected.connect(func(path): _run_builder(path, offline), CONNECT_ONE_SHOT)
	file_dialog.popup_centered()

## Closing the game mid-import stops the builder too (the reading thread would otherwise hold the
## exit until the builder finished).
func _exit_tree() -> void:
	if _thread != null:
		_cancel_build()
		_thread.wait_to_finish()
		_thread = null

func _cancel_build() -> void:
	_build_mutex.lock()
	var pid := _build_pid
	_build_cancel = true
	_build_mutex.unlock()
	build_cancel_btn.disabled = true
	_build_stage = "Cancelling"
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)

func _run_builder(gpx: String, offline: bool) -> void:
	var extra := [gpx]
	if offline:
		extra.append("--offline")
	_start_builder(extra)

## Build one of the UK top-100 climbs (Climbs page): its GPX with a generated lead-in.
func _build_climb(c: Dictionary) -> void:
	_after_build_world = ClimbsPage.world_slug(str(c.get("id", "")))
	_start_builder(["--climb", str(c.get("id", "")), "--climbs-file", ClimbsPage.climbs_file()])

func _start_builder(extra: Array) -> void:
	var script := Settings.data_root().path_join("builder/build_world.py")
	var args := ["-u", script] + extra + ["--out", Settings.worlds_dir()]
	build_overlay.visible = true
	build_bar.value = 0.0
	build_l.text = "Starting world builder..."
	build_log.text = ""
	_build_done = false
	_build_cancel = false
	_build_pid = -1
	_build_t0 = Time.get_ticks_msec()
	_build_last = _build_t0
	_build_stage = "Starting world builder"
	build_cancel_btn.visible = true
	build_cancel_btn.disabled = false
	_thread = Thread.new()
	_thread.start(_builder_thread.bind(args))

func _builder_thread(args: Array) -> void:
	var ok := false
	for py in Settings.python_candidates():
		if py.is_absolute_path() and not FileAccess.file_exists(py):
			continue
		# Non-blocking pipes, both read: the builder's errors / warnings go to stderr, and with only
		# stdout read a full stderr pipe would stop it dead.
		var proc := OS.execute_with_pipe(py, args, false)
		if proc.is_empty():
			continue
		var pipes: Array = [proc["stdio"], proc["stderr"]]
		var pid: int = proc["pid"]
		_build_mutex.lock()
		_build_pid = pid
		_build_mutex.unlock()
		var bufs := ["", ""]
		while true:
			var got := false
			for k in 2:
				var pf: FileAccess = pipes[k]
				if pf == null or not pf.is_open():
					continue
				var chunk := pf.get_buffer(65536)
				if chunk.size() > 0:
					got = true
					bufs[k] += chunk.get_string_from_utf8()
					var parts: PackedStringArray = str(bufs[k]).replace(char(13), "").split(char(10))
					bufs[k] = parts[parts.size() - 1]
					_build_mutex.lock()
					for q in parts.size() - 1:
						if parts[q] != "":
							_build_lines.append(parts[q])
					_build_mutex.unlock()
			if not got:
				if not OS.is_process_running(pid):
					break
				OS.delay_msec(40)
		for k in 2:
			if str(bufs[k]) != "":
				_build_mutex.lock()
				_build_lines.append(bufs[k])
				_build_mutex.unlock()
		while OS.is_process_running(pid):
			OS.delay_msec(50)
		ok = OS.get_process_exit_code(pid) == 0
		break
	_build_mutex.lock()
	if _build_cancel:
		_build_lines.append("Cancelled.")
	elif not ok and _build_lines.is_empty():
		_build_lines.append("Could not run Python. Run setup first (see README).")
	_build_ok = ok
	_build_done = true
	_build_mutex.unlock()

## The failed-build box: closed by a click on it (only a click: a mouse move used to spend a one-shot
## handler, so the box could never be closed).
func _close_build_box(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed:
		build_overlay.visible = false
		build_overlay.gui_input.disconnect(_close_build_box)

# --------------------------------------------------------------------------- per frame
func _process(dt: float) -> void:
	if not visible:
		return
	# Animate the real in-game Ride and Climbs hero card previews on the home screen.
	if _pages.has("title") and (_pages["title"] as Control).visible and not _anim_cards.is_empty():
		for ac: Dictionary in _anim_cards:
			var t := float(ac["t"]) + dt
			ac["t"] = t
			var cols := int(ac["cols"])
			var total := cols * int(ac["rows"])
			var idx := int(floor(t * float(ac["fps"]))) % total
			var fw := int(ac["fw"])
			var fh := int(ac["fh"])
			(ac["atlas"] as AtlasTexture).region = Rect2((idx % cols) * fw, (idx / cols) * fh, fw, fh)
	if _page in ["title", "ride", "devices"]:
		_update_device_labels()
	if build_overlay.visible:
		_update_build_progress()

func _update_device_labels() -> void:
	var lines := _device_lines()
	(device_box.get_child(0) as Label).text = "\n".join(lines)
	if Devices.has_live_power():
		var t = Devices.status.get("trainer")
		var p = Devices.status.get("power")
		var nm: String = (t.get("name", "Trainer") if t != null else (p.get("name", "Power meter") if p != null else "Trainer"))
		_status_l.text = " " + nm + ("  +  heart rate" if Devices.has_live_hr() else "")
		_status_dot.add_theme_color_override("font_color", Color(0.4, 0.9, 0.45))
		_ride_device.text = "Riding with %s." % nm
	elif Devices.bridge_alive:
		_status_l.text = " Bluetooth ready - no trainer paired"
		_status_dot.add_theme_color_override("font_color", UIWidgets.accent())
		_ride_device.text = "No trainer paired: you set your own power (Trainer button in the ride). Pair one on the Devices page."
	else:
		_status_l.text = " No trainer: manual power"
		_status_dot.add_theme_color_override("font_color", UIWidgets.MUTED)
		_ride_device.text = "No trainer: you set your own power (Trainer button in the ride). Pair one on the Devices page."

func _update_build_progress() -> void:
	_build_mutex.lock()
	var lines_new := _build_lines.duplicate()
	_build_lines.clear()
	var done := _build_done
	_build_mutex.unlock()
	if not lines_new.is_empty():
		_build_last = Time.get_ticks_msec()
	for ln in lines_new:
		if str(ln).begins_with("PROGRESS "):
			var parts: PackedStringArray = str(ln).split(" ", false, 2)
			build_bar.value = float(parts[1])
			if parts.size() > 2:
				_build_stage = parts[2]
		elif str(ln).strip_edges() != "":
			var t2: String = build_log.text + "\n" + str(ln)
			var arr := t2.split("\n")
			build_log.text = "\n".join(arr.slice(maxi(0, arr.size() - 6)))
	if not done:
		# always show it is alive: time so far, and how long since the builder last said anything
		var el := (Time.get_ticks_msec() - _build_t0) / 1000
		var quiet := (Time.get_ticks_msec() - _build_last) / 1000
		build_l.text = "%s   (%d:%02d)" % [_build_stage, el / 60, el % 60]
		if quiet >= 20:
			build_l.text += "  - still working, %d s since the last step" % quiet
	if done:
		_thread.wait_to_finish()
		_thread = null
		build_cancel_btn.visible = false
		if _build_cancel:
			build_overlay.visible = false
			return
		if _build_ok and _after_build_world != "":
			build_overlay.visible = false
			var wdir := Settings.worlds_dir().path_join(_after_build_world)
			_after_build_world = ""
			refresh_worlds()
			_ride_world(wdir)
		elif _build_ok:
			build_overlay.visible = false
			refresh_worlds()
			# Select the route just built (newest first) and offer to mark its segments.
			if not worlds.is_empty():
				_select_world(_route_rows[0] if not _route_rows.is_empty() else 0)
				_show_page("segments")
		else:
			_after_build_world = ""
			build_l.text = "Build failed - see messages below (click to close)"
			if not build_overlay.gui_input.is_connected(_close_build_box):
				build_overlay.gui_input.connect(_close_build_box)
