extends Control
## Chunky pixel-art Mobile Phone Companion App opened from the bike computer's Settings Cog (⚙).
## Realistic 112x200 (4x = 448x800) portrait smartphone chassis with metallic titanium rim,
## volume/mute & power side buttons, Dynamic Island speaker/camera pill, signal + battery bar,
## home gesture pill, and 3 crisp app tabs:
##   - DATA FIELDS: switch/add/delete screens, pick layout templates, tap slots & swap all 28 fields
##   - RIDE STATS: live full-ride telemetry dashboard showing ALL 21 live ride stats + power chart
##   - OPTIONS: Daylight/Dark LCD, Pixel Map, Grid, Zones, Auto-CLIMBER, Scale, Mount, Units & Ride Settings

signal layout_changed
signal closed
signal ride_settings_requested
signal trainer_requested

const PixelComputer := preload("res://scripts/pixel_computer.gd")
const PixelFont := preload("res://scripts/pixel_font.gd")
const PixelShell := preload("res://scripts/pixel_shell.gd")

const SHELL_W := 112
const SHELL_H := 200
const SCR_X0 := 7
const SCR_Y0 := 7
const SCR_X1 := 105
const SCR_Y1 := 193
const SCALE_PX := 4

var computer: Control
var _active_tab := "fields"   # "fields", "stats", or "options"
var _active_slot := 0
var _active_cat := "POWER"

var _body: VBoxContainer
var _tab_fields_btn: Button
var _tab_stats_btn: Button
var _tab_options_btn: Button
var _fields_page: VBoxContainer
var _stats_canvas: Control
var _options_page: VBoxContainer
var _close_btn: Button

var _screen_row: HBoxContainer
var _layout_opt: OptionButton
var _slot_row: HBoxContainer
var _cat_row: HBoxContainer
var _fields_grid: GridContainer
var _slot_hint: Label
var _hdr_labels: Array = []

var _opt_disp_grid: GridContainer
var _opt_hw_row: HBoxContainer
var _opt_ride_row: HBoxContainer
var _hint_box: PanelContainer
var _hint_lbl: Label


static func popup_size_px() -> Vector2:
	return Vector2(SHELL_W * SCALE_PX, SHELL_H * SCALE_PX)    # 448 x 800 (true portrait phone!)


