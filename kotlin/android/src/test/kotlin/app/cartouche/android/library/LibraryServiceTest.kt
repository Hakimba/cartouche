// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.library

import android.database.Cursor
import android.net.Uri
import app.cartouche.android.Threads
import app.cartouche.android.library.LibraryService
import app.cartouche.android.storage.AUTHORITY
import app.cartouche.android.storage.DISC_SERIAL
import app.cartouche.android.storage.FactsStore
import app.cartouche.android.storage.FakeDocuments
import app.cartouche.android.storage.Folders
import app.cartouche.android.storage.LibraryStore
import app.cartouche.android.storage.TREE
import app.cartouche.android.storage.cardTree
import app.cartouche.android.storage.discImage
import app.cartouche.android.storage.documentFile
import app.cartouche.android.storage.fileRow
import app.cartouche.android.storage.folderRow
import app.cartouche.android.storage.installDocuments
import app.cartouche.android.storage.rows
import app.cartouche.android.storage.serving
import app.cartouche.android.storage.setAside
import app.cartouche.core.files.FileFacts
import app.cartouche.core.library.Arrivals
import app.cartouche.core.library.ConsoleVariant
import app.cartouche.core.library.DataFolders
import app.cartouche.core.library.DiscGrouping
import app.cartouche.core.library.DisplayName
import app.cartouche.core.library.FolderDepth
import app.cartouche.core.library.FolderWalk
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.library.LabelRegion
import app.cartouche.core.library.Library
import app.cartouche.core.library.PlatformSetup
import app.cartouche.core.library.TitleIndex
import app.cartouche.core.library.VariantError
import app.cartouche.core.library.WalkFailure
import app.cartouche.core.library.fileNames
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.catalog
import app.cartouche.core.platforms.definition
import app.cartouche.core.platforms.playerJson
import app.cartouche.core.search.Query
import app.cartouche.core.shelves.Selection
import app.cartouche.core.uri
import app.cartouche.wire.library.LibraryFailure
import app.cartouche.wire.library.LibraryService
import app.cartouche.wire.storage.FactsStore
import app.cartouche.wire.storage.FileStamp
import app.cartouche.wire.storage.KnownFacts
import app.cartouche.wire.storage.LibraryStore
import app.cartouche.wire.storage.StorageFailure
import arrow.core.None
import arrow.core.Some
import io.kotest.assertions.arrow.core.shouldBeLeft
import io.kotest.assertions.arrow.core.shouldBeNone
import io.kotest.assertions.arrow.core.shouldBeRight
import io.kotest.assertions.arrow.core.shouldBeSome
import io.kotest.matchers.ints.shouldBeGreaterThan
import io.kotest.matchers.nulls.shouldNotBeNull
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import io.kotest.property.Arb
import io.kotest.property.arbitrary.enum
import io.kotest.property.arbitrary.list
import io.kotest.property.checkAll
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

@RunWith(RobolectricTestRunner::class)
class LibraryServiceTest {
    private val context = RuntimeEnvironment.getApplication()
    private val file = File(context.filesDir, "library.json")
    private val selectionFile = File(context.filesDir, "selection.json")
    private val arrivalsFile = File(context.filesDir, "arrivals.json")
    private val platform =
        catalog(
            definition(playerJson("test.x", pattern = ".*\\\\.iso"), platform = "test"),
            minimumGameBytes = 0,
        ).platforms.single()

    private val factsFolder = File(context.filesDir, "facts")

    /** Another folder the fake provider serves, holding the same files: their games are other games. */
    private val other = uri("content://$AUTHORITY/tree/other")

    private fun service(selection: File = selectionFile, arrivals: File = arrivalsFile) = LibraryService(
        LibraryStore(file),
        selection,
        arrivals,
        Folders(context),
        FactsStore(factsFolder),
        Dispatchers.IO.limitedParallelism(Threads.FILE_READS),
    )

    private fun LibraryService.scan() = scan(platform, TitleIndex.EMPTY, DataFolders.NONE)

    /** The title of the game shown first. */
    private fun LibraryService.shown(): String = shelves(listOf(platform.id)).shouldBeSome().let { found ->
        found.shelves[found.selected].let { it.games[it.selected].title }
    }

