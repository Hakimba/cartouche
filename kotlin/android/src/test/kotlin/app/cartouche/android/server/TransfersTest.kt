// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.Threads
import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.files.FileFacts
import app.cartouche.core.library.ListedFile
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.Arrival
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.EndedGame
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.GameDownload
import app.cartouche.core.server.LandedFile
import app.cartouche.core.server.Md5
import app.cartouche.core.server.Percent
import app.cartouche.core.server.RemoteFile
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.Stage
import app.cartouche.core.server.TransferBook
import app.cartouche.core.server.TransferBookFormat
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.uri
import app.cartouche.wire.Failed
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrNone
import arrow.core.right
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.collections.shouldContain
import io.kotest.matchers.maps.shouldContainAll
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.constant
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.map
import io.kotest.property.arbitrary.subsequence
import io.kotest.property.checkAll
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.withTimeout
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

@Config(sdk = [30, 35])
@RunWith(RobolectricTestRunner::class)
class TransfersTest {
    private val into = uri("content://folder/tree/ps1")

    private fun bytes(seed: Int, size: Int) = ByteArray(size) { (it * 31 + seed).toByte() }

    private fun md5(bytes: ByteArray) = Md5.parse(MessageDigest.getInstance("MD5").digest(bytes).joinToString("") { "%02x".format(it) })

    /** A game of two discs and their playlist, as RomM serves a multi-file game; and games of one file. */
    private val discs = ServerKey(PlatformId("psx"), 1)
    private val single = ServerKey(PlatformId("psx"), 2)
    private val third = ServerKey(PlatformId("psx"), 3)
    private val fourth = ServerKey(PlatformId("psx"), 4)
    private val fifth = ServerKey(PlatformId("psx"), 5)
    private val served =
        mapOf(
            discs to listOf("Discs (Disc 1).chd" to bytes(1, 7_000), "Discs (Disc 2).chd" to bytes(2, 6_000), "Discs.m3u" to bytes(3, 40)),
            single to listOf("Single (Europe).iso" to bytes(4, 9_000)),
            third to listOf("Third (Japan).iso" to bytes(5, 4_000)),
            fourth to listOf("Fourth (USA).iso" to bytes(6, 5_000)),
            fifth to listOf("Fifth (Europe).iso" to bytes(7, 3_000)),
        )
    private val urls = served.values.flatten().associate { (name, bytes) -> "http://server/$name" to bytes }

    private val source =
        GameSource { key ->
            GameDownload.of(
                key,
                "Game",
                served.getValue(key).map { (name, bytes) ->
                    RemoteFile(FileName(name), bytes.size.toLong(), md5(bytes), "http://server/$name")
                },
            )
        }

    /** The book as kept on the device, read by the next run. */
    private var kept = TransferBook.EMPTY

    private inner class Run(
        val folder: FakeGameFolder = FakeGameFolder(),
        val http: FakeTransferHttp = FakeTransferHttp(urls),
        val autoPutIn: Boolean = false,
        /** The folder the downloads write into: [folder], unless a test gives the documents provider's. */
        on: GameFolder = folder,
    ) {
        val scope = TestScope(StandardTestDispatcher())
        val told = mutableListOf<Downloads>()
        val progress = mutableListOf<Pair<ServerKey, Percent>>()
        val firstFiles = mutableListOf<Pair<ServerKey, FileName>>()

        /** Each whole file heard: its document, the folder's names then, and whether its game was told downloaded. */
        val wholes = mutableListOf<Triple<ContentUri, Set<String>, Boolean>>()

        /** How many whole files were read; and what each one heard does then. */
        var reads = 0
        var hearing: (ServerKey) -> Unit = {}

        /** What each whole file heard was told to hold. */
        val heard = mutableListOf<Option<FileFacts>>()

        /** Every book kept, in turn. */
        val books = mutableListOf<TransferBook>()
        val transfers =
            Transfers(
                TransferBookFormat.decode(TransferBookFormat.encode(kept)).shouldBeRight(),
                {
                    kept = it
                    books += it
                },
                on,
                http,
                source,
                { mapOf("Authorization" to "Bearer t") },
                scope,
                StandardTestDispatcher(scope.testScheduler),
                { autoPutIn },
                progressed = { key, done -> progress += key to done },
                arriving = { key, file -> firstFiles += key to file.name },
                read = { _, _ ->
                    reads++
                    Some(FileFacts.Serial("read $reads"))
                },
                whole = { key, file, facts ->
                    wholes += Triple(file.uri, folder.files.keys, told.any { it.of(key) == Fetch.Ready })
                    heard += facts
                    hearing(key)
                },
            ) { told += it }

        fun settle() = scope.testScheduler.advanceUntilIdle()

        fun of(key: ServerKey) = transfers.now.of(key)
    }

