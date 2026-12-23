package com.harshviit.systemwidedsp.dsp

import java.util.UUID

enum class FilterType(val code: String, val label: String) {
    PEAKING("PK", "Peaking"),
    LOW_SHELF("LS", "Low Shelf"),
    HIGH_SHELF("HS", "High Shelf"),
    LOW_PASS("LP", "Low Pass"),
    HIGH_PASS("HP", "High Pass");

    companion object {
        fun fromCode(raw: String): FilterType = when (raw.trim().uppercase()) {
            "PK", "PEQ", "PEAKING" -> PEAKING
            "LS", "LSC", "LOWSHELF", "LOW_SHELF" -> LOW_SHELF
            "HS", "HSC", "HIGHSHELF", "HIGH_SHELF" -> HIGH_SHELF
            "LP", "LPQ", "LOWPASS", "LOW_PASS" -> LOW_PASS
            "HP", "HPQ", "HIGHPASS", "HIGH_PASS" -> HIGH_PASS
            else -> PEAKING
        }
    }
}

enum class LimitingMode(val label: String) {
    PREAMP_REDUCTION("Preamp Reduction"),
    DYNAMIC_LIMITER("Dynamic Limiter")
}

data class PEQBand(
    val id: Int,
    val enabled: Boolean = true,
    val type: FilterType = FilterType.PEAKING,
    val frequency: Double = 1000.0,
    val gainDB: Double = 0.0,
    val q: Double = 1.41
)

data class DSPPreset(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val isBuiltIn: Boolean = false,
    val peqEnabled: Boolean = true,
    val bands: List<PEQBand> = BuiltInPresets.defaultFlatBands(),
    val manualPreampDB: Double = 0.0,
    val autoPreampEnabled: Boolean = true,
    val limitingMode: LimitingMode = LimitingMode.PREAMP_REDUCTION,
    val limiterThresholdDB: Double = -6.0,
    val limiterCeilingDB: Double = -0.3
)

data class DeviceProfile(
    val deviceKey: String,
    val deviceName: String,
    val transportLabel: String,
    val boundPresetId: String? = null,
    val lastPresetSnapshot: DSPPreset? = null
)

data class OutputDeviceInfo(
    val key: String,
    val name: String,
    val transportLabel: String,
    val sampleRateHz: Int = 48_000,
    val channelCount: Int = 2,
    val isSimulated: Boolean = false
)

object BuiltInPresets {
    const val MAX_BANDS = 32

    private val defaultFrequencies = listOf(
        25.0, 40.0, 63.0, 100.0, 160.0, 250.0, 400.0, 630.0,
        1000.0, 1600.0, 2500.0, 4000.0, 6300.0, 10000.0, 16000.0
    )

    fun defaultFlatBands(count: Int = 10): List<PEQBand> {
        val safeCount = count.coerceIn(1, MAX_BANDS)
        val freqs = listOf(31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0)
        return List(safeCount) { index ->
            val freq = freqs.getOrElse(index) {
                defaultFrequencies.getOrElse(index) {
                    (20.0 * Math.pow(1000.0, index.toDouble() / (safeCount - 1).coerceAtLeast(1)))
                }
            }
            PEQBand(
                id = index + 1,
                enabled = true,
                type = FilterType.PEAKING,
                frequency = freq,
                gainDB = 0.0,
                q = 1.41
            )
        }
    }

    val all: List<DSPPreset> = listOf(
        DSPPreset(
            id = "builtin-flat",
            name = "Flat",
            isBuiltIn = true,
            bands = defaultFlatBands(10)
        ),
        DSPPreset(
            id = "builtin-warm-iem",
            name = "Warm IEM",
            isBuiltIn = true,
            bands = listOf(
                PEQBand(1, true, FilterType.LOW_SHELF, 85.0, 3.2, 0.71),
                PEQBand(2, true, FilterType.PEAKING, 220.0, 1.4, 1.20),
                PEQBand(3, true, FilterType.PEAKING, 1200.0, -0.8, 2.00),
                PEQBand(4, true, FilterType.PEAKING, 3500.0, -2.0, 2.20),
                PEQBand(5, true, FilterType.HIGH_SHELF, 9000.0, -1.2, 0.71)
            )
        ),
        DSPPreset(
            id = "builtin-bass-boost",
            name = "Sub-Bass Lift",
            isBuiltIn = true,
            bands = listOf(
                PEQBand(1, true, FilterType.LOW_SHELF, 95.0, 5.5, 0.75),
                PEQBand(2, true, FilterType.PEAKING, 180.0, 1.2, 1.60),
                PEQBand(3, true, FilterType.PEAKING, 400.0, -0.7, 1.80)
            )
        ),
        DSPPreset(
            id = "builtin-vocal-clarity",
            name = "Vocal Clarity",
            isBuiltIn = true,
            bands = listOf(
                PEQBand(1, true, FilterType.HIGH_PASS, 45.0, 0.0, 0.71),
                PEQBand(2, true, FilterType.PEAKING, 280.0, -1.8, 1.50),
                PEQBand(3, true, FilterType.PEAKING, 2100.0, 2.6, 1.80),
                PEQBand(4, true, FilterType.PEAKING, 4600.0, 1.5, 2.20),
                PEQBand(5, true, FilterType.HIGH_SHELF, 11000.0, 1.2, 0.71)
            )
        ),
        DSPPreset(
            id = "builtin-phone-speakers",
            name = "Phone Speakers",
            isBuiltIn = true,
            bands = listOf(
                PEQBand(1, true, FilterType.HIGH_PASS, 110.0, 0.0, 0.71),
                PEQBand(2, true, FilterType.PEAKING, 260.0, 2.8, 1.40),
                PEQBand(3, true, FilterType.PEAKING, 1400.0, -1.2, 2.40),
                PEQBand(4, true, FilterType.PEAKING, 3200.0, 2.0, 1.60),
                PEQBand(5, true, FilterType.HIGH_SHELF, 8500.0, 1.8, 0.71)
            )
        )
    )
}
