// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.library

import app.cartouche.core.FileName
import arrow.core.None
import arrow.core.Option
import arrow.core.Some

/**
 * The name a downloaded file has in a console's folder until the player puts it in their games: its own name and
 * [SUFFIX]. A scan never takes such a file for a game, so a download that is partial, unchecked or not put in yet never
 * shows on the shelf; putting it in renames it to its own name.
 */
public object Arriving {
    public const val SUFFIX: String = ".ready"

    public fun nameOf(name: FileName): FileName = FileName(name.value + SUFFIX)

    public fun isArriving(name: FileName): Boolean = name.value.endsWith(SUFFIX, ignoreCase = true)

    /** The file name of [raw], as a server lists it, when it can be written as it is next to the player's games. */
    public fun safeName(raw: String): Option<FileName> = if (raw.isBlank() ||
        raw.any { it in FORBIDDEN || it.isISOControl() } ||
        raw.startsWith('.') ||
        raw.trimEnd(' ', '.') != raw ||
        isArriving(FileName(raw)) ||
        (raw + SUFFIX).encodeToByteArray().size > LONGEST_BYTES
    ) {
        None
    } else {
        Some(FileName(raw))
    }

    /** Separators, and the characters FAT and exFAT storage refuse in a name. */
    private const val FORBIDDEN = "/\\:*?\"<>|"

    /** The longest file name most file systems take, in bytes. */
    private const val LONGEST_BYTES = 255
}
