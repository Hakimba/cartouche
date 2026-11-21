# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## A game's properties: its disc staged in the middle under the light, its label and its name to
## pick, and the images its label can show.

const Fixtures := preload("res://test/screens/fixtures.gd")
const CarouselFixtures := preload("res://test/carousel/fixtures.gd")
const IMAGES := "user://test-labels"

## The images every game can show, as the art sources list them: two downloaded, one to come.
var _variants: Array[Dictionary] = []
## Where the two downloaded ones are.
var _red := ""
var _blue := ""
## Whether [method _deeper] goes to the name next time, rather than to the images.
var _to_name := false


func after() -> void:
	for file in DirAccess.get_files_at(IMAGES):
		DirAccess.remove_absolute(IMAGES.path_join(file))


func before() -> void:
	DirAccess.make_dir_recursive_absolute(IMAGES)
	for region: String in ["Europe", "North America"]:
		var image := Image.create_empty(32, 32, false, Image.FORMAT_RGB8)
		image.fill(Color.RED if region == "Europe" else Color.BLUE)
		var path := IMAGES.path_join(region + ".png")
		image.save_png(path)
		_variants.append(_scan(region, ProjectSettings.globalize_path(path)))
	_red = _variants[0]["path"]
	_blue = _variants[1]["path"]
	_variants.append(_scan("Japan"))


## An image as the plugin lists it, at [param path] when downloaded.
func _scan(region: String, path := "", source := "launchbox") -> Dictionary:
	var listed := {"region": region, "source": source,
		"source_name": "ScreenScraper" if source == "screenscraper" else "LaunchBox"}
	if path:
		listed["path"] = path
	return listed


## A device past its first launch with three PS2 games, each with [param variants] (the usual
## ones by default), its carousel on the games screen.
func _on_games(variants: Array[Dictionary] = _variants) -> Array:
	var device := Fixtures.past_first_launch(self, {"ps2": 3})
	device.variants = variants
	var carousel := await Fixtures.shown(self, device)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	return [carousel, device]


func _cards(carousel: Carousel) -> Array[LabelCard]:
	var chooser := carousel._properties._chooser
	var cards: Array[LabelCard] = []
	cards.assign(chooser._cards.get_children() + chooser._strip.own.get_children())
	return cards


## The part of its label texture the selected game shows.
func _window(carousel: Carousel) -> Vector4:
	var row := carousel._row
	var place: ShelfPlace = row._placed[row.selected_index()]
	var label: ShaderMaterial = place.shown._label_mesh.get_active_material(0)
	return label.get_shader_parameter(&"label_window")


## The label the selected game shows now.
func _label(carousel: Carousel) -> Texture2D:
	var row := carousel._row
	var place: ShelfPlace = row._placed[row.selected_index()]
	var label: ShaderMaterial = place.shown._label_mesh.get_active_material(0)
	return label.get_shader_parameter(&"label_texture")


func test_an_image_of_each_source_is_offered_and_the_one_chosen_is_remembered_with_its_source() -> void:
	var both: Array[Dictionary] = [_scan("Europe", _blue, "screenscraper"), _scan("Europe", _red), _scan("Japan")]
	var setup := await _on_games(both)
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var game := carousel._row.selected_game()
	game.has_label_region = true
	game.label_region = "Europe"
	game.label_source = "launchbox"
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	assert_array(cards.map(func(card: LabelCard) -> String: return card.region)).contains_exactly(["Europe", "Europe", "Japan", ""])
	# The focus on the image chosen: the region's scan, not its texture.
	assert_object(Fixtures.focus(self)).is_same(cards[1])
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready() and cards[1].is_ready())
	assert_object(cards[0].label).is_not_same(cards[1].label)
	# The scan still to come is not ready; the user's own picture, apart on the left, is.
	assert_bool(cards[2].is_ready()).is_false()
	assert_bool(cards[3].own and cards[3].is_ready()).is_true()
	# Right goes no further than the last image; left from the first one reaches the own card, and right comes back.
	for move: Array in [[&"ui_right", 2], [&"ui_right", 2], [&"ui_left", 1], [&"ui_left", 0], [&"ui_left", 3],
			[&"ui_left", 3], [&"ui_right", 0]]:
		var way: StringName = move[0]
		var landed: int = move[1]
		await Fixtures.action(self, way)
		assert_object(Fixtures.focus(self)).is_same(cards[landed])
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.chosen_labels).contains_exactly(["screenscraper/Europe"])
	assert_str(game.label_region).is_equal("Europe")
	assert_str(game.label_source).is_equal("screenscraper")