    /** A service whose platform folder holds the games [titles], scanned. */
    private fun scanned(vararg titles: String): LibraryService = service().also { service ->
        service.setUp(platform.id, PlatformSetup(Some(TREE))).shouldBeRight()
        installDocuments { rows(*titles.map { fileRow("root/$it.iso") }.toTypedArray()) }
        service.scan().shouldBeRight()
    }

    private fun LibraryService.reread() = reread(platform, TitleIndex.EMPTY, DataFolders.NONE)

    /** The folder now holds the games [titles]. */
    private fun holding(vararg titles: String) = installDocuments { rows(*titles.map { fileRow("root/$it.iso") }.toTypedArray()) }

    private fun LibraryService.titles(ids: Set<GameId>): Set<String> = ids.map { id -> library().game(id).shouldBeSome().title }.toSet()

    private fun LibraryService.select(title: String) = select(library().games.single { it.title == title }.id).shouldBeRight()

    @Test
    fun `INV-15 the form stores its setup and variant together, a refused variant leaving the stored library as it was`() {
        val ps2 = PlatformId("ps2")
        service().setUp(ps2, PlatformSetup(), Some("ps2_fat")).shouldBeRight()
        service().library().variantOf(ps2) shouldBe Some(ConsoleVariant.PS2_FAT)
        val before = file.readText()
        service()
            .setUp(ps2, PlatformSetup(depth = FolderDepth.SUBFOLDERS), Some("unknown"))
            .shouldBeLeft(LibraryFailure.Variant(VariantError.Unknown(ps2, "unknown")))
        file.readText() shouldBe before
    }

    @Test
    fun `INV-13 a removal that cannot be saved leaves the library and the folder access as they were`() {
        val folder = Folders(context).keepAccess(cardTree("ps2")).shouldBeRight().uri
        service().setUp(platform.id, PlatformSetup(Some(folder))).shouldBeRight()
        val files = file.parentFile.shouldNotBeNull()
        files.setWritable(false)
        try {
            assumeFalse(files.canWrite())
            service().remove(platform.id).shouldBeLeft()
        } finally {
            files.setWritable(true)
        }
        service().library().setups.keys shouldBe setOf(platform.id)
        kept() shouldBe listOf(cardTree("ps2"))
    }

    @Test
    fun `INV-15 the selected game is shown again after a restart, and after a rescan that keeps it`() {
        scanned("A", "B", "C").select("B")
        service().shown() shouldBe "B"
        scanned("A", "B", "C", "D").shown() shouldBe "B"
        scanned("A", "C", "D").shown() shouldBe "C"
    }

    @Test
    fun `a selection that could not be saved is saved at the next selection of the same game`() {
        scanned("A", "B")
        val blocked = File(context.filesDir, "blocked").apply { writeText("") }
        val selection = File(blocked, "selection.json")
        val service = service(selection)
        service.select(service.library().games.single { it.title == "B" }.id).shouldBeLeft().shouldBeInstanceOf<LibraryFailure.Storage>()
        blocked.delete()
        service.select("B")
        service(selection).shown() shouldBe "B"
    }

    @Test
    fun `INV-15 an unreadable selection file only means starting from the first game`() {
        scanned("A", "B").select("B")
        selectionFile.writeText("not a selection")
        val service = service()
        service.shown() shouldBe "A"
        service.library().games.size shouldBe 2
        service.select("B")
        service().shown() shouldBe "B"
    }

