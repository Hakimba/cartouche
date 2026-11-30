# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShellFinish
extends RefCounted
## How a cartridge's shell is painted: one of [constant COLOURS], plain or with metallic flake in the paint
## (flake.gdshader), or a colour of the user's own ([constant CUSTOM], [member rgb]). The original is the model's own
## shell, as its scene paints it, which no flake is added to. A value, never changed once made; kept per game by
## [ShellColours].

const ORIGINAL := &"original"
## The colour the user mixes, red, green and blue; last of the chooser's.
const CUSTOM := &"custom"
## The custom colour until the user mixes one.
const MIXED := Color8(122, 40, 200)
## Each colour as the shell shows it under the carousel's light; the original's is only its swatch, the model keeping
## its own. Their order is the chooser's.
const COLOURS: Dictionary[StringName, Color] = {
	&"original": Color(0.655, 0.659, 0.667),
	&"gold": Color(0.80, 0.61, 0.30),
	&"silver": Color(0.72, 0.73, 0.76),
	&"black": Color(0.06, 0.06, 0.07),
	&"white": Color(0.88, 0.88, 0.86),
	&"red": Color(0.72, 0.08, 0.09),
	&"orange": Color(0.90, 0.38, 0.06),
	&"yellow": Color(0.92, 0.78, 0.10),
	&"green": Color(0.10, 0.50, 0.20),
	&"turquoise": Color(0.08, 0.58, 0.62),
	&"blue": Color(0.10, 0.24, 0.72),
	&"purple": Color(0.45, 0.15, 0.62),
	&"pink": Color(0.92, 0.40, 0.62),
	&"custom": MIXED,
}
## How much darker than the paint a shell's grooves and seams are.
const GROOVE_DARKER := 0.3

var colour: StringName = ORIGINAL
var flake := false
## The custom colour, whole steps of 1/255 in each of red, green and blue, so it reads back as it was written.
var rgb := MIXED


func _init(chosen: StringName = ORIGINAL, flaked := false, mixed := MIXED) -> void:
	colour = chosen if chosen in COLOURS else ORIGINAL
	flake = flaked and colour != ORIGINAL
	rgb = Color8(mixed.r8, mixed.g8, mixed.b8)


## The colours, in the chooser's order.
static func ids() -> Array[StringName]:
	return COLOURS.keys()


## The name of colour [param id], in the language shown.
static func name_of(id: StringName) -> String:
	match id:
		&"gold":
			return TranslationServer.translate("Gold")
		&"silver":
			return TranslationServer.translate("Silver")
		&"black":
			return TranslationServer.translate("Black")
		&"white":
			return TranslationServer.translate("White")
		&"red":
			return TranslationServer.translate("Red")
		&"orange":
			return TranslationServer.translate("Orange")
		&"yellow":
			return TranslationServer.translate("Yellow")
		&"green":
			return TranslationServer.translate("Green")
		&"turquoise":
			return TranslationServer.translate("Turquoise")
		&"blue":
			return TranslationServer.translate("Blue")
		&"purple":
			return TranslationServer.translate("Purple")
		&"pink":
			return TranslationServer.translate("Pink")
		&"custom":
			return TranslationServer.translate("Custom")
	return TranslationServer.translate("Original")


func is_original() -> bool:
	return colour == ORIGINAL


func equals(other: ShellFinish) -> bool:
	return other != null and colour == other.colour and flake == other.flake and (colour != CUSTOM
		or rgb.to_html(false) == other.rgb.to_html(false))


## The same colour, with flake or without.
func with_flake(on: bool) -> ShellFinish:
	return ShellFinish.new(colour, on, rgb)


## Its colour (a custom one with its hex code) and, with flake, its finish, as the chooser names it.
func described() -> String:
	var named := name_of(colour)
	if colour == CUSTOM:
		named = "%s · #%s" % [named, rgb.to_html(false).to_upper()]
	if flake:
		return "%s · %s" % [named, TranslationServer.translate("Metallic flake")]
	return named


func paint() -> Color:
	return rgb if colour == CUSTOM else COLOURS[colour]


## The parameters of flake.gdshader that paint this finish: a lacquered plastic, or a satin metallic plastic, its
## flakes sparkling in it, under the faint gloss of a moulded surface.
func parameters() -> Dictionary[StringName, Variant]:
	if flake:
		return {&"albedo": paint(), &"metallic": 0.85, &"roughness": 0.42, &"clearcoat": 0.25,
			&"clearcoat_roughness": 0.3, &"flake": 1.0}
	return {&"albedo": paint(), &"metallic": 0.0, &"roughness": 0.5, &"clearcoat": 0.3,
		&"clearcoat_roughness": 0.3, &"flake": 0.0}


func to_dict() -> Dictionary:
	if colour == CUSTOM:
		return {"colour": String(colour), "flake": flake, "rgb": rgb.to_html(false)}
	return {"colour": String(colour), "flake": flake}


## The finish [param data] says; the original for anything it does not make sense of.
static func from_dict(data: Variant) -> ShellFinish:
	if not data is Dictionary:
		return ShellFinish.new()
	var fields: Dictionary = data
	var stored: Variant = fields.get("flake", false)
	var flaked: bool = stored is bool and stored
	var code := str(fields.get("rgb", ""))
	var mixed := Color.html(code) if code.length() == 6 and Color.html_is_valid(code) else MIXED
	return ShellFinish.new(StringName(str(fields.get("colour", ""))), flaked, mixed)
