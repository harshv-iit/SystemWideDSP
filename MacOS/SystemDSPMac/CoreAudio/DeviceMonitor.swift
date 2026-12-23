import CoreAudio
import Foundation

/// Event-driven Core Audio HAL listener for default output device changes,
/// nominal sample-rate switches, and device disconnects (zero polling timers).
///
/// Rapid bursts of HAL notifications are debounced on `controlQueue` (~150 ms)
/// before triggering a single rebuild callback.
final class DeviceMonitor: @unchecked Sendable {
    private let controlQueue: DispatchQueue
    private let debounceInterval: TimeInterval
    private let onRebuildRequired: @Sendable (String) -> Void

    private var monitoredDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var defaultOutputListenerInstalled = false
    private var deviceListenersInstalled = false
    private var pendingDebounceWorkItem: DispatchWorkItem?

    private let defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private let sampleRateAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private let isAliveAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsAlive,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private var defaultOutputBlock: AudioObjectPropertyListenerBlock?
    private var devicePropertyBlock: AudioObjectPropertyListenerBlock?

    init(
        controlQueue: DispatchQueue,
        debounceInterval: TimeInterval = 0.15,
        onRebuildRequired: @escaping @Sendable (String) -> Void
    ) {
        self.controlQueue = controlQueue
        self.debounceInterval = debounceInterval
        self.onRebuildRequired = onRebuildRequired
    }

    /// Starts listening for global default output changes and device-specific
    /// sample-rate / alive changes for `deviceID`. Must be called on `controlQueue`.
    func startMonitoringOnControlQueue(deviceID: AudioDeviceID) {
        installDefaultOutputListenerIfNeeded()
        updateMonitoredDeviceOnControlQueue(deviceID: deviceID)
    }

    /// Stops all property listeners and cancels any queued debounce rebuild.
    /// Must be called on `controlQueue`.
    func stopMonitoringOnControlQueue() {
        pendingDebounceWorkItem?.cancel()
        pendingDebounceWorkItem = nil

        removeDeviceListenersOnControlQueue()
        removeDefaultOutputListenerOnControlQueue()
    }

    private func installDefaultOutputListenerIfNeeded() {
        guard !defaultOutputListenerInstalled else { return }

        var address = defaultOutputAddress
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRebuildOnControlQueue(reason: "Default output device changed")
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            controlQueue,
            block
        )
        if status == noErr {
            defaultOutputBlock = block
            defaultOutputListenerInstalled = true
        }
    }

    private func removeDefaultOutputListenerOnControlQueue() {
        guard defaultOutputListenerInstalled, let block = defaultOutputBlock else { return }
        var address = defaultOutputAddress
        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            controlQueue,
            block
        )
        defaultOutputBlock = nil
        defaultOutputListenerInstalled = false
    }

    private func updateMonitoredDeviceOnControlQueue(deviceID: AudioDeviceID) {
        if monitoredDeviceID == deviceID && deviceListenersInstalled {
            return
        }
        removeDeviceListenersOnControlQueue()

        guard deviceID != kAudioObjectUnknown else { return }
        monitoredDeviceID = deviceID

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRebuildOnControlQueue(reason: "Output device rate or state changed")
        }

        var rateAddr = sampleRateAddress
        let rateStatus = AudioObjectAddPropertyListenerBlock(deviceID, &rateAddr, controlQueue, block)

        var aliveAddr = isAliveAddress
        let aliveStatus = AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddr, controlQueue, block)

        if rateStatus == noErr || aliveStatus == noErr {
            devicePropertyBlock = block
            deviceListenersInstalled = true
        }
    }

    private func removeDeviceListenersOnControlQueue() {
        guard deviceListenersInstalled,
              monitoredDeviceID != kAudioObjectUnknown,
              let block = devicePropertyBlock else {
            monitoredDeviceID = kAudioObjectUnknown
            return
        }

        var rateAddr = sampleRateAddress
        _ = AudioObjectRemovePropertyListenerBlock(monitoredDeviceID, &rateAddr, controlQueue, block)

        var aliveAddr = isAliveAddress
        _ = AudioObjectRemovePropertyListenerBlock(monitoredDeviceID, &aliveAddr, controlQueue, block)

        devicePropertyBlock = nil
        deviceListenersInstalled = false
        monitoredDeviceID = kAudioObjectUnknown
    }

    private func scheduleRebuildOnControlQueue(reason: String) {
        pendingDebounceWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDebounceWorkItem = nil
            self.onRebuildRequired(reason)
        }
        pendingDebounceWorkItem = workItem
        controlQueue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }
}
