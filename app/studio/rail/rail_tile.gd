# SPDX-License-Identifier: GPL-3.0-or-later
class_name RailTile
extends Control
## One tile of the consoles rail: a satin tile of radius 19.2 px holding the console's logo made for the
## rail-tile slot ([LogoView]), centred. [method reflected] makes its floor reflection: the same tile
## mirrored under its bottom edge, whose mask the rail's group gives it. A tile, not its reflection, carries the
## badge telling the new games of its console ([RailBadge]).

const SIZE := Vector2(151.04, 102.4)
const RADIUS := 19.2
## The reflection starts this far under the tile's bottom edge.
const REFLECTION_GAP := 4.48
const HUBS := {
	"__hub:recent": {"title": "Last\nPlayed", "gel": Color(0.95, 0.72, 0.25)},
	"__hub:pc": {"title": "PC\nGames", "gel": Color(0.32, 0.72, 1.0)},
	"__hub:apps": {"title": "App\nDrawer", "gel": Color(0.68, 0.45, 0.98)},
}

var _console := ""
var _logo := LogoView.new()
var _hub_label: Label
## None on a reflection.
var _badge: RailBadge


static func is_hub(folder: String) -> bool:
	return HUBS.has(folder)


static func hub_gel(folder: String) -> Color:
	return LinuxStore.as_dict(HUBS[folder]).get("gel", StudioTokens.NEUTRAL) if HUBS.has(folder) else StudioTokens.NEUTRAL


## The face: the satin box with its radius, which is the tile's own and not satin's.
class Face:
	extends SatinPanel

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED or what == NOTIFICATION_READY:
			_backing.place(Rect2(Vector2.ZERO, size), RADIUS)


## The face of a reflection: the satin box without its outer shadows, which the mirror does not show.
class Plain:
	extends Control

	var _backing := SatinPanel.Backing.of(self, Plain._material())

	func _init() -> void:
		mouse_filter = MOUSE_FILTER_IGNORE
		size = SIZE
		_backing.place(Rect2(Vector2.ZERO, SIZE))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_THEME_CHANGED:
			_backing.shown = Plain._material()

	static func _material() -> StudioMaterial:
		var shown := StudioMaterial.new(StudioTokens.Look.SATIN)
		shown.radius = RADIUS
		shown.shadows = shown.shadows.filter(func(shadow: StudioMaterial.Shadow) -> bool: return shadow.inset)
		return shown


func _init(mirrored := false) -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	size = SIZE
	custom_minimum_size = SIZE
	var face: Control = Plain.new() if mirrored else Face.new()
	face.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(face)
	face.size = SIZE
	add_child(_logo)


## The tile holding the logo of the console in [param folder] (under res://carousel/consoles).
static func of(folder: String) -> RailTile:
	var tile := RailTile.new()
	if not folder.is_empty():
		tile.name = folder
	tile.show_console(folder)
	tile._badge = RailBadge.new()
	tile.add_child(tile._badge)
	return tile


func show_console(folder: String) -> void:
	_console = folder
	if HUBS.has(folder):
		_logo.visible = false
		if _hub_label == null:
			_hub_label = Label.new()
			_hub_label.mouse_filter = MOUSE_FILTER_IGNORE
			_hub_label.position = Vector2.ZERO
			_hub_label.size = SIZE
			_hub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_hub_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			_hub_label.add_theme_font_size_override(&"font_size", 22)
			add_child(_hub_label)
		_hub_label.visible = true
		_hub_label.text = str(LinuxStore.as_dict(HUBS[folder]).get("title", ""))
		_apply_hub_color()
		return
	_logo.visible = true
	if _hub_label != null:
		_hub_label.visible = false
	_logo.show_logo(LogoView.Slot.RAIL_TILE, folder)
	var picture := _logo.texture.get_size()
	_logo.size = picture
	_logo.position = ((SIZE - picture) / 2.0).round()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and _hub_label != null:
		_apply_hub_color()


func _apply_hub_color() -> void:
	if _hub_label == null:
		return
	var ink := Backdrop.palette.ink if Backdrop.palette else Color.WHITE
	_hub_label.add_theme_color_override(&"font_color", ink)


## The console shown, its folder.
func console() -> String:
	return _console


## Tells [param count] new games of its console, popping in or fading out unless not [param animated].
func announce(count: int, animated := true) -> void:
	# The platform's gel, a console of another model than its base one included.
	var manifest := ConsoleManifest.of(_console)
	var gel := manifest.gel() if manifest else StudioTokens.NEUTRAL
	_badge.show_count(count, gel, Vector2(SIZE.x, 0.0), animated)


## The badge telling the new games of its console.
func badge() -> RailBadge:
	return _badge


## The logo on the tile.
func logo() -> LogoView:
	return _logo


## The same tile mirrored about its bottom edge, [constant REFLECTION_GAP] under it.
func reflected() -> RailTile:
	var mirror := RailTile.new(true)
	mirror.show_console(_console)
	mirror.pivot_offset = Vector2.ZERO
	mirror.scale = Vector2(1.0, -1.0)
	return mirror
