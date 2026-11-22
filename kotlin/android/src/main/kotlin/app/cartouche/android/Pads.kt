// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.view.InputDevice
import app.cartouche.core.input.PadMapping
import arrow.core.toOption

/** The controllers Android sees, as Godot names them. */
internal object Pads {
    /**
     * The mapping of the controller Godot knows as [guid] (see [PadMapping]); empty when none connected now has it.
     * Godot takes a device with buttons alone for a controller too, and a controller may be two devices of one name,
     * its buttons and its sticks: the one with the most axes tells them.
     */
    fun mapping(guid: String): String = InputDevice
        .getDeviceIds()
        .flatMap { InputDevice.getDevice(it).toOption().toList() }
        .filter {
            (it.supportsSource(InputDevice.SOURCE_JOYSTICK) || it.supportsSource(InputDevice.SOURCE_GAMEPAD)) &&
                PadMapping.uid(it.name) == guid
        }.map { device ->
            device.motionRanges
                .filter { it.isFromSource(InputDevice.SOURCE_JOYSTICK) || it.isFromSource(InputDevice.SOURCE_GAMEPAD) }
                .map { it.axis }
        }.maxByOrNull { it.size }
        .toOption()
        .fold({ "" }) { PadMapping.of(it) }
}
