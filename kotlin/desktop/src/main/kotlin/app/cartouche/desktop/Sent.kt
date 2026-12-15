// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.desktop

import app.cartouche.core.art.ArtVariant
import app.cartouche.core.art.BoxFace
import app.cartouche.core.art.Scraping
import app.cartouche.core.art.Stall
import app.cartouche.core.library.ArtSource
import app.cartouche.core.library.Coming
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.MediaType
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.regions.PreferredRegion
import app.cartouche.core.saves.FolderToAllow
import app.cartouche.core.serialName
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.Standing
import app.cartouche.core.settings.AfterDownload
import app.cartouche.core.settings.Backdrop
import app.cartouche.core.settings.ButtonStyle
import app.cartouche.core.settings.EdgeSmoothing
import app.cartouche.core.settings.Language
import app.cartouche.core.settings.Setting
import app.cartouche.core.settings.SoundLevel
import app.cartouche.core.storage.Volume
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrNone
import arrow.core.serialization.OptionSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import app.cartouche.core.library.Arrivals as CoreArrivals
import app.cartouche.core.library.Game as CoreGame
import app.cartouche.core.library.Library as CoreLibrary
import app.cartouche.core.library.PlatformSetup as CoreSetup
import app.cartouche.core.platforms.Player as CorePlayer
import app.cartouche.core.search.Mark as CoreMark
import app.cartouche.core.search.View as CoreView
import app.cartouche.core.server.ServerArrivals as CoreServerArrivals
import app.cartouche.core.server.ServerGame as CoreServerGame
import app.cartouche.core.server.ServerShelf as CoreServerShelf
import app.cartouche.core.settings.Settings as CoreSettings
import app.cartouche.core.shelves.Shelves as CoreShelves

internal object Sent {
    @Serializable
    class CatalogSummary(val platforms: List<Platform>, val offered: List<OfferedConsole>, val rejected: List<String>) : Wired

    @Serializable
    class Platform(val id: String, val name: String, val media: MediaType, val medium: String) : Wired

    @Serializable
    class OfferedConsole(val id: String, val model: String, val maker: Option<String> = None, val coming: Boolean) : Wired

    @Serializable
    class Players(val players: List<Player>) : Wired

    @Serializable
    class Player(
        val id: String,
        val name: String,
        @SerialName("emulator_name") val emulatorName: String,
        val extensions: Option<List<String>> = None,
    ) : Wired

    @Serializable
    class Browse(val count: Int, val games: List<Int>, val groups: List<Group>, val keys: Map<String, Int>) : Wired

    @Serializable
    class Group(val label: String, val start: Int) : Wired

    @Serializable
    class Marks(val marks: List<Mark>) : Wired

    @Serializable
    class Mark(val start: Int, val length: Int) : Wired

    @Serializable
    class BackdropAnswer(
        val backdrop: Backdrop,
        @SerialName("pixel_veil") val pixelVeil: Boolean,
    ) : Wired

    @Serializable
    class Battery(
        @SerialName("level_percent") val levelPercent: Option<Int> = None,
        val plugged: Boolean,
    ) : Wired

    @Serializable
    class ArtChange(val progress: ArtProgress, val found: Option<Art> = None, val absent: List<String> = emptyList()) : Wired

    @Serializable
    class ArtProgress(val done: Int, val total: Int, val stall: Option<Stall> = None) : Wired

    @Serializable
    class Art(
        @SerialName("game_id") val gameId: String,
        val path: String,
    ) : Wired

    @Serializable
    class LabelDownload(
        @SerialName("game_id") val gameId: String,
        val running: Boolean,
        val fraction: Double,
    ) : Wired

    @Serializable
    enum class VariantFailure {
        @SerialName("offline")
        OFFLINE,

        @SerialName("unavailable")
        UNAVAILABLE,

        @SerialName("missing")
        MISSING,
    }

    @Serializable
    class LabelVariant(
        @SerialName("game_id") val gameId: Option<String> = None,
        val region: String,
        val source: ArtSource,
        @SerialName("source_name") val sourceName: String,
        val path: Option<String> = None,
        val failure: Option<VariantFailure> = None,
    ) : Wired

    @Serializable
    class LabelVariants(val variants: List<LabelVariant>) : Wired

    @Serializable
    class Folder(
        val uri: String,
        val name: String,
        val path: Option<String> = None,
        val volume: Option<Volume> = None,
        val folders: List<String> = emptyList(),
    ) : Wired

    @Serializable
    class Pick(val folder: Folder) : Wired

    @Serializable
    class FolderList(val folders: List<Folder>) : Wired

