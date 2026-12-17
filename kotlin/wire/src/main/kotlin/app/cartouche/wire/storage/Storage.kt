// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.wire.storage

import app.cartouche.core.ContentUri
import app.cartouche.core.files.FileFacts
import app.cartouche.core.files.Shell
import app.cartouche.core.library.DataFolders
import app.cartouche.core.library.FolderContents
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.Library
import app.cartouche.core.library.LibraryError
import app.cartouche.core.library.LibraryFormat
import app.cartouche.core.library.ListedFile
import app.cartouche.core.library.StoredLibrary
import app.cartouche.core.library.WalkFailure
import app.cartouche.core.longOrNone
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.serialName
import app.cartouche.core.storage.StateUnreadable
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.filterOption
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.raise.SingletonRaise
import arrow.core.raise.ensure
import arrow.core.raise.option
import arrow.core.right
import arrow.core.toOption
import java.util.concurrent.atomic.AtomicLong

public sealed interface StorageFailure {
    public val message: String

    public data class Unavailable(public val reason: String) : StorageFailure {
        override val message: String get() = "The folder cannot be read: $reason"
    }

    public data class PermissionDenied(public val reason: String) : StorageFailure {
        override val message: String get() = "Access to the folder was denied or revoked: $reason"
    }
}

/**
 * A file in private storage whose writes are atomic: an interrupted write leaves the previous content intact.
 * Implemented with `android.util.AtomicFile` on Android and `Files.move(..., ATOMIC_MOVE)` on desktop.
 */
public interface AtomicTextFile {
    public fun write(text: String): Either<StorageFailure, Unit>

    public fun <E, T> read(empty: T, unreadable: (String) -> E, decode: (String) -> Either<E, T>): Either<E, T>

    public fun ensureParent()

    public fun delete()

    /** Moves an unreadable file aside (next to it, named after the time) so saving a new one does not destroy it. */
    public fun setAside(): Boolean = false
}

public class LibraryStore(private val file: AtomicTextFile) {
    /** The stored library, or an empty one when none was stored yet. */
    public fun load(): Either<LibraryError, StoredLibrary> =
        file.read(StoredLibrary(Library(), LibraryFormat.VERSION), LibraryError::Unreadable, LibraryFormat::decode)

    /** Moves an unreadable library file aside so saving a new library does not destroy it. */
    public fun setAside(): Boolean = file.setAside()

    public fun save(library: Library): Either<StorageFailure, Unit> {
        file.ensureParent()
        return file.write(LibraryFormat.encode(library))
    }
}

/** A file's size and date as its folder listed them: a file read with another stamp may have changed since. */
public data class FileStamp(public val size: Option<Long>, public val modified: Option<Long>)

/** What a file told when it was read, and its stamp then. */
public data class KnownFacts(public val stamp: FileStamp, public val facts: FileFacts)

/** Unreadable, or written by another [VERSION] of the readers, it only means reading the files again. */
public class FactsStore(private val fileFor: (PlatformId) -> AtomicTextFile) {
    public fun load(platform: PlatformId): Map<ContentUri, KnownFacts> =
        fileFor(platform).read(emptyMap(), { it }) { decode(platform, it).right() }.getOrElse { emptyMap() }

    /** Keeps [known] as all that [platform]'s files told: the files of its last scan. */
    public fun save(platform: PlatformId, known: Map<ContentUri, KnownFacts>): Either<StorageFailure, Unit> {
        val file = fileFor(platform)
        file.ensureParent()
        return file.write(
            known.entries.joinToString("\n", "$HEADER\n") { (uri, it) ->
                listOf(uri.value, it.stamp.size.text, it.stamp.modified.text, it.facts.encoded).joinToString("\t")
            },
        )
    }

    /** Forgets what [platform]'s files told, once it is removed. */
    public fun forget(platform: PlatformId) {
        fileFor(platform).delete()
    }

    private val Option<Long>.text: String get() = fold({ "" }, Long::toString)

    private val FileFacts.encoded: String
        get() =
            when (this) {
                is FileFacts.Serial -> "serial:$code"
                is FileFacts.Print -> "print:$hex:${shell.serialName}"
                FileFacts.Silent -> "silent"
            }

