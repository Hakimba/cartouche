# SPDX-License-Identifier: GPL-3.0-or-later
extends Node
## Bakes each box of app/data/boxes.json's `boxes` (those no model of a real box stands for yet: scripts/import_boxes.py
## copies those) into a scene of app/carousel/boxes/ (run by scripts/bake_boxes.sh) holding its
## body and its lid, the lid's node on its hinge, their meshes at real size, their edges rounded, and its inside of
## app/data/box_insides.json into app/carousel/boxes/insides/.
##
## A case (a DVD keep case, a CD jewel case) is a tray with its lid on the spine's side, the inside of the tray under
## it; a card box is its printed sheet, the board plus the table's lip each way, with its flap hinged at the top of the
## back. Each mesh has the surfaces `shell` (the plastic or the card), `print` (the printed faces) and, for a case,
## `inside`. The printed faces share one picture laid out as a sleeve unrolled ([method _sheet]), each wrapping round
## its edges, as on a PAL box: a case's top, bottom and opening side are bare plastic, but for a jewel case's tray card
## showing its spine again through the opening side; a card box is printed all round, its spine on both narrow long
## sides and its tuck flaps of one flat colour. The scene's meta `print` holds that layout (mm), and where on a face its
## scan stands when it covers only part of it (`cover_scan`, `back_scan`: a jewel case's booklet and tray card, from the
## table's `scans`).
##
## The inside lies on the box's faces ([method _faces]): a case's tray (its body's front, under the lid) and cover (the
## lid's back), a card box's top (under its flap) and flap (its underside). Each part is an outline raised off its face
## ([method _prism]), a ring ([method _ring]) or a frame of four bars round a hole. Its scene holds a mesh per node of
## the box its parts go under (`Body`, `Lid`), a surface per colour role; the parts round the medium (`seat`) in
## `BodySeat`, laid round the face's middle and its meta `normal` the face's, for [BoxPlace] to move them under the
## medium it holds; one console's parts (`only`) in `Body_<console>`.

const _DATA := "res://data/boxes.json"
const _INSIDE_DATA := "res://data/box_insides.json"
const _FOLDER := "res://carousel/boxes"
const _INSIDES := "res://carousel/boxes/insides"
## A case's lid, a jewel case's, in millimetres.
const _CASE_LID := 2.0
const _JEWEL_LID := 3.0
## A card box's flap.
const _FLAP := 0.5
## The side of the patch of the tuck flaps' colour in the picture.
const _PATCH := 4.0
## How round the edges are: a moulded case's, a jewel case's, a card box's folds; and in how many steps each half of
## an edge turns.
const _CASE_ROUND := 2.5
const _JEWEL_ROUND := 0.8
const _CARD_ROUND := 0.7
const _ROUND_STEPS := 3
## How far a raised inside part's top leans out at its edges, its normals there: a moulded edge is round, and catches
## the light that its flat top, facing the camera as the face it stands on does, would not.
const _ROUND := 0.8
## Every side of a box.
const _ALL: Array[Vector3] = [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT, Vector3.UP, Vector3.DOWN]


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_INSIDES))
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_DATA))
	var inside_data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_INSIDE_DATA))
	var lip: float = data["lip"]
	var boxes: Dictionary = data["boxes"]
	var insides: Dictionary = inside_data["boxes"]
	for id: String in boxes:
		var box: Dictionary = boxes[id]
		var size: PackedFloat64Array = box["size"]
		var kind: String = box["kind"]
		var lying: bool = box.get("spine", "") == "top"
		var scans: Dictionary = box.get("scans", {})
		var parts: Array = insides[id]
		var root := _box(id, kind, Vector3(size[0], size[1], size[2]), lip, lying, scans)
		var inside := _inside(id, _faces(root), parts)
		var indices := 0
		for part: MeshInstance3D in inside.get_children():
			var mesh := part.mesh as ArrayMesh
			for surface in mesh.get_surface_count():
				indices += mesh.surface_get_array_index_len(surface)
		var written := [_save(root, "%s/%s.tscn" % [_FOLDER, id]), _save(inside, "%s/%s.tscn" % [_INSIDES, id])]
		print("box %s: %s" % [id, "written, inside %d triangles" % (indices / 3.0) if written == [OK, OK]
			else "not written (%s)" % [written]])
	get_tree().quit()


