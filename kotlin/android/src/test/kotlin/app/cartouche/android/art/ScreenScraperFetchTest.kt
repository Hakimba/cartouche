// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.art

import app.cartouche.core.art.Closure
import app.cartouche.core.art.Day
import app.cartouche.core.art.KeptClosures
import app.cartouche.core.art.Moment
import app.cartouche.core.art.Refusal
import app.cartouche.core.art.ScreenScraperAnswer
import app.cartouche.core.art.ScreenScraperState
import app.cartouche.core.art.texture
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.lastOrNone
import arrow.core.left
import arrow.core.right
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.ints.shouldBeGreaterThan
import io.kotest.matchers.ints.shouldBeLessThanOrEqual
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldNotContain
import io.kotest.matchers.string.shouldStartWith
import io.kotest.property.Arb
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.constant
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.map
import io.kotest.property.checkAll
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.shadows.ShadowLog
import java.io.File
import java.net.HttpURLConnection
import java.net.URLDecoder
import java.time.LocalDate
import java.util.Locale

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class ScreenScraperFetchTest {
    private val folder = File(RuntimeEnvironment.getApplication().filesDir, "art")
    private val stateFile = File(folder, "screenscraper.json")
    private val key = Credentials("cartouche-dev", Secret("DEVSECRET42"), "Cartouche", None)
    private val member = Member("someone", Secret("MEMBERSECRET42"))
    private val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3)
    private val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 9)

    private fun ok(body: ByteArray) = Served(HttpURLConnection.HTTP_OK, Some(body)).right()

    private fun status(code: Int) = Served(code, None).right()

    /** The member's limits, the answer echoing [url] as ScreenScraper's header may. */
    private fun limits(threads: Int, perMinute: Int, url: String = "") = ok(
        """{"header":{"url":"$url"},"response":{"ssuser":{"maxthreads":"$threads","maxrequestspermin":"$perMinute"}}}"""
            .encodeToByteArray(),
    )

    /** The files under [folder] that hold a credential. */
    private fun storedSecrets(): List<String> = folder
        .walk()
        .filter(File::isFile)
        .map { it.name to it.readText() }
        .filter { (_, text) ->
            listOf("DEVSECRET42", "MEMBERSECRET42", "devpassword").any { it in text }
        }.map { (name, _) -> name }
        .toList()

    /** A fetch on [scope]'s clock, whose day changes every [DAY] of it, told the states it goes through. */
    private class Harness(folder: File, credentials: Credentials, http: FakeHttp, val scope: TestScope) {
        /** Each state ScreenScraper went into, with the clock's time then. */
        val states = mutableListOf<Pair<Long, ScreenScraperState>>()
        val now = { scope.testScheduler.currentTime }
        val fetch = ScreenScraperFetch(http, credentials, File(folder, "screenscraper.json"), now, { day(now()) }) { states += now() to it }

        init {
            http.now = now
        }
    }

    private val answers: Arb<(String) -> Either<Unanswered, Served>> =
        Arb.choice(
            Arb.constant { _ -> ok(png) },
            Arb.constant { _ -> ok(jpeg) },
            Arb.constant { _ -> ok("NOMEDIA".encodeToByteArray()) },
            Arb.constant { _ -> ok(ScreenScraperFetch.LOGIN_REFUSED.encodeToByteArray()) },
            Arb.constant { url -> ok("<html>$url</html>".encodeToByteArray()) },
            Arb.element(401, 423, 429, 430, 431, 500).map { code -> { _: String -> status(code) } },
            Arb.element(430, 431).map { code -> { _: String -> status(code) } },
            Arb.constant { _ -> Unanswered.TimedOut.left() },
            Arb.constant { _ -> Unanswered.Offline("no network").left() },
        )

    /** A member's threads, or no member. */
    private val members: Arb<Option<Int>> = Arb.choice(Arb.constant(None), Arb.int(1..4).map { Some(it) })

    @Test
    fun `INV-17 INV-19 no more requests than allowed at once or per minute, none after a spent quota till the next day, restarts too`() =
        runBlocking<Unit> {
            var closed = 0
            var paced = 0
            checkAll(60, Arb.list(answers, 1..12), members, Arb.int(1..6), Arb.int(1..6)) { script, threads, perMinute, requests ->
                folder.deleteRecursively()
                ShadowLog.clear()
                val scope = TestScope(StandardTestDispatcher())
                var served = 0
                val http =
                    FakeHttp { url ->
                        if ("ssuserInfos" in url) {
                            threads.fold({ status(HttpURLConnection.HTTP_FORBIDDEN) }) { limits(it, perMinute, url) }
                        } else {
                            script[served++ % script.size](url)
                        }
                    }
                // While a request is under way too: an answer may echo its URL, and so the credentials.
                val leaks = mutableListOf<String>()
                http.during = { leaks += storedSecrets() }
                val credentials = key.copy(member = if (threads.isSome()) Some(member) else None)
                val harness = Harness(folder, credentials, http, scope)
                var restartFrom = 0
                var restartTo = 0
                repeat(3) { day ->
                    scope.launch { harness.fetch.newRun() }
                    repeat(requests) { i -> scope.launch { harness.fetch.get(texture(i), Progress.NONE) } }
                    scope.advanceUntilIdle()
                    if (day == 0) {
                        val again = Harness(folder, credentials, http, scope)
                        val closed =
                            harness.states.lastOrNone().isSome { (_, state) ->
                                state is ScreenScraperState.ClosedUntil || state is ScreenScraperState.Off
                            }
                        again.fetch.open shouldBe !closed
                        restartFrom = http.asked.size
                        scope.launch { again.fetch.get(texture(9), Progress.NONE) }
                        scope.advanceUntilIdle()
                        restartTo = http.asked.size
                        (restartTo - restartFrom) shouldBe (
                            if (closed) {
                                0
                            } else if (threads.isSome()) {
                                2
                            } else {
                                1
                            }
                        )
                    }
                    scope.advanceTimeBy(DAY - scope.testScheduler.currentTime % DAY)
                    scope.runCurrent()
                }
                val allowed = threads.getOrElse { 1 }
                http.mostAtOnce shouldBeLessThanOrEqual allowed
                if (http.mostAtOnce == allowed && allowed > 1) paced++
                val images = http.asked.indices.filter { "mediaJeu" in http.asked[it] }
                http.asked.forEach { url ->
                    url shouldStartWith "https://api.screenscraper.fr/api2/"
                    (url.contains("mediaJeu.php?") || url.contains("ssuserInfos.php?")) shouldBe true
                }
                if (threads.isSome()) {
                    fun withinMinute(times: List<Long>) {
                        times.forEach { from ->
                            times.count { it in from..(from + 59_999) } shouldBeLessThanOrEqual perMinute
                        }
                    }
                    listOf(
                        http.startedAt.take(restartFrom) + http.startedAt.drop(restartTo),
                        http.startedAt.subList(restartFrom, restartTo),
                    ).forEach(::withinMinute)
                }
                harness.states.forEach { (at, state) ->
                    if (state is ScreenScraperState.ClosedUntil) {
                        images.filter { http.startedAt[it] > at }.forEach { (day(http.startedAt[it]) >= state.day) shouldBe true }
                        closed++
                    }
                }
                (leaks + storedSecrets()).shouldBeEmpty()
                ShadowLog.getLogs().map { it.msg }.forEach { line ->
                    line shouldNotContain "DEVSECRET42"
                    line shouldNotContain "MEMBERSECRET42"
                    line shouldNotContain "sspassword"
                }
            }
            closed shouldBeGreaterThan 10
            paced shouldBeGreaterThan 5
        }

    @Test
    fun `INV-17 a spent quota is kept until the next day, written in ASCII digits whatever the device's language`() {
        val before = Locale.getDefault()
        Locale.setDefault(Locale.forLanguageTag("ar-EG"))
        try {
            val scope = TestScope(StandardTestDispatcher())
            val harness = Harness(folder, key, FakeHttp { status(430) }, scope)
            val got = scope.async { harness.fetch.get(texture(1), Progress.NONE) }
            scope.advanceUntilIdle()
            got.getCompleted().shouldBeLeft(FetchFailure.Skipped(ScreenScraperState.ClosedUntil(day(DAY))))
            stateFile.readText() shouldContain "2026-10-19"
        } finally {
            Locale.setDefault(before)
        }
    }

    @Test
    fun `an account answer too long to keep is unreadable, the member kept and the day checked again`() {
        val scope = TestScope(StandardTestDispatcher())
        val long = """{"response":{"ssuser":{"maxthreads":"2","maxrequestspermin":"60"}}}""" + " ".repeat(70_000)
        val http = FakeHttp { url -> if ("ssuserInfos" in url) ok(long.encodeToByteArray()) else ok(png) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        val first = scope.async { harness.fetch.get(texture(1), Progress.NONE) }
        scope.advanceUntilIdle()
        first.getCompleted().shouldBeLeft(FetchFailure.Skipped(ScreenScraperState.ClosedForRun(Closure.UNREADABLE)))
        scope.launch { harness.fetch.newRun() }
        scope.advanceUntilIdle()
        scope.async { harness.fetch.get(texture(2), Progress.NONE) }
        scope.advanceUntilIdle()
        http.asked.count { "ssuserInfos" in it } shouldBe 2
        http.asked.all { "sspassword=MEMBERSECRET42" in it } shouldBe true
    }

    @Test
    fun `a texture whose first bytes come apart is written whole to its file`() {
        val scope = TestScope(StandardTestDispatcher())
        val http =
            Http { _, _, body ->
                val kept = body.use { it.take(png, 2) && it.take(png.copyOfRange(2, png.size), png.size - 2) }
                Answer(HttpURLConnection.HTTP_OK, kept).right()
            }
        val fetch = ScreenScraperFetch(http, key, stateFile, { 0L }, { day(0) }) {}
        val image = File.createTempFile("image", ".part")
        try {
            val got = scope.async { fetch.get(texture(1), Progress.NONE, image) }
            scope.advanceUntilIdle()
            got.getCompleted().shouldBeRight()
            image.readBytes() shouldBe png
        } finally {
            image.delete()
        }
    }

    @Test
    fun `a texture that cannot be written on the device leaves ScreenScraper open`() {
        val scope = TestScope(StandardTestDispatcher())
        val harness = Harness(folder, key, FakeHttp { ok(png) }, scope)
        val nowhere = File(File(folder, "gone"), "image.part")
        val got = scope.async { harness.fetch.get(texture(1), Progress.NONE, nowhere) }
        scope.advanceUntilIdle()
        got.getCompleted().shouldBeLeft(FetchFailure.Unstored)
        harness.fetch.open shouldBe true
    }

    @Test
    fun `INV-19 an account answer cut by a cancellation leaves no file holding its request`() {
        val scope = TestScope(StandardTestDispatcher())
        val http =
            Http { url, _, body ->
                if ("ssuserInfos" in url) {
                    val echo = """{"header":{"url":"$url""".encodeToByteArray()
                    body.take(echo, echo.size)
                    awaitCancellation()
                } else {
                    Answer(HttpURLConnection.HTTP_OK, kept = false).right()
                }
            }
        val fetch = ScreenScraperFetch(http, key.copy(member = Some(member)), stateFile, { 0L }, { day(0) }) {}
        val got = scope.launch { fetch.get(texture(1), Progress.NONE) }
        scope.runCurrent()
        storedSecrets().shouldBeEmpty()
        got.cancel()
        scope.runCurrent()
        storedSecrets().shouldBeEmpty()
    }

    @Test
    fun `INV-17 INV-19 an image is asked for as the table names it, with the key and the member, and never which game a file is`() {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { url -> if ("ssuserInfos" in url) limits(6, 7168) else ok(png) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        val got = scope.async { harness.fetch.get(texture(195388, "support-texture(jp)[2]"), Progress.NONE) }
        scope.advanceUntilIdle()
        got.getCompleted().shouldBeRight() shouldBe png
        val (account, image) = http.asked
        account shouldStartWith "https://api.screenscraper.fr/api2/ssuserInfos.php?"
        image shouldStartWith "https://api.screenscraper.fr/api2/mediaJeu.php?"
        val query =
            image.substringAfter('?').split('&').associate {
                it.substringBefore('=') to
                    URLDecoder.decode(it.substringAfter('='), "UTF-8")
            }
        query shouldBe
            mapOf(
                "devid" to "cartouche-dev",
                "devpassword" to "DEVSECRET42",
                "softname" to "Cartouche",
                "ssid" to "someone",
                "sspassword" to "MEMBERSECRET42",
                "systemeid" to "58",
                "jeuid" to "195388",
                "media" to "support-texture(jp)[2]",
                "maxwidth" to "1024",
                "maxheight" to "1024",
            )
        http.asked.none { "jeuInfos" in it || "jeuRecherche" in it } shouldBe true
    }

    @Test
    fun `a box's face is asked for larger than a label, to be read brought close`() {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { url -> if ("ssuserInfos" in url) limits(6, 7168) else ok(png) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        for (media in listOf("box-2D(eu)", "box-2D-back(us)", "box-2D-side(jp)", "support-texture(eu)")) {
            val got = scope.async { harness.fetch.get(texture(1, media), Progress.NONE) }
            scope.advanceUntilIdle()
            got.getCompleted().shouldBeRight()
        }
        val widths = http.asked.filter { "mediaJeu" in it }.map { it.substringAfter("maxwidth=").substringBefore('&').toInt() }
        widths.dropLast(1).toSet().single() shouldBeGreaterThan widths.last()
    }

    @Test
    fun `INV-17 a refused member leaves the key alone, one request at a time, and is not sent again`() {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { url -> if ("ssuserInfos" in url) status(HttpURLConnection.HTTP_FORBIDDEN) else ok(png) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        repeat(3) { i -> scope.launch { harness.fetch.get(texture(i), Progress.NONE) } }
        scope.advanceUntilIdle()
        http.asked.count { "ssuserInfos" in it } shouldBe 1
        http.asked.filter { "mediaJeu" in it }.forEach { it shouldNotContain "ssid=" }
        http.mostAtOnce shouldBe 1
    }

    @Test
    fun `INV-17 429s of requests under way slow ScreenScraper once, from the first's arrival, a 429 after the back-off closing the run`() {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { url -> if ("ssuserInfos" in url) limits(3, 100) else status(429) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        repeat(3) { i -> scope.launch { harness.fetch.get(texture(i), Progress.NONE) } }
        scope.advanceUntilIdle()
        // The account read first, then the three textures sent together and answered together.
        http.startedAt shouldBe listOf(0L, 1_000L, 1_000L, 1_000L)
        harness.states.map { it.second } shouldBe listOf(ScreenScraperState.Open(Some(Moment(2_000))))
        harness.fetch.open shouldBe true
        scope.launch { harness.fetch.get(texture(3), Progress.NONE) }
        scope.advanceUntilIdle()
        http.startedAt.last() shouldBe 12_000L
        harness.states.last().second shouldBe ScreenScraperState.ClosedForRun(Closure.BUSY)
    }

    @Test
    fun `INV-17 an image to a request sent before a 429 does not end the slow-down, one sent after it does`() {
        val scope = TestScope(StandardTestDispatcher())
        var images = 0
        val http =
            FakeHttp { url ->
                if ("ssuserInfos" in url) {
                    limits(2, 100)
                } else if (images++ == 0) {
                    status(429)
                } else {
                    ok(png)
                }
            }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        repeat(2) { i -> scope.launch { harness.fetch.get(texture(i), Progress.NONE) } }
        scope.advanceUntilIdle()
        harness.states.map { it.second } shouldBe listOf(ScreenScraperState.Open(Some(Moment(2_000))))
        scope.launch { harness.fetch.get(texture(2), Progress.NONE) }
        scope.advanceUntilIdle()
        http.startedAt.last() shouldBe 12_000L
        harness.states.last().second shouldBe ScreenScraperState.Open()
    }

    @Test
    fun `INV-17 the account request spends the only allowance of its minute`() {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { url -> if ("ssuserInfos" in url) limits(1, 1) else ok(png) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        val got = scope.async { harness.fetch.get(texture(1), Progress.NONE) }
        scope.advanceTimeBy(59_999)
        scope.runCurrent()
        http.startedAt shouldBe listOf(0L)
        scope.advanceTimeBy(1)
        scope.runCurrent()
        http.startedAt shouldBe listOf(0L, 60_000L)
        scope.advanceUntilIdle()
        got.getCompleted().shouldBeRight() shouldBe png
    }

    @Test
    fun `INV-17 the first image each day refreshes changed account limits without a new run`() {
        val scope = TestScope(StandardTestDispatcher())
        var nextDay = false
        val http = FakeHttp { url -> if ("ssuserInfos" in url) limits(if (nextDay) 1 else 3, 100) else ok(png) }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        repeat(3) { i -> scope.launch { harness.fetch.get(texture(i), Progress.NONE) } }
        scope.advanceUntilIdle()
        http.asked.count { "ssuserInfos" in it } shouldBe 1
        http.mostAtOnce shouldBe 3
        scope.advanceTimeBy(DAY - scope.testScheduler.currentTime)
        nextDay = true
        val before = http.asked.size
        http.mostAtOnce = 0
        repeat(3) { i -> scope.launch { harness.fetch.get(texture(i + 3), Progress.NONE) } }
        scope.advanceUntilIdle()
        http.asked.count { "ssuserInfos" in it } shouldBe 2
        http.asked.drop(before).first() shouldContain "ssuserInfos.php"
        http.asked.drop(before).count { "mediaJeu" in it } shouldBe 3
        http.mostAtOnce shouldBe 1
        scope.launch { harness.fetch.get(texture(9), Progress.NONE) }
        scope.advanceUntilIdle()
        http.asked.count { "ssuserInfos" in it } shouldBe 2
    }

    @Test
    fun `INV-17 a member refused at the next day's check is omitted from every following image`() {
        val scope = TestScope(StandardTestDispatcher())
        var nextDay = false
        val http =
            FakeHttp { url ->
                if ("ssuserInfos" !in url) {
                    ok(png)
                } else if (nextDay) {
                    status(403)
                } else {
                    limits(3, 100)
                }
            }
        val harness = Harness(folder, key.copy(member = Some(member)), http, scope)
        scope.launch { harness.fetch.get(texture(1), Progress.NONE) }
        scope.advanceUntilIdle()
        scope.advanceTimeBy(DAY - scope.testScheduler.currentTime)
        nextDay = true
        val before = http.asked.size
        repeat(3) { i -> scope.launch { harness.fetch.get(texture(i + 2), Progress.NONE) } }
        scope.advanceUntilIdle()
        http.asked.count { "ssuserInfos" in it } shouldBe 2
        val following = http.asked.drop(before)
        following.first() shouldContain "ssuserInfos.php"
        following.filter { "mediaJeu" in it }.size shouldBe 3
        following.filter { "mediaJeu" in it }.forEach {
            it shouldNotContain "ssid="
            it shouldNotContain "sspassword="
        }
    }

    @Test
    fun `INV-17 a cancelled image frees its thread for a later request on the same gate`() = runBlocking<Unit> {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { ok(png) }
        val harness = Harness(folder, key, http, scope)
        val cancelled = scope.launch { harness.fetch.get(texture(1), Progress.NONE) }
        scope.runCurrent()
        http.asked.size shouldBe 1
        val stopped = scope.launch { cancelled.cancelAndJoin() }
        scope.runCurrent()
        stopped.isCompleted shouldBe true
        http.underWay shouldBe 0
        val later = scope.async { harness.fetch.get(texture(2), Progress.NONE) }
        scope.advanceTimeBy(2_000)
        scope.runCurrent()
        later.isCompleted shouldBe true
        later.getCompleted().shouldBeRight() shouldBe png
        http.asked.size shouldBe 2
        http.underWay shouldBe 0
    }

    @Test
    fun `a state change that keeps nothing new leaves the kept closures' file alone`() {
        folder.mkdirs()
        stateFile.writeText(KeptClosures.encode(KeptClosures.NONE))
        val scope = TestScope(StandardTestDispatcher())
        val harness = Harness(folder, key, FakeHttp { ok("<html>not an image</html>".encodeToByteArray()) }, scope)
        scope.launch { harness.fetch.get(texture(1), Progress.NONE) }
        scope.advanceUntilIdle()
        scope.launch { harness.fetch.newRun() }
        scope.advanceUntilIdle()
        harness.states.map { it.second::class } shouldBe listOf(ScreenScraperState.ClosedForRun::class, ScreenScraperState.Open::class)
        stateFile.exists() shouldBe true
    }

    @Test
    fun `an answer is an image only when its bytes are one, no image means not found, and anything else skips the texture`() {
        val scope = TestScope(StandardTestDispatcher())
        var body: Either<Unanswered, Served> = ok(png)
        val http = FakeHttp { body }
        val harness = Harness(folder, key, http, scope)

        fun got(answer: Either<Unanswered, Served>): Either<FetchFailure, ByteArray> {
            body = answer
            val got = scope.async { harness.fetch.get(texture(1), Progress.NONE) }
            scope.advanceUntilIdle()
            return got.getCompleted()
        }
        got(ok(png)).shouldBeRight() shouldBe png
        got(ok(jpeg)).shouldBeRight() shouldBe jpeg
        got(ok("NOMEDIA".encodeToByteArray())).shouldBeLeft(FetchFailure.NotFound)
        val unreadable = FetchFailure.Skipped(ScreenScraperState.ClosedForRun(Closure.UNREADABLE))
        got(ok("<html>not an image</html>".encodeToByteArray())).shouldBeLeft(unreadable)
        got(ok(png)).shouldBeLeft(unreadable)
        val before = http.asked.size
        scope.launch { harness.fetch.newRun() }
        scope.runCurrent()
        got(ok(png)).shouldBeRight()
        http.asked.size shouldBe before + 1
        got(status(430)).shouldBeLeft(FetchFailure.Skipped(ScreenScraperState.ClosedUntil(day(DAY))))
        stateFile.readText() shouldContain "2026-10-19"
        got(
            ok(ScreenScraperFetch.LOGIN_REFUSED.encodeToByteArray()),
        ).shouldBeLeft(FetchFailure.Skipped(ScreenScraperState.ClosedUntil(day(DAY))))
        ScreenScraperFetch.read(Answer(200, kept = false), ByteArray(0)) shouldBe ScreenScraperAnswer.Unreadable
        ScreenScraperFetch.read(Answer(500, kept = false), ByteArray(0)) shouldBe ScreenScraperAnswer.Status(500)
    }

    @Test
    fun `a texture the server has not, a 404 or a 410, is not found and leaves ScreenScraper open, a 5xx closes the run`() {
        val scope = TestScope(StandardTestDispatcher())
        var code = HttpURLConnection.HTTP_NOT_FOUND
        val harness = Harness(folder, key, FakeHttp { status(code) }, scope)

        fun got(): Either<FetchFailure, ByteArray> {
            val got = scope.async { harness.fetch.get(texture(1), Progress.NONE) }
            scope.advanceUntilIdle()
            return got.getCompleted()
        }
        got().shouldBeLeft(FetchFailure.NotFound)
        code = HttpURLConnection.HTTP_GONE
        got().shouldBeLeft(FetchFailure.NotFound)
        harness.fetch.open shouldBe true
        code = HttpURLConnection.HTTP_UNAVAILABLE
        got().shouldBeLeft(FetchFailure.Skipped(ScreenScraperState.ClosedForRun(Closure.UNREADABLE)))
    }

    @Test
    fun `INV-19 a wrong key turns ScreenScraper off, every texture skipped without a request, across restarts until the key changes`() {
        val scope = TestScope(StandardTestDispatcher())
        val http = FakeHttp { ok(ScreenScraperFetch.LOGIN_REFUSED.encodeToByteArray()) }
        val harness = Harness(folder, key, http, scope)
        val got = mutableListOf<Either<FetchFailure, ByteArray>>()
        repeat(3) { i -> scope.launch { got += harness.fetch.get(texture(i), Progress.NONE) } }
        scope.advanceUntilIdle()
        got.forEach { it.shouldBeLeft(FetchFailure.Skipped(ScreenScraperState.Off(Refusal.WRONG_KEY))) }
        http.asked.size shouldBe 1
        harness.fetch.open shouldBe false
        // The off state is kept for the key as a hash, never the key.
        stateFile.readText() shouldNotContain "DEVSECRET42"
        stateFile.readText() shouldNotContain "cartouche-dev"
        val again = Harness(folder, key, http, scope)
        again.fetch.open shouldBe false
        scope.launch { again.fetch.get(texture(9), Progress.NONE) }
        scope.advanceUntilIdle()
        http.asked.size shouldBe 1
        Harness(folder, key.copy(devPassword = Secret("NEWSECRET")), http, scope).fetch.open shouldBe true
    }

    @Test
    fun `credentials print without their passwords`() {
        "${key.copy(member = Some(member))}" shouldBe "Credentials(cartouche-dev, Cartouche, Option.Some(Member(someone)))"
    }

    @Test
    fun `a busy server makes the next request wait the back-off, and a server out of reach closes the run, never stalling it`() {
        val scope = TestScope(StandardTestDispatcher())
        var body: Either<Unanswered, Served> = status(429)
        val http = FakeHttp { body }
        val harness = Harness(folder, key, http, scope)
        scope.launch { harness.fetch.get(texture(1), Progress.NONE) }
        scope.advanceUntilIdle()
        body = ok(png)
        scope.launch { harness.fetch.get(texture(2), Progress.NONE) }
        scope.advanceTimeBy(9_999)
        scope.runCurrent()
        http.asked.size shouldBe 1
        scope.advanceTimeBy(2)
        scope.runCurrent()
        http.asked.size shouldBe 2
        body = Unanswered.Offline("UnknownHostException").left()
        val got = mutableListOf<Either<FetchFailure, ByteArray>>()
        scope.launch { got += harness.fetch.get(texture(3), Progress.NONE) }
        scope.advanceUntilIdle()
        got shouldBe listOf(FetchFailure.Skipped(ScreenScraperState.ClosedForRun(Closure.UNREACHABLE)).left())
        harness.fetch.open shouldBe false
        scope.launch { harness.fetch.newRun() }
        scope.runCurrent()
        harness.fetch.open shouldBe true
    }

    private companion object {
        const val MINUTE = 60_000L
        const val DAY = 24 * 60 * MINUTE

        /** The day of the test clock's [millis]: the 18th of October 2026 and the days after. */
        fun day(millis: Long): Day = Day.of(LocalDate.of(2026, 10, 18).plusDays(millis / DAY))
    }
}
