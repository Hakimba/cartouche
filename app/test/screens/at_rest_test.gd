# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## At rest a screen is not drawn again: once still, nothing on it writes to the renderer, so the low processor
## mode the app rests in (see [Resting]) draws no frame until something changes. Any write counts, even of a value
## unchanged: the renderer then draws the whole screen again, thirty times a second. The backdrop's pixel veil is
## the one exception, while it moves: these screens rest with it still, and with it moving only the backdrop writes.

const Fixtures := preload("res://test/screens/fixtures.gd")
## Frames watched once still; a writer at rest writes at every one of them.
const WATCHED := 20
## The clock's minute turning over while watched is a change, drawn once.
const CLOCK_TURNS := 1


func after_test() -> void:
	OS.low_processor_usage_mode = false
	Backdrop.show(&"light", true)


func _carousel(consoles: Dictionary[String, int] = {"ps2": 3, "gc": 2}, veil := false, backdrop := &"light") -> Carousel:
	var carousel := Fixtures.fresh_carousel(self, _device(consoles, veil, backdrop))
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	return carousel


func _device(consoles: Dictionary[String, int] = {"ps2": 3, "gc": 2}, veil := false, backdrop := &"light") -> Fixtures.NewDevice:
	var device := Fixtures.past_first_launch(self, consoles)
	device.players_everywhere = true
	device.pixel_veil = veil
	device.chosen_backdrop = backdrop
	return device


func _on(carousel: Carousel, screen: Carousel.Screen) -> void:
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == screen)


## Of [param frames] frames, how many wrote to the renderer.
func _drawn(frames: int) -> int:
	var drawn := 0
	for frame in frames:
		# Headless never draws: drawing by hand takes the writes so far, the next frame's are its own.
		RenderingServer.force_draw(false)
		await await_idle_frame()
		drawn += 1 if RenderingServer.has_changed() else 0
	return drawn


## [param carousel] left alone until still draws at most the clock's turn; when it draws more, the nodes whose
## processing writes are named.
func _assert_still_draws_nothing(carousel: Carousel) -> void:
	var writers := await _still_writers(carousel)
	if not writers.is_empty():
		fail("drawn again at rest, written by the processing of %s" % [writers])


## What [param carousel], left alone until still, draws more than the clock's turn with: the nodes whose processing
## writes; none when it draws nothing else.
func _still_writers(carousel: Carousel) -> Array[String]:
	# Whatever a screen plays as it shows ends within this.
	for frame in 180:
		await await_idle_frame()
	carousel._resting.stays_awake = false
	carousel._resting._process(Resting.STILL_AFTER_S + Resting.STOPPING_S)
	await await_idle_frame()
	assert_float(carousel._resting.pace).is_equal(0.0)
	var writers: Array[String] = []
	if await _drawn(WATCHED) <= CLOCK_TURNS:
		return writers
	var processing := ([carousel] + carousel.find_children("*", "Node", true, false)).filter(func(node: Node) -> bool:
		return node.is_processing())
	for node: Node in processing:
		node.set_process(false)
	for node: Node in processing:
		node.set_process(true)
		if await _drawn(3) > 0:
			writers.append(str(carousel.get_path_to(node)))
		node.set_process(false)
	for node: Node in processing:
		node.set_process(true)
	return writers


func test_the_consoles_screen_at_rest_draws_nothing_even_after_the_games_were_shown() -> void:
	var carousel := await _carousel()
	await _assert_still_draws_nothing(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _on(carousel, Carousel.Screen.CONSOLES)
	await _assert_still_draws_nothing(carousel)


func test_the_server_s_consoles_at_rest_draw_nothing() -> void:
	var carousel := await _carousel()
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await _on(carousel, Carousel.Screen.SERVER)
	await _assert_still_draws_nothing(carousel)


func test_once_a_console_added_from_the_server_has_dropped_onto_the_ring_it_draws_nothing() -> void:
	var device := Fixtures.past_first_launch(self, {"ps2": 3})
	device.players_everywhere = true
	device.pixel_veil = false
	device.scanned_games = 0
	device.games = 0
	var carousel := Fixtures.fresh_carousel(self, device)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await _on(carousel, Carousel.Screen.SERVER)
	var server: ServerConsolesView = carousel.get_node("%ServerConsoles")
	await Fixtures.wait(self, func() -> bool: return server.selected() != null)
	while server.selected().platform_id != "gba":
		await Fixtures.joypad(self, JOY_BUTTON_DPAD_RIGHT)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	var form: AddConsole = carousel.get_node("%Screens/AddConsole")
	await Fixtures.wait(self, func() -> bool: return form.is_visible_in_tree())
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.wait(self, func() -> bool: return not (form.get_node("%Add") as Button).disabled)
	form.server_games = &"none"
	(form.get_node("%Add") as Control).grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.CONSOLES)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_bool(carousel._loot.glow.visible).is_false()
	await _assert_still_draws_nothing(carousel)


