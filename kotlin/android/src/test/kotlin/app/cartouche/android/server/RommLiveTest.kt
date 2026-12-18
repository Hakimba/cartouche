// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import app.cartouche.android.DebugOptions
import app.cartouche.android.Reference
import app.cartouche.android.SERVER_ART_SIGNAL
import app.cartouche.android.ServerRecord
import app.cartouche.android.ShippedApp
import app.cartouche.android.TableFiles
import app.cartouche.android.Threads
import app.cartouche.android.art.ArtService
import app.cartouche.android.art.ArtStore
import app.cartouche.android.art.Textures
import app.cartouche.android.art.artFetch
import app.cartouche.android.art.screenScraperFetch
import app.cartouche.core.art.BoxFace
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.server.DemoTransfer
import app.cartouche.core.server.Grants
import app.cartouche.core.server.OnDevice
import app.cartouche.core.server.Romm
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.ServerCatalogue
import app.cartouche.core.server.ServerConsoles
import app.cartouche.core.server.ServerShelf
import app.cartouche.core.server.Token
import app.cartouche.core.server.key
import app.cartouche.wire.sent
import arrow.core.None
import arrow.core.Some
import arrow.core.flatMap
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.toOption
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Run by hand, never in CI: the plugin's own code paths against a RomM server.
 * - `-Promm.live=romm.json` (`server`, `token`, `device_id`, `scopes`, a token already paired): reads the server's
 *   catalogue and each game's files, read-only, prints the snapshot the shelf is made from, and writes it as the desktop serves a shelf
 *   (`build/romm-live/views.json`, `CARTOUCHE_BOX_SAMPLES=kotlin/android/build/romm-live`). The token is never printed.
 * - `-Promm.standin=URL`: pairs with a stand-in playing RomM's answers, as a real pairing goes, without asking anyone.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class RommLiveTest {
    @get:Rule val temporary = TemporaryFolder()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val consoles = ServerConsoles.of(ShippedApp.catalog)

    private fun session(catalogues: CompletableDeferred<ServerCatalogue>, links: (Link) -> Unit = {}) = ServerSession(
        temporary.root,
        sealer,
        JavaServerHttp("Cartouche"),
        scope,
        { consoles },
        System::currentTimeMillis,
        links,
    ) { _, after ->
        if (after.roms.isNotEmpty()) catalogues.complete(after)
    }

    private val sealer = MemorySealer()

    @Test
    fun `a real server's catalogue, read through the plugin`() = runBlocking<Unit> {
        val path = System.getProperty("cartouche.romm.live").orEmpty()
        assumeTrue("Run with -Promm.live=romm.json", path.isNotEmpty())
        val keys = Json.parseToJsonElement(File(path).readText()).jsonObject
        val address = ServerAddress.parse(keys.getValue("server").jsonPrimitive.content).shouldBeRight()
        val http = JavaServerHttp("Cartouche")
        println("heartbeat: ${http.send(address, Romm.HEARTBEAT, None).flatMap(Romm::heartbeat)}")
        ServerLinkStore(temporary.root, sealer)
            .set(
                PairedServer(
                    address,
                    Token(keys.getValue("token").jsonPrimitive.content),
                    keys.getValue("device_id").jsonPrimitive.content,
                    Grants(keys.getValue("scopes").jsonArray.map { it.jsonPrimitive.content }.toSet()),
                ),
            ).shouldBeRight()
        val read = CompletableDeferred<ServerCatalogue>()
        val session = session(read)
        session.refresh()
        val catalogue = withTimeout(READ_MS) { read.await() }
        catalogue.platforms.filter { it.games > 0 }.forEach {
            println(
                "console ${it.slug} (${it.name}): ${it.games} games, ${consoles.of(it)}",
            )
        }
        catalogue.roms.forEach { println("game ${it.id}: ${it.fileName}, ${it.sizeBytes} bytes, changed ${it.changed}") }
        val shelf = catalogue.shelf(consoles)
        shelf.games.forEach { println("shelf ${it.platform.value}: ${it.title} ${it.regions}") }
        val downloads =
            catalogue.downloads(
                consoles,
                OnDevice(ShippedApp.catalog, setOf(PlatformId("gc")), ShippedApp.coming, emptyList()),
                emptyMap(),
            )
        val out = File(checkNotNull(System.getProperty("cartouche.build")), "romm-live").apply { mkdirs() }
        val boxed = printed(catalogue, shelf, File(out, "boxes"))
        boxed.games.forEach { println("box ${it.title}: cover ${it.cover}, back ${it.back}, spine ${it.spine}") }
        File(out, "views.json").writeText(ServerRecord.of(boxed, DemoTransfer(downloads)).toString())
        println("${shelf.games.size} games on the shelf; written to ${File(out, "views.json")}; link ${session.link()::class.simpleName}")
        // What a download of each would bring, listed with GET only: no byte of a game is asked for.
        shelf.games.forEach { game ->
            val download = session.download(game.key).shouldBeRight()
            download.files.forEach {
                println("download ${game.key.id} \"${download.title}\": ${it.name.value}, ${it.size} bytes, md5 ${it.md5.isSome()}")
            }
            session.headers(download.files.first().url).keys shouldBe setOf("Authorization")
        }
        session.link().shouldBeInstanceOf<Link.Paired>()
        scope.cancel()
    }

    /**
     * [shelf]'s boxes printed as the plugin prints them as they come near on the shelf ([ArtService.printBoxes]): the
     * app's tables, ScreenScraper with the build's key, the faces kept in [folder].
     */
    private suspend fun printed(catalogue: ServerCatalogue, shelf: ServerShelf, folder: File): ServerShelf {
        val app = File(checkNotNull(System.getProperty("cartouche.app")))
        val reference =
            Reference(
                ShippedApp.catalog,
                files =
                    TableFiles { table, platform ->
                        Some(File(app, table.path(platform))).filter(File::exists).map(File::inputStream)
                    },
            )
        val debug = DebugOptions(emptyList())
        val screenScraper = screenScraperFetch(debug, File(temporary.root, "screenscraper.json"))
        val found = ConcurrentHashMap<Long, Map<BoxFace, String>>()
        // Its own scope: the session's keeps running.
        val printing = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val art =
            ArtService(
                Threads(printing, Dispatchers.IO, Dispatchers.IO.limitedParallelism(1), Dispatchers.IO, Dispatchers.IO, Dispatchers.IO),
                ArtStore(File(temporary.root, "art")),
                { error("no library is read") },
                { reference },
                { None },
                artFetch(debug, screenScraper),
                screenScraper.getOrElse { Textures.NONE },
                { error("no network is watched") },
                ArtStore(folder, BOX_FACES),
            ) { signal, payload ->
                if (signal == SERVER_ART_SIGNAL) {
                    val game = Json.parseToJsonElement(payload).jsonObject
                    found[game.getValue("id").jsonPrimitive.long] =
                        BoxFace.entries
                            .flatMap { face -> game[FACES.getValue(face)].toOption().map { face to it.jsonPrimitive.content }.toList() }
                            .toMap()
                }
            }
        val stems = catalogue.stems(consoles, shelf.games.map { it.key }.toSet())
        art.printBoxes(shelf.games.flatMap { game -> stems.getOrNone(game.key).map { game to it }.toList() }).join()
        printing.coroutineContext.job.children.forEach { it.join() }
        printing.cancel()
        return ServerShelf(shelf.games.map { game -> game.printed(found.getOrElse(game.id) { emptyMap() }) })
    }

    @Test
    fun `a pairing with a stand-in, as a real one goes`() = runBlocking<Unit> {
        val url = System.getProperty("cartouche.romm.standin").orEmpty()
        assumeTrue("Run with -Promm.standin=URL", url.isNotEmpty())
        val read = CompletableDeferred<ServerCatalogue>()
        val session = session(read) { println("link: ${it.sent()}") }
        println("started: ${session.pair(url, "Cartouche (stand-in)", "test").map { it.sent() }.getOrElse { "$it" }}")
        withTimeout(READ_MS) { read.await() }
        println("then: ${session.link().sent()} with ${session.catalogue().shelf(consoles).games.size} games")
        session.link().shouldBeInstanceOf<Link.Paired>()
        scope.cancel()
    }

    private fun Link.sent(): String = when (this) {
        Link.None -> "none"
        is Link.Waiting -> "waiting: code ${pairing.user} at ${pairing.page}, every ${pairing.every}"
        is Link.Ended -> "ended: $why"
        is Link.Paired -> "paired with ${server.address} ($reach), granted ${server.grants.scopes.sorted()}"
    }

    private companion object {
        const val READ_MS = 120_000L
        const val BOX_FACES = 300
        val FACES = mapOf(BoxFace.COVER to "cover", BoxFace.BACK to "back", BoxFace.SPINE to "spine")
    }
}
