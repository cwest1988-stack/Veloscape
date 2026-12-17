class_name UIWidgets
extends RefCounted
## Theme + custom-drawn widgets (elevation profile, minimap, workout chart, rolling time charts)
## and training zones. The in-ride HUD's own panels are in hud_panels.gd / hud_kit.gd.

const BG := Color(0.145, 0.175, 0.195, 0.90)
const AMBER := Color("ef6c40")
const AMBER_HOV := Color("ff8257")
const ACCENT := Color("ef6c40")
const SAGE := Color("4c6b64")
const MINT := Color("65c4a3")
const TEXT := Color("edf1f3")
const MUTED := Color("8f9ba3")

# Dark glass, as the ride screen (8 Dec 2026). AMBER / ACCENT are only the default; use accent() for the chosen colour.
const CREAM := Color(0.035, 0.042, 0.065, 0.86)
const CREAM_INSET := Color(0.015, 0.02, 0.035, 0.78)
const CREAM_BTN := Color(0.07, 0.085, 0.115, 0.90)
const CREAM_BTN_HOV := Color(0.12, 0.14, 0.18, 0.96)
const CREAM_BORDER := Color(1.0, 1.0, 1.0, 0.12)
const INK := Color("edf1f3")
const INK_MUTED := Color("8f9ba3")
const DARK_FRAME := Color("ffffff")

## The ride screen's own theme (the few stock controls it has, e.g. the colour picker): the menus' slanted look.
static func make_theme() -> Theme:
	var th := Theme.new()
	th.default_font = HudKit.txt()
	th.default_font_size = 18
	th.set_stylebox("panel", "PanelContainer", panel_box(18, 14, 18, 14))
	var bb := button_boxes(10, 6, 10, 6)
	for k in ["normal", "hover", "pressed", "disabled", "focus"]:
		th.set_stylebox(k, "Button", bb[k])
	th.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	th.set_color("font_color", "Label", TEXT)
	th.set_color("font_color", "Button", TEXT)
	th.set_color("font_hover_color", "Button", Color.WHITE)
	th.set_color("font_pressed_color", "Button", Color.WHITE)
	th.set_color("font_disabled_color", "Button", Color(0.6, 0.64, 0.7, 0.45))
	return th


## The menus wear the ride screen's look (owner, 8 Dec 2026: "Make the home menu screen and in game menus match"):
## dark glass panels with a coloured edge bar, slanted buttons, switches and boxes, all in the ride screen's accent colour
## (Settings.hud_accent). Styles that use the accent read it when they are drawn (HudKit.SlantBox.accent_mask).
const GLASS := Color(0.08, 0.13, 0.20, 0.90)          # Grand Tour navy page panels
const GLASS_BTN := Color(0.11, 0.17, 0.26, 0.94)      # buttons, choices
const GLASS_HOV := Color(0.17, 0.26, 0.37, 0.98)
const GLASS_INSET := Color(0.06, 0.10, 0.16, 0.88)    # text boxes, lists, bar tracks
const HAIRLINE := Color(0.42, 0.53, 0.65, 0.55)
const STRIPE_BLUE := Color("2b6bff")                  # third colour of the TV stripe (HudKit.BLUE)

static func accent() -> Color:
	return HudKit.accent()

## A slanted glass style: fill, hairline, content margins (canvas px). Straight when `lean_cap` is 0.
static func slant_box(fill: Color, ml := 14.0, mt := 8.0, mr := 14.0, mb := 8.0, lean_cap := -1.0) -> HudKit.SlantBox:
	var sb := HudKit.SlantBox.new()
	sb.fill = fill
	sb.line = HAIRLINE
	sb.max_lean = lean_cap
	sb.margins(ml, mt, mr, mb)
	return sb

