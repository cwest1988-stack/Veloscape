extends Control
## Grand Tour cycling hub home screen: full-bleed illustrated town map,
## five synced floating map markers with gold selection pin, bottom 5-card dock,
## UCI-striped VELOSCAPE header, and action footer.

signal destination(page: String)
signal tool_action(action: String)

const GtUI := preload("res://scripts/gt_ui.gd")

const MAP_ASPECT := 16.0 / 9.0

const DESTINATIONS := [
	{
		"id": "garage",
		"label": "GARAGE",
		"desc": "CUSTOMISE YOUR RIDER, KIT, AND BIKE — OR VISIT THE BIKE SHOPS",
		"map_pos": Vector2(0.175, 0.505),
		"card_art": "card_garage.jpg",
	},
	{
		"id": "ride",
		"label": "GO RIDE",
		"desc": "CHOOSE A ROUTE, IMPORT A GPX FILE, AND HIT THE ROAD",
		"map_pos": Vector2(0.355, 0.305),
		"card_art": "card_go_ride.jpg",
	},
	{
		"id": "journeys",
		"label": "JOURNEYS",
		"desc": "EPIC CONTINUOUS JOURNEYS LIKE COAST TO COAST — STOP AND RESUME ANYWHERE",
		"map_pos": Vector2(0.185, 0.245),
		"card_art": "go_ride_bg.jpg",
	},
	{
		"id": "top_climbs",
		"label": "GO CLIMB",
		"desc": "CONQUER THE UK TOP 100 CLIMBS AND ROUTE SUMMITS FOR BADGES",
		"map_pos": Vector2(0.60, 0.165),
		"card_art": "card_go_climb.jpg",
	},
	{
		"id": "velodrome",
		"label": "VELODROME",
		"desc": "STRUCTURED WORKOUTS, INTERVALS, AND TRACK TRAINING",
		"map_pos": Vector2(0.795, 0.375),
		"card_art": "card_velodrome.jpg",
	},
	{
		"id": "coffee",
		"label": "COFFEE SHOP",
		"desc": "CAREER STATS, RIDE HISTORY, PERSONAL RECORDS, AND CHALLENGES",
		"map_pos": Vector2(0.565, 0.535),
		"card_art": "card_coffee.jpg",
	},
]

var header: Control
var footer: Control
var quick_bar: HBoxContainer
var _map_overlay: Control
var _map_buttons: Array = []
var _dock_cards: Array = []
var _selected := -1
var _pulse_t := 0.0
var focus_first: Control


## Include the illustrated building below the label in its click and touch target.
class MapButton extends Button:
	func _has_point(point: Vector2) -> bool:
		return Rect2(Vector2(-18, -6), size + Vector2(36, 106)).has_point(point)


