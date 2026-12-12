# SPDX-License-Identifier: GPL-3.0-or-later
class_name ConsoleSequence
extends Node
## Plays the selected console's launch animation ([LaunchAnimation]): into the console
## ([method enter]), back out of it ([method leave]), and a game going into it
## ([method launch_at]). The animation drives the consoles, the games' row, the carousel's controls
## and the properties below; from them, this node puts the chosen disc between the row and the
## console's seat ([method ConsoleModel.seat]), has the console hold it as it spins, and draws the
## consoles apart, behind the games, while they blur.
##
## The player only samples the animation, at the times this node or [GameLaunch] give it, so that
## every move follows the time given to [method _process] and tests can step through it.

## [method enter] or [method leave] is over.
signal finished
## Going in, the games are mostly there: what belongs to them comes over them from now on.
signal games_arrived

## What plays: nothing, the way into the console, or the way back out.
enum Play { STILL, ENTERING, LEAVING }

const _ANIMATION := &"launch"
## The tracks placing the consoles, held where the consoles screen has them in the poses turned as there.
const _PLACING: Array[StringName] = [&"console_position", &"console_rotation", &"console_scale", &"pose_amount",
	&"sway_degrees", &"bob_height"]
## How long a console held in its pose takes, a game launching, to stand as the launch has it.
const _POSE_EASE_S := 0.4
## On a dual-screen device, how long a launched game takes to leave the lower screen before the launch goes on
## ([method _cross_screens]), and how far past a screen's edge it is then, in heights of that screen: out of sight, whole.
const _LEAVE_S := 0.3
const _BEYOND := 0.5

@export var player: AnimationPlayer
@export var row: ShelfRow
@export var consoles: ConsoleRow
@export var layer: ConsoleLayer

## How far the chosen disc has left the row for the seat, from 0 to 1; how far it is from the seat
## along the console's way in ([method ConsoleModel.approach]), moved across it (world units), and
## tilted (radians, about X then Y).
var disc_away := 0.0
var disc_lift := 0.0
var disc_offset := Vector2.ZERO
var disc_tilt := Vector2.ZERO
var disc_turns_per_s := 0.0
## How the consoles show behind the games: blurred over this many pixels of a 1280 pixel wide
## screen, at this opacity, their colours at this saturation.
var blur := 0.0
var layer_opacity := 1.0
var saturation := 1.0
## How much of the screen the black covers, from 0 to 1, growing from the seat; how dark the whole
## screen is, from 0 to 1 (see [GameLaunch]).
var black := 0.0
var fade := 0.0
## How much the carousel's controls that the animation has no track of show, from 0 to 1: the games
## screen's bottom row (`ui.tabs`), and with it the rest ([GameLaunch] fades them as a game goes in).
var controls := 1.0
## How much of the consoles behind the games shows, from 0 (none) to 1 (as the animation has them):
## the carousel takes them away once on the games screen, back for a launch or to go out.
var behind_amount := 1.0:
	set(amount):
		behind_amount = amount
		# Playing, the next frame shows it.
		if _play == Play.STILL:
			_look_behind(consoles.behind)

## The consoles never behind the games, blurred, faded and greyed, but drawn as on the consoles screen: the games are on
## another screen (a dual-screen device's lower one).
var sharp := false:
	set(value):
		sharp = value
		_stand_again()
## How the console stands over its games while [member sharp] (the setting `console_pose`): [code]ready[/code] as the
## launch has it, else turned as on the consoles screen, open ([code]angled_open[/code]) or closed
## ([code]angled_closed[/code]).
var pose := &"angled_open":
	set(value):
		pose = value
		_stand_again()

