extends Node
## Intervals.icu: upload a finished ride (the TCX file recorder.gd writes) to the owner's own
## account, and check that the saved API key works. Use via preload("res://scripts/intervals.gd").
##
## API (intervals.icu "API access" forum post and /api/v1/docs, read Nov 2026):
##  - personal use: HTTP basic auth, user name "API_KEY", password = the key from
##    intervals.icu > Settings > Developer Settings;
##  - POST /api/v1/athlete/{id}/activities, multipart/form-data with the file in the form field
##    "file" (fit, tcx or gpx); query: name, description, external_id. Athlete id "0" = the
##    athlete the key belongs to;
##  - 201 = created, 200 = already there (uploads are de-duplicated by file hash); the JSON has
##    the new activity's id under "id" / "activities"[0]["id"].
## The key only ever goes to intervals.icu in the Authorization header, and is never printed.

signal finished(ok: bool, message: String)

const HOST := "https://intervals.icu"

var base_url := HOST          # tests point this at a local server
var busy := false
var _http: HTTPRequest
var _what := ""

func _ready() -> void:
	# Testing only: a stand-in server on this computer (never any other host: the key goes there).
	var test_url := OS.get_environment("VELOSCAPE_INTERVALS_URL")
	if test_url.begins_with("http://127.0.0.1:"):
		base_url = test_url
	_http = HTTPRequest.new()
	_http.timeout = 45.0
	add_child(_http)
	_http.request_completed.connect(_done)

static func auth_header(key: String) -> String:
	return "Authorization: Basic " + Marshalls.utf8_to_base64("API_KEY:" + key.strip_edges())

## The athlete part of the URL: the saved id, or "0" (= whoever the key belongs to) when blank.
static func athlete_of(id: String) -> String:
	var a := id.strip_edges()
	return a.uri_encode() if a != "" else "0"

## multipart/form-data body with one file in the form field "file".
static func multipart(boundary: String, filename: String, data: PackedByteArray) -> PackedByteArray:
	var head := "--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"%s\"\r\nContent-Type: application/octet-stream\r\n\r\n" % [
		boundary, filename.replace("\"", "")]
	var body := head.to_utf8_buffer()
	body.append_array(data)
	body.append_array(("\r\n--%s--\r\n" % boundary).to_utf8_buffer())
	return body

## Upload a ride file. Emits finished(ok, message) when done.
func upload(path: String, ride_name: String, athlete: String, key: String) -> void:
	if busy:
		return
	if key.strip_edges() == "":
		finished.emit(false, "No Intervals.icu API key saved (menu > Settings).")
		return
	if not FileAccess.file_exists(path):
		finished.emit(false, "Ride file not found.")
		return
	var data := FileAccess.get_file_as_bytes(path)
	var boundary := "----veloscape%d%d" % [Time.get_ticks_usec(), randi()]
	var url := "%s/api/v1/athlete/%s/activities?name=%s&external_id=%s" % [base_url, athlete_of(athlete),
		ride_name.uri_encode(), path.get_file().get_basename().uri_encode()]
	var headers := [auth_header(key), "Content-Type: multipart/form-data; boundary=" + boundary, "Accept: application/json"]
	_what = "upload"
	busy = true
	var err := _http.request_raw(url, PackedStringArray(headers), HTTPClient.METHOD_POST, multipart(boundary, path.get_file(), data))
	if err != OK:
		busy = false
		finished.emit(false, "Could not start the upload (error %d)." % err)

## Check the saved key: asks Intervals.icu who it belongs to.
func test(athlete: String, key: String) -> void:
	if busy:
		return
	if key.strip_edges() == "":
		finished.emit(false, "Enter your API key first.")
		return
	_what = "test"
	busy = true
	var err := _http.request("%s/api/v1/athlete/%s" % [base_url, athlete_of(athlete)], PackedStringArray([auth_header(key), "Accept: application/json"]))
	if err != OK:
		busy = false
		finished.emit(false, "Could not reach Intervals.icu (error %d)." % err)

func _done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	busy = false
	if result != HTTPRequest.RESULT_SUCCESS:
		finished.emit(false, "No answer from Intervals.icu (check the internet connection).")
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if code == 401 or code == 403:
		finished.emit(false, "Intervals.icu did not accept the API key%s." % (" for that athlete ID" if code == 403 else ""))
	elif code == 404:
		finished.emit(false, "Intervals.icu doesn't know that athlete ID.")
	elif code < 200 or code >= 300:
		var why := ""
		if typeof(data) == TYPE_DICTIONARY:
			why = str(data.get("error", data.get("message", "")))
		finished.emit(false, "Intervals.icu answered with an error (HTTP %d%s)." % [code, (": " + why) if why != "" else ""])
	elif _what == "test":
		var who := ""
		if typeof(data) == TYPE_DICTIONARY:
			who = str(data.get("name", data.get("firstname", "")))
		finished.emit(true, "Connected to Intervals.icu%s." % ((" as " + who) if who != "" and who != "<null>" else ""))
	else:
		var id := ""
		if typeof(data) == TYPE_DICTIONARY:
			var acts = data.get("activities")
			if typeof(acts) == TYPE_ARRAY and not (acts as Array).is_empty() and typeof(acts[0]) == TYPE_DICTIONARY:
				id = str(acts[0].get("id", ""))
			if id == "":
				id = str(data.get("id", ""))
		if code == 201:
			finished.emit(true, "Uploaded to Intervals.icu%s." % ((" (activity %s)" % id) if id != "" else ""))
		else:
			finished.emit(true, "Intervals.icu already has this ride.")
