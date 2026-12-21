extends Node3D
## Veloscape main controller: menu -> loading -> ride -> summary.
##
## Command-line options (after `--`) for quick launches and testing:
##   --world=<folder> --autostart --start-km=2.5 --power=250 --workout=<name>
##   --camera=chase|first|side|drone --quality=low|medium|high|ultra --time=17.5
##   --screenshot=<file.png> --shot-after=4 --menu-shot=<file.png>
## HUD testing: --mock-ride (simulated rider and sensors), --hud-open=settings|trainer,
##   --hud-check (print the HUD's layout report with the screenshot), --pause-at=<seconds>

enum State { BOOT, MENU, LOADING, RIDE, PAUSED, SUMMARY }

var state := State.BOOT
var tex: SharedTextures
var lib: MeshLib
var models: CustomModels
var cover: GroundCover
var sky: SkyEnv
var terrain: Terrain
var road: Road
var water: Water
var furniture: Node3D   # scripts/furniture.gd: telegraph poles, wires and road signs
var road_props: Node3D  # scripts/road_props.gd: drains, cones, bus stops, give-way signs
var xings: Node3D       # scripts/street_xings.gd: zebra / pelican crossings and signal junctions
var scatter: Scatter
var rider: Rider
const Oncoming := preload("res://scripts/oncoming.gd")
var oncoming: Oncoming
var cam: CameraRig
var world: WorldData
var ui: CanvasLayer
var retro: CanvasLayer   # the "PS2" screen filter under the UI
var menu: Menu
var hud: Hud
var summary: Summary
var overlay: Label
var loader: Control          # the start-up loader (loader_screen.gd); frees itself once faded

var current_dir := ""
var s := 0.0
const START_WATTS := 5.0     # power below this doesn't count as pedalling
# Stop brake (Settings.stop_brake): a bike freewheels a long way (107 s and 330 m from 30 km/h on
# the flat in this model, as on the road) because nothing but drag slows it. A rider who has
# stopped pedalling and isn't going downhill is stopping, so the brakes come on.
const STOP_AFTER := 3.0      # s without pedalling before the brakes start
const STOP_DECEL := 1.5      # m/s^2 once they are fully on (reached over STOP_RAMP s)
const STOP_RAMP := 2.0
const STOP_GRADE := -0.02    # steeper downhill than this: freewheel as long as you like
var _idle_t := 0.0           # s since the pedalling stopped (counted only where the stop brake applies)
var _waiting := true         # standing still with the brakes on until power comes in
var _started := false        # power has been seen at least once this ride
var _hint_t := 4.5           # until the next "start pedalling" reminder
var v := 0.0
var lap := 0
var distance := 0.0
var recorder := Recorder.new()
var workout = null
var workout_def := {}
var _wk_step_idx := -1
var _wk_done_notified := false
var keep_left := false
const LiveSheep := preload("res://scripts/live_sheep.gd")
## Pigeons on the road ahead that take off as the rider comes (pigeons.gd); --no-pigeons turns them off.
var pigeons: Node3D = null
## Pheasants on country lanes that run up the road and then fly off (pheasants.gd); --no-pheasants.
var pheasants: Node3D = null
## The ride's weather (weather.gd): picked at each ride start; --weather=<kind> for one run.
var weather: Node3D = null
## Railway bridges over the road (rail_bridges.gd), built with the world.
var crash_barriers: Node3D = null   # scripts/crash_barriers.gd
var rail_br: Node3D = null
## Roadworks sites on closed loops (roadworks.gd), built with the world.
var roadworks: Node3D = null
const VelodromeArena := preload("res://scripts/velodrome_arena.gd")
const OutdoorVelodromeArena := preload("res://scripts/outdoor_velodrome_arena.gd")
var velodrome: Node3D = null
var velodrome_indoor: Node3D = null
var velodrome_outdoor: Node3D = null
var is_velodrome := false
var is_velodrome_indoor := false
## Resistance trim in SIM / FREE mode with a real trainer: Up / Down (or a controller's + / -) add or
## take off half a per cent of gradient at a time, like a gear. Back to 0 at every ride start.
var gear_trim := 0.0
## The bridge's last report on lifting small hills onto the trainer's own drag while riding (Devices.trainer_fill),
## for the ride summary (_hill_report).
var _hill_seen := {}
## The gradient the trainer is given eases towards the road's (owner, 8 Dec 2026, first real ride on the KICKR ROLLR:
## "the resistance didnt seem gradual, seems like nothing then really hard once at 5%"): at most TRAINER_GRADE_RATE per
## second, so a climb's resistance builds over a few seconds instead of stepping with each 1 s command. --trainer-rate=N
## (% per second, 0 = no easing) to try another value.
const TRAINER_GRADE_RATE := 0.03
var _trainer_grade := 0.0
var _trainer_rate := TRAINER_GRADE_RATE
## ... and it looks ahead in time, not 4 m (owner, 20 Dec 2026: "the gradient feel kicks in too late. theres a lag between
## seeing 8% and feeling it"). A command takes about TRAINER_LEAD seconds to be felt (the 0.5 - 1 s between commands here
## and in the bridge, then the trainer's own brake), so the trainer is given the mean gradient of the road the rider
## will be on from TRAINER_LEAD - TRAINER_BLEND / 2 to TRAINER_LEAD + TRAINER_BLEND / 2 seconds from now: a climb still
## builds over TRAINER_BLEND seconds, but centred on the moment the rider reaches it. --trainer-lead=N (seconds, 0 = the
## old 4 m ahead) to try another value.
const TRAINER_LEAD := 2.5
const TRAINER_BLEND := 3.0
var _trainer_lead := TRAINER_LEAD
const Badges := preload("res://scripts/badges.gd")
var _summit_t := -1.0       # a climb's summit was crossed: seconds until the ride ends (summary)
var _badge_ev := {}         # that climb's result, for the summary: {name, region, first, time}
var corner_limit := 100.0
var model := RidePhysics.Model.new()   # speed, riding position, gears, cadence
const SegLib := preload("res://scripts/segments.gd")
var seg_tracker = null                 # SegLib.Tracker: segment timing during a ride
const SpriteRider := preload("res://scripts/sprite_rider.gd")
const SpriteTrees := preload("res://scripts/sprite_trees.gd")
const ShaderWarm := preload("res://scripts/shader_warm.gd")
var sprite: Node3D                     # HD-2D: the rider's pixel sprite
var hd_cars: Node3D                    # HD-2D: parked cars, wheelie bins, street trees (hd_cars.gd)
var hd_forestry: Node3D                # HD-2D: conifer plantations, Christmas tree farms (hd_forestry.gd)
var hd_industry: Node3D                # HD-2D: industrial units, yards and fences (hd_industry.gd, --no-industry)
var ghosts: Array = []                 # Riders with the ghost look: the past rides you race on a segment (up to SegLib.FIELD)
var ghost_tags: Array = []             # a Label3D over each ghost saying which ride it is
var _race_hold = null                  # a finished race's final standings, kept on the HUD card for a few seconds
var _race_hold_t := 0.0
## Each ghost's line on the road: metres from your own line towards the road centre (negative =
## towards the verge), so the five don't ride through each other.
const GHOST_LANES := [0.9, -0.75, 1.8, 2.7, 3.6]
const SignLib := preload("res://scripts/segment_signs.gd")
const JourneyLib := preload("res://scripts/journey.gd")
const ChallengeLib := preload("res://scripts/challenges.gd")
var _journey_done_now := false   # this ride finished its journey for the first time (challenges.gd)
var jr = null                          # journey.gd while a journey (the Coast to Coast ...) is ridden: the next section loads as you ride
var seg_signs: Node3D                  # countdown warning signs before each segment start
var climb_tracker = null               # SegLib.Tracker over the detected climbs: your best on each, for the HUD
var ride := RideState.new()            # everything the HUD shows (ride_state.gd)
var trainer_mode := "SIM"              # the rider's choice: SIM / ERG / FREE (a workout step overrides it)
var erg_watts := 190.0                 # target when the rider picks ERG
var _descents := {}                    # climb top (m along the route) -> length of the descent after it
var _pause_t := 0.0
var _clicks: Array = []                # testing (--hud-click): HUD controls still to be clicked
var _click_t := 0.0
var _clicks_clock := 0.0
# Ride intro (LOADING): rider in, "GENERATING WORLD", then the corridor grows from the rider.
const INTRO_RIDER := 1.0         # s for the rider to load in
const INTRO_REVEAL := 1.8        # s for the world to build out from the rider
var _intro_k := 1.0              # 0..1: how far the reveal corridor has grown
var _intro_reveal_t := -1.0
var _intro_holo := false         # realistic style borrows the holo look for the intro
var _pending_max := 1
## The intro waits only for the world within this distance of the camera (owner, 15 Nov 2026: "i only
## want it to render the corridor as it goes to save on load time"); the rest streams in while riding.
const INTRO_NEAR := 350.0
const INTRO_HOLD := 0.5          # s of "GENERATING WORLD" at least, after the rider is in (was 1.2)
const RevealFx := preload("res://scripts/reveal_fx.gd")
const Intervals := preload("res://scripts/intervals.gd")
const Checkpoint := preload("res://scripts/checkpoint.gd")
var _cp_on := false                    # this ride writes crash-recovery checkpoints
var _cp_t := 0.0                       # s of riding since the last checkpoint
var _cp_saved := 0                     # recorder samples already in the checkpoint
var _upload_from := ""                  # "ride" (summary) or "recovery" (menu): where an upload's answer goes
var _resume := {}                      # the checkpoint being resumed (applied in _begin_riding)
var _recover_cp := {}                  # a ride found on disk at start-up, waiting for the rider's choice
const AUTO_UPLOAD_MIN := 120.0         # s: shorter rides aren't sent to Intervals.icu automatically
var intervals: Node                    # uploads finished rides to Intervals.icu
var _ride_file := ""                   # the TCX of the ride just finished (once saved)
var _ride_unsaved := false             # finished, long enough to keep, and neither saved nor discarded yet
var _ride_stats := {}
var _ride_log: PackedStringArray = []  # testing: --ride-log lines
## testing: --frame-log=<csv>: one line per ride frame - frame time and where the CPU time went
## (ground cover, terrain / scatter streaming, the HUD, everything else in _ride), draw calls.
var _frame_log: PackedStringArray = []
var _fl := {"cover": 0.0, "terrain": 0.0, "scatter": 0.0, "hud": 0.0}
var _ride_title := ""
var reveal_fx: Node3D                  # holo style: scanning curtain + sparks at the corridor's front
var _canopy_t := 0.0
var _heading_prev := 0.0
var _yaw_rate := 0.0
var _in_climb = null
var _menu_orbit := 0.0
var _loader_layer: CanvasLayer
var _warm := 0             # the warm-up behind the start-up loader (_warm_up): 0 off, 1 menu view, 2 Ride page, 3 ride view, 4 intro
var _p0 := 0.9             # the share of the loading bar the start-up takes (the warm-up has the rest)
var _tour_key := ""        # set when this start-up tours the route (_warm_up): what the tour is done for (_warm_key)
var _sw = null             # ShaderWarm on a touring start-up: spreads the shader compiling out (_compile_pass)
var _cull := 0             # the camera's cull mask while a compile pass hides the world
var _stream_left := 0      # what _stream still had to do last frame (menu)
var _load_t := 0.0
var _ride_t := 0.0
var args := {}
var reveal_img: Image
var reveal_tex: ImageTexture
var _shot_idx := -1

const RideCoins := preload("res://scripts/ride_coins.gd")
const ProgressionProfile := preload("res://scripts/progression_profile.gd")
var ride_coins := RideCoins.new()
var coin_label: Label
var coin_tier := 1
var checkpointed_coins := 0.0
var coin_route_finished := false
var coin_route_start := 0.0
var isolated_climb_end := -1.0

func _save_progression(final_ride: bool) -> void:
	var profile := ProgressionProfile.load_profile()
	var total := ride_coins.base_coins + ride_coins.climbing_coins
	var delta := maxf(0.0, total - checkpointed_coins)
	if delta <= 0.0 and not final_ride:
		return
	var bonus := 0
	if final_ride:
		bonus = ProgressionProfile.award_challenges(profile, {
			"distance": ride_coins.eligible_distance,
			"ascent": _ride_stats.get("ascent", 0),
			"steep_distance": ride_coins.longest_steep_distance,
			"route_finish": int(coin_route_finished),
		})
	profile.balance = float(profile.balance) + delta + bonus
	profile["lifetime_coins"] = float(profile.get("lifetime_coins", 0.0)) + delta + bonus
	if final_ride and ride_coins.eligible_distance > 0.0:
		var rides: Array = profile.get("rides", [])
		rides.append({
			"name": world.name,
			"date": Time.get_datetime_string_from_system(),
			"distance": ride_coins.eligible_distance,
			"ascent": _ride_stats.get("ascent", 0),
			"time": _ride_stats.get("time", 0),
			"slug": str(world.manifest.get("slug", "")) if jr == null else str(jr.info.get("id", "")),
		})
		profile["rides"] = rides
	if ProgressionProfile.save_profile(profile):
		checkpointed_coins = total
		if final_ride:
			if OS.get_cmdline_user_args().has("--progression-test"):
				print("PROGRESSION payout %.4f, wallet %.4f" % [total + bonus, profile.balance])
			_ride_stats["coin_balance"] = profile.balance
			_ride_stats["challenge_coins"] = bonus
	elif final_ride:
		_ride_stats["coin_save_failed"] = true

func _update_coin_hud() -> void:
	var c_val := int(ride_coins.base_coins + ride_coins.climbing_coins)
	coin_label.text = "%d coins   x%.1f" % [c_val, ride_coins.multiplier]
	if hud != null:
		hud.set_coins(c_val, ride_coins.multiplier)
	var tier := int(ride_coins.multiplier)
	if tier > coin_tier:
		coin_tier = tier

