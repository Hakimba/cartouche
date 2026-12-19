// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.core.settings

import app.cartouche.core.regions.PreferredRegion
import arrow.core.None
import arrow.core.Some
import arrow.core.getOrElse
import io.kotest.property.Arb
import io.kotest.property.arbitrary.bind
import io.kotest.property.arbitrary.boolean
import io.kotest.property.arbitrary.choice
import io.kotest.property.arbitrary.constant
import io.kotest.property.arbitrary.enum
import io.kotest.property.arbitrary.int
import io.kotest.property.arbitrary.map

/** Settings with or without a button style chosen, a preferred region and a language, with any edge smoothing, games floating or not, any sound level, any backdrop, the pixel veil on or off, the games in a line or not, notifications or not, either way after a download, any console pose, and the lower screen used or not. */
val settings: Arb<Settings> =
    Arb.bind(
        Arb.choice(Arb.enum<ButtonStyle>().map { Some(it) }, Arb.constant(None)),
        Arb.enum<EdgeSmoothing>(),
        Arb.choice(Arb.enum<PreferredRegion>().map { Some(it) }, Arb.constant(None)),
        Arb.boolean(),
        Arb.int(0..SoundLevel.MAX).map { steps -> SoundLevel.of(steps).getOrElse { SoundLevel.FULL } },
        Arb.choice(Arb.enum<Language>().map { Some(it) }, Arb.constant(None)),
        Arb.enum<Backdrop>(),
        Arb.boolean(),
        Arb.boolean(),
        Arb.boolean(),
        Arb.enum<AfterDownload>(),
        Arb.enum<ConsolePose>(),
        Arb.boolean(),
        ::Settings,
    )
