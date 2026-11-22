// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.platforms.PlatformId
import io.kotest.assertions.arrow.core.shouldBeSome
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.bind
import io.kotest.property.arbitrary.boolean
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.map
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class DownloadsTest {
    private val keys = (0 until 7).map { ServerKey(PlatformId("ps2"), it.toLong()) }

    private sealed interface Step {
        fun on(downloads: Downloads): Downloads
    }

    private data class Ask(val key: ServerKey) : Step {
        override fun on(downloads: Downloads) = downloads.ask(key)
    }

    private data class Cancel(val key: ServerKey) : Step {
        override fun on(downloads: Downloads) = downloads.cancel(key)
    }

    private data class PutIn(val key: ServerKey) : Step {
        override fun on(downloads: Downloads) = downloads.putIn(key)
    }

    private data class Progress(val key: ServerKey, val by: Int) : Step {
        override fun on(downloads: Downloads) = downloads.progressed(key, by)
    }

    private data class Fail(val key: ServerKey) : Step {
        override fun on(downloads: Downloads) = downloads.failed(key, TransferFailure.NetworkLost)
    }

    private data class AskAll(val keys: List<ServerKey>) : Step {
        override fun on(downloads: Downloads) = downloads.askAll(keys)
    }

    private val key = Arb.element(keys)
    private val steps =
        Arb.list(
            Arb.choice(
                key.map(::Ask),
                key.map(::Cancel),
                key.map(::PutIn),
                Arb.bind(key, Arb.int(0..120), ::Progress),
                key.map(::Fail),
                Arb.list(key, 0..5).map(::AskAll),
            ),
            0..40,
        )

    /** Some games already downloaded, put in, failed or unusable, the others only on the server. */
    private val start =
        Arb
            .list(
                Arb.element(
                    Fetch.Ready,
                    Fetch.PutIn,
                    Fetch.Failed(TransferFailure.GameGone),
                    Fetch.OnServer,
                    Fetch.Unavailable(Unusable.ConsoleComing),
                ),
                keys.size..keys.size,
            ).map { states ->
                val pairs = keys.zip(states)
                Downloads(
                    ended = pairs.filter { it.second is Fetch.Ended }.associate { (k, s) -> k to s as Fetch.Ended },
                    unusable = pairs.filter { it.second is Fetch.Unavailable }.associate { (k, s) -> k to (s as Fetch.Unavailable).why },
                )
            }

    private fun Downloads.states() = keys.map(::of)

    @Test
    fun `three games download at once, the first asked, the others wait in the order asked`(): Unit = runBlocking {
        checkAll(start, steps) { first, taken ->
            taken.runningFold(first) { downloads, step -> step.on(downloads) }.forEach { downloads ->
                keys.filter { downloads.of(it) is Fetch.Running } shouldContainExactlyInAnyOrder downloads.asked.take(Downloads.AT_ONCE)
                downloads.asked.drop(Downloads.AT_ONCE).forEach { downloads.of(it) shouldBe Fetch.Waiting }
                downloads.asked.distinct() shouldContainExactly downloads.asked
            }
        }
    }

    @Test
    fun `every game asked starts, in the order asked, whichever of those under way ends first and however`(): Unit = runBlocking {
        // An end: the game under way at [at] arrives, fails or is taken back; or the game waiting at [at] is taken back.
        val ends = Arb.list(Arb.bind(Arb.int(0..5), Arb.int(0..3)) { at, how -> at to how }, 0..30)
        checkAll(start, Arb.list(key, 0..8), ends) { first, selection, taken ->
            var downloads = first.askAll(selection)
            val asked = downloads.asked
            val started = downloads.underWay.toMutableList()
            val takenBackWaiting = mutableSetOf<ServerKey>()
            val endings = taken.iterator()
            while (downloads.running) {
                val (at, how) = if (endings.hasNext()) endings.next() else 0 to 0
                val waiting = downloads.asked.drop(Downloads.AT_ONCE)
                downloads =
                    if (how == 3 && waiting.isNotEmpty()) {
                        waiting[at % waiting.size].let {
                            takenBackWaiting += it
                            downloads.cancel(it)
                        }
                    } else {
                        val key = downloads.underWay[at % downloads.underWay.size]
                        when (how) {
                            0 -> downloads.arrived(key)
                            1 -> downloads.failed(key, TransferFailure.NetworkLost)
                            else -> downloads.cancel(key)
                        }
                    }
                downloads.underWay.size shouldBe minOf(Downloads.AT_ONCE, downloads.asked.size)
                started += downloads.underWay.filter { it !in started }
            }
            started shouldContainExactly asked - takenBackWaiting
        }
    }

    @Test
    fun `nothing downloads nor waits but a game the player asked for and did not take back since`(): Unit = runBlocking {
        checkAll(start, steps) { first, taken ->
            taken.fold(first) { downloads, step ->
                step.on(downloads).also { next ->
                    keys.filter { next.of(it) is Fetch.Running || next.of(it) == Fetch.Waiting }.forEach { k ->
                        (
                            step == Ask(k) ||
                                step is AskAll &&
                                k in step.keys ||
                                downloads.of(k) is Fetch.Running ||
                                downloads.of(k) == Fetch.Waiting
                        ) shouldBe
                            true
                    }
                }
            }
        }
    }

    @Test
    fun `asking again changes something only for a game on the server or failed, and takes it to the end of the line`(): Unit =
        runBlocking {
            checkAll(start, steps, key) { first, taken, asked ->
                val before = taken.fold(first) { downloads, step -> step.on(downloads) }
                val after = before.ask(asked)
                when (before.of(asked)) {
                    Fetch.OnServer, is Fetch.Failed -> after.asked shouldBe before.asked + asked
                    else -> after shouldBe before
                }
            }
        }

    @Test
    fun `a selection asked at once waits in its order, behind the games asked before`(): Unit = runBlocking {
        checkAll(start, steps, Arb.list(key, 0..8)) { first, taken, selection ->
            val before = taken.fold(first) { downloads, step -> step.on(downloads) }
            val after = before.askAll(selection)
            after.asked.take(before.asked.size) shouldBe before.asked
            after.asked.drop(before.asked.size) shouldBe
                selection.distinct().filter { before.of(it) == Fetch.OnServer || before.of(it) is Fetch.Failed }
        }
    }

    @Test
    fun `a game taken back is only on the server again, the next one starting, and a failed one stays failed`(): Unit = runBlocking {
        checkAll(start, steps, key) { first, taken, cancelled ->
            val before = taken.fold(first) { downloads, step -> step.on(downloads) }
            val after = before.cancel(cancelled)
            if (cancelled in before.asked) {
                after.of(cancelled) shouldBe Fetch.OnServer
                after.asked shouldBe before.asked - cancelled
            } else {
                after shouldBe before
            }
        }
    }

    @Test
    fun `only a game downloaded or failed with a file gone from its folder as read is lost, and once forgotten it is asked anew`(): Unit =
        runBlocking {
            val folder = ContentUri.parse("content://p/tree/root").shouldBeSome()
            val files = Arb.list(Arb.bind(Arb.element(Stage.entries), Arb.boolean(), ::Pair), keys.size..keys.size)
            checkAll(start, steps, files, Arb.boolean()) { first, taken, kept, read ->
                val downloads = taken.fold(first) { downloads, step -> step.on(downloads) }
                val arrivals =
                    keys.zip(kept).map { (key, file) ->
                        Arrival(key, folder, landed = listOf(LandedFile(FileName("${key.id}.iso"), folder, file.first)))
                    }
                val names =
                    keys.zip(kept).filter { it.second.second }.map { (key, file) ->
                        if (file.first ==
                            Stage.PLACED
                        ) {
                            "${key.id}.iso"
                        } else {
                            "${key.id}.iso.ready"
                        }
                    }
                val lost = downloads.lost(arrivals, if (read) mapOf(folder to names.toSet()) else emptyMap())
                lost.map { it.key } shouldContainExactlyInAnyOrder
                    keys
                        .zip(kept)
                        .filter { (key, file) ->
                            read &&
                                !file.second &&
                                downloads.of(key).let { it == Fetch.Ready || it is Fetch.Failed }
                        }.map { it.first }
                lost.forEach { arrival ->
                    downloads.forget(arrival.key).of(arrival.key) shouldBe Fetch.OnServer
                    downloads.forget(arrival.key).askable(arrival.key) shouldBe true
                }
                keys.filterNot(downloads::settled).forEach { downloads.forget(it) shouldBe downloads }
            }
        }

    @Test
    fun `downloads end in the order asked, ready until put in, and only a ready game is put in`(): Unit = runBlocking {
        checkAll(start, Arb.list(key, 0..8)) { first, asked ->
            val queued = asked.fold(first) { downloads, k -> downloads.ask(k) }
            val ended =
                queued.asked.fold(queued) { downloads, k ->
                    downloads.progressed(k, 100).also { it.of(k) shouldBe Fetch.Ready }
                }
            ended.running shouldBe false
            keys.forEach { k ->
                ended.putIn(k).of(k) shouldBe if (ended.of(k) == Fetch.Ready) Fetch.PutIn else ended.of(k)
            }
        }
    }
}