func test_a_console_with_no_game_yet_at_rest_draws_nothing_on_its_games_screen() -> void:
	var carousel := await _carousel({"ps2": 0})
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	await _assert_still_draws_nothing(carousel)


func test_the_games_screen_at_rest_draws_nothing() -> void:
	var carousel := await _carousel()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	await _assert_still_draws_nothing(carousel)


func test_the_shelf_of_boxes_at_rest_draws_nothing() -> void:
	await _assert_still_draws_nothing(await Fixtures.on_shelf(self, _device()))


func test_the_shelf_of_boxes_at_rest_draws_nothing_with_a_new_game_s_dot_on_its_middle_box() -> void:
	var device := _device()
	(device._plugin as DesktopPlugin).start_with_server_arrivals("ps2:1")
	var carousel := await Fixtures.on_shelf(self, device)
	await Fixtures.wait(self, func() -> bool: return not carousel._box_dots._drawn.is_empty())
	await _assert_still_draws_nothing(carousel)
	assert_bool(carousel._box_dots._drawn.is_empty()).is_false()


func test_a_game_brought_close_and_zoomed_at_rest_draws_nothing_nor_once_back_in_its_row() -> void:
	var carousel := await _carousel()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	for frame in 60:
		await await_idle_frame()
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_STICK)
	await _on(carousel, Carousel.Screen.GAME_CLOSE_UP)
	Input.action_press(&"label_zoom_in")
	for frame in 20:
		await await_idle_frame()
	Input.action_release(&"label_zoom_in")
	await _assert_still_draws_nothing(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _on(carousel, Carousel.Screen.GAMES)
	await _assert_still_draws_nothing(carousel)


func test_a_box_brought_close_and_zoomed_at_rest_draws_nothing_nor_once_back_on_the_shelf() -> void:
	var carousel := await Fixtures.on_shelf(self, _device())
	for frame in 60:
		await await_idle_frame()
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_STICK)
	await _on(carousel, Carousel.Screen.CLOSE_UP)
	Input.action_press(&"label_zoom_in")
	for frame in 20:
		await await_idle_frame()
	Input.action_release(&"label_zoom_in")
	await _assert_still_draws_nothing(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _on(carousel, Carousel.Screen.SHELF)
	await _assert_still_draws_nothing(carousel)


func test_while_a_game_of_the_server_downloads_only_the_marks_and_its_title_are_drawn_again() -> void:
	var carousel := await Fixtures.on_shelf(self, _device())
	for frame in 180:
		await await_idle_frame()
	# The box in the middle, only on the server or failed: asked for, the mark before its title and its line change.
	var asked := carousel._boxes.selected_game()
	assert_array([&"", &"failed"]).contains([carousel._states.of(asked).state])
	carousel.android.ask_downloads([asked])
	for frame in 3:
		await await_idle_frame()
	var drawn: Array[String] = []
	for item: CanvasItem in carousel.find_children("*", "CanvasItem", true, false):
		var path := str(carousel.get_path_to(item))
		item.draw.connect(func() -> void:
			if path not in drawn:
				drawn.append(path))
	var arranged: Array[int] = [0]
	carousel._boxes.arranged.connect(func() -> void: arranged[0] += 1)
	await Fixtures.wait(self, func() -> bool: return carousel._states.of(asked).done >= 20)
	drawn.sort()
	assert_array(drawn).is_equal(["BoxPill"])
	assert_int(arranged[0]).is_equal(0)


func test_once_a_notice_has_passed_the_games_screen_draws_nothing() -> void:
	var carousel := await _carousel()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	carousel._notice.tell(AndroidServices.ServerFetch.new({"title": "Okami", "platform_id": "ps2", "state": "ready"}))
	await Fixtures.wait(self, func() -> bool: return carousel._notice.visible)
	# It stays longer than a wait's four seconds.
	while not carousel._notice._told.is_empty():
		await await_idle_frame()
	await _assert_still_draws_nothing(carousel)


func test_a_game_put_in_moves_only_its_own_box_and_once_back_in_place_the_shelf_draws_nothing() -> void:
	var carousel := await Fixtures.on_shelf(self, _device())
	var boxes := carousel._boxes
	while carousel._states.of(boxes.selected_game()).state != &"ready":
		boxes.step(1)
		await Fixtures.wait(self, func() -> bool: return not boxes.is_settling())
	for frame in 30:
		await await_idle_frame()
	var standing: Dictionary[BoxPlace, Transform3D] = {}
	for place: BoxPlace in boxes._placed.values():
		standing[place] = place._view._at
	var put := boxes.selected_game()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(carousel._put_in.is_busy()).is_true()
	var middle := boxes._placed[boxes.selected_index()]
	var moved: Array[BoxPlace] = []
	while carousel._put_in.is_busy():
		for place: BoxPlace in standing:
			if place._view._at != standing[place] and place not in moved:
				moved.append(place)
		await await_idle_frame()
	assert_array(moved).is_equal([middle])
	assert_str(carousel._states.of(put).state).is_equal(&"put_in")
	await _assert_still_draws_nothing(carousel)


func test_the_shelf_of_boxes_at_rest_draws_nothing_with_its_ribbon_open_nor_with_what_it_keeps() -> void:
	var carousel := await Fixtures.on_shelf(self, _device())
	await Fixtures.joypad(self, JOY_BUTTON_DPAD_DOWN)
	assert_bool(carousel._box_search.is_open()).is_true()
	await _assert_still_draws_nothing(carousel)
	# Down again: by region; up closes keeping it.
	await Fixtures.joypad(self, JOY_BUTTON_DPAD_DOWN)
	await Fixtures.joypad(self, JOY_BUTTON_DPAD_UP)
	assert_bool(carousel._box_search.is_open()).is_false()
	assert_bool(carousel._box_search.is_filtered()).is_true()
	await _assert_still_draws_nothing(carousel)


func test_a_game_s_properties_keep_the_app_awake_for_the_way_back() -> void:
	var carousel := await _carousel()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	await Fixtures.action(self, &"open_properties")
	await _on(carousel, Carousel.Screen.PROPERTIES)
	carousel._resting.stays_awake = false
	carousel._resting._process(Resting.STILL_AFTER_S + Resting.STOPPING_S)
	assert_float(carousel._resting.pace).is_equal(1.0)
	assert_bool(OS.low_processor_usage_mode).is_false()


func test_the_form_editing_a_console_at_rest_draws_nothing() -> void:
	var carousel := await _carousel()
	await Fixtures.action(self, &"open_properties")
	assert_bool(await Fixtures.on(self, carousel, "AddConsole")).is_true()
	await _assert_still_draws_nothing(carousel)


func test_the_settings_at_rest_draw_nothing() -> void:
	var carousel := await _carousel()
	await Fixtures.action(self, &"open_settings")
	var menu: SettingsMenu = carousel.get_node("%Screens/Settings")
	await Fixtures.wait(self, func() -> bool: return menu.state == SettingsMenu.State.OPEN)
	await _assert_still_draws_nothing(carousel)


func test_the_form_adding_a_console_at_rest_draws_nothing() -> void:
	var carousel := await _carousel()
	await Fixtures.open_add_console(self, carousel)
	await _assert_still_draws_nothing(carousel)


func test_the_screen_without_a_console_at_rest_draws_nothing() -> void:
	var carousel := await _carousel({})
	assert_bool(await Fixtures.on(self, carousel, "NoConsole")).is_true()
	await _assert_still_draws_nothing(carousel)


func test_with_the_veil_moving_only_the_backdrop_is_drawn_again_at_rest() -> void:
	var carousel := await _carousel({"ps2": 3, "gc": 2}, true)
	var writers: Array[String] = ["Backdrop/Cyclorama"]
	assert_array(await _still_writers(carousel)).is_equal(writers)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _on(carousel, Carousel.Screen.GAMES)
	assert_array(await _still_writers(carousel)).is_equal(writers)


func test_with_the_veil_still_every_other_background_rests_drawing_nothing() -> void:
	for backdrop: StringName in [&"dark", &"light_grey", &"anthracite"]:
		var carousel := await _carousel({"ps2": 3, "gc": 2}, false, backdrop)
		assert_int(Backdrop.palette.scheme).is_equal(Backdrop.scheme_of(backdrop))
		await _assert_still_draws_nothing(carousel)
		await Fixtures.joypad(self, JOY_BUTTON_A)
		await _on(carousel, Carousel.Screen.GAMES)
		await _assert_still_draws_nothing(carousel)
		remove_child(carousel)


func test_with_the_veil_moving_the_form_editing_a_console_redraws_only_its_own_backdrop_not_the_one_behind() -> void:
	var carousel := await _carousel({"ps2": 3, "gc": 2}, true)
	await Fixtures.action(self, &"open_properties")
	assert_bool(await Fixtures.on(self, carousel, "AddConsole")).is_true()
	var own: Array[String] = [str(carousel.get_path_to(carousel.get_node("%Screens/AddConsole/Backdrop")))]
	assert_array(await _still_writers(carousel)).is_equal(own)

