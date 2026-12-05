package eu.kanade.presentation.player

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.Glass
import eu.kanade.presentation.components.GlassTheme
import eu.kanade.presentation.components.glassPanel
import eu.kanade.tachiyomi.ui.player.DeadEnd
import eu.kanade.tachiyomi.ui.player.PlayerEpisode
import eu.kanade.tachiyomi.ui.player.PlayerGestures
import eu.kanade.tachiyomi.ui.player.PlayerNotice
import eu.kanade.tachiyomi.ui.player.PlayerToast
import eu.kanade.tachiyomi.ui.player.ResumePrompt
import eu.kanade.tachiyomi.ui.player.SubtitleOutline
import eu.kanade.tachiyomi.ui.player.SubtitleStyle
import eu.kanade.tachiyomi.ui.player.SubtitleWeight
import eu.kanade.tachiyomi.ui.player.UpNext
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleCue
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.roundedfilled.FastForward
import mihon.icons.materialsymbols.roundedfilled.SkipNext
import mihon.icons.materialsymbols.roundedfilled.Warning
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/**
 * Our own subtitle renderer, for files and embedded tracks alike: bottom cues above the controls (lifted by the
 * style's vertical position), `{\an8}`-style cues at the top. [scale] shrinks text on the small portrait video.
 */
@Composable
fun BoxScope.SubtitleOverlay(
    cues: List<SubtitleCue>,
    style: SubtitleStyle,
    scale: Float,
    bottomInset: Dp,
) {
    if (cues.isEmpty()) return
    BoxWithConstraints(Modifier.matchParentSize()) {
        val lift = maxHeight * (style.verticalPercent / 100f)
        val (top, bottom) = cues.partition { it.top }
        if (top.isNotEmpty()) {
            SubtitleBlock(top, style, scale, Modifier.align(Alignment.TopCenter).padding(top = 24.dp))
        }
        if (bottom.isNotEmpty()) {
            SubtitleBlock(
                bottom,
                style,
                scale,
                Modifier.align(Alignment.BottomCenter).padding(
                    bottom =
                    bottomInset + lift,
                ),
            )
        }
    }
}

