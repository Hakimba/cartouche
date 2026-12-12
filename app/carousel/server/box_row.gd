# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxRow
extends SearchedRow
## The boxes of one console's games on the server, the shelf above its games ([ShelfClimb]). Left and right move along
## it as along the games row; the selected box stands in the middle posed as the shelf says ([method BoxLook.shelf]),
## its neighbours turned and smaller beside it, softened as the games row's are. A fixed pool of places is recycled as
## the row moves, so its cost does not depend on the number of games; at rest nothing is drawn again. A game's scans of
## its faces are read off the main thread as its box comes in, and printed on it once read. The right stick or a finger
## turns the middle box, to see its back and its edges ([StickTurn]). A game put in its games has its box brought
## upright in front, opened, and its medium taken out and down to the games ([BoxPutIn] plays it, [method put_in]
## stands it). The middle box brought close stands upright and large in the middle of the screen, the others fading,
## its faces read and printed sharper for it alone ([BoxCloseUp] plays it, [method bring_close] stands it).

## The game in the middle changed.
signal selection_changed
## The boxes were stood and drawn again.
signal arranged
## Boxes with no picture of their faces came into the row: their pictures are wanted ([method show_scans]).
signal scans_wanted(games: Array[AndroidServices.ServerGame])

## How opaque a box that cannot come stands.
const _UNAVAILABLE_ALPHA := 0.55
## The medium in a baked box, in the box's units: a case's wall, where across it lies (a share of the inside), how far
## above the case's tray; how far above a card box's floor a cartridge stands, in the middle of the box.
const _WALL := 0.018
const _ACROSS := 0.58
const _ON_TRAY := 0.002
const _ON_FLOOR := 1.5 * MeshBuilder.UNITS_PER_MM
## The medium's way out of its box, in the box's units: how far above what holds it it lifts, how far in front of the
## parts it passes it comes clear, the room left either side of its way down, a disc's hole, how high it lies on the
## ring round it and how far in from the ring's edges that ring is read.
const _LIFT_ROOM := 2.0 * MeshBuilder.UNITS_PER_MM
const _CLEAR_GAP := 6.0 * MeshBuilder.UNITS_PER_MM
const _WAY_SIDE := 4.0 * MeshBuilder.UNITS_PER_MM
const _DISC_HOLE := 7.5 * MeshBuilder.UNITS_PER_MM
const _ON_RING := 0.05 * MeshBuilder.UNITS_PER_MM
const _RING_EDGE := 0.5 * MeshBuilder.UNITS_PER_MM
## The medium going down to the games ends this far (px of the frame) past the screen's lowest edge, and its pose and
## size are the games' by these shares of the way.
const _HAND_OUT := 86.0
const _HAND_TURNED := 0.6
const _HAND_ACROSS := 0.8
## How many times closer than its close-up a box may come: its print is then as sharp as its scans, 2048 px high.
const MAX_ZOOM := 3.0
## The most a box brought close covers, in px of the frame, its middle in the screen's.
const _CLOSE := Vector2(1040.0, 680.0)
## How far past the screen's edge a box zoomed to it may be moved, in px of the frame: its printing comes clear of the
## edge whole.
const _CLOSE_MARGIN := 40.0
## The scans' longer side on the shelf: its prints show no more, and a face with no copy that small is made smaller as
## it is read. A box brought close reads its faces' larger copies whole.
const _SHELF_SCAN := 1024
## The most times sharper than the shelf's a box brought close is printed.
const _SHARPEST := 4

var camera: Camera3D:
	set(value):
		camera = value
		for place in _places:
			place.camera = value
