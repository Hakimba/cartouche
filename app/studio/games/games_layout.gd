# SPDX-License-Identifier: GPL-3.0-or-later
class_name GamesLayout
extends RefCounted
## The games row's poses in the fitted frame. MediaView owns the arc and pose interpolation.

const FILE := "res://data/media_poses.json"

static var _poses: Dictionary = {}

var chosen: Transform3D
var side: Vector2
var side_size: float


## A bounded set of candidates, so a large library never adds per-frame work: those of a row drawn [param within]
## places from its centre. MediaView orders them. Two games stand side by side, the first on the left: round a ring
## each would stand on both sides of the other, and jump from one to the other as the row moves. One game stands
## alone: round a ring of one it would be back in the middle at every place the row slides by.
static func offsets(count: int, scroll: float, within := MediaView.DRAWN_WITHIN) -> Dictionary[int, float]:
	if count == 1:
		return {0: -scroll}
	if count == 2:
		return {0: -scroll, 1: 1.0 - scroll}
	var span := 2 * ceili(within) + 1
	var start := floori(scroll) - ceili(within) if count > span else 0
	var local := MediaView.drawing_order(mini(count, span), scroll - start, within)
	var shown: Dictionary[int, float] = {}
	for index in local:
		var game := posmod(start + index, count)
		shown[game] = MediaView.offset(game, scroll, count)
	return shown


## How present a game [param offset] places from the middle is in a row of [param count]: whole, but gone over the half
## place before the ring's far side, where it passes from one end of the row to the other; one game, or two side by
## side, pass nowhere.
static func presence(count: int, offset: float) -> float:
	return 1.0 if count <= 2 else clampf(count - 2.0 * absf(offset), 0.0, 1.0)


## The games of [method offsets] nearest the middle first: the middle one's picture is asked before its neighbours'.
static func nearest_first(shown: Dictionary[int, float]) -> Array[int]:
	var nearest: Array[int] = []
	nearest.assign(shown.keys())
	nearest.reverse()
	return nearest


## Drops the file read, so that the next layout follows a file the debug bridge reloaded.
static func forget() -> void:
	_poses.clear()


func _init(medium: String) -> void:
	if _poses.is_empty():
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		_poses = data["media"]
	var cart := MediumManifest.is_cartridge(medium)
	var pose: Dictionary = _poses.get(medium, _poses["ps2_dvd"])
	var size: float = pose["scale"]
	var angles: Array = pose["rotation"]
	var position: Array = pose["position"]
	chosen = Transform3D(Basis.from_euler(_vector(angles) * PI / 180.0).scaled(Vector3.ONE * size), _vector(position))
	side = Vector2(1.25, 0.02) if cart else Vector2(0.96, -0.25)
	# Neighbours are a share of the chosen one: a medium posed smaller stands smaller beside it too.
	side_size = (0.7765 if cart else 0.7179) * size


static func _vector(xyz: Array) -> Vector3:
	var x: float = xyz[0]
	var y: float = xyz[1]
	var z: float = xyz[2]
	return Vector3(x, y, z)


## Where a game [param offset] places from the centre stands; on a [param level] row, those past the neighbours at their
## height ([method MediaView.standing]).
func standing(offset: float, pose_amount := 1.0, seconds := 0.0, floating := false, level := false) -> Transform3D:
	var start := chosen
	start.basis = Basis(Quaternion.IDENTITY.slerp(chosen.basis.get_rotation_quaternion(), pose_amount)) \
		.scaled(chosen.basis.get_scale())
	var at := MediaView.standing(offset, start, side, side_size, level)
	if floating:
		var share := (1.0 - MediaView.softness(offset)) * pose_amount
		var t := 1.6 * seconds
		at.origin.y += 0.05 * (1.0 - cos(t)) / 2.0 * share
		at.basis = Basis(Vector3.UP, deg_to_rad(sin(t / 2.0) * 7.0 * share)) * at.basis
	return at
