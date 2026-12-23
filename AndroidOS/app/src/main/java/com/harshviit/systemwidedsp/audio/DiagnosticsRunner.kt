package com.harshviit.systemwidedsp.audio

import android.os.Build
import com.harshviit.systemwidedsp.dsp.AutoEQParser
import com.harshviit.systemwidedsp.dsp.BiquadMath
import com.harshviit.systemwidedsp.dsp.BuiltInPresets
import com.harshviit.systemwidedsp.dsp.DeviceProfile
import com.harshviit.systemwidedsp.dsp.FilterType
import com.harshviit.systemwidedsp.dsp.PEQBand
import com.harshviit.systemwidedsp.storage.AppBackupPayload
import com.harshviit.systemwidedsp.storage.PresetJsonStore
import kotlin.math.abs

data class DiagnosticResult(
    val title: String,
    val passed: Boolean,
    val detail: String
)

/**
 * In-app self-diagnostics suite designed so every core subsystem can be verified
 * directly inside the Android Emulator without a physical device.
 */
object DiagnosticsRunner {

    fun runAll(engine: DynamicsProcessingEngine): List<DiagnosticResult> {
        val results = mutableListOf<DiagnosticResult>()

        // 1. OS & Liquid Glass RenderEffect support
        val api = Build.VERSION.SDK_INT
        results.add(
            DiagnosticResult(
                title = "Android API & Liquid Glass Blur",
                passed = api >= Build.VERSION_CODES.S,
                detail = "API $api (${Build.VERSION.RELEASE}) · RenderEffect blur ${if (api >= 31) "available" else "unavailable"}"
            )
        )

        // 2. Output device detection
        val dev = engine.detectCurrentOutputDevice()
        results.add(
            DiagnosticResult(
                title = "AudioManager Device Detection",
                passed = dev.name.isNotBlank() && dev.sampleRateHz >= 8_000,
                detail = "${dev.name} · ${dev.sampleRateHz} Hz · ${dev.channelCount} ch"
            )
        )

        // 3. Biquad math sanity
        val flatMag = BiquadMath.magnitudeDB(1000.0, 48_000.0, BuiltInPresets.defaultFlatBands())
        val peakBand = listOf(PEQBand(1, true, FilterType.PEAKING, 1000.0, 6.0, 2.0))
        val boostMag = BiquadMath.magnitudeDB(1000.0, 48_000.0, peakBand)
        val mathOk = abs(flatMag) < 0.01 && abs(boostMag - 6.0) < 0.15
        results.add(
            DiagnosticResult(
                title = "64-Bit RBJ Biquad Math",
                passed = mathOk,
                detail = "Flat@1kHz = %.3f dB · +6dB Peak@1kHz = %.2f dB".format(flatMag, boostMag)
            )
        )

        // 4. Auto-Preamp headroom calculation
        val autoPre = BiquadMath.computeAutoPreampDB(peakBand, 48_000.0, enabled = true)
        results.add(
            DiagnosticResult(
                title = "Auto-Preamp Headroom",
                passed = autoPre <= -5.8 && autoPre >= -6.2,
                detail = "Computed %.2f dB for +6.0 dB peak".format(autoPre)
            )
        )

        // 5. DynamicsProcessing 32-band curve mapping
        val mapped = BiquadMath.sampleEqBandsForDynamicsProcessing(peakBand, 48_000.0, 32)
        val monotonic = mapped.zipWithNext().all { (a, b) -> a.cutoffFrequencyHz <= b.cutoffFrequencyHz }
        results.add(
            DiagnosticResult(
                title = "32-Band Curve Sampler",
                passed = mapped.size == 32 && monotonic,
                detail = "${mapped.size} bands · monotonic=${monotonic} · peak=${"%.2f".format(mapped.maxOf { it.gainDB })} dB"
            )
        )

        // 6. AutoEQ round-trip parser
        val sampleTxt = """
            Preamp: -4.2 dB
            Filter 1: ON PK Fc 76 Hz Gain 2.3 dB Q 4.80
            Filter 2: ON LS Fc 105 Hz Gain 3.5 dB Q 0.71
            Filter 3: OFF PK Fc 2000 Hz Gain -1.5 dB Q 2.00
        """.trimIndent()
        val parsed = AutoEQParser.parse(sampleTxt)
        val exported = AutoEQParser.export(parsed.preampDB, parsed.bands)
        val reparsed = AutoEQParser.parse(exported)
        val autoEqOk = parsed.bands.size == 3 &&
            reparsed.bands.size == 3 &&
            abs(reparsed.preampDB - (-4.2)) < 0.05 &&
            !reparsed.bands[2].enabled
        results.add(
            DiagnosticResult(
                title = "AutoEQ .txt Import/Export",
                passed = autoEqOk,
                detail = "Parsed ${parsed.bands.size} bands · preamp ${reparsed.preampDB} dB · warnings=${parsed.warnings.size}"
            )
        )

        // 7. JSON Backup/Restore round-trip
        val payload = AppBackupPayload(
            presets = listOf(BuiltInPresets.all[1]),
            deviceProfiles = listOf(DeviceProfile("usb:test", "USB DAC", "USB-C DAC", "builtin-warm-iem")),
            excludedPackages = listOf("com.google.android.apps.meetings")
        )
        val json = PresetJsonStore.encode(payload)
        val decoded = PresetJsonStore.decode(json)
        val jsonOk = decoded.presets.size == 1 &&
            decoded.deviceProfiles.size == 1 &&
            decoded.excludedPackages.firstOrNull() == "com.google.android.apps.meetings"
        results.add(
            DiagnosticResult(
                title = "JSON Backup/Restore",
                passed = jsonOk,
                detail = "Round-tripped ${json.length} bytes · ${decoded.presets.size} preset · ${decoded.deviceProfiles.size} device"
            )
        )

        // 8. Live DynamicsProcessing effect instantiation
        val engineState = engine.status
        results.add(
            DiagnosticResult(
                title = "DynamicsProcessing HAL",
                passed = engineState.attached || engineState.bypassed,
                detail = engineState.lastMessage
            )
        )

        return results
    }
}
