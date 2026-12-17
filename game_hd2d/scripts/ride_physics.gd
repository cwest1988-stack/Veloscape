class_name RidePhysics
extends RefCounted
## Road speed from rider power, using the road-cycling power model of Martin, Milliken, Cobb,
## McFadden & Coggan (1998, J Appl Biomech 14:276-291), which matched measured road power with
## R^2 = 0.97 (SE ~2.7 W) and later held up on mountain courses (r = 0.96-0.99):
##
##   E_c * P_pedal = P_aero + P_roll + P_bearings + P_gravity + P_kinetic
##     P_aero     = 1/2 rho (CdA + F_w) v^3          (still air; F_w = spoke drag area)
##     P_roll     = Crr m g cos(theta) v
##     P_bearings = v (91 + 8.7 v) / 1000            (wheel bearing friction)
##     P_gravity  = m g sin(theta) v
##     P_kinetic  = d/dt [1/2 (m + I/r^2) v^2]      (I = 0.14 kg m^2 both wheels, r = 0.311 m)
##
## E_c = 0.976 chain efficiency applies to crank/pedal power meters and the keyboard rider;
## direct-drive trainers measure after the chain. Air density follows the International Standard
## Atmosphere with altitude. Riding position changes CdA (hoods = the rider's CdA setting;
## drops ~-10%, descending tuck ~-24%, upright seated climbing ~+10%, standing ~+15%, in line
## with published wind-tunnel/field ranges). Rolling resistance depends on the road surface.
## The bearing and spoke terms are tiny (<2% of power); the big terms are standard physics.

const G := 9.80665
const E_CHAIN := 0.976
const F_SPOKES := 0.0044     # m^2
const WHEEL_I := 0.14        # kg m^2, both wheels
const WHEEL_R := 0.311       # m
const WHEEL_CIRC := 2.105    # m, 700x25c tyre
const CHAINRINGS := [34.0, 50.0]
const COGS := [30.0, 27.0, 24.0, 21.0, 19.0, 17.0, 15.0, 14.0, 13.0, 12.0, 11.0]   # easiest first
const SURFACE_CRR := [1.0, 2.2, 3.5]   # x Crr: asphalt, gravel, cobbles/setts
const POS_CDA := {"drops": 0.90, "tuck": 0.76, "climb": 1.10, "stand": 1.15}
const BRAKE_DECEL := 4.4     # m/s^2 (~0.45 g), comfortable braking into bends
const CORNER_LAT := 4.9      # m/s^2 (~0.5 g), sideways grip a road rider is happy to use

## Air density (kg/m^3) at an altitude (m), International Standard Atmosphere (15 C at sea level).
static func air_density(altitude: float) -> float:
	var h := clampf(altitude, -400.0, 9000.0)
	var p := 101325.0 * pow(1.0 - 2.25577e-5 * h, 5.25588)
	var t := 288.15 - 0.0065 * h
	return p / (287.05 * t)

## Highest speed (m/s) at which the rider can take every bend within braking distance ahead,
## from the road's curvature (lateral grip CORNER_LAT, braking BRAKE_DECEL).
## Checked every frame against fixed route samples (the world's smoothed curvature), so the limit
## changes continuously as the rider closes on a bend instead of jumping.
static func corner_speed(world: WorldData, s: float, v: float) -> float:
	var horizon := clampf(v * v / (2.0 * BRAKE_DECEL) + 20.0, 25.0, 170.0)
	var best := 100.0
	var sp := world.spacing
	for k in range(int(ceil(s / sp)), int(floor((s + horizon) / sp)) + 1):
		var kap := absf(world.kappa_sample(k))
		if kap > 1e-4:
			best = minf(best, sqrt(CORNER_LAT / kap + 2.0 * BRAKE_DECEL * (k * sp - s)))
	return best

## Signed road curvature (1/m, + = bending right) at s, for leaning and steering into corners.
static func curvature(world: WorldData, s: float) -> float:
	return world.curvature_at(_wrap(world, s))

static func _wrap(world: WorldData, s: float) -> float:
	return fposmod(s, world.length) if world.closed else clampf(s, 0.0, world.length)


