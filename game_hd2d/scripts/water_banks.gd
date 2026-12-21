extends RefCounted
## V-014 square, lined banks (Chris, 19 Dec 2026: "can you line river banks and canal banks and make them more square").
## Canals, as Chris chose them: upright brick walls with flat stone coping, a gravel towpath on one side and a grass edge
## on the other, and the canal lifted to field level (the coping about 0.5 m above the water), still passing under its
## road bridge. Rivers and streams: stone walls (the field-wall stone there) with flat stone coping on both banks, the
## coping per side from the bank beside it (D13), a grass strip behind; no lift. Where a river or stream stands well
## above both its banks (the map's levels off the ground: FLOAT_MAX) it keeps its old ribbon, unwalled and unedited.
## Rivers and streams, as Chris chose them after riding that (20 Dec 2026: "keep the sides natural ... and only add sides
## when they go under the road"): walled only where they go under a road or side road (CROSS_EXT past it) or meet a
## canal (the culvert there); elsewhere their old ribbon in the builder's channel ("natural"), the ends the builder cut
## short of the road, a line astray along the road and a short gap between lakes included.
## WorldData._load_banks makes one plan as a world loads, from water.json and the original terrain tiles:
##   plan:       splits walled lines where they cross visible lakes (the lake draws that water), rivers and streams
##               into their road crossings and natural stretches (_split_crossings), lifts canal pounds to
##               field level under the caps of the road bridges over them, patches those bridges, and chains the walled
##               pieces into runs: mitred frames, coping heights (the road-side rule), towpath sides; then the
##               junctions (a lesser water culverted behind a greater one's strip, or meeting it open), the ends and
##               the wall breaks;
##   stamp_all:  a sparse height edit per terrain tile (WorldData.load_tile_heights applies it), a water and deck ceiling
##               merged into the road ceiling (terrain.gd: the shader's own window keeps every LOD under the meshes) and
##               the land-cover zones (patch_weights: a mud bed, no rock or forest on the strips);
##   stamp_base: the same profile on the 16 m base heights.
## bank_mesh.gd draws the walls, coping and strips from `runs`; water.gd the ribbons from the same frames.
## Read-only once load_world returns: scatter's worker threads call zone_at / strip_top_at / delta_grid.
## Build spec: V-014 SPEC sections 5.1-5.12; its departures are noted where they are.

## kind -> its bank. walled: lined (--banks=canal,river,stream picks which). D: bed below the water; cope: coping width;
## sout: the flat strip behind the face; gravel: where a towpath's gravel ends; rise: coping above the water (a canal);
## lo / hi: the coping's height above the water from the bank beside it is kept to these (rivers and streams, D13).
## cross: walled only at road crossings and canal junctions (_split_crossings); natural elsewhere.
const KINDS := {
	"canal": {"rank": 3, "walled": true, "cross": false, "lift": true, "width": 7.0, "D": 1.1, "cope": 0.45, "sout": 3.6, "gravel": 2.90, "rise": 0.50},
	"river": {"rank": 2, "walled": true, "cross": true, "lift": false, "width": 10.0, "D": 1.3, "cope": 0.40, "sout": 3.2, "gravel": 0.0, "rise": 0.60,
		"lo": 0.60, "hi": 1.50},
	"stream": {"rank": 1, "walled": true, "cross": true, "lift": false, "width": 2.5, "D": 0.5, "cope": 0.40, "sout": 2.9, "gravel": 0.0, "rise": 0.40,
		"lo": 0.40, "hi": 1.00},
}
const CROSS_EXT := 6.0        # a crossing's walls run this past where the line leaves the road, side road or junction ...
const FACE_EXT := 2.0         # ... and past that at most this x its half width where only a face is still on it (a
                              # skewed crossing; a face along the verge is a river beside the road, not under it)
const CROSS_STEP := 1.0       # m between the samples that find a crossing
const CROSS_MAX := 150.0      # a stretch on the road longer than this runs along it (the map's line astray): left natural
const CROSS_TOWARD := 0.75    # an end by the road heading into it (cos of the angle to the road) is a culvert crossing ...
const CROSS_PAIR := 0.5       # ... or this, with another water's end across the road within PAIR_S along it
const PAIR_S := 25.0
const LAKE_GAP := 40.0        # a river's or stream's stretch between two visible lakes shorter than this: natural (the
                              # lakes draw the water either side; walls there stood in a trench by the road)
const MIN_CROSS := 4.0        # a walled crossing piece shorter than this keeps its ribbon
const CULVERT_W := 3.0        # a stream narrower than this under the road with no bridge: culverted (ARM_GAP off its edge)
const PAD := 0.6              # the face stands width / 2 + PAD from the line: water_map.gd PAD, the drawn ribbon's edge
const COPE_T := 0.15          # coping slab thickness
const COPE_OVER := 0.05       # coping overhang over the water
const STRIP_DROP := 0.03      # strip top below the coping top
const GROUND_DROP := 0.12     # terrain under the coping and strips: this below the coping top
const WATER_CEIL := 0.08      # terrain under the water: at least this below the surface
const KC := 0.67              # the envelope past the strip: the ground may rise this steeply ...
const KF := 0.50              # ... or fall this steeply from the strip's edge
const REACH := 16.0           # m past the strip the envelope reaches ...
const ENV_EASE := 0.6         # ... its change at most this x the metres left to where it stops (no step there) ...
const END_EASE := 16.0        # ... past a cut, culvert or open end, this far; a clipped end's strip this far before its
                              # reach ends
const ENV_BLEND := 6.0        # (rivers and streams, _steep: where the envelope eases out)
const ENV_MAX := 3.0          # rivers and streams: where the envelope would still move the ground more than this as it
                              # eases out, or beside the road, the water is too steeply sunk or perched to wall (_steep)
const FIX_SLOPE := 0.6        # the envelope's change at most this x the distance to a texel never edited (road, lake) ...
const FIX_R := 6              # ... within this many texels
const RELAX := 3              # passes of the envelope's relaxation (_stamp_tile)
const STEP_NEW := 3.0         # 5.7 a new step between neighbouring texels: more than this, and the original's + 1.5 m
const GUARD := 2              # texels: no deck ceiling this near a road texel (it would pull the verge down)
const JOIN_EPS := 3.0
const JOIN_TURN := -0.3       # pieces chain into one run only where the line turns less than ~107 degrees
const MIN_RUN := 12.0
const POUND_MIN := 200.0
const POUND_GRAD := 0.0015
const POUND_RANGE := 0.5
const ROAD_REACH := 4.0       # the road-side rule looks this far past the strip
const ROAD_RAISE := 3.0
const SLOPE := 0.4            # coping slope limit along a run (m per m): wing walls at bridges
const S_FLOOR := 2.9
const MITRE_MAX := 1.15
const CELL := 32.0
const PIN := 0.5              # a texel whose road ceiling is within this of its ground is the road's: never edited
const BANK_AT := [0.5, 2.0]   # rivers and streams: the bank is sampled this far past the strip (D13) ...
const BANK_WIN := 3           # ... at the vertices this many either side (the median), the rise then averaged over
const RISE_WIN := 2           # this many either side
const FLOAT_AT := [3.5, 6.0]  # rivers and streams: the ground this far past the face, both sides; water more than
const FLOAT_MAX := 1.5        # this above the higher bank (the lower sample of each) floats: no walls there
const FLOAT_LEN := 20.0       # a stretch changes between walled and floating only when at least this long
const END_FREE := 0           # a box end: an end wall with coping, the strip wrapped round it
const END_CLIP := 1           # the water goes on (into a lake, past the tiles, another water): a flat cap, the trench
                              # carried on
const END_CUT := 2            # the water goes on as a floating river's ribbon or another lined run (its own profile
                              # there): a flat cap, nothing past the end (the spec's JOIN)
const END_CULVERT := 3        # 5.4.4 a lesser water cut back behind a greater one's strip, a side road with no bridge
                              # or the road: a stone headwall with a culvert mouth, nothing past it
const END_MEET := 4           # the spec's OPEN: waters both OPEN_W wide or more meet; this one ends in the other's water,
                              # the walls of both clipped round the mouth, nothing past it
const END_NAMES := ["free", "clip", "join", "culvert", "open"]
const CULVERT_GAP := 1.0      # a culvert's headwall stands this past the greater water's strip (all its section) ...
const ARM_GAP := 1.0          # ... or this outside a side road with no bridge
const ROAD_CUT := 13.0        # an end within the route's hw + this: the builder's small-water cut (hw + 12): a culvert
const OPEN_W := 4.0
const CULVERT_PIECE := 40.0   # a piece culverted at both ends shorter than this is culverted too (no walls, no ribbon)
const OPEN_IN := 0.5          # an open junction's lesser water ends this far inside the greater's face
const HEAD_T := 0.45          # a culvert headwall: thickness along the water ...
const HEAD_OUT := 0.40        # ... reach past each face (lateral +-(rw + this)) ...
const HEAD_UP := 0.25         # ... and top above the higher coping
const MOUTH_R := 0.9          # the mouth: radius min(width / 2, this), centred MOUTH_DROP below the water
const MOUTH_DROP := 0.1
enum { Z_NONE, Z_ENV, Z_GRASS, Z_GRAVEL, Z_COPING, Z_WATER }
const Z_NBED := 6              # (natural channels) a carved stream's bed and ...
const Z_NBANK := 7             # ... its banks (tile records only: zone_at never gives them; never compared by order)

## Natural channels (Chris, 20 Dec 2026: "Fix buried streams"): the builder cut a stream's channel only round its
## points (4 m apart, 1.25 m wide pits) and too narrow for the drawn ribbon, so most streams lay under their banks. As a
## world loads the ground along each natural stream (and river narrower than OPEN_W) is lowered, never raised: a bed
## D = 0.1 x width + 0.15 (0.35..0.6) under the water out to r0 = width / 2 - 0.5 (at least 0.5), then banks rising
## CARVE_SLOPE to the ground; the cut at most CARVE_MAX, and at most CARVE_SLOPE x the metres left to hw + CARVE_OUT
## (hw: the drawn ribbon's half width), so it eases out by then and grows no step by more than CARVE_STEP. No texel of a
## road (GUARD), a visible lake, a canal's stamp or a walled run's water, coping or strip is touched. The builder cuts the
## same channel (builder water.py CHANNEL_*: the two kept the same, builder/tests/test_water_channel.py); on a world built
## with it this finds nothing left to cut. Off with --no-stream-carve.
const CARVE_SLOPE := 0.25      # m per m: 0.5 m a texel
const CARVE_MAX := 1.0
const CARVE_OUT := 4.0
const CARVE_STEP := 0.5        # the carve's relaxation: no step between neighbours grown by more than this ...
const CARVE_STEEP := 1.4       # ... nor past this (35 degrees over a texel), unless the original's was
const CARVE_RELAX := 16        # texel visits at most, x the texels carved
const CARVE_PAD := 4           # texels past a tile's edge the carve is worked over (the same edge from both tiles)
const BED_MUD := 80            # the mud paint (of 255) on a carved bed (patch_weights)
const CHAN_DROP := 0.15        # the far-LOD channel ceiling: this under the ribbon (depth precision far off)

## Streams that reach the road (V-018; Chris, 21 Dec 2026: "Fix the streams"). The builder stops every water narrower
## than OPEN_W 10 m (and up to a point's spacing more) short of the road's edge, as if piped under (builder water.py
## SMALL_CLEAR), so a visible stream ended as a square pool in the field. As a world loads (_road_ends), each end of a
## natural stream or narrow river within END_NEAR of the road's edge that heads into it (CROSS_TOWARD, or CROSS_PAIR with
## another water's end across the road within PAIR_S along it) is carried on along its heading, at its level, to the foot
## of the verge (the last texel before the road's) and ends there in a small stone headwall with a dark culvert mouth
## (`heads`, bank_mesh.gd); the carve runs to the headwall, up to HEAD_CARVE deep, and stops at it. Not where the line would cross a lake or
## another water, float, run into ground too high to carve, or pass a house or garden wall (HEAD_PLOT). Every other free
## end (none of these, not in or at another water) gets a round end on its ribbon, and the carve's bed and water stop
## with it. A stub (under STUB_LEN) cut by the road beside a house or garden that is not culverted is not drawn or carved
## (climb-snake-pass km 15.52: a 12 m trench in a lawn).
enum { TIP_PLAIN, TIP_ROUND, TIP_HEAD }
const END_NEAR := 16.0         # an end this near the road's edge (the builder's cut: hw + 10..14)
const HEAD_EXT := 24.0         # carried on at most this far along its heading
const HEAD_BACK := 0.5         # the headwall's back this past the middle of the last texel before the road's
const HEAD_EDGE := 3.5         # ... and within this of the road's or a side road's edge (else no culvert)
const HEAD_LOW := 0.55         # the headwall's top: the ground behind it, kept to the water + this ...
const HEAD_HIGH := 1.3         # ... to this
const HEAD_LIP := 0.4          # its reach past each side of the drawn ribbon
const HEAD_DEEP := 2.0         # its stone at most this far on behind the water's end (to the first road texel)
const HEAD_NEAR := 7.0         # the carve within this of a headwall may come beside a road texel (never onto one)
const HEAD_RISE := 1.3         # no culvert where the ground along the carried-on line stands over the water by more ...
const HEAD_FLOAT := 0.3        # ... or under it by more (the water would stand in the air)
const HEAD_DROP := 2.0         # a downstream end's water falls at most this to the headwall
const HEAD_CARVE := 1.5        # the carve along the carried-on line: at most this deep (CARVE_MAX elsewhere); the step to
                               # the road's texels behind the headwall is left to its stone (not relaxed)
const HEAD_PLOT := 9.0         # no culvert with a house, a garden wall or pier within this of the carried-on line
const STUB_LEN := 20.0
const TIP_JOIN := 1.0          # an end within this past another water's drawn edge joins it: no round end

## Stone coping tints by the building stone there (world.regions.stone_at; HdWalls families)
const COPE_TINT := {"lime": Color("b9b5a8"), "cots": Color("c9b48a"), "grit": Color("a59a80"), "sand": Color("a8977a"),
	"slate": Color("4d575c"), "granite": Color("8e8c88"), "redsand": Color("8a5848"), "whin": Color("4a4844")}
const COPE_DEFAULT := Color("a8a294")
## Regions where canals were built of Staffordshire blue engineering brick
const BLUE_REGIONS := ["west_midlands_marches", "north_staffs_edge"]

const WaterMap := preload("res://scripts/water_map.gd")

## Runs: {kind, P, W (levels), cum, D (segment directions), T (vertex tangents), M (mitre vectors: P + M * e is e m from
## both segment lines), rw, bed, cope, gravel, C: [side 0, side 1] coping tops, S: [..] strip widths, tow (towpath side),
## ends: [END_*, END_*], keep: [side 0, side 1] wall pieces as [[s0, s1], ...] along cum, arms (per segment), tint, blue}.
## Side 0 is on the left of the run direction in x / z (n = (-d.z, d.x)).
var runs: Array = []
var pounds: Array = []
var stats := {}
## Vector2i tile -> {idx: PackedInt32Array, h, h_old, cw: PackedFloat32Array, zone: PackedByteArray}
var tiles := {}
var _grid := {}               # Vector2i cell -> PackedInt32Array (run << 16 | segment)
var _bgrid := {}              # the same for each segment's water and coping band alone (wall clipping)
var _ts := 512.0
var _res := 2.0
var _n := 257
var _dir := ""
var _hi := {}
var _g := {}                  # original heights per tile (freed after stamping)
var _c := {}                  # road ceilings per tile ([] = none)
var _lakes: WaterMap = null   # the lakes alone (visible-lake test)
var _nat: WaterMap = null     # the natural, floating and steep ribbons alone: the envelope never raises the ground over them
var _on := {}                 # kind -> true: the walled kinds this load (--banks=)
var carve_on := true          # --no-stream-carve: false
var carve: Array = []         # natural channels: {kind, P, W, hw, half, D, r0, len}
var run_tiles := {}           # the tiles the walled runs reach (bank_mesh reads only these)
var heads: Array = []         # (V-018) culvert headwalls at the verge: {at, u (out of the water), w, width, top, bot, src}
var road_data := {}           # (V-018) water.json with the streams carried on to the road and their ends marked ("tips")
var high_cells := {}          # (natural channels) Vector2i HIGH_CELL cell -> true: a carved piece's point there stands
                              # more than FLOAT_MAX over the ground (floats_at)
const HIGH_CELL := 8.0
const ROAD_COARSE := 32.0
const ARM_CELL := 64.0
var _agrid := {}              # Vector2i ARM_CELL cell -> PackedInt32Array: world._arm_polys whose rect reaches it
var _rcells := {}             # Vector2i ROAD_COARSE cell -> true: route samples in it (_road_close)
var _hw_max := 0.0
var _rnear := {}              # Vector2i ROAD_COARSE cell -> true: within 2 cells of a route sample's (~46 m and more)
var _cgrid := {}              # Vector2i CELL cell -> [[a, b, rw + sout], ...]: the lined canals' segments (_split_crossings)

