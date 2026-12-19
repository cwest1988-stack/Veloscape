class_name Hud
extends Control
## In-ride HUD: a standalone Hammerhead Karoo 3–inspired pixel-art cycle computer
## with customizable screens, swappable telemetry fields, live GPS map, auto-CLIMBER
## drawer, and on-device field customiser. Keeps full ride controls via compact modals.

signal camera_pressed
signal camera_action(action: String, scale: float)
signal pause_pressed
signal devices_pressed      # the paused ride's DEVICES button (main opens the menu's Devices page)
signal end_pressed          # the pause screen's END RIDE
signal nudged(kind: String, value: float)   # trainer popover extras: "trim", "intensity", "virtual"
signal view_action(what: String)            # settings box: "night", "season"
signal trainer_changed(mode: String, difficulty: float, erg_watts: float)

const PixelComputer := preload("res://scripts/pixel_computer.gd")
const ComputerEditor := preload("res://scripts/computer_editor.gd")
const PixelFont := preload("res://scripts/pixel_font.gd")
const PixelShell := preload("res://scripts/pixel_shell.gd")

const K := HudKit.K
const M := 24.0
const GAP := 12.0
const HIST := 600

## Compatibility proxy so main.gd's P key (`hud.profile.window_m`) controls the computer's profile zoom.
class ProfileProxy extends RefCounted:
	var computer: Control
	var window_m := 0.0:
		set(v):
			window_m = v
			if computer != null:
				computer.profile_window_m = v
				computer.queue_redraw()

var state: RideState
var computer: Control
var gear_box: VirtualGearBox
var editor: Control
var profile := ProfileProxy.new()
var pause_menu := PauseMenu.new()
var trainer_pop := TrainerPop.new()
var settings_box := SettingsBox.new()
var street_tag := HudPanels.StreetTag.new()    # used only as a street-name lookup helper (stays hidden)
var night_now := false
var fps_l: Label

var _toast_t := 0.0
var _toast_max := 4.0
var _text_t := 0.0
var _journey_prof: WorldData = null
var _world: WorldData = null
var _trainer_choice := {"mode": "SIM", "difficulty": 0.5, "erg_watts": 190.0, "workout": false}

# Running 1 Hz telemetry accumulators
var _acc := {"p": 0.0, "hr": 0.0, "cad": 0.0, "v": 0.0, "t": 0.0}
var _h_power := PackedFloat32Array()
var _sum_p := 0.0
var _n_p := 0
var _max_p := 0.0
var _sum_hr := 0.0
var _n_hr := 0
var _max_hr := 0.0
var _sum_cad := 0.0
var _n_cad := 0
var _np4 := 0.0
var _n_np := 0
var _kj := 0.0
var _coins := 0
var _coin_mult := 1.0


## Pause screen pop-up Pixel Mobile Phone (triggered from computer's pause button / Space / Esc).
## Sleek portrait 112x200 (4x = 448x800) smartphone displaying ALL live ride stats + app buttons!
class PauseMenu extends HudKit.Box:
	signal chosen(what: String)
	const SHELL_W := 112
	const SHELL_H := 200
	const SCR_X0 := 7
	const SCR_Y0 := 7
	const SCR_X1 := 105
	const SCR_Y1 := 193
	const SCALE_PX := 4
	const W := 448.0 / HudKit.K
	const ITEMS := [
		["resume", "RESUME RIDE"],
		["fields", "DATA FIELDS"],
		["trainer", "TRAINER"],
		["devices", "DEVICES"],
		["settings", "SETTINGS"],
		["end", "END RIDE"],
	]
	var computer: Control = null
	var btns := {}

	func _init() -> void:
		super()
		bg.visible = false
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_STOP
		for it in ITEMS:
			var what := str(it[0])
			var b := Button.new()
			b.text = str(it[1])
			PixelShell.style_px_button(b, what == "resume", true, what == "end")
			b.pressed.connect(func(): chosen.emit(what))
			add_child(b)
			btns[what] = b

	func height() -> float:
		return float(SHELL_H * SCALE_PX)

	func _lcd_rect() -> Rect2:
		return Rect2(SCR_X0 * SCALE_PX, SCR_Y0 * SCALE_PX, (SCR_X1 - SCR_X0) * SCALE_PX, (SCR_Y1 - SCR_Y0) * SCALE_PX)

	func _is_day() -> bool:
		return computer == null or bool(computer.is_day_theme())

	func restyle() -> void:
		bg.visible = false
		var day := _is_day()
		var sr := _lcd_rect()
		var pad := 10.0
		var gap := 8.0
		var full_w := sr.size.x - pad * 2.0
		var half_w := floorf((full_w - gap) * 0.5)
		var y0 := sr.position.y + 68.0 + 468.0

		# Full-width RESUME RIDE hero button
		var r_btn: Button = btns["resume"]
		r_btn.position = Vector2(sr.position.x + pad, y0)
		r_btn.size = Vector2(full_w, 46.0)
		PixelShell.style_px_button(r_btn, true, day, false)

		# 2x2 middle buttons: DATA FIELDS / TRAINER / DEVICES / SETTINGS
		var mid := ["fields", "trainer", "devices", "settings"]
		for i in mid.size():
			var b: Button = btns[mid[i]]
			var col := i % 2
			var row := i / 2
			b.position = Vector2(sr.position.x + pad + float(col) * (half_w + gap), y0 + 54.0 + float(row) * 48.0)
			b.size = Vector2(half_w, 40.0)
			PixelShell.style_px_button(b, false, day, false)

		# Full-width red END RIDE button above home bar
		var e_btn: Button = btns["end"]
		e_btn.position = Vector2(sr.position.x + pad, y0 + 150.0)
		e_btn.size = Vector2(full_w, 40.0)
		PixelShell.style_px_button(e_btn, false, day, true)
		queue_redraw()

	func _draw() -> void:
		var day := _is_day()
		var tex := PixelShell.get_phone_texture(SHELL_W, SHELL_H, SCR_X0, SCR_Y0, SCR_X1, SCR_Y1, false)
		draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)
		var sr := _lcd_rect()
		draw_rect(sr, Color("eef4f8") if day else Color("101720"))

		var dt := Time.get_time_dict_from_system()
		var clk := "%02d:%02d" % [int(dt["hour"]), int(dt["minute"])]
		PixelShell.draw_phone_status_bar(self, Rect2(sr.position.x, sr.position.y, sr.size.x, 32.0), 2.0, clk, day)

		# App header bar
		var hdr := Rect2(sr.position.x, sr.position.y + 32.0, sr.size.x, 30.0)
		draw_rect(hdr, Color("293c50") if day else Color("182330"))
		draw_rect(Rect2(hdr.position.x, hdr.end.y - 2.0, hdr.size.x, 2.0), Color("101720"))
		PixelFont.draw(self, Vector2(hdr.position.x + 10.0, hdr.position.y + 8.0), "RIDE PAUSED", 2.0, Color("ffd66b"))
		var el_txt := HudKit.time_text(computer.state.elapsed_time) if (computer != null and computer.state != null) else "0:00:00"
		PixelFont.draw(self, Vector2(hdr.position.x, hdr.position.y + 8.0), el_txt, 2.0, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, hdr.size.x - 10.0)

		# 2x6 ALL RIDE STATS live dashboard inside the portrait smartphone screen!
		var stat_ids := [
			"time", "distance",
			"elevation", "speed_avg",
			"power_avg", "power_np",
			"power_max", "kj",
			"hr_avg", "cadence_avg",
			"tss", "coins",
		]
		var gx := sr.position.x + 8.0
		var gy := sr.position.y + 68.0
		var gw := sr.size.x - 16.0
		var gh := 456.0
		var cols := 2
		var rows := 6
		var cw := gw / float(cols)
		var ch := gh / float(rows)
		for i in stat_ids.size():
			var c := i % cols
			var r := i / cols
			var cell := Rect2(gx + floorf(float(c) * cw), gy + floorf(float(r) * ch), ceilf(cw), ceilf(ch))
			var d: Dictionary = computer.eval_stat(stat_ids[i]) if computer != null else {"label": stat_ids[i].to_upper(), "value": "--", "unit": ""}
			var zc: Color = d.get("zone_color", Color(0, 0, 0, 0))
			var use_z := computer != null and bool(computer.config.get("zone_colors", true)) and zc.a > 0.01
			PixelShell.draw_stat_cell(self, cell, str(d.get("label", "")), str(d.get("value", "--")), str(d.get("unit", "")), day, zc if use_z else Color(0, 0, 0, 0))

		PixelShell.draw_phone_home_bar(self, sr, day)