## The scene of box [param id], [param kind], of [param size], printed as [param scans] says.
func _box(id: String, kind: String, size: Vector3, lip: float, lying: bool, scans: Dictionary) -> Node3D:
	var w := size.x
	var h := size.y
	var d := size.z
	var shells: Array[MeshBuilder] = [MeshBuilder.new(), MeshBuilder.new()]
	var faces: Array[MeshBuilder] = [MeshBuilder.new(), MeshBuilder.new()]
	var insides: Array[MeshBuilder] = [MeshBuilder.new(), MeshBuilder.new()]
	var body := 0
	var lid := 1
	var hinge: Vector3
	var printed: Dictionary
	if kind == "card":
		var out := lip * h
		var sheet := Vector3(w, h, d) + Vector3.ONE * 2.0 * out
		printed = _sheet(Vector2(sheet.x, sheet.y), sheet.z, lying)
		# A portrait box's spine runs down both its sides, a landscape one's along its top and bottom; its tuck flaps,
		# on the other two, each show one point of their patch: one flat colour, nothing of their neighbours bleeding in.
		var spine := _region(printed, "spine")
		var flap := Rect2(_region(printed, "flap").get_center(), Vector2.ZERO)
		var top := spine if lying else flap
		var ends := flap if lying else spine
		_rounded(Vector3.ZERO, sheet, _CARD_ROUND, {Vector3.BACK: [faces[body], _region(printed, "cover")],
			Vector3.FORWARD: [faces[body], _region(printed, "back")], Vector3.LEFT: [faces[body], ends],
			Vector3.RIGHT: [faces[body], ends], Vector3.UP: [faces[body], top], Vector3.DOWN: [faces[body], top]},
			shells[body], true)
		hinge = Vector3(0.0, h / 2.0 + out, -d / 2.0)
		var centre := Vector3(0.0, _FLAP / 2.0, d / 2.0)
		_slab(shells[lid], centre, Vector3(w, _FLAP, d), [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT,
			Vector3.DOWN], false)
		# Closed, the flap is the box's top: it shows the part of the top's print it lies over.
		_face(faces[lid], centre + Vector3.UP * _FLAP / 2.0, Vector3.UP, Vector2(w, d), Rect2(top.position
			+ top.size * Vector2(out / sheet.x, out / sheet.z), top.size * Vector2(w / sheet.x, d / sheet.z)))
	else:
		var c := _JEWEL_LID if kind == "jewel" else _CASE_LID
		var tray := d - c
		var z0 := -d / 2.0
		var radius := _JEWEL_ROUND if kind == "jewel" else _CASE_ROUND
		printed = _sheet(Vector2(w, h), tray, false)
		var tray_sides := {Vector3.FORWARD: [faces[body], _region(printed, "back")],
			Vector3.LEFT: [faces[body], _region(printed, "spine")], Vector3.BACK: [insides[body], Rect2(0.0, 0.0, 1.0, 1.0)]}
		# A jewel case's tray card folds round both its ends: its other spine shows through the tray's opening side.
		if kind == "jewel":
			tray_sides[Vector3.RIGHT] = tray_sides[Vector3.LEFT]
		_rounded(Vector3(0.0, 0.0, z0 + tray / 2.0), Vector3(w, h, tray), radius, tray_sides, shells[body], false)
		hinge = Vector3(-w / 2.0, 0.0, d / 2.0 - c / 2.0)
		_rounded(Vector3(w / 2.0, 0.0, 0.0), Vector3(w, h, c), radius, {Vector3.BACK: [faces[lid], _region(printed, "cover")]},
			shells[lid], false)
	for face: String in scans:
		var inset: PackedFloat64Array = scans[face]
		var on: Rect2 = printed[face]
		printed[face + "_scan"] = Rect2(on.position + Vector2(inset[0], inset[1]), Vector2(inset[2], inset[3]))
	var root := Node3D.new()
	root.name = id.to_pascal_case()
	root.set_meta(&"print", printed)
	for part: int in [body, lid]:
		var shown := _part(root, "Body" if part == body else "Lid",
			{"shell": shells[part], "print": faces[part], "inside": insides[part]})
		if part == lid:
			shown.position = hinge * MeshBuilder.UNITS_PER_MM
	return root


