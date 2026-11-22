# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxPutIn
extends Node
## A game downloaded put in the player's games, as its design plays it: the texts fade, the neighbours staying; the
## box comes upright in front, as the properties bring a game; it opens, the medium comes out of it and drops off the
## screen; it closes and goes back to its place; the texts come back. Only the middle box moves ([method BoxRow.put_in]).

## The texts (the title and its line, the hints, the logo) fade to [param alpha], and come back.
signal texts_faded(alpha: float)

## The steps, each a value going to its end over its seconds, on its curve, then a pause: the texts' opacity (`ui`),
## then the parts of [member put].
const _STEPS: Array[Array] = [
	[^"ui", 0.0, 0.15, Motion.Easing.LINEAR, 0.0],
	[^"put:x", 1.0, 0.36, Motion.Easing.GLIDE, 0.12],
	[^"put:y", 1.0, 0.4, Motion.Easing.EASE_OUT, 0.08],
	[^"put:z", 1.0, 0.42, Motion.Easing.EASE, 0.06],
	[^"put:w", 9.0, 0.5, Motion.Easing.EASE_IN, 0.0],
	[^"put:y", 0.0, 0.3, Motion.Easing.EASE, 0.05],
	[^"put:x", 0.0, 0.36, Motion.Easing.GLIDE, 0.0],
	[^"ui", 1.0, 0.15, Motion.Easing.LINEAR, 0.0],
]

var boxes: BoxRow

var ui := 1.0:
	set(value):
		ui = value
		texts_faded.emit(value)
## How far the box stands in front (x), its lid open (y), its medium out (z) and dropped (w, in the box's units).
var put := Vector4.ZERO:
	set(value):
		put = value
		if is_busy():
			boxes.put_in(put)

var _play: Tween


func is_busy() -> bool:
	return _play != null and _play.is_running()


## Plays the put-in of the middle game, its medium [param model] (lit as the games row lights [param medium]); returns
## once its box is back in its place, the texts back.
func play(model: LabelledModel, medium: String) -> void:
	boxes.start_put_in(model, medium)
	put = Vector4.ZERO
	_play = create_tween()
	for step in _STEPS:
		var value: NodePath = step[0]
		var to: float = step[1]
		var seconds: float = step[2]
		var curve: Motion.Easing = step[3]
		var pause: float = step[4]
		_play.tween_property(self, value, to, seconds).set_custom_interpolator(Motion.curve(curve))
		if pause > 0.0:
			_play.tween_interval(pause)
	Diagnostics.trace("shelf", "putting %s in" % boxes.selected_game().title)
	await _play.finished
	boxes.end_put_in()
