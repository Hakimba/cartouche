# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The box in the middle of the demo server's PS2 shelf brought close with R3: large in the middle of the screen, the
## other boxes and the shelf's texts gone, its own hints shown; L1 / R1 and a pinch zoom it, the left stick moves it
## once zoomed past the screen, a flick of the right stick turns it round; B sends it back to its place, the shelf as
## it was. Presses wait while it travels. Its faces are read whole for it alone, the shelf's
## smaller.

const Fixtures := preload("res://test/screens/fixtures.gd")
const ScreenAgreement := preload("res://dev/screen_agreement.gd")


## Where the box in the middle is drawn on the canvas.
func _middle(carousel: Carousel) -> Rect2:
	var boxes := carousel._boxes
	return boxes._placed[boxes.selected_index()]._view.on_screen()


## The boxes drawn beside the one in the middle.
func _neighbours_drawn(carousel: Carousel) -> int:
	var boxes := carousel._boxes
	var drawn := 0
	for game: int in boxes._placed:
		if game != boxes.selected_index() and boxes._placed[game]._view.visible:
			drawn += 1
	return drawn


func _brought_close(carousel: Carousel) -> void:
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_STICK)
	await Fixtures.wait(self, func() -> bool:
		return carousel.screen() == Carousel.Screen.CLOSE_UP and Fixtures.alive(carousel))


func test_r3_brings_the_middle_box_close_alone_with_its_hints_and_b_sends_it_back_to_its_place() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var game := boxes.selected_game()
	var on_shelf := _middle(carousel)
	assert_int(_neighbours_drawn(carousel)).is_greater(0)
	await _brought_close(carousel)
	var close := _middle(carousel)
	var frame := carousel.get_viewport().get_visible_rect()
	assert_float(close.size.y).is_greater(on_shelf.size.y * 1.4)
	assert_float(close.get_center().distance_to(frame.get_center())).is_less(frame.size.y * 0.01)
	assert_int(_neighbours_drawn(carousel)).is_equal(0)
	for text: CanvasItem in [carousel._box_pill, carousel._shelf_hints]:
		assert_float(text.modulate.a).is_equal(0.0)
	assert_bool(Fixtures.in_view(carousel._close_up_hints) and carousel._close_up_hints.modulate.a == 1.0).is_true()
	assert_str(ScreenAgreement.screen_name(carousel)).is_equal("close_up")
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.SHELF and Fixtures.alive(carousel))
	assert_object(boxes.selected_game()).is_same(game)
	var back := _middle(carousel)
	assert_float(back.position.distance_to(on_shelf.position) + back.size.distance_to(on_shelf.size)).is_less(1.0)
	assert_int(_neighbours_drawn(carousel)).is_greater(0)
	for text: CanvasItem in [carousel._box_pill, carousel._shelf_hints]:
		assert_float(text.modulate.a).is_equal(1.0)
	assert_bool(carousel._close_up_hints.visible).is_false()


func test_inv_20_presses_wait_while_the_box_travels_either_way_and_the_box_settles_where_it_went() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var game := boxes.selected_game()
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_STICK)
	assert_bool(carousel._close_up.is_moving()).is_true()
	for button: JoyButton in [JOY_BUTTON_B, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A, JOY_BUTTON_RIGHT_STICK]:
		await Fixtures.joypad(self, button)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_int(carousel.screen()).is_equal(Carousel.Screen.CLOSE_UP)
	assert_object(boxes.selected_game()).is_same(game)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_bool(carousel._close_up.is_moving()).is_true()
	for button: JoyButton in [JOY_BUTTON_RIGHT_STICK, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_B]:
		await Fixtures.joypad(self, button)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_int(carousel.screen()).is_equal(Carousel.Screen.SHELF)
	assert_object(boxes.selected_game()).is_same(game)
	assert_bool(carousel._close_up_hints.visible).is_false()


func test_r1_and_a_pinch_bring_the_box_closer_l1_further_never_past_its_bounds() -> void:
	var carousel := await Fixtures.on_shelf(self)
	await _brought_close(carousel)
	var first := _middle(carousel).size.y
	Input.action_press(&"label_zoom_in")
	for frame in 30:
		await await_idle_frame()
	Input.action_release(&"label_zoom_in")
	await await_idle_frame()
	var closer := _middle(carousel).size.y
	assert_float(closer).is_greater(first * 1.1)
	var pinch := InputEventMagnifyGesture.new()
	pinch.factor = 100.0
	pinch.position = carousel.get_viewport().get_visible_rect().get_center()
	Input.parse_input_event(pinch)
	await await_idle_frame()
	await await_idle_frame()
	assert_float(_middle(carousel).size.y).is_equal_approx(first * BoxRow.MAX_ZOOM, first * BoxRow.MAX_ZOOM * 0.05)
	# Past the screen's edges, the box's pictures are no larger than the screen and the reach of its look.
	for frame in 3:
		await await_idle_frame()
	var boxes := carousel._boxes
	var view: MediaView = boxes._placed[boxes.selected_index()]._view
	var reach := MediaView.reach()
	var most := carousel.get_viewport().get_visible_rect().size + Vector2(reach.x + reach.z, reach.y + reach.w)
	var bound := (most * StudioTokens.window_scale(view.get_window())).ceil() + Vector2(32.0, 32.0)
	assert_bool(view.view().size.x <= bound.x and view.view().size.y <= bound.y).is_true()
	Input.action_press(&"label_zoom_out")
	for frame in 300:
		await await_idle_frame()
		if is_equal_approx(_middle(carousel).size.y, first):
			break
	Input.action_release(&"label_zoom_out")
	assert_float(_middle(carousel).size.y).is_equal_approx(first, first * 0.02)


