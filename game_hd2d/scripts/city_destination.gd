extends VBoxContainer
## Grand Tour Coffee Shop (career logbook, stats, PRs) & Velodrome (structured workouts & track hub).

const GtUI := preload("res://scripts/gt_ui.gd")
const Profile := preload("res://scripts/progression_profile.gd")
const Segments := preload("res://scripts/segments.gd")

signal climb_requested(path: String, start_m: float, end_m: float)
signal built_in_requested
signal workouts_requested
signal challenges_requested
signal velodrome_free_ride_requested(slug: String)
signal velodrome_workout_requested(workout_index: int, slug: String)
signal velodrome_venue_changed(slug: String)

var selected_velodrome := "velodrome-lee-valley"
var _last_workouts: Array = []


func _ready() -> void:
	add_theme_constant_override("separation", 16)


func refresh(page: String, worlds: Array, workouts_list: Array = []) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	match page:
		"velodrome":
			_velodrome(workouts_list)
		"coffee":
			_coffee(worlds)


func _stat_tile(title: String, value: String, sub := "") -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.08, 0.13, 0.20, 0.90), 8, GtUI.STEEL_BORDER))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	p.add_child(v)
	var tl := Label.new()
	tl.text = title.to_upper()
	tl.add_theme_font_override("font", HudKit.lbl())
	tl.add_theme_font_size_override("font_size", 12)
	tl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	v.add_child(tl)
	var vl := Label.new()
	vl.text = value
	vl.add_theme_font_override("font", HudKit.num())
	vl.add_theme_font_size_override("font_size", 36)
	vl.add_theme_color_override("font_color", Color.WHITE)
	v.add_child(vl)
	if sub != "":
		var sl := Label.new()
		sl.text = sub
		sl.add_theme_font_size_override("font_size", 14)
		sl.add_theme_color_override("font_color", GtUI.MUTED)
		v.add_child(sl)
	return p


func _section_panel(title: String) -> VBoxContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.08, 0.13, 0.20, 0.90), 10, GtUI.STEEL_BORDER))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	var h := Label.new()
	h.text = title.to_upper()
	h.add_theme_font_override("font", HudKit.num())
	h.add_theme_font_size_override("font_size", 24)
	h.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	v.add_child(h)
	var sep := ColorRect.new()
	sep.color = Color(1, 1, 1, 0.12)
	sep.custom_minimum_size = Vector2(0, 1)
	v.add_child(sep)
	return v