## The inside of box [param id]: its [param parts] on its [param faces].
func _inside(id: String, faces: Dictionary[String, Face], parts: Array) -> Node3D:
	var nodes: Dictionary[String, Dictionary] = {}
	var normals: Dictionary[String, Vector3] = {}
	for part: Dictionary in parts:
		var face: Face = faces[part["on"]]
		var only: String = part.get("only", "")
		var seat: bool = part.get("seat", false)
		var node := face.part + ("Seat" if seat else "") + ("_" + only if only else "")
		if seat:
			face = face.through_middle()
			normals[node] = face.normal
		var roles: Dictionary = nodes.get_or_add(node, {})
		var builder: MeshBuilder = roles.get_or_add(part["role"], MeshBuilder.new())
		_add(builder, face, part)
	var root := Node3D.new()
	root.name = id.to_pascal_case() + "Inside"
	for node in nodes:
		var shown := _part(root, node, nodes[node])
		if node in normals:
			shown.set_meta(&"normal", normals[node])
	return root


## The part [param named] of [param root], a surface per builder of [param surfaces] that holds faces, named after it.
static func _part(root: Node3D, named: String, surfaces: Dictionary) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	for surface: String in surfaces:
		var builder: MeshBuilder = surfaces[surface]
		var arrays := builder.arrays()
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if indices.is_empty():
			continue
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_name(mesh.get_surface_count() - 1, surface)
	var shown := MeshInstance3D.new()
	shown.name = named
	shown.mesh = mesh
	root.add_child(shown)
	shown.owner = root
	return shown


## Saves [param root] as the scene [param file], then frees it.
static func _save(root: Node3D, file: String) -> Error:
	var scene := PackedScene.new()
	scene.pack(root)
	root.free()
	return ResourceSaver.save(scene, file)


## A box of [param size] round [param centre], its edges and corners rounded by [param radius]. Each side is a grid
## whose border rows bend half way round its edges, its normals smooth across them, so that light runs along the edges
## as along a moulded case. The sides [param printed] names ({side: [builder, its region of the picture]}) show that
## region upright as one looking at the side sees it, the others go to [param rest]. A print [param wraps] round its
## edges, as a card box's board does; otherwise it covers only the flat of its side, its edges left to [param rest], as
## a case's insert stops where the moulded plastic turns.
static func _rounded(centre: Vector3, size: Vector3, radius: float, printed: Dictionary, rest: MeshBuilder,
		wraps: bool) -> void:
	radius = minf(radius, minf(size.x, minf(size.y, size.z)) / 2.0)
	var inner := size / 2.0 - Vector3.ONE * radius
	for side: Vector3 in _ALL:
		var up := Vector3.BACK if side.y < 0.0 else Vector3.FORWARD if side.y > 0.0 else Vector3.UP
		var right := (-side).cross(up)
		var half := Vector2(absf(right.dot(size)), absf(up.dot(size))) / 2.0
		var shown := half if wraps else half - Vector2.ONE * radius
		var across := _bends(half.x, radius)
		var along := _bends(half.y, radius)
		var builder := rest
		var uv := Rect2(0.0, 0.0, 1.0, 1.0)
		if side in printed:
			builder = printed[side][0]
			uv = printed[side][1]
		# An unwrapped print's grid is laid in both builders, each cell drawn by one.
		var grids: Dictionary[MeshBuilder, Array] = {builder: [], rest: []}
		for drawn: MeshBuilder in grids:
			for y in along:
				var row := PackedInt32Array()
				for x in across:
					var flat := side * absf(side.dot(size)) / 2.0 + right * x + up * y
					var core := flat.clamp(-inner, inner)
					var normal := (flat - core).normalized()
					var on := Vector2(x, y).clamp(-shown, shown)
					var at := uv.position + uv.size * Vector2((on.x + shown.x) / (2.0 * shown.x), (shown.y - on.y) / (2.0 * shown.y))
					row.append(drawn.add(centre + core + normal * radius, normal, at, right))
				grids[drawn].append(row)
			if wraps:
				break
		for j in along.size() - 1:
			for i in across.size() - 1:
				# The middle cell is the side's flat.
				var drawn := builder if wraps or (i == _ROUND_STEPS and j == _ROUND_STEPS) else rest
				var rows: Array = grids[drawn]
				var top: PackedInt32Array = rows[j]
				var below: PackedInt32Array = rows[j + 1]
				drawn.quad(top[i], top[i + 1], below[i + 1], below[i])


