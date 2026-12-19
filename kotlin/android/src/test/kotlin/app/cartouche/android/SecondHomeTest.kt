// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.app.Activity
import android.app.ActivityManager
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.hardware.display.DisplayManager
import android.os.Looper
import android.os.Process
import android.view.ViewGroup
import io.kotest.matchers.shouldBe
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAppTask
import org.robolectric.shadows.ShadowDisplayManager
import org.robolectric.shadows.ShadowRoleManager
import java.time.Duration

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
        ShadowRoleManager.addRoleHolder(RoleManager.ROLE_HOME, app.packageName, Process.myUserHandle())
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
        ShadowRoleManager.addRoleHolder(RoleManager.ROLE_HOME, app.packageName, Process.myUserHandle())
        SecondHome.keep(owner, lower)
        shadowOf(owner).nextStartedActivity.component shouldBe ComponentName(app, SecondHome::class.java)
    }

    @Test
    fun `once another home screen is chosen, Cartouche's home leaves the second screen`() {
        val app = RuntimeEnvironment.getApplication()
        Robolectric.buildActivity(SecondHome::class.java).setup().get().isFinishing shouldBe true
        // Already shown when the other is chosen: untouched, it sees it soon after.
        ShadowRoleManager.addRoleHolder(RoleManager.ROLE_HOME, app.packageName, Process.myUserHandle())
        val shown = Robolectric.buildActivity(SecondHome::class.java).setup().get()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(5))
        shown.isFinishing shouldBe false
        ShadowRoleManager.removeRoleHolder(RoleManager.ROLE_HOME, app.packageName, Process.myUserHandle())
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(3))
        shown.isFinishing shouldBe true
        shadowOf(shown).nextStartedActivity shouldBe null
        val owner = Robolectric.buildActivity(Activity::class.java).setup().get()
        val home = ShadowAppTask.newInstance()
        shadowOf(home).setTaskInfo(ActivityManager.RecentTaskInfo().apply { baseActivity = ComponentName(app, SecondHome::class.java) })
        shadowOf(app.getSystemService(ActivityManager::class.java)).setAppTasks(listOf(home))
        val lower = app.getSystemService(DisplayManager::class.java).getDisplay(ShadowDisplayManager.addDisplay("w400dp-h300dp"))
        SecondHome.keep(owner, lower)
        shadowOf(home).isFinishedAndRemoved shouldBe true
        shadowOf(owner).nextStartedActivity shouldBe null
    }
}
