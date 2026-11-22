// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.art

import app.cartouche.core.Shipped
import app.cartouche.core.library.ArtSource
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.library.LabelRegion
import app.cartouche.core.library.TitleIndex
import app.cartouche.core.library.game
import app.cartouche.core.platforms.ArtKind
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.MediaRule
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlatformTables
import app.cartouche.core.platforms.ScreenScraperSystem
import app.cartouche.core.platforms.SerialScans
import app.cartouche.core.platforms.definition
import app.cartouche.core.platforms.mediumId
import app.cartouche.core.regions.PreferredRegion
import app.cartouche.core.regions.Regions
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrNone
import arrow.core.nonEmptyListOf
import io.kotest.assertions.arrow.core.shouldBeNone
import io.kotest.assertions.arrow.core.shouldBeSome
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.ints.shouldBeGreaterThan
import io.kotest.matchers.ints.shouldBeLessThanOrEqual
import io.kotest.matchers.shouldBe
import io.kotest.property.Arb
import io.kotest.property.arbitrary.bind
import io.kotest.property.arbitrary.boolean
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.element
import io.kotest.property.arbitrary.flatMap
import io.kotest.property.arbitrary.list
import io.kotest.property.arbitrary.map
import io.kotest.property.arbitrary.pair
import io.kotest.property.arbitrary.set
import io.kotest.property.checkAll
import kotlinx.coroutines.runBlocking
import org.junit.Test
import io.kotest.matchers.maps.shouldBeEmpty as mapShouldBeEmpty

class ArtSourcesTest {
    private val index = ArtIndex.parse(extract(listOf(ExtractGame("Okage", emptySet(), listOf("USA=na.png", "Japan=jp.png")))))

    private val bySerial = SerialScans.of("https://scans.test/{serial}.jpg", PLAYSTATION_SERIAL)

    private val ps2 = ScreenScraperSystem(58)

    private val table = TextureTable.parse("# 2026-10-18\nOkage (USA)\t1234\tus jp\n", ps2)

    private val gba = cartridge("gba_cart", 1.74, crop(0.147, 0.218, 0.706, 0.628))

    /** Okage as an American release the table knows, with a serial. */
    private val okage = game("Okage").copy(regions = listOf("USA"), serials = listOf("SCUS-97129"), redumpName = Some("Okage (USA)"))

    private fun sources(
        kind: ArtKind = ArtKind.Disc,
        index: ArtIndex = this.index,
        bySerial: Option<SerialScans> = None,
        textures: TextureTable = TextureTable.EMPTY,
        boxes: BoxExtract = BoxExtract(None),
    ) = ArtSources(kind, PS2_MEDIA, index, bySerial, textures, boxes)

    /** A candidate as the tests name it: a scan's file, a texture's identity. */
    private fun names(candidates: List<Candidate>) = candidates.map { it.identity.value.substringAfterLast('/') }

    private fun texture(region: String, media: String = "t-$region") =
        Candidate.Texture(ps2, ScreenScraperGame(1), TextureMedia(media), region)

    private fun texture(number: Int, region: String) = texture(region, "t$number")

    @Test
    fun `a disc is looked for as its region's textures, its region's scans, its serials' scans, then the rest, in the sources' version`() {
        val request = sources(bySerial = bySerial, textures = table).requestFor(okage).shouldBeSome()
        request.title shouldBe "Okage"
        request.version shouldBe Some(ArtVersion("2026-09-28 2026-10-18"))
        names(request.candidates) shouldBe
            listOf("ss:58:1234:support-texture(us)", "na.png", "SCUS-97129.jpg", "ss:58:1234:support-texture(jp)", "jp.png")
    }

    @Test
    fun `a cartridge is looked for as its region's textures, then its region's scans, then the rest, a texture first when as close`() {
        val request = sources(kind = gba, textures = table).requestFor(okage).shouldBeSome()
        names(request.candidates) shouldBe listOf("ss:58:1234:support-texture(us)", "na.png", "ss:58:1234:support-texture(jp)", "jp.png")
    }

    /** Twilight Princess as LaunchBox lists it: its "Europe" disc is the American one; and as ScreenScraper's table does, by release. */
    private val zeldaExtract =
        ArtIndex.parse(extract(listOf(ExtractGame("Zelda", emptySet(), listOf("Europe=lb-eu.png", "North America=lb-na.png")))))

    private fun zeldaTable(vararg rows: String) = TextureTable.parse("# 2026-10-18\n" + rows.joinToString("") { "$it\n" }, ps2)

    private val zelda = game("Zelda").copy(regions = listOf("Europe"), redumpName = Some("Zelda (Europe)"))

    @Test
    fun `a European disc takes ScreenScraper's European texture of its release before LaunchBox's European scan of its title`() {
        val both = sources(index = zeldaExtract, textures = zeldaTable("Zelda (Europe)\t4749\teu", "Zelda (USA)\t4749\tus"))
        names(both.requestFor(zelda).shouldBeSome().candidates).first() shouldBe "ss:58:4749:support-texture(eu)"
        // Its release with no European texture: LaunchBox's European scan, before any other region's texture.
        val noEurope = sources(index = zeldaExtract, textures = zeldaTable("Zelda (Europe)\t4749\tus"))
        names(noEurope.requestFor(zelda).shouldBeSome().candidates) shouldBe
            listOf("lb-eu.png", "ss:58:4749:support-texture(us)", "lb-na.png")
        // The American release takes its own texture, then its own scan.
        val american = zelda.copy(regions = listOf("USA"), redumpName = Some("Zelda (USA)"))
        names(both.requestFor(american).shouldBeSome().candidates).take(2) shouldBe listOf("ss:58:4749:support-texture(us)", "lb-na.png")
        // A preferred Europe for a game of no region: the European texture before the European scan.
        names(both.preferring(Some(PreferredRegion.EUROPE)).requestFor(zelda.copy(regions = emptyList())).shouldBeSome().candidates)
            .take(2) shouldBe listOf("ss:58:4749:support-texture(eu)", "lb-eu.png")
    }

