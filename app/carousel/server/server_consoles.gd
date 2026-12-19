# SPDX-License-Identifier: GPL-3.0-or-later
class_name ServerConsolesView
extends Control
## The server's consoles, above the ring (R1 + up), only to add them: a row of tiles as the shelf's boxes stand, the one
## in the middle larger, its name in the pill and, under it, how many games the server holds of it and what A does.
## Cartouche's own logo for its consoles; RomM's icon (`<server>/assets/platforms/<slug>.svg`, kept by the plugin), or
## the console's name on a plain tile when the server has none, for the others. A console already on the device, one
## coming to Cartouche and one it does not take stand greyed, and A does nothing on them. The core makes the slugs of
## one console one tile, their games added up. At rest it draws nothing new: its glide ends.

const _ROW_Y := 400.0
const _PILL_TOP := 520.0
const _HERO := 1.6
const _HERO_GAP := 24.0
const _GAP := 16.0
const _GREYED := 0.45
## RomM's icon fills this box of a tile, drawn for the tile in the middle.
const _ICON := Vector2(116.0, 90.0)
const _NAME_PX := 22.0
const _GLIDE_S := 0.2

## The pictures greyed already, by the picture shown whole.
static var _grey: Dictionary[Texture2D, Texture2D] = {}

var android: AndroidServices = Android
## The folder of the console model shown for a platform id ([method Appearance.console_of]); none for a platform
## Cartouche does not draw.
var folder_of: Callable

var _consoles: Array[AndroidServices.ServerConsole] = []
var _tiles: Array[RailTile] = []
## The console in the middle, and where the row stands as it glides to it, in tiles.
var _at := 0
var _along := 0.0
var _glide: Tween

@onready var _stage: Control = $Stage
@onready var _pill: GameTitlePill = %ServerPill
@onready var _line: ServerStateLine = %ServerLine


## Shows [param consoles], the one in the middle kept when it is still there, else the first.
func show_consoles(consoles: Array[AndroidServices.ServerConsole]) -> void:
	var kept := _consoles[_at].slug if _at < _consoles.size() else ""
	_consoles = consoles
	_at = maxi(0, consoles.find_custom(func(console: AndroidServices.ServerConsole) -> bool: return console.slug == kept))
	_along = _at
	for tile in _tiles:
		tile.queue_free()
	_tiles.clear()
	for console in consoles:
		_tiles.append(_tile(console))
	_place()
	_show_selected(0)
	Diagnostics.trace("server", "%d consoles of the server shown" % consoles.size())


## The console in the middle; null when the server has none.
func selected() -> AndroidServices.ServerConsole:
	return _consoles[_at] if _at < _consoles.size() else null


## Whether A adds the console in the middle: one Cartouche has that is not on the device yet.
func addable() -> bool:
	return selected() != null and selected().stands == &"addable"


## The next console in [param direction] (-1 or 1) in the middle; false at either end.
func step(direction: int) -> bool:
	var to := _at + direction
	if to < 0 or to >= _consoles.size():
		return false
	_at = to
	Sounds.play(SoundEffects.Cue.CONSOLE)
	_glide = Motion.restart(self, _glide)
	_glide.tween_method(func(along: float) -> void:
		_along = along
		_place(), _along, float(_at), _GLIDE_S).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_show_selected(direction)
	return true


## The tile under [param point] (px of the canvas), as places from the one in the middle; [constant ConsoleRail.NO_TILE]
## for none.
func tile_under(point: Vector2) -> int:
	if not is_visible_in_tree():
		return ConsoleRail.NO_TILE
	for i in _tiles.size():
		if (_tiles[i].get_global_transform() * Rect2(Vector2.ZERO, _tiles[i].size)).has_point(point):
			return i - _at
	return ConsoleRail.NO_TILE


## How far it has come in, from 0 (above, out of sight, [param above_px] higher) to 1 (in place).
func come(amount: float, above_px: float) -> void:
	# Its offsets, not its position: the stage stays anchored on the screen's centre, whatever its shape.
	var drop := (amount - 1.0) * above_px
	_stage.offset_top = drop - CarouselLayout.FRAME.y / 2.0
	_stage.offset_bottom = drop + CarouselLayout.FRAME.y / 2.0
	modulate.a = amount


