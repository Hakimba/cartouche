// SPDX-License-Identifier: GPL-3.0-or-later
@file:UseSerializers(OptionSerializer::class)

package app.cartouche.core.settings

import app.cartouche.core.ParsedSerializer
import app.cartouche.core.library.Library
import app.cartouche.core.regions.PreferredRegion
import app.cartouche.core.storage.VersionedJson
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.serialization.OptionSerializer
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.builtins.serializer

/**
 * How the face buttons are drawn on screen: Xbox's letters (A at the bottom), Nintendo's (A on the right) or
 * PlayStation's shapes. It changes no action: confirming and going back follow the buttons as the device sends them.
 */
@Serializable
public enum class ButtonStyle {
    @SerialName("xbox")
    XBOX,

    @SerialName("nintendo")
    NINTENDO,

    @SerialName("playstation")
    PLAYSTATION,
}

/** How smooth the 3D's edges are drawn (multisample antialiasing); less asks less of the graphics card. */
@Serializable
public enum class EdgeSmoothing {
    @SerialName("4x")
    FOUR_TIMES,

    @SerialName("2x")
    TWICE,

    @SerialName("off")
    OFF,
}

/**
 * The backdrop behind every screen. [LIKE_DEVICE] draws [LIGHT] or [DARK] as the system's theme is, the others stay
 * as chosen.
 */
@Serializable
public enum class Backdrop {
    @SerialName("light")
    LIGHT,

    @SerialName("dark")
    DARK,

    @SerialName("light_grey")
    LIGHT_GREY,

    @SerialName("anthracite")
    ANTHRACITE,

    @SerialName("device")
    LIKE_DEVICE,
}

/** How loud the app's sounds play, in [steps] from none (silenced) to [MAX]. */
@Serializable(with = SoundLevelSerializer::class)
@JvmInline
public value class SoundLevel private constructor(public val steps: Int) {
    public companion object {
        public const val MAX: Int = 10
        public val FULL: SoundLevel = SoundLevel(MAX)

        /** The level of [steps], none outside 0 to [MAX]. */
        public fun of(steps: Int): Option<SoundLevel> = if (steps in 0..MAX) Some(SoundLevel(steps)) else None
    }
}

private object SoundLevelSerializer : KSerializer<SoundLevel> by ParsedSerializer(
    "sound level",
    Int.serializer(),
    SoundLevel::of,
    SoundLevel::steps,
)

/** The language the app's text is written in, stored and sent as its locale code: the language, and the country where it differs. */
@Serializable
public enum class Language {
    @SerialName("en")
    ENGLISH,

    @SerialName("fr")
    FRENCH,

    @SerialName("de")
    GERMAN,

    @SerialName("es")
    SPANISH,

    @SerialName("it")
    ITALIAN,

    @SerialName("pt")
    PORTUGUESE,

    @SerialName("pt_BR")
    BRAZILIAN_PORTUGUESE,

    @SerialName("ja")
    JAPANESE,
}

/**
 * What becomes of a game of the game server once downloaded: it waits on the shelf of boxes until the player puts it in
 * their games, or goes in by itself.
 */
@Serializable
public enum class AfterDownload {
    @SerialName("wait")
    WAIT,

    @SerialName("put_in")
    PUT_IN,
}

/**
 * How a dual-screen device's main screen shows the console over its games, on the other: as the launch has it, ready
 * for the disc; turned as on the consoles screen, open; or turned so, closed until a game goes in.
 */
@Serializable
public enum class ConsolePose {
    @SerialName("ready")
    READY,

    @SerialName("angled_open")
    ANGLED_OPEN,

    @SerialName("angled_closed")
    ANGLED_CLOSED,
}

/**
 * The app's own settings, apart from the library; [preferredRegion], none until the user chooses one, orders labels'
 * images; [gamesFloat] makes the selected game sway and bob (the consoles never do); [soundLevel] is how loud the
 * sounds play, full until the user turns them down; [language], none until the user chooses one, follows the
 * device's; [backdrop] is drawn behind every screen; [pixelVeil] animates a veil of pixels over it, in
 * the backdrop's own colours; [gamesInLine] stands the games of a screen narrower than 16:10 in a straight line, as
 * wider screens always do, instead of on an arc; [notifications] tells the player of the server's games downloaded;
 * [afterDownload] says what becomes of one; [consolePose] how a dual-screen device shows the console over its games;
 * [lowerScreen] whether it uses its lower screen at all. Each of the last five is stored only once changed, so that a
 * file of 0.3.0 is written again as it was read (INV-15).
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
public data class Settings(
    public val buttonStyle: Option<ButtonStyle> = None,
    public val edgeSmoothing: EdgeSmoothing = EdgeSmoothing.FOUR_TIMES,
    public val preferredRegion: Option<PreferredRegion> = None,
    public val gamesFloat: Boolean = false,
    public val soundLevel: SoundLevel = SoundLevel.FULL,
    public val language: Option<Language> = None,
    public val backdrop: Backdrop = Backdrop.LIGHT,
    public val pixelVeil: Boolean = true,
    @EncodeDefault(EncodeDefault.Mode.NEVER) public val gamesInLine: Boolean = false,
    @EncodeDefault(EncodeDefault.Mode.NEVER) public val notifications: Boolean = true,
    @EncodeDefault(EncodeDefault.Mode.NEVER) public val afterDownload: AfterDownload = AfterDownload.WAIT,
    @EncodeDefault(EncodeDefault.Mode.NEVER) public val consolePose: ConsolePose = ConsolePose.ANGLED_OPEN,
    @EncodeDefault(EncodeDefault.Mode.NEVER) public val lowerScreen: Boolean = true,
) {
    /**
     * Whether the first launch is still to do: no button style chosen and no platform set up. An app updated from a
     * build without settings, already set up, does not see it again.
     */
    public fun isFirstLaunch(library: Library): Boolean = buttonStyle.isNone() && library.setups.isEmpty()
}

/** The settings as stored on the device. */
public object SettingsFormat : VersionedJson<Settings>(2, "settings", Settings.serializer())
