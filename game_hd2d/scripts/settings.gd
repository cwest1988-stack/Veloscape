extends Node
## Persistent user settings (user://settings.cfg) and shared paths.

const PATH := "user://settings.cfg"

var rider_mass := 75.0
var rider_height := 178.0          # cm: rider proportions and bike fit in the animation
var jersey_color := "blue"         # red / blue / yellow / green / black / white / orange / purple, or "auto" (a model rider's own jersey)
var skin_tone := "auto"            # "auto" (a model rider's own; medium on the classic rider) / pale / light / medium / olive / tan / brown / dark
var hair_color := "brown"          # Garage pixel cyclist hair: brown / black / blonde / auburn / grey / white
var helmet_color := "auto"         # "auto" (each rider's own) or a jersey colour name
var shorts_color := "black"        # bib shorts: "black" (the rider's own) or a Rider.KIT_COLOURS name
var shoe_color := "white"          # shoes: "white" (the rider's own) or a Rider.KIT_COLOURS name
var sock_color := "white"          # socks: "white" (the rider's own) or a Rider.KIT_COLOURS name
var glasses := "standard"          # cycling glasses lens: "standard" (blue mirror, as modelled), a Rider.LENSES name, or "none"
var glasses_frame := "black"       # their frame: "black" (as modelled) or a Rider.KIT_COLOURS name
var frame_color := "auto"          # bike frame paint: "auto" (the bike's own) or a Rider.KIT_COLOURS name
const JERSEY_PATTERNS := ["plain", "hoops", "chest", "sash", "team"]
var jersey_pattern := "plain"      # HD-2D (2 Dec 2026): plain / hoops (horizontal bands) / chest (a chest band) / sash (rider.gd _add_jersey_pattern)
var jersey_color2 := "auto"        # the pattern's second colour: "auto" (white on a dark jersey, navy on a light one) or a Rider.KIT_COLOURS name
# Riders and bikes (owner, 20 Nov 2026: "remove all bike models except most recent super six and bike model
# created using blender. remove every rider except animated"): the only choices offered. A saved choice
# that is no longer one of them (an older settings.cfg) is put back to the first of each list.
# HD-2D, 30 Nov 2026 (owner: "revert back to animated cyclist model over new gemini model"): the animated cyclist
# ("anim", assets/models/rider/anim_cyclist) is the rider again and the default; the three builds made with Gemini
# that day (hd_cyclist) stay on offer after it.
# 3 Dec 2026 (owner, after the PixelLab sprite sheets: "go all the way back to animated cyclist model, lets call him
# clive"): "anim" is first and the default again; the Garage calls him Clive.
# 4 Dec 2026 (owner: "push all this to cloudflare"): Clive is in the web data pack too (tools/make_web_data.py
# --riders) and his pixel-art pass runs in a browser (sprite_rider.gd, the Compatibility renderer), so the web
# build offers all four; a browser's saved choice goes to Clive once (rider_clive_web_v1).
# 5 Dec 2026 (owner: "start the whole model from scratch ... a road cyclist with pixel texture finish ... rig it and make it
# fit the animated pedal animation we have"): "pixel_m" = assets/models/rider/pixel_cyclist_m, the owner's Meshy man fitted
# to Clive's skeleton (same clips and bike fit), drawn like Clive (plain_rider()) but with his own pixel texture.
# "pixel_f" = assets/models/rider/pixel_cyclist_f, the owner's Meshy woman, made the same way (5 Dec 2026).
# (owner, 6 Dec 2026: "Remove all cyclist models except pixel man and women": Clive and the hd_cyclist builds are in
# archive/assets/models/rider; a saved choice of one of them falls back to the pixel man)
const RIDER_MODELS := ["pixel_m", "pixel_f"]
const BIKE_MODELS := ["supersix_54", "rb_road", "canyon_endurace", "canyon_ultimate", "canyon_aeroad", "ribble_ultra_slr", "ribble_ultra_road", "specialized_tarmac_sl9", "specialized_aethos_2", "specialized_roubaix", "kinesis_aithein", "wilier", "gif_road"]   # (gif_road: Rider.GIF_BIKE)      # (bike_54 removed 20 Nov 2026, owner)
var rider_model := "pixel_m"       # the pixel man (pixel_cyclist_m) or the pixel woman ("pixel_f", pixel_cyclist_f)
var rider_clive_v1 := false        # saved once the one-time switch back to Clive has been made (load_settings)
var rider_clive_web_v1 := false    # the same for a browser's saved settings (web build; Clive joined it 4 Dec 2026)
var bike_model := "rb_road"        # one of BIKE_MODELS (starts with Basic Steel Bike)
var wheel_set := "standard"        # wheels of the two size-54 scene bikes: "standard" (26 mm alloy) or "deep" (50 mm carbon)
## Rim depth in mm (Garage > Wheel depth, 3 Dec 2026): the pixel rider's drawn wheels take any of these; the 3D
## wheels (road shadow, non-pixel views) only come in two, so wheel_set follows: deep from 45 mm.
const WHEEL_DEPTHS := ["25", "35", "45", "50", "65", "80"]
var wheel_depth := "25":
	set(v):
		wheel_depth = str(v)
		wheel_set = "deep" if float(wheel_depth) >= 45.0 else "standard"
