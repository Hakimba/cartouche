// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.core.server

import app.cartouche.core.FileName
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.flatMap
import arrow.core.getOrElse
import arrow.core.raise.Raise
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.raise.option
import arrow.core.right
import arrow.core.serialization.OptionSerializer
import arrow.core.toOption
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

/** A request to the server, as values: the plugin sends it, the desktop could as well. */
public data class ServerCall(
    val path: String,
    val query: List<Pair<String, String>> = emptyList(),
    /** A JSON body, sent with a POST. */
    val body: Option<String> = None,
    /** Whether the server's token goes with it: the pairing's calls are made before there is one. */
    val signed: Boolean = true,
    /** A file sent as a form's field, POSTed as `multipart/form-data`: a save sent to the server. */
    val upload: Option<Upload> = None,
)

/** A game of the server played once: its [rom], from [start] to [end] (ISO instants), [durationMs] long. */
@Serializable
public data class PlaySession(val rom: Long, val start: String, val end: String, val durationMs: Long)

/** A file sent with a [ServerCall]: the form's [field], the file's [name] and its [bytes]. */
public class Upload(public val field: String, public val name: String, public val bytes: ByteArray)

/**
 * A version of a game's save on the server, as RomM lists it: its [id], the server game it is of ([rom]), its file's
 * [name], when it was [updated] (RomM's ISO date), its content's [hash] when RomM tells it, the [emulator] it was made
 * with and the device that made it ([origin]), when known.
 */
public data class RommSave(
    val id: Long,
    val rom: Long,
    val name: String,
    val updated: String,
    val hash: Option<Md5>,
    val emulator: Option<String>,
    val origin: Option<String>,
)

/** The server's answer to a [ServerCall]: its status and its body's text. */
public data class ServerReply(val status: Int, val body: String)

/** Why an answer of the server could not be taken. */
public sealed interface ServerFailure {
    /** The server could not be reached, or did not answer in time; [reason] names the failure's class only. */
    public data class Unreachable(val reason: String) : ServerFailure

    /** The server no longer takes the token (401 or 403): the device is to be paired again. */
    public data object Unpaired : ServerFailure

    /** Any other status than the one expected. */
    public data class Refused(val status: Int) : ServerFailure

    /** A body that is not what RomM answers: another server, or a version that changed what it sends. */
    public data class Unreadable(val what: String) : ServerFailure
}

/** What `/api/heartbeat` tells: RomM's [version], and whether it still waits for its first user to be made. */
public data class Heartbeat(val version: String, val settingUp: Boolean)

/** A console of the server: RomM's [id] for it, its [slug] (the console's name in RomM, not its folder's), its [name] and how many [games] it holds. */
@Serializable
public data class RommPlatform(val id: Long, val slug: String, val name: String, val games: Int)

/**
 * A game of the server as its list gives it: its [id], its console's [platform] id, its [fileName] on the server and
 * its size in bytes, when it last [changed] (RomM's ISO date), and whether it is several files (a folder) rather than
 * one.
 */
@Serializable
public data class RommRom(
    val id: Long,
    val platform: Long,
    val fileName: String,
    val sizeBytes: Long,
    val changed: String,
    val multiFile: Boolean = false,
)

/** A page of a console's games, and how many the server holds for that ask in all. */
public data class RommPage(val roms: List<RommRom>, val total: Int)

/**
 * RomM's API as Cartouche uses it (5.4 and later), the calls and the reading of their answers. Lists ask for no
 * index and no filter values, which RomM otherwise computes and sends with every page. Answers are read tolerantly:
 * unknown fields ignored, an item missing one of the fields kept left out, never the whole answer refused.
 */
public object Romm {
    public const val PAGE: Int = 200

    /** What Cartouche asks to be allowed; the server's owner may grant less ([Grants]). */
    public val SCOPES: List<String> =
        listOf(
            "me.read",
            "platforms.read",
            "roms.read",
            "roms.user.read",
            "roms.user.write",
            "assets.read",
            "assets.write",
            "devices.read",
            "devices.write",
            "firmware.read",
        )

    public val HEARTBEAT: ServerCall = ServerCall(path = "/api/heartbeat", signed = false)

    /**
     * Whether a RomM of [version] (its heartbeat's) keeps saves by device and version, which Cartouche's sync needs:
     * 5.4 and later. A version that is no number (a build of RomM's own branch) is taken as recent.
     */
    public fun keepsSaves(version: String): Boolean = VERSION
        .find(version)
        .toOption()
        .fold({ true }) { found ->
            val (major, minor) = found.destructured
            major.toInt() > 5 || (major.toInt() == 5 && minor.toInt() >= 4)
        }

