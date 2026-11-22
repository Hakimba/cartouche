# SPDX-License-Identifier: GPL-3.0-or-later
class_name QrCode
extends Control
## A QR code of [member text] (byte mode, error correction M, the smallest version that holds it, up to 10), on a white
## rounded square: a phone's camera opens the address it holds. Drawn once each time the text changes.

const _PADDING := 12.0
const _RADIUS := 14.0
## Error correction M, by version (index 0 unused): each block's error codewords, and how many blocks.
const _ECC_PER_BLOCK: Array[int] = [0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26]
const _BLOCKS: Array[int] = [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5]
const _BIGGEST := 10
## Error correction M's two format bits.
const _LEVEL_BITS := 0
const _PAD: Array[int] = [0xEC, 0x11]

var text := "":
	set(value):
		if value != text:
			text = value
			_dark = matrix(text)
			queue_redraw()

## The modules, row by row: true for dark; empty when the text is too long for version 10.
var _dark: Array[PackedByteArray] = []


func _draw() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color.WHITE
	box.set_corner_radius_all(roundi(_RADIUS))
	draw_style_box(box, Rect2(Vector2.ZERO, size))
	if _dark.is_empty():
		return
	var side := minf(size.x, size.y) - 2.0 * _PADDING
	var module := side / _dark.size()
	var ink := Backdrop.palette.ink
	for y in _dark.size():
		for x in _dark.size():
			if _dark[y][x]:
				draw_rect(Rect2(Vector2(_PADDING + x * module, _PADDING + y * module), Vector2.ONE * module).grow(0.25), ink)


## The modules of [param written]'s QR code, its least penalised mask applied.
static func matrix(written: String) -> Array[PackedByteArray]:
	var data := written.to_utf8_buffer()
	var version := 1
	while version <= _BIGGEST and _data_bits(version) < 4 + _count_bits(version) + 8 * data.size():
		version += 1
	if version > _BIGGEST or written.is_empty():
		return []
	var code := _Code.new(version)
	code.draw_codewords(_with_ecc(version, _codewords(version, data)))
	var mask := -1
	var least := INF
	for each in 8:
		var penalty := _penalty(code.masked(each))
		if penalty < least:
			least = penalty
			mask = each
	return code.masked(mask)


static func _count_bits(version: int) -> int:
	return 8 if version < 10 else 16


static func _raw_modules(version: int) -> int:
	var modules := (16 * version + 128) * version + 64
	if version >= 2:
		var aligned := floori(version / 7.0) + 2
		modules -= (25 * aligned - 10) * aligned - 55
		if version >= 7:
			modules -= 36
	return modules


static func _data_bits(version: int) -> int:
	return ((_raw_modules(version) >> 3) - _ECC_PER_BLOCK[version] * _BLOCKS[version]) * 8


## The data codewords: byte mode, the count, the bytes, the terminator, then padding.
static func _codewords(version: int, data: PackedByteArray) -> PackedByteArray:
	var bits: Array[int] = []
	_append(bits, 0b0100, 4)
	_append(bits, data.size(), _count_bits(version))
	for byte in data:
		_append(bits, byte, 8)
	var capacity := _data_bits(version)
	_append(bits, 0, mini(4, capacity - bits.size()))
	_append(bits, 0, (8 - bits.size() % 8) % 8)
	var words := PackedByteArray()
	for at in range(0, bits.size(), 8):
		var word := 0
		for bit in 8:
			word = word << 1 | bits[at + bit]
		words.append(word)
	var pads := 0
	while words.size() < capacity >> 3:
		words.append(_PAD[pads % 2])
		pads += 1
	return words


