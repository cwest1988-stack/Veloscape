class_name Hud
extends Control
## In-ride heads-up display: cel-shaded panels over the 3D view, laid out in a 1600x900 reference
## frame with a 24 px safe-area margin (hud_kit.gd explains the scaling), for 16:9 up to 20:9.
##
##   top left     climb / segment card (only on a climb), workout card (only during a workout)
##   top centre   speed, distance, climbed, ride time
##   beside bike  rider box: power bar, power, W/kg + zone, heart rate, cadence
##   top right    minimap, gradient
##   bottom       trainer + sensors | elevation profile | camera, trainer, pause buttons
##
## It reads everything from one RideState (ride_state.gd) that main.gd fills in; nothing here is
## worked out from the devices or the route directly. Panels live in hud_panels.gd.
## Optional extra: four rolling 3-minute charts (Settings.hud_charts, off by default).

signal camera_pressed
signal pause_pressed
signal devices_pressed      # the paused ride's DEVICES button (main opens the menu's Devices page)
signal end_pressed          # the pause screen's END RIDE
signal nudged(kind: String, value: float)   # the trainer popover's extra controls: "trim" (%), "intensity" (%), "virtual" (W)
signal view_action(what: String)            # the settings box: "night" (on / off), "season" (the next one)
signal trainer_changed(mode: String, difficulty: float, erg_watts: float)

const K := HudKit.K
const M := 24.0              # safe-area margin
const GAP := 12.0
const BOTTOM_H := 92.0         # the bottom row (TV style, 8 Dec 2026; was 156)
const HIST := 600            # seconds of chart history

var state: RideState
var strip := HudPanels.Strip.new()
var climb := HudPanels.ClimbCard.new()
var workout_card := HudPanels.WorkoutCard.new()
var rider_box := HudPanels.RiderBox.new()
var map_panel := HudPanels.MapPanel.new()
var grad := HudPanels.GradientPanel.new()
var street_tag := HudPanels.StreetTag.new()     # street name under the minimap
var trainer := HudPanels.TrainerPanel.new()
var profile := HudPanels.ProfilePanel.new()
var buttons := HudPanels.ButtonsPanel.new()
var pause_menu := PauseMenu.new()
var night_now := false       # main.gd keeps it: the settings box's Night riding tick
var toast_note := HudPanels.Note.new()
var trainer_pop := TrainerPop.new()
var settings_box := SettingsBox.new()
var fps_l: Label
var power_chart: UIWidgets.TimeChart
var hr_chart: UIWidgets.TimeChart
var cad_chart: UIWidgets.TimeChart
var speed_chart: UIWidgets.TimeChart

var _toast_t := 0.0
var _text_t := 0.0
var _tick := -1
var _rider_pos := Vector2(-1, -1)
var _climb_shown := false
var _climb_h := HudPanels.ClimbCard.H     # the race card's height (reference px): grows with its rows
var _climb_tween: Tween
# One sample per second for the charts.
var _acc := {"p": 0.0, "hr": 0.0, "cad": 0.0, "v": 0.0, "t": 0.0}
var _h_power := PackedFloat32Array()
var _h_hr := PackedFloat32Array()
var _h_cad := PackedFloat32Array()
var _h_speed := PackedFloat32Array()
var _sum_p := 0.0
var _n_p := 0
var _sum_hr := 0.0
var _n_hr := 0
var _max_hr := 0.0
var _np4 := 0.0              # running sum of (30 s rolling power)^4, for normalised power
var _n_np := 0


## The pause screen (owner, 21 Nov 2026: "i want the full UI to be useable without a keyboard. so no more
## pressing esc. have an end button"): what Space, Esc, D and S did, as buttons.
class PauseMenu extends HudKit.Box:
	signal chosen(what: String)
	const W := 320.0
	const TOP := 78.0
	const BTN_H := 52.0
	const ITEMS := [["resume", "RESUME"], ["end", "END RIDE"], ["devices", "DEVICES"], ["settings", "SETTINGS"]]
	var btns := {}

	func _init() -> void:
		super()
		bg.skew = 0.0            # popovers stay square (a tall slanted card leans too far)
		mouse_filter = Control.MOUSE_FILTER_STOP
		for it in ITEMS:
			var what := str(it[0])
			var b := HudKit.TextButton.new()
			b.text = str(it[1])
			b.px = 17.0
			b.selected = what == "resume"
			b.pressed.connect(func(): chosen.emit(what))
			add_child(b)
			btns[what] = b

	func height() -> float:
		return (TOP + ITEMS.size() * (BTN_H + 10.0) + 10.0) * HudKit.K

	func restyle() -> void:
		bg.fill = HudKit.modal_fill()
		super()
		var k := HudKit.K
		var y := TOP * k
		for it in ITEMS:
			var b: HudKit.TextButton = btns[str(it[0])]
			b.position = Vector2(20.0 * k, y)
			b.size = Vector2(size.x - 40.0 * k, BTN_H * k)
			b._changed()
			y += (BTN_H + 10.0) * k

	func _draw() -> void:
		var k := HudKit.K
		HudKit.text_c(self, HudKit.num(), size.x * 0.5, 50.0 * k, "PAUSED", 38, Color.WHITE)
		# the TV stripe under it (accent / white / blue), as on the menus
		var w := 120.0 * k
		var x := size.x * 0.5 - w * 0.5
		var parts := [[0.58, HudKit.accent()], [0.14, Color(1, 1, 1, 0.95)], [0.28, HudKit.BLUE]]
		for pt in parts:
			var pw: float = (w - 6.0 * k) * float(pt[0])
			draw_colored_polygon(HudKit.para(Rect2(x, 58.0 * k, pw, 4.0 * k)), pt[1])
			x += pw + 3.0 * k


