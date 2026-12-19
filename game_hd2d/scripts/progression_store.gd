extends VBoxContainer
## Grand Tour Bike & Gear Dealership:
## Level 1: Large visual Brand Showroom tiles per department (Bikes, Jerseys, Bib Shorts, Wheelsets, Helmets & Gear).
## Level 2: Click any brand tile to browse, preview, buy, and equip that brand's models & options.

signal store_changed(store_name: String)
signal wallet_changed
signal open_garage_requested

const GtUI := preload("res://scripts/gt_ui.gd")
const Profile := preload("res://scripts/progression_profile.gd")

const DEPARTMENTS := [
	["bikes", "BIKES", "BIKE DEALERSHIPS", "Choose a bike manufacturer showroom to explore frames, race tiers, and specs."],
	["jerseys", "JERSEYS", "JERSEY COLLECTIONS", "Browse cycling apparel houses for race cuts, merino hoops, and leader jerseys."],
	["bibs", "BIB SHORTS", "BIB SHORT MAKERS", "Pick a bib short specialist for endurance chamois, race compression, or cargo pockets."],
	["wheels", "WHEELSETS", "WHEEL & TYRE BRANDS", "Upgrade rim depth from 25 mm climbers to 80 mm TT aero carbon and gumwall tyres."],
	["gear", "HELMETS & GEAR", "HELMETS, SHOES & STUDIO", "Finish your look with aero helmets, carbon shoes, Prizm eyewear, and custom frame paint."],
	["collection", "MY COLLECTION", "MY OWNED COLLECTION", "Everything currently in your garage — equip any bike, kit, or wheelset instantly."],
	["challenges", "CHALLENGES", "CAREER CHALLENGES", "Complete distance, climbing, and gradient challenges to earn Credits and reward bikes."],
]

const BRANDS := {
	"bikes": [
		{"name": "Cannondale", "mono": "CD", "logo": "logos/cannondale.png", "hero_bike": "bikes/bike_1_2.png", "origin": "USA · PRO CARBON RACE", "tagline": "WorldTour SuperSix EVO race frames tuned for speed and crisp cornering.", "accent": Color("22c55e"), "art": "bike", "color": "green", "depth": 50},
		{"name": "Canyon", "mono": "CY", "logo": "logos/canyon.png", "hero_bike": "bikes/canyon_aeroad.png", "origin": "GERMANY · DIRECT ENGINEERING", "tagline": "Wind-tunnel Aeroad, featherweight Ultimate, and all-day Endurace carbon frames.", "accent": Color("38bdf8"), "art": "bike", "color": "blue", "depth": 65},
		{"name": "Specialized", "mono": "SP", "logo": "logos/specialized.png", "hero_bike": "bikes/spec_tarmac_sl9.png", "origin": "CALIFORNIA · S-WORKS LAB", "tagline": "Tarmac SL9 Speed Sniffer aero, featherweight Aethos 2, and cobblestone Roubaix.", "accent": Color("dc2626"), "art": "bike", "color": "red", "depth": 50},
		{"name": "Wilier Triestina", "mono": "WT", "logo": "logos/wilier.png", "hero_bike": "bikes/bike_2_0.png", "origin": "ITALY · EST. 1906 · ALABARDA", "tagline": "Iconic Italian climbing and aero frames steeped in Grand Tour heritage.", "accent": Color("ef4444"), "art": "bike", "color": "red", "depth": 45},
		{"name": "Kinesis UK", "mono": "KN", "logo": "logos/kinesis.png", "hero_bike": "bikes/bike_0_0.png", "origin": "BRITAIN · PEAK DISTRICT BUILT", "tagline": "Razor-sharp British alloy crit and all-road machines built for UK lanes.", "accent": Color("f59e0b"), "art": "bike", "color": "orange", "depth": 35},
		{"name": "Ribble Cycles", "mono": "RB", "logo": "logos/ribble.png", "hero_bike": "bikes/ribble_ultra.png", "origin": "LANCASHIRE · EST. 1897", "tagline": "British wind-tunnel Ultra SL R aero rockets and Ultra-Road all-road racers.", "accent": Color("ec4899"), "art": "bike", "color": "sky", "depth": 60},
		{"name": "Veloscape Works", "mono": "VW", "logo": "logos/veloscape.png", "hero_bike": "bikes/basic.png", "origin": "HOUSE ATELIER · CUSTOM & REWARDS", "tagline": "Custom steel silhouettes, starter frames, and challenge-unlocked specials.", "accent": Color("a78bfa"), "art": "bike", "color": "sky", "depth": 32},
	],
	"jerseys": [
		{"name": "Club Peloton", "mono": "CP", "origin": "LONDON · CLASSIC BREVET", "tagline": "Timeless merino hoops, chest bands, and British club tailoring.", "accent": Color("ec4899"), "art": "jersey", "color": "navy", "color2": "white", "pattern": "hoops"},
		{"name": "Aero Lab", "mono": "AL", "origin": "MELBOURNE · PRO RACE CUT", "tagline": "Laser-cut aero race jerseys in bold signal colours and diagonal sashes.", "accent": Color("f97316"), "art": "jersey", "color": "orange", "color2": "white", "pattern": "sash"},
		{"name": "Grand Tour Leaders", "mono": "GT", "origin": "FRANCE & ITALY · CLASSIFICATION", "tagline": "Iconic yellow, crimson, and championship stripe leader jerseys.", "accent": Color("eab308"), "art": "jersey", "color": "yellow", "color2": "black", "pattern": "plain"},
		{"name": "Peak Atelier", "mono": "PA", "origin": "DERBYSHIRE · ALL-WEATHER MERINO", "tagline": "Warm moorland wool blends and contrast team panels for UK climbs.", "accent": Color("10b981"), "art": "jersey", "color": "green", "color2": "yellow", "pattern": "hoops"},
	],
	"bibs": [
		{"name": "Endurance Pro", "mono": "EP", "origin": "SWITZERLAND · ALL-DAY CHAMOIS", "tagline": "Classic stealth black, deep navy, and slate endurance bib shorts.", "accent": Color("94a3b8"), "art": "bibs", "color": "navy"},
		{"name": "Corsa Race", "mono": "CR", "origin": "ITALY · AERO COMPRESSION", "tagline": "Pro peloton compression bibs in bold Italian team colourways.", "accent": Color("ef4444"), "art": "bibs", "color": "red"},
		{"name": "All-Road Cargo", "mono": "AC", "origin": "UK · ADVENTURE & GRAVEL CUT", "tagline": "Mesh thigh-pocket cargo bibs designed for Coast-to-Coast epics.", "accent": Color("38bdf8"), "art": "bibs", "color": "sky"},
	],
	"wheels": [
		{"name": "Aero Carbon", "mono": "AC", "origin": "USA · DEEP-SECTION WIND TUNNEL", "tagline": "50 mm, 65 mm, and 80 mm deep carbon hoops for flats and velodrome speed.", "accent": Color("f59e0b"), "art": "wheel", "depth": 65, "tyre": "black"},
		{"name": "Alpine Light", "mono": "AL", "origin": "SWITZERLAND · CLIMBING COMPOSITES", "tagline": "Featherweight 25 mm to 45 mm rims that spin up fast on steep ramps.", "accent": Color("38bdf8"), "art": "wheel", "depth": 35, "tyre": "black"},
		{"name": "Cotton & Tan", "mono": "CT", "origin": "ITALY · GUMWALL & PRO SETS", "tagline": "Supple 320 TPI tan-wall cotton tyres and complete race wheelsets.", "accent": Color("d97706"), "art": "wheel", "depth": 50, "tyre": "tan"},
	],
	"gear": [
		{"name": "Aero Helmets", "mono": "AH", "origin": "VENTILATED & RACE SHELLS", "tagline": "Lightweight aero helmets in pro white, cobalt, carbon black, and yellow.", "accent": Color("3b82f6"), "art": "helmet", "color": "blue"},
		{"name": "Carbon Shoes", "mono": "CS", "origin": "STIFF-SOLE ROAD FOOTWEAR", "tagline": "Unidirectional carbon road shoes with twin Boa micro-adjust dials.", "accent": Color("e2e8f0"), "art": "shoes", "color": "white"},
		{"name": "Pro Eyewear", "mono": "PE", "origin": "PRIZM & PHOTOCHROMIC OPTICS", "tagline": "Panoramic cycling shields in blue mirror, 24K gold, ruby, smoke, and clear.", "accent": Color("06b6d4"), "art": "glasses", "color": "blue"},
		{"name": "Paint Studio", "mono": "PS", "origin": "CUSTOM METALLIC FRAME RESPRAYS", "tagline": "Atelier metallic lacquers to repaint any road frame in your garage.", "accent": Color("ec4899"), "art": "paint", "color": "red"},
	],
}

