import SwiftUI

struct SpatialReverbView: View {
    @Bindable var appState: AppState
    @State private var newReverbPresetName: String = ""

    private let minFilterHz: Double = 500.0
    private let maxFilterHz: Double = 20_000.0
    private let maxFade: Double = 0.95
    private let maxPreDelayMs: Double = 150.0
    private let minSize: Double = 0.25
    private let maxSize: Double = 2.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    stereoWidthSection
                    crossfeedSection
                    reverbSection
                }
                .tutorialTarget(.spatialControls)
                reverbPresetsSection
            }
            .padding(16)
        }
    }

    private var stereoWidthSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("M/S Side Booster", systemImage: "arrow.left.and.right")
                        .font(.headline)
                    Spacer()
                    Button("Reset") {
                        appState.dspParameters.sideBoostDB = 0.0
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 12) {
                    Text("Side Boost")
                        .font(.callout)
                        .frame(width: 112, alignment: .leading)
                    Slider(value: $appState.dspParameters.sideBoostDB, in: 0...22, step: 0.1)
                    EditableNumericValue(
                        displayText: appState.dspParameters.sideBoostDB < 0.05
                            ? "Bypass"
                            : String(format: "+%.1f dB", appState.dspParameters.sideBoostDB),
                        label: "Side Boost",
                        unitSuffix: "dB",
                        value: $appState.dspParameters.sideBoostDB,
                        range: 0...22,
                        font: .callout.monospacedDigit(),
                        width: 72
                    )
                }

                if appState.dspParameters.sideBoostDB > 0.05 {
                    let breakdown = appState.autoPreampBreakdown
                    if appState.dspParameters.autoPreampEnabled && appState.dspParameters.limitingMode == .preampReduction {
                        Text(
                            String(
                                format: "Auto-Preamp active: applying −%.1f dB for Side Boost (total −%.1f dB with PEQ).",
                                breakdown.sideCutDB,
                                breakdown.totalCutDB
                            )
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    } else if appState.dspParameters.sideBoostDB > 12.0 {
                        Text("High Side boost (> +12 dB) adds significant peak headroom—enable Auto-Preamp or Dynamic Limiter.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(6)
        }
    }

    private var crossfeedSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Headphone Crossfeed (BS2B)", systemImage: "headphones")
                        .font(.headline)
                    Spacer()
                    Button("Default") {
                        appState.dspParameters.crossfeed.cutoffHz = 700
                        appState.dspParameters.crossfeed.feedDB = 4.5
                    }
                    .controlSize(.small)
                    Button("C. Moy") {
                        appState.dspParameters.crossfeed.cutoffHz = 700
                        appState.dspParameters.crossfeed.feedDB = 6.0
                    }
                    .controlSize(.small)
                    Button("J. Meier") {
                        appState.dspParameters.crossfeed.cutoffHz = 650
                        appState.dspParameters.crossfeed.feedDB = 9.5
                    }
                    .controlSize(.small)
                    Toggle("Enable", isOn: $appState.dspParameters.crossfeed.enabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Text("Cutoff")
                            .font(.callout)
                            .frame(width: 112, alignment: .leading)
                        Slider(value: $appState.dspParameters.crossfeed.cutoffHz, in: 300...1200, step: 10)
                        EditableNumericValue(
                            displayText: String(format: "%.0f Hz", appState.dspParameters.crossfeed.cutoffHz),
                            label: "Crossfeed Cutoff",
                            unitSuffix: "Hz",
                            value: $appState.dspParameters.crossfeed.cutoffHz,
                            range: 300...1200,
                            font: .callout.monospacedDigit(),
                            width: 72
                        )
                    }

                    HStack(spacing: 12) {
                        Text("Feed Level")
                            .font(.callout)
                            .frame(width: 112, alignment: .leading)
                        Slider(value: $appState.dspParameters.crossfeed.feedDB, in: 1.0...15.0, step: 0.1)
                        EditableNumericValue(
                            displayText: String(format: "%.1f dB", appState.dspParameters.crossfeed.feedDB),
                            label: "Crossfeed Feed",
                            unitSuffix: "dB",
                            value: $appState.dspParameters.crossfeed.feedDB,
                            range: 1.0...15.0,
                            font: .callout.monospacedDigit(),
                            width: 72
                        )
                    }
                }
                .disabled(!appState.dspParameters.crossfeed.enabled)
                .opacity(appState.dspParameters.crossfeed.enabled ? 1.0 : 0.55)
            }
            .padding(6)
        }
    }

    private var reverbSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("64-Bit Dattorro Plate Reverb", systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                    Spacer()
                    Button("Reset") {
                        appState.dspParameters.reverb = ReverbParameters(enabled: appState.dspParameters.reverb.enabled)
                        appState.activeReverbPresetID = nil
                    }
                    .controlSize(.small)
                    Toggle("Enable", isOn: $appState.dspParameters.reverb.enabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 12) {
                    normalizedSlider(
                        title: "Damp",
                        value: $appState.dspParameters.reverb.damp
                    )

                    normalizedSlider(
                        title: "Filter",
                        value: filterNormalizedBinding
                    )

                    normalizedSlider(
                        title: "Fade",
                        value: fadeNormalizedBinding
                    )

                    normalizedSlider(
                        title: "Pre-Delay",
                        value: preDelayNormalizedBinding
                    )

                    normalizedSlider(
                        title: "Pre-Delay Mix",
                        value: $appState.dspParameters.reverb.preDelayMix
                    )

                    normalizedSlider(
                        title: "Size",
                        value: sizeNormalizedBinding
                    )

                    normalizedSlider(
                        title: "Mix",
                        value: $appState.dspParameters.reverb.mix
                    )
                }
                .disabled(!appState.dspParameters.reverb.enabled)
                .opacity(appState.dspParameters.reverb.enabled ? 1.0 : 0.55)
            }
            .padding(6)
        }
    }

    private var reverbPresetsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label("Reverb Presets", systemImage: "bookmark")
                    .font(.headline)

                HStack {
                    TextField("Save current reverb as… (e.g. Concrete Lounge)", text: $newReverbPresetName)
                    Button("Save") {
                        let trimmed = newReverbPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        appState.saveCurrentReverbPreset(name: trimmed)
                        newReverbPresetName = ""
                    }
                    .disabled(newReverbPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Divider()

                VStack(spacing: 4) {
                    ForEach(appState.reverbPresets) { preset in
                        HStack {
                            Button {
                                appState.applyReverbPreset(preset)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(
                                        systemName: appState.activeReverbPresetID == preset.id
                                            ? "checkmark.circle.fill"
                                            : "circle"
                                    )
                                    .foregroundStyle(
                                        appState.activeReverbPresetID == preset.id
                                            ? Color.accentColor
                                            : Color.secondary
                                    )
                                    Text(preset.name)
                                    if preset.isBuiltIn {
                                        Text("Built-in")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(
                                        String(
                                            format: "Size %.2f • Mix %.2f • Fade %.2f",
                                            normalizedSize(preset.parameters.size),
                                            preset.parameters.mix.clamped(to: 0...1),
                                            (preset.parameters.fade / maxFade).clamped(to: 0...1)
                                        )
                                    )
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if !preset.isBuiltIn {
                                Button(role: .destructive) {
                                    appState.deleteReverbPreset(preset)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .padding(6)
        }
    }

    // MARK: - 0.00 ... 1.00 Bindings

    private var filterNormalizedBinding: Binding<Double> {
        Binding(
            get: {
                let hz = appState.dspParameters.reverb.filterHz.clamped(to: minFilterHz...maxFilterHz)
                return log(hz / minFilterHz) / log(maxFilterHz / minFilterHz)
            },
            set: { t in
                appState.dspParameters.reverb.filterHz = minFilterHz * pow(maxFilterHz / minFilterHz, t.clamped(to: 0...1))
            }
        )
    }

    private var fadeNormalizedBinding: Binding<Double> {
        Binding(
            get: {
                (appState.dspParameters.reverb.fade / maxFade).clamped(to: 0...1)
            },
            set: { t in
                appState.dspParameters.reverb.fade = t.clamped(to: 0...1) * maxFade
            }
        )
    }

    private var preDelayNormalizedBinding: Binding<Double> {
        Binding(
            get: {
                (appState.dspParameters.reverb.preDelayMs / maxPreDelayMs).clamped(to: 0...1)
            },
            set: { t in
                appState.dspParameters.reverb.preDelayMs = t.clamped(to: 0...1) * maxPreDelayMs
            }
        )
    }

    private var sizeNormalizedBinding: Binding<Double> {
        Binding(
            get: {
                normalizedSize(appState.dspParameters.reverb.size)
            },
            set: { t in
                appState.dspParameters.reverb.size = minSize + t.clamped(to: 0...1) * (maxSize - minSize)
            }
        )
    }

    private func normalizedSize(_ size: Double) -> Double {
        ((size - minSize) / (maxSize - minSize)).clamped(to: 0...1)
    }

    private func normalizedSlider(title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.callout)
                .frame(width: 112, alignment: .leading)
            Slider(value: value, in: 0...1, step: 0.01)
            EditableNumericValue(
                displayText: String(format: "%.2f", value.wrappedValue.clamped(to: 0...1)),
                label: title,
                unitSuffix: "0–1",
                value: value,
                range: 0...1,
                font: .callout.monospacedDigit(),
                width: 56
            )
        }
    }
}
