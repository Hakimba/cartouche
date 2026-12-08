# SPDX-License-Identifier: GPL-3.0-or-later
extends Node
## Brings a medium modelled outside the app into it as baked meshes, the kind the asset checks accept (run by
## scripts/bake_medium.sh; see docs/preparing-a-model.md): a .glb in metres at real size, X right, Y up, Z out
## of its label, each surface drawn in a named material, the game's label in the one named `label`.
##
## Writes app/carousel/media/<id>/: one mesh file per material (`<id>_<material>.res`, in the app's units, with
## positions, normals and UVs), the printed textures as PNG, `<id>.tscn` (a `Label` drawn with the label shader,
## the plain materials with the solid shader in their colour, roughness and metal, the printed ones with the
## label shader on their picture) and `medium.tres`. The label, a sheet in the file, is given a hair of
## thickness so that the medium closes round its volume, and UVs over its bounds, as the app draws a game's art
## on it; with `flush`, the label lies in the body's own surface and is left as it is.

const UNITS_PER_M := 10.0
## The thickness given to a label drawn as a sheet, in the app's units (0.02 mm).
const HAIR := 0.0002
## The longest side of a printed texture, in pixels: a print is a few centimetres wide.
const PRINT_PX := 512
const USAGE := "usage (as scripts/bake_medium.sh runs it): godot_tool.gd -- bake_medium.gd <model.glb> <id> " \
	+ "<dvd|minidisc|cartridge> <shown scale> <triangle budget> [flush]"


func _ready() -> void:
	var arguments := OS.get_cmdline_user_args().slice(1)
	if arguments.size() not in [5, 6] or not arguments[3].is_valid_float() or not arguments[4].is_valid_int() \
			or (arguments.size() == 6 and arguments[5] != "flush"):
		_fail(USAGE)
		return
	var id := arguments[1]
	var flush := arguments.size() == 6
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(arguments[0], state) != OK:
		_fail("%s cannot be read as a glb" % arguments[0])
		return
	var scene := document.generate_scene(state)
	add_child(scene)
	var folder := "res://carousel/media/%s" % id
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var parts: Array[Dictionary] = []
	var names: Array[String] = []
	# The file's own arrays: a generated scene's meshes are compressed surface by surface, and two parts no
	# longer meet at the same points.
	var meshes := state.get_meshes()
	for described: GLTFNode in state.get_nodes():
		if described.mesh < 0:
			continue
		var placed := (scene.find_child(described.resource_name, true, false) as Node3D).global_transform
		var mesh := meshes[described.mesh].mesh
		for surface in mesh.get_surface_count():
			var material := mesh.get_surface_material(surface) as BaseMaterial3D
			var part_name := material.resource_name.get_slice(".", 0) if material else ""
			if part_name.is_empty() or part_name in names:
				_fail("%s: every surface needs a material of its own name (%s, surface %d: \"%s\")" % [
					arguments[0], described.resource_name, surface, part_name])
				return
			names.append(part_name)
			parts.append(_part(folder, id, part_name, mesh.get_surface_arrays(surface), placed, material, flush))
	if "label" not in names:
		_fail("%s: no material named label" % arguments[0])
		return
	var triangles := 0
	for part in parts:
		var count: int = part.triangles
		triangles += count
	_write_scene(id, folder, parts, arguments[3].to_float())
	var manifest := "[gd_resource type=\"Resource\" script_class=\"MediumManifest\" format=3]\n\n" \
		+ "[ext_resource type=\"Script\" path=\"res://carousel/media/medium_manifest.gd\" id=\"1\"]\n\n[resource]\n" \
		+ "script = ExtResource(\"1\")\nmedia = \"%s\"\nscene = \"%s/%s.tscn\"\ntriangle_budget = %s\n" % [
			arguments[2], folder, id, arguments[4]]
	FileAccess.open(folder + "/medium.tres", FileAccess.WRITE).store_string(manifest)
	print("%s: %d parts, %d triangles, written in app/carousel/media/%s" % [id, parts.size(), triangles, id])
	get_tree().quit()


func _fail(message: String) -> void:
	printerr(message)
	get_tree().quit(1)