const SWATCH := {
	"red": Color("d63333"),
	"blue": Color("2a6de1"),
	"navy": Color("1e355e"),
	"sky": Color("47b3eb"),
	"yellow": Color("f2c629"),
	"green": Color("1f7a44"),
	"black": Color("20252d"),
	"white": Color("edf2f7"),
	"grey": Color("748294"),
	"orange": Color("ef7424"),
	"purple": Color("7d45c9"),
	"pink": Color("e35d99"),
	"clear": Color("bfe7f5"),
	"auto": Color("4b82c4"),
}

var store := "bikes"
var selected_brand := ""
var _msg := ""

static var _shop_tex_cache := {}


static func _shop_tex(rel_path: String) -> Texture2D:
	if rel_path.is_empty():
		return null
	if _shop_tex_cache.has(rel_path):
		return _shop_tex_cache[rel_path]
	var res_path := "res://assets/ui/shop/" + rel_path
	var loaded: Texture2D = null
	if ResourceLoader.exists(res_path):
		var r = load(res_path)
		if r is Texture2D:
			loaded = r
	if loaded == null:
		var abs_path := ProjectSettings.globalize_path(res_path)
		if FileAccess.file_exists(abs_path):
			var img := Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				img.generate_mipmaps()
				loaded = ImageTexture.create_from_image(img)
	_shop_tex_cache[rel_path] = loaded
	return loaded


## Subtle luminous dealership studio stage behind 3D bike PNG renders (so dark carbon frames pop cleanly).
class StudioBackdrop extends Control:
	var accent := Color("38bdf8")
	var dark_bg := true

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		if r.size.x < 10.0 or r.size.y < 10.0:
			return
		if dark_bg:
			draw_rect(r, Color(0.07, 0.11, 0.18, 0.92), true)
			var beam := PackedVector2Array([
				Vector2(r.size.x * 0.08, 0),
				Vector2(r.size.x * 0.92, 0),
				Vector2(r.size.x * 0.74, r.size.y),
				Vector2(r.size.x * 0.02, r.size.y),
			])
			draw_colored_polygon(beam, Color(accent.r, accent.g, accent.b, 0.11))
		# Soft bright studio halo behind bike so black carbon & aero tubes have crisp silhouette separation
		var cx := r.size.x * 0.50
		var cy := r.size.y * 0.52
		var rx := r.size.x * 0.44
		var ry := r.size.y * 0.44
		draw_set_transform(Vector2(cx, cy), 0.0, Vector2(1.0, ry / maxf(rx, 1.0)))
		draw_circle(Vector2.ZERO, rx, Color(0.86, 0.92, 1.0, 0.14 if dark_bg else 0.11))
		draw_circle(Vector2.ZERO, rx * 0.68, Color(0.92, 0.96, 1.0, 0.10 if dark_bg else 0.08))
		draw_set_transform(Vector2.ZERO)
		# Crisp ground shadow ellipse beneath tyres
		draw_set_transform(Vector2(cx, r.size.y * 0.89), 0.0, Vector2(1.0, 0.14))
		draw_circle(Vector2.ZERO, r.size.x * 0.38, Color(0.0, 0.0, 0.0, 0.42))
		draw_set_transform(Vector2.ZERO)
		if dark_bg:
			draw_line(Vector2(0, r.size.y - 1), Vector2(r.size.x, r.size.y - 1), Color(1, 1, 1, 0.10), 1.5)


static func _make_brand_crest(brand: Dictionary, accent: Color, sz: int) -> Control:
	var logo_tex := _shop_tex(str(brand.get("logo", "")))
	if logo_tex != null:
		var tr := TextureRect.new()
		tr.texture = logo_tex
		tr.custom_minimum_size = Vector2(sz, sz)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return tr
	var crest := PanelContainer.new()
	crest.custom_minimum_size = Vector2(sz + 4, sz - 6)
	crest.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	crest.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crest.add_theme_stylebox_override("panel", GtUI.pill_style(Color(accent.r, accent.g, accent.b, 0.22), accent, 2, 8, 8, 4))
	var mono := Label.new()
	mono.text = str(brand.get("mono", str(brand.get("name", "??")).left(2).to_upper()))
	mono.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mono.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mono.add_theme_font_override("font", HudKit.num())
	mono.add_theme_font_size_override("font_size", 22 if sz <= 52 else 26)
	mono.add_theme_color_override("font_color", accent.lightened(0.25))
	mono.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crest.add_child(mono)
	return crest


static func _swatch(name: String, fallback := Color("4b82c4")) -> Color:
	return SWATCH.get(name.to_lower(), fallback)