    private val VERSION = Regex("""^v?(\d{1,4})\.(\d{1,4})""")
    public val PLATFORMS: ServerCall = ServerCall(path = "/api/platforms")

    /** Every game id the token can see: what is missing from it was deleted. */
    public val IDENTIFIERS: ServerCall = ServerCall(path = "/api/roms/identifiers")

    /** RomM's icon of the console [slug] (an SVG picture), for a slug a path can carry. */
    public fun icon(slug: String): Option<ServerCall> =
        Some(slug).filter(SLUG::matches).map { ServerCall(path = "/assets/platforms/$it.svg") }

    /** The icon's picture from its [reply]: none when the server has none for the console (404). */
    public fun icon(reply: ServerReply): Either<ServerFailure, Option<String>> =
        if (reply.status == 404) None.right() else read(reply) { Some(reply.body) }

    private val SLUG = Regex("[a-z0-9][a-z0-9_-]{0,63}")

    /** One game of the server, with its files, which lists leave out. */
    public fun rom(id: Long): ServerCall = ServerCall(path = "/api/roms/$id")

    /** Starts a pairing for [device] (`client_device_identifier`), shown in RomM as [name]. */
    public fun pairingStart(device: String, name: String, version: String): ServerCall = ServerCall(
        path = "/api/auth/device/init",
        body =
            Some(
                buildJsonObject {
                    put("client_device_identifier", device)
                    put("name", name)
                    put("client", "Cartouche")
                    put("platform", "Android")
                    put("client_version", version)
                    putJsonArray("requested_scopes") { SCOPES.forEach { add(JsonPrimitive(it)) } }
                }.toString(),
            ),
        signed = false,
    )

    /** The slot Cartouche keeps a game's save in: RomM's web player's and other clients', so that they meet. */
    public const val SLOT: String = "autosave"

    /** Every version of [rom]'s save in [SLOT], as the device [device] knows them. */
    public fun saves(rom: Long, device: String): ServerCall =
        ServerCall(path = "/api/saves", query = listOf("rom_id" to "$rom", "slot" to SLOT, "device_id" to device))

    /**
     * [bytes] sent as [rom]'s save named [name], made with [emulator], of content [hash], by [device]: refused with
     * 409 when another device wrote the slot since this one last synced, unless [overwrite], which keeps the other
     * version in the server's history.
     */
    public fun sendSave(
        rom: Long,
        device: String,
        emulator: String,
        name: String,
        bytes: ByteArray,
        hash: Md5,
        overwrite: Boolean,
    ): ServerCall = ServerCall(
        path = "/api/saves",
        query =
            listOf(
                "rom_id" to "$rom",
                "slot" to SLOT,
                "emulator" to emulator,
                "device_id" to device,
                "content_hash" to hash.hex,
                "overwrite" to "$overwrite",
            ),
        upload = Some(Upload("saveFile", name, bytes)),
    )

    /** The bytes of the save version [id], recorded as this [device]'s only once it says so ([saveTaken]). */
    public fun saveContent(id: Long, device: String): ServerCall =
        ServerCall(path = "/api/saves/$id/content", query = listOf("optimistic" to "false", "device_id" to device))

    /** Tells the server this [device] now holds the save version [id], of content [hash]. */
    public fun saveTaken(id: Long, device: String, hash: Md5): ServerCall = ServerCall(
        path = "/api/saves/$id/downloaded",
        body =
            Some(
                buildJsonObject {
                    put("device_id", device)
                    put("content_hash", hash.hex)
                }.toString(),
            ),
    )

    /** The versions a [reply] to [saves] lists, in no order: those missing an id, a game or a date left out. */
    public fun saves(reply: ServerReply): Either<ServerFailure, List<RommSave>> = read(reply) { body ->
        list(body).flatMap { item -> save(item).toList() }
    }

    /** The version a [reply] to [sendSave] made. */
    public fun sent(reply: ServerReply): Either<ServerFailure, RommSave> = read(reply) { body -> ensureSome(save(body), "save") }

    private fun save(item: JsonElement): Option<RommSave> = option {
        val save = item.asObject().bind()
        RommSave(
            save.long("id").bind(),
            save.long("rom_id").bind(),
            save.text("file_name").bind(),
            save.text("updated_at").bind(),
            save.text("content_hash").flatMap(Md5::parse),
            save.text("emulator"),
            save.text("origin_device_id"),
        )
    }

