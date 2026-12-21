extends SceneTree
func _initialize():
	call_deferred("check")

func check():
	var world = load("res://scripts/world_data.gd").new()
	world.length = 400.0
	world.route_n = 201
	world._head.resize(201)
	world._kappa.resize(201)
	for i in 201:
		world.route.append_array(PackedFloat32Array([0, 0, -2*i, 0, 3, 0, 0, 2*i]))
	var traffic = load("res://scripts/oncoming.gd").new()
	root.add_child(traffic)
	traffic.rng.seed = 57
	assert(traffic._sheets.size() == 4)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	for i in traffic.YAWS.size():
		for side in [-1.0, 1.0]:
			var angle := deg_to_rad(float(traffic.YAWS[i])) * float(side)
			var direction := Vector3.FORWARD.rotated(Vector3.UP, angle)
			traffic._new_kit()
			for height in [0.0, 4.0]:
				camera.position = direction * 10.0 + Vector3.UP * float(height)
				traffic._animate(false, 0.0, 0.0)
				var sprite: Sprite3D = traffic._sprite
				assert(sprite.frame_coords.y == i)
				if i > 0 and i < traffic.YAWS.size() - 1:
					assert(sprite.flip_h == (side < 0.0))
				var high := int(height > 1.0)
				assert(sprite.frame_coords.x / traffic.STEPS == high)
				var pitch: float = traffic.elevation(absf(angle), high)
				var contact: Vector3 = sprite.transform * (Vector3.DOWN * traffic.CENTRE * cos(pitch))
				assert((contact - camera.position).normalized().dot(-camera.position.normalized()) > 0.99999)
				assert(traffic._shadow.frame_coords.y == traffic.YAWS.find(90))
				assert(traffic._shadow.frame_coords.x == sprite.frame_coords.x % traffic.STEPS)
				assert(traffic._shadow.position.is_equal_approx(Vector3.UP * traffic.CENTRE))
				var phase = traffic._phase
				traffic._animate(true, 0.0, 0.1)
				assert(traffic._phase == phase)
	camera.queue_free()
	for left in [true, false]:
		traffic.reset()
		traffic.tick(world, 110.0, left, 6.0)
		var rider = traffic.cyclist
		assert(rider.visible and rider.global_position.x == (1.5 if left else -1.5))
		assert(rider.global_basis.z.z < -0.99)
		var z = rider.global_position.z
		traffic.tick(world, 111.0, left, 0.1)
		assert(rider.global_position.z > z)
		for i in 300:
			traffic.tick(world, 111.0, left, 0.1)
			if not rider.visible:
				break
		assert(not rider.visible and traffic.wait_s >= 10.0)
	traffic.tick(world, 390.0, true, 60.0)
	assert(not traffic.cyclist.visible)
	world.closed = true
	world.turnarounds = [{"s0": 10.0, "s1": 20.0}]
	traffic.tick(world, 399.0, true, 0.1)
	assert(not traffic.cyclist.visible)
	world.turnarounds.clear()
	traffic.tick(world, 399.0, true, 4.0)
	assert(traffic.cyclist.visible)
	var before = traffic.gap
	traffic.tick(world, 1.0, true, 0.2)
	assert(abs(traffic.gap - (before - 2.0 - traffic.speed * 0.2)) < 0.001)
	traffic.reset()
	assert(not traffic.cyclist.visible)
	print("Oncoming checks passed")
	quit()
