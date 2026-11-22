// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class, NonEmptyListSerializer::class)

package app.cartouche.core.library

import app.cartouche.core.ContentUri
import app.cartouche.core.FileName
import app.cartouche.core.files.FileFacts
import app.cartouche.core.files.Shell
import app.cartouche.core.platforms.Platform
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.platforms.Player
import app.cartouche.core.platforms.PlayerId
import arrow.core.Either
import arrow.core.NonEmptyList
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.filterOption
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.nonEmptyListOf
import arrow.core.raise.either
import arrow.core.raise.ensure
import arrow.core.separateEither
import arrow.core.serialization.NonEmptyListSerializer
import arrow.core.serialization.OptionSerializer
import arrow.core.toNonEmptyListOrNone
import arrow.core.toOption
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers

@Serializable
public enum class IgnoreReason {
    @SerialName("hidden")
    HIDDEN,

    @SerialName("unsupported")
    UNSUPPORTED,

    @SerialName("not_a_game")
    NOT_A_GAME,
}

/** Whether `Game (Disc 1)` and `Game (Disc 2)` make one game. */
@Serializable
public enum class DiscGrouping {
    @SerialName("grouped")
    GROUPED,

    @SerialName("separate")
    SEPARATE,
}

/** How deep a scan looks into a platform's folder. */
@Serializable
public enum class FolderDepth {
    @SerialName("top_level")
    TOP_LEVEL,

    @SerialName("subfolders")
    SUBFOLDERS,
}

@Serializable
public data class IgnoredFile(public val file: ListedFile, public val reason: IgnoreReason)

/** Why a file that is not a game is only counted, as a folder may hold thousands of them. */
@Serializable
public enum class CountedReason {
    @SerialName("hidden")
    HIDDEN,

    @SerialName("unsupported")
    UNSUPPORTED,
}

/** How many files a scan set aside for one reason, with the first of their names. */
@Serializable
public data class IgnoredCount(public val count: Int, public val examples: List<FileName>) {
    public companion object {
        public const val EXAMPLES: Int = 20

        public fun of(files: List<ListedFile>): IgnoredCount = IgnoredCount(files.size, files.take(EXAMPLES).map { it.name })
    }
}

/** The user's choices for one platform. */
@Serializable
public data class PlatformSetup(
    public val folder: Option<ContentUri> = None,
    /** The player chosen for this platform; none uses the first installed one. */
    public val player: Option<PlayerId> = None,
    public val discs: DiscGrouping = DiscGrouping.GROUPED,
    public val depth: FolderDepth = FolderDepth.TOP_LEVEL,
) {
    /**
     * The player that opens [file]: the chosen one when [available], else the first available one in definition
     * order. Only the player's own pattern is asked: a stored game its platform's pattern no longer accepts still has
     * its player, and the launch then names the unsupported file.
     */
    public fun playerFor(platform: Platform, file: FileName, available: (Player) -> Boolean): Option<Player> {
        val candidates = platform.players.filter { it.accepts.matches(file) && available(it) }
        return player.flatMap { id -> candidates.firstOrNone { it.id == id } }.fold({ candidates.firstOrNone() }, ::Some)
    }
}

/**
 * What a scan found in a platform's folder: every file ends up either in one game's discs or ignored, and the
 * sub-folders it did not look into are in [skippedFolders].
 */