func _velodrome(workouts_list: Array) -> void:
	_last_workouts = workouts_list
	var is_outdoor := selected_velodrome == "velodrome-outdoor-500m"
	var venue_tag := "500M OUTDOOR TRACK" if is_outdoor else "LEE VALLEY 250M"

	# Top Velodrome header strip
	var hdr := PanelContainer.new()
	hdr.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.08, 0.13, 0.20, 0.92), 10, GtUI.GOLD))
	add_child(hdr)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	hdr.add_child(hb)

	var txt := VBoxContainer.new()
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	txt.add_theme_constant_override("separation", 4)
	hb.add_child(txt)
	var tag := Label.new()
	tag.text = "TRACK TRAINING & STRUCTURED WORKOUTS  ·  2 VELODROME VENUES"
	tag.add_theme_font_override("font", HudKit.lbl())
	tag.add_theme_font_size_override("font_size", 13)
	tag.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	txt.add_child(tag)
	var ttl := Label.new()
	ttl.text = "VELODROME ARENAS"
	ttl.add_theme_font_override("font", HudKit.num())
	ttl.add_theme_font_size_override("font_size", 32)
	ttl.add_theme_color_override("font_color", Color.WHITE)
	txt.add_child(ttl)
	var desc := Label.new()
	desc.text = "Choose between London's 250 m indoor Lee Valley VeloPark or the open-air 500 m concrete park track. All ERG workouts and Zwift .zwo sessions launch straight onto your chosen velodrome."
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_font_size_override("font_size", 15)
	desc.add_theme_color_override("font_color", GtUI.MUTED)
	txt.add_child(desc)

	var cta := Button.new()
	cta.text = "ALL WORKOUTS & .ZWO"
	cta.custom_minimum_size = Vector2(236, 48)
	cta.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GtUI.style_pill_button(cta, false, 16)
	cta.pressed.connect(func(): workouts_requested.emit())
	hb.add_child(cta)

	# Dual Venue Cards: 250m Indoor Lee Valley VeloPark + 500m Outdoor Concrete Track
	var venue_row := HBoxContainer.new()
	venue_row.add_theme_constant_override("separation", 16)
	add_child(venue_row)

	var venues := [
		{
			"slug": "velodrome-lee-valley",
			"badge": "INDOOR OLYMPIC ARENA  ·  250M  ·  42° BANKING",
			"title": "LEE VALLEY VELOPARK, LONDON",
			"desc": "Siberian pine timber boards, London 2012 'Pringle' roof, packed stands & live overhead jumbotron. 4 laps = 1 km.",
			"free_lbl": "FREE RIDE 250M INDOOR",
		},
		{
			"slug": "velodrome-outdoor-500m",
			"badge": "OPEN-AIR PARK TRACK  ·  500M  ·  30° BANKING",
			"title": "500M OUTDOOR VELODROME",
			"desc": "Wide weathered concrete surface, mowed grass infield, heritage pavilion grandstand, floodlight towers & open sky. 2 laps = 1 km.",
			"free_lbl": "FREE RIDE 500M OUTDOOR",
		},
	]
	for v in venues:
		var slug: String = str(v["slug"])
		var active := slug == selected_velodrome
		var vc := PanelContainer.new()
		vc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vc.add_theme_stylebox_override("panel", GtUI.panel_style(
			Color(0.11, 0.18, 0.27, 0.96) if active else Color(0.08, 0.13, 0.20, 0.88),
			10, GtUI.GOLD if active else GtUI.STEEL_BORDER))
		venue_row.add_child(vc)
		var vv := VBoxContainer.new()
		vv.add_theme_constant_override("separation", 6)
		vc.add_child(vv)
		var vb := Label.new()
		vb.text = str(v["badge"])
		vb.add_theme_font_override("font", HudKit.lbl())
		vb.add_theme_font_size_override("font_size", 12)
		vb.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if active else Color("8ab4d8"))
		vv.add_child(vb)
		var vt := Label.new()
		vt.text = str(v["title"])
		vt.add_theme_font_override("font", HudKit.num())
		vt.add_theme_font_size_override("font_size", 26)
		vt.add_theme_color_override("font_color", Color.WHITE)
		vv.add_child(vt)
		var vd := Label.new()
		vd.text = str(v["desc"])
		vd.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vd.add_theme_font_size_override("font_size", 14)
		vd.add_theme_color_override("font_color", GtUI.MUTED)
		vv.add_child(vd)
		var vbtns := HBoxContainer.new()
		vbtns.add_theme_constant_override("separation", 10)
		vv.add_child(vbtns)
		var sel_b := Button.new()
		sel_b.text = "ACTIVE FOR WORKOUTS" if active else "USE FOR WORKOUTS"
		sel_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sel_b.custom_minimum_size = Vector2(0, 38)
		GtUI.style_pill_button(sel_b, active, 14)
		sel_b.pressed.connect(func():
			selected_velodrome = slug
			velodrome_venue_changed.emit(slug)
			refresh("velodrome", [], _last_workouts))
		vbtns.add_child(sel_b)
		var fr_b := Button.new()
		fr_b.text = str(v["free_lbl"])
		fr_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fr_b.custom_minimum_size = Vector2(0, 38)
		GtUI.style_pill_button(fr_b, false, 14)
		fr_b.pressed.connect(func(): velodrome_free_ride_requested.emit(slug))
		vbtns.add_child(fr_b)

	# Workout preview cards grid
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	add_child(grid)

	var shown := mini(workouts_list.size(), 6)
	for i in shown:
		var wk: Dictionary = workouts_list[i]
		var total := 0.0
		for st in wk.get("steps", []):
			total += float(st[0])
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", GtUI.panel_style(Color(0.09, 0.15, 0.23, 0.92), 8, GtUI.STEEL_BORDER))
		grid.add_child(card)
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 6)
		card.add_child(cv)
		var wn := Label.new()
		wn.text = str(wk.get("name", "Workout")).to_upper()
		wn.add_theme_font_override("font", HudKit.num())
		wn.add_theme_font_size_override("font_size", 24)
		wn.add_theme_color_override("font_color", Color.WHITE)
		cv.add_child(wn)
		var wm := Label.new()
		wm.text = "%d MIN  ·  ERG  ·  %s" % [int(round(total / 60.0)), venue_tag]
		wm.add_theme_font_override("font", HudKit.lbl())
		wm.add_theme_font_size_override("font_size", 12)
		wm.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
		cv.add_child(wm)
		var wd := Label.new()
		wd.text = str(wk.get("desc", "Structured interval session based on your FTP."))
		wd.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		wd.add_theme_font_size_override("font_size", 14)
		wd.add_theme_color_override("font_color", GtUI.MUTED)
		cv.add_child(wd)
		var go := Button.new()
		go.text = "START ON %s" % venue_tag
		go.custom_minimum_size = Vector2(0, 38)
		GtUI.style_pill_button(go, true, 15)
		var w_idx: int = i
		var tgt_slug: String = selected_velodrome
		go.pressed.connect(func(): velodrome_workout_requested.emit(w_idx, tgt_slug))
		cv.add_child(go)