    @Serializable
    class Placed(val order: List<String>) : Wired

    @Serializable
    class PlatformSetup(
        @SerialName("disc_grouping") val discGrouping: DiscGrouping,
        @SerialName("folder_depth") val folderDepth: FolderDepth,
        @SerialName("folder_uri") val folderUri: Option<String> = None,
        @SerialName("player_id") val playerId: Option<String> = None,
        @SerialName("variant_id") val variantId: Option<String> = None,
    ) : Wired

    @Serializable
    class Game(
        val id: String,
        @SerialName("platform_id") val platformId: String,
        val title: String,
        @SerialName("original_title") val originalTitle: Option<String> = None,
        val regions: List<String>,
        val medium: Option<String> = None,
        @SerialName("last_disc") val lastDisc: Int,
        @SerialName("label_region") val labelRegion: Option<String> = None,
        @SerialName("label_source") val labelSource: Option<ArtSource> = None,
        @SerialName("label_own") val labelOwn: Boolean = false,
    ) : Wired

    @Serializable
    class Shelf(
        @SerialName("platform_id") val platformId: String,
        @SerialName("game_indexes") val gameIndexes: List<Int>,
        val selected: Int,
    ) : Wired

    @Serializable
    class Library(
        val revision: Int,
        val setups: Map<String, PlatformSetup>,
        val games: List<Game>,
        @SerialName("console_variants") val consoleVariants: Map<String, String>,
        val shelves: List<Shelf>,
        @SerialName("selected_shelf") val selectedShelf: Int,
    ) : Wired

    @Serializable
    class Arrivals(val unseen: List<String>, val announced: Map<String, List<String>>) : Wired

    @Serializable
    class LibraryAnswer(
        val library: Library,
        val art: List<Art> = emptyList(),
        val absent: List<String> = emptyList(),
        val arrivals: Option<Arrivals> = None,
        @SerialName("load_problem") val loadProblem: Option<String> = None,
    ) : Wired

    @Serializable
    class RefreshAnswer(val arrivals: Arrivals, val library: Option<Library> = None) : Wired

    @Serializable
    class ArrivalsAnswer(val arrivals: Arrivals) : Wired

    @Serializable
    class ScanReport(val games: Int, val milliseconds: Long) : Wired

    @Serializable
    class ScanAnswer(val library: Library, val report: ScanReport, val arrivals: Arrivals) : Wired

    @Serializable
    class PreviewAnswer(val report: ScanReport) : Wired

    @Serializable
    class SettingsAnswer(
        @SerialName("first_launch") val firstLaunch: Boolean,
        @SerialName("button_style") val buttonStyle: Option<ButtonStyle> = None,
        @SerialName("edge_smoothing") val edgeSmoothing: EdgeSmoothing,
        @SerialName("preferred_region") val preferredRegion: Option<PreferredRegion> = None,
        @SerialName("games_float") val gamesFloat: Boolean,
        @SerialName("sound_level") val soundLevel: SoundLevel,
        val language: Option<Language> = None,
        val backdrop: Backdrop,
        @SerialName("pixel_veil") val pixelVeil: Boolean,
        @SerialName("games_in_line") val gamesInLine: Boolean,
        val notifications: Boolean,
        @SerialName("after_download") val afterDownload: AfterDownload,
        @SerialName("button_styles") val buttonStyles: List<String>,
        @SerialName("edge_smoothings") val edgeSmoothings: List<String>,
        @SerialName("preferred_regions") val preferredRegions: List<String>,
        val languages: List<String>,
        val backdrops: List<String>,
        @SerialName("after_downloads") val afterDownloads: List<String>,
    ) : Wired

    @Serializable
    class Renamed(
        val title: String,
        @SerialName("original_title") val originalTitle: Option<String> = None,
    ) : Wired

    @Serializable
    class LabelPicture(val path: String, val width: Int, val height: Int) : Wired

    @Serializable
    class ArtAnswer(val art: Art) : Wired

    @Serializable
    class ServerGame(
        val id: Long,
        val title: String,
        @SerialName("platform_id") val platformId: String,
        val regions: List<String>,
        val cover: Option<String> = None,
        val back: Option<String> = None,
        val spine: Option<String> = None,
        val label: Option<String> = None,
        @SerialName("cover_large") val coverLarge: Option<String> = None,
        @SerialName("back_large") val backLarge: Option<String> = None,
        @SerialName("spine_large") val spineLarge: Option<String> = None,
    ) : Wired

    @Serializable
    class ServerShelf(val games: List<ServerGame>) : Wired

