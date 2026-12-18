extends Control
## GO RIDE page: full-bleed illustrated coastal/valley map backdrop,
## top-right compass rose + live route minimap inset, and a spacious 5x3
## route card grid (15 per page) covering the main viewport.

signal back_requested
signal world_selected(world_index: int)
signal start_ride_requested(world_index: int)
signal setup_ride_requested(world_index: int)
signal import_requested(offline: bool)
signal refresh_requested
signal segments_requested
signal workouts_requested

const GtUI := preload("res://scripts/gt_ui.gd")

const GRID_COLS := 5
const GRID_ROWS := 3
const PAGE_SIZE := GRID_COLS * GRID_ROWS
static var _spark_cache := {}

var header: Control
var footer: Control
var minimap: UIWidgets.MiniMap
var focus_first: Control

var _worlds: Array = []
var _route_indices: Array = []    # indices into _worlds (non-climb routes)
var _selected_pos := 0            # index into _route_indices
var _page_idx := 0

var _grid: GridContainer
var _prev_btn: Button
var _next_btn: Button
var _page_lbl: Label
var _minimap_title: Label
var _empty_panel: PanelContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# 1. Full-bleed coastal/valley illustrated backdrop (gentle contrast veil for 5x3 grid readability)
	add_child(GtUI.Backdrop.new("go_ride_bg.jpg", 0.56, 0.24))

	# 2. Compact top-right Compass Rose + Framed Live Mini-Map (sits cleanly above columns 4-5)
	var compass := GtUI.CompassRose.new()
	compass.custom_minimum_size = Vector2(76, 76)
	UIWidgets.place(compass, 1.0, 0.0, -304, 64, 76, 76)
	add_child(compass)

	var mm_frame := PanelContainer.new()
	UIWidgets.place(mm_frame, 1.0, 0.0, -220, 58, 196, 94)
	var msb := StyleBoxFlat.new()
	msb.bg_color = Color("162435")
	msb.border_color = Color("7b96b3")
	msb.set_border_width_all(2)
	msb.set_corner_radius_all(7)
	msb.shadow_color = Color(0, 0, 0, 0.55)
	msb.shadow_size = 8
	msb.content_margin_left = 3
	msb.content_margin_right = 3
	msb.content_margin_top = 3
	msb.content_margin_bottom = 2
	mm_frame.add_theme_stylebox_override("panel", msb)
	add_child(mm_frame)

	var mm_box := VBoxContainer.new()
	mm_box.add_theme_constant_override("separation", 1)
	mm_frame.add_child(mm_box)

	minimap = UIWidgets.MiniMap.new()
	minimap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mm_box.add_child(minimap)

	_minimap_title = Label.new()
	_minimap_title.add_theme_font_override("font", HudKit.lbl())
	_minimap_title.add_theme_font_size_override("font_size", 10)
	_minimap_title.add_theme_color_override("font_color", Color("dce8f5"))
	_minimap_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_minimap_title.clip_text = true
	mm_box.add_child(_minimap_title)

	# 3. Top-left route action strip (below logo shield)
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 10)
	UIWidgets.place(tools, 0.0, 0.0, 26, 112, 920, 38)
	add_child(tools)
	for spec in [
		["IMPORT GPX...", func(): import_requested.emit(false)],
		["IMPORT OFFLINE...", func(): import_requested.emit(true)],
		["RIDE SETUP", func(): _emit_setup()],
		["SEGMENTS", func(): segments_requested.emit()],
		["WORKOUTS", func(): workouts_requested.emit()],
		["REFRESH", func(): refresh_requested.emit()],
	]:
		var b := Button.new()
		b.text = str(spec[0])
		b.custom_minimum_size = Vector2(0, 34)
		GtUI.style_pill_button(b, false, 15)
		b.pressed.connect(spec[1])
		tools.add_child(b)

	_page_lbl = Label.new()
	_page_lbl.add_theme_font_override("font", HudKit.num())
	_page_lbl.add_theme_font_size_override("font_size", 18)
	_page_lbl.add_theme_color_override("font_color", Color("f4f8fc"))
	_page_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_page_lbl.add_theme_constant_override("shadow_offset_y", 1)
	_page_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	UIWidgets.place(_page_lbl, 1.0, 0.0, -760, 118, 444, 28)
	add_child(_page_lbl)

	# 4. Expansive 5 x 3 Route Grid covering the main screen area
	var deck := HBoxContainer.new()
	deck.alignment = BoxContainer.ALIGNMENT_CENTER
	deck.add_theme_constant_override("separation", 12)
	deck.anchor_left = 0.0
	deck.anchor_right = 1.0
	deck.anchor_top = 0.0
	deck.anchor_bottom = 1.0
	deck.offset_left = 18.0
	deck.offset_right = -18.0
	deck.offset_top = 160.0
	deck.offset_bottom = -58.0
	deck.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(deck)

	_prev_btn = Button.new()
	_prev_btn.text = "◀"
	_prev_btn.custom_minimum_size = Vector2(40, 96)
	_prev_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GtUI.style_pill_button(_prev_btn, false, 22)
	_prev_btn.pressed.connect(func(): _turn_page(-1))
	deck.add_child(_prev_btn)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 14)
	_grid.add_theme_constant_override("v_separation", 14)
	deck.add_child(_grid)

	_next_btn = Button.new()
	_next_btn.text = "▶"
	_next_btn.custom_minimum_size = Vector2(40, 96)
	_next_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GtUI.style_pill_button(_next_btn, false, 22)
	_next_btn.pressed.connect(func(): _turn_page(1))
	deck.add_child(_next_btn)

	# Empty state panel
	_empty_panel = PanelContainer.new()
	_empty_panel.add_theme_stylebox_override("panel", GtUI.panel_style())
	UIWidgets.place(_empty_panel, 0.5, 0.5, -340, -90, 680, 180)
	_empty_panel.visible = false
	add_child(_empty_panel)
	var ev := VBoxContainer.new()
	ev.alignment = BoxContainer.ALIGNMENT_CENTER
	ev.add_theme_constant_override("separation", 10)
	_empty_panel.add_child(ev)
	var el1 := UIWidgets.label("NO ROUTES FOUND YET", 28, GtUI.GOLD_BRIGHT, HORIZONTAL_ALIGNMENT_CENTER)
	el1.add_theme_font_override("font", HudKit.num())
	ev.add_child(el1)
	ev.add_child(UIWidgets.label("Import any GPX file from Strava, Komoot, RideWithGPS or Garmin to build a 3D world.", 16, GtUI.TEXT, HORIZONTAL_ALIGNMENT_CENTER))

	# 5. Header & Footer
	header = GtUI.HeaderBar.new("GO RIDE", true, false)
	header.action_requested.connect(func(act: String):
		if act == "back":
			back_requested.emit())
	add_child(header)

	footer = GtUI.FooterBar.new("START RIDE", "CHOOSE A ROUTE TO BEGIN YOUR RIDE", true)
	footer.primary_pressed.connect(_emit_start)
	footer.hint_pressed.connect(_on_footer_hint)
	add_child(footer)
	footer.set_hints([
		["ENTER", "START RIDE", "start"],
		["R", "RIDE SETUP", "setup"],
		["ESC", "BACK", "back"],
	])


