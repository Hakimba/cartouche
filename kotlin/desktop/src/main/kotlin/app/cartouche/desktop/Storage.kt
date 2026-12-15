// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.desktop

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.FilePath
import app.cartouche.core.files.ByteSource
import app.cartouche.core.files.FileFacts
import app.cartouche.core.files.FileReading
import app.cartouche.core.files.ReadFailure
import app.cartouche.core.files.Shell
import app.cartouche.core.library.FolderEntry
import app.cartouche.core.library.Library
import app.cartouche.core.library.LibraryError
import app.cartouche.core.library.LibraryFormat
import app.cartouche.core.library.ListedFile
import app.cartouche.core.library.StoredLibrary
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.storage.DocumentId
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.flatMap
import arrow.core.getOrElse
import arrow.core.left
import arrow.core.raise.catch
import arrow.core.raise.either
import arrow.core.right
import arrow.core.serialization.OptionSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.json.Json
import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption

internal sealed interface StorageFailure {
    data class Unavailable(val detail: String) : StorageFailure

    val message: String
        get() =
            when (this) {
                is Unavailable -> detail
            }
}

internal object AtomicStorage {
    fun writeBytes(file: File, bytes: ByteArray): Either<StorageFailure, Unit> = either {
        val parent = file.parentFile
        if (parent != null && !parent.exists() && !parent.mkdirs()) {
            raise(StorageFailure.Unavailable("Could not create ${parent.path}"))
        }
        val tmp = File(parent, ".${file.name}.tmp-${System.nanoTime()}")
        catch({
            tmp.writeBytes(bytes)
            try {
                Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            } catch (_: Exception) {
                Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
        }) { e: Exception ->
            tmp.delete()
            raise(StorageFailure.Unavailable(e.toString()))
        }
    }

    fun writeText(file: File, text: String): Either<StorageFailure, Unit> = writeBytes(file, text.encodeToByteArray())

    fun <E, T> readText(file: File, empty: T, unreadable: (String) -> E, decode: (String) -> Either<E, T>): Either<E, T> =
        if (!file.exists()) {
            empty.right()
        } else {
            Either.catch { file.readText() }.mapLeft { unreadable(it.toString()) }.flatMap(decode)
        }
}

internal class LibraryStore(private val file: File) {
    fun load(): Either<LibraryError, StoredLibrary> =
        AtomicStorage.readText(file, StoredLibrary(Library(), LibraryFormat.VERSION), LibraryError::Unreadable, LibraryFormat::decode)

    fun setAside(): Boolean = file.renameTo(File("${file.path}.unreadable-${System.currentTimeMillis()}"))

    fun save(library: Library): Either<StorageFailure, Unit> = AtomicStorage.writeText(file, LibraryFormat.encode(library))
}

internal class StateFile<T>(
    private val file: File,
    private val empty: T,
    private val decode: (String) -> Either<String, T>,
    private val encode: (T) -> String,
) {
    fun read(): T = AtomicStorage.readText(file, empty, { it }, decode).getOrElse { empty }

    fun write(value: T): Either<StorageFailure, Unit> = AtomicStorage.writeText(file, encode(value))
}

internal class FileByteSource(private val file: File) : ByteSource {
    override val size: Long = file.length()