var tyre_wall := "black"          # Garage > Tyres: "black" or "tan" (tan sidewalls on the drawn wheels)
func wheel_depth_mm() -> float:
	return clampf(float(wheel_depth), 20.0, 90.0)
var bike_mass := 8.5
var ftp := 230
var max_hr := 185
var trainer_difficulty := 0.5      # fraction of the real gradient sent to the trainer
## Gentle hills on a trainer with a lot of drag of its own (owner, 9 Dec 2026, KICKR ROLLR: "Gradient below 5% still
## does nothing"): the bridge learns the drag and lifts every gradient onto it (bridge HillFill). Sent as "fill".
var trainer_fill := true
var stop_brake := true
var lead_in_km := 5.0              # warm-up lead-in before a climb (Ride page, climb routes), 0-15 km             # brake to a stop a few seconds after the rider stops pedalling (not downhill)
var cda := 0.32                    # drag area (m^2), hoods position
var crr := 0.0045                  # rolling resistance
var quality := "high"              # low / medium / high / ultra
var time_of_day := 15.0            # hours
var clouds := 0.45                 # 0..1 sky cover
var python_path := ""              # blank = auto (py / python)
var bridge_port := 47800
var game_port := 47801
var start_bridge := true
var show_fps := false
var texture_resolution := 2048
# World style (owner, 20 Nov 2026: "remove option for VR or not, VR should be the only mode"): always
# "holo", the VR corridor reveal. It is no longer saved or offered; "realistic" (the full landscape) is
# only reachable for tests with --style=realistic.
var world_style := "realistic"    # HD-2D: the whole landscape is drawn (no VR void)
var reveal_side := 9.0            # metres of scenery beyond each road edge (holo style)
var reveal_ahead := 64.0           # metres revealed ahead of the rider (3/4 of the zone)
var reveal_behind := 21.0          # metres kept behind the rider (1/4 of the zone)
var retro_filter := true           # screen filter: a slight film grain over the 3D picture (the PS2 scanlines are gone)
var retro_strength := 1.0          # 0..1
## AMD FSR 2.2 upscaling (owner, 19 Nov 2026): the 3D picture is drawn at a lower resolution and
## upscaled with FSR 2 (its own temporal anti-aliasing; MSAA off while it is on). "off" = full
## resolution, else "quality" 67% / "balanced" 59% / "performance" 50% (main._apply_upscale).
var upscale := "off"
## Real-time global illumination (SDFGI, sky_env.set_gi): "off" | "on".
var gi := "off"
var weather := "auto"            # weather.gd: auto (picked each ride), clear, cloudy, drizzle, mist
var season_mode := "auto"        # seasonal trees / hedges: auto (today's date), spring, summer, autumn, winter
var scanned_walls := false         # true: scanned wall models (assets/models/wall) instead of textured walls
var last_world := ""               # folder name of the route last chosen in the menu
# In-ride HUD (hud.gd). Also editable from the cog on the HUD's trainer panel.
var units := "metric"              # "metric" (km, m, km/h) or "imperial" (mi, ft, mph): HUD only
var hud_minimap := true            # show the minimap panel
var hud_map_zoom := 0.0            # minimap: metres across (follows the rider); 0 = the whole route
var hud_climb_card := true         # show the climb / segment card when on one
var hud_charts := false            # the four rolling 3-minute charts
var hud_opacity := 0.82            # panel background opacity, 0.6-1.0
var hud_accent := "#FF8A1F"        # accent colour (power number, ridden route, pause button)
const UI_FONTS := ["oxanium", "clean", "jersey15", "classic"]
const UI_FONT_NAMES := ["Oxanium Tech", "Clean Sans", "Jersey 15", "Classic LCD"]
var ui_font := "oxanium"           # active UI & computer typeface (one of UI_FONTS)
# Intervals.icu (intervals.gd): upload each finished ride.
var intervals_auto := false        # upload automatically when a ride ends
var intervals_athlete_id := ""     # blank = the athlete the API key belongs to
var intervals_api_key := ""        # personal API key (intervals.icu > Settings > Developer Settings)

