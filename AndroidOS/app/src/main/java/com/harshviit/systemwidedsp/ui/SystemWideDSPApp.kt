package com.harshviit.systemwidedsp.ui

import android.content.Context
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.harshviit.systemwidedsp.audio.AudioSessionBroadcastMonitor
import com.harshviit.systemwidedsp.audio.AudioSessionEntry
import com.harshviit.systemwidedsp.audio.DiagnosticResult
import com.harshviit.systemwidedsp.audio.DiagnosticsRunner
import com.harshviit.systemwidedsp.audio.DynamicsProcessingEngine
import com.harshviit.systemwidedsp.audio.EngineStatus
import com.harshviit.systemwidedsp.audio.SessionRegistry
import com.harshviit.systemwidedsp.audio.TestTonePlayer
import com.harshviit.systemwidedsp.dsp.AutoEQParser
import com.harshviit.systemwidedsp.dsp.BiquadMath
import com.harshviit.systemwidedsp.dsp.BuiltInPresets
import com.harshviit.systemwidedsp.dsp.DSPPreset
import com.harshviit.systemwidedsp.dsp.DeviceProfile
import com.harshviit.systemwidedsp.dsp.FilterType
import com.harshviit.systemwidedsp.dsp.LimitingMode
import com.harshviit.systemwidedsp.dsp.OutputDeviceInfo
import com.harshviit.systemwidedsp.dsp.PEQBand
import com.harshviit.systemwidedsp.service.DSPForegroundService
import com.harshviit.systemwidedsp.service.DSPQuickTileService
import com.harshviit.systemwidedsp.service.DSPRuntimeHolder
import com.harshviit.systemwidedsp.storage.AppBackupPayload
import com.harshviit.systemwidedsp.storage.DeviceProfileMatcher
import com.harshviit.systemwidedsp.storage.PresetJsonStore
import com.harshviit.systemwidedsp.ui.components.EQCurveCanvas
import com.harshviit.systemwidedsp.ui.components.LiquidGlassTutorialOverlay
import com.harshviit.systemwidedsp.ui.theme.DSPColors
import com.harshviit.systemwidedsp.ui.theme.LiquidGlassBackdrop
import com.harshviit.systemwidedsp.ui.theme.dspGlassChipColors
import com.harshviit.systemwidedsp.ui.theme.liquidGlassCard
import java.util.Locale
import java.util.UUID
import kotlin.math.exp
import kotlin.math.ln

private enum class AppTab(val label: String) {
    EQ("EQ"),
    DEVICES("Devices"),
    TEST_LAB("Test Lab")
}

private data class NumericEditRequest(
    val title: String,
    val initialText: String,
    val min: Double,
    val max: Double,
    val suffix: String,
    val onApply: (Double) -> Unit
)

