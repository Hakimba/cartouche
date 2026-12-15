// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.ContentUri
import app.cartouche.core.files.FileFacts
import app.cartouche.core.library.Arrivals
import app.cartouche.core.library.ArrivalsFormat
import app.cartouche.core.library.Coming
import app.cartouche.core.library.DataFolders
import app.cartouche.core.library.DemoLibrary
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.DisplayName
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.FolderWalk
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.Library
import app.cartouche.core.library.LibraryError
import app.cartouche.core.library.ListedFile
import app.cartouche.core.library.PlacementError
import app.cartouche.core.library.PlatformSetup
import app.cartouche.core.library.Scan
import app.cartouche.core.library.TitleIndex
import app.cartouche.core.library.VariantError
import app.cartouche.core.library.WalkFailure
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
import app.cartouche.core.shelves.Selection
import app.cartouche.core.shelves.SelectionFormat
import app.cartouche.core.shelves.Shelves
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.raise.either
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.TimeSource

internal data class LoadedCatalog(
    val catalog: Catalog,
    val dataFolders: DataFolders,
    val coming: Coming,
    val players: LinuxPlayers,
    val dataDir: File,
)

internal class LibraryService(dataDir: File, private val appDataDir: File) {
    private val libraryStore = LibraryStore(File(dataDir, "library.json"))
    private val factsStore = FactsStore(File(dataDir, "facts.json"))
    private val arrivalsStore =
        StateFile(
            File(dataDir, "arrivals.json"),
            Arrivals(),
            { text -> ArrivalsFormat.decode(text).mapLeft { it.detail } },
            ArrivalsFormat::encode,
        )
    private val selectionStore =
        StateFile(
            File(dataDir, "selection.json"),
            Selection(),
            { text -> SelectionFormat.decode(text).mapLeft { it.detail } },
            SelectionFormat::encode,
        )
    val settingsStore =
        StateFile(
            File(dataDir, "settings.json"),
            Settings(),
            { text -> SettingsFormat.decode(text).mapLeft { it.detail } },
            SettingsFormat::encode,
        )

    private var revision: Int = 0
    private var loaded: Library = Library()
    private var loadProblem: Option<String> = None
    private var libraryInitialized: Boolean = false
    private var arrivals: Arrivals = arrivalsStore.read()
    private var selection: Selection = selectionStore.read()
    private var useDemo: Boolean = false
    private val titlesCache = ConcurrentHashMap<PlatformId, TitleIndex>()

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

    @Volatile
    var finders: Finders = Finders(Library())
        private set