func test_each_image_picked_shows_on_the_disc_at_once_B_brings_back_the_label_it_had_and_A_keeps_it_with_its_region() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	var own := _label(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready() and cards[1].is_ready())
	assert_object(_label(carousel)).is_same(cards[0].label)
	await Fixtures.action(self, &"ui_right")
	assert_object(_label(carousel)).is_same(cards[1].label)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_object(_label(carousel)).is_same(own)
	assert_object(Fixtures.focus(self)).is_same(carousel._properties._zone)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	cards = _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[1].is_ready())
	var picked := cards[1].label
	await Fixtures.action(self, &"ui_right")
	# Pressed again while the plugin keeps it: nothing more.
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.chosen_labels).contains_exactly(["launchbox/North America"])
	assert_object(_label(carousel)).is_same(picked)
	assert_bool(carousel._row.selected_game().has_label_region).is_true()
	assert_str(carousel._row.selected_game().label_region).is_equal("North America")
	assert_str(carousel._row.selected_game().label_source).is_equal("launchbox")
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	assert_object(Fixtures.focus(self)).is_same(carousel._properties._zone)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.GAMES)
	assert_object(_label(carousel)).is_same(picked)


func test_an_image_still_to_come_cannot_be_kept_and_one_that_could_not_be_is_told() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var told: Array[String] = []
	carousel._properties.choice_failed.connect(func() -> void: told.append("failed"))
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	_cards(carousel)[2].grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_array(device.chosen_labels).is_empty()
	device.answers[Fixtures.Request.CHOOSE_LABEL] = Fixtures.Answer.FAILS
	var first := _cards(carousel)[0]
	await Fixtures.wait(self, func() -> bool: return first.is_ready())
	first.grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.chosen_labels).contains_exactly(["launchbox/Europe"])
	assert_int(told.size()).is_equal(1)
	assert_object(Fixtures.focus(self)).is_same(first)
	assert_object(_label(carousel)).is_same(first.label)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.LABELS)
	assert_bool(carousel._row.selected_game().has_label_region).is_false()


func test_an_image_tapped_while_the_plugin_answers_for_another_is_not_asked_for() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	device.answers[Fixtures.Request.CHOOSE_LABEL] = Fixtures.Answer.HELD
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready() and cards[1].is_ready())
	cards[0].grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_array(device.chosen_labels).contains_exactly(["launchbox/Europe"])
	await Fixtures.touch(self, [cards[1].get_global_rect().get_center()])
	assert_array(device.chosen_labels).contains_exactly(["launchbox/Europe"])
	device.release()
	await Fixtures.settled(self, carousel)
	assert_array(device.chosen_labels).contains_exactly(["launchbox/Europe"])


func test_a_game_with_no_image_by_region_says_so_offers_only_the_user_s_own_picture_and_B_goes_back() -> void:
	var carousel: Carousel = (await _on_games([]))[0]
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(_cards(carousel).size()).is_equal(1)
	assert_bool(_cards(carousel)[0].own).is_true()
	assert_object(Fixtures.focus(self)).is_same(_cards(carousel)[0])
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_object(Fixtures.focus(self)).is_same(carousel._properties._zone)


func test_A_and_B_pressed_while_the_images_are_listed_do_nothing() -> void:
	var carousel: Carousel = (await _on_games())[0]
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.LABELS)
	assert_int(_cards(carousel).size()).is_equal(4)
	assert_bool(carousel._properties._labels.visible).is_true()
	assert_bool(carousel._properties._properties.visible).is_false()


func test_B_during_opening_reverses_to_the_games() -> void:
	var carousel: Carousel = (await _on_games())[0]
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_int(carousel.screen()).is_equal(Carousel.Screen.GAMES)
	assert_float(carousel._row.standing().amount).is_equal(0.0)
	assert_bool(carousel._properties.visible).is_false()


func test_the_game_back_from_its_properties_is_drawn_by_the_row_in_the_frame_its_properties_go() -> void:
	var carousel: Carousel = (await _on_games())[0]
	var row := carousel._row
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	var drawn: Array[bool] = []
	carousel._properties.closed.connect(func() -> void:
		var place: ShelfPlace = row._placed[row.selected_index()]
		drawn.append(place.media_view.visible and place.shown.get_parent() == place.media_view.holder()))
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_array(drawn).contains_exactly([true])


func test_a_floating_game_comes_back_from_its_properties_to_where_it_floats_now() -> void:
	var carousel: Carousel = (await _on_games())[0]
	var row := carousel._row
	row.games_float = true
	row._pose_s = 0.0
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	# Half a float later, it is at its highest in the row.
	row._pose_s = PI / 1.6
	var landed: Array[Transform3D] = []
	carousel._properties.closed.connect(func() -> void: landed.append(carousel._properties._travel_stand))
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_int(landed.size()).is_equal(1)
	assert_float(landed[0].origin.distance_to(row.selected_stand().origin)).is_less(0.01)


