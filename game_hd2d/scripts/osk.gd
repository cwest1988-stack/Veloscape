extends PanelContainer
## On-screen keyboard for the menu's text boxes (owner, 21 Nov 2026: "i want the full UI to be useable
## without a keyboard"). Use via preload (no class_name). `watch(line_edit)`: the keyboard opens when that
## box is clicked and its keys type into it; a real keyboard still works alongside. Its buttons never
## take the focus, so the box keeps its caret while you click keys.
##   Enter = the box's own Enter (text_submitted), Hide = just close.

const ROWS := ["1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm-_."]
const KEY := Vector2(78, 60)

var target: LineEdit
var _shift := false
var _letters: Array = []        # the letter buttons (their caps follow Shift)
var _shift_btn: Button
var _keys: Array = []           # every key (a game controller can move between them)
var _quiet := false             # handing the focus back to the box: don't reopen

func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := UIWidgets.panel_box(20, 14, 14, 14)
	sb.fill = Color(0.035, 0.042, 0.065, 0.96)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	add_child(vb)
	for row in ROWS:
		var hb := HBoxContainer.new()
		hb.alignment = BoxContainer.ALIGNMENT_CENTER
		hb.add_theme_constant_override("separation", 6)
		vb.add_child(hb)
		for i in row.length():
			var ch: String = row[i]
			var b := _key(ch, KEY.x)
			b.pressed.connect(func(): _type(ch.to_upper() if _shift else ch))
			hb.add_child(b)
			if ch.to_upper() != ch:
				_letters.append(b)
	var last := HBoxContainer.new()
	last.alignment = BoxContainer.ALIGNMENT_CENTER
	last.add_theme_constant_override("separation", 6)
	vb.add_child(last)
	_shift_btn = _key("Shift", 110)
	_shift_btn.toggle_mode = true
	_shift_btn.toggled.connect(func(on): _shift = on; _caps())
	last.add_child(_shift_btn)
	var space := _key("Space", 230)
	space.pressed.connect(func(): _type(" "))
	last.add_child(space)
	var back := _key("< Delete", 130)
	back.pressed.connect(_backspace)
	last.add_child(back)
	var clear := _key("Clear", 100)
	clear.pressed.connect(func(): _set_text("", 0))
	last.add_child(clear)
	var paste := _key("Paste", 100)
	paste.pressed.connect(func(): _type(DisplayServer.clipboard_get().replace("\n", " ").replace("\r", "").strip_edges()))
	last.add_child(paste)
	var enter := _key("Enter", 110)
	enter.pressed.connect(func():
		if target != null:
			target.text_submitted.emit(target.text)
		close())
	last.add_child(enter)
	var hide_b := _key("Hide", 90)
	hide_b.pressed.connect(close)
	last.add_child(hide_b)

func _key(text: String, w: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(w, KEY.y)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 22)
	_keys.append(b)
	return b

func _caps() -> void:
	for b in _letters:
		(b as Button).text = (b as Button).text.to_upper() if _shift else (b as Button).text.to_lower()

## Open for this box whenever it is clicked; close when the focus goes somewhere else.
func watch(le: LineEdit) -> void:
	le.focus_entered.connect(func():
		if not _quiet:
			open(le))
	le.focus_exited.connect(func(): _check_close.call_deferred(le))

## The focus left the box: close, unless it went onto one of the keys (a game controller typing).
func _check_close(le: LineEdit) -> void:
	if target != le:
		return
	var f := get_viewport().gui_get_focus_owner()
	if f == le or (f != null and is_ancestor_of(f)):
		return
	close()

## Game controller (9 Dec 2026): A on the text box goes down onto the keys (the 1 key), B on the keys
## closes the keyboard and goes back to the box. Keys take the focus only while a controller is in use.
func _input(e: InputEvent) -> void:
	if not visible or target == null or not HudKit.pad_used:
		return
	if not (e is InputEventJoypadButton or e is InputEventJoypadMotion):
		return
	if target.has_focus() and e.is_action_pressed("ui_accept"):
		_set_key_focus(true)
		(_keys[0] as Button).grab_focus()
		get_viewport().set_input_as_handled()
	elif e.is_action_pressed("ui_cancel"):
		var f := get_viewport().gui_get_focus_owner()
		if f != null and is_ancestor_of(f):
			_back_to_box()
			get_viewport().set_input_as_handled()

func _set_key_focus(on: bool) -> void:
	for b in _keys:
		(b as Button).focus_mode = Control.FOCUS_ALL if on else Control.FOCUS_NONE

func _back_to_box() -> void:
	var le := target
	if le == null:
		return
	_quiet = true
	le.grab_focus()
	_quiet = false
	_set_key_focus(false)

func open(le: LineEdit) -> void:
	target = le
	visible = true
	reset_size()
	var screen := get_parent_area_size()
	var at := Vector2(round((screen.x - size.x) * 0.5), screen.y - size.y - 24.0)
	# (not on top of the box being typed in)
	if le.get_global_rect().end.y + 12.0 > at.y:
		at.y = 24.0
	position = at

func close() -> void:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var on_keys := f != null and is_ancestor_of(f)
	visible = false
	_set_key_focus(false)
	if on_keys and target != null and HudKit.pad_used:
		var le := target            # a controller pressed Enter / Hide: its place goes back to the box
		target = null
		_quiet = true
		le.grab_focus()
		_quiet = false
		return
	if target != null and target.has_focus():
		target.release_focus()
	target = null

func _set_text(t: String, caret: int) -> void:
	if target == null:
		return
	target.text = t
	target.caret_column = caret
	target.text_changed.emit(t)

func _type(s: String) -> void:
	if target == null or s == "":
		return
	var t := target.text
	var c := clampi(target.caret_column, 0, t.length())
	if target.max_length > 0 and t.length() + s.length() > target.max_length:
		return
	_set_text(t.substr(0, c) + s + t.substr(c), c + s.length())
	if _shift:                       # Shift is for one letter
		_shift_btn.button_pressed = false

func _backspace() -> void:
	if target == null:
		return
	var t := target.text
	var c := clampi(target.caret_column, 0, t.length())
	if c > 0:
		_set_text(t.substr(0, c - 1) + t.substr(c), c - 1)
