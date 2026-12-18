// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import app.cartouche.core.library.ArtSource
import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.OnDevice
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.settings.Settings
import app.cartouche.core.shelves.Selection
import app.cartouche.core.shelves.Shelves
import app.cartouche.wire.Sent
import app.cartouche.wire.sent
import arrow.core.Some
import io.kotest.assertions.assertSoftly
import io.kotest.assertions.withClue
import io.kotest.matchers.shouldBe
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import org.junit.Test
import java.io.File

/**
 * Without the plugin (the Godot editor, a desktop run), the GDScript adapter answers with
 * `app/dev/demo/desktop.json`: the catalog, a demo library and a fresh install's settings exactly as the plugin sends them;
 * its made-up game server in `app/dev/demo/server.json`.
 */
class DesktopDemoTest {
    private val app = File(checkNotNull(System.getProperty("cartouche.app")) { "Run the tests through Gradle" })

    @Test
    fun `the desktop demo is the catalog and the demo library as the plugin sends them`() {
        val catalog = ShippedApp.catalog
        val coming = ShippedApp.coming
        val desktopCatalog = catalog.copy(platforms = catalog.platforms.filter { it.id in catalog.supported })

        fun library(platforms: List<PlatformId>): JsonElement = DemoLibrary.of(DESKTOP_GAMES, platforms).let {
            Json.parseToJsonElement(jsonOf(it.sent(0, Shelves.of(it, platforms, Selection()), catalog)))
        }
        // One of each answer that crosses the wire and that no other example holds, as the plugin writes it.
        val shown = catalog.offered.map { it.platform }.filter { it !in coming }
        val demo = DemoLibrary.of(3, shown)
        val sentDemo = demo.sent(0, Shelves.of(demo, shown, Selection()), catalog)
        val (first, second) = demo.games.take(2)
        val arrivals = Sent.Arrivals(listOf(first.id.value), mapOf(first.platform.value to listOf(first.id.value)))
        val art = Sent.Art(first.id.value, "/demo/${first.id.value}.jpg")
        val expected =
            buildJsonObject {
                put("catalog", Json.parseToJsonElement(jsonOf(desktopCatalog.sent(coming))))
                put("library", library(catalog.offered.map { it.platform }.filter { it !in coming }))
                put("library_with_coming", library(catalog.offered.map { it.platform }))
                // The settings of a fresh install, as the plugin sends them: the desktop's until changed.
                put("settings", Json.parseToJsonElement(jsonOf(Settings().sent(firstLaunch = false))))
                put("refresh_answer", Json.parseToJsonElement(jsonOf(Sent.RefreshAnswer(arrivals, Some(sentDemo)))))
                put(
                    "scan_answer",
                    Json.parseToJsonElement(jsonOf(Sent.ScanAnswer(sentDemo, Sent.ScanReport(30, 840), arrivals))),
                )
                put(
                    "art_change",
                    Json.parseToJsonElement(jsonOf(Sent.ArtChange(Sent.ArtProgress(1, 30), Some(art), listOf(second.id.value)))),
                )
                put(
                    "label_variant",
                    Json.parseToJsonElement(
                        jsonOf(Sent.LabelVariant(Some(first.id.value), "Europe", ArtSource.SCREENSCRAPER, "ScreenScraper", Some(art.path))),
                    ),
                )
                put("battery", Json.parseToJsonElement(jsonOf(Sent.Battery(Some(100), plugged = true))))
            }
        // The made-up server, its downloads and its search ([ServerRecord]): one line, as `views.json` of real boxes.
        val server =
            DemoLibrary.server(shown).let { shelf ->
                val nothingAdded = OnDevice(catalog, emptySet(), coming, emptyList())
                val consoles =
                    ServerCatalogue(
                        DemoLibrary.serverPlatforms(shelf, catalog, coming),
                    ).consoles(ServerConsoles.of(catalog), nothingAdded)
                ServerRecord.of(shelf, DemoLibrary.downloads(shelf), consoles)
            }
        assertSoftly {
            fixture("desktop.json", expected, PRETTY.encodeToString(JsonElement.serializer(), expected))
            fixture("server.json", server, server.toString())
        }
    }

    /** `app/dev/demo/[name]` holds [expected]; when it does not, [text] is written in the build folder to replace it. */
    private fun fixture(name: String, expected: JsonElement, text: String) {
        val fixture = File(app, "dev/demo/$name")
        val found = if (fixture.exists()) Json.parseToJsonElement(fixture.readText()) else JsonObject(emptyMap())
        val update = File(checkNotNull(System.getProperty("cartouche.build")), name)
        if (found != expected) update.writeText(text + "\n")
        withClue("Out of date: copy $update to app/dev/demo/$name") { found shouldBe expected }
    }

    private companion object {
        /** Enough games for every shelf of a few of the supported consoles to be an endless row. */
        const val DESKTOP_GAMES = 30
        val PRETTY = Json { prettyPrint = true }
    }
}