    private fun arrived(key: ServerKey) = served.getValue(key).associate { (name, bytes) -> "$name.ready" to bytes.toList() }

    private fun placed(key: ServerKey) = served.getValue(key).associate { (name, bytes) -> name to bytes.toList() }

    private fun FakeGameFolder.contents() = files.mapValues { it.value.toList() }

    @Test
    fun `INV-26 a game of several files arrives as arriving files, checked, and putting it in gives each its own name`() {
        val run = Run()
        run.transfers.ask(listOf(discs, single), into)
        run.of(discs) shouldBe Fetch.Running(Percent.NONE)
        run.settle()
        run.of(discs) shouldBe Fetch.Ready
        run.of(single) shouldBe Fetch.Ready
        run.folder.contents() shouldBe arrived(discs) + arrived(single)
        run.http.asked.forEach { it["Authorization"] shouldBe "Bearer t" }
        run.transfers.putIn(listOf(discs))
        run.settle()
        run.of(discs) shouldBe Fetch.PutIn
        run.folder.contents() shouldBe placed(discs) + arrived(single)
    }

    @Test
    fun `three games download together, piece after piece in turn, and the fourth starts as soon as one of them ends`() {
        val run = Run()
        val games = listOf(discs, single, third, fourth)
        run.transfers.ask(games, into)
        games.take(3).forEach { run.of(it) shouldBe Fetch.Running(Percent.NONE) }
        run.of(fourth) shouldBe Fetch.Waiting
        run.settle()
        games.forEach { run.of(it) shouldBe Fetch.Ready }
        val reads = run.http.reads.map { url -> games.single { key -> served.getValue(key).any { "http://server/${it.first}" == url } } }
        val reading = games.associateWith { reads.indexOf(it)..reads.lastIndexOf(it) }
        reads.indices.maxOf { at -> reading.values.count { at in it } } shouldBe 3
        (reading.getValue(fourth).first > games.take(3).minOf { reading.getValue(it).last }) shouldBe true
        // How far each one is goes apart from its changes of state.
        run.progress.map { it.first }.toSet() shouldBe games.toSet()
        val states =
            run.told.map { told ->
                games.map { told.of(it).let { fetch -> if (fetch is Fetch.Running) Fetch.Running(Percent.NONE) else fetch } }
            }
        states.zipWithNext().none { (before, after) -> before == after } shouldBe true
    }

    @Test
    fun `a game taken back while three download lets the first one waiting start before the others end`() {
        val run = Run()
        run.transfers.ask(listOf(single, discs, third, fourth), into)
        run.http.reading = { if (it >= 2_000 && run.of(single) is Fetch.Running) run.transfers.cancel(single) }
        run.settle()
        run.of(single) shouldBe Fetch.OnServer
        listOf(discs, third, fourth).forEach { run.of(it) shouldBe Fetch.Ready }
        val reads = run.http.reads
        (reads.indexOf("http://server/Fourth (USA).iso") < reads.lastIndexOf("http://server/Third (Japan).iso")) shouldBe true
        run.folder.contents() shouldBe arrived(discs) + arrived(third) + arrived(fourth)
    }

    @Test
    fun `three downloads stopped with the app go on together at its next start, each from the byte it reached`() {
        val first = Run()
        first.http.reading = { if (it >= 2_000) first.transfers.pause() }
        first.transfers.ask(listOf(single, third, fourth), into)
        first.settle()
        val reached = first.folder.files.values.map { "bytes=${it.size}-" }
        val next = Run(folder = first.folder)
        listOf(single, third, fourth).forEach { (next.of(it) is Fetch.Running) shouldBe true }
        next.transfers.resume()
        next.settle()
        listOf(single, third, fourth).forEach { next.of(it) shouldBe Fetch.Ready }
        next.http.asked.map { it.getValue("Range") }.sorted() shouldBe reached.sorted()
        next.folder.contents() shouldBe arrived(single) + arrived(third) + arrived(fourth)
    }