    /** A disc platform `ps2` and a cartridge platform `cartridge`, as their profiles name their art. */
    private val discAndCartridge: Catalog by lazy {
        val disc = """{"media": "dvd", "medium": {"default": "ps2_dvd"}, "minimumGameBytes": 1, "art": {"kind": "disc"}}"""
        val front = """{"proportion": 1.74, "label": {"left": 0.147, "top": 0.218, "width": 0.706, "height": 0.628}}"""
        val cartridge =
            """{"media": "cartridge", "medium": {"default": "gba_cart"}, "minimumGameBytes": 1,
            "art": {"kind": "cartridge_front", "fronts": {"gba_cart": $front}}}"""
        Catalog.parse(
            listOf(definition(platform = "ps2"), definition(platform = "cartridge", name = "cartridge.json")),
            DefinitionSource("profiles.json", """{"ps2": $disc, "cartridge": $cartridge}"""),
        )
    }

    private val any = { _: Candidate, _: Option<ArtVersion> -> true }

    /** [earlierFirsts] of [games] on the `ps2` disc platform of [sources], by the image's file or identity. */
    private fun earlier(sources: ArtSources, vararg games: Game, tried: (Candidate, Option<ArtVersion>) -> Boolean = any) =
        ArtSources.earlierFirsts(games.toList(), discAndCartridge, None, { sources }, tried).mapValues { names(listOf(it.value)).single() }

    @Test
    fun `a preferred country inside the game's zone comes first among its own images, one outside it changes nothing`() {
        fun first(game: Game, preferred: Option<PreferredRegion>, vararg rows: String) = names(
            sources(
                index = zeldaExtract,
                textures = zeldaTable(*rows),
            ).preferring(preferred).requestFor(game).shouldBeSome().candidates,
        ).first()
        val france = Some(PreferredRegion.FRANCE)
        first(zelda, france, "Zelda (Europe)\t4754\teu fr") shouldBe "ss:58:4754:support-texture(fr)"
        first(zelda, france, "Zelda (Europe)\t4754\teu") shouldBe "ss:58:4754:support-texture(eu)"
        first(zelda, None, "Zelda (Europe)\t4754\teu fr") shouldBe "ss:58:4754:support-texture(eu)"
        val american = zelda.copy(regions = listOf("USA"), redumpName = Some("Zelda (USA)"))
        first(american, france, "Zelda (USA)\t4754\tus fr") shouldBe "ss:58:4754:support-texture(us)"
        val german = zelda.copy(regions = listOf("Germany"), redumpName = Some("Zelda (Germany)"))
        first(german, france, "Zelda (Germany)\t4754\teu fr de") shouldBe "ss:58:4754:support-texture(de)"
        // The label chooser lists them in that order too.
        sources(index = zeldaExtract, textures = zeldaTable("Zelda (Europe)\t4754\teu fr"))
            .preferring(france)
            .variantsOf(zelda) { true }
            .first()
            .region.name shouldBe "France"
        // A French scan alone: it comes before the European scan, after the European texture.
        val french = ArtIndex.parse(extract(listOf(ExtractGame("Zelda", emptySet(), listOf("Europe=lb-eu.png", "France=lb-fr.png")))))
        names(
            sources(
                index = french,
                textures = zeldaTable("Zelda (Europe)\t4754\teu"),
            ).preferring(france).requestFor(zelda).shouldBeSome().candidates,
        ) shouldBe
            listOf("ss:58:4754:support-texture(eu)", "lb-fr.png", "lb-eu.png")
    }

    @Test
    fun `a preferred country moves an install's marks, cartridges' too, against the released order`() {
        val france = Some(PreferredRegion.FRANCE)
        val table = zeldaTable("Zelda (Europe)\t4754\teu fr")
        val onCartridge = zelda.copy(id = GameId("cartridge"), platform = PlatformId("cartridge"))
        val disc = sources(index = zeldaExtract, textures = table).preferring(france)
        val cartridge = sources(kind = gba, index = zeldaExtract, textures = table).preferring(france)
        val platforms = { platform: PlatformId -> if (platform == onCartridge.platform) cartridge else disc }
        // The released order took the European scan of the disc first, the European texture of the cartridge.
        ArtSources
            .earlierFirsts(listOf(zelda, onCartridge), discAndCartridge, france, platforms, any)
            .mapValues { names(listOf(it.value)).single() } shouldBe
            mapOf(zelda.id to "lb-eu.png", onCartridge.id to "ss:58:4754:support-texture(eu)")
        // No preference, or a country outside the game's zone: the cartridge's order is the released one, its tables never read.
        ArtSources.earlierFirsts(listOf(onCartridge), discAndCartridge, None, { error("read") }, any) shouldBe emptyMap()
        val american = onCartridge.copy(regions = listOf("USA"), redumpName = Some("Zelda (USA)"))
        ArtSources.earlierFirsts(listOf(american), discAndCartridge, france, { error("read") }, any) shouldBe emptyMap()
    }

