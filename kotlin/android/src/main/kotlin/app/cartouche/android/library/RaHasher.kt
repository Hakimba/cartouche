// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.library

import android.os.ParcelFileDescriptor
import app.cartouche.android.storage.Folders
import app.cartouche.core.ContentUri
import app.cartouche.core.library.ListedFile
import app.cartouche.core.platforms.PlatformId
import arrow.core.getOrElse
import java.io.BufferedInputStream
import java.io.File
import java.io.InputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipInputStream

/**
 * Computes and caches RetroAchievements MD5 hashes (`ra_hash`) over Android SAF [ContentUri] game files,
 * matching the header-stripping and N64 byte-swap rules used on Linux.
 */
internal class RaHasher(private val folders: Folders, private val cacheFile: File) {
    private val cache = ConcurrentHashMap<String, CachedHash>()

    @Volatile
    private var loaded = false

    fun cachedHash(uri: ContentUri, sizeBytes: Long?): String {
        ensureLoaded()
        val hit = cache[uri.value] ?: return ""
        if (sizeBytes != null && sizeBytes >= 0 && hit.sizeBytes != sizeBytes) return ""
        return hit.raHash
    }

    fun computeAndCache(platform: PlatformId, file: ListedFile): String {
        ensureLoaded()
        val knownSize = file.sizeBytes.getOrNull()
        val existing = cachedHash(file.uri, knownSize)
        if (existing.isNotEmpty()) return existing

        val computed = compute(platform, file)
        if (computed.isNotEmpty()) {
            val sizeToStore = knownSize ?: -1L
            cache[file.uri.value] = CachedHash(sizeToStore, computed)
            saveCache()
        }
        return computed
    }

    private fun compute(platform: PlatformId, file: ListedFile): String {
        val ext = file.name.value.substringAfterLast('.', "").lowercase()
        val descriptor = folders.openReadDescriptor(file.uri).getOrElse { return "" }
        return descriptor.use { pfd ->
            val totalLen = pfd.statSize
            if (totalLen > MAX_HASH_BYTES && ext != "zip") return@use ""
            ParcelFileDescriptor.AutoCloseInputStream(pfd).use { rawStream ->
                if (ext == "zip") {
                    hashZip(platform, rawStream)
                } else {
                    hashStream(platform.value, ext, totalLen, rawStream)
                }
            }
        }
    }

    private fun hashZip(platform: PlatformId, rawStream: InputStream): String {
        ZipInputStream(BufferedInputStream(rawStream)).use { zip ->
            var entry = zip.nextEntry
            while (entry != null) {
                if (!entry.isDirectory) {
                    val innerExt = entry.name.substringAfterLast('.', "").lowercase()
                    if (innerExt !in IGNORED_EXTS) {
                        val size = entry.size
                        if (size in 0L..MAX_HASH_BYTES) {
                            val bytes = readBounded(zip, MAX_HASH_BYTES.toInt()) ?: return ""
                            return hashBytes(platform.value, innerExt, bytes)
                        }
                        return ""
                    }
                }
                entry = zip.nextEntry
            }
        }
        return ""
    }

    private fun hashBytes(platformId: String, ext: String, bytes: ByteArray): String {
        val skip = headerSkip(platformId, ext, bytes.size.toLong(), bytes)
        val n64Mode = detectN64Swap(platformId, bytes)
        val md = MessageDigest.getInstance("MD5")
        val payload = if (skip > 0 && skip < bytes.size) bytes.copyOfRange(skip, bytes.size) else bytes
        if (n64Mode != 0) normalizeN64InPlace(payload, n64Mode)
        md.update(payload)
        return md.digest().toHexLower()
    }

    private fun hashStream(platformId: String, ext: String, totalLen: Long, rawStream: InputStream): String {
        val buffered = BufferedInputStream(rawStream, BUFFER_SIZE)
        buffered.mark(528)
        val header = ByteArray(16)
        val headRead = readFully(buffered, header, 0, header.size)
        if (headRead <= 0) return ""
        buffered.reset()

        val effectiveLen = if (totalLen > 0) totalLen else headRead.toLong()
        if (effectiveLen > MAX_HASH_BYTES) return ""

        val skip = headerSkip(platformId, ext, effectiveLen, header.copyOf(headRead))
        val n64Mode = detectN64Swap(platformId, header.copyOf(headRead))
        if (skip > 0) skipExact(buffered, skip.toLong())

        val md = MessageDigest.getInstance("MD5")
        val buf = ByteArray(BUFFER_SIZE)
        var totalHashed = 0L
        while (true) {
            val read = buffered.read(buf)
            if (read <= 0) break
            totalHashed += read
            if (totalHashed > MAX_HASH_BYTES) return ""
            if (n64Mode != 0) normalizeN64InPlace(buf, n64Mode, read)
            md.update(buf, 0, read)
        }
        return md.digest().toHexLower()
    }

