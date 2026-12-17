// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.search.Order
import app.cartouche.core.server.ServerArrivals
import app.cartouche.core.server.ServerShelf
import app.cartouche.wire.Sent
import app.cartouche.wire.sent

internal class ServerService {
    private val emptyShelf = ServerShelf(emptyList())
    private val emptyArrivals = ServerArrivals()

    fun link(): Sent.ServerLink = Sent.ServerLink(Sent.LinkState.NONE)

    fun shelf(): Sent.ServerShelf = emptyShelf.sent()

    fun serverConsoles(): Sent.ServerConsoles = Sent.ServerConsoles(emptyList())

    fun arrivals(): Sent.ServerArrivals = emptyArrivals.sent()

    fun shelfOpened(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
    ): Sent.ServerArrivals = emptyArrivals.sent()

    fun consolesOpened(): Sent.ServerArrivals = emptyArrivals.sent()

    fun downloads(): Sent.ServerDownloads = Sent.ServerDownloads(emptyList())

    fun ask(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
        @Suppress("UNUSED_PARAMETER") ids: List<String>,
    ): Sent.ServerDownloads = downloads()

    fun cancel(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
        @Suppress("UNUSED_PARAMETER") ids: List<String>,
    ): Sent.ServerDownloads = downloads()

    fun putIn(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
        @Suppress("UNUSED_PARAMETER") ids: List<String>,
    ): Sent.ServerDownloads = downloads()

    fun askConsole(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
    ): Sent.ServerDownloads = downloads()

    fun browse(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
        @Suppress("UNUSED_PARAMETER") order: Order,
        @Suppress("UNUSED_PARAMETER") typed: String,
    ): Sent.Browse = Sent.Browse(0, emptyList(), emptyList(), emptyMap())

    fun marks(
        @Suppress("UNUSED_PARAMETER") platformId: PlatformId,
        @Suppress("UNUSED_PARAMETER") position: Int,
        @Suppress("UNUSED_PARAMETER") typed: String,
    ): Sent.Marks = Sent.Marks(emptyList())

    fun forget(): Sent.ServerLink = link()

    fun stopPairing() {}
}
