import CoreAudio
import Foundation
import Testing
@testable import SystemDSPMac

@Suite("TCCProbe Silent-Zero Detection Tests")
struct TCCProbeTests {

    private func withFloatBuffer(samples: [Float], channels: Int = 2, _ body: (UnsafePointer<AudioBufferList>) -> Void) {
        let size = AudioBufferList.sizeInBytes(maximumBuffers: 1)
        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: size,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { storage.deallocate() }
        storage.initializeMemory(as: UInt8.self, repeating: 0, count: size)

        let ablPtr = storage.assumingMemoryBound(to: AudioBufferList.self)
        ablPtr.pointee.mNumberBuffers = 1

        var mutableSamples = samples
        mutableSamples.withUnsafeMutableBytes { rawBytes in
            let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
            abl[0] = AudioBuffer(
                mNumberChannels: UInt32(channels),
                mDataByteSize: UInt32(rawBytes.count),
                mData: rawBytes.baseAddress
            )
            body(UnsafePointer(ablPtr))
        }
    }

    @Test("Pure zeros for 1 second triggers likely TCC silence")
    func pureZerosTriggerWarning() {
        let probe = TCCProbe(sampleRate: 48_000)
        let framesPerBlock = 512
        let zeroBlock = [Float](repeating: 0, count: framesPerBlock * 2)

        withFloatBuffer(samples: zeroBlock, channels: 2) { buffer in
            for _ in 0..<100 { // 51,200 frames (> 1.0 s @ 48 kHz)
                probe.observe(input: buffer)
            }
        }

        let result = probe.evaluate(minimumDurationSeconds: 1.0)
        #expect(result.isLikelySilentTCC == true)
        #expect(result.peakMagnitude == 0)
        #expect(result.framesObserved == 51_200)
    }

    @Test("Signal below -60 dBFS still triggers silence warning")
    func subThresholdNoiseTriggersWarning() {
        let probe = TCCProbe(sampleRate: 48_000)
        let quietBlock = [Float](repeating: 0.0005, count: 1024 * 2)

        withFloatBuffer(samples: quietBlock, channels: 2) { buffer in
            for _ in 0..<50 { // 51,200 frames
                probe.observe(input: buffer)
            }
        }

        let result = probe.evaluate(minimumDurationSeconds: 1.0)
        #expect(result.isLikelySilentTCC == true)
        #expect(result.peakMagnitude < TCCProbe.silenceThreshold)
    }

    @Test("Audible signal above -60 dBFS clears silence warning")
    func audibleSignalPreventsWarning() {
        let probe = TCCProbe(sampleRate: 48_000)
        let audibleBlock = [Float](repeating: 0.01, count: 1024 * 2)

        withFloatBuffer(samples: audibleBlock, channels: 2) { buffer in
            for _ in 0..<50 {
                probe.observe(input: buffer)
            }
        }

        let result = probe.evaluate(minimumDurationSeconds: 1.0)
        #expect(result.isLikelySilentTCC == false)
        #expect(result.peakMagnitude >= TCCProbe.silenceThreshold)
    }

    @Test("Short window under 1 second does not trigger prematurely")
    func shortWindowDoesNotTrigger() {
        let probe = TCCProbe(sampleRate: 48_000)
        let zeroBlock = [Float](repeating: 0, count: 512 * 2)

        withFloatBuffer(samples: zeroBlock, channels: 2) { buffer in
            for _ in 0..<20 { // 10,240 frames (~0.21 s)
                probe.observe(input: buffer)
            }
        }

        let result = probe.evaluate(minimumDurationSeconds: 1.0)
        #expect(result.isLikelySilentTCC == false)
    }

    @Test("Reset clears counters and peak flag")
    func resetClearsState() {
        let probe = TCCProbe(sampleRate: 48_000)
        let audibleBlock = [Float](repeating: 0.25, count: 1024 * 2)

        withFloatBuffer(samples: audibleBlock, channels: 2) { buffer in
            probe.observe(input: buffer)
        }
        probe.reset(sampleRate: 44_100)

        let result = probe.evaluate(minimumDurationSeconds: 1.0)
        #expect(result.framesObserved == 0)
        #expect(result.peakMagnitude == 0)
        #expect(result.requiredFrames == 44_100)
        #expect(result.isLikelySilentTCC == false)
    }
}