## The page panel: straight deep navy glass with a warm gold accent bar down its left edge.
static func panel_box(ml := 26.0, mt := 18.0, mr := 22.0, mb := 18.0) -> HudKit.SlantBox:
	var sb := slant_box(GLASS, ml, mt, mr, mb, 0.0)
	sb.edge = Color("f7b538")
	sb.edge_w = 4.0
	sb.accent_mask = 0
	sb.line = Color(0.44, 0.55, 0.67, 0.65)
	sb.line_w = 1.5
	sb.shadow = 10.0
	return sb

## Button looks: normal, hover (lighter navy, gold underline), pressed (gold), disabled, focus (gold outline).
static func button_boxes(ml := 16.0, mt := 8.0, mr := 16.0, mb := 8.0) -> Dictionary:
	var n := slant_box(GLASS_BTN, ml, mt, mr, mb, 4.0)
	n.line = Color(0.42, 0.53, 0.65, 0.65)
	var h := n.copy()
	h.fill = GLASS_HOV
	h.line = Color("ffd66b")
	h.bottom = Color("f7b538")
	h.bottom_w = 3.0
	h.accent_mask = 0
	var p := n.copy()
	p.fill = Color("c9851e")
	p.line = Color("ffd66b")
	p.accent_mask = 0
	var d := n.copy()
	d.fill = Color(0.07, 0.10, 0.15, 0.55)
	d.line = Color(0.4, 0.5, 0.6, 0.22)
	return {"normal": n, "hover": h, "pressed": p, "disabled": d, "focus": focus_ring(4.0)}

## Where a game controller / the keyboard is (9 Dec 2026): a bold white slanted outline just outside the control,
## drawn only while HudKit.show_focus (a mouse click hides it again).
static func focus_ring(lean_cap := -1.0) -> HudKit.SlantBox:
	var f := HudKit.SlantBox.new()
	f.fill = Color(0, 0, 0, 0)
	f.line = Color(1, 1, 1, 1)
	f.line_w = 3.0
	f.grow = 4.0
	f.max_lean = lean_cap
	f.focus_only = true
	return f

## The TV stripe (accent / white / blue) as three slanted bars, for under titles.
class Stripe extends Control:
	var parts := [0.58, 0.14, 0.28]

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var cols := [HudKit.accent(), Color(1, 1, 1, 0.95), UIWidgets.STRIPE_BLUE]
		var o := size.y * 0.5 * HudKit.SKEW
		var gap := 3.0
		var x := 0.0
		var total := size.x - gap * 2.0
		for i in 3:
			var w: float = total * float(parts[i])
			draw_colored_polygon(PackedVector2Array([Vector2(x + o, 0), Vector2(x + w + o, 0), Vector2(x + w - o, size.y),
				Vector2(x - o, size.y)]), cols[i])
			x += w + gap

## A switch for CheckButtons: a slanted track with a square knob (left and grey = off, right and white on the accent = on).
static func _switch_icon(on: bool, dim := false) -> ImageTexture:
	const W := 60
	const H := 28
	var img := Image.create_empty(W, H, false, Image.FORMAT_RGBA8)
	var acc := HudKit.accent()
	var track := Color(acc.r, acc.g, acc.b, 1.0) if on else Color(1, 1, 1, 0.12)
	var rim := Color(1, 1, 1, 0.0) if on else Color(1, 1, 1, 0.28)
	var knob := Color.WHITE if on else Color("8f9ba3")
	var kx := 36.0 if on else 6.5
	for y in H:
		for x in W:
			var cov_t := 0.0
			var cov_r := 0.0
			var cov_k := 0.0
			for sy in 4:
				for sx in 4:
					var py := y + (sy + 0.5) / 4.0
					var px := x + (sx + 0.5) / 4.0 - (H * 0.5 - py) * HudKit.SKEW
					var in_t := px >= 3.0 and px <= W - 3.0 and py >= 2.0 and py <= H - 2.0
					var in_i := px >= 4.2 and px <= W - 4.2 and py >= 3.2 and py <= H - 3.2
					if in_t:
						cov_t += 1.0
						if not in_i:
							cov_r += 1.0
					if px >= kx and px <= kx + 17.5 and py >= 6.0 and py <= H - 6.0:
						cov_k += 1.0
			var c := Color(track, track.a * cov_t / 16.0)
			if cov_r > 0.0:
				c = c.blend(Color(rim, rim.a * cov_r / 16.0))
			if cov_k > 0.0:
				c = c.blend(Color(knob, cov_k / 16.0))
			if dim:
				c.a *= 0.45
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