## Whether a game's box is paled: it cannot come to the device.
var faded := func(_game: AndroidServices.ServerGame) -> bool: return false
var _games: Array[AndroidServices.ServerGame] = []
var _look: BoxLook
var _gel := Color.WHITE
var _shelf := BoxLook.shelf()
## The fitted box's width.
var _width := 0.0
var _places: Array[BoxPlace] = []
var _placed: Dictionary[int, BoxPlace] = {}
## How many places from the middle the row draws its boxes.
var _within := MediaView.DRAWN_WITHIN
## Where the row was last arranged: in the world, and along itself.
var _arranged := Transform3D()
var _arranged_scroll := NAN
## The title's resting top, cached with the canvas size it was measured for (x, y, then the top).
var _title_top := Vector3(NAN, NAN, 0.0)
var _reader := ImageReader.new()
## How the middle box showed turned when last arranged.
var _arranged_turn := Basis.IDENTITY
## Whether a stick or a finger turned the middle box this frame.
var _turning := false
## The middle game being put in: its box's put-in and its medium's ([member BoxPutIn.box], [member BoxPutIn.medium]);
## its medium in a view of its own, that medium's box, and whether it is a disc. No medium, no game being put in.
var _put_box := Vector3.ZERO
var _put_medium := Vector3.ZERO
var _medium: Node3D
var _medium_view: MediaView
var _medium_box := AABB()
var _disc := false
## The medium's way out, in the box's units ([method _measure_way]): how far a disc lies above its seat, where it is
## lifted to (along its height out of a baked card box, else toward the player), where it comes clear in front.
var _seat_rise := 0.0
var _lift_to := 0.0
var _clear_to := 0.0
## The games row's pose of the medium, and its size there (world units per unit of the medium).
var _games_turn := Quaternion.IDENTITY
var _games_size := 1.0
## The middle box's bounds closed, in its place's model, while its game is put in.
var _closed_bounds := AABB()
## The middle box brought close: how far from its place (0) to its close-up (1), and how many times closer than its
## close-up (1 to [constant MAX_ZOOM]); as last arranged; how many times sharper its print is, 0 with none brought
## close; and the reader of its whole scans, asked for once its print is sharper than the shelf's, with the files asked:
## a face's file is named by the image it holds, so a new image is a new file.
var _close := Vector2(0.0, 1.0)
var _arranged_close := Vector2(0.0, 1.0)
## How the box brought close is looked over: moved by x and y px of the frame, turned by z radians about its height;
## as last arranged.
var _looked := Vector3.ZERO
var _arranged_looked := Vector3.ZERO
var _sharp := 0
var _close_reader := ImageReader.new()
var _whole_asked: Array[String] = []


# The screen it is on, which can change: on a dual-screen device the boxes go to the lower one.
func _enter_tree() -> void:
	get_viewport().size_changed.connect(_follow_screen)
	# Once its children are in the tree too.
	if is_node_ready():
		_follow_screen.call_deferred()


func _exit_tree() -> void:
	get_viewport().size_changed.disconnect(_follow_screen)


func _ready() -> void:
	add_child(_reader)
	_reader.read.connect(_on_scan_read)
	add_child(_close_reader)
	_close_reader.read.connect(_on_close_scan_read)
	# Nothing moves before boxes are shown.
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		for place in _places:
			place.hide_view()
		_placed.clear()
		_reader.cancel_all()
		_close_reader.cancel_all()
		_whole_asked.clear()
		_sharp = 0
		_close = Vector2(0.0, 1.0)
		_looked = Vector3.ZERO
		_arranged_scroll = NAN
		set_process(false)


func _process(delta: float) -> void:
	_move(delta)
	var before := _turn.of(selected_index())
	_turn.follow(_stick, selected_index(), delta)
	var turning := not _turn.of(selected_index()).is_equal_approx(before)
	if is_visible_in_tree() and (_scroll != _arranged_scroll or global_transform != _arranged
			or _turned() != _arranged_turn or _close != _arranged_close or _looked != _arranged_looked
			or turning != _turning):
		_turning = turning
		arrange()


