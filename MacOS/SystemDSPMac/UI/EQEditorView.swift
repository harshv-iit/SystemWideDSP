import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EQEditorView: View {
    @Bindable var appState: AppState
    @State private var selectedBandIndex: Int = 0
    @State private var showOnlyEnabledBands: Bool = false
    @State private var showSavePresetPopover: Bool = false
    @State private var newPresetName: String = ""

    private let minFreq: Double = 20.0
    private let maxFreq: Double = 24_000.0
    private let minDB: Double = -24.0
    private let maxDB: Double = 24.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerControls
                .tutorialTarget(.peqHeader)
            frequencyResponsePlot
                .tutorialTarget(.peqPlot)
            selectedBandInspector
            preampAndLimiterBar
                .tutorialTarget(.peqHeadroom)
            bandTable
        }
        .padding(16)
    }

    // MARK: - Header (with PEQ Preset Dropdown, Save & Delete)

    private var headerControls: some View {
        let activeUserPreset = appState.peqPresets.first { $0.id == appState.activePEQPresetID && !$0.isBuiltIn }
        let isModified = appState.isActivePEQPresetModified

        return HStack(spacing: 8) {
            Toggle("PEQ", isOn: $appState.dspParameters.peqEnabled)
                .toggleStyle(.switch)
                .fixedSize()

            ZStack(alignment: .topTrailing) {
                Picker(
                    "",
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
                        Text(preset.name).tag(UUID?.some(preset.id))
                    }
                }
                .labelsHidden()
                .frame(width: 136)
                .controlSize(.small)

                if isModified {
                    Text("*")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                        .offset(x: -10, y: -11)
                        .help("Modified from saved preset")
                }
            }

            Button("Save…") {
                newPresetName = ""
                showSavePresetPopover = true
            }
            .controlSize(.small)
            .fixedSize()
            .popover(isPresented: $showSavePresetPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Save EQ Preset")
                        .font(.headline)
                    TextField("Preset name (e.g. Moondrop LAN)", text: $newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit {
                            savePEQPreset()
                        }
                    HStack {
                        Spacer()
                        Button("Cancel") {
                            showSavePresetPopover = false
                        }
                        Button("Save") {
                            savePEQPreset()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(12)
            }

            if let presetToDelete = activeUserPreset {
                Button {
                    appState.deletePEQPreset(presetToDelete)
                } label: {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("Delete selected EQ preset")
            }

            Spacer(minLength: 6)

            Toggle(isOn: $appState.isPEQLocked) {
                Label(
                    appState.isPEQLocked ? "Locked" : "Lock",
                    systemImage: appState.isPEQLocked ? "lock.fill" : "lock.open"
                )
                .font(.callout)
            }
            .toggleStyle(.button)
            .tint(appState.isPEQLocked ? .orange : .secondary)
            .controlSize(.small)
            .fixedSize()
            .help("Lock all bands to prevent accidental edits on the graph or sliders")

            Toggle("Active only", isOn: $showOnlyEnabledBands)
                .toggleStyle(.checkbox)
                .font(.callout)
                .fixedSize()

            Button {
                appState.undoPEQ()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .controlSize(.small)
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!appState.canUndoPEQ || appState.isPEQLocked)
            .help("Undo PEQ change (⌘Z)")

            Button {
                appState.redoPEQ()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .controlSize(.small)
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!appState.canRedoPEQ || appState.isPEQLocked)
            .help("Redo PEQ change (⇧⌘Z)")

            Button("Import…") {
                importAutoEQFile()
            }
            .controlSize(.small)
            .fixedSize()
            .help("Import AutoEQ .txt file")

            Button("Export…") {
                exportAutoEQFile()
            }
            .controlSize(.small)
            .fixedSize()
            .help("Export current PEQ curve as AutoEQ .txt")

            Button("Flatten") {
                appState.commitPEQUndoCheckpoint()
                appState.activePEQPresetID = nil
                appState.dspParameters.bands = PEQBand.makeDefaultBands()
                appState.dspParameters.preampDB = 0
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(appState.isPEQLocked)
        }
    }

    private func savePEQPreset() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.saveCurrentPEQPreset(name: trimmed)
        newPresetName = ""
        showSavePresetPopover = false
    }

    // MARK: - Interactive Frequency Response Plot (static grid + lightweight curve Canvas)

    private var frequencyResponsePlot: some View {
        let bandsSnapshot = appState.dspParameters.bands
        let peqEnabledSnapshot = appState.dspParameters.peqEnabled
        let sampleRateSnapshot = max(44_100.0, appState.tapStatus.sampleRate)
        let selectedSnapshot = selectedBandIndex

        return GeometryReader { geo in
            let size = geo.size
            let plotInsets = EdgeInsets(top: 10, leading: 38, bottom: 22, trailing: 10)
            let plotWidth = max(1, size.width - plotInsets.leading - plotInsets.trailing)
            let plotHeight = max(1, size.height - plotInsets.top - plotInsets.bottom)
            let plotRect = CGRect(x: plotInsets.leading, y: plotInsets.top, width: plotWidth, height: plotHeight)

            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .controlBackgroundColor))

                // Static grid lines & axis labels kept separate from curve redraws
                // to avoid CoreText churn and transient RAM spikes during dragging.
                EQPlotGridView(
                    plotRect: plotRect,
                    minFreq: minFreq,
                    maxFreq: maxFreq,
                    minDB: minDB,
                    maxDB: maxDB
                )
                .allowsHitTesting(false)

                Canvas { context, _ in
                    drawResponseCurve(
                        in: &context,
                        plotRect: plotRect,
                        bands: bandsSnapshot,
                        peqEnabled: peqEnabledSnapshot,
                        sampleRate: sampleRateSnapshot
                    )
                    drawBandNodes(
                        in: &context,
                        plotRect: plotRect,
                        bands: bandsSnapshot,
                        selectedIndex: selectedSnapshot
                    )
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let localPoint = CGPoint(
                                x: value.location.x - plotInsets.leading,
                                y: value.location.y - plotInsets.top
                            )
                            handleCanvasDrag(
                                location: localPoint,
                                plotSize: CGSize(width: plotWidth, height: plotHeight)
                            )
                        }
                )
            }
            .overlay(alignment: .topTrailing) {
                if appState.isPEQLocked {
                    Label("Locked", systemImage: "lock.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        appState.isPEQLocked ? Color.orange.opacity(0.45) : Color.secondary.opacity(0.24),
                        lineWidth: 1
                    )
            )
        }
        .frame(height: 220)
    }

    private func drawResponseCurve(
        in context: inout GraphicsContext,
        plotRect: CGRect,
        bands: [PEQBand],
        peqEnabled: Bool,
        sampleRate: Double
    ) {
        let steps = 192
        var strokePath = Path()
        var fillPath = Path()
        let zeroY = plotRect.minY + yForDB(0, height: plotRect.height)

        for i in 0..<steps {
            let t = Double(i) / Double(steps - 1)
            let freq = minFreq * pow(maxFreq / minFreq, t)
            let db = peqEnabled
                ? ParametricEQKernel.magnitudeDB(at: freq, sampleRate: sampleRate, bands: bands)
                : 0.0
            let clampedDB = db.clamped(to: minDB...maxDB)
            let pt = CGPoint(
                x: plotRect.minX + CGFloat(t) * plotRect.width,
                y: plotRect.minY + yForDB(clampedDB, height: plotRect.height)
            )
            if i == 0 {
                strokePath.move(to: pt)
                fillPath.move(to: CGPoint(x: pt.x, y: zeroY))
                fillPath.addLine(to: pt)
            } else {
                strokePath.addLine(to: pt)
                fillPath.addLine(to: pt)
            }
        }
        fillPath.addLine(to: CGPoint(x: plotRect.maxX, y: zeroY))
        fillPath.closeSubpath()

        let curveColor: Color = peqEnabled ? .accentColor : .secondary
        context.fill(fillPath, with: .color(curveColor.opacity(0.16)))
        context.stroke(
            strokePath,
            with: .color(curveColor),
            style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawBandNodes(
        in context: inout GraphicsContext,
        plotRect: CGRect,
        bands: [PEQBand],
        selectedIndex: Int
    ) {
        for band in bands where band.enabled {
            let x = plotRect.minX + xForFrequency(band.frequency, width: plotRect.width)
            let y = plotRect.minY + yForDB(band.gainDB, height: plotRect.height)
            let isSelected = band.id == selectedIndex
            let radius: CGFloat = isSelected ? 7.5 : 5.5
            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)

            context.fill(Path(ellipseIn: rect), with: .color(isSelected ? .accentColor : .primary.opacity(0.9)))
            context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.95)), lineWidth: 1.4)
        }
    }

    private func handleCanvasDrag(location: CGPoint, plotSize: CGSize) {
        let clampedX = max(0, min(plotSize.width, location.x))
        let clampedY = max(0, min(plotSize.height, location.y))

        if let nearest = appState.dspParameters.bands
            .filter({ $0.enabled })
            .min(by: { a, b in
                let da = hypot(xForFrequency(a.frequency, width: plotSize.width) - clampedX, yForDB(a.gainDB, height: plotSize.height) - clampedY)
                let db = hypot(xForFrequency(b.frequency, width: plotSize.width) - clampedX, yForDB(b.gainDB, height: plotSize.height) - clampedY)
                return da < db
            }) {
            let dist = hypot(xForFrequency(nearest.frequency, width: plotSize.width) - clampedX, yForDB(nearest.gainDB, height: plotSize.height) - clampedY)
            if dist < 24 {
                selectedBandIndex = nearest.id
            }
        }

        guard !appState.isPEQLocked else { return }

        let freq = frequencyForX(clampedX, width: plotSize.width)
        let db = dbForY(clampedY, height: plotSize.height)

        appState.dspParameters.bands[selectedBandIndex].enabled = true
        appState.dspParameters.bands[selectedBandIndex].frequency = freq
        appState.dspParameters.bands[selectedBandIndex].gainDB = db
    }

    private func xForFrequency(_ freq: Double, width: CGFloat) -> CGFloat {
        let t = log(freq.clamped(to: minFreq...maxFreq) / minFreq) / log(maxFreq / minFreq)
        return CGFloat(t) * width
    }

    private func frequencyForX(_ x: CGFloat, width: CGFloat) -> Double {
        let t = Double((x / max(1, width))).clamped(to: 0...1)
        return minFreq * pow(maxFreq / minFreq, t)
    }

    private func yForDB(_ db: Double, height: CGFloat) -> CGFloat {
        let t = (maxDB - db.clamped(to: minDB...maxDB)) / (maxDB - minDB)
        return CGFloat(t) * height
    }

    private func dbForY(_ y: CGFloat, height: CGFloat) -> Double {
        let t = Double((y / max(1, height))).clamped(to: 0...1)
        return maxDB - t * (maxDB - minDB)
    }

    // MARK: - Full-Width Selected Band Inspector

    private var selectedBandInspector: some View {
        let idx = selectedBandIndex
        return GroupBox("Selected Band \(idx + 1)") {
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    Toggle("Enabled", isOn: $appState.dspParameters.bands[idx].enabled)
                        .toggleStyle(.checkbox)

                    Picker("Type", selection: $appState.dspParameters.bands[idx].type) {
                        ForEach(FilterType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .frame(width: 170)

                    Spacer()

                    Button("Reset Band") {
                        appState.dspParameters.bands[idx].gainDB = 0
                        appState.dspParameters.bands[idx].q = 1.41
                        appState.dspParameters.bands[idx].enabled = false
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 16) {
                    // Logarithmic Frequency Slider
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Frequency")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            EditableNumericValue(
                                displayText: formatFreq(appState.dspParameters.bands[idx].frequency),
                                label: "Frequency",
                                unitSuffix: "Hz / kHz",
                                value: $appState.dspParameters.bands[idx].frequency,
                                range: minFreq...maxFreq,
                                allowKilohertzSuffix: true,
                                font: .caption.monospacedDigit()
                            )
                        }
                        Slider(value: logFrequencyBinding(for: idx), in: 0...1)
                    }

                    // Gain Slider
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Gain")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            EditableNumericValue(
                                displayText: String(format: "%+.1f dB", appState.dspParameters.bands[idx].gainDB),
                                label: "Gain",
                                unitSuffix: "dB",
                                value: $appState.dspParameters.bands[idx].gainDB,
                                range: -24...24,
                                font: .caption.monospacedDigit()
                            )
                        }
                        Slider(value: $appState.dspParameters.bands[idx].gainDB, in: -24...24, step: 0.1)
                    }

                    // Q Slider
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Q Factor")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            EditableNumericValue(
                                displayText: String(format: "%.2f", appState.dspParameters.bands[idx].q),
                                label: "Q Factor",
                                unitSuffix: "Q",
                                value: $appState.dspParameters.bands[idx].q,
                                range: 0.1...12.0,
                                font: .caption.monospacedDigit()
                            )
                        }
                        Slider(value: $appState.dspParameters.bands[idx].q, in: 0.1...12.0, step: 0.05)
                    }
                }
            }
            .padding(4)
            .disabled(appState.isPEQLocked)
            .opacity(appState.isPEQLocked ? 0.65 : 1.0)
        }
    }

    private func logFrequencyBinding(for index: Int) -> Binding<Double> {
        Binding(
            get: {
                let f = appState.dspParameters.bands[index].frequency.clamped(to: minFreq...maxFreq)
                return log(f / minFreq) / log(maxFreq / minFreq)
            },
            set: { t in
                appState.dspParameters.bands[index].frequency = minFreq * pow(maxFreq / minFreq, t.clamped(to: 0...1))
            }
        )
    }

    // MARK: - Preamp & Limiting Controls

    private var preampAndLimiterBar: some View {
        let breakdown = appState.autoPreampBreakdown

        return GroupBox("Headroom & Limiting") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text("Preamp")
                        .font(.callout)
                        .frame(width: 68, alignment: .leading)
                    Slider(value: $appState.dspParameters.preampDB, in: -24...12, step: 0.1)
                    EditableNumericValue(
                        displayText: String(format: "%+.1f dB", appState.dspParameters.preampDB),
                        label: "Preamp",
                        unitSuffix: "dB",
                        value: $appState.dspParameters.preampDB,
                        range: -24...12,
                        font: .callout.monospacedDigit(),
                        width: 68
                    )

                    Toggle("Auto-Preamp", isOn: $appState.dspParameters.autoPreampEnabled)
                        .toggleStyle(.checkbox)

                    if appState.dspParameters.autoPreampEnabled && appState.dspParameters.limitingMode == .preampReduction {
                        Text(
                            String(
                                format: "(−%.1f dB: PEQ −%.1f, Side −%.1f)",
                                breakdown.totalCutDB,
                                breakdown.peqCutDB,
                                breakdown.sideCutDB
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 14) {
                    Text("Mode")
                        .font(.callout)
                        .frame(width: 68, alignment: .leading)
                    Picker("", selection: $appState.dspParameters.limitingMode) {
                        ForEach(LimitingMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 300)

                    Spacer()

                    EditableNumericValue(
                        displayText: String(format: "Ceiling: %.1f dBFS", appState.dspParameters.limiterCeilingDB),
                        label: "Ceiling",
                        unitSuffix: "dBFS",
                        value: $appState.dspParameters.limiterCeilingDB,
                        range: -6...0,
                        font: .caption.monospacedDigit(),
                        foregroundStyle: .secondary
                    )
                }

                if appState.dspParameters.limitingMode == .dynamicLimiter {
                    HStack(spacing: 14) {
                        Text("Threshold")
                            .font(.callout)
                            .frame(width: 68, alignment: .leading)
                        Slider(value: $appState.dspParameters.limiterThresholdDB, in: -24...0, step: 0.5)
                        EditableNumericValue(
                            displayText: String(format: "%.1f dB", appState.dspParameters.limiterThresholdDB),
                            label: "Threshold",
                            unitSuffix: "dB",
                            value: $appState.dspParameters.limiterThresholdDB,
                            range: -24...0,
                            font: .callout.monospacedDigit(),
                            width: 68
                        )
                    }
                }
            }
            .padding(4)
        }
    }

    // MARK: - Readable Column-Headed 32-Band Table

    private var bandTable: some View {
        let indices = appState.dspParameters.bands.indices.filter { idx in
            !showOnlyEnabledBands || appState.dspParameters.bands[idx].enabled
        }

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("On")
                    .frame(width: 24, alignment: .center)
                Text("#")
                    .frame(width: 24, alignment: .trailing)
                Text("Type")
                    .frame(width: 72, alignment: .leading)
                Text("Frequency (log)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Gain")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Q")
                    .frame(width: 130, alignment: .leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.08))

            Divider()

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(indices, id: \.self) { idx in
                        bandRow(for: idx)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.20), lineWidth: 1)
        )
    }

    private func bandRow(for idx: Int) -> some View {
        let isSelected = selectedBandIndex == idx
        let isLocked = appState.isPEQLocked

        return HStack(spacing: 10) {
            Toggle("", isOn: $appState.dspParameters.bands[idx].enabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .frame(width: 24, alignment: .center)
                .disabled(isLocked)

            Text("\(idx + 1)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)

            Picker("", selection: $appState.dspParameters.bands[idx].type) {
                ForEach(FilterType.allCases, id: \.self) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .labelsHidden()
            .frame(width: 72)
            .disabled(isLocked)

            HStack(spacing: 6) {
                Slider(value: logFrequencyBinding(for: idx), in: 0...1)
                    .controlSize(.small)
                    .disabled(isLocked)
                EditableNumericValue(
                    displayText: formatFreq(appState.dspParameters.bands[idx].frequency),
                    label: "Band \(idx + 1) Freq",
                    unitSuffix: "Hz / kHz",
                    value: $appState.dspParameters.bands[idx].frequency,
                    range: minFreq...maxFreq,
                    allowKilohertzSuffix: true,
                    font: .caption.monospacedDigit(),
                    width: 58
                )
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                Slider(
                    value: $appState.dspParameters.bands[idx].gainDB,
                    in: -24...24,
                    step: 0.1
                )
                .controlSize(.small)
                .disabled(isLocked)
                EditableNumericValue(
                    displayText: String(format: "%+.1f", appState.dspParameters.bands[idx].gainDB),
                    label: "Band \(idx + 1) Gain",
                    unitSuffix: "dB",
                    value: $appState.dspParameters.bands[idx].gainDB,
                    range: -24...24,
                    font: .caption.monospacedDigit(),
                    width: 44
                )
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                Slider(
                    value: $appState.dspParameters.bands[idx].q,
                    in: 0.1...12.0,
                    step: 0.05
                )
                .controlSize(.small)
                .disabled(isLocked)
                EditableNumericValue(
                    displayText: String(format: "%.2f", appState.dspParameters.bands[idx].q),
                    label: "Band \(idx + 1) Q",
                    unitSuffix: "Q",
                    value: $appState.dspParameters.bands[idx].q,
                    range: 0.1...12.0,
                    font: .caption.monospacedDigit(),
                    width: 38
                )
            }
            .frame(width: 130)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    isSelected
                        ? Color.accentColor.opacity(0.14)
                        : (idx.isMultiple(of: 2) ? Color.secondary.opacity(0.04) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedBandIndex = idx
        }
    }

    private func formatFreq(_ freq: Double) -> String {
        if freq >= 1000 {
            return String(format: "%.2f kHz", freq / 1000.0)
        }
        return String(format: "%.0f Hz", freq)
    }

    private func exportAutoEQFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        let presetName = appState.peqPresets.first(where: { $0.id == appState.activePEQPresetID })?.name ?? "SystemDSP-EQ"
        panel.nameFieldStringValue = "\(presetName).txt"
        panel.prompt = "Export"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let contents = AutoEQParser.format(
            bands: appState.dspParameters.bands,
            preampDB: appState.dspParameters.preampDB
        )
        try? contents.write(to: url, atomically: true, encoding: .utf8)
    }

    private func importAutoEQFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"

        guard panel.runModal() == .OK,
              let url = panel.url,
              let contents = try? String(contentsOf: url, encoding: .utf8) else {
            return
        }

        let parsed = AutoEQParser.parse(contents)
        appState.commitPEQUndoCheckpoint()
        appState.activePEQPresetID = nil
        appState.dspParameters.peqEnabled = true
        appState.dspParameters.bands = parsed.bands
        if let preamp = parsed.preampDB {
            appState.dspParameters.preampDB = preamp
        }
    }
}

/// Static grid lines and axis labels separated from the animated response curve `Canvas`
/// so dragging a band does not re-render CoreText labels on every frame.
private struct EQPlotGridView: View, Equatable {
    let plotRect: CGRect
    let minFreq: Double
    let maxFreq: Double
    let minDB: Double
    let maxDB: Double

    private let gridFreqs: [(Double, String)] = [
        (20, "20"), (50, "50"), (100, "100"), (200, "200"), (500, "500"),
        (1000, "1k"), (2000, "2k"), (5000, "5k"), (10_000, "10k"), (20_000, "20k")
    ]
    private let gridDBs: [Double] = [-24, -12, 0, 12, 24]

    nonisolated static func == (lhs: EQPlotGridView, rhs: EQPlotGridView) -> Bool {
        lhs.plotRect == rhs.plotRect
            && lhs.minFreq == rhs.minFreq
            && lhs.maxFreq == rhs.maxFreq
            && lhs.minDB == rhs.minDB
            && lhs.maxDB == rhs.maxDB
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for (freq, _) in gridFreqs {
                    let x = plotRect.minX + xForFrequency(freq)
                    path.move(to: CGPoint(x: x, y: plotRect.minY))
                    path.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                }
                for db in gridDBs where db != 0 {
                    let y = plotRect.minY + yForDB(db)
                    path.move(to: CGPoint(x: plotRect.minX, y: y))
                    path.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                }
            }
            .stroke(Color.secondary.opacity(0.16), lineWidth: 1)

            Path { path in
                let y = plotRect.minY + yForDB(0)
                path.move(to: CGPoint(x: plotRect.minX, y: y))
                path.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            }
            .stroke(Color.secondary.opacity(0.45), lineWidth: 1.2)

            ForEach(gridFreqs, id: \.0) { freq, label in
                Text(label)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .position(x: plotRect.minX + xForFrequency(freq), y: plotRect.maxY + 11)
            }

            ForEach(gridDBs, id: \.self) { db in
                Text(db > 0 ? "+\(Int(db))" : "\(Int(db))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)
                    .position(x: plotRect.minX - 21, y: plotRect.minY + yForDB(db))
            }
        }
    }

    private func xForFrequency(_ freq: Double) -> CGFloat {
        let t = log(freq.clamped(to: minFreq...maxFreq) / minFreq) / log(maxFreq / minFreq)
        return CGFloat(t) * plotRect.width
    }

    private func yForDB(_ db: Double) -> CGFloat {
        let t = (maxDB - db.clamped(to: minDB...maxDB)) / (maxDB - minDB)
        return CGFloat(t) * plotRect.height
    }
}
