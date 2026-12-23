package com.harshviit.systemwidedsp.audio

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import com.harshviit.systemwidedsp.dsp.BiquadMath
import com.harshviit.systemwidedsp.dsp.DSPPreset
import com.harshviit.systemwidedsp.dsp.LimitingMode
import com.harshviit.systemwidedsp.dsp.OutputDeviceInfo

data class EngineStatus(
    val attached: Boolean = false,
    val bypassed: Boolean = false,
    val sessionId: Int = 0,
    val appliedBandCount: Int = 0,
    val computedPreampDB: Double = 0.0,
    val sampleRateHz: Int = 48_000,
    val lastMessage: String = "Ready"
)

/**
 * Manages Android's native `DynamicsProcessing` audio effect (API 28+, app targets API 31+).
 * Synchronized and safe to share from a single process-wide foreground service holder so
 * Activity destruction or swiping Recents never wedges AudioFlinger session 0.
 */
class DynamicsProcessingEngine(context: Context) {

    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var effect: DynamicsProcessing? = null
    private var attachedSessionId: Int = -1
    private var deviceCallback: AudioDeviceCallback? = null

    @Volatile
    var status: EngineStatus = EngineStatus()
        private set

    fun detectCurrentOutputDevice(): OutputDeviceInfo {
        val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        val preferred = devices.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                it.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
        } ?: devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
            ?: devices.firstOrNull()

        if (preferred == null) {
            return OutputDeviceInfo(
                key = "builtin-speaker",
                name = "Built-in Speaker",
                transportLabel = "Internal",
                sampleRateHz = 48_000,
                channelCount = 2
            )
        }

        val transport = when (preferred.type) {
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET -> "USB-C DAC"
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Wired 3.5mm"
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "Bluetooth A2DP"
            AudioDeviceInfo.TYPE_BLE_HEADSET -> "Bluetooth LE"
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Built-in"
            else -> "Audio Output"
        }
        val productName = preferred.productName?.toString()?.takeIf { it.isNotBlank() } ?: Build.MODEL
        val sr = preferred.sampleRates.maxOrNull() ?: 48_000
        val ch = preferred.channelCounts.maxOrNull() ?: 2
        return OutputDeviceInfo(
            key = "$transport:${productName.lowercase()}",
            name = "$productName ($transport)",
            transportLabel = transport,
            sampleRateHz = sr,
            channelCount = ch
        )
    }

    fun startMonitoringDevices(onChange: (OutputDeviceInfo) -> Unit) {
        stopMonitoringDevices()
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                onChange(detectCurrentOutputDevice())
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                onChange(detectCurrentOutputDevice())
            }
        }
        audioManager.registerAudioDeviceCallback(cb, null)
        deviceCallback = cb
    }

    fun stopMonitoringDevices() {
        deviceCallback?.let { runCatching { audioManager.unregisterAudioDeviceCallback(it) } }
        deviceCallback = null
    }

    @Synchronized
    fun attachAndApply(
        sessionId: Int,
        preset: DSPPreset,
        bypassed: Boolean,
        sampleRateHz: Int = 48_000
    ): EngineStatus {
        val rawAuto = BiquadMath.computeAutoPreampDB(
            bands = preset.bands,
            sampleRate = sampleRateHz.toDouble(),
            enabled = preset.autoPreampEnabled && preset.peqEnabled
        )
        val combined = preset.manualPreampDB + rawAuto
        val totalPreamp = if (combined.isFinite()) combined.coerceIn(-30.0, 12.0) else 0.0

        if (bypassed) {
            releaseInternal()
            status = EngineStatus(
                attached = false,
                bypassed = true,
                sessionId = sessionId,
                appliedBandCount = 0,
                computedPreampDB = totalPreamp,
                sampleRateHz = sampleRateHz,
                lastMessage = "Bypassed (cleanly released from session $sessionId)"
            )
            return status
        }

        val bandCount = 32
        return try {
            if (effect == null || attachedSessionId != sessionId) {
                releaseInternal()
                val config = DynamicsProcessing.Config.Builder(
                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                    2,
                    true,
                    bandCount,
                    false,
                    0,
                    false,
                    0,
                    true
                ).build()
                effect = DynamicsProcessing(10, sessionId, config)
                attachedSessionId = sessionId
            }

            val dp = effect!!
            dp.setInputGainAllChannelsTo(totalPreamp.toFloat())

            val preEq = DynamicsProcessing.Eq(true, preset.peqEnabled, bandCount)
            val sampled = BiquadMath.sampleEqBandsForDynamicsProcessing(
                bands = preset.bands,
                sampleRate = sampleRateHz.toDouble(),
                targetBandCount = bandCount
            )
            sampled.forEachIndexed { idx, band ->
                val safeGain = if (band.gainDB.isFinite()) band.gainDB.coerceIn(-24.0f, 24.0f) else 0.0f
                preEq.setBand(idx, DynamicsProcessing.EqBand(true, band.cutoffFrequencyHz, safeGain))
            }
            dp.setPreEqAllChannelsTo(preEq)

            val limiter = if (preset.limitingMode == LimitingMode.DYNAMIC_LIMITER) {
                DynamicsProcessing.Limiter(
                    true,
                    true,
                    0,
                    0.8f,
                    90.0f,
                    10.0f,
                    preset.limiterThresholdDB.toFloat(),
                    0.0f
                )
            } else {
                DynamicsProcessing.Limiter(
                    true,
                    true,
                    0,
                    0.5f,
                    60.0f,
                    20.0f,
                    preset.limiterCeilingDB.toFloat(),
                    0.0f
                )
            }
            dp.setLimiterAllChannelsTo(limiter)
            dp.enabled = true

            status = EngineStatus(
                attached = true,
                bypassed = false,
                sessionId = sessionId,
                appliedBandCount = if (preset.peqEnabled) bandCount else 0,
                computedPreampDB = totalPreamp,
                sampleRateHz = sampleRateHz,
                lastMessage = "Active on session $sessionId (${if (sessionId == 0) "global mix" else "local test/app"})"
            )
            status
        } catch (t: Throwable) {
            releaseInternal()
            status = EngineStatus(
                attached = false,
                bypassed = false,
                sessionId = sessionId,
                appliedBandCount = 0,
                computedPreampDB = totalPreamp,
                sampleRateHz = sampleRateHz,
                lastMessage = "DynamicsProcessing unavailable: ${t.javaClass.simpleName}: ${t.message ?: "unknown"}"
            )
            status
        }
    }

    /**
     * Cleanly disables, releases, and recreates the DynamicsProcessing effect
     * to recover if Android's AudioFlinger session ever wedges silently.
     */
    @Synchronized
    fun hardResetAndReapply(
        sessionId: Int,
        preset: DSPPreset,
        bypassed: Boolean,
        sampleRateHz: Int = 48_000
    ): EngineStatus {
        releaseInternal()
        return attachAndApply(
            sessionId = sessionId,
            preset = preset,
            bypassed = bypassed,
            sampleRateHz = sampleRateHz
        )
    }

    @Synchronized
    fun release() {
        releaseInternal()
    }

    private fun releaseInternal() {
        runCatching { effect?.enabled = false }
        runCatching { effect?.release() }
        effect = null
        attachedSessionId = -1
    }
}