    @Test
    fun `the games counted before adding a platform are the ones its scan then finds, and counting saves nothing`() = runBlocking<Unit> {
        var counted = 0
        checkAll(
            40,
            Arb.list(fileNames, 0..12),
            Arb.list(fileNames, 0..6),
            Arb.enum<DiscGrouping>(),
            Arb.enum<FolderDepth>(),
        ) { top, inner, discs, depth ->
            file.delete()
            installDocuments { folder ->
                when (folder) {
                    "root" -> rows(folderRow("root/sub"), *top.map { fileRow("root/$it") }.toTypedArray())
                    else -> rows(*inner.map { fileRow("root/sub/$it") }.toTypedArray())
                }
            }
            val setup = PlatformSetup(Some(TREE), discs = discs, depth = depth)
            val service = service()
            val preview = service.preview(platform, setup, TitleIndex.EMPTY, DataFolders.NONE).shouldBeRight()
            service.library() shouldBe Library()
            file.exists() shouldBe false
            service.setUp(platform.id, setup).shouldBeRight()
            service.scan().shouldBeRight().second.games shouldBe preview.games
            if (preview.games > 0) counted++
        }
        counted shouldBeGreaterThan 10
    }

    @Test
    fun `INV-25 a re-read keeps the user's choices as a rescan does and marks only the games it brought, after a restart too`() {
        val service = scanned("Okage", "Ico")
        service.arrivals() shouldBe Arrivals()
        val okage = service.library().games.single { it.title == "Okage" }.id
        val japan = LabelChoice.Region(LabelRegion("Japan"))
        service.chooseLabel(okage, japan).shouldBeRight()
        holding("Okage", "Shadow", "Rez")
        val reread = service.reread().shouldBeRight()
        val library = reread.library.shouldBeSome()
        library.games.map { it.title }.toSet() shouldBe setOf("Okage", "Shadow", "Rez")
        library.game(okage).shouldBeSome().label shouldBe japan
        service.titles(reread.arrivals.unseen) shouldBe setOf("Shadow", "Rez")
        reread.arrivals.announced.keys shouldBe setOf(platform.id)
        service.titles(reread.arrivals.announced.getValue(platform.id)) shouldBe setOf("Shadow", "Rez")
        service().arrivals() shouldBe reread.arrivals
        holding("Okage", "Shadow", "Rez", "Ico")
        val restarted = service()
        restarted.titles(restarted.reread().shouldBeRight().arrivals.unseen) shouldBe setOf("Shadow", "Rez", "Ico")
        holding("Okage")
        service().reread().shouldBeRight().arrivals shouldBe Arrivals()
    }

    @Test
    fun `a rescan the user asks for marks no game, and a re-read finding what is there writes nothing`() {
        val service = scanned("Okage")
        holding("Okage", "Rez")
        service.scan().shouldBeRight()
        service.arrivals() shouldBe Arrivals()
        file.setLastModified(0L)
        val stored = file.readText()
        service.reread().shouldBeRight().library.shouldBeNone()
        file.readText() shouldBe stored
        file.lastModified() shouldBe 0L
    }

    @Test
    fun `INV-25 entering a console and leaving a game clear their own marks, after a restart too, an unreadable file meaning none`() {
        val service = scanned("Okage")
        holding("Okage", "Rez", "Ico")
        service.reread().shouldBeRight()
        val rez = service.library().games.single { it.title == "Rez" }.id
        service.leave(rez).shouldBeRight()
        service().titles(service().arrivals().unseen) shouldBe setOf("Ico")
        service().titles(service().arrivals().announced.getValue(platform.id)) shouldBe setOf("Rez", "Ico")
        service().enter(platform.id).shouldBeRight()
        service().arrivals().announced shouldBe emptyMap()
        arrivalsFile.writeText("not arrivals")
        service().arrivals() shouldBe Arrivals()
    }

    @Test
    fun `INV-25 a re-read between a form's setup and its scan marks nothing, after a restart too, and marks again once scanned`() {
        scanned("Okage", "Ico")
        service().setUp(platform.id, PlatformSetup(Some(other))).shouldBeRight()
        holding("Okage", "Ico", "Rez")
        val restarted = service()
        restarted.reread().shouldBeRight().arrivals shouldBe Arrivals()
        restarted.library().games.map { it.title }.toSet() shouldBe setOf("Okage", "Ico", "Rez")
        restarted.scan().shouldBeRight()
        holding("Okage", "Ico", "Rez", "Shadow")
        restarted.titles(restarted.reread().shouldBeRight().arrivals.unseen) shouldBe setOf("Shadow")
    }

