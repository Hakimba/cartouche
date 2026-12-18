// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import app.cartouche.core.search.Order
import app.cartouche.core.search.View
import app.cartouche.core.server.DemoTransfer
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.ServerConsoleEntry
import app.cartouche.core.server.ServerSearch
import app.cartouche.core.server.ServerShelf
import app.cartouche.wire.sent
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/**
 * A server's shelf as the plugin sends it, its consoles as nothing added yet would show them (the desktop puts those on its
 * ring on the device), with its downloads at start and how they go on ([DemoTransfer]), and its
 * search recorded for the desktop, which has no core: each console's index by title and by region, the games found for
 * every key typed up to [TYPED] keys (a view at that depth lights no key further), the titles in the shelf's order and
 * which group of the index by state each state goes to, for the desktop to make that index as the games' states
 * change ([ServerSearch]).
 */
internal object ServerRecord {
    private const val TYPED = 3

    fun of(shelf: ServerShelf, transfer: DemoTransfer, consoles: List<ServerConsoleEntry> = emptyList()): JsonObject = buildJsonObject {
        put("server_shelf", Json.parseToJsonElement(jsonOf(shelf.sent())))
        put("server_consoles", Json.parseToJsonElement(jsonOf(consoles.sent())))
        put("server_downloads", Json.parseToJsonElement(jsonOf(transfer.downloads.sent(shelf))))
        putJsonObject("server_transfer") {
            put("tick_ms", DemoTransfer.TICK_MS)
            put("step", DemoTransfer.STEP)
            put("fails_at", DemoTransfer.FAILS_AT)
            put("at_once", Downloads.AT_ONCE)
            putJsonArray("failing") {
                transfer.failing.forEach {
                    addJsonObject {
                        put("platform_id", it.platform.value)
                        put("id", it.id)
                    }
                }
            }
        }
        putJsonObject("server_search") {
            putJsonArray("states") { ServerSearch.STATES.forEach { add(it) } }
            putJsonObject("state_of") {
                put("ready", ServerSearch.stateOf(Fetch.Ready))
                put("put_in", ServerSearch.stateOf(Fetch.PutIn))
                put("", ServerSearch.stateOf(Fetch.OnServer))
            }
            putJsonObject("platforms") {
                shelf.platforms.forEach { platform ->
                    val games = shelf.of(platform)
                    val finder = ServerSearch.finder(shelf, platform, transfer.downloads)

                    fun sent(view: View) = Json.parseToJsonElement(jsonOf(view.sent(games.size)))
                    putJsonObject(platform.value) {
                        putJsonArray("ids") { games.forEach { add(it.id) } }
                        put("region", sent(finder.index(Order.REGION)))
                        putJsonObject("title") {
                            var typed = listOf("")
                            repeat(TYPED + 1) { depth ->
                                val views = typed.associateWith { ServerSearch.view(finder, Order.TITLE, it) }
                                val last = depth == TYPED
                                views.forEach { (text, view) -> put(text, sent(if (last) view.copy(keys = emptyMap()) else view)) }
                                typed = views.flatMap { (text, view) -> view.keys.keys.filter { it != ' ' }.map { text + it } }
                            }
                        }
                    }
                }
            }
        }
    }
}