## Popover above the buttons: SIM / ERG / FREE, with the difficulty or the ERG target, and under them
## whatever Up / Down would change on a keyboard right now, as controls: a little more / less resistance,
## a workout's intensity, the power of a rider with no power meter.
class TrainerPop extends HudKit.Box:
	signal changed(mode: String, difficulty: float, erg_watts: float)
	signal nudged(kind: String, value: float)
	signal closed
	const MODES := ["SIM", "ERG", "FREE"]
	const W := 300.0
	const ROW := 52.0
	var mode := "SIM"
	var difficulty := 0.5
	var erg_watts := 190.0
	var workout := false         # a workout is setting the target right now
	var trim := NAN              # resistance trim, % of gradient (NAN = not on offer now)
	var intensity := NAN         # a workout's intensity, %
	var virtual := NAN           # the power of a rider with no power meter, W
	var note := ""               # under the mode line: the bridge lifting small hills onto the trainer's drag
	var seg := HudKit.Seg.new()
	var diff := HudKit.Slide.new()
	var erg := HudKit.Slide.new()
	var trim_step := HudKit.Stepper.new()
	var int_step := HudKit.Stepper.new()
	var virt := HudKit.Slide.new()
	var close_btn := HudKit.TextButton.new()

	func _init() -> void:
		super()
		bg.skew = 0.0            # popovers stay square (a tall slanted card leans too far)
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
		close_btn.text = "Close"
		for c in [trim_step, int_step, virt]:
			(c as Control).visible = false
		seg.changed.connect(func(i): mode = MODES[i]; sync(); changed.emit(mode, difficulty, erg_watts))
		diff.changed.connect(func(v): difficulty = v / 100.0; queue_redraw(); changed.emit(mode, difficulty, erg_watts))
		erg.changed.connect(func(v): erg_watts = v; queue_redraw(); changed.emit(mode, difficulty, erg_watts))
		trim_step.changed.connect(func(v): trim = v; nudged.emit("trim", v))
		int_step.changed.connect(func(v): intensity = v; nudged.emit("intensity", v))
		virt.changed.connect(func(v): virtual = v; queue_redraw(); nudged.emit("virtual", v))
		close_btn.pressed.connect(func(): closed.emit())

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

	## What is on offer now and its values (NAN = not shown). True when the box's height has changed.
	func set_extras(t: float, i: float, v: float) -> bool:
		if virt._drag and not is_nan(v):
			v = virtual                     # the rider is dragging it: theirs wins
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

	## The line under the mode line ("" = none). True when the box's height has changed.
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
		return 22.0 if note != "" else 0.0

	func _extra_rows() -> Array:
		var out: Array = []
		if not is_nan(intensity):
			out.append(["Intensity %", int_step])
		if not is_nan(trim):
			out.append(["Resistance %", trim_step])
		if not is_nan(virtual):
			out.append(["Power", virt])
		return out

	func height() -> float:
		return (172.0 + _note_h() + _extra_rows().size() * ROW + (22.0 if workout else 0.0)) * HudKit.K

	func _lay_rows() -> void:
		var k := HudKit.K
		var y := (110.0 + ROW + _note_h()) * k
		for r in _extra_rows():
			var c: Control = r[1]
			c.position = Vector2(size.x - 168.0 * k, y)
			c.size = Vector2(150.0 * k, 44.0 * k)
			c.queue_redraw()
			y += ROW * k
		trim_step._lay()
		int_step._lay()

	func restyle() -> void:
		bg.fill = HudKit.modal_fill()
		super()
		var k := HudKit.K
		close_btn.position = Vector2(size.x - 92.0 * k, 10.0 * k)
		close_btn.size = Vector2(76.0, 38.0) * k
		close_btn._changed()
		seg.position = Vector2(18.0, 54.0) * k
		seg.size = Vector2(size.x - 36.0 * k, 44.0 * k)
		seg._lay()
		for s in [diff, erg]:
			(s as Control).position = Vector2(size.x - 168.0 * k, 110.0 * k)
			(s as Control).size = Vector2(150.0 * k, 44.0 * k)
			(s as Control).queue_redraw()
		_lay_rows()

	func _draw() -> void:
		var k := HudKit.K
		HudKit.text(self, HudKit.num(), 18.0 * k, 40.0 * k, "TRAINER", 24, Color.WHITE)
		var y := 137.0 * k
		match mode:
			"SIM":
				var w := HudKit.text(self, HudKit.txt(), 18.0 * k, y, "Difficulty ", 14, Color.WHITE)
				HudKit.text(self, HudKit.bold(), 18.0 * k + w, y, "%d%%" % int(round(difficulty * 100.0)), 14, Color.WHITE)
			"ERG":
				var w := HudKit.text(self, HudKit.txt(), 18.0 * k, y, "Target ", 14, Color.WHITE)
				HudKit.text(self, HudKit.bold(), 18.0 * k + w, y, "%d W" % int(round(erg_watts)), 14, Color.WHITE)
			_:
				HudKit.text(self, HudKit.txt(), 18.0 * k, y, "The trainer feels like flat road.", 13, HudKit.LABEL)
		if note != "":
			y += _note_h() * k
			HudKit.text(self, HudKit.lbl(), 18.0 * k, y - 2.0 * k, note, 11, HudKit.LABEL)
		for r in _extra_rows():
			y += ROW * k
			var w2 := HudKit.text(self, HudKit.txt(), 18.0 * k, y, str(r[0]), 14, Color.WHITE)
			if r[1] == virt:
				HudKit.text(self, HudKit.bold(), 18.0 * k + w2 + 6.0 * k, y, "%d W" % int(round(virtual)), 14, Color.WHITE)
		if workout:
			HudKit.text(self, HudKit.lbl(), 18.0 * k, size.y - 14.0 * k, "A WORKOUT IS SETTING THE TARGET", 11, HudKit.LABEL)