static func make_menu_theme() -> Theme:
	var th := Theme.new()
	th.default_font = HudKit.txt()
	th.default_font_size = 18

	th.set_stylebox("panel", "PanelContainer", panel_box())

	var bb := button_boxes(14.0, 8.0, 14.0, 8.0)
	for t in ["Button", "OptionButton"]:
		th.set_stylebox("normal", t, bb["normal"])
		th.set_stylebox("hover", t, bb["hover"])
		th.set_stylebox("pressed", t, bb["pressed"] if t == "Button" else bb["hover"])
		th.set_stylebox("hover_pressed", t, bb["pressed"] if t == "Button" else bb["hover"])
		th.set_stylebox("disabled", t, bb["disabled"])
		th.set_stylebox("focus", t, bb["focus"])
	th.set_color("font_color", "Label", INK)
	th.set_color("font_color", "Button", INK)
	th.set_color("font_hover_color", "Button", Color.WHITE)
	th.set_color("font_focus_color", "Button", Color.WHITE)
	th.set_color("font_pressed_color", "Button", Color.WHITE)
	th.set_color("font_hover_pressed_color", "Button", Color.WHITE)
	th.set_color("font_disabled_color", "Button", Color(0.6, 0.64, 0.70, 0.45))

	# Switches: the box stays glass whether on or off; the switch icon shows the state.
	for cname in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		th.set_color(cname, "CheckButton", INK)
		th.set_color(cname, "OptionButton", INK)
	th.set_stylebox("normal", "CheckButton", bb["normal"])
	th.set_stylebox("pressed", "CheckButton", bb["normal"])
	th.set_stylebox("hover", "CheckButton", bb["hover"])
	th.set_stylebox("hover_pressed", "CheckButton", bb["hover"])
	th.set_stylebox("disabled", "CheckButton", bb["disabled"])
	th.set_stylebox("focus", "CheckButton", bb["focus"])
	th.set_icon("checked", "CheckButton", _switch_icon(true))
	th.set_icon("unchecked", "CheckButton", _switch_icon(false))
	th.set_icon("checked_disabled", "CheckButton", _switch_icon(true, true))
	th.set_icon("unchecked_disabled", "CheckButton", _switch_icon(false, true))

	var le := slant_box(GLASS_INSET, 12.0, 6.0, 12.0, 6.0)
	var le_f := le.copy()
	le_f.line = Color(1, 1, 1, 1)
	le_f.line_w = 1.5
	le_f.bottom = Color(1, 1, 1, 1)
	le_f.bottom_w = 2.0
	le_f.accent_mask = 4 | 8
	th.set_stylebox("normal", "LineEdit", le)
	th.set_stylebox("focus", "LineEdit", le_f)
	th.set_stylebox("read_only", "LineEdit", le)
	th.set_color("font_color", "LineEdit", INK)
	th.set_color("font_placeholder_color", "LineEdit", INK_MUTED)
	th.set_color("caret_color", "LineEdit", accent())
	th.set_color("selection_color", "LineEdit", Color(accent(), 0.35))

	var pbar_bg := slant_box(GLASS_INSET, 0, 0, 0, 0)
	var pbar_fg := slant_box(Color(1, 1, 1, 1), 0, 0, 0, 0)
	pbar_fg.line = Color(0, 0, 0, 0)
	pbar_fg.accent_mask = 1
	th.set_stylebox("background", "ProgressBar", pbar_bg)
	th.set_stylebox("fill", "ProgressBar", pbar_fg)

	var pop := slant_box(Color(0.035, 0.042, 0.065, 0.97), 8.0, 6.0, 6.0, 6.0, 0.0)
	pop.edge = Color(1, 1, 1, 1)
	pop.edge_w = 4.0
	pop.accent_mask = 2
	pop.shadow = 8.0
	th.set_stylebox("panel", "PopupMenu", pop)
	var pop_hv := slant_box(Color(1, 1, 1, 1), 0, 0, 0, 0)
	pop_hv.line = Color(0, 0, 0, 0)
	pop_hv.accent_mask = 1
	th.set_stylebox("hover", "PopupMenu", pop_hv)
	th.set_color("font_color", "PopupMenu", INK)
	th.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	th.set_color("font_separator_color", "PopupMenu", INK_MUTED)
	th.set_stylebox("panel", "TooltipPanel", slant_box(Color(0.035, 0.042, 0.065, 0.96), 10.0, 6.0, 10.0, 6.0, 0.0))
	th.set_color("font_color", "TooltipLabel", INK)

	var sb_track := StyleBoxFlat.new()
	sb_track.bg_color = Color(1, 1, 1, 0.05)
	var sb_grab := StyleBoxFlat.new()
	sb_grab.bg_color = Color(1.0, 1.0, 1.0, 0.24)
	var sb_grab_hv := StyleBoxFlat.new()
	sb_grab_hv.bg_color = accent()
	th.set_stylebox("scroll", "VScrollBar", sb_track)
	th.set_stylebox("grabber", "VScrollBar", sb_grab)
	th.set_stylebox("grabber_highlight", "VScrollBar", sb_grab_hv)
	th.set_stylebox("grabber_pressed", "VScrollBar", sb_grab_hv)
	return th


