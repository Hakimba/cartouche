// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.platforms.PlatformId
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Sent
import arrow.core.Either
import arrow.core.Some
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.awt.Color
import java.awt.image.BufferedImage
import java.io.BufferedReader
import java.io.File
import java.io.PipedReader
import java.io.PipedWriter
import java.io.PrintWriter
import java.nio.file.Files
import java.util.concurrent.TimeUnit
import javax.imageio.ImageIO
import kotlin.concurrent.thread

public class CompanionAppTest {
    private val json = Json { ignoreUnknownKeys = true }

    private fun appDataDir(): File = File(System.getProperty("cartouche.data") ?: "../app/data")

    @Test
    public fun `sealed request decoding rejects unknown methods, wrong types, and invalid enums`() {
        assertTrue(CompanionApp.decodeSync("noSuchMethod", JsonArray(emptyList())) is Either.Left)
        assertTrue(CompanionApp.decodeAsync("noSuchMethod", JsonArray(emptyList())) is Either.Left)
        // Wrong type: number passed where String is expected
        assertTrue(CompanionApp.decodeSync("installedPlayers", JsonArray(listOf(JsonPrimitive(42)))) is Either.Left)
        // Wrong type: string passed where Int position is expected
        assertTrue(
            CompanionApp.decodeSync(
                "titleMarks",
                JsonArray(listOf(JsonPrimitive("gba"), JsonPrimitive("notAnInt"), JsonPrimitive("mario"))),
            ) is Either.Left,
        )
        // Invalid enum value in SetupArg
        val badSetup = JsonObject(mapOf("disc_grouping" to JsonPrimitive("bogus")))
        assertTrue(
            CompanionApp.decodeAsync("setUpPlatform", JsonArray(listOf(JsonPrimitive("gba"), badSetup))) is Either.Left,
        )
        // Valid request decodes cleanly
        val ok =
            CompanionApp.decodeAsync(
                "keepOwnLabel",
                JsonArray(
                    listOf(
                        JsonPrimitive("gba/1"),
                        JsonPrimitive(2.0),
                        JsonPrimitive(0.75),
                        JsonPrimitive(0.25),
                        JsonPrimitive(1.0),
                    ),
                ),
            )
        assertTrue("Expected Right, got $ok", ok is Either.Right)
        val keep = (ok as Either.Right).value as AsyncRequest.KeepOwnLabel
        assertEquals("gba/1", keep.gameId)
        assertEquals(2.0, keep.zoom, 1e-6)
        assertEquals(0.75, keep.x, 1e-6)
        assertEquals(0.25, keep.y, 1e-6)
        assertEquals(1.0, keep.proportion, 1e-6)
    }

