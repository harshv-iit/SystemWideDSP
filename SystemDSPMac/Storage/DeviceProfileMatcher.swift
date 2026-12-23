import Foundation

struct DeviceMemoryProfile: Identifiable, Equatable, Codable, Sendable {
    var id: String { deviceUID }
    var deviceUID: String
    var deviceName: String
    var boundPresetID: UUID?
    var lastParameters: DSPChainParameters?
    var lastActivePresetID: UUID?
    var lastActivePEQPresetID: UUID?
    var lastActiveReverbPresetID: UUID?
}

/// Persists both explicit preset bindings AND automatic last-used DSP settings
/// per Core Audio output device UID in `~/Library/Application Support/SystemDSPMac/device_profiles.json`.
@MainActor
final class DeviceProfileMatcher {
    private let fileURL: URL
    private(set) var profiles: [String: DeviceMemoryProfile] = [:]

    var sortedProfiles: [DeviceMemoryProfile] {
        profiles.values.sorted { $0.deviceName.localizedCaseInsensitiveCompare($1.deviceName) == .orderedAscending }
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("SystemDSPMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("device_profiles.json")
        load()
    }

    func profile(forDeviceUID uid: String) -> DeviceMemoryProfile? {
        guard !uid.isEmpty else { return nil }
        return profiles[uid]
    }

    func presetID(forDeviceUID uid: String) -> UUID? {
        guard !uid.isEmpty else { return nil }
        return profiles[uid]?.boundPresetID
    }

    func ensureDevice(uid: String, name: String) {
        guard !uid.isEmpty else { return }
        if var existing = profiles[uid] {
            if !name.isEmpty && existing.deviceName != name {
                existing.deviceName = name
                profiles[uid] = existing
                save()
            }
        } else {
            profiles[uid] = DeviceMemoryProfile(deviceUID: uid, deviceName: name.isEmpty ? uid : name)
            save()
        }
    }

    func setMapping(deviceUID: String, deviceName: String = "", presetID: UUID?) {
        guard !deviceUID.isEmpty else { return }
        var entry = profiles[deviceUID] ?? DeviceMemoryProfile(
            deviceUID: deviceUID,
            deviceName: deviceName.isEmpty ? deviceUID : deviceName
        )
        if !deviceName.isEmpty {
            entry.deviceName = deviceName
        }
        entry.boundPresetID = presetID
        profiles[deviceUID] = entry
        save()
    }

    func saveLastState(
        forDeviceUID uid: String,
        deviceName: String,
        parameters: DSPChainParameters,
        activePresetID: UUID?,
        activePEQPresetID: UUID?,
        activeReverbPresetID: UUID?
    ) {
        guard !uid.isEmpty else { return }
        var entry = profiles[uid] ?? DeviceMemoryProfile(
            deviceUID: uid,
            deviceName: deviceName.isEmpty ? uid : deviceName
        )
        if !deviceName.isEmpty {
            entry.deviceName = deviceName
        }
        entry.lastParameters = parameters
        entry.lastActivePresetID = activePresetID
        entry.lastActivePEQPresetID = activePEQPresetID
        entry.lastActiveReverbPresetID = activeReverbPresetID
        profiles[uid] = entry
        save()
    }

    func removeProfile(forDeviceUID uid: String) {
        profiles.removeValue(forKey: uid)
        save()
    }

    func replaceAllProfiles(_ newProfiles: [String: DeviceMemoryProfile]) {
        profiles = newProfiles
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }

        if let decoded = try? JSONDecoder().decode([String: DeviceMemoryProfile].self, from: data) {
            profiles = decoded
            return
        }

        // Seamless migration from older [String: String] UID -> PresetID format.
        if let legacy = try? JSONDecoder().decode([String: String].self, from: data) {
            var migrated: [String: DeviceMemoryProfile] = [:]
            for (uid, idString) in legacy {
                migrated[uid] = DeviceMemoryProfile(
                    deviceUID: uid,
                    deviceName: uid,
                    boundPresetID: UUID(uuidString: idString)
                )
            }
            profiles = migrated
            save()
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profiles) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