static func ink_label(text: String, size := 18, color := INK, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	return label(text, size, color, align)


## The main call to action (START RIDE, SAVE RIDE, BUILD & RIDE): Grand Tour warm gold bar.
static func style_primary_button(b: Button) -> void:
	b.add_theme_font_override("font", HudKit.num())
	var sb := slant_box(Color("cc861c"), 18.0, 6.0, 18.0, 6.0, 4.0)
	sb.line = Color("ffd66b")
	sb.line_w = 2.0
	sb.accent_mask = 0
	sb.shadow = 8.0
	var hv := sb.copy()
	hv.fill = Color("e59e2c")
	hv.bottom = Color.WHITE
	hv.bottom_w = 3.0
	hv.line = Color.WHITE
	var dis := slant_box(Color(0.20, 0.24, 0.30, 0.55), 18.0, 6.0, 18.0, 6.0, 4.0)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", hv)
	b.add_theme_stylebox_override("pressed", hv)
	b.add_theme_stylebox_override("hover_pressed", hv)
	b.add_theme_stylebox_override("focus", button_boxes()["focus"])
	b.add_theme_stylebox_override("disabled", dis)
	for cname in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(cname, Color("101822"))
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.45))
	b.add_theme_color_override("font_shadow_color", Color(1, 1, 1, 0.15))
	b.add_theme_constant_override("shadow_offset_y", 1)

## Anchor a control at (ax, ay) of its parent with a pixel offset/size; centred controls grow both ways.
static func place(c: Control, ax: float, ay: float, x: float, y: float, w: float, h: float) -> void:
	c.anchor_left = ax
	c.anchor_right = ax
	c.anchor_top = ay
	c.anchor_bottom = ay
	c.offset_left = x
	c.offset_top = y
	c.offset_right = x + w
	c.offset_bottom = y + h
	c.grow_horizontal = Control.GROW_DIRECTION_BOTH if ax == 0.5 else (Control.GROW_DIRECTION_BEGIN if ax == 1.0 else Control.GROW_DIRECTION_END)
	c.grow_vertical = Control.GROW_DIRECTION_BOTH if ay == 0.5 else (Control.GROW_DIRECTION_BEGIN if ay == 1.0 else Control.GROW_DIRECTION_END)