    @Test
    public fun `companion app handles browse via Finders, keepOwnLabel crop and persistence, padMapping, and errors`() {
        val tempDir = Files.createTempDirectory("cartouche-companion-test").toFile()
        val romsDir = File(tempDir, "roms/gba").apply { mkdirs() }
        File(romsDir, "Alpha Quest (USA).gba").writeBytes(ByteArray(256 * 1024))
        File(romsDir, "Zeta Racing (Europe).gba").writeBytes(ByteArray(256 * 1024))

        // Build a 200x200 4-quadrant test image: top-left RED, bottom-right BLUE
        val imgFile = File(tempDir, "quadrants.png")
        val srcImg = BufferedImage(200, 200, BufferedImage.TYPE_INT_RGB)
        val g = srcImg.createGraphics()
        try {
            g.color = Color.RED
            g.fillRect(0, 0, 100, 100)
            g.color = Color.GREEN
            g.fillRect(100, 0, 100, 100)
            g.color = Color.YELLOW
            g.fillRect(0, 100, 100, 100)
            g.color = Color.BLUE
            g.fillRect(100, 100, 100, 100)
        } finally {
            g.dispose()
        }
        ImageIO.write(srcImg, "png", imgFile)

        val inPipeW = PipedWriter()
        val inPipeR = PipedReader(inPipeW)
        val outPipeW = PipedWriter()
        val outPipeR = PipedReader(outPipeW)

        val dataDir = File(tempDir, "data").apply { mkdirs() }
        val fakePicker =
            object : FilePicker {
                override fun pickFolder(players: LinuxPlayers, title: String): Either<Failed, Sent.Folder> =
                    Either.Right(Sent.Folder(romsDir.absolutePath, romsDir.name, Some(romsDir.absolutePath)))

                override fun pickImage(players: LinuxPlayers, title: String): Either<Failed, String> = Either.Right(imgFile.absolutePath)
            }
        val app = CompanionApp(dataDir, appDataDir(), PrintWriter(outPipeW, true), fakePicker)
        val runner = thread(start = true) { app.run(BufferedReader(inPipeR)) }
        val toApp = PrintWriter(inPipeW, true)
        val fromApp = BufferedReader(outPipeR)

        fun sendSync(id: Int, method: String, argsJson: String = "[]"): JsonObject {
            toApp.println("""{"sync_id":$id,"method":"$method","args":$argsJson}""")
            val line = fromApp.readLine()
            assertNotNull("Expected sync reply for $method", line)
            return json.parseToJsonElement(line).jsonObject
        }

        fun sendAsync(reqId: Int, method: String, argsJson: String = "[]"): JsonObject {
            toApp.println("""{"request_id":$reqId,"method":"$method","args":$argsJson}""")
            while (true) {
                val line = fromApp.readLine()
                assertNotNull("Expected async answer for $method", line)
                val pkt = json.parseToJsonElement(line).jsonObject
                if (pkt["signal"]?.jsonPrimitive?.content == "answered") {
                    val payload = json.parseToJsonElement(pkt["payload"]!!.jsonPrimitive.content).jsonObject
                    if (payload["request_id"]?.jsonPrimitive?.content?.toInt() == reqId) {
                        return payload
                    }
                }
            }
        }

        try {
            // 1. padMapping returns empty string (not quoted "\"\"")
            val pad = sendSync(1, "padMapping", """["03000000"]""")
            assertEquals("", pad["result"]?.jsonPrimitive?.content)

            // 2. Unknown sync method returns explicit error (never silent "{}")
            val unknown = sendSync(2, "doesNotExist", "[]")
            assertNotNull(unknown["error"])

            // 3. Load catalog, set up GBA, and scan ROMs
            val cat = sendSync(3, "loadCatalogFromDisk", """[["gba","gb"],[]]""")
            assertNotNull(cat["result"])

            val setup =
                sendAsync(
                    10,
                    "setUpPlatform",
                    """["gba",{"disc_grouping":"grouped","folder_depth":"top_level","folder_uri":"${romsDir.absolutePath}"}]""",
                )
            assertTrue(setup["ok"]!!.jsonPrimitive.boolean)

            val scan = sendAsync(11, "scanPlatform", """["gba"]""")
            assertTrue(scan["ok"]!!.jsonPrimitive.boolean)
            val games = scan["library"]!!.jsonObject["games"]!!.jsonArray
            assertEquals(2, games.size)
            val gameId = games[0].jsonObject["id"]!!.jsonPrimitive.content

            // 4. browse uses real Finders (populates groups and letter-ribbon keys!)
            val browseReply = sendSync(4, "browse", """["gba","title",""]""")
            val browse = json.parseToJsonElement(browseReply["result"]!!.jsonPrimitive.content).jsonObject
            assertEquals(2, browse["count"]!!.jsonPrimitive.content.toInt())
            assertTrue("Expected ribbon keys from Finders", browse["keys"]!!.jsonObject.isNotEmpty())
            assertTrue("Expected groups from Finders", browse["groups"]!!.jsonArray.isNotEmpty())

            // 5. pickLabelPicture + keepOwnLabel crops bottom-right BLUE quadrant and persists label_own
            val picked = sendAsync(12, "pickLabelPicture")
            assertTrue(picked["ok"]!!.jsonPrimitive.boolean)
            assertEquals(200, picked["width"]!!.jsonPrimitive.content.toInt())
            assertEquals(200, picked["height"]!!.jsonPrimitive.content.toInt())

            val kept = sendAsync(13, "keepOwnLabel", """["$gameId",2.0,0.75,0.75,1.0]""")
            assertTrue("keepOwnLabel failed: $kept", kept["ok"]!!.jsonPrimitive.boolean)
            val artPath = kept["art"]!!.jsonObject["path"]!!.jsonPrimitive.content
            val cropped = ImageIO.read(File(artPath))
            assertNotNull(cropped)
            assertEquals(1024, cropped.width)
            assertEquals(1024, cropped.height)
            // Center pixel of cropped bottom-right quadrant must be strongly blue (JPEG-compressed)
            val center = Color(cropped.getRGB(512, 512))
            assertTrue("Expected blue cropped quadrant, got $center", center.blue > 200 && center.red < 50 && center.green < 50)

            // Verify label_own persisted in library
            val currentLib = sendAsync(14, "currentLibrary")
            val reloadedGame =
                currentLib["library"]!!
                    .jsonObject["games"]!!
                    .jsonArray
                    .first { it.jsonObject["id"]!!.jsonPrimitive.content == gameId }
                    .jsonObject
            assertTrue("Expected label_own=true persisted", reloadedGame["label_own"]?.jsonPrimitive?.boolean == true)

            // 6. checkLaunch rejects out-of-range disc via LibraryService.launchChoice
            val badDisc = sendAsync(15, "checkLaunch", """[{"game_id":"$gameId","disc":9}]""")
            assertFalse(badDisc["ok"]!!.jsonPrimitive.boolean)
            assertEquals("invalid_request", badDisc["code"]!!.jsonPrimitive.content)

            // 7. useDemoLibrary builds valid shelves for demo games without crashing
            val demo = sendAsync(16, "useDemoLibrary", """[6,"gba"]""")
            assertTrue("useDemoLibrary failed: $demo", demo["ok"]!!.jsonPrimitive.boolean)
            assertEquals(6, demo["library"]!!.jsonObject["games"]!!.jsonArray.size)
            assertFalse(demo["library"]!!.jsonObject["shelves"]!!.jsonArray.isEmpty())
        } finally {
            toApp.close()
            runner.join(5000)
            fromApp.close()
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `DesktopLibrary loads prints table from data prints folder`() {
        val tempDir = Files.createTempDirectory("cartouche-prints-test").toFile()
        try {
            val lib = DesktopLibrary(tempDir, appDataDir())
            val loaded = lib.loadCatalogFromDisk(setOf(PlatformId("gba")), app.cartouche.core.library.Coming.NONE)
            assertTrue(loaded is Either.Right)
            val gba = lib.findPlatform(PlatformId("gba")).getOrNull()!!
            val titles = lib.titlesFor(gba)
            assertTrue("Expected non-empty GBA title+print index", titles.size > 0)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `LinuxPicker falls back on unavailable portal and stops immediately on user cancel`() {
        var fallbackCalled = false
        val picked =
            LinuxPicker.runChain(
                listOf(
                    { PickerOutcome.Unavailable("portal failed: response 2") },
                    {
                        fallbackCalled = true
                        PickerOutcome.Picked("/roms/gba")
                    },
                ),
            )
        assertTrue(fallbackCalled)
        assertEquals(Either.Right("/roms/gba"), picked)

        var afterCancelCalled = false
        val cancelled =
            LinuxPicker.runChain(
                listOf(
                    { PickerOutcome.Cancelled },
                    {
                        afterCancelCalled = true
                        PickerOutcome.Picked("/should/not/run")
                    },
                ),
            )
        assertFalse(afterCancelCalled)
        assertTrue(cancelled is Either.Left)
        assertEquals(Code.CANCELLED, (cancelled as Either.Left).value.code)
    }

    @Test
    public fun `startEmulator isolates stdin, stdout, and stderr from the IPC pipes`() {
        val tempDir = Files.createTempDirectory("cartouche-emulator-io-test").toFile()
        try {
            val report = File(tempDir, "fds.txt")
            val script =
                """
                set -eu
                if [ -d "/proc/${'$'}${'$'}/fd" ]; then
                    fd0=${'$'}(readlink "/proc/${'$'}${'$'}/fd/0")
                    fd1=${'$'}(readlink "/proc/${'$'}${'$'}/fd/1")
                    fd2=${'$'}(readlink "/proc/${'$'}${'$'}/fd/2")
                else
                    fd0=no-proc
                    fd1=no-proc
                    fd2=no-proc
                fi
                stdin_data=${'$'}(cat)
                printf '%s\n%s\n%s\nstdin_len=%d\n' "${'$'}fd0" "${'$'}fd1" "${'$'}fd2" "${'$'}{#stdin_data}" > "${report.absolutePath}"
                i=0
                while [ "${'$'}i" -lt 2000 ]; do
                    printf '{"sync_id":1,"result":"LEAKED_STDOUT_%04d"}\n' "${'$'}i"
                    printf 'LEAKED_STDERR_%04d\n' "${'$'}i" >&2
                    i=${'$'}((i + 1))
                done
                """.trimIndent()
            val proc = CompanionApp.startEmulator(listOf("/bin/sh", "-c", script))
            assertEquals(-1, proc.inputStream.read())
            assertEquals(-1, proc.errorStream.read())
            assertTrue("Emulator process did not exit cleanly", proc.waitFor(10, TimeUnit.SECONDS))
            assertEquals(0, proc.exitValue())
            val lines = report.readLines()
            val expectedFds =
                if (File("/proc/self/fd").isDirectory) {
                    listOf("/dev/null", "/dev/null", "/dev/null")
                } else {
                    listOf("no-proc", "no-proc", "no-proc")
                }
            assertEquals(expectedFds + "stdin_len=0", lines)
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
