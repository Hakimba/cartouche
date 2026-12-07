// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.art

import android.util.Log
import app.cartouche.android.TAG
import app.cartouche.android.trace
import app.cartouche.core.art.ArtVersion
import app.cartouche.core.art.BoxCandidates
import app.cartouche.core.art.BoxFace
import app.cartouche.core.art.Candidate
import app.cartouche.core.server.ServerGame
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.key
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.filterOption
import arrow.core.firstOrNone
import arrow.core.flatMap
import arrow.core.flatten
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.right
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import java.io.File

/** A face of a box as kept: the shelf's picture, and the close-up's, the same file when the scan is no larger. */
internal class PrintedFace(val shelf: StoredArt, val large: StoredArt)

/**
 * Downloads the scans of server games' boxes, face by face, on [downloads], and keeps them in [store]; [found] hears
 * each game whose faces it has, kept or downloaded. Each face takes the first of its candidates that the source gives,
 * those it answered it has none of remembered so, and waits for the game's next ask once a source does not answer now.
 * A country guessed for a box ([BoxCandidates.guessed]) is often missing: its back and spine are asked only once its
 * cover was had. A game already under way is not asked for again. A console's boxes printed [ahead] are kept for its
 * shelf, one game at a time, and told only for those the shelf asks meanwhile.
 */