static func label(text: String, size := 18, color := TEXT, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = align
	return l

static func grade_color(g: float) -> Color:
	var p := g * 100.0
	if p < -2.0: return Color(0.35, 0.65, 0.95)
	if p < 2.0: return Color(0.55, 0.85, 0.45)
	if p < 5.0: return Color(0.98, 0.85, 0.3)
	if p < 8.0: return Color(0.98, 0.55, 0.2)
	if p < 12.0: return Color(0.92, 0.25, 0.2)
	return Color(0.6, 0.15, 0.45)


class Profile extends Control:
	## Full-route elevation profile with gradient colouring, climbs and current position.
	var world: WorldData
	var pos_s := 0.0
	var window_m := 0.0      # 0 = whole route, else metres ahead to show

	func _draw() -> void:
		if world == null:
			return
		var w := size.x
		var h := size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.09, 0.12, 0.17, 0.96))
		var s0 := 0.0
		var s1 := world.length
		if window_m > 0.0:
			s0 = maxf(0.0, pos_s - window_m * 0.15)
			s1 = minf(world.length, s0 + window_m)
		var n := int(w / 3.0)
		var lo := INF
		var hi := -INF
		for i in n + 1:
			var e := world.elevation_at(lerpf(s0, s1, float(i) / n))
			lo = minf(lo, e)
			hi = maxf(hi, e)
		var span := maxf(hi - lo, 40.0)
		lo -= span * 0.1
		span *= 1.25
		var prev := Vector2.ZERO
		for i in n + 1:
			var s := lerpf(s0, s1, float(i) / n)
			var e := world.elevation_at(s)
			var p := Vector2(w * float(i) / n, h - (e - lo) / span * (h - 18.0) - 4.0)
			if i > 0:
				var g := world.grade_at(s)
				var col := UIWidgets.grade_color(g)
				col.a = 0.85 if s <= pos_s else 0.55
				draw_polygon(PackedVector2Array([prev, p, Vector2(p.x, h), Vector2(prev.x, h)]), PackedColorArray([col, col, col, col]))
			prev = p
		# Climbs.
		for c in world.climbs:
			if c["end"] < s0 or c["start"] > s1:
				continue
			var x0: float = (float(c["start"]) - s0) / (s1 - s0) * w
			var x1: float = (float(c["end"]) - s0) / (s1 - s0) * w
			draw_line(Vector2(x0, 2), Vector2(x1, 2), Color(1, 1, 1, 0.8), 3.0)
			draw_string(get_theme_default_font(), Vector2(x0 + 2, 16), "%s %.1f%%" % [c["category"], c["avg_grade"] * 100.0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.9))
		var xp := (pos_s - s0) / maxf(s1 - s0, 1.0) * w
		var ep := world.elevation_at(pos_s)
		var yp := h - (ep - lo) / span * (h - 18.0) - 4.0
		draw_line(Vector2(xp, 0), Vector2(xp, h), Color(1, 1, 1, 0.9), 2.0)
		draw_circle(Vector2(xp, yp), 6.0, UIWidgets.ACCENT)
		draw_string(get_theme_default_font(), Vector2(6, h - 6), "%d m" % int(lo + span * 0.1), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.6))


