// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.android

import app.cartouche.android.art.AbsentArt
import app.cartouche.android.art.FoundArt
import app.cartouche.android.art.LabelDownload
import app.cartouche.android.art.LabelNews
import app.cartouche.android.art.OwnPicture
import app.cartouche.android.art.VariantFailure
import app.cartouche.android.library.ScanReport
import app.cartouche.android.server.Link
import app.cartouche.android.server.Reach
import app.cartouche.android.storage.Folder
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
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.PairingEnd
import app.cartouche.core.server.ServerConsole
import app.cartouche.core.server.ServerConsoleEntry
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.Standing
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.server.Unusable
import app.cartouche.core.settings.AfterDownload
import app.cartouche.core.settings.Backdrop
import app.cartouche.core.settings.ButtonStyle
import app.cartouche.core.settings.ConsolePose
import app.cartouche.core.settings.EdgeSmoothing
import app.cartouche.core.settings.Language
import app.cartouche.core.settings.Setting
import app.cartouche.core.settings.SoundLevel
import app.cartouche.core.storage.Volume
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.serialization.OptionSerializer
import arrow.core.toOption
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

/**
 * Everything the plugin sends to Godot, each as one JSON text ([wireJson]): the getters' values, the answers and the
 * signals. `app/adapters/android/android_wire.gd` reads them, generated from these types by `WireScriptTest`: a class
 * per type, named as here, a field per property under its key, in snake_case (a `@SerialName` for two words; the
 * generator refuses another). An [Option], declared `= None`, is an absent key until it has a
 * value, read in GDScript as `has_<key>` beside the value; an enum crosses as its `@SerialName`. A property may have
 * another default only when it is its type's zero (false, 0, empty), which GDScript reads for an absent key: the
 * generator refuses any other.
 */
internal object Sent {
    @Serializable
    class CatalogSummary(val platforms: List<Platform>, val offered: List<OfferedConsole>, val rejected: List<String>) : Wired

    /** [medium] is the platform's default medium: the shelf's model can load before its games are known. */
    @Serializable
    class Platform(val id: String, val name: String, val media: MediaType, val medium: String) : Wired

    /** A platform of the Type chooser; a [coming] one is shown greyed, never added. */
    @Serializable
    class OfferedConsole(val id: String, val model: String, val maker: Option<String> = None, val coming: Boolean) : Wired

    @Serializable
    class Players(val players: List<Player>) : Wired

    /** [extensions] only when the player's definition says them plainly. */
    @Serializable
    class Player(
        val id: String,
        val name: String,
        @SerialName("emulator_name") val emulatorName: String,
        val extensions: Option<List<String>> = None,
    ) : Wired

    /**
     * What the carousel shows of a shelf of [count] games: the positions in the shelf of the [games] shown, their
     * [groups], and the index into [games] each key of the ribbon brings the carousel to (a lowercase letter, a digit,
     * a space).
     */
    @Serializable
    class Browse(val count: Int, val games: List<Int>, val groups: List<Group>, val keys: Map<String, Int>) : Wired

    @Serializable
    class Group(val label: String, val start: Int) : Wired

    /** Where the words typed are in a title, in characters. */
    @Serializable
    class Marks(val marks: List<Mark>) : Wired

    @Serializable
    class Mark(val start: Int, val length: Int) : Wired

    /** The backdrop stored, read as the app starts. */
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

    /** Whether the device has a second screen of its own, used or not. */
    @Serializable
    class SecondScreenHeld(val held: Boolean) : Wired

    /** The surface on a dual-screen device's second screen: its size in pixels, none once it is gone. */
    @Serializable
    class SecondSurface(val size: Option<SurfaceSize> = None) : Wired

    /** In pixels, its display's density in dots per inch. */
    @Serializable
    class SurfaceSize(val width: Int, val height: Int, val dpi: Int) : Wired

    /** The fingers that changed on the second screen, at once. */
    @Serializable
    class Touches(val touches: List<Touch>) : Wired

    /** A finger [kind] at [x], [y], in pixels of the second screen's surface. */
    @Serializable
    class Touch(val kind: TouchKind, val finger: Int, val x: Int, val y: Int) : Wired

    @Serializable
    enum class TouchKind {
        @SerialName("pressed")
        PRESSED,

