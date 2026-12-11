// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.hardware.display.DisplayManager
import android.view.ViewGroup
import io.kotest.matchers.shouldBe
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowDisplayManager

@RunWith(RobolectricTestRunner::class)
class SecondHomeTest {
    @Test
    fun `a touch on the second screen's home brings Cartouche back on the main screen`() {
        val app = RuntimeEnvironment.getApplication()
        val launcher = ComponentName(app.packageName, "app.cartouche.Launcher")
        val packages = shadowOf(app.packageManager)
        packages.addActivityIfNotPresent(launcher)
        packages.addIntentFilterForActivity(
            launcher,
            IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
        )
        val home = Robolectric.buildActivity(SecondHome::class.java).setup().get()
        home.findViewById<ViewGroup>(android.R.id.content).getChildAt(0).performClick()
        val started = shadowOf(home).nextStartedActivity
        started.component shouldBe launcher
        (started.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0) shouldBe true
    }

    @Test
    fun `while Cartouche is the home screen its home is put back on the second screen, and only then`() {
        val app = RuntimeEnvironment.getApplication()
        val owner = Robolectric.buildActivity(Activity::class.java).setup().get()
        val lower = app.getSystemService(DisplayManager::class.java).getDisplay(ShadowDisplayManager.addDisplay("w400dp-h300dp"))
        SecondHome.keep(owner, lower)
        shadowOf(owner).nextStartedActivity shouldBe null
        val cartouche = ComponentName(app.packageName, "app.cartouche.Home")
        val packages = shadowOf(app.packageManager)
        packages.addActivityIfNotPresent(cartouche)
        packages.addIntentFilterForActivity(
            cartouche,
            IntentFilter(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                addCategory(Intent.CATEGORY_DEFAULT)
            },
        )
        SecondHome.keep(owner, lower)
        shadowOf(owner).nextStartedActivity.component shouldBe ComponentName(app, SecondHome::class.java)
    }
}
