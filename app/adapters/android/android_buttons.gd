# SPDX-License-Identifier: GPL-3.0-or-later
class_name AndroidButtons
extends RefCounted
## Makes the controller's buttons mean what Android says they mean. Android names each button as
## the device's settings do (some devices let the user swap A and B), and confirms with A and goes
## back with B. Godot's bundled controller database maps some devices by position instead (A is the
## bottom button, whatever its label), which would swap A and B in Cartouche alone: their mapping
## is replaced by the plugin's, which keeps the buttons as Android sends them and names the sticks
## and triggers by the axes the controller has (Godot's own numbering of them swaps L2 and R2 on some).


## Replaces the mapping of every controller, connected now or later, by what [param mapping_of] tells
## for its guid; a controller it knows nothing of keeps the engine's.
static func follow_android(mapping_of: Callable) -> void:
	for device in Input.get_connected_joypads():
		_follow(device, mapping_of)
	Input.joy_connection_changed.connect(func(device: int, connected: bool) -> void:
		if connected:
			_follow(device, mapping_of))


static func _follow(device: int, mapping_of: Callable) -> void:
	var guid := Input.get_joy_guid(device)
	var name := Input.get_joy_name(device).replace(",", " ")
	var mapping: String = mapping_of.call(guid)
	Input.remove_joy_mapping(guid)
	if mapping.is_empty():
		Diagnostics.trace("input", "%s (%s): buttons and axes as Android sends them" % [name, guid])
	else:
		Input.add_joy_mapping("%s,%s,%s,platform:Android" % [guid, name, mapping], true)
