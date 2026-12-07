# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxOpening
extends RefCounted
## How a box opens, as its note says (scripts/import_boxes.py): a keep case round its spine, its `Spine` turning half
## the way on the back's edge and its front half (`Lid`, under it) the other half on the spine's front edge; a box
## with a `Lid` alone turns it the whole way; a card box opens its end flap first, its tongue turning back on it as
## its keys say, then its dust flaps outward, and its tray, on its own, slides out with the cartridge. Each part turns
## about its own origin (its hinge), from its pose at rest.

## The share of a card box's opening its flap and its dust flaps take: the flap is clear of the dust flaps before
## they turn past it. How far a dust flap turns.
const _FLAP := Vector2(0.0, 0.6)
const _DUST := Vector2(0.45, 1.0)
const _DUST_TURN := deg_to_rad(100.0)

var _axis: Vector3
var _opens: float
var _card: bool
## The spine and the lid, or the lid alone, each turning its share of the way.
var _turning: Array[Node3D] = []
var _tongue: Node3D
## The tongue's turn on the flap, read between these keys: x the flap's degrees, y the tongue's.
var _tongue_keys := PackedVector2Array()
var _dust: Array[Node3D] = []
## Each dust flap's turn, as an axis whose length is the share of [constant _DUST_TURN] it turns (and its way).
var _dust_turns: Array[Vector3] = []
var _tray: Node3D
var _slide := Vector3.ZERO
var _rest: Dictionary[Node3D, Transform3D] = {}


## How [param box] opens, as [param note] says.
static func of(box: Node3D, note: Dictionary) -> BoxOpening:
	var opening := BoxOpening.new()
	var axis: PackedFloat64Array = note["hinge_axis"]
	var opens: float = note["opens_deg"]
	opening._axis = _vector(axis)
	opening._opens = deg_to_rad(opens)
	opening._card = note.get("kind") == "card"
	for part: String in ["Spine", "Lid"]:
		var turning := box.find_child(part, true, false) as Node3D
		if turning:
			opening._turning.append(turning)
	if "slide_mm" in note:
		var slide_mm: float = note["slide_mm"]
		var slide_axis: PackedFloat64Array = note["slide_axis"]
		opening._tray = box.find_child("Tray", true, false)
		opening._slide = _vector(slide_axis) * slide_mm * MeshBuilder.UNITS_PER_MM
	if "tongue" in note:
		var tongue: Dictionary = note["tongue"]
		var tongue_node: String = tongue["node"]
		opening._tongue = box.find_child(tongue_node, true, false)
		for key: PackedFloat64Array in tongue["keys"]:
			opening._tongue_keys.append(Vector2(key[0], key[1]))
	for dust: Dictionary in note.get("dust", []):
		var dust_node: String = dust["node"]
		var dust_axis: PackedFloat64Array = dust["axis"]
		var turn: float = dust["turn"]
		opening._dust.append(box.find_child(dust_node, true, false))
		opening._dust_turns.append(_vector(dust_axis) * turn)
	for part: Node3D in opening._turning + opening._dust + [opening._tongue, opening._tray]:
		if part:
			opening._rest[part] = part.transform
	return opening


## The way its tray slides out, of length 1; none for a box without one.
func slide() -> Vector3:
	return _slide.normalized()


## How far its tray slides out, in its box's frame; none for a box without one.
func pull() -> Vector3:
	return _slide


## The tray its medium rides out on; none for a box without one.
func tray() -> Node3D:
	return _tray


## Stands its parts [param share] of the way open, from 0 (closed) to 1, its tray [param out] of the way out.
func pose(share: float, out: float) -> void:
	var opening := _part(share, _FLAP) if _card else share
	var angle := -_opens * opening
	for part in _turning:
		_turn(part, _axis, angle / _turning.size())
	if _tongue:
		_turn(_tongue, _axis, deg_to_rad(_tongue_turn(rad_to_deg(-angle))))
	for at in _dust.size():
		var turn := _dust_turns[at]
		_turn(_dust[at], turn.normalized(), _DUST_TURN * turn.length() * _part(share, _DUST))
	if _tray:
		_tray.transform = _rest[_tray].translated(_slide * out)


func _turn(part: Node3D, axis: Vector3, angle: float) -> void:
	part.transform = _rest[part] * Transform3D(Basis(axis, angle), Vector3.ZERO)


## The tongue's degrees when the flap has turned [param flap] degrees.
func _tongue_turn(flap: float) -> float:
	for at in range(1, _tongue_keys.size()):
		var to := _tongue_keys[at]
		if to.x >= flap:
			var from := _tongue_keys[at - 1]
			return lerpf(from.y, to.y, (flap - from.x) / (to.x - from.x))
	return _tongue_keys[-1].y


static func _part(share: float, span: Vector2) -> float:
	return clampf((share - span.x) / (span.y - span.x), 0.0, 1.0)


static func _vector(xyz: PackedFloat64Array) -> Vector3:
	return Vector3(xyz[0], xyz[1], xyz[2])
