// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.saves

import arrow.core.None
import arrow.core.Option
import arrow.core.Some

/** A folder the player is asked to let Cartouche write in, just before a game's launch, so its saves are kept. */
public sealed interface FolderToAllow {
    public val emulator: EmulatorSaves

    /** The game's console folder: its emulator writes the saves beside the game, which it may do only through Cartouche. */
    public data class Console(override val emulator: EmulatorSaves) : FolderToAllow

    /** The emulator's own saves folder ([EmulatorSaves.folder]), which Cartouche reads and writes to sync them. */
    public data class Saves(override val emulator: EmulatorSaves) : FolderToAllow
}

/** Who may write a game's saves, and what Cartouche asks of the player first (INV-01). */
public object SaveAccess {
    /**
     * Whether a launch hands [emulator] write access to the game's console folder: only an emulator that keeps its
     * saves beside its games, which it cannot write otherwise.
     */
    public fun writesBesideGame(emulator: EmulatorSaves): Boolean = emulator.place == SavePlace.NEXT_TO_GAME

    /** Whether Cartouche reaches [emulator]'s saves: the console folder writable, or its saves folder picked. */
    public fun reached(emulator: EmulatorSaves, consoleWritable: Boolean, savesFolderPicked: Boolean): Boolean = when (emulator.place) {
        SavePlace.NEXT_TO_GAME -> consoleWritable
        SavePlace.FOLDER -> savesFolderPicked
        SavePlace.LOCKED -> false
    }

    /**
     * The folder to ask for before a game is launched with [emulator], none once given: the console's folder whatever
     * the server, as the emulator writes no save without it; the emulator's saves folder only for a game the paired
     * server syncs ([onServer]), as the emulator keeps its saves there without Cartouche.
     */
    public fun toAllow(
        emulator: EmulatorSaves,
        consoleWritable: Boolean,
        savesFolderPicked: Boolean,
        onServer: Boolean,
    ): Option<FolderToAllow> = when {
        reached(emulator, consoleWritable, savesFolderPicked) -> None
        emulator.place == SavePlace.NEXT_TO_GAME -> Some(FolderToAllow.Console(emulator))
        emulator.place == SavePlace.FOLDER && onServer -> Some(FolderToAllow.Saves(emulator))
        else -> None
    }
}
