class_name Summary
extends PanelContainer
## End-of-ride summary displayed inside a wide chunky pixel-art Bike Computer!
## Keeps the exact public API (show_stats, show_badge, show_note, set_saved, set_upload, signals).

signal closed
signal upload_requested
signal save_requested

const PixelFont := preload("res://scripts/pixel_font.gd")
const PixelShell := preload("res://scripts/pixel_shell.gd")

const SHELL_W := 204
const SHELL_H := 134
const SCR_X0 := 10
const SCR_Y0 := 7
const SCR_X1 := 196
const SCR_Y1 := 127
const SCALE_PX := 4

var _up_label: Label
var _up_btn: Button
var _choice: HBoxContainer
var _after: VBoxContainer
var _saved_label: Label
var _saved_path := ""

var _box: VBoxContainer
var _stats_view: Control
var _stat_rows: Array = []
var _route_name := ""
var _ride_time_txt := "0:00"


func _lcd_rect() -> Rect2:
	return Rect2(SCR_X0 * SCALE_PX, SCR_Y0 * SCALE_PX, (SCR_X1 - SCR_X0) * SCALE_PX, (SCR_Y1 - SCR_Y0) * SCALE_PX)


func _draw() -> void:
	var tex := PixelShell.get_phone_texture(SHELL_W, SHELL_H, SCR_X0, SCR_Y0, SCR_X1, SCR_Y1, true)
	draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)
	var sr := _lcd_rect()
	draw_rect(sr, Color("eef4f8"))
	PixelShell.draw_status_bar(self, Rect2(sr.position.x, sr.position.y, sr.size.x, 28.0), 2.0,
		"RIDE COMPLETE · " + _route_name.to_upper(), _ride_time_txt, true)
	PixelShell.draw_phone_home_bar(self, sr, true)


func _px_lbl(txt: String, col: Color, sz := 14) -> Label:
	var l := Label.new()
	l.text = txt
	l.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	l.add_theme_font_override("font", PixelFont.ui_font())
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_color", col)
	return l


func show_badge(ev: Dictionary) -> void:
	if _box == null:
		return
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var tr := TextureRect.new()
	tr.texture = preload("res://scripts/badges.gd").badge_texture(str(ev.get("region", "")), true, 96)
	tr.custom_minimum_size = Vector2(48, 48)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	h.add_child(tr)
	var vv := VBoxContainer.new()
	var t := float(ev.get("time", 0.0))
	var m := int(t) / 60
	var journey: bool = ev.get("journey", false)
	vv.add_child(_px_lbl("JOURNEY COMPLETE" if journey else ("BADGE EARNED" if ev.get("first", false) else "SUMMIT REACHED"), Color("b86b00"), 14))
	if journey:
		vv.add_child(_px_lbl("%s - 100%% RIDDEN" % str(ev.get("name", "")).to_upper(), Color("101720"), 14))
	else:
		vv.add_child(_px_lbl("%s - %d:%04.1f" % [str(ev.get("name", "")).to_upper(), m, t - m * 60], Color("101720"), 14))
	h.add_child(vv)
	_box.add_child(h)
	_box.move_child(h, 0)


