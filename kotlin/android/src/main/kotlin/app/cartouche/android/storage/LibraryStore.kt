// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.storage

import app.cartouche.wire.storage.LibraryStore
import java.io.File

internal fun LibraryStore(file: File): LibraryStore = LibraryStore(AndroidAtomicTextFile(file))
