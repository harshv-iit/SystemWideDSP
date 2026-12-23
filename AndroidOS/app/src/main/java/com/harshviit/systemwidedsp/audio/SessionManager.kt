package com.harshviit.systemwidedsp.audio

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.audiofx.AudioEffect
import androidx.core.content.ContextCompat

data class AudioSessionEntry(
    val sessionId: Int,
    val packageName: String,
    val excluded: Boolean
)

/**
 * Pure-Kotlin registry tracking active Android audio sessions and applying
 * per-package exclusions. Zero Android framework dependencies for fast JVM testing.
 */
class SessionRegistry {
    private val sessions = linkedMapOf<Int, String>()
    private var excludedPackages: Set<String> = emptySet()

    fun setExcludedPackages(packages: Collection<String>) {
        excludedPackages = packages.map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toSet()
    }

    fun onSessionOpened(sessionId: Int, packageName: String): Boolean {
        if (sessionId <= 0) return false
        val pkg = packageName.trim().ifEmpty { "unknown" }
        sessions[sessionId] = pkg
        return !isExcluded(pkg)
    }

    fun onSessionClosed(sessionId: Int) {
        sessions.remove(sessionId)
    }

    fun isExcluded(packageName: String): Boolean =
        excludedPackages.contains(packageName.trim().lowercase())

    fun activeSessions(): List<AudioSessionEntry> =
        sessions.entries.map { (id, pkg) ->
            AudioSessionEntry(sessionId = id, packageName = pkg, excluded = isExcluded(pkg))
        }

    fun eligibleSessionIds(): List<Int> =
        sessions.entries.filter { !isExcluded(it.value) }.map { it.key }

    fun clear() {
        sessions.clear()
    }
}

/**
 * Listens for Android's standard `ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION` and
 * `ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION` broadcasts emitted by music apps
 * (Spotify, YouTube Music, Apple Music, local players, etc.).
 */
class AudioSessionBroadcastMonitor(
    private val context: Context,
    private val registry: SessionRegistry,
    private val onSessionsChanged: (List<AudioSessionEntry>) -> Unit
) {
    private var receiver: BroadcastReceiver? = null

    fun start() {
        stop()
        val filter = IntentFilter().apply {
            addAction(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION)
            addAction(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION)
        }
        val rx = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                intent ?: return
                val sessionId = intent.getIntExtra(AudioEffect.EXTRA_AUDIO_SESSION, -1)
                val pkg = intent.getStringExtra(AudioEffect.EXTRA_PACKAGE_NAME) ?: "unknown"
                when (intent.action) {
                    AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION -> {
                        registry.onSessionOpened(sessionId, pkg)
                        onSessionsChanged(registry.activeSessions())
                    }
                    AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION -> {
                        registry.onSessionClosed(sessionId)
                        onSessionsChanged(registry.activeSessions())
                    }
                }
            }
        }
        ContextCompat.registerReceiver(context, rx, filter, ContextCompat.RECEIVER_EXPORTED)
        receiver = rx
    }

    fun stop() {
        receiver?.let { runCatching { context.unregisterReceiver(it) } }
        receiver = null
    }
}