    @Test
    fun `an install of the earlier order has only the automatic disc labels whose first image now differs, with the image it took`() {
        val disc = sources(index = zeldaExtract, textures = zeldaTable("Zelda (Europe)\t4749\teu"))
        val cartridge = sources(kind = gba, index = zeldaExtract, textures = zeldaTable("Zelda (Europe)\t4749\teu"))
        val onCartridge = zelda.copy(id = GameId("cartridge"), platform = PlatformId("cartridge"))
        val games =
            listOf(
                zelda,
                zelda.copy(id = GameId("no texture"), redumpName = None),
                onCartridge,
                zelda.copy(id = GameId("chosen"), label = LabelChoice.Region(LabelRegion("Europe"), ArtSource.LAUNCHBOX)),
                zelda.copy(id = GameId("own"), label = LabelChoice.Own),
            )
        val asked = mutableSetOf<PlatformId>()
        val platforms = { platform: PlatformId -> (if (platform == onCartridge.platform) cartridge else disc).also { asked += platform } }
        ArtSources.earlierFirsts(games, discAndCartridge, None, platforms, any).mapValues { names(listOf(it.value)).single() } shouldBe
            mapOf(zelda.id to "lb-eu.png")
        // A cartridge platform's tables are never read: its order did not change.
        asked shouldBe setOf(PlatformId("ps2"))
        // Its texture remembered missing: the scan stays first, nothing to mark.
        earlier(disc, zelda) { candidate, _ -> candidate is Candidate.Web } shouldBe emptyMap()
    }

    @Test
    fun `the earlier order differs only where a scan came first, then the scan it took is the mark`() {
        // A texture of its region, scans of other regions alone: the texture was first already.
        val otherScans =
            ArtIndex.parse(extract(listOf(ExtractGame("Zelda", emptySet(), listOf("North America=lb-na.png", "Japan=lb-jp.png")))))
        earlier(sources(index = otherScans, textures = zeldaTable("Zelda (Europe)\t4749\teu")), zelda) shouldBe emptyMap()
        // No image of its region, a texture and a scan as close: the scan came first then, the texture now.
        val american = ArtIndex.parse(extract(listOf(ExtractGame("Zelda", emptySet(), listOf("North America=lb-na.png")))))
        earlier(sources(index = american, textures = zeldaTable("Zelda (Europe)\t4749\tus")), zelda) shouldBe
            mapOf(zelda.id to "lb-na.png")
        // A serial scan before both, then and now: nothing changed.
        val serial = zelda.copy(serials = listOf("SLES-54356"))
        earlier(sources(index = american, bySerial = bySerial, textures = zeldaTable("Zelda (Europe)\t4749\tus")), serial) shouldBe
            emptyMap()
    }

    @Test
    fun `only a game identified as a release the table lists gets textures, and only on a platform whose profile names its system`() {
        names(sources(textures = table).requestFor(okage.copy(redumpName = None)).shouldBeSome().candidates) shouldBe
            listOf("na.png", "jp.png")
        names(sources(textures = table).requestFor(okage.copy(redumpName = Some("Okage (Europe)"))).shouldBeSome().candidates) shouldBe
            listOf("na.png", "jp.png")
        val tables =
            PlatformTables(
                art = Some(extract(listOf(ExtractGame("Okage", emptySet(), listOf("USA=na.png"))))),
                textures = Some("# 2026-10-18\nOkage (USA)\t1234\tus\n"),
            )
        names(ArtSources.of(catalog(system = false), PlatformId("p"), tables).requestFor(okage).shouldBeSome().candidates) shouldBe
            listOf("na.png")
        names(ArtSources.of(catalog(system = true), PlatformId("p"), tables).requestFor(okage).shouldBeSome().candidates) shouldBe
            listOf("ss:58:1234:support-texture(us)", "na.png")
    }

    @Test
    fun `a server's file known exactly gets its box's cover, back and spine at ScreenScraper, its region first, and any other none`() {
        val titles = TitleIndex.parse("Okage (USA)\tSCUS-97129\nOkage (Europe)\tSCES-50001\n")
        val faces = sources(textures = table).boxOf("Okage (USA)", titles).faces
        faces.mapValues { (_, candidates) -> names(candidates) } shouldBe
            mapOf(
                BoxFace.COVER to listOf("ss:58:1234:box-2D(us)", "ss:58:1234:box-2D(jp)"),
                BoxFace.BACK to listOf("ss:58:1234:box-2D-back(us)", "ss:58:1234:box-2D-back(jp)"),
                BoxFace.SPINE to listOf("ss:58:1234:box-2D-side(us)", "ss:58:1234:box-2D-side(jp)"),
            )
        // Known to the reference list but not to the table, or to neither.
        sources(textures = table).boxOf("Okage (Europe)", titles).faces.mapShouldBeEmpty()
        sources(textures = table).boxOf("Unknown Game (USA)", titles).faces.mapShouldBeEmpty()
    }

    @Test
    fun `a European game's box is asked first in the preferred country of its zone, though its textures name none, and in no other`() {
        val release = "Mario Kart (Europe)"
        val textures = TextureTable.parse("$release\t4754\teu jp us\n", ps2)
        val titles = TitleIndex.parse("$release\tDL-DOL-GM4P\n")

        fun box(preferred: Option<PreferredRegion>) = sources(textures = textures).preferring(preferred).boxOf(release, titles)

        fun cover(preferred: Option<PreferredRegion>) = names(box(preferred).faces.getValue(BoxFace.COVER))
        cover(Some(PreferredRegion.FRANCE)) shouldBe
            listOf("ss:58:4754:box-2D(fr)", "ss:58:4754:box-2D(eu)", "ss:58:4754:box-2D(us)", "ss:58:4754:box-2D(jp)")
        box(Some(PreferredRegion.FRANCE)).guessed shouldBe Some(PreferredRegion.FRANCE)
        cover(None).first() shouldBe "ss:58:4754:box-2D(eu)"
        cover(Some(PreferredRegion.EUROPE)).contains("ss:58:4754:box-2D(fr)") shouldBe false
        // A country outside the game's zone asks nothing more.
        cover(Some(PreferredRegion.NORTH_AMERICA)).contains("ss:58:4754:box-2D(fr)") shouldBe false
        box(Some(PreferredRegion.NORTH_AMERICA)).guessed shouldBe None
    }

