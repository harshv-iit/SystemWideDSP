import Foundation
import Observation
import ServiceManagement

struct PEQSnapshot: Equatable, Sendable {
    var peqEnabled: Bool
    var preampDB: Double
    var bands: [PEQBand]
}

@MainActor
@Observable
final class AppState {
    var isBypassed: Bool = true {
        didSet {
            guard isBypassed != oldValue else { return }
            syncEngineWithBypassState()
        }
    }

    var dspParameters = DSPChainParameters() {
        didSet {
            guard !isApplyingLoadedState else { return }
            parameterBridge.publish(dspParameters)
            refreshAutoPreampBreakdown()
            schedulePEQUndoCapture()
            scheduleSessionSave()
        }
    }

    private(set) var presets: [DSPPreset] = []
    var activePresetID: UUID?

    private(set) var peqPresets: [PEQPreset] = []
    var activePEQPresetID: UUID?
    var isPEQLocked: Bool = false

    private(set) var reverbPresets: [ReverbPreset] = []
    var activeReverbPresetID: UUID?

    var isActivePEQPresetModified: Bool {
        guard let activeID = activePEQPresetID,
              let saved = peqPresets.first(where: { $0.id == activeID }) else {
            return false
        }
        if dspParameters.peqEnabled != saved.peqEnabled { return true }
        if abs(dspParameters.preampDB - saved.preampDB) > 0.001 { return true }
        guard dspParameters.bands.count == saved.bands.count else { return true }
        for (current, original) in zip(dspParameters.bands, saved.bands) {
            if current.enabled != original.enabled { return true }
            if current.type != original.type { return true }
            if abs(current.frequency - original.frequency) > 0.05 { return true }
            if abs(current.gainDB - original.gainDB) > 0.001 { return true }
            if abs(current.q - original.q) > 0.001 { return true }
        }
        return false
    }

    private(set) var rememberedDevices: [DeviceMemoryProfile] = []
    private(set) var tapStatus = TapStatusSnapshot()

    private(set) var launchAtLoginEnabled: Bool = false
    private(set) var launchAtLoginError: String?

    private(set) var excludedApps: [ExcludedApp] = []

    private(set) var peqUndoStack: [PEQSnapshot] = []
    private(set) var peqRedoStack: [PEQSnapshot] = []
    var canUndoPEQ: Bool { !peqUndoStack.isEmpty }
    var canRedoPEQ: Bool { !peqRedoStack.isEmpty }

    @ObservationIgnored
    private let meterBridge = MeterBridge()

    @ObservationIgnored
    private var lastCommittedPEQSnapshot: PEQSnapshot?

    @ObservationIgnored
    private var pendingUndoWorkItem: DispatchWorkItem?

    /// Cached readout matching the exact gain reduction applied in the DSP engine,
    /// avoiding repeated 256-point curve sweeps during SwiftUI view body evaluations.
    private(set) var autoPreampBreakdown = AutoPreampBreakdown(peqCutDB: 0, sideCutDB: 0)

    @ObservationIgnored
    private let parameterBridge = DSPParameterBridge()

    @ObservationIgnored
    private let presetStore = PresetStore()

    @ObservationIgnored
    private let deviceMatcher = DeviceProfileMatcher()

    @ObservationIgnored
    private var lastMatchedDeviceUID: String = ""

    @ObservationIgnored
    private var isApplyingLoadedState: Bool = false

    @ObservationIgnored
    private var pendingSaveWorkItem: DispatchWorkItem?

    @ObservationIgnored
    private var tapEngine: ProcessTapEngine?

