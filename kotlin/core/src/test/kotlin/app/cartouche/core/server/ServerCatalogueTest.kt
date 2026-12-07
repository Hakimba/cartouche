// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.FileName
import app.cartouche.core.Shipped
import app.cartouche.core.library.Coming
import app.cartouche.core.library.ConsoleVariant
import app.cartouche.core.library.Disc
import app.cartouche.core.library.game
import app.cartouche.core.library.listed
import app.cartouche.core.platforms.PlatformId
import arrow.core.None
import arrow.core.Some
import arrow.core.nonEmptyListOf
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.maps.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.long
import io.kotest.property.arbitrary.map
import io.kotest.property.arbitrary.set
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class ServerCatalogueTest {
    private val catalog = Shipped.catalog.copy(supported = setOf("gc", "snes", "ps2", "psp").map(::PlatformId).toSet())
    private val consoles = ServerConsoles.of(catalog)
    private val gc = RommPlatform(1, "ngc", "Nintendo GameCube", 2)
    private val snes = RommPlatform(2, "snes", "Super Nintendo", 1)
    private val sfam = RommPlatform(3, "sfam", "Super Famicom", 1)
    private val ws = RommPlatform(4, "ws", "ws", 1)
    private val threeDs = RommPlatform(5, "3ds", "Nintendo 3DS", 1)

    private fun rom(id: Long, platform: RommPlatform, name: String, changed: String = "2026-11-16T23:44:40+00:00") =
        RommRom(id, platform.id, name, 1_000, changed)

    @Test
    fun `several slugs are one console, and a console Cartouche does not take is kept as unsupported`() {
        consoles.of(snes) shouldBe ServerConsole.Known(PlatformId("snes"))
        consoles.of(sfam) shouldBe ServerConsole.Known(PlatformId("snes"))
        consoles.of(gc) shouldBe ServerConsole.Known(PlatformId("gc"))
        consoles.of(ws) shouldBe ServerConsole.Unsupported("ws", "ws")
        // Profiled, but no console model: not taken.
        consoles.of(threeDs) shouldBe ServerConsole.Unsupported("3ds", "Nintendo 3DS")
    }

    @Test
    fun `the shelf shows the games of Cartouche's consoles only, titled as the scan titles a file`() {
        val catalogue =
            ServerCatalogue(
                listOf(gc, snes, sfam, ws),
                listOf(
                    rom(1, gc, "Legend of Zelda, The - The Wind Waker (Europe) (En,Fr,De,Es,It).rvz"),
                    rom(2, snes, "Game A (USA).sfc"),
                    rom(3, sfam, "Game B (Japan).sfc"),
                    rom(4, ws, "Game C.ws"),
                ),
            )
        catalogue.read(consoles) shouldBe listOf(gc, snes, sfam)
        catalogue.shelf(consoles).games shouldContainExactlyInAnyOrder
            listOf(
                ServerGame(1, "The Legend of Zelda - The Wind Waker", PlatformId("gc"), listOf("Europe")),
                ServerGame(2, "Game A", PlatformId("snes"), listOf("USA")),
                ServerGame(3, "Game B", PlatformId("snes"), listOf("Japan")),
            )
    }

    @Test
    fun `a game kept as loose files on the server, its discs and their cue sheets, is one game led by its first disc`() {
        val ps2 = RommPlatform(6, "ps2", "PlayStation 2", 7)
        val catalogue =
            ServerCatalogue(
                listOf(ps2),
                listOf(
                    rom(10, ps2, "Saga (Europe) (Disc 2).cue"),
                    rom(11, ps2, "Saga (Europe) (Disc 1).bin"),
                    rom(12, ps2, "Saga (Europe) (Disc 2).bin"),
                    rom(13, ps2, "Saga (Europe) (Disc 1).cue"),
                    rom(14, ps2, "Saga (USA) (Disc 1).iso"),
                    rom(15, ps2, "Hunter (Europe).zip"),
                    rom(16, ps2, "Hunter (Europe).7z"),
                ),
            )
        catalogue.shelf(consoles).games.map { it.id to it.title } shouldBe
            listOf(13L to "Saga", 14L to "Saga", 15L to "Hunter", 16L to "Hunter")
        // The first disc's sheet leads, then its image, then the next disc's.
        catalogue.members(ServerKey(PlatformId("ps2"), 13)).toList() shouldBe listOf(13L, 11L, 10L, 12L)
        catalogue.members(ServerKey(PlatformId("ps2"), 15)).toList() shouldBe listOf(15L)
        val device = OnDevice(catalog, setOf(PlatformId("ps2")), Coming(emptySet()), emptyList())
        catalogue.downloads(consoles, device, emptyMap()).of(ServerKey(PlatformId("ps2"), 13)) shouldBe Fetch.OnServer
    }

    @Test
    fun `a game of the device is the server's game it was downloaded as, or the one with exactly its file's name and size`() {
        val ps2 = RommPlatform(6, "ps2", "PlayStation 2", 2)
        val catalogue = ServerCatalogue(listOf(ps2), listOf(rom(20, ps2, "Hunter (Europe).iso"), rom(21, ps2, "Saga (Europe).iso")))
        val platform = PlatformId("ps2")
        catalogue.keyOf(consoles, platform, FileName("Hunter (Europe).iso"), Some(1_000), emptyMap()) shouldBe Some(ServerKey(platform, 20))
        catalogue.keyOf(consoles, platform, FileName("Hunter (Europe).iso"), Some(999), emptyMap()) shouldBe None
        catalogue.keyOf(consoles, platform, FileName("Hunter (Europe).iso"), None, emptyMap()) shouldBe Some(ServerKey(platform, 20))
        catalogue.keyOf(consoles, platform, FileName("Hunter.iso"), Some(1_000), emptyMap()) shouldBe None
        val renamed = mapOf(ServerKey(platform, 21) to setOf(FileName("Saga.iso")))
        catalogue.keyOf(consoles, platform, FileName("Saga.iso"), Some(5), renamed) shouldBe Some(ServerKey(platform, 21))
    }

    @Test
    fun `a refresh asks each console's games from its newest known one on`() {
        val catalogue =
            ServerCatalogue(
                listOf(gc, snes),
                listOf(rom(1, gc, "a.iso", "2026-11-16T23:44:40+00:00"), rom(2, gc, "b.iso", "2026-11-17T01:00:00+01:00")),
            )
        catalogue.since(gc.id) shouldBe Some("2026-11-17T01:00:00+01:00")
        catalogue.since(snes.id) shouldBe None
    }

    @Test
    fun `a refresh keeps every game the server still has, changed ones as they are now, none it deleted nor of a console gone`(): Unit =
        runBlocking {
            val ids = Arb.long(1L..20L)
            val roms = Arb.list(ids.map { rom(it, gc, "old $it.iso") }, 0..15)
            checkAll(roms, Arb.list(ids.map { rom(it, gc, "new $it.iso") }, 0..15), Arb.set(ids, 0..20)) { old, changed, visible ->
                // The server no longer has the snes: its game goes, though its id is still listed.
                val before = ServerCatalogue(listOf(gc, snes), old.distinctBy { it.id } + rom(100, snes, "b.sfc"))
                val after = before.refreshed(listOf(gc), changed, visible + 100L)
                after.roms.map { it.id }.toSet() shouldBe (old.map { it.id } + changed.map { it.id }).toSet().intersect(visible)
                after.roms.forEach { kept -> if (changed.any { it.id == kept.id }) kept.fileName shouldBe "new ${kept.id}.iso" }
                after.roms.map { it.id } shouldBe after.roms.map { it.id }.distinct()
            }
        }

    @Test
    fun `a game already on the device is put in, by its file's name and size, another release apart, the others say why not`() {
        val psp = RommPlatform(6, "psp", "PSP", 1)
        val catalogue =
            ServerCatalogue(
                listOf(gc, snes, psp),
                listOf(
                    rom(1, gc, "Here (Europe).rvz"),
                    rom(2, gc, "Elsewhere (Europe).rvz"),
                    rom(3, gc, "Odd (Europe).xyz"),
                    rom(4, snes, "S (USA).sfc"),
                    rom(5, psp, "P (USA).iso"),
                    rom(6, gc, "Here (USA).rvz"),
                ),
            )
        val here = game("Here", "gc", nonEmptyListOf(Disc(None, listed("Here (Europe).rvz", size = Some(1_000)))))
        val sameNameOtherSize = game("Elsewhere", "gc", nonEmptyListOf(Disc(None, listed("Elsewhere (Europe).rvz", size = Some(5)))))
        val device =
            OnDevice(
                catalog,
                setOf(PlatformId("gc")),
                Coming(
                    setOf(
                        ConsoleVariant.entries.first {
                            it.platform == PlatformId("psp")
                        },
                    ),
                ),
                listOf(here, sameNameOtherSize),
            )
        catalogue.shelf(consoles).games.count { it.title == "Here" } shouldBe 2
        val downloads = catalogue.downloads(consoles, device, emptyMap())
        downloads.ended shouldContainExactly mapOf(ServerKey(PlatformId("gc"), 1) to Fetch.PutIn)
        downloads.unusable shouldContainExactly
            mapOf(
                ServerKey(PlatformId("gc"), 3) to Unusable.UnreadableFile(".xyz"),
                ServerKey(PlatformId("snes"), 4) to Unusable.ConsoleNotAdded,
                ServerKey(PlatformId("psp"), 5) to Unusable.ConsoleComing,
            )
    }

    @Test
    fun `a game of several files stays in the games once its folder is read again, by the names its files took`() {
        val folder = rom(1, gc, "Two Discs (Europe)").copy(multiFile = true)
        val catalogue = ServerCatalogue(listOf(gc), listOf(folder))
        val key = ServerKey(PlatformId("gc"), 1)
        val discs = listOf("Two Discs (Europe) (Disc 1).rvz", "Two Discs (Europe) (Disc 2).rvz").map(::FileName)
        val here = game("Two Discs", "gc", nonEmptyListOf(Disc(None, listed(discs[0].value, size = Some(400)))))
        val device = OnDevice(catalog, setOf(PlatformId("gc")), Coming(emptySet()), listOf(here))
        catalogue.downloads(consoles, device, mapOf(key to discs.toSet())).ended shouldContainExactly mapOf(key to Fetch.PutIn)
        // Its files deleted since, it is only on the server again.
        catalogue.downloads(consoles, device.copy(games = emptyList()), mapOf(key to discs.toSet())).ended shouldBe emptyMap()
    }

    @Test
    fun `the server's consoles are listed once each, their slugs' games added up, each where it stands for the player`() {
        val psp = RommPlatform(6, "psp", "PSP", 4)
        val empty = RommPlatform(7, "n64", "Nintendo 64", 0)
        val catalogue = ServerCatalogue(listOf(snes, gc, ws, sfam, psp, empty), emptyList())
        val pspModel = ConsoleVariant.entries.first { it.platform == PlatformId("psp") }
        val device = OnDevice(catalog, setOf(PlatformId("gc")), Coming(setOf(pspModel)), emptyList())
        catalogue.consoles(consoles, device) shouldBe
            listOf(
                ServerConsoleEntry(ServerConsole.Known(PlatformId("snes")), "snes", "Super Nintendo", 2, Standing.ADDABLE),
                ServerConsoleEntry(ServerConsole.Known(PlatformId("gc")), "ngc", "Nintendo GameCube", 2, Standing.ON_DEVICE),
                ServerConsoleEntry(ServerConsole.Unsupported("ws", "ws"), "ws", "ws", 1, Standing.UNSUPPORTED),
                ServerConsoleEntry(ServerConsole.Known(PlatformId("psp")), "psp", "PSP", 4, Standing.COMING),
            )
    }

    @Test
    fun `a stored catalogue reads back as it was`() {
        val catalogue = ServerCatalogue(listOf(gc), listOf(rom(1, gc, "a.iso").copy(multiFile = true)))
        ServerCatalogue.FORMAT.decode(ServerCatalogue.FORMAT.encode(catalogue)).shouldBeRight() shouldBe catalogue
    }
}