## Vector / HD-2D stylized visual preview drawn cleanly for both Brand Showroom tiles and Product cards.
class GearGraphic extends Control:
	var kind := "bike"
	var primary := Color("38bdf8")
	var secondary := Color.WHITE
	var accent := Color("f7b538")
	var pattern := "plain"
	var depth_mm := 45.0
	var tan_wall := false
	var subtle_bg := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		if r.size.x < 10.0 or r.size.y < 10.0:
			return
		if subtle_bg:
			draw_rect(r, Color(0.05, 0.09, 0.15, 0.86), true)
			# Soft angled studio light beam
			var beam := PackedVector2Array([
				Vector2(r.size.x * 0.12, 0),
				Vector2(r.size.x * 0.88, 0),
				Vector2(r.size.x * 0.68, r.size.y),
				Vector2(r.size.x * 0.02, r.size.y),
			])
			draw_colored_polygon(beam, Color(accent.r, accent.g, accent.b, 0.09))
			draw_line(Vector2(0, r.size.y - 1), Vector2(r.size.x, r.size.y - 1), Color(1, 1, 1, 0.09), 1.5)
		match kind:
			"bike":
				_draw_bike(r)
			"jersey":
				_draw_jersey(r)
			"bibs":
				_draw_bibs(r)
			"wheel":
				_draw_wheel(r)
			"helmet":
				_draw_helmet(r)
			"shoes":
				_draw_shoes(r)
			"glasses":
				_draw_glasses(r)
			"paint":
				_draw_paint(r)
			_:
				_draw_bike(r)

	func _draw_bike(r: Rect2) -> void:
		var cx := r.size.x * 0.50
		var cy := r.size.y * 0.56
		var sc := minf(r.size.x / 210.0, r.size.y / 112.0) * 0.92
		var wr := 30.0 * sc
		var rw := Vector2(cx - 56.0 * sc, cy + 16.0 * sc)
		var fw := Vector2(cx + 56.0 * sc, cy + 16.0 * sc)
		var bb := Vector2(cx - 8.0 * sc, cy + 16.0 * sc)
		var st := Vector2(cx - 26.0 * sc, cy - 26.0 * sc)
		var ht := Vector2(cx + 34.0 * sc, cy - 29.0 * sc)
		var hb := Vector2(cx + 39.0 * sc, cy - 16.0 * sc)
		var rim_w := clampf(depth_mm / 10.0, 2.5, 7.5) * sc

		# Ground shadow
		draw_set_transform(Vector2(cx, rw.y + wr + 2.0 * sc), 0.0, Vector2(1.0, 0.16))
		draw_circle(Vector2.ZERO, 86.0 * sc, Color(0, 0, 0, 0.36))
		draw_set_transform(Vector2.ZERO)

		# Wheels (tyre + carbon rim + spokes + hub)
		for wpos in [rw, fw]:
			for sp in 12:
				var a := float(sp) * TAU / 12.0
				draw_line(wpos, wpos + Vector2(cos(a), sin(a)) * (wr - rim_w * 0.6), Color(0.75, 0.82, 0.90, 0.32), maxf(1.0, 1.1 * sc), true)
			draw_arc(wpos, wr, 0, TAU, 36, Color("10141a"), maxf(2.2, 3.4 * sc), true)
			if tan_wall:
				draw_arc(wpos, wr - 1.6 * sc, 0, TAU, 36, Color("c48b48"), maxf(1.5, 2.0 * sc), true)
			draw_arc(wpos, wr - rim_w * 0.65, 0, TAU, 36, Color("1f2937"), rim_w, true)
			draw_arc(wpos, wr - rim_w * 0.65, 0.3, 1.1, 12, Color(accent.r, accent.g, accent.b, 0.85), maxf(1.2, 1.8 * sc), true)
			draw_circle(wpos, 3.8 * sc, Color("cbd5e1"))

		# Drivetrain chainring
		draw_circle(bb, 9.5 * sc, Color("1e293b"))
		draw_arc(bb, 9.5 * sc, 0, TAU, 20, Color("94a3b8"), maxf(1.2, 1.6 * sc), true)
		draw_line(rw, bb, Color("64748b"), maxf(1.2, 1.5 * sc), true)

		# Carbon road frame tubes
		var fw_t := maxf(2.6, 4.4 * sc)
		var fcol := primary
		var fhi := primary.lightened(0.28)
		draw_line(rw, bb, fcol.darkened(0.15), fw_t * 0.85, true)
		draw_line(rw, st + Vector2(3.0 * sc, 6.0 * sc), fcol.darkened(0.1), fw_t * 0.72, true)
		draw_line(bb, st, fcol, fw_t, true)
		draw_line(bb, hb, fcol, fw_t * 1.15, true)
		draw_line(st, ht, fhi, fw_t * 0.95, true)
		draw_line(ht, hb, fcol, fw_t * 1.1, true)
		draw_line(hb, fw, fcol.darkened(0.05), fw_t * 0.88, true)

		# Seatpost + saddle
		var sp_top := st + Vector2(-5.0 * sc, -13.0 * sc)
		draw_line(st, sp_top, Color("1e293b"), maxf(2.0, 2.8 * sc), true)
		draw_line(sp_top + Vector2(-11.0 * sc, 0), sp_top + Vector2(10.0 * sc, 0), Color("0f172a"), maxf(3.0, 4.2 * sc), true)

		# Stem + aero drop handlebars
		var stem_top := ht + Vector2(-2.0 * sc, -8.0 * sc)
		var bar_front := stem_top + Vector2(15.0 * sc, 0.0)
		draw_line(ht, stem_top, Color("1e293b"), maxf(2.0, 2.8 * sc), true)
		draw_line(stem_top, bar_front, Color("0f172a"), maxf(2.2, 3.2 * sc), true)
		draw_arc(bar_front + Vector2(0.0, 8.0 * sc), 8.0 * sc, -PI * 0.5, PI * 0.65, 14, Color("0f172a"), maxf(2.2, 3.0 * sc), true)

	func _draw_jersey(r: Rect2) -> void:
		var cx := r.size.x * 0.50
		var cy := r.size.y * 0.52
		var sc := minf(r.size.x / 130.0, r.size.y / 110.0) * 0.92
		var poly := PackedVector2Array([
			Vector2(cx - 14 * sc, cy - 38 * sc),
			Vector2(cx + 14 * sc, cy - 38 * sc),
			Vector2(cx + 26 * sc, cy - 32 * sc),
			Vector2(cx + 46 * sc, cy - 10 * sc),
			Vector2(cx + 34 * sc, cy + 4 * sc),
			Vector2(cx + 24 * sc, cy - 6 * sc),
			Vector2(cx + 22 * sc, cy + 38 * sc),
			Vector2(cx - 22 * sc, cy + 38 * sc),
			Vector2(cx - 24 * sc, cy - 6 * sc),
			Vector2(cx - 34 * sc, cy + 4 * sc),
			Vector2(cx - 46 * sc, cy - 10 * sc),
			Vector2(cx - 26 * sc, cy - 32 * sc),
		])
		draw_colored_polygon(poly, primary)
		# Pattern details
		var p2 := secondary
		if pattern == "chest":
			draw_rect(Rect2(cx - 23 * sc, cy - 12 * sc, 46 * sc, 13 * sc), p2, true)
		elif pattern == "hoops":
			for hy in [-18.0, -4.0, 10.0, 24.0]:
				draw_rect(Rect2(cx - 22 * sc, cy + hy * sc, 44 * sc, 6.0 * sc), p2, true)
		elif pattern == "sash":
			var sash := PackedVector2Array([
				Vector2(cx - 22 * sc, cy - 28 * sc),
				Vector2(cx - 8 * sc, cy - 34 * sc),
				Vector2(cx + 22 * sc, cy + 16 * sc),
				Vector2(cx + 22 * sc, cy + 32 * sc),
			])
			draw_colored_polygon(sash, p2)
		elif pattern == "team":
			draw_rect(Rect2(cx - 23 * sc, cy - 32 * sc, 46 * sc, 16 * sc), p2, true)
			draw_rect(Rect2(cx - 22 * sc, cy + 20 * sc, 44 * sc, 18 * sc), primary.darkened(0.32), true)
		# Zip line + collar + crisp outline
		draw_line(Vector2(cx, cy - 34 * sc), Vector2(cx, cy + 38 * sc), Color(0, 0, 0, 0.35), maxf(1.2, 1.8 * sc), true)
		draw_arc(Vector2(cx, cy - 38 * sc), 12 * sc, 0.15, PI - 0.15, 16, Color("0f172a"), maxf(2.4, 3.5 * sc), true)
		var out := poly.duplicate()
		out.append(poly[0])
		draw_polyline(out, Color(0.06, 0.09, 0.14, 0.9), maxf(1.8, 2.2 * sc), true)

	func _draw_bibs(r: Rect2) -> void:
		var cx := r.size.x * 0.50
		var cy := r.size.y * 0.52
		var sc := minf(r.size.x / 116.0, r.size.y / 112.0) * 0.92
		# Mesh bib straps
		var strap_col := primary.lightened(0.18) if primary.get_luminance() < 0.25 else primary.darkened(0.12)
		draw_line(Vector2(cx - 17 * sc, cy - 38 * sc), Vector2(cx - 21 * sc, cy - 2 * sc), strap_col, 7.0 * sc, true)
		draw_line(Vector2(cx + 17 * sc, cy - 38 * sc), Vector2(cx + 21 * sc, cy - 2 * sc), strap_col, 7.0 * sc, true)
		draw_arc(Vector2(cx, cy - 34 * sc), 17 * sc, PI, TAU, 16, strap_col, 5.0 * sc, true)
		# Shorts body + two legs
		var poly := PackedVector2Array([
			Vector2(cx - 25 * sc, cy - 8 * sc),
			Vector2(cx + 25 * sc, cy - 8 * sc),
			Vector2(cx + 29 * sc, cy + 38 * sc),
			Vector2(cx + 6 * sc, cy + 38 * sc),
			Vector2(cx, cy + 14 * sc),
			Vector2(cx - 6 * sc, cy + 38 * sc),
			Vector2(cx - 29 * sc, cy + 38 * sc),
		])
		draw_colored_polygon(poly, primary)
		# Leg gripper bands
		draw_rect(Rect2(cx - 29 * sc, cy + 32 * sc, 23 * sc, 5 * sc), accent, true)
		draw_rect(Rect2(cx + 6 * sc, cy + 32 * sc, 23 * sc, 5 * sc), accent, true)
		var out := poly.duplicate()
		out.append(poly[0])
		draw_polyline(out, Color(0.05, 0.08, 0.12, 0.9), maxf(1.8, 2.2 * sc), true)

	func _draw_wheel(r: Rect2) -> void:
		var c := r.size * 0.50
		var rad := minf(r.size.x, r.size.y) * 0.41
		var rim_w := clampf(depth_mm / 80.0, 0.25, 1.0) * rad * 0.42
		# Spokes
		for i in 16:
			var a := float(i) * TAU / 16.0
			draw_line(c, c + Vector2(cos(a), sin(a)) * (rad - rim_w), Color(0.80, 0.87, 0.95, 0.36), 1.4, true)
		# Outer tyre
		draw_arc(c, rad, 0, TAU, 48, Color("11161d"), maxf(4.0, rad * 0.13), true)
		if tan_wall:
			draw_arc(c, rad - rad * 0.06, 0, TAU, 48, Color("cf924c"), maxf(2.6, rad * 0.085), true)
		# Carbon rim section
		draw_arc(c, rad - rad * 0.09 - rim_w * 0.45, 0, TAU, 48, Color("1c2532"), rim_w, true)
		draw_arc(c, rad - rad * 0.09 - rim_w * 0.45, -0.5, 0.5, 16, accent, maxf(2.2, rim_w * 0.32), true)
		draw_arc(c, rad - rad * 0.09 - rim_w * 0.45, PI - 0.5, PI + 0.5, 16, accent, maxf(2.2, rim_w * 0.32), true)
		# Hub & brake rotor
		draw_circle(c, rad * 0.17, Color("334155"))
		draw_arc(c, rad * 0.17, 0, TAU, 24, Color("cbd5e1"), 2.0, true)
		draw_circle(c, rad * 0.07, accent)

	func _draw_helmet(r: Rect2) -> void:
		var c := Vector2(r.size.x * 0.50, r.size.y * 0.60)
		var sc := minf(r.size.x / 135.0, r.size.y / 92.0) * 0.92
		var pts := PackedVector2Array([
			c + Vector2(-48 * sc, 10 * sc),
			c + Vector2(-42 * sc, -16 * sc),
			c + Vector2(-18 * sc, -34 * sc),
			c + Vector2(18 * sc, -34 * sc),
			c + Vector2(46 * sc, -10 * sc),
			c + Vector2(52 * sc, 8 * sc),
			c + Vector2(22 * sc, 12 * sc),
			c + Vector2(-24 * sc, 12 * sc),
		])
		draw_colored_polygon(pts, primary)
		# Aero vent slots
		for vx in [-22.0, -2.0, 18.0]:
			draw_rect(Rect2(c.x + vx * sc, c.y - 20 * sc, 12 * sc, 6 * sc), Color(0.06, 0.09, 0.14, 0.8), true)
		draw_line(c + Vector2(-46 * sc, 10 * sc), c + Vector2(50 * sc, 8 * sc), Color("0f172a"), maxf(2.5, 4.0 * sc), true)
		var out := pts.duplicate()
		out.append(pts[0])
		draw_polyline(out, Color(0.05, 0.08, 0.12, 0.9), maxf(1.8, 2.2 * sc), true)

	func _draw_shoes(r: Rect2) -> void:
		var c := Vector2(r.size.x * 0.50, r.size.y * 0.58)
		var sc := minf(r.size.x / 140.0, r.size.y / 88.0) * 0.92
		var upper := PackedVector2Array([
			c + Vector2(-46 * sc, 14 * sc),
			c + Vector2(-44 * sc, -18 * sc),
			c + Vector2(-14 * sc, -22 * sc),
			c + Vector2(12 * sc, -4 * sc),
			c + Vector2(48 * sc, 4 * sc),
			c + Vector2(50 * sc, 16 * sc),
		])
		draw_colored_polygon(upper, primary)
		# Carbon outsole
		draw_line(c + Vector2(-48 * sc, 17 * sc), c + Vector2(52 * sc, 17 * sc), Color("111827"), maxf(4.0, 6.0 * sc), true)
		# Twin Boa dials
		draw_circle(c + Vector2(-6 * sc, -6 * sc), 5.0 * sc, accent)
		draw_circle(c + Vector2(9 * sc, 2 * sc), 4.5 * sc, accent)
		var out := upper.duplicate()
		out.append(upper[0])
		draw_polyline(out, Color(0.06, 0.09, 0.14, 0.9), maxf(1.8, 2.0 * sc), true)

	func _draw_glasses(r: Rect2) -> void:
		var c := r.size * 0.50
		var sc := minf(r.size.x / 145.0, r.size.y / 82.0) * 0.92
		var shield := PackedVector2Array([
			c + Vector2(-50 * sc, -16 * sc),
			c + Vector2(50 * sc, -16 * sc),
			c + Vector2(44 * sc, 14 * sc),
			c + Vector2(12 * sc, 18 * sc),
			c + Vector2(0, 4 * sc),
			c + Vector2(-12 * sc, 18 * sc),
			c + Vector2(-44 * sc, 14 * sc),
		])
		draw_colored_polygon(shield, Color(primary.r, primary.g, primary.b, 0.85))
		# Diagonal mirror glint
		var glint := PackedVector2Array([
			c + Vector2(-28 * sc, -14 * sc),
			c + Vector2(-10 * sc, -14 * sc),
			c + Vector2(-24 * sc, 15 * sc),
			c + Vector2(-36 * sc, 13 * sc),
		])
		draw_colored_polygon(glint, Color(1, 1, 1, 0.34))
		# Top brow frame
		draw_line(c + Vector2(-52 * sc, -16 * sc), c + Vector2(52 * sc, -16 * sc), Color("0f172a"), maxf(3.0, 4.5 * sc), true)
		var out := shield.duplicate()
		out.append(shield[0])
		draw_polyline(out, Color("0f172a"), maxf(2.0, 2.6 * sc), true)

	func _draw_paint(r: Rect2) -> void:
		var c := r.size * 0.50
		var rad := minf(r.size.x, r.size.y) * 0.35
		draw_circle(c, rad + 4.0, Color("0f172a"))
		draw_circle(c, rad, primary)
		draw_arc(c, rad * 0.72, -PI * 0.75, -PI * 0.15, 18, Color(1, 1, 1, 0.45), maxf(3.0, rad * 0.18), true)
		draw_arc(c, rad, 0, TAU, 36, Color(1, 1, 1, 0.25), 2.0, true)


