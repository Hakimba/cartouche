# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxPrint
extends SubViewport
## The printed faces of one box drawn into one picture, laid out as the box's sleeve unrolled (scripts/bake_boxes.gd):
## the back, the spine, then the cover, and a patch of a card box's tuck flaps' flat colour. A made-up game's are drawn
## as its label is ([LabelledModel]): its colours from its title; the console's band across the cover, and over the
## console's colour its short name on the spine, then the title; its flaps of the band's colour. A face whose scan is
## given ([method show_scan]) shows it instead, on the case's plastic where it covers only part of it; the flaps then
## take the colour of the cover scan's border. Drawn once each time it is told to; it holds its picture until it is
## cleared.

## The printed faces, in the order the picture lays them out.
enum Face { BACK, SPINE, COVER }

## The faces' keys in a box's print layout ([method draw]).
const _PARTS: Array[String] = ["back", "spine", "cover"]

## The back's height in the picture, in pixels, drawn as sharp as its layout.
const HEIGHT := 512
## The cover's band, as a share of its height (a card box's is taller), or of its width on the left of a jewel case.
const _BAND := 0.085
const _CARD_BAND := 0.11
const _LEFT_BAND := 0.1
## The spine's band, of the console's colour, and the back's, as shares of their height.
const _SPINE_BAND := 0.2
## How much of its length a name made smaller to fit fills.
const _FIT := 0.9
const _BACK_BAND := 0.07
## Where the title stands below the cover's band, as a share of its height, and how tall its letters are.
const _TITLE_BELOW := 0.17
const _TITLE_SIZE := 0.075
## Room for a title or a name inside its face or band, as a share of it.
const _ROOM := 0.86
## A scan drawn larger than it is has its edges raised, by this at most, reached when drawn twice as large.
const _SHARP := 1.1
const _ENLARGED := preload("res://carousel/server/box_scan.gdshader")

## How many times sharper than its layout it is drawn ([method sharpen]).
var _times := 1

@onready var _back: Control = $Back
@onready var _spine: Control = $Spine
@onready var _cover: Control = $Cover
@onready var _faces: Array[Control] = [_back, _spine, _cover]
@onready var _hinge: TextureRect = $Cover/Hinge
@onready var _flap: ColorRect = $Flap


func _ready() -> void:
	size_2d_override_stretch = true
	# The back's colours are its own: the art of the spine and the cover is one.
	var art: ColorRect = _back.get_node("Art")
	art.material = art.material.duplicate()


## Draws [param title]'s faces of [param look]'s box, the spine's band of [param gel], laid out as the box's scene
## keeps them in [param printed] (millimetres: `sheet` the picture's size, `back`, `spine`, `cover`, `flap` their
## rectangles, and `cover_scan`, `back_scan` where a scan covers only part of its face: a jewel case's booklet, through whose hinge on
## the left the spine shows; `gutter` the gap between two parts, each part drawn over its half of it, so that the
## picture's filtering never brings a neighbour's colour onto its edge).
func draw(title: String, look: BoxLook, gel: Color, printed: Dictionary) -> void:
	var back: Rect2 = printed["back"]
	var per_mm := HEIGHT / back.size.y
	var sheet: Vector2 = printed["sheet"]
	_lay(Vector2i((sheet * per_mm).round()))
	var gutter: float = printed.get("gutter", 0.0)
	for at in _faces.size():
		var part: Rect2 = printed[_PARTS[at]]
		var rect := part.grow(gutter / 2.0)
		_place(_faces[at], Rect2(rect.position * per_mm, rect.size * per_mm))
		var scan: TextureRect = _faces[at].get_node("Scan")
		scan.hide()
		var ground: ColorRect = _faces[at].get_node("Ground")
		ground.hide()
		ground.color = look.shell
		var covered: Rect2 = printed.get(_PARTS[at] + "_scan", rect)
		scan.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_place(scan, Rect2((covered.position - rect.position) * per_mm, covered.size * per_mm))
	var face := _cover.size
	var spine := _spine.size
	var art_seed := LabelledModel.demo_seed(title)
	_hinge.hide()
	var flap: Rect2 = printed["flap"]
	_place(_flap, Rect2(flap.position * per_mm, flap.size * per_mm))
	_flap.color = look.band
	(_flap.material as ShaderMaterial).set_shader_parameter(&"scanned", false)
	_place(_hinge, Rect2(0.0, 0.0, (_cover.get_node("Scan") as Control).position.x, face.y))
	_paint(_back, fposmod(art_seed + 0.5, 1.0))
	_paint(_spine, art_seed)
	_paint(_cover, art_seed)
	_band(_back, Rect2(Vector2.ZERO, Vector2(face.x, face.y * _BACK_BAND)), look.band, look.ink, look.text, false)
	_words(_back.get_node("Title") as Label, Rect2(face.x * 0.08, face.y * (_BACK_BAND + 0.02), face.x * 0.84, face.y * 0.1), title,
		face.y * 0.045)
	var short := BoxLook.short_name_of(look.console_id)
	if spine.y >= spine.x:
		_band(_spine, Rect2(Vector2.ZERO, Vector2(spine.x, spine.y * _SPINE_BAND)), gel, Color.WHITE, short, true)
		var below := spine.y * _SPINE_BAND
		_turned(_spine.get_node("Title") as Label, Rect2(0.0, below, spine.x, spine.y - below), title, spine.x * 0.6)
	else:
		# Along a landscape box's long edges, it reads from left to right.
		var band := spine.x * _SPINE_BAND
		_band(_spine, Rect2(Vector2.ZERO, Vector2(band, spine.y)), gel, Color.WHITE, short, false)
		_words(_spine.get_node("Title") as Label, Rect2(band, 0.0, spine.x - band, spine.y), title, spine.y * 0.6)
	if look.band_left:
		var width := face.x * _LEFT_BAND
		_band(_cover, Rect2(Vector2.ZERO, Vector2(width, face.y)), look.band, look.ink, look.text, true)
		_words(_cover.get_node("Title") as Label, Rect2(width + face.x * 0.05, face.y * 0.15, face.x * 0.8, face.y * 0.3), title,
			face.y * _TITLE_SIZE * 1.4)
	else:
		var height := face.y * (_CARD_BAND if look.card else _BAND)
		_band(_cover, Rect2(Vector2.ZERO, Vector2(face.x, height)), look.band, look.ink, look.text, false)
		_words(_cover.get_node("Title") as Label, Rect2(face.x * 0.07, height + face.y * (_TITLE_BELOW - 0.12), face.x * 0.86,
			face.y * 0.24), title, face.y * _TITLE_SIZE * (1.33 if look.card else 1.0))
	render_target_update_mode = SubViewport.UPDATE_ONCE


