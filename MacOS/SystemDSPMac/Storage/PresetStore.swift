import Foundation

struct DSPPreset: Identifiable, Equatable, Codable, Sendable {
    var id: UUID
    var name: String
    var parameters: DSPChainParameters
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        name: String,
        parameters: DSPChainParameters,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.parameters = parameters
        self.isBuiltIn = isBuiltIn
    }
}

struct PEQPreset: Identifiable, Equatable, Codable, Sendable {
    var id: UUID
    var name: String
    var peqEnabled: Bool
    var preampDB: Double
    var bands: [PEQBand]
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        name: String,
        peqEnabled: Bool = true,
        preampDB: Double = 0.0,
        bands: [PEQBand],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.peqEnabled = peqEnabled
        self.preampDB = preampDB
        self.bands = bands
        self.isBuiltIn = isBuiltIn
    }
}

struct ReverbPreset: Identifiable, Equatable, Codable, Sendable {
    var id: UUID
    var name: String
    var parameters: ReverbParameters
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        name: String,
        parameters: ReverbParameters,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.parameters = parameters
        self.isBuiltIn = isBuiltIn
    }
}

struct ExcludedApp: Identifiable, Equatable, Codable, Sendable {
    var id: String { bundleIdentifier }
    var bundleIdentifier: String
    var name: String
}

struct SystemDSPBackup: Codable, Sendable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var presets: [DSPPreset]
    var peqPresets: [PEQPreset]
    var reverbPresets: [ReverbPreset]
    var deviceProfiles: [String: DeviceMemoryProfile]
    var excludedApps: [ExcludedApp]
}

struct SavedSessionState: Codable, Sendable {
    var parameters: DSPChainParameters
    var activePresetID: UUID?
    var activePEQPresetID: UUID?
    var activeReverbPresetID: UUID?
}