## Lite build (owner, 22 Nov 2026: a version for a Fire TV Stick 4K Max): on Android, or --lite on the PC
## for testing. Routes come ready built from the PC (no Python), one rider and bike, short draw distances,
## no grass carpet, the far version of hedges only, no shadows, 3D drawn at ~720 lines, small textures.
var lite := false

## LOW POWER MODE (owner, 4 Dec 2026: "summer only, no night mode, just 1 time of day, trim distance. (low power mode)"):
## for a small PC with built-in graphics, a weak machine's browser, the Fire TV. It is the lite build's look made
## cheaper still: always one clear summer afternoon (no seasons, weather, night, time-of-day changes), a shorter view,
## cheaper screen effects and lighter surface shaders (the shaders' #ifdef LOW_POWER parts). The pixel-art textures
## are not touched. `low_power` is the saved choice (menu > Settings > LOW POWER MODE); it takes effect at the NEXT START,
## because the models, textures and shaders are prepared for it at start-up. --low-power / --no-low-power: one run.
## Tests: --lp-skip=<letters> leaves parts out, to measure each: g glow off, a flat fill light,
## t the cheap tilt-shift, r the shorter view, s the lighter surface shaders, f the cheaper texture filter.
## The depth blur STAYS (owner: "the blur is part of the charm"), at medium quality: camera_rig.gd LOW_DOF_QUALITY.
var low_power := false
var _low := false                  # what THIS run uses (fixed in _ready)
var _lp_skip := ""
const LOW_TIME := 15.0             # the one time of day (hours)
const LOW_VIEW := 450.0            # m (lite: 700)
const LOW_SCATTER := 180.0         # m (lite: 260)
const LOW_ANISO := 1               # texture filtering on slanted surfaces: 0 off, 1 = 2x .. 4 = 16x (the project's)
const LOW_SHADERS := ["retro_screen"]
const LOW_SURFACE_SHADERS: Array[String] = ["terrain", "road"]

func low() -> bool:
	return _low

## One part of low power mode (see --lp-skip above).
func lp(part: String) -> bool:
	return _low and not _lp_skip.contains(part)

## The time of day the sky uses: the saved one, or the fixed afternoon of low power mode.
func day_hours() -> float:
	return LOW_TIME if _low else time_of_day

## The shaders' low power versions: `#define LOW_POWER` is put in front of their code for this run (nothing is
## saved), so their `#ifdef LOW_POWER` parts are compiled in and the rest never reaches the graphics chip.
func _low_shaders() -> void:
	var names: Array = []
	if lp("t"):
		names.append_array(LOW_SHADERS)
	if lp("s"):
		names.append_array(LOW_SURFACE_SHADERS)
	for n in names:
		var sh := load("res://shaders/%s.gdshader" % n) as Shader
		if sh != null and not sh.code.begins_with("#define LOW_POWER"):
			sh.code = "#define LOW_POWER" + char(10) + sh.code

func _ready() -> void:
	lite = OS.has_feature("web") or OS.get_cmdline_user_args().has("--lite")
	load_settings()
	var ua := OS.get_cmdline_user_args()
	_low = (low_power or ua.has("--low-power")) and not ua.has("--no-low-power")
	if _low:
		lite = true
	for a in ua:
		if a.begins_with("--lp-skip="):
			_lp_skip = a.trim_prefix("--lp-skip=")
	_low_shaders()

