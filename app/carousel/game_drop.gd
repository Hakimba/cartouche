# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameDrop
extends Node
## A game put in from the server's shelf coming down into its games, on a dual-screen device where they show under the
## boxes: the game in the middle, lifted out of sight past the lower screen's top edge, falls into its place.

const _FALL_S := 0.45
## How far past the top edge it starts, in heights of the screen: out of sight, whole.
const _BEYOND := 0.5

var row: ShelfRow
var _fall: Tween


func is_busy() -> bool:
	return _fall != null and _fall.is_running()


## The game in the middle falls into its place from out of sight above; returns once it is there.
func play() -> void:
	# Out of sight from its first frame, before the fall's.
	_lift(1.0)
	_fall = Motion.restart(self, _fall)
	_fall.tween_method(_lift, 1.0, 0.0, _FALL_S)
	await _fall.finished
	row.stand(SelectedStand.new())


## Lifted [param amount] of the way out of sight: read where the row has the game now, as it may still slide there.
func _lift(amount: float) -> void:
	var height := row.lift_out_of_view(row.selected_in_row(), _BEYOND)
	row.stand(SelectedStand.tossed(height * (1.0 - Motion.eased(Motion.Easing.EASE_OUT, 1.0 - amount)), 0.0, 0.0))