    private fun decode(platform: PlatformId, text: String): Map<ContentUri, KnownFacts> = text.lines().let { lines ->
        if (lines.firstOrNone() != Some(HEADER)) emptyMap() else lines.drop(1).map { entry(platform, it) }.filterOption().toMap()
    }

    private fun entry(platform: PlatformId, line: String): Option<Pair<ContentUri, KnownFacts>> = option {
        val fields = line.split('\t')
        ensure(fields.size == 4)
        val (uri, size, modified, facts) = fields
        ContentUri.parse(uri).bind() to KnownFacts(FileStamp(number(size), number(modified)), decoded(platform, facts))
    }

    private fun SingletonRaise<None>.number(text: String): Option<Long> = if (text.isEmpty()) None else Some(text.longOrNone().bind())

    /** A Game Boy print kept before the shell was told has none: it is read again, the other platforms' prints keep their facts. */
    private fun SingletonRaise<None>.decoded(platform: PlatformId, text: String): FileFacts {
        val value = text.substringAfter(':')
        return when (text.substringBefore(':')) {
            "serial" -> FileFacts.Serial(value)
            "print" ->
                FileFacts.Print(value.substringBefore(':').toUIntOrNull(16).toOption().bind(), shellOf(platform, value).bind())
            else -> FileFacts.Silent.also { ensure(text == "silent") }
        }
    }

    /** The shell a print's text tells: a Game Boy print without one is none, to be read again. */
    private fun shellOf(platform: PlatformId, print: String): Option<Shell> = when {
        ':' in print -> Shell.entries.firstOrNone { it.serialName == print.substringAfter(':') }
        platform in GAME_BOYS -> None
        else -> Some(Shell.UNKNOWN)
    }

    private companion object {
        /** Raised when the readers come to tell more of some files: those read before are read again. */
        const val VERSION = 1

        val GAME_BOYS = setOf(PlatformId("gb"), PlatformId("gbc"))

        const val HEADER = "cartouche-facts\t$VERSION"
    }
}

/**
 * A small state in a file of its own in private storage, read on first use and kept: a file that cannot be read is [empty],
 * told to [unreadable]. Written only when the state changes, and a state that cannot be written changes nothing.
 * Safe to use from several threads.
 */
public class StateFile<T>(
    private val file: AtomicTextFile,
    private val empty: T,
    private val decode: (String) -> Either<StateUnreadable, T>,
    private val encode: (T) -> String,
    private val unreadable: (StateUnreadable) -> Unit = {},
) {
    private var value: Option<T> = None

    @Synchronized
    public fun get(): T = value.getOrElse {
        file.read(empty, ::StateUnreadable, decode).getOrElse { problem -> empty.also { unreadable(problem) } }.also { value = Some(it) }
    }

    @Synchronized
    public fun set(now: T): Either<StorageFailure, Unit> = if (now == get()) {
        Unit.right()
    } else {
        file.ensureParent()
        file.write(encode(now)).map { value = Some(now) }
    }

    /** The state changed by [change] from what it is, no other change coming in between. */
    @Synchronized
    public fun update(change: (T) -> T): Either<StorageFailure, Unit> = set(change(get()))

    /** Deletes the file: the state is [empty] again. */
    @Synchronized
    public fun clear() {
        file.delete()
        value = Some(empty)
    }
}

/** For a state whose format tells no reason when it cannot be read. */
public fun <T> Option<T>.orUnreadable(): Either<StateUnreadable, T> = toEither { StateUnreadable("not in its format") }

/** The files [app.cartouche.core.library.FolderWalk] found, and when each last changed, as far as the provider reports it. */
public data class FolderListing(public val contents: FolderContents, public val modified: Map<ContentUri, Long>)

/** Folder listing, file-fact reading, and persisted permission retention needed by [app.cartouche.wire.library.LibraryService]. */
public interface FolderSource {
    public val bytesRead: AtomicLong

    public fun files(tree: ContentUri, depth: FolderDepth, dataFolders: DataFolders): Either<WalkFailure<StorageFailure>, FolderListing>

    public fun facts(platform: PlatformId, file: ListedFile): Either<StorageFailure, FileFacts>

    public fun keepOnly(used: Set<ContentUri>): Either<StorageFailure, Int> = 0.right()
}
