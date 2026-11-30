# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameCloseUp
extends Node
## The selected game of the games row brought close to read its label, and sent back, as [BoxCloseUp] does a box of
## the shelf: it travels upright to the middle of the screen as the properties bring it, in its own view and light
## ([MediaView]), the other games and the screen's texts fading as it leaves, its hints coming as it arrives; held
## L1 / R1 or a pinch zoom it, the left stick or the D-pad move it to read every part of it once it stands past the
## screen's edges, and a flick of the right stick left or right turns it round, front to back; B sends it back to its
## place, facing front.

## The screen's texts fade to [param alpha], and come back.
signal texts_faded(alpha: float)

## How big it stands at first: its longer side this many world units, a little larger than its properties show it.
const _FIT := 1.5
## How far the stick moves it, the screen's height a second pushed all the way; past the screen's edges by at most
## this share of it, so its edge comes clear.
const _MOVE_SPEED := 0.9
const _MARGIN := 0.04
## How far the right stick goes before it flicks the game round; how fast it turns round, as the share left each
## second shrinks.
const _FLICK := 0.6
const _TURN_RATE := 12.0

var row: ShelfRow
var hints: Control

var _lent: LabelledModel
var _medium: MediaView
## The model's centre and its width and height, in its own space; its size at first, in world units over its own.
var _centre := Vector3.ZERO
var _extent := Vector2.ONE
var _size := 1.0
var _amount := 0.0
var _zoom := 1.0
var _move: Tween
var _pinch := Pinch.new()
## How far it is moved, as shares of the screen's height; how far it is turned about its height and where it turns
## to, in radians; whether the right stick is still out from its last flick; how it was looked over as it started back.
var _moved := Vector2.ZERO
var _turned := 0.0
var _turn_to := 0.0
var _flicked := false
var _left_from := Vector3.ZERO


func is_moving() -> bool:
	return _move != null and _move.is_running()


## Brings the selected game close: false when its model cannot leave the row (none placed, or lent already).
func come() -> bool:
	_lent = row.lend_selected()
	if not _lent:
		return false
	var model := _lent.instance
	var box := Plinth.bounds(model, _lent)
	_centre = box.get_center()
	_extent = Vector2(box.size.x, box.size.y)
	_size = _FIT / maxf(_extent.x, _extent.y)
	_zoom = 1.0
	_moved = Vector2.ZERO
	_turned = 0.0
	_turn_to = 0.0
	_flicked = false
	_medium = MediaView.new()
	_medium.camera = get_viewport().get_camera_3d()
	add_child(_medium)
	_lent.lend()
	var medium := row.selected_medium()
	_medium.show_medium(model, StudioLights.rig_of(medium, &"games"), StudioLights.rig_of(medium, &"games", true))
	_medium.crossfade(0.0 if row.label_images and row.label_images.has_texture(row.selected_game()) else 1.0)
	hints.show()
	_travel(true)
	return true


## Sends the game back to its place: true once there, false when stopped on its way.
func leave() -> bool:
	_left_from = Vector3(_moved.x, _moved.y, _turned)
	if not await Motion.played(_travel(false)):
		return false
	if _lent:
		_lent.take_back()
		_lent = null
	if _medium:
		_medium.queue_free()
		_medium = null
	row.stand(SelectedStand.new())
	row.neighbours = 1.0
	# Drawn by the row in this very frame, as the properties do: a frame later, the model would show once outside its view.
	row.arrange()
	hints.hide()
	return true


## Zooms the game as L1 / R1 are held, for [param delta] seconds.
func zoom(delta: float) -> void:
	var held := Input.get_axis(&"label_zoom_out", &"label_zoom_in")
	if not is_zero_approx(held):
		_zoom_by(pow(LabelChooser.ZOOM_SPEED, held * delta))


