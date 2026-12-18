// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.util.Log
import app.cartouche.android.art.LabelFailure
import app.cartouche.android.launch.LaunchFailure
import app.cartouche.core.platforms.LaunchError
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Payload
import app.cartouche.wire.Wired
import app.cartouche.wire.failed
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.filterIsInstance
import arrow.core.toOption
import org.godotengine.godot.Dictionary
import kotlin.time.Duration
import kotlin.time.TimeSource

internal const val ANSWERED_SIGNAL = app.cartouche.wire.ANSWERED_SIGNAL
internal const val ART_SIGNAL = app.cartouche.wire.ART_SIGNAL
internal const val ART_PROGRESS_SIGNAL = app.cartouche.wire.ART_PROGRESS_SIGNAL
internal const val VARIANT_SIGNAL = app.cartouche.wire.VARIANT_SIGNAL
internal const val BATTERY_SIGNAL = app.cartouche.wire.BATTERY_SIGNAL
internal const val SERVER_SIGNAL = app.cartouche.wire.SERVER_SIGNAL
internal const val SERVER_LINK_SIGNAL = app.cartouche.wire.SERVER_LINK_SIGNAL
internal const val SERVER_PROGRESS_SIGNAL = app.cartouche.wire.SERVER_PROGRESS_SIGNAL
internal const val SERVER_SHELF_SIGNAL = app.cartouche.wire.SERVER_SHELF_SIGNAL
internal const val SERVER_ARRIVALS_SIGNAL = app.cartouche.wire.SERVER_ARRIVALS_SIGNAL
internal const val SERVER_ART_SIGNAL = app.cartouche.wire.SERVER_ART_SIGNAL

internal const val TAG = "Cartouche"

/** One `area: detail` line in the debug log; release builds skip [detail]. */
internal inline fun trace(area: String, detail: () -> String) {
    if (BuildConfig.DEBUG) Log.i(TAG, "$area: ${detail()}")
}

internal inline fun <T> timed(area: String, describe: (T, Duration) -> String, block: () -> T): T {
    val started = TimeSource.Monotonic.markNow()
    return block().also { result -> trace(area) { describe(result, started.elapsedNow()) } }
}

internal val wireJson = app.cartouche.wire.wireJson

internal inline fun <reified T> jsonOf(value: T): String = app.cartouche.wire.jsonOf(value)

internal inline fun <reified T : Wired> payload(value: T): Payload = app.cartouche.wire.payload(value)

internal fun answered(requestId: Int, revision: Option<Int>, result: arrow.core.Either<Failed, Payload>): String =
    app.cartouche.wire.answered(requestId, revision, result)

/**
 * Where unexpected exceptions stop: logged, answered as a failure. Their class and frames only: a message may hold a
 * URL with the credentials.
 */
internal fun unexpected(e: Throwable): Failed {
    Log.e(TAG, "Unexpected failure: ${e.javaClass.name}\n" + e.stackTrace.joinToString("\n") { "\tat $it" })
    return Failed(Code.UNEXPECTED, e.javaClass.name)
}

internal fun invalid(detail: String): Failed = app.cartouche.wire.invalid(detail)

internal val LaunchFailure.failed: Failed
    get() =
        Failed(
            when (this) {
                is LaunchFailure.Rejected ->
                    when (error) {
                        is LaunchError.UnknownPlayer -> Code.UNKNOWN_PLAYER
                        is LaunchError.UnsupportedFile -> Code.UNSUPPORTED_FILE
                        is LaunchError.InvalidTemplate -> Code.INVALID_TEMPLATE
                    }
                is LaunchFailure.NotInstalled -> Code.NOT_INSTALLED
                is LaunchFailure.ActivityNotFound -> Code.ACTIVITY_NOT_FOUND
                is LaunchFailure.PermissionDenied -> Code.PERMISSION_DENIED
                is LaunchFailure.NoPlayer -> Code.NO_PLAYER
                is LaunchFailure.GameMissing -> Code.GAME_MISSING
                LaunchFailure.TooLate -> Code.TOO_LATE
            },
            message,
        )

internal val LabelFailure.failed: Failed
    get() =
        when (this) {
            LabelFailure.NotDownloaded -> Failed(Code.NO_IMAGE, "The image is not downloaded")
            LabelFailure.NotPicked -> Failed(Code.NO_IMAGE, "No picture is being framed")
            is LabelFailure.Unreadable -> Failed(Code.UNREADABLE_IMAGE, "The picture cannot be read: $reason")
            is LabelFailure.Library -> failure.failed
            is LabelFailure.Storage -> failure.failed
        }

/** The String under [key] of a request from GDScript; none when it is absent or of another type. */
internal fun Dictionary.text(key: String): Option<String> = this[key].toOption().filterIsInstance<String>()

/** GDScript ints arrive as Long. */
internal fun Dictionary.integer(key: String): Option<Int> = this[key].toOption().flatMap { value ->
    when (value) {
        is Long -> Some(value).filter { it in Int.MIN_VALUE..Int.MAX_VALUE }.map(Long::toInt)
        is Int -> Some(value)
        else -> None
    }
}
