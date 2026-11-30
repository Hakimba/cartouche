# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## A cartridge's colour: the finishes, the file keeping them, the model painted, and the colours chosen on a game's
## properties.

const Fixtures := preload("res://test/screens/fixtures.gd")
const CarouselFixtures := preload("res://test/carousel/fixtures.gd")
const STORE := "user://test-cartridge-colours.json"


func before_test() -> void:
	for path: String in [STORE, ShellColours.FILE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	for file in DirAccess.get_files_at("user://"):
		if file.contains(".unreadable-"):
			DirAccess.remove_absolute("user://".path_join(file))


func after() -> void:
	before_test()


func test_the_original_takes_no_flake_and_anything_unknown_is_the_original() -> void:
	assert_bool(ShellFinish.new(ShellFinish.ORIGINAL, true).flake).is_false()
	assert_bool(ShellFinish.new(&"gold", true).flake).is_true()
	assert_str(ShellFinish.new(&"chartreuse").colour).is_equal(ShellFinish.ORIGINAL)
	for data: Variant in [null, 3, "gold", {}, {"colour": 4}, {"colour": "gold", "flake": "yes"}]:
		var read := ShellFinish.from_dict(data)
		assert_bool(read.flake).is_false()
	assert_bool(ShellFinish.from_dict({"colour": "red", "flake": true}).equals(ShellFinish.new(&"red", true))).is_true()
	assert_array(ShellFinish.ids()).contains([&"original", &"gold", &"silver", &"black"])
	assert_str(String(ShellFinish.ids()[0])).is_equal("original")
	assert_str(String(ShellFinish.ids()[-1])).is_equal("custom")


func test_a_custom_colour_reads_back_to_the_255th_and_a_bad_code_mixes_the_default() -> void:
	var mixed := ShellFinish.new(ShellFinish.CUSTOM, true, Color(0.2, 0.71, 0.333))
	assert_that(mixed.paint()).is_equal(Color8(51, 181, 85))
	var read := ShellFinish.from_dict(JSON.parse_string(JSON.stringify(mixed.to_dict())))
	assert_bool(read.equals(mixed)).is_true()
	assert_bool(read.equals(ShellFinish.new(ShellFinish.CUSTOM, true, Color8(51, 181, 86)))).is_false()
	assert_str(mixed.described()).is_equal("Custom · #33B555 · Metallic flake")
	for code: Variant in [null, 7, "", "zzzzzz", "#33b555", "33b5551"]:
		var bad := ShellFinish.from_dict({"colour": "custom", "rgb": code})
		assert_that(bad.paint()).override_failure_message(str(code)).is_equal(ShellFinish.MIXED)
	# Only the custom colour cares for its mix.
	assert_bool(ShellFinish.new(&"red", false, Color.BLUE).equals(ShellFinish.new(&"red"))).is_true()
	assert_bool(ShellFinish.new(&"red").to_dict().has("rgb")).is_false()


func test_inv_15_each_cartridge_s_colour_reads_back_identical_and_the_original_leaves_no_entry() -> void:
	var random := CarouselFixtures.cases(15)
	var kept: Dictionary[String, ShellFinish] = {}
	var store := ShellColours.new(STORE)
	for game in 40:
		var id := "game-%d" % random.randi_range(0, 12)
		var colours := ShellFinish.ids()
		var mix := Color8(random.randi_range(0, 255), random.randi_range(0, 255), random.randi_range(0, 255))
		var finish := ShellFinish.new(colours[random.randi() % colours.size()], random.randf() < 0.5, mix)
		assert_bool(store.keep(id, finish)).is_true()
		kept[id] = finish
	var read := ShellColours.new(STORE)
	for id in kept:
		assert_bool(read.of(id).equals(kept[id])).override_failure_message(id).is_true()
	var stored: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(STORE))
	var games: Dictionary = stored["games"]
	for id: String in games:
		assert_bool(kept[id].is_original()).is_false()
	assert_bool(ShellColours.new(STORE).of("never-seen").is_original()).is_true()