/** Lines drawn with [style]; also the style sheet's live preview. */
@Composable
fun SubtitleBlock(cues: List<SubtitleCue>, style: SubtitleStyle, scale: Float, modifier: Modifier = Modifier) {
    val fontSize = (18 * style.sizePercent / 100f * scale).sp
    val weight = when (style.weight) {
        SubtitleWeight.REGULAR -> FontWeight.Normal
        SubtitleWeight.MEDIUM -> FontWeight.Medium
        SubtitleWeight.BOLD -> FontWeight.Bold
    }
    val base = TextStyle(
        color = Color(style.color),
        fontSize = fontSize,
        fontWeight = weight,
        textAlign = TextAlign.Center,
        lineHeight = fontSize * 1.2f,
        shadow = when (style.outline) {
            SubtitleOutline.SOFT -> Shadow(Color.Black, blurRadius = 6f)
            SubtitleOutline.SHADOW -> Shadow(
                Color.Black.copy(alpha = 0.9f),
                offset = Offset(2.5f, 2.5f),
                blurRadius = 1f,
            )
            else -> null
        },
    )
    val box = style.backgroundOpacity > 0
    Column(modifier = modifier.padding(horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        cues.forEach { cue ->
            val text = styled(cue.text)
            val lineModifier = if (box) {
                Modifier
                    .padding(vertical = 1.dp)
                    .background(Color.Black.copy(alpha = style.backgroundOpacity / 100f), RoundedCornerShape(4.dp))
                    .padding(horizontal = 6.dp, vertical = 2.dp)
            } else {
                Modifier
            }
            Box(lineModifier, contentAlignment = Alignment.Center) {
                if (style.outline == SubtitleOutline.OUTLINE) {
                    Text(
                        text = text,
                        style = base.copy(
                            color = Color.Black,
                            drawStyle = Stroke(
                                width = with(LocalDensity.current) {
                                    3.dp.toPx()
                                },
                                join = StrokeJoin.Round,
                            ),
                        ),
                    )
                }
                Text(text = text, style = base)
            }
        }
    }
}

/** Renders the `<i>` and `<b>` markup [mihon.feature.media.core.SubtitleParser] keeps. */
fun styled(text: String): AnnotatedString = buildAnnotatedString {
    var italic = 0
    var bold = 0
    var index = 0
    while (index < text.length) {
        val tag = listOf("<i>", "</i>", "<b>", "</b>").firstOrNull { text.startsWith(it, index, ignoreCase = true) }
        if (tag != null) {
            when (tag) {
                "<i>" -> italic++
                "</i>" -> italic = maxOf(0, italic - 1)
                "<b>" -> bold++
                "</b>" -> bold = maxOf(0, bold - 1)
            }
            index += tag.length
            continue
        }
        val style = SpanStyle(
            fontStyle = if (italic > 0) FontStyle.Italic else null,
            fontWeight = if (bold > 0) FontWeight.Bold else null,
        )
        pushStyle(style)
        append(text[index])
        pop()
        index++
    }
}

@Composable
fun SkipPill(segment: SkipSegment, onSkip: () -> Unit, modifier: Modifier = Modifier) {
    val label = stringResource(
        when (segment.type) {
            SkipType.RECAP -> MR.strings.player_skip_recap
            SkipType.ED, SkipType.MIXED_ED -> MR.strings.player_skip_ending
            SkipType.OP, SkipType.MIXED_OP -> MR.strings.player_skip_opening
        },
    )
    WhitePill(label, MaterialSymbols.RoundedFilled.FastForward, onSkip, modifier)
}

@Composable
fun NextEpisodePill(onClick: () -> Unit, modifier: Modifier = Modifier) {
    WhitePill(
        stringResource(MR.strings.player_next_episode_pill),
        MaterialSymbols.RoundedFilled.SkipNext,
        onClick,
        modifier,
    )
}

/** iOS: a white capsule with a black label and symbol, lifted by a soft shadow. */
@Composable
private fun WhitePill(text: String, icon: ImageVector, onClick: () -> Unit, modifier: Modifier) {
    Row(
        modifier = modifier
            .shadow(8.dp, RoundedCornerShape(50))
            .clip(RoundedCornerShape(50))
            .background(Color.White)
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(icon, contentDescription = null, tint = Color.Black, modifier = Modifier.size(18.dp))
        Text(text = text, color = Color.Black, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
    }
}

@Composable
fun ResumePill(prompt: ResumePrompt, onStartOver: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .readerGlass(RoundedCornerShape(50))
            .padding(start = 14.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(MR.strings.player_resumed_at, PlayerGestures.formatTime(prompt.positionMs)),
            fontSize = 13.sp,
            color = Color.White.copy(alpha = 0.85f),
        )
        Text(
            text = stringResource(MR.strings.player_start_over),
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            modifier = Modifier
                .clip(RoundedCornerShape(50))
                .clickable(onClick = onStartOver)
                .padding(horizontal = 10.dp, vertical = 9.dp),
        )
    }
}

/** "Up next in 5" with the next episode's still, Play now and Cancel. */
@Composable
fun UpNextCard(
    upNext: UpNext,
    fallbackStill: String?,
    onPlay: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .widthIn(max = 420.dp)
            .readerGlass(RoundedCornerShape(20.dp), tint = 0.55f)
            .padding(14.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        EpisodeStill(upNext.episode, fallbackStill, Modifier.width(150.dp))
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(MR.strings.player_up_next_in, upNext.countdown ?: 0),
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White.copy(alpha = 0.7f),
            )
            Text(
                text = episodeLine(upNext.episode),
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CardButton(stringResource(MR.strings.player_play_now), primary = true, small = true, onClick = onPlay)
                CardButton(stringResource(MR.strings.action_cancel), primary = false, small = true, onClick = onCancel)
            }
        }
    }
}

/** When nothing would play: what happened, and the ways out. */
@Composable
fun DeadEndCard(
    deadEnd: DeadEnd,
    showSources: Boolean,
    onRetry: () -> Unit,
    onPickSource: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .widthIn(max = 360.dp)
            .readerGlass(RoundedCornerShape(22.dp), tint = 0.55f)
            .padding(22.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(
            MaterialSymbols.RoundedFilled.Warning,
            contentDescription = null,
            tint = Color(0xFFFFD60A),
            modifier = Modifier.size(34.dp),
        )
        Text(
            stringResource(MR.strings.player_dead_end_title),
            fontWeight = FontWeight.SemiBold,
            fontSize = 17.sp,
            color = Color.White,
        )
        Text(
            text = stringResource(MR.strings.player_dead_end_body, deadEnd.triedCount, deadEnd.message),
            color = Color.White.copy(alpha = 0.75f),
            fontSize = 13.sp,
            textAlign = TextAlign.Center,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            CardButton(stringResource(MR.strings.player_try_again), primary = true, onClick = onRetry)
            if (showSources) {
                CardButton(
                    stringResource(MR.strings.player_sources),
                    primary = false,
                    onClick = onPickSource,
                )
            }
            CardButton(stringResource(MR.strings.player_close), primary = false, onClick = onBack)
        }
    }
}