    init() {
        let loaded = presetStore.loadAll()
        presets = loaded

        let loadedPEQs = presetStore.loadAllPEQPresets()
        peqPresets = loadedPEQs

        let loadedReverbs = presetStore.loadAllReverbPresets()
        reverbPresets = loadedReverbs
        rememberedDevices = deviceMatcher.sortedProfiles
        excludedApps = presetStore.loadExcludedApps()

        if let saved = presetStore.loadLastSession() {
            isApplyingLoadedState = true
            dspParameters = saved.parameters
            activePresetID = saved.activePresetID ?? loaded.first?.id
            activePEQPresetID = saved.activePEQPresetID
            activeReverbPresetID = saved.activeReverbPresetID
            isApplyingLoadedState = false
            parameterBridge.publish(saved.parameters)
        } else {
            activePresetID = loaded.first?.id
            activePEQPresetID = loadedPEQs.first?.id
            activeReverbPresetID = nil
        }

        lastCommittedPEQSnapshot = currentPEQSnapshot()
        refreshAutoPreampBreakdown()
        refreshLaunchAtLoginStatus()

        tapEngine = ProcessTapEngine(
            parameterBridge: parameterBridge,
            meterBridge: meterBridge,
            initialExcludedBundleIDs: Set(excludedApps.map(\.bundleIdentifier)),
            onStatusChange: { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    self?.handleTapStatusUpdate(snapshot)
                }
            }
        )
    }

    func shutdown() {
        flushSessionSave()
        tapEngine?.stop()
    }

    func recheckTCCPermission() {
        tapEngine?.recheckTCC()
    }

    // MARK: - UI-Only Metering (polled only while Studio is open)

    func readMeters() -> MeterSnapshot {
        meterBridge.readAndReset()
    }

    // MARK: - PEQ Undo / Redo

    func currentPEQSnapshot() -> PEQSnapshot {
        PEQSnapshot(
            peqEnabled: dspParameters.peqEnabled,
            preampDB: dspParameters.preampDB,
            bands: dspParameters.bands
        )
    }

    func commitPEQUndoCheckpoint(previous: PEQSnapshot? = nil) {
        pendingUndoWorkItem?.cancel()
        pendingUndoWorkItem = nil
        let snapshot = previous ?? lastCommittedPEQSnapshot ?? currentPEQSnapshot()
        if peqUndoStack.last != snapshot {
            peqUndoStack.append(snapshot)
            if peqUndoStack.count > 40 {
                peqUndoStack.removeFirst(peqUndoStack.count - 40)
            }
            peqRedoStack.removeAll()
        }
        lastCommittedPEQSnapshot = currentPEQSnapshot()
    }

    private func schedulePEQUndoCapture() {
        pendingUndoWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = self.currentPEQSnapshot()
                if let prev = self.lastCommittedPEQSnapshot, prev != now {
                    self.peqUndoStack.append(prev)
                    if self.peqUndoStack.count > 40 {
                        self.peqUndoStack.removeFirst(self.peqUndoStack.count - 40)
                    }
                    self.peqRedoStack.removeAll()
                    self.lastCommittedPEQSnapshot = now
                }
            }
        }
        pendingUndoWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: workItem)
    }

    func undoPEQ() {
        guard let previous = peqUndoStack.popLast() else { return }
        pendingUndoWorkItem?.cancel()
        pendingUndoWorkItem = nil
        peqRedoStack.append(currentPEQSnapshot())
        applyPEQSnapshot(previous)
    }

    func redoPEQ() {
        guard let next = peqRedoStack.popLast() else { return }
        pendingUndoWorkItem?.cancel()
        pendingUndoWorkItem = nil
        peqUndoStack.append(currentPEQSnapshot())
        applyPEQSnapshot(next)
    }

    private func applyPEQSnapshot(_ snapshot: PEQSnapshot) {
        isApplyingLoadedState = true
        dspParameters.peqEnabled = snapshot.peqEnabled
        dspParameters.preampDB = snapshot.preampDB
        dspParameters.bands = snapshot.bands
        isApplyingLoadedState = false
        lastCommittedPEQSnapshot = snapshot
        parameterBridge.publish(dspParameters)
        refreshAutoPreampBreakdown()
        scheduleSessionSave()
    }

    // MARK: - Per-App Exclusion List

    func addExcludedApp(bundleIdentifier: String, name: String) {
        let bid = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty, !excludedApps.contains(where: { $0.bundleIdentifier == bid }) else { return }
        excludedApps.append(ExcludedApp(bundleIdentifier: bid, name: name.isEmpty ? bid : name))
        excludedApps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        presetStore.saveExcludedApps(excludedApps)
        tapEngine?.setExcludedBundleIDs(Set(excludedApps.map(\.bundleIdentifier)))
    }

    func removeExcludedApp(bundleIdentifier: String) {
        excludedApps.removeAll { $0.bundleIdentifier == bundleIdentifier }
        presetStore.saveExcludedApps(excludedApps)
        tapEngine?.setExcludedBundleIDs(Set(excludedApps.map(\.bundleIdentifier)))
    }

    // MARK: - Full Backup Export / Import

    func makeBackupData() throws -> Data {
        let backup = SystemDSPBackup(
            presets: presets.filter { !$0.isBuiltIn },
            peqPresets: peqPresets.filter { !$0.isBuiltIn },
            reverbPresets: reverbPresets.filter { !$0.isBuiltIn },
            deviceProfiles: deviceMatcher.profiles,
            excludedApps: excludedApps
        )
        return try presetStore.encodeBackup(backup)
    }

    func restoreBackup(from data: Data) throws {
        let backup = try presetStore.decodeBackup(from: data)

        presets = PresetStore.builtInPresets + backup.presets.filter { !$0.isBuiltIn }
        presetStore.saveUserPresets(from: presets)

        peqPresets = PresetStore.builtInPEQPresets + backup.peqPresets.filter { !$0.isBuiltIn }
        presetStore.saveUserPEQPresets(from: peqPresets)

        reverbPresets = PresetStore.builtInReverbPresets + backup.reverbPresets.filter { !$0.isBuiltIn }
        presetStore.saveUserReverbPresets(from: reverbPresets)

        deviceMatcher.replaceAllProfiles(backup.deviceProfiles)
        rememberedDevices = deviceMatcher.sortedProfiles

        excludedApps = backup.excludedApps
        presetStore.saveExcludedApps(excludedApps)
        tapEngine?.setExcludedBundleIDs(Set(excludedApps.map(\.bundleIdentifier)))
    }

    // MARK: - Launch at Login (SMAppService)

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLoginEnabled = (status == .enabled)
        if status == .requiresApproval {
            launchAtLoginError = "Approve SystemDSP in Login Items to enable launch at login."
        } else {
            launchAtLoginError = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func refreshAutoPreampBreakdown() {
        let rate = max(44_100.0, tapStatus.sampleRate)
        autoPreampBreakdown = DSPParameterBridge.computeAutoPreamp(for: dspParameters, sampleRate: rate)
    }

    // MARK: - Full DSP Presets

    func applyPreset(_ preset: DSPPreset) {
        activePresetID = preset.id
        activePEQPresetID = nil
        dspParameters = preset.parameters
    }

    func saveCurrentAsPreset(name: String) {
        let preset = DSPPreset(name: name, parameters: dspParameters, isBuiltIn: false)
        presets.append(preset)
        activePresetID = preset.id
        presetStore.saveUserPresets(from: presets)
        scheduleSessionSave()
    }

    func deletePreset(_ preset: DSPPreset) {
        guard !preset.isBuiltIn else { return }
        presets.removeAll { $0.id == preset.id }
        if activePresetID == preset.id {
            activePresetID = presets.first?.id
        }
        presetStore.saveUserPresets(from: presets)
        scheduleSessionSave()
    }

    // MARK: - Standalone PEQ Presets

    func applyPEQPreset(_ preset: PEQPreset) {
        let previous = currentPEQSnapshot()
        activePEQPresetID = preset.id
        isApplyingLoadedState = true
        dspParameters.peqEnabled = preset.peqEnabled
        dspParameters.preampDB = preset.preampDB
        dspParameters.bands = preset.bands
        isApplyingLoadedState = false
        commitPEQUndoCheckpoint(previous: previous)
        parameterBridge.publish(dspParameters)
        refreshAutoPreampBreakdown()
        scheduleSessionSave()
    }

    func saveCurrentPEQPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = PEQPreset(
            name: trimmed,
            peqEnabled: dspParameters.peqEnabled,
            preampDB: dspParameters.preampDB,
            bands: dspParameters.bands,
            isBuiltIn: false
        )
        peqPresets.append(preset)
        activePEQPresetID = preset.id
        presetStore.saveUserPEQPresets(from: peqPresets)
        scheduleSessionSave()
    }

    func deletePEQPreset(_ preset: PEQPreset) {
        guard !preset.isBuiltIn else { return }
        peqPresets.removeAll { $0.id == preset.id }
        if activePEQPresetID == preset.id {
            activePEQPresetID = nil
        }
        presetStore.saveUserPEQPresets(from: peqPresets)
        scheduleSessionSave()
    }

    // MARK: - Standalone Reverb Presets

    func applyReverbPreset(_ preset: ReverbPreset) {
        activeReverbPresetID = preset.id
        dspParameters.reverb = preset.parameters
    }

    func saveCurrentReverbPreset(name: String) {
        let preset = ReverbPreset(name: name, parameters: dspParameters.reverb, isBuiltIn: false)
        reverbPresets.append(preset)
        activeReverbPresetID = preset.id
        presetStore.saveUserReverbPresets(from: reverbPresets)
        scheduleSessionSave()
    }

    func deleteReverbPreset(_ preset: ReverbPreset) {
        guard !preset.isBuiltIn else { return }
        reverbPresets.removeAll { $0.id == preset.id }
        if activeReverbPresetID == preset.id {
            activeReverbPresetID = nil
        }
        presetStore.saveUserReverbPresets(from: reverbPresets)
        scheduleSessionSave()
    }

    // MARK: - Per-Device Memory & Preset Binding

    func mappedPresetID(forDeviceUID uid: String) -> UUID? {
        deviceMatcher.presetID(forDeviceUID: uid)
    }

    func assignPreset(_ presetID: UUID?, toDeviceUID uid: String, deviceName: String = "") {
        deviceMatcher.setMapping(deviceUID: uid, deviceName: deviceName, presetID: presetID)
        rememberedDevices = deviceMatcher.sortedProfiles
        if let presetID,
           uid == tapStatus.outputDeviceUID,
           let preset = presets.first(where: { $0.id == presetID }) {
            applyPreset(preset)
        }
    }

    func forgetDevice(uid: String) {
        deviceMatcher.removeProfile(forDeviceUID: uid)
        rememberedDevices = deviceMatcher.sortedProfiles
    }

    private func handleTapStatusUpdate(_ snapshot: TapStatusSnapshot) {
        let sampleRateChanged = abs(snapshot.sampleRate - tapStatus.sampleRate) > 1.0
        tapStatus = snapshot
        if sampleRateChanged {
            refreshAutoPreampBreakdown()
        }

        guard snapshot.state == .running,
              !snapshot.outputDeviceUID.isEmpty,
              snapshot.outputDeviceUID != lastMatchedDeviceUID else {
            return
        }

        // Before switching away, flush the outgoing device's latest state.
        if !lastMatchedDeviceUID.isEmpty {
            flushSessionSave()
        }

        let newUID = snapshot.outputDeviceUID
        lastMatchedDeviceUID = newUID
        deviceMatcher.ensureDevice(uid: newUID, name: snapshot.outputDeviceName)
        rememberedDevices = deviceMatcher.sortedProfiles

        // Priority: explicit preset binding > remembered last-used device state.
        if let profile = deviceMatcher.profile(forDeviceUID: newUID) {
            if let boundID = profile.boundPresetID,
               let preset = presets.first(where: { $0.id == boundID }) {
                applyPreset(preset)
            } else if let remembered = profile.lastParameters {
                isApplyingLoadedState = true
                dspParameters = remembered
                activePresetID = profile.lastActivePresetID ?? activePresetID
                activePEQPresetID = profile.lastActivePEQPresetID
                activeReverbPresetID = profile.lastActiveReverbPresetID
                isApplyingLoadedState = false
                parameterBridge.publish(remembered)
                refreshAutoPreampBreakdown()
            }
        }
    }

    private func syncEngineWithBypassState() {
        if isBypassed {
            flushSessionSave()
            lastMatchedDeviceUID = ""
            tapEngine?.stop()
        } else {
            tapEngine?.start()
        }
    }

    // MARK: - Debounced Session & Per-Device Memory (zero polling)

    private func scheduleSessionSave() {
        pendingSaveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.flushSessionSave()
            }
        }
        pendingSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: workItem)
    }

    private func flushSessionSave() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil

        presetStore.saveLastSession(
            SavedSessionState(
                parameters: dspParameters,
                activePresetID: activePresetID,
                activePEQPresetID: activePEQPresetID,
                activeReverbPresetID: activeReverbPresetID
            )
        )

        if !lastMatchedDeviceUID.isEmpty {
            deviceMatcher.saveLastState(
                forDeviceUID: lastMatchedDeviceUID,
                deviceName: tapStatus.outputDeviceName,
                parameters: dspParameters,
                activePresetID: activePresetID,
                activePEQPresetID: activePEQPresetID,
                activeReverbPresetID: activeReverbPresetID
            )
            rememberedDevices = deviceMatcher.sortedProfiles
        }
    }
}
