class_name Summary
extends PanelContainer
## End-of-ride summary.

signal closed
signal upload_requested          # the "Upload to Intervals.icu" button

signal save_requested            # the "Save ride" button

var _up_label: Label
var _up_btn: Button
var _choice: HBoxContainer       # Save ride / Discard
var _after: VBoxContainer        # shown once the ride is saved
var _saved_label: Label
var _saved_path := ""

var _box: VBoxContainer
var _grid: GridContainer

## A top-100 climb reached: its badge under the title ({name, region, first, time}).
func show_badge(ev: Dictionary) -> void:
	if _box == null:
		return
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	var tr := TextureRect.new()
	tr.texture = preload("res://scripts/badges.gd").badge_texture(str(ev.get("region", "")), true, 96)
	tr.custom_minimum_size = Vector2(72, 72)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	h.add_child(tr)
	var vv := VBoxContainer.new()
	var t := float(ev.get("time", 0.0))
	var m := int(t) / 60
	var journey: bool = ev.get("journey", false)     # a journey (challenges.gd) finished for the first time
	var st_hdr := UIWidgets.ink_label("JOURNEY COMPLETE" if journey else ("BADGE EARNED" if ev.get("first", false) else "SUMMIT REACHED"), 28, UIWidgets.accent())
	st_hdr.add_theme_font_override("font", HudKit.num())
	vv.add_child(st_hdr)
	if journey:
		vv.add_child(UIWidgets.ink_label("%s  ·  100%% ridden" % str(ev.get("name", "")), 20, UIWidgets.INK))
	else:
		vv.add_child(UIWidgets.ink_label("%s  ·  %d:%04.1f" % [str(ev.get("name", "")), m, t - m * 60], 20, UIWidgets.INK))
	h.add_child(vv)
	_box.add_child(h)
	_box.move_child(h, mini(2, _box.get_child_count() - 1))

## A line straight under the numbers (main.gd: what the trainer's own drag did to the gradients).
func show_note(text: String) -> void:
	if _box == null or not is_instance_valid(_grid):
		return
	var l := UIWidgets.ink_label(text, 16, UIWidgets.INK_MUTED)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.custom_minimum_size = Vector2(700, 0)
	_box.add_child(l)
	_box.move_child(l, _grid.get_index() + 1)

