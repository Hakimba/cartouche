// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.wire

import app.cartouche.core.art.BoxFace
import app.cartouche.core.art.Stall
import app.cartouche.core.library.ArtSource
import app.cartouche.core.library.Coming
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.MediaType
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.regions.PreferredRegion
import app.cartouche.core.saves.FolderToAllow
import app.cartouche.core.serialName
import app.cartouche.core.server.Downloads
import app.cartouche.core.server.Fetch
import app.cartouche.core.server.ServerConsole
import app.cartouche.core.server.ServerConsoleEntry
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.Standing
import app.cartouche.core.server.TransferFailure
import app.cartouche.core.server.Unusable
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

/** Why an image of a game's label could not be had. */
@Serializable
public enum class VariantFailure {
    @SerialName("offline")
    OFFLINE,

    @SerialName("refused")
    REFUSED,

    @SerialName("not_found")
    NOT_FOUND,

    /** Downloaded, but not an image that can be read, or a scan of no shape its label can be cut from. */
    @SerialName("unreadable")
    UNREADABLE,

    @SerialName("storage")
    STORAGE,
}

/**
 * Everything the plugin sends to Godot, each as one JSON text ([wireJson]): the getters' values, the answers and the
 * signals. `app/adapters/android/android_wire.gd` reads them, generated from these types by `WireScriptTest`: a class
 * per type, named as here, a field per property under its key, in snake_case (a `@SerialName` for two words; the
 * generator refuses another). An [Option], declared `= None`, is an absent key until it has a
 * value, read in GDScript as `has_<key>` beside the value; an enum crosses as its `@SerialName`. A property may have
 * another default only when it is its type's zero (false, 0, empty), which GDScript reads for an absent key: the
 * generator refuses any other.
 */
public object Sent {
    @Serializable
    public class CatalogSummary(
        public val platforms: List<Platform>,
        public val offered: List<OfferedConsole>,
        public val rejected: List<String>,
    ) : Wired

    /** [medium] is the platform's default medium: the shelf's model can load before its games are known. */
    @Serializable
    public class Platform(public val id: String, public val name: String, public val media: MediaType, public val medium: String) : Wired

    /** A platform of the Type chooser; a [coming] one is shown greyed, never added. */
    @Serializable
    public class OfferedConsole(
        public val id: String,
        public val model: String,
        public val maker: Option<String> = None,
        public val coming: Boolean,
    ) : Wired

    @Serializable
    public class Players(public val players: List<Player>) : Wired

    /** [extensions] only when the player's definition says them plainly. */
    @Serializable
    public class Player(
        public val id: String,
        public val name: String,
        @SerialName("emulator_name") public val emulatorName: String,
        public val extensions: Option<List<String>> = None,
    ) : Wired

    /**
     * What the carousel shows of a shelf of [count] games: the positions in the shelf of the [games] shown, their
     * [groups], and the index into [games] each key of the ribbon brings the carousel to (a lowercase letter, a digit,
     * a space).
     */
    @Serializable
    public class Browse(
        public val count: Int,
        public val games: List<Int>,
        public val groups: List<Group>,
        public val keys: Map<String, Int>,
    ) : Wired

    @Serializable
    public class Group(public val label: String, public val start: Int) : Wired

    /** Where the words typed are in a title, in characters. */
    @Serializable
    public class Marks(public val marks: List<Mark>) : Wired

    @Serializable
    public class Mark(public val start: Int, public val length: Int) : Wired

    /** The backdrop stored, read as the app starts. */
    @Serializable
    public class BackdropAnswer(
        public val backdrop: Backdrop,
        @SerialName("pixel_veil") public val pixelVeil: Boolean,
    ) : Wired

    @Serializable
    public class Battery(
        @SerialName("level_percent") public val levelPercent: Option<Int> = None,
        public val plugged: Boolean,
        @SerialName("no_battery") public val noBattery: Boolean = false,
    ) : Wired

    @Serializable
    public class AwayChanged(public val away: Boolean = false) : Wired

    /** A scraping run's progress, and what it just learnt: the art [found], or the ids of games no source has art for. */
    @Serializable
    public class ArtChange(
        public val progress: ArtProgress,
        public val found: Option<Art> = None,
        public val absent: List<String> = emptyList(),
    ) : Wired

    @Serializable
    public class ArtProgress(public val done: Int, public val total: Int, public val stall: Option<Stall> = None) : Wired

    /** A game's label image, at an absolute [path] to a JPEG. */
    @Serializable
    public class Art(
        @SerialName("game_id") public val gameId: String,
        public val path: String,
    ) : Wired

