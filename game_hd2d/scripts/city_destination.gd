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
signal segment_edit_requested(world_dir: String)   # (V-023) the Coffee Shop's EDIT ON MAP

var selected_velodrome := "velodrome-lee-valley"
var _last_workouts: Array = []
var _last_worlds: Array = []
var _all_rides := false        # (V-023) the logbook shows every ride, not just the latest RIDES_SHOWN
const RIDES_SHOWN := 15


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
	_last_worlds = worlds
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

	# Action strip for Challenges / Quests, and the folder the ride files are saved in
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 12)
	add_child(act_row)
	var ch_btn := Button.new()
	ch_btn.text = "VIEW CHALLENGES & REWARDS"
	ch_btn.custom_minimum_size = Vector2(260, 42)
	GtUI.style_pill_button(ch_btn, true, 18)
	ch_btn.pressed.connect(func(): challenges_requested.emit())
	act_row.add_child(ch_btn)
	var folder_btn := Button.new()
	folder_btn.text = "OPEN RIDES FOLDER"
	folder_btn.custom_minimum_size = Vector2(220, 42)
	folder_btn.tooltip_text = "The saved ride files (TCX), for Strava, Intervals.icu or Garmin Connect:\n" + ProjectSettings.globalize_path(Settings.rides_dir())
	GtUI.style_pill_button(folder_btn, false, 18)
	folder_btn.pressed.connect(func(): OS.shell_open(ProjectSettings.globalize_path(Settings.rides_dir())))
	act_row.add_child(folder_btn)

	# Two-column logbook: Recent Rides + Segments and Climb PRs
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
		var files := ride_files(rides, worlds, Settings.rides_dir())
		var last := 0 if _all_rides else maxi(0, rides.size() - RIDES_SHOWN)
		for index in range(rides.size() - 1, last - 1, -1):
			left_v.add_child(_ride_row(rides[index], files[index]))
		if rides.size() > RIDES_SHOWN:
			var more := Button.new()
			more.text = "SHOW LATEST %d ONLY" % RIDES_SHOWN if _all_rides else "SHOW ALL %d RIDES" % rides.size()
			GtUI.style_pill_button(more, false, 14)
			more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			more.pressed.connect(func():
				_all_rides = not _all_rides
				refresh("coffee", _last_worlds))
			left_v.add_child(more)

	var right_v := _section_panel("Segments")
	cols.add_child(right_v.get_parent())
	_segment_list(worlds, right_v)
	_climb_bests(worlds, right_v)