func _ready() -> void:
	custom_minimum_size = popup_size_px()
	size = popup_size_px()
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	var sr := _lcd_rect()
	var top_h := 62.0    # 32px phone status bar + 30px app header bar

	# Compact pixel X close button inside the app header bar
	_close_btn = _px_button("X", true, Vector2(30, 24))
	_close_btn.position = Vector2(sr.end.x - 36.0, sr.position.y + 35.0)
	_close_btn.size = Vector2(30.0, 24.0)
	_close_btn.pressed.connect(func(): closed.emit())
	add_child(_close_btn)

	_body = VBoxContainer.new()
	_body.position = Vector2(sr.position.x + 8.0, sr.position.y + top_h + 6.0)
	_body.size = Vector2(sr.size.x - 16.0, sr.size.y - top_h - 24.0)
	_body.add_theme_constant_override("separation", 8)
	add_child(_body)

	# 3-tab Companion App bar: [ FIELDS ] [ STATS ] [ OPTIONS ]
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	_body.add_child(tabs)

	_tab_fields_btn = _px_button("FIELDS", true, Vector2(0, 32))
	_tab_fields_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_fields_btn.pressed.connect(func(): set_tab("fields"))
	tabs.add_child(_tab_fields_btn)

	_tab_stats_btn = _px_button("ALL STATS", false, Vector2(0, 32))
	_tab_stats_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_stats_btn.pressed.connect(func(): set_tab("stats"))
	tabs.add_child(_tab_stats_btn)

	_tab_options_btn = _px_button("OPTIONS", false, Vector2(0, 32))
	_tab_options_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tab_options_btn.pressed.connect(func(): set_tab("options"))
	tabs.add_child(_tab_options_btn)

	# ---------------- PAGE 1: DATA FIELD MODIFIER ----------------
	_fields_page = VBoxContainer.new()
	_fields_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_fields_page.add_theme_constant_override("separation", 8)
	_body.add_child(_fields_page)

	_fields_page.add_child(_hdr("BIKE COMPUTER SCREENS"))
	_screen_row = HBoxContainer.new()
	_screen_row.add_theme_constant_override("separation", 4)
	_fields_page.add_child(_screen_row)

	var lay_hb := HBoxContainer.new()
	lay_hb.add_theme_constant_override("separation", 6)
	_fields_page.add_child(lay_hb)
	var ll := _hdr("LAYOUT")
	ll.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lay_hb.add_child(ll)
	_layout_opt = OptionButton.new()
	_layout_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layout_opt.custom_minimum_size = Vector2(0, 32)
	PixelShell.style_px_button(_layout_opt, false, true)
	for lid in PixelComputer.LAYOUT_ORDER:
		_layout_opt.add_item(str(PixelComputer.LAYOUTS[lid]["name"]))
	_layout_opt.item_selected.connect(func(i: int):
		if computer != null:
			computer.set_screen_layout(computer.screen_idx, PixelComputer.LAYOUT_ORDER[i])
			_active_slot = 0
			computer.selected_edit_slot = 0
			refresh())
	lay_hb.add_child(_layout_opt)

	_slot_hint = _hdr("SELECT SLOT OR TAP COMPUTER")
	_fields_page.add_child(_slot_hint)

	var slot_scroll := ScrollContainer.new()
	slot_scroll.custom_minimum_size = Vector2(0, 36)
	slot_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_fields_page.add_child(slot_scroll)
	_slot_row = HBoxContainer.new()
	_slot_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slot_row.add_theme_constant_override("separation", 4)
	slot_scroll.add_child(_slot_row)

	_cat_row = HBoxContainer.new()
	_cat_row.add_theme_constant_override("separation", 3)
	_fields_page.add_child(_cat_row)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 220)
	_fields_page.add_child(scroll)

	_fields_grid = GridContainer.new()
	_fields_grid.columns = 2
	_fields_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fields_grid.add_theme_constant_override("h_separation", 5)
	_fields_grid.add_theme_constant_override("v_separation", 6)
	scroll.add_child(_fields_grid)

	# ---------------- PAGE 2: ALL RIDE STATS DASHBOARD ----------------
	_stats_canvas = Control.new()
	_stats_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stats_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stats_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_stats_canvas.visible = false
	_stats_canvas.draw.connect(_draw_all_stats)
	_body.add_child(_stats_canvas)

	# ---------------- PAGE 3: COMPUTER & RIDE OPTIONS ----------------
	_options_page = VBoxContainer.new()
	_options_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_options_page.add_theme_constant_override("separation", 12)
	_options_page.visible = false
	_body.add_child(_options_page)

	_options_page.add_child(_hdr("BIKE COMPUTER DISPLAY"))
	_opt_disp_grid = GridContainer.new()
	_opt_disp_grid.columns = 2
	_opt_disp_grid.add_theme_constant_override("h_separation", 6)
	_opt_disp_grid.add_theme_constant_override("v_separation", 8)
	_options_page.add_child(_opt_disp_grid)

	_options_page.add_child(_hdr("MOUNT & PIXEL SCALE"))
	_opt_hw_row = HBoxContainer.new()
	_opt_hw_row.add_theme_constant_override("separation", 5)
	_options_page.add_child(_opt_hw_row)

	_options_page.add_child(_hdr("RIDE & TRAINER"))
	_opt_ride_row = HBoxContainer.new()
	_opt_ride_row.add_theme_constant_override("separation", 6)
	_options_page.add_child(_opt_ride_row)

	_hint_box = PanelContainer.new()
	_hint_lbl = _px_label("COMPANION APP SYNCED TO\nYOUR BIKE COMPUTER.\nTAP ANY FIELD ON THE UNIT\nTO MODIFY IT LIVE.", Color("2c3d4f"), 14)
	_hint_box.add_child(_hint_lbl)
	_options_page.add_child(_hint_box)


