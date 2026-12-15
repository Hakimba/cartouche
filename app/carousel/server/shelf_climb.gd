# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShelfClimb
extends Climb
## The way up from a console's games to the shelf of its boxes on the server, and back down. It reads as the camera
## rising to the shelf above the games and coming down again: the games and the boxes move down together by the
## shelf's height instead, the camera staying where the consoles and every screen shape have it ([StageLens]). The
## titles move with them, the games' fading out as the boxes' and their hints come in. On a dual-screen device, the
## games on the lower screen ([method _apart]), they stay there: the boxes come down the main one, and the console goes
## down it as they come.

var games: ShelfRow
var boxes: BoxRow
## The games' title and the boxes', moving with them; the boxes' hints.
var games_title: GameTitlePill
var boxes_title: GameTitlePill
var boxes_hints: Control
## The consoles: on the main screen, they make way for the boxes.
var consoles: ConsoleRow

## The games row's height with the camera at the games.
var _games_y := 0.0
## How many times the shelf's height the consoles go down, out of sight whole.
var _far := 1.0


## Up to the boxes, from the games row standing at [param games_y].
func rise(games_y: float) -> void:
	_games_y = games_y
	if _apart():
		_far = _far_for(consoles, _above_px(consoles.get_viewport().get_camera_3d()))
	_rise()


## Places the games and the boxes again where the way has them: something else stood the games row meanwhile.
func keep() -> void:
	_place(_amount)


func _place(amount: float) -> void:
	_amount = amount
	var apart := _apart()
	var games_away := 0.0 if apart else amount
	games.position.y = _games_y - games_away * _above
	boxes.position.y = (1.0 - amount) * _above
	consoles.position.y = consoles.home.origin.y - (amount * _above * _far if apart else 0.0)
	games_title.drop = games_away * _above_px(games.camera)
	boxes_title.drop = (amount - 1.0) * _above_px(boxes.camera)
	games_title.modulate.a = 1.0 - games_away
	boxes_title.modulate.a = amount
	boxes_hints.modulate.a = amount


func _apart() -> bool:
	return games.is_inside_tree() and games.get_viewport() != boxes.get_viewport()