## (V-023) One logbook line: date, route, distance / climbing / time, and a button that shows the ride's file in
## Explorer (Finder) so it can be uploaded by hand.
func _ride_row(ride: Dictionary, file: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var dt := Label.new()
	dt.text = str(ride.get("date", "")).left(16).replace("T", "  ")
	dt.custom_minimum_size = Vector2(150, 0)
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
	var fb := Button.new()
	fb.custom_minimum_size = Vector2(96, 32)
	GtUI.style_pill_button(fb, false, 13)
	if file != "":
		fb.text = "FILE"
		fb.tooltip_text = "Show this ride's file in its folder:\n" + ProjectSettings.globalize_path(file)
		fb.pressed.connect(func(): OS.shell_show_in_file_manager(ProjectSettings.globalize_path(file), true))
	else:
		fb.text = "NO FILE"
		fb.disabled = true
		fb.tooltip_text = "No file was saved for this ride (Save ride on the ride summary writes one)."
	row.add_child(fb)
	return row


## (V-023) The file saved for each logbook ride ("" when there is none). New rides keep the path ("file", main.gd
## _save_ride). Older ones are matched to the files in the rides folder (<yyyy-mm-dd_hh-mm-ss>_<route slug>.tcx) by
## the file's own start (<Id>, UTC) and length (<TotalTimeSeconds>, pauses included): it must be the same route, end
## within MATCH_S of the ride's logbook time (written at the finish, local time) and be about as long as the ride's
## moving time or longer. A file goes to one ride only. Short test
## rides saved without a logbook entry, and rides never saved, match nothing.
const MATCH_S := 180.0

static func ride_files(rides: Array, worlds: Array, rides_dir: String) -> Array:
	var slug_of := {}
	for w in worlds:
		slug_of[str(w.get("name", ""))] = str(w.get("slug", str(w.get("dir", "")).get_file()))
	var found: Array = []   # [end (unix, UTC), length s, slug, path]
	var d := DirAccess.open(rides_dir)
	if d != null:
		var id_re := RegEx.create_from_string("<Id>(\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d)Z?</Id>")
		var tt_re := RegEx.create_from_string("<TotalTimeSeconds>([0-9.]+)</TotalTimeSeconds>")
		for f in d.get_files():
			if not f.ends_with(".tcx") or f.length() < 25 or f[19] != "_":
				continue
			var fa := FileAccess.open(rides_dir.path_join(f), FileAccess.READ)
			if fa == null:
				continue
			var head := fa.get_buffer(mini(1024, fa.get_length())).get_string_from_utf8()
			fa.close()
			var id_m := id_re.search(head)
			var tt_m := tt_re.search(head)
			if id_m == null or tt_m == null:
				continue
			var tt := float(tt_m.get_string(1))
			found.append([Time.get_unix_time_from_datetime_string(id_m.get_string(1)) + tt, tt,
				f.substr(20).get_basename().trim_suffix("_recovered"), rides_dir.path_join(f)])
	var bias := float(Time.get_time_zone_from_system().get("bias", 0)) * 60.0   # local = UTC + bias
	var out: Array = []
	var used := {}
	for ride in rides:
		var p := str(ride.get("file", "")) if ride is Dictionary else ""
		if p != "" and FileAccess.file_exists(p):
			used[p] = true
		else:
			p = ""
		out.append(p)
	for i in range(rides.size() - 1, -1, -1):
		if out[i] != "" or not rides[i] is Dictionary:
			continue
		var ride: Dictionary = rides[i]
		var slug := str(ride.get("slug", slug_of.get(str(ride.get("name", "")), "")))
		var t0 := float(Time.get_unix_time_from_datetime_string(str(ride.get("date", "")))) - bias
		if slug == "" or t0 <= 0.0:
			continue
		var best := ""
		var best_dt := MATCH_S
		var moving := float(ride.get("time", 0.0))
		for f in found:
			if str(f[2]) != slug or used.has(f[3]) or float(f[1]) < 0.8 * moving - 30.0:
				continue
			var dt := absf(float(f[0]) - t0)
			if dt <= best_dt:
				best_dt = dt
				best = str(f[3])
		if best != "":
			out[i] = best
			used[best] = true
	return out


## (V-023) Every route's own segments (segments.json), by route: the record and rides of each, with rename, reset and
## delete here and EDIT ON MAP for the route's segment page (start and end, new segments). Owner, 21 Dec 2026: "be
## able to view, delete/edit segments".
func _segment_list(worlds: Array, box: VBoxContainer) -> void:
	var any := false
	for world in worlds:
		var wdir := str(world.get("dir", ""))
		var segs := Segments.load_for(wdir)
		if segs.is_empty():
			continue
		any = true
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 10)
		box.add_child(head)
		var wl := Label.new()
		wl.text = str(world.get("name", wdir.get_file()))
		wl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		wl.clip_text = true
		wl.add_theme_font_override("font", HudKit.bold())
		wl.add_theme_font_size_override("font_size", 19)
		wl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
		head.add_child(wl)
		var ed := Button.new()
		ed.text = "EDIT ON MAP"
		ed.tooltip_text = "Open this route's segment page: move a segment's start and end, or mark new ones."
		GtUI.style_pill_button(ed, false, 13)
		ed.pressed.connect(func(): segment_edit_requested.emit(wdir))
		head.add_child(ed)
		for k in segs.size():
			box.add_child(_segment_row(wdir, segs[k], k))
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0, 6)
		box.add_child(gap)
	if not any:
		var empty := Label.new()
		empty.text = "No segments yet. Mark them on a route: Go Ride > choose a route > Segments and PRs."
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.add_theme_color_override("font_color", GtUI.MUTED)
		box.add_child(empty)


