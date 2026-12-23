package com.harshviit.systemwidedsp.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.harshviit.systemwidedsp.dsp.BiquadMath
import com.harshviit.systemwidedsp.dsp.PEQBand
import com.harshviit.systemwidedsp.ui.theme.DSPColors
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln

private const val MIN_FREQ = 20.0
private const val MAX_FREQ = 20_000.0
private const val MIN_DB = -24.0
private const val MAX_DB = 24.0

/**
 * Interactive logarithmic Parametric EQ curve.
 * - When `locked` is true (default), NO drag handler is attached so vertical
 *   scrolling passes straight through to the parent LazyColumn.
 * - When `locked` is false, dragging ONLY engages if the touch starts directly
 *   on a band knob (tight 22.dp hit radius). Swipes on empty graph space still
 *   scroll the page smoothly without accidentally moving any band.
 */
@Composable
fun EQCurveCanvas(
    bands: List<PEQBand>,
    selectedBandId: Int?,
    locked: Boolean,
    enabled: Boolean,
    sampleRate: Double = 48_000.0,
    onSelectBand: (Int) -> Unit,
    onDragBand: (id: Int, freqHz: Double, gainDB: Double) -> Unit,
    onDragStart: () -> Unit,
    modifier: Modifier = Modifier
) {
    val textMeasurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val currentBands by rememberUpdatedState(bands)
    var draggingBandId by remember { mutableStateOf<Int?>(null) }

    val plotLeftPx = with(density) { 28.dp.toPx() }
    val plotRightPadPx = with(density) { 10.dp.toPx() }
    val plotTopPx = with(density) { 10.dp.toPx() }
    val plotBottomPadPx = with(density) { 20.dp.toPx() }
    val knobHitRadiusPx = with(density) { 22.dp.toPx() }

    val gridFreqs = remember { listOf(20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0, 20000.0) }
    val gridLabels = remember { listOf("20", "50", "100", "200", "500", "1k", "2k", "5k", "10k", "20k") }
    val dbLines = remember { listOf(24.0, 12.0, 0.0, -12.0, -24.0) }

    val logRatio = remember { ln(MAX_FREQ / MIN_FREQ) }

    fun freqToX(freq: Double, width: Float): Float {
        val t = (ln(freq.coerceIn(MIN_FREQ, MAX_FREQ) / MIN_FREQ) / logRatio).toFloat()
        return t * width
    }

    fun xToFreq(x: Float, width: Float): Double {
        val t = (x / width).coerceIn(0f, 1f).toDouble()
        return MIN_FREQ * exp(t * logRatio)
    }

    fun dbToY(db: Double, height: Float): Float {
        val t = ((MAX_DB - db.coerceIn(MIN_DB, MAX_DB)) / (MAX_DB - MIN_DB)).toFloat()
        return t * height
    }

    fun yToDb(y: Float, height: Float): Double {
        val t = (y / height).coerceIn(0f, 1f).toDouble()
        return MAX_DB - t * (MAX_DB - MIN_DB)
    }

    // Strict knob-only drag: never consumes events unless touch begins directly on a knob.
    val dragModifier = if (!locked && enabled) {
        Modifier.pointerInput(locked, enabled) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val plotW = (size.width - plotLeftPx - plotRightPadPx).coerceAtLeast(1f)
                val plotH = (size.height - plotTopPx - plotBottomPadPx).coerceAtLeast(1f)

                val hitBand = currentBands.minByOrNull { band ->
                    val bx = plotLeftPx + freqToX(band.frequency, plotW)
                    val by = plotTopPx + dbToY(band.gainDB, plotH)
                    hypot(down.position.x - bx, down.position.y - by)
                }?.takeIf { band ->
                    val bx = plotLeftPx + freqToX(band.frequency, plotW)
                    val by = plotTopPx + dbToY(band.gainDB, plotH)
                    hypot(down.position.x - bx, down.position.y - by) <= knobHitRadiusPx
                }

                // Touch didn't start on a knob -> let parent LazyColumn handle scroll!
                if (hitBand == null) return@awaitEachGesture

                onDragStart()
                draggingBandId = hitBand.id
                onSelectBand(hitBand.id)

                drag(down.id) { change ->
                    change.consume()
                    val newFreq = xToFreq(change.position.x - plotLeftPx, plotW)
                    val newGain = yToDb(change.position.y - plotTopPx, plotH)
                    onDragBand(hitBand.id, newFreq, newGain)
                }

                draggingBandId = null
            }
        }
    } else {
        Modifier
    }

    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(210.dp)
            .pointerInput(Unit) {
                detectTapGestures { pos ->
                    val plotW = (size.width - plotLeftPx - plotRightPadPx).coerceAtLeast(1f)
                    val plotH = (size.height - plotTopPx - plotBottomPadPx).coerceAtLeast(1f)
                    val nearest = currentBands.minByOrNull { band ->
                        val bx = plotLeftPx + freqToX(band.frequency, plotW)
                        val by = plotTopPx + dbToY(band.gainDB, plotH)
                        hypot(pos.x - bx, pos.y - by)
                    }
                    if (nearest != null) {
                        val bx = plotLeftPx + freqToX(nearest.frequency, plotW)
                        val by = plotTopPx + dbToY(nearest.gainDB, plotH)
                        if (hypot(pos.x - bx, pos.y - by) <= knobHitRadiusPx * 1.2f) {
                            onSelectBand(nearest.id)
                        }
                    }
                }
            }
            .then(dragModifier)
    ) {
        val plotLeft = plotLeftPx
        val plotRight = size.width - plotRightPadPx
        val plotTop = plotTopPx
        val plotBottom = size.height - plotBottomPadPx
        val plotW = (plotRight - plotLeft).coerceAtLeast(1f)
        val plotH = (plotBottom - plotTop).coerceAtLeast(1f)

        val labelStyle = TextStyle(color = DSPColors.TextSecondary.copy(alpha = 0.72f), fontSize = 9.sp)

        // Vertical frequency grid lines
        gridFreqs.forEachIndexed { idx, freq ->
            val x = plotLeft + freqToX(freq, plotW)
            drawLine(
                color = Color.White.copy(alpha = 0.08f),
                start = Offset(x, plotTop),
                end = Offset(x, plotBottom),
                strokeWidth = 1f
            )
            if (idx in listOf(0, 2, 4, 5, 6, 8, 9)) {
                val measured = textMeasurer.measure(gridLabels[idx], style = labelStyle)
                drawText(
                    textLayoutResult = measured,
                    topLeft = Offset(x - measured.size.width / 2f, plotBottom + 4.dp.toPx())
                )
            }
        }

        // Horizontal dB lines
        dbLines.forEach { db ->
            val y = plotTop + dbToY(db, plotH)
            drawLine(
                color = if (db == 0.0) Color.White.copy(alpha = 0.22f) else Color.White.copy(alpha = 0.07f),
                start = Offset(plotLeft, y),
                end = Offset(plotRight, y),
                strokeWidth = if (db == 0.0) 1.4f else 1f
            )
            val label = if (db > 0) "+${db.toInt()}" else "${db.toInt()}"
            val measured = textMeasurer.measure(label, style = labelStyle)
            drawText(
                textLayoutResult = measured,
                topLeft = Offset(2.dp.toPx(), y - measured.size.height / 2f)
            )
        }

        // Sample & draw composite curve
        val samples = 140
        val zeroY = plotTop + dbToY(0.0, plotH)
        val curvePath = Path()
        val fillPath = Path()

        for (i in 0..samples) {
            val t = i.toDouble() / samples
            val freq = MIN_FREQ * exp(t * logRatio)
            val mag = if (enabled) BiquadMath.magnitudeDB(freq, sampleRate, bands) else 0.0
            val x = plotLeft + (t * plotW).toFloat()
            val y = plotTop + dbToY(mag, plotH)
            if (i == 0) {
                curvePath.moveTo(x, y)
                fillPath.moveTo(x, zeroY)
                fillPath.lineTo(x, y)
            } else {
                curvePath.lineTo(x, y)
                fillPath.lineTo(x, y)
            }
        }
        fillPath.lineTo(plotRight, zeroY)
        fillPath.close()

        val activeColor = if (enabled) DSPColors.LimeAccent else DSPColors.TextSecondary.copy(alpha = 0.35f)
        drawPath(
            path = fillPath,
            brush = Brush.verticalGradient(
                colors = listOf(activeColor.copy(alpha = 0.16f), Color.Transparent),
                startY = plotTop,
                endY = plotBottom
            )
        )

        drawPath(
            path = curvePath,
            color = activeColor.copy(alpha = 0.28f),
            style = Stroke(width = 7f, cap = StrokeCap.Round)
        )
        drawPath(
            path = curvePath,
            color = activeColor,
            style = Stroke(width = 2.8f, cap = StrokeCap.Round)
        )

        // Draw crisp nodes
        bands.forEach { band ->
            val x = plotLeft + freqToX(band.frequency, plotW)
            val y = plotTop + dbToY(band.gainDB, plotH)
            val isSelected = band.id == selectedBandId
            val isDragging = band.id == draggingBandId
            val nodeRadius = when {
                isDragging -> 10.dp.toPx()
                isSelected -> 8.5.dp.toPx()
                else -> 6.dp.toPx()
            }
            val nodeColor = when {
                !band.enabled -> DSPColors.TextSecondary.copy(alpha = 0.35f)
                isSelected -> DSPColors.LimeAccent
                locked -> Color.White.copy(alpha = 0.72f)
                else -> Color.White.copy(alpha = 0.92f)
            }

            if (isSelected || isDragging) {
                drawCircle(
                    color = nodeColor.copy(alpha = if (isDragging) 0.35f else 0.22f),
                    radius = nodeRadius + 5.dp.toPx(),
                    center = Offset(x, y)
                )
            }
            drawCircle(color = Color(0xE61A1D26), radius = nodeRadius, center = Offset(x, y))
            drawCircle(
                color = nodeColor,
                radius = nodeRadius,
                center = Offset(x, y),
                style = Stroke(width = if (isSelected) 2.8f else 1.8f)
            )
        }
    }
}
