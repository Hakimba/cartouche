// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.core.server.DemoTransfer
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.Percent
import app.cartouche.core.server.ServerKey
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch

/**
 * The demo's made-up server downloading by itself ([DemoTransfer]): what the player asks changes it at once; while games
 * download, they go on every [DemoTransfer.TICK_MS], each step told to [progressed], each change of state to [told];
 * one downloaded goes in by itself when [putsIn]. Nothing ticks while nothing downloads.
 */
internal class DemoDownloads(
    scope: CoroutineScope,
    private val putsIn: () -> Boolean,
    private val progressed: (ServerKey, Percent) -> Unit,
    private val told: (Downloads) -> Unit,
) {
    private val state = MutableStateFlow(DemoTransfer(Downloads()))

    val now: Downloads get() = state.value.downloads

    init {
        scope.launch {
            // A new game starting as one ends keeps the same loop: only the end of the last one stops it.
            state.map { it.downloads.running }.distinctUntilChanged().collectLatest { running ->
                while (running) {
                    delay(DemoTransfer.TICK_MS)
                    val before = state.value.downloads
                    val after = state.updateAndGet { it.ticked(putsIn()) }.downloads
                    if (after.onlyFurther(before)) after.furtherThan(before).forEach(progressed) else told(after)
                }
            }
        }
    }

    fun start(transfer: DemoTransfer) {
        state.value = transfer
    }

    fun change(how: (Downloads) -> Downloads): Downloads = state.updateAndGet { it.copy(downloads = how(it.downloads)) }.downloads
}