func _segment_row(wdir: String, sg: Dictionary, k: int) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	v.add_child(row)
	var sid := str(sg.get("id", ""))
	var name_l := Label.new()
	name_l.text = str(sg.get("name", "Segment"))
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.clip_text = true
	row.add_child(name_l)
	var name_e := LineEdit.new()
	name_e.text = name_l.text
	name_e.visible = false
	name_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_e.max_length = 60
	name_e.text_submitted.connect(func(t: String): _seg_change(wdir, sid, k, "rename", t))
	row.add_child(name_e)
	var rides := Segments.best_rides(sg)
	var best := Label.new()
	best.text = ("%s  ·  %s" % [Segments.fmt_time(float(rides[0]["time"])), Segments.ride_label(rides[0])]) if not rides.is_empty() else "not ridden yet"
	best.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT if not rides.is_empty() else GtUI.MUTED)
	row.add_child(best)
	var rn := Button.new()
	rn.text = "RENAME"
	GtUI.style_pill_button(rn, false, 13)
	rn.pressed.connect(func():
		if name_e.visible:
			_seg_change(wdir, sid, k, "rename", name_e.text)
			return
		name_l.visible = false
		name_e.visible = true
		rn.text = "SAVE"
		name_e.grab_focus()
		name_e.select_all())
	row.add_child(rn)
	if not rides.is_empty():
		row.add_child(_confirm_button("RESET", "SURE?", "Forget this segment's record and past rides (and their race ghosts).",
			func(): _seg_change(wdir, sid, k, "reset")))
	var del := _confirm_button("DELETE", "SURE?", "Delete this segment and its record.", func(): _seg_change(wdir, sid, k, "delete"))
	if sid.begins_with("climb_"):
		del.disabled = true
		del.tooltip_text = "The climb's own segment comes back the next time you ride it; RESET clears its record."
	row.add_child(del)
	var sub := Label.new()
	sub.text = "%.2f km from km %.2f to %.2f  ·  %d ride%s" % [Segments.length_of(sg) / 1000.0,
		float(sg.get("start", 0.0)) / 1000.0, float(sg.get("end", 0.0)) / 1000.0, rides.size(), "" if rides.size() == 1 else "s"]
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", GtUI.MUTED)
	v.add_child(sub)
	return v


## A button that acts on its second press, within 3 s of the first (which shows `sure`): deletes and resets.
func _confirm_button(text: String, sure: String, tip: String, act: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	GtUI.style_pill_button(b, false, 13)
	b.pressed.connect(func():
		if b.has_meta("armed"):
			act.call()
			return
		b.set_meta("armed", true)
		b.text = sure
		get_tree().create_timer(3.0).timeout.connect(func():
			if is_instance_valid(b):
				b.remove_meta("armed")
				b.text = text))
	return b


## Rename, reset or delete one segment of a route and save its segments.json; the segment is found by its id (or,
## without one, by its place in the list as loaded).
func _seg_change(wdir: String, sid: String, k: int, what: String, value := "") -> void:
	var segs := Segments.load_for(wdir)
	var at := -1
	for j in segs.size():
		if (sid != "" and str(segs[j].get("id", "")) == sid) or (sid == "" and j == k):
			at = j
			break
	if at >= 0:
		match what:
			"rename":
				var nm := value.strip_edges()
				if nm != "":
					segs[at]["name"] = nm
			"reset":
				segs[at]["pr"] = null
				segs[at]["attempts"] = 0
				(segs[at] as Dictionary).erase("history")   # the past rides that the race ghosts replay
			"delete":
				segs.remove_at(at)
		Segments.save_for(wdir, segs)
	refresh("coffee", _last_worlds)


## The climbs the game times by itself (climb_bests.json): records only, nothing to edit.
func _climb_bests(worlds: Array, box: VBoxContainer) -> void:
	var rows: Array = []
	for world in worlds:
		for segment in Segments.load_for(str(world.get("dir", "")), Segments.CLIMB_FILE):
			var pr = segment.get("pr")
			if pr is Dictionary:
				rows.append(["%s / %s" % [world.name, segment.name], float(pr.time), str(pr.get("date", "")).left(10)])
	if rows.is_empty():
		return
	var h := Label.new()
	h.text = "CLIMB BESTS"
	h.add_theme_font_override("font", HudKit.num())
	h.add_theme_font_size_override("font_size", 20)
	h.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
	box.add_child(h)
	var fastest := 0
	for i in rows.size():
		if float(rows[i][1]) < float(rows[fastest][1]):
			fastest = i
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		box.add_child(row)
		var nl := Label.new()
		nl.text = str(rows[i][0])
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nl.clip_text = true
		row.add_child(nl)
		var tl := Label.new()
		tl.text = "%s  ·  %s" % [Segments.fmt_time(float(rows[i][1])), str(rows[i][2])]
		tl.add_theme_color_override("font_color", GtUI.GOLD_BRIGHT)
		row.add_child(tl)
	var fast := Label.new()
	fast.text = "★ FASTEST CLIMB: %s  (%s)" % [str(rows[fastest][0]), Segments.fmt_time(float(rows[fastest][1]))]
	fast.add_theme_font_override("font", HudKit.bold())
	fast.add_theme_color_override("font_color", GtUI.GOOD)
	box.add_child(fast)
