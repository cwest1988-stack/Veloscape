extends RefCounted
## Reusable chunky integer-pixel octagonal bike computer chassis & UI helpers.
## Generates crisp NEAREST-filtered beveled hardware shells of any art-pixel dimensions
## so both the corner HUD computer AND all pop-up menus (Pause, Options & Data Fields,
## Trainer, Ride Settings, and Ride Summary) share the exact same iconic pixel hardware.

const PixelFont := preload("res://scripts/pixel_font.gd")

static var _cache := {}


## Procedurally builds and caches an integer-pixel octagonal beveled bike computer chassis
## with 45-deg chamfered corners, directional grey bevels, 4 raised side buttons,
## diagonal glass reflection, bottom chin ridge, and transparent LCD cutout.
static func get_shell_texture(w: int, h: int, scr_x0: int, scr_y0: int, scr_x1: int, scr_y1: int) -> ImageTexture:
	var key := "%dx%d_%d_%d_%d_%d" % [w, h, scr_x0, scr_y0, scr_x1, scr_y1]
	if _cache.has(key):
		return _cache[key]

	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))

	var ink := Color("0f141a")
	var rim_hi := Color("637180")
	var body_hi := Color("495461")
	var body_mid := Color("363f4a")
	var body_lo := Color("252c35")
	var recess := Color("171d24")
	var glass_dark := Color("141a22")
	var glass_glint := Color("222c38")
	var btn_hi := Color("55616f")
	var btn_mid := Color("39424e")
	var btn_lo := Color("222830")

	var bx0 := 4
	var bx1 := w - 5
	var by0 := 2
	var by1 := h - 3
	var cut_out := 10
	var cut_in := 7
	var cut_glass := 6

	var in_oct := func(x: int, y: int, x0: int, y0: int, x1: int, y1: int, c: int) -> int:
		if x < x0 or x > x1 or y < y0 or y > y1:
			return -1
		var dl := x - x0
		var dr := x1 - x
		var dt := y - y0
		var db := y1 - y
		var d_edge := mini(mini(dl, dr), mini(dt, db))
		var d_tl := dl + dt - c
		var d_tr := dr + dt - c
		var d_bl := dl + db - c
		var d_br := dr + db - c
		return mini(d_edge, mini(mini(d_tl, d_tr), mini(d_bl, d_br)))

	# 1. Stepped pixel drop shadow
	for y in h:
		for x in w:
			if in_oct.call(x - 2, y - 2, bx0, by0, bx1, by1, cut_out) >= 0:
				img.set_pixel(x, y, Color(0, 0, 0, 0.36))

	# 2. Four chunky raised pixel side hardware buttons (2 left, 2 right)
	var b1_0 := int(round(float(h) * 0.24))
	var b1_1 := int(round(float(h) * 0.40))
	var b2_0 := int(round(float(h) * 0.61))
	var b2_1 := int(round(float(h) * 0.77))
	var btn_ys := [[b1_0, b1_1], [b2_0, b2_1]]
	for span in btn_ys:
		var y0: int = span[0]
		var y1: int = span[1]
		for y in range(y0, y1 + 1):
			for x in range(0, bx0 + 1):
				if (y == y0 or y == y1) and x == 0:
					continue
				if x == 0 or y == y0 or y == y1:
					img.set_pixel(x, y, ink)
				elif x == 1:
					img.set_pixel(x, y, btn_hi)
				elif x == 2:
					img.set_pixel(x, y, btn_mid)
				else:
					img.set_pixel(x, y, btn_lo)
		for y in range(y0, y1 + 1):
			for x in range(bx1, w):
				if (y == y0 or y == y1) and x == w - 1:
					continue
				if x == w - 1 or y == y0 or y == y1:
					img.set_pixel(x, y, ink)
				elif x == w - 2:
					img.set_pixel(x, y, btn_lo)
				elif x == w - 3:
					img.set_pixel(x, y, btn_mid)
				else:
					img.set_pixel(x, y, btn_hi)

	# 3. Main chunky pixel octagonal body + directional bevel facets + dark glass bezel
	var glint_cut := float(w) * 0.56 + float(h) * 0.14
	for y in range(by0, by1 + 1):
		for x in range(bx0, bx1 + 1):
			var d_out: int = in_oct.call(x, y, bx0, by0, bx1, by1, cut_out)
			if d_out < 0:
				continue
			if d_out == 0:
				img.set_pixel(x, y, ink)
				continue
			var d_mid: int = in_oct.call(x, y, bx0 + 5, by0 + 5, bx1 - 5, by1 - 5, cut_in)
			if d_mid < 0:
				var col := body_mid
				if d_out == 1 and (y < by0 + 12 or x < bx0 + 12):
					col = rim_hi
				elif y < by0 + 6 or x < bx0 + 6:
					col = body_hi
				elif y > by1 - 6 or x > bx1 - 6:
					col = body_lo
				var cx := mini(x - bx0, bx1 - x)
				var cy := mini(y - by0, by1 - y)
				if cx == cy and cx < 9:
					col = col.darkened(0.26)
				img.set_pixel(x, y, col)
			elif d_mid == 0:
				img.set_pixel(x, y, recess)
			else:
				var d_gl: int = in_oct.call(x, y, bx0 + 7, by0 + 7, bx1 - 7, by1 - 7, cut_glass)
				if d_gl < 0:
					img.set_pixel(x, y, body_lo.lightened(0.10) if (y < by0 + 8 or x < bx0 + 8) else ink)
				else:
					var glint := float(x - bx0) + float(y - by0) * 0.72 < glint_cut
					img.set_pixel(x, y, glass_glint if glint else glass_dark)

	# 4. Chunky pixel bottom chin ridge notch
	var chin_half := clampi(w / 7, 10, 24)
	for y in range(by1 - 4, by1):
		for x in range(w / 2 - chin_half, w / 2 + chin_half):
			if y == by1 - 4 or x == w / 2 - chin_half or x == w / 2 + chin_half - 1:
				img.set_pixel(x, y, ink)
			elif y == by1 - 3:
				img.set_pixel(x, y, body_hi)
			else:
				img.set_pixel(x, y, body_lo)

	# 5. Crisp 1-art-px dark inner frame + transparent punch-out for LCD screen
	for y in range(scr_y0 - 1, scr_y1 + 1):
		for x in range(scr_x0 - 1, scr_x1 + 1):
			if x < scr_x0 or x >= scr_x1 or y < scr_y0 or y >= scr_y1:
				img.set_pixel(x, y, ink)
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))

	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Procedurally builds and caches a sleek integer-pixel Smartphone hardware chassis