    @Test
    fun `a game's first file is heard as its download starts, and again as it goes on at the app's next start`() {
        val first = Run()
        first.http.reading = { if (it >= 2_000) first.transfers.pause() }
        first.transfers.ask(listOf(discs), into)
        first.settle()
        first.firstFiles shouldBe listOf(discs to FileName("Discs (Disc 1).chd"))
        val next = Run(folder = first.folder)
        next.transfers.resume()
        next.settle()
        next.of(discs) shouldBe Fetch.Ready
        next.firstFiles shouldBe listOf(discs to FileName("Discs (Disc 1).chd"))
    }

    @Test
    fun `a game downloaded is put in at once when the player chose so, never told downloaded first`() {
        val run = Run(autoPutIn = true)
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.PutIn
        run.folder.contents() shouldBe placed(single)
        run.told.none { it.of(single) == Fetch.Ready } shouldBe true
    }

    @Test
    fun `the games of a console asked whole are put in once downloaded whatever the setting, the others wait for the player`() {
        val run = Run()
        run.transfers.ask(listOf(discs), into, byItself = setOf(discs))
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(discs) shouldBe Fetch.PutIn
        run.of(single) shouldBe Fetch.Ready
        // A game of several files keeps the names its files took: the library read again tells it is in the games.
        run.transfers.putIn shouldBe mapOf(discs to served.getValue(discs).map { FileName(it.first) }.toSet())
        Run(folder = run.folder).transfers.putIn shouldBe run.transfers.putIn
    }

    @Test
    fun `a put-in asked while another game downloads is done between its pieces, not after it`() {
        val run = Run()
        run.transfers.ask(listOf(discs), into)
        run.settle()
        var placedMidway = false
        run.http.reading = { at -> if (at in 2_000 until 9_000 && run.of(discs) == Fetch.PutIn) placedMidway = true }
        run.transfers.ask(listOf(single), into)
        run.transfers.putIn(listOf(discs))
        run.settle()
        placedMidway shouldBe true
        run.folder.contents() shouldBe placed(discs) + arrived(single)
    }

    @Test
    fun `the downloads are those of one server, and another one's, or a server forgotten, are dropped with their files`() {
        val run = Run()
        run.transfers.serve(Some("device-a"))
        run.transfers.ask(listOf(discs), into)
        run.settle()
        run.http.cutAt = Some(3_000)
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.transfers.serve(Some("device-a"))
        run.of(discs) shouldBe Fetch.Ready
        run.transfers.serve(Some("device-b"))
        run.settle()
        run.of(discs) shouldBe Fetch.OnServer
        run.of(single) shouldBe Fetch.OnServer
        run.folder.contents() shouldBe emptyMap()
        Run(folder = run.folder).of(discs) shouldBe Fetch.OnServer
    }

    @Test
    fun `once the console is read again, a game put in is the library's, and deleted since it is only on the server again`() {
        val run = Run()
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.transfers.putIn(listOf(single))
        run.settle()
        run.of(single) shouldBe Fetch.PutIn
        run.transfers.libraryRead()
        run.of(single) shouldBe Fetch.OnServer
        Run(folder = run.folder).of(single) shouldBe Fetch.OnServer
    }

    @Test
    fun `a game downloaded whose file the player deleted is only on the server again when put in, and asked again downloads anew`() {
        val run = Run()
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.folder.remove("Single (Europe).iso.ready")
        run.transfers.putIn(listOf(single))
        run.settle()
        run.of(single) shouldBe Fetch.OnServer
        val requests = run.http.asked.size
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Ready
        run.http.asked.drop(requests).none { "Range" in it } shouldBe true
        run.folder.contents() shouldBe arrived(single)
    }

    @Test
    fun `games downloaded or failed whose files the player deleted are only on the server again once looked at, the others stay`() {
        val run = Run()
        run.transfers.ask(listOf(single, discs, third), into)
        run.settle()
        run.http.cutAt = Some(2_000)
        run.transfers.ask(listOf(fourth), into)
        run.settle()
        run.of(fourth) shouldBe Fetch.Failed(TransferFailure.NetworkLost)
        run.folder.remove("Single (Europe).iso.ready")
        run.folder.remove("Discs.m3u.ready")
        run.folder.remove("Fourth (USA).iso.ready")
        run.transfers.recheck()
        run.settle()
        listOf(single, discs, fourth).forEach { run.of(it) shouldBe Fetch.OnServer }
        run.of(third) shouldBe Fetch.Ready
        run.folder.contents() shouldBe arrived(third)
        run.folder.remove("Third (Japan).iso.ready")
        Run(folder = run.folder).apply {
            transfers.resume()
            settle()
            of(third) shouldBe Fetch.OnServer
        }
    }

