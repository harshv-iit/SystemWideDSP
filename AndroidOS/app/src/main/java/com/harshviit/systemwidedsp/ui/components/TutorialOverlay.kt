package com.harshviit.systemwidedsp.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.harshviit.systemwidedsp.ui.theme.DSPColors
import com.harshviit.systemwidedsp.ui.theme.liquidGlassCard

data class WalkthroughStep(
    val tabLabel: String,
    val title: String,
    val body: String
)

private val walkthroughSteps = listOf(
    WalkthroughStep(
        tabLabel = "EQ Tab",
        title = "Interactive EQ & Band Strip",
        body = "The graph starts Locked so swiping scrolls safely. Unlock it and drag directly on a knob to move it, or tap any B1–B10 pill below to tweak Frequency, Gain, Q, or Remove a band."
    ),
    WalkthroughStep(
        tabLabel = "EQ Tab",
        title = "Auto-Preamp & Limiter",
        body = "Boosting bass or vocals makes music louder — and too loud causes harsh crackling (clipping). Auto-Preamp automatically lowers the volume just enough to keep the sound clean. Preamp mode stays gentle all the time; Limiter mode lets music stay louder and only catches sudden loud spikes."
    ),
    WalkthroughStep(
        tabLabel = "Devices Tab",
        title = "Devices, Exclusions & Backup",
        body = "Bind presets to specific headphones or USB-C DACs, exclude apps like Zoom or Meet, and export/import portable JSON backups."
    ),
    WalkthroughStep(
        tabLabel = "Test Lab Tab",
        title = "Emulator Test Lab",
        body = "Play a safe test tone routed through the EQ, simulate switching headphones, see which apps have active audio sessions, and run 8 quick health checks."
    ),
    WalkthroughStep(
        tabLabel = "Heads Up",
        title = "Keep It Running Cleanly",
        body = "Set Battery usage to Unrestricted for SystemWideDSP so phones (especially Xiaomi, OnePlus, Oppo, Vivo, Realme, and Samsung) don't kill it in the background. Turn off built-in effects like Dolby Atmos, Dirac, or DTS if audio sounds double-processed. Apps using exclusive USB-C DAC mode bypass Android's EQ completely."
    )
)

/**
 * Anchored bottom coach-card walkthrough that keeps the real active tab visible
 * above it rather than covering the screen like a generic centered popup.
 */
@Composable
fun LiquidGlassTutorialOverlay(
    stepIndex: Int,
    onBack: () -> Unit,
    onNextOrDone: () -> Unit,
    onSkip: () -> Unit
) {
    val safeIndex = stepIndex.coerceIn(0, walkthroughSteps.lastIndex)
    val step = walkthroughSteps[safeIndex]

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(0x38080B12))
            .navigationBarsPadding()
            .padding(start = 14.dp, end = 14.dp, bottom = 78.dp),
        contentAlignment = Alignment.BottomCenter
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .liquidGlassCard(RoundedCornerShape(22.dp), elevation = 14.dp)
                .background(Color(0xDF1B2030))
                .border(
                    width = 1.dp,
                    color = DSPColors.LimeAccent.copy(alpha = 0.55f),
                    shape = RoundedCornerShape(22.dp)
                )
                .clickable(enabled = false) {}
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .background(Color(0x2EA3E052))
                        .padding(horizontal = 8.dp, vertical = 3.dp)
                ) {
                    Text(
                        text = step.tabLabel,
                        color = DSPColors.LimeAccent,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }
                Text(
                    text = "${safeIndex + 1} / ${walkthroughSteps.size}",
                    color = DSPColors.TextSecondary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold
                )
            }

            Text(
                text = step.title,
                color = DSPColors.TextPrimary,
                fontWeight = FontWeight.SemiBold,
                fontSize = 15.sp
            )

            Text(
                text = step.body,
                color = DSPColors.TextSecondary,
                fontSize = 12.sp,
                lineHeight = 17.sp
            )

            Spacer(Modifier.height(2.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                TextButton(onClick = onSkip) {
                    Text("Skip", color = DSPColors.TextSecondary, fontSize = 12.sp, maxLines = 1)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (safeIndex > 0) {
                        TextButton(onClick = onBack) {
                            Text("Back", color = DSPColors.TextPrimary, fontSize = 12.sp, maxLines = 1)
                        }
                    }
                    Button(
                        onClick = onNextOrDone,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = DSPColors.LimeAccent,
                            contentColor = Color(0xFF0E1705)
                        )
                    ) {
                        Text(if (safeIndex == walkthroughSteps.lastIndex) "Done" else "Next", fontSize = 12.sp, maxLines = 1)
                    }
                }
            }
        }
    }
}