## The in-ride settings: rider numbers, units and how the HUD looks. Writes straight to Settings.
class SettingsBox extends HudKit.Box:
	signal changed
	signal closed
	signal action(what: String)  # "night" (on / off), "season" (the next one): main.gd does them
	const W := 460.0
	const ROW := 52.0
	const TOP := 62.0            # y of the first row
	const ROWS := ["FTP (W)", "Weight (kg)", "Units", "Show minimap", "Show climb card", "Ride charts", "Panel opacity", "Accent colour",
		"Show frame rate", "Night riding", "Season"]
	const NOTE := ["Click the map to zoom it, and the profile for the next 5 km.",
		"Opacity stops at 60% so the text stays easy to read."]
	var night := false           # set by the HUD before sync()
	var c_fps := HudKit.Check.new()
	var c_night := HudKit.Check.new()
	var season_btn := HudKit.TextButton.new()
	var close_btn := HudKit.TextButton.new()
	var ftp := HudKit.Stepper.new()
	var weight := HudKit.Stepper.new()
	var units := HudKit.Seg.new()
	var c_map := HudKit.Check.new()
	var c_climb := HudKit.Check.new()
	var c_charts := HudKit.Check.new()
	var opacity := HudKit.Slide.new()
	var swatches: Array = []
	var picker := ColorPickerButton.new()

	func _init() -> void:
		super()
		bg.skew = 0.0            # popovers stay square (a tall slanted card leans too far)
		mouse_filter = Control.MOUSE_FILTER_STOP
		close_btn.text = "Close"
		ftp.lo = 50.0
		ftp.hi = 600.0
		weight.lo = 30.0
		weight.hi = 200.0
		weight.step = 0.5
		weight.decimals = 1
		opacity.lo = 0.6
		opacity.hi = 1.0
		opacity.step = 0.02
		for c in [close_btn, ftp, weight, units, c_map, c_climb, c_charts, opacity, picker, c_fps, c_night, season_btn]:
			add_child(c)
		c_fps.toggled.connect(func(on): Settings.show_fps = on; changed.emit())
		c_night.toggled.connect(func(_on): action.emit("night"))
		season_btn.pressed.connect(func(): action.emit("season"))
		units.setup(["Metric", "Imperial"], 0)
		for hex in HudKit.ACCENTS:
			var sw := HudKit.Swatch.new()
			sw.color = Color.html(hex)
			sw.pressed.connect(func(): _set_accent(hex))
			add_child(sw)
			swatches.append(sw)
		picker.edit_alpha = false
		picker.focus_mode = Control.FOCUS_NONE
		picker.color_changed.connect(func(c: Color): _set_accent("#" + c.to_html(false).to_upper()))
		close_btn.pressed.connect(func(): closed.emit())
		ftp.changed.connect(func(v): Settings.ftp = int(round(v)); changed.emit())
		weight.changed.connect(func(v): Settings.rider_mass = v; changed.emit())
		units.changed.connect(func(i): Settings.units = "imperial" if i == 1 else "metric"; changed.emit())
		c_map.toggled.connect(func(on): Settings.hud_minimap = on; changed.emit())
		c_climb.toggled.connect(func(on): Settings.hud_climb_card = on; changed.emit())
		c_charts.toggled.connect(func(on): Settings.hud_charts = on; changed.emit())
		opacity.changed.connect(func(v): Settings.hud_opacity = v; changed.emit())

	func height() -> float:
		return (TOP + ROWS.size() * ROW + 58.0) * HudKit.K

	func _set_accent(hex: String) -> void:
		Settings.hud_accent = hex
		sync()
		changed.emit()

	## Show what Settings holds now (they can also be changed in the main menu).
	func sync() -> void:
		ftp.value = float(Settings.ftp)
		weight.value = float(Settings.rider_mass)
		units.select(1 if HudKit.imperial() else 0)
		c_map.checked = Settings.hud_minimap
		c_climb.checked = Settings.hud_climb_card
		c_charts.checked = Settings.hud_charts
		opacity.value = clampf(float(Settings.hud_opacity), 0.6, 1.0)
		c_fps.checked = Settings.show_fps
		c_night.checked = night
		season_btn.text = str(Settings.season_mode).capitalize()
		season_btn._changed()
		if Settings.low():           # low power mode: always a summer afternoon (main.gd ignores both)
			c_night.visible = false
			season_btn.visible = false
		var now := HudKit.accent().to_html(false)
		for sw in swatches:
			(sw as HudKit.Swatch).selected = (sw as HudKit.Swatch).color.to_html(false) == now
		picker.color = HudKit.accent()
		for c in get_children():
			(c as CanvasItem).queue_redraw()
		queue_redraw()

	func _row_y(i: int) -> float:
		return (TOP + i * ROW) * HudKit.K

	func restyle() -> void:
		bg.fill = HudKit.modal_fill()
		super()
		var k := HudKit.K
		var x1 := size.x - 18.0 * k
		close_btn.position = Vector2(x1 - 84.0 * k, 12.0 * k)
		close_btn.size = Vector2(84.0, 44.0) * k
		close_btn._changed()
		var wide := [[ftp, 170.0, 0], [weight, 170.0, 1], [units, 210.0, 2], [c_map, 44.0, 3], [c_climb, 44.0, 4],
			[c_charts, 44.0, 5], [opacity, 190.0, 6], [c_fps, 44.0, 8], [c_night, 44.0, 9], [season_btn, 150.0, 10]]
		for w in wide:
			var c: Control = w[0]
			c.position = Vector2(x1 - float(w[1]) * k, _row_y(int(w[2])) + 4.0 * k)
			c.size = Vector2(float(w[1]), 44.0) * k
			c.queue_redraw()
		ftp._lay()
		weight._lay()
		units._lay()
		var x := x1 - 44.0 * k
		picker.position = Vector2(x, _row_y(7) + 8.0 * k)
		picker.size = Vector2(44.0, 36.0) * k
		for i in range(swatches.size() - 1, -1, -1):
			x -= 42.0 * k
			var sw: HudKit.Swatch = swatches[i]
			sw.position = Vector2(x, _row_y(7) + 4.0 * k)
			sw.size = Vector2(42.0, 44.0) * k
			sw.queue_redraw()

	func _draw() -> void:
		var k := HudKit.K
		var x0 := 18.0 * k
		HudKit.text(self, HudKit.num(), x0, 44.0 * k, "SETTINGS", 24, Color.WHITE)
		for i in ROWS.size():
			var y := _row_y(i)
			if i > 0:
				draw_rect(Rect2(x0, y, size.x - 36.0 * k, 1.0), Color(1, 1, 1, 0.07))
			var w := HudKit.text(self, HudKit.txt(), x0, y + 31.0 * k, ROWS[i], 14, Color.WHITE)
			if i == 6:
				HudKit.text(self, HudKit.bold(), x0 + w + 8.0 * k, y + 31.0 * k, "%d%%" % int(round(float(Settings.hud_opacity) * 100.0)), 14, Color.WHITE)
			if i >= 9 and Settings.low():
				HudKit.text(self, HudKit.txt(), size.x - 18.0 * k - 150.0 * k, y + 31.0 * k, "Off in low power mode", 12, HudKit.LABEL)
		var ny := _row_y(ROWS.size()) + 22.0 * k
		for line in NOTE:
			HudKit.text(self, HudKit.txt(), x0, ny, HudKit.fit(HudKit.txt(), line, 11.5, size.x - 36.0 * k), 11.5, HudKit.LABEL)
			ny += 17.0 * k


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = UIWidgets.make_theme()

	# Optional rolling charts (behind everything else).
	power_chart = _chart("POWER", "W", true)
	cad_chart = _chart("CADENCE", "rpm", false)
	hr_chart = _chart("HEART RATE", "bpm", false)
	speed_chart = _chart("SPEED", "km/h", false)
	power_chart.zone_colors = UIWidgets.POWER_ZONE_COLORS
	cad_chart.color = Color(0.75, 0.55, 1.0)
	cad_chart.floor_max = 110.0
	hr_chart.color = Color(1.0, 0.33, 0.36)
	hr_chart.zone_colors = UIWidgets.HR_ZONE_COLORS
	hr_chart.bands = true
	hr_chart.floor_max = 160.0
	hr_chart.y_min = 60.0
	speed_chart.color = Color(0.35, 0.85, 0.95)
	speed_chart.floor_max = 40.0

	for p in [climb, workout_card, strip, map_panel, grad, trainer, profile, buttons, rider_box, pause_menu, toast_note,
			trainer_pop, settings_box, street_tag]:
		add_child(p)
	street_tag.visible = false
	climb.visible = false
	workout_card.visible = false
	pause_menu.visible = false
	toast_note.visible = false
	trainer_pop.visible = false
	settings_box.visible = false
	pause_menu.chosen.connect(_pause_choice)

	fps_l = UIWidgets.label("", 12, UIWidgets.MUTED)
	fps_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fps_l)

	buttons.camera.pressed.connect(func(): camera_pressed.emit())
	buttons.pause.pressed.connect(func(): pause_pressed.emit())
	buttons.trainer.pressed.connect(toggle_trainer)
	trainer.gear.pressed.connect(toggle_settings)
	map_panel.tap.pressed.connect(cycle_map_zoom)
	map_panel.tap.wheel.connect(step_map_zoom)
	trainer_pop.changed.connect(func(m, d, e): trainer_changed.emit(m, d, e))
	trainer_pop.nudged.connect(func(kind, v): nudged.emit(kind, v))
	trainer_pop.closed.connect(_close_trainer)
	# (a click on the profile = the P key: the next 5 km, or the whole route again)
	profile.tap.pressed.connect(func(): profile.window_m = 0.0 if profile.window_m > 0.0 else 5000.0)
	settings_box.action.connect(func(what): view_action.emit(what))
	settings_box.closed.connect(func(): settings_box.visible = false)
	settings_box.changed.connect(_settings_changed)

	rider_box.reset()
	strip.set_stats(_stats(RideState.new()))
	resized.connect(_layout)
	_layout()