## Shows the boxes of [param games] (in shelf order, at least one), of [param look], their spines' band of
## [param gel], from the first.
func show_boxes(games: Array[AndroidServices.ServerGame], look: BoxLook, gel: Color) -> void:
	_games = games
	_look = look
	_gel = gel
	for place in _places:
		place.hide_view()
		place.use(look)
	_placed.clear()
	_reader.cancel_all()
	_position = 0
	_still_at(0.0)
	_held = 0
	_title_top = Vector3(NAN, NAN, 0.0)
	_fit_width()
	set_process(true)
	arrange()


## The boxes still shown keep their places and prints.
func show_found(shelf: Array, positions: PackedInt32Array, selected: int) -> void:
	var kept: Dictionary[AndroidServices.ServerGame, BoxPlace] = {}
	for game: int in _placed:
		kept[_games[game]] = _placed[game]
	_games = []
	for found in positions:
		_games.append(shelf[found])
	_placed.clear()
	_reader.cancel_all()
	for game: int in _games.size():
		if _games[game] in kept:
			_placed[game] = kept[_games[game]]
			_placed[game].game = game
			kept.erase(_games[game])
	for place: BoxPlace in kept.values():
		place.hide_view()
	_position = selected
	_still_at(selected)
	_held = 0
	_turn.release()
	arrange()
	selection_changed.emit()


func selected_game() -> AndroidServices.ServerGame:
	return _games[selected_index()]


## Stops a direction held; the selection stays where it is.
func freeze() -> void:
	_held = 0


## Stands and draws the boxes as the row's values have it now.
func arrange() -> void:
	var shown := GamesLayout.offsets(_games.size(), _scroll, _within)
	for game: int in _placed.keys():
		if game not in shown:
			_placed[game].hide_view()
			_placed.erase(game)
			for face: int in BoxPrint.Face.values():
				_reader.cancel(_scan_key(game, face))
	var unprinted: Array[AndroidServices.ServerGame] = []
	for game: int in GamesLayout.nearest_first(shown):
		if game not in _placed:
			var place := _free_place()
			place.game = game
			place.print_game(_games[game].title, _look, _gel)
			_placed[game] = place
			_read_scans(game)
			var came := _games[game]
			if not (came.has_cover or came.has_back or came.has_spine):
				unprinted.append(came)
	if not unprinted.is_empty():
		scans_wanted.emit(unprinted)
	var order := 0
	# Farthest first, as GamesLayout gives them: the middle box is drawn over its neighbours.
	for game: int in shown:
		var offset: float = shown[game]
		var turn := Transform3D(_turn.of(game), Vector3.ZERO)
		var at := global_transform * _standing(offset) * turn
		var alpha := GamesLayout.presence(_games.size(), offset) * (_UNAVAILABLE_ALPHA if faded.call(_games[game]) else 1.0)
		if game != selected_index():
			alpha *= 1.0 - _close.x
		elif _medium:
			at = at.interpolate_with(global_transform * _staged(), _put_box.x)
			_placed[game].open(_put_box.y, _put_box.z)
			_place_medium(_placed[game], at * _placed[game].box().transform, order - _places.size())
		elif _close.x > 0.0:
			at = at.interpolate_with(global_transform * _close_up(turn.basis), _close.x)
		_placed[game].draw_at(at, MediaView.softness(offset), order - _places.size(), alpha)
		order += 1
	_arranged = global_transform
	_arranged_scroll = _scroll
	_arranged_turn = _turned()
	_arranged_close = _close
	_arranged_looked = _looked
	arranged.emit()


## The boxes drawn whose game's key ([method ShelfStates.key_of]) [param wanted] takes, each as present as it is opaque.
func drawn(wanted: Callable) -> Array[Drawn]:
	var found: Array[Drawn] = []
	for game: int in _placed:
		var view := _placed[game].view()
		var key := ShelfStates.key_of(_games[game].platform_id, _games[game].id)
		if view and view.visible and wanted.call(key):
			found.append(Drawn.new(key, view, view.modulate.a))
	return found


