// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.search.Order
import arrow.core.firstOrNone
import io.kotest.matchers.collections.shouldBeSortedWith
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.list
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class ServerSearchTest {
    private val platforms = listOf("ps2", "snes", "gba").map(::PlatformId)
    private val shelf = DemoLibrary.server(platforms)
    private val start = DemoLibrary.downloads(shelf).downloads

    @Test
    fun `the index by state holds each game once, in the group of where it stands, the groups in their order`(): Unit = runBlocking {
        val keys = shelf.games.map { it.key }
        checkAll(Arb.list(Arb.element(keys), 0..6), Arb.list(Arb.element(keys), 0..6)) { asked, putIn ->
            val queued = asked.fold(start) { d, k -> d.ask(k) }
            val downloads = putIn.fold(queued.asked.take(1).fold(queued) { d, k -> d.progressed(k, 100) }) { d, k -> d.putIn(k) }
            platforms.forEach { platform ->
                val games = shelf.of(platform)
                val view = ServerSearch.finder(shelf, platform, downloads).index(Order.STATE)
                view.games shouldContainExactlyInAnyOrder games.indices.toList()
                view.groups.map { it.label } shouldBeSortedWith compareBy { ServerSearch.STATES.indexOf(it) }
                view.groups.forEachIndexed { at, group ->
                    val end = view.groups.drop(at + 1).firstOrNone().fold({ view.games.size }) { it.start }
                    view.games.subList(group.start, end).forEach { position ->
                        ServerSearch.stateOf(downloads.of(games[position].key)) shouldBe group.label
                    }
                }
            }
        }
    }
}
