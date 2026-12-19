# SPDX-License-Identifier: GPL-3.0-or-later
extends Node
## The second screen of a dual-screen handheld, registered as the `SecondScreen` autoload: used whenever a device has one,
## on a desktop behind `--second-screen`.
## What it shows is drawn in [member viewport], over a still backdrop: the carousel puts its parts for that screen on
## [member stage], and its 3D is seen through [member camera]. On a device Godot has one window: a [FrameSender] hands
## each frame to the plugin, which copies it onto the lower display and tells its touches. On a desktop a
## [DesktopWindow] stands in for it, as large as `--second-screen-size=WxH` (the AYN Thor's lower screen by default).

## The lower screen shows, or no longer does: what is on [member stage] can be seen and touched only while it shows.
signal shown_changed(shown: bool)
## A touch on the lower screen that no control of it took, in px of [member stage].
signal touched(event: InputEvent)

## The AYN Thor's lower screen, as Android lays it out in landscape, which a desktop's window shows at half size.
const DESKTOP_SIZE := Vector2i(1240, 1080)
## The lower screen is a small one, held as close as the main one: what it shows is drawn this much larger than the
## same size, measured on the glass, would be on the main screen.
const NEARER := 1.3
## At rest it is drawn again this often, for what changes without waking the app (a label downloaded).
const _RESTING_REDRAW_S := 1.0

## How fast what moves by itself goes, as [Resting] sets it: still at 0, the lower screen is drawn one last time, then
## neither drawn nor copied until something wakes the app.
var pace := 1.0:
	set(value):
		pace = value
		_follow_pace()
## None until [method open]; on a device, there even without a second screen, never drawn then.
var viewport: SubViewport
## Laid out in px of the carousel's frame, as the main screen is: the frame whole, at its width or height.
var stage: Control
## Where the carousel's camera stands; it draws nothing itself, the parts placing their views through it.
var camera: Camera3D
var _sender: FrameSender
## The lower screen can be drawn on: always on a desktop, once the plugin gave its size on a device.
var _shown := false
var _resting_s := 0.0


func _ready() -> void:
	# On a device, the plugin shows it once a display for it is there, and none of this draws until then.
	if Android.is_available() or Diagnostics.flag("second-screen"):
		open()


## Opens the lower screen: its view, and on a device the plugin's display; on a desktop, a window of its own unless not
## [param windowed].
func open(windowed := true) -> void:
	viewport = SubViewport.new()
	viewport.disable_3d = true
	viewport.size_2d_override_stretch = true
	# Its top band is the main screen's.
	viewport.set_meta(ScreenLayout.STAGE_LOW, true)
	# Behind everything, as the carousel's: the games' views stand at depths below zero.
	var back := CanvasLayer.new()
	back.layer = -1
	var backdrop := Cyclorama.new()
	backdrop.frozen = true
	back.add_child(backdrop)
	viewport.add_child(back)
	stage = Control.new()
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	viewport.add_child(stage)
	camera = Camera3D.new()
	viewport.add_child(camera)
	add_child(viewport)
	add_to_group(Resting.PACED)
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if Android.is_available():
		_sender = FrameSender.new(viewport)
		add_child(_sender)
		Android.second_screen_changed.connect(_resize)
		Android.second_screen_touched.connect(_touched)
		Android.use_second_screen(true)
		return
	var size := _desktop_size()
	_fit(size, DisplayServer.screen_get_dpi())
	if windowed:
		var window := DesktopWindow.new(viewport, Vector2i(Vector2(size) * 0.5))
		window.touched.connect(_take)
		add_child(window)
		window.show()
	_show(true)


## Closes the lower screen, once what is on its stage was taken back.
func close() -> void:
	if not viewport:
		return
	_show(false)
	if Android.is_available():
		Android.use_second_screen(false)
		Android.second_screen_changed.disconnect(_resize)
		Android.second_screen_touched.disconnect(_touched)
	remove_from_group(Resting.PACED)
	for child in get_children():
		child.queue_free()
	viewport = null
	stage = null
	camera = null
	_sender = null


func is_shown() -> bool:
	return _shown


## Whether there is a lower screen to use, used or not: on a device, one of its own; on a desktop, once opened.
func is_available() -> bool:
	return Android.has_second_screen() if Android.is_available() else viewport != null


## Uses the lower screen or no more, as the settings were changed: on a device the plugin follows them itself.
func allow(allowed: bool) -> void:
	if Android.is_available():
		return
	if allowed and not viewport:
		open()
	elif not allowed:
		close()


## The canvas of a screen of [param size] px drawing [param scale] of its pixels for each px of the frame.
static func canvas_of(size: Vector2i, scale: float) -> Vector2i:
	return Vector2i((Vector2(size) / scale).round())


## How many of its pixels a lower screen of [param dpi] draws for each px of the frame: as many as the same size on the
## glass of the main screen, [param main_scale] pixels a px at [param main_dpi], [constant NEARER] times.
static func pixels_per_px(dpi: float, main_scale: float, main_dpi: float) -> float:
	return main_scale * dpi / main_dpi * NEARER


# Resting, it is drawn again now and then.
func _process(delta: float) -> void:
	if pace > 0.0 or not _shown:
		return
	_resting_s += delta
	if _resting_s >= _RESTING_REDRAW_S:
		_resting_s = 0.0
		_follow_pace()


## Sizes the view to [param size] px at [param dpi], its canvas in px of the frame.
func _fit(size: Vector2i, dpi: float) -> void:
	viewport.size = size
	var main_scale := ScreenLayout.pixel_scale(get_tree().root)
	viewport.size_2d_override = canvas_of(size, pixels_per_px(dpi, main_scale, DisplayServer.screen_get_dpi()))


## The desktop window's size: `--second-screen-size=WxH`, else the Thor's lower screen.
func _desktop_size() -> Vector2i:
	var asked := Diagnostics.argument("second-screen-size").split("x")
	if asked.size() == 2 and asked[0].is_valid_int() and asked[1].is_valid_int():
		return Vector2i(asked[0].to_int(), asked[1].to_int())
	return DESKTOP_SIZE


func _resize(surface: AndroidServices.SecondSurface) -> void:
	Diagnostics.trace("second screen", "%dx%d at %d dpi" % [surface.size.width, surface.size.height, surface.size.dpi] \
		if surface.has_size else "gone")
	if surface.has_size:
		# A display that tells no density is taken as dense as the main one.
		var dpi := surface.size.dpi if surface.size.dpi > 0 else DisplayServer.screen_get_dpi()
		_fit(Vector2i(surface.size.width, surface.size.height), dpi)
	_show(surface.has_size)


func _show(shown: bool) -> void:
	var changed := shown != _shown
	_shown = shown
	_follow_pace()
	if changed:
		shown_changed.emit(shown)


func _follow_pace() -> void:
	if not viewport:
		return
	if not _shown:
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if pace > 0.0 else SubViewport.UPDATE_ONCE
	if pace == 0.0 and _sender:
		_sender.last()


func _touched(touch: AndroidServices.Touch) -> void:
	var on_canvas := Vector2(touch.x, touch.y) * Vector2(viewport.size_2d_override) / Vector2(viewport.size)
	if touch.kind == &"moved":
		_take(TouchEvents.drag(touch.finger, on_canvas))
	else:
		_take(TouchEvents.press(touch.finger, on_canvas, touch.kind == &"pressed", touch.kind == &"canceled"))


func _take(event: InputEvent) -> void:
	viewport.push_input(event, true)
	if not viewport.is_input_handled():
		touched.emit(event)
