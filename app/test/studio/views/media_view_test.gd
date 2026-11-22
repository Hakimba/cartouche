# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite


func test_each_game_stands_the_shorter_way_round_from_the_centre_and_far_ones_are_not_drawn() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 29
	for case in 60:
		var n := random.randi_range(1, 12)
		var j := random.randi_range(0, n - 1)
		var at := random.randf_range(-30.0, 30.0)
		var d := MediaView.offset(j, at, n)
		assert_float(d).is_between(-n / 2.0, n / 2.0)
		# The same place as j - at, a whole number of turns of the row apart.
		var turns := (j - at - d) / n
		assert_float(turns).is_equal_approx(roundf(turns), 1e-4)
	assert_float(MediaView.offset(3, 3.0, 5)).is_equal(0.0)
	assert_float(MediaView.offset(0, 4.0, 5)).is_equal_approx(1.0, 1e-6)
	assert_bool(MediaView.drawn_at(2.19)).is_true()
	assert_bool(MediaView.drawn_at(-2.2)).is_false()


func test_a_view_without_a_medium_or_placed_again_where_it_stands_is_not_drawn_again() -> void:
	var empty: MediaView = auto_free(MediaView.new())
	empty.camera = _camera()
	add_child(empty)
	empty.place(Transform3D.IDENTITY, 0.0)
	assert_int(empty.view().render_target_update_mode).is_equal(SubViewport.UPDATE_DISABLED)
	var view := _view(empty.camera)
	view.place(Transform3D.IDENTITY, 0.0)
	view.view().render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.place(Transform3D.IDENTITY, 0.0)
	assert_int(view.view().render_target_update_mode).is_equal(SubViewport.UPDATE_DISABLED)


func test_a_shown_view_is_drawn_again_when_the_edge_smoothing_changes() -> void:
	var kept := get_viewport().msaa_3d
	var view := _view(_camera())
	view.place(Transform3D.IDENTITY, 0.0)
	view.place(Transform3D.IDENTITY, 0.0)
	get_viewport().msaa_3d = Viewport.MSAA_2X if kept != Viewport.MSAA_2X else Viewport.MSAA_4X
	view._soft_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	get_tree().call_group(&"edge_smoothing", &"smoothing_changed")
	assert_int(view._soft_view.render_target_update_mode).is_equal(SubViewport.UPDATE_ONCE)
	assert_int(view._view.msaa_3d).is_equal(get_viewport().msaa_3d)
	get_viewport().msaa_3d = kept


func _camera() -> Camera3D:
	var camera: Camera3D = auto_free(Camera3D.new())
	camera.fov = 32.0
	camera.position = Vector3(0.0, 0.1, 3.7)
	add_child(camera)
	return camera


## A PS2 disc about a unit wide, as the games row fits it.
func _disc() -> Node3D:
	var fitted := Node3D.new()
	fitted.scale = Vector3.ONE * 10.0
	fitted.add_child((load("res://carousel/media/ps2_dvd/ps2_dvd.tscn") as PackedScene).instantiate())
	return fitted


## A view through [param camera] showing a PS2 disc under its games light.
func _view(camera: Camera3D) -> MediaView:
	var view: MediaView = auto_free(MediaView.new())
	view.camera = camera
	add_child(view)
	view.show_medium(_disc(), StudioLights.rig_of("ps2_dvd", &"games"), StudioLights.rig_of("ps2_dvd", &"games", true))
	return view


func test_a_view_moving_on_a_side_keeps_its_size_and_one_off_the_screen_is_not_drawn() -> void:
	var view := _view(_camera())
	view.place(Transform3D(Basis.IDENTITY, Vector3(0.9, 0.0, 0.0)), 1.0)
	var size := view.view().size
	view.place(Transform3D(Basis.IDENTITY, Vector3(0.95, 0.0, 0.0)), 1.0)
	assert_vector(Vector2(view.view().size)).is_equal(Vector2(size))
	view.view().render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.place(Transform3D(Basis.IDENTITY, Vector3(9.0, 0.0, 0.0)), 1.0)
	assert_int(view.view().render_target_update_mode).override_failure_message("off the screen, not drawn") \
		.is_equal(SubViewport.UPDATE_DISABLED)


func test_a_view_sliding_in_from_the_screen_s_edge_keeps_its_size_on_its_way() -> void:
	var view := _view(_camera())
	# A disc as large as the games row's middle one, a few hundred px.
	(view.holder().get_child(0) as Node3D).scale *= 0.05
	view.measure()
	# Its pixels as many as the frame's.
	var kept := get_window().size
	get_window().size = Vector2i(CarouselLayout.FRAME)
	var width := view.camera.get_viewport().get_visible_rect().size.x
	var x := 0.0
	while view.on_screen().get_center().x < width:
		x += 0.02
		view.place(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, 0.0)), 1.0)
	# Settled across the edge, half of it on the screen.
	view.place(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, 0.0)), 1.0)
	var size := view.view().size
	while x > 0.0:
		x -= 0.02
		view.place(Transform3D(Basis.IDENTITY, Vector3(x, 0.0, 0.0)), 1.0)
		assert_vector(Vector2(view.view().size)).override_failure_message("its pictures made again on its way in") \
			.is_equal(Vector2(size))
		if is_failure():
			break
	get_window().size = kept


func test_a_view_put_away_frees_its_pictures_unless_kept_and_shown_again_draws_itself_at_the_size_it_had() -> void:
	var view := _view(_camera())
	view.place(Transform3D(Basis.IDENTITY, Vector3(0.9, 0.0, 0.0)), 1.0)
	var size := view.view().size
	view.put_away(true)
	assert_vector(Vector2(view.view().size)).override_failure_message("kept for the next game").is_equal(Vector2(size))
	view.put_away(false)
	view.view().render_target_update_mode = SubViewport.UPDATE_DISABLED
	# The engine keeps a view at least a few pixels wide.
	assert_int(view.view().size.x * view.view().size.y).override_failure_message("put away, no pictures kept").is_less(16)
	view.show()
	assert_vector(Vector2(view.view().size)).is_equal(Vector2(size))
	assert_int(view.view().render_target_update_mode).is_equal(SubViewport.UPDATE_ONCE)
