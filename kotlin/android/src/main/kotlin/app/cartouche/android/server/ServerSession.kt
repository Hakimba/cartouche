// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.storage.StateFile
import app.cartouche.android.trace
import app.cartouche.core.server.AddressError
import app.cartouche.core.server.GameDownload
import app.cartouche.core.server.Heartbeat
import app.cartouche.core.server.Pairing
import app.cartouche.core.server.PairingEnd
import app.cartouche.core.server.PollAnswer
import app.cartouche.core.server.Romm
import app.cartouche.core.server.RommPlatform
import app.cartouche.core.server.RommRom
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerCall
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.server.ServerFailure
import app.cartouche.core.server.ServerKey
import app.cartouche.core.server.ServerReply
import app.cartouche.core.server.Token
import app.cartouche.core.server.TransferFailure
import app.cartouche.wire.storage.StateFile
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.left
import arrow.core.raise.Raise
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.raise.withError
import arrow.core.right
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import java.io.File
import java.util.UUID

/** Where the device stands with the player's game server. */
internal sealed interface Link {
    data object None : Link

    /** The code shown, waiting for the player to approve it in the server's web page. */
    data class Waiting(val address: ServerAddress, val pairing: Pairing.Waiting) : Link

    /** The code was refused, or expired; the server paired before, if any, is still stored. */
    data class Ended(val address: ServerAddress, val why: PairingEnd) : Link

    data class Paired(val server: PairedServer, val reach: Reach) : Link
}

/**
 * What a test of an [address] found: RomM's [version], and whether the server paired there [accepts] the device (none
 * when it is not the one paired).
 */
internal data class Tested(val address: ServerAddress, val version: String, val accepts: Option<Boolean>)

/** How the paired server answered its last refresh. */
internal enum class Reach {
    /** It answered, or was not asked yet. */
    ANSWERED,

    /** It could not be reached, or its answer could not be read: its catalogue as last read stays. */
    UNREACHABLE,

    /** It refused the token: the player pairs again; the catalogue as last read stays. */
    REFUSED,
}

/** Why a pairing could not start. */
internal sealed interface PairingFailure {
    data class Address(val error: AddressError) : PairingFailure

    data class Server(val failure: ServerFailure) : PairingFailure

    /** A RomM with no account yet: its owner finishes setting it up first. */
    data object SettingUp : PairingFailure

    /** A RomM older than 5.0, before its device flow: to be updated. */
    data object TooOld : PairingFailure
}

/**
 * The player's game server: the pairing ([pair], by RomM's device flow), the server paired ([ServerLinkStore]) and
 * its catalogue as last read ([ServerCatalogue], `remote/catalogue.json`), refreshed by [refresh]. Each change of the
 * [Link] is told to [linkChanged], each new catalogue to [catalogueChanged], with the one it replaces. Nothing is read
 * from storage until asked: a device never paired reads no file at start.
 */
