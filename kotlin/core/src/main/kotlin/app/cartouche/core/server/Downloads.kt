// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.ContentUri
import app.cartouche.core.platforms.PlatformId
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.getOrNone
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * A game of the server: its console, and the server's [id] for it (RomM's rom id), never its title, which two
 * releases of one game on a console share.
 */
@Serializable
public data class ServerKey(val platform: PlatformId, val id: Long)

public val ServerGame.key: ServerKey get() = ServerKey(platform, id)

/** How far a download is, from 0 to 100. */
@JvmInline
public value class Percent private constructor(public val value: Int) {
    public companion object {
        public val NONE: Percent = Percent(0)
        public val WHOLE: Percent = Percent(100)

        /** [done] bytes of [total], rounded down: whole only once every byte is there. */
        public fun of(done: Long, total: Long): Percent = if (total <= 0) NONE else of((done.coerceIn(0, total) * 100 / total).toInt())

        /** [value] kept between 0 and 100. */
        public fun of(value: Int): Percent = Percent(value.coerceIn(0, 100))
    }
}

/** Why a game of the server cannot come to the device. */
public sealed interface Unusable {
    /** Its file is of a kind no player of its console reads. */
    public data class UnreadableFile(val extension: String) : Unusable

    /** Its console is supported but not on the player's ring. */
    public data object ConsoleNotAdded : Unusable

    /** Its console is not fully supported yet. */
    public data object ConsoleComing : Unusable
}

/** Where a game of the server stands on the device. */
public sealed interface Fetch {
    /** Only on the server: the player has not asked for it. */
    public data object OnServer : Fetch

    /** Asked for, behind the games downloading. */
    public data object Waiting : Fetch

    public data class Running(val done: Percent) : Fetch

    public data class Unavailable(val why: Unusable) : Fetch

    /** A download over, one way or the other. */
    @Serializable
    public sealed interface Ended : Fetch

    /** Stopped by [why]; asked again, it goes on from what it had already brought. */
    @Serializable
    @SerialName("failed")
    public data class Failed(val why: TransferFailure) : Ended

    /** On the device, waiting for the player to put it in their games. */
    @Serializable
    @SerialName("ready")
    public data object Ready : Ended

    /** In the player's games. */
    @Serializable
    @SerialName("put_in")
    public data object PutIn : Ended
}

/**
 * The games of the server the player asked for and what became of them. The first [AT_ONCE] [asked] download
 * together ([underWay]); the others wait in the order they were asked, and the first of them starts as one ends.
 * Nothing starts but what the player asks for ([ask]): a game only on the server or whose download failed. A game
 * waiting or downloading can be taken back ([cancel]); a game downloaded waits until the player puts it in their games
 * ([putIn]); a game [unusable] is never asked for.
 */
