// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.saves

import app.cartouche.core.server.Md5
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import io.kotest.property.Arb
import io.kotest.property.arbitrary.arbitrary
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.long
import io.kotest.property.arbitrary.orNull
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test

class SyncDecisionTest {
    private fun md5(n: Int): Md5 = Md5.parse("%032x".format(n)).getOrElse { error(n) }

    private val a = md5(1)
    private val b = md5(2)
    private val c = md5(3)

    /** Few contents and versions, so that sides often agree, differ and meet again. */
    private val contents = Arb.int(1..4).orNull(0.3)
    private val versions = Arb.long(1L..4L)
    private val cases =
        arbitrary {
            Triple(
                contents.bind().let { n -> if (n == null) None else Some(SyncBase(versions.bind(), md5(n))) },
                contents.bind().let { n -> if (n == null) None else Some(md5(n)) },
                contents.bind().let { n ->
                    if (n == null) None else Some(ServerHead(versions.bind(), if (versions.bind() == 4L) None else Some(md5(n))))
                },
            )
        }

    @Test
    fun `a save changed here since the last agreement is never replaced by the server's`() = runBlocking<Unit> {
        checkAll(5_000, cases) { (base, local, head) ->
            val decided = SyncDecision.of(base, local, head)
            if (decided is SyncDecision.Take) {
                (local.isNone() || base.isSome { it.hash == local.getOrElse { error("") } }) shouldBe true
            }
        }
    }

    @Test
    fun `a version made elsewhere since the last agreement is never buried by this device's`() = runBlocking<Unit> {
        checkAll(5_000, cases) { (base, local, head) ->
            if (SyncDecision.of(base, local, head) == SyncDecision.Send) {
                (head.isNone() || base.isSome { it.version == head.getOrElse { error("") }.id }) shouldBe true
            }
        }
    }

    @Test
    fun `two saves that never agreed and differ are the player's choice`() = runBlocking<Unit> {
        checkAll(5_000, cases) { (_, local, head) ->
            val both = local.isSome() && head.isSome() && head.getOrElse { error("") }.hash != local
            if (both) SyncDecision.of(None, local, head).shouldBeInstanceOf<SyncDecision.Conflict>()
        }
    }

    @Test
    fun `each side's change goes the right way, and a change on both is a conflict`() {
        val base = Some(SyncBase(1, a))
        SyncDecision.of(base, Some(a), Some(ServerHead(1, Some(a)))) shouldBe SyncDecision.Agreed(base)
        SyncDecision.of(base, Some(b), Some(ServerHead(1, Some(a)))) shouldBe SyncDecision.Send
        SyncDecision.of(base, Some(a), Some(ServerHead(2, Some(b)))) shouldBe SyncDecision.Take(ServerHead(2, Some(b)))
        SyncDecision.of(base, Some(b), Some(ServerHead(2, Some(c)))) shouldBe SyncDecision.Conflict(ServerHead(2, Some(c)))
        // Both sides reached the same content: agreed on the server's version.
        SyncDecision.of(base, Some(c), Some(ServerHead(2, Some(c)))) shouldBe SyncDecision.Agreed(Some(SyncBase(2, c)))
    }

    @Test
    fun `a first sync sends what only this device has and takes what only the server has`() {
        SyncDecision.of(None, Some(a), None) shouldBe SyncDecision.Send
        SyncDecision.of(None, None, Some(ServerHead(5, Some(a)))) shouldBe SyncDecision.Take(ServerHead(5, Some(a)))
        SyncDecision.of(None, None, None) shouldBe SyncDecision.Agreed(None)
    }

    @Test
    fun `a slot emptied on the server keeps the save here, sent again only once it changes`() {
        val base: Option<SyncBase> = Some(SyncBase(1, a))
        SyncDecision.of(base, Some(a), None) shouldBe SyncDecision.Agreed(None)
        SyncDecision.of(None, Some(a), None) shouldBe SyncDecision.Send
        SyncDecision.of(base, Some(b), None) shouldBe SyncDecision.Send
    }

    @Test
    fun `the server rolled back to an older version is taken, as the player chose it there`() {
        SyncDecision.of(Some(SyncBase(3, b)), Some(b), Some(ServerHead(2, Some(a)))) shouldBe SyncDecision.Take(ServerHead(2, Some(a)))
    }
}
