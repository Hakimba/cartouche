// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.core.server

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.library.Arriving
import app.cartouche.core.storage.VersionedJson
import arrow.core.None
import arrow.core.Option
import arrow.core.firstOrNone
import arrow.core.serialization.OptionSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers

/** How far a file Cartouche created in a console's folder has come. */
@Serializable
public enum class Stage {
    /** Bytes still coming, under its arriving name. */
    @SerialName("writing")
    WRITING,

    /** Whole and checked, under its arriving name. */
    @SerialName("checked")
    CHECKED,

    /** Renamed to its own name: in the player's games. */
    @SerialName("placed")
    PLACED,
}

/**
 * A file Cartouche created in a console's folder for a download: [document] is its own, and the only kind of file a
 * download ever renames or deletes. [version] is the server's `ETag` for it, which a resumed request names.
 */
@Serializable
public data class LandedFile(val name: FileName, val document: ContentUri, val stage: Stage, val version: Option<String> = None) {
    /** The name it has in the folder: its own once placed, its arriving name before. */
    public val inFolder: FileName get() = if (stage == Stage.PLACED) name else Arriving.nameOf(name)
}

/**
 * A download asked for into the console's [folder]: the game's files once the server listed them ([download]), the
 * files it created there so far, and the one it is [creating]: kept before the file is made, so that a file made as the
 * app was killed, before it could be kept, is known for the download's own. One asked [byItself] goes in the games once
 * whole, whatever the setting "After a download": every game of a console added from the server's consoles.
 */
@Serializable
public data class Arrival(
    val key: ServerKey,
    val folder: ContentUri,
    val download: Option<GameDownload> = None,
    val landed: List<LandedFile> = emptyList(),
    val creating: Option<FileName> = None,
    val byItself: Boolean = false,
) {
    public fun landed(name: FileName): Option<LandedFile> = landed.firstOrNone { it.name == name }

    /** [file] kept in place of the one of its name. */
    public fun with(file: LandedFile): Arrival = copy(landed = landed.filter { it.name != file.name } + file)

    /** [name] no longer created: it was deleted. */
    public fun without(name: FileName): Arrival = copy(landed = landed.filter { it.name != name })

    /** Whether a file it made is no longer among [names], those of its folder's files in lower case: the player deleted it. */
    public fun lost(names: Set<String>): Boolean = landed.any { it.inFolder.value.lowercase() !in names }

    /** Whether every file is whole and checked. */
    public val complete: Boolean
        get() = download.isSome { game -> game.files.all { file -> landed(file.name).isSome { it.stage != Stage.WRITING } } }
}

/** A game put in the games, and the [names] its files took there: what tells it is in the games once they are read again. */
@Serializable
public data class PutInGame(val key: ServerKey, val names: List<FileName>)

/** A download over, as [Downloads.ended] keeps it. */
@Serializable
public data class EndedGame(val key: ServerKey, val fetch: Fetch.Ended)

/**
 * The downloads as the device keeps them between runs of the app: the games asked for in their order, those over, and
 * what each download created so far, so that one cut by the app's end goes on from there; [dropped] are the downloads
 * taken back whose files are still to delete, and the games [putIn] with their files' names. They are those of the
 * [server] paired then (its device id): another server's ids name other games.
 */
@Serializable
public data class TransferBook(
    val asked: List<ServerKey>,
    val ended: List<EndedGame>,
    val arrivals: List<Arrival>,
    val dropped: List<Arrival> = emptyList(),
    val server: Option<String> = None,
    val putIn: List<PutInGame> = emptyList(),
) {
    public val downloads: Downloads get() = Downloads(asked, ended = ended.associate { it.key to it.fetch })

    public fun arrival(key: ServerKey): Option<Arrival> = arrivals.firstOrNone { it.key == key }

    public companion object {
        public val EMPTY: TransferBook = TransferBook(emptyList(), emptyList(), emptyList())

        /** [downloads] and the [arrivals] of its games not only on the server. */
        public fun of(
            downloads: Downloads,
            arrivals: List<Arrival>,
            dropped: List<Arrival>,
            server: Option<String>,
            putIn: Map<ServerKey, Set<FileName>>,
        ): TransferBook = TransferBook(
            downloads.asked,
            downloads.ended.map { (key, fetch) -> EndedGame(key, fetch) },
            arrivals.filter { downloads.of(it.key) != Fetch.OnServer },
            dropped,
            server,
            putIn.map { (key, names) -> PutInGame(key, names.toList()) },
        )
    }
}

public object TransferBookFormat : VersionedJson<TransferBook>(1, "transfers", TransferBook.serializer())