func _ready() -> void:
	add_theme_constant_override("separation", 16)


## Step back from Brand Showroom (Level 2) to Brand Tiles (Level 1); returns false if already at Level 1.
func go_back() -> bool:
	if selected_brand != "":
		selected_brand = ""
		_msg = ""
		refresh()
		return true
	return false


func open_department(dept: String, brand := "") -> void:
	var valid := false
	for d in DEPARTMENTS:
		if str(d[0]) == dept:
			valid = true
			break
	store = dept if valid else "bikes"
	selected_brand = brand
	_msg = ""
	refresh()


func refresh() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var profile := Profile.load_profile()
	var items := Profile.catalog()

	# Top department bar + Open 3D Garage CTA
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	add_child(top)

	for d in DEPARTMENTS:
		var key := str(d[0])
		var lbl := str(d[1])
		var b := Button.new()
		b.text = lbl
		b.custom_minimum_size = Vector2(0, 40)
		GtUI.style_pill_button(b, key == store, 15)
		b.pressed.connect(func():
			store = key
			selected_brand = ""
			_msg = ""
			store_changed.emit(key)
			refresh())
		top.add_child(b)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sp)

	var garage_btn := Button.new()
	garage_btn.text = "OPEN 3D GARAGE"
	garage_btn.custom_minimum_size = Vector2(186, 40)
	GtUI.style_pill_button(garage_btn, true, 15)
	garage_btn.pressed.connect(func(): open_garage_requested.emit())
	top.add_child(garage_btn)

	if _msg != "":
		var toast_p := PanelContainer.new()
		toast_p.add_theme_stylebox_override("panel", GtUI.pill_style(Color(0.10, 0.22, 0.16, 0.94), GtUI.GOOD, 2, 8, 16, 8))
		var ml := Label.new()
		ml.text = "★  " + _msg
		ml.add_theme_color_override("font_color", Color.WHITE)
		ml.add_theme_font_override("font", HudKit.bold())
		ml.add_theme_font_size_override("font_size", 15)
		toast_p.add_child(ml)
		add_child(toast_p)

	if store == "challenges":
		_build_challenges(profile)
		return
	if store == "collection":
		_build_collection(profile, items)
		return

	# Level 2: Brand Showroom detail view (options available to buy)
	if selected_brand != "":
		_build_brand_detail(profile, items)
		return

	# Level 1: Large Brand Showroom Tiles for the active department
	_build_brand_tiles(profile, items)


