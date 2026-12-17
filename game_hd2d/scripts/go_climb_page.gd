extends Control
## GO CLIMB page: full-bleed alpine sunset switchback backdrop, region & source
## filter bar, summit badge tracker, and an expansive 5x3 climb card grid (15 per page)
## covering the main viewport with live color-graded elevation profile charts.

signal back_requested
signal build_requested(climb: Dictionary)
signal ride_world_requested(world_dir: String)
signal route_climb_requested(world_dir: String, start_m: float, end_m: float)

const GtUI := preload("res://scripts/gt_ui.gd")
const Badges := preload("res://scripts/badges.gd")
const ClimbsLib := preload("res://scripts/climbs_page.gd")
const RideCoins := preload("res://scripts/ride_coins.gd")
const Segments := preload("res://scripts/segments.gd")

const GRID_COLS := 5
const GRID_ROWS := 3
const PAGE_SIZE := GRID_COLS * GRID_ROWS
static var _profile_cache := {}

var header: Control
var footer: Control
var focus_first: Control

var _all_uk_climbs: Array = []
var _uk_regions: Array = []
var _worlds: Array = []
var _filter := "BUILT"
var _shown: Array = []       # unified array of climb entry dicts
var _selected := 0
var _page_idx := 0
var _clear_armed := false

var _filter_box: HBoxContainer
var _badge_pill_lbl: Label
var _grid: GridContainer
var _prev_btn: Button
var _next_btn: Button
var _page_lbl: Label
var _clear_btn: Button


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# 1. Full-bleed alpine sunset switchback backdrop
	add_child(GtUI.Backdrop.new("go_climb_bg.jpg", 0.58, 0.30))

	# Warm golden-hour twilight sky overlay
	var dusk := TextureRect.new()
	dusk.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dusk.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	dusk.stretch_mode = TextureRect.STRETCH_SCALE
	dusk.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dg := Gradient.new()
	dg.offsets = PackedFloat32Array([0.0, 0.34, 0.72, 1.0])
	dg.colors = PackedColorArray([
		Color(0.11, 0.13, 0.24, 0.42),
		Color(0.58, 0.30, 0.22, 0.20),
		Color(0.10, 0.13, 0.20, 0.16),
		Color(0.06, 0.10, 0.16, 0.48),
	])
	var dgt := GradientTexture2D.new()
	dgt.gradient = dg
	dgt.width = 4
	dgt.height = 128
	dgt.fill_from = Vector2(0.5, 0.0)
	dgt.fill_to = Vector2(0.5, 1.0)
	dusk.texture = dgt
	add_child(dusk)

	# 2. Region & Source Filter Bar + Badge Counter + Page Status
	var bar_scroll := ScrollContainer.new()
	bar_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bar_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	UIWidgets.place(bar_scroll, 0.0, 0.0, 26, 110, 1490, 42)
	add_child(bar_scroll)

	_filter_box = HBoxContainer.new()
	_filter_box.add_theme_constant_override("separation", 8)
	bar_scroll.add_child(_filter_box)

	var badge_pill := PanelContainer.new()
	UIWidgets.place(badge_pill, 1.0, 0.0, -324, 110, 298, 36)
	badge_pill.add_theme_stylebox_override("panel", GtUI.pill_style(
		Color(0.09, 0.14, 0.21, 0.92), GtUI.GOLD, 2, 7, 12, 4))
	add_child(badge_pill)
	_badge_pill_lbl = Label.new()
	_badge_pill_lbl.add_theme_font_override("font", HudKit.num())
	_badge_pill_lbl.add_theme_font_size_override("font_size", 18)
	_badge_pill_lbl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	_badge_pill_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_badge_pill_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge_pill.add_child(_badge_pill_lbl)

	# Counter + optional Clear Badge button tucked cleanly above the grid on the right
	_page_lbl = Label.new()
	_page_lbl.add_theme_font_override("font", HudKit.num())
	_page_lbl.add_theme_font_size_override("font_size", 17)
	_page_lbl.add_theme_color_override("font_color", Color("f4f8fc"))
	_page_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_page_lbl.add_theme_constant_override("shadow_offset_y", 1)
	_page_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	UIWidgets.place(_page_lbl, 1.0, 0.0, -960, 70, 620, 24)
	add_child(_page_lbl)

	_clear_btn = Button.new()
	_clear_btn.text = "CLEAR BADGE"
	_clear_btn.visible = false
	GtUI.style_pill_button(_clear_btn, false, 14)
	_clear_btn.pressed.connect(_on_clear_badge)
	UIWidgets.place(_clear_btn, 1.0, 0.0, -324, 66, 160, 30)
	add_child(_clear_btn)

	# 3. Expansive 5 x 3 Climb Grid covering the main viewport
	var deck := HBoxContainer.new()
	deck.alignment = BoxContainer.ALIGNMENT_CENTER
	deck.add_theme_constant_override("separation", 12)
	deck.anchor_left = 0.0
	deck.anchor_right = 1.0
	deck.anchor_top = 0.0
	deck.anchor_bottom = 1.0
	deck.offset_left = 18.0
	deck.offset_right = -18.0
	deck.offset_top = 158.0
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

	# 4. Header & Footer
	header = GtUI.HeaderBar.new("GO CLIMB", true, false)
	header.action_requested.connect(func(act: String):
		if act == "back":
			back_requested.emit())
	add_child(header)

	footer = GtUI.FooterBar.new("START CLIMB", "CHOOSE A CLIMB TO CONQUER", true)
	footer.primary_pressed.connect(_launch_selected)
	footer.hint_pressed.connect(_on_footer_hint)
	add_child(footer)
	footer.set_hints([
		["ENTER", "START CLIMB", "start"],
		["ESC", "BACK", "back"],
	])