func test_an_unreadable_file_means_every_cartridge_is_original_and_is_set_aside_not_overwritten() -> void:
	var file := FileAccess.open(STORE, FileAccess.WRITE)
	file.store_string("{not json")
	file.close()
	var store := ShellColours.new(STORE)
	assert_bool(store.of("a").is_original()).is_true()
	assert_bool(FileAccess.file_exists(STORE)).is_false()
	var aside: Array[String] = []
	for listed in DirAccess.get_files_at("user://"):
		if listed.begins_with("test-cartridge-colours.json.unreadable-"):
			aside.append(listed)
	assert_int(aside.size()).is_equal(1)
	assert_str(FileAccess.get_file_as_string("user://".path_join(aside[0]))).is_equal("{not json")
	assert_bool(store.keep("a", ShellFinish.new(&"blue"))).is_true()
	assert_str(String(ShellColours.new(STORE).of("a").colour)).is_equal("blue")


func test_a_cartridge_s_shell_is_painted_and_given_back_its_own_and_a_disc_is_never_painted() -> void:
	var cart_scene: PackedScene = load("res://carousel/media/n64_cart/n64_cart.tscn")
	var cart: LabelledModel = auto_free(LabelledModel.new(cart_scene))
	var shell: MeshInstance3D = cart.instance.get_node("Shell")
	var own := shell.get_active_material(0)
	assert_bool(cart.is_paintable()).is_true()
	cart.dirty = false
	cart.paint(ShellFinish.new(&"gold", true))
	assert_bool(cart.dirty).is_true()
	var painted: ShaderMaterial = shell.get_active_material(0)
	assert_object(painted.shader).is_same(load("res://carousel/models/flake.gdshader"))
	assert_float(painted.get_shader_parameter(&"flake")).is_equal(1.0)
	assert_that(painted.get_shader_parameter(&"albedo")).is_equal(ShellFinish.COLOURS[&"gold"])
	# Faded, it fades in its paint.
	cart._fade.apply(0.5)
	var fading: ShaderMaterial = shell.get_active_material(0)
	assert_object(fading.shader).is_same(load("res://carousel/models/flake_fading.gdshader"))
	assert_that(fading.get_shader_parameter(&"albedo")).is_equal(ShellFinish.COLOURS[&"gold"])
	cart._fade.apply(0.0)
	cart.paint(ShellFinish.new(&"red"))
	assert_object(shell.get_active_material(0)).is_same(painted)
	assert_float(painted.get_shader_parameter(&"flake")).is_equal(0.0)
	cart.paint(ShellFinish.new(ShellFinish.CUSTOM, false, Color8(10, 200, 30)))
	assert_that(painted.get_shader_parameter(&"albedo")).is_equal(Color8(10, 200, 30))
	cart.paint(ShellFinish.new())
	assert_object(shell.get_active_material(0)).is_same(own)
	var disc_scene: PackedScene = load("res://carousel/media/ps2_dvd/ps2_dvd.tscn")
	var disc: LabelledModel = auto_free(LabelledModel.new(disc_scene))
	assert_bool(disc.is_paintable()).is_false()
	var disc_shell := disc.instance.get_node_or_null("Shell") as MeshInstance3D
	var disc_own := disc_shell.get_active_material(0) if disc_shell else null
	disc.paint(ShellFinish.new(&"gold", true))
	assert_bool(disc.finish.is_original()).is_true()
	if disc_shell:
		assert_object(disc_shell.get_active_material(0)).is_same(disc_own)


## The carousel on the games of [param platform], three of them.
func _on_games(platform := "n64") -> Carousel:
	var device := Fixtures.past_first_launch(self, {platform: 3})
	var carousel := await Fixtures.shown(self, device)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	return carousel


func _shell(carousel: Carousel) -> ShellFinish:
	return carousel._properties._lent.finish if carousel._properties._lent else ShellFinish.new()


