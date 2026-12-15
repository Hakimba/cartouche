# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Whether what the carousel shows agrees with the screen it is on, once it stands still: the consoles in front on the
## consoles' side, behind on the games' side (the shelf of boxes above the games included), in front there too with a
## dual-screen device's lower screen shown, where the games are; the rail, on its ground,
## and the console's name on the consoles screen only; the games' logo, title pill and hints (but under the search
## ribbon) on the games screen only, the title pill not for a console with no game yet. The INV-20 walk asserts it after
## every step, and the bridge's `state` tells it, so
## `verify` reads the same rule.

## The parts only the games screen shows; the others of [method shown] only the consoles screen.
const _GAMES_PARTS: Array[String] = ["games_logo", "title_pill", "games_hints"]
const _PARTS: Array[String] = ["rail", "console_title", "games_logo", "title_pill", "games_hints"]


## The parts each screen owns, as the carousel shows them now, and whether it stands still: no screen in front, no
## move, launch or toss under way.
static func shown(carousel: Carousel) -> Dictionary:
	var rail := carousel._rail
	var screen := carousel.screen()
	return {
		"still": not carousel._screens.is_visible_in_tree() and carousel._shown and not (carousel._toss.is_busy()
			or carousel._game_launch.is_busy() or carousel._sequence.is_processing())
			and screen not in [Carousel.Screen.ENTERING, Carousel.Screen.LEAVING],
		"consoles": "behind" if carousel._consoles.behind else "front",
		"consoles_behind_drawn": carousel._sequence.behind_amount,
		"rail": rail.is_visible_in_tree() and rail.sunk == 0.0 and rail.ground_alpha == 1.0,
		"console_title": _shows(carousel._console_title),
		"games_logo": _shows(carousel._games_logo),
		"title_pill": _shows(carousel._pill),
		"games_hints": _band_shows(carousel._games_hints),
		"ribbon_open": carousel._search.is_open(),
	}


## The screen [param carousel] shows: its own, or the page of the screens flow over it.
static func screen_name(carousel: Carousel) -> String:
	var own: String = Carousel.Screen.keys()[carousel._screen]
	var page := own.to_lower()
	if carousel._screens.is_visible_in_tree():
		for child in carousel._screens.get_children():
			if child is Control and (child as Control).is_visible_in_tree():
				page = str(child.name).to_snake_case()
	return page


## What [param carousel] shows that its screen does not have, empty when they agree or while it does not stand still.
static func disagreement(carousel: Carousel) -> String:
	var parts := shown(carousel)
	if not parts["still"]:
		return ""
	var screen := carousel.screen()
	var games := screen in [Carousel.Screen.GAMES, Carousel.Screen.PROPERTIES, Carousel.Screen.SHELF, Carousel.Screen.CLOSE_UP,
		Carousel.Screen.GAME_CLOSE_UP]
	var wrong: Array[String] = []
	if (parts["consoles"] == "behind") != (games and not SecondScreen.is_shown()):
		wrong.append("the consoles %s" % parts["consoles"])
	if screen in [Carousel.Screen.CONSOLES, Carousel.Screen.GAMES]:
		for part in _PARTS:
			var shows: bool = parts[part] or (part == "games_hints" and parts["ribbon_open"])
			var owned := games == (part in _GAMES_PARTS) and (part != "title_pill" or carousel._row.has_games())
			if shows != owned:
				wrong.append("the %s %s" % [part.replace("_", " "), "shown" if shows else "hidden"])
	return "" if wrong.is_empty() else "%s: %s" % [Carousel.Screen.keys()[screen], ", ".join(wrong)]


## Whether [param item] shows: neither it nor any ancestor fully transparent.
static func seen(item: CanvasItem) -> bool:
	var node: Node = item
	while node is CanvasItem:
		if (node as CanvasItem).modulate.a <= 0.0 or (node as CanvasItem).self_modulate.a <= 0.0:
			return false
		node = node.get_parent()
	return true


## Whether the hint row [param row] shows, a notice passing in its place or not ([member HintRow.room], its own
## opacity, is the notice's).
static func _band_shows(row: CanvasItem) -> bool:
	return row.is_visible_in_tree() and row.modulate.a > 0.0 and seen(row.get_parent() as CanvasItem)


static func _shows(item: CanvasItem) -> bool:
	return item.is_visible_in_tree() and seen(item)
