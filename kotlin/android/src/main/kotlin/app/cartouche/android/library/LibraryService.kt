// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.library

import app.cartouche.android.Threads
import app.cartouche.android.library.LibraryService
import app.cartouche.android.storage.AndroidAtomicTextFile
import app.cartouche.android.storage.Folders
import app.cartouche.android.trace
import app.cartouche.core.search.Finders
import app.cartouche.wire.library.LibraryService
import app.cartouche.wire.storage.FactsStore
import app.cartouche.wire.storage.LibraryStore
import kotlinx.coroutines.CoroutineDispatcher
import java.io.File

internal fun LibraryService(
    store: LibraryStore,
    selectionFile: File,
    arrivalsFile: File,
    folders: Folders,
    facts: FactsStore,
    fileReads: CoroutineDispatcher,
    prepare: (Finders) -> Unit = {},
): LibraryService = app.cartouche.wire.library.LibraryService(
    store = store,
    selectionFile = AndroidAtomicTextFile(selectionFile),
    arrivalsFile = AndroidAtomicTextFile(arrivalsFile),
    folders = folders,
    facts = facts,
    fileReads = fileReads,
    fileReadConcurrency = Threads.FILE_READS,
    trace = ::trace,
    prepare = prepare,
)

/** Which library the app shows: the user's, or a made-up one (debug builds) whose art is never looked for. */
internal sealed interface Shown {
    val service: LibraryService

    class Users(service: Lazy<LibraryService>) : Shown {
        override val service by service
    }

    class Demo(override val service: LibraryService) : Shown
}
