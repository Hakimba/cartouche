# SPDX-License-Identifier: GPL-3.0-or-later
class_name ScreenShare
extends RefCounted
## Parts of a scene drawn on a dual-screen device's lower screen while it shows: moved onto its stage, then back to
## their places among their parent's children.

var parts: Array[Node] = []
## Where each part stood while it is shared: its parent, and its place among the parent's children.
var _parents: Dictionary[Node, Node] = {}
var _places: Dictionary[Node, int] = {}


func _init(shared: Array[Node]) -> void:
	parts = shared


func is_shared() -> bool:
	return not _parents.is_empty()


## Moves the parts onto [param stage], each in the order it had.
func share(stage: Node) -> void:
	if is_shared():
		return
	for part in parts:
		_parents[part] = part.get_parent()
		_places[part] = part.get_index()
	for part in parts:
		part.reparent(stage, false)


## Moves the parts back where they were, the first first, so that each finds its neighbours there.
func take_back() -> void:
	var back := parts.duplicate()
	back.sort_custom(func(a: Node, b: Node) -> bool: return _places[a] < _places[b])
	for part: Node in back:
		part.reparent(_parents[part], false)
		_parents[part].move_child(part, _places[part])
	_parents.clear()
	_places.clear()


## Frees the parts still shared, out of their owner's tree: at once, so that none runs a frame past it.
func free_shared() -> void:
	if not is_shared():
		return
	for part in parts:
		part.get_parent().remove_child(part)
		part.queue_free()
	_parents.clear()
	_places.clear()