/** iOS bordered-prominent (white) or bordered (light fill) button. */
@Composable
private fun CardButton(text: String, primary: Boolean, small: Boolean = false, onClick: () -> Unit) {
    Text(
        text = text,
        color = if (primary) Color.Black else Color.White,
        fontWeight = FontWeight.SemiBold,
        fontSize = if (small) 13.sp else 15.sp,
        modifier = Modifier
            .clip(RoundedCornerShape(if (small) 8.dp else 10.dp))
            .background(if (primary) Color.White else Color.White.copy(alpha = 0.18f))
            .clickable(onClick = onClick)
            .padding(horizontal = if (small) 12.dp else 16.dp, vertical = if (small) 6.dp else 9.dp),
    )
}

/** iOS `ReaderToast`: a short message on dark glass; "Skipped intro · Undo" after an auto-skip. */
@Composable
fun PlayerToastView(toast: PlayerToast?, onUndo: () -> Unit, modifier: Modifier = Modifier) {
    AnimatedVisibility(visible = toast != null, enter = fadeIn(), exit = fadeOut(), modifier = modifier) {
        val text = when (toast) {
            is PlayerToast.TryingNext -> stringResource(MR.strings.player_trying_next, toast.label)
            PlayerToast.P2PRetrying -> stringResource(MR.strings.player_p2p_retrying)
            is PlayerToast.P2PNext -> stringResource(MR.strings.player_p2p_next, toast.provider)
            is PlayerToast.Skipped -> stringResource(
                when (toast.type) {
                    SkipType.RECAP -> MR.strings.player_skipped_recap
                    SkipType.ED, SkipType.MIXED_ED -> MR.strings.player_skipped_ending
                    SkipType.OP, SkipType.MIXED_OP -> MR.strings.player_skipped_opening
                },
            )
            PlayerToast.SubtitleFailed -> stringResource(MR.strings.player_subtitle_failed)
            PlayerToast.NoOtherKind -> stringResource(MR.strings.player_no_other_kind)
            is PlayerToast.SourceNotFound -> stringResource(
                MR.strings.media_watch_not_found,
                toast.tried,
                toast.current,
            )
            is PlayerToast.SourceNeedsChoice -> stringResource(MR.strings.player_source_needs_choice, toast.tried)
            is PlayerToast.KindFallback -> stringResource(
                MR.strings.player_kind_fallback,
                stringResource(if (toast.wanted == StreamKind.DUB) MR.strings.player_dub else MR.strings.player_sub),
                stringResource(if (toast.playing == StreamKind.DUB) MR.strings.player_dub else MR.strings.player_sub),
            )
            PlayerToast.SleepStopped -> stringResource(MR.strings.player_sleep_stopped)
            null -> ""
        }
        val undo = (toast as? PlayerToast.Skipped)?.segment != null
        Row(
            modifier = Modifier
                .readerGlass(RoundedCornerShape(50))
                .padding(start = 14.dp, end = if (undo) 4.dp else 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = text,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 2,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(vertical = 8.dp),
            )
            if (undo) {
                Text(" · ", color = Color.White.copy(alpha = 0.6f), fontSize = 13.sp)
                Text(
                    text = stringResource(MR.strings.player_undo),
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .clickable(onClick = onUndo)
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                )
            }
        }
    }
}

/** A caller's notice (a tracker update with Undo, a failure with Retry); tapping the text closes it. */
@Composable
fun PlayerNoticeView(
    notice: PlayerNotice?,
    onAction: (PlayerNotice) -> Unit,
    onDismiss: (PlayerNotice) -> Unit,
    modifier: Modifier = Modifier,
) {
    AnimatedVisibility(visible = notice != null, enter = fadeIn(), exit = fadeOut(), modifier = modifier) {
        val current = notice ?: return@AnimatedVisibility
        run {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .readerGlass(RoundedCornerShape(50))
                    .padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
            ) {
                if (current.error) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(Color(0xFFFF453A)))
                    Spacer(Modifier.width(8.dp))
                }
                Text(
                    text = current.text,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .widthIn(max = 320.dp)
                        .clickable { onDismiss(current) }
                        .padding(vertical = 4.dp),
                )
                val action = current.action
                if (action != null) {
                    Text(
                        text = action,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        modifier = Modifier
                            .padding(start = 6.dp)
                            .clip(RoundedCornerShape(50))
                            .clickable { onAction(current) }
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                    )
                } else {
                    Spacer(Modifier.width(8.dp))
                }
            }
        }
    }
}