func test_a_cartridge_s_properties_offer_its_colour_each_shown_at_once_B_puts_back_its_own_A_keeps_one() -> void:
	var carousel := await _on_games()
	var properties := carousel._properties
	var id := carousel._row.selected_game().id
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	assert_bool(properties._colour_line.visible).is_true()
	assert_str(properties._colour_line.text).is_equal("Original")
	await Fixtures.action(self, &"ui_down")
	await Fixtures.action(self, &"ui_down")
	assert_object(Fixtures.focus(self)).is_same(properties._colour_line)
	# Nothing further down.
	await Fixtures.action(self, &"ui_down")
	assert_object(Fixtures.focus(self)).is_same(properties._colour_line)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.COLOURING)
	assert_object(Fixtures.focus(self)).is_same(properties._swatches)
	assert_object(properties._staging).is_same(DiscProperties._on_colouring)
	await Fixtures.action(self, &"ui_right")
	assert_bool(_shell(carousel).equals(ShellFinish.new(&"gold"))).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_X)
	assert_bool(_shell(carousel).equals(ShellFinish.new(&"gold", true))).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	assert_bool(_shell(carousel).is_original()).is_true()
	assert_object(Fixtures.focus(self)).is_same(properties._colour_line)
	assert_bool(carousel._row.shells.of(id).is_original()).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	await Fixtures.action(self, &"ui_right")
	await Fixtures.action(self, &"ui_right")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var silver := ShellFinish.new(&"silver", true)
	assert_bool(carousel._row.shells.of(id).equals(silver)).is_true()
	assert_bool(ShellColours.new(ShellColours.FILE).of(id).equals(silver)).is_true()
	assert_str(properties._colour_line.text).is_equal("Silver · Metallic flake")
	assert_object(Fixtures.focus(self)).is_same(properties._colour_line)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.GAMES)
	# Back in its row, the cartridge keeps its colour.
	var place: ShelfPlace = carousel._row._placed[carousel._row.selected_index()]
	assert_bool(place.shown.finish.equals(silver)).is_true()


func test_the_last_swatch_mixes_a_colour_of_the_user_s_own_on_red_green_and_blue_bars() -> void:
	var carousel := await _on_games()
	var properties := carousel._properties
	var swatches := properties._swatches
	var id := carousel._row.selected_game().id
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	properties._colour_line.grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	# Round from the original to the last swatch, the custom colour, shown at once.
	await Fixtures.action(self, &"ui_left")
	assert_str(String(swatches.chosen().colour)).is_equal("custom")
	assert_bool(_shell(carousel).equals(ShellFinish.new(ShellFinish.CUSTOM))).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(swatches.picking).is_true()
	assert_int(properties._step).is_equal(DiscProperties.Step.COLOURING)
	# Red up three, then green down one: each step on the cartridge.
	for press in 3:
		await Fixtures.action(self, &"ui_right")
	await Fixtures.action(self, &"ui_down")
	await Fixtures.action(self, &"ui_left")
	var mix := ShellFinish.MIXED
	var expected := Color8(mix.r8 + 3, mix.g8 - 1, mix.b8)
	assert_that(_shell(carousel).paint()).is_equal(expected)
	# B goes back to the swatches, the mix kept on the last; A there mixes again, and A in the mixer keeps it.
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_bool(swatches.picking).is_false()
	assert_int(properties._step).is_equal(DiscProperties.Step.COLOURING)
	assert_that(swatches.chosen().paint()).is_equal(expected)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(swatches.picking).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	var kept := ShellFinish.new(ShellFinish.CUSTOM, false, expected)
	assert_bool(carousel._row.shells.of(id).equals(kept)).is_true()
	assert_bool(ShellColours.new(ShellColours.FILE).of(id).equals(kept)).is_true()
	assert_str(properties._colour_line.text).is_equal("Custom · #%s" % expected.to_html(false).to_upper())
	# Opened again, the colours start on it, the bars on its mix.
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_that(swatches.chosen().paint()).is_equal(expected)
	assert_bool(swatches.picking).is_false()


func test_a_disc_s_properties_have_no_colour_and_the_name_is_their_last_line() -> void:
	var carousel := await _on_games("ps2")
	var properties := carousel._properties
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	assert_bool(properties._colour_line.visible).is_false()
	await Fixtures.action(self, &"ui_down")
	await Fixtures.action(self, &"ui_down")
	assert_object(Fixtures.focus(self)).is_same(properties._name)


