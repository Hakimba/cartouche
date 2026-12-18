// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.storage.StateFile
import app.cartouche.android.trace
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.OnDevice
import app.cartouche.core.server.ServerArrivals
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.server.ServerKey
import app.cartouche.wire.storage.StateFile
import java.io.File

/**
 * What the server's reads found that the player has not seen yet ([ServerArrivals]), kept beside its catalogue
 * (`remote/arrivals.json`) between starts: marked as a read changes the catalogue and kept to what the device can show
 * as its library changes, each such change told to [told]; cleared as the player sees what was new, the marks then
 * answered. Safe from several threads.
 */
internal class ServerNews(folder: File, private val told: (ServerArrivals) -> Unit) {
    /** Unreadable marks only mean none. */
    private val stored =
        StateFile(File(folder, "remote/arrivals.json"), ServerArrivals(), ServerArrivals.FORMAT::decode, ServerArrivals.FORMAT::encode) {
            trace("server") { "arrivals not read, none marked: ${it.detail}" }
        }

    fun now(): ServerArrivals = stored.get()

    /** A read changed the catalogue from [before] to [after] ([ServerArrivals.after]). */
    fun read(before: ServerCatalogue, after: ServerCatalogue, consoles: ServerConsoles, device: OnDevice) =
        tell { it.after(before, after, consoles, device) }

    /** What the device holds changed: only the marks it can show stay ([ServerArrivals.within]). */
    fun held(catalogue: ServerCatalogue, consoles: ServerConsoles, device: OnDevice) = tell { it.within(catalogue, consoles, device) }

    fun shelfOpened(platform: PlatformId): ServerArrivals = change { it.shelfOpened(platform) }

    fun left(game: ServerKey): ServerArrivals = change { it.left(game) }

    fun consolesOpened(): ServerArrivals = change { it.consolesOpened() }

    private fun tell(how: (ServerArrivals) -> ServerArrivals) {
        val (before, after) = synchronized(this) { now() to change(how) }
        if (after != before) told(after)
    }

    /** The marks [how] changes them to, kept; those kept before when they cannot be written. */
    @Synchronized
    private fun change(how: (ServerArrivals) -> ServerArrivals): ServerArrivals {
        stored.set(how(now())).onLeft { trace("server") { "arrivals not kept: ${it.message}" } }
        return now()
    }
}
