// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import app.cartouche.android.art.AbsentArt
import app.cartouche.android.art.FoundArt
import app.cartouche.android.art.LabelDownload
import app.cartouche.android.art.LabelNews
import app.cartouche.android.art.OwnPicture
import app.cartouche.android.art.VariantFailure
import app.cartouche.android.server.Link
import app.cartouche.android.server.Reach
import app.cartouche.android.storage.Folder
import app.cartouche.core.art.ArtVariant
import app.cartouche.core.art.Scraping
import app.cartouche.core.library.GameId
import app.cartouche.core.server.PairingEnd
import app.cartouche.wire.Sent
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse

internal fun BatteryState.sent(): Sent.Battery = Sent.Battery(levelPercent, plugged, noBattery)

internal fun FoundArt.sent(): Sent.Art = Sent.Art(game.value, art.file.path)

internal fun Scraping.sent(news: Option<LabelNews>): Sent.ArtChange {
    val progress = Sent.ArtProgress(done, total, stall)
    return news.fold({ Sent.ArtChange(progress) }) {
        when (it) {
            is FoundArt -> Sent.ArtChange(progress, found = Some(it.sent()))
            is AbsentArt -> Sent.ArtChange(progress, absent = it.games.map(GameId::value))
        }
    }
}

internal fun LabelDownload.sent(game: GameId): Sent.LabelDownload = when (this) {
    is LabelDownload.Running -> Sent.LabelDownload(game.value, running = true, fraction = fraction.getOrElse { -1.0 })
    LabelDownload.Over -> Sent.LabelDownload(game.value, running = false, fraction = -1.0)
}

internal fun ArtVariant.sent(game: Option<GameId>, path: Option<String>, failure: Option<VariantFailure>): Sent.LabelVariant =
    Sent.LabelVariant(game.map { it.value }, region.name, candidate.source, candidate.source.label, path, failure)

internal fun Folder.sent(): Sent.Folder = Sent.Folder(
    uri.value,
    name,
    path.map { it.value },
    place.map { it.volume },
    place.fold({ emptyList() }) { it.folders },
)

internal fun OwnPicture.sent(): Sent.LabelPicture = Sent.LabelPicture(file.path, width, height)

internal fun Link.sent(games: Int, lastAddress: String): Sent.ServerLink = when (this) {
    Link.None -> Sent.ServerLink(Sent.LinkState.NONE, lastAddress)
    is Link.Waiting ->
        Sent.ServerLink(Sent.LinkState.WAITING, address.toString(), !address.secure, pairing.user, pairing.plainPage, pairing.approve)
    is Link.Ended ->
        Sent.ServerLink(
            if (why == PairingEnd.DENIED) Sent.LinkState.DENIED else Sent.LinkState.EXPIRED,
            address.toString(),
            !address.secure,
        )
    is Link.Paired -> {
        val state =
            when (reach) {
                Reach.ANSWERED -> Sent.LinkState.PAIRED
                Reach.UNREACHABLE -> Sent.LinkState.UNREACHABLE
                Reach.REFUSED -> Sent.LinkState.REFUSED
            }
        Sent.ServerLink(state, server.address.toString(), !server.address.secure, games = games)
    }
}
