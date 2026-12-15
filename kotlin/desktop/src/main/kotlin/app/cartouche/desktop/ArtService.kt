// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.art.ArtRequest
import app.cartouche.core.art.ArtSources
import app.cartouche.core.art.Candidate
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlatformTables
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.raise.either
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import java.io.File
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import javax.imageio.ImageIO

internal class DesktopArtStore(private val artDir: File) {
    init {
        artDir.mkdirs()
    }

    fun storedFor(gameId: GameId, own: Boolean): Option<File> {
        val file = fileFor(gameId, own)
        return if (file.isFile && file.length() > 0) Some(file) else None
    }

    fun variantFile(gameId: GameId, region: String, source: String): File {
        val safeRegion = region.replace(Regex("[^A-Za-z0-9_-]"), "_")
        val safeSource = source.replace(Regex("[^A-Za-z0-9_-]"), "_")
        return File(artDir, "variants/${gameId.value}_${safeRegion}_$safeSource.jpg")
    }

    fun fileFor(gameId: GameId, own: Boolean): File = File(artDir, if (own) "${gameId.value}_own.jpg" else "${gameId.value}.jpg")

    fun write(file: File, bytes: ByteArray): Either<StorageFailure, File> = AtomicStorage.writeBytes(file, bytes).map { file }

    fun removeGames(gameIds: List<GameId>) {
        for (id in gameIds) {
            fileFor(id, own = false).delete()
            fileFor(id, own = true).delete()
            val variantsDir = File(artDir, "variants")
            variantsDir.listFiles { f -> f.name.startsWith("${id.value}_") }?.forEach { it.delete() }
        }
    }
}

