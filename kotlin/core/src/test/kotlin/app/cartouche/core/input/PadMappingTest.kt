// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.input

import io.kotest.matchers.shouldBe
import org.junit.Test

class PadMappingTest {
    private val buttons =
        "a:b0,b:b1,x:b2,y:b3,back:b4,guide:b5,start:b6,leftstick:b7,rightstick:b8,leftshoulder:b9,rightshoulder:b10," +
            "dpup:b11,dpdown:b12,dpleft:b13,dpright:b14"

    @Test
    fun `a controller with gas and brake has its left trigger on the brake, though Godot numbers the gas first`() {
        PadMapping.of(listOf(0, 1, 11, 14, 22, 23, 15, 16)) shouldBe
            "$buttons,leftx:a0,lefty:a1,rightx:a2,righty:a3,lefttrigger:a5,righttrigger:a4"
    }

    @Test
    fun `a controller with left and right triggers keeps them in that order, and a hat before them takes no number`() {
        PadMapping.of(listOf(18, 17, 16, 15, 14, 13, 12, 11, 1, 0)) shouldBe
            "$buttons,leftx:a0,lefty:a1,rightx:a2,righty:a5,lefttrigger:a6,righttrigger:a7"
    }

    @Test
    fun `a trigger no axis carries is the key Android sends for it`() {
        PadMapping.of(listOf(0, 1, 11, 14)) shouldBe
            "$buttons,leftx:a0,lefty:a1,rightx:a2,righty:a3,lefttrigger:b15,righttrigger:b16"
    }

    @Test
    fun `a controller is named as Godot names it, by the hex codes of its name's first 16 characters`() {
        PadMapping.uid("Wireless Gamepad Pro") shouldBe "576972656c6573732047616d65706164"
        PadMapping.uid("Pad") shouldBe "506164"
    }
}
