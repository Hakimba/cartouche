// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.server

import app.cartouche.core.FileName
import app.cartouche.core.library.Coming
import app.cartouche.core.library.Game
import app.cartouche.core.library.GameName
import app.cartouche.core.platforms.Catalog
import app.cartouche.core.platforms.PlatformId
import app.cartouche.core.storage.VersionedJson
import arrow.core.Either
import arrow.core.NonEmptyList
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.lastOrNone
import arrow.core.nonEmptyListOf
import arrow.core.none
import arrow.core.toNonEmptyListOrNone
import arrow.core.toOption
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.OffsetDateTime

/** Where a console of the server stands in Cartouche (D9). */
public sealed interface ServerConsole {
    /** A console of Cartouche's. */
    public data class Known(val platform: PlatformId) : ServerConsole

    /** A console Cartouche does not take: kept, never downloaded from. */
    public data class Unsupported(val slug: String, val name: String) : ServerConsole
}

/**
 * Which of Cartouche's consoles each RomM `slug` is, from the platforms' profiles ([app.cartouche.core.platforms.PlatformProfile.romm]):
 * several slugs may name one console, whose games are then one shelf. Only a supported console (one with a model) is
 * known; any other slug is [ServerConsole.Unsupported].
 */
public class ServerConsoles private constructor(private val bySlug: Map<String, PlatformId>) {
    public fun of(platform: RommPlatform): ServerConsole =
        bySlug.getOrNone(platform.slug).fold({ ServerConsole.Unsupported(platform.slug, platform.name) }, ServerConsole::Known)

    public companion object {
        public fun of(catalog: Catalog): ServerConsoles = ServerConsoles(
            catalog.platforms
                .filter { it.id in catalog.supported }
                .flatMap { platform ->
                    platform.profile.romm.map { it to platform.id }
                }.toMap(),
        )
    }
}

/** Where a console of the server stands for the player: on the ring already, to add, coming to Cartouche, or not taken. */
@Serializable
public enum class Standing {
    @SerialName("on_device")
    ON_DEVICE,

    @SerialName("addable")
    ADDABLE,

    @SerialName("coming")
    COMING,

    @SerialName("unsupported")
    UNSUPPORTED,
}

/**
 * A console of the server as its consoles screen shows it: which it is, the RomM [slug] of its first platform (whose
 * icon stands for a console Cartouche has no logo of), RomM's [name] for it, and how many [games] the server holds of
 * it, every slug of it added up.
 */
public data class ServerConsoleEntry(val console: ServerConsole, val slug: String, val name: String, val games: Int, val standing: Standing)

/** A game of the server: every file it is made of, its [lead] first, the one it is known by. */
internal data class ServerGroup(val members: NonEmptyList<RommRom>) {
    val lead: RommRom get() = members.head
}

/** What the device holds, which a server's games are told apart by. */
public data class OnDevice(val catalog: Catalog, val added: Set<PlatformId>, val coming: Coming, val games: List<Game>)

/**
 * The paired server's consoles and games as last read, kept between starts (`remote/catalogue.json`): only what the
 * shelf needs, never the metadata RomM sends with each game. Refreshed by changes ([refreshed]): each console's games
 * changed since its newest one ([since]), and the ids the server still has, which tell the deletions.
 */
@Serializable
public data class ServerCatalogue(val platforms: List<RommPlatform> = emptyList(), val roms: List<RommRom> = emptyList()) {
    /** The consoles a refresh reads the games of: those of Cartouche's holding some. */
    public fun read(consoles: ServerConsoles): List<RommPlatform> = platforms.filter {
        it.games > 0 &&
            consoles.of(it) is ServerConsole.Known
    }

    /** When [platform]'s newest game known changed: its games are asked from then on, all of them when none is known. */
    public fun since(platform: Long): Option<String> = roms
        .filter {
            it.platform == platform
        }.sortedBy { instant(it.changed).fold({ OffsetDateTime.MIN }) { at -> at } }
        .lastOrNone()
        .map { it.changed }

