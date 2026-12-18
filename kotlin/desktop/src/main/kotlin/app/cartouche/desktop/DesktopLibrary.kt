// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.ContentUri
import app.cartouche.core.FilePath
import app.cartouche.core.library.Arrivals
import app.cartouche.core.library.Coming
import app.cartouche.core.library.DataFolders
import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.DisplayName
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.library.Library
import app.cartouche.core.library.PlatformSetup
import app.cartouche.core.library.TitleIndex
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.CatalogError
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.Platform
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlayerId
import app.cartouche.core.search.Finders
import app.cartouche.core.search.Mark
import app.cartouche.core.search.Order
import app.cartouche.core.search.View
import app.cartouche.core.settings.Settings
import app.cartouche.core.settings.SettingsFormat
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Sent
import app.cartouche.wire.failed
import app.cartouche.wire.library.LaunchChoice
import app.cartouche.wire.library.LibraryService
import app.cartouche.wire.library.Reread
import app.cartouche.wire.library.sent
import app.cartouche.wire.sent
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.raise.either
import arrow.core.toOption
import kotlinx.coroutines.Dispatchers
import java.io.File
import java.util.concurrent.ConcurrentHashMap

internal data class LoadedCatalog(
    val catalog: Catalog,
    val dataFolders: DataFolders,
    val coming: Coming,
    val players: LinuxPlayers,
    val dataDir: File,
)

internal class DesktopLibrary(private val dataDir: File, private val appDataDir: File) {
    private val userService = serviceIn(dataDir)

    @Volatile
    private var activeService: LibraryService = userService

    private val titlesCache = ConcurrentHashMap<PlatformId, TitleIndex>()

    val settingsStore =
        StateFile(
            File(dataDir, "settings.json"),
            Settings(),
            SettingsFormat::decode,
            SettingsFormat::encode,
        )

    @Volatile
    var catalogRef: LoadedCatalog =
        LoadedCatalog(
            Catalog(emptyList(), emptyList(), emptySet()),
            DataFolders.NONE,
            Coming.NONE,
            LinuxPlayers.fromFile(File(appDataDir, "platforms/linux_players.json")),
            appDataDir,
        )
        private set

    private fun serviceIn(folder: File): LibraryService = LibraryService(
        store = LibraryStore(File(folder, "library.json")),
        selectionFile = FileAtomicTextFile(File(folder, "selection.json")),
        arrivalsFile = FileAtomicTextFile(File(folder, "arrivals.json")),
        folders = DesktopFolders(),
        facts = FactsStore(File(folder, "facts")),
        fileReads = Dispatchers.IO,
        fileReadConcurrency = 4,
    )

    fun loadCatalogFromDisk(supported: Set<PlatformId>, coming: Coming): Either<CatalogError, LoadedCatalog> {
        val defs = HashMap<String, String>()
        for (dirName in listOf("platforms/daijishou", "platforms/cartouche")) {
            val dir = File(appDataDir, dirName)
            dir.listFiles { f -> f.extension == "json" }.toOption().onSome { files ->
                files.forEach { f -> defs[f.name] = f.readText() }
            }
        }
        val profiles = File(appDataDir, "platforms/profiles.json").let { if (it.isFile) it.readText() else "{}" }
        val dataFolders = File(appDataDir, "scan/data_folders.json").let { if (it.isFile) it.readText() else "[]" }
        return loadCatalog(defs, profiles, dataFolders, supported, coming)
    }

    fun loadCatalog(
        definitions: Map<String, String>,
        profilesJson: String,
        dataFoldersJson: String,
        supported: Set<PlatformId>,
        coming: Coming,
    ): Either<CatalogError, LoadedCatalog> = either {
        val sources = definitions.map { (name, text) -> DefinitionSource(name, text) }
        val catalog = Catalog.parse(sources, DefinitionSource("profiles.json", profilesJson), supported)
        val dataFolders = DataFolders.parse(DefinitionSource("data_folders.json", dataFoldersJson)).bind()
        val players = LinuxPlayers.fromFile(File(appDataDir, "platforms/linux_players.json"))
        val next = LoadedCatalog(catalog, dataFolders, coming, players, appDataDir)
        catalogRef = next
        next
    }

    fun currentRevision(): Int = activeService.revision

    fun currentLibrary(): Library = activeService.library()

    fun currentArrivals(): Arrivals = activeService.arrivals()

    fun loadLibraryAnswer(): Pair<Library, Option<String>> = activeService.library() to activeService.loadProblem

    fun useDemoLibrary(gamesCount: Int, platform: Option<PlatformId>): Either<Failed, Library> = either {
        val platforms = platform.fold({ catalogRef.catalog.shown }) { listOf(it) }
        val demoDir = File(dataDir, "demo")
        demoDir.deleteRecursively()
        val store = LibraryStore(File(demoDir, "library.json"))
        store.save(DemoLibrary.of(gamesCount, platforms)).mapLeft { it.failed }.bind()
        val demoService = serviceIn(demoDir)
        activeService = demoService
        demoService.library()
    }

    fun findPlatform(id: PlatformId): Either<Failed, Platform> = catalogRef.catalog.platforms
        .firstOrNone { it.id == id }
        .toEither { Failed(Code.UNKNOWN_PLATFORM, "Unknown platform: ${id.value}") }

    fun findGame(id: GameId): Either<Failed, Game> =
        activeService.library().game(id).toEither { Failed(Code.UNKNOWN_GAME, "Unknown game: ${id.value}") }

