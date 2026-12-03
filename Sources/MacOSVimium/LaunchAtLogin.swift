import AppKit
import ServiceManagement

/// Launch at login through `SMAppService.mainApp`.
///
/// The system owns this state: the user can flip it in System Settings →
/// General → Login Items at any time, so nothing is cached here and every
/// reader asks `SMAppService` again. Off by default; nothing registers until
/// the user turns it on.
enum LaunchAtLogin {
    private static var service: SMAppService { .mainApp }

    static var status: SMAppService.Status { service.status }

    /// Registered, either active or waiting for the user's approval.
    static var isOn: Bool {
        switch status {
        case .enabled, .requiresApproval: return true
        default: return false
        }
    }

    static var needsApproval: Bool { status == .requiresApproval }

    /// The menu and checkbox title for the current status.
    static var title: String {
        needsApproval ? "Launch at Login (Needs Approval)" : "Launch at Login"
    }

    /// `.mixed` while registered but not yet approved in System Settings.
    static var controlState: NSControl.StateValue {
        switch status {
        case .enabled: return .on
        case .requiresApproval: return .mixed
        default: return .off
        }
    }

    /// Flip the registration. Errors are logged and shown, never thrown.
    static func toggle() {
        set(!isOn)
    }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                try service.register()
                log("launch at login: registered, status=\(describe(status))")
                if needsApproval { promptForApproval() }
            } else {
                try service.unregister()
                log("launch at login: unregistered, status=\(describe(status))")
            }
        } catch {
            log("launch at login: \(enabled ? "register" : "unregister") failed: \(error.localizedDescription)")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = enabled
                ? "MacOSVimium could not be added to your login items."
                : "MacOSVimium could not be removed from your login items."
            alert.informativeText = "\(error.localizedDescription)\n\nYou can change it in System Settings → General → Login Items."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Login Items")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static func promptForApproval() {
        let alert = NSAlert()
        alert.messageText = "Allow MacOSVimium to launch at login"
        alert.informativeText = "macOS wants you to approve this in System Settings → General → Login Items."
        alert.addButton(withTitle: "Open Login Items")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: return "notRegistered"
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }
}
