# SPDX-License-Identifier: GPL-3.0-or-later
class_name TouchEvents
extends RefCounted
## The touches of a dual-screen device's lower screen, made as Godot's own events.


static func press(finger: int, at: Vector2, pressed: bool, canceled: bool) -> InputEventScreenTouch:
	var press_event := InputEventScreenTouch.new()
	press_event.index = finger
	press_event.position = at
	press_event.pressed = pressed
	press_event.canceled = canceled
	return press_event


static func drag(finger: int, at: Vector2) -> InputEventScreenDrag:
	var drag_event := InputEventScreenDrag.new()
	drag_event.index = finger
	drag_event.position = at
	return drag_event
