// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.FileName
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.saves.SaveTable
import app.cartouche.core.server.Grants
import app.cartouche.core.server.Romm
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerCall
import app.cartouche.core.server.ServerReply
import app.cartouche.core.server.Token
import app.cartouche.core.uri
import app.cartouche.wire.sent
import arrow.core.None
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.right
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File
import java.security.MessageDigest

/**
 * INV-01 for saves: a save taken from the server replaces one of the player's only before its game starts, once kept
 * aside and written whole beside it, never one changed meanwhile; a write cut short is finished; a save is never sent
 * over a version another device made unseen.
 */
@RunWith(RobolectricTestRunner::class)
class SaveSyncTest {
    @get:Rule val temp = TemporaryFolder()

    private val table =
        SaveTable
            .parse(DefinitionSource("saves.json", File(System.getProperty("cartouche.app"), "data/platforms/saves.json").readText()))
            .getOrElse { error(it) }
    private val gbaEmu = table.of("com.explusalpha.GbaEmu").getOrElse { error("GBA.emu") }
    private val address = ServerAddress.parse("http://romm.local:8080").getOrElse { error(it) }
    private val paired = PairedServer(address, Token("sesame"), "device-1", Grants(setOf("assets.read", "assets.write")))
    private val mine = "my save".encodeToByteArray()
    private val theirs = "their save".encodeToByteArray()
    private val played = "played here".encodeToByteArray()
    private val game = "Lab Quest (Europe).gba"
    private val save = "Lab Quest (Europe).sav"
    private val target = SaveTarget(1, PlatformId("gba"), FileName(game), gbaEmu, None, uri("content://folder"), save)

    private fun md5(bytes: ByteArray) = MessageDigest.getInstance("MD5").digest(bytes).joinToString("") { "%02x".format(it) }

    /** A RomM of [version] whose slot holds [versions] (id to content), answering each save sent with [answers] in turn. */
    private inner class Server(
        var versions: List<Pair<Long, ByteArray>>,
        private val answers: MutableList<Int> = mutableListOf(200),
        val version: String = "5.4.1",
    ) {
        val sent = mutableListOf<ServerCall>()
        val taken = mutableListOf<Long>()

        /** Called as a save is sent, before the server answers it. */
        var sending: () -> Unit = {}

        val http =
            ServerHttp { _, call, _ ->
                when {
                    call.path == "/api/heartbeat" -> ServerReply(200, """{"SYSTEM":{"VERSION":"$version"}}""")
                    call.path == "/api/saves" && call.upload.isSome() -> {
                        sent += call
                        sending()
                        val status = answers.removeAt(0)
                        ServerReply(status, if (status == 409) "{}" else saveJson(8, played))
                    }
                    call.path == "/api/saves" ->
                        ServerReply(
                            200,
                            versions.joinToString(",", "[", "]") { (id, bytes) -> saveJson(id, bytes) },
                        )
                    call.path.endsWith("/downloaded") -> {
                        taken += call.path.split('/')[3].toLong()
                        ServerReply(200, "{}")
                    }
                    else -> ServerReply(404, "{}")
                }.right()
            }

        fun saveJson(id: Long, bytes: ByteArray) =
            """{"id":$id,"rom_id":1,"file_name":"$save","updated_at":"2026-12-02T10:00:0$id","content_hash":"${md5(
                bytes,
            )}","emulator":"EX+"}"""

        /** The versions' contents as the server serves them: [content] in place of each. */
        fun files(content: ByteArray = theirs) = FakeTransferHttp(
            versions.associate { (id, _) ->
                address.url("/api/saves/$id/content", Romm.saveContent(id, paired.device).query) to
                    content
            },
        )
    }

