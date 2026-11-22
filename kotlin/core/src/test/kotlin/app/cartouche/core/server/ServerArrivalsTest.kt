// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.Shipped
import app.cartouche.core.library.Coming
import app.cartouche.core.library.ConsoleVariant
import app.cartouche.core.platforms.PlatformId
import io.kotest.matchers.collections.shouldBeIn
import io.kotest.matchers.ints.shouldBeGreaterThan
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.bind
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.long
import io.kotest.property.arbitrary.map
import io.kotest.property.arbitrary.set
import io.kotest.property.arbitrary.subsequence
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class ServerArrivalsTest {
    private val catalog = Shipped.catalog.copy(supported = setOf("gc", "snes", "ps2", "psp").map(::PlatformId).toSet())
    private val consoles = ServerConsoles.of(catalog)

    /** Two slugs of one console, a console Cartouche does not take, and one coming. */
    private val servers =
        listOf(
            RommPlatform(1, "ngc", "Nintendo GameCube", 1),
            RommPlatform(2, "snes", "Super Nintendo", 1),
            RommPlatform(3, "sfam", "Super Famicom", 1),
            RommPlatform(4, "ws", "WonderSwan", 1),
            RommPlatform(5, "psp", "PSP", 1),
            RommPlatform(6, "ps2", "PlayStation 2", 1),
        )
    private val coming = Coming(setOf(ConsoleVariant.entries.first { it.platform == PlatformId("psp") }))

    /** Some of the server's consoles, each game on one of them. */
    private val catalogues: Arb<ServerCatalogue> =
        Arb.bind(Arb.subsequence(servers), Arb.set(Arb.long(1L..30L), 0..20)) { platforms, ids ->
            ServerCatalogue(
                platforms,
                platforms.flatMapIndexed {
                    i,
                    platform,
                    ->
                    ids.filter { it % platforms.size == i.toLong() }.map { rom(it, platform) }
                },
            )
        }

    private fun rom(id: Long, platform: RommPlatform) = RommRom(id, platform.id, "$id.iso", 1, "")

    private val devices: Arb<OnDevice> =
        Arb.subsequence(listOf("gc", "snes", "ps2").map(::PlatformId)).map { OnDevice(catalog, it.toSet(), coming, emptyList()) }

    private fun addable(catalogue: ServerCatalogue, device: OnDevice): Set<PlatformId> = catalogue
        .consoles(consoles, device)
        .filter { it.standing == Standing.ADDABLE }
        .map { it.console }
        .filterIsInstance<ServerConsole.Known>()
        .mapTo(HashSet()) { it.platform }

    private fun shown(catalogue: ServerCatalogue, device: OnDevice): Set<ServerKey> =
        catalogue.keys(consoles).filterTo(HashSet()) { it.platform in device.added }

    @Test
    fun `a read marks exactly the games it brought to the device's consoles and the consoles it brought that can be added`() =
        runBlocking<Unit> {
            var games = 0
            var found = 0
            checkAll(catalogues, catalogues, devices) { before, after, device ->
                val marks = ServerArrivals().after(before, after, consoles, device)
                val brought = shown(after, device) - before.keys(consoles)
                marks.unseen shouldBe if (before == ServerCatalogue()) emptySet() else brought
                marks.announced shouldBe marks.unseen
                val known = before.consoles(consoles, device).map { it.console }.filterIsInstance<ServerConsole.Known>().map { it.platform }
                marks.consoles shouldBe if (before == ServerCatalogue()) emptySet() else addable(after, device) - known.toSet()
                if (marks.unseen.isNotEmpty()) games++
                if (marks.consoles.isNotEmpty()) found++
            }
            games shouldBeGreaterThan 5
            found shouldBeGreaterThan 5
        }

    @Test
    fun `marks only ever name games the catalogue still has on a console of the device, and consoles that can be added`() =
        runBlocking<Unit> {
            checkAll(
                catalogues,
                Arb.list(Arb.bind(catalogues, devices) { catalogue, device -> catalogue to device }, 1..5),
            ) { first, reads ->
                reads.fold(first to ServerArrivals()) { (before, marks), (after, device) ->
                    val now = marks.after(before, after, consoles, device)
                    now.unseen.forEach { it shouldBeIn shown(after, device) }
                    now.announced.forEach { it shouldBeIn shown(after, device) }
                    now.consoles.forEach { it shouldBeIn addable(after, device) }
                    // What was new and is still there stays new.
                    (marks.unseen intersect shown(after, device)).forEach { it shouldBeIn now.unseen }
                    after to now
                }
            }
        }

    @Test
    fun `the first read after a pairing marks nothing`() = runBlocking<Unit> {
        checkAll(catalogues, devices) { after, device ->
            ServerArrivals().after(ServerCatalogue(), after, consoles, device) shouldBe ServerArrivals()
        }
    }

    @Test
    fun `a box passed, a shelf opened and the server's consoles opened each clear their own mark only`() = runBlocking<Unit> {
        checkAll(catalogues, catalogues, devices, Arb.int(0..5)) { before, after, device, pick ->
            val marks = ServerArrivals().after(before, after, consoles, device)
            marks.unseen.forEach { game ->
                marks.left(game) shouldBe marks.copy(unseen = marks.unseen - game)
            }
            val platform = listOf("gc", "snes", "ps2", "psp", "ws", "nes").map(::PlatformId)[pick]
            marks.shelfOpened(platform) shouldBe marks.copy(announced = marks.announced.filter { it.platform != platform }.toSet())
            marks.consolesOpened() shouldBe marks.copy(consoles = emptySet())
        }
    }
}