public data class Downloads(
    val asked: List<ServerKey> = emptyList(),
    /** How far each game [underWay] is; one not listed has not begun. */
    val done: Map<ServerKey, Percent> = emptyMap(),
    val ended: Map<ServerKey, Fetch.Ended> = emptyMap(),
    val unusable: Map<ServerKey, Unusable> = emptyMap(),
) {
    public fun of(key: ServerKey): Fetch = unusable.getOrNone(key).fold({ inLine(key) }, Fetch::Unavailable)

    /** The games that are not only on the server, each with where it stands. */
    public fun known(): Map<ServerKey, Fetch> = (asked + ended.keys + unusable.keys).associateWith(::of)

    /** Whether a game is downloading. */
    public val running: Boolean get() = asked.isNotEmpty()

    /** The games downloading, in the order asked. */
    public val underWay: List<ServerKey> get() = asked.take(AT_ONCE)

    /** How far [key] is downloaded. */
    public fun doneOf(key: ServerKey): Percent = done.getOrElse(key) { Percent.NONE }

    /** Whether [key], downloaded, may be put in the player's games. */
    public fun puttable(key: ServerKey): Boolean = of(key) == Fetch.Ready

    /** Whether [key] may be asked for: only on the server, or its download failed. */
    public fun askable(key: ServerKey): Boolean = of(key).let { it == Fetch.OnServer || it is Fetch.Failed }

    /** [key] asked for, after the others, when it is [askable]. */
    public fun ask(key: ServerKey): Downloads = if (askable(key)) copy(asked = asked + key, ended = ended - key) else this

    /** Each of [keys] asked for in their order, as [ask] does one: the player's selection at once. */
    public fun askAll(keys: List<ServerKey>): Downloads = keys.fold(this, Downloads::ask)

    /** [keys] that could not be asked for, for [why]: those [askable] say so. */
    public fun refused(keys: List<ServerKey>, why: TransferFailure): Downloads =
        copy(ended = ended + keys.filter(::askable).associateWith { Fetch.Failed(why) })

    /**
     * These downloads over what the device [holds] of the server's games ([ServerCatalogue.downloads]): those already
     * in its games, and those it cannot take. A download's own end is the newer news, and wins.
     */
    public fun over(holds: Downloads): Downloads = copy(ended = holds.ended + ended, unusable = holds.unusable)

    /** [key] no longer asked for: back on the server only. The first waiting starts when it was downloading. */
    public fun cancel(key: ServerKey): Downloads = when (of(key)) {
        Fetch.Waiting, is Fetch.Running -> copy(asked = asked - key, done = done - key)
        else -> this
    }

    /**
     * Of [arrivals], those of a game downloaded, or whose download failed, of which a file it made is no longer in its
     * folder, as [names] lists each folder's files now (lower-case; a folder that could not be read is left out): the
     * player deleted it, and the game is only on the server again ([forget]), asked anew from nothing.
     */
    public fun lost(arrivals: Collection<Arrival>, names: Map<ContentUri, Set<String>>): List<Arrival> =
        arrivals.filter { arrival -> settled(arrival.key) && names.getOrNone(arrival.folder).isSome(arrival::lost) }

    /** [key], downloaded or failed, only on the server again: its files are gone. */
    public fun forget(key: ServerKey): Downloads = if (settled(key)) copy(ended = ended - key) else this

    /** Whether [key]'s download is over, ready or failed: no download of it touches its files any more. */
    public fun settled(key: ServerKey): Boolean = of(key).let { it == Fetch.Ready || it is Fetch.Failed }

    /** Without the games put in: once the console is read again, its library says which are in its games. */
    public fun withoutPutIn(): Downloads = copy(ended = ended.filterValues { it != Fetch.PutIn })

    /** Whether these differ from [other] only by how far the downloads under way are. */
    public fun onlyFurther(other: Downloads): Boolean = this != other && copy(done = other.done) == other

    /** The games under way that are further than in [before], each with how far. */
    public fun furtherThan(before: Downloads): Map<ServerKey, Percent> = done.filter { (key, at) -> before.done.getOrNone(key) != Some(at) }

    /** [key], downloaded, put in the player's games. */
    public fun putIn(key: ServerKey): Downloads = if (puttable(key)) copy(ended = ended + (key to Fetch.PutIn)) else this

    /** [key], downloaded, could not be put in its games, for [why]: asked again, it is checked again, then ready. */
    public fun notPutIn(key: ServerKey, why: TransferFailure): Downloads =
        if (of(key) == Fetch.Ready) copy(ended = ended + (key to Fetch.Failed(why))) else this

    /** [key], downloading, [by] further; downloaded at 100, and the first waiting starts. */
    public fun progressed(key: ServerKey, by: Int): Downloads =
        Percent.of(doneOf(key).value + by).let { if (it == Percent.WHOLE) arrived(key) else at(key, it) }

    /** [key], downloading, [done] far, short of its end: [arrived] says it is whole and checked. */
    public fun at(key: ServerKey, done: Percent): Downloads =
        if (key in underWay) copy(done = this.done + (key to Percent.of(minOf(done.value, Percent.WHOLE.value - 1)))) else this

    /** [key], downloading, is whole and checked: ready, and the first waiting starts. */
    public fun arrived(key: ServerKey): Downloads = ending(key, Fetch.Ready)

    /** [key], downloading, failed for [why]: the first waiting starts. */
    public fun failed(key: ServerKey, why: TransferFailure): Downloads = ending(key, Fetch.Failed(why))

    private fun ending(key: ServerKey, end: Fetch.Ended): Downloads =
        if (key in underWay) copy(asked = asked - key, done = done - key, ended = ended + (key to end)) else this

    private fun inLine(key: ServerKey): Fetch = when (val at = asked.indexOf(key)) {
        -1 -> ended.getOrNone(key).getOrElse { Fetch.OnServer }
        else -> if (at < AT_ONCE) Fetch.Running(doneOf(key)) else Fetch.Waiting
    }

    public companion object {
        /** How many games download together. */
        public const val AT_ONCE: Int = 3
    }
}
