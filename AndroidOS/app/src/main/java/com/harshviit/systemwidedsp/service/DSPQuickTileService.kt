package com.harshviit.systemwidedsp.service

import android.content.Context
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Android Quick Settings tile — the Android equivalent of the macOS menu-bar toggle.
 * Lets users toggle SystemWideDSP Active/Bypass directly from the notification shade.
 */
class DSPQuickTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val currentlyBypassed = prefs.getBoolean(KEY_GLOBAL_BYPASS, false)
        prefs.edit().putBoolean(KEY_GLOBAL_BYPASS, !currentlyBypassed).apply()
        refreshTile()
    }

    private fun refreshTile() {
        val tile = qsTile ?: return
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val bypassed = prefs.getBoolean(KEY_GLOBAL_BYPASS, false)
        tile.label = "SystemDSP"
        tile.subtitle = if (bypassed) "Bypassed" else "Active"
        tile.state = if (bypassed) Tile.STATE_INACTIVE else Tile.STATE_ACTIVE
        tile.updateTile()
    }

    companion object {
        const val PREFS_NAME = "systemwidedsp_prefs"
        const val KEY_GLOBAL_BYPASS = "global_bypass"
    }
}
