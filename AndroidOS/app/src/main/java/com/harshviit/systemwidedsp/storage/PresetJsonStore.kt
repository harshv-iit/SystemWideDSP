package com.harshviit.systemwidedsp.storage

import com.harshviit.systemwidedsp.dsp.BuiltInPresets
import com.harshviit.systemwidedsp.dsp.DSPPreset
import com.harshviit.systemwidedsp.dsp.DeviceProfile
import com.harshviit.systemwidedsp.dsp.FilterType
import com.harshviit.systemwidedsp.dsp.LimitingMode
import com.harshviit.systemwidedsp.dsp.PEQBand
import java.util.Locale

data class AppBackupPayload(
    val schemaVersion: Int = 1,
    val presets: List<DSPPreset> = emptyList(),
    val deviceProfiles: List<DeviceProfile> = emptyList(),
    val excludedPackages: List<String> = emptyList()
)

/**
 * Pure-Kotlin JSON serializer/deserializer (zero external dependencies) so backup/restore
 * works identically on Android and in JVM unit tests.
 */
object PresetJsonStore {

    fun encode(payload: AppBackupPayload): String = buildString {
        appendLine("{")
        appendLine("""  "schemaVersion": ${payload.schemaVersion},""")
        append("""  "presets": [""")
        if (payload.presets.isNotEmpty()) {
            appendLine()
            payload.presets.forEachIndexed { i, p ->
                append(encodePreset(p, indent = "    "))
                if (i < payload.presets.lastIndex) append(",")
                appendLine()
            }
            append("  ")
        }
        appendLine("],")
        append("""  "deviceProfiles": [""")
        if (payload.deviceProfiles.isNotEmpty()) {
            appendLine()
            payload.deviceProfiles.forEachIndexed { i, d ->
                append(
                    """    { "deviceKey": "${esc(d.deviceKey)}", "deviceName": "${esc(d.deviceName)}", "transportLabel": "${esc(d.transportLabel)}", "boundPresetId": ${if (d.boundPresetId != null) "\"${esc(d.boundPresetId)}\"" else "null"} }"""
                )
                if (i < payload.deviceProfiles.lastIndex) append(",")
                appendLine()
            }
            append("  ")
        }
        appendLine("],")
        append("""  "excludedPackages": [""")
        append(payload.excludedPackages.joinToString(", ") { "\"${esc(it)}\"" })
        appendLine("]")
        append("}")
    }

    private fun encodePreset(p: DSPPreset, indent: String): String = buildString {
        appendLine("$indent{")
        appendLine("""$indent  "id": "${esc(p.id)}",""")
        appendLine("""$indent  "name": "${esc(p.name)}",""")
        appendLine("""$indent  "isBuiltIn": ${p.isBuiltIn},""")
        appendLine("""$indent  "peqEnabled": ${p.peqEnabled},""")
        appendLine(String.format(Locale.US, """$indent  "manualPreampDB": %.3f,""", p.manualPreampDB))
        appendLine("""$indent  "autoPreampEnabled": ${p.autoPreampEnabled},""")
        appendLine("""$indent  "limitingMode": "${p.limitingMode.name}",""")
        appendLine(String.format(Locale.US, """$indent  "limiterThresholdDB": %.3f,""", p.limiterThresholdDB))
        appendLine(String.format(Locale.US, """$indent  "limiterCeilingDB": %.3f,""", p.limiterCeilingDB))
        append("""$indent  "bands": [""")
        if (p.bands.isNotEmpty()) {
            appendLine()
            p.bands.forEachIndexed { i, b ->
                append(
                    String.format(
                        Locale.US,
                        """$indent    { "id": %d, "enabled": %s, "type": "%s", "frequency": %.3f, "gainDB": %.3f, "q": %.3f }""",
                        b.id, b.enabled, b.type.code, b.frequency, b.gainDB, b.q
                    )
                )
                if (i < p.bands.lastIndex) append(",")
                appendLine()
            }
            append("$indent  ")
        }
        appendLine("]")
        append("$indent}")
    }

    fun decode(json: String): AppBackupPayload {
        val parser = MiniJsonParser(json)
        val root = parser.parseObject()
        val schemaVersion = (root["schemaVersion"] as? Number)?.toInt() ?: 1

        val presetsRaw = root["presets"] as? List<*> ?: emptyList<Any>()
        val presets = presetsRaw.mapNotNull { item ->
            val obj = item as? Map<*, *> ?: return@mapNotNull null
            decodePreset(obj)
        }

        val devicesRaw = root["deviceProfiles"] as? List<*> ?: emptyList<Any>()
        val devices = devicesRaw.mapNotNull { item ->
            val obj = item as? Map<*, *> ?: return@mapNotNull null
            val key = obj["deviceKey"] as? String ?: return@mapNotNull null
            DeviceProfile(
                deviceKey = key,
                deviceName = obj["deviceName"] as? String ?: key,
                transportLabel = obj["transportLabel"] as? String ?: "Audio Output",
                boundPresetId = obj["boundPresetId"] as? String
            )
        }

        val excludedRaw = root["excludedPackages"] as? List<*> ?: emptyList<Any>()
        val excluded = excludedRaw.mapNotNull { it as? String }

        return AppBackupPayload(
            schemaVersion = schemaVersion,
            presets = presets,
            deviceProfiles = devices,
            excludedPackages = excluded
        )
    }

