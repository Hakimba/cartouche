// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.storage.VersionedJson
import kotlinx.serialization.Serializable

/**
 * What reads of the server's catalogue found that the player has not seen yet: each game [unseen] on its shelf of
 * boxes until the player moves past its box, and [announced] on the way up to that shelf until it opens; each console
 * of the server the player could add, of [consoles], until the server's consoles are opened. A read marks only after
 * one that held a catalogue ([after]): the first read after a pairing, or after the catalogue was cleared, would call
 * everything new. Marks only ever name games of the catalogue on a console of the device, and consoles the player can
 * add ([within]).
 */
@Serializable
public data class ServerArrivals(
    val unseen: Set<ServerKey> = emptySet(),
    val announced: Set<ServerKey> = emptySet(),
    val consoles: Set<PlatformId> = emptySet(),
) {
    /** The games and consoles [after] has that [before] did not, marked; nothing marked when [before] held nothing. */
    public fun after(before: ServerCatalogue, after: ServerCatalogue, consoles: ServerConsoles, device: OnDevice): ServerArrivals {
        val marked =
            if (before == ServerCatalogue()) {
                this
            } else {
                val games = after.keys(consoles) - before.keys(consoles)
                val found = platforms(after, consoles, device) - platforms(before, consoles, device)
                ServerArrivals(unseen + games, announced + games, this.consoles + found)
            }
        return marked.within(after, consoles, device)
    }

    /** The shelf of [platform]'s boxes opened: it announces nothing any more; its boxes keep their marks. */
    public fun shelfOpened(platform: PlatformId): ServerArrivals =
        copy(announced = announced.filterTo(HashSet()) { it.platform != platform })

    /** The player moved past [game]'s box: it is not new any more. */
    public fun left(game: ServerKey): ServerArrivals = copy(unseen = unseen - game)

    /** The player went up to the server's consoles: none is new any more. */
    public fun consolesOpened(): ServerArrivals = copy(consoles = emptySet())

    /** Only the marks of [catalogue]'s games on a console of [device], and of its consoles [device] can add. */
    public fun within(catalogue: ServerCatalogue, consoles: ServerConsoles, device: OnDevice): ServerArrivals {
        val games = catalogue.keys(consoles).filterTo(HashSet()) { it.platform in device.added }
        return ServerArrivals(
            unseen intersect games,
            announced intersect games,
            this.consoles intersect platforms(catalogue, consoles, device) { it == Standing.ADDABLE },
        )
    }

    public companion object {
        public val FORMAT: VersionedJson<ServerArrivals> = VersionedJson(1, "arrivals", serializer())

        /** Cartouche's consoles [catalogue] holds games of, those standing as [kept] says. */
        private fun platforms(
            catalogue: ServerCatalogue,
            consoles: ServerConsoles,
            device: OnDevice,
            kept: (Standing) -> Boolean = { true },
        ): Set<PlatformId> = catalogue
            .consoles(consoles, device)
            .filter { kept(it.standing) }
            .map { it.console }
            .filterIsInstance<ServerConsole.Known>()
            .mapTo(HashSet()) { it.platform }
    }
}