## Shows [param scan] on [param face] instead of what was drawn there, until drawn again.
func show_scan(face: Face, scan: Texture2D) -> void:
	var shown: TextureRect = _faces[face].get_node("Scan")
	shown.texture = scan
	shown.show()
	_enlarge(shown)
	(_faces[face].get_node("Ground") as ColorRect).show()
	if face == Face.COVER:
		var flap := _flap.material as ShaderMaterial
		flap.set_shader_parameter(&"scan", scan)
		flap.set_shader_parameter(&"scanned", true)
	if face == Face.SPINE and _hinge.size.x > 0.0:
		_hinge.texture = scan
		_hinge.show()
	render_target_update_mode = SubViewport.UPDATE_ONCE


## Drawn [param times] as sharp, laid out the same: a box brought close shows each pixel of its scans.
func sharpen(times: int) -> void:
	if times != _times:
		var laid := size_2d_override if _times > 1 else size
		_times = times
		_lay(laid)
		for part in _faces:
			_enlarge(part.get_node("Scan") as TextureRect)
		render_target_update_mode = SubViewport.UPDATE_ONCE


## Lets go of its picture until drawn again.
func clear() -> void:
	_times = 1
	_lay(Vector2i.ZERO)
	for part in _faces:
		(part.get_node("Scan") as TextureRect).texture = null
	_hinge.texture = null
	(_flap.material as ShaderMaterial).set_shader_parameter(&"scan", null)


## Laid out on [param laid] pixels, drawn on [member _times] as many each way.
func _lay(laid: Vector2i) -> void:
	size_2d_override = laid if _times > 1 else Vector2i.ZERO
	size = laid * _times


## A scan drawn larger than it is takes the filter that keeps its letters' edges; one drawn smaller, the plain one,
## which its mipmaps serve.
func _enlarge(shown: TextureRect) -> void:
	var by := shown.size.y * _times / shown.texture.get_height() if shown.texture else 0.0
	if by <= 1.0:
		shown.material = null
		return
	if not shown.material:
		shown.material = ShaderMaterial.new()
		(shown.material as ShaderMaterial).shader = _ENLARGED
	(shown.material as ShaderMaterial).set_shader_parameter(&"sharp", _SHARP * minf(by - 1.0, 1.0))


static func _place(part: Control, rect: Rect2) -> void:
	part.position = rect.position
	part.size = rect.size


static func _paint(part: Control, art_seed: float) -> void:
	var art: ColorRect = part.get_node("Art")
	(art.material as ShaderMaterial).set_shader_parameter(&"seed", art_seed)


## [param part]'s band over [param rect], of [param colour], [param text] written across it in [param ink], turned to be
## read from top to bottom when [param turned].
static func _band(part: Control, rect: Rect2, colour: Color, ink: Color, text: String, turned: bool) -> void:
	var band: ColorRect = part.get_node("Band")
	_place(band, rect)
	band.color = colour
	var label := band.get_node("Text") as Label
	label.add_theme_color_override(&"font_color", ink)
	if turned:
		_turned(label, Rect2(Vector2.ZERO, rect.size), text, rect.size.x * 0.56)
	else:
		_words(label, Rect2(Vector2(rect.size.x * (1.0 - _ROOM) / 2.0, 0.0), Vector2(rect.size.x * _ROOM, rect.size.y)),
			text, rect.size.y * 0.52)


static func _words(label: Label, rect: Rect2, text: String, font_size: float) -> void:
	label.rotation = 0.0
	_place(label, rect)
	_write(label, text, font_size, rect.size.x)


## [param label] over [param rect], turned to be read from top to bottom along it.
static func _turned(label: Label, rect: Rect2, text: String, font_size: float) -> void:
	_write(label, text, font_size, rect.size.y * _ROOM)
	label.size = Vector2(rect.size.y * _ROOM, rect.size.x)
	# Turned a quarter clockwise about its top left corner, it lies to the left of it: that corner stands at the right.
	label.position = rect.position + Vector2(rect.size.x, rect.size.y * (1.0 - _ROOM) / 2.0)
	label.rotation = PI / 2.0


## Writes [param text] on [param label] at [param font_size]; on a label of one line, smaller when it would not fit
## [param length]: a long name on a narrow spine is read whole, never cut (a title that wraps goes to the next line).
static func _write(label: Label, text: String, font_size: float, length: float) -> void:
	label.text = text
	var fit := 1.0
	if label.autowrap_mode == TextServer.AUTOWRAP_OFF:
		var font := label.get_theme_font(&"font")
		var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, roundi(font_size)).x
		# A little short of the length: the label's own padding and the size's rounding would cut the last letters.
		fit = minf(1.0, length * _FIT / maxf(wide, 1.0))
	label.add_theme_font_size_override(&"font_size", roundi(font_size * fit))