func _chart(title: String, unit: String, bars: bool) -> UIWidgets.TimeChart:
	var c := UIWidgets.TimeChart.new()
	c.title = title
	c.unit = unit
	c.bars = bars
	c.cel = true
	c.font_num = HudKit.num()
	c.font_text = HudKit.bold()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := HudKit.Bg.new()
	c.add_child(bg)
	c.resized.connect(func(): bg.fit(c.size))
	c.set_meta("bg", bg)
	add_child(c)
	return c

# --------------------------------------------------------------------------- layout
func _row_top() -> float:
	return size.y - (M + BOTTOM_H + GAP) * K

## A slanted panel h px tall whose bottom-left corner sits on the left margin: its x.
func _left_x(h: float) -> float:
	return M * K + HudKit.SKEW * h * 0.5

## The right column's panels sit along one slanted line from the map's top-right corner (on the right
## margin), like a TV graphic: x of a panel w x h whose top is at y.
func _col_x(y: float, w: float, h: float) -> float:
	return size.x - M * K - (y - M * K) * HudKit.SKEW - HudKit.SKEW * h * 0.5 - w

func _layout() -> void:
	var w := size.x
	var h := size.y
	var m := M * K
	var bh := BOTTOM_H * K
	var rt := h - m - bh
	# Bottom row: trainer | elevation profile | the three buttons.
	trainer.place(_left_x(bh), rt, HudPanels.TrainerPanel.W * K, bh)
	var bw := HudPanels.ButtonsPanel.W * K
	var bs := HudPanels.ButtonsPanel.B * K
	var bx := w - m - HudKit.SKEW * bs * 0.5 - bw
	buttons.place(bx, rt, bw, bh)
	var px := trainer.position.x + trainer.size.x + GAP * K
	var pr := bx - GAP * K + HudKit.SKEW * (bh - bs) * 0.5     # parallel slanted gaps
	profile.place(px, rt, maxf(pr - px, 100.0), bh)
	# Right column: minimap (when shown), the street name, then the gradient.
	var rw := HudPanels.MapPanel.W * K
	var ry := m
	map_panel.visible = Settings.hud_minimap
	if map_panel.visible:
		var mh := HudPanels.MapPanel.H * K
		map_panel.place(_col_x(ry, rw, mh), ry, rw, mh)
		ry += mh + GAP * K
		if street_tag.has_names:
			var th := HudPanels.StreetTag.H * K
			street_tag.place(_col_x(ry, rw, th), ry, rw, th)
			ry += th + GAP * K
	var gh := HudPanels.GradientPanel.H * K
	grad.place(_col_x(ry, rw, gh), ry, rw, gh)
	# Top left: the speed block, then the race card and workout card under it.
	strip.position = Vector2(round(_left_x(strip.size.y)), m)
	_layout_left()
	pause_menu.place(round((w - PauseMenu.W * K) * 0.5), 112.0 * K, PauseMenu.W * K, pause_menu.height())
	toast_note.position = Vector2(round((w - toast_note.size.x) * 0.5), 184.0 * K)
	_place_trainer_pop()
	var sh := settings_box.height()
	settings_box.place(round((w - SettingsBox.W * K) * 0.5), round((h - sh) * 0.5), SettingsBox.W * K, sh)
	# Charts: two above the trainer panel, two above the buttons.
	var cw := 300.0 * K
	var bottom := _row_top()
	cad_chart.position = Vector2(m, bottom - 84.0 * K)
	cad_chart.size = Vector2(cw, 84.0 * K)
	power_chart.position = Vector2(m, bottom - (84.0 + GAP + 126.0) * K)
	power_chart.size = Vector2(cw, 126.0 * K)
	speed_chart.position = Vector2(w - m - cw, bottom - 84.0 * K)
	speed_chart.size = Vector2(cw, 84.0 * K)
	hr_chart.position = Vector2(w - m - cw, bottom - (84.0 + GAP + 126.0) * K)
	hr_chart.size = Vector2(cw, 126.0 * K)
	for c in [power_chart, hr_chart, cad_chart, speed_chart]:
		(c as Control).visible = Settings.hud_charts
		((c as Control).get_meta("bg") as HudKit.Bg).fit((c as Control).size)
	fps_l.position = Vector2(m, 4.0)