func show_stats(st: Dictionary, route_name: String, can_save: bool, ramp_test: bool) -> void:
	_saved_path = ""
	for c in get_children():
		c.queue_free()
	theme = UIWidgets.make_menu_theme()
	var sb := UIWidgets.panel_box(34, 24, 28, 26)   # the ride screen's glass, accent edge bar and underline
	sb.fill = Color(0.035, 0.042, 0.065, 0.93)
	sb.bottom = Color(1, 1, 1, 1)
	sb.bottom_w = 4.0
	sb.accent_mask = 2 | 4
	sb.shadow = 16.0
	add_theme_stylebox_override("panel", sb)
	UIWidgets.place(self, 0.5, 0.5, -380, -330, 760, 0)
	grow_vertical = Control.GROW_DIRECTION_END   # grow downwards from its top edge: growing both ways pushed the title off the top of the screen
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)
	_box = v
	var ttl := UIWidgets.ink_label("RIDE COMPLETE", 46, Color.WHITE)
	ttl.add_theme_font_override("font", HudKit.num())
	v.add_child(ttl)
	var stripe := UIWidgets.Stripe.new()
	stripe.custom_minimum_size = Vector2(190, 5)
	stripe.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(stripe)
	v.add_child(UIWidgets.ink_label(route_name, 20, UIWidgets.INK_MUTED))
	var g := GridContainer.new()
	_grid = g
	g.columns = 4
	g.add_theme_constant_override("h_separation", 64)
	g.add_theme_constant_override("v_separation", 10)
	v.add_child(g)
	var items := [
		["Time", Hud._fmt_time(st.get("time", 0.0))],
		["Distance", "%.2f km" % (st.get("distance", 0.0) / 1000.0)],
		["Elevation", "+%d m" % int(st.get("ascent", 0.0))],
		["Avg speed", "%.1f km/h" % (st.get("avg_speed", 0.0) * 3.6)],
		["Avg power", "%d W" % int(st.get("avg_power", 0.0))],
		["Normalised", "%d W" % int(st.get("np", 0.0))],
		["Max power", "%d W" % int(st.get("max_power", 0.0))],
		["Energy", "%d kJ" % int(st.get("kj", 0.0))],
		["Intensity", "%.2f" % st.get("if", 0.0)],
		["TSS", "%d" % int(st.get("tss", 0.0))],
		["Avg HR", ("%d bpm" % int(st["avg_hr"])) if st.get("avg_hr", 0.0) > 0 else "--"],
		["Avg cadence", "%d rpm" % int(st.get("avg_cadence", 0.0))],
		["Best 1 min", "%d W" % int(st.get("best_1min", 0.0))],
		["Best 5 min", "%d W" % int(st.get("best_5min", 0.0))],
		["Best 20 min", "%d W" % int(st.get("best_20min", 0.0))],
	]
	for it in items:
		var b := VBoxContainer.new()
		var kl := UIWidgets.ink_label(str(it[0]).to_upper(), 12, HudKit.LABEL)
		kl.add_theme_font_override("font", HudKit.lbl())
		b.add_child(kl)
		var vl := UIWidgets.ink_label(str(it[1]), 26, UIWidgets.INK)
		vl.add_theme_font_override("font", HudKit.num())
		b.add_child(vl)
		g.add_child(b)
	if ramp_test and st.get("best_1min", 0.0) > 0:
		var ftp := int(round(st["best_1min"] * 0.75))
		var rlbl := UIWidgets.ink_label("Ramp test result: estimated FTP %d W" % ftp, 26, UIWidgets.accent())
		rlbl.add_theme_font_override("font", HudKit.num())
		v.add_child(rlbl)
		var apply := Button.new()
		apply.text = "Set my FTP to %d W" % ftp
		apply.pressed.connect(func(): Settings.ftp = ftp; Settings.save_settings(); apply.text = "FTP saved")
		v.add_child(apply)
	if not can_save:
		v.add_child(UIWidgets.ink_label("Too short to keep (under 30 seconds).", 16, UIWidgets.INK_MUTED))
		var back := Button.new()
		back.text = "Back to menu"
		back.pressed.connect(func(): closed.emit())
		v.add_child(back)
		return
	# Keep it or not: nothing is written until Save ride (main._save_ride).
	_choice = HBoxContainer.new()
	_choice.add_theme_constant_override("separation", 12)
	v.add_child(_choice)
	var save := Button.new()
	save.text = "SAVE RIDE"
	save.add_theme_font_size_override("font_size", 28)
	save.custom_minimum_size = Vector2(320, 62)
	UIWidgets.style_primary_button(save)
	save.pressed.connect(func(): save_requested.emit())
	_choice.add_child(save)
	var discard := Button.new()
	discard.text = "Discard"
	discard.custom_minimum_size = Vector2(0, 62)
	discard.pressed.connect(func():
		if discard.text == "Discard":
			discard.text = "Discard this ride for good?"   # second press does it
		else:
			closed.emit())
	_choice.add_child(discard)
	save.call_deferred("grab_focus")
	# After saving: where the file is, the Intervals.icu upload, and the way back.
	_after = VBoxContainer.new()
	_after.add_theme_constant_override("separation", 8)
	_after.visible = false
	v.add_child(_after)
	_saved_label = UIWidgets.ink_label("", 15, UIWidgets.INK_MUTED)
	_saved_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_saved_label.custom_minimum_size = Vector2(700, 0)
	_after.add_child(_saved_label)
	_up_label = UIWidgets.ink_label("", 16, UIWidgets.INK_MUTED)
	_up_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_up_label.custom_minimum_size = Vector2(700, 0)
	_up_label.visible = false
	_after.add_child(_up_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_after.add_child(row)
	var done := Button.new()
	done.text = "Back to menu"
	done.pressed.connect(func(): closed.emit())
	row.add_child(done)
	var open := Button.new()
	open.text = "Open rides folder"
	open.pressed.connect(func():
		if _saved_path != "":
			OS.shell_open(_saved_path.get_base_dir()))
	row.add_child(open)
	_up_btn = Button.new()
	_up_btn.text = "Upload to Intervals.icu"
	_up_btn.visible = Settings.intervals_api_key != ""
	_up_btn.pressed.connect(func(): upload_requested.emit())
	row.add_child(_up_btn)

## The ride file has been written (path), or couldn't be ("").
func set_saved(path: String) -> void:
	if not is_instance_valid(_choice) or not is_instance_valid(_after):
		return
	if path == "":
		_saved_label.text = "The ride file could not be written."
		_saved_label.add_theme_color_override("font_color", Color("c0392b"))
		_after.visible = true
		return
	_saved_path = path
	_choice.visible = false
	_after.visible = true
	_saved_label.add_theme_color_override("font_color", Color("1f7a44"))
	_saved_label.text = "Ride saved: " + path

## How the Intervals.icu upload stands: state "busy", "ok", "fail" or "note" (not sent, can still be).
func set_upload(text: String, state: String) -> void:
	if not is_instance_valid(_up_label) or not is_instance_valid(_up_btn):
		return
	_up_label.text = text
	_up_label.visible = text != ""
	_up_label.add_theme_color_override("font_color", Color("1f7a44") if state == "ok"
		else (Color("c0392b") if state == "fail" else UIWidgets.INK_MUTED))
	_up_btn.disabled = state == "busy"
	_up_btn.visible = state != "ok" and Settings.intervals_api_key != ""
	_up_btn.text = "Try the upload again" if state == "fail" else "Upload to Intervals.icu"
