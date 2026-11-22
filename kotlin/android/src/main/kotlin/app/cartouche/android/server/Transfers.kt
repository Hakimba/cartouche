// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.art.Paced
import app.cartouche.android.trace
import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.files.FileFacts
import app.cartouche.core.library.Arriving
import app.cartouche.core.library.ListedFile
import app.cartouche.core.server.Arrival
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.GameDownload
import app.cartouche.core.server.LandedFile
import app.cartouche.core.server.Md5
import app.cartouche.core.server.Percent
import app.cartouche.core.server.RemoteFile
import app.cartouche.core.server.Resume
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.Stage
import app.cartouche.core.server.Take
import app.cartouche.core.server.TransferBook
import app.cartouche.core.server.TransferFailure
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.raise.Raise
import arrow.core.raise.catch
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.recover
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.yield
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import kotlin.time.TimeMark
import kotlin.time.TimeSource

/** Lists the files of a server game: the paired server's. */
internal fun interface GameSource {
    suspend fun download(key: ServerKey): Either<TransferFailure, GameDownload>
}

/**
 * The player's downloads from their server ([Downloads]): [Downloads.AT_ONCE] games at a time, in the order asked,
 * each file written into its console's folder under its arriving name ([Arriving]), resumed where it stopped, checked,
 * then renamed to its own name when the player puts it in ([putIn]), or at once when [autoPutIn] says so (the setting
 * "After a download"). A download only ever creates files: it renames and deletes only those it created
 * ([TransferBook]), and a name already in the folder is a failure, never a file replaced.
 *
 * What the player asks changes the state at once and is kept ([keep]) before anything is written; the files are
 * handled on [files], where the downloads read the server side by side, while the folder's changes (a file made,
 * renamed or deleted, a put-in, the files of one taken back) are made one at a time ([changingFolder]): a download
 * waiting on a slow connection holds no put-in back, and a put-in never meets another change. [told] hears every change of
 * state, [progressed] how far each download under way is, ten times a second at most; [busy] says when a download
 * runs, which the foreground service follows. A download cut by the app's end or [pause] goes on at the next [resume];
 * [pause] and a download taken back drop its connection, off the caller's thread and lock, so that a read waiting on it
 * stops at once.
 * The downloads are those of one server ([serve]): another one's game ids name other games.
 */
