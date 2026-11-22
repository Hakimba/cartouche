// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.ServerKey
import app.cartouche.core.uri
import arrow.core.Some
import io.kotest.matchers.shouldBe
import org.junit.Test

class WriteAskTest {
    private val ps1 = uri("content://p/tree/ps1")
    private val ps2 = uri("content://p/tree/ps2")

    private fun key(id: Long) = ServerKey(PlatformId("psx"), id)

    @Test
    fun `games asked for one folder meanwhile wait under one picker, and all are asked once it answers`() {
        val ask = WriteAsk()
        val refused = mutableListOf<ServerKey>()
        ask.ask(ps1, listOf(key(1)), refused::addAll) shouldBe true
        ask.ask(ps1, listOf(key(2), key(3)), refused::addAll) shouldBe false
        refused shouldBe emptyList()
        ask.answered() shouldBe Some(ps1 to listOf(key(1), key(2), key(3)))
    }

    @Test
    fun `games waiting for another folder are given up as a new picker opens`() {
        val ask = WriteAsk()
        val refused = mutableListOf<ServerKey>()
        ask.ask(ps1, listOf(key(1)), refused::addAll)
        ask.ask(ps2, listOf(key(2)), refused::addAll) shouldBe true
        refused shouldBe listOf(key(1))
        ask.answered() shouldBe Some(ps2 to listOf(key(2)))
    }
}