class MiniMap extends Control:
	## North-up route map with the rider position, over a satellite image when the world has one
	## (satellite.jpg / satellite.json, made by builder/veloscape_builder/satellite.py).
	var world: WorldData
	var pos := Vector3.ZERO
	var heading := Vector3.FORWARD
	var _pts := PackedVector2Array()
	var _bounds := Rect2()
	var _sat: Texture2D
	## Satellite pictures already decoded, by world folder: a journey decodes the next section's on its worker thread
	## (journey.gd), so the map doesn't stall the ride decoding it at the cut.
	static var sat_cache := {}
	var _sat_rect := Rect2()   # world x/z area covered by the image
	var _sat_credit := ""

	## A browser preview has raw route points, before the riding line is calculated.
	func show_start(w: WorldData) -> void:
		set_world(w)
		pos = Vector3(w.route[0], w.route[1], w.route[2])
		var next := WorldData.ROUTE_STRIDE
		heading = Vector3(w.route[next] - pos.x, 0, w.route[next + 2] - pos.z).normalized()
		queue_redraw()

	func set_world(w: WorldData) -> void:
		world = w
		_pts.clear()
		_load_satellite(w)
		var step := maxi(1, w.route_n / 600)
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for i in range(0, w.route_n, step):
			var p := Vector2(w.route[i * WorldData.ROUTE_STRIDE], w.route[i * WorldData.ROUTE_STRIDE + 2])
			_pts.append(p)
			mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.y))
			mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.y))
		_bounds = Rect2(mn, mx - mn)

	func _load_satellite(w: WorldData) -> void:
		_sat = null
		var jp := w.dir.path_join("satellite.json")
		if not FileAccess.file_exists(jp):
			return
		var m = JSON.parse_string(FileAccess.get_file_as_string(jp))
		if typeof(m) != TYPE_DICTIONARY:
			return
		if sat_cache.has(w.dir):
			_sat = sat_cache[w.dir]
		elif w.has_meta("minimap_satellite"):
			_sat = w.get_meta("minimap_satellite")
		else:
			var img := Image.new()
			if img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(w.dir.path_join(str(m.get("file", "satellite.jpg"))))) != OK:
				return
			img.generate_mipmaps()
			_sat = ImageTexture.create_from_image(img)
			# The route picker, ride setup and title share the selected route's texture.
			w.set_meta("minimap_satellite", _sat)
		var x0: float = m["x0"]
		var z0: float = m["z0"]
		var x1: float = m["x1"]
		var z1: float = m["z1"]
		_sat_rect = Rect2(Vector2(x0, z0), Vector2(x1 - x0, z1 - z0))
		_sat_credit = str(m.get("attribution", ""))
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS  # smooth when shrunk to minimap size

	func _map(p: Vector2) -> Vector2:
		var pad := minf(14.0, minf(size.x, size.y) * 0.25)
		var sc := minf(maxf(size.x - pad * 2.0, 1.0) / maxf(_bounds.size.x, 1.0), maxf(size.y - pad * 2.0, 1.0) / maxf(_bounds.size.y, 1.0))
		var off := (size - _bounds.size * sc) * 0.5
		return off + (p - _bounds.position) * sc

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.09, 0.12, 0.17, 0.96))
		if _sat:
			# Only the part of the image inside the map box.
			var a := _map(_sat_rect.position)
			var dst := Rect2(a, _map(_sat_rect.end) - a)
			var vis := dst.intersection(Rect2(Vector2.ZERO, size))
			if vis.has_area():
				var tsz := Vector2(_sat.get_width(), _sat.get_height())
				var src := Rect2((vis.position - a) / dst.size * tsz, vis.size / dst.size * tsz)
				draw_texture_rect_region(_sat, vis, src, Color(0.92, 0.92, 0.92))
		if _pts.size() < 2:
			return
		var mapped := PackedVector2Array()
		for p in _pts:
			mapped.append(_map(p))
		draw_polyline(mapped, Color(0, 0, 0, 0.5), 5.0, true)
		draw_polyline(mapped, Color(0.95, 0.95, 0.95, 0.9), 2.5, true)
		draw_circle(mapped[0], 4.0, Color(0.3, 0.9, 0.4))
		var c := _map(Vector2(pos.x, pos.z))
		var d := Vector2(heading.x, heading.z).normalized()
		var side := Vector2(-d.y, d.x)
		draw_colored_polygon(PackedVector2Array([c + d * 10, c - d * 6 + side * 6, c - d * 6 - side * 6]), UIWidgets.ACCENT)
		draw_string(get_theme_default_font(), Vector2(size.x - 18, 18), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.7))
		if _sat and _sat_credit != "":
			draw_string(get_theme_default_font(), Vector2(6, size.y - 6), _sat_credit, HORIZONTAL_ALIGNMENT_LEFT, size.x - 12, 10, Color(1, 1, 1, 0.6))


