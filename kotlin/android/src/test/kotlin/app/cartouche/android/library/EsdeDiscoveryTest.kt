// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.library

import android.provider.DocumentsContract.Document
import app.cartouche.android.storage.Folders
import app.cartouche.android.storage.TREE
import app.cartouche.android.storage.installDocuments
import app.cartouche.android.storage.rows
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.collections.shouldContain
import io.kotest.matchers.collections.shouldContainAll
import io.kotest.matchers.shouldBe
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.io.File

@RunWith(RobolectricTestRunner::class)
class EsdeDiscoveryTest {
    private val context = RuntimeEnvironment.getApplication()

    private fun loadEsdeAndCatalog(): Pair<EsdeConfig, Catalog> {
        val appDir = File(checkNotNull(System.getProperty("cartouche.app")) { "Run via Gradle" })
        val cfg = EsdeConfig.parse(File(appDir, "data/esde_folders.json").readText())
        val profilesText = File(appDir, "data/platforms/profiles.json").readText()
        val defsDir = File(appDir, "data/platforms/daijishou")
        val sources =
            defsDir
                .listFiles { _, name -> name.endsWith(".json") }
                .orEmpty()
                .sortedBy { it.name }
                .map { DefinitionSource(it.name, it.readText()) }
        val catalog =
            Catalog.parse(
                sources,
                DefinitionSource("profiles.json", profilesText),
                setOf(PlatformId("psp"), PlatformId("snes"), PlatformId("gb")),
            )
        return cfg to catalog
    }

    @Test
    fun `discovers nested snes folder even when top-level psp folder also matches`() {
        val (cfg, catalog) = loadEsdeAndCatalog()
        installDocuments { folder ->
            when (folder) {
                "root" ->
                    rows(
                        listOf("root/PSP", "PSP", Document.MIME_TYPE_DIR, null),
                        listOf("root/ROMs", "ROMs", Document.MIME_TYPE_DIR, null),
                        listOf("root/ES-DE", "ES-DE", Document.MIME_TYPE_DIR, null),
                    )
                "root/ROMs" ->
                    rows(
                        listOf("root/ROMs/snes", "snes", Document.MIME_TYPE_DIR, null),
                    )
                "root/ES-DE" ->
                    rows(
                        listOf("root/ES-DE/ROMs", "ROMs", Document.MIME_TYPE_DIR, null),
                    )
                "root/ES-DE/ROMs" ->
                    rows(
                        listOf("root/ES-DE/ROMs/Game Boy", "Game Boy", Document.MIME_TYPE_DIR, null),
                    )
                else -> rows()
            }
        }
        val folders = Folders(context)
        folders.keepAccess(android.net.Uri.parse(TREE.value)).shouldBeRight()
        val found = EsdeScanner.discoverCandidates(folders, listOf(TREE), cfg, catalog)
        found.map { it.platformId.value } shouldContainAll listOf("psp", "snes", "gb")
    }

    @Test
    fun `matches space-separated aliases like Super Nintendo and direct snes root`() {
        val (cfg, catalog) = loadEsdeAndCatalog()
        cfg.matchPlatform("Super Nintendo") shouldBe "snes"
        cfg.matchPlatform("Super Famicom") shouldBe "snes"
        cfg.matchPlatform("SNES") shouldBe "snes"

        installDocuments { folder ->
            when (folder) {
                "root" -> rows(listOf("root/Super Mario World.sfc", "Super Mario World.sfc", "application/octet-stream", 524288L))
                else -> rows()
            }
        }
        val snesTree = app.cartouche.android.storage.cardTree("snes")
        val folders = Folders(context)
        folders.keepAccess(snesTree).shouldBeRight()
        val snesUri = app.cartouche.core.uri(snesTree.toString())
        val found = EsdeScanner.discoverCandidates(folders, listOf(snesUri), cfg, catalog)
        found.map { it.platformId.value } shouldContain "snes"
    }
}
