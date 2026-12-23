import Foundation

/// Final limiting management stage supporting both:
/// 1. Transparent Preamp Reduction (static headroom + hard safety ceiling only)
/// 2. Dynamic Limiter (stereo-linked peak envelope follower + soft knee + hard safety ceiling)
///
/// Always applies a final non-finite (`NaN`/`Inf`) guard to protect speakers and IEMs.
final class LimiterKernel {
    private var sampleRate: Double = 48_000.0
    private var mode: LimitingMode = .preampReduction
    private var thresholdLinear: Double = pow(10.0, -6.0 / 20.0)
    private var ceilingLinear: Double = pow(10.0, -0.3 / 20.0)

    private var attackCoeff: Double = 0.0
    private var releaseCoeff: Double = 0.0
    private var envelope: Double = 0.0

    // Minimum gain factor applied in the last processed block (for UI gain-reduction metering).
    private(set) var lastMinGainLinear: Double = 1.0

    func prepare(sampleRate: Double) {
        self.sampleRate = max(8_000.0, sampleRate)
        // Fast attack (~0.8 ms), smooth musical release (~90 ms).
        attackCoeff = exp(-1.0 / (self.sampleRate * 0.0008))
        releaseCoeff = exp(-1.0 / (self.sampleRate * 0.090))
        reset()
    }

    func reset() {
        envelope = 0.0
        lastMinGainLinear = 1.0
    }

    func update(mode: LimitingMode, thresholdDB: Double, ceilingDB: Double) {
        self.mode = mode
        let safeThreshold = thresholdDB.clamped(to: -24.0...0.0)
        let safeCeiling = ceilingDB.clamped(to: -6.0...0.0)
        thresholdLinear = pow(10.0, safeThreshold / 20.0)
        ceilingLinear = pow(10.0, safeCeiling / 20.0)
    }

    @inline(__always)
    func process(
        left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }
        let ceiling = ceilingLinear
        var minGain = 1.0

        if mode == .preampReduction {
            // Transparent mode: zero pumping; hard safety ceiling + NaN/Inf fuse only.
            for i in 0..<frameCount {
                let rawL = left[i]
                let rawR = right[i]
                let l = rawL.isFinite ? rawL : 0.0
                let r = rawR.isFinite ? rawR : 0.0
                let peak = max(abs(l), abs(r))
                if peak > ceiling && peak > 1e-12 {
                    let g = ceiling / peak
                    if g < minGain { minGain = g }
                }
                left[i] = l.clamped(to: -ceiling...ceiling)
                right[i] = r.clamped(to: -ceiling...ceiling)
            }
            lastMinGainLinear = minGain
            return
        }

        // Dynamic Limiter mode: stereo-linked envelope follower + smooth gain reduction + safety ceiling.
        let threshold = min(thresholdLinear, ceiling)
        var env = envelope
        let atk = attackCoeff
        let rel = releaseCoeff

        for i in 0..<frameCount {
            var l = left[i]
            var r = right[i]
            if !l.isFinite { l = 0.0 }
            if !r.isFinite { r = 0.0 }

            let peak = max(abs(l), abs(r))
            if peak > env {
                env = atk * env + (1.0 - atk) * peak
            } else {
                env = rel * env + (1.0 - rel) * peak
            }

            let gain: Double
            if env > threshold && env > 1e-12 {
                // Smooth soft-ratio limiting toward ceiling above threshold.
                let over = env / threshold
                let compressed = threshold * (1.0 + log(over) * 0.35)
                gain = min(1.0, min(compressed, ceiling) / env)
            } else {
                gain = 1.0
            }

            if gain < minGain { minGain = gain }

            let outL = l * gain
            let outR = r * gain
            left[i] = outL.clamped(to: -ceiling...ceiling)
            right[i] = outR.clamped(to: -ceiling...ceiling)
        }

        envelope = (env.isFinite && env > 1e-20) ? env : 0.0
        lastMinGainLinear = minGain
    }
}
