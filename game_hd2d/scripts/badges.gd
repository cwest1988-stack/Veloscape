extends RefCounted
## Climb badges (owner, 20 Nov 2026: "completion badge for each" of the UK top-100 climbs). Earned the
## first time a climb's SUMMIT gate is crossed; never lost. Kept in user://badges.json:
##   {climb_id: {"name", "region", "first": unix time, "best": s, "last": s, "attempts": n}}
## Use with preload (no class_name). badge_texture() draws a badge in code (a shield in the region's
## colour with the climb's number; grey and hollow until earned).

const PATH := "user://badges.json"
const REGION_COLOURS := {
	"South West": Color("2e9e5b"), "South East & London": Color("3b7dd8"), "Midlands": Color("c0392b"),
	"Peak District": Color("8e5a2b"), "North West & Lake District": Color("1f8a8a"), "Yorkshire": Color("6c4cc2"),
	"North East": Color("d35400"), "Wales": Color("c8102e"), "Scotland": Color("1d5aa8"),
	"Northern Ireland": Color("2f7d32"),
}

static func load_all() -> Dictionary:
	if not FileAccess.file_exists(PATH):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return d if typeof(d) == TYPE_DICTIONARY else {}

static func has(id: String) -> bool:
	return load_all().has(id)

## Record a finished climb. Returns true when this earns the badge (the first time).
static func award(id: String, name: String, region: String, time_s: float) -> bool:
	var all := load_all()
	var first := not all.has(id)
	var e: Dictionary = all.get(id, {"name": name, "region": region, "first": Time.get_unix_time_from_system(),
		"best": time_s, "attempts": 0})
	e["attempts"] = int(e.get("attempts", 0)) + 1
	e["last"] = time_s
	e["best"] = minf(float(e.get("best", time_s)), time_s)
	all[id] = e
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(all, " "))
	return first

## Take a climb's badge away again (owner, 21 Nov 2026: clear a completed climb by hand, e.g. one earned
## on a test ride). Its times and ride count go with it; the climb's segment records (ghosts) stay in its
## world's segments.json. The next ride to the summit earns the badge again.
static func clear(id: String) -> void:
	var all := load_all()
	if not all.has(id):
		return
	all.erase(id)
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(all, " "))

static func colour(region: String) -> Color:
	return REGION_COLOURS.get(region, Color("b07d2b"))

static var _tex_cache := {}

## A badge picture: shield in the region colour, a gold rim and a mountain; grey outline if not earned.
static func badge_texture(region: String, earned: bool, px := 64) -> ImageTexture:
	var key := "%s|%s|%d" % [region, earned, px]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var body := colour(region) if earned else Color(0.3, 0.33, 0.37, 0.55)
	var rim := Color("f2c14e") if earned else Color(0.55, 0.58, 0.62, 0.8)
	var snow := Color(1, 1, 1, 0.95) if earned else Color(0.7, 0.72, 0.75, 0.5)
	var dark := body.darkened(0.35)
	for y in px:
		for x in px:
			var u := (x + 0.5) / px * 2.0 - 1.0          # -1..1
			var v := (y + 0.5) / px                      # 0 top .. 1 bottom
			# shield: straight sides to 55% down, then curving to a point
			var hw := 0.86 if v < 0.55 else 0.86 * sqrt(maxf(0.0, 1.0 - pow((v - 0.55) / 0.45, 2.0)))
			if v < 0.06 or v > 0.995 or absf(u) > hw:
				continue
			var edge := minf(hw - absf(u), minf(v - 0.06, (0.995 - v) * 1.4))
			var c := body
			if edge < 0.09:
				c = rim
			else:
				# a mountain with a snowy top, and a darker band low down
				var peak := 0.32 + absf(u) * 0.95
				if v > peak:
					c = dark
					if v < peak + 0.1 and absf(u) < 0.22:
						c = snow
				if not earned and edge >= 0.09:
					c.a = 0.35
			img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[key] = tex
	return tex
