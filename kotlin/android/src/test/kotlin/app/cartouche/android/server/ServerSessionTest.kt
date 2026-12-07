// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.library.Coming
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.definition
import app.cartouche.core.platforms.playerJson
import app.cartouche.core.server.Grants
import app.cartouche.core.server.OnDevice
import app.cartouche.core.server.PairingEnd
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerArrivals
import app.cartouche.core.server.ServerCall
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.ServerReply
import app.cartouche.core.server.Token
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.left
import arrow.core.right
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldNotContain
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** A RomM played in memory, as 5.4.1 answers (`docs/study/romm-lab-findings.md`): each path's answers in turn, the last one repeated. */
internal class FakeRomm : ServerHttp {
    val asked = mutableListOf<Pair<ServerCall, Option<Token>>>()
    val answers = mutableMapOf<String, ArrayDeque<Either<ServerFailure, ServerReply>>>()

    fun on(path: String, vararg replies: Either<ServerFailure, ServerReply>) {
        answers[path] = ArrayDeque(replies.toList())
    }

    fun on(path: String, status: Int, body: String) = on(path, ServerReply(status, body).right())

    /** Run as each call is sent, before its answer. */
    var sending: (ServerCall) -> Unit = {}

    override suspend fun send(address: ServerAddress, call: ServerCall, token: Option<Token>): Either<ServerFailure, ServerReply> {
        asked += call to token
        sending(call)
        val queue = answers.getOrElse(call.path) { return ServerReply(404, "").right() }
        return if (queue.size > 1) queue.removeFirst() else queue.first()
    }

    fun polls(): Int = asked.count { it.first.path == "/api/auth/device/token" }

    companion object {
        const val HEARTBEAT = """{"SYSTEM": {"VERSION": "5.4.1", "SHOW_SETUP_WIZARD": false}}"""
        const val STARTED = """{"device_code": "dc", "user_code": "ABCD1234", "verification_path": "/pair/device",
            "verification_path_complete": "/pair/device?user_code=ABCD1234", "expires_in": 600, "interval": 5}"""
        const val GRANTED = """{"access_token": "sesame", "device_id": "dev-1", "expires_at": null,
            "scopes": ["me.read", "platforms.read", "roms.read", "roms.user.read", "roms.user.write", "assets.read", "assets.write",
            "devices.read", "devices.write", "firmware.read"]}"""
        const val PLATFORMS = """[{"id": 1, "slug": "ngc", "fs_slug": "gc", "name": "Nintendo GameCube", "rom_count": 2},
            {"id": 2, "slug": "ws", "fs_slug": "ws", "name": "ws", "rom_count": 1}]"""

        fun page(vararg roms: String) = """{"items": [${roms.joinToString()}], "total": ${roms.size}, "limit": 200, "offset": 0}"""

        fun rom(id: Int, name: String, changed: String = "2026-11-16T23:44:40+00:00") =
            """{"id": $id, "platform_id": 1, "fs_name": "$name", "fs_size_bytes": 1000, "updated_at": "$changed", "files": []}"""

        fun pending(error: String) = ServerReply(400, """{"detail": "$error"}""").right()
    }
}

/** AES-GCM under a key kept in memory: the keystore's own sealing, without the keystore Robolectric has not. */
internal class MemorySealer(private val key: SecretKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()) : Sealer {
    override fun seal(plain: ByteArray): ByteArray = Cipher.getInstance("AES/GCM/NoPadding").run {
        init(Cipher.ENCRYPT_MODE, key)
        iv + doFinal(plain)
    }

