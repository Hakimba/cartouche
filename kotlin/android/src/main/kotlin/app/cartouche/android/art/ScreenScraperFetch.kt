// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.art

import app.cartouche.android.BuildConfig
import app.cartouche.android.storage.StateFile
import app.cartouche.android.trace
import app.cartouche.core.art.Account
import app.cartouche.core.art.Candidate
import app.cartouche.core.art.Day
import app.cartouche.core.art.KeptClosures
import app.cartouche.core.art.KeyHash
import app.cartouche.core.art.Limits
import app.cartouche.core.art.Moment
import app.cartouche.core.art.ScreenScraperAnswer
import app.cartouche.core.art.ScreenScraperState
import app.cartouche.wire.sent
import app.cartouche.wire.storage.StateFile
import app.cartouche.wire.storage.orUnreadable
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.left
import arrow.core.right
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URLEncoder

/** A password: printed as stars wherever it lands, it is written out only by [reveal], into a request. */
@JvmInline
internal value class Secret(private val value: String) {
    override fun toString(): String = "***"

    fun reveal(): String = value
}

/** A ScreenScraper member, whose quota and threads the requests count on. */
internal data class Member(val id: String, val password: Secret) {
    /** Never the password: a member may be traced. */
    override fun toString(): String = "Member($id)"
}

/** The app's developer key and, if any, the member its requests go as: built into the app, never stored or traced. */
internal data class Credentials(val devId: String, val devPassword: Secret, val softName: String, val member: Option<Member>) {
    override fun toString(): String = "Credentials($devId, $softName, $member)"

    companion object {
        /**
         * The credentials built into the app (`local.properties` or the environment at build time); none without a
         * key: the app then has no ScreenScraper.
         */
        fun fromBuild(): Option<Credentials> = Some(BuildConfig.SCREENSCRAPER_DEVID).filter(String::isNotEmpty).map { devId ->
            val ssid = Some(BuildConfig.SCREENSCRAPER_SSID).filter(String::isNotEmpty)
            val member = ssid.map { Member(it, Secret(BuildConfig.SCREENSCRAPER_SSPASSWORD)) }
            Credentials(devId, Secret(BuildConfig.SCREENSCRAPER_DEVPASSWORD), BuildConfig.SCREENSCRAPER_SOFTNAME, member)
        }
    }
}

/** What the scraper knows of ScreenScraper: whether it takes requests, that a run starts, that the network is back. */
internal interface Textures {
    val open: Boolean

    /** Whether the next run may ask it: open, or closed for the last run alone, which a new run opens again. */
    val usable: Boolean get() = open

    suspend fun newRun()

    suspend fun networkBack()

    companion object {
        /** No ScreenScraper: never open. */
        val NONE: Textures =
            object : Textures {
                override val open: Boolean get() = false

                override suspend fun newRun() = Unit

                override suspend fun networkBack() = Unit
            }
    }
}

/**
 * One request at a time with the key alone; with a member, its threads and per-minute allowance, read from `ssuserInfos.php` at the first
 * request of each day. After a 429 the next request waits [BACK_OFF]. The credentials go into a URL at request time only: nothing stored
 * or traced holds them. [stateFile] keeps what outlives a restart ([KeptClosures]).
 */
