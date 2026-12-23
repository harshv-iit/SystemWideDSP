import Foundation

/// 32-band 64-bit (`Double`) Direct Form II Transposed minimum-phase biquad PEQ.
/// Uses zero-allocation coefficient smoothing so slider drags never click or zipper.
final class ParametricEQKernel {
    struct BiquadCoeffs: Sendable {
        var b0: Double = 1.0
        var b1: Double = 0.0
        var b2: Double = 0.0
        var a1: Double = 0.0
        var a2: Double = 0.0
        var active: Bool = false
    }

    private struct BiquadState {
        var z1: Double = 0.0
        var z2: Double = 0.0
    }

    private let maxBands = DSPChainParameters.maxBandCount
    private var sampleRate: Double = 48_000.0
    private var smoothCoeff: Double = 0.005

    private let currentCoeffs: UnsafeMutablePointer<BiquadCoeffs>
    private let targetCoeffs: UnsafeMutablePointer<BiquadCoeffs>
    private let stateL: UnsafeMutablePointer<BiquadState>
    private let stateR: UnsafeMutablePointer<BiquadState>

    private var enabled: Bool = true

    init() {
        let count = DSPChainParameters.maxBandCount
        currentCoeffs = .allocate(capacity: count)
        currentCoeffs.initialize(repeating: BiquadCoeffs(), count: count)

        targetCoeffs = .allocate(capacity: count)
        targetCoeffs.initialize(repeating: BiquadCoeffs(), count: count)

        stateL = .allocate(capacity: count)
        stateL.initialize(repeating: BiquadState(), count: count)

        stateR = .allocate(capacity: count)
        stateR.initialize(repeating: BiquadState(), count: count)
    }

    deinit {
        currentCoeffs.deallocate()
        targetCoeffs.deallocate()
        stateL.deallocate()
        stateR.deallocate()
    }

    func prepare(sampleRate: Double) {
        self.sampleRate = max(8_000.0, sampleRate)
        // ~6 ms coefficient ramp eliminates click/zipper when dragging EQ sliders.
        smoothCoeff = 1.0 - exp(-1.0 / (self.sampleRate * 0.006))
        reset()
    }

    func reset() {
        for i in 0..<maxBands {
            stateL[i] = BiquadState()
            stateR[i] = BiquadState()
        }
    }

    /// Real-time safe update accepting pre-computed coefficients (zero trig/alloc in IOProc).
    @inline(__always)
    func applyPrecomputed(
        enabled: Bool,
        coefficients: UnsafePointer<BiquadCoeffs>,
        snapImmediately: Bool = false
    ) {
        self.enabled = enabled
        for i in 0..<maxBands {
            let next = coefficients[i]
            targetCoeffs[i] = next
            if snapImmediately {
                currentCoeffs[i] = next
            } else if next.active && !currentCoeffs[i].active {
                // Smooth fade-in from unity so enabling a band doesn't pop.
                currentCoeffs[i] = BiquadCoeffs(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0, active: true)
            } else if !next.active && currentCoeffs[i].active {
                // Smooth fade-out toward unity before disabling.
                targetCoeffs[i] = BiquadCoeffs(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0, active: false)
            }
        }
    }

    @inline(__always)
    func process(
        left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>,
        frameCount: Int
    ) {
        guard enabled, frameCount > 0 else { return }

        let alpha = smoothCoeff

        for b in 0..<maxBands {
            let target = targetCoeffs[b]
            var curr = currentCoeffs[b]

            guard curr.active || target.active else { continue }

            var z1L = stateL[b].z1
            var z2L = stateL[b].z2
            var z1R = stateR[b].z1
            var z2R = stateR[b].z2

            let needsSmoothing =
                abs(curr.b0 - target.b0) > 1e-8 ||
                abs(curr.b1 - target.b1) > 1e-8 ||
                abs(curr.b2 - target.b2) > 1e-8 ||
                abs(curr.a1 - target.a1) > 1e-8 ||
                abs(curr.a2 - target.a2) > 1e-8

            if needsSmoothing {
                for i in 0..<frameCount {
                    curr.b0 += (target.b0 - curr.b0) * alpha
                    curr.b1 += (target.b1 - curr.b1) * alpha
                    curr.b2 += (target.b2 - curr.b2) * alpha
                    curr.a1 += (target.a1 - curr.a1) * alpha
                    curr.a2 += (target.a2 - curr.a2) * alpha

                    let xL = left[i]
                    let yL = curr.b0 * xL + z1L
                    z1L = curr.b1 * xL - curr.a1 * yL + z2L
                    z2L = curr.b2 * xL - curr.a2 * yL
                    left[i] = yL

                    let xR = right[i]
                    let yR = curr.b0 * xR + z1R
                    z1R = curr.b1 * xR - curr.a1 * yR + z2R
                    z2R = curr.b2 * xR - curr.a2 * yR
                    right[i] = yR
                }

                if abs(curr.b0 - target.b0) < 1e-7 &&
                    abs(curr.b1 - target.b1) < 1e-7 &&
                    abs(curr.b2 - target.b2) < 1e-7 &&
                    abs(curr.a1 - target.a1) < 1e-7 &&
                    abs(curr.a2 - target.a2) < 1e-7 {
                    curr = target
                }
                currentCoeffs[b] = curr
            } else {
                let b0 = curr.b0
                let b1 = curr.b1
                let b2 = curr.b2
                let a1 = curr.a1
                let a2 = curr.a2

                for i in 0..<frameCount {
                    let xL = left[i]
                    let yL = b0 * xL + z1L
                    z1L = b1 * xL - a1 * yL + z2L
                    z2L = b2 * xL - a2 * yL
                    left[i] = yL

                    let xR = right[i]
                    let yR = b0 * xR + z1R
                    z1R = b1 * xR - a1 * yR + z2R
                    z2R = b2 * xR - a2 * yR
                    right[i] = yR
                }
            }

            stateL[b].z1 = (z1L.isFinite && abs(z1L) > 1e-24) ? z1L : 0.0
            stateL[b].z2 = (z2L.isFinite && abs(z2L) > 1e-24) ? z2L : 0.0
            stateR[b].z1 = (z1R.isFinite && abs(z1R) > 1e-24) ? z1R : 0.0
            stateR[b].z2 = (z2R.isFinite && abs(z2R) > 1e-24) ? z2R : 0.0
        }
    }