# --------------------------------------------------------------------------------------------------------- plan
## Plan the banks for water.json's contents `raw` (left as it is). Returns the water as the game now draws it: walled
## kinds split at visible lakes (parts in them "skip": true, "why": "lake") and, rivers and streams, where they float
## ("skip": true, "why": "floating": still drawn as a ribbon), pound levels lifted (when `lift`), pieces drawn by a run
## carry "run": its index. Every entry has "src": its water.json index. `kinds`: the kinds to wall ([] = every walled one).
func plan(world, raw: Dictionary, lift := true, kinds: Array = []) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	_ts = world.tile_size
	_res = world.hi_res
	_n = world.hi_n
	_dir = world.dir
	_hi = world.hi_tiles
	_on = {}
	for kind in KINDS:
		if bool(KINDS[kind]["walled"]) and (kinds.is_empty() or kind in kinds):
			_on[kind] = true
	stats = {"lake_skip": 0.0, "float_skip": 0.0, "steep_skip": 0.0, "steps": 0, "step_pts": [], "pounds": 0, "lifted": [], "runs": 0, "km": 0.0, "breaks": 0, "ends": [0, 0, 0, 0, 0],
		"short": 0, "kind_km": {"canal": 0.0, "river": 0.0, "stream": 0.0}, "culvert_km": 0.0, "hidden": 0,
		"natural_km": {"river": 0.0, "stream": 0.0}, "cross": {"river": [0, 0.0], "stream": [0, 0.0]}, "road_culverts": 0}
	_rcells = {}
	_hw_max = 0.0
	for i in world.route_n:
		var b: int = i * 8
		_rcells[Vector2i(floori(world.route[b] / ROAD_COARSE), floori(world.route[b + 2] / ROAD_COARSE))] = true
		_hw_max = maxf(_hw_max, world.route[b + 4])
	_rnear = {}
	for c: Vector2i in _rcells:
		for dz in range(-2, 3):
			for dx in range(-2, 3):
				_rnear[c + Vector2i(dx, dz)] = true
	_agrid = {}
	var polys: Array = world._arm_polys
	for i in polys.size():
		_grid_add_cells(_agrid, polys[i]["rect"], ARM_CELL, i)
	_crossing_prep(world, raw)
	# the tiles the walled waters reach, read first (on the worker threads): a natural river's or stream's only near a
	# road or canal (the rest are read as the lake test needs them)
	var near := {}
	for rv in raw.get("rivers", []):
		var kind := str(rv.get("kind", ""))
		if not _on.has(kind):
			continue
		for q in rv.get("pts", []):
			if bool(KINDS[kind]["cross"]) and not _rnear.has(Vector2i(floori(float(q[0]) / ROAD_COARSE), floori(float(q[1]) / ROAD_COARSE))) and \
					not _cgrid.has(Vector2i(floori(float(q[0]) / CELL), floori(float(q[1]) / CELL))):
				continue
			for dz in [-48.0, 48.0]:
				for dx in [-48.0, 48.0]:
					var ij := Vector2i(floori((float(q[0]) + dx) / _ts), floori((float(q[1]) + dz) / _ts))
					if _hi.has(ij):
						near[ij] = true
	preload_tiles(near.keys())
	var data: Dictionary = raw.duplicate(true)
	_lakes = WaterMap.new()
	_lakes.build({"lakes": data.get("lakes", [])})
	_road_ends(world, data)
	road_data = data.duplicate()          # (its rivers as carried on, before the split below)
	var rivers: Array = data.get("rivers", [])
	var out: Array = []
	for ri in rivers.size():
		var rv: Dictionary = rivers[ri]
		rv["src"] = ri
		var kind := str(rv.get("kind", ""))
		var kd: Dictionary = KINDS.get(kind, {})
		if not _on.has(kind) or (rv.get("pts", []) as Array).size() < 2 or str(rv.get("why", "")) == "stub":
			out.append(rv)
			continue
		var width := float(rv.get("width", kd["width"]))
		var tips: Array = rv.get("tips", [TIP_PLAIN, TIP_PLAIN])      # (V-018: on the pieces that keep the line's ends)
		var p_first: Array = rv["pts"][0]
		var p_last: Array = rv["pts"][-1]
		var parts := _split_at_lakes(rv["pts"], 4.0 if bool(kd["cross"]) else 1.0)
		for pi in parts.size():
			var part: Dictionary = parts[pi]
			var subs: Array = [part]
			if not part["skip"] and bool(kd["cross"]) and pi > 0 and pi < parts.size() - 1 and _plen(part["pts"]) < LAKE_GAP:
				subs = [{"pts": part["pts"], "skip": true, "why": "natural"}]     # (a short gap between lakes: as it was)
			elif not part["skip"] and bool(kd["cross"]):
				subs = []
				for cp in _split_crossings(world, part["pts"], width, kind):
					if cp["skip"]:
						subs.append(cp)
					else:
						subs.append_array(_split_floating(cp["pts"], width * 0.5 + PAD, kd))
			elif not part["skip"] and not bool(kd["lift"]):
				subs = _split_floating(part["pts"], width * 0.5 + PAD, kd)
			for sp in subs:
				var e := {"kind": rv["kind"], "width": width, "pts": sp["pts"], "src": ri, "skip": sp["skip"]}
				if int(tips[0]) != TIP_PLAIN or int(tips[1]) != TIP_PLAIN:
					e["tips"] = [int(tips[0]) if sp["pts"][0] == p_first else TIP_PLAIN, int(tips[1]) if sp["pts"][-1] == p_last else TIP_PLAIN]
				if part["skip"]:
					e["why"] = "lake"
					stats["lake_skip"] += _plen(sp["pts"])
				elif sp["skip"] and sp["why"] == "natural":
					e["why"] = "natural"          # away from the roads: its old ribbon
					stats["natural_km"][kind] += _plen(sp["pts"]) / 1000.0
				elif sp["skip"]:
					e["why"] = sp["why"]          # floating or steep: its old ribbon
					stats["float_skip" if sp["why"] == "floating" else "steep_skip"] += _plen(sp["pts"])
				out.append(e)
	data["rivers"] = out
	var nat: Array = []
	for e in out:
		if str(e.get("why", "")) in ["natural", "floating", "steep"]:
			nat.append(e)
	_nat = WaterMap.new()
	_nat.build({"rivers": nat})
	_carve_plan(out)
	if lift and int(raw.get("banks", 0)) == 0:
		_pounds(world, out)
	_runs(world, out)
	stats["plan_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	return data

## The natural channels to carve (stamp_all) from the water as drawn: natural streams and rivers narrower than OPEN_W
## (a kind not walled this load, --banks=, as it is); not floating, steep or in a lake.
func _carve_plan(out: Array) -> void:
	carve = []
	stats["carve"] = {"river": 0.0, "stream": 0.0, "texels": 0, "max": 0.0, "steps": 0, "strict": 0, "us": 0, "tiles": 0, "chan": 0}
	if not carve_on:
		return
	for e in out:
		var kind := str(e.get("kind", ""))
		if kind != "stream" and kind != "river":
			continue
		var why := str(e.get("why", ""))
		if not (why == "natural" or (not _on.has(kind) and not bool(e.get("skip", false)) and not e.has("run"))):
			continue
		var w := float(e.get("width", KINDS[kind]["width"]))
		if w >= OPEN_W:
			continue
		var P := PackedVector2Array()
		var W := PackedFloat32Array()
		for q in e.get("pts", []):
			if (q as Array).size() < 3:
				continue
			var v := Vector2(float(q[0]), float(q[1]))
			if not P.is_empty() and v.distance_to(P[P.size() - 1]) < 0.05:
				continue
			P.append(v)
			W.append(float(q[2]))
		if P.size() < 2:
			continue
		var ln := 0.0
		for k in P.size() - 1:
			ln += P[k].distance_to(P[k + 1])
		# vertex tangents: a texel is carved by the segment between the bisectors at its ends (each about once)
		var T := PackedVector2Array()
		for k in P.size():
			var d := Vector2.ZERO
			if k > 0:
				d += (P[k] - P[k - 1]).normalized()
			if k < P.size() - 1:
				d += (P[k + 1] - P[k]).normalized()
			if d.length() < 0.2:
				d = P[mini(k + 1, P.size() - 1)] - P[maxi(k - 1, 0)]
			T.append(d.normalized())
		var tips: Array = e.get("tips", [TIP_PLAIN, TIP_PLAIN])
		carve.append({"kind": kind, "P": P, "W": W, "T": T, "hw": w * 0.5 + PAD, "half": w * 0.5,
			"D": clampf(0.1 * w + 0.15, 0.35, 0.6), "r0": maxf(0.5, w * 0.5 - 0.5), "len": ln,
			"tip0": int(tips[0]), "tip1": int(tips[1])})

## (V-018) Streams that reach the road: data's natural streams and narrow rivers (in place) carried on from the ends the
## builder cut short of the road to a culvert headwall at the verge (`heads`), their other free ends marked round, and
## stubs by houses hidden. Each line's ends in "tips": [TIP_*, TIP_*]; a hidden stub "skip": true, "why": "stub".
func _road_ends(world, data: Dictionary) -> void:
	heads = []
	var rs := {"culvert": 0, "round": 0, "stub": 0, "plot": 0, "high": 0, "float": 0, "blocked": 0, "far": 0, "away": 0, "m": 0.0}
	stats["road_ends"] = rs
	if not carve_on:
		return                # (--no-stream-carve: the streams as the file has them)
	var rivers: Array = data.get("rivers", [])
	# every river's, canal's and stream's segments by 16 m cell (another water at an end, or across a carried-on line)
	var sgrid := {}
	for ri in rivers.size():
		var pts: Array = rivers[ri].get("pts", [])
		var hw := float(rivers[ri].get("width", 4.0)) * 0.5 + PAD
		for k in pts.size() - 1:
			var box := Rect2(Vector2(pts[k][0], pts[k][1]), Vector2.ZERO).expand(Vector2(pts[k + 1][0], pts[k + 1][1])).grow(hw + TIP_JOIN)
			_grid_add_cells(sgrid, box, 16.0, ri << 16 | k)
	# the ends to look at, and which are by the road: [ri, e, p, u, level, width, i (route sample), gap, side]
	var cand: Array = []
	for ri in rivers.size():
		var rv: Dictionary = rivers[ri]
		var kind := str(rv.get("kind", ""))
		var pts: Array = rv.get("pts", [])
		if (kind != "stream" and kind != "river") or pts.size() < 2 or float(rv.get("width", KINDS[kind]["width"])) >= OPEN_W:
			continue
		rv["tips"] = [TIP_PLAIN, TIP_PLAIN]
		for e in 2:
			var p := Vector2(pts[0][0], pts[0][1]) if e == 0 else Vector2(pts[-1][0], pts[-1][1])
			# (the heading over the last 4 m or more: the points are 4 m apart, the last may be closer)
			var u := Vector2.ZERO
			for k in range(1, pts.size()):
				var q: Array = pts[k] if e == 0 else pts[pts.size() - 1 - k]
				u = p - Vector2(q[0], q[1])
				if u.length() >= 3.5:
					break
			if u.length() < 0.5:
				continue
			u = u.normalized()
			if _joins(rivers, sgrid, ri, p) or _vis_lake(p.x, p.y):
				continue
			rv["tips"][e] = TIP_ROUND
			var nr := _road_nearest(world, p)
			if nr[0] < 0 or float(nr[1]) > END_NEAR:
				continue
			cand.append([ri, e, p, u, float((pts[0] if e == 0 else pts[-1])[2]), float(rv.get("width", 2.5)), nr[0], nr[1], nr[2]])
	for c in cand:
		var ri: int = c[0]
		var e: int = c[1]
		var p: Vector2 = c[2]
		var u: Vector2 = c[3]
		var i: int = c[6]
		var b: int = i * 8
		var rc := Vector2(world.route[b], world.route[b + 2])
		var tow := u.dot((rc - p).normalized())
		var paired := false
		var t := Vector2(world.route[mini(i + 1, world.route_n - 1) * 8] - world.route[maxi(i - 1, 0) * 8],
			world.route[mini(i + 1, world.route_n - 1) * 8 + 2] - world.route[maxi(i - 1, 0) * 8 + 2]).normalized()
		for o in cand:
			if int(o[0]) != ri and float(o[8]) != float(c[8]) and absf(((o[2] as Vector2) - p).dot(t)) <= PAIR_S and \
					(o[2] as Vector2).distance_to(p) <= 2.0 * (END_NEAR + float(world.route[b + 4])):
				paired = true
		var rv: Dictionary = rivers[ri]
		if tow < CROSS_TOWARD and not (paired and tow >= CROSS_PAIR):
			rs["away"] += 1
			continue
		var why := _carry_on(world, rivers, sgrid, ri, c)
		if why != "":
			rs[why] += 1
			if why == "plot" and _plen(rv["pts"]) < STUB_LEN:
				rv["skip"] = true
				rv["why"] = "stub"
				rs["stub"] += 1
			continue
	for rv in rivers:
		for tp in rv.get("tips", []):
			rs["round"] += 1 if int(tp) == TIP_ROUND and str(rv.get("why", "")) != "stub" else 0
			rs["culvert"] += 1 if int(tp) == TIP_HEAD else 0

## (V-018) Carry end c (_road_ends' [ri, e, p, u, level, width, ...]) on along its heading to the verge, with its headwall:
## "" when done, else why not ("plot", "high", "float", "blocked", "far").
func _carry_on(world, rivers: Array, sgrid: Dictionary, ri: int, c: Array) -> String:
	var e: int = c[1]
	var p: Vector2 = c[2]
	var u: Vector2 = c[3]
	var w: float = c[4]
	var width: float = c[5]
	var hw := width * 0.5 + PAD
	var nv := Vector2(-u.y, u.x)
	var stop := -1.0
	var s := 0.0
	while s <= HEAD_EXT:
		var x := p + u * s
		if _pinned(x.x, x.y) or world.on_road(x.x, x.y, 0.3) or _on_any_road(world, x, nv, hw) > 0:
			stop = s
			break
		s += 0.25
	if stop < 0.0:
		return "far"
	# the headwall's back HEAD_BACK past the middle of the last texel before the road's (the deepest the carve gets
	# there), and no further than a quarter metre into the road texel's own
	var xa := p + u * maxf(stop - 0.25, 0.0)
	var ta := Vector2(roundf(xa.x / _res), roundf(xa.y / _res)) * _res
	var ext := clampf((ta - p).dot(u) + HEAD_BACK, 0.0, stop + 0.25)
	var at := p + u * ext
	var nr := _road_nearest(world, at)
	var arm := false
	for q in [at + u * HEAD_EDGE, at + u * (HEAD_EDGE * 0.5)]:
		arm = arm or _on_any_road(world, q, nv, 0.1) > 0
	if not arm and (nr[0] < 0 or float(nr[1]) > HEAD_EDGE):
		return "far"              # (a road texel that is no road's: a bridge's, a rail line's)
	# its level at the headwall: a downstream end (the builder's levels fall along the line) drops to the ground there
	# where the water would stand in the air over it (climb-snake-pass km 18.18: 1.5 m), at most HEAD_DROP; an upstream
	# end, or one over ground about its level, stays level
	var wh := w
	if e == 1:
		var gl := INF
		for sv in [ext - 3.0, ext - 2.0, ext - 1.0, ext]:
			var xg := p + u * maxf(sv, 0.0)
			gl = minf(gl, _ground(xg.x, xg.y))
		if gl < w - HEAD_FLOAT * 0.5:
			wh = maxf(gl - 0.1, w - HEAD_DROP)
	# the ground along it: not too high to carve, nor so low the water floats; nothing in the way
	s = 0.0
	while s <= ext:
		var x := p + u * s
		var g := _ground(x.x, x.y)
		var lv := lerpf(w, wh, s / maxf(ext, 0.01))
		if is_nan(g) or lv - g > HEAD_FLOAT:
			return "float"
		if g - lv > HEAD_RISE:
			return "high"
		if _vis_lake(x.x, x.y) or (s > 1.0 and _water_at(rivers, sgrid, ri, x)):
			return "blocked"
		s += 1.0
	if _plot_near(world, p, at, HEAD_PLOT):
		return "plot"
	# the headwall's top: the ground behind it (the verge), kept low; its stone runs on to the first road texel's middle,
	# over the terrain's slope from the deepest carved texel up to the verge (it showed as a dark hollow behind the wall)
	var gb := maxf(_ground(at.x + u.x, at.y + u.y), _ground(at.x + u.x * 2.0, at.y + u.y * 2.0)) - 0.1
	var xp := p + u * (stop + 0.25)
	var tp := Vector2(roundf(xp.x / _res), roundf(xp.y / _res)) * _res
	var back := clampf((tp - p).dot(u) - ext, 0.0, HEAD_DEEP)
	var D := clampf(0.1 * width + 0.15, 0.35, 0.6)
	var rv: Dictionary = rivers[ri]
	var pts: Array = rv["pts"]
	if ext > 0.05:
		var pt := [snappedf(at.x, 0.01), snappedf(at.y, 0.01), snappedf(wh, 0.01)]     # (one straight segment: the carve's deep end)
		if e == 0:
			pts.push_front(pt)
		else:
			pts.append(pt)
	rv["tips"][e] = TIP_HEAD
	wh = snappedf(wh, 0.01)
	heads.append({"at": at, "u": u, "w": wh, "width": width, "top": clampf(gb, wh + HEAD_LOW, wh + HEAD_HIGH),
		"bot": wh - D - 0.3, "src": ri, "len": ext, "back": back})
	stats["road_ends"]["m"] += ext
	return ""

## The route sample nearest p and its distance past the road's edge, and which side of it p lies: [i, gap, side];
## i = -1 when none is within END_NEAR + the widest half width.
func _road_nearest(world, p: Vector2) -> Array:
	var rc: float = WorldData.ROAD_CELL
	var reach := ceili((END_NEAR + _hw_max) / rc)
	var cx := floori(p.x / rc)
	var cz := floori(p.y / rc)
	var best := -1
	var bg := INF
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var cell = world._road_grid.get(Vector2i(cx + dx, cz + dz))
			if cell == null:
				continue
			for i in (cell as Array):
				var b: int = int(i) * 8
				var gap := p.distance_to(Vector2(world.route[b], world.route[b + 2])) - float(world.route[b + 4])
				if gap < bg:
					bg = gap
					best = int(i)
	if best < 0:
		return [-1, INF, 0.0]
	var side := _route_side(world, p, best, -INF)
	return [best, bg, side]

## Does p (an end of river ri) lie in or within TIP_JOIN of another water's drawn ribbon?
func _joins(rivers: Array, sgrid: Dictionary, ri: int, p: Vector2) -> bool:
	return _water_at(rivers, sgrid, ri, p, TIP_JOIN)

func _water_at(rivers: Array, sgrid: Dictionary, ri: int, p: Vector2, margin := 0.0) -> bool:
	var lst = sgrid.get(Vector2i(floori(p.x / 16.0), floori(p.y / 16.0)))
	if lst == null:
		return false
	for code: int in lst:
		var oi := code >> 16
		if oi == ri:
			continue
		var k := code & 0xffff
		var pts: Array = rivers[oi]["pts"]
		if k + 1 >= pts.size():
			continue
		var a := Vector2(pts[k][0], pts[k][1])
		var bq := Vector2(pts[k + 1][0], pts[k + 1][1])
		var hw := float(rivers[oi].get("width", 4.0)) * 0.5 + PAD
		if Geometry2D.get_closest_point_to_segment(p, a, bq).distance_to(p) <= hw + margin:
			return true
	return false

## Is there a house (the builder's or a kit model; not a paving slab), a garden wall or pier within r of the line a-b
## (the tiles' scenery, read here once a tile)?
var _plots := {}
func _plot_near(world, a: Vector2, b: Vector2, r: float) -> bool:
	var box := Rect2(a, Vector2.ZERO).expand(b).grow(r + 40.0)      # (a house's origin stands up to ~40 m inside its plot)
	for tj in range(floori(box.position.y / _ts), floori(box.end.y / _ts) + 1):
		for ti in range(floori(box.position.x / _ts), floori(box.end.x / _ts) + 1):
			var ij := Vector2i(ti, tj)
			if not _plots.has(ij):
				_plots[ij] = _read_plots(world, ij)
			for f: PackedVector2Array in _plots[ij]:
				# (f: a footprint's corners; near when the line comes within r of its edge or inside it)
				if Geometry2D.is_point_in_polygon(a, f) or Geometry2D.is_point_in_polygon(b, f):
					return true
				for k in f.size():
					var pa := f[k]
					var pb := f[(k + 1) % f.size()]
					var cp := Geometry2D.get_closest_points_between_segments(a, b, pa, pb)
					if (cp[0] as Vector2).distance_to(cp[1]) < r:
						return true
	return false

## Tile ij's houses, garden walls and piers as footprints (world corners), from its .inst file.
func _read_plots(world, ij: Vector2i) -> Array:
	var out: Array = []
	var path: String = world.tile_path(ij, ".inst")
	if not FileAccess.file_exists(path):
		return out
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 8:
		return out
	var raw := bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE)
	var org := Vector2(ij.x * _ts, ij.y * _ts)
	var o := 0
	var nt := raw.decode_u32(o)
	o += 4
	for _t in nt:
		var nl := raw.decode_u8(o)
		o += 1
		var nm := raw.slice(o, o + nl).get_string_from_utf8()
		o += nl
		var cnt := raw.decode_u32(o)
		var stride := raw.decode_u32(o + 4)
		o += 24
		var take := stride == 16 and (nm.begins_with("house_") or nm == "garden_wall" or nm == "garden_pier") and \
				not nm.begins_with("house_roof")
		if take:
			var data := raw.slice(o, o + cnt * stride * 4).to_float32_array()
			for i in cnt:
				var b := i * 16
				if (nm == "house_wall" or nm == "house_wall_flat") and absf(data[b + 15] - 0.6) < 0.05:
					continue      # (a paving slab or porch: scatter.gd WATER_BLANK)
				var c := Vector2(data[b + 3], data[b + 11]) + org
				var ax := Vector2(data[b], data[b + 8]) * 0.5
				var az := Vector2(data[b + 2], data[b + 10]) * 0.5
				if nm.contains(":"):
					# (a kit house: its model's box is not known here; a 9 x 9 m house and garden round its origin)
					ax = ax.normalized() * 4.5
					az = az.normalized() * 4.5
				out.append(PackedVector2Array([c - ax - az, c + ax - az, c + ax + az, c - ax + az]))
		o += cnt * stride * 4
	return out

## A line's points ([x, z, y]) cut where it crosses the edge of a visible lake: [{pts, skip}], skip = in the lake. Tested
## every `step` m (a river or stream: 4 m, a canal 1 m), each edge then found to within 1/32 of that.
func _split_at_lakes(pts: Array, step := 1.0) -> Array:
	var parts: Array = []
	var cur: Array = [pts[0]]
	var cf := _vis_lake_pt(pts[0])
	var cells: Dictionary = _lakes._any if _lakes != null else {}
	for k in range(1, pts.size()):
		var a: Array = pts[k - 1]
		var b: Array = pts[k]
		var ln := Vector2(a[0], a[1]).distance_to(Vector2(b[0], b[1]))
		if not cf:
			var any := false
			var ns := maxi(1, ceili(ln / 16.0))
			for i in ns + 1:
				var q := _lerp_pt(a, b, float(i) / float(ns))
				if cells.has(Vector2i(floori(float(q[0]) / WaterMap.CELL), floori(float(q[1]) / WaterMap.CELL))):
					any = true
					break
			if not any:
				cur.append(b)          # (no lake's cell here: nothing changes)
				continue
		var steps := maxi(1, ceili(ln / step))
		var prev := 0.0
		for s in range(1, steps + 1):
			var t := float(s) / float(steps)
			if _vis_lake_pt(_lerp_pt(a, b, t)) != cf:
				var lo := prev
				var hi := t
				for _i in 5:
					var m := (lo + hi) * 0.5
					if _vis_lake_pt(_lerp_pt(a, b, m)) == cf:
						lo = m
					else:
						hi = m
				var q := _lerp_pt(a, b, (lo + hi) * 0.5)
				cur.append(q)
				parts.append({"pts": cur, "skip": cf})
				cur = [q]
				cf = not cf
			prev = t
		cur.append(b)
	parts.append({"pts": cur, "skip": cf})
	return parts

## The canal segments grid (_split_crossings) and the road grid, once per plan.
func _crossing_prep(world, raw: Dictionary) -> void:
	_cgrid = {}
	var rivers: Array = raw.get("rivers", [])
	if _on.has("canal"):
		var kc: Dictionary = KINDS["canal"]
		for rv in rivers:
			if str(rv.get("kind", "")) != "canal":
				continue
			var band := float(rv.get("width", kc["width"])) * 0.5 + PAD + float(kc["sout"]) + CULVERT_GAP
			var pts: Array = rv.get("pts", [])
			for k in pts.size() - 1:
				var a := Vector2(pts[k][0], pts[k][1])
				var b := Vector2(pts[k + 1][0], pts[k + 1][1])
				var box := Rect2(a, Vector2.ZERO).expand(b).grow(band + 12.0)
				for cz in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
					for cx in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
						var c := Vector2i(cx, cz)
						if not _cgrid.has(c):
							_cgrid[c] = []
						_cgrid[c].append([a, b, band])
	if world._road_grid.is_empty():
		world._build_road_grid()

