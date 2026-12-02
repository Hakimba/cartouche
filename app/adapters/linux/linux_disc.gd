# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxDisc
extends RefCounted
## Extracts PlayStation/ISO9660 boot serials (`SYSTEM.CNF` `BOOT`/`BOOT2`) from `.iso` and
## uncompressed (stored-hunk) MAME v5 `.chd` disc images using on-demand file seeks.

const _BOOT_SERIAL_RE := "[A-Z]{4}[_-]\\d{3}\\.\\d{2}"
const _MAX_CHD_MAP_BYTES := 8 * 1024 * 1024

static var _boot_re := RegEx.create_from_string(_BOOT_SERIAL_RE)
static var _alnum_re := RegEx.create_from_string("[^A-Z0-9]+")
static var _hyphen_re := RegEx.create_from_string("^([A-Z]{4})(\\d{5})$")


static func normalize_serial(raw: String) -> String:
	return _alnum_re.sub(raw.to_upper(), "", true)


static func format_serial_hyphen(raw: String) -> String:
	var norm := normalize_serial(raw)
	var m := _hyphen_re.search(norm)
	if m:
		return "%s-%s" % [m.get_string(1), m.get_string(2)]
	return raw.strip_edges().to_upper().replace("_", "-").replace(".", "")


static func read_boot_serial(path: String) -> String:
	var ext := path.get_extension().to_lower()
	if ext == "iso":
		return _read_iso_boot_serial(path)
	if ext == "chd":
		return _read_chd_boot_serial(path)
	return ""


