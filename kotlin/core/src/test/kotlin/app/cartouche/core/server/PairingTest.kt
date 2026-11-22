// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import io.kotest.property.Arb
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.long
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test
import kotlin.time.Duration.Companion.seconds

class PairingTest {
    private val start = PairingStart(DeviceCode("d"), "ABCD1234", "/pair/device?user_code=ABCD1234", expiresInS = 600, intervalS = 5)
    private val waiting = Pairing.started(start, "https://romm.example.org/pair/device?user_code=ABCD1234", now = 0)

    @Test
    fun `polls go on while the code waits, spaced more at each slow down`() {
        waiting.after(PollAnswer.Pending, now = 5_000) shouldBe waiting
        val slower = waiting.after(PollAnswer.SlowDown, now = 5_000).shouldBeInstanceOf<Pairing.Waiting>()
        slower.every shouldBe 10.seconds
        waiting.after(PollAnswer.Unknown(502), now = 10_000) shouldBe waiting
    }

    @Test
    fun `the code refused or expired on the server ends the pairing, a token granted pairs the device`() {
        waiting.after(PollAnswer.Denied, now = 1) shouldBe Pairing.Ended(PairingEnd.DENIED)
        waiting.after(PollAnswer.Expired, now = 1) shouldBe Pairing.Ended(PairingEnd.EXPIRED)
        val grants = Grants(setOf("roms.read"))
        waiting.after(PollAnswer.Granted(Token("t"), "dev", grants), now = 1) shouldBe Pairing.Paired(Token("t"), "dev", grants)
    }

    @Test
    fun `whatever the server answers, the polls never come quicker and stop once the code expired`(): Unit = runBlocking {
        val answers = Arb.element(PollAnswer.Pending, PollAnswer.SlowDown, PollAnswer.Unknown(500))
        checkAll(Arb.list(answers, 1..30), Arb.list(Arb.long(0L..700_000L), 30..30)) { said, times ->
            val clock = times.sorted()
            said.zip(clock).fold(waiting as Pairing) { pairing, (answer, now) ->
                if (pairing !is Pairing.Waiting) return@fold pairing
                pairing.after(answer, now).also { next ->
                    if (now >= waiting.until) next shouldBe Pairing.Ended(PairingEnd.EXPIRED)
                    if (next is Pairing.Waiting) (next.every >= pairing.every) shouldBe true
                }
            }
        }
    }

    @Test
    fun `the scopes Cartouche asks for turn the catalogue on, and one of its scopes the owner withheld turns it off`() {
        Grants(Romm.SCOPES.toSet()).catalogue shouldBe true
        Grants(Romm.SCOPES.toSet() - "platforms.read").catalogue shouldBe false
        Grants(setOf("roms.read", "platforms.read")).catalogue shouldBe true
    }
}
