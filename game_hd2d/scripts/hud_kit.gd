class_name HudKit
extends RefCounted

## Game controller (owner, 9 Dec 2026: "Xbox controller support to navigate without keyboard and mouse").
## `pad_used` turns on at the first controller button or stick push (main.gd) and off at the next mouse click.
static var pad_used := false
## Show where the focus is (white outlines): on after a controller or keyboard press, off at a mouse click.
static var show_focus := false

## Godot 4.7's ui_accept / ui_cancel have no controller buttons (only the d-pad and left stick move): add A and B.
static func add_pad_actions() -> void:
	for pair in [["ui_accept", JOY_BUTTON_A], ["ui_cancel", JOY_BUTTON_B]]:
		var have := false
		for e in InputMap.action_get_events(str(pair[0])):
			if e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == int(pair[1]):
				have = true
		if not have:
			var j := InputEventJoypadButton.new()
			j.device = -1
			j.button_index = int(pair[1])
			InputMap.action_add_event(str(pair[0]), j)

## Give the controller the first button of a panel (pause menu, popovers) when it is in use.
static func pad_focus(root: Node, force := false) -> void:
	if not (pad_used or force) or root == null:
		return
	var c := first_focus(root)
	if c != null:
		c.grab_focus.call_deferred()

static func first_focus(n: Node) -> Control:
	for ch in n.get_children():
		if ch is Control and (ch as Control).is_visible_in_tree():
			var cc := ch as Control
			if cc.focus_mode == Control.FOCUS_ALL and cc.mouse_filter != Control.MOUSE_FILTER_IGNORE:
				return cc
			var deeper := first_focus(cc)
			if deeper != null:
				return deeper
	return null
## Building blocks for the in-ride HUD (hud.gd, hud_panels.gd): the cel-shaded panel look, the two
## fonts, colours, units, and the small custom controls (buttons, slider, tick box, stepper).
##
## Sizes in the HUD are written in its 1600x900 reference frame and multiplied by K. The game's
## canvas is 1920x1080 with stretch mode canvas_items / aspect expand, so one reference pixel is
## always 1080 / 900 = 1.2 canvas pixels, whatever the window size or shape. Text is drawn at its
## real size (not scaled up afterwards), so it stays sharp.

const K := 1.2
const INK := Color("090c0f")
const BORDER := Color(1.0, 1.0, 1.0, 0.24)
const LABEL := Color("9ba8b2")
const YELLOW := Color("ff6d1a")
const GOLD := Color("ff6d1a")
const MINT := Color("45d9c8")
const GREEN := Color("45d9c8")
const RED := Color("ff4428")
const GREY := Color("6e7a84")
const BUTTON := Color(0.06, 0.08, 0.10, 0.62)
const PANEL_RGB := Color(0.035, 0.042, 0.065)
const SHADOW := Color(0.0, 0.0, 0.0, 0.40)
const BLUE := Color("2b6bff")      # downhill, the third colour of the TV stripe
## Race-day TV look (owner, 8 Dec 2026: "C but more transparent"): ride panels are slanted glass cards.
const SKEW := 0.1584               # tan(9 deg): how far the slant moves x per px of height
const EDGE_W := 5.0                # reference px: the coloured bar down a panel's left edge
const ACCENTS := ["#FF6D1A", "#45D9C8", "#4DA3FF", "#FF5A8A", "#B98CFF"]
const ACCENT_NAMES := ["SHD Orange", "SHD Cyan", "Blue", "Pink", "Purple"]

static var _fonts := {}
static var _sb: StyleBoxFlat

# --------------------------------------------------------------------------- fonts
static var _raw_fonts := {}

static func _load_font_file(file: String, fallback: Array, stretch: int, pixel := false, crisp_aa := false) -> Font:
	var cache_key := "%s|%s|%s" % [file, str(pixel), str(crisp_aa)]
	if _raw_fonts.has(cache_key):
		return _raw_fonts[cache_key]
	var path := "res://fonts/" + file
	var ff: FontFile = null
	if ResourceLoader.exists(path):
		var f = load(path)
		if f is FontFile:
			ff = (f as FontFile).duplicate() as FontFile
	if ff == null and FileAccess.file_exists(path):
		ff = FontFile.new()
		if ff.load_dynamic_font(path) != OK:
			ff = null
	if ff != null:
		if pixel:
			ff.antialiasing = TextServer.FONT_ANTIALIASING_NONE if crisp_aa else TextServer.FONT_ANTIALIASING_GRAY
			ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
			ff.hinting = TextServer.HINTING_NONE
			ff.generate_mipmaps = false
		_raw_fonts[cache_key] = ff
		return ff
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(fallback)
	sf.font_weight = 700
	sf.font_stretch = stretch
	_raw_fonts[cache_key] = sf
	return sf

