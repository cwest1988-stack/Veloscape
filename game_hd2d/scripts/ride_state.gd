class_name RideState
extends RefCounted
## The one model the in-ride HUD reads from. main.gd fills it every ride frame from the physics,
## the route and Devices (real Bluetooth, the keyboard rider or the mock ride: all the same
## interface); hud.gd only reads it and never works values out for itself.

# Sensor values, refreshed once a second by feed() (null = no reading).
var power3s = null            # W, 3 s average
var wkg = null                # W/kg from power3s and the rider's weight
var zone := 0                 # power zone 1-6 from FTP (UIWidgets.power_zone), 0 = no power
var hr = null                 # bpm
var cadence = null            # rpm
var tick := 0                 # goes up by one at every 1 Hz refresh

# Per-frame values.
var power := 0.0              # W, instantaneous
var speed := 0.0              # m/s
var distance := 0.0           # m ridden this ride (all laps)
var total_distance := 0.0     # m, route length
var elevation_gain := 0.0     # m climbed
var elapsed_time := 0.0       # s, stops while paused
var gradient := 0.0           # fraction (0.05 = 5%)
var progress_dist := 0.0      # m along the route on this lap (a journey: from the journey's start)
var route_s := 0.0            # m along the world's own route (minimap, street names); = progress_dist except on a journey
var profile_off := 0.0        # progress_dist - route_s: a segment's own start / end on the journey's profile
var journey := false          # a journey (journey.gd): DISTANCE shows how far along the whole journey, not this ride
var lap := 0                  # laps finished (the HUD shows lap + 1)
var laps_shown := false       # the route can be lapped (a loop or an out-and-back): show the lap number
var leg := ""                 # out-and-back routes: "OUT" or "BACK"; "" on a loop
var pos := Vector3.ZERO       # rider position in the world (minimap)
var paused := false
var started := false          # the first pedal stroke has been made (ride clock and averages run)
var route_name := ""

## The climb or saved segment being ridden (the HUD's race card), or null:
## {kind: "climb"|"segment", name, remaining_dist (m), progress (0-1), length (m), avg_grade (fraction),
##  time (s), delta_vs_best (s, negative = ahead; null = no best yet), timed (bool),
##  finished (bool: this is the result of the race just ridden),
##  rows: the race, front of the road first; empty when there are no past rides:
##        [{pos, you (bool), label, time (s: yours so far, or that ride's finishing time),
##          gap (s you are behind that ride, negative = ahead; null on your own row)}],
##  position (yours, 1 = leading), field (riders in the race, you included),
##  start, end (route metres; only while it is being timed: the elevation profile zooms to them)}
var current_climb = null
## What comes next on the profile: {kind: "summit"|"finish"|"lap", dist (m), descent (m, 0 = none)}
var next := {}
## {mode: "SIM"|"ERG"|"FREE", difficulty (0-1), erg_watts, workout (bool: a workout sets the target)}
var trainer := {"mode": "SIM", "difficulty": 0.5, "erg_watts": 190.0, "workout": false}
## [{name, status: "connected"|"weak"|"disconnected"|"off", detail}] (detail replaces the status text)
var sensors: Array = []
## Workout in progress, or null: {session, current, target}
var workout = null
## Where the bike is on screen (canvas px), or null in first person / off screen:
## {left, right, top, wheel_y}. wheel_y is where the wheels meet the road.
var anchor = null

var _acc_p := 0.0
var _acc_hr := 0.0
var _acc_cad := 0.0
var _acc_t := 0.0
var _buf: Array = []

func reset() -> void:
	power3s = null
	wkg = null
	zone = 0
	hr = null
	cadence = null
	tick = 0
	current_climb = null
	workout = null
	anchor = null
	paused = false
	_acc_p = 0.0
	_acc_hr = 0.0
	_acc_cad = 0.0
	_acc_t = 0.0
	_buf = []

## Take this frame's sensor readings. Once a second they become the displayed values: power as the
## average of the last three one-second means, heart rate and cadence as that second's mean.
## hr_now <= 0 means no heart-rate reading. Returns true on the frames where the values refresh.
func feed(dt: float, power_now: float, hr_now: float, cadence_now: float, ftp: float, mass: float) -> bool:
	power = power_now
	_acc_p += power_now * dt
	_acc_hr += hr_now * dt
	_acc_cad += cadence_now * dt
	_acc_t += dt
	if _acc_t < 1.0 and tick > 0:
		return false
	var t := maxf(_acc_t, 1e-4)
	_buf.append(_acc_p / t)
	if _buf.size() > 3:
		_buf.pop_front()
	var p3 := 0.0
	for b in _buf:
		p3 += float(b)
	p3 /= _buf.size()
	power3s = int(round(p3))
	wkg = p3 / maxf(mass, 1.0)
	zone = UIWidgets.power_zone(p3, ftp)
	hr = int(round(_acc_hr / t)) if hr_now > 0.0 else null
	cadence = int(round(_acc_cad / t))
	_acc_p = 0.0
	_acc_hr = 0.0
	_acc_cad = 0.0
	_acc_t = 0.0
	tick += 1
	return true
