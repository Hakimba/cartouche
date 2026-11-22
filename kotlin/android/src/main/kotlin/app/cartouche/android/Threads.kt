// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import java.util.concurrent.Executors

/**
 * [library] runs every library call one at a time, [planning] plans the art looks one at a time in order,
 * [finders] makes the search finders at the lowest priority, [variants] downloads a label chooser's images a few at a
 * time, [fileReads] reads a scan's game files a few at a time, [transfer] downloads the server's games side by side.
 */
internal class Threads(
    val scope: CoroutineScope,
    val library: CoroutineDispatcher,
    val planning: CoroutineDispatcher,
    val variants: CoroutineDispatcher,
    val fileReads: CoroutineDispatcher,
    val finders: CoroutineDispatcher,
    val transfer: CoroutineDispatcher = TRANSFER,
) {
    companion object {
        /**
         * Each download, and one stopped while it waits for its server, may hold a thread in a blocking call: they take
         * threads of the shared pool as they need them, and the folders' changes are ordered by their lock, never by a
         * count of threads that a stalled server could use up.
         */
        val TRANSFER: CoroutineDispatcher = Dispatchers.IO

        /** The variant downloads at once, and so the decodes of their images the chooser may hold. */
        const val VARIANT_DOWNLOADS = 3

        /** An SD card answers sooner with a few reads waiting than with one. */
        const val FILE_READS = 3

        fun create(): Threads = Threads(
            // A failure no operation stops is logged, and ends only its own coroutine.
            CoroutineScope(SupervisorJob() + Dispatchers.IO + CoroutineExceptionHandler { _, e -> unexpected(e) }),
            Dispatchers.IO.limitedParallelism(1),
            Dispatchers.IO.limitedParallelism(1),
            Dispatchers.IO.limitedParallelism(VARIANT_DOWNLOADS),
            Dispatchers.IO.limitedParallelism(FILE_READS),
            Executors
                .newSingleThreadExecutor { Thread(it, "finders").apply { priority = Thread.MIN_PRIORITY } }
                .asCoroutineDispatcher(),
        )
    }
}
