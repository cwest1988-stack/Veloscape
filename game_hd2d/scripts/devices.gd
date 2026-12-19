extends Node
## Talks to the Python Bluetooth bridge over localhost UDP, launches it if needed,
## and provides a keyboard-driven virtual rider when no power source is connected.

signal scan_result(devices: Array)
signal log_message(msg: String)
## A button on a handlebar controller (Zwift Click, Play, Ride; bridge role "controller") went down or
## up. id: plus, minus, up, down, left, right, a, b, y, z, power_up.
signal controller_button(id: String, down: bool)
signal virtual_gear_changed(gear: int)

const VIRTUAL_GEAR_MIN := 1
const VIRTUAL_GEAR_MAX := 24

## What each controller button does: the key it presses, so it works wherever that key does (ride,
## pause screen, menus). + / - = Up / Down: ERG target, workout intensity, or the resistance trim in
## SIM / FREE mode (main.gd); A = Enter, B = Esc, Y = camera, Z = trainer panel, power-up = pause.
const CONTROLLER_KEYS := {"plus": KEY_UP, "minus": KEY_DOWN, "up": KEY_UP, "down": KEY_DOWN, "left": KEY_LEFT,
	"right": KEY_RIGHT, "a": KEY_ENTER, "b": KEY_ESCAPE, "y": KEY_C, "z": KEY_T, "power_up": KEY_SPACE}

var udp := PacketPeerUDP.new()
var bound := false
var bridge_alive := false
var last_packet_ms := 0
var bridge_pid := -1
var bridge_started_ms := 0
var status := {}          # role -> {name, address, state, control}
## The bridge lifting small hills onto the trainer's own drag (bridge HillFill.status): {on, ready, probing, probes,
## readings, lift (fraction), kmh, floor_w, ref {kmh, w, lift}, trainer_kg}; {} = no trainer / an older bridge.
var trainer_fill := {}
var simulate_bridge := false

# Live values from the bridge.
var live_power := 0.0
var live_cadence := 0.0
var live_hr := 0.0
var live_speed := 0.0

# Virtual rider (keyboard).
var virtual_power := 0.0     # the keyboard rider is at rest until you press Up (owner, Nov 2026: no self-riding)
var auto_ride := false       # testing only (--autostart / --power): the keyboard rider rides by itself
var virtual_cadence := 0.0
var force_virtual := false
var virtual_gear := 12       # Zwift Hub + Zwift Click 24-speed virtual gear (1..24)
var _mock_zwift_gear := false
var _seen_live := false      # a trainer or power meter has been connected this session
var erg_target := -1.0       # when >= 0 the virtual rider follows it

# Mock ride (--mock-ride): a simulated rider and sensors, so the HUD can be run and checked without
# a trainer. It answers the same calls as the Bluetooth bridge and the keyboard rider.
var mock := false
var mock_grade := 0.0        # the gradient being ridden (fraction); main.gd sets it every ride frame
var _mock_t := 0
var _mock_acc := 0.0
var _mock_power := 0.0
var _mock_hr := 92.0
var _mock_cad := 80.0
var _mock_until := {}        # sensor name -> the second it comes back
var _mock_status := {"Smart trainer": "connected", "HR strap": "connected", "Cadence sensor": "connected"}

var _ping_t := 0.0
## The road's own gradient at the rider (before difficulty and easing), set by main each ride frame: only
## for the bridge's trainer log (road_grade_pct), so a ride's log shows the road beside what the trainer got.
var road_grade := 0.0
var _last_grade_sent := -999.0
var _last_crr_sent := -1.0
var _last_cw_sent := -1.0
var _last_grade_ms := 0
var _last_erg_sent := -1
var _last_erg_ms := 0
var _web_bt: JavaScriptObject = null   # web build: window.VBT (Web Bluetooth), else null

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mock-zwift-gear="):
			_mock_zwift_gear = true
			virtual_gear = clampi(int(a.trim_prefix("--mock-zwift-gear=")), VIRTUAL_GEAR_MIN, VIRTUAL_GEAR_MAX)
	if OS.has_feature("web"):
		# Web build: no UDP and no bridge program. The page's Web Bluetooth module (tools/web/veloscape_bt.js,
		# window.VBT) speaks the bridge's messages instead: _send hands it commands, _process takes its replies.
		_web_bt = JavaScriptBridge.get_interface("VBT")
		if _web_bt != null and not OS.get_cmdline_user_args().has("--no-bridge"):
			_send({"cmd": "hello"})
		else:
			_web_bt = null
		return
	if OS.get_cmdline_user_args().has("--no-bridge"):
		return
	var err := udp.bind(Settings.game_port, "127.0.0.1")
	bound = err == OK
	if not bound:
		push_warning("Could not bind UDP port %d" % Settings.game_port)
	udp.set_dest_address("127.0.0.1", Settings.bridge_port)
	_send({"cmd": "hello"})
	if Settings.start_bridge and not OS.has_feature("web"):
		get_tree().create_timer(1.2).timeout.connect(_maybe_launch_bridge)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		stop_bridge()

