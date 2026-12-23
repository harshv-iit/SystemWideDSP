import SwiftUI

@main
struct SystemDSPApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(appState: appState)
        } label: {
            Image(systemName: "slider.vertical.3")
                .opacity(appState.isBypassed ? 0.45 : 1.0)
                .accessibilityLabel(appState.isBypassed ? "SystemDSP (Bypassed)" : "SystemDSP (Active)")
        }
        .menuBarExtraStyle(.window)

        Window("DSP Studio", id: "studio") {
            DSPStudioView(appState: appState)
                .frame(minWidth: 860, minHeight: 580)
        }
        .defaultSize(width: 980, height: 680)
    }
}
