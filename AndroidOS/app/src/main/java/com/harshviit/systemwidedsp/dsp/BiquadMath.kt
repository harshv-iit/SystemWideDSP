package com.harshviit.systemwidedsp.dsp

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

data class BiquadCoeffs(
    val b0: Double = 1.0,
    val b1: Double = 0.0,
    val b2: Double = 0.0,
    val a1: Double = 0.0,
    val a2: Double = 0.0,
    val active: Boolean = false
)

data class MappedEqBand(
    val cutoffFrequencyHz: Float,
    val gainDB: Float
)

/**
 * Pure 64-bit RBJ cookbook biquad math matching the macOS `ParametricEQKernel`.
 * Zero Android framework dependencies so it runs directly in fast JVM unit tests.
 */
object BiquadMath {

    fun computeCoefficients(band: PEQBand, sampleRate: Double): BiquadCoeffs {
        if (!band.enabled) return BiquadCoeffs()
        if ((band.type == FilterType.PEAKING ||
                band.type == FilterType.LOW_SHELF ||
                band.type == FilterType.HIGH_SHELF) &&
            kotlin.math.abs(band.gainDB) < 0.001
        ) {
            return BiquadCoeffs()
        }

        val safeRate = sampleRate.coerceAtLeast(8_000.0)
        val f0 = band.frequency.coerceIn(20.0, safeRate * 0.45)
        val q = band.q.coerceIn(0.1, 12.0)
        val gainDB = band.gainDB.coerceIn(-24.0, 24.0)

        val omega = 2.0 * PI * f0 / safeRate
        val sinW = sin(omega)
        val cosW = cos(omega)
        val alpha = sinW / (2.0 * q)
        val aAmp = 10.0.pow(gainDB / 40.0)

        val b0: Double
        val b1: Double
        val b2: Double
        val a0: Double
        val a1: Double
        val a2: Double

        when (band.type) {
            FilterType.PEAKING -> {
                b0 = 1.0 + alpha * aAmp
                b1 = -2.0 * cosW
                b2 = 1.0 - alpha * aAmp
                a0 = 1.0 + alpha / aAmp
                a1 = -2.0 * cosW
                a2 = 1.0 - alpha / aAmp
            }

            FilterType.LOW_SHELF -> {
                val twoSqrtAAlpha = 2.0 * sqrt(aAmp) * alpha
                b0 = aAmp * ((aAmp + 1.0) - (aAmp - 1.0) * cosW + twoSqrtAAlpha)
                b1 = 2.0 * aAmp * ((aAmp - 1.0) - (aAmp + 1.0) * cosW)
                b2 = aAmp * ((aAmp + 1.0) - (aAmp - 1.0) * cosW - twoSqrtAAlpha)
                a0 = (aAmp + 1.0) + (aAmp - 1.0) * cosW + twoSqrtAAlpha
                a1 = -2.0 * ((aAmp - 1.0) + (aAmp + 1.0) * cosW)
                a2 = (aAmp + 1.0) + (aAmp - 1.0) * cosW - twoSqrtAAlpha
            }

            FilterType.HIGH_SHELF -> {
                val twoSqrtAAlpha = 2.0 * sqrt(aAmp) * alpha
                b0 = aAmp * ((aAmp + 1.0) + (aAmp - 1.0) * cosW + twoSqrtAAlpha)
                b1 = -2.0 * aAmp * ((aAmp - 1.0) + (aAmp + 1.0) * cosW)
                b2 = aAmp * ((aAmp + 1.0) + (aAmp - 1.0) * cosW - twoSqrtAAlpha)
                a0 = (aAmp + 1.0) - (aAmp - 1.0) * cosW + twoSqrtAAlpha
                a1 = 2.0 * ((aAmp - 1.0) - (aAmp + 1.0) * cosW)
                a2 = (aAmp + 1.0) - (aAmp - 1.0) * cosW - twoSqrtAAlpha
            }

            FilterType.LOW_PASS -> {
                b0 = (1.0 - cosW) * 0.5
                b1 = 1.0 - cosW
                b2 = (1.0 - cosW) * 0.5
                a0 = 1.0 + alpha
                a1 = -2.0 * cosW
                a2 = 1.0 - alpha
            }

            FilterType.HIGH_PASS -> {
                b0 = (1.0 + cosW) * 0.5
                b1 = -(1.0 + cosW)
                b2 = (1.0 + cosW) * 0.5
                a0 = 1.0 + alpha
                a1 = -2.0 * cosW
                a2 = 1.0 - alpha
            }
        }

        if (a0 == 0.0 || !a0.isFinite()) return BiquadCoeffs()
        val invA0 = 1.0 / a0
        val out = BiquadCoeffs(
            b0 = b0 * invA0,
            b1 = b1 * invA0,
            b2 = b2 * invA0,
            a1 = a1 * invA0,
            a2 = a2 * invA0,
            active = true
        )
        return if (out.b0.isFinite() && out.b1.isFinite() && out.b2.isFinite() &&
            out.a1.isFinite() && out.a2.isFinite()
        ) out else BiquadCoeffs()
    }

