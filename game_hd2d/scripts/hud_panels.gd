class_name HudPanels
extends RefCounted
## The panels of the in-ride HUD. Each is a HudKit.Box that draws itself from plain values handed
## to it by hud.gd (which reads them from RideState). Numbers are reference px (1600x900 frame)
## multiplied by HudKit.K; text positions are baselines.

const K := HudKit.K


## Top left (owner, 8 Dec 2026, race-day TV style): the speed big, then distance / climbed / ride time in a
## row, the lap in an accent chip, and an orange / white / blue stripe along the bottom. Columns only ever
## get wider during a ride, so nothing twitches as the digits change.
class Strip extends HudKit.Box:
	const W := 280.0
	const H := 110.0
	const SPEED_PX := 52.0
	const VAL_PX := 21.0
	var speed := "0.0"
	var unit := "km/h"
	var lap := ""                # "LAP 2", "LAP 1 · OUT"; "" on routes that don't go round
	var cells: Array = []        # [[label, value, small, unit], ...]: distance, climbed, ride time
	var _cw: Array = []

	## [speed, unit, lap, cells] from hud.gd once a second.
	func set_stats(v: Array) -> void:
		speed = str(v[0])
		unit = str(v[1])
		lap = str(v[2])
		cells = v[3]
		if _cw.size() != cells.size():
			_cw.resize(cells.size())
			_cw.fill(0.0)
		var row := 32.0 * K
		for i in cells.size():
			var c: Array = cells[i]
			_cw[i] = maxf(float(_cw[i]), ceilf(maxf(HudKit.tw(HudKit.lbl(), str(c[0]), 9.5), _cell_w(c))) + 16.0 * K)
			row += float(_cw[i])
		var top := 18.0 * K + HudKit.tw(HudKit.num(), speed, SPEED_PX) + 6.0 * K + HudKit.tw(HudKit.bold(), unit, 15) \
			+ 24.0 * K + _chip_w()
		var w := ceilf(maxf(W * K, maxf(row, top)))
		if absf(w - size.x) > 0.5 or absf(size.y - H * K) > 0.5:
			size = Vector2(w, H * K)
		queue_redraw()

	func reset_widths() -> void:
		_cw.fill(0.0)

	func _cell_w(c: Array) -> float:
		var w := HudKit.tw(HudKit.num(), str(c[1]), VAL_PX)
		if str(c[2]) != "":
			w += HudKit.tw(HudKit.num(), str(c[2]), 14)
		if str(c[3]) != "":
			w += 3.0 * K + HudKit.tw(HudKit.bold(), str(c[3]), 11)
		return w

	func _chip_w() -> float:
		return HudKit.tw(HudKit.bold(), lap, 11) + 14.0 * K if lap != "" else 0.0

	func _draw() -> void:
		var acc := HudKit.accent()
		var x0 := 18.0 * K
		# Speed.
		var y := 59.0 * K
		var o := sk(y - 18.0 * K)
		var sw := HudKit.text(self, HudKit.num(), x0 + o, y, speed, SPEED_PX, Color.WHITE)
		HudKit.text(self, HudKit.bold(), x0 + o + sw + 6.0 * K, y, unit, 15, acc)
		# Lap chip, top right.
		if lap != "":
			var cw := _chip_w()
			var cy := 13.0 * K
			var r := Rect2(size.x - 14.0 * K - cw + sk(cy + 9.0 * K), cy, cw, 18.0 * K)
			draw_rect(r, acc)
			HudKit.text_c(self, HudKit.bold(), r.get_center().x, cy + 13.5 * K, lap, 11, Color.WHITE)
		# Distance / climbed / ride time.
		var x := x0
		var yl := 80.0 * K
		var yv := 101.0 * K
		for i in cells.size():
			var c: Array = cells[i]
			HudKit.text(self, HudKit.lbl(), x + sk(yl - 4.0 * K), yl, str(c[0]), 9.5, HudKit.LABEL)
			var vx := x + sk(yv - 8.0 * K)
			vx += HudKit.text(self, HudKit.num(), vx, yv, str(c[1]), VAL_PX, Color.WHITE)
			if str(c[2]) != "":
				vx += HudKit.text(self, HudKit.num(), vx, yv, str(c[2]), 14, acc)
			if str(c[3]) != "":
				HudKit.text(self, HudKit.bold(), vx + 3.0 * K, yv, str(c[3]), 11, acc)
			x += float(_cw[i])
		# The stripe along the bottom: orange, white, blue.
		var hb := 3.5 * K
		var cols := [acc, Color(1, 1, 1, 0.92), HudKit.BLUE]
		var cuts := [0.0, 0.36, 0.64, 1.0]
		var e := HudKit.EDGE_W * K
		var ya := size.y - hb
		for i in 3:
			var xa := lerpf(e, size.x, float(cuts[i]))
			var xb := lerpf(e, size.x, float(cuts[i + 1]))
			draw_colored_polygon(PackedVector2Array([Vector2(xa + sk(ya), ya), Vector2(xb + sk(ya), ya),
				Vector2(xb + sk(size.y), size.y), Vector2(xa + sk(size.y), size.y)]), cols[i])


## Top left: the race card. The climb or saved segment you're on, and under it the race against
## your past rides: one row per ghost (its date, its finishing time, and how far you are behind
## it in red or ahead of it in green) with your own row in among them, front of the road at the
## top. With no past rides it's just the top part. After the finish it shows the result.
class ClimbCard extends HudKit.Box:
	const W := 290.0
	const H := 158.0             # without race rows
	const ROW := 22.0
	var info = null              # RideState.current_climb

	## Height in reference px for this card's contents.
	static func height_for(card) -> float:
		var n: int = (card.get("rows", []) as Array).size() if card != null else 0
		return H + ((8.0 + n * ROW) if n > 0 else 0.0)

	func _draw() -> void:
		if info == null:
			return
		var X0 := 18.0 * K
		var X1 := size.x - 16.0 * K
		var rows: Array = info.get("rows", [])
		var done: bool = info.get("finished", false)
		# Every line moves along with the card's slant (sk).
		var o := sk(31.0 * K)
		var x0 := X0 + o
		var x1 := X1 + o
		HudKit.text(self, HudKit.lbl(), x0, 35.0 * K, "SEGMENT" if str(info["kind"]) == "segment" else "CLIMB", 11, HudKit.LABEL)
		if not rows.is_empty():
			# Where you are in the race.
			var place := int(info.get("position", 1))
			HudKit.num_unit_r(self, x1, 35.0 * K, _ordinal(place), 26, "OF %d" % int(info.get("field", rows.size())),
				HudKit.accent() if place == 1 else Color.WHITE)
		elif not info.get("timed", true):
			HudKit.text_r(self, HudKit.lbl(), x1, 35.0 * K, "NOT TIMED", 11, HudKit.LABEL)
		else:
			HudKit.text_r(self, HudKit.lbl(), x1, 35.0 * K, "FIRST TIME SET" if done else "FIRST RIDE", 11, HudKit.LABEL)
		o = sk(58.0 * K)
		HudKit.text(self, HudKit.num(), X0 + o, 67.0 * K, HudKit.fit(HudKit.num(), str(info["name"]), 26, X1 - X0), 26, Color.WHITE)
		var meta := "%s · %.1f%% AVG" % [HudKit.dist_text(float(info["length"])).to_upper(), float(info["avg_grade"]) * 100.0]
		HudKit.text(self, HudKit.lbl(), X0 + sk(80.0 * K), 84.0 * K, meta, 11, HudKit.LABEL)
		var p := clampf(float(info["progress"]), 0.0, 1.0)
		o = sk(106.0 * K)
		x0 = X0 + o
		x1 = X1 + o
		if done:
			HudKit.num_unit(self, x0, 115.0 * K, _race_time(float(info["time"]), true), 26, "FINISHED")
		else:
			HudKit.num_unit(self, x0, 115.0 * K, "%.2f" % HudKit.dist(float(info["remaining_dist"])), 26, HudKit.dist_unit().to_upper() + " TO GO")
			HudKit.text_r(self, HudKit.lbl(), x1, 115.0 * K, "%d%%" % int(round(p * 100.0)), 11, HudKit.LABEL)
		o = sk(135.0 * K)
		HudKit.bar(self, Rect2(X0 + o, 128.0 * K, X1 - X0, 14.0 * K), p, HudKit.accent())
		# The race: you and the ghosts, in road order.
		var y := 150.0 * K
		for r in rows:
			var you: bool = r.get("you", false)
			var base := y + 16.0 * K
			o = sk(y + ROW * K * 0.5)
			x0 = X0 + o
			x1 = X1 + o
			if you:
				HudKit.rbox(self, Rect2(x0 - 8.0 * K, y, x1 - x0 + 16.0 * K, (ROW - 1.0) * K), Color(HudKit.accent(), 0.24), 0.0)
			HudKit.text(self, HudKit.num(), x0, base, str(int(r["pos"])), 18, HudKit.accent() if you else Color.WHITE)
			if you:
				HudKit.text(self, HudKit.bold(), x0 + 22.0 * K, base - 1.0 * K, "YOU", 12, Color.WHITE)
				HudKit.text_r(self, HudKit.num(), x1, base, _race_time(float(r["time"]), done), 18, Color.WHITE)
			else:
				var gap := float(r["gap"])
				var gw := HudKit.text_r(self, HudKit.num(), x1, base, HudKit.gap_text(gap), 18, HudKit.RED if gap > 0.0 else HudKit.GREEN)
				var tw := HudKit.text_r(self, HudKit.txt(), x1 - maxf(gw, 44.0 * K) - 10.0 * K, base - 1.0 * K, _race_time(float(r["time"]), false), 11, HudKit.LABEL)
				var room := x1 - x0 - 22.0 * K - maxf(gw, 44.0 * K) - 10.0 * K - tw - 8.0 * K
				HudKit.text(self, HudKit.txt(), x0 + 22.0 * K, base - 1.0 * K, HudKit.fit(HudKit.txt(), str(r["label"]), 12, room), 12, Color.WHITE)
			y += ROW * K

	static func _ordinal(n: int) -> String:
		if n % 100 >= 11 and n % 100 <= 13:
			return "%dTH" % n
		return "%d%s" % [n, ["TH", "ST", "ND", "RD", "TH", "TH", "TH", "TH", "TH", "TH"][n % 10]]

	## m:ss, with tenths for a finishing time.
	static func _race_time(sec: float, tenths: bool) -> String:
		var s := maxf(sec, 0.0)
		if tenths:
			return "%d:%04.1f" % [int(s / 60.0), s - int(s / 60.0) * 60.0]
		return "%d:%02d" % [int(s) / 60, int(s) % 60]