func _dept_meta(key: String) -> Array:
	for d in DEPARTMENTS:
		if str(d[0]) == key:
			return d
	return DEPARTMENTS[0]


func _brand_meta(dept: String, bname: String) -> Dictionary:
	for b in BRANDS.get(dept, []):
		if str(b["name"]) == bname:
			return b
	return {"name": bname, "mono": bname.left(2).to_upper(), "origin": "SHOWROOM", "tagline": "", "accent": GtUI.GOLD, "art": "bike", "color": "blue"}


func _items_for_brand(items: Array, dept: String, bname: String) -> Array:
	var out: Array = []
	for item in items:
		if str(item.get("brand", "")) == bname and str(item.get("department", "")) == dept:
			out.append(item)
	return out


## Level 1: Large visual manufacturer / brand tiles.
func _build_brand_tiles(profile: Dictionary, items: Array) -> void:
	var meta := _dept_meta(store)
	var balance := int(round(float(profile.get("balance", 0.0))))
	var owned_list: Array = profile.get("owned", [])
	var brand_list: Array = BRANDS.get(store, [])

	# Department hero header bar
	var hdr := PanelContainer.new()
	hdr.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.08, 0.13, 0.21, 0.92), 10, GtUI.STEEL_BORDER))
	add_child(hdr)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	hdr.add_child(hb)

	var lv := VBoxContainer.new()
	lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lv.add_theme_constant_override("separation", 3)
	hb.add_child(lv)
	var sub_l := Label.new()
	sub_l.text = "%s  ·  %d BRAND SHOWROOMS" % [str(meta[2]), brand_list.size()]
	sub_l.add_theme_font_override("font", HudKit.lbl())
	sub_l.add_theme_font_size_override("font_size", 12)
	sub_l.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	lv.add_child(sub_l)
	var desc_l := Label.new()
	desc_l.text = str(meta[3])
	desc_l.add_theme_font_size_override("font_size", 16)
	desc_l.add_theme_color_override("font_color", GtUI.TEXT)
	lv.add_child(desc_l)

	var wal := PanelContainer.new()
	wal.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wal.add_theme_stylebox_override("panel", GtUI.pill_style(Color(0.11, 0.18, 0.27, 0.96), GtUI.GOLD, 2, 8, 18, 8))
	var wl := Label.new()
	wl.text = "WALLET  ·  %s CR" % GtUI.format_commas(balance)
	wl.add_theme_font_override("font", HudKit.num())
	wl.add_theme_font_size_override("font_size", 22)
	wl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	wal.add_child(wl)
	hb.add_child(wal)

	# Large Brand Tiles Grid (2 cols for 4 brands, 3 cols for 3 or 5 brands)
	var cols := 2 if brand_list.size() == 4 else 3
	var tile_h := 338 if brand_list.size() <= 3 else 292
	var grid := GridContainer.new()
	grid.columns = cols
	grid.add_theme_constant_override("h_separation", 20)
	grid.add_theme_constant_override("v_separation", 20)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(grid)

	for b in brand_list:
		var bname := str(b["name"])
		var bitems := _items_for_brand(items, store, bname)
		var owned_n := 0
		var min_price := 999999
		for it in bitems:
			if str(it.get("id", "")) in owned_list:
				owned_n += 1
			var pr := int(it.get("price", 0))
			if pr > 0 and pr < min_price and str(it.get("unlock_condition", "")).is_empty():
				min_price = pr
		grid.add_child(_make_brand_tile(b, bitems.size(), owned_n, min_price if min_price < 999999 else 0, tile_h))