## Trainer pop-up Pixel Mobile Phone (SIM / ERG / FREE + intensity / resistance trim / virtual power).
class TrainerPop extends HudKit.Box:
	signal changed(mode: String, difficulty: float, erg_watts: float)
	signal nudged(kind: String, value: float)
	signal closed
	const SHELL_W := 104
	const SHELL_H := 168
	const SCR_X0 := 7
	const SCR_Y0 := 7
	const SCR_X1 := 97
	const SCR_Y1 := 161
	const SCALE_PX := 4
	const MODES := ["SIM", "ERG", "FREE"]
	const W := 416.0 / HudKit.K
	const ROW := 54.0
	var mode := "SIM"
	var difficulty := 0.5
	var erg_watts := 190.0
	var workout := false
	var trim := NAN
	var intensity := NAN
	var virtual := NAN
	var note := ""
	var seg := HudKit.Seg.new()
	var diff := HudKit.Slide.new()
	var erg := HudKit.Slide.new()
	var trim_step := HudKit.Stepper.new()
	var int_step := HudKit.Stepper.new()
	var virt := HudKit.Slide.new()
	var close_btn := Button.new()

	func _init() -> void:
		super()
		bg.visible = false
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_STOP
		for c in [seg, diff, erg, trim_step, int_step, virt, close_btn]:
			add_child(c)
		seg.setup(MODES, 0)
		diff.hi = 100.0
		diff.step = 5.0
		erg.lo = 80.0
		erg.hi = 400.0
		erg.step = 5.0
		trim_step.lo = -4.0
		trim_step.hi = 4.0
		trim_step.step = 0.5
		trim_step.decimals = 1
		int_step.lo = 50.0
		int_step.hi = 150.0
		int_step.step = 5.0
		virt.hi = 600.0
		virt.step = 10.0
		close_btn.text = "CLOSE"
		PixelShell.style_px_button(close_btn, true, false)
		for c in [trim_step, int_step, virt]:
			(c as Control).visible = false
		seg.changed.connect(func(i): mode = MODES[i]; sync(); changed.emit(mode, difficulty, erg_watts))
		diff.changed.connect(func(v): difficulty = v / 100.0; queue_redraw(); changed.emit(mode, difficulty, erg_watts))
		erg.changed.connect(func(v): erg_watts = v; queue_redraw(); changed.emit(mode, difficulty, erg_watts))
		trim_step.changed.connect(func(v): trim = v; nudged.emit("trim", v))
		int_step.changed.connect(func(v): intensity = v; nudged.emit("intensity", v))
		virt.changed.connect(func(v): virtual = v; queue_redraw(); nudged.emit("virtual", v))
		close_btn.pressed.connect(func(): closed.emit())

	func _lcd_rect() -> Rect2:
		return Rect2(SCR_X0 * SCALE_PX, SCR_Y0 * SCALE_PX, (SCR_X1 - SCR_X0) * SCALE_PX, (SCR_Y1 - SCR_Y0) * SCALE_PX)

	func load_from(t: Dictionary) -> void:
		mode = str(t.get("mode", "SIM"))
		difficulty = float(t.get("difficulty", 0.5))
		erg_watts = float(t.get("erg_watts", 190.0))
		workout = bool(t.get("workout", false))
		sync()

	func sync() -> void:
		seg.select(maxi(MODES.find(mode), 0))
		diff.value = roundf(difficulty * 100.0)
		erg.value = clampf(erg_watts, erg.lo, erg.hi)
		diff.visible = mode == "SIM"
		erg.visible = mode == "ERG"
		diff.queue_redraw()
		erg.queue_redraw()
		queue_redraw()

	static func _same(a: float, b: float) -> bool:
		return (is_nan(a) and is_nan(b)) or (not is_nan(a) and not is_nan(b) and is_equal_approx(a, b))

	func set_extras(t: float, i: float, v: float) -> bool:
		if virt._drag and not is_nan(v):
			v = virtual
		if _same(t, trim) and _same(i, intensity) and _same(v, virtual):
			return false
		var rows := _extra_rows().size()
		trim = t
		intensity = i
		virtual = v
		trim_step.visible = not is_nan(trim)
		int_step.visible = not is_nan(intensity)
		virt.visible = not is_nan(virtual)
		if trim_step.visible:
			trim_step.value = trim
		if int_step.visible:
			int_step.value = intensity
		if virt.visible:
			virt.value = clampf(virtual, virt.lo, virt.hi)
		for c in [trim_step, int_step, virt]:
			(c as Control).queue_redraw()
		queue_redraw()
		if _extra_rows().size() != rows:
			return true
		_lay_rows()
		return false

	func set_note(text: String) -> bool:
		if text == note:
			return false
		var grew := (text == "") != (note == "")
		note = text
		queue_redraw()
		if grew:
			_lay_rows()
		return grew

	func _note_h() -> float:
		return 20.0 if note != "" else 0.0

	func _extra_rows() -> Array:
		var out: Array = []
		if not is_nan(intensity):
			out.append(["INTENSITY %", int_step])
		if not is_nan(trim):
			out.append(["RESIST %", trim_step])
		if not is_nan(virtual):
			out.append(["POWER", virt])
		return out

	func height() -> float:
		return float(SHELL_H * SCALE_PX)

	func _lay_rows() -> void:
		var sr := _lcd_rect()
		var y := sr.position.y + 186.0 + _note_h()
		for r in _extra_rows():
			var c: Control = r[1]
			c.position = Vector2(sr.end.x - 166.0, y)
			c.size = Vector2(154.0, 42.0)
			c.queue_redraw()
			y += ROW
		trim_step._lay()
		int_step._lay()

	func restyle() -> void:
		bg.visible = false
		var sr := _lcd_rect()
		close_btn.position = Vector2(sr.position.x + 12.0, sr.end.y - 60.0)
		close_btn.size = Vector2(sr.size.x - 24.0, 40.0)
		PixelShell.style_px_button(close_btn, true, false)
		seg.position = Vector2(sr.position.x + 12.0, sr.position.y + 74.0)
		seg.size = Vector2(sr.size.x - 24.0, 44.0)
		seg._lay()
		for s in [diff, erg]:
			(s as Control).position = Vector2(sr.end.x - 166.0, sr.position.y + 130.0)
			(s as Control).size = Vector2(154.0, 42.0)
			(s as Control).queue_redraw()
		_lay_rows()
		queue_redraw()

	func _draw() -> void:
		var tex := PixelShell.get_phone_texture(SHELL_W, SHELL_H, SCR_X0, SCR_Y0, SCR_X1, SCR_Y1, false)
		draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)
		var sr := _lcd_rect()
		draw_rect(sr, Color("111924"))
		var dt := Time.get_time_dict_from_system()
		PixelShell.draw_phone_status_bar(self, Rect2(sr.position.x, sr.position.y, sr.size.x, 32.0), 2.0, "%02d:%02d" % [int(dt["hour"]), int(dt["minute"])], false)
		var hdr := Rect2(sr.position.x, sr.position.y + 32.0, sr.size.x, 30.0)
		draw_rect(hdr, Color("1b2a3b"))
		PixelFont.draw(self, Vector2(hdr.position.x + 12.0, hdr.position.y + 8.0), "TRAINER CONTROL", 2.0, Color("ffd66b"))
		PixelFont.draw(self, Vector2(hdr.position.x, hdr.position.y + 8.0), mode, 2.0, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, hdr.size.x - 12.0)

		var x0 := sr.position.x + 12.0
		var y := sr.position.y + 144.0
		match mode:
			"SIM":
				PixelFont.draw(self, Vector2(x0, y), "DIFF %d%%" % int(round(difficulty * 100.0)), 2.0, Color.WHITE)
			"ERG":
				PixelFont.draw(self, Vector2(x0, y), "TGT %dW" % int(round(erg_watts)), 2.0, Color.WHITE)
			_:
				PixelFont.draw(self, Vector2(x0, y), "FLAT ROAD MODE", 2.0, Color("9db2c8"))
		if note != "":
			y += 24.0
			PixelFont.draw(self, Vector2(x0, y), PixelFont.fit(note.to_upper(), 1.0, sr.size.x - 24.0), 1.0, Color("ffd66b"))
		var ry := sr.position.y + 200.0 + _note_h()
		for r in _extra_rows():
			var lbl := str(r[0])
			if r[1] == virt:
				lbl = "PWR %dW" % int(round(virtual))
			PixelFont.draw(self, Vector2(x0, ry), lbl, 2.0, Color.WHITE)
			ry += ROW
		if workout:
			PixelFont.draw(self, Vector2(x0, sr.end.y - 82.0), "WORKOUT TARGET ACTIVE", 1.0, Color("ffd66b"))
		PixelShell.draw_phone_home_bar(self, sr, false)


