// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.FilePath
import app.cartouche.core.art.LabelCut
import app.cartouche.core.art.cartridge
import app.cartouche.core.art.crop
import app.cartouche.core.art.web
import app.cartouche.core.files.FileFacts
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.FolderWalk
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LibraryError
import app.cartouche.core.library.ListedFile
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.mediumId
import app.cartouche.wire.storage.FileStamp
import app.cartouche.wire.storage.KnownFacts
import arrow.core.Either
import arrow.core.None
import arrow.core.Some
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.awt.Color
import java.awt.image.BufferedImage
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import javax.imageio.ImageIO

public class DesktopStorageTest {
    @Test
    public fun `INV-11 unreadable library is set aside and never overwritten`() {
        val tempDir = Files.createTempDirectory("cartouche-lib-test").toFile()
        try {
            val libFile = File(tempDir, "library.json")
            libFile.writeText("{corrupt json!!!")
            val store = LibraryStore(libFile)
            val loaded = store.load()
            assertTrue(loaded is Either.Left)
            assertTrue((loaded as Either.Left).value is LibraryError.Unreadable)
            assertTrue(store.setAside())
            assertFalse(libFile.exists())
            val backups = tempDir.listFiles { f -> f.name.startsWith("library.json.unreadable-") }.orEmpty()
            assertEquals(1, backups.size)
            assertEquals("{corrupt json!!!", backups.first().readText())
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `INV-09 symlink loop in scanned folder terminates cleanly`() {
        val tempDir = Files.createTempDirectory("cartouche-sym-test").toFile()
        try {
            val sub = File(tempDir, "sub").apply { mkdirs() }
            File(sub, "Game.gba").writeText("GBA")
            Files.createSymbolicLink(File(sub, "loop").toPath(), tempDir.toPath())
            val walked =
                FolderWalk.files(
                    FolderDepth.SUBFOLDERS,
                    app.cartouche.core.library.DataFolders.NONE,
                    children = DesktopFolders.childrenListing(tempDir),
                )
            assertTrue("Expected walk to terminate, got $walked", walked is Either.Right)
            val files = (walked as Either.Right).value.files
            assertEquals(1, files.size)
            assertEquals("Game.gba", files.first().name.value)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `INV-13 removeGames deletes art and variant files`() {
        val tempDir = Files.createTempDirectory("cartouche-art-test").toFile()
        try {
            val artStore = DesktopArtStore(tempDir)
            val gid = GameId("gba/content://local/roms/Advance Wars (USA).gba")
            val main = artStore.fileFor(gid, own = false)
            val own = artStore.fileFor(gid, own = true)
            val variant = artStore.variantFile(gid, "USA", "launchbox")
            assertEquals(tempDir, main.parentFile)
            assertEquals(File(tempDir, "variants"), variant.parentFile)
            artStore.write(main, byteArrayOf(1, 2, 3))
            artStore.write(own, byteArrayOf(4, 5, 6))
            artStore.write(variant, byteArrayOf(7, 8, 9))
            assertTrue(main.isFile && own.isFile && variant.isFile)
            artStore.removeGames(listOf(gid))
            assertFalse(main.exists())
            assertFalse(own.exists())
            assertFalse(variant.exists())
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `DesktopArtService renders PNG cartridge scans into cropped JPEG labels`() {
        // 1000x574 GBA cartridge scan padded by 20px transparent border on all sides: red shell, green inner label
        val canvas = BufferedImage(1040, 614, BufferedImage.TYPE_INT_ARGB)
        val g = canvas.createGraphics()
        try {
            g.color = Color.RED
            g.fillRect(20, 20, 1000, 574)
            g.color = Color.GREEN
            g.fillRect(20 + 147, 20 + 125, 706, 361)
        } finally {
            g.dispose()
        }
        val pngBytes =
            ByteArrayOutputStream().use { out ->
                assertTrue(ImageIO.write(canvas, "png", out))
                out.toByteArray()
            }
        val cut = LabelCut(cartridge("gba_cart", 1.74, crop(0.147, 0.218, 0.706, 0.628)), mediumId("gba_cart"))
        val candidate = web("https://example.test/advance_wars.png", "North America")
        val rendered = DesktopArtService.renderLabel(pngBytes, candidate, cut)
        assertTrue("Expected Some(jpeg), got $rendered", rendered is Some)
        val jpeg = (rendered as Some).value
        assertEquals(0xFF.toByte(), jpeg[0])
        assertEquals(0xD8.toByte(), jpeg[1])
        assertEquals(0xFF.toByte(), jpeg[2])
        val decoded = ImageIO.read(ByteArrayInputStream(jpeg))
        assertNotNull(decoded)
        assertEquals(706, decoded.width)
        assertEquals(360, decoded.height)
        val center = Color(decoded.getRGB(decoded.width / 2, decoded.height / 2))
        assertTrue("Expected green cropped label, got $center", center.green > 200 && center.red < 50 && center.blue < 50)
        assertEquals(None, DesktopArtService.renderLabel("not an image".encodeToByteArray(), candidate, cut))
    }

    @Test
    public fun `DesktopFolders computes real CRC32 and FactsStore persists it`() {
        val tempDir = Files.createTempDirectory("cartouche-facts-test").toFile()
        try {
            val rom = File(tempDir, "Super Mario.gba").apply { writeBytes(ByteArray(512) { it.toByte() }) }
            val uri = ContentUri.parse("content://local${rom.absolutePath}").getOrNull()!!
            val listed = ListedFile(FileName(rom.name), uri, Some(FilePath(rom.absolutePath)), Some(rom.length()))
            val folders = DesktopFolders()
            val facts = folders.facts(PlatformId("gba"), listed)
            assertTrue(facts is Either.Right)
            val fileFacts = (facts as Either.Right).value
            assertTrue(fileFacts is FileFacts.Print)

            val factsStore = FactsStore(File(tempDir, "facts"))
            val stamp = FileStamp(Some(rom.length()), Some(rom.lastModified()))
            factsStore.save(PlatformId("gba"), mapOf(uri to KnownFacts(stamp, fileFacts)))
            val reloaded = FactsStore(File(tempDir, "facts")).load(PlatformId("gba"))
            assertEquals(fileFacts, reloaded[uri]?.facts)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `LinuxBattery returns None when no battery exists and reads BAT0 when present`() {
        val tempDir = Files.createTempDirectory("cartouche-bat-test").toFile()
        try {
            val emptyDir = File(tempDir, "empty").apply { mkdirs() }
            val pc = LinuxBattery.read(emptyDir)
            assertEquals(None, pc.levelPercent)
            assertFalse(pc.plugged)
            assertTrue(pc.noBattery)

            val handheldDir = File(tempDir, "handheld")
            val bat0 = File(handheldDir, "BAT0").apply { mkdirs() }
            File(bat0, "type").writeText("Battery\n")
            File(bat0, "present").writeText("1\n")
            File(bat0, "capacity").writeText("78\n")
            File(bat0, "status").writeText("Charging\n")
            val handheld = LinuxBattery.read(handheldDir)
            assertEquals(Some(78), handheld.levelPercent)
            assertTrue(handheld.plugged)
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