    @Test
    fun `INV-01 a put-in cut short whose other file the player deleted keeps the file already put in, the rest swept`() {
        val folder = FakeGameFolder()
        val (first, second, playlist) = served.getValue(discs)
        val placed = folder.add(first.first, first.second)
        val gone = folder.add("${second.first}.ready", second.second)
        val waiting = folder.add("${playlist.first}.ready", playlist.second)
        folder.remove("${second.first}.ready")
        val listed = runBlocking { source.download(discs) }.shouldBeRight()
        val landed =
            listOf(
                LandedFile(FileName(first.first), placed, Stage.PLACED),
                LandedFile(FileName(second.first), gone, Stage.CHECKED),
                LandedFile(FileName(playlist.first), waiting, Stage.CHECKED),
            )
        kept = TransferBook(emptyList(), listOf(EndedGame(discs, Fetch.Ready)), listOf(Arrival(discs, into, Some(listed), landed)))
        val run = Run(folder = folder)
        run.transfers.recheck()
        run.settle()
        run.of(discs) shouldBe Fetch.OnServer
        run.folder.contents() shouldBe mapOf(first.first to first.second.toList())
    }

    @Test
    fun `a game taken back and asked again while a read waits downloads anew, never failed by the worker taken back`() {
        val run = Run()
        var again = false
        run.http.reading = { at ->
            if (!again && at >= 2_000) {
                again = true
                run.transfers.cancel(single)
                run.transfers.ask(listOf(single), into)
                // The read the download taken back was waiting in fails.
                throw IOException("connection reset")
            }
        }
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Ready
        run.folder.contents() shouldBe arrived(single)
    }

    @Test
    fun `a download paused and taken up again before its worker stopped goes on`() {
        val run = Run()
        var paused = false
        run.http.reading = { at ->
            if (!paused && at >= 2_000) {
                paused = true
                run.transfers.pause()
                run.transfers.resume()
            }
        }
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Ready
    }

    /**
     * A server whose [stalled] files never come: each read waits until its connection is dropped; the first answer for
     * [slow] waits for [answer]. Remembers the threads that dropped and closed each connection.
     */
    private inner class Stalling(private val stalled: Set<String>, private val slow: String = "") : TransferHttp {
        private val fast = FakeTransferHttp(urls)
        private val answered = AtomicBoolean(false)
        val reading: MutableSet<String> = ConcurrentHashMap.newKeySet()
        val opening = CountDownLatch(1)
        val answer = CountDownLatch(1)

        /** What dropping a connection waits for; and whether it then fails. */
        var dropping: () -> Unit = {}
        var failing = false
        val droppedOn: MutableList<Thread> = CopyOnWriteArrayList()
        val closedOn: MutableList<Thread> = CopyOnWriteArrayList()

        override fun open(url: String, headers: Map<String, String>): Either<TransferFailure, Opened> {
            val name = url.substringAfterLast('/')
            if (name == slow && answered.compareAndSet(false, true)) {
                opening.countDown()
                answer.await()
            }
            if (name !in stalled) return fast.open(url, headers)
            val dropped = CountDownLatch(1)
            val body =
                object : InputStream() {
                    override fun read(): Int = throw UnsupportedOperationException()

                    override fun read(b: ByteArray, off: Int, len: Int): Int {
                        reading += name
                        dropped.await()
                        throw IOException("connection dropped")
                    }
                }
            val drop = {
                droppedOn += Thread.currentThread()
                dropping()
                dropped.countDown()
                if (failing) throw IllegalStateException("the connection is gone")
            }
            return Opened(200, None, None, body, drop) { closedOn += Thread.currentThread() }.right()
        }
    }