## Where a side's grid lines stand across [param half] each way of its middle: evenly turned steps over the half edge
## of [param radius] at each end, nothing between.
static func _bends(half: float, radius: float) -> PackedFloat32Array:
	var lines := PackedFloat32Array()
	for k in _ROUND_STEPS + 1:
		lines.append(-half + radius * (1.0 - tan(PI / 4.0 * (1.0 - float(k) / _ROUND_STEPS))))
	for k in range(_ROUND_STEPS, -1, -1):
		lines.append(half - radius * (1.0 - tan(PI / 4.0 * (1.0 - float(k) / _ROUND_STEPS))))
	return lines


## The faces of [param sides] of a slab of [param size] round [param centre], each looking out of it, or into it when
## [param inward].
static func _slab(builder: MeshBuilder, centre: Vector3, size: Vector3, sides: Array[Vector3], inward: bool) -> void:
	for side: Vector3 in sides:
		var across := Vector3(size.z, size.y, size.x) if side.x != 0.0 \
			else Vector3(size.x, size.z, size.y) if side.y != 0.0 else size
		_face(builder, centre + side * size / 2.0, -side if inward else side, Vector2(across.x, across.y),
			Rect2(0.0, 0.0, 1.0, 1.0))


## A rectangle of [param extent] centred on [param centre], looking towards [param normal], showing [param uv] of its
## picture upright as one looking at it sees it.
static func _face(builder: MeshBuilder, centre: Vector3, normal: Vector3, extent: Vector2, uv: Rect2) -> void:
	var up := Vector3.BACK if normal.y < 0.0 else Vector3.FORWARD if normal.y > 0.0 else Vector3.UP
	var right := (-normal).cross(up)
	var half_right := right * extent.x / 2.0
	var half_up := up * extent.y / 2.0
	var corners: Array[int] = [
		builder.add(centre - half_right + half_up, normal, uv.position, right),
		builder.add(centre + half_right + half_up, normal, Vector2(uv.end.x, uv.position.y), right),
		builder.add(centre + half_right - half_up, normal, uv.end, right),
		builder.add(centre - half_right - half_up, normal, Vector2(uv.position.x, uv.end.y), right),
	]
	builder.quad(corners[0], corners[1], corners[2], corners[3])


## How the printed faces share one picture, in millimetres: the back and the cover of [param face] each, the spine,
## [param depth] across, standing between them, or along the box's width under the cover when [param lying] (a landscape
## box's spine runs along its long edges), and under the back a patch of the flat colour of a card box's tuck flaps.
## {sheet: the picture's size, back, spine, cover, flap: their rectangles in it}; the spine's text reads along its
## longer side.
static func _sheet(face: Vector2, depth: float, lying: bool) -> Dictionary:
	var flap := Rect2(0.0, face.y, _PATCH, _PATCH)
	if lying:
		return {"sheet": Vector2(2.0 * face.x, face.y + maxf(depth, _PATCH)), "back": Rect2(Vector2.ZERO, face),
			"cover": Rect2(Vector2(face.x, 0.0), face), "spine": Rect2(face.x, face.y, face.x, depth), "flap": flap}
	return {"sheet": Vector2(2.0 * face.x + depth, face.y + _PATCH), "back": Rect2(Vector2.ZERO, face),
		"spine": Rect2(face.x, 0.0, depth, face.y), "cover": Rect2(Vector2(face.x + depth, 0.0), face), "flap": flap}


## Where [param face] of [param printed] ([method _sheet]) stands in the picture, as a share of it.
static func _region(printed: Dictionary, face: String) -> Rect2:
	var sheet: Vector2 = printed["sheet"]
	var rect: Rect2 = printed[face]
	return Rect2(rect.position / sheet, rect.size / sheet)


