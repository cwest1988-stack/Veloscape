class_name Recorder
extends RefCounted
## Records the ride at 1 Hz, computes training stats and writes a TCX file
## (uploads to Strava, Garmin Connect, intervals.icu, TrainingPeaks...).

var samples: Array = []     # [t, lat, lon, ele, dist, speed, power, cadence, hr]
var start_unix := 0.0
var elapsed := 0.0
var _acc := 0.0
var ascent := 0.0
var _last_ele := INF
var energy_j := 0.0

func start() -> void:
	samples.clear()
	start_unix = Time.get_unix_time_from_system()
	elapsed = 0.0
	_acc = 0.0
	ascent = 0.0
	_last_ele = INF
	energy_j = 0.0

## s = position on the route (for the place and height), dist = metres ridden this ride, all laps (the
## TCX <DistanceMeters>; it used to be s, which went back to 0 at every lap).
func tick(dt: float, world: WorldData, s: float, speed: float, power: float, cadence: float, hr: float, dist := -1.0) -> void:
	elapsed += dt
	energy_j += power * dt
	_acc += dt
	var ele := world.elevation_at(s)
	if _last_ele != INF and ele > _last_ele:
		ascent += ele - _last_ele
	_last_ele = ele
	if _acc >= 1.0:
		_acc -= 1.0
		var ll := world.latlon_at(s)
		samples.append([elapsed, ll.x, ll.y, ele, dist if dist >= 0.0 else s, speed, power, cadence, hr])

func stats(ftp: float, distance: float) -> Dictionary:
	var n := samples.size()
	var st := {"time": elapsed, "distance": distance, "ascent": ascent, "kj": energy_j / 1000.0}
	if n == 0:
		return st
	var sum_p := 0.0
	var max_p := 0.0
	var sum_hr := 0.0
	var hr_n := 0
	var max_hr := 0.0
	var sum_cad := 0.0
	var cad_n := 0
	var powers := PackedFloat32Array()
	for smp in samples:
		var p: float = smp[6]
		powers.append(p)
		sum_p += p
		max_p = maxf(max_p, p)
		if smp[8] > 0:
			sum_hr += smp[8]
			hr_n += 1
			max_hr = maxf(max_hr, smp[8])
		if smp[7] > 0:
			sum_cad += smp[7]
			cad_n += 1
	# Normalised power: 30 s rolling average, 4th-power mean.
	var roll := 0.0
	var acc4 := 0.0
	var cnt := 0
	for i in n:
		roll += powers[i]
		if i >= 30:
			roll -= powers[i - 30]
		if i >= 29:
			acc4 += pow(roll / 30.0, 4)
			cnt += 1
	var np := pow(acc4 / cnt, 0.25) if cnt > 0 else sum_p / n
	var ifac := np / maxf(ftp, 1.0)
	st["avg_power"] = sum_p / n
	st["max_power"] = max_p
	st["np"] = np
	st["if"] = ifac
	st["tss"] = (elapsed * np * ifac) / (maxf(ftp, 1.0) * 3600.0) * 100.0
	st["avg_hr"] = sum_hr / hr_n if hr_n > 0 else 0.0
	st["max_hr"] = max_hr
	st["avg_cadence"] = sum_cad / cad_n if cad_n > 0 else 0.0
	st["avg_speed"] = distance / maxf(elapsed, 1.0)
	st["best_1min"] = _best(powers, 60)
	st["best_5min"] = _best(powers, 300)
	st["best_20min"] = _best(powers, 1200)
	return st

static func _best(p: PackedFloat32Array, w: int) -> float:
	if p.size() < w:
		return 0.0
	var s := 0.0
	for i in w:
		s += p[i]
	var best := s
	for i in range(w, p.size()):
		s += p[i] - p[i - w]
		best = maxf(best, s)
	return best / w

static func _iso(unix: float) -> String:
	return Time.get_datetime_string_from_unix_time(int(unix), false) + "Z"

func write_tcx(path: String, route_name: String, distance: float) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var st := stats(Settings.ftp, distance)
	var start := _iso(start_unix)
	f.store_string('<?xml version="1.0" encoding="UTF-8"?>\n')
	f.store_string('<TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2" xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2">\n')
	f.store_string('<Activities><Activity Sport="Biking"><Id>%s</Id>\n' % start)
	f.store_string('<Lap StartTime="%s"><TotalTimeSeconds>%.0f</TotalTimeSeconds><DistanceMeters>%.1f</DistanceMeters>' % [start, elapsed, distance])
	f.store_string('<Calories>%d</Calories>' % int(st["kj"] / 4.184 / 0.24))
	if st.get("avg_hr", 0.0) > 0:
		f.store_string('<AverageHeartRateBpm><Value>%d</Value></AverageHeartRateBpm><MaximumHeartRateBpm><Value>%d</Value></MaximumHeartRateBpm>' % [int(st["avg_hr"]), int(st["max_hr"])])
	f.store_string('<Intensity>Active</Intensity><TriggerMethod>Manual</TriggerMethod><Track>\n')
	for smp in samples:
		f.store_string('<Trackpoint><Time>%s</Time><Position><LatitudeDegrees>%.7f</LatitudeDegrees><LongitudeDegrees>%.7f</LongitudeDegrees></Position>' % [_iso(start_unix + smp[0]), smp[1], smp[2]])
		f.store_string('<AltitudeMeters>%.1f</AltitudeMeters><DistanceMeters>%.1f</DistanceMeters>' % [smp[3], smp[4]])
		if smp[8] > 0:
			f.store_string('<HeartRateBpm><Value>%d</Value></HeartRateBpm>' % int(smp[8]))
		f.store_string('<Cadence>%d</Cadence>' % int(clampf(smp[7], 0, 254)))
		f.store_string('<Extensions><ns3:TPX><ns3:Speed>%.2f</ns3:Speed><ns3:Watts>%d</ns3:Watts></ns3:TPX></Extensions></Trackpoint>\n' % [smp[5], int(smp[6])])
	f.store_string('</Track></Lap>\n<Notes>Veloscape virtual ride: %s</Notes></Activity></Activities></TrainingCenterDatabase>\n' % route_name.xml_escape())
	f.close()
	return true
