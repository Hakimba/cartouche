// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class, NonEmptyListSerializer::class)

package app.cartouche.core.server

import app.cartouche.core.FileName
import app.cartouche.core.ParsedSerializer
import app.cartouche.core.library.Arriving
import arrow.core.Either
import arrow.core.NonEmptyList
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.left
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.right
import arrow.core.serialization.NonEmptyListSerializer
import arrow.core.serialization.OptionSerializer
import arrow.core.toNonEmptyListOrNone
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.builtins.serializer

/** A file's MD5, as the server lists it: 32 hexadecimal digits, read in any case. */
@Serializable(with = Md5Serializer::class)
@JvmInline
public value class Md5 private constructor(public val hex: String) {
    public companion object {
        private val SYNTAX = Regex("[0-9a-f]{32}")

        public fun parse(text: String): Option<Md5> = Some(text.lowercase()).filter(SYNTAX::matches).map(::Md5)

        /** The MD5 whose 16 bytes a digest gave. */
        public fun of(digest: ByteArray): Md5 = Md5(digest.joinToString("") { "%02x".format(it) })
    }
}

private object Md5Serializer : KSerializer<Md5> by ParsedSerializer("MD5", String.serializer(), Md5::parse, Md5::hex)

/** One file of a server game: its [name] in the console's folder, its [size] in bytes, its [md5] when the server lists one, and its [url]. */
@Serializable
public data class RemoteFile(val name: FileName, val size: Long, val md5: Option<Md5>, val url: String)

/** What a download brings: every file of the game [key] ([title] as the shelf shows it), each written next to the player's games under its own name. */
@Serializable
@ConsistentCopyVisibility
public data class GameDownload private constructor(val key: ServerKey, val title: String, val files: NonEmptyList<RemoteFile>) {
    public companion object {
        /**
         * The download of [files], when the server lists at least one and each has a name [Arriving.safeName] keeps,
         * no two alike, and a size: a game of several files (discs, a cue and its tracks, a playlist) lands as the
         * files of the server's folder side by side, as a scan groups them.
         */
        public fun of(key: ServerKey, title: String, files: List<RemoteFile>): Either<TransferFailure, GameDownload> = either {
            val listed = files.toNonEmptyListOrNone().toEither { TransferFailure.UnusableListing }.bind()
            ensure(files.all { Arriving.safeName(it.name.value) == Some(it.name) && it.size >= 0 }) { TransferFailure.UnusableListing }
            ensure(files.distinctBy { it.name.value.lowercase() }.size == files.size) { TransferFailure.UnusableListing }
            GameDownload(key, title, listed)
        }
    }
}

/** Why a download stopped, in the player's terms. Each one keeps what had arrived: asked again, the download goes on from there. */
@Serializable
public sealed interface TransferFailure {
    /** The server could not be reached, or the connection dropped: the network, or the server, is down. */
    @Serializable
    @SerialName("network_lost")
    public data object NetworkLost : TransferFailure

    /** The server answered no ([status]): the pairing refused (401, 403), or the server failing (5xx). */
    @Serializable
    @SerialName("server_refused")
    public data class ServerRefused(val status: Int) : TransferFailure

    /** The server no longer has the game (404, 410). */
    @Serializable
    @SerialName("game_gone")
    public data object GameGone : TransferFailure

    /** The server lists files Cartouche cannot write as they are (no file, a path, two of one name). */
    @Serializable
    @SerialName("unusable_listing")
    public data object UnusableListing : TransferFailure

    /** The console's storage has less room than the [needed] bytes the game still has to bring (0 when not known). */
    @Serializable
    @SerialName("disk_full")
    public data class DiskFull(val needed: Long) : TransferFailure

    /** Cartouche may not write into the console's folder: the access was refused, taken back, or the folder is gone. */
    @Serializable
    @SerialName("no_write_access")
    public data object NoWriteAccess : TransferFailure

    /** A file named [name] is already in the console's folder: it is the player's, never replaced. */
    @Serializable
    @SerialName("name_taken")
    public data class NameTaken(val name: FileName) : TransferFailure

    /** [name] arrived with other bytes than the server lists (size or MD5): it is downloaded again. */
    @Serializable
    @SerialName("damaged")
    public data class Damaged(val name: FileName) : TransferFailure
}

/** How to take a server's answer for a file of which some bytes are on the device already. */
public sealed interface Take {
    /** Write the body from byte [offset] of the file: 0 replaces what was there. */
    public data class From(val offset: Long) : Take

    /** The answer does not continue the file: drop it and ask for the whole file. */
    public data object Again : Take
}

/**
 * Downloads that go on where they stopped: a file with [have] bytes on the device already asks for the rest
 * (`Range: bytes=have-`, `If-Range` when the server named the file's version), and only an answer that is exactly that
 * rest is added to it.
 */
public object Resume {
    /** The `Range` asked for a file with [have] bytes already: none for a file not started. */
    public fun range(have: Long): Option<String> = if (have > 0) Some("bytes=$have-") else None

    /**
     * What to do with an answer of [status] to a request for a file of [size] bytes with [have] on the device. A whole
     * body (200) replaces them; a part (206) is added only when its `Content-Range` starts at [have] and runs to the end
     * of [size] bytes, else the whole file is asked again ([Take.Again]); a refused range (416) asks again too. Asking
     * again is only for a file started: the whole file asked, an answer that is not it is the server's failure.
     */
    public fun take(have: Long, size: Long, status: Int, contentRange: Option<String>): Either<TransferFailure, Take> = when (status) {
        OK -> Take.From(0).right()
        PARTIAL ->
            when {
                contentRange.isSome { it.trim() == "bytes $have-${size - 1}/$size" } -> Take.From(have).right()
                have > 0 -> Take.Again.right()
                else -> TransferFailure.ServerRefused(status).left()
            }
        RANGE_REFUSED -> if (have > 0) Take.Again.right() else TransferFailure.ServerRefused(status).left()
        in GONE -> TransferFailure.GameGone.left()
        else -> TransferFailure.ServerRefused(status).left()
    }

    /** Whether [needed] more bytes fit in the [free] bytes of the folder; a provider that does not tell is trusted. */
    public fun room(needed: Long, free: Option<Long>): Either<TransferFailure, Unit> =
        free.fold({ Unit.right() }) { if (it >= needed) Unit.right() else TransferFailure.DiskFull(needed).left() }

    /** Whether [file] arrived whole: [size] bytes, and the [md5] read of them when the server lists one. */
    public fun checked(file: RemoteFile, size: Long, md5: Option<Md5>): Either<TransferFailure, Unit> =
        if (size == file.size && file.md5.fold({ true }) { md5 == Some(it) }) Unit.right() else TransferFailure.Damaged(file.name).left()

    private const val OK = 200
    private const val PARTIAL = 206
    private const val RANGE_REFUSED = 416
    private val GONE = setOf(404, 410)
}
