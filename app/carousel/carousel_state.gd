# SPDX-License-Identifier: GPL-3.0-or-later
class_name CarouselState
extends RefCounted
## What the carousel does on each of its screens, as tables and pure functions: nothing here reads a node.
## [Carousel] keeps its screen and who holds the presses, reads what is under way from the parts that own it
## ([method busy]) and asks here what it takes now ([method takes]), what stands in front on its screen
## ([method front]), which screen may follow ([method follows]) and what a press means ([method command]).

## What stands in front on a screen: the consoles, the games (the consoles behind them), neither while the animation
## into or out of a console plays, the ring putting the consoles in order, or the server's consoles above the ring.
enum Front { CONSOLES, GAMES, MOVING, RING, SERVER }
## What is under way, each told by the part that owns it. Several can be at once (a row still gliding under a
## launch): flags, added up. Climbing is the way between the games and the shelf of their boxes, up or down; putting
## in, a game of the shelf going to the games ([BoxPutIn]); bringing close, the middle box of the shelf or the selected
## game on its way to its close-up or back ([BoxCloseUp], [GameCloseUp]).
enum Busy {
	LAUNCHING = 1, TOSSING = 2, SEARCHING = 4, ROW_GLIDING = 8, CONSOLES_GLIDING = 16, CLIMBING = 32, PUTTING_IN = 64,
	BRINGING_CLOSE = 128,
}
## What the carousel takes: the pad's presses, a finger, a library read again, the right stick turning the selected
## console, the pick's labels to read as the games row rests, the shelf of the console stepped to, a rest.
enum Take { PRESS = 1, FINGER = 2, LIBRARY = 4, CONSOLE_STICK = 8, PICK = 16, SHELF = 32, REST = 64 }
## What [method command] needs to know besides the screen and the event: the row has games, the search ribbon is
## open, the row shows a part of its shelf, the event pressed or released a direction, that direction is held, up is
## held (the stick or the D-pad), the "+" ball is open, there are several consoles, the shelf's button (R1) is held,
## the shelf of boxes can open (the server has games of the console, or none is paired yet: its page opens first),
## games of the shelf are chosen, a console stands on the ring (one with no game yet too), the event pressed L2 or R2
## (a trigger once past its dead zone, not each move of it).
enum Fact {
	HAS_GAMES = 1, RIBBON_OPEN = 2, FILTERED = 4, MOVED = 8, HELD = 16, UP_HELD = 32, BALL_OPEN = 64, SEVERAL = 128,
	SHELF_HELD = 256, ON_SERVER = 512, CHOSEN = 1024, ON_RING = 2048, SWITCHED = 4096,
}
## What a press means on the carousel.
enum Command {
	NONE, TO_SEARCH, SETTINGS, STEP_CONSOLE, OPEN_BALL, CLOSE_BALL, EDIT_CONSOLE, ORDER, ADD_CONSOLE, ENTER,
	HOLD_ROW, RELEASE_ROW, LAUNCH, TOSS, OPEN_SEARCH, CLEAR_FILTER, LEAVE, PROPERTIES, OPEN_SHELF, HOLD_BOXES,
	RELEASE_BOXES, LEAVE_SHELF, FETCH, CHOOSE, USE_CHOICE, CLEAR_CHOICE, OPEN_SERVER, STEP_SERVER, LEAVE_SERVER,
	ADD_FROM_SERVER, CLOSE_UP, LEAVE_CLOSE_UP, SWITCH_CONSOLE, SWITCH_SHELF,
}

