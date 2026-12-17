// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.storage.StateFile
import app.cartouche.android.trace
import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.saves.EmulatorSaves
import app.cartouche.core.saves.SaveTable
import app.cartouche.core.saves.ServerHead
import app.cartouche.core.saves.SyncBase
import app.cartouche.core.saves.SyncDecision
import app.cartouche.core.saves.foundSave
import app.cartouche.core.saves.headOf
import app.cartouche.core.saves.makerOf
import app.cartouche.core.server.Md5
import app.cartouche.core.server.Romm
import app.cartouche.core.server.RommSave
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerCall
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.TransferFailure
import app.cartouche.wire.sent
import app.cartouche.wire.storage.StateFile
import app.cartouche.wire.storage.orUnreadable
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.raise.Raise
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.raise.withError
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.SetSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.security.MessageDigest

/**
 * A game whose save is synced: the server game it is ([rom]), its console, its file's name on the device, the
 * emulator it is played with ([emulator]; RetroArch's core [library] too), the folder its save is in ([folder]: the
 * game's own folder, or the emulator's own folder the player picked) and the name a save it has not yet takes ([name]).
 */
internal data class SaveTarget(
    val rom: Long,
    val platform: PlatformId,
    val game: FileName,
    val emulator: EmulatorSaves,
    val library: Option<String>,
    val folder: ContentUri,
    val name: String,
)

/** What a sync of a game's save did. */
internal sealed interface SaveOutcome {
    data object Agreed : SaveOutcome

    data object Sent : SaveOutcome

    /** The server's version was written here, the save it replaced kept aside first. */
    data object Taken : SaveOutcome

    /**
     * Both sides changed: this device's save was kept and sent, the other version ([theirs]) stays in the server's
     * history, to be taken back from the game's saves.
     */
    data class BothKept(val theirs: RommSave) : SaveOutcome
}

/** Why a game's save was not synced; the game is played with what the device holds. */
internal sealed interface SaveFailure {
    data object NotPaired : SaveFailure

    /** The server is a RomM before 5.4, which keeps no versions by device: nothing is exchanged with it. */
    data object TooOld : SaveFailure

    /** The server answered as no RomM 5.4 or later does, or not at all. */
    data class Server(val failure: ServerFailure) : SaveFailure

    data class Files(val failure: TransferFailure) : SaveFailure

    /** The version taken did not arrive as the server described it, or not whole: nothing was written. */
    data object Damaged : SaveFailure

    /** The device's save changed while the server's was downloaded: nothing written over it. */
    data object ChangedMeanwhile : SaveFailure

    /** The server's version is newer, but the game may be running: it is taken when the game is next chosen. */
    data object Playing : SaveFailure
}

/**
 * The player's saves kept the same on every device paired with their RomM 5.4 or later ([SyncDecision]): each game's
 * save is compared with the server's newest version of it and with what both last agreed on (the base, kept in
 * `remote/saves.json`), then sent, taken or both kept, never decided by clocks. One game is synced at a time.
 *
 * A version taken replaces the device's save only while its game is chosen and not started ([open]): a running
 * emulator holds the save it read and would write over it. The version is first written whole beside the save under
 * a name no emulator reads and read back; it is renamed `…cartouche-replacing` while the save, copied first into
 * `remote/save-backups/`, is rewritten, and noted in `remote/save-replacing.json` for that time only. A rewrite that
 * fails is tried again, else the save put back. A replacement cut short (the app killed) is finished by the next sync
 * that may write the save; any other file of Cartouche's left beside a save is deleted, the save untouched.
 */
