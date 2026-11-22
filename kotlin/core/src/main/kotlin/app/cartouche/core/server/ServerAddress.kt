// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.intOrNone
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.raise.ensureNotNull
import java.net.URLEncoder

/** Why a typed address names no server. */
public sealed interface AddressError {
    public data object Blank : AddressError

    /** A protocol other than `http` or `https`. */
    public data class Scheme(val scheme: String) : AddressError

    /** No host, or one with characters no host name or IP address has. */
    public data object Host : AddressError

    /** A port that is not a number from 1 to 65535. */
    public data object Port : AddressError
}

/**
 * A game server's address as the player typed it once: `https` or plain `http` ([secure]), its host in lower case, its
 * port when one was typed, and the path the server answers under ([base], empty at the root, never ending in `/`).
 * Typed without a protocol, it is `https`: a server reached from outside is behind a proxy with a certificate, and
 * plain `http` is typed as such.
 */
@ConsistentCopyVisibility
public data class ServerAddress private constructor(val secure: Boolean, val host: String, val port: Option<Int>, val base: String) {
    /** The scheme, host and port: the one origin the server's token is ever sent to. */
    val origin: String get() = (if (secure) "https://" else "http://") + host + port.fold({ "" }) { ":$it" }

    /** [path] (from `/`) under the server, with [query]'s pairs encoded. */
    public fun url(path: String, query: List<Pair<String, String>> = emptyList()): String =
        origin + base + path + if (query.isEmpty()) "" else query.joinToString("&", "?") { (key, value) -> "$key=${encoded(value)}" }

    /** Whether [url] is one of the server's own, under [origin]: the only URLs its token goes with. */
    public fun owns(url: String): Boolean = url.startsWith("$origin/")

    /** What the player reads and types again: the address parsed back to itself. */
    override fun toString(): String = origin + base

    public companion object {
        private val SHAPE = Regex("""(?:([A-Za-z][A-Za-z0-9+.-]*)://)?([^/:?#\[\]]+|\[[0-9A-Fa-f:.]+])(:[^/?#]*)?(/[^?#]*)?""")
        private val HOST = Regex("""[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.?|\[[0-9a-f:.]+]""")

        /** [typed] as a server's address: spaces around it ignored, the protocol and host in any case. */
        public fun parse(typed: String): Either<AddressError, ServerAddress> = either {
            val text = typed.trim()
            ensure(text.isNotEmpty()) { AddressError.Blank }
            val parts = ensureNotNull(SHAPE.matchEntire(text)) { AddressError.Host }.groupValues
            // `http://` alone reads as a host named `http`.
            ensure(parts[1].isNotEmpty() || "://" !in text) { AddressError.Host }
            val scheme = parts[1].lowercase()
            ensure(scheme in setOf("", "http", "https")) { AddressError.Scheme(scheme) }
            val host = parts[2].lowercase()
            ensure(HOST.matches(host)) { AddressError.Host }
            val port =
                if (parts[3].isEmpty()) {
                    None
                } else {
                    Some(
                        parts[3]
                            .drop(1)
                            .intOrNone()
                            .filter {
                                it in 1..65_535
                            }.getOrElse { raise(AddressError.Port) },
                    )
                }
            ServerAddress(scheme != "http", host.trimEnd('.'), port, parts[4].trimEnd('/'))
        }

        /** [value] as one part of a URL: its path's or its query's. */
        internal fun encoded(value: String): String = URLEncoder.encode(value, Charsets.UTF_8).replace("+", "%20")
    }
}