func _make_brand_tile(brand: Dictionary, total_n: int, owned_n: int, min_price: int, tile_h: int) -> Button:
	var bname := str(brand["name"])
	var accent: Color = brand.get("accent", GtUI.GOLD)

	var btn := Button.new()
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(0, tile_h)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.text = ""
	btn.clip_contents = true

	var norm := GtUI.panel_style(Color(0.08, 0.13, 0.21, 0.94), 12, GtUI.STEEL_BORDER)
	norm.content_margin_left = 0
	norm.content_margin_right = 0
	norm.content_margin_top = 0
	norm.content_margin_bottom = 0
	var hov := GtUI.panel_style(Color(0.11, 0.18, 0.28, 0.98), 12, GtUI.GOLD_BRIGHT)
	hov.border_width_left = 3
	hov.border_width_right = 3
	hov.border_width_top = 3
	hov.border_width_bottom = 3
	hov.shadow_color = GtUI.GOLD_GLOW
	hov.shadow_size = 16
	hov.content_margin_left = 0
	hov.content_margin_right = 0
	hov.content_margin_top = 0
	hov.content_margin_bottom = 0
	btn.add_theme_stylebox_override("normal", norm)
	btn.add_theme_stylebox_override("hover", hov)
	btn.add_theme_stylebox_override("pressed", hov)
	btn.add_theme_stylebox_override("focus", hov)

	# Top colored brand accent bar
	var bar := ColorRect.new()
	bar.color = accent
	bar.anchor_left = 0.0
	bar.anchor_right = 1.0
	bar.anchor_top = 0.0
	bar.anchor_bottom = 0.0
	bar.offset_bottom = 6.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(bar)

	# Large showcase artwork on the right side of the tile
	var hero_tex := _shop_tex(str(brand.get("hero_bike", "")))
	var art_wrap := Control.new()
	art_wrap.anchor_left = 0.44 if hero_tex != null else 0.50
	art_wrap.anchor_right = 1.0
	art_wrap.anchor_top = 0.14
	art_wrap.anchor_bottom = 0.85
	art_wrap.offset_right = -14.0
	art_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(art_wrap)

	if hero_tex != null:
		var sbg := StudioBackdrop.new()
		sbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		sbg.accent = accent
		sbg.dark_bg = false
		art_wrap.add_child(sbg)
		var b_tr := TextureRect.new()
		b_tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		b_tr.offset_left = 4.0
		b_tr.offset_right = -4.0
		b_tr.offset_top = 4.0
		b_tr.offset_bottom = -8.0
		b_tr.texture = hero_tex
		b_tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		b_tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		b_tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		b_tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		art_wrap.add_child(b_tr)
	else:
		var gfx := GearGraphic.new()
		gfx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		gfx.kind = str(brand.get("art", "bike"))
		gfx.primary = _swatch(str(brand.get("color", "blue")), accent)
		gfx.secondary = _swatch(str(brand.get("color2", "white")), Color.WHITE)
		gfx.accent = accent
		gfx.pattern = str(brand.get("pattern", "plain"))
		gfx.depth_mm = float(brand.get("depth", 45.0))
		gfx.tan_wall = str(brand.get("tyre", "black")) == "tan"
		art_wrap.add_child(gfx)

	# Left column: Crest + Brand Title + Tagline + Bottom Stats & CTA
	var pad := MarginContainer.new()
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pad.add_theme_constant_override("margin_left", 24)
	pad.add_theme_constant_override("margin_right", 24)
	pad.add_theme_constant_override("margin_top", 22)
	pad.add_theme_constant_override("margin_bottom", 20)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(pad)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_child(col)

	# Crest + Origin row
	var crest_row := HBoxContainer.new()
	crest_row.add_theme_constant_override("separation", 12)
	crest_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(crest_row)

	crest_row.add_child(_make_brand_crest(brand, accent, 50))

	var origin_l := Label.new()
	origin_l.text = str(brand.get("origin", ""))
	origin_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	origin_l.add_theme_font_override("font", HudKit.lbl())
	origin_l.add_theme_font_size_override("font_size", 12)
	origin_l.add_theme_color_override("font_color", accent.lightened(0.30))
	origin_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crest_row.add_child(origin_l)

	# Brand Title
	var title_l := Label.new()
	title_l.text = bname.to_upper()
	title_l.add_theme_font_override("font", HudKit.num())
	title_l.add_theme_font_size_override("font_size", 36)
	title_l.add_theme_color_override("font_color", Color.WHITE)
	title_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(title_l)

	# Tagline (constrained to left half so it never overlaps the artwork)
	var tag_box := Control.new()
	tag_box.custom_minimum_size = Vector2(0, 56)
	tag_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(tag_box)
	var tag_l := Label.new()
	tag_l.anchor_left = 0.0
	tag_l.anchor_right = 0.44 if hero_tex != null else 0.49
	tag_l.anchor_top = 0.0
	tag_l.anchor_bottom = 1.0
	tag_l.text = str(brand.get("tagline", ""))
	tag_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tag_l.add_theme_font_size_override("font_size", 14)
	tag_l.add_theme_color_override("font_color", GtUI.MUTED)
	tag_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag_box.add_child(tag_l)

	var vsp := Control.new()
	vsp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vsp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(vsp)

	# Footer bar inside tile: models count + price range + ENTER SHOWROOM badge
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(foot)

	var stat_pill := PanelContainer.new()
	stat_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stat_pill.add_theme_stylebox_override("panel", GtUI.pill_style(Color(0.05, 0.09, 0.15, 0.90), GtUI.STEEL_DIM, 1, 6, 12, 6))
	var sl := Label.new()
	var price_txt := ("  ·  FROM %s CR" % GtUI.format_commas(min_price)) if min_price > 0 else ""
	sl.text = "%d OPTIONS  ·  %d OWNED%s" % [total_n, owned_n, price_txt]
	sl.add_theme_font_override("font", HudKit.lbl())
	sl.add_theme_font_size_override("font_size", 12)
	sl.add_theme_color_override("font_color", GtUI.GOOD if (owned_n == total_n and total_n > 0) else GtUI.GOLD_BRIGHT)
	sl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stat_pill.add_child(sl)
	foot.add_child(stat_pill)

	var fsp := Control.new()
	fsp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fsp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	foot.add_child(fsp)

	var cta_pill := PanelContainer.new()
	cta_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_pill.add_theme_stylebox_override("panel", GtUI.pill_style(Color(0.79, 0.52, 0.12, 0.95), GtUI.GOLD_BRIGHT, 2, 6, 16, 6))
	var cl := Label.new()
	cl.text = "VIEW OPTIONS  →"
	cl.add_theme_font_override("font", HudKit.num())
	cl.add_theme_font_size_override("font_size", 16)
	cl.add_theme_color_override("font_color", Color("121923"))
	cl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_pill.add_child(cl)
	foot.add_child(cta_pill)

	btn.pressed.connect(func():
		selected_brand = bname
		_msg = ""
		refresh())
	return btn


## Level 2: Clicked-through Brand Showroom showing all buyable & equippable models for this brand.
func _build_brand_detail(profile: Dictionary, items: Array) -> void:
	var bmeta := _brand_meta(store, selected_brand)
	var accent: Color = bmeta.get("accent", GtUI.GOLD)
	var dept_lbl := str(_dept_meta(store)[1])
	var bitems := _items_for_brand(items, store, selected_brand)
	var owned_list: Array = profile.get("owned", [])
	var loadout: Dictionary = profile.get("loadout", {})
	var owned_n := 0
	for it in bitems:
		if str(it.get("id", "")) in owned_list:
			owned_n += 1
	var balance := int(round(float(profile.get("balance", 0.0))))

	# Brand Hero Banner with Back button
	var hdr := PanelContainer.new()
	hdr.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.08, 0.14, 0.22, 0.96), 12, accent))
	add_child(hdr)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	hdr.add_child(hb)

	var back_b := Button.new()
	back_b.text = "←  ALL %s" % dept_lbl
	back_b.custom_minimum_size = Vector2(168, 46)
	back_b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GtUI.style_pill_button(back_b, false, 16)
	back_b.pressed.connect(func():
		selected_brand = ""
		_msg = ""
		refresh())
	hb.add_child(back_b)

	hb.add_child(_make_brand_crest(bmeta, accent, 62))

	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 2)
	hb.add_child(tv)
	var orig := Label.new()
	orig.text = str(bmeta.get("origin", ""))
	orig.add_theme_font_override("font", HudKit.lbl())
	orig.add_theme_font_size_override("font_size", 12)
	orig.add_theme_color_override("font_color", accent.lightened(0.30))
	tv.add_child(orig)
	var ttl := Label.new()
	ttl.text = selected_brand.to_upper()
	ttl.add_theme_font_override("font", HudKit.num())
	ttl.add_theme_font_size_override("font_size", 32)
	ttl.add_theme_color_override("font_color", Color.WHITE)
	tv.add_child(ttl)
	var desc := Label.new()
	desc.text = str(bmeta.get("tagline", ""))
	desc.add_theme_font_size_override("font_size", 14)
	desc.add_theme_color_override("font_color", GtUI.MUTED)
	tv.add_child(desc)

	var right_meta := VBoxContainer.new()
	right_meta.alignment = BoxContainer.ALIGNMENT_CENTER
	right_meta.add_theme_constant_override("separation", 6)
	hb.add_child(right_meta)
	var wal := Label.new()
	wal.text = "WALLET: %s CR" % GtUI.format_commas(balance)
	wal.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	wal.add_theme_font_override("font", HudKit.num())
	wal.add_theme_font_size_override("font_size", 22)
	wal.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	right_meta.add_child(wal)
	var own := Label.new()
	own.text = "%d OF %d OWNED" % [owned_n, bitems.size()]
	own.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	own.add_theme_font_override("font", HudKit.lbl())
	own.add_theme_font_size_override("font_size", 12)
	own.add_theme_color_override("font_color", GtUI.GOOD if (owned_n == bitems.size() and bitems.size() > 0) else GtUI.MUTED)
	right_meta.add_child(own)

	# Product cards grid
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 18)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(grid)

	for item in bitems:
		var iid := str(item.get("id", ""))
		var owned: bool = iid in owned_list
		var eq: bool = loadout.get(str(item.get("slot", ""))) == iid
		grid.add_child(_make_item_card(item, profile, owned, eq, accent))


