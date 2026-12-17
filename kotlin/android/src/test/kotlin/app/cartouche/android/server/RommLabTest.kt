// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.ShippedApp
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.saves.SaveTable
import app.cartouche.core.saves.headOf
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.Md5
import app.cartouche.core.server.PlaySession
import app.cartouche.core.server.Romm
import app.cartouche.core.server.RommSave
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.ServerReply
import app.cartouche.core.server.TransferBook
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.server.key
import app.cartouche.core.uri
import app.cartouche.wire.Failed
import app.cartouche.wire.sent
import arrow.core.Either
import arrow.core.None
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.toOption
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.assertions.arrow.core.shouldBeSome
import io.kotest.matchers.collections.shouldContainAll
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Base64

/**
 * Run by hand and before a release, never in CI: the plugin's own code against a disposable RomM holding the games of
 * [LAB_SHELF] (random bytes under game names), `-Promm.lab=URL -Promm.lab.admin=USER:PASSWORD -Promm.lab.library=DIR` (its
 * `roms` folder, to read the games back). Its admin approves the pairing as the server's web page does.
 */
@RunWith(RobolectricTestRunner::class)
class RommLabTest {
    @get:Rule val temporary = TemporaryFolder()

    private val lab = System.getProperty("cartouche.romm.lab").orEmpty()
    private val login =
        "Basic " + Base64.getEncoder().encodeToString(System.getProperty("cartouche.romm.lab.admin").orEmpty().toByteArray())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val consoles = ServerConsoles.of(ShippedApp.catalog)
    private val http = JavaServerHttp("Cartouche")

    @After fun stop() = scope.cancel()

    /** A session paired with the lab, as a player does: the code shown, approved in the server's page. */
    private suspend fun paired(): Pair<ServerSession, ServerCatalogue> {
        assumeTrue("Run with -Promm.lab=URL -Promm.lab.admin=USER:PASSWORD", lab.isNotEmpty())
        val read = CompletableDeferred<ServerCatalogue>()
        val session =
            ServerSession(temporary.root, MemorySealer(), http, scope, { consoles }, System::currentTimeMillis, {}) { _, after ->
                if (after.roms.isNotEmpty()) read.complete(after)
            }
        val waiting = session.pair(lab, "Cartouche (lab)", "test").shouldBeRight()
        val scopes = Romm.SCOPES.joinToString(",") { "\"$it\"" }
        admin("POST", "/api/auth/device/approve", """{"user_code":"${waiting.pairing.user}","approved_scopes":[$scopes]}""") shouldBe 200
        return session to withTimeout(READ_MS) { read.await() }
    }

    private fun admin(method: String, path: String, body: String): Int = (URL("$lab$path").openConnection() as HttpURLConnection).run {
        requestMethod = method
        doOutput = true
        setRequestProperty("Authorization", login)
        setRequestProperty("Content-Type", "application/json")
        outputStream.use { it.write(body.toByteArray()) }
        responseCode.also { disconnect() }
    }

    @Test
    fun `a pairing approved in the server's page gives the token and the server's games`() = runBlocking<Unit> {
        val (session, catalogue) = paired()
        session.link().shouldBeInstanceOf<Link.Paired>()
        val shelf = catalogue.shelf(consoles).games.map { "${it.platform.value} ${it.title}" }
        shelf.sorted() shouldBe LAB_SHELF.sorted()
    }

    @Test
    fun `a test of the address answers before pairing, accepts the device once paired, and finds nothing at another port`() =
        runBlocking<Unit> {
            assumeTrue("Run with -Promm.lab=URL -Promm.lab.admin=USER:PASSWORD", lab.isNotEmpty())
            val alone =
                ServerSession(temporary.newFolder(), MemorySealer(), http, scope, { consoles }, System::currentTimeMillis, {}) { _, _ -> }
            alone.test(lab).shouldBeRight().accepts shouldBe None
            val (session) = paired()
            session.test(lab).shouldBeRight().accepts shouldBe Some(true)
            val port = URL(lab).port
            session.test(lab.replace(":$port", ":${port + 1}")).shouldBeLeft().shouldBeInstanceOf<PairingFailure.Server>()
        }

