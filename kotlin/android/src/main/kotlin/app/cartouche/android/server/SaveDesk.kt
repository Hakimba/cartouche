// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.storage.Folders
import app.cartouche.android.storage.StateFile
import app.cartouche.android.trace
import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.launch.ExtraValue
import app.cartouche.core.launch.LaunchSpec
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.saves.EmulatorSaves
import app.cartouche.core.saves.FolderToAllow
import app.cartouche.core.saves.SaveAccess
import app.cartouche.core.saves.SavePlace
import app.cartouche.core.saves.SaveTable
import app.cartouche.core.server.PlaySession
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.ServerKey
import app.cartouche.wire.sent
import app.cartouche.wire.storage.StateFile
import app.cartouche.wire.storage.orUnreadable
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.filterIsInstance
import arrow.core.firstOrNone
import arrow.core.flatMap
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.toOption
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.io.File
import java.time.Instant
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * The player's saves around their games ([SaveSync]): a game's save made ready as it is chosen ([prepare]), awaited a
 * moment at its launch ([beforeLaunch]), never replaced once its game starts, sent once the player is back from it
 * ([started], [back]); and the folder a game's launch asks the player for first ([toAllow]), with the folders the player
 * picked for emulators' saves (`remote/save-folders.json`).
 */
internal class SaveDesk(
    folder: File,
    private val scope: CoroutineScope,
    private val table: () -> SaveTable,
    private val sync: SaveSync,
    private val files: GameFolder,
    private val folders: Folders,
    /** The paired server game a game of the device is, when a server allows saves. */
    private val keyOf: (PlatformId, FileName, Option<Long>) -> Option<ServerKey>,
    private val consoleFolder: (PlatformId) -> Option<ContentUri>,
    /** Sends play sessions to the paired server. */
    private val sent: suspend (List<PlaySession>) -> Either<ServerFailure, Unit>,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val picked =
        StateFile(
            File(folder, "remote/save-folders.json"),
            emptyMap(),
            { text -> Either.catch { json.decodeFromString(FOLDERS, text) }.getOrNone().orUnreadable() },
            { json.encodeToString(FOLDERS, it) },
            { trace("saves") { "save folders unreadable: ${it.detail}" } },
        )

    @Volatile private var preparing: Option<Pair<SaveTarget, Deferred<Unit>>> = None

    /** The game started and not yet back from, kept should Android stop Cartouche meanwhile (`remote/playing.json`). */
    private val playing =
        StateFile<Option<Playing>>(
            File(folder, "remote/playing.json"),
            None,
            { text -> Either.catch { json.decodeFromString(Playing.serializer(), text) }.getOrNone().map(::Some).orUnreadable() },
            { now -> now.fold({ "" }) { json.encodeToString(Playing.serializer(), it) } },
            { trace("saves") { "game played unreadable: ${it.detail}" } },
        )

    /** The times games were played, kept until the server takes them (`remote/play-sessions.json`). */
    private val sessions =
        StateFile(
            File(folder, "remote/play-sessions.json"),
            emptyList(),
            { text -> Either.catch { json.decodeFromString(SESSIONS, text) }.getOrNone().orUnreadable() },
            { json.encodeToString(SESSIONS, it) },
            { trace("saves") { "play sessions unreadable: ${it.detail}" } },
        )

    /** The folder to ask the player for before the game whose file is [file] ([size] bytes) is launched with [spec]. */
    fun toAllow(platform: PlatformId, file: FileName, size: Option<Long>, spec: LaunchSpec): Option<FolderToAllow> =
        emulatorOf(spec).flatMap { emulator ->
            SaveAccess.toAllow(emulator, consoleWritable(platform), pickedFolder(emulator).isSome(), keyOf(platform, file, size).isSome())
        }

    /** Whether Cartouche may write in [platform]'s console folder. */
    private fun consoleWritable(platform: PlatformId): Boolean = consoleFolder(platform).isSome(folders::writable)

    /** The folder the player picked for [emulator]'s saves, still writable. */
    fun pickedFolder(emulator: EmulatorSaves): Option<ContentUri> =
        picked.get().getOrNone(emulator.name).flatMap(ContentUri::parse).filter(folders::writable)

    /** [tree], picked by the player for [emulator]'s saves, kept with its write access. */
    fun keep(emulator: EmulatorSaves, tree: ContentUri) {
        picked.update { it + (emulator.name to tree.value) }
    }

    /** The save of the game whose file is [file] ([document], [size] bytes), played with [spec]; none when it is not synced. */
    fun target(platform: PlatformId, file: FileName, document: ContentUri, size: Option<Long>, spec: LaunchSpec): Option<SaveTarget> =
        emulatorOf(spec)
            .filter { SaveAccess.reached(it, consoleWritable(platform), pickedFolder(it).isSome()) }
            .flatMap { emulator ->
                val library =
                    spec.extras
                        .firstOrNone {
                            it.key == LIBRETRO
                        }.map { it.value }
                        .filterIsInstance<ExtraValue.Text>()
                        .map { it.value }
                emulator.names(platform, file).firstOrNone().flatMap { name ->
                    keyOf(platform, file, size).flatMap { key ->
                        folderOf(
                            emulator,
                            platform,
                            document,
                            library,
                        ).map { SaveTarget(key.id, platform, file, emulator, library, it, name) }
                    }
                }
            }

    /** The emulator [spec] starts, as the save table knows it. */
    fun emulatorOf(spec: LaunchSpec): Option<EmulatorSaves> = spec.targetPackage.flatMap { table().of(it.value) }

    /** [target]'s save made ready as its game is chosen, in the background: taken when the server's is newer. */
    fun prepare(target: SaveTarget) {
        sync.open(target)
        preparing = Some(target to scope.async { synced(target) })
    }

    /**
     * At [target]'s launch: its save made ready, awaited [within] at most; the game starts with what is here then, and
     * no version taken later replaces it.
     */
    suspend fun beforeLaunch(target: SaveTarget, within: Duration) {
        val job =
            preparing.filter { it.first == target }.map { it.second }.getOrElse {
                sync.open(target)
                scope.async { synced(target) }
            }
        withTimeoutOrNull(within) {
            job.await()
        }.toOption().onNone { trace("saves") { "${target.game.value}: launched before its save was ready" } }
        sync.close()
    }

    /** Cartouche leaves the screen: the game chosen may be started from elsewhere, its save is replaced no more. */
    fun close() = sync.close()

    /** [target]'s game started: its save is sent when the player is back, the time played recorded. */
    fun started(target: SaveTarget) {
        playing.set(Some(Playing.of(target, clock())))
    }

    /**
     * The player is back, the save table loaded: the save of the game played is sent once its emulator stopped writing
     * it.
     */
    fun back() {
        playing.get().onSome { now ->
            playing.clear()
            val ended = clock()
            val session =
                PlaySession(
                    now.rom,
                    Instant.ofEpochMilli(now.started).toString(),
                    Instant.ofEpochMilli(ended).toString(),
                    ended - now.started,
                )
            sessions.update { (it + session).takeLast(SESSIONS_KEPT) }
            scope.launch {
                delay(SETTLE)
                now.target(table()).onSome { synced(it) }
                sendSessions()
            }
        }
    }

    /** No server any more: what was agreed with it and the times played for it are dropped. */
    fun forget() {
        sessions.clear()
        playing.clear()
        scope.launch { sync.forget() }
    }

    /** The play sessions kept, sent to the server; kept for the next return when it could not take them yet. */
    private suspend fun sendSessions() {
        val kept = sessions.get()
        if (kept.isEmpty()) return
        sent(kept).fold({ failure ->
            // A refusal that asking again cannot change (a game the server no longer has): those sessions are dropped.
            val lasting = failure is ServerFailure.Refused && failure.status in 400..499 && failure.status !in ASKED_AGAIN
            if (lasting) sessions.update { it - kept.toSet() }
            trace("saves") { "${kept.size} play sessions ${if (lasting) "dropped" else "kept"}: $failure" }
        }) { sessions.update { it - kept.toSet() } }
    }

    private suspend fun synced(target: SaveTarget) {
        // A sync never stops a game: whatever happens, the game is played with what the device holds.
        Either.catch { sync.sync(target) }.fold(
            { trace("saves") { "${target.game.value}: not synced, ${it::class.simpleName}" } },
            { done ->
                done.fold(
                    { trace("saves") { "${target.game.value}: not synced, $it" } },
                    { trace("saves") { "${target.game.value}: $it" } },
                )
            },
        )
    }

    /**
     * The folder [emulator] keeps [platform]'s saves in: beside the game ([document]), or the one picked, inside it
     * RetroArch's core's own folder when the player sorts saves by core.
     */
    private fun folderOf(emulator: EmulatorSaves, platform: PlatformId, document: ContentUri, library: Option<String>): Option<ContentUri> =
        when (emulator.place) {
            SavePlace.NEXT_TO_GAME -> files.parent(document).fold({ consoleFolder(platform) }) { Some(it) }
            SavePlace.FOLDER ->
                pickedFolder(emulator).map { tree ->
                    library
                        .flatMap(emulator::coreFolder)
                        .flatMap { core -> files.children(tree).getOrNone().flatMap { it.getOrNone(core.lowercase()) } }
                        .getOrElse { tree }
                }
            SavePlace.LOCKED -> None
        }

    /** A game started and not yet back from, as kept on disk: its target, its emulator by name, and when it started. */
    @Serializable
    private data class Playing(
        val rom: Long,
        val platform: String,
        val game: String,
        val emulator: String,
        val library: String,
        val folder: String,
        val name: String,
        val started: Long,
    ) {
        fun target(table: SaveTable): Option<SaveTarget> = table.emulators.firstOrNone { it.name == emulator }.flatMap { saves ->
            ContentUri.parse(folder).map { place ->
                SaveTarget(rom, PlatformId(platform), FileName(game), saves, Some(library).filter(String::isNotEmpty), place, name)
            }
        }

        companion object {
            fun of(target: SaveTarget, started: Long) = Playing(
                target.rom,
                target.platform.value,
                target.game.value,
                target.emulator.name,
                target.library.getOrElse { "" },
                target.folder.value,
                target.name,
                started,
            )
        }
    }

    private companion object {
        /** The extra RetroArch is told its core by. */
        const val LIBRETRO = "LIBRETRO"

        /** How long after the player is back the save is read: an emulator writes its last save as it closes. */
        val SETTLE: Duration = 3.seconds

        /** The play sessions kept while the server cannot take them: the latest. */
        const val SESSIONS_KEPT = 200

        /** Refusals that a later asking may not meet: a token refused (the device paired again), the server busy. */
        val ASKED_AGAIN = setOf(401, 403, 408, 429)
        val json = Json
        val FOLDERS = MapSerializer(String.serializer(), String.serializer())
        val SESSIONS = ListSerializer(PlaySession.serializer())
    }
}