@Composable
fun SystemWideDSPApp() {
    val context = LocalContext.current
    val engine = remember { DSPRuntimeHolder.getEngine(context) }
    val testTone = remember { TestTonePlayer() }
    val sessionRegistry = remember { SessionRegistry() }
    val prefs = remember { context.getSharedPreferences(DSPQuickTileService.PREFS_NAME, Context.MODE_PRIVATE) }

    var activeTab by remember { mutableStateOf(AppTab.EQ) }
    var globalBypass by remember { mutableStateOf(prefs.getBoolean(DSPQuickTileService.KEY_GLOBAL_BYPASS, false)) }
    var bandsLocked by remember { mutableStateOf(true) }
    var activeOnlyFilter by remember { mutableStateOf(false) }
    var currentDevice by remember { mutableStateOf(engine.detectCurrentOutputDevice()) }

    val presets = remember { mutableStateListOf<DSPPreset>().apply { addAll(BuiltInPresets.all) } }
    val deviceProfiles = remember { mutableStateListOf<DeviceProfile>() }
    val excludedPackages = remember { mutableStateListOf<String>() }
    var activeSessions by remember { mutableStateOf<List<AudioSessionEntry>>(emptyList()) }

    var currentPreset by remember { mutableStateOf(BuiltInPresets.all[1]) } // Start on Warm IEM so curve looks alive
    var hasUnsavedEdits by remember { mutableStateOf(false) }
    var selectedBandId by remember { mutableStateOf<Int?>(currentPreset.bands.firstOrNull()?.id) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    val undoStack = remember { mutableStateListOf<DSPPreset>() }
    val redoStack = remember { mutableStateListOf<DSPPreset>() }

    var engineStatus by remember { mutableStateOf(EngineStatus()) }
    var activeAudioSessionId by remember { mutableIntStateOf(0) }
    var isTonePlaying by remember { mutableStateOf(false) }
    var toneFreqHz by remember { mutableDoubleStateOf(440.0) }
    var diagnostics by remember { mutableStateOf<List<DiagnosticResult>>(emptyList()) }

    // Tutorial state
    var showTutorial by remember { mutableStateOf(!prefs.getBoolean("tutorial_done", false)) }
    var tutorialStep by remember { mutableIntStateOf(0) }

    // Dialog states
    var numericDialog by remember { mutableStateOf<NumericEditRequest?>(null) }
    var showAutoEqDialog by remember { mutableStateOf(false) }
    var autoEqBuffer by remember { mutableStateOf("") }
    var showSavePresetDialog by remember { mutableStateOf(false) }
    var newPresetName by remember { mutableStateOf("") }
    var showJsonDialog by remember { mutableStateOf(false) }
    var jsonBuffer by remember { mutableStateOf("") }
    var newExcludedPkg by remember { mutableStateOf("") }

    fun persistState() {
        val customPresets = presets.filter { !it.isBuiltIn }
        val payload = AppBackupPayload(
            presets = customPresets,
            deviceProfiles = deviceProfiles.toList(),
            excludedPackages = excludedPackages.toList()
        )
        prefs.edit().putString("backup_json", PresetJsonStore.encode(payload)).apply()
    }

    fun pushUndoSnapshot() {
        undoStack.add(currentPreset)
        if (undoStack.size > 30) undoStack.removeAt(0)
        redoStack.clear()
    }

    fun mutatePreset(recordUndo: Boolean = false, transform: (DSPPreset) -> DSPPreset) {
        if (recordUndo) pushUndoSnapshot()
        currentPreset = transform(currentPreset)
        hasUnsavedEdits = true
    }

    fun applyEngine() {
        engineStatus = engine.attachAndApply(
            sessionId = activeAudioSessionId,
            preset = currentPreset,
            bypassed = globalBypass,
            sampleRateHz = currentDevice.sampleRateHz
        )
    }

    val sessionMonitor = remember {
        AudioSessionBroadcastMonitor(context, sessionRegistry) { updated ->
            activeSessions = updated
            if (!isTonePlaying) {
                activeAudioSessionId = updated.lastOrNull()?.sessionId ?: 0
            }
        }
    }

    // Restore persisted custom presets / profiles once
    LaunchedEffect(Unit) {
        prefs.getString("backup_json", null)?.let { raw ->
            runCatching { PresetJsonStore.decode(raw) }.getOrNull()?.let { payload ->
                payload.presets.forEach { custom ->
                    if (presets.none { it.id == custom.id }) presets.add(custom)
                }
                deviceProfiles.clear()
                deviceProfiles.addAll(payload.deviceProfiles)
                excludedPackages.clear()
                excludedPackages.addAll(payload.excludedPackages)
                sessionRegistry.setExcludedPackages(excludedPackages)
            }
        }
        runCatching { sessionMonitor.start() }
        engine.startMonitoringDevices { detected ->
            currentDevice = detected
            val bound = DeviceProfileMatcher.resolveBoundPreset(detected, deviceProfiles, presets)
            if (bound != null) {
                currentPreset = bound
                hasUnsavedEdits = false
            }
        }
        applyEngine()
        diagnostics = DiagnosticsRunner.runAll(engine)
    }

    LaunchedEffect(globalBypass) {
        prefs.edit().putBoolean(DSPQuickTileService.KEY_GLOBAL_BYPASS, globalBypass).apply()
    }

    LaunchedEffect(showTutorial, tutorialStep) {
        if (showTutorial) {
            activeTab = when (tutorialStep) {
                0, 1 -> AppTab.EQ
                2 -> AppTab.DEVICES
                else -> AppTab.TEST_LAB
            }
        }
    }

    LaunchedEffect(currentPreset, globalBypass, activeAudioSessionId, currentDevice.sampleRateHz) {
        applyEngine()
    }

    DisposableEffect(Unit) {
        DSPForegroundService.start(context)
        onDispose {
            testTone.stop()
            sessionMonitor.stop()
            engine.stopMonitoringDevices()
            // Do NOT release engine here — DSPForegroundService keeps it alive across Recents swipes.
        }
    }

    val autoPreampDB = remember(currentPreset.bands, currentPreset.autoPreampEnabled, currentPreset.peqEnabled, currentDevice.sampleRateHz) {
        BiquadMath.computeAutoPreampDB(
            bands = currentPreset.bands,
            sampleRate = currentDevice.sampleRateHz.toDouble(),
            enabled = currentPreset.autoPreampEnabled && currentPreset.peqEnabled
        )
    }

    LiquidGlassBackdrop {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 14.dp, vertical = 10.dp)
        ) {
            // Floating Liquid Glass Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp), elevation = 6.dp)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            text = "SystemWideDSP",
                            color = DSPColors.TextPrimary,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 18.sp
                        )
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(if (globalBypass) DSPColors.AmberAccent else if (engineStatus.attached) DSPColors.LimeAccent else DSPColors.CyanAccent)
                        )
                    }
                    Text(
                        text = "${currentDevice.name} · ${currentDevice.sampleRateHz / 1000.0} kHz" +
                            if (currentDevice.isSimulated) " [SIM]" else "",
                        color = DSPColors.TextSecondary,
                        fontSize = 11.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = if (globalBypass) "Bypass" else "Active",
                        color = if (globalBypass) DSPColors.AmberAccent else DSPColors.LimeAccent,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium
                    )
                    Switch(
                        checked = !globalBypass,
                        onCheckedChange = { globalBypass = !it },
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = Color.White,
                            checkedTrackColor = DSPColors.LimeAccent,
                            uncheckedTrackColor = Color(0x44FFFFFF)
                        )
                    )
                }
            }

            if (statusMessage != null) {
                Spacer(Modifier.height(6.dp))
                Text(
                    text = statusMessage!!,
                    color = DSPColors.CyanAccent,
                    fontSize = 11.sp,
                    modifier = Modifier.padding(horizontal = 6.dp)
                )
            }

            Spacer(Modifier.height(10.dp))

            // Main scrollable tab body
            Box(modifier = Modifier.weight(1f)) {
                when (activeTab) {
                    AppTab.EQ -> EQTabScreen(
                        preset = currentPreset,
                        presets = presets,
                        hasUnsavedEdits = hasUnsavedEdits,
                        selectedBandId = selectedBandId,
                        bandsLocked = bandsLocked,
                        activeOnly = activeOnlyFilter,
                        autoPreampDB = autoPreampDB,
                        canUndo = undoStack.isNotEmpty(),
                        canRedo = redoStack.isNotEmpty(),
                        sampleRateHz = currentDevice.sampleRateHz,
                        onSelectPreset = { p ->
                            pushUndoSnapshot()
                            currentPreset = p
                            selectedBandId = p.bands.firstOrNull()?.id
                            hasUnsavedEdits = false
                            statusMessage = "Loaded preset '${p.name}'."
                        },
                        onSavePresetClick = {
                            newPresetName = if (currentPreset.isBuiltIn) "${currentPreset.name} Custom" else currentPreset.name
                            showSavePresetDialog = true
                        },
                        onTogglePeq = { mutatePreset(true) { p -> p.copy(peqEnabled = it) } },
                        onToggleLock = { bandsLocked = !bandsLocked },
                        onToggleActiveOnly = { activeOnlyFilter = !activeOnlyFilter },
                        onUndo = {
                            if (undoStack.isNotEmpty()) {
                                redoStack.add(currentPreset)
                                currentPreset = undoStack.removeAt(undoStack.lastIndex)
                            }
                        },
                        onRedo = {
                            if (redoStack.isNotEmpty()) {
                                undoStack.add(currentPreset)
                                currentPreset = redoStack.removeAt(redoStack.lastIndex)
                            }
                        },
                        onAddBand = {
                            if (currentPreset.bands.size < BuiltInPresets.MAX_BANDS) {
                                mutatePreset(true) { p ->
                                    val nextId = (p.bands.maxOfOrNull { it.id } ?: 0) + 1
                                    p.copy(bands = p.bands + PEQBand(nextId, true, FilterType.PEAKING, 1000.0, 0.0, 1.41))
                                }
                                selectedBandId = currentPreset.bands.lastOrNull()?.id
                            }
                        },
                        onDeleteBand = { id ->
                            if (currentPreset.bands.size > 1) {
                                mutatePreset(true) { p ->
                                    p.copy(bands = p.bands.filterNot { it.id == id })
                                }
                                selectedBandId = currentPreset.bands.firstOrNull()?.id
                                statusMessage = "Removed Band $id."
                            }
                        },
                        onFlatten = {
                            mutatePreset(true) { p ->
                                p.copy(bands = p.bands.map { it.copy(gainDB = 0.0) })
                            }
                        },
                        onOpenAutoEq = {
                            autoEqBuffer = AutoEQParser.export(currentPreset.manualPreampDB + autoPreampDB, currentPreset.bands)
                            showAutoEqDialog = true
                        },
                        onSelectBand = { selectedBandId = it },
                        onDragStart = { pushUndoSnapshot() },
                        onDragBand = { id, freq, gain ->
                            mutatePreset(false) { p ->
                                p.copy(bands = p.bands.map { if (it.id == id) it.copy(frequency = freq, gainDB = gain) else it })
                            }
                        },
                        onUpdateBand = { updated ->
                            mutatePreset(false) { p ->
                                p.copy(bands = p.bands.map { if (it.id == updated.id) updated else it })
                            }
                        },
                        onUpdateManualPreamp = { db -> mutatePreset(false) { it.copy(manualPreampDB = db) } },
                        onToggleAutoPreamp = { mutatePreset(true) { it.copy(autoPreampEnabled = !it.autoPreampEnabled) } },
                        onSelectLimitingMode = { mode -> mutatePreset(true) { it.copy(limitingMode = mode) } },
                        onRequestNumericEdit = { numericDialog = it }
                    )

                    AppTab.DEVICES -> DevicesTabScreen(
                        currentDevice = currentDevice,
                        presets = presets,
                        deviceProfiles = deviceProfiles,
                        excludedPackages = excludedPackages,
                        newExcludedPkg = newExcludedPkg,
                        onNewExcludedPkgChange = { newExcludedPkg = it },
                        onAddExcluded = {
                            val trimmed = newExcludedPkg.trim()
                            if (trimmed.isNotEmpty() && !excludedPackages.contains(trimmed)) {
                                excludedPackages.add(trimmed)
                                sessionRegistry.setExcludedPackages(excludedPackages)
                                newExcludedPkg = ""
                                persistState()
                            }
                        },
                        onRemoveExcluded = { pkg ->
                            excludedPackages.remove(pkg)
                            sessionRegistry.setExcludedPackages(excludedPackages)
                            persistState()
                        },
                        onBindPreset = { dev, presetId ->
                            val idx = deviceProfiles.indexOfFirst { it.deviceKey == dev.key }
                            val updated = DeviceProfile(dev.key, dev.name, dev.transportLabel, presetId)
                            if (idx >= 0) deviceProfiles[idx] = updated else deviceProfiles.add(updated)
                            persistState()
                            statusMessage = "Updated binding for ${dev.name}."
                        },
                        onDeletePreset = { preset ->
                            presets.removeAll { it.id == preset.id }
                            persistState()
                            statusMessage = "Deleted preset '${preset.name}'."
                        },
                        onOpenBackupJson = {
                            jsonBuffer = PresetJsonStore.encode(
                                AppBackupPayload(
                                    presets = presets.filter { !it.isBuiltIn },
                                    deviceProfiles = deviceProfiles.toList(),
                                    excludedPackages = excludedPackages.toList()
                                )
                            )
                            showJsonDialog = true
                        },
                        onReplayTutorial = {
                            tutorialStep = 0
                            activeTab = AppTab.EQ
                            showTutorial = true
                        }
                    )

                    AppTab.TEST_LAB -> TestLabTabScreen(
                        engineStatus = engineStatus,
                        currentDevice = currentDevice,
                        activeSessions = activeSessions,
                        diagnostics = diagnostics,
                        isTonePlaying = isTonePlaying,
                        toneFreqHz = toneFreqHz,
                        onToneFreqChange = { f ->
                            toneFreqHz = f
                            if (isTonePlaying) {
                                testTone.start(frequencyHz = f, sampleRateHz = currentDevice.sampleRateHz) { sid ->
                                    activeAudioSessionId = sid
                                }
                            }
                        },
                        onToggleTone = {
                            if (isTonePlaying) {
                                testTone.stop()
                                isTonePlaying = false
                                val fallbackSession = activeSessions.lastOrNull()?.sessionId ?: 0
                                activeAudioSessionId = fallbackSession
                                statusMessage = if (fallbackSession == 0) {
                                    "Stopped test tone; re-attached to global session 0."
                                } else {
                                    "Stopped test tone; re-attached to media session $fallbackSession."
                                }
                            } else {
                                testTone.start(frequencyHz = toneFreqHz, sampleRateHz = currentDevice.sampleRateHz) { sid ->
                                    activeAudioSessionId = sid
                                    statusMessage = "Routing safe -18 dBFS tone through session $sid."
                                }
                                isTonePlaying = true
                            }
                        },
                        onRunDiagnostics = {
                            applyEngine()
                            diagnostics = DiagnosticsRunner.runAll(engine)
                            statusMessage = "Diagnostics complete (${diagnostics.count { it.passed }}/${diagnostics.size} passed)."
                        },
                        onResetEngine = {
                            engineStatus = engine.hardResetAndReapply(
                                sessionId = activeAudioSessionId,
                                preset = currentPreset,
                                bypassed = globalBypass,
                                sampleRateHz = currentDevice.sampleRateHz
                            )
                            statusMessage = "Audio engine cleanly reset & re-attached."
                        },
                        onSimulateDevice = { simulated ->
                            currentDevice = simulated
                            val bound = DeviceProfileMatcher.resolveBoundPreset(simulated, deviceProfiles, presets)
                            if (bound != null) {
                                currentPreset = bound
                                hasUnsavedEdits = false
                                statusMessage = "Simulated '${simulated.name}' → auto-loaded '${bound.name}'."
                            } else {
                                statusMessage = "Simulated output '${simulated.name}'."
                            }
                        }
                    )
                }
            }

            Spacer(Modifier.height(10.dp))

            // Floating Liquid Glass Navigation Pill
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(28.dp), elevation = 14.dp)
                    .padding(6.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                AppTab.entries.forEach { tab ->
                    val selected = tab == activeTab
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(22.dp))
                            .background(
                                if (selected) Brush.horizontalGradient(listOf(DSPColors.CyanAccent.copy(alpha = 0.28f), DSPColors.LimeAccent.copy(alpha = 0.34f)))
                                else Brush.horizontalGradient(listOf(Color.Transparent, Color.Transparent))
                            )
                            .border(
                                width = if (selected) 1.dp else 0.dp,
                                color = if (selected) DSPColors.LimeAccent.copy(alpha = 0.7f) else Color.Transparent,
                                shape = RoundedCornerShape(22.dp)
                            )
                            .clickable { activeTab = tab }
                            .padding(vertical = 10.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            text = tab.label,
                            color = if (selected) DSPColors.TextPrimary else DSPColors.TextSecondary,
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                            fontSize = 13.sp
                        )
                    }
                }
            }
        }

        if (showTutorial) {
            LiquidGlassTutorialOverlay(
                stepIndex = tutorialStep,
                onBack = { if (tutorialStep > 0) tutorialStep -= 1 },
                onNextOrDone = {
                    if (tutorialStep < 4) {
                        tutorialStep += 1
                    } else {
                        showTutorial = false
                        prefs.edit().putBoolean("tutorial_done", true).apply()
                    }
                },
                onSkip = {
                    showTutorial = false
                    prefs.edit().putBoolean("tutorial_done", true).apply()
                }
            )
        }
    }

    // Numeric keyboard entry dialog (Android equivalent of macOS right-click popup)
    numericDialog?.let { req ->
        var text by remember(req) { mutableStateOf(req.initialText) }
        AlertDialog(
            onDismissRequest = { numericDialog = null },
            title = { Text(req.title) },
            text = {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    label = { Text("${req.min} … ${req.max} ${req.suffix}") },
                    singleLine = true
                )
            },
            confirmButton = {
                Button(onClick = {
                    text.trim().toDoubleOrNull()?.let { v ->
                        req.onApply(v.coerceIn(req.min, req.max))
                    }
                    numericDialog = null
                }) { Text("Apply") }
            },
            dismissButton = {
                TextButton(onClick = { numericDialog = null }) { Text("Cancel") }
            }
        )
    }

    // Save Preset Dialog
    if (showSavePresetDialog) {
        AlertDialog(
            onDismissRequest = { showSavePresetDialog = false },
            title = { Text("Save Preset") },
            text = {
                OutlinedTextField(
                    value = newPresetName,
                    onValueChange = { newPresetName = it },
                    label = { Text("Preset name (e.g. Moondrop LAN)") },
                    singleLine = true
                )
            },
            confirmButton = {
                Button(onClick = {
                    val trimmed = newPresetName.trim()
                    if (trimmed.isNotEmpty()) {
                        val saved = currentPreset.copy(
                            id = UUID.randomUUID().toString(),
                            name = trimmed,
                            isBuiltIn = false
                        )
                        presets.add(saved)
                        currentPreset = saved
                        hasUnsavedEdits = false
                        persistState()
                        statusMessage = "Saved preset '$trimmed'."
                    }
                    showSavePresetDialog = false
                }) { Text("Save") }
            },
            dismissButton = {
                TextButton(onClick = { showSavePresetDialog = false }) { Text("Cancel") }
            }
        )
    }

    // AutoEQ Import/Export Dialog
    if (showAutoEqDialog) {
        AlertDialog(
            onDismissRequest = { showAutoEqDialog = false },
            title = { Text("AutoEQ .txt Import / Export") },
            text = {
                OutlinedTextField(
                    value = autoEqBuffer,
                    onValueChange = { autoEqBuffer = it },
                    modifier = Modifier.fillMaxWidth().height(220.dp),
                    textStyle = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Monospace, fontSize = 11.sp),
                    label = { Text("Paste AutoEQ profile or copy export") }
                )
            },
            confirmButton = {
                Button(onClick = {
                    val parsed = AutoEQParser.parse(autoEqBuffer)
                    if (parsed.bands.isNotEmpty()) {
                        mutatePreset(true) { p ->
                            p.copy(bands = parsed.bands, manualPreampDB = parsed.preampDB)
                        }
                        selectedBandId = parsed.bands.first().id
                        statusMessage = "Imported ${parsed.bands.size} bands from AutoEQ."
                    } else {
                        statusMessage = "No valid AutoEQ filter lines found."
                    }
                    showAutoEqDialog = false
                }) { Text("Import") }
            },
            dismissButton = {
                TextButton(onClick = { showAutoEqDialog = false }) { Text("Close") }
            }
        )
    }

    // JSON Backup/Restore Dialog
    if (showJsonDialog) {
        AlertDialog(
            onDismissRequest = { showJsonDialog = false },
            title = { Text("JSON Backup & Restore") },
            text = {
                OutlinedTextField(
                    value = jsonBuffer,
                    onValueChange = { jsonBuffer = it },
                    modifier = Modifier.fillMaxWidth().height(240.dp),
                    textStyle = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Monospace, fontSize = 10.sp),
                    label = { Text("Backup JSON") }
                )
            },
            confirmButton = {
                Button(onClick = {
                    runCatching { PresetJsonStore.decode(jsonBuffer) }
                        .onSuccess { restored ->
                            presets.removeAll { !it.isBuiltIn }
                            presets.addAll(restored.presets)
                            deviceProfiles.clear()
                            deviceProfiles.addAll(restored.deviceProfiles)
                            excludedPackages.clear()
                            excludedPackages.addAll(restored.excludedPackages)
                            sessionRegistry.setExcludedPackages(excludedPackages)
                            persistState()
                            statusMessage = "Restored ${restored.presets.size} presets & ${restored.deviceProfiles.size} devices."
                        }
                        .onFailure { err ->
                            statusMessage = "Invalid JSON: ${err.message}"
                        }
                    showJsonDialog = false
                }) { Text("Restore") }
            },
            dismissButton = {
                TextButton(onClick = { showJsonDialog = false }) { Text("Close") }
            }
        )
    }
}