func test_the_game_s_own_image_arriving_while_another_is_shown_waits_until_it_is_put_back() -> void:
	var carousel: Carousel = (await _on_games())[0]
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var first := _cards(carousel)[0]
	await Fixtures.wait(self, func() -> bool: return first.is_ready())
	var game := carousel._row.selected_game()
	var arrived := ImageTexture.create_from_image(Image.create_empty(8, 8, false, Image.FORMAT_RGB8))
	carousel._art.add(AndroidServices.Art.new({"game_id": game.id, "path": "unused"}), arrived)
	assert_object(_label(carousel)).is_same(first.label)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_object(_label(carousel)).is_same(arrived)


## The picture of the user's own just kept, read only once the images are shown again (a slow read), takes nothing
## from them: the disc keeps the card in focus, then the picture being framed, which the stick still moves.
func test_a_picture_kept_and_read_late_leaves_the_disc_to_the_card_in_focus_and_to_the_picture_framed() -> void:
	var carousel: Carousel = (await _on_games())[0]
	var chooser := carousel._properties._chooser
	var game := carousel._row.selected_game()
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready())
	assert_object(Fixtures.focus(self)).is_same(cards[0])
	chooser.framed_game = game.id
	carousel._art.loaded.emit(game.id)
	assert_object(_label(carousel)).is_same(cards[0].label)
	await Fixtures.action(self, &"ui_left")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.FRAMING)
	var framed := _label(carousel)
	chooser.framed_game = game.id
	carousel._art.loaded.emit(game.id)
	assert_object(_label(carousel)).is_same(framed)
	assert_object(chooser._picture_texture).is_not_null()


## A finger on a card while the cards leave neither previews it nor leaves its image on the game: back on the
## properties, and in the row, the game shows its own label.
func test_a_card_touched_while_the_cards_leave_leaves_the_game_its_own_label() -> void:
	var carousel: Carousel = (await _on_games())[0]
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	var own := _label(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready() and cards[1].is_ready())
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_bool(carousel._properties._busy).is_true()
	await Fixtures.touch(self, [cards[1].get_global_transform_with_canvas() * (cards[1].size / 2.0)])
	await Fixtures.settled(self, carousel)
	assert_object(_label(carousel)).is_same(own)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.GAMES)
	await Fixtures.settled(self, carousel)
	assert_object(_label(carousel)).is_same(own)


func test_an_image_arriving_after_the_list_can_be_shown_and_kept_and_one_that_failed_cannot() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var game := carousel._row.selected_game()
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	# Before the list is answered: kept for when the card comes.
	device.arrive(game.id, "North America", _blue)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[1].is_ready())
	cards[2].grab_focus()
	device.arrive("ps2/another", "Japan", _red)
	device.arrive(game.id, "Japan", "", &"offline")
	for frame in 10:
		await await_idle_frame()
	assert_bool(cards[2].is_ready()).is_false()
	assert_float(cards[2].modulate.a).is_less(1.0)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_array(device.chosen_labels).is_empty()
	device.arrive(game.id, "Japan", _red)
	await Fixtures.wait(self, func() -> bool: return cards[2].is_ready())
	assert_object(_label(carousel)).is_same(cards[2].label)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.chosen_labels).contains_exactly(["launchbox/Japan"])
	# Late, once the images are gone: nothing happens.
	device.arrive(game.id, "Europe", _red)
	await await_idle_frame()


## From where the properties of [param carousel] settled, one screen deeper: the properties, the
## images or the keyboard of its name (in turn), the framing of the user's own picture.
func _deeper(carousel: Carousel) -> void:
	match carousel._properties._step:
		DiscProperties.Step.CLOSED:
			await Fixtures.joypad(self, JOY_BUTTON_X)
		DiscProperties.Step.PROPERTIES:
			_to_name = not _to_name
			await Fixtures.action(self, &"ui_down" if _to_name else &"ui_up")
			await Fixtures.joypad(self, JOY_BUTTON_A)
		DiscProperties.Step.LABELS:
			for card in _cards(carousel):
				if (Fixtures.focus(self) as LabelCard).own:
					break
				await Fixtures.action(self, &"ui_left")
			await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)


