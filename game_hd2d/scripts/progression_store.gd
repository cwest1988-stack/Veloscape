extends VBoxContainer
## Grand Tour Bike & Gear Dealership / Garage Collection / Challenges browser.

signal store_changed(store_name: String)
signal wallet_changed
signal open_garage_requested

const GtUI := preload("res://scripts/gt_ui.gd")
const Profile := preload("res://scripts/progression_profile.gd")

const TABS := [
	["collection", "MY COLLECTION"],
	["Ridgeline Cycles", "RIDGELINE CYCLES"],
	["Apex Velo", "APEX VELO"],
	["Corsa Works", "CORSA WORKS"],
	["Clothing", "CLOTHING"],
	["Wheels & Accessories", "WHEELS & GEAR"],
	["challenges", "CHALLENGES"],
]

var store := "collection"
var _msg := ""


func _ready() -> void:
	add_theme_constant_override("separation", 16)


func refresh() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var profile := Profile.load_profile()

	# Top dealership tabs + Open 3D Garage CTA
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	add_child(top)

	for t in TABS:
		var key := str(t[0])
		var lbl := str(t[1])
		var b := Button.new()
		b.text = lbl
		b.custom_minimum_size = Vector2(0, 38)
		GtUI.style_pill_button(b, key == store, 16)
		b.pressed.connect(func():
			store = key
			_msg = ""
			store_changed.emit(key)
			refresh())
		top.add_child(b)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sp)

	var garage_btn := Button.new()
	garage_btn.text = "OPEN 3D GARAGE"
	garage_btn.custom_minimum_size = Vector2(180, 38)
	GtUI.style_pill_button(garage_btn, true, 16)
	garage_btn.pressed.connect(func(): open_garage_requested.emit())
	top.add_child(garage_btn)

	if _msg != "":
		var ml := Label.new()
		ml.text = _msg
		ml.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
		ml.add_theme_font_override("font", HudKit.bold())
		add_child(ml)

	if store == "challenges":
		_build_challenges(profile)
		return

	# Item cards grid
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(grid)

	var owned_list: Array = profile.get("owned", [])
	var loadout: Dictionary = profile.get("loadout", {})
	var count := 0
	for item in Profile.catalog():
		var owned: bool = item.id in owned_list
		if (store == "collection" and not owned) or (store != "collection" and str(item.brand) != store):
			continue
		count += 1
		grid.add_child(_make_item_card(item, profile, owned, loadout.get(item.slot) == item.id))

	if count == 0:
		var empty := Label.new()
		empty.text = "No items in this section yet."
		empty.add_theme_color_override("font_color", GtUI.MUTED)
		add_child(empty)


func _make_item_card(item: Dictionary, profile: Dictionary, owned: bool, equipped: bool) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 174)
	card.add_theme_stylebox_override("panel", GtUI.panel_style(
		Color(0.11, 0.17, 0.26, 0.94) if equipped else Color(0.08, 0.13, 0.20, 0.90),
		10,
		GtUI.GOLD_BRIGHT if equipped else GtUI.STEEL_BORDER))

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	card.add_child(v)

	var top_r := HBoxContainer.new()
	v.add_child(top_r)
	var brand_l := Label.new()
	var tier_s := str(item.get("tier", item.get("slot", ""))).to_upper()
	brand_l.text = "%s  ·  %s" % [str(item.get("brand", "")).to_upper(), tier_s]
	brand_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand_l.add_theme_font_override("font", HudKit.lbl())
	brand_l.add_theme_font_size_override("font_size", 12)
	brand_l.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if equipped else GtUI.MUTED)
	top_r.add_child(brand_l)

	if equipped:
		var eq_l := Label.new()
		eq_l.text = "★ EQUIPPED"
		eq_l.add_theme_font_override("font", HudKit.bold())
		eq_l.add_theme_font_size_override("font_size", 12)
		eq_l.add_theme_color_override("font_color", GtUI.GOOD)
		top_r.add_child(eq_l)

	var nm := Label.new()
	nm.text = str(item.get("name", "Item")).to_upper()
	nm.add_theme_font_override("font", HudKit.num())
	nm.add_theme_font_size_override("font_size", 26)
	nm.add_theme_color_override("font_color", Color.WHITE)
	v.add_child(nm)

	var stats: Dictionary = item.get("stats", {})
	var spec_l := Label.new()
	if str(item.get("slot", "")) == "bike":
		spec_l.text = "TYPE: %s   ·   WEIGHT: %s kg" % [str(stats.get("type", "road")).to_upper(), str(stats.get("weight", 8))]
	else:
		spec_l.text = "SLOT: %s" % str(item.get("slot", "gear")).to_upper()
	spec_l.add_theme_font_size_override("font_size", 14)
	spec_l.add_theme_color_override("font_color", GtUI.MUTED)
	v.add_child(spec_l)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(spacer)

	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 40)
	var required: String = str(item.get("unlock_condition", ""))
	var price := int(item.get("price", 0))
	var balance := float(profile.get("balance", 0.0))
	if equipped:
		btn.text = "EQUIPPED"
		btn.disabled = true
		GtUI.style_pill_button(btn, false, 16)
	elif owned:
		btn.text = "EQUIP"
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
	btn.pressed.connect(func():
		if not Profile.select_item(item_id):
			_msg = "Could not save your selection."
		else:
			_msg = "Equipped %s!" % str(item.get("name", ""))
			wallet_changed.emit()
		refresh())
	v.add_child(btn)
	return card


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
