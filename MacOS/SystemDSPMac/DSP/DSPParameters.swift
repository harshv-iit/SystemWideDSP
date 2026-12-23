import Foundation

struct CrossfeedParameters: Equatable, Codable, Sendable {
    var enabled: Bool = false
    var cutoffHz: Double = 700.0   // 300 ... 1200 Hz (BS2B default 700 Hz)
    var feedDB: Double = 4.5       // 1.0 ... 15.0 dB (BS2B default 4.5 dB)
}

struct MeterSnapshot: Equatable, Sendable {
    var peakLeftDB: Double = -60.0
    var peakRightDB: Double = -60.0
    var gainReductionDB: Double = 0.0
}

/// Lock-free, zero-ARC bridge for publishing UI-only peak and limiter gain-reduction meters.
/// The UI reads & resets this ONLY while Studio is open (zero polling when closed).
final class MeterBridge: @unchecked Sendable {
    private let peakLeftPtr: UnsafeMutablePointer<Double>
    private let peakRightPtr: UnsafeMutablePointer<Double>
    private let grLinearPtr: UnsafeMutablePointer<Double>

    init() {
        peakLeftPtr = .allocate(capacity: 1)
        peakLeftPtr.initialize(to: 0.0)
        peakRightPtr = .allocate(capacity: 1)
        peakRightPtr.initialize(to: 0.0)
        grLinearPtr = .allocate(capacity: 1)
        grLinearPtr.initialize(to: 1.0)
    }

    deinit {
        peakLeftPtr.deallocate()
        peakRightPtr.deallocate()
        grLinearPtr.deallocate()
    }

    @inline(__always)
    func publish(peakLeft: Double, peakRight: Double, minGainLinear: Double) {
        if peakLeft > peakLeftPtr.pointee {
            peakLeftPtr.pointee = peakLeft
        }
        if peakRight > peakRightPtr.pointee {
            peakRightPtr.pointee = peakRight
        }
        if minGainLinear < grLinearPtr.pointee {
            grLinearPtr.pointee = minGainLinear
        }
    }

    func readAndReset() -> MeterSnapshot {
        let pL = peakLeftPtr.pointee
        let pR = peakRightPtr.pointee
        let minG = grLinearPtr.pointee

        peakLeftPtr.pointee = 0.0
        peakRightPtr.pointee = 0.0
        grLinearPtr.pointee = 1.0

        let dbL = pL > 1e-5 ? max(-60.0, 20.0 * log10(pL)) : -60.0
        let dbR = pR > 1e-5 ? max(-60.0, 20.0 * log10(pR)) : -60.0
        let grDB = minG < 0.9999 && minG > 1e-6 ? 20.0 * log10(minG) : 0.0
        return MeterSnapshot(peakLeftDB: dbL, peakRightDB: dbR, gainReductionDB: grDB)
    }
}

enum FilterType: String, CaseIterable, Codable, Sendable {
    case peaking = "PK"
    case lowShelf = "LSC"
    case highShelf = "HSC"
    case lowPass = "LP"
    case highPass = "HP"

    var displayName: String {
        switch self {
        case .peaking: return "Peaking"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        }
    }
}

struct PEQBand: Identifiable, Equatable, Codable, Sendable {
    var id: Int
    var enabled: Bool
    var type: FilterType
    var frequency: Double // 20 ... 24,000 Hz
    var gainDB: Double    // -24 ... +24 dB
    var q: Double         // 0.1 ... 12.0

    init(
        id: Int,
        enabled: Bool = false,
        type: FilterType = .peaking,
        frequency: Double = 1000,
        gainDB: Double = 0,
        q: Double = 1.0
    ) {
        self.id = id
        self.enabled = enabled
        self.type = type
        self.frequency = frequency.clamped(to: 20...24_000)
        self.gainDB = gainDB.clamped(to: -24...24)
        self.q = q.clamped(to: 0.1...12.0)
    }

    static func makeDefaultBands(count: Int = 32) -> [PEQBand] {
        let defaultFreqs: [Double] = [
            20, 25, 31.5, 40, 50, 63, 80, 100,
            125, 160, 200, 250, 315, 400, 500, 630,
            800, 1000, 1250, 1600, 2000, 2500, 3150, 4000,
            5000, 6300, 8000, 10_000, 12_500, 16_000, 18_000, 20_000
        ]
        return (0..<count).map { index in
            let freq = index < defaultFreqs.count ? defaultFreqs[index] : 1000
            return PEQBand(id: index, enabled: false, type: .peaking, frequency: freq, gainDB: 0, q: 1.41)
        }
    }
}

enum LimitingMode: String, CaseIterable, Codable, Sendable {
    case preampReduction
    case dynamicLimiter

    var displayName: String {
        switch self {
        case .preampReduction: return "Preamp Reduction"
        case .dynamicLimiter: return "Dynamic Limiter"
        }
    }
}