## In-ride Ride Settings pop-up Pixel Mobile Phone (FTP, Weight, Units, FPS, Night, Season).
class SettingsBox extends HudKit.Box:
	signal changed
	signal closed
	signal action(what: String)
	const SHELL_W := 112
	const SHELL_H := 200
	const SCR_X0 := 7
	const SCR_Y0 := 7
	const SCR_X1 := 105
	const SCR_Y1 := 193
	const SCALE_PX := 4
	const W := 448.0 / HudKit.K
	const ROW := 70.0
	const ROWS := ["FTP (W)", "WEIGHT (KG)", "UNITS", "FRAME RATE", "NIGHT RIDE", "SEASON", "TYPEFACE"]
	var night := false
	var c_fps := HudKit.Check.new()
	var c_night := HudKit.Check.new()
	var season_btn := Button.new()
	var font_btn := Button.new()
	var close_btn := Button.new()
	var ftp := HudKit.Stepper.new()
	var weight := HudKit.Stepper.new()
	var units := HudKit.Seg.new()

	func _init() -> void:
		super()
		bg.visible = false
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		mouse_filter = Control.MOUSE_FILTER_STOP
		close_btn.text = "CLOSE"
		PixelShell.style_px_button(close_btn, true, false)
		PixelShell.style_px_button(season_btn, false, false)
		PixelShell.style_px_button(font_btn, false, false)
		ftp.lo = 50.0
		ftp.hi = 600.0
		weight.lo = 30.0
		weight.hi = 200.0
		weight.step = 0.5
		weight.decimals = 1
		for c in [close_btn, ftp, weight, units, c_fps, c_night, season_btn, font_btn]:
			add_child(c)
		c_fps.toggled.connect(func(on): Settings.show_fps = on; changed.emit())
		c_night.toggled.connect(func(_on): action.emit("night"))
		season_btn.pressed.connect(func(): action.emit("season"))
		font_btn.pressed.connect(func():
			var idx := Settings.UI_FONTS.find(str(Settings.ui_font))
			Settings.ui_font = Settings.UI_FONTS[(idx + 1) % Settings.UI_FONTS.size()]
			HudKit.apply_font_choice()
			sync()
			changed.emit())
		units.setup(["METRIC", "IMPERIAL"], 0)
		close_btn.pressed.connect(func(): closed.emit())
		ftp.changed.connect(func(v): Settings.ftp = int(round(v)); changed.emit())
		weight.changed.connect(func(v): Settings.rider_mass = v; changed.emit())
		units.changed.connect(func(i): Settings.units = "imperial" if i == 1 else "metric"; changed.emit())

	func _lcd_rect() -> Rect2:
		return Rect2(SCR_X0 * SCALE_PX, SCR_Y0 * SCALE_PX, (SCR_X1 - SCR_X0) * SCALE_PX, (SCR_Y1 - SCR_Y0) * SCALE_PX)

	func height() -> float:
		return float(SHELL_H * SCALE_PX)

	func sync() -> void:
		ftp.value = float(Settings.ftp)
		weight.value = float(Settings.rider_mass)
		units.select(1 if HudKit.imperial() else 0)
		c_fps.checked = Settings.show_fps
		c_night.checked = night
		season_btn.text = str(Settings.season_mode).to_upper()
		var fi := maxi(0, Settings.UI_FONTS.find(str(Settings.ui_font)))
		font_btn.text = str(Settings.UI_FONT_NAMES[fi]).to_upper()
		if Settings.low():
			c_night.visible = false
			season_btn.visible = false
		for c in get_children():
			(c as CanvasItem).queue_redraw()
		queue_redraw()

	func _row_y(i: int) -> float:
		return _lcd_rect().position.y + 72.0 + float(i) * ROW

	func restyle() -> void:
		bg.visible = false
		var sr := _lcd_rect()
		var x1 := sr.end.x - 14.0
		close_btn.position = Vector2(sr.position.x + 14.0, sr.end.y - 62.0)
		close_btn.size = Vector2(sr.size.x - 28.0, 42.0)
		PixelShell.style_px_button(close_btn, true, false)
		PixelShell.style_px_button(season_btn, false, false)
		PixelShell.style_px_button(font_btn, false, false)
		var wide := [[ftp, 174.0, 0], [weight, 174.0, 1], [units, 196.0, 2], [c_fps, 44.0, 3], [c_night, 44.0, 4], [season_btn, 154.0, 5], [font_btn, 174.0, 6]]
		for w in wide:
			var c: Control = w[0]
			c.position = Vector2(x1 - float(w[1]), _row_y(int(w[2])) + 16.0)
			c.size = Vector2(float(w[1]), 42.0)
			c.queue_redraw()
		ftp._lay()
		weight._lay()
		units._lay()
		queue_redraw()

	func _draw() -> void:
		var tex := PixelShell.get_phone_texture(SHELL_W, SHELL_H, SCR_X0, SCR_Y0, SCR_X1, SCR_Y1, false)
		draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)
		var sr := _lcd_rect()
		draw_rect(sr, Color("111924"))
		var dt := Time.get_time_dict_from_system()
		PixelShell.draw_phone_status_bar(self, Rect2(sr.position.x, sr.position.y, sr.size.x, 32.0), 2.0, "%02d:%02d" % [int(dt["hour"]), int(dt["minute"])], false)
		var hdr := Rect2(sr.position.x, sr.position.y + 32.0, sr.size.x, 30.0)
		draw_rect(hdr, Color("1b2a3b"))
		PixelFont.draw(self, Vector2(hdr.position.x + 12.0, hdr.position.y + 8.0), "RIDE SETTINGS", 2.0, Color("ffd66b"))
		var x0 := sr.position.x + 14.0
		for i in ROWS.size():
			var y := _row_y(i)
			if i > 0:
				draw_rect(Rect2(x0, y, sr.size.x - 28.0, 2.0), Color("243242"))
			PixelFont.draw(self, Vector2(x0, y + 30.0), ROWS[i], 2.0, Color.WHITE)
			if (i == 4 or i == 5) and Settings.low():
				PixelFont.draw(self, Vector2(sr.end.x - 160.0, y + 32.0), "OFF (LOW PWR)", 1.0, Color("8ca3ba"))
		PixelShell.draw_phone_home_bar(self, sr, false)