    @Test
    fun `INV-13 a console removed, or scanned in another folder, leaves no mark that its games bring back`() {
        val service = scanned("Okage")
        holding("Okage", "Rez")
        service.reread().shouldBeRight()
        service.remove(platform.id).shouldBeRight()
        service.setUp(platform.id, PlatformSetup(Some(TREE))).shouldBeRight()
        service.scan().shouldBeRight()
        service.arrivals() shouldBe Arrivals()
        service().arrivals() shouldBe Arrivals()
        holding("Okage", "Rez", "Ico")
        service.reread().shouldBeRight()
        service.setUp(platform.id, PlatformSetup(Some(other))).shouldBeRight()
        service.scan().shouldBeRight()
        service.setUp(platform.id, PlatformSetup(Some(TREE))).shouldBeRight()
        service.scan().shouldBeRight()
        service().arrivals() shouldBe Arrivals()
    }

    @Test
    fun `a re-read whose folder only holds other files set aside keeps them without answering a library`() {
        val service = scanned("Okage")
        installDocuments { rows(fileRow("root/Okage.iso"), fileRow("root/Okage.sav")) }
        service.reread().shouldBeRight().library.shouldBeNone()
        service().library().ignoredCounts shouldBe service.library().ignoredCounts
        service().library().ignoredCounts.getValue(platform.id).isNotEmpty() shouldBe true
    }

    @Test
    fun `a re-read whose marks cannot be stored still answers the library it saved`() {
        scanned("Okage")
        holding("Okage", "Rez")
        // In a folder that is a file: never written.
        val reread = service(arrivals = File(file, "arrivals.json")).reread().shouldBeRight()
        reread.library.shouldBeSome().games.map { it.title }.toSet() shouldBe setOf("Okage", "Rez")
        service().library().games.map { it.title }.toSet() shouldBe setOf("Okage", "Rez")
    }

    @Test
    fun `INV-09 a re-read whose folder cannot be listed changes nothing, marks included`() {
        val service = scanned("Okage")
        holding("Okage", "Rez")
        val marked = service.reread().shouldBeRight().arrivals
        val library = service.library()
        installDocuments { throw IllegalStateException("storage removed") }
        service.reread().shouldBeLeft().shouldBeInstanceOf<LibraryFailure.Storage>()
        service().library() shouldBe library
        service().arrivals() shouldBe marked
    }

    @Test
    fun `INV-25 a re-read that cannot list a sub-folder keeps its games and what the user chose for them`() {
        val service = service()
        service.setUp(platform.id, PlatformSetup(Some(TREE), depth = FolderDepth.SUBFOLDERS)).shouldBeRight()

        fun holding(sub: () -> Cursor?) = installDocuments { folder ->
            if (folder == "root/s") sub() else rows(fileRow("root/Okage.iso"), folderRow("root/s"))
        }
        holding { rows(fileRow("root/s/Rez.iso")) }
        service.scan().shouldBeRight()
        val rez = service.library().games.single { it.title == "Rez" }.id
        service.rename(rez, DisplayName.of("Rez Infinite")).shouldBeRight()
        val library = service.library()
        holding { throw IllegalStateException("card removed") }
        service.reread().shouldBeRight().library.shouldBeNone()
        service().library() shouldBe library
        holding { rows(fileRow("root/s/Rez.iso")) }
        service.reread().shouldBeRight().arrivals shouldBe Arrivals()
        service().library().game(rez).shouldBeSome().shownTitle shouldBe "Rez Infinite"
        holding { throw IllegalStateException("card removed") }
        service.scan().shouldBeRight()
        installDocuments { folder ->
            if (folder ==
                "root/s"
            ) {
                throw IllegalStateException("card removed")
            } else {
                rows(fileRow("root/Okage.iso"), fileRow("root/Ico.iso"), folderRow("root/s"))
            }
        }
        service.titles(service.reread().shouldBeRight().arrivals.unseen) shouldBe setOf("Ico")
    }

