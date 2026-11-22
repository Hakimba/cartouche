# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameToss
extends Node
## The selected game tossed like a coin, to land as the row's pick ([method ShelfRow.select_pick]), the row standing
## still: it settles facing the front, flies up flipping twice about its horizontal axis, turns into the pick the first
## time it is seen edge-on, falls back, squashes a little and bounces back to its place among the pick's neighbours.
## Its neighbours and the title's [member pill] leave while it is up, the console's logo and the switches beside it
## ([member top]) while it rises.
## Up pressed a moment before R1, both then held, is the way up to the shelf of boxes, never a toss: the pad's toss
## waits that moment first; a finger's tosses at once.

## R1 came while the toss waited, up still held: nothing tossed, the carousel reads up with R1 held.
signal gave_way

enum Part { POSE, NEIGHBOURS, LIFT, FLIP, SQUASH, PILL, LOGO }

## Every part at rest, before and after a toss.
const _REST: Dictionary[Part, float] = {
	Part.POSE: 1.0, Part.NEIGHBOURS: 1.0, Part.LIFT: 0.0, Part.FLIP: 0.0, Part.SQUASH: 0.0, Part.PILL: 1.0, Part.LOGO: 1.0,
}

## How long up waits for R1 before it tosses: pressed together by hand, either may come first by a few frames.
const _CHORD_S := 0.1

var row: ShelfRow
var pill: CanvasItem
var top: Array[CanvasItem] = []
## The toss, one step after the other: the parts each step names reach their values (the lift in world units, the flip
## in radians, the squash as a part of the height), the others stay.
var _steps: Array[Step] = [
	Step.new(0.14, Tween.TRANS_CUBIC, Tween.EASE_OUT, {Part.POSE: 0.0, Part.SQUASH: 0.12, Part.NEIGHBOURS: 0.0, Part.PILL: 0.0}),
	Step.new(0.42, Tween.TRANS_CUBIC, Tween.EASE_OUT, {Part.LIFT: 0.45, Part.FLIP: TAU, Part.SQUASH: -0.06, Part.LOGO: 0.0}),
	Step.new(0.38, Tween.TRANS_CUBIC, Tween.EASE_IN, {Part.LIFT: 0.0, Part.FLIP: 2.0 * TAU, Part.SQUASH: 0.0, Part.LOGO: 1.0}),
	Step.new(0.08, Tween.TRANS_CUBIC, Tween.EASE_OUT, {Part.SQUASH: 0.14}),
	Step.new(0.4, Tween.TRANS_BACK, Tween.EASE_OUT, {Part.SQUASH: 0.0, Part.POSE: 1.0, Part.NEIGHBOURS: 1.0, Part.PILL: 1.0}),
]
var _length_s: float = _steps.reduce(func(seconds: float, step: Step) -> float: return seconds + step.seconds, 0.0)
var _clock_s := 0.0
var _swapped := false


func _ready() -> void:
	# Before the carousel and its rows, as the launch: they show the toss of this very frame.
	process_priority = -1
	set_process(false)


func _process(delta: float) -> void:
	if _clock_s < 0.0 and Input.is_action_pressed(&"shelf_hold") and Input.is_action_pressed(&"ui_up"):
		set_process(false)
		gave_way.emit()
		return
	var waiting := _clock_s < 0.0
	_clock_s += delta
	if _clock_s < 0.0:
		return
	if waiting:
		_start()
	if _clock_s >= _length_s:
		finish()
		return
	var parts := _at(_clock_s)
	# Shown first: the pick takes its place standing as this frame has it, its neighbours already gone.
	_show(parts)
	if not _swapped and parts[Part.FLIP] >= PI / 2.0:
		_swap()


## Whether a game is in the air: the carousel takes no press nor touch meanwhile.
func is_busy() -> bool:
	return is_processing()


## Tosses the selected game, unless one is in the air or the row has no pick; asked by the pad's up, [param chord], once
## R1 has had its moment to come.
func toss(chord: bool) -> void:
	if is_busy() or not row.has_pick():
		return
	row.read_pick()
	row.freeze()
	_clock_s = -_CHORD_S if chord else 0.0
	_swapped = false
	set_process(true)
	if not chord:
		_start()


## Lands the toss under way at once, as the pick: a screen changing, or the app leaving, leaves nothing in the air. One
## still waiting for R1 tosses nothing.
func finish() -> void:
	if not is_busy():
		return
	if _clock_s < 0.0:
		set_process(false)
		return
	if not _swapped:
		_swap()
	set_process(false)
	_show(_REST)


func _start() -> void:
	Sounds.play(SoundEffects.Cue.TOSS)
	Diagnostics.trace("toss", "%s tossed to land as %s" % [row.selected_game().title, row.pick().title])


func _swap() -> void:
	_swapped = true
	row.select_pick()


## Every part [param seconds] into the toss.
func _at(seconds: float) -> Dictionary[Part, float]:
	var parts: Dictionary[Part, float] = _REST.duplicate()
	var start := 0.0
	for step in _steps:
		var into := clampf(seconds - start, 0.0, step.seconds)
		for part in step.to:
			var from: float = parts[part]
			parts[part] = Tween.interpolate_value(from, step.to[part] - from, into, step.seconds, step.transition,
				step.easing)
		start += step.seconds
	return parts


func _show(parts: Dictionary[Part, float]) -> void:
	row.pose_amount = parts[Part.POSE]
	row.neighbours = parts[Part.NEIGHBOURS]
	row.stand(SelectedStand.tossed(parts[Part.LIFT], parts[Part.FLIP], parts[Part.SQUASH]))
	pill.modulate.a = parts[Part.PILL]
	for part in top:
		part.modulate.a = parts[Part.LOGO]


class Step extends RefCounted:
	var seconds: float
	var transition: Tween.TransitionType
	var easing: Tween.EaseType
	var to: Dictionary[Part, float]

	func _init(length_s: float, curve: Tween.TransitionType, ease_type: Tween.EaseType,
			values: Dictionary[Part, float]) -> void:
		seconds = length_s
		transition = curve
		easing = ease_type
		to = values
