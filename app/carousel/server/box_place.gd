# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxPlace
extends Node3D
## One box's place on the server shelf ([BoxRow]): the box of the shelf's console, its largest side fitted to 1.2, its
## faces printed for the game it shows, drawn alone and softened as a game of the games row is ([MediaView]). It opens
## as [BoxOpening] says. Open, it shows its inside: a model's (the console's own case inside, or a card box's tray)
## holds the medium on its `Seat`; a baked box's (scripts/bake_boxes.sh) moves its seat under the medium it holds.

## The light of the boxes: the default one of the games screen.
const _LIGHT := "box"
const _PRINT := preload("res://carousel/server/box_print.tscn")
const _SOLID := preload("res://carousel/models/solid.gdshader")
const _LABEL := preload("res://carousel/models/label.gdshader")
const _CLEAR := preload("res://carousel/models/clear_plastic.gdshader")
const _INSIDES := "res://data/box_insides.json"
## How rough a case's plastic is outside and inside, and a card box's board; how much darker than its outside the case
## or the board is inside.
const _PLASTIC := 0.32
const _INNER_PLASTIC := 0.55
const _BOARD := 0.85
const _INSIDE := 0.25
## How rough a case's printed insert is under its sleeve, and how much the sleeve reflects; a card box's print.
const _PRINTED := 0.4
const _SLEEVE := 0.7
const _PRINTED_CARD := 0.72
## A model case: how much brighter than its colour its plastic's grey detail is drawn, and how far its inside's
## colour is brought to white (a moulded inside is matt: a black case reads dark grey there, its relief showing).
const _DETAIL_GAIN := 2.2
const _INSIDE_WHITE := 0.1

## The plain and the clear materials, one per colour and roughness, shared by every box; the insides' table.
static var _shared: Dictionary[String, Material] = {}
static var _insides: Dictionary = {}

## The app's camera, which the box's view copies: the row's, which changes with the screen it is on.
var camera: Camera3D:
	set(value):
		camera = value
		if _view:
			_view.camera = value
## The game shown, -1 when the place is free.
var game := -1
## The fitted box's width, in the place's space.
var width := 0.0

var _model := Node3D.new()
var _box: Node3D
var _print: BoxPrint = _PRINT.instantiate()
var _view: MediaView
var _printed := {}
var _dirty := false
var _opening: BoxOpening
## How far it is open, and its tray out.
var _open := Vector2.ZERO
var _held: Node3D
## Its inside's parts, shown while it is open; those round the medium, and the medium's middle in its own frame.
var _inside: Array[Node3D] = []
var _seats: Array[Node3D] = []
var _held_middle := Vector3.ZERO
## Where a model holds its medium: its middle there, the medium lying as the box does, its label to the cover.
var _seat: Node3D
## The scans the shelf prints, by face: shown again once a close-up's own are let go; the faces printed with those.
var _scans: Dictionary[BoxPrint.Face, Texture2D] = {}
var _close_faces: Array[BoxPrint.Face] = []


static func _solid(colour: Color, roughness: float) -> Material:
	var key := "%s %s" % [colour.to_html(), roughness]
	if key not in _shared:
		var solid := ShaderMaterial.new()
		solid.shader = _SOLID
		solid.set_shader_parameter(&"albedo", colour)
		solid.set_shader_parameter(&"roughness", roughness)
		_shared[key] = solid
	return _shared[key]


## Translucent plastic of [param colour], as [param clear] (the insides' `translucent`) says.
static func _clear(colour: Color, clear: Dictionary) -> Material:
	var key := "clear " + colour.to_html()
	if key not in _shared:
		var edge_darkened: float = clear["edge_darkened"]
		var plastic := ShaderMaterial.new()
		plastic.shader = _CLEAR
		plastic.set_shader_parameter(&"tint", colour)
		plastic.set_shader_parameter(&"edge_tint", colour.darkened(edge_darkened))
		plastic.set_shader_parameter(&"opacity", clear["opacity"])
		plastic.set_shader_parameter(&"edge_opacity", clear["edge_opacity"])
		_shared[key] = plastic
	return _shared[key]