## Is a river or stream at p (nv its normal, rw its half width to the face) on the road or a side road: 2 its line, 1 a
## face only, 0 neither.
func _on_any_road(world, p: Vector2, nv: Vector2, rw: float) -> int:
	var arms = _agrid.get(Vector2i(floori(p.x / ARM_CELL), floori(p.y / ARM_CELL)))
	if arms == null and rw + 0.5 <= 3.0 and not world.on_road(p.x, p.y, rw + 0.5):
		return 0              # (nothing within the faces' reach; the road grid holds margins up to 3 m)
	var got := 0
	for o in [0.0, rw, -rw]:
		var q: Vector2 = p + nv * o
		var hit: bool = world.on_road(q.x, q.y, 0.3)
		var lst = _agrid.get(Vector2i(floori(q.x / ARM_CELL), floori(q.y / ARM_CELL)))
		if not hit and lst != null:
			for i: int in lst:
				var a: Dictionary = world._arm_polys[i]
				if (a["rect"] as Rect2).has_point(q) and Geometry2D.is_point_in_polygon(q, a["poly"]):
					hit = true
					break
		if hit:
			if o == 0.0:
				return 2
			got = 1
	return got

## Does a river or stream at p, its section reaching `reach` from its line, come onto a lined canal's strip + CULVERT_GAP?
func _on_canal(p: Vector2, reach: float) -> bool:
	var lst = _cgrid.get(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))
	if lst == null:
		return false
	for sg in lst:
		if Geometry2D.get_closest_point_to_segment(p, sg[0], sg[1]).distance_to(p) < float(sg[2]) + reach:
			return true
	return false

## (Chris, 20 Dec 2026: "keep the sides natural ... and only add sides when they go under the road") A river's or
## stream's piece cut into the stretches to wall and the rest, natural: [{pts, skip, why}], skip with "why": "natural".
## Walled: where its line goes under the road or a side road, CROSS_EXT (and FACE_EXT x its half width where a face is
## still on it) either side (a face along the verge alone is beside it; a stretch on it longer than CROSS_MAX: the map's
## line astray), or where its section comes onto a lined canal's strip (the junction culverts it there).
func _split_crossings(world, pts: Array, width: float, kind: String) -> Array:
	var n := pts.size()
	var cum := PackedFloat32Array([0.0])
	for k in range(1, n):
		cum.append(cum[k - 1] + Vector2(pts[k][0], pts[k][1]).distance_to(Vector2(pts[k - 1][0], pts[k - 1][1])))
	var total := cum[n - 1]
	var rw := width * 0.5 + PAD
	var ext := CROSS_EXT
	var fext := FACE_EXT * rw
	var reach := rw + float(KINDS[kind]["sout"])
	var hits := [[], []]          # samples s on a road / on a canal's strip
	var under := {}               # the road's samples where the line itself is on it
	for k in n - 1:
		var a := Vector2(pts[k][0], pts[k][1])
		var b := Vector2(pts[k + 1][0], pts[k + 1][1])
		var ln := cum[k + 1] - cum[k]
		if ln < 1e-4:
			continue
		var rd := _rnear.has(Vector2i(floori(a.x / ROAD_COARSE), floori(a.y / ROAD_COARSE))) or \
				_rnear.has(Vector2i(floori(b.x / ROAD_COARSE), floori(b.y / ROAD_COARSE)))
		var cn := not _cgrid.is_empty() and (_cgrid.has(Vector2i(floori(a.x / CELL), floori(a.y / CELL))) or
				_cgrid.has(Vector2i(floori(b.x / CELL), floori(b.y / CELL))))
		if not rd and not cn:
			continue
		var d := (b - a) / ln
		var nv := Vector2(-d.y, d.x)
		var steps := maxi(1, ceili(ln / CROSS_STEP))
		for i in steps + 1:
			var s := cum[k] + ln * float(i) / float(steps)
			var p := a + d * (s - cum[k])
			var on := _on_any_road(world, p, nv, rw) if rd else 0
			if on > 0:
				hits[0].append(s)
				if on == 2:
					under[hits[0].size() - 1] = true
			if cn and _on_canal(p, reach):
				hits[1].append(s)
	var wins: Array = []
	for h in 2:
		var hs: Array = hits[h]
		var i := 0
		while i < hs.size():
			var j := i
			while j + 1 < hs.size() and float(hs[j + 1]) - float(hs[j]) <= CROSS_STEP * 2.5:
				j += 1
			if h == 1:
				wins.append([float(hs[i]) - ext, float(hs[j]) + ext])
				i = j + 1
				continue
			# (on a road: only where the line itself goes under it, from its first to its last sample under it; the
			# faces' samples either side widen that by at most fext, so a river along the verge is not walled)
			var u0 := -1
			var u1 := -1
			for x in range(i, j + 1):
				if under.has(x):
					if u0 < 0:
						u0 = x
					u1 = x
			if u0 >= 0 and float(hs[u1]) - float(hs[u0]) <= CROSS_MAX and not _astray(world, pts, cum, float(hs[u0]), float(hs[u1]), ext + fext + 2.0):
				wins.append([maxf(float(hs[i]), float(hs[u0]) - fext) - ext, minf(float(hs[j]), float(hs[u1]) + fext) + ext])
			i = j + 1
	# (an end the builder cut by the road, hw + 12 from it, stays natural: a culvert headwall there stood alone in the
	# field, 10-15 m from the road)
	# merged, clipped to the piece; then the piece cut at their edges
	wins.sort_custom(func(x, y): return x[0] < y[0])
	var mw: Array = []
	for wv in wins:
		var w0 := clampf(float(wv[0]), 0.0, total)
		var w1 := clampf(float(wv[1]), 0.0, total)
		if w1 - w0 < 0.01:
			continue
		if not mw.is_empty() and w0 <= float(mw[-1][1]) + MIN_CROSS:
			mw[-1][1] = maxf(float(mw[-1][1]), w1)
		else:
			mw.append([w0, w1])
	# stretches shorter than MIN_CROSS between or at the ends fold into the walled side
	if not mw.is_empty():
		if float(mw[0][0]) < MIN_CROSS:
			mw[0][0] = 0.0
		if total - float(mw[-1][1]) < MIN_CROSS:
			mw[-1][1] = total
	if mw.is_empty():
		return [{"pts": pts, "skip": true, "why": "natural"}]
	var parts: Array = []
	var edges: Array = []         # where the state changes, in order
	for wv in mw:
		edges.append(float(wv[0]))
		edges.append(float(wv[1]))
	var cur: Array = [pts[0]]
	var walled := float(mw[0][0]) <= 0.0
	var ei := 0
	while ei < edges.size() and float(edges[ei]) <= 0.0:
		ei += 1
	for k in range(1, n):
		while ei < edges.size() and float(edges[ei]) < cum[k] and float(edges[ei]) < total:
			var es: float = edges[ei]
			var t := (es - cum[k - 1]) / maxf(cum[k] - cum[k - 1], 1e-6)
			var q := _lerp_pt(pts[k - 1], pts[k], clampf(t, 0.0, 1.0))
			cur.append(q)
			parts.append({"pts": cur, "skip": not walled, "why": "" if walled else "natural"})
			cur = [q]
			walled = not walled
			ei += 1
		cur.append(pts[k])
	parts.append({"pts": cur, "skip": not walled, "why": "" if walled else "natural"})
	return parts

## Does a line on the route from s0 to s1 (cum: its distances) come off it on the side it went on, not across: the map's
## line astray along the road (climb-bank-road-matlock's Derwent beside the A6), not a crossing. Each side is read `out`
## m before and after, or further out (ASTRAY_STEP at a time, up to ASTRAY_MAX) while the line is still on the road
## there. A side road's, or an end of the line before it is off the road: a crossing.
const ASTRAY_STEP := 4.0
const ASTRAY_MAX := 80.0
func _astray(world, pts: Array, cum: PackedFloat32Array, s0: float, s1: float, out: float) -> bool:
	var total := cum[cum.size() - 1]
	var sides: Array = []
	for sv: float in [s0, s1]:
		var c := _pt_on(pts, cum, sv)
		var i: int = world.nearest_sample(c.x, c.y)
		if i < 0 or not world.on_road(c.x, c.y, 0.3):
			return false          # (under a side road)
		var sd := 0.0
		var o := out
		while sd == 0.0:
			var sq := sv - o if sv == s0 else sv + o
			if sq < 0.0 or sq > total or o > out + ASTRAY_MAX:
				return false
			sd = _route_side(world, _pt_on(pts, cum, sq), i)
			o += ASTRAY_STEP
		sides.append(sd)
	return sides[0] == sides[1]

## Which side of the route p is (-1 / 1; route sample i near it), 0 = on the road (half width + margin).
static func _route_side(world, p: Vector2, i: int, margin := 0.5) -> float:
	var best := i
	var bd := INF
	for k in range(maxi(i - 120, 0), mini(i + 121, int(world.route_n))):
		var d := p.distance_squared_to(Vector2(world.route[k * 8], world.route[k * 8 + 2]))
		if d < bd:
			bd = d
			best = k
	var k0 := maxi(best - 1, 0)
	var k1 := mini(best + 1, int(world.route_n) - 1)
	var t := Vector2(world.route[k1 * 8] - world.route[k0 * 8], world.route[k1 * 8 + 2] - world.route[k0 * 8 + 2]).normalized()
	var off := p - Vector2(world.route[best * 8], world.route[best * 8 + 2])
	var lat := t.x * off.y - t.y * off.x
	if absf(lat) < float(world.route[best * 8 + 4]) + margin:
		return 0.0
	return signf(lat)

## The point s along a line's points (cum: their distances).
static func _pt_on(pts: Array, cum: PackedFloat32Array, s: float) -> Vector2:
	var n := cum.size()
	for k in range(1, n):
		if cum[k] >= s or k == n - 1:
			var t := clampf((s - cum[k - 1]) / maxf(cum[k] - cum[k - 1], 1e-6), 0.0, 1.0)
			return Vector2(pts[k - 1][0], pts[k - 1][1]).lerp(Vector2(pts[k][0], pts[k][1]), t)
	return Vector2(pts[0][0], pts[0][1])

## A river's or stream's points cut where it starts or stops floating: [{pts, skip}], skip = floating. Per point, the
## water's height over the higher bank (each bank the lower of its samples at FLOAT_AT past the face, rw from the
## line); over FLOAT_MAX floats. The map's levels lie well above the ground there (horseshoe-pass: ~35 m): walls would
## stand in the air. Stretches shorter than FLOAT_LEN take their neighbours' state (the shortest first), so the walls
## do not flicker on and off; the cut is half way between the last point of one state and the first of the other.
func _split_floating(pts: Array, rw: float, kd: Dictionary) -> Array:
	var n := pts.size()
	var fl: Array = []
	var st_of := PackedByteArray()        # per point: 0 walled, 1 floating, 2 steep
	for k in n:
		var a: Array = pts[maxi(k - 1, 0)]
		var b: Array = pts[mini(k + 1, n - 1)]
		var d := Vector2(float(b[0]) - float(a[0]), float(b[1]) - float(a[1])).normalized()
		var nv := Vector2(-d.y, d.x)
		var p := Vector2(float(pts[k][0]), float(pts[k][1]))
		var bank := -INF
		for sg in [-1.0, 1.0]:
			var lo := INF
			for du in FLOAT_AT:
				var q: Vector2 = p + nv * sg * (rw + du)
				var g := _ground(q.x, q.y)
				if not is_nan(g):
					lo = minf(lo, g)
			if lo < INF:
				bank = maxf(bank, lo)
		var fs := bank > -INF and float(pts[k][2]) - bank > FLOAT_MAX
		var stp := _steep(p, nv, float(pts[k][2]), rw, kd)
		if not stp and (k == 0 or k == n - 1):
			# (and on past the line's ends: a stream ending at a culvert under the road well above or below it)
			stp = _steep(p, d, float(pts[k][2]), rw, kd, [-1.0 if k == 0 else 1.0])
		st_of.append(1 if fs else (2 if stp else 0))
		fl.append(st_of[k] != 0)
	# stretches [first point, last point, state]; their lengths from cut to cut
	var cum := PackedFloat32Array([0.0])
	for k in range(1, n):
		cum.append(cum[k - 1] + Vector2(pts[k][0], pts[k][1]).distance_to(Vector2(pts[k - 1][0], pts[k - 1][1])))
	var st: Array = []
	for k in n:
		if st.is_empty() or bool(st[-1][2]) != bool(fl[k]):
			st.append([k, k, fl[k]])
		else:
			st[-1][1] = k
	while st.size() > 1:
		var best := -1
		var bl := INF
		for i in st.size():
			var a0: float = cum[st[i][0]] if i == 0 else (cum[st[i][0] - 1] + cum[st[i][0]]) * 0.5
			var a1: float = cum[st[i][1]] if i == st.size() - 1 else (cum[st[i][1]] + cum[st[i][1] + 1]) * 0.5
			if a1 - a0 < FLOAT_LEN and a1 - a0 < bl:
				bl = a1 - a0
				best = i
		if best < 0:
			break
		# flip it and merge it with its neighbours (which share the new state)
		var lo := maxi(best - 1, 0)
		var hi := mini(best + 1, st.size() - 1)
		var merged := [st[lo][0], st[hi][1], not bool(st[best][2])]
		for _i in hi - lo + 1:
			st.remove_at(lo)
		st.insert(lo, merged)
	# a skipped stretch is "floating" when any of its points floats, else "steep"
	var why := func(i: int) -> String:
		for k in range(st[i][0], st[i][1] + 1):
			if st_of[k] == 1:
				return "floating"
		return "steep"
	if st.size() == 1:
		return [{"pts": pts, "skip": bool(st[0][2]), "why": why.call(0) if bool(st[0][2]) else ""}]
	var parts: Array = []
	var cur: Array = []
	for i in st.size():
		for k in range(st[i][0], st[i][1] + 1):
			cur.append(pts[k])
		if i < st.size() - 1:
			var q := _lerp_pt(pts[st[i][1]], pts[st[i][1] + 1], 0.5)
			cur.append(q)
			parts.append({"pts": cur, "skip": bool(st[i][2]), "why": why.call(i) if bool(st[i][2]) else ""})
			cur = [q]
	parts.append({"pts": cur, "skip": bool(st[-1][2]), "why": why.call(st.size() - 1) if bool(st[-1][2]) else ""})
	return parts

## Is a river or stream at p (normal nv, water w) too far below or above the ground round it to wall: would the envelope
## (KC / KF from the coping, the bank's rise as _bank_rise has it) still have to move the ground more than ENV_MAX where
## it blends out (the last ENV_BLEND of REACH), or beside the road's texels (never edited)? A gorge (trough-of-bowland's
## river 18 m down, snake-pass's 200 m slot), or a stream along a steep valley side (holme-moss: one bank 26 m below):
## walls there leave cliffs in the ground, so the water keeps its old ribbon.
func _steep(p: Vector2, nv: Vector2, w: float, rw: float, kd: Dictionary, sides: Array = [-1.0, 1.0]) -> bool:
	var sout: float = kd["sout"]
	var road := _road_close(p, rw + sout + REACH + 4.0)
	for sg in sides:
		var nu: Vector2 = nv * sg
		var bs := PackedFloat32Array()
		for du in BANK_AT:
			var q: Vector2 = p + nu * (rw + sout + du)
			var g := _ground(q.x, q.y)
			if not is_nan(g):
				bs.append(g - w)
		var rise: float = kd["lo"]
		if not bs.is_empty():
			rise = clampf((bs[0] + bs[bs.size() - 1]) * 0.5, kd["lo"], kd["hi"])
		var cp := w + rise - GROUND_DROP
		var ex := 0.0 if road else REACH - ENV_BLEND
		var step := 2.0 if road else ENV_BLEND * 0.5
		while ex <= REACH + 0.001:
			var q: Vector2 = p + nu * (rw + sout + ex)
			var g := _ground(q.x, q.y)
			if not is_nan(g):
				var on := road and _pinned(q.x, q.y)
				if ex >= REACH - ENV_BLEND - 0.001 or on:
					var dv := maxf(g - (cp + KC * ex + (ROAD_RAISE if on else 0.0)), (cp - KF * ex) - g)
					if dv > ENV_MAX:
						return true
			ex += step
	return false

static func _lerp_pt(a: Array, b: Array, t: float) -> Array:
	return [lerpf(a[0], b[0], t), lerpf(a[1], b[1], t), lerpf(a[2], b[2], t)]

static func _plen(pts: Array) -> float:
	var s := 0.0
	for k in range(1, pts.size()):
		s += Vector2(pts[k][0], pts[k][1]).distance_to(Vector2(pts[k - 1][0], pts[k - 1][1]))
	return s

func _vis_lake_pt(p: Array) -> bool:
	return _vis_lake(float(p[0]), float(p[1]))

## In a lake whose water shows: inside its outline where the original ground lies below its level.
func _vis_lake(x: float, z: float) -> bool:
	if _lakes == null or _lakes.is_empty():
		return false
	var lv := _lakes.level_at(x, z)
	if is_nan(lv):
		return false
	var g := _ground(x, z)
	return not is_nan(g) and g < lv - 0.05

## Pieces (point arrays) whose ends meet within JOIN_EPS, chained in entry order: per chain [[piece, reversed], ...].
static func _chain(plist: Array) -> Array:
	var used := {}
	var chains: Array = []
	for i in plist.size():
		if used.has(i):
			continue
		used[i] = true
		var ch: Array = [[i, false]]
		for way in [1, -1]:
			while true:
				var end := _chain_end(plist, ch, way)
				var din := (end - _chain_end(plist, ch, way, 1)).normalized()
				var best := -1
				var rev := false
				var bd := JOIN_TURN
				# (the straightest piece on; none that turns back: two streams meeting at a confluence are two runs, not
				# one folded through it)
				for j in plist.size():
					if used.has(j):
						continue
					var p: Array = plist[j]
					if end.distance_to(Vector2(p[0][0], p[0][1])) <= JOIN_EPS:
						var dt := din.dot((Vector2(p[1][0], p[1][1]) - Vector2(p[0][0], p[0][1])).normalized())
						if dt > bd:
							bd = dt
							best = j
							rev = way == -1
					if end.distance_to(Vector2(p[-1][0], p[-1][1])) <= JOIN_EPS:
						var dt := din.dot((Vector2(p[-2][0], p[-2][1]) - Vector2(p[-1][0], p[-1][1])).normalized())
						if dt > bd:
							bd = dt
							best = j
							rev = way == 1
				if best < 0:
					break
				used[best] = true
				if way == 1:
					ch.append([best, rev])
				else:
					ch.push_front([best, rev])
		chains.append(ch)
	return chains

## The chain's end point that way (back: the point that many in from it on the end piece).
static func _chain_end(plist: Array, ch: Array, way: int, back := 0) -> Vector2:
	var c: Array = ch[-1] if way == 1 else ch[0]
	var p: Array = plist[c[0]]
	var at_last: bool = (not c[1]) if way == 1 else bool(c[1])
	var i: int = (p.size() - 1 - back) if at_last else back
	var q: Array = p[clampi(i, 0, p.size() - 1)]
	return Vector2(q[0], q[1])

## A chain's points in order, the shared point at each join once.
static func _chain_pts(plist: Array, ch: Array) -> Array:
	var out: Array = []
	for c in ch:
		var p: Array = (plist[c[0]] as Array).duplicate()
		if c[1]:
			p.reverse()
		for k in p.size():
			if k == 0 and not out.is_empty() and Vector2(out[-1][0], out[-1][1]).distance_to(Vector2(p[0][0], p[0][1])) < 0.5:
				continue
			out.append(p[k])
	return out