func test_inv_20_whatever_is_pressed_and_when_the_properties_settle_on_one_whole_screen() -> void:
	var random := CarouselFixtures.cases(71)
	var carousel: Carousel = (await _on_games())[0]
	var properties := carousel._properties
	# A and X twice as likely: they lead deeper.
	var presses: Array[JoyButton] = [JOY_BUTTON_A, JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_X, JOY_BUTTON_B,
		JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT,
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_START]
	var seen: Dictionary[int, bool] = {}
	_to_name = false
	for attempt in 36:
		# Every third attempt first goes one screen deeper, so that the framing, rarely reached by
		# chance, is pressed on too.
		if attempt % 3 == 2:
			await _deeper(carousel)
		for press in random.randi_range(1, 4):
			# The images read first, as each frame of a person's press would find them.
			await Fixtures.wait(self, func() -> bool:
				return properties._chooser._reader.is_idle() and properties._chooser._picture_reader.is_idle())
			await Fixtures.joypad(self, presses[random.randi() % presses.size()])
			for frame in random.randi_range(0, 8):
				await await_idle_frame()
		await Fixtures.settled(self, carousel)
		var step := properties._step
		seen[step] = true
		var staged := carousel.screen() == Carousel.Screen.PROPERTIES
		assert_bool(staged).is_equal(step != DiscProperties.Step.CLOSED)
		assert_float(carousel._row.standing().amount).is_equal(1.0 if staged else 0.0)
		# The consoles screen hides the shelf itself.
		if carousel.screen() != Carousel.Screen.CONSOLES:
			assert_float(carousel._row.neighbours).is_equal(0.0 if staged else 1.0)
		assert_bool(properties.visible).is_equal(staged)
		assert_bool(carousel._pill.visible).is_equal(not staged)
		var focused := Fixtures.focus(self)
		match step:
			DiscProperties.Step.PROPERTIES:
				assert_object(properties._staging).is_same(properties._on_properties)
				assert_bool(properties._labels.visible or properties._framing_screen.visible).is_false()
				assert_float(properties._properties.modulate.a).is_equal(1.0)
				assert_bool(focused in [properties._zone, properties._name]).is_true()
			DiscProperties.Step.LABELS:
				assert_object(properties._staging).is_same(DiscProperties._on_labels)
				assert_bool(properties._properties.visible).is_false()
				assert_bool(properties._framing_screen.visible).is_false()
				assert_float(properties._labels.modulate.a).is_equal(1.0)
				assert_bool(focused is LabelCard).is_true()
			DiscProperties.Step.FRAMING:
				assert_object(properties._staging).is_same(DiscProperties._on_framing)
				assert_bool(properties._properties.visible or properties._labels.visible).is_false()
				assert_float(properties._framing_screen.modulate.a).is_equal(1.0)
				assert_object(focused).is_null()
				assert_object(_label(carousel)).is_same(properties._chooser._picture_texture)
				var framed := properties._chooser._framing.window(properties._chooser._picture.size)
				assert_vector(_window(carousel)).is_equal_approx(
					Vector4(framed.position.x, framed.position.y, framed.size.x, framed.size.y), Vector4.ONE * 0.0001)
			DiscProperties.Step.NAMING:
				assert_object(properties._staging).is_same(DiscProperties._on_naming)
				assert_bool(properties._properties.visible or properties._labels.visible or properties._framing_screen.visible).is_false()
				assert_float(properties._naming.modulate.a).is_equal(1.0)
				assert_bool(focused is Button and properties._naming._keyboard.is_ancestor_of(focused)).is_true()
				var naming := properties._naming
				if naming._typed:
					# The name with its caret, from the first character that keeps the caret in view.
					assert_bool(naming._typed.insert(naming._caret, "|").ends_with(naming._field.text)).is_true()
					assert_str(naming._field.text).contains("|")
				else:
					assert_str(naming._field.text).is_equal(carousel._row.selected_game().own_title())
		if step != DiscProperties.Step.NAMING:
			assert_bool(properties._naming.visible).is_false()
		# Outside the framing, the label shows its texture covering it (the kept picture, once read,
		# too): whole one way, centred.
		if step != DiscProperties.Step.FRAMING and properties._chooser.framed_game == "":
			var shown := _window(carousel)
			assert_bool(is_equal_approx(shown.z, 1.0) or is_equal_approx(shown.w, 1.0)).is_true()
			assert_vector(Vector2(shown.x + shown.z / 2.0, shown.y + shown.w / 2.0)).is_equal_approx(Vector2.ONE * 0.5, Vector2.ONE * 0.0001)
		if carousel.screen() == Carousel.Screen.CONSOLES:
			await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
		# The first broken case is enough to tell.
		if is_failure():
			return
	# Every screen was reached.
	assert_int(seen.size()).is_equal(5)


## On the cards of [param carousel]'s selected game, the focus on the user's own picture.
func _on_own_card(carousel: Carousel) -> void:
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	for move in 3:
		await Fixtures.action(self, &"ui_left")
	assert_bool((Fixtures.focus(self) as LabelCard).own).is_true()


func test_on_a_cartridge_the_user_s_own_picture_is_framed_and_kept_at_its_label_s_proportions() -> void:
	var device := Fixtures.past_first_launch(self, {"gba": 3})
	device.variants = _variants
	var carousel := Fixtures.fresh_carousel(self, device)
	await Fixtures.wait(self, func() -> bool: return carousel.is_shown())
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	await _on_own_card(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.FRAMING)
	# On a picture 64 by 48, the cartridge's label takes its full width, 32 tall in the middle.
	var proportion := carousel._row.selected_label_proportion()
	# Within a pixel of it: the label covers its face with it.
	assert_vector(_window(carousel)).is_equal_approx(Vector4(0.0, 8.0 / 48.0, 1.0, 32.0 / 48.0), Vector4.ONE * 0.025)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.kept_framings).is_equal([{"zoom": 1.0, "centre": Vector2(0.5, 0.5), "proportion": proportion}])