    override fun open(sealed: ByteArray): Option<ByteArray> = Either
        .catch {
            Cipher.getInstance("AES/GCM/NoPadding").run {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, sealed, 0, 12))
                doFinal(sealed, 12, sealed.size - 12)
            }
        }.getOrNone()
}

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class ServerSessionTest {
    @get:Rule val temporary = TemporaryFolder()

    private val romm = FakeRomm()
    private val sealer = MemorySealer()
    private val links = mutableListOf<Link>()
    private val catalogues = mutableListOf<ServerCatalogue>()
    private val told = mutableListOf<ServerArrivals>()
    private val catalog =
        Catalog
            .parse(
                listOf(definition(playerJson("gc.dolphin"), platform = "gc")),
                DefinitionSource(
                    "profiles.json",
                    """{"gc": {"romm": ["ngc"], "media": "minidisc", "medium": {"default": "gc_mini_dvd"}, "minimumGameBytes": 1}}""",
                ),
            ).copy(supported = setOf(PlatformId("gc")))

    /** The device holds the GameCube. */
    private val device = OnDevice(catalog, setOf(PlatformId("gc")), Coming(emptySet()), emptyList())

    /** A session whose reads mark what they found new in [news], as the plugin's bridge has them. */
    private fun TestScope.session(
        folder: File = temporary.root,
        sealing: Sealer = sealer,
        news: ServerNews = ServerNews(folder) { told += it },
    ) = ServerSession(
        folder,
        sealing,
        romm,
        backgroundScope,
        { ServerConsoles.of(catalog) },
        { testScheduler.currentTime },
        { links += it },
        { before, after ->
            catalogues += after
            news.read(before, after, ServerConsoles.of(catalog), device)
        },
    )

    private fun serving() {
        romm.on("/api/heartbeat", 200, FakeRomm.HEARTBEAT)
        romm.on("/api/auth/device/init", 201, FakeRomm.STARTED)
        romm.on("/api/platforms", 200, FakeRomm.PLATFORMS)
        romm.on("/api/roms", 200, FakeRomm.page(FakeRomm.rom(1, "Game A (Europe).rvz"), FakeRomm.rom(2, "Game B (USA).iso")))
        romm.on("/api/roms/identifiers", 200, "[1, 2]")
    }

    /** Runs what the session started until it rests: past a pairing's expiry, the background scope's work too. */
    private fun TestScope.settle() {
        advanceTimeBy(PAST_EXPIRY_MS)
        runCurrent()
    }

    private fun paired(server: String = "http://romm.local:8080") = PairedServer(
        ServerAddress.parse(server).getOrElse { error(it) },
        Token("sesame"),
        "dev-1",
        Grants(setOf("platforms.read", "roms.read")),
    )

    @Test
    fun `INV-19 a code approved pairs the device, keeps its token sealed, and reads the server's games`() = runTest {
        serving()
        romm.on(
            "/api/auth/device/token",
            FakeRomm.pending("authorization_pending"),
            FakeRomm.pending("slow_down"),
            ServerReply(200, FakeRomm.GRANTED).right(),
        )
        val session = session()
        val waiting = session.pair("Http://Romm.local:8080", "Cartouche (test)", "0.6.0").shouldBeRight()
        waiting.pairing.user shouldBe "ABCD1234"
        waiting.pairing.page shouldBe "http://romm.local:8080/pair/device?user_code=ABCD1234"
        settle()
        romm.polls() shouldBe 3
        links.map { it::class.simpleName } shouldContainExactly listOf("Waiting", "Waiting", "Paired")
        (links[1] as Link.Waiting).pairing.every.inWholeSeconds shouldBe 10
        session.link().shouldBeInstanceOf<Link.Paired>().reach shouldBe Reach.ANSWERED
        session.catalogue().roms.map { it.fileName } shouldContainExactly listOf("Game A (Europe).rvz", "Game B (USA).iso")
        romm.asked.filter { it.first.signed }.all { it.second == Some(Token("sesame")) } shouldBe true
        File(temporary.root, "remote/server").readText() shouldNotContain "sesame"
        // Read back by a session made later, as at the next start.
        session().link().shouldBeInstanceOf<Link.Paired>().server.token shouldBe Token("sesame")
    }

    @Test
    fun `leaving the pairing page stops its polls`() = runTest {
        serving()
        romm.on("/api/auth/device/token", FakeRomm.pending("authorization_pending"))
        val session = session()
        session.pair("romm.local", "Cartouche (test)", "0.6.0").shouldBeRight()
        advanceTimeBy(6_000)
        session.stopPairing()
        advanceTimeBy(600_000)
        romm.polls() shouldBe 1
        session.link() shouldBe Link.None
    }

    @Test
    fun `leaving the page while the pairing starts polls nothing once it has started`() = runTest {
        serving()
        romm.on("/api/auth/device/token", FakeRomm.pending("authorization_pending"))
        val session = session()
        romm.sending = { if (it.path == "/api/auth/device/init") session.stopPairing() }
        session.pair("romm.local", "Cartouche (test)", "0.6.0").shouldBeRight()
        advanceTimeBy(600_000)
        romm.polls() shouldBe 0
        session.link() shouldBe Link.None
    }

    @Test
    fun `a code refused or left to expire ends the pairing`() = runTest {
        serving()
        romm.on("/api/auth/device/token", FakeRomm.pending("access_denied"))
        session().pair("romm.local", "Cartouche (test)", "0.6.0").shouldBeRight()
        settle()
        links.last() shouldBe Link.Ended(ServerAddress.parse("romm.local").getOrElse { error(it) }, PairingEnd.DENIED)
        romm.on("/api/auth/device/token", FakeRomm.pending("authorization_pending"))
        session(temporary.newFolder()).pair("romm.local", "Cartouche (test)", "0.6.0").shouldBeRight()
        settle()
        links.last().shouldBeInstanceOf<Link.Ended>().why shouldBe PairingEnd.EXPIRED
        romm.polls() shouldBe 1 + 600 / 5
    }

    @Test
    fun `a pairing does not start at what is not a RomM`() = runTest {
        session().pair("nas:", "Cartouche (test)", "0.6.0").shouldBeLeft().shouldBeInstanceOf<PairingFailure.Address>()
        romm.on("/api/heartbeat", ServerFailure.Unreachable("ConnectException").left())
        session().pair("nas", "Cartouche (test)", "0.6.0").shouldBeLeft() shouldBe
            PairingFailure.Server(ServerFailure.Unreachable("ConnectException"))
        romm.on("/api/heartbeat", 200, """{"SYSTEM": {"VERSION": "5.4.1", "SHOW_SETUP_WIZARD": true}}""")
        session().pair("nas", "Cartouche (test)", "0.6.0").shouldBeLeft() shouldBe PairingFailure.SettingUp
    }

    @Test
    fun `a RomM older than 5_0, without the device flow, is too old to pair`() = runTest {
        serving()
        romm.on("/api/auth/device/init", 404, """{"detail": "Not Found"}""")
        session().pair("romm.local", "Cartouche (test)", "0.6.0").shouldBeLeft() shouldBe PairingFailure.TooOld
    }

    @Test
    fun `the address tried last stays once the server is forgotten, to pair again without typing it`() = runTest {
        serving()
        val session = session()
        session.lastAddress() shouldBe ""
        session.pair("romm.local:8080", "Cartouche (test)", "0.6.0").shouldBeRight()
        session.forget()
        session.lastAddress() shouldBe "https://romm.local:8080"
        session().lastAddress() shouldBe "https://romm.local:8080"
    }

    @Test
    fun `a test of an address tells the RomM there, whether the paired one still accepts the device, or why it cannot pair`() = runTest {
        serving()
        session(temporary.newFolder()).test("romm.local:8080").shouldBeRight().accepts shouldBe None
        ServerLinkStore(temporary.root, sealer).set(paired()).shouldBeRight()
        val session = session()
        romm.on("/api/users/me", 200, """{"id": 1}""")
        session.test("http://romm.local:8080").shouldBeRight() shouldBe Tested(paired().address, "5.4.1", Some(true))
        session.test("https://romm.local:8080").shouldBeRight().accepts shouldBe None
        romm.on("/api/users/me", 401, """{"detail": "Invalid token"}""")
        session.test("http://romm.local:8080").shouldBeRight().accepts shouldBe Some(false)
        session.test("nas:").shouldBeLeft().shouldBeInstanceOf<PairingFailure.Address>()
        romm.on("/api/heartbeat", ServerFailure.Unreachable("ConnectException").left())
        session.test("http://romm.local:8080").shouldBeLeft() shouldBe PairingFailure.Server(ServerFailure.Unreachable("ConnectException"))
        session.lastAddress() shouldBe ""
    }

    @Test
    fun `a refresh asks only what changed since, and lets go of what the server deleted`() = runTest {
        serving()
        val session = session()
        ServerLinkStore(temporary.root, sealer).set(paired()).shouldBeRight()
        session.refresh()
        settle()
        romm.on("/api/roms", 200, FakeRomm.page(FakeRomm.rom(1, "Game A (Europe) (Rev 1).rvz", "2026-11-18T10:00:00+00:00")))
        romm.on("/api/roms/identifiers", 200, "[1]")
        session.refresh()
        settle()
        val after =
            romm.asked.filter { it.first.path == "/api/roms" }.map { (call) ->
                call.query.filter { it.first == "updated_after" }.map { it.second }
            }
        after shouldBe listOf(emptyList(), listOf("2026-11-16T23:44:40+00:00"))
        session.catalogue().roms.map { it.fileName } shouldContainExactly listOf("Game A (Europe) (Rev 1).rvz")
        catalogues.size shouldBe 2
    }

    @Test
    fun `a server out of reach or refusing the token keeps the games as last read`() = runTest {
        serving()
        val session = session()
        ServerLinkStore(temporary.root, sealer).set(paired()).shouldBeRight()
        session.refresh()
        settle()
        romm.on("/api/platforms", ServerFailure.Unreachable("SocketTimeoutException").left())
        session.refresh()
        settle()
        session.link().shouldBeInstanceOf<Link.Paired>().reach shouldBe Reach.UNREACHABLE
        romm.on("/api/platforms", 401, """{"detail": "Not authenticated"}""")
        session.refresh()
        settle()
        session.link().shouldBeInstanceOf<Link.Paired>().reach shouldBe Reach.REFUSED
        session.catalogue().roms.size shouldBe 2
    }

    @Test
    fun `a server forgotten takes its token and its games with it`() = runTest {
        serving()
        val session = session()
        ServerLinkStore(temporary.root, sealer).set(paired()).shouldBeRight()
        session.refresh()
        settle()
        session.forget()
        session.link() shouldBe Link.None
        session.catalogue() shouldBe ServerCatalogue()
        File(temporary.root, "remote/server").exists() shouldBe false
    }

    @Test
    fun `a game come to the server is marked new and told, never at the first read after a pairing, and stays so after a restart`() =
        runTest {
            serving()
            romm.on("/api/auth/device/token", ServerReply(200, FakeRomm.GRANTED).right())
            val news = ServerNews(temporary.root) { told += it }
            val session = session(news = news)
            session.pair("romm.local", "Cartouche (test)", "0.6.0").shouldBeRight()
            settle()
            session.catalogue().roms.size shouldBe 2
            news.now() shouldBe ServerArrivals()
            romm.on("/api/roms", 200, FakeRomm.page(FakeRomm.rom(3, "Game C (Japan).rvz", "2026-11-18T10:00:00+00:00")))
            romm.on("/api/roms/identifiers", 200, "[1, 2, 3]")
            session.refresh()
            settle()
            val third = setOf(ServerKey(PlatformId("gc"), 3))
            news.now() shouldBe ServerArrivals(third, third)
            told shouldContainExactly listOf(news.now())
            ServerNews(temporary.root) {}.now() shouldBe news.now()
        }

    @Test
    fun `opening a shelf clears what it announces, not its boxes' marks, and forgetting the server clears every mark`() = runTest {
        serving()
        ServerLinkStore(temporary.root, sealer).set(paired()).shouldBeRight()
        val news = ServerNews(temporary.root) { told += it }
        val session = session(news = news)
        session.refresh()
        settle()
        romm.on("/api/roms", 200, FakeRomm.page(FakeRomm.rom(3, "Game C (Japan).rvz", "2026-11-18T10:00:00+00:00")))
        romm.on("/api/roms/identifiers", 200, "[1, 2, 3]")
        session.refresh()
        settle()
        val third = ServerKey(PlatformId("gc"), 3)
        news.shelfOpened(PlatformId("gc")) shouldBe ServerArrivals(unseen = setOf(third))
        news.left(third) shouldBe ServerArrivals()
        romm.on("/api/roms", 200, FakeRomm.page(FakeRomm.rom(4, "Game D (USA).rvz", "2026-11-19T10:00:00+00:00")))
        romm.on("/api/roms/identifiers", 200, "[1, 2, 3, 4]")
        session.refresh()
        settle()
        news.now().unseen shouldBe setOf(ServerKey(PlatformId("gc"), 4))
        session.forget()
        news.now() shouldBe ServerArrivals()
    }

    @Test
    fun `a server stored with a key since lost is no server`() = runTest {
        ServerLinkStore(temporary.root, sealer).set(paired()).shouldBeRight()
        session(sealing = MemorySealer()).link() shouldBe Link.None
    }

    private companion object {
        const val PAST_EXPIRY_MS = 700_000L
    }
}