static func _configure_variation(fv: FontVariation, key: String, style: String) -> void:
	var ts := TextServerManager.get_primary_interface()
	fv.variation_opentype = {}
	fv.opentype_features = {}
	fv.spacing_glyph = 0
	match style:
		"oxanium":
			if key == "text":
				fv.base_font = _load_font_file("Oxanium-SemiBold.ttf", ["Inter", "Segoe UI", "Arial"], 100, false, false)
			else:
				fv.base_font = _load_font_file("Oxanium-Bold.ttf", ["Barlow Condensed", "Segoe UI", "Arial"], 100, false, false)
			if key == "num":
				fv.opentype_features = {ts.name_to_tag("tnum"): 1}
			elif key == "label":
				fv.spacing_glyph = 1
		"jersey15":
			fv.base_font = _load_font_file("Jersey15-Regular.ttf", ["Barlow Condensed", "Segoe UI", "Arial"], 75, true, true)
			if key == "num":
				fv.opentype_features = {ts.name_to_tag("tnum"): 1}
			elif key == "label":
				fv.spacing_glyph = 1
		_: # "clean" and "classic" menus use crisp Barlow Condensed + Inter
			if key == "num":
				fv.base_font = _load_font_file("BarlowCondensed-ExtraBold.ttf", ["Barlow Condensed", "Bahnschrift", "Arial Narrow"], 75, false, false)
				fv.opentype_features = {ts.name_to_tag("tnum"): 1}
			else:
				fv.base_font = _load_font_file("Inter-Variable.ttf", ["Inter", "Segoe UI", "Arial"], 100, false, false)
				fv.variation_opentype = {ts.name_to_tag("wght"): 600 if key == "text" else 700}
				if key == "label":
					fv.spacing_glyph = 1

static func _active_font_style() -> String:
	return str(Settings.ui_font) if Settings != null else "oxanium"

static func _font(key: String) -> Font:
	if _fonts.has(key):
		return _fonts[key]
	var fv := FontVariation.new()
	_configure_variation(fv, key, _active_font_style())
	_fonts[key] = fv
	return fv

## Live-switches every cached UI & cycling computer font when Settings.ui_font changes.
static func apply_font_choice() -> void:
	var style := _active_font_style()
	for key in _fonts.keys():
		_configure_variation(_fonts[key] as FontVariation, str(key), style)
	preload("res://scripts/pixel_font.gd").apply_font_choice()

## Active display font with tabular digits: every number and hero heading.
static func num() -> Font:
	return _font("num")

## Active label font, tracked out: small uppercase labels and units.
static func lbl() -> Font:
	return _font("label")

## Active body font: ordinary UI text.
static func txt() -> Font:
	return _font("text")

## Active bold font: headings and accents.
static func bold() -> Font:
	return _font("bold")

# --------------------------------------------------------------------------- settings-driven look
static func accent() -> Color:
	var raw := str(Settings.hud_accent)
	if raw == "#FF8A1F":
		return GOLD
	return Color.from_string(raw, GOLD)

static func panel_fill() -> Color:
	return Color(PANEL_RGB.r, PANEL_RGB.g, PANEL_RGB.b, clampf(float(Settings.hud_opacity) * 0.70, 0.40, 0.70))

## How far right (canvas px) a slanted panel's left edge sits at height y, for a panel h px tall:
## add it to a line's x so the line follows the slant.
static func slant(h: float, y: float) -> float:
	return (h * 0.5 - y) * SKEW

## Popovers stay nearly solid whatever the opacity setting, so their controls are easy to read.
static func modal_fill() -> Color:
	return Color(PANEL_RGB.r, PANEL_RGB.g, PANEL_RGB.b, maxf(float(Settings.hud_opacity), 0.95))

static func zone_color(zone: int) -> Color:
	return UIWidgets.POWER_ZONE_COLORS[clampi(zone, 1, 6) - 1]

# --------------------------------------------------------------------------- units and formats
static func imperial() -> bool:
	return str(Settings.units) == "imperial"

static func dist(m: float) -> float:
	return m / 1609.344 if imperial() else m / 1000.0

static func dist_unit() -> String:
	return "mi" if imperial() else "km"

static func dist_text(m: float) -> String:
	return "%.1f %s" % [dist(m), dist_unit()]

static func time_text(sec: float) -> String:
	var s := int(maxf(sec, 0.0))
	return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]

static func clock_text(sec: float) -> String:
	var s := int(maxf(sec, 0.0))
	return "%d:%02d" % [s / 60, s % 60]

## "+0:12" / "−1:05": seconds behind (+) or ahead (−) of your best.
static func delta_text(sec: float) -> String:
	var s := int(round(absf(sec)))
	return "%s%d:%02d" % ["−" if sec < 0.0 else "+", s / 60, s % 60]

## A gap in a race: tenths of a second while it's under ten seconds ("+0.4", "−3.2"), then m:ss.
static func gap_text(sec: float) -> String:
	if absf(sec) < 9.95:
		return "%s%.1f" % ["−" if sec < 0.0 else "+", absf(sec)]
	return delta_text(sec)

# --------------------------------------------------------------------------- text
static func fs(px: float) -> int:
	return int(round(px * K))