## The browser version's higher quality (web builds; --web-hq tries it on the PC with --lite): see _quality_preset.
## --web-lq: the browser as before (tests).
func web_hq() -> bool:
	var a := OS.get_cmdline_user_args()
	return (OS.has_feature("web") and not a.has("--web-lq")) or a.has("--web-hq")

## Where models.gd / custom_rider.gd keep their cache: beside the data in the lite build, so a cache made
## on the PC (--lite) can be copied onto the device with the rest; user:// otherwise.
func cache_dir() -> String:
	return data_root().path_join("model_cache") if lite else "user://model_cache"

## What a cache key knows about a file. Normally its full path and date; in the lite build its path below
## the data folder and its size, so a cache made on the PC still matches after the files are copied onto
## the device (other folder, new dates).
func file_stamp(path: String) -> String:
	if not lite:
		return "%s|%d" % [path, FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0]
	var rel := path.trim_prefix(data_root()) if path.begins_with(data_root()) else path
	if OS.has_feature("web"):
		# web data pack: model files that only feed the cache are empty stand-ins (tools/make_web_data.py);
		# their real sizes are in sizes.json, so the cache keys still match
		if _web_sizes.is_empty():
			var sp := data_root().path_join("sizes.json")
			var d = JSON.parse_string(FileAccess.get_file_as_string(sp)) if FileAccess.file_exists(sp) else null
			_web_sizes = d if d is Dictionary else {"": 0}
		if _web_sizes.has(rel):
			return "%s|%d" % [rel, int(_web_sizes[rel])]
	var f := FileAccess.open(path, FileAccess.READ)
	return "%s|%d" % [rel, f.get_length() if f != null else 0]

var _web_sizes := {}

## Clive or the pixel man: drawn by the crisp pixel pass with flat kit colours (the pixel man's texture tinted by them).
func plain_rider() -> bool:
	return rider_model == "anim" or rider_model == "pixel_m" or rider_model == "pixel_f"

## The riders on offer in this build (all of them; until 4 Dec 2026 the web data pack had no animated cyclist).
func rider_models() -> Array:
	return RIDER_MODELS

func load_settings() -> void:
	var cf := ConfigFile.new()
	if not rider_models().has(rider_model):
		rider_model = rider_models()[0]
	if cf.load(PATH) != OK:
		rider_clive_v1 = true      # (a new settings file starts on Clive: nothing to switch later)
		rider_clive_web_v1 = true
		_kit_args()
		return
	for key in _keys():
		if cf.has_section_key("settings", key):
			set(key, cf.get_value("settings", key))
	if not rider_models().has(rider_model):
		rider_model = rider_models()[0]
	if not BIKE_MODELS.has(bike_model):
		bike_model = BIKE_MODELS[0]
	if not JERSEY_PATTERNS.has(jersey_pattern):
		jersey_pattern = JERSEY_PATTERNS[0]
	if not UI_FONTS.has(ui_font):
		ui_font = UI_FONTS[0]
	# (a file from before the rim-depth choice: the depth its wheel set had)
	if not cf.has_section_key("settings", "wheel_depth") or not WHEEL_DEPTHS.has(wheel_depth):
		wheel_depth = "50" if wheel_set == "deep" else "35"
	# One-time switch (owner, 3 Dec 2026: "go all the way back to animated cyclist model, lets call him clive"): a
	# settings file saved while an hd_cyclist build was the rider goes back to Clive once; after that the Garage's
	# choice stands. The bike is left as chosen.
	var switched := false
	if not rider_clive_v1:
		rider_clive_v1 = true
		switched = true
		if rider_models().has("anim"):
			rider_model = "anim"
	# The browser version's own one-time switch: its saved settings date from when it offered only the other three.
	if OS.has_feature("web") and not rider_clive_web_v1:
		rider_clive_web_v1 = true
		switched = true
		rider_model = rider_models()[0]
	_kit_args()
	if switched:
		save_settings()

