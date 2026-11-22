# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## A server shelf of a few boxes is a ring too: a box passes from one end of the row to the other unseen.

const Fixtures := preload("res://test/screens/fixtures.gd")


## The server's shelf as [param carousel] has it, the console shown keeping [param count] games.
func _keeping(carousel: Carousel, count: int) -> AndroidServices.ServerShelf:
	var shown := carousel._shelves[carousel._shelf].platform_id
	var shelf := AndroidServices.ServerShelf.new({"ok": true})
	var kept := 0
	for game in carousel._server.games:
		if game.platform_id != shown:
			shelf.games.append(game)
		elif kept < count:
			kept += 1
			shelf.games.append(game)
	return shelf


func test_a_box_is_gone_where_it_passes_to_the_other_end_of_a_short_row_and_whole_beside_the_middle() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	for count: int in [4, 3]:
		carousel.android.server_shelf_changed.emit(_keeping(carousel, count))
		assert_int(boxes._games.size()).is_equal(count)
		for step in 41:
			var scroll := step / 20.0
			boxes._still_at(scroll)
			boxes.arrange()
			for game: int in boxes._placed:
				var away := absf(MediaView.offset(game, scroll, count))
				var seen := boxes._placed[game].view().modulate.a if boxes._placed[game].view().visible else 0.0
				if away > count / 2.0 - 0.01:
					assert_float(seen).is_less(0.05)
				elif away <= 1.0:
					assert_float(seen).is_equal(1.0)