func stop_bridge() -> void:
	if bridge_pid > 0 and OS.is_process_running(bridge_pid):
		OS.kill(bridge_pid)
	bridge_pid = -1

func _maybe_launch_bridge() -> void:
	if bridge_alive or bridge_pid > 0:
		return
	var script := Settings.data_root().path_join("bridge/veloscape_bridge.py")
	if not FileAccess.file_exists(script):
		log_message.emit("Bluetooth bridge script not found - keyboard rider only")
		return
	for py in Settings.python_candidates():
		if py.is_absolute_path() and not FileAccess.file_exists(py):
			continue
		var args := [script, "--port", str(Settings.bridge_port), "--game-port", str(Settings.game_port)]
		if simulate_bridge:
			args.append("--simulate")
		var pid := OS.create_process(py, args)
		if pid > 0:
			bridge_pid = pid
			bridge_started_ms = Time.get_ticks_msec()
			log_message.emit("Started Bluetooth bridge (%s)" % py)
			get_tree().create_timer(2.0).timeout.connect(func(): _send({"cmd": "hello"}))
			return
	log_message.emit("Could not start Python for the Bluetooth bridge - see README")

func _send(obj: Dictionary) -> void:
	if _web_bt != null:
		_web_bt.cmd(JSON.stringify(obj))
		return
	if bound:
		udp.put_packet(JSON.stringify(obj).to_utf8_buffer())

func _process(dt: float) -> void:
	while bound and udp.get_available_packet_count() > 0:
		var pkt := udp.get_packet().get_string_from_utf8()
		_on_bridge_msg(JSON.parse_string(pkt))
	if _web_bt != null:
		var batch := str(_web_bt.take())
		if batch != "":
			var arr = JSON.parse_string(batch)
			if typeof(arr) == TYPE_ARRAY:
				for m in arr:
					_on_bridge_msg(m)
	_after_msgs(dt)

## One message from the bridge (or the web build's Web Bluetooth module).
func _on_bridge_msg(msg) -> void:
	if typeof(msg) != TYPE_DICTIONARY:
		return
	last_packet_ms = Time.get_ticks_msec()
	bridge_alive = true
	match msg.get("type", ""):
		"data":
			live_power = float(msg.get("power", 0))
			live_cadence = float(msg.get("cadence", 0))
			live_hr = float(msg.get("hr", 0))
			live_speed = float(msg.get("speed", 0))
			if msg.has("gear"):
				var g := clampi(int(msg["gear"]), VIRTUAL_GEAR_MIN, VIRTUAL_GEAR_MAX)
				if g != virtual_gear:
					virtual_gear = g
					virtual_gear_changed.emit(virtual_gear)
		"status":
			status = msg.get("devices", {})
			trainer_fill = msg.get("fill", {})
		"scan":
			scan_result.emit(msg.get("devices", []))
		"log":
			log_message.emit(str(msg.get("msg", "")))
		"button":
			_controller_button(str(msg.get("id", "")), bool(msg.get("down", false)))

func _after_msgs(dt: float) -> void:
	if bridge_alive and Time.get_ticks_msec() - last_packet_ms > 5000:
		bridge_alive = false
		status = {}
		trainer_fill = {}
	_ping_t += dt
	if _ping_t > 2.0:
		_ping_t = 0.0
		_send({"cmd": "ping"})
	if mock:
		_mock_acc += dt
		if _mock_acc >= 1.0:
			_mock_acc -= 1.0
			_mock_tick()
	# Virtual rider.
	# The keyboard rider follows an ERG target only once it is pedalling (you pressed Up) or in a
	# test run; a target never sets a resting rider off.
	if erg_target >= 0.0 and (auto_ride or virtual_power >= 5.0):
		virtual_power = lerpf(virtual_power, erg_target, 1.0 - exp(-2.5 * dt))
	virtual_cadence = 0.0 if virtual_power < 5 else clampf(78.0 + virtual_power * 0.04 + sin(Time.get_ticks_msec() / 3100.0) * 3.0, 0, 115)