func refresh(worlds: Array = []) -> void:
	if not worlds.is_empty():
		_worlds = worlds
	_all_uk_climbs = []
	_uk_regions = []
	var p := ClimbsLib.climbs_file()
	if FileAccess.file_exists(p):
		var d = JSON.parse_string(FileAccess.get_file_as_string(p))
		if d is Dictionary:
			_all_uk_climbs = d.get("climbs", [])
			_uk_regions = d.get("regions", [])
			if _uk_regions.is_empty():
				for c in _all_uk_climbs:
					var reg := str(c.get("region", ""))
					if reg != "" and not _uk_regions.has(reg):
						_uk_regions.append(reg)

	var badges := Badges.load_all()
	var earned := 0
	for c in _all_uk_climbs:
		if badges.has(str(c.get("id", ""))):
			earned += 1
	_badge_pill_lbl.text = "★  %d / %d SUMMIT BADGES" % [earned, _all_uk_climbs.size()]

	if _filter == "BUILT":
		var any_built := false
		for c in _all_uk_climbs:
			if ClimbsLib.is_built(c):
				any_built = true
				break
		if not any_built:
			_filter = "ALL"

	_build_filter_pills()
	_apply_filter()
	if header != null:
		header.refresh_status()


func _build_filter_pills() -> void:
	for c in _filter_box.get_children():
		c.queue_free()
	var filters: Array = [
		["BUILT", "BUILT CLIMBS"],
		["ALL", "ALL UK 100"],
		["MY_ROUTES", "MY ROUTE CLIMBS"],
	]
	for reg in _uk_regions:
		filters.append([str(reg), str(reg).to_upper()])
	for f in filters:
		var key := str(f[0])
		var lbl := str(f[1])
		var b := Button.new()
		b.text = lbl
		b.custom_minimum_size = Vector2(0, 32)
		GtUI.style_pill_button(b, key == _filter, 14)
		b.pressed.connect(func():
			_filter = key
			_selected = 0
			_page_idx = 0
			_build_filter_pills()
			_apply_filter())
		_filter_box.add_child(b)


