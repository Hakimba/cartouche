// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.storage

import app.cartouche.wire.storage.FactsStore
import java.io.File

internal fun FactsStore(folder: File): FactsStore = FactsStore { platform -> AndroidAtomicTextFile(File(folder, "${platform.value}.tsv")) }
