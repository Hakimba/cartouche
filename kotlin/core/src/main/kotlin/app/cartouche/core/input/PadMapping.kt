// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.input

/**
 * A controller's mapping, in the controller database's words, that keeps each button as Android names it and gives
 * each stick and trigger its own name. Godot numbers a controller's axes in the order of Android's axis codes, which
 * differs between controllers: one with gas and brake has its right trigger before its left, one with left and right
 * triggers the other way round.
 */
public object PadMapping {
    // Android's axis codes (MotionEvent.AXIS_*).
    private const val X = 0
    private const val Y = 1
    private const val Z = 11
    private const val RX = 12
    private const val RY = 13
    private const val RZ = 14
    private const val LTRIGGER = 17
    private const val RTRIGGER = 18
    private const val GAS = 22
    private const val BRAKE = 23
    private const val HAT_X = 15
    private const val HAT_Y = 16

    /** Godot's buttons in the order Godot numbers Android's buttons: each one stays what Android says it is. */
    private val BUTTONS =
        listOf(
            "a",
            "b",
            "x",
            "y",
            "back",
            "guide",
            "start",
            "leftstick",
            "rightstick",
            "leftshoulder",
            "rightshoulder",
            "dpup",
            "dpdown",
            "dpleft",
            "dpright",
        )

    /** Each stick's and trigger's name, with the axis codes that carry it, the most usual first. */
    private val AXES =
        listOf(
            "leftx" to listOf(X),
            "lefty" to listOf(Y),
            "rightx" to listOf(Z, RX),
            "righty" to listOf(RZ, RY),
            "lefttrigger" to listOf(LTRIGGER, BRAKE),
            "righttrigger" to listOf(RTRIGGER, GAS),
        )

    /** Godot's buttons for a trigger Android sends as a key (KEYCODE_BUTTON_L2 and R2), in Godot's numbering. */
    private val TRIGGER_BUTTONS = listOf("lefttrigger" to 15, "righttrigger" to 16)

    /**
     * The mapping's buttons and axes for a controller with [axes] (its Android axis codes, in any order): each axis by
     * its place in Godot's numbering, where the hat is not an axis. A trigger no axis carries is its key, as some
     * controllers send it.
     */
    public fun of(axes: Collection<Int>): String {
        val numbered = axes.filter { it != HAT_X && it != HAT_Y }.distinct().sorted()
        val buttons = BUTTONS.mapIndexed { index, name -> "$name:b$index" }
        val carried =
            AXES
                .flatMap { (name, codes) ->
                    codes.filter { it in numbered }.take(1).map { name to "$name:a${numbered.indexOf(it)}" }
                }.toMap()
        val keys = TRIGGER_BUTTONS.filter { (name, _) -> name !in carried }.map { (name, button) -> "$name:b$button" }
        return (buttons + carried.values + keys).joinToString(",")
    }

    /** How Godot names a controller Android tells it of: the hex codes of its name's first 16 characters. */
    public fun uid(name: String): String = name.take(16).map { "%02x".format(it.code and 0xff) }.joinToString("")
}