    @Test
    fun `a country the textures already name is asked once and not guessed, and a release with no textures guesses none`() {
        val release = "Mario Kart (Europe)"
        val titles = TitleIndex.parse("$release\tDL-DOL-GM4P\n")
        val named = sources(textures = TextureTable.parse("$release\t4754\teu fr us\n", ps2)).preferring(Some(PreferredRegion.FRANCE))
        names(named.boxOf(release, titles).faces.getValue(BoxFace.COVER)) shouldBe
            listOf("ss:58:4754:box-2D(fr)", "ss:58:4754:box-2D(eu)", "ss:58:4754:box-2D(us)")
        named.boxOf(release, titles).guessed shouldBe None
        val bare = sources(textures = TextureTable.parse("$release\t4754\t\n", ps2)).preferring(Some(PreferredRegion.FRANCE))
        bare.boxOf(release, titles) shouldBe BoxCandidates(emptyMap(), None)
    }

    @Test
    fun `a box's every face is asked once per region of the release's textures, the file's own region first`() = runBlocking<Unit> {
        val codes = TextureTable.REGIONS.keys.toList()
        // The regions a release's name gives.
        val named = listOf("us", "eu", "jp", "fr", "de", "sp", "it", "kr", "au", "br")
        checkAll(Arb.set(Arb.element(codes), 1..6), Arb.element(named)) { textured, own ->
            val region = TextureTable.REGIONS.getValue(own)
            val release = "Okage ($region)"
            val textures = TextureTable.parse("$release\t1234\t${textured.joinToString(" ")}\n", ps2)
            val faces = sources(textures = textures).boxOf(release, TitleIndex.parse("$release\tSCUS-97129\n")).faces
            faces.keys shouldBe BoxFace.entries.toSet()
            faces.forEach { (face, candidates) ->
                candidates.map { it.identity.value }.toSet() shouldBe textured.map { "ss:58:1234:${face.media}($it)" }.toSet()
                if (own in textured) Regions.isOwn(listOf(region), candidates.head.region) shouldBe true
            }
        }
    }

    /** A box extract of Okage, its cover's, back's and spine's scans each `region=file` pairs, then [others]' lines. */
    private fun okageBoxes(cover: String, back: String = "", spine: String = "", others: String = "") =
        BoxExtract(Some("# 2026-11-23\nOkage\t\t$cover\t$back\t$spine\n$others"))

    @Test
    fun `a box's faces take LaunchBox's scans of the release's own region first, then ScreenScraper's as before, on their own too`() {
        val titles = TitleIndex.parse("Okage (USA)\tSCUS-97129\nOkage (Europe)\tSCES-50001\n")
        val boxes = okageBoxes("Japan=c-jp.jpg;North America=c-na.jpg;=c-none.jpg;Europe=c-eu.jpg", "United States=b-us.jpg")
        sources(textures = table, boxes = boxes).boxOf("Okage (USA)", titles).faces.mapValues { (_, candidates) ->
            names(candidates)
        } shouldBe
            mapOf(
                BoxFace.COVER to listOf("c-na.jpg", "ss:58:1234:box-2D(us)", "ss:58:1234:box-2D(jp)"),
                BoxFace.BACK to listOf("b-us.jpg", "ss:58:1234:box-2D-back(us)", "ss:58:1234:box-2D-back(jp)"),
                BoxFace.SPINE to listOf("ss:58:1234:box-2D-side(us)", "ss:58:1234:box-2D-side(jp)"),
            )
        // A release the table lacks has LaunchBox's faces alone: its cover, no back or spine of its region.
        sources(textures = table, boxes = boxes).boxOf("Okage (Europe)", titles) shouldBe
            BoxCandidates(
                mapOf(
                    BoxFace.COVER to
                        nonEmptyListOf(Candidate.Web(ArtUrl("https://images.launchbox-app.com/c-eu.jpg"), "Europe", ArtSource.LAUNCHBOX)),
                ),
                None,
            )
    }

    @Test
    fun `a box face takes LaunchBox's scans of its own region alone, before ScreenScraper's of that region, after no other region's`() =
        runBlocking<Unit> {
            val named = listOf("USA", "Europe", "Japan", "France", "Germany", "Korea", "Australia", "Brazil", "World", "USA, Europe")
            val preferences = listOf(None) + PreferredRegion.entries.map(::Some)
            checkAll(Arb.element(named), Arb.list(regionNames, 0..6), Arb.element(preferences)) { own, scanned, preferred ->
                val release = "Okage ($own)"
                val titles = TitleIndex.parse("$release\tSCUS-97129\n")
                val regions = titles.discNamed(release).shouldBeSome().regions
                val field = { face: String -> scanned.withIndex().joinToString(";") { (n, region) -> "$region=$face$n.jpg" } }
                val textures = TextureTable.parse("$release\t1234\tus eu jp fr\n", ps2)
                val country = preferred.filter { Regions.preferredOwn(regions, it) }
                val owned =
                    scanned.filter {
                        Regions.isOwn(regions, it) ||
                            country.isSome { country ->
                                Regions.same(it) == country.region
                            }
                    }
                val with = sources(textures = textures, boxes = okageBoxes(field("c"), field("b"), field("s"))).preferring(preferred)
                val without = sources(textures = textures).preferring(preferred).boxOf(release, titles).faces
                val isOwn = { candidate: Candidate ->
                    Regions.isOwn(regions, candidate.region) || country.isSome { Regions.same(candidate.region) == it.region }
                }
                with.boxOf(release, titles).faces.forEach { (face, candidates) ->
                    val sharp = candidates.filterIsInstance<Candidate.Web>()
                    sharp.map { it.region } shouldContainExactlyInAnyOrder owned
                    candidates.filterNot { it is Candidate.Web } shouldBe without.getOrNone(face).fold({ emptyList() }) { it.toList() }
                    // The region before the size: no other region's scan stands before an own one, and for one region
                    // LaunchBox's comes before ScreenScraper's.
                    candidates.dropWhile(isOwn).none(isOwn) shouldBe true
                    sharp.forEach { scan ->
                        candidates.takeWhile { it != scan }.none {
                            it !is Candidate.Web &&
                                Regions.same(
                                    it.region,
                                ) == Regions.same(scan.region)
                        } shouldBe
                            true
                    }
                }
            }
        }