internal class BoxScans(
    private val store: ArtStore,
    private val fetch: Fetch,
    private val scope: CoroutineScope,
    private val downloads: CoroutineDispatcher,
    private val decoding: Semaphore,
    private val found: (ServerGame, Map<BoxFace, PrintedFace>) -> Unit,
) {
    /** The games being printed, and by whom: one key at a time, so a game the shelf asks while printed ahead is told. */
    private val underWay = HashMap<ServerKey, Printer>()

    /** The consoles printed ahead, one after the other. */
    private val aheadTurn = Mutex()

    /** Off from [stop] to [start]: a game is played meanwhile, no download starts; those under way end. */
    private val running = MutableStateFlow(true)

    fun stop() {
        running.value = false
    }

    fun start() {
        running.value = true
    }

    /** Prints [game]'s [box], looked for in sources of [version]. */
    fun print(game: ServerGame, box: BoxCandidates, version: Option<ArtVersion>) {
        if (box.faces.isEmpty() || !take(game.key, Printer.SHELF)) return
        scope.launch(downloads) {
            try {
                running.first { it }
                val printed = faces(box, version)
                trace("art") { "${game.title}: box faces ${printed.keys.map { it.media }} of ${box.faces.keys.size}" }
                if (printed.isNotEmpty()) found(game, printed)
            } finally {
                release(game.key)
            }
        }
    }

    /**
     * Prints [boxes] before their shelf is opened, so that it opens on scans kept: one game at a time, after the consoles
     * asked before, a game its shelf prints meanwhile left to it.
     */
    fun ahead(boxes: List<Pair<ServerGame, BoxCandidates>>, version: Option<ArtVersion>) {
        if (boxes.isEmpty()) return
        scope.launch(downloads) {
            aheadTurn.withLock {
                boxes.forEach { (game, box) -> if (box.faces.isNotEmpty() && take(game.key, Printer.AHEAD)) printAhead(game, box, version) }
            }
            trace("art") { "${boxes.size} boxes printed ahead" }
        }
    }

    private suspend fun printAhead(game: ServerGame, box: BoxCandidates, version: Option<ArtVersion>) {
        val printed =
            Either.catch {
                running.first { it }
                faces(box, version)
            }
        val asked = release(game.key)
        printed.fold({ Log.e(TAG, "${game.title}: box not printed ahead: ${it.javaClass.name}") }) { faces ->
            if (asked && faces.isNotEmpty()) found(game, faces)
        }
    }

    /** Who prints a game: its shelf, or [ahead], the shelf having asked for it meanwhile or not. */
    private enum class Printer { SHELF, AHEAD, AHEAD_ASKED }

    /** Whether [printer] takes [key]; a shelf asking for a game printed ahead has it told once printed. */
    private fun take(key: ServerKey, printer: Printer): Boolean = synchronized(underWay) {
        underWay.getOrNone(key).fold({
            underWay[key] = printer
            true
        }) { holder ->
            if (printer == Printer.SHELF && holder == Printer.AHEAD) underWay[key] = Printer.AHEAD_ASKED
            false
        }
    }

    /** [key] printed: whether its shelf asked for it while it was printed ahead. */
    private fun release(key: ServerKey): Boolean = synchronized(underWay) { underWay.remove(key) == Printer.AHEAD_ASKED }

    /** [box]'s faces had, the cover first: the guessed country's back and spine are left out unless its cover was had. */
    private suspend fun faces(box: BoxCandidates, version: Option<ArtVersion>): Map<BoxFace, PrintedFace> {
        val cover = box.faces.getOrNone(BoxFace.COVER).fold({ emptyList() }) { it.toList() }
        val printed = mapOf(BoxFace.COVER to first(cover, version))
        val unhad = box.guessed.filterNot { country -> cover.any { it.region == country.region && store.variant(it).isSome() } }
        val others =
            (box.faces - BoxFace.COVER).mapValues { (_, candidates) ->
                first(candidates.filterNot { candidate -> unhad.isSome { it.region == candidate.region } }, version)
            }
        return (printed + others).flatMap { (face, art) -> art.map { face to it }.toList() }.toMap()
    }

    /** Why a candidate's scan was not had: the next is tried at once, or the face waits for the game's next ask. */
    private enum class Missed { NEXT, LATER }

    /**
     * The first of [candidates] kept or downloaded; once one could not be had now, the first kept after it meanwhile (a
     * box already printed keeps its face while a better scan waits for the game's next ask), or none.
     */
    private suspend fun first(candidates: List<Candidate>, version: Option<ArtVersion>): Option<PrintedFace> {
        val looked = candidates.filterNot { store.isMissing(it, version) }
        for ((at, candidate) in looked.withIndex()) {
            when (val scan = store.variant(candidate).fold({ downloaded(candidate, version) }) { it.right() }) {
                is Either.Right -> return Some(printed(candidate, scan.value))
                is Either.Left -> if (scan.value == Missed.LATER) return kept(looked.drop(at + 1))
            }
        }
        return None
    }

    private fun kept(candidates: List<Candidate>): Option<PrintedFace> =
        candidates.map { candidate -> store.variant(candidate).map { printed(candidate, it) } }.filterOption().firstOrNone()

    private fun printed(candidate: Candidate, shelf: StoredArt) = PrintedFace(shelf, store.largeVariant(candidate).getOrElse { shelf })

    /** [candidate]'s scan, its margin cut away, kept; a source with no such scan, or one Android cannot read, is the next one's turn. */
    private suspend fun downloaded(candidate: Candidate, version: Option<ArtVersion>): Either<Missed, StoredArt> = Either
        .catch { store.downloading { image -> kept(candidate, version, image) }.mapLeft { Missed.LATER }.flatten() }
        .mapLeft { e ->
            // Its class alone: its message may hold a URL with the credentials.
            Log.e(TAG, "${candidate.identity} not downloaded: ${e.javaClass.name}")
            Missed.LATER
        }.flatten()

    private suspend fun kept(candidate: Candidate, version: Option<ArtVersion>, image: File): Either<Missed, StoredArt> = fetch
        .get(candidate, Progress.NONE, image)
        .mapLeft { failure ->
            if (failure == FetchFailure.NotFound) {
                store.markMissing(candidate, version).onLeft {
                    trace("art") { "${candidate.identity} not remembered as missing: ${it.message}" }
                }
                Missed.NEXT
            } else {
                Missed.LATER
            }
        }.flatMap { ArtImages.face(image, decoding).mapLeft { Missed.NEXT } }
        .flatMap { face -> store.saveVariant(candidate, face.shelf, face.large).mapLeft { Missed.LATER } }
}