## 5.2 Canal pounds: chained canal pieces at least POUND_MIN long and level enough are lifted to field level (L = F - rise,
## F the 25th percentile of the field heights beside them), no lower than their highest builder level and no higher than
## the caps of the bridges over them (the builder's own headroom rule) or that level + 4 m. Bridges they pass under get
## the new water and bed levels (furniture.gd builds the arch from them).
func _pounds(world, out: Array) -> void:
	# (a line wholly in visible lakes is lake water, not part of a pound: only the lake parts of lines mostly outside
	# them chain on, so a pound runs across a short stretch of lake: Sogocycle r9, 15 m)
	var outside := {}
	for e in out:
		if e.has("skip") and not bool(e["skip"]):
			outside[int(e["src"])] = true
	var plist: Array = []
	var idx: Array = []
	for i in out.size():
		var kd: Dictionary = KINDS.get(str(out[i].get("kind", "")), {})
		if _on.has(str(out[i].get("kind", ""))) and bool(kd["lift"]) and out[i].has("skip") and outside.has(int(out[i]["src"])):
			plist.append(out[i]["pts"])
			idx.append(i)
	for ch in _chain(plist):
		var total := 0.0
		var level_ok := true
		var floor_y := -INF
		var verts := PackedVector2Array()
		var srcs: Array = []
		var width := 7.0
		var per_src := {}               # water.json entry -> [length, lowest, highest] (the level test is per entry)
		for c in ch:
			var p: Array = plist[c[0]]
			var e: Dictionary = out[idx[c[0]]]
			width = float(e.get("width", 7.0))
			var src := int(e["src"])
			if not srcs.has(src):
				srcs.append(src)
			var ln := _plen(p)
			total += ln
			var acc: Array = per_src.get(src, [0.0, INF, -INF])
			acc[0] += ln
			for q in p:
				acc[1] = minf(acc[1], float(q[2]))
				acc[2] = maxf(acc[2], float(q[2]))
				verts.append(Vector2(q[0], q[1]))
			per_src[src] = acc
			floor_y = maxf(floor_y, acc[2])
		for src in per_src:
			var acc: Array = per_src[src]
			if acc[2] - acc[1] > POUND_RANGE and (acc[2] - acc[1]) / maxf(acc[0], 1.0) > POUND_GRAD:
				level_ok = false
		srcs.sort()
		var rec := {"src": srcs, "length": total, "floor": floor_y, "lifted": false}
		pounds.append(rec)
		if total < POUND_MIN or not level_ok:
			rec["why"] = "short" if total < POUND_MIN else "not level"
			continue
		var rw := width * 0.5 + PAD
		var fs: Array = []
		for k in verts.size():
			var a := verts[maxi(k - 1, 0)]
			var b := verts[mini(k + 1, verts.size() - 1)]
			var d := (b - a).normalized()
			var nrm := Vector2(-d.y, d.x)
			var samp: Array = []
			for sg in [-1.0, 1.0]:
				for du in [4.0, 6.0, 8.0, 10.0]:
					var q: Vector2 = verts[k] + nrm * sg * (rw + du)
					var g := _ground(q.x, q.y)
					if is_nan(g) or world.on_road(q.x, q.y, 3.0) or _pinned(q.x, q.y) or _vis_lake(q.x, q.y):
						continue
					samp.append(g)
			if samp.size() >= 3:
				fs.append(_pct(samp, 0.30))
		if fs.size() < 3:
			rec["why"] = "no field"
			continue
		var F := _pct(fs, 0.25)
		var rise: float = KINDS["canal"]["rise"]
		var cap := floor_y + 4.0
		var head := 2.2 + 0.08 * width
		var capped: Array = []
		for b in world.bridges:
			if str(b.get("kind", "")) != "canal":
				continue
			var pos: Vector3 = world.pose_at(float(b["s"]))["pos"]
			if _near(verts, Vector2(pos.x, pos.z), 15.0):
				cap = minf(cap, float(b["road_y"]) - head)
				capped.append(b)
		var arm_caps: Array = []
		var V: PackedFloat32Array = world.junction_verts
		var cols: int = world.junction_cols
		var stv: int = world.junction_stride
		for arm in world.junction_arms:
			if not arm.has("bridges"):
				continue
			var rows := int(arm["rows"])
			var o := int(arm["offset"])
			if rows < 2 or (o + rows * cols) * stv > V.size():
				continue
			for br in arm["bridges"]:
				var ylo := INF
				var hit := false
				for r in rows:
					var w := V[(o + r * cols) * stv + 4]
					if w < float(br[0]) - 1.5 or w > float(br[1]) + 1.5:
						continue
					var bb := (o + r * cols + cols / 2) * stv
					ylo = minf(ylo, V[bb + 1])
					if _near(verts, Vector2(V[bb], V[bb + 2]), rw + 3.0):
						hit = true
				if hit and ylo < INF:
					cap = minf(cap, ylo - head)
					arm_caps.append(br)
		rec["F"] = F
		rec["cap"] = cap
		if cap < floor_y - 0.05:
			rec["why"] = "capped below its own level"
			continue
		var L := floorf(clampf(F - rise, floor_y, cap) * 100.0) / 100.0
		rec["L"] = L
		rec["lifted"] = true
		for c in ch:
			for q in plist[c[0]]:
				q[2] = L
		for b in capped:
			b["water_y"] = L
			b["bed_y"] = L - float(KINDS["canal"]["D"])
		for br in arm_caps:
			br[2] = L
		stats["pounds"] += 1
		(stats["lifted"] as Array).append(L)

static func _near(verts: PackedVector2Array, p: Vector2, r: float) -> bool:
	var r2 := r * r
	for k in range(1, verts.size()):
		var a := verts[k - 1]
		var ab := verts[k] - a
		var l2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
		if p.distance_squared_to(a + ab * t) <= r2:
			return true
	return false

static func _pct(vals: Array, q: float) -> float:
	var v := vals.duplicate()
	v.sort()
	var f := q * float(v.size() - 1)
	var i := floori(f)
	return lerpf(float(v[i]), float(v[mini(i + 1, v.size() - 1)]), f - float(i))

## 5.4-5.6 Runs: the unskipped pieces of each walled kind chained; shorter than MIN_RUN keep their plain ribbon. Then
## the junctions (lesser waters cut back: _junctions), the ends, the segment grids and the wall breaks.
func _runs(world, out: Array) -> void:
	var made: Array = []
	for kind in KINDS:
		if not _on.has(kind):
			continue
		var plist: Array = []
		var idx: Array = []
		for i in out.size():
			if str(out[i].get("kind", "")) == kind and out[i].has("skip") and not bool(out[i]["skip"]):
				plist.append(out[i]["pts"])
				idx.append(i)
		var jobs: Array = []
		for ch in _chain(plist):
			var pts := _chain_pts(plist, ch)
			if pts.size() < 2 or _plen(pts) < _min_run(kind):
				stats["short"] += 1
				continue
			jobs.append([pts, ch, float(out[idx[ch[0][0]]].get("width", KINDS[kind]["width"]))])
		var rs: Array = []
		rs.resize(jobs.size())
		for i in jobs.size():
			rs[i] = _make_run(world, jobs[i][0], kind, jobs[i][2])
		for i in jobs.size():
			var r: Dictionary = rs[i]
			_place(world, r)
			var own: Array = []
			var src := INF
			for c in jobs[i][1]:
				own.append(idx[c[0]])
				src = minf(src, float(out[idx[c[0]]].get("src", 0)))
			r["own"] = own
			r["prio"] = _prio(kind, float(jobs[i][2]), src)
			made.append(r)
	_junctions(world, made, out)
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		for i in r["own"]:
			if not out[i].has("run"):
				out[i]["run"] = ri
		stats["runs"] += 1
		stats["km"] += float(r["cum"][-1]) / 1000.0
		stats["kind_km"][r["kind"]] += float(r["cum"][-1]) / 1000.0
		if stats["cross"].has(r["kind"]):
			stats["cross"][r["kind"]][0] += 1
			stats["cross"][r["kind"]][1] += float(r["cum"][-1])
	# a lined water culverted away whole: no ribbon of its own (water.gd draws only runs for pieces with "run")
	for r in made:
		for i in r["own"]:
			if not out[i].has("run"):
				out[i]["run"] = -1
	# the segment grids (zone_at, strip_top_at, stamp_base; the bands: wall clipping)
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		var P: PackedVector2Array = r["P"]
		var band := float(r["rw"]) + float(r["cope"]) + 0.5
		for k in P.size() - 1:
			_grid_add(_grid, _seg_box(r, k), (ri << 16) | k)
			_grid_add(_bgrid, Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(band * MITRE_MAX), (ri << 16) | k)
	for ri in runs.size():
		var clear := _clear_segs(world, runs[ri], ri)
		var kp := [_keep_side(world, ri, 0, clear), _keep_side(world, ri, 1, clear)]
		runs[ri]["keep"] = [kp[0][0], kp[1][0]]
		stats["breaks"] += int(kp[0][1]) + int(kp[1][1])
	# short pieces of a walled kind (their own ribbons) lying on a run's coping or strip: culverted under it, not drawn
	# (a kind left unwalled by --banks= keeps its ribbons)
	for e in out:
		if e.has("run") or bool(e.get("skip", false)) or (e.get("pts", []) as Array).size() < 2 or not _on.has(str(e.get("kind", ""))):
			continue
		for q in e["pts"]:
			var z := zone_at(float(q[0]), float(q[1]))
			if z == Z_COPING or z == Z_GRAVEL or z == Z_GRASS:
				e["run"] = -1
				stats["hidden"] += 1
				break

## The shortest run kept: a crossing's pieces (CROSS_EXT past a road) are short by design.
static func _min_run(kind: String) -> float:
	return MIN_CROSS if bool(KINDS[kind]["cross"]) else MIN_RUN

static func _grid_add(grid: Dictionary, box: Rect2, code: int) -> void:
	for cz in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
		for cx in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
			var c := Vector2i(cx, cz)
			var lst: PackedInt32Array = grid.get(c, PackedInt32Array())
			lst.append(code)
			grid[c] = lst

static func _grid_add_cells(grid: Dictionary, box: Rect2, cell: float, code: int) -> void:
	for cz in range(floori(box.position.y / cell), floori(box.end.y / cell) + 1):
		for cx in range(floori(box.position.x / cell), floori(box.end.x / cell) + 1):
			var c := Vector2i(cx, cz)
			var lst: PackedInt32Array = grid.get(c, PackedInt32Array())
			lst.append(code)
			grid[c] = lst

## 5.4.4 rank: canal > river > stream; then the wider; then the lower water.json index. The greater is the parent.
static func _prio(kind: String, width: float, src: float) -> float:
	return float(KINDS[kind]["rank"]) * 1.0e9 + roundf(width * 100.0) * 1.0e4 - src

## Wall breaks of run ri along each side: [[s0, s1], ...] (see _blocked); each boundary found to 0.03 m.
## One side of _keep (clear: _clear_segs): [pieces, breaks].
func _keep_side(world, ri: int, side: int, clear: PackedByteArray) -> Array:
	var r: Dictionary = runs[ri]
	var cum: PackedFloat32Array = r["cum"]
	var sg := 1.0 if side == 0 else -1.0
	var pieces: Array = []
	var breaks := 0
	var s := 0.0
	var total := cum[cum.size() - 1]
	var blocked := _blocked(world, r, 0.0, sg, ri)
	var start := 0.0 if not blocked else -1.0
	while s < total:
		if not blocked:
			s = _skip_clear(cum, clear, s, total)
			if s >= total:
				break
		var s2 := minf(s + 0.5, total)
		var b2 := _blocked(world, r, s2, sg, ri)
		if b2 != blocked:
			var lo := s
			var hi := s2
			for _i in 4:
				var m := (lo + hi) * 0.5
				if _blocked(world, r, m, sg, ri) == blocked:
					lo = m
				else:
					hi = m
			var edge := (lo + hi) * 0.5
			if blocked:
				start = edge
			else:
				pieces.append([start, edge])
				breaks += 1
			blocked = b2
		s = s2
	if not blocked:
		pieces.append([start, total])
	return [pieces, breaks]

## Segments of run ri where nothing can break a wall (_blocked: no road, side road, visible lake or other run's band
## near either side's points), 1 each.
func _clear_segs(world, r: Dictionary, ri: int) -> PackedByteArray:
	if world._road_grid.is_empty():
		world._build_road_grid()
	var P: PackedVector2Array = r["P"]
	var arms: Array = r["arms"]
	var grow := (float(r["rw"]) + maxf(float(r["cope"]), float(r["sout"]))) * MITRE_MAX + 1.5
	var out := PackedByteArray()
	out.resize(P.size() - 1)
	for k in P.size() - 1:
		var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(grow)
		out[k] = 1 if _box_clear(world, box, arms[mini(k, arms.size() - 1)], ri, true) else 0
	return out

## Nothing in the box for _blocked (roads with `road`, side roads in `near`, visible lakes, bands of runs but ri) or
## _cut_at (`road` false; the bands: the junction grid there, checked by the caller).
func _box_clear(world, box: Rect2, near: Array, ri: int, road: bool) -> bool:
	for a in near:
		if (a["rect"] as Rect2).grow(1.5).intersects(box):
			return false
	if not road:
		return true
	if _lakes != null and not _lakes.is_empty() and _lakes.near_box(box):
		return false
	var rc: float = WorldData.ROAD_CELL
	for cz in range(floori(box.position.y / rc), floori(box.end.y / rc) + 1):
		for cx in range(floori(box.position.x / rc), floori(box.end.x / rc) + 1):
			var cell = world._road_grid.get(Vector2i(cx, cz))
			if cell == null:
				continue
			# (on_road(p, 0.5): a sample of p's cell within its half width + 0.7 of p)
			for i in (cell as Array):
				var b: int = int(i) * 8
				var lim: float = world.route[b + 4] + 0.71
				var dx := maxf(maxf(box.position.x - world.route[b], world.route[b] - box.end.x), 0.0)
				var dz := maxf(maxf(box.position.y - world.route[b + 2], world.route[b + 2] - box.end.y), 0.0)
				if dx * dx + dz * dz < lim * lim:
					return false
	for cz in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
		for cx in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
			var lst = _bgrid.get(Vector2i(cx, cz))
			if lst == null:
				continue
			for code: int in lst:
				if code >> 16 != ri:
					return false
	return true

## The walks along a run (_keep, _cut_spans) test every 0.5 m: from sample s, step over the samples that lie on clear
## segments (nothing changes there) to the last sample before the next segment that is not.
static func _skip_clear(cum: PackedFloat32Array, clear: PackedByteArray, s: float, total: float) -> float:
	var ns := clear.size()
	var k := clampi(cum.bsearch(minf(s + 0.5, total), true) - 1, 0, ns - 1)
	var j := k
	while j < ns and clear[j] == 1:
		j += 1
	if j == k:
		return s
	if j == ns:
		return total
	return maxf(s, floorf(cum[j] / 0.5) * 0.5)

## 5.4.4 Junctions. Runs in rank order (parents first); each lesser run is cut where any of its section (the water, the
## faces, the strips' edges) comes within a greater run's strip + CULVERT_GAP, or its water or walls within ARM_GAP of a
## side road with no bridge (a river or stream): a culvert at each cut. Where both are OPEN_W wide or more the lesser one
## runs on into the greater's water (OPEN_IN past its face) and the walls are clipped round the mouth (_blocked); end to
## end they are joined as before (END_CUT). A run crossing through is split, culverted on both sides. Fills `runs`.
func _junctions(world, made: Array, out: Array) -> void:
	var order: Array = range(made.size())
	order.sort_custom(func(a, b): return float(made[a]["prio"]) > float(made[b]["prio"]))
	var jg := {}                  # cell -> PackedInt32Array (run << 16 | segment) of the runs placed so far
	for oi in order:
		var r: Dictionary = made[oi]
		var spans := _cut_spans(world, r, jg)
		var total: float = r["cum"][-1]
		var pieces: Array = []    # [a, b, end at a, end at b]
		var at := 0.0
		var et := -1
		for sp in spans:
			if sp[0] > at:
				pieces.append([at, sp[0], et, sp[2]])
			at = sp[1]
			et = sp[2]
			stats["culvert_km"] += (float(sp[1]) - float(sp[0])) / 1000.0
		if at < total:
			pieces.append([at, total, et, -1])
		for pc in pieces:
			var t: Dictionary = r
			if float(pc[1]) - float(pc[0]) >= _min_run(r["kind"]) and not (pc[0] <= 0.0 and pc[1] >= total):
				t = _settle(world, r, pc, jg)
			var ln := float(pc[1]) - float(pc[0])
			# too short for walls, or a short piece culverted at both ends (two headwalls facing each other): culverted
			# with them (no walls, no ribbon)
			if ln < _min_run(r["kind"]) or (ln < CULVERT_PIECE and int(pc[2]) == END_CULVERT and int(pc[3]) == END_CULVERT):
				stats["short"] += 1
				stats["culvert_km"] += maxf(ln, 0.0) / 1000.0
				continue
			t["ends"] = [pc[2], pc[3]]
			_ends(world, t, out)
			var ri := runs.size()
			runs.append(t)
			var P: PackedVector2Array = t["P"]
			var grow := (float(t["rw"]) + float(t["sout"]) + CULVERT_GAP) * MITRE_MAX + 20.0      # (+ the lesser's section)
			for k in P.size() - 1:
				var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(grow)
				if k == 0 or k == P.size() - 2:
					box = box.grow(float(t["sout"]) + REACH)      # (a clipped end's trench carried on)
				_grid_add(jg, box, (ri << 16) | k)

## The stretches of r to cut: [[s0, s1, end type at the cut], ...] in order (each boundary found to 0.03 m).
func _cut_spans(world, r: Dictionary, jg: Dictionary) -> Array:
	var total: float = r["cum"][-1]
	var cum: PackedFloat32Array = r["cum"]
	# segments whose centre line meets no cell of the junction grid and no side road with no bridge: never cut
	var P: PackedVector2Array = r["P"]
	var arms: Array = r["arms"]
	var clear := PackedByteArray()
	clear.resize(P.size() - 1)
	for k in P.size() - 1:
		var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1])
		var ok := true
		for cz in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
			for cx in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
				if jg.has(Vector2i(cx, cz)):
					ok = false
		if ok and r["kind"] != "canal":
			var near: Array = []
			for a in arms[mini(k, arms.size() - 1)]:
				if not bool(a.get("bridged", false)):
					near.append(a)
			# (a narrow stream: the road too, _cut_at)
			ok = _box_clear(world, box.grow(float(r["rw"]) * MITRE_MAX + ARM_GAP + 0.5), near, -1,
					r["kind"] == "stream" and float(r["width"]) < CULVERT_W)
		clear[k] = 1 if ok else 0
	var spans: Array = []
	var s := 0.0
	var cur := _cut_at(world, r, 0.0, jg)
	var start := 0.0
	while s < total:
		if cur < 0:
			s = _skip_clear(cum, clear, s, total)
			if s >= total:
				break
		var s2 := minf(s + 0.5, total)
		var c2 := _cut_at(world, r, s2, jg)
		if (c2 >= 0) != (cur >= 0):
			var lo := s
			var hi := s2
			for _i in 4:
				var m := (lo + hi) * 0.5
				if (_cut_at(world, r, m, jg) >= 0) == (cur >= 0):
					lo = m
				else:
					hi = m
			var edge := (lo + hi) * 0.5
			if cur >= 0:
				spans.append([start, edge, cur])
			else:
				start = edge
			cur = c2
		elif c2 > cur:
			cur = c2                  # (a culvert anywhere in a stretch makes it a culvert)
		s = s2
	if cur >= 0:
		spans.append([start, total, cur])
	return spans

## Is r cut at s: END_CULVERT, END_MEET, or -1.
func _cut_at(world, r: Dictionary, s: float, jg: Dictionary) -> int:
	var f := frame_at(r, s)
	var c: Vector2 = f[1]
	var m: Vector2 = f[2]
	var rw: float = r["rw"]
	var res := -1
	var lst = jg.get(Vector2i(floori(c.x / CELL), floori(c.y / CELL)))
	if lst != null:
		var lat: Array = [0.0, rw, -rw, rw + float(r["sout"]), -rw - float(r["sout"])]
		var opens := {}           # greater run -> nearest distances of the centre and both faces (open junctions)
		for code: int in lst:
			var p: Dictionary = runs[code >> 16]
			var k := code & 0xffff
			var P: PackedVector2Array = p["P"]
			var a := P[k]
			var ab := P[k + 1] - a
			var l2 := maxf(ab.length_squared(), 1e-9)
			if float(r["width"]) >= OPEN_W and float(p["width"]) >= OPEN_W:
				# open: (not past the greater's ends: end to end they join)
				var ds: Array = opens.get(code >> 16, [INF, INF, INF])
				for i in 3:
					var q := c + m * float(lat[i])
					var t := (q - a).dot(ab) / l2
					if (k == 0 and t < 0.0) or (k == P.size() - 2 and t > 1.0):
						continue
					ds[i] = minf(ds[i], q.distance_to(a + ab * clampf(t, 0.0, 1.0)))
				opens[code >> 16] = ds
				continue
			var lim := float(p["rw"]) + float(p["sout"]) + CULVERT_GAP
			# (past a clipped end the greater's trench and strips are carried on sout + REACH)
			var ext := (float(p["sout"]) + REACH) / sqrt(l2)
			var t0 := -ext if k == 0 and int(p["ends"][0]) == END_CLIP else 0.0
			var t1 := 1.0 + ext if k == P.size() - 2 and int(p["ends"][1]) == END_CLIP else 1.0
			for o: float in lat:
				var q := c + m * o
				var t2 := clampf((q - a).dot(ab) / l2, t0, t1)
				if q.distance_squared_to(a + ab * t2) < lim * lim:
					return END_CULVERT
		# open: the lesser's whole section inside the greater's water (so its square end leaves no dry corner on the
		# acute side), or its centre OPEN_IN inside it where the greater is the narrower
		for pj in opens:
			var ds: Array = opens[pj]
			var prw := float(runs[pj]["rw"])
			if maxf(ds[0], maxf(ds[1], ds[2])) < prw - 0.1 or (ds[0] < prw - OPEN_IN and float(runs[pj]["width"]) < float(r["width"])):
				res = END_MEET
	if r["kind"] == "stream" and float(r["width"]) < CULVERT_W:
		for o: float in [0.0, rw, -rw]:
			var q := c + m * o
			if world.on_road(q.x, q.y, ARM_GAP) and not _bridged_at(world, q):
				return END_CULVERT
	if r["kind"] != "canal":
		var near: Array = r["arms"][mini(f[0], (r["arms"] as Array).size() - 1)]
		for arm in near:
			if bool(arm.get("bridged", false)):
				continue
			for o: float in [0.0, rw, -rw]:
				var q := c + m * o
				for d in [Vector2.ZERO, Vector2(ARM_GAP, 0), Vector2(-ARM_GAP, 0), Vector2(0, ARM_GAP), Vector2(0, -ARM_GAP)]:
					if world.on_arms([arm], q.x + d.x, q.y + d.y):
						return END_CULVERT
	return res

## Is the road at p on one of the builder's bridges (world.bridges' s0..s1, 2 m either way)?
func _bridged_at(world, p: Vector2) -> bool:
	var i: int = world.nearest_sample(p.x, p.y)
	if i < 0:
		return false
	var s := float(i) * float(world.spacing)
	for br in world.bridges:
		if s >= float(br.get("s0", br["s"])) - 2.0 and s <= float(br.get("s1", br["s"])) + 2.0:
			return true
	return false

