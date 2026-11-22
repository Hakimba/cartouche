// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.library.Arriving
import app.cartouche.core.platforms.PlatformId
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.assertions.arrow.core.shouldBeSome
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.bind
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.long
import io.kotest.property.arbitrary.string
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class TransferTest {
    private val key = ServerKey(PlatformId("psx"), 1)

    private data class Asked(val have: Long, val size: Long, val status: Int, val range: Option<String>)

    /** Answers to a request for the rest of a file, the exact rest among them, and ranges off by one. */
    private val answers =
        Arb
            .bind(Arb.long(1L..10_000L), Arb.long(0L..10_000L), Arb.element(200, 206, 206, 206, 416, 404, 500)) { size, start, status ->
                Triple(size, minOf(start, size), status)
            }.let { base ->
                Arb.bind(base, Arb.element(-1L, 0L, 0L, 1L), Arb.element(-1L, 0L, 0L, 1L)) { (size, have, status), shift, end ->
                    val range = "bytes ${have + shift}-${size - 1 + end}/$size"
                    Asked(have, size, status, if (status == 206) Some(range) else None)
                }
            }

    @Test
    fun `bytes are added to a file only when the answer is exactly its rest, and a whole file replaces it`(): Unit = runBlocking {
        checkAll(answers) { (have, size, status, range) ->
            Resume.take(have, size, status, range).onRight { take ->
                when (take) {
                    is Take.From ->
                        (
                            take.offset == 0L &&
                                status == 200 ||
                                take.offset == have &&
                                range ==
                                Some(
                                    "bytes $have-${size - 1}/$size",
                                )
                        ) shouldBe
                            true
                    Take.Again -> (have > 0) shouldBe true
                }
            }
        }
    }

    @Test
    fun `a file started asks for its rest only, and a server that ignores the range gives the whole file again`() {
        Resume.range(0) shouldBe None
        Resume.range(1_000) shouldBe Some("bytes=1000-")
        Resume.take(1_000, 4_000, 206, Some("bytes 1000-3999/4000")) shouldBeRight Take.From(1_000)
        Resume.take(1_000, 4_000, 200, None) shouldBeRight Take.From(0)
        Resume.take(1_000, 4_000, 206, Some("bytes 0-3999/4000")) shouldBeRight Take.Again
        Resume.take(0, 4_000, 206, Some("bytes 10-3999/4000")) shouldBeLeft TransferFailure.ServerRefused(206)
        Resume.take(1_000, 4_000, 401, None) shouldBeLeft TransferFailure.ServerRefused(401)
        Resume.take(0, 4_000, 410, None) shouldBeLeft TransferFailure.GameGone
    }

    @Test
    fun `a file arrived is kept only with its listed size and MD5, and a game too large for the room left is refused`() {
        val md5 = Md5.parse("D41D8CD98F00B204E9800998ECF8427E")
        val file = RemoteFile(FileName("Game.iso"), 0, md5, "http://server/0")
        Resume.checked(file, 0, md5).shouldBeRight()
        Resume.checked(file, 1, md5) shouldBeLeft TransferFailure.Damaged(file.name)
        Resume.checked(file, 0, Md5.parse("0".repeat(32))) shouldBeLeft TransferFailure.Damaged(file.name)
        Resume.checked(file.copy(md5 = None), 0, None).shouldBeRight()
        Resume.room(10, Some(9)) shouldBeLeft TransferFailure.DiskFull(10)
        Resume.room(10, Some(10)).shouldBeRight()
        Resume.room(10, None).shouldBeRight()
    }

    @Test
    fun `a server's file name is written only as a plain name next to the games, never a path, a hidden or an arriving file`(): Unit =
        runBlocking {
            val tricky =
                Arb.choice(
                    Arb.string(0..12),
                    Arb.element("../x", "a/b", "..", ".", ".hidden", "C:x", "a\\b", "x.ready", "x. ", "x\u0000"),
                )
            checkAll(tricky) { raw ->
                Arriving.safeName(raw).onSome { name ->
                    name.value shouldBe raw
                    listOf("/", "\\", ":", "\u0000").none { it in raw } shouldBe true
                    name.isHidden shouldBe false
                    Arriving.isArriving(name) shouldBe false
                }
            }
            Arriving.safeName("Game (Disc 1).chd") shouldBe Some(FileName("Game (Disc 1).chd"))
        }

    @Test
    fun `a game is downloaded only when every one of its files has a name of its own`() {
        fun file(name: String) = RemoteFile(FileName(name), 1, None, "http://server/$name")
        GameDownload.of(key, "Game", listOf(file("Game.cue"), file("Game (Track 1).bin"))).shouldBeRight()
        listOf(emptyList(), listOf(file("../Game.cue")), listOf(file("Game.cue"), file("GAME.CUE"))).forEach {
            GameDownload.of(key, "Game", it) shouldBeLeft TransferFailure.UnusableListing
        }
    }

    @Test
    fun `the downloads kept read back as they were`() {
        val download =
            GameDownload
                .of(
                    key,
                    "Game",
                    listOf(RemoteFile(FileName("Game.iso"), 4, Md5.parse("a".repeat(32)), "http://s/1")),
                ).shouldBeRight()
        val folder = ContentUri.parse("content://p/tree/root").shouldBeSome()
        val book =
            TransferBook.of(
                Downloads().ask(key).ask(key.copy(id = 2)).failed(key, TransferFailure.NameTaken(FileName("Game.iso"))),
                listOf(
                    Arrival(
                        key,
                        folder,
                        Some(download),
                        listOf(LandedFile(FileName("Game.iso"), folder, Stage.CHECKED, Some("\"e\""))),
                        byItself = true,
                    ),
                ),
                emptyList(),
                Some("device-a"),
                mapOf(key.copy(id = 3) to setOf(FileName("Other (Disc 1).cue"), FileName("Other (Disc 1).bin"))),
            )
        TransferBookFormat.decode(TransferBookFormat.encode(book)) shouldBeRight book
    }
}