    @Test
    fun `a download cut half-way goes on where it stopped and arrives whole, as the server keeps it`() = runBlocking<Unit> {
        val (session, catalogue) = paired()
        val game = catalogue.shelf(consoles).games.first { it.title == "Lab Hunter" }
        val cutting = Cutting(http, after = 100_000)
        val folder = FakeGameFolder()
        val transfers = transfers(folder, cutting, session)
        transfers.ask(listOf(game.key), INTO)
        until { transfers.now.of(game.key) is Fetch.Ended }
        transfers.now.of(game.key) shouldBe Fetch.Failed(TransferFailure.NetworkLost)
        cutting.cut = false
        transfers.ask(listOf(game.key), INTO)
        until { transfers.now.of(game.key) == Fetch.Ready }
        cutting.ranges.last() shouldBe "bytes=100000-"
        folder.files.getValue("Lab Hunter (Europe).iso.ready").toList() shouldBe served("ps2/Lab Hunter (Europe).iso").toList()
    }

    @Test
    fun `a game of two discs kept as loose files on the server downloads as one game, every file of it`() = runBlocking<Unit> {
        val (session, catalogue) = paired()
        val game = catalogue.shelf(consoles).games.single { it.title == "Lab Saga" }
        val folder = FakeGameFolder()
        val transfers = transfers(folder, http, session)
        transfers.ask(listOf(game.key), INTO)
        until { transfers.now.of(game.key) is Fetch.Ended || transfers.now.of(game.key) == Fetch.Ready }
        transfers.now.of(game.key) shouldBe Fetch.Ready
        folder.files.keys shouldBe
            listOf("Disc 1).bin", "Disc 1).cue", "Disc 2).bin", "Disc 2).cue").map { "Lab Saga (Europe) ($it.ready" }.toSet()
        folder.files.getValue("Lab Saga (Europe) (Disc 2).bin.ready").toList() shouldBe
            served("psx/Lab Saga (Europe) (Disc 2).bin").toList()
    }

    @Test
    fun `saves go through RomM as Cartouche sends and takes them, a slot moved elsewhere refused as RomM promises`() = runBlocking<Unit> {
        val (first, catalogue) = paired()
        val (second, _) = paired()
        val game = catalogue.shelf(consoles).games.first { it.title == "Lab Quest" }
        emptySlot(game.id)

        fun device(session: ServerSession) = (session.link() as Link.Paired).server

        suspend fun send(session: ServerSession, bytes: ByteArray, overwrite: Boolean = false): ServerReply {
            val server = device(session)
            return http
                .send(
                    server.address,
                    Romm.sendSave(game.id, server.device, "mgba", "Lab Quest (Europe).srm", bytes, md5(bytes), overwrite),
                    Some(server.token),
                ).shouldBeRight()
        }

        suspend fun versions(session: ServerSession): List<RommSave> {
            val server = device(session)
            return Romm
                .saves(
                    http.send(server.address, Romm.saves(game.id, server.device), Some(server.token)).shouldBeRight(),
                ).shouldBeRight()
        }
        val one = ByteArray(32_768) { (it * 7).toByte() }
        val sent = Romm.sent(send(first, one)).shouldBeRight()
        sent.hash shouldBe Some(md5(one))
        val head = headOf(versions(second)).shouldBeSome()
        head.id shouldBe sent.id
        // The second device takes it, then says so.
        val server = device(second)
        val taken =
            http.open(
                server.address.url("/api/saves/${head.id}/content", Romm.saveContent(head.id, server.device).query),
                second.headers(server.address.url("/api/saves/${head.id}/content")),
            )
        taken.shouldBeRight().body.use { it.readBytes() }.toList() shouldBe one.toList()
        http.send(server.address, Romm.saveTaken(head.id, server.device, md5(one)), Some(server.token)).shouldBeRight().status shouldBe 200
        // The first device writes again. RomM dates its version anew when the second says it took it, so the first may be
        // refused though nothing new is there: having read the slot's head still at its own version, it sends anyway.
        val two = ByteArray(32_768) { (it * 11).toByte() }
        headOf(versions(first)).shouldBeSome().id shouldBe sent.id
        Romm.sent(send(first, two, overwrite = true)).shouldBeRight()
        val three = ByteArray(32_768) { (it * 13).toByte() }
        send(second, three).status shouldBe 409
        val kept = Romm.sent(send(second, three, overwrite = true)).shouldBeRight()
        headOf(versions(first)).shouldBeSome().id shouldBe kept.id
        versions(first).map { it.hash } shouldContainAll listOf(Some(md5(two)), Some(md5(three)))
    }

