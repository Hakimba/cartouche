// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.FileName
import app.cartouche.core.FilePath
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlayerId
import app.cartouche.wire.Code
import arrow.core.Either
import arrow.core.None
import arrow.core.Some
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

public class LinuxPlayersTest {
    private val dataDir: File = File(System.getProperty("cartouche.data") ?: "../app/data")

    private fun loadCatalog(): Catalog {
        val defs =
            File(dataDir, "platforms/daijishou")
                .listFiles { f -> f.extension == "json" }
                .orEmpty()
                .map { DefinitionSource(it.name, it.readText()) }
        val own =
            File(dataDir, "platforms/cartouche")
                .listFiles { f -> f.extension == "json" }
                .orEmpty()
                .map { DefinitionSource(it.name, it.readText()) }
        val profiles = File(dataDir, "platforms/profiles.json").readText()
        return Catalog.parse(defs + own, DefinitionSource("profiles.json", profiles))
    }

    @Test
    public fun `INV-14 bundled linux_players json parses without rejection`() {
        val file = File(dataDir, "platforms/linux_players.json")
        val parsed = LinuxPlayers.parse(file.readText())
        assertTrue("Expected linux_players.json to parse: $parsed", parsed is Either.Right)
        val defs = (parsed as Either.Right).value
        assertTrue(defs.isNotEmpty())
        assertTrue(defs.any { it.platformId == "ps2" && "-batch" in it.args && "-fullscreen" in it.args })
        assertTrue(defs.any { it.platformId == "gc" && "-b" in it.args && "-e" in it.args })
    }

    @Test
    public fun `INV-02 INV-05 checkLaunch resolves exact argv without launching and keeps special filename characters`() {
        val catalog = loadCatalog()
        val tempDir = Files.createTempDirectory("cartouche-players-test").toFile()
        try {
            val binDir = File(tempDir, "bin").apply { mkdirs() }
            val dolphin =
                File(binDir, "dolphin-emu").apply {
                    writeText("#!/bin/sh\necho SHOULD_NOT_RUN\n")
                    setExecutable(true)
                }
            val romFile = File(tempDir, "Game 'With' \"Quotes\" -n --flag.rvz").apply { writeText("RVZ") }
            val defs = LinuxPlayers.parse(File(dataDir, "platforms/linux_players.json").readText())
            val players =
                LinuxPlayers(
                    (defs as Either.Right).value,
                    env = mapOf("PATH" to binDir.absolutePath),
                    flatpakRunner = { emptySet() },
                )
            val gc = catalog.platform(PlatformId("gc")).getOrNull()!!
            val res = players.checkLaunch(gc, Some(PlayerId("linux.dolphin.gc")), FileName(romFile.name), FilePath(romFile.absolutePath))
            assertTrue("Expected Right, got $res", res is Either.Right)
            val argv = (res as Either.Right).value
            assertEquals(listOf(dolphin.absolutePath, "-b", "-e", romFile.absolutePath), argv)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `gba mgba definition does not accept gb files`() {
        val catalog = loadCatalog()
        val tempDir = Files.createTempDirectory("cartouche-gba-test").toFile()
        try {
            val binDir = File(tempDir, "bin").apply { mkdirs() }
            File(binDir, "mgba-qt").apply {
                writeText("#!/bin/sh\n")
                setExecutable(true)
            }
            val gbRom = File(tempDir, "Tetris.gb").apply { writeText("GB") }
            val defs = (LinuxPlayers.parse(File(dataDir, "platforms/linux_players.json").readText()) as Either.Right).value
            val players = LinuxPlayers(defs, env = mapOf("PATH" to binDir.absolutePath), flatpakRunner = { emptySet() })
            val gba = catalog.platform(PlatformId("gba")).getOrNull()!!
            val res = players.checkLaunch(gba, Some(PlayerId("linux.mgba.gba")), FileName(gbRom.name), FilePath(gbRom.absolutePath))
            assertTrue("Expected UNSUPPORTED_FILE, got $res", res is Either.Left)
            assertEquals(Code.UNSUPPORTED_FILE, (res as Either.Left).value.code)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    public fun `checkLaunch reports missing file and uninstalled player`() {
        val catalog = loadCatalog()
        val defs = (LinuxPlayers.parse(File(dataDir, "platforms/linux_players.json").readText()) as Either.Right).value
        val players = LinuxPlayers(defs, env = mapOf("PATH" to ""), flatpakRunner = { emptySet() })
        val gba = catalog.platform(PlatformId("gba")).getOrNull()!!
        val res = players.checkLaunch(gba, None, FileName("Game.gba"), FilePath("/nonexistent/Game.gba"))
        assertTrue(res is Either.Left)
        assertEquals(Code.NO_PLAYER, (res as Either.Left).value.code)
        assertFalse(players.installedFor(gba).any())
    }

    @Test
    public fun `retroarch libretro cores are discovered from catalog templates`() {
        val catalog = loadCatalog()
        val tempDir = Files.createTempDirectory("cartouche-ra-test").toFile()
        try {
            val binDir = File(tempDir, "bin").apply { mkdirs() }
            val raBin =
                File(binDir, "retroarch").apply {
                    writeText("#!/bin/sh\n")
                    setExecutable(true)
                }
            val coresDir = File(tempDir, "cores").apply { mkdirs() }
            val gambatte = File(coresDir, "gambatte_libretro.so").apply { writeText("ELF") }
            val romFile = File(tempDir, "Tetris.gb").apply { writeText("GB") }
            val players =
                LinuxPlayers(
                    emptyList(),
                    env = mapOf("PATH" to binDir.absolutePath, "RETROARCH_BIN" to raBin.absolutePath),
                    extraCoreDirs = listOf(coresDir.absolutePath),
                    flatpakRunner = { emptySet() },
                )
            val gb = catalog.platform(PlatformId("gb")).getOrNull()!!
            val installed = players.installedFor(gb)
            assertTrue("Expected gambatte RetroArch player, got $installed", installed.any { it.id.value == "linux.ra.gb.gambatte" })
            val launch =
                players.checkLaunch(
                    gb,
                    Some(PlayerId("linux.ra.gb.gambatte")),
                    FileName(romFile.name),
                    FilePath(romFile.absolutePath),
                )
            assertTrue("Expected Right, got $launch", launch is Either.Right)
            assertEquals(
                listOf(raBin.absolutePath, "-f", "-L", gambatte.absolutePath, romFile.absolutePath),
                (launch as Either.Right).value,
            )
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
