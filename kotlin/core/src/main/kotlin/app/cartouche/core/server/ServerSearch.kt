// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.search.Finder
import app.cartouche.core.search.Order
import app.cartouche.core.search.Query
import app.cartouche.core.search.View
import java.util.concurrent.ConcurrentHashMap

/**
 * The search of a console's shelf of boxes, as the games screen's search: its games in the shelf's order, by letter,
 * by region, or by what the device holds of them ([STATES]).
 */
public object ServerSearch {
    public const val DOWNLOADED: String = "Downloaded games"
    public const val PUT_IN: String = "Games put in"
    public const val NEITHER: String = "Neither"

    /** The groups of the index by state, in their order. */
    public val STATES: List<String> = listOf(DOWNLOADED, PUT_IN, NEITHER)

    /** The group of the index by state of a game standing at [fetch]. */
    public fun stateOf(fetch: Fetch): String = when (fetch) {
        Fetch.Ready -> DOWNLOADED
        Fetch.PutIn -> PUT_IN
        else -> NEITHER
    }

    /** The finder of [platform]'s shelf of [shelf], each game in its state of [downloads]. */
    public fun finder(shelf: ServerShelf, platform: PlatformId, downloads: Downloads): Finder =
        Finder.of(shelf.of(platform).map { Finder.Entry(it.title, it.title, it.regions, stateOf(downloads.of(it.key))) }, STATES)

    /** What the shelf of boxes shows: the games found for [typed], or with nothing typed the index in [order]. */
    public fun view(finder: Finder, order: Order, typed: String): View = Query.of(typed).fold({ finder.index(order) }, finder::search)
}

/**
 * The finders of [shelf]'s consoles, each made when first asked for, its games in their state of [downloads]. Safe to
 * ask from any thread.
 */
public class ServerFinders private constructor(
    private val shelf: ServerShelf,
    private val states: Map<ServerKey, String>,
    private val downloads: Downloads,
) {
    private val byPlatform = ConcurrentHashMap<PlatformId, Finder>()

    public fun of(platform: PlatformId): Finder = byPlatform.getOrPut(platform) { ServerSearch.finder(shelf, platform, downloads) }

    /** These finders if [shelf] and the states of [downloads] are theirs (a download going on changes none), else new ones. */
    public fun after(shelf: ServerShelf, downloads: Downloads): ServerFinders =
        if (shelf == this.shelf && statesOf(downloads) == states) this else of(shelf, downloads)

    public companion object {
        public val NONE: ServerFinders = of(ServerShelf.EMPTY, Downloads())

        public fun of(shelf: ServerShelf, downloads: Downloads): ServerFinders = ServerFinders(shelf, statesOf(downloads), downloads)

        private fun statesOf(downloads: Downloads): Map<ServerKey, String> =
            downloads.ended.mapValues { (_, fetch) -> ServerSearch.stateOf(fetch) }.filterValues { it != ServerSearch.NEITHER }
    }
}