func _follow_screen() -> void:
	# Called late after a move, it may have left the tree again.
	if not is_inside_tree():
		return
	_fit_width()
	_arranged_scroll = NAN


## The box under [param point] (px of the canvas), as places from the one in the middle, the nearest to it where they
## overlap; [constant ConsoleRail.NO_TILE] for none.
func box_under(point: Vector2) -> int:
	var found := ConsoleRail.NO_TILE
	for game: int in _placed:
		var view := _placed[game].view()
		var places := game - selected_index()
		if view and view.visible and view.get_global_rect().has_point(point) and absi(places) < absi(found):
			found = places
	return found


## The title's resting top on the canvas, under the selected box standing in the middle with the row at rest (at the
## height of the games).
func title_top() -> float:
	var frame := camera.get_viewport().get_visible_rect().size
	if Vector2(_title_top.x, _title_top.y) != frame and selected_index() in _placed:
		var top := TitlePlace.top(TitlePlace.vertices(_placed[selected_index()].box()), _standing(0.0),
			camera.global_transform, CarouselLayout.FRAME, camera.fov)
		_title_top = Vector3(frame.x, frame.y, ScreenLayout.at(camera.get_viewport()).on_stage(Vector2(0.0, top)).y)
	return _title_top.z


## The middle game's medium [param model] (a [LabelledModel]) brought in, its light the games row's for
## [param medium], to be taken out of its box ([method put_in]); the box stops turning.
func start_put_in(model: LabelledModel, medium: String) -> void:
	_turn.release()
	_stick = Vector2.ZERO
	_medium = Node3D.new()
	model.transform = model.to_real_size
	_medium.add_child(model)
	_medium_box = Plinth.bounds(_medium, _medium)
	_disc = not MediumManifest.is_cartridge(medium)
	var games := GamesLayout.new(medium).chosen.basis
	_games_turn = games.get_rotation_quaternion()
	_games_size = TitlePlace.fitting(model).basis.get_scale().x * games.get_scale().x
	_medium_view = MediaView.new()
	_medium_view.camera = camera
	add_child(_medium_view)
	_medium_view.show_medium(_medium, StudioLights.rig_of(medium, &"games"), StudioLights.rig_of(medium, &"games", true))
	_medium_view.hide()
	_placed[selected_index()].make_room(true)
	_closed_bounds = _placed[selected_index()].closed_bounds()
	_put_box = Vector3.ZERO
	_put_medium = Vector3.ZERO
	_measure_way(_placed[selected_index()])
	arrange()


## The middle box about to be brought close, back to its front: there, only a flick turns it round.
func start_close_up() -> void:
	_turn.release()
	_sharp = 1
	_whole_asked.clear()
	arrange()


## The middle box [param amount] of the way from its place to its close-up, [param zoom] times closer once there; its
## print as sharp as the close-up shows it.
func bring_close(amount: float, zoom: float) -> void:
	_close = Vector2(amount, zoom)
	var place: BoxPlace = _placed.get(selected_index())
	if place == null:
		return
	var model := place.box()
	var high := Plinth.bounds(model, model.get_parent_node_3d()).size.y * _close_scale() * _close.y
	var px := high * CarouselLayout.FRAME.y / _seen_height() * StudioTokens.window_scale(get_window())
	var sharp := mini(_SHARPEST, nearest_po2(ceili(px / BoxPrint.HEIGHT)))
	if sharp != _sharp:
		_sharp = sharp
		place.sharpen(sharp)
	_read_whole()
	arrange()


## The box brought close moved by [param moved] px of the frame and turned by [param turned] radians about its height.
func look_close(moved: Vector2, turned: float) -> void:
	_looked = Vector3(moved.x, moved.y, turned)