    fun magnitudeDB(
        frequency: Double,
        sampleRate: Double,
        bands: List<PEQBand>
    ): Double {
        val safeRate = sampleRate.coerceAtLeast(8_000.0)
        val omega = 2.0 * PI * frequency.coerceIn(1.0, safeRate * 0.49) / safeRate
        val cos1 = cos(omega)
        val sin1 = sin(omega)
        val cos2 = cos(2.0 * omega)
        val sin2 = sin(2.0 * omega)

        var totalMagSq = 1.0
        for (band in bands) {
            if (!band.enabled) continue
            val c = computeCoefficients(band, safeRate)
            if (!c.active) continue
            val numRe = c.b0 + c.b1 * cos1 + c.b2 * cos2
            val numIm = -(c.b1 * sin1 + c.b2 * sin2)
            val denRe = 1.0 + c.a1 * cos1 + c.a2 * cos2
            val denIm = -(c.a1 * sin1 + c.a2 * sin2)
            val denSq = denRe * denRe + denIm * denIm
            if (denSq <= 1e-30) continue
            totalMagSq *= (numRe * numRe + numIm * numIm) / denSq
        }

        return 10.0 * log10(totalMagSq.coerceAtLeast(1e-12))
    }

    fun estimatePeakBoostDB(
        bands: List<PEQBand>,
        sampleRate: Double = 48_000.0,
        points: Int = 128
    ): Double {
        if (bands.none { it.enabled && it.gainDB > 0.0 }) return 0.0
        val minFreq = 20.0
        val maxFreq = min(20_000.0, sampleRate.coerceAtLeast(8_000.0) * 0.45)
        val logRatio = ln(maxFreq / minFreq)
        var maxDB = 0.0
        for (i in 0 until points) {
            val t = i.toDouble() / (points - 1).coerceAtLeast(1)
            val freq = minFreq * exp(t * logRatio)
            val db = magnitudeDB(freq, sampleRate, bands)
            if (db > maxDB) maxDB = db
        }
        return maxDB
    }

    fun computeAutoPreampDB(
        bands: List<PEQBand>,
        sampleRate: Double = 48_000.0,
        enabled: Boolean = true
    ): Double {
        if (!enabled) return 0.0
        val peak = estimatePeakBoostDB(bands, sampleRate)
        return if (peak > 0.0) -peak else 0.0
    }

    /**
     * Samples the continuous 64-bit PEQ curve onto logarithmically spaced cutoff bands
     * compatible with Android's `DynamicsProcessing.Eq`.
     */
    fun sampleEqBandsForDynamicsProcessing(
        bands: List<PEQBand>,
        sampleRate: Double = 48_000.0,
        targetBandCount: Int = 32
    ): List<MappedEqBand> {
        val count = targetBandCount.coerceIn(5, 32)
        val minFreq = 31.25
        val maxFreq = min(20_000.0, sampleRate.coerceAtLeast(8_000.0) * 0.45)
        val logRatio = ln(maxFreq / minFreq)

        return List(count) { i ->
            val t = i.toDouble() / (count - 1).coerceAtLeast(1)
            val centerFreq = minFreq * exp(t * logRatio)
            val upperEdge = if (i == count - 1) {
                20_000.0
            } else {
                val tNext = (i + 0.5) / (count - 1).coerceAtLeast(1)
                minFreq * exp(tNext * logRatio)
            }
            val gain = magnitudeDB(centerFreq, sampleRate, bands).coerceIn(-24.0, 24.0)
            MappedEqBand(
                cutoffFrequencyHz = upperEdge.toFloat().coerceAtMost(20_000f),
                gainDB = gain.toFloat()
            )
        }
    }
}
