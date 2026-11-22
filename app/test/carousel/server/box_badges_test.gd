# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The middle box's mark on the demo server's PS2 shelf is not drawn while its box moves out of its rest (put in,
## brought close, turned by a finger), and comes back once it rests; its neighbours' marks stay drawn meanwhile. A step
## carries every mark with its box, the middle one's drawn all along.

const Fixtures := preload("res://test/screens/fixtures.gd")


func _on_shelf() -> Carousel:
	var device := Fixtures.past_first_launch(self, {"ps2": 3, "gc": 2})
	var carousel := Fixtures.fresh_carousel(self, device)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await Fixtures.wait(self, func() -> bool:
		return carousel.screen() == Carousel.Screen.SHELF and not carousel._climb.is_moving())
	await _rested(carousel)
	return carousel


## How opaque the marks are drawn: the middle box's, and the least of its neighbours'.
func _opacities(carousel: Carousel) -> Vector2:
	var badges := carousel._box_badges
	var shown := Vector2(-1.0, INF)
	for box: BoxRow.Drawn in badges._drawn:
		if box.selected:
			shown.x = badges.opacity(box)
		else:
			shown.y = minf(shown.y, badges.opacity(box))
	return shown


func _rested(carousel: Carousel) -> void:
	await Fixtures.wait(self, func() -> bool: return _opacities(carousel).x == 1.0)


## Every frame while [param moving] holds, the middle box's mark is not drawn and its neighbours' are.
func _hidden_while(carousel: Carousel, moving: Callable) -> void:
	var frames := 0
	while moving.call():
		var shown := _opacities(carousel)
		assert_float(shown.x).is_equal(0.0)
		assert_float(shown.y).is_greater(0.0)
		frames += 1
		await await_idle_frame()
	assert_int(frames).is_greater(1)


func test_a_game_put_in_hides_its_box_s_mark_from_its_start_until_its_box_is_back() -> void:
	var carousel := await _on_shelf()
	var boxes := carousel._boxes
	while carousel._states.of(boxes.selected_game()).state != &"ready":
		boxes.step(1)
		await Fixtures.wait(self, func() -> bool: return not boxes.is_settling())
	await _rested(carousel)
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await _hidden_while(carousel, carousel._put_in.is_busy)
	await _rested(carousel)


func test_a_box_brought_close_hides_its_mark_there_and_on_its_ways_until_back_in_its_place() -> void:
	var carousel := await _on_shelf()
	await Fixtures.joypad(self, JOY_BUTTON_RIGHT_STICK)
	await _hidden_while(carousel, func() -> bool: return carousel.screen() != Carousel.Screen.CLOSE_UP \
		or carousel._close_up.is_moving())
	for frame in 10:
		await await_idle_frame()
	assert_float(_opacities(carousel).x).is_equal(0.0)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _hidden_while(carousel, func() -> bool: return carousel.screen() != Carousel.Screen.SHELF)
	await _rested(carousel)


func test_a_box_a_finger_turns_hides_its_mark_until_it_stands_still() -> void:
	var carousel := await _on_shelf()
	var boxes := carousel._boxes
	boxes.touch_turn(Vector2(200.0, 0.0))
	boxes.let_go()
	await await_idle_frame()
	await _hidden_while(carousel, func() -> bool: return not boxes.middle_rests())
	await _rested(carousel)


func test_a_step_carries_the_middle_box_s_mark_drawn_all_along() -> void:
	var carousel := await _on_shelf()
	var boxes := carousel._boxes
	boxes.step(1)
	var frames := 0
	while boxes.is_settling():
		assert_float(_opacities(carousel).x).is_greater(0.0)
		frames += 1
		await await_idle_frame()
	assert_int(frames).is_greater(1)
