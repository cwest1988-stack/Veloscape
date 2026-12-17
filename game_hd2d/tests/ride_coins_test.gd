extends SceneTree

const RideCoins := preload("res://scripts/ride_coins.gd")

func _initialize() -> void:
	for sample in [[0.0, 1.0], [5.0, 1.6], [12.5, 2.5], [25.0, 4.0], [30.0, 4.0], [-8.0, 1.0]]:
		var actual := RideCoins.grade_multiplier(sample[0])
		if not is_equal_approx(actual, sample[1]):
			push_error("Grade %s returned %s, expected %s" % [sample[0], actual, sample[1]])
			quit(1)
			return
	print("All six coin multiplier cases passed.")
	quit()