func _ready() -> void:
	if not Array(OS.get_cmdline_user_args()).any(func(arg): return arg.begins_with("--kit=")):
		ProgressionProfile.enforce_owned_settings()
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if args.has("quality"):
		Settings.quality = args["quality"]
	if args.has("time"):
		Settings.time_of_day = float(args["time"])
	if args.has("shots") or args.has("pose-shots") or args.has("model-shots") or args.has("menu-shot") or args.has("pad-script") or args.has("jtour"):
		# Testing: a screenshot run must not take the keyboard from whatever the owner is doing (16 Nov
		# 2026: runs started while they were typing swallowed their key presses). The window can't be
		# focused, and _unhandled_input ignores everything.
		get_window().unfocusable = true
	if args.has("window"):       # testing: a fixed window size, e.g. --window=1600x900
		var wh: PackedStringArray = str(args["window"]).split("x")
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(wh[0]), int(wh[1]))
		get_window().position = Vector2i(40, 60)
	HudKit.add_pad_actions()
	if args.has("pad-script"):   # testing: controller presses, e.g. --pad-script=8:down,9:a,10:shot,12:quit
		_pad_script(str(args["pad-script"]))
	if args.has("hud-click"):    # testing: click HUD controls in turn, e.g. --hud-click=trainer+pause
		_clicks = Array(str(args["hud-click"]).split("+"))
	if args.has("pose-shots"):   # testing: the rider pose studio (scripts/pose_studio.gd); no world, no menu
		add_child(load("res://scripts/pose_studio.gd").new())
		return
	if args.has("model-shots"):  # testing: the model studio (scripts/model_studio.gd): any model on a grid
		add_child(load("res://scripts/model_studio.gd").new())
		return
	# The "PS2" screen filter (shaders/retro_screen.gdshader): a layer under the HUD and menus, so it
	# only touches the 3D picture.
	retro = CanvasLayer.new()
	retro.layer = 0
	add_child(retro)
	var rr := ColorRect.new()
	rr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var rm := ShaderMaterial.new()
	rm.shader = preload("res://shaders/retro_screen.gdshader")
	rr.material = rm
	retro.add_child(rr)
	_apply_retro()
	ui = CanvasLayer.new()
	ui.layer = 1
	add_child(ui)
	# The start-up loader: the boot splash picture with a progress bar (scripts/loader_screen.gd), on its
	# own layer above the menu until the menu's first route has been drawn.
	_loader_layer = CanvasLayer.new()
	_loader_layer.layer = 20
	add_child(_loader_layer)
	_show_loader()
	overlay = UIWidgets.label("", 36, UIWidgets.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	UIWidgets.place(overlay, 0.5, 0.5, -500, -30, 1000, 60)
	overlay.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	overlay.add_theme_constant_override("shadow_offset_x", 2)
	overlay.add_theme_constant_override("shadow_offset_y", 2)
	ui.add_child(overlay)
	await get_tree().process_frame
	await get_tree().process_frame
	if OS.has_feature("web"):
		# web build: fetch (first run) and mount the data pack with the route and models (scripts/web_data.gd)
		var wd: Node = preload("res://scripts/web_data.gd").new()
		add_child(wd)
		# (the page itself downloads the pack with its own bar; here only opening it, or the fallback download,
		# which shows its MB count: it must not fill the bar, which never goes back)
		if not await wd.ensure(func(t: String, f: float): loader.step(t, f * 0.02)):
			loader.step("Web data: " + str(wd.error), 0.0)
			push_error("Web data: " + str(wd.error))
			return

	# How the loading bar is shared out (owner, 3 Dec 2026: "happy for a longer first wait as long as the loading
	# screen is accurate"): the start-up takes the first _p0 of it, the warm-up the rest; with the route tour
	# (a first visit in this browser) the tour is most of the wait.
	var warm := (OS.has_feature("web") or args.has("warm-up")) and not args.has("no-warm-up")
	if warm and (args.has("tour") or (OS.has_feature("web") and not args.has("no-tour"))):
		var key := _warm_key()
		if args.has("tour") or _saved_tour_key() != key:
			_tour_key = key
	# shares measured in headless Edge: first visit start-up 23 s of ~185 s (_warm_up has the rest); later visits 7-8 s of
	# 16-36 s (the second visit rebuilds the ride view's and the start effects' shaders once more: Edge keeps those only
	# from the second visit on, ~12 s + ~10 s)
	_p0 = (0.12 if _tour_key != "" else 0.30) if warm else 0.9
	if _tour_key != "" and not args.has("no-compile-pass"):
		_sw = ShaderWarm.new()
	var st := LoadTimer.new()
	hud = Hud.new()
	hud.visible = false
	ui.add_child(hud)
	coin_label = Label.new()
	coin_label.visible = false
	coin_label.position = Vector2(24, 12)
	coin_label.add_theme_color_override("font_outline_color", Color.BLACK)
	coin_label.add_theme_constant_override("outline_size", 6)
	hud.add_child(coin_label)
	hud.camera_pressed.connect(func():
		hud.toast("Camera: " + cam.cycle(), 1.5)
		hud.sync_camera_info(cam.get_custom_state(), true))
	hud.camera_action.connect(_on_camera_action)
	hud.pause_pressed.connect(_toggle_pause)
	hud.devices_pressed.connect(_open_devices)
	hud.end_pressed.connect(_end_ride)
	hud.nudged.connect(_on_nudged)
	hud.view_action.connect(_on_view_action)
	hud.trainer_changed.connect(_on_trainer_changed)
	if args.has("mock-ride"):
		Devices.mock = true
	summary = Summary.new()
	summary.visible = false
	ui.add_child(summary)
	summary.closed.connect(_back_to_menu)
	intervals = Intervals.new()
	add_child(intervals)
	intervals.finished.connect(func(ok, msg): if _upload_from == "ride": summary.set_upload(msg, "ok" if ok else "fail"))
	summary.upload_requested.connect(_upload_ride)
	summary.save_requested.connect(_save_ride)
	menu = Menu.new()
	ui.add_child(menu)
	menu.start_ride.connect(_start_ride)
	menu.preview_world.connect(_preview)
	menu.settings_changed.connect(_on_settings_changed)
	menu.overlay_closed.connect(_devices_closed)
	menu.settings_changed.connect(_apply_season)
	_apply_season()
	# Menu maps only need route samples. Keep the full renderer for riding and shader warm-up.
	if not args.has("world") and menu.selected_world >= 0:
		_preview(menu.worlds[menu.selected_world]["dir"])
	if warm or args.has("pave-check"):
		await _prepare_ride_scene(st)
		if not args.has("world") and menu.world_data != null:
			if await _load_world(menu.world_data.dir):
				_place_rider(0.0)
	st.mark("hud + menu")
	print("Start-up: " + st.report() + " (%.1f s since launch)" % (Time.get_ticks_msec() / 1000.0))
	ui.move_child(overlay, -1)
	overlay.text = ""
	state = State.MENU
	# Draw the first menu frames behind the splash while the graphics pipeline settles.
	_ls("Preparing the view", 1.0)
	for i in (0 if _sw != null else 3):       # (with a compile pass its own first frames do this, with the bar moving)
		await get_tree().process_frame
	if warm and world != null:
		await _warm_up()
	if _sw != null:          # no warm-up after all: give the camera its world back
		cam.cull_mask = _cull
		_sw.free_all()
		_sw = null
	_set_menu_view(true)
	loader.finish()
	_offer_recovery()
	if args.has("menu-page"):   # testing: open a menu page directly (ride/routes/workouts/devices/settings/progression_store)
		if str(args["menu-page"]) == "progression_store" and (args.has("shop-dept") or args.has("shop-brand")):
			menu.call_deferred("_open_progression_store", str(args.get("shop-dept", "bikes")), str(args.get("shop-brand", "")))
		else:
			menu.call_deferred("_show_page", str(args["menu-page"]))
	if args.has("import-gpx"):  # testing: run the GPX import as the Routes page's button would (no file dialog)
		menu.call_deferred("_run_builder", str(args["import-gpx"]), false)
	# Testing: a ride started from the command line rides by itself (--power=N, else 160 W) so
	# screenshots and checks don't need a rider. In normal play nothing moves without power.
	if args.has("trainer-rate"):
		_trainer_rate = maxf(float(args["trainer-rate"]), 0.0) / 100.0
	if args.has("trainer-lead"):
		_trainer_lead = clampf(float(args["trainer-lead"]), 0.0, 8.0)
	if args.has("power"):
		Devices.virtual_power = float(args["power"])
		Devices.auto_ride = true
	elif args.has("autostart"):
		Devices.virtual_power = 160.0
		Devices.auto_ride = true
	if args.has("world") or (args.has("workout") and args.has("autostart")):
		var dir := Settings.worlds_dir().path_join(str(args.get("world", "velodrome-lee-valley")))
		if args.has("autostart"):
			var wk := {}
			if args.has("workout"):
				var want := str(args["workout"]).to_lower()
				for w in menu.workouts:
					if str(w["name"]).to_lower() == want or str(w["name"]).to_lower().contains(want):
						wk = w
						break
			_start_ride(dir, wk, float(args.get("start-km", "0")))
		elif args.has("pave-check"):
			await _load_world(dir)
		else:
			_preview(dir)

func _show_loader() -> void:
	if is_instance_valid(loader):
		loader.queue_free()
	loader = preload("res://scripts/loader_screen.gd").new()
	_loader_layer.add_child(loader)

func _set_menu_view(in_menu: bool) -> void:
	# The Garage has its own SubViewport. Only suspend the road camera and its screen filter.
	get_viewport().disable_3d = in_menu
	if in_menu:
		retro.visible = false
	else:
		_apply_retro()
	if rider != null:
		rider.visible = not in_menu

func _prepare_ride_scene(st: LoadTimer) -> void:
	var preset := Settings.quality_preset()
	_ls("Loading textures", 0.0)
	await get_tree().process_frame
	tex = SharedTextures.new()
	tex.build(Settings.assets_dir(), mini(Settings.texture_resolution, int(preset.get("tex", 512))) if Settings.lite else Settings.texture_resolution)
	st.mark("textures")
	_ls("Building scenery", 0.04)
	await get_tree().process_frame
	lib = MeshLib.new()
	lib.build(tex)
	st.mark("meshlib")
	_ls("Loading models", 0.055)
	await get_tree().process_frame
	models = CustomModels.new()
	models.load_all(Settings.assets_dir().path_join("models"))
	st.mark("models load")
	_ls("Preparing models", 0.10)
	await get_tree().process_frame
	models.apply(lib)
	# HD-2D: trees and bushes become pixel sprites (most of a first visit's start-up: each one is drawn once)
	await SpriteTrees.build(self, lib, func(i: int, n: int): _ls("Preparing models  (trees %d / %d)" % [i, n], 0.12 + 0.64 * float(i) / float(maxi(n, 1))))
	# HD-2D drystone walls (hd_walls.gd, wall track): --no-hd-walls = the old wall; --wall-stone=lime (default) | cots | grit
	var hd_walls := preload("res://scripts/hd_walls.gd")
	hd_walls.configure(not args.has("no-hd-walls"), str(args.get("wall-stone", "lime")))
	# gateways (stone pillars + pixel five-bar gate) and collapsed wall sections: --no-wall-gates / --no-wall-breaks
	hd_walls.extras(not args.has("no-wall-gates"), not args.has("no-wall-breaks"))
	hd_walls.apply(lib)
	# HD-2D stock fences (hd_wire.gd): --no-hd-wire = the old fence, --no-wire-breaks = no torn sections
	var hd_wire := preload("res://scripts/hd_wire.gd")
	hd_wire.configure(not args.has("no-hd-wire"), not args.has("no-wire-breaks"))
	hd_wire.apply(lib)
	# HD-2D verge and field grass (hd_grass.gd, built by ground_cover): --no-hd-grass = the flat verge as before
	preload("res://scripts/hd_grass.gd").enabled = not args.has("no-hd-grass")
	# country roadsides: a grass bank up a steep hillside instead of the flat verge strip (road.gd _banks); --flat-verges = as before
	Road.flat_verges = args.has("flat-verges")
	st.mark("models apply")
	sky = SkyEnv.new()
	add_child(sky)
	sky.setup(preset, Settings.day_hours(), Settings.clouds)
	if args.has("style"):
		Settings.world_style = args["style"]
	sky.set_style(Settings.world_style == "holo")
	_apply_upscale()
	if Settings.lite and get_window() != null:
		get_window().size_changed.connect(_apply_upscale)     # (the lite 3D scale follows the window's height)
	_apply_retro()   # (again now the sky exists: a --look test applies its lighting)
	reveal_img = Image.create(32, 1, false, Image.FORMAT_RGBAF)
	reveal_tex = ImageTexture.create_from_image(reveal_img)
	RenderingServer.global_shader_parameter_set("reveal_path", reveal_tex)
	RenderingServer.global_shader_parameter_set("pixel_ppm", float(args.get("ppm", "24")))    # HD-2D texels per metre (--ppm=N to try)
	# HD-2D pixel hedgerows (hedge track, 29 Nov 2026; hedge_rows.gd): --no-hd-hedges = the plain painted body of
	# before; --hedge-h=<x> = lane / field hedges x this tall (default 0.68 within 1.25-1.9 m; 1 = today's heights)
	var hedge_rows_s: GDScript = preload("res://scripts/hedge_rows.gd")
	hedge_rows_s.set("hd", not args.has("no-hd-hedges"))
	hedge_rows_s.set("hd_h", float(args.get("hedge-h", "0.29")))
	terrain = Terrain.new()
	add_child(terrain)
	road = Road.new()
	add_child(road)
	water = Water.new()
	add_child(water)
	road_props = preload("res://scripts/road_props.gd").new()
	add_child(road_props)
	hd_cars = preload("res://scripts/hd_cars.gd").new()        # HD-2D: parked cars, bins, street trees
	add_child(hd_cars)
	hd_forestry = preload("res://scripts/hd_forestry.gd").new()  # HD-2D: conifer plantations, Christmas tree farms
	add_child(hd_forestry)
	hd_industry = preload("res://scripts/hd_industry.gd").new()  # HD-2D: industrial units on the map's industrial land
	add_child(hd_industry)
	xings = preload("res://scripts/street_xings.gd").new()
	add_child(xings)
	furniture = preload("res://scripts/furniture.gd").new()
	add_child(furniture)
	scatter = Scatter.new()
	add_child(scatter)
	cover = GroundCover.new()
	add_child(cover)
	st.mark("sky + nodes")
	_ls("Dressing the rider", 0.81)
	await get_tree().process_frame
	rider = Rider.new()
	add_child(rider)
	st.mark("rider")
	_ls("Preparing the camera", 0.86)
	await get_tree().process_frame
	seg_signs = SignLib.new()
	add_child(seg_signs)
	reveal_fx = RevealFx.new()
	add_child(reveal_fx)
	cam = CameraRig.new()
	add_child(cam)
	# HD-2D: the rider is shown as a pixel sprite (sprite_rider.gd)
	# (the rider's own sprite is off: with the uniform screen pixel grid the 3D rider is pixelated exactly
	# like everything round it; --sprite-rider brings the separate 64 / 112 px sprite back for comparison)
	if not args.has("no-sprite-rider"):       # the rider is a pixel sprite (Octopath-style characters)
		_make_sprite()
		if args.has("sheet-rider"):          # test: PixelLab sprite-sheet frames instead (sheet_rider.gd)
			var sr = preload("res://scripts/sheet_rider.gd").new()
			add_child(sr)
			if not sr.setup(rider, cam, sprite, args):
				sr.queue_free()
	cam.current = true
	cam.mode = CameraRig.Mode.DRONE
	if _sw != null:      # the world stays undrawn until its shaders are compiled bit by bit (_compile_pass)
		_cull = cam.cull_mask
		cam.cull_mask = ShaderWarm.LAYER

	_apply_season()

## The warm-up (owner, 3 Dec 2026: "apply first visit fix"). In a browser every shader is compiled the first time
## something using it is drawn, and each one stops the game for seconds: on a first visit the menu came up and then
## froze for ~35 s as the scenery streamed in, ~20 s on opening the Ride page and ~20 s at the ride's start (later
## visits are fast: the browser keeps the compiled shaders). So the same things are drawn once BEHIND the start-up
## loader: the menu's view until the scenery is in and the frames run freely, the Ride page, then the ride's own
## view (chase camera at the start, near scenery, HUD). Web only; --warm-up tries it on the PC, --no-warm-up skips.
## The route tour (owner, 3 Dec 2026: "smoother frame rate ... happy for a longer first wait as long as the loading
## screen is accurate"): the ride still froze for 0.1-1.9 s every 20-80 s on a first visit (headless Edge, Sample
## Peak Loop), each time new scenery came into view, and not at all on a second visit. So on the first visit in a
## browser (_tour_key set: nothing saved in WARM_FILE for these shaders, models and routes) the ride view visits the
## whole route, a stop every TOUR_STEP, and the bar counts the stops. Then the ride's intro (holo void, scanning
## arch, sparks: ~30 s frozen at the first ride's start). --tour forces the tour, --no-tour skips it.
const TOUR_STEP := 450.0           # m between stops (the lite view reaches 700 m)
const TOUR_VERSION := 1            # bump to tour again everywhere
const WARM_FILE := "user://warm_tour.json"

func _warm_up() -> void:
	var t0 := Time.get_ticks_msec()
	var said := "Warm-up:"
	var tour := _tour_key != ""
	# the bar at the end of each stage. On a tour the shares come from first visits in headless Edge (3 Dec 2026,
	# Sample Peak Loop, of ~185 s: start-up 23 s, first frames + scenery ~12.5 s, compile pass ~75 s (house_kit.gdshader
	# alone 21.7 s), menu view + Ride page 6 s, first stop ~4 s, the other 32 stops ~2 s each, wildlife + intro ~6 s)
	var g1 := 0.545 if tour else _p0 + 0.06
	var g2 := g1 + (0.01 if tour else 0.02)
	var g_stop1 := 0.58           # tour: the first stop (the chase camera, rider and HUD drawn for the first time)
	var g3 := 0.95 if tour else 0.70
	_warm = 1
	await _compile_pass("Preparing the graphics", _p0, 0.52, 0.175, "Preparing the scenery")
	loader.step("Preparing the view", 0.52 if tour else _p0)
	said += " menu view %.1f s" % await _settle(120.0)
	loader.step("Preparing the menus", g1)
	_warm = 2
	menu._show_page("ride")
	said += ", Ride page %.1f s" % await _settle(60.0)
	menu._show_page("city")
	_warm = 3
	var mode := cam.mode
	var s0 := s
	cam.mode = CameraRig.Mode.CHASE
	terrain.near_r = INTRO_NEAR
	hud.visible = true
	var stops: Array = _tour_stops() if tour else [s0]
	var tt := Time.get_ticks_msec()
	var worst := 0.0
	for i in stops.size():
		s = float(stops[i])
		cam._inited = false       # straight behind the rider at the new stop, no easing across the route
		var a := g2 if i == 0 else lerpf(g_stop1, g3, float(i - 1) / float(maxi(1, stops.size() - 1)))
		var b := g_stop1 if i == 0 else lerpf(g_stop1, g3, float(i) / float(maxi(1, stops.size() - 1)))
		if not tour:
			a = lerpf(g2, g3, float(i) / float(stops.size()))
			b = a
		var label := "Preparing the route  %d / %d" % [i + 1, stops.size()] if tour else "Preparing the ride"
		await _compile_pass(label, a, lerpf(a, b, 0.2))      # (mostly nothing new by now: the settle is the stop's time)
		loader.step(label, lerpf(a, b, 0.2))
		worst = maxf(worst, await _settle(60.0))
	said += ", %s %.1f s" % ["route tour %d stops (longest %.1f s)" % [stops.size(), worst] if tour else "ride view",
		(Time.get_ticks_msec() - tt) / 1000.0]
	# what only a ride makes (a pigeon flock, pheasants: 1.6-1.7 s stalls the first time each came into view), shown
	# once by the compile pass and freed; then the ride's intro, back at the start: the rider in the holographic void
	# (the void sky: one frame of several seconds), then the scanning arch and its sparks
	s = s0
	cam._inited = false
	var extras: Array = _warm_extras() if _sw != null else []
	await _compile_pass("Preparing the wildlife", g3, g3 + 0.02)
	for n in extras:
		(n as Node).queue_free()
	var ti := Time.get_ticks_msec()
	loader.step("Preparing the start", g3 + 0.02 if tour else g3)
	_intro_holo = Settings.world_style != "holo"
	if _intro_holo:
		sky.set_style(true)
	var t_sky := await _settle(30.0)
	loader.step("Preparing the start ", 0.98 if tour else g3 + 0.02)      # (a different text: the test log prints each)
	_warm = 4
	var t_fx := await _settle(30.0)
	said += ", intro %.1f s (void %.1f s, effects %.1f s)" % [(Time.get_ticks_msec() - ti) / 1000.0, t_sky, t_fx]
	if _sw != null:
		said += ", %d kinds of thing compiled bit by bit" % _sw.done.size()
		_sw.free_all()
		_sw = null
	if _intro_holo:
		_intro_holo = false
		sky.set_style(Settings.world_style == "holo")
	hud.visible = false
	cam.mode = mode
	_warm = 0
	for i in 2:
		await get_tree().process_frame
	if tour:
		var f := FileAccess.open(WARM_FILE, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"key": _tour_key, "stops": stops.size(),
				"seconds": (Time.get_ticks_msec() - t0) / 1000.0}))
			f.close()
	print("%s (%.1f s in all, %.1f s since launch)" % [said, (Time.get_ticks_msec() - t0) / 1000.0, Time.get_ticks_msec() / 1000.0])

## A touring start-up's compiling, spread out (shader_warm.gd): while the camera draws nothing but ShaderWarm.LAYER,
## lets what is near stream in (quick frames: nothing is drawn; the bar's first `fs` of the way counts it down), then
## draws each kind of thing not compiled yet, one a frame (several at once made single frames of 15-23 s), the bar
## running on to f1 with the count. No-op without _sw.
func _compile_pass(text: String, f0: float, f1: float, fs := 0.0, stream_text := "") -> void:
	if _sw == null:
		return
	cam.cull_mask = ShaderWarm.LAYER
	var t0 := Time.get_ticks_msec()
	# what is near streams in; the first frames also draw the sky and the rider's sprite view for the first time
	# (frames of ~2.7 s, 12.6 s in all on the first pass), so the bar creeps on with the expected time
	var fc := lerpf(f0, f1, fs)
	var expect := 12.5 if fs > 0.1 else 2.0
	var last := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		if fs > 0.0:
			loader.step(stream_text, lerpf(f0, fc, minf(1.0, (Time.get_ticks_msec() - t0) / 1000.0 / expect)))
		await get_tree().process_frame
		var now := Time.get_ticks_msec()
		var quick := now - last < 100
		last = now
		if quick and _stream_left == 0 and scatter.hedge_jobs.is_empty():
			break
	var todo: Array = _sw.collect(self, _cull)
	var n := todo.size()
	var slow := PackedStringArray()
	for i in n:
		loader.step("%s  %d / %d" % [text, i + 1, n], lerpf(fc, f1, float(i) / float(n)))
		var ti := Time.get_ticks_msec()
		_sw.show(cam, [todo[i]])
		await get_tree().process_frame
		_sw.clear()
		var took := (Time.get_ticks_msec() - ti) / 1000.0
		if took > 1.0 and is_instance_valid(todo[i]):
			slow.append("%.1f s %s" % [took, ShaderWarm.describe(todo[i])])
	cam.cull_mask = _cull
	if not slow.is_empty():
		print("Compile pass '%s', slow kinds: %s" % [text, "; ".join(slow)])
	if n > 0:
		print("Compile pass '%s': %d kinds in %.1f s" % [text, n, (Time.get_ticks_msec() - t0) / 1000.0])