## Left column: the climb card, then the workout card under it (each only when it has something to show).
func _layout_left() -> void:
	var y := strip.position.y + HudPanels.Strip.H * K + GAP * K
	if _climb_shown:
		climb.place(_left_x(_climb_h * K), y, HudPanels.ClimbCard.W * K, _climb_h * K)
		y += (_climb_h + GAP) * K
	workout_card.place(_left_x(HudPanels.WorkoutCard.H * K), y, HudPanels.WorkoutCard.W * K, HudPanels.WorkoutCard.H * K)

func _settings_changed() -> void:
	Settings.save_settings()
	restyle_all()

## Re-apply the look everywhere (opacity, accent, units, which panels show).
func restyle_all() -> void:
	strip.reset_widths()
	_text_t = 0.0
	map_panel.view.zoom_m = float(Settings.hud_map_zoom)
	_layout()
	for p in [climb, workout_card, strip, map_panel, grad, trainer, profile, buttons, rider_box, pause_menu, toast_note,
			trainer_pop, settings_box, street_tag]:
		(p as HudKit.Box).restyle()
	if state != null:
		_refresh_text(state)

# --------------------------------------------------------------------------- minimap zoom
## Next zoom level, back to the whole route after the closest (a click on the map, or M).
func cycle_map_zoom() -> void:
	_set_map_zoom((_map_zoom_index() + 1) % HudPanels.MapView.ZOOMS.size())

## One level in (+1) or out (-1), stopping at either end (mouse wheel over the map).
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
	map_panel.view.zoom_m = m
	map_panel.view.queue_redraw()

# --------------------------------------------------------------------------- popovers
func toggle_trainer() -> void:
	trainer_pop.visible = not trainer_pop.visible
	if trainer_pop.visible:
		trainer_pop.load_from(_trainer_choice)
	buttons.trainer.on = trainer_pop.visible
	buttons.trainer._changed()
	_pad_refocus()

func _close_trainer() -> void:
	if trainer_pop.visible:
		toggle_trainer()

## The trainer popover sits on the buttons panel and grows upwards with its rows.
func _place_trainer_pop() -> void:
	var th := trainer_pop.height()
	trainer_pop.place(size.x - M * K - TrainerPop.W * K, size.y - (M + BOTTOM_H + GAP) * K - th, TrainerPop.W * K, th)

## What the popover's extra rows offer now (main.gd, every ride frame; NAN = not on offer): the
## resistance trim (% of gradient), a workout's intensity (%), the power of a rider with no power meter (W).
func set_trainer_extras(trim: float, intensity: float, virtual: float) -> void:
	var was: bool = trainer_pop.workout
	trainer_pop.workout = bool(_trainer_choice["workout"])
	if trainer_pop.set_extras(trim, intensity, virtual) or was != trainer_pop.workout:
		_place_trainer_pop()

## The trainer popover's line about the bridge lifting small hills onto the trainer's own drag (main.gd, every frame).
func set_trainer_note(text: String) -> void:
	if trainer_pop.set_note(text):
		_place_trainer_pop()

func _pause_choice(what: String) -> void:
	match what:
		"resume":
			pause_pressed.emit()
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

## Show the settings box what is true now (also after main.gd has changed the night or the season).
func sync_settings() -> void:
	settings_box.night = night_now
	settings_box.sync()