    /** Downloads on the app's own threads, from [http] into [folder]. */
    private fun onThreads(
        folder: FakeGameFolder,
        http: TransferHttp,
        book: TransferBook = TransferBook.EMPTY,
        read: (ServerKey, ListedFile) -> Option<FileFacts> = { _, _ -> None },
        whole: (ServerKey, ListedFile, Option<FileFacts>) -> Unit = { _, _, _ -> },
    ) = Transfers(
        book,
        {},
        folder,
        http,
        source,
        { emptyMap() },
        CoroutineScope(SupervisorJob() + Dispatchers.IO),
        Threads.TRANSFER,
        { false },
        progressed = { _, _ -> },
        read = read,
        whole = whole,
    ) {}

    private suspend fun until(what: () -> Boolean) = withTimeout(5_000) { while (!what()) delay(10) }

    @Test
    fun `downloads stalled on their server, and one taken back before its server answered, hold back neither a put-in nor a pause`(): Unit =
        runBlocking {
            val folder = FakeGameFolder()
            val http = Stalling(setOf("Discs (Disc 1).chd", "Fourth (USA).iso", "Fifth (Europe).iso"), slow = "Third (Japan).iso")
            val transfers = onThreads(folder, http)
            transfers.ask(listOf(single), into)
            until { transfers.now.of(single) == Fetch.Ready }
            transfers.ask(listOf(third, discs, fourth, fifth), into)
            until { http.opening.count == 0L && http.reading.containsAll(setOf("Discs (Disc 1).chd", "Fourth (USA).iso")) }
            // Its worker waits for the server's answer until it comes: the next in line starts, and stalls too.
            transfers.cancel(third)
            transfers.ask(listOf(third), into)
            until { "Fifth (Europe).iso" in http.reading }
            transfers.putIn(listOf(single))
            until { transfers.now.of(single) == Fetch.PutIn }
            transfers.pause()
            http.answer.countDown()
            until { !transfers.busy.value }
            folder.contents().keys shouldContain "Single (Europe).iso"
        }

    @Test
    fun `a pause or a take-back drops connections off the caller's thread and lock, and only the worker reading closes its body`(): Unit =
        runBlocking {
            val http = Stalling(setOf("Single (Europe).iso", "Third (Japan).iso"))
            val slowDrop = CountDownLatch(1)
            http.dropping = { slowDrop.await() }
            val transfers = onThreads(FakeGameFolder(), http)
            transfers.ask(listOf(single, third), into)
            until { http.reading.size == 2 }
            // The notification's Cancel, or Android's timeout, on the main thread, where no connection may be read.
            val returned = CountDownLatch(1)
            val main =
                thread {
                    transfers.cancel(third)
                    transfers.pause()
                    // A connection slow to drop holds no other download's change back.
                    transfers.ask(listOf(fourth), into)
                    returned.countDown()
                }
            returned.await(5, TimeUnit.SECONDS) shouldBe true
            until { transfers.now.of(fourth) == Fetch.Ready }
            slowDrop.countDown()
            transfers.pause()
            until { !transfers.busy.value }
            http.droppedOn.isNotEmpty() shouldBe true
            http.closedOn.isNotEmpty() shouldBe true
            (http.droppedOn + http.closedOn).none { it === main } shouldBe true
        }

    @Test
    fun `the plugin's end while games download stops their workers, starting no other`() {
        val failures = mutableListOf<Throwable>()
        val scope = CoroutineScope(SupervisorJob() + CoroutineExceptionHandler { _, e -> failures += e })
        val files = StandardTestDispatcher()
        val transfers =
            Transfers(
                TransferBook.EMPTY,
                {},
                FakeGameFolder(),
                FakeTransferHttp(
                    urls,
                ),
                source,
                { emptyMap() },
                scope,
                files,
                { false },
                progressed = {
                    _,
                    _,
                    ->
                },
            ) {}
        transfers.ask(listOf(discs, single, third, fourth), into)
        scope.cancel()
        files.scheduler.advanceUntilIdle()
        failures shouldBe emptyList()
        transfers.busy.value shouldBe false
    }

