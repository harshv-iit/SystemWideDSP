import Foundation

struct AutoEQProfile: Equatable, Sendable {
    var preampDB: Double?
    var bands: [PEQBand]
}

/// Parses standard AutoEQ / Equalizer APO `ParametricEQ.txt` files into `PEQBand` slots.
enum AutoEQParser {
    static func parse(_ text: String, maxBands: Int = DSPChainParameters.maxBandCount) -> AutoEQProfile {
        var preampDB: Double?
        var parsedBands: [PEQBand] = []

        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") {
                continue
            }

            // Preamp: -6.4 dB
            if line.lowercased().hasPrefix("preamp:") {
                if let value = extractFirstNumber(after: ":", in: line) {
                    preampDB = value.clamped(to: -30.0...12.0)
                }
                continue
            }

            // Filter 1: ON PK Fc 105 Hz Gain 2.5 dB Q 0.70
            guard line.lowercased().hasPrefix("filter"),
                  parsedBands.count < maxBands else {
                continue
            }

            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard let onIndex = tokens.firstIndex(where: { $0.uppercased() == "ON" || $0.uppercased() == "OFF" }) else {
                continue
            }

            let isEnabled = tokens[onIndex].uppercased() == "ON"
            guard onIndex + 1 < tokens.count else { continue }

            let typeToken = tokens[onIndex + 1].uppercased()
            let filterType: FilterType
            switch typeToken {
            case "PK", "PEQ", "PEAKING":
                filterType = .peaking
            case "LSC", "LS", "LOWSHELF":
                filterType = .lowShelf
            case "HSC", "HS", "HIGHSHELF":
                filterType = .highShelf
            case "LP", "LPQ", "LOWPASS":
                filterType = .lowPass
            case "HP", "HPQ", "HIGHPASS":
                filterType = .highPass
            default:
                continue
            }

            let freq = extractValue(forKey: "FC", in: tokens) ?? 1000.0
            let gain = extractValue(forKey: "GAIN", in: tokens) ?? 0.0
            let q = extractValue(forKey: "Q", in: tokens) ?? 0.707

            parsedBands.append(
                PEQBand(
                    id: parsedBands.count,
                    enabled: isEnabled,
                    type: filterType,
                    frequency: freq,
                    gainDB: gain,
                    q: q
                )
            )
        }

        // Pad remaining slots up to maxBands so UI/engine always has a fixed 32-band array.
        if parsedBands.count < maxBands {
            let defaults = PEQBand.makeDefaultBands(count: maxBands)
            for idx in parsedBands.count..<maxBands {
                var band = defaults[idx]
                band.id = idx
                parsedBands.append(band)
            }
        }

        return AutoEQProfile(preampDB: preampDB, bands: parsedBands)
    }

    /// Formats PEQ bands into standard Equalizer APO / AutoEQ plaintext format.
    static func format(bands: [PEQBand], preampDB: Double) -> String {
        var lines: [String] = []
        lines.append(String(format: "Preamp: %.1f dB", preampDB))

        let enabledBands = bands.filter { $0.enabled }
        let listToExport = enabledBands.isEmpty ? bands.prefix(10).map { $0 } : enabledBands

        for (index, band) in listToExport.enumerated() {
            let state = band.enabled ? "ON" : "OFF"
            let freqStr: String
            if band.frequency >= 100 {
                freqStr = String(format: "%.0f", band.frequency)
            } else {
                freqStr = String(format: "%.1f", band.frequency)
            }
            lines.append(
                String(
                    format: "Filter %d: %@ %@ Fc %@ Hz Gain %.1f dB Q %.2f",
                    index + 1,
                    state,
                    band.type.rawValue,
                    freqStr,
                    band.gainDB,
                    band.q
                )
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func extractFirstNumber(after delimiter: Character, in line: String) -> Double? {
        guard let idx = line.firstIndex(of: delimiter) else { return nil }
        let suffix = line[line.index(after: idx)...]
        let tokens = suffix.split(whereSeparator: { $0.isWhitespace })
        for token in tokens {
            let cleaned = String(token).replacingOccurrences(of: ",", with: ".")
            if let num = Double(cleaned) {
                return num
            }
        }
        return nil
    }

    private static func extractValue(forKey key: String, in tokens: [String]) -> Double? {
        guard let idx = tokens.firstIndex(where: { $0.uppercased() == key }),
              idx + 1 < tokens.count else {
            return nil
        }
        let cleaned = tokens[idx + 1].replacingOccurrences(of: ",", with: ".")
        return Double(cleaned)
    }
}
