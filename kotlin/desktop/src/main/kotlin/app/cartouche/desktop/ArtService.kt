// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.desktop

import app.cartouche.core.art.ArtRequest
import app.cartouche.core.art.ArtSources
import app.cartouche.core.art.ArtVariant
import app.cartouche.core.art.Candidate
import app.cartouche.core.art.LabelCut
import app.cartouche.core.art.LabelFraming
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.platforms.ArtKind
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlatformTables
import app.cartouche.core.serialName
import app.cartouche.core.storage.StateUnreadable
import app.cartouche.wire.ART_SIGNAL
import app.cartouche.wire.Code
import app.cartouche.wire.Failed
import app.cartouche.wire.Sent
import app.cartouche.wire.VariantFailure
import app.cartouche.wire.jsonOf
import app.cartouche.wire.storage.StorageFailure
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.filterOption
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.raise.either
import arrow.core.toOption
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import java.awt.Color
import java.awt.Rectangle
import java.awt.RenderingHints
import java.awt.image.BufferedImage
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.security.MessageDigest
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import javax.imageio.ImageIO
import kotlin.math.roundToInt

internal class DesktopArtStore(private val artDir: File) {
    init {
        artDir.mkdirs()
    }

    fun storedFor(gameId: GameId, own: Boolean): Option<File> {
        val file = fileFor(gameId, own)
        return if (file.isFile && file.length() > 0) Some(file) else None
    }

    fun variantFile(gameId: GameId, region: String, source: String): File {
        val stem = sha1(gameId.value)
        val safeRegion = region.replace(Regex("[^A-Za-z0-9_-]"), "_")
        val safeSource = source.replace(Regex("[^A-Za-z0-9_-]"), "_")
        return File(artDir, "variants/${stem}_${safeRegion}_$safeSource.jpg")
    }

    fun fileFor(gameId: GameId, own: Boolean): File {
        val stem = sha1(gameId.value)
        return File(artDir, if (own) "${stem}_own.jpg" else "$stem.jpg")
    }

    fun write(file: File, bytes: ByteArray): Either<StorageFailure, File> = AtomicStorage.writeBytes(file, bytes).map { file }

    fun removeGames(gameIds: List<GameId>) {
        for (id in gameIds) {
            fileFor(id, own = false).delete()
            fileFor(id, own = true).delete()
            val prefix = "${sha1(id.value)}_"
            val variantsDir = File(artDir, "variants")
            variantsDir.listFiles { f -> f.name.startsWith(prefix) }.toOption().onSome { files ->
                files.forEach { it.delete() }
            }
        }
    }