    /// Computes RBJ cookbook biquad coefficients in 64-bit Double precision.
    /// Clamps effective center frequency to `0.45 * sampleRate` to stay safely below Nyquist.
    static func computeCoefficients(band: PEQBand, sampleRate: Double) -> BiquadCoeffs {
        guard band.enabled else { return BiquadCoeffs() }
        if (band.type == .peaking || band.type == .lowShelf || band.type == .highShelf),
           abs(band.gainDB) < 0.001 {
            return BiquadCoeffs()
        }

        let safeRate = max(8_000.0, sampleRate)
        let f0 = band.frequency.clamped(to: 20.0...(safeRate * 0.45))
        let q = band.q.clamped(to: 0.1...12.0)
        let gainDB = band.gainDB.clamped(to: -24.0...24.0)

        let omega = 2.0 * Double.pi * f0 / safeRate
        let sinW = sin(omega)
        let cosW = cos(omega)
        let alpha = sinW / (2.0 * q)
        let A = pow(10.0, gainDB / 40.0)

        var b0: Double = 1
        var b1: Double = 0
        var b2: Double = 0
        var a0: Double = 1
        var a1: Double = 0
        var a2: Double = 0

        switch band.type {
        case .peaking:
            b0 = 1.0 + alpha * A
            b1 = -2.0 * cosW
            b2 = 1.0 - alpha * A
            a0 = 1.0 + alpha / A
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha / A

        case .lowShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            b0 = A * ((A + 1.0) - (A - 1.0) * cosW + twoSqrtAAlpha)
            b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosW)
            b2 = A * ((A + 1.0) - (A - 1.0) * cosW - twoSqrtAAlpha)
            a0 = (A + 1.0) + (A - 1.0) * cosW + twoSqrtAAlpha
            a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosW)
            a2 = (A + 1.0) + (A - 1.0) * cosW - twoSqrtAAlpha

        case .highShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            b0 = A * ((A + 1.0) + (A - 1.0) * cosW + twoSqrtAAlpha)
            b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosW)
            b2 = A * ((A + 1.0) + (A - 1.0) * cosW - twoSqrtAAlpha)
            a0 = (A + 1.0) - (A - 1.0) * cosW + twoSqrtAAlpha
            a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosW)
            a2 = (A + 1.0) - (A - 1.0) * cosW - twoSqrtAAlpha

        case .lowPass:
            b0 = (1.0 - cosW) * 0.5
            b1 = 1.0 - cosW
            b2 = (1.0 - cosW) * 0.5
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha

        case .highPass:
            b0 = (1.0 + cosW) * 0.5
            b1 = -(1.0 + cosW)
            b2 = (1.0 + cosW) * 0.5
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW
            a2 = 1.0 - alpha
        }

        guard a0 != 0.0, a0.isFinite else { return BiquadCoeffs() }
        let invA0 = 1.0 / a0
        let result = BiquadCoeffs(
            b0: b0 * invA0,
            b1: b1 * invA0,
            b2: b2 * invA0,
            a1: a1 * invA0,
            a2: a2 * invA0,
            active: true
        )

        guard result.b0.isFinite, result.b1.isFinite, result.b2.isFinite,
              result.a1.isFinite, result.a2.isFinite else {
            return BiquadCoeffs()
        }
        return result
    }

    static func magnitudeDB(
        at frequency: Double,
        sampleRate: Double,
        bands: [PEQBand]
    ) -> Double {
        let omega = 2.0 * Double.pi * frequency / max(8_000.0, sampleRate)
        let cos1 = cos(omega)
        let sin1 = sin(omega)
        let cos2 = cos(2.0 * omega)
        let sin2 = sin(2.0 * omega)

        var totalMagSq = 1.0
        for band in bands where band.enabled {
            let c = computeCoefficients(band: band, sampleRate: sampleRate)
            guard c.active else { continue }
            let numRe = c.b0 + c.b1 * cos1 + c.b2 * cos2
            let numIm = -(c.b1 * sin1 + c.b2 * sin2)
            let denRe = 1.0 + c.a1 * cos1 + c.a2 * cos2
            let denIm = -(c.a1 * sin1 + c.a2 * sin2)
            let denSq = denRe * denRe + denIm * denIm
            guard denSq > 1e-30 else { continue }
            totalMagSq *= (numRe * numRe + numIm * numIm) / denSq
        }

        return 10.0 * log10(max(totalMagSq, 1e-12))
    }

    static func estimatePeakBoostDB(bands: [PEQBand], sampleRate: Double) -> Double {
        guard bands.contains(where: { $0.enabled && $0.gainDB > 0.0 }) else { return 0.0 }
        let points = 128
        let minFreq = 20.0
        let maxFreq = min(20_000.0, sampleRate * 0.45)
        let logRatio = log(maxFreq / minFreq)

        var maxDB = 0.0
        for i in 0..<points {
            let t = Double(i) / Double(points - 1)
            let freq = minFreq * exp(t * logRatio)
            let db = magnitudeDB(at: freq, sampleRate: sampleRate, bands: bands)
            if db > maxDB {
                maxDB = db
            }
        }
        return maxDB
    }
}