func set_routes(worlds: Array, route_indices: Array, selected_world_idx: int) -> void:
	_worlds = worlds
	_route_indices = route_indices.duplicate()
	var pos := _route_indices.find(selected_world_idx)
	_selected_pos = pos if pos >= 0 else 0
	_page_idx = _selected_pos / PAGE_SIZE
	_rebuild_cards()
	if header != null:
		header.refresh_status()


func set_minimap_world(w: WorldData) -> void:
	if minimap == null or w == null:
		return
	# The menu passes a route-only preview (WorldData.load_route), which has no smoothed headings, so
	# pose_at() fails on it. show_start() reads the first two route samples, as the menu's other maps do.
	minimap.show_start(w)
	if _minimap_title != null:
		_minimap_title.text = w.name.to_upper()


func refresh_meta() -> void:
	if header != null:
		header.refresh_status()


func _total_pages() -> int:
	return maxi(1, ceili(float(_route_indices.size()) / float(PAGE_SIZE)))


func _rebuild_cards() -> void:
	for c in _grid.get_children():
		c.queue_free()
	var n := _route_indices.size()
	var pages := _total_pages()
	_page_idx = clampi(_selected_pos / PAGE_SIZE, 0, pages - 1)
	_empty_panel.visible = n == 0
	_prev_btn.visible = pages > 1
	_next_btn.visible = pages > 1
	_prev_btn.disabled = _page_idx <= 0
	_next_btn.disabled = _page_idx >= pages - 1
	footer.set_primary_disabled(n == 0)

	if n == 0:
		_page_lbl.text = ""
		return

	var start_i := _page_idx * PAGE_SIZE
	var end_i := mini(n, start_i + PAGE_SIZE)
	var shown_count := end_i - start_i
	for pos in range(start_i, end_i):
		var wi: int = _route_indices[pos]
		var w: Dictionary = _worlds[wi]
		var card := _make_route_card(pos, w, pos == _selected_pos)
		_grid.add_child(card)
		if pos == _selected_pos:
			focus_first = card

	# Pad remaining cells up to 15 (5x3) with transparent placeholders so every card keeps uniform 5x3 proportions
	for _pad in range(shown_count, PAGE_SIZE):
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
		sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_grid.add_child(sp)

	var sel_w: Dictionary = _worlds[_route_indices[_selected_pos]]
	var pg_str := ("   ·   PAGE %d / %d" % [_page_idx + 1, pages]) if pages > 1 else ""
	_page_lbl.text = "ROUTE %d OF %d%s" % [_selected_pos + 1, n, pg_str]
	footer.set_prompt("START RIDE", "SELECTED: " + str(sel_w["name"]).to_upper() + " — PRESS ENTER OR CLICK START RIDE")


