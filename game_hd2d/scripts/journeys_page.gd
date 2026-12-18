extends Control
## Grand Tour Journeys page: epic multi-stage continuous routes (e.g., Coast to Coast UK:
## Whitehaven to Sunderland) discovered from worlds/<id>/journey.json via Challenges.
## Shows full route map, grade-colored elevation profile with live progress marker,
## seamless section count, auto-save resume, and Start Over confirmation.

signal back_requested
signal start_journey_requested(journey: Dictionary, dist_m: float)

const GtUI := preload("res://scripts/gt_ui.gd")
const ChallengeLib := preload("res://scripts/challenges.gd")

var header: Control
var footer: Control
var focus_first: Control

var _journeys: Array = []
var _selected_idx := 0
var _list_box: VBoxContainer
var _detail_host: PanelContainer
var _map_tex_cache := {}


## Draws the journey overview map with the route polyline, ridden progress highlight,
## Whitehaven/Sunderland endpoint pins, and current rider marker overlaid cleanly.
class JourneyMap extends Control:
	var map_tex: Texture2D
	var map_bounds := Rect2()      # x0, z0, w, h in journey plane metres
	var line_pts: Array = []       # [[x, z], ...]
	var profile: Array = []        # [[dist_m, elev_m], ...]
	var total_m := 1.0
	var ridden_m := 0.0
	var from_lbl := ""
	var to_lbl := ""

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color("0c131d"))
		if map_tex == null or size.x < 16.0 or size.y < 16.0:
			return
		var tw := float(map_tex.get_width())
		var th := float(map_tex.get_height())
		if tw <= 1.0 or th <= 1.0:
			return
		# Zoom directly to the route's actual bounding box (+ padding) so the corridor fills the wide panel!
		var view_b := map_bounds
		if line_pts.size() >= 2 and map_bounds.has_area():
			var mn := Vector2(INF, INF)
			var mx := Vector2(-INF, -INF)
			for pt in line_pts:
				var p := Vector2(float(pt[0]), float(pt[1]))
				mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.y))
				mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.y))
			var pad := Vector2(maxf((mx.x - mn.x) * 0.08, 2500.0), maxf((mx.y - mn.y) * 0.16, 2500.0))
			view_b = Rect2(mn - pad, (mx - mn) + pad * 2.0)

		var sc := minf(size.x / maxf(view_b.size.x, 1.0), size.y / maxf(view_b.size.y, 1.0))
		var view_center := view_b.get_center()
		var to_px := func(world_pt: Vector2) -> Vector2:
			return size * 0.5 + (world_pt - view_center) * sc

		draw_rect(Rect2(Vector2.ZERO, size), Color("eef0ea"))
		if map_bounds.has_area():
			var tl: Vector2 = to_px.call(map_bounds.position)
			var br: Vector2 = to_px.call(map_bounds.end)
			draw_texture_rect(map_tex, Rect2(tl, br - tl), false)
		else:
			var sc_f := maxf(size.x / tw, size.y / th)
			var dst_sz := Vector2(tw * sc_f, th * sc_f)
			draw_texture_rect(map_tex, Rect2((size - dst_sz) * 0.5, dst_sz), false)

		if line_pts.size() < 2 or not map_bounds.has_area():
			return

		var full_poly := PackedVector2Array()
		var ridden_poly := PackedVector2Array()
		var step := maxi(1, line_pts.size() / 420)
		var rider_pt: Vector2 = to_px.call(Vector2(float(line_pts[0][0]), float(line_pts[0][1])))
		for i in range(0, line_pts.size(), step):
			var q: Vector2 = to_px.call(Vector2(float(line_pts[i][0]), float(line_pts[i][1])))
			full_poly.append(q)
			var s_m := float(profile[i][0]) if i < profile.size() else (float(i) / float(line_pts.size() - 1) * total_m)
			if s_m <= ridden_m:
				ridden_poly.append(q)
				rider_pt = q
		var last_q: Vector2 = to_px.call(Vector2(float(line_pts[line_pts.size() - 1][0]), float(line_pts[line_pts.size() - 1][1])))
		full_poly.append(last_q)

		# Bold dark casing + bright route line + gold ridden progress overlay
		draw_polyline(full_poly, Color("101720"), 6.5, true)
		draw_polyline(full_poly, Color("3ea6ff"), 3.5, true)
		if ridden_poly.size() >= 2:
			draw_polyline(ridden_poly, Color("f7b538"), 4.5, true)

		# Start (Whitehaven) & Finish (Sunderland) endpoint pills
		var p_start: Vector2 = full_poly[0]
		var p_end: Vector2 = full_poly[full_poly.size() - 1]
		draw_circle(p_start, 7.0, Color("101720"))
		draw_circle(p_start, 4.5, Color("34c77b"))
		draw_circle(p_end, 7.0, Color("101720"))
		draw_circle(p_end, 4.5, Color("ff5a36"))

		if from_lbl != "":
			_draw_pin_tag(p_start + Vector2(10, -24), from_lbl.to_upper(), Color("34c77b"))
		if to_lbl != "":
			_draw_pin_tag(p_end + Vector2(-118, 12), to_lbl.to_upper(), Color("ff5a36"))

		# Current rider marker if progress > 0
		if ridden_m > 10.0:
			draw_circle(rider_pt, 9.0, Color("101720"))
			draw_circle(rider_pt, 6.5, Color("f7b538"))
			draw_circle(rider_pt, 3.0, Color.WHITE)

	func _draw_pin_tag(pos: Vector2, txt: String, col: Color) -> void:
		var font := HudKit.bold()
		var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var r := Rect2(clampf(pos.x, 8.0, size.x - tw - 24.0), clampf(pos.y, 8.0, size.y - 28.0), tw + 16.0, 22.0)
		draw_rect(r, Color(0.08, 0.13, 0.20, 0.92))
		draw_rect(r, col, false, 2.0)
		draw_string(font, Vector2(r.position.x + 8.0, r.position.y + 15.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)


## Draws the full journey elevation profile with gradient coloring and live rider position pin.
class JourneyProfile extends Control:
	var profile: Array = []    # [[dist_m, elev_m], ...]
	var total_m := 1.0
	var ridden_m := 0.0

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.06, 0.10, 0.16, 0.92))
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.32, 0.44, 0.58, 0.65), false, 1.5)
		if profile.size() < 2 or size.x < 16.0 or size.y < 16.0:
			return
		var lo := INF
		var hi := -INF
		for pt in profile:
			var e := float(pt[1])
			lo = minf(lo, e)
			hi = maxf(hi, e)
		var span := maxf(hi - lo, 40.0)
		lo -= span * 0.08
		span *= 1.18

		var pad_x := 8.0
		var pad_y := 8.0
		var plot := Rect2(pad_x, pad_y, size.x - pad_x * 2.0, size.y - pad_y * 2.0)

		# Horizontal grid lines
		for gi in range(1, 4):
			var gy := plot.position.y + plot.size.y * (float(gi) / 4.0)
			draw_line(Vector2(plot.position.x, gy), Vector2(plot.end.x, gy), Color(1, 1, 1, 0.08), 1.0)

		var steps := mini(profile.size() - 1, maxi(40, int(plot.size.x / 3.0)))
		var ridge := PackedVector2Array()
		var prev := Vector2.ZERO
		for i in steps + 1:
			var pi := int(round(float(i) / float(steps) * float(profile.size() - 1)))
			var pt: Array = profile[pi]
			var s := float(pt[0])
			var e := float(pt[1])
			var x := plot.position.x + clampf(s / maxf(total_m, 1.0), 0.0, 1.0) * plot.size.x
			var y := plot.end.y - clampf((e - lo) / span, 0.0, 1.0) * plot.size.y
			var p := Vector2(x, y)
			ridge.append(p)
			if i > 0:
				var pi_prev := int(round(float(i - 1) / float(steps) * float(profile.size() - 1)))
				var ds := maxf(float(profile[pi][0]) - float(profile[pi_prev][0]), 1.0)
				var g := (e - float(profile[pi_prev][1])) / ds
				var col := UIWidgets.grade_color(g)
				col.a = 0.92 if s <= ridden_m else 0.52
				draw_colored_polygon(PackedVector2Array([prev, p, Vector2(p.x, plot.end.y), Vector2(prev.x, plot.end.y)]), col)
			prev = p
		draw_polyline(ridge, Color(0.95, 0.98, 1.0, 0.9), 2.0, true)

		# Live progress pin along the elevation profile
		var t := clampf(ridden_m / maxf(total_m, 1.0), 0.0, 1.0)
		var rx := plot.position.x + t * plot.size.x
		var ri := int(round(t * float(profile.size() - 1)))
		var re := float(profile[clampi(ri, 0, profile.size() - 1)][1])
		var ry := plot.end.y - clampf((re - lo) / span, 0.0, 1.0) * plot.size.y
		draw_line(Vector2(rx, plot.position.y), Vector2(rx, plot.end.y), Color("ffd66b"), 2.0)
		draw_circle(Vector2(rx, ry), 6.0, Color("101720"))
		draw_circle(Vector2(rx, ry), 4.0, Color("f7b538"))

		# Min/max elevation annotations
		var hi_txt := "%d m" % int(round(hi))
		if HudKit.imperial():
			hi_txt = "%d ft" % int(round(hi * 3.28084))
		draw_string(HudKit.bold(), Vector2(plot.position.x + 4, plot.position.y + 13), "PEAK " + hi_txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.88, 0.94, 1.0, 0.85))


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# Full-bleed coastal Grand Tour backdrop
	add_child(GtUI.Backdrop.new("go_ride_bg.jpg", 0.56, 0.24))

	# Main split body: left Journey list + right Hero Showcase Card
	var main := HBoxContainer.new()
	main.add_theme_constant_override("separation", 22)
	UIWidgets.place(main, 0.0, 0.0, 56, 114, 1808, 886)
	add_child(main)

	# Left sidebar: Journey roster + seamless streaming info
	var left_col := VBoxContainer.new()
	left_col.custom_minimum_size = Vector2(440, 0)
	left_col.add_theme_constant_override("separation", 14)
	main.add_child(left_col)

	var list_panel := PanelContainer.new()
	list_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var lsb := StyleBoxFlat.new()
	lsb.bg_color = Color(0.08, 0.13, 0.20, 0.90)
	lsb.border_color = Color(0.42, 0.56, 0.72, 0.55)
	lsb.set_border_width_all(2)
	lsb.set_corner_radius_all(8)
	lsb.content_margin_left = 18
	lsb.content_margin_right = 18
	lsb.content_margin_top = 16
	lsb.content_margin_bottom = 16
	list_panel.add_theme_stylebox_override("panel", lsb)
	left_col.add_child(list_panel)

	var lv := VBoxContainer.new()
	lv.add_theme_constant_override("separation", 12)
	list_panel.add_child(lv)

	var lhdr := Label.new()
	lhdr.text = "EPIC ENDURANCE JOURNEYS"
	lhdr.add_theme_font_override("font", HudKit.num())
	lhdr.add_theme_font_size_override("font_size", 24)
	lhdr.add_theme_color_override("font_color", Color("ffd66b"))
	lv.add_child(lhdr)

	var lsub := Label.new()
	lsub.text = "One continuous road across the country. Stop anytime and resume from the exact metre you left off."
	lsub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lsub.add_theme_font_size_override("font_size", 14)
	lsub.add_theme_color_override("font_color", Color("b6c8db"))
	lv.add_child(lsub)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lv.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 10)
	scroll.add_child(_list_box)

	# Bottom info card in sidebar
	var tip_panel := PanelContainer.new()
	var tsb := StyleBoxFlat.new()
	tsb.bg_color = Color(0.07, 0.11, 0.17, 0.88)
	tsb.border_color = Color(0.95, 0.70, 0.24, 0.45)
	tsb.set_border_width_all(2)
	tsb.set_corner_radius_all(8)
	tsb.content_margin_left = 16
	tsb.content_margin_right = 16
	tsb.content_margin_top = 12
	tsb.content_margin_bottom = 12
	tip_panel.add_theme_stylebox_override("panel", tsb)
	left_col.add_child(tip_panel)

	var tip_v := VBoxContainer.new()
	tip_v.add_theme_constant_override("separation", 4)
	tip_panel.add_child(tip_v)
	var tip_t := Label.new()
	tip_t.text = "SEAMLESS JOURNEY STREAMING"
	tip_t.add_theme_font_override("font", HudKit.bold())
	tip_t.add_theme_font_size_override("font_size", 13)
	tip_t.add_theme_color_override("font_color", Color("ffd66b"))
	tip_v.add_child(tip_t)
	var tip_b := Label.new()
	tip_b.text = "Next section preloads automatically 6 km ahead on a background thread. Progress auto-saves every 10 seconds."
	tip_b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip_b.add_theme_font_size_override("font_size", 13)
	tip_b.add_theme_color_override("font_color", Color("a9bdd1"))
	tip_v.add_child(tip_b)

	# Right: Featured Journey Showcase Panel
	_detail_host = PanelContainer.new()
	_detail_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var dsb := StyleBoxFlat.new()
	dsb.bg_color = Color(0.08, 0.13, 0.20, 0.92)
	dsb.border_color = Color("f7b538")
	dsb.set_border_width_all(3)
	dsb.set_corner_radius_all(8)
	dsb.shadow_color = Color(0, 0, 0, 0.45)
	dsb.shadow_size = 16
	dsb.content_margin_left = 26
	dsb.content_margin_right = 26
	dsb.content_margin_top = 22
	dsb.content_margin_bottom = 22
	_detail_host.add_theme_stylebox_override("panel", dsb)
	main.add_child(_detail_host)

	# Grand Tour Header & Footer
	header = GtUI.HeaderBar.new("JOURNEYS", true, false)
	header.action_requested.connect(func(act: String):
		if act == "back":
			back_requested.emit())
	add_child(header)

	footer = GtUI.FooterBar.new("START JOURNEY", "CHOOSE AN ENDURANCE JOURNEY TO BEGIN OR RESUME", false)
	footer.hint_pressed.connect(func(id: String):
		if id == "back":
			back_requested.emit()
		elif id == "select":
			_launch_selected())
	add_child(footer)
	footer.set_hints([
		["ENTER", "START / RESUME", "select"],
		["ESC", "BACK TO HOME", "back"],
	])


