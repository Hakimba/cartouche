# SPDX-License-Identifier: GPL-3.0-or-later
@abstract
class_name NewMarks
extends Node
## What is new to the player, each thing by its key in its row: a game of the library ([NewGames]) or of the server
## ([NewServerGames]), over which [NewGameDots] draws its dot.

## The marks shown changed.
signal changed


## Whether something is new.
@abstract func has_new() -> bool


## Whether the thing of [param key] is new.
@abstract func is_new(key: String) -> bool
