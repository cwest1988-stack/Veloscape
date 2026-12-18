extends RefCounted
## Shared visual theme, header/footer chrome, card frames, and custom-drawn
## cycling widgets for Veloscape's Grand Tour menu suite.
## Use with preload("res://scripts/gt_ui.gd") (no class_name).

const Profile := preload("res://scripts/progression_profile.gd")
const Badges := preload("res://scripts/badges.gd")

const NAVY_DEEP := Color("0f1824")
const NAVY_BAR := Color("162232")
const NAVY_MID := Color("1e2e42")
const NAVY_CARD := Color("25384d")
const NAVY_CARD_HOV := Color("2f4660")
const NAVY_INSET := Color("131e2c")
const STEEL_BORDER := Color("6c86a3")
const STEEL_DIM := Color("3b5169")
const GOLD := Color("f7b538")
const GOLD_BRIGHT := Color("ffd66b")
const GOLD_DEEP := Color("b0731a")
const GOLD_GLOW := Color(1.0, 0.72, 0.18, 0.36)
const TEXT := Color("f3f7fc")
const MUTED := Color("a9bdd1")
const GOOD := Color("43d17a")
const UCI := [
	Color("0085C7"),
	Color("E52521"),
	Color("11161D"),
	Color("F4C300"),
	Color("009F3D"),
]

static var _tex_cache := {}


static func tex(filename: String) -> Texture2D:
	if _tex_cache.has(filename):
		return _tex_cache[filename]
	var res_path := "res://assets/ui/gt_menu/" + filename
	var loaded: Texture2D = null
	if ResourceLoader.exists(res_path):
		var r = load(res_path)
		if r is Texture2D:
			loaded = r
	if loaded == null:
		var abs_path := ProjectSettings.globalize_path(res_path)
		if FileAccess.file_exists(abs_path):
			var img := Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				img.generate_mipmaps()
				loaded = ImageTexture.create_from_image(img)
	_tex_cache[filename] = loaded
	return loaded


static func format_commas(value: int) -> String:
	var neg := value < 0
	var s := str(absi(value))
	var out := ""
	var n := s.length()
	for i in n:
		if i > 0 and (n - i) % 3 == 0:
			out += ","
		out += s[i]
	return ("-" + out) if neg else out


static func profile_summary() -> Dictionary:
	var p := Profile.load_profile()
	var rides: Array = p.get("rides", [])
	var days := {}
	var total_km := 0.0
	for r in rides:
		if r is Dictionary:
			days[str(r.get("date", "")).left(10)] = true
			total_km += float(r.get("distance", 0.0)) / 1000.0
	var day_num := maxi(1, maxi(days.size(), rides.size()) + (0 if rides.size() > 0 else 0))
	var badges := Badges.load_all().size()
	var lifetime := float(p.get("lifetime_coins", 0.0))
	var score := rides.size() * 10 + badges * 25 + int(total_km * 0.5) + int(lifetime * 0.05)
	var lic := "CAT-5"
	if score >= 500:
		lic = "PRO"
	elif score >= 280:
		lic = "CAT-1"
	elif score >= 140:
		lic = "CAT-2"
	elif score >= 60:
		lic = "CAT-3"
	elif score >= 20:
		lic = "CAT-4"
	var bike_name := "Basic Steel Bike"
	var eq_bike: String = str((p.get("loadout", {}) as Dictionary).get("bike", "basic"))
	for item in Profile.catalog():
		if str(item.get("id", "")) == eq_bike:
			bike_name = str(item.get("name", bike_name))
			break
	return {
		"day": day_num,
		"credits": int(round(float(p.get("balance", 0.0)))),
		"license": lic,
		"badges": badges,
		"rides": rides.size(),
		"bike_name": bike_name,
	}