func _apply_filter() -> void:
	_shown = []
	_clear_armed = false
	var badges := Badges.load_all()
	if _filter == "MY_ROUTES":
		for w in _worlds:
			if w.get("climb") is Dictionary and not (w["climb"] as Dictionary).is_empty():
				continue
			var bests := Segments.load_for(str(w["dir"]), Segments.CLIMB_FILE)
			bests.append_array(Segments.load_for(str(w["dir"])))
			for cl in (w["route"] as Dictionary).get("climbs", []):
				var start_m := float(cl.get("start", 0.0))
				var end_m := float(cl.get("end", 0.0))
				var best_t := INF
				for seg in bests:
					var pr = seg.get("pr")
					if pr is Dictionary and absf(float(seg.get("start", -999)) - start_m) < 15.0 and absf(float(seg.get("end", -999)) - end_m) < 15.0:
						best_t = minf(best_t, float(pr.get("time", INF)))
				_shown.append({
					"kind": "route_climb",
					"name": str(w.get("name", "Route")),
					"sub": "Route climb · %s" % ("Best " + Segments.fmt_time(best_t) if is_finite(best_t) else "No PR yet"),
					"length_m": maxf(100.0, end_m - start_m),
					"gain_m": int(round(float(cl.get("gain", 0.0)))),
					"avg_pct": float(cl.get("avg_grade", 0.0)) * 100.0,
					"max_pct": float(cl.get("max_grade", 0.0)) * 100.0,
					"world_dir": str(w["dir"]),
					"start_m": start_m,
					"end_m": end_m,
					"built": true,
					"badge": null,
					"raw": cl,
				})
	else:
		for c in _all_uk_climbs:
			var built := ClimbsLib.is_built(c)
			if _filter == "BUILT" and not built:
				continue
			if _filter != "BUILT" and _filter != "ALL" and str(c.get("region", "")) != _filter:
				continue
			var id := str(c.get("id", ""))
			_shown.append({
				"kind": "uk_climb",
				"id": id,
				"n": int(c.get("n", 0)),
				"name": str(c.get("name", "Climb")),
				"sub": "%s · %s" % [str(c.get("region", "")), str(c.get("area", ""))],
				"length_m": float(c.get("length_m", 1500.0)),
				"gain_m": int(c.get("gain_m", 150)),
				"avg_pct": float(c.get("avg_pct", 7.0)),
				"max_pct": float(c.get("max_pct", 14.0)),
				"world_dir": ClimbsLib.world_dir_of(c),
				"built": built,
				"has_gpx": built or str(c.get("gpx", "")) != "",
				"badge": badges.get(id),
				"raw": c,
			})

	_selected = clampi(_selected, 0, maxi(0, _shown.size() - 1))
	_page_idx = _selected / PAGE_SIZE
	_rebuild_cards()


func _total_pages() -> int:
	return maxi(1, ceili(float(_shown.size()) / float(PAGE_SIZE)))


func _rebuild_cards() -> void:
	for c in _grid.get_children():
		c.queue_free()
	var n := _shown.size()
	var pages := _total_pages()
	_page_idx = clampi(_selected / PAGE_SIZE, 0, pages - 1)
	_prev_btn.visible = pages > 1
	_next_btn.visible = pages > 1
	_prev_btn.disabled = _page_idx <= 0
	_next_btn.disabled = _page_idx >= pages - 1

	if n == 0:
		_page_lbl.text = "NO CLIMBS IN THIS CATEGORY YET"
		_clear_btn.visible = false
		footer.set_prompt("START CLIMB", "SWITCH CATEGORY ABOVE TO BROWSE UK TOP 100 CLIMBS")
		footer.set_primary_disabled(true)
		return

	var start_i := _page_idx * PAGE_SIZE
	var end_i := mini(n, start_i + PAGE_SIZE)
	var shown_count := end_i - start_i
	for idx in range(start_i, end_i):
		var entry: Dictionary = _shown[idx]
		var card := _make_climb_card(idx, entry, idx == _selected)
		_grid.add_child(card)
		if idx == _selected:
			focus_first = card

	# Pad empty slots so every cell keeps consistent 5x3 sizing
	for _pad in range(shown_count, PAGE_SIZE):
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
		sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_grid.add_child(sp)

	var sel: Dictionary = _shown[_selected]
	var can_go: bool = bool(sel.get("built", false)) or bool(sel.get("has_gpx", true))
	var cta := "START CLIMB" if bool(sel.get("built", false)) else "BUILD & CLIMB"
	var status_extra := str(sel.get("sub", ""))
	if sel.get("badge") != null:
		var b: Dictionary = sel["badge"]
		status_extra += " · ★ BEST %s" % ClimbsLib._fmt(float(b.get("best", 0.0)))
	var pg_str := (" · PAGE %d / %d" % [_page_idx + 1, pages]) if pages > 1 else ""
	_page_lbl.text = "CLIMB %d OF %d%s  ·  %s" % [_selected + 1, n, pg_str, status_extra.to_upper()]
	footer.set_prompt(cta, str(sel["name"]).to_upper() + " — " + ("READY TO RIDE" if bool(sel.get("built", false)) else "BUILDS WORLD AUTOMATICALLY (~30s)"))
	footer.set_primary_disabled(not can_go)

	_clear_btn.visible = sel.get("kind") == "uk_climb" and sel.get("badge") != null
	if _clear_btn.visible and not _clear_armed:
		_clear_btn.text = "CLEAR BADGE"


