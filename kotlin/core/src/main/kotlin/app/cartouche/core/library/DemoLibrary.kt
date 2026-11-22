// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.library

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.DemoTransfer
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.RommPlatform
import app.cartouche.core.server.ServerGame
import app.cartouche.core.server.ServerShelf
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.server.Unusable
import app.cartouche.core.server.key
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrNone
import arrow.core.nonEmptyListOf
import arrow.core.toNonEmptyListOrNone

/**
 * Made-up libraries, for trying the carousel and measuring it at scale without game files. Their games cannot be
 * launched. Titles mix short and long ones, accents and Japanese, like a real collection.
 */
public object DemoLibrary {
    private val FIRST = listOf("Crystal", "Shadow", "Neon", "Iron", "Silent", "Solar", "Wild", "Ōkami no", "Étoile", "Last")
    private val SECOND = listOf("Knights", "Racer", "Tactics", "Legends of the Northern Seas", "Hunter", "Drift", "Saga", "ファンタジー")
    private val SUFFIX = listOf("", " II", ": Director's Cut", " 3", "")
    private val REGIONS = listOf("Europe", "France", "Europe", "Germany", "Japan", "Europe")

    /** How many games the made-up server holds of each platform. */
    private const val SERVER_GAMES: Int = 6

    /** How many games the made-up server holds of a console beside those of the shelf. */
    private const val FEW: Int = 3

    /** The roles of [downloads], by a game's place among its console's: five in turn, the last one unusable. */
    private const val ROLES = 5
    private const val FAILING = 2
    private const val UNUSABLE = -1

    /**
     * [games] games spread in turn over [platforms] (none without platforms); the same arguments always give the same
     * library.
     */
    public fun of(games: Int, platforms: List<PlatformId>): Library = platforms.toNonEmptyListOrNone().fold({ Library() }) { cycle ->
        Library(games = (0 until games).flatMap { game(it, cycle[it % cycle.size]).toList() })
    }

    /**
     * A made-up game server holding [SERVER_GAMES] games of each of [platforms]: titles of the same kind, none of them
     * one of a demo library's, whose titles all end with their number.
     */
    public fun server(platforms: List<PlatformId>): ServerShelf = ServerShelf(
        platforms.flatMapIndexed { at, platform ->
            (0 until SERVER_GAMES).map { at * SERVER_GAMES + it }.map {
                ServerGame(
                    it.toLong(),
                    name(it),
                    platform,
                    listOf(
                        REGIONS[
                            it %
                                REGIONS.size,
                        ],
                    ),
                )
            }
        },
    )

    /**
     * The made-up server's consoles, as RomM lists them: each console of [shelf] under every RomM slug of its profile
     * (the first one with its games, a second one, like the Super Famicom's, with a few more), the consoles [coming] to
     * Cartouche, and two Cartouche does not take: `neogeo`, whose icon the desktop serves, and `saturn`, which has none.
     */
    public fun serverPlatforms(shelf: ServerShelf, catalog: Catalog, coming: Coming): List<RommPlatform> {
        val known =
            shelf.platforms.flatMap { platform ->
                catalog.platform(platform).toList().flatMap { found ->
                    found.profile.romm.mapIndexed { at, slug -> Triple(slug, found.name, if (at == 0) shelf.of(platform).size else FEW) }
                }
            }
        val soon =
            catalog.platforms.filter { it.id in coming }.flatMap { found ->
                found.profile.romm.take(1).map { Triple(it, found.name, FEW) }
            }
        val others = listOf(Triple("neogeo", "Neo Geo", FEW), Triple("saturn", "Sega Saturn", 2 * FEW))
        return (known + soon + others).mapIndexed { at, (slug, name, games) -> RommPlatform(at.toLong(), slug, name, games) }
    }

    /**
     * The server's downloads as a player could have left them, so that every state shows on each console's shelf: in
     * the server's order, its games only on the server, downloaded, only on the server but failing half-way the first
     * time, put in, failed, then again; its last one unusable, each console for another reason. Nothing downloads until
     * the player asks. Real boxes on the desktop get the same states (`ServerSamplesTest`).
     */
    public fun downloads(shelf: ServerShelf): DemoTransfer {
        val roles =
            shelf.platforms.map(shelf::of).flatMapIndexed { at, games ->
                games.mapIndexed { index, game -> Triple(game.key, if (index == games.lastIndex) UNUSABLE else index % ROLES, at) }
            }
        val ended = mapOf(1 to Fetch.Ready, 3 to Fetch.PutIn, 4 to Fetch.Failed(TransferFailure.NetworkLost))
        val reasons = listOf(Unusable.UnreadableFile(".7z"), Unusable.ConsoleNotAdded, Unusable.ConsoleComing)
        return DemoTransfer(
            Downloads(
                ended = roles.flatMap { (key, role) -> ended.getOrNone(role).map { key to it }.toList() }.toMap(),
                unusable = roles.filter { it.second == UNUSABLE }.associate { (key, _, at) -> key to reasons[at % reasons.size] },
            ),
            failing = roles.filter { it.second == FAILING }.map { it.first }.toSet(),
        )
    }

    private fun name(index: Int): String =
        "${FIRST[index % FIRST.size]} ${SECOND[index / FIRST.size % SECOND.size]}${SUFFIX[index % SUFFIX.size]}"

    private fun game(index: Int, platform: PlatformId): Option<Game> {
        val title = "${name(index)} $index"
        return ContentUri.parse("content://demo/$index").map { uri ->
            val disc = Disc(None, ListedFile(FileName("$title.iso"), uri, None, Some(0L)))
            Game(GameId("demo/$index"), platform, title, emptyList(), emptyList(), None, emptyList(), None, nonEmptyListOf(disc))
        }
    }
}
