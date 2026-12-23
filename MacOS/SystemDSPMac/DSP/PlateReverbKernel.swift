import Foundation

/// True stereo 64-bit (`Double`) Dattorro Plate Reverb engine.
/// Pre-allocates all delay lines during `prepare(sampleRate:)`, uses a zero-trig
/// quadrature oscillator LFO, and smoothly interpolates delay lengths so parameter
/// changes never click.
final class PlateReverbKernel {
    private struct DelayLine {
        var buffer: [Double] = []
        var writeIndex: Int = 0
        var mask: Int = 0

        mutating func allocate(minSamples: Int) {
            var size = 1
            while size < max(2, minSamples) {
                size <<= 1
            }
            buffer = Array(repeating: 0.0, count: size)
            writeIndex = 0
            mask = size - 1
        }

        mutating func clear() {
            for i in 0..<buffer.count {
                buffer[i] = 0.0
            }
            writeIndex = 0
        }

        @inline(__always)
        mutating func write(_ sample: Double) {
            buffer[writeIndex] = sample
            writeIndex = (writeIndex + 1) & mask
        }

        @inline(__always)
        func read(delaySamples: Int) -> Double {
            let d = max(1, min(delaySamples, mask))
            let idx = (writeIndex - d) & mask
            return buffer[idx]
        }

        @inline(__always)
        func readInterpolated(delaySamples: Double) -> Double {
            let clamped = delaySamples.clamped(to: 1.0...Double(mask - 1))
            let intPart = Int(clamped)
            let frac = clamped - Double(intPart)
            let idx0 = (writeIndex - intPart) & mask
            let idx1 = (idx0 - 1) & mask
            let s0 = buffer[idx0]
            let s1 = buffer[idx1]
            return s0 + (s1 - s0) * frac
        }
    }

    private struct AllPass {
        var delay = DelayLine()
        var gain: Double = 0.5
        var delaySamples: Int = 1

        @inline(__always)
        mutating func process(_ input: Double, modulatedDelay: Double? = nil) -> Double {
            let delayed = modulatedDelay.map { delay.readInterpolated(delaySamples: $0) }
                ?? delay.read(delaySamples: delaySamples)
            let v = input - gain * delayed
            delay.write(v)
            let out = delayed + gain * v
            return abs(out) > 1e-20 ? out : 0.0
        }
    }

    private static let refRate = 29_761.0

    private var sampleRate: Double = 48_000.0
    private var params = ReverbParameters()

    private var preDelayL = DelayLine()
    private var preDelayR = DelayLine()
    private var currentPreDelaySamples: Double = 1.0
    private var targetPreDelaySamples: Double = 1.0

    private var inputLPF_L: Double = 0.0
    private var inputLPF_R: Double = 0.0
    private var inputLPFCoeff: Double = 0.5

    private var inAP1L = AllPass()
    private var inAP2L = AllPass()
    private var inAP1R = AllPass()
    private var inAP2R = AllPass()

    private var tankAP1L = AllPass()
    private var tankAP2L = AllPass()
    private var tankDelay1L = DelayLine()
    private var tankDelay2L = DelayLine()
    private var dampL: Double = 0.0

    private var tankAP1R = AllPass()
    private var tankAP2R = AllPass()
    private var tankDelay1R = DelayLine()
    private var tankDelay2R = DelayLine()
    private var dampR: Double = 0.0

    private var tankFeedbackL: Double = 0.0
    private var tankFeedbackR: Double = 0.0

    // Smoothed size/delay lengths
    private var lenD1L = 1.0
    private var lenD2L = 1.0
    private var lenD1R = 1.0
    private var lenD2R = 1.0
    private var targetD1L = 1.0
    private var targetD2L = 1.0
    private var targetD1R = 1.0
    private var targetD2R = 1.0
    private var baseModL = 1.0
    private var baseModR = 1.0
    private var modExcursion = 8.0

    // Zero-trig quadrature rotation LFO
    private var lfoSin: Double = 0.0
    private var lfoCos: Double = 1.0
    private var lfoRotSin: Double = 0.0
    private var lfoRotCos: Double = 1.0
    private var lfoRenormCounter: Int = 0

    // Smoothed wet mix
    private var currentMix: Double = 0.0
    private var targetMix: Double = 0.0
    private var currentPreDelayMix: Double = 0.5
    private var smoothCoeff: Double = 0.001

