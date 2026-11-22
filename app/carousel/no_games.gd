# SPDX-License-Identifier: GPL-3.0-or-later
class_name NoGames
extends VBoxContainer
## A console with no game yet, in the middle of its games screen: it says so and where its games go; when the player's
## RomM server holds games of it, "or" and the chip by the clock's twin, which a finger presses as well.

const _TITLE_PX := 40
const _LINE_PX := 24
## The folder's line and the "or", quieter than the title.
const _QUIET := 0.62

var _title := _label(_TITLE_PX)
var _folder := _label(_LINE_PX)
var _server := HBoxContainer.new()
var _or := _label(_LINE_PX)
var _chip := ShelfChip.new()


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override(&"separation", 12)
	_server.alignment = BoxContainer.ALIGNMENT_CENTER
	_server.add_theme_constant_override(&"separation", 14)
	_server.mouse_filter = MOUSE_FILTER_IGNORE
	_folder.modulate.a = _QUIET
	_or.modulate.a = _QUIET
	_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(_title)
	add_child(_folder)
	add_child(_server)
	_server.add_child(_or)
	_server.add_child(_chip)
	_name()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_name()


## Shown, with the way up to the server's games when [param with_server] (it holds games of the console).
func show_for(with_server: bool) -> void:
	_server.visible = with_server
	show()


## Whether it shows the way up to the server's games.
func served() -> bool:
	return _server.visible


func _name() -> void:
	_title.text = tr("No games yet")
	_folder.text = tr("Copy games into its folder")
	_or.text = tr("or")


static func _label(px: int) -> StudioLabel:
	var label := StudioLabel.new()
	label.theme_type_variation = &"ScreenTitle"
	label.add_theme_font_size_override(&"font_size", px)
	label.add_theme_constant_override(&"outline_size", 0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = MOUSE_FILTER_IGNORE
	return label