    private fun ensureLoaded() {
        if (loaded) return
        synchronized(this) {
            if (loaded) return
            if (cacheFile.isFile) {
                runCatching {
                    cacheFile.readLines().forEach { line ->
                        val parts = line.split('\t')
                        if (parts.size == 3) {
                            val size = parts[1].toLongOrNull() ?: -1L
                            if (parts[0].isNotEmpty() && parts[2].isNotEmpty()) {
                                cache[parts[0]] = CachedHash(size, parts[2])
                            }
                        }
                    }
                }
            }
            loaded = true
        }
    }

    @Synchronized
    private fun saveCache() {
        runCatching {
            cacheFile.parentFile?.mkdirs()
            val tmp = File(cacheFile.parentFile, "${cacheFile.name}.tmp")
            tmp.writeText(
                cache.entries.joinToString("\n") { (uri, entry) ->
                    "$uri\t${entry.sizeBytes}\t${entry.raHash}"
                },
            )
            if (!tmp.renameTo(cacheFile)) {
                cacheFile.writeText(tmp.readText())
                tmp.delete()
            }
        }
    }

    private data class CachedHash(val sizeBytes: Long, val raHash: String)

    private companion object {
        const val MAX_HASH_BYTES: Long = 64L * 1024L * 1024L
        const val BUFFER_SIZE: Int = 65536
        val IGNORED_EXTS = setOf("txt", "md", "nfo", "jpg", "jpeg", "png", "webp", "xml", "json", "srm", "sav", "state")

        fun headerSkip(platformId: String, ext: String, totalLen: Long, header: ByteArray): Int {
            if (platformId == "nes" && ext in setOf("nes", "unf", "unif", "") && header.size >= 4) {
                if (header[0] == 0x4E.toByte() &&
                    header[1] == 0x45.toByte() &&
                    header[2] == 0x53.toByte() &&
                    header[3] == 0x1A.toByte()
                ) {
                    return 16
                }
            }
            if (platformId == "snes" && (totalLen % 1024L) == 512L && totalLen > 512L) {
                return 512
            }
            return 0
        }

        fun detectN64Swap(platformId: String, header: ByteArray): Int {
            if (platformId != "n64" || header.size < 4) return 0
            val b0 = header[0].toInt() and 0xFF
            val b1 = header[1].toInt() and 0xFF
            val b2 = header[2].toInt() and 0xFF
            val b3 = header[3].toInt() and 0xFF
            if (b0 == 0x37 && b1 == 0x80 && b2 == 0x40 && b3 == 0x12) return 1
            if (b0 == 0x40 && b1 == 0x12 && b2 == 0x37 && b3 == 0x80) return 2
            return 0
        }

        fun normalizeN64InPlace(chunk: ByteArray, swapMode: Int, len: Int = chunk.size) {
            if (swapMode == 1) {
                var i = 0
                while (i + 1 < len) {
                    val tmp = chunk[i]
                    chunk[i] = chunk[i + 1]
                    chunk[i + 1] = tmp
                    i += 2
                }
            } else if (swapMode == 2) {
                var i = 0
                while (i + 3 < len) {
                    val b0 = chunk[i]
                    val b1 = chunk[i + 1]
                    chunk[i] = chunk[i + 3]
                    chunk[i + 1] = chunk[i + 2]
                    chunk[i + 2] = b1
                    chunk[i + 3] = b0
                    i += 4
                }
            }
        }

        fun readFully(stream: InputStream, dest: ByteArray, offset: Int, length: Int): Int {
            var total = 0
            while (total < length) {
                val n = stream.read(dest, offset + total, length - total)
                if (n <= 0) break
                total += n
            }
            return total
        }

        fun skipExact(stream: InputStream, count: Long) {
            var remaining = count
            while (remaining > 0) {
                val skipped = stream.skip(remaining)
                if (skipped > 0) {
                    remaining -= skipped
                } else {
                    if (stream.read() < 0) break
                    remaining -= 1
                }
            }
        }

        fun readBounded(stream: InputStream, maxBytes: Int): ByteArray? {
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(16384)
            var total = 0
            while (true) {
                val n = stream.read(buf)
                if (n <= 0) break
                total += n
                if (total > maxBytes) return null
                out.write(buf, 0, n)
            }
            return out.toByteArray()
        }

        fun ByteArray.toHexLower(): String = joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }
}