        @SerialName("moved")
        MOVED,

        @SerialName("released")
        RELEASED,

        /** Lifted by the system, which took the gesture back: no tap, no flick. */
        @SerialName("canceled")
        CANCELED,
    }

    /** A scraping run's progress, and what it just learnt: the art [found], or the ids of games no source has art for. */
    @Serializable
    class ArtChange(val progress: ArtProgress, val found: Option<Art> = None, val absent: List<String> = emptyList()) : Wired

    @Serializable
    class ArtProgress(val done: Int, val total: Int, val stall: Option<Stall> = None) : Wired

    /** A game's label image, at an absolute [path] to a JPEG. */
    @Serializable
    class Art(
        @SerialName("game_id") val gameId: String,
        val path: String,
    ) : Wired

    /** How far a label's download has come: [fraction] from 0 to 1 while [running], -1 when the image's size is unknown. */
    @Serializable
    class LabelDownload(
        @SerialName("game_id") val gameId: String,
        val running: Boolean,
        val fraction: Double,
    ) : Wired

    /**
     * One image a game's label can show: [source]'s for [region], at [path] once downloaded, or the [failure] that kept
     * it from being downloaded. [gameId] only when it arrives through `label_variant_downloaded`.
     */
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

    /** A folder granted through the system picker; [volume] and [folders] say where it is when it is on the device's storage. */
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

    /** The platform ids of all the consoles, first to last. */
    @Serializable
    class Placed(val order: List<String>) : Wired

    /** The choices made for one platform; without a player, the first installed one is used. */
    @Serializable
    class PlatformSetup(
        @SerialName("disc_grouping") val discGrouping: DiscGrouping,
        @SerialName("folder_depth") val folderDepth: FolderDepth,
        @SerialName("folder_uri") val folderUri: Option<String> = None,
        @SerialName("player_id") val playerId: Option<String> = None,
        @SerialName("variant_id") val variantId: Option<String> = None,
    ) : Wired

    /**
     * [medium] is the one its platform gives a game of its regions, none when the platform is unknown; [title] the name
     * the user gave it, [originalTitle] its own then. [labelRegion] and [labelSource] name the image the user chose for
     * its label, [labelOwn] tells a picture of their own.
     */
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

    /** One platform's games in the carousel's order, as indexes into [Library.games]. */
    @Serializable
    class Shelf(
        @SerialName("platform_id") val platformId: String,
        @SerialName("game_indexes") val gameIndexes: List<Int>,
        val selected: Int,
    ) : Wired

    /** The library at [revision]: one shelf per platform with games, [selectedShelf] the one shown first. */
    @Serializable
    class Library(
        val revision: Int,
        val setups: Map<String, PlatformSetup>,
        val games: List<Game>,
        @SerialName("console_variants") val consoleVariants: Map<String, String>,
        val shelves: List<Shelf>,
        @SerialName("selected_shelf") val selectedShelf: Int,
    ) : Wired

    /** The games a re-read brought that the user has not seen yet, and those each console announces. */
    @Serializable
    class Arrivals(val unseen: List<String>, val announced: Map<String, List<String>>) : Wired

    /** [loadProblem] tells why the stored library could not be read: it then started empty. */
    @Serializable
    class LibraryAnswer(
        val library: Library,
        val art: List<Art> = emptyList(),
        val absent: List<String> = emptyList(),
        val arrivals: Option<Arrivals> = None,
        @SerialName("load_problem") val loadProblem: Option<String> = None,
    ) : Wired

    /** A re-read's answer: the [library] only when the re-read changed it. */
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

