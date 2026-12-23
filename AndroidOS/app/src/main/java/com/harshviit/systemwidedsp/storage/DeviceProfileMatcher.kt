package com.harshviit.systemwidedsp.storage

import com.harshviit.systemwidedsp.dsp.DSPPreset
import com.harshviit.systemwidedsp.dsp.DeviceProfile
import com.harshviit.systemwidedsp.dsp.OutputDeviceInfo

/**
 * Pure-Kotlin helper resolving which preset should auto-load when an output device connects.
 * Mirrors `DeviceProfileMatcher.swift` in the macOS app.
 */
object DeviceProfileMatcher {

    fun resolveBoundPreset(
        device: OutputDeviceInfo,
        profiles: List<DeviceProfile>,
        presets: List<DSPPreset>
    ): DSPPreset? {
        val exactProfile = profiles.firstOrNull { it.deviceKey.equals(device.key, ignoreCase = true) }
        val matchedProfile = exactProfile ?: profiles.firstOrNull {
            it.transportLabel.equals(device.transportLabel, ignoreCase = true) && it.boundPresetId != null
        }
        val targetId = matchedProfile?.boundPresetId ?: return null
        return presets.firstOrNull { it.id == targetId }
    }
}
