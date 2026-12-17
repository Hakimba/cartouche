// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import app.cartouche.android.SERVER_ARRIVALS_SIGNAL
import app.cartouche.android.SERVER_LINK_SIGNAL
import app.cartouche.android.SERVER_PROGRESS_SIGNAL
import app.cartouche.android.SERVER_SHELF_SIGNAL
import app.cartouche.android.SERVER_SIGNAL
import app.cartouche.android.Threads
import app.cartouche.android.jsonOf
import app.cartouche.android.sent
import app.cartouche.android.storage.Folders
import app.cartouche.android.storage.StateFile
import app.cartouche.android.storage.sameTree
import app.cartouche.android.storage.write
import app.cartouche.android.trace
import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.files.FileFacts
import app.cartouche.core.files.FileReading
import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.library.ListedFile
import app.cartouche.core.longOrNone
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.saves.SaveTable
import app.cartouche.core.search.Order
import app.cartouche.core.search.Query
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.OnDevice
import app.cartouche.core.server.Percent
import app.cartouche.core.server.Romm
import app.cartouche.core.server.ServerArrivals
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.ServerFinders
import app.cartouche.core.server.ServerGame
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.ServerSearch
import app.cartouche.core.server.ServerShelf
import app.cartouche.core.server.TransferBook
import app.cartouche.core.server.TransferBookFormat
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.server.key
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Sent
import app.cartouche.wire.sent
import app.cartouche.wire.storage.StateFile
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.flatMap
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.toOption
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * The plugin's side of the player's game server: its pairing and catalogue ([ServerSession]), what its reads found new
 * ([ServerNews]), the shelf of boxes and its search, and the downloads ([Transfers]), or the demo's made-up ones
 * ([DemoDownloads]) while the demo library is shown. Where the games stand is told to Godot by one path ([tell]), made
 * as it is sent, so that no older state comes after a newer one; how far the download under way is goes apart
 * ([SERVER_PROGRESS_SIGNAL]).
 */
