// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.ContentUri
import app.cartouche.core.server.ServerKey
import arrow.core.None
import arrow.core.Option
import arrow.core.Some

/**
 * The write access asked for one console's folder, and the games waiting for it: games asked for the same folder
 * meanwhile (a selection, or two quick presses) wait with them, under one picker. Main thread only.
 */
internal class WriteAsk {
    private var pending: Option<Pair<ContentUri, List<ServerKey>>> = None

    /**
     * [keys] wait for [folder]'s access: true when the picker is to open for it, false when they join the games already
     * waiting for it. Games waiting for another folder are given up to [refused]: one picker shows at a time.
     */
    fun ask(folder: ContentUri, keys: List<ServerKey>, refused: (List<ServerKey>) -> Unit): Boolean {
        val joined = pending.filter { it.first == folder }
        pending.filter { it.first != folder }.onSome { refused(it.second) }
        pending = Some(folder to joined.fold({ emptyList() }) { it.second } + keys)
        return joined.isNone()
    }

    /** The picker answered, or could not open: the folder and the games that waited for it. */
    fun answered(): Option<Pair<ContentUri, List<ServerKey>>> = pending.also { pending = None }
}