## The rider box beside the rider: power, HR and cadence on a slanted glass card, an accent tag along its top
## ("YOU" and the power zone) and a power bar along the bottom.
## Cadence (owner, 8 Dec 2026: "add cadence onto the hub next to HR, compact, so the box doesnt get bigger"): the right
## part is split into HR and RPM columns with slightly smaller numbers (SIDE_PX); power keeps COL_P of the width.
## TV style (owner, 8 Dec 2026: "C but more transparent", then "make ride HUD smaller"): 214 x 76 (was 248 x 88).
class RiderBox extends HudKit.Box:
	const W := 214.0
	const H := 76.0
	const COL_P := 0.40          # power's share of the width; HR and cadence get half the rest each
	const POWER_PX := 32.0
	const SIDE_PX := 28.0        # HR and cadence number size
	const BAR_MAX := 1.5         # a full bar is 150% of FTP
	const TAG_H := 14.0
	const HDR_COL := Color(0.80, 0.84, 0.88, 0.85)
	const ZONE_NAMES := ["RECOVERY", "ENDURANCE", "TEMPO", "THRESHOLD", "VO2 MAX", "ANAEROBIC"]
	# The power bar's colours from empty to full (150% FTP): green, yellow, the accent, red.
	const BAR_STOPS := [[0.0, Color("34c77b")], [0.45, Color("a8d94a")], [0.62, Color("ffd23f")], [0.80, Color("ff8a1f")], [1.0, Color("ff4428")]]
	var power = null
	var wkg = null
	var zone := 0
	var hr = null
	var cadence = null
	var _fill := 0.0
	var _from := 0.0
	var _to := 0.0
	var _t := 1.0
	var _bw := W * HudKit.K

	func _init() -> void:
		super()
		size = Vector2(_bw, H * K)
		set_process(false)

	func reset() -> void:
		_fill = 0.0
		_from = 0.0
		_to = 0.0
		_bw = W * K
		set_values(null, null, 0, null, null, 250.0)

	## New values (once a second). The bottom bar eases to its new width over 0.8 s.
	func set_values(p, wk, z: int, h, c, ftp: float) -> void:
		power = p
		wkg = wk
		zone = z
		hr = h
		cadence = c
		_from = _fill
		_to = clampf(float(p) / maxf(ftp * BAR_MAX, 1.0), 0.0, 1.0) if p != null else 0.0
		_t = 0.0
		var pw := HudKit.num_unit_w(str(p) if p != null else "--", POWER_PX, "W", 12.0)
		var sw := maxf(HudKit.tw(HudKit.num(), str(h) if h != null else "--", SIDE_PX),
			HudKit.tw(HudKit.num(), str(c) if c != null else "--", SIDE_PX))
		var need_w := maxf(W * K, maxf((pw + 24.0 * K) / COL_P, (sw + 18.0 * K) / ((1.0 - COL_P) * 0.5)))
		if absf(need_w - size.x) > 0.5 or absf(size.y - H * K) > 0.5:
			_bw = need_w
			size = Vector2(_bw, H * K)
		set_process(true)
		queue_redraw()

	func _process(dt: float) -> void:
		_t = minf(_t + dt / 0.8, 1.0)
		_fill = lerpf(_from, _to, 1.0 - pow(1.0 - _t, 3.0))
		queue_redraw()
		if _t >= 1.0:
			set_process(false)

	func _draw_heart(cx: float, cy: float, r: float, col: Color) -> void:
		var pts := PackedVector2Array([
			Vector2(cx, cy + r * 0.85),
			Vector2(cx - r * 0.95, cy - r * 0.05),
			Vector2(cx - r * 0.95, cy - r * 0.55),
			Vector2(cx - r * 0.50, cy - r * 0.82),
			Vector2(cx, cy - r * 0.42),
			Vector2(cx + r * 0.50, cy - r * 0.82),
			Vector2(cx + r * 0.95, cy - r * 0.55),
			Vector2(cx + r * 0.95, cy - r * 0.05),
			Vector2(cx, cy + r * 0.85),
		])
		draw_polyline(pts, col, 1.35 * K, true)

	## A circular arrow (turning clockwise, gap at the top): the cadence column's icon. A chainring-and-crank
	## drawing was tried first and read as a magnifying glass at this size.
	func _draw_turns(cx: float, cy: float, r: float, col: Color) -> void:
		var c := Vector2(cx, cy)
		var a0 := -0.9
		var a1 := a0 + 4.6
		draw_arc(c, r, a0, a1, 20, col, 1.4 * K, true)
		var n := Vector2(cos(a1), sin(a1))
		var t := Vector2(-sin(a1), cos(a1))       # the way the arc runs at its end
		var e := c + n * r
		var hs := 2.7 * K
		draw_colored_polygon(PackedVector2Array([e + t * hs, e - t * hs * 0.35 + n * hs * 0.95,
			e - t * hs * 0.35 - n * hs * 0.95]), col)

	## A lightning bolt: the power column's icon.
	func _draw_bolt(cx: float, cy: float, r: float, col: Color) -> void:
		var pts := PackedVector2Array([Vector2(cx + r * 0.25, cy - r), Vector2(cx - r * 0.55, cy + r * 0.12),
			Vector2(cx - r * 0.02, cy + r * 0.12), Vector2(cx - r * 0.25, cy + r), Vector2(cx + r * 0.55, cy - r * 0.12),
			Vector2(cx + r * 0.02, cy - r * 0.12)])
		draw_colored_polygon(pts, col)

	## A band across the card between heights y0 and y1, from x0 to x1 (before the slant), following the slant.
	func _band(x0: float, x1: float, y0: float, y1: float) -> PackedVector2Array:
		return PackedVector2Array([Vector2(x0 + sk(y0), y0), Vector2(x1 + sk(y0), y0), Vector2(x1 + sk(y1), y1), Vector2(x0 + sk(y1), y1)])

	func _bar_col(f: float) -> Color:
		for i in range(1, BAR_STOPS.size()):
			if f <= float(BAR_STOPS[i][0]):
				var a: Array = BAR_STOPS[i - 1]
				var b: Array = BAR_STOPS[i]
				return (a[1] as Color).lerp(b[1], (f - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-4))
		return BAR_STOPS[-1][1]

	func _draw() -> void:
		var acc := HudKit.accent()
		# The tag along the top: YOU and the power zone.
		var tag := "YOU"
		if power != null and zone >= 1 and zone <= 6:
			tag += "  ·  Z%d %s" % [zone, ZONE_NAMES[zone - 1]]
		var tag_w := maxf(size.x * 0.62, HudKit.tw(HudKit.bold(), tag, 9) + 26.0 * K)
		draw_colored_polygon(_band(0.0, minf(tag_w, size.x), 0.0, TAG_H * K), acc)
		HudKit.text(self, HudKit.bold(), 14.0 * K + sk(7.0 * K), 10.5 * K, tag, 9, Color.WHITE)

		# Columns: power | HR | cadence.
		var x1 := size.x * COL_P
		var x2 := x1 + (size.x - x1) * 0.5
		var div_col := Color(1, 1, 1, 0.14)
		for xd in [x1, x2]:
			draw_line(Vector2(xd + sk(24.0 * K), 24.0 * K), Vector2(xd + sk(62.0 * K), 62.0 * K), div_col, 1.0 * K)
		var yh := 30.0 * K           # header baseline
		var yn := 60.0 * K           # number baseline
		var oh := sk(yh - 4.0 * K)
		var on := sk(yn - 10.0 * K)
		var icon_w := 11.0 * K
		var num_col := Color(0.97, 0.97, 0.96)

		var lc := (HudKit.EDGE_W * K + x1) * 0.5
		var plw := HudKit.tw(HudKit.lbl(), "POWER", 9)
		var hx := lc - (icon_w + 2.0 * K + plw) * 0.5 + oh
		_draw_bolt(hx + 4.5 * K, yh - 4.0 * K, 5.0 * K, acc)
		HudKit.text(self, HudKit.lbl(), hx + icon_w + 2.0 * K, yh, "POWER", 9, HDR_COL)
		var p_str := str(power) if power != null else "--"
		var pw := HudKit.num_unit_w(p_str, POWER_PX, "W", 12.0)
		var px := lc - pw * 0.5 + on
		var p_num_w := HudKit.text(self, HudKit.num(), px, yn, p_str, POWER_PX, acc)
		HudKit.text(self, HudKit.lbl(), px + p_num_w + 4.0 * K, yn, "W", 12.0, Color(acc, 0.85))

		var hc := (x1 + x2) * 0.5
		var hlw := HudKit.tw(HudKit.lbl(), "HR", 9)
		hx = hc - (icon_w + 2.0 * K + hlw) * 0.5 + oh
		_draw_heart(hx + 5.0 * K, yh - 4.0 * K, 4.6 * K, acc)
		HudKit.text(self, HudKit.lbl(), hx + icon_w + 2.0 * K, yh, "HR", 9, HDR_COL)
		HudKit.text_c(self, HudKit.num(), hc + on, yn, str(hr) if hr != null else "--", SIDE_PX, num_col)

		var cc := (x2 + size.x) * 0.5
		var clw := HudKit.tw(HudKit.lbl(), "RPM", 9)
		hx = cc - (icon_w + 2.0 * K + clw) * 0.5 + oh
		_draw_turns(hx + 5.0 * K, yh - 4.5 * K, 4.0 * K, HudKit.MINT)
		HudKit.text(self, HudKit.lbl(), hx + icon_w + 2.0 * K, yh, "RPM", 9, HDR_COL)
		HudKit.text_c(self, HudKit.num(), cc + on, yn, str(int(round(float(cadence)))) if cadence != null else "--",
			SIDE_PX, num_col)

		# The power bar: track, a fill coloured from green to red as it grows, a tick at FTP.
		var by0 := size.y - 9.0 * K
		var by1 := size.y - 5.0 * K
		var bx0 := HudKit.EDGE_W * K + 7.0 * K
		var bx1 := size.x - 9.0 * K
		draw_colored_polygon(_band(bx0, bx1, by0, by1), Color(1, 1, 1, 0.14))
		var f := clampf(_fill, 0.0, 1.0)
		if f > 0.002:
			var n := 16
			for i in n:
				var fa := float(i) / n
				var fb := float(i + 1) / n
				if fa >= f:
					break
				fb = minf(fb, f)
				var q := _band(lerpf(bx0, bx1, fa), lerpf(bx0, bx1, fb), by0, by1)
				var ca := _bar_col(fa)
				var cb := _bar_col(fb)
				draw_primitive(q, PackedColorArray([ca, cb, cb, ca]), PackedVector2Array())
		var xt := lerpf(bx0, bx1, 1.0 / BAR_MAX)
		draw_line(Vector2(xt + sk(by0 - 2.0 * K), by0 - 2.0 * K), Vector2(xt + sk(by1 + 1.0 * K), by1 + 1.0 * K), Color(1, 1, 1, 0.85), 1.5 * K)