## Close whatever is open. Returns true if something was.
func close_popovers() -> bool:
	var was := trainer_pop.visible or settings_box.visible
	if trainer_pop.visible:
		toggle_trainer()
	settings_box.visible = false
	_pad_refocus()
	return was

## What the rider has chosen (main.gd keeps it; a workout can override the mode for a while).
var _trainer_choice := {"mode": "SIM", "difficulty": 0.5, "erg_watts": 190.0, "workout": false}

func set_trainer_choice(mode: String, difficulty: float, erg_watts: float, workout_now: bool) -> void:
	var c := _trainer_choice
	var differs := str(c["mode"]) != mode or absf(float(c["difficulty"]) - difficulty) > 0.001 \
		or absf(float(c["erg_watts"]) - erg_watts) > 0.5 or bool(c["workout"]) != workout_now
	_trainer_choice = {"mode": mode, "difficulty": difficulty, "erg_watts": erg_watts, "workout": workout_now}
	if differs and trainer_pop.visible:
		trainer_pop.load_from(_trainer_choice)

# --------------------------------------------------------------------------- ride API (main.gd)
func set_world(w: WorldData) -> void:
	profile.world = _journey_prof if _journey_prof != null else w
	profile.restyle()
	map_panel.view.set_world(w)
	if _journey_prof != null and w.j_count > 0:
		map_panel.title = _journey_prof.name     # a journey's section: the journey's name, not its GPX file
	else:
		map_panel.title = str(w.manifest.get("gpx", w.name)) if str(w.manifest.get("gpx", "")) != "" else w.name
	map_panel.queue_redraw()
	street_tag.set_world(w)
	_layout()

## A journey (journey.gd): the elevation profile shows the whole journey (its overview), not the section being ridden,
## so it doesn't start again at each section's cut. null: back to the world's own profile.
var _journey_prof: WorldData = null

func set_journey(overview: WorldData) -> void:
	_journey_prof = overview
	map_panel.view.set_journey(overview)
	if overview != null:
		profile.world = overview
		profile.restyle()
		map_panel.title = overview.name
		map_panel.queue_redraw()

## A journey's cut moved the whole scene by `shift`: the minimap's view moves with it (call before set_world).
func journey_shift(shift: Vector3) -> void:
	map_panel.view.shift_view(Vector2(shift.x, shift.z))

func toast(text: String, secs := 4.0) -> void:
	toast_note.text = text
	toast_note.fit_text()
	toast_note.position = Vector2(round((size.x - toast_note.size.x) * 0.5), 184.0 * K)
	toast_note.modulate.a = 1.0
	toast_note.visible = true
	_toast_t = secs

func set_paused(p: bool) -> void:
	pause_menu.visible = p
	buttons.set_paused(p)
	_pad_refocus()

# --------------------------------------------------------------------------- game controller
## The open panel the controller works in: settings box, else trainer popover, else the pause menu (null = none).
func pad_panel() -> Control:
	for c in [settings_box, trainer_pop, pause_menu]:
		if (c as Control).visible:
			return c
	return null

## Put the controller on the open panel's first button (or let go when none is open).
func _pad_refocus() -> void:
	var p := pad_panel()
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if p == null:
		if f != null and is_ancestor_of(f):
			f.release_focus()
		return
	if f == null or not p.is_ancestor_of(f) or not f.is_visible_in_tree():
		HudKit.pad_focus(p)

## Move the controller's place inside the open panel only: the nearest button that way (dir = a unit step).
## Returns false when nothing is open (the d-pad then nudges the resistance, as Up / Down on a keyboard).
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

## Clear the ride's numbers and charts (new ride).
func reset_stats() -> void:
	for k in _acc:
		_acc[k] = 0.0
	_h_power = PackedFloat32Array()
	_h_hr = PackedFloat32Array()
	_h_cad = PackedFloat32Array()
	_h_speed = PackedFloat32Array()
	_sum_p = 0.0
	_n_p = 0
	_sum_hr = 0.0
	_n_hr = 0
	_max_hr = 0.0
	_np4 = 0.0
	_n_np = 0
	_tick = -1
	_text_t = 0.0
	_rider_pos = Vector2(-1, -1)
	_climb_shown = false
	climb.visible = false
	strip.reset_widths()
	rider_box.reset()
	map_panel.view.snap()
	street_tag.snap()
	profile.set_focus(-1.0, -1.0, "")
	close_popovers()
	set_paused(false)
	for c in [power_chart, hr_chart, cad_chart, speed_chart]:
		(c as UIWidgets.TimeChart).values = PackedFloat32Array()
		(c as Control).queue_redraw()
	state = null
	restyle_all()        # also picks up anything changed in the menu's settings since the last ride

func update_ride(dt: float, st: RideState) -> void:
	state = st
	# Text panels four times a second; the sensor numbers when RideState refreshes them (1 Hz).
	_text_t -= dt
	if _text_t <= 0.0:
		_text_t = 0.25
		_refresh_text(st)
	if st.tick != _tick:
		_tick = st.tick
		rider_box.set_values(st.power3s, st.wkg, st.zone, st.hr, st.cadence, float(Settings.ftp))
	# Every frame: the map and profile markers, and the rider box following the bike.
	if map_panel.visible:
		map_panel.view.pos = st.pos
		map_panel.view.pos_s = st.route_s
		map_panel.view.advance(dt)
		map_panel.view.queue_redraw()
		street_tag.update(st.route_s)
	elif street_tag.visible:
		street_tag.visible = false
	profile.pos_s = st.progress_dist
	profile.refresh()
	_place_rider(dt, st.anchor)
	if not st.paused and st.started:
		_sample(dt, st.power, float(st.hr) if st.hr != null else 0.0, float(st.cadence) if st.cadence != null else 0.0, st.speed)
	if _toast_t > 0.0:
		_toast_t -= dt
		toast_note.modulate.a = clampf(_toast_t, 0.0, 1.0)
		if _toast_t <= 0.0:
			toast_note.visible = false
	fps_l.text = "%d fps" % Engine.get_frames_per_second() if Settings.show_fps else ""

