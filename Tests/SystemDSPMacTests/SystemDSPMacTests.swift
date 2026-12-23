import Testing
@testable import SystemDSPMac

@MainActor
@Suite("SystemDSPMac Shell Tests")
struct SystemDSPMacTests {
    @Test("AppState defaults to bypassed")
    func defaultBypassState() {
        let state = AppState()
        #expect(state.isBypassed == true)
    }
}
