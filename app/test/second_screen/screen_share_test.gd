# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite


## A parent of five named children, A to E.
func _family() -> Node:
	var parent: Node = auto_free(Node.new())
	for named: String in ["A", "B", "C", "D", "E"]:
		var child := Node.new()
		child.name = named
		parent.add_child(child)
	return parent


func _names(of: Node) -> Array[String]:
	var names: Array[String] = []
	for child in of.get_children():
		names.append(String(child.name))
	return names


func test_shared_parts_go_onto_the_stage_in_their_order_and_come_back_to_their_places() -> void:
	var parent := _family()
	var stage: Node = auto_free(Node.new())
	var share := ScreenShare.new([parent.get_node(^"D"), parent.get_node(^"B")] as Array[Node])
	share.share(stage)
	assert_bool(share.is_shared()).is_true()
	assert_array(_names(stage)).is_equal(["D", "B"] as Array[String])
	assert_array(_names(parent)).is_equal(["A", "C", "E"] as Array[String])
	share.take_back()
	assert_bool(share.is_shared()).is_false()
	assert_array(_names(parent)).is_equal(["A", "B", "C", "D", "E"] as Array[String])


func test_shared_parts_are_freed_at_once_out_of_the_tree_and_none_that_came_back() -> void:
	var parent := _family()
	var stage: Node = auto_free(Node.new())
	var shared := parent.get_node(^"B")
	var share := ScreenShare.new([shared] as Array[Node])
	share.free_shared()
	assert_object(shared.get_parent()).is_same(parent)
	share.share(stage)
	share.free_shared()
	assert_int(stage.get_child_count()).is_equal(0)
	assert_bool(share.is_shared()).is_false()
