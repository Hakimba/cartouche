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
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrNone
import arrow.core.lastOrNone
import arrow.core.none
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
    public fun shelf(consoles: ServerConsoles): ServerShelf = ServerShelf(known(consoles).map { (platform, rom) -> game(platform, rom) })

    /** The games of Cartouche's consoles, each by its key. */
    public fun keys(consoles: ServerConsoles): Set<ServerKey> =
        known(consoles).mapTo(HashSet()) { (platform, rom) -> ServerKey(platform, rom.id) }

    /** The name of each game of [keys]'s file on the server, its extension left out: what its box's art is identified by. */
    public fun stems(consoles: ServerConsoles, keys: Set<ServerKey>): Map<ServerKey, String> = known(consoles)
        .map { (platform, rom) -> ServerKey(platform, rom.id) to rom.stem }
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
                    .filter { (platform, rom) ->
                        local[platform to rom.fileName].orEmpty().any { size -> size.isNone() || size.isSome { it == rom.sizeBytes } } ||
                            landed[ServerKey(platform, rom.id)].orEmpty().any { (platform to it.value) in local }
                    }.associate { (platform, rom) -> game(platform, rom).key to Fetch.PutIn },
            unusable =
                known
                    .flatMap { (platform, rom) ->
                        unusable(platform, rom, device).map { game(platform, rom).key to it }.toList()
                    }.toMap(),
        )
    }

    private fun known(consoles: ServerConsoles): List<Pair<PlatformId, RommRom>> {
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
        return roms.flatMap { rom -> platformOf.getOrNone(rom.platform).map { it to rom }.toList() }
    }

    private fun unusable(platform: PlatformId, rom: RommRom, device: OnDevice): Option<Unusable> = when {
        platform in device.coming -> Some(Unusable.ConsoleComing)
        platform !in device.added -> Some(Unusable.ConsoleNotAdded)
        rom.multiFile -> none()
        else -> {
            val file = FileName(rom.fileName)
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

        private fun game(platform: PlatformId, rom: RommRom): ServerGame {
            val name = named(rom.fileName)
            return ServerGame(rom.id, name.displayTitle, platform, name.regions)
        }

        private fun instant(text: String): Option<OffsetDateTime> = Either.catch { OffsetDateTime.parse(text) }.getOrNone()
    }
}