internal class ScreenScraperFetch(
    private val http: Http,
    private val credentials: Credentials,
    stateFile: File,
    private val now: () -> Long,
    private val today: () -> Day,
    private val changed: (ScreenScraperState) -> Unit,
) : Textures {
    /** The gate: guards [state], [limits], [member], [checkedOn], [sent] and [underWay]. */
    private val lock = Mutex()

    private val key = KeyHash(ArtStore.sha1("${credentials.devId}:${credentials.devPassword.reveal()}"))

    private val kept = StateFile(stateFile, KeptClosures.NONE, { KeptClosures.decode(it).orUnreadable() }, KeptClosures::encode)

    @Volatile private var state: ScreenScraperState = kept.get().state(key, today())

    @Volatile private var limits = Limits.KEY_ALONE

    @Volatile private var member = credentials.member

    private var checkedOn: Option<Day> = None

    private val sent = ArrayDeque<Long>()

    /** The requests sent since the run began, traced as the next begins. */
    private var requested = 0

    private var underWay = 0

    /**
     * Counts the threads freed and the limits read: a request waiting for a thread waits for this to
     * change, which a thread freed and taken back at once still does (a value would be conflated).
     */
    private val freed = MutableStateFlow(0)

    /** One account check at a time: requests arriving together on a new day wait for the one that checks. */
    private val checking = Mutex()

    override val open: Boolean get() = state.on(today()) is ScreenScraperState.Open

    override val usable: Boolean get() = state.reopened().on(today()) is ScreenScraperState.Open

    override suspend fun newRun() {
        lock.withLock {
            if (requested > 0) trace("art") { "ScreenScraper: $requested requests in the last run" }
            requested = 0
            change(state.reopened())
        }
    }

    override suspend fun networkBack() {
        lock.withLock { change(state.reconnected()) }
    }

    /**
     * [texture]'s image, downloaded into [image], [progress] told as it downloads; skipped at once while ScreenScraper
     * is not open, not found when the game has no such image.
     */
    suspend fun get(texture: Candidate.Texture, progress: Progress, image: File): Either<FetchFailure, Unit> {
        checkAccount()
        val sent = admitted().getOrElse { return it.left() }
        val largest = if (texture.media.boxFace) ArtImages.FACE_LARGEST else ArtImages.LARGEST
        val url =
            url(
                IMAGE,
                "systemeid" to "${texture.system.id}",
                "jeuid" to "${texture.game.id}",
                "media" to texture.media.name,
                "maxwidth" to "$largest",
                "maxheight" to "$largest",
            )
        return try {
            val body = TextureSink(image)
            val result = http.get(url, progress, body)
            // The image came: ScreenScraper answered well, the device failed to keep it.
            if (body.unstored) {
                answered(ScreenScraperAnswer.Image, sent)
                FetchFailure.Unstored.left()
            } else {
                answered(answerOf(result, body.head()), sent)
            }
        } finally {
            release()
        }
    }

    /** Frees the request's thread, even once the request is cancelled. */
    private suspend fun release() {
        withContext(NonCancellable) {
            lock.withLock {
                underWay--
                freed.value++
            }
        }
    }

    private suspend fun answered(answer: ScreenScraperAnswer, sent: Moment): Either<FetchFailure, Unit> {
        val next = lock.withLock { change(state.after(answer, tomorrow(), sent, Moment(now()))) }
        return when (answer) {
            ScreenScraperAnswer.Image -> Unit.right()
            ScreenScraperAnswer.NoMedia -> FetchFailure.NotFound.left()
            ScreenScraperAnswer.LoginRefused,
            ScreenScraperAnswer.TimedOut,
            ScreenScraperAnswer.Unreachable,
            ScreenScraperAnswer.Unreadable,
            is ScreenScraperAnswer.Status,
            -> FetchFailure.Skipped(next).left()
        }
    }

    /**
     * Waits for a request's turn: ScreenScraper open, a thread free, the minute's allowance and the back-off over;
     * answers the moment it is sent, or skipped when not open.
     */
    private suspend fun admitted(): Either<FetchFailure.Skipped, Moment> {
        while (true) {
            val admission =
                lock.withLock {
                    val open =
                        when (val current = change(state.on(today()))) {
                            is ScreenScraperState.Open -> current
                            is ScreenScraperState.ClosedForRun, is ScreenScraperState.ClosedUntil, is ScreenScraperState.Off ->
                                return FetchFailure.Skipped(current).left()
                        }
                    val time = now()
                    while (sent.isNotEmpty() && sent.first() <= time - MINUTE) sent.removeFirst()
                    val backOff = open.slowedAt.map { it.millis + BACK_OFF - time }.filter { it > 0 }
                    val window = limits.perMinute.filter { sent.size >= it }.map { sent.first() + MINUTE - time }
                    when {
                        underWay >= limits.threads -> Admission.Full(freed.value)
                        backOff.isSome() || window.isSome() -> Admission.Later(maxOf(backOff.getOrElse { 0 }, window.getOrElse { 0 }))
                        else -> {
                            underWay++
                            requested++
                            sent.addLast(time)
                            return Moment(time).right()
                        }
                    }
                }
            when (admission) {
                is Admission.Full -> freed.first { it != admission.seen }
                is Admission.Later -> delay(admission.millis)
            }
        }
    }

    private sealed interface Admission {
        /** Every thread is taken: wait for one freed after the [seen] so far. */
        data class Full(val seen: Int) : Admission

        /** Wait [millis] for the minute's allowance or the back-off. */
        data class Later(val millis: Long) : Admission
    }

    /**
     * The member is left out from then on only when refused ([Account.Refused]); an answer that says nothing of them counts for the state
     * as any request's, and the day stays unchecked.
     */
    private suspend fun checkAccount() = checking.withLock {
        if (!due()) return@withLock
        val sent = admitted().getOrElse { return@withLock }
        val account = MemorySink(ACCOUNT_BYTES)
        val result =
            try {
                http.get(url(USER, "output" to "json"), Progress.NONE, account)
            } finally {
                release()
            }
        lock.withLock {
            val body = account.bytes()
            val told = result.getOrNone().flatMap { Account.of(it.status, Some(it).filter(Answer::kept).map { body.decodeToString() }) }
            told.fold({ change(state.after(answerOf(result, body), tomorrow(), sent, Moment(now()))) }) { found ->
                checkedOn = Some(today())
                limits =
                    when (found) {
                        is Account.Member -> found.limits
                        Account.Refused -> Limits.KEY_ALONE.also { member = None }
                    }
                freed.value++
                trace(
                    "art",
                ) { "ScreenScraper account: ${if (found is Account.Member) "${found.limits}" else "refused, the key alone from now on"}" }
            }
        }
    }

    /**
     * What the server answered, for the state: no answer in time or no server reached count as answers of their own.
     */
    private fun answerOf(result: Either<Unanswered, Answer>, body: ByteArray): ScreenScraperAnswer = result.fold({ unanswered ->
        when (unanswered) {
            is Unanswered.Offline -> ScreenScraperAnswer.Unreachable
            Unanswered.TimedOut -> ScreenScraperAnswer.TimedOut
        }
    }) { read(it, body) }

    private suspend fun due(): Boolean = lock.withLock { member.isSome() && checkedOn != Some(today()) }

    private fun change(next: ScreenScraperState): ScreenScraperState {
        if (next != state) {
            state = next
            changed(next)
            val before = kept.get()
            when (val after = before.after(next, key)) {
                before -> Unit
                KeptClosures.NONE -> kept.clear()
                else -> kept.set(after).onLeft { trace("art") { "ScreenScraper closure not kept: ${it.message}" } }
            }
        }
        return next
    }

    private fun tomorrow(): Day = today().next()

    private fun url(script: String, vararg params: Pair<String, String>): String {
        val key =
            listOf("devid" to credentials.devId, "devpassword" to credentials.devPassword.reveal(), "softname" to credentials.softName)
        val account = member.fold({ emptyList() }) { listOf("ssid" to it.id, "sspassword" to it.password.reveal()) }
        return "$API$script?" + (key + account + params).joinToString("&") { (name, value) -> "$name=${URLEncoder.encode(value, "UTF-8")}" }
    }

    companion object {
        private const val API = "https://api.screenscraper.fr/api2/"
        private const val IMAGE = "mediaJeu.php"
        private const val USER = "ssuserInfos.php"
        private const val MINUTE = 60_000L

        /** How long the next request waits after a 429, from its arrival. */
        const val BACK_OFF = 10_000L

        private val PNG = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)
        private val JPEG = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
        private const val NO_MEDIA = "NOMEDIA"

        /** The text a wrong key is answered with on an image, as a 200; a refused member's text starts alike, so [DEVELOPER_REFUSED] tells. */
        const val LOGIN_REFUSED = "Erreur de login : Vérifier vos identifiants développeur !"

        private const val DEVELOPER_REFUSED = "identifiants développeur"

        /** What [answer] says, its body starting with [head]: an image only when its bytes are one. */
        fun read(answer: Answer, head: ByteArray): ScreenScraperAnswer = when {
            answer.status != HttpURLConnection.HTTP_OK -> ScreenScraperAnswer.ofStatus(answer.status)
            !answer.kept -> ScreenScraperAnswer.Unreadable
            isImage(head) -> ScreenScraperAnswer.Image
            head.size > LONGEST_TEXT -> ScreenScraperAnswer.Unreadable
            head.decodeToString() == NO_MEDIA -> ScreenScraperAnswer.NoMedia
            DEVELOPER_REFUSED in head.decodeToString() -> ScreenScraperAnswer.LoginRefused
            else -> ScreenScraperAnswer.Unreadable
        }

        private const val LONGEST_TEXT = 1024

        /** The member's limits are a short JSON text. */
        private const val ACCOUNT_BYTES = 64 * 1024

        private fun isImage(head: ByteArray): Boolean = head.startsWith(PNG) || head.startsWith(JPEG)

        /** The longest magic, [PNG]'s: enough first bytes to tell an image. */
        private const val MAGIC = 4

        /**
         * A texture's answer: written to [file] once its first bytes show an image, held in memory otherwise (an error's text,
         * which may echo the request and its credentials, never reaches the disk), [LONGEST_TEXT] bytes at most.
         */
        private class TextureSink(private val file: File) : Sink {
            private val text = MemorySink(LONGEST_TEXT)
            private var start = ByteArray(0)
            private var image: Option<FileSink> = None

            override fun take(bytes: ByteArray, count: Int): Boolean = image.fold({
                if (start.size < MAGIC) start += bytes.copyOf(minOf(count, MAGIC - start.size))
                if (start.size >= MAGIC && isImage(start)) {
                    FileSink(file).also { image = Some(it) }.let { it.take(text.bytes(), text.bytes().size) && it.take(bytes, count) }
                } else {
                    text.take(bytes, count)
                }
            }) { it.take(bytes, count) }

            /** The body's first bytes: an image's magic, or the whole text. */
            fun head(): ByteArray = image.fold({ text.bytes() }) { start }

            /** Whether the image could not be written on the device. */
            val unstored: Boolean get() = image.isSome(FileSink::unstored)

            override fun close() {
                image.onSome(FileSink::close)
            }
        }

        private fun ByteArray.startsWith(prefix: ByteArray): Boolean = size >= prefix.size && prefix.indices.all { this[it] == prefix[it] }
    }
}
