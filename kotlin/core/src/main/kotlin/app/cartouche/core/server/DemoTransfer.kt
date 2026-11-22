// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

/**
 * [downloads] going on by themselves, without a server, for the demo: every [TICK_MS] each game downloading goes [STEP]
 * further, a download lasting four seconds; a game of [failing] fails half-way the first time, and downloads when asked
 * again. Ticked with `putsIn`, a game downloaded goes in its games at once.
 */
public data class DemoTransfer(val downloads: Downloads, val failing: Set<ServerKey> = emptySet()) {
    public fun ticked(putsIn: Boolean = false): DemoTransfer = downloads.underWay.fold(this) { demo, key -> demo.ticked(key, putsIn) }

    private fun ticked(key: ServerKey, putsIn: Boolean): DemoTransfer = if (key in failing &&
        downloads.doneOf(key).value + STEP >= FAILS_AT
    ) {
        DemoTransfer(downloads.failed(key, TransferFailure.NetworkLost), failing - key)
    } else {
        copy(downloads = downloads.progressed(key, STEP).let { if (putsIn) it.putIn(key) else it })
    }

    public companion object {
        public const val TICK_MS: Long = 80
        public const val STEP: Int = 2
        public const val FAILS_AT: Int = 60
    }
}