func refresh() -> void:
	if header != null:
		header.refresh_status()
	_journeys = ChallengeLib.journeys()
	_selected_idx = clampi(_selected_idx, 0, maxi(0, _journeys.size() - 1))
	_rebuild_list()
	_rebuild_detail()


func _load_journey_map(jdir: String, info: Dictionary) -> Texture2D:
	var key := jdir
	if _map_tex_cache.has(key):
		return _map_tex_cache[key]
	var mf := ""
	var mm = info.get("map", {})
	if mm is Dictionary and str(mm.get("file", "")) != "":
		mf = jdir.path_join(str(mm["file"]))
	elif FileAccess.file_exists(jdir.path_join("journey_map.png")):
		mf = jdir.path_join("journey_map.png")
	if mf != "" and FileAccess.file_exists(mf):
		var img := Image.new()
		if img.load_png_from_buffer(FileAccess.get_file_as_bytes(mf)) == OK:
			var tex := ImageTexture.create_from_image(img)
			_map_tex_cache[key] = tex
			return tex
	return GtUI.tex("go_ride_bg.jpg")


func _rebuild_list() -> void:
	for c in _list_box.get_children():
		c.queue_free()
	if _journeys.is_empty():
		var empty := Label.new()
		empty.text = "No journeys found in worlds folder."
		empty.add_theme_font_size_override("font_size", 16)
		empty.add_theme_color_override("font_color", Color("9ab0c7"))
		_list_box.add_child(empty)
		return

	var imp := HudKit.imperial()
	var unit := 1609.344 if imp else 1000.0
	var un := "mi" if imp else "km"

	for i in _journeys.size():
		var jy: Dictionary = _journeys[i]
		var info: Dictionary = jy["info"]
		var id := str(jy["id"])
		var total := maxf(float(info.get("total", 0.0)), 1.0)
		var p := ChallengeLib.progress(id)
		var d := clampf(float(p.get("d", 0.0)), 0.0, total)
		var pct := int(floor(d / total * 100.0))
		var done := bool(p.get("done", false))
		var sel := i == _selected_idx

		var btn := Button.new()
		btn.custom_minimum_size = Vector2(0, 96)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.16, 0.24, 0.35, 0.96) if sel else Color(0.11, 0.16, 0.24, 0.85)
		sb.border_color = Color("f7b538") if sel else Color(0.38, 0.50, 0.64, 0.55)
		sb.set_border_width_all(3 if sel else 1)
		sb.set_corner_radius_all(6)
		sb.content_margin_left = 14
		sb.content_margin_right = 14
		sb.content_margin_top = 10
		sb.content_margin_bottom = 10
		for st_name in ["normal", "hover", "pressed", "focus"]:
			btn.add_theme_stylebox_override(st_name, sb)

		var vb := VBoxContainer.new()
		vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		vb.offset_left = 14
		vb.offset_right = -14
		vb.offset_top = 10
		vb.offset_bottom = -10
		vb.add_theme_constant_override("separation", 4)
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(vb)

		var top_r := HBoxContainer.new()
		top_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(top_r)
		var nm := Label.new()
		nm.text = str(info.get("name", id)).to_upper()
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.add_theme_font_override("font", HudKit.num())
		nm.add_theme_font_size_override("font_size", 24)
		nm.add_theme_color_override("font_color", Color("ffd66b") if sel else Color.WHITE)
		nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_r.add_child(nm)

		var pct_l := Label.new()
		pct_l.text = "COMPLETE" if done else ("%d%%" % pct)
		pct_l.add_theme_font_override("font", HudKit.bold())
		pct_l.add_theme_font_size_override("font_size", 14)
		pct_l.add_theme_color_override("font_color", Color("34c77b") if done else Color("ffd66b"))
		pct_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_r.add_child(pct_l)

		var route_l := Label.new()
		var from_s := str(info.get("from", ""))
		var to_s := str(info.get("to", ""))
		var meta := "%s -> %s  ·  %.0f %s" % [from_s, to_s, total / unit, un] if (from_s != "" and to_s != "") else ("%.1f %s" % [total / unit, un])
		route_l.text = meta.to_upper()
		route_l.add_theme_font_override("font", HudKit.lbl())
		route_l.add_theme_font_size_override("font_size", 12)
		route_l.add_theme_color_override("font_color", Color("b2c6da"))
		route_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(route_l)

		var pb := ProgressBar.new()
		pb.max_value = 100.0
		pb.value = float(pct)
		pb.show_percentage = false
		pb.custom_minimum_size = Vector2(0, 8)
		pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(pb)

		var idx := i
		btn.pressed.connect(func():
			_selected_idx = idx
			_rebuild_list()
			_rebuild_detail())
		_list_box.add_child(btn)