## Compact chunky pixel-art virtual gear indicator box perched directly above the cycling computer
## (exact same width) when riding with a Zwift Hub + Zwift Click controller.
class VirtualGearBox extends Control:
	const SHELL_W := PixelComputer.SHELL_W
	const SHELL_H := 16
	const BX0 := 4
	const BX1 := SHELL_W - 5
	static var _pod_tex: ImageTexture = null

	var computer: Control = null
	var gear := 12
	var flash_t := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	func _scale_px() -> int:
		if computer == null:
			return 4
		return maxi(3, int(round(computer.unit_size_px().x / float(SHELL_W))))

	func box_size_px() -> Vector2:
		var sc := _scale_px()
		return Vector2(SHELL_W * sc, SHELL_H * sc)

	static func _get_pod_texture() -> ImageTexture:
		if _pod_tex != null:
			return _pod_tex
		var w := SHELL_W
		var h := SHELL_H
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		var ink := Color("0f141a")
		var rim_hi := Color("637180")
		var body_hi := Color("495461")
		var body_mid := Color("363f4a")
		var body_lo := Color("252c35")
		var recess := Color("171d24")
		var by0 := 1
		var by1 := h - 2
		var cut := 3
		var in_box := func(x: int, y: int, x0: int, y0: int, x1: int, y1: int, c: int) -> int:
			if x < x0 or x > x1 or y < y0 or y > y1:
				return -1
			var dl := x - x0
			var dr := x1 - x
			var dt := y - y0
			var db := y1 - y
			var d_e := mini(mini(dl, dr), mini(dt, db))
			var d_tl := dl + dt - c
			var d_tr := dr + dt - c
			var d_bl := dl + db - c
			var d_br := dr + db - c
			return mini(d_e, mini(mini(d_tl, d_tr), mini(d_bl, d_br)))
		# Drop shadow
		for y in h:
			for x in w:
				if in_box.call(x - 1, y - 1, BX0, by0, BX1, by1, cut) >= 0:
					img.set_pixel(x, y, Color(0, 0, 0, 0.34))
		# Outer beveled pixel chassis matching PixelComputer width (BX0..BX1)
		for y in h:
			for x in w:
				var d: int = in_box.call(x, y, BX0, by0, BX1, by1, cut)
				if d < 0:
					continue
				if d == 0:
					img.set_pixel(x, y, ink)
				elif d == 1:
					if y <= by0 + 2 or x <= BX0 + 2:
						img.set_pixel(x, y, rim_hi)
					else:
						img.set_pixel(x, y, body_lo)
				elif d == 2:
					if y <= by0 + 3 or x <= BX0 + 3:
						img.set_pixel(x, y, body_hi)
					else:
						img.set_pixel(x, y, body_mid)
				else:
					img.set_pixel(x, y, recess)
		# Crisp transparent LCD window inside the bezel (x = 8..75, y = 4..11)
		for y in range(4, h - 4):
			for x in range(8, w - 8):
				img.set_pixel(x, y, Color(0, 0, 0, 0))
		_pod_tex = ImageTexture.create_from_image(img)
		return _pod_tex

	func _draw() -> void:
		var sc := float(_scale_px())
		var day := computer == null or bool(computer.is_day_theme())
		var sr := Rect2(8.0 * sc, 4.0 * sc, float(SHELL_W - 16) * sc, float(SHELL_H - 8) * sc)
		var bg_col := Color("eef4f8") if day else Color("101720")
		if flash_t > 0.01:
			bg_col = bg_col.lerp(Color("ffe4b5") if day else Color("2b2316"), clampf(flash_t * 2.2, 0.0, 0.75))
		draw_rect(sr, bg_col)

		# Thin 1-art-pixel segmented gear bar along bottom edge of LCD
		var bar_h := sc
		var bar_y := sr.end.y - bar_h
		draw_rect(Rect2(sr.position.x, bar_y, sr.size.x, bar_h), Color("d5dfe8") if day else Color("1c2836"))
		var frac := clampf(float(gear) / float(Devices.VIRTUAL_GEAR_MAX), 0.0, 1.0)
		var fill_w := floorf(sr.size.x * frac / sc) * sc
		draw_rect(Rect2(sr.position.x, bar_y, fill_w, bar_h), Color("f07324"))

		# Crisp pixel shell bezel on top of LCD edges
		draw_texture_rect(_get_pod_texture(), Rect2(Vector2.ZERO, size), false)

		# Content inside LCD above the bottom gear bar
		var ink := Color("101720") if day else Color("edf4fa")
		var muted := Color("566778") if day else Color("8598ac")
		var mid_h := sr.size.y - bar_h
		var lbl_s := maxf(1.0, floorf(sc * 0.5))
		var num_s := maxf(2.0, floorf(sc * 0.75))

		# Left: orange Zwift-Click pip + "GEAR"
		var pip_sz := sc * 2.0
		var pip_x := sr.position.x + sc * 2.0
		var pip_y := sr.position.y + floorf((mid_h - pip_sz) * 0.5)
		draw_rect(Rect2(pip_x, pip_y, pip_sz, pip_sz), Color("f07324"))
		var lbl_y := sr.position.y + floorf((mid_h - 7.0 * lbl_s) * 0.5)
		PixelFont.draw(self, Vector2(pip_x + pip_sz + sc * 2.0, lbl_y), "GEAR", lbl_s, muted)

		# Right: chunky Karoo display gear number + subtle "/24"
		var suf := "/%d" % Devices.VIRTUAL_GEAR_MAX
		var suf_w := PixelFont.measure(suf, lbl_s, false)
		var g_txt := str(gear)
		var g_w := PixelFont.measure(g_txt, num_s, true)
		var rx := sr.end.x - sc * 2.0
		var suf_x := rx - suf_w
		var g_x := suf_x - sc * 1.5 - g_w
		var num_y := sr.position.y + floorf((mid_h - 8.0 * num_s) * 0.5)
		var g_col := Color("d95b14") if (flash_t > 0.01 and day) else (Color("ff9b4a") if flash_t > 0.01 else ink)
		PixelFont.draw(self, Vector2(g_x, num_y), g_txt, num_s, g_col, HORIZONTAL_ALIGNMENT_LEFT, -1.0, true)
		PixelFont.draw(self, Vector2(suf_x, lbl_y + lbl_s), suf, lbl_s, muted)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = UIWidgets.make_theme()

	# Hidden helper for street-name lookups
	street_tag.visible = false
	add_child(street_tag)

	# The sole in-ride HUD: Karoo 3–inspired pixel cycle computer
	computer = PixelComputer.new()
	add_child(computer)
	profile.computer = computer

	# Compact virtual gear box directly above the cycling computer (only when connected to Zwift Click)
	gear_box = VirtualGearBox.new()
	gear_box.computer = computer
	gear_box.gear = Devices.virtual_gear
	gear_box.visible = Devices.has_zwift_click()
	add_child(gear_box)
	Devices.virtual_gear_changed.connect(func(g: int):
		if gear_box != null:
			gear_box.gear = g
			gear_box.flash_t = 0.45
			gear_box.queue_redraw())

	# Live Screen & Field / Stats / Options Pop-up Bike Computer
	editor = ComputerEditor.new()
	editor.computer = computer
	editor.visible = false
	add_child(editor)

	# Modal pop-up Bike Computers (hidden during normal riding)
	pause_menu.computer = computer
	for p in [pause_menu, trainer_pop, settings_box]:
		add_child(p)
		(p as Control).visible = false

	fps_l = UIWidgets.label("", 12, UIWidgets.MUTED)
	fps_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fps_l)

	# Wire computer actions
	computer.camera_pressed.connect(func(): camera_pressed.emit())
	computer.camera_action.connect(func(act: String, sc: float): camera_action.emit(act, sc))
	computer.pause_pressed.connect(func(): pause_pressed.emit())
	computer.trainer_pressed.connect(toggle_trainer)
	computer.settings_pressed.connect(toggle_settings)
	computer.map_zoom_cycled.connect(cycle_map_zoom)
	computer.map_zoom_stepped.connect(step_map_zoom)
	computer.edit_toggled.connect(func(on: bool):
		editor.visible = on
		if on:
			editor.refresh()
			_layout())
	computer.field_slot_clicked.connect(func(_sc: int, slot: int):
		if editor.visible:
			editor.select_slot(slot))
	computer.screen_changed.connect(func(_idx: int):
		if editor.visible:
			editor.refresh())

	# Wire editor actions
	editor.layout_changed.connect(_layout)
	editor.closed.connect(func(): computer.set_edit_mode(false))
	editor.ride_settings_requested.connect(toggle_settings)
	editor.trainer_requested.connect(toggle_trainer)

	# Wire modal popovers
	pause_menu.chosen.connect(_pause_choice)
	trainer_pop.changed.connect(func(m, d, e): trainer_changed.emit(m, d, e))
	trainer_pop.nudged.connect(func(kind, v): nudged.emit(kind, v))
	trainer_pop.closed.connect(_close_trainer)
	settings_box.action.connect(func(what): view_action.emit(what))
	settings_box.closed.connect(func(): settings_box.visible = false)
	settings_box.changed.connect(_settings_changed)

	resized.connect(_layout)
	_layout()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode
		if kc == KEY_BRACKETLEFT or kc == KEY_Q:
			computer.next_screen(-1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_BRACKETRIGHT or kc == KEY_TAB:
			computer.next_screen(1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_E:
			computer.set_edit_mode(not computer.edit_mode)
			get_viewport().set_input_as_handled()
		elif kc >= KEY_1 and kc <= KEY_8:
			var idx := kc - KEY_1
			if idx < computer.screens().size():
				computer.set_screen_index(idx)
				get_viewport().set_input_as_handled()


func _layout() -> void:
	var w := size.x
	var h := size.y
	var m := M * K

	# Place the pixel cycle computer in the chosen corner (+ optional Zwift Hub/Click gear box directly above)
	var usz: Vector2 = computer.unit_size_px()
	var pos_mode := str(computer.config.get("position", "bottom_right"))
	var gsz: Vector2 = gear_box.box_size_px() if gear_box != null else Vector2.ZERO
	var g_vis := gear_box != null and gear_box.visible
	var g_gap := 6.0
	var cpos := Vector2.ZERO
	match pos_mode:
		"bottom_left":
			cpos = Vector2(m, h - m - usz.y)
		"top_right":
			cpos = Vector2(w - m - usz.x, m + (gsz.y + g_gap if g_vis else 0.0))
		_:
			cpos = Vector2(w - m - usz.x, h - m - usz.y)
	computer.position = cpos.round()
	computer.size = usz
	computer.queue_redraw()
	if gear_box != null:
		gear_box.position = Vector2(computer.position.x, round(computer.position.y - gsz.y - g_gap))
		gear_box.size = gsz
		gear_box.queue_redraw()

	# Place the Options & Data Fields Pop-up Bike Computer neatly alongside the HUD unit
	var esz: Vector2 = ComputerEditor.popup_size_px()
	var ew := esz.x
	var eh := esz.y
	var ex := (cpos.x + usz.x + 16.0) if pos_mode == "bottom_left" else (cpos.x - ew - 16.0)
	ex = clampf(ex, m, maxf(m, w - m - ew))
	var ey := clampf(cpos.y + usz.y - eh, m, maxf(m, h - m - eh))
	editor.position = Vector2(round(ex), round(ey))
	editor.size = Vector2(ew, eh)

	# Place pop-up Bike Computers
	var pw := float(PauseMenu.SHELL_W * PauseMenu.SCALE_PX)
	var ph := pause_menu.height()
	pause_menu.place(round((w - pw) * 0.5), round((h - ph) * 0.5), pw, ph)
	_place_trainer_pop()
	var sw := float(SettingsBox.SHELL_W * SettingsBox.SCALE_PX)
	var sh := settings_box.height()
	settings_box.place(round((w - sw) * 0.5), round((h - sh) * 0.5), sw, sh)
	fps_l.position = Vector2(m, 6.0)


func _place_trainer_pop() -> void:
	var m := M * K
	var th := trainer_pop.height()
	var tw := float(TrainerPop.SHELL_W * TrainerPop.SCALE_PX)
	var pos_mode := str(computer.config.get("position", "bottom_right"))
	var tx := (computer.position.x + computer.size.x + 14.0) if pos_mode == "bottom_left" else (computer.position.x - tw - 14.0)
	tx = clampf(tx, m, maxf(m, size.x - m - tw))
	var ty := clampf(computer.position.y + computer.size.y - th, m, maxf(m, size.y - m - th))
	trainer_pop.place(round(tx), round(ty), tw, th)


func _settings_changed() -> void:
	Settings.save_settings()
	restyle_all()


func restyle_all() -> void:
	_text_t = 0.0
	HudKit.apply_font_choice()
	if computer != null and computer.map_view != null:
		var is_velo := _world != null and (_world.kind == "velodrome" or str(_world.manifest.get("kind", "")) == "velodrome")
		var velo_zoom := 235.0 if (_world != null and _world.length > 350.0) else 135.0
		computer.map_view.zoom_m = velo_zoom if is_velo else float(Settings.hud_map_zoom)
	_layout()
	for p in [pause_menu, trainer_pop, settings_box]:
		(p as HudKit.Box).restyle()
	if computer != null:
		computer.queue_redraw()
		if computer.get("_overlay") != null:
			(computer.get("_overlay") as CanvasItem).queue_redraw()
	if gear_box != null:
		gear_box.queue_redraw()


func activate_workout_view() -> void:
	if computer != null and computer.has_method("activate_workout_screen"):
		computer.call("activate_workout_screen")


# --------------------------------------------------------------------------- minimap zoom
func cycle_map_zoom() -> void:
	_set_map_zoom((_map_zoom_index() + 1) % HudPanels.MapView.ZOOMS.size())


func step_map_zoom(dir: int) -> void:
	_set_map_zoom(clampi(_map_zoom_index() + dir, 0, HudPanels.MapView.ZOOMS.size() - 1))


func _map_zoom_index() -> int:
	var best := 0
	for i in HudPanels.MapView.ZOOMS.size():
		if absf(float(HudPanels.MapView.ZOOMS[i]) - float(Settings.hud_map_zoom)) < absf(float(HudPanels.MapView.ZOOMS[best]) - float(Settings.hud_map_zoom)):
			best = i
	return best


func _set_map_zoom(i: int) -> void:
	var m := float(HudPanels.MapView.ZOOMS[i])
	if is_equal_approx(m, float(Settings.hud_map_zoom)):
		return
	Settings.hud_map_zoom = m
	Settings.save_settings()
	if computer != null and computer.map_view != null:
		computer.map_view.zoom_m = m
		computer.map_view.queue_redraw()


# --------------------------------------------------------------------------- popovers
func toggle_trainer() -> void:
	trainer_pop.visible = not trainer_pop.visible
	if trainer_pop.visible:
		trainer_pop.load_from(_trainer_choice)
		_place_trainer_pop()
	_pad_refocus()


func _close_trainer() -> void:
	if trainer_pop.visible:
		toggle_trainer()


func set_trainer_extras(trim: float, intensity: float, virtual: float) -> void:
	var was: bool = trainer_pop.workout
	trainer_pop.workout = bool(_trainer_choice["workout"])
	if trainer_pop.set_extras(trim, intensity, virtual) or was != trainer_pop.workout:
		_place_trainer_pop()


func set_trainer_note(text: String) -> void:
	if trainer_pop.set_note(text):
		_place_trainer_pop()


func _pause_choice(what: String) -> void:
	match what:
		"resume":
			pause_pressed.emit()
		"fields":
			pause_pressed.emit()
			if computer != null:
				computer.set_edit_mode(true)
		"trainer":
			toggle_trainer()
		"end":
			end_pressed.emit()
		"devices":
			devices_pressed.emit()
		"settings":
			toggle_settings()


func toggle_settings() -> void:
	settings_box.visible = not settings_box.visible
	if settings_box.visible:
		sync_settings()
	_pad_refocus()


func sync_settings() -> void:
	settings_box.night = night_now
	settings_box.sync()


func close_popovers() -> bool:
	var was: bool = trainer_pop.visible or settings_box.visible or (computer != null and bool(computer.edit_mode))
	if trainer_pop.visible:
		toggle_trainer()
	settings_box.visible = false
	if computer != null and bool(computer.edit_mode):
		computer.set_edit_mode(false)
	_pad_refocus()
	return was


func set_trainer_choice(mode: String, difficulty: float, erg_watts: float, workout_now: bool) -> void:
	var c := _trainer_choice
	var differs := str(c["mode"]) != mode or absf(float(c["difficulty"]) - difficulty) > 0.001 \
		or absf(float(c["erg_watts"]) - erg_watts) > 0.5 or bool(c["workout"]) != workout_now
	_trainer_choice = {"mode": mode, "difficulty": difficulty, "erg_watts": erg_watts, "workout": workout_now}
	if differs and trainer_pop.visible:
		trainer_pop.load_from(_trainer_choice)


# --------------------------------------------------------------------------- ride API (main.gd)
func set_world(w: WorldData) -> void:
	_world = w
	street_tag.set_world(w)
	street_tag.visible = false
	if computer != null:
		computer.set_world_data(_journey_prof if _journey_prof != null else w)
		if computer.map_view != null:
			computer.map_view.set_world(w)


func set_journey(overview: WorldData) -> void:
	_journey_prof = overview
	if computer != null:
		if overview != null:
			computer.world = overview
		if computer.map_view != null:
			computer.map_view.set_journey(overview)
		computer.queue_redraw()


func journey_shift(shift: Vector3) -> void:
	if computer != null and computer.map_view != null:
		computer.map_view.shift_view(Vector2(shift.x, shift.z))


func set_coins(coins: int, mult: float) -> void:
	_coins = coins
	_coin_mult = mult
	if computer != null:
		computer.metrics["coins"] = coins
		computer.metrics["coin_mult"] = mult


func toast(text: String, secs := 4.0) -> void:
	_toast_t = secs
	_toast_max = maxf(secs, 0.5)
	if computer != null:
		computer.toast_text = text
		computer.toast_alpha = 1.0
		computer.queue_redraw()


func set_paused(p: bool) -> void:
	pause_menu.visible = p
	if p:
		pause_menu.restyle()
	if computer != null:
		computer.queue_redraw()
	if gear_box != null:
		gear_box.queue_redraw()
	_pad_refocus()


# --------------------------------------------------------------------------- game controller
func pad_panel() -> Control:
	for c in [settings_box, trainer_pop, pause_menu, editor]:
		if c != null and (c as Control).visible:
			return c
	return null


func _pad_refocus() -> void:
	var p := pad_panel()
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if p == null:
		if f != null and is_ancestor_of(f):
			f.release_focus()
		return
	if f == null or not p.is_ancestor_of(f) or not f.is_visible_in_tree():
		HudKit.pad_focus(p)


func pad_nav(dir: Vector2) -> bool:
	var p := pad_panel()
	if p == null:
		return false
	var f := get_viewport().gui_get_focus_owner()
	if f == null or not p.is_ancestor_of(f) or not f.is_visible_in_tree():
		HudKit.pad_focus(p, true)
		return true
	var here := f.get_global_rect().get_center()
	var best: Control = null
	var best_d := INF
	for c in _pad_targets(p, []):
		if c == f:
			continue
		var r: Rect2 = c.get_global_rect()
		var d := r.get_center() - here
		var along := d.dot(dir)
		if along < 4.0:
			continue
		var side := absf(d.dot(Vector2(-dir.y, dir.x)))
		var score := along + side * 2.5
		if score < best_d:
			best_d = score
			best = c
	if best != null:
		best.grab_focus()
	return true


func _pad_targets(n: Node, out: Array) -> Array:
	for ch in n.get_children():
		if ch is Control and (ch as Control).is_visible_in_tree():
			var c := ch as Control
			if c.focus_mode == Control.FOCUS_ALL and c.mouse_filter != Control.MOUSE_FILTER_IGNORE:
				out.append(c)
			_pad_targets(c, out)
	return out


func reset_stats() -> void:
	for k in _acc:
		_acc[k] = 0.0
	_h_power = PackedFloat32Array()
	_sum_p = 0.0
	_n_p = 0
	_max_p = 0.0
	_sum_hr = 0.0
	_n_hr = 0
	_max_hr = 0.0
	_sum_cad = 0.0
	_n_cad = 0
	_np4 = 0.0
	_n_np = 0
	_kj = 0.0
	_coins = 0
	_coin_mult = 1.0
	_text_t = 0.0
	_toast_t = 0.0
	state = null
	if computer != null:
		computer.state = null
		computer.toast_text = ""
		computer.toast_alpha = 0.0
		computer.climber_drawer_dismissed = false
		computer.climber_drawer_expanded = false
		computer.metrics = {
			"avg_p": 0.0, "np": 0.0, "max_p": 0.0, "avg_hr": 0.0, "max_hr": 0.0,
			"avg_cad": 0.0, "avg_spd": 0.0, "kj": 0.0, "if_val": 0.0, "tss": 0.0,
			"coins": 0, "coin_mult": 1.0,
			"power_hist": PackedFloat32Array(),
		}
		if computer.map_view != null:
			computer.map_view.snap()
	street_tag.snap()
	street_tag.visible = false
	close_popovers()
	set_paused(false)
	restyle_all()


func update_ride(dt: float, st: RideState) -> void:
	state = st
	if computer != null:
		computer.state = st
	if not st.paused and st.started:
		_sample(dt, st.power, float(st.hr) if st.hr != null else 0.0, float(st.cadence) if st.cadence != null else 0.0, st.speed)
	if street_tag.has_names:
		street_tag.update(st.route_s)
		street_tag.visible = false
		if computer != null:
			computer.street_name = street_tag.shown
	if _toast_t > 0.0:
		_toast_t -= dt
		if computer != null:
			computer.toast_alpha = clampf(_toast_t, 0.0, 1.0)
			if _toast_t <= 0.0:
				computer.toast_text = ""
	_text_t -= dt
	if _text_t <= 0.0:
		_text_t = 0.20
		if computer != null:
			var imp := HudKit.imperial()
			var avg_spd := (st.distance / maxf(st.elapsed_time, 1.0)) * (2.23694 if imp else 3.6) if st.elapsed_time > 1.0 else 0.0
			computer.metrics["avg_spd"] = avg_spd
			computer.metrics["coins"] = _coins
			computer.metrics["coin_mult"] = _coin_mult
			computer.queue_redraw()
	if gear_box != null:
		var want_g := Devices.has_zwift_click()
		if gear_box.visible != want_g:
			gear_box.visible = want_g
			_layout()
		if want_g:
			var dirty := gear_box.gear != Devices.virtual_gear
			gear_box.gear = Devices.virtual_gear
			if gear_box.flash_t > 0.0:
				gear_box.flash_t = maxf(0.0, gear_box.flash_t - dt)
				dirty = true
			if dirty:
				gear_box.queue_redraw()
	fps_l.text = "%d fps" % Engine.get_frames_per_second() if Settings.show_fps else ""


func _sample(dt: float, power: float, hr: float, cad: float, v: float) -> void:
	_kj += power * dt / 1000.0
	_acc["p"] += power * dt
	_acc["hr"] += hr * dt
	_acc["cad"] += cad * dt
	_acc["v"] += v * dt
	_acc["t"] += dt
	if _acc["t"] < 1.0:
		return
	var t: float = _acc["t"]
	var p: float = _acc["p"] / t
	var h: float = _acc["hr"] / t
	var c: float = _acc["cad"] / t
	_h_power = _pushed(_h_power, p)
	for k in _acc:
		_acc[k] = 0.0
	_sum_p += p
	_n_p += 1
	_max_p = maxf(_max_p, p)
	if h > 0.0:
		_sum_hr += h
		_n_hr += 1
		_max_hr = maxf(_max_hr, h)
	if c > 0.0:
		_sum_cad += c
		_n_cad += 1
	if _h_power.size() >= 30:
		var r := 0.0
		for i in range(_h_power.size() - 30, _h_power.size()):
			r += _h_power[i]
		r /= 30.0
		_np4 += r * r * r * r
		_n_np += 1
	if computer != null:
		var avg := _sum_p / maxf(float(_n_p), 1.0)
		var np_v := pow(_np4 / maxf(float(_n_np), 1.0), 0.25) if _n_np > 0 else avg
		var ftp := maxf(float(Settings.ftp), 1.0)
		var if_v := np_v / ftp if np_v > 0.0 else 0.0
		var el := state.elapsed_time if state != null else float(_n_p)
		var tss_v := (el * np_v * if_v) / (ftp * 3600.0) * 100.0 if if_v > 0.0 else 0.0
		computer.metrics["avg_p"] = avg
		computer.metrics["np"] = np_v
		computer.metrics["max_p"] = _max_p
		computer.metrics["avg_hr"] = (_sum_hr / float(_n_hr)) if _n_hr > 0 else 0.0
		computer.metrics["max_hr"] = _max_hr
		computer.metrics["avg_cad"] = (_sum_cad / float(_n_cad)) if _n_cad > 0 else 0.0
		computer.metrics["kj"] = _kj
		computer.metrics["if_val"] = if_v
		computer.metrics["tss"] = tss_v
		computer.metrics["power_hist"] = _h_power


static func _pushed(arr: PackedFloat32Array, v: float) -> PackedFloat32Array:
	arr.append(v)
	if arr.size() > HIST:
		arr.remove_at(0)
	return arr


func sync_camera_info(info: Dictionary, persist := false) -> void:
	if computer != null:
		computer.set_camera_info(info, persist)


func toggle_camera_panel() -> void:
	if computer != null:
		computer.set_camera_panel_open(not computer.camera_panel_open)


func layout_report() -> Dictionary:
	var out := {"size": [size.x, size.y], "issues": [], "rects": {}}
	if computer != null and computer.visible:
		var r := Rect2(computer.position, computer.size)
		out["rects"]["computer"] = [snappedf(r.position.x, 0.1), snappedf(r.position.y, 0.1), snappedf(r.size.x, 0.1), snappedf(r.size.y, 0.1)]
	return out


func test_click(what: String) -> void:
	match what:
		"camera":
			camera_pressed.emit()
		"trainer":
			toggle_trainer()
		"pause":
			pause_pressed.emit()
		"gear", "settings":
			toggle_settings()
		"edit":
			computer.set_edit_mode(not computer.edit_mode)
		"next":
			computer.next_screen(1)
		"prev":
			computer.next_screen(-1)
		"close":
			settings_box.visible = false
		"pop_close":
			_close_trainer()
		"resume":
			_pause_choice("resume")
		"end":
			_pause_choice("end")
		"devices":
			_pause_choice("devices")


## "m:ss", or "h:mm:ss" from an hour up (summary.gd uses it).
static func _fmt_time(sec: float) -> String:
	var s := int(maxf(sec, 0.0))
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s % 3600) / 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]
