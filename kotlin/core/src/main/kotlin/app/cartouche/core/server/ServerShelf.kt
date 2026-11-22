// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.art.BoxFace
import app.cartouche.core.platforms.PlatformId
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrNone
import java.text.Collator
import java.util.Locale

/**
 * A game the player's game server holds: the server's [id] for it, its [title] and [regions] as its file's name gives them, and the pictures of
 * its box's [cover], [back] and [spine] and of its medium's [label] when the art sources have them (a path on the device
 * each).
 */
public data class ServerGame(
    val id: Long,
    val title: String,
    val platform: PlatformId,
    val regions: List<String>,
    val cover: Option<String> = None,
    val back: Option<String> = None,
    val spine: Option<String> = None,
    val label: Option<String> = None,
) {
    /** The game with the pictures of its box's [faces]: those found replace what it had. */
    public fun printed(faces: Map<BoxFace, String>): ServerGame = copy(
        cover = faces.getOrNone(BoxFace.COVER).fold({ cover }, ::Some),
        back = faces.getOrNone(BoxFace.BACK).fold({ back }, ::Some),
        spine = faces.getOrNone(BoxFace.SPINE).fold({ spine }, ::Some),
    )
}

/**
 * The games the player's game server holds, shown as boxes on the shelf above each console's games. What the device
 * does with each one (downloaded, put in the games) is not known here yet: only the server's list.
 */
public data class ServerShelf(val games: List<ServerGame>) {
    private val titles by lazy { games.associate { it.key to it.title } }

    /** The title of the game [key], empty once the shelf no longer has it. */
    public fun title(key: ServerKey): String = titles.getOrElse(key) { "" }

    /** The platforms of its games, in the order they first come. */
    public val platforms: List<PlatformId> get() = games.map { it.platform }.distinct()

    /** The games of [platform] in the order its shelf shows them, as the games screen sorts titles. */
    public fun of(platform: PlatformId): List<ServerGame> {
        // A collator is not thread-safe: one per call.
        val collator = Collator.getInstance(Locale.ROOT)
        return games.filter { it.platform == platform }.sortedWith(compareBy(collator) { it.title })
    }

    public companion object {
        public val EMPTY: ServerShelf = ServerShelf(emptyList())
    }
}