## What only a ride makes, for the first visit's compile pass: a pigeon flock and a group of pheasants, each at the
## first place on the route that takes them (pheasants want a country road).
func _warm_extras() -> Array:
	var out: Array = []
	for path in ["res://scripts/pigeons.gd", "res://scripts/pheasants.gd"]:
		if args.has("no-pigeons") and path.contains("pigeons") or args.has("no-pheasants") and path.contains("pheasants"):
			continue
		var n := Node3D.new()
		n.set_script(load(path))
		add_child(n)
		n.call("setup", world)
		for k in 30:
			var r = n.call("_spawn", fposmod(60.0 + k * 250.0, world.length))
			if not (r is bool) or r:        # pigeons' _spawn returns nothing
				break
		out.append(n)
	return out

## The tour's stops (route distances): the whole road once (an out-and-back to its turn).
func _tour_stops() -> Array:
	var end := world.length
	if world.kind == "out_and_back" and world.turn_s > 0.0:
		end = minf(world.turn_s + 60.0, world.length)
	var out := []
	for i in maxi(1, int(ceil(end / TOUR_STEP))):
		out.append(clampf(i * TOUR_STEP, 0.0, world.length - 10.0))
	return out

## What the browser's compiled graphics depend on: the shaders, the models and the routes. When any changes
## (a new build or data pack) the key changes and the next start-up tours the route again.
func _warm_key() -> String:
	var parts := PackedStringArray([str(TOUR_VERSION)])
	for f in DirAccess.get_files_at("res://shaders"):
		if f.ends_with(".gdshader") or f.ends_with(".gdshaderinc"):
			parts.append(f + ":" + FileAccess.get_md5("res://shaders".path_join(f)))
	parts.append(FileAccess.get_md5(Settings.data_root().path_join("sizes.json")))
	for w in DirAccess.get_directories_at(Settings.worlds_dir()):
		parts.append(w + ":" + FileAccess.get_md5(Settings.worlds_dir().path_join(w).path_join("world.json")))
	return "|".join(parts).md5_text()

func _saved_tour_key() -> String:
	if not FileAccess.file_exists(WARM_FILE):
		return ""
	var d = JSON.parse_string(FileAccess.get_file_as_string(WARM_FILE))
	return str(d.get("key", "")) if d is Dictionary else ""

## The start-up's loading bar: `f` = 0..1 through the start-up, which has the bar's first _p0.
func _ls(text: String, f: float) -> void:
	loader.step(text, 0.02 + (_p0 - 0.02) * clampf(f, 0.0, 1.0))

## Waits until nothing is left to stream and 40 frames in a row took under 100 ms (or `limit` seconds); the seconds.
func _settle(limit: float) -> float:
	var t0 := Time.get_ticks_msec()
	var last := t0
	var good := 0
	while good < 40 and (Time.get_ticks_msec() - t0) / 1000.0 < limit:
		await get_tree().process_frame
		var now := Time.get_ticks_msec()
		if now - last < 100 and _stream_left == 0 and scatter.hedge_jobs.is_empty():
			good += 1
		else:
			good = 0
		last = now
	return (Time.get_ticks_msec() - t0) / 1000.0

func _velodrome_world_dir() -> String:
	return Settings.worlds_dir().path_join("velodrome-lee-valley")

func _set_outdoor_visible(on: bool) -> void:
	for n in [terrain, road, water, furniture, road_props, hd_cars, hd_forestry, hd_industry, cover, scatter, rail_br, crash_barriers, xings, roadworks]:
		if n != null:
			n.visible = on

func _load_world(dir: String) -> bool:
	if dir == current_dir and world != null:
		return true
	var w := WorldData.new()
	if not w.load_world(dir):
		overlay.text = "Could not load world at %s" % dir
		return false
	world = w
	current_dir = dir
	is_velodrome = str(world.manifest.get("kind", "")) == "velodrome" or world.kind == "velodrome"
	if is_velodrome:
		terrain.clear()
		scatter.clear()
		_set_outdoor_visible(false)
		var vstyle := str(world.manifest.get("venue_style", "indoor_250"))
		is_velodrome_indoor = vstyle != "outdoor_500"
		if is_velodrome_indoor:
			if velodrome_indoor == null:
				velodrome_indoor = VelodromeArena.new()
				add_child(velodrome_indoor)
				velodrome_indoor.build()
			velodrome_indoor.visible = true
			if velodrome_outdoor != null:
				velodrome_outdoor.visible = false
			velodrome = velodrome_indoor
			if sprite != null:
				sprite.set("_sun_force", 1.0)
		else:
			if velodrome_outdoor == null:
				velodrome_outdoor = OutdoorVelodromeArena.new()
				add_child(velodrome_outdoor)
				velodrome_outdoor.build()
			velodrome_outdoor.visible = true
			if velodrome_indoor != null:
				velodrome_indoor.visible = false
			velodrome = velodrome_outdoor
			if sprite != null:
				sprite.set("_sun_force", -1.0)
		keep_left = false
		world.lane_side = 0.0
		hud.set_world(world)
		_sky_time()
		print("Load world: %s velodrome ready (%s)" % [world.name, vstyle])
		return true
	is_velodrome_indoor = false
	if velodrome_indoor != null:
		velodrome_indoor.visible = false
	if velodrome_outdoor != null:
		velodrome_outdoor.visible = false
	velodrome = null
	_set_outdoor_visible(true)
	if sprite != null:
		sprite.set("_sun_force", -1.0)
	_sky_time()
	# Christmas tree farms: per route (a journey: per journey, so its sections agree where they overlap)
	preload("res://scripts/hd_grass.gd").set_world_seed(str(world.journey.get("id", dir.get_file())) if not world.journey.is_empty() else dir.get_file())
	# ... and no farm fields where the map has water, parks / gardens or built-up land beside the road (9 Dec 2026)
	preload("res://scripts/hd_grass.gd").mark_farmland(world)
	var preset := Settings.quality_preset()
	var lt := LoadTimer.new()
	terrain.clear()
	terrain.setup(world, preset, tex.terrain_params())
	lt.mark("terrain")
	if is_instance_valid(loader):
		_ls("Building roads", 0.89)
		await get_tree().process_frame
	road.build(world, tex)
	lt.mark("road")
	if is_instance_valid(loader):
		_ls("Adding scenery", 0.93)
		await get_tree().process_frame
	water.build(world, tex)
	lt.mark("water")
	furniture.build(world, lib, tex)
	if not sky.night_changed.is_connected(furniture.set_night):
		sky.night_changed.connect(furniture.set_night)
	furniture.set_night(sky.night_k)
	lt.mark("furniture")
	road_props.build(world, models if not args.has("no-road-props") else CustomModels.new())
	hd_industry.build(world)       # HD-2D industrial units on the map's industrial land (before the cars: shared yard data)
	hd_cars.build(world, lib)
	hd_forestry.build(world)       # HD-2D conifer plantations and Christmas tree farms (--no-forestry)
	preload("res://scripts/hd_landmarks.gd").build_into(water, world)   # landmarks from the map (--no-landmarks)
	lt.mark("road props")
	if is_instance_valid(loader):
		_ls("Preparing terrain", 0.97)
		await get_tree().process_frame
	cover.setup(world, tex, models, preset)
	lt.mark("ground cover")
	# Garden grass (builder "lawn_grass"): HD-2D skips it (scatter._skip_types: lawns are painted ground).
	lib.near["lawn_grass"] = cover.grass_mmi.multimesh.mesh
	scatter.clear()
	scatter.setup(world, lib, preset)
	hud.set_world(world)
	# Drive on the left in Britain and Ireland.
	keep_left = world.origin_lat > 49.5 and world.origin_lat < 61.0 and world.origin_lon > -11.0 and world.origin_lon < 2.0
	var side := -1.0 if keep_left else 1.0
	if world.lane_side != side:
		world.prepare_line(side)   # the riding line for the side of the road we ride on
	lt.mark("scatter + line")
	if is_instance_valid(loader):
		_ls("Placing crossings", 0.99)
		await get_tree().process_frame
	if rail_br == null:
		rail_br = preload("res://scripts/rail_bridges.gd").new()
		add_child(rail_br)
	rail_br.build(world, lib, tex)
	if crash_barriers == null:
		crash_barriers = preload("res://scripts/crash_barriers.gd").new()
		add_child(crash_barriers)
	crash_barriers.build(world, lib, tex)     # owner, 2 Dec 2026: barriers where the road has a drop beside it
	xings.tarmac_mat = road.plain_mat
	xings.build(world, models if not args.has("no-road-props") else CustomModels.new(), keep_left)
	if roadworks == null:
		roadworks = preload("res://scripts/roadworks.gd").new()
		add_child(roadworks)
	if args.has("no-road-props"):
		roadworks.build(null, null, lib, tex)
	else:
		roadworks.build(world, models, lib, tex)      # full roadworks sites, closed loops only
	lt.mark("crossings")
	print("Load world: " + lt.report())
	if args.has("pave-check"):   # testing: pavement and roadside grass lying on tarmac (pave_check.gd), then quit
		preload("res://scripts/pave_check.gd").run(world, road)
		preload("res://scripts/pave_check.gd").run_grass(world, cover)
		preload("res://scripts/pave_check.gd").run_ride(world, road)
		get_tree().quit()
	return true

## Wall-clock timings of the load steps, for the log ("Load world: ...").
class LoadTimer:
	var t0 := Time.get_ticks_msec()
	var last := Time.get_ticks_msec()
	var parts: Array = []
	func mark(name: String) -> void:
		var now := Time.get_ticks_msec()
		parts.append("%s %d" % [name, now - last])
		last = now
	func report() -> String:
		return "%d ms (%s)" % [Time.get_ticks_msec() - t0, ", ".join(parts)]

func _preview(dir: String) -> void:
	var preview := WorldData.new()
	if preview.load_route(dir):
		menu.show_world(preview)

func _start_ride(dir: String, wk: Dictionary, start_km: float) -> void:
	if state != State.MENU:
		return
	# All structured workouts automatically take place inside a Velodrome (keeps chosen indoor 250m or outdoor 500m track).
	if not wk.is_empty() and wk.has("steps"):
		if not dir.get_file().begins_with("velodrome-"):
			var vdir := _velodrome_world_dir()
			if FileAccess.file_exists(vdir.path_join("world.json")):
				dir = vdir
		start_km = 0.0
	state = State.BOOT
	menu.visible = false
	_show_loader()
	if cam == null:
		var st := LoadTimer.new()
		await _prepare_ride_scene(st)
		print("Ride preparation: " + st.report())
	_ls("Loading your route", 0.87)
	await get_tree().process_frame
	await get_tree().process_frame
	gear_trim = 0.0
	if not Devices._mock_zwift_gear:
		Devices.virtual_gear = 12
	_hill_seen = {}
	_trainer_grade = 0.0
	if pigeons != null:
		pigeons.queue_free()       # made again for the new ride's world (main._ride)
		pigeons = null
	if pheasants != null:
		pheasants.queue_free()
		pheasants = null
	_end_weather()
	if not _recover_cp.is_empty() and _resume.is_empty():
		_on_recovery_choice("save")   # a new ride started with the recovery question still open: keep the old one as a file
	if jr != null:
		jr.stop()
		jr = null
	# (a journey's hand-over state and its scene frame: an ordinary route starts from scratch; a journey's sections
	# are set up again by jr.start below)
	WorldData.j_live.clear()
	RenderingServer.global_shader_parameter_set("world_origin", Vector2.ZERO)
	if not await _load_world(dir):
		_resume = {}
		_set_menu_view(true)
		state = State.MENU
		menu.visible = true
		loader.finish()
		return
	_set_menu_view(false)
	loader.finish()
	var rt := LoadTimer.new()
	s = clampf(start_km * 1000.0, 0.0, world.length - 10.0)
	v = 0.0
	model = RidePhysics.Model.new()
	_waiting = true
	_started = false
	_hint_t = 4.5
	if not Devices.auto_ride:
		Devices.virtual_power = 0.0   # the keyboard rider starts every ride at rest
	if not world.journey.is_empty():
		jr = JourneyLib.new()        # a journey section: the next one is built in the background as the ride goes on
		jr.start(self)
	hud.set_journey(jr.overview if jr != null else null)
	_journey_done_now = false
	_journey_save(_resume.is_empty())   # a new ride counts once; carrying on after a crash (recovery RESUME) is the same ride
	SegLib.ensure_climb_segment(world)      # a top-100 climb: its START / SUMMIT segment
	_summit_t = -1.0
	_badge_ev = {}
	seg_tracker = SegLib.Tracker.new(world.dir, world.length, world.closed, s)
	seg_signs.build(world, seg_tracker.segs, lib, tex, keep_left)
	rt.mark("segment signs")
	climb_tracker = SegLib.Tracker.new(world.dir, world.length, world.closed, s, SegLib.CLIMB_FILE)
	var saved_climbs: Array = climb_tracker.segs
	climb_tracker.segs = SegLib.climbs_for(world, saved_climbs, seg_tracker.segs)
	# Saved climbs this ride does not time (a segment covers them now, or a rebuild moved them) are written
	# back with the rest: the first climb finished used to overwrite climb_bests.json without them.
	var used := {}
	for e in climb_tracker.segs:
		used[str(e.get("id", ""))] = true
	climb_tracker.keep = saved_climbs.filter(func(o): return not used.has(str(o.get("id", ""))))
	_descents.clear()
	trainer_mode = "SIM"
	erg_watts = snappedf(Settings.ftp * 0.75, 5.0)
	ride.reset()
	# The ghost riders this route's races need, made now (behind the loading screen).
	var field_max := 0
	for sg in seg_tracker.segs:
		field_max = maxi(field_max, SegLib.field_of(sg).size())
	rt.mark("climbs")
	if not is_velodrome and not args.has("no-oncoming") and oncoming == null:
		oncoming = Oncoming.new()
		add_child(oncoming)
	_make_ghosts(field_max)
	_hide_ghosts()
	if oncoming != null:
		oncoming.reset()
	rt.mark("ghosts")
	_race_hold = null
	lap = 0
	distance = 0.0
	ride_coins = RideCoins.new()
	checkpointed_coins = 0.0
	coin_route_finished = false
	coin_route_start = s
	coin_tier = 1
	_update_coin_hud()
	isolated_climb_end = float(wk.get("isolated_climb_end", -1.0))
	workout_def = wk
	workout = Workouts.Session.new(wk) if not wk.is_empty() and wk.has("steps") else null
	_wk_step_idx = -1
	_wk_done_notified = false
	_in_climb = null
	cam.mode = CameraRig.Mode.CHASE
	var cam_arg := str(args.get("camera", ""))
	if cam_arg.begins_with("custom:"):
		var parts := cam_arg.trim_prefix("custom:").split(",")
		cam.apply_custom_state({
			"dist": float(parts[0]) if parts.size() > 0 else 6.6,
			"height": float(parts[1]) if parts.size() > 1 else 2.0,
			"side": float(parts[2]) if parts.size() > 2 else 0.0,
			"yaw": float(parts[3]) if parts.size() > 3 else 0.0,
			"locked": (parts[4] == "1" or parts[4] == "true") if parts.size() > 4 else true,
		})
		cam.mode = CameraRig.Mode.CUSTOM
	elif cam_arg == "":
		var saved_cam: Dictionary = hud.computer.saved_camera_state() if hud != null and hud.computer != null else {}
		if not saved_cam.is_empty():
			cam.apply_custom_state(saved_cam)
	else:
		cam.custom_locked = false
		match cam_arg:
			"first": cam.mode = CameraRig.Mode.FIRST_PERSON
			"side": cam.mode = CameraRig.Mode.SIDE
			"drone": cam.mode = CameraRig.Mode.DRONE
	cam._inited = false
	if hud != null:
		hud.sync_camera_info(cam.get_custom_state(), false)
	menu.visible = false
	summary.visible = false
	hud.visible = false
	overlay.text = ""
	_place_rider(0.0)
	_load_t = 0.0
	# The intro (owner, 15 Nov 2026: "have start animation where the rider loads in first then it
	# says 'generating world' before showing the rendered view"): the rider materialises alone in the
	# holographic void (the reveal corridor shrunk to nothing), "GENERATING WORLD" counts up while the
	# tiles stream in, then the corridor grows out from the rider and the world builds itself round
	# them. The realistic style borrows the holo look for the intro only.
	_intro_k = 0.0
	_intro_reveal_t = -1.0
	_pending_max = 1
	_intro_holo = Settings.world_style != "holo"
	if _intro_holo:
		sky.set_style(true)
	rider.scale = Vector3.ONE * 0.01
	print("Start ride: " + rt.report() + " (%.1f s since launch)" % (Time.get_ticks_msec() / 1000.0))
	state = State.LOADING

## The lite build reports its frame rate, draw calls and triangles every 5 s to the log (on a Fire Stick:
## adb logcat -s godot), so the test build can be judged from the PC.
var _lite_t := 0.0
var _lite_frames := 0
func _lite_report(dt: float) -> void:
	if not Settings.lite:
		return
	_lite_t += dt
	_lite_frames += 1
	if _lite_t >= 5.0:
		print("LITE fps %.1f  draw calls %d  triangles %d  km %.2f  memory %d MB" % [_lite_frames / _lite_t,
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)), s / 1000.0,
			int(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0)])
		_lite_t = 0.0
		_lite_frames = 0

