// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationStrategy
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.StructureKind
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.descriptors.element
import kotlinx.serialization.descriptors.elementNames
import kotlinx.serialization.encoding.CompositeEncoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.serializer

internal const val ANSWERED_SIGNAL = "answered"
internal const val ART_SIGNAL = "art_changed"
internal const val ART_PROGRESS_SIGNAL = "art_progress"
internal const val VARIANT_SIGNAL = "label_variant_downloaded"
internal const val BATTERY_SIGNAL = "battery_changed"
internal const val SERVER_SIGNAL = "server_downloads"
internal const val SERVER_LINK_SIGNAL = "server_link_changed"
internal const val SERVER_PROGRESS_SIGNAL = "server_progress"
internal const val SERVER_SHELF_SIGNAL = "server_shelf_changed"
internal const val SERVER_ARRIVALS_SIGNAL = "server_arrivals_changed"
internal const val SERVER_ART_SIGNAL = "server_art"
internal const val AWAY_SIGNAL = "away_changed"

internal val wireJson = Json { encodeDefaults = false }

internal inline fun <reified T> jsonOf(value: T): String = wireJson.encodeToString(serializer<T>(), value)

internal interface Wired

internal class Payload private constructor(private val write: (Envelope) -> String) {
    fun encode(envelope: Envelope): String = write(envelope)

    companion object {
        val NONE: Payload = of(Unit.serializer(), Unit)

        fun <T> of(serializer: KSerializer<T>, value: T): Payload {
            val fields = serializer.descriptor
            require(fields.kind == StructureKind.CLASS || fields.kind == StructureKind.OBJECT) { "${fields.serialName} is no object" }
            require(fields.elementNames.none(Envelope.KEYS::contains)) { "${fields.serialName} has a key of the envelope" }
            return Payload { envelope -> wireJson.encodeToString(envelope.around(serializer), value) }
        }
    }
}

internal inline fun <reified T : Wired> payload(value: T): Payload = Payload.of(serializer<T>(), value)

internal class Envelope(private val requestId: Int, private val revision: Option<Int>, private val ok: Boolean) {
    fun <T> around(payload: SerializationStrategy<T>): SerializationStrategy<T> = object : SerializationStrategy<T> {
        override val descriptor: SerialDescriptor = payload.descriptor

        override fun serialize(encoder: Encoder, value: T) = payload.serialize(
            object : Encoder by encoder {
                override fun beginStructure(descriptor: SerialDescriptor): CompositeEncoder = encoder.beginStructure(descriptor).apply {
                    encodeIntElement(FIELDS, 0, requestId)
                    revision.onSome { encodeIntElement(FIELDS, 1, it) }
                    encodeBooleanElement(FIELDS, 2, ok)
                }
            },
            value,
        )
    }

    companion object {
        private val FIELDS =
            buildClassSerialDescriptor("Envelope") {
                element<Int>("request_id")
                element<Int>("revision")
                element<Boolean>("ok")
            }

        val KEYS: Set<String> = FIELDS.elementNames.toSet()
    }
}

@Serializable
internal class Failed(val code: Code, val detail: String) : Wired

@Serializable
internal enum class Code {
    @SerialName("cancelled")
    CANCELLED,

    @SerialName("no_activity")
    NO_ACTIVITY,

    @SerialName("invalid_request")
    INVALID_REQUEST,

    @SerialName("unknown_player")
    UNKNOWN_PLAYER,

    @SerialName("unsupported_file")
    UNSUPPORTED_FILE,

    @SerialName("invalid_template")
    INVALID_TEMPLATE,

    @SerialName("not_installed")
    NOT_INSTALLED,

    @SerialName("no_player")
    NO_PLAYER,

    @SerialName("game_missing")
    GAME_MISSING,

    @SerialName("too_late")
    TOO_LATE,

    @SerialName("unknown_platform")
    UNKNOWN_PLATFORM,

    @SerialName("unknown_variant")
    UNKNOWN_VARIANT,

    @SerialName("coming_console")
    COMING_CONSOLE,

    @SerialName("not_in_library")
    NOT_IN_LIBRARY,

    @SerialName("gap_out_of_range")
    GAP_OUT_OF_RANGE,

    @SerialName("unknown_game")
    UNKNOWN_GAME,

    @SerialName("no_folder")
    NO_FOLDER,

    @SerialName("no_icon")
    NO_ICON,

    @SerialName("activity_not_found")
    ACTIVITY_NOT_FOUND,

    @SerialName("permission_denied")
    PERMISSION_DENIED,

    @SerialName("folder_unavailable")
    FOLDER_UNAVAILABLE,

    @SerialName("too_many_files")
    TOO_MANY_FILES,

    @SerialName("no_image")
    NO_IMAGE,

    @SerialName("unreadable_image")
    UNREADABLE_IMAGE,

    @SerialName("unexpected")
    UNEXPECTED,

    @SerialName("bad_address")
    BAD_ADDRESS,
}

internal class Failure(val code: Code, val detail: String)

internal fun Either<Failure, Payload>.encodeAnswer(requestId: Int, revision: Option<Int> = None): String = fold(
    { failure -> payload(Failed(failure.code, failure.detail)).encode(Envelope(requestId, revision, ok = false)) },
    { ok -> ok.encode(Envelope(requestId, revision, ok = true)) },
)