    @Test
    fun `a country's small back goes with its cover rather than its zone's large one`() {
        val titles = TitleIndex.parse("Okage (Europe)\tSCES-50001\n")
        val textures = TextureTable.parse("Okage (Europe)\t1234\teu fr\n", ps2)
        val boxes = okageBoxes("France=c-fr.jpg", "Europe=b-eu.jpg")
        val faces =
            sources(
                textures = textures,
                boxes = boxes,
            ).preferring(Some(PreferredRegion.FRANCE)).boxOf("Okage (Europe)", titles).faces
        names(faces.getValue(BoxFace.COVER)).first() shouldBe "c-fr.jpg"
        names(faces.getValue(BoxFace.BACK)).take(2) shouldBe listOf("ss:58:1234:box-2D-back(fr)", "b-eu.jpg")
    }

    @Test
    fun `a European game's box takes LaunchBox's scan of the preferred country of its zone first, and never another country's`() {
        val titles = TitleIndex.parse("Okage (Europe)\tSCES-50001\n")
        val boxes = okageBoxes("Germany=c-de.jpg;Europe=c-eu.jpg;France=c-fr.jpg")

        fun cover(preferred: Option<PreferredRegion>) =
            names(sources(boxes = boxes).preferring(preferred).boxOf("Okage (Europe)", titles).faces.getValue(BoxFace.COVER))
        cover(Some(PreferredRegion.FRANCE)) shouldBe listOf("c-fr.jpg", "c-eu.jpg")
        cover(None) shouldBe listOf("c-eu.jpg")
        cover(Some(PreferredRegion.NORTH_AMERICA)) shouldBe listOf("c-eu.jpg")
    }

    @Test
    fun `INV-16 a box takes no LaunchBox scan for a title its extract names twice or not at all`() {
        val titles = TitleIndex.parse("Okage (USA)\tSCUS-97129\nOther (USA)\tSCUS-97130\n")
        val boxes = okageBoxes("North America=c-na.jpg", others = "Okage\t\tNorth America=c-other.jpg\t\t\n")
        listOf("Okage (USA)", "Other (USA)").forEach { release ->
            sources(
                textures = table,
                boxes = boxes,
            ).boxOf(release, titles).faces.values.flatten().filterIsInstance<Candidate.Web>().shouldBeEmpty()
        }
    }

    /** A disc platform `p` whose profile names the PS2's ScreenScraper system when [system]. */
    private fun catalog(system: Boolean): Catalog {
        val named = if (system) """, "screenScraperSystem": 58""" else ""
        val profile = """{"media": "dvd", "medium": {"default": "ps2_dvd"}, "minimumGameBytes": 1, "art": {"kind": "disc"}$named}"""
        return Catalog.parse(listOf(definition(platform = "p")), DefinitionSource("profiles.json", """{"p": $profile}"""))
    }

    @Test
    fun `INV-17 the sources' version is their dated files', the same read from their first lines alone, and none without any`() =
        runBlocking<Unit> {
            val p = PlatformId("p")
            checkAll(Arb.boolean(), Arb.boolean(), Arb.boolean(), Arb.boolean()) { withExtract, withTable, withSystem, withBoxes ->
                val extract = Some(extract(emptyList(), "2026-09-28")).filter { withExtract }
                val table = Some("# 2026-10-18\nOkage (USA)\t1234\tus\n").filter { withTable }
                val boxes = Some("# 2026-11-23\nOkage\t\tNorth America=f.jpg\t\t\n").filter { withBoxes }
                val catalog = catalog(withSystem)
                val dates =
                    listOfNotNull(
                        "2026-09-28".takeIf { withExtract },
                        "2026-10-18".takeIf { withTable && withSystem },
                        "2026-11-23".takeIf { withBoxes },
                    )
                val expected = if (dates.isEmpty()) None else Some(ArtVersion(dates.joinToString(" ")))
                ArtSources.of(catalog, p, PlatformTables(art = extract, textures = table, boxes = boxes)).version shouldBe expected
                val firstLines =
                    PlatformTables(
                        art = extract.map { it.lines().first() },
                        textures = table.map { it.lines().first() },
                        boxes = boxes.map { it.lines().first() },
                    )
                ArtSources.versionOf(catalog, p, firstLines) shouldBe expected
            }
            ArtSources.versionOf(catalog(true), PlatformId("other"), PlatformTables(art = Some("# 2026-09-28\n"))).shouldBeNone()
        }