    @Serializable
    enum class TransferWhy {
        @SerialName("network_lost")
        NETWORK_LOST,

        @SerialName("server_refused")
        SERVER_REFUSED,

        @SerialName("game_gone")
        GAME_GONE,

        @SerialName("unusable_listing")
        UNUSABLE_LISTING,

        @SerialName("disk_full")
        DISK_FULL,

        @SerialName("no_write_access")
        NO_WRITE_ACCESS,

        @SerialName("name_taken")
        NAME_TAKEN,

        @SerialName("damaged")
        DAMAGED,
    }

    @Serializable
    enum class FetchState {
        @SerialName("waiting")
        WAITING,

        @SerialName("running")
        RUNNING,

        @SerialName("failed")
        FAILED,

        @SerialName("ready")
        READY,

        @SerialName("put_in")
        PUT_IN,

        @SerialName("unreadable_file")
        UNREADABLE_FILE,

        @SerialName("console_not_added")
        CONSOLE_NOT_ADDED,

        @SerialName("console_coming")
        CONSOLE_COMING,
    }

    @Serializable
    class ServerFetch(
        val id: Long,
        val title: String,
        @SerialName("platform_id") val platformId: String,
        val state: FetchState,
        val done: Int = 0,
        val extension: String = "",
        val why: Option<TransferWhy> = None,
        val file: String = "",
        val askable: Boolean = false,
        val puttable: Boolean = false,
    ) : Wired

    @Serializable
    class ServerProgress(
        val id: Long,
        @SerialName("platform_id") val platformId: String,
        val done: Int,
    ) : Wired

    @Serializable
    class ServerDownloads(val games: List<ServerFetch>) : Wired

    @Serializable
    enum class LinkState {
        @SerialName("none")
        NONE,

        @SerialName("waiting")
        WAITING,

        @SerialName("expired")
        EXPIRED,

        @SerialName("denied")
        DENIED,

        @SerialName("paired")
        PAIRED,

        @SerialName("unreachable")
        UNREACHABLE,

        @SerialName("refused")
        REFUSED,
    }

    @Serializable
    class ServerLink(
        val state: LinkState,
        val server: String = "",
        val plain: Boolean = false,
        @SerialName("user_code") val userCode: String = "",
        val page: String = "",
        val approve: String = "",
        val games: Int = 0,
    ) : Wired

    @Serializable
    class ServerArrivals(val unseen: Map<String, List<String>>, val announced: Map<String, List<String>>, val consoles: List<String>) :
        Wired

    @Serializable
    class ServerConsoles(val consoles: List<ServerConsole>) : Wired

    @Serializable
    class ServerConsole(
        val slug: String,
        val name: String,
        @SerialName("platform_id") val platformId: Option<String> = None,
        val games: Int,
        val stands: Standing,
    ) : Wired

    @Serializable
    class ServerIcon(val path: String) : Wired

    @Serializable
    enum class FolderAsk {
        @SerialName("console")
        CONSOLE,

        @SerialName("saves")
        SAVES,
    }

    @Serializable
    class LaunchCheck(val ask: Option<FolderAsk> = None, val emulator: String = "", val platform: String = "", val folder: String = "") :
        Wired

    @Serializable
    enum class TestState {
        @SerialName("answered")
        ANSWERED,

        @SerialName("accepted")
        ACCEPTED,

        @SerialName("refused")
        REFUSED,
    }

    @Serializable
    class ServerTest(val state: TestState, val server: String, val version: String) : Wired

    @Serializable
    class AwayChanged(val away: Boolean) : Wired
}

internal fun Catalog.sent(coming: Coming): Sent.CatalogSummary = Sent.CatalogSummary(
    platforms.map { Sent.Platform(it.id.value, it.name, it.profile.media, it.profile.medium.default.value) },
    offered.map { Sent.OfferedConsole(it.platform.value, it.model, it.maker, it.platform in coming) },
    rejected.map { "${it.source}: ${it.message}" },
)

internal fun Option<FolderToAllow>.sent(platform: PlatformId): Sent.LaunchCheck = fold({ Sent.LaunchCheck() }) { ask ->
    val kind =
        when (ask) {
            is FolderToAllow.Console -> Sent.FolderAsk.CONSOLE
            is FolderToAllow.Saves -> Sent.FolderAsk.SAVES
        }
    Sent.LaunchCheck(Some(kind), ask.emulator.name, platform.value, ask.emulator.folder)
}

internal fun CorePlayer.sent(): Sent.Player = Sent.Player(id.value, name, emulatorName, accepts.extensions)

