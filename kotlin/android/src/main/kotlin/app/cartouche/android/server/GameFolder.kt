// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.system.ErrnoException
import android.system.OsConstants
import app.cartouche.android.storage.long
import app.cartouche.android.storage.providerFailure
import app.cartouche.android.storage.queryAll
import app.cartouche.android.storage.rows
import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.server.TransferFailure
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.raise.Raise
import arrow.core.raise.catch
import arrow.core.raise.either
import arrow.core.recover
import arrow.core.toOption
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/**
 * A console's folder, as a download writes into it: only files it creates, never one of the player's. Every call is
 * IPC with the documents provider: on the download's thread only.
 */
internal interface GameFolder {
    /** The files and folders in [folder] itself by their names, lower-case: FAT and exFAT storage take two names alike in case as one. */
    fun children(folder: ContentUri): Either<TransferFailure, Map<String, ContentUri>>

    /** A new empty file [name] in [folder]; a name the provider changed (one taken meanwhile) is no file of the download. */
    fun create(folder: ContentUri, name: FileName): Either<TransferFailure, ContentUri>

    /** [document]'s size; none once it is gone (deleted or moved by someone else). */
    fun size(document: ContentUri): Either<TransferFailure, Option<Long>>

    /** [document] to write from its end, or from its start when [fresh], emptied first. */
    fun write(document: ContentUri, fresh: Boolean): Either<TransferFailure, OutputStream>

    fun read(document: ContentUri): Either<TransferFailure, InputStream>

    /** [document] named [name]; a name the provider changed (one taken meanwhile) is undone, and the name said taken. */
    fun rename(document: ContentUri, name: FileName): Either<TransferFailure, ContentUri>

    fun delete(document: ContentUri): Either<TransferFailure, Unit>

    /** The folder [document] is in, when its provider tells. */
    fun parent(document: ContentUri): Option<ContentUri>

    /** The bytes free on [folder]'s storage, when its provider tells. */
    fun free(folder: ContentUri): Option<Long>
}

/** What a failed write means: storage full ([needed] bytes still to write), else the folder no longer writable. */
internal fun IOException.writeFailure(needed: Long): TransferFailure =
    if ((cause as? ErrnoException)?.errno == OsConstants.ENOSPC) TransferFailure.DiskFull(needed) else TransferFailure.NoWriteAccess

/** A console's folder through its documents provider, with the write access the player gave for it. */
internal class DocumentsGameFolder(private val context: Context) : GameFolder {
    private val resolver get() = context.contentResolver