    /** A device whose game is chosen, not started, that last agreed with the server on version [agreed], [agreedOn] its save then. */
    private fun sync(
        folder: FakeGameFolder,
        server: Server,
        files: FakeTransferHttp = server.files(),
        agreed: Long = 5,
        agreedOn: ByteArray = mine,
    ): SaveSync {
        File(temp.root, "remote").mkdirs()
        File(temp.root, "remote/saves.json").writeText("""{"1/${Romm.SLOT}":{"version":$agreed,"hash":"${md5(agreedOn)}"}}""")
        return SaveSync(temp.root, { table }, folder, server.http, files, { Some(paired) }, { 1L }).also { it.open(target) }
    }

    /** A folder of the player's, named as the device's storage provider names its documents: a file renamed is another. */
    private fun playerFolder(vararg files: Pair<String, ByteArray>) = FakeGameFolder(mapOf(*files), byName = true)

    private fun backups() = File(temp.root, "remote/save-backups/1").listFiles().orEmpty().map { it.readText() }

    private fun FakeGameFolder.text(name: String) = files.getValue(name).decodeToString()

    @Test
    fun `INV-01 a save taken from the server replaces the player's only once it is kept aside, nothing of Cartouche's left`() =
        runBlocking<Unit> {
            val folder = playerFolder(game to "rom".encodeToByteArray(), save to mine)
            val server = Server(listOf(7L to theirs))
            sync(folder, server).sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
            folder.files.keys shouldBe setOf(game, save)
            folder.text(save) shouldBe "their save"
            folder.text(game) shouldBe "rom"
            backups() shouldBe listOf("my save")
            server.taken shouldBe listOf(7L)
        }

    @Test
    fun `INV-01 a save the emulator wrote while the server's downloaded is never written over`() = runBlocking<Unit> {
        val folder = playerFolder(save to mine)
        val server = Server(listOf(7L to theirs))
        val files = server.files()
        files.reading = {
            folder.remove(save)
            folder.add(save, played)
        }
        sync(folder, server, files).sync(target).shouldBeLeft(SaveFailure.ChangedMeanwhile)
        folder.files.keys shouldBe setOf(save)
        folder.text(save) shouldBe "played here"
    }

    @Test
    fun `INV-01 once the game started, a newer version waits for the game to be chosen again`() = runBlocking<Unit> {
        val folder = playerFolder(save to mine)
        val server = Server(listOf(7L to theirs))
        val files = server.files()
        val sync = sync(folder, server, files)
        sync.close()
        sync.sync(target).shouldBeLeft(SaveFailure.Playing)
        folder.text(save) shouldBe "my save"
        files.reads shouldBe emptyList()
        sync.open(target)
        sync.sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
    }

    /** [folder] whose save's next [times] writes fail halfway. */
    private fun failing(folder: FakeGameFolder, times: Int) {
        var left = times
        folder.breaking = { name -> name == save && left-- > 0 }
    }

    @Test
    fun `INV-01 a save whose rewrite fails is written again, else put back as it was, never left cut`() = runBlocking<Unit> {
        val once = playerFolder(save to mine)
        failing(once, 1)
        sync(once, Server(listOf(7L to theirs))).sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
        once.files.keys shouldBe setOf(save)
        once.text(save) shouldBe "their save"
        val twice = playerFolder(save to mine)
        failing(twice, 2)
        sync(twice, Server(listOf(7L to theirs))).sync(target).shouldBeLeft().shouldBeInstanceOf<SaveFailure.Files>()
        twice.files.keys shouldBe setOf(save)
        twice.text(save) shouldBe "my save"
    }

    @Test
    fun `a game with no save here gets the server's, under its own name`() = runBlocking<Unit> {
        val folder = playerFolder(game to "rom".encodeToByteArray())
        sync(folder, Server(listOf(7L to theirs))).sync(target).shouldBeRight() shouldBe SaveOutcome.Taken
        folder.files.keys shouldBe setOf(game, save)
        folder.text(save) shouldBe "their save"
    }

    @Test
    fun `INV-01 a version that does not arrive as the server described it writes nothing`() = runBlocking<Unit> {
        val folder = playerFolder(save to mine)
        val server = Server(listOf(7L to theirs))
        sync(folder, server, server.files("not theirs".encodeToByteArray())).sync(target).shouldBeLeft(SaveFailure.Damaged)
        folder.files.keys shouldBe setOf(save)
        folder.text(save) shouldBe "my save"
        backups() shouldBe emptyList()
    }