static func _inside_table() -> Dictionary:
	if _insides.is_empty():
		_insides = JSON.parse_string(FileAccess.get_file_as_string(_INSIDES))
	return _insides


func _init() -> void:
	add_child(_model)
	_model.add_child(_print)
	# Drawn only in its own view: in the carousel's world, the consoles' camera would see it.
	_model.hide()


## Shows boxes of [param look] from now on.
func use(look: BoxLook) -> void:
	if _box:
		_box.free()
	_box = look.scene.instantiate()
	_model.add_child(_box)
	_box.transform = TitlePlace.fitting(_box) * _box.transform
	_opening = BoxOpening.of(_box, look.note)
	_open = Vector2.ZERO
	width = Plinth.bounds(_box, _model).size.x
	_printed = look.printed() if "print_mm" in look.note else _box.get_meta(&"print")
	var modelled := "print_mm" in look.note
	if modelled:
		_hold_in_model(look)
	else:
		_add_inside(look)
	var table := _inside_table()
	var translucent: Dictionary = table["translucent"]
	var shell: Material = _solid(look.shell, _BOARD if look.card else _PLASTIC)
	var inside := _solid(look.shell.darkened(_INSIDE), _BOARD if look.card else _INNER_PLASTIC)
	if modelled:
		# A card box's insert is its board's own colour; a case's inside its plastic's, brought to white.
		inside = _solid(look.shell, _BOARD) if look.card else _solid(look.shell.lerp(Color.WHITE, _INSIDE_WHITE),
			_INNER_PLASTIC)
	if look.console_id in translucent:
		# The case's plastic is clear and coloured: inside, the paper behind it shows through, lit by it.
		var clear: Dictionary = translucent[look.console_id]
		var lightened: float = clear["inside_lightened"]
		shell = _clear(look.shell, clear)
		inside = _solid(look.shell.lightened(lightened), _INNER_PLASTIC)
	var printed := ShaderMaterial.new()
	printed.shader = _LABEL
	printed.set_shader_parameter(&"label_texture", _print.get_texture())
	printed.set_shader_parameter(&"has_label", true)
	printed.set_shader_parameter(&"roughness", _PRINTED_CARD if look.card else _PRINTED)
	# A case's sleeve is clear plastic over the printed insert; a card box's print is bare.
	printed.set_shader_parameter(&"varnish", 0.0 if look.card else _SLEEVE)
	var materials: Dictionary[StringName, Material] = {&"shell": shell, &"print": printed, &"inside": inside}
	var listed: Dictionary = table["materials"]
	for role: String in listed:
		var colour: String = listed[role][0]
		var roughness: float = listed[role][1]
		materials[StringName(role)] = _solid(Color(colour), roughness)
	for part: MeshInstance3D in _box.find_children("*", "MeshInstance3D", true, false):
		var mesh := part.mesh as ArrayMesh
		for surface in mesh.get_surface_count():
			var role := StringName(mesh.surface_get_name(surface))
			# The parts inside the console's case are its plastic, drawn as its inside.
			var drawn: Material = materials[&"inside" if part in _inside else role]
			if modelled:
				drawn = _modelled(mesh.surface_get_material(surface), role, look, part in _inside, drawn)
			part.set_surface_override_material(surface, drawn)
	_dirty = true
	# Its view was framed on the box it held before, another console's maybe: framed on that one, this one is cut.
	if _view:
		_view.measure()


## The box shown, in the place's model.
func box() -> Node3D:
	return _box


## Prints [param title]'s faces, the spine's band of [param gel].
func print_game(title: String, look: BoxLook, gel: Color) -> void:
	_print.draw(title, look, gel, _printed)
	_dirty = true


## Prints [param scan] on [param face] of the box: the shelf's, kept under a close-up's of that face, or, [param close],
## a larger one for its close-up, until [method send_back].
func show_scan(face: BoxPrint.Face, scan: Texture2D, close := false) -> void:
	if close:
		_close_faces.append(face)
	else:
		_scans[face] = scan
		if face in _close_faces:
			return
	_print.show_scan(face, scan)
	_dirty = true