## Piece pc ([a, b, end at a, end at b]) of r cut out (_trim). Its new end sections are square, not the mitred ones
## _cut_spans walked, so near each cut end its own sections are walked again (every 0.25 m over the end segment, 10 m
## at least) and the cut moved on past any that still comes too near (climb-bank-road-matlock's stream into the river:
## 0.46 m too near). Moves pc's ends; returns the piece.
func _settle(world, r: Dictionary, pc: Array, jg: Dictionary) -> Dictionary:
	var t := _trim(world, r, pc[0], pc[1])
	for _i in 6:
		var moved := false
		var cum: PackedFloat32Array = t["cum"]
		var ln := cum[cum.size() - 1]
		for e in 2:
			if int(pc[2 + e]) < 0 or ln < _min_run(r["kind"]):
				continue
			var reach := maxf(10.0, (cum[1] - cum[0]) if e == 0 else (ln - cum[cum.size() - 2]))
			var bad := -1.0
			var s := 0.0
			while s <= minf(reach, ln * 0.5):
				if _cut_at(world, t, s if e == 0 else ln - s, jg) == END_CULVERT:
					bad = s
				s += 0.25
			if bad >= 0.0:
				if e == 0:
					pc[0] = float(pc[0]) + bad + 0.25
				else:
					pc[1] = float(pc[1]) - bad - 0.25
				moved = true
		if not moved or float(pc[1]) - float(pc[0]) < _min_run(r["kind"]):
			break
		t = _trim(world, r, pc[0], pc[1])
	return t

## Run r cut to a..b along it (a culvert or a split): the frames, levels, copings and strips between, new vertices at
## the cuts (their mitres square to the line), the side roads again.
func _trim(world, r: Dictionary, a: float, b: float) -> Dictionary:
	var cum: PackedFloat32Array = r["cum"]
	var n := cum.size()
	var acc := {"P": [], "W": [], "T": [], "M": [], "C": [[], []], "S": [[], []], "C0": [[], []]}
	var fa := frame_at(r, a)
	var fb := frame_at(r, b)
	if a <= 0.0:
		_trim_add(acc, r, 0, 0.0, false)
	else:
		_trim_add(acc, r, fa[0], fa[3], true)
	for k in n:
		if cum[k] > a + 0.05 and cum[k] < b - 0.05:
			_trim_add(acc, r, k, 0.0, false)
	if b >= cum[n - 1]:
		_trim_add(acc, r, n - 1, 0.0, false)
	else:
		_trim_add(acc, r, fb[0], fb[3], true)
	var t := r.duplicate()
	var P2 := PackedVector2Array(acc["P"])
	var cum2 := PackedFloat32Array([0.0])
	var D2 := PackedVector2Array()
	for k in range(1, P2.size()):
		cum2.append(cum2[k - 1] + P2[k].distance_to(P2[k - 1]))
		D2.append((P2[k] - P2[k - 1]).normalized())
	t["P"] = P2
	t["W"] = PackedFloat32Array(acc["W"])
	t["T"] = PackedVector2Array(acc["T"])
	t["M"] = PackedVector2Array(acc["M"])
	for key in ["C", "S", "C0"]:
		t[key] = [PackedFloat32Array(acc[key][0]), PackedFloat32Array(acc[key][1])]
	t["cum"] = cum2
	t["D"] = D2
	t["arms"] = _arms(world, P2, float(r["rw"]), float(r["sout"]))
	return t

## One vertex of a trimmed run: at u along segment k (square: a cut, its mitre square to the segment).
static func _trim_add(acc: Dictionary, r: Dictionary, k: int, u: float, square: bool) -> void:
	var n := (r["P"] as PackedVector2Array).size()
	var k1 := mini(k + 1, n - 1)
	acc["P"].append((r["P"][k] as Vector2).lerp(r["P"][k1], u))
	acc["W"].append(lerpf(r["W"][k], r["W"][k1], u))
	if square:
		var d: Vector2 = r["D"][mini(k, n - 2)]
		acc["T"].append(d)
		acc["M"].append(Vector2(-d.y, d.x))
	else:
		acc["T"].append(r["T"][k])
		acc["M"].append(r["M"][k])
	for key in ["C", "S", "C0"]:
		for side in 2:
			acc[key][side].append(lerpf(r[key][side][k], r[key][side][k1], u))

## Side roads near each segment (wall breaks, culverts, towpath room).
func _arms(world, P: PackedVector2Array, rw: float, sout: float) -> Array:
	var arms: Array = []
	var polys: Array = world._arm_polys
	for k in P.size() - 1:
		var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(rw + sout + 13.0)
		var near: Array = []
		var seen := {}
		for cz in range(floori(box.position.y / ARM_CELL), floori(box.end.y / ARM_CELL) + 1):
			for cx in range(floori(box.position.x / ARM_CELL), floori(box.end.x / ARM_CELL) + 1):
				var lst = _agrid.get(Vector2i(cx, cz))
				if lst != null:
					for i: int in lst:
						seen[i] = true
		if not seen.is_empty():
			var ids: Array = seen.keys()
			ids.sort()
			for i: int in ids:
				if (polys[i]["rect"] as Rect2).intersects(box):
					near.append(polys[i])
		arms.append(near)
	return arms

func _make_run(world, pts: Array, kind: String, width: float) -> Dictionary:
	var kd: Dictionary = KINDS[kind]
	var n := pts.size()
	var P := PackedVector2Array()
	var W := PackedFloat32Array()
	for q in pts:
		P.append(Vector2(q[0], q[1]))
		W.append(float(q[2]))
	var cum := PackedFloat32Array([0.0])
	var D := PackedVector2Array()
	for k in range(1, n):
		cum.append(cum[k - 1] + P[k].distance_to(P[k - 1]))
		D.append((P[k] - P[k - 1]).normalized())
	var T := PackedVector2Array()
	var M := PackedVector2Array()
	for k in n:
		var da := D[maxi(k - 1, 0)]
		var db := D[mini(k, n - 2)]
		var t := (da + db).normalized()
		if t.length_squared() < 0.5:
			t = db
		T.append(t)
		var nv := Vector2(-t.y, t.x)
		M.append(nv / clampf(nv.dot(Vector2(-db.y, db.x)), 1.0 / MITRE_MAX, 1.0))
	var rw := width * 0.5 + PAD
	var sout: float = kd["sout"]
	var r := {"kind": kind, "P": P, "W": W, "cum": cum, "D": D, "T": T, "M": M, "rw": rw, "bed": float(kd["D"]),
		"cope": float(kd["cope"]), "gravel": float(kd["gravel"]), "sout": sout, "tow": -1, "width": width}
	# 5.5 copings: the canal's rise, a river's or stream's from its banks (_bank_rise); the road-side rule (up to the
	# road's ground where it comes near, the strip narrowed to stop short of it); the slope limit along the run (wing walls)
	var C: Array = []
	var S: Array = []
	var C0: Array = []
	var arms := _arms(world, P, rw, sout)
	# (5.5.3 the road's texels are sought only at vertices with the route or a side road this near: the rest have none)
	var rd := PackedByteArray()
	for k in n:
		var by := _road_close(P[k], rw + sout + ROAD_REACH + 14.0)
		by = by or not (arms[maxi(k - 1, 0)] as Array).is_empty() or not (arms[mini(k, n - 2)] as Array).is_empty()
		rd.append(1 if by else 0)
	for side in 2:
		var cs := PackedFloat32Array()
		var ss := PackedFloat32Array()
		var sg := 1.0 if side == 0 else -1.0
		var rise := PackedFloat32Array()
		if kd.has("lo"):
			rise = _bank_rise(world, P, W, T, rw, sout, sg, float(kd["lo"]), float(kd["hi"]), rd)
		var c0s := PackedFloat32Array()
		for k in n:
			var c0 := W[k] + (rise[k] if not rise.is_empty() else float(kd["rise"]))
			c0s.append(c0)
			var nu := Vector2(-T[k].y, T[k].x) * sg
			var gmax := -INF
			var dmin := INF
			var du := 0.0 if rd[k] == 1 else INF
			while du <= sout + ROAD_REACH + 0.001:
				for al in [-2.0, 0.0, 2.0]:
					var q: Vector2 = P[k] + nu * (rw + du) + T[k] * al
					if _pinned(q.x, q.y):
						gmax = maxf(gmax, _ground(q.x, q.y))
						dmin = minf(dmin, du)
				du += 0.5
			if gmax > -INF:
				cs.append(clampf(gmax + 0.03, c0, c0 + ROAD_RAISE))
				ss.append(clampf(dmin - 0.3, S_FLOOR, sout))
			else:
				cs.append(c0)
				ss.append(sout)
		# (a canal's pound is level: its coping itself; a river's or stream's falls with its water, so only the road-side
		# rule's raise is limited, or a steep stream's walls would stand metres above it: snake-pass, 49 m)
		var base := PackedFloat32Array() if not kd.has("lo") else c0s
		for k in range(1, n):
			var b0 := 0.0 if base.is_empty() else base[k] - base[k - 1]
			cs[k] = maxf(cs[k], cs[k - 1] + b0 - SLOPE * (cum[k] - cum[k - 1]))
		for k in range(n - 2, -1, -1):
			var b1 := 0.0 if base.is_empty() else base[k] - base[k + 1]
			cs[k] = maxf(cs[k], cs[k + 1] + b1 - SLOPE * (cum[k + 1] - cum[k]))
		C.append(cs)
		S.append(ss)
		C0.append(c0s)
	r["C"] = C
	r["S"] = S
	r["C0"] = C0         # (the copings before the road-side rule and slope limit: the tests)
	r["arms"] = arms
	# 5.6 the towpath on the side with more room (the road side is cramped); ties to side 0. Departure: one side per run
	# (the spec scores each stretch between bridge breaks, with hysteresis).
	if float(kd["gravel"]) > 0.0:
		var score := [0.0, 0.0]
		for side in 2:
			var sg := 1.0 if side == 0 else -1.0
			for k in n:
				var nu := Vector2(-T[k].y, T[k].x) * sg
				var free := 12.0
				var du := 0.5
				var near: Array = arms[mini(k, n - 2)]
				while du < 12.0:
					var q: Vector2 = P[k] + nu * (rw + du)
					if _pinned(q.x, q.y) or (not near.is_empty() and world.on_arms(near, q.x, q.y)) or _vis_lake(q.x, q.y):
						free = du
						break
					du += 0.5
				score[side] += free
		r["tow"] = 0 if score[0] >= score[1] else 1
		r["score"] = score
	r["mid"] = P[n / 2]
	return r

## Brick and coping by place (rivers and streams: bank_mesh.gd takes the field-wall stone at `mid`, and its tint).
func _place(world, r: Dictionary) -> void:
	var mid: Vector2 = r["mid"]
	r["tint"] = COPE_DEFAULT
	r["blue"] = false
	if world.regions != null:
		r["tint"] = COPE_TINT.get(str(world.regions.stone_at(mid.x, mid.y)), COPE_DEFAULT)
		r["blue"] = str(world.regions.region_at(mid.x, mid.y).get("id", "")) in BLUE_REGIONS

## The ends of run r not set by its junctions: cut where a floating part or another lined run goes on (no edits there /
## its own profile: carried on, this one's would lie over that one's banks: curbar-edge's short canal into a stream 2.8 m
## lower); clip where the water goes on (a visible lake, off the tiles, another water's end, the corridor's edge); a
## culvert where a river or stream ends by the road (the builder cut it there); else a box end. A lesser water culverted
## behind this one's end (_junctions) does not count as going on.
func _ends(world, r: Dictionary, out: Array) -> void:
	var P: PackedVector2Array = r["P"]
	var own: Array = r["own"]
	var ends: Array = r["ends"]
	for e in 2:
		if int(ends[e]) >= 0:
			stats["ends"][int(ends[e])] += 1
			continue
		var p := P[0] if e == 0 else P[P.size() - 1]
		var cut := false
		var other := false
		var fl_near := false      # a floating or steep part within a clipped end's reach (past a short lake crossing: the
		                          # trench carried on would run on under its ribbon)
		var reach := float(r["sout"]) + REACH
		for i in out.size():
			var oth: Array = out[i].get("pts", [])
			if oth.size() < 2 or own.has(i):
				continue
			if str(out[i].get("why", "")) in ["floating", "steep", "natural"] and (p.distance_to(Vector2(oth[0][0], oth[0][1])) <= reach or \
					p.distance_to(Vector2(oth[-1][0], oth[-1][1])) <= reach):
				fl_near = true
			if not (p.distance_to(Vector2(oth[0][0], oth[0][1])) <= JOIN_EPS or p.distance_to(Vector2(oth[-1][0], oth[-1][1])) <= JOIN_EPS):
				continue
			var kind := str(out[i].get("kind", ""))
			var lined: bool = _on.has(kind) and out[i].has("skip") and not bool(out[i]["skip"])
			if lined:
				var ow := float(out[i].get("width", KINDS[kind]["width"]))
				var culverted: bool = (ow < OPEN_W or float(r["width"]) < OPEN_W) and \
						_prio(kind, ow, float(out[i].get("src", 0))) < float(r["prio"])
				if culverted:
					continue
			if lined or str(out[i].get("why", "")) in ["floating", "steep", "natural"]:
				cut = true
				break
			other = true
		var clip := _vis_lake(p.x + 3.0, p.y) or _vis_lake(p.x - 3.0, p.y) or _vis_lake(p.x, p.y + 3.0) or _vis_lake(p.x, p.y - 3.0)
		var lake_clip := clip
		for dx in [-20.0, 20.0]:
			for dz in [-20.0, 20.0]:
				if not _hi.has(Vector2i(floori((p.x + dx) / _ts), floori((p.y + dz) / _ts))):
					clip = true
		var et := END_FREE
		if cut or (lake_clip and fl_near):
			et = END_CUT
		elif clip:
			et = END_CLIP
		elif r["kind"] != "canal" and _by_road(world, p):
			et = END_CULVERT
			stats["road_culverts"] += 1
		elif other or _past_corridor(world, p):
			et = END_CLIP
		ends[e] = et
		stats["ends"][et] += 1
	r["ends"] = ends

## Within the route's half width + ROAD_CUT of the road (the road grid's cells round p).
func _by_road(world, p: Vector2) -> bool:
	var rc: float = WorldData.ROAD_CELL
	var reach := ceili((ROAD_CUT + 8.0) / rc)
	var cx := floori(p.x / rc)
	var cz := floori(p.y / rc)
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var cell = world._road_grid.get(Vector2i(cx + dx, cz + dz))
			if cell == null:
				continue
			for i in (cell as Array):
				var b: int = int(i) * 8
				var lim: float = world.route[b + 4] + ROAD_CUT
				if p.distance_squared_to(Vector2(world.route[b], world.route[b + 2])) < lim * lim:
					return true
	return false

## Is a route sample within `reach` + its half width of p (or a little more: from the coarse cells round p)?
func _road_close(p: Vector2, reach: float) -> bool:
	var m := ceili((reach + _hw_max) / ROAD_COARSE)
	var c := Vector2i(floori(p.x / ROAD_COARSE), floori(p.y / ROAD_COARSE))
	for dz in range(-m, m + 1):
		for dx in range(-m, m + 1):
			if _rcells.has(c + Vector2i(dx, dz)):
				return true
	return false

## Within 20 m of the corridor's edge (the tiles end there).
func _past_corridor(world, p: Vector2) -> bool:
	var corr = world.manifest.get("terrain", {}).get("corridor", 580.0)
	var corr_m := float(corr) if typeof(corr) in [TYPE_FLOAT, TYPE_INT] else 580.0
	var lim := corr_m - 20.0
	for i in range(0, world.route_n, 3):
		var b: int = i * 8
		if sqrt(p.distance_squared_to(Vector2(world.route[b], world.route[b + 2]))) <= lim:
			return false
	return true

## 5.5.2 A river's or stream's coping height above its water on one side (sg), per vertex: the bank, the median of the
## original ground less the water at BANK_AT past the strip over the vertices BANK_WIN either side (none on a road's
## texels, in a visible lake or on another waterway's ribbon; under 3 samples: lo), kept to lo..hi, then averaged over
## RISE_WIN either side. Departure: the mean is of the rise, not of C (W + rise), so a step in the water's level cannot
## pull the coping below lo.
func _bank_rise(world, P: PackedVector2Array, W: PackedFloat32Array, T: PackedVector2Array, rw: float, sout: float, sg: float,
		lo: float, hi: float, rd: PackedByteArray) -> PackedFloat32Array:
	var n := P.size()
	var wm = world.water_map()
	var bank: Array = []
	for k in n:
		var nu := Vector2(-T[k].y, T[k].x) * sg
		var vs := PackedFloat32Array()
		for du in BANK_AT:
			var q: Vector2 = P[k] + nu * (rw + sout + du)
			var g := _ground(q.x, q.y)
			if is_nan(g) or (rd[k] == 1 and _pinned(q.x, q.y)) or _vis_lake(q.x, q.y) or (wm != null and wm.in_ribbon(q.x, q.y)):
				continue
			vs.append(g - W[k])
		bank.append(vs)
	var cl := PackedFloat32Array()
	for k in n:
		var vals: Array = []
		for j in range(maxi(0, k - BANK_WIN), mini(n - 1, k + BANK_WIN) + 1):
			for v in bank[j]:
				vals.append(v)
		cl.append(clampf(_pct(vals, 0.5), lo, hi) if vals.size() >= 3 else lo)
	var out := PackedFloat32Array()
	for k in n:
		var a := maxi(0, k - RISE_WIN)
		var b := mini(n - 1, k + RISE_WIN)
		var sum := 0.0
		for j in range(a, b + 1):
			sum += cl[j]
		out.append(sum / float(b - a + 1))
	return out

## Is the wall face at distance s along run r (index ri), on side sg, broken: on the road, a side road, in a visible
## lake, or (5.4.3) the face or the coping's back inside another run's water or coping band, or the strip's middle or
## edge in its water (an open junction: the walls of both stop round the mouth)?
func _blocked(world, r: Dictionary, s: float, sg: float, ri: int) -> bool:
	var f := frame_at(r, s)
	var k: int = f[0]
	var m: Vector2 = (f[2] as Vector2) * sg
	var rw: float = r["rw"]
	var p: Vector2 = f[1] + m * rw
	if world.on_road(p.x, p.y, 0.5):
		return true
	var near: Array = r["arms"][mini(k, (r["arms"] as Array).size() - 1)]
	if not near.is_empty():
		for o in [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			if world.on_arms(near, p.x + o.x, p.y + o.y):
				return true
	if _vis_lake(p.x, p.y):
		return true
	var sw := lerpf(r["S"][0 if sg > 0.0 else 1][k], r["S"][0 if sg > 0.0 else 1][k + 1], f[3])
	return _in_band(p, ri, true) or _in_band(f[1] + m * (rw + float(r["cope"])), ri, true) \
			or _in_band(f[1] + m * (rw + sw * 0.5), ri, false) or _in_band(f[1] + m * (rw + sw), ri, false)

## Is p in the water (or, with `cope`, the water or coping band) of a run other than ri, within that run's own length?
func _in_band(p: Vector2, ri: int, cope: bool) -> bool:
	var lst = _bgrid.get(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))
	if lst == null:
		return false
	for code: int in lst:
		var rj := code >> 16
		if rj == ri:
			continue
		var o0: Dictionary = runs[rj]
		var d0: Vector2 = o0["D"][code & 0xffff]
		var ap: Vector2 = p - (o0["P"][code & 0xffff] as Vector2)
		if absf(ap.y * d0.x - ap.x * d0.y) - float(o0["rw"]) >= (float(o0["cope"]) if cope else 0.0):
			continue          # (too far from its line: measure's du could only be more)
		var m := measure(rj, code & 0xffff, p)
		if m.is_empty():
			continue
		var o: Dictionary = runs[rj]
		var k := code & 0xffff
		var last := (o["P"] as PackedVector2Array).size() - 2
		var al := (p - (o["P"][k] as Vector2)).dot(o["D"][k])
		if (k == 0 and al < 0.0) or (k == last and al > float(o["cum"][k + 1]) - float(o["cum"][k])):
			continue          # (past its ends: a box end's deck, a clipped end's trench)
		if float(m[0]) < (float(o["cope"]) if cope else 0.0):
			return true
	return false

## The frame at distance s along run r: [segment, centre, mitre vector, t along the segment].
static func frame_at(r: Dictionary, s: float) -> Array:
	var cum: PackedFloat32Array = r["cum"]
	var n := cum.size()
	var k := clampi(cum.bsearch(s, true) - 1, 0, n - 2)
	var t := clampf((s - cum[k]) / maxf(cum[k + 1] - cum[k], 1e-6), 0.0, 1.0)
	var P: PackedVector2Array = r["P"]
	var M: PackedVector2Array = r["M"]
	return [k, P[k].lerp(P[k + 1], t), M[k].lerp(M[k + 1], t), t]