@Composable
private fun EQTabScreen(
    preset: DSPPreset,
    presets: List<DSPPreset>,
    hasUnsavedEdits: Boolean,
    selectedBandId: Int?,
    bandsLocked: Boolean,
    activeOnly: Boolean,
    autoPreampDB: Double,
    canUndo: Boolean,
    canRedo: Boolean,
    sampleRateHz: Int,
    onSelectPreset: (DSPPreset) -> Unit,
    onSavePresetClick: () -> Unit,
    onTogglePeq: (Boolean) -> Unit,
    onToggleLock: () -> Unit,
    onToggleActiveOnly: () -> Unit,
    onUndo: () -> Unit,
    onRedo: () -> Unit,
    onAddBand: () -> Unit,
    onDeleteBand: (Int) -> Unit,
    onFlatten: () -> Unit,
    onOpenAutoEq: () -> Unit,
    onSelectBand: (Int) -> Unit,
    onDragStart: () -> Unit,
    onDragBand: (Int, Double, Double) -> Unit,
    onUpdateBand: (PEQBand) -> Unit,
    onUpdateManualPreamp: (Double) -> Unit,
    onToggleAutoPreamp: () -> Unit,
    onSelectLimitingMode: (LimitingMode) -> Unit,
    onRequestNumericEdit: (NumericEditRequest) -> Unit
) {
    var presetMenuExpanded by remember { mutableStateOf(false) }
    val selectedBand = preset.bands.firstOrNull { it.id == selectedBandId } ?: preset.bands.firstOrNull()
    val visibleBands = if (activeOnly) preset.bands.filter { it.enabled && kotlin.math.abs(it.gainDB) > 0.01 } else preset.bands

    LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // Preset & action bar
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Box {
                        OutlinedButton(onClick = { presetMenuExpanded = true }) {
                            Text(
                                text = preset.name + if (hasUnsavedEdits) " *" else "",
                                color = if (hasUnsavedEdits) DSPColors.AmberAccent else DSPColors.TextPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        DropdownMenu(expanded = presetMenuExpanded, onDismissRequest = { presetMenuExpanded = false }) {
                            presets.forEach { p ->
                                DropdownMenuItem(
                                    text = { Text(if (p.isBuiltIn) "${p.name} (Built-in)" else p.name) },
                                    onClick = {
                                        presetMenuExpanded = false
                                        onSelectPreset(p)
                                    }
                                )
                            }
                        }
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        FilterChip(
                            selected = bandsLocked,
                            onClick = onToggleLock,
                            colors = dspGlassChipColors(),
                            label = { Text(if (bandsLocked) "Locked" else "Lock", fontSize = 11.sp, maxLines = 1, softWrap = false) }
                        )
                        Switch(
                            checked = preset.peqEnabled,
                            onCheckedChange = onTogglePeq,
                            colors = SwitchDefaults.colors(checkedTrackColor = DSPColors.LimeAccent)
                        )
                    }
                }

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    val compactPad = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                    TextButton(onClick = onSavePresetClick, contentPadding = compactPad) {
                        Text("Save", fontSize = 12.sp, maxLines = 1, softWrap = false)
                    }
                    TextButton(onClick = onUndo, enabled = canUndo, contentPadding = compactPad) {
                        Text("Undo", fontSize = 12.sp, maxLines = 1, softWrap = false)
                    }
                    TextButton(onClick = onRedo, enabled = canRedo, contentPadding = compactPad) {
                        Text("Redo", fontSize = 12.sp, maxLines = 1, softWrap = false)
                    }
                    TextButton(onClick = onOpenAutoEq, contentPadding = compactPad) {
                        Text("AutoEQ", fontSize = 12.sp, maxLines = 1, softWrap = false)
                    }
                    TextButton(onClick = onFlatten, enabled = !bandsLocked, contentPadding = compactPad) {
                        Text("Flatten", fontSize = 12.sp, maxLines = 1, softWrap = false)
                    }
                }
            }
        }

        // Interactive Curve Card
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(22.dp))
                    .padding(10.dp)
            ) {
                EQCurveCanvas(
                    bands = preset.bands,
                    selectedBandId = selectedBandId,
                    locked = bandsLocked,
                    enabled = preset.peqEnabled,
                    sampleRate = sampleRateHz.toDouble(),
                    onSelectBand = onSelectBand,
                    onDragStart = onDragStart,
                    onDragBand = onDragBand
                )
            }
        }

        // Quick-access Horizontal Band Selector Strip (so every band is 1 tap away)
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                preset.bands.forEach { band ->
                    val isSel = band.id == selectedBandId
                    FilterChip(
                        selected = isSel,
                        onClick = { onSelectBand(band.id) },
                        colors = dspGlassChipColors(),
                        label = {
                            val freqShort = if (band.frequency >= 1000) {
                                String.format(Locale.US, "%.1fk", band.frequency / 1000.0)
                            } else {
                                String.format(Locale.US, "%.0f", band.frequency)
                            }
                            Text(
                                text = "B${band.id} · $freqShort",
                                fontSize = 11.sp,
                                maxLines = 1,
                                softWrap = false,
                                fontWeight = if (isSel) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (isSel) DSPColors.LimeAccent else DSPColors.TextPrimary
                            )
                        }
                    )
                }
                if (preset.bands.size < BuiltInPresets.MAX_BANDS) {
                    FilterChip(
                        selected = false,
                        onClick = onAddBand,
                        enabled = !bandsLocked,
                        colors = dspGlassChipColors(),
                        label = {
                            Text("+ Band", fontSize = 11.sp, maxLines = 1, softWrap = false, color = DSPColors.CyanAccent)
                        }
                    )
                }
            }
        }

        // Selected Band Editor (moved above Headroom so sliders are immediately visible)
        if (selectedBand != null) {
            item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .liquidGlassCard(RoundedCornerShape(20.dp))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            "Band ${selectedBand.id} · ${selectedBand.type.label}",
                            color = DSPColors.TextPrimary,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp,
                            maxLines = 1
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                            TextButton(
                                onClick = { onDeleteBand(selectedBand.id) },
                                enabled = !bandsLocked && preset.bands.size > 1,
                                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp)
                            ) {
                                Text(
                                    text = "Remove",
                                    color = if (!bandsLocked && preset.bands.size > 1) DSPColors.DangerRed else DSPColors.TextSecondary.copy(alpha = 0.4f),
                                    fontSize = 11.sp,
                                    maxLines = 1,
                                    softWrap = false
                                )
                            }
                            Text(
                                text = if (selectedBand.enabled) "On" else "Off",
                                color = if (selectedBand.enabled) DSPColors.LimeAccent else DSPColors.TextSecondary,
                                fontSize = 11.sp
                            )
                            Switch(
                                checked = selectedBand.enabled,
                                onCheckedChange = { if (!bandsLocked) onUpdateBand(selectedBand.copy(enabled = it)) },
                                colors = SwitchDefaults.colors(checkedTrackColor = DSPColors.LimeAccent)
                            )
                        }
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        FilterType.entries.forEach { t ->
                            FilterChip(
                                selected = selectedBand.type == t,
                                onClick = { if (!bandsLocked) onUpdateBand(selectedBand.copy(type = t)) },
                                colors = dspGlassChipColors(),
                                label = { Text(t.code, fontSize = 11.sp, maxLines = 1, softWrap = false) }
                            )
                        }
                    }

                    val logRatio = ln(20_000.0 / 20.0)
                    val freqNorm = (ln(selectedBand.frequency.coerceIn(20.0, 20_000.0) / 20.0) / logRatio).toFloat()
                    BandSliderRow(
                        label = "Frequency",
                        valueText = if (selectedBand.frequency >= 1000) String.format(Locale.US, "%.2f kHz", selectedBand.frequency / 1000.0) else String.format(Locale.US, "%.0f Hz", selectedBand.frequency),
                        sliderValue = freqNorm,
                        range = 0f..1f,
                        enabled = !bandsLocked,
                        onValueChange = { norm -> onUpdateBand(selectedBand.copy(frequency = 20.0 * exp(norm * logRatio))) },
                        onTapValue = {
                            onRequestNumericEdit(
                                NumericEditRequest("Frequency", "%.1f".format(Locale.US, selectedBand.frequency), 20.0, 20_000.0, "Hz") {
                                    onUpdateBand(selectedBand.copy(frequency = it))
                                }
                            )
                        }
                    )

                    BandSliderRow(
                        label = "Gain",
                        valueText = String.format(Locale.US, "%+.1f dB", selectedBand.gainDB),
                        sliderValue = selectedBand.gainDB.toFloat(),
                        range = -24f..24f,
                        enabled = !bandsLocked,
                        onValueChange = { onUpdateBand(selectedBand.copy(gainDB = it.toDouble())) },
                        onTapValue = {
                            onRequestNumericEdit(
                                NumericEditRequest("Gain", "%.1f".format(Locale.US, selectedBand.gainDB), -24.0, 24.0, "dB") {
                                    onUpdateBand(selectedBand.copy(gainDB = it))
                                }
                            )
                        }
                    )

                    BandSliderRow(
                        label = "Q Factor",
                        valueText = String.format(Locale.US, "%.2f", selectedBand.q),
                        sliderValue = selectedBand.q.toFloat(),
                        range = 0.1f..12f,
                        enabled = !bandsLocked,
                        onValueChange = { onUpdateBand(selectedBand.copy(q = it.toDouble())) },
                        onTapValue = {
                            onRequestNumericEdit(
                                NumericEditRequest("Q Factor", "%.2f".format(Locale.US, selectedBand.q), 0.1, 12.0, "") {
                                    onUpdateBand(selectedBand.copy(q = it))
                                }
                            )
                        }
                    )
                }
            }
        }

        // Headroom & Limiting Card
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("Headroom & Limiting", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                    Text(
                        text = String.format(Locale.US, "Auto %.1f dB", autoPreampDB),
                        color = DSPColors.LimeAccent,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace
                    )
                }

                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    Text("Manual Preamp", color = DSPColors.TextSecondary, fontSize = 12.sp)
                    Text(
                        text = String.format(Locale.US, "%+.1f dB", preset.manualPreampDB),
                        color = DSPColors.CyanAccent,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        modifier = Modifier.clickable {
                            onRequestNumericEdit(
                                NumericEditRequest("Manual Preamp", "%.1f".format(Locale.US, preset.manualPreampDB), -24.0, 12.0, "dB", onUpdateManualPreamp)
                            )
                        }
                    )
                }
                Slider(
                    value = preset.manualPreampDB.toFloat(),
                    onValueChange = { onUpdateManualPreamp(it.toDouble()) },
                    valueRange = -24f..12f,
                    colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = DSPColors.LimeAccent)
                )

                // macOS-style Preamp | Limiter segmented pill matching SystemDSP popover
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(DSPColors.InsetPill)
                        .padding(3.dp),
                    horizontalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    val preampSelected = preset.limitingMode == LimitingMode.PREAMP_REDUCTION
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(8.dp))
                            .background(if (preampSelected) DSPColors.LimeAccent else Color.Transparent)
                            .clickable { onSelectLimitingMode(LimitingMode.PREAMP_REDUCTION) }
                            .padding(vertical = 7.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            text = "Preamp",
                            color = if (preampSelected) Color(0xFF0E1705) else DSPColors.TextPrimary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1
                        )
                    }
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(8.dp))
                            .background(if (!preampSelected) DSPColors.LimeAccent else Color.Transparent)
                            .clickable { onSelectLimitingMode(LimitingMode.DYNAMIC_LIMITER) }
                            .padding(vertical = 7.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            text = "Limiter",
                            color = if (!preampSelected) Color(0xFF0E1705) else DSPColors.TextPrimary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1
                        )
                    }
                }

                Row(
                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    FilterChip(
                        selected = preset.autoPreampEnabled,
                        onClick = onToggleAutoPreamp,
                        colors = dspGlassChipColors(),
                        label = { Text("Auto-Preamp", fontSize = 11.sp, maxLines = 1, softWrap = false) }
                    )
                    FilterChip(
                        selected = activeOnly,
                        onClick = onToggleActiveOnly,
                        colors = dspGlassChipColors(),
                        label = { Text("Active only", fontSize = 11.sp, maxLines = 1, softWrap = false) }
                    )
                }
            }
        }

        // Compact band list
        items(visibleBands, key = { it.id }) { band ->
            val isSel = band.id == selectedBandId
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(14.dp), elevation = 3.dp)
                    .clickable { onSelectBand(band.id) }
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(
                        modifier = Modifier
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(if (isSel) DSPColors.LimeAccent else if (band.enabled) DSPColors.CyanAccent else DSPColors.TextSecondary.copy(alpha = 0.4f))
                    )
                    Text("B${band.id} · ${band.type.code}", color = DSPColors.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    Text(
                        text = if (band.frequency >= 1000) String.format(Locale.US, "%.2f kHz", band.frequency / 1000.0) else String.format(Locale.US, "%.0f Hz", band.frequency),
                        color = DSPColors.TextSecondary,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace
                    )
                }
                Text(
                    text = String.format(Locale.US, "%+.1f dB · Q %.2f", band.gainDB, band.q),
                    color = if (isSel) DSPColors.LimeAccent else DSPColors.TextPrimary,
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace
                )
            }
        }
    }
}

