import Accelerate
import CoreAudio
import Foundation

/// Zero-allocation, lock-free real-time stereo DSP processing chain.
///
/// Signal order:
/// `Input → Preamp → 32-band Minimum-Phase PEQ (64-bit) → M/S Side Booster (0...+22 dB)`
/// `→ BS2B Headphone Crossfeed → True Stereo 64-bit Dattorro Plate Reverb → Limiter / Safety Ceiling → Output`
///
/// Includes an automatic zero-latency silence gate: after ~2.5 s of continuous silence
/// (`<= -100 dBFS`), DSP kernels sleep and return immediately on silent buffers, waking
/// instantaneously on the very first non-silent buffer with zero dropped samples or clicks.
final class DSPChain: @unchecked Sendable {
    private let peq = ParametricEQKernel()
    private let stereoWidth = StereoWidthDSPKernel()
    private let crossfeed = CrossfeedKernel()
    private let plateReverb = PlateReverbKernel()
    private let limiter = LimiterKernel()

    private let bridge: DSPParameterBridge
    private let meterBridge: MeterBridge?
    private let stagingCoeffs: UnsafeMutablePointer<ParametricEQKernel.BiquadCoeffs>
    private var lastAppliedVersion: UInt64 = 0

    private var maxFrames: Int = 0
    private var leftScratch: UnsafeMutablePointer<Double>?
    private var rightScratch: UnsafeMutablePointer<Double>?

    private var sampleRate: Double = 48_000.0
    private var currentPreampGain: Double = 1.0
    private var targetPreampGain: Double = 1.0
    private var preampSmoothCoeff: Double = 0.001

    // Auto-sleep silence gate state (accessed strictly on the IOProc / control thread).
    private var silentFramesAccumulated: Int = 0
    private var silentFramesThreshold: Int = 120_000 // ~2.5 s @ 48 kHz
    private var isIdleSleeping: Bool = false
    private let silenceThreshold: Float = 1e-5 // ~ -100 dBFS

    init(bridge: DSPParameterBridge = DSPParameterBridge(), meterBridge: MeterBridge? = nil) {
        self.bridge = bridge
        self.meterBridge = meterBridge
        self.stagingCoeffs = .allocate(capacity: DSPChainParameters.maxBandCount)
        self.stagingCoeffs.initialize(
            repeating: ParametricEQKernel.BiquadCoeffs(),
            count: DSPChainParameters.maxBandCount
        )
    }

    deinit {
        stagingCoeffs.deallocate()
        leftScratch?.deallocate()
        rightScratch?.deallocate()
    }

    func prepare(sampleRate: Double, maxFrames: Int = 4096) {
        let safeRate = max(8_000.0, sampleRate)
        let safeFrames = max(256, maxFrames)

        if safeFrames > self.maxFrames || leftScratch == nil || rightScratch == nil {
            leftScratch?.deallocate()
            rightScratch?.deallocate()
            leftScratch = .allocate(capacity: safeFrames)
            leftScratch?.initialize(repeating: 0.0, count: safeFrames)
            rightScratch = .allocate(capacity: safeFrames)
            rightScratch?.initialize(repeating: 0.0, count: safeFrames)
            self.maxFrames = safeFrames
        }

        self.sampleRate = safeRate
        preampSmoothCoeff = 1.0 - exp(-1.0 / (safeRate * 0.020))
        silentFramesThreshold = Int(safeRate * 2.5)
        silentFramesAccumulated = 0
        isIdleSleeping = false

        bridge.updateSampleRate(safeRate)

        peq.prepare(sampleRate: safeRate)
        stereoWidth.prepare(sampleRate: safeRate)
        crossfeed.prepare(sampleRate: safeRate)
        plateReverb.prepare(sampleRate: safeRate)
        limiter.prepare(sampleRate: safeRate)

        let snapshot = bridge.copyCurrent(into: stagingCoeffs)
        applySnapshot(snapshot, snapImmediately: true)
        currentPreampGain = targetPreampGain
    }

    /// Releases scratch buffers and reverb delay lines when bypassed for minimal idle RAM.
    /// Must only be called on `controlQueue` after `AudioDeviceStop`.
    func releaseBuffers() {
        leftScratch?.deallocate()
        leftScratch = nil
        rightScratch?.deallocate()
        rightScratch = nil
        maxFrames = 0
        silentFramesAccumulated = 0
        isIdleSleeping = false
        plateReverb.releaseBuffers()
        crossfeed.reset()
        peq.reset()
        limiter.reset()
    }