    /**
     * Each setting of [Setting.all] under its key, a choice not made yet absent, and each choice's names under its key
     * and `s`, the only ones `saveSetting` takes. [firstLaunch]: no button style chosen and no platform yet.
     */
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
        @SerialName("console_pose") val consolePose: ConsolePose,
        @SerialName("lower_screen") val lowerScreen: Boolean,
        @SerialName("button_styles") val buttonStyles: List<String>,
        @SerialName("edge_smoothings") val edgeSmoothings: List<String>,
        @SerialName("preferred_regions") val preferredRegions: List<String>,
        val languages: List<String>,
        val backdrops: List<String>,
        @SerialName("after_downloads") val afterDownloads: List<String>,
        @SerialName("console_poses") val consolePoses: List<String>,
    ) : Wired

    /** What a game is called once renamed, and its own title when the user gave it a name. */
    @Serializable
    class Renamed(
        val title: String,
        @SerialName("original_title") val originalTitle: Option<String> = None,
    ) : Wired

    /** A picture of the user's own being framed: the app's upright copy at [path]. */
    @Serializable
    class LabelPicture(val path: String, val width: Int, val height: Int) : Wired

    @Serializable
    class ArtAnswer(val art: Art) : Wired

    /** A game of the player's game server, shown as a box on the shelf above its console's games; [id] names it to the plugin. */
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
        /** The close-up's pictures of the faces, the shelf's own when the scan is no larger; only as the faces are found. */
        @SerialName("cover_large") val coverLarge: Option<String> = None,
        @SerialName("back_large") val backLarge: Option<String> = None,
        @SerialName("spine_large") val spineLarge: Option<String> = None,
    ) : Wired

    /** Each platform's games together, in the order its shelf shows them. */
    @Serializable
    class ServerShelf(val games: List<ServerGame>) : Wired

    /**
     * Where the game [id] ([title]) of the server stands on the device: how far while it downloads, its file's [extension] when no player
     * reads it, and once failed [why] ([TransferWhy]), with the [file] it names (one already there, or one that came damaged).
     */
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
        /** Whether X chooses it to download (failed); a game only on the server is sent no state, and is too. */
        val askable: Boolean = false,
        /** Whether X chooses it to put in (downloaded). */
        val puttable: Boolean = false,
    ) : Wired

    /** How far the download under way, of the game [id], is: told ten times a second at most, apart from its state. */
    @Serializable
    class ServerProgress(
        val id: Long,
        @SerialName("platform_id") val platformId: String,
        val done: Int,
    ) : Wired

    /** Why a download failed, in the player's terms ([TransferFailure]). */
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

    /** Every game of the server that is not only on the server. */
    @Serializable
    class ServerDownloads(val games: List<ServerFetch>) : Wired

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

    /**
     * Where the device stands with the player's game server ([Link]): the [server]'s address and whether it is [plain]
     * HTTP; while pairing, the code to approve ([userCode]), the web [page] to approve it at and that page with the code
     * filled in ([approve], which the code to scan opens); once paired, how many [games] of Cartouche's consoles it holds.
     * Never its token.
     */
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

    /**
     * What reads of the server found that the player has not seen yet ([CoreServerArrivals]), each console's games by
     * its platform id: those [unseen] carry a dot on their box, those [announced] count on the way up to their shelf;
     * the [consoles] the player could add count on the way up to the server's consoles.
     */
    @Serializable
    class ServerArrivals(val unseen: Map<String, List<String>>, val announced: Map<String, List<String>>, val consoles: List<String>) :
        Wired

    /** The server's consoles holding games, in its order ([ServerCatalogue.consoles]). */
    @Serializable
    class ServerConsoles(val consoles: List<ServerConsole>) : Wired

    /**
     * A console of the server: its RomM [slug] (its icon's name) and [name], Cartouche's [platformId] for it when
     * Cartouche has the console, how many [games] the server holds of it, and where it [stands] for the player.
     */
    @Serializable
    class ServerConsole(
        val slug: String,
        val name: String,
        @SerialName("platform_id") val platformId: Option<String> = None,
        val games: Int,
        val stands: Standing,
    ) : Wired

    /** RomM's icon of a console of the server, as a picture file of the app's storage. */
    @Serializable
    class ServerIcon(val path: String) : Wired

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

        /** Paired, but not reached at its last refresh: its games as last read stay. */
        @SerialName("unreachable")
        UNREACHABLE,

        /** Paired, but the server refused the token: to pair again. */
        @SerialName("refused")
        REFUSED,
    }

    /**
     * A game that can launch: the folder to ask the player for first ([ask]), so that [emulator]'s saves are kept, the
     * game's console ([platform]) or the emulator's own saves folder ([folder], as `RetroArch/saves`); none to ask.
     */
    @Serializable
    class LaunchCheck(val ask: Option<FolderAsk> = None, val emulator: String = "", val platform: String = "", val folder: String = "") :
        Wired

    @Serializable
    enum class FolderAsk {
        /** The game's console folder, the emulator writing its saves beside the game. */
        @SerialName("console")
        CONSOLE,

        /** The emulator's own saves folder, which Cartouche syncs. */
        @SerialName("saves")
        SAVES,
    }

    /** What the player's "Test" of an address found ([TestState]): the [server] as it is written, RomM's [version]. */
    @Serializable
    class ServerTest(val state: TestState, val server: String, val version: String) : Wired

    @Serializable
    enum class TestState {
        /** A RomM answered; it is not the server paired. */
        @SerialName("answered")
        ANSWERED,

        /** The server paired answered and accepts the device. */
        @SerialName("accepted")
        ACCEPTED,

        /** The server paired answered but no longer accepts the device: to pair again. */
        @SerialName("refused")
        REFUSED,
    }
}

