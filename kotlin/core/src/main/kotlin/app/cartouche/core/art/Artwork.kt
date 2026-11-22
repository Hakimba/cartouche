// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.art

import app.cartouche.core.library.ArtSource
import app.cartouche.core.library.LabelRegion
import app.cartouche.core.platforms.ScreenScraperSystem
import app.cartouche.core.regions.PreferredRegion
import arrow.core.NonEmptyList
import arrow.core.Option
import arrow.core.toNonEmptyListOrNone
import kotlinx.serialization.Serializable

/** Where a source serves a scan of a game's medium (see [LabelCut]): an `https://` URL. */
@JvmInline public value class ArtUrl(public val value: String)

/**
 * The version of a platform's art sources: the dates of its extract and of its texture table, such as `2026-09-28
 * 2026-10-18`. Art no source has is looked for again once it changes.
 */
@Serializable @JvmInline
public value class ArtVersion(public val date: String) {
    public companion object {
        /** The version of sources of these versions, dated or not; none when none is dated. */
        public fun of(vararg sources: Option<ArtVersion>): Option<ArtVersion> =
            sources.flatMap { it.toList() }.toNonEmptyListOrNone().map { dated -> ArtVersion(dated.joinToString(" ") { it.date }) }
    }
}

/** A game as ScreenScraper numbers it (`jeuid`). */
@JvmInline public value class ScreenScraperGame(public val id: Int)

/**
 * A ScreenScraper media name, such as `support-texture(jp)[2]` (a texture of one region, of one disc of a multi-disc
 * game) or `box-2D(eu)` (the cover of a box of one region).
 */
@JvmInline public value class TextureMedia(public val name: String) {
    /** Whether it is a scan of a box's face ([BoxFace]) rather than a printed label. */
    public val boxFace: Boolean get() = BoxFace.entries.any { it.media == name.substringBefore('(') }
}

/**
 * What names a candidate in the store, the traces and what is remembered of it: a scan's URL, a texture's
 * `ss:<system>:<game>:<media>`; never a URL carrying credentials.
 */
@Serializable @JvmInline
public value class Identity(public val value: String) {
    override fun toString(): String = value
}

/**
 * An image a source may have of a game's medium, and how to ask for it: its [identity] names it, its [source] is what
 * the chooser names it by beside its region, and a chosen label remembers.
 */
public sealed interface Candidate {
    /**
     * The region the image is of, as its source names it (`Regions` reads every source's names); empty when none is
     * stated.
     */
    public val region: String

    public val identity: Identity

    public val source: ArtSource

    /** A scan served at [url], as LaunchBox's extract and the serial sources name theirs. */
    public data class Web(public val url: ArtUrl, override val region: String, override val source: ArtSource) : Candidate {
        override val identity: Identity get() = Identity(url.value)
    }

    /**
     * ScreenScraper's [media] of [game] on [system], downloaded with the app's key: a texture is the printed label
     * itself, a box's scan one of its faces ([BoxFace]).
     */
    public data class Texture(
        public val system: ScreenScraperSystem,
        public val game: ScreenScraperGame,
        public val media: TextureMedia,
        override val region: String,
    ) : Candidate {
        override val identity: Identity get() = Identity("ss:${system.id}:${game.id}:${media.name}")

        override val source: ArtSource get() = ArtSource.SCREENSCRAPER
    }
}

/** A printed face of a game's box, and the ScreenScraper media scanned from it. */
public enum class BoxFace(public val media: String) {
    COVER("box-2D"),
    BACK("box-2D-back"),
    SPINE("box-2D-side"),
}

/**
 * Where to look for each face of a game's box ([faces]), and the country among them that its textures do not name
 * ([guessed], [TextureTable.guessed]): its back and spine are worth asking only once its cover was had.
 */
public data class BoxCandidates(public val faces: Map<BoxFace, NonEmptyList<Candidate>>, public val guessed: Option<PreferredRegion>)

/** The image a source has for one [region] of a game. */
public data class ArtVariant(public val region: LabelRegion, public val candidate: Candidate)
