# SPDX-License-Identifier: GPL-3.0-or-later
class_name Pinch
extends RefCounted
## How much closer a pinch brings what it zooms. Godot hands the same pinch over twice in a frame: only the first
## counts.

var _seen: Array = []


## How many times closer [param event] zooms (further below 1); 1 for the same pinch handed over again.
func factor(event: InputEventMagnifyGesture) -> float:
	var seen := [Engine.get_process_frames(), event.position, event.factor]
	if seen == _seen:
		return 1.0
	_seen = seen
	return event.factor
