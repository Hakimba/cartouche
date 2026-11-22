// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import arrow.core.None
import arrow.core.left
import arrow.core.right
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.string
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

/** Answers shaped as RomM 5.4.1 sends them (fields seen on a lab server; values made up). */
class RommTest {
    @Test
    fun `the platforms keep their slug, never their folder's name, and an item without one is left out`() {
        val platforms =
            Romm
                .platforms(
                    ServerReply(
                        200,
                        """[{"id": 8, "slug": "genesis", "fs_slug": "megadrive", "name": "Sega Mega Drive/Genesis", "display_name": "Mega Drive", "rom_count": 2, "ss_id": 1},
                   {"id": 9, "fs_slug": "ws", "name": "ws", "rom_count": 1}]""",
                    ),
                ).shouldBeRight()
        platforms shouldContainExactly listOf(RommPlatform(8, "genesis", "Mega Drive", 2))
    }

    @Test
    fun `a page keeps only the fields the shelf needs, and leaves out an item missing one`() {
        val page =
            Romm
                .page(
                    ServerReply(
                        200,
                        """{"items": [{"id": 1, "platform_id": 1, "platform_slug": "ngc", "fs_name": "Game (Europe).rvz", "fs_size_bytes": 1024,
                    "updated_at": "2026-11-16T23:44:40+00:00", "crc_hash": "cb99c10c", "has_multiple_files": false, "files": [], "summary": "…"},
                   {"id": 2, "platform_id": 1}],
                   "total": 2, "limit": 200, "offset": 0, "char_index": {}}""",
                    ),
                ).shouldBeRight()
        page.roms shouldContainExactly listOf(RommRom(1, 1, "Game (Europe).rvz", 1024, "2026-11-16T23:44:40+00:00"))
        page.total shouldBe 2
    }

    @Test
    fun `a game's download brings the files at the top of its folder, each asked for by its file id, its title as the shelf shows it`() {
        val address = ServerAddress.parse("https://romm.example.org/sub").shouldBeRight()
        val key = ServerKey(app.cartouche.core.platforms.PlatformId("psx"), 7)
        val md5 = "15364ef5959378ba4d8502bb7f337e47"
        val download =
            Romm
                .download(
                    key,
                    address,
                    ServerReply(
                        200,
                        """{"id": 7, "fs_name": "Game (Europe)", "has_multiple_files": true, "files": [
                   {"id": 11, "rom_id": 7, "file_name": "Game (Europe) (Disc 1).chd", "file_size_bytes": 10, "md5_hash": "${md5.uppercase()}", "is_top_level": true, "category": "game"},
                   {"id": 12, "rom_id": 7, "file_name": "Game (Europe) (Disc 2).chd", "file_size_bytes": 20, "md5_hash": null, "is_top_level": true},
                   {"id": 13, "rom_id": 7, "file_name": "Patch.ips", "file_size_bytes": 3, "is_top_level": false, "category": "patch"}]}""",
                    ).right(),
                ).shouldBeRight()
        download.title shouldBe "Game"
        download.files.map { Triple(it.name.value, it.size, it.md5) } shouldContainExactly
            listOf(Triple("Game (Europe) (Disc 1).chd", 10L, Md5.parse(md5)), Triple("Game (Europe) (Disc 2).chd", 20L, None))
        download.files.first().url shouldBe
            "https://romm.example.org/sub/api/roms/7/content/Game%20%28Europe%29%20%28Disc%201%29.chd?file_ids=11"
        Romm.download(key, address, ServerReply(404, "").right()) shouldBeLeft TransferFailure.GameGone
        Romm.download(key, address, ServerFailure.Unreachable("IOException").left()) shouldBeLeft TransferFailure.NetworkLost
    }

    @Test
    fun `a token no longer taken asks for the pairing again`() {
        Romm.platforms(ServerReply(401, """{"detail": "Not authenticated"}""")).shouldBeLeft() shouldBe ServerFailure.Unpaired
        Romm.identifiers(ServerReply(403, "")).shouldBeLeft() shouldBe ServerFailure.Unpaired
        Romm.identifiers(ServerReply(500, "")).shouldBeLeft() shouldBe ServerFailure.Refused(500)
        Romm.identifiers(ServerReply(200, "<html>")).shouldBeLeft() shouldBe ServerFailure.Unreadable("list")
        Romm.identifiers(ServerReply(200, "{")).shouldBeLeft() shouldBe ServerFailure.Unreadable("JSON")
    }

    @Test
    fun `the heartbeat tells the version and whether the server is still being set up`() {
        Romm.heartbeat(ServerReply(200, """{"SYSTEM": {"VERSION": "5.4.1", "SHOW_SETUP_WIZARD": false}}""")).shouldBeRight() shouldBe
            Heartbeat("5.4.1", settingUp = false)
        Romm.heartbeat(ServerReply(200, """{"status": "ok"}""")).shouldBeLeft() shouldBe ServerFailure.Unreadable("VERSION")
    }

    @Test
    fun `a pairing starts with the code and the page to approve it`() {
        Romm
            .pairingStarted(
                ServerReply(
                    201,
                    """{"device_code": "secret", "user_code": "ABCD1234", "verification_path": "/pair/device",
                    "verification_path_complete": "/pair/device?user_code=ABCD1234", "expires_in": 600, "interval": 5}""",
                ),
            ).shouldBeRight() shouldBe PairingStart(DeviceCode("secret"), "ABCD1234", "/pair/device?user_code=ABCD1234", 600, 5)
    }

    @Test
    fun `a poll's refusal is read in either shape RomM writes it`() {
        Romm.pollAnswer(ServerReply(400, """{"detail": "authorization_pending"}""")) shouldBe PollAnswer.Pending
        Romm.pollAnswer(ServerReply(400, """{"detail": {"error": "slow_down"}}""")) shouldBe PollAnswer.SlowDown
        Romm.pollAnswer(ServerReply(400, """{"detail": "expired_token"}""")) shouldBe PollAnswer.Expired
        Romm.pollAnswer(ServerReply(400, """{"detail": "access_denied"}""")) shouldBe PollAnswer.Denied
        Romm.pollAnswer(ServerReply(502, "Bad gateway")) shouldBe PollAnswer.Unknown(502)
        Romm.pollAnswer(
            ServerReply(200, """{"access_token": "t", "device_id": "d", "scopes": ["roms.read", "platforms.read"], "expires_at": null}"""),
        ) shouldBe PollAnswer.Granted(Token("t"), "d", Grants(setOf("roms.read", "platforms.read")))
    }

    @Test
    fun `no answer, whatever its status and body, makes a reader fail`(): Unit = runBlocking {
        val bodies = Arb.element("", "null", "[]", "{}", "[1, \"x\", {}]", """{"items": 3}""", """{"detail": []}""", """{"SYSTEM": 1}""")
        checkAll(Arb.int(100..599), bodies, Arb.string(0..30)) { status, body, noise ->
            listOf(body, noise).forEach { text ->
                val reply = ServerReply(status, text)
                Romm.heartbeat(reply)
                Romm.platforms(reply)
                Romm.page(reply)
                Romm.identifiers(reply)
                Romm.pairingStarted(reply)
                Romm.pollAnswer(reply)
            }
        }
    }

    @Test
    fun `INV-19 the token and the device code never show in a trace`() {
        "${Token(
            "secret",
        )} ${DeviceCode("secret")} ${PollAnswer.Granted(Token("secret"), "d", Grants(emptySet()))}".contains("secret") shouldBe
            false
    }
}