    @Test
    fun `INV-09 a scan whose folder cannot be listed changes nothing, in memory or stored`() {
        val service = service()
        service.setUp(platform.id, PlatformSetup(Some(TREE))).shouldBeRight()
        installDocuments { rows(fileRow("root/a.iso"), folderRow("root/s")) }
        val (scanned, report) = service.scan().shouldBeRight()
        report.games shouldBe 1
        installDocuments { throw IllegalStateException("storage removed") }
        service.scan().shouldBeLeft() shouldBe
            LibraryFailure.Storage(StorageFailure.Unavailable("java.lang.IllegalStateException: storage removed"))
        service.library() shouldBe scanned
        service().library() shouldBe scanned
    }

    @Test
    fun `INV-09 a scan over the limit fails naming the largest folder, and changes nothing`() {
        val service = service()
        val before = service.setUp(platform.id, PlatformSetup(Some(TREE))).shouldBeRight()
        installDocuments { rows(*Array(FolderWalk.MAX_ENTRIES + 1) { fileRow("root/$it.dds") }) }
        service.scan().shouldBeLeft() shouldBe
            LibraryFailure.TooManyEntries(WalkFailure.TooManyEntries(FolderWalk.MAX_ENTRIES, None, FolderWalk.MAX_ENTRIES + 1, None))
        service.library() shouldBe before
        service().library() shouldBe before
    }

    @Test
    fun `INV-11 the library service reports an unreadable file and keeps it`() {
        file.writeText("not a library")
        val service = service()
        service.library() shouldBe Library()
        service.loadProblem.shouldBeSome()
        service.setUp(PlatformId("ps2"), PlatformSetup()).shouldBeRight()
        setAside(file).size shouldBe 1
    }

    @Test
    fun `INV-13 a removed platform leaves nothing of it, after a restart too, and gives up its folder unless another uses it`() {
        val other = PlatformId("other")
        val otherTree = cardTree("gba")
        val folders = Folders(context)
        folders.keepAccess(Uri.parse(TREE.value)).shouldBeRight()
        val otherFolder = folders.keepAccess(otherTree).shouldBeRight().uri
        service().setUp(other, PlatformSetup(Some(otherFolder))).shouldBeRight()
        val service = scanned("A", "B")
        service.select("B")
        FactsStore(factsFolder).save(platform.id, mapOf(TREE to KnownFacts(FileStamp(None, None), FileFacts.Silent))).shouldBeRight()
        service.remove(platform.id).shouldBeRight()
        File(factsFolder, "${platform.id.value}.tsv").exists() shouldBe false
        listOf(service, service()).forEach { again ->
            again.library() shouldBe Library(setups = mapOf(other to PlatformSetup(Some(otherFolder))), awaitingScan = setOf(other))
            again.selection() shouldBe Selection()
        }
        kept() shouldBe listOf(otherTree)
        service.setUp(platform.id, PlatformSetup(Some(otherFolder))).shouldBeRight()
        service.remove(other).shouldBeRight()
        kept() shouldBe listOf(otherTree)
        service.remove(platform.id).shouldBeRight()
        kept() shouldBe emptyList()
    }

    private fun kept() = context.contentResolver.persistedUriPermissions.map { it.uri }

    @Test
    fun `INV-13 while the library cannot be read, no folder access is given up and no art is known to go`() {
        scanned("A").gamesWithArt().shouldBeSome().size shouldBe 1
        Folders(context).keepAccess(cardTree("gba")).shouldBeRight()
        file.writeText("not a library")
        val service = service()
        service.gamesWithArt().shouldBeNone()
        service.setUp(platform.id, PlatformSetup(Some(TREE))).shouldBeRight()
        kept() shouldBe listOf(cardTree("gba"))
    }

    @Test
    fun `INV-15 a label chosen is there after a restart, and choosing one for a game the library does not have fails`() {
        val service = scanned("Okage", "Ico")
        val okage = service.library().games.single { it.title == "Okage" }.id
        val japan = LabelChoice.Region(LabelRegion("Japan"))
        service.chooseLabel(okage, japan).shouldBeRight()
        service().library().game(okage).shouldBeSome().label shouldBe japan
        service().library().games.single { it.title == "Ico" }.label shouldBe LabelChoice.Automatic
        val missing = GameId("test/none")
        service.chooseLabel(missing, japan).shouldBeLeft(LibraryFailure.UnknownGame(missing))
    }

