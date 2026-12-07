// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.saves

import app.cartouche.core.FileName
import app.cartouche.core.Shipped
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import arrow.core.None
import arrow.core.Some
import arrow.core.getOrElse
import io.kotest.matchers.shouldBe
import org.junit.Test

class SaveTableTest {
    private val table = SaveTable.parse(DefinitionSource("saves.json", Shipped.text("platforms/saves.json"))).getOrElse { error(it) }
    private val retroArch = table.of("com.retroarch.aarch64").getOrElse { error("RetroArch") }
    private val gba = PlatformId("gba")

    @Test
    fun `a game's save is named after its file, the first extension a new save's`() {
        retroArch.names(gba, FileName("Lab Quest (Europe).gba")) shouldBe listOf("Lab Quest (Europe).srm")
        table.of("com.explusalpha.GbaEmu").getOrElse { error("GBA.emu") }.names(gba, FileName("Lab Quest (Europe).zip")) shouldBe
            listOf("Lab Quest (Europe).sav")
        foundSave(listOf("Lab Quest (Europe).srm"), mapOf("lab quest (europe).srm" to "Lab Quest (Europe).SRM")) shouldBe
            Some("Lab Quest (Europe).SRM")
        foundSave(listOf("Lab Quest (Europe).srm"), emptyMap()) shouldBe None
    }

    @Test
    fun `RetroArch keeps each core's saves in a folder of the core's name`() {
        retroArch.coreFolder("/data/user/0/com.retroarch.aarch64/cores/mgba_libretro_android.so") shouldBe Some("mGBA")
        retroArch.coreFolder("unknown_libretro_android.so") shouldBe None
        makerOf(retroArch, Some("/cores/snes9x_libretro_android.so")) shouldBe "snes9x"
        makerOf(retroArch, None) shouldBe "RetroArch"
    }

    @Test
    fun `a version is taken only from a maker writing the same format, an unrecorded one only as raw battery memory`() {
        table.readable(Some("mgba"), gba, SaveTable.RAW) shouldBe true
        table.readable(Some("EX+"), gba, SaveTable.RAW) shouldBe true
        table.readable(Some("mupen64plus_next"), PlatformId("n64"), "n64-libretro") shouldBe true
        table.readable(Some("desmume"), PlatformId("nds"), SaveTable.RAW) shouldBe false
        table.readable(Some("an emulator nobody knows"), gba, SaveTable.RAW) shouldBe false
        table.readable(None, gba, SaveTable.RAW) shouldBe true
        table.readable(None, PlatformId("psx"), "ps1-card") shouldBe false
    }

    @Test
    fun `a locked emulator says which one to use instead`() {
        val epsxe = table.of("com.epsxe.ePSXe").getOrElse { error("ePSXe") }
        epsxe.place shouldBe SavePlace.LOCKED
        epsxe.suggested shouldBe "RetroArch"
    }
}