func test_inv_20_whatever_is_pressed_on_a_cartridge_s_colours_the_properties_settle_on_one_whole_screen() -> void:
	var random := CarouselFixtures.cases(64)
	var carousel := await _on_games()
	var properties := carousel._properties
	var presses: Array[JoyButton] = [JOY_BUTTON_A, JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_X, JOY_BUTTON_B,
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]
	var seen: Dictionary[int, bool] = {}
	for attempt in 30:
		# Every other attempt starts on the colours, rarely reached by chance.
		if attempt % 2 == 1 and properties._step == DiscProperties.Step.PROPERTIES:
			properties._colour_line.grab_focus()
			await Fixtures.joypad(self, JOY_BUTTON_A)
			await Fixtures.settled(self, carousel)
		for press in random.randi_range(1, 4):
			await Fixtures.joypad(self, presses[random.randi() % presses.size()])
			for frame in random.randi_range(0, 8):
				await await_idle_frame()
		await Fixtures.settled(self, carousel)
		var step := properties._step
		seen[step] = true
		var focused := Fixtures.focus(self)
		if step == DiscProperties.Step.COLOURING:
			assert_object(focused).is_same(properties._swatches)
			assert_bool(properties._properties.visible).is_false()
			assert_float(properties._colours.modulate.a).is_equal(1.0)
			assert_bool(_shell(carousel).equals(properties._swatches.chosen())).is_true()
		else:
			assert_bool(properties._colours.visible).is_false()
		if step == DiscProperties.Step.PROPERTIES:
			assert_bool(focused in [properties._zone, properties._name, properties._colour_line]).is_true()
			assert_bool(_shell(carousel).equals(carousel._row.shells.of(carousel._row.selected_game().id))).is_true()
		if carousel.screen() == Carousel.Screen.CONSOLES:
			await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
		if is_failure():
			return
	assert_bool(seen.has(DiscProperties.Step.COLOURING)).is_true()


## The left stick moved to [param value] along [param axis], through the whole input path, then a frame.
func _stick(axis: JoyAxis, value: float) -> void:
	var motion := InputEventJoypadMotion.new()
	motion.axis = axis
	motion.axis_value = value
	Input.parse_input_event(motion)
	Input.flush_buffered_events()
	await _frames(1)


## [param count] frames of the game, each 1/60 s of its time (the tests run at a fixed rate).
func _frames(count: int) -> void:
	for frame in count:
		await await_idle_frame()


func test_a_stick_held_keeps_going_along_the_swatches_and_a_bar_faster_and_faster_and_stops_when_let_go() -> void:
	var carousel := await _on_games()
	var properties := carousel._properties
	var swatches := properties._swatches
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	properties._colour_line.grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	# Held right, the focus goes on along the row, and stops at its end rather than going round.
	await _stick(JOY_AXIS_LEFT_X, 1.0)
	assert_int(swatches.focused).is_equal(1)
	await _frames(60)
	assert_int(swatches.focused).is_greater(2)
	await _frames(240)
	assert_int(swatches.focused).is_equal(ShellFinish.ids().size() - 1)
	await _stick(JOY_AXIS_LEFT_X, 0.0)
	# On the last, the mixer; the stick held left takes red down on and on, a little at first, then faster.
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(swatches.picking).is_true()
	var red := swatches.mixed.r8
	await _stick(JOY_AXIS_LEFT_X, -1.0)
	assert_int(swatches.mixed.r8).is_equal(red - 1)
	await _frames(60)
	var after_a_second := swatches.mixed.r8
	assert_int(after_a_second).is_less(red - 2)
	await _frames(60)
	assert_int(after_a_second - swatches.mixed.r8).is_greater(red - 1 - after_a_second)
	# Let go, it stops; held down, the stick goes to the next bar and on to the last, where it stays.
	await _stick(JOY_AXIS_LEFT_X, 0.0)
	var let_go := swatches.mixed
	await _frames(60)
	assert_that(swatches.mixed).is_equal(let_go)
	await _stick(JOY_AXIS_LEFT_Y, 1.0)
	await _frames(120)
	assert_int(swatches.channel).is_equal(2)
	await _stick(JOY_AXIS_LEFT_Y, 0.0)
	assert_bool(_shell(carousel).equals(swatches.chosen())).is_true()
