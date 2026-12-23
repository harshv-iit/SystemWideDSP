package com.harshviit.systemwidedsp.ui.previews

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import com.harshviit.systemwidedsp.dsp.BuiltInPresets
import com.harshviit.systemwidedsp.ui.components.EQCurveCanvas
import com.harshviit.systemwidedsp.ui.components.LiquidGlassTutorialOverlay
import com.harshviit.systemwidedsp.ui.theme.LiquidGlassBackdrop
import com.harshviit.systemwidedsp.ui.theme.SystemWideDSPGlassTheme
import com.harshviit.systemwidedsp.ui.theme.liquidGlassCard

@Preview(
    name = "EQ Curve (Warm IEM)",
    showBackground = true,
    widthDp = 380,
    heightDp = 320
)
@Composable
private fun EQCurveGlassPreview() {
    val preset = BuiltInPresets.all[1] // Warm IEM
    SystemWideDSPGlassTheme {
        LiquidGlassBackdrop {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp)
                    .liquidGlassCard(RoundedCornerShape(22.dp))
                    .padding(10.dp)
            ) {
                EQCurveCanvas(
                    bands = preset.bands,
                    selectedBandId = preset.bands.firstOrNull()?.id,
                    locked = false,
                    enabled = true,
                    sampleRate = 48_000.0,
                    onSelectBand = {},
                    onDragStart = {},
                    onDragBand = { _, _, _ -> }
                )
            }
        }
    }
}

@Preview(
    name = "Tutorial Overlay (Step 1)",
    showBackground = true,
    widthDp = 380,
    heightDp = 760
)
@Composable
private fun TutorialStep1Preview() {
    SystemWideDSPGlassTheme {
        LiquidGlassBackdrop {
            Column(modifier = Modifier.fillMaxSize()) {}
            LiquidGlassTutorialOverlay(
                stepIndex = 0,
                onBack = {},
                onNextOrDone = {},
                onSkip = {}
            )
        }
    }
}

@Preview(
    name = "Tutorial Overlay (Test Lab)",
    showBackground = true,
    widthDp = 380,
    heightDp = 760
)
@Composable
private fun TutorialStep4Preview() {
    SystemWideDSPGlassTheme {
        LiquidGlassBackdrop {
            Column(modifier = Modifier.fillMaxSize()) {}
            LiquidGlassTutorialOverlay(
                stepIndex = 3,
                onBack = {},
                onNextOrDone = {},
                onSkip = {}
            )
        }
    }
}
