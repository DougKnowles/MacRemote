import AppKit
import SwiftUI
import Testing
@testable import MacRemote

/// Switches change after SwiftUI's update, never during it (SPEC D95, #14).
@MainActor
struct DeferredSwitchTests {
    private final class Box {
        var isOn = false
    }

    @Test func aValueSetDuringAnUpdateReachesTheSwitchAfterIt() async {
        let box = Box()
        let coordinator = DeferredSwitch.Coordinator(
            binding: Binding(get: { box.isOn }, set: { box.isOn = $0 })
        )
        let view = NSSwitch()
        view.state = .off

        // Share All, then a change of mind, then the final state, all in
        // one update: the switch stays put until the update is over.
        coordinator.settle(view, isOn: true, isEnabled: true, animated: false)
        coordinator.settle(view, isOn: false, isEnabled: true, animated: false)
        coordinator.settle(view, isOn: true, isEnabled: false, animated: false)
        #expect(view.state == .off)
        #expect(view.isEnabled)

        await withCheckedContinuation { done in
            DispatchQueue.main.async { done.resume() }
        }
        #expect(view.state == .on)
        #expect(!view.isEnabled)
    }
}
