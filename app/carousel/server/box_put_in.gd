# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxPutIn
extends Node
## A game downloaded put in the player's games, as its design plays it: the texts fade, the neighbours staying; the
## box comes upright in front, opens as the real one does, its medium lifts off its seat, comes clear in front of it
## and goes down toward the games, taking their pose and size; the box closes and goes back to its place; the texts
## come back. Only the middle box moves ([method BoxRow.put_in]).

## The texts (the title and its line, the hints, the logo) fade to [param alpha], and come back.
signal texts_faded(alpha: float)

## The steps, each setting parts to their ends over its seconds, on its curve, then a pause: the texts' opacity
## (`ui`), the box ([member box]) and its medium ([member medium]). Each kind of box opens and closes its own way
## ([constant _KINDS]) between coming in front and lifting its medium.
const _COMING := [
	[{^"ui": 0.0}, 0.15, Motion.Easing.LINEAR, 0.0],
	[{^"box:x": 1.0}, 0.36, Motion.Easing.GLIDE, 0.08],
]
const _CLEAR := [{^"medium:y": 1.0}, 0.2, Motion.Easing.EASE_OUT, 0.0]
const _GOING := [
	[{^"box:x": 0.0}, 0.36, Motion.Easing.GLIDE, 0.0],
	[{^"ui": 1.0}, 0.15, Motion.Easing.LINEAR, 0.0],
]
## Each kind of box: its steps opening it, the seconds its medium takes to lift off its seat, the parts it moves while
## its medium goes down, its steps closing it.
const _KINDS := {
	"case": {
		"opening": [[{^"box:y": 1.0}, 0.5, Motion.Easing.EASE_OUT, 0.05]],
		"lift": 0.28,
		"down": {},
		"closing": [[{^"box:y": 0.0}, 0.35, Motion.Easing.EASE, 0.04]],
	},
	"card": {
		"opening": [
			[{^"box:y": 1.0}, 0.4, Motion.Easing.EASE_OUT, 0.05],
			[{^"box:z": 1.0}, 0.38, Motion.Easing.EASE, 0.04],
		],
		"lift": 0.28,
		"down": {^"box:z": 0.0},
		"closing": [[{^"box:y": 0.0}, 0.32, Motion.Easing.EASE, 0.04]],
	},
	# A card box with no tray: its cartridge rises its whole height out of the top.
	"nes": {
		"opening": [[{^"box:y": 1.0}, 0.4, Motion.Easing.EASE_OUT, 0.05]],
		"lift": 0.45,
		"down": {},
		"closing": [[{^"box:y": 0.0}, 0.32, Motion.Easing.EASE, 0.04]],
	},
}

var boxes: BoxRow

var ui := 1.0:
	set(value):
		ui = value
		texts_faded.emit(value)
## How far the box stands in front (x), its lid or flap open (y), its tray out (z).
var box := Vector3.ZERO:
	set(value):
		box = value
		if is_busy():
			boxes.put_in(box, medium)
## How far its medium is lifted off its seat (x), clear in front of the box (y), gone down to the games (z).
var medium := Vector3.ZERO:
	set(value):
		medium = value
		if is_busy():
			boxes.put_in(box, medium)

var _play: Tween


func is_busy() -> bool:
	return _play != null and _play.is_running()


## Plays the put-in of the middle game, its medium [param model] (lit as the games row lights [param medium_name]);
## returns once its box is back in its place, the texts back.
func play(model: LabelledModel, medium_name: String) -> void:
	boxes.start_put_in(model, medium_name)
	box = Vector3.ZERO
	medium = Vector3.ZERO
	_play = create_tween()
	var kind: Dictionary = _KINDS[boxes.put_kind()]
	for step: Array in _steps(kind):
		var parts: Dictionary = step[0]
		var seconds: float = step[1]
		var curve: Motion.Easing = step[2]
		var pause: float = step[3]
		for part: NodePath in parts:
			var to: float = parts[part]
			_play.tween_property(self, part, to, seconds).set_custom_interpolator(Motion.curve(curve))
			# The step's other parts move with this one.
			_play.parallel()
		_play.chain()
		if pause > 0.0:
			_play.tween_interval(pause)
	Diagnostics.trace("shelf", "putting %s in" % boxes.selected_game().title)
	await _play.finished
	boxes.end_put_in()


## The steps of a box of [param kind] ([constant _KINDS]).
static func _steps(kind: Dictionary) -> Array:
	var lift: float = kind["lift"]
	var down: Dictionary = {^"medium:z": 1.0}
	var with_down: Dictionary = kind["down"]
	down.merge(with_down)
	var lifting := [{^"medium:x": 1.0}, lift, Motion.Easing.EASE, 0.04]
	var going_down := [down, 0.5, Motion.Easing.EASE_IN, 0.0]
	return _COMING + kind["opening"] + [lifting, _CLEAR, going_down] + kind["closing"] + _GOING
