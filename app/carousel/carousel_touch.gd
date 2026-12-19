# SPDX-License-Identifier: GPL-3.0-or-later
class_name CarouselTouch
extends RefCounted
## The carousel by touch ([Finger]): on the consoles screen, a tap on the console in the middle or on the rail's
## middle tile goes into it, one beside it moves one console that way, another tile moves that many, a long press on
## it opens its properties, and a swipe anywhere moves one console; on the games screen, a tap beside the game in the
## middle moves one game, a long press on it opens its properties, a swipe beside it moves one game, however long or
## fast, a drag on it turns it, a flick up from it tosses it, and nothing launches but A. A drag over the properties
## turns what they stage; on the shelf of boxes, and with its box brought close, a drag anywhere turns the box in the
## middle, and on the shelf a tap on that box brings it close, one on another moves to it. Among the server's consoles a
## tap on the one in the middle adds it, one on another moves to it, and a swipe moves one.

## A tap on the console in the middle, or on the middle tile: the carousel goes into it.
signal entered
## A long press on the console or the game in the middle.
signal long_pressed
## The finger was lifted, or taken back by the system: what it turned comes back to the front.
signal lifted
## A flick up from the game in the middle.
signal tossed
## A tap on the box in the middle of the shelf.
signal brought_close
## A tap on the server's console in the middle.
signal added
## On a dual-screen device, the game in the middle tapped on the lower screen while the boxes show on the main one: back
## to the games.
signal shelf_left

## How near the console or the game in the middle a finger comes down to be on it, in px of the frame's width (as large
## a share of a narrower screen's), and how far it swipes to move one, in pixels.
const ON_SELECTED_PX := 270.0
const _SWIPE_PX := 80.0
## Where the console or the game in the middle is for a touch on the other screen of a dual-screen device: not there.
const NOWHERE := Vector2.INF

## The server's consoles above the ring.
var server: ServerConsolesView

var _consoles: ConsoleRow
var _row: ShelfRow
var _boxes: BoxRow
var _rail: ConsoleRail
var _add_ball: AddBall
var _finger := Finger.new()
var _on_selected := false
var _swiped := false
## The screen the finger came down on: it acts on what is drawn there.
var _seen_on: Viewport


func _init(consoles: ConsoleRow, row: ShelfRow, boxes: BoxRow, rail: ConsoleRail, add_ball: AddBall) -> void:
	_consoles = consoles
	_row = row
	_boxes = boxes
	_rail = rail
	_add_ball = add_ball


## Acts on [param event], read at [param now_ms] on [param screen], the console or the game in the middle resting at
## [param selected] ([constant NOWHERE] when on the other screen), the touch on the screen of [param seen_on] (a
## dual-screen device has two); only the lift counts while the carousel is not [param touchable].
func read(event: InputEvent, now_ms: int, screen: Carousel.Screen, touchable: bool, selected: Vector2, seen_on: Viewport) \
		-> void:
	# One finger at a time, on one screen: the other's, in other pixels, waits for it to lift.
	if _finger.is_down and seen_on != _seen_on:
		return
	var gesture := _finger.read(event, now_ms)
	if gesture == Finger.Gesture.DOWN:
		_seen_on = seen_on
		_on_selected = touchable and selected.distance_to(_finger.start) <= _reach()
		_swiped = false
	elif not _finger.is_down:
		lifted.emit()
	if not touchable:
		return
	match gesture:
		Finger.Gesture.TAP:
			_tap(screen, selected)
		Finger.Gesture.DRAG:
			_drag(screen)
		Finger.Gesture.FLICK:
			_flick(screen)


## A finger held still on the console or the game in the middle becomes a long press, at [param now_ms], while
## [param touchable] says so: asked only with a finger there, as it runs every frame.
func hold(now_ms: int, touchable: Callable) -> void:
	if _on_selected and touchable.call() and _finger.held(now_ms):
		long_pressed.emit()


## Forgets the finger, as if lifted: a screen changing under it leaves nothing pending.
func forget() -> void:
	if _finger.is_down:
		_finger = Finger.new()