## The parts the animations name that the carousel may draw elsewhere (a dual-screen device's lower screen), with every
## path from the carousel each was known by: a track by any of them points at where the part now is.
var _paths: Dictionary[Node, PackedStringArray] = {}
var _animation := Animation.new()
## Whether a launch crosses from a dual-screen device's lower screen to the main one ([method _cross_screens]), and how
## long ago it began, the game's leaving the lower screen counted.
var _crossing := false
var _launch_s := 0.0
## The tracks a [member pose] holds ([method _hold_pose]), found as the animation is used: those placing the consoles,
## and those moving their parts, which [code]angled_closed[/code] holds too.
var _placing_tracks: Array[int] = []
var _part_tracks: Array[int] = []
var _at_s := 0.0
var _to_s := 0.0
var _play := Play.STILL
var _spin := 0.0
## The label's blur while it spins: the turn it makes during one frame.
var _spin_blur := 0.0
## Where the chosen disc stood in the row as it left it, while it is out.
var _left_from := Transform3D.IDENTITY
var _out := false
var _arrived := false


func _ready() -> void:
	set_process(false)


func _process(delta: float) -> void:
	_seek(move_toward(_at_s, _to_s, delta))
	# Exactly there, as moving towards it ends.
	if _at_s == _to_s:
		# Back out, it settles at its start: the consoles as they rest, before the first step's hold.
		var settled := _to_s if _play == Play.ENTERING else 0.0
		_play = Play.STILL
		set_process(false)
		_seek(settled)
		finished.emit()


## Plays [param animation] from now on, still at its moment [param at] (see the class description
## of [LaunchAnimation]), at its start without one; never while going in or out.
func use(animation: Animation, at := &"") -> void:
	assert(_play == Play.STILL, "ConsoleSequence: another animation while going in or out")
	_animation = animation
	_follow_paths(animation)
	_placing_tracks.clear()
	_part_tracks.clear()
	for track in animation.get_track_count():
		var path := animation.track_get_path(track)
		var names := String(path.get_concatenated_names())
		if names == "Consoles" and StringName(path.get_concatenated_subnames()) in _PLACING:
			_placing_tracks.append(track)
		elif names.begins_with("Consoles/"):
			_part_tracks.append(track)
	var library := AnimationLibrary.new()
	library.add_animation(_ANIMATION, animation)
	if player.has_animation_library(&""):
		player.remove_animation_library(&"")
	player.add_animation_library(&"", library)
	player.assigned_animation = _ANIMATION
	stand(at)


## Still at the animation's moment [param at], at its start without one; never while going in or out, which
## would end without [signal finished].
func stand(at := &"") -> void:
	assert(_play == Play.STILL, "ConsoleSequence: stood still while going in or out")
	_play = Play.STILL
	_crossing = false
	set_process(false)
	_seek(_moment(at))


## Into the console, from the consoles screen to the games screen; [signal finished] once there.
func enter() -> void:
	_start(Play.ENTERING, _moment(&"consoles"), _moment(&"games"))


## Back out, from the games screen to the consoles screen; [signal finished] once there: as soon as
## the consoles stand as they rest, before the first step's hold.
func leave() -> void:
	_start(Play.LEAVING, _moment(&"games"), _moment(&"consoles"))


## How long going into the console, or back out of it, takes.
func trip_s() -> float:
	return _moment(&"games") - _moment(&"consoles")


## Whether a game goes into the console, rather than by its medium's [Insertion].
func can_launch() -> bool:
	return _animation.length > _moment(&"launch") + 0.001


## How long a game takes from the games screen to the whole screen black.
func launch_duration() -> float:
	return _moment(&"black", _animation.length) - _moment(&"launch") + _leading_s()


## When the disc reaches the seat, from the start of the launch.
func seated_s() -> float:
	return _moment(&"seated", _animation.length) - _moment(&"launch") + _leading_s()


## The launch [param time] seconds in, [param delta] after the previous frame of it.
func launch_at(time: float, delta: float) -> void:
	_spin += disc_turns_per_s * TAU * delta
	_spin_blur = minf(TAU, disc_turns_per_s * TAU * delta)
	var lead := _leading_s()
	_crossing = lead > 0.0
	_launch_s = time
	_seek(_moment(&"launch") + maxf(0.0, time - lead))


