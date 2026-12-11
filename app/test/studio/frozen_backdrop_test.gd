# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite


var _veil := Backdrop.veil


func before_test() -> void:
	Backdrop.veil = true


func after_test() -> void:
	Backdrop.veil = _veil


func test_a_frozen_backdrop_never_moves_and_hides_no_other() -> void:
	var shown: Cyclorama = auto_free(Cyclorama.new())
	add_child(shown)
	var frozen: Cyclorama = auto_free(Cyclorama.new())
	frozen.frozen = true
	# In front of the one shown, on a higher layer: a backdrop that is not frozen there would stop it.
	var front: CanvasLayer = auto_free(CanvasLayer.new())
	front.layer = 1
	add_child(front)
	front.add_child(frozen)
	await await_idle_frame()
	assert_bool(frozen.is_processing()).is_false()
	assert_bool(shown.is_processing()).is_true()