    override fun children(folder: ContentUri): Either<TransferFailure, Map<String, ContentUri>> = guard {
        val tree = Uri.parse(folder.value)
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, ownId(tree))
        // A listing cut short would take a download's file for one the player deleted: it is a failure.
        query(children, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_DOCUMENT_ID).use { cursor ->
            listed(cursor) {
                it.text(Document.COLUMN_DISPLAY_NAME).lowercase() to
                    contentUri(DocumentsContract.buildDocumentUriUsingTree(tree, it.text(Document.COLUMN_DOCUMENT_ID)))
            }.toMap()
        }
    }

    override fun create(folder: ContentUri, name: FileName): Either<TransferFailure, ContentUri> = guard {
        val tree = Uri.parse(folder.value)
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, ownId(tree))
        val created =
            DocumentsContract.createDocument(resolver, parent, MIME, name.value).toOption().getOrElse {
                raise(TransferFailure.NoWriteAccess)
            }
        if (nameOf(created) != name.value) {
            DocumentsContract.deleteDocument(resolver, created)
            raise(TransferFailure.NameTaken(name))
        }
        contentUri(created)
    }

    override fun size(document: ContentUri): Either<TransferFailure, Option<Long>> = orGone(document, None) {
        query(Uri.parse(document.value), Document.COLUMN_SIZE).use {
            if (it.moveToFirst()) Some(it.number(Document.COLUMN_SIZE).getOrElse { 0L }) else raise(TransferFailure.NoWriteAccess)
        }
    }

    override fun write(document: ContentUri, fresh: Boolean): Either<TransferFailure, OutputStream> = guard {
        resolver.openOutputStream(Uri.parse(document.value), if (fresh) "wt" else "wa").toOption().getOrElse {
            raise(TransferFailure.NoWriteAccess)
        }
    }

    override fun read(document: ContentUri): Either<TransferFailure, InputStream> = guard {
        resolver.openInputStream(Uri.parse(document.value)).toOption().getOrElse { raise(TransferFailure.NoWriteAccess) }
    }

    override fun rename(document: ContentUri, name: FileName): Either<TransferFailure, ContentUri> = guard {
        val before = Uri.parse(document.value)
        val formerName = nameOf(before)
        val renamed = DocumentsContract.renameDocument(resolver, before, name.value).toOption().getOrElse { before }
        if (nameOf(renamed) != name.value) {
            DocumentsContract.renameDocument(resolver, renamed, formerName)
            raise(TransferFailure.NameTaken(name))
        }
        contentUri(renamed)
    }

    override fun parent(document: ContentUri): Option<ContentUri> = guard {
        val uri = Uri.parse(document.value)
        // The ids from the tree's root down to the document: the one before it is its folder's.
        DocumentsContract.findDocumentPath(resolver, uri).toOption().map { it.path }.filter { it.size >= 2 }.map { path ->
            contentUri(DocumentsContract.buildDocumentUriUsingTree(uri, path[path.size - 2]))
        }
    }.getOrElse { None }

    /** A folder's own document id: the tree's root for a tree as granted, a folder inside it for one of its documents. */
    private fun ownId(folder: Uri): String {
        val inside = DocumentsContract.isDocumentUri(context, folder)
        return if (inside) DocumentsContract.getDocumentId(folder) else DocumentsContract.getTreeDocumentId(folder)
    }

    /** A document already gone is deleted. */
    override fun delete(document: ContentUri): Either<TransferFailure, Unit> = orGone(document, Unit) {
        DocumentsContract.deleteDocument(resolver, Uri.parse(document.value))
    }

    override fun free(folder: ContentUri): Option<Long> = guard {
        val tree = Uri.parse(folder.value)
        val treeId = DocumentsContract.getTreeDocumentId(tree)
        // The root holding the folder is the one whose own document its id starts with (`primary:` for `primary:ROMs/ps2`).
        query(DocumentsContract.buildRootsUri(tree.authority), Root.COLUMN_DOCUMENT_ID, Root.COLUMN_AVAILABLE_BYTES).use { cursor ->
            listed(cursor) { it.text(Root.COLUMN_DOCUMENT_ID) to it.number(Root.COLUMN_AVAILABLE_BYTES) }
                .filter { (root, _) -> root.isNotEmpty() && treeId.startsWith(root) }
                .maxByOrNull { it.first.length }
                .toOption()
                .flatMap { it.second }
        }
    }.getOrElse { None }

    private fun Raise<TransferFailure>.nameOf(document: Uri): String =
        query(document, Document.COLUMN_DISPLAY_NAME).use { if (it.moveToFirst()) it.text(Document.COLUMN_DISPLAY_NAME) else "" }

    // By name: a provider may answer more columns than asked, in its own order.
    private fun Cursor.text(column: String): String = getString(getColumnIndexOrThrow(column)).orEmpty()

    private fun Cursor.number(column: String): Option<Long> = long(getColumnIndexOrThrow(column))

    private fun Raise<TransferFailure>.query(uri: Uri, vararg columns: String): Cursor =
        resolver.queryAll(uri, *columns).getOrElse { raise(TransferFailure.NoWriteAccess) }

    private fun <T> Raise<TransferFailure>.listed(cursor: Cursor, row: (Cursor) -> T): List<T> =
        cursor.rows(row = row).getOrElse { raise(TransferFailure.NoWriteAccess) }

    private fun Raise<TransferFailure>.contentUri(uri: Uri): ContentUri =
        ContentUri.parse(uri.toString()).getOrElse { raise(TransferFailure.NoWriteAccess) }

    /**
     * Runs [block] on [document], or answers [gone] when it failed because the document is no longer in its folder: the
     * storage provider refuses a document deleted by someone else as it refuses one it may not touch (an
     * `IllegalArgumentException`, a `FileNotFoundException`, no row), and only the folder's own listing tells them apart.
     */
    private fun <T> orGone(document: ContentUri, gone: T, block: Raise<TransferFailure>.() -> T): Either<TransferFailure, T> =
        guard(block).recover { why ->
            val listed =
                guard {
                    val uri = Uri.parse(document.value)
                    val tree = DocumentsContract.buildTreeDocumentUri(uri.authority, DocumentsContract.getTreeDocumentId(uri))
                    DocumentsContract.getDocumentId(uri) in
                        children(contentUri(tree)).bind().values.map { DocumentsContract.getDocumentId(Uri.parse(it.value)) }
                }.bind()
            if (listed) raise(why) else gone
        }

    /**
     * Runs [block], mapping the documents provider's failures: storage full is said so, any other (the access taken
     * back, the folder or its storage gone) is the folder no longer writable. Anything else is a bug and propagates.
     */
    private fun <T> guard(block: Raise<TransferFailure>.() -> T): Either<TransferFailure, T> = either {
        catch({ block() }) { e: Exception ->
            when (e) {
                is IOException -> raise(e.writeFailure(needed = 0))
                is RuntimeException -> e.providerFailure().fold({ throw e }) { raise(TransferFailure.NoWriteAccess) }
                else -> throw e
            }
        }
    }

    private companion object {
        /** No extension added by the provider: the name given is the name kept. */
        const val MIME = "application/octet-stream"
    }
}
