// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.storage

import app.cartouche.core.storage.StateUnreadable
import app.cartouche.wire.storage.StateFile
import arrow.core.Either
import java.io.File

internal fun <T> StateFile(
    file: File,
    empty: T,
    decode: (String) -> Either<StateUnreadable, T>,
    encode: (T) -> String,
    unreadable: (StateUnreadable) -> Unit = {},
): StateFile<T> = StateFile(AndroidAtomicTextFile(file), empty, decode, encode, unreadable)