## (rounded metallic titanium frame, slim dark glass bezel, volume/mute & power side buttons,
## subtle diagonal glass reflection, and transparent screen cutout).
static func get_phone_texture(w: int, h: int, scr_x0: int, scr_y0: int, scr_x1: int, scr_y1: int, landscape := false) -> ImageTexture:
	var key := "phone_%dx%d_%d_%d_%d_%d_%s" % [w, h, scr_x0, scr_y0, scr_x1, scr_y1, "L" if landscape else "P"]
	if _cache.has(key):
		return _cache[key]

	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))

	var ink := Color("0d1117")
	var frame_hi := Color("7d8b9c")
	var frame_mid := Color("4c5664")
	var frame_lo := Color("2b323c")
	var bezel_dark := Color("12171e")
	var bezel_glint := Color("1e2631")
	var btn_hi := Color("738090")
	var btn_lo := Color("2f3742")

	var bx0 := 2
	var bx1 := w - 3
	var by0 := 2
	var by1 := h - 3
	var rad := 9.0

	# Rounded rectangle signed distance inside box (positive = inside, 0 = border, <0 = outside)
	var in_round := func(x: int, y: int, x0: int, y0: int, x1: int, y1: int, r: float) -> float:
		if x < x0 or x > x1 or y < y0 or y > y1:
			return -1.0
		var ix0 := float(x0) + r
		var ix1 := float(x1) - r
		var iy0 := float(y0) + r
		var iy1 := float(y1) - r
		var cx := clampf(float(x), ix0, ix1)
		var cy := clampf(float(y), iy0, iy1)
		var dx := float(x) - cx
		var dy := float(y) - cy
		if dx == 0.0 and dy == 0.0:
			return minf(minf(float(x - x0), float(x1 - x)), minf(float(y - y0), float(y1 - y)))
		return r - sqrt(dx * dx + dy * dy)

	# 1. Soft stepped drop shadow
	for y in h:
		for x in w:
			if in_round.call(x - 2, y - 2, bx0, by0, bx1, by1, rad) >= 0.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0.34))

	# 2. Slim metallic smartphone side buttons
	if not landscape:
		# Left rim: mute switch + volume up + volume down
		for span in [[30, 38], [46, 62], [68, 84]]:
			for y in range(int(span[0]), int(span[1]) + 1):
				img.set_pixel(0, y, ink)
				img.set_pixel(1, y, ink if (y == int(span[0]) or y == int(span[1])) else btn_hi)
				img.set_pixel(2, y, btn_lo)
		# Right rim: slim power button
		for y in range(52, 76):
			img.set_pixel(w - 1, y, ink)
			img.set_pixel(w - 2, y, ink if (y == 52 or y == 75) else btn_lo)
			img.set_pixel(w - 3, y, btn_hi)
	else:
		# Top rim: volume & power buttons in landscape orientation
		for span in [[34, 48], [54, 68], [134, 154]]:
			for x in range(int(span[0]), int(span[1]) + 1):
				img.set_pixel(x, 0, ink)
				img.set_pixel(x, 1, ink if (x == int(span[0]) or x == int(span[1])) else btn_hi)
				img.set_pixel(x, 2, btn_lo)

	# 3. Rounded metallic titanium smartphone frame + slim glossy black bezel
	var glint_cut := float(w) * 0.55 + float(h) * 0.16
	for y in range(by0, by1 + 1):
		for x in range(bx0, bx1 + 1):
			var d_out: float = in_round.call(x, y, bx0, by0, bx1, by1, rad)
			if d_out < 0.0:
				continue
			if d_out < 1.1:
				img.set_pixel(x, y, ink)
			elif d_out < 3.2:
				var col := frame_mid
				if y < by0 + 18 or x < bx0 + 14:
					col = frame_hi if d_out < 2.2 else frame_mid.lightened(0.12)
				elif y > by1 - 18 or x > bx1 - 14:
					col = frame_lo
				img.set_pixel(x, y, col)
			elif d_out < 4.2:
				img.set_pixel(x, y, ink)
			else:
				var glint := float(x - bx0) + float(y - by0) * 0.65 < glint_cut
				img.set_pixel(x, y, bezel_glint if glint else bezel_dark)

	# 4. Transparent rounded screen cutout
	var scr_rad := 4.5
	for y in range(scr_y0 - 1, scr_y1 + 1):
		for x in range(scr_x0 - 1, scr_x1 + 1):
			var ds: float = in_round.call(x, y, scr_x0, scr_y0, scr_x1 - 1, scr_y1 - 1, scr_rad)
			if ds >= 0.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			elif ds >= -1.2:
				img.set_pixel(x, y, ink)

	# 5. Subtle pixel camera lens / speaker earpiece notch on landscape left edge
	if landscape:
		var cy := h / 2
		for y in range(cy - 10, cy + 11):
			for x in range(scr_x0 - 3, scr_x0 + 2):
				if x >= 0 and x < w and y >= 0 and y < h:
					img.set_pixel(x, y, ink)
		img.set_pixel(scr_x0 - 1, cy, Color("29587a"))

	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


