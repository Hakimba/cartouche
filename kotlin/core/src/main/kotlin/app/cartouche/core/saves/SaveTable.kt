// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.saves

import app.cartouche.core.FileName
import app.cartouche.core.platforms.DefinitionSource
import app.cartouche.core.platforms.PlatformId
import arrow.core.Either
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrNone
import arrow.core.raise.either
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Where an emulator keeps its saves, as Cartouche can reach them on Android. */
@Serializable
public enum class SavePlace {
    /** Beside the game's file, in its console's folder. */
    @SerialName("next_to_game")
    NEXT_TO_GAME,

    /** In a folder of its own on shared storage, which the player picks once. */
    @SerialName("folder")
    FOLDER,

    /**
     * Never synced: kept inside the emulator's private storage, or in one memory card every game shares, which Cartouche
     * does not split game by game; another emulator suggested when one syncs the same console.
     */
    @SerialName("locked")
    LOCKED,
}

/**
 * How one emulator keeps a game's save (`app/data/platforms/saves.json`, facts from its sources and documents): the
 * [packages] it is installed as, where its saves are ([place]; the picker's [folder] for [SavePlace.FOLDER]), each
 * console's save file [extensions] (the first is the one a new save takes) and save [formats], and for RetroArch the
 * sub-folder each core's saves go in ([cores], by the core's library name), or the emulator [suggested] instead of a
 * locked one.
 */
@Serializable
public data class EmulatorSaves(
    val name: String,
    val packages: List<String>,
    val place: SavePlace,
    val folder: String = "",
    val extensions: Map<String, List<String>> = emptyMap(),
    val formats: Map<String, String> = emptyMap(),
    val cores: Map<String, String> = emptyMap(),
    val suggested: String = "",
) {
    /** The save file names a game of [platform] whose file is [game] may have, the one a new save takes first. */
    public fun names(platform: PlatformId, game: FileName): List<String> {
        val stem = game.value.substringBeforeLast('.')
        return extensions[platform.value].orEmpty().map { "$stem.$it" }
    }

    /** The format a save of [platform] is in with this emulator: only versions in the same one are exchanged. */
    public fun format(platform: PlatformId): Option<String> = formats.getOrNone(platform.value)

    /** The sub-folder of RetroArch's saves a core keeps them in (its library, as `mgba_libretro_android.so`). */
    public fun coreFolder(library: String): Option<String> = cores.getOrNone(library.substringAfterLast('/').substringBefore("_libretro"))
}

/**
 * Every emulator's way of keeping saves, by its Android package, and which emulator ([emulators]) each name RomM
 * records a version's maker by stands for: a version is exchanged only between makers of the same save format.
 */
@Serializable
public data class SaveTable(
    val emulators: List<EmulatorSaves> = emptyList(),
    /** The format of the saves each maker RomM records (`emulator`) writes, by console: RomM's web player's cores. */
    val makers: Map<String, Map<String, String>> = emptyMap(),
) {
    public fun of(packageName: String): Option<EmulatorSaves> = emulators.firstOrNone { packageName in it.packages }

    /**
     * Whether a version made by [maker] (RomM's `emulator`, none when unrecorded) on [platform] is in [format]: an
     * unrecorded maker is taken as raw battery memory, the only format every emulator of a cartridge console shares.
     */
    public fun readable(maker: Option<String>, platform: PlatformId, format: String): Boolean = maker.fold({ format == RAW }) { made ->
        emulators
            .firstOrNone { made in it.packages || made == it.name }
            .flatMap { it.format(platform) }
            .or(makers.getOrNone(made).flatMap { it.getOrNone(platform.value) }) == Some(format)
    }

    public companion object {
        /** Raw battery memory: the same bytes in every emulator of a cartridge console, the file only named apart. */
        public const val RAW: String = "raw"

        private val json = Json { ignoreUnknownKeys = true }

        public fun parse(source: DefinitionSource): Either<String, SaveTable> = either {
            Either.catch { json.decodeFromString(serializer(), source.text) }.mapLeft { "${source.name}: ${it.message}" }.bind()
        }

        private fun <T> Option<T>.or(other: Option<T>): Option<T> = if (isSome()) this else other
    }
}

/** RomM's name for a version's maker, as Cartouche records its own: RetroArch's core, or the emulator's table name. */
public fun makerOf(emulator: EmulatorSaves, library: Option<String>): String =
    library.fold({ emulator.name }) { it.substringAfterLast('/').substringBefore("_libretro") }

/** The name a save file found by [names] in [listed] (a folder's file names, lower-case) has there, its own case kept. */
public fun foundSave(names: List<String>, listed: Map<String, String>): Option<String> =
    names.firstOrNone { it.lowercase() in listed }.flatMap { listed.getOrNone(it.lowercase()) }
