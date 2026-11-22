// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.art

import android.util.Log
import app.cartouche.android.TAG
import app.cartouche.android.trace
import app.cartouche.core.art.ArtRequest
import app.cartouche.core.art.Candidate
import app.cartouche.core.server.ServerGame
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.key
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.right
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * The images of the labels of games arriving from the player's server, downloaded while their files are ([keep]) and
 * kept in [store] ([ArtStore.keepAhead]) with the label cut from each: [found] hears that label, which the game's
 * medium shows until the game is in the library; the look for its label then takes its image from there ([get]) with
 * no download. The image kept is the one that look would cut the label from: the first of the label's candidates the
 * sources give, those they answered they have none of remembered so. A source that does not answer now leaves the
 * label to that look, nothing remembered.
 */
internal class LabelsAhead(
    private val store: ArtStore,
    private val fetch: Fetch,
    private val scope: CoroutineScope,
    private val downloads: CoroutineDispatcher,
    private val decoding: Semaphore,
    private val found: (ServerGame, File) -> Unit,
) : Fetch {
    /** The look under way for each game, and what it looks for. */
    private data class Ahead(val request: ArtRequest, val job: Job)

    private val underWay = ConcurrentHashMap<ServerKey, Ahead>()

    /** Off from [stop] to [start]: a game is played meanwhile, no download starts; those under way end. */
    private val running = MutableStateFlow(true)

    fun stop() {
        running.value = false
    }

    fun start() {
        running.value = true
    }

    /**
     * Tells [game]'s label, from [request]'s image kept ahead, downloaded first when none is; once at a time, but a
     * request for other images or another cut (its whole file now identified as the library's scan will) replaces the
     * one under way, which may be another release's label, which the games would not show. On the planning thread, one
     * call at a time: what is under way is looked at then replaced with no other call between.
     */
    fun keep(game: ServerGame, request: ArtRequest) {
        val before = underWay.getOrNone(game.key)
        if (before.isSome { it.request.candidates == request.candidates && it.request.cut == request.cut }) {
            return trace("art") { "${request.title}: label ahead already under way" }
        }
        before.onSome { it.job.cancel() }
        val job =
            scope.launch(downloads, CoroutineStart.LAZY) {
                try {
                    if (!running.value) trace("art") { "${request.title}: label ahead waits for the app to come back" }
                    running.first { it }
                    label(request).fold({ trace("art") { "${request.title}: no label ahead" } }) { found(game, it) }
                } finally {
                    underWay.remove(game.key, Ahead(request, coroutineContext.job))
                }
            }
        underWay[game.key] = Ahead(request, job)
        job.start()
    }

    private suspend fun label(request: ArtRequest): Option<File> {
        for (candidate in request.candidates.filterNot { store.isMissing(it, request.version) }) {
            store.labelAhead(candidate).onSome { return Some(it) }
            when (tried(request, candidate)) {
                Tried.KEPT -> return store.labelAhead(candidate)
                Tried.NEXT -> continue
                Tried.LATER -> return None
            }
        }
        return None
    }

    /** [candidate]'s image, the one kept ahead when it is, downloaded otherwise. */
    override suspend fun get(candidate: Candidate, progress: Progress, image: File): Either<FetchFailure, Unit> =
        if (store.takeAhead(candidate, image)) {
            progress.read(Some(1.0))
            Unit.right()
        } else {
            fetch.get(candidate, progress, image)
        }

    private enum class Tried { KEPT, NEXT, LATER }

    /** Only the exception's class is logged: its message may hold a URL with the credentials. */
    private suspend fun tried(request: ArtRequest, candidate: Candidate): Tried = Either
        .catch {
            store.downloading { image -> fetched(request, candidate, image) }.getOrElse {
                trace("art") { "${request.title}: ${candidate.identity} not downloaded ahead: ${it.message}" }
                Tried.LATER
            }
        }.getOrElse { e ->
            Log.e(TAG, "${request.title}: ${candidate.identity} not downloaded ahead: ${e.javaClass.name}")
            Tried.LATER
        }

    private suspend fun fetched(request: ArtRequest, candidate: Candidate, image: File): Tried =
        fetch.get(candidate, Progress.NONE, image).fold({ failure ->
            trace("art") { "${request.title}: ${candidate.identity} not downloaded ahead: $failure" }
            when (failure) {
                FetchFailure.NotFound -> {
                    store.markMissing(candidate, request.version).onLeft {
                        trace("art") { "${request.title}: ${candidate.identity} not remembered as missing: ${it.message}" }
                    }
                    Tried.NEXT
                }
                is FetchFailure.Skipped -> Tried.NEXT
                is FetchFailure.Offline, is FetchFailure.Refused, FetchFailure.Unstored -> Tried.LATER
            }
        }) {
            // Passed over as the look passes it over: an image no label can be cut from.
            ArtImages
                .label(image, candidate, request.cut, decoding)
                .fold({ Tried.NEXT }) { label ->
                    if (store.keepAhead(candidate, image, label)) Tried.KEPT else Tried.LATER
                }.also { trace("art") { "${request.title}: ${candidate.identity} ahead: $it" } }
        }
}