func _make_route_card(pos: int, w: Dictionary, active: bool) -> Button:
	var r: Dictionary = w["route"]
	var length_km := float(r.get("length", 0.0)) / 1000.0
	var ascent_m := int(round(float(r.get("ascent", 0.0))))
	var imp := HudKit.imperial()
	var dist_txt := ("%.1f MI" % (length_km * 0.621371)) if imp else ("%.1f KM" % length_km)
	var elev_txt := ("%d FT" % int(round(ascent_m * 3.28084))) if imp else ("%d M" % ascent_m)

	var card := Button.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.text = ""
	var csb := GtUI.card_style(active, 9, Color("293d53") if active else Color(0.12, 0.19, 0.27, 0.94))
	var chv := GtUI.card_style(true, 9, Color("2e455e"))
	card.add_theme_stylebox_override("normal", csb)
	card.add_theme_stylebox_override("hover", chv)
	card.add_theme_stylebox_override("pressed", chv)
	card.add_theme_stylebox_override("focus", chv)

	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 9
	v.offset_top = 6
	v.offset_right = -9
	v.offset_bottom = -8
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)

	# Title bar
	var title := Label.new()
	title.text = str(w.get("name", "ROUTE")).to_upper()
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.clip_text = true
	title.add_theme_font_override("font", HudKit.num())
	title.add_theme_font_size_override("font_size", 23)
	title.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if active else Color.WHITE)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(title)

	# Illustrated thumbnail framed inside metallic inset
	var art_wrap := PanelContainer.new()
	art_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	art_wrap.clip_contents = true
	art_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var asb := StyleBoxFlat.new()
	asb.bg_color = Color("121d2b")
	asb.border_color = GtUI.GOLD if active else Color("5c7794")
	asb.set_border_width_all(2)
	asb.set_corner_radius_all(4)
	asb.content_margin_left = 0
	asb.content_margin_right = 0
	asb.content_margin_top = 0
	asb.content_margin_bottom = 0
	art_wrap.add_theme_stylebox_override("panel", asb)
	v.add_child(art_wrap)

	var art := TextureRect.new()
	art.texture = GtUI.tex(_pick_route_art(w, pos))
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_wrap.add_child(art)

	# Bottom stats + live elevation sparkline
	var bot := HBoxContainer.new()
	bot.custom_minimum_size = Vector2(0, 68)
	bot.add_theme_constant_override("separation", 8)
	bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bot)

	var stats := VBoxContainer.new()
	stats.alignment = BoxContainer.ALIGNMENT_CENTER
	stats.custom_minimum_size = Vector2(142, 0)
	stats.add_theme_constant_override("separation", 1)
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bot.add_child(stats)

	var d_lbl := Label.new()
	d_lbl.text = "DIST: %s" % dist_txt
	d_lbl.add_theme_font_override("font", HudKit.num())
	d_lbl.add_theme_font_size_override("font_size", 19)
	d_lbl.add_theme_color_override("font_color", Color("eff5fc"))
	d_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats.add_child(d_lbl)

	var e_lbl := Label.new()
	e_lbl.text = "ELEV: %s" % elev_txt
	e_lbl.add_theme_font_override("font", HudKit.num())
	e_lbl.add_theme_font_size_override("font_size", 19)
	e_lbl.add_theme_color_override("font_color", Color("cfe0f0"))
	e_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats.add_child(e_lbl)

	var climbs_n: int = (r.get("climbs", []) as Array).size()
	var kind_s := "OUT & BACK" if str(r.get("kind", "")) == "out_and_back" else ("LOOP" if r.get("closed", false) else "POINT")
	var sub_lbl := Label.new()
	sub_lbl.text = "%s · %d CLIMB%s" % [kind_s, climbs_n, "" if climbs_n == 1 else "S"]
	sub_lbl.clip_text = true
	sub_lbl.add_theme_font_override("font", HudKit.lbl())
	sub_lbl.add_theme_font_size_override("font_size", 10)
	sub_lbl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if active else GtUI.MUTED)
	sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats.add_child(sub_lbl)

	var spark := GtUI.RouteSparkline.new()
	spark.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spark.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spark.set_samples(_load_sparkline(w))
	bot.add_child(spark)

	card.pressed.connect(func():
		if _selected_pos == pos:
			_emit_start()
		else:
			_select_pos(pos))
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.double_click and ev.button_index == MOUSE_BUTTON_LEFT:
			_select_pos(pos)
			_emit_start())
	return card