func _lcd_rect() -> Rect2:
	return Rect2(SCR_X0 * SCALE_PX, SCR_Y0 * SCALE_PX, (SCR_X1 - SCR_X0) * SCALE_PX, (SCR_Y1 - SCR_Y0) * SCALE_PX)


func _is_day() -> bool:
	return computer == null or bool(computer.is_day_theme())


func _px_label(txt: String, col: Color, sz := 14) -> Label:
	var l := Label.new()
	l.text = txt
	l.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	l.add_theme_font_override("font", PixelFont.ui_font())
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_color", col)
	return l


func _hdr(txt: String) -> Label:
	var l := _px_label(txt, Color("384d61"), 14)
	_hdr_labels.append(l)
	return l


func _px_button(txt: String, active := false, min_sz := Vector2(0, 32)) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = min_sz
	PixelShell.style_px_button(b, active, _is_day())
	return b


func _process(_dt: float) -> void:
	if visible and _active_tab == "stats" and _stats_canvas != null:
		_stats_canvas.queue_redraw()
		queue_redraw()


func _draw() -> void:
	var day := _is_day()
	var tex := PixelShell.get_phone_texture(SHELL_W, SHELL_H, SCR_X0, SCR_Y0, SCR_X1, SCR_Y1, false)
	draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)

	var sr := _lcd_rect()
	draw_rect(sr, Color("eef4f8") if day else Color("101720"))

	# Smartphone top status bar (time, Dynamic Island, cell signal, battery)
	var dt := Time.get_time_dict_from_system()
	var clk := "%02d:%02d" % [int(dt["hour"]), int(dt["minute"])]
	PixelShell.draw_phone_status_bar(self, Rect2(sr.position.x, sr.position.y, sr.size.x, 32.0), 2.0, clk, day)

	# Companion App header strip
	var hdr := Rect2(sr.position.x, sr.position.y + 32.0, sr.size.x, 30.0)
	draw_rect(hdr, Color("293c50") if day else Color("182330"))
	draw_rect(Rect2(hdr.position.x, hdr.end.y - 2.0, hdr.size.x, 2.0), Color("101720"))
	PixelFont.draw_icon_centered(self, "cog", Rect2(hdr.position.x + 6.0, hdr.position.y, 22.0, hdr.size.y), 2.0, Color("ffd66b"))
	var app_title := "DATA MODIFIER" if _active_tab == "fields" else ("ALL RIDE STATS" if _active_tab == "stats" else "COMPUTER OPTIONS")
	PixelFont.draw(self, Vector2(hdr.position.x + 32.0, hdr.position.y + 8.0), app_title, 2.0, Color.WHITE)

	# Bottom smartphone home indicator gesture bar
	PixelShell.draw_phone_home_bar(self, sr, day)