## How long the launch waits for its game to leave the lower screen of a dual-screen device: none on one screen.
func _leading_s() -> float:
	return _LEAVE_S if sharp and row.camera and row.camera != get_viewport().get_camera_3d() else 0.0


## Follows [param moving], parts the carousel may draw elsewhere: the animations' tracks of them keep reaching them.
func follow(moving: Array[Node]) -> void:
	for part in moving:
		_paths[part] = PackedStringArray([_path_of(part)])


## The parts [method follow] follows moved: the animation's tracks go after them.
func follow_parts() -> void:
	for part in _paths:
		var known := _paths[part]
		if _path_of(part) not in known:
			known.append(_path_of(part))
			_paths[part] = known
	_follow_paths(_animation)
	player.clear_caches()


func _follow_paths(animation: Animation) -> void:
	for track in animation.get_track_count():
		var path := animation.track_get_path(track)
		var part := _known_as(String(path.get_concatenated_names()))
		if part:
			animation.track_set_path(track, NodePath("%s:%s" % [_path_of(part), path.get_concatenated_subnames()]))


## The part followed that was once at [param path] from the carousel, if any.
func _known_as(path: String) -> Node:
	for part in _paths:
		if path in _paths[part]:
			return part
	return null


func _path_of(part: Node) -> String:
	return String(player.get_node(player.root_node).get_path_to(part))


## Whether the animation has a track of [param item]'s opacity.
func fades(item: CanvasItem) -> bool:
	var path := player.get_node(player.root_node).get_path_to(item)
	return _animation.find_track(NodePath("%s:modulate:a" % path), Animation.TYPE_VALUE) != -1


## Where the black starts from: the selected console's seat, else the row.
func black_origin() -> Vector3:
	var console := consoles.selected().model
	if console is ConsoleModel:
		var model: ConsoleModel = console
		return model.global_transform * model.seat().origin
	return row.global_position


func _start(play: Play, from_s: float, to_s: float) -> void:
	_play = play
	_crossing = false
	_seek(from_s)
	_to_s = to_s
	set_process(true)


func _moment(named: StringName, otherwise := 0.0) -> float:
	return LaunchAnimation.moment(_animation, named, otherwise)


func _seek(time: float) -> void:
	_at_s = time
	player.seek(time, true)
	_hold_pose(time)
	var behind := (blur > 0.3 or layer_opacity < 0.97 or saturation < 0.97) and not sharp
	var trip := _play != Play.STILL
	if trip:
		# The games' title and art bar fade in only over the games mostly there, never over the console in close-up,
		# and leave at once going out.
		var arrived := _play == Play.ENTERING and row.neighbours >= 0.5
		if not arrived:
			for part: String in ["Pill", "ArtProgress"]:
				var item: CanvasItem = _known_as(part) if _known_as(part) else player.get_node(player.root_node).get_node(part)
				item.modulate.a = 0.0
		elif not _arrived:
			games_arrived.emit()
		_arrived = arrived
	if behind != consoles.behind:
		consoles.draw_behind(behind)
		# The games switch on this frame too, whichever of the row and this node goes first: no frame without both.
		if trip:
			row.arrange()
	_look_behind(behind)
	layer.draw_again()
	consoles.arrange()
	_place_disc()


## Changed while still, the console stands so at once; not before any console's animation is in use, as the app starts.
func _stand_again() -> void:
	if _play == Play.STILL and _animation.get_track_count() > 0:
		_seek(_at_s)