    /** How far a label's download has come: [fraction] from 0 to 1 while [running], -1 when the image's size is unknown. */
    @Serializable
    public class LabelDownload(
        @SerialName("game_id") public val gameId: String,
        public val running: Boolean,
        public val fraction: Double,
    ) : Wired

    /**
     * One image a game's label can show: [source]'s for [region], at [path] once downloaded, or the [failure] that kept
     * it from being downloaded. [gameId] only when it arrives through `label_variant_downloaded`.
     */
    @Serializable
    public class LabelVariant(
        @SerialName("game_id") public val gameId: Option<String> = None,
        public val region: String,
        public val source: ArtSource,
        @SerialName("source_name") public val sourceName: String,
        public val path: Option<String> = None,
        public val failure: Option<VariantFailure> = None,
    ) : Wired

    @Serializable
    public class LabelVariants(public val variants: List<LabelVariant>) : Wired

    /** A folder granted through the system picker; [volume] and [folders] say where it is when it is on the device's storage. */
    @Serializable
    public class Folder(
        public val uri: String,
        public val name: String,
        public val path: Option<String> = None,
        public val volume: Option<Volume> = None,
        public val folders: List<String> = emptyList(),
    ) : Wired

    @Serializable
    public class Pick(public val folder: Folder) : Wired

    @Serializable
    public class FolderList(public val folders: List<Folder>) : Wired

    /** The platform ids of all the consoles, first to last. */
    @Serializable
    public class Placed(public val order: List<String>) : Wired

    /** The choices made for one platform; without a player, the first installed one is used. */
    @Serializable
    public class PlatformSetup(
        @SerialName("disc_grouping") public val discGrouping: DiscGrouping,
        @SerialName("folder_depth") public val folderDepth: FolderDepth,
        @SerialName("folder_uri") public val folderUri: Option<String> = None,
        @SerialName("player_id") public val playerId: Option<String> = None,
        @SerialName("variant_id") public val variantId: Option<String> = None,
    ) : Wired

    /**
     * [medium] is the one its platform gives a game of its regions, none when the platform is unknown; [title] the name
     * the user gave it, [originalTitle] its own then. [labelRegion] and [labelSource] name the image the user chose for
     * its label, [labelOwn] tells a picture of their own.
     */
    @Serializable
    public class Game(
        public val id: String,
        @SerialName("platform_id") public val platformId: String,
        public val title: String,
        @SerialName("original_title") public val originalTitle: Option<String> = None,
        public val regions: List<String>,
        public val medium: Option<String> = None,
        @SerialName("last_disc") public val lastDisc: Int,
        @SerialName("label_region") public val labelRegion: Option<String> = None,
        @SerialName("label_source") public val labelSource: Option<ArtSource> = None,
        @SerialName("label_own") public val labelOwn: Boolean = false,
    ) : Wired

    /** One platform's games in the carousel's order, as indexes into [Library.games]. */
    @Serializable
    public class Shelf(
        @SerialName("platform_id") public val platformId: String,
        @SerialName("game_indexes") public val gameIndexes: List<Int>,
        public val selected: Int,
    ) : Wired

    /** The library at [revision]: one shelf per platform with games, [selectedShelf] the one shown first. */
    @Serializable
    public class Library(
        public val revision: Int,
        public val setups: Map<String, PlatformSetup>,
        public val games: List<Game>,
        @SerialName("console_variants") public val consoleVariants: Map<String, String>,
        public val shelves: List<Shelf>,
        @SerialName("selected_shelf") public val selectedShelf: Int,
    ) : Wired

    /** The games a re-read brought that the user has not seen yet, and those each console announces. */
    @Serializable
    public class Arrivals(public val unseen: List<String>, public val announced: Map<String, List<String>>) : Wired

    /** [loadProblem] tells why the stored library could not be read: it then started empty. */
    @Serializable
    public class LibraryAnswer(
        public val library: Library,
        public val art: List<Art> = emptyList(),
        public val absent: List<String> = emptyList(),
        public val arrivals: Option<Arrivals> = None,
        @SerialName("load_problem") public val loadProblem: Option<String> = None,
    ) : Wired

    /** A re-read's answer: the [library] only when the re-read changed it. */
    @Serializable
    public class RefreshAnswer(public val arrivals: Arrivals, public val library: Option<Library> = None) : Wired

    @Serializable
    public class ArrivalsAnswer(public val arrivals: Arrivals) : Wired

    @Serializable
    public class ScanReport(public val games: Int, public val milliseconds: Long) : Wired

    @Serializable
    public class ScanAnswer(public val library: Library, public val report: ScanReport, public val arrivals: Arrivals) : Wired

    @Serializable
    public class PreviewAnswer(public val report: ScanReport) : Wired