func _build_collection(profile: Dictionary, items: Array) -> void:
	var owned_list: Array = profile.get("owned", [])
	var loadout: Dictionary = profile.get("loadout", {})

	var hdr := PanelContainer.new()
	hdr.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.08, 0.13, 0.21, 0.92), 10, GtUI.STEEL_BORDER))
	add_child(hdr)
	var hl := Label.new()
	hl.text = "MY OWNED COLLECTION  ·  %d ITEMS READY TO EQUIP" % owned_list.size()
	hl.add_theme_font_override("font", HudKit.num())
	hl.add_theme_font_size_override("font_size", 24)
	hl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	hdr.add_child(hl)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 18)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(grid)

	var count := 0
	for item in items:
		var iid := str(item.get("id", ""))
		if iid not in owned_list:
			continue
		count += 1
		var bmeta := _brand_meta(str(item.get("department", "bikes")), str(item.get("brand", "")))
		grid.add_child(_make_item_card(item, profile, true, loadout.get(str(item.get("slot", ""))) == iid, bmeta.get("accent", GtUI.GOLD)))

	if count == 0:
		var empty := Label.new()
		empty.text = "No owned items yet — explore the bike and gear brand showrooms to buy your first upgrades!"
		empty.add_theme_color_override("font_color", GtUI.MUTED)
		add_child(empty)


func _make_item_card(item: Dictionary, profile: Dictionary, owned: bool, equipped: bool, accent: Color) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 326)
	var sb := GtUI.panel_style(
		Color(0.11, 0.17, 0.26, 0.96) if equipped else Color(0.08, 0.13, 0.21, 0.93),
		12,
		GtUI.GOLD_BRIGHT if equipped else GtUI.STEEL_BORDER)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	card.add_theme_stylebox_override("panel", sb)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 0)
	card.add_child(root)

	# 1. Top visual preview stage (154 px for real 3D bike renders, 128 px for apparel/gear)
	var slot := str(item.get("slot", "bike"))
	var bike_tex := _shop_tex("bikes/" + str(item.get("id", "")) + ".png") if slot == "bike" else null
	var stage := Control.new()
	stage.custom_minimum_size = Vector2(0, 156 if bike_tex != null else 128)
	stage.clip_contents = true
	root.add_child(stage)

	if bike_tex != null:
		var sbg := StudioBackdrop.new()
		sbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		sbg.accent = accent
		sbg.dark_bg = true
		stage.add_child(sbg)
		var b_tr := TextureRect.new()
		b_tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		b_tr.offset_left = 14.0
		b_tr.offset_right = -14.0
		b_tr.offset_top = 12.0
		b_tr.offset_bottom = -8.0
		b_tr.texture = bike_tex
		b_tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		b_tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		b_tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		b_tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stage.add_child(b_tr)
	else:
		var gfx := GearGraphic.new()
		gfx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		gfx.subtle_bg = true
		gfx.accent = accent
		match slot:
			"bike":
				gfx.kind = "bike"
				gfx.primary = _swatch(str(item.get("preview_color", "blue")), accent)
				gfx.depth_mm = 55.0 if str(item.get("tier", "")) == "pro" else (42.0 if str(item.get("tier", "")) == "mid" else 30.0)
			"jersey":
				gfx.kind = "jersey"
				gfx.primary = _swatch(str(item.get("preview_color", item.get("appearance_id", "blue"))), accent)
				gfx.secondary = _swatch(str(item.get("preview_color2", "white")), Color.WHITE)
				gfx.pattern = str(item.get("preview_pattern", "plain"))
			"shorts":
				gfx.kind = "bibs"
				gfx.primary = _swatch(str(item.get("preview_color", item.get("appearance_id", "black"))), Color("20252d"))
			"wheels", "tyres":
				gfx.kind = "wheel"
				gfx.depth_mm = float(item.get("preview_depth", 45))
				gfx.tan_wall = str(item.get("preview_tyre", "black")) == "tan"
			"helmet":
				gfx.kind = "helmet"
				gfx.primary = _swatch(str(item.get("preview_color", item.get("appearance_id", "blue"))), accent)
			"shoes":
				gfx.kind = "shoes"
				gfx.primary = _swatch(str(item.get("preview_color", item.get("appearance_id", "white"))), Color.WHITE)
			"glasses":
				gfx.kind = "glasses"
				gfx.primary = _swatch(str(item.get("preview_color", "blue")), accent)
			"frame_paint":
				gfx.kind = "paint"
				gfx.primary = _swatch(str(item.get("preview_color", item.get("appearance_id", "red"))), accent)
		stage.add_child(gfx)

	# Overlay badges on preview stage (Tier top-left, Equipped/Owned top-right)
	var tier_s := str(item.get("tier", slot)).to_upper()
	var tier_p := PanelContainer.new()
	tier_p.position = Vector2(12, 10)
	tier_p.add_theme_stylebox_override("panel", GtUI.pill_style(Color(0.06, 0.10, 0.16, 0.88), accent, 1, 5, 10, 3))
	var tier_l := Label.new()
	tier_l.text = tier_s
	tier_l.add_theme_font_override("font", HudKit.lbl())
	tier_l.add_theme_font_size_override("font_size", 11)
	tier_l.add_theme_color_override("font_color", accent.lightened(0.28))
	tier_p.add_child(tier_l)
	stage.add_child(tier_p)

	if equipped or owned:
		var st_p := PanelContainer.new()
		st_p.anchor_left = 1.0
		st_p.anchor_right = 1.0
		st_p.offset_left = -114
		st_p.offset_right = -12
		st_p.offset_top = 10
		st_p.offset_bottom = 34
		st_p.add_theme_stylebox_override("panel", GtUI.pill_style(
			Color(0.10, 0.30, 0.18, 0.94) if equipped else Color(0.11, 0.19, 0.30, 0.92),
			GtUI.GOOD if equipped else GtUI.GOLD_BRIGHT, 1, 5, 10, 3))
		var st_l := Label.new()
		st_l.text = "★ EQUIPPED" if equipped else "OWNED"
		st_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		st_l.add_theme_font_override("font", HudKit.bold())
		st_l.add_theme_font_size_override("font_size", 11)
		st_l.add_theme_color_override("font_color", GtUI.GOOD if equipped else GtUI.GOLD_BRIGHT)
		st_p.add_child(st_l)
		stage.add_child(st_p)

	# 2. Details body
	var body_m := MarginContainer.new()
	body_m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_m.add_theme_constant_override("margin_left", 16)
	body_m.add_theme_constant_override("margin_right", 16)
	body_m.add_theme_constant_override("margin_top", 12)
	body_m.add_theme_constant_override("margin_bottom", 14)
	root.add_child(body_m)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	body_m.add_child(v)

	var bsub := Label.new()
	bsub.text = "%s  ·  %s" % [str(item.get("brand", "")).to_upper(), slot.replace("_", " ").to_upper()]
	bsub.add_theme_font_override("font", HudKit.lbl())
	bsub.add_theme_font_size_override("font_size", 11)
	bsub.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if equipped else GtUI.MUTED)
	v.add_child(bsub)

	var nm := Label.new()
	nm.text = str(item.get("name", "Item")).to_upper()
	nm.add_theme_font_override("font", HudKit.num())
	nm.add_theme_font_size_override("font_size", 24)
	nm.add_theme_color_override("font_color", Color.WHITE)
	v.add_child(nm)

	var desc_txt := str(item.get("desc", ""))
	if desc_txt != "":
		var dl := Label.new()
		dl.text = desc_txt
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dl.add_theme_font_size_override("font_size", 13)
		dl.add_theme_color_override("font_color", GtUI.MUTED)
		v.add_child(dl)

	# Specs / Stat bars
	var stats: Dictionary = item.get("stats", {})
	if slot == "bike":
		var sp_row := HBoxContainer.new()
		sp_row.add_theme_constant_override("separation", 10)
		v.add_child(sp_row)
		sp_row.add_child(_mini_spec("CLASS", str(stats.get("type", "road")).to_upper(), Color.WHITE))
		sp_row.add_child(_mini_spec("WEIGHT", "%.1f kg" % float(stats.get("weight", 8.0)), GtUI.GOLD_BRIGHT))
		sp_row.add_child(_mini_spec("AERO", "%d" % int(stats.get("aero", 75)), accent.lightened(0.25)))
		sp_row.add_child(_mini_spec("HANDLING", "%d" % int(stats.get("handling", 80)), GtUI.GOOD))
	elif slot == "wheels" or slot == "tyres":
		var sp_row2 := HBoxContainer.new()
		sp_row2.add_theme_constant_override("separation", 10)
		v.add_child(sp_row2)
		if slot == "wheels":
			sp_row2.add_child(_mini_spec("DEPTH", "%s mm" % str(item.get("appearance_id", "45")), GtUI.GOLD_BRIGHT))
			sp_row2.add_child(_mini_spec("WEIGHT", "%.2f kg" % float(stats.get("weight", 1.45)), Color.WHITE))
			sp_row2.add_child(_mini_spec("AERO", "%d" % int(stats.get("aero", 82)), accent.lightened(0.25)))
		else:
			sp_row2.add_child(_mini_spec("SIDEWALL", str(item.get("appearance_id", "black")).to_upper(), GtUI.GOLD_BRIGHT))
			sp_row2.add_child(_mini_spec("GRIP", "%d" % int(stats.get("handling", 90)), GtUI.GOOD))
	else:
		var sp_row3 := HBoxContainer.new()
		sp_row3.add_theme_constant_override("separation", 10)
		v.add_child(sp_row3)
		sp_row3.add_child(_mini_spec("COLOUR", str(item.get("appearance_id", "standard")).to_upper(), Color.WHITE))
		if item.has("preview_pattern"):
			sp_row3.add_child(_mini_spec("PATTERN", str(item.get("preview_pattern", "plain")).to_upper(), GtUI.GOLD_BRIGHT))

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(spacer)

	# Buy / Equip Button
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 42)
	var required: String = str(item.get("unlock_condition", ""))
	var price := int(item.get("price", 0))
	var balance := float(profile.get("balance", 0.0))
	if equipped:
		btn.text = "★  EQUIPPED"
		btn.disabled = true
		GtUI.style_pill_button(btn, false, 16)
	elif owned:
		btn.text = "EQUIP NOW"
		GtUI.style_pill_button(btn, true, 16)
	elif not required.is_empty():
		btn.text = "CHALLENGE REWARD"
		btn.disabled = true
		GtUI.style_pill_button(btn, false, 15)
	else:
		btn.text = "BUY  ·  %s CR" % GtUI.format_commas(price)
		btn.disabled = balance < float(price)
		GtUI.style_pill_button(btn, balance >= float(price), 16)

	var item_id := str(item.get("id", ""))
	var was_owned := owned
	btn.pressed.connect(func():
		if not Profile.select_item(item_id):
			_msg = "Not enough Credits or unable to save selection."
		else:
			_msg = ("Equipped %s!" if was_owned else "Purchased & equipped %s!") % str(item.get("name", ""))
			wallet_changed.emit()
		refresh())
	v.add_child(btn)
	return card


