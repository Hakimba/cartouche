// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.saves

import arrow.core.None
import arrow.core.Some
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.boolean
import io.kotest.property.arbitrary.enum
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class SaveAccessTest {
    private fun emulator(place: SavePlace) = EmulatorSaves("E", listOf("e.mu"), place, "E/saves")

    @Test
    fun `INV-01 only an emulator keeping its saves beside its games may write in the game's console folder`() = runBlocking<Unit> {
        checkAll(Arb.enum<SavePlace>()) { place ->
            SaveAccess.writesBesideGame(emulator(place)) shouldBe (place == SavePlace.NEXT_TO_GAME)
        }
    }

    @Test
    fun `the console folder is asked for until writable, server or not, and nothing else is ever asked for it`() = runBlocking<Unit> {
        val beside = emulator(SavePlace.NEXT_TO_GAME)
        checkAll(Arb.boolean(), Arb.boolean(), Arb.boolean()) { writable, picked, onServer ->
            SaveAccess.toAllow(beside, writable, picked, onServer) shouldBe
                (if (writable) None else Some(FolderToAllow.Console(beside)))
        }
    }

    @Test
    fun `an emulator's own saves folder is asked for only for a game the server syncs, until picked`() = runBlocking<Unit> {
        val own = emulator(SavePlace.FOLDER)
        checkAll(Arb.boolean(), Arb.boolean(), Arb.boolean()) { writable, picked, onServer ->
            SaveAccess.toAllow(own, writable, picked, onServer) shouldBe
                (if (onServer && !picked) Some(FolderToAllow.Saves(own)) else None)
        }
    }

    @Test
    fun `a locked emulator asks nothing and is never reached`() = runBlocking<Unit> {
        val locked = emulator(SavePlace.LOCKED)
        checkAll(Arb.boolean(), Arb.boolean(), Arb.boolean()) { writable, picked, onServer ->
            SaveAccess.toAllow(locked, writable, picked, onServer) shouldBe None
            SaveAccess.reached(locked, writable, picked) shouldBe false
        }
    }
}
