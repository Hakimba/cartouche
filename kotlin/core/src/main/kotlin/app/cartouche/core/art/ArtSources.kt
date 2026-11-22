// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.art

import app.cartouche.core.library.ArtSource
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameId
import app.cartouche.core.library.LabelChoice
import app.cartouche.core.library.LabelRegion
import app.cartouche.core.library.TitleIndex
import app.cartouche.core.platforms.ArtKind
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.MediaRule
import app.cartouche.core.platforms.MediumId
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.PlatformProfile
import app.cartouche.core.platforms.PlatformTables
import app.cartouche.core.platforms.ScreenScraperSystem
import app.cartouche.core.platforms.SerialScans
import app.cartouche.core.regions.PreferredRegion
import app.cartouche.core.regions.Regions
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.toNonEmptyListOrNone

/**
 * Where one platform's images are looked for: its LaunchBox extract by title, ScreenScraper's
 * texture table by reference name, and its [bySerial] source; each image shows a medium of its
 * [kind], read for a game of the medium its [media] give it (see [cutOf]), and they are tried in
 * the order of [order], for a user who prefers [preferred]'s images. A box's faces are looked for in
 * its LaunchBox [boxes] extract and the texture table ([boxOf]).
 */
public class ArtSources(
    private val kind: ArtKind,
    private val media: MediaRule,
    private val index: ArtIndex,
    private val bySerial: Option<SerialScans>,
    private val textures: TextureTable,
    private val boxes: BoxExtract = BoxExtract(None),
    private val preferred: Option<PreferredRegion> = None,
) {
    /** The sources' version, which each request carries: the extracts' and the table's dates. */
    public val version: Option<ArtVersion> get() = ArtVersion.of(index.version, textures.version, boxes.version)

    /** How many games the extract knows. */
    public val size: Int get() = index.size

    /** How many releases the texture table knows. */
    public val releases: Int get() = textures.size

    /**
     * Where to look for [game]'s image: the image of the region its label shows, if the user chose
     * one the sources have, then every image the sources have in the order of [order]; none when no
     * source can have one, or when its label is a picture of the user's own, which no image ever
     * replaces.
     */
    public fun requestFor(game: Game): Option<ArtRequest> = if (game.label == LabelChoice.Own) {
        None
    } else {
        (chosen(game) + ordered(game, serialScans(game)))
            .distinct()
            .toNonEmptyListOrNone()
            .map { ArtRequest(game.id, game.title, it, version, cutOf(game)) }
    }

    /**
     * Where to look for each face of the box of the game a file named [stem] holds, its name all that is known of it
     * ([TitleIndex.discNamed]): the scans of the release's own regions, closest first, the preferred country's first
     * for a game of its zone, and for one region LaunchBox's, much larger, before ScreenScraper's; then ScreenScraper's
     * of the other regions as its label's textures would be tried ([order]). The region comes before the size: a box
     * whose faces are of two countries is no one's box, so a country's small back goes with its cover rather than
     * another's large one. LaunchBox's scan of another region than the release's is never taken. A face no source can
     * have is left out: none for a game not known exactly.
     */
    public fun boxOf(stem: String, titles: TitleIndex): BoxCandidates =
        titles.discNamed(stem).fold({ BoxCandidates(emptyMap(), None) }) { exact ->
            val country = countryOf(exact.regions, preferred)
            val guessed = textures.guessed(exact.disc.text, country)
            val faces =
                BoxFace.entries
                    .flatMap { face ->
                        val own = owned(exact.regions, country)
                        val sharp = boxes.index.scansOf(exact.title.displayTitle, exact.regions, face.ordinal).filter(own)
                        val plain =
                            order(exact.regions, emptyList(), textures.boxOf(exact.disc.text, face, guessed), emptyList(), preferred)
                        // The sort keeps LaunchBox's scan before ScreenScraper's of the same region.
                        ((sharp + plain.filter(own)).sortedWith(closest(exact.regions, country)) + plain.filterNot(own))
                            .toNonEmptyListOrNone()
                            .map { face to it }
                            .toList()
                    }.toMap()
            BoxCandidates(faces, guessed)
        }

    /** The same sources, for a user who prefers [region]'s images: nothing is indexed again. */
    public fun preferring(region: Option<PreferredRegion>): ArtSources = ArtSources(kind, media, index, bySerial, textures, boxes, region)

    /** How [game]'s label is cut from a scan. */
    public fun cutOf(game: Game): LabelCut = LabelCut(kind, media.of(game.regions), game.shell)

    /**
     * The images the extract and the table have for [game] among those [offered] (the others left
     * out, as textures while ScreenScraper is not open, or a texture it answered it has none of):
     * every image of both sources, the first of [order] for each region (whichever name a source
     * gives it: `USA` and `North America` are one) and source, in that order.
     */
    public fun variantsOf(game: Game, offered: (Candidate) -> Boolean): List<ArtVariant> = ordered(game, emptyList())
        .filter(offered)
        .map { ArtVariant(LabelRegion(Regions.same(it.region)), it) }
        .distinctBy { it.region to it.candidate.source }

    private fun ordered(game: Game, serial: List<Candidate.Web>): List<Candidate> =
        order(game.regions, index.scansOf(game.title, game.regions), texturesOf(game), serial, preferred)

    private fun texturesOf(game: Game): List<Candidate.Texture> = game.redumpName.fold({ emptyList() }, textures::texturesOf)

    /** [game]'s first image [tried] (not a texture remembered missing in this version), if any. */
    private fun first(game: Game, tried: (Candidate, Option<ArtVersion>) -> Boolean): Option<Candidate> =
        requestFor(game).flatMap { request -> request.candidates.firstOrNone { tried(it, request.version) } }

    /**
     * The image the released order before [ORDER_TEXTURES_FIRST] tried first for [game], when it is not the one tried first
     * now: a disc's scans came before its textures at each stage then, and a preferred country was never the game's own.
     */
    private fun earlierFirst(game: Game, tried: (Candidate, Option<ArtVersion>) -> Boolean): Option<Candidate> {
        val scans = index.scansOf(game.title, game.regions)
        val (first, second) =
            when (kind) {
                ArtKind.Disc -> scans to texturesOf(game)
                is ArtKind.CartridgeFront -> texturesOf(game) to scans
            }
        return ranked(game.regions, first, second, serialScans(game), preferred, None)
            .firstOrNone { tried(it, version) }
            .filter { Some(it) != first(game, tried) }
    }

    private fun serialScans(game: Game): List<Candidate.Web> = bySerial.fold({ emptyList() }) { it.scansOf(game.serials) }

    private fun chosen(game: Game): List<Candidate> = when (val label = game.label) {
        LabelChoice.Automatic, LabelChoice.Own -> emptyList()
        is LabelChoice.Region ->
            variantsOf(game) { true }.filter { it.region == label.region && it.candidate.source == label.source }.map { it.candidate }
    }

    public companion object {
        /** A platform whose profile names no kind of scan: none of its games is looked for, no image of it offered. */
        public val NONE: ArtSources = ArtSources(ArtKind.Disc, MediaRule(MediumId.NONE), ArtIndex.EMPTY, None, TextureTable.EMPTY)

        /**
         * [platform]'s sources: its profile's in [catalog], its extract and its texture table those of [tables], the
         * table read only when the profile names the platform's ScreenScraper system.
         */
        public fun of(catalog: Catalog, platform: PlatformId, tables: PlatformTables): ArtSources = catalog
            .platform(platform)
            .flatMap { found ->
                found.profile.art.map { kind ->
                    ArtSources(
                        kind,
                        found.profile.medium,
                        tables.art.fold({ ArtIndex.EMPTY }, ArtIndex::parse),
                        found.profile.scansBySerial,
                        tableOf(found.profile, tables).fold({ TextureTable.EMPTY }) { (text, system) -> TextureTable.parse(text, system) },
                        BoxExtract(tables.boxes),
                    )
                }
            }.getOrElse { NONE }

        /**
         * The version [of] gives [platform]'s sources, read from the first lines of [tables] alone: no extract or table
         * is indexed, and their first lines are enough.
         */
        public fun versionOf(catalog: Catalog, platform: PlatformId, tables: PlatformTables): Option<ArtVersion> =
            catalog.platform(platform).flatMap { found ->
                found.profile.art.flatMap {
                    ArtVersion.of(
                        tables.art.flatMap(ArtIndex::versionOf),
                        tableOf(found.profile, tables).flatMap { (text, _) -> ArtIndex.versionOf(text) },
                        tables.boxes.flatMap(ArtIndex::versionOf),
                    )
                }
            }

        private fun tableOf(profile: PlatformProfile, tables: PlatformTables): Option<Pair<String, ScreenScraperSystem>> =
            profile.screenScraperSystem.flatMap { system -> tables.textures.map { it to system } }

        /**
         * The order a game of [regions] tries its images in. An image is of the game's
         * region when its region is one of the game's or the zone holding one of them
         * ([Regions.isOwn]: a French game's are France's and Europe's, not Germany's; a world
         * release's the world's). ScreenScraper's [textures] of its region come first, each closest
         * first (France before Europe), then LaunchBox's [scans] of its region, then its [bySerial]
         * scans, then every other image closest first ([Regions.closestTo]), a texture before a scan
         * when equally close: a texture is the release's own image, while a scan is matched by title,
         * under the region its extract states. A game of no region has no image of its region: its
         * serial scans, then the ranked list. A [preferred] country inside a zone that is one of the
         * game's regions ([Regions.preferredOwn]: France for a game of Europe) makes its images the
         * game's own, first among them in each source (the French label before the European one).
         * With a [preferred] region, when the images hold no or several regions surely the game's
         * ([Regions.rank] 0 or 1), the rest comes by [Regions.preferredFirst] before it is ranked.
         */
        public fun order(
            regions: List<String>,
            scans: List<Candidate.Web>,
            textures: List<Candidate.Texture>,
            bySerial: List<Candidate.Web>,
            preferred: Option<PreferredRegion> = None,
        ): List<Candidate> = ranked(regions, textures, scans, bySerial, preferred, countryOf(regions, preferred))

        /** [preferred], when it is a country of a zone that is one of [regions] ([Regions.preferredOwn]). */
        private fun countryOf(regions: List<String>, preferred: Option<PreferredRegion>): Option<PreferredRegion> =
            preferred.filter { Regions.preferredOwn(regions, it) }

        private fun ofCountry(country: Option<PreferredRegion>): (Candidate) -> Boolean =
            { candidate -> country.isSome { Regions.same(candidate.region) == it.region } }

        /** Whether an image is of a game of [regions]' own region ([Regions.isOwn]), or of [country]. */
        private fun owned(regions: List<String>, country: Option<PreferredRegion>): (Candidate) -> Boolean {
            val ofCountry = ofCountry(country)
            return { candidate -> ofCountry(candidate) || Regions.isOwn(regions, candidate.region) }
        }

        /** [country]'s images first, then the closest to [regions] ([Regions.closestTo]). */
        private fun closest(regions: List<String>, country: Option<PreferredRegion>): Comparator<Candidate> {
            val ofCountry = ofCountry(country)
            return compareBy<Candidate> { !ofCountry(it) }.then(compareBy<Candidate, String>(Regions.closestTo(regions)) { it.region })
        }

        /** [order], [first]'s images before [second]'s at each stage, [country]'s images the game's own and first among them. */
        private fun ranked(
            regions: List<String>,
            first: List<Candidate>,
            second: List<Candidate>,
            bySerial: List<Candidate.Web>,
            preferred: Option<PreferredRegion>,
            country: Option<PreferredRegion>,
        ): List<Candidate> {
            val own = owned(regions, country)
            val closest = closest(regions, country)
            val certain = (first + second).filter { Regions.rank(regions, it.region) <= 1 }.map { Regions.same(it.region) }.toSet()
            val rest =
                preferred.filter { certain.size != 1 }.fold({ closest }) { region ->
                    compareBy<Candidate> { Regions.preferredFirst(region, it.region) }.then(closest)
                }
            return first.filter(own).sortedWith(closest) + second.filter(own).sortedWith(closest) + bySerial +
                (first + second).filterNot(own).sortedWith(rest)
        }

        /**
         * The number of the image order of the disc-region fix, where ScreenScraper's textures come first for a disc as
         * for a cartridge and a preferred country inside the game's zone is its own ([order]); an install of before it
         * took a disc's scans of its region before its textures of it, never a preferred country first, and its labels
         * are marked once ([earlierFirsts]).
         */
        public const val ORDER_TEXTURES_FIRST: Int = 2

        /**
         * Where to look for the art of [games] that still want it in their sources' version ([wants],
         * told what [versionOf] their platform's sources state), and of those whose label is
         * [provisional] while still automatic (a region the user chose or their own picture is never
         * asked again), in their order, each from its platform's [sources], asked for only for those
         * games: when none wants art and no label is provisional, as at most starts, no extract or table is indexed. The
         * automatic labels among them that no source can have art for are [ArtPlan.unfound].
         */
        public fun requests(
            games: List<Game>,
            wants: (GameId, Option<ArtVersion>) -> Boolean,
            provisional: (GameId) -> Boolean,
            versionOf: (PlatformId) -> Option<ArtVersion>,
            sources: (PlatformId) -> ArtSources,
        ): ArtPlan {
            val planned =
                games
                    .filter { wants(it.id, versionOf(it.platform)) || it.label == LabelChoice.Automatic && provisional(it.id) }
                    .map { it to sources(it.platform).requestFor(it) }
            return ArtPlan(
                planned.flatMap { it.second.toList() },
                planned
                    .filter { (game, request) -> request.isNone() && game.label == LabelChoice.Automatic }
                    .associate { (game, _) -> game.id to versionOf(game.platform) },
            )
        }

        /**
         * The automatic labels of [games] whose first image [tried] (not a texture remembered
         * missing in the request's version) is another in [after] than in [before] (their platforms'
         * sources for one preferred region and another): those a change of the preference looks up
         * again; a label the user chose, or their own picture, is never one.
         */
        public fun reordered(
            games: List<Game>,
            before: (PlatformId) -> ArtSources,
            after: (PlatformId) -> ArtSources,
            tried: (Candidate, Option<ArtVersion>) -> Boolean,
        ): Set<GameId> = games
            .filter { it.label == LabelChoice.Automatic && before(it.platform).first(it, tried) != after(it.platform).first(it, tried) }
            .mapTo(HashSet()) { it.id }

        /**
         * The automatic labels of [games] whose first image [tried] in their platforms' [sources] is another than in the
         * released order before [ORDER_TEXTURES_FIRST], each with the image an install of then tried first: the image its
         * label may show. Only discs, as [catalog]'s profiles tell, have their tables read, and the games of the zone
         * of a [preferred] country ([Regions.preferredOwn]), whose first image may change on a cartridge too; a label
         * the user chose, or their own picture, is never one.
         */
        public fun earlierFirsts(
            games: List<Game>,
            catalog: Catalog,
            preferred: Option<PreferredRegion>,
            sources: (PlatformId) -> ArtSources,
            tried: (Candidate, Option<ArtVersion>) -> Boolean,
        ): Map<GameId, Candidate> = games
            .filter { it.label == LabelChoice.Automatic }
            .filter { game ->
                preferred.isSome { Regions.preferredOwn(game.regions, it) } ||
                    catalog.platform(game.platform).isSome { it.profile.art == Some(ArtKind.Disc) }
            }.flatMap { game -> sources(game.platform).earlierFirst(game, tried).map { game.id to it }.toList() }
            .toMap()

        /**
         * The automatic labels of [after]'s games cut otherwise now than when they were cut as [before]'s same games
         * were (the shell their file's header tells, once known, moves a Game Boy Color exclusive's label): those a
         * scan looks up again, the image cut anew; a label the user chose is never one. Read from [catalog]'s
         * profiles alone: no table is indexed.
         */
        public fun recut(before: List<Game>, after: List<Game>, catalog: Catalog): Set<GameId> {
            val was = before.associateBy { it.id }
            return after
                .filter { game ->
                    game.label == LabelChoice.Automatic &&
                        was.getOrNone(game.id).isSome { !cutOf(catalog, it).cutsAs(cutOf(catalog, game)) }
                }.mapTo(HashSet()) { it.id }
        }

        /** How [game]'s label is cut from a scan, as its platform's sources cut it, from its profile in [catalog] alone. */
        public fun cutOf(catalog: Catalog, game: Game): LabelCut = of(catalog, game.platform, PlatformTables()).cutOf(game)
    }
}

/**
 * A look's [requests], and the games of an automatic label wanting art that no source can have any for ([unfound]),
 * with their sources' version: known absent at once, they show their title.
 */
public data class ArtPlan(public val requests: List<ArtRequest>, public val unfound: Map<GameId, Option<ArtVersion>>)

/**
 * The scans of [serials] (`SLPM-65688`) at this source, in order, of no stated region; serials of another form, as
 * some lists hold, are left out.
 */
internal fun SerialScans.scansOf(serials: List<String>): List<Candidate.Web> = serials.filter(serial::matches).distinct().map {
    Candidate.Web(ArtUrl(template.replace(SerialScans.PLACE, it)), "", ArtSource.PSXDATACENTER)
}

/**
 * One platform's LaunchBox extract of box scans (`app/data/box_art`), of [BoxFace]'s fields: its [version] read from its
 * first line, its [index] made at its first ask, as only a game server's boxes need it, never a label.
 */
public class BoxExtract(text: Option<String>) {
    public val version: Option<ArtVersion> = text.flatMap(ArtIndex::versionOf)
    public val index: ArtIndex by lazy { text.fold({ ArtIndex.EMPTY }) { ArtIndex.parse(it, BoxFace.entries.size) } }
}
