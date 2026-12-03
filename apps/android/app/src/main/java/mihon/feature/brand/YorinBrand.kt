package mihon.feature.brand

import androidx.compose.foundation.Image
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import eu.kanade.tachiyomi.R

/** The Crescent O palette (brand guide, palette.json) plus the moonlit cream the mark is drawn in. */
object YorinColors {
    val Primary = Color(0xFF1E1F55)
    val Accent = Color(0xFFFFC27A)
    val Night = Color(0xFF0F1030)
    val Light = Color(0xFFF6F1E6)
    val Moon = Color(0xFFF3EAD3)
}

/** The full colour app icon. */
@Composable
fun YorinIcon(modifier: Modifier = Modifier) {
    Image(painter = painterResource(R.drawable.ic_yorin_icon), contentDescription = null, modifier = modifier)
}

/** The outlined "Yorin" wordmark: the O is the ring and the star dots the i, always in the accent. */
@Composable
fun YorinWordmark(color: Color, modifier: Modifier = Modifier) {
    val vector = remember(color) { wordmark(color) }
    Image(imageVector = vector, contentDescription = "Yorin", modifier = modifier)
}

private fun wordmark(color: Color): ImageVector {
    val builder = ImageVector.Builder(
        name = "YorinWordmark",
        defaultWidth = 117.dp,
        defaultHeight = 40.dp,
        viewportWidth = 230.4f,
        viewportHeight = 79f,
    )
    builder.addGroup(translationX = 1.8f, translationY = 74f)
    WORDMARK_LETTERS.forEachIndexed { index, d ->
        // Only the O is a ring; the other letters overlap their own strokes and need non-zero filling.
        val fillType = if (index == RING_INDEX) PathFillType.EvenOdd else PathFillType.NonZero
        builder.addPath(pathData = addPathNodes(d), pathFillType = fillType, fill = SolidColor(color))
    }
    builder.addPath(pathData = addPathNodes(WORDMARK_STAR), fill = SolidColor(YorinColors.Accent))
    builder.clearGroup()
    return builder.build()
}

private const val RING_INDEX = 1

// wordmark.svg from the brand pack, text outlined (Outfit Medium)
private val WORDMARK_LETTERS = listOf(
    "M29.5 -28 2.2 -70H15.5L36.8 -36.5H30.6L51.9 -70H65L37.5 -28ZM27.9 0V-35.2H39.4V0Z",
    "M54.57,-23.47a25.65,25.65 0 1,0 51.31,0a25.65,25.65 0 1,0 -51.31,0Z" +
        "M65.89,-27.54a18.4,18.4 0 1,0 36.8,0a18.4,18.4 0 1,0 -36.8,0Z",
    "M115 0V-48H126V0ZM126 -26.7 122.2 -28.6Q122.2 -37.7 126.25 -43.35Q130.3 -49 138.5 -49Q142.1 -49 145 -47.7" +
        "Q147.9 -46.4 150.4 -43.5L143.2 -36.1Q141.9 -37.5 140.3 -38.1Q138.7 -38.7 136.6 -38.7Q132 -38.7 129 -35.8" +
        "Q126 -32.9 126 -26.7Z",
    "M157.5 0V-48H168.5V0Z",
    "M213.6 0V-27.7Q213.6 -32.5 210.55 -35.6Q207.5 -38.7 202.72 -38.7Q199.47 -38.7 196.99 -37.3Q194.5 -35.9 193.1" +
        " -33.4Q191.7 -30.9 191.7 -27.7L187.4 -30.1Q187.4 -35.6 189.8 -39.85Q192.2 -44.1 196.44 -46.55Q200.68 -49" +
        " 206.04 -49Q211.4 -49 215.6 -46.25Q219.8 -43.5 222.2 -39.15Q224.6 -34.8 224.6 -30.1V0ZM180.7 0V-48H191.7V0Z",
)

private const val WORDMARK_STAR =
    "M163.1,-77.6C165.27,-67.02 165.27,-67.02 175.84,-64.86C165.27,-62.69 165.27,-62.69 163.1,-52.12" +
        "C160.93,-62.69 160.93,-62.69 150.36,-64.86C160.93,-67.02 160.93,-67.02 163.1,-77.6Z"