    /** A game of the server played on [device]: [rom] from [start] to [end] (ISO instants), [durationMs] long. */
    public fun playSessions(device: String, sessions: List<PlaySession>): ServerCall = ServerCall(
        path = "/api/play-sessions",
        body =
            Some(
                buildJsonObject {
                    put("device_id", device)
                    putJsonArray("sessions") {
                        sessions.forEach { session ->
                            add(
                                buildJsonObject {
                                    put("rom_id", session.rom)
                                    put("save_slot", SLOT)
                                    put("start_time", session.start)
                                    put("end_time", session.end)
                                    put("duration_ms", session.durationMs)
                                },
                            )
                        }
                    }
                }.toString(),
            ),
    )

    /** The account the token is of: answered only while the server accepts the token. */
    public val ME: ServerCall = ServerCall(path = "/api/users/me")

    public fun pairingPoll(code: DeviceCode): ServerCall = ServerCall(
        path = "/api/auth/device/token",
        body = Some(buildJsonObject { put("device_code", code.value) }.toString()),
        signed = false,
    )

    /** The games of [platform] from [offset], by id; with [after], only those changed since. */
    public fun roms(platform: Long, offset: Int, after: Option<String>): ServerCall = ServerCall(
        path = "/api/roms",
        query =
            listOf(
                "platform_ids" to "$platform",
                "limit" to "$PAGE",
                "offset" to "$offset",
                "order_by" to "id",
                "order_dir" to "asc",
                "with_char_index" to "false",
                "with_filter_values" to "false",
            ) + after.fold({ emptyList() }) { listOf("updated_after" to it) },
    )

    public fun heartbeat(reply: ServerReply): Either<ServerFailure, Heartbeat> = read(reply) { body ->
        val system = body.obj("SYSTEM")
        Heartbeat(
            ensureSome(system.flatMap { it.text("VERSION") }, "VERSION"),
            system.flatMap { it.flag("SHOW_SETUP_WIZARD") }.isSome { it },
        )
    }

    public fun platforms(reply: ServerReply): Either<ServerFailure, List<RommPlatform>> = read(reply) { body ->
        list(body).flatMap { item ->
            option {
                val platform = item.asObject().bind()
                val slug = platform.text("slug").bind()
                RommPlatform(
                    platform.long("id").bind(),
                    slug,
                    platform
                        .text("display_name")
                        .or {
                            platform.text("name")
                        }.getOrElse { slug },
                    platform.int("rom_count"),
                )
            }.toList()
        }
    }

    public fun page(reply: ServerReply): Either<ServerFailure, RommPage> = read(reply) { body ->
        val page = ensureSome(body.asObject(), "page")
        val items = ensureSome(page["items"].toOption().flatMap { it.asArray() }, "items")
        RommPage(items.flatMap { rom(it).toList() }, page.int("total"))
    }

    /**
     * What a download of [key] brings, from the server at [address]'s [reply] to [rom]: the game's own files, those at
     * the top of its folder (RomM keeps its updates, DLC and manuals in sub-folders), each asked for by its file id.
     */
    public fun download(
        key: ServerKey,
        address: ServerAddress,
        reply: Either<ServerFailure, ServerReply>,
    ): Either<TransferFailure, GameDownload> = reply
        .flatMap { answer ->
            read(answer) { body ->
                val rom = ensureSome(body.asObject(), "rom")
                val files = ensureSome(rom["files"].toOption().flatMap { it.asArray() }, "files")
                rom.text("fs_name").getOrElse { "" } to
                    files.flatMap { item ->
                        option {
                            val file = item.asObject().bind()
                            ensure(file.flag("is_top_level").getOrElse { true })
                            val name = file.text("file_name").bind()
                            RemoteFile(
                                FileName(name),
                                file.long("file_size_bytes").bind(),
                                file.text("md5_hash").flatMap(Md5::parse),
                                address.url(
                                    "/api/roms/${key.id}/content/${ServerAddress.encoded(name)}",
                                    listOf(
                                        "file_ids" to "${file.long("id").bind()}",
                                    ),
                                ),
                            )
                        }.toList()
                    }
            }
        }.mapLeft { it.lost() }
        .flatMap { (name, files) -> GameDownload.of(key, ServerCatalogue.named(name).displayTitle, files) }

    public fun identifiers(reply: ServerReply): Either<ServerFailure, Set<Long>> = read(reply) { body ->
        list(body).flatMap { (it as? JsonPrimitive).toOption().flatMap { id -> id.longOrNull.toOption() }.toList() }.toSet()
    }

