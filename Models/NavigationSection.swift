import Foundation

enum NavigationSection: String, CaseIterable, Identifiable {
    case connection
    case tools
    case skills
    case apps
    case requests
    case activity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .connection: "Connection"
        case .tools: "Tools"
        case .skills: "Skills"
        case .apps: "Apps"
        case .requests: "Requests"
        case .activity: "Activity"
        }
    }

    var systemImage: String {
        switch self {
        case .connection: "dot.radiowaves.left.and.right"
        case .tools: "wrench.and.screwdriver"
        case .skills: "text.book.closed"
        case .apps: "app.badge.checkmark"
        case .requests: "hand.raised"
        case .activity: "waveform.path.ecg"
        }
    }

    /// ⌘1–⌘6 (View menu + sidebar order).
    var keyboardShortcutNumber: Int {
        switch self {
        case .connection: 1
        case .tools: 2
        case .skills: 3
        case .apps: 4
        case .requests: 5
        case .activity: 6
        }
    }
}

/// Scene identifiers (spec §2.1). `AppModel.windowOpener` opens scenes by these IDs.
enum MacRemoteWindowID {
    static let main = "main"
    static let approval = "approval"
    static let welcome = "welcome"
}

/// The five Readiness rows on Connection, keyed to `ReadinessCheck.id`.
/// `AppModel.readinessRowToExpand` uses this to auto-expand a row after a
/// programmatic jump (spec §2.4).
enum ReadinessRow: String, CaseIterable, Identifiable, Sendable {
    case fullDiskAccess = "full-disk-access"
    case privacyPermissions = "macos-privacy"
    case localServer = "local-server"
    case publicURL = "public-tunnel"
    case sharedTools = "tool-surface"

    var id: String { rawValue }
}
