// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import android.Manifest
import android.content.pm.ProviderInfo
import android.database.Cursor
import android.database.CursorWrapper
import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import app.cartouche.core.ContentUri
import app.cartouche.core.uri
import arrow.core.None
import arrow.core.Option
import org.robolectric.Robolectric
import java.io.File
import java.io.FileNotFoundException

/**
 * A documents provider over a real folder, as the device's storage provider behaves for a download: a document's id is
 * its path from [root] (`root` for the folder itself), a name already taken gets a number on create and rename, and
 * the room left is [free]. A document gone fails every call on it with an `IllegalArgumentException`, as the device's
 * storage provider does; [refusing] fails every call with its exception, as an access taken back or a provider's
 * failure; a listing [cut] ends after its first row, as when the provider dies meanwhile. Installed with
 * [installDirectory]; the Android types it overrides are nullable, as the framework declares them.
 */
internal class DirectoryDocuments : DocumentsProvider() {
    var root: File = File("")
    var free: Long = Long.MAX_VALUE
    var refusing: Option<RuntimeException> = None
    var cut = false

    override fun onCreate(): Boolean = true

    override fun queryRoots(projection: Array<out String>?): Cursor =
        MatrixCursor(arrayOf(Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_AVAILABLE_BYTES)).apply {
            addRow(arrayOf<Any>("root", "root", free))
        }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor = rows(listOf(documentId))

    override fun queryChildDocuments(parentDocumentId: String, projection: Array<out String>?, sortOrder: String?): Cursor = allowed {
        val listing =
            rows(
                file(parentDocumentId).list().orEmpty().sorted().map {
                    if (parentDocumentId ==
                        ROOT
                    ) {
                        it
                    } else {
                        "$parentDocumentId/$it"
                    }
                },
            )
        if (cut) {
            object : CursorWrapper(listing) {
                override fun moveToNext(): Boolean = position < 0 && super.moveToNext()
            }
        } else {
            listing
        }
    }

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor =
        ParcelFileDescriptor.open(file(documentId), ParcelFileDescriptor.parseMode(mode))

    override fun createDocument(parentDocumentId: String, mimeType: String, displayName: String): String {
        val created = unique(file(parentDocumentId), displayName).apply { createNewFile() }
        return created.relativeTo(root).path
    }

    override fun renameDocument(documentId: String, displayName: String): String {
        val before = file(documentId)
        val after = unique(before.parentFile ?: root, displayName)
        if (!before.renameTo(after)) throw FileNotFoundException(documentId)
        return after.relativeTo(root).path
    }

    override fun deleteDocument(documentId: String) {
        if (!file(documentId).delete()) throw FileNotFoundException(documentId)
    }

    // Asked before every call on a document of the tree: the device's provider looks the file up, and fails when it is gone.
    override fun isChildDocument(parentDocumentId: String?, documentId: String?): Boolean = allowed {
        if (!file(documentId.orEmpty()).exists()) throw IllegalArgumentException("Missing file for $documentId")
        true
    }

    private fun <T> allowed(block: () -> T): T = refusing.fold(block) { throw it }

    private fun file(id: String) = if (id == ROOT) root else File(root, id)

    /** [name] in [folder], or the first of `name (1)`, `name (2)`… not taken, as `FileUtils.buildUniqueFile` does. */
    private fun unique(folder: File, name: String): File =
        generateSequence(0) { it + 1 }.map { File(folder, if (it == 0) name else "$name ($it)") }.first { !it.exists() }

    private fun rows(ids: List<String>): Cursor = MatrixCursor(
        arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE),
    ).apply {
        ids.map { it to file(it) }.filter { it.second.exists() }.forEach { (id, file) ->
            addRow(
                arrayOf<Any>(
                    id,
                    file.name,
                    if (file.isDirectory) Document.MIME_TYPE_DIR else "application/octet-stream",
                    file.length(),
                ),
            )
        }
    }

    companion object {
        const val AUTHORITY = "app.cartouche.test.directory"
        const val ROOT = "root"

        /** The folder the provider serves, as the picker grants it. */
        val TREE: ContentUri = uri("content://$AUTHORITY/tree/$ROOT")
    }
}

/** Replaces the provider serving [DirectoryDocuments.AUTHORITY] with one over [root]; answers it. */
internal fun installDirectory(root: File): DirectoryDocuments {
    val info =
        ProviderInfo().apply {
            authority = DirectoryDocuments.AUTHORITY
            exported = true
            grantUriPermissions = true
            readPermission = Manifest.permission.MANAGE_DOCUMENTS
            writePermission = Manifest.permission.MANAGE_DOCUMENTS
        }
    return Robolectric.buildContentProvider(DirectoryDocuments::class.java).create(info).get().also { it.root = root.apply { mkdirs() } }
}
