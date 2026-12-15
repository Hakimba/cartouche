# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameLaunch
extends Node
## Launches the selected game: checks that it can start, asks the player for the folder its saves
## need when the check says so, puts it into its console (the console's [ConsoleSequence]) or plays
## its medium's [Insertion], with its sounds, starts it once the screen is black, and shows the
## carousel again, as it was, when the user comes back. Nothing is played for a game that cannot
## start. While [method is_busy], the carousel ignores every input.
##
## Everything moves with the time [method _process] is given, so tests can step through a launch.
## Android pauses the app as the emulator shows and resumes it as the user comes back, before or
## after the start is answered: the stages keep track of both.

## The launch failed, before the insertion or at its end; [param code] is the plugin's error code,
## or `timeout` when it never answered.
signal failed(code: StringName)
## The game's saves need a folder the player is asked for ([member AndroidServices.LaunchCheck.ask]):
## [param check] tells which, a moment before the system's picker opens on it.
signal asking(check: AndroidServices.LaunchCheck)
## The screen is black: the game can start.
signal _inserted
## The player had the time to read why a folder is asked: the picker opens.
signal _read

enum Stage {
	READY,
	CHECKING,
	## A folder for the game's saves asked, then picked at the player's pace: no timeout.
	ASKING,
	PICKING,
	INSERTING,
	## Started, not answered yet; then left for the emulator, then back from it.
	STARTING,
	STARTING_LEFT,
	STARTING_BACK,
	## Started and answered; then left for the emulator.
	AWAY,
	AWAY_LEFT,
	SHOWING,
}

## Waiting this long for an answer, or for Android to leave for the emulator, gives up: the carousel
## shows again. Half a second longer than [constant AndroidServices.START_WITHIN_S], so that a start
## refused as too late has been refused before this gives up; a start let through just before its
## deadline can still come after it when a frame of the carousel lasts longer than the margin between
## the two.
const WAIT_TIMEOUT_S := AndroidServices.START_WITHIN_S + 0.5
const SHOW_S := 0.2
## How long why a folder is asked shows before the picker covers the screen.
const ASK_READ_S := 2.0

@export var row: ShelfRow
@export var spindle: Spindle
@export var sequence: ConsoleSequence
@export var blackout: ColorRect
## What fades out as the game goes in: the title pill, the top bar, the hints.
@export var controls: Array[CanvasItem] = []

## The Android services, replaced by a fake in tests.
var android: AndroidServices = Android
## Where the insertions' sounds come from.
var sounds := DevSounds.new()

var _stage := Stage.READY
var _stage_s := 0.0
## Increases with every launch and every launch given up, so that a late answer is ignored.
var _launch_id := 0
var _insertion := Insertion.new()
## Whether the game goes into its console ([member sequence]) rather than by its insertion.
var _into_console := false
var _start := Transform3D.IDENTITY
var _clock_s := 0.0
var _cues_played := 0
var _players: Dictionary[Insertion.Cue, AudioStreamPlayer] = {}
var _frames_ms := PackedFloat32Array()
## How present each control was as the launch began: they fade from it, and show so again after.
var _presence: Dictionary[CanvasItem, float] = {}

@onready var _black: ShaderMaterial = blackout.material