func _draw_all_stats() -> void:
	if computer == null or _stats_canvas == null:
		return
	var day := _is_day()
	var sz := _stats_canvas.size
	var stat_ids := [
		"time", "distance", "elevation",
		"speed", "speed_avg", "grade",
		"power_3s", "power_avg", "power_np",
		"power_max", "wkg", "ftp_pct",
		"hr", "hr_avg", "hr_max",
		"cadence", "cadence_avg", "kj",
		"if_val", "tss", "coins",
	]
	# 3 columns x 7 rows = ALL 21 live ride stats comfortably spaced on the tall smartphone!
	var cols := 3
	var rows := 7
	var graph_h := 88.0
	var grid_h := sz.y - graph_h - 8.0
	var cw := sz.x / float(cols)
	var ch := grid_h / float(rows)
	var idx := 0
	for r in rows:
		for c in cols:
			if idx >= stat_ids.size():
				break
			var fid: String = stat_ids[idx]
			var d: Dictionary = computer.eval_stat(fid)
			var rect := Rect2(floorf(float(c) * cw), floorf(float(r) * ch), ceilf(cw), ceilf(ch))
			var zc: Color = d.get("zone_color", Color(0, 0, 0, 0))
			var use_z := bool(computer.config.get("zone_colors", true)) and zc.a > 0.01
			PixelShell.draw_stat_cell(_stats_canvas, rect, str(d.get("label", "")), str(d.get("value", "--")), str(d.get("unit", "")), day, zc if use_z else Color(0, 0, 0, 0))
			idx += 1

	# Bottom 3-min pixel Power Zone chart
	var gr := Rect2(0, grid_h + 8.0, sz.x, graph_h)
	_stats_canvas.draw_rect(gr, Color("dbe5ef") if day else Color("0d141d"))
	_stats_canvas.draw_rect(gr, Color("8ca0b4") if day else Color("2b3c50"), false, 2.0)
	PixelFont.draw(_stats_canvas, Vector2(gr.position.x + 6, gr.position.y + 5), "POWER ZONES (3M)", 1.0, Color("141d28") if day else Color("9db2c8"))
	var ftp := maxf(float(Settings.ftp), 1.0)
	PixelFont.draw(_stats_canvas, Vector2(gr.position.x + 6, gr.position.y + 5), "FTP %dW" % int(ftp), 1.0,
		Color("b86b00") if day else Color("f0a52a"), HORIZONTAL_ALIGNMENT_RIGHT, gr.size.x - 12)
	var plot := Rect2(gr.position.x + 4, gr.position.y + 18, gr.size.x - 8, gr.size.y - 22)
	var hist: PackedFloat32Array = computer.metrics.get("power_hist", PackedFloat32Array())
	var hi := ftp * 1.4
	for v in hist:
		hi = maxf(hi, v * 1.1)
	if not hist.is_empty():
		var bar_w := 4.0
		var n_cols := maxi(1, int(floor(plot.size.x / bar_w)))
		for i in n_cols:
			var hi_i := int(float(i) / float(n_cols) * float(hist.size()))
			var p := hist[clampi(hi_i, 0, hist.size() - 1)]
			var z := UIWidgets.power_zone(p, ftp)
			var bh := roundf(clampf(p / hi, 0.0, 1.0) * plot.size.y / 2.0) * 2.0
			_stats_canvas.draw_rect(Rect2(plot.position.x + float(i) * bar_w, plot.end.y - bh, 3.0, bh),
				UIWidgets.POWER_ZONE_COLORS[clampi(z - 1, 0, 5)])
	var y_ftp := roundf(plot.end.y - clampf(ftp / hi, 0.0, 1.0) * plot.size.y)
	var dx := plot.position.x
	while dx < plot.end.x:
		_stats_canvas.draw_rect(Rect2(dx, y_ftp, minf(6.0, plot.end.x - dx), 2.0), Color(0.1, 0.14, 0.2, 0.65) if day else Color(1, 1, 1, 0.6))
		dx += 10.0


func set_tab(tab_name: String) -> void:
	if tab_name in ["fields", "stats", "options"]:
		_active_tab = tab_name
	else:
		_active_tab = "fields"
	if computer != null:
		computer.set_field_edit_active(_active_tab == "fields")
	refresh()


func select_slot(slot_idx: int) -> void:
	_active_tab = "fields"
	_active_slot = slot_idx
	if computer != null:
		computer.set_field_edit_active(true)
		computer.selected_edit_slot = slot_idx
		computer.queue_redraw()
	refresh()


