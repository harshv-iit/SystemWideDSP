import AppKit
import CoreAudio
import Foundation

/// Immutable snapshot of the active tap configuration, safe to pass across actors.
struct TapStatusSnapshot: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case stopped
        case running
        case failed(String)
    }

    var state: State = .stopped
    var outputDeviceName: String = "—"
    var outputDeviceUID: String = ""
    var sampleRate: Double = 0
    var channelCount: UInt32 = 0
    var isInterleaved: Bool = false
    var driftCompensationEnabled: Bool = false
    var possibleTCCSilence: Bool = false
}

enum ProcessTapError: LocalizedError {
    case couldNotTranslateSelfPID(OSStatus)
    case couldNotGetDefaultOutput(OSStatus)
    case couldNotGetOutputUID(OSStatus)
    case couldNotCreateProcessTap(OSStatus)
    case couldNotGetTapUID(OSStatus)
    case couldNotGetTapFormat(OSStatus)
    case couldNotCreateAggregateDevice(OSStatus)
    case couldNotCreateIOProc(OSStatus)
    case couldNotStartDevice(OSStatus)

    var errorDescription: String? {
        switch self {
        case .couldNotTranslateSelfPID(let status):
            return "Failed to translate own PID to Core Audio process object (OSStatus \(status))."
        case .couldNotGetDefaultOutput(let status):
            return "Failed to read default output device (OSStatus \(status))."
        case .couldNotGetOutputUID(let status):
            return "Failed to read output device UID (OSStatus \(status))."
        case .couldNotCreateProcessTap(let status):
            return "Failed to create process tap (OSStatus \(status))."
        case .couldNotGetTapUID(let status):
            return "Failed to read process tap UID (OSStatus \(status))."
        case .couldNotGetTapFormat(let status):
            return "Failed to read process tap format (OSStatus \(status))."
        case .couldNotCreateAggregateDevice(let status):
            return "Failed to create private aggregate device (OSStatus \(status))."
        case .couldNotCreateIOProc(let status):
            return "Failed to register IOProc (OSStatus \(status))."
        case .couldNotStartDevice(let status):
            return "Failed to start aggregate device (OSStatus \(status))."
        }
    }
}

/// Manages a private Core Audio Process Tap wrapped in a private Aggregate Device.
///
/// Phase 4: wires the zero-allocation 64-bit `DSPChain` directly into the real-time
/// IOProc, pre-allocating all buffers on `controlQueue` before `AudioDeviceStart`.
final class ProcessTapEngine: @unchecked Sendable {
    private let controlQueue = DispatchQueue(
        label: "local.SystemDSPMac.processTapControl",
        qos: .userInitiated
    )

    private let tccProbe = TCCProbe()
    private let dspChain: DSPChain
    private var deviceMonitor: DeviceMonitor?

    // Guarded strictly by `controlQueue`.
    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private var isStarted: Bool = false
    private var desiredRunning: Bool = false
    private var shouldResumeAfterWake: Bool = false
    private var lastSnapshot = TapStatusSnapshot()
    private var pendingTCCCheckWorkItem: DispatchWorkItem?
    private var pendingWakeRebuildWorkItem: DispatchWorkItem?
    private var excludedBundleIDs: Set<String> = []

    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private let onStatusChange: @Sendable (TapStatusSnapshot) -> Void
    private let onSampleRateChange: (@Sendable (Double) -> Void)?

    init(
        parameterBridge: DSPParameterBridge = DSPParameterBridge(),
        meterBridge: MeterBridge? = nil,
        initialExcludedBundleIDs: Set<String> = [],
        onStatusChange: @escaping @Sendable (TapStatusSnapshot) -> Void,
        onSampleRateChange: (@Sendable (Double) -> Void)? = nil
    ) {
        self.dspChain = DSPChain(bridge: parameterBridge, meterBridge: meterBridge)
        self.excludedBundleIDs = initialExcludedBundleIDs
        self.onStatusChange = onStatusChange
        self.onSampleRateChange = onSampleRateChange

        self.deviceMonitor = DeviceMonitor(
            controlQueue: controlQueue,
            debounceInterval: 0.15
        ) { [weak self] _ in
            guard let self, self.desiredRunning else { return }
            self.startOnControlQueue()
        }

        installSleepWakeObservers()
    }

