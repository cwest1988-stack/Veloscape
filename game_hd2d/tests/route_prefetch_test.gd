extends SceneTree
## Run with --headless --path game_hd2d --script res://tests/route_prefetch_test.gd
class TestRoute extends WorldData:
	func pose_at(s: float) -> Dictionary:
		# A right turn onto the next tile, then back along the same road.
		return {"pos": Vector3(25, 0, 60 + minf(s, length - s))}

var failed := false
func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failed = true

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var sc = load("res://scripts/scatter.gd").new()
	root.add_child(sc)
	var w := TestRoute.new()
	w.dir = "user://prefetch-test-empty"
	w.tile_size = 100.0
	w.length = 200.0
	var tile := Vector2i(0, 1)
	w.hi_tiles[tile] = true
	sc.world = w
	sc.preset = {"scatter": 10.0}
	var cam := Vector3(25, 0, 60)
	sc.prefetch_route(cam, 0.0, 0.0, -1.0)
	check(sc.tiles.is_empty(), "Stopped rider queued work")
	sc.prefetch_route(cam, 0.0, 8.0, 20.0)
	check(sc.tiles.is_empty(), "Predicted beyond climb finish")
	sc.clear()
	w.j_owner[tile] = 2
	sc.prefetch_route(cam, 0.0, 8.0, -1.0)
	check(sc.tiles.is_empty(), "Loaded a different journey section")
	w.j_owner.clear()
	sc.clear()
	w.closed = true
	sc.prefetch_route(cam, 195.0, 8.0, -1.0)
	check(sc.tiles.has(tile), "Failed to look across lap boundary")
	for f in 100:
		sc.update(cam, 3.0)
		if sc.tile_ready(tile):
			break
		await process_frame
	check(sc.tile_ready(tile), "Worker did not finish")
	if sc.tiles.has(tile):
		var node = sc.tiles[tile].node
		check(not node.visible, "Scenery appeared before its normal draw distance")
		sc.update(Vector3(25, 0, 90), 3.0)
		check(not node.visible, "Changed strict distance threshold")
		sc.update(Vector3(25, 0, 91), 3.0)
		check(node.visible and sc._ahead.is_empty(), "Failed to activate prepared scenery")
	sc.clear()
	w.closed = false
	sc.prefetch_route(cam, 0.0, 8.0, -1.0)
	for f in 100:
		if sc.update(cam, 3.0) == 0:
			break
		await process_frame
	sc.prefetch_route(cam, 195.0, 8.0, -1.0)
	check(sc.tiles.is_empty(), "Obsolete tile survived route jump")
	sc.clear()
	check(sc._reads.is_empty() and sc._plan.is_empty() and sc._ahead.is_empty(), "Route state leaked")
	print("Route prefetch tests passed: ", not failed)
	quit(1 if failed else 0)