func test_the_stick_and_L1_R1_frame_the_picture_and_A_keeps_it_as_framed() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var properties := carousel._properties
	var game := carousel._row.selected_game()
	var shown := _label(carousel)
	await _on_own_card(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	# B first: back to the cards, nothing kept, the label it had.
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.LABELS)
	assert_bool((Fixtures.focus(self) as LabelCard).own).is_true()
	assert_object(_label(carousel)).is_same(shown)
	assert_array(device.kept_framings).is_empty()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	for held: StringName in [&"label_zoom_in", &"ui_right"]:
		await Fixtures.hold(self, held)
		for frame in 30:
			await await_idle_frame()
		await Fixtures.hold(self, held, false)
	var framing := properties._chooser._framing
	assert_float(framing.zoom).is_greater(1.0)
	# The picture follows the stick: pushed right, the label shows more of its left.
	assert_float(framing.centre.x).is_less(0.5)
	# The disc shows the square kept, as it moves.
	var framed := framing.window(properties._chooser._picture.size)
	assert_vector(_window(carousel)).is_equal_approx(
		Vector4(framed.position.x, framed.position.y, framed.size.x, framed.size.y), Vector4.ONE * 0.0001)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.kept_framings).is_equal([{"zoom": framing.zoom, "centre": framing.centre, "proportion": 1.0}])
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	assert_object(Fixtures.focus(self)).is_same(properties._zone)
	assert_bool(game.label_own and not game.has_label_region).is_true()
	# The picture as framed shows until the kept image is read, then the kept image.
	await Fixtures.wait(self, func() -> bool: return properties._chooser.framed_game == "")
	assert_object(_label(carousel)).is_same(carousel._art.texture(game))
	# The kept image, 64 by 48 here, covers the disc's label: its middle square.
	assert_vector(_window(carousel)).is_equal_approx(Vector4(0.125, 0.0, 0.75, 1.0), Vector4.ONE * 0.0001)


func test_a_picture_that_cannot_be_read_brings_the_cards_back_and_is_told() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var told: Array[String] = []
	carousel._properties.choice_failed.connect(func() -> void: told.append("failed"))
	device.answers[Fixtures.Request.PICK_LABEL_PICTURE] = Fixtures.Answer.FAILS
	device.picture_failure = &"unreadable_image"
	await _on_own_card(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(told.size()).is_equal(1)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.LABELS)
	assert_object(carousel._properties._staging).is_same(DiscProperties._on_labels)


func test_the_picker_closed_without_a_picture_brings_the_cards_back_and_is_no_failure() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var told: Array[String] = []
	carousel._properties.choice_failed.connect(func() -> void: told.append("failed"))
	device.answers[Fixtures.Request.PICK_LABEL_PICTURE] = Fixtures.Answer.FAILS
	await _on_own_card(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.LABELS)
	assert_float(carousel._properties._labels.modulate.a).is_equal(1.0)
	assert_bool((Fixtures.focus(self) as LabelCard).own).is_true()
	assert_array(told).is_empty()


func test_a_picture_that_cannot_be_kept_is_told_and_its_framing_stays() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var told: Array[String] = []
	carousel._properties.choice_failed.connect(func() -> void: told.append("failed"))
	device.answers[Fixtures.Request.KEEP_OWN_LABEL] = Fixtures.Answer.FAILS
	await _on_own_card(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var framing := carousel._properties._chooser._framing
	var shown := _window(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(told.size()).is_equal(1)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.FRAMING)
	assert_bool(carousel._row.selected_game().label_own).is_false()
	assert_object(carousel._properties._chooser._framing).is_same(framing)
	assert_vector(_window(carousel)).is_equal(shown)
	# A again tries again, as framed.
	device.answers.erase(Fixtures.Request.KEEP_OWN_LABEL)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(device.kept_framings.size()).is_equal(2)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.PROPERTIES)


## The keyboard of [param carousel]'s selected game's name, open; the caret taken to the name's end with R1
## when [param at_end].
func _on_keyboard(carousel: Carousel, at_end := true) -> void:
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.action(self, &"ui_down")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	if at_end:
		for letter in carousel._properties._naming.typed():
			await Fixtures.joypad(self, JOY_BUTTON_RIGHT_SHOULDER)


