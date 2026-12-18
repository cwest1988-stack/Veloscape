extends Control
const Menu := preload("res://scripts/menu.gd")

func _ready() -> void:
	var menu := Menu.new()
	add_child(menu)
	await get_tree().process_frame
	await get_tree().process_frame
	var city: Control = menu._pages["city"].get_child(0)
	# 6 floating map badges + 6 bottom dock cards: GARAGE, GO RIDE, JOURNEYS, GO CLIMB, VELODROME, COFFEE SHOP
	var expected := [
		"garage", "routes", "journeys", "top_climbs", "velodrome", "coffee",
		"garage", "routes", "journeys", "top_climbs", "velodrome", "coffee",
	]
	var buttons: Array = city.get_children().filter(func(child): return child is Button)
	buttons.append_array(city.quick_bar.get_children())
	var ok := buttons.size() == expected.size()
	if not ok:
		print("BUTTON COUNT MISMATCH: got ", buttons.size(), " expected ", expected.size())
	for index in mini(buttons.size(), expected.size()):
		menu._show_page("city")
		await get_tree().create_timer(0.28).timeout
		var button: Button = buttons[index]
		for pressed in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.position = button.get_global_rect().get_center()
			click.pressed = pressed
			get_viewport().push_input(click, true)
		var passed: bool = menu._page == expected[index]
		var label_txt: String = button.text if button.text != "" else str(button.get_meta("dest_label", "card"))
		print("CITY CLICK ", label_txt, ": ", menu._page, " expected ", expected[index], " ", "PASS" if passed else "FAIL")
		ok = ok and passed
	get_tree().quit(0 if ok else 1)
