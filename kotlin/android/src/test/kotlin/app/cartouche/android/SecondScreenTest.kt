// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.hardware.display.DisplayManager
import android.os.Looper
import android.view.MotionEvent
import android.view.MotionEvent.PointerCoords
import android.view.MotionEvent.PointerProperties
import app.cartouche.android.Sent.TouchKind.CANCELED
import app.cartouche.android.Sent.TouchKind.MOVED
import app.cartouche.android.Sent.TouchKind.PRESSED
import app.cartouche.android.Sent.TouchKind.RELEASED
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowDisplayManager
import java.time.Duration
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.milliseconds

@RunWith(RobolectricTestRunner::class)
class SecondScreenTest {
    // Fingers 3 and 7, at the points given, the one acted on at [index].
    private fun event(action: Int, vararg at: Pair<Float, Float>, index: Int = 0): MotionEvent {
        val properties = at.indices.map { PointerProperties().apply { id = if (it == 0) 3 else 7 } }.toTypedArray()
        val coords =
            at
                .map { (x, y) ->
                    PointerCoords().apply {
                        this.x = x
                        this.y = y
                    }
                }.toTypedArray()
        val masked = action or (index shl MotionEvent.ACTION_POINTER_INDEX_SHIFT)
        return MotionEvent.obtain(0, 0, masked, at.size, properties, coords, 0, 0, 1f, 1f, 0, 0, 0, 0)
    }

    private fun told(event: MotionEvent) = touchesOf(event).map { listOf(it.kind, it.finger, it.x, it.y) }

    @Test
    fun `a finger is told pressed and released alone, in whole pixels, by its own id`() {
        told(event(MotionEvent.ACTION_DOWN, 10.4f to 20.6f)) shouldBe listOf(listOf(PRESSED, 3, 10, 21))
        told(event(MotionEvent.ACTION_POINTER_DOWN, 10f to 20f, 300f to 40f, index = 1)) shouldBe listOf(listOf(PRESSED, 7, 300, 40))
        told(event(MotionEvent.ACTION_POINTER_UP, 10f to 20f, 300f to 40f, index = 1)) shouldBe listOf(listOf(RELEASED, 7, 300, 40))
        told(event(MotionEvent.ACTION_UP, 12f to 22f)) shouldBe listOf(listOf(RELEASED, 3, 12, 22))
    }

    @Test
    fun `a move tells every finger down, and a gesture taken back cancels them all`() {
        val moved = told(event(MotionEvent.ACTION_MOVE, 1f to 2f, 3f to 4f))
        moved shouldBe listOf(listOf(MOVED, 3, 1, 2), listOf(MOVED, 7, 3, 4))
        told(event(MotionEvent.ACTION_CANCEL, 1f to 2f, 3f to 4f)) shouldBe listOf(listOf(CANCELED, 3, 1, 2), listOf(CANCELED, 7, 3, 4))
    }

    @Test
    fun `a hover or anything else is no touch`() {
        told(event(MotionEvent.ACTION_HOVER_MOVE, 1f to 2f)) shouldBe emptyList()
    }

    @Test
    fun `a display coming or going is told while watched, and no more after`() {
        val screen = SecondScreen(CoroutineScope(Dispatchers.Unconfined), {}, {})
        var told = 0
        screen.watch(RuntimeEnvironment.getApplication()) { told += 1 }
        val added = ShadowDisplayManager.addDisplay("w400dp-h300dp")
        shadowOf(Looper.getMainLooper()).idle()
        told shouldBe 1
        ShadowDisplayManager.removeDisplay(added)
        shadowOf(Looper.getMainLooper()).idle()
        told shouldBe 2
        screen.unwatch()
        ShadowDisplayManager.addDisplay("w400dp-h300dp")
        shadowOf(Looper.getMainLooper()).idle()
        told shouldBe 2
    }

    @Test
    fun `a game drawing on the lower screen has it black until its time is over, and a cover goes when told`() {
        val context = RuntimeEnvironment.getApplication()
        val lower = context.getSystemService(DisplayManager::class.java).getDisplay(ShadowDisplayManager.addDisplay("w400dp-h300dp"))
        val screen = SecondScreen(CoroutineScope(Dispatchers.Unconfined), {}, {})
        screen.cover(context, lower, still = false, time = 1500.milliseconds)
        screen.isCovered shouldBe true
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(1400))
        screen.isCovered shouldBe true
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(200))
        screen.isCovered shouldBe false
        screen.cover(context, lower, still = false, time = 1500.milliseconds)
        screen.leave()
        screen.isCovered shouldBe false
        // No frame drawn yet: nothing to leave over the display.
        screen.cover(context, lower, still = true, time = 1500.milliseconds)
        screen.isCovered shouldBe false
    }

    @Test
    fun `back from a game, the cover then up goes with the first frame drawn, a newer one stays`() {
        val context = RuntimeEnvironment.getApplication()
        val lower = context.getSystemService(DisplayManager::class.java).getDisplay(ShadowDisplayManager.addDisplay("w400dp-h300dp"))
        val screen = SecondScreen(CoroutineScope(Dispatchers.Unconfined), {}, {})
        screen.cover(context, lower, still = false, time = 1.hours)
        // Still playing: a frame drawn meanwhile leaves it.
        screen.afterFrame()
        shadowOf(Looper.getMainLooper()).idle()
        screen.isCovered shouldBe true
        screen.returned()
        screen.afterFrame()
        shadowOf(Looper.getMainLooper()).idle()
        screen.isCovered shouldBe false
        // A game started before the frame came has a cover of its own.
        screen.cover(context, lower, still = false, time = 1.hours)
        screen.returned()
        screen.cover(context, lower, still = false, time = 1.hours)
        screen.afterFrame()
        shadowOf(Looper.getMainLooper()).idle()
        screen.isCovered shouldBe true
        screen.leave()
    }

    @Test
    fun `a display that is not built into the device is never its lower screen`() {
        val context = RuntimeEnvironment.getApplication()
        val plugged = context.getSystemService(DisplayManager::class.java).getDisplay(ShadowDisplayManager.addDisplay("w400dp-h300dp"))
        SecondScreen.builtIn(plugged) shouldBe false
        SecondScreen.hasLower(context) shouldBe false
        SecondScreen.lower(context).isNone() shouldBe true
    }
}