/// Manages JSON-persisted full DSP presets, standalone PEQ presets, standalone Reverb presets,
/// and last-session state in `~/Library/Application Support/SystemDSPMac/`.
@MainActor
final class PresetStore {
    static let builtInPresets: [DSPPreset] = [
        DSPPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Flat",
            parameters: DSPChainParameters(),
            isBuiltIn: true
        ),
        DSPPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Max Separation",
            parameters: {
                var p = DSPChainParameters()
                p.peqEnabled = true
                p.bands[25] = PEQBand(id: 25, enabled: true, type: .highShelf, frequency: 8000, gainDB: 1.5, q: 0.71)
                p.sideBoostDB = 6.0
                p.reverb = ReverbParameters(
                    enabled: true,
                    damp: 0.35,
                    filterHz: 11_000,
                    fade: 0.58,
                    preDelayMs: 28,
                    preDelayMix: 0.55,
                    size: 1.15,
                    mix: 0.18
                )
                return p
            }(),
            isBuiltIn: true
        ),
        DSPPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            name: "Natural Room",
            parameters: {
                var p = DSPChainParameters()
                p.sideBoostDB = 2.0
                p.reverb = ReverbParameters(
                    enabled: true,
                    damp: 0.52,
                    filterHz: 8500,
                    fade: 0.48,
                    preDelayMs: 18,
                    preDelayMix: 0.45,
                    size: 0.90,
                    mix: 0.22
                )
                return p
            }(),
            isBuiltIn: true
        ),
        DSPPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
            name: "MacBook Speakers",
            parameters: {
                var p = DSPChainParameters()
                p.peqEnabled = true
                p.bands[7] = PEQBand(id: 7, enabled: true, type: .lowShelf, frequency: 120, gainDB: 2.0, q: 0.71)
                p.bands[22] = PEQBand(id: 22, enabled: true, type: .peaking, frequency: 3200, gainDB: -1.5, q: 1.4)
                p.sideBoostDB = 1.5
                p.limitingMode = .preampReduction
                p.reverb = ReverbParameters(enabled: false)
                return p
            }(),
            isBuiltIn: true
        )
    ]

    static let builtInPEQPresets: [PEQPreset] = [
        PEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
            name: "Flat",
            peqEnabled: true,
            preampDB: 0.0,
            bands: PEQBand.makeDefaultBands(),
            isBuiltIn: true
        ),
        PEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000002")!,
            name: "Bass Boost",
            peqEnabled: true,
            preampDB: -3.5,
            bands: {
                var bands = PEQBand.makeDefaultBands()
                bands[5] = PEQBand(id: 5, enabled: true, type: .lowShelf, frequency: 85, gainDB: 3.5, q: 0.71)
                return bands
            }(),
            isBuiltIn: true
        ),
        PEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000003")!,
            name: "Vocal Clarity",
            peqEnabled: true,
            preampDB: -2.0,
            bands: {
                var bands = PEQBand.makeDefaultBands()
                bands[13] = PEQBand(id: 13, enabled: true, type: .peaking, frequency: 320, gainDB: -1.5, q: 1.1)
                bands[21] = PEQBand(id: 21, enabled: true, type: .peaking, frequency: 2800, gainDB: 2.0, q: 1.2)
                bands[26] = PEQBand(id: 26, enabled: true, type: .highShelf, frequency: 9000, gainDB: 1.0, q: 0.71)
                return bands
            }(),
            isBuiltIn: true
        )
    ]

    static let builtInReverbPresets: [ReverbPreset] = [
        ReverbPreset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
            name: "Subtle Room",
            parameters: ReverbParameters(
                enabled: true,
                damp: 0.58,
                filterHz: 8_000,
                fade: 0.42,
                preDelayMs: 16,
                preDelayMix: 0.40,
                size: 0.80,
                mix: 0.16
            ),
            isBuiltIn: true
        ),
        ReverbPreset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!,
            name: "Wide Plate",
            parameters: ReverbParameters(
                enabled: true,
                damp: 0.35,
                filterHz: 12_000,
                fade: 0.62,
                preDelayMs: 28,
                preDelayMix: 0.55,
                size: 1.15,
                mix: 0.22
            ),
            isBuiltIn: true
        ),
        ReverbPreset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!,
            name: "Warm Hall",
            parameters: ReverbParameters(
                enabled: true,
                damp: 0.52,
                filterHz: 7_200,
                fade: 0.72,
                preDelayMs: 42,
                preDelayMix: 0.60,
                size: 1.45,
                mix: 0.28
            ),
            isBuiltIn: true
        ),
        ReverbPreset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!,
            name: "Lush Cathedral",
            parameters: ReverbParameters(
                enabled: true,
                damp: 0.40,
                filterHz: 10_500,
                fade: 0.86,
                preDelayMs: 65,
                preDelayMix: 0.65,
                size: 1.85,
                mix: 0.34
            ),
            isBuiltIn: true
        )
    ]

    private let presetsURL: URL
    private let peqPresetsURL: URL
    private let reverbPresetsURL: URL
    private let sessionURL: URL
    private let excludedAppsURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("SystemDSPMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.presetsURL = dir.appendingPathComponent("presets.json")
        self.peqPresetsURL = dir.appendingPathComponent("peq_presets.json")
        self.reverbPresetsURL = dir.appendingPathComponent("reverb_presets.json")
        self.sessionURL = dir.appendingPathComponent("last_session.json")
        self.excludedAppsURL = dir.appendingPathComponent("excluded_apps.json")
    }

    // MARK: - Full DSP Presets

    func loadAll() -> [DSPPreset] {
        var userPresets: [DSPPreset] = []
        if let data = try? Data(contentsOf: presetsURL),
           let decoded = try? JSONDecoder().decode([DSPPreset].self, from: data) {
            userPresets = decoded.filter { !$0.isBuiltIn }
        }
        return Self.builtInPresets + userPresets
    }

    func saveUserPresets(from allPresets: [DSPPreset]) {
        let userOnly = allPresets.filter { !$0.isBuiltIn }
        writeJSON(userOnly, to: presetsURL)
    }

    // MARK: - Standalone PEQ Presets

    func loadAllPEQPresets() -> [PEQPreset] {
        var userPresets: [PEQPreset] = []
        if let data = try? Data(contentsOf: peqPresetsURL),
           let decoded = try? JSONDecoder().decode([PEQPreset].self, from: data) {
            userPresets = decoded.filter { !$0.isBuiltIn }
        }
        return Self.builtInPEQPresets + userPresets
    }

    func saveUserPEQPresets(from allPresets: [PEQPreset]) {
        let userOnly = allPresets.filter { !$0.isBuiltIn }
        writeJSON(userOnly, to: peqPresetsURL)
    }

    // MARK: - Standalone Reverb Presets

    func loadAllReverbPresets() -> [ReverbPreset] {
        var userPresets: [ReverbPreset] = []
        if let data = try? Data(contentsOf: reverbPresetsURL),
           let decoded = try? JSONDecoder().decode([ReverbPreset].self, from: data) {
            userPresets = decoded.filter { !$0.isBuiltIn }
        }
        return Self.builtInReverbPresets + userPresets
    }

    func saveUserReverbPresets(from allPresets: [ReverbPreset]) {
        let userOnly = allPresets.filter { !$0.isBuiltIn }
        writeJSON(userOnly, to: reverbPresetsURL)
    }

    // MARK: - Last Session Memory

    func loadLastSession() -> SavedSessionState? {
        guard let data = try? Data(contentsOf: sessionURL),
              let decoded = try? JSONDecoder().decode(SavedSessionState.self, from: data) else {
            return nil
        }
        return decoded
    }

    func saveLastSession(_ state: SavedSessionState) {
        writeJSON(state, to: sessionURL)
    }

    // MARK: - Excluded Apps

    func loadExcludedApps() -> [ExcludedApp] {
        guard let data = try? Data(contentsOf: excludedAppsURL),
              let decoded = try? JSONDecoder().decode([ExcludedApp].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveExcludedApps(_ apps: [ExcludedApp]) {
        writeJSON(apps, to: excludedAppsURL)
    }

    // MARK: - Full Backup Export / Import

    func encodeBackup(_ backup: SystemDSPBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(backup)
    }

    func decodeBackup(from data: Data) throws -> SystemDSPBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SystemDSPBackup.self, from: data)
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