static func card_style(active := false, radius := 10, fill := NAVY_CARD) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(radius)
	sb.border_color = GOLD_BRIGHT if active else STEEL_BORDER
	sb.set_border_width_all(3 if active else 2)
	sb.shadow_color = GOLD_GLOW if active else Color(0, 0, 0, 0.55)
	sb.shadow_size = 14 if active else 8
	sb.shadow_offset = Vector2(0, 2 if active else 4)
	return sb


static func panel_style(fill := Color(0.09, 0.14, 0.21, 0.90), radius := 10, border := STEEL_BORDER) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 4)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 14
	sb.content_margin_bottom = 14
	return sb


static func pill_style(fill: Color, border: Color, border_w := 2, radius := 6, pad_x := 14, pad_y := 6) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func style_pill_button(btn: Button, primary := false, font_size := 17) -> void:
	btn.add_theme_font_override("font", HudKit.num())
	btn.add_theme_font_size_override("font_size", font_size)
	var norm: StyleBoxFlat
	var hov: StyleBoxFlat
	var prs: StyleBoxFlat
	if primary:
		norm = pill_style(Color("c9851e"), GOLD_BRIGHT, 2, 6, 18, 6)
		norm.shadow_color = GOLD_GLOW
		norm.shadow_size = 8
		hov = pill_style(Color("e39b28"), Color.WHITE, 2, 6, 18, 6)
		hov.shadow_color = GOLD_GLOW
		hov.shadow_size = 10
		prs = pill_style(Color("a66b14"), GOLD_BRIGHT, 2, 6, 18, 6)
	else:
		norm = pill_style(Color(0.11, 0.17, 0.25, 0.94), STEEL_BORDER, 2, 6, 14, 6)
		hov = pill_style(Color(0.18, 0.27, 0.38, 0.98), GOLD_BRIGHT, 2, 6, 14, 6)
		prs = pill_style(Color(0.08, 0.12, 0.18, 0.98), GOLD, 2, 6, 14, 6)
	var dis := pill_style(Color(0.09, 0.13, 0.19, 0.55), Color(0.4, 0.5, 0.6, 0.35), 1, 6, 14, 6)
	var foc := pill_style(Color(0, 0, 0, 0), GOLD_BRIGHT, 3, 7, 14, 6)
	btn.add_theme_stylebox_override("normal", norm)
	btn.add_theme_stylebox_override("hover", hov)
	btn.add_theme_stylebox_override("pressed", prs)
	btn.add_theme_stylebox_override("hover_pressed", prs)
	btn.add_theme_stylebox_override("disabled", dis)
	btn.add_theme_stylebox_override("focus", foc)
	var fc := Color("121923") if primary else TEXT
	for k in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		btn.add_theme_color_override(k, fc if primary else Color.WHITE)
	btn.add_theme_color_override("font_disabled_color", Color(0.7, 0.76, 0.82, 0.45))


## Full-bleed illustrated backdrop with optional top/bottom dark vignette for text contrast.
class Backdrop extends Control:
	var image_file := ""
	var bottom_shade := 0.52
	var top_shade := 0.24
	var tint := Color.WHITE
	var _tr: TextureRect

	func _init(file := "", bot := 0.52, top := 0.24, col := Color.WHITE) -> void:
		image_file = file
		bottom_shade = bot
		top_shade = top
		tint = col
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		_tr = TextureRect.new()
		_tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_tr.modulate = tint
		_tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_tr.texture = preload("res://scripts/gt_ui.gd").tex(image_file)
		add_child(_tr)
		if top_shade > 0.01 or bottom_shade > 0.01:
			var vig := TextureRect.new()
			vig.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			vig.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			vig.stretch_mode = TextureRect.STRETCH_SCALE
			vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var grad := Gradient.new()
			grad.offsets = PackedFloat32Array([0.0, 0.14, 0.62, 0.84, 1.0])
			grad.colors = PackedColorArray([
				Color(0.05, 0.08, 0.13, top_shade),
				Color(0.05, 0.08, 0.13, 0.0),
				Color(0.05, 0.08, 0.13, 0.0),
				Color(0.05, 0.09, 0.15, bottom_shade * 0.68),
				Color(0.05, 0.09, 0.15, bottom_shade),
			])
			var gt := GradientTexture2D.new()
			gt.gradient = grad
			gt.width = 4
			gt.height = 256
			gt.fill_from = Vector2(0.5, 0.0)
			gt.fill_to = Vector2(0.5, 1.0)
			vig.texture = gt
			add_child(vig)

	func set_image(file: String) -> void:
		image_file = file
		if _tr != null:
			_tr.texture = preload("res://scripts/gt_ui.gd").tex(file)


