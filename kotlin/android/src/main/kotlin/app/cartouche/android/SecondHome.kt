// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.app.Activity
import android.app.ActivityManager
import android.app.ActivityOptions
import android.app.role.RoleManager
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.Gravity
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.widget.FrameLayout
import android.widget.ImageView
import arrow.core.toOption

/**
 * Cartouche's own home on a dual-screen device's second screen, while it is the device's home screen: Android shows it
 * there whenever Cartouche draws nothing over it (another app in front, Cartouche starting), instead of the device's.
 * Its icon on black; a touch brings Cartouche back on the main screen. Another home screen chosen meanwhile, it leaves
 * for the device's: Android tells no app of it, so it looks again every [LOOK_MS] while shown.
 */
internal class SecondHome : Activity() {
    private val looks = Handler(Looper.getMainLooper())
    private val look =
        object : Runnable {
            override fun run() {
                if (isHome(this@SecondHome)) looks.postDelayed(this, LOOK_MS) else finishAndRemoveTask()
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val size = (ICON_DP * resources.displayMetrics.density).toInt()
        val icon =
            ImageView(this).apply {
                setImageDrawable(applicationInfo.loadIcon(packageManager))
                contentDescription = applicationInfo.loadLabel(packageManager)
                alpha = ICON_ALPHA
            }
        val home =
            FrameLayout(this).apply {
                setBackgroundColor(Color.BLACK)
                addView(icon, FrameLayout.LayoutParams(size, size, Gravity.CENTER))
                setOnClickListener { if (isHome(this@SecondHome)) bringBack() else finishAndRemoveTask() }
            }
        setContentView(home)
        window.insetsController.toOption().onSome {
            it.hide(WindowInsets.Type.systemBars())
            it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    override fun onResume() {
        super.onResume()
        look.run()
    }

    override fun onPause() {
        super.onPause()
        looks.removeCallbacks(look)
    }

    /** Cartouche in front again, on the main screen. */
    private fun bringBack() {
        packageManager.getLaunchIntentForPackage(packageName).toOption().onSome { launch ->
            val options = ActivityOptions.makeBasic().setLaunchDisplayId(Display.DEFAULT_DISPLAY)
            startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), options.toBundle())
        }
    }

    companion object {
        private const val ICON_DP = 96
        private const val ICON_ALPHA = 0.6f
        private const val LOOK_MS = 2000L

        /**
         * Puts Cartouche's home back on [display] while it is the device's home screen and its own is not there: once
         * Cartouche was stopped (cleared from the recent apps), Android puts the device's back, and brings Cartouche's
         * again only for a press of Home on that screen. Takes it away once another home screen was chosen: Android
         * leaves it where it is.
         */
        fun keep(activity: Activity, display: Display) {
            val shown = homes(activity)
            if (!isHome(activity)) {
                shown.forEach { it.finishAndRemoveTask() }
            } else if (shown.isEmpty()) {
                val options = ActivityOptions.makeBasic().setLaunchDisplayId(display.displayId)
                activity.startActivity(Intent(activity, SecondHome::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), options.toBundle())
            }
        }

        // Cartouche is the device's home screen. Asked of the role rather than resolved: Android 11 and later hide the
        // device's launcher from an intent no query declares, and Cartouche would resolve to itself.
        private fun isHome(activity: Activity): Boolean =
            activity.getSystemService(RoleManager::class.java).toOption().isSome { it.isRoleHeld(RoleManager.ROLE_HOME) }

        // Cartouche's tasks that hold its home.
        private fun homes(activity: Activity): List<ActivityManager.AppTask> {
            val tasks = activity.getSystemService(ActivityManager::class.java).toOption().fold({ emptyList() }) { it.appTasks }
            return tasks.filter { task -> task.taskInfo.baseActivity.toOption().isSome { it.className == SecondHome::class.java.name } }
        }
    }
}