    @inline(__always)
    func process(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>
    ) {
        BufferAdapter.copyPassThrough(input: input, output: output)

        // Zero-ARC, zero-trig lock-free snapshot update.
        if let updated = bridge.readIfChanged(lastVersion: &lastAppliedVersion, copyInto: stagingCoeffs) {
            applySnapshot(updated, snapImmediately: isIdleSleeping)
        }

        guard let left = leftScratch,
              let right = rightScratch,
              let layout = BufferAdapter.inspect(bufferList: output),
              layout.frameCount > 0 else {
            return
        }

        let frames = min(layout.frameCount, maxFrames)
        let buffers = UnsafeMutableAudioBufferListPointer(output)

        // Fast SIMD peak check for auto-sleep silence gating (~microseconds).
        let inputPeak = maxAbsoluteSample(buffers: buffers, layout: layout, frameCount: frames)
        if inputPeak <= silenceThreshold {
            if isIdleSleeping {
                return
            }
            silentFramesAccumulated += frames
            if silentFramesAccumulated >= silentFramesThreshold {
                isIdleSleeping = true
                peq.reset()
                crossfeed.reset()
                plateReverb.reset()
                limiter.reset()
                currentPreampGain = targetPreampGain
                meterBridge?.publish(peakLeft: 0.0, peakRight: 0.0, minGainLinear: 1.0)
                return
            }
        } else {
            silentFramesAccumulated = 0
            isIdleSleeping = false
        }

        if layout.interleaving == .interleaved {
            guard let raw = buffers[0].mData else { return }
            let data = raw.assumingMemoryBound(to: Float.self)
            let ch = layout.channelCount
            if ch >= 2 {
                for i in 0..<frames {
                    left[i] = Double(data[i * ch])
                    right[i] = Double(data[i * ch + 1])
                }
            } else {
                for i in 0..<frames {
                    let s = Double(data[i])
                    left[i] = s
                    right[i] = s
                }
            }
        } else {
            guard let rawL = buffers[0].mData else { return }
            let dataL = rawL.assumingMemoryBound(to: Float.self)
            let dataR = (buffers.count >= 2 ? buffers[1].mData : buffers[0].mData)?
                .assumingMemoryBound(to: Float.self) ?? dataL
            for i in 0..<frames {
                left[i] = Double(dataL[i])
                right[i] = Double(dataR[i])
            }
        }

        processStereoDouble(left: left, right: right, frameCount: frames)

        if layout.interleaving == .interleaved {
            guard let raw = buffers[0].mData else { return }
            let data = raw.assumingMemoryBound(to: Float.self)
            let ch = layout.channelCount
            if ch >= 2 {
                for i in 0..<frames {
                    data[i * ch] = Float(left[i])
                    data[i * ch + 1] = Float(right[i])
                }
            } else {
                for i in 0..<frames {
                    data[i] = Float(left[i])
                }
            }
        } else {
            guard let rawL = buffers[0].mData else { return }
            let dataL = rawL.assumingMemoryBound(to: Float.self)
            for i in 0..<frames {
                dataL[i] = Float(left[i])
            }
            if buffers.count >= 2, let rawR = buffers[1].mData {
                let dataR = rawR.assumingMemoryBound(to: Float.self)
                for i in 0..<frames {
                    dataR[i] = Float(right[i])
                }
            }
        }
    }

    @inline(__always)
    func processStereoDouble(
        left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }

        let target = targetPreampGain
        let alpha = preampSmoothCoeff
        var g = currentPreampGain
        if abs(target - 1.0) > 1e-6 || abs(g - 1.0) > 1e-6 {
            for i in 0..<frameCount {
                g += (target - g) * alpha
                left[i] *= g
                right[i] *= g
            }
            currentPreampGain = abs(g - target) < 1e-7 ? target : g
        }

        peq.process(left: left, right: right, frameCount: frameCount)
        stereoWidth.process(left: left, right: right, frameCount: frameCount)
        crossfeed.process(left: left, right: right, frameCount: frameCount)
        plateReverb.process(left: left, right: right, frameCount: frameCount)
        limiter.process(left: left, right: right, frameCount: frameCount)

        if let meterBridge {
            var peakL = 0.0
            var peakR = 0.0
            for i in 0..<frameCount {
                let aL = abs(left[i])
                let aR = abs(right[i])
                if aL > peakL { peakL = aL }
                if aR > peakR { peakR = aR }
            }
            meterBridge.publish(
                peakLeft: peakL,
                peakRight: peakR,
                minGainLinear: limiter.lastMinGainLinear
            )
        }
    }

    @inline(__always)
    private func maxAbsoluteSample(
        buffers: UnsafeMutableAudioBufferListPointer,
        layout: AudioBufferLayout,
        frameCount: Int
    ) -> Float {
        if layout.interleaving == .interleaved {
            guard let raw = buffers[0].mData else { return 0.0 }
            let data = raw.assumingMemoryBound(to: Float.self)
            let count = vDSP_Length(frameCount * layout.channelCount)
            var peak: Float = 0.0
            vDSP_maxmgv(data, 1, &peak, count)
            return peak
        } else {
            var maxPeak: Float = 0.0
            let channelBuffers = min(buffers.count, 2)
            for c in 0..<channelBuffers {
                guard let raw = buffers[c].mData else { continue }
                let data = raw.assumingMemoryBound(to: Float.self)
                var peak: Float = 0.0
                vDSP_maxmgv(data, 1, &peak, vDSP_Length(frameCount))
                if peak > maxPeak { maxPeak = peak }
            }
            return maxPeak
        }
    }

    @inline(__always)
    private func applySnapshot(_ snapshot: RealTimeDSPSnapshot, snapImmediately: Bool) {
        targetPreampGain = snapshot.totalPreampGainLinear
        peq.applyPrecomputed(
            enabled: snapshot.peqEnabled,
            coefficients: stagingCoeffs,
            snapImmediately: snapImmediately
        )
        stereoWidth.setSideBoostDB(snapshot.sideBoostDB)
        crossfeed.update(parameters: snapshot.crossfeed)
        plateReverb.update(parameters: snapshot.reverb)
        limiter.update(
            mode: snapshot.limitingMode,
            thresholdDB: snapshot.limiterThresholdDB,
            ceilingDB: snapshot.limiterCeilingDB
        )
    }
}