## Once a second: power follows the gradient (or the ERG target) with some wobble, heart rate and
## cadence trail behind it, and now and then a sensor goes weak or drops out for a few seconds.
func _mock_tick() -> void:
	_mock_t += 1
	var f := float(Settings.ftp)
	var g := mock_grade * 100.0
	var target := f * 0.66
	if erg_target >= 0.0:
		target = erg_target
	elif g > 1.0:
		target = f * (0.70 + 0.045 * g * (0.6 + 0.8 * Settings.trainer_difficulty))
	elif g < -2.5:
		target = f * 0.28
	target = minf(target, f * 1.2) * (1.0 + 0.06 * sin(_mock_t / 23.0) + 0.035 * sin(_mock_t / 6.3))
	_mock_power = maxf(0.0, target * (1.0 + (randf() - 0.5) * 0.08))
	_mock_roll("HR strap", 1.0 / 40.0, "weak", 5, 10)
	_mock_roll("Cadence sensor", 1.0 / 110.0, "disconnected", 3, 6)
	_mock_roll("Smart trainer", 1.0 / 160.0, "weak", 3, 6)
	var hr_t := 60.0 + 118.0 * minf(1.0, _mock_power / (f * 1.15))
	_mock_hr += (hr_t - _mock_hr) * 0.07 + (randf() - 0.5) * 0.8
	var cad_t := 64.0 if g < -3.5 else 91.0 - maxf(0.0, g) * 2.3
	_mock_cad += (cad_t - _mock_cad) * 0.35 + (randf() - 0.5) * 3.0

func _mock_roll(sensor: String, chance: float, bad: String, lo: int, hi: int) -> void:
	var until := int(_mock_until.get(sensor, 0))
	if until > 0 and _mock_t >= until:
		_mock_status[sensor] = "connected"
		_mock_until[sensor] = 0
	elif until == 0 and _mock_t > 8 and randf() < chance:
		_mock_status[sensor] = bad
		_mock_until[sensor] = _mock_t + lo + randi() % (hi - lo)

## One line per sensor for the HUD's trainer panel:
## [{name, status: "connected"|"weak"|"disconnected"|"off", detail}]. "weak" also covers a device
## that is still connecting, "off" means nothing is set up for that job (detail says what is used
## instead). `gear` is the keyboard rider's virtual gear, shown when cadence isn't measured.
func sensors(gear := "") -> Array:
	var rows: Array = []
	if mock:
		for n in ["Smart trainer", "HR strap", "Cadence sensor"]:
			rows.append({"name": n, "status": _mock_status[n], "detail": ""})
		return rows
	var role := ""
	if bridge_alive:
		role = "trainer" if status.has("trainer") else ("power" if status.has("power") else "")
	# A trainer with a separate power meter (which also gives the cadence): the meter gets the third
	# line in place of the cadence sensor.
	var both: bool = bridge_alive and status.has("trainer") and status.has("power")
	if role != "":
		rows.append(_sensor_row("Smart trainer" if role == "trainer" else "Power meter", role))
	else:
		rows.append({"name": "Smart trainer", "status": "off", "detail": "Manual %d W" % int(virtual_power)})
	if both:
		rows.append(_sensor_row("Power meter", "power"))
	if bridge_alive and status.has("hr"):
		rows.append(_sensor_row("HR strap", "hr"))
	elif has_live_hr():
		rows.append({"name": "HR strap", "status": "connected", "detail": ""})
	else:
		rows.append({"name": "HR strap", "status": "off", "detail": "Not paired"})
	if both:
		return rows
	if measured_cadence() >= 0.0:
		rows.append({"name": "Cadence sensor", "status": "connected", "detail": ""})
	else:
		rows.append({"name": "Cadence sensor", "status": "off", "detail": ("Virtual gear " + gear) if gear != "" else "Virtual gears"})
	return rows

func _sensor_row(label: String, role: String) -> Dictionary:
	var st := str(status[role].get("state", ""))
	if st == "connected":
		if role == "trainer" and not status[role].get("control", false):
			return {"name": label, "status": "weak", "detail": "No resistance control"}
		return {"name": label, "status": "connected", "detail": ""}
	if st == "connecting":
		return {"name": label, "status": "weak", "detail": "Connecting"}
	return {"name": label, "status": "disconnected", "detail": ""}

## True when a real power source is connected through the bridge.
func has_live_power() -> bool:
	if mock:
		return true
	if force_virtual or not bridge_alive:
		return false
	var set_up := false
	for role in ["trainer", "power"]:
		if status.has(role):
			set_up = true
			if status[role].get("state", "") == "connected":
				_seen_live = true
				return true
	# A sensor that was working and has dropped out reads 0 W until it is back. The keyboard rider
	# (0 W until you press Up) only stands in while nothing has connected at all this session.
	return set_up and _seen_live

func has_live_hr() -> bool:
	if mock:
		return _mock_status["HR strap"] != "disconnected"
	return bridge_alive and live_hr > 0

func power() -> float:
	if mock:
		return _mock_power
	return live_power if has_live_power() else maxf(virtual_power, 0.0)

func cadence() -> float:
	return live_cadence if has_live_power() else virtual_cadence

