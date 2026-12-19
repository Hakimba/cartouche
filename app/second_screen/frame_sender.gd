# SPDX-License-Identifier: GPL-3.0-or-later
class_name FrameSender
extends Node
## Sends the frames of a dual-screen device's lower screen to the plugin, which copies them onto its display: each
## frame drawn is read back from the GPU, at most 60 a second, and one more is sent once the view rests ([method last]).

## The lower screen shows 60 frames a second: the main one's frames past those are not sent. A little under a 60th, so
## a frame a little early is not dropped.
const FRAME_USEC := 15000
const _TRACED_EVERY := 120

var _view: SubViewport
## A frame is on its way back from the GPU: the next one waits for it.
var _reading := false
var _sent_usec := 0
## The view's last frame before it rests is still to be sent.
var _last := false
## Frames sent since the last trace, and the time their pixels took to come back from the GPU.
var _sent := 0
var _read_usec := 0


func _init(view: SubViewport) -> void:
	_view = view


func _enter_tree() -> void:
	RenderingServer.frame_post_draw.connect(_send)


func _exit_tree() -> void:
	RenderingServer.frame_post_draw.disconnect(_send)


## Whether a frame is sent now: the view drawn at each frame, or drawn once as it comes to rest ([param settling]),
## none on its way back ([param reading]), and [param since_usec] since the last one sent.
static func due(drawing: bool, settling: bool, reading: bool, since_usec: int) -> bool:
	if reading:
		return false
	return settling or (drawing and since_usec >= FRAME_USEC)


## The view is drawn once more before it rests: that frame is sent.
func last() -> void:
	_last = true


func _send() -> void:
	var now := Time.get_ticks_usec()
	var drawing := _view.render_target_update_mode == SubViewport.UPDATE_ALWAYS
	if not due(drawing, _last, _reading, now - _sent_usec):
		return
	if _last:
		_last = false
		# The view keeps saying it draws once after it did, its server alone turning it off.
		_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var device := RenderingServer.get_rendering_device()
	var texture := RenderingServer.texture_get_rd_texture(_view.get_texture().get_rid())
	var format := device.texture_get_format(texture).format
	if format not in [RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, RenderingDevice.DATA_FORMAT_R8G8B8A8_SRGB]:
		Diagnostics.trace("second screen", "format %d cannot be sent" % format)
		return
	var size := _view.size
	_reading = true
	_sent_usec = now
	device.texture_get_data_async(texture, 0, func(pixels: PackedByteArray) -> void:
		_reading = false
		_trace(Time.get_ticks_usec() - now)
		Android.draw_second_screen(pixels, size))


func _trace(read_usec: int) -> void:
	_sent += 1
	_read_usec += read_usec
	if _sent == _TRACED_EVERY:
		Diagnostics.trace("second screen", "%d frames read back in %.1f ms each" % [_sent, _read_usec / 1000.0 / _sent])
		_sent = 0
		_read_usec = 0