    /** A folder whose save was cut while [whole] replaced it: the app killed then, the version checked whole beside it. */
    private fun cut(whole: ByteArray, now: ByteArray, marked: Boolean): FakeGameFolder {
        val replacing = "$save.${md5(whole)}.cartouche-replacing"
        File(temp.root, "remote").mkdirs()
        if (marked) File(temp.root, "remote/save-replacing.json").writeText("""["content://folder/${replacing.lowercase()}"]""")
        return playerFolder(save to now, replacing to whole, "$save.${md5(mine)}.cartouche-writing" to mine.copyOf(2))
    }

    @Test
    fun `INV-01 a replacement cut short is finished at the next sync, a version not yet checked thrown away`() = runBlocking<Unit> {
        val folder = cut(theirs, theirs.copyOf(3), marked = true)
        sync(folder, Server(listOf(7L to theirs)), agreed = 7, agreedOn = theirs).sync(target).shouldBeRight() shouldBe SaveOutcome.Agreed
        folder.files.keys shouldBe setOf(save)
        folder.text(save) shouldBe "their save"
        backups() shouldBe listOf("the")
    }

    @Test
    fun `INV-01 a replacement cut short waits while a game may run, and nothing is sent meanwhile`() = runBlocking<Unit> {
        val folder = cut(theirs, theirs.copyOf(3), marked = true)
        val server = Server(listOf(7L to theirs))
        val sync = sync(folder, server, agreed = 7, agreedOn = theirs)
        sync.close()
        sync.sync(target).shouldBeLeft(SaveFailure.Playing)
        folder.files.keys.size shouldBe 3
        server.sent shouldBe emptyList()
    }

    @Test
    fun `INV-01 a version left beside a save once it replaced it never writes over the player's newer save`() = runBlocking<Unit> {
        // The save was rewritten whole, then the version beside it could not be deleted; the player played since.
        val folder = cut(theirs, played, marked = false)
        sync(folder, Server(listOf(7L to theirs)), agreed = 7, agreedOn = theirs).sync(target).shouldBeRight() shouldBe SaveOutcome.Sent
        folder.files.keys shouldBe setOf(save)
        folder.text(save) shouldBe "played here"
    }

    @Test
    fun `a save refused because another device took the agreed version is sent again, never over a version unseen`() = runBlocking<Unit> {
        val folder = playerFolder(save to played)
        val server = Server(listOf(5L to mine), mutableListOf(409, 200))
        sync(folder, server).sync(target).shouldBeRight() shouldBe SaveOutcome.Sent
        server.taken shouldBe listOf(5L)
        server.sent.map { it.query.toMap()["overwrite"] } shouldBe listOf("false", "false")
    }

    @Test
    fun `a save refused because another device wrote the slot meanwhile is decided again, both kept`() = runBlocking<Unit> {
        val folder = playerFolder(save to played)
        val server = Server(listOf(5L to mine), mutableListOf(409, 200))
        // The other device's version lands between this device's reading of the slot and its sending.
        server.sending = {
            server.versions = listOf(5L to mine, 9L to theirs)
            server.sending = {}
        }
        sync(folder, server).sync(target).shouldBeRight().shouldBeInstanceOf<SaveOutcome.BothKept>().theirs.id shouldBe 9L
        server.taken shouldBe emptyList()
        server.sent.map { it.query.toMap()["overwrite"] } shouldBe listOf("false", "true")
        folder.text(save) shouldBe "played here"
    }

    @Test
    fun `nothing is exchanged with a RomM too old to keep saves by device`() = runBlocking<Unit> {
        val server = Server(listOf(5L to mine), version = "5.3.1")
        sync(playerFolder(save to played), server).sync(target).shouldBeLeft(SaveFailure.TooOld)
        server.sent shouldBe emptyList()
    }
}