## Width in canvas px of text at a reference size.
static func tw(font: Font, s: String, px: float) -> float:
	return font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs(px)).x

## Draw text with the left end of its baseline at (x, y) canvas px. Returns its width.
static func text(ci: CanvasItem, font: Font, x: float, y: float, s: String, px: float, col: Color) -> float:
	ci.draw_string(font, Vector2(x, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs(px), col)
	return tw(font, s, px)

## The same, ending at x.
static func text_r(ci: CanvasItem, font: Font, x: float, y: float, s: String, px: float, col: Color) -> float:
	var w := tw(font, s, px)
	ci.draw_string(font, Vector2(x - w, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs(px), col)
	return w

## The same, centred on x.
static func text_c(ci: CanvasItem, font: Font, x: float, y: float, s: String, px: float, col: Color) -> float:
	var w := tw(font, s, px)
	ci.draw_string(font, Vector2(x - w * 0.5, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs(px), col)
	return w

## Shorten text with "..." so it fits max_w canvas px.
static func fit(font: Font, s: String, px: float, max_w: float) -> String:
	if tw(font, s, px) <= max_w:
		return s
	var t := s
	while t.length() > 1 and tw(font, t + "...", px) > max_w:
		t = t.substr(0, t.length() - 1)
	return t.strip_edges() + "..."

static func num_unit_w(value: String, px: float, unit: String, unit_px := 11.0) -> float:
	var w := tw(num(), value, px)
	if unit != "":
		w += 4.0 * K + tw(lbl(), unit, unit_px)
	return w

## A number with its small unit after it, on one baseline. Returns the width.
static func num_unit(ci: CanvasItem, x: float, y: float, value: String, px: float, unit: String,
		col := Color.WHITE, unit_col := LABEL, unit_px := 11.0) -> float:
	var w := text(ci, num(), x, y, value, px, col)
	if unit != "":
		w += 4.0 * K
		w += text(ci, lbl(), x + w, y, unit, unit_px, unit_col)
	return w

static func num_unit_r(ci: CanvasItem, x_right: float, y: float, value: String, px: float, unit: String,
		col := Color.WHITE, unit_col := LABEL, unit_px := 11.0) -> float:
	var w := num_unit_w(value, px, unit, unit_px)
	num_unit(ci, x_right - w, y, value, px, unit, col, unit_col, unit_px)
	return w

# --------------------------------------------------------------------------- shapes
## A flat rounded box drawn straight away (one shared StyleBoxFlat, so nothing is allocated per frame).
static func rbox(ci: CanvasItem, rect: Rect2, fill: Color, radius: float, border := 0.0, border_col := INK) -> void:
	if _sb == null:
		_sb = StyleBoxFlat.new()
		_sb.anti_aliasing = true
	_sb.bg_color = fill
	_sb.draw_center = fill.a > 0.0
	_sb.set_corner_radius_all(int(round(minf(radius, minf(rect.size.x, rect.size.y) * 0.5))))
	_sb.set_border_width_all(int(round(border)))
	_sb.border_color = border_col
	ci.draw_style_box(_sb, rect)

## Tactical segmented progress bar (Division-style): sharp track, segmented fill, bright tip.
static func bar(ci: CanvasItem, rect: Rect2, frac: float, col: Color, vertical := false, track_a := 0.16) -> void:
	var b := 1.0 * K
	ci.draw_rect(rect, Color(1, 1, 1, track_a * 0.65))
	ci.draw_rect(rect, Color(1, 1, 1, 0.22), false, b)
	var inner := rect.grow(-b)
	var f := clampf(frac, 0.0, 1.0)
	if f > 0.001:
		var fill := inner
		if vertical:
			fill.size.y = inner.size.y * f
			fill.position.y = inner.end.y - fill.size.y
		else:
			fill.size.x = inner.size.x * f
		ci.draw_rect(fill, col)
		if not vertical and fill.size.x > 4.0 * K:
			var tip_w := minf(3.0 * K, fill.size.x)
			ci.draw_rect(Rect2(fill.end.x - tip_w, fill.position.y, tip_w, fill.size.y), Color(1, 1, 1, 0.88))
	# Subtle segment ticks across the bar
	if not vertical and inner.size.x > 36.0 * K:
		var step := 18.0 * K
		var tx := inner.position.x + step
		while tx < inner.end.x - 4.0 * K:
			ci.draw_line(Vector2(tx, inner.position.y), Vector2(tx, inner.end.y), Color(0.03, 0.04, 0.05, 0.55), 1.5 * K)
			tx += step


## A rectangle leaning like the ride panels (top to the right, SKEW about its middle), as a polygon to draw.
static func para(r: Rect2) -> PackedVector2Array:
	var o := r.size.y * 0.5 * SKEW
	return PackedVector2Array([Vector2(r.position.x + o, r.position.y), Vector2(r.end.x + o, r.position.y),
		Vector2(r.end.x - o, r.end.y), Vector2(r.position.x - o, r.end.y)])

## para()'s outline, closed.
static func para_ring(r: Rect2) -> PackedVector2Array:
	var q := para(r)
	q.append(q[0])
	return q


## The cel panel background: fill, 2 px ink border and a hard offset shadow (shaders/hud_panel.gdshader).
## It's a child that draws behind its owner, so the owner's own text isn't run through the shader.
class Bg extends Control:
	const PAD := 10.0
	var radius := 0.0           # reference px (sharp corners)
	var shadow := 4.0
	var border := 1.0
	var fill = null             # Color, or null = the panel colour at Settings.hud_opacity
	var skew := 0.0             # slant (HudKit.SKEW on ride panels); the card leans about its middle
	var edge = null             # edge bar colour, or null = the accent colour
	var edge_w := 0.0           # reference px, 0 = no edge bar
	var edge_side := -1.0       # -1 left, +1 right
	var blur := 2.6             # the scene behind, blurred (screen mip level); 0 = plain fill
	var _mat := ShaderMaterial.new()

	func _init() -> void:
		_mat.shader = load("res://shaders/hud_panel.gdshader")
		material = _mat
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		show_behind_parent = true

	## Cover a box of this size (canvas px) at `at`, and push the look to the shader.
	func fit(box: Vector2, at := Vector2.ZERO) -> void:
		var sh := shadow * HudKit.K
		var pad := PAD * HudKit.K
		var pad_x := pad + absf(skew) * box.y * 0.5
		position = at - Vector2(pad_x, pad)
		size = box + Vector2(pad_x * 2.0, pad * 2.0 + sh)
		_mat.set_shader_parameter("box_pos", Vector2(pad_x, pad))
		_mat.set_shader_parameter("box_size", box)
		_mat.set_shader_parameter("radius", radius * HudKit.K)
		_mat.set_shader_parameter("border", border * HudKit.K)
		_mat.set_shader_parameter("skew", skew)
		_mat.set_shader_parameter("shadow_offset", Vector2(0.0, sh))
		_mat.set_shader_parameter("shadow_color", HudKit.SHADOW if shadow > 0.0 else Color(0, 0, 0, 0))
		_mat.set_shader_parameter("border_color", Color(1.0, 1.0, 1.0, 0.10))
		_mat.set_shader_parameter("fill_color", fill if fill != null else HudKit.panel_fill())
		_mat.set_shader_parameter("edge_color", edge if edge != null else HudKit.accent())
		_mat.set_shader_parameter("edge_w", edge_w * HudKit.K)
		_mat.set_shader_parameter("edge_side", edge_side)
		_mat.set_shader_parameter("blur", blur)
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color.WHITE)


## The ride screen's look as a StyleBox, for the menus (owner, 8 Dec 2026: "Make the home menu screen and in game menus
## match"): a slanted (or straight) card with a fill, a coloured edge bar down the left, an optional bottom edge, a hairline
## and a soft shadow. Leans about its middle like the ride panels (top to the right); `max_lean` caps how far a tall box
## leans (canvas px each side; < 0 = no cap, 0 = straight). Make copies with copy(): duplicate() drops script fields.
class SlantBox extends StyleBox:
	var fill := Color(0.035, 0.042, 0.065, 0.82)
	var edge := Color(0, 0, 0, 0)          # left edge bar (alpha 0 = none)
	var edge_w := 0.0                      # canvas px
	var bottom := Color(0, 0, 0, 0)        # bottom edge (alpha 0 = none)
	var bottom_w := 0.0
	var line := Color(1, 1, 1, 0.10)       # hairline round it
	var line_w := 1.0
	var slant := HudKit.SKEW
	var max_lean := -1.0
	var shadow := 0.0                      # canvas px of soft shadow under it (0 = none)
	var accent_mask := 0                   # 1 fill, 2 edge, 4 bottom, 8 line: take HudKit.accent() (the colour's alpha) when drawn
	var grow := 0.0                        # drawn this many px outside the control (focus outlines)
	var focus_only := false                # a focus outline: drawn only while HudKit.show_focus (controller / keys)

	func copy() -> SlantBox:
		var c := SlantBox.new()
		for k in ["fill", "edge", "edge_w", "bottom", "bottom_w", "line", "line_w", "slant", "max_lean", "shadow",
				"accent_mask", "grow", "focus_only", "content_margin_left", "content_margin_right", "content_margin_top", "content_margin_bottom"]:
			c.set(k, get(k))
		return c

	func margins(l: float, t: float, r: float, b: float) -> SlantBox:
		content_margin_left = l
		content_margin_top = t
		content_margin_right = r
		content_margin_bottom = b
		return self

	func lean(h: float) -> float:
		var o := h * 0.5 * slant
		return o if max_lean < 0.0 else minf(o, max_lean)

	func _col(c: Color, bit: int) -> Color:
		if accent_mask & bit:
			var a := HudKit.accent()
			return Color(a.r, a.g, a.b, c.a)
		return c

	func quad(r: Rect2) -> PackedVector2Array:
		var o := minf(lean(r.size.y), maxf(r.size.x, 0.0) * 0.5)
		return PackedVector2Array([Vector2(r.position.x + o, r.position.y), Vector2(r.end.x + o, r.position.y),
			Vector2(r.end.x - o, r.end.y), Vector2(r.position.x - o, r.end.y)])

	func _draw(ci: RID, r: Rect2) -> void:
		if focus_only and not HudKit.show_focus:
			return
		var rs := RenderingServer
		if grow > 0.0:
			r = r.grow(grow)
		var q := quad(r)
		var fc := _col(fill, 1)
		var ec := _col(edge, 2)
		var bc := _col(bottom, 4)
		var lc := _col(line, 8)
		if shadow > 0.0:
			for i in 3:
				var g := shadow * (0.35 + 0.33 * i)
				var sq := PackedVector2Array([q[0] + Vector2(-g * 0.4, g * 0.3), q[1] + Vector2(g * 0.4, g * 0.3),
					q[2] + Vector2(g * 0.4, g), q[3] + Vector2(-g * 0.4, g)])
				rs.canvas_item_add_polygon(ci, sq, PackedColorArray([Color(0, 0, 0, 0.13 - 0.03 * i)]))
		var ring := q.duplicate()
		ring.append(q[0])
		if fc.a > 0.0:
			rs.canvas_item_add_polygon(ci, q, PackedColorArray([fc]))
			rs.canvas_item_add_polyline(ci, ring, PackedColorArray([fc]), 1.0, true)     # soft slanted sides
		if ec.a > 0.0 and edge_w > 0.0:
			var t := minf(edge_w, r.size.x)
			rs.canvas_item_add_polygon(ci, PackedVector2Array([q[0], q[0] + Vector2(t, 0), q[3] + Vector2(t, 0), q[3]]),
				PackedColorArray([ec]))
		if bc.a > 0.0 and bottom_w > 0.0:
			var f := minf(bottom_w / maxf(r.size.y, 1.0), 1.0)
			rs.canvas_item_add_polygon(ci, PackedVector2Array([q[3].lerp(q[0], f), q[2].lerp(q[1], f), q[2], q[3]]),
				PackedColorArray([bc]))
		if lc.a > 0.0 and line_w > 0.0:
			rs.canvas_item_add_polyline(ci, ring, PackedColorArray([lc]), line_w, true)


## A HUD panel: draws its contents in _draw() over a Bg. Mouse input passes through.
class Box extends Control:
	var bg := Bg.new()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg.skew = HudKit.SKEW
		bg.edge_w = HudKit.EDGE_W
		add_child(bg)
		resized.connect(restyle)

	## How far right a line at height y moves to follow this panel's slant (canvas px).
	func sk(y: float) -> float:
		return HudKit.slant(size.y, y) if bg.skew != 0.0 else 0.0

	## Re-apply the look: after a resize, or when the opacity or accent setting changes.
	func restyle() -> void:
		bg.fit(size)
		queue_redraw()

	## Position and size in canvas px.
	func place(x: float, y: float, w: float, h: float) -> void:
		position = Vector2(x, y)
		if not size.is_equal_approx(Vector2(w, h)):
			size = Vector2(w, h)
		else:
			restyle()

	func rect() -> Rect2:
		return Rect2(position, size)


## The controller's place: a white slanted outline over a Press while it has focus (drawn above the button).
class FocusRing extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_FULL_RECT)

	func _ready() -> void:
		var p := get_parent() as Control
		p.focus_entered.connect(queue_redraw)
		p.focus_exited.connect(queue_redraw)
		p.resized.connect(queue_redraw)

	func _draw() -> void:
		var p := get_parent() as Control
		if p == null or not p.has_focus() or not HudKit.show_focus:
			return
		var k := HudKit.K
		draw_polyline(HudKit.para_ring(Rect2(Vector2.ZERO, p.size).grow(3.0 * k)), Color.WHITE, 2.5 * k, true)


## Anything you can click or tap. `repeat` keeps firing while it is held (steppers).
class Press extends Control:
	signal pressed
	var down := false
	var hover := false
	var repeat := false
	var _hold := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		focus_mode = Control.FOCUS_ALL      # a game controller moves between these (HudKit.pad_focus); a click never keeps focus
		mouse_entered.connect(func(): hover = true; _changed())
		mouse_exited.connect(func(): hover = has_focus(); _changed())
		focus_entered.connect(func(): hover = true; _changed())
		focus_exited.connect(func(): hover = false; _changed())
		var ring := FocusRing.new()
		add_child(ring)
		set_process(false)

	func _changed() -> void:
		queue_redraw()

	func _gui_input(e: InputEvent) -> void:
		if e.is_action_pressed("ui_accept") and not e.is_echo() and not (e is InputEventMouseButton):
			pressed.emit()
			accept_event()
			return
		if not (e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT):
			return
		if e.pressed and has_focus() and not HudKit.pad_used:
			release_focus.call_deferred()   # the mouse: don't leave a keyboard focus behind (Space would press it)
		if e.pressed:
			down = true
			if repeat:
				_hold = 0.0
				set_process(true)
				pressed.emit()
		else:
			var hit: bool = down and not repeat and Rect2(Vector2.ZERO, size).has_point(e.position)
			down = false
			set_process(false)
			if hit:
				pressed.emit()
		_changed()
		accept_event()

	func _process(dt: float) -> void:
		if not down:
			set_process(false)
			return
		_hold += dt
		if _hold > 0.4:
			_hold -= 0.06
			pressed.emit()


## Square button with a drawn icon: camera / sliders / pause / play / gear.
class IconButton extends Press:
	var icon := "camera"
	var accent_fill := false    # filled with the accent colour, ink icon (the pause button)
	var flat := false           # no box, just the icon (the settings cog)
	var on := false             # white outline: its popover is open
	var slant := false          # ride screen: a slanted glass square with a coloured bottom edge
	var label := ""             # a word under the icon (slanted buttons)
	var bg := Bg.new()

	func _init() -> void:
		super()
		bg.radius = 0.0
		bg.blur = 0.0
		add_child(bg)
		resized.connect(_changed)

	func _changed() -> void:
		var k := HudKit.K
		bg.visible = not flat
		bg.skew = HudKit.SKEW if slant else 0.0
		bg.blur = 2.6 if slant else 0.0
		if slant:
			var glass := HudKit.panel_fill()
			bg.fill = HudKit.accent() if accent_fill else (glass.lightened(0.12) if hover else glass)
		else:
			bg.fill = HudKit.accent() if accent_fill else (HudKit.BUTTON.lightened(0.1) if hover else HudKit.BUTTON)
		bg.shadow = 1.0 if down else 3.0
		bg.fit(size, Vector2(2, 2) * k if down else Vector2.ZERO)
		queue_redraw()

	## The slanted square's corners (with the press offset), top-left first, clockwise.
	func _quad(off: Vector2, inset := 0.0) -> PackedVector2Array:
		var h := size.y
		var t := HudKit.slant(h, 0.0)
		return PackedVector2Array([off + Vector2(t + inset, 0.0), off + Vector2(size.x + t - inset, 0.0),
			off + Vector2(size.x - t - inset, h), off + Vector2(-t + inset, h)])

	func _pl(pts: Array, o: Vector2, s: float, col: Color, w: float) -> void:
		var arr := PackedVector2Array()
		for p in pts:
			arr.append(o + (p as Vector2) * s)
		draw_polyline(arr, col, w, true)

	func _draw() -> void:
		var k := HudKit.K
		var off := Vector2(2, 2) * k if (down and not flat) else Vector2.ZERO
		var col := Color.WHITE if accent_fill else (Color.WHITE if (hover or not flat) else HudKit.LABEL)
		var s := (22.0 if flat else 26.0) * k / 24.0          # icons are drawn in a 24-unit box
		var o := (size - Vector2(24, 24) * s) * 0.5 + off
		if slant:
			s = 21.0 * k / 24.0
			o = Vector2((size.x - 24.0 * s) * 0.5, size.y * 0.40 - 12.0 * s) + off
			if label != "":
				HudKit.text_c(self, HudKit.lbl(), size.x * 0.5 + off.x - HudKit.slant(size.y, size.y - 13.0 * k), size.y - 13.0 * k + off.y,
					label, 9.5, Color(1, 1, 1, 0.95) if accent_fill else Color(1, 1, 1, 0.78))
			# The coloured bottom edge.
			var hb := 3.0 * k
			var q := _quad(off)
			var a := q[3] + (q[0] - q[3]) * (hb / size.y)
			var b := q[2] + (q[1] - q[2]) * (hb / size.y)
			draw_colored_polygon(PackedVector2Array([a, b, q[2], q[3]]), Color(1, 1, 1, 0.9) if accent_fill else HudKit.accent())
		var w := 2.2 * s
		match icon:
			"camera":
				_pl([Vector2(3, 7), Vector2(14, 7), Vector2(16, 9), Vector2(16, 15), Vector2(14, 17), Vector2(3, 17), Vector2(3, 7)], o, s, col, w)
				_pl([Vector2(16, 10.5), Vector2(21, 8), Vector2(21, 16), Vector2(16, 13.5)], o, s, col, w)
			"sliders":
				for row in [[6.0, 16.0], [12.0, 10.0], [18.0, 18.0]]:
					var y: float = row[0]
					var cx: float = row[1]
					if cx - 2.0 > 4.0:
						draw_line(o + Vector2(4, y) * s, o + Vector2(cx - 2.0, y) * s, col, w, true)
					if cx + 2.0 < 20.0:
						draw_line(o + Vector2(cx + 2.0, y) * s, o + Vector2(20, y) * s, col, w, true)
					draw_arc(o + Vector2(cx, y) * s, 2.0 * s, 0.0, TAU, 20, col, w, true)
			"pause":
				draw_rect(Rect2(o + Vector2(6, 5) * s, Vector2(4, 14) * s), col)
				draw_rect(Rect2(o + Vector2(14, 5) * s, Vector2(4, 14) * s), col)
			"play":
				draw_colored_polygon(PackedVector2Array([o + Vector2(7, 5) * s, o + Vector2(19, 12) * s, o + Vector2(7, 19) * s]), col)
			"gear":
				var c := o + Vector2(12, 12) * s
				draw_arc(c, 3.0 * s, 0.0, TAU, 24, col, w, true)
				draw_arc(c, 6.6 * s, 0.0, TAU, 32, col, w, true)
				for i in 8:
					var d := Vector2.from_angle(TAU * i / 8.0)
					draw_line(c + d * 6.6 * s, c + d * 9.6 * s, col, w * 1.5, true)
		if on:
			if slant:
				var q := _quad(off)
				q.append(q[0])
				draw_polyline(q, Color.WHITE, 2.0 * k, true)
			else:
				HudKit.rbox(self, Rect2(off, size).grow(3.0 * k), Color(0, 0, 0, 0), 3.0 * k, 1.5 * k, HudKit.GOLD)


## Button with a word on it. `selected` fills it with the accent colour.
class TextButton extends Press:
	var text := ""
	var selected := false
	var px := 13.0
	var bg := Bg.new()

	func _init() -> void:
		super()
		bg.radius = 0.0
		bg.shadow = 2.0
		bg.blur = 0.0
		bg.skew = HudKit.SKEW        # slanted like the ride panels (8 Dec 2026)
		add_child(bg)
		resized.connect(_changed)

	func _changed() -> void:
		bg.fill = HudKit.accent() if selected else (HudKit.BUTTON.lightened(0.14) if hover else HudKit.BUTTON)
		bg.shadow = 1.0 if down else 2.0
		bg.fit(size, Vector2(1, 1) * HudKit.K if down else Vector2.ZERO)
		queue_redraw()

	func _draw() -> void:
		var k := HudKit.K
		var off := Vector2(1, 1) * k if down else Vector2.ZERO
		if hover and not selected:
			var hb := 2.5 * k
			var q := HudKit.para(Rect2(off, size))
			draw_colored_polygon(PackedVector2Array([q[3].lerp(q[0], hb / size.y), q[2].lerp(q[1], hb / size.y), q[2], q[3]]),
				HudKit.accent())
		HudKit.text_c(self, HudKit.bold(), size.x * 0.5 + off.x, size.y * 0.5 + px * 0.36 * k + off.y, text, px, Color.WHITE)


## A row of TextButtons where one is selected (SIM | ERG | FREE).
class Seg extends Control:
	signal changed(index: int)
	var value := 0
	var _btns: Array = []

	func setup(options: Array, selected: int) -> void:
		value = selected
		for i in options.size():
			var b := TextButton.new()
			b.text = str(options[i])
			b.selected = i == selected
			b.pressed.connect(func(): select(i); changed.emit(i))
			add_child(b)
			_btns.append(b)
		resized.connect(_lay)
		_lay()

	func select(i: int) -> void:
		value = i
		for j in _btns.size():
			(_btns[j] as TextButton).selected = j == i
			(_btns[j] as TextButton)._changed()

	func _lay() -> void:
		var gap := 6.0 * HudKit.K
		var n := maxi(_btns.size(), 1)
		var w := (size.x - gap * (n - 1)) / n
		for j in _btns.size():
			var b: TextButton = _btns[j]
			b.position = Vector2(j * (w + gap), 0)
			b.size = Vector2(w, size.y)
			b._changed()


## Slider: a filled track and a round knob. Drag or tap anywhere on it.
class Slide extends Control:
	signal changed(v: float)
	var lo := 0.0
	var hi := 1.0
	var step := 0.0
	var value := 0.0
	var _drag := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		focus_mode = Control.FOCUS_ALL      # a game controller: left / right move it (HudKit.pad_focus)
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)

	func _gui_input(e: InputEvent) -> void:
		if not (e is InputEventMouse) and (e.is_action_pressed("ui_left", true) or e.is_action_pressed("ui_right", true)):
			var st := step if step > 0.0 else (hi - lo) / 40.0
			var v := clampf(value + (st if e.is_action("ui_right") else -st), lo, hi)
			if not is_equal_approx(v, value):
				value = v
				changed.emit(v)
				queue_redraw()
			accept_event()
			return
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
			if e.pressed and has_focus() and not HudKit.pad_used:
				release_focus.call_deferred()
			_drag = e.pressed
			if e.pressed:
				_set_from(e.position.x)
			accept_event()
		elif e is InputEventMouseMotion and _drag:
			_set_from(e.position.x)
			accept_event()

	func _set_from(x: float) -> void:
		var r := 11.0 * HudKit.K
		var v := lerpf(lo, hi, clampf((x - r) / maxf(size.x - 2.0 * r, 1.0), 0.0, 1.0))
		if step > 0.0:
			v = lo + roundf((v - lo) / step) * step
		v = clampf(v, lo, hi)
		if not is_equal_approx(v, value):
			value = v
			changed.emit(v)
			queue_redraw()

	func _draw() -> void:
		var k := HudKit.K
		var r := 11.0 * k
		var f := clampf((value - lo) / maxf(hi - lo, 1e-6), 0.0, 1.0)
		var track := Rect2(r - 4.0 * k, size.y * 0.5 - 5.0 * k, size.x - 2.0 * r + 8.0 * k, 10.0 * k)
		draw_colored_polygon(HudKit.para(track), Color(1, 1, 1, 0.14))
		var cx := r + (size.x - 2.0 * r) * f
		if cx > track.position.x + 1.0:
			draw_colored_polygon(HudKit.para(Rect2(track.position, Vector2(cx - track.position.x, track.size.y))), HudKit.accent())
		var knob := Rect2(cx - 7.0 * k, size.y * 0.5 - 13.0 * k, 14.0 * k, 26.0 * k)
		draw_colored_polygon(HudKit.para(knob.grow(2.0 * k)), HudKit.INK)
		draw_colored_polygon(HudKit.para(knob), Color.WHITE)
		if has_focus() and HudKit.show_focus:
			draw_polyline(HudKit.para_ring(knob.grow(5.0 * k)), Color.WHITE, 2.5 * k, true)