    @Test
    fun `a file checked as its game is taken back and asked again is never kept for the new download`() {
        val run = Run()
        val whole = served.getValue(single).single().second.size.toLong()
        var again = false
        run.folder.sizing = {
            if (!again && run.folder.files.getOrNone("Single (Europe).iso.ready").isSome { it.size.toLong() == whole }) {
                again = true
                run.transfers.cancel(single)
                run.transfers.ask(listOf(single), into)
            }
        }
        run.transfers.ask(listOf(single), into)
        run.settle()
        again shouldBe true
        run.books.forEach { book ->
            val swept = book.dropped.flatMap { it.landed }.map { it.document }.toSet()
            book.arrivals.flatMap { it.landed }.none { it.stage == Stage.CHECKED && it.document in swept } shouldBe true
        }
        run.of(single) shouldBe Fetch.Ready
        run.folder.contents() shouldBe arrived(single)
    }

    @Test
    fun `a game's whole file is heard under its arriving name before it is told downloaded, when looked at, and before its put-in`() {
        val run = Run()
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.transfers.hear(listOf(single))
        run.settle()
        run.transfers.putIn(listOf(single))
        run.settle()
        run.of(single) shouldBe Fetch.PutIn
        val arriving = setOf("Single (Europe).iso.ready")
        run.wholes.map { (_, names, told) -> names to told } shouldBe listOf(arriving to false, arriving to true, arriving to true)
        run.wholes.map { it.first }.distinct().size shouldBe 1
        // A file checked never changes: read once, however often it is heard.
        run.reads shouldBe 1
        // Put in by itself once downloaded: heard before the rename all the same.
        kept = TransferBook.EMPTY
        val auto = Run(autoPutIn = true)
        auto.transfers.ask(listOf(single), into)
        auto.settle()
        auto.of(single) shouldBe Fetch.PutIn
        auto.wholes.map { (_, names, told) -> names to told } shouldBe listOf(arriving to false)
    }

    @Test
    fun `a game taken back and asked again while its whole file is read downloads anew, never ready or put in without its file`() {
        listOf(false, true).forEach { auto ->
            kept = TransferBook.EMPTY
            val run = Run(autoPutIn = auto)
            var again = false
            run.hearing = { key ->
                if (!again) {
                    again = true
                    run.transfers.cancel(key)
                    run.transfers.ask(listOf(key), into)
                }
            }
            run.transfers.ask(listOf(single), into)
            run.settle()
            again shouldBe true
            run.of(single) shouldBe if (auto) Fetch.PutIn else Fetch.Ready
            run.folder.contents() shouldBe if (auto) placed(single) else arrived(single)
        }
    }

    @Test
    fun `a whole file read as the shelf opens holds no put-in back`(): Unit = runBlocking {
        val run = Run()
        run.transfers.ask(listOf(single, third), into)
        run.settle()
        val reading = CountDownLatch(1)
        val done = CountDownLatch(1)
        val transfers =
            onThreads(run.folder, FakeTransferHttp(urls), kept, read = { _, file ->
                if (file.name.value.startsWith("Single")) {
                    reading.countDown()
                    done.await()
                }
                None
            })
        transfers.hear(listOf(single))
        reading.await(5, TimeUnit.SECONDS) shouldBe true
        transfers.putIn(listOf(third))
        until { transfers.now.of(third) == Fetch.PutIn }
        done.countDown()
    }

    @Test
    fun `a file made again under the document of one deleted is read anew, never told what the deleted one held`() {
        val run = Run(folder = FakeGameFolder(byName = true))
        run.transfers.ask(listOf(single), into)
        run.settle()
        val first = run.wholes.single().first
        run.folder.remove("Single (Europe).iso.ready")
        run.transfers.recheck()
        run.settle()
        run.of(single) shouldBe Fetch.OnServer
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Ready
        run.wholes.map { it.first } shouldBe listOf(first, first)
        run.reads shouldBe 2
        run.heard shouldBe listOf(Some(FileFacts.Serial("read 1")), Some(FileFacts.Serial("read 2")))
    }