## Adds each copy of [param part] on [param face].
static func _add(builder: MeshBuilder, face: Face, part: Dictionary) -> void:
	var lift: float = part.get("lift", 0.0)
	var height: float = part.get("height", 0.0)
	var shape: String = part["shape"]
	var size := _vector(part.get("size", [0.0, 0.0]))
	var radii := _vector(part.get("radii", [0.0, 0.0]))
	var facing := _vector(part.get("facing", [0.0, 0.0]))
	var count: int = part.get("teeth", part.get("steps", 0))
	var radius: float = part.get("radius", 0.0)
	var border: float = part.get("border", 0.0)
	var inset: PackedFloat64Array = part.get("inset", [0.0, 0.0, 0.0, 0.0])
	for way: Vector2 in _ways(part):
		var at := _at(part, face, way)
		match shape:
			"box":
				_prism(builder, face, _rect(at, size), lift, height)
			"fill":
				var corner := -face.extent / 2.0 + Vector2(inset[0], inset[2])
				var far := face.extent / 2.0 - Vector2(inset[1], inset[3])
				_prism(builder, face, _rect((corner + far) / 2.0, far - corner), lift, height)
			"star":
				_prism(builder, face, _star(at, radii, count), lift, height)
			"tab":
				_prism(builder, face, _tab(at, radius, facing * way), lift, height)
			"ring":
				_ring(builder, face, at, radii, count, lift, height)
			"frame":
				for side: Vector2 in [Vector2.UP, Vector2.DOWN]:
					var bar := Vector2(size.x + 2.0 * border, border)
					_prism(builder, face, _rect(at + side * (size.y + border) / 2.0, bar), lift, height)
				for side: Vector2 in [Vector2.LEFT, Vector2.RIGHT]:
					_prism(builder, face, _rect(at + side * (size.x + border) / 2.0, Vector2(border, size.y)), lift, height)


## The signs of each copy of [param part]: itself, and its mirror across the face's middle each way it says.
static func _ways(part: Dictionary) -> Array[Vector2]:
	var mirror: Array = part.get("mirror", [false, false])
	var ways: Array[Vector2] = [Vector2.ONE]
	for axis in 2:
		if mirror[axis]:
			for way: Vector2 in ways.duplicate():
				ways.append(way * (Vector2(-1.0, 1.0) if axis == 0 else Vector2(1.0, -1.0)))
	return ways


## Where the copy of [param part] signed [param way] stands on [param face]: its `at` from the middle, or from the edge
## its `from` names each way.
static func _at(part: Dictionary, face: Face, way: Vector2) -> Vector2:
	var at := _vector(part.get("at", [0.0, 0.0]))
	var from := _vector(part.get("from", [0.0, 0.0]))
	for axis in 2:
		if from[axis] != 0.0:
			at[axis] = from[axis] * (face.extent[axis] / 2.0 - at[axis])
	return at * way


static func _rect(centre: Vector2, size: Vector2) -> PackedVector2Array:
	var half := size / 2.0
	return PackedVector2Array([centre - half, centre + Vector2(half.x, -half.y), centre + half,
		centre + Vector2(-half.x, half.y)])


## A rosette of [param teeth] teeth reaching [param radii] `y`, notched down to `x` between them.
static func _star(centre: Vector2, radii: Vector2, teeth: int) -> PackedVector2Array:
	var outline := PackedVector2Array()
	for k in 2 * teeth:
		outline.append(centre + Vector2.from_angle(PI * k / teeth) * (radii.y if k % 2 == 0 else radii.x))
	return outline


## A half disc of [param radius], its flat side through [param centre], its round side towards [param facing].
static func _tab(centre: Vector2, radius: float, facing: Vector2) -> PackedVector2Array:
	var outline := PackedVector2Array()
	for k in 7:
		outline.append(centre + facing.rotated(PI * (k / 6.0 - 0.5)) * radius)
	return outline


## The outline [param outline] on [param face], raised [param lift] off it, its top [param height] above that, rounded
## at its edges ([constant _ROUND]), and its sides down to the lift; flat when no height.
static func _prism(builder: MeshBuilder, face: Face, outline: PackedVector2Array, lift: float, height: float) -> void:
	var middle := Vector2.ZERO
	for point in outline:
		middle += point
	middle /= outline.size()
	var top := lift + height
	var centre := builder.add(face.point(middle, top), face.normal, Vector2.ZERO)
	var rim := PackedInt32Array()
	for point in outline:
		var edge := (point - middle).normalized() * (_ROUND if height > 0.0 else 0.0)
		rim.append(builder.add(face.point(point, top), face.normal + face.across * edge.x + face.up * edge.y, Vector2.ZERO))
	for i in outline.size():
		var j := (i + 1) % outline.size()
		builder.triangle(centre, rim[i], rim[j])
		if height <= 0.0:
			continue
		var a := outline[i]
		var b := outline[j]
		var out := Vector2(b.y - a.y, a.x - b.x).normalized()
		if out.dot((a + b) / 2.0 - middle) < 0.0:
			out = -out
		var normal := face.across * out.x + face.up * out.y
		builder.quad(builder.add(face.point(a, lift), normal, Vector2.ZERO),
			builder.add(face.point(b, lift), normal, Vector2.ZERO), builder.add(face.point(b, top), normal, Vector2.ZERO),
			builder.add(face.point(a, top), normal, Vector2.ZERO))