## Tick box (right-aligned in its 44 px hit area).
class Check extends Press:
	signal toggled(on: bool)
	var checked := false

	func _init() -> void:
		super()
		pressed.connect(func(): checked = not checked; toggled.emit(checked); queue_redraw())

	## A slanted switch: knob left and grey = off, right and white on the accent = on (as the menus' switches).
	func _draw() -> void:
		var k := HudKit.K
		var b := Rect2(size.x - 48.0 * k, size.y * 0.5 - 12.0 * k, 46.0 * k, 24.0 * k)
		var track := HudKit.accent() if checked else (HudKit.BUTTON.lightened(0.14) if hover else HudKit.BUTTON)
		draw_colored_polygon(HudKit.para(b), track)
		if not checked:
			draw_polyline(HudKit.para_ring(b), Color(1, 1, 1, 0.28), 1.0 * k, true)
		var kn := Rect2(b.position.x + (26.0 * k if checked else 4.0 * k), b.position.y + 4.0 * k, 16.0 * k, 16.0 * k)
		var kq := HudKit.para(kn)
		var lift := HudKit.slant(b.size.y, kn.position.y - b.position.y) - HudKit.slant(kn.size.y, 0.0)   # follow the track's lean
		for i in kq.size():
			kq[i].x += lift
		draw_colored_polygon(kq, Color.WHITE if checked else Color("8f9ba3"))