    deinit {
        removeSleepWakeObservers()
        controlQueue.sync {
            desiredRunning = false
            pendingWakeRebuildWorkItem?.cancel()
            pendingWakeRebuildWorkItem = nil
            deviceMonitor?.stopMonitoringOnControlQueue()
            teardownOnControlQueue()
        }
    }

    func start() {
        controlQueue.async { [weak self] in
            guard let self else { return }
            self.desiredRunning = true
            self.shouldResumeAfterWake = false
            self.startOnControlQueue()
        }
    }

    func stop() {
        controlQueue.async { [weak self] in
            guard let self else { return }
            self.desiredRunning = false
            self.shouldResumeAfterWake = false
            self.pendingWakeRebuildWorkItem?.cancel()
            self.pendingWakeRebuildWorkItem = nil
            self.deviceMonitor?.stopMonitoringOnControlQueue()
            self.teardownOnControlQueue()
            self.dspChain.releaseBuffers()
            self.publish(TapStatusSnapshot(state: .stopped))
        }
    }

    /// Resets the silent-zero detector and schedules a fresh 1.25 s one-shot check.
    func setExcludedBundleIDs(_ bundleIDs: Set<String>) {
        controlQueue.async { [weak self] in
            guard let self, self.excludedBundleIDs != bundleIDs else { return }
            self.excludedBundleIDs = bundleIDs
            if self.desiredRunning {
                self.startOnControlQueue()
            }
        }
    }

    func recheckTCC() {
        controlQueue.async { [weak self] in
            guard let self, self.isStarted else { return }
            var snapshot = self.lastSnapshot
            snapshot.possibleTCCSilence = false
            self.publish(snapshot)

            self.tccProbe.reset(sampleRate: max(1, snapshot.sampleRate))
            self.scheduleOneShotTCCCheckOnControlQueue(delay: 1.25)
        }
    }

    // MARK: - Control Queue Lifecycle

    private func startOnControlQueue() {
        teardownOnControlQueue()

        do {
            let selfObjectID = try translateSelfPIDToProcessObject()
            var excludedObjects: [AudioObjectID] = [selfObjectID]
            if !excludedBundleIDs.isEmpty {
                let running = NSWorkspace.shared.runningApplications
                for app in running {
                    guard let bid = app.bundleIdentifier, excludedBundleIDs.contains(bid) else { continue }
                    if let objID = tryTranslatePIDToProcessObject(app.processIdentifier),
                       !excludedObjects.contains(objID) {
                        excludedObjects.append(objID)
                    }
                }
            }
            let outputDeviceID = try getDefaultOutputDeviceID()
            let outputUID = try getCFStringProperty(
                objectID: outputDeviceID,
                selector: kAudioDevicePropertyDeviceUID
            )
            let outputName = (try? getCFStringProperty(
                objectID: outputDeviceID,
                selector: kAudioObjectPropertyName
            )) ?? outputUID
            let driftCompensation = shouldEnableDriftCompensation(deviceID: outputDeviceID)

            let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedObjects)
            tapDescription.uuid = UUID()
            tapDescription.name = "SystemDSP Global Tap"
            tapDescription.isPrivate = true
            tapDescription.muteBehavior = .mutedWhenTapped

            var createdTapID: AudioObjectID = kAudioObjectUnknown
            let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
            guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
                throw ProcessTapError.couldNotCreateProcessTap(tapStatus)
            }
            self.tapID = createdTapID

