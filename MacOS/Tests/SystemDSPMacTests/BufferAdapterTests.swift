import CoreAudio
import Foundation
import Testing
@testable import SystemDSPMac

@Suite("BufferAdapter Layout & Safety Tests")
struct BufferAdapterTests {

    private final class TestBufferList {
        let storage: UnsafeMutableRawPointer
        let pointer: UnsafeMutablePointer<AudioBufferList>
        private var channelAllocations: [UnsafeMutablePointer<Float>] = []

        init(channelData: [[Float]], interleaved: Bool) {
            let bufferCount = interleaved ? 1 : channelData.count
            let size = AudioBufferList.sizeInBytes(maximumBuffers: bufferCount)
            storage = UnsafeMutableRawPointer.allocate(
                byteCount: size,
                alignment: MemoryLayout<AudioBufferList>.alignment
            )
            storage.initializeMemory(as: UInt8.self, repeating: 0, count: size)
            pointer = storage.assumingMemoryBound(to: AudioBufferList.self)
            pointer.pointee.mNumberBuffers = UInt32(bufferCount)

            let abl = UnsafeMutableAudioBufferListPointer(pointer)
            if interleaved {
                let channels = channelData.count
                let frames = channelData.first?.count ?? 0
                let samples = UnsafeMutablePointer<Float>.allocate(capacity: max(1, frames * channels))
                for frame in 0..<frames {
                    for ch in 0..<channels {
                        samples[frame * channels + ch] = channelData[ch][frame]
                    }
                }
                channelAllocations.append(samples)
                abl[0] = AudioBuffer(
                    mNumberChannels: UInt32(channels),
                    mDataByteSize: UInt32(frames * channels * MemoryLayout<Float>.size),
                    mData: UnsafeMutableRawPointer(samples)
                )
            } else {
                for ch in 0..<channelData.count {
                    let frames = channelData[ch].count
                    let samples = UnsafeMutablePointer<Float>.allocate(capacity: max(1, frames))
                    for frame in 0..<frames {
                        samples[frame] = channelData[ch][frame]
                    }
                    channelAllocations.append(samples)
                    abl[ch] = AudioBuffer(
                        mNumberChannels: 1,
                        mDataByteSize: UInt32(frames * MemoryLayout<Float>.size),
                        mData: UnsafeMutableRawPointer(samples)
                    )
                }
            }
        }

        deinit {
            for ptr in channelAllocations {
                ptr.deallocate()
            }
            storage.deallocate()
        }

        func readChannels(interleaved: Bool) -> [[Float]] {
            let abl = UnsafeMutableAudioBufferListPointer(pointer)
            if interleaved {
                let channels = Int(abl[0].mNumberChannels)
                let totalSamples = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
                let frames = totalSamples / channels
                let data = abl[0].mData!.assumingMemoryBound(to: Float.self)
                var result = Array(repeating: Array(repeating: Float(0), count: frames), count: channels)
                for frame in 0..<frames {
                    for ch in 0..<channels {
                        result[ch][frame] = data[frame * channels + ch]
                    }
                }
                return result
            } else {
                return abl.map { buffer in
                    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    let data = buffer.mData!.assumingMemoryBound(to: Float.self)
                    return Array(UnsafeBufferPointer(start: data, count: count))
                }
            }
        }
    }

    @Test("Interleaved to interleaved copies samples exactly")
    func interleavedToInterleaved() {
        let input = TestBufferList(channelData: [[0.1, 0.2, 0.3], [-0.4, -0.5, -0.6]], interleaved: true)
        let output = TestBufferList(channelData: [[9, 9, 9], [9, 9, 9]], interleaved: true)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: true) == [[0.1, 0.2, 0.3], [-0.4, -0.5, -0.6]])
    }

    @Test("Non-interleaved to non-interleaved copies samples exactly")
    func nonInterleavedToNonInterleaved() {
        let input = TestBufferList(channelData: [[0.25, 0.5], [-0.25, -0.5]], interleaved: false)
        let output = TestBufferList(channelData: [[1, 1], [1, 1]], interleaved: false)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: false) == [[0.25, 0.5], [-0.25, -0.5]])
    }

    @Test("Interleaved to non-interleaved converts cleanly")
    func interleavedToNonInterleaved() {
        let input = TestBufferList(channelData: [[0.1, 0.3, 0.5], [0.2, 0.4, 0.6]], interleaved: true)
        let output = TestBufferList(channelData: [[9, 9, 9], [9, 9, 9]], interleaved: false)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: false) == [[0.1, 0.3, 0.5], [0.2, 0.4, 0.6]])
    }

    @Test("Non-interleaved to interleaved converts cleanly")
    func nonInterleavedToInterleaved() {
        let input = TestBufferList(channelData: [[0.1, 0.3, 0.5], [0.2, 0.4, 0.6]], interleaved: false)
        let output = TestBufferList(channelData: [[9, 9, 9], [9, 9, 9]], interleaved: true)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: true) == [[0.1, 0.3, 0.5], [0.2, 0.4, 0.6]])
    }

    @Test("Shorter input zero-fills trailing output frames")
    func shorterInputZeroFillsRemainder() {
        let input = TestBufferList(channelData: [[0.5, 0.25], [-0.5, -0.25]], interleaved: false)
        let output = TestBufferList(channelData: [[9, 9, 9, 9], [9, 9, 9, 9]], interleaved: false)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: false) == [[0.5, 0.25, 0, 0], [-0.5, -0.25, 0, 0]])
    }

    @Test("Mono input duplicates safely to stereo output")
    func monoToStereo() {
        let input = TestBufferList(channelData: [[0.2, -0.3]], interleaved: false)
        let output = TestBufferList(channelData: [[9, 9], [9, 9]], interleaved: true)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: true) == [[0.2, -0.3], [0.2, -0.3]])
    }

    @Test("Non-finite samples are clamped to zero in conversion path")
    func nonFiniteClampedToZero() {
        let input = TestBufferList(channelData: [[Float.nan, Float.infinity, -0.25], [0.5, -Float.infinity, 0.25]], interleaved: true)
        let output = TestBufferList(channelData: [[9, 9, 9], [9, 9, 9]], interleaved: false)

        BufferAdapter.copyPassThrough(input: input.pointer, output: output.pointer)

        #expect(output.readChannels(interleaved: false) == [[0, 0, -0.25], [0.5, 0, 0.25]])
    }
}