## One material's surface as a mesh file of [param folder], and what the scene draws it with.
func _part(folder: String, id: String, part_name: String, arrays: Array, placed: Transform3D,
		material: BaseMaterial3D, flush: bool) -> Dictionary:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var from: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var from_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for i in from.size():
		vertices.append(placed * from[i] * UNITS_PER_M)
		normals.append((placed.basis * from_normals[i]).normalized())
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] else PackedVector2Array()
	uvs.resize(vertices.size())
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if part_name == "label":
		var box := AABB(vertices[0], Vector3.ZERO)
		for vertex in vertices:
			box = box.expand(vertex)
		for i in vertices.size():
			uvs[i] = Vector2((vertices[i].x - box.position.x) / box.size.x, (box.end.y - vertices[i].y) / box.size.y)
		if not flush:
			_thicken(vertices, normals, uvs, indices)
	var built := []
	built.resize(Mesh.ARRAY_MAX)
	built[Mesh.ARRAY_VERTEX] = vertices
	built[Mesh.ARRAY_NORMAL] = normals
	built[Mesh.ARRAY_TEX_UV] = uvs
	built[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, built)
	var path := "%s/%s_%s.res" % [folder, id, part_name]
	ResourceSaver.save(mesh, path)
	var part := {"name": part_name, "mesh": path, "triangles": floori(indices.size() / 3.0),
		"colour": material.albedo_color, "roughness": material.roughness, "metallic": material.metallic, "texture": ""}
	if material.albedo_texture and part_name != "label":
		var picture := "%s/%s_%s.png" % [folder, id, part_name]
		part.texture = picture
		var image := material.albedo_texture.get_image()
		var longest := maxi(image.get_width(), image.get_height())
		if longest > PRINT_PX:
			image.resize(roundi(image.get_width() * float(PRINT_PX) / longest),
				roundi(image.get_height() * float(PRINT_PX) / longest), Image.INTERPOLATE_LANCZOS)
		image.save_png(ProjectSettings.globalize_path(picture))
	return part


## Gives a sheet a back, a hair under it, and sides along its open edges.
func _thicken(vertices: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array,
		indices: PackedInt32Array) -> void:
	var count := vertices.size()
	var faces := indices.size()
	var welded: Dictionary[Vector3i, int] = {}
	var spot := PackedInt32Array()
	for vertex in vertices:
		var key := Vector3i((vertex * 1e6).round())
		if key not in welded:
			welded[key] = welded.size()
		spot.append(welded[key])
	var edges: Dictionary[int, Vector2i] = {}
	for t in range(0, faces, 3):
		for k in 3:
			var a := indices[t + k]
			var b := indices[t + (k + 1) % 3]
			edges[(spot[a] << 32) | spot[b]] = Vector2i(a, b)
	for i in count:
		vertices.append(vertices[i] - Vector3(0, 0, HAIR))
		normals.append(-normals[i])
		uvs.append(uvs[i])
	for t in range(0, faces, 3):
		indices.append_array([indices[t] + count, indices[t + 2] + count, indices[t + 1] + count])
	for key in edges:
		var back := ((key & 0xFFFFFFFF) << 32) | (key >> 32)
		if back not in edges:
			var edge := edges[key]
			indices.append_array([edge.y, edge.x, edge.x + count, edge.y, edge.x + count, edge.y + count])


func _write_scene(id: String, folder: String, parts: Array[Dictionary], shown: float) -> void:
	var text := "[gd_scene format=3]\n\n"
	text += "[ext_resource type=\"Shader\" path=\"res://carousel/models/label.gdshader\" id=\"label\"]\n"
	text += "[ext_resource type=\"Shader\" path=\"res://carousel/models/solid.gdshader\" id=\"solid\"]\n"
	for part in parts:
		text += "[ext_resource type=\"ArrayMesh\" path=\"%s\" id=\"%s_mesh\"]\n" % [part.mesh, part.name]
		if part.texture:
			text += "[ext_resource type=\"Texture2D\" path=\"%s\" id=\"%s_print\"]\n" % [part.texture, part.name]
	for part in parts:
		var part_name: String = part.name
		var roughness: float = part.roughness
		var metallic: float = part.metallic
		text += "\n[sub_resource type=\"ShaderMaterial\" id=\"%s_material\"]\n" % part_name
		if part_name == "label":
			text += "shader = ExtResource(\"label\")\nshader_parameter/roughness = 0.45\nshader_parameter/varnish = 0.3\n"
		elif part.texture:
			text += "shader = ExtResource(\"label\")\nshader_parameter/label_texture = ExtResource(\"%s_print\")\n" % part_name
			text += "shader_parameter/has_label = true\nshader_parameter/roughness = %.2f\n" % roughness
			text += "shader_parameter/varnish = 0.0\nshader_parameter/grain = 0.0\n"
		else:
			var colour: Color = part.colour
			text += "shader = ExtResource(\"solid\")\nshader_parameter/albedo = Color(%.3f, %.3f, %.3f, 1)\n" % [
				colour.r, colour.g, colour.b]
			text += "shader_parameter/roughness = %.2f\n" % roughness
			if metallic > 0.0:
				text += "shader_parameter/metallic = %.2f\n" % metallic
	text += "\n[node name=\"%s\" type=\"Node3D\"]\n" % id.to_pascal_case()
	if shown != 1.0:
		text += "transform = Transform3D(%s, 0, 0, 0, %s, 0, 0, 0, %s, 0, 0, 0)\n" % [shown, shown, shown]
	for part in parts:
		var part_name: String = part.name
		text += "\n[node name=\"%s\" type=\"MeshInstance3D\" parent=\".\"]\n" % part_name.to_pascal_case()
		text += "mesh = ExtResource(\"%s_mesh\")\nsurface_material_override/0 = SubResource(\"%s_material\")\n" % [
			part_name, part_name]
	FileAccess.open("%s/%s.tscn" % [folder, id], FileAccess.WRITE).store_string(text)