## A game launched or in the air.
const FLYING := Busy.LAUNCHING | Busy.TOSSING
const _FRONT: Dictionary[Carousel.Screen, Front] = {
	Carousel.Screen.CONSOLES: Front.CONSOLES,
	Carousel.Screen.ENTERING: Front.MOVING,
	Carousel.Screen.GAMES: Front.GAMES,
	Carousel.Screen.LEAVING: Front.MOVING,
	Carousel.Screen.PROPERTIES: Front.GAMES,
	Carousel.Screen.CONSOLE_EDIT: Front.CONSOLES,
	Carousel.Screen.ORDER: Front.RING,
	Carousel.Screen.SHELF: Front.GAMES,
	Carousel.Screen.SERVER: Front.SERVER,
	Carousel.Screen.CLOSE_UP: Front.GAMES,
	Carousel.Screen.GAME_CLOSE_UP: Front.GAMES,
}
## Per screen, what the carousel takes itself. Elsewhere the properties (but for the finger turning the game), the edit
## form or the ring read the presses, or the animation into or out of a console plays. A library read again waits for
## the games screen, under the shelf of boxes, or the ring, under the server's consoles.
const _TAKES: Dictionary[Carousel.Screen, int] = {
	Carousel.Screen.CONSOLES: Take.PRESS | Take.FINGER | Take.LIBRARY | Take.CONSOLE_STICK | Take.SHELF | Take.REST,
	Carousel.Screen.ENTERING: 0,
	Carousel.Screen.GAMES: Take.PRESS | Take.FINGER | Take.LIBRARY | Take.PICK | Take.REST,
	Carousel.Screen.LEAVING: 0,
	Carousel.Screen.PROPERTIES: Take.FINGER | Take.REST,
	Carousel.Screen.CONSOLE_EDIT: Take.CONSOLE_STICK | Take.REST,
	Carousel.Screen.ORDER: Take.REST,
	Carousel.Screen.SHELF: Take.PRESS | Take.FINGER | Take.REST,
	Carousel.Screen.SERVER: Take.PRESS | Take.FINGER | Take.REST,
	Carousel.Screen.CLOSE_UP: Take.PRESS | Take.FINGER | Take.REST,
	Carousel.Screen.GAME_CLOSE_UP: Take.PRESS | Take.FINGER | Take.REST,
}
## What is taken whoever holds the presses, and what also is while the carousel holds them.
const _WHOEVER := Take.SHELF | Take.REST
const _HOLDING := _WHOEVER | Take.CONSOLE_STICK | Take.PICK | Take.PRESS | Take.FINGER | Take.LIBRARY
const _LETS: Dictionary[Carousel.Holder, int] = {
	Carousel.Holder.FLOW: _WHOEVER,
	Carousel.Holder.CAROUSEL: _HOLDING,
	Carousel.Holder.FORM_ASKED: _WHOEVER,
	Carousel.Holder.FORM_COMING: _WHOEVER,
	Carousel.Holder.FORM_COVERING: _WHOEVER,
	Carousel.Holder.FORM_GIVEN_UP: _WHOEVER,
}
## What stops each take while it is under way.
const _STOPPED_BY: Dictionary[Take, int] = {
	Take.PRESS: FLYING | Busy.CLIMBING | Busy.PUTTING_IN | Busy.BRINGING_CLOSE,
	Take.FINGER: FLYING | Busy.SEARCHING | Busy.CLIMBING | Busy.PUTTING_IN | Busy.BRINGING_CLOSE,
	Take.LIBRARY: FLYING | Busy.SEARCHING | Busy.ROW_GLIDING | Busy.CONSOLES_GLIDING | Busy.CLIMBING | Busy.PUTTING_IN,
	Take.CONSOLE_STICK: 0,
	Take.PICK: Busy.TOSSING | Busy.SEARCHING | Busy.ROW_GLIDING | Busy.CLIMBING,
	Take.SHELF: Busy.CONSOLES_GLIDING,
	Take.REST: FLYING | Busy.CLIMBING | Busy.PUTTING_IN | Busy.BRINGING_CLOSE,
}
## The screens that may follow each screen: [method Carousel._go] goes nowhere else.
const _NEXT: Dictionary[Carousel.Screen, Array] = {
	Carousel.Screen.CONSOLES: [Carousel.Screen.ENTERING, Carousel.Screen.CONSOLE_EDIT, Carousel.Screen.ORDER,
		Carousel.Screen.SERVER],
	Carousel.Screen.ENTERING: [Carousel.Screen.GAMES],
	Carousel.Screen.GAMES: [Carousel.Screen.LEAVING, Carousel.Screen.PROPERTIES, Carousel.Screen.CONSOLES, Carousel.Screen.SHELF,
		Carousel.Screen.GAME_CLOSE_UP],
	Carousel.Screen.LEAVING: [Carousel.Screen.CONSOLES],
	Carousel.Screen.PROPERTIES: [Carousel.Screen.GAMES],
	Carousel.Screen.CONSOLE_EDIT: [Carousel.Screen.CONSOLES],
	Carousel.Screen.ORDER: [Carousel.Screen.CONSOLES],
	Carousel.Screen.SHELF: [Carousel.Screen.GAMES, Carousel.Screen.CLOSE_UP],
	Carousel.Screen.SERVER: [Carousel.Screen.CONSOLES],
	Carousel.Screen.CLOSE_UP: [Carousel.Screen.SHELF],
	Carousel.Screen.GAME_CLOSE_UP: [Carousel.Screen.GAMES],
}