## Top Grand Tour header: UCI-striped VELOSCAPE emblem, slanted page tab, status capsule,
## and compact utility / back buttons.
class HeaderBar extends Control:
	signal action_requested(action: String)

	var page_tab := ""
	var show_back := false
	var show_home_tools := false

	var _day_txt := "DAY 001"
	var _cr_txt := "CR: 0"
	var _lic_txt := "LICENSE: CAT-5"
	var _right_box: HBoxContainer
	var _dev_btn: Button
	var _status_pill: PanelContainer
	var _status_lbl: Label

	func _init(tab := "", back := false, home_tools := false) -> void:
		page_tab = tab
		show_back = back
		show_home_tools = home_tools
		anchor_left = 0.0
		anchor_right = 1.0
		anchor_top = 0.0
		anchor_bottom = 0.0
		offset_left = 0.0
		offset_top = 0.0
		offset_right = 0.0
		offset_bottom = 112.0
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		_right_box = HBoxContainer.new()
		_right_box.alignment = BoxContainer.ALIGNMENT_END
		_right_box.add_theme_constant_override("separation", 10)
		_right_box.anchor_left = 1.0
		_right_box.anchor_right = 1.0
		_right_box.anchor_top = 0.0
		_right_box.anchor_bottom = 0.0
		_right_box.offset_left = -1060.0
		_right_box.offset_top = 8.0
		_right_box.offset_right = -24.0
		_right_box.offset_bottom = 48.0
		_right_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_right_box)

		if show_home_tools:
			for spec in [
				["SHOPS", "shops"],
				["DEVICES", "devices"],
				["SETTINGS", "settings"],
				["QUIT", "quit"],
			]:
				var b := Button.new()
				b.text = str(spec[0])
				b.custom_minimum_size = Vector2(0, 34)
				preload("res://scripts/gt_ui.gd").style_pill_button(b, false, 16)
				var act := str(spec[1])
				b.pressed.connect(func(): action_requested.emit(act))
				_right_box.add_child(b)
				if act == "devices":
					_dev_btn = b
		elif show_back:
			var back_btn := Button.new()
			back_btn.text = "<  HOME"
			back_btn.custom_minimum_size = Vector2(104, 34)
			preload("res://scripts/gt_ui.gd").style_pill_button(back_btn, false, 17)
			back_btn.pressed.connect(func(): action_requested.emit("back"))
			_right_box.add_child(back_btn)

		_status_pill = PanelContainer.new()
		_status_pill.custom_minimum_size = Vector2(360, 36)
		var psb := preload("res://scripts/gt_ui.gd").pill_style(
			Color("132030"), preload("res://scripts/gt_ui.gd").STEEL_BORDER, 2, 7, 16, 4)
		_status_pill.add_theme_stylebox_override("panel", psb)
		_right_box.add_child(_status_pill)

		_status_lbl = Label.new()
		_status_lbl.add_theme_font_override("font", HudKit.num())
		_status_lbl.add_theme_font_size_override("font_size", 21)
		_status_lbl.add_theme_color_override("font_color", Color("f4f8fc"))
		_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_status_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_status_pill.add_child(_status_lbl)

		if is_visible_in_tree():
			refresh_status()

	func refresh_status() -> void:
		var gt := preload("res://scripts/gt_ui.gd")
		var s: Dictionary = gt.profile_summary()
		_day_txt = "DAY %03d" % int(s["day"])
		_cr_txt = "CR: %s" % gt.format_commas(int(s["credits"]))
		_lic_txt = "LICENSE: %s" % str(s["license"])
		if _status_lbl != null:
			_status_lbl.text = "%s   |   %s   |   %s" % [_day_txt, _cr_txt, _lic_txt]
		if _dev_btn != null:
			var any_ok := false
			for role in ["trainer", "power", "hr", "controller", "controller2"]:
				var st = Devices.status.get(role)
				if st != null and str(st.get("state", "")) == "connected":
					any_ok = true
			_dev_btn.text = "● DEVICES" if any_ok else "DEVICES"
			_dev_btn.add_theme_color_override("font_color", gt.GOOD if any_ok else Color.WHITE)
		queue_redraw()

	func _draw() -> void:
		var gt := preload("res://scripts/gt_ui.gd")
		var w := size.x
		# Top full-width dark navy strip
		draw_rect(Rect2(0, 0, w, 52), gt.NAVY_BAR)
		draw_line(Vector2(0, 52), Vector2(w, 52), gt.STEEL_BORDER, 2.0)

		# Optional slanted page tab (drawn behind/beside logo shield)
		if page_tab != "":
			var tab_x0 := 284.0
			var tab_font := HudKit.num()
			var tw := tab_font.get_string_size(page_tab.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x
			var tab_w := maxf(184.0, tw + 74.0)
			var tab_poly := PackedVector2Array([
				Vector2(tab_x0, 26),
				Vector2(tab_x0 + tab_w, 26),
				Vector2(tab_x0 + tab_w - 28.0, 74),
				Vector2(tab_x0 - 22.0, 74),
			])
			draw_colored_polygon(tab_poly, Color("203247"))
			var tab_out := tab_poly.duplicate()
			tab_out.append(tab_poly[0])
			draw_polyline(tab_out, gt.STEEL_BORDER, 2.0, true)
			draw_string(tab_font, Vector2(tab_x0 + 26.0, 61.0), page_tab.to_upper(),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Color.WHITE)

		# Left chamfered VELOSCAPE logo shield
		var shield := PackedVector2Array([
			Vector2(0, 0),
			Vector2(306, 0),
			Vector2(268, 102),
			Vector2(0, 102),
		])
		draw_colored_polygon(shield, Color("142030"))
		draw_polyline(PackedVector2Array([Vector2(0, 102), Vector2(268, 102), Vector2(306, 0)]), gt.STEEL_BORDER, 2.5, true)

		# UCI 5-band rainbow stripes on the far left
		for i in 5:
			draw_rect(Rect2(0, 12 + i * 11, 78, 11), gt.UCI[i])

		# Bold VELOSCAPE stacked wordmark + drawn road bike icon
		var nfont := HudKit.num()
		draw_string(nfont, Vector2(86, 46), "VELO", HORIZONTAL_ALIGNMENT_LEFT, -1, 42, Color.WHITE)
		_draw_mini_bike(Vector2(214, 34))
		draw_string(nfont, Vector2(86, 78), "SCAPE", HORIZONTAL_ALIGNMENT_LEFT, -1, 40, Color.WHITE)
		draw_string(HudKit.lbl(), Vector2(24, 96), "GRAND TOUR CYCLING", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("dce7f2"))

	func _draw_mini_bike(c: Vector2) -> void:
		var col := Color("e6eef7")
		var rw := c + Vector2(-14, 4)
		var fw := c + Vector2(14, 4)
		draw_arc(rw, 7.5, 0, TAU, 18, col, 1.8, true)
		draw_arc(fw, 7.5, 0, TAU, 18, col, 1.8, true)
		var bb := c + Vector2(-1, 4)
		var st := c + Vector2(-6, -7)
		var ht := c + Vector2(10, -8)
		draw_line(rw, bb, col, 1.8, true)
		draw_line(rw, st, col, 1.8, true)
		draw_line(bb, st, col, 1.8, true)
		draw_line(st, ht, col, 1.8, true)
		draw_line(bb, ht, col, 1.8, true)
		draw_line(ht, fw, col, 1.8, true)
		draw_line(st + Vector2(-4, -2), st + Vector2(3, -2), col, 2.0, true)
		draw_line(ht, ht + Vector2(5, 0), col, 1.8, true)


## Bottom Grand Tour footer bar with gold primary prompt/CTA and clickable action hints.
class FooterBar extends Control:
	signal primary_pressed
	signal hint_pressed(id: String)

	var primary_text := "SELECT DESTINATION"
	var subtitle_text := "CHOOSE A LOCATION TO VISIT"
	var primary_clickable := false
	var _primary_btn: Button
	var _title_lbl: Label
	var _sub_lbl: Label
	var _hints_box: HBoxContainer

	func _init(p_title := "SELECT DESTINATION", p_sub := "CHOOSE A LOCATION TO VISIT", clickable := false) -> void:
		primary_text = p_title
		subtitle_text = p_sub
		primary_clickable = clickable
		anchor_left = 0.0
		anchor_right = 1.0
		anchor_top = 1.0
		anchor_bottom = 1.0
		offset_left = 0.0
		offset_top = -48.0
		offset_right = 0.0
		offset_bottom = 0.0

	func _ready() -> void:
		var gt := preload("res://scripts/gt_ui.gd")
		var left := HBoxContainer.new()
		left.add_theme_constant_override("separation", 12)
		left.alignment = BoxContainer.ALIGNMENT_BEGIN
		left.anchor_left = 0.0
		left.anchor_right = 0.65
		left.anchor_top = 0.0
		left.anchor_bottom = 1.0
		left.offset_left = 22.0
		left.offset_top = 6.0
		left.offset_bottom = -6.0
		add_child(left)

		if primary_clickable:
			_primary_btn = Button.new()
			_primary_btn.text = primary_text
			_primary_btn.custom_minimum_size = Vector2(142, 34)
			gt.style_pill_button(_primary_btn, true, 18)
			_primary_btn.pressed.connect(func(): primary_pressed.emit())
			left.add_child(_primary_btn)
		else:
			_title_lbl = Label.new()
			_title_lbl.text = primary_text + ":"
			_title_lbl.add_theme_font_override("font", HudKit.num())
			_title_lbl.add_theme_font_size_override("font_size", 22)
			_title_lbl.add_theme_color_override("font_color", gt.GOLD_BRIGHT)
			_title_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			left.add_child(_title_lbl)

		_sub_lbl = Label.new()
		_sub_lbl.text = subtitle_text
		_sub_lbl.add_theme_font_override("font", HudKit.num())
		_sub_lbl.add_theme_font_size_override("font_size", 21)
		_sub_lbl.add_theme_color_override("font_color", Color("e4edf7"))
		_sub_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		left.add_child(_sub_lbl)

		_hints_box = HBoxContainer.new()
		_hints_box.alignment = BoxContainer.ALIGNMENT_END
		_hints_box.add_theme_constant_override("separation", 16)
		_hints_box.anchor_left = 0.55
		_hints_box.anchor_right = 1.0
		_hints_box.anchor_top = 0.0
		_hints_box.anchor_bottom = 1.0
		_hints_box.offset_right = -22.0
		_hints_box.offset_top = 6.0
		_hints_box.offset_bottom = -6.0
		add_child(_hints_box)

	func set_prompt(p_title: String, p_sub: String) -> void:
		primary_text = p_title
		subtitle_text = p_sub
		if _primary_btn != null:
			_primary_btn.text = p_title
		if _title_lbl != null:
			_title_lbl.text = p_title + ":"
		if _sub_lbl != null:
			_sub_lbl.text = p_sub

	func set_primary_disabled(dis: bool) -> void:
		if _primary_btn != null:
			_primary_btn.disabled = dis

	## hints: Array of [badge_key, label_text, action_id]
	func set_hints(hints: Array) -> void:
		if _hints_box == null:
			return
		for c in _hints_box.get_children():
			c.queue_free()
		var gt := preload("res://scripts/gt_ui.gd")
		for h in hints:
			var btn := Button.new()
			btn.text = "[%s]  %s" % [str(h[0]), str(h[1])]
			btn.flat = true
			btn.add_theme_font_override("font", HudKit.num())
			btn.add_theme_font_size_override("font_size", 18)
			btn.add_theme_color_override("font_color", Color("dce7f5"))
			btn.add_theme_color_override("font_hover_color", gt.GOLD_BRIGHT)
			btn.add_theme_color_override("font_pressed_color", gt.GOLD)
			btn.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
			btn.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
			btn.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
			btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
			var act := str(h[2])
			btn.pressed.connect(func(): hint_pressed.emit(act))
			_hints_box.add_child(btn)

	func _draw() -> void:
		var gt := preload("res://scripts/gt_ui.gd")
		draw_rect(Rect2(Vector2.ZERO, size), gt.NAVY_BAR)
		draw_line(Vector2(0, 0), Vector2(size.x, 0), gt.STEEL_BORDER, 2.0)


## Illustrated 8-point N/E/S/W compass rose for the Go Ride map backdrop.
class CompassRose extends Control:
	func _init() -> void:
		custom_minimum_size = Vector2(92, 92)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.34
		draw_circle(c, r * 0.82, Color(0.10, 0.16, 0.24, 0.58))
		draw_arc(c, r * 0.82, 0, TAU, 36, Color("dce4ec"), 2.0, true)
		# Minor diagonals
		for ang in [PI * 0.25, PI * 0.75, PI * 1.25, PI * 1.75]:
			var dir := Vector2(cos(ang), sin(ang))
			var side := Vector2(-dir.y, dir.x)
			draw_colored_polygon(PackedVector2Array([c, c + dir * r * 0.76, c + side * 4.5]), Color("9eb2c7"))
			draw_colored_polygon(PackedVector2Array([c, c + dir * r * 0.76, c - side * 4.5]), Color("4f647a"))
		# Cardinal points
		for i in 4:
			var ang := -PI * 0.5 + i * PI * 0.5
			var dir := Vector2(cos(ang), sin(ang))
			var side := Vector2(-dir.y, dir.x)
			var col_hi := Color("e85c4a") if i == 0 else Color("eef4fa")
			var col_lo := Color("a3392c") if i == 0 else Color("687f96")
			draw_colored_polygon(PackedVector2Array([c, c + dir * r * 1.15, c + side * 6.5]), col_hi)
			draw_colored_polygon(PackedVector2Array([c, c + dir * r * 1.15, c - side * 6.5]), col_lo)
		draw_circle(c, 4.0, Color("f7b538"))
		var f := HudKit.bold()
		draw_string(f, c + Vector2(-5, -r * 1.15 - 4), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("131e2c"))
		draw_string(f, c + Vector2(-4, r * 1.15 + 13), "S", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("131e2c"))
		draw_string(f, c + Vector2(r * 1.15 + 4, 4), "E", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("131e2c"))
		draw_string(f, c + Vector2(-r * 1.15 - 15, 4), "W", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("131e2c"))


## Compact gold elevation sparkline matching the Go Ride cards in Ref 1.
class RouteSparkline extends Control:
	var samples := PackedFloat32Array()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_samples(vals: PackedFloat32Array) -> void:
		samples = vals
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color("162435"))
		draw_rect(Rect2(Vector2.ZERO, size), Color("4f6a86"), false, 1.5)
		# Subtle coordinate grid
		for i in range(1, 4):
			var gy := size.y * float(i) / 4.0
			draw_line(Vector2(1, gy), Vector2(size.x - 1, gy), Color(1, 1, 1, 0.08), 1.0)
		for j in range(1, 6):
			var gx := size.x * float(j) / 6.0
			draw_line(Vector2(gx, 1), Vector2(gx, size.y - 1), Color(1, 1, 1, 0.06), 1.0)
		if samples.size() < 2:
			# Flat dashed baseline fallback
			draw_line(Vector2(4, size.y * 0.72), Vector2(size.x - 4, size.y * 0.72), Color("f7b538"), 2.0, true)
			return
		var lo := INF
		var hi := -INF
		for v in samples:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		var span := maxf(hi - lo, 25.0)
		var pts := PackedVector2Array()
		var fill := PackedVector2Array()
		var pad_x := 4.0
		var pad_y := 6.0
		var inner_w := maxf(size.x - pad_x * 2.0, 4.0)
		var inner_h := maxf(size.y - pad_y * 2.0, 4.0)
		for i in samples.size():
			var t := float(i) / float(samples.size() - 1)
			var norm := clampf((samples[i] - lo) / span, 0.0, 1.0)
			var p := Vector2(pad_x + t * inner_w, size.y - pad_y - norm * inner_h * 0.85 - inner_h * 0.06)
			pts.append(p)
			fill.append(p)
		fill.append(Vector2(pts[pts.size() - 1].x, size.y - 2.0))
		fill.append(Vector2(pts[0].x, size.y - 2.0))
		draw_colored_polygon(fill, Color(0.95, 0.72, 0.24, 0.24))
		draw_polyline(pts, Color("ffd15c"), 2.2, true)