func _make_climb_card(idx: int, entry: Dictionary, active: bool) -> Button:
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
	v.offset_left = 10
	v.offset_top = 7
	v.offset_right = -10
	v.offset_bottom = -8
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)

	# Header row: climb name + badge/built chip
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(head)

	var title_txt := str(entry["name"]).to_upper()
	if entry.get("kind") == "uk_climb" and int(entry.get("n", 0)) > 0:
		title_txt = "#%d %s" % [int(entry["n"]), title_txt]
	var title := Label.new()
	title.text = title_txt
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.add_theme_font_override("font", HudKit.num())
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if active else Color.WHITE)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(title)

	var chip := Label.new()
	if entry.get("badge") != null:
		chip.text = "★"
		chip.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	elif bool(entry.get("built", false)):
		chip.text = "● READY"
		chip.add_theme_color_override("font_color", GtUI.GOOD)
	else:
		chip.text = "BUILD"
		chip.add_theme_color_override("font_color", GtUI.MUTED)
	chip.add_theme_font_override("font", HudKit.bold())
	chip.add_theme_font_size_override("font_size", 11)
	chip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(chip)

	# Color-Graded Elevation Profile Chart
	var profile_data := _load_climb_profile(entry)
	var graph := GtUI.ClimbProfileGraph.new()
	graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph.configure(profile_data["samples"], float(entry["avg_pct"]), float(entry["max_pct"]), str(profile_data["alt_txt"]))
	v.add_child(graph)

	# Bottom row: Distance / Avg / Max on left + framed mountain thumbnail on right
	var bot := HBoxContainer.new()
	bot.custom_minimum_size = Vector2(0, 74)
	bot.add_theme_constant_override("separation", 8)
	bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bot)

	var stats := VBoxContainer.new()
	stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats.alignment = BoxContainer.ALIGNMENT_CENTER
	stats.add_theme_constant_override("separation", 1)
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bot.add_child(stats)

	var km := float(entry["length_m"]) / 1000.0
	var avg_g := float(entry["avg_pct"])
	var max_g := float(entry["max_pct"])
	var mult := RideCoins.grade_multiplier(avg_g)
	var imp := HudKit.imperial()
	var dist_s := ("%.1f mi" % (km * 0.621371)) if imp else ("%.1f km" % km)

	for row_txt in [
		"DIST: %s" % dist_s,
		"AVG: %.1f%% · MAX: %.0f%%" % [avg_g, max_g],
	]:
		var l := Label.new()
		l.text = row_txt
		l.clip_text = true
		l.add_theme_font_override("font", HudKit.num())
		l.add_theme_font_size_override("font_size", 18)
		l.add_theme_color_override("font_color", Color("eef5fc"))
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stats.add_child(l)

	var coin_l := Label.new()
	coin_l.text = "x%.1f COIN BONUS" % mult
	coin_l.add_theme_font_override("font", HudKit.lbl())
	coin_l.add_theme_font_size_override("font_size", 10)
	coin_l.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if active else GtUI.MUTED)
	coin_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats.add_child(coin_l)

	# Framed mountain thumbnail preview
	var thumb_wrap := PanelContainer.new()
	thumb_wrap.custom_minimum_size = Vector2(118, 70)
	thumb_wrap.clip_contents = true
	thumb_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tsb := StyleBoxFlat.new()
	tsb.bg_color = Color("121d2b")
	tsb.border_color = GtUI.GOLD if active else Color("607b99")
	tsb.set_border_width_all(2)
	tsb.set_corner_radius_all(4)
	tsb.content_margin_left = 0
	tsb.content_margin_right = 0
	tsb.content_margin_top = 0
	tsb.content_margin_bottom = 0
	thumb_wrap.add_theme_stylebox_override("panel", tsb)
	bot.add_child(thumb_wrap)

	var thumb := TextureRect.new()
	var thumb_art := "card_go_climb.jpg" if avg_g >= 9.0 else ("route_moorland.jpg" if avg_g >= 5.5 else "route_valley.jpg")
	thumb.texture = GtUI.tex(thumb_art)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	thumb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thumb_wrap.add_child(thumb)

	card.pressed.connect(func():
		if _selected == idx:
			_launch_selected()
		else:
			_select(idx))
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.double_click and ev.button_index == MOUSE_BUTTON_LEFT:
			_select(idx)
			_launch_selected())
	return card