    @Test
    fun `two devices keep one game's save the same through RomM, and both kept when both played`() = runBlocking<Unit> {
        val (one, catalogue) = paired()
        val (two, _) = paired()
        val game = catalogue.shelf(consoles).games.first { it.title == "Pixel Racer" }
        val table =
            SaveTable
                .parse(
                    DefinitionSource("saves.json", File(System.getProperty("cartouche.app"), "data/platforms/saves.json").readText()),
                ).getOrElse {
                    error(it)
                }
        val retroArch = table.of("com.retroarch.aarch64").getOrElse { error("RetroArch") }
        val save = "Pixel Racer (USA).srm"
        val target = SaveTarget(game.id, game.platform, app.cartouche.core.FileName("Pixel Racer (USA).gba"), retroArch, None, INTO, save)

        // Each device as a game chosen and not started: a version may be taken.
        fun device(session: ServerSession, folder: FakeGameFolder, home: File) = SaveSync(
            home,
            { table },
            folder,
            http,
            http,
            { (session.link() as? Link.Paired).toOption().map { it.server } },
            System::currentTimeMillis,
        ).also { it.open(target) }
        emptySlot(game.id)
        val first = FakeGameFolder(mapOf(save to bytes(1)))
        val second = FakeGameFolder()
        val a = device(one, first, temporary.newFolder())
        val b = device(two, second, temporary.newFolder())
        a.sync(target).shouldBeRight() shouldBe SaveOutcome.Sent
        b.sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
        second.files.getValue(save).toList() shouldBe bytes(1).toList()
        a.sync(target).shouldBeRight() shouldBe SaveOutcome.Agreed
        // Played on the second device: sent, then taken by the first.
        second.remove(save)
        second.add(save, bytes(2))
        b.sync(target).shouldBeRight() shouldBe SaveOutcome.Sent
        a.sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
        first.files.getValue(save).toList() shouldBe bytes(2).toList()
        // Both played apart: the first sends; the second, changed too, keeps its own and sends it, the first's kept by RomM.
        first.remove(save)
        first.add(save, bytes(3))
        second.remove(save)
        second.add(save, bytes(4))
        a.sync(target).shouldBeRight() shouldBe SaveOutcome.Sent
        b.sync(target).shouldBeRight().shouldBeInstanceOf<SaveOutcome.BothKept>()
        a.sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
        first.files.getValue(save).toList() shouldBe bytes(4).toList()
    }