class WorkoutChart extends Control:
	var session = null
	var ftp := 230.0

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.09, 0.12, 0.17, 0.96))
		if session == null:
			return
		var total: float = session.total
		var maxf_ := 1.3
		for st in session.steps:
			maxf_ = maxf(maxf_, maxf(float(st[1]), float(st[2])) + 0.1)
		var t := 0.0
		for st in session.steps:
			var x0 := t / total * size.x
			var x1 := (t + float(st[0])) / total * size.x
			var f0 := float(st[1])
			var f1 := float(st[2])
			if f0 < 0:
				f0 = 0.5
				f1 = 0.5
			var y0 := size.y - f0 / maxf_ * size.y
			var y1 := size.y - f1 / maxf_ * size.y
			var col := _zone((f0 + f1) * 0.5)
			col.a = 0.9 if t + float(st[0]) <= session.elapsed else 0.6
			draw_colored_polygon(PackedVector2Array([Vector2(x0, size.y), Vector2(x0, y0), Vector2(x1, y1), Vector2(x1, size.y)]), col)
			t += float(st[0])
		var xp: float = session.elapsed / total * size.x
		draw_line(Vector2(xp, 0), Vector2(xp, size.y), Color.WHITE, 2.0)
		var yftp := size.y - 1.0 / maxf_ * size.y
		draw_dashed_line(Vector2(0, yftp), Vector2(size.x, yftp), Color(1, 1, 1, 0.4), 1.0, 6.0)

	static func _zone(f: float) -> Color:
		return UIWidgets.POWER_ZONE_COLORS[UIWidgets.power_zone(f * 100.0, 100.0) - 1]


# --------------------------------------------------------------------------- training zones
## Coggan power zones (fraction of FTP: Z1 < 0.55, Z2 < 0.75, Z3 < 0.90, Z4 < 1.05, Z5 < 1.20, Z6),
## coloured grey / blue / green / yellow / orange / red (the HUD's zone colours).
const POWER_ZONE_TOPS := [0.55, 0.75, 0.90, 1.05, 1.20]
const POWER_ZONE_COLORS := [Color("8a93a6"), Color("4da3ff"), Color("5bd16a"),
	Color("f5d547"), Color("ff9a3c"), Color("ff5a5a")]
## Heart-rate zones (fraction of max HR: Z1 < 0.6, Z2 < 0.7, Z3 < 0.8, Z4 < 0.9, Z5).
const HR_ZONE_TOPS := [0.6, 0.7, 0.8, 0.9]
const HR_ZONE_COLORS := [Color(0.55, 0.58, 0.62), Color(0.22, 0.56, 0.98), Color(0.32, 0.80, 0.40),
	Color(0.99, 0.55, 0.18), Color(0.93, 0.20, 0.22)]

static func power_zone(watts: float, ftp: float) -> int:
	var f := watts / maxf(ftp, 1.0)
	for i in POWER_ZONE_TOPS.size():
		if f < POWER_ZONE_TOPS[i]:
			return i + 1
	return 6

static func _panel_box(alpha := 0.74) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.06, 0.08, alpha)
	sb.set_corner_radius_all(10)
	return sb