    /**
     * The catalogue with the server's [platforms] now, its [changed] games in place of those of the same id, and only
     * the games still [visible] on the server, of consoles it still has.
     */
    public fun refreshed(platforms: List<RommPlatform>, changed: List<RommRom>, visible: Set<Long>): ServerCatalogue {
        val consoles = platforms.map { it.id }.toSet()
        val byId = roms.associateBy { it.id } + changed.associateBy { it.id }
        return ServerCatalogue(platforms, byId.values.filter { it.id in visible && it.platform in consoles }.sortedBy { it.id })
    }

    /**
     * The server's consoles holding games, in the server's order, each once: the slugs of one of Cartouche's consoles
     * make one entry, at its first slug's place.
     */
    public fun consoles(consoles: ServerConsoles, device: OnDevice): List<ServerConsoleEntry> = platforms
        .filter { it.games > 0 }
        .groupBy(consoles::of)
        .map { (console, slugs) ->
            val standing =
                when (console) {
                    is ServerConsole.Unsupported -> Standing.UNSUPPORTED
                    is ServerConsole.Known ->
                        when (console.platform) {
                            in device.added -> Standing.ON_DEVICE
                            in device.coming -> Standing.COMING
                            else -> Standing.ADDABLE
                        }
                }
            ServerConsoleEntry(console, slugs.first().slug, slugs.first().name, slugs.sumOf { it.games }, standing)
        }

    /** The games of Cartouche's consoles, as the shelf shows them: titled and with the regions their file's name gives. */
    public fun shelf(consoles: ServerConsoles): ServerShelf =
        ServerShelf(known(consoles).map { (platform, group) -> game(platform, group.lead) })

    /** The games of Cartouche's consoles, each by its key. */
    public fun keys(consoles: ServerConsoles): Set<ServerKey> =
        known(consoles).mapTo(HashSet()) { (platform, group) -> ServerKey(platform, group.lead.id) }

    /**
     * The server's ids of the files [key]'s game is made of: its own, and for a game of several discs or of an image and
     * its index (`.cue`) kept as loose files on the server, those of every file of it ([ServerGroup]).
     */
    public fun members(key: ServerKey): NonEmptyList<Long> =
        groups.firstOrNone { group -> group.lead.id == key.id }.fold({ nonEmptyListOf(key.id) }) { group -> group.members.map { it.id } }

    /** The name of each game of [keys]'s file on the server, its extension left out: what its box's art is identified by. */
    public fun stems(consoles: ServerConsoles, keys: Set<ServerKey>): Map<ServerKey, String> = known(consoles)
        .map { (platform, group) -> ServerKey(platform, group.lead.id) to group.lead.stem }
        .filter { it.first in keys }
        .toMap()

    /**
     * Where each game of [shelf] stands, by what [device] holds: in the games already, or not to be downloaded, and why.
     * A game is in the games when a file of the device has its server file's name and size, or one of the names its
     * download was [landed] under: a game of several files is a folder on the server, its files side by side here.
     */
    public fun downloads(consoles: ServerConsoles, device: OnDevice, landed: Map<ServerKey, Set<FileName>>): Downloads {
        val local =
            device.games
                .flatMap { game -> game.discs.map { Triple(game.platform, it.file.name.value, it.file.sizeBytes) } }
                .groupBy({ it.first to it.second }, { it.third })
        val known = known(consoles)
        return Downloads(
            ended =
                known
                    .filter { (platform, group) ->
                        group.members.any { rom ->
                            local[platform to rom.fileName].orEmpty().any { size -> size.isNone() || size.isSome { it == rom.sizeBytes } }
                        } ||
                            landed[ServerKey(platform, group.lead.id)].orEmpty().any { (platform to it.value) in local }
                    }.associate { (platform, group) -> game(platform, group.lead).key to Fetch.PutIn },
            unusable =
                known
                    .flatMap { (platform, group) ->
                        unusable(platform, group, device).map { game(platform, group.lead).key to it }.toList()
                    }.toMap(),
        )
    }