static func _load_climb_profile(entry: Dictionary) -> Dictionary:
	var cache_key := "%s|%s|%s" % [str(entry.get("world_dir", "")), str(entry.get("start_m", "")), str(entry.get("end_m", ""))]
	if _profile_cache.has(cache_key):
		return _profile_cache[cache_key]
	var samples := PackedFloat32Array()
	var gain_m := int(entry.get("gain_m", 0))
	var alt_txt := "+%d m gain" % gain_m
	var wdir := str(entry.get("world_dir", ""))
	var mpath := wdir.path_join("world.json")
	if wdir != "" and FileAccess.file_exists(mpath):
		var m = JSON.parse_string(FileAccess.get_file_as_string(mpath))
		if m is Dictionary:
			var r: Dictionary = m.get("route", {})
			var fpath := wdir.path_join(str(r.get("file", "")))
			if FileAccess.file_exists(fpath):
				var arr := WorldData.read_zf32(fpath)
				var count := arr.size() / WorldData.ROUTE_STRIDE
				var spacing := maxf(float(r.get("spacing", 2.0)), 0.5)
				if count >= 2:
					var i0 := 0
					var i1 := count - 1
					if entry.get("kind") == "route_climb":
						i0 = clampi(int(float(entry.get("start_m", 0.0)) / spacing), 0, count - 2)
						i1 = clampi(int(float(entry.get("end_m", 0.0)) / spacing), i0 + 1, count - 1)
					elif m.get("climb") is Dictionary and not (m["climb"] as Dictionary).is_empty():
						var cl: Dictionary = m["climb"]
						i0 = clampi(int(float(cl.get("start_s", 0.0)) / spacing), 0, count - 2)
						i1 = clampi(int(float(cl.get("end_s", float(r.get("length", 0.0)))) / spacing), i0 + 1, count - 1)
					var n_pts := 42
					samples.resize(n_pts)
					var lo := INF
					var hi := -INF
					for k in n_pts:
						var idx := clampi(int(round(lerpf(float(i0), float(i1), float(k) / float(n_pts - 1)))), 0, count - 1)
						var elev := arr[idx * WorldData.ROUTE_STRIDE + 1]
						samples[k] = elev
						lo = minf(lo, elev)
						hi = maxf(hi, elev)
					if is_finite(lo) and is_finite(hi):
						alt_txt = "%dm - %dm" % [int(round(lo)), int(round(hi))]
	var res := {"samples": samples, "alt_txt": alt_txt}
	_profile_cache[cache_key] = res
	return res


func _select(idx: int) -> void:
	if _shown.is_empty():
		return
	_selected = clampi(idx, 0, _shown.size() - 1)
	_clear_armed = false
	_rebuild_cards()


func _move(delta: int) -> void:
	if _shown.is_empty():
		return
	_select(clampi(_selected + delta, 0, _shown.size() - 1))


func _turn_page(delta: int) -> void:
	if _shown.is_empty():
		return
	var next_page := clampi(_page_idx + delta, 0, _total_pages() - 1)
	_select(mini(_shown.size() - 1, next_page * PAGE_SIZE))


func _launch_selected() -> void:
	if _shown.is_empty():
		return
	var sel: Dictionary = _shown[_selected]
	if sel.get("kind") == "route_climb":
		route_climb_requested.emit(str(sel["world_dir"]), float(sel["start_m"]), float(sel["end_m"]))
	else:
		var raw: Dictionary = sel["raw"]
		if bool(sel.get("built", false)):
			ride_world_requested.emit(str(sel["world_dir"]))
		elif bool(sel.get("has_gpx", false)):
			build_requested.emit(raw)


func _on_clear_badge() -> void:
	if _shown.is_empty():
		return
	var sel: Dictionary = _shown[_selected]
	if sel.get("kind") != "uk_climb" or sel.get("badge") == null:
		return
	if not _clear_armed:
		_clear_armed = true
		_clear_btn.text = "CONFIRM CLEAR?"
		return
	_clear_armed = false
	Badges.clear(str(sel.get("id", "")))
	refresh(_worlds)


func _on_footer_hint(id: String) -> void:
	match id:
		"start":
			_launch_selected()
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
		_launch_selected()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_turn_page(-1)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_turn_page(1)
			get_viewport().set_input_as_handled()
