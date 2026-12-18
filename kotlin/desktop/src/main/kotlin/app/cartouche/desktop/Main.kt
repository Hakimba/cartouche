// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.desktop

import app.cartouche.core.art.LabelFraming
import app.cartouche.core.launch.StartDeadline
import app.cartouche.core.library.Coming
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.search.Order
import app.cartouche.core.settings.Setting
import app.cartouche.wire.ANSWERED_SIGNAL
import app.cartouche.wire.AWAY_SIGNAL
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Payload
import app.cartouche.wire.Sent
import app.cartouche.wire.answered
import app.cartouche.wire.failed
import app.cartouche.wire.jsonOf
import app.cartouche.wire.payload
import app.cartouche.wire.sent
import app.cartouche.wire.sentBackdrop
import app.cartouche.wire.wireJson
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.serialization.OptionSerializer
import arrow.core.toOption
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.elementDescriptors
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonClassDiscriminator
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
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
    val args: JsonArray = JsonArray(emptyList()),
)

@Serializable
private data class SyncReply(val sync_id: Int, val result: Option<String> = None, val error: Option<String> = None)

@Serializable
private data class SignalPacket(val signal: String, val payload: String)

@Serializable
internal data class SetupArg(
    val disc_grouping: DiscGrouping = DiscGrouping.GROUPED,
    val folder_depth: FolderDepth = FolderDepth.TOP_LEVEL,
    val folder_uri: String = "",
    val player_id: String = "",
    val variant_id: String = "",
)

@Serializable
internal data class LaunchCheckArg(val game_id: String, val disc: Int = 0)

@Serializable
internal data class LaunchGameArg(val game_id: String, val disc: Int = 0, val within_ms: Int = 4500)

@OptIn(ExperimentalSerializationApi::class)
@Serializable
@JsonClassDiscriminator("method")
internal sealed interface SyncRequest {
    @Serializable
    @SerialName("loadCatalogFromDisk")
    data class LoadCatalogFromDisk(val supported: List<String>, val coming: List<String>) : SyncRequest

    @Serializable
    @SerialName("loadCatalog")
    data class LoadCatalog(
        val definitions: Map<String, String>,
        val profiles: String,
        val dataFolders: String,
        val curtains: String = "",
        val saves: String = "",
        val supported: List<String> = emptyList(),
        val coming: List<String> = emptyList(),
    ) : SyncRequest

    @Serializable
    @SerialName("artFocus")
    data class ArtFocus(val gameIds: List<String>) : SyncRequest

    @Serializable
    @SerialName("releaseMemory")
    data object ReleaseMemory : SyncRequest

    @Serializable
    @SerialName("prepareTables")
    data class PrepareTables(val platformId: String = "") : SyncRequest

    @Serializable
    @SerialName("browse")
    data class Browse(val platformId: String, val order: String, val typed: String) : SyncRequest

    @Serializable
    @SerialName("titleMarks")
    data class TitleMarks(val platformId: String, val position: Int, val typed: String) : SyncRequest

    @Serializable
    @SerialName("installedPlayers")
    data class InstalledPlayers(val platformId: String) : SyncRequest

    @Serializable
    @SerialName("curtainAllowed")
    data object CurtainAllowed : SyncRequest

    @Serializable
    @SerialName("battery")
    data object Battery : SyncRequest

    @Serializable
    @SerialName("padMapping")
    data class PadMapping(val guid: String = "") : SyncRequest

    @Serializable
    @SerialName("launchArguments")
    data object LaunchArguments : SyncRequest

    @Serializable
    @SerialName("backdrop")
    data object Backdrop : SyncRequest

    @Serializable
    @SerialName("serverLink")
    data object ServerLink : SyncRequest

    @Serializable
    @SerialName("stopPairing")
    data object StopPairing : SyncRequest

    @Serializable
    @SerialName("forgetServer")
    data object ForgetServer : SyncRequest

    @Serializable
    @SerialName("browseServer")
    data class BrowseServer(val platformId: String, val order: String, val typed: String) : SyncRequest

    @Serializable
    @SerialName("serverTitleMarks")
    data class ServerTitleMarks(val platformId: String, val position: Int, val typed: String) : SyncRequest

