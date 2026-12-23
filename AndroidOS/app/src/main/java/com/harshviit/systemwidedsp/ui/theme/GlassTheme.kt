package com.harshviit.systemwidedsp.ui.theme

import android.graphics.RenderEffect
import android.graphics.Shader
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SelectableChipColors
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Smoked twilight-slate Liquid Glass palette matching the macOS SystemDSP popover:
 * calm dark-slate surfaces, neutral frosted inset pills, hairline dividers, and
 * clean lime-green (#A3E052) reserved strictly for active controls.
 */
object DSPColors {
    val BackgroundDeep = Color(0xFF171A24)
    val BackgroundMid = Color(0xFF1E2436)
    val BackgroundTint = Color(0xFF232C44)

    val LimeAccent = Color(0xFFA3E052)
    val CyanAccent = Color(0xFF9FB8DC) // muted cool slate-blue instead of loud neon cyan
    val AmberAccent = Color(0xFFFFB44A)
    val DangerRed = Color(0xFFFF5F6D)

    // Smoked translucent glass fills (matching macOS dark vibrancy popover)
    val GlassFillTop = Color(0xA82B3042)
    val GlassFillBottom = Color(0x98202432)
    val InsetPill = Color(0x24FFFFFF)
    val Hairline = Color(0x1EFFFFFF)

    // Crisp, subtle macOS-style border rim
    val GlassBorderLight = Color(0x2EFFFFFF)
    val GlassBorderDim = Color(0x12FFFFFF)

    val TextPrimary = Color(0xFFF4F6FA)
    val TextSecondary = Color(0xFFA0A7B8)
}

private val DSPDarkColorScheme = darkColorScheme(
    primary = DSPColors.LimeAccent,
    secondary = DSPColors.CyanAccent,
    tertiary = DSPColors.AmberAccent,
    background = DSPColors.BackgroundDeep,
    surface = Color(0xFF232734),
    onPrimary = Color(0xFF0E1705),
    onSecondary = Color(0xFF0C1320),
    onBackground = DSPColors.TextPrimary,
    onSurface = DSPColors.TextPrimary
)

@Composable
fun SystemWideDSPGlassTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = DSPDarkColorScheme,
        content = content
    )
}

/**
 * Calm, smoked twilight-indigo ambient backdrop matching the macOS SystemDSP
 * menu-bar popover — soft blurred slate-blue and dusty-violet depth, no harsh neon.
 */
@Composable
fun LiquidGlassBackdrop(
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    colors = listOf(
                        Color(0xFF24304C),
                        Color(0xFF1D2231),
                        Color(0xFF191B24)
                    )
                )
            )
    ) {
        Canvas(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    renderEffect = RenderEffect.createBlurEffect(
                        110f,
                        110f,
                        Shader.TileMode.CLAMP
                    ).asComposeRenderEffect()
                }
        ) {
            val w = size.width
            val h = size.height
            val minDim = minOf(w, h)

            // Soft cool periwinkle top glow (like macOS vibrancy over wallpaper)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(Color(0x555B75B8), Color.Transparent),
                    center = Offset(w * 0.25f, h * 0.12f),
                    radius = minDim * 0.78f
                ),
                center = Offset(w * 0.25f, h * 0.12f),
                radius = minDim * 0.78f
            )

            // Subtle muted slate-violet wash right side
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(Color(0x40685A8E), Color.Transparent),
                    center = Offset(w * 0.85f, h * 0.45f),
                    radius = minDim * 0.68f
                ),
                center = Offset(w * 0.85f, h * 0.45f),
                radius = minDim * 0.68f
            )

            // Subtle cool dusk tint behind bottom nav bar
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(Color(0x383A4E78), Color.Transparent),
                    center = Offset(w * 0.35f, h * 0.88f),
                    radius = minDim * 0.72f
                ),
                center = Offset(w * 0.35f, h * 0.88f),
                radius = minDim * 0.72f
            )
        }
        content()
    }
}

/**
 * Smoked dark-glass card with subtle hairline border matching macOS SystemDSP.
 */
fun Modifier.liquidGlassCard(
    shape: Shape = RoundedCornerShape(18.dp),
    elevation: Dp = 6.dp
): Modifier = this
    .shadow(
        elevation = elevation,
        shape = shape,
        ambientColor = Color(0x40000000),
        spotColor = Color(0x48000000)
    )
    .clip(shape)
    .background(
        Brush.verticalGradient(
            colors = listOf(DSPColors.GlassFillTop, DSPColors.GlassFillBottom)
        )
    )
    .border(
        width = 1.dp,
        brush = Brush.linearGradient(
            colors = listOf(DSPColors.GlassBorderLight, DSPColors.GlassBorderDim),
            start = Offset.Zero,
            end = Offset(600f, 600f)
        ),
        shape = shape
    )

@Composable
fun dspGlassChipColors(): SelectableChipColors = FilterChipDefaults.filterChipColors(
    containerColor = DSPColors.InsetPill,
    labelColor = DSPColors.TextSecondary,
    selectedContainerColor = Color(0x38A3E052),
    selectedLabelColor = DSPColors.LimeAccent
)
