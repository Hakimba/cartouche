# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The lower screen's parts that need no device: its canvas, the frames it sends, the desktop window's touches.

const _THOR := Vector2i(1240, 1080)


func test_a_lower_screen_as_dense_as_the_main_one_shows_the_frame_nearer_by_as_much() -> void:
	var per_px := SecondScreen.pixels_per_px(369.0, 1.125, 369.0)
	assert_float(per_px).is_equal_approx(1.125 * SecondScreen.NEARER, 0.0001)
	var canvas := SecondScreen.canvas_of(_THOR, per_px)
	assert_int(canvas.x).is_equal(roundi(_THOR.x / per_px))
	assert_float(float(canvas.x) / canvas.y).is_equal_approx(float(_THOR.x) / _THOR.y, 0.01)


func test_a_denser_lower_screen_draws_more_of_its_pixels_for_a_px() -> void:
	assert_float(SecondScreen.pixels_per_px(480.0, 1.0, 240.0)).is_equal_approx(2.0 * SecondScreen.NEARER, 0.0001)


func test_a_frame_is_sent_when_drawn_at_most_60_a_second_and_the_last_before_rest_whenever_none_is_on_its_way() -> void:
	assert_bool(FrameSender.due(true, false, false, FrameSender.FRAME_USEC)).is_true()
	assert_bool(FrameSender.due(true, false, false, FrameSender.FRAME_USEC - 1)).is_false()
	assert_bool(FrameSender.due(false, false, false, 1000000)).is_false()
	assert_bool(FrameSender.due(false, true, false, 0)).is_true()
	assert_bool(FrameSender.due(true, true, true, 1000000)).is_false()


func test_the_desktop_window_tells_its_left_button_and_fingers_as_touches_of_the_canvas() -> void:
	# A window twice as wide as tall shows a view of 200 × 100 px at half size, its canvas of 400 × 200 px.
	var shown := Vector2(300.0, 50.0)
	var view := Vector2(200.0, 100.0)
	var canvas := Vector2(400.0, 200.0)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(150.0, 25.0)
	var pressed := DesktopWindow.touch_of(click, shown, view, canvas) as InputEventScreenTouch
	assert_bool(pressed.pressed).is_true()
	assert_vector(pressed.position).is_equal_approx(Vector2(200.0, 100.0), Vector2(0.01, 0.01))
	var held := InputEventMouseMotion.new()
	held.button_mask = MOUSE_BUTTON_MASK_LEFT
	held.position = Vector2(100.0, 0.0)
	var dragged := DesktopWindow.touch_of(held, shown, view, canvas) as InputEventScreenDrag
	assert_vector(dragged.position).is_equal_approx(Vector2(0.0, 0.0), Vector2(0.01, 0.01))
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	assert_object(DesktopWindow.touch_of(right, shown, view, canvas)).is_null()
	assert_object(DesktopWindow.touch_of(InputEventMouseMotion.new(), shown, view, canvas)).is_null()