    @Serializable
    @SerialName("serverArt")
    data class ServerArt(val platformId: String = "", val ids: List<String> = emptyList()) : SyncRequest

    @Serializable
    @SerialName("serverShelfOpened")
    data class ServerShelfOpened(val platformId: String) : SyncRequest

    @Serializable
    @SerialName("serverArrivals")
    data object ServerArrivals : SyncRequest

    @Serializable
    @SerialName("serverConsolesOpened")
    data object ServerConsolesOpened : SyncRequest

    @Serializable
    @SerialName("serverDownloads")
    data object ServerDownloads : SyncRequest

    @Serializable
    @SerialName("askDownloads")
    data class AskDownloads(val platformId: String, val ids: List<String>) : SyncRequest

    @Serializable
    @SerialName("cancelDownloads")
    data class CancelDownloads(val platformId: String, val ids: List<String>) : SyncRequest

    @Serializable
    @SerialName("putInGames")
    data class PutInGames(val platformId: String, val ids: List<String>) : SyncRequest

    @Serializable
    @SerialName("askConsole")
    data class AskConsole(val platformId: String) : SyncRequest
}

@OptIn(ExperimentalSerializationApi::class)
@Serializable
@JsonClassDiscriminator("method")
internal sealed interface AsyncRequest {
    @Serializable
    @SerialName("pickFolder")
    data object PickFolder : AsyncRequest

    @Serializable
    @SerialName("pickSaveFolder")
    data class PickSaveFolder(val emulator: String = "", val console: String = "") : AsyncRequest

    @Serializable
    @SerialName("pickLabelPicture")
    data object PickLabelPicture : AsyncRequest

    @Serializable
    @SerialName("requestCurtainPermission")
    data object RequestCurtainPermission : AsyncRequest

    @Serializable
    @SerialName("persistedFolders")
    data object PersistedFolders : AsyncRequest

    @Serializable
    @SerialName("library")
    data object GetLibrary : AsyncRequest

    @Serializable
    @SerialName("currentLibrary")
    data object CurrentLibrary : AsyncRequest

    @Serializable
    @SerialName("useDemoLibrary")
    data class UseDemoLibrary(val count: Int = 12, val platformId: String = "") : AsyncRequest

    @Serializable
    @SerialName("setUpPlatform")
    data class SetUpPlatform(val platformId: String, val setup: SetupArg) : AsyncRequest

    @Serializable
    @SerialName("previewPlatform")
    data class PreviewPlatform(val platformId: String, val setup: SetupArg) : AsyncRequest

    @Serializable
    @SerialName("scanPlatform")
    data class ScanPlatform(val platformId: String) : AsyncRequest

    @Serializable
    @SerialName("refreshPlatform")
    data class RefreshPlatform(val platformId: String) : AsyncRequest

    @Serializable
    @SerialName("enterConsole")
    data class EnterConsole(val platformId: String) : AsyncRequest

    @Serializable
    @SerialName("leaveGame")
    data class LeaveGame(val gameId: String) : AsyncRequest

    @Serializable
    @SerialName("removePlatform")
    data class RemovePlatform(val platformId: String) : AsyncRequest

    @Serializable
    @SerialName("selectGame")
    data class SelectGame(val gameId: String) : AsyncRequest

    @Serializable
    @SerialName("renameGame")
    data class RenameGame(val gameId: String, val name: String) : AsyncRequest

    @Serializable
    @SerialName("orderConsoles")
    data class OrderConsoles(val platformIds: List<String>) : AsyncRequest

    @Serializable
    @SerialName("placeConsole")
    data class PlaceConsole(val platformId: String, val gap: Int) : AsyncRequest

    @Serializable
    @SerialName("settings")
    data object GetSettings : AsyncRequest

    @Serializable
    @SerialName("saveSetting")
    data class SaveSetting(val key: String, val value: String) : AsyncRequest

    @Serializable
    @SerialName("labelVariants")
    data class LabelVariants(val gameId: String) : AsyncRequest

    @Serializable
    @SerialName("chooseLabel")
    data class ChooseLabel(val gameId: String, val region: String, val source: String) : AsyncRequest

