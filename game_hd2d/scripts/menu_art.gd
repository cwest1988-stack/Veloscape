extends RefCounted
## Procedural pixel-art illustrations for the HD-2D title bento cards.
## Drawn onto small integer grids (FORMAT_RGBA8) so TextureRects with
## TEXTURE_FILTER_NEAREST render razor-sharp pixel art.

static var _cache := {}


static func card_art(kind: String) -> ImageTexture:
	if _cache.has(kind):
		return _cache[kind]
	var img: Image
	match kind:
		"ride":
			img = _ride_scene()
		"climbs":
			img = _climbs_scene()
		"garage":
			img = _garage_scene()
		"quests":
			img = _quests_scene()
		"shop":
			img = _shop_scene()
		"settings":
			img = _settings_scene()
		"quit":
			img = _quit_scene()
		"power":
			img = _power_icon()
		_:
			img = Image.create(16, 16, false, Image.FORMAT_RGBA8)
	var tex := ImageTexture.create_from_image(img)
	_cache[kind] = tex
	return tex


static func _px(img: Image, x: int, y: int, col: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, col)


static func _rect(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	for yy in range(y, y + h):
		for xx in range(x, x + w):
			_px(img, xx, yy, col)


static func _circle(img: Image, cx: int, cy: int, r: int, col: Color, hollow := false) -> void:
	for yy in range(cy - r, cy + r + 1):
		for xx in range(cx - r, cx + r + 1):
			var d := sqrt(float((xx - cx) * (xx - cx) + (yy - cy) * (yy - cy)))
			if hollow:
				if d <= float(r) + 0.35 and d >= float(r) - 1.15:
					_px(img, xx, yy, col)
			elif d <= float(r) + 0.3:
				_px(img, xx, yy, col)


static func _line(img: Image, x0: int, y0: int, x1: int, y1: int, col: Color) -> void:
	var steps := maxi(absi(x1 - x0), absi(y1 - y0))
	if steps == 0:
		_px(img, x0, y0, col)
		return
	for i in steps + 1:
		var t := float(i) / float(steps)
		_px(img, int(round(lerpf(x0, x1, t))), int(round(lerpf(y0, y1, t))), col)


## Tall amber card: sunset ridge, drystone border, winding tarmac road, pixel cyclist.
static func _ride_scene() -> Image:
	var w := 88
	var h := 68
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var sun := Color("ffe394")
	var hill_far := Color("8d4910")
	var hill_mid := Color("596b2f")
	var grass := Color("6e8b38")
	var grass_hi := Color("87a645")
	var wall := Color("9aa0a6")
	var wall_dk := Color("585e66")
	var road := Color("3b424d")
	var road_dk := Color("272c34")
	var dash := Color("f5e9c9")
	# Warm sun glow peeking behind far ridge
	_circle(img, 62, 24, 9, Color("f6b244"))
	_circle(img, 62, 24, 6, sun)
	# Distant moor ridge
	for x in w:
		var ry := 25 + int(round(sin(x * 0.085) * 4.0 + cos(x * 0.19) * 2.0))
		_rect(img, x, ry, 1, h - ry, hill_far)
	# Mid green hillside
	for x in w:
		var my := 33 + int(round(sin(x * 0.07 + 1.2) * 3.5))
		_rect(img, x, my, 1, h - my, hill_mid)
	# Foreground pasture
	for x in w:
		var gy := 40 + int(round(cos(x * 0.06) * 2.0))
		_rect(img, x, gy, 1, h - gy, grass)
		if (x % 7) == 0:
			_px(img, x, gy + 2, grass_hi)
		if (x % 11) == 3:
			_px(img, x, gy + 6, grass_hi)
	# Perspective winding road from (56, 36) down to bottom center
	for y in range(36, h):
		var t := float(y - 36) / float(h - 36)
		var cx := 56.0 - sin(t * 2.1) * 14.0 - t * 10.0
		var hw := 1.5 + t * 21.0
		var x0 := int(round(cx - hw))
		var x1 := int(round(cx + hw))
		_rect(img, x0, y, x1 - x0 + 1, 1, road)
		_px(img, x0, y, road_dk)
		_px(img, x1, y, road_dk)
		if y > 41 and (y % 6) < 3:
			_px(img, int(round(cx)), y, dash)
			if t > 0.45:
				_px(img, int(round(cx)) + 1, y, dash)
	# Drystone wall along left verge
	for i in range(0, 35):
		var wx := i
		var wy := 42 + int(float(i) * 0.44)
		_rect(img, wx, wy, 2, 5, wall_dk if (i % 3) == 0 else wall)
		_px(img, wx, wy - 1, wall if (i % 2) == 0 else wall_dk)
		_px(img, wx, wy + 5, grass.darkened(0.25))
	# Pixel cyclist on the road (facing away/up the climb)
	var bx := 39
	var by := 55
	var ink := Color("161922")
	var jersey := Color("e6482e")
	var shorts := Color("1d222b")
	var skin := Color("f0b98d")
	var helm := Color("f7f4eb")
	# Drop shadow
	_rect(img, bx - 4, by + 6, 9, 2, Color(0.08, 0.09, 0.12, 0.55))
	# Rear wheel & frame
	_rect(img, bx - 1, by + 1, 2, 6, ink)
	_px(img, bx, by + 2, Color("d0d7e2"))
	# Legs
	_rect(img, bx - 2, by, 2, 3, shorts)
	_rect(img, bx + 1, by, 2, 3, shorts)
	_px(img, bx - 2, by + 3, skin)
	_px(img, bx + 2, by + 3, skin)
	# Jersey torso
	_rect(img, bx - 2, by - 4, 5, 4, jersey)
	_px(img, bx - 3, by - 3, skin)
	_px(img, bx + 3, by - 3, skin)
	# Helmet
	_rect(img, bx - 1, by - 7, 3, 3, helm)
	_px(img, bx, by - 8, helm)
	return img


## Tall cream card: jagged peak, switchback climb, summit arch & badge.
static func _climbs_scene() -> Image:
	var w := 88
	var h := 68
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var sky_peak := Color("cfdbe6")
	var mtn_lt := Color("62768c")
	var mtn_dk := Color("3b4959")
	var snow := Color("f8fafc")
	var pine := Color("35573c")
	var road := Color("4b525e")
	var gold := Color("f2b632")
	var gold_dk := Color("b87314")
	var ink := Color("1c222b")
	# Background peak
	for y in range(12, h):
		var span := int((y - 12) * 0.95)
		_rect(img, 50 - span, y, span * 2 + 1, 1, sky_peak if y < 22 else mtn_lt)
	# Main crag peak with crisp shadow split
	for y in range(14, h):
		var lspan := int((y - 14) * 0.85)
		var rspan := int((y - 14) * 0.95)
		_rect(img, 42 - lspan, y, lspan, 1, mtn_lt)
		_rect(img, 42, y, rspan + 1, 1, mtn_dk)
		if y < 25:
			var sspan := int((y - 14) * 0.65)
			_rect(img, 42 - sspan, y, sspan + 1, 1, snow)
			_rect(img, 43, y, maxi(0, sspan - 2), 1, Color("dce6ef"))
	# Winding switchback road up the mountain
	_line(img, 14, 65, 64, 52, road)
	_line(img, 14, 66, 64, 53, road)
	_line(img, 64, 52, 26, 40, road)
	_line(img, 64, 53, 26, 41, road)
	_line(img, 26, 40, 48, 28, road)
	# Pine trees at lower slope
	for px0 in [14, 21, 68, 74]:
		var py0 := 56 if px0 < 30 else 58
		_rect(img, px0, py0 - 6, 1, 7, pine)
		_rect(img, px0 - 1, py0 - 4, 3, 3, pine)
		_rect(img, px0 - 2, py0 - 2, 5, 3, Color("26422d"))
	# Summit arch at top of switchback
	_rect(img, 43, 22, 1, 6, ink)
	_rect(img, 51, 22, 1, 6, ink)
	_rect(img, 43, 22, 9, 2, Color("d94826"))
	# Floating gold climb badge (top-right)
	_rect(img, 65, 8, 14, 10, gold_dk)
	_rect(img, 66, 9, 12, 8, gold)
	_rect(img, 67, 18, 10, 3, gold_dk)
	_rect(img, 68, 18, 8, 2, gold)
	_rect(img, 69, 21, 6, 2, gold_dk)
	_rect(img, 70, 21, 4, 1, gold)
	# Tiny white peak inside badge
	_line(img, 68, 16, 72, 11, snow)
	_line(img, 72, 11, 76, 16, snow)
	_rect(img, 70, 14, 5, 3, Color("8d5410"))
	return img


## Wide cream card: road bike + kit jersey & helmet in workshop.
static func _garage_scene() -> Image:
	var w := 96
	var h := 54
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var ink := Color("1a202c")
	var tyre := Color("232833")
	var rim := Color("8b97a8")
	var frame := Color("e2761b")
	var frame_hi := Color("ffa24b")
	var floor_sh := Color(0.15, 0.18, 0.24, 0.25)
	var jersey := Color("2d6dc4")
	var jersey_lt := Color("599ae8")
	var helm := Color("f8fafc")
	# Floor shadow under bike
	_rect(img, 14, 46, 68, 3, floor_sh)
	# Hanging helmet & jersey on left workshop rack
	_rect(img, 8, 10, 18, 2, Color("8a7967"))
	_rect(img, 11, 14, 12, 14, jersey)
	_rect(img, 8, 14, 3, 6, jersey_lt)
	_rect(img, 23, 14, 3, 6, jersey_lt)
	_rect(img, 14, 14, 6, 2, Color("f4f6fa"))
	_rect(img, 13, 4, 8, 5, helm)
	_rect(img, 12, 6, 10, 3, helm)
	_rect(img, 13, 8, 8, 1, ink)
	# Road bike on the right
	var rwx := 42
	var fwx := 74
	var wy := 36
	_circle(img, rwx, wy, 10, tyre, true)
	_circle(img, rwx, wy, 9, rim, true)
	_circle(img, fwx, wy, 10, tyre, true)
	_circle(img, fwx, wy, 9, rim, true)
	# Spokes
	_line(img, rwx - 7, wy, rwx + 7, wy, Color("cbd5e1"))
	_line(img, rwx, wy - 7, rwx, wy + 7, Color("cbd5e1"))
	_line(img, fwx - 7, wy, fwx + 7, wy, Color("cbd5e1"))
	_line(img, fwx, wy - 7, fwx, wy + 7, Color("cbd5e1"))
	# Frame triangles
	_line(img, rwx, wy, 56, wy, frame)
	_line(img, rwx, wy, 51, 22, frame)
	_line(img, 56, wy, 51, 22, frame)
	_line(img, 51, 22, 69, 21, frame_hi)
	_line(img, 56, wy, 69, 21, frame)
	_line(img, 69, 19, fwx, wy, frame_hi)
	# Seatpost & saddle
	_line(img, 51, 22, 49, 16, ink)
	_rect(img, 45, 15, 7, 2, ink)
	# Stem & drop handlebars
	_line(img, 69, 19, 73, 17, ink)
	_rect(img, 73, 17, 4, 2, ink)
	_line(img, 76, 18, 76, 23, ink)
	_line(img, 76, 23, 72, 23, ink)
	# Crankset
	_circle(img, 56, wy, 2, ink)
	return img


## Wide cream card: wooden quest notice board + route map + gold trophy.
static func _quests_scene() -> Image:
	var w := 96
	var h := 54
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var wood := Color("7b522c")
	var wood_dk := Color("523419")
	var cork := Color("c49762")
	var paper := Color("fbf6e9")
	var ink := Color("2b2d38")
	var pin := Color("d94826")
	var gold := Color("f2b632")
	var gold_dk := Color("b87314")
	var ok := Color("3b9c54")
	# Board frame
	_rect(img, 14, 6, 48, 38, wood_dk)
	_rect(img, 16, 8, 44, 34, wood)
	_rect(img, 19, 11, 38, 28, cork)
	# Quest note 1
	_rect(img, 22, 13, 15, 19, paper)
	_rect(img, 28, 12, 3, 2, pin)
	_rect(img, 24, 17, 9, 2, ink)
	_rect(img, 24, 21, 11, 1, Color("7e8694"))
	_rect(img, 24, 24, 8, 1, Color("7e8694"))
	_rect(img, 24, 27, 4, 3, ok)
	# Quest note 2
	_rect(img, 40, 15, 14, 17, paper)
	_rect(img, 46, 14, 3, 2, Color("2d6dc4"))
	_line(img, 42, 27, 46, 21, pin)
	_line(img, 46, 21, 51, 24, pin)
	# Gold trophy cup on the right
	_rect(img, 70, 42, 16, 4, wood_dk)
	_rect(img, 72, 40, 12, 2, gold_dk)
	_rect(img, 76, 33, 4, 7, gold_dk)
	_rect(img, 70, 18, 16, 12, gold)
	_rect(img, 72, 20, 4, 8, Color("ffe894"))
	_rect(img, 72, 30, 12, 3, gold_dk)
	# Trophy handles
	_rect(img, 67, 20, 3, 7, gold_dk)
	_rect(img, 86, 20, 3, 7, gold_dk)
	_px(img, 68, 21, Color(0, 0, 0, 0))
	_px(img, 87, 21, Color(0, 0, 0, 0))
	return img


## Dark olive card: village shop awning, jersey, gold ride coins.
static func _shop_scene() -> Image:
	var w := 64
	var h := 40
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var red := Color("d94826")
	var cream := Color("f5efe2")
	var wood := Color("59412b")
	var gold := Color("f2b632")
	var gold_hi := Color("ffe58f")
	var gold_dk := Color("a86610")
	# Shop window & frame
	_rect(img, 8, 14, 32, 22, wood)
	_rect(img, 11, 17, 26, 17, Color("202836"))
	# Displayed jersey inside window
	_rect(img, 19, 20, 10, 11, Color("4ea8de"))
	_rect(img, 16, 20, 3, 5, Color("7ec4ec"))
	_rect(img, 29, 20, 3, 5, Color("7ec4ec"))
	# Striped awning
	for i in 9:
		var col := red if (i % 2) == 0 else cream
		_rect(img, 6 + i * 4, 8, 4, 7, col)
		_rect(img, 6 + i * 4, 15, 4, 2, col.darkened(0.25))
	# Stacked gold coins on the right
	for cy in [30, 26, 22]:
		_circle(img, 50, cy, 5, gold_dk)
		_circle(img, 50, cy - 1, 4, gold)
		_px(img, 49, cy - 2, gold_hi)
	return img


## Sky slate card: interlocking gears and sliders.
static func _settings_scene() -> Image:
	var w := 64
	var h := 40
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var steel := Color("495a6e")
	var steel_lt := Color("768ca6")
	var brass := Color("d98620")
	var brass_lt := Color("f5b949")
	# Big gear
	_circle(img, 22, 22, 10, steel)
	for a in 8:
		var ang := a * PI / 4.0
		_rect(img, int(round(22 + cos(ang) * 11.0)) - 1, int(round(22 + sin(ang) * 11.0)) - 1, 3, 3, steel_lt)
	_circle(img, 22, 22, 4, Color(0, 0, 0, 0))
	# Smaller brass gear
	_circle(img, 42, 15, 7, brass)
	for a in 6:
		var ang := a * PI / 3.0 + 0.25
		_rect(img, int(round(42 + cos(ang) * 8.0)) - 1, int(round(15 + sin(ang) * 8.0)) - 1, 2, 2, brass_lt)
	_circle(img, 42, 15, 2, Color(0, 0, 0, 0))
	# Slider bars on bottom right
	_rect(img, 36, 28, 22, 2, steel)
	_rect(img, 44, 26, 4, 6, brass_lt)
	_rect(img, 36, 35, 22, 2, steel)
	_rect(img, 50, 33, 4, 6, brass_lt)
	return img


## Dark slate card: warm cottage doorway & lantern / exit arrow.
static func _quit_scene() -> Image:
	var w := 64
	var h := 40
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var frame := Color("4e5d73")
	var door := Color("2b3545")
	var glow := Color("f5b642")
	var cream := Color("eef2f6")
	# Doorway
	_rect(img, 20, 6, 24, 30, frame)
	_rect(img, 23, 9, 18, 27, door)
	_rect(img, 26, 13, 12, 10, glow)
	_rect(img, 37, 24, 2, 2, cream)
	# Crisp exit arrow
	_rect(img, 32, 26, 16, 3, cream)
	_line(img, 44, 22, 49, 27, cream)
	_line(img, 44, 32, 49, 27, cream)
	return img


## Crisp pixel power icon (18x18) for the top-right quit button.
static func _power_icon() -> Image:
	var s := 18
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var col := Color(1, 1, 1, 1)
	for y in s:
		for x in s:
			var dx := float(x) - 8.5
			var dy := float(y) - 9.5
			var d := sqrt(dx * dx + dy * dy)
			if d >= 5.2 and d <= 7.2:
				if y > 5 or absf(dx) > 2.6:
					_px(img, x, y, col)
	_rect(img, 8, 2, 2, 7, col)
	return img
