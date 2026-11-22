# SPDX-License-Identifier: GPL-3.0-or-later
class_name ImageReader
extends Node
## Reads image files into textures without stalling a frame: each image is read, its mipmaps made
## and its colours laid out as the GPU takes them on a worker thread, as that takes tens of
## milliseconds on a handheld; textures are then sent to the GPU while a frame has spent less than
## [constant _SENDING_US] on them, every reader together, at least one a frame among them all. What is asked again, or cancelled, while it
## is read is dropped once read.

## The image asked for as [param key] is ready; [param texture] is none when it could not be read.
signal read(key: String, texture: Texture2D)

## How long a frame may spend sending textures, every reader together, before the rest wait for the next one, in
## microseconds: a row's worth of faces reach the screen in a few frames, not one each.
const _SENDING_US := 4000

## The frame the readers last sent textures in, and how long they spent on it.
static var _frame := -1
static var _spent_us := 0

var _next_ticket := 0
## The latest request of each key under way, as its ticket.
var _asked: Dictionary[String, int] = {}
var _tasks: Dictionary[int, int] = {}
var _waiting: Dictionary[String, Image] = {}


func _ready() -> void:
	set_process(false)


# Runs only while images wait for their texture.
func _process(_delta: float) -> void:
	if Engine.get_process_frames() != _frame:
		_frame = Engine.get_process_frames()
		_spent_us = 0
	# What waited may have been cancelled since.
	while not _waiting.is_empty() and _spent_us < _SENDING_US:
		var started := Time.get_ticks_usec()
		var key: String = _waiting.keys()[0]
		var image := _waiting[key]
		_waiting.erase(key)
		read.emit(key, ImageTexture.create_from_image(image))
		_spent_us += Time.get_ticks_usec() - started
	set_process(not _waiting.is_empty())


func _exit_tree() -> void:
	for task: int in _tasks.values():
		WorkerThreadPool.wait_for_task_completion(task)


## Starts reading the image at [param path] as [param key], instead of what was asked as it, made [param largest]
## pixels on its longer side at most when it is larger (0: as large as it is); [param title] says which in the traces.
func request(key: String, path: String, title: String, largest := 0) -> void:
	cancel(key)
	_next_ticket += 1
	_asked[key] = _next_ticket
	_tasks[_next_ticket] = WorkerThreadPool.add_task(_read.bind(key, path, title, largest, _next_ticket))


## Whether what is asked as [param key] is still to be told.
func is_reading(key: String) -> bool:
	return key in _asked or key in _waiting


## Whether nothing is still to be told.
func is_idle() -> bool:
	return _asked.is_empty() and _waiting.is_empty()


## Forgets what was asked as [param key]: nothing will be told of it.
func cancel(key: String) -> void:
	_asked.erase(key)
	_waiting.erase(key)


func cancel_all() -> void:
	_asked.clear()
	_waiting.clear()


## Runs on a worker thread; hands the image, or none, to the main thread.
func _read(key: String, path: String, title: String, largest: int, ticket: int) -> void:
	var started := Time.get_ticks_usec()
	var image := Image.load_from_file(path)
	if image and not image.is_empty():
		# Godot's renderer would turn three-byte colours into four on the main thread.
		if image.get_format() == Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGBA8)
		var longer := maxi(image.get_width(), image.get_height())
		if largest > 0 and longer > largest:
			var by := float(largest) / longer
			image.resize(maxi(1, roundi(image.get_width() * by)), maxi(1, roundi(image.get_height() * by)),
				Image.INTERPOLATE_CUBIC)
		image.generate_mipmaps()
		var elapsed := (Time.get_ticks_usec() - started) / 1000.0
		Diagnostics.trace("art", "%s read in %.1f ms" % [title, elapsed])
	else:
		image = null
		Diagnostics.trace("art", "%s: %s could not be read" % [title, path])
	_on_read.call_deferred(key, ticket, image)


func _on_read(key: String, ticket: int, image: Image) -> void:
	WorkerThreadPool.wait_for_task_completion(_tasks[ticket])
	_tasks.erase(ticket)
	if _asked.get(key, -1) != ticket:
		return
	_asked.erase(key)
	if image:
		_waiting[key] = image
		set_process(true)
	else:
		read.emit(key, null)
