import CoreAudio
import Foundation

/// Detected layout descriptor for an `AudioBufferList` containing Float32 PCM data.
struct AudioBufferLayout: Equatable, Sendable {
    enum Interleaving: String, Equatable, Sendable {
        case interleaved
        case nonInterleaved
    }

    let interleaving: Interleaving
    let bufferCount: Int
    let channelCount: Int
    let frameCount: Int
}

/// Real-time safe, zero-allocation Float32 `AudioBufferList` adapter.
///
/// Inspects `mNumberBuffers` and `mNumberChannels` at runtime and handles
/// interleaved ↔ interleaved, non-interleaved ↔ non-interleaved,
/// interleaved ↔ non-interleaved, and mono/stereo channel mismatches cleanly.
enum BufferAdapter {

    /// Inspects the runtime layout of a Float32 `AudioBufferList`.
    @inline(__always)
    static func inspect(bufferList: UnsafePointer<AudioBufferList>) -> AudioBufferLayout? {
        let count = Int(bufferList.pointee.mNumberBuffers)
        guard count > 0 else { return nil }

        let buffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: bufferList)
        )
        let first = buffers[0]
        let channelsPerBuffer = Int(first.mNumberChannels)
        guard channelsPerBuffer > 0 else { return nil }

        let bytesPerSample = MemoryLayout<Float>.size
        let totalSamplesInFirst = Int(first.mDataByteSize) / bytesPerSample

        if count == 1 {
            let frames = totalSamplesInFirst / channelsPerBuffer
            return AudioBufferLayout(
                interleaving: .interleaved,
                bufferCount: 1,
                channelCount: channelsPerBuffer,
                frameCount: frames
            )
        } else {
            return AudioBufferLayout(
                interleaving: .nonInterleaved,
                bufferCount: count,
                channelCount: count,
                frameCount: totalSamplesInFirst
            )
        }
    }

    /// Writes silence (0.0) into every Float32 sample across all buffers.
    @inline(__always)
    static func clear(bufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        for index in 0..<buffers.count {
            guard let data = buffers[index].mData else { continue }
            let byteSize = Int(buffers[index].mDataByteSize)
            if byteSize > 0 {
                memset(data, 0, byteSize)
            }
        }
    }

    /// Real-time pass-through copy from `input` to `output`, adapting layout
    /// and channel count on the fly with zero allocations.
    @inline(__always)
    static func copyPassThrough(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>
    ) {
        let inBuffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: input)
        )
        let outBuffers = UnsafeMutableAudioBufferListPointer(output)

        guard
            let inLayout = inspect(bufferList: input),
            let outLayout = inspect(bufferList: output),
            inLayout.frameCount > 0,
            outLayout.frameCount > 0
        else {
            clear(bufferList: output)
            return
        }

        let framesToCopy = min(inLayout.frameCount, outLayout.frameCount)

        // Fast path: identical interleaving, buffer count, and channel count.
        if inLayout.interleaving == outLayout.interleaving,
           inLayout.bufferCount == outLayout.bufferCount,
           inLayout.channelCount == outLayout.channelCount {
            let bytesPerFramePerBuffer: Int =
                inLayout.interleaving == .interleaved
                ? inLayout.channelCount * MemoryLayout<Float>.size
                : MemoryLayout<Float>.size
            let copyBytes = framesToCopy * bytesPerFramePerBuffer

            for index in 0..<outBuffers.count {
                guard
                    let src = inBuffers[index].mData,
                    let dst = outBuffers[index].mData
                else {
                    continue
                }
                let outBytes = Int(outBuffers[index].mDataByteSize)
                let clampedCopy = min(copyBytes, min(Int(inBuffers[index].mDataByteSize), outBytes))
                if clampedCopy > 0 {
                    memcpy(dst, src, clampedCopy)
                }
                if outBytes > clampedCopy {
                    memset(dst.advanced(by: clampedCopy), 0, outBytes - clampedCopy)
                }
            }
            return
        }

        // General path: de-interleave/re-interleave & adapt channel counts.
        let bytesPerSample = MemoryLayout<Float>.size
        for outChannel in 0..<outLayout.channelCount {
            let srcChannel = min(outChannel, inLayout.channelCount - 1)

            // Resolve output pointer and stride.
            let outPtr: UnsafeMutablePointer<Float>
            let outStride: Int
            if outLayout.interleaving == .interleaved {
                guard let raw = outBuffers[0].mData else { continue }
                outPtr = raw.assumingMemoryBound(to: Float.self).advanced(by: outChannel)
                outStride = outLayout.channelCount
            } else {
                guard let raw = outBuffers[outChannel].mData else { continue }
                outPtr = raw.assumingMemoryBound(to: Float.self)
                outStride = 1
            }

            // Resolve input pointer and stride.
            let inPtr: UnsafePointer<Float>
            let inStride: Int
            if inLayout.interleaving == .interleaved {
                guard let raw = inBuffers[0].mData else {
                    zeroChannel(outPtr, stride: outStride, frames: outLayout.frameCount)
                    continue
                }
                inPtr = UnsafePointer(raw.assumingMemoryBound(to: Float.self)).advanced(by: srcChannel)
                inStride = inLayout.channelCount
            } else {
                guard let raw = inBuffers[srcChannel].mData else {
                    zeroChannel(outPtr, stride: outStride, frames: outLayout.frameCount)
                    continue
                }
                inPtr = UnsafePointer(raw.assumingMemoryBound(to: Float.self))
                inStride = 1
            }

            _ = bytesPerSample
            for frame in 0..<framesToCopy {
                let sample = inPtr[frame * inStride]
                outPtr[frame * outStride] = sample.isFinite ? sample : 0
            }

            if outLayout.frameCount > framesToCopy {
                for frame in framesToCopy..<outLayout.frameCount {
                    outPtr[frame * outStride] = 0
                }
            }
        }
    }

    @inline(__always)
    private static func zeroChannel(
        _ ptr: UnsafeMutablePointer<Float>,
        stride: Int,
        frames: Int
    ) {
        for frame in 0..<frames {
            ptr[frame * stride] = 0
        }
    }
}
