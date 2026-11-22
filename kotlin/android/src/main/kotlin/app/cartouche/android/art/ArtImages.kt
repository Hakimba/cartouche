// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.art

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import app.cartouche.core.art.Candidate
import app.cartouche.core.art.LabelCut
import app.cartouche.core.platforms.ArtKind
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.flatMap
import arrow.core.toOption
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.roundToInt

/** Why a downloaded image gives no label. */
internal enum class Unusable {
    /** Not an image Android can read: a page in its place, or an image cut short. */
    NOT_AN_IMAGE,

    /** A scan of no shape the label's cut knows. */
    NO_SHAPE,
}

/** A box's face as [ArtImages.face] prints it: for the shelf, and for the close-up when the scan has more pixels than that. */
internal class Face(val shelf: ByteArray, val large: Option<ByteArray>)

/**
 * Turns a downloaded image into what a model's label or a box's face shows: a JPEG of at most [LARGEST] pixels on its longer side
 * (a box's face, brought close, up to [FACE_LARGEST] too), cut to the medium first (the transparent margin removed). A disc is a
 * square covering its face, transparent turned black; a cartridge's front is its label alone, cut by [LabelCut]; a texture is the
 * label as printed.
 */
internal object ArtImages {
    const val LARGEST = 1024

    /** A box's face is read brought close to the screen, its small print included; the shelf shows it at [LARGEST]. */
    const val FACE_LARGEST = 2048

    private const val QUALITY = 90

    /**
     * Four scraper workers could each hold a 64 MB decode: two at a time bound the peak. A variant card the user opens
     * has a gate of its own, as wide as its downloads, so it never waits behind the scraper's queue.
     */
    const val SCRAPER_DECODES = 2

    /** An alpha under this is taken for the margin round a scan. */
    private const val MARGIN_ALPHA = 32

    /** The label [cut] gives of [image], [candidate]'s, decoded from its file under a permit of [decoding]. */
    suspend fun label(image: File, candidate: Candidate, cut: LabelCut, decoding: Semaphore): Either<Unusable, ByteArray> =
        decoding.withPermit {
            decoded(image).toEither { Unusable.NOT_AN_IMAGE }.flatMap { bitmap ->
                try {
                    val medium = opaquePart(bitmap)
                    cut.on(candidate, medium.width(), medium.height()).toEither { Unusable.NO_SHAPE }.map { label ->
                        val part = Rect(label.left, label.top, label.right, label.bottom).apply { offset(medium.left, medium.top) }
                        drawn(bitmap, part, square = cut.kind == ArtKind.Disc, largest = LARGEST)
                    }
                } finally {
                    bitmap.recycle()
                }
            }
        }

    /**
     * A face of a box as [image], a scan of it, prints it: the transparent margin round the scan cut away, so that the
     * picture covers the face edge to edge. The shelf's copy is small, so that a shelf going by decodes little; the
     * close-up's is made only when the scan has more pixels than it.
     */
    suspend fun face(image: File, decoding: Semaphore): Either<Unusable, Face> = decoding.withPermit {
        decoded(image).toEither { Unusable.NOT_AN_IMAGE }.map { bitmap ->
            try {
                val part = opaquePart(bitmap)
                val large = maxOf(part.width(), part.height()) > LARGEST
                Face(
                    drawn(bitmap, part, square = false, largest = LARGEST),
                    if (large) Some(drawn(bitmap, part, square = false, largest = FACE_LARGEST)) else None,
                )
            } finally {
                bitmap.recycle()
            }
        }
    }

    private fun drawn(bitmap: Bitmap, part: Rect, square: Boolean, largest: Int): ByteArray {
        val longest = maxOf(part.width(), part.height())
        val scale = minOf(1f, largest.toFloat() / longest)
        val width = maxOf(1, (part.width() * scale).roundToInt())
        val height = maxOf(1, (part.height() * scale).roundToInt())
        // A disc's face is shown on a square; a cartridge's label and a box's face fill their own rectangle.
        val (labelWidth, labelHeight) = if (square) maxOf(width, height).let { it to it } else width to height
        val label = Bitmap.createBitmap(labelWidth, labelHeight, Bitmap.Config.ARGB_8888)
        try {
            Canvas(label).apply {
                drawColor(Color.BLACK)
                val left = (labelWidth - width) / 2
                val top = (labelHeight - height) / 2
                drawBitmap(bitmap, part, Rect(left, top, left + width, top + height), Paint(Paint.FILTER_BITMAP_FLAG))
            }
            return jpeg(label)
        } finally {
            label.recycle()
        }
    }

    fun jpeg(bitmap: Bitmap): ByteArray =
        ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, QUALITY, it) }.toByteArray()

    /** Halved as often as the longer side stays at least twice [LARGEST]: a decoded image takes 64 MB at most. */
    private fun decoded(image: File): Option<Bitmap> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(image.path, bounds)
        val longest = maxOf(bounds.outWidth, bounds.outHeight)
        val options =
            BitmapFactory.Options().apply {
                inSampleSize = generateSequence(1) { it * 2 }.first { longest / (it * 2) < 2 * LARGEST }
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
        return BitmapFactory.decodeFile(image.path, options).toOption()
    }

    private fun opaquePart(bitmap: Bitmap): Rect {
        val row = IntArray(bitmap.width)
        var left = bitmap.width
        var top = bitmap.height
        var right = -1
        var bottom = -1
        // Plain loops, row by row: a scan has millions of pixels.
        for (y in 0 until bitmap.height) {
            bitmap.getPixels(row, 0, bitmap.width, 0, y, bitmap.width, 1)
            for (x in 0 until bitmap.width) {
                if (Color.alpha(row[x]) >= MARGIN_ALPHA) {
                    left = minOf(left, x)
                    right = maxOf(right, x)
                    top = minOf(top, y)
                    bottom = y
                }
            }
        }
        return if (right < 0) Rect(0, 0, bitmap.width, bitmap.height) else Rect(left, top, right + 1, bottom + 1)
    }
}
