# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite


func test_a_place_showing_another_console_s_box_draws_all_of_it() -> void:
	var camera: Camera3D = auto_free(Camera3D.new())
	camera.fov = 32.0
	camera.position = Vector3(0.0, 0.1, 3.7)
	add_child(camera)
	var place: BoxPlace = auto_free(BoxPlace.new())
	place.camera = camera
	add_child(place)
	# A tall case first, then a wide card box: the view drawn for the first must not cut the second.
	place.use(BoxLook.of("ps2"))
	place.draw_at(Transform3D.IDENTITY, 0.0, 0)
	place.use(BoxLook.of("n64"))
	place.draw_at(Transform3D(Basis.IDENTITY, Vector3(0.01, 0.0, 0.0)), 0.0, 0)
	var view := place._view
	var box := Plinth.bounds(place.box(), view.holder())
	var at := view.holder().global_transform
	for i in 8:
		assert_bool(view.get_global_rect().has_point(camera.unproject_position(at * box.get_endpoint(i)))).is_true()