## The route map: faded line, ridden part in the accent colour, start dot, position marker.
## Drawn over the world's satellite image when it has one (UIWidgets.MiniMap loads it).
## Zoom: `zoom_m` is how many metres the map is across. 0 fits the whole route; anything else
## follows the rider, who stays in the middle with an arrow for the way they're heading. Always
## north up. Changes of zoom are eased, and a scale bar shows the distance.
class MapView extends UIWidgets.MiniMap:
	const ZOOMS := [0.0, 4000.0, 2000.0, 1000.0, 500.0]
	const ZOOM_NAMES := ["Whole route", "4 km", "2 km", "1 km", "500 m"]
	var pos_s := 0.0
	var zoom_m := 0.0
	var slant_px := 0.0               # the panel's slant: the map's bottom edge starts this far left of its top
	var _ss := PackedFloat32Array()   # route distance of each point in _pts
	var _c := Vector2.ZERO            # the view: the world x/z shown at the middle of the map...
	var _sc := 0.0                    # ...and canvas px per metre; both ease towards the zoom level
	var _snap := true
	# Street map (tools/make_street_map.py: streetmap.json + levels + detail tiles). Drawn instead of
	# the satellite image when the world has one, unless the game runs with --map-satellite.
	var _st_levels: Array = []        # [{tex, rect (world x/z), mpp}], finest first
	var _st_tiles := {}               # Vector2i -> true for every tile the world has
	var _st_tex := {}                 # Vector2i -> Texture2D (loaded tiles)
	var _st_wait := {}                # Vector2i -> true while a worker reads it
	var _st_done := {}                # filled by the workers: Vector2i -> Image
	var _st_mutex := Mutex.new()
	var _st_dir := ""
	var _st_t0 := Vector2.ZERO        # tile grid origin (world x/z), tile size (m), tile mpp
	var _st_size := 1024.0
	var _st_mpp := 1.0
	var _st_credit := ""
	## Street maps already read, by world folder: a journey reads the next section's on its worker thread
	## (journey.gd), so the map doesn't stall the ride decoding a 4096 px picture at the cut.
	static var street_cache := {}

	# A journey (journey.gd): the line is the WHOLE journey, so the ridden part, the start dot and the whole-route view
	# carry on across the hidden cuts; under the section's own street map lies the journey's overview picture.
	var _jov: WorldData = null        # Journey.make_overview (journey plane x / z, journey distance), or null
	var _jmap := {}                   # its picture (build_journey.journey_map): {tex, rect (journey plane x / z)}
	var _joff := Vector2.ZERO         # the section being ridden: its offset in the journey's plane
	var _keep_view := false           # set_world after a cut: the view was moved with the scene (shift_view), no snap

	func set_world(w: WorldData) -> void:
		super(w)
		_load_street(w)
		_ss.clear()
		var step := maxi(1, w.route_n / 600)
		for i in range(0, w.route_n, step):
			_ss.append(w.route[i * WorldData.ROUTE_STRIDE + 7])
		if _jov != null and w.j_count > 0 and w.dir.get_base_dir() == str(_jov.get_meta("jdir", "")):
			_journey_line()
		_snap = not _keep_view
		_keep_view = false

	## A journey's whole route and its overview picture (null: an ordinary route). main calls it after set_world.
	func set_journey(ov: WorldData) -> void:
		_jov = ov
		_jmap = {}
		if ov == null:
			return
		var mm = ov.get_meta("map", {})
		if typeof(mm) == TYPE_DICTIONARY and not (mm as Dictionary).is_empty():
			var img := Image.new()
			if img.load_png_from_buffer(FileAccess.get_file_as_bytes(str(ov.get_meta("jdir", "")).path_join(str(mm.get("file", ""))))) == OK:
				img.generate_mipmaps()
				var x0 := float(mm["x0"])
				var z0 := float(mm["z0"])
				_jmap = {"tex": ImageTexture.create_from_image(img), "rect": Rect2(x0, z0, float(mm["x1"]) - x0, float(mm["z1"]) - z0)}
		if world != null and world.j_count > 0:
			_journey_line()
		_snap = true

	## The whole journey as this section's line: its points moved into the section's frame and their distances given
	## in the section's route distance (journey distance - journey_d(0)), so the drawing code needs no change.
	func _journey_line() -> void:
		var st := WorldData.ROUTE_STRIDE
		var shift := world.journey_d(0.0)
		_joff = world.j_offset
		_pts.clear()
		_ss.clear()
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for i in _jov.route_n:
			var p := Vector2(_jov.route[i * st], _jov.route[i * st + 2]) - _joff
			_pts.append(p)
			_ss.append(_jov.route[i * st + 7] - shift)
			mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.y))
			mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.y))
		_bounds = Rect2(mn, mx - mn)

	## The scene moved by d (a journey's cut): the view moves with it, so the map doesn't jump.
	func shift_view(d: Vector2) -> void:
		_c += d
		_keep_view = true

	## Jump straight to the zoom level next time (new ride), instead of easing to it.
	func snap() -> void:
		_snap = true

	## (any thread) A world's street map, ready to draw: {meta (streetmap.json), levels: [{tex, rect (world x/z), mpp}]
	## finest first}, or {} when it has none.
	static func decode_street(dir: String) -> Dictionary:
		var jp := dir.path_join("streetmap.json")
		if not FileAccess.file_exists(jp):
			return {}
		var m = JSON.parse_string(FileAccess.get_file_as_string(jp))
		if typeof(m) != TYPE_DICTIONARY:
			return {}
		var lv: Array = m.get("levels", [])
		if lv.is_empty():
			lv = [m]
		var levels := []
		for l in lv:
			var img := Image.new()
			if img.load_png_from_buffer(FileAccess.get_file_as_bytes(dir.path_join(str(l.get("file", ""))))) != OK:
				continue
			img.generate_mipmaps()
			var x0: float = l["x0"]
			var z0: float = l["z0"]
			var x1: float = l["x1"]
			var z1: float = l["z1"]
			levels.append({"tex": ImageTexture.create_from_image(img), "rect": Rect2(x0, z0, x1 - x0, z1 - z0),
				"mpp": float(l.get("mpp", (x1 - x0) / float(img.get_width())))})
		if levels.is_empty():
			return {}
		levels.sort_custom(func(a, b): return float(a["mpp"]) < float(b["mpp"]))
		return {"meta": m, "levels": levels}

	func _load_street(w: WorldData) -> void:
		_st_levels = []               # a new array: a cached street map's own list is never emptied
		_st_tiles.clear()
		_st_tex.clear()
		_st_wait.clear()
		_st_mutex.lock()
		_st_done = {}                 # a new dictionary: reads still running for the old world land in the old one
		_st_mutex.unlock()
		_st_credit = ""
		if "--map-satellite" in OS.get_cmdline_user_args():
			return
		var d: Dictionary = street_cache[w.dir] if street_cache.has(w.dir) else decode_street(w.dir)
		if d.is_empty():
			return
		_st_levels = d["levels"]
		var m: Dictionary = d["meta"]
		var t = m.get("tiles", {})
		if typeof(t) == TYPE_DICTIONARY and not (t.get("list", []) as Array).is_empty():
			_st_dir = w.dir.path_join(str(t.get("dir", "streetmap")))
			_st_t0 = Vector2(float(t["x0"]), float(t["z0"]))
			_st_size = float(t.get("size_m", 1024.0))
			_st_mpp = float(t.get("mpp", 1.0))
			for ij in t["list"]:
				_st_tiles[Vector2i(int(ij[0]), int(ij[1]))] = true
		_st_credit = str(m.get("attribution", "© OpenStreetMap contributors"))
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

	## Reads one detail tile on a worker thread (no reference to the map itself).
	static func _read_tile(path: String, key: Vector2i, done: Dictionary, mutex: Mutex) -> void:
		var img := Image.new()
		if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) == OK:
			img.generate_mipmaps()
		else:
			img = null
		mutex.lock()
		done[key] = img
		mutex.unlock()

	func _collect_tiles() -> void:
		if _st_wait.is_empty():
			return
		_st_mutex.lock()
		var got := _st_done.duplicate()
		_st_done.clear()
		_st_mutex.unlock()
		for key in got:
			_st_wait.erase(key)
			if got[key] != null:
				_st_tex[key] = ImageTexture.create_from_image(got[key])
			queue_redraw()

	## Physical screen pixels per canvas pixel (the HUD canvas is stretched to the window).
	func _screen_k() -> float:
		var vp := get_viewport()
		if vp == null:
			return 1.0
		return maxf(vp.get_final_transform().x.length(), 0.01)

	func _draw_img(tex: Texture2D, r: Rect2, mod: Color) -> void:
		var a := _m(r.position)
		var dst := Rect2(a, _m(r.end) - a)
		var vis := dst.intersection(Rect2(Vector2.ZERO, size))
		if vis.has_area():
			var tsz := Vector2(tex.get_width(), tex.get_height())
			draw_texture_rect_region(tex, vis, Rect2((vis.position - a) / dst.size * tsz, vis.size / dst.size * tsz), mod)

	## The street map for this view: the level whose pixels are nearest the screen's (never much
	## coarser), detail tiles near the route for the close zooms (the next level under them while
	## they load).
	func _draw_street() -> void:
		var mod := Color(0.96, 0.96, 0.96)
		var smpp := 1.0 / maxf(_sc * _screen_k(), 1e-6)      # metres per physical screen pixel
		var use_tiles := not _st_tiles.is_empty() and smpp < float(_st_levels[0]["mpp"]) * 1.3
		var pick: Dictionary = _st_levels[0]
		if not use_tiles:
			for l in _st_levels:              # coarsest level that isn't enlarged much (finest first)
				if float(l["mpp"]) <= smpp * 1.3:
					pick = l
		_draw_img(pick["tex"], pick["rect"], mod)
		if not use_tiles:
			return
		var w0 := _c - size * 0.5 / _sc
		var w1 := _c + size * 0.5 / _sc
		var i0 := int(floor((w0.x - _st_t0.x) / _st_size)) - 1
		var i1 := int(floor((w1.x - _st_t0.x) / _st_size)) + 1
		var j0 := int(floor((w0.y - _st_t0.y) / _st_size)) - 1
		var j1 := int(floor((w1.y - _st_t0.y) / _st_size)) + 1
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var key := Vector2i(i, j)
				if not _st_tiles.has(key):
					continue
				if _st_tex.has(key):
					_draw_img(_st_tex[key], Rect2(_st_t0 + Vector2(i, j) * _st_size, Vector2(_st_size, _st_size)), mod)
				elif not _st_wait.has(key):
					_st_wait[key] = true
					WorkerThreadPool.add_task(_read_tile.bind(_st_dir.path_join("t_%d_%d.png" % [i, j]), key, _st_done, _st_mutex))

	## Ease the view towards the zoom level. Call every frame before redrawing.
	func advance(dt: float) -> void:
		if world == null or size.x < 4.0:
			return
		_collect_tiles()
		var pad := 16.0 * HudKit.K
		var want_c := _bounds.get_center()
		var want_sc := minf((size.x - slant_px - pad * 2.0) / maxf(_bounds.size.x, 1.0), (size.y - pad * 2.0) / maxf(_bounds.size.y, 1.0))
		if zoom_m > 0.0:
			want_c = Vector2(pos.x, pos.z)
			want_sc = size.x / zoom_m
		if _snap or dt <= 0.0 or _sc <= 0.0:
			_c = want_c
			_sc = want_sc
			_snap = false
			return
		var k := 1.0 - exp(-7.0 * dt)
		_sc = exp(lerpf(log(_sc), log(want_sc), k))     # even-looking zoom
		_c = _c.lerp(want_c, k)

	func _m(p: Vector2) -> Vector2:
		return size * 0.5 + (p - _c) * _sc

	## The route for this view as [points in world x/z, each point's route distance]. The
	## overview keeps about one route sample in twelve; zoomed in, the stretch near the rider is
	## taken at full detail so bends stay round.
	func _view_route() -> Array:
		var n := world.route_n
		if zoom_m <= 0.0 or _sc <= 0.0 or n < 2:
			return [_pts, _ss]
		var st := WorldData.ROUTE_STRIDE
		var spacing := world.length / float(n - 1)
		var reach := size.x / _sc                 # metres: anything nearer than this along the road may be on the map
		var step := maxi(1, int(1.5 / maxf(_sc * spacing, 1e-6)))
		var a := pos_s - reach
		var b := pos_s + reach
		var spans: Array = []                     # [first sample, last sample] to take at full detail, in route order
		if 2.0 * reach >= world.length:
			spans = [[0, n - 1]]
		elif world.closed and a < 0.0:
			spans = [[0, int(b / spacing)], [int((world.length + a) / spacing), n - 1]]
		elif world.closed and b > world.length:
			spans = [[0, int((b - world.length) / spacing)], [int(a / spacing), n - 1]]
		else:
			spans = [[clampi(int(maxf(a, 0.0) / spacing), 0, n - 1), clampi(int(minf(b, world.length) / spacing), 0, n - 1)]]
		var pts := PackedVector2Array()
		var ss := PackedFloat32Array()
		var ci := 0
		for sp in spans:
			var i0: int = sp[0]
			var i1: int = sp[1]
			var s0 := world.route[i0 * st + 7]
			var s1 := world.route[i1 * st + 7]
			while ci < _ss.size() and _ss[ci] < s0:
				pts.append(_pts[ci])
				ss.append(_ss[ci])
				ci += 1
			var i := i0
			while i <= i1:
				pts.append(Vector2(world.route[i * st], world.route[i * st + 2]))
				ss.append(world.route[i * st + 7])
				i += step
			while ci < _ss.size() and _ss[ci] <= s1:
				ci += 1
		while ci < _ss.size():
			pts.append(_pts[ci])
			ss.append(_ss[ci])
			ci += 1
		return [pts, ss]

	func _draw() -> void:
		var k := HudKit.K
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.04))
		if _pts.size() < 2 or world == null:
			return
		if _sc <= 0.0:
			advance(0.0)
		var street := not _st_levels.is_empty() or not _jmap.is_empty()
		if not _jmap.is_empty():
			var jr: Rect2 = _jmap["rect"]
			_draw_img(_jmap["tex"], Rect2(jr.position - _joff, jr.size), Color(0.96, 0.96, 0.96))
		if not _st_levels.is_empty():
			_draw_street()
		elif _sat and not street:
			var a := _m(_sat_rect.position)
			var dst := Rect2(a, _m(_sat_rect.end) - a)
			var vis := dst.intersection(Rect2(Vector2.ZERO, size))
			if vis.has_area():
				var tsz := Vector2(_sat.get_width(), _sat.get_height())
				draw_texture_rect_region(_sat, vis, Rect2((vis.position - a) / dst.size * tsz, vis.size / dst.size * tsz), Color(0.72, 0.72, 0.72))
		var vr := _view_route()
		var wp: PackedVector2Array = vr[0]
		var ws: PackedFloat32Array = vr[1]
		var mapped := PackedVector2Array()
		var ridden := PackedVector2Array()
		for i in wp.size():
			var q := _m(wp[i])
			mapped.append(q)
			if ws[i] <= pos_s:
				ridden.append(q)
		var here := _m(Vector2(pos.x, pos.z))
		ridden.append(here)
		if street:
			draw_polyline(mapped, Color(HudKit.INK, 0.85), 6.0 * k, true)     # the route stands out from the roads
			draw_polyline(mapped, Color(1, 1, 1, 0.95), 3.4 * k, true)
		else:
			if _sat:
				draw_polyline(mapped, Color(HudKit.INK, 0.6), 5.0 * k, true)     # keeps the line readable over the photo
			draw_polyline(mapped, Color(1, 1, 1, 0.6 if _sat else 0.32), 3.0 * k, true)
		if ridden.size() >= 2:
			draw_polyline(ridden, HudKit.accent(), 4.5 * k, true)
		var start := _m(_pts[0])
		draw_circle(start, 6.0 * k, HudKit.INK)
		draw_circle(start, 4.0 * k, Color.WHITE)
		if zoom_m > 0.0:
			# Which way the rider is heading.
			var f: Vector3 = world.pose_at(pos_s)["flat_forward"]
			var dir := Vector2(f.x, f.z).normalized()
			var side := Vector2(-dir.y, dir.x)
			var tri := PackedVector2Array([here + dir * 19.0 * k, here + dir * 7.0 * k + side * 8.0 * k, here + dir * 7.0 * k - side * 8.0 * k])
			draw_colored_polygon(tri, HudKit.INK)
			var c3 := (tri[0] + tri[1] + tri[2]) / 3.0
			draw_colored_polygon(PackedVector2Array([c3 + (tri[0] - c3) * 0.62, c3 + (tri[1] - c3) * 0.62, c3 + (tri[2] - c3) * 0.62]), Color.WHITE)
		draw_circle(here, 9.0 * k, HudKit.INK)
		draw_circle(here, 7.0 * k, Color.WHITE)
		draw_circle(here, 4.8 * k, HudKit.accent())
		_scale_bar()
		var cw := (size.x - slant_px) * 0.56          # the credit stays clear of the scale bar
		if street:
			var credit := _st_credit if _st_credit != "" else "© OpenStreetMap contributors"
			HudKit.text(self, HudKit.txt(), 6.0 * k, size.y - 6.0 * k, HudKit.fit(HudKit.txt(), credit, 8, cw), 8, Color(HudKit.INK, 0.75))
		elif _sat and _sat_credit != "":
			HudKit.text(self, HudKit.txt(), 6.0 * k, size.y - 6.0 * k, HudKit.fit(HudKit.txt(), _sat_credit, 8, cw), 8, Color(1, 1, 1, 0.7))

	## Bottom right: a bar of a round distance (up to a third of the map), with its length.
	func _scale_bar() -> void:
		var k := HudKit.K
		var imp := HudKit.imperial()
		var steps := [0.05, 0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0] if imp else [50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0]
		var unit := 1609.344 if imp else 1.0
		var best := float(steps[0])
		for sv in steps:
			if float(sv) * unit * _sc <= size.x * 0.34:
				best = float(sv)
		var px := best * unit * _sc
		var label := ""
		if imp:
			label = ("%.2f" % best).rstrip("0").rstrip(".") + " mi"
		else:
			label = ("%d m" % int(best)) if best < 1000.0 else ("%d km" % int(best / 1000.0))
		var x1 := size.x - slant_px - 9.0 * k
		var x0 := x1 - px
		var y := size.y - 9.0 * k
		for pass_i in 2:
			var col := HudKit.INK if pass_i == 0 else Color.WHITE
			var w := (4.5 if pass_i == 0 else 2.0) * k
			var e := (1.2 if pass_i == 0 else 0.0) * k
			draw_line(Vector2(x0 - e, y), Vector2(x1 + e, y), col, w)
			draw_line(Vector2(x0, y - 4.0 * k - e), Vector2(x0, y + e), col, w)
			draw_line(Vector2(x1, y - 4.0 * k - e), Vector2(x1, y + e), col, w)
		var font := HudKit.bold()
		var fsz := HudKit.fs(9)
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz).x
		var tp := Vector2(x1 - tw, y - 7.0 * k)
		draw_string_outline(font, tp, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, int(round(3.0 * k)), HudKit.INK)
		draw_string(font, tp, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, Color.WHITE)