func _rebuild_detail() -> void:
	for c in _detail_host.get_children():
		c.queue_free()
	if _journeys.is_empty():
		var empty := Label.new()
		empty.text = "NO JOURNEYS INSTALLED YET"
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		empty.add_theme_font_override("font", HudKit.num())
		empty.add_theme_font_size_override("font_size", 32)
		empty.add_theme_color_override("font_color", Color("9ab0c7"))
		_detail_host.add_child(empty)
		return

	var jy: Dictionary = _journeys[_selected_idx]
	var info: Dictionary = jy["info"]
	var id := str(jy["id"])
	var jdir := str(jy["dir"])
	var total := maxf(float(info.get("total", 0.0)), 1.0)
	var p := ChallengeLib.progress(id)
	var d := clampf(float(p.get("d", 0.0)), 0.0, total)
	var done := bool(p.get("done", false))
	var at_end := d >= total - ChallengeLib.END_MARGIN
	var pct := d / total * 100.0
	var imp := HudKit.imperial()
	var unit := 1609.344 if imp else 1000.0
	var un := "MI" if imp else "KM"
	var ascent := float(info.get("ascent", 0.0))
	var asc_s := ("+%d FT" % int(round(ascent * 3.28084))) if imp else ("+%d M" % int(round(ascent)))
	var secs: Array = info.get("sections", [])

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	_detail_host.add_child(v)

	# Header Row: Badge + Title + From/To
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	v.add_child(top)

	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 2)
	top.add_child(tv)

	var tag := Label.new()
	tag.text = ("EPIC JOURNEY · COMPLETE" if done else "EPIC JOURNEY · %d SEAMLESS SECTIONS" % secs.size())
	tag.add_theme_font_override("font", HudKit.bold())
	tag.add_theme_font_size_override("font_size", 13)
	tag.add_theme_color_override("font_color", Color("34c77b") if done else Color("ffd66b"))
	tv.add_child(tag)

	var title := Label.new()
	title.text = str(info.get("name", id)).to_upper()
	title.add_theme_font_override("font", HudKit.num())
	title.add_theme_font_size_override("font_size", 46)
	title.add_theme_color_override("font_color", Color.WHITE)
	tv.add_child(title)

	var from_s := str(info.get("from", ""))
	var to_s := str(info.get("to", ""))
	if from_s != "" and to_s != "":
		var sub := Label.new()
		sub.text = "%s  →  %s   ·   ONE CONTINUOUS ROAD" % [from_s.to_upper(), to_s.to_upper()]
		sub.add_theme_font_override("font", HudKit.bold())
		sub.add_theme_font_size_override("font_size", 16)
		sub.add_theme_color_override("font_color", Color("b8cde0"))
		tv.add_child(sub)

	# Full Route Map Preview
	var map_frame := PanelContainer.new()
	map_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_frame.custom_minimum_size = Vector2(0, 310)
	var msb := StyleBoxFlat.new()
	msb.bg_color = Color("0c131d")
	msb.border_color = Color(0.45, 0.60, 0.76, 0.7)
	msb.set_border_width_all(2)
	msb.set_corner_radius_all(6)
	msb.content_margin_left = 0
	msb.content_margin_right = 0
	msb.content_margin_top = 0
	msb.content_margin_bottom = 0
	map_frame.add_theme_stylebox_override("panel", msb)
	map_frame.clip_contents = true
	v.add_child(map_frame)

	var map_view := JourneyMap.new()
	map_view.map_tex = _load_journey_map(jdir, info)
	var mm = info.get("map", {})
	if mm is Dictionary and mm.has("x0") and mm.has("x1"):
		map_view.map_bounds = Rect2(float(mm["x0"]), float(mm["z0"]), float(mm["x1"]) - float(mm["x0"]), float(mm["z1"]) - float(mm["z0"]))
	map_view.line_pts = info.get("line", [])
	map_view.profile = info.get("profile", [])
	map_view.total_m = total
	map_view.ridden_m = d
	map_view.from_lbl = from_s
	map_view.to_lbl = to_s
	map_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	map_frame.add_child(map_view)

	# Full Elevation Profile Strip
	var prof_box := JourneyProfile.new()
	prof_box.profile = info.get("profile", [])
	prof_box.total_m = total
	prof_box.ridden_m = d
	prof_box.custom_minimum_size = Vector2(0, 128)
	v.add_child(prof_box)

	# 4 KPI Stat Chips
	var kpi_row := HBoxContainer.new()
	kpi_row.add_theme_constant_override("separation", 12)
	v.add_child(kpi_row)
	var status_val := "%.1f / %.1f %s" % [d / unit, total / unit, un]
	for spec in [
		["TOTAL DISTANCE", "%.1f %s" % [total / unit, un], Color.WHITE],
		["TOTAL CLIMBING", asc_s, Color("ffd66b")],
		["PROGRESS", "%d%% (%s)" % [int(floor(pct)), status_val], Color("34c77b") if done else Color("7ed6ff")],
		["SECTIONS", "%d CONTINUOUS" % secs.size(), Color.WHITE],
	]:
		var kp := PanelContainer.new()
		kp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ksb := StyleBoxFlat.new()
		ksb.bg_color = Color(0.11, 0.17, 0.26, 0.90)
		ksb.border_color = Color(0.32, 0.44, 0.58, 0.55)
		ksb.set_border_width_all(1)
		ksb.set_corner_radius_all(6)
		ksb.content_margin_left = 14
		ksb.content_margin_right = 14
		ksb.content_margin_top = 8
		ksb.content_margin_bottom = 8
		kp.add_theme_stylebox_override("panel", ksb)
		var kv := VBoxContainer.new()
		kv.add_theme_constant_override("separation", 2)
		kp.add_child(kv)
		var kl := Label.new()
		kl.text = str(spec[0])
		kl.add_theme_font_override("font", HudKit.lbl())
		kl.add_theme_font_size_override("font_size", 11)
		kl.add_theme_color_override("font_color", Color("8ea6be"))
		kv.add_child(kl)
		var kval := Label.new()
		kval.text = str(spec[1])
		kval.add_theme_font_override("font", HudKit.num())
		kval.add_theme_font_size_override("font_size", 24)
		kval.add_theme_color_override("font_color", spec[2])
		kv.add_child(kval)
		kpi_row.add_child(kp)

	# Bottom CTA Row: START / RESUME + optional START OVER
	var cta_row := HBoxContainer.new()
	cta_row.add_theme_constant_override("separation", 14)
	v.add_child(cta_row)

	var go := Button.new()
	go.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	go.custom_minimum_size = Vector2(0, 62)
	go.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if d <= 0.0:
		go.text = "START JOURNEY  (FROM %s)" % (from_s.to_upper() if from_s != "" else "START")
	elif at_end:
		go.text = "RIDE AGAIN  (FROM %s)" % (from_s.to_upper() if from_s != "" else "START")
	else:
		go.text = "RESUME JOURNEY  (AT %.1f %s)" % [d / unit, un]
	GtUI.style_pill_button(go, true, 24)
	go.pressed.connect(func():
		if at_end:
			ChallengeLib.start_over(id)
		start_journey_requested.emit(jy, 0.0 if at_end else d))
	cta_row.add_child(go)
	focus_first = go

	if d > 0.0 and not at_end:
		var over := Button.new()
		over.text = "START OVER"
		over.custom_minimum_size = Vector2(220, 62)
		over.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		GtUI.style_pill_button(over, false, 20)
		over.pressed.connect(func():
			if not over.has_meta("armed"):
				over.set_meta("armed", true)
				over.text = "CONFIRM RESET?"
				for k in ["font_color", "font_hover_color", "font_pressed_color"]:
					over.add_theme_color_override(k, Color("ff786b"))
				return
			ChallengeLib.start_over(id)
			refresh())
		cta_row.add_child(over)

	if footer != null:
		footer.set_prompt("START JOURNEY" if d <= 0.0 else "RESUME JOURNEY",
			"%s · %.1f %s" % [str(info.get("name", id)).to_upper(), total / unit, un])


func _launch_selected() -> void:
	if _journeys.is_empty():
		return
	var jy: Dictionary = _journeys[_selected_idx]
	var info: Dictionary = jy["info"]
	var id := str(jy["id"])
	var total := maxf(float(info.get("total", 0.0)), 1.0)
	var p := ChallengeLib.progress(id)
	var d := clampf(float(p.get("d", 0.0)), 0.0, total)
	var at_end := d >= total - ChallengeLib.END_MARGIN
	if at_end:
		ChallengeLib.start_over(id)
	start_journey_requested.emit(jy, 0.0 if at_end else d)