class PinOverlay extends Control:
	var pin_screen_pos := Vector2.ZERO
	var pulse := 0.0

	func _init() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if pin_screen_pos == Vector2.ZERO:
			return
		var p := pin_screen_pos
		var bob := sin(pulse * 3.6) * 3.0
		var tip := p + Vector2(0, 34.0 + bob)
		var head := tip + Vector2(0, -24.0)

		# Subtle pulsing ground beacon ring beneath the pin tip
		var ring_t := fmod(pulse * 0.75, 1.0)
		var ring_r := lerpf(6.0, 26.0, ring_t)
		var ring_a := (1.0 - ring_t) * 0.65
		draw_set_transform(p + Vector2(0, 38.0), 0.0, Vector2(1.4, 0.62))
		draw_arc(Vector2.ZERO, ring_r, 0, TAU, 28, Color(1.0, 0.78, 0.25, ring_a), 2.5, true)
		draw_circle(Vector2.ZERO, 5.0, Color(0.08, 0.12, 0.18, 0.45))
		draw_set_transform(Vector2.ZERO)

		# Teardrop gold pin with dark outline
		var pts := PackedVector2Array()
		var r := 12.5
		pts.append(tip)
		for i in range(0, 19):
			var ang := lerpf(deg_to_rad(145.0), deg_to_rad(395.0), float(i) / 18.0)
			pts.append(head + Vector2(cos(ang), sin(ang)) * r)
		draw_colored_polygon(pts, Color("ffbe38"))
		var out := pts.duplicate()
		out.append(pts[0])
		draw_polyline(out, Color("241807"), 2.2, true)
		draw_circle(head, 4.5, Color("663c08"))
		draw_circle(head + Vector2(-1, -1), 1.8, Color("ffe8a6"))


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(_layout_markers)

	# 1. Full-bleed illustrated hub map
	var bg := GtUI.Backdrop.new("hub_map.jpg", 0.46, 0.16)
	add_child(bg)

	# 2. Animated gold selection pin overlay (drawn behind map badges, over map)
	_map_overlay = PinOverlay.new()
	add_child(_map_overlay)

	# 3. Five floating interactive map badges
	for i in DESTINATIONS.size():
		var d: Dictionary = DESTINATIONS[i]
		var btn := MapButton.new()
		btn.text = str(d["label"])
		btn.custom_minimum_size = Vector2(126, 36)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var idx := i
		var page_id := str(d["id"])
		btn.mouse_entered.connect(func(): _set_selected(idx))
		btn.focus_entered.connect(func(): _set_selected(idx))
		btn.pressed.connect(func(): _activate(page_id))
		add_child(btn)
		_map_buttons.append(btn)

	# 4. Bottom 6-card destination dock
	quick_bar = HBoxContainer.new()
	quick_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	quick_bar.add_theme_constant_override("separation", 14)
	quick_bar.anchor_left = 0.0
	quick_bar.anchor_right = 1.0
	quick_bar.anchor_top = 1.0
	quick_bar.anchor_bottom = 1.0
	quick_bar.offset_left = 0.0
	quick_bar.offset_right = 0.0
	quick_bar.offset_top = -236.0
	quick_bar.offset_bottom = -64.0
	quick_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(quick_bar)

	for i in DESTINATIONS.size():
		var d: Dictionary = DESTINATIONS[i]
		var card := _make_dock_card(i, d)
		quick_bar.add_child(card)
		_dock_cards.append(card)
	if not _dock_cards.is_empty():
		focus_first = _dock_cards[0]

	# 5. Top Grand Tour Header
	header = GtUI.HeaderBar.new("", false, true)
	header.action_requested.connect(func(act: String): tool_action.emit(act))
	add_child(header)

	# 6. Bottom Grand Tour Footer
	footer = GtUI.FooterBar.new("SELECT DESTINATION", "CHOOSE A LOCATION TO VISIT", false)
	footer.hint_pressed.connect(_on_footer_hint)
	add_child(footer)
	footer.set_hints([
		["ENTER", "SELECT", "select"],
		["S", "BIKE SHOPS", "shops"],
		["G", "BIKE STATUS", "garage"],
	])

	_set_selected(0)
	call_deferred("_layout_markers")


func _make_dock_card(idx: int, d: Dictionary) -> Button:
	var card := Button.new()
	card.custom_minimum_size = Vector2(216, 166)
	card.pivot_offset = Vector2(108, 83)
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.clip_contents = false
	card.text = ""
	# Keep accessible text in metadata for tests & tooltips
	card.tooltip_text = str(d["label"])
	card.set_meta("dest_label", str(d["label"]))
	card.set_meta("dest_id", str(d["id"]))

	var inner := VBoxContainer.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.offset_left = 5
	inner.offset_top = 5
	inner.offset_right = -5
	inner.offset_bottom = -5
	inner.add_theme_constant_override("separation", 0)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(inner)

	var img_panel := PanelContainer.new()
	img_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	img_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color("162232")
	isb.set_corner_radius_all(4)
	isb.content_margin_left = 0
	isb.content_margin_right = 0
	isb.content_margin_top = 0
	isb.content_margin_bottom = 0
	img_panel.add_theme_stylebox_override("panel", isb)
	img_panel.clip_contents = true
	inner.add_child(img_panel)

	var tr := TextureRect.new()
	tr.texture = GtUI.tex(str(d["card_art"]))
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	img_panel.add_child(tr)

	var label_bar := PanelContainer.new()
	label_bar.custom_minimum_size = Vector2(0, 34)
	label_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(label_bar)

	var lbl := Label.new()
	lbl.text = str(d["label"])
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_override("font", HudKit.num())
	lbl.add_theme_font_size_override("font_size", 20)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label_bar.add_child(lbl)

	card.set_meta("label_bar", label_bar)
	card.set_meta("label", lbl)

	var page_id := str(d["id"])
	card.mouse_entered.connect(func(): _set_selected(idx))
	card.focus_entered.connect(func(): _set_selected(idx))
	card.pressed.connect(func(): _activate(page_id))
	return card


func _process(dt: float) -> void:
	if not is_visible_in_tree():
		return
	_pulse_t += dt
	if _map_overlay != null:
		_map_overlay.pulse = _pulse_t
		_map_overlay.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed("ui_left"):
		_set_selected(posmod(_selected - 1, DESTINATIONS.size()))
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_right"):
		_set_selected(posmod(_selected + 1, DESTINATIONS.size()))
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		var f := get_viewport().gui_get_focus_owner()
		# If focus is on a header tool button, let it handle its own press
		if f != null and header != null and header.is_ancestor_of(f):
			return
		_activate(str(DESTINATIONS[_selected]["id"]))
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode
		if kc == KEY_G:
			_activate("garage")
			get_viewport().set_input_as_handled()
		elif kc == KEY_S:
			tool_action.emit("shops")
			get_viewport().set_input_as_handled()