## The box a segment's profile reaches (its strip, the envelope, the box end).
func _seg_box(r: Dictionary, k: int) -> Rect2:
	var P: PackedVector2Array = r["P"]
	var M: PackedVector2Array = r["M"]
	var D: PackedVector2Array = r["D"]
	var reach := float(r["rw"]) + float(r["sout"]) + REACH + 0.5
	var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1])
	for q in [P[k] + M[k] * reach, P[k] - M[k] * reach, P[k + 1] + M[k + 1] * reach, P[k + 1] - M[k + 1] * reach]:
		box = box.expand(q)
	var nv := Vector2(-D[k].y, D[k].x) * reach
	if k == 0:
		box = box.expand(P[0] - D[0] * reach + nv).expand(P[0] - D[0] * reach - nv)
	if k == P.size() - 2:
		box = box.expand(P[k + 1] + D[k] * reach + nv).expand(P[k + 1] + D[k] * reach - nv)
	return box.grow(1.0)

## Where p lies against segment k of run ri: [du (from the face, + away from the water), side, t], or [] when p belongs
## to another segment's slab (the slabs are bounded by the mitre lines, so du is exact against the mitred walls).
func measure(ri: int, k: int, p: Vector2) -> Array:
	var r: Dictionary = runs[ri]
	var P: PackedVector2Array = r["P"]
	var last := P.size() - 2
	var T: PackedVector2Array = r["T"]
	var a := P[k]
	if k > 0 and (p - a).dot(T[k]) < 0.0:
		return []
	if k < last and (p - P[k + 1]).dot(T[k + 1]) >= 0.0:
		return []
	var d: Vector2 = r["D"][k]
	var ln: float = r["cum"][k + 1] - r["cum"][k]
	var ap := p - a
	var al := ap.dot(d)
	var e := ap.x * -d.y + ap.y * d.x
	var du := absf(e) - float(r["rw"])
	var reach := float(r["sout"]) + REACH
	if k == 0 and al < 0.0:
		if int(r["ends"][0]) == END_FREE:
			du = maxf(du, -al)
		elif -al > reach or int(r["ends"][0]) >= END_CUT:
			return []
	if k == last and al > ln:
		if int(r["ends"][1]) == END_FREE:
			du = maxf(du, al - ln)
		elif al - ln > reach or int(r["ends"][1]) >= END_CUT:
			return []
	return [du, 0 if e >= 0.0 else 1, clampf(al / maxf(ln, 1e-6), 0.0, 1.0)]

## The bank zone at (x, z) (Z_*: water, coping, gravel, grass; Z_NONE elsewhere, the envelope included).
func zone_at(x: float, z: float) -> int:
	var lst = _grid.get(Vector2i(floori(x / CELL), floori(z / CELL)))
	if lst == null:
		return Z_NONE
	var p := Vector2(x, z)
	var zone := Z_NONE
	for code: int in lst:
		var ri := code >> 16
		var k := code & 0xffff
		var m := measure(ri, k, p)
		if m.is_empty():
			continue
		zone = maxi(zone, _zone_of(runs[ri], k, m))
	return zone

func _zone_of(r: Dictionary, k: int, m: Array) -> int:
	var du: float = m[0]
	if du < 0.0:
		return Z_WATER
	var side: int = m[1]
	var s := lerpf(r["S"][side][k], r["S"][side][k + 1], m[2])
	if du > s:
		return Z_NONE
	if du <= float(r["cope"]):
		return Z_COPING
	if side == int(r["tow"]) and du <= float(r["gravel"]):
		return Z_GRAVEL
	return Z_GRASS

## The top of the coping or strip at (x, z) (NAN off them).
func strip_top_at(x: float, z: float) -> float:
	var lst = _grid.get(Vector2i(floori(x / CELL), floori(z / CELL)))
	if lst == null:
		return NAN
	var p := Vector2(x, z)
	var best := NAN
	var bdu := INF
	for code: int in lst:
		var ri := code >> 16
		var k := code & 0xffff
		var m := measure(ri, k, p)
		if m.is_empty() or float(m[0]) >= bdu:
			continue
		var r: Dictionary = runs[ri]
		var zn := _zone_of(r, k, m)
		if zn == Z_NONE or zn == Z_WATER:
			continue
		bdu = m[0]
		var c := lerpf(r["C"][m[1]][k], r["C"][m[1]][k + 1], m[2])
		best = c if zn == Z_COPING else c - STRIP_DROP
	return best

# -------------------------------------------------------------------------------------------------------- stamp
## 5.7 The ground stamp, tile by tile; then the 3 x 3 water / deck ceiling and road ceiling baked into the heights so
## height_at matches the drawn ground at LOD 0. Each pass runs its tiles on the worker threads (the second only reads
## the first's results); on a worker thread already (a journey's section) the tiles go one by one.
func stamp_all(world) -> void:
	var t0 := Time.get_ticks_usec()
	var per := {}
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		for k in (r["P"] as PackedVector2Array).size() - 1:
			var box := _seg_box(r, k)
			for tj in range(floori(box.position.y / _ts), floori(box.end.y / _ts) + 1):
				for ti in range(floori(box.position.x / _ts), floori(box.end.x / _ts) + 1):
					var ij := Vector2i(ti, tj)
					if not _hi.has(ij):
						continue
					if not per.has(ij):
						per[ij] = []
					(per[ij] as Array).append([ri, k, box])
	run_tiles = {}
	for ij in per:
		run_tiles[ij] = true
	# (natural channels) each segment of each channel by the tiles its carve reaches
	var nper := {}
	for pi in carve.size():
		var cv: Dictionary = carve[pi]
		var P: PackedVector2Array = cv["P"]
		var reach := float(cv["hw"]) + CARVE_OUT + _res
		if int(cv["tip0"]) == TIP_HEAD or int(cv["tip1"]) == TIP_HEAD:
			reach += (HEAD_CARVE - CARVE_MAX) / CARVE_SLOPE
		for k in P.size() - 1:
			var box := Rect2(P[k], Vector2.ZERO).expand(P[k + 1]).grow(reach)
			for tj in range(floori(box.position.y / _ts), floori(box.end.y / _ts) + 1):
				for ti in range(floori(box.position.x / _ts), floori(box.end.x / _ts) + 1):
					var ij := Vector2i(ti, tj)
					if not _hi.has(ij):
						continue
					if not nper.has(ij):
						nper[ij] = PackedInt32Array()
						if not per.has(ij):
							per[ij] = []
					var lst: PackedInt32Array = nper[ij]
					lst.append(pi)
					lst.append(k)
					nper[ij] = lst
	var keys: Array = per.keys()
	keys.sort()
	# every original tile the passes read (each tile's and its 8 neighbours': _near_pinned_in, the window), read first so
	# the workers only read the caches
	var need := {}
	for ij: Vector2i in keys:
		for dj in range(-1, 2):
			for di in range(-1, 2):
				need[ij + Vector2i(di, dj)] = true
	preload_tiles(need.keys())
	# (natural channels) where a piece's line stands more than FLOAT_MAX over the ground (the builder's levels, Inbox
	# "River levels far above the ground"): nothing to carve there, and water.gd draws it as before (floats_at)
	high_cells = {}
	for cv in carve:
		var P: PackedVector2Array = cv["P"]
		var W: PackedFloat32Array = cv["W"]
		var hl := 0.0
		for k in P.size():
			var gv := _ground(P[k].x, P[k].y)
			if not is_nan(gv) and W[k] - gv > FLOAT_MAX:
				high_cells[Vector2i(floori(P[k].x / HIGH_CELL), floori(P[k].y / HIGH_CELL))] = true
				if k > 0:
					hl += P[k].distance_to(P[k - 1])
		(stats["carve"] as Dictionary)["high"] = float((stats["carve"] as Dictionary).get("high", 0.0)) + hl / 1000.0
	var mids: Array = []
	mids.resize(keys.size())
	_each(keys.size(), func(i: int) -> void: mids[i] = _stamp_tile(keys[i], per[keys[i]], nper.get(keys[i], PackedInt32Array())))
	var cws := {}
	var zns := {}
	var cs: Dictionary = stats["carve"]
	for i in keys.size():
		cws[keys[i]] = mids[i]["cw"]
		zns[keys[i]] = mids[i]["zone"]
		stats["steps"] += int(mids[i]["steps"])
		stats["step_pts"].append_array(mids[i]["spts"])
		cs["texels"] += int(mids[i]["ct"])
		cs["max"] = maxf(float(cs["max"]), float(mids[i]["cmax"]))
		cs["steps"] += int(mids[i]["csteps"])
		cs["strict"] += int(mids[i]["cstrict"])
		cs["hsteps"] = int(cs.get("hsteps", 0)) + int(mids[i]["chsteps"])
		cs["us"] += int(mids[i]["cus"])
		cs["tiles"] += 1 if int(mids[i]["ct"]) > 0 else 0
	for cv in carve:
		cs[cv["kind"]] += float(cv["len"]) / 1000.0
	var recs: Array = []
	recs.resize(keys.size())
	_each(keys.size(), func(i: int) -> void: recs[i] = _bake_tile(keys[i], mids[i], cws, zns))
	var nt := 0
	var env := 0
	for i in keys.size():
		var rec: Dictionary = recs[i]
		env += int(rec["env"])
		rec.erase("env")
		if not (mids[i]["chq"] as PackedInt32Array).is_empty():
			rec["chq"] = mids[i]["chq"]
			rec["chv"] = mids[i]["chv"]
			cs["chan"] += 1
		tiles[keys[i]] = rec
		nt += (rec["idx"] as PackedInt32Array).size()
	stats["tiles"] = tiles.size()
	stats["texels"] = nt
	stats["env"] = env
	stats["stamp_ms"] = (Time.get_ticks_usec() - t0) / 1000.0

## f(i) for i in 0..n-1 on the worker threads (each call writes only its own results), or here, one by one, off the
## main thread or for a single call.
static func _each(n: int, f: Callable) -> void:
	if n > 1 and OS.get_thread_caller_id() == OS.get_main_thread_id():
		var task := WorkerThreadPool.add_group_task(f, n, -1, true, "banks")
		WorkerThreadPool.wait_for_group_task_completion(task)
	else:
		for i in n:
			f.call(i)

## Read these original tiles (ground and road ceiling) into the caches, the files on the worker threads.
func preload_tiles(ijs: Array) -> void:
	var todo: Array = []
	for ij: Vector2i in ijs:
		if not _g.has(ij) or not _c.has(ij):
			todo.append(ij)
	var got: Array = []
	got.resize(todo.size())
	_each(todo.size(), func(i: int) -> void: got[i] = _read_tile(todo[i]))
	for i in todo.size():
		_g[todo[i]] = got[i][0]
		_c[todo[i]] = got[i][1]

## [ground, road ceiling] of a tile as _tile_g and _tile_c read them (empty where none).
func _read_tile(ij: Vector2i) -> Array:
	var g := PackedFloat32Array()
	var c := PackedFloat32Array()
	if _hi.has(ij):
		g = _read_zf32(_dir.path_join("tiles").path_join("t_%d_%d.zf32" % [ij.x, ij.y]))
		if g.size() != _n * _n:
			g = PackedFloat32Array()
		var path := _dir.path_join("tiles").path_join("t_%d_%d_c.zf32" % [ij.x, ij.y])
		if FileAccess.file_exists(path):
			c = _read_zf32(path)
			if c.size() != _n * _n:
				c = PackedFloat32Array()
	return [g, c]

## The second pass over one tile: the 3 x 3 window of the water / deck ceiling and road ceiling into its heights (the
## ceilings of the tiles round it from `cws`, `zns`: every tile's first pass). Returns its record for `tiles` (+ "env").
func _bake_tile(ij: Vector2i, md: Dictionary, cws: Dictionary, zns: Dictionary) -> Dictionary:
	var list: PackedInt32Array = md["list"]
	var h: PackedFloat32Array = md["h"]
	var zone: PackedByteArray = md["zone"]
	var cw: PackedFloat32Array = md["cw"]
	var g := _tile_g(ij)
	var ct := _tile_c(ij)         # (its own texels read here, the shared edges past them from _ct: as _ct reads them)
	var has_c := not ct.is_empty()
	var per := _n - 1
	var oi: int = ij.x * per
	var oj: int = ij.y * per
	var idx := PackedInt32Array()
	var hn := PackedFloat32Array()
	var ho := PackedFloat32Array()
	var zs := PackedByteArray()
	var cs := PackedFloat32Array()
	var hd := PackedFloat32Array()
	var env := 0
	# (a tile only the natural channels reach, with no road ceiling: no ceiling to fold in away from its edges)
	var bare := not has_c and not run_tiles.has(ij)
	for t in list:
		var i := t % _n
		var j := t / _n
		var v := h[t]
		var vd := h[t]        # the same without the water's ceiling (dry_heights: what bank_mesh's aprons follow)
		if bare and i > 0 and j > 0 and i < per and j < per:
			if absf(v - g[t]) > 0.001 or zone[t] != Z_NONE:
				idx.append(t)
				hn.append(v)
				ho.append(g[t])
				zs.append(zone[t])
				cs.append(cw[t])
				hd.append(vd)
			continue
		for dj in range(-1, 2):
			for di in range(-1, 2):
				var ii := i + di
				var jj := j + dj
				var cv: float
				var rv: float
				var wet: bool
				if ii >= 0 and jj >= 0 and ii < _n and jj < _n:
					cv = cw[jj * _n + ii]
					if ii < per and jj < per:
						rv = ct[jj * _n + ii] if has_c else INF
					else:
						rv = _ct(oi + ii, oj + jj)
					wet = zone[jj * _n + ii] == Z_WATER
				else:
					cv = _cw_at(cws, oi + ii, oj + jj)
					rv = _ct(oi + ii, oj + jj)
					wet = _wet_at(zns, oi + ii, oj + jj)
				v = minf(v, minf(cv, rv))
				vd = minf(vd, rv if wet else minf(cv, rv))
		var z := zone[t]
		if absf(v - g[t]) > 0.001 or z != Z_NONE or cw[t] < INF:
			idx.append(t)
			hn.append(v)
			ho.append(g[t])
			zs.append(z)
			cs.append(cw[t])
			hd.append(vd)
			if z == Z_ENV:
				env += 1
	return {"idx": idx, "h": hn, "h_old": ho, "zone": zs, "cw": cs, "hd": hd, "env": env}

## One tile: fold every segment's profile into each texel (min / max only, so order does not matter), then its height,
## zone and ceiling. Returns {list (touched texels), h, zone, cw (dense, INF = none)}.
func _stamp_tile(ij: Vector2i, segs: Array, nsegs := PackedInt32Array()) -> Dictionary:
	var nn := _n * _n
	var forced := PackedFloat32Array()
	forced.resize(nn)
	forced.fill(INF)
	var lo := PackedFloat32Array()
	lo.resize(nn)
	lo.fill(-INF)
	var up := PackedFloat32Array()
	up.resize(nn)
	up.fill(INF)
	var cww := PackedFloat32Array()
	cww.resize(nn)
	cww.fill(INF)
	var cwd := PackedFloat32Array()
	cwd.resize(nn)
	cwd.fill(INF)
	var zone := PackedByteArray()
	zone.resize(nn)
	var mark := PackedByteArray()
	mark.resize(nn)
	var cnl := PackedByteArray()          # (natural channels) a canal's stamp: never carved
	cnl.resize(nn)
	var list := PackedInt32Array()
	var ox := ij.x * _ts
	var oz := ij.y * _ts
	var g := _tile_g(ij)
	for sg in segs:
		var ri: int = sg[0]
		var k: int = sg[1]
		var box: Rect2 = sg[2]
		var r: Dictionary = runs[ri]
		var W: PackedFloat32Array = r["W"]
		var P: PackedVector2Array = r["P"]
		var T: PackedVector2Array = r["T"]
		var bed: float = r["bed"]
		var cope: float = r["cope"]
		var grav: float = r["gravel"]
		var tow: int = r["tow"]
		var rw: float = r["rw"]
		var reach: float = float(r["sout"]) + REACH
		var canal: bool = r["kind"] == "canal"
		# (measure() written out: ~700k texels of segment boxes on the Sogocycle canal)
		var a := P[k]
		var b := P[k + 1]
		var ta := T[k]
		var tb := T[k + 1]
		var d: Vector2 = r["D"][k]
		var ln := maxf(float(r["cum"][k + 1]) - float(r["cum"][k]), 1e-6)
		var first := k == 0
		var lastk := k == P.size() - 2
		var free0 := int(r["ends"][0]) == END_FREE
		var free1 := int(r["ends"][1]) == END_FREE
		# (cut, culvert, open: past the end only the strip and envelope beside the water, eased out over END_EASE; clipped:
		# the whole profile carried on `reach`, its strip and envelope eased out over its last END_EASE)
		var cut0 := int(r["ends"][0]) >= END_CUT
		var cut1 := int(r["ends"][1]) >= END_CUT
		var reach0 := END_EASE if cut0 else reach
		var reach1 := END_EASE if cut1 else reach
		var sa := [float(r["S"][0][k]), float(r["S"][1][k])]
		var sb := [float(r["S"][0][k + 1]), float(r["S"][1][k + 1])]
		var ca := [float(r["C"][0][k]), float(r["C"][1][k])]
		var cb := [float(r["C"][0][k + 1]), float(r["C"][1][k + 1])]
		var lake_near := _lakes != null and not _lakes.is_empty() and _lakes.near_box(box)
		var i0 := clampi(ceili((box.position.x - ox) / _res), 0, _n - 1)
		var i1 := clampi(floori((box.end.x - ox) / _res), 0, _n - 1)
		var j0 := clampi(ceili((box.position.y - oz) / _res), 0, _n - 1)
		var j1 := clampi(floori((box.end.y - oz) / _res), 0, _n - 1)
		# each row only over the segment's slab: the half planes the tests below keep to (the mitre lines, the reach
		# across and past the ends), a texel spare each side (the tests decide)
		var smax := maxf(maxf(sa[0], sa[1]), maxf(sb[0], sb[1]))
		var lat := rw + smax + REACH
		var nv := Vector2(-d.y, d.x)
		var hp: Array = [[nv, nv.dot(a) - lat], [-nv, -nv.dot(a) - lat]]
		if not first:
			hp.append([ta, ta.dot(a)])
		else:
			hp.append([d, d.dot(a) - (smax + REACH if free0 else reach0)])
		if not lastk:
			hp.append([-tb, -tb.dot(b)])
		else:
			hp.append([-d, -d.dot(a) - ln - (smax + REACH if free1 else reach1)])
		for j in range(j0, j1 + 1):
			var pz := oz + j * _res
			var xlo := -INF
			var xhi := INF
			for hpl in hp:
				var hpn: Vector2 = hpl[0]
				var hpc: float = hpl[1] - hpn.y * pz
				if absf(hpn.x) < 1e-6:
					if hpc > 0.5:
						xlo = INF
				elif hpn.x > 0.0:
					xlo = maxf(xlo, hpc / hpn.x)
				else:
					xhi = minf(xhi, hpc / hpn.x)
			if xlo > xhi:
				continue
			var ia := i0 if xlo == -INF else maxi(i0, floori((xlo - ox) / _res) - 1)
			var ib := i1 if xhi == INF else mini(i1, ceili((xhi - ox) / _res) + 1)
			for i in range(ia, ib + 1):
				var px := ox + i * _res
				var apx := px - a.x
				var apz := pz - a.y
				if not first and apx * ta.x + apz * ta.y < 0.0:
					continue
				if not lastk and (px - b.x) * tb.x + (pz - b.y) * tb.y >= 0.0:
					continue
				var al := apx * d.x + apz * d.y
				var e := apz * d.x - apx * d.y
				var du := absf(e) - rw
				var fe := INF         # past an end: metres left of its reach
				var past_cut := -1    # past a cut, culvert or open end: its type
				if first and al < 0.0:
					if free0:
						du = maxf(du, -al)
					elif -al > reach0:
						continue
					else:
						fe = minf(fe, reach0 + al)
						past_cut = int(r["ends"][0]) if cut0 else -1
				if lastk and al > ln:
					if free1:
						du = maxf(du, al - ln)
					elif al - ln > reach1:
						continue
					else:
						fe = minf(fe, reach1 - al + ln)
						if cut1:
							past_cut = int(r["ends"][1])
				var t := clampf(al / ln, 0.0, 1.0)
				var side := 0 if e >= 0.0 else 1
				var s := lerpf(sa[side], sb[side], t)
				if du >= s + REACH:
					continue
				if lake_near and _vis_lake(px, pz):
					continue
				var w := lerpf(W[k], W[k + 1], t)
				var c := lerpf(ca[side], cb[side], t)
				var q := j * _n + i
				if mark[q] == 0:
					mark[q] = 1
					list.append(q)
				if canal:
					cnl[q] = 1
				if du < 0.0 and past_cut >= 0:
					# past a cut end the water goes on as itself: its bed no higher than this one's (eased out); behind a
					# culvert's headwall the bed is filled to the strip (eased out: the water has gone under)
					var gq := g[q]
					var tg := (c - GROUND_DROP) if past_cut == END_CULVERT else (w - bed)
					var cap := ENV_EASE * fe
					if tg > gq:
						lo[q] = maxf(lo[q], minf(tg, gq + cap))
					elif past_cut == END_CULVERT:
						up[q] = minf(up[q], maxf(tg, gq - cap))
				elif du < 0.0:
					forced[q] = minf(forced[q], w - bed)
					cww[q] = minf(cww[q], w - WATER_CEIL)
					zone[q] = Z_WATER
				elif du <= s and fe > END_EASE:
					forced[q] = minf(forced[q], c - GROUND_DROP)
					cwd[q] = minf(cwd[q], c - GROUND_DROP)
					var zn := Z_COPING if du <= cope else (Z_GRAVEL if side == tow and du <= grav else Z_GRASS)
					zone[q] = maxi(zone[q], zn)
				else:
					var ex := maxf(du - s, 0.0)
					var lv := c - GROUND_DROP - KF * ex
					var uv := c - GROUND_DROP + KC * ex
					# (the change at most ENV_EASE x the metres left to where the edit stops, REACH or an end's: no step there)
					var cap := ENV_EASE * minf(fe, REACH - ex)
					var gq := g[q]
					if lv > gq + cap:
						lv = gq + cap
					if uv < gq - cap:
						uv = gq - cap
					lo[q] = maxf(lo[q], lv)
					up[q] = minf(up[q], uv)
	var ct := _tile_c(ij)
	var has_c := not ct.is_empty()
	var h := PackedFloat32Array()
	h.resize(nn)
	var cw := PackedFloat32Array()
	cw.resize(nn)
	cw.fill(INF)
	var per := _n - 1
	var oi := ij.x * per
	var oj := ij.y * per
	var lk := PackedByteArray()          # visible lake per texel: 0 not asked yet, 1 no, 2 yes
	var soft := PackedInt32Array()       # the envelope's texels (their heights from its bounds)
	if _lakes != null and not _lakes.is_empty() and _lakes.near_box(Rect2(ox, oz, _ts, _ts)):
		lk.resize(nn)
	for q in list:
		var gv := g[q]
		var z := zone[q]
		var i := q % _n
		var j := q / _n
		var cq := (ct[q] if has_c else INF) if (i < per and j < per) else _ct(oi + i, oj + j)
		var pinned := z != Z_WATER and cq < gv + PIN
		var v := gv
		if pinned:
			v = gv
		elif forced[q] < INF:
			v = forced[q]
		elif lo[q] > -INF:
			v = up[q] if lo[q] > up[q] else clampf(gv, lo[q], up[q])
			soft.append(q)
			if absf(v - gv) > FIX_SLOPE * _res and (not lk.is_empty() or (has_c and _road_close(Vector2(ox + i * _res, oz + j * _res), FIX_R * _res + 2.0))):
				# (eased into the texels never edited near it, the road's and a visible lake's: no step at their edge)
				var dm := _fixed_dist(g, ct, lk, i, j, ox, oz)
				v = gv + clampf(v - gv, -FIX_SLOPE * dm, FIX_SLOPE * dm)
		if z == Z_NONE and absf(v - gv) > 0.01:
			z = Z_ENV
			zone[q] = z
		h[q] = v
		if z == Z_WATER:
			cw[q] = cww[q]
		elif not pinned and cwd[q] < INF and not _near_pinned_in(g, ct, ij, i, j):
			cw[q] = cwd[q]
	# the envelope's texels relaxed against their neighbours (in the tile): no new step over STEP_NEW (and the original's
	# + 1.5 m) where two edits meet (a culvert's fill by another run's strip, an end by a road: trough-of-bowland's stream
	# falling 17 m under the road)
	var ox4 := PackedInt32Array([1, -1, 0, 0])      # (the four neighbours; no arrays made per texel: the threads)
	var oz4 := PackedInt32Array([0, 0, 1, -1])
	for _it in RELAX:
		for q in soft:
			var i := q % _n
			var j := q / _n
			var v := h[q]
			for o in 4:
				var i2: int = i + ox4[o]
				var j2: int = j + oz4[o]
				if i2 < 0 or j2 < 0 or i2 >= _n or j2 >= _n:
					continue
				var q2 := j2 * _n + i2
				if zone[q2] == Z_WATER:
					continue
				var hv := h[q2] if mark[q2] == 1 else g[q2]
				var lim := maxf(STEP_NEW, absf(g[q] - g[q2]) + 1.5) - 0.05
				v = clampf(v, hv - lim, hv + lim)
			if v != h[q]:
				h[q] = v
				if zone[q] == Z_NONE and absf(v - g[q]) > 0.01:
					zone[q] = Z_ENV
	# (past a walled piece's end the envelope never raises the ground over a natural ribbon above its level - WATER_CEIL:
	# it buried the river's ribbon beside the road, climb-bank-road-matlock km 2.95)
	if _nat != null and not _nat.is_empty():
		for q in soft:
			if h[q] <= g[q] or (zone[q] != Z_ENV and zone[q] != Z_NONE):
				continue
			var lv := _nat.level_at(ox + (q % _n) * _res, oz + (q / _n) * _res)
			if not is_nan(lv) and h[q] > lv - WATER_CEIL:
				h[q] = maxf(g[q], lv - WATER_CEIL)
				if absf(h[q] - g[q]) <= 0.01:
					zone[q] = Z_NONE
	# (natural channels) the carve, after everything above (it only lowers)
	var cr := {"q": PackedInt32Array(), "h": PackedFloat32Array(), "z": PackedByteArray(), "max": 0.0, "steps": 0, "strict": 0,
		"hsteps": 0, "chq": PackedInt32Array(), "chv": PackedFloat32Array(), "us": 0}
	if not nsegs.is_empty():
		cr = _carve_tile(ij, nsegs, g, ct, h, mark, zone, cnl)
		var cq: PackedInt32Array = cr["q"]
		var chv: PackedFloat32Array = cr["h"]
		var cz: PackedByteArray = cr["z"]
		for x in cq.size():
			var q := cq[x]
			if mark[q] == 0:
				mark[q] = 1
				list.append(q)
			h[q] = chv[x]
			zone[q] = cz[x]
	# 5.7 new steps between neighbouring texels (the water and coping left out): counted, the first few kept (the tests)
	var steps := 0
	var spts: Array = []
	for q in list:
		if zone[q] == Z_WATER or zone[q] == Z_COPING:
			continue
		var i := q % _n
		var j := q / _n
		for o in 4:
			var i2: int = i + ox4[o]
			var j2: int = j + oz4[o]
			if i2 < 0 or j2 < 0 or i2 >= _n or j2 >= _n:
				continue
			var q2 := j2 * _n + i2
			if (mark[q2] == 1 and q2 < q) or zone[q2] == Z_WATER or zone[q2] == Z_COPING:
				continue
			var dn := absf(h[q] - (h[q2] if mark[q2] == 1 else g[q2]))
			if dn > STEP_NEW and dn > absf(g[q] - g[q2]) + 1.5:
				steps += 1
				if spts.size() < 40:
					spts.append(Vector2(ox + i * _res, oz + j * _res))
	return {"list": list, "h": h, "zone": zone, "cw": cw, "steps": steps, "spts": spts, "ct": (cr["q"] as PackedInt32Array).size(),
		"cmax": cr["max"], "csteps": cr["steps"], "cstrict": cr["strict"], "chsteps": cr["hsteps"], "chq": cr["chq"], "chv": cr["chv"], "cus": cr["us"]}