internal fun CoreView.sent(count: Int): Sent.Browse =
    Sent.Browse(count, games, groups.map { Sent.Group(it.label, it.start) }, keys.mapKeys { it.key.toString() })

internal fun List<CoreMark>.sent(): Sent.Marks = Sent.Marks(map { Sent.Mark(it.start, it.length) })

internal fun CoreSettings.sentBackdrop(): Sent.BackdropAnswer = Sent.BackdropAnswer(backdrop, pixelVeil)

internal fun ArtVariant.sent(game: Option<GameId>, path: Option<String>, failure: Option<Sent.VariantFailure>): Sent.LabelVariant =
    Sent.LabelVariant(
        game.map { it.value },
        region.name,
        candidate.source,
        candidate.source.label,
        path,
        failure,
    )

internal fun CoreSetup.sent(variant: Option<String>): Sent.PlatformSetup =
    Sent.PlatformSetup(discs, depth, folder.map { it.value }, player.map { it.value }, variant)

internal fun CoreArrivals.sent(): Sent.Arrivals =
    Sent.Arrivals(unseen.map { it.value }, announced.entries.associate { (platform, games) -> platform.value to games.map { it.value } })

internal fun CoreServerArrivals.sent(): Sent.ServerArrivals =
    Sent.ServerArrivals(unseen.byPlatform(), announced.byPlatform(), consoles.map { it.value })

private fun Set<ServerKey>.byPlatform(): Map<String, List<String>> = groupBy({ it.platform.value }, { it.id.toString() })

internal fun CoreServerShelf.sent(): Sent.ServerShelf = Sent.ServerShelf(platforms.flatMap(::of).map { it.sent() })

internal fun CoreServerGame.sent(large: Map<BoxFace, String> = emptyMap()): Sent.ServerGame = Sent.ServerGame(
    id,
    title,
    platform.value,
    regions,
    cover,
    back,
    spine,
    label,
    large.getOrNone(BoxFace.COVER),
    large.getOrNone(BoxFace.BACK),
    large.getOrNone(BoxFace.SPINE),
)

internal fun CoreSettings.sent(firstLaunch: Boolean): Sent.SettingsAnswer = Sent.SettingsAnswer(
    firstLaunch,
    buttonStyle,
    edgeSmoothing,
    preferredRegion,
    gamesFloat,
    soundLevel,
    language,
    backdrop,
    pixelVeil,
    gamesInLine,
    notifications,
    afterDownload,
    Setting.BUTTON_STYLE.names,
    Setting.EDGE_SMOOTHING.names,
    Setting.PREFERRED_REGION.names,
    Setting.LANGUAGE.names,
    Setting.BACKDROP.names,
    Setting.AFTER_DOWNLOAD.names,
)

internal fun CoreLibrary.sent(revision: Int, shelves: Option<CoreShelves>, catalog: Catalog): Sent.Library {
    val media = catalog.platforms.associate { it.id to it.profile.medium }
    val indexes = games.withIndex().associate { (at, game) -> game.id to at }
    return Sent.Library(
        revision,
        setups.entries.associate { (platform, setup) -> platform.value to setup.sent(variantOf(platform).map { it.serialName }) },
        games.map { it.sent(media.getOrNone(it.platform).map { medium -> medium.of(it.regions).value }) },
        setups.keys.flatMap { platform -> variantOf(platform).map { platform.value to it.serialName }.toList() }.toMap(),
        shelves.fold({ emptyList() }) { found ->
            found.shelves.map { shelf -> Sent.Shelf(shelf.platform.value, shelf.games.map { indexes.getValue(it.id) }, shelf.selected) }
        },
        shelves.fold({ 0 }) { it.selected },
    )
}

private fun CoreGame.sent(medium: Option<String>): Sent.Game {
    val chosen =
        when (val choice = label) {
            LabelChoice.Automatic, LabelChoice.Own -> None
            is LabelChoice.Region -> Some(choice)
        }
    return Sent.Game(
        id.value,
        platform.value,
        shownTitle,
        displayName.map { title },
        regions,
        medium,
        lastDisc,
        labelRegion = chosen.map { it.region.name },
        labelSource = chosen.map { it.source },
        labelOwn = label == LabelChoice.Own,
    )
}

internal fun Scraping.sent(
    doneCount: Int,
    totalCount: Int,
    found: Option<Sent.Art> = None,
    absent: List<String> = emptyList(),
    stall: Option<Stall> = None,
): Sent.ArtChange = Sent.ArtChange(Sent.ArtProgress(doneCount, totalCount, stall), found, absent)