## [param action] held for [param frames] frames, then let go.
func _held(action: StringName, frames: int) -> void:
	Input.action_press(action)
	for frame in frames:
		await await_idle_frame()
	Input.action_release(action)
	await await_idle_frame()


func test_a_flick_of_the_right_stick_turns_the_box_round_and_the_left_stick_moves_it_once_past_the_screen() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var on_shelf := _middle(carousel)
	await _brought_close(carousel)
	var close := _middle(carousel)
	# Held across, the right stick turns the box round once, and only round: never as on the shelf.
	await _held(&"inspect_right", 40)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return is_equal_approx(boxes._looked.z, PI))).is_true()
	assert_bool(boxes._turned().is_equal_approx(Basis.IDENTITY)).is_true()
	await _held(&"inspect_left", 10)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return is_zero_approx(boxes._looked.z))).is_true()
	# Fitting the screen, it stays in the middle.
	await _held(&"ui_down", 20)
	assert_float(_middle(carousel).position.distance_to(close.position)).is_less(1.0)
	var pinch := InputEventMagnifyGesture.new()
	pinch.factor = 100.0
	pinch.position = carousel.get_viewport().get_visible_rect().get_center()
	Input.parse_input_event(pinch)
	await await_idle_frame()
	await await_idle_frame()
	var zoomed := _middle(carousel)
	# Down reads lower on the box: it rises, as far as its bottom edge comes into the screen.
	await _held(&"ui_down", 600)
	var room := boxes.close_room(BoxRow.MAX_ZOOM)
	assert_float(room.y).is_greater(0.0)
	assert_float(boxes._looked.y).is_equal_approx(-room.y, 0.01)
	assert_float(_middle(carousel).position.y).is_less(zoomed.position.y - 10.0)
	await _held(&"inspect_left", 10)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.SHELF and Fixtures.alive(carousel))
	var back := _middle(carousel)
	assert_float(back.position.distance_to(on_shelf.position) + back.size.distance_to(on_shelf.size)).is_less(1.0)


## A picture of [param height] px high at a new file.
func _scan(height: int) -> String:
	var path := create_temp_dir("box_close_up").path_join("scan-%d-%d.png" % [height, Time.get_ticks_usec()])
	Image.create_empty(roundi(height * 0.7), height, false, Image.FORMAT_RGB8).save_png(path)
	return path


func test_the_shelf_reads_a_face_s_small_copy_and_the_close_up_its_large_one() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var middle := boxes.selected_game()
	carousel.android.server_art_found.emit(AndroidServices.ServerGame.new({"id": middle.id,
		"platform_id": middle.platform_id, "cover": _scan(600), "cover_large": _scan(1500)}))
	var place: BoxPlace = boxes._placed[boxes.selected_index()]
	var scan: TextureRect = place._print.get_node("Cover/Scan")
	assert_bool(await Fixtures.until_read(self, func() -> bool: return scan.texture != null)).is_true()
	assert_int(scan.texture.get_height()).is_equal(600)
	carousel.get_window().size = Vector2i(CarouselLayout.FRAME)
	await _brought_close(carousel)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return scan.texture.get_height() == 1500)).is_true()
	# The face told again while the box is close, with another large copy: read whole again.
	carousel.android.server_art_found.emit(AndroidServices.ServerGame.new({"id": middle.id,
		"platform_id": middle.platform_id, "cover": _scan(600), "cover_large": _scan(1800)}))
	assert_bool(await Fixtures.until_read(self, func() -> bool: return scan.texture.get_height() == 1800)).is_true()


func test_the_close_up_stays_sharp_when_the_shelf_s_read_lands_after_its_own() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var middle := boxes.selected_game()
	carousel.get_window().size = Vector2i(CarouselLayout.FRAME)
	await _brought_close(carousel)
	# Its faces found once it is close: read whole for it.
	carousel.android.server_art_found.emit(AndroidServices.ServerGame.new({"id": middle.id,
		"platform_id": middle.platform_id, "cover": _scan(600), "cover_large": _scan(1500)}))
	var scan: TextureRect = boxes._placed[boxes.selected_index()]._print.get_node("Cover/Scan")
	assert_bool(await Fixtures.until_read(self, func() -> bool: return scan.texture != null and scan.texture.get_height() == 1500)).is_true()
	# The shelf's read of that face landing late.
	boxes._reader.read.emit(BoxRow._scan_key(boxes.selected_index(), BoxPrint.Face.COVER),
		ImageTexture.create_from_image(Image.create_empty(42, 60, false, Image.FORMAT_RGBA8)))
	assert_int(scan.texture.get_height()).is_equal(1500)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.SHELF)
	assert_int(scan.texture.get_height()).is_equal(60)
