import CoreAudio
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct AudioIOTests {
    /// An audio unit that's let go without `stop()`, as when starting it fails, must not go on calling into it.
    @Test(.enabled(if: Devices.defaultID(input: false) != nil)) func aDroppedUnitStopsCallingBack() throws {
        let renderer = Renderer()
        let device = try #require(Devices.defaultID(input: false))
        var unit: OutputUnit? = try OutputUnit(device, renderer: renderer, buffer: 512)
        Thread.sleep(forTimeInterval: 0.3)
        #expect(unit != nil && renderer.clock.host > 0, "the output never started")
        unit = nil
        let last = renderer.clock.host
        Thread.sleep(forTimeInterval: 0.3)
        #expect(renderer.clock.host == last)
    }
}