## How far, in px of the frame, the box brought close [param zoom] times closer may be moved each way: as far as it
## stands past the screen's edges, none while it fits well inside.
func close_room(zoom: float) -> Vector2:
	var place: BoxPlace = _placed.get(selected_index())
	if place == null:
		return Vector2.ZERO
	var model := place.box()
	var fitted := Plinth.bounds(model, model.get_parent_node_3d()).size
	var shown := Vector2(fitted.x, fitted.y) * minf(_CLOSE.x / fitted.x, _CLOSE.y / fitted.y) * zoom
	return ((shown - CarouselLayout.FRAME) / 2.0 + Vector2.ONE * _CLOSE_MARGIN).max(Vector2.ZERO)


## Back in its place: the box shows the shelf's scans and print again.
func end_close_up() -> void:
	_close_reader.cancel_all()
	_whole_asked.clear()
	_close = Vector2(0.0, 1.0)
	_looked = Vector3.ZERO
	_sharp = 0
	var place: BoxPlace = _placed.get(selected_index())
	if place:
		place.send_back()
	arrange()


## How the box of the game being put in opens ([constant BoxPutIn._KINDS]): a case, a card box whose tray slides out
## with its medium, or a card box its medium rises out of the top of.
func put_kind() -> String:
	if not _look.card:
		return "case"
	return "card" if _placed[selected_index()].has_seat() else "nes"


## Stands the middle game being put in, its box as [param box] says ([member BoxPutIn.box]), its medium as
## [param medium] does ([member BoxPutIn.medium]).
func put_in(box: Vector3, medium: Vector3) -> void:
	_put_box = box
	_put_medium = medium
	arrange()


## The put-in over: its medium gone, the box closed in its place.
func end_put_in() -> void:
	var place: BoxPlace = _placed.get(selected_index())
	if place:
		place.hold(null, Transform3D.IDENTITY)
		place.open(0.0)
		place.make_room(false)
	_medium.queue_free()
	_medium_view.queue_free()
	_medium = null
	_put_box = Vector3.ZERO
	_put_medium = Vector3.ZERO
	arrange()


func _count() -> int:
	return _games.size()


func _jumped() -> void:
	selection_changed.emit()


func _stepped(direction: int) -> void:
	Diagnostics.trace("shelf", "step %d to %s" % [direction, selected_game().title])
	selection_changed.emit()


func _read_scans(game: int) -> void:
	var shown := _games[game]
	var scans := _scans_of(shown)
	for face: int in BoxPrint.Face.values():
		if scans[face]:
			_reader.request(_scan_key(game, face), scans[face], shown.title, _SHELF_SCAN)


## The selected game's faces not asked yet read whole for its close-up, once its print is sharper than the shelf's.
func _read_whole() -> void:
	if _sharp < 2:
		return
	var shown := selected_game()
	var scans := _scans_of(shown, true)
	for face: int in BoxPrint.Face.values():
		if scans[face] and scans[face] not in _whole_asked:
			_whole_asked.append(scans[face])
			_close_reader.request(str(face), scans[face], shown.title + ", close")


## The files of [param shown]'s scans, in [enum BoxPrint.Face]'s order, the [param large] copies where there are; empty
## for a face with none.
static func _scans_of(shown: AndroidServices.ServerGame, large := false) -> Array[String]:
	var back := shown.back_large if large and shown.has_back_large else shown.back
	var spine := shown.spine_large if large and shown.has_spine_large else shown.spine
	var cover := shown.cover_large if large and shown.has_cover_large else shown.cover
	return [back if shown.has_back else "", spine if shown.has_spine else "", cover if shown.has_cover else ""]


## The row's game of [param printed]'s id and console replaced by [param printed], which holds every picture kept of it;
## its box's faces read again when [param faces] were just found, never for a label told alone.
func show_scans(printed: AndroidServices.ServerGame, faces: bool) -> void:
	for game in _games.size():
		var shown := _games[game]
		if shown.id == printed.id and shown.platform_id == printed.platform_id:
			_games[game] = printed
			if faces and game in _placed:
				_read_scans(game)