internal class SaveSync(
    folder: File,
    private val table: () -> SaveTable,
    private val files: GameFolder,
    private val http: ServerHttp,
    private val download: TransferHttp,
    private val server: () -> Option<PairedServer>,
    private val clock: () -> Long,
) {
    private val bases =
        StateFile(
            File(folder, "remote/saves.json"),
            emptyMap(),
            { text -> Either.catch { json.decodeFromString(BASES, text) }.getOrNone().orUnreadable() },
            { json.encodeToString(BASES, it) },
            { trace("saves") { "bases unreadable: ${it.detail}" } },
        )
    private val backups = File(folder, "remote/save-backups")

    /** The `…cartouche-replacing` files whose save is being rewritten ([markOf]): only those finish a cut replacement. */
    private val replacing =
        StateFile(
            File(folder, "remote/save-replacing.json"),
            emptySet(),
            { text -> Either.catch { json.decodeFromString(MARKS, text) }.getOrNone().orUnreadable() },
            { json.encodeToString(MARKS, it) },
            { trace("saves") { "replacements unreadable: ${it.detail}" } },
        )
    private val syncing = Mutex()

    /** Held while a save is replaced, and to change [writable]. */
    private val fence = Any()

    /** The game whose save may be replaced now: none once a game starts. */
    private var writable: Option<SaveTarget> = None

    /** Whether each server keeps saves by device, as its version said: asked once per server and run. */
    @Volatile private var keeping: Map<ServerAddress, Boolean> = emptyMap()

    /** [target]'s save may be replaced by the server's: its game is chosen, not started. */
    fun open(target: SaveTarget) = synchronized(fence) { writable = Some(target) }

    /**
     * No save may be replaced any more: a game starts, or Cartouche leaves the screen. Waits for a replacement under way:
     * a save rewritten, at most [LARGEST] bytes.
     */
    fun close() = synchronized(fence) { writable = None }

    /** What the device and the server agreed on is forgotten: the server is. Waits for a sync under way. */
    suspend fun forget() = syncing.withLock {
        bases.clear()
        keeping = emptyMap()
    }

    /**
     * Syncs [target]'s save now. A save the server refused (409: the slot's newest version is dated after this device's
     * last exchange) is sent again only after the device renewed its exchange on the version both agreed on, when it
     * is still the newest ([renew]): RomM dates a version anew when another device takes it, and a refusal then is no
     * conflict. Sent again, a version another device made meanwhile is refused again and decided as one: taken, or
     * both kept. Never sent over it unseen.
     */
    suspend fun sync(target: SaveTarget): Either<SaveFailure, SaveOutcome> = syncing.withLock {
        either { finishCut(target) }.onLeft { failure ->
            trace("saves") { "${target.game.value}: interrupted write not finished, $failure" }
            // A save cut short and not yet finished is neither sent nor decided on.
            if (failure == SaveFailure.Playing) return@withLock Either.Left(failure)
        }
        var tried = attempt(target)
        repeat(RESENDS) {
            if (tried.fold({ it != MOVED }) { true }) return@withLock tried
            renew(target)
            tried = attempt(target)
        }
        tried
    }

    /** After a refusal: the version both agreed on, still the newest, told held again, which renews the exchange. */
    private suspend fun renew(target: SaveTarget) {
        either<SaveFailure, Unit> {
            val paired = server().getOrElse { raise(SaveFailure.NotPaired) }
            bases.get().getOrNone(keyOf(target)).onSome { agreed ->
                if (head(paired, target).isSome { it.id == agreed.version }) {
                    withError(SaveFailure::Server) { call(paired, Romm.saveTaken(agreed.version, paired.device, agreed.hash)) }
                }
            }
        }.onLeft { trace("saves") { "${target.game.value}: exchange not renewed, $it" } }
    }

    private suspend fun attempt(target: SaveTarget): Either<SaveFailure, SaveOutcome> = either {
        val paired = server().getOrElse { raise(SaveFailure.NotPaired) }
        ensure(keepsSaves(paired)) { SaveFailure.TooOld }
        val local = local(target)
        val head = head(paired, target)
        val key = keyOf(target)
        when (val decided = SyncDecision.of(bases.get().getOrNone(key), local.map { it.hash }, head.map { ServerHead(it.id, it.hash) })) {
            is SyncDecision.Agreed -> {
                remember(key, decided.base)
                SaveOutcome.Agreed
            }
            SyncDecision.Send -> send(paired, target, local.getOrElse { raise(SaveFailure.NotPaired) }, overwrite = false)
            is SyncDecision.Take -> take(paired, target, local, head.getOrElse { raise(SaveFailure.NotPaired) })
            is SyncDecision.Conflict -> {
                // The player's default: keep both, play this device's; the other stays in the server's history.
                send(paired, target, local.getOrElse { raise(SaveFailure.NotPaired) }, overwrite = true)
                SaveOutcome.BothKept(head.getOrElse { raise(SaveFailure.NotPaired) })
            }
        }
    }

    /** The newest version of [target]'s save on the server that its emulator reads. */
    private suspend fun Raise<SaveFailure>.head(paired: PairedServer, target: SaveTarget): Option<RommSave> {
        val format = target.emulator.format(target.platform).getOrElse { SaveTable.RAW }
        val versions = withError(SaveFailure::Server) { Romm.saves(call(paired, Romm.saves(target.rom, paired.device))).bind() }
        return headOf(versions.filter { table().readable(it.emulator, target.platform, format) })
    }

    private suspend fun Raise<SaveFailure>.keepsSaves(paired: PairedServer): Boolean = keeping.getOrNone(paired.address).getOrElse {
        val beat = withError(SaveFailure::Server) { Romm.heartbeat(http.send(paired.address, Romm.HEARTBEAT, None).bind()).bind() }
        Romm.keepsSaves(beat.version).also { keeping = keeping + (paired.address to it) }
    }

    private suspend fun Raise<SaveFailure>.send(paired: PairedServer, target: SaveTarget, local: Saved, overwrite: Boolean): SaveOutcome {
        val maker = makerOf(target.emulator, target.library)
        val call = Romm.sendSave(target.rom, paired.device, maker, local.name, local.bytes, local.hash, overwrite)
        val reply = withError(SaveFailure::Server) { call(paired, call) }
        // A refusal (409: another device wrote the slot since it was read) is MOVED: decided again.
        val made = withError(SaveFailure::Server) { Romm.sent(reply).bind() }
        remember(keyOf(target), Some(SyncBase(made.id, local.hash)))
        trace("saves") { "${target.game.value}: sent as version ${made.id}" }
        return SaveOutcome.Sent
    }

    private suspend fun Raise<SaveFailure>.take(
        paired: PairedServer,
        target: SaveTarget,
        local: Option<Saved>,
        head: RommSave,
    ): SaveOutcome {
        ensure(mayWrite(target)) { SaveFailure.Playing }
        val url = paired.address.url("/api/saves/${head.id}/content", Romm.saveContent(head.id, paired.device).query)
        val bytes =
            withError(SaveFailure::Files) {
                download.open(url, signed(paired.address, Some(paired.token), url)).bind().use { opened ->
                    ensure(opened.status == OK) { TransferFailure.ServerRefused(opened.status) }
                    io { bounded(opened.body) }
                }
            }.getOrElse { raise(SaveFailure.Damaged) }
        val hash = md5(bytes)
        ensure(head.hash.fold({ true }) { it == hash }) { SaveFailure.Damaged }
        put(target, local, bytes, hash)
        withError(SaveFailure::Server) { call(paired, Romm.saveTaken(head.id, paired.device, hash)) }
        remember(keyOf(target), Some(SyncBase(head.id, hash)))
        trace("saves") { "${target.game.value}: took version ${head.id}" }
        return SaveOutcome.Taken
    }

    /**
     * [bytes] made [target]'s save: written whole beside it and read back first, then, while no game starts, put in
     * its place, as long as the save is still the one decided on ([local]).
     */
    private fun Raise<SaveFailure>.put(target: SaveTarget, local: Option<Saved>, bytes: ByteArray, hash: Md5) {
        val name = local.map { it.name }.getOrElse { target.name }
        val beside = "$name.${hash.hex}"
        val fresh = withError(SaveFailure::Files) { files.create(target.folder, FileName("$beside$WRITING")).bind() }
        // Cartouche's own file beside the save, until it replaces the save: then it is what a cut write is finished from.
        var own: Option<ContentUri> = Some(fresh)
        either {
            withError(SaveFailure::Files) { files.write(fresh, fresh = true).bind().use { io { it.write(bytes) } } }
            ensure(md5(read(fresh)) == hash) { SaveFailure.Damaged }
            synchronized(fence) {
                ensure(writable == Some(target)) { SaveFailure.Playing }
                // The emulator may have written the save since it was read: nothing written over a save changed meanwhile.
                ensure(local(target).map { it.hash } == local.map { it.hash }) { SaveFailure.ChangedMeanwhile }
                local.fold({
                    withError(SaveFailure::Files) { files.rename(fresh, FileName(name)).bind() }
                    own = None
                }) { saved ->
                    keepAside(target, saved)
                    val mark = markOf(target, "$beside$REPLACING")
                    val whole = withError(SaveFailure::Files) { files.rename(fresh, FileName("$beside$REPLACING")).bind() }
                    own = None
                    replacing.update { it + mark }
                    val first = either<SaveFailure, Unit> { overwrite(saved.document, bytes) }
                    val wrote = if (first.isRight()) first else either { overwrite(saved.document, bytes) }
                    // Never a cut save for the game about to start: written again, or the save as it was put back.
                    if (wrote.isRight() || either<SaveFailure, Unit> { overwrite(saved.document, saved.bytes) }.isRight()) {
                        replacing.update { it - mark }
                        discard(whole)
                    }
                    wrote.bind()
                }
            }
        }.onLeft { failure ->
            own.onSome(::discard)
            raise(failure)
        }
    }

    /**
     * A replacement cut short while the save was rewritten (the app killed) finished, while no game runs: the save as
     * it is kept aside, the version checked whole put in its place. Any other file of Cartouche's beside the save is
     * deleted, the save untouched.
     */
    private fun Raise<SaveFailure>.finishCut(target: SaveTarget) {
        val listed = listed(target)
        target.emulator.names(target.platform, target.game).map { it.lowercase() }.forEach { name ->
            listed.filterKeys { it.startsWith("$name.") && (it.endsWith(WRITING) || it.endsWith(REPLACING)) }.forEach { (left, document) ->
                val mark = markOf(target, left)
                if (mark in replacing.get()) {
                    synchronized(fence) {
                        ensure(writable == Some(target)) { SaveFailure.Playing }
                        val whole = read(document)
                        if (Md5.parse(left.removePrefix("$name.").removeSuffix(REPLACING)).isSome { it == md5(whole) }) {
                            listed.getOrNone(name).onSome { save ->
                                local(target).onSome { keepAside(target, it) }
                                overwrite(save, whole)
                            }
                            trace("saves") { "${target.game.value}: interrupted replacement finished" }
                        }
                        replacing.update { it - mark }
                    }
                }
                discard(document)
            }
        }
    }

    /** The save [target]'s emulator keeps for it here, with its content's hash; none when it has none yet. */
    private fun Raise<SaveFailure>.local(target: SaveTarget): Option<Saved> {
        val listed = listed(target)
        val names = target.emulator.names(target.platform, target.game)
        // The folder's lists are by lower-case name: the save's own is the one the game's file gives.
        return foundSave(names, names.associateBy { it.lowercase() }.filterKeys { it in listed }).map { name ->
            val document = listed.getValue(name.lowercase())
            val bytes = read(document)
            Saved(name, document, bytes, md5(bytes))
        }
    }

    private fun mayWrite(target: SaveTarget): Boolean = synchronized(fence) { writable == Some(target) }

    private fun Raise<SaveFailure>.listed(target: SaveTarget): Map<String, ContentUri> =
        withError(SaveFailure::Files) { files.children(target.folder).bind() }

    private fun Raise<SaveFailure>.read(document: ContentUri): ByteArray =
        withError(SaveFailure::Files) { files.read(document).bind().use { io { it.readBytes() } } }

    private fun Raise<SaveFailure>.overwrite(document: ContentUri, bytes: ByteArray) =
        withError(SaveFailure::Files) { files.write(document, fresh = true).bind().use { io { it.write(bytes) } } }

    /** A file of Cartouche's own, gone; one left behind is deleted at the next sync. */
    private fun discard(document: ContentUri) {
        files.delete(document).onLeft { trace("saves") { "a file of Cartouche's own left behind: $it" } }
    }

    /** [saved] copied into Cartouche's own storage, the game's last [KEPT] copies kept. */
    private fun Raise<SaveFailure>.keepAside(target: SaveTarget, saved: Saved) {
        val game = File(backups, "${target.rom}")
        withError(SaveFailure::Files) {
            io {
                game.mkdirs()
                File(game, "${clock()}-${saved.name}").writeBytes(saved.bytes)
                // Named by the time they were kept, all as many digits long: the newest sort last.
                game.listFiles().orEmpty().sortedByDescending { it.name }.drop(KEPT).forEach { it.delete() }
            }
        }
    }

    private fun remember(key: String, base: Option<SyncBase>) {
        bases.update { known -> base.fold({ known - key }) { known + (key to it) } }
    }

    private suspend fun Raise<ServerFailure>.call(paired: PairedServer, call: ServerCall) =
        http.send(paired.address, call, Some(paired.token)).bind()

    /** A save file of the device: its name in its folder, its document, its bytes and their hash. */
    private class Saved(val name: String, val document: ContentUri, val bytes: ByteArray, val hash: Md5)

    private companion object {
        const val OK = 200
        const val CONFLICT = 409

        /** A version being written beside the save, not yet checked: deleted when left. */
        const val WRITING = ".cartouche-writing"

        /** A version checked whole while the save is rewritten: put in its place when left. */
        const val REPLACING = ".cartouche-replacing"

        /** The copies of a game's save replaced here that are kept. */
        const val KEPT = 5

        /** The largest save taken: a PlayStation 2 memory card is 8.25 MB. */
        const val LARGEST = 16 * 1024 * 1024

        /** How many times a save refused by the server's dating is sent again. */
        const val RESENDS = 2
        val json = Json
        val BASES = MapSerializer(String.serializer(), SyncBase.serializer())

        /** A save sent while another device wrote the slot: decided again. */
        val MOVED: SaveFailure = SaveFailure.Server(ServerFailure.Refused(CONFLICT))

        val MARKS = SetSerializer(String.serializer())

        fun keyOf(target: SaveTarget) = "${target.rom}/${Romm.SLOT}"

        /** A file of Cartouche's beside [target]'s save, by its folder and its lower-case name, as the folder lists it. */
        fun markOf(target: SaveTarget, file: String) = "${target.folder.value}/${file.lowercase()}"

        fun md5(bytes: ByteArray): Md5 = Md5.of(MessageDigest.getInstance("MD5").digest(bytes))

        /** [input] read whole, or none past [LARGEST] bytes. */
        fun bounded(input: InputStream): Option<ByteArray> {
            val out = ByteArrayOutputStream()
            val chunk = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(chunk)
                if (count < 0) return Some(out.toByteArray())
                out.write(chunk, 0, count)
                if (out.size() > LARGEST) return None
            }
        }

        /** A file operation that may throw, as a failure of the files. */
        inline fun <T> Raise<TransferFailure>.io(block: () -> T): T = Either.catch(block).getOrElse { raise(TransferFailure.NoWriteAccess) }
    }
}