## Draws a crisp pixel Smartphone top status bar with time, Dynamic Island speaker/camera pill,
## 4-bar cellular signal, and battery icon.
static func draw_phone_status_bar(ci: CanvasItem, r: Rect2, px: float, clock_text: String, day := true) -> void:
	var bg := Color("dce6f0") if day else Color("0d131b")
	var fg := Color("111822") if day else Color("eaf2fa")
	ci.draw_rect(r, bg)

	# Left: crisp pixel time
	PixelFont.draw(ci, Vector2(r.position.x + 12.0, r.position.y + roundf((r.size.y - 7.0 * px) * 0.5)),
		clock_text, px, fg)

	# Center: Dynamic Island pill (speaker slit + camera lens dot)
	var isl_w := 96.0
	var isl_h := 18.0
	var isl := Rect2(roundf(r.position.x + (r.size.x - isl_w) * 0.5), r.position.y + roundf((r.size.y - isl_h) * 0.5), isl_w, isl_h)
	ci.draw_rect(isl, Color("0d1117"))
	ci.draw_rect(Rect2(isl.position.x + 18.0, isl.position.y + 7.0, 38.0, 4.0), Color("28323e"))
	ci.draw_rect(Rect2(isl.end.x - 20.0, isl.position.y + 5.0, 8.0, 8.0), Color("1b2b3b"))
	ci.draw_rect(Rect2(isl.end.x - 18.0, isl.position.y + 7.0, 4.0, 4.0), Color("3c78a8"))

	# Right: 4-bar pixel cellular signal + pixel battery icon
	var bx := r.end.x - 12.0 - 10.0 * px
	var by := r.position.y + roundf((r.size.y - 5.0 * px) * 0.5)
	ci.draw_rect(Rect2(bx, by, 9.0 * px, 5.0 * px), Color("cbd6e2") if day else Color("1c2633"))
	ci.draw_rect(Rect2(bx, by, 9.0 * px, 5.0 * px), fg, false, px)
	ci.draw_rect(Rect2(bx + 9.0 * px, by + px, px, 3.0 * px), fg)
	ci.draw_rect(Rect2(bx + px, by + px, 6.0 * px, 3.0 * px), Color("1e9e54") if day else Color("34d075"))

	# 4 stepped cellular signal bars left of battery
	var sx := bx - 12.0 * px
	for i in 4:
		var bh := float(i + 2) * px
		ci.draw_rect(Rect2(sx + float(i) * (2.5 * px), by + 5.0 * px - bh, 1.5 * px, bh), fg)


