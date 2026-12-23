package com.harshviit.systemwidedsp

import com.harshviit.systemwidedsp.audio.SessionRegistry
import com.harshviit.systemwidedsp.dsp.AutoEQParser
import com.harshviit.systemwidedsp.dsp.BiquadMath
import com.harshviit.systemwidedsp.dsp.BuiltInPresets
import com.harshviit.systemwidedsp.dsp.DeviceProfile
import com.harshviit.systemwidedsp.dsp.FilterType
import com.harshviit.systemwidedsp.dsp.LimitingMode
import com.harshviit.systemwidedsp.dsp.OutputDeviceInfo
import com.harshviit.systemwidedsp.dsp.PEQBand
import com.harshviit.systemwidedsp.storage.AppBackupPayload
import com.harshviit.systemwidedsp.storage.DeviceProfileMatcher
import com.harshviit.systemwidedsp.storage.PresetJsonStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class DSPUnitTests {

    @Test
    fun flatBandsProduceZeroDbResponse() {
        val flat = BuiltInPresets.defaultFlatBands(10)
        listOf(31.5, 100.0, 440.0, 1000.0, 5000.0, 15000.0).forEach { freq ->
            val mag = BiquadMath.magnitudeDB(freq, 48_000.0, flat)
            assertEquals("Expected 0 dB at $freq Hz", 0.0, mag, 0.001)
        }
    }

    @Test
    fun peakingFilterMatchesTargetGainAndAutoPreamp() {
        val bands = listOf(PEQBand(1, true, FilterType.PEAKING, 1000.0, 6.0, 2.0))
        val magAtCenter = BiquadMath.magnitudeDB(1000.0, 48_000.0, bands)
        assertEquals(6.0, magAtCenter, 0.1)

        val autoPreamp = BiquadMath.computeAutoPreampDB(bands, 48_000.0, enabled = true)
        assertTrue("Expected auto-preamp near -6 dB, got $autoPreamp", autoPreamp in -6.2..-5.8)

        val disabledPreamp = BiquadMath.computeAutoPreampDB(bands, 48_000.0, enabled = false)
        assertEquals(0.0, disabledPreamp, 0.0001)
    }

    @Test
    fun biquadClampsHighFrequencySafelyBelowNyquist() {
        val highBand = listOf(PEQBand(1, true, FilterType.PEAKING, 25_000.0, 8.0, 1.5))
        val coeffs = BiquadMath.computeCoefficients(highBand.first(), sampleRate = 44_100.0)
        assertTrue(coeffs.active)
        assertTrue(coeffs.b0.isFinite() && coeffs.a1.isFinite() && coeffs.a2.isFinite())
    }

    @Test
    fun dynamicsProcessingSamplerIsMonotonicAndBounded() {
        val bands = BuiltInPresets.all[1].bands // Warm IEM
        val sampled = BiquadMath.sampleEqBandsForDynamicsProcessing(bands, 48_000.0, 32)
        assertEquals(32, sampled.size)
        for (i in 0 until sampled.lastIndex) {
            assertTrue(sampled[i].cutoffFrequencyHz <= sampled[i + 1].cutoffFrequencyHz)
        }
        assertTrue(sampled.all { it.gainDB in -24f..24f && it.cutoffFrequencyHz in 20f..20_000f })
    }

    @Test
    fun autoEqParserRoundTripsCleanly() {
        val input = """
            # Sample AutoEQ profile
            Preamp: -4.3 dB
            Filter 1: ON PK Fc 76 Hz Gain 2.3 dB Q 4.80
            Filter 2: ON LS Fc 105 Hz Gain 3.5 dB Q 0.71
            Filter 3: OFF PK Fc 2000 Hz Gain -1.5 dB Q 2.00
            Filter 4: ON HS Fc 9000 Hz Gain -2.0 dB Q 0.71
        """.trimIndent()

        val parsed = AutoEQParser.parse(input)
        assertEquals(-4.3, parsed.preampDB, 0.01)
        assertEquals(4, parsed.bands.size)
        assertFalse(parsed.bands[2].enabled)
        assertTrue(parsed.warnings.isEmpty())

        val exported = AutoEQParser.export(parsed.preampDB, parsed.bands)
        val reparsed = AutoEQParser.parse(exported)
        assertEquals(parsed.preampDB, reparsed.preampDB, 0.05)
        assertEquals(parsed.bands.size, reparsed.bands.size)
        assertEquals(parsed.bands[1].type, reparsed.bands[1].type)
        assertTrue(abs(parsed.bands[0].frequency - reparsed.bands[0].frequency) < 1.0)
    }

    @Test
    fun jsonBackupStoreRoundTripsPresetsDevicesAndExclusions() {
        val preset = BuiltInPresets.all[1].copy(
            id = "custom-1",
            name = "Moondrop \"LAN\"",
            isBuiltIn = false,
            limitingMode = LimitingMode.DYNAMIC_LIMITER
        )
        val original = AppBackupPayload(
            schemaVersion = 1,
            presets = listOf(preset),
            deviceProfiles = listOf(DeviceProfile("usb:dongle", "USB DAC", "USB-C DAC", "custom-1")),
            excludedPackages = listOf("com.google.android.apps.meetings", "us.zoom.videomeetings")
        )

        val json = PresetJsonStore.encode(original)
        val decoded = PresetJsonStore.decode(json)

        assertEquals(1, decoded.presets.size)
        assertEquals("Moondrop \"LAN\"", decoded.presets.first().name)
        assertEquals(LimitingMode.DYNAMIC_LIMITER, decoded.presets.first().limitingMode)
        assertEquals("custom-1", decoded.deviceProfiles.first().boundPresetId)
        assertEquals(2, decoded.excludedPackages.size)
    }

    @Test
    fun builtInPresetsHaveValidIdsAndBands() {
        assertTrue(BuiltInPresets.all.size >= 4)
        val ids = BuiltInPresets.all.map { it.id }.toSet()
        assertEquals(BuiltInPresets.all.size, ids.size)
        BuiltInPresets.all.forEach { preset ->
            assertTrue(preset.isBuiltIn)
            assertTrue(preset.bands.isNotEmpty())
        }
    }

    @Test
    fun sessionRegistryTracksAndFiltersExcludedApps() {
        val registry = SessionRegistry()
        registry.setExcludedPackages(listOf("us.zoom.videomeetings", "com.google.android.apps.meetings"))

        assertTrue(registry.onSessionOpened(101, "com.spotify.music"))
        assertFalse(registry.onSessionOpened(202, "us.zoom.videomeetings"))
        assertFalse(registry.onSessionOpened(0, "invalid.global"))

        assertEquals(listOf(101), registry.eligibleSessionIds())
        assertEquals(2, registry.activeSessions().size)

        registry.onSessionClosed(101)
        assertTrue(registry.eligibleSessionIds().isEmpty())
    }

    @Test
    fun deviceProfileMatcherResolvesExactThenTransportFallback() {
        val warm = BuiltInPresets.all.first { it.id == "builtin-warm-iem" }
        val bass = BuiltInPresets.all.first { it.id == "builtin-bass-boost" }
        val profiles = listOf(
            DeviceProfile("usb:moondrop", "Moondrop Dawn", "USB-C DAC", warm.id),
            DeviceProfile("bt:default", "Sony WF", "Bluetooth A2DP", bass.id)
        )

        val exact = DeviceProfileMatcher.resolveBoundPreset(
            OutputDeviceInfo("usb:moondrop", "Moondrop Dawn", "USB-C DAC"),
            profiles,
            BuiltInPresets.all
        )
        assertEquals(warm.id, exact?.id)

        val fallback = DeviceProfileMatcher.resolveBoundPreset(
            OutputDeviceInfo("bt:other", "Other BT", "Bluetooth A2DP"),
            profiles,
            BuiltInPresets.all
        )
        assertEquals(bass.id, fallback?.id)

        val none = DeviceProfileMatcher.resolveBoundPreset(
            OutputDeviceInfo("builtin:speaker", "Speaker", "Built-in"),
            profiles,
            BuiltInPresets.all
        )
        assertNull(none)
    }

    @Test
    fun highAndLowShelfFiltersMoveExpectedEnds() {
        val lowShelf = listOf(PEQBand(1, true, FilterType.LOW_SHELF, 100.0, 6.0, 0.71))
        assertTrue(BiquadMath.magnitudeDB(30.0, 48_000.0, lowShelf) > 5.0)
        assertTrue(abs(BiquadMath.magnitudeDB(5000.0, 48_000.0, lowShelf)) < 0.2)

        val highShelf = listOf(PEQBand(1, true, FilterType.HIGH_SHELF, 8000.0, -6.0, 0.71))
        assertTrue(BiquadMath.magnitudeDB(16_000.0, 48_000.0, highShelf) < -4.5)
        assertTrue(abs(BiquadMath.magnitudeDB(200.0, 48_000.0, highShelf)) < 0.2)
    }
}
