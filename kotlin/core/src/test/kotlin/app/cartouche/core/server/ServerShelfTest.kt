// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.platforms.PlatformId
import io.kotest.matchers.collections.shouldBeSortedWith
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.list
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test
import java.text.Collator
import java.util.Locale

class ServerShelfTest {
    private val platforms = listOf("ps2", "gc", "gba", "snes", "nes").map(::PlatformId)

    @Test
    fun `a platform's shelf holds its games only, sorted as the games screen sorts titles`(): Unit = runBlocking {
        checkAll(Arb.list(Arb.element(platforms), 0..5)) { chosen ->
            val shelf = DemoLibrary.server(chosen.distinct())
            platforms.forEach { platform ->
                val shown = shelf.of(platform)
                shown.map { it.platform }.distinct() shouldBe if (platform in chosen) listOf(platform) else emptyList()
                shown shouldContainExactlyInAnyOrder shelf.games.filter { it.platform == platform }
                shown.map { it.title } shouldBeSortedWith Collator.getInstance(Locale.ROOT)
            }
        }
    }
}