    fun loadCatalogFromDisk(supported: Set<PlatformId>, coming: Coming): Either<CatalogError, LoadedCatalog> {
        val defs = HashMap<String, String>()
        for (dirName in listOf("platforms/daijishou", "platforms/cartouche")) {
            val dir = File(appDataDir, dirName)
            dir.listFiles { f -> f.extension == "json" }?.forEach { f ->
                defs[f.name] = f.readText()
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

    fun currentRevision(): Int = revision

    fun currentLibrary(): Library {
        ensureLoaded()
        return loaded
    }

    fun currentArrivals(): Arrivals = arrivals

    fun loadLibraryAnswer(): Pair<Library, Option<String>> {
        ensureLoaded()
        return loaded to loadProblem
    }

    fun useDemoLibrary(gamesCount: Int, platformId: Option<PlatformId>): Library {
        useDemo = true
        val platforms =
            platformId.fold(
                { catalogRef.catalog.platforms.map { it.id } },
                { listOf(it) },
            )
        loaded = DemoLibrary.of(gamesCount, platforms)
        revision += 1
        rebuildFinders()
        return loaded
    }

    fun setUpPlatform(
        platformId: PlatformId,
        discGrouping: DiscGrouping,
        folderDepth: FolderDepth,
        folderUri: Option<String>,
        playerId: Option<String>,
        variantId: Option<String>,
    ): Either<Failure, Library> = either {
        ensureLoaded()
        val platform = findPlatform(platformId).bind()
        val uri =
            folderUri.filter { it.isNotEmpty() }.flatMap { raw ->
                val path = if (raw.startsWith("content://")) raw else "content://local$raw"
                ContentUri.parse(path)
            }
        val setup =
            PlatformSetup(
                folder = uri,
                player = playerId.filter { it.isNotEmpty() }.map(::PlayerId),
                discs = discGrouping,
                depth = folderDepth,
            )
        val next =
            loaded
                .setUp(platform.id, setup, variantId.filter { it.isNotEmpty() }, catalogRef.coming)
                .mapLeft { err ->
                    when (err) {
                        is VariantError.Unknown -> Failure(Code.UNKNOWN_VARIANT, "Unknown variant ${err.id}")
                        is VariantError.NotInLibrary -> Failure(Code.NOT_IN_LIBRARY, "Platform ${err.platform.value} not in library")
                        is VariantError.Coming -> Failure(Code.COMING_CONSOLE, "Variant ${err.id} is coming")
                    }
                }.bind()
        saveLibrary(next).bind()
        next
    }

    suspend fun previewPlatform(
        platformId: PlatformId,
        folderDepth: FolderDepth,
        discGrouping: DiscGrouping,
        folderUri: String,
    ): Either<Failure, Sent.ScanReport> = either {
        val platform = findPlatform(platformId).bind()
        val started = TimeSource.Monotonic.markNow()
        val dir = File(folderUri.removePrefix("content://local"))
        val walk =
            FolderWalk
                .files(
                    folderDepth,
                    catalogRef.dataFolders,
                    children = DesktopFolders.childrenListing(dir),
                ).mapLeft { it.toFailure() }
                .bind()
        val titles = titlesFor(platform.id)
        val scan = Scan.of(platform, walk, titles, discGrouping)
        Sent.ScanReport(scan.games.size, started.elapsedNow().inWholeMilliseconds)
    }

    suspend fun scanPlatform(platformId: PlatformId): Either<Failure, Pair<Library, Sent.ScanReport>> = either {
        ensureLoaded()
        val platform = findPlatform(platformId).bind()
        val setup = loaded.setup(platform.id)
        val folderUri = setup.folder.getOrElse { raise(Failure(Code.NO_FOLDER, "No folder is set for ${platform.id.value}")) }
        val started = TimeSource.Monotonic.markNow()
        val dir = File(folderUri.value.removePrefix("content://local"))
        val walk =
            FolderWalk
                .files(
                    setup.depth,
                    catalogRef.dataFolders,
                    children = DesktopFolders.childrenListing(dir),
                ).mapLeft { it.toFailure() }
                .bind()
        val facts = readFacts(platform.id, walk.files)
        val titles = titlesFor(platform.id)
        val scan = Scan.of(platform, walk, titles, setup.discs, facts)
        val before = loaded
        val next = before.withScan(platform.id, scan)
        saveLibrary(next).bind()
        arrivals = arrivals.after(platform.id, before, next)
        arrivalsStore.write(arrivals)
        factsStore.save()
        next to Sent.ScanReport(scan.games.size, started.elapsedNow().inWholeMilliseconds)
    }

    suspend fun refreshPlatform(platformId: PlatformId): Either<Failure, Option<Library>> = either {
        ensureLoaded()
        val platform = findPlatform(platformId).bind()
        val setup = loaded.setup(platform.id)
        val folderUri = setup.folder.getOrElse { return@either None }
        val dir = File(folderUri.value.removePrefix("content://local"))
        val walk =
            FolderWalk
                .files(
                    setup.depth,
                    catalogRef.dataFolders,
                    children = DesktopFolders.childrenListing(dir),
                ).mapLeft { it.toFailure() }
                .bind()
        val facts = readFacts(platform.id, walk.files)
        val titles = titlesFor(platform.id)
        val scan = Scan.of(platform, walk, titles, setup.discs, facts)
        val before = loaded
        val next = before.withScan(platform.id, scan)
        if (before.scansAlike(platform.id, next)) {
            None
        } else {
            saveLibrary(next).bind()
            arrivals = arrivals.after(platform.id, before, next)
            arrivalsStore.write(arrivals)
            factsStore.save()
            Some(next)
        }
    }

    fun enterConsole(platformId: PlatformId): Arrivals {
        arrivals = arrivals.entered(platformId)
        arrivalsStore.write(arrivals)
        return arrivals
    }

    fun leaveGame(gameId: GameId): Arrivals {
        arrivals = arrivals.left(gameId)
        arrivalsStore.write(arrivals)
        return arrivals
    }

    fun removePlatform(platformId: PlatformId, artStore: DesktopArtStore): Either<Failure, Library> = either {
        ensureLoaded()
        findPlatform(platformId).bind()
        val removedGameIds = loaded.games.filter { it.platform == platformId }.map { it.id }
        val next = loaded.without(platformId)
        saveLibrary(next).bind()
        arrivals = arrivals.within(next)
        arrivalsStore.write(arrivals)
        selection = selection.without(platformId)
        selectionStore.write(selection)
        factsStore.removePlatform(platformId)
        factsStore.save()
        artStore.removeGames(removedGameIds)
        next
    }

    fun selectGame(gameId: GameId): Either<Failure, Unit> = either {
        ensureLoaded()
        val game = findGame(gameId).bind()
        selection = selection.with(game)
        selectionStore.write(selection)
    }

    fun renameGame(gameId: GameId, rawName: String): Either<Failure, Game> = either {
        ensureLoaded()
        val game = findGame(gameId).bind()
        val display =
            if (rawName.isBlank()) {
                None
            } else {
                Some(
                    DisplayName.of(rawName).getOrElse {
                        raise(Failure(Code.INVALID_REQUEST, "Invalid display name"))
                    },
                )
            }
        val next = loaded.withDisplayName(game.id, display)
        saveLibrary(next).bind()
        next.game(game.id).getOrElse { game }
    }

    fun orderConsoles(order: List<PlatformId>): Either<Failure, Unit> = either {
        ensureLoaded()
        saveLibrary(loaded.withConsoleOrder(order)).bind()
    }

    fun placeConsole(platformId: PlatformId, gap: Int): Either<Failure, List<PlatformId>> = either {
        ensureLoaded()
        val allPlatforms = catalogRef.catalog.platforms.map { it.id }
        val shown = loaded.shown(allPlatforms)
        val next =
            loaded
                .withConsoleAt(platformId, gap, shown)
                .mapLeft { err ->
                    when (err) {
                        is PlacementError.NotInLibrary -> Failure(Code.NOT_IN_LIBRARY, "Console not in library")
                        is PlacementError.GapOutOfRange -> Failure(Code.GAP_OUT_OF_RANGE, "Gap $gap out of range")
                    }
                }.bind()
        saveLibrary(next).bind()
        next.inConsoleOrder(shown)
    }

    fun browse(platformId: PlatformId, order: Order, typed: String): View = finders.view(platformId, order, typed)

    fun titleMarks(platformId: PlatformId, position: Int, typed: String): List<Mark> = finders.marks(platformId, position, typed)

    fun sentLibrary(lib: Library = currentLibrary()): Sent.Library {
        val allPlatforms = catalogRef.catalog.platforms.map { it.id }
        val shown = lib.shown(allPlatforms)
        val shelves = Shelves.of(lib, shown, selection)
        return lib.sent(revision, shelves, catalogRef.catalog)
    }

    fun findGame(id: GameId): Either<Failure, Game> {
        ensureLoaded()
        return loaded.game(id).toEither { Failure(Code.UNKNOWN_GAME, "No game ${id.value}") }
    }

    fun findPlatform(id: PlatformId): Either<Failure, Platform> =
        catalogRef.catalog.platform(id).toEither { Failure(Code.UNKNOWN_PLATFORM, "No platform ${id.value}") }

    private fun ensureLoaded() {
        if (libraryInitialized) return
        libraryInitialized = true
        when (val result = libraryStore.load()) {
            is Either.Right -> {
                loaded = result.value.library
                loadProblem = None
            }
            is Either.Left -> {
                val moved = libraryStore.setAside()
                loaded = Library()
                val detail =
                    when (val err = result.value) {
                        is LibraryError.Unreadable -> err.detail
                        is LibraryError.UnsupportedVersion -> "Unsupported library version ${err.version}"
                    }
                loadProblem = Some(if (moved) detail else "$detail (could not set unreadable file aside)")
            }
        }
        rebuildFinders()
    }

    private fun saveLibrary(next: Library): Either<Failure, Unit> = either {
        if (!useDemo) {
            libraryStore.save(next).mapLeft { Failure(Code.FOLDER_UNAVAILABLE, it.message) }.bind()
        }
        loaded = next
        revision += 1
        rebuildFinders()
    }

    private fun rebuildFinders() {
        finders = Finders(loaded)
    }

    private fun titlesFor(platformId: PlatformId): TitleIndex = titlesCache.computeIfAbsent(platformId) { id ->
        val titlesFile = File(appDataDir, "titles/${id.value}.tsv")
        val printsFile = File(appDataDir, "prints/${id.value}.tsv")
        val titlesText = if (titlesFile.isFile) titlesFile.readText() else ""
        val printsText = if (printsFile.isFile) printsFile.readText() else ""
        TitleIndex.parse(titlesText, printsText)
    }

    private suspend fun readFacts(platformId: PlatformId, files: List<ListedFile>): Map<ContentUri, FileFacts> = coroutineScope {
        val gate = Semaphore(4)
        files
            .map { file ->
                async(Dispatchers.IO) {
                    gate.withPermit {
                        val facts = factsStore.factsFor(platformId, file).getOrElse { FileFacts.Silent }
                        file.uri to facts
                    }
                }
            }.awaitAll()
            .toMap()
    }

    private fun WalkFailure<StorageFailure>.toFailure(): Failure = when (this) {
        is WalkFailure.Unlisted -> Failure(Code.FOLDER_UNAVAILABLE, error.message)
        is WalkFailure.TooManyEntries -> Failure(Code.TOO_MANY_FILES, "Too many entries (limit $limit)")
    }
}
