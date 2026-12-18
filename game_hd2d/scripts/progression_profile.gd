extends RefCounted

const PERFORMANCE_STATS_ENABLED := false
const STARTER_OWNED := ["basic", "starter_blue_jersey"]
const STARTER_SETTINGS := {
	"bike_model": "rb_road",
	"frame_color": "auto",
	"jersey_color": "blue",
	"jersey_pattern": "plain",
	"jersey_color2": "auto",
	"shorts_color": "black",
	"wheel_depth": "25",
	"tyre_wall": "black",
	"helmet_color": "auto",
	"shoe_color": "white",
	"glasses": "standard",
}

static func profile_path() -> String:
	return "user://progression-test.json" if OS.get_cmdline_user_args().has("--progression-test") else "user://progression.json"

static func load_profile() -> Dictionary:
	var current := {"version": 1, "balance": 0.0, "owned": STARTER_OWNED.duplicate(), "loadout": {"bike": "basic", "jersey": "starter_blue_jersey"}, "claims": {}}
	for suffix in ["", ".backup"]:
		var path: String = profile_path() + suffix
		if not FileAccess.file_exists(path):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and int(data.get("revision", 0)) >= int(current.get("revision", 0)):
			current = data
	var owned: Array = current.get("owned", [])
	for sid in STARTER_OWNED:
		if sid not in owned:
			owned.append(sid)
	current["owned"] = owned
	var loadout: Dictionary = current.get("loadout", {})
	if not loadout.has("bike") or str(loadout["bike"]) not in owned:
		loadout["bike"] = "basic"
	if not loadout.has("jersey") or str(loadout["jersey"]) not in owned:
		loadout["jersey"] = "starter_blue_jersey"
	current["loadout"] = loadout
	return current

static func save_profile(data: Dictionary) -> bool:
	# Write the older slot so an interrupted write leaves the last completed save intact.
	var revision := int(load_profile().get("revision", 0)) + 1
	var path := profile_path() + (".backup" if revision % 2 == 1 else "")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var saved := data.duplicate()
	saved["revision"] = revision
	file.store_string(JSON.stringify(saved))
	file.flush()
	var error := file.get_error()
	file.close()
	return error == OK

static func catalog() -> Array:
	var entries: Array = []
	for path in ["res://progression/bikes.json", "res://progression/items.json"]:
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Array:
			entries.append_array(data)
	return entries

static func select_item(id: String) -> bool:
	var profile := load_profile()
	for item in catalog():
		if item.id != id:
			continue
		if id not in profile.owned:
			if not item.unlock_condition.is_empty() or profile.balance < item.price:
				return false
			profile.balance -= item.price
			profile.owned.append(id)
		profile.loadout[item.slot] = id
		if not save_profile(profile):
			return false
		apply_loadout()
		return true
	return false

static func unlocked_values(setting_key: String) -> Array:
	var out: Array = []
	if STARTER_SETTINGS.has(setting_key):
		out.append(str(STARTER_SETTINGS[setting_key]))
	var profile := load_profile()
	var owned: Array = profile.get("owned", [])
	for item in catalog():
		if str(item.get("id", "")) not in owned:
			continue
		if str(item.get("setting", "")) == setting_key:
			var av := str(item.get("appearance_id", ""))
			if av != "" and av not in out:
				out.append(av)
		var extras = item.get("extra_settings", null)
		if extras is Dictionary and extras.has(setting_key):
			var ev := str(extras[setting_key])
			if ev != "" and ev not in out:
				out.append(ev)
	return out

static func enforce_owned_settings() -> void:
	var changed := false
	for k in STARTER_SETTINGS.keys():
		var allowed := unlocked_values(str(k))
		var cur := str(Settings.get(str(k)))
		if cur not in allowed:
			Settings.set(str(k), str(STARTER_SETTINGS[k]))
			changed = true
	if changed:
		Settings.save_settings()

static func apply_loadout() -> void:
	var profile := load_profile()
	var owned: Array = profile.get("owned", [])
	var loadout: Dictionary = profile.get("loadout", {})
	var items := catalog()
	# Reset every shop-gated setting to starter defaults first (Basic Steel Bike + Plain Blue Jersey).
	for k in STARTER_SETTINGS.keys():
		Settings.set(str(k), str(STARTER_SETTINGS[k]))
	# Apply bikes first so any equipped custom frame_paint slot overrides the bike's default paint cleanly.
	for pass_i in 2:
		for item in items:
			var iid := str(item.get("id", ""))
			if iid not in owned:
				continue
			var slot := str(item.get("slot", ""))
			if (pass_i == 0 and slot == "frame_paint") or (pass_i == 1 and slot != "frame_paint"):
				continue
			if loadout.get(slot) == iid:
				Settings.set(str(item.setting), item.appearance_id)
				var extras = item.get("extra_settings", null)
				if extras is Dictionary:
					for k in extras.keys():
						Settings.set(str(k), extras[k])
	Settings.save_settings()

static func get_loadout_modifiers() -> Dictionary:
	return {"mass_delta_kg": 0.0, "aero_factor": 1.0, "handling_factor": 1.0}

static func challenges() -> Array:
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://progression/challenges.json"))
	return data if data is Array else []

static func award_challenges(profile: Dictionary, metrics: Dictionary) -> int:
	var date := Time.get_date_dict_from_system()
	var day := int(Time.get_unix_time_from_datetime_dict(date)) / 86400
	var monday := day - posmod(int(date.weekday) + 6, 7)
	var progress: Dictionary = profile.get("challenge_progress", {})
	var earned := 0
	for challenge in challenges():
		var period: Variant = {"once":"all", "daily":day, "weekly":monday}[challenge.period]
		var key := "%s:%s" % [challenge.id, period]
		if profile.claims.has(key):
			continue
		var value := float(metrics.get(challenge.metric, 0))
		if challenge.period != "once":
			value += float(progress.get(key, 0))
			progress[key] = minf(value, challenge.target)
		if value < float(challenge.target):
			continue
		profile.claims[key] = true
		earned += int(challenge.coins)
		var item: String = challenge.get("item", "")
		if not item.is_empty() and item not in profile.owned:
			profile.owned.append(item)
	profile["challenge_progress"] = progress
	return earned