@Composable
private fun BandSliderRow(
    label: String,
    valueText: String,
    sliderValue: Float,
    range: ClosedFloatingPointRange<Float>,
    enabled: Boolean,
    onValueChange: (Float) -> Unit,
    onTapValue: () -> Unit
) {
    Column {
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(label, color = DSPColors.TextSecondary, fontSize = 12.sp)
            Text(
                text = valueText,
                color = DSPColors.CyanAccent,
                fontSize = 12.sp,
                fontFamily = FontFamily.Monospace,
                modifier = Modifier.clickable(enabled = enabled) { onTapValue() }
            )
        }
        Slider(
            value = sliderValue.coerceIn(range.start, range.endInclusive),
            onValueChange = onValueChange,
            valueRange = range,
            enabled = enabled,
            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = DSPColors.LimeAccent)
        )
    }
}

@Composable
private fun DevicesTabScreen(
    currentDevice: OutputDeviceInfo,
    presets: List<DSPPreset>,
    deviceProfiles: List<DeviceProfile>,
    excludedPackages: List<String>,
    newExcludedPkg: String,
    onNewExcludedPkgChange: (String) -> Unit,
    onAddExcluded: () -> Unit,
    onRemoveExcluded: (String) -> Unit,
    onBindPreset: (OutputDeviceInfo, String?) -> Unit,
    onDeletePreset: (DSPPreset) -> Unit,
    onOpenBackupJson: () -> Unit,
    onReplayTutorial: () -> Unit
) {
    var bindMenuExpanded by remember { mutableStateOf(false) }
    val currentBoundId = deviceProfiles.firstOrNull { it.deviceKey == currentDevice.key }?.boundPresetId
    val currentBoundName = presets.firstOrNull { it.id == currentBoundId }?.name ?: "Remember Last"

    LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text("Active Output Device", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Text(currentDevice.name, color = DSPColors.LimeAccent, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                Text("${currentDevice.transportLabel} · ${currentDevice.sampleRateHz} Hz · ${currentDevice.channelCount} ch", color = DSPColors.TextSecondary, fontSize = 12.sp)
                Box {
                    OutlinedButton(onClick = { bindMenuExpanded = true }) {
                        Text("Bound Preset: $currentBoundName", fontSize = 12.sp)
                    }
                    DropdownMenu(expanded = bindMenuExpanded, onDismissRequest = { bindMenuExpanded = false }) {
                        DropdownMenuItem(text = { Text("Remember Last") }, onClick = {
                            bindMenuExpanded = false
                            onBindPreset(currentDevice, null)
                        })
                        presets.forEach { p ->
                            DropdownMenuItem(text = { Text(p.name) }, onClick = {
                                bindMenuExpanded = false
                                onBindPreset(currentDevice, p.id)
                            })
                        }
                    }
                }
            }
        }

        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Text("Backup & Restore", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    Button(
                        onClick = onOpenBackupJson,
                        colors = ButtonDefaults.buttonColors(containerColor = DSPColors.LimeAccent, contentColor = Color(0xFF0A1405))
                    ) { Text("JSON", fontSize = 12.sp) }
                }
                Text("Portable JSON compatible with your SystemWideDSP presets and device bindings.", color = DSPColors.TextSecondary, fontSize = 12.sp)
            }
        }

        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text("Excluded Apps", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        value = newExcludedPkg,
                        onValueChange = onNewExcludedPkgChange,
                        label = { Text("Package name") },
                        singleLine = true,
                        modifier = Modifier.weight(1f)
                    )
                    Button(onClick = onAddExcluded) { Text("Add") }
                }
                if (excludedPackages.isEmpty()) {
                    Text("No apps excluded.", color = DSPColors.TextSecondary, fontSize = 12.sp)
                } else {
                    excludedPackages.forEach { pkg ->
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text(pkg, color = DSPColors.TextPrimary, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                            TextButton(onClick = { onRemoveExcluded(pkg) }) { Text("Remove", color = DSPColors.DangerRed, fontSize = 11.sp) }
                        }
                    }
                }
            }
        }

        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text("Custom Presets", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                val customs = presets.filter { !it.isBuiltIn }
                if (customs.isEmpty()) {
                    Text("Save a preset in the EQ tab to manage it here.", color = DSPColors.TextSecondary, fontSize = 12.sp)
                } else {
                    customs.forEach { p ->
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text("${p.name} (${p.bands.size} bands)", color = DSPColors.TextPrimary, fontSize = 13.sp)
                            TextButton(onClick = { onDeletePreset(p) }) { Text("Delete", color = DSPColors.DangerRed, fontSize = 11.sp) }
                        }
                    }
                }
            }
        }

        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text("Guided Walkthrough", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                    Text("Replay the 4-step Liquid Glass tutorial.", color = DSPColors.TextSecondary, fontSize = 11.sp)
                }
                OutlinedButton(onClick = onReplayTutorial) { Text("Replay", fontSize = 12.sp) }
            }
        }
    }
}

