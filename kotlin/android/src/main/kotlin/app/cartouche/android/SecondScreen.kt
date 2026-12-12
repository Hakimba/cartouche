// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android

import android.app.Activity
import android.app.Presentation
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import android.widget.ImageView
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.firstOrNone
import arrow.core.getOrNone
import arrow.core.toOption
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.roundToInt
import kotlin.time.Duration

/**
 * The lower display of a dual-screen handheld, such as the AYN Thor's. Godot has one window, on the main display: this
 * one is a presentation holding a surface, and each frame Godot renders for it is copied onto it ([draw]). A touch on it
 * gives its display the focus, so it hands the controller's presses on to Godot's activity. [changed] tells the surface's
 * size and its display's density, or none once it is gone; [touched] the fingers that changed on it ([touchesOf]). While a
 * game starts, its display can be covered ([cover]). Main thread only, but [draw].
 */
internal class SecondScreen(
    private val scope: CoroutineScope,
    private val changed: (Option<Sent.SurfaceSize>) -> Unit,
    private val touched: (List<Sent.Touch>) -> Unit,
) : SurfaceHolder.Callback {
    private class Frame(val pixels: ByteArray, val width: Int, val height: Int)

    private var shown: Option<Presentation> = None

    // What covers the display while a game is played ([cover]): its window, its picture to free, and its number.
    private class Cover(val manager: WindowManager, val view: View, val image: Option<Bitmap>, val number: Int)

    private var covered: Option<Cover> = None
    private var covers = 0

    // The timer taking a black cover away.
    private var uncovering: Option<Job> = None

    // The number of the cover up as Cartouche came back, 0 for none: the first frame drawn then takes it away.
    @Volatile private var back = 0

    private var watched: Option<Pair<DisplayManager, DisplayManager.DisplayListener>> = None

    // Held while a frame is drawn, so the surface is never let go under it.
    private val lock = Any()

    @Volatile private var surface: Option<Surface> = None

    /** The newest frame not drawn yet: Godot never waits for the copy, and a frame drawn late is skipped. */
    private val waiting = AtomicReference<Option<Frame>>(None)

    /** The last frame drawn. */
    private val last = AtomicReference<Option<Frame>>(None)

    // Used by the drawing coroutine alone.
    private var bitmap: Option<Bitmap> = None

    /** Whether [cover] put something over the lower display, not taken away yet. */
    val isCovered: Boolean get() = covered.isSome()

    private val drawing = Dispatchers.Default.limitedParallelism(1)
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private var drawn = 0
    private var drawingNanos = 0L

    /** Shows the lower screen on the device's own second screen; lets it go while there is none, or a TV is plugged in. */
    fun show(activity: Activity) {
        val found = lower(activity)
        if (found.isNone()) {
            if (shown.isSome()) hide()
            trace("second screen") { "none" }
            return
        }
        if (shown.isSome()) return
        found.onSome { display ->
            try {
                val presentation = Touched(activity, display, touched)
                presentation.setCancelable(false)
                // Android dismisses it when its display goes: shown again once one comes back ([watch]).
                presentation.setOnDismissListener { shown = shown.filter { it !== presentation } }
                presentation.setContentView(SurfaceView(activity).apply { holder.addCallback(this@SecondScreen) })
                presentation.show()
                // Focusable, it would be given the system's bars like an app's window: the frames take the whole screen.
                presentation.window.toOption().flatMap { it.insetsController.toOption() }.onSome {
                    it.hide(WindowInsets.Type.systemBars())
                    it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                }
                shown = Some(presentation)
                trace("second screen") { "shown on ${display.name}" }
            } catch (e: WindowManager.InvalidDisplayException) {
                trace("second screen") { "not shown: $e" }
            }
        }
    }

    /** Tells [again] each time a display comes or goes, so that the lower screen is shown again or let go. */
    fun watch(context: Context, again: () -> Unit) {
        if (watched.isSome()) return
        context.getSystemService(DisplayManager::class.java).toOption().onSome { manager ->
            val listener =
                object : DisplayManager.DisplayListener {
                    override fun onDisplayAdded(displayId: Int) = again()

                    override fun onDisplayRemoved(displayId: Int) = again()

                    override fun onDisplayChanged(displayId: Int) {}
                }
            manager.registerDisplayListener(listener, Handler(Looper.getMainLooper()))
            watched = Some(manager to listener)
        }
    }

    fun unwatch() {
        watched.onSome { (manager, listener) -> manager.unregisterDisplayListener(listener) }
        watched = None
    }

    /** Lets the lower screen go, and what covers it. */
    fun hide() {
        away()
        leave()
    }

    /** Lets the lower screen go while a game is played, what [cover] put over its display staying. */
    fun away() {
        shown.onSome { it.dismiss() }
        shown = None
        // No frame comes until Cartouche is back: the cover holds its own picture.
        last.set(None)
    }

    /**
     * Covers the lower display as a game starts: with Cartouche's last frame ([still]) until it is back, else black for
     * [time], while the game's emulator starts drawing there. Takes no focus; needs "display over other apps".
     */
    fun cover(context: Context, still: Boolean, time: Duration) {
        lower(context).onSome { cover(context, it, still, time) }
    }

    /** [cover], over [display]. */
    fun cover(context: Context, display: Display, still: Boolean, time: Duration) {
        leave()
        val frame = last.get().filter { still }
        if (still && frame.isNone()) return
        try {
            val window = context.createDisplayContext(display).createWindowContext(LayoutParams.TYPE_APPLICATION_OVERLAY, null)
            window.getSystemService(WindowManager::class.java).toOption().onSome { manager ->
                val image =
                    frame.map { kept ->
                        Bitmap.createBitmap(kept.width, kept.height, Bitmap.Config.ARGB_8888).apply {
                            copyPixelsFromBuffer(ByteBuffer.wrap(kept.pixels))
                        }
                    }
                val view =
                    image.fold({ View(window).apply { setBackgroundColor(Color.BLACK) } }) {
                        ImageView(window).apply {
                            scaleType = ImageView.ScaleType.FIT_XY
                            setImageBitmap(it)
                        }
                    }
                manager.addView(view, coverLayout())
                covers += 1
                covered = Some(Cover(manager, view, image, covers))
                if (!still) uncovering = Some(scope.launch(Dispatchers.Main) { delay(time).also { leave() } })
                trace("second screen") { if (still) "its last frame over the game" else "black for ${time.inWholeMilliseconds} ms" }
            }
        } catch (e: RuntimeException) {
            trace("second screen") { "not covered: $e" }
        }
    }

    /** Takes what [cover] put over the lower display away. */
    fun leave() {
        uncovering.onSome { it.cancel() }
        uncovering = None
        covered.onSome { cover ->
            cover.manager.removeView(cover.view)
            cover.image.onSome { it.recycle() }
        }
        covered = None
        back = 0
    }

    /** Cartouche is back on the screen: the cover up now goes once a frame is drawn over it ([afterFrame]). */
    fun returned() {
        back = covered.fold({ 0 }) { it.number }
    }

    /** A frame is on the screen. Any thread. */
    fun afterFrame() {
        val number = back
        if (number == 0) return
        back = 0
        // Taken away only if still up: a game started meanwhile has a cover of its own.
        scope.launch(Dispatchers.Main) { if (covered.isSome { it.number == number }) leave() }
    }

    /** Copies [pixels], RGBA of [width] × [height], onto the screen, scaled to its size. Any thread. */
    fun draw(pixels: ByteArray, width: Int, height: Int) {
        when {
            pixels.size != width * height * 4 -> trace("second screen") { "${pixels.size} bytes for $width × $height" }
            waiting.getAndSet(Some(Frame(pixels, width, height))).isNone() -> scope.launch(drawing) { drawWaiting() }
        }
    }

    private fun drawWaiting() {
        waiting.getAndSet(None).onSome { frame ->
            val started = System.nanoTime()
            synchronized(lock) {
                surface.filter { it.isValid }.onSome { target ->
                    val image = bitmapOf(frame.width, frame.height)
                    image.copyPixelsFromBuffer(ByteBuffer.wrap(frame.pixels))
                    // The surface can be abandoned before it is said to be destroyed, its display gone.
                    try {
                        val canvas = target.lockHardwareCanvas()
                        canvas.drawBitmap(image, Rect(0, 0, frame.width, frame.height), Rect(0, 0, canvas.width, canvas.height), paint)
                        target.unlockCanvasAndPost(canvas)
                        last.set(Some(frame))
                        afterFrame()
                    } catch (e: IllegalStateException) {
                        trace("second screen") { "not drawn: $e" }
                    } catch (e: IllegalArgumentException) {
                        trace("second screen") { "not drawn: $e" }
                    }
                }
            }
            drawn += 1
            drawingNanos += System.nanoTime() - started
            if (drawn == TRACED_EVERY) {
                trace("second screen") { "$drawn frames drawn in ${drawingNanos / drawn / 1000} µs each" }
                drawn = 0
                drawingNanos = 0
            }
        }
    }

    private fun bitmapOf(width: Int, height: Int): Bitmap = bitmap.filter { it.width == width && it.height == height }.fold({
        Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap = Some(it) }
    }) { it }

    override fun surfaceCreated(holder: SurfaceHolder) {}

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        surface = Some(holder.surface)
        val dpi = shown.fold({ 0 }) { it.resources.displayMetrics.densityDpi }
        changed(Some(Sent.SurfaceSize(width, height, dpi)))
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        synchronized(lock) { surface = None }
        changed(None)
    }

    /**
     * The surface takes no touch: the presentation is told them all. Focused once touched, as Android moves the focus to
     * the display touched last, it hands every key and controller motion on to [owner], where Godot reads them.
     */
    private class Touched(private val owner: Activity, display: Display, private val touched: (List<Sent.Touch>) -> Unit) :
        Presentation(owner, display) {
        override fun onTouchEvent(event: MotionEvent): Boolean {
            touched(touchesOf(event))
            return true
        }

        override fun dispatchKeyEvent(event: KeyEvent): Boolean = owner.dispatchKeyEvent(event)

        override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean = owner.dispatchGenericMotionEvent(event)
    }

    companion object {
        private const val TRACED_EVERY = 120

        // Display.TYPE_INTERNAL: a display built into the device.
        private const val TYPE_INTERNAL = 1

        // Android tells a built-in display from a screen plugged in or cast only by a method it hides: read once. Where
        // it cannot be read, no display is taken as built in.
        private val typeOf = Either.catch { Display::class.java.getMethod("getType") }.getOrNone()

        // Over the whole display, as the games are.
        private fun coverLayout() = LayoutParams(
            LayoutParams.MATCH_PARENT,
            LayoutParams.MATCH_PARENT,
            LayoutParams.TYPE_APPLICATION_OVERLAY,
            LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_LAYOUT_IN_SCREEN or LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.OPAQUE,
        ).apply {
            fitInsetsTypes = 0
            layoutInDisplayCutoutMode = LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }

        /**
         * The device's own second screen: a display for presentations built into it, but the main one. None while a
         * screen is plugged in or cast (a TV), which shows the main one: Cartouche is then on one screen.
         */
        fun lower(context: Context): Option<Display> = others(context).filter { all -> all.all(::builtIn) }.flatMap { it.firstOrNone() }

        /** Whether the device has a second screen of its own, used or not, a TV plugged in or not. */
        fun hasLower(context: Context): Boolean = others(context).isSome { all -> all.any(::builtIn) }

        fun builtIn(display: Display): Boolean = typeOf.flatMap { Either.catch { it.invoke(display) }.getOrNone() }.isSome {
            it ==
                TYPE_INTERNAL
        }

        private fun others(context: Context): Option<List<Display>> = context
            .getSystemService(DisplayManager::class.java)
            .toOption()
            .map { manager ->
                manager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).filter { it.displayId != Display.DEFAULT_DISPLAY }
            }
    }
}

/** A finger pressed or released, or every finger moved; a gesture the system takes back cancels them all. */
internal fun touchesOf(event: MotionEvent): List<Sent.Touch> {
    fun touch(kind: Sent.TouchKind, index: Int) =
        Sent.Touch(kind, event.getPointerId(index), event.getX(index).roundToInt(), event.getY(index).roundToInt())
    val fingers = 0 until event.pointerCount
    return when (event.actionMasked) {
        MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> listOf(touch(Sent.TouchKind.PRESSED, event.actionIndex))
        MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> listOf(touch(Sent.TouchKind.RELEASED, event.actionIndex))
        MotionEvent.ACTION_MOVE -> fingers.map { touch(Sent.TouchKind.MOVED, it) }
        MotionEvent.ACTION_CANCEL -> fingers.map { touch(Sent.TouchKind.CANCELED, it) }
        else -> emptyList()
    }
}
