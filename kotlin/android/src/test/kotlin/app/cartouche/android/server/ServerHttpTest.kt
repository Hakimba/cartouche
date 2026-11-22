// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.server.Romm
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerCall
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.ServerReply
import app.cartouche.core.server.Token
import arrow.core.None
import arrow.core.Some
import arrow.core.getOrElse
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Test
import java.net.ServerSocket
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.concurrent.thread

class ServerHttpTest {
    private val http = JavaServerHttp("Cartouche test")
    private val server = ServerSocket(0)

    /** What each request carried: its method, path and query, `Authorization` header (empty without) and body. */
    private val seen = ConcurrentLinkedQueue<List<String>>()
    private val address = ServerAddress.parse("http://127.0.0.1:${server.localPort}").getOrElse { error(it) }

    init {
        thread(isDaemon = true) {
            while (!server.isClosed) {
                runCatching { server.accept() }.onSuccess { client -> client.use { answer(it.getInputStream(), it.getOutputStream()) } }
            }
        }
    }

    /** Reads one request and answers it as its path says. */
    private fun answer(raw: java.io.InputStream, output: java.io.OutputStream) {
        val input = raw.buffered()
        val head = generateSequence { line(input) }.takeWhile { it.isNotEmpty() }.toList()
        val (method, target) = head.first().split(" ")
        val headers = head.drop(1).associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val body = ByteArray(headers["content-length"].orEmpty().toIntOrNull() ?: 0).also { input.read(it) }.decodeToString()
        seen += listOf(method, target, headers["authorization"].orEmpty(), body)
        val (status, extra, text) =
            when (target) {
                "/moved" -> Triple(302, "Location: http://elsewhere.invalid/api/platforms\r\n", "")
                "/refused" -> Triple(401, "", """{"detail": "Not authenticated"}""")
                else -> Triple(200, "", "[]")
            }
        val bytes = text.encodeToByteArray()
        output.apply {
            write("HTTP/1.1 $status Status\r\n${extra}Content-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".encodeToByteArray())
            write(bytes)
            flush()
        }
    }

    private fun line(input: java.io.InputStream): String =
        generateSequence { input.read() }.takeWhile { it >= 0 && it != '\n'.code }.map { it.toChar() }.joinToString("").trimEnd('\r')

    @After
    fun stopped() = server.close()

    @Test
    fun `INV-19 the token goes as a header of signed calls only, never in the address`() = runBlocking<Unit> {
        http.send(address, Romm.PLATFORMS, Some(Token("sesame"))).shouldBeRight() shouldBe ServerReply(200, "[]")
        http.send(address, Romm.HEARTBEAT, Some(Token("sesame"))).shouldBeRight()
        val (signed, open) = seen.toList()
        signed shouldBe listOf("GET", "/api/platforms", "Bearer sesame", "")
        open[2] shouldBe ""
        seen.none { it[1].contains("sesame") } shouldBe true
    }

    @Test
    fun `a pairing's call posts its body as JSON`() = runBlocking<Unit> {
        http.send(address, Romm.pairingStart("id", "Cartouche", "0.6.0"), None).shouldBeRight()
        val (method, path, _, body) = seen.single()
        method shouldBe "POST"
        path shouldBe "/api/auth/device/init"
        body.contains("\"requested_scopes\"") shouldBe true
    }

    @Test
    fun `INV-19 a redirect is never followed, so the token never reaches another origin`() = runBlocking<Unit> {
        http.send(address, ServerCall(path = "/moved"), Some(Token("sesame"))).shouldBeRight().status shouldBe 302
        seen.size shouldBe 1
    }

    @Test
    fun `INV-19 a game's file goes with the token only to the paired server's own URLs, and its redirect is not followed either`() {
        val token = Some(Token("sesame"))
        signed(address, token, address.url("/api/roms/1/content/Game.iso")) shouldBe mapOf("Authorization" to "Bearer sesame")
        listOf(
            "http://elsewhere.invalid/api/roms/1",
            "${address.origin}.evil.invalid/api",
            "https://127.0.0.1:${server.localPort}/api",
        ).forEach {
            signed(address, token, it) shouldBe emptyMap()
        }
        http.open(address.url("/moved"), signed(address, token, address.url("/moved"))).shouldBeRight().use { it.status shouldBe 302 }
        seen.size shouldBe 1
    }

    @Test
    fun `a refusal comes back with its body, and a closed port as unreachable`() = runBlocking<Unit> {
        http.send(address, ServerCall(path = "/refused"), None).shouldBeRight() shouldBe
            ServerReply(401, """{"detail": "Not authenticated"}""")
        val closed = ServerSocket(0).use { it.localPort }
        val nowhere = ServerAddress.parse("http://127.0.0.1:$closed").getOrElse { error(it) }
        http.send(nowhere, Romm.HEARTBEAT, None).shouldBeLeft().shouldBeInstanceOf<ServerFailure.Unreachable>()
    }
}
