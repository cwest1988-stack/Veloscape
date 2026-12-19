extends Control
## Garage page of the start menu: bespoke HD-2D pixel-art Male & Female cyclist showcase
## standing beside their customised road bike on an illuminated Grand Tour stage, with
## selectors for rider, kit, and bike on either side. Shop-gated gear unlocks as it is
## purchased in Bike & Gear Shops; changes save to Settings immediately.
## Use via preload("res://scripts/garage.gd").

signal changed

const RIDERS := [["pixel_m", "Pixel man"], ["pixel_f", "Pixel woman"]]
const BIKES := [["rb_road", "Basic Steel Bike"], ["supersix_54", "Cannondale"], ["canyon_endurace", "Canyon Endurace"], ["canyon_ultimate", "Canyon Ultimate"], ["canyon_aeroad", "Canyon Aeroad"], ["ribble_ultra_road", "Ribble Ultra-Road"], ["ribble_ultra_slr", "Ribble Ultra SL R"], ["specialized_roubaix", "Specialized Roubaix"], ["specialized_aethos_2", "Specialized Aethos 2"], ["specialized_tarmac_sl9", "Specialized Tarmac SL9"], ["kinesis_aithein", "Kinesis Aithein"], ["wilier", "Wilier"], ["gif_road", "Classic Heritage"]]
const JERSEYS := ["blue", "red", "navy", "yellow", "green", "black", "white", "orange", "purple"]
const SKINS := ["auto", "pale", "light", "medium", "olive", "tan", "brown", "dark"]
const HAIRS := ["brown", "black", "blonde", "auburn", "grey", "white"]
const SHORTS := ["black", "navy", "grey", "white", "red", "blue", "sky", "green", "yellow", "orange", "pink", "purple"]
const SHOES := ["white", "black", "grey", "navy", "red", "blue", "sky", "green", "yellow", "orange", "pink", "purple"]
const FRAMES := ["auto", "black", "white", "grey", "navy", "red", "blue", "sky", "green", "yellow", "orange", "pink", "purple"]

const Profile := preload("res://scripts/progression_profile.gd")
const GaragePixelArt := preload("res://scripts/garage_pixel_art.gd")

var _showcase: GaragePixelArt
var _kit_note: Label
var _bike_note: Label
var _selector_refreshers: Array = []
var focus_first: Control


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not Array(OS.get_cmdline_user_args()).any(func(arg): return arg.begins_with("--kit=")):
		Profile.enforce_owned_settings()
	_build_showcase()
	_build_panels()


func _build_showcase() -> void:
	_showcase = GaragePixelArt.new()
	UIWidgets.place(_showcase, 0.5, 0.5, -390, -370, 780, 760)
	add_child(_showcase)
	move_child(_showcase, 0)