## The speed block's contents: [speed, unit, lap chip, [[label, value, small, unit], ...]].
func _stats(st: RideState) -> Array:
	var imp := HudKit.imperial()
	# Routes that go round (loops, and single-line routes ridden out and back) number their laps;
	# an out-and-back also says which way you're heading.
	var lap := ""
	if st.laps_shown:
		lap = "LAP %d" % (st.lap + 1) + ((" · " + st.leg) if st.leg != "" else "")
	var cells := [
		["DISTANCE", "%.1f" % HudKit.dist(st.progress_dist if st.journey else st.distance), " / %.1f" % HudKit.dist(st.total_distance), HudKit.dist_unit()],
		["CLIMBED", str(int(round(st.elevation_gain * (3.28084 if imp else 1.0)))), "", "ft" if imp else "m"],
		["TIME", HudKit.time_text(st.elapsed_time), "", ""],
	]
	return ["%.1f" % (st.speed * (2.23694 if imp else 3.6)), "mph" if imp else "km/h", lap, cells]

func _refresh_text(st: RideState) -> void:
	strip.set_stats(_stats(st))
	grad.grade = st.gradient
	grad.queue_redraw()
	# Climb card: appears with a short pop, only on a climb or a saved segment.
	var on_climb: bool = st.current_climb != null and Settings.hud_climb_card
	# The card grows with the number of riders in the race.
	var card_h := HudPanels.ClimbCard.height_for(st.current_climb) if on_climb else HudPanels.ClimbCard.H
	if on_climb and on_climb == _climb_shown and absf(card_h - _climb_h) > 0.5:
		_climb_h = card_h
		_layout_left()
	_climb_h = card_h
	if on_climb != _climb_shown:
		_climb_shown = on_climb
		climb.visible = on_climb
		_layout_left()
		if on_climb:
			if _climb_tween:
				_climb_tween.kill()
			var y := climb.position.y
			climb.position.y = y - 10.0 * K
			climb.modulate.a = 0.0
			_climb_tween = create_tween().set_parallel(true)
			_climb_tween.tween_property(climb, "position:y", y, 0.25).set_ease(Tween.EASE_OUT)
			_climb_tween.tween_property(climb, "modulate:a", 1.0, 0.25)
	if on_climb:
		climb.info = st.current_climb
		climb.queue_redraw()
	# While a segment or climb is being raced, the elevation profile shows just that stretch.
	var card = st.current_climb
	if card != null and card.get("timed", false) and not card.get("finished", false) and card.has("start"):
		profile.set_focus(float(card["start"]) + st.profile_off, float(card["end"]) + st.profile_off, str(card["name"]))
	else:
		profile.set_focus(-1.0, -1.0, "")
	# Workout card.
	var wk := st.workout != null
	if wk != workout_card.visible:
		workout_card.visible = wk
		_layout_left()
	if wk:
		workout_card.info = st.workout
		workout_card.queue_redraw()
	# Profile header.
	var n: Dictionary = st.next
	var nt := ""
	if not n.is_empty():
		match str(n.get("kind", "")):
			"summit":
				nt = "Next: summit in %s" % HudKit.dist_text(float(n["dist"]))
				if float(n.get("descent", 0.0)) > 0.0:
					nt += " · descent %s" % HudKit.dist_text(float(n["descent"]))
			"lap":
				nt = "Next: end of lap in %s" % HudKit.dist_text(float(n["dist"]))
			"turn":
				nt = "Next: turning point in %s" % HudKit.dist_text(float(n["dist"]))
			_:
				nt = "Next: finish in %s" % HudKit.dist_text(float(n["dist"]))
	profile.next_text = nt
	# Trainer panel.
	var t: Dictionary = st.trainer
	match str(t.get("mode", "SIM")):
		"ERG":
			trainer.mode = "ERG"
			trainer.mode_val = "%d W" % int(round(float(t.get("erg_watts", 0.0))))
		"FREE":
			trainer.mode = "FREE"
			trainer.mode_val = ""
		_:
			trainer.mode = "SIM"
			trainer.mode_val = "%d%%" % int(round(float(t.get("difficulty", 0.5)) * 100.0))
	trainer.sensors = st.sensors
	trainer.queue_redraw()

## The rider box sits 20 px to the right of the rider's head (top of the figure), or to the left
## when there's no room on the right. Eased, so it doesn't shake with the camera.
func _place_rider(dt: float, a) -> void:
	var bw := rider_box.size.x
	var bh := rider_box.size.y
	var m := M * K
	var floor_y := _row_top()
	var want: Vector2
	if a != null:
		var left: float = float(a["right"]) + 20.0 * K
		var limit := size.x - m - ((300.0 + GAP) * K if Settings.hud_charts else 0.0)
		# Keep clear of the right column (its lowest panel reaches furthest left) while level with it.
		if float(a["top"]) < grad.position.y + grad.size.y + GAP * K:
			limit = minf(limit, grad.position.x - HudKit.SKEW * grad.size.y * 0.5 - GAP * K)
		if left + bw > limit:
			var other: float = float(a["left"]) - 20.0 * K - bw
			left = other if other >= m else limit - bw
		var top := clampf(float(a["top"]) + 4.0 * K, m, floor_y - bh)
		want = Vector2(left, top)
	else:
		want = Vector2((size.x - bw) * 0.5, floor_y - bh)     # first person: centred above the bottom row
	if _rider_pos.x < 0.0 or dt <= 0.0:
		_rider_pos = want
	else:
		_rider_pos = _rider_pos.lerp(want, 1.0 - exp(-14.0 * dt))
	rider_box.position = _rider_pos.round()