func test_X_Y_and_the_keys_type_the_name_and_Start_keeps_it_everywhere_it_shows() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var properties := carousel._properties
	var game := carousel._row.selected_game()
	var title := game.title
	await _on_keyboard(carousel, false)
	# The caret before the name's first letter, R1 and L1 moving it through the name.
	assert_str(properties._naming._field.text).is_equal("|" + title)
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_SHOULDER)
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_SHOULDER)
	await Fixtures.joypad(self, JOY_BUTTON_LEFT_SHOULDER)
	assert_str(properties._naming._field.text).is_equal(title.insert(1, "|"))
	assert_object(Fixtures.focus(self)).is_same(properties._naming._keyboard.first_letter())
	for letter in title:
		await Fixtures.joypad(self, JOY_BUTTON_RIGHT_SHOULDER)
	for letter in title:
		await Fixtures.joypad(self, JOY_BUTTON_X)
	# Empty: the title it takes back shows, faded, and the next letter is a capital.
	assert_str(properties._naming._field.text).is_equal(title)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_Y)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_str(properties._naming._field.text).is_equal("Aa A|")
	await Fixtures.joypad(self, JOY_BUTTON_START)
	await Fixtures.settled(self, carousel)
	assert_array(device.names_given).is_equal(["Aa A"])
	assert_bool(game.title == "Aa A" and game.has_original_title and game.original_title == title).is_true()
	assert_str(properties._name.text).is_equal("Aa A")
	assert_object(Fixtures.focus(self)).is_same(properties._name)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_str(carousel._title.text).is_equal("Aa A")


func test_B_on_the_keyboard_leaves_the_name_as_it_was() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var title := carousel._row.selected_game().title
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_array(device.names_given).is_empty()
	assert_str(carousel._row.selected_game().title).is_equal(title)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	assert_object(Fixtures.focus(self)).is_same(carousel._properties._name)


func test_a_blank_name_gives_the_game_its_own_title_back() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var game := carousel._row.selected_game()
	var title := game.title
	game.has_original_title = true
	game.original_title = title
	game.title = "Mine"
	await _on_keyboard(carousel)
	for letter in "Mine":
		await Fixtures.joypad(self, JOY_BUTTON_X)
	assert_str(carousel._properties._naming._field.text).is_equal(title)
	await Fixtures.joypad(self, JOY_BUTTON_START)
	await Fixtures.settled(self, carousel)
	assert_array(device.names_given).is_equal([""])
	assert_str(game.title).is_equal(title)
	assert_bool(game.has_original_title).is_false()


func test_a_name_that_cannot_be_kept_is_told_and_the_keyboard_stays() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var told: Array[String] = []
	carousel._properties.rename_failed.connect(func() -> void: told.append("failed"))
	device.answers[Fixtures.Request.RENAME_GAME] = Fixtures.Answer.FAILS
	var title := carousel._row.selected_game().title
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_START)
	await Fixtures.settled(self, carousel)
	assert_int(told.size()).is_equal(1)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.NAMING)
	assert_str(carousel._row.selected_game().title).is_equal(title)
	assert_object(Fixtures.focus(self)).is_same(carousel._properties._naming._keyboard.first_letter())


func test_keys_pressed_while_the_name_is_kept_count_for_nothing() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var properties := carousel._properties
	device.answers[Fixtures.Request.RENAME_GAME] = Fixtures.Answer.HELD
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	var typed := properties._naming._typed
	await Fixtures.joypad(self, JOY_BUTTON_START)
	for press: JoyButton in [JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_A, JOY_BUTTON_START, JOY_BUTTON_B, JOY_BUTTON_DPAD_RIGHT]:
		await Fixtures.joypad(self, press)
	assert_str(properties._naming._typed).is_equal(typed)
	assert_str(properties._naming._field.text).is_equal(typed + "|")
	assert_int(properties._step).is_equal(DiscProperties.Step.NAMING)
	assert_array(device.names_given).is_equal([typed])
	device.release()
	await Fixtures.settled(self, carousel)
	assert_str(carousel._row.selected_game().title).is_equal(typed)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)


## The properties of [param carousel] still, the plugin's answer awaited or not.
func _still(carousel: Carousel) -> void:
	await Fixtures.wait(self, func() -> bool: return not carousel._properties._busy)


## A plugin that does not list the images holds the presses; two seconds on, B closes the properties, and the list
## coming after is dropped.
func test_B_two_seconds_into_a_list_that_does_not_come_closes_the_properties_and_drops_the_list() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	device.answers[Fixtures.Request.LABEL_VARIANTS] = Fixtures.Answer.HELD
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _still(carousel)
	assert_int(carousel.screen()).is_equal(Carousel.Screen.PROPERTIES)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)
	device.release()
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.CLOSED)
	assert_array(_cards(carousel)).is_empty()
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.LABELS)
	assert_int(_cards(carousel).size()).is_equal(4)