internal class ServerBridge(
    private val context: Context,
    private val scope: CoroutineScope,
    private val threads: Threads,
    private val folders: Folders,
    /** Cartouche's consoles, which the server's are told apart by: as the catalog loaded says. */
    private val consoles: () -> ServerConsoles,
    /** What the device holds now; on the library thread. */
    private val device: () -> OnDevice,
    /** The consoles of the demo library while it is shown; none for the player's own. */
    private val demo: () -> Option<List<PlatformId>>,
    /** The folder of a console set up; on the library thread. */
    private val folderOf: (PlatformId) -> Option<ContentUri>,
    /** Whether a game downloaded goes in its games by itself (the setting "After a download"). */
    private val putsInByItself: () -> Boolean,
    /** Opens the system's picker on a folder for its write access; false when it could not. */
    private val pickWritable: (ContentUri) -> Boolean,
    /**
     * Downloads ahead the label of a server game, its first file given, while it arrives or waits to be put in: by its
     * name, and by what it holds once the facts read from the whole file are given.
     */
    private val labelAhead: (ServerGame, ListedFile, Option<FileFacts>) -> Unit,
    /** Where each emulator keeps its saves, as the catalog loaded says. */
    private val saveTable: () -> SaveTable,
    /** Sends a signal to Godot on its render thread, its text made there. */
    private val emit: (String, () -> String) -> Unit,
) {
    /** The server's games, a demo library's made-up ones. */
    @Volatile private var server = ServerShelf.EMPTY

    /** What the device holds of the paired server's games: those in its games already, and those it cannot take. */
    @Volatile private var held = Downloads()

    @Volatile private var finders = ServerFinders.NONE

    /** The games asked with every game of their console ([askConsole]), put in by themselves once whole. */
    private val byItself: MutableSet<ServerKey> = ConcurrentHashMap.newKeySet()

    /** RomM's icons the paired server has none of, asked once a run. */
    private val iconless: MutableSet<String> = ConcurrentHashMap.newKeySet()

    private val writing = WriteAsk()

    private val http = JavaServerHttp(USER_AGENT)

    private val demoDownloads = DemoDownloads(scope, putsInByItself, ::progressed) { tell() }

    private val news = ServerNews(context.filesDir) { emit(SERVER_ARRIVALS_SIGNAL) { jsonOf(arrivals()) } }

    /** Made at its first use, reading nothing until a server is paired. */
    private val session by lazy {
        ServerSession(
            context.filesDir,
            KeystoreSealer(),
            http,
            scope,
            consoles,
            System::currentTimeMillis,
            { link ->
                if (link is Link.Paired) serving { serve(Some(link.server.device)) }
                emit(SERVER_LINK_SIGNAL) { jsonOf(sentLink(link)) }
            },
            { before, after ->
                scope.launch(threads.library) {
                    news.read(before, after, consoles(), device())
                    // The demo's made-up server stays the one shown while the demo library is.
                    if (demo().isNone()) {
                        val shelf = jsonOf(readShelf())
                        emit(SERVER_SHELF_SIGNAL) { shelf }
                    }
                }
            },
        )
    }

    private val transfersFile by lazy { File(context.filesDir, "remote/transfers.json") }

    /** The player's saves around their games, synced with the paired server when it allows them. */
    val saves by lazy {
        val documents = DocumentsGameFolder(context)
        SaveDesk(
            context.filesDir,
            scope,
            saveTable,
            SaveSync(
                context.filesDir,
                saveTable,
                documents,
                http,
                http,
                { paired().filter { it.grants.saves } },
                System::currentTimeMillis,
            ),
            documents,
            folders,
            { platform, file, size -> session.catalogue().keyOf(consoles(), platform, file, size, landed()) },
            folderOf,
            { played ->
                paired().fold({ Either.Left(ServerFailure.Unpaired) }) { server ->
                    http
                        .send(server.address, Romm.playSessions(server.device, played), Some(server.token))
                        .flatMap { reply ->
                            val taken = reply.status in 200..299
                            either { ensure(taken) { ServerFailure.Refused(reply.status) } }
                        }
                }
            },
        )
    }

    /**
     * The downloads from the player's server, made at the first one asked, or as the app comes to the screen with some
     * left by its last run; they stop with the plugin and go on at its next start.
     */
    private val transfersMade =
        lazy {
            val book =
                StateFile(transfersFile, TransferBook.EMPTY, TransferBookFormat::decode, TransferBookFormat::encode) { problem ->
                    trace("transfer") { "downloads not read, starting without: ${problem.detail}" }
                }
            Transfers(
                book.get(),
                { book.set(it).onLeft { failure -> trace("transfer") { "downloads not kept: ${failure.message}" } } },
                DocumentsGameFolder(context),
                http,
                session::download,
                session::headers,
                scope,
                threads.transfer,
                putsInByItself,
                progressed = ::progressed,
                arriving = { key, file -> labelAhead(gameOf(key), file, None) },
                read = { key, file ->
                    if (FileReading.reads(key.platform, file.name)) folders.facts(key.platform, file).getOrNone() else None
                },
                whole = { key, file, facts -> labelAhead(gameOf(key), file, facts) },
            ) { tell() }.also { made ->
                made.serve(session.device())
                scope.launch { made.busy.collect { if (it) serveTransfers(made) } }
            }
        }
    private val transfers by transfersMade

    /** The app came to the screen: the server read again, and a download paused goes on. */
    fun resume() {
        session.refresh()
        // Android lets a download go on in the background only once started from the screen.
        scope.launch { serving { resume() } }
    }

    /** The server's games ([Sent.ServerShelf]), then reads its changes and the folders' files the downloads made. On the library thread. */
    fun shelf(): Sent.ServerShelf = demo().fold({
        readShelf().also {
            session.refresh()
            serving { recheck() }
        }
    }) { platforms ->
        server = DemoLibrary.server(platforms)
        demoDownloads.start(DemoLibrary.downloads(server))
        server.sent()
    }

    fun link(): Sent.ServerLink = sentLink(session.link())

    /** What the player's server holds new to them ([Sent.ServerArrivals]); a demo library's made-up server, nothing. */
    fun arrivals(): Sent.ServerArrivals = seen { now() }

    /** The player moved past the box of [id] of [platform]: it is not new any more. */
    fun leave(platform: PlatformId, id: String) {
        seen { id.longOrNone().fold({ now() }) { left(ServerKey(platform, it)) } }
    }

    /** The player went up to the server's consoles: none is new any more. */
    fun consolesOpened(): Sent.ServerArrivals = seen { consolesOpened() }

    suspend fun pair(address: String, name: String, version: String): Either<Failed, Sent.ServerLink> =
        session.pair(address, name, version).mapLeft(::failedPairing).map(::sentLink)

    fun stopPairing(): Unit = session.stopPairing()

    /** The player's "Test" of [address], before pairing it ([ServerSession.test]); it fails as a pairing would. */
    suspend fun test(address: String): Either<Failed, Sent.ServerTest> = session.test(address).mapLeft(::failedPairing).map { tested ->
        val state = tested.accepts.fold({ Sent.TestState.ANSWERED }) { if (it) Sent.TestState.ACCEPTED else Sent.TestState.REFUSED }
        Sent.ServerTest(state, "${tested.address}", tested.version)
    }

    /** The server paired, if any. */
    private fun paired(): Option<PairedServer> = (session.link() as? Link.Paired).toOption().map { it.server }

    /** No server any more: its token, its games and the downloads from it are dropped. */
    fun forget(): Sent.ServerLink {
        session.forget()
        saves.forget()
        serving { serve(None) }
        return link()
    }

    fun browse(platform: PlatformId, order: Order, typed: String): Sent.Browse =
        ServerSearch.view(finder(platform), order, typed).sent(server.of(platform).size)

    fun marks(platform: PlatformId, position: Int, typed: String): Sent.Marks =
        Query.of(typed).fold({ emptyList() }) { finder(platform).marks(position, it) }.sent()

    fun downloads(): Sent.ServerDownloads = now().sent(server)

    /**
     * [ids] of [platform] asked for, in their order. The first download into a console's folder asks for write access
     * to it, the system picker open on that folder; the games wait for the answer, and fail as `no_write_access`
     * without it.
     */
    fun ask(platform: PlatformId, ids: Array<String>): Sent.ServerDownloads {
        if (demo().isSome()) return demoDownloads.change { it.askAll(keys(platform, ids)) }.sent(server)
        val keys = keys(platform, ids).filter(now()::askable)
        scope.launch(threads.library) {
            folderOf(platform).fold({ transfers.refuse(keys, TransferFailure.NoWriteAccess) }) { folder ->
                if (folders.writable(folder)) asked(keys, folder) else withContext(Dispatchers.Main) { askWriting(folder, keys) }
            }
        }
        return downloads()
    }

    /**
     * Every game of [platform] that can come, asked for in the shelf's order and put in by itself once whole, whatever the
     * setting "After a download": a console just added from the server's consoles with all its games.
     */
    fun askConsole(platform: PlatformId): Sent.ServerDownloads {
        val ids = server.of(platform).map { it.id.toString() }.toTypedArray()
        if (demo().isNone()) byItself += keys(platform, ids).filter(now()::askable)
        return ask(platform, ids)
    }

    /**
     * The server's consoles holding games, each where it stands for the player; then reads the server's changes, told
     * as the shelf's are: the player came to see what it holds now. On the library thread.
     */
    fun serverConsoles(): Sent.ServerConsoles {
        if (demo().isNone()) session.refresh()
        val device = device()
        val catalogue =
            demo().fold(
                { session.catalogue() },
            ) { ServerCatalogue(DemoLibrary.serverPlatforms(server, device.catalog, device.coming)) }
        return catalogue.consoles(consoles(), device).sent()
    }

    /**
     * RomM's icon of the console [slug], kept in the app's storage once fetched; [Code.NO_ICON] when the server has
     * none for it.
     */
    suspend fun icon(slug: String): Either<Failed, Sent.ServerIcon> = either {
        val file = File(context.filesDir, "remote/icons/$slug.svg")
        ensure(slug !in iconless) { Failed(Code.NO_ICON, slug) }
        if (!file.exists()) {
            val picture = session.icon(slug).mapLeft { Failed(Code.SERVER_UNREACHABLE, "$it") }.bind()
            picture.onNone { iconless += slug }
            ensure(picture.isSome()) { Failed(Code.NO_ICON, slug) }
            picture.onSome { svg ->
                withContext(Dispatchers.IO) { AtomicFile(file).write(svg) }
            }
        }
        Sent.ServerIcon(file.path)
    }

    /** [ids] of [platform] taken back while they wait or download: what they wrote is deleted. */
    fun cancel(platform: PlatformId, ids: Array<String>): Sent.ServerDownloads {
        val keys = keys(platform, ids)
        if (demo().isSome()) return demoDownloads.change { keys.fold(it, Downloads::cancel) }.sent(server)
        keys.forEach(transfers::cancel)
        return downloads()
    }

    /** [ids] of [platform], downloaded, put in the player's games: [SERVER_SIGNAL] tells once each is, or why not. */
    fun putIn(platform: PlatformId, ids: Array<String>): Sent.ServerDownloads {
        val keys = keys(platform, ids)
        if (demo().isSome()) return demoDownloads.change { keys.fold(it, Downloads::putIn) }.sent(server)
        transfers.putIn(keys)
        return downloads()
    }

    /** The write access asked: kept only for the very folder of the console, and the games waiting for it asked for. */
    fun writeGranted(picked: Option<Uri>) = writing.answered().onSome { (folder, keys) ->
        val tree = Uri.parse(folder.value)
        val same = picked.filter { it.sameTree(tree) }
        scope.launch {
            val kept =
                same.toEither { TransferFailure.NoWriteAccess }.flatMap { uri ->
                    folders.keepWriting(uri).mapLeft { TransferFailure.NoWriteAccess }
                }
            kept.fold({ why -> transfers.refuse(keys, why) }, { asked(keys, folder) })
            trace("transfer") { "write access to ${folder.value}: ${same.isSome()}" }
        }
    }

    /** A console was read again and its library changed: where the server's games stand is read from it. On the library thread. */
    fun libraryRead() {
        if (demo().isSome()) return
        held = session.catalogue().downloads(consoles(), device(), landed())
        news.held(session.catalogue(), consoles(), device())
        // The games put in are the library's from now on: a game deleted since is only on the server again.
        serving { libraryRead() }
        tell()
    }

    fun stop() {
        TransferService.of = None
    }

    /** The paired server's games as last read, each where it stands on the device, as [Sent.ServerShelf]. On the library thread. */
    private fun readShelf(): Sent.ServerShelf {
        server = session.catalogue().shelf(consoles())
        held = session.catalogue().downloads(consoles(), device(), landed())
        tell()
        return server.sent()
    }

    /** Where the server's games stand: the demo's made-up downloads, or the player's own over what the device holds. */
    private fun now(): Downloads = demo().fold({
        if (hasTransfers()) transfers.now.over(held) else held
    }) { demoDownloads.now }

    /** The names the games put in took in their folders: none read before the first download. */
    private fun landed(): Map<ServerKey, Set<FileName>> = if (hasTransfers()) transfers.putIn else emptyMap()

    /** [keys] asked for into [folder], those of a whole console put in by themselves. */
    private fun asked(keys: List<ServerKey>, folder: ContentUri) {
        transfers.ask(keys, folder, keys.filterTo(HashSet()) { it in byItself })
        byItself -= keys.toSet()
    }

    private fun finder(platform: PlatformId) = finders.after(server, now()).also { finders = it }.of(platform)

    private fun tell() = emit(SERVER_SIGNAL) { jsonOf(downloads()) }

    private fun progressed(key: ServerKey, done: Percent) =
        emit(SERVER_PROGRESS_SIGNAL) { jsonOf(Sent.ServerProgress(key.id, key.platform.value, done.value)) }

    /** [what] done to the downloads when some exist: none is made, nor any file read, before the first. */
    private fun serving(what: Transfers.() -> Unit) {
        if (hasTransfers()) transfers.what()
    }

    private fun hasTransfers(): Boolean = transfersMade.isInitialized() || transfersFile.exists()

    private fun askWriting(folder: ContentUri, keys: List<ServerKey>) {
        if (writing.ask(folder, keys) { transfers.refuse(it, TransferFailure.NoWriteAccess) } && !pickWritable(folder)) {
            writing.answered().onSome { (_, waiting) -> transfers.refuse(waiting, TransferFailure.NoWriteAccess) }
        }
    }

    /** The foreground service run for [made]'s download; one refused by Android (the app not on the screen) waits for the next start. */
    private fun serveTransfers(made: Transfers) {
        Either.catch { TransferService.start(context, made) }.onLeft { e ->
            trace("transfer") { "no foreground service: $e" }
            made.pause()
        }
    }

    private fun sentLink(link: Link): Sent.ServerLink =
        link.sent(if (link is Link.Paired) session.catalogue().shelf(consoles()).games.size else 0, session.lastAddress())

    /** Every game of [platform] the paired server holds, in its shelf's order, each with the name of its file on the server. */
    fun named(platform: PlatformId): List<Pair<ServerGame, String>> {
        if (demo().isSome() || paired().isNone()) return emptyList()
        val games = session.catalogue().shelf(consoles()).of(platform)
        val stems = session.catalogue().stems(consoles(), games.mapTo(HashSet()) { it.key })
        return games.flatMap { game -> stems.getOrNone(game.key).map { game to it }.toList() }
    }

    /** The games [ids] of [platform] on the shelf, each with the name of its file on the server; none of a demo library's. */
    fun named(platform: PlatformId, ids: Array<String>): List<Pair<ServerGame, String>> {
        val stems = session.catalogue().stems(consoles(), keys(platform, ids).toSet())
        return server.games.flatMap { game -> stems.getOrNone(game.key).map { game to it }.toList() }
    }

    /**
     * The shelf of [platform]'s boxes opened: it announces no new game any more ([Sent.ServerArrivals]). The folders are
     * looked at again, so that a game downloaded whose file the player deleted is told only on the server
     * ([SERVER_SIGNAL]) as soon as the look ends, and the labels of its games downloading or downloaded are told again,
     * those the shelf was closed for, or that were not had as they arrived.
     */
    fun shelfOpened(platform: PlatformId): Sent.ServerArrivals {
        if (demo().isNone()) {
            // The player came to see what the server holds now: games added to it since show without leaving the app.
            session.refresh()
            if (hasTransfers()) {
                transfers.recheck()
                // A game downloaded by an earlier run of the app, or whose label could not be had as it arrived, gets it here.
                transfers.hear(server.of(platform).map { it.key })
            }
        }
        return seen { shelfOpened(platform) }
    }

    /** The marks of the player's own server as [change] leaves them; none for a demo library's made-up one. */
    private fun seen(change: ServerNews.() -> ServerArrivals): Sent.ServerArrivals =
        demo().fold({ news.change() }) { ServerArrivals() }.sent()

    /** [key]'s game on the shelf; one named by its download's title while the shelf is not read yet. */
    private fun gameOf(key: ServerKey): ServerGame = server.games.firstOrNone { it.key == key }.getOrElse {
        ServerGame(key.id, transfers.title(key).getOrElse { "" }, key.platform, emptyList())
    }

    /** The games [ids] of [platform], as Godot names them; an id that is no number names none. */
    private fun keys(platform: PlatformId, ids: Array<String>): List<ServerKey> =
        ids.flatMap { id -> id.longOrNone().map { ServerKey(platform, it) }.toList() }

    private fun failedPairing(failure: PairingFailure): Failed = when (failure) {
        is PairingFailure.Address -> Failed(Code.BAD_ADDRESS, "${failure.error}")
        is PairingFailure.Server ->
            Failed(
                when (val why = failure.failure) {
                    is ServerFailure.Unreachable -> Code.SERVER_UNREACHABLE
                    // A proxy sending plain http on to https: the address is to be typed with https.
                    is ServerFailure.Refused -> if (why.status in REDIRECTS) Code.SERVER_HTTPS else Code.NOT_A_SERVER
                    else -> Code.NOT_A_SERVER
                },
                "${failure.failure}",
            )
        PairingFailure.SettingUp -> Failed(Code.NOT_A_SERVER, "RomM has no user yet")
        PairingFailure.TooOld -> Failed(Code.SERVER_TOO_OLD, "RomM before 5.0")
    }

    private companion object {
        const val USER_AGENT = "Cartouche"
        val REDIRECTS = 300..399
    }
}