## Over its games on a dual-screen device, the console stands in the [member pose] chosen: placed as on the consoles
## screen, and closed there too in [code]angled_closed[/code]; from a launch on, it eases into the launch's own.
func _hold_pose(time: float) -> void:
	if not sharp or pose == &"ready":
		return
	var launch := _moment(&"launch", _animation.length)
	# Crossing the screens, it turns as the game leaves the lower one.
	var since := _launch_s if _crossing else time - launch
	var held := 1.0 if since <= 0.0 else clampf(1.0 - since / _POSE_EASE_S, 0.0, 1.0)
	if held == 0.0:
		return
	var root := player.get_node(player.root_node)
	var rest := _moment(&"consoles")
	for track in _placing_tracks + (_part_tracks if pose == &"angled_closed" else [] as Array[int]):
		var path := _animation.track_get_path(track)
		var now: Variant = _animation.value_track_interpolate(track, time)
		var there: Variant = _animation.value_track_interpolate(track, rest)
		root.get_node(NodePath(path.get_concatenated_names())).set(path.get_concatenated_subnames(), lerp(now, there, held))


## On a dual-screen device the game first leaves the lower screen by its top edge, lifted in the row, drawn there still
## ([constant _LEAVE_S]), then comes up the main one from its bottom edge into [param into] as the launch has it: the
## main screen stands over the lower one.
func _cross_screens(into: ConsoleModel) -> void:
	var lower := row.camera
	var main := get_viewport().get_camera_3d()
	var to_row := row.global_transform.affine_inverse()
	var from := row.global_transform * _left_from
	var depth := -(lower.global_transform.affine_inverse() * from.origin).z
	if _launch_s < _LEAVE_S:
		# Lifted in the row, it is drawn in its own view: there, on the lower screen.
		var height := row.lift_out_of_view(_left_from, _BEYOND)
		row.stand(SelectedStand.tossed(height * ease(_launch_s / _LEAVE_S, 2.0), 0.0, 0.0))
		into.hold(0.0)
		return
	var seated := _seated_in(into)
	var high := main.get_viewport().get_visible_rect().size.y
	var under := StageLens.unproject(main, (row.global_transform * seated).origin).x
	var below := Transform3D(from.basis, StageLens.project(main, Vector2(under, high * (1.0 + _BEYOND)), depth))
	row.stand(SelectedStand.outside((to_row * below).interpolate_with(seated, disc_away), _spin, _spin_blur))
	into.hold(_spin if disc_away >= 1.0 else 0.0)


## The consoles drawn behind the games when [param behind], as the animation and
## [member behind_amount] have them; not at all once gone.
func _look_behind(behind: bool) -> void:
	var opacity := layer_opacity * behind_amount
	layer.look(behind and opacity > 0.001, blur, opacity, saturation)


## The chosen disc, out of the row, between where it stood and the console's seat; back in the row
## once it is not out any more.
func _place_disc() -> void:
	var console := consoles.selected().model
	if _crossing and console is ConsoleModel:
		if not _out:
			_out = true
			_left_from = row.selected_stand()
		_cross_screens(console as ConsoleModel)
		return
	if disc_away <= 0.0 or console is not ConsoleModel:
		if _out:
			_out = false
			_spin = 0.0
			_spin_blur = 0.0
			row.stand(SelectedStand.new())
			if console is ConsoleModel:
				var emptied: ConsoleModel = console
				emptied.hold(0.0)
		return
	if not _out:
		_out = true
		_left_from = row.selected_stand()
	var into: ConsoleModel = console
	row.stand(SelectedStand.outside(_left_from.interpolate_with(_seated_in(into), disc_away), _spin, _spin_blur))
	into.hold(_spin if disc_away >= 1.0 else 0.0)


## Where the disc stands on the seat of [param into], in the row's space: at its real size there, growing or
## shrinking to it on its way from the row.
func _seated_in(into: ConsoleModel) -> Transform3D:
	var tilt := Basis(Vector3.RIGHT, disc_tilt.x) * Basis(Vector3.UP, disc_tilt.y)
	# The offset's plane turned from the seat's XY onto the one across the way in.
	var across := Basis(Quaternion(Vector3.BACK, into.approach()))
	var above := Transform3D(tilt, across * Vector3(disc_offset.x, disc_offset.y, 0.0) + into.approach() * disc_lift)
	var seat := into.global_transform * into.seat() * above * row.selected_real_size()
	return row.global_transform.affine_inverse() * seat