func _ready() -> void:
	_enter(Stage.READY)
	if android != null:
		android.away_changed.connect(_on_away_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_on_away_changed(true)
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_on_away_changed(false)


func _on_away_changed(away: bool) -> void:
	if away:
		match _stage:
			Stage.STARTING:
				_enter(Stage.STARTING_LEFT)
			Stage.AWAY:
				_enter(Stage.AWAY_LEFT)
	else:
		match _stage:
			Stage.STARTING_LEFT:
				_enter(Stage.STARTING_BACK)
			Stage.AWAY_LEFT:
				Sounds.play(SoundEffects.Cue.RETURN)
				_show_carousel()


func _process(delta: float) -> void:
	_clock_s += delta
	_stage_s += delta
	match _stage:
		Stage.CHECKING:
			if _stage_s > WAIT_TIMEOUT_S:
				_give_up(&"timeout")
		Stage.ASKING:
			if _stage_s >= ASK_READ_S:
				_enter(Stage.PICKING)
				_read.emit()
		Stage.INSERTING:
			if Diagnostics.enabled:
				_frames_ms.append(delta * 1000.0)
			_insert(delta)
			if _clock_s >= (sequence.launch_duration() if _into_console else _insertion.duration_s()):
				_inserted.emit()
		Stage.STARTING, Stage.STARTING_BACK, Stage.AWAY:
			_insert(delta)
			if _stage_s > WAIT_TIMEOUT_S:
				Diagnostics.trace("launch", "no answer or the emulator never showed: back to the carousel")
				_show_carousel()
		Stage.SHOWING:
			var shown := minf(_stage_s / SHOW_S, 1.0)
			_black.set_shader_parameter(&"opacity", 1.0 - shown)
			if shown >= 1.0:
				blackout.visible = false
				_enter(Stage.READY)


func is_busy() -> bool:
	return _stage != Stage.READY


## Whether the game goes into its console or is away, from the insertion until the carousel shows
## again: not while it is checked or a folder for its saves is asked, nor as the black fades.
func is_inserting() -> bool:
	return _stage not in [Stage.READY, Stage.CHECKING, Stage.ASKING, Stage.PICKING, Stage.SHOWING]


## Plays the launch into the selected console from [param at_s] seconds after its start, the black over the
## screen, with no game to start: the debug remote control previews a launch animation so. Past its end, or on
## [method end_preview], the carousel shows again.
func preview(at_s: float) -> void:
	if not is_inserting():
		_enter(Stage.INSERTING)
		_inserted.connect(_show_carousel, CONNECT_ONE_SHOT)
		for control in controls:
			_presence[control] = control.modulate.a
	_into_console = true
	_clock_s = at_s
	blackout.visible = true
	_black.set_shader_parameter(&"opacity", 1.0)
	_insert(0.0)


func is_previewing() -> bool:
	return _inserted.is_connected(_show_carousel)


func end_preview() -> void:
	if is_previewing():
		_inserted.disconnect(_show_carousel)
		_show_carousel()


## Makes the players of [param insertions]' sounds, once, rather than as a launch starts.
func prepare(insertions: Array[Insertion]) -> void:
	for insertion in insertions:
		for cue in insertion.sounds:
			if sounds.has_sound(cue.name):
				var player := AudioStreamPlayer.new()
				player.stream = sounds.sound(cue.name)
				player.volume_db = cue.volume_db
				add_child(player)
				_players[cue] = player


## Launches disc [param disc] of [param game], the selected game, into its console when the
## sequence has a launch (see [method ConsoleSequence.can_launch]), else with [param insertion],
## whose sounds play either way; does nothing while [method is_busy].
func launch(game: AndroidServices.Game, disc: int, insertion: Insertion) -> void:
	if is_busy():
		return
	_launch_id += 1
	var launch_id := _launch_id
	row.freeze()
	for control in controls:
		_presence[control] = control.modulate.a
	_enter(Stage.CHECKING)
	var pressed := Time.get_ticks_msec()
	var check := await android.check_launch(game, disc)
	if launch_id != _launch_id:
		return
	var checked_ms := Time.get_ticks_msec() - pressed
	Diagnostics.trace("launch", "checked in %d ms: %s" % [checked_ms, check.code if not check.ok else &"ok"])
	if not check.ok:
		_give_up(check.code)
		return
	if check.has_ask:
		_enter(Stage.ASKING)
		asking.emit(check)
		await _read
		var picked := await android.pick_save_folder(check)
		if launch_id != _launch_id:
			return
		# Not given, the game starts all the same: only its saves are not kept.
		Diagnostics.trace("launch", "folder for the saves: %s" % (picked.code if not picked.ok else &"kept"))
	_insertion = insertion
	_into_console = sequence.can_launch()
	_start = row.selected_stand()
	_clock_s = 0.0
	_cues_played = 0
	_frames_ms.clear()
	spindle.transform = insertion.spindle_stand()
	spindle.visible = insertion.spindle and not _into_console
	_black.set_shader_parameter(&"opacity", 1.0)
	_black.set_shader_parameter(&"radius", 0.0)
	_black.set_shader_parameter(&"fade", 0.0)
	blackout.visible = true
	_enter(Stage.INSERTING)
	await _inserted
	if launch_id != _launch_id:
		return
	var inserted_s := _clock_s
	_enter(Stage.STARTING)
	var result := await android.launch_game(game, disc)
	if launch_id != _launch_id:
		return
	if Diagnostics.enabled:
		Diagnostics.trace("bench", "launch: %s check_ms=%d start_ms=%d" % [
			Diagnostics.frame_statistics(_frames_ms, inserted_s), checked_ms, Time.get_ticks_msec() - pressed])
	if not result.ok:
		_show_carousel()
		failed.emit(result.code)
		return
	match _stage:
		Stage.STARTING:
			_enter(Stage.AWAY)
		Stage.STARTING_LEFT:
			_enter(Stage.AWAY_LEFT)
		Stage.STARTING_BACK:
			_show_carousel()


func _enter(stage: Stage) -> void:
	_stage = stage
	_stage_s = 0.0
	set_process(stage != Stage.READY)


## Back to ready before the insertion, the launch failed with [param code]; a late answer is ignored.
func _give_up(code: StringName) -> void:
	_launch_id += 1
	_enter(Stage.READY)
	failed.emit(code)


## Applies the launch at the current time, [param delta] after the previous frame: the game, its
## spindle, the black, the controls, the sounds.
func _insert(delta: float) -> void:
	var t := _clock_s
	var black: float
	var fade := 0.0
	var origin: Vector3
	if _into_console:
		sequence.launch_at(t, delta)
		for control in controls:
			if not sequence.fades(control):
				control.modulate.a = sequence.controls * _presence[control]
		black = sequence.black
		fade = sequence.fade
		origin = sequence.black_origin()
	else:
		var stand := _insertion.stand_at(t, _start)
		var spin := _insertion.spin_at(t)
		# The label blurs over the turn it makes while a frame shows.
		row.stand(SelectedStand.outside(stand, spin, minf(TAU, _insertion.spin_speed_at(t) * delta)))
		spindle.turn(spin)
		spindle.fade(1.0 - _insertion.spindle_at(t))
		for control in controls:
			control.modulate.a = _insertion.controls_at(t) * _presence[control]
		black = _insertion.black_at(t)
		origin = row.to_global(stand.origin)
	var size := blackout.size
	var centre := get_viewport().get_camera_3d().unproject_position(origin)
	var farthest := Vector2(maxf(centre.x, size.x - centre.x), maxf(centre.y, size.y - centre.y)).length()
	_black.set_shader_parameter(&"centre", centre / size)
	_black.set_shader_parameter(&"size", size)
	_black.set_shader_parameter(&"radius", black * farthest)
	_black.set_shader_parameter(&"fade", fade)
	var cues := _insertion.sounds
	var seated_s := sequence.seated_s() if _into_console else _insertion.seated_s()
	while _cues_played < cues.size() and t >= seated_s + cues[_cues_played].delay_s:
		var player: AudioStreamPlayer = _players.get(cues[_cues_played])
		if player:
			player.play(cues[_cues_played].from_s)
		_cues_played += 1


## The carousel as it was before the launch, shown again as the black fades.
func _show_carousel() -> void:
	_launch_id += 1
	if _into_console:
		sequence.stand(&"games")
	row.stand(SelectedStand.new())
	spindle.visible = false
	for control in controls:
		control.modulate.a = _presence.get(control, control.modulate.a)
	for player: AudioStreamPlayer in _players.values():
		player.stop()
	_black.set_shader_parameter(&"radius", blackout.size.length() * 2.0)
	_enter(Stage.SHOWING)