## Its print drawn [param times] as sharp ([method BoxPrint.sharpen]).
func sharpen(times: int) -> void:
	_print.sharpen(times)
	_dirty = true


## Back on the shelf: its print as sharp as the shelf's, with the shelf's scans.
func send_back() -> void:
	_close_faces.clear()
	_print.sharpen(1)
	for face: BoxPrint.Face in _scans:
		_print.show_scan(face, _scans[face])
	_dirty = true


## The box's body, in its model.
func body() -> MeshInstance3D:
	return _box.find_child("Body", true, false)


## Whether it holds its medium on a seat ([method seat]): a model does, a baked box lays it on its inside.
func has_seat() -> bool:
	return _seat != null


## Where it holds its medium, in the box's real-size frame, as far as it is open ([method has_seat]).
func seat() -> Transform3D:
	return _in_box(_seat)


## The way its tray slides out with the medium, of length 1, in the box's real-size frame; none without a tray.
func slide() -> Vector3:
	return _opening.slide()


## Where its seat stands with its tray all the way out, in the box's real-size frame ([method has_seat]).
func seat_out() -> Vector3:
	return seat().origin + _opening.pull() * (1.0 - _open.y)


## The top of its tray, in the box's real-size frame: what a cartridge lifted off it clears ([method slide]).
func tray_top() -> float:
	var tray := _opening.tray() as MeshInstance3D
	return (_in_box(tray) * tray.get_aabb()).end.z


## Its size and middle, in the place's model, closed.
func closed_bounds() -> AABB:
	_opening.pose(0.0, 0.0)
	var bounds := Plinth.bounds(_box, _model)
	_opening.pose(_open.x, _open.y)
	return bounds


## Opens it by [param share] of the way, from 0 (closed) to 1, its tray [param tray] of the way out.
func open(share: float, tray := 0.0) -> void:
	if Vector2(share, tray) != _open:
		_open = Vector2(share, tray)
		_opening.pose(share, tray)
		_dirty = true
	# Closed, its inside is hidden: never drawn, and never through a lid thinner than its parts.
	var shown := share > 0.0 or tray > 0.0
	if not _inside.is_empty() and _inside[0].visible != shown:
		for part in _inside:
			part.visible = shown
		_dirty = true


## Holds [param medium] in the box, standing at [param at] in the box's real-size frame, drawn with it; none: the box
## lets go of the medium it held, whoever takes it next.
func hold(medium: Node3D, at: Transform3D) -> void:
	if medium:
		if medium.get_parent() != _box:
			if medium.get_parent():
				medium.get_parent().remove_child(medium)
			_box.add_child(medium)
			_held_middle = Plinth.bounds(medium, medium).get_center()
		medium.transform = at
		_held = medium
		# Its seat (a hub, a slot) right under it, wherever the shelf lays it, along the face it stands on.
		var middle := at * _held_middle
		for under in _seats:
			var normal: Vector3 = under.get_meta(&"normal")
			under.position = middle - normal * normal.dot(middle)
	elif _held:
		if _held.get_parent() == _box:
			_box.remove_child(_held)
		_held = null
	_dirty = true


## Its view covers it with its lid open as far as it goes, while [param opening], or closed.
func make_room(opening: bool) -> void:
	if not _view:
		return
	_opening.pose(1.0 if opening else 0.0, 1.0 if opening else 0.0)
	_view.measure()
	_opening.pose(_open.x, _open.y)


## Stands the box at [param at] in the world, softened by [param softness] ([method MediaView.softness]), drawn in
## [param order] among the others, as opaque as [param alpha].
func draw_at(at: Transform3D, softness: float, order: int, alpha := 1.0) -> void:
	if not _view:
		_view = MediaView.new()
		_view.camera = camera
		add_child(_view)
		remove_child(_model)
		_model.show()
		var light := StudioLights.rig_of(_LIGHT, &"games")
		_view.show_medium(_model, light, light)
		_view.crossfade(0.0)
	# Faded out, it is neither drawn nor framed.
	_view.visible = alpha > 0.0
	if not _view.visible:
		return
	if _view.z_index != order:
		_view.z_index = order
	# Its picture is premultiplied: every channel fades.
	var faded := Color(alpha, alpha, alpha, alpha)
	if _view.modulate != faded:
		_view.modulate = faded
	_view.place(at, softness)
	if _dirty:
		_view.redraw()
		_dirty = false


