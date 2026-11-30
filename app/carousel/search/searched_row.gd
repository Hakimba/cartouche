# SPDX-License-Identifier: GPL-3.0-or-later
@abstract
class_name SearchedRow
extends Node3D
## A row of games the player steps along and the search ribbon ([GameSearch]) searches: the games of a shelf
## ([ShelfRow]), or its boxes on the server ([BoxRow]). It owns how the row steps, springs after the selection and
## repeats a held direction, and the stick or finger turning the game in the middle ([StickTurn]); each row draws its
## own games.

## The selected game's position on the endless row (see [CarouselLayout]): its index, plus the laps made; the scroll
## follows it.
var _position := 0
var _scroll := 0.0
var _spring := Motion.Spring.new(0.0)
## The direction held (-1 or 1), 0 when none.
var _held := 0
var _repeat := CarouselLayout.Repeat.new()
var _stick := Vector2.ZERO
var _turn := StickTurn.new()
## Whether the row was stood somewhere ([method _still_at]) since its last move.
var _stood := false


## Shows the games at [param positions] of [param shelf] (the whole shelf searched, in its order), on the
## [param selected]-th.
@abstract func show_found(shelf: Array, positions: PackedInt32Array, selected: int) -> void


## How many games the row shows.
@abstract func _count() -> int


## The selection moved one step towards [param direction] ([method step]).
@abstract func _stepped(direction: int) -> void


## The selection jumped ([method jump]).
@abstract func _jumped() -> void


## The games drawn in the row whose key [param wanted] takes, each with where it stands on the screen.
@abstract func drawn(wanted: Callable) -> Array[Drawn]


func is_settling() -> bool:
	return not is_equal_approx(_scroll, float(_position))


## The selected game's position on the endless row: its index, plus the laps made.
func selected_position() -> int:
	return _position


## The index of the game in the middle among the games shown; -1 with none (a console with no game yet).
func selected_index() -> int:
	return posmod(_position, _count()) if _count() > 0 else -1


## Brings the game at [param index] to the centre at once, the row sliding in from [param slide] places before it,
## towards [param direction] (-1 or 1).
func jump(index: int, direction: int, slide: float) -> void:
	var ahead := posmod(index - _position, _count())
	_position = _on_row(_position + (ahead if ahead * 2 <= _count() else ahead - _count()))
	_still_at(_position - direction * slide)
	_turn.release()
	_jumped()


## Steps once towards [param direction] (-1 or 1), then again and again, faster, until [method release].
func hold(direction: int) -> void:
	step(direction)
	_held = direction
	_repeat.start()


## Stops the steps of [param direction] at once: no step is left pending.
func release(direction: int) -> void:
	if _held == direction:
		_held = 0


## One step towards [param direction] (-1 or 1); a direction held stays held.
func step(direction: int) -> void:
	if _count() < 2:
		return
	Sounds.play(SoundEffects.Cue.GAME)
	_position = _on_row(_position + direction)
	_turn.release()
	_stepped(direction)


## Turns the selected game while [param stick] (each axis from -1 to 1) is pushed (see [StickTurn]).
func inspect(stick: Vector2) -> void:
	_stick = stick


## Turns the selected game with a finger dragged [param pixels] over it; it comes back to the front once
## [method let_go] (see [StickTurn]).
func touch_turn(pixels: Vector2) -> void:
	_turn.touch(pixels)


func let_go() -> void:
	_turn.let_go()


## A frame's move of [param delta] seconds: the step a held direction has due, then the scroll springing after the
## selection.
func _move(delta: float) -> void:
	if _held != 0 and _repeat.due(delta):
		step(_held)
	_spring.target = _position
	# Stood since its last move, the row is drawn there first: this frame's time passed before it stood, and a slide
	# moved by it would first show a third of its way in, where a row at rest on the game before stands.
	if not _stood:
		_spring.step(delta)
	_stood = false
	_scroll = _spring.position


## Stands the row still at [param at] on the endless row, no spring left.
func _still_at(at: float) -> void:
	_scroll = at
	_spring = Motion.Spring.new(at)
	_stood = true


## [param at] as the row counts it: any whole number round the ring, the first or the second of two games
## side by side ([method GamesLayout.offsets]), so that either way from one leads to the other.
func _on_row(at: int) -> int:
	return posmod(at, 2) if _count() == 2 else at


## A game drawn in a row ([method drawn]): its key, the middle of its top on the screen (px of the canvas), its height
## there, and how present it is, from 0 (gone) to 1.
class Drawn:
	var key: String
	var crown: Vector2
	var height: float
	var presence: float

	func _init(drawn_key: String, view: MediaView, drawn_presence: float) -> void:
		key = drawn_key
		crown = view.crown()
		height = view.on_screen().size.y
		presence = drawn_presence
