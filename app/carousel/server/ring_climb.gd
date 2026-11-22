# SPDX-License-Identifier: GPL-3.0-or-later
class_name RingClimb
extends Climb
## The way up from the ring to the server's consoles, and back down, as [ShelfClimb] goes from the games to their boxes:
## it reads as the camera rising above the ring. The consoles go down out of sight, the camera staying where every
## screen shape has it, the selected one gone by [constant _OUT] of the way, before the page settles; the server's page
## comes down into its place by the shelf's height, fading in. The ring's name and
## rail leave and come back as for the carousel's other screens ([method Carousel._go]). Up there, the consoles are
## not drawn.

## The share of the way up by which the selected console is out of sight.
const _OUT := 0.5

var consoles: ConsoleRow
var page: ServerConsolesView

## How far up the camera seems to be, from 0 (the ring) to 1 (the server's consoles).
var _amount := 0.0
var _above := BoxLook.shelf().above
## How many times the shelf's height the consoles go down.
var _far := 1.0
var _move: Tween


## Up to the server's consoles.
func rise() -> void:
	if not consoles.slots().is_empty():
		var camera := consoles.get_viewport().get_camera_3d()
		var box := Plinth.bounds(consoles.selected().model, consoles)
		var top := INF
		for corner in 8:
			top = minf(top, camera.unproject_position(consoles.global_transform * box.get_endpoint(corner)).y)
		_far = maxf(1.0, (consoles.get_viewport().get_visible_rect().size.y - top) / (_OUT * above_px()))
	_go(1.0, StudioTokens.TR_SHELF_RISE_S, StudioTokens.TR_SHELF_RISE_S_CURVE)


## Down to the ring: true once there, false when sent up again first.
func fall() -> bool:
	return await Motion.played(_go(0.0, StudioTokens.TR_SHELF_BACK_S, StudioTokens.TR_SHELF_BACK_S_CURVE))


## Back at the ring at once, the page staying in view: a console added drops there ([ConsoleLoot]).
func land() -> void:
	if _move:
		_move.kill()
	_amount = 0.0
	consoles.transform = consoles.home


## The page's height on the screen, whatever its shape.
func above_px() -> float:
	return _above_px(consoles.get_viewport().get_camera_3d())


func _place(amount: float) -> void:
	_amount = amount
	consoles.position.y = consoles.home.origin.y - amount * _above * _far
	consoles.visible = amount < 1.0
	page.come(amount, above_px())