            let tapUID = try getCFStringProperty(
                objectID: createdTapID,
                selector: kAudioTapPropertyUID,
                errorFactory: ProcessTapError.couldNotGetTapUID
            )
            let tapFormat = try getTapStreamFormat(tapID: createdTapID)

            // Pre-allocate DSP scratch buffers and delay lines BEFORE starting IOProc.
            dspChain.prepare(sampleRate: tapFormat.mSampleRate, maxFrames: 4096)
            tccProbe.reset(sampleRate: tapFormat.mSampleRate)
            onSampleRateChange?(tapFormat.mSampleRate)

            let aggregateUID = "local.SystemDSPMac.aggregate.\(UUID().uuidString)"
            let aggregateDescription: [String: Any] = [
                kAudioAggregateDeviceNameKey: "SystemDSP Private Aggregate",
                kAudioAggregateDeviceUIDKey: aggregateUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceSubDeviceListKey: [
                    [kAudioSubDeviceUIDKey: outputUID]
                ],
                kAudioAggregateDeviceTapListKey: [
                    [
                        kAudioSubTapUIDKey: tapUID,
                        kAudioSubTapDriftCompensationKey: driftCompensation
                    ]
                ],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]

            var createdAggregateID: AudioObjectID = kAudioObjectUnknown
            let aggregateStatus = AudioHardwareCreateAggregateDevice(
                aggregateDescription as CFDictionary,
                &createdAggregateID
            )
            guard aggregateStatus == noErr, createdAggregateID != kAudioObjectUnknown else {
                throw ProcessTapError.couldNotCreateAggregateDevice(aggregateStatus)
            }
            self.aggregateID = createdAggregateID

            // Hard real-time IOProc: zero allocations, locks, logging, ObjC, or I/O.
            let probe = self.tccProbe
            let chain = self.dspChain
            var createdProcID: AudioDeviceIOProcID?
            let ioProcStatus = AudioDeviceCreateIOProcIDWithBlock(
                &createdProcID,
                createdAggregateID,
                nil
            ) { _, inInputData, _, outOutputData, _ in
                probe.observe(input: inInputData)
                chain.process(input: inInputData, output: outOutputData)
            }
            guard ioProcStatus == noErr, let validProcID = createdProcID else {
                throw ProcessTapError.couldNotCreateIOProc(ioProcStatus)
            }
            self.ioProcID = validProcID

            let startStatus = AudioDeviceStart(createdAggregateID, validProcID)
            guard startStatus == noErr else {
                throw ProcessTapError.couldNotStartDevice(startStatus)
            }
            self.isStarted = true

            deviceMonitor?.startMonitoringOnControlQueue(deviceID: outputDeviceID)