## Tests: --kit=key:value,key:value (e.g. --kit=jersey_pattern:hoops,jersey_color:red,shorts_color:navy) sets kit
## settings for this run only; save_settings() keeps writing the saved values for them.
var _kit_saved := {}
func _kit_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--font="):
			var fk := a.trim_prefix("--font=").strip_edges().to_lower()
			if UI_FONTS.has(fk):
				if not _kit_saved.has("ui_font"):
					_kit_saved["ui_font"] = ui_font
				ui_font = fk
			continue
		if not a.begins_with("--kit="):
			continue
		for kv in a.trim_prefix("--kit=").split(","):
			var p := kv.split(":")
			if p.size() == 2 and p[0] in ["jersey_color", "jersey_pattern", "jersey_color2", "helmet_color", "shorts_color",
					"shoe_color", "sock_color", "skin_tone", "hair_color", "glasses", "glasses_frame", "frame_color", "wheel_set", "wheel_depth", "tyre_wall", "rider_model", "bike_model",
					"rider_height"]:
				if not _kit_saved.has(p[0]):
					_kit_saved[p[0]] = get(p[0])
				set(p[0], float(p[1]) if p[0] == "rider_height" else p[1])     # (rider_height: cm, tests)

func save_settings() -> void:
	var cf := ConfigFile.new()
	for key in _keys():
		cf.set_value("settings", key, _kit_saved.get(key, get(key)))
	cf.save(PATH)

func _keys() -> Array:
	return ["rider_mass", "rider_height", "jersey_color", "skin_tone", "hair_color", "helmet_color", "shorts_color", "shoe_color",
		"sock_color", "glasses", "glasses_frame", "frame_color", "jersey_pattern", "jersey_color2", "rider_model", "bike_model", "bike_mass", "ftp", "max_hr", "trainer_difficulty", "trainer_fill", "cda", "crr", "quality",
		"time_of_day", "clouds", "python_path", "bridge_port", "game_port", "start_bridge", "show_fps",
		"texture_resolution", "reveal_side", "reveal_ahead", "reveal_behind", "scanned_walls", "retro_filter", "retro_strength", "upscale", "gi", "season_mode", "weather", "last_world",
		"units", "hud_minimap", "hud_map_zoom", "hud_climb_card", "hud_charts", "hud_opacity", "hud_accent", "ui_font",
		"intervals_auto", "intervals_athlete_id", "intervals_api_key", "stop_brake", "wheel_set", "lead_in_km", "rider_revert_anim_v1", "rider_clive_v1", "rider_clive_web_v1", "wheel_depth", "tyre_wall", "low_power"]

## Folder that holds worlds/, rides/, assets/, builder/ and bridge/.
## In the editor this is the folder above game/; for an exported build it is the executable's folder.
## The installed game (tools/make_release.py) is the signed Godot program renamed Veloscape.exe with
## the game in Veloscape.pck beside it (Smart App Control blocks unsigned exported executables), so
## the editor feature is on there too: an assets/ + builder/ folder beside the executable decides.
func data_root() -> String:
	if OS.has_feature("web"):
		# the web build (stage 1, 2 Dec 2026): worlds/ and assets/ come in a data pack (release/web/vdata.zip,
		# made by tools/make_web_data.py), downloaded into user:// on the first run and mounted under res://vdata
		# (scripts/web_data.gd). Read only: rides go to user:// (rides_dir).
		return "res://vdata"
	var exe_dir := OS.get_executable_path().get_base_dir()
	if DirAccess.dir_exists_absolute(exe_dir.path_join("assets")) and DirAccess.dir_exists_absolute(exe_dir.path_join("builder")):
		return exe_dir
	if OS.has_feature("editor") or not OS.has_feature("template"):
		return ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	if DirAccess.dir_exists_absolute(exe_dir.path_join("worlds")) or DirAccess.dir_exists_absolute(exe_dir.path_join("builder")):
		return exe_dir
	return exe_dir.get_base_dir()

func worlds_dir() -> String:
	return data_root().path_join("worlds")

func rides_dir() -> String:
	var d := "user://rides" if OS.has_feature("web") else data_root().path_join("rides")
	DirAccess.make_dir_recursive_absolute(d)
	return d

func assets_dir() -> String:
	return data_root().path_join("assets")