    @Serializable
    @SerialName("keepOwnLabel")
    data class KeepOwnLabel(val gameId: String, val zoom: Double, val x: Double, val y: Double, val proportion: Double) : AsyncRequest

    @Serializable
    @SerialName("checkLaunch")
    data class CheckLaunch(val request: LaunchCheckArg) : AsyncRequest

    @Serializable
    @SerialName("launchGame")
    data class LaunchGame(val request: LaunchGameArg) : AsyncRequest

    @Serializable
    @SerialName("serverShelf")
    data object ServerShelf : AsyncRequest

    @Serializable
    @SerialName("serverConsoles")
    data object ServerConsoles : AsyncRequest

    @Serializable
    @SerialName("leaveServerGame")
    data class LeaveServerGame(val platformId: String = "", val gameId: String = "") : AsyncRequest

    @Serializable
    @SerialName("pairServer")
    data class PairServer(val address: String = "") : AsyncRequest

    @Serializable
    @SerialName("testServer")
    data class TestServer(val address: String = "") : AsyncRequest

    @Serializable
    @SerialName("serverIcon")
    data class ServerIcon(val slug: String = "") : AsyncRequest
}

internal class CompanionApp(
    private val dataDir: File,
    private val appDataDir: File,
    private val writer: PrintWriter,
    private val picker: FilePicker = LinuxPicker,
) {
    private val libraryDispatcher = Executors.newSingleThreadExecutor { r -> Thread(r, "cartouche-library") }.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + libraryDispatcher)
    private val library = DesktopLibrary(dataDir, appDataDir)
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
                val line =
                    when (val next = reader.readLine().toOption()) {
                        is Some -> next.value
                        None -> break
                    }
                if (line.isBlank()) continue
                val parsed = Either.catch { json.decodeFromString<IncomingMessage>(line) }
                parsed.fold(
                    { err -> replyMalformed(line, err.message.toOption().getOrElse { err.toString() }) },
                    { msg -> dispatch(msg) },
                )
            }
        } finally {
            scope.cancel()
            libraryDispatcher.close()
        }
    }

    private fun replyMalformed(line: String, detail: String) {
        val obj = Either.catch { json.parseToJsonElement(line).jsonObject }.getOrElse { return }
        val syncId =
            obj["sync_id"]
                .toOption()
                .flatMap { Either.catch { it.jsonPrimitive.int }.getOrNone() }
        if (syncId is Some) {
            writeLine(wireJson.encodeToString(SyncReply(syncId.value, error = Some("Malformed request: $detail"))))
            return
        }
        val reqId =
            obj["request_id"]
                .toOption()
                .flatMap { Either.catch { it.jsonPrimitive.int }.getOrNone() }
        reqId.onSome { id ->
            answer(id, Either.Left(Failed(Code.INVALID_REQUEST, "Malformed request: $detail")))
        }
    }

    private fun dispatch(msg: IncomingMessage) {
        when {
            msg.sync_id is Some -> {
                val sid = msg.sync_id.value
                val reply =
                    decodeSync(msg.method, msg.args).fold(
                        { err -> SyncReply(sid, error = Some(err)) },
                        { req ->
                            Either
                                .catch { handleSync(req) }
                                .fold(
                                    { e -> SyncReply(sid, error = Some(e.message.toOption().getOrElse { e.toString() })) },
                                    { res -> SyncReply(sid, result = Some(res)) },
                                )
                        },
                    )
                writeLine(wireJson.encodeToString(reply))
            }
            msg.request_id is Some -> {
                val reqId = msg.request_id.value
                decodeAsync(msg.method, msg.args).fold(
                    { err -> answer(reqId, Either.Left(Failed(Code.INVALID_REQUEST, err))) },
                    { req -> handleAsync(reqId, req) },
                )
            }
        }
    }

    private fun handleSync(req: SyncRequest): String = when (req) {
        is SyncRequest.LoadCatalogFromDisk -> {
            val loaded = library.loadCatalogFromDisk(req.supported.map(::PlatformId).toSet(), Coming.of(req.coming))
            loaded.fold(
                { err -> jsonOf(Sent.CatalogSummary(emptyList(), emptyList(), listOf("${err.source}: ${err.message}"))) },
                { ok -> jsonOf(ok.catalog.sent(ok.coming)) },
            )
        }
        is SyncRequest.LoadCatalog -> {
            val loaded =
                library.loadCatalog(
                    req.definitions,
                    req.profiles,
                    req.dataFolders,
                    req.supported.map(::PlatformId).toSet(),
                    Coming.of(req.coming),
                )
            loaded.fold(
                { err -> jsonOf(Sent.CatalogSummary(emptyList(), emptyList(), listOf("${err.source}: ${err.message}"))) },
                { ok -> jsonOf(ok.catalog.sent(ok.coming)) },
            )
        }
        is SyncRequest.ArtFocus -> {
            val ids = req.gameIds.map(::GameId)
            scope.launch {
                art.focus(ids, library.currentLibrary().games, library.catalogRef.catalog)
            }
            "{}"
        }
        SyncRequest.ReleaseMemory -> {
            System.gc()
            "{}"
        }
        is SyncRequest.PrepareTables -> {
            if (req.platformId.isNotEmpty()) {
                scope.launch(Dispatchers.IO) { library.prepareTables(PlatformId(req.platformId)) }
            }
            "{}"
        }
        is SyncRequest.Browse -> {
            val (view, count) = library.browse(PlatformId(req.platformId), orderOf(req.order), req.typed)
            jsonOf(view.sent(count))
        }
        is SyncRequest.TitleMarks ->
            jsonOf(library.titleMarks(PlatformId(req.platformId), req.position, req.typed).sent())
        is SyncRequest.InstalledPlayers -> {
            val players =
                library.findPlatform(PlatformId(req.platformId)).fold(
                    { _: Failed -> emptyList() },
                    { platform -> library.catalogRef.players.installedFor(platform).map { it.sent() } },
                )
            jsonOf(Sent.Players(players))
        }
        SyncRequest.CurtainAllowed -> "true"
        SyncRequest.Battery -> jsonOf(LinuxBattery.read())
        is SyncRequest.PadMapping -> ""
        SyncRequest.LaunchArguments -> "[]"
        SyncRequest.Backdrop -> jsonOf(library.settingsStore.get().sentBackdrop())
        SyncRequest.ServerLink -> jsonOf(server.link())
        SyncRequest.StopPairing -> {
            server.stopPairing()
            "{}"
        }
        SyncRequest.ForgetServer -> jsonOf(server.forget())
        is SyncRequest.BrowseServer -> jsonOf(server.browse(PlatformId(req.platformId), orderOf(req.order), req.typed))
        is SyncRequest.ServerTitleMarks -> jsonOf(server.marks(PlatformId(req.platformId), req.position, req.typed))
        is SyncRequest.ServerArt -> "{}"
        is SyncRequest.ServerShelfOpened -> jsonOf(server.shelfOpened(PlatformId(req.platformId)))
        SyncRequest.ServerArrivals -> jsonOf(server.arrivals())
        SyncRequest.ServerConsolesOpened -> jsonOf(server.consolesOpened())
        SyncRequest.ServerDownloads -> jsonOf(server.downloads())
        is SyncRequest.AskDownloads -> jsonOf(server.ask(PlatformId(req.platformId), req.ids))
        is SyncRequest.CancelDownloads -> jsonOf(server.cancel(PlatformId(req.platformId), req.ids))
        is SyncRequest.PutInGames -> jsonOf(server.putIn(PlatformId(req.platformId), req.ids))
        is SyncRequest.AskConsole -> jsonOf(server.askConsole(PlatformId(req.platformId)))
    }

    private fun handleAsync(requestId: Int, req: AsyncRequest) {
        when (req) {
            AsyncRequest.PickFolder -> handlePickFolder(requestId, "Choose games folder")
            is AsyncRequest.PickSaveFolder -> handlePickFolder(requestId, "Choose saves folder")
            AsyncRequest.PickLabelPicture -> {
                pendingPicture.start(requestId)
                scope.launch(Dispatchers.IO) {
                    val result =
                        either {
                            val path = picker.pickImage(library.catalogRef.players).bind()
                            readPickedImage(path).bind()
                        }
                    if (pendingPicture.isCurrent(requestId)) {
                        answer(requestId, result)
                    } else {
                        answer(requestId, Either.Left(Failed(Code.CANCELLED, "Superseded")))
                    }
                }
            }
            else -> onLibrary(requestId) { handleLibraryAsync(req) }
        }
    }

    private fun handlePickFolder(requestId: Int, title: String) {
        pendingPick.start(requestId)
        scope.launch(Dispatchers.IO) {
            val result = picker.pickFolder(library.catalogRef.players, title)
            if (pendingPick.isCurrent(requestId)) {
                answer(requestId, result.map { payload(Sent.Pick(it)) })
            } else {
                answer(requestId, Either.Left(Failed(Code.CANCELLED, "Superseded")))
            }
        }
    }

    private fun readPickedImage(path: String): Either<Failed, Payload> = either {
        val img =
            Either
                .catch { ImageIO.read(File(path)).toOption() }
                .getOrElse { None }
                .getOrElse { raise(Failed(Code.UNREADABLE_IMAGE, "Could not read image")) }
        lastPickedImagePath = Some(path)
        payload(Sent.LabelPicture(path, img.width, img.height))
    }

    private fun handleLibraryAsync(req: AsyncRequest): Either<Failed, Payload> = when (req) {
        AsyncRequest.PickFolder,
        is AsyncRequest.PickSaveFolder,
        AsyncRequest.PickLabelPicture,
        -> Either.Left(Failed(Code.UNEXPECTED, "Pick requests are handled off the library thread"))
        AsyncRequest.RequestCurtainPermission -> Either.Right(Payload.NONE)
        AsyncRequest.PersistedFolders -> Either.Right(payload(Sent.FolderList(emptyList())))
        AsyncRequest.GetLibrary, AsyncRequest.CurrentLibrary -> {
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
        is AsyncRequest.UseDemoLibrary ->
            either {
                val pid = if (req.platformId.isNotEmpty()) Some(PlatformId(req.platformId)) else None
                val lib = library.useDemoLibrary(req.count, pid).bind()
                payload(Sent.LibraryAnswer(library.sentLibrary(lib)))
            }
        is AsyncRequest.SetUpPlatform ->
            either {
                val next =
                    library
                        .setUpPlatform(
                            PlatformId(req.platformId),
                            req.setup.disc_grouping,
                            req.setup.folder_depth,
                            req.setup.folder_uri,
                            req.setup.player_id,
                            if (req.setup.variant_id.isNotEmpty()) Some(req.setup.variant_id) else None,
                        ).bind()
                payload(Sent.LibraryAnswer(library.sentLibrary(next)))
            }
        is AsyncRequest.PreviewPlatform ->
            either {
                ensure(req.setup.folder_uri.isNotEmpty()) { Failed(Code.NO_FOLDER, "No folder chosen") }
                val report =
                    library
                        .previewPlatform(
                            PlatformId(req.platformId),
                            req.setup.folder_depth,
                            req.setup.disc_grouping,
                            req.setup.folder_uri,
                        ).bind()
                payload(Sent.PreviewAnswer(report))
            }
        is AsyncRequest.ScanPlatform ->
            either {
                val (next, report) = library.scanPlatform(PlatformId(req.platformId)).bind()
                payload(Sent.ScanAnswer(library.sentLibrary(next), report, library.currentArrivals().sent()))
            }
        is AsyncRequest.RefreshPlatform ->
            either {
                val reread = library.refreshPlatform(PlatformId(req.platformId)).bind()
                payload(Sent.RefreshAnswer(reread.arrivals.sent(), reread.library.map { library.sentLibrary(it) }))
            }
        is AsyncRequest.EnterConsole ->
            library.enterConsole(PlatformId(req.platformId)).map { payload(Sent.ArrivalsAnswer(it.sent())) }
        is AsyncRequest.LeaveGame ->
            library.leaveGame(GameId(req.gameId)).map { payload(Sent.ArrivalsAnswer(it.sent())) }
        is AsyncRequest.RemovePlatform ->
            either {
                val next = library.removePlatform(PlatformId(req.platformId), art.store).bind()
                payload(Sent.LibraryAnswer(library.sentLibrary(next)))
            }
        is AsyncRequest.SelectGame -> library.selectGame(GameId(req.gameId)).map { Payload.NONE }
        is AsyncRequest.RenameGame ->
            either {
                val game = library.renameGame(GameId(req.gameId), req.name).bind()
                payload(Sent.Renamed(game.shownTitle, game.displayName.map { game.title }))
            }
        is AsyncRequest.OrderConsoles ->
            library.orderConsoles(req.platformIds.map(::PlatformId)).map { Payload.NONE }
        is AsyncRequest.PlaceConsole ->
            either {
                val order = library.placeConsole(PlatformId(req.platformId), req.gap).bind()
                payload(Sent.Placed(order))
            }
        AsyncRequest.GetSettings -> {
            val s = library.settingsStore.get()
            val first = s.isFirstLaunch(library.currentLibrary())
            Either.Right(payload(s.sent(first)))
        }
        is AsyncRequest.SaveSetting ->
            either {
                val before = library.settingsStore.get()
                val updated =
                    Setting.change(before, req.key, req.value).getOrElse {
                        raise(Failed(Code.INVALID_REQUEST, "Invalid value ${req.value} for ${req.key}"))
                    }
                library.settingsStore.set(updated).mapLeft { it.failed }.bind()
                val first = updated.isFirstLaunch(library.currentLibrary())
                payload(updated.sent(first))
            }
        is AsyncRequest.LabelVariants ->
            either {
                val game = library.findGame(GameId(req.gameId)).bind()
                payload(art.labelVariants(game, library.catalogRef.catalog))
            }
        is AsyncRequest.ChooseLabel ->
            either {
                val game = library.findGame(GameId(req.gameId)).bind()
                val (answer, choice) = art.chooseLabel(game, req.region, req.source, library.catalogRef.catalog).bind()
                library.chooseLabel(game.id, choice).bind()
                payload(answer)
            }
        is AsyncRequest.KeepOwnLabel ->
            either {
                val gameId = GameId(req.gameId)
                library.findGame(gameId).bind()
                val src = lastPickedImagePath.getOrElse { raise(Failed(Code.NO_IMAGE, "No picture picked")) }
                val framing = LabelFraming(req.zoom, req.x, req.y, req.proportion)
                val answer = art.keepOwnLabel(gameId, src, framing).bind()
                library.chooseLabel(gameId, LabelChoice.Own).bind()
                payload(answer)
            }
        is AsyncRequest.CheckLaunch ->
            either {
                val choice = library.launchChoice(GameId(req.request.game_id), Some(req.request.disc)).bind()
                val platform = library.findPlatform(choice.game.platform).bind()
                val filePath = library.launchPath(choice.file.path, choice.file.uri)
                library.catalogRef.players.checkLaunch(platform, choice.setup.player, choice.file.name, filePath).bind()
                payload(Sent.LaunchCheck())
            }
        is AsyncRequest.LaunchGame ->
            either {
                val deadline =
                    StartDeadline
                        .ofMillis(req.request.within_ms)
                        .getOrElse { raise(Failed(Code.INVALID_REQUEST, "Invalid launch deadline")) }
                val started = TimeSource.Monotonic.markNow()
                val choice = library.launchChoice(GameId(req.request.game_id), Some(req.request.disc)).bind()
                val platform = library.findPlatform(choice.game.platform).bind()
                val filePath = library.launchPath(choice.file.path, choice.file.uri)
                val argv =
                    library.catalogRef.players
                        .checkLaunch(
                            platform,
                            choice.setup.player,
                            choice.file.name,
                            filePath,
                        ).bind()
                ensure(deadline.allows(started.elapsedNow())) { Failed(Code.TOO_LATE, "Launch deadline passed") }
                val process =
                    Either
                        .catch { startEmulator(argv) }
                        .getOrElse { e -> raise(Failed(Code.UNEXPECTED, "Failed to launch: $e")) }
                library.recordLaunch(choice.game.id, choice.disc)
                emitSignal(AWAY_SIGNAL, jsonOf(Sent.AwayChanged(true)))
                scope.launch(Dispatchers.IO) {
                    Either.catch { process.waitFor() }
                    emitSignal(AWAY_SIGNAL, jsonOf(Sent.AwayChanged(false)))
                }
                Payload.NONE
            }
        AsyncRequest.ServerShelf -> Either.Right(payload(server.shelf()))
        AsyncRequest.ServerConsoles -> Either.Right(payload(server.serverConsoles()))
        is AsyncRequest.LeaveServerGame -> Either.Right(payload(server.arrivals()))
        is AsyncRequest.PairServer -> Either.Left(Failed(Code.UNEXPECTED, "RomM pairing is not supported on desktop yet"))
        is AsyncRequest.TestServer -> Either.Left(Failed(Code.BAD_ADDRESS, "RomM testing is not supported on desktop yet"))
        is AsyncRequest.ServerIcon -> Either.Left(Failed(Code.NO_ICON, "No server icon"))
    }

    private fun onLibrary(requestId: Int, block: suspend () -> Either<Failed, Payload>) {
        scope.launch {
            val res = Either.catch { block() }.getOrElse { Either.Left(Failed(Code.UNEXPECTED, it.toString())) }
            answer(requestId, res)
        }
    }

    private fun answer(requestId: Int, result: Either<Failed, Payload>) {
        val encoded = answered(requestId, Some(library.currentRevision()), result)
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

    companion object {
        private val json = Json { ignoreUnknownKeys = false }

        @OptIn(ExperimentalSerializationApi::class)
        private val syncDescriptors: Map<String, SerialDescriptor> = descriptorsOf(SyncRequest.serializer())

        @OptIn(ExperimentalSerializationApi::class)
        private val asyncDescriptors: Map<String, SerialDescriptor> = descriptorsOf(AsyncRequest.serializer())

        @OptIn(ExperimentalSerializationApi::class)
        private fun <T> descriptorsOf(serializer: KSerializer<T>): Map<String, SerialDescriptor> = serializer.descriptor
            .getElementDescriptor(1)
            .elementDescriptors
            .associateBy { it.serialName }

        internal fun decodeSync(method: String, args: JsonArray): Either<String, SyncRequest> =
            decode(method, args, syncDescriptors, SyncRequest.serializer())

        internal fun decodeAsync(method: String, args: JsonArray): Either<String, AsyncRequest> =
            decode(method, args, asyncDescriptors, AsyncRequest.serializer())

        @OptIn(ExperimentalSerializationApi::class)
        private fun <T> decode(
            method: String,
            args: JsonArray,
            descriptors: Map<String, SerialDescriptor>,
            serializer: KSerializer<T>,
        ): Either<String, T> {
            val desc = descriptors[method].toOption().getOrElse { return Either.Left("Unknown method: $method") }
            if (args.size > desc.elementsCount) {
                return Either.Left("Too many arguments for $method: expected at most ${desc.elementsCount}, got ${args.size}")
            }
            val fields = LinkedHashMap<String, JsonElement>(args.size + 1)
            fields["method"] = JsonPrimitive(method)
            for (i in args.indices) {
                fields[desc.getElementName(i)] = args[i]
            }
            return Either
                .catch { json.decodeFromJsonElement(serializer, JsonObject(fields)) }
                .mapLeft { it.message.toOption().getOrElse { it.toString() } }
        }

        internal fun startEmulator(argv: List<String>): Process {
            val devNull = File("/dev/null")
            val builder =
                ProcessBuilder(argv)
                    .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                    .redirectError(ProcessBuilder.Redirect.DISCARD)
            if (devNull.exists()) {
                builder.redirectInput(ProcessBuilder.Redirect.from(devNull))
            }
            return builder.start().also { process ->
                if (!devNull.exists()) {
                    process.outputStream.close()
                }
            }
        }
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
    val home = System.getProperty("user.home").toOption().getOrElse { "" }
    val xdgData =
        System
            .getenv("XDG_DATA_HOME")
            .toOption()
            .filter { it.isNotEmpty() }
            .getOrElse { "$home/.local/share" }
    val dataDir = File(dataDirArg.getOrElse { "$xdgData/cartouche" }).apply { mkdirs() }
    val appDataDir = File(appDataDirArg.getOrElse { "app/data" })
    val writer = PrintWriter(System.out, true)
    val reader = BufferedReader(InputStreamReader(System.`in`))
    CompanionApp(dataDir, appDataDir, writer).run(reader)
}