struct ReverbParameters: Equatable, Codable, Sendable {
    var enabled: Bool = false
    var damp: Double = 0.45          // 0.0 (bright) ... 1.0 (dark)
    var filterHz: Double = 10_000    // Input LPF: 500 ... 20,000 Hz
    var fade: Double = 0.62          // Tank decay: 0.0 ... 0.95
    var preDelayMs: Double = 24.0    // 0 ... 150 ms
    var preDelayMix: Double = 0.5    // 0 ... 1.0
    var size: Double = 1.0           // 0.25 ... 2.0
    var mix: Double = 0.22           // Wet mix: 0.0 ... 1.0
}

struct DSPChainParameters: Equatable, Codable, Sendable {
    static let maxBandCount = 32

    var preampDB: Double = 0.0
    var autoPreampEnabled: Bool = true
    var limitingMode: LimitingMode = .preampReduction
    var limiterThresholdDB: Double = -6.0
    var limiterCeilingDB: Double = -0.3
    var peqEnabled: Bool = true
    var bands: [PEQBand] = PEQBand.makeDefaultBands(count: maxBandCount)
    var sideBoostDB: Double = 0.0    // 0.0 (bypassed) ... 22.0 dB
    var crossfeed: CrossfeedParameters = CrossfeedParameters()
    var reverb: ReverbParameters = ReverbParameters()

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preampDB = try container.decodeIfPresent(Double.self, forKey: .preampDB) ?? 0.0
        autoPreampEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoPreampEnabled) ?? true
        limitingMode = try container.decodeIfPresent(LimitingMode.self, forKey: .limitingMode) ?? .preampReduction
        limiterThresholdDB = try container.decodeIfPresent(Double.self, forKey: .limiterThresholdDB) ?? -6.0
        limiterCeilingDB = try container.decodeIfPresent(Double.self, forKey: .limiterCeilingDB) ?? -0.3
        peqEnabled = try container.decodeIfPresent(Bool.self, forKey: .peqEnabled) ?? true
        bands = try container.decodeIfPresent([PEQBand].self, forKey: .bands) ?? PEQBand.makeDefaultBands(count: Self.maxBandCount)
        sideBoostDB = try container.decodeIfPresent(Double.self, forKey: .sideBoostDB) ?? 0.0
        crossfeed = try container.decodeIfPresent(CrossfeedParameters.self, forKey: .crossfeed) ?? CrossfeedParameters()
        reverb = try container.decodeIfPresent(ReverbParameters.self, forKey: .reverb) ?? ReverbParameters()
    }
}

struct AutoPreampBreakdown: Equatable, Sendable {
    let peqCutDB: Double
    let sideCutDB: Double
    var totalCutDB: Double { peqCutDB + sideCutDB }
}

extension Double {
    @inline(__always)
    func clamped(to range: ClosedRange<Double>) -> Double {
        if self < range.lowerBound { return range.lowerBound }
        if self > range.upperBound { return range.upperBound }
        return self
    }
}

/// Pure scalar, zero-ARC real-time snapshot consumed inside the Core Audio IOProc.
/// All biquad coefficients and auto-preamp gain are pre-computed off the audio thread.
struct RealTimeDSPSnapshot: Sendable {
    var totalPreampGainLinear: Double = 1.0
    var limitingMode: LimitingMode = .preampReduction
    var limiterThresholdDB: Double = -6.0
    var limiterCeilingDB: Double = -0.3
    var peqEnabled: Bool = true
    var sideBoostDB: Double = 0.0
    var crossfeed: CrossfeedParameters = CrossfeedParameters()
    var reverb: ReverbParameters = ReverbParameters()
}

/// Lock-free, zero-ARC double-buffered parameter bridge for macOS 14.4+.
///
/// Pre-computes all 32 RBJ biquad coefficients and combined PEQ + M/S Side Boost
/// auto-preamp headroom on the caller (main/control) thread inside `publish(_:)`
/// so the real-time IOProc performs ZERO ARC retain/release, ZERO trig math, and ZERO allocations.
final class DSPParameterBridge: @unchecked Sendable {
    private let maxBands = DSPChainParameters.maxBandCount

    private var scalarSlots: [RealTimeDSPSnapshot]
    private let coeffSlot0: UnsafeMutablePointer<ParametricEQKernel.BiquadCoeffs>
    private let coeffSlot1: UnsafeMutablePointer<ParametricEQKernel.BiquadCoeffs>

    private let activeIndexPtr: UnsafeMutablePointer<Int32>
    private let versionPtr: UnsafeMutablePointer<UInt64>

    private var lastParameters: DSPChainParameters
    private var currentSampleRate: Double = 48_000.0