func _on_scan_read(key: String, scan: Texture2D) -> void:
	var parts := key.split("/")
	var game := int(parts[0])
	if scan and game in _placed:
		_placed[game].show_scan(int(parts[1]) as BoxPrint.Face, scan)
		_arranged_scroll = NAN
		# A face found after the box was brought close.
		if game == selected_index():
			_read_whole()


func _on_close_scan_read(key: String, scan: Texture2D) -> void:
	var place: BoxPlace = _placed.get(selected_index())
	if scan and place and _sharp > 0:
		place.show_scan(int(key) as BoxPrint.Face, scan, true)
		_arranged_scroll = NAN


## How the boxes a stick or a finger turns show turned: the one turned last, and the middle one.
func _turned() -> Basis:
	return _turn.of(_turn.index) * _turn.of(selected_index())


static func _scan_key(game: int, face: int) -> String:
	return "%d/%d" % [game, face]


## Where a box [param offset] places from the middle stands in the row: the middle one posed, the others turned as the
## shelf says and smaller beside it, its pose and size easing into theirs over the first place.
func _standing(offset: float) -> Transform3D:
	var a := minf(absf(offset), 1.0)
	var first := _width * (_shelf.scale + _shelf.side_size) / 2.0 + _shelf.gap
	var pitch := _width * _shelf.side_size + _shelf.gap
	var start := _shelf.chosen.origin
	var at := Vector3(signf(offset) * (a * first + maxf(absf(offset) - 1.0, 0.0) * pitch),
		lerpf(start.y, _shelf.side_y, a * a), start.z * (1.0 - a))
	var turned := _shelf.chosen.basis.get_rotation_quaternion().slerp(_shelf.side_turn, a)
	return Transform3D(Basis(turned).scaled(Vector3.ONE * lerpf(_shelf.scale, _shelf.side_size, a)), at)


## Where the middle box stands in front while its game is put in: upright, facing the camera, its largest side and its
## middle where its console's put-in says ([member BoxLook.put]), closed.
func _staged() -> Transform3D:
	var fitted := _closed_bounds
	var k := _look.put.x / maxf(fitted.size.x, fitted.size.y)
	var middle := fitted.get_center() * k
	return Transform3D(Basis.from_scale(Vector3.ONE * k), Vector3(_look.put.y - middle.x, _look.put.z - middle.y, 0.0))


## Where the medium rests in the box of [param place], in the box's real-size frame, as far as the box is open: on its
## seat, or in a baked box, standing on its bottom (a cartridge) or lying on its tray (a disc).
func _medium_rest(place: BoxPlace) -> Vector3:
	if place.has_seat():
		# Lifted off a card box's tray, it stays where the tray brought it while the tray goes back in.
		var seat := place.seat_out() if _put_medium.x > 0.0 else place.seat().origin
		return seat + Vector3(0.0, 0.0, _seat_rise)
	var md := _medium_box.size
	var shell := place.body()
	var body := shell.transform * shell.get_aabb()
	var inner := body.size.x - 2.0 * _WALL
	var x := body.get_center().x + clampf((_ACROSS - 0.5) * inner, -(inner - md.x) / 2.0, (inner - md.x) / 2.0)
	if _look.card:
		return Vector3(body.get_center().x, body.position.y + _ON_FLOOR + md.y / 2.0, body.get_center().z)
	return Vector3(x, body.get_center().y, body.end.z + md.z / 2.0 + _ON_TRAY)