internal class ServerSession(
    folder: File,
    sealer: Sealer,
    private val http: ServerHttp,
    private val scope: CoroutineScope,
    private val consoles: () -> ServerConsoles,
    private val clock: () -> Long,
    private val linkChanged: (Link) -> Unit,
    private val catalogueChanged: (before: ServerCatalogue, after: ServerCatalogue) -> Unit,
) {
    private val stored = ServerLinkStore(folder, sealer)
    private val catalogue =
        StateFile(
            File(folder, "remote/catalogue.json"),
            ServerCatalogue(),
            ServerCatalogue.FORMAT::decode,
            ServerCatalogue.FORMAT::encode,
            { trace("server") { "catalogue unreadable: ${it.detail}" } },
        )

    /**
     * The address of the server paired or tried last, kept when it is forgotten or refuses the device: pairing again
     * types nothing. Not a secret, kept plain.
     */
    private val remembered =
        StateFile(File(folder, "remote/address"), "", { it.right() }, { it }, { trace("server") { "address unreadable: ${it.detail}" } })
    private val link = MutableStateFlow<Option<Link>>(None)
    private var polling: Option<Job> = None

    /** Counts the pairings started and stopped: one started before the last stop polls nothing. */
    private var pairings = 0
    private var refreshing: Option<Job> = None

    /** The paired server's device id, which its downloads are tied to; none when no server is paired. */
    fun device(): Option<String> = stored.get().map { it.device }

    /** The address of the server paired or tried last, empty when none was ever typed. */
    fun lastAddress(): String = remembered.get()

    /** Where the device stands now. */
    fun link(): Link = link.value.fold(::settled) { it }

    /** The paired server's catalogue as last read; empty when none is paired. */
    fun catalogue(): ServerCatalogue = if (link() is Link.Paired) catalogue.get() else ServerCatalogue()

    /** The headers a request to [url] carries: the paired server's token, for its own URLs only ([signed]). */
    fun headers(url: String): Map<String, String> = stored.get().fold({ emptyMap() }) { signed(it.address, Some(it.token), url) }

    /** RomM's icon of the console [slug] on the paired server ([Romm.icon]): none when it has none. */
    suspend fun icon(slug: String): Either<ServerFailure, Option<String>> = either {
        val server = stored.get().getOrElse { raise(ServerFailure.Unpaired) }
        val call = Romm.icon(slug).getOrElse { return@either None }
        Romm.icon(call(server, call)).bind()
    }

    /**
     * The files of [key]'s game as the paired server lists them now ([Romm.download]): those of each of its files on the
     * server when it is kept as several ([ServerCatalogue.members]), its discs side by side.
     */
    suspend fun download(key: ServerKey): Either<TransferFailure, GameDownload> =
        stored.get().fold({ TransferFailure.NetworkLost.left() }) { server ->
            either {
                val parts =
                    catalogue.get().members(key).map { id ->
                        Romm
                            .download(
                                ServerKey(key.platform, id),
                                server.address,
                                http.send(server.address, Romm.rom(id), Some(server.token)),
                            ).bind()
                    }
                GameDownload.of(key, parts.head.title, parts.flatMap { it.files }).bind()
            }
        }

    /**
     * Starts pairing the server at [typed]: checks it is a RomM that can pair, then shows its code ([Link.Waiting]) and
     * polls until it is approved, refused or expired, or [stopPairing]. RomM lists the device as [name].
     */
    suspend fun pair(typed: String, name: String, version: String): Either<PairingFailure, Link.Waiting> {
        val started = synchronized(this) { ++pairings }
        return start(typed, name, version).onRight { waiting -> poll(waiting, started) }
    }

    private suspend fun start(typed: String, name: String, version: String): Either<PairingFailure, Link.Waiting> = either {
        val (address) = reached(typed)
        remembered.set(address.toString())
        // A device paired again is a new device in RomM: its identifier is never reused.
        val reply =
            withError(PairingFailure::Server) { call(address, Romm.pairingStart(UUID.randomUUID().toString(), name, version), None) }
        Romm.pairingStarted(reply).fold(
            { failure ->
                // A RomM before 5.0 does not know the device flow's call.
                val unknown = failure is ServerFailure.Refused && failure.status in UNKNOWN_CALL
                raise(if (unknown) PairingFailure.TooOld else PairingFailure.Server(failure))
            },
        ) { Link.Waiting(address, Pairing.started(it, address.url(it.page), clock())) }
    }

    /** The RomM at [typed], as its heartbeat tells: one that answers and has an account. */
    private suspend fun Raise<PairingFailure>.reached(typed: String): Pair<ServerAddress, Heartbeat> {
        val address = withError(PairingFailure::Address) { ServerAddress.parse(typed).bind() }
        val beat = withError(PairingFailure::Server) { Romm.heartbeat(call(address, Romm.HEARTBEAT, None)).bind() }
        ensure(!beat.settingUp) { PairingFailure.SettingUp }
        return address to beat
    }

    /**
     * Asks the RomM at [typed] before pairing it, as the player's "Test" does: whether it answers and its version, and,
     * when it is the server paired, whether it still accepts the token.
     */
    suspend fun test(typed: String): Either<PairingFailure, Tested> = either {
        val (address, beat) = reached(typed)
        val accepts =
            stored.get().filter { it.address == address }.map { server ->
                val me = withError(PairingFailure::Server) { call(server, Romm.ME) }
                ensure(me.status == 200 || me.status in TOKEN_REFUSED) { PairingFailure.Server(ServerFailure.Refused(me.status)) }
                me.status == 200
            }
        Tested(address, beat.version, accepts)
    }

    /** The pairing page was left: its polls stop, and the server paired before, if any, is the one again. */
    @Synchronized
    fun stopPairing() {
        pairings++
        polling.onSome { it.cancel() }
        polling = None
        if (link() !is Link.Paired) tell(None)
    }

    /** No server any more: its token and its catalogue are deleted. */
    @Synchronized
    fun forget() {
        stopPairing()
        refreshing.onSome { it.cancel() }
        stored.forget()
        cleared()
        tell(None)
    }

    /**
     * Reads the paired server's changes since its catalogue was last read, when its token allows it: its consoles, the
     * games changed on each of Cartouche's, and the ids it still has, which tell what it deleted. One at a time; does
     * nothing with no server paired.
     */
    @Synchronized
    fun refresh() {
        val paired = link()
        if (paired !is Link.Paired || !paired.server.grants.catalogue || refreshing.isSome { it.isActive }) return
        refreshing = Some(scope.launch { refreshed(paired.server) })
    }

    private suspend fun refreshed(server: PairedServer) {
        val before = catalogue.get()
        val now = read(server, before).onLeft { trace("server") { "refresh failed: $it" } }
        val reach = now.fold({ if (it == ServerFailure.Unpaired) Reach.REFUSED else Reach.UNREACHABLE }) { Reach.ANSWERED }
        tell(Some(Link.Paired(server, reach)))
        now.onRight { if (it != before && catalogue.set(it).isRight()) catalogueChanged(before, it) }
    }

    private suspend fun read(server: PairedServer, before: ServerCatalogue): Either<ServerFailure, ServerCatalogue> = either {
        val platforms = Romm.platforms(call(server, Romm.PLATFORMS)).bind()
        val visible = Romm.identifiers(call(server, Romm.IDENTIFIERS)).bind()
        val changed =
            ServerCatalogue(
                platforms,
                before.roms,
            ).read(consoles()).flatMap { pages(server, it, before.since(it.id), visible.size) }
        before.refreshed(platforms, changed, visible).also { trace("server") { "${changed.size} changed, ${it.roms.size} games" } }
    }

    /**
     * The games of [platform] changed [after], page by page; a page with none ends them, whatever the total said, and
     * they stop at the [most] games the server has in all.
     */
    private suspend fun Raise<ServerFailure>.pages(
        server: PairedServer,
        platform: RommPlatform,
        after: Option<String>,
        most: Int,
    ): List<RommRom> {
        val roms = mutableListOf<RommRom>()
        do {
            val page = Romm.page(call(server, Romm.roms(platform.id, roms.size, after))).bind()
            roms += page.roms
        } while (page.roms.isNotEmpty() && roms.size < minOf(page.total, most))
        return roms
    }

    @Synchronized
    private fun poll(waiting: Link.Waiting, started: Int) {
        if (started != pairings) return
        // A refresh of the server paired before would show it again over the code.
        listOf(polling, refreshing).forEach { job -> job.onSome { it.cancel() } }
        tell(Some(waiting))
        polling =
            Some(
                scope.launch {
                    var pairing: Pairing = waiting.pairing
                    while (pairing is Pairing.Waiting) {
                        delay(pairing.every)
                        val answer =
                            http
                                .send(
                                    waiting.address,
                                    Romm.pairingPoll(pairing.device),
                                    None,
                                ).fold({ PollAnswer.Unknown(0) }, Romm::pollAnswer)
                        pairing = pairing.after(answer, clock())
                        when (pairing) {
                            is Pairing.Waiting -> tell(Some(Link.Waiting(waiting.address, pairing)))
                            is Pairing.Ended -> tell(Some(Link.Ended(waiting.address, pairing.why)))
                            is Pairing.Paired -> paired(PairedServer(waiting.address, pairing.token, pairing.device, pairing.grants))
                        }
                    }
                },
            )
    }

    private fun paired(server: PairedServer) {
        stored.set(server).onLeft { trace("server") { "the pairing could not be stored: $it" } }
        cleared()
        tell(Some(Link.Paired(server, Reach.ANSWERED)))
        refresh()
    }

    private fun cleared() {
        val before = catalogue.get()
        catalogue.clear()
        catalogueChanged(before, ServerCatalogue())
    }

    private fun tell(now: Option<Link>) {
        val before = link()
        val after = link.updateAndGet { now }.fold(::settled) { it }
        if (after != before) linkChanged(after)
    }

    /** The link when nothing is under way: the server stored, if any. */
    private fun settled(): Link = stored.get().fold({ Link.None }) { Link.Paired(it, Reach.ANSWERED) }

    private suspend fun Raise<ServerFailure>.call(address: ServerAddress, call: ServerCall, token: Option<Token>): ServerReply =
        http.send(address, call, token).bind()

    private suspend fun Raise<ServerFailure>.call(server: PairedServer, call: ServerCall): ServerReply =
        call(server.address, call, Some(server.token))
}

/** A server's answers to a token it no longer accepts. */
private val TOKEN_REFUSED = setOf(401, 403)

/** A server's answers to a call it does not have: a RomM older than the call. */
private val UNKNOWN_CALL = setOf(404, 405)