func show_note(text: String) -> void:
	if _box == null or not is_instance_valid(_stats_view):
		return
	var l := _px_lbl(text.to_upper(), Color("33485c"), 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	_box.add_child(l)
	_box.move_child(l, _stats_view.get_index() + 1)


func show_stats(st: Dictionary, route_name: String, can_save: bool, ramp_test: bool) -> void:
	_saved_path = ""
	_route_name = route_name
	_ride_time_txt = Hud._fmt_time(st.get("time", 0.0))
	for c in get_children():
		c.queue_free()

	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var sb := StyleBoxEmpty.new()
	var sr := _lcd_rect()
	var w := float(SHELL_W * SCALE_PX)
	var h := float(SHELL_H * SCALE_PX)
	sb.content_margin_left = sr.position.x + 12.0
	sb.content_margin_top = sr.position.y + 34.0
	sb.content_margin_right = (w - sr.end.x) + 12.0
	sb.content_margin_bottom = (h - sr.end.y) + 18.0
	add_theme_stylebox_override("panel", sb)
	UIWidgets.place(self, 0.5, 0.5, -w * 0.5, -h * 0.5, w, h)
	custom_minimum_size = Vector2(w, h)
	size = Vector2(w, h)
	queue_redraw()

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	_box = v

	var imp := HudKit.imperial()
	var dist_val := float(st.get("distance", 0.0)) / (1609.344 if imp else 1000.0)
	var spd_val := float(st.get("avg_speed", 0.0)) * (2.23694 if imp else 3.6)
	var asc_val := int(round(float(st.get("ascent", 0.0)) * (3.28084 if imp else 1.0)))
	var coins_val := int(st.get("coin_balance", int(st.get("base_coins", 0)) + int(st.get("climbing_coins", 0))))

	_stat_rows = [
		["TIME", _ride_time_txt, ""],
		["DIST", "%.2f" % dist_val, "mi" if imp else "km"],
		["ELEV", "+%d" % asc_val, "ft" if imp else "m"],
		["AVG SPD", "%.1f" % spd_val, "mph" if imp else "km/h"],
		["AVG PWR", "%d" % int(st.get("avg_power", 0.0)), "W"],
		["NP", "%d" % int(st.get("np", 0.0)), "W"],
		["MAX PWR", "%d" % int(st.get("max_power", 0.0)), "W"],
		["WORK", "%d" % int(st.get("kj", 0.0)), "kJ"],
		["IF", "%.2f" % float(st.get("if", 0.0)), ""],
		["TSS", "%d" % int(st.get("tss", 0.0)), ""],
		["AVG HR", ("%d" % int(st["avg_hr"])) if float(st.get("avg_hr", 0.0)) > 0.0 else "--", "bpm"],
		["AVG CAD", "%d" % int(st.get("avg_cadence", 0.0)), "rpm"],
		["BEST 1M", "%d" % int(st.get("best_1min", 0.0)), "W"],
		["BEST 5M", "%d" % int(st.get("best_5min", 0.0)), "W"],
		["BEST 20M", "%d" % int(st.get("best_20min", 0.0)), "W"],
		["COINS", "%d" % coins_val, "CR"],
	]

	_stats_view = Control.new()
	_stats_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stats_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stats_view.custom_minimum_size = Vector2(0, 326)
	_stats_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_stats_view.draw.connect(_draw_stats_grid)
	v.add_child(_stats_view)

	if st.has("base_coins"):
		var coin_txt := "COINS: %d BASE + %d CLIMB + %d CHALL | %s" % [
			int(st["base_coins"]), int(st["climbing_coins"]), int(st.get("challenge_coins", 0)),
			"SAVE FAILED" if st.get("coin_save_failed", false) else "%d TOTAL" % int(st["coin_balance"]),
		]
		v.add_child(_px_lbl(coin_txt, Color("1d3042"), 14))

	if ramp_test and float(st.get("best_1min", 0.0)) > 0.0:
		var ftp := int(round(float(st["best_1min"]) * 0.75))
		var rh := HBoxContainer.new()
		rh.add_theme_constant_override("separation", 10)
		rh.add_child(_px_lbl("RAMP TEST EST FTP: %d W" % ftp, Color("b86b00"), 14))
		var apply := Button.new()
		apply.text = "SET FTP %dW" % ftp
		PixelShell.style_px_button(apply, true, true)
		apply.pressed.connect(func(): Settings.ftp = ftp; Settings.save_settings(); apply.text = "FTP SAVED")
		rh.add_child(apply)
		v.add_child(rh)

	if not can_save:
		v.add_child(_px_lbl("TOO SHORT TO KEEP (UNDER 30 SECONDS).", Color("3c4f63"), 14))
		var back := Button.new()
		back.text = "BACK TO MENU"
		back.custom_minimum_size = Vector2(200, 44)
		PixelShell.style_px_button(back, true, true)
		back.pressed.connect(func(): closed.emit())
		v.add_child(back)
		return

	_choice = HBoxContainer.new()
	_choice.add_theme_constant_override("separation", 10)
	v.add_child(_choice)

	var save := Button.new()
	save.text = "SAVE RIDE"
	save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save.custom_minimum_size = Vector2(0, 46)
	PixelShell.style_px_button(save, true, true)
	save.pressed.connect(func(): save_requested.emit())
	_choice.add_child(save)

	var discard := Button.new()
	discard.text = "DISCARD"
	discard.custom_minimum_size = Vector2(180, 46)
	PixelShell.style_px_button(discard, false, true, true)
	discard.pressed.connect(func():
		if discard.text == "DISCARD":
			discard.text = "CONFIRM DISCARD?"
		else:
			closed.emit())
	_choice.add_child(discard)
	save.call_deferred("grab_focus")

	_after = VBoxContainer.new()
	_after.add_theme_constant_override("separation", 6)
	_after.visible = false
	v.add_child(_after)
	_saved_label = _px_lbl("", Color("1f7a44"), 14)
	_saved_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_after.add_child(_saved_label)
	_up_label = _px_lbl("", Color("33485c"), 14)
	_up_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_up_label.visible = false
	_after.add_child(_up_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_after.add_child(row)
	var done := Button.new()
	done.text = "BACK TO MENU"
	done.custom_minimum_size = Vector2(0, 40)
	done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	PixelShell.style_px_button(done, true, true)
	done.pressed.connect(func(): closed.emit())
	row.add_child(done)
	var open := Button.new()
	open.text = "RIDES FOLDER"
	open.custom_minimum_size = Vector2(0, 40)
	open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	PixelShell.style_px_button(open, false, true)
	open.pressed.connect(func():
		if _saved_path != "":
			OS.shell_open(_saved_path.get_base_dir()))
	row.add_child(open)
	_up_btn = Button.new()
	_up_btn.text = "UPLOAD INTERVALS"
	_up_btn.custom_minimum_size = Vector2(0, 40)
	_up_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	PixelShell.style_px_button(_up_btn, false, true)
	_up_btn.visible = Settings.intervals_api_key != ""
	_up_btn.pressed.connect(func(): upload_requested.emit())
	row.add_child(_up_btn)


func _draw_stats_grid() -> void:
	if _stats_view == null or _stat_rows.is_empty():
		return
	var cols := 4
	var rows := 4
	var cw := _stats_view.size.x / float(cols)
	var ch := _stats_view.size.y / float(rows)
	for i in mini(_stat_rows.size(), cols * rows):
		var it: Array = _stat_rows[i]
		var c := i % cols
		var r := i / cols
		var rect := Rect2(floorf(float(c) * cw), floorf(float(r) * ch), ceilf(cw), ceilf(ch))
		PixelShell.draw_stat_cell(_stats_view, rect, str(it[0]), str(it[1]), str(it[2]), true)


func set_saved(path: String) -> void:
	if not is_instance_valid(_choice) or not is_instance_valid(_after):
		return
	if path == "":
		_saved_label.text = "RIDE FILE COULD NOT BE WRITTEN."
		_saved_label.add_theme_color_override("font_color", Color("c0392b"))
		_after.visible = true
		return
	_saved_path = path
	_choice.visible = false
	_after.visible = true
	_saved_label.add_theme_color_override("font_color", Color("1f7a44"))
	_saved_label.text = "SAVED: " + path.get_file().to_upper()


func set_upload(text: String, state: String) -> void:
	if not is_instance_valid(_up_label) or not is_instance_valid(_up_btn):
		return
	_up_label.text = text.to_upper()
	_up_label.visible = text != ""
	_up_label.add_theme_color_override("font_color", Color("1f7a44") if state == "ok"
		else (Color("c0392b") if state == "fail" else Color("33485c")))
	_up_btn.disabled = state == "busy"
	_up_btn.visible = state != "ok" and Settings.intervals_api_key != ""
	_up_btn.text = "RETRY UPLOAD" if state == "fail" else "UPLOAD INTERVALS"