## Draws the bottom smartphone gesture home pill bar.
static func draw_phone_home_bar(ci: CanvasItem, screen_rect: Rect2, day := true) -> void:
	var bar_w := clampf(roundf(screen_rect.size.x * 0.34), 96.0, 160.0)
	var bar := Rect2(roundf(screen_rect.position.x + (screen_rect.size.x - bar_w) * 0.5), screen_rect.end.y - 10.0, bar_w, 4.0)
	ci.draw_rect(bar, Color("5a6d82") if day else Color("4a5c70"))


## Draws the slate-blue Karoo OS status bar (pixel battery + signal icon + title + right text).
static func draw_status_bar(ci: CanvasItem, r: Rect2, px: float, title: String, right_text: String, day := true) -> void:
	ci.draw_rect(r, Color("384d61") if day else Color("17222f"))
	ci.draw_colored_polygon(PackedVector2Array([
		r.position,
		r.position + Vector2(roundf(r.size.x * 0.62), 0),
		r.position + Vector2(roundf(r.size.x * 0.54), r.size.y),
		r.position + Vector2(0, r.size.y),
	]), Color(1, 1, 1, 0.06))
	ci.draw_rect(Rect2(r.position.x, r.end.y - 2.0, r.size.x, 2.0), Color("1b2733"))

	# Pixel battery icon
	var bx := r.position.x + 8.0
	var by := r.position.y + roundf((r.size.y - 5.0 * px) * 0.5)
	ci.draw_rect(Rect2(bx, by, 9.0 * px, 5.0 * px), Color("243444"))
	ci.draw_rect(Rect2(bx, by, 9.0 * px, 5.0 * px), Color("dce6f0"), false, px)
	ci.draw_rect(Rect2(bx + 9.0 * px, by + px, px, 3.0 * px), Color("dce6f0"))
	ci.draw_rect(Rect2(bx + px, by + px, 5.0 * px, 3.0 * px), Color("eef6ff"))

	# Pixel signal icon
	PixelFont.draw_icon_centered(ci, "signal", Rect2(bx + 12.0 * px, r.position.y, 9.0 * px, r.size.y), px, Color("dce6f0"))

	# Center title
	if title != "":
		var mid_w := r.size.x - 150.0
		if mid_w > 40.0:
			PixelFont.draw(ci, Vector2(r.position.x + 75.0, r.position.y + roundf((r.size.y - 7.0 * px) * 0.5)),
				PixelFont.fit(title.to_upper(), px, mid_w), px, Color("f0f6fc"), HORIZONTAL_ALIGNMENT_CENTER, mid_w)

	# Right clock / badge
	if right_text != "":
		PixelFont.draw(ci, Vector2(r.position.x, r.position.y + roundf((r.size.y - 7.0 * px) * 0.5)),
			right_text, px, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 8.0)