    @Test
    fun `INV-17 only the games still wanting art in their sources' version are planned, and only their platforms' extracts read`() =
        runBlocking<Unit> {
            val newer = Some(ArtVersion("2026-10-01"))
            val okage = ExtractGame("Okage", emptySet(), listOf("USA=o.png"))
            val extracts =
                mapOf(
                    PlatformId("ps2") to extract(listOf(okage, ExtractGame("Ico", emptySet(), listOf("Japan=i.png"))), "2026-10-01"),
                    PlatformId("gc") to extract(listOf(ExtractGame("Ikaruga", emptySet(), listOf("Japan=k.png")))),
                )

            fun versionOf(platform: PlatformId) = extracts.getOrNone(platform).flatMap(ArtIndex::versionOf)

            fun sources(platform: PlatformId) = sources(index = extracts.getOrNone(platform).fold({ ArtIndex.EMPTY }, ArtIndex::parse))
            val library = listOf(game("Okage"), game("Ico"), game("Unknown"), game("Ikaruga", "gc"), game("Okage", "gba"))
            val versions = Arb.element(Some(ArtVersion("2026-09-28")), newer, None)
            checkAll(Arb.list(Arb.element(library), 0..5), Arb.list(Arb.pair(Arb.element(library), versions), 0..6)) { games, done ->
                // Stored, or known to be missing from that version of its sources.
                val wants = { id: GameId, version: Option<ArtVersion> -> done.none { (game, v) -> game.id == id && v == version } }
                val read = mutableSetOf<PlatformId>()
                val planned =
                    ArtSources
                        .requests(games, wants, { false }, ::versionOf) { platform ->
                            sources(platform).also {
                                read +=
                                    platform
                            }
                        }.requests
                // Every game's plan, as the scraper keeps it.
                planned shouldBe games.flatMap { sources(it.platform).requestFor(it).toList() }.filter { wants(it.game, it.version) }
                read shouldBe games.filter { wants(it.id, versionOf(it.platform)) }.map { it.platform }.toSet()
            }
            // Missing from the extract's previous version: looked for again in its new one.
            val missing = { id: GameId, version: Option<ArtVersion> ->
                !(id == game("Okage").id && version == Some(ArtVersion("2026-09-28")))
            }
            ArtSources.requests(listOf(game("Okage")), missing, { false }, ::versionOf, ::sources).requests.map { it.version } shouldBe
                listOf(newer)
        }

    @Test
    fun `a game whose label is provisional is planned again only while its label is automatic`() {
        val sources = sources(textures = table)
        val labels = listOf(LabelChoice.Automatic, LabelChoice.Region(LabelRegion("Japan")), LabelChoice.Own)
        val games = labels.mapIndexed { i, label -> okage.copy(id = GameId("$i"), label = label) }
        val stored = { _: GameId, _: Option<ArtVersion> -> false }
        ArtSources.requests(games, stored, { true }, { sources.version }) { sources }.requests.map { it.game } shouldBe listOf(GameId("0"))
        ArtSources.requests(games, stored, { false }, { sources.version }) { sources }.requests.shouldBeEmpty()
    }

    @Test
    fun `the automatic labels wanting art that no source can have are planned unfound, with their sources' version`() {
        val sources = sources(textures = table)
        val unknown = game("Unknown")
        val games =
            listOf(
                okage,
                unknown,
                unknown.copy(id = GameId("chosen"), label = LabelChoice.Region(LabelRegion("Japan"))),
                unknown.copy(id = GameId("own"), label = LabelChoice.Own),
                unknown.copy(id = GameId("stored")),
            )
        val wants = { id: GameId, _: Option<ArtVersion> -> id != GameId("stored") }
        val plan = ArtSources.requests(games, wants, { false }, { sources.version }) { sources }
        plan.requests.map { it.game } shouldBe listOf(okage.id)
        plan.unfound shouldBe mapOf(unknown.id to sources.version)
    }

    @Test
    fun `a game's label is cut for the medium its regions give it, in each of its requests`() {
        val kind = cartridge("snes_pal_cart", 1.41, crop(0.09, 0.06, 0.82, 0.4))
        val sources =
            ArtSources(kind, MediaRule(mediumId("snes_pal_cart"), Some(mediumId("snes_us_cart"))), index, None, TextureTable.EMPTY)
        val american = game("Okage").copy(regions = listOf("USA"))
        sources.cutOf(american) shouldBe LabelCut(kind, mediumId("snes_us_cart"))
        sources.requestFor(american).shouldBeSome().cut shouldBe sources.cutOf(american)
        sources.cutOf(game("Okage").copy(regions = listOf("Japan", "Europe"))) shouldBe LabelCut(kind, mediumId("snes_pal_cart"))
    }

    @Test
    fun `INV-16 a game is looked for in its own platform's scans only, each of its platform's kind`() = runBlocking<Unit> {
        val kinds = mapOf("ps2" to ArtKind.Disc, "gba" to gba)
        val media = mapOf("ps2" to "ps2_dvd", "gba" to "gba_cart").mapValues { mediumId(it.value) }
        var both = 0
        checkAll(extracts, extracts, artTitles, Arb.list(regionNames, 0..2)) { ps2, gba, title, regions ->
            // Every scan's file names its platform too: `gba-g3-disc-1.png`.
            val texts =
                mapOf("ps2" to ps2, "gba" to gba)
                    .map { (platform, games) ->
                        PlatformId(platform) to
                            extract(games.map { game -> game.copy(discs = game.discs.map { it.replace("=", "=$platform-") }) })
                    }.toMap()
            val asked =
                kinds.keys.map { platform ->
                    val sources =
                        ArtSources.of(
                            Shipped.catalog,
                            PlatformId(platform),
                            PlatformTables(art = texts.getOrNone(PlatformId(platform))),
                        )
                    val game = game(title, platform).copy(regions = regions)
                    val request = sources.requestFor(game)
                    request.onSome {
                        it.cut shouldBe LabelCut(kinds.getValue(platform), media.getValue(platform))
                        it.candidates.all { candidate ->
                            candidate.identity.value.substringAfterLast('/').startsWith("$platform-")
                        } shouldBe
                            true
                    }
                    sources
                        .variantsOf(
                            game,
                        ) { true }
                        .all { it.candidate.identity.value.substringAfterLast('/').startsWith("$platform-") } shouldBe
                        true
                    request
                }
            if (asked.all { it.isSome() }) both++
        }
        // A title often names a game with scans on both platforms, which never mix.
        both shouldBeGreaterThan 5
    }