    private companion object {
        fun sha1(text: String): String =
            MessageDigest.getInstance("SHA-1").digest(text.encodeToByteArray()).joinToString("") { "%02x".format(it) }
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
            { text -> Either.catch { Json.decodeFromString<Set<String>>(text) }.mapLeft { StateUnreadable(it.toString()) } },
            { set -> Json.encodeToString(set) },
        )
    private var absentGames: MutableSet<String> = absencesStore.get().toMutableSet()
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
            gameIds
                .map { byId[it].toOption() }
                .filterOption()
                .filter { game ->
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
                                absencesStore.set(absentGames.toSet())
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
                val cached = store.variantFile(game.id, v.region.name, v.candidate.source.serialName)
                val path = if (cached.isFile && cached.length() > 0) Some(cached.absolutePath) else None
                v.sentLabelVariant(None, path, None)
            }
        return Sent.LabelVariants(sent)
    }

    fun chooseLabel(
        game: Game,
        region: String,
        source: String,
        catalog: Catalog,
    ): Either<Failed, Pair<Sent.ArtAnswer, LabelChoice.Region>> = either {
        val sources = sourcesFor(catalog, game.platform)
        val variants = sources.variantsOf(game) { true }
        val chosen =
            variants
                .firstOrNone { it.region.name == region && it.candidate.source.serialName == source }
                .getOrElse { raise(Failed(Code.NO_IMAGE, "Unknown label variant")) }
        val cached = store.variantFile(game.id, chosen.region.name, chosen.candidate.source.serialName)
        val bytes =
            if (cached.isFile && cached.length() > 0) {
                cached.readBytes()
            } else {
                when (val dl = downloadCandidate(chosen.candidate)) {
                    is DownloadResult.Bytes -> {
                        val rendered =
                            renderLabel(dl.data, chosen.candidate, sources.cutOf(game)).getOrElse {
                                raise(Failed(Code.UNREADABLE_IMAGE, "Could not decode or crop label image"))
                            }
                        store.write(cached, rendered)
                        rendered
                    }
                    is DownloadResult.NotFound -> raise(Failed(Code.NO_IMAGE, "Label image not found"))
                    is DownloadResult.NetworkError -> raise(Failed(Code.UNEXPECTED, dl.detail))
                }
            }
        val dest = store.fileFor(game.id, own = false)
        store.write(dest, bytes).mapLeft { Failed(Code.FOLDER_UNAVAILABLE, it.message) }.bind()
        Sent.ArtAnswer(Sent.Art(game.id.value, dest.absolutePath)) to LabelChoice.Region(chosen.region, chosen.candidate.source)
    }

    fun keepOwnLabel(gameId: GameId, sourcePath: String, framing: LabelFraming): Either<Failed, Sent.ArtAnswer> = either {
        val src = File(sourcePath)
        if (!src.isFile) raise(Failed(Code.NO_IMAGE, "Image file not found: $sourcePath"))
        val img =
            Either
                .catch { ImageIO.read(src).toOption() }
                .getOrElse { None }
                .getOrElse { raise(Failed(Code.UNREADABLE_IMAGE, "Could not read image: $sourcePath")) }
        val shown = framing.framed(img.width, img.height)
        val scale = LARGEST_LABEL.toDouble() / maxOf(shown.width, shown.height)
        val width = maxOf(1, (shown.width * scale).roundToInt())
        val height = maxOf(1, (shown.height * scale).roundToInt())
        val label = BufferedImage(width, height, BufferedImage.TYPE_INT_RGB)
        val g = label.createGraphics()
        try {
            g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR)
            g.drawImage(img, 0, 0, width, height, shown.left, shown.top, shown.right, shown.bottom, null)
        } finally {
            g.dispose()
        }
        val bytes =
            Either
                .catch {
                    ByteArrayOutputStream().use { out ->
                        if (!ImageIO.write(label, "jpg", out)) error("No JPEG writer")
                        out.toByteArray()
                    }
                }.getOrElse { raise(Failed(Code.UNREADABLE_IMAGE, "Could not encode own label: $it")) }
        val dest = store.fileFor(gameId, own = true)
        store.write(dest, bytes).mapLeft { Failed(Code.FOLDER_UNAVAILABLE, it.message) }.bind()
        Sent.ArtAnswer(Sent.Art(gameId.value, dest.absolutePath))
    }

    private fun ArtVariant.sentLabelVariant(
        game: Option<GameId>,
        path: Option<String>,
        failure: Option<VariantFailure>,
    ): Sent.LabelVariant = Sent.LabelVariant(game.map { it.value }, region.name, candidate.source, candidate.source.label, path, failure)

    internal companion object {
        const val LARGEST_LABEL = 1024
        private const val MARGIN_ALPHA = 32

        fun renderLabel(bytes: ByteArray, candidate: Candidate, cut: LabelCut): Option<ByteArray> {
            val img =
                Either
                    .catch { ImageIO.read(ByteArrayInputStream(bytes)).toOption() }
                    .getOrElse { None }
                    .getOrElse { return None }
            val medium = opaquePart(img)
            val labelRect = cut.on(candidate, medium.width, medium.height).getOrElse { return None }
            val left = medium.x + labelRect.left
            val top = medium.y + labelRect.top
            val right = left + labelRect.width
            val bottom = top + labelRect.height
            val longest = maxOf(labelRect.width, labelRect.height)
            val scale = minOf(1.0, LARGEST_LABEL.toDouble() / longest)
            val width = maxOf(1, (labelRect.width * scale).roundToInt())
            val height = maxOf(1, (labelRect.height * scale).roundToInt())
            val square = cut.kind == ArtKind.Disc
            val canvasW = if (square) maxOf(width, height) else width
            val canvasH = if (square) maxOf(width, height) else height
            val out = BufferedImage(canvasW, canvasH, BufferedImage.TYPE_INT_RGB)
            val g = out.createGraphics()
            try {
                g.color = Color.BLACK
                g.fillRect(0, 0, canvasW, canvasH)
                g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR)
                val dx = (canvasW - width) / 2
                val dy = (canvasH - height) / 2
                g.drawImage(img, dx, dy, dx + width, dy + height, left, top, right, bottom, null)
            } finally {
                g.dispose()
            }
            return Either
                .catch {
                    ByteArrayOutputStream().use { stream ->
                        if (!ImageIO.write(out, "jpg", stream)) error("No JPEG writer")
                        stream.toByteArray()
                    }
                }.getOrNone()
        }

        private fun opaquePart(img: BufferedImage): Rectangle {
            if (!img.colorModel.hasAlpha()) return Rectangle(0, 0, img.width, img.height)
            val row = IntArray(img.width)
            var left = img.width
            var top = img.height
            var right = -1
            var bottom = -1
            for (y in 0 until img.height) {
                img.getRGB(0, y, img.width, 1, row, 0, img.width)
                for (x in 0 until img.width) {
                    val alpha = (row[x] ushr 24) and 0xFF
                    if (alpha >= MARGIN_ALPHA) {
                        left = minOf(left, x)
                        right = maxOf(right, x)
                        top = minOf(top, y)
                        bottom = y
                    }
                }
            }
            return if (right < 0) {
                Rectangle(0, 0, img.width, img.height)
            } else {
                Rectangle(left, top, right - left + 1, bottom - top + 1)
            }
        }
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
                    val rendered = renderLabel(dl.data, candidate, req.cut)
                    if (rendered is Some) {
                        val dest = store.fileFor(game.id, own = false)
                        val written = store.write(dest, rendered.value)
                        if (written is Either.Right) {
                            return FetchOutcome.Found(written.value)
                        }
                        hadTransientError = true
                    }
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
                val req =
                    HttpRequest
                        .newBuilder(URI.create(url))
                        .header("User-Agent", "Cartouche")
                        .timeout(Duration.ofSeconds(15))
                        .GET()
                        .build()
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