func _build_panels() -> void:
	# Left: the rider and their kit.
	var left := _panel(0.0, 80, 152, 410, 700)
	var rider_lbl := UIWidgets.ink_label("RIDER", 14, UIWidgets.accent())
	rider_lbl.add_theme_font_override("font", HudKit.bold())
	left.add_child(rider_lbl)
	focus_first = _selector(left, "Character", "rider_model", _riders().map(func(r): return r[0]), _riders().map(func(r): return r[1]))
	_selector(left, "Skin", "skin_tone", SKINS, SKINS.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(left, "Hair", "hair_color", HAIRS, HAIRS.map(func(s): return s.capitalize()))
	left.add_child(_gap(8))
	var kit_lbl := UIWidgets.ink_label("KIT", 14, UIWidgets.accent())
	kit_lbl.add_theme_font_override("font", HudKit.bold())
	left.add_child(kit_lbl)
	var helmets: Array = ["auto"] + JERSEYS
	_selector(left, "Jersey", "jersey_color", helmets, helmets.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(left, "Pattern", "jersey_pattern", Settings.JERSEY_PATTERNS, ["Plain", "Hoops", "Chest band", "Sash", "Team"])
	var pcols: Array = ["auto"] + SHORTS
	_selector(left, "Pattern colour", "jersey_color2", pcols, pcols.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(left, "Helmet", "helmet_color", helmets, helmets.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(left, "Bib shorts", "shorts_color", SHORTS, SHORTS.map(func(s): return s.capitalize()))
	_selector(left, "Shoes", "shoe_color", SHOES, SHOES.map(func(s): return s.capitalize()))
	_selector(left, "Socks", "sock_color", SHOES, SHOES.map(func(s): return s.capitalize()))
	var lenses: Array = ["standard", "smoke", "red", "gold", "green", "purple", "clear", "none"]
	_selector(left, "Glasses", "glasses", lenses, lenses.map(func(s): return "Blue mirror" if s == "standard" else ("No glasses" if s == "none" else s.capitalize())))
	_selector(left, "Glasses frame", "glasses_frame", SHOES, SHOES.map(func(s): return s.capitalize()))
	_kit_note = UIWidgets.ink_label("", 14, UIWidgets.INK_MUTED)
	_kit_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	left.add_child(_kit_note)

	# Right: the bike.
	var right := _panel(1.0, -490, 152, 410, 380)
	var bike_lbl := UIWidgets.ink_label("BIKE", 14, UIWidgets.accent())
	bike_lbl.add_theme_font_override("font", HudKit.bold())
	right.add_child(bike_lbl)
	_selector(right, "Bike", "bike_model", BIKES.map(func(b): return b[0]), BIKES.map(func(b): return b[1]))
	_selector(right, "Frame colour", "frame_color", FRAMES, FRAMES.map(func(s): return "Standard" if s == "auto" else s.capitalize()))
	_selector(right, "Wheel depth", "wheel_depth", Settings.WHEEL_DEPTHS, Settings.WHEEL_DEPTHS.map(func(d): return "%s mm" % d))
	_selector(right, "Tyres", "tyre_wall", ["black", "tan"], ["Black", "Tan wall"])
	_bike_note = UIWidgets.ink_label("Start with the Basic Steel Bike & Blue Jersey. Buy bikes, wheels, kit & paint in Bike & Gear Shops.", 14, UIWidgets.INK_MUTED)
	_bike_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	right.add_child(_bike_note)
	_update_note()


func _panel(ax: float, x: float, y: float, w: float, h: float) -> VBoxContainer:
	var p := PanelContainer.new()
	UIWidgets.place(p, ax, 0.0, x, y, w, h)
	add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	return v


func _gap(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _riders() -> Array:
	return RIDERS.filter(func(r): return Settings.rider_models().has(r[0]))


func _allowed_indices(key: String, values: Array) -> Array:
	if not Profile.STARTER_SETTINGS.has(key):
		var all_idx: Array = []
		for i in values.size():
			all_idx.append(i)
		return all_idx
	var owned_vals := Profile.unlocked_values(key)
	var out: Array = []
	for i in values.size():
		if str(values[i]) in owned_vals:
			out.append(i)
	if out.is_empty():
		out.append(0)
	return out


func _selector(parent: Container, title: String, key: String, values: Array, labels: Array) -> Button:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	var l := UIWidgets.ink_label(title, 18)
	l.custom_minimum_size = Vector2(126, 0)
	h.add_child(l)
	var prev := Button.new()
	prev.text = "<"
	prev.custom_minimum_size = Vector2(38, 38)
	h.add_child(prev)
	var val := UIWidgets.ink_label("", 18, UIWidgets.INK, HORIZONTAL_ALIGNMENT_CENTER)
	val.add_theme_font_override("font", HudKit.bold())
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	val.clip_text = true
	h.add_child(val)
	var nxt := Button.new()
	nxt.text = ">"
	nxt.custom_minimum_size = Vector2(38, 38)
	h.add_child(nxt)
	parent.add_child(h)
	var show := func() -> void:
		var allowed := _allowed_indices(key, values)
		var cur_i := values.find(str(Settings.get(key)))
		if cur_i < 0 or cur_i not in allowed:
			cur_i = int(allowed[0])
		var locked_single := Profile.STARTER_SETTINGS.has(key) and allowed.size() <= 1
		prev.disabled = locked_single
		nxt.disabled = locked_single
		prev.tooltip_text = "Buy more options in Bike & Gear Shops" if locked_single else ""
		nxt.tooltip_text = "Buy more options in Bike & Gear Shops" if locked_single else ""
		val.text = str(labels[cur_i])
		var n := str(labels[cur_i]).length()
		val.add_theme_font_size_override("font_size", 18 if n <= 14 else (15 if n <= 18 else 14))
	show.call()
	_selector_refreshers.append(show)
	var step := func(d: int) -> void:
		var allowed := _allowed_indices(key, values)
		if allowed.size() <= 1:
			return
		var cur_i := values.find(str(Settings.get(key)))
		var pos := allowed.find(cur_i)
		if pos < 0:
			pos = 0
		var next_i := int(allowed[posmod(pos + d, allowed.size())])
		Settings.set(key, values[next_i])
		Settings.save_settings()
		show.call()
		_apply()
	prev.pressed.connect(step.bind(-1))
	nxt.pressed.connect(step.bind(1))
	return prev


func refresh_unlocked() -> void:
	if not Array(OS.get_cmdline_user_args()).any(func(arg): return arg.begins_with("--kit=")):
		Profile.enforce_owned_settings()
	for fn in _selector_refreshers:
		(fn as Callable).call()
	_apply()


func _apply() -> void:
	if _showcase != null and is_instance_valid(_showcase):
		_showcase.rebuild()
	_update_note()
	changed.emit()


func _update_note() -> void:
	if _kit_note:
		_kit_note.text = "Locked items unlock automatically when purchased in Bike & Gear Shops."