## (natural channels) One tile's carve: every channel segment reaching it (nsegs: [piece, segment, ...]) folded in by
## the least height (min only, so order does not matter) on the heights the walled stamp left (h where mark), then
## relaxed: raised (never above where it was) until no step between neighbouring texels has grown by more than CARVE_STEP
## nor past CARVE_STEEP (35 degrees; a steeper one not at all). Worked over the tile and CARVE_PAD texels round it (the
## ground there from the tiles round it), so two tiles give their shared edge the same. Returns {q, h, z (Z_NBED /
## Z_NBANK), max (deepest cut), steps (steps over the limit left), us}.
func _carve_tile(ij: Vector2i, nsegs: PackedInt32Array, g: PackedFloat32Array, ct: PackedFloat32Array, h: PackedFloat32Array,
		mark: PackedByteArray, zone: PackedByteArray, cnl: PackedByteArray) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var per := _n - 1
	var pad := CARVE_PAD
	var E := pad + GUARD                  # (the road test reaches GUARD past the worked area)
	var m := _n + 2 * E
	var mm := m * m
	var ox := ij.x * _ts
	var oz := ij.y * _ts
	var hc := PackedFloat32Array()        # the carved height (local index (j + E) * m + i + E; INF: not carved)
	hc.resize(mm)
	hc.fill(INF)
	var fl := PackedByteArray()           # 1 bed, 2 asked whether it may be carved, 4 never
	fl.resize(mm)
	var wl := PackedFloat32Array()        # the ribbon's level - CHAN_DROP at the tile's texels under it (INF: none)
	wl.resize(mm)
	wl.fill(INF)
	var ribs := PackedInt32Array()
	var todo := PackedInt32Array()
	var has_c := not ct.is_empty()
	var rp := PackedByteArray()           # a row's span of 2 GUARD + 1 texels round a texel: 0 not asked, 1 clear, 2 pinned
	rp.resize(mm)
	# the ground and road ceiling past the tile's edge, E texels, from the tiles round it, read here once (the workers
	# share those arrays: one read each, not one per texel)
	var gp := PackedFloat32Array()
	gp.resize(mm)
	gp.fill(NAN)
	var cp := PackedFloat32Array()
	cp.resize(mm)
	cp.fill(INF)
	for dj in range(-1, 2):
		for di in range(-1, 2):
			if di == 0 and dj == 0:
				continue
			var gn := _tile_g(ij + Vector2i(di, dj))
			if gn.size() != _n * _n:
				continue
			var cn := _tile_c(ij + Vector2i(di, dj))
			var hcn := cn.size() == _n * _n
			var ia := -E if di < 0 else (0 if di == 0 else per + 1)
			var ib := -1 if di < 0 else (per if di == 0 else per + E)
			var ja := -E if dj < 0 else (0 if dj == 0 else per + 1)
			var jb := -1 if dj < 0 else (per if dj == 0 else per + E)
			for j in range(ja, jb + 1):
				var nq := (j - dj * per) * _n - di * per
				var L0 := (j + E) * m + E
				for i in range(ia, ib + 1):
					gp[L0 + i] = gn[nq + i]
					if hcn:
						cp[L0 + i] = cn[nq + i]
	var lake_tile := _lakes != null and not _lakes.is_empty() and _lakes.near_box(Rect2(ox, oz, _ts, _ts).grow(pad * _res))
	for x in range(0, nsegs.size(), 2):
		var cv: Dictionary = carve[nsegs[x]]
		var k := nsegs[x + 1]
		var P: PackedVector2Array = cv["P"]
		var W: PackedFloat32Array = cv["W"]
		var T: PackedVector2Array = cv["T"]
		var a := P[k]
		var b := P[k + 1]
		var ab := b - a
		var ln2 := maxf(ab.length_squared(), 1e-9)
		var dn := ab / sqrt(ln2)
		var wa := W[k]
		var wb := W[k + 1]
		var hw: float = cv["hw"]
		var half: float = cv["half"]
		var D: float = cv["D"]
		var r0: float = cv["r0"]
		var tip0: int = cv["tip0"] if k == 0 else TIP_PLAIN
		var tip1: int = cv["tip1"] if k == P.size() - 2 else TIP_PLAIN
		var cmax := CARVE_MAX
		var out := hw + CARVE_OUT
		if tip0 == TIP_HEAD or tip1 == TIP_HEAD:
			cmax = HEAD_CARVE         # (the carried-on line: deeper, its banks easing out further)
			out += (HEAD_CARVE - CARVE_MAX) / CARVE_SLOPE
		var box := Rect2(a, Vector2.ZERO).expand(b).grow(out)
		var lake_near := lake_tile and _lakes.near_box(box)
		var ln := sqrt(ln2)
		var k0 := k == 0
		var k1 := k == P.size() - 2
		# (V-018) a line's own end: round (its water and bed round past it), or a culvert's headwall (nothing carved
		# behind it; within HEAD_NEAR of it the carve may come beside a road texel)
		var hn2 := HEAD_NEAR * HEAD_NEAR
		var i0 := clampi(ceili((box.position.x - ox) / _res), -pad, per + pad)
		var i1 := clampi(floori((box.end.x - ox) / _res), -pad, per + pad)
		var j0 := clampi(ceili((box.position.y - oz) / _res), -pad, per + pad)
		var j1 := clampi(floori((box.end.y - oz) / _res), -pad, per + pad)
		# each row only over the segment's slab: `out` either side, between the bisectors at its ends (a line's own
		# end: `out` past it), n . p >= c each
		var nv := Vector2(-dn.y, dn.x)
		var hp: Array = [[nv, nv.dot(a) - out], [-nv, -nv.dot(a) - out]]
		hp.append([dn, dn.dot(a) - out] if k == 0 else [T[k], T[k].dot(a)])
		hp.append([-dn, -dn.dot(b) - out] if k == P.size() - 2 else [-T[k + 1], -T[k + 1].dot(b) - 0.001])
		for j in range(j0, j1 + 1):
			var pz := oz + j * _res
			var xlo := -INF
			var xhi := INF
			for hpl in hp:
				var hpn: Vector2 = hpl[0]
				var hpc: float = hpl[1] - hpn.y * pz
				if absf(hpn.x) < 1e-6:
					if hpc > 0.0:
						xlo = INF
				elif hpn.x > 0.0:
					xlo = maxf(xlo, hpc / hpn.x)
				else:
					xhi = minf(xhi, hpc / hpn.x)
			if xlo > xhi:
				continue
			var ia := i0 if xlo == -INF else maxi(i0, ceili((xlo - ox) / _res))
			var ib := i1 if xhi == INF else mini(i1, floori((xhi - ox) / _res))
			for i in range(ia, ib + 1):
				var px := ox + i * _res
				var apx := px - a.x
				var apz := pz - a.y
				var tu := (apx * ab.x + apz * ab.y) / ln2
				var t := clampf(tu, 0.0, 1.0)
				var dx := apx - ab.x * t
				var dz := apz - ab.y * t
				var d2 := dx * dx + dz * dz
				if d2 >= out * out:
					continue
				var pe := 0.0         # metres past the line's own end
				var ptip := TIP_PLAIN
				if k0 and tu < 0.0:
					pe = -tu * ln
					ptip = tip0
				elif k1 and tu > 1.0:
					pe = (tu - 1.0) * ln
					ptip = tip1
				var L := (j + E) * m + i + E
				if ptip == TIP_HEAD:
					fl[L] |= 64       # (behind a headwall: the verge's foot as it was)
					continue
				var wet := pe <= 0.0 or ptip == TIP_ROUND
				var hd := (tip0 == TIP_HEAD and apx * apx + apz * apz < hn2) or \
						(tip1 == TIP_HEAD and (px - b.x) * (px - b.x) + (pz - b.y) * (pz - b.y) < hn2)
				if hd:
					fl[L] |= 32       # (its steps to the road's texels and behind the headwall: left to the stone)
				var inside := i >= 0 and j >= 0 and i <= per and j <= per
				var q := j * _n + i
				var gq: float
				if inside:
					gq = h[q] if mark[q] == 1 else g[q]
				else:
					gq = gp[L]
					if is_nan(gq):
						continue
				var d := sqrt(d2)
				var tg := lerpf(wa, wb, t) - D + CARVE_SLOPE * maxf(0.0, d - r0)
				# (a texel under the drawn ribbon, short of its square end: in the far-LOD channel ceiling, carved or not)
				var rib := inside and d < hw and wet
				if gq <= tg + 0.001 and not rib:
					continue
				var cut := minf(gq - tg, minf(cmax, CARVE_SLOPE * (out - d)))
				if cut < 0.001 and not rib:
					continue
				if fl[L] & 2 == 0:
					var never := inside and mark[q] == 1 and (cnl[q] == 1 or (zone[q] != Z_NONE and zone[q] != Z_ENV))
					if not never and (has_c or i < GUARD or j < GUARD or i > per - GUARD or j > per - GUARD):
						# (_near_pinned_in: a pinned texel in any of the 5 rows' 5-texel spans, each span's answer kept)
						for jj in range(j - GUARD, j + GUARD + 1):
							var Lr := (jj + E) * m + i + E
							if rp[Lr] == 0:
								rp[Lr] = 1
								for ii in range(i - GUARD, i + GUARD + 1):
									var pin := false
									if ii >= 0 and jj >= 0 and ii <= per and jj <= per:
										pin = has_c and ct[jj * _n + ii] < g[jj * _n + ii] + PIN
									else:
										pin = cp[Lr - i + ii] < gp[Lr - i + ii] + PIN
									if pin:
										rp[Lr] = 2
										break
							if rp[Lr] == 2:
								never = true
								break
					if not never and lake_near:
						never = _vis_lake(px, pz)
					fl[L] |= 6 if never else 2
				if fl[L] & 4 != 0:
					if not hd:
						continue
					# (by a headwall: beside the road's texels too, never on one; no far-LOD ceiling there)
					if fl[L] & 8 == 0:
						var nh := inside and mark[q] == 1 and (cnl[q] == 1 or (zone[q] != Z_NONE and zone[q] != Z_ENV))
						if not nh:
							nh = (has_c and ct[q] < g[q] + PIN) if inside else cp[L] < gp[L] + PIN
						if not nh and lake_near:
							nh = _vis_lake(px, pz)
						fl[L] |= 24 if nh else 8
					if fl[L] & 16 != 0:
						continue
					rib = false
				if rib:
					if wl[L] == INF:
						ribs.append(L)
					wl[L] = minf(wl[L], lerpf(wa, wb, t) - CHAN_DROP)
				if cut < 0.001:
					continue
				if d < half and wet and fl[L] & 4 == 0:
					fl[L] |= 1        # (past the ribbon's square end: bank, not wet bed; a round end: bed; beside a road
					                  # texel by a headwall: bank, its mud would spread onto the verge)
				if gq - cut < hc[L]:
					if hc[L] == INF:
						todo.append(L)
					hc[L] = gq - cut
	# relaxed against the neighbours (raised only, never above where it was): a work list, a raised texel's carved
	# neighbours asked again. The heights before the carve of the texels and their neighbours read once (bl; NAN: off
	# the tiles or past the worked area)
	var o4 := PackedInt32Array([1, -1, m, -m])
	var bl := PackedFloat32Array()
	bl.resize(mm)
	bl.fill(NAN)
	for L in todo:
		var lj := L / m
		for o in 5:
			var L2 := L if o == 4 else L + o4[o]
			if L2 < 0 or L2 >= mm or not is_nan(bl[L2]) or (o < 2 and L2 / m != lj):
				continue
			var i := L2 % m - E
			var j := L2 / m - E
			if i >= 0 and j >= 0 and i <= per and j <= per:
				var q := j * _n + i
				bl[L2] = h[q] if mark[q] == 1 else g[q]
			elif i >= -pad and j >= -pad and i <= per + pad and j <= per + pad:
				bl[L2] = gp[L2]
	var work := todo.duplicate()
	var inq := PackedByteArray()
	inq.resize(mm)
	for L in todo:
		inq[L] = 1
	var budget := todo.size() * CARVE_RELAX
	while not work.is_empty() and budget > 0:
		budget -= 1
		var L: int = work[work.size() - 1]
		work.resize(work.size() - 1)
		inq[L] = 0
		var lj := L / m
		var b0 := bl[L]
		var v := hc[L]
		var byh := fl[L] & 32 != 0
		for o in 4:
			var L2 := L + o4[o]
			if L2 < 0 or L2 >= mm or (o < 2 and L2 / m != lj):
				continue
			var b2 := bl[L2]
			if is_nan(b2) or (byh and hc[L2] == INF and (fl[L2] & 64 != 0 or _pin_local(L2, m, E, per, has_c, ct, g, cp, gp))):
				continue
			var n2 := hc[L2] if hc[L2] < INF else b2
			var od := absf(b0 - b2)
			var lim := minf(od + CARVE_STEP, maxf(CARVE_STEEP, od))
			if v < n2 - lim:
				v = n2 - lim
		v = minf(v, b0)
		if v > hc[L] + 0.0001:
			hc[L] = v
			for o in 4:
				var L2 := L + o4[o]
				if L2 < 0 or L2 >= mm or (o < 2 and L2 / m != lj):
					continue
				if hc[L2] < INF and inq[L2] == 0:
					inq[L2] = 1
					work.append(L2)
	var rq := PackedInt32Array()
	var rh := PackedFloat32Array()
	var rz := PackedByteArray()
	var mx := 0.0
	var steps := 0
	var strict := 0
	var hsteps := 0
	for L in todo:
		var i := L % m - E
		var j := L / m - E
		if i < 0 or j < 0 or i > per or j > per:
			continue
		var q := j * _n + i
		var b0 := h[q] if mark[q] == 1 else g[q]
		if hc[L] > b0 - 0.001:
			continue
		rq.append(q)
		rh.append(hc[L])
		rz.append(Z_NBED if fl[L] & 1 != 0 else Z_NBANK)
		mx = maxf(mx, b0 - hc[L])
		for o in 4:
			var L2 := L + o4[o]
			if L2 < 0 or L2 >= mm or (o < 2 and L2 / m != L / m):
				continue
			var b2 := bl[L2]
			if is_nan(b2) or (hc[L2] < INF and L2 < L):
				continue          # (a pair of carved texels counted once)
			if fl[L] & 32 != 0 and hc[L2] == INF and (fl[L2] & 64 != 0 or _pin_local(L2, m, E, per, has_c, ct, g, cp, gp)):
				hsteps += 1       # (by a headwall, against the road's texel or one behind it: its stone covers it)
				continue
			var n2 := hc[L2] if hc[L2] < INF else b2
			var od := absf(b0 - b2)
			var nd := absf(hc[L] - n2)
			if nd > minf(od + CARVE_STEP, maxf(CARVE_STEEP, od)) + 0.01:
				steps += 1
			if od <= CARVE_STEP and nd > CARVE_STEP + 0.01:
				strict += 1       # (a step over CARVE_STEP where there was none: within the rule above, on a slope)
	# the far-LOD channel ceiling: at each texel under the ribbon its level - CHAN_DROP, or the ground as carved where
	# that stands higher (a capped cut: no deeper at a far LOD than near)
	var chq := PackedInt32Array()
	var chv := PackedFloat32Array()
	for L in ribs:
		var i := L % m - E
		var j := L / m - E
		var q := j * _n + i
		var hv := h[q] if mark[q] == 1 else g[q]
		if hc[L] < hv:
			hv = hc[L]
		chq.append(q)
		chv.append(maxf(wl[L], hv))
	return {"q": rq, "h": rh, "z": rz, "max": mx, "steps": steps, "strict": strict, "hsteps": hsteps, "chq": chq, "chv": chv,
		"us": Time.get_ticks_usec() - t0}

