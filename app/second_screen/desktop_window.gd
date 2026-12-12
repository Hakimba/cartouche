# SPDX-License-Identifier: GPL-3.0-or-later
class_name DesktopWindow
extends Window
## On a desktop, the window standing in for a dual-screen device's lower screen: the view shown whole and centred, the
## mouse (or a touch screen's fingers) on it told as that screen's touches.

## A finger on the lower screen, in px of its canvas.
signal touched(event: InputEvent)

var _view: SubViewport
var _picture := TextureRect.new()


func _init(view: SubViewport, size_px: Vector2i) -> void:
	_view = view
	title = "Cartouche: second screen"
	size = size_px
	# Its own window on the desktop, not one drawn inside the main one: set while it is not shown.
	visible = false
	force_native = true
	_picture.texture = view.get_texture()
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picture.gui_input.connect(_take)
	add_child(_picture)
	close_requested.connect(hide)


## [param event] on a picture of [param shown] px showing a view of [param view] px whole and centred, as a touch of
## that view's canvas of [param canvas] px; none for a button but the left one, or a mouse moved with none held.
static func touch_of(event: InputEvent, shown: Vector2, view: Vector2, canvas: Vector2) -> InputEvent:
	var scale := minf(shown.x / view.x, shown.y / view.y)
	var origin := (shown - view * scale) / 2.0
	var button := event as InputEventMouseButton
	var motion := event as InputEventMouseMotion
	var touch := event as InputEventScreenTouch
	var drag := event as InputEventScreenDrag
	if button and button.button_index == MOUSE_BUTTON_LEFT:
		return TouchEvents.press(0, (button.position - origin) / scale * canvas / view, button.pressed, false)
	if motion and motion.button_mask & MOUSE_BUTTON_MASK_LEFT:
		return TouchEvents.drag(0, (motion.position - origin) / scale * canvas / view)
	if touch:
		return TouchEvents.press(touch.index, (touch.position - origin) / scale * canvas / view, touch.pressed, touch.canceled)
	if drag:
		return TouchEvents.drag(drag.index, (drag.position - origin) / scale * canvas / view)
	return null


func _take(event: InputEvent) -> void:
	var touch := touch_of(event, _picture.size, Vector2(_view.size), Vector2(_view.size_2d_override))
	if touch:
		touched.emit(touch)