internal class DesktopArtService(
    dataDir: File,
    private val appDataDir: File,
    private val scope: CoroutineScope,
    private val emitSignal: (String, String) -> Unit,
) {
    val store = DesktopArtStore(File(dataDir, "art"))
    private val absencesStore =
        StateFile(
            File(dataDir, "absences.json"),
            emptySet<String>(),
            { text -> Either.catch { Json.decodeFromString<Set<String>>(text) }.mapLeft { it.toString() } },
            { set -> Json.encodeToString(set) },
        )
    private var absentGames: MutableSet<String> = absencesStore.read().toMutableSet()
    private val mutex = Mutex()
    private val http =
        HttpClient
            .newBuilder()
            .connectTimeout(Duration.ofSeconds(10))
            .followRedirects(HttpClient.Redirect.NORMAL)
            .build()
    private val tablesCache = ConcurrentHashMap<PlatformId, ArtSources>()
    private val inFlight = ConcurrentHashMap.newKeySet<GameId>()

    fun storedArt(games: List<Game>): Pair<List<Sent.Art>, List<String>> {
        val found = ArrayList<Sent.Art>()
        val absentIds = ArrayList<String>()
        for (game in games) {
            val file = store.storedFor(game.id, game.label == LabelChoice.Own)
            if (file is Some) {
                found += Sent.Art(game.id.value, file.value.absolutePath)
            } else if (game.id.value in absentGames) {
                absentIds += game.id.value
            }
        }
        return found to absentIds
    }

    fun focus(gameIds: List<GameId>, games: List<Game>, catalog: Catalog) {
        val byId = games.associateBy { it.id }
        val toFetch =
            gameIds.mapNotNull { byId[it] }.filter { game ->
                store.storedFor(game.id, game.label == LabelChoice.Own).isNone() &&
                    game.id.value !in absentGames &&
                    inFlight.add(game.id)
            }
        if (toFetch.isEmpty()) return

        scope.launch(Dispatchers.IO) {
            val total = toFetch.size
            var done = 0
            for (game in toFetch) {
                try {
                    val result = fetchBestArt(game, catalog)
                    done += 1
                    val progress = Sent.ArtProgress(done, total)
                    when (result) {
                        is FetchOutcome.Found -> {
                            val change =
                                Sent.ArtChange(
                                    progress,
                                    found = Some(Sent.Art(game.id.value, result.file.absolutePath)),
                                )
                            emitSignal(ART_SIGNAL, jsonOf(change))
                        }
                        is FetchOutcome.Absent -> {
                            mutex.withLock {
                                absentGames.add(game.id.value)
                                absencesStore.write(absentGames.toSet())
                            }
                            emitSignal(ART_SIGNAL, jsonOf(Sent.ArtChange(progress, absent = listOf(game.id.value))))
                        }
                        is FetchOutcome.RetryLater -> {
                            emitSignal(ART_SIGNAL, jsonOf(Sent.ArtChange(progress)))
                        }
                    }
                } finally {
                    inFlight.remove(game.id)
                }
            }
        }
    }

    fun labelVariants(game: Game, catalog: Catalog): Sent.LabelVariants {
        val sources = sourcesFor(catalog, game.platform)
        val variants = sources.variantsOf(game) { true }
        val sent =
            variants.map { v ->
                val cached = store.variantFile(game.id, v.region.name, v.candidate.source.name)
                val path = if (cached.isFile && cached.length() > 0) Some(cached.absolutePath) else None
                v.sent(None, path, None)
            }
        return Sent.LabelVariants(sent)
    }

    fun chooseLabel(game: Game, region: String, source: String, catalog: Catalog): Either<Failure, Sent.ArtAnswer> = either {
        val sources = sourcesFor(catalog, game.platform)
        val variants = sources.variantsOf(game) { true }
        val chosen =
            variants
                .firstOrNone { it.region.name == region && it.candidate.source.name == source }
                .getOrElse { raise(Failure(Code.NO_IMAGE, "Unknown label variant")) }
        val cached = store.variantFile(game.id, chosen.region.name, chosen.candidate.source.name)
        val bytes =
            if (cached.isFile && cached.length() > 0) {
                cached.readBytes()
            } else {
                when (val dl = downloadCandidate(chosen.candidate)) {
                    is DownloadResult.Bytes -> {
                        store.write(cached, dl.data)
                        dl.data
                    }
                    is DownloadResult.NotFound -> raise(Failure(Code.NO_IMAGE, "Label image not found"))
                    is DownloadResult.NetworkError -> raise(Failure(Code.UNEXPECTED, dl.detail))
                }
            }
        val dest = store.fileFor(game.id, own = false)
        store.write(dest, bytes).mapLeft { Failure(Code.FOLDER_UNAVAILABLE, it.message) }.bind()
        Sent.ArtAnswer(Sent.Art(game.id.value, dest.absolutePath))
    }

    fun keepOwnLabel(gameId: GameId, sourcePath: String): Either<Failure, Sent.ArtAnswer> = either {
        val src = File(sourcePath)
        if (!src.isFile) raise(Failure(Code.NO_IMAGE, "Image file not found: $sourcePath"))
        val img =
            Either.catch { ImageIO.read(src) }.getOrNull()
                ?: raise(Failure(Code.UNREADABLE_IMAGE, "Could not read image: $sourcePath"))
        val dest = store.fileFor(gameId, own = true)
        val ok =
            Either
                .catch {
                    val tmp = File(dest.parentFile, ".${dest.name}.tmp")
                    ImageIO.write(img, "jpg", tmp)
                    tmp.renameTo(dest)
                }.getOrElse { false }
        if (!ok) raise(Failure(Code.FOLDER_UNAVAILABLE, "Could not save own label"))
        Sent.ArtAnswer(Sent.Art(gameId.value, dest.absolutePath))
    }

    private sealed interface FetchOutcome {
        data class Found(val file: File) : FetchOutcome

        data object Absent : FetchOutcome

        data object RetryLater : FetchOutcome
    }

    private sealed interface DownloadResult {
        data class Bytes(val data: ByteArray) : DownloadResult

        data object NotFound : DownloadResult

        data class NetworkError(val detail: String) : DownloadResult
    }

    private fun fetchBestArt(game: Game, catalog: Catalog): FetchOutcome {
        val sources = sourcesFor(catalog, game.platform)
        val req: ArtRequest = sources.requestFor(game).getOrElse { return FetchOutcome.Absent }
        var hadTransientError = false
        for (candidate in req.candidates) {
            when (val dl = downloadCandidate(candidate)) {
                is DownloadResult.Bytes -> {
                    val dest = store.fileFor(game.id, own = false)
                    val written = store.write(dest, dl.data)
                    if (written is Either.Right) {
                        return FetchOutcome.Found(written.value)
                    }
                    hadTransientError = true
                }
                is DownloadResult.NotFound -> continue
                is DownloadResult.NetworkError -> hadTransientError = true
            }
        }
        return if (hadTransientError) FetchOutcome.RetryLater else FetchOutcome.Absent
    }

    private fun downloadCandidate(candidate: Candidate): DownloadResult {
        val url =
            when (candidate) {
                is Candidate.Web -> candidate.url.value
                is Candidate.Texture -> return DownloadResult.NotFound
            }
        return Either
            .catch {
                val req = HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(15)).GET().build()
                val resp = http.send(req, HttpResponse.BodyHandlers.ofByteArray())
                when (resp.statusCode()) {
                    in 200..299 -> {
                        val body = resp.body()
                        if (body.isNotEmpty()) DownloadResult.Bytes(body) else DownloadResult.NotFound
                    }
                    404, 410 -> DownloadResult.NotFound
                    else -> DownloadResult.NetworkError("HTTP ${resp.statusCode()}")
                }
            }.getOrElse { DownloadResult.NetworkError(it.toString()) }
    }

    private fun sourcesFor(catalog: Catalog, platformId: PlatformId): ArtSources = tablesCache.computeIfAbsent(platformId) { id ->
        val artFile = File(appDataDir, "art/${id.value}.tsv")
        val artText = if (artFile.isFile) Some(artFile.readText()) else None
        ArtSources.of(catalog, id, PlatformTables(art = artText))
    }
}