static func _append(bits: Array[int], value: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		bits.append((value >> i) & 1)


## The data split into blocks, each followed by its Reed-Solomon codewords, interleaved.
static func _with_ecc(version: int, data: PackedByteArray) -> PackedByteArray:
	var blocks := _BLOCKS[version]
	var ecc := _ECC_PER_BLOCK[version]
	var raw := _raw_modules(version) >> 3
	var short := blocks - raw % blocks
	var short_length := floori(float(raw) / blocks)
	var divisor := _divisor(ecc)
	var all: Array[PackedByteArray] = []
	var at := 0
	for i in blocks:
		var length := short_length - ecc + (0 if i < short else 1)
		var block := data.slice(at, at + length)
		at += length
		var remainder := _remainder(block, divisor)
		if i < short:
			block.append(0)
		block.append_array(remainder)
		all.append(block)
	var words := PackedByteArray()
	for i in all[0].size():
		for j in blocks:
			if i != short_length - ecc or j >= short:
				words.append(all[j][i])
	return words


static func _divisor(degree: int) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(degree)
	result[degree - 1] = 1
	var root := 1
	for i in degree:
		for j in degree:
			result[j] = _multiply(result[j], root)
			if j + 1 < degree:
				result[j] ^= result[j + 1]
		root = _multiply(root, 0x02)
	return result


static func _remainder(data: PackedByteArray, divisor: PackedByteArray) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(divisor.size())
	for byte in data:
		var factor := byte ^ result[0]
		result.remove_at(0)
		result.append(0)
		for i in divisor.size():
			result[i] ^= _multiply(divisor[i], factor)
	return result


## Multiplication in GF(2^8) modulo x^8 + x^4 + x^3 + x^2 + 1.
static func _multiply(x: int, y: int) -> int:
	var z := 0
	for i in range(7, -1, -1):
		z = (z << 1) ^ ((z >> 7) * 0x11D)
		z ^= ((y >> i) & 1) * x
	return z


## The usual penalty of a masked code: long runs in rows and columns, 2 × 2 blocks of one colour, and how far it is
## from as many dark modules as light ones. Any mask makes a valid code; a low penalty reads better.
static func _penalty(modules: Array[PackedByteArray]) -> float:
	var side := modules.size()
	var penalty := 0
	var dark := 0
	for a in side:
		for across: bool in [true, false]:
			var run := 0
			var last := -1
			for b in side:
				var here: int = modules[a][b] if across else modules[b][a]
				run = run + 1 if here == last else 1
				last = here
				if run == 5:
					penalty += 3
				elif run > 5:
					penalty += 1
		for b in side:
			dark += modules[a][b]
			if a + 1 < side and b + 1 < side and modules[a][b] == modules[a][b + 1] \
					and modules[a][b] == modules[a + 1][b] and modules[a][b] == modules[a + 1][b + 1]:
				penalty += 3
	var total := side * side
	return penalty + (ceili(absf(dark * 20.0 - total * 10.0) / total) - 1) * 10


## A code being made: its modules, and which are function patterns, which no mask touches.
class _Code:
	var side: int
	var version: int
	var modules: Array[PackedByteArray] = []
	var function: Array[PackedByteArray] = []

	func _init(of_version: int) -> void:
		version = of_version
		side = version * 4 + 17
		for y in side:
			var row := PackedByteArray()
			row.resize(side)
			modules.append(row)
			function.append(row.duplicate())
		for i in side:
			_put(6, i, i % 2 == 0)
			_put(i, 6, i % 2 == 0)
		for corner: Vector2i in [Vector2i(3, 3), Vector2i(side - 4, 3), Vector2i(3, side - 4)]:
			for dy in range(-4, 5):
				for dx in range(-4, 5):
					var x := corner.x + dx
					var y := corner.y + dy
					if x >= 0 and x < side and y >= 0 and y < side:
						_put(x, y, maxi(absi(dx), absi(dy)) not in [2, 4])
		var places := _alignment()
		for i in places.size():
			for j in places.size():
				var corner := (i == 0 and j == 0) or (i == 0 and j == places.size() - 1) or (i == places.size() - 1 and j == 0)
				if not corner:
					for dy in range(-2, 3):
						for dx in range(-2, 3):
							_put(places[i] + dx, places[j] + dy, maxi(absi(dx), absi(dy)) != 1)
		_format(0)
		if version >= 7:
			var remainder := version
			for i in 12:
				remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25)
			var bits := version << 12 | remainder
			for i in 18:
				var a := side - 11 + i % 3
				var b := floori(i / 3.0)
				_put(a, b, (bits >> i) & 1 == 1)
				_put(b, a, (bits >> i) & 1 == 1)

	func _alignment() -> Array[int]:
		if version == 1:
			return []
		var count := floori(version / 7.0) + 2
		var step := floori(float(version * 8 + count * 3 + 5) / (count * 4 - 4)) * 2
		var places: Array[int] = [6]
		var at := side - 7
		while places.size() < count:
			places.insert(1, at)
			at -= step
		return places

	func _put(x: int, y: int, dark: bool) -> void:
		modules[y][x] = int(dark)
		function[y][x] = 1

	## The format bits (error correction M and [param mask]), both copies, and the dark module.
	func _format(mask: int) -> void:
		var data := _LEVEL_BITS << 3 | mask
		var remainder := data
		for i in 10:
			remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537)
		var bits := (data << 10 | remainder) ^ 0x5412
		for i in 6:
			_put(8, i, (bits >> i) & 1 == 1)
		_put(8, 7, (bits >> 6) & 1 == 1)
		_put(8, 8, (bits >> 7) & 1 == 1)
		_put(7, 8, (bits >> 8) & 1 == 1)
		for i in range(9, 15):
			_put(14 - i, 8, (bits >> i) & 1 == 1)
		for i in 8:
			_put(side - 1 - i, 8, (bits >> i) & 1 == 1)
		for i in range(8, 15):
			_put(8, side - 15 + i, (bits >> i) & 1 == 1)
		_put(8, side - 8, true)

	## [param words] in the zigzag order, two columns at a time from the right, skipping the function patterns.
	func draw_codewords(words: PackedByteArray) -> void:
		var i := 0
		var right := side - 1
		while right >= 1:
			if right == 6:
				right = 5
			for vertical in side:
				for j in 2:
					var x := right - j
					var upward := ((right + 1) & 2) == 0
					var y := side - 1 - vertical if upward else vertical
					if not function[y][x] and i < words.size() * 8:
						modules[y][x] = (words[i >> 3] >> (7 - (i & 7))) & 1
						i += 1
			right -= 2

	## The modules with [param mask] applied and its format bits written.
	func masked(mask: int) -> Array[PackedByteArray]:
		_format(mask)
		var result: Array[PackedByteArray] = []
		for y in side:
			var row := modules[y].duplicate()
			for x in side:
				if not function[y][x] and _inverts(mask, x, y):
					row[x] ^= 1
			result.append(row)
		return result

	static func _inverts(mask: int, x: int, y: int) -> bool:
		match mask:
			0:
				return (x + y) % 2 == 0
			1:
				return y % 2 == 0
			2:
				return x % 3 == 0
			3:
				return (x + y) % 3 == 0
			4:
				return (floori(x / 3.0) + floori(y / 2.0)) % 2 == 0
			5:
				return x * y % 2 + x * y % 3 == 0
			6:
				return (x * y % 2 + x * y % 3) % 2 == 0
			_:
				return ((x + y) % 2 + x * y % 3) % 2 == 0
