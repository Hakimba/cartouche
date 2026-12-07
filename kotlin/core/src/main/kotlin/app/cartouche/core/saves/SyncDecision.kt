// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.saves

import app.cartouche.core.server.Md5
import app.cartouche.core.server.RommSave
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.lastOrNone
import kotlinx.serialization.Serializable

/**
 * What this device and the server last agreed a game's save was: the server's version of it ([version], RomM's save
 * id) and its content ([hash]). Kept per server game and slot; none before the first exchange.
 */
@Serializable
public data class SyncBase(val version: Long, val hash: Md5)

/** The newest version of a game's save on the server: RomM's id for it, and its content when the server tells it. */
public data class ServerHead(val id: Long, val hash: Option<Md5>)

/** What to do with a game's save, decided from what this device and the server hold ([SyncDecision.of]). */
public sealed interface SyncDecision {
    /** Nothing moves; the base becomes [base] (none: forgotten, as when the server's slot was emptied). */
    public data class Agreed(val base: Option<SyncBase>) : SyncDecision

    /** This device's save is newer than the server's: it is sent. */
    public data object Send : SyncDecision

    /** The server's [head] is newer than this device's save, or this device has none: it is taken, this one kept aside. */
    public data class Take(val head: ServerHead) : SyncDecision

    /** Both changed since they last agreed, or never agreed and differ: the player's choice, never a silent overwrite. */
    public data class Conflict(val head: ServerHead) : SyncDecision

    public companion object {
        /**
         * The decision for a save this device holds as [local] (its content, none without a save), the server's [head]
         * (none when the slot is empty) and their last agreement [base]. Never by clocks: a side changed when it differs
         * from the base. A save changed here is never replaced unseen, a version made elsewhere never buried unseen.
         */
        public fun of(base: Option<SyncBase>, local: Option<Md5>, head: Option<ServerHead>): SyncDecision = when {
            local is None && head is None -> Agreed(None)
            local is Some && head is None ->
                // The server's slot is empty: a save unchanged since the base was removed there on purpose, kept here.
                if (base.isSome { it.hash == local.value }) Agreed(None) else Send
            local is None && head is Some -> Take(head.value)
            else -> both(base, (local as Some).value, (head as Some).value)
        }

        private fun both(base: Option<SyncBase>, local: Md5, head: ServerHead): SyncDecision = when {
            head.hash.isSome { it == local } -> Agreed(Some(SyncBase(head.id, local)))
            base is None -> Conflict(head)
            else -> {
                val agreed = (base as Some).value
                val changedHere = local != agreed.hash
                val changedThere = head.id != agreed.version
                when {
                    changedHere && changedThere -> Conflict(head)
                    changedHere -> Send
                    changedThere -> Take(head)
                    else -> Agreed(base)
                }
            }
        }
    }
}

/** The newest of a slot's [versions] on the server, its head: by date, then by id for two of the same second. */
public fun headOf(versions: List<RommSave>): Option<RommSave> = versions.sortedWith(compareBy({ it.updated }, { it.id })).lastOrNone()
