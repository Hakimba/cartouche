// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.ServerGame
import app.cartouche.core.server.ServerShelf
import arrow.core.toOption
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/**
 * Writes `views.json` into a folder of real boxes (`-Pbox.samples=DIR`, never committed): its `index.json`'s games as
 * the plugin would send them, in the demo's states, with their search ([ServerRecord]), which the desktop serves with
 * them. Skipped without the flag.
 */
class ServerSamplesTest {
    @Test
    fun `a folder of real boxes gets the core's shelf, states and search`() {
        val folder = System.getProperty("cartouche.box.samples").orEmpty()
        assumeTrue("Run with -Pbox.samples=DIR", folder.isNotEmpty())
        val index = Json.parseToJsonElement(File(folder, "index.json").readText()).jsonObject
        val shelf =
            ServerShelf(
                index
                    .flatMap { (platform, games) ->
                        games.jsonArray.map { it.jsonObject }.map { game ->
                            fun picture(face: String) =
                                game[face].toOption().map { File(folder, it.jsonObject.getValue("file").jsonPrimitive.content).path }
                            val region = game["front"].toOption().map { it.jsonObject.getValue("region").jsonPrimitive.content }
                            ServerGame(
                                0,
                                game.getValue("title").jsonPrimitive.content,
                                PlatformId(platform),
                                region.map { REGIONS.getOrElse(it) { it } }.toList(),
                                picture("front"),
                                picture("back"),
                                picture("spine"),
                                picture("label"),
                            )
                        }
                    }.mapIndexed { at, game -> game.copy(id = at.toLong()) },
            )
        val record: JsonObject = ServerRecord.of(shelf, DemoLibrary.downloads(shelf))
        File(folder, "views.json").writeText(record.toString())
    }

    private companion object {
        /** ScreenScraper's region codes, as the core names regions. */
        val REGIONS = mapOf("eu" to "Europe", "fr" to "France", "uk" to "UK", "us" to "USA", "jp" to "Japan", "wor" to "World")
    }
}
