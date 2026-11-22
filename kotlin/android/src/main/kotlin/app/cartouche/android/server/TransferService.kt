// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import app.cartouche.android.R
import app.cartouche.core.server.Percent
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.getOrElse
import arrow.core.toOption
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/**
 * Keeps Cartouche's process alive while a download runs, the emulator on the screen or not: Android lets a foreground
 * service run on only with a notification it shows as long, here the game downloading, how far, and a button that
 * takes it back. Nothing is shown when a download ends. The service follows the [Transfers] the plugin made ([of]) and
 * stops once no download runs; on Android 15 and later, the time a day Android gives such a service ([onTimeout])
 * pauses the download where it is, and it goes on the next time Cartouche is on the screen.
 */
internal class TransferService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    private var following: Job = Job()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val transfers = of
        if (intent.toOption().isSome { it.action == CANCEL }) transfers.onSome { it.running.onSome { (key, _) -> it.cancel(key) } }
        startForeground(NOTIFICATION, notification(transfers), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        transfers.fold({ stopSelf() }) { followed ->
            following.cancel()
            following =
                scope.launch {
                    val shown = followed.busy.combine(followed.downloads) { busy, _ -> busy to followed.running }
                    shown.distinctUntilChanged().collect { (busy, _) ->
                        if (busy) manager.notify(NOTIFICATION, notification(Some(followed))) else stopSelf()
                    }
                }
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        of.onSome { it.pause() }
        stopSelf()
    }

    override fun onDestroy() {
        scope.cancel()
    }

    private val manager: NotificationManager get() = getSystemService(NotificationManager::class.java)

    private fun notification(transfers: Option<Transfers>): Notification {
        val running = transfers.flatMap { it.running }
        val title = transfers.flatMap { followed -> running.flatMap { followed.title(it.first) } }
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.transfer_channel), NotificationManager.IMPORTANCE_LOW),
        )
        val cancel =
            PendingIntent.getService(
                this,
                0,
                Intent(this, TransferService::class.java).setAction(CANCEL),
                PendingIntent.FLAG_IMMUTABLE,
            )
        val opening =
            packageManager.getLaunchIntentForPackage(packageName).toOption().map {
                PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE)
            }
        return Notification
            .Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title.getOrElse { getString(R.string.transfer_title) })
            .setProgress(Percent.WHOLE.value, running.fold({ 0 }) { it.second.value }, running.isNone())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .apply { opening.onSome(::setContentIntent) }
            .addAction(Notification.Action.Builder(null, getString(R.string.transfer_cancel), cancel).build())
            .build()
    }

    companion object {
        private const val CHANNEL = "downloads"
        private const val NOTIFICATION = 0xCA70
        private const val CANCEL = "app.cartouche.android.CANCEL_DOWNLOAD"

        /**
         * The downloads of the plugin running in this process: Android makes the service itself, so the process is the
         * only way from one to the other. Set by the plugin while it lives.
         */
        @Volatile
        var of: Option<Transfers> = None

        /** Starts the service for [transfers], from the app on the screen (Android refuses it from the background). */
        fun start(context: Context, transfers: Transfers) {
            of = Some(transfers)
            context.startForegroundService(Intent(context, TransferService::class.java))
        }
    }
}