    @Test
    fun `the search follows the library kept, a game renamed found under its new name, in the order of its shelf`() {
        val service = scanned("Okage", "Ico", "The Bouncer")

        fun LibraryService.found(typed: String) =
            finders.of(platform.id).shouldBeSome().search(Query.of(typed).shouldBeSome()).games.map { at ->
                shelves(listOf(platform.id)).shouldBeSome().shelves.single().games[at].shownTitle
            }
        service.found("o") shouldBe listOf("Okage")
        service.rename(service.library().games.single { it.title == "Ico" }.id, DisplayName.of("Ico Odyssey")).shouldBeRight()
        service.found("o") shouldBe listOf("Ico Odyssey", "Okage")
        service.found("bou") shouldBe listOf("The Bouncer")
        service().apply { library() }.found("o") shouldBe listOf("Ico Odyssey", "Okage")
    }

    @Test
    fun `INV-15 a name given is there after a restart, a blank one gives the title back, an unknown game is not renamed`() {
        val service = scanned("Okage", "Ico")
        val okage = service.library().games.single { it.title == "Okage" }.id
        service.rename(okage, DisplayName.of("Okage: Shadow King")).shouldBeRight().shownTitle shouldBe "Okage: Shadow King"
        service().library().game(okage).shouldBeSome().shownTitle shouldBe "Okage: Shadow King"
        service().library().game(okage).shouldBeSome().title shouldBe "Okage"
        service.rename(okage, DisplayName.of("  ")).shouldBeRight()
        service().library().game(okage).shouldBeSome().shownTitle shouldBe "Okage"
        service.rename(okage, DisplayName.of("Okage")).shouldBeRight().displayName shouldBe None
        val missing = GameId("test/none")
        service.rename(missing, DisplayName.of("X")).shouldBeLeft(LibraryFailure.UnknownGame(missing))
    }

    @Test
    fun `INV-15 the consoles' order is there after a restart, and a console removed leaves it, an unknown one refused`() {
        val service = scanned("Okage")
        val other = PlatformId("gba")
        service.setUp(other, PlatformSetup(Some(TREE))).shouldBeRight()
        service.orderConsoles(listOf(other, platform.id)).shouldBeRight()
        service().library().consoleOrder shouldBe listOf(other, platform.id)
        val unknown = PlatformId("nes")
        service.orderConsoles(listOf(platform.id, unknown)).shouldBeLeft(LibraryFailure.UnknownPlatform(unknown))
        service().library().consoleOrder shouldBe listOf(other, platform.id)
        service.remove(other).shouldBeRight()
        service().library().consoleOrder shouldBe listOf(platform.id)
    }

    private val ps2 = catalog(definition(playerJson("test.x", pattern = ".*\\\\.(chd|iso)")), minimumGameBytes = 0).platforms.single()

    private val bujingai = TitleIndex.parse("Bujingai - The Forsaken City (Europe)\tSLES-52495")

    /**
     * A service whose PS2 folder holds [files] (by document id), each listed with its size, or the
     * one [size] gives, and as last changed at [modified].
     */
    private fun ps2Folder(
        files: Map<String, ByteArray>,
        size: (String) -> Long = { files.getValue(it).size.toLong() },
        modified: (String) -> Long = { 0L },
    ): Pair<LibraryService, FakeDocuments> {
        val service = service().apply { setUp(ps2.id, PlatformSetup(Some(TREE))).shouldBeRight() }
        val provider =
            installDocuments { rows(*files.keys.map { fileRow(it, size(it), modified(it)) }.toTypedArray()) }
                .serving(files.mapValues { (id, bytes) -> documentFile(id, bytes) })
        return service to provider
    }

    private fun LibraryService.scanPs2() = scan(ps2, bujingai, DataFolders.NONE).shouldBeRight()

    private fun LibraryService.identified(): Int = library().games.count { it.identified }

