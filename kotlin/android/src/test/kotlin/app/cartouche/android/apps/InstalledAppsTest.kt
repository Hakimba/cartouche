// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.apps

import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.ResolveInfo
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.nulls.shouldNotBeNull
import io.kotest.matchers.shouldBe
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import java.io.File

@RunWith(RobolectricTestRunner::class)
class InstalledAppsTest {
    private val context = RuntimeEnvironment.getApplication()

    private fun installLaunchable(pkg: String, cls: String, label: String, category: String) {
        val pm = shadowOf(context.packageManager)
        pm.installPackage(
            PackageInfo().apply {
                packageName = pkg
                applicationInfo =
                    ApplicationInfo().apply {
                        packageName = pkg
                        enabled = true
                    }
            },
        )
        val info =
            ResolveInfo().apply {
                activityInfo =
                    ActivityInfo().apply {
                        packageName = pkg
                        name = cls
                        exported = true
                    }
                nonLocalizedLabel = label
            }
        @Suppress("DEPRECATION") // Robolectric helper binding arbitrary Intent queries directly to test ResolveInfo.
        run {
            pm.addResolveInfoForIntent(Intent(Intent.ACTION_MAIN).addCategory(category), info)
            pm.addResolveInfoForIntent(Intent(Intent.ACTION_MAIN).addCategory(category).setPackage(pkg), info)
            pm.addResolveInfoForIntent(Intent(Intent.ACTION_MAIN).addCategory(category).setClassName(pkg, cls), info)
        }
    }

    @Test
    fun `lists both standard launcher and leanback launcher apps and builds launch intents`() {
        installLaunchable("org.example.retro", "org.example.retro.MainActivity", "Retro Emulator", Intent.CATEGORY_LAUNCHER)
        installLaunchable("org.example.tvapp", "org.example.tvapp.TvActivity", "TV Front", Intent.CATEGORY_LEANBACK_LAUNCHER)

        val apps = InstalledApps.launchableApps(context, File(context.cacheDir, "test-app-icons"))
        apps.map { it.packageName } shouldContainExactly listOf("org.example.retro", "org.example.tvapp")

        val leanbackIntent = InstalledApps.launchIntentFor(context, "org.example.tvapp", "org.example.tvapp.TvActivity")
        leanbackIntent.shouldNotBeNull()
        leanbackIntent.component?.packageName shouldBe "org.example.tvapp"
        leanbackIntent.component?.className shouldBe "org.example.tvapp.TvActivity"
        (leanbackIntent.flags and Intent.FLAG_ACTIVITY_NEW_TASK) shouldBe Intent.FLAG_ACTIVITY_NEW_TASK
    }
}