    private fun decodePreset(obj: Map<*, *>): DSPPreset {
        val bandsRaw = obj["bands"] as? List<*> ?: emptyList<Any>()
        val bands = bandsRaw.mapIndexedNotNull { idx, bItem ->
            val b = bItem as? Map<*, *> ?: return@mapIndexedNotNull null
            PEQBand(
                id = (b["id"] as? Number)?.toInt() ?: (idx + 1),
                enabled = b["enabled"] as? Boolean ?: true,
                type = FilterType.fromCode(b["type"] as? String ?: "PK"),
                frequency = (b["frequency"] as? Number)?.toDouble()?.coerceIn(20.0, 20_000.0) ?: 1000.0,
                gainDB = (b["gainDB"] as? Number)?.toDouble()?.coerceIn(-24.0, 24.0) ?: 0.0,
                q = (b["q"] as? Number)?.toDouble()?.coerceIn(0.1, 12.0) ?: 1.41
            )
        }.ifEmpty { BuiltInPresets.defaultFlatBands() }

        val modeName = obj["limitingMode"] as? String ?: LimitingMode.PREAMP_REDUCTION.name
        val mode = runCatching { LimitingMode.valueOf(modeName) }.getOrDefault(LimitingMode.PREAMP_REDUCTION)

        return DSPPreset(
            id = obj["id"] as? String ?: "custom-${System.nanoTime()}",
            name = obj["name"] as? String ?: "Untitled Preset",
            isBuiltIn = obj["isBuiltIn"] as? Boolean ?: false,
            peqEnabled = obj["peqEnabled"] as? Boolean ?: true,
            bands = bands,
            manualPreampDB = (obj["manualPreampDB"] as? Number)?.toDouble() ?: 0.0,
            autoPreampEnabled = obj["autoPreampEnabled"] as? Boolean ?: true,
            limitingMode = mode,
            limiterThresholdDB = (obj["limiterThresholdDB"] as? Number)?.toDouble() ?: -6.0,
            limiterCeilingDB = (obj["limiterCeilingDB"] as? Number)?.toDouble() ?: -0.3
        )
    }

    private fun esc(value: String): String = buildString {
        value.forEach { ch ->
            when (ch) {
                '\\' -> append("\\\\")
                '"' -> append("\\\"")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                else -> append(ch)
            }
        }
    }

    private class MiniJsonParser(private val src: String) {
        private var pos = 0

        fun parseObject(): Map<String, Any?> {
            skipWs()
            expect('{')
            val map = linkedMapOf<String, Any?>()
            skipWs()
            if (peek() == '}') {
                pos++
                return map
            }
            while (pos < src.length) {
                skipWs()
                val key = parseString()
                skipWs()
                expect(':')
                skipWs()
                map[key] = parseValue()
                skipWs()
                when (peek()) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return map
                    }
                    else -> throw IllegalArgumentException("Expected ',' or '}' at position $pos")
                }
            }
            throw IllegalArgumentException("Unterminated JSON object")
        }

        private fun parseArray(): List<Any?> {
            expect('[')
            val list = mutableListOf<Any?>()
            skipWs()
            if (peek() == ']') {
                pos++
                return list
            }
            while (pos < src.length) {
                skipWs()
                list.add(parseValue())
                skipWs()
                when (peek()) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return list
                    }
                    else -> throw IllegalArgumentException("Expected ',' or ']' at position $pos")
                }
            }
            throw IllegalArgumentException("Unterminated JSON array")
        }

        private fun parseValue(): Any? = when (val c = peek()) {
            '{' -> parseObject()
            '[' -> parseArray()
            '"' -> parseString()
            't' -> { expectLiteral("true"); true }
            'f' -> { expectLiteral("false"); false }
            'n' -> { expectLiteral("null"); null }
            '-', in '0'..'9' -> parseNumber()
            else -> throw IllegalArgumentException("Unexpected char '$c' at position $pos")
        }

        private fun parseString(): String {
            expect('"')
            val sb = StringBuilder()
            while (pos < src.length) {
                val ch = src[pos++]
                when (ch) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (pos >= src.length) throw IllegalArgumentException("Bad escape")
                        when (val e = src[pos++]) {
                            '"', '\\', '/' -> sb.append(e)
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            else -> sb.append(e)
                        }
                    }
                    else -> sb.append(ch)
                }
            }
            throw IllegalArgumentException("Unterminated string")
        }

        private fun parseNumber(): Number {
            val start = pos
            if (peek() == '-') pos++
            while (pos < src.length && (src[pos].isDigit() || src[pos] == '.' || src[pos] == 'e' || src[pos] == 'E' || src[pos] == '+' || src[pos] == '-')) {
                if ((src[pos] == '+' || src[pos] == '-') && src[pos - 1] != 'e' && src[pos - 1] != 'E') break
                pos++
            }
            val raw = src.substring(start, pos)
            return if (raw.contains('.') || raw.contains('e', true)) raw.toDouble() else raw.toLong()
        }

        private fun expectLiteral(literal: String) {
            if (!src.startsWith(literal, pos)) {
                throw IllegalArgumentException("Expected '$literal' at position $pos")
            }
            pos += literal.length
        }

        private fun expect(expected: Char) {
            if (pos >= src.length || src[pos] != expected) {
                throw IllegalArgumentException("Expected '$expected' at position $pos")
            }
            pos++
        }

        private fun peek(): Char = if (pos < src.length) src[pos] else '\u0000'

        private fun skipWs() {
            while (pos < src.length && src[pos].isWhitespace()) pos++
        }
    }
}
