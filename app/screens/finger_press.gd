# SPDX-License-Identifier: GPL-3.0-or-later
class_name FingerPress
extends RefCounted
## A finger lifted on a control presses it, as the pad would: only the last finger put down on it, lifted inside it,
## not cancelled.

## The finger put down, -1 for none.
var _finger := -1


## [param events] pressed in turn, then let go in the other order a frame later, as real presses are.
static func press(node: Node, events: Array[InputEvent]) -> void:
	for event in events:
		Input.parse_input_event(event)
	await node.get_tree().process_frame
	events.reverse()
	for event in events:
		var up := event.duplicate() as InputEvent
		up.set(&"pressed", false)
		Input.parse_input_event(up)


## Whether [param event], reaching [param control], is the finger put down on it lifted on it; a touch goes no
## further.
func lifted(control: Control, event: InputEvent) -> bool:
	var touch := event as InputEventScreenTouch
	if touch == null:
		return false
	control.accept_event()
	if touch.pressed:
		_finger = touch.index
		return false
	var inside := touch.index == _finger and not touch.canceled and Rect2(Vector2.ZERO, control.size).has_point(touch.position)
	_finger = -1
	return inside