            let isInterleaved = (tapFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
            publish(
                TapStatusSnapshot(
                    state: .running,
                    outputDeviceName: outputName,
                    outputDeviceUID: outputUID,
                    sampleRate: tapFormat.mSampleRate,
                    channelCount: tapFormat.mChannelsPerFrame,
                    isInterleaved: isInterleaved,
                    driftCompensationEnabled: driftCompensation,
                    possibleTCCSilence: false
                )
            )

            scheduleOneShotTCCCheckOnControlQueue(delay: 1.25)
        } catch {
            teardownOnControlQueue()
            publish(
                TapStatusSnapshot(state: .failed(error.localizedDescription))
            )
        }
    }

    private func teardownOnControlQueue() {
        pendingTCCCheckWorkItem?.cancel()
        pendingTCCCheckWorkItem = nil

        if let procID = ioProcID, aggregateID != kAudioObjectUnknown {
            if isStarted {
                _ = AudioDeviceStop(aggregateID, procID)
                isStarted = false
            }
            _ = AudioDeviceDestroyIOProcID(aggregateID, procID)
            ioProcID = nil
        }

        if aggregateID != kAudioObjectUnknown {
            _ = AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = kAudioObjectUnknown
        }

        if tapID != kAudioObjectUnknown {
            _ = AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    private func scheduleOneShotTCCCheckOnControlQueue(delay: TimeInterval) {
        pendingTCCCheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isStarted else { return }
            self.pendingTCCCheckWorkItem = nil
            let result = self.tccProbe.evaluate(minimumDurationSeconds: 1.0)
            if result.isLikelySilentTCC {
                var updated = self.lastSnapshot
                updated.possibleTCCSilence = true
                self.publish(updated)
            }
        }
        pendingTCCCheckWorkItem = workItem
        controlQueue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func publish(_ snapshot: TapStatusSnapshot) {
        lastSnapshot = snapshot
        onStatusChange(snapshot)
    }

    // MARK: - Sleep / Wake Handling

    private func installSleepWakeObservers() {
        let center = NSWorkspace.shared.notificationCenter

        sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.controlQueue.async { [weak self] in
                guard let self else { return }
                self.pendingWakeRebuildWorkItem?.cancel()
                self.pendingWakeRebuildWorkItem = nil
                self.shouldResumeAfterWake = self.desiredRunning
                self.deviceMonitor?.stopMonitoringOnControlQueue()
                self.teardownOnControlQueue()
            }
        }

        wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.controlQueue.async { [weak self] in
                guard let self, self.shouldResumeAfterWake, self.desiredRunning else { return }
                self.shouldResumeAfterWake = false
                self.pendingWakeRebuildWorkItem?.cancel()

                let workItem = DispatchWorkItem { [weak self] in
                    guard let self, self.desiredRunning else { return }
                    self.pendingWakeRebuildWorkItem = nil
                    self.startOnControlQueue()
                }
                self.pendingWakeRebuildWorkItem = workItem
                self.controlQueue.asyncAfter(deadline: .now() + 0.25, execute: workItem)
            }
        }
    }

    private func removeSleepWakeObservers() {
        let center = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            center.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            center.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    // MARK: - Core Audio Property Helpers

    private func shouldEnableDriftCompensation(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)

        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &transportType)
        guard status == noErr else { return true }
        return transportType != kAudioDeviceTransportTypeBuiltIn
    }

    private func tryTranslatePIDToProcessObject(_ pid: pid_t) -> AudioObjectID? {
        var mutablePID = pid
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var processObjectID: AudioObjectID = kAudioObjectUnknown
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &mutablePID,
            &dataSize,
            &processObjectID
        )
        guard status == noErr, processObjectID != kAudioObjectUnknown else {
            return nil
        }
        return processObjectID
    }

    private func translateSelfPIDToProcessObject() throws -> AudioObjectID {
        var pid = ProcessInfo.processInfo.processIdentifier
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var processObjectID: AudioObjectID = kAudioObjectUnknown
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &dataSize,
            &processObjectID
        )
        guard status == noErr, processObjectID != kAudioObjectUnknown else {
            throw ProcessTapError.couldNotTranslateSelfPID(status)
        }
        return processObjectID
    }

    private func getDefaultOutputDeviceID() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = kAudioObjectUnknown
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            throw ProcessTapError.couldNotGetDefaultOutput(status)
        }
        return deviceID
    }

    private func getCFStringProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        errorFactory: (OSStatus) -> ProcessTapError = ProcessTapError.couldNotGetOutputUID
    ) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rawValue: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)

        let status = withUnsafeMutablePointer(to: &rawValue) { ptr in
            AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, ptr)
        }
        guard status == noErr, let cfString = rawValue?.takeRetainedValue() else {
            throw errorFactory(status)
        }
        return cfString as String
    }

    private func getTapStreamFormat(tapID: AudioObjectID) throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var dataSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)

        let status = withUnsafeMutablePointer(to: &format) { ptr in
            AudioObjectGetPropertyData(tapID, &address, 0, nil, &dataSize, ptr)
        }
        guard status == noErr else {
            throw ProcessTapError.couldNotGetTapFormat(status)
        }
        return format
    }
}
