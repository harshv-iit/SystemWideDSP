import AppKit
import SwiftUI

/// Displays a formatted numeric readout that opens a Liquid Glass keyboard-entry
/// popover on right-click (e.g. `43 Hz`, `+2.5 dB`, `1.41`, `0.67`).
struct EditableNumericValue: View {
    let displayText: String
    let label: String
    let unitSuffix: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    let allowKilohertzSuffix: Bool
    let font: Font
    let width: CGFloat?
    let foregroundStyle: Color

    @State private var isPresented: Bool = false
    @State private var draftText: String = ""
    @State private var hasParseError: Bool = false
    @FocusState private var isFieldFocused: Bool

    init(
        displayText: String,
        label: String,
        unitSuffix: String? = nil,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        allowKilohertzSuffix: Bool = false,
        font: Font = .caption.monospacedDigit(),
        width: CGFloat? = nil,
        foregroundStyle: Color = .primary
    ) {
        self.displayText = displayText
        self.label = label
        self.unitSuffix = unitSuffix
        self._value = value
        self.range = range
        self.allowKilohertzSuffix = allowKilohertzSuffix
        self.font = font
        self.width = width
        self.foregroundStyle = foregroundStyle
    }

    var body: some View {
        Text(displayText)
            .font(font)
            .foregroundStyle(foregroundStyle)
            .frame(width: width, alignment: .trailing)
            .contentShape(Rectangle())
            .overlay(
                RightClickTrigger {
                    openEditor()
                }
            )
            .help("Right-click to type a value")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                popoverContent
                    .modifier(LiquidGlassPopoverModifier())
            }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let unitSuffix, !unitSuffix.isEmpty {
                    Text(unitSuffix)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 6) {
                TextField(initialDraftString(), text: $draftText)
                    .textFieldStyle(.plain)
                    .font(.body.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(
                                hasParseError ? Color.red.opacity(0.75) : Color.primary.opacity(0.14),
                                lineWidth: 1
                            )
                    )
                    .frame(width: 112)
                    .focused($isFieldFocused)
                    .onSubmit {
                        commitDraft()
                    }
                    .onChange(of: draftText) { _, _ in
                        hasParseError = false
                    }

                Button("Set") {
                    commitDraft()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }

            Text(rangeHintText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 186)
        .onAppear {
            isFieldFocused = true
        }
    }

    private var rangeHintText: String {
        if allowKilohertzSuffix {
            let maxKHz = range.upperBound / 1000.0
            return String(format: "%.0f Hz – %.0f kHz (or e.g. 2.5k)", range.lowerBound, maxKHz)
        }
        return String(format: "%.2g – %.2g", range.lowerBound, range.upperBound)
    }

    private func openEditor() {
        draftText = initialDraftString()
        hasParseError = false
        isPresented = true
    }

    private func initialDraftString() -> String {
        if allowKilohertzSuffix {
            if value >= 1000 {
                return String(format: "%.2f kHz", value / 1000.0)
            }
            return String(format: "%.0f", value)
        }
        if abs(value) >= 10 || range.upperBound >= 10 {
            return String(format: "%.1f", value)
        }
        return String(format: "%.2f", value)
    }

    private func commitDraft() {
        guard let parsed = parseNumericInput(draftText) else {
            hasParseError = true
            return
        }
        value = parsed.clamped(to: range)
        isPresented = false
    }

    private func parseNumericInput(_ raw: String) -> Double? {
        var cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "−", with: "-")

        guard !cleaned.isEmpty else { return nil }

        var multiplier = 1.0
        if allowKilohertzSuffix {
            if cleaned.hasSuffix("khz") {
                multiplier = 1000.0
                cleaned = String(cleaned.dropLast(3)).trimmingCharacters(in: .whitespaces)
            } else if cleaned.hasSuffix("k") {
                multiplier = 1000.0
                cleaned = String(cleaned.dropLast(1)).trimmingCharacters(in: .whitespaces)
            } else if cleaned.hasSuffix("hz") {
                cleaned = String(cleaned.dropLast(2)).trimmingCharacters(in: .whitespaces)
            }
        }

        for suffix in ["dbfs", "db", "ms", "hz"] {
            if cleaned.hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            }
        }

        if cleaned.hasPrefix("+") {
            cleaned.removeFirst()
        }

        guard let number = Double(cleaned), number.isFinite else {
            return nil
        }
        return number * multiplier
    }
}

private struct LiquidGlassPopoverModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .presentationBackground(.clear)
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Transparent AppKit overlay that fires immediately on `rightMouseDown`
/// without requiring an intermediate context menu click.
private struct RightClickTrigger: NSViewRepresentable {
    let onRightClick: @MainActor () -> Void

    func makeNSView(context: Context) -> RightClickCatcherView {
        let view = RightClickCatcherView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: RightClickCatcherView, context: Context) {
        nsView.onRightClick = onRightClick
    }
}

private final class RightClickCatcherView: NSView {
    var onRightClick: (@MainActor () -> Void)?

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick {
            onRightClick()
        } else {
            super.rightMouseDown(with: event)
        }
    }
}