## An image chosen that the plugin does not keep at once: two seconds on, B goes back to the properties, which hold
## their presses until the answer; the image kept then is the game's.
func test_B_two_seconds_into_a_choice_goes_back_and_the_image_kept_late_is_the_game_s() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var properties := carousel._properties
	var game := carousel._row.selected_game()
	device.answers[Fixtures.Request.CHOOSE_LABEL] = Fixtures.Answer.HELD
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready())
	cards[0].grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _still(carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _still(carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	device.release()
	await Fixtures.settled(self, carousel)
	assert_bool(game.has_label_region and game.label_region == "Europe" and not game.label_own).is_true()
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.LABELS)


## A picture of one's own that the plugin does not keep at once: two seconds on, B goes back to the cards; kept
## then, the game's label is the user's own.
func test_B_two_seconds_into_keeping_a_picture_goes_back_to_the_cards_and_the_picture_kept_late_is_the_game_s() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var properties := carousel._properties
	var game := carousel._row.selected_game()
	device.answers[Fixtures.Request.KEEP_OWN_LABEL] = Fixtures.Answer.HELD
	await _on_own_card(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _still(carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.LABELS)
	var own := Fixtures.focus(self)
	await Fixtures.action(self, &"ui_left")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_object(Fixtures.focus(self)).is_same(own)
	assert_array(device.chosen_labels).is_empty()
	device.release()
	await Fixtures.settled(self, carousel)
	assert_bool(game.label_own).is_true()
	assert_str(properties._chooser.framed_game).is_empty()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.settled(self, carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)


func test_keys_pressed_while_the_keyboard_comes_count_for_nothing() -> void:
	var carousel: Carousel = (await _on_games())[0]
	var properties := carousel._properties
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.action(self, &"ui_down")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	var typed := properties._naming.typed()
	for press: JoyButton in [JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_X, JOY_BUTTON_Y]:
		await Fixtures.joypad(self, press)
	assert_bool(properties._busy).is_true()
	await Fixtures.settled(self, carousel)
	assert_str(properties._naming.typed()).is_equal(typed)


## A name the plugin does not keep at once: two seconds on, B goes back to the properties with the name as it was;
## kept then, the properties show it.
func test_B_two_seconds_into_keeping_a_name_goes_back_and_the_name_kept_late_shows() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var properties := carousel._properties
	var game := carousel._row.selected_game()
	var title := game.title
	device.answers[Fixtures.Request.RENAME_GAME] = Fixtures.Answer.HELD
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	var typed := properties._naming.typed()
	await Fixtures.joypad(self, JOY_BUTTON_START)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_int(properties._step).is_equal(DiscProperties.Step.NAMING)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _still(carousel)
	assert_int(properties._step).is_equal(DiscProperties.Step.PROPERTIES)
	assert_str(properties._name.text).is_equal(title)
	device.release()
	await Fixtures.settled(self, carousel)
	assert_str(game.title).is_equal(typed)
	assert_str(properties._name.text).is_equal(typed)


## A name kept once the properties were left and closed shows at once in the games screen's title.
func test_a_name_kept_after_the_properties_closed_shows_in_the_title_at_once() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	device.answers[Fixtures.Request.RENAME_GAME] = Fixtures.Answer.HELD
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	var typed := carousel._properties._naming.typed()
	await Fixtures.joypad(self, JOY_BUTTON_START)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	for back in 2:
		await Fixtures.joypad(self, JOY_BUTTON_B)
		await _still(carousel)
	assert_int(carousel.screen()).is_equal(Carousel.Screen.GAMES)
	device.release()
	await Fixtures.wait(self, func() -> bool: return carousel._row.selected_game().title == typed)
	await await_idle_frame()
	assert_str(carousel._title.text).is_equal(typed)


## A name B let go that is not kept says so when the answer comes, the properties closed by then.
func test_a_name_let_go_that_is_not_kept_says_so_when_the_answer_comes() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	device.answers[Fixtures.Request.RENAME_GAME] = Fixtures.Answer.HELD
	device.failures[Fixtures.Request.RENAME_GAME] = &"unwritable"
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_START)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	for back in 2:
		await Fixtures.joypad(self, JOY_BUTTON_B)
		await _still(carousel)
	assert_bool(carousel._message.visible).is_false()
	device.release()
	await Fixtures.settled(self, carousel)
	assert_bool(carousel._message.visible).is_true()
	assert_str(carousel._message.text).is_equal("This name could not be kept.")


## An image B let go that is not kept says so when the answer comes.
func test_an_image_let_go_that_is_not_kept_says_so_when_the_answer_comes() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	device.answers[Fixtures.Request.CHOOSE_LABEL] = Fixtures.Answer.HELD
	device.failures[Fixtures.Request.CHOOSE_LABEL] = &"unwritable"
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready())
	cards[0].grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _still(carousel)
	assert_bool(carousel._message.visible).is_false()
	device.release()
	await Fixtures.settled(self, carousel)
	assert_str(carousel._message.text).is_equal("This image could not be kept.")
	assert_bool(carousel._message.visible).is_true()