## Draws a high-contrast pixel LCD stat cell (matching the main bike computer's daylight/dark cells!).
static func draw_stat_cell(ci: CanvasItem, r: Rect2, label: String, value: String, unit: String, day := true, accent_stripe := Color(0, 0, 0, 0)) -> void:
	var rr := Rect2(r.position.round(), r.size.round())
	var bg := Color("f0f5f9") if day else Color("141d28")
	if accent_stripe.a > 0.01:
		bg = bg.lerp(accent_stripe, 0.08 if day else 0.20)
	var border := Color("8ca0b4") if day else Color("2b3c50")
	ci.draw_rect(rr, bg)
	ci.draw_rect(rr, border, false, 2.0)
	if accent_stripe.a > 0.01:
		ci.draw_rect(Rect2(rr.position.x + 2, rr.position.y + 2, rr.size.x - 4, 4.0), accent_stripe)

	var lbl_col := Color("121a24") if day else Color("9db2c8")
	var unit_col := Color("2d3c4d") if day else Color("8da5bd")
	var val_col := Color("090d12") if day else Color("f6faff")

	var lbl_px := 1.0 if (rr.size.x < 92.0 or rr.size.y < 54.0) else 2.0
	var top_y := rr.position.y + (7.0 if accent_stripe.a > 0.01 else 5.0)
	PixelFont.draw(ci, Vector2(rr.position.x + 6, top_y), label, lbl_px, lbl_col)
	if unit != "":
		var u_px := 1.0 if (lbl_px >= 2.0 and PixelFont.measure(unit, 2.0) > rr.size.x * 0.42) else lbl_px
		PixelFont.draw(ci, Vector2(rr.position.x + 6, top_y), unit, u_px, unit_col, HORIZONTAL_ALIGNMENT_RIGHT, rr.size.x - 12.0)

	var avail_h := rr.size.y - (7.0 * lbl_px + 14.0)
	var val_px := float(clampi(int(floor(avail_h / 8.0)), 2, 4))
	var avail_w := rr.size.x - 12.0
	while val_px > 2.0 and PixelFont.measure(value, val_px, true) > avail_w:
		val_px -= 1.0
	if PixelFont.measure(value, val_px, true) > avail_w:
		# Fallback to compact 5x7 font if string is very long
		PixelFont.draw(ci, Vector2(rr.position.x + 6, rr.end.y - 16.0), PixelFont.fit(value, 2.0, avail_w), 2.0, val_col, HORIZONTAL_ALIGNMENT_RIGHT, avail_w)
	else:
		var val_h := 8.0 * val_px
		PixelFont.draw(ci, Vector2(rr.position.x + 6, rr.end.y - val_h - 4.0), value, val_px, val_col, HORIZONTAL_ALIGNMENT_RIGHT, avail_w, true)


## Applies crisp 0px-corner pixel-art styling to any Godot Button (matching Day or Dark LCD).
static func style_px_button(b: Button, active: bool, day := false, danger := false) -> void:
	b.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	b.add_theme_font_override("font", PixelFont.ui_font())
	var fsz := 18 if (Settings != null and Settings.ui_font == "jersey15") else (14 if (Settings != null and Settings.ui_font == "classic") else 16)
	b.add_theme_font_size_override("font_size", fsz)
	var bg_n: Color
	var bg_h: Color
	var bg_p: Color
	var bd_n: Color
	var fg: Color
	if active:
		bg_n = Color("f0a52a")
		bg_h = Color("ffc14f")
		bg_p = Color("d98c18")
		bd_n = Color("0f141a") if day else Color("ffe394")
		fg = Color("0f141a")
	elif danger:
		bg_n = Color("c9382a")
		bg_h = Color("e04738")
		bg_p = Color("9e281d")
		bd_n = Color("0f141a") if day else Color("ff9b8f")
		fg = Color.WHITE
	elif day:
		bg_n = Color("dce6f0")
		bg_h = Color("c6d7e8")
		bg_p = Color("b0c4d9")
		bd_n = Color("51657a")
		fg = Color("0f161f")
	else:
		bg_n = Color("1b2532")
		bg_h = Color("283647")
		bg_p = Color("131a24")
		bd_n = Color("415368")
		fg = Color("e6f0fa")

	for pair in [
		["normal", bg_n, bd_n],
		["hover", bg_h, Color("f0a52a")],
		["pressed", bg_p, Color("f0a52a")],
		["focus", bg_h, Color("f0a52a")],
		["disabled", Color("c9d3de") if day else Color("151c24"), Color("99a8b8") if day else Color("283340")],
	]:
		var st := StyleBoxFlat.new()
		st.bg_color = pair[1]
		st.border_color = pair[2]
		st.set_border_width_all(2)
		st.set_corner_radius_all(0)
		st.content_margin_left = 8
		st.content_margin_right = 8
		st.content_margin_top = 4
		st.content_margin_bottom = 4
		b.add_theme_stylebox_override(str(pair[0]), st)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", fg)
	b.add_theme_color_override("font_pressed_color", fg)
	b.add_theme_color_override("font_focus_color", fg)
	b.add_theme_color_override("font_disabled_color", Color("6f7f90") if day else Color("526273"))