    fun titlesFor(platform: Platform): TitleIndex = titlesCache.computeIfAbsent(platform.id) {
        val titlesFile = File(appDataDir, "titles/${platform.id.value}.tsv")
        val printsFile = File(appDataDir, "prints/${platform.id.value}.tsv")
        val titles = if (titlesFile.isFile) titlesFile.readText() else ""
        val prints = if (printsFile.isFile) printsFile.readText() else ""
        TitleIndex.parse(titles, prints)
    }

    fun prepareTables(platformId: PlatformId) {
        findPlatform(platformId).onRight { titlesFor(it) }
    }

    /** Thread-safe: reads only the `@Volatile` [Finders] snapshot maintained by [LibraryService]. */
    fun browse(platformId: PlatformId, order: Order, typed: String): Pair<View, Int> {
        val finders: Finders = activeService.finders
        return finders.view(platformId, order, typed) to finders.size(platformId)
    }

    /** Thread-safe: reads only the `@Volatile` [Finders] snapshot maintained by [LibraryService]. */
    fun titleMarks(platformId: PlatformId, position: Int, typed: String): List<Mark> =
        activeService.finders.marks(platformId, position, typed)

    fun setUpPlatform(
        platformId: PlatformId,
        discs: DiscGrouping,
        depth: FolderDepth,
        folderUri: String,
        playerId: String,
        variant: Option<String>,
    ): Either<Failed, Library> = either {
        val platform = findPlatform(platformId).bind()
        val uri =
            if (folderUri.isBlank()) {
                None
            } else {
                val normalized = if (folderUri.startsWith("content://")) folderUri else "content://local$folderUri"
                Some(ContentUri.parse(normalized).getOrElse { raise(Failed(Code.INVALID_REQUEST, "Invalid folder URI: $folderUri")) })
            }
        val pid = if (playerId.isBlank()) None else Some(PlayerId(playerId))
        val setup = PlatformSetup(uri, pid, discs, depth)
        activeService.setUp(platform.id, setup, variant, catalogRef.coming).mapLeft { it.failed }.bind()
    }

    fun previewPlatform(
        platformId: PlatformId,
        depth: FolderDepth,
        discs: DiscGrouping,
        folderPath: String,
    ): Either<Failed, Sent.ScanReport> = either {
        val platform = findPlatform(platformId).bind()
        val normalized = if (folderPath.startsWith("content://")) folderPath else "content://local$folderPath"
        val uri = ContentUri.parse(normalized).getOrElse { raise(Failed(Code.INVALID_REQUEST, "Invalid folder: $folderPath")) }
        val setup = PlatformSetup(Some(uri), None, discs, depth)
        val report = activeService.preview(platform, setup, titlesFor(platform), catalogRef.dataFolders).mapLeft { it.failed }.bind()
        report.sent()
    }

    fun scanPlatform(platformId: PlatformId): Either<Failed, Pair<Library, Sent.ScanReport>> = either {
        val platform = findPlatform(platformId).bind()
        val (lib, report) = activeService.scan(platform, titlesFor(platform), catalogRef.dataFolders).mapLeft { it.failed }.bind()
        lib to report.sent()
    }

    fun refreshPlatform(platformId: PlatformId): Either<Failed, Reread> = either {
        val platform = findPlatform(platformId).bind()
        activeService.reread(platform, titlesFor(platform), catalogRef.dataFolders).mapLeft { it.failed }.bind()
    }

    fun enterConsole(platformId: PlatformId): Either<Failed, Arrivals> = activeService.enter(platformId).mapLeft { it.failed }

    fun leaveGame(gameId: GameId): Either<Failed, Arrivals> = activeService.leave(gameId).mapLeft { it.failed }

    fun removePlatform(platformId: PlatformId, artStore: DesktopArtStore): Either<Failed, Library> = either {
        val removedIds = activeService.library().games.filter { it.platform == platformId }.map { it.id }
        val updated = activeService.remove(platformId).mapLeft { it.failed }.bind()
        artStore.removeGames(removedIds)
        updated
    }

    fun selectGame(gameId: GameId): Either<Failed, Unit> = activeService.select(gameId).mapLeft { it.failed }.map { }

    fun renameGame(gameId: GameId, name: String): Either<Failed, Game> =
        activeService.rename(gameId, DisplayName.of(name)).mapLeft { it.failed }

    fun chooseLabel(gameId: GameId, label: LabelChoice): Either<Failed, Library> =
        activeService.chooseLabel(gameId, label).mapLeft { it.failed }

    fun launchChoice(gameId: GameId, disc: Option<Int>): Either<Failed, LaunchChoice> =
        activeService.launchChoice(gameId, disc).mapLeft { it.failed }

    fun recordLaunch(gameId: GameId, disc: Int): Either<Failed, Library> = activeService.recordLaunch(gameId, disc).mapLeft { it.failed }

    fun orderConsoles(order: List<PlatformId>): Either<Failed, Library> = activeService.orderConsoles(order).mapLeft { it.failed }

    fun placeConsole(platformId: PlatformId, gap: Int): Either<Failed, List<String>> = either {
        val platforms = catalogRef.catalog.shown
        val updated = activeService.placeConsole(platformId, gap, platforms).mapLeft { it.failed }.bind()
        updated.shown(platforms).map { it.value }
    }

    fun sentLibrary(library: Library = currentLibrary()): Sent.Library {
        val catalog = catalogRef.catalog
        return library.sent(activeService.revision, activeService.shelves(catalog.shown), catalog)
    }

    fun launchPath(filePath: Option<FilePath>, uri: ContentUri): FilePath =
        filePath.getOrElse { FilePath(uri.value.removePrefix("content://local")) }
}
