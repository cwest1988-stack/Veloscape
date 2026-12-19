extends RefCounted
## Pure integer-pixel bitmap font & pixel-art icon renderer for Veloscape's cycle computer.
## Draws razor-sharp chunky pixel numerals (6x8 heavy-stroke), crisp pixel labels/units (5x7),
## hardware pixel icons (cog, battery, signal, camera, pause, bolt, arrows), and builds a
## cached native Godot FontFile from the 5x7 bitmap atlas for pixel-styled UI modals.

# Heavy 2px-stroke 6x8 chunky display glyphs (matches Karoo pixel LCD numerals!)
const BIG_H := 8
const BIG_GLYPHS := {
	"0": [
		".####.",
		"##..##",
		"##..##",
		"##..##",
		"##..##",
		"##..##",
		"##..##",
		".####.",
	],
	"1": [
		"..##..",
		".###..",
		"..##..",
		"..##..",
		"..##..",
		"..##..",
		"..##..",
		".####.",
	],
	"2": [
		".####.",
		"##..##",
		"....##",
		"..###.",
		".##...",
		"##....",
		"##....",
		"######",
	],
	"3": [
		".####.",
		"##..##",
		"....##",
		"..###.",
		"....##",
		"....##",
		"##..##",
		".####.",
	],
	"4": [
		"...##.",
		"..###.",
		".####.",
		"##.##.",
		"######",
		"...##.",
		"...##.",
		"...##.",
	],
	"5": [
		"######",
		"##....",
		"##....",
		"#####.",
		"....##",
		"....##",
		"##..##",
		".####.",
	],
	"6": [
		".####.",
		"##..##",
		"##....",
		"#####.",
		"##..##",
		"##..##",
		"##..##",
		".####.",
	],
	"7": [
		"######",
		"##..##",
		"....##",
		"...##.",
		"..##..",
		"..##..",
		"..##..",
		"..##..",
	],
	"8": [
		".####.",
		"##..##",
		"##..##",
		".####.",
		"##..##",
		"##..##",
		"##..##",
		".####.",
	],
	"9": [
		".####.",
		"##..##",
		"##..##",
		".#####",
		"....##",
		"....##",
		"##..##",
		".####.",
	],
	".": [
		"..",
		"..",
		"..",
		"..",
		"..",
		"..",
		"##",
		"##",
	],
	":": [
		"..",
		"##",
		"##",
		"..",
		"..",
		"##",
		"##",
		"..",
	],
	"%": [
		"##..##",
		"##.##.",
		"...##.",
		"..##..",
		".##...",
		".##.##",
		"##..##",
		"......",
	],
	"-": [
		".....",
		".....",
		".....",
		"#####",
		"#####",
		".....",
		".....",
		".....",
	],
	"+": [
		".....",
		"..#..",
		"..#..",
		"#####",
		"..#..",
		"..#..",
		".....",
		".....",
	],
	"/": [
		"....##",
		"...##.",
		"...##.",
		"..##..",
		".##...",
		".##...",
		"##....",
		"......",
	],
	" ": [
		"...",
		"...",
		"...",
		"...",
		"...",
		"...",
		"...",
		"...",
	],
}