func _show_selected(direction: int) -> void:
	var console := selected()
	_pill.visible = console != null
	if console == null:
		return
	_pill.show_title(_name_of(console), [] as Array[Vector2i], direction)
	_pill.move_top(_PILL_TOP)
	var games := tr_n("{count} game on the server", "{count} games on the server", console.games).format(
		{"count": console.games})
	var said: String = {
		&"on_device": tr("Already added"),
		&"coming": tr("Coming soon to Cartouche"),
		&"unsupported": tr("Not in Cartouche yet"),
	}.get(console.stands, "")
	_line.show_parts(games, tr("Add this console") if console.stands == &"addable" else "", said)


## Cartouche's name for one of its consoles, RomM's for the others.
func _name_of(console: AndroidServices.ServerConsole) -> String:
	for platform in android.catalog.platforms:
		if console.has_platform_id and platform.id == console.platform_id:
			return platform.name
	return console.name


## Each tile at its place round the middle: the middle one larger, the others side by side beyond it.
func _place() -> void:
	for i in _tiles.size():
		var off := i - _along
		var away := absf(off)
		var grown := lerpf(_HERO, 1.0, minf(away, 1.0))
		var x := 0.0
		if away > 0.0:
			var first := RailTile.SIZE.x * _HERO / 2.0 + _HERO_GAP + RailTile.SIZE.x / 2.0
			x = signf(off) * (first * minf(away, 1.0) + maxf(away - 1.0, 0.0) * (RailTile.SIZE.x + _GAP))
		var tile := _tiles[i]
		tile.scale = Vector2.ONE * grown
		tile.position = Vector2(CarouselLayout.FRAME.x / 2.0 + x, _ROW_Y) - RailTile.SIZE / 2.0


func _tile(console: AndroidServices.ServerConsole) -> RailTile:
	var folder: String = folder_of.call(console.platform_id) if console.has_platform_id else ""
	var tile := RailTile.of(folder)
	tile.pivot_offset = RailTile.SIZE / 2.0
	_stage.add_child(tile)
	if console.stands != &"addable":
		tile.modulate.a = _GREYED
		tile.logo().texture = _greyed(tile.logo().texture)
	if folder.is_empty():
		var named := _Name.new(console.name)
		tile.add_child(named)
		_show_icon(console.slug, tile, named)
	return tile


## RomM's icon of [param slug] on [param tile] in place of [param named], once the plugin has it; the name stays
## when the server has none.
func _show_icon(slug: String, tile: RailTile, named: Control) -> void:
	var answer := await android.server_icon(slug)
	if not answer.ok or not is_instance_valid(tile):
		return
	var svg := FileAccess.get_file_as_bytes(answer.path)
	var image := Image.new()
	if svg.is_empty() or image.load_svg_from_buffer(svg) != OK or image.is_empty():
		Diagnostics.trace("server", "icon of %s unreadable" % slug)
		return
	# Drawn at the size the middle tile shows it, never scaled up.
	var fit := minf(_ICON.x / image.get_width(), _ICON.y / image.get_height()) * _HERO
	image.load_svg_from_buffer(svg, fit)
	var icon := TextureRect.new()
	icon.mouse_filter = MOUSE_FILTER_IGNORE
	icon.texture = _greyed(ImageTexture.create_from_image(image))
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.size = _ICON
	icon.position = (RailTile.SIZE - _ICON) / 2.0
	named.queue_free()
	tile.add_child(icon)


## [param picture] in greys, made once: a greyed tile's logo.
static func _greyed(picture: Texture2D) -> Texture2D:
	if picture == null or picture.get_width() <= 1:
		return picture
	if picture not in _grey:
		var image := picture.get_image()
		if image.is_compressed():
			image.decompress()
		image.convert(Image.FORMAT_RGBA8)
		for y in image.get_height():
			for x in image.get_width():
				var color := image.get_pixel(x, y)
				var grey := color.get_luminance()
				image.set_pixel(x, y, Color(grey, grey, grey, color.a))
		_grey[picture] = ImageTexture.create_from_image(image)
	return _grey[picture]


## A console's name, on the plain tile of a console the server has no icon of.
class _Name:
	extends Control

	var _text: StudioText

	func _init(shown: String) -> void:
		mouse_filter = MOUSE_FILTER_IGNORE
		size = RailTile.SIZE
		_text = StudioText.new(shown, StudioTokens.Face.JAKARTA_800, _NAME_PX)
		_text.fit(RailTile.SIZE.x - _GAP)

	func _draw() -> void:
		_text.draw(self, Vector2((size.x - _text.width) / 2.0, (size.y - _text.height) / 2.0), Backdrop.palette.mute)