## The lite build draws street furniture, road props, crossings and signs only this near (m): the VR look
## shows the world just 64 m ahead anyway, and they cost a third of the draw calls.
const LITE_RANGE := 140.0
func _lite_ranges(n: Node, far: float) -> void:
	if n is GeometryInstance3D:
		var g := n as GeometryInstance3D
		if g.visibility_range_end <= 0.0 or g.visibility_range_end > far:
			g.visibility_range_end = far
			g.visibility_range_end_margin = 0.0
	for c in n.get_children():
		_lite_ranges(c, far)

func _begin_riding() -> void:
	if args.has("time-scale"):     # testing: --time-scale=N rides N times faster (long journeys in a short test)
		Engine.time_scale = float(args["time-scale"])
	if Settings.lite:
		for n in [furniture, road_props, xings, seg_signs]:
			if n != null:
				_lite_ranges(n, LITE_RANGE * (0.7 if Settings.lp("r") else 1.0))
	# testing: --hide=cover,scatter,terrain,road,water,furniture,road_props,xings,rider (what costs the frame)
	if args.has("debug-draw"):      # testing: --debug-draw=1 unshaded, 3 overdraw (Viewport.DebugDraw numbers)
		get_viewport().debug_draw = int(args["debug-draw"]) as Viewport.DebugDraw
	if args.has("hide"):
		var nodes := {"cover": cover, "scatter": scatter, "terrain": terrain, "road": road, "water": water,
			"furniture": furniture, "road_props": road_props, "xings": xings, "rider": rider}
		for nm in str(args["hide"]).split(","):
			if nodes.has(nm) and nodes[nm] != null:
				(nodes[nm] as Node3D).visible = false
	overlay.text = ""
	hud.visible = not args.has("no-hud")   # --no-hud: clean screenshots of the world
	hud.reset_stats()
	recorder.start()
	# Crash recovery (checkpoint.gd). Rides started from the command line for testing leave the
	# owner's checkpoint alone unless --checkpoints is given.
	_cp_on = not args.has("autostart") or args.has("checkpoints")
	_cp_t = 0.0
	_cp_saved = 0
	if not _resume.is_empty():
		_apply_resume()
	elif _cp_on:
		Checkpoint.clear()
	_ride_t = 0.0
	_pause_t = 0.0
	state = State.RIDE
	if workout != null:
		hud.activate_workout_view()
		var tw: float = float(workout.target_watts(Settings.ftp))
		var wname := str(workout_def.get("name", "Workout"))
		if tw >= 0.0:
			hud.toast("%s  ·  ERG %dW" % [wname, int(round(tw))], 5.0)
		else:
			hud.toast("%s  ·  FREE RIDE" % wname, 5.0)
	elif jr != null:      # a journey: its name and how far along it this ride starts (no section names: one road)
		hud.toast("%s  ·  %.1f of %.0f %s" % [str(jr.info.get("name", world.name)), HudKit.dist(jr.journey_d()),
			HudKit.dist(jr.total()), HudKit.dist_unit()], 5.0)
	else:
		hud.toast(world.name, 4.0)
	match str(args.get("hud-open", "")):   # testing
		"settings": hud.toggle_settings()
		"trainer": hud.toggle_trainer()
		"camera": hud.toggle_camera_panel()

func _process(dt: float) -> void:
	if jr != null:
		jr.poll()
	if state in [State.LOADING, State.RIDE, State.PAUSED, State.SUMMARY] or _warm > 0:
		_update_reveal()
	match state:
		State.MENU:
			if _warm > 0 and world != null:
				_menu_orbit += dt * 0.04
				var pose := world.pose_at(s)
				var p: Vector3 = pose["pos"]
				var target := p + Vector3(cos(_menu_orbit) * 60.0, 28.0, sin(_menu_orbit) * 60.0)
				var gy := world.height_at(target.x, target.z) + 15.0
				target.y = maxf(target.y, gy)
				if _warm >= 3:       # warm-up: the ride's own view and HUD (and the intro's effects), behind the loader
					cam.follow(world.ride_pose(s)["pos"], world.ride_pose(s)["forward"], world, maxf(dt, 0.016))
					ride.anchor = _rider_anchor()
					hud.update_ride(dt, ride)
				else:
					cam.look_at_from_position(target, p + Vector3.UP * 3.0, Vector3.UP)
				_stream_left = _stream(40.0)
			_menu_test_input(dt)
			if args.has("menu-shot") and _load_t > float(args.get("shot-after", "6")):
				_shot(args["menu-shot"])
			_load_t += dt
		State.LOADING:
			if _load_t == 0.0:
				print("Intro: first frame at %.1f s since launch (dt %.2f s)" % [Time.get_ticks_msec() / 1000.0, dt])
			_load_t += minf(dt, 0.25)      # a long first frame doesn't skip the rider's entrance
			if jr != null:
				jr.tick()                  # (a journey starting near a section's end: its next one starts building now)
			_place_rider(dt)
			terrain.near_r = INTRO_NEAR
			# Full speed until the corridor near the rider is in, then gently (the reveal stays smooth and the
			# rest of the view keeps streaming in behind it).
			_stream(40.0 if _intro_reveal_t < 0.0 else 6.0)
			var pending := _near_pending()       # only the corridor near the rider; the rest streams during the ride
			_pending_max = maxi(_pending_max, pending)
			if args.has("intro-shot"):   # testing: pictures of the intro (<prefix>_1/2/3.png)
				for k in [[0.6, "1"], [INTRO_RIDER + 0.6, "2"]]:
					if _load_t >= float(k[0]) and _load_t - dt < float(k[0]):
						_shot(str(args["intro-shot"]) + "_" + str(k[1]) + ".png", false)
				if _intro_reveal_t >= 0.0 and _intro_reveal_t < INTRO_REVEAL * 0.5 and _intro_reveal_t + dt >= INTRO_REVEAL * 0.5:
					_shot(str(args["intro-shot"]) + "_3.png", false)
			# 1. The rider loads in: grows from nothing with a little overshoot.
			var rk := clampf(_load_t / INTRO_RIDER, 0.0, 1.0)
			var c1 := 1.70158
			var eb := 1.0 + (c1 + 1.0) * pow(rk - 1.0, 3.0) + c1 * pow(rk - 1.0, 2.0)
			rider.scale = Vector3.ONE * maxf(0.01, eb)
			if _intro_reveal_t < 0.0:
				# 2. Generating the world (the tiles still to stream in, as a percentage).
				if _load_t > INTRO_RIDER + 0.2:
					var pct := int(100.0 * (1.0 - float(pending) / float(maxi(_pending_max, 1))))
					var dots := ".".repeat(1 + int(_load_t * 2.5) % 3)
					overlay.text = "GENERATING WORLD%s\n%d%%" % [dots, clampi(pct, 0, 100)]
				if (pending == 0 and _load_t > INTRO_RIDER + INTRO_HOLD) or _load_t > 25.0:
					_intro_reveal_t = 0.0
					print("Intro: corridor streamed after %.1f s (%d tiles within %.0f m were pending), %.1f s since launch" % [_load_t, _pending_max, INTRO_NEAR, Time.get_ticks_msec() / 1000.0])
			else:
				# 3. The world builds itself out from the rider.
				_intro_reveal_t += dt
				var f := clampf(_intro_reveal_t / INTRO_REVEAL, 0.0, 1.0)
				_intro_k = f * f * (3.0 - 2.0 * f)
				overlay.text = "GENERATING WORLD\n100%" if f < 0.35 else ""
				if f >= 1.0:
					_intro_k = 1.0
					rider.scale = Vector3.ONE
					if _intro_holo:
						_intro_holo = false
						sky.set_style(Settings.world_style == "holo")
					print("Riding at %.1f s since start-up" % (Time.get_ticks_msec() / 1000.0))
					_begin_riding()
		State.RIDE:
			_ride(dt)
			_test_clicks(dt)
			_lite_report(dt)
		State.PAUSED:
			_place_rider(0.0)
			_stream(4.0)
			# The HUD stays live while paused (buttons, camera changes); the ride's numbers don't move.
			ride.anchor = _rider_anchor()
			hud.update_ride(dt, ride)
			_test_clicks(dt)
			_pause_t += dt
			if args.has("screenshot") and (args.has("pause-at") or args.has("hud-click")) and _pause_t > float(args.get("pause-shot-after", "1.5")):
				_hud_check()
				_shot(args["screenshot"])

## Feed the corridor (route points around the rider) to every shader for the holo style.
## The holo (VR) world's glow is the HUD accent colour (owner, 21 Nov 2026: "vr colour matches accent
## colour"): the shader global reveal_color (grid, road edges, the materialising front), the scanning arch,
## the sparks and a hint in the void. Checked every frame; does the work only when the accent changes.
var _vr_hex := ""
func _apply_vr_colour() -> void:
	var hex := str(Settings.hud_accent)
	if hex == _vr_hex or reveal_fx == null or sky == null or sky.sky_mat == null:
		return                  # (unchanged, or still starting up: try again next frame)
	_vr_hex = hex
	var c := Color.html(hex) if Color.html_is_valid(hex) else Color(0.25, 0.85, 1.0)
	RenderingServer.global_shader_parameter_set("reveal_color", c)
	reveal_fx.set_colour(c)
	sky.vr_colour = c
	sky.set_holo_tint(c)
	_sky_time()

func _update_reveal() -> void:
	_apply_vr_colour()
	if world == null or reveal_img == null:
		return
	var holo := Settings.world_style == "holo" or _intro_holo
	var pose := world.pose_at(s)
	var behind := Settings.reveal_behind + 8.0
	var ahead := Settings.reveal_ahead + 8.0
	for i in 32:
		var ss := s - behind + (ahead + behind) * i / 31.0
		var q := ss
		if world.closed:
			q = fposmod(ss, world.length)
		var p: Vector3 = world.pose_at(q)["pos"]
		reveal_img.set_pixel(i, 0, Color(p.x, p.y, p.z, ss - s))
	reveal_tex.update(reveal_img)
	var rp: Vector3 = pose["pos"]
	RenderingServer.global_shader_parameter_set("reveal_center", Vector4(rp.x, rp.y, rp.z, 0.0))
	var k := _intro_k if state == State.LOADING else 1.0     # the intro grows the corridor from nothing
	RenderingServer.global_shader_parameter_set("reveal_params", Vector4((float(pose["half_width"]) + Settings.reveal_side) * k,
		Settings.reveal_ahead * k, Settings.reveal_behind * k, 1.0 if holo else 0.0))
	reveal_fx.update(world, s, holo, Settings.reveal_side * k, Settings.reveal_ahead * k,
		state == State.RIDE or state == State.PAUSED or (state == State.LOADING and _intro_reveal_t >= 0.0) or _warm == 4)

## Terrain chunks and scatter tiles (and their hedge jobs) still to come within INTRO_NEAR of the camera.
func _near_pending() -> int:
	if is_velodrome:
		return 0
	var cp := cam.global_position
	var ts := world.tile_size
	var n := terrain.pending_near
	var r := int(ceil(INTRO_NEAR / ts)) + 1
	var ci := int(floor(cp.x / ts))
	var cj := int(floor(cp.z / ts))
	for j in range(cj - r, cj + r + 1):
		for i in range(ci - r, ci + r + 1):
			var ij := Vector2i(i, j)
			if world.tile_exists(ij) and world.owns_tile(ij) and not scatter.tile_ready(ij) and Scatter._rect_dist(cp, Vector2(i * ts, j * ts), ts) < INTRO_NEAR:
				n += 1
	for jn in scatter.hedge_jobs:
		var ij2: Vector2i = jn[0].ij
		if Scatter._rect_dist(cp, Vector2(ij2.x * ts, ij2.y * ts), ts) < INTRO_NEAR:
			n += 1
	return n

func _stream(budget: float, riding := false) -> int:
	if is_velodrome:
		return 0
	var cp := cam.global_position
	var t0 := Time.get_ticks_usec()
	cover.update(s)
	var t1 := Time.get_ticks_usec()
	var a := terrain.update(cp, budget)
	var t2 := Time.get_ticks_usec()
	var b := scatter.update(cp, budget)
	if jr != null:
		jr.stream(cp, budget * 0.6)       # a journey: the next / previous section round the camera too
	if riding and a + b == 0 and not args.has("no-prefetch"):
		scatter.prefetch_route(cp, s, v, isolated_climb_end)
	var t3 := Time.get_ticks_usec()
	_fl["cover"] = (t1 - t0) / 1000.0
	_fl["terrain"] = (t2 - t1) / 1000.0
	_fl["scatter"] = (t3 - t2) / 1000.0
	_canopy_t += get_process_delta_time()
	if _canopy_t > 1.0:
		_canopy_t = 0.0
		terrain.set_canopy_for_distance(cp)
	return a + b