## Measures the medium's way out of the box of [param place] standing in front: it lifts just above what holds it (a
## disc lying on its ring, over its hub), then comes forward clear of every part of the open box beside its way down to
## the games, with room for its turn to the games' pose and its growth to their size on the way.
func _measure_way(place: BoxPlace) -> void:
	var model := place.box()
	var to_row := _staged() * model.transform
	var half := _medium_box.size / 2.0
	_seat_rise = 0.0
	place.open(1.0, 1.0)
	var rest := _medium_rest(place)
	var points := model.transform.affine_inverse() * TitlePlace.vertices(model)
	place.open(0.0)
	var under := -INF
	var ring := -INF
	for point in points:
		var across := Vector2(point.x - rest.x, point.y - rest.y)
		var off := across.length()
		var over := off < half.x if _disc else absf(across.x) < half.x and absf(across.y) < half.y
		if over:
			under = maxf(under, point.z)
			if _disc and off > _DISC_HOLE + _RING_EDGE and off < half.x - _RING_EDGE:
				ring = maxf(ring, point.z)
	if place.slide() != Vector3.ZERO:
		# A card box's tray: its deck and its pocket's sides, as low as they are, are under the cartridge's way.
		under = maxf(under, place.tray_top())
	if _disc and place.has_seat():
		_seat_rise = maxf(ring + half.z + _ON_RING - rest.z, 0.0)
		rest.z += _seat_rise
	var upward := _look.card and not place.has_seat()
	if upward:
		var shell := place.body()
		_lift_to = (shell.transform * shell.get_aabb()).end.y + _LIFT_ROOM + half.y
	else:
		_lift_to = maxf(under + _LIFT_ROOM + half.z, rest.z)
	var down := (to_row.affine_inverse() * Vector3(_look.hand_x, 0.0, 0.0)).x
	var left := minf(rest.x, down) - half.x - _WAY_SIDE
	var right := maxf(rest.x, down) + half.x + _WAY_SIDE
	var top := (_lift_to if upward else rest.y) + half.y + _WAY_SIDE
	var front := -INF
	for point in points:
		if point.x >= left and point.x <= right and point.y <= top:
			front = maxf(front, point.z)
	var grow := maxf(1.0, _games_size / (global_transform.basis.get_scale().x * to_row.basis.get_scale().x))
	var turn := Basis(_games_turn)
	var room := 0.0
	# A disc's rim, or a cartridge's corners.
	for at in (24 if _disc else 4):
		var rim := Vector2(half.x, 0.0).rotated(TAU * at / 24.0) if _disc \
			else Vector2(half.x * (1 - 2 * (at & 1)), half.y * (1 - 2 * (at >> 1)))
		for z: float in [-half.z, half.z]:
			room = maxf(room, absf((turn * Vector3(rim.x, rim.y, z)).z) * grow)
	_clear_to = front + _CLEAR_GAP + maxf(room, half.z)


## Stands the medium being put in out of the box of [param place], whose real-size frame stands at [param box] in the
## world: lifted off its seat, clear in front of the box, then down toward the games, turning to their pose and growing
## to their size, below the screen. While on its seat it is drawn in the box's own view, its lid and sides hiding it as
## they would; once lifted, in a view of its own in front of the box (at [param order]).
func _place_medium(place: BoxPlace, box: Transform3D, order: int) -> void:
	var at := _medium_rest(place)
	if _look.card and not place.has_seat():
		at.y = lerpf(at.y, _lift_to, _put_medium.x)
	else:
		at.z = lerpf(at.z, _lift_to, _put_medium.x)
	at.z = lerpf(at.z, maxf(at.z, _clear_to), _put_medium.y)
	var inside := _put_medium.x <= 0.0
	place.hold(_medium if inside else null, Transform3D(Basis.IDENTITY, at - _medium_box.get_center()))
	if not inside and not _medium.get_parent():
		_medium_view.holder().add_child(_medium)
		_medium.transform = Transform3D.IDENTITY
	_medium_view.visible = not inside and _put_medium.z < 1.0
	# Rising out of the top of a card box, it is behind the box's front until it comes clear.
	var rising := _look.card and not place.has_seat() and _put_medium.y <= 0.0
	_medium_view.z_index = order + (-1 if rising else 1)
	var held := box * Transform3D(Basis.IDENTITY, at)
	var going := _put_medium.z
	if going > 0.0:
		var from := held.basis.get_rotation_quaternion()
		var turn := Basis(from.slerp(from * _games_turn, smoothstep(0.0, _HAND_TURNED, going)))
		var size := lerpf(held.basis.get_scale().x, _games_size, smoothstep(0.0, 1.0, going))
		var half := _medium_box.size / 2.0
		var high := 0.0
		for corner in 8:
			var at_corner := Vector3(1 - 2 * (corner & 1), 1 - 2 * (corner >> 1 & 1), 1 - 2 * (corner >> 2)) * half
			high = maxf(high, absf((turn * at_corner).y))
		var layout := ScreenLayout.at(get_viewport())
		var screen := get_viewport().get_visible_rect().size
		var past := layout.on_stage(Vector2(0.0, CarouselLayout.FRAME.y + _HAND_OUT)).y \
			- layout.on_stage(Vector2(0.0, CarouselLayout.FRAME.y)).y
		var line := Vector2(screen.x / 2.0, screen.y + past)
		var gone := StageLens.project(camera, line, camera.global_position.z - held.origin.z).y - high * size * 1.05
		var games_x := (global_transform * Vector3(_look.hand_x, 0.0, 0.0)).x
		held = Transform3D(turn.scaled(Vector3.ONE * size), Vector3(
			lerpf(held.origin.x, games_x, smoothstep(0.0, _HAND_ACROSS, going)), lerpf(held.origin.y, gone, going),
			held.origin.z))
	_medium_view.place(held * Transform3D(Basis.IDENTITY, -_medium_box.get_center()), 0.0)