## The minimap's click area: a click or tap steps to the next zoom level, the mouse wheel zooms.
class MapTap extends HudKit.Press:
	signal wheel(dir: int)        # +1 = zoom in, -1 = zoom out

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if e.pressed:
				wheel.emit(1 if e.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
			accept_event()
			return
		super(e)


## Top right: the minimap panel with the route's name. Click the map (or scroll over it) to zoom.
## TV style (owner, 8 Dec 2026: "Make the map fit inside angled box"): the map is cut to the card's slant.
class MapPanel extends HudKit.Box:
	const W := 226.0
	const H := 222.0
	const INSET := 12.0          # reference px from the card's (slanted) sides to the map's
	var title := ""
	var view := MapView.new()
	var tap := MapTap.new()
	var _clip := Control.new()
	var _mask := PackedVector2Array()

	func _init() -> void:
		super()
		# The map is clipped to a slanted outline drawn by _clip.
		_clip.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
		_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_clip.draw.connect(_draw_mask)
		add_child(_clip)
		view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_clip.add_child(view)
		add_child(tap)

	func _draw_mask() -> void:
		if _mask.size() == 4:
			_clip.draw_colored_polygon(_mask, Color.WHITE)
			var ring := _mask.duplicate()
			ring.append(_mask[0])
			_clip.draw_polyline(ring, Color.WHITE, 1.0, true)

	func restyle() -> void:
		super()
		var top := 28.0 * K
		var bot := size.y - 10.0 * K
		var ch := bot - top
		var lt := INSET * K + sk(top)        # the map's left side at its top...
		var lb := INSET * K + sk(bot)        # ...and at its bottom (further left)
		var wm := size.x - 2.0 * INSET * K
		var lean := lt - lb
		_clip.position = Vector2(lb, top)
		_clip.size = Vector2(wm + lean, ch)
		_mask = PackedVector2Array([Vector2(lean, 0.0), Vector2(lean + wm, 0.0), Vector2(wm, ch), Vector2(0.0, ch)])
		view.slant_px = lean
		view.position = Vector2.ZERO
		view.size = _clip.size
		tap.position = _clip.position
		tap.size = _clip.size
		_clip.queue_redraw()
		view.queue_redraw()

	func _draw() -> void:
		var y := 20.0 * K
		var o := sk(y - 4.0 * K)
		var w := HudKit.text(self, HudKit.lbl(), 18.0 * K + o, y, "ROUTE", 9.5, HudKit.LABEL)
		var room := size.x - 32.0 * K - w - 10.0 * K
		HudKit.text_r(self, HudKit.bold(), size.x - 14.0 * K + o, y, HudKit.fit(HudKit.bold(), title, 11, room), 11, Color.WHITE)


## Directly under the minimap: the name of the street being ridden (streetnames.json, written by
## tools/make_street_map.py: runs [[s0, s1, "name"]] of route distance). Hidden on unnamed road.
## A new name (or none) only shows once it has held for SETTLE metres, so it doesn't flicker at
## junctions and roundabouts.
class StreetTag extends HudKit.Box:
	const W := 226.0
	const H := 26.0
	const SETTLE := 20.0
	var has_names := false
	var shown := ""
	var _runs: Array = []
	var _pending := ""
	var _pending_s := 0.0
	var _last_s := -1.0
	var _snap := true

	func set_world(w: WorldData) -> void:
		_runs.clear()
		has_names = false
		shown = ""
		_snap = true
		var p := w.dir.path_join("streetnames.json")
		if FileAccess.file_exists(p):
			var m = JSON.parse_string(FileAccess.get_file_as_string(p))
			if typeof(m) == TYPE_DICTIONARY:
				for r in m.get("runs", []):
					_runs.append([float(r[0]), float(r[1]), str(r[2])])
		has_names = not _runs.is_empty()
		visible = false

	func snap() -> void:
		_snap = true

	func name_at(s: float) -> String:
		var lo := 0
		var hi := _runs.size() - 1
		while lo <= hi:                  # runs are in route order
			var mid := (lo + hi) / 2
			var r: Array = _runs[mid]
			if s < float(r[0]):
				hi = mid - 1
			elif s >= float(r[1]):
				lo = mid + 1
			else:
				return str(r[2])
		return ""

	## Every frame with the rider's route distance.
	func update(s: float) -> void:
		if not has_names:
			visible = false
			return
		var raw := name_at(s)
		if _snap or _last_s < 0.0:
			shown = raw
			_pending = raw
			_snap = false
		elif raw == shown:
			_pending = shown
		else:
			if raw != _pending or absf(s - _last_s) > 50.0:     # a new candidate (or a jump: lap line, restart)
				_pending = raw
				_pending_s = s
			if absf(s - _pending_s) >= SETTLE:
				shown = raw
		_last_s = s
		var want := shown != ""
		if visible != want:
			visible = want
		queue_redraw()

	func _init() -> void:
		super()
		# A white tab with the accent edge on its right (TV style).
		bg.fill = Color(0.97, 0.97, 0.96, 0.88)
		bg.edge_side = 1.0
		bg.shadow = 3.0

	func _draw() -> void:
		if shown == "":
			return
		var parts := shown.split(" · ")
		var nm: String = parts[0]
		var ref: String = parts[1] if parts.size() > 1 else ""
		var font := HudKit.bold()
		var room := size.x - 30.0 * K
		var rw := 0.0
		if ref != "":
			rw = font.get_string_size(ref, HORIZONTAL_ALIGNMENT_LEFT, -1, HudKit.fs(11)).x + 14.0 * K
		var y := size.y * 0.5 + 5.0 * K
		if ref != "" and nm != ref:
			# The road number in a small accent chip on the right, like a road sign's.
			var cw := rw - 4.0 * K
			var cr := Rect2(size.x - 14.0 * K - cw, size.y * 0.5 - 8.0 * K, cw, 16.0 * K)
			draw_rect(cr, HudKit.accent())
			HudKit.text(self, font, cr.position.x + 5.0 * K, y - 0.5 * K, ref, 11, Color.WHITE)
			room -= rw
		HudKit.text(self, font, 14.0 * K, y, HudKit.fit(font, nm, 13, room), 13, HudKit.INK)


## Under the minimap: the gradient, big, with a chip saying what kind of road it is (downhill / flat / climb /
## steep), the card's edge bar and a slope wedge in that kind's colour.
class GradientPanel extends HudKit.Box:
	const W := 226.0
	const H := 58.0
	var grade := 0.0             # fraction
	var _kind := ""

	static func kind_of(pct: float) -> String:
		if pct <= -0.5:
			return "DOWNHILL"
		if pct < 0.5:
			return "FLAT"
		return "CLIMB" if pct < 7.0 else "STEEP"

	static func kind_color(kind: String) -> Color:
		match kind:
			"DOWNHILL":
				return HudKit.BLUE
			"FLAT":
				return Color(0.86, 0.89, 0.91)
			"STEEP":
				return HudKit.RED
		return HudKit.accent()

	func restyle() -> void:
		bg.edge = kind_color(_kind) if _kind != "" else HudKit.BLUE
		super()

	func _draw() -> void:
		var pct := grade * 100.0
		if absf(pct) < 0.05:
			pct = 0.0
		var kind := kind_of(pct)
		var col := kind_color(kind)
		if kind != _kind:
			_kind = kind
			bg.edge = col
			bg.fit(size)
		var x0 := 18.0 * K
		var yl := 19.0 * K
		var o := sk(yl - 4.0 * K)
		var lw := HudKit.text(self, HudKit.lbl(), x0 + o, yl, "GRADIENT", 9.5, HudKit.LABEL)
		var cw := HudKit.tw(HudKit.bold(), kind, 9) + 10.0 * K
		var cr := Rect2(x0 + o + lw + 8.0 * K, yl - 10.5 * K, cw, 14.0 * K)
		draw_rect(cr, col)
		HudKit.text_c(self, HudKit.bold(), cr.get_center().x, yl, kind, 9, HudKit.INK if kind == "FLAT" else Color.WHITE)
		var yv := 50.0 * K
		var ov := sk(yv - 13.0 * K)
		var sign_s := "+" if pct > 0.05 else ""
		var vw := HudKit.text(self, HudKit.num(), x0 + ov, yv, sign_s + ("%.1f" % pct).replace("-", "−"), 34, Color.WHITE)
		HudKit.text(self, HudKit.bold(), x0 + ov + vw + 3.0 * K, yv, "%", 14, col)
		# The slope wedge: its high end is the way the road goes up.
		var cx := size.x - 42.0 * K + sk(38.0 * K)
		var by := 46.0 * K
		var hw := 22.0 * K
		var hh := clampf(4.0 + absf(pct) * 1.8, 4.0, 20.0) * K
		var pts: PackedVector2Array
		if kind == "FLAT":
			pts = PackedVector2Array([Vector2(cx - hw, by - 2.0 * K), Vector2(cx + hw, by - 2.0 * K), Vector2(cx + hw, by), Vector2(cx - hw, by)])
		elif pct > 0.0:
			pts = PackedVector2Array([Vector2(cx - hw, by), Vector2(cx + hw, by), Vector2(cx + hw, by - hh)])
		else:
			pts = PackedVector2Array([Vector2(cx - hw, by), Vector2(cx + hw, by), Vector2(cx - hw, by - hh)])
		draw_colored_polygon(pts, col)


## Bottom left: trainer mode big ("SIM 50%"), and a dot per sensor in a row (green connected, amber
## connecting / no control, red lost, grey not set up). The cog opens the settings.
class TrainerPanel extends HudKit.Box:
	const W := 214.0
	const H := 92.0
	const DOT := {"connected": Color("34c77b"), "weak": Color("ffc23a"), "disconnected": HudKit.RED, "off": HudKit.GREY}
	const SHORT := {"Smart trainer": "Trainer", "Power meter": "Power", "HR strap": "HR", "Cadence sensor": "Cadence"}
	var mode := "SIM"
	var mode_val := ""           # "50%", "220 W", ""
	var sensors: Array = []
	var gear := HudKit.IconButton.new()

	func _init() -> void:
		super()
		gear.icon = "gear"
		gear.flat = true
		add_child(gear)

	func restyle() -> void:
		super()
		gear.position = Vector2(size.x - 42.0 * K + sk(19.0 * K), 0.0)
		gear.size = Vector2(38.0, 38.0) * K
		gear._changed()

	func _draw() -> void:
		var x0 := 18.0 * K
		var y := 21.0 * K
		var o := sk(y - 4.0 * K)
		var lw := HudKit.text(self, HudKit.lbl(), x0 + o, y, "TRAINER", 9.5, HudKit.LABEL)
		# What's wrong, when a sensor is connecting or has no control ("No resistance control", "Connecting").
		for sn in sensors:
			var st := str(sn.get("status", ""))
			var det := str(sn.get("detail", ""))
			if (st == "weak" or st == "disconnected") and det != "":
				var room := size.x - 46.0 * K - (x0 + lw + 8.0 * K)
				HudKit.text(self, HudKit.txt(), x0 + o + lw + 8.0 * K, y, HudKit.fit(HudKit.txt(), det, 10, room), 10, DOT[st])
				break
		y = 55.0 * K
		o = sk(y - 11.0 * K)
		var w := HudKit.text(self, HudKit.num(), x0 + o, y, mode, 30, Color.WHITE)
		if mode_val != "":
			HudKit.text(self, HudKit.num(), x0 + o + w + 7.0 * K, y, mode_val, 30, HudKit.accent())
		y = 79.0 * K
		var x := x0 + sk(y - 4.0 * K)
		var x_end := size.x - 8.0 * K + sk(y - 4.0 * K)
		for sn in sensors:
			var st := str(sn.get("status", "off"))
			var nm := str(sn.get("name", ""))
			nm = str(SHORT.get(nm, nm))
			var col: Color = Color.WHITE if st == "connected" else (HudKit.LABEL if st == "off" else DOT.get(st, HudKit.GREY))
			var c := Vector2(x + 4.0 * K, y - 4.0 * K)
			draw_circle(c, 4.4 * K, Color(HudKit.INK, 0.8))
			draw_circle(c, 3.2 * K, DOT.get(st, HudKit.GREY))
			var room := x_end - (x + 11.0 * K)
			if room < 14.0 * K:
				break
			x += 11.0 * K + HudKit.text(self, HudKit.txt(), x + 11.0 * K, y, HudKit.fit(HudKit.txt(), nm, 11, room), 11, col) + 10.0 * K


## Bottom centre: the whole route's elevation, the part you've ridden filled in the accent colour.
## While a segment or climb is being raced it shows just that stretch (set_focus), with lines at
## its start and finish and distances counted from its start, then goes back to the whole route.
## The shape is drawn once per route / size / range; only a clip rectangle and the marker move
## each frame.
class ProfilePanel extends HudKit.Box:
	const H := 92.0
	const CHART_H := 44.0        # the plot itself; distance labels sit under it
	var world: WorldData
	var pos_s := 0.0
	var window_m := 0.0          # 0 = whole route, else metres shown (P key)
	var next_text := ""
	var focus_s0 := -1.0         # the stretch being raced (route metres), or -1
	var focus_s1 := -1.0
	var focus_name := ""
	var _pts := PackedVector2Array()   # the outline, in chart px
	var _cols := PackedColorArray()    # each column's colour by how steep it is
	var _s0 := 0.0
	var _s1 := 1.0
	var _lo := 0.0
	var _span := 1.0
	var _key := ""
	var _area := Control.new()
	var _clip := Control.new()
	var _ridden := Control.new()
	var _line := Control.new()
	var _cursor := Control.new()
	var tap := HudKit.Press.new()      # a click anywhere on it (the HUD: next 5 km / whole route)

	func _init() -> void:
		super()
		tap.mouse_filter = Control.MOUSE_FILTER_PASS    # (the wheel still zooms the camera through it)
		_clip.clip_contents = true
		for c in [_area, _clip, _line, _cursor]:
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(c)
		_ridden.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_clip.add_child(_ridden)
		bg.edge = Color(1.0, 1.0, 1.0, 0.92)
		_area.draw.connect(func(): _fill(_area, Color(1.0, 1.0, 1.0, 0.10), _cols))
		_ridden.draw.connect(func(): _fill(_ridden, Color(0.0, 0.01, 0.03, 0.45)))     # the part ridden, shaded
		_line.draw.connect(_draw_line)
		_cursor.draw.connect(_draw_cursor)
		add_child(tap)

	func _chart() -> Rect2:
		return Rect2(16.0 * K, 27.0 * K, size.x - 32.0 * K, (CHART_H + 18.0) * K)

	## The fill colour for a gradient (fraction): blue downhill, green flat, then yellow, orange, red.
	static func grade_color(g: float) -> Color:
		if g < -0.015:
			return Color("3b7bff")
		if g < 0.02:
			return Color("34c77b")
		if g < 0.04:
			return Color("ffd23f")
		if g < 0.07:
			return Color("ff8a1f")
		return Color("ff4428")

	func restyle() -> void:
		super()
		tap.position = Vector2.ZERO
		tap.size = size
		_key = ""
		refresh()

	## Show only the stretch from s0 to s1 (a segment or climb being raced); s1 <= s0 = whole route.
	func set_focus(s0: float, s1: float, seg_name: String) -> void:
		focus_s0 = s0
		focus_s1 = s1
		focus_name = seg_name

	func focused() -> bool:
		return focus_s1 > focus_s0 and focus_s0 >= 0.0

	func _y(e: float) -> float:
		return (4.0 + (1.0 - (e - _lo) / _span) * (CHART_H - 4.0)) * K

	func _x(s: float) -> float:
		return (s - _s0) / maxf(_s1 - _s0, 1.0) * _chart().size.x

	## Call every frame: rebuilds the shape only when the route, size or window changed.
	func refresh() -> void:
		var r := _chart()
		for c in [_area, _clip, _line, _cursor]:
			(c as Control).position = r.position
			(c as Control).size = r.size
		_ridden.position = Vector2.ZERO
		_ridden.size = r.size
		if world == null or r.size.x < 8.0:
			return
		var s0 := 0.0
		var s1 := world.length
		var quant := 1.0
		if focused():
			# The raced stretch, with a little road either side of its start and finish lines.
			var pad := maxf((focus_s1 - focus_s0) * 0.04, 10.0)
			s0 = maxf(0.0, focus_s0 - pad)
			s1 = minf(world.length, focus_s1 + pad)
		elif window_m > 0.0:
			s0 = maxf(0.0, pos_s - window_m * 0.15)
			s1 = minf(world.length, s0 + window_m)
			quant = 20.0
		var key := "%s|%d|%d|%d|%s" % [world.dir, int(r.size.x), int(s0 / quant), int(s1 / quant), focus_name if focused() else ""]
		if key != _key:
			_key = key
			_s0 = s0
			_s1 = s1
			var n := maxi(int(r.size.x / (2.0 * K)), 8)
			var lo := INF
			var hi := -INF
			var es := PackedFloat32Array()
			for i in n + 1:
				var e := world.elevation_at(lerpf(s0, s1, float(i) / n))
				es.append(e)
				lo = minf(lo, e)
				hi = maxf(hi, e)
			# At least 20 m of height on the scale; a flatter stretch sits in the middle of it.
			_span = maxf(hi - lo, 20.0)
			_lo = lo if hi - lo >= 20.0 else (lo + hi) * 0.5 - 10.0
			_pts.clear()
			for i in n + 1:
				_pts.append(Vector2(r.size.x * float(i) / n, _y(es[i])))
			# Colour by steepness, from the gradient over about seven columns (one column's is too jumpy).
			_cols.clear()
			var ds := (s1 - s0) / float(n)
			for i in range(1, n + 1):
				var ia := maxi(i - 4, 0)
				var ib := mini(i + 3, n)
				var gc := grade_color((es[ib] - es[ia]) / maxf(float(ib - ia) * ds, 0.5))
				gc.a = 0.85
				_cols.append(gc)
			for c in [_area, _ridden, _line]:
				(c as Control).queue_redraw()
		_clip.size.x = clampf(_x(pos_s), 0.0, r.size.x)
		_cursor.queue_redraw()
		queue_redraw()

	func _fill(ci: Control, col: Color, per_col := PackedColorArray()) -> void:
		# One quad per column (draw_primitive: no triangulation, so flat stretches can't fail).
		var base := CHART_H * K
		var cols := PackedColorArray([col])
		var no_uv := PackedVector2Array()
		var each := per_col.size() == _pts.size() - 1
		for i in range(1, _pts.size()):
			var a := _pts[i - 1]
			var b := _pts[i]
			if each:
				cols[0] = per_col[i - 1]
			ci.draw_primitive(PackedVector2Array([a, b, Vector2(b.x, base), Vector2(a.x, base)]), cols, no_uv)

	func _draw_line() -> void:
		if _pts.size() < 2:
			return
		_line.draw_polyline(_pts, Color(1, 1, 1, 0.95), 1.6 * K, true)
		var w := _line.size.x
		var racing := focused()
		if racing:
			# Start and finish lines of the stretch being raced.
			for sv in [focus_s0, focus_s1]:
				var lx := _x(float(sv))
				_line.draw_line(Vector2(lx, 0), Vector2(lx, CHART_H * K), Color(1, 1, 1, 0.6), 1.5 * K)
		# Distance labels under the plot: along the route, or from the start line while racing
		# (in metres when the stretch is short).
		var metres := racing and not HudKit.imperial() and _s1 - _s0 < 2000.0
		var unit := 1.0 if metres else (1609.344 if HudKit.imperial() else 1000.0)
		var unit_name := "m" if metres else HudKit.dist_unit()
		var span_u := (_s1 - _s0) / unit
		var off_u := (_s0 - (focus_s0 if racing else 0.0)) / unit
		var want := maxi(4, int(w / (70.0 * K)))
		var step := 1000.0
		for st in [0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0]:
			if span_u / st <= want:
				step = st
				break
		var v := ceilf(off_u / step - 1e-6) * step
		while v <= off_u + span_u + 1e-6:
			var x := (v - off_u) / maxf(span_u, 1e-6) * w
			var s := ("0 %s" % unit_name) if absf(v) < 1e-6 else (str(int(round(v))) if step >= 1.0 else ("%.2f" % v).rstrip("0").rstrip("."))
			if x < 12.0 * K:
				HudKit.text(_line, HudKit.txt(), x, (CHART_H + 13.0) * K, s, 10, HudKit.LABEL)
			elif x > w - 20.0 * K:
				HudKit.text_r(_line, HudKit.txt(), x, (CHART_H + 13.0) * K, s, 10, HudKit.LABEL)
			else:
				HudKit.text_c(_line, HudKit.txt(), x, (CHART_H + 13.0) * K, s, 10, HudKit.LABEL)
			v += step

	func _draw_cursor() -> void:
		if world == null or _pts.size() < 2:
			return
		var xp := clampf(_x(pos_s), 0.0, _cursor.size.x)
		_cursor.draw_dashed_line(Vector2(xp, 0), Vector2(xp, CHART_H * K), Color.WHITE, 2.0 * K, 5.0 * K)
		var p := Vector2(xp, _y(world.elevation_at(pos_s)))
		_cursor.draw_circle(p, 6.8 * K, Color.WHITE)
		_cursor.draw_circle(p, 4.4 * K, HudKit.accent())

	func _draw() -> void:
		var head := "ELEVATION"
		if focused():
			head = HudKit.fit(HudKit.lbl(), "ELEVATION · " + focus_name.to_upper(), 9.5, size.x * 0.48)
		var y := 19.0 * K
		var o := sk(y - 4.0 * K)
		var w := HudKit.text(self, HudKit.lbl(), 18.0 * K + o, y, head, 9.5, HudKit.LABEL)
		var room := size.x - 34.0 * K - w - 12.0 * K
		HudKit.text_r(self, HudKit.bold(), size.x - 16.0 * K + o, y, HudKit.fit(HudKit.bold(), next_text, 11, room), 11, Color.WHITE)


## Bottom right: camera, trainer and pause, each its own slanted glass square with an accent bottom edge
## (pause filled with the accent colour). No card behind them.
class ButtonsPanel extends HudKit.Box:
	const B := 66.0              # each button's side (reference px)
	const BGAP := 8.0
	const W := 3.0 * B + 2.0 * BGAP
	var camera := HudKit.IconButton.new()
	var trainer := HudKit.IconButton.new()
	var pause := HudKit.IconButton.new()
	var paused := false

	func _init() -> void:
		super()
		bg.visible = false
		camera.icon = "camera"
		camera.label = "CAMERA"
		trainer.icon = "sliders"
		trainer.label = "TRAINER"
		pause.icon = "pause"
		pause.label = "PAUSE"
		pause.accent_fill = true
		for b in [camera, trainer, pause]:
			(b as HudKit.IconButton).slant = true
			add_child(b)

	func set_paused(p: bool) -> void:
		paused = p
		pause.icon = "play" if p else "pause"
		pause.label = "RESUME" if p else "PAUSE"
		pause._changed()
		queue_redraw()

	func restyle() -> void:
		super()
		var btns := [camera, trainer, pause]
		for i in 3:
			var b: HudKit.IconButton = btns[i]
			b.position = Vector2(i * (B + BGAP) * K, size.y - B * K)
			b.size = Vector2(B, B) * K
			b._changed()


## Left column, under the climb card: the workout step you're on (only during a workout).
class WorkoutCard extends HudKit.Box:
	const W := 290.0
	const H := 150.0
	var info = null              # RideState.workout
	var chart := UIWidgets.WorkoutChart.new()

	func _init() -> void:
		super()
		chart.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(chart)

	func restyle() -> void:
		super()
		chart.position = Vector2(18.0 * K + sk(117.0 * K), 98.0 * K)
		chart.size = Vector2(size.x - 34.0 * K, 38.0 * K)

	func _draw() -> void:
		if info == null:
			return
		var X0 := 18.0 * K
		var X1 := size.x - 16.0 * K
		var cur: Dictionary = info["current"]
		var ses = info["session"]
		var o := sk(22.0 * K)
		HudKit.text(self, HudKit.lbl(), X0 + o, 26.0 * K, str(cur["label"]).to_upper(), 11, HudKit.GOLD)
		HudKit.text_r(self, HudKit.lbl(), X1 + o, 26.0 * K, "INTENSITY %d%%" % int(round(float(ses.intensity) * 100.0)), 11, HudKit.LABEL)
		o = sk(47.0 * K)
		if cur["free"]:
			HudKit.text(self, HudKit.num(), X0 + o, 56.0 * K, "FREE RIDE", 26, Color.WHITE)
		else:
			HudKit.num_unit(self, X0 + o, 56.0 * K, str(int(info["target"])), 26, "W TARGET", Color.WHITE, HudKit.LABEL)
		HudKit.text_r(self, HudKit.num(), X1 + o, 56.0 * K, HudKit.clock_text(float(cur["remaining"])), 26, HudKit.GOLD)
		var nxt = cur["next"]
		var line := "NEXT · FREE RIDE"
		if nxt != null:
			var nw := (" %d W" % int(float(nxt[1]) * Settings.ftp * float(ses.intensity))) if float(nxt[1]) >= 0.0 else ""
			line = "NEXT · %s%s" % [str(nxt[3]).to_upper(), nw]
		HudKit.text(self, HudKit.lbl(), X0 + sk(78.0 * K), 82.0 * K, HudKit.fit(HudKit.lbl(), line, 10.5, X1 - X0), 10.5, HudKit.LABEL)
		chart.session = ses
		chart.queue_redraw()


## A panel that is just one or two lines of centred text: the toast and the PAUSED badge.
class Note extends HudKit.Box:
	var text := ""
	var sub := ""
	var big := false             # big accent Barlow (PAUSED) instead of plain text

	func fit_text() -> void:
		var w: float
		var h: float
		if big:
			w = maxf(HudKit.tw(HudKit.num(), text, 22) + text.length() * 2.6 * K, HudKit.tw(HudKit.lbl(), sub, 11)) + 40.0 * K
			h = (42.0 if sub == "" else 60.0) * K
		else:
			w = HudKit.tw(HudKit.bold(), ">>  " + text.to_upper() + "  <<", 13.5) + 36.0 * K
			h = 42.0 * K
		size = Vector2(w, h)
		queue_redraw()

	func _draw() -> void:
		if big:
			# 0.12 em letter spacing: draw the letters one by one.
			var total := HudKit.tw(HudKit.num(), text, 22) + (text.length() - 1) * 2.6 * K
			var x := (size.x - total) * 0.5
			for i in text.length():
				x += HudKit.text(self, HudKit.num(), x, 29.0 * K, text[i], 22, HudKit.accent()) + 2.6 * K
			if sub != "":
				HudKit.text_c(self, HudKit.lbl(), size.x * 0.5, 47.0 * K, sub, 11, HudKit.LABEL)
		else:
			HudKit.text_c(self, HudKit.bold(), size.x * 0.5, 27.0 * K, ">>  " + text.to_upper() + "  <<", 13.5, Color.WHITE)
