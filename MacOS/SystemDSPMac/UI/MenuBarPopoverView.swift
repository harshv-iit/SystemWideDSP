import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("SystemDSP", systemImage: "slider.vertical.3")
                    .font(.headline)
                Spacer()
                Text(statusBadgeText)
                    .font(.caption)
                    .foregroundStyle(statusBadgeColor)
            }

            if appState.tapStatus.possibleTCCSilence {
                PermissionsBannerView {
                    appState.recheckTCCPermission()
                }
            }

            Divider()

            Toggle("Bypass Processing", isOn: $appState.isBypassed)
                .toggleStyle(.switch)

            tapStatusDetails

            Divider()

            // Quick Full DSP Preset Picker
            Picker(
                "Preset",
                selection: Binding(
                    get: { appState.activePresetID },
                    set: { newID in
                        if let newID,
                           let preset = appState.presets.first(where: { $0.id == newID }) {
                            appState.applyPreset(preset)
                        }
                    }
                )
            ) {
                ForEach(appState.presets) { preset in
                    Text(preset.name).tag(UUID?.some(preset.id))
                }
            }
            .controlSize(.small)

            // Quick Saved PEQ Preset Picker
            Picker(
                "EQ Preset",
                selection: Binding(
                    get: { appState.activePEQPresetID },
                    set: { newID in
                        if let newID,
                           let preset = appState.peqPresets.first(where: { $0.id == newID }) {
                            appState.applyPEQPreset(preset)
                        }
                    }
                )
            ) {
                Text("Custom").tag(UUID?.none)
                Divider()
                ForEach(appState.peqPresets) { preset in
                    let isDirty = appState.activePEQPresetID == preset.id && appState.isActivePEQPresetModified
                    Text(isDirty ? "\(preset.name) *" : preset.name)
                        .tag(UUID?.some(preset.id))
                }
            }
            .controlSize(.small)

            // Quick Limiting Mode pill
            Picker("", selection: $appState.dspParameters.limitingMode) {
                Text("Preamp").tag(LimitingMode.preampReduction)
                Text("Limiter").tag(LimitingMode.dynamicLimiter)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            // Quick Side Boost slider
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Side Boost")
                        .font(.caption)
                    Spacer()
                    EditableNumericValue(
                        displayText: appState.dspParameters.sideBoostDB < 0.05
                            ? "Bypass"
                            : String(format: "+%.1f dB", appState.dspParameters.sideBoostDB),
                        label: "Side Boost",
                        unitSuffix: "dB",
                        value: $appState.dspParameters.sideBoostDB,
                        range: 0...22,
                        font: .caption.monospacedDigit(),
                        foregroundStyle: .secondary
                    )
                }
                Slider(value: $appState.dspParameters.sideBoostDB, in: 0...22, step: 0.1)
                    .controlSize(.small)
            }

            // Quick Reverb Mix slider
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Plate Reverb")
                        .font(.caption)
                    Spacer()
                    EditableNumericValue(
                        displayText: appState.dspParameters.reverb.enabled
                            ? String(format: "%.2f", appState.dspParameters.reverb.mix.clamped(to: 0...1))
                            : "Off",
                        label: "Reverb Mix",
                        unitSuffix: "0–1",
                        value: $appState.dspParameters.reverb.mix,
                        range: 0...1,
                        font: .caption.monospacedDigit(),
                        foregroundStyle: .secondary
                    )
                }
                HStack(spacing: 8) {
                    Toggle("", isOn: $appState.dspParameters.reverb.enabled)
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                    Slider(value: $appState.dspParameters.reverb.mix, in: 0...1)
                        .controlSize(.small)
                        .disabled(!appState.dspParameters.reverb.enabled)
                }
            }

            Divider()

            HStack {
                Button("Open Studio…") {
                    openWindow(id: "studio")
                    NSApp.activate(ignoringOtherApps: true)
                }

                Spacer()

                Button("Quit") {
                    appState.shutdown()
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 296)
    }

    private var statusBadgeText: String {
        switch appState.tapStatus.state {
        case .stopped:
            return appState.isBypassed ? "Bypassed" : "Starting…"
        case .running:
            return appState.tapStatus.possibleTCCSilence ? "Silent" : "Active"
        case .failed:
            return "Error"
        }
    }

    private var statusBadgeColor: Color {
        switch appState.tapStatus.state {
        case .stopped:
            return .secondary
        case .running:
            return appState.tapStatus.possibleTCCSilence ? .orange : .green
        case .failed:
            return .red
        }
    }

    @ViewBuilder
    private var tapStatusDetails: some View {
        switch appState.tapStatus.state {
        case .stopped:
            Text("Tap inactive — dry system audio bypasses SystemDSP.")
                .font(.caption2)
                .foregroundStyle(.secondary)

        case .running:
            VStack(alignment: .leading, spacing: 2) {
                Text(appState.tapStatus.outputDeviceName)
                    .font(.caption)
                    .lineLimit(1)
                let rateText = appState.tapStatus.sampleRate > 0
                    ? String(format: "%.1f kHz", appState.tapStatus.sampleRate / 1000.0)
                    : "—"
                let layoutText = appState.tapStatus.isInterleaved ? "Interleaved" : "Non-interleaved"
                let driftText = appState.tapStatus.driftCompensationEnabled ? "Drift On" : "Drift Off"
                Text("\(rateText) • \(appState.tapStatus.channelCount) ch • \(layoutText) • \(driftText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

        case .failed(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
