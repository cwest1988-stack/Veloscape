extends SceneTree
## Compare the cached road clamp with the original shader's square minimum.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var terrain = load("res://scripts/terrain.gd")
	const N := 33
	var data := PackedFloat32Array()
	for i in N * N:
		data.append(1.0e6 if i % 5 else float((i * 167) % 97) - 15.25)
	for sub in [32, 16, 8, 4, 2]:
		var k := int((N - 1) / sub)
		var out := {}
		terrain._filter_ceiling(data, N, sub, out)
		for row in sub + 1:
			for col in sub + 1:
				var ref := 1.0e9
				for dz in range(-k, k + 1):
					for dx in range(-k, k + 1):
						var y := clampi(row * k + dz, 0, N - 1)
						var x := clampi(col * k + dx, 0, N - 1)
						ref = minf(ref, data[y * N + x])
				if out.pixels[row * (sub + 1) + col] != ref:
					push_error("Ceiling mismatch at %d,%d, stride %d" % [col, row, k])
					quit(1)
					return
	print("Road ceiling matches reference at all five strides")
	quit()