## Large color-graded climb elevation chart matching the Go Climb cards in Ref 3.
class ClimbProfileGraph extends Control:
	var samples := PackedFloat32Array()
	var avg_pct := 6.0
	var max_pct := 12.0
	var alt_label := ""
	var tier := 0   # 0 = forest/green, 1 = ridge/amber, 2 = alpine/red

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func configure(vals: PackedFloat32Array, avg_g: float, max_g: float, alt_txt: String) -> void:
		samples = vals
		avg_pct = avg_g
		max_pct = max_g
		alt_label = alt_txt
		if avg_g >= 9.0:
			tier = 2
		elif avg_g >= 5.5:
			tier = 1
		else:
			tier = 0
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color("1c2c3e"))
		draw_rect(r, Color("5a7591"), false, 1.5)
		for i in range(1, 5):
			var gy := size.y * float(i) / 5.0
			draw_line(Vector2(1, gy), Vector2(size.x - 1, gy), Color(1, 1, 1, 0.09), 1.0)
		for j in range(1, 7):
			var gx := size.x * float(j) / 7.0
			draw_line(Vector2(gx, 1), Vector2(gx, size.y - 1), Color(1, 1, 1, 0.06), 1.0)

		var pts := PackedVector2Array()
		var n := samples.size()
		var pad_x := 6.0
		var pad_top := 16.0
		var pad_bot := 24.0
		var inner_w := maxf(size.x - pad_x * 2.0, 4.0)
		var inner_h := maxf(size.y - pad_top - pad_bot, 10.0)
		if n >= 2:
			var lo := INF
			var hi := -INF
			for v in samples:
				lo = minf(lo, v)
				hi = maxf(hi, v)
			var span := maxf(hi - lo, 20.0)
			for i in n:
				var t := float(i) / float(n - 1)
				var h_norm := clampf((samples[i] - lo) / span, 0.0, 1.0)
				pts.append(Vector2(pad_x + t * inner_w, size.y - pad_bot - h_norm * inner_h))
		else:
			# Synthesize a realistic stepped climb curve from avg/max gradient when GPX isn't built yet
			var steps := 24
			var seed_val := int(round(avg_pct * 37.0 + max_pct * 13.0))
			for i in steps:
				var t := float(i) / float(steps - 1)
				var wobble := sin(t * 14.0 + float(seed_val)) * 0.045 + cos(t * 23.0) * 0.025
				var curve := pow(t, 1.08) + wobble * sin(t * PI)
				pts.append(Vector2(pad_x + t * inner_w, size.y - pad_bot - clampf(curve, 0.03, 1.0) * inner_h))

		# Multi-band color-graded fill (green -> yellow -> orange -> red depending on local slope + tier)
		var base_y := size.y - pad_bot
		for i in range(1, pts.size()):
			var a := pts[i - 1]
			var b := pts[i]
			var t := float(i) / float(pts.size() - 1)
			var slope_rel := (a.y - b.y) / maxf(b.x - a.x, 1.0)
			var col := _grade_band_color(t, slope_rel)
			var col_bot := col.darkened(0.35)
			col_bot.a = 0.65
			draw_polygon(
				PackedVector2Array([a, b, Vector2(b.x, base_y), Vector2(a.x, base_y)]),
				PackedColorArray([col, col, col_bot, col_bot]))

		# Crisp bright outline along the profile ridge
		draw_polyline(pts, Color(0.08, 0.12, 0.18, 0.85), 4.2, true)
		draw_polyline(pts, Color("fff8e8"), 2.2, true)

		# Small summit emblem near top-right of the curve
		var peak := pts[pts.size() - 1]
		for p in pts:
			if p.y < peak.y:
				peak = p
		_draw_summit_icon(Vector2(clampf(peak.x - 16.0, 20.0, size.x - 24.0), maxf(14.0, peak.y - 6.0)))

		# Bottom strip with altitude / gain label
		draw_rect(Rect2(1, size.y - pad_bot, size.x - 2, pad_bot - 1), Color(0.08, 0.13, 0.20, 0.88))
		if alt_label != "":
			draw_string(HudKit.bold(), Vector2(8, size.y - 7), alt_label,
				HORIZONTAL_ALIGNMENT_RIGHT, size.x - 16.0, 14, Color("e6eff8"))

	func _grade_band_color(t: float, slope_rel: float) -> Color:
		var base := 0.14 if tier == 0 else (0.44 if tier == 1 else 0.72)
		var intensity := clampf(base + t * 0.28 + clampf(slope_rel * 0.16, -0.08, 0.16), 0.0, 1.0)
		if intensity < 0.38:
			return Color("5fb354").lerp(Color("d6c944"), intensity / 0.38)
		elif intensity < 0.70:
			return Color("e0bf3f").lerp(Color("ef8429"), (intensity - 0.38) / 0.32)
		else:
			return Color("ef8429").lerp(Color("d93b2b"), (intensity - 0.70) / 0.30)

	func _draw_summit_icon(pos: Vector2) -> void:
		if tier == 0:
			# Pine tree icon
			draw_colored_polygon(PackedVector2Array([pos + Vector2(0, -10), pos + Vector2(6, 2), pos + Vector2(-6, 2)]), Color("3b7a48"))
			draw_rect(Rect2(pos + Vector2(-1.5, 2), Vector2(3, 4)), Color("6b4b32"))
		elif tier == 1:
			# Rocky ridge icon
			draw_colored_polygon(PackedVector2Array([pos + Vector2(-10, 4), pos + Vector2(-2, -8), pos + Vector2(4, -2), pos + Vector2(10, 4)]), Color("b88b5a"))
		else:
			# Snow-capped alpine peak icon
			draw_colored_polygon(PackedVector2Array([pos + Vector2(-11, 5), pos + Vector2(0, -10), pos + Vector2(11, 5)]), Color("6e859c"))
			draw_colored_polygon(PackedVector2Array([pos + Vector2(-5, -3), pos + Vector2(0, -10), pos + Vector2(5, -3), pos + Vector2(1, -1)]), Color("f4f8fc"))