## Where the middle box stands brought close, turned as [param turn] and as it is looked over: its middle in the
## screen's, moved and turned about its height by [member _looked], as large as [constant _CLOSE] lets it,
## [member _close] times closer.
func _close_up(turn: Basis) -> Transform3D:
	var model := _placed[selected_index()].box()
	var middle_at := Plinth.bounds(model, model.get_parent_node_3d()).get_center()
	var depth := camera.global_position.z - global_position.z
	var frame_middle := CarouselLayout.FRAME / 2.0 + Vector2(_looked.x, _looked.y)
	var middle := StageLens.project(camera, ScreenLayout.at(get_viewport()).on_stage(frame_middle), depth)
	var standing := Basis(Vector3.UP, _looked.z).scaled(Vector3.ONE * _close_scale() * _close.y) * turn
	return Transform3D(standing, global_transform.affine_inverse() * middle - standing * middle_at)


## The middle box's scale in its close-up, at its first zoom.
func _close_scale() -> float:
	var model := _placed[selected_index()].box()
	var fitted := Plinth.bounds(model, model.get_parent_node_3d()).size
	return minf(_CLOSE.x / fitted.x, _CLOSE.y / fitted.y) * _seen_height() / CarouselLayout.FRAME.y


## The height the camera sees at the row's depth, in the row's units: the frame's height.
func _seen_height() -> float:
	return 2.0 * (camera.global_position.z - global_position.z) * tan(deg_to_rad(camera.fov) / 2.0)


## The row draws its boxes as far as the screen's width shows them, with a place for each it can show at once.
func _fit_width() -> void:
	if not _look:
		return
	if _places.is_empty():
		_add_place()
	_width = _places[0].width
	_within = MediaView.DRAWN_WITHIN
	if camera:
		var depth := camera.global_position.z - global_position.z
		var place_px := (_width * _shelf.side_size + _shelf.gap) * CarouselLayout.FRAME.y \
			/ (2.0 * depth * tan(deg_to_rad(camera.fov) / 2.0))
		_within += ScreenLayout.at(get_viewport()).spare_width() / 2.0 / place_px
	while _places.size() < floori(2.0 * _within) + 1:
		_add_place()


func _add_place() -> void:
	var place := BoxPlace.new()
	place.camera = camera
	add_child(place)
	place.use(_look)
	_places.append(place)


func _free_place() -> BoxPlace:
	for place in _places:
		if place.game < 0:
			return place
	# Unreachable: there are as many places as boxes shown at once.
	push_error("BoxRow: no free place")
	return _places[0]
