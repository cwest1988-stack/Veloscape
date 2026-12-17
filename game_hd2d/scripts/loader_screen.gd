extends Control
## The start-up loader (owner, 19 Nov 2026: "create loader that looks more like UI, rather than godot
## screen"). Draws the boot splash picture (assets/ui/splash.png, tools/make_splash.py; project.godot shows
## the same picture while the engine starts, stretched the same way, so the hand-over is invisible), plus a
## HUD-style progress bar with the current step under the tagline. main.gd calls `step(text, fraction)`
## between the start-up stages (awaiting a frame after each so it is drawn), then `finish()`, which fades
## it out over the menu and frees it. Use with preload (no class_name).

const BAR_W := 560.0
const BAR_H := 14.0
const BAR_Y := 0.74            # fraction of the height: the bar's middle (the splash keeps 0.70-0.80 clear)
const FADE := 0.45             # s

var _tex: Texture2D
var _text := "STARTING"
var _target := 0.0
var _shown := 0.0
var _t := 0.0
var _fade := -1.0
var _logged := ""

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP         # nothing behind it takes clicks while it is up
	var path := "res://assets/ui/splash.png"
	if ResourceLoader.exists(path):
		_tex = load(path)

func step(text: String, fraction: float) -> void:
	if text != _logged and OS.get_cmdline_user_args().has("--loader-log"):   # test: how the bar moves against the clock
		_logged = text
		print("LOADER %.3f %d %s" % [maxf(_target, fraction), Time.get_ticks_msec(), text])
	_text = text.to_upper()
	_target = maxf(_target, clampf(fraction, 0.0, 1.0))
	# a blocking stage follows: show where the last one got to now rather than easing towards it
	_shown = lerpf(_shown, _target, 0.6)
	queue_redraw()

func finish() -> void:
	_text = "READY"
	_target = 1.0
	_fade = 0.0

func _process(dt: float) -> void:
	_t += dt
	_shown = move_toward(_shown, _target, dt * 1.5)
	if _fade >= 0.0:
		_fade += dt
		modulate.a = 1.0 - smoothstep(0.0, FADE, _fade - 0.12)
		if _fade > FADE + 0.15:
			queue_free()
	queue_redraw()

func _draw() -> void:
	var sz := size
	draw_rect(Rect2(Vector2.ZERO, sz), Color("0a0f1c"))
	if _tex != null:
		# cover the screen keeping the picture's shape (the boot splash's "Cover" stretch mode)
		var ts := _tex.get_size()
		var k := maxf(sz.x / ts.x, sz.y / ts.y)
		var dsz := ts * k
		draw_texture_rect(_tex, Rect2((sz - dsz) * 0.5, dsz), false)
	var accent := HudKit.accent()
	var c := Vector2(sz.x * 0.5, sz.y * BAR_Y)
	var r := Rect2(c.x - BAR_W * 0.5, c.y - BAR_H * 0.5, BAR_W, BAR_H)
	# track and fill as slanted bars, the ride screen's look (8 Dec 2026)
	_para(r.grow(3.0), Color(0.035, 0.042, 0.065, 0.85))
	_para(r, Color(1, 1, 1, 0.10))
	var fw := maxf(BAR_H, r.size.x * _shown)
	var fr := Rect2(r.position, Vector2(fw, r.size.y))
	_para(fr, accent)
	_para(Rect2(fr.position + Vector2(0, r.size.y - 3.0), Vector2(fw, 3.0)), Color(1, 1, 1, 0.22))
	# a light sweeping along the filled part, so it reads as busy between steps
	var sx := fmod(_t * 0.7, 1.0) * (fw + 80.0) - 40.0
	for i in 8:
		var a := 0.16 * (1.0 - absf(i - 3.5) / 4.0)
		var x0 := r.position.x + sx + (i - 4) * 6.0
		var x1 := minf(x0 + 6.0, r.position.x + fw - 2.0)
		if x1 > x0 and x0 > r.position.x + 2.0:
			_para(Rect2(x0, r.position.y, x1 - x0, r.size.y), Color(1, 1, 1, a))
	# the TV stripe under the bar
	var stw := 120.0
	var cols := [accent, Color(1, 1, 1, 0.95), Color("2b6bff")]
	var parts := [0.58, 0.14, 0.28]
	var x := r.position.x
	for i in 3:
		var w: float = (stw - 6.0) * float(parts[i])
		_para(Rect2(x, r.end.y + 12.0, w, 4.0), cols[i])
		x += w + 3.0
	# step name on the left above the bar, percentage on the right
	var lf := HudKit.lbl()
	var nf := HudKit.num()
	var dots := ".".repeat(1 + int(_t * 2.5) % 3) if _fade < 0.0 else ""
	draw_string(lf, Vector2(r.position.x, r.position.y - 18.0), _text + dots, HORIZONTAL_ALIGNMENT_LEFT, -1, 18,
		Color("b4c0d4"))
	draw_string(nf, Vector2(r.end.x - 120.0, r.position.y - 12.0), "%d%%" % int(round(_shown * 100.0)),
		HORIZONTAL_ALIGNMENT_RIGHT, 120.0, 34, Color(0.95, 0.96, 0.97))

## A bar leaning like the ride panels (top to the right, HudKit.SKEW about its middle).
func _para(r: Rect2, col: Color) -> void:
	var o := r.size.y * 0.5 * HudKit.SKEW
	draw_colored_polygon(PackedVector2Array([Vector2(r.position.x + o, r.position.y), Vector2(r.end.x + o, r.position.y),
		Vector2(r.end.x - o, r.end.y), Vector2(r.position.x - o, r.end.y)]), col)

func _rbox(r: Rect2, col: Color, rad: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(minf(rad, r.size.y * 0.5)))
	sb.anti_aliasing = true
	draw_style_box(sb, r)