func _tap(screen: Carousel.Screen, selected: Vector2) -> void:
	var tile := _rail.slot_under(_finger.at) if _on(_rail) else ConsoleRail.NO_TILE
	if screen == Carousel.Screen.CONSOLES and _on_selected:
		Diagnostics.trace("touch", "tap on the console")
		_add_ball.close(false)
		entered.emit()
	elif screen == Carousel.Screen.CONSOLES and tile == 0:
		Diagnostics.trace("touch", "tap on the middle tile")
		_add_ball.close(false)
		entered.emit()
	elif screen == Carousel.Screen.CONSOLES and tile != ConsoleRail.NO_TILE:
		_add_ball.close()
		Diagnostics.trace("touch", "tap on the tile %d places away" % tile)
		_consoles.step(signi(tile), absi(tile))
	elif screen == Carousel.Screen.SHELF and _on(_boxes):
		_tap_on(_boxes.box_under(_finger.at), brought_close, _boxes.step)
	elif screen == Carousel.Screen.SHELF and _on(_row):
		_tap_games_apart(selected)
	elif screen == Carousel.Screen.SERVER and _on(server):
		_tap_on(server.tile_under(_finger.at), added, func(towards: int) -> void: server.step(towards))
	elif screen in [Carousel.Screen.CONSOLES, Carousel.Screen.GAMES] and not _on_selected and selected != NOWHERE:
		_step_beside(screen, 1 if _finger.at.x > selected.x else -1)


## On a dual-screen device's lower screen, the games under the boxes on the main one: the one in the middle tapped
## leaves the boxes, another moves to the middle.
func _tap_games_apart(selected: Vector2) -> void:
	if _on_selected:
		Diagnostics.trace("touch", "tap on the game under the boxes")
		shelf_left.emit()
	else:
		_row.step(1 if _finger.at.x > selected.x else -1)


## The box or tile [param places] from the middle tapped: the middle one [param acts], another moves there [param step]
## by step.
func _tap_on(places: int, acts: Signal, step: Callable) -> void:
	if places == 0:
		Diagnostics.trace("touch", "tap on the middle one")
		acts.emit()
	elif places != ConsoleRail.NO_TILE:
		Diagnostics.trace("touch", "tap on the one %d places away" % places)
		for i in absi(places):
			step.call(signi(places))


## Over a game's properties, or on the game in the middle, a drag turns that game; anywhere else (on
## the consoles screen, even on the console, so that a swipe there is never mistaken for a turn), once swiped far
## enough, it moves one console or game, the way the finger goes, and no more until it is lifted.
func _drag(screen: Carousel.Screen) -> void:
	if screen == Carousel.Screen.PROPERTIES or (screen == Carousel.Screen.GAMES and _on_selected):
		_row.touch_turn(_finger.moved)
		return
	if screen in [Carousel.Screen.SHELF, Carousel.Screen.CLOSE_UP] and _on(_boxes):
		_boxes.touch_turn(_finger.moved)
		return
	if screen in [Carousel.Screen.CLOSE_UP, Carousel.Screen.GAME_CLOSE_UP]:
		return
	var swipe := _finger.start.x - _finger.at.x
	if _swiped or absf(swipe) < _SWIPE_PX:
		return
	_swiped = true
	var towards := 1 if swipe > 0.0 else -1
	Diagnostics.trace("touch", "swiped %d" % towards)
	_step_beside(screen, towards)


## A flick from the game in the middle, far enough up and more up than sideways.
func _flick(screen: Carousel.Screen) -> void:
	var flick := _finger.at - _finger.start
	if screen == Carousel.Screen.GAMES and _on_selected and -flick.y >= _SWIPE_PX and absf(flick.x) < -flick.y:
		Diagnostics.trace("touch", "flicked up")
		tossed.emit()


func _step_beside(screen: Carousel.Screen, towards: int) -> void:
	if screen == Carousel.Screen.CONSOLES:
		_add_ball.close()
		_consoles.step(towards)
	elif screen == Carousel.Screen.SERVER and _on(server):
		server.step(towards)
	elif screen != Carousel.Screen.SERVER and _on(_row):
		_row.step(towards)


## Whether [param part] is drawn on the screen the finger is on.
func _on(part: Node) -> bool:
	return part.is_inside_tree() and part.get_viewport() == _seen_on


## How near the middle one a finger counts as on it, on the screen it is on: a narrower one (a dual-screen device's lower
## screen) draws the middle game nearer, which would otherwise hold most swipes there.
func _reach() -> float:
	if _seen_on == _consoles.get_viewport():
		return ON_SELECTED_PX
	return ON_SELECTED_PX * _seen_on.get_visible_rect().size.x / CarouselLayout.FRAME.x