    /**
     * The server game a game of the device is, whose save it shares ([app.cartouche.core.saves.SyncDecision]): the one it
     * was downloaded as ([landed], by the names its files took), or one of [platform] with a file of exactly its
     * [file]'s name and [size]; never by a title alike.
     */
    public fun keyOf(
        consoles: ServerConsoles,
        platform: PlatformId,
        file: FileName,
        size: Option<Long>,
        landed: Map<ServerKey, Set<FileName>>,
    ): Option<ServerKey> {
        val downloaded = landed.entries.firstOrNone { (key, names) -> key.platform == platform && file in names }.map { it.key }
        return if (downloaded.isSome()) {
            downloaded
        } else {
            known(consoles)
                .firstOrNone { (on, group) ->
                    on == platform && group.members.any { rom -> rom.fileName == file.value && size.fold({ true }) { it == rom.sizeBytes } }
                }.map { (on, group) -> ServerKey(on, group.lead.id) }
        }
    }

    private fun known(consoles: ServerConsoles): List<Pair<PlatformId, ServerGroup>> {
        val platformOf =
            platforms
                .flatMap { platform ->
                    (consoles.of(platform) as? ServerConsole.Known)
                        .toOption()
                        .map {
                            platform.id to
                                it.platform
                        }.toList()
                }.toMap()
        return groups.flatMap { group -> platformOf.getOrNone(group.lead.platform).map { it to group }.toList() }
    }

    /**
     * The server's games, each of one file or of several: files of one console that make one game by their names (the
     * discs of `Game (Disc 1)` and `Game (Disc 2)`, an image and its `.cue`) are one, as the device's scan makes them,
     * led by its first disc. Files alike in name but neither discs nor indexes, `Game.zip` beside `Game.7z`, stay apart.
     */
    private val groups: List<ServerGroup> by lazy {
        roms
            .groupBy { rom ->
                if (rom.multiFile) Triple(rom.platform, rom.id.toString(), true) else Triple(rom.platform, gameOf(rom), false)
            }.values
            .flatMap { files ->
                val sorted = files.sortedWith(compareBy({ named(it.fileName).disc.getOrElse { 0 } }, { !it.isIndex }, { it.id }))
                if (files.size > 1 && files.any { named(it.fileName).disc.isSome() || it.isIndex }) {
                    sorted.toNonEmptyListOrNone().map(::ServerGroup).toList()
                } else {
                    files.map { ServerGroup(nonEmptyListOf(it)) }
                }
            }.sortedBy { it.lead.id }
    }

    private fun unusable(platform: PlatformId, group: ServerGroup, device: OnDevice): Option<Unusable> = when {
        platform in device.coming -> Some(Unusable.ConsoleComing)
        platform !in device.added -> Some(Unusable.ConsoleNotAdded)
        group.lead.multiFile || group.members.size > 1 -> none()
        else -> {
            val file = FileName(group.lead.fileName)
            device.catalog
                .platform(platform)
                .filter { it.players.none { player -> it.opens(file, player) } }
                .map { Unusable.UnreadableFile(file.extension.fold({ "" }) { ".${it.value}" }) }
        }
    }

    public companion object {
        public val FORMAT: VersionedJson<ServerCatalogue> = VersionedJson(1, "catalogue", serializer())

        /** The title and regions a game's [fileName] on the server gives. */
        internal fun named(fileName: String): GameName = GameName.parse(stemOf(fileName))

        private fun stemOf(fileName: String): String = fileName.substringBeforeLast('.')

        private val RommRom.stem: String get() = stemOf(fileName)

        /** The files that index a disc image beside them: one game with it. */
        private val INDEXES = setOf("cue", "ccd", "toc", "gdi", "m3u")

        private val RommRom.isIndex: Boolean get() = fileName.substringAfterLast('.', "").lowercase() in INDEXES

        /** What makes files one game: their name, its disc left out. */
        private fun gameOf(rom: RommRom): String = named(rom.fileName).copy(disc = none()).toString()

        private fun game(platform: PlatformId, rom: RommRom): ServerGame {
            val name = named(rom.fileName)
            return ServerGame(rom.id, name.displayTitle, platform, name.regions)
        }

        private fun instant(text: String): Option<OffsetDateTime> = Either.catch { OffsetDateTime.parse(text) }.getOrNone()
    }
}
