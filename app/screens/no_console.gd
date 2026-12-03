# SPDX-License-Identifier: GPL-3.0-or-later
class_name NoConsole
extends Page
## Nothing set up yet: one thing to do, add a console. Y opens the settings, as on the consoles
## screen. It answers `add` or `settings`.

var android: AndroidServices = Android

@onready var _scan: Button = %Scan
@onready var _add: Button = %Add
@onready var _apps: Button = %Apps


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_wire_focus(false, false)


func _wire_focus(can_scan: bool, can_apps: bool) -> void:
	var btns: Array[Button] = []
	if can_scan:
		btns.append(_scan)
	btns.append(_add)
	if can_apps:
		btns.append(_apps)
	for i in btns.size():
		var b := btns[i]
		b.focus_neighbor_top = b.get_path_to(btns[i - 1] if i > 0 else btns[0])
		b.focus_neighbor_bottom = b.get_path_to(btns[i + 1] if i + 1 < btns.size() else btns[btns.size() - 1])
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed(&"open_settings"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.SETTINGS)
		done.emit(&"settings")


func _open(_request: Variant) -> void:
	var can_scan := android != null and android.supports_root_scan()
	var can_apps := android != null and android.supports_apps_hub()
	_scan.visible = can_scan
	_apps.visible = can_apps
	_wire_focus(can_scan, can_apps)
	if can_scan:
		_scan.grab_focus()
	else:
		_add.grab_focus()


func _on_scan_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	done.emit(&"scan_roots")


func _on_add_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	done.emit(&"add")


func _on_apps_pressed() -> void:
	Sounds.play(SoundEffects.Cue.OPEN)
	done.emit(&"app_drawer")
