import Foundation
import Testing
@testable import SystemDSPMac

@Suite("AutoEQParser ParametricEQ.txt Tests")
struct AutoEQParserTests {

    @Test("Parses Preamp and mixed ON/OFF filters into 32-band profile")
    func parsesStandardAutoEQFile() {
        let sample = """
        # Moondrop LAN Parametric EQ
        Preamp: -6.4 dB
        Filter 1: ON LSC Fc 105 Hz Gain 4.5 dB Q 0.70
        Filter 2: ON PK Fc 250 Hz Gain -2.1 dB Q 1.40
        Filter 3: OFF PK Fc 1000 Hz Gain 5.0 dB Q 2.00
        Filter 4: ON HSC Fc 10000 Hz Gain -1.8 dB Q 0.71
        Filter 5: ON LP Fc 18000 Hz Gain 0.0 dB Q 0.707
        """

        let profile = AutoEQParser.parse(sample)
        #expect(profile.preampDB == -6.4)
        #expect(profile.bands.count == 32)

        #expect(profile.bands[0].enabled == true)
        #expect(profile.bands[0].type == .lowShelf)
        #expect(profile.bands[0].frequency == 105)
        #expect(profile.bands[0].gainDB == 4.5)
        #expect(profile.bands[0].q == 0.70)

        #expect(profile.bands[1].enabled == true)
        #expect(profile.bands[1].type == .peaking)
        #expect(profile.bands[1].gainDB == -2.1)

        #expect(profile.bands[2].enabled == false)
        #expect(profile.bands[3].type == .highShelf)
        #expect(profile.bands[4].type == .lowPass)
        #expect(profile.bands[5].enabled == false)
    }

    @Test("Clamps out-of-range frequency, gain, and Q values")
    func clampsExtremeValues() {
        let sample = """
        Preamp: -50.0 dB
        Filter 1: ON PK Fc 5 Hz Gain 40.0 dB Q 50.0
        """

        let profile = AutoEQParser.parse(sample)
        #expect(profile.preampDB == -30.0)
        #expect(profile.bands[0].frequency == 20.0)
        #expect(profile.bands[0].gainDB == 24.0)
        #expect(profile.bands[0].q == 12.0)
    }
}