func _coffee(worlds: Array) -> void:
	var profile := Profile.load_profile()
	var rides: Array = profile.get("rides", [])
	var distance := 0.0
	var ascent := 0.0
	var duration := 0.0
	var longest := 0.0
	var daily := {}
	for ride in rides:
		distance += float(ride.get("distance", 0.0))
		ascent += float(ride.get("ascent", 0.0))
		duration += float(ride.get("time", 0.0))
		longest = maxf(longest, float(ride.get("distance", 0.0)))
		var day: String = str(ride.get("date", "")).left(10)
		daily[day] = float(daily.get(day, 0.0)) + float(ride.get("ascent", 0.0))
	var biggest := 0.0
	for value in daily.values():
		biggest = maxf(biggest, float(value))

	# Top Career KPI strip
	var kpis := HBoxContainer.new()
	kpis.add_theme_constant_override("separation", 14)
	add_child(kpis)
	kpis.add_child(_stat_tile("Career Distance", "%.1f km" % (distance / 1000.0), "Longest ride: %.1f km" % (longest / 1000.0)))
	kpis.add_child(_stat_tile("Total Climbing", "+%d m" % int(ascent), "Biggest day: +%d m" % int(biggest)))
	kpis.add_child(_stat_tile("Rides & Time", "%d Ride%s" % [rides.size(), "" if rides.size() == 1 else "s"], "Total time: %s" % Segments.fmt_time(duration)))
	kpis.add_child(_stat_tile("Credits Earned", "%s CR" % GtUI.format_commas(int(round(float(profile.get("lifetime_coins", 0.0))))),
		"Wallet: %s CR" % GtUI.format_commas(int(round(float(profile.get("balance", 0.0)))))))

	# Action strip for Challenges / Quests
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 12)
	add_child(act_row)
	var ch_btn := Button.new()
	ch_btn.text = "VIEW CHALLENGES & REWARDS"
	ch_btn.custom_minimum_size = Vector2(260, 42)
	GtUI.style_pill_button(ch_btn, true, 18)
	ch_btn.pressed.connect(func(): challenges_requested.emit())
	act_row.add_child(ch_btn)

	# Two-column logbook: Recent Rides + Segment/Climb PRs
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 16)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(cols)

	var left_v := _section_panel("Recent Rides Logbook")
	cols.add_child(left_v.get_parent())
	if rides.is_empty():
		var empty := Label.new()
		empty.text = "Finish a ride to start your Coffee Shop logbook."
		empty.add_theme_color_override("font_color", GtUI.MUTED)
		left_v.add_child(empty)
	else:
		for index in range(rides.size() - 1, maxi(-1, rides.size() - 11), -1):
			var ride: Dictionary = rides[index]
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 12)
			left_v.add_child(row)
			var dt := Label.new()
			dt.text = str(ride.get("date", "")).left(10)
			dt.custom_minimum_size = Vector2(106, 0)
			dt.add_theme_color_override("font_color", GtUI.MUTED)
			row.add_child(dt)
			var nm := Label.new()
			nm.text = str(ride.get("name", "Ride"))
			nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			nm.clip_text = true
			nm.add_theme_font_override("font", HudKit.bold())
			row.add_child(nm)
			var st := Label.new()
			st.text = "%.1f km  ·  +%d m  ·  %s" % [
				float(ride.get("distance", 0.0)) / 1000.0,
				int(ride.get("ascent", 0.0)),
				Segments.fmt_time(float(ride.get("time", 0.0)))]
			st.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
			row.add_child(st)

	var right_v := _section_panel("Segment & Climb Personal Records")
	cols.add_child(right_v.get_parent())
	var pr_count := 0
	var fastest_climb := INF
	var fastest_name := ""
	for world in worlds:
		for file in [Segments.FILE, Segments.CLIMB_FILE]:
			for segment in Segments.load_for(world.dir, file):
				var pr = segment.get("pr")
				if not pr is Dictionary:
					continue
				pr_count += 1
				var seg_name := "%s / %s" % [world.name, segment.name]
				if (file == Segments.CLIMB_FILE or (world.get("climb") is Dictionary and not world.climb.is_empty())) and float(pr.time) < fastest_climb:
					fastest_climb = float(pr.time)
					fastest_name = seg_name
				var row := HBoxContainer.new()
				row.add_theme_constant_override("separation", 10)
				right_v.add_child(row)
				var nl := Label.new()
				nl.text = seg_name
				nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				nl.clip_text = true
				row.add_child(nl)
				var tl := Label.new()
				tl.text = "%s  ·  %s" % [Segments.fmt_time(float(pr.time)), str(pr.get("date", "")).left(10)]
				tl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
				row.add_child(tl)
	if pr_count == 0:
		var empty_pr := Label.new()
		empty_pr.text = "Ride timed segments or climbs to record your Personal Records here."
		empty_pr.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_pr.add_theme_color_override("font_color", GtUI.MUTED)
		right_v.add_child(empty_pr)
	elif is_finite(fastest_climb):
		var fast := Label.new()
		fast.text = "★ FASTEST CLIMB: %s  (%s)" % [fastest_name, Segments.fmt_time(fastest_climb)]
		fast.add_theme_font_override("font", HudKit.bold())
		fast.add_theme_color_override("font_color", GtUI.GOOD)
		right_v.add_child(fast)
