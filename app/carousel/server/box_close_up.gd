# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxCloseUp
extends Node
## The middle box of the shelf brought close to read its faces, and sent back: it travels upright to the middle of the
## screen as the properties bring a game, the other boxes and the shelf's texts fading as it leaves, its own hints
## coming as it arrives; held L1 / R1 or a pinch zoom it as a label's framing does, the left stick or the D-pad move
## it to read every part of it once it stands past the screen's edges, and a flick of the right stick left or right
## turns it round, front to back; B sends it back to its place, facing front. Only the middle box moves
## ([method BoxRow.bring_close]).

## The shelf's texts (the title and its line, the hints, the boxes' marks, the console's logo) fade to
## [param alpha], and come back.
signal texts_faded(alpha: float)

## How fast the box moves, in px of the frame a second, the stick pushed all the way; how far the right stick goes before
## it flicks the box round; how fast the box turns round, as the share left each second shrinks.
const _MOVE_SPEED := 900.0
const _FLICK := 0.6
const _TURN_RATE := 12.0

var boxes: BoxRow
## The close-up's hints.
var hints: Control

## How far the box stands from its place (0) to its close-up (1), and how many times closer than its close-up.
var _amount := 0.0
var _zoom := 1.0
var _move: Tween
var _pinch := Pinch.new()
## How far the box is moved, in px of the frame; how far it is turned about its height and where it turns to, in
## radians; whether the right stick is still out from its last flick; how it was looked over as it started back.
var _moved := Vector2.ZERO
var _turned := 0.0
var _turn_to := 0.0
var _flicked := false
var _left_from := Vector3.ZERO


func is_moving() -> bool:
	return _move != null and _move.is_running()


## Brings the middle box close, as close as its close-up first shows it.
func come() -> void:
	_zoom = 1.0
	_moved = Vector2.ZERO
	_turned = 0.0
	_turn_to = 0.0
	_flicked = false
	boxes.look_close(_moved, _turned)
	boxes.start_close_up()
	hints.show()
	_travel(true)


## Sends the box back to its place: true once there, false when stopped on its way.
func leave() -> bool:
	_left_from = Vector3(_moved.x, _moved.y, _turned)
	if not await Motion.played(_travel(false)):
		return false
	boxes.end_close_up()
	hints.hide()
	return true


## Zooms the box as L1 / R1 are held, for [param delta] seconds.
func zoom(delta: float) -> void:
	var held := Input.get_axis(&"label_zoom_out", &"label_zoom_in")
	if not is_zero_approx(held):
		_zoom_by(pow(LabelChooser.ZOOM_SPEED, held * delta))


## Moves the box as [param move] (the left stick or the D-pad) pushes, for [param delta] seconds, within the room its
## zoom leaves; a flick of [param turn] (the right stick across) turns it round.
func look(move: Vector2, turn: float, delta: float) -> void:
	var pushed := absf(turn) > _FLICK
	if pushed and not _flicked:
		_turn_to += PI * signf(turn)
	_flicked = pushed
	_turned = _turn_to if absf(_turn_to - _turned) < 0.001 else lerpf(_turned, _turn_to, 1.0 - exp(-_TURN_RATE * delta))
	var room := boxes.close_room(_zoom)
	_moved = (_moved - move * _MOVE_SPEED * delta).clamp(-room, room)
	boxes.look_close(_moved, _turned)


func pinch(event: InputEventMagnifyGesture) -> void:
	_zoom_by(_pinch.factor(event))


func _zoom_by(factor: float) -> void:
	var zoomed := clampf(_zoom * factor, 1.0, BoxRow.MAX_ZOOM)
	if zoomed != _zoom:
		_zoom = zoomed
		boxes.bring_close(_amount, _zoom)


func _travel(coming: bool) -> Tween:
	_move = Motion.restart(self, _move)
	var seconds := StudioTokens.TR_PROPERTIES_TRAVEL_S
	_move.tween_method(_place.bind(coming), 0.0, seconds, seconds)
	return _move


## [param t] seconds into the way to the close-up, [param coming], or back: what leaves fades as the box starts, what
## arrives comes as it ends.
func _place(t: float, coming: bool) -> void:
	var seconds := StudioTokens.TR_PROPERTIES_TRAVEL_S
	var fade := StudioTokens.TR_PROPERTIES_FADE_S
	var travel := Motion.phase(t, 0.0, seconds, StudioTokens.TR_PROPERTIES_TRAVEL_S_CURVE)
	var leaving := 1.0 - Motion.phase(t, 0.0, fade)
	var arriving := Motion.phase(t, seconds - fade, fade)
	_amount = travel if coming else 1.0 - travel
	if not coming:
		# Back to its place facing front, the nearer way round.
		var front := roundf(_left_from.z / TAU) * TAU
		boxes.look_close(Vector2(_left_from.x, _left_from.y) * (1.0 - travel), lerpf(_left_from.z, front, travel))
	texts_faded.emit(leaving if coming else arriving)
	hints.modulate.a = arriving if coming else leaving
	boxes.bring_close(_amount, _zoom)
