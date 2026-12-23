import Foundation

/// Real-time Mid/Side booster boosting the Side channel by `0 ... +22 dB` relative to Mid.
/// Uses exponential parameter smoothing (~25 ms) so slider adjustments never click or zipper.
final class StereoWidthDSPKernel {
    private var sampleRate: Double = 48_000.0
    private var currentSideGain: Double = 1.0
    private var targetSideGain: Double = 1.0
    private var smoothingCoeff: Double = 0.001

    func prepare(sampleRate: Double) {
        self.sampleRate = max(8_000.0, sampleRate)
        let tauSeconds = 0.025
        smoothingCoeff = 1.0 - exp(-1.0 / (self.sampleRate * tauSeconds))
        currentSideGain = targetSideGain
    }

    func setSideBoostDB(_ db: Double) {
        let clamped = db.clamped(to: 0.0...22.0)
        targetSideGain = pow(10.0, clamped / 20.0)
    }

    @inline(__always)
    func process(
        left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }

        // Fast bypass when settled at 0 dB (gain = 1.0).
        if abs(targetSideGain - 1.0) < 1e-6 && abs(currentSideGain - 1.0) < 1e-6 {
            currentSideGain = 1.0
            return
        }

        let target = targetSideGain
        let alpha = smoothingCoeff
        var sideGain = currentSideGain

        for i in 0..<frameCount {
            sideGain += (target - sideGain) * alpha
            let l = left[i]
            let r = right[i]
            let mid = 0.5 * (l + r)
            let side = 0.5 * (l - r) * sideGain
            left[i] = mid + side
            right[i] = mid - side
        }

        if abs(sideGain - target) < 1e-7 {
            sideGain = target
        }
        currentSideGain = sideGain
    }
}
