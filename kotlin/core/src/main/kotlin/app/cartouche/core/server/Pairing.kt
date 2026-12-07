// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/** The secret a pairing's polls name it by; never shown. */
@JvmInline
public value class DeviceCode(public val value: String) {
    override fun toString(): String = "DeviceCode(hidden)"
}

/** What the server gave the device once paired: sent as a header only, never written in a trace, a URL or the wire. */
@JvmInline
public value class Token(public val secret: String) {
    override fun toString(): String = "Token(hidden)"
}

/** The scopes the server's owner granted, which may be fewer than Cartouche asked for ([Romm.SCOPES]). */
public data class Grants(val scopes: Set<String>) {
    /** Whether the server's consoles and games may be shown on the shelf; without, the catalogue is turned off. */
    val catalogue: Boolean get() = scopes.containsAll(setOf("platforms.read", "roms.read"))

    /** Whether saves may be read and sent: RomM's saves are assets of the player's own. */
    val saves: Boolean get() = scopes.containsAll(setOf("assets.read", "assets.write"))
}

/**
 * RomM's answer to the start of a pairing: the [user] code the player approves in the server's web [page] (a path
 * under the server), within [expiresInS] seconds, polling every [intervalS].
 */
public data class PairingStart(val device: DeviceCode, val user: String, val page: String, val expiresInS: Int, val intervalS: Int)

/** RomM's answer to a poll of a pairing (RFC 8628's errors). */
public sealed interface PollAnswer {
    public data object Pending : PollAnswer

    /** Polled too often: the polls are spaced more. */
    public data object SlowDown : PollAnswer

    public data object Expired : PollAnswer

    /** Refused in the web page. */
    public data object Denied : PollAnswer

    public data class Granted(val token: Token, val device: String, val grants: Grants) : PollAnswer

    /** Any other answer, a server failing for a moment among others: the polls go on until the code expires. */
    public data class Unknown(val status: Int) : PollAnswer
}

/**
 * A pairing by the device flow: the player reads a code on the device and approves it in the server's web page, while
 * the device polls. Times are milliseconds of one clock, given by the caller.
 */
public sealed interface Pairing {
    /** Shown: [user] to approve at [page], polled every [every] until [until]. */
    public data class Waiting(val device: DeviceCode, val user: String, val page: String, val every: Duration, val until: Long) : Pairing {
        /** The page as the player reads it, without the code. */
        val plainPage: String get() = page.substringBefore('?')

        /** The page with the code filled in, which the code to scan opens. */
        val approve: String get() = if ('?' in page) page else "$page?user_code=$user"

        /** Where the pairing goes once a poll answered [answer] at [now]. */
        public fun after(answer: PollAnswer, now: Long): Pairing = when (answer) {
            is PollAnswer.Granted -> Paired(answer.token, answer.device, answer.grants)
            PollAnswer.Denied -> Ended(PairingEnd.DENIED)
            PollAnswer.Expired -> Ended(PairingEnd.EXPIRED)
            PollAnswer.SlowDown -> copy(every = every + SLOWER).ifLive(now)
            PollAnswer.Pending, is PollAnswer.Unknown -> ifLive(now)
        }

        /** Whether a poll at [now] would come too late: the code expired, nothing is asked any more. */
        public fun ifLive(now: Long): Pairing = if (now >= until) Ended(PairingEnd.EXPIRED) else this
    }

    public data class Paired(val token: Token, val device: String, val grants: Grants) : Pairing

    public data class Ended(val why: PairingEnd) : Pairing

    public companion object {
        /** RFC 8628: each `slow_down` spaces the polls five seconds more. */
        public val SLOWER: Duration = 5.seconds

        /** At least a second between polls, whatever the server says. */
        private val QUICKEST: Duration = 1.seconds

        /** The pairing [start] began at [now], its server's web page at [page] (the address it is approved at). */
        public fun started(start: PairingStart, page: String, now: Long): Waiting = Waiting(
            start.device,
            start.user,
            page,
            maxOf(QUICKEST, start.intervalS.seconds),
            now + start.expiresInS.seconds.inWholeMilliseconds,
        )
    }
}

/** How a pairing ended without a token. */
public enum class PairingEnd { EXPIRED, DENIED }