## X while an answer B let go is still owed opens nothing: the properties would take no press but B until it comes.
func test_X_opens_nothing_while_an_answer_let_go_is_owed_and_opens_the_properties_once_it_came() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	device.answers[Fixtures.Request.RENAME_GAME] = Fixtures.Answer.HELD
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.joypad(self, JOY_BUTTON_START)
	Fixtures.clock.ms += ScreenFlow.HeldSave.ESCAPE_MS
	for back in 2:
		await Fixtures.joypad(self, JOY_BUTTON_B)
		await _still(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await _still(carousel)
	assert_int(carousel.screen()).is_equal(Carousel.Screen.GAMES)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.CLOSED)
	device.release()
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.PROPERTIES)


func test_Start_on_a_name_left_as_it_was_keeps_the_game_s_own_title() -> void:
	var setup := await _on_games()
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	await _on_keyboard(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_START)
	await Fixtures.settled(self, carousel)
	assert_array(device.names_given).is_empty()
	assert_bool(carousel._row.selected_game().has_original_title).is_false()
	assert_int(carousel._properties._step).is_equal(DiscProperties.Step.PROPERTIES)


func test_delayed_sources_of_the_same_region_keep_their_own_pixels_and_choice() -> void:
	for early: bool in [false, true]:
		for reverse: bool in [false, true]:
			for chosen in 2:
				await _delayed_sources(early, reverse, chosen)
				if is_failure():
					return


func _delayed_sources(early: bool, reverse: bool, chosen: int) -> void:
	var both: Array[Dictionary] = [_scan("Europe", "", "launchbox"), _scan("Europe", "", "screenscraper")]
	var setup := await _on_games(both)
	var carousel: Carousel = setup[0]
	var device: Fixtures.NewDevice = setup[1]
	var game := carousel._row.selected_game()
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.settled(self, carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	var sources: Array[String] = ["launchbox", "screenscraper"]
	var paths: Array[String] = [_red, _blue]
	var order: Array[int] = [0, 1]
	if reverse:
		order.reverse()
	if early:
		for index in order:
			device.arrive(game.id, "Europe", paths[index], &"", sources[index])
	await Fixtures.settled(self, carousel)
	var cards := _cards(carousel)
	if not early:
		assert_bool(cards[0].is_ready() or cards[1].is_ready()).is_false()
		device.arrive(game.id, "Europe", paths[order[0]], &"", sources[order[0]])
		await Fixtures.wait(self, func() -> bool: return cards[order[0]].is_ready())
		assert_bool(cards[order[1]].is_ready()).is_false()
		device.arrive(game.id, "Europe", paths[order[1]], &"", sources[order[1]])
	await Fixtures.wait(self, func() -> bool: return cards[0].is_ready() and cards[1].is_ready())
	assert_object(cards[0].label).is_not_same(cards[1].label)
	assert_bool(cards[0].label.get_image().get_pixel(16, 16).is_equal_approx(Color.RED)).is_true()
	assert_bool(cards[1].label.get_image().get_pixel(16, 16).is_equal_approx(Color.BLUE)).is_true()
	for card: LabelCard in cards.slice(0, 2):
		card.grab_focus()
		assert_object(_label(carousel)).is_same(card.label)
	cards[chosen].grab_focus()
	var picked := cards[chosen].label
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.settled(self, carousel)
	assert_array(device.chosen_labels).is_equal([sources[chosen] + "/Europe"])
	assert_object(_label(carousel)).is_same(picked)
	carousel.queue_free()
	await await_idle_frame()


func test_an_absent_or_incomplete_selected_model_closes_properties_without_moving_nodes() -> void:
	var carousel: Carousel = (await _on_games())[0]
	var properties := carousel._properties
	var row := carousel._row
	var place: ShelfPlace = row._placed[row.selected_index()]
	var model := place.shown.get_child(0)
	var label: MeshInstance3D = model.get_node("Label")
	var mesh := label.mesh
	for missing: String in ["model", "label", "mesh", "body"]:
		row.set_process(false)
		var extra := MeshInstance3D.new()
		match missing:
			"model": place.shown.remove_child(model)
			"label": label.name = "MissingLabel"
			"mesh": label.mesh = null
			"body": model.add_child(extra)
		carousel._open_properties()
		assert_int(carousel.screen()).is_equal(Carousel.Screen.GAMES)
		assert_bool(properties.is_open()).is_false()
		assert_bool(properties.visible).is_false()
		assert_object(properties._medium).is_null()
		assert_float(row.standing().amount).is_equal(0.0)
		match missing:
			"model":
				place.shown.add_child(model)
				place.shown.move_child(model, 0)
			"label": label.name = "Label"
			"mesh": label.mesh = mesh
			"body": model.remove_child(extra)
		extra.free()
		assert_object(model.get_parent()).is_same(place.shown)
		row.set_process(true)
		await await_idle_frame()