    /**
     * Each setting of [Setting.all] under its key, a choice not made yet absent, and each choice's names under its key
     * and `s`, the only ones `saveSetting` takes. [firstLaunch]: no button style chosen and no platform yet.
     */
    @Serializable
    public class SettingsAnswer(
        @SerialName("first_launch") public val firstLaunch: Boolean,
        @SerialName("button_style") public val buttonStyle: Option<ButtonStyle> = None,
        @SerialName("edge_smoothing") public val edgeSmoothing: EdgeSmoothing,
        @SerialName("preferred_region") public val preferredRegion: Option<PreferredRegion> = None,
        @SerialName("games_float") public val gamesFloat: Boolean,
        @SerialName("sound_level") public val soundLevel: SoundLevel,
        public val language: Option<Language> = None,
        public val backdrop: Backdrop,
        @SerialName("pixel_veil") public val pixelVeil: Boolean,
        @SerialName("games_in_line") public val gamesInLine: Boolean,
        public val notifications: Boolean,
        @SerialName("after_download") public val afterDownload: AfterDownload,
        @SerialName("button_styles") public val buttonStyles: List<String>,
        @SerialName("edge_smoothings") public val edgeSmoothings: List<String>,
        @SerialName("preferred_regions") public val preferredRegions: List<String>,
        public val languages: List<String>,
        public val backdrops: List<String>,
        @SerialName("after_downloads") public val afterDownloads: List<String>,
    ) : Wired

    /** What a game is called once renamed, and its own title when the user gave it a name. */
    @Serializable
    public class Renamed(
        public val title: String,
        @SerialName("original_title") public val originalTitle: Option<String> = None,
    ) : Wired

    /** A picture of the user's own being framed: the app's upright copy at [path]. */
    @Serializable
    public class LabelPicture(public val path: String, public val width: Int, public val height: Int) : Wired

    @Serializable
    public class ArtAnswer(public val art: Art) : Wired

    /** A game of the player's game server, shown as a box on the shelf above its console's games; [id] names it to the plugin. */
    @Serializable
    public class ServerGame(
        public val id: Long,
        public val title: String,
        @SerialName("platform_id") public val platformId: String,
        public val regions: List<String>,
        public val cover: Option<String> = None,
        public val back: Option<String> = None,
        public val spine: Option<String> = None,
        public val label: Option<String> = None,
        /** The close-up's pictures of the faces, the shelf's own when the scan is no larger; only as the faces are found. */
        @SerialName("cover_large") public val coverLarge: Option<String> = None,
        @SerialName("back_large") public val backLarge: Option<String> = None,
        @SerialName("spine_large") public val spineLarge: Option<String> = None,
    ) : Wired

    /** Each platform's games together, in the order its shelf shows them. */
    @Serializable
    public class ServerShelf(public val games: List<ServerGame>) : Wired

    /**
     * Where the game [id] ([title]) of the server stands on the device: how far while it downloads, its file's [extension] when no player
     * reads it, and once failed [why] ([TransferWhy]), with the [file] it names (one already there, or one that came damaged).
     */
    @Serializable
    public class ServerFetch(
        public val id: Long,
        public val title: String,
        @SerialName("platform_id") public val platformId: String,
        public val state: FetchState,
        public val done: Int = 0,
        public val extension: String = "",
        public val why: Option<TransferWhy> = None,
        public val file: String = "",
        /** Whether X chooses it to download (failed); a game only on the server is sent no state, and is too. */
        public val askable: Boolean = false,
        /** Whether X chooses it to put in (downloaded). */
        public val puttable: Boolean = false,
    ) : Wired

    /** How far the download under way, of the game [id], is: told ten times a second at most, apart from its state. */
    @Serializable
    public class ServerProgress(
        public val id: Long,
        @SerialName("platform_id") public val platformId: String,
        public val done: Int,
    ) : Wired

    /** Why a download failed, in the player's terms ([TransferFailure]). */
    @Serializable
    public enum class TransferWhy {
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
    public class ServerDownloads(public val games: List<ServerFetch>) : Wired

    @Serializable
    public enum class FetchState {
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
    public class ServerLink(
        public val state: LinkState,
        public val server: String = "",
        public val plain: Boolean = false,
        @SerialName("user_code") public val userCode: String = "",
        public val page: String = "",
        public val approve: String = "",
        public val games: Int = 0,
    ) : Wired

    /**
     * What reads of the server found that the player has not seen yet ([CoreServerArrivals]), each console's games by
     * its platform id: those [unseen] carry a dot on their box, those [announced] count on the way up to their shelf;
     * the [consoles] the player could add count on the way up to the server's consoles.
     */
    @Serializable
    public class ServerArrivals(
        public val unseen: Map<String, List<String>>,
        public val announced: Map<String, List<String>>,
        public val consoles: List<String>,
    ) : Wired

