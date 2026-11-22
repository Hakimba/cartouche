// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.art

import app.cartouche.core.intOrNone
import app.cartouche.core.platforms.ScreenScraperSystem
import app.cartouche.core.regions.PreferredRegion
import arrow.core.None
import arrow.core.Option
import arrow.core.filterOption
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.raise.ensure
import arrow.core.raise.ensureNotNull
import arrow.core.raise.option

/**
 * One platform's table of the disc and cartridge textures ScreenScraper has (`app/data/screenscraper`,
 * built by the project from the reference lists' hashes): for each release, its ScreenScraper game
 * and its textures by region and disc. The device only ever downloads what is listed here, never
 * asking ScreenScraper which game a file is.
 */
public class TextureTable private constructor(
    /** None when the file does not name the date of the answers on its first line. */
    public val version: Option<ArtVersion>,
    private val byRelease: Map<String, List<Candidate.Texture>>,
) {
    /** How many releases the table knows. */
    public val size: Int get() = byRelease.size

    /**
     * The textures of [release] (its reference name), in the table's order; none for a release it lacks, which costs
     * no request.
     */
    public fun texturesOf(release: String): List<Candidate.Texture> = byRelease.getOrElse(release) { emptyList() }

    /**
     * [country], when [release]'s textures are of other regions alone: ScreenScraper keeps a country's box (a French one
     * of a European game) that the table, made from the textures, does not name.
     */
    public fun guessed(release: String, country: Option<PreferredRegion>): Option<PreferredRegion> {
        val regions = texturesOf(release).map { it.region }
        return country.filter { regions.isNotEmpty() && it.region !in regions }
    }

    /**
     * The scans of [release]'s box's [face], one per region its textures are of, in the table's order, then one of the
     * country [guessed] for it: ScreenScraper files a box under the game its textures are of.
     */
    public fun boxOf(release: String, face: BoxFace, guessed: Option<PreferredRegion>): List<Candidate.Texture> {
        val textures = texturesOf(release).distinctBy { it.region }
        val asked = textures + guessed.flatMap { country -> textures.firstOrNone().map { it.copy(region = country.region) } }.toList()
        return asked.flatMap { texture ->
            CODES.getOrNone(texture.region).map { texture.copy(media = TextureMedia("${face.media}($it)")) }.toList()
        }
    }

    public companion object {
        public val EMPTY: TextureTable = TextureTable(None, emptyMap())

        /** `region` or `region[disc]`, as the table writes a texture. */
        private val TEXTURE = Regex("""([a-z]+)(?:\[(\d+)])?""")

        internal val REGIONS: Map<String, String> =
            mapOf(
                "wor" to "World",
                "eu" to "Europe",
                "us" to "USA",
                "jp" to "Japan",
                "fr" to "France",
                "de" to "Germany",
                "uk" to "United Kingdom",
                "sp" to "Spain",
                "it" to "Italy",
                "nl" to "Netherlands",
                "au" to "Australia",
                "br" to "Brazil",
                "kr" to "Korea",
                "asi" to "Asia",
                "ame" to "North America",
                "ca" to "Canada",
                "cn" to "China",
                "tw" to "Taiwan",
                "se" to "Sweden",
                "dk" to "Denmark",
                "fi" to "Finland",
                "no" to "Norway",
                "pt" to "Portugal",
                "ru" to "Russia",
                "pl" to "Poland",
                "gr" to "Greece",
                "nz" to "New Zealand",
                "oce" to "Oceania",
                "mex" to "Mexico",
                "cl" to "Chile",
                "pe" to "Peru",
                "za" to "South Africa",
                "hu" to "Hungary",
                "cz" to "Czech Republic",
                "sk" to "Slovakia",
                "bg" to "Bulgaria",
                "il" to "Israel",
                "tr" to "Turkey",
                "sa" to "Saudi Arabia",
                "ae" to "United Arab Emirates",
                "kw" to "Kuwait",
                "mor" to "Middle East",
                "afr" to "Africa",
            )

        private val CODES: Map<String, String> = REGIONS.entries.associate { (code, region) -> region to code }

        /**
         * Reads a table for the platform ScreenScraper numbers [system]; lines that are not `release<TAB>game
         * id<TAB>textures` are skipped, as are textures of no region the app knows.
         */
        public fun parse(text: String, system: ScreenScraperSystem): TextureTable =
            TextureTable(ArtIndex.versionOf(text), text.lines().map { parseLine(it, system) }.filterOption().toMap())

        private fun parseLine(line: String, system: ScreenScraperSystem): Option<Pair<String, List<Candidate.Texture>>> = option {
            val fields = line.split('\t')
            ensure(fields.size == 3 && !line.startsWith("#") && fields[0].isNotBlank())
            val game = ScreenScraperGame(fields[1].intOrNone().bind())
            fields[0] to fields[2].split(' ').map { texture(it, system, game) }.filterOption()
        }

        private fun texture(field: String, system: ScreenScraperSystem, game: ScreenScraperGame): Option<Candidate.Texture> = option {
            val (code, disc) = ensureNotNull(TEXTURE.matchEntire(field)).destructured
            val media = TextureMedia("support-texture($code)" + if (disc.isEmpty()) "" else "[$disc]")
            Candidate.Texture(system, game, media, REGIONS.getOrNone(code).bind())
        }
    }
}
