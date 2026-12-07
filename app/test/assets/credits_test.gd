# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The credits page names every 3D model shipped: a model comes with its licence file, and that file with its line.


func test_every_model_licence_has_its_line_in_the_credits() -> void:
	var credited: Array[String] = []
	var groups: Array = JSON.parse_string(FileAccess.get_file_as_string(CreditsScreen.FILE))["groups"]
	for group: Dictionary in groups:
		for line: Dictionary in group["lines"]:
			if line.has("file"):
				credited.append(line["file"])
	assert_array(credited).contains_exactly_in_any_order(_licences("res://carousel"))


## The licence files under [param folder] and its folders.
func _licences(folder: String) -> Array[String]:
	var found: Array[String] = []
	for file in DirAccess.get_files_at(folder):
		if file.begins_with("LICENSE"):
			found.append(folder.path_join(file))
	for inner in DirAccess.get_directories_at(folder):
		found.append_array(_licences(folder.path_join(inner)))
	return found