internal class Transfers(
    /** The downloads as the last run of the app kept them. */
    book: TransferBook,
    /** Keeps the downloads for the next run, each time they change. */
    private val keep: (TransferBook) -> Unit,
    private val folder: GameFolder,
    private val http: TransferHttp,
    private val source: GameSource,
    /** The headers a file's request carries: the token, for the paired server's URLs only. */
    private val headers: (url: String) -> Map<String, String>,
    private val scope: CoroutineScope,
    private val files: CoroutineDispatcher,
    private val autoPutIn: () -> Boolean,
    private val clock: TimeSource = TimeSource.Monotonic,
    private val progressed: (ServerKey, Percent) -> Unit,
    /** Hears a game's first file, under its own name in its console's folder, each time its download starts or goes on. */
    private val arriving: (ServerKey, ListedFile) -> Unit = { _, _ -> },
    /** Reads what a game's first file holds, once whole and checked; blocking, and long for a whole cartridge's CRC. */
    private val read: (ServerKey, ListedFile) -> Option<FileFacts> = { _, _ -> None },
    /**
     * Hears a game's first file once whole and checked, with what [read] told of it, before it is told downloaded, as it
     * is looked at again ([hear]) and before its put-in renames it; on [files], never under [folderLock].
     */
    private val whole: (ServerKey, ListedFile, Option<FileFacts>) -> Unit = { _, _, _ -> },
    private val told: (Downloads) -> Unit,
) {
    private data class Now(
        val downloads: Downloads,
        val arrivals: Map<ServerKey, Arrival>,
        val dropped: List<Arrival>,
        val server: Option<String>,
        val putIn: Map<ServerKey, Set<FileName>> = emptyMap(),
    ) {
        fun underWay(key: ServerKey): Boolean = key in downloads.underWay

        /** What is kept: everything but how far the download under way is. */
        val book: TransferBook get() = TransferBook.of(downloads, arrivals.values.toList(), dropped, server, putIn)
    }

    /** Why a download stopped short: a failure the player sees, or taken back. */
    private sealed interface Stop {
        data class Failed(val why: TransferFailure) : Stop

        data object Dropped : Stop
    }

    private val state =
        MutableStateFlow(
            Now(
                book.downloads,
                book.arrivals.associateBy(Arrival::key),
                book.dropped,
                book.server,
                book.putIn.associate {
                    it.key to
                        it.names.toSet()
                },
            ),
        )

    private val working = MutableStateFlow(false)

    /** Whether a download runs; the foreground service lasts as long. */
    val busy: StateFlow<Boolean> = working.asStateFlow()

    val now: Downloads get() = state.value.downloads

    /** The names the files of each game put in took in its folder ([ServerCatalogue.downloads]). */
    val putIn: Map<ServerKey, Set<FileName>> get() = state.value.putIn

    val downloads: Flow<Downloads> = state.map { it.downloads }.distinctUntilChanged()

    /** The first game downloading and how far, for the service's notification. */
    val running: Option<Pair<ServerKey, Percent>> get() = now.underWay.firstOrNone().map { it to now.doneOf(it) }

    /** [key]'s title, once its files are listed. */
    fun title(key: ServerKey): Option<String> = state.value.arrivals.getOrNone(key).flatMap { it.download }.map { it.title }

    /** The download of each game under way; guarded by this. */
    private val workers = mutableMapOf<ServerKey, Job>()

    /** Whether [pause] stopped the downloads, and nothing woke them since; guarded by this. */
    private var paused = false

    /** The connection each download reads from now. */
    private val bodies = ConcurrentHashMap<ServerKey, Opened>()

    private val folderLock = Mutex()

    /** What [read] told of each whole file, by its document: a file checked never changes, and is read once. */
    private val facts = ConcurrentHashMap<ContentUri, FileFacts>()

    /** How many files were made: a read a file made meanwhile may have outlived is not kept. */
    private val made = AtomicLong()

    /**
     * Takes up what the last run of the app left: the files of downloads taken back, the games whose files the player
     * deleted meanwhile, a put-in cut short, the queue.
     */
    fun resume() {
        scope.launch(files) {
            changingFolder {
                sweep()
                forgetLost()
                state.value.arrivals.values
                    .filter { arrival -> now.of(arrival.key) == Fetch.Ready && arrival.landed.any { it.stage == Stage.PLACED } }
                    .forEach { place(it.key) }
            }
        }
        wake()
    }

    /** Lets the downloads under way stop where they are, kept first in line: [resume] goes on from there. */
    fun pause() = drop(
        synchronized(this) {
            paused = true
            workers.values.forEach(Job::cancel)
            bodies.values.toList()
        },
    )

    /** [keys] asked for, in their order, into their console's [into] folder; those [byItself] put in once whole. */
    fun ask(keys: List<ServerKey>, into: ContentUri, byItself: Set<ServerKey> = emptySet()): Downloads = change { now ->
        val asked = now.downloads.askAll(keys)
        val arrivals = asked.asked.filter { it !in now.arrivals }.associateWith { Arrival(it, into, byItself = it in byItself) }
        now.copy(downloads = asked, arrivals = now.arrivals + arrivals)
    }.also { wake() }

    /**
     * The downloads become those of [server] (its device id; none when no server is paired): another server's, or a
     * server forgotten, are dropped, their files not yet the player's deleted.
     */
    fun serve(server: Option<String>) {
        change { now -> if (now.server == server) now else Now(Downloads(), emptyMap(), now.dropped + now.arrivals.values, server) }
        scope.launch(files) { changingFolder { sweep() } }
    }

    /** The console's folders were read again: the library says from now on which games are in the player's games. */
    fun libraryRead(): Downloads = change { it.copy(downloads = it.downloads.withoutPutIn()) }.also { recheck() }

    /** The games downloaded, or failed, whose files the player deleted are only on the server again ([Downloads.lost]). */
    fun recheck() {
        scope.launch(files) { changingFolder { forgetLost() } }
    }

    /** [keys] could not be asked for, for [why]. */
    fun refuse(keys: List<ServerKey>, why: TransferFailure): Downloads = change { it.copy(downloads = it.downloads.refused(keys, why)) }

    /**
     * [key] taken back while it waits or downloads: what it created is deleted, its download stops at its next piece, and the first game waiting starts.
     */
    fun cancel(key: ServerKey): Downloads = change { now ->
        val after = now.downloads.cancel(key)
        if (after ==
            now.downloads
        ) {
            now
        } else {
            now.copy(
                downloads = after,
                arrivals = now.arrivals - key,
                dropped =
                    now.dropped + now.arrivals.getOrNone(key).toList(),
            )
        }
    }.also {
        stop(key)
        scope.launch(files) { changingFolder { sweep() } }
        wake()
    }

    /**
     * [key]'s first file under its own name in its console's folder, once its download is listed and until it is put in:
     * its document once whole, to be read, its folder before.
     */
    fun firstFile(key: ServerKey): Option<ListedFile> = state.value.arrivals.getOrNone(key).flatMap { arrival ->
        arrival.download.map { listed ->
            val first = listed.files.head
            val whole = arrival.landed(first.name).filter { it.stage != Stage.WRITING }.map { it.document }
            ListedFile(first.name, whole.getOrElse { arrival.folder }, None, Some(first.size))
        }
    }

    /**
     * [keys]' first files heard again: as [arriving] while they download, as [whole] once downloaded, never while a
     * put-in renames them.
     */
    fun hear(keys: List<ServerKey>) {
        scope.launch(files) {
            // Read off the lock: a file renamed meanwhile only fails to open, and is looked for by its name.
            val (since, looked) =
                changingFolder {
                    made.get() to
                        keys.flatMap { key -> firstFile(key).map { Triple(key, it, now.of(key) == Fetch.Ready) }.toList() }
                }
            looked.forEach { (key, file, ready) -> if (ready) heardWhole(key, file, since) else arriving(key, file) }
        }
    }

    /** [keys] downloaded put in the player's games: their files renamed to their own names. */
    fun putIn(keys: List<ServerKey>) {
        scope.launch(files) {
            keys.filter { now.of(it) == Fetch.Ready }.forEach(::heardWhole)
            changingFolder {
                forgetLost()
                keys.filter { now.of(it) == Fetch.Ready }.forEach { place(it) }
            }
        }
    }

    /**
     * Starts the download of each game under way that has no worker; each one ended or taken back, the next ones start,
     * unless the downloads were paused meanwhile. A worker stopped (paused, its game taken back) is one until it has
     * ended, so that two never write one file: its end wakes the next ones.
     */
    @Synchronized
    private fun wake() {
        // The plugin's end: a worker launched now would end at once, and its end wake the next ones, endlessly.
        if (!scope.isActive) return
        paused = false
        now.underWay.filterNot { key -> workers.getOrNone(key).isSome { !it.isCompleted } }.forEach { key ->
            val worker = scope.launch(files, CoroutineStart.LAZY) { settle(key, fetch(key)) }
            workers[key] = worker
            worker.invokeOnCompletion { stop ->
                val goOn =
                    synchronized(this) {
                        if (workers.getOrNone(key).isSome { it === worker }) workers -= key
                        working.value = workers.isNotEmpty()
                        !paused
                    }
                if (goOn && (stop == null || stop is CancellationException)) wake()
            }
            worker.start()
        }
        working.value = workers.isNotEmpty()
    }

    /** [key]'s download taken back: its worker stops at its next piece, its connection dropped as soon as it can be. */
    private fun stop(key: ServerKey) = drop(
        synchronized(this) {
            workers.getOrNone(key).onSome(Job::cancel)
            bodies.getOrNone(key).toList()
        },
    )

    /**
     * [open] connections dropped on [files], each whatever the others do: never on the caller's thread, which may be the
     * main one, nor under this lock; none once the plugin has ended, whose process ends with them.
     */
    private fun drop(open: List<Opened>) {
        if (open.isEmpty()) return
        scope.launch(files) {
            open.forEach { connection ->
                Either.catch { connection.cancel() }.onLeft { trace("transfer") { "a connection not dropped: ${it.javaClass.simpleName}" } }
            }
        }
    }

    private suspend fun settle(key: ServerKey, end: Either<Stop, Unit>) {
        // Taken back, and maybe asked again since: how this worker ended is no longer the game's.
        currentCoroutineContext().ensureActive()
        lastTold -= key
        end.fold(
            { stop ->
                when (stop) {
                    is Stop.Failed -> change { it.copy(downloads = it.downloads.failed(key, stop.why)) }
                    Stop.Dropped -> Unit
                }
            },
            {
                heardWhole(key)
                // Taken back and asked again while its file was read: the game under way is the new download's, unmade.
                if (autoPutIn() || state.value.arrivals.getOrNone(key).isSome { it.byItself }) {
                    changingFolder { if (state.value.arrivals.getOrNone(key).isSome { it.complete }) place(key, arriving = true) }
                } else {
                    change { now ->
                        if (now.arrivals.getOrNone(key).isSome { it.complete }) now.copy(downloads = now.downloads.arrived(key)) else now
                    }
                }
            },
        )
        trace("transfer") { "$key: ${end.fold({ it.toString() }) { "ready" }}" }
    }

    /** Brings every file of [key] whole and checked into its folder. */
    private suspend fun fetch(key: ServerKey): Either<Stop, Unit> = either {
        val listed =
            arrival(key).download.getOrElse {
                source.download(key).failed().bind().also { listed -> update(key) { it.copy(download = Some(listed)) } }
            }
        // Resumed or taken up, a download makes no new file: it is heard as it starts all the same.
        firstFile(key).onSome { arriving(key, it) }
        // A file it made that is gone, or checked but no longer whole, is brought again.
        listed.files.forEach { file ->
            arrival(key).landed(file.name).filter { it.stage != Stage.PLACED }.onSome { landed ->
                val size = folder.size(landed.document).failed().bind()
                if (size.isNone() || (landed.stage == Stage.CHECKED && size != Some(file.size))) {
                    changingFolder {
                        size.onSome { folder.delete(landed.document) }
                        update(key) { it.without(file.name) }
                    }
                }
            }
        }
        val have =
            listed.files.map { file ->
                arrival(key).landed(file.name).fold({ 0L }) { folder.size(it.document).failed().bind().getOrElse { 0L } }
            }
        val total = listed.files.sumOf { it.size }
        Resume.room(total - have.sum(), folder.free(arrival(key).folder)).failed().bind()
        var before = 0L
        listed.files.forEach { file ->
            bring(key, file, fresh = false) { written -> progress(key, before + written, total) }
            before += file.size
        }
    }

    /** Brings [file] whole and checked: started again from nothing when [fresh]. */
    private suspend fun Raise<Stop>.bring(key: ServerKey, file: RemoteFile, fresh: Boolean, progress: (Long) -> Unit) {
        val landed = arrival(key).landed(file.name).getOrElse { changingFolder { create(key, file) } }
        if (landed.stage != Stage.WRITING) return
        val have = if (fresh) 0L else folder.size(landed.document).failed().bind().getOrElse { 0L }.let { if (it > file.size) 0L else it }
        // The MD5 is taken as the bytes are written: only what a former run wrote is read back, once.
        val digest = file.md5.map { MessageDigest.getInstance("MD5") }
        digest.onSome { hash(key, landed, it, have) }
        if (have < file.size) {
            val asked =
                Resume.range(have).fold({ emptyMap() }) { range ->
                    mapOf("Range" to range) +
                        landed.version.fold({ emptyMap() }) { mapOf("If-Range" to it) }
                }
            val again =
                http.open(file.url, headers(file.url) + asked).failed().bind().use { opened ->
                    bodies[key] = opened
                    try {
                        // Paused or taken back while it opened: no one dropped this connection.
                        currentCoroutineContext().ensureActive()
                        when (val take = Resume.take(have, file.size, opened.status, opened.contentRange).failed().bind()) {
                            Take.Again -> true
                            is Take.From -> {
                                update(key) { it.with(landed.copy(version = opened.version)) }
                                write(key, landed, file, opened.body, take.offset, digest, progress)
                                false
                            }
                        }
                    } finally {
                        bodies.remove(key, opened)
                    }
                }
            if (again) return bring(key, file, fresh = true, progress)
        }
        check(key, landed, file, digest)
    }

    /**
     * A new file of [file]'s arriving name, once neither it nor the file's own name is in the folder, the one being
     * made kept first; an arriving file the download was making as the app was killed is taken up. Under [folderLock];
     * the files of the downloads taken back are deleted first, so that none of theirs is taken for a name in use.
     */
    private fun Raise<Stop>.create(key: ServerKey, file: RemoteFile): LandedFile {
        sweep()
        val arrival = arrival(key)
        val children = folder.children(arrival.folder).failed().bind()
        val arriving = Arriving.nameOf(file.name)
        ensure(file.name.value.lowercase() !in children) { Stop.Failed(TransferFailure.NameTaken(file.name)) }
        val document =
            children.getOrNone(arriving.value.lowercase()).fold({
                ensure(update(key) { it.copy(creating = Some(file.name)) }) { Stop.Dropped }
                folder.create(arrival.folder, arriving).failed().bind()
            }) { found ->
                ensure(arrival.creating == Some(file.name)) { Stop.Failed(TransferFailure.NameTaken(arriving)) }
                found
            }
        // A file made anew under a name swept before holds what it will be written with, not what was read of it.
        made.incrementAndGet()
        facts -= document
        val landed = LandedFile(file.name, document, Stage.WRITING)
        update(key) { if (it.creating == Some(file.name)) it.with(landed).copy(creating = None) else it }
        // Taken back while it was made, and maybe asked again since: the file is no longer this download's.
        ensure(state.value.arrivals.getOrNone(key).isSome { it.landed(file.name) == Some(landed) }) {
            folder.delete(document)
            Stop.Dropped
        }
        return landed
    }

    private suspend fun Raise<Stop>.write(
        key: ServerKey,
        landed: LandedFile,
        file: RemoteFile,
        body: InputStream,
        from: Long,
        digest: Option<MessageDigest>,
        progress: (Long) -> Unit,
    ) {
        if (from == 0L) digest.onSome { it.reset() }
        folder.write(landed.document, fresh = from == 0L).failed().bind().use { out ->
            val buffer = ByteArray(BUFFER_BYTES)
            var written = from
            var count = read(key, landed, body, buffer, TransferFailure.NetworkLost)
            while (count >= 0) {
                ensure(written + count <= file.size) { Stop.Failed(TransferFailure.Damaged(file.name)) }
                put(out, buffer, count, file.size - written)
                digest.onSome { it.update(buffer, 0, count) }
                written += count
                progress(written)
                between(key, landed)
                count = read(key, landed, body, buffer, TransferFailure.NetworkLost)
            }
            // A connection closed early ends the body as if whole: what came is kept, the rest asked for next time.
            ensure(written == file.size) { Stop.Failed(TransferFailure.NetworkLost) }
        }
    }

    /** [landed] checked against [file]: kept once whole, deleted otherwise, so that asking again downloads it anew. */
    private suspend fun Raise<Stop>.check(key: ServerKey, landed: LandedFile, file: RemoteFile, digest: Option<MessageDigest>) {
        ensure(wanted(key, landed)) { Stop.Dropped }
        val size = folder.size(landed.document).failed().bind().getOrElse { -1L }
        val md5 = digest.flatMap { Md5.parse(it.digest().joinToString("") { byte -> "%02x".format(byte) }) }
        Resume
            .checked(file, size, md5)
            .onLeft {
                changingFolder {
                    folder.delete(landed.document)
                    update(key) { arrival -> arrival.without(file.name) }
                }
            }.failed()
            .bind()
        // Taken back and asked again since it was found wanted: the file, about to be swept, is not the new download's.
        var mine = false
        update(key) { arrival ->
            arrival.landed(file.name).filter { it.document == landed.document }.fold({ arrival }) { kept ->
                mine = true
                arrival.with(kept.copy(stage = Stage.CHECKED))
            }
        }
        ensure(mine) { Stop.Dropped }
    }

    /** [digest] fed with the first [have] bytes of [landed], written by a former run. */
    private suspend fun Raise<Stop>.hash(key: ServerKey, landed: LandedFile, digest: MessageDigest, have: Long) {
        if (have == 0L) return
        folder.read(landed.document).failed().bind().use { input ->
            val buffer = ByteArray(BUFFER_BYTES)
            var left = have
            while (left > 0) {
                val count = read(key, landed, input, buffer, TransferFailure.NoWriteAccess)
                ensure(count >= 0) { Stop.Failed(TransferFailure.Damaged(landed.name)) }
                val taken = minOf(count.toLong(), left).toInt()
                digest.update(buffer, 0, taken)
                left -= taken
                between(key, landed)
            }
        }
    }

    /** Between two pieces: stops when paused or taken back, and lets the other downloads' pieces in. */
    private suspend fun Raise<Stop>.between(key: ServerKey, landed: LandedFile) {
        currentCoroutineContext().ensureActive()
        ensure(wanted(key, landed)) { Stop.Dropped }
        yield()
    }

    /**
     * Renames [key]'s files to their own names, all or none: a name taken meanwhile by a file of the player's puts the
     * ones already renamed back, and the game stays downloaded, failed for that name. Under [folderLock].
     */
    private fun place(key: ServerKey, arriving: Boolean = false) {
        val placed =
            either {
                val arrival = state.value.arrivals.getOrNone(key).getOrElse { raise(TransferFailure.NoWriteAccess) }
                val waiting = arrival.landed.filter { it.stage == Stage.CHECKED }
                val names = folder.children(arrival.folder).bind()
                waiting.forEach { ensure(it.name.value.lowercase() !in names) { TransferFailure.NameTaken(it.name) } }
                waiting.fold(emptyList<LandedFile>()) { done, landed ->
                    val renamed = folder.rename(landed.document, landed.name).onLeft { putBack(key, done) }.bind()
                    done + landed.copy(document = renamed, stage = Stage.PLACED).also { now -> update(key) { it.with(now) } }
                }
                arrival.landed.map { it.name }.toSet()
            }
        // A game put in [arriving], by itself, goes from downloading to in its games in one change: never told downloaded.
        change { now ->
            val downloads = if (arriving) now.downloads.arrived(key) else now.downloads
            placed.fold(
                { why -> now.copy(downloads = downloads.notPutIn(key, why)) },
                { names -> now.copy(downloads = downloads.putIn(key), arrivals = now.arrivals - key, putIn = now.putIn + (key to names)) },
            )
        }
        trace("transfer") { "$key put in: ${placed.fold({ it.toString() }) { "done" }}" }
    }

    private fun heardWhole(key: ServerKey) {
        val since = made.get()
        firstFile(key).onSome { heardWhole(key, it, since) }
    }

    /** [file], found whole when [made] was [since], heard. */
    private fun heardWhole(key: ServerKey, file: ListedFile, since: Long) {
        val told =
            facts.getOrNone(file.uri).recover {
                // A storage provider names a document by its path: deleted and made anew since, it is another file.
                read(key, file).onSome { if (made.get() == since) facts[file.uri] = it }.bind()
            }
        whole(key, file, told)
    }

    private fun putBack(key: ServerKey, placed: List<LandedFile>) {
        placed.forEach { landed ->
            folder.rename(landed.document, Arriving.nameOf(landed.name)).onRight { back ->
                update(key) { it.with(landed.copy(document = back, stage = Stage.CHECKED)) }
            }
        }
    }

    /**
     * Forgets each game downloaded, or failed, of which a file it made is gone from its folder, and deletes the rest of
     * them. Under [folderLock].
     */
    private fun forgetLost() {
        val names =
            buildMap {
                state.value.arrivals.values
                    .filter { now.settled(it.key) }
                    .map { it.folder }
                    .distinct()
                    .forEach { into -> folder.children(into).onRight { put(into, it.keys) } }
            }
        if (names.isEmpty()) return
        change { now ->
            val lost = now.downloads.lost(now.arrivals.values, names)
            now.copy(
                downloads = lost.fold(now.downloads) { downloads, arrival -> downloads.forget(arrival.key) },
                arrivals = now.arrivals - lost.map(Arrival::key).toSet(),
                dropped = now.dropped + lost,
            )
        }
        sweep()
    }

    /**
     * Deletes the files the downloads taken back created, and only those not yet the player's; one that cannot be
     * deleted now (the access taken back) is tried again at the next start. Under [folderLock].
     */
    private fun sweep() {
        state.value.dropped.forEach { arrival ->
            either {
                arrival.landed.filter { it.stage != Stage.PLACED }.forEach { folder.delete(it.document).bind() }
                // Found by its name only: a download asked again since may have made a file of that name, which is its own.
                arrival.creating
                    .filter { name ->
                        state.value.arrivals.values.none { it.folder == arrival.folder && owns(it, name) }
                    }.onSome { name ->
                        folder
                            .children(arrival.folder)
                            .bind()
                            .getOrNone(Arriving.nameOf(name).value.lowercase())
                            .onSome { folder.delete(it).bind() }
                    }
            }.onRight { change { now -> now.copy(dropped = now.dropped - arrival) } }
        }
    }

    private fun owns(arrival: Arrival, name: FileName): Boolean = arrival.creating == Some(name) || arrival.landed(name).isSome()

    /** Whether [landed] is still the file of [key]'s download under way: not taken back, nor asked again since. */
    private fun wanted(key: ServerKey, landed: LandedFile): Boolean = state.value.let { now ->
        now.underWay(key) &&
            now.arrivals.getOrNone(key).isSome { it.landed(landed.name).isSome { l -> l.document == landed.document } }
    }

    /** When each download under way last told how far it is. */
    private val lastTold = ConcurrentHashMap<ServerKey, TimeMark>()

    private fun progress(key: ServerKey, done: Long, total: Long) {
        if (!lastTold.getOrNone(key).isSome { it.elapsedNow() < Paced.EVERY }) {
            lastTold[key] = clock.markNow()
            change { it.copy(downloads = it.downloads.at(key, Percent.of(done, total))) }
        }
    }

    private fun Raise<Stop>.arrival(key: ServerKey): Arrival = state.value.arrivals.getOrNone(key).getOrElse { raise(Stop.Dropped) }

    /** [key]'s arrival changed by [how], kept; false when it was taken back meanwhile. */
    private fun update(key: ServerKey, how: (Arrival) -> Arrival): Boolean {
        var found = false
        change { now ->
            now.arrivals.getOrNone(key).fold({ now }) { arrival ->
                found = true
                now.copy(arrivals = now.arrivals + (key to how(arrival)))
            }
        }
        return found
    }

    @Synchronized
    private fun change(how: (Now) -> Now): Downloads {
        val before = state.value
        val after = state.updateAndGet(how)
        if (after.book != before.book) keep(after.book)
        if (after.downloads.onlyFurther(before.downloads)) {
            after.downloads.furtherThan(before.downloads).forEach(progressed)
        } else if (after.downloads != before.downloads) {
            told(after.downloads)
        }
        return after.downloads
    }

    /** A read failed because its download was paused or taken back meanwhile, its connection closed, is no failure. */
    private suspend fun Raise<Stop>.read(
        key: ServerKey,
        landed: LandedFile,
        input: InputStream,
        buffer: ByteArray,
        failure: TransferFailure,
    ): Int = catch({ input.read(buffer) }) { _: IOException ->
        between(key, landed)
        raise(Stop.Failed(failure))
    }

    /** The folder's changes, one at a time: a download's file made or deleted, a put-in, the files swept. */
    private suspend inline fun <T> changingFolder(change: () -> T): T = folderLock.withLock { change() }

    private fun Raise<Stop>.put(out: OutputStream, buffer: ByteArray, count: Int, needed: Long) =
        catch({ out.write(buffer, 0, count) }) { e: IOException -> raise(Stop.Failed(e.writeFailure(needed))) }

    private fun <T> Either<TransferFailure, T>.failed(): Either<Stop, T> = mapLeft(Stop::Failed)

    private companion object {
        const val BUFFER_BYTES = 256 * 1024
    }
}