func refresh() -> void:
	if computer == null:
		return
	var day := _is_day()
	var is_fields := _active_tab == "fields"
	var is_stats := _active_tab == "stats"
	var is_opts := _active_tab == "options"

	_fields_page.visible = is_fields
	_stats_canvas.visible = is_stats
	_options_page.visible = is_opts

	PixelShell.style_px_button(_tab_fields_btn, is_fields, day)
	PixelShell.style_px_button(_tab_stats_btn, is_stats, day)
	PixelShell.style_px_button(_tab_options_btn, is_opts, day)
	PixelShell.style_px_button(_layout_opt, false, day)
	PixelShell.style_px_button(_close_btn, true, false)
	computer.set_field_edit_active(is_fields)

	var hdr_col := Color("33485c") if day else Color("8ca3ba")
	for l in _hdr_labels:
		(l as Label).add_theme_color_override("font_color", hdr_col)

	var hsb := StyleBoxFlat.new()
	hsb.bg_color = Color("dde7f0") if day else Color("18222e")
	hsb.border_color = Color("8ca0b4") if day else Color("34465a")
	hsb.set_border_width_all(2)
	hsb.content_margin_left = 10
	hsb.content_margin_right = 10
	hsb.content_margin_top = 8
	hsb.content_margin_bottom = 8
	_hint_box.add_theme_stylebox_override("panel", hsb)
	_hint_lbl.add_theme_color_override("font_color", Color("213140") if day else Color("9ab0c7"))

	var scs: Array = computer.screens()
	var cur_idx: int = computer.screen_idx
	var cur: Dictionary = computer.current_screen()
	var flds: Array = cur.get("fields", [])
	_active_slot = clampi(_active_slot, 0, maxi(0, flds.size() - 1))
	if is_fields:
		computer.selected_edit_slot = _active_slot

	# 1. Screen pills + Add / Delete
	for c in _screen_row.get_children():
		c.queue_free()
	for i in scs.size():
		var b := _px_button("%d" % (i + 1), i == cur_idx, Vector2(30, 30))
		b.tooltip_text = str((scs[i] as Dictionary).get("name", "SCREEN"))
		var idx := i
		b.pressed.connect(func():
			computer.set_screen_index(idx)
			_active_slot = 0
			refresh())
		_screen_row.add_child(b)

	var add_b := _px_button("+ADD", false, Vector2(56, 30))
	add_b.disabled = scs.size() >= 8
	add_b.pressed.connect(func():
		computer.add_screen()
		_active_slot = 0
		refresh())
	_screen_row.add_child(add_b)

	var del_b := _px_button("DEL", false, Vector2(46, 30))
	del_b.disabled = scs.size() <= 1
	del_b.pressed.connect(func():
		computer.delete_current_screen()
		_active_slot = 0
		refresh())
	_screen_row.add_child(del_b)

	# 2. Active layout dropdown
	var li := PixelComputer.LAYOUT_ORDER.find(str(cur.get("layout", "map_6")))
	if li >= 0:
		_layout_opt.select(li)

	# 3. Slot chips
	for c in _slot_row.get_children():
		c.queue_free()
	var cur_field_id := str(flds[_active_slot]) if _active_slot < flds.size() else ""
	_slot_hint.text = "SLOT %d/%d: %s" % [_active_slot + 1, flds.size(), cur_field_id.to_upper().replace("_", " ")]
	for i in flds.size():
		var sb := _px_button("S%d" % (i + 1), i == _active_slot, Vector2(38, 28))
		if flds.size() <= 8:
			sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var sidx := i
		sb.pressed.connect(func(): select_slot(sidx))
		_slot_row.add_child(sb)

	# 4. Category tabs
	for c in _cat_row.get_children():
		c.queue_free()
	for cat in ["POWER", "SPEED", "CLIMB", "BODY", "RIDE"]:
		var cb := _px_button(str(cat), cat == _active_cat, Vector2(0, 28))
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var c_name: String = str(cat)
		cb.pressed.connect(func():
			_active_cat = c_name
			refresh())
		_cat_row.add_child(cb)

	# 5. Field choices in selected category
	for c in _fields_grid.get_children():
		c.queue_free()
	for f in PixelComputer.FIELD_CATALOG:
		if str(f["cat"]) != _active_cat:
			continue
		var fid := str(f["id"])
		var fb := _px_button(str(f.get("full", f["label"])), fid == cur_field_id, Vector2(0, 36))
		fb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fb.pressed.connect(func():
			computer.set_field(computer.screen_idx, _active_slot, fid)
			refresh())
		_fields_grid.add_child(fb)

	# 6. Options page controls
	for c in _opt_disp_grid.get_children():
		c.queue_free()
	var th_b := _px_button("LCD: DAY" if day else "LCD: DARK", day, Vector2(0, 38))
	th_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th_b.pressed.connect(func():
		computer.config["theme"] = "dark" if str(computer.config.get("theme", "day")) == "day" else "day"
		computer.save_config()
		computer.queue_redraw()
		refresh())
	_opt_disp_grid.add_child(th_b)

	for spec in [
		["pixel_map", "PIXEL MAP"],
		["grid_lines", "GRID LINES"],
		["zone_colors", "ZONE TINT"],
		["auto_climber", "CLIMBER"],
	]:
		var key := str(spec[0])
		var on := bool(computer.config.get(key, true))
		var tb := _px_button("%s: %s" % [str(spec[1]), "ON" if on else "OFF"], on, Vector2(0, 38))
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.pressed.connect(func():
			computer.config[key] = not bool(computer.config.get(key, true))
			computer.save_config()
			computer.queue_redraw()
			refresh())
		_opt_disp_grid.add_child(tb)

	var imp := HudKit.imperial()
	var unit_b := _px_button("UNITS: MI" if imp else "UNITS: KM", false, Vector2(0, 38))
	unit_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	unit_b.pressed.connect(func():
		Settings.units = "metric" if HudKit.imperial() else "imperial"
		Settings.save_settings()
		computer.queue_redraw()
		refresh())
	_opt_disp_grid.add_child(unit_b)

	for c in _opt_hw_row.get_children():
		c.queue_free()
	var pos_names := {"bottom_right": "BOT-R", "bottom_left": "BOT-L", "top_right": "TOP-R"}
	var cur_pos := str(computer.config.get("position", "bottom_right"))
	var pb := _px_button("POS: " + str(pos_names.get(cur_pos, cur_pos)), false, Vector2(0, 36))
	pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pb.pressed.connect(func():
		var pi := PixelComputer.POSITIONS.find(str(computer.config.get("position", "bottom_right")))
		computer.config["position"] = PixelComputer.POSITIONS[(pi + 1) % PixelComputer.POSITIONS.size()]
		computer.save_config()
		layout_changed.emit()
		refresh())
	_opt_hw_row.add_child(pb)

	var sz_names := {"compact": "3X", "standard": "4X", "large": "5X"}
	var cur_sz := str(computer.config.get("size", "standard"))
	var szb := _px_button("SCALE: " + str(sz_names.get(cur_sz, "4X")), false, Vector2(0, 36))
	szb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	szb.pressed.connect(func():
		var si := PixelComputer.SIZES.find(str(computer.config.get("size", "standard")))
		computer.config["size"] = PixelComputer.SIZES[(si + 1) % PixelComputer.SIZES.size()]
		computer.save_config()
		layout_changed.emit()
		refresh())
	_opt_hw_row.add_child(szb)

	var rst := _px_button("RESET", false, Vector2(68, 36))
	rst.pressed.connect(func():
		computer.reset_config()
		_active_slot = 0
		layout_changed.emit()
		refresh())
	_opt_hw_row.add_child(rst)

	for c in _opt_ride_row.get_children():
		c.queue_free()
	var cam_b := _px_button("CAMERA", false, Vector2(0, 38))
	cam_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cam_b.pressed.connect(func():
		if computer != null:
			computer.set_camera_panel_open(true)
		closed.emit())
	_opt_ride_row.add_child(cam_b)

	var trn_b := _px_button("TRAINER", false, Vector2(0, 38))
	trn_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trn_b.pressed.connect(func(): trainer_requested.emit())
	_opt_ride_row.add_child(trn_b)

	var rset_b := _px_button("SETTINGS", false, Vector2(0, 38))
	rset_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rset_b.pressed.connect(func(): ride_settings_requested.emit())
	_opt_ride_row.add_child(rset_b)

	queue_redraw()
	if _stats_canvas != null:
		_stats_canvas.queue_redraw()
