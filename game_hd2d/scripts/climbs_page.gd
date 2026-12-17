extends Control
## The CLIMBS page (owner, 20 Nov 2026: "top 100 cycling climbs in the uk ... group each by location in
## country"). Reads <data root>/climbs/uk_top100.json (tools/make_climb_gpx.py fills in the GPX files and
## figures): regions on the left (badges earned / climbs), that region's climbs in the middle (badge,
## number, name, length, height gain, average gradient, built or not), the selected climb on the right
## with one button: BUILD & RIDE (the world is built from its GPX by the importer, about half a minute)
## or RIDE. menu.gd puts it on its "climbs" page and handles the two signals.
## Use with preload (no class_name).

signal build_requested(climb: Dictionary)
signal ride_requested(world_dir: String)

const Badges := preload("res://scripts/badges.gd")

var data := {}
var climbs: Array = []
var regions: Array = []
var _region := ""
var _shown: Array = []          # climbs in the middle list, in order
var _sel = null                 # the selected climb
var _reg_list: ItemList
var _list: ItemList
var _title: Label
var _sub: Label
var _stats: Label
var _status: Label
var _badge: TextureRect
var _go: Button
var _clear: Button             # "Clear badge" (asks again before it does it)
var _clear_armed := false
var _count: Label
var focus_first: Control

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count = UIWidgets.label("", 24, UIWidgets.accent())
	_count.add_theme_font_override("font", HudKit.num())
	UIWidgets.place(_count, 1.0, 0.0, -680, 38, 600, 40)
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(_count)
	var left := _card(0.0, 80, 160, 420, 760)
	left.add_child(_small("REGIONS"))
	_reg_list = ItemList.new()
	_reg_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_reg_list.item_selected.connect(func(i): _pick_region(i))
	left.add_child(_reg_list)
	focus_first = _reg_list
	var mid := _card(0.0, 520, 160, 760, 760)
	mid.add_child(_small("CLIMBS"))
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.fixed_icon_size = Vector2i(40, 40)
	_list.item_selected.connect(func(i): _pick(i))
	_list.item_activated.connect(func(_i): _on_go())
	mid.add_child(_list)
	var right := _card(1.0, -620, 160, 540, 760)
	right.add_child(_small("CLIMB"))
	_badge = TextureRect.new()
	_badge.custom_minimum_size = Vector2(150, 150)
	_badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	right.add_child(_badge)
	_title = UIWidgets.ink_label("", 36, UIWidgets.INK)
	_title.add_theme_font_override("font", HudKit.num())
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_title)
	_sub = UIWidgets.ink_label("", 18, UIWidgets.INK_MUTED)
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_sub)
	_stats = UIWidgets.ink_label("", 20, UIWidgets.INK)
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_stats)
	_status = UIWidgets.ink_label("", 17, UIWidgets.INK_MUTED)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_status)
	var sp := Control.new()
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(sp)
	_clear = Button.new()
	_clear.custom_minimum_size = Vector2(0, 48)
	_clear.add_theme_font_size_override("font_size", 19)
	_clear.pressed.connect(_on_clear)
	right.add_child(_clear)
	_go = Button.new()
	_go.custom_minimum_size = Vector2(0, 62)
	_go.add_theme_font_size_override("font_size", 28)
	UIWidgets.style_primary_button(_go)
	_go.pressed.connect(_on_go)
	right.add_child(_go)
	refresh()

func _card(ax: float, x: float, y: float, w: float, h: float) -> VBoxContainer:
	var p := PanelContainer.new()
	UIWidgets.place(p, ax, 0.0, x, y, w, h)
	add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	return v

func _small(t: String) -> Label:
	var l := UIWidgets.ink_label(t, 14, UIWidgets.accent())
	l.add_theme_font_override("font", HudKit.bold())
	return l

static func world_slug(id: String) -> String:
	var r := RegEx.new()
	r.compile("[^A-Za-z0-9]+")
	return "climb-" + r.sub(id, "-", true).strip_edges().to_lower().trim_prefix("-").trim_suffix("-")

static func world_dir_of(c: Dictionary) -> String:
	return Settings.worlds_dir().path_join(world_slug(str(c.get("id", ""))))

static func is_built(c: Dictionary) -> bool:
	return FileAccess.file_exists(world_dir_of(c).path_join("world.json"))

static func climbs_file() -> String:
	return Settings.data_root().path_join("climbs").path_join("uk_top100.json")