func _mini_spec(k: String, val: String, col: Color) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("panel", GtUI.pill_style(Color(0.05, 0.09, 0.15, 0.85), Color(1, 1, 1, 0.08), 1, 5, 8, 4))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	p.add_child(vb)
	var kl := Label.new()
	kl.text = k
	kl.add_theme_font_override("font", HudKit.lbl())
	kl.add_theme_font_size_override("font_size", 10)
	kl.add_theme_color_override("font_color", GtUI.MUTED)
	vb.add_child(kl)
	var vl := Label.new()
	vl.text = val
	vl.add_theme_font_override("font", HudKit.bold())
	vl.add_theme_font_size_override("font_size", 13)
	vl.add_theme_color_override("font_color", col)
	vb.add_child(vl)
	return p


func _build_challenges(profile: Dictionary) -> void:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(grid)

	var claims: Dictionary = profile.get("claims", {})
	var date := Time.get_date_dict_from_system()
	var day := int(Time.get_unix_time_from_datetime_dict(date)) / 86400
	var monday := day - posmod(int(date.weekday) + 6, 7)

	for ch in Profile.challenges():
		var period: Variant = {"once": "all", "daily": day, "weekly": monday}.get(str(ch.get("period", "once")), "all")
		var key := "%s:%s" % [str(ch.get("id", "")), str(period)]
		var done := claims.has(key)

		var p := PanelContainer.new()
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p.add_theme_stylebox_override("panel", GtUI.panel_style(
			Color(0.08, 0.15, 0.21, 0.92), 10, GtUI.GOOD if done else GtUI.STEEL_BORDER))
		grid.add_child(p)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 14)
		p.add_child(hb)

		var lv := VBoxContainer.new()
		lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lv.add_theme_constant_override("separation", 4)
		hb.add_child(lv)
		var per_l := Label.new()
		per_l.text = str(ch.get("period", "once")).to_upper() + ("  ·  COMPLETED" if done else "")
		per_l.add_theme_font_override("font", HudKit.lbl())
		per_l.add_theme_font_size_override("font_size", 12)
		per_l.add_theme_color_override("font_color", GtUI.GOOD if done else GtUI.GOLD_BRIGHT)
		lv.add_child(per_l)
		var tl := Label.new()
		tl.text = str(ch.get("title", "Challenge"))
		tl.add_theme_font_override("font", HudKit.num())
		tl.add_theme_font_size_override("font_size", 24)
		tl.add_theme_color_override("font_color", Color.WHITE)
		lv.add_child(tl)

		var rw := Label.new()
		rw.text = "+%d CR%s" % [int(ch.get("coins", 0)), "\n+ BIKE UNLOCK" if ch.has("item") else ""]
		rw.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		rw.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		rw.add_theme_font_override("font", HudKit.num())
		rw.add_theme_font_size_override("font_size", 22)
		rw.add_theme_color_override("font_color", GtUI.GOOD if done else GtUI.GOLD_BRIGHT)
		hb.add_child(rw)
