package mihon.feature.browse.modern

import android.graphics.Bitmap
import androidx.core.graphics.scale
import coil3.size.Size
import coil3.transform.Transformation

/**
 * A heavy blur made once, off the main thread: the image shrinks to [WIDTH] px and gets a few box blur passes. Drawn
 * scaled up it reads as a soft blur, at no cost per frame (no live RenderEffect over a moving layer).
 */
class BlurTransformation : Transformation() {

    override val cacheKey: String = "modern-browse-blur-$WIDTH-$RADIUS"

    override suspend fun transform(input: Bitmap, size: Size): Bitmap {
        val height = (input.height * WIDTH / input.width.coerceAtLeast(1)).coerceAtLeast(1)
        val small = input.scale(WIDTH, height).copy(Bitmap.Config.ARGB_8888, true)
        val pixels = IntArray(WIDTH * height)
        small.getPixels(pixels, 0, WIDTH, 0, 0, WIDTH, height)
        repeat(PASSES) {
            boxBlur(pixels, WIDTH, height, horizontal = true)
            boxBlur(pixels, WIDTH, height, horizontal = false)
        }
        small.setPixels(pixels, 0, WIDTH, 0, 0, WIDTH, height)
        return small
    }

    private fun boxBlur(pixels: IntArray, width: Int, height: Int, horizontal: Boolean) {
        val lines = if (horizontal) height else width
        val length = if (horizontal) width else height
        val line = IntArray(length)
        repeat(lines) { l ->
            fun index(i: Int) = if (horizontal) l * width + i else i * width + l
            for (i in 0 until length) line[i] = pixels[index(i)]
            for (i in 0 until length) {
                var a = 0
                var r = 0
                var g = 0
                var b = 0
                var count = 0
                for (k in -RADIUS..RADIUS) {
                    val c = line[(i + k).coerceIn(0, length - 1)]
                    a += c ushr 24
                    r += (c shr 16) and 0xFF
                    g += (c shr 8) and 0xFF
                    b += c and 0xFF
                    count++
                }
                pixels[index(i)] = (a / count shl 24) or (r / count shl 16) or (g / count shl 8) or (b / count)
            }
        }
    }

    companion object {
        private const val WIDTH = 36
        private const val RADIUS = 2
        private const val PASSES = 2

        /** What to decode before blurring: anything bigger is wasted. */
        const val SAMPLE_SIZE = 96
    }
}
