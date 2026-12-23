import Accelerate
import CoreAudio
import Foundation

/// Evaluation snapshot returned by `TCCProbe.evaluate()`.
struct TCCProbeResult: Equatable, Sendable {
    let framesObserved: UInt64
    let requiredFrames: UInt64
    let peakMagnitude: Float
    let isLikelySilentTCC: Bool
}

/// Real-time safe silent-zero detector for catching denied Screen & System Audio Recording TCC.
///
/// When macOS denies System Audio Recording, `AudioHardwareCreateProcessTap` and the IOProc
/// still return `noErr` and deliver pure-zero buffers. Calling `observe(input:)` inside the
/// IOProc measures the peak magnitude with `vDSP_maxmgv` against `-60 dBFS` (`0.001`) with
/// zero allocations, zero locks, and zero Objective-C messaging.
final class TCCProbe: @unchecked Sendable {
    /// `-60 dBFS` linear peak threshold (`10^(-60/20) = 0.001`).
    static let silenceThreshold: Float = 0.001

    /// Pre-allocated single-writer (IOProc) / reader (controlQueue) state storage.
    /// Aligned primitive values on ARM64 avoid locks inside the real-time callback.
    private let framesPtr: UnsafeMutablePointer<UInt64>
    private let peakPtr: UnsafeMutablePointer<Float>
    private let sawSignalPtr: UnsafeMutablePointer<UInt8>
    private let sampleRatePtr: UnsafeMutablePointer<Double>

    init(sampleRate: Double = 48_000) {
        framesPtr = .allocate(capacity: 1)
        framesPtr.initialize(to: 0)

        peakPtr = .allocate(capacity: 1)
        peakPtr.initialize(to: 0)

        sawSignalPtr = .allocate(capacity: 1)
        sawSignalPtr.initialize(to: 0)

        sampleRatePtr = .allocate(capacity: 1)
        sampleRatePtr.initialize(to: max(1, sampleRate))
    }

    deinit {
        framesPtr.deallocate()
        peakPtr.deallocate()
        sawSignalPtr.deallocate()
        sampleRatePtr.deallocate()
    }

    /// Resets accumulated counters on the control queue before starting a new probe window.
    func reset(sampleRate: Double) {
        sampleRatePtr.pointee = max(1, sampleRate)
        framesPtr.pointee = 0
        peakPtr.pointee = 0
        sawSignalPtr.pointee = 0
    }

    /// Hard real-time safe observation called from the Core Audio IOProc.
    /// Performs zero heap allocations, locks, logging, or ObjC calls.
    @inline(__always)
    func observe(input: UnsafePointer<AudioBufferList>) {
        let count = Int(input.pointee.mNumberBuffers)
        guard count > 0 else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: input)
        )

        let first = buffers[0]
        let channelsPerFirst = max(1, Int(first.mNumberChannels))
        let totalSamplesFirst = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        let frameCount: UInt64 = count == 1
            ? UInt64(totalSamplesFirst / channelsPerFirst)
            : UInt64(totalSamplesFirst)

        guard frameCount > 0 else { return }
        framesPtr.pointee &+= frameCount

        // Short-circuit once audible audio has already been confirmed in this window.
        if sawSignalPtr.pointee != 0 { return }

        var blockPeak: Float = 0
        for index in 0..<count {
            let buf = buffers[index]
            guard let raw = buf.mData else { continue }
            let sampleCount = vDSP_Length(Int(buf.mDataByteSize) / MemoryLayout<Float>.size)
            guard sampleCount > 0 else { continue }

            var bufferPeak: Float = 0
            vDSP_maxmgv(raw.assumingMemoryBound(to: Float.self), 1, &bufferPeak, sampleCount)
            if bufferPeak.isFinite && bufferPeak > blockPeak {
                blockPeak = bufferPeak
            }
        }

        if blockPeak > peakPtr.pointee {
            peakPtr.pointee = blockPeak
        }
        if blockPeak >= Self.silenceThreshold {
            sawSignalPtr.pointee = 1
        }
    }

    /// Evaluates whether ~1 second of active callbacks has delivered only silence (`< -60 dBFS`).
    func evaluate(minimumDurationSeconds: Double = 1.0) -> TCCProbeResult {
        let rate = sampleRatePtr.pointee
        let required = UInt64(max(1, rate * minimumDurationSeconds))
        let observed = framesPtr.pointee
        let peak = peakPtr.pointee
        let sawSignal = sawSignalPtr.pointee != 0
        let isLikelySilent = observed >= required && !sawSignal

        return TCCProbeResult(
            framesObserved: observed,
            requiredFrames: required,
            peakMagnitude: peak,
            isLikelySilentTCC: isLikelySilent
        )
    }
}
