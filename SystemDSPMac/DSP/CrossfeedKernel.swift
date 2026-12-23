import Foundation

/// Zero-allocation, 64-bit Bauer Stereophonic-to-Binaural (BS2B) style headphone crossfeed.
///
/// Blends a gently low-passed copy of each channel into the opposite ear with a matching
/// direct-path high-shelf compensation so hard-panned stereo mixes sound more natural on
/// IEMs/headphones without muddying the low end.
final class CrossfeedKernel {
    private var sampleRate: Double = 48_000.0
    private var parameters = CrossfeedParameters()

    // Direct path high-shelf/compensating filter coefficients.
    private var b0Direct: Double = 1.0
    private var b1Direct: Double = 0.0
    private var a1Direct: Double = 0.0

    // Crossfeed low-pass filter coefficients.
    private var b0Cross: Double = 0.0
    private var a1Cross: Double = 0.0

    // Filter state per channel.
    private var directZ1L: Double = 0.0
    private var directZ1R: Double = 0.0
    private var crossZ1L: Double = 0.0
    private var crossZ1R: Double = 0.0

    // Smooth bypass fade to prevent clicks when toggling.
    private var currentMix: Double = 0.0
    private var targetMix: Double = 0.0
    private var mixSmoothCoeff: Double = 0.002

    func prepare(sampleRate: Double) {
        self.sampleRate = max(8_000.0, sampleRate)
        mixSmoothCoeff = 1.0 - exp(-1.0 / (self.sampleRate * 0.015))
        recomputeCoefficients()
        currentMix = targetMix
        reset()
    }

    func reset() {
        directZ1L = 0.0
        directZ1R = 0.0
        crossZ1L = 0.0
        crossZ1R = 0.0
    }

    func update(parameters newParams: CrossfeedParameters) {
        let clamped = CrossfeedParameters(
            enabled: newParams.enabled,
            cutoffHz: newParams.cutoffHz.clamped(to: 300.0...1200.0),
            feedDB: newParams.feedDB.clamped(to: 1.0...15.0)
        )
        let coeffsChanged = abs(clamped.cutoffHz - parameters.cutoffHz) > 0.5
            || abs(clamped.feedDB - parameters.feedDB) > 0.02
        parameters = clamped
        targetMix = clamped.enabled ? 1.0 : 0.0
        if coeffsChanged {
            recomputeCoefficients()
        }
    }

    private func recomputeCoefficients() {
        let fs = sampleRate
        let fcut = parameters.cutoffHz.clamped(to: 300.0...1200.0)
        let feedDB = parameters.feedDB.clamped(to: 1.0...15.0)

        // Classic BS2B single-pole filter coefficients (Boris Mikhaylov, libbs2b).
        let gainLow = pow(10.0, feedDB / 20.0)
        let gainHiBoost = pow(10.0, feedDB / 40.0) // gentle shelf compensation

        let loBoost = 1.0 / (1.0 + gainLow)
        let hiBoost = gainHiBoost / (1.0 + gainHiBoost)

        let omegaLo = 2.0 * Double.pi * fcut / fs
        let xLo = exp(-omegaLo)
        a1Cross = xLo
        b0Cross = (1.0 - xLo) * loBoost

        // Direct path: gentle high-shelf complement matching the low-end crossfeed sum.
        let omegaHi = 2.0 * Double.pi * fcut / fs
        let xHi = exp(-omegaHi)
        let g = max(0.25, 1.0 - loBoost)
        a1Direct = xHi
        b0Direct = 1.0 - g * (1.0 - xHi)
        b1Direct = -xHi + g * (1.0 - xHi) * (hiBoost - 0.5)
        // Normalize DC gain so center/mono material stays level.
        let dcGain = (b0Direct + b1Direct) / max(1e-6, 1.0 - a1Direct)
        if dcGain.isFinite && dcGain > 0.1 {
            let norm = (1.0 - loBoost) / dcGain
            b0Direct *= norm
            b1Direct *= norm
        }
    }

    @inline(__always)
    func process(
        left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }
        if targetMix == 0.0 && currentMix < 1e-6 {
            return
        }

        let b0d = b0Direct
        let b1d = b1Direct
        let a1d = a1Direct
        let b0c = b0Cross
        let a1c = a1Cross
        let alpha = mixSmoothCoeff
        let target = targetMix

        var dzL = directZ1L
        var dzR = directZ1R
        var czL = crossZ1L
        var czR = crossZ1R
        var mix = currentMix

        for i in 0..<frameCount {
            let inL = left[i]
            let inR = right[i]

            let dirL = b0d * inL + dzL
            dzL = b1d * inL + a1d * dirL

            let dirR = b0d * inR + dzR
            dzR = b1d * inR + a1d * dirR

            let crossL = b0c * inL + a1c * czL
            czL = crossL

            let crossR = b0c * inR + a1c * czR
            czR = crossR

            let wetL = dirL + crossR
            let wetR = dirR + crossL

            mix += (target - mix) * alpha
            left[i] = inL + (wetL - inL) * mix
            right[i] = inR + (wetR - inR) * mix
        }

        directZ1L = abs(dzL) > 1e-20 && dzL.isFinite ? dzL : 0.0
        directZ1R = abs(dzR) > 1e-20 && dzR.isFinite ? dzR : 0.0
        crossZ1L = abs(czL) > 1e-20 && czL.isFinite ? czL : 0.0
        crossZ1R = abs(czR) > 1e-20 && czR.isFinite ? czR : 0.0
        currentMix = abs(mix - target) < 1e-6 ? target : mix
    }
}