    @Test
    fun `a game the extract does not know is looked for by its serials, and a game no source can have is not`() {
        val unknown = game("Unknown").copy(serials = listOf("SLPS-25358"))
        sources(bySerial = bySerial).requestFor(unknown).shouldBeSome().candidates.size shouldBe 1
        sources(bySerial = bySerial).requestFor(game("Unknown")).shouldBeNone()
        sources().requestFor(unknown).shouldBeNone()
        sources(index = ArtIndex.EMPTY).requestFor(game("Okage")).shouldBeNone()
    }

    /**
     * Which images are of a game's region, written by hand: its own regions and the zone each lies
     * in; the world only a world release's. The oracle of the order's stages, apart from the code's.
     */
    private val ownImages =
        mapOf(
            "France" to setOf("France", "Europe"),
            "Germany" to setOf("Germany", "Europe"),
            "Europe" to setOf("Europe"),
            "USA" to setOf("USA", "North America"),
            "North America" to setOf("North America", "USA"),
            "Japan" to setOf("Japan", "Asia"),
            "Korea" to setOf("Korea", "Asia"),
            "Asia" to setOf("Asia"),
            "Australia" to setOf("Australia", "Oceania"),
            "Oceania" to setOf("Oceania"),
            "Brazil" to setOf("Brazil", "South America"),
            "South America" to setOf("South America"),
            "World" to setOf("World"),
        )

    @Test
    fun `an own-region texture comes before any scan, an own-region scan before the serial scans, then the rest`() = runBlocking<Unit> {
        val gameRegions = Arb.element(ownImages.keys.toList())
        val imageRegions = Arb.element(ownImages.keys.toList() + "")
        // The images' regions lean on the game's own and their zones, so that images of its region are common.
        val images =
            Arb.list(gameRegions, 0..2).flatMap { regions ->
                val own = regions.flatMap { ownImages.getValue(it) }
                val near = if (own.isEmpty()) imageRegions else Arb.choice(imageRegions, Arb.element(own))
                Arb.bind(Arb.list(near, 0..5), Arb.list(near, 0..5)) { scans, textures ->
                    Triple(regions, scans.mapIndexed { i, region -> web("https://lb/$i.png", region) }, textures.mapIndexed(::texture))
                }
            }
        val serials = Arb.set(Arb.element("SCUS-97129", "SLPS-25358"), 0..2).map { it.map { s -> web("https://serial/$s.jpg") } }
        var staged = 0
        checkAll(images, serials) { (regions, lb, ss), serial ->
            val ordered = ArtSources.order(regions, lb, ss, serial)
            ordered shouldContainExactlyInAnyOrder lb + ss + serial

            // The stages: the textures of the game's region, its scans, the serial scans, the rest.
            fun stage(candidate: Candidate): Int = when {
                candidate in serial -> 2
                regions.none { candidate.region in ownImages.getValue(it) } -> 3
                candidate is Candidate.Texture -> 0
                else -> 1
            }
            val closest = Regions.closestTo(regions)
            ordered.zipWithNext().forEach { (before, after) ->
                stage(before) shouldBeLessThanOrEqual stage(after)
                // As close, the release's texture before the scan matched by title, whatever its stage.
                if (stage(before) == stage(after) && closest.compare(before.region, after.region) == 0) {
                    (before is Candidate.Web && after is Candidate.Texture) shouldBe false
                }
            }
            if (ordered.map(::stage).distinct().size == 4) staged++
        }
        staged shouldBeGreaterThan 12
    }

    @Test
    fun `a game's images are every image of both sources among those offered, once per region and source, as tried`() {
        fun shown(variants: List<ArtVariant>) = variants.map { "${it.region.name} · ${it.candidate.source.label}" }
        val cartridge = sources(kind = gba, textures = table)
        shown(cartridge.variantsOf(okage) { true }) shouldBe
            listOf("North America · ScreenScraper", "North America · LaunchBox", "Japan · ScreenScraper", "Japan · LaunchBox")
        // Textures left out, as while ScreenScraper is not open: the scans alone, the serial source never.
        shown(cartridge.variantsOf(okage) { it is Candidate.Web }) shouldBe listOf("North America · LaunchBox", "Japan · LaunchBox")
        val disc = sources(bySerial = bySerial, textures = table)
        shown(disc.variantsOf(okage) { true }) shouldBe
            listOf("North America · ScreenScraper", "North America · LaunchBox", "Japan · ScreenScraper", "Japan · LaunchBox")
        // Two scans of one region at one source: the first alone.
        val twice = ArtIndex.parse(extract(listOf(ExtractGame("Okage", emptySet(), listOf("USA=na.png", "USA=na2.png")))))
        names(sources(index = twice).variantsOf(okage) { true }.map { it.candidate }) shouldBe listOf("na.png")
        // A chosen label is looked for as its region's image at its source first.
        val texture = okage.copy(label = LabelChoice.Region(LabelRegion("Japan"), ArtSource.SCREENSCRAPER))
        names(disc.requestFor(texture).shouldBeSome().candidates) shouldBe
            listOf("ss:58:1234:support-texture(jp)", "ss:58:1234:support-texture(us)", "na.png", "SCUS-97129.jpg", "jp.png")
        names(disc.requestFor(okage.copy(label = LabelChoice.Region(LabelRegion("Japan")))).shouldBeSome().candidates).take(1) shouldBe
            listOf("jp.png")
    }

