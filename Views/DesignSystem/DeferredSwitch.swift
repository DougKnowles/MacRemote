import AppKit
import SwiftUI

/// Every switch in MacRemote (D95). It is AppKit's NSSwitch, as with
/// `.toggleStyle(.switch)`, except that a value set elsewhere (Share All,
/// sharing several tools, a menu command) reaches the switch just after
/// SwiftUI's update instead of during it.
///
/// Why: when an app that watches the screen through accessibility is
/// running (Screen Sharing, dictation apps, agents), AppKit answers each
/// switch state change by asking the window for its accessibility children.
/// Asked during SwiftUI's update, that question re-entered the view graph
/// and AttributeGraph spun on a cycle forever: MacRemote froze at full CPU
/// (GitHub #14). Asked after the update, it is an ordinary read.
struct DeferredSwitchToggleStyle: ToggleStyle {
    /// Set for a grouped Form. There the system draws a mini switch, whatever
    /// the environment says, with the Form's 13 pt font, which sets where it
    /// sits against its label.
    var inGroupedForm = false

    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            if inGroupedForm {
                DeferredSwitch(isOn: configuration.$isOn, fontSize: NSFont.systemFontSize)
                    .controlSize(.mini)
            } else {
                DeferredSwitch(isOn: configuration.$isOn)
            }
        } label: {
            configuration.label
        }
    }
}

extension ToggleStyle where Self == DeferredSwitchToggleStyle {
    /// Use instead of `.switch` (D95).
    static var deferredSwitch: DeferredSwitchToggleStyle { DeferredSwitchToggleStyle() }

    /// For a `.formStyle(.grouped)` Form that holds toggles, applied to the
    /// Form: a toggle there draws as a system switch by default (D95).
    static var deferredFormSwitch: DeferredSwitchToggleStyle { DeferredSwitchToggleStyle(inGroupedForm: true) }
}

/// The NSSwitch behind `DeferredSwitchToggleStyle`.
struct DeferredSwitch: NSViewRepresentable {
    @Binding var isOn: Bool
    /// The switch draws no text, but its font sets its text baseline, which
    /// a Form row lines its label up with. Nil keeps the control size's font.
    var fontSize: CGFloat?

    func makeCoordinator() -> Coordinator {
        Coordinator(binding: $isOn)
    }

    func makeNSView(context: Context) -> NSSwitch {
        let view = NSSwitch()
        view.controlSize = NSControl.ControlSize(swiftUI: context.environment.controlSize)
        if let fontSize {
            view.font = .systemFont(ofSize: fontSize)
        }
        view.state = isOn ? .on : .off
        view.isEnabled = context.environment.isEnabled
        view.target = context.coordinator
        view.action = #selector(Coordinator.switchChanged(_:))
        return view
    }

    func updateNSView(_ view: NSSwitch, context: Context) {
        context.coordinator.binding = $isOn
        let controlSize = NSControl.ControlSize(swiftUI: context.environment.controlSize)
        if view.controlSize != controlSize {
            view.controlSize = controlSize
        }
        context.coordinator.settle(
            view,
            isOn: isOn,
            isEnabled: context.environment.isEnabled,
            animated: context.transaction.animation != nil
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSwitch, context: Context) -> CGSize? {
        nsView.fittingSize
    }

    @MainActor
    final class Coordinator: NSObject {
        var binding: Binding<Bool>
        private var wanted: (isOn: Bool, isEnabled: Bool, animated: Bool)?

        init(binding: Binding<Bool>) {
            self.binding = binding
        }

        @objc func switchChanged(_ sender: NSSwitch) {
            binding.wrappedValue = sender.state == .on
            // A setter can refuse or ask first (Always Allow, Share on Your
            // Tailnet). Then nothing updates, so the switch is moved back
            // to what the binding says here.
            settle(sender, isOn: binding.wrappedValue, isEnabled: sender.isEnabled, animated: true)
        }

        /// Brings the switch to these values on the main queue's next turn,
        /// after the update that asked. Later calls before then replace the
        /// values, so the switch lands on the last one.
        func settle(_ view: NSSwitch, isOn: Bool, isEnabled: Bool, animated: Bool) {
            let alreadyScheduled = wanted != nil
            if !alreadyScheduled, view.state == (isOn ? .on : .off), view.isEnabled == isEnabled {
                return
            }
            wanted = (isOn, isEnabled, animated)
            guard !alreadyScheduled else { return }
            DispatchQueue.main.async { [weak self, weak view] in
                MainActor.assumeIsolated {
                    guard let self, let view, let wanted = self.wanted else { return }
                    self.wanted = nil
                    if view.isEnabled != wanted.isEnabled {
                        view.isEnabled = wanted.isEnabled
                    }
                    let state: NSControl.StateValue = wanted.isOn ? .on : .off
                    if view.state != state {
                        if wanted.animated {
                            view.animator().state = state
                        } else {
                            view.state = state
                        }
                    }
                }
            }
        }
    }
}

private extension NSControl.ControlSize {
    init(swiftUI size: ControlSize) {
        switch size {
        case .mini: self = .mini
        case .small: self = .small
        case .large: self = .large
        case .extraLarge: self = .extraLarge
        default: self = .regular
        }
    }
}