## Moves the game as [param move] (the left stick or the D-pad) pushes, for [param delta] seconds, within the room its
## zoom leaves; a flick of [param turn] (the right stick across) turns it round.
func look(move: Vector2, turn: float, delta: float) -> void:
	var pushed := absf(turn) > _FLICK
	if pushed and not _flicked:
		_turn_to += PI * signf(turn)
	_flicked = pushed
	var turned := _turn_to if absf(_turn_to - _turned) < 0.001 else lerpf(_turned, _turn_to, 1.0 - exp(-_TURN_RATE * delta))
	var room := _room()
	_moved = (_moved - move * _MOVE_SPEED * delta).clamp(-room, room)
	_turned = turned
	# Placed every frame, still or not: its view takes its own size once it stands still ([method MediaView.place]).
	_stand()


func pinch(event: InputEventMagnifyGesture) -> void:
	_zoom_by(_pinch.factor(event))


func _zoom_by(factor: float) -> void:
	var zoomed := clampf(_zoom * factor, 1.0, BoxRow.MAX_ZOOM)
	if zoomed != _zoom:
		_zoom = zoomed
		_moved = _moved.clamp(-_room(), _room())


## How far, as shares of the screen's height, the game may be moved each way: as far as it stands past the screen's
## edges, along each axis apart; none along one where it fits inside.
func _room() -> Vector2:
	var shown := _extent * _size * _zoom / _seen_height()
	var screen := get_viewport().get_visible_rect().size
	var past := (shown - Vector2(screen.x / screen.y, 1.0)) / 2.0
	return Vector2(past.x + _MARGIN if past.x > 0.0 else 0.0, past.y + _MARGIN if past.y > 0.0 else 0.0)


## The world's height the camera sees where the game stands close.
func _seen_height() -> float:
	var camera := get_viewport().get_camera_3d()
	return 2.0 * _depth(camera) * tan(deg_to_rad(camera.fov) / 2.0)


## How far in front of [param camera] the row stands, along its view.
func _depth(camera: Camera3D) -> float:
	return (row.global_position - camera.global_position).dot(-camera.global_basis.z)


func _travel(coming: bool) -> Tween:
	_move = Motion.restart(self, _move)
	var seconds := StudioTokens.TR_PROPERTIES_TRAVEL_S
	_move.tween_method(_place.bind(coming), 0.0, seconds, seconds)
	return _move


## [param t] seconds into the way to the close-up, [param coming], or back: what leaves fades as the game starts, what
## arrives comes as it ends.
func _place(t: float, coming: bool) -> void:
	var seconds := StudioTokens.TR_PROPERTIES_TRAVEL_S
	var fade := StudioTokens.TR_PROPERTIES_FADE_S
	var travel := Motion.phase(t, 0.0, seconds, StudioTokens.TR_PROPERTIES_TRAVEL_S_CURVE)
	var leaving := 1.0 - Motion.phase(t, 0.0, fade)
	var arriving := Motion.phase(t, seconds - fade, fade)
	_amount = travel if coming else 1.0 - travel
	if not coming:
		# Back to its place facing front, the nearer way round, at its first size.
		var front := roundf(_left_from.z / TAU) * TAU
		_moved = Vector2(_left_from.x, _left_from.y) * (1.0 - travel)
		_turned = lerpf(_left_from.z, front, travel)
		_zoom = lerpf(_zoom, 1.0, travel)
	texts_faded.emit(leaving if coming else arriving)
	hints.modulate.a = arriving if coming else leaving
	row.neighbours = 1.0 - _amount
	_stand()


## Stands the game where its travel, zoom, move and turn have it, and draws it there.
func _stand() -> void:
	if not _medium:
		return
	var seen := _seen_height()
	var camera := get_viewport().get_camera_3d()
	# The middle of the screen where the row stands, moved along the camera's own right and up.
	var centre := camera.project_position(get_viewport().get_visible_rect().get_center(), _depth(camera))
	centre += (camera.global_basis.x * _moved.x - camera.global_basis.y * _moved.y) * seen
	var basis := Basis(Vector3.UP, _turned).scaled(Vector3.ONE * _size * _zoom)
	var middle := row.to_local(centre)
	var close := Transform3D(basis, middle - basis * _centre)
	var at := row.selected_in_row().interpolate_with(close, _amount)
	row.stand(SelectedStand.outside(at, 0.0, 0.0, _amount))
	_medium.place(row.global_transform * at, 0.0)