## The view it is drawn in; none before it is first drawn.
func view() -> MediaView:
	return _view


## Not drawn: its pictures go, and its print's, until it is drawn again.
func hide_view() -> void:
	if _view and _view.visible:
		_view.put_away(false)
	game = -1
	_scans.clear()
	_close_faces.clear()
	_print.clear()


## Where [param part] stands in the box's real-size frame.
func _in_box(part: Node3D) -> Transform3D:
	var at := part.transform
	var parent := part.get_parent_node_3d()
	while parent != _box:
		at = parent.transform * at
		parent = parent.get_parent_node_3d()
	return at


## Puts the inside of [param look]'s box in its body and its lid, hidden while closed; one console's parts only in its
## box.
func _add_inside(look: BoxLook) -> void:
	_inside.clear()
	_seats.clear()
	var inside: Node3D = (load(look.scene.resource_path.get_base_dir().path_join("insides").path_join(
		look.scene.resource_path.get_file())) as PackedScene).instantiate()
	for part: MeshInstance3D in inside.get_children():
		if "_" in part.name and part.name.get_slice("_", 1) != look.console_id:
			continue
		inside.remove_child(part)
		# Owned by the insides' scene, freed below: in the box, it is the box's own part.
		part.owner = null
		part.hide()
		_box.get_node(part.name.get_slice("_", 0).trim_suffix("Seat")).add_child(part)
		_inside.append(part)
		if part.has_meta(&"normal"):
			_seats.append(part)
	inside.free()


## Puts the inside of [param look]'s console's case in the model's halves, its tray under the body and its parts of
## the lid under the lid, hidden while closed; the seat of the medium the inside's, or the card box's own.
func _hold_in_model(look: BoxLook) -> void:
	_inside.clear()
	_seats.clear()
	_seat = _box.find_child("Seat", true, false)
	if not look.inside:
		return
	var inside: Node3D = look.inside.instantiate()
	for named: String in ["Tray", "LidParts", "Seat"]:
		var part := inside.find_child(named, true, false) as Node3D
		var into: Node3D = _box.find_child("Lid", true, false) if named == "LidParts" else body()
		part.get_parent().remove_child(part)
		part.owner = null
		into.add_child(part)
		if part.name == "LidParts":
			# Drawn about the lid's hinge, as the lid is.
			part.transform = Transform3D.IDENTITY
		if part.name == "Seat":
			_seat = part
		else:
			part.hide()
			_inside.append(part)
	inside.free()


## The material of a model's [param role] surface, its [param imported] one tinted as [param look] says: a case's
## plastic its detail times the console's colour, the inside of the console's case (an [param inner] part) that
## colour brought to white times its shading; a card box's board and every print as the baked boxes' ([param plain]).
func _modelled(imported: Material, role: StringName, look: BoxLook, inner: bool, plain: Material) -> Material:
	var standard := imported as StandardMaterial3D
	if look.card or role == &"print" or not standard or look.console_id in _inside_table()["translucent"]:
		return plain
	var colour := look.shell.lerp(Color.WHITE, _INSIDE_WHITE) if inner or role == &"inside" else look.shell
	var key := "%s %s %s" % [standard.resource_path if standard.resource_path else str(standard.get_rid()), role,
		colour.to_html()]
	if key not in _shared:
		var tinted := standard.duplicate() as StandardMaterial3D
		if standard.albedo_texture and not inner:
			# The grey detail is dark: brought up to the colour's own brightness, as the boxes' page draws it.
			var linear := colour.srgb_to_linear() * _DETAIL_GAIN
			colour = Color(minf(linear.r, 1.0), minf(linear.g, 1.0), minf(linear.b, 1.0)).linear_to_srgb()
		tinted.albedo_color = colour
		# The inside's parts carry their shading as a grey per vertex, dark at their foot: their relief reads so.
		tinted.vertex_color_use_as_albedo = inner
		_shared[key] = tinted
	return _shared[key]