    @Test
    fun `a read the file outlived, deleted and made again meanwhile, is not kept for the new file`(): Unit = runBlocking {
        val folder = FakeGameFolder(byName = true)
        val run = Run(folder = folder)
        run.transfers.ask(listOf(single), into)
        run.settle()
        val reading = CountDownLatch(1)
        val done = CountDownLatch(1)
        val reads = AtomicInteger()
        val heard: MutableList<Option<FileFacts>> = CopyOnWriteArrayList()
        val transfers =
            onThreads(folder, FakeTransferHttp(urls), kept, { _, _ ->
                if (reads.incrementAndGet() == 1) {
                    reading.countDown()
                    done.await()
                    Some(FileFacts.Serial("the file deleted"))
                } else {
                    Some(FileFacts.Serial("the file made again"))
                }
            }) { _, _, facts -> heard += facts }
        // The shelf opened: its file read slowly, while the player deletes it and the game is downloaded again.
        transfers.hear(listOf(single))
        reading.await(5, TimeUnit.SECONDS) shouldBe true
        folder.remove("Single (Europe).iso.ready")
        transfers.recheck()
        until { transfers.now.of(single) == Fetch.OnServer }
        transfers.ask(listOf(single), into)
        until { transfers.now.of(single) == Fetch.Ready && heard.size == 1 }
        done.countDown()
        until { heard.size == 2 }
        transfers.hear(listOf(single))
        until { heard.size == 3 }
        heard.last() shouldBe Some(FileFacts.Serial("the file made again"))
        reads.get() shouldBe 2
    }

    @Test
    fun `a connection that fails to drop leaves the others dropped`(): Unit = runBlocking {
        val http = Stalling(setOf("Single (Europe).iso", "Third (Japan).iso"))
        http.failing = true
        val transfers = onThreads(FakeGameFolder(), http)
        transfers.ask(listOf(single, third), into)
        until { http.reading.size == 2 }
        transfers.pause()
        until { !transfers.busy.value }
        http.droppedOn.size shouldBe 2
    }

    @Test
    fun `a listing of the storage provider cut short is a failure, and the games downloaded and waiting keep their files`() {
        val app = RuntimeEnvironment.getApplication()
        val root = File(app.cacheDir, "card/psx").apply { deleteRecursively() }
        val documents = installDirectory(root)
        val folder = DocumentsGameFolder(app)
        val run = Run(on = folder)
        run.transfers.ask(listOf(single, third), DirectoryDocuments.TREE)
        run.settle()
        documents.cut = true
        folder.children(DirectoryDocuments.TREE) shouldBeLeft TransferFailure.NoWriteAccess
        run.transfers.recheck()
        run.settle()
        listOf(single, third).forEach { run.of(it) shouldBe Fetch.Ready }
        root.list().orEmpty().toSet() shouldBe setOf("Single (Europe).iso.ready", "Third (Japan).iso.ready")
    }

    @Test
    fun `a download cut goes on from the byte it reached, only the rest asked, and checked reading back only what was written before`() {
        val run = Run()
        run.http.cutAt = Some(3_000)
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Failed(TransferFailure.NetworkLost)
        run.folder.files.getValue("Single (Europe).iso.ready").size shouldBe 3_000
        run.http.cutAt = None
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Ready
        run.http.asked.last() shouldContainAll mapOf("Range" to "bytes=3000-", "If-Range" to "\"v1\"")
        run.folder.contents() shouldBe arrived(single)
        run.folder.readBack shouldBe 3_000
    }

    @Test
    fun `a connection closed early is a download cut, never a damaged file`() {
        val run = Run()
        run.http.cutAt = Some(3_000)
        run.http.closesEarly = true
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Failed(TransferFailure.NetworkLost)
        run.folder.files.getValue("Single (Europe).iso.ready").size shouldBe 3_000
    }

    @Test
    fun `a file made as the app was killed, before it was kept, is taken up at the next start`() {
        val folder = FakeGameFolder()
        folder.add("Single (Europe).iso.ready", ByteArray(0))
        val listed = runBlocking { source.download(single) }.shouldBeRight()
        kept =
            TransferBook(
                listOf(single),
                emptyList(),
                listOf(Arrival(single, into, Some(listed), creating = Some(FileName("Single (Europe).iso")))),
            )
        val run = Run(folder = folder)
        run.transfers.resume()
        run.settle()
        run.of(single) shouldBe Fetch.Ready
        run.folder.contents() shouldBe arrived(single)
    }

    @Test
    fun `INV-26 a file that arrives damaged is deleted, and asked again it is downloaded anew`() {
        val run = Run(http = FakeTransferHttp(urls + ("http://server/Single (Europe).iso" to bytes(9, 9_000))))
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Failed(TransferFailure.Damaged(FileName("Single (Europe).iso")))
        run.folder.files shouldBe emptyMap()
    }