func _on_footer_hint(id: String) -> void:
	match id:
		"select":
			_activate(str(DESTINATIONS[_selected]["id"]))
		"shops":
			tool_action.emit("shops")
		"garage":
			_activate("garage")


func _activate(page_id: String) -> void:
	destination.emit(page_id)


func _set_selected(idx: int) -> void:
	if idx == _selected:
		return
	var previous := _selected
	_selected = clampi(idx, 0, DESTINATIONS.size() - 1)
	for i in DESTINATIONS.size():
		if previous >= 0 and i != previous and i != _selected:
			continue
		var active := i == _selected
		var mb: Button = _map_buttons[i]
		mb.add_theme_font_override("font", HudKit.num())
		mb.add_theme_font_size_override("font_size", 22)
		var norm := GtUI.pill_style(
			Color("22354a") if active else Color(0.11, 0.17, 0.25, 0.94),
			GtUI.GOLD_BRIGHT if active else Color("85a0bc"),
			3 if active else 2, 7, 16, 4)
		norm.shadow_color = GtUI.GOLD_GLOW if active else Color(0, 0, 0, 0.55)
		norm.shadow_size = 12 if active else 6
		var hov := norm.duplicate()
		hov.border_color = GtUI.GOLD_BRIGHT
		mb.add_theme_stylebox_override("normal", norm)
		mb.add_theme_stylebox_override("hover", hov)
		mb.add_theme_stylebox_override("pressed", hov)
		mb.add_theme_stylebox_override("focus", hov)
		for k in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]:
			mb.add_theme_color_override(k, Color.WHITE)

		var card: Button = _dock_cards[i]
		var csb := GtUI.card_style(active, 9, Color("293c52") if active else Color("1c2b3d"))
		var chv := GtUI.card_style(true, 9, Color("2e445c"))
		card.add_theme_stylebox_override("normal", csb)
		card.add_theme_stylebox_override("hover", chv)
		card.add_theme_stylebox_override("pressed", chv)
		card.add_theme_stylebox_override("focus", chv)
		var lbar: PanelContainer = card.get_meta("label_bar")
		var lsb := StyleBoxFlat.new()
		lsb.bg_color = Color("b97d22") if active else Color("172434")
		lsb.corner_radius_bottom_left = 5
		lsb.corner_radius_bottom_right = 5
		lsb.border_width_top = 2
		lsb.border_color = GtUI.GOLD_BRIGHT if active else Color("3c536d")
		lbar.add_theme_stylebox_override("panel", lsb)
		var lbl: Label = card.get_meta("label")
		lbl.add_theme_color_override("font_color", Color.WHITE if active else Color("dce7f4"))
		var target_scale := Vector2(1.045, 1.045) if active else Vector2.ONE
		if card.is_inside_tree():
			var tw := card.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(card, "scale", target_scale, 0.14)
		else:
			card.scale = target_scale

	if footer != null:
		var d: Dictionary = DESTINATIONS[_selected]
		footer.set_prompt("SELECT DESTINATION", str(d["label"]) + " — " + str(d["desc"]))
	_update_pin()


func _map_to_screen(norm: Vector2) -> Vector2:
	if size.x < 1.0 or size.y < 1.0:
		return Vector2.ZERO
	var vw := size.x
	var vh := size.y
	var v_aspect := vw / vh
	var draw_w := vw
	var draw_h := vh
	if v_aspect > MAP_ASPECT:
		draw_w = vw
		draw_h = vw / MAP_ASPECT
	else:
		draw_h = vh
		draw_w = vh * MAP_ASPECT
	var ox := (vw - draw_w) * 0.5
	var oy := (vh - draw_h) * 0.5
	return Vector2(ox + norm.x * draw_w, oy + norm.y * draw_h)


func _layout_markers() -> void:
	for i in DESTINATIONS.size():
		if i >= _map_buttons.size():
			break
		var btn: Button = _map_buttons[i]
		btn.reset_size()
		var p := _map_to_screen(DESTINATIONS[i]["map_pos"])
		# Keep the targets accessible when the cover image is cropped on narrow or wide screens.
		var top_left := p - btn.size * 0.5
		var limit := size - btn.size - Vector2(20, 250)
		btn.position = top_left.clamp(Vector2(20, 112), limit.max(Vector2(20, 112))).round()
	_update_pin()


func _update_pin() -> void:
	if _map_overlay == null or _selected < 0 or _selected >= DESTINATIONS.size():
		return
	if _selected >= _map_buttons.size():
		return
	var marker: Button = _map_buttons[_selected]
	_map_overlay.pin_screen_pos = marker.get_rect().get_center() + Vector2(0, 14.0)
	_map_overlay.queue_redraw()


func refresh_meta() -> void:
	if header != null:
		header.refresh_status()
	_layout_markers()
