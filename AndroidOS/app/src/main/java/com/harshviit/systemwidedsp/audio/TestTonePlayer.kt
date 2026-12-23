package com.harshviit.systemwidedsp.audio

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin

/**
 * Generates a safe low-level (`-18 dBFS`) sine test tone routed through an `AudioTrack`
 * so `DynamicsProcessing` can be auditioned and verified directly inside the Android Emulator.
 */
class TestTonePlayer {
    @Volatile
    private var isPlaying = false
    private var worker: Thread? = null
    private var audioTrack: AudioTrack? = null

    var activeSessionId: Int = 0
        private set

    fun start(
        frequencyHz: Double = 440.0,
        gainDB: Double = -18.0,
        sampleRateHz: Int = 48_000,
        onSessionReady: (Int) -> Unit = {}
    ) {
        stop()
        val amplitude = 10.0.pow(gainDB / 20.0)
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRateHz,
            AudioFormat.CHANNEL_OUT_STEREO,
            AudioFormat.ENCODING_PCM_FLOAT
        ).coerceAtLeast(4096)

        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                    .setSampleRate(sampleRateHz)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                    .build()
            )
            .setBufferSizeInBytes(minBuf)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()

        audioTrack = track
        activeSessionId = track.audioSessionId
        onSessionReady(activeSessionId)

        isPlaying = true
        track.play()

        worker = thread(name = "SystemWideDSP-TestTone", isDaemon = true) {
            val frames = 1024
            val buffer = FloatArray(frames * 2)
            var phase = 0.0
            val phaseInc = 2.0 * PI * frequencyHz / sampleRateHz.toDouble()
            while (isPlaying) {
                for (i in 0 until frames) {
                    val sample = (sin(phase) * amplitude).toFloat()
                    buffer[i * 2] = sample
                    buffer[i * 2 + 1] = sample
                    phase += phaseInc
                    if (phase >= 2.0 * PI) phase -= 2.0 * PI
                }
                val written = runCatching {
                    track.write(buffer, 0, buffer.size, AudioTrack.WRITE_BLOCKING)
                }.getOrDefault(-1)
                if (written < 0) break
            }
        }
    }

    fun stop() {
        isPlaying = false
        runCatching { worker?.join(250) }
        worker = null
        runCatching {
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.release()
        }
        audioTrack = null
        activeSessionId = 0
    }
}
