# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxLook
extends RefCounted
## How a console's games stand boxed on the server shelf, as `data/boxes.json` says: its box, a model made from a real
## one (scripts/import_boxes.py, its note beside it) or else baked (scripts/bake_boxes.sh), the inside of the
## console's own case, the colour of its plastic or its card, and what is printed on it.

const FILE := "res://data/boxes.json"
## A model made from a real box, in its folder with the insides built on it; else a baked box.
const _MODELS := "res://carousel/boxes/{box}/{box}"
const _INSIDES := "res://carousel/boxes/{box}/inside_{console}.glb"
const _BAKED := "res://carousel/boxes/%s.tscn"
## How far each kind of baked box opens, in degrees: a case's lid, a jewel case's past square, a card box's flap.
const _OPENS: Dictionary[String, float] = {"case": 90.0, "jewel": 109.8, "card": 112.0}
## A box in front for a put-in stands as large as the properties screen brings a game.
const _STAGE_SIZE := 1.104
## The gap between two parts of a model's print, in mm.
const _GUTTER := 2.0

static var _data: Dictionary = {}

## The console whose games it holds.
var console_id: String
var scene: PackedScene
## What holds the medium in the console's case (its `Tray`, `LidParts` and `Seat`), or null: the box's own.
var inside: PackedScene
## Whether it is a card box, its board of one colour for every console, or a plastic case of the console's colour.
var card: bool
var shell: Color
## The band across the cover, the ink of the console's name on it, and that name; on the left side of a jewel case's
## cover, at its top otherwise.
var band: Color
var ink: Color
var text: String
var band_left: bool
## Where its box stands in front while a game is put in ([BoxPutIn]), in world units: its largest side (x) and its
## middle (y, z); and where across its medium goes down to the games, from their middle.
var put := Vector3(_STAGE_SIZE, 0.0, 0.1)
var hand_x := 0.0
## How it opens ([BoxOpening]) and where its sleeve's parts lie on its print, in mm (`print_mm`): a model's note, or
## for a baked box its lid's turn alone, its print in the scene's meta `print`.
var note: Dictionary


## How the shelf stands: its middle box (its largest side fitted to 1.2) and the size of its neighbours, the height they
## stand at, the gap between two boxes and how far above the games the shelf is, in world units.
static func shelf() -> Shelf:
	var data: Dictionary = _file()["shelf"]
	var angles: PackedFloat64Array = data["rotation"]
	var position: PackedFloat64Array = data["position"]
	var out := Shelf.new()
	out.chosen = Transform3D(Basis.from_euler(_vector(angles) * PI / 180.0), _vector(position))
	out.scale = data["scale"]
	out.side_size = data["side_size"]
	out.side_y = data["side_y"]
	var side_turn: float = data["side_turn"]
	out.side_turn = Quaternion(Vector3.UP, deg_to_rad(side_turn))
	out.gap = data["gap"]
	out.above = data["above"]
	return out


## Whether [param platform_id]'s games have a box.
static func has(platform_id: String) -> bool:
	return platform_id in _consoles()


## The box of [param platform_id]'s games: it must have one ([method has]).
static func of(platform_id: String) -> BoxLook:
	var console: Dictionary = _consoles()[platform_id]
	var box: String = console["box"]
	var shell_html: String = console.get("shell", _file()["card"])
	var band_html: String = console["band"]
	var ink_html: String = console["ink"]
	var look := BoxLook.new()
	look.console_id = platform_id
	var path := _MODELS.format({"box": box})
	var inside_path := _INSIDES.format({"box": box, "console": platform_id})
	if ResourceLoader.exists(path + ".glb"):
		look.scene = load(path + ".glb")
		look.note = JSON.parse_string(FileAccess.get_file_as_string(path + ".json"))
	else:
		var baked: Dictionary = _file()["boxes"]
		var kind: String = baked[box]["kind"]
		look.scene = load(_BAKED % box)
		look.note = {"kind": kind, "opens_deg": _OPENS[kind],
			"hinge_axis": [1.0, 0.0, 0.0] if kind == "card" else [0.0, 1.0, 0.0]}
	if ResourceLoader.exists(inside_path):
		look.inside = load(inside_path)
	look.card = not console.has("shell")
	look.shell = Color(shell_html)
	look.band = Color(band_html)
	look.ink = Color(ink_html)
	look.text = console["text"]
	look.band_left = console.get("band_left", false)
	var putting: Dictionary = console.get("put", {})
	if "stage" in putting:
		var stage: PackedFloat64Array = putting["stage"]
		look.put = Vector3(stage[0], stage[1], stage[2])
	look.hand_x = putting.get("hand_x", 0.0)
	return look


## The short name of [param platform_id]'s console, on its box's spine.
static func short_name_of(platform_id: String) -> String:
	return _consoles()[platform_id]["short"]


## Where its sleeve's parts lie on its print ([method BoxPrint.draw]): a model's from its note, a gutter between
## them; else empty.
func printed() -> Dictionary:
	var out := {"gutter": _GUTTER} if "print_mm" in note else {}
	for part: String in note.get("print_mm", {}):
		var mm: PackedFloat64Array = note["print_mm"][part]
		out[part] = Vector2(mm[0], mm[1]) if mm.size() == 2 else Rect2(mm[0], mm[1], mm[2], mm[3])
	return out


static func _vector(xyz: PackedFloat64Array) -> Vector3:
	return Vector3(xyz[0], xyz[1], xyz[2])


static func _consoles() -> Dictionary:
	return _file()["consoles"]


static func _file() -> Dictionary:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	return _data


## How the shelf stands ([method shelf]).
class Shelf:
	var chosen: Transform3D
	var scale: float
	var side_size: float
	var side_y: float
	## The neighbours turned about their height, their spine towards the screen as a box on a shelf shows it.
	var side_turn: Quaternion
	var gap: float
	var above: float