## Number with - and + buttons (hold to keep going). No typing, so it never steals the keyboard.
class Stepper extends Control:
	signal changed(v: float)
	var lo := 0.0
	var hi := 100.0
	var step := 1.0
	var value := 0.0
	var decimals := 0
	var _minus := TextButton.new()
	var _plus := TextButton.new()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		for b in [_minus, _plus]:
			var tb: TextButton = b
			tb.repeat = true
			tb.px = 20.0
			add_child(tb)
		_minus.text = "−"
		_plus.text = "+"
		_minus.pressed.connect(func(): _bump(-1.0))
		_plus.pressed.connect(func(): _bump(1.0))
		resized.connect(_lay)

	func _bump(dir: float) -> void:
		var v := clampf(snappedf(value + dir * step, step), lo, hi)
		if not is_equal_approx(v, value):
			value = v
			changed.emit(v)
			queue_redraw()

	func _lay() -> void:
		var bw := 44.0 * HudKit.K
		_minus.position = Vector2.ZERO
		_minus.size = Vector2(bw, size.y)
		_plus.position = Vector2(size.x - bw, 0)
		_plus.size = Vector2(bw, size.y)
		_minus._changed()
		_plus._changed()

	func _draw() -> void:
		var k := HudKit.K
		var s := ("%.*f" % [decimals, value]) if decimals > 0 else str(int(round(value)))
		HudKit.text_c(self, HudKit.num(), size.x * 0.5, size.y * 0.5 + 26.0 * 0.34 * k, s, 26, Color.WHITE)


## Round colour swatch. `selected` puts a white ring round it.
class Swatch extends Press:
	var color := Color.WHITE
	var selected := false

	func _draw() -> void:
		var k := HudKit.K
		var r := Rect2(size * 0.5 - Vector2(12, 12) * k, Vector2(24, 24) * k)
		if selected:
			draw_polyline(HudKit.para_ring(r.grow(4.0 * k)), Color.WHITE, 2.0 * k, true)
		draw_colored_polygon(HudKit.para(r.grow(1.5 * k)), HudKit.INK)
		draw_colored_polygon(HudKit.para(r), color)
