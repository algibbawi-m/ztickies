import Foundation
import ServiceManagement

/// "Launch at login", through the system's own login-item service. No helper app, no permission.
/// Settings and the tutorial's last page both go through here, so they are one setting.
enum LoginItem {
    static let approvalNote = "Allow Ztickies under System Settings, General, Login Items."

    static var isOn: Bool {
        #if DEBUG
        if Preferences.isolated { return pretend }
        #endif
        return SMAppService.mainApp.status == .enabled
    }

    /// True when the Mac holds the request until the owner allows it in System Settings.
    static var needsApproval: Bool {
        #if DEBUG
        if Preferences.isolated { return false }
        #endif
        return SMAppService.mainApp.status == .requiresApproval
    }

    static func set(_ on: Bool) throws {
        #if DEBUG
        if Preferences.isolated {
            if let refusal = pretendRefusal { throw refusal }
            pretend = on
            return
        }
        #endif
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    #if DEBUG
    /// In a check or a film the Mac's login items are never touched: this stands in for them.
    static var pretend = false
    /// Set by a check: the next changes fail with this, as the Mac's refusal would.
    static var pretendRefusal: Error?
    /// What the Mac itself says for this build, read only. For a check's report.
    static var systemStatus: String {
        switch SMAppService.mainApp.status {
        case .notRegistered: "not registered"
        case .enabled: "enabled"
        case .requiresApproval: "requires approval"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }
    #endif
}