    public fun pairingStarted(reply: ServerReply): Either<ServerFailure, PairingStart> = read(reply, ok = 201) { body ->
        val start = ensureSome(body.asObject(), "pairing")
        PairingStart(
            DeviceCode(ensureSome(start.text("device_code"), "device_code")),
            ensureSome(start.text("user_code"), "user_code"),
            ensureSome(start.text("verification_path_complete").or { start.text("verification_path") }, "verification_path"),
            start.int("expires_in"),
            start.int("interval"),
        )
    }

    /** A poll's answer: RomM's error (in `detail`, or its `error`) when it refuses, the token once granted. */
    public fun pollAnswer(reply: ServerReply): PollAnswer {
        val body = parsed(reply.body)
        return if (reply.status == 200) {
            option {
                val granted = body.flatMap { it.asObject() }.bind()
                val scopes =
                    granted["scopes"]
                        .toOption()
                        .flatMap { it.asArray() }
                        .getOrElse {
                            JsonArray(
                                emptyList(),
                            )
                        }.flatMap { it.string().toList() }
                PollAnswer.Granted(Token(granted.text("access_token").bind()), granted.text("device_id").bind(), Grants(scopes.toSet()))
            }.getOrElse { PollAnswer.Unknown(reply.status) }
        } else {
            val detail = body.flatMap { it.asObject() }.flatMap { it["detail"].toOption() }
            val error = detail.flatMap { it.string().or { it.asObject().flatMap { inner -> inner.text("error") } } }
            when (error.fold({ "" }) { it }) {
                "authorization_pending" -> PollAnswer.Pending
                "slow_down" -> PollAnswer.SlowDown
                "expired_token" -> PollAnswer.Expired
                "access_denied" -> PollAnswer.Denied
                else -> PollAnswer.Unknown(reply.status)
            }
        }
    }

    private fun rom(item: JsonElement): Option<RommRom> = option {
        val rom = item.asObject().bind()
        RommRom(
            rom.long("id").bind(),
            rom.long("platform_id").bind(),
            rom.text("fs_name").bind(),
            rom.long("fs_size_bytes").getOrElse { 0L },
            rom.text("updated_at").getOrElse { "" },
            rom.flag("has_multiple_files").isSome { it },
        )
    }

    private fun ServerFailure.lost(): TransferFailure = when (this) {
        is ServerFailure.Unreachable -> TransferFailure.NetworkLost
        ServerFailure.Unpaired -> TransferFailure.ServerRefused(401)
        is ServerFailure.Refused -> if (status == 404 || status == 410) TransferFailure.GameGone else TransferFailure.ServerRefused(status)
        is ServerFailure.Unreadable -> TransferFailure.UnusableListing
    }

    private fun <T> read(reply: ServerReply, ok: Int = 200, take: Raise<ServerFailure>.(JsonElement) -> T): Either<ServerFailure, T> =
        either {
            ensure(reply.status != 401 && reply.status != 403) { ServerFailure.Unpaired }
            ensure(reply.status == ok || reply.status == 200) { ServerFailure.Refused(reply.status) }
            take(parsed(reply.body).fold({ raise(ServerFailure.Unreadable("JSON")) }) { it })
        }

    private fun Raise<ServerFailure>.list(body: JsonElement): JsonArray = ensureSome(body.asArray(), "list")

    private fun <T> Raise<ServerFailure>.ensureSome(value: Option<T>, what: String): T = value.fold({
        raise(ServerFailure.Unreadable(what))
    }) { it }

    private fun parsed(text: String): Option<JsonElement> = Either.catch { json.parseToJsonElement(text) }.getOrNone()

    private val json = Json

    private inline fun <T> Option<T>.or(other: () -> Option<T>): Option<T> = if (isSome()) this else other()

    private fun JsonElement.asObject(): Option<JsonObject> = (this as? JsonObject).toOption()

    private fun JsonElement.asArray(): Option<JsonArray> = (this as? JsonArray).toOption()

    private fun JsonElement.string(): Option<String> = (this as? JsonPrimitive).toOption().filter { it.isString }.map { it.content }

    private fun JsonElement.obj(key: String): Option<JsonObject> = asObject().flatMap { it[key].toOption() }.flatMap { it.asObject() }

    private fun JsonObject.text(key: String): Option<String> = get(key).toOption().flatMap { it.string() }

    private fun JsonObject.long(key: String): Option<Long> = get(key)
        .toOption()
        .flatMap {
            (it as? JsonPrimitive).toOption()
        }.flatMap { it.longOrNull.toOption() }

    private fun JsonObject.int(key: String): Int = long(key).fold({ 0 }) { it.toInt() }

    private fun JsonObject.flag(key: String): Option<Boolean> =
        get(key).toOption().flatMap { (it as? JsonPrimitive).toOption() }.flatMap { it.booleanOrNull.toOption() }
}