# --------------------------------------------------------------------------- checks (testing)
## Which panels overlap each other or the bike, and which stick out of the safe area. Empty
## "issues" means the layout is clean. Also says how far the rider box's bottom edge is from the
## wheel line (px, 0 = level).
func layout_report() -> Dictionary:
	var items := []
	var named := {"strip": strip, "climb": climb, "workout": workout_card, "rider": rider_box, "map": map_panel,
		"gradient": grad, "trainer": trainer, "profile": profile, "buttons": buttons, "paused": pause_menu,
		"power_chart": power_chart, "cadence_chart": cad_chart, "hr_chart": hr_chart, "speed_chart": speed_chart}
	for key in named:
		var c: Control = named[key]
		if c.visible:
			items.append([key, Rect2(c.position, c.size)])
	var out := {"size": [size.x, size.y], "issues": [], "rider_bottom_minus_wheel": null, "rects": {}}
	if state != null and state.anchor != null:
		var a: Dictionary = state.anchor
		items.append(["bike", Rect2(float(a["left"]), float(a["top"]), float(a["right"]) - float(a["left"]), float(a["wheel_y"]) - float(a["top"]))])
		out["rider_bottom_minus_wheel"] = snappedf(rider_box.position.y + rider_box.size.y - float(a["wheel_y"]), 0.1)
	var safe := Rect2(Vector2.ZERO, size).grow(-(M * K - 1.0))
	for i in items.size():
		var ra: Rect2 = items[i][1]
		out["rects"][items[i][0]] = [snappedf(ra.position.x, 0.1), snappedf(ra.position.y, 0.1), snappedf(ra.size.x, 0.1), snappedf(ra.size.y, 0.1)]
		if items[i][0] != "bike" and not safe.encloses(ra):
			out["issues"].append("%s outside safe area" % items[i][0])
		for j in range(i + 1, items.size()):
			if ra.grow(-0.5).intersects(items[j][1]):
				out["issues"].append("%s/%s" % [items[i][0], items[j][0]])
	return out

## Click (press and release) a control through the normal input path. `what` is camera / trainer /
## pause / gear / close / map / profile / pop_close, the pause screen's resume / end / devices / settings,
## or a point "x,y" in canvas px.
func test_click(what: String) -> void:
	var targets := {"camera": buttons.camera, "trainer": buttons.trainer, "pause": buttons.pause, "gear": trainer.gear,
		"close": settings_box.close_btn, "map": map_panel.tap, "devices": pause_menu.btns["devices"],
		"resume": pause_menu.btns["resume"], "end": pause_menu.btns["end"], "settings": pause_menu.btns["settings"],
		"profile": profile.tap, "pop_close": trainer_pop.close_btn}
	var at := Vector2.ZERO
	if targets.has(what):
		at = (targets[what] as Control).get_global_rect().get_center()
	else:
		var xy := what.split(",")
		at = Vector2(float(xy[0]), float(xy[1]))
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		get_viewport().push_input(e, true)

# --------------------------------------------------------------------------- charts
## One sample per second into the charts' history, plus ride averages and normalised power.
func _sample(dt: float, power: float, hr: float, cad: float, v: float) -> void:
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
	var imp := HudKit.imperial()
	_h_power = _pushed(_h_power, p)
	_h_hr = _pushed(_h_hr, h)
	_h_cad = _pushed(_h_cad, _acc["cad"] / t)
	_h_speed = _pushed(_h_speed, _acc["v"] / t * (2.23694 if imp else 3.6))
	for k in _acc:
		_acc[k] = 0.0
	_sum_p += p
	_n_p += 1
	if h > 0.0:
		_sum_hr += h
		_n_hr += 1
		_max_hr = maxf(_max_hr, h)
	if _h_power.size() >= 30:
		var r := 0.0
		for i in range(_h_power.size() - 30, _h_power.size()):
			r += _h_power[i]
		r /= 30.0
		_np4 += r * r * r * r
		_n_np += 1
	if not Settings.hud_charts:
		return
	var ftp := float(Settings.ftp)
	var mhr := float(Settings.max_hr)
	var avg := int(_sum_p / maxf(_n_p, 1))
	power_chart.zone_tops = UIWidgets.POWER_ZONE_TOPS.map(func(f): return f * ftp)
	power_chart.refs = [[ftp, "FTP %d" % int(ftp)]]
	power_chart.floor_max = ftp * 1.3
	power_chart.values = _h_power
	power_chart.stats = "avg %d   NP %d" % [avg, int(pow(_np4 / maxf(_n_np, 1), 0.25)) if _n_np > 0 else avg]
	power_chart.big = "%d" % int(round(p))
	power_chart.big_color = HudKit.zone_color(UIWidgets.power_zone(p, ftp))
	hr_chart.zone_tops = UIWidgets.HR_ZONE_TOPS.map(func(f): return f * mhr)
	hr_chart.values = _h_hr
	hr_chart.stats = ("avg %d   max %d" % [int(_sum_hr / _n_hr), int(_max_hr)]) if _n_hr > 0 else "no HR strap"
	hr_chart.big = ("%d" % int(h)) if h > 0.0 else "--"
	cad_chart.values = _h_cad
	cad_chart.big = "%d" % int(round(_h_cad[_h_cad.size() - 1]))
	speed_chart.values = _h_speed
	speed_chart.unit = "mph" if imp else "km/h"
	speed_chart.big = "%.1f" % _h_speed[_h_speed.size() - 1]
	for c in [power_chart, hr_chart, cad_chart, speed_chart]:
		(c as Control).queue_redraw()

static func _pushed(arr: PackedFloat32Array, v: float) -> PackedFloat32Array:
	arr.append(v)
	if arr.size() > HIST:
		arr.remove_at(0)
	return arr

## "m:ss", or "h:mm:ss" from an hour up (summary.gd uses it).
static func _fmt_time(sec: float) -> String:
	var s := int(maxf(sec, 0.0))
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s % 3600) / 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]