public data class Scan(
    public val games: List<Game>,
    public val ignored: List<IgnoredFile>,
    public val skippedFolders: List<SkippedFolder>,
) {
    public companion object {
        /**
         * Sorts the files of [folder] into games and ignored files, and keeps its skipped sub-folders.
         * A file is a game when a player of [platform] accepts it, unless it looks like a BIOS, or is
         * unknown to [titles] and smaller than any game of the platform. With [DiscGrouping.GROUPED],
         * `Game (Disc 1)` and `Game (Disc 2)` make one game. A game is identified by what its first
         * file holds ([facts], by the file's URI) when that names a game, each disc then giving its
         * own serials by what it holds; otherwise by its files' names. Pure and total; the result
         * does not depend on the order of the files.
         */
        public fun of(
            platform: Platform,
            folder: FolderContents,
            titles: TitleIndex,
            discs: DiscGrouping,
            facts: Map<ContentUri, FileFacts> = emptyMap(),
        ): Scan {
            val (ignored, kept) = folder.files.sortedWith(FILE_ORDER).separateEither { classify(platform, titles, facts, it) }
            val grouped =
                when (discs) {
                    DiscGrouping.GROUPED -> kept.groupBy { it.name.copy(disc = None) }.values.map(::asDiscs)
                    DiscGrouping.SEPARATE -> kept.map { Grouped(listOf(listOf(it)), emptyList()) }
                }
            val playlists = grouped.flatMap { it.playlists }.map { IgnoredFile(it.file, IgnoreReason.NOT_A_GAME) }
            return Scan(
                grouped.flatMap { it.games }.map { it.sortedWith(DISC_ORDER).toNonEmptyListOrNone() }.filterOption().map {
                    game(platform.id, it)
                },
                ignored + playlists,
                folder.skipped.sortedWith(compareBy({ it.path.value }, { it.reason })),
            )
        }

        /**
         * The game [file] of [platform] makes on its own, identified as [of] identifies it: by what it holds when its
         * [facts] are read and name a game (a serial read from a disc image), else by its name. A game server's file,
         * by its name as it arrives, by its content once whole.
         */
        public fun named(platform: PlatformId, titles: TitleIndex, file: ListedFile, facts: Option<FileFacts> = None): Game {
            val stem = file.name.value.substringBeforeLast('.')
            val name = GameName.parse(stem)
            val byContent = facts.flatMap { titles.identifyByContent(it, name) }
            return game(platform, nonEmptyListOf(Candidate(file, name, byContent, titles.identifyByName(stem, name), shellOf(facts))))
        }

        private fun shellOf(facts: Option<FileFacts>): Shell =
            facts.flatMap { (it as? FileFacts.Print).toOption() }.fold({ Shell.UNKNOWN }, FileFacts.Print::shell)

        private data class Candidate(
            val file: ListedFile,
            val name: GameName,
            val byContent: Option<Identification>,
            val byName: Option<Identification>,
            val shell: Shell,
        )

        private val FILE_ORDER = compareBy<ListedFile>({ it.name.value }, { it.uri.value })
        private val DISC_ORDER = compareBy<Candidate> { it.name.disc.getOrElse { 0 } }.thenBy { it.file.uri.value }

        private data class Grouped(val games: List<List<Candidate>>, val playlists: List<Candidate>)

        /**
         * Distinct numbered discs make one game, which stands for the `.m3u` playlist of their name (the playlist would
         * show the same game twice); copies and other formats are one game each.
         */
        private fun asDiscs(files: List<Candidate>): Grouped {
            val (numbered, others) = files.partition { it.name.disc.isSome() }
            if (numbered.isEmpty() || numbered.distinctBy { it.name.disc }.size != numbered.size) {
                return Grouped(files.map(::listOf), emptyList())
            }
            val (playlists, rest) = others.partition { it.file.name.value.endsWith(".m3u", ignoreCase = true) }
            return Grouped(listOf(numbered) + rest.map(::listOf), playlists)
        }

        private val BIOS = Regex("""(?i)(?<![a-z0-9])(bios|scph-?\d+)(?![a-z0-9])""")

        private fun classify(
            platform: Platform,
            titles: TitleIndex,
            facts: Map<ContentUri, FileFacts>,
            file: ListedFile,
        ): Either<IgnoredFile, Candidate> = either {
            // A download not put in yet is no game: hidden like a dot file until the player puts it in.
            ensure(!file.name.isHidden && !Arriving.isArriving(file.name)) { IgnoredFile(file, IgnoreReason.HIDDEN) }
            val accepted = platform.players.any { platform.opens(file.name, it) }
            ensure(accepted) { IgnoredFile(file, IgnoreReason.UNSUPPORTED) }
            val stem = file.name.value.substringBeforeLast('.')
            val name = GameName.parse(stem)
            val byContent = facts.getOrNone(file.uri).flatMap { titles.identifyByContent(it, name) }
            val byName = titles.identifyByName(stem, name)
            val known = byContent.isSome() || byName.isSome()
            val tooSmall = file.sizeBytes.isSome { it < platform.profile.minimumBytes(file.name) }
            // A known game is kept whatever its name or size (a Redump title may mention a SCPH accessory).
            ensure(known || !(tooSmall || BIOS.containsMatchIn(file.name.value))) { IgnoredFile(file, IgnoreReason.NOT_A_GAME) }
            Candidate(file, name, byContent, byName, shellOf(facts.getOrNone(file.uri)))
        }

        /**
         * The game made of [discs], identified by their content when the first one's names a game (a disc 2 that
         * tells nothing then gives no serial), else by their names. The title is the reference one when the game is
         * identified.
         */
        private fun game(platform: PlatformId, discs: NonEmptyList<Candidate>): Game {
            val first = discs.head
            val known = discs.map(if (first.byContent.isSome()) Candidate::byContent else Candidate::byName)
            val exact = known.head.flatMap { if (it is Identification.Disc) Some(it) else None }
            val named = exact.fold({ first.name }, Identification.Disc::title)
            return Game(
                id = GameId("${platform.value}/${first.file.uri.value}"),
                platform = platform,
                title = known.head.fold({ first.name }, Identification::title).displayTitle,
                regions = known.head.fold({ first.name.regions }, Identification::regions),
                languages = named.languages,
                version = named.version,
                serials = known.toList().flatMap { disc -> disc.fold({ emptyList() }, Identification::serials) }.distinct(),
                redumpName = exact.map { it.disc.text },
                discs = discs.map { Disc(it.name.disc, it.file) },
                shell = first.shell,
            )
        }
    }
}