    init(initial: DSPChainParameters = DSPChainParameters()) {
        self.lastParameters = initial
        self.scalarSlots = [RealTimeDSPSnapshot(), RealTimeDSPSnapshot()]

        self.coeffSlot0 = .allocate(capacity: DSPChainParameters.maxBandCount)
        self.coeffSlot0.initialize(repeating: ParametricEQKernel.BiquadCoeffs(), count: DSPChainParameters.maxBandCount)
        self.coeffSlot1 = .allocate(capacity: DSPChainParameters.maxBandCount)
        self.coeffSlot1.initialize(repeating: ParametricEQKernel.BiquadCoeffs(), count: DSPChainParameters.maxBandCount)

        self.activeIndexPtr = .allocate(capacity: 1)
        self.activeIndexPtr.initialize(to: 0)
        self.versionPtr = .allocate(capacity: 1)
        self.versionPtr.initialize(to: 0)

        publish(initial)
    }

    deinit {
        coeffSlot0.deallocate()
        coeffSlot1.deallocate()
        activeIndexPtr.deallocate()
        versionPtr.deallocate()
    }

    /// Computes the exact automatic negative preamp cut covering both PEQ peak boost
    /// and worst-case M/S Side Boost (`|M| + g*|S| <= g`, i.e. `sideBoostDB`).
    static func computeAutoPreamp(
        for parameters: DSPChainParameters,
        sampleRate: Double
    ) -> AutoPreampBreakdown {
        guard parameters.autoPreampEnabled && parameters.limitingMode == .preampReduction else {
            return AutoPreampBreakdown(peqCutDB: 0.0, sideCutDB: 0.0)
        }
        let eqCut = parameters.peqEnabled
            ? ParametricEQKernel.estimatePeakBoostDB(bands: parameters.bands, sampleRate: max(8_000.0, sampleRate))
            : 0.0
        let sideCut = parameters.sideBoostDB.clamped(to: 0.0...22.0)
        return AutoPreampBreakdown(peqCutDB: eqCut, sideCutDB: sideCut)
    }

    func updateSampleRate(_ sampleRate: Double) {
        let safeRate = max(8_000.0, sampleRate)
        currentSampleRate = safeRate
        publish(lastParameters)
    }

    func publish(_ parameters: DSPChainParameters) {
        lastParameters = parameters
        let safeRate = currentSampleRate

        let autoCut = Self.computeAutoPreamp(for: parameters, sampleRate: safeRate)
        let totalPreampDB = (parameters.preampDB.clamped(to: -30.0...12.0) - autoCut.totalCutDB)
            .clamped(to: -48.0...12.0)

        let snapshot = RealTimeDSPSnapshot(
            totalPreampGainLinear: pow(10.0, totalPreampDB / 20.0),
            limitingMode: parameters.limitingMode,
            limiterThresholdDB: parameters.limiterThresholdDB,
            limiterCeilingDB: parameters.limiterCeilingDB,
            peqEnabled: parameters.peqEnabled,
            sideBoostDB: parameters.sideBoostDB,
            crossfeed: parameters.crossfeed,
            reverb: parameters.reverb
        )

        let nextIndex: Int32 = activeIndexPtr.pointee == 0 ? 1 : 0
        let targetCoeffs = nextIndex == 0 ? coeffSlot0 : coeffSlot1

        let count = min(parameters.bands.count, maxBands)
        for i in 0..<count {
            targetCoeffs[i] = ParametricEQKernel.computeCoefficients(
                band: parameters.bands[i],
                sampleRate: safeRate
            )
        }
        if count < maxBands {
            for i in count..<maxBands {
                targetCoeffs[i] = ParametricEQKernel.BiquadCoeffs()
            }
        }

        scalarSlots[Int(nextIndex)] = snapshot
        activeIndexPtr.pointee = nextIndex
        versionPtr.pointee &+= 1
    }

    @inline(__always)
    func readIfChanged(
        lastVersion: inout UInt64,
        copyInto coeffsOut: UnsafeMutablePointer<ParametricEQKernel.BiquadCoeffs>
    ) -> RealTimeDSPSnapshot? {
        let currentVersion = versionPtr.pointee
        guard currentVersion != lastVersion else { return nil }
        lastVersion = currentVersion

        let idx = activeIndexPtr.pointee
        let srcCoeffs = idx == 0 ? coeffSlot0 : coeffSlot1
        memcpy(
            coeffsOut,
            srcCoeffs,
            maxBands * MemoryLayout<ParametricEQKernel.BiquadCoeffs>.stride
        )
        return scalarSlots[Int(idx)]
    }

    func copyCurrent(
        into coeffsOut: UnsafeMutablePointer<ParametricEQKernel.BiquadCoeffs>
    ) -> RealTimeDSPSnapshot {
        let idx = activeIndexPtr.pointee
        let srcCoeffs = idx == 0 ? coeffSlot0 : coeffSlot1
        memcpy(
            coeffsOut,
            srcCoeffs,
            maxBands * MemoryLayout<ParametricEQKernel.BiquadCoeffs>.stride
        )
        return scalarSlots[Int(idx)]
    }
}