## A round wall between [param radii] round [param centre] on [param face], in [param steps], smooth round its sides
## and its top's edges ([constant _ROUND]).
static func _ring(builder: MeshBuilder, face: Face, centre: Vector2, radii: Vector2, steps: int, lift: float,
		height: float) -> void:
	var top := lift + height
	var rows: Array[PackedInt32Array] = []
	rows.resize(6)
	for k in steps + 1:
		var way := Vector2.from_angle(TAU * k / steps)
		var out := face.across * way.x + face.up * way.y
		var inner := centre + way * radii.x
		var outer := centre + way * radii.y
		rows[0].append(builder.add(face.point(inner, lift), -out, Vector2.ZERO))
		rows[1].append(builder.add(face.point(inner, top), -out, Vector2.ZERO))
		rows[2].append(builder.add(face.point(inner, top), face.normal - out * _ROUND, Vector2.ZERO))
		rows[3].append(builder.add(face.point(outer, top), face.normal + out * _ROUND, Vector2.ZERO))
		rows[4].append(builder.add(face.point(outer, top), out, Vector2.ZERO))
		rows[5].append(builder.add(face.point(outer, lift), out, Vector2.ZERO))
	for k in steps:
		for row: int in [0, 2, 4]:
			builder.quad(rows[row][k], rows[row][k + 1], rows[row + 1][k + 1], rows[row + 1][k])


## The faces of [param outer] (a baked box) parts lie on.
static func _faces(outer: Node3D) -> Dictionary[String, Face]:
	var body := _in_mm(outer, "Body")
	var lid := _in_mm(outer, "Lid")
	var b := body.get_center()
	var l := lid.get_center()
	return {
		"tray": Face.new("Body", Vector3(b.x, b.y, body.end.z), Vector3.BACK, Vector3.UP, Vector2(body.size.x, body.size.y)),
		"cover": Face.new("Lid", Vector3(l.x, l.y, lid.position.z), Vector3.FORWARD, Vector3.UP,
			Vector2(lid.size.x, lid.size.y)),
		"top": Face.new("Body", Vector3(b.x, body.end.y, b.z), Vector3.UP, Vector3.BACK, Vector2(body.size.x, body.size.z)),
		"flap": Face.new("Lid", Vector3(l.x, lid.position.y, l.z), Vector3.DOWN, Vector3.BACK,
			Vector2(lid.size.x, lid.size.z)),
	}


## The bounds of [param outer]'s mesh [param part], in millimetres in its own frame.
static func _in_mm(outer: Node3D, part: String) -> AABB:
	var box := (outer.get_node(part) as MeshInstance3D).get_aabb()
	return AABB(box.position / MeshBuilder.UNITS_PER_MM, box.size / MeshBuilder.UNITS_PER_MM)


static func _vector(listed: Variant) -> Vector2:
	var xy: PackedFloat64Array = listed
	return Vector2(xy[0], xy[1])


## A face of a box parts lie on, in millimetres in the frame of its part's node: its middle, the way it looks, its
## axes (x always right) and its size.
class Face:
	var part: String
	var origin: Vector3
	var normal: Vector3
	var across := Vector3.RIGHT
	var up: Vector3
	var extent: Vector2

	func _init(of: String, middle: Vector3, looking: Vector3, upwards: Vector3, size: Vector2) -> void:
		part = of
		origin = middle
		normal = looking
		up = upwards
		extent = size

	## The point [param at] (from its middle) raised [param lift] off it.
	func point(at: Vector2, lift: float) -> Vector3:
		return origin + across * at.x + up * at.y + normal * lift

	## The same face with its middle moved along it onto the part's node's own middle, as a part round the medium is
	## laid, to be moved under it.
	func through_middle() -> Face:
		return Face.new(part, normal * normal.dot(origin), normal, up, extent)