## What is under way, as flags of [enum Busy]: a launch, a toss, the search ribbon open, the games row gliding, the
## consoles gliding, the way to or from the shelf of boxes or the server's consoles, a game of the shelf being put in,
## the middle box or the selected game on its way to its close-up or back.
static func busy(launching: bool, tossing: bool, searching: bool, row_gliding: bool, consoles_gliding: bool,
		climbing: bool, putting_in: bool, bringing_close: bool) -> int:
	return int(launching) * Busy.LAUNCHING | int(tossing) * Busy.TOSSING | int(searching) * Busy.SEARCHING \
		| int(row_gliding) * Busy.ROW_GLIDING | int(consoles_gliding) * Busy.CONSOLES_GLIDING \
		| int(climbing) * Busy.CLIMBING | int(putting_in) * Busy.PUTTING_IN | int(bringing_close) * Busy.BRINGING_CLOSE


## What [method command] needs to know, as flags of [enum Fact], in its order.
static func facts(has_games: bool, ribbon_open: bool, filtered: bool, moved: bool, held: bool, up_held: bool,
		ball_open: bool, several: bool, shelf_held: bool, on_server: bool, chosen: bool, on_ring: bool,
		switched: bool) -> int:
	return int(has_games) * Fact.HAS_GAMES | int(ribbon_open) * Fact.RIBBON_OPEN | int(filtered) * Fact.FILTERED \
		| int(moved) * Fact.MOVED | int(held) * Fact.HELD | int(up_held) * Fact.UP_HELD \
		| int(ball_open) * Fact.BALL_OPEN | int(several) * Fact.SEVERAL | int(shelf_held) * Fact.SHELF_HELD \
		| int(on_server) * Fact.ON_SERVER | int(chosen) * Fact.CHOSEN | int(on_ring) * Fact.ON_RING \
		| int(switched) * Fact.SWITCHED


## What the carousel takes on [param screen] while [param holder] holds the presses and [param under_way] goes on, as
## flags of [enum Take].
static func takes(screen: Carousel.Screen, holder: Carousel.Holder, under_way: int) -> int:
	var taken := _TAKES[screen] & _LETS[holder]
	if under_way != 0:
		for take: Take in _STOPPED_BY:
			if (under_way & _STOPPED_BY[take]) != 0:
				taken &= ~take
	return taken


## What stands in front on [param screen].
static func front(screen: Carousel.Screen) -> Front:
	return _FRONT[screen]


## Whether the carousel shows under [param holder], nothing of the screens flow in front of it.
static func shows(holder: Carousel.Holder) -> bool:
	return holder == Carousel.Holder.CAROUSEL


## Whether [param screen_to] may follow [param screen_from].
static func follows(screen_from: Carousel.Screen, screen_to: Carousel.Screen) -> bool:
	return screen_to in _NEXT[screen_from]


## What [param event] means on [param screen], the carousel taking [param taken] ([method takes]) and knowing
## [param known] ([method facts]). Nothing for an echo, nor while the carousel takes no press (the screens in front,
## a launch until the carousel shows again after the game, the animation into or out of a console, the properties,
## which take their own), nor with no console on the ring but above it, at the server's consoles; every event is the
## search ribbon's while it is open; then the first that matches, in the order written.
static func command(screen: Carousel.Screen, taken: int, known: int, event: InputEvent) -> Command:
	if event.is_echo() or (taken & Take.PRESS) == 0 or ((known & Fact.ON_RING) == 0 and screen != Carousel.Screen.SERVER):
		return Command.NONE
	if screen in [Carousel.Screen.GAMES, Carousel.Screen.SHELF] and (known & Fact.RIBBON_OPEN) != 0:
		return Command.TO_SEARCH
	if screen in [Carousel.Screen.CONSOLES, Carousel.Screen.GAMES] and event.is_action_pressed(&"open_settings"):
		return Command.SETTINGS
	if screen == Carousel.Screen.CONSOLES:
		return _on_consoles(known, event)
	if screen == Carousel.Screen.GAMES:
		return _on_games(known, event)
	if screen == Carousel.Screen.SHELF:
		return _on_shelf(known, event)
	if screen == Carousel.Screen.SERVER:
		return _on_server(known, event)
	# In close-up, B alone acts: the box or the game goes back to its place.
	if screen in [Carousel.Screen.CLOSE_UP, Carousel.Screen.GAME_CLOSE_UP] and event.is_action_pressed(&"screen_back"):
		return Command.LEAVE_CLOSE_UP
	return Command.NONE


