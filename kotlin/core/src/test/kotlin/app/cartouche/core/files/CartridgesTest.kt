// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.files

import app.cartouche.core.FileName
import app.cartouche.core.platforms.PlatformId
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.boolean
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.map
import io.kotest.property.arbitrary.string
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class CartridgesTest {
    private val ines = "NES\u001A".toByteArray(Charsets.ISO_8859_1) + ByteArray(12) { (it + 1).toByte() }

    @Test
    fun `a NES ROM's print leaves its iNES header out, and a ROM without one is counted whole`() = runBlocking<Unit> {
        checkAll(bytes(16..4096), Arb.boolean()) { rom, headed ->
            facts("nes", "game.nes", if (headed) ines + rom else rom) shouldBe FileFacts.Print(crc32(rom))
        }
    }

    @Test
    fun `a Super Nintendo ROM's print leaves a copier header out, told by the size`() = runBlocking<Unit> {
        checkAll(bytes(1024..4096).map { it.copyOf(it.size / 1024 * 1024) }, Arb.boolean()) { rom, headed ->
            facts("snes", "game.sfc", if (headed) ByteArray(512) { 0x55 } + rom else rom) shouldBe FileFacts.Print(crc32(rom))
        }
    }

    @Test
    fun `a Nintendo 64 ROM's print is of its big-endian bytes, whatever order and extension the file has`() = runBlocking<Unit> {
        val roms = bytes(12..4096).map { byteArrayOf(0x80.toByte(), 0x37, 0x12, 0x40) + it.copyOf(it.size / 4 * 4) }
        checkAll(roms, Arb.element("z64", "v64", "n64")) { rom, extension ->
            val byteSwapped = ByteArray(rom.size) { rom[it xor 1] }
            val wordSwapped = ByteArray(rom.size) { rom[it xor 3] }
            listOf(rom, byteSwapped, wordSwapped).forEach { facts("n64", "game.$extension", it) shouldBe FileFacts.Print(crc32(rom)) }
        }
    }

    @Test
    fun `a Game Boy ROM is counted whole, its shell told by the header's colour flag alone`() = runBlocking<Unit> {
        checkAll(
            bytes(0x144..4096),
            Arb.element("gb" to "gb", "gbc" to "gbc", "gbc" to "gb"),
            Arb.choice(Arb.element(0xC0, 0x80, 0xC1, 0x00, 0xFF), Arb.int(0..255)),
        ) { rom, (platform, extension), flag ->
            val flagged = rom.copyOf().also { it[0x143] = flag.toByte() }
            val shell =
                when (flag) {
                    0xC0 -> Shell.EXCLUSIVE
                    0x80 -> Shell.COMPATIBLE
                    else -> Shell.UNKNOWN
                }
            facts(platform, "game.$extension", flagged) shouldBe FileFacts.Print(crc32(flagged), shell)
        }
        // The same byte of a Game Boy Advance ROM says nothing about a shell.
        checkAll(bytes(0x144..4096)) { rom ->
            facts("gba", "game.gba", rom.copyOf().also { it[0x143] = 0xC0.toByte() }) shouldBe
                FileFacts.Print(crc32(rom.copyOf().also { it[0x143] = 0xC0.toByte() }))
        }
    }

    @Test
    fun `a Mega Drive or Master System ROM is counted whole, whatever its size`() = runBlocking<Unit> {
        checkAll(
            bytes(16..4096),
            Arb.int(0..2),
            Arb.element("genesis" to "md", "genesis" to "gen", "master" to "sms"),
        ) { rom, copierBlocks, (platform, extension) ->
            // A size a copier header would make (512 past a whole kilobyte) is still a ROM counted whole.
            val sized = rom + ByteArray(copierBlocks * 512)
            facts(platform, "game.$extension", sized) shouldBe FileFacts.Print(crc32(sized))
        }
        FileReading.reads(PlatformId("genesis"), FileName("game.smd")) shouldBe false
        FileReading.reads(PlatformId("genesis"), FileName("Track 01.bin")) shouldBe false
    }

    @Test
    fun `a DS ROM gives its header's game code, whatever follows`() = runBlocking<Unit> {
        checkAll(bytes(16..4096), Arb.element("A2DP", "AMCP", "BJBE", "Y2GE")) { rom, code ->
            val headed = rom.copyOf().also { code.toByteArray(Charsets.US_ASCII).copyInto(it, 0x0C) }
            facts("nds", "game.nds", headed) shouldBe FileFacts.Serial(code)
        }
        facts("nds", "game.nds", ByteArray(16)) shouldBe FileFacts.Silent
    }

    @Test
    fun `a Game Boy ROM too short for the colour flag, or zipped, tells no shell`() {
        val short = ByteArray(0x143) { 0xC0.toByte() }
        facts("gbc", "game.gbc", short) shouldBe FileFacts.Print(crc32(short), Shell.UNKNOWN)
        val rom = ByteArray(4096).also { it[0x143] = 0xC0.toByte() }
        facts("gbc", "game.zip", zip("game.gbc" to rom)) shouldBe FileFacts.Print(crc32(rom), Shell.UNKNOWN)
    }

    @Test
    fun `a zip's only entry gives the print the archive records, and several entries give nothing`() = runBlocking<Unit> {
        checkAll(bytes(0..4096), Arb.boolean(), Arb.string(0..3000)) { rom, stored, comment ->
            facts("gba", "game.zip", zip("game.gba" to rom, stored = stored, comment = comment)) shouldBe FileFacts.Print(crc32(rom))
            facts("gba", "game.zip", zip("game.gba" to rom, "notes.txt" to rom)) shouldBe FileFacts.Silent
        }
    }

    @Test
    fun `a zip without a comment is read at its last 22 bytes only`() {
        val rom = ByteArray(100_000) { (it * 7).toByte() }
        val source = InMemoryBytes(zip("game.gba" to rom))
        readable { FileReading.facts(PlatformId("gba"), FileName("game.zip"), source).bind() } shouldBe FileFacts.Print(crc32(rom))
        source.requests.map { it.second } shouldBe listOf(22, 46)
    }

    @Test
    fun `a ROM read in several pieces is counted whole, without its header, in its own byte order`() {
        // Two whole reads and seven bytes: a last read shorter than the others, a last group of each N64 order cut short.
        val rom = byteArrayOf(0x80.toByte(), 0x37, 0x12, 0x40) + ByteArray(2 * CHUNK + 3) { (it * 31 + it / 4099).toByte() }
        val print = FileFacts.Print(crc32(rom))
        // Each pair, then each group of four, written the other way round; a last part too short for one as it is.
        val byteSwapped = rom.copyOf()
        (0 until rom.size - 1 step 2).forEach { at -> (0..1).forEach { byteSwapped[at + it] = rom[at + 1 - it] } }
        val wordSwapped = rom.copyOf()
        (0 until rom.size - 3 step 4).forEach { at -> (0..3).forEach { wordSwapped[at + it] = rom[at + 3 - it] } }
        facts("nes", "game.nes", ines + rom) shouldBe print
        facts("n64", "game.v64", byteSwapped) shouldBe print
        facts("n64", "game.n64", wordSwapped) shouldBe print
        facts("gba", "game.gba", rom) shouldBe print
        facts("gbc", "game.gbc", rom) shouldBe print
        // A Super Nintendo ROM is a whole number of kilobytes, 512 bytes more with a copier's header; any other size is counted whole.
        val snes = rom.copyOf(2 * CHUNK + 1024)
        facts("snes", "game.sfc", ByteArray(512) { 0x55 } + snes) shouldBe FileFacts.Print(crc32(snes))
        facts("snes", "game.smc", rom) shouldBe print
    }

    @Test
    fun `a zip's entry is found past a comment of the longest kind`() {
        val rom = ByteArray(4096) { it.toByte() }
        facts("gba", "game.zip", zip("game.gba" to rom, comment = "c".repeat(65_000))) shouldBe FileFacts.Print(crc32(rom))
    }

    @Test
    fun `a file too short to start with a header, or that is not a zip, gives nothing`() {
        facts("nes", "game.nes", ByteArray(15)) shouldBe FileFacts.Silent
        facts("gba", "game.zip", ByteArray(100)) shouldBe FileFacts.Silent
        facts("gba", "game.zip", ByteArray(0)) shouldBe FileFacts.Silent
    }
}