    func prepare(sampleRate: Double) {
        self.sampleRate = max(8_000.0, sampleRate)
        let scale = self.sampleRate / Self.refRate
        let maxSizeScale = 2.0 * scale

        smoothCoeff = 1.0 - exp(-1.0 / (self.sampleRate * 0.025))
        let lfoInc = 2.0 * Double.pi * 0.72 / self.sampleRate
        lfoRotSin = sin(lfoInc)
        lfoRotCos = cos(lfoInc)
        modExcursion = 12.0 * scale

        let maxPreDelay = Int(ceil(self.sampleRate * 0.16)) + 8
        preDelayL.allocate(minSamples: maxPreDelay)
        preDelayR.allocate(minSamples: maxPreDelay)

        inAP1L.delay.allocate(minSamples: Int(ceil(142.0 * scale)) + 16)
        inAP1L.delaySamples = max(1, Int(142.0 * scale))
        inAP1L.gain = 0.75

        inAP2L.delay.allocate(minSamples: Int(ceil(277.0 * scale)) + 16)
        inAP2L.delaySamples = max(1, Int(277.0 * scale))
        inAP2L.gain = 0.625

        inAP1R.delay.allocate(minSamples: Int(ceil(107.0 * scale)) + 16)
        inAP1R.delaySamples = max(1, Int(107.0 * scale))
        inAP1R.gain = 0.75

        inAP2R.delay.allocate(minSamples: Int(ceil(379.0 * scale)) + 16)
        inAP2R.delaySamples = max(1, Int(379.0 * scale))
        inAP2R.gain = 0.625

        tankAP1L.delay.allocate(minSamples: Int(ceil(672.0 * maxSizeScale)) + 64)
        tankAP1L.gain = 0.70
        tankAP2L.delay.allocate(minSamples: Int(ceil(1800.0 * maxSizeScale)) + 64)
        tankAP2L.gain = 0.50

        tankAP1R.delay.allocate(minSamples: Int(ceil(908.0 * maxSizeScale)) + 64)
        tankAP1R.gain = 0.70
        tankAP2R.delay.allocate(minSamples: Int(ceil(2656.0 * maxSizeScale)) + 64)
        tankAP2R.gain = 0.50

        tankDelay1L.allocate(minSamples: Int(ceil(4453.0 * maxSizeScale)) + 64)
        tankDelay2L.allocate(minSamples: Int(ceil(3720.0 * maxSizeScale)) + 64)
        tankDelay1R.allocate(minSamples: Int(ceil(4217.0 * maxSizeScale)) + 64)
        tankDelay2R.allocate(minSamples: Int(ceil(3163.0 * maxSizeScale)) + 64)

        update(parameters: params)
        currentPreDelaySamples = targetPreDelaySamples
        lenD1L = targetD1L
        lenD2L = targetD2L
        lenD1R = targetD1R
        lenD2R = targetD2R
        reset()
    }

    func reset() {
        preDelayL.clear()
        preDelayR.clear()
        inAP1L.delay.clear()
        inAP2L.delay.clear()
        inAP1R.delay.clear()
        inAP2R.delay.clear()
        tankAP1L.delay.clear()
        tankAP2L.delay.clear()
        tankAP1R.delay.clear()
        tankAP2R.delay.clear()
        tankDelay1L.clear()
        tankDelay2L.clear()
        tankDelay1R.clear()
        tankDelay2R.clear()
        inputLPF_L = 0.0
        inputLPF_R = 0.0
        dampL = 0.0
        dampR = 0.0
        tankFeedbackL = 0.0
        tankFeedbackR = 0.0
        lfoSin = 0.0
        lfoCos = 1.0
        lfoRenormCounter = 0
    }

    func update(parameters: ReverbParameters) {
        self.params = parameters
        let scale = sampleRate / Self.refRate
        let sizeScale = parameters.size.clamped(to: 0.25...2.0) * scale

        targetPreDelaySamples = max(1.0, sampleRate * parameters.preDelayMs.clamped(to: 0...150) / 1000.0)

        let cutoff = parameters.filterHz.clamped(to: 500.0...min(20_000.0, sampleRate * 0.45))
        inputLPFCoeff = (1.0 - exp(-2.0 * Double.pi * cutoff / sampleRate)).clamped(to: 0.01...0.999)

        baseModL = max(16.0, 672.0 * sizeScale)
        baseModR = max(16.0, 908.0 * sizeScale)
        tankAP2L.delaySamples = max(8, Int(1800.0 * sizeScale))
        tankAP2R.delaySamples = max(8, Int(2656.0 * sizeScale))

        targetD1L = max(16.0, 4453.0 * sizeScale)
        targetD2L = max(16.0, 3720.0 * sizeScale)
        targetD1R = max(16.0, 4217.0 * sizeScale)
        targetD2R = max(16.0, 3163.0 * sizeScale)

        targetMix = parameters.enabled ? parameters.mix.clamped(to: 0.0...1.0) : 0.0
    }

