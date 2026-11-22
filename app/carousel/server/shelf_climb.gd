# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShelfClimb
extends Climb
## The way up from a console's games to the shelf of its boxes on the server, and back down. It reads as the camera
## rising to the shelf above the games and coming down again: the games and the boxes move down together by the
## shelf's height instead, the camera staying where the consoles and every screen shape have it ([StageLens]). The
## titles move with them, the games' fading out as the boxes' and their hints come in.

var games: ShelfRow
var boxes: BoxRow
## The games' title and the boxes', moving with them; the boxes' hints.
var games_title: GameTitlePill
var boxes_title: GameTitlePill
var boxes_hints: Control

## The games row's height with the camera at the games.
var _games_y := 0.0


## Up to the boxes, from the games row standing at [param games_y].
func rise(games_y: float) -> void:
	_games_y = games_y
	_rise()


## Down to the games: true once there, false when sent up again first.
func fall() -> bool:
	return await Motion.played(_go(0.0, StudioTokens.TR_SHELF_BACK_S, StudioTokens.TR_SHELF_BACK_S_CURVE))


## Places the games and the boxes again where the way has them: something else stood the games row meanwhile.
func keep() -> void:
	_place(_amount)


func is_moving() -> bool:
	return _move != null and _move.is_running()


func _go(to: float, seconds: float, easing: Motion.Easing) -> Tween:
	var from := _amount
	_move = Motion.restart(self, _move)
	_move.tween_method(func(t: float) -> void: _place(lerpf(from, to, Motion.eased(easing, t))), 0.0, 1.0, seconds)
	return _move


func _place(amount: float) -> void:
	_amount = amount
	games.position.y = _games_y - amount * _above
	boxes.position.y = (1.0 - amount) * _above
	var above_px := _above_px(games.camera)
	games_title.drop = amount * above_px
	boxes_title.drop = (amount - 1.0) * above_px
	games_title.modulate.a = 1.0 - amount
	boxes_title.modulate.a = amount
	boxes_hints.modulate.a = amount