@Composable
private fun TestLabTabScreen(
    engineStatus: EngineStatus,
    currentDevice: OutputDeviceInfo,
    activeSessions: List<AudioSessionEntry>,
    diagnostics: List<DiagnosticResult>,
    isTonePlaying: Boolean,
    toneFreqHz: Double,
    onToneFreqChange: (Double) -> Unit,
    onToggleTone: () -> Unit,
    onRunDiagnostics: () -> Unit,
    onResetEngine: () -> Unit,
    onSimulateDevice: (OutputDeviceInfo) -> Unit
) {
    val simulatedDevices = remember {
        listOf(
            OutputDeviceInfo("sim:speaker", "Phone Speaker", "Built-in", 48_000, 2, true),
            OutputDeviceInfo("sim:usb-dac", "USB-C Dongle DAC", "USB-C DAC", 48_000, 2, true),
            OutputDeviceInfo("sim:bt-iem", "Bluetooth IEMs", "Bluetooth A2DP", 48_000, 2, true),
            OutputDeviceInfo("sim:wired", "Wired 3.5mm", "Wired 3.5mm", 48_000, 2, true)
        )
    }

    LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("Emulator Engine Status", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    OutlinedButton(
                        onClick = onResetEngine,
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                    ) {
                        Text("Reset Engine", fontSize = 11.sp, maxLines = 1, softWrap = false)
                    }
                }
                Text("Device: ${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})", color = DSPColors.TextSecondary, fontSize = 12.sp)
                Text("Session: ${engineStatus.sessionId} · Bands: ${engineStatus.appliedBandCount} · Preamp: ${"%.2f".format(Locale.US, engineStatus.computedPreampDB)} dB", color = DSPColors.CyanAccent, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                Text(
                    text = if (activeSessions.isEmpty()) "Tracked Broadcast Sessions: none yet"
                    else "Tracked Broadcast Sessions (${activeSessions.size}): " + activeSessions.joinToString { "${it.packageName}#${it.sessionId}" },
                    color = DSPColors.TextSecondary,
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace
                )
                Text(engineStatus.lastMessage, color = if (engineStatus.attached) DSPColors.LimeAccent else DSPColors.AmberAccent, fontSize = 12.sp)
            }
        }

        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text("Built-In Safe Test Tone (-18 dBFS)", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Text("Routes an AudioTrack directly through DynamicsProcessing so you can verify EQ changes live inside the emulator.", color = DSPColors.TextSecondary, fontSize = 12.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf(220.0, 440.0, 1000.0, 4000.0).forEach { freq ->
                        FilterChip(
                            selected = toneFreqHz == freq,
                            onClick = { onToneFreqChange(freq) },
                            colors = dspGlassChipColors(),
                            label = { Text(if (freq >= 1000) "${(freq / 1000).toInt()}kHz" else "${freq.toInt()}Hz", fontSize = 11.sp, maxLines = 1, softWrap = false) }
                        )
                    }
                }
                Button(
                    onClick = onToggleTone,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (isTonePlaying) DSPColors.DangerRed else DSPColors.LimeAccent,
                        contentColor = Color(0xFF0A1405)
                    )
                ) {
                    Text(if (isTonePlaying) "Stop Test Tone" else "Play Test Tone")
                }
            }
        }

        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text("Simulated Output Switcher", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Text("Test per-device preset binding without unplugging headphones.", color = DSPColors.TextSecondary, fontSize = 12.sp)
                simulatedDevices.chunked(2).forEach { pair ->
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        pair.forEach { sim ->
                            OutlinedButton(
                                onClick = { onSimulateDevice(sim) },
                                modifier = Modifier.weight(1f)
                            ) {
                                Text(sim.name, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
        }

        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(RoundedCornerShape(20.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Text("Self-Diagnostics Suite", color = DSPColors.TextPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    Button(onClick = onRunDiagnostics) { Text("Run All", fontSize = 12.sp) }
                }
                diagnostics.forEach { res ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.Top
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(res.title, color = DSPColors.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                            Text(res.detail, color = DSPColors.TextSecondary, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
                        }
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = if (res.passed) "PASS" else "FAIL",
                            color = if (res.passed) DSPColors.LimeAccent else DSPColors.DangerRed,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold
                        )
                    }
                }
            }
        }
    }
}