/** The double-tap ripple on one side with the running total ("+30 s"). */
@Composable
fun BoxScope.SeekRipple(side: Int, totalSeconds: Int, tick: Int) {
    AnimatedVisibility(
        visible = side != 0,
        enter = fadeIn(),
        exit = fadeOut(),
        modifier = Modifier
            .align(if (side < 0) Alignment.CenterStart else Alignment.CenterEnd)
            .fillMaxHeight()
            .fillMaxWidth(0.4f),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clip(
                    if (side < 0) {
                        RoundedCornerShape(topEndPercent = 50, bottomEndPercent = 50)
                    } else {
                        RoundedCornerShape(topStartPercent = 50, bottomStartPercent = 50)
                    },
                )
                .background(Color.White.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center,
        ) {
            val sign = if (side < 0) "−" else "+"
            androidx.compose.runtime.key(tick) {
                AnimatedVisibility(visible = true, enter = scaleIn(initialScale = 0.8f) + fadeIn(), exit = scaleOut()) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(if (side < 0) "«" else "»", color = Color.White, fontSize = 28.sp)
                        Text(
                            text = "$sign${stringResource(MR.strings.player_seconds, totalSeconds)}",
                            color = Color.White,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
        }
    }
}

/** Brightness or volume level while dragging; volume past 100% shows in orange. */
@Composable
fun LevelHud(label: String, level: Float, max: Float, modifier: Modifier = Modifier) {
    GlassTheme {
        Column(
            modifier = modifier
                .glassPanel(RoundedCornerShape(16.dp), shadow = 4.dp)
                .padding(horizontal = 14.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("$label ${(level * 100).toInt()}%", fontSize = 13.sp)
            Spacer(Modifier.height(6.dp))
            Box(
                Modifier
                    .width(140.dp)
                    .height(4.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.2f)),
            ) {
                Box(
                    Modifier
                        .fillMaxHeight()
                        .fillMaxWidth((level / max).coerceIn(0f, 1f))
                        .background(if (level > 1f) Color(0xFFFF9F0A) else Color.White),
                )
            }
        }
    }
}

/** The seek bar's scrub bubble: the episode still (no per-frame thumbnails) and the target time. */
@Composable
fun ScrubPreview(still: String?, timeMs: Long, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.readerGlass(RoundedCornerShape(12.dp)),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (still != null) {
            AsyncImage(
                model = still,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f),
            )
        }
        Text(
            PlayerGestures.formatTime(timeMs),
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            style = TextStyle(fontFeatureSettings = "tnum"),
            color = Color.White,
            modifier = Modifier.padding(vertical = 4.dp),
        )
    }
}

@Composable
fun ScrubBubble(targetMs: Long, deltaMs: Long, still: String?, modifier: Modifier = Modifier) {
    GlassTheme {
        Column(
            modifier = modifier
                .glassPanel(RoundedCornerShape(16.dp), shadow = 4.dp)
                .padding(bottom = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (still != null) {
                AsyncImage(
                    model = still,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.width(176.dp).aspectRatio(16f / 9f),
                )
                Spacer(Modifier.height(6.dp))
            } else {
                Spacer(Modifier.height(10.dp).width(96.dp))
            }
            Text(PlayerGestures.formatTime(targetMs), fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
            val sign = if (deltaMs >= 0) "+" else ""
            Text("$sign${PlayerGestures.formatTime(deltaMs)}", fontSize = 12.sp, color = Glass.Secondary)
        }
    }
}

@Composable
fun BoostBadge(modifier: Modifier = Modifier) {
    GlassTheme {
        Text(
            text = "2× »",
            fontWeight = FontWeight.SemiBold,
            modifier = modifier
                .glassPanel(RoundedCornerShape(50), shadow = 4.dp)
                .padding(horizontal = 14.dp, vertical = 6.dp),
        )
    }
}

/**
 * iOS `PlayerEpisodeStill`: a 16:9 still with the saved progress along its bottom. Without a still from the
 * source the show's backdrop or poster stands in, dimmed with the episode number, so a row is never blank.
 */
@Composable
fun EpisodeStill(episode: PlayerEpisode, fallback: String?, modifier: Modifier = Modifier) {
    val primary = MaterialTheme.colorScheme.primary
    Box(
        modifier = modifier
            .aspectRatio(16f / 9f)
            .clip(RoundedCornerShape(8.dp))
            .background(Color.White.copy(alpha = 0.08f)),
        contentAlignment = Alignment.Center,
    ) {
        val image = episode.still ?: fallback
        if (image != null) {
            AsyncImage(
                model = image,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        }
        if (episode.still == null) {
            if (image != null) Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.4f)))
            Text(
                formatNumber(episode.number),
                fontWeight = FontWeight.Bold,
                fontSize = 17.sp,
                color = Color.White.copy(alpha = if (image != null) 0.9f else 0.35f),
            )
        }
        if (episode.durationMs > 0 && episode.positionMs > 0 && !episode.seen) {
            Box(
                Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth((episode.positionMs.toFloat() / episode.durationMs).coerceIn(0f, 1f))
                    .height(3.dp)
                    .background(primary),
            )
        }
    }
}
