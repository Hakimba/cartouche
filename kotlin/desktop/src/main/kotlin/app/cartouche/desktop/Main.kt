// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.desktop

import app.cartouche.core.FilePath
import app.cartouche.core.launch.StartDeadline
import app.cartouche.core.library.Coming
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.GameId
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.search.Order
import app.cartouche.core.settings.Setting
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.serialization.OptionSerializer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.io.PrintWriter
import java.util.concurrent.Executors
import javax.imageio.ImageIO
import kotlin.time.TimeSource

@Serializable
private data class IncomingMessage(
    val sync_id: Option<Int> = None,
    val request_id: Option<Int> = None,
    val method: String,
    val args: List<JsonElement> = emptyList(),
)

@Serializable
private data class SyncReply(val sync_id: Int, val result: String)

@Serializable
private data class SignalPacket(val signal: String, val payload: String)

internal class CompanionApp(private val dataDir: File, private val appDataDir: File, private val writer: PrintWriter) {
    private val libraryDispatcher = Executors.newSingleThreadExecutor { r -> Thread(r, "cartouche-library") }.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + libraryDispatcher)
    private val library = LibraryService(dataDir, appDataDir)
    private val art = DesktopArtService(dataDir, appDataDir, scope, ::emitSignal)
    private val server = ServerService()
    private val pendingPick = PendingPick()
    private val pendingPicture = PendingPick()
    private val writeLock = Any()

    @Volatile
    private var lastPickedImagePath: Option<String> = None

    fun run(reader: BufferedReader) {
        try {
            while (true) {
                val line = reader.readLine() ?: break
                if (line.isBlank()) continue
                val msg = Either.catch { json.decodeFromString<IncomingMessage>(line) }.getOrNull() ?: continue
                if (msg.sync_id is Some) {
                    val result = handleSync(msg.method, msg.args)
                    writeLine(wireJson.encodeToString(SyncReply(msg.sync_id.value, result)))
                } else if (msg.request_id is Some) {
                    val reqId = msg.request_id.value
                    handleAsync(reqId, msg.method, msg.args)
                }
            }
        } finally {
            scope.cancel()
            libraryDispatcher.close()
        }
    }

    private fun handleSync(method: String, args: List<JsonElement>): String = when (method) {
        "loadCatalogFromDisk" -> {
            val supported = argStringList(args, 0).map(::PlatformId).toSet()
            val coming = Coming.of(argStringList(args, 1))
            val loaded = library.loadCatalogFromDisk(supported, coming)
            loaded.fold(
                { err -> jsonOf(Sent.CatalogSummary(emptyList(), emptyList(), listOf("${err.source}: ${err.message}"))) },
                { ok -> jsonOf(ok.catalog.sent(ok.coming)) },
            )
        }
        "loadCatalog" -> {
            val defs = argMap(args, 0)
            val profiles = argString(args, 1)
            val dataFolders = argString(args, 2)
            val supported = argStringList(args, 5).map(::PlatformId).toSet()
            val coming = Coming.of(argStringList(args, 6))
            val loaded = library.loadCatalog(defs, profiles, dataFolders, supported, coming)
            loaded.fold(
                { err -> jsonOf(Sent.CatalogSummary(emptyList(), emptyList(), listOf("${err.source}: ${err.message}"))) },
                { ok -> jsonOf(ok.catalog.sent(ok.coming)) },
            )
        }
        "artFocus" -> {
            val ids = argStringList(args, 0).map(::GameId)
            art.focus(ids, library.currentLibrary().games, library.catalogRef.catalog)
            "{}"
        }
        "setPickedLabel" -> {
            lastPickedImagePath = Some(argString(args, 0))
            "{}"
        }
        "releaseMemory" -> {
            System.gc()
            "{}"
        }
        "prepareTables" -> "{}"
        "browse" -> {
            val pid = PlatformId(argString(args, 0))
            val order = orderOf(argString(args, 1))
            val typed = argString(args, 2)
            val lib = library.currentLibrary()
            val count = lib.games.count { it.platform == pid }
            jsonOf(library.browse(pid, order, typed).sent(count))
        }
        "titleMarks" -> {
            val pid = PlatformId(argString(args, 0))
            val pos = argInt(args, 1, 0)
            val typed = argString(args, 2)
            jsonOf(library.titleMarks(pid, pos, typed).sent())
        }
        "installedPlayers" -> {
            val pid = PlatformId(argString(args, 0))
            val players =
                library.findPlatform(pid).fold(
                    { emptyList() },
                    { platform -> library.catalogRef.players.installedFor(platform).map { it.sent() } },
                )
            jsonOf(Sent.Players(players))
        }
        "curtainAllowed" -> "true"
        "battery" -> jsonOf(LinuxBattery.read())
        "padMapping" -> "\"\""
        "launchArguments" -> "[]"
        "backdrop" -> jsonOf(library.settingsStore.read().sentBackdrop())
        "serverLink" -> jsonOf(server.link())
        "stopPairing" -> {
            server.stopPairing()
            "{}"
        }
        "forgetServer" -> jsonOf(server.forget())
        "browseServer" -> jsonOf(server.browse(PlatformId(argString(args, 0)), orderOf(argString(args, 1)), argString(args, 2)))
        "serverTitleMarks" -> jsonOf(server.marks(PlatformId(argString(args, 0)), argInt(args, 1, 0), argString(args, 2)))
        "serverArt" -> "{}"
        "serverShelfOpened" -> jsonOf(server.shelfOpened(PlatformId(argString(args, 0))))
        "serverArrivals" -> jsonOf(server.arrivals())
        "serverConsolesOpened" -> jsonOf(server.consolesOpened())
        "serverDownloads" -> jsonOf(server.downloads())
        "askDownloads" -> jsonOf(server.ask(PlatformId(argString(args, 0)), argStringList(args, 1)))
        "cancelDownloads" -> jsonOf(server.cancel(PlatformId(argString(args, 0)), argStringList(args, 1)))
        "putInGames" -> jsonOf(server.putIn(PlatformId(argString(args, 0)), argStringList(args, 1)))
        "askConsole" -> jsonOf(server.askConsole(PlatformId(argString(args, 0))))
        else -> "{}"
    }

    private fun handleAsync(requestId: Int, method: String, args: List<JsonElement>) {
        when (method) {
            "pickFolder" -> {
                pendingPick.start(requestId)
                scope.launch(Dispatchers.IO) {
                    val result = LinuxPicker.pickFolder(library.catalogRef.players)
                    if (pendingPick.isCurrent(requestId)) {
                        answer(requestId, result.map { payload(Sent.Pick(it)) })
                    } else {
                        answer(requestId, Either.Left(Failure(Code.CANCELLED, "Superseded")))
                    }
                }
            }
            "pickSaveFolder" -> {
                pendingPick.start(requestId)
                scope.launch(Dispatchers.IO) {
                    val result = LinuxPicker.pickFolder(library.catalogRef.players)
                    if (pendingPick.isCurrent(requestId)) {
                        answer(requestId, result.map { payload(Sent.Pick(it)) })
                    } else {
                        answer(requestId, Either.Left(Failure(Code.CANCELLED, "Superseded")))
                    }
                }
            }
            "pickLabelPicture" -> {
                pendingPicture.start(requestId)
                scope.launch(Dispatchers.IO) {
                    val result =
                        either {
                            val path = LinuxPicker.pickImage(library.catalogRef.players).bind()
                            val img =
                                Either.catch { ImageIO.read(File(path)) }.getOrNull()
                                    ?: raise(Failure(Code.UNREADABLE_IMAGE, "Could not read image"))
                            lastPickedImagePath = Some(path)
                            payload(Sent.LabelPicture(path, img.width, img.height))
                        }
                    if (pendingPicture.isCurrent(requestId)) {
                        answer(requestId, result)
                    } else {
                        answer(requestId, Either.Left(Failure(Code.CANCELLED, "Superseded")))
                    }
                }
            }
            else ->
                onLibrary(requestId) {
                    when (method) {
                        "requestCurtainPermission" -> Either.Right(Payload.NONE)
                        "persistedFolders" -> Either.Right(payload(Sent.FolderList(emptyList())))
                        "library", "currentLibrary" -> {
                            val (lib, problem) = library.loadLibraryAnswer()
                            val (foundArt, absentIds) = art.storedArt(lib.games)
                            Either.Right(
                                payload(
                                    Sent.LibraryAnswer(
                                        library.sentLibrary(lib),
                                        foundArt,
                                        absentIds,
                                        Some(library.currentArrivals().sent()),
                                        problem,
                                    ),
                                ),
                            )
                        }
                        "useDemoLibrary" -> {
                            val count = argInt(args, 0, 12)
                            val pid = argString(args, 1).takeIf { it.isNotEmpty() }?.let(::PlatformId)
                            val lib = library.useDemoLibrary(count, pid?.let(::Some) ?: None)
                            Either.Right(payload(Sent.LibraryAnswer(library.sentLibrary(lib))))
                        }
                        "setUpPlatform" ->
                            either {
                                val pid = PlatformId(argString(args, 0))
                                val setupObj = argObject(args, 1)
                                val discs =
                                    if (setupObj["disc_grouping"]?.jsonPrimitive?.content ==
                                        "separate"
                                    ) {
                                        DiscGrouping.SEPARATE
                                    } else {
                                        DiscGrouping.GROUPED
                                    }
                                val depth =
                                    if (setupObj["folder_depth"]?.jsonPrimitive?.content ==
                                        "subfolders"
                                    ) {
                                        FolderDepth.SUBFOLDERS
                                    } else {
                                        FolderDepth.TOP_LEVEL
                                    }
                                val folder = setupObj["folder_uri"]?.jsonPrimitive?.content?.takeIf { it.isNotEmpty() }?.let(::Some) ?: None
                                val player = setupObj["player_id"]?.jsonPrimitive?.content?.takeIf { it.isNotEmpty() }?.let(::Some) ?: None
                                val variant =
                                    setupObj["variant_id"]?.jsonPrimitive?.content?.takeIf { it.isNotEmpty() }?.let(::Some) ?: None
                                val next = library.setUpPlatform(pid, discs, depth, folder, player, variant).bind()
                                payload(Sent.LibraryAnswer(library.sentLibrary(next)))
                            }
                        "previewPlatform" ->
                            either {
                                val pid = PlatformId(argString(args, 0))
                                val setupObj = argObject(args, 1)
                                val discs =
                                    if (setupObj["disc_grouping"]?.jsonPrimitive?.content ==
                                        "separate"
                                    ) {
                                        DiscGrouping.SEPARATE
                                    } else {
                                        DiscGrouping.GROUPED
                                    }
                                val depth =
                                    if (setupObj["folder_depth"]?.jsonPrimitive?.content ==
                                        "subfolders"
                                    ) {
                                        FolderDepth.SUBFOLDERS
                                    } else {
                                        FolderDepth.TOP_LEVEL
                                    }
                                val folder =
                                    setupObj["folder_uri"]?.jsonPrimitive?.content?.takeIf { it.isNotEmpty() }
                                        ?: raise(Failure(Code.NO_FOLDER, "No folder chosen"))
                                val report = library.previewPlatform(pid, depth, discs, folder).bind()
                                payload(Sent.PreviewAnswer(report))
                            }
                        "scanPlatform" ->
                            either {
                                val pid = PlatformId(argString(args, 0))
                                val (next, report) = library.scanPlatform(pid).bind()
                                payload(Sent.ScanAnswer(library.sentLibrary(next), report, library.currentArrivals().sent()))
                            }
                        "refreshPlatform" ->
                            either {
                                val pid = PlatformId(argString(args, 0))
                                val changed = library.refreshPlatform(pid).bind()
                                payload(Sent.RefreshAnswer(library.currentArrivals().sent(), changed.map { library.sentLibrary(it) }))
                            }
                        "enterConsole" -> {
                            val pid = PlatformId(argString(args, 0))
                            Either.Right(payload(Sent.ArrivalsAnswer(library.enterConsole(pid).sent())))
                        }
                        "leaveGame" -> {
                            val gid = GameId(argString(args, 0))
                            Either.Right(payload(Sent.ArrivalsAnswer(library.leaveGame(gid).sent())))
                        }
                        "removePlatform" ->
                            either {
                                val pid = PlatformId(argString(args, 0))
                                val next = library.removePlatform(pid, art.store).bind()
                                payload(Sent.LibraryAnswer(library.sentLibrary(next)))
                            }
                        "selectGame" -> library.selectGame(GameId(argString(args, 0))).map { Payload.NONE }
                        "renameGame" ->
                            either {
                                val game = library.renameGame(GameId(argString(args, 0)), argString(args, 1)).bind()
                                payload(Sent.Renamed(game.shownTitle, game.displayName.map { game.title }))
                            }
                        "orderConsoles" -> library.orderConsoles(argStringList(args, 0).map(::PlatformId)).map { Payload.NONE }
                        "placeConsole" ->
                            either {
                                val order = library.placeConsole(PlatformId(argString(args, 0)), argInt(args, 1, 0)).bind()
                                payload(Sent.Placed(order.map { it.value }))
                            }
                        "settings" -> {
                            val s = library.settingsStore.read()
                            val first = s.isFirstLaunch(library.currentLibrary())
                            Either.Right(payload(s.sent(first)))
                        }
                        "saveSetting" ->
                            either {
                                val key = argString(args, 0)
                                val value = argString(args, 1)
                                val before = library.settingsStore.read()
                                val updated =
                                    Setting.change(before, key, value).getOrElse {
                                        raise(Failure(Code.INVALID_REQUEST, "Invalid value $value for $key"))
                                    }
                                library.settingsStore.write(updated)
                                val first = updated.isFirstLaunch(library.currentLibrary())
                                payload(updated.sent(first))
                            }
                        "labelVariants" ->
                            either {
                                val game = library.findGame(GameId(argString(args, 0))).bind()
                                payload(art.labelVariants(game, library.catalogRef.catalog))
                            }
                        "chooseLabel" ->
                            either {
                                val game = library.findGame(GameId(argString(args, 0))).bind()
                                val region = argString(args, 1)
                                val source = argString(args, 2)
                                val answer = art.chooseLabel(game, region, source, library.catalogRef.catalog).bind()
                                payload(answer)
                            }
                        "keepOwnLabel" ->
                            either {
                                val gameId = GameId(argString(args, 0))
                                val src = lastPickedImagePath.getOrElse { raise(Failure(Code.NO_IMAGE, "No picture picked")) }
                                payload(art.keepOwnLabel(gameId, src).bind())
                            }
                        "checkLaunch" ->
                            either {
                                val req = argObject(args, 0)
                                val gameId = GameId(req["game_id"]?.jsonPrimitive?.content.orEmpty())
                                val disc = req["disc"]?.jsonPrimitive?.intOrNull ?: 0
                                val game = library.findGame(gameId).bind()
                                val platform = library.findPlatform(game.platform).bind()
                                val setup = library.currentLibrary().setup(platform.id)
                                val discFile = game.discs.getOrNull(disc) ?: game.discs.first()
                                val filePath = discFile.file.path.getOrElse { FilePath(discFile.file.uri.value) }
                                library.catalogRef.players.checkLaunch(platform, setup.player, discFile.file.name, filePath).bind()
                                payload(Sent.LaunchCheck())
                            }
                        "launchGame" ->
                            either {
                                val req = argObject(args, 0)
                                val gameId = GameId(req["game_id"]?.jsonPrimitive?.content.orEmpty())
                                val disc = req["disc"]?.jsonPrimitive?.intOrNull ?: 0
                                val withinMs = req["within_ms"]?.jsonPrimitive?.intOrNull ?: 4500
                                val deadline =
                                    StartDeadline.ofMillis(withinMs).getOrElse {
                                        raise(Failure(Code.INVALID_REQUEST, "Invalid launch deadline"))
                                    }
                                val started = TimeSource.Monotonic.markNow()
                                val game = library.findGame(gameId).bind()
                                val platform = library.findPlatform(game.platform).bind()
                                val setup = library.currentLibrary().setup(platform.id)
                                val discFile = game.discs.getOrNull(disc) ?: game.discs.first()
                                val filePath = discFile.file.path.getOrElse { FilePath(discFile.file.uri.value) }
                                val argv =
                                    library.catalogRef.players
                                        .checkLaunch(
                                            platform,
                                            setup.player,
                                            discFile.file.name,
                                            filePath,
                                        ).bind()
                                ensure(deadline.allows(started.elapsedNow())) { Failure(Code.TOO_LATE, "Launch deadline passed") }
                                val process =
                                    Either
                                        .catch { ProcessBuilder(argv).inheritIO().start() }
                                        .getOrElse { e -> raise(Failure(Code.UNEXPECTED, "Failed to launch: $e")) }
                                emitSignal(AWAY_SIGNAL, jsonOf(Sent.AwayChanged(true)))
                                scope.launch(Dispatchers.IO) {
                                    Either.catch { process.waitFor() }
                                    emitSignal(AWAY_SIGNAL, jsonOf(Sent.AwayChanged(false)))
                                }
                                Payload.NONE
                            }
                        "serverShelf" -> Either.Right(payload(server.shelf()))
                        "serverConsoles" -> Either.Right(payload(server.serverConsoles()))
                        "leaveServerGame" -> Either.Right(payload(server.arrivals()))
                        "pairServer" -> Either.Left(Failure(Code.UNEXPECTED, "RomM pairing is not supported on desktop yet"))
                        "testServer" -> Either.Left(Failure(Code.BAD_ADDRESS, "RomM testing is not supported on desktop yet"))
                        "serverIcon" -> Either.Left(Failure(Code.NO_ICON, "No server icon"))
                        else -> Either.Left(Failure(Code.INVALID_REQUEST, "Unknown method $method"))
                    }
                }
        }
    }

    private fun onLibrary(requestId: Int, block: suspend () -> Either<Failure, Payload>) {
        scope.launch {
            val res = Either.catch { block() }.getOrElse { Either.Left(Failure(Code.UNEXPECTED, it.toString())) }
            answer(requestId, res)
        }
    }

    private fun answer(requestId: Int, result: Either<Failure, Payload>) {
        val encoded = result.encodeAnswer(requestId, Some(library.currentRevision()))
        emitSignal(ANSWERED_SIGNAL, encoded)
    }

    private fun emitSignal(signal: String, payloadJson: String) {
        writeLine(wireJson.encodeToString(SignalPacket(signal, payloadJson)))
    }

    private fun writeLine(line: String) {
        synchronized(writeLock) {
            writer.println(line)
            writer.flush()
        }
    }

    private fun orderOf(name: String): Order = when (name) {
        "region" -> Order.REGION
        "state" -> Order.STATE
        else -> Order.TITLE
    }

    private fun argString(args: List<JsonElement>, index: Int): String = (args.getOrNull(index) as? JsonPrimitive)?.content.orEmpty()

    private fun argInt(args: List<JsonElement>, index: Int, default: Int): Int =
        (args.getOrNull(index) as? JsonPrimitive)?.intOrNull ?: default

    private fun argObject(args: List<JsonElement>, index: Int): JsonObject =
        (args.getOrNull(index) as? JsonObject) ?: JsonObject(emptyMap())

    private fun argStringList(args: List<JsonElement>, index: Int): List<String> =
        (args.getOrNull(index) as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content }.orEmpty()

    private fun argMap(args: List<JsonElement>, index: Int): Map<String, String> = (args.getOrNull(index) as? JsonObject)
        ?.mapValues { (_, v) -> (v as? JsonPrimitive)?.content.orEmpty() }
        .orEmpty()

    companion object {
        private val json = Json { ignoreUnknownKeys = true }
    }
}

public fun main(args: Array<String>) {
    var dataDirArg: Option<String> = None
    var appDataDirArg: Option<String> = None
    for (arg in args) {
        when {
            arg.startsWith("--data-dir=") -> dataDirArg = Some(arg.removePrefix("--data-dir="))
            arg.startsWith("--app-data-dir=") -> appDataDirArg = Some(arg.removePrefix("--app-data-dir="))
        }
    }
    val xdgData =
        System.getenv("XDG_DATA_HOME")?.takeIf { it.isNotEmpty() }
            ?: "${System.getProperty("user.home")}/.local/share"
    val dataDir = File(dataDirArg.getOrElse { "$xdgData/cartouche" }).apply { mkdirs() }
    val appDataDir = File(appDataDirArg.getOrElse { "app/data" })
    val writer = PrintWriter(System.out, true)
    val reader = BufferedReader(InputStreamReader(System.`in`))
    CompanionApp(dataDir, appDataDir, writer).run(reader)
}
