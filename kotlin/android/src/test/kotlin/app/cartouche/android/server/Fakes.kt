// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.uri
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.flatMap
import arrow.core.getOrNone
import arrow.core.left
import arrow.core.right
import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/**
 * A console's folder in memory, as a documents provider of a FAT card behaves: names alike in case are one, a name
 * taken gets a number. [player] are the player's own files, which a download must never change. Its documents are
 * numbered as made, unless [byName]: then, as the device's storage provider names them, by their name, so that a file
 * made again under a name gone is the same document.
 */
internal class FakeGameFolder(
    player: Map<String, ByteArray> = emptyMap(),
    var free: Option<Long> = None,
    private val byName: Boolean = false,
) : GameFolder {
    private class Document(var name: String, var bytes: ByteArray)

    private val documents = mutableMapOf<String, Document>()
    private var made = 0

    /** Whether the folder is still writable: false as when the player takes the access back. */
    var writable = true

    init {
        player.forEach { (name, bytes) -> add(name, bytes) }
    }

    /** Every file of the folder by its name. */
    val files: Map<String, ByteArray> get() = documents.values.associate { it.name to it.bytes }

    /** A file the player puts in the folder. */
    fun add(name: String, bytes: ByteArray): ContentUri = documentOf(name).also { documents[it.value] = Document(name, bytes) }

    private fun documentOf(name: String): ContentUri = uri(if (byName) "content://folder/named/$name" else "content://folder/${made++}")

    override fun children(folder: ContentUri) = allowed { documents.entries.associate { (id, doc) -> doc.name.lowercase() to uri(id) } }

    override fun create(folder: ContentUri, name: FileName) = allowed {
        val given = generateSequence(0) { it + 1 }.map { if (it == 0) name.value else "${name.value} ($it)" }.first { !taken(it) }
        add(given, ByteArray(0)) to given
    }.flatMap { (created, given) ->
        if (given == name.value) {
            created.right()
        } else {
            documents.remove(created.value)
            TransferFailure.NameTaken(name).left()
        }
    }

    /** Called as each file's size is asked, with its document. */
    var sizing: (ContentUri) -> Unit = {}

    override fun size(document: ContentUri) = allowed {
        sizing(document)
        documents.getOrNone(document.value).map { it.bytes.size.toLong() }
    }

    /** Whether a write to the file of this name fails halfway, as a failing card does. */
    var breaking: (String) -> Boolean = { false }

    /** How many bytes were read back from the folder's files. */
    var readBack = 0L

    /** A file gone from the folder, as when the player deletes it. */
    fun remove(name: String) {
        documents.entries.removeAll { it.value.name == name }
    }

    override fun write(document: ContentUri, fresh: Boolean): Either<TransferFailure, OutputStream> = found(document) { doc ->
        if (fresh) doc.bytes = ByteArray(0)
        object : OutputStream() {
            override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)

            override fun write(b: ByteArray, off: Int, len: Int) {
                if (!writable) throw IOException("access taken back")
                if (breaking(doc.name)) {
                    doc.bytes += b.copyOfRange(off, off + len / 2)
                    throw IOException("storage failed")
                }
                doc.bytes += b.copyOfRange(off, off + len)
            }
        }
    }

    override fun read(document: ContentUri): Either<TransferFailure, InputStream> = found(document) { doc ->
        object : ByteArrayInputStream(doc.bytes) {
            override fun read(b: ByteArray, off: Int, len: Int): Int = super.read(b, off, len).also { if (it > 0) readBack += it }
        }
    }

    override fun rename(document: ContentUri, name: FileName) = found(document) { it }.flatMap { doc ->
        if (taken(name.value)) {
            TransferFailure.NameTaken(name).left()
        } else {
            doc.name = name.value
            if (byName) {
                documents.remove(document.value)
                documentOf(name.value).also { documents[it.value] = doc }.right()
            } else {
                document.right()
            }
        }
    }

    override fun delete(document: ContentUri) = allowed { documents.remove(document.value) }.map { }

    override fun free(folder: ContentUri): Option<Long> = free

    override fun parent(document: ContentUri): Option<ContentUri> = Some(uri("content://folder"))

    private fun taken(name: String) = documents.values.any { it.name.equals(name, ignoreCase = true) }

    private fun <T> allowed(block: () -> T): Either<TransferFailure, T> =
        if (writable) block().right() else TransferFailure.NoWriteAccess.left()

    private fun <T> found(document: ContentUri, block: (Document) -> T): Either<TransferFailure, T> =
        allowed { documents.getOrNone(document.value) }.flatMap { it.toEither { TransferFailure.NoWriteAccess } }.map(block)
}

/**
 * A server serving [files] by URL as nginx does: the whole file, or its rest from a `Range`; [cutAt] makes an answer stop
 * after that many bytes of the file, as a connection lost. Every request's headers are kept in [asked].
 */
internal class FakeTransferHttp(private val files: Map<String, ByteArray>) : TransferHttp {
    val asked = mutableListOf<Map<String, String>>()
    var cutAt: Option<Long> = None

    /** Whether a cut closes the connection as if the body were whole, instead of failing the read. */
    var closesEarly = false
    var reachable = true

    /** Called as each answer's body is read, with the bytes of the file read so far. */
    var reading: (Long) -> Unit = {}

    /** The URL of each piece read, in turn. */
    val reads = mutableListOf<String>()

    override fun open(url: String, headers: Map<String, String>): Either<TransferFailure, Opened> {
        asked += headers
        if (!reachable) return TransferFailure.NetworkLost.left()
        val bytes = files[url] ?: return Opened(404, None, None, InputStream.nullInputStream(), {}) {}.right()
        val from = headers["Range"].toString().removePrefix("bytes=").removeSuffix("-").toLongOrNull() ?: 0L
        val range = if (from > 0) Some("bytes $from-${bytes.size - 1}/${bytes.size}") else None
        val body =
            object : InputStream() {
                var at = from

                override fun read(): Int = throw UnsupportedOperationException()

                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    if (cutAt.isSome { at >= it }) {
                        if (closesEarly) {
                            return -1
                        } else {
                            throw IOException("connection reset")
                        }
                    }
                    if (at >= bytes.size) return -1
                    val count = minOf(len.toLong(), CHUNK, bytes.size - at, cutAt.fold({ Long.MAX_VALUE }) { it - at }).toInt()
                    System.arraycopy(bytes, at.toInt(), b, off, count)
                    at += count
                    reads += url
                    reading(at)
                    return count
                }
            }
        return Opened(if (from > 0) 206 else 200, range, Some("\"v1\""), body, {}) {}.right()
    }

    private companion object {
        /** What one read of the connection gives at most: a file comes in several pieces. */
        const val CHUNK = 1_024L
    }
}