## (_carve_tile) Is the texel at local index L (m wide, E texels round the tile) a road's (its ceiling within PIN of its
## ground)?
static func _pin_local(L: int, m: int, E: int, per: int, has_c: bool, ct: PackedFloat32Array, g: PackedFloat32Array,
		cp: PackedFloat32Array, gp: PackedFloat32Array) -> bool:
	var i := L % m - E
	var j := L / m - E
	if i >= 0 and j >= 0 and i <= per and j <= per:
		var n := per + 1
		return has_c and ct[j * n + i] < g[j * n + i] + PIN
	return not is_nan(gp[L]) and cp[L] < gp[L] + PIN

## Metres from texel (i, j) to the nearest texel of its tile never edited (a road's, a visible lake's) within FIX_R
## texels; INF when none. g, ct: the tile's ground and road ceiling; lk: its visible-lake cache (empty: no lake near).
func _fixed_dist(g: PackedFloat32Array, ct: PackedFloat32Array, lk: PackedByteArray, i: int, j: int, ox: float, oz: float) -> float:
	var per := _n - 1
	var best := INF
	var has_c := not ct.is_empty()
	if not has_c and lk.is_empty():
		return best
	for jj in range(maxi(0, j - FIX_R), mini(per - 1, j + FIX_R) + 1):
		for ii in range(maxi(0, i - FIX_R), mini(per - 1, i + FIX_R) + 1):
			var d2 := (ii - i) * (ii - i) + (jj - j) * (jj - j)
			if d2 >= best or d2 > FIX_R * FIX_R:
				continue
			var q := jj * _n + ii
			var fixed := has_c and ct[q] < g[q] + PIN
			if not fixed and not lk.is_empty():
				if lk[q] == 0:
					lk[q] = 2 if _vis_lake(ox + ii * _res, oz + jj * _res) else 1
				fixed = lk[q] == 2
			if fixed:
				best = d2
	return INF if best == INF else sqrt(best) * _res

## A road texel (or its ground under the road ceiling within PIN) within GUARD texels of texel (i, j) of tile ij, whose
## ground and road ceiling are g and ct (its own texels read from them, the shared edges past them from _gt, _ct).
func _near_pinned_in(g: PackedFloat32Array, ct: PackedFloat32Array, ij: Vector2i, i: int, j: int) -> bool:
	var per := _n - 1
	if ct.is_empty() and i >= GUARD and j >= GUARD and i < per - GUARD and j < per - GUARD:
		return false
	for dj in range(-GUARD, GUARD + 1):
		var jj := j + dj
		for di in range(-GUARD, GUARD + 1):
			var ii := i + di
			if ii >= 0 and jj >= 0 and ii < per and jj < per:
				if not ct.is_empty() and ct[jj * _n + ii] < g[jj * _n + ii] + PIN:
					return true
			else:
				var gv := _gt(ij.x * per + ii, ij.y * per + jj)
				if not is_nan(gv) and _ct(ij.x * per + ii, ij.y * per + jj) < gv + PIN:
					return true
	return false

## Ceiling of a texel of another tile (INF where none was stamped).
func _cw_at(cws: Dictionary, gx: int, gz: int) -> float:
	var per := _n - 1
	var best := INF
	# a texel on a tile edge belongs to both tiles: either gives the same value
	for ij in [Vector2i(floori(float(gx) / per), floori(float(gz) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz) / per)),
			Vector2i(floori(float(gx) / per), floori(float(gz - 1) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz - 1) / per))]:
		if not cws.has(ij):
			continue
		var i: int = gx - ij.x * per
		var j: int = gz - ij.y * per
		if i >= 0 and j >= 0 and i < _n and j < _n:
			best = minf(best, (cws[ij] as PackedFloat32Array)[j * _n + i])
	return best

## Is a texel of another tile water (stamped Z_WATER)?
func _wet_at(zns: Dictionary, gx: int, gz: int) -> bool:
	var per := _n - 1
	for ij in [Vector2i(floori(float(gx) / per), floori(float(gz) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz) / per)),
			Vector2i(floori(float(gx) / per), floori(float(gz - 1) / per)), Vector2i(floori(float(gx - 1) / per), floori(float(gz - 1) / per))]:
		if not zns.has(ij):
			continue
		var i: int = gx - ij.x * per
		var j: int = gz - ij.y * per
		if i >= 0 and j >= 0 and i < _n and j < _n and (zns[ij] as PackedByteArray)[j * _n + i] == Z_WATER:
			return true
	return false

## 5.10 The base heights (16 m): the same profile at each base texel near a run (water at W - 0.15, so the far trench
## stays shallow and the ribbon shows), then base_h and base_h_img are made again.
func stamp_base(world) -> void:
	var bh: PackedFloat32Array = world.base_h
	var nx: int = world.base_nx
	var nz: int = world.base_nz
	var res: float = world.base_res
	var bc := PackedFloat32Array()
	if world.base_c_img != null:
		bc = (world.base_c_img as Image).get_data().to_float32_array()
	var t0 := Time.get_ticks_usec()
	var done := {}
	var changed := 0
	for ri in runs.size():
		var r: Dictionary = runs[ri]
		for k in (r["P"] as PackedVector2Array).size() - 1:
			var box := _seg_box(r, k)
			for j in range(maxi(0, ceili((box.position.y - world.origin_z) / res)), mini(nz - 1, floori((box.end.y - world.origin_z) / res)) + 1):
				for i in range(maxi(0, ceili((box.position.x - world.origin_x) / res)), mini(nx - 1, floori((box.end.x - world.origin_x) / res)) + 1):
					var q := j * nx + i
					if done.has(q):
						continue
					done[q] = true
					var x: float = world.origin_x + i * res
					var z: float = world.origin_z + j * res
					var v := _base_value(Vector2(x, z), bh[q], bc[q] if bc.size() == bh.size() else INF)
					if absf(v - bh[q]) > 0.001:
						bh[q] = v
						changed += 1
	world.base_h = bh
	world.base_h_img = Image.create_from_data(nx, nz, false, Image.FORMAT_RF, bh.to_byte_array())
	stats["base"] = changed
	stats["base_ms"] = (Time.get_ticks_usec() - t0) / 1000.0

func _base_value(p: Vector2, gv: float, rv: float) -> float:
	var lst = _grid.get(Vector2i(floori(p.x / CELL), floori(p.y / CELL)))
	if lst == null or _vis_lake(p.x, p.y):
		return gv
	var forced := INF
	var lo := -INF
	var up := INF
	var water := false
	for code: int in lst:
		var ri := code >> 16
		var k := code & 0xffff
		var m := measure(ri, k, p)
		if m.is_empty():
			continue
		var r: Dictionary = runs[ri]
		var du: float = m[0]
		var side: int = m[1]
		var t: float = m[2]
		var s := lerpf(r["S"][side][k], r["S"][side][k + 1], t)
		var w := lerpf(r["W"][k], r["W"][k + 1], t)
		var c := lerpf(r["C"][side][k], r["C"][side][k + 1], t)
		if du < 0.0:
			forced = minf(forced, w - 0.15)
			water = true
		elif du <= s:
			forced = minf(forced, c - GROUND_DROP)
		elif du < s + REACH:
			var ex := du - s
			var lv := minf(c - GROUND_DROP - KF * ex, gv + ENV_EASE * (REACH - ex))
			var uv := maxf(c - GROUND_DROP + KC * ex, gv - ENV_EASE * (REACH - ex))
			lo = maxf(lo, lv)
			up = minf(up, uv)
	if not water and rv < gv + PIN:
		return gv
	if forced < INF:
		return forced
	if lo > -INF:
		return up if lo > up else clampf(gv, lo, up)
	return gv

## Free the original tiles read for planning and stamping.
func release() -> void:
	_g.clear()
	_c.clear()

# ------------------------------------------------------------------------------------------------ after load
func has_tile(ij: Vector2i) -> bool:
	return tiles.has(ij)

## A tile's heights as read from its file, with the banks' edits (WorldData.load_tile_heights).
func apply_heights(ij: Vector2i, h: PackedFloat32Array) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null or h.size() != _n * _n:
		return h
	var idx: PackedInt32Array = rec["idx"]
	var hn: PackedFloat32Array = rec["h"]
	for i in idx.size():
		h[idx[i]] = hn[i]
	return h

## 5.8 The road ceiling with the water and deck ceiling merged (a tile with no road ceiling gets one), for terrain.gd.
func merge_ceiling(ij: Vector2i, cd: PackedFloat32Array) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null or not run_tiles.has(ij):
		return cd             # (a tile only the natural channels reach: no ceiling of theirs)
	if cd.size() != _n * _n:
		cd = PackedFloat32Array()
		cd.resize(_n * _n)
		cd.fill(1.0e6)
	var idx: PackedInt32Array = rec["idx"]
	var cw: PackedFloat32Array = rec["cw"]
	for i in idx.size():
		if cw[i] < cd[idx[i]]:
			cd[idx[i]] = cw[i]
	return cd

## (natural channels) Does a carved piece's line stand more than FLOAT_MAX over the ground near (x, z) (water.gd)?
func floats_at(x: float, z: float) -> bool:
	return high_cells.has(Vector2i(floori(x / HIGH_CELL), floori(z / HIGH_CELL)))

## (natural channels) The far-LOD channel ceiling of a tile, n x n (1e6 where none), or empty when the carve has none
## there. terrain.gd folds it in only where its vertices are 2 texels apart or more (the shader's chan_k), so near the
## camera the carved heights alone show (no 3 x 3 window: a narrow stream's banks would sink to its water), and further
## out a vertex takes the lowest within +-chan_k texels, as the road ceiling: the stream stays a line, not dashes.
func chan_ceiling(ij: Vector2i) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null or not rec.has("chq"):
		return PackedFloat32Array()
	var out := PackedFloat32Array()
	out.resize(_n * _n)
	out.fill(1.0e6)
	var cq: PackedInt32Array = rec["chq"]
	var cv: PackedFloat32Array = rec["chv"]
	for x in cq.size():
		out[cq[x]] = minf(out[cq[x]], cv[x])
	return out

## 5.9 Land cover under the banks: a mud bed with no rock or forest; nothing but grass (gravel on the towpath) under the
## strips, so the canopy raise never lifts ground into one; no slope rock on the envelope's banks.
func patch_weights(ij: Vector2i, wa: Image, wb: Image) -> void:
	var rec = tiles.get(ij)
	if rec == null or wa.get_width() != _n or wb.get_width() != _n or wa.get_height() != _n or wb.get_height() != _n:
		return
	if wa.get_format() != Image.FORMAT_RGBA8:
		wa.convert(Image.FORMAT_RGBA8)
	if wb.get_format() != Image.FORMAT_RGBA8:
		wb.convert(Image.FORMAT_RGBA8)
	var da := wa.get_data()
	var db := wb.get_data()
	var idx: PackedInt32Array = rec["idx"]
	var zs: PackedByteArray = rec["zone"]
	for i in idx.size():
		var o := idx[i] * 4
		match zs[i]:
			Z_WATER:
				db[o + 3] = 255
				da[o] = 0
				da[o + 2] = 0
			Z_COPING, Z_GRAVEL, Z_GRASS:
				da[o] = 0
				da[o + 1] = 0
				da[o + 2] = 0
				da[o + 3] = 0
				if zs[i] == Z_GRAVEL:
					db[o + 1] = 255
			Z_ENV:
				da[o + 2] = mini(da[o + 2], 38)
			Z_NBED:
				# (natural channels) a stream's bed: a little of the water bed's mud, no farm or rock (the forest left:
				# the far canopy's raise follows it, and a stream in a wood is under its trees). Not all mud: the
				# weights are filtered and mipmapped, so a full bed texel spread a brown rim past the narrow ribbon's
				# edges and square ends (Sogocycle km 11.24); the stream's water is near opaque over it
				db[o + 3] = maxi(db[o + 3], BED_MUD)
				da[o + 1] = 0
				da[o + 2] = 0
			Z_NBANK:
				# its banks: no crop field's soil, little rock (grass)
				da[o + 1] = 0
				da[o + 2] = mini(da[o + 2], 38)
	wa.set_data(_n, _n, false, Image.FORMAT_RGBA8, da)
	wb.set_data(_n, _n, false, Image.FORMAT_RGBA8, db)

## Dense height change of a tile (edited - original), n x n (scatter re-grounds instances by it). The dry heights: past
## a strip's edge an instance stands on the apron that covers the water ceiling's dip, not in the dip.
func delta_grid(ij: Vector2i) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(_n * _n)
	var rec = tiles.get(ij)
	if rec == null:
		return d
	var idx: PackedInt32Array = rec["idx"]
	var hd: PackedFloat32Array = rec["hd"]
	var ho: PackedFloat32Array = rec["h_old"]
	for i in idx.size():
		d[idx[i]] = hd[i] - ho[i]
	return d

## A tile's baked heights (load_tile_heights) as they would be without the water's ceiling: a texel within one of the
## water drops to the water ceiling (so no terrain triangle rises through the water by a wall), and with 2 m texels the
## triangles on from it dip up to ~2.8 m past it; where a strip ends inside that (a strip narrowed by a road, or one
## raised well above the water) the dip shows past the strip as a ditch. bank_mesh's aprons follow these heights over it.
func dry_heights(ij: Vector2i, h: PackedFloat32Array) -> PackedFloat32Array:
	var rec = tiles.get(ij)
	if rec == null or h.size() != _n * _n:
		return h
	var out := h.duplicate()
	var idx: PackedInt32Array = rec["idx"]
	var hd: PackedFloat32Array = rec["hd"]
	for i in idx.size():
		out[idx[i]] = hd[i]
	return out

func tile_n() -> int:
	return _n

func tile_res() -> float:
	return _res

func log_line() -> String:
	var lv: Array = []
	for L in stats.get("lifted", []):
		lv.append("%.2f" % L)
	var why: Array = []
	for pd in pounds:
		if not bool(pd["lifted"]) and float(pd["length"]) >= POUND_MIN:
			why.append("%s %.0f m: %s" % [str(pd["src"]), float(pd["length"]), str(pd.get("why", ""))])
	var kk: Dictionary = stats.get("kind_km", {})
	var on: Array = []
	for kind in KINDS:
		on.append("%s %.2f km" % [kind, float(kk.get(kind, 0.0))] if _on.has(kind) else "%s off" % kind)
	var ends: Array = []
	for et in END_NAMES.size():
		ends.append("%s %d" % [END_NAMES[et], int(stats["ends"][et])])
	var cr: Array = []
	for kind in ["river", "stream"]:
		if _on.has(kind):
			cr.append("%s %d (%.0f m; natural %.2f km)" % [kind, int(stats["cross"][kind][0]), float(stats["cross"][kind][1]),
				float(stats["natural_km"][kind])])
	return "BANKS: runs %d (%s), crossings walled: %s, culverts by the road %d, pounds %d lifted (L=%s)%s, floating-skipped %.2f km, steep-skipped %.2f km, lake-skipped %d m, short %d, culverted %.2f km (short pieces hidden %d), ends %s, wall breaks %d, plan %.0f ms, stamp %.0f ms, tiles %d, texels %d (envelope %d, new steps over %.0f m %d), base texels %d (%.0f ms)" % [
		int(stats.get("runs", 0)), ", ".join(on), ", ".join(cr) if not cr.is_empty() else "none", int(stats.get("road_culverts", 0)), int(stats.get("pounds", 0)), ",".join(lv),
		("; not lifted: " + "; ".join(why)) if not why.is_empty() else "",
		float(stats.get("float_skip", 0.0)) / 1000.0, float(stats.get("steep_skip", 0.0)) / 1000.0, int(stats.get("lake_skip", 0.0)), int(stats.get("short", 0)),
		float(stats.get("culvert_km", 0.0)), int(stats.get("hidden", 0)), " ".join(ends), int(stats.get("breaks", 0)), float(stats.get("plan_ms", 0.0)),
		float(stats.get("stamp_ms", 0.0)), int(stats.get("tiles", 0)), int(stats.get("texels", 0)), int(stats.get("env", 0)),
		STEP_NEW, int(stats.get("steps", 0)), int(stats.get("base", 0)), float(stats.get("base_ms", 0.0))]

## (natural channels) The carve's log line.
func carve_line() -> String:
	var cs: Dictionary = stats.get("carve", {})
	var re: Dictionary = stats.get("road_ends", {})
	if not carve_on:
		return "STREAMS: channel carve off (--no-stream-carve)"
	return "STREAMS: natural channels carved: stream %.2f km, river %.2f km (under %.0f m wide); tiles %d, texels %d lowered (at most %.2f m), steps grown by more than %.1f m or past 35 degrees %d, steps over %.1f m where there were none %d, far-LOD channel ceilings %d tiles, line over %.1f m above the ground %.2f km (drawn as before), %.0f ms of worker time; ends by the road (V-018): %d carried on %.0f m to a culvert at the verge, free ends rounded %d; by the road but not culverted: heading away %d, by a house or garden %d, ground too high %d, would float %d, something in the way %d, no verge in reach %d; stubs hidden %d; steps to the road's texels behind the headwalls %d" % [
		float(cs.get("stream", 0.0)), float(cs.get("river", 0.0)), OPEN_W, int(cs.get("tiles", 0)), int(cs.get("texels", 0)),
		float(cs.get("max", 0.0)), CARVE_STEP, int(cs.get("steps", 0)), CARVE_STEP, int(cs.get("strict", 0)), int(cs.get("chan", 0)),
		FLOAT_MAX, float(cs.get("high", 0.0)), float(cs.get("us", 0)) / 1000.0, int(re.get("culvert", 0)), float(re.get("m", 0.0)),
		int(re.get("round", 0)), int(re.get("away", 0)), int(re.get("plot", 0)), int(re.get("high", 0)), int(re.get("float", 0)),
		int(re.get("blocked", 0)), int(re.get("far", 0)), int(re.get("stub", 0)), int(cs.get("hsteps", 0))]

# ------------------------------------------------------------------------------------------- original tiles
func _tile_g(ij: Vector2i) -> PackedFloat32Array:
	if not _g.has(ij) and OS.get_thread_caller_id() != OS.get_main_thread_id():
		return _read_tile(ij)[0]          # (a worker: read, not kept; preload_tiles reads what the workers need)
	if not _g.has(ij):
		var h := PackedFloat32Array()
		if _hi.has(ij):
			h = _read_zf32(_dir.path_join("tiles").path_join("t_%d_%d.zf32" % [ij.x, ij.y]))
			if h.size() != _n * _n:
				h = PackedFloat32Array()
		_g[ij] = h
	return _g[ij]

func _tile_c(ij: Vector2i) -> PackedFloat32Array:
	if not _c.has(ij) and OS.get_thread_caller_id() != OS.get_main_thread_id():
		return _read_tile(ij)[1]
	if not _c.has(ij):
		var h := PackedFloat32Array()
		var path := _dir.path_join("tiles").path_join("t_%d_%d_c.zf32" % [ij.x, ij.y])
		if _hi.has(ij) and FileAccess.file_exists(path):
			h = _read_zf32(path)
			if h.size() != _n * _n:
				h = PackedFloat32Array()
		_c[ij] = h
	return _c[ij]

## Original ground at global texel (gx, gz) (NAN off the tiles).
func _gt(gx: int, gz: int) -> float:
	var per := _n - 1
	var ij := Vector2i(floori(float(gx) / per), floori(float(gz) / per))
	var g := _tile_g(ij)
	if g.is_empty():
		return NAN
	return g[(gz - ij.y * per) * _n + (gx - ij.x * per)]

## Road ceiling at global texel (gx, gz) (INF where none).
func _ct(gx: int, gz: int) -> float:
	var per := _n - 1
	var ij := Vector2i(floori(float(gx) / per), floori(float(gz) / per))
	var c := _tile_c(ij)
	if c.is_empty():
		return INF
	return c[(gz - ij.y * per) * _n + (gx - ij.x * per)]

func _ground(x: float, z: float) -> float:
	return _gt(roundi(x / _res), roundi(z / _res))

func _pinned(x: float, z: float) -> bool:
	var gx := roundi(x / _res)
	var gz := roundi(z / _res)
	var g := _gt(gx, gz)
	return not is_nan(g) and _ct(gx, gz) < g + PIN

static func _read_zf32(path: String) -> PackedFloat32Array:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 4:
		return PackedFloat32Array()
	return bytes.slice(4).decompress(bytes.decode_u32(0), FileAccess.COMPRESSION_DEFLATE).to_float32_array()
