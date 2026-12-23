import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum StudioSection: String, CaseIterable, Identifiable {
    case eq = "Parametric EQ"
    case spatial = "Spatial & Reverb"
    case presets = "Presets & Devices"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .eq: return "slider.horizontal.3"
        case .spatial: return "dot.radiowaves.left.and.right"
        case .presets: return "square.stack.3d.up"
        }
    }
}

struct DSPStudioView: View {
    @Bindable var appState: AppState
    @State private var selection: StudioSection = .eq
    @State private var newPresetName: String = ""
    @State private var backupStatusMessage: String?

    @AppStorage("hasCompletedStudioTutorial") private var hasCompletedTutorial: Bool = false
    @State private var isShowingTutorial: Bool = false
    @State private var tutorialStep: Int = 0

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(StudioSection.allCases, selection: $selection) { section in
                    Label(section.rawValue, systemImage: section.symbolName)
                        .tag(section)
                }

                Divider()

                StudioMeterFooterView(appState: appState)
                    .padding(10)
                    .tutorialTarget(.meters)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 196, max: 230)
        } detail: {
            switch selection {
            case .eq:
                EQEditorView(appState: appState)
            case .spatial:
                SpatialReverbView(appState: appState)
            case .presets:
                presetsAndDevicesView
            }
        }
        .overlayPreferenceValue(TutorialTargetPreferenceKey.self) { anchors in
            if isShowingTutorial {
                StudioTutorialOverlayView(
                    stepIndex: $tutorialStep,
                    anchors: anchors,
                    onSelectSection: { section in
                        withAnimation(.easeInOut(duration: 0.22)) {
                            selection = section
                        }
                    },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            isShowingTutorial = false
                            hasCompletedTutorial = true
                        }
                    }
                )
                .transition(.opacity)
            }
        }
        .onAppear {
            if !hasCompletedTutorial {
                tutorialStep = 0
                selection = .eq
                isShowingTutorial = true
            }
        }
    }

    private func startTutorial() {
        tutorialStep = 0
        withAnimation(.easeInOut(duration: 0.22)) {
            selection = .eq
            isShowingTutorial = true
        }
    }

    private var presetsAndDevicesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("General") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(
                            "Launch SystemDSP at Login",
                            isOn: Binding(
                                get: { appState.launchAtLoginEnabled },
                                set: { appState.setLaunchAtLogin($0) }
                            )
                        )
                        .toggleStyle(.switch)

                        Text("Starts quietly in the menu bar when you sign in.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if let error = appState.launchAtLoginError {
                            HStack(spacing: 8) {
                                Text(error)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                Button("Open Login Items…") {
                                    appState.openLoginItemsSettings()
                                }
                                .controlSize(.mini)
                            }
                        }

                        Divider()

                        HStack {
                            Text("Need a quick refresher on controls, shortcuts, and right-click entry?")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                startTutorial()
                            } label: {
                                Label("Replay Tutorial", systemImage: "questionmark.circle")
                            }
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .tutorialTarget(.presetsGeneral)

                GroupBox("Save Current Preset") {
                    HStack {
                        TextField("Preset name (e.g. Moondrop LAN)", text: $newPresetName)
                        Button("Save") {
                            let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            appState.saveCurrentAsPreset(name: trimmed)
                            newPresetName = ""
                        }
                        .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(6)
                }

                GroupBox("Presets") {
                    VStack(spacing: 6) {
                        ForEach(appState.presets) { preset in
                            HStack {
                                Button {
                                    appState.applyPreset(preset)
                                } label: {
                                    HStack {
                                        Image(systemName: appState.activePresetID == preset.id ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(appState.activePresetID == preset.id ? Color.accentColor : Color.secondary)
                                        Text(preset.name)
                                        if preset.isBuiltIn {
                                            Text("Built-in")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if !preset.isBuiltIn {
                                    Button(role: .destructive) {
                                        appState.deletePreset(preset)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Backup & Restore") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Export or restore all saved presets (full, PEQ, reverb), device profiles, and excluded apps as a single JSON file.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button("Export Backup…") {
                                exportBackup()
                            }
                            .controlSize(.small)

                            Button("Import Backup…") {
                                importBackup()
                            }
                            .controlSize(.small)

                            if let message = backupStatusMessage {
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                GroupBox("Excluded Apps") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Bypass SystemDSP processing for selected apps (e.g. FaceTime, Zoom, DAWs). Changing this restarts the active tap briefly.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Menu("Add App…") {
                                let candidates = runningCandidateApps()
                                if candidates.isEmpty {
                                    Text("No additional running apps")
                                } else {
                                    ForEach(candidates, id: \.bundleID) { app in
                                        Button(app.name) {
                                            appState.addExcludedApp(bundleIdentifier: app.bundleID, name: app.name)
                                        }
                                    }
                                }
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }

                        if appState.excludedApps.isEmpty {
                            Text("No apps excluded — processing all system audio except SystemDSP.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(appState.excludedApps) { app in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.name)
                                            .font(.callout.weight(.medium))
                                        Text(app.bundleIdentifier)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        appState.removeExcludedApp(bundleIdentifier: app.bundleIdentifier)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Remove from exclusion list")
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("Per-Device Memory & Binding") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SystemDSP automatically remembers your last PEQ, Side Boost, and Reverb settings for each output device. Bind a preset below to always force that preset on connect.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if appState.rememberedDevices.isEmpty {
                            Text("Disable Bypass in the menu bar to detect and remember your output devices.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(appState.rememberedDevices) { device in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(device.deviceName)
                                                .font(.callout.weight(.medium))
                                            if device.deviceUID == appState.tapStatus.outputDeviceUID && appState.tapStatus.state == .running {
                                                Text("Active")
                                                    .font(.caption2)
                                                    .foregroundStyle(.green)
                                            }
                                        }
                                        Text(device.deviceUID)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Picker(
                                        "Binding",
                                        selection: Binding(
                                            get: { appState.mappedPresetID(forDeviceUID: device.deviceUID) },
                                            set: { appState.assignPreset($0, toDeviceUID: device.deviceUID, deviceName: device.deviceName) }
                                        )
                                    ) {
                                        Text("Remember Last").tag(UUID?.none)
                                        ForEach(appState.presets) { preset in
                                            Text(preset.name).tag(UUID?.some(preset.id))
                                        }
                                    }
                                    .frame(width: 170)

                                    Button(role: .destructive) {
                                        appState.forgetDevice(uid: device.deviceUID)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Forget device profile")
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(16)
        }
    }

    private func runningCandidateApps() -> [(bundleID: String, name: String)] {
        let selfID = Bundle.main.bundleIdentifier
        let excluded = Set(appState.excludedApps.map(\.bundleIdentifier))
        var seen = Set<String>()
        var results: [(bundleID: String, name: String)] = []

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  bid != selfID,
                  !excluded.contains(bid),
                  !seen.contains(bid) else {
                continue
            }
            seen.insert(bid)
            results.append((bundleID: bid, name: app.localizedName ?? bid))
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "SystemDSPMac-Backup.json"
        panel.prompt = "Export"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try appState.makeBackupData()
            try data.write(to: url, options: .atomic)
            backupStatusMessage = "Backup exported."
        } catch {
            backupStatusMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            try appState.restoreBackup(from: data)
            backupStatusMessage = "Backup restored."
        } catch {
            backupStatusMessage = "Import failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Interactive First-Run Tutorial Overlay

enum TutorialTarget: Hashable {
    case peqHeader
    case peqPlot
    case peqHeadroom
    case meters
    case spatialControls
    case presetsGeneral
}

struct TutorialTargetPreferenceKey: PreferenceKey {
    static let defaultValue: [TutorialTarget: Anchor<CGRect>] = [:]

    static func reduce(value: inout [TutorialTarget: Anchor<CGRect>], nextValue: () -> [TutorialTarget: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func tutorialTarget(_ target: TutorialTarget) -> some View {
        anchorPreference(key: TutorialTargetPreferenceKey.self, value: .bounds) { anchor in
            [target: anchor]
        }
    }
}

private struct StudioTutorialStep {
    let section: StudioSection
    let target: TutorialTarget
    let title: String
    let message: String
    let icon: String
    let preferredPlacement: CardPlacement

    enum CardPlacement {
        case below
        case above
        case trailing
    }
}

private struct StudioTutorialOverlayView: View {
    @Binding var stepIndex: Int
    let anchors: [TutorialTarget: Anchor<CGRect>]
    let onSelectSection: (StudioSection) -> Void
    let onDismiss: () -> Void

    private let steps: [StudioTutorialStep] = [
        StudioTutorialStep(
            section: .eq,
            target: .peqHeader,
            title: "Presets, Lock & Undo",
            message: "Switch saved EQ presets (an orange * marks unsaved edits), Lock bands to prevent accidental drags, Undo/Redo with ⌘Z / ⇧⌘Z, and Import or Export AutoEQ .txt files.",
            icon: "slider.horizontal.3",
            preferredPlacement: .below
        ),
        StudioTutorialStep(
            section: .eq,
            target: .peqPlot,
            title: "Interactive Curve & Right-Click Entry",
            message: "Drag nodes directly on the 32-band curve to sculpt your sound. Right-click any numeric label (Hz, dB, Q, or 0–1) to type an exact value with the keyboard.",
            icon: "waveform.path.ecg",
            preferredPlacement: .below
        ),
        StudioTutorialStep(
            section: .eq,
            target: .peqHeadroom,
            title: "Auto-Preamp & Safety Ceiling",
            message: "Auto-Preamp automatically cuts headroom for both PEQ boosts and M/S Side Boost to avoid clipping. Switch to Dynamic Limiter for active peak control.",
            icon: "shield.lefthalf.filled",
            preferredPlacement: .above
        ),
        StudioTutorialStep(
            section: .eq,
            target: .meters,
            title: "Zero-Overhead Live Meters",
            message: "Peak L/R and Limiter Gain Reduction (GR) update only while Studio is open. When audio stops for ~2.5 s, DSP automatically sleeps to keep CPU near 0%.",
            icon: "gauge.with.dots.needle.33percent",
            preferredPlacement: .trailing
        ),
        StudioTutorialStep(
            section: .spatial,
            target: .spatialControls,
            title: "Side Boost, Crossfeed & Plate Reverb",
            message: "Everything is optional and toggleable here: M/S Side Booster, BS2B Headphone Crossfeed (tames hard-panned IEM mixes), and normalized 0–1 Dattorro Plate Reverb with presets.",
            icon: "headphones",
            preferredPlacement: .below
        ),
        StudioTutorialStep(
            section: .presets,
            target: .presetsGeneral,
            title: "Launch at Login & Replay",
            message: "Per-device profiles auto-remember each output, Excluded Apps lets you bypass apps like Zoom or DAWs, and Backup exports all presets as JSON. Replay this tour here anytime.",
            icon: "square.stack.3d.up",
            preferredPlacement: .below
        )
    ]

    var body: some View {
        let safeIndex = min(max(0, stepIndex), steps.count - 1)
        let step = steps[safeIndex]

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            let rawSpotlight: CGRect = {
                if let anchor = anchors[step.target] {
                    return geo[anchor].insetBy(dx: -6, dy: -6)
                }
                return CGRect(x: w * 0.25, y: h * 0.25, width: w * 0.5, height: h * 0.2)
            }()

            // Keep cutout clamped inside the overlay coordinate space so it never clips awkwardly.
            let spotlightRect = CGRect(
                x: max(4, rawSpotlight.minX),
                y: max(4, rawSpotlight.minY),
                width: min(w - 8, max(24, rawSpotlight.width)),
                height: min(h - 8, max(24, rawSpotlight.height))
            )

            let cardWidth: CGFloat = min(380, max(280, w * 0.42))
            let estimatedCardHeight: CGFloat = 152
            let gap: CGFloat = 34
            let cardCenter = computeCardCenter(
                spotlight: spotlightRect,
                placement: step.preferredPlacement,
                cardSize: CGSize(width: cardWidth, height: estimatedCardHeight),
                bounds: geo.size,
                gap: gap
            )

            let cardRect = CGRect(
                x: cardCenter.x - cardWidth * 0.5,
                y: cardCenter.y - estimatedCardHeight * 0.5,
                width: cardWidth,
                height: estimatedCardHeight
            )
            let arrowEnd = nearestPoint(on: spotlightRect, toward: cardCenter)
            let arrowStart = nearestPoint(on: cardRect, toward: arrowEnd)

            ZStack {
                // Dimmed translucent backdrop and cutout in the EXACT same coordinate space.
                SpotlightMaskShape(cutout: spotlightRect, cornerRadius: 12)
                    .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        advanceOrDismiss()
                    }

                // Glowing spotlight border around target region.
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.95), lineWidth: 2)
                    .frame(width: spotlightRect.width, height: spotlightRect.height)
                    .position(x: spotlightRect.midX, y: spotlightRect.midY)
                    .shadow(color: Color.accentColor.opacity(0.4), radius: 8)
                    .allowsHitTesting(false)

                // Directional arrow from card to spotlight.
                TutorialArrowShape(start: arrowStart, end: arrowEnd)
                    .stroke(
                        Color.white.opacity(0.95),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 3)
                    .allowsHitTesting(false)

                // Coach-mark card.
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: step.icon)
                            .font(.headline)
                            .foregroundStyle(Color.accentColor)
                        Text(step.title)
                            .font(.headline)
                        Spacer()
                        Text("\(safeIndex + 1) / \(steps.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text(step.message)
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("Skip") {
                            onDismiss()
                        }
                        .controlSize(.small)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                        Spacer()

                        if safeIndex > 0 {
                            Button("Back") {
                                let prev = safeIndex - 1
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    stepIndex = prev
                                }
                                onSelectSection(steps[prev].section)
                            }
                            .controlSize(.small)
                        }

                        Button(safeIndex == steps.count - 1 ? "Done" : "Next") {
                            advanceOrDismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(16)
                .frame(width: cardWidth)
                .modifier(TutorialCardGlassModifier())
                .position(cardCenter)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: stepIndex)
    }

    private func computeCardCenter(
        spotlight: CGRect,
        placement: StudioTutorialStep.CardPlacement,
        cardSize: CGSize,
        bounds: CGSize,
        gap: CGFloat
    ) -> CGPoint {
        let halfW = cardSize.width * 0.5
        let halfH = cardSize.height * 0.5
        let margin: CGFloat = 18

        var x: CGFloat
        var y: CGFloat

        switch placement {
        case .below:
            x = spotlight.midX
            y = spotlight.maxY + gap + halfH
            if y + halfH > bounds.height - margin {
                y = spotlight.minY - gap - halfH
            }
        case .above:
            x = spotlight.midX
            y = spotlight.minY - gap - halfH
            if y - halfH < margin {
                y = spotlight.maxY + gap + halfH
            }
        case .trailing:
            x = spotlight.maxX + gap + halfW
            y = spotlight.midY - 24
        }

        x = min(max(halfW + margin, x), bounds.width - halfW - margin)
        y = min(max(halfH + margin, y), bounds.height - halfH - margin)
        return CGPoint(x: x, y: y)
    }

    private func advanceOrDismiss() {
        if stepIndex < steps.count - 1 {
            let next = stepIndex + 1
            stepIndex = next
            onSelectSection(steps[next].section)
        } else {
            onDismiss()
        }
    }

    private func nearestPoint(on rect: CGRect, toward point: CGPoint) -> CGPoint {
        let clampedX = min(max(point.x, rect.minX + 12), rect.maxX - 12)
        let clampedY = min(max(point.y, rect.minY + 12), rect.maxY - 12)
        let dxLeft = abs(point.x - rect.minX)
        let dxRight = abs(point.x - rect.maxX)
        let dyTop = abs(point.y - rect.minY)
        let dyBottom = abs(point.y - rect.maxY)
        let minDist = min(dxLeft, dxRight, dyTop, dyBottom)

        if minDist == dyTop { return CGPoint(x: clampedX, y: rect.minY) }
        if minDist == dyBottom { return CGPoint(x: clampedX, y: rect.maxY) }
        if minDist == dxLeft { return CGPoint(x: rect.minX, y: clampedY) }
        return CGPoint(x: rect.maxX, y: clampedY)
    }
}

private struct SpotlightMaskShape: Shape {
    let cutout: CGRect
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(in: cutout, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        return path
    }
}

private struct TutorialArrowShape: Shape {
    let start: CGPoint
    let end: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 16 else { return path }

        let ux = dx / length
        let uy = dy / length
        let pulledEnd = CGPoint(x: end.x - ux * 6, y: end.y - uy * 6)
        let pulledStart = CGPoint(x: start.x + ux * 6, y: start.y + uy * 6)

        path.move(to: pulledStart)
        path.addLine(to: pulledEnd)

        let headLength: CGFloat = 10
        let angle = atan2(uy, ux)
        let wing1 = CGPoint(
            x: pulledEnd.x - headLength * cos(angle - .pi / 6),
            y: pulledEnd.y - headLength * sin(angle - .pi / 6)
        )
        let wing2 = CGPoint(
            x: pulledEnd.x - headLength * cos(angle + .pi / 6),
            y: pulledEnd.y - headLength * sin(angle + .pi / 6)
        )
        path.move(to: pulledEnd)
        path.addLine(to: wing1)
        path.move(to: pulledEnd)
        path.addLine(to: wing2)
        return path
    }
}

private struct TutorialCardGlassModifier: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: shape)
                .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.22), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
        }
    }
}

// MARK: - UI-Only Metering

/// UI-only Peak & Limiter Gain Reduction readout.
/// Polls the lock-free `MeterBridge` at ~15 Hz ONLY while the Studio window is visible,
/// so background / closed-window CPU usage remains strictly zero.
private struct StudioMeterFooterView: View {
    let appState: AppState
    @State private var meters = MeterSnapshot()
    @State private var pollTimer: Timer?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("OUTPUT METERS")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if meters.gainReductionDB < -0.1 {
                    Text(String(format: "GR %.1f dB", meters.gainReductionDB))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.orange)
                } else {
                    Text("GR 0.0")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            meterBar(label: "L", db: meters.peakLeftDB)
            meterBar(label: "R", db: meters.peakRightDB)
        }
        .onAppear {
            startPolling()
        }
        .onDisappear {
            stopPolling()
        }
    }

    private func meterBar(label: String, db: Double) -> some View {
        let normalized = ((db + 60.0) / 60.0).clamped(to: 0.0...1.0)
        let color: Color = db > -1.0 ? .red : (db > -6.0 ? .orange : .green)

        return HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 9, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.secondary.opacity(0.18))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color.opacity(0.85))
                        .frame(width: max(0, geo.size.width * normalized))
                }
            }
            .frame(height: 6)

            Text(db <= -59.5 ? "−∞" : String(format: "%.0f", db))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
        }
    }

    private func startPolling() {
        stopPolling()
        let timer = Timer(timeInterval: 1.0 / 15.0, repeats: true) { _ in
            Task { @MainActor in
                guard appState.tapStatus.state == .running else {
                    meters = MeterSnapshot()
                    return
                }
                meters = appState.readMeters()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