static func _on_consoles(known: int, event: InputEvent) -> Command:
	if (known & Fact.MOVED) != 0 and (known & Fact.HELD) != 0:
		return Command.STEP_CONSOLE
	# While the shelf's button is held, up climbs to the server's consoles and never opens the "+" ball.
	if (known & Fact.SHELF_HELD) != 0 and event.is_action_pressed(&"ui_up"):
		return Command.OPEN_SERVER
	# Up as the stick and the D-pad hold it together: either one held keeps the button.
	if event.is_action(&"ui_up"):
		return Command.OPEN_BALL if (known & Fact.UP_HELD) != 0 else Command.CLOSE_BALL
	if event.is_action_pressed(&"open_properties"):
		return Command.EDIT_CONSOLE
	if event.is_action_pressed(&"ui_down") and (known & Fact.SEVERAL) != 0:
		return Command.ORDER
	if event.is_action_pressed(&"ui_accept"):
		return Command.ADD_CONSOLE if (known & Fact.BALL_OPEN) != 0 else Command.ENTER
	return Command.NONE


static func _on_games(known: int, event: InputEvent) -> Command:
	# L2 and R2 go straight to the games of the console before or after on the ring, with games or none yet.
	if (known & Fact.SWITCHED) != 0 and event.is_pressed():
		return Command.SWITCH_CONSOLE if (known & Fact.SEVERAL) != 0 else Command.NONE
	# A console with no game yet: back to the ring, or up to the server's games.
	if (known & Fact.HAS_GAMES) == 0:
		if event.is_action_pressed(&"screen_back"):
			return Command.LEAVE
		var up_to_shelf := (known & Fact.SHELF_HELD) != 0 and (known & Fact.ON_SERVER) != 0
		return Command.OPEN_SHELF if up_to_shelf and event.is_action_pressed(&"ui_up") else Command.NONE
	if (known & Fact.MOVED) != 0:
		return Command.HOLD_ROW if (known & Fact.HELD) != 0 else Command.RELEASE_ROW
	if event.is_action_pressed(&"ui_accept"):
		return Command.LAUNCH
	# While the shelf's button is held, up goes to the shelf, never tosses, and down opens no search.
	if (known & Fact.SHELF_HELD) != 0 and (event.is_action(&"ui_up") or event.is_action(&"ui_down")):
		return Command.OPEN_SHELF if event.is_action_pressed(&"ui_up") and (known & Fact.ON_SERVER) != 0 else Command.NONE
	if event.is_action_pressed(&"ui_up"):
		return Command.TOSS
	if event.is_action_pressed(&"ui_down"):
		return Command.OPEN_SEARCH
	if event.is_action_pressed(&"screen_back"):
		return Command.CLEAR_FILTER if (known & Fact.FILTERED) != 0 else Command.LEAVE
	if event.is_action_pressed(&"open_properties"):
		return Command.PROPERTIES
	if event.is_action_pressed(&"box_close_up"):
		return Command.CLOSE_UP
	return Command.NONE


static func _on_shelf(known: int, event: InputEvent) -> Command:
	# L2 and R2 go straight to the boxes of the console before or after on the ring that the server holds games of.
	if (known & Fact.SWITCHED) != 0 and event.is_pressed():
		return Command.SWITCH_SHELF if (known & Fact.SEVERAL) != 0 else Command.NONE
	if (known & Fact.MOVED) != 0:
		return Command.HOLD_BOXES if (known & Fact.HELD) != 0 else Command.RELEASE_BOXES
	# B lets go of the games chosen first, then of the filter.
	if event.is_action_pressed(&"screen_back"):
		if (known & Fact.CHOSEN) != 0:
			return Command.CLEAR_CHOICE
		return Command.CLEAR_FILTER if (known & Fact.FILTERED) != 0 else Command.LEAVE_SHELF
	# Down searches the boxes as it searches the games; with the shelf's button held, it goes back down to them.
	if event.is_action_pressed(&"ui_down"):
		return Command.LEAVE_SHELF if (known & Fact.SHELF_HELD) != 0 else Command.OPEN_SEARCH
	# A and X act on the box in the middle, as its state line says; Y on the games chosen.
	if event.is_action_pressed(&"ui_accept"):
		return Command.FETCH
	if event.is_action_pressed(&"open_properties"):
		return Command.CHOOSE
	if event.is_action_pressed(&"open_settings") and (known & Fact.CHOSEN) != 0:
		return Command.USE_CHOICE
	if event.is_action_pressed(&"box_close_up"):
		return Command.CLOSE_UP
	return Command.NONE


static func _on_server(known: int, event: InputEvent) -> Command:
	if (known & Fact.MOVED) != 0:
		return Command.STEP_SERVER if (known & Fact.HELD) != 0 else Command.NONE
	# B, or the shelf's button held and down, goes back down to the ring.
	if event.is_action_pressed(&"screen_back") or (event.is_action_pressed(&"ui_down") and (known & Fact.SHELF_HELD) != 0):
		return Command.LEAVE_SERVER
	if event.is_action_pressed(&"ui_accept"):
		return Command.ADD_FROM_SERVER
	return Command.NONE