    /** The server's consoles holding games, in its order ([ServerCatalogue.consoles]). */
    @Serializable
    public class ServerConsoles(public val consoles: List<ServerConsole>) : Wired

    /**
     * A console of the server: its RomM [slug] (its icon's name) and [name], Cartouche's [platformId] for it when
     * Cartouche has the console, how many [games] the server holds of it, and where it [stands] for the player.
     */
    @Serializable
    public class ServerConsole(
        public val slug: String,
        public val name: String,
        @SerialName("platform_id") public val platformId: Option<String> = None,
        public val games: Int,
        public val stands: Standing,
    ) : Wired

    /** RomM's icon of a console of the server, as a picture file of the app's storage. */
    @Serializable
    public class ServerIcon(public val path: String) : Wired

    @Serializable
    public enum class LinkState {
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
    public class LaunchCheck(
        public val ask: Option<FolderAsk> = None,
        public val emulator: String = "",
        public val platform: String = "",
        public val folder: String = "",
    ) : Wired

    @Serializable
    public enum class FolderAsk {
        /** The game's console folder, the emulator writing its saves beside the game. */
        @SerialName("console")
        CONSOLE,

        /** The emulator's own saves folder, which Cartouche syncs. */
        @SerialName("saves")
        SAVES,
    }

    /** What the player's "Test" of an address found ([TestState]): the [server] as it is written, RomM's [version]. */
    @Serializable
    public class ServerTest(public val state: TestState, public val server: String, public val version: String) : Wired

    @Serializable
    public enum class TestState {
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

public fun Catalog.sent(coming: Coming): Sent.CatalogSummary = Sent.CatalogSummary(
    platforms.map { Sent.Platform(it.id.value, it.name, it.profile.media, it.profile.medium.default.value) },
    offered.map { Sent.OfferedConsole(it.platform.value, it.model, it.maker, it.platform in coming) },
    rejected.map { "${it.source}: ${it.message}" },
)

/** A game of [platform] that can launch, [this] asked of the player first. */
public fun Option<FolderToAllow>.sent(platform: PlatformId): Sent.LaunchCheck = fold({ Sent.LaunchCheck() }) { ask ->
    val kind =
        when (ask) {
            is FolderToAllow.Console -> Sent.FolderAsk.CONSOLE
            is FolderToAllow.Saves -> Sent.FolderAsk.SAVES
        }
    Sent.LaunchCheck(Some(kind), ask.emulator.name, platform.value, ask.emulator.folder)
}

public fun CorePlayer.sent(): Sent.Player = Sent.Player(id.value, name, emulatorName, accepts.extensions)

public fun CoreView.sent(count: Int): Sent.Browse =
    Sent.Browse(count, games, groups.map { Sent.Group(it.label, it.start) }, keys.mapKeys { it.key.toString() })

public fun List<CoreMark>.sent(): Sent.Marks = Sent.Marks(map { Sent.Mark(it.start, it.length) })

public fun CoreSettings.sentBackdrop(): Sent.BackdropAnswer = Sent.BackdropAnswer(backdrop, pixelVeil)

public fun CoreSetup.sent(variant: Option<String>): Sent.PlatformSetup =
    Sent.PlatformSetup(discs, depth, folder.map { it.value }, player.map { it.value }, variant)

public fun CoreArrivals.sent(): Sent.Arrivals =
    Sent.Arrivals(unseen.map { it.value }, announced.entries.associate { (platform, games) -> platform.value to games.map { it.value } })

public fun CoreServerArrivals.sent(): Sent.ServerArrivals =
    Sent.ServerArrivals(unseen.byPlatform(), announced.byPlatform(), consoles.map { it.value })

private fun Set<ServerKey>.byPlatform(): Map<String, List<String>> = groupBy({ it.platform.value }, { it.id.toString() })

public fun CoreServerShelf.sent(): Sent.ServerShelf = Sent.ServerShelf(platforms.flatMap(::of).map { it.sent() })

/** The game, with the close-up's pictures of the faces [large] names. */
public fun CoreServerGame.sent(large: Map<BoxFace, String> = emptyMap()): Sent.ServerGame = Sent.ServerGame(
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
public fun Downloads.sent(shelf: CoreServerShelf): Sent.ServerDownloads = Sent.ServerDownloads(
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

public fun List<ServerConsoleEntry>.sent(): Sent.ServerConsoles = Sent.ServerConsoles(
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

public fun CoreSettings.sent(firstLaunch: Boolean): Sent.SettingsAnswer = Sent.SettingsAnswer(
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

/** Each game carries its platform's medium from [catalog], none when the platform is unknown. */
public fun CoreLibrary.sent(revision: Int, shelves: Option<CoreShelves>, catalog: Catalog): Sent.Library {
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