    override fun read(offset: Long, length: Int): Either<ReadFailure, ByteArray> = Either
        .catch {
            RandomAccessFile(file, "r").use { raf ->
                raf.seek(offset)
                val buf = ByteArray(length)
                var total = 0
                while (total < length) {
                    val read = raf.read(buf, total, length - total)
                    if (read <= 0) break
                    total += read
                }
                if (total == length) buf else buf.copyOf(total)
            }
        }.mapLeft { ReadFailure(it.toString()) }
}

@Serializable
internal data class CachedFact(
    val mtimeMs: Long,
    val sizeBytes: Long,
    val serial: Option<String> = None,
    val crc32: Option<Long> = None,
    val shell: Shell = Shell.UNKNOWN,
) {
    fun toFacts(): FileFacts = when {
        serial is Some -> FileFacts.Serial(serial.value)
        crc32 is Some -> FileFacts.Print(crc32.value.toUInt(), shell)
        else -> FileFacts.Silent
    }

    companion object {
        fun of(mtimeMs: Long, sizeBytes: Long, facts: FileFacts): CachedFact = when (facts) {
            is FileFacts.Serial -> CachedFact(mtimeMs, sizeBytes, serial = Some(facts.code))
            is FileFacts.Print -> CachedFact(mtimeMs, sizeBytes, crc32 = Some(facts.crc32.toLong()), shell = facts.shell)
            FileFacts.Silent -> CachedFact(mtimeMs, sizeBytes)
        }
    }
}

@Serializable
internal data class FactsCache(val entries: Map<String, CachedFact> = emptyMap())

internal class FactsStore(private val file: File) {
    private val json = Json { ignoreUnknownKeys = true }
    private var cache: MutableMap<String, CachedFact> = load().entries.toMutableMap()

    private fun load(): FactsCache = AtomicStorage
        .readText(file, FactsCache(), { it }) { text ->
            Either.catch { json.decodeFromString<FactsCache>(text) }.mapLeft { it.toString() }
        }.getOrElse { FactsCache() }

    @Synchronized
    fun factsFor(platform: PlatformId, listed: ListedFile): Either<ReadFailure, FileFacts> {
        val filePath = listed.path.getOrElse { return FileFacts.Silent.right() }
        val diskFile = File(filePath.value)
        if (!diskFile.isFile) return FileFacts.Silent.right()
        if (!FileReading.reads(platform, listed.name)) return FileFacts.Silent.right()

        val mtime = diskFile.lastModified()
        val size = diskFile.length()
        val key = "${platform.value}:${diskFile.absolutePath}"
        val existing = cache[key]
        if (existing != null && existing.mtimeMs == mtime && existing.sizeBytes == size) {
            return existing.toFacts().right()
        }
        return FileReading.facts(platform, listed.name, FileByteSource(diskFile)).onRight { facts ->
            cache[key] = CachedFact.of(mtime, size, facts)
        }
    }

    @Synchronized
    fun save() {
        AtomicStorage.writeText(file, json.encodeToString(FactsCache(cache.toMap())))
    }

    @Synchronized
    fun removePlatform(platform: PlatformId) {
        val prefix = "${platform.value}:"
        cache.keys.removeAll { it.startsWith(prefix) }
    }
}

internal object DesktopFolders {
    fun childrenListing(rootPath: File): (Option<DocumentId>, Int) -> Either<StorageFailure, List<FolderEntry>> {
        val visited = HashSet<Path>()
        val rootReal = Either.catch { rootPath.toPath().toRealPath() }.getOrElse { rootPath.toPath() }
        visited.add(rootReal)
        return { folderId, atMost ->
            val dir = folderId.fold({ rootPath }) { File(it.value) }
            if (!dir.isDirectory) {
                StorageFailure.Unavailable("Folder not found: ${dir.path}").left()
            } else {
                Either
                    .catch {
                        val entries = ArrayList<FolderEntry>()
                        Files.newDirectoryStream(dir.toPath()).use { stream ->
                            for (child in stream) {
                                if (entries.size > atMost) break
                                val childFile = child.toFile()
                                val name = FileName(childFile.name)
                                if (Files.isDirectory(child)) {
                                    val real = child.toRealPath()
                                    if (visited.add(real)) {
                                        entries += FolderEntry.Folder(name, DocumentId(childFile.absolutePath))
                                    }
                                } else if (Files.isRegularFile(child)) {
                                    val abs = childFile.absolutePath
                                    val uri = ContentUri.parse("content://local$abs")
                                    if (uri is Some) {
                                        entries +=
                                            FolderEntry.File(
                                                ListedFile(
                                                    name,
                                                    uri.value,
                                                    Some(FilePath(abs)),
                                                    Some(childFile.length()),
                                                ),
                                            )
                                    }
                                }
                            }
                        }
                        entries
                    }.mapLeft { StorageFailure.Unavailable(it.toString()) }
            }
        }
    }
}
