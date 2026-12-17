extends Node
## Web build, stage 1 (owner, 2 Dec 2026: "set this up for a web app"). In a browser there is no disk with
## worlds/ and assets/, so they come as one data pack, vdata.zip (a plain zip: Godot mounts zips like .pck files) (made on the PC by tools/make_web_data.py:
## one route, the models and textures, and the lite model cache made by a --lite run, all under vdata/),
## served beside index.html together with vdata.json {file, size, version}. Normally the page itself
## (tools/web/veloscape_shell.html) fetches it before the engine starts and hands it over as /vdata.zip
## (a page's fetch keeps full speed in a background tab; the engine's frames do not). Without that, the
## pack is downloaded here into user:// (kept in IndexedDB, so later runs skip the download). Either way
## it is mounted with ProjectSettings.load_resource_pack: Settings.data_root() is res://vdata on the web.
## Used only when OS.has_feature("web") (main._ready).

const PRELOADED := "/vdata.zip"
const LOCAL := "user://vdata.zip"
const LOCAL_INFO := "user://vdata.json"

var error := ""

## Downloads (if needed) and mounts the data pack; progress(text, fraction) is called as it goes.
## Returns true when res://vdata is there.
func ensure(progress: Callable) -> bool:
	if FileAccess.file_exists(PRELOADED):
		progress.call("Opening route data", 1.0)
		if ProjectSettings.load_resource_pack(PRELOADED, false) and DirAccess.dir_exists_absolute("res://vdata/worlds"):
			print("Web data: mounted %s" % PRELOADED)
			return true
		push_warning("Web data: could not mount %s, downloading instead" % PRELOADED)
	return await _ensure_download(progress)

func _ensure_download(progress: Callable) -> bool:
	var base := str(JavaScriptBridge.eval("window.location.href.replace(/[^/]*([?#].*)?$/, '')", true))
	progress.call("Checking route data", 0.0)
	var info := await _get_json(base + "vdata.json?t=%d" % Time.get_ticks_usec())
	var have := _read_local_info()
	if info.is_empty():
		if have.is_empty() or not FileAccess.file_exists(LOCAL):
			error = "Could not read vdata.json from the server"
			return false
		info = have                 # offline: use what was downloaded before
	var size := int(info.get("size", 0))
	var ok_local := FileAccess.file_exists(LOCAL) and str(have.get("version", "")) == str(info.get("version", "")) \
		and _file_size(LOCAL) == size
	if not ok_local:
		var t0 := Time.get_ticks_msec()
		var got := await _download(base + str(info.get("file", "vdata.zip")) + "?v=" + str(info.get("version", "")),
			size, progress)
		if not got:
			return false
		print("Web data: downloaded %.1f MB in %.1f s" % [size / 1048576.0, (Time.get_ticks_msec() - t0) / 1000.0])
		var f := FileAccess.open(LOCAL_INFO, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(info))
			f.close()
	else:
		print("Web data: using the copy downloaded before (%.1f MB)" % (size / 1048576.0))
	progress.call("Opening route data", 1.0)
	if not ProjectSettings.load_resource_pack(LOCAL, false):
		error = "Could not open the route data (vdata.zip)"
		DirAccess.remove_absolute(LOCAL)
		return false
	if not DirAccess.dir_exists_absolute("res://vdata/worlds"):
		error = "The route data has no worlds/ folder"
		return false
	return true

func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else -1

func _read_local_info() -> Dictionary:
	if not FileAccess.file_exists(LOCAL_INFO):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(LOCAL_INFO))
	return d if d is Dictionary else {}

func _get_json(url: String) -> Dictionary:
	var rq := HTTPRequest.new()
	add_child(rq)
	if rq.request(url) != OK:
		rq.queue_free()
		return {}
	var res: Array = await rq.request_completed
	rq.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		return {}
	var d = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	return d if d is Dictionary else {}

func _download(url: String, size: int, progress: Callable) -> bool:
	if FileAccess.file_exists(LOCAL):
		DirAccess.remove_absolute(LOCAL)
	var rq := HTTPRequest.new()
	rq.download_file = LOCAL
	rq.download_chunk_size = 1 << 20
	rq.body_size_limit = -1
	rq.use_threads = false
	add_child(rq)
	if rq.request(url) != OK:
		rq.queue_free()
		error = "Could not start the route data download"
		return false
	var done := [false, 0, 0]
	rq.request_completed.connect(func(r, code, _h, _b): done[0] = true; done[1] = r; done[2] = code)
	while not done[0]:
		var n := rq.get_downloaded_bytes()
		progress.call("Downloading route data  %d / %d MB" % [n / 1048576, size / 1048576],
			clampf(float(n) / maxf(float(size), 1.0), 0.0, 1.0))
		await get_tree().process_frame
	rq.queue_free()
	if int(done[1]) != HTTPRequest.RESULT_SUCCESS or int(done[2]) != 200 or _file_size(LOCAL) != size:
		error = "Route data download failed (result %d, HTTP %d, %d of %d bytes)" % [done[1], done[2], _file_size(LOCAL), size]
		DirAccess.remove_absolute(LOCAL)
		return false
	return true