## Live ride state: speed, position, gears and cadence, stepped every frame.
class Model extends RefCounted:
	var v := 0.0
	var cadence := 0.0          # rpm: measured when the device sends it, else from the gears
	var cadence_measured := false
	var coasting := false
	var braking := false
	var ring := 1               # index into CHAINRINGS
	var cog := 5                # index into COGS
	var pos := {"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 0.0}   # smoothed 0..1
	var pos_target := {"stand": 0.0, "tuck": 0.0, "drops": 0.0, "climb": 0.0}
	var cda := 0.32
	var crr := 0.0045
	var rho := 1.225
	var _standing := false
	var _stand_t := 0.0
	var _seat_t := 100.0
	var _stand_len := 12.0
	var _seat_len := 25.0
	var _shift_t := 0.0
	var _brake_t := 0.0
	var _rng := RandomNumberGenerator.new()

	func _init() -> void:
		_rng.seed = 4242

	func gear_text() -> String:
		return "%dx%d" % [int(CHAINRINGS[ring]), int(COGS[cog])]

	## FTMS wind resistance coefficient (kg/m) matching the current position and air density.
	func cw() -> float:
		return 0.5 * rho * cda

	## p: power (W), at_crank (bool), live_cadence (rpm, < 0 = none), grade, surface (int),
	## altitude (m), corner_limit (m/s), mass (kg), cda_hoods, crr_base, ftp.
	func step(dt: float, p: Dictionary) -> void:
		var power: float = p["power"]
		var grade: float = p["grade"]
		var ftp: float = maxf(float(p["ftp"]), 60.0)
		var mass: float = p["mass"]
		var corner_limit: float = p["corner_limit"]
		var live_cad: float = p["live_cadence"]
		var frac := power / ftp
		_choose_position(dt, power, frac, grade)
		var k := 1.0 - exp(-2.5 * dt)
		var f := 1.0
		for key in pos:
			pos[key] = lerpf(pos[key], pos_target[key], k)
			f += float(pos[key]) * (float(POS_CDA[key]) - 1.0)
		cda = float(p["cda_hoods"]) * f
		var surf := clampi(int(p["surface"]), 0, SURFACE_CRR.size() - 1)
		crr = float(p["crr_base"]) * float(SURFACE_CRR[surf])
		rho = RidePhysics.air_density(float(p["altitude"]))
		var p_wheel := power * (E_CHAIN if bool(p["at_crank"]) else 1.0)
		# Force balance, i.e. the same model divided by v (steady speeds identical). Drive force is
		# P/v capped below 1 m/s (pulling away); gravity acts even at rest, so the bike rolls off
		# downhill; rolling resistance only opposes motion, so it holds the bike on gentle slopes.
		var theta := atan(grade)
		var m_eff := mass + WHEEL_I / (WHEEL_R * WHEEL_R)
		var f_grav := mass * G * sin(theta)
		var f_roll := crr * mass * G * cos(theta)
		var steps := maxi(1, int(ceil(dt * 120.0)))
		var h := dt / steps
		var v_before := v
		for _i in steps:
			var f_drive := p_wheel / maxf(v, 1.0)
			var f_res := 0.5 * rho * (cda + F_SPOKES) * v * v + f_roll + (91.0 + 8.7 * v) * 0.001 + f_grav
			var a := (f_drive - f_res) / m_eff
			if v <= 0.0 and a < 0.0:
				a = 0.0   # no rolling backwards
			v = maxf(v + a * h, 0.0)
		# Brake for bends we couldn't hold at this speed: hold the speed to the limit (no saw-tooth),
		# and keep the braking flag on for a moment after real braking (over 1 m/s^2) so the legs
		# don't flicker between pedalling and freewheeling.
		if v > corner_limit:
			if v - corner_limit > 1.0 * dt:
				_brake_t = 0.8
			# From the speed BEFORE this frame's forces: the brakes take up gravity too. Braking from
			# the speed after them lost the slope's pull every frame, so down a steep hill the rider
			# never got down to the limit and went into bends far too fast (up to 1.3 g sideways).
			v = maxf(corner_limit, minf(v, v_before - BRAKE_DECEL * dt))
		# The rider's own brakes (main.gd: stopping after the pedalling stops), m/s^2.
		var brake: float = p.get("brake", 0.0)
		if brake > 0.0:
			v = maxf(0.0, minf(v, v_before - brake * dt))
			_brake_t = 0.4
		_brake_t -= dt
		braking = _brake_t > 0.0
		v = clampf(v, 0.0, 30.0)
		_update_cadence(dt, power, frac, grade, live_cad)

	## Automatic riding position, like a real rider: stand in bursts on steep climbs and for
	## big efforts, tuck when coasting fast downhill, drops when pushing on the flat, sit up on climbs.
	func _choose_position(dt: float, power: float, frac: float, grade: float) -> void:
		var steep := grade > 0.075 and frac > 0.65 and v < 7.5
		var attack := frac > 1.45 and v < 15.0
		if _standing:
			_stand_t += dt
			var keep := (attack and frac > 1.15) or (steep and _stand_t < _stand_len)
			if not keep and _stand_t > 2.0:
				_standing = false
				_seat_t = 0.0
				_seat_len = _rng.randf_range(15.0, 55.0)
		else:
			_seat_t += dt
			if attack or (steep and _seat_t > _seat_len):
				_standing = true
				_stand_t = 0.0
				_stand_len = _rng.randf_range(6.0, 20.0)
		# Tuck when coasting fast downhill (with hysteresis so it doesn't flicker).
		var tuck := false
		if float(pos_target["tuck"]) > 0.5:
			tuck = v > 10.0 and power < 90.0 and grade < -0.01
		else:
			tuck = v > 12.0 and power < 50.0 and grade < -0.025
		var drops := not _standing and not tuck and v > 10.0 and frac > 0.88 and grade < 0.03
		var climb := not _standing and not tuck and not drops and grade > 0.045 and v < 6.5
		pos_target["stand"] = 1.0 if _standing else 0.0
		pos_target["tuck"] = 1.0 if tuck else 0.0
		pos_target["drops"] = 1.0 if drops else 0.0
		pos_target["climb"] = 1.0 if climb else 0.0

	## Cadence: measured when the trainer / power meter sends it; otherwise from virtual gears
	## (50/34 x 11-30, 700x25c), shifting one cog at a time to stay near the cadence riders choose
	## (~89 rpm on the flat, lower uphill: Emanuele et al. 2012).
	func _update_cadence(dt: float, power: float, frac: float, grade: float, live_cad: float) -> void:
		if live_cad >= 0.0:
			cadence = live_cad
			cadence_measured = true
			coasting = live_cad < 8.0
			return
		cadence_measured = false
		coasting = power < 8.0 or (braking and power < 150.0)
		if ring == 1 and (v < 6.1 or grade > 0.06):
			ring = 0
			cog = mini(cog + 3, COGS.size() - 1)   # front shift: keep the ratio similar
		elif ring == 0 and v > 8.6 and grade < 0.04:
			ring = 1
			cog = maxi(cog - 3, 0)
		var target := clampf(89.0 - 110.0 * maxf(grade, 0.0) + 10.0 * (frac - 0.7), 70.0, 102.0)
		_shift_t -= dt
		var cad := _cad_for(cog)
		if _shift_t <= 0.0 and not coasting:
			if cad < target - 8.0 and cog > 0:
				cog -= 1
				_shift_t = 0.7
			elif cad > target + 8.0 and cog < COGS.size() - 1:
				cog += 1
				_shift_t = 0.7
			cad = _cad_for(cog)
		if v < 2.0 and power > 30.0:
			cad = maxf(cad, 40.0 + 20.0 * v)   # pulling away
		cadence = 0.0 if coasting else clampf(cad, 0.0, 140.0)

	func _cad_for(c: int) -> float:
		var ratio: float = float(CHAINRINGS[ring]) / float(COGS[c])
		return v / WHEEL_CIRC * 60.0 / ratio