internal fun Catalog.sent(coming: Coming): Sent.CatalogSummary = Sent.CatalogSummary(
    platforms.map { Sent.Platform(it.id.value, it.name, it.profile.media, it.profile.medium.default.value) },
    offered.map { Sent.OfferedConsole(it.platform.value, it.model, it.maker, it.platform in coming) },
    rejected.map { "${it.source}: ${it.message}" },
)

/** A game of [platform] that can launch, [this] asked of the player first. */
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

internal fun BatteryState.sent(): Sent.Battery = Sent.Battery(levelPercent, plugged)

internal fun FoundArt.sent(): Sent.Art = Sent.Art(game.value, art.file.path)

internal fun Scraping.sent(news: Option<LabelNews>): Sent.ArtChange {
    val progress = Sent.ArtProgress(done, total, stall)
    return news.fold({ Sent.ArtChange(progress) }) {
        when (it) {
            is FoundArt -> Sent.ArtChange(progress, found = Some(it.sent()))
            is AbsentArt -> Sent.ArtChange(progress, absent = it.games.map(GameId::value))
        }
    }
}

internal fun LabelDownload.sent(game: GameId): Sent.LabelDownload = when (this) {
    is LabelDownload.Running -> Sent.LabelDownload(game.value, running = true, fraction = fraction.getOrElse { -1.0 })
    LabelDownload.Over -> Sent.LabelDownload(game.value, running = false, fraction = -1.0)
}

internal fun ArtVariant.sent(game: Option<GameId>, path: Option<String>, failure: Option<VariantFailure>): Sent.LabelVariant =
    Sent.LabelVariant(game.map { it.value }, region.name, candidate.source, candidate.source.label, path, failure)

internal fun Folder.sent(): Sent.Folder = Sent.Folder(
    uri.value,
    name,
    path.map { it.value },
    place.map { it.volume },
    place.fold({ emptyList() }) { it.folders },
)

internal fun OwnPicture.sent(): Sent.LabelPicture = Sent.LabelPicture(file.path, width, height)

internal fun CoreSetup.sent(variant: Option<String>): Sent.PlatformSetup =
    Sent.PlatformSetup(discs, depth, folder.map { it.value }, player.map { it.value }, variant)

internal fun CoreArrivals.sent(): Sent.Arrivals =
    Sent.Arrivals(unseen.map { it.value }, announced.entries.associate { (platform, games) -> platform.value to games.map { it.value } })

internal fun CoreServerArrivals.sent(): Sent.ServerArrivals =
    Sent.ServerArrivals(unseen.byPlatform(), announced.byPlatform(), consoles.map { it.value })

private fun Set<ServerKey>.byPlatform(): Map<String, List<String>> = groupBy({ it.platform.value }, { it.id.toString() })

internal fun CoreServerShelf.sent(): Sent.ServerShelf = Sent.ServerShelf(platforms.flatMap(::of).map { it.sent() })

/** The game, with the close-up's pictures of the faces [large] names. */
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

