// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.app.Activity
import android.app.ActivityManager
import android.app.ActivityOptions
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Bundle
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
 * Its icon on black; a touch brings Cartouche back on the main screen.
 */
internal class SecondHome : Activity() {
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
                setOnClickListener { bringBack() }
            }
        setContentView(home)
        window.insetsController.toOption().onSome {
            it.hide(WindowInsets.Type.systemBars())
            it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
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

        /**
         * Puts Cartouche's home back on [display] while it is the device's home screen and its own is not there: once
         * Cartouche was stopped (cleared from the recent apps), Android puts the device's back, and brings Cartouche's
         * again only for a press of Home on that screen.
         */
        fun keep(activity: Activity, display: Display) {
            if (isHome(activity) && !shows(activity)) {
                val options = ActivityOptions.makeBasic().setLaunchDisplayId(display.displayId)
                activity.startActivity(Intent(activity, SecondHome::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), options.toBundle())
            }
        }

        // Cartouche is the device's home screen.
        private fun isHome(activity: Activity): Boolean {
            val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val found = activity.packageManager.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY).toOption()
            return found.isSome { it.activityInfo.packageName == activity.packageName }
        }

        // One of Cartouche's tasks holds its home already.
        private fun shows(activity: Activity): Boolean {
            val tasks = activity.getSystemService(ActivityManager::class.java).toOption().fold({ emptyList() }) { it.appTasks }
            return tasks.any { task -> task.taskInfo.baseActivity.toOption().isSome { it.className == SecondHome::class.java.name } }
        }
    }
}