    /// Releases delay line memory when bypassed to keep idle RAM footprint low.
    func releaseBuffers() {
        preDelayL.buffer = []
        preDelayR.buffer = []
        inAP1L.delay.buffer = []
        inAP2L.delay.buffer = []
        inAP1R.delay.buffer = []
        inAP2R.delay.buffer = []
        tankAP1L.delay.buffer = []
        tankAP2L.delay.buffer = []
        tankAP1R.delay.buffer = []
        tankAP2R.delay.buffer = []
        tankDelay1L.buffer = []
        tankDelay2L.buffer = []
        tankDelay1R.buffer = []
        tankDelay2R.buffer = []
        currentMix = 0.0
        targetMix = 0.0
    }

    @inline(__always)
    func process(
        left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }

        if targetMix < 1e-5 && currentMix < 1e-5 {
            currentMix = 0.0
            return
        }

        let decay = params.fade.clamped(to: 0.0...0.95)
        let damp = params.damp.clamped(to: 0.0...0.98)
        let lpf = inputLPFCoeff
        let targetWet = targetMix
        let targetPDMix = params.preDelayMix.clamped(to: 0.0...1.0)
        let alpha = smoothCoeff

        var mix = currentMix
        var pdMix = currentPreDelayMix
        var pdSamples = currentPreDelaySamples
        var d1LenL = lenD1L
        var d2LenL = lenD2L
        var d1LenR = lenD1R
        var d2LenR = lenD2R

        let rs = lfoRotSin
        let rc = lfoRotCos

        for i in 0..<frameCount {
            mix += (targetWet - mix) * alpha
            pdMix += (targetPDMix - pdMix) * alpha
            pdSamples += (targetPreDelaySamples - pdSamples) * alpha
            d1LenL += (targetD1L - d1LenL) * alpha
            d2LenL += (targetD2L - d2LenL) * alpha
            d1LenR += (targetD1R - d1LenR) * alpha
            d2LenR += (targetD2R - d2LenR) * alpha

            let dryL = left[i]
            let dryR = right[i]

            preDelayL.write(dryL)
            preDelayR.write(dryR)
            let pdL = preDelayL.readInterpolated(delaySamples: pdSamples)
            let pdR = preDelayR.readInterpolated(delaySamples: pdSamples)

            let tankInRawL = dryL * (1.0 - pdMix) + pdL * pdMix
            let tankInRawR = dryR * (1.0 - pdMix) + pdR * pdMix

            inputLPF_L += lpf * (tankInRawL - inputLPF_L)
            inputLPF_R += lpf * (tankInRawR - inputLPF_R)

            let diffL = inAP2L.process(inAP1L.process(inputLPF_L))
            let diffR = inAP2R.process(inAP1R.process(inputLPF_R))

            // Quadrature rotation oscillator (zero sin/cos per sample)
            let nextSin = lfoSin * rc + lfoCos * rs
            let nextCos = lfoCos * rc - lfoSin * rs
            lfoSin = nextSin
            lfoCos = nextCos
            lfoRenormCounter &+= 1
            if lfoRenormCounter >= 4096 {
                lfoRenormCounter = 0
                let inv = 1.0 / sqrt(lfoSin * lfoSin + lfoCos * lfoCos)
                lfoSin *= inv
                lfoCos *= inv
            }

            let tL1 = tankAP1L.process(
                diffL + decay * tankFeedbackR,
                modulatedDelay: baseModL + modExcursion * lfoSin
            )
            tankDelay1L.write(tL1)
            let d1L = tankDelay1L.readInterpolated(delaySamples: d1LenL)
            dampL += (1.0 - damp) * (d1L - dampL)
            let tL2 = tankAP2L.process(dampL * decay)
            tankDelay2L.write(tL2)
            tankFeedbackL = tankDelay2L.readInterpolated(delaySamples: d2LenL)

            let tR1 = tankAP1R.process(
                diffR + decay * tankFeedbackL,
                modulatedDelay: baseModR + modExcursion * lfoCos
            )
            tankDelay1R.write(tR1)
            let d1R = tankDelay1R.readInterpolated(delaySamples: d1LenR)
            dampR += (1.0 - damp) * (d1R - dampR)
            let tR2 = tankAP2R.process(dampR * decay)
            tankDelay2R.write(tR2)
            tankFeedbackR = tankDelay2R.readInterpolated(delaySamples: d2LenR)

            if abs(tankFeedbackL) < 1e-20 { tankFeedbackL = 0.0 }
            if abs(tankFeedbackR) < 1e-20 { tankFeedbackR = 0.0 }

            let wetL = 0.6 * (d1L - tL2) + 0.4 * d1R
            let wetR = 0.6 * (d1R - tR2) + 0.4 * d1L

            left[i] = dryL * (1.0 - mix) + wetL * mix
            right[i] = dryR * (1.0 - mix) + wetR * mix
        }

        currentMix = abs(mix - targetWet) < 1e-6 ? targetWet : mix
        currentPreDelayMix = pdMix
        currentPreDelaySamples = pdSamples
        lenD1L = d1LenL
        lenD2L = d2LenL
        lenD1R = d1LenR
        lenD2R = d2LenR
    }
}
