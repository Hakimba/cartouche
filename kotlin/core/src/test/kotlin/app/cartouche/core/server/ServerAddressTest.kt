// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import arrow.core.None
import arrow.core.Some
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.Codepoint
import io.kotest.property.arbitrary.az
import io.kotest.property.arbitrary.boolean
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.constant
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.map
import io.kotest.property.arbitrary.string
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class ServerAddressTest {
    @Test
    fun `an address typed without a protocol is https, its port kept, and plain http only when typed`() {
        val address = ServerAddress.parse("192.168.1.20:8080").shouldBeRight()
        address.secure shouldBe true
        address.port shouldBe Some(8080)
        address.url("/api/heartbeat") shouldBe "https://192.168.1.20:8080/api/heartbeat"
        ServerAddress.parse("http://192.168.1.20:8080").shouldBeRight().secure shouldBe false
    }

    @Test
    fun `the protocol and host are read in any case, as the pad keyboard capitalises the first letter`() {
        val address = ServerAddress.parse(" Https://RomM.Example.org/ ").shouldBeRight()
        address.toString() shouldBe "https://romm.example.org"
        address.port shouldBe None
    }

    @Test
    fun `a server under a path is reached under it`() {
        ServerAddress
            .parse(
                "http://nas.local:80/romm/",
            ).shouldBeRight()
            .url("/api/roms", listOf("updated_after" to "2026-11-16T23:44:40+00:00")) shouldBe
            "http://nas.local:80/romm/api/roms?updated_after=2026-11-16T23%3A44%3A40%2B00%3A00"
    }

    @Test
    fun `what names no server says why`() {
        ServerAddress.parse("  ").shouldBeLeft() shouldBe AddressError.Blank
        ServerAddress.parse("ftp://nas").shouldBeLeft() shouldBe AddressError.Scheme("ftp")
        ServerAddress.parse("nas:99999").shouldBeLeft() shouldBe AddressError.Port
        ServerAddress.parse("nas:").shouldBeLeft() shouldBe AddressError.Port
        ServerAddress.parse("http://my server").shouldBeLeft() shouldBe AddressError.Host
        ServerAddress.parse("http://").shouldBeLeft() shouldBe AddressError.Host
    }

    @Test
    fun `an address read back from what it shows is itself`(): Unit = runBlocking {
        val label = Arb.string(1..8, Codepoint.az())
        val port = Arb.choice(Arb.constant(""), Arb.int(1..65_535).map { ":$it" })
        checkAll(
            Arb.boolean(),
            Arb.list(label, 1..3),
            port,
            Arb.list(Arb.element("romm", "a-b", "x1"), 0..2),
        ) { secure, labels, typedPort, path ->
            val typed = (if (secure) "" else "http://") + labels.joinToString(".") + typedPort + path.joinToString("") { "/$it" }
            val address = ServerAddress.parse(typed).shouldBeRight()
            ServerAddress.parse(address.toString()).shouldBeRight() shouldBe address
        }
    }

    @Test
    fun `any text is read without failing`(): Unit = runBlocking {
        checkAll(Arb.string(0..40)) { ServerAddress.parse(it) }
    }
}