## Rolling chart of the last `window` seconds (one value per second, oldest first): zone-coloured
## bars (power) or a filled line over zone bands (heart rate), with a header (title, big current
## value, small stats) and optional dashed reference lines.
class TimeChart extends Control:
	var title := ""
	var unit := ""
	var color := Color(0.4, 0.8, 1.0)
	var values := PackedFloat32Array()
	var window := 180
	var floor_max := 100.0          # the y scale is at least 0..floor_max, else fits the data
	var y_min := 0.0
	var bars := false               # bars coloured by zone (else a line)
	var zone_tops: Array = []       # zone upper bounds in the chart's units
	var zone_colors: Array = []
	var bands := false              # zone bands behind a line chart
	var refs: Array = []            # [[value, label], ...] dashed lines
	var big := "--"
	var big_color := Color.WHITE
	var stats := ""
	var cel := false                # the HUD supplies its own cel-shaded background (HudKit.Bg)
	var font_num: Font              # optional fonts: the big number, and everything else
	var font_text: Font

	func _draw() -> void:
		var font := font_text if font_text != null else get_theme_default_font()
		var nfont := font_num if font_num != null else font
		if not cel:
			draw_style_box(UIWidgets._panel_box(), Rect2(Vector2.ZERO, size))
		draw_string(font, Vector2(12, 21), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UIWidgets.MUTED)
		var bw := nfont.get_string_size(big, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
		var uw := font.get_string_size(unit, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		draw_string(nfont, Vector2(size.x - 12 - uw - 4 - bw, 26), big, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, big_color)
		draw_string(font, Vector2(size.x - 12 - uw, 25), unit, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UIWidgets.MUTED)
		if stats != "":
			draw_string(font, Vector2(12 + font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 12, 21),
				stats, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.55))
		var plot := Rect2(10, 34, size.x - 20, size.y - 44)
		var hi := floor_max
		var start := maxi(0, values.size() - window)
		for i in range(start, values.size()):
			hi = maxf(hi, values[i] * 1.1)
		for rv in refs:
			hi = maxf(hi, float(rv[0]) * 1.08)
		var yof := func(v: float) -> float:
			return plot.end.y - clampf((v - y_min) / maxf(hi - y_min, 1e-3), 0.0, 1.0) * plot.size.y
		# Zone bands.
		if bands and not zone_tops.is_empty():
			var lo_v := y_min
			for zi in zone_colors.size():
				var top_v: float = zone_tops[zi] if zi < zone_tops.size() else hi
				var c: Color = zone_colors[zi]
				c.a = 0.10
				var y0: float = yof.call(minf(top_v, hi))
				var y1: float = yof.call(lo_v)
				if y1 > y0:
					draw_rect(Rect2(plot.position.x, y0, plot.size.x, y1 - y0), c)
				lo_v = top_v
		# Light grid.
		for k in 3:
			var gy := plot.position.y + plot.size.y * (k + 1) / 4.0
			draw_line(Vector2(plot.position.x, gy), Vector2(plot.end.x, gy), Color(1, 1, 1, 0.05), 1.0)
		var dx := plot.size.x / float(window)
		var n := values.size() - start
		var x0 := plot.end.x - n * dx
		if bars:
			for i in n:
				var v := values[start + i]
				var c: Color = color
				for zi in zone_tops.size():
					if v < float(zone_tops[zi]):
						c = zone_colors[zi]
						break
					c = zone_colors[mini(zi + 1, zone_colors.size() - 1)]
				var y: float = yof.call(v)
				draw_rect(Rect2(x0 + i * dx, y, maxf(dx - 0.6, 0.8), plot.end.y - y), c)
		elif n >= 2:
			var pts := PackedVector2Array()
			for i in n:
				pts.append(Vector2(x0 + (i + 0.5) * dx, yof.call(values[start + i])))
			var fill := pts.duplicate()
			fill.append(Vector2(pts[pts.size() - 1].x, plot.end.y))
			fill.append(Vector2(pts[0].x, plot.end.y))
			var fc := color
			fc.a = 0.18
			draw_colored_polygon(fill, fc)
			draw_polyline(pts, color, 2.0, true)
		for rv in refs:
			var ry: float = yof.call(float(rv[0]))
			draw_dashed_line(Vector2(plot.position.x, ry), Vector2(plot.end.x, ry), Color(1, 1, 1, 0.45), 1.0, 5.0)
			draw_string(font, Vector2(plot.position.x + 2, ry - 3), str(rv[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.6))
		draw_string(font, Vector2(plot.position.x + 2, size.y - 3), "-%d min" % int(window / 60), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.35))