# Crisp 5x7 pixel font (full uppercase, lowercase units, digits & punctuation)
const SMALL_H := 7
const SMALL_GLYPHS := {
	" ": ["...", "...", "...", "...", "...", "...", "..."],
	"0": [".###.", "#..##", "#.###", "###.#", "##..#", "#...#", ".###."],
	"1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
	"2": [".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"],
	"3": [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
	"4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
	"5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
	"6": [".###.", "#....", "####.", "#...#", "#...#", "#...#", ".###."],
	"7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
	"8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
	"9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
	"A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
	"B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
	"C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
	"D": ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
	"E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
	"F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
	"G": [".###.", "#...#", "#....", "#..##", "#...#", "#...#", ".###."],
	"H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
	"I": [".###.", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."],
	"J": ["..###", "...#.", "...#.", "...#.", "#..#.", "#..#.", ".##.."],
	"K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
	"L": ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
	"M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
	"N": ["#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#"],
	"O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
	"P": ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
	"Q": [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"],
	"R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
	"S": [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
	"T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
	"U": ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
	"V": ["#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."],
	"W": ["#...#", "#...#", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"],
	"X": ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
	"Y": ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
	"Z": ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
	"a": [".....", ".....", ".###.", "....#", ".####", "#...#", ".####"],
	"b": ["#....", "#....", "####.", "#...#", "#...#", "#...#", "####."],
	"c": [".....", ".....", ".###.", "#....", "#....", "#....", ".###."],
	"d": ["....#", "....#", ".####", "#...#", "#...#", "#...#", ".####"],
	"e": [".....", ".....", ".###.", "#...#", "#####", "#....", ".###."],
	"f": ["..##.", ".#...", "####.", ".#...", ".#...", ".#...", ".#..."],
	"g": [".....", ".####", "#...#", "#...#", ".####", "....#", ".###."],
	"h": ["#....", "#....", "####.", "#...#", "#...#", "#...#", "#...#"],
	"i": ["..#..", ".....", ".##..", "..#..", "..#..", "..#..", ".###."],
	"j": ["...#.", ".....", "..##.", "...#.", "...#.", "#..#.", ".##.."],
	"k": ["#....", "#....", "#..#.", "#.#..", "##...", "#.#..", "#..#."],
	"l": [".##..", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."],
	"m": [".....", ".....", "##.#.", "#.#.#", "#.#.#", "#.#.#", "#...#"],
	"n": [".....", ".....", "####.", "#...#", "#...#", "#...#", "#...#"],
	"o": [".....", ".....", ".###.", "#...#", "#...#", "#...#", ".###."],
	"p": [".....", "####.", "#...#", "#...#", "####.", "#....", "#...."],
	"q": [".....", ".####", "#...#", "#...#", ".####", "....#", "....#"],
	"r": [".....", ".....", "#.##.", "##..#", "#....", "#....", "#...."],
	"s": [".....", ".....", ".####", "#....", ".###.", "....#", "####."],
	"t": [".#...", ".#...", "####.", ".#...", ".#...", ".#..#", "..##."],
	"u": [".....", ".....", "#...#", "#...#", "#...#", "#...#", ".####"],
	"v": [".....", ".....", "#...#", "#...#", "#...#", ".#.#.", "..#.."],
	"w": [".....", ".....", "#...#", "#...#", "#.#.#", "#.#.#", ".#.#."],
	"x": [".....", ".....", "#...#", ".#.#.", "..#..", ".#.#.", "#...#"],
	"y": [".....", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
	"z": [".....", ".....", "#####", "...#.", "..#..", ".#...", "#####"],
	".": ["..", "..", "..", "..", "..", "##", "##"],
	",": ["..", "..", "..", "..", "..", ".#", "#."],
	":": ["..", "##", "##", "..", "##", "##", ".."],
	";": ["..", ".#", "..", "..", ".#", ".#", "#."],
	"!": ["#", "#", "#", "#", "#", ".", "#"],
	"?": [".###.", "#...#", "...#.", "..#..", "..#..", ".....", "..#.."],
	"/": ["....#", "...#.", "...#.", "..#..", ".#...", ".#...", "#...."],
	"-": [".....", ".....", ".....", "#####", ".....", ".....", "....."],
	"_": [".....", ".....", ".....", ".....", ".....", ".....", "#####"],
	"+": [".....", "..#..", "..#..", "#####", "..#..", "..#..", "....."],
	"%": ["##..#", "##.#.", "..#..", "..#..", ".#.##", "#..##", "....."],
	"&": [".##..", "#..#.", ".##..", ".###.", "#..#.", "#..##", ".##.#"],
	"(": ["..#", ".#.", "#..", "#..", "#..", ".#.", "..#"],
	")": ["#..", ".#.", "..#", "..#", "..#", ".#.", "#.."],
	"|": [".#.", ".#.", ".#.", ".#.", ".#.", ".#.", ".#."],
	"·": ["...", "...", "...", ".#.", "...", "...", "..."],
	"•": ["...", "...", ".#.", "###", ".#.", "...", "..."],
	"×": [".....", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "....."],
	"▲": ["..#..", "..#..", ".###.", ".###.", "#####", "#####", "....."],
	"▼": [".....", "#####", "#####", ".###.", ".###.", "..#..", "..#.."],
	"◀": ["...#.", "..##.", ".###.", "####.", ".###.", "..##.", "...#."],
	"▶": [".#...", ".##..", ".###.", ".####", ".###.", ".##..", ".#..."],
}

# Crisp pixel-art hardware icons (each string row is 1 art pixel high)
const ICONS := {
	"cog": [
		"...###...",
		".#.###.#.",
		".#######.",
		"###...###",
		"###.#.###",
		"###...###",
		".#######.",
		".#.###.#.",
		"...###...",
	],
	"bolt": [
		"...###.",
		"..###..",
		".###...",
		"######.",
		"...###.",
		"..###..",
		".###...",
		".##....",
	],
	"cam": [
		"..#####..",
		"#########",
		"##..#..##",
		"##.###.##",
		"##..#..##",
		"#########",
		"#########",
	],
	"pause": [
		"##.##",
		"##.##",
		"##.##",
		"##.##",
		"##.##",
		"##.##",
		"##.##",
	],
	"play": [
		"##...",
		"###..",
		"####.",
		"#####",
		"####.",
		"###..",
		"##...",
	],
	"left": [
		"...#",
		"..##",
		".###",
		"####",
		".###",
		"..##",
		"...#",
	],
	"right": [
		"#...",
		"##..",
		"###.",
		"####",
		"###.",
		"##..",
		"#...",
	],
	"up": [
		"...#...",
		"..###..",
		".#####.",
		"#######",
	],
	"down": [
		"#######",
		".#####.",
		"..###..",
		"...#...",
	],
	"close": [
		"#...#",
		"##.##",
		".###.",
		"##.##",
		"#...#",
	],
	"turn_left": [
		"..#....",
		".##....",
		"######.",
		".##..##",
		"..#..##",
		".....##",
		".....##",
	],
	"signal": [
		"....###",
		"...#...",
		"..#..##",
		"..#.#..",
		"##..#.#",
		"##....#",
	],
	"twist_l": [
		"..####.",
		".##..##",
		"###...#",
		"##....#",
		"......#",
		".#...##",
		"..####.",
	],
	"twist_r": [
		".####..",
		"##..##.",
		"#...###",
		"#....##",
		"#......",
		"##...#.",
		".####..",
	],
	"lock": [
		"..###..",
		".#...#.",
		".#...#.",
		"#######",
		"###.###",
		"###.###",
		"#######",
	],
	"unlock": [
		"..###..",
		".#...#.",
		".#.....",
		"#######",
		"###.###",
		"###.###",
		"#######",
	],
}

static var _ui_var_cache: FontVariation = null
static var _bitmap_font_cache: FontFile = null
static var _ttf_cache := {}


static func _style() -> String:
	return str(Settings.ui_font) if Settings != null else "oxanium"


static func _load_ttf(file: String, pixel := true, crisp_aa := false) -> FontFile:
	var key := "%s|%s|%s" % [file, str(pixel), str(crisp_aa)]
	if _ttf_cache.has(key):
		return _ttf_cache[key]
	var path := "res://fonts/" + file
	var ff: FontFile = null
	if ResourceLoader.exists(path):
		var loaded = load(path)
		if loaded is FontFile:
			ff = (loaded as FontFile).duplicate() as FontFile
	if ff == null and FileAccess.file_exists(path):
		ff = FontFile.new()
		if ff.load_dynamic_font(path) != OK:
			ff = null
	if ff != null and pixel:
		ff.antialiasing = TextServer.FONT_ANTIALIASING_NONE if crisp_aa else TextServer.FONT_ANTIALIASING_GRAY
		ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
		ff.hinting = TextServer.HINTING_NONE
		ff.generate_mipmaps = false
	if ff != null:
		_ttf_cache[key] = ff
	return ff


static func _draw_font(big: bool) -> Font:
	match _style():
		"jersey15":
			return _load_ttf("Jersey15-Regular.ttf", true, true)
		"oxanium":
			return _load_ttf("Oxanium-Bold.ttf" if big else "Oxanium-SemiBold.ttf", false, false)
		"clean":
			return HudKit.num() if big else HudKit.bold()
		_:
			return null


static func _font_size_for(px: float, big: bool) -> int:
	match _style():
		"jersey15":
			return maxi(15, int(round(px * (12.5 if big else 11.5))))
		"oxanium":
			return maxi(11, int(round(px * (10.5 if big else 8.8))))
		"clean":
			return maxi(11, int(round(px * (11.5 if big else 8.0))))
		_:
			return maxi(14, int(round(px * 10.0)))


static func _glyph(ch: String, big: bool) -> Array:
	if big:
		if BIG_GLYPHS.has(ch):
			return BIG_GLYPHS[ch]
		var up := ch.to_upper()
		if BIG_GLYPHS.has(up):
			return BIG_GLYPHS[up]
		if SMALL_GLYPHS.has(up):
			return SMALL_GLYPHS[up]
		return SMALL_GLYPHS[" "]
	if SMALL_GLYPHS.has(ch):
		return SMALL_GLYPHS[ch]
	var up2 := ch.to_upper()
	if SMALL_GLYPHS.has(up2):
		return SMALL_GLYPHS[up2]
	return SMALL_GLYPHS[" "]


static func glyph_height(big: bool) -> int:
	return BIG_H if big else SMALL_H


## Exact pixel width of a string in the active typeface at scale `px`.
static func measure(text: String, px: float, big := false) -> float:
	if text.is_empty():
		return 0.0
	var f := _draw_font(big)
	if f != null:
		return f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, _font_size_for(px, big)).x
	var total := 0
	for i in text.length():
		var g := _glyph(text[i], big)
		var gw := (g[0] as String).length() if not g.is_empty() else 3
		total += gw
		if i < text.length() - 1:
			total += 1
	return float(total) * px


## Truncates `text` with ".." so it fits cleanly inside `max_w` pixels.
static func fit(text: String, px: float, max_w: float, big := false) -> String:
	if measure(text, px, big) <= max_w:
		return text
	var s := text
	while s.length() > 1 and measure(s + "..", px, big) > max_w:
		s = s.left(s.length() - 1)
	return s + ".."


## Draws text on any CanvasItem using the active typeface (or classic 5x7/6x8 bitmap in "classic" mode).
## `pos` is the TOP-LEFT of the bounding box (or the left edge of `max_w` when CENTER/RIGHT aligned).
static func draw(
	ci: CanvasItem,
	pos: Vector2,
	text: String,
	px: float,
	col: Color,
	align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT,
	max_w: float = -1.0,
	big: bool = false,
	shadow: Color = Color(0, 0, 0, 0)
) -> float:
	if text.is_empty():
		return 0.0
	var f := _draw_font(big)
	if f != null:
		var fs := _font_size_for(px, big)
		var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x
		var x := pos.x
		if max_w > 0.0:
			if align == HORIZONTAL_ALIGNMENT_RIGHT:
				x = pos.x + max_w - w
			elif align == HORIZONTAL_ALIGNMENT_CENTER:
				x = pos.x + (max_w - w) * 0.5
		x = roundf(x)
		var target_h := float(glyph_height(big)) * px
		var cap_k := 0.80 if _style() == "jersey15" else 0.76
		var cap_h := f.get_ascent(fs) * cap_k
		var base_y := roundf(pos.y + (target_h + cap_h) * 0.5)
		if shadow.a > 0.01:
			var sh := maxf(1.0, roundf(px))
			ci.draw_string(f, Vector2(x + sh, base_y + sh), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, shadow)
		ci.draw_string(f, Vector2(x, base_y), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, col)
		return w

	# Classic 5x7 / 6x8 pure integer-pixel bitmap renderer
	var s := px
	var bw := measure(text, s, big)
	var bx := pos.x
	if max_w > 0.0:
		if align == HORIZONTAL_ALIGNMENT_RIGHT:
			bx = pos.x + max_w - bw
		elif align == HORIZONTAL_ALIGNMENT_CENTER:
			bx = pos.x + (max_w - bw) * 0.5
	bx = roundf(bx)
	var by := roundf(pos.y)
	var base_h := glyph_height(big)
	for i in text.length():
		var g := _glyph(text[i], big)
		if g.is_empty():
			continue
		var gh := g.size()
		var y_off := float(base_h - gh) * s
		var gw := (g[0] as String).length()
		for row in gh:
			var line: String = g[row]
			var run_start := -1
			for c in gw + 1:
				var on := c < gw and line[c] == "#"
				if on and run_start < 0:
					run_start = c
				elif not on and run_start >= 0:
					var rw := float(c - run_start) * s
					var rx := bx + float(run_start) * s
					var ry := by + y_off + float(row) * s
					if shadow.a > 0.01:
						ci.draw_rect(Rect2(rx + s, ry + s, rw, s), shadow)
					ci.draw_rect(Rect2(rx, ry, rw, s), col)
					run_start = -1
		bx += float(gw + 1) * s
	return bw


## Draws a crisp pixel-art icon centered inside `rect` (or at top-left `pos`).
static func draw_icon_centered(ci: CanvasItem, icon_name: String, rect: Rect2, px: float, col: Color, shadow := Color(0, 0, 0, 0)) -> void:
	if not ICONS.has(icon_name):
		return
	var rows: Array = ICONS[icon_name]
	var ih := rows.size()
	var iw := (rows[0] as String).length()
	var ox := roundf(rect.position.x + (rect.size.x - float(iw) * px) * 0.5)
	var oy := roundf(rect.position.y + (rect.size.y - float(ih) * px) * 0.5)
	for r in ih:
		var line: String = rows[r]
		var run_start := -1
		for c in iw + 1:
			var on := c < iw and line[c] == "#"
			if on and run_start < 0:
				run_start = c
			elif not on and run_start >= 0:
				var rw := float(c - run_start) * px
				var rx := ox + float(run_start) * px
				var ry := oy + float(r) * px
				if shadow.a > 0.01:
					ci.draw_rect(Rect2(rx + px, ry + px, rw, px), shadow)
				ci.draw_rect(Rect2(rx, ry, rw, px), col)
				run_start = -1


static func _classic_bitmap_font() -> FontFile:
	if _bitmap_font_cache != null:
		return _bitmap_font_cache
	var ff := FontFile.new()
	ff.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	ff.multichannel_signed_distance_field = false
	ff.generate_mipmaps = false
	ff.fixed_size = 14
	ff.fixed_size_scale_mode = TextServer.FIXED_SIZE_SCALE_INTEGER_ONLY
	var keys: Array = SMALL_GLYPHS.keys()
	var scale_px := 2
	var cell_w := 6 * scale_px + 2
	var cell_h := SMALL_H * scale_px + 2
	var cols := 16
	var rows := ceili(float(keys.size()) / float(cols))
	var atlas := Image.create(cols * cell_w, rows * cell_h, false, Image.FORMAT_RGBA8)
	atlas.fill(Color(1, 1, 1, 0))
	var sz_key := Vector2i(14, 0)
	ff.set_cache_ascent(0, 14, 12.0)
	ff.set_cache_descent(0, 14, 3.0)
	ff.set_cache_scale(0, 14, 1.0)
	for idx in keys.size():
		var ch: String = keys[idx]
		var g: Array = SMALL_GLYPHS[ch]
		var gw := (g[0] as String).length()
		var gh := g.size()
		var gx := (idx % cols) * cell_w + 1
		var gy := (idx / cols) * cell_h + 1
		for r in gh:
			var line: String = g[r]
			for c in gw:
				if line[c] == "#":
					for dy in scale_px:
						for dx in scale_px:
							atlas.set_pixel(gx + c * scale_px + dx, gy + r * scale_px + dy, Color.WHITE)
		var code := ch.unicode_at(0)
		ff.set_glyph_advance(0, 14, code, Vector2(float((gw + 1) * scale_px), 0.0))
		ff.set_glyph_offset(0, sz_key, code, Vector2(0.0, -12.0))
		ff.set_glyph_size(0, sz_key, code, Vector2(float(gw * scale_px), float(gh * scale_px)))
		ff.set_glyph_uv_rect(0, sz_key, code, Rect2(gx, gy, gw * scale_px, gh * scale_px))
		ff.set_glyph_texture_idx(0, sz_key, code, 0)
	ff.set_texture_image(0, sz_key, 0, atlas)
	_bitmap_font_cache = ff
	return _bitmap_font_cache


static func _configure_ui_var(fv: FontVariation) -> void:
	match _style():
		"jersey15":
			var jf := _load_ttf("Jersey15-Regular.ttf", true, true)
			fv.base_font = jf if jf != null else _classic_bitmap_font()
		"oxanium":
			var of := _load_ttf("Oxanium-Bold.ttf", false, false)
			fv.base_font = of if of != null else _classic_bitmap_font()
		"clean":
			fv.base_font = HudKit.bold()
		_:
			fv.base_font = _classic_bitmap_font()


static func apply_font_choice() -> void:
	if _ui_var_cache != null:
		_configure_ui_var(_ui_var_cache)


## Persistent FontVariation used by Godot Labels & Buttons inside pixel modals; updates live!
static func ui_font() -> Font:
	if _ui_var_cache == null:
		_ui_var_cache = FontVariation.new()
		_configure_ui_var(_ui_var_cache)
	return _ui_var_cache
