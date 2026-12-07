// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerCall
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.ServerReply
import app.cartouche.core.server.Token
import app.cartouche.core.server.TransferFailure
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.left
import arrow.core.right
import arrow.core.toOption
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

/** The game server's HTTP, the port the tests replace: one [ServerCall] to the paired server, its whole answer kept. */
internal fun interface ServerHttp {
    /** [call] sent to [address], signed with [token] when it is a signed call; the answer, or why there was none. */
    suspend fun send(address: ServerAddress, call: ServerCall, token: Option<Token>): Either<ServerFailure, ServerReply>
}

/**
 * A server's answer to a file's request: its [status], its `Content-Range` and `ETag`, and its [body], read once and
 * closed by the one reading it.
 */
internal class Opened(
    val status: Int,
    val contentRange: Option<String>,
    val version: Option<String>,
    val body: InputStream,
    /** Drops the connection, reading nothing: from any thread but the main one, a read waiting on it fails at once. */
    val cancel: () -> Unit,
    private val closing: () -> Unit,
) : Closeable {
    override fun close() = closing()
}

/** The HTTP of game files, which go straight to the disk, any size; the port the tests replace. */
internal fun interface TransferHttp {
    /** Opens [url] with [headers]; fails as [TransferFailure.NetworkLost] when nothing answers. Blocking. */
    fun open(url: String, headers: Map<String, String>): Either<TransferFailure, Opened>
}

/** The header a request to [url] carries: [token], only to [address]'s own origin ([ServerAddress.owns]). */
internal fun signed(address: ServerAddress, token: Option<Token>, url: String): Map<String, String> =
    token.filter { address.owns(url) }.fold({ emptyMap() }) { mapOf("Authorization" to "Bearer ${it.secret}") }

/**
 * Both ports over [HttpURLConnection]. A redirect is never followed, so that the token, which goes only as a header
 * to the URLs [signed] allows, never reaches another origin; a failure is named by its class, never by its message,
 * which may hold the URL. A call's body is read whole up to [LARGEST_BYTES]: a page of 200 games is half a megabyte.
 */
internal class JavaServerHttp(private val userAgent: String) :
    ServerHttp,
    TransferHttp {
    override suspend fun send(address: ServerAddress, call: ServerCall, token: Option<Token>): Either<ServerFailure, ServerReply> =
        withContext(Dispatchers.IO) {
            try {
                val url = address.url(call.path, call.query)
                val signing = if (call.signed) signed(address, token, url) else emptyMap()
                val connection = connect(url, signing + ("Accept" to "application/json"))
                call.body.onSome { body ->
                    connection.requestMethod = "POST"
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/json")
                    connection.outputStream.use { it.write(body.encodeToByteArray()) }
                }
                call.upload.onSome { upload ->
                    val boundary = "cartouche-${System.nanoTime()}"
                    connection.requestMethod = "POST"
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
                    // The file's name is quoted; a quote or a line break in it would end the header early.
                    val name = upload.name.filterNot { it == '"' || it == '\r' || it == '\n' }
                    connection.outputStream.use { out ->
                        out.write(
                            (
                                "--$boundary\r\nContent-Disposition: form-data; name=\"${upload.field}\"; filename=\"$name\"\r\n" +
                                    "Content-Type: application/octet-stream\r\n\r\n"
                            ).encodeToByteArray(),
                        )
                        out.write(upload.bytes)
                        out.write("\r\n--$boundary--\r\n".encodeToByteArray())
                    }
                }
                val status = connection.responseCode
                val stream =
                    (
                        if (status <
                            HttpURLConnection.HTTP_BAD_REQUEST
                        ) {
                            connection.inputStream
                        } else {
                            connection.errorStream
                        }
                    ).toOption()
                stream.fold({
                    connection.disconnect()
                    ServerReply(status, "").right()
                }) { body ->
                    body.use(::read).fold({ ServerFailure.Unreadable("a body over $LARGEST_BYTES bytes").left() }) {
                        ServerReply(status, it).right()
                    }
                }
            } catch (e: IOException) {
                ServerFailure.Unreachable(e.javaClass.simpleName).left()
            }
        }

    override fun open(url: String, headers: Map<String, String>): Either<TransferFailure, Opened> = try {
        val connection = connect(url, headers)
        val status = connection.responseCode
        // An error's page is not a file: an empty body, the connection let go.
        val body = if (status in 200..299) connection.inputStream else ByteArrayInputStream(ByteArray(0)).also { connection.disconnect() }
        Opened(
            status,
            connection.getHeaderField("Content-Range").toOption(),
            connection.getHeaderField("ETag").toOption(),
            body,
            connection::disconnect,
        ) {
            // On Android, closing the body reads what is left of it: only the worker reading it does.
            body.close()
            connection.disconnect()
        }.right()
    } catch (e: IOException) {
        TransferFailure.NetworkLost.left()
    }

    private fun connect(url: String, headers: Map<String, String>): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            instanceFollowRedirects = false
            connectTimeout = CONNECT_MS
            readTimeout = READ_MS
            setRequestProperty("User-Agent", userAgent)
            headers.forEach(::setRequestProperty)
        }

    /** The body as text; none past [LARGEST_BYTES]. */
    private fun read(body: InputStream): Option<String> {
        val kept = ByteArrayOutputStream()
        val buffer = ByteArray(BUFFER_BYTES)
        var count = body.read(buffer)
        while (count >= 0 && kept.size() <= LARGEST_BYTES) {
            kept.write(buffer, 0, count)
            count = body.read(buffer)
        }
        return if (count < 0) Some(kept.toByteArray().decodeToString()) else None
    }

    private companion object {
        const val CONNECT_MS = 10_000
        const val READ_MS = 30_000
        const val BUFFER_BYTES = 64 * 1024
        const val LARGEST_BYTES = 8 * 1024 * 1024
    }
}
