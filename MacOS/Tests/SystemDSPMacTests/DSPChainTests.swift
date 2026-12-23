import Foundation
import Testing
@testable import SystemDSPMac

@Suite("DSPChain Real-Time & Safety Tests")
struct DSPChainTests {

    private func makeImpulse(frames: Int) -> ([Double], [Double]) {
        var left = Array(repeating: 0.0, count: frames)
        var right = Array(repeating: 0.0, count: frames)
        if frames > 0 {
            left[0] = 0.5
            right[0] = 0.5
        }
        return (left, right)
    }

    @Test("Flat bypassed chain preserves impulse identity")
    func flatChainIsTransparent() {
        let bridge = DSPParameterBridge(initial: DSPChainParameters())
        let chain = DSPChain(bridge: bridge)
        chain.prepare(sampleRate: 48_000, maxFrames: 512)

        var (left, right) = makeImpulse(frames: 128)
        let originalL = left
        let originalR = right

        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                chain.processStereoDouble(left: lBuf.baseAddress!, right: rBuf.baseAddress!, frameCount: 128)
            }
        }

        for i in 0..<128 {
            #expect(abs(left[i] - originalL[i]) < 1e-12)
            #expect(abs(right[i] - originalR[i]) < 1e-12)
        }
    }

    @Test("32-band PEQ clamps near-Nyquist center frequency safely at 44.1 kHz")
    func peqNyquistClampingIsFinite() {
        var params = DSPChainParameters()
        params.bands[0] = PEQBand(id: 0, enabled: true, type: .peaking, frequency: 24_000, gainDB: 24, q: 12)
        let coeffs = ParametricEQKernel.computeCoefficients(band: params.bands[0], sampleRate: 44_100)

        #expect(coeffs.active == true)
        #expect(coeffs.b0.isFinite && coeffs.b1.isFinite && coeffs.b2.isFinite)
        #expect(coeffs.a1.isFinite && coeffs.a2.isFinite)
    }

    @Test("PEQ magnitude response reflects peaking boost accurately")
    func peqMagnitudeBoostAccuracy() {
        var bands = PEQBand.makeDefaultBands(count: 32)
        bands[0] = PEQBand(id: 0, enabled: true, type: .peaking, frequency: 1000, gainDB: 12.0, q: 2.0)

        let dbAtCenter = ParametricEQKernel.magnitudeDB(at: 1000, sampleRate: 48_000, bands: bands)
        #expect(abs(dbAtCenter - 12.0) < 0.15)
    }

    @Test("M/S Side Booster leaves pure mono signal unchanged even at +22 dB")
    func sideBoosterLeavesMonoUntouched() {
        let kernel = StereoWidthDSPKernel()
        kernel.prepare(sampleRate: 48_000)
        kernel.setSideBoostDB(22.0)

        var left = Array(repeating: 0.25, count: 2048)
        var right = Array(repeating: 0.25, count: 2048)

        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                kernel.process(left: lBuf.baseAddress!, right: rBuf.baseAddress!, frameCount: 2048)
            }
        }

        for i in 0..<2048 {
            #expect(abs(left[i] - 0.25) < 1e-12)
            #expect(abs(right[i] - 0.25) < 1e-12)
        }
    }

    @Test("M/S Side Booster amplifies stereo difference cleanly")
    func sideBoosterAmplifiesSide() {
        let kernel = StereoWidthDSPKernel()
        kernel.prepare(sampleRate: 48_000)
        kernel.setSideBoostDB(6.0206) // ~2.0x Side gain

        let frames = 16_000 // long enough for 25 ms smoothing to settle
        var left = Array(repeating: 0.2, count: frames)
        var right = Array(repeating: -0.2, count: frames)

        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                kernel.process(left: lBuf.baseAddress!, right: rBuf.baseAddress!, frameCount: frames)
            }
        }

        // Pure side input (M = 0, S = 0.2) should converge toward ±0.4.
        #expect(abs(left[frames - 1] - 0.4) < 0.01)
        #expect(abs(right[frames - 1] + 0.4) < 0.01)
    }

    @Test("64-bit Dattorro Plate Reverb generates finite decaying stereo tail")
    func dattorroReverbGeneratesTail() {
        let reverb = PlateReverbKernel()
        reverb.prepare(sampleRate: 48_000)
        reverb.update(parameters: ReverbParameters(
            enabled: true,
            damp: 0.4,
            filterHz: 10_000,
            fade: 0.7,
            preDelayMs: 10,
            preDelayMix: 0.5,
            size: 1.0,
            mix: 0.5
        ))

        let frames = 12_000
        var left = Array(repeating: 0.0, count: frames)
        var right = Array(repeating: 0.0, count: frames)
        left[0] = 0.8
        right[0] = 0.6

        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                reverb.process(left: lBuf.baseAddress!, right: rBuf.baseAddress!, frameCount: frames)
            }
        }

        let tailEnergy = (4000..<frames).reduce(0.0) { $0 + abs(left[$1]) + abs(right[$1]) }
        #expect(tailEnergy > 0.01)
        #expect(left.allSatisfy { $0.isFinite })
        #expect(right.allSatisfy { $0.isFinite })
    }

    @Test("Limiter enforces safety ceiling and scrubs NaN/Inf in both modes")
    func limiterCeilingAndNaNSafety() {
        let modes: [LimitingMode] = [.preampReduction, .dynamicLimiter]
        let ceilingDB = -0.3
        let ceilingLin = pow(10.0, ceilingDB / 20.0)

        for mode in modes {
            let limiter = LimiterKernel()
            limiter.prepare(sampleRate: 48_000)
            limiter.update(mode: mode, thresholdDB: -6.0, ceilingDB: ceilingDB)

            var left = [Double.nan, Double.infinity, -Double.infinity, 25.0, -25.0, 0.25]
            var right = [0.1, -Double.nan, Double.infinity, -15.0, 15.0, -0.25]

            let frameCount = left.count
            left.withUnsafeMutableBufferPointer { lBuf in
                right.withUnsafeMutableBufferPointer { rBuf in
                    limiter.process(left: lBuf.baseAddress!, right: rBuf.baseAddress!, frameCount: frameCount)
                }
            }

            for i in 0..<left.count {
                #expect(left[i].isFinite)
                #expect(right[i].isFinite)
                #expect(abs(left[i]) <= ceilingLin + 1e-12)
                #expect(abs(right[i]) <= ceilingLin + 1e-12)
            }
        }
    }
}