/** Where each game of [shelf] not only on the server stands, its title as the shelf shows it. */
internal fun Downloads.sent(shelf: CoreServerShelf): Sent.ServerDownloads = Sent.ServerDownloads(
    known().toList().flatMap { (key, fetch) ->
        fun told(state: Sent.FetchState, done: Int = 0, extension: String = "", failure: Option<Pair<Sent.TransferWhy, String>> = None) =
            listOf(
                Sent.ServerFetch(
                    key.id,
                    shelf.title(key),
                    key.platform.value,
                    state,
                    done,
                    extension,
                    failure.map { it.first },
                    failure.fold({ "" }) { it.second },
                    askable(key),
                    puttable(key),
                ),
            )
        when (fetch) {
            Fetch.OnServer -> emptyList()
            Fetch.Waiting -> told(Sent.FetchState.WAITING)
            is Fetch.Running -> told(Sent.FetchState.RUNNING, fetch.done.value)
            is Fetch.Failed -> told(Sent.FetchState.FAILED, failure = Some(fetch.why.sent()))
            Fetch.Ready -> told(Sent.FetchState.READY)
            Fetch.PutIn -> told(Sent.FetchState.PUT_IN)
            is Fetch.Unavailable ->
                when (val why = fetch.why) {
                    is Unusable.UnreadableFile -> told(Sent.FetchState.UNREADABLE_FILE, extension = why.extension)
                    Unusable.ConsoleNotAdded -> told(Sent.FetchState.CONSOLE_NOT_ADDED)
                    Unusable.ConsoleComing -> told(Sent.FetchState.CONSOLE_COMING)
                }
        }
    },
)

internal fun Link.sent(games: Int, lastAddress: String): Sent.ServerLink = when (this) {
    // The address tried last, to pair again without typing it.
    Link.None -> Sent.ServerLink(Sent.LinkState.NONE, lastAddress)
    is Link.Waiting ->
        Sent.ServerLink(Sent.LinkState.WAITING, address.toString(), !address.secure, pairing.user, pairing.plainPage, pairing.approve)
    is Link.Ended ->
        Sent.ServerLink(
            if (why ==
                PairingEnd.DENIED
            ) {
                Sent.LinkState.DENIED
            } else {
                Sent.LinkState.EXPIRED
            },
            address.toString(),
            !address.secure,
        )
    is Link.Paired -> {
        val state =
            when (reach) {
                Reach.ANSWERED -> Sent.LinkState.PAIRED
                Reach.UNREACHABLE -> Sent.LinkState.UNREACHABLE
                Reach.REFUSED -> Sent.LinkState.REFUSED
            }
        Sent.ServerLink(state, server.address.toString(), !server.address.secure, games = games)
    }
}

internal fun List<ServerConsoleEntry>.sent(): Sent.ServerConsoles = Sent.ServerConsoles(
    map { entry ->
        Sent.ServerConsole(
            entry.slug,
            entry.name,
            (entry.console as? ServerConsole.Known).toOption().map { it.platform.value },
            entry.games,
            entry.standing,
        )
    },
)

/** Why a download failed, with the file it names (one already there, or one that came damaged). */
private fun TransferFailure.sent(): Pair<Sent.TransferWhy, String> = when (this) {
    TransferFailure.NetworkLost -> Sent.TransferWhy.NETWORK_LOST to ""
    is TransferFailure.ServerRefused -> Sent.TransferWhy.SERVER_REFUSED to ""
    TransferFailure.GameGone -> Sent.TransferWhy.GAME_GONE to ""
    TransferFailure.UnusableListing -> Sent.TransferWhy.UNUSABLE_LISTING to ""
    is TransferFailure.DiskFull -> Sent.TransferWhy.DISK_FULL to ""
    TransferFailure.NoWriteAccess -> Sent.TransferWhy.NO_WRITE_ACCESS to ""
    is TransferFailure.NameTaken -> Sent.TransferWhy.NAME_TAKEN to name.value
    is TransferFailure.Damaged -> Sent.TransferWhy.DAMAGED to name.value
}

internal fun ScanReport.sent(): Sent.ScanReport = Sent.ScanReport(games, milliseconds)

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
    consolePose,
    lowerScreen,
    Setting.BUTTON_STYLE.names,
    Setting.EDGE_SMOOTHING.names,
    Setting.PREFERRED_REGION.names,
    Setting.LANGUAGE.names,
    Setting.BACKDROP.names,
    Setting.AFTER_DOWNLOAD.names,
    Setting.CONSOLE_POSE.names,
)

/** Each game carries its platform's medium from [catalog], none when the platform is unknown. */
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