func refresh() -> void:
	data = {}
	var p := climbs_file()
	if FileAccess.file_exists(p):
		var d = JSON.parse_string(FileAccess.get_file_as_string(p))
		if typeof(d) == TYPE_DICTIONARY:
			data = d
	climbs = data.get("climbs", [])
	regions = data.get("regions", [])
	if regions.is_empty():
		for c in climbs:
			if not regions.has(str(c.get("region", ""))):
				regions.append(str(c.get("region", "")))
	var badges := Badges.load_all()
	_count.text = "%d / %d badges" % [badges.keys().filter(func(k): return climbs.any(func(c): return str(c.get("id")) == k)).size(), climbs.size()]
	_reg_list.clear()
	_reg_list.add_item("All climbs   %d / %d" % [_earned_in("", badges), climbs.size()])
	for r in regions:
		var n := climbs.filter(func(c): return str(c.get("region")) == r).size()
		_reg_list.add_item("%s   %d / %d" % [r, _earned_in(r, badges), n], Badges.badge_texture(r, _earned_in(r, badges) > 0, 32))
	if climbs.is_empty():
		_title.text = "No climbs list"
		_sub.text = "climbs/uk_top100.json was not found beside the game."
		_stats.text = ""
		_status.text = ""
		_go.disabled = true
		return
	var ri := 0 if _region == "" else regions.find(_region) + 1
	_reg_list.select(maxi(ri, 0))
	_pick_region(maxi(ri, 0))

func _earned_in(region: String, badges: Dictionary) -> int:
	var n := 0
	for c in climbs:
		if (region == "" or str(c.get("region")) == region) and badges.has(str(c.get("id"))):
			n += 1
	return n

func _pick_region(i: int) -> void:
	_region = "" if i <= 0 else str(regions[i - 1])
	var badges := Badges.load_all()
	_shown = climbs.filter(func(c): return _region == "" or str(c.get("region")) == _region)
	_list.clear()
	for c in _shown:
		var got := badges.has(str(c.get("id")))
		var figs := ""
		if c.has("length_m"):
			figs = "   %.1f km  +%d m  %.1f%%" % [float(c["length_m"]) / 1000.0, int(c.get("gain_m", 0)), float(c.get("avg_pct", 0.0))]
		var built := "" if is_built(c) else "   (not built)"
		_list.add_item("%3d   %s%s%s" % [int(c.get("n", 0)), str(c.get("name", "?")), figs, built],
			Badges.badge_texture(str(c.get("region", "")), got, 40))
	if not _shown.is_empty():
		var keep := 0
		if _sel != null:
			for k in _shown.size():
				if str(_shown[k].get("id")) == str(_sel.get("id")):
					keep = k
		_list.select(keep)
		_pick(keep)

func _pick(i: int) -> void:
	if i < 0 or i >= _shown.size():
		return
	var c: Dictionary = _shown[i]
	_sel = c
	_clear_armed = false
	var badges := Badges.load_all()
	var b = badges.get(str(c.get("id")))
	_badge.texture = Badges.badge_texture(str(c.get("region", "")), b != null, 128)
	_title.text = "%d. %s" % [int(c.get("n", 0)), str(c.get("name", "?"))]
	_sub.text = "%s\n%s  ·  %s" % [str(c.get("area", "")), str(c.get("region", "")), str(c.get("side", ""))]
	if c.has("length_m"):
		_stats.text = "%.2f km   +%d m\naverage %.1f%%   steepest %.0f%%   x%.1f at average" % [float(c["length_m"]) / 1000.0,
			int(c.get("gain_m", 0)), float(c.get("avg_pct", 0.0)), float(c.get("max_pct", 0.0)), preload("res://scripts/ride_coins.gd").grade_multiplier(float(c.get("avg_pct", 0.0)))]
	else:
		_stats.text = ""
	var lines: Array = []
	if b != null:
		lines.append("Badge earned  ·  best %s  ·  %d ride%s" % [_fmt(float(b.get("best", 0.0))), int(b.get("attempts", 1)),
			"" if int(b.get("attempts", 1)) == 1 else "s"])
	else:
		lines.append("Ride it to the summit to earn the badge.")
	var built := is_built(c)
	var no_gpx := not built and str(c.get("gpx", "")) == ""
	if no_gpx:
		# (the button is greyed out: say why, rather than a button that does nothing)
		lines.append("Not available yet: this climb's route (GPX) hasn't been made. Run tools/make_climb_gpx.py, then update the game.")
	else:
		lines.append("Choose a warm-up lead-in of 0-15 km on the next page." if built
			else "Not built yet: the first ride builds its world (about half a minute, longer the first time in a new county).")
	_status.text = "\n".join(lines)
	_clear.visible = b != null
	_clear.text = "Clear badge"
	for k in ["font_color", "font_hover_color", "font_pressed_color"]:
		_clear.remove_theme_color_override(k)
	_go.text = "RIDE" if built else "BUILD & RIDE"
	_go.disabled = not built and str(c.get("gpx", "")) == ""

## Clear the selected climb's badge: the first press asks, the second does it.
func _on_clear() -> void:
	if _sel == null:
		return
	if not _clear_armed:
		_clear_armed = true
		_clear.text = "Press again to clear this badge"
		for k in ["font_color", "font_hover_color", "font_pressed_color"]:
			_clear.add_theme_color_override(k, Color("c0392b"))
		return
	_clear_armed = false
	Badges.clear(str(_sel.get("id", "")))
	refresh()

func _on_go() -> void:
	if _sel == null:
		return
	if is_built(_sel):
		ride_requested.emit(world_dir_of(_sel))
	else:
		build_requested.emit(_sel)

static func _fmt(t: float) -> String:
	var m := int(t) / 60
	return "%d:%04.1f" % [m, t - m * 60]