    @Test
    fun `a game larger than the room left is refused before a byte is written`() {
        val run = Run(folder = FakeGameFolder(free = Some(8_999)))
        run.transfers.ask(listOf(single), into)
        run.settle()
        run.of(single) shouldBe Fetch.Failed(TransferFailure.DiskFull(9_000))
        run.http.asked shouldBe emptyList()
    }

    @Test
    fun `a name taken by the player meanwhile keeps the game downloaded, and once free it is put in without downloading again`() {
        val run = Run()
        run.transfers.ask(listOf(discs), into)
        run.settle()
        val mine = run.folder.add("Discs (Disc 2).chd", bytes(7, 10))
        run.transfers.putIn(listOf(discs))
        run.settle()
        run.of(discs) shouldBe Fetch.Failed(TransferFailure.NameTaken(FileName("Discs (Disc 2).chd")))
        run.folder.contents() shouldBe arrived(discs) + ("Discs (Disc 2).chd" to bytes(7, 10).toList())
        run.folder.delete(mine)
        val requests = run.http.asked.size
        run.transfers.ask(listOf(discs), into)
        run.settle()
        run.transfers.putIn(listOf(discs))
        run.settle()
        run.of(discs) shouldBe Fetch.PutIn
        run.http.asked.size shouldBe requests
        run.folder.contents() shouldBe placed(discs)
    }

    private sealed interface Step

    private data class Ask(val keys: List<ServerKey>) : Step

    private data class Cancel(val key: ServerKey) : Step

    private data class PutIn(val key: ServerKey) : Step

    private data class Cut(val at: Int) : Step

    private data object Restart : Step

    private data object TakeAccess : Step

    private data object Idle : Step

    /** [key] taken back as its download passes byte [at]. */
    private data class CancelMidway(val key: ServerKey, val at: Int) : Step

    @Test
    fun `INV-01 whatever the player asks and whatever happens, a file of the player's is never changed nor deleted`(): Unit = runBlocking {
        val keys = Arb.element(discs, single, third, fourth)
        val steps =
            Arb.list(
                Arb.choice(
                    Arb.subsequence(listOf(discs, single, third, fourth)).map(::Ask),
                    keys.map(::Cancel),
                    keys.map(::PutIn),
                    Arb.int(0..9_000).map(::Cut),
                    Arb.constant(Restart),
                    Arb.constant(TakeAccess),
                    Arb.constant(Idle),
                    Arb.int(0..13_000).map { CancelMidway(discs, it) },
                    Arb.int(0..9_000).map { CancelMidway(single, it) },
                    Arb.int(0..4_000).map { CancelMidway(third, it) },
                ),
                1..12,
            )
        // The player's own files, some with the names a download brings or would land under.
        val names = listOf(discs, single).flatMap(served::getValue).map { it.first }
        val players =
            Arb.subsequence(names.flatMap { listOf(it, "$it.ready", it.uppercase()) } + "Other.iso").map { picked ->
                picked.associateWith { bytes(it.hashCode(), 64) }
            }
        checkAll(players, steps) { mine, taken ->
            kept = TransferBook.EMPTY
            val folder = FakeGameFolder(mine)
            var run = Run(folder = folder)
            taken.forEach { step ->
                when (step) {
                    is Ask -> run.transfers.ask(step.keys, into)
                    is Cancel -> run.transfers.cancel(step.key)
                    is PutIn -> run.transfers.putIn(listOf(step.key))
                    is Cut -> run.http.cutAt = Some(step.at.toLong())
                    is CancelMidway -> run.http.reading = { if (it >= step.at) run.transfers.cancel(step.key) }
                    Restart -> {
                        run.transfers.pause()
                        run = Run(folder = folder)
                        run.transfers.resume()
                    }
                    TakeAccess -> folder.writable = !folder.writable
                    Idle -> run.settle()
                }
                run.scope.testScheduler.runCurrent()
                folder.contents() shouldContainAll mine.mapValues { it.value.toList() }
            }
            folder.writable = true
            run.http.cutAt = None
            run.settle()
            folder.contents() shouldContainAll mine.mapValues { it.value.toList() }
            // What a download wrote is only ever a game asked for: arriving, or put in, never a stray copy.
            val brought = served.values.flatten().map { it.first }
            folder.files.keys.filter { it !in mine }.forEach { name -> (brought.map { "$it.ready" } + brought) shouldContain name }
        }
    }
}
