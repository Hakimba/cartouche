// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.library

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.library.Disc
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.Library
import app.cartouche.core.library.ListedFile
import app.cartouche.core.platforms.PlatformId
import arrow.core.None
import arrow.core.Some
import arrow.core.nonEmptyListOf
import io.kotest.matchers.collections.shouldContain
import io.kotest.matchers.collections.shouldHaveSize
import io.kotest.matchers.shouldBe
import org.junit.Test
import java.io.File

class EsdeScannerTest {
    @Test
    fun `parses bundled esde_folders json with aliases and era years`() {
        val appDir = File(checkNotNull(System.getProperty("cartouche.app")) { "Run via Gradle" })
        val json = File(appDir, "data/esde_folders.json").readText()
        val cfg = EsdeConfig.parse(json)

        cfg.skipDirs shouldContain "bios"
        cfg.folderToPlatform["megadrive"] shouldBe "genesis"
        cfg.folderToPlatform["famicom"] shouldBe "nes"
        cfg.platforms["gb"]?.eraYear shouldBe 1989
        cfg.platforms["gb"]?.raConsoleId shouldBe 4
    }

    @Test
    fun `library withoutGames drops only specified ids`() {
        val fileA = ListedFile(FileName("Alpha.gb"), ContentUri.parse("content://a").getOrNull()!!, None, Some(32768L))
        val fileB = ListedFile(FileName("Beta.gb"), ContentUri.parse("content://b").getOrNull()!!, None, Some(32768L))
        val gA =
            Game(
                GameId("gb_a"),
                PlatformId("gb"),
                "Alpha",
                listOf("USA"),
                emptyList(),
                None,
                emptyList(),
                None,
                nonEmptyListOf(Disc(None, fileA)),
            )
        val gB =
            Game(
                GameId("gb_b"),
                PlatformId("gb"),
                "Beta",
                listOf("USA"),
                emptyList(),
                None,
                emptyList(),
                None,
                nonEmptyListOf(Disc(None, fileB)),
            )
        val lib = Library(games = listOf(gA, gB))

        val trimmed = lib.withoutGames(setOf(GameId("gb_a")))
        trimmed.games shouldHaveSize 1
        trimmed.games.first().id shouldBe GameId("gb_b")
    }
}