## Measured cadence for the ride model, or -1 when there is none (keyboard rider, or a trainer /
## power meter that reports power without cadence): the model then uses its virtual gears.
func measured_cadence() -> float:
	if mock:
		return _mock_cad if _mock_status["Cadence sensor"] != "disconnected" else -1.0
	if not has_live_power():
		return -1.0
	if live_cadence <= 0.0 and live_power > 25.0:
		return -1.0
	return live_cadence

## True when power is measured before the chain (crank/pedal power meter, or the keyboard rider),
## false for direct-drive trainers, which measure after it.
func power_at_crank() -> bool:
	if mock:
		return false
	if not has_live_power():
		return true
	return status.has("power") and status["power"].get("state", "") == "connected"

func heart_rate() -> float:
	if mock:
		return _mock_hr if has_live_hr() else 0.0
	if has_live_hr():
		return live_hr
	return 0.0

func trainer_controllable() -> bool:
	return status.has("trainer") and status["trainer"].get("control", false) and status["trainer"].get("state", "") == "connected"

## True ONLY when connected to a Zwift Click controller (Click v1 or Click v2 pods, including "Zwift SF2"),
## or when --mock-zwift-gear=N is passed for testing.
func has_zwift_click() -> bool:
	if _mock_zwift_gear:
		return true
	if not bridge_alive:
		return false
	for role in ["controller", "controller2"]:
		if status.has(role) and str(status[role].get("state", "")) == "connected":
			var c_name := str(status[role].get("name", "")).to_lower()
			if c_name.contains("click") or c_name.contains("sf2"):
				return true
	return false

func shift_virtual_gear(delta: int) -> int:
	var next := clampi(virtual_gear + delta, VIRTUAL_GEAR_MIN, VIRTUAL_GEAR_MAX)
	virtual_gear = next
	virtual_gear_changed.emit(virtual_gear)
	return virtual_gear

func _controller_button(id: String, down: bool) -> void:
	controller_button.emit(id, down)
	if not CONTROLLER_KEYS.has(id):
		return
	var ev := InputEventKey.new()
	ev.keycode = CONTROLLER_KEYS[id]
	ev.physical_keycode = CONTROLLER_KEYS[id]
	ev.pressed = down
	Input.parse_input_event(ev)

## Nothing measures the power: the rider sets it by hand (the trainer popover's slider, or Up / Down).
func virtual_rider() -> bool:
	return not mock and not has_live_power()

func adjust_virtual(delta: float) -> void:
	virtual_power = clampf(virtual_power + delta, 0.0, 1500.0)

func scan() -> void:
	_send({"cmd": "scan", "seconds": 6})

func connect_device(role: String, address: String, dev_name: String) -> void:
	_send({"cmd": "connect", "role": role, "address": address, "name": dev_name})

## Drop every saved device (the bridge stops connecting to them); back to the keyboard rider.
func forget_devices() -> void:
	_seen_live = false
	status = {}
	_send({"cmd": "forget"})

## SIM mode: send the (difficulty-scaled) gradient with the rolling resistance and wind resistance
## coefficient (kg/m = 1/2 rho CdA) the game's physics is using, throttled to ~1 Hz.
## force: send it now whatever was sent just before (the flat road at the end of a ride).
func send_grade(grade: float, crr: float = -1.0, cw: float = -1.0, force := false) -> void:
	var now := Time.get_ticks_msec()
	if crr < 0.0:
		crr = Settings.crr
	if cw < 0.0:
		cw = 0.5 * 1.2 * Settings.cda
	var changed := absf(grade - _last_grade_sent) >= 0.004 or absf(crr - _last_crr_sent) >= 0.0005 \
		or absf(cw - _last_cw_sent) >= 0.01
	if not force and now - _last_grade_ms < 1000 and not changed:
		return
	if not force and now - _last_grade_ms < 500:
		return
	_last_grade_ms = now
	_last_grade_sent = grade
	_last_crr_sent = crr
	_last_cw_sent = cw
	_last_erg_sent = -1
	# fill: lift it onto the trainer's own drag (bridge HillFill, Settings.trainer_fill); mass: what the ride's physics uses
	_send({"cmd": "sim", "grade": grade, "crr": crr, "cw": cw, "road": road_grade, "fill": Settings.trainer_fill,
		"mass": Settings.rider_mass + Settings.bike_mass})

## ERG mode: trainer holds the target power.
func send_erg(watts: int) -> void:
	var now := Time.get_ticks_msec()
	if watts == _last_erg_sent and now - _last_erg_ms < 10000:
		return
	_last_erg_ms = now
	_last_erg_sent = watts
	_last_grade_sent = -999.0
	_send({"cmd": "erg", "watts": watts})