static func _pick_route_art(w: Dictionary, pos: int) -> String:
	var nm := str(w.get("name", "")).to_lower()
	if nm.contains("coast") or nm.contains("c2c") or nm.contains("sea"):
		return "card_go_ride.jpg"
	if nm.contains("peak") or nm.contains("moor"):
		return "route_moorland.jpg"
	var pool := ["card_go_ride.jpg", "route_valley.jpg", "route_flat.jpg", "route_moorland.jpg"]
	return pool[pos % pool.size()]


static func _load_sparkline(w: Dictionary) -> PackedFloat32Array:
	var dir := str(w.get("dir", ""))
	if _spark_cache.has(dir):
		return _spark_cache[dir]
	var out := PackedFloat32Array()
	var r: Dictionary = w.get("route", {})
	var fpath := dir.path_join(str(r.get("file", "")))
	if dir != "" and FileAccess.file_exists(fpath):
		var arr := WorldData.read_zf32(fpath)
		var count := arr.size() / WorldData.ROUTE_STRIDE
		if count >= 2:
			var samples := 56
			out.resize(samples)
			for i in samples:
				var idx := mini(count - 1, int(round(float(i) / float(samples - 1) * float(count - 1))))
				out[i] = arr[idx * WorldData.ROUTE_STRIDE + 1]
	_spark_cache[dir] = out
	return out


func _select_pos(pos: int) -> void:
	if _route_indices.is_empty():
		return
	_selected_pos = clampi(pos, 0, _route_indices.size() - 1)
	_rebuild_cards()
	world_selected.emit(_route_indices[_selected_pos])


func _move(delta: int) -> void:
	if _route_indices.is_empty():
		return
	_select_pos(clampi(_selected_pos + delta, 0, _route_indices.size() - 1))


func _turn_page(delta: int) -> void:
	if _route_indices.is_empty():
		return
	var next_page := clampi(_page_idx + delta, 0, _total_pages() - 1)
	_select_pos(mini(_route_indices.size() - 1, next_page * PAGE_SIZE))


func _emit_start() -> void:
	if _route_indices.is_empty():
		return
	start_ride_requested.emit(_route_indices[_selected_pos])


func _emit_setup() -> void:
	if _route_indices.is_empty():
		return
	setup_ride_requested.emit(_route_indices[_selected_pos])


func _on_footer_hint(id: String) -> void:
	match id:
		"start":
			_emit_start()
		"setup":
			_emit_setup()
		"back":
			back_requested.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed("ui_left"):
		_move(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_right"):
		_move(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		_move(-GRID_COLS)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		_move(GRID_COLS)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		var f := get_viewport().gui_get_focus_owner()
		if f is Button and not _grid.is_ancestor_of(f):
			return
		_emit_start()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_turn_page(-1)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_turn_page(1)
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).physical_keycode == KEY_R:
			_emit_setup()
			get_viewport().set_input_as_handled()