    @Test
    fun `a time played reaches RomM, with its game and how long it lasted`() = runBlocking<Unit> {
        val (session, catalogue) = paired()
        val game = catalogue.shelf(consoles).games.first { it.title == "Lab Kart" }
        val server = (session.link() as Link.Paired).server
        val played = PlaySession(game.id, "2026-12-02T10:00:00Z", "2026-12-02T10:42:00Z", 42 * 60_000L)
        http.send(server.address, Romm.playSessions(server.device, listOf(played)), Some(server.token)).shouldBeRight().status shouldBe 201
        val listed =
            http
                .send(
                    server.address,
                    app.cartouche.core.server.ServerCall("/api/play-sessions", listOf("rom_id" to "${game.id}")),
                    Some(server.token),
                ).shouldBeRight()
                .body
        Json.parseToJsonElement(listed).toString() shouldContain "2520000"
    }

    /** The lab's [rom] with no save, whatever an earlier run left: the lab's admin is the account the devices pair with. */
    private fun emptySlot(rom: Long) {
        val listed =
            (URL("$lab/api/saves?rom_id=$rom").openConnection() as HttpURLConnection).run {
                setRequestProperty("Authorization", login)
                inputStream.use { it.readBytes().decodeToString() }.also { disconnect() }
            }
        val ids = Json.parseToJsonElement(listed).jsonArray.map { it.jsonObject.getValue("id").jsonPrimitive.long }
        if (ids.isNotEmpty()) admin("POST", "/api/saves/delete", """{"saves":[${ids.joinToString(",")}]}""") shouldBe 200
    }

    private fun bytes(seed: Int) = ByteArray(8_192) { (it * 31 + seed).toByte() }

    private fun md5(bytes: ByteArray): Md5 = Md5.of(java.security.MessageDigest.getInstance("MD5").digest(bytes))

    private fun transfers(folder: FakeGameFolder, through: TransferHttp, session: ServerSession) = Transfers(
        TransferBook.EMPTY,
        {},
        folder,
        through,
        { key: ServerKey -> session.download(key) },
        session::headers,
        scope,
        Dispatchers.IO,
        { false },
        progressed = { _, _ -> },
        told = {},
    )

    /** The bytes the lab serves for [path] under its `roms` folder, as written on this PC. */
    private fun served(path: String): ByteArray {
        val library = System.getProperty("cartouche.romm.lab.library").orEmpty()
        assumeTrue("Run with -Promm.lab.library=DIR to read the games back", library.isNotEmpty())
        return File(library, path).readBytes()
    }

    /** The real HTTP, a file's body cut after [after] bytes while [cut]: the server's answer to a resume is the real one. */
    private class Cutting(private val real: TransferHttp, private val after: Int) : TransferHttp {
        @Volatile var cut = true
        val ranges = mutableListOf<String>()

        override fun open(url: String, headers: Map<String, String>): Either<TransferFailure, Opened> =
            real.open(url, headers).map { opened ->
                headers["Range"]?.let(ranges::add)
                if (!cut) {
                    opened
                } else {
                    Opened(
                        opened.status,
                        opened.contentRange,
                        opened.version,
                        Short(opened.body, after),
                        opened.cancel,
                        opened::close,
                    )
                }
            }
    }

    private class Short(private val body: InputStream, private var left: Int) : InputStream() {
        override fun read(): Int = if (left-- <= 0) throw java.io.IOException("cut") else body.read()

        override fun read(buffer: ByteArray, at: Int, size: Int): Int {
            if (left <= 0) throw java.io.IOException("cut")
            return body.read(buffer, at, minOf(size, left)).also { if (it > 0) left -= it }
        }
    }

    private suspend fun until(what: () -> Boolean) = withTimeout(READ_MS) { while (!what()) delay(50) }

    private companion object {
        const val READ_MS = 60_000L
        val INTO = uri("content://folder/tree/lab")

        /** The games the server holds, as the shelf shows them. */
        val LAB_SHELF =
            listOf(
                "gba Lab Quest",
                "gba Pixel Racer",
                "snes Lab Kart",
                "n64 Lab 64",
                "psx Lab Saga",
                "psx Lab Racing",
                "ps2 Lab Hunter",
                "ps2 Lab Folder Game",
                "nds Lab Touch",
            )
    }
}
