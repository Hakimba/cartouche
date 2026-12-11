# SPDX-License-Identifier: GPL-3.0-or-later
@abstract
class_name Climb
extends Node
## A way up from one screen to the one above it and back down, read as the camera rising by the shelf's height
## ([ShelfClimb], [RingClimb]).

## How far up the camera seems to be, from 0 (below) to 1 (above).
var _amount := 0.0
var _above := BoxLook.shelf().above
var _move: Tween


## Down again: true once there, false when sent up again first.
func fall() -> bool:
	return await Motion.played(_go(0.0, StudioTokens.TR_SHELF_BACK_S, StudioTokens.TR_SHELF_BACK_S_CURVE))


func is_moving() -> bool:
	return _move != null and _move.is_running()


## Up to the screen above.
func _rise() -> void:
	_go(1.0, StudioTokens.TR_SHELF_RISE_S, StudioTokens.TR_SHELF_RISE_S_CURVE)


## How many times the shelf's height [param consoles] go down to leave their screen whole, at [param step_px] pixels
## of it for each.
func _far_for(consoles: ConsoleRow, step_px: float) -> float:
	if consoles.slots().is_empty():
		return 1.0
	var camera := consoles.get_viewport().get_camera_3d()
	var box := Plinth.bounds(consoles.selected().model, consoles)
	var top := INF
	for corner in 8:
		top = minf(top, camera.unproject_position(consoles.global_transform * box.get_endpoint(corner)).y)
	return maxf(1.0, (consoles.get_viewport().get_visible_rect().size.y - top) / step_px)


## The shelf's height on the screen seen through [param camera], whatever its shape.
func _above_px(camera: Camera3D) -> float:
	return camera.unproject_position(Vector3.ZERO).y - camera.unproject_position(Vector3.UP * _above).y


func _go(to: float, seconds: float, easing: Motion.Easing) -> Tween:
	var from := _amount
	_move = Motion.restart(self, _move)
	_move.tween_method(func(t: float) -> void: _place(lerpf(from, to, Motion.eased(easing, t))), 0.0, 1.0, seconds)
	return _move


## Everything where [param amount] of the way up has it.
@abstract func _place(amount: float) -> void