    @Test
    fun `INV-10 a game whose file is named otherwise is identified by the serial its disc holds`() {
        val (service, _) = ps2Folder(mapOf("root/Mystery Game 1.chd" to discImage("cd-cdlz.chd"), "root/Other.iso" to ByteArray(4096)))
        service.scanPs2()
        val (identified, unknown) = service.library().games.partition { it.identified }
        identified.map { it.serials } shouldBe listOf(listOf("SLES-52495"))
        unknown.map { it.title } shouldBe listOf("Other")
    }

    @Test
    fun `a file unchanged since the last scan is not read again, one whose size or date changed or that could not be opened is`() {
        var date = 0L
        var size = 0L
        val files = mapOf("root/a.chd" to discImage("cd-cdlz.chd"), "root/b.iso" to discImage("disc.iso"))
        val (service, provider) =
            ps2Folder(
                files,
                size = { files.getValue(it).size + if (it == "root/b.iso") size else 0L },
                modified = { if (it == "root/b.iso") date else 0L },
            )
        service.scanPs2()
        provider.opened.size shouldBe 2
        service().scanPs2()
        provider.opened.size shouldBe 2
        date = 1L
        service.scanPs2()
        provider.opened.size shouldBe 3
        size = 1L
        service.scanPs2()
        provider.opened.size shouldBe 4
        val serving = provider.open
        provider.open = { id, _ -> throw FileNotFoundException(id) }
        date = 2L
        service.scanPs2()
        service.identified() shouldBe 1
        provider.open = serving
        service.scanPs2()
        provider.opened.size shouldBe 6
        service.identified() shouldBe 2
        service.scanPs2()
        provider.opened.size shouldBe 6
    }

    @Test
    fun `a scan reads its files a few at once, each telling what it holds, each read once`() {
        val files =
            (1..12).associate { n ->
                val disc = n % 3 == 0
                if (disc) "root/Disc $n.chd" to discImage("cd-cdlz.chd") else "root/Blank $n.iso" to ByteArray(4096)
            }
        val (service, provider) = ps2Folder(files)
        // The first files opened wait until as many are open as read at once: read one after the other, they never are.
        val together = CountDownLatch(Threads.FILE_READS)
        val alone = AtomicBoolean(false)
        val serve = provider.open
        provider.open = { id, mode ->
            together.countDown()
            if (!together.await(5, TimeUnit.SECONDS)) alone.set(true)
            serve(id, mode)
        }
        service.scanPs2()
        alone.get() shouldBe false
        provider.opened.size shouldBe files.size
        val told = FactsStore(factsFolder).load(ps2.id).mapValues { it.value.facts }
        told.size shouldBe files.size
        told.forEach { (uri, facts) -> facts shouldBe if (uri.value.endsWith(".chd")) FileFacts.Serial(DISC_SERIAL) else FileFacts.Silent }
    }

    @Test
    fun `a count reads no game file and keeps nothing, its files known by what they told at the last scan`() {
        val (service, provider) = ps2Folder(mapOf("root/Mystery Game 1.chd" to discImage("cd-cdlz.chd")))

        fun preview() = service.preview(ps2, PlatformSetup(Some(TREE)), bujingai, DataFolders.NONE).shouldBeRight().identified
        preview() shouldBe 0
        provider.opened shouldBe emptyList()
        FactsStore(factsFolder).load(ps2.id) shouldBe emptyMap()
        service.scanPs2()
        preview() shouldBe 1
        provider.opened.size shouldBe 1
    }

    @Test
    fun `INV-03 a scan opens game files read-only, closes each, and leaves their bytes and date as they were`() {
        val files = mapOf("root/a.chd" to discImage("cd-cdlz.chd"), "root/b.iso" to discImage("disc.iso"), "root/c.iso" to ByteArray(4096))
        val (service, provider) = ps2Folder(files)
        val stored = files.mapValues { (id, _) -> File(context.cacheDir, "documents/$id").apply { setLastModified(1_000_000_000L) } }
        service.scanPs2()
        provider.opened shouldBe listOf("r", "r", "r")
        provider.descriptors.map { it.fileDescriptor.valid() } shouldBe listOf(false, false, false)
        stored.forEach { (id, file) ->
            file.readBytes() shouldBe files.getValue(id)
            file.lastModified() shouldBe 1_000_000_000L
        }
    }
}
