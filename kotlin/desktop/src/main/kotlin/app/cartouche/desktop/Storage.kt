// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.FilePath
import app.cartouche.core.files.ByteSource
import app.cartouche.core.files.FileFacts
import app.cartouche.core.files.FileReading
import app.cartouche.core.files.ReadFailure
import app.cartouche.core.library.DataFolders
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.FolderEntry
import app.cartouche.core.library.FolderWalk
import app.cartouche.core.library.ListedFile
import app.cartouche.core.library.WalkFailure
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.storage.DocumentId
import app.cartouche.core.storage.StateUnreadable
import app.cartouche.wire.storage.AtomicTextFile
import app.cartouche.wire.storage.FactsStore
import app.cartouche.wire.storage.FolderListing
import app.cartouche.wire.storage.FolderSource
import app.cartouche.wire.storage.LibraryStore
import app.cartouche.wire.storage.StateFile
import app.cartouche.wire.storage.StorageFailure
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
import arrow.core.toOption
import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.util.concurrent.atomic.AtomicLong

/** [AtomicTextFile] backed by [File] and atomic `Files.move`. */
internal class FileAtomicTextFile(private val file: File) : AtomicTextFile {
    override fun write(text: String): Either<StorageFailure, Unit> = AtomicStorage.writeText(file, text)

    override fun <E, T> read(empty: T, unreadable: (String) -> E, decode: (String) -> Either<E, T>): Either<E, T> =
        AtomicStorage.readText(file, empty, unreadable, decode)

    override fun ensureParent() {
        file.parentFile.toOption().onSome { it.mkdirs() }
    }

    override fun delete() {
        file.delete()
    }

    override fun setAside(): Boolean = file.renameTo(File("${file.path}.unreadable-${System.currentTimeMillis()}"))
}

internal object AtomicStorage {
    fun writeBytes(file: File, bytes: ByteArray): Either<StorageFailure, Unit> = either {
        val parent = file.parentFile.toOption()
        parent.onSome { dir ->
            if (!dir.exists() && !dir.mkdirs()) {
                raise(StorageFailure.Unavailable("Could not create ${dir.path}"))
            }
        }
        val tmpName = ".${file.name}.tmp-${System.nanoTime()}"
        val tmp = parent.fold({ File(tmpName) }) { File(it, tmpName) }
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

internal fun LibraryStore(file: File): LibraryStore = LibraryStore(FileAtomicTextFile(file))

internal fun FactsStore(folder: File): FactsStore = FactsStore { platform -> FileAtomicTextFile(File(folder, "${platform.value}.tsv")) }

internal fun <T> StateFile(file: File, empty: T, decode: (String) -> Either<StateUnreadable, T>, encode: (T) -> String): StateFile<T> =
    StateFile(FileAtomicTextFile(file), empty, decode, encode)

internal class FileByteSource(private val file: File, private val counter: Option<AtomicLong> = None) : ByteSource {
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
                counter.onSome { it.addAndGet(total.toLong()) }
                if (total == length) buf else buf.copyOf(total)
            }
        }.mapLeft { ReadFailure(it.toString()) }
}

internal class DesktopFolders : FolderSource {
    override val bytesRead: AtomicLong = AtomicLong()

    override fun files(tree: ContentUri, depth: FolderDepth, dataFolders: DataFolders): Either<WalkFailure<StorageFailure>, FolderListing> {
        val rawPath = tree.value.removePrefix("content://local")
        val rootPath = File(rawPath)
        val modified = HashMap<ContentUri, Long>()
        return FolderWalk
            .files(depth, dataFolders, children = childrenListing(rootPath, Some(modified)))
            .map { FolderListing(it, modified) }
    }

    override fun facts(platform: PlatformId, file: ListedFile): Either<StorageFailure, FileFacts> {
        val path = file.path.getOrElse { return FileFacts.Silent.right() }
        val diskFile = File(path.value)
        if (!diskFile.isFile) return StorageFailure.Unavailable("File not found: ${diskFile.path}").left()
        return FileReading
            .facts(platform, file.name, FileByteSource(diskFile, Some(bytesRead)))
            .mapLeft { StorageFailure.Unavailable(it.detail) }
    }

    companion object {
        fun childrenListing(
            rootPath: File,
            modified: Option<MutableMap<ContentUri, Long>> = None,
        ): (Option<DocumentId>, Int) -> Either<StorageFailure, List<FolderEntry>> {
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
                                        Either.catch { child.toRealPath() }.onRight { real ->
                                            if (visited.add(real)) {
                                                entries += FolderEntry.Folder(name, DocumentId(childFile.absolutePath))
                                            }
                                        }
                                    } else if (Files.isRegularFile(child)) {
                                        val abs = childFile.absolutePath
                                        val uri = ContentUri.parse("content://local$abs")
                                        if (uri is Some) {
                                            modified.onSome { it[uri.value] = childFile.lastModified() }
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
}
