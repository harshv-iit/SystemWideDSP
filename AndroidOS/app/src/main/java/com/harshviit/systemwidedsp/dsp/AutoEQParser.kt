package com.harshviit.systemwidedsp.dsp

import java.util.Locale

data class AutoEQParseResult(
    val preampDB: Double,
    val bands: List<PEQBand>,
    val warnings: List<String> = emptyList()
)

/**
 * Parses and exports EqualizerAPO / AutoEQ `.txt` profiles, interoperable with the macOS app.
 */
object AutoEQParser {
    private val preampRegex = Regex(
        pattern = """^Preamp:\s*([+-]?\d+(?:\.\d+)?)\s*dB""",
        option = RegexOption.IGNORE_CASE
    )
    private val filterRegex = Regex(
        pattern = """^Filter\s+\d+:\s*(ON|OFF)\s+([A-Za-z_]+)\s+Fc\s+(\d+(?:\.\d+)?)\s*Hz(?:\s+Gain\s+([+-]?\d+(?:\.\d+)?)\s*dB)?(?:\s+Q\s+(\d+(?:\.\d+)?))?""",
        option = RegexOption.IGNORE_CASE
    )

    fun parse(text: String): AutoEQParseResult {
        var preamp = 0.0
        val bands = mutableListOf<PEQBand>()
        val warnings = mutableListOf<String>()

        text.lineSequence().forEachIndexed { idx, rawLine ->
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("#")) return@forEachIndexed

            preampRegex.find(line)?.let { match ->
                preamp = match.groupValues[1].toDoubleOrNull()?.coerceIn(-24.0, 24.0) ?: 0.0
                return@forEachIndexed
            }

            val filterMatch = filterRegex.find(line)
            if (filterMatch != null) {
                if (bands.size >= BuiltInPresets.MAX_BANDS) {
                    warnings.add("Line ${idx + 1}: skipped (max ${BuiltInPresets.MAX_BANDS} bands).")
                    return@forEachIndexed
                }
                val enabled = filterMatch.groupValues[1].equals("ON", ignoreCase = true)
                val type = FilterType.fromCode(filterMatch.groupValues[2])
                val freq = filterMatch.groupValues[3].toDoubleOrNull()?.coerceIn(20.0, 20_000.0) ?: 1000.0
                val gain = filterMatch.groupValues[4].toDoubleOrNull()?.coerceIn(-24.0, 24.0) ?: 0.0
                val q = filterMatch.groupValues[5].toDoubleOrNull()?.coerceIn(0.1, 12.0) ?: 1.41
                bands.add(
                    PEQBand(
                        id = bands.size + 1,
                        enabled = enabled,
                        type = type,
                        frequency = freq,
                        gainDB = gain,
                        q = q
                    )
                )
            } else {
                warnings.add("Line ${idx + 1}: unrecognized format.")
            }
        }

        return AutoEQParseResult(
            preampDB = preamp,
            bands = bands,
            warnings = warnings
        )
    }

    fun export(preampDB: Double, bands: List<PEQBand>): String = buildString {
        appendLine(String.format(Locale.US, "Preamp: %.1f dB", preampDB))
        bands.forEachIndexed { index, band ->
            val state = if (band.enabled) "ON" else "OFF"
            val freqStr = if (band.frequency >= 1000.0) {
                String.format(Locale.US, "%.0f", band.frequency)
            } else {
                String.format(Locale.US, "%.1f", band.frequency)
            }
            appendLine(
                String.format(
                    Locale.US,
                    "Filter %d: %s %s Fc %s Hz Gain %.1f dB Q %.2f",
                    index + 1,
                    state,
                    band.type.code,
                    freqStr,
                    band.gainDB,
                    band.q
                )
            )
        }
    }.trimEnd()
}