static func _read_iso_boot_serial(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var total := f.get_length()
	var sector := func(n: int) -> PackedByteArray:
		var pos := n * 2048
		if n < 0 or pos + 2048 > total:
			return PackedByteArray()
		f.seek(pos)
		return f.get_buffer(2048)
	var serial := _iso9660_boot_serial(sector)
	f.close()
	return serial


static func _read_chd_boot_serial(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var total := f.get_length()
	if total < 140:
		f.close()
		return ""
	var hdr := f.get_buffer(140)
	if _ascii(hdr, 0, 8) != "MComprHD" or _be32(hdr, 12) != 5:
		f.close()
		return ""
	var logical := _be64(hdr, 32)
	var hunk_size := _be32(hdr, 56)
	var body_len := _be32(hdr, 124)
	if hunk_size <= 0 or logical < hunk_size or body_len <= 0 or body_len > _MAX_CHD_MAP_BYTES:
		f.close()
		return ""
	if 140 + body_len > total:
		f.close()
		return ""
	var body := f.get_buffer(body_len)
	var parsed := _parse_chd_v5_map(hdr, body)
	if parsed.is_empty():
		f.close()
		return ""
	var sector := func(n: int) -> PackedByteArray:
		return _read_chd_sector(f, total, parsed, n)
	var serial := _iso9660_boot_serial(sector)
	f.close()
	return serial


static func _parse_chd_v5_map(hdr: PackedByteArray, body: PackedByteArray) -> Dictionary:
	var logical := _be64(hdr, 32)
	var hunk_size := _be32(hdr, 56)
	var hunks := int(float(logical) / float(hunk_size))
	var first_hunk := _be48(hdr, 128)
	var length_bits := hdr[136]
	var self_bits := hdr[137]
	var parent_bits := hdr[138]
	var pos := 0

	var lengths := PackedByteArray()
	lengths.resize(16)
	var node := 0
	while node < 16:
		var r0 := _read_bits(body, pos, 4)
		var length: int = r0[0]
		pos = r0[1]
		if length != 1:
			lengths[node] = length
			node += 1
			continue
		var r1 := _read_bits(body, pos, 4)
		var repeated: int = r1[0]
		pos = r1[1]
		var count := 1
		if repeated != 1:
			var r2 := _read_bits(body, pos, 4)
			count = r2[0] + 3
			pos = r2[1]
		for _k in count:
			if node < 16:
				lengths[node] = repeated
				node += 1

	var starts := PackedInt32Array()
	starts.resize(33)
	for i in 16:
		starts[lengths[i]] += 1
	var start := 0
	for length in range(32, 0, -1):
		var nxt := (start + starts[length]) >> 1
		starts[length] = start
		start = nxt
	var symbols := PackedInt32Array()
	symbols.resize(512)
	symbols.fill(-1)
	for symbol in 16:
		var code_len := lengths[symbol]
		if code_len >= 1 and code_len <= 8 and starts[code_len] < (1 << code_len):
			symbols[(1 << code_len) | starts[code_len]] = symbol
			starts[code_len] += 1

	var kinds := PackedByteArray()
	kinds.resize(hunks)
	var last := 0
	var repeat := 0
	for hunk in hunks:
		if repeat > 0:
			kinds[hunk] = last
			repeat -= 1
			continue
		var c0 := _huff_symbol(symbols, body, pos)
		var code: int = c0[0]
		pos = c0[1]
		if code < 0:
			return {}
		if code == 7 or code == 8:
			kinds[hunk] = last
			var c1 := _huff_symbol(symbols, body, pos)
			var count2: int = c1[0]
			pos = c1[1]
			if count2 < 0:
				return {}
			if code == 7:
				repeat = 2 + count2
			else:
				var c2 := _huff_symbol(symbols, body, pos)
				var count3: int = c2[0]
				pos = c2[1]
				if count3 < 0:
					return {}
				repeat = 2 + 16 + (count2 << 4) + count3
		else:
			kinds[hunk] = code
			last = code

	var hunk_start := PackedInt64Array()
	hunk_start.resize(hunks)
	var hunk_kind := PackedByteArray()
	hunk_kind.resize(hunks)
	var self_of := PackedInt32Array()
	self_of.resize(hunks)
	var offset := first_hunk
	var last_self := 0
	for hunk in hunks:
		var kind := kinds[hunk]
		hunk_start[hunk] = offset
		hunk_kind[hunk] = kind
		if kind in [0, 1, 2, 3]:
			var e0 := _read_bits(body, pos, length_bits)
			pos = e0[1] + 16
			offset += e0[0]
		elif kind == 4:
			pos += 16
			offset += hunk_size
		elif kind == 5:
			var e1 := _read_bits(body, pos, self_bits)
			last_self = e1[0]
			pos = e1[1]
		elif kind == 10:
			last_self += 1
		elif kind == 6:
			pos += parent_bits
		self_of[hunk] = last_self
	return {
		"hunk_size": hunk_size,
		"hunks": hunks,
		"hunk_start": hunk_start,
		"hunk_kind": hunk_kind,
		"self_of": self_of,
	}


static func _read_chd_sector(f: FileAccess, total_bytes: int, parsed: Dictionary, sector_idx: int) -> PackedByteArray:
	var hunk_size: int = parsed["hunk_size"]
	var hunks: int = parsed["hunks"]
	var hunk_kind: PackedByteArray = parsed["hunk_kind"]
	var hunk_start: PackedInt64Array = parsed["hunk_start"]
	var self_of: PackedInt32Array = parsed["self_of"]

	var byte_off := sector_idx * 2048
	var hunk := int(float(byte_off) / float(hunk_size))
	var offset_in := byte_off - hunk * hunk_size
	if hunk < 0 or hunk >= hunks or offset_in + 2048 > hunk_size:
		return PackedByteArray()
	var hops := 0
	while hunk_kind[hunk] in [5, 9, 10] and hops < 16:
		hunk = 0 if hunk_kind[hunk] == 9 else self_of[hunk]
		hops += 1
		if hunk < 0 or hunk >= hunks:
			return PackedByteArray()
	if hunk_kind[hunk] != 4:
		return PackedByteArray()
	var file_pos := hunk_start[hunk] + offset_in
	if file_pos < 0 or file_pos + 2048 > total_bytes:
		return PackedByteArray()
	f.seek(file_pos)
	return f.get_buffer(2048)


static func _iso9660_boot_serial(sector: Callable) -> String:
	var pvd: PackedByteArray = sector.call(16)
	if pvd.size() < 2048 or _ascii(pvd, 1, 6) != "CD001":
		return ""
	var root_sector := _le32(pvd, 156 + 2)
	var root_size := _le32(pvd, 156 + 10)
	if root_size <= 0 or root_size > 262144:
		return ""
	var directory := _read_sectors(sector, root_sector, root_size)
	var at := 0
	while at < directory.size():
		var length := directory[at]
		if length == 0:
			at = int(float(at) / 2048.0) * 2048 + 2048
			continue
		if at + 33 >= directory.size():
			break
		var name_len := directory[at + 32]
		if at + 33 + name_len > directory.size():
			break
		var name := _ascii(directory, at + 33, at + 33 + name_len).to_upper()
		var sep := name.find(";")
		if sep >= 0:
			name = name.substr(0, sep)
		if name == "SYSTEM.CNF":
			var extent := _le32(directory, at + 2)
			var size := mini(_le32(directory, at + 10), 65536)
			if size <= 0:
				return ""
			var cnf := _read_sectors(sector, extent, size)
			var m := _boot_re.search(_ascii(cnf, 0, cnf.size()))
			return m.get_string(0) if m else ""
		at += length
	return ""


static func _read_sectors(sector: Callable, start: int, size: int) -> PackedByteArray:
	var out := PackedByteArray()
	var i := 0
	var left := size
	while left > 0:
		var s: PackedByteArray = sector.call(start + i)
		if s.is_empty():
			return PackedByteArray()
		var take := mini(2048, left)
		if s.size() < take:
			return PackedByteArray()
		out.append_array(s.slice(0, take))
		left -= take
		i += 1
	return out


static func _bit(data: PackedByteArray, position: int) -> int:
	var index := position >> 3
	if index >= data.size():
		return 0
	return (data[index] >> (7 - (position & 7))) & 1


static func _read_bits(data: PackedByteArray, position: int, count: int) -> PackedInt32Array:
	var value := 0
	for i in count:
		value = (value << 1) | _bit(data, position + i)
	return PackedInt32Array([value, position + count])


static func _huff_symbol(symbols: PackedInt32Array, bits: PackedByteArray, position: int) -> PackedInt32Array:
	var code := 1
	var pos := position
	for _i in 8:
		code = (code << 1) | _bit(bits, pos)
		pos += 1
		if code < symbols.size() and symbols[code] >= 0:
			return PackedInt32Array([symbols[code], pos])
	return PackedInt32Array([-1, pos])


static func _ascii(data: PackedByteArray, from: int, to: int) -> String:
	var end := mini(to, data.size())
	if from >= end:
		return ""
	return data.slice(from, end).get_string_from_ascii()


static func _le32(data: PackedByteArray, at: int) -> int:
	return data[at] | (data[at + 1] << 8) | (data[at + 2] << 16) | (data[at + 3] << 24)


static func _be32(data: PackedByteArray, at: int) -> int:
	return (data[at] << 24) | (data[at + 1] << 16) | (data[at + 2] << 8) | data[at + 3]


static func _be48(data: PackedByteArray, at: int) -> int:
	var v := 0
	for i in 6:
		v = (v << 8) | data[at + i]
	return v


static func _be64(data: PackedByteArray, at: int) -> int:
	var v := 0
	for i in 8:
		v = (v << 8) | data[at + i]
	return v