func _ride(dt: float) -> void:
	var fl_t0 := Time.get_ticks_usec()
	_ride_t += dt
	var power := Devices.power()
	var hr := Devices.heart_rate()
	var pose := world.pose_at(s)
	var grade: float = pose["grade"]
	var wk_info = null
	# Trainer control. A workout step with a target is always ERG. Otherwise it's the rider's choice
	# (HUD trainer button): SIM sends the gradient scaled by the difficulty, ERG holds erg_watts,
	# FREE sends a flat road.
	var target := -1.0
	var wk_active: bool = workout != null and not workout.finished()
	if wk_active:
		if _started:
			workout.elapsed += dt
		target = workout.target_watts(Settings.ftp)
		var cur_step: Dictionary = workout.current()
		wk_info = {"session": workout, "current": cur_step, "target": target}
		var step_i := int(cur_step.get("index", 0))
		if _wk_step_idx >= 0 and step_i != _wk_step_idx:
			var slbl := str(cur_step.get("label", "Interval"))
			var srem := float(cur_step.get("remaining", 0.0))
			if target >= 0.0:
				hud.toast("%s  ·  ERG %dW  ·  %s" % [slbl, int(round(target)), HudKit.time_text(srem)], 4.5)
			else:
				hud.toast("%s  ·  FREE  ·  %s" % [slbl, HudKit.time_text(srem)], 4.5)
		_wk_step_idx = step_i
		if is_velodrome and velodrome != null and velodrome.has_method("set_workout_display"):
			velodrome.call("set_workout_display", str(workout_def.get("name", "WORKOUT")),
				str(cur_step.get("label", "")), target, float(cur_step.get("remaining", 0.0)), power, true)
	elif workout != null and workout.finished() and not _wk_done_notified:
		_wk_done_notified = true
		hud.toast("Workout complete! Great effort.", 5.0)
		if is_velodrome and velodrome != null and velodrome.has_method("set_workout_display"):
			velodrome.call("set_workout_display", "", "", -1.0, 0.0, power, false)
	elif trainer_mode == "ERG":
		target = erg_watts
	if target >= 0.0:
		Devices.erg_target = target
		if Devices.trainer_controllable():
			Devices.send_erg(int(round(target)))
	else:
		Devices.erg_target = -1.0
		if Devices.trainer_controllable():
			Devices.road_grade = world.grade_at(s + 4.0)
			var sim_grade := (_grade_ahead() * Settings.trainer_difficulty if trainer_mode != "FREE" else 0.0) + gear_trim
			if _trainer_rate > 0.0:
				_trainer_grade = move_toward(_trainer_grade, sim_grade, _trainer_rate * dt)
			else:
				_trainer_grade = sim_grade
			Devices.send_grade(_trainer_grade, model.crr, model.cw())
	Devices.mock_grade = grade
	# Brakes on: the rider never sets off by himself (owner, Nov 2026). Standing still he stays put,
	# even facing downhill, until some power is recognised; once rolling, freewheeling is physics.
	if power >= START_WATTS:
		_waiting = false
		_started = true
	elif model.v <= 0.05:
		_waiting = true
	if not _started:
		_hint_t -= dt
		if _hint_t <= 0.0:
			_hint_t = 8.0
			hud.toast("Start pedalling to set off" if Devices.has_live_power() else "Start pedalling to set off (no power meter: set your power with the Trainer button)", 4.0)
	# Physics (Martin et al. 1998 power model; see ride_physics.gd).
	corner_limit = 100.0 if is_velodrome else RidePhysics.corner_speed(world, s, model.v)
	if power >= START_WATTS or grade < STOP_GRADE or not Settings.stop_brake:
		_idle_t = 0.0
	elif model.v > 0.05:
		_idle_t += dt
	var stop_brake := STOP_DECEL * clampf((_idle_t - STOP_AFTER) / STOP_RAMP, 0.0, 1.0)
	if args.has("power-off-at") and _ride_t > float(args["power-off-at"]):
		Devices.virtual_power = 0.0   # testing: stop pedalling at this ride time
	model.step(dt, {
		"brake": stop_brake,
		"power": power, "at_crank": Devices.power_at_crank(), "live_cadence": Devices.measured_cadence(),
		"grade": grade, "surface": int(pose["surface"]), "altitude": (pose["pos"] as Vector3).y,
		"corner_limit": corner_limit, "mass": Settings.rider_mass + Settings.bike_mass,
		"cda_hoods": Settings.cda, "crr_base": Settings.crr, "ftp": float(Settings.ftp),
	})
	if _waiting:
		model.v = 0.0
	v = model.v
	var cadence := model.cadence
	var next_s := s + v * dt
	if isolated_climb_end >= 0.0:
		next_s = minf(next_s, isolated_climb_end)
	if _started and not _waiting:
		ride_coins.record_motion(world, s, next_s, v, dt)
		_update_coin_hud()
	distance += next_s - s
	s = next_s
	if jr != null:
		jr.tick()            # a journey: the next section, the cut (s and world may change here)
	if s >= world.length and isolated_climb_end < 0.0:
		if world.closed:
			s -= world.length
			lap += 1
			coin_route_finished = coin_route_finished or ride_coins.eligible_distance >= world.length - 1.0
			var lap_lbl := "Lap %d complete" % lap
			if is_velodrome:
				lap_lbl = "Lap %d  ·  Lee Valley 250m" % lap if is_velodrome_indoor else "Lap %d  ·  500m Outdoor Track" % lap
			hud.toast(lap_lbl)
		else:
			s = world.length
			coin_route_finished = jr == null and coin_route_start < 1.0
			_finish()
			if args.has("finish-shot"):    # testing: a picture of the summary at the route's end, then quit
				_finish_shot()
			return
	if _started:   # the ride clock and the recording begin with the first pedal stroke
		recorder.tick(dt, world, s, v, power, cadence, hr, distance)
		_cp_t += dt
		if _cp_t >= Checkpoint.EVERY:
			_checkpoint()
	if args.has("crash-at") and _ride_t > float(args["crash-at"]):
		OS.kill(OS.get_process_id())   # testing: die on the spot, as a crash would
	_segments(dt, power)
	if _summit_t > 0.0:
		_summit_t -= dt
		if _summit_t <= 0.0:
			_finish()           # a climb ends at its summit (owner, 20 Nov 2026)
			return
	_race_hold_t = maxf(_race_hold_t - dt, 0.0)
	seg_signs.update(s, world.length, world.closed, Settings.world_style == "holo", Settings.reveal_ahead, Settings.reveal_behind)
	_place_rider(dt)
	if not is_velodrome:
		if oncoming != null and _started:
			oncoming.tick(world, s, keep_left, dt)
		xings.update(rider.global_position, world.pose_at(s)["flat_forward"], v, dt)
		if jr != null:
			jr.update_xings(rider.global_position, world.pose_at(s)["flat_forward"], v, dt)
		LiveSheep.rider_pos = rider.global_position
		LiveSheep.rider_speed = model.v
		if pigeons == null and not args.has("no-pigeons"):
			pigeons = Node3D.new()
			pigeons.set_script(preload("res://scripts/pigeons.gd"))
			add_child(pigeons)
			pigeons.call("setup", world)
		if pigeons != null:
			pigeons.call("update", s, rider.global_position, model.v, dt)
		if pheasants == null and not args.has("no-pheasants"):
			pheasants = Node3D.new()
			pheasants.set_script(preload("res://scripts/pheasants.gd"))
			add_child(pheasants)
			pheasants.call("setup", world)
		if pheasants != null:
			pheasants.call("update", s, rider.global_position, model.v, dt)
		if weather == null:
			weather = Node3D.new()
			weather.set_script(preload("res://scripts/weather.gd"))
			add_child(weather)
			weather.call("setup", world, _season, "clear" if Settings.low() else str(args.get("weather", Settings.weather)))
			_sky_time()
			print("Weather: " + str(weather.get("kind")))
			hud.toast("Weather: " + str((weather.get("NAMES") as Dictionary).get(weather.get("kind"), "")), 3.0)
		weather.call("update", cam.global_position, rider.global_position.y, dt)
	rider.animate({
		"cadence": cadence, "coasting": model.coasting, "speed": v,
		"curvature": 0.0 if is_velodrome else RidePhysics.curvature(world, s), "effort": power / maxf(float(Settings.ftp), 60.0),
		"stand": model.pos_target["stand"], "tuck": model.pos_target["tuck"],
		"drops": model.pos_target["drops"], "climb": model.pos_target["climb"],
	}, dt)
	_place_bike_lamps()
	_stream(3.0, true)
	_climb_messages(dt, power)
	if isolated_climb_end >= 0.0 and s >= isolated_climb_end:
		_finish()
		return
	# Everything the HUD shows goes through the RideState.
	ride.feed(dt, power, hr, cadence, float(Settings.ftp), Settings.rider_mass)
	ride.speed = v
	ride.distance = distance
	ride.started = _started
	ride.total_distance = world.length if jr == null else jr.total()
	ride.elevation_gain = recorder.ascent
	ride.elapsed_time = recorder.elapsed
	ride.gradient = grade
	ride.progress_dist = s if jr == null else jr.journey_d()
	ride.route_s = s
	ride.profile_off = ride.progress_dist - s
	ride.journey = jr != null
	ride.lap = lap
	ride.laps_shown = world.closed
	ride.leg = ("OUT" if s < world.turn_s else "BACK") if world.kind == "out_and_back" else ""
	ride.pos = rider.global_position
	ride.paused = false
	ride.route_name = world.name if jr == null else str(jr.info.get("name", world.name))
	ride.current_climb = _climb_card()
	ride.next = _next_info()
	ride.trainer = {"mode": "ERG" if target >= 0.0 else ("FREE" if trainer_mode == "FREE" else "SIM"),
		"difficulty": Settings.trainer_difficulty, "erg_watts": target if target >= 0.0 else erg_watts,
		"workout": wk_active and target >= 0.0}
	ride.sensors = Devices.sensors(model.gear_text())
	ride.workout = wk_info
	ride.anchor = _rider_anchor()
	hud.set_trainer_choice(trainer_mode, Settings.trainer_difficulty, erg_watts, wk_active and target >= 0.0)
	# what Up / Down would change now, for the trainer popover's own controls (NAN = not on offer)
	var wk_sets: bool = workout != null and not workout.finished() and Devices.erg_target >= 0.0
	hud.set_trainer_extras(
		gear_trim * 100.0 if (not wk_sets and trainer_mode != "ERG" and Devices.trainer_controllable()) else NAN,
		workout.intensity * 100.0 if wk_sets else NAN,
		Devices.virtual_power if Devices.virtual_rider() else NAN)
	hud.set_trainer_note(_hill_note(target >= 0.0))
	hud.night_now = sky.night_k > 0.5
	var fl_h := Time.get_ticks_usec()
	hud.update_ride(dt, ride)
	_fl["hud"] = (Time.get_ticks_usec() - fl_h) / 1000.0
	if args.has("frame-log"):
		var tot := (Time.get_ticks_usec() - fl_t0) / 1000.0
		var vrid := get_viewport().get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(vrid, true)
		_frame_log.append("%.3f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%d,%d,%.2f,%.2f,%.2f" % [_ride_t, s, dt * 1000.0, tot, _fl["cover"], _fl["terrain"],
			_fl["scatter"], _fl["hud"], int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
			RenderingServer.viewport_get_measured_render_time_cpu(vrid) + RenderingServer.get_frame_setup_time_cpu(),
			RenderingServer.viewport_get_measured_render_time_gpu(vrid), Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0])
		if _ride_t > float(args.get("frame-log-for", "60")) and not _frame_log.is_empty():
			var ff := FileAccess.open(str(args["frame-log"]), FileAccess.WRITE)
			ff.store_string("t,s,frame_ms,ride_ms,cover_ms,terrain_ms,scatter_ms,hud_ms,draw_calls,primitives,render_cpu_ms,gpu_ms,process_ms
" + "
".join(_frame_log) + "
")
			ff.close()
			_frame_log.clear()
			get_tree().quit()
	if args.has("pause-at") and state == State.RIDE and _ride_t > float(args["pause-at"]):
		_toggle_pause()
		return
	if workout != null and workout.finished() and not workout_def.get("_done", false):
		workout_def["_done"] = true
		hud.toast("Workout complete! Keep riding, or pause and choose End ride.", 6.0)
	if args.has("screenshot") and _ride_t > float(args.get("shot-after", "4")):
		_hud_check()
		_shot(args["screenshot"])
	if args.has("jtour"):
		_tour(dt)
	# --ride-log=<file.csv> (testing): one line per frame of where the rider and the camera are, to
	# check cornering without watching; --ride-quit=<s> ends the ride through the summary and quits.
	if args.has("ride-log"):
		var rp := rider.global_position
		var cp := cam.global_position
		_ride_log.append("%.3f,%.2f,%.3f,%.3f,%.5f,%.5f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.5f" % [_ride_t, s, model.v, corner_limit,
			_heading_prev, float(rider.get("_lean")), rp.x, rp.y, rp.z, cp.x, cp.y, cp.z, -cam.global_transform.basis.z.signed_angle_to(Vector3.FORWARD, Vector3.UP)])
	if args.has("ride-quit") and _ride_t > float(args["ride-quit"]):
		if args.has("ride-log"):
			var lf := FileAccess.open(str(args["ride-log"]), FileAccess.WRITE)
			if lf:
				lf.store_string("t,s,v,limit,heading,lean,rx,ry,rz,cx,cy,cz,cam_yaw
" + "
".join(_ride_log) + "
")
		_finish()
		print("RIDE_QUIT after %.0f s at %.2f km, summary shown: %s" % [_ride_t, s / 1000.0, summary.visible])
		if args.has("summary-shot"):   # testing: pictures of the summary before and after Save ride
			for _f in 4:
				await get_tree().process_frame
			_shot(str(args["summary-shot"]) + "_choice.png", false)
			_save_ride()
			for _f in 4:
				await get_tree().process_frame
			_shot(str(args["summary-shot"]) + "_saved.png", false)
		if intervals.busy:   # an automatic upload has started: wait for its answer
			await intervals.finished
		var up_l = summary.get("_up_label")
		print("RIDE_UPLOAD %s" % (str(up_l.text) if is_instance_valid(up_l) and up_l.visible else "(nothing shown)"))
		Devices.stop_bridge()
		get_tree().quit()
		return
	# --shots=<folder>: one screenshot per camera mode, then quit (for testing / previews).
	if args.has("shots"):
		var step := float(args.get("shot-after", "4"))
		var idx := int(_ride_t / step) - 1
		if idx >= 0 and idx != _shot_idx:
			_shot_idx = idx
			if idx < 4:
				_shot(args["shots"].path_join("cam_%d_%s.png" % [idx, CameraRig.MODE_NAMES[cam.mode].replace(" ", "_").to_lower()]), false)
				cam.cycle()
			else:
				get_tree().quit()
	# --gif-dir=<folder>: capture N consecutive gameplay frames at --gif-fps after --shot-after, then quit.
	if args.has("gif-dir"):
		var t0 := float(args.get("shot-after", "2.5"))
		var gfps := float(args.get("gif-fps", "10"))
		var gmax := int(args.get("gif-frames", "24"))
		if _ride_t >= t0:
			var gi := int(floor((_ride_t - t0) * gfps))
			if gi > _shot_idx:
				_shot_idx = gi
				if gi < gmax:
					DirAccess.make_dir_recursive_absolute(str(args["gif-dir"]))
					_shot(str(args["gif-dir"]).path_join("f_%03d.png" % gi), false)
				else:
					Devices.stop_bridge()
					get_tree().quit()

## Where the bike and rider are on screen, for the HUD's rider box: the box round them
## (left / right / top, canvas px) and wheel_y, the line where the wheels meet the road.
## Null in first person or when any of it is behind the camera.
func _rider_anchor():
	if not rider.visible:
		return null
	var xf := rider.global_transform
	var top := 1.62 * float(Settings.rider_height) / 178.0
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for x in [-0.28, 0.28]:
		for z in [Rider.FRONT.z - Rider.WHEEL_R, Rider.REAR.z + Rider.WHEEL_R]:
			for y in [0.0, top]:
				var p: Vector3 = xf * Vector3(x, y, z)
				if cam.is_position_behind(p):
					return null
				var q := cam.unproject_position(p)
				lo = lo.min(q)
				hi = hi.max(q)
	var rear := cam.unproject_position(xf * Vector3(0, 0, Rider.REAR.z))
	var front := cam.unproject_position(xf * Vector3(0, 0, Rider.FRONT.z))
	return {"left": lo.x, "right": hi.x, "top": lo.y, "wheel_y": maxf(rear.y, front.y)}

## Testing (--hud-check): print which HUD panels overlap or leave the safe area.
func _hud_check() -> void:
	if args.has("hud-check"):
		print("HUD_CHECK ", JSON.stringify(hud.layout_report()))
		print("HUD_STATE ", JSON.stringify({"elapsed": ride.elapsed_time, "trainer": ride.trainer, "mode": trainer_mode,
			"erg": erg_watts, "camera": CameraRig.MODE_NAMES[cam.mode], "paused": state == State.PAUSED,
			"power3s": ride.power3s, "zone": ride.zone, "climb": ride.current_climb, "sensors": ride.sensors,
			"s": s, "distance": ride.distance, "gradient": ride.gradient, "speed": ride.speed, "hr": ride.hr,
			"cadence": ride.cadence, "live_power": Devices.has_live_power(), "at_crank": Devices.power_at_crank(),
			"controllable": Devices.trainer_controllable(), "difficulty": Settings.trainer_difficulty,
			"waiting": _waiting, "started": _started}))

## Testing (--hud-click=a+b, --click-after=5): click HUD controls one after another, 0.6 s apart,
## through the normal input path.
func _test_clicks(dt: float) -> void:
	_clicks_clock += dt            # counts while paused too (pause-menu buttons)
	if _clicks.is_empty() or _clicks_clock < float(args.get("click-after", "5")):
		return
	_click_t -= dt
	if _click_t <= 0.0:
		_click_t = 0.6
		hud.test_click(str(_clicks.pop_front()))

## Testing (--menu-input=a+b+..., --click-after=4): mouse input on the menu, 0.5 s apart, in canvas
## coordinates (1920x1080): "x,y" left click, "m:x,y" move there, "w:x,y" / "wd:x,y" wheel up / down,
## "r:x,y" right click, "t:text" type text and press Enter into the focused control.
var _menu_inputs = null               # testing: the --menu-input steps still to do
var _menu_input_t := 0.0
func _menu_test_input(dt: float) -> void:
	if not args.has("menu-input") or _load_t < float(args.get("click-after", "4")):
		return
	if _menu_inputs == null:
		_menu_inputs = Array(str(args["menu-input"]).split("+"))
	_menu_input_t -= dt
	if (_menu_inputs as Array).is_empty() or _menu_input_t > 0.0:
		return
	_menu_input_t = 0.5
	var item := str((_menu_inputs as Array).pop_front())
	var kind := "c"
	if item.contains(":"):
		kind = item.get_slice(":", 0)
		item = item.get_slice(":", 1)
	if kind == "t":
		var f := get_viewport().gui_get_focus_owner()
		if f is LineEdit:
			(f as LineEdit).text = item
			(f as LineEdit).text_submitted.emit(item)
		print("MENU_INPUT type '%s' into %s" % [item, f])
		return
	var xy := item.split(",")
	var at := Vector2(float(xy[0]), float(xy[1]))
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	get_viewport().push_input(mv, true)
	if kind == "m":
		return
	var btn := {"c": MOUSE_BUTTON_LEFT, "r": MOUSE_BUTTON_RIGHT, "w": MOUSE_BUTTON_WHEEL_UP, "wd": MOUSE_BUTTON_WHEEL_DOWN}
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = btn.get(kind, MOUSE_BUTTON_LEFT)
		e.pressed = down
		e.position = at
		e.global_position = at
		get_viewport().push_input(e, true)
	print("MENU_INPUT %s at %s" % [kind, at])

# ---------------------------------------------------------------------- crash recovery
## Put where the ride has got to on disk (checkpoint.gd).
func _checkpoint() -> void:
	_save_progression(false)
	_cp_t = 0.0
	_journey_save()
	if not _cp_on or world == null:
		return
	Checkpoint.write({
		"version": 1, "saved_unix": Time.get_unix_time_from_system(),
		"world": _world_rel(), "world_name": world.name if jr == null else str(jr.info.get("name", world.name)),
		"s": s, "distance": distance, "lap": lap,
		"trainer_mode": trainer_mode, "erg_watts": erg_watts,
		"workout": str(workout_def.get("name", "")), "workout_elapsed": workout.elapsed if workout != null else 0.0,
		"start_unix": recorder.start_unix, "elapsed": recorder.elapsed, "ascent": recorder.ascent,
		"energy_j": recorder.energy_j,
	}, recorder.samples.slice(_cp_saved))
	_cp_saved = recorder.samples.size()

## The world's folder below the worlds folder: "demo-loop", or "coast-to-coast/s03" for a journey's section.
func _world_rel() -> String:
	var root := Settings.worlds_dir().simplify_path()
	var d := world.dir.simplify_path()
	if d.begins_with(root + "/"):
		return d.substr(root.length() + 1)
	return world.dir.get_file()

## A journey's progress (challenges.gd): where the rider is now, saved every 10 s, at the start and end of the ride and
## when the window closes. Returns true when this finishes the journey for the first time. Test rides from the command
## line (--autostart) leave the owner's progress alone unless --save-progress or --checkpoints is given.
func _journey_save(new_ride := false) -> bool:
	if jr == null or jr.cur == null:
		return false
	if args.has("autostart") and not (args.has("save-progress") or args.has("checkpoints")):
		return false
	var id := str(jr.info.get("id", ""))
	if id == "":
		return false
	var first: bool = ChallengeLib.set_progress(id, jr.journey_d(), jr.total(), new_ride)
	if first:
		_journey_done_now = true     # (a checkpoint can be the save that reaches the end: the summary still says so)
	return first

## A recorder holding the ride a checkpoint describes.
func _recorder_from(cp: Dictionary) -> void:
	recorder.start()
	recorder.samples = (cp.get("samples", []) as Array).duplicate()
	recorder.start_unix = float(cp.get("start_unix", recorder.start_unix))
	recorder.elapsed = float(cp.get("elapsed", 0.0))
	recorder.ascent = float(cp.get("ascent", 0.0))
	recorder.energy_j = float(cp.get("energy_j", 0.0))

## At start-up: a checkpoint still on disk means the last ride never ended properly.
func _offer_recovery() -> void:
	menu.recovery_choice.connect(_on_recovery_choice)
	intervals.finished.connect(func(_ok, msg): if _upload_from == "recovery": menu.recovery_message(msg))
	if args.has("autostart") and not args.has("checkpoints"):
		return   # a test ride from the command line: leave the owner's checkpoint for the next real start
	var cp := Checkpoint.read()
	if cp.is_empty():
		return
	var dir := Settings.worlds_dir().path_join(str(cp["world"]))
	if (cp["samples"] as Array).size() < Checkpoint.MIN_SAMPLES or not FileAccess.file_exists(dir.path_join("world.json")):
		Checkpoint.clear()   # too short to be worth it, or its route has gone
		return
	_recover_cp = cp
	if args.has("resume"):   # testing: take the Resume choice straight away
		_on_recovery_choice.call_deferred("resume")
		return
	var when := Time.get_datetime_string_from_unix_time(int(float(cp.get("saved_unix", 0.0)) + Time.get_time_zone_from_system()["bias"] * 60.0), true)
	menu.offer_recovery({"route": str(cp.get("world_name", cp["world"])), "distance": float(cp.get("distance", 0.0)),
		"time": float(cp.get("elapsed", 0.0)), "when": when.substr(0, 16)})

func _on_recovery_choice(what: String) -> void:
	var cp := _recover_cp
	_recover_cp = {}
	if cp.is_empty():
		return
	var dir := Settings.worlds_dir().path_join(str(cp["world"]))
	match what:
		"resume":
			var wk := {}
			for w in menu.workouts:
				if str(w.get("name", "")) == str(cp.get("workout", "")) and str(cp.get("workout", "")) != "":
					wk = w
			_resume = cp
			_cp_on = true
			_start_ride(dir, wk, float(cp["s"]) / 1000.0)
		"save":
			# Write what was recorded as a ride file, without riding on.
			_recorder_from(cp)
			var stamp := Time.get_datetime_string_from_unix_time(int(recorder.start_unix), true).replace(":", "-").replace(" ", "_")
			var path := Settings.rides_dir().path_join("%s_%s_recovered.tcx" % [stamp, str(cp["world"])])
			if recorder.write_tcx(path, str(cp.get("world_name", cp["world"])), float(cp.get("distance", 0.0))):
				Checkpoint.clear()
				menu.recovery_message("Saved: " + path)
				if Settings.intervals_auto and Settings.intervals_api_key != "" and recorder.elapsed >= AUTO_UPLOAD_MIN:
					_upload_from = "recovery"
					intervals.upload(path, "Veloscape: %s" % str(cp.get("world_name", cp["world"])), Settings.intervals_athlete_id, Settings.intervals_api_key)
			else:
				_recover_cp = cp
				menu.recovery_message("The ride file could not be written.")
		_:
			Checkpoint.clear()

## Resuming: the recorder, distance, lap, trainer mode and workout as they were. The rider stands
## where the ride stopped and the clock waits for the first pedal stroke, as at any start.
func _apply_resume() -> void:
	var cp := _resume
	_resume = {}
	_recorder_from(cp)
	_cp_saved = recorder.samples.size()   # they're in the samples file already
	distance = float(cp.get("distance", 0.0))
	lap = int(cp.get("lap", 0))
	trainer_mode = str(cp.get("trainer_mode", "SIM"))
	erg_watts = float(cp.get("erg_watts", erg_watts))
	if workout != null:
		workout.elapsed = float(cp.get("workout_elapsed", 0.0))
	hud.toast("Ride resumed at %.1f km" % (distance / 1000.0), 5.0)
	print("RIDE_RESUMED at s %.0f m, distance %.0f m, clock %.0f s, %d samples" % [s, distance, recorder.elapsed, recorder.samples.size()])

func _toggle_pause() -> void:
	if state == State.RIDE:
		state = State.PAUSED
	elif state == State.PAUSED:
		state = State.RIDE
	else:
		return
	_pause_t = 0.0
	ride.paused = state == State.PAUSED
	hud.set_paused(ride.paused)

## The menu's Devices page over the paused ride (owner, 15 Nov 2026: "allow access to devices from
## paused menu in ride"): scan, pick and connect sensors without ending the ride; BACK / Esc returns
## to the paused ride.
func _open_devices() -> void:
	if state == State.RIDE:
		_toggle_pause()
	if state != State.PAUSED:
		return
	hud.close_popovers()
	hud.visible = false
	menu.open_overlay("devices")

func _devices_closed() -> void:
	hud.visible = true
	hud.set_paused(state == State.PAUSED)

## Seasons (owner, 15 Nov 2026: "change in seasons mode"): the global `season` the vegetation kit's
## shader reads, 0 spring .. 3 winter. "auto" follows today's date (1 March = 0, 1 June = 1,
## 1 September = 2, 1 December = 3); a fixed choice sits in the middle of its season. --season=<name or
## number> overrides it for one run (testing); N in a ride steps a quarter season on.
const SEASON_MID := {"spring": 0.55, "summer": 1.5, "autumn": 2.45, "winter": 3.5}
var _season := 1.5

func _apply_season() -> void:
	var mode := str(args.get("season", Settings.season_mode))
	if Settings.low():
		mode = "summer"                 # low power mode: summer only (the shaders' other seasons are compiled out)
	if SEASON_MID.has(mode):
		_season = SEASON_MID[mode]
	elif mode.is_valid_float():
		_season = fposmod(float(mode), 4.0)
	else:
		var d := Time.get_date_dict_from_system()
		var doy := float(Time.get_unix_time_from_datetime_dict({"year": d["year"], "month": d["month"], "day": d["day"]})
			- Time.get_unix_time_from_datetime_dict({"year": d["year"], "month": 3, "day": 1})) / 86400.0
		_season = fposmod(doy / 91.3, 4.0)
	RenderingServer.global_shader_parameter_set("season", _season)
	if cover != null:
		cover.season = _season
	if jr != null:
		jr.set_season(_season)
	_season_reflections()
	_season_world()

## The rest of the world through the year (owner, 5 Dec 2026): the sun's path (SkyEnv) and things that are only there
## part of the year (group "hd_seasonal", meta "season_window" = Vector2(from, to) in season units, may wrap past 4:
## furniture.gd's bales).
func _season_world() -> void:
	SkyEnv.season = _season
	if weather != null:
		weather.call("set_season", _season)
	if sky != null and sky.sun != null:
		_sky_time()
	for n in get_tree().get_nodes_in_group("hd_seasonal"):
		var w: Vector2 = n.get_meta("season_window", Vector2(0.0, 4.0))
		n.visible = season_in(_season, w)

## Whether season s falls in the window w (from, to); a window may run past 4 into the next year.
static func season_in(s: float, w: Vector2) -> bool:
	var a := fposmod(w.x, 4.0)
	var b := fposmod(w.y, 4.0)
	s = fposmod(s, 4.0)
	return (s >= a and s < b) if a <= b else (s >= a or s < b)

## Winter's wet road (road.gdshader: wet from season 2.75 to 3.98) gets screen-space reflections on
## the quality presets that run SSAO.
func _season_reflections() -> void:
	if sky == null:
		return
	var sea := fposmod(_season, 4.0)
	sky.set_wet_reflections(sea > 2.8 and sea < 3.95 and bool(Settings.quality_preset().get("ssao", false)))

func _step_season() -> void:
	if Settings.low():
		return
	_season = fposmod(_season + 0.25, 4.0)
	RenderingServer.global_shader_parameter_set("season", _season)
	if cover != null:
		cover.season = _season
	if jr != null:
		jr.set_season(_season)
	_season_reflections()
	_season_world()
	var names := ["Spring", "Summer", "Autumn", "Winter"]
	hud.toast("Season: %s (%.2f)" % [names[int(_season)], _season], 1.5)

## END RIDE on the pause screen (owner, 21 Nov 2026: "no more pressing esc. have an end button"): to the
## summary, where the ride is saved or discarded.
func _end_ride() -> void:
	if state != State.RIDE and state != State.PAUSED:
		return
	hud.close_popovers()
	hud.set_paused(false)
	_finish()
	if args.has("end-shot"):     # testing: a picture of where END RIDE leads (the summary), then quit
		for _f in 6:
			await get_tree().process_frame
		print("END_RIDE summary shown: %s" % summary.visible)
		_shot(str(args["end-shot"]))

## The trainer popover's extra controls: what Up / Down do on a keyboard.
func _on_nudged(kind: String, value: float) -> void:
	match kind:
		"trim":
			gear_trim = clampf(value / 100.0, -0.04, 0.04)
		"intensity":
			if workout != null:
				workout.intensity = clampf(value / 100.0, 0.5, 1.5)
		"virtual":
			Devices.adjust_virtual(value - Devices.virtual_power)

## The in-ride settings box: night riding on / off (the L key), the next season (saved, unlike the N key).
func _on_view_action(what: String) -> void:
	if Settings.low():
		hud.toast("Low power mode: always a summer afternoon", 2.5)
		hud.night_now = false
		hud.sync_settings()
		return
	if what == "night":
		_toggle_night()
	elif what == "season":
		var order := ["auto", "spring", "summer", "autumn", "winter"]
		Settings.season_mode = order[(order.find(Settings.season_mode) + 1) % order.size()]
		Settings.save_settings()
		args.erase("season")
		_apply_season()
	hud.night_now = sky.night_k > 0.5
	hud.sync_settings()

## Night mode on / off (owner, 17 Nov 2026): 23:00, or back to the last daytime hour.
func _toggle_night() -> void:
	if Settings.low():
		return                         # low power mode: no night
	if sky.night_k > 0.5:
		Settings.time_of_day = _day_hours
	else:
		_day_hours = Settings.time_of_day
		Settings.time_of_day = 23.0
	Settings.save_settings()
	_sky_time()
	hud.toast("Night" if sky.night_k > 0.5 else "Day", 1.5)

## The HUD's trainer popover changed something.
func _on_trainer_changed(mode: String, difficulty: float, watts: float) -> void:
	trainer_mode = mode
	erg_watts = watts
	if absf(difficulty - Settings.trainer_difficulty) > 0.001:
		Settings.trainer_difficulty = difficulty
		Settings.save_settings()

## Bike lights at night: a front lamp on the bars (a spot down the road) and a red rear light under
## the saddle. Siblings of the rider (a Rider frees its children when it rebuilds), placed with it.
var bike_lamps: Node3D
var _day_hours := 13.0
var _bike_front: SpotLight3D
var _bike_rear_mat: StandardMaterial3D
var _bike_front_mat: StandardMaterial3D

func _place_bike_lamps() -> void:
	if rider == null:
		return
	if bike_lamps == null:
		bike_lamps = Node3D.new()
		bike_lamps.name = "bike_lamps"
		add_child(bike_lamps)
		_bike_front = SpotLight3D.new()
		_bike_front.light_color = Color(1.0, 0.97, 0.92)
		_bike_front.spot_range = 45.0
		_bike_front.spot_angle = 24.0
		_bike_front.spot_attenuation = 0.6
		_bike_front.light_energy = 9.0
		_bike_front.shadow_enabled = true
		_bike_front.position = Vector3(0, 1.0, -0.62)
		_bike_front.rotation = Vector3(deg_to_rad(-6.0), 0, 0)
		bike_lamps.add_child(_bike_front)
		_bike_front_mat = StandardMaterial3D.new()
		_bike_front_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_bike_front_mat.albedo_color = Color(1, 1, 0.95)
		_bike_front_mat.emission_enabled = true
		_bike_front_mat.emission = Color(1, 1, 0.95)
		_bike_front_mat.emission_energy_multiplier = 8.0
		var fm := MeshInstance3D.new()
		var fb := BoxMesh.new()
		fb.size = Vector3(0.05, 0.035, 0.02)
		fm.mesh = fb
		fm.material_override = _bike_front_mat
		fm.position = Vector3(0, 0.99, -0.61)
		bike_lamps.add_child(fm)
		_bike_rear_mat = StandardMaterial3D.new()
		_bike_rear_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_bike_rear_mat.albedo_color = Color(1.0, 0.12, 0.07)
		_bike_rear_mat.emission_enabled = true
		_bike_rear_mat.emission = Color(1.0, 0.09, 0.05)
		_bike_rear_mat.emission_energy_multiplier = 7.0
		var r_bezel_mat := StandardMaterial3D.new()
		r_bezel_mat.albedo_color = Color(0.10, 0.11, 0.14)
		r_bezel_mat.roughness = 0.5
		var r_bezel := MeshInstance3D.new()
		var rbm := CylinderMesh.new()
		rbm.top_radius = 0.032
		rbm.bottom_radius = 0.032
		rbm.height = 0.012
		rbm.radial_segments = 16
		r_bezel.mesh = rbm
		r_bezel.material_override = r_bezel_mat
		r_bezel.position = Vector3(0, 0.80, 0.324)
		r_bezel.rotation.x = PI * 0.5
		bike_lamps.add_child(r_bezel)
		var rm := MeshInstance3D.new()
		var rs := SphereMesh.new()
		rs.radius = 0.030
		rs.height = 0.060
		rs.radial_segments = 16
		rs.rings = 8
		rm.mesh = rs
		rm.scale = Vector3(1.0, 1.0, 0.45)
		rm.material_override = _bike_rear_mat
		rm.position = Vector3(0, 0.80, 0.332)
		bike_lamps.add_child(rm)
	bike_lamps.global_transform = rider.frame_world_transform()
	bike_lamps.visible = sky != null and sky.night_k > 0.2 and Settings.world_style != "holo"

## Time of day and cloud into the sky, then the ride's weather on top (its fog, mist, cloud).
func _sky_time() -> void:
	if sky == null:
		return
	if is_velodrome and is_velodrome_indoor:
		sky.night_k = 0.0
		RenderingServer.global_shader_parameter_set("night", 0.0)
		if sky.sun != null:
			sky.sun.light_color = Color(1.0, 0.97, 0.92)
			sky.sun.light_energy = 1.45
			sky.sun.look_at_from_position(Vector3.ZERO, Vector3(-0.22, -0.94, -0.26).normalized(), Vector3.FORWARD)
		if sky.env != null:
			sky.env.fog_enabled = false
			sky.env.volumetric_fog_enabled = false
			sky.env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			sky.env.ambient_light_color = Color(0.86, 0.85, 0.82)
			sky.env.ambient_light_energy = 0.62
			sky.env.tonemap_exposure = 1.18
			sky.env.glow_intensity = 0.55
			sky.env.glow_bloom = 0.06
		return
	if sky.env != null:
		sky.env.fog_enabled = true
	var cl: float = Settings.clouds
	if weather != null:
		cl = weather.call("clouds", cl)
	sky.set_time(Settings.day_hours(), cl)
	if weather != null:
		weather.call("apply_env", sky)
	if velodrome_outdoor != null and velodrome_outdoor.has_method("set_night"):
		velodrome_outdoor.call("set_night", sky.night_k)

func _end_weather() -> void:
	if weather != null:
		weather.call("clear_all")
		weather.queue_free()
		weather = null
		_sky_time()

## The rider's pixel sprite (sprite_rider.gd). Made once.
func _make_sprite() -> void:
	if sprite != null:
		return
	sprite = SpriteRider.new()
	add_child(sprite)
	# the scene's sun is the sprite's key light; the sprite reads its own test switches from args:
	# --bands=4|5|6, --sprite-dump=<dir>, --sprite-debug=<view>, --key-gain=N, --sprite-classic (the first sprite)
	sprite.setup(rider, cam, sky, args)

func _on_settings_changed() -> void:
	if sky == null:
		return
	_apply_upscale()
	if state != State.MENU:
		_apply_retro()
	sky.set_style(Settings.world_style == "holo")
	_sky_time()
	if sprite != null:
		_make_sprite()
	rider.refresh_look()
	for g in ghosts:
		(g as Rider).refresh_look()

## What the HUD's race card shows: the saved segment being raced, else the detected climb being
## timed, else the result of the race that just finished (for a few seconds), else (if the ride
## started part-way up a climb) that climb without a time. Null otherwise.
func _climb_card():
	if seg_tracker != null and seg_tracker.active >= 0:
		return _timed_card("segment", seg_tracker)
	if climb_tracker != null and climb_tracker.active >= 0:
		return _timed_card("climb", climb_tracker)
	if _race_hold != null:
		if _race_hold_t > 0.0:
			return _race_hold
		_race_hold = null
	var c = world.climb_at(s)
	if c == null:
		return null
	var length: float = float(c["end"]) - float(c["start"])
	return {"kind": "climb", "name": "%s climb" % c["category"], "remaining_dist": float(c["end"]) - s,
		"progress": clampf((s - float(c["start"])) / maxf(length, 1.0), 0.0, 1.0), "length": length,
		"avg_grade": float(c["avg_grade"]), "time": 0.0, "delta_vs_best": null, "timed": false}

func _timed_card(kind: String, tr) -> Dictionary:
	var sg: Dictionary = tr.current()
	var length: float = SegLib.length_of(sg)
	var d := clampf(float(tr.d), 0.0, length)
	var gain := world.elevation_at(float(sg["end"])) - world.elevation_at(float(sg["start"]))
	var st: Array = tr.standings()
	return {"kind": kind, "name": str(sg["name"]), "remaining_dist": length - d, "progress": d / maxf(length, 1.0),
		"length": length, "avg_grade": gain / maxf(length, 1.0), "time": float(tr.t),
		"delta_vs_best": tr.gap() if tr.has_pr() else null, "timed": true, "finished": false,
		"rows": _race_rows(tr.field, st, float(tr.t)), "position": _your_place(st), "field": st.size(),
		"start": float(sg["start"]), "end": float(sg["end"])}

## Rows for the race card, front of the road first: each ghost with its ride's date, its finishing
## time and how far you are behind (+) or ahead (-) of it, and you with your time so far.
## Empty when there are no past rides to race.
func _race_rows(field: Array, standings: Array, your_time: float) -> Array:
	var rows: Array = []
	if field.is_empty():
		return rows
	for k in standings.size():
		var gi := int(standings[k]["ghost"])
		if gi < 0:
			rows.append({"pos": k + 1, "you": true, "label": "You", "time": your_time, "gap": null})
		else:
			var past: Dictionary = field[gi]
			rows.append({"pos": k + 1, "you": false, "label": _ghost_name(field, gi), "time": float(past["time"]),
				"gap": float(standings[k]["gap"])})
	return rows

static func _your_place(standings: Array) -> int:
	for k in standings.size():
		if int(standings[k]["ghost"]) < 0:
			return k + 1
	return 1

## "Best · 12 Oct" for the fastest ride in the field, "3 Nov" for the others.
func _ghost_name(field: Array, i: int) -> String:
	return ("Best · " if i == 0 else "") + SegLib.ride_label(field[i])

## A segment or climb was finished: say how it went, and keep the final standings on the card.
## A top-100 climb's segment finished: the badge (first time) and the end of the ride a moment later.
func _maybe_summit(ev: Dictionary) -> void:
	var c: Dictionary = world.climb_info
	if c.is_empty() or absf(float(ev["start"]) - float(c.get("start_s", -1e9))) > 15.0:
		return
	var first := Badges.award(str(c.get("id", "")), str(c.get("name", "")), str(c.get("region", "")), float(ev["time"]))
	_badge_ev = {"name": str(c.get("name", "")), "region": str(c.get("region", "")), "first": first, "time": float(ev["time"])}
	hud.toast(("SUMMIT!  Badge earned: %s" if first else "SUMMIT!  %s") % str(c.get("name", "")), 6.0)
	_summit_t = 3.0

func _race_finished(kind: String, ev: Dictionary) -> void:
	var st: Array = ev["standings"]
	var field: Array = ev["field"]
	var place := _your_place(st)
	var length: float = float(ev["length"])
	var gain := world.elevation_at(float(ev["end"])) - world.elevation_at(float(ev["start"]))
	_race_hold = {"kind": kind, "name": str(ev["name"]), "remaining_dist": 0.0, "progress": 1.0, "length": length,
		"avg_grade": gain / maxf(length, 1.0), "time": float(ev["time"]),
		"delta_vs_best": float(ev["delta"]) if not ev["first"] else null, "timed": true, "finished": true,
		"rows": _race_rows(field, st, float(ev["time"])), "position": place, "field": st.size()}
	_race_hold_t = 8.0
	var tt := SegLib.fmt_time(float(ev["time"]))
	var where := ("  ·  %s of %d" % [SegLib.ordinal(place), st.size()]) if st.size() > 1 else ""
	if ev["first"]:
		hud.toast("%s: %s  ·  first time set" % [ev["name"], tt], 6.0)
	elif ev["pr"]:
		hud.toast("%s: %s%s  ·  new best, %.1f s faster" % [ev["name"], tt, where, -float(ev["delta"])], 6.0)
	else:
		hud.toast("%s: %s%s  ·  %.1f s off your best" % [ev["name"], tt, where, float(ev["delta"])], 6.0)

## What comes next, for the profile's header: the next summit (and the descent after it), else the
## end of the lap or the finish.
func _next_info() -> Dictionary:
	# On an out-and-back, the turning point comes first if there's no summit before it.
	var turn_ahead: bool = world.kind == "out_and_back" and s < world.turn_s
	for c in world.climbs:
		if float(c["end"]) > s:
			if turn_ahead and float(c["end"]) > world.turn_s:
				break
			return {"kind": "summit", "dist": float(c["end"]) - s, "descent": _descent_after(float(c["end"]))}
	if turn_ahead:
		return {"kind": "turn", "dist": world.turn_s - s, "descent": 0.0}
	if jr != null:      # a journey: its finish, not the end of the section being ridden
		return {"kind": "finish", "dist": maxf(0.0, jr.total() - jr.journey_d()), "descent": 0.0}
	return {"kind": "lap" if world.closed else "finish", "dist": world.length - s, "descent": 0.0}

## Length of the descent that follows a summit (0 if it drops less than 20 m): down to the lowest
## point reached before the road next rises 8 m.
func _descent_after(top_s: float) -> float:
	if _descents.has(top_s):
		return _descents[top_s]
	var top_e := world.elevation_at(top_s)
	var low_e := top_e
	var low_s := top_s
	var q := top_s + 20.0
	while q <= world.length:
		var e := world.elevation_at(q)
		if e < low_e:
			low_e = e
			low_s = q
		elif e - low_e > 8.0:
			break
		q += 20.0
	var out := low_s - top_s if top_e - low_e > 20.0 else 0.0
	_descents[top_s] = out
	return out

## Segment races: timing, the start and finish messages, and the ghosts. Crossing a segment's
## start gate sends off its field of past rides (SegLib.field_of); they replay beside you until
## each crosses the finish.
func _segments(dt: float, power: float) -> void:
	if seg_tracker == null:
		return
	var ev: Dictionary = seg_tracker.step(s, dt, power, v)
	match str(ev.get("type", "")):
		"start":
			var n := int(ev["field"])
			_make_ghosts(n)
			for i in n:
				(ghost_tags[i] as Label3D).text = _ghost_name(seg_tracker.field, i)
			var what := "setting your first time"
			if n == 1:
				what = "racing your best ride"
			elif n > 1:
				what = "racing %d of your past rides" % n
			hud.toast("Segment: %s  (%.2f km)  ·  %s" % [ev["name"], float(ev["length"]) / 1000.0, what], 4.0)
		"finish":
			_race_finished("segment", ev)
			_maybe_summit(ev)
	if seg_tracker.active < 0:
		_hide_ghosts()
	else:
		_place_ghosts(dt)

## Make sure there are n ghost riders, each with a name tag. Normally done at ride start; a race
## only needs more mid-ride if you finish the same segment again on a later lap.
func _make_ghosts(n: int) -> void:
	while ghosts.size() < mini(n, SegLib.FIELD):
		var g := Rider.new()
		g.ghost = true
		add_child(g)
		g.visible = false
		ghosts.append(g)
		# The tag is a sibling, not a child: the rider rebuilds itself (and frees its children)
		# when its look changes.
		var tag := Label3D.new()
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font = HudKit.bold()
		tag.font_size = 64
		tag.pixel_size = 0.0036
		tag.outline_size = 14
		tag.modulate = Color(0.8, 0.96, 1.0)
		tag.outline_modulate = Color(0.04, 0.06, 0.11, 0.9)
		tag.visible = false
		add_child(tag)
		ghost_tags.append(tag)

func _hide_ghosts() -> void:
	for g in ghosts:
		(g as Rider).visible = false
	for t in ghost_tags:
		(t as Label3D).visible = false

## Each ghost on the road where its ride was after the same time, on its own line (GHOST_LANES).
## A ghost disappears once it has crossed the finish.
func _place_ghosts(dt: float) -> void:
	var n: int = seg_tracker.field.size()
	var side := -1.0 if keep_left else 1.0
	for i in ghosts.size():
		var g: Rider = ghosts[i]
		var tag: Label3D = ghost_tags[i]
		var on: bool = i < n and not seg_tracker.ghost_done(i)
		g.visible = on
		tag.visible = on
		if not on:
			continue
		var gs: float = seg_tracker.ghost_s(i)
		var pose := world.pose_at(gs)
		var fwd: Vector3 = pose["forward"]
		var flat: Vector3 = pose["flat_forward"]
		var right := flat.cross(Vector3.UP)
		var hw: float = pose["half_width"]
		var off := clampf(hw * WorldData.LANE - float(GHOST_LANES[i]), -(hw - 0.35), hw - 0.35) * side
		var pos: Vector3 = pose["pos"] + right * off + Vector3(0, 0.03, 0)
		g.global_position = pos
		g.look_at(pos + fwd, Vector3.UP)
		var gv: float = seg_tracker.ghost_speed(i)
		g.animate({"cadence": 88.0 if gv > 0.5 else 0.0, "coasting": gv <= 0.5, "speed": gv,
			"curvature": RidePhysics.curvature(world, gs), "effort": 0.9,
			"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 1.0 if world.grade_at(gs) > 0.045 else 0.0}, dt)
		tag.global_position = pos + Vector3(0, 2.12 * float(Settings.rider_height) / 178.0, 0)

## Show / tune the "PS2" screen filter from Settings (--no-retro turns it off for a run).
const UPSCALE_SCALE := {"quality": 0.67, "balanced": 0.59, "performance": 0.5}

## FSR 2.2 upscaling (Settings.upscale; `--upscale=off|quality|balanced|performance` for one run).
## FSR 2 does its own temporal anti-aliasing, so MSAA is switched off while it is on; the texture
## mipmap bias follows the scale by itself (rendering/textures/default_filters/texture_mipmap_bias).
func _apply_upscale() -> void:
	if sky != null:
		sky.set_gi(str(args.get("gi", Settings.gi)) == "on")    # (global illumination: --gi=on|off for one run)
	if args.has("look"):
		return                      # a test look sets its own scaling
	var mode := str(args.get("upscale", "off"))    # HD-2D: hard pixels, so no temporal upscaling (FSR 2 would smear them)
	var vp := get_viewport()
	if Settings.lite:
		# the lite build draws the 3D at about render_lines lines whatever the screen (a 4K TV would be hopeless):
		# 720 on the Fire TV, up to 1440 in a browser on a PC. Measured against the window's own height (it used the
		# canvas's, always ~1080, so "720" was two thirds of any window and a 4K TV got 1440).
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		var lines := float(Settings.quality_preset().get("render_lines", 720.0))
		var h := float(get_window().size.y) if get_window() != null else float(vp.get_visible_rect().size.y)
		vp.scaling_3d_scale = clampf(lines / maxf(h, 1.0), 0.25, 1.0)
		vp.msaa_3d = Viewport.MSAA_DISABLED
		if Settings.lp("f"):
			# low power: cheaper texture filtering on slanted ground (the project's own is 16x; --lp-aniso=0..4 to try one)
			vp.anisotropic_filtering_level = clampi(int(args.get("lp-aniso", Settings.LOW_ANISO)), 0, 4) as Viewport.AnisotropicFiltering
		return
	if UPSCALE_SCALE.has(mode):
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		vp.scaling_3d_scale = float(UPSCALE_SCALE[mode])
		vp.msaa_3d = Viewport.MSAA_DISABLED
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 1.0
		vp.msaa_3d = int(ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 2)) as Viewport.MSAA   # the project's own (4x)

func _apply_retro() -> void:
	if retro == null:
		return
	retro.visible = Settings.retro_filter and not args.has("no-retro")
	var m := (retro.get_child(0) as ColorRect).material as ShaderMaterial
	m.set_shader_parameter("strength", clampf(float(Settings.retro_strength), 0.0, 1.0))
	m.set_shader_parameter("pix", float(args.get("pix", "540")))     # HD-2D: the uniform pixel grid (--pix=N lines, 0 off)
	m.set_shader_parameter("grain", 0.0)                          # (film grain scaled to the window made a faint grid)
	# HD-2D: darker corners, a warm picture. R1 review (29 Nov 2026): at 0.24 from the middle out the vignette
	# shaded each 64 px of wall by 4-8 levels, so every tile colour came out as two (15 colours where the tile has
	# 8: criterion 3). Now 0.10, only in the outer part (vignette_from 0.55): 1-2 levels over a house front.
	# --vignette=N to try another strength, --vignette=old the R1 one.
	var vig := str(args.get("vignette", "0.19"))
	m.set_shader_parameter("vignette", 0.24 if vig == "old" else float(vig))
	m.set_shader_parameter("vignette_from", 0.35 if vig == "old" else 0.55)
	m.set_shader_parameter("tint", Vector3(1.06, 1.0, 0.91))
	# Testing: an art-style look (sky_env.apply_look) for side-by-side pictures; not saved.
	if args.has("look") and sky != null:
		var lk: Dictionary = sky.apply_look(str(args["look"]))
		if not lk.is_empty():
			retro.visible = true
			for key in ["strength", "tint", "saturation", "contrast", "lift", "posterize", "paint_radius"]:
				m.set_shader_parameter(key, lk[key])
			get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			get_viewport().scaling_3d_scale = float(lk["scale"])

func _place_rider(dt: float) -> void:
	if world == null:
		return
	var fwd: Vector3
	var flat: Vector3
	var pos: Vector3
	if is_velodrome and velodrome != null:
		var vp: Dictionary = velodrome.rider_pose_at(s)
		fwd = vp["fwd"]
		flat = vp["flat"]
		var up: Vector3 = vp["up"]
		pos = (vp["pos"] as Vector3) + up * 0.02
		rider.global_position = pos
		rider.look_at(pos + fwd, up)
	else:
		# On the riding line (WorldData.prepare_line): inside the lane, straightening the road's small
		# wiggles; the physics and the lean read the same line's curvature.
		var pose := world.ride_pose(s)
		fwd = pose["forward"]
		flat = pose["flat_forward"]
		pos = pose["pos"] + Vector3(0, 0.03, 0)
		rider.global_position = pos
		rider.look_at(pos + fwd, Vector3.UP)
	_place_bike_lamps()
	var heading := atan2(flat.x, -flat.z)
	if dt > 0.0:
		var dh := wrapf(heading - _heading_prev, -PI, PI)
		_yaw_rate = lerpf(_yaw_rate, -dh / dt, 1.0 - exp(-3.0 * dt))
	_heading_prev = heading
	if state != State.MENU:
		cam.follow(pos, fwd, world, maxf(dt, 0.016))
	# Hide our own body in first person so it doesn't block the view.
	rider.visible = not (cam.mode == CameraRig.Mode.FIRST_PERSON and state in [State.RIDE, State.PAUSED, State.LOADING])
	# HD-2D tilt-shift: the sharp band sits at the rider's height on screen (off in first person). With the
	# pixel sprite it is set from the sprite's rectangle (spec A.8 / B.8): the middle on its centre, reaching
	# 0.02 of the screen below its bottom (so the tyres are never blurred) and 0.05 above the helmet (the first
	# look's margin over the head), at least the old 0.12. --tilt=N blur strength, --tilt-up=N above the band.
	if retro != null:
		var rm := (retro.get_child(0) as ColorRect).material as ShaderMaterial
		var vh := maxf(float(get_viewport().get_visible_rect().size.y), 1.0)
		var sy := cam.unproject_position(rider.global_position + Vector3.UP * 0.9).y / vh
		var band := 0.12
		var band_up := -1.0
		if sprite != null and sprite.has_method("figure_rect"):
			var fr: Vector2 = sprite.figure_rect()
			if fr.x > -0.5:
				sy = (fr.x + fr.y) * 0.5
				band = maxf(0.12, fr.y - sy + 0.02)
				band_up = maxf(0.12, sy - fr.x + 0.05)
		rm.set_shader_parameter("tilt_y", clampf(sy, 0.15, 0.9))
		rm.set_shader_parameter("tilt_band", band)
		rm.set_shader_parameter("tilt_band_up", band_up)
		# (R1 review: the default blurs by depth now, camera_rig.gd, and this screen-height blur is off;
		# --tilt-mode=screen = this one made gentle, 3.5 px and half as strong above the band; old = the R1 look)
		var screen_tilt := cam.tilt_mode != "depth" and cam.mode != CameraRig.Mode.FIRST_PERSON
		rm.set_shader_parameter("tilt_up_k", float(args.get("tilt-up", "0.5" if cam.tilt_mode == "screen" else "1.0")))
		rm.set_shader_parameter("tilt", cam.tilt_px if screen_tilt else 0.0)

## A journey crossed into its next section (journey.gd _switch): main's world and nodes are the new section's and
## the scene has moved by `shift` (so the section being ridden is at the origin). What follows the rider moves with it.
func _journey_switched(shift: Vector3) -> void:
	var t0 := Time.get_ticks_usec()
	cam.shift(shift)
	hud.journey_shift(shift)
	hud.set_world(world)
	var t1 := Time.get_ticks_usec()
	if pigeons != null:
		pigeons.queue_free()      # made again for the new section (next _ride frame)
		pigeons = null
	if pheasants != null:
		pheasants.queue_free()
		pheasants = null
	if weather != null and weather.has_method("shifted"):
		weather.call("shifted", shift)
	_hide_ghosts()
	if oncoming != null:
		oncoming.reset()
	_race_hold = null
	_in_climb = null
	_descents.clear()
	var t2 := Time.get_ticks_usec()
	# segments and climbs are kept per section (each section's own segments.json / climb_bests.json)
	seg_tracker = SegLib.Tracker.new(world.dir, world.length, world.closed, s)
	climb_tracker = SegLib.Tracker.new(world.dir, world.length, world.closed, s, SegLib.CLIMB_FILE)
	var saved_climbs: Array = climb_tracker.segs
	climb_tracker.segs = SegLib.climbs_for(world, saved_climbs, seg_tracker.segs)
	var used := {}
	for e in climb_tracker.segs:
		used[str(e.get("id", ""))] = true
	climb_tracker.keep = saved_climbs.filter(func(o): return not used.has(str(o.get("id", ""))))
	_update_reveal()          # the reveal's points were set at the top of this frame, in the old frame of reference
	print("Journey switch: camera + HUD %.1f ms, birds / weather / ghosts %.1f ms, segments + climbs %.1f ms" % [
		(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (Time.get_ticks_usec() - t2) / 1000.0])

## Climb start / summit messages, and the timing of each detected climb against your own best.
func _climb_messages(dt: float, power: float) -> void:
	var c = world.climb_at(s)
	if c != null and _in_climb == null:
		hud.toast("%s climb: %.1f km at %.1f%%  (+%d m)" % [c["category"], (c["end"] - c["start"]) / 1000.0, c["avg_grade"] * 100.0, int(c["gain"])], 5.0)
	elif c == null and _in_climb != null:
		hud.toast("Summit!", 3.0)
	_in_climb = c
	if climb_tracker == null:
		return
	var ev: Dictionary = climb_tracker.step(s, dt, power, v)
	if str(ev.get("type", "")) == "finish":
		_race_finished("climb", ev)

func _finish() -> void:
	if state == State.SUMMARY:
		return
	state = State.SUMMARY
	if oncoming != null:
		oncoming.reset()
	_hide_ghosts()
	if jr != null:
		_journey_save()
		if _journey_done_now:        # the journey's end, the first time: its badge on the summary
			_badge_ev = {"name": str(jr.info.get("name", "Journey")), "region": "journey", "first": true,
				"time": recorder.elapsed, "journey": true}
		jr.stop()                # the sections round the ridden one go (it stays behind the summary)
	Devices.erg_target = -1.0
	if Devices.trainer_controllable():
		Devices.send_grade(0.0, -1.0, -1.0, true)
	hud.visible = false
	# The rider chooses: Save ride or Discard (summary.gd). Nothing is written until then, except
	# that closing the window with an unsaved ride saves it (see _notification).
	_ride_file = ""
	var rname := world.name if jr == null else str(jr.info.get("name", world.name))
	_ride_title = "Veloscape: %s" % rname
	_ride_unsaved = recorder.samples.size() > 30
	_checkpoint()   # a crash on the summary, before Save ride, still has the whole ride
	_ride_stats = recorder.stats(Settings.ftp, distance)
	_ride_stats["base_coins"] = ride_coins.base_coins
	_ride_stats["climbing_coins"] = ride_coins.climbing_coins
	_save_progression(true)
	summary.show_stats(_ride_stats, rname, _ride_unsaved, workout_def.get("ramp_test", false))
	var hill := _hill_report()
	if hill != "":
		summary.show_note(hill)
	if not _badge_ev.is_empty():
		summary.show_badge(_badge_ev)
	summary.visible = true
	if args.has("ride-save"):   # testing: press Save ride
		_save_ride()

## The trainer popover's line while the bridge lifts small hills onto the trainer's own drag (bridge HillFill; owner,
## 9 Dec 2026, KICKR ROLLR: "Gradient below 5% still does nothing"). "" in ERG and when nothing is being lifted.
func _hill_note(erg: bool) -> String:
	var f: Dictionary = Devices.trainer_fill
	if erg or f.is_empty() or not bool(f.get("on", false)) or not Devices.trainer_controllable():
		return ""
	if bool(f.get("probing", false)):
		return "CHECKING THE TRAINER'S DRAG"
	var lift := float(f.get("lift", 0.0))
	if not bool(f.get("ready", false)) or lift < 0.002:
		return ""
	if float(f.get("kmh", 0.0)) > 10.0:
		_hill_seen = f.duplicate(true)
	return "FEEL GENTLE HILLS  +%.1f%%" % (lift * 100.0)

## The summary's line about it: what the trainer's own drag was and how much steeper every gradient was sent.
func _hill_report() -> String:
	var f := _hill_seen
	if f.is_empty():
		return ""
	var ref: Dictionary = f.get("ref", {})
	var w := float(f.get("floor_w", ref.get("w", 0.0)))
	var kmh := float(f.get("kmh", ref.get("kmh", 0.0)))
	if w <= 0.0 or kmh <= 0.0:
		return ""
	return "Trainer: with its brake off it still took about %d W at %d km/h, so gentle slopes were sent up to %.1f%% " \
		% [int(round(w / 5.0) * 5.0), int(round(kmh)), float(f.get("lift", 0.0)) * 100.0] \
		+ "steeper to sit on top of that (less on steep climbs). Settings > Trainer > Feel gentle hills."

## Testing (--finish-shot=<png>): the summary a ride reaching its end shows, then quit.
func _finish_shot() -> void:
	for _f in 6:
		await get_tree().process_frame
	_shot(str(args["finish-shot"]), false)
	print("FINISH_SHOT at %.2f km of the route, summary shown: %s" % [s / 1000.0, summary.visible])
	Devices.stop_bridge()
	get_tree().quit()

## Write the ride just finished (or still being ridden) to the rides folder as a TCX file.
func _write_ride() -> String:
	if world == null or recorder.samples.size() <= 30:
		return ""
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-").replace(" ", "_")
	var slug := str(world.manifest.get("slug", "ride")) if jr == null else str(jr.info.get("id", "journey"))
	var path := Settings.rides_dir().path_join("%s_%s.tcx" % [stamp, slug])
	return path if recorder.write_tcx(path, world.name if jr == null else str(jr.info.get("name", world.name)), distance) else ""

## (V-023) Put the saved file on the ride's Coffee Shop logbook entry (the last one, if it is this route's and has none),
## for its FILE button.
func _log_ride_file(path: String) -> void:
	var profile := ProgressionProfile.load_profile()
	var rides: Array = profile.get("rides", [])
	if rides.is_empty() or not rides[-1] is Dictionary:
		return
	var last: Dictionary = rides[-1]
	var age := Time.get_unix_time_from_system() - Time.get_unix_time_from_datetime_string(str(last.get("date", "")))
	if str(last.get("file", "")) != "" or str(last.get("name", "")) != world.name or age > 6.0 * 3600.0:
		return
	last["file"] = path
	ProgressionProfile.save_profile(profile)

## The summary's Save ride button: write the file, then send it to Intervals.icu if that's
## switched on (menu > Settings); otherwise the summary's own button does it.
func _save_ride() -> void:
	if not _ride_unsaved:
		return
	_ride_file = _write_ride()
	_ride_unsaved = _ride_file == ""
	if _ride_file != "":
		_log_ride_file(_ride_file)
	if _ride_file != "" and _cp_on:
		Checkpoint.clear()
	summary.set_saved(_ride_file)
	if _ride_file != "" and Settings.intervals_auto:
		if Settings.intervals_api_key == "":
			summary.set_upload("Automatic upload is on, but no Intervals.icu API key is saved (menu > Settings).", "fail")
		elif float(_ride_stats.get("time", 0.0)) < AUTO_UPLOAD_MIN:
			summary.set_upload("Under two minutes: not sent to Intervals.icu automatically.", "note")
		else:
			_upload_ride()

## Closing the window never loses a ride: one still being ridden, or finished but not yet saved or
## discarded, is written to the rides folder first.
func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST:
		return
	if state == State.RIDE or state == State.PAUSED:
		_journey_save()          # a journey: remember how far along it the rider got
	if state == State.RIDE or state == State.PAUSED or (state == State.SUMMARY and _ride_unsaved):
		var p := _write_ride()
		if p != "":
			print("Ride saved on closing: ", p)
			if _cp_on:
				Checkpoint.clear()   # closed properly and saved: nothing to recover
		_ride_unsaved = false

func _upload_ride() -> void:
	if _ride_file == "" or intervals.busy:
		return
	summary.set_upload("Uploading to Intervals.icu...", "busy")
	_upload_from = "ride"
	intervals.upload(_ride_file, _ride_title, Settings.intervals_athlete_id, Settings.intervals_api_key)

func _back_to_menu() -> void:
	_ride_unsaved = false   # saved, or the rider chose Discard
	if jr != null:
		jr.stop()
	if pigeons != null:
		pigeons.queue_free()       # its flocks would stay frozen on the road behind the menu
		pigeons = null
	if pheasants != null:
		pheasants.queue_free()
		pheasants = null
	_end_weather()
	LiveSheep.rider_speed = 0.0    # the menu's preview: nobody is riding, nothing bolts
	LiveSheep.rider_pos = Vector3(1e9, 0, 1e9)
	if _cp_on:
		Checkpoint.clear()
	summary.visible = false
	_set_menu_view(true)
	menu.visible = true
	menu.refresh_worlds()
	cam.mode = CameraRig.Mode.DRONE
	state = State.MENU

## Test hook: "<seconds>:<button>" items, buttons a b x y start back lb rb up down left right, or "shot"
## (picture <pad-shot>_<n>.png) / "quit". Each press is a real joypad event (device 0), released 0.1 s later.
const PAD_NAMES := {"a": JOY_BUTTON_A, "b": JOY_BUTTON_B, "x": JOY_BUTTON_X, "y": JOY_BUTTON_Y,
	"start": JOY_BUTTON_START, "back": JOY_BUTTON_BACK, "lb": JOY_BUTTON_LEFT_SHOULDER, "rb": JOY_BUTTON_RIGHT_SHOULDER,
	"up": JOY_BUTTON_DPAD_UP, "down": JOY_BUTTON_DPAD_DOWN, "left": JOY_BUTTON_DPAD_LEFT, "right": JOY_BUTTON_DPAD_RIGHT}
var _pad_shots := 0
func _pad_script(spec: String) -> void:
	for item in spec.split(","):
		var kv := item.split(":")
		if kv.size() < 2:
			continue
		var t := float(kv[0])
		var what := kv[1].strip_edges()
		get_tree().create_timer(t, true, false, true).timeout.connect(func(): _pad_do(what))

func _pad_do(what: String) -> void:
	if what == "shot":
		_pad_shots += 1
		_shot("%s_%02d.png" % [str(args.get("pad-shot", "pad")), _pad_shots], false)
		return
	if what == "quit":
		Devices.stop_bridge()
		get_tree().quit()
		return
	if not PAD_NAMES.has(what):
		return
	for down in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = 0
		e.button_index = PAD_NAMES[what]
		e.pressed = down
		e.pressure = 1.0 if down else 0.0
		Input.parse_input_event(e)
		if down:
			await get_tree().create_timer(0.1, true, false, true).timeout
	var fo := get_viewport().gui_get_focus_owner()
	print("PAD ", what, " focus=", fo, " ", str(fo.get("text")) + " in " + str(fo.get_parent().get_class() if fo.get_parent() else "") + " " + str(fo.get_global_rect()) if fo != null else "", " page=", menu._page if menu != null else "")

## The road's gradient for the trainer: its mean over the stretch the rider covers between TRAINER_LEAD -+ half of
## TRAINER_BLEND seconds from now at this speed (never nearer than the old 4 m ahead, so a rider at a standstill on a
## hill still feels it).
func _grade_ahead() -> float:
	if _trainer_lead <= 0.0:
		return world.grade_at(s + 4.0)
	var v := maxf(model.v, 0.0)
	var a := maxf(4.0, v * maxf(0.0, _trainer_lead - TRAINER_BLEND * 0.5))
	var b := maxf(a + 4.0, v * (_trainer_lead + TRAINER_BLEND * 0.5))
	var sum := 0.0
	for k in 9:
		sum += world.grade_at(s + lerpf(a, b, k / 8.0))
	return sum / 9.0

## Up / Down on a keyboard, the d-pad on a controller: whatever "a little more / less" means right now.
func _nudge(sign: float, big: bool) -> void:
	if workout != null and not workout.finished() and Devices.erg_target >= 0.0:
		workout.intensity = clampf(workout.intensity + 0.05 * sign * (5.0 if big else 1.0), 0.5, 1.5)
		hud.toast("Intensity %d%%" % roundi(workout.intensity * 100.0), 1.2)
	elif trainer_mode == "ERG":
		erg_watts = clampf(erg_watts + (25.0 if big else 5.0) * sign, 80.0, 400.0)
	elif Devices.has_zwift_click():
		var g := Devices.shift_virtual_gear(1 if sign > 0.0 else -1)
		gear_trim = clampf(float(g - 12) * 0.005, -0.055, 0.06)
	elif Devices.trainer_controllable():
		gear_trim = clampf(gear_trim + 0.005 * sign, -0.04, 0.04)
		hud.toast(("Resistance %+.1f%%" % (gear_trim * 100.0)) if absf(gear_trim) > 0.0001 else "Resistance: as the road", 1.2)
	else:
		Devices.adjust_virtual((50.0 if big else 10.0) * sign)

## Xbox / game controller in a ride (owner, 9 Dec 2026: "Xbox controller support to navigate without keyboard and
## mouse"). The menus need nothing here: Godot's ui_* actions already take the d-pad / left stick (move), A (choose)
## and B (back). In a ride: Start pause / resume, B close a panel or resume, X trainer panel, Y camera, View
## (back button) settings, RB map zoom, LB profile window, d-pad up / down = Up / Down (resistance, ERG watts...).
## With the pause menu or a popover open the d-pad / stick moves between its buttons only, A presses, left / right
## move a slider.
func _input(event: InputEvent) -> void:
	var is_pad := event is InputEventJoypadButton or event is InputEventJoypadMotion
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		HudKit.pad_used = true
		HudKit.show_focus = true
	elif event is InputEventKey and event.pressed:
		HudKit.show_focus = true
	elif event is InputEventMouseButton and event.pressed:
		HudKit.pad_used = false
		HudKit.show_focus = false
	if not is_pad or menu == null or state == State.BOOT:
		return
	if (args.has("shots") or args.has("menu-shot")) and not args.has("pad-script"):
		return
	if not (state == State.RIDE or state == State.PAUSED) or menu.visible:
		return                      # menus, summary, the Devices page over the ride: Godot's own focus
	var vp := get_viewport()
	for pair in [["ui_up", Vector2.UP], ["ui_down", Vector2.DOWN], ["ui_left", Vector2.LEFT], ["ui_right", Vector2.RIGHT]]:
		if not event.is_action_pressed(str(pair[0])):
			continue
		var dir: Vector2 = pair[1]
		var panel := hud.pad_panel()
		var f := vp.gui_get_focus_owner()
		if f is HudKit.Slide and dir.y == 0.0 and panel != null and panel.is_ancestor_of(f):
			return                  # the slider takes left / right itself
		if not hud.pad_nav(dir) and dir.y != 0.0 and state == State.RIDE:
			_nudge(-dir.y, false)
		vp.set_input_as_handled()
		return
	if not (event is InputEventJoypadButton and event.pressed):
		return
	match event.button_index:
		JOY_BUTTON_START:
			hud.close_popovers()
			_toggle_pause()
		JOY_BUTTON_B:
			if hud.close_popovers():
				pass
			elif state == State.PAUSED:
				_toggle_pause()
		JOY_BUTTON_A:
			if hud.pad_panel() != null:
				return              # Godot presses the focused button (ui_accept)
		JOY_BUTTON_X:
			hud.toggle_trainer()
		JOY_BUTTON_Y:
			hud.toast("Camera: " + cam.cycle(), 1.5)
			hud.sync_camera_info(cam.get_custom_state(), true)
		JOY_BUTTON_BACK:
			hud.toggle_settings()
		JOY_BUTTON_RIGHT_SHOULDER:
			hud.cycle_map_zoom()
		JOY_BUTTON_LEFT_SHOULDER:
			hud.profile.window_m = 0.0 if hud.profile.window_m > 0.0 else 5000.0
		_:
			return
	vp.set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if menu == null or state == State.BOOT:
		return                      # still starting up (the loader): nothing to steer yet
	if args.has("shots") or args.has("menu-shot"):
		return                      # a screenshot run: nothing the owner presses is for this window
	if event is InputEventMouseButton and event.pressed and state in [State.RIDE, State.PAUSED]:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			cam.zoom = clampf(cam.zoom * 0.9, 0.5, 3.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cam.zoom = clampf(cam.zoom * 1.1, 0.5, 3.0)
	if not (event is InputEventKey and event.pressed):
		return
	if menu.visible and menu.overlay:
		return                      # the Devices page is open over the ride: its keys are its own
	var k: int = event.keycode
	if state == State.PAUSED and k == KEY_D:
		_open_devices()
		return
	if state == State.RIDE or state == State.PAUSED:
		match k:
			KEY_UP, KEY_DOWN:
				_nudge(1.0 if k == KEY_UP else -1.0, event.shift_pressed)
			KEY_S:
				hud.toggle_settings()
			KEY_T:
				hud.toggle_trainer()
			KEY_M:
				hud.cycle_map_zoom()
			KEY_C:
				hud.toast("Camera: " + cam.cycle(), 1.5)
				hud.sync_camera_info(cam.get_custom_state(), true)
			KEY_P:
				hud.profile.window_m = 0.0 if hud.profile.window_m > 0.0 else 5000.0
			KEY_F:
				Settings.show_fps = not Settings.show_fps
			KEY_N:
				_step_season()
			KEY_L:
				_toggle_night()
			KEY_F12:
				_shot(Settings.rides_dir().path_join("screenshot_%d.png" % Time.get_unix_time_from_system()), false)
			KEY_SPACE:
				_toggle_pause()
			KEY_ESCAPE:
				if hud.close_popovers():
					pass                      # Esc first closes the settings / trainer popover
				elif state == State.RIDE:
					_toggle_pause()
				else:
					hud.set_paused(false)
					_finish()

## Testing (5 Dec 2026, junction tours): --jtour=<km,km,...> --jtour-dir=<folder> [--jtour-step=7]
## [--jtour-cams=chase,drone,side,top] (not --tour: that is the web route tour behind the loader): the rider is moved to each km in turn and one picture per camera is
## taken there after tour-step seconds (the first after shot-after), then the game quits. Files
## t<NNN>_<km>_<camera>.jpg (.png with --jtour-png). Saves one launch per place.
## 9 Dec 2026 (road-marking tours): camera "top" = a map view from --jtour-top=<m> (default 55) straight above, riding
## direction to the right, nearside kerb at the top; --jtour-back=<m> puts the rider that far BEFORE the place for
## the chase camera (so the junction is ahead in the picture); --jtour-file=<txt> reads the km list from a file
## (one per line or comma separated) instead of the command line.
var _tour_i := -1
var _tour_t := 0.0
var _tour_kms := PackedStringArray()
func _tour(dt: float) -> void:
	if _tour_kms.is_empty():
		var spec := str(args["jtour"])
		if args.has("jtour-file"):
			spec = FileAccess.get_file_as_string(str(args["jtour-file"])).replace("
", "").replace("
", ",")
		for part in spec.split(",", false):
			if part.strip_edges() != "":
				_tour_kms.append(part.strip_edges())
	var kms := _tour_kms
	var cams := str(args.get("jtour-cams", "chase")).split(",")
	var nc := cams.size()
	_tour_t += dt
	var wait := float(args.get("jtour-step", "7")) if _tour_i >= 0 else float(args.get("shot-after", "8"))
	if _tour_t < wait:
		return
	if _tour_i >= 0:
		var base := str(args.get("jtour-dir", ".")).path_join("t%03d_%s_%s" % [_tour_i / nc, kms[_tour_i / nc], cams[_tour_i % nc]])
		if args.has("jtour-png"):
			_shot(base + ".png", false)
		else:
			get_viewport().get_texture().get_image().save_jpg(base + ".jpg", 0.93)
			print("Saved screenshot ", base, ".jpg")
	_tour_i += 1
	_tour_t = 0.0
	if _tour_i >= kms.size() * nc:
		Devices.stop_bridge()
		get_tree().quit()
		return
	s = clampf(float(kms[_tour_i / nc]) * 1000.0, 0.0, world.length - 1.0)
	cam.top_h = 0.0
	cam.fixed_eye = Vector3.INF
	match cams[_tour_i % nc]:
		"drone": cam.mode = CameraRig.Mode.DRONE
		"side": cam.mode = CameraRig.Mode.SIDE
		"top":
			cam.mode = CameraRig.Mode.DRONE
			cam.top_h = float(args.get("jtour-top", "55"))
		"eye":
			# 10 Dec 2026 (pier pictures): a camera at --jtour-eye=x,y,z looking at --jtour-at=x,y,z (world metres); several
			# separated by "|", one per place in the km list
			var es := str(args.get("jtour-eye", "0,50,0")).split("|")
			var ats := str(args.get("jtour-at", "0,0,0")).split("|")
			var e := es[mini(_tour_i / nc, es.size() - 1)].split_floats(",")
			var a := ats[mini(_tour_i / nc, ats.size() - 1)].split_floats(",")
			cam.fixed_eye = Vector3(e[0], e[1], e[2])
			cam.fixed_at = Vector3(a[0], a[1], a[2])
		_:
			cam.mode = CameraRig.Mode.CHASE
			s = clampf(s - float(args.get("jtour-back", "0")), 0.0, world.length - 1.0)
	cam._inited = false

func _shot(path: String, quit := true) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("Saved screenshot ", path)
	if quit:
		Devices.stop_bridge()
		get_tree().quit()


func _on_camera_action(action: String, scale: float) -> void:
	if cam == null:
		return
	if action.begins_with("preset:"):
		var nm := cam.set_preset(action.trim_prefix("preset:"))
		hud.sync_camera_info(cam.get_custom_state(), true)
		hud.toast("Camera: " + nm, 1.4)
		return
	match action:
		"toggle_lock":
			var now_locked := not cam.custom_locked
			cam.set_custom_locked(now_locked)
			hud.sync_camera_info(cam.get_custom_state(), true)
			hud.toast("Camera LOCKED" if now_locked else "Camera unlocked", 1.6)
		"reset":
			cam.reset_custom()
			hud.sync_camera_info(cam.get_custom_state(), true)
			hud.toast("Camera reset to Chase", 1.5)
		_:
			if not cam.nudge_custom(action, scale):
				hud.toast("Camera locked — unlock to move", 1.4)
			else:
				hud.sync_camera_info(cam.get_custom_state(), true)
