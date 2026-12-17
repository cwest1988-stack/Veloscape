extends RefCounted

const MAX_SPEED_MPS := 35.0
const MAX_COINS_PER_MINUTE := 5.0

var base_coins := 0.0
var climbing_coins := 0.0
var multiplier := 1.0
var eligible_distance := 0.0
var longest_steep_distance := 0.0
var _steep_distance := 0.0
var _clock := 0.0
var _recent: Array[Vector2] = []
var _recent_coins := 0.0

static func grade_multiplier(grade_percent: float) -> float:
	return 1.0 + 3.0 * clampf(grade_percent, 0.0, 25.0) / 25.0

func record_motion(world, from_m: float, to_m: float, speed: float, dt: float) -> void:
	if dt <= 0.0 or not is_finite(speed) or speed < 0.0 or speed > MAX_SPEED_MPS:
		return
	_clock += dt
	while not _recent.is_empty() and _recent[0].x <= _clock - 60.0:
		_recent_coins -= _recent.pop_front().y
	if not world.closed:
		to_m = minf(to_m, world.length)
	var cursor := from_m
	while cursor < to_m:
		var boundary := (floorf(cursor / 10.0) + 1.0) * 10.0
		var end := minf(to_m, boundary)
		var center := boundary - 5.0
		var start_sample := center - 25.0
		var end_sample := center + 25.0
		if not world.closed:
			start_sample = clampf(start_sample, 0.0, world.length)
			end_sample = clampf(end_sample, 0.0, world.length)
		var grade := 0.0
		if end_sample > start_sample:
			var low := fposmod(start_sample, world.length) if world.closed else start_sample
			var high := fposmod(end_sample, world.length) if world.closed else end_sample
			grade = 100.0 * (world.elevation_at(high) - world.elevation_at(low)) / (end_sample - start_sample)
		if not is_finite(grade) or absf(grade) > 60.0:
			grade = 0.0
		eligible_distance += end - cursor
		_steep_distance = _steep_distance + end - cursor if grade >= 8.0 else 0.0
		longest_steep_distance = maxf(longest_steep_distance, _steep_distance)
		multiplier = grade_multiplier(grade)
		var base := (end - cursor) / 1000.0
		var earned := minf(base * multiplier, maxf(0.0, MAX_COINS_PER_MINUTE - _recent_coins))
		var awarded_base := earned / multiplier
		base_coins += awarded_base
		climbing_coins += earned - awarded_base
		if earned > 0.0:
			_recent.append(Vector2(_clock, earned))
			_recent_coins += earned
		cursor = end