    @Test
    fun `either chosen source moves only its image and an unavailable choice keeps every fallback`() = runBlocking<Unit> {
        val sources = sources(bySerial = bySerial, textures = table)
        val automatic = listOf("ss:58:1234:support-texture(us)", "na.png", "SCUS-97129.jpg", "ss:58:1234:support-texture(jp)", "jp.png")
        val cases =
            listOf(
                Triple(
                    ArtSource.LAUNCHBOX,
                    "North America",
                    listOf("na.png", "ss:58:1234:support-texture(us)", "SCUS-97129.jpg", "ss:58:1234:support-texture(jp)", "jp.png"),
                ),
                Triple(ArtSource.SCREENSCRAPER, "North America", automatic),
                Triple(
                    ArtSource.LAUNCHBOX,
                    "Japan",
                    listOf("jp.png", "ss:58:1234:support-texture(us)", "na.png", "SCUS-97129.jpg", "ss:58:1234:support-texture(jp)"),
                ),
                Triple(
                    ArtSource.SCREENSCRAPER,
                    "Japan",
                    listOf("ss:58:1234:support-texture(jp)", "ss:58:1234:support-texture(us)", "na.png", "SCUS-97129.jpg", "jp.png"),
                ),
                Triple(ArtSource.LAUNCHBOX, "Atlantis", automatic),
                Triple(ArtSource.SCREENSCRAPER, "Atlantis", automatic),
            )
        cases.forEach { (source, region, expected) ->
            names(
                sources.requestFor(okage.copy(label = LabelChoice.Region(LabelRegion(region), source))).shouldBeSome().candidates,
            ) shouldBe
                expected
        }
    }

    @Test
    fun `a preferred region orders the rest only when no single region is surely the game's, case by case`() {
        val na = web("https://lb/na.png", "North America")
        val us = web("https://lb/us.png", "USA")
        val eu = web("https://lb/eu.png", "Europe")
        val jp = web("https://lb/jp.png", "Japan")
        val br = web("https://lb/br.png", "Brazil")
        val fr = web("https://lb/fr.png", "France")
        val de = web("https://lb/de.png", "Germany")

        fun order(regions: List<String>, scans: List<Candidate.Web>, preferred: PreferredRegion) =
            ArtSources.order(regions, scans, emptyList(), emptyList(), Some(preferred))
        // No region of its own: France's zone first, then the others ranked.
        order(emptyList(), listOf(na, eu, jp), PreferredRegion.FRANCE) shouldBe listOf(eu, na, jp)
        ArtSources.order(emptyList(), listOf(na, eu, jp), emptyList(), emptyList()) shouldBe listOf(na, eu, jp)
        // Two regions surely its own: its own images first, then the preferred one before a closer one.
        order(listOf("USA", "Europe"), listOf(us, eu), PreferredRegion.JAPAN) shouldBe listOf(us, eu)
        order(listOf("USA", "Europe"), listOf(us, eu, jp, br), PreferredRegion.JAPAN) shouldBe listOf(us, eu, jp, br)
        ArtSources.order(listOf("USA", "Europe"), listOf(us, eu, jp, br), emptyList(), emptyList()) shouldBe listOf(us, eu, br, jp)
        // One region surely its own: the preference changes nothing.
        order(listOf("France"), listOf(fr, de, us, jp), PreferredRegion.JAPAN) shouldBe listOf(fr, de, us, jp)
        // The world or no region before any other region, after the preferred one and its zone.
        order(emptyList(), listOf(jp, web("https://lb/any.png"), eu, fr), PreferredRegion.FRANCE) shouldBe
            listOf(fr, eu, web("https://lb/any.png"), jp)
    }

    @Test
    fun `INV-16 a chosen region stays first and an own picture is never asked, whatever the preferred region`() {
        val japan = sources(textures = table).preferring(Some(PreferredRegion.JAPAN))
        val anywhere = okage.copy(regions = emptyList())
        names(japan.requestFor(anywhere).shouldBeSome().candidates) shouldBe
            listOf("ss:58:1234:support-texture(jp)", "jp.png", "ss:58:1234:support-texture(us)", "na.png")
        names(sources(textures = table).requestFor(anywhere).shouldBeSome().candidates) shouldBe
            listOf("ss:58:1234:support-texture(us)", "na.png", "ss:58:1234:support-texture(jp)", "jp.png")
        val chosen = anywhere.copy(label = LabelChoice.Region(LabelRegion("North America"), ArtSource.LAUNCHBOX))
        names(japan.requestFor(chosen).shouldBeSome().candidates).first() shouldBe "na.png"
        japan.requestFor(anywhere.copy(label = LabelChoice.Own)).shouldBeNone()
    }

    @Test
    fun `a change of the preferred region looks up again only the automatic labels whose first image changes`() {
        val plain = sources(textures = table)
        val japan = plain.preferring(Some(PreferredRegion.JAPAN))
        val anywhere = okage.copy(id = GameId("anywhere"), regions = emptyList())
        val games =
            listOf(
                anywhere,
                okage,
                anywhere.copy(id = GameId("chosen"), label = LabelChoice.Region(LabelRegion("North America"), ArtSource.LAUNCHBOX)),
                anywhere.copy(id = GameId("own"), label = LabelChoice.Own),
            )
        val any = { _: Candidate, _: Option<ArtVersion> -> true }
        ArtSources.reordered(games, { plain }, { japan }, any) shouldBe setOf(GameId("anywhere"))
        ArtSources.reordered(games, { japan }, { japan }, any).shouldBeEmpty()
        // Japan's images first change nothing when neither is ever tried (a texture remembered missing, the scan too here).
        val notJapan = { candidate: Candidate, _: Option<ArtVersion> -> candidate.region != "Japan" }
        ArtSources.reordered(games, { plain }, { japan }, notJapan).shouldBeEmpty()
    }
}