func python_candidates() -> Array:
	if OS.has_feature("web"):
		return []                  # no Python in the browser: routes are built on the PC
	if python_path != "":
		return [python_path]
	var venv := data_root().path_join(".venv")
	if OS.get_name() == "Windows":
		# python/ = the private Python the installed game brings (tools/make_release.py)
		var own := data_root().path_join("python/python.exe")
		if FileAccess.file_exists(own):
			return [own]
		return [venv.path_join("Scripts/python.exe"), "py", "python"]
	return [venv.path_join("bin/python"), "python3", "python"]

## Quality presets: view distance (m), scatter distance (m), terrain LOD scale, shadows, extras.
func quality_preset() -> Dictionary:
	var p := _quality_preset()
	# testing: --preset=key:value,... overrides single values (e.g. near_trees:220,lod:0.6)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--preset="):
			for kv in a.trim_prefix("--preset=").split(","):
				var pr := kv.split(":")
				if pr.size() == 2 and p.has(pr[0]):
					p[pr[0]] = (pr[1] == "1") if typeof(p[pr[0]]) == TYPE_BOOL else float(pr[1])
	return p

## The preset's detail factor for one part of the world: "cover", "hedge", "tree", "house", "prop",
## "terrain" (testing: --lod-<part>=<value> overrides it for that part only).
func lod_for(part: String, preset: Dictionary) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--lod-" + part + "="):
			return float(a.trim_prefix("--lod-" + part + "="))
	return float(preset.get("lod_" + part, preset["lod"]))

func _quality_preset() -> Dictionary:
	if lite:
		var p := {"view": 700.0, "scatter": 260.0, "lod": 0.4, "lod_cover": 0.5, "lod_hedge": 0.0, "lod_tree": 0.3,
			"lod_house": 0.4, "lod_prop": 0.35, "lod_terrain": 0.35, "shadow_dist": 60.0, "shadow_splits": 2,
			"ssao": false, "volumetric": false, "near_trees": 60.0, "shadows": false, "blades": false, "render_lines": 720.0,
			"tex": 512}
		if web_hq():
			# the browser version on a PC (owner, 3 Dec 2026: "smoother frame rate and better textures"): the 3D at the
			# window's own resolution up to 1440 lines (main._apply_upscale; it was two thirds of the window, stretched);
			# the rest stays as the Fire TV lite build. World textures stay 512 px: they are pixel-art tiles enlarged
			# without smoothing, so 1024 only cost four times the memory.
			p["render_lines"] = 1440.0
			for a in OS.get_cmdline_user_args():
				if a.begins_with("--render-lines="):         # tests: another limit
					p["render_lines"] = float(a.trim_prefix("--render-lines="))
		if _low:
			# low power mode: the 3D at 720 lines whatever the window (also in a browser), and a shorter view
			var rl := 720.0
			for a in OS.get_cmdline_user_args():
				if a.begins_with("--render-lines="):
					rl = float(a.trim_prefix("--render-lines="))
			p["render_lines"] = rl
			if lp("r"):
				p["view"] = LOW_VIEW
				p["scatter"] = LOW_SCATTER
		return p
	match quality:
		"low":
			return {"view": 1500.0, "scatter": 600.0, "lod": 0.6, "shadow_dist": 250.0, "shadow_splits": 2, "ssao": false, "volumetric": false, "near_trees": 220.0}
		"medium":
			return {"view": 1800.0, "scatter": 900.0, "lod": 0.8, "lod_cover": 0.6, "lod_prop": 0.6, "lod_tree": 0.7, "shadow_dist": 300.0, "shadow_splits": 2, "ssao": true, "volumetric": false, "near_trees": 320.0}
		"ultra":
			return {"view": 2500.0, "scatter": 1300.0, "lod": 1.4, "lod_cover": 1.0, "lod_prop": 1.0, "lod_tree": 1.0, "shadow_dist": 800.0, "shadow_splits": 4, "ssao": true, "volumetric": true, "near_trees": 600.0}
		_:
			return {"view": 2100.0, "scatter": 1100.0, "lod": 1.0, "lod_cover": 0.75, "lod_prop": 0.75, "lod_tree": 0.8, "shadow_dist": 350.0, "shadow_splits": 2, "ssao": true, "volumetric": true, "near_trees": 450.0}
