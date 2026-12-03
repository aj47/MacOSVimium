import AppKit
import ApplicationServices
import CoreGraphics
import MacOSVimiumCore

enum Permissions {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func prompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Converting between the two coordinate systems macOS uses is the single most
/// common source of "my labels are in the wrong place" bugs:
///   * Accessibility / CGEvent: origin at the top-left of the primary display, y down.
///   * AppKit: origin at the bottom-left of the primary display, y up.
enum Geometry {
    static var primaryScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
    }

    static var primaryHeight: CGFloat { primaryScreen?.frame.height ?? 0 }

    static func cocoa(fromAX rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func ax(fromCocoa rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static var unionFrame: CGRect {
        NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
    }

    /// Screen frames in accessibility coordinates, for on-screen filtering.
    static var screenFramesAX: [CGRect] {
        NSScreen.screens.map { ax(fromCocoa: $0.frame) }
    }

    static func screen(containingAXPoint point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { ax(fromCocoa: $0.frame).contains(point) }
    }
}

enum Clicker {
    enum Button {
        case left, right

        var downType: CGEventType { self == .left ? .leftMouseDown : .rightMouseDown }
        var upType: CGEventType { self == .left ? .leftMouseUp : .rightMouseUp }
        var cgButton: CGMouseButton { self == .left ? .left : .right }
    }

    /// Post a real mouse click at `point` (accessibility coordinates).
    ///
    /// Synthetic events are the only way to get right-clicks, command-clicks and
    /// double-clicks to behave like a human's; `AXPress` has no notion of
    /// modifiers. The cursor is warped first so hover states and `mouseEntered`
    /// fire before the button goes down.
    static func click(
        at point: CGPoint,
        button: Button = .left,
        flags: CGEventFlags = [],
        clickCount: Int = 1
    ) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)

        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
        move?.flags = flags
        move?.post(tap: .cghidEventTap)

        for step in 1...max(1, clickCount) {
            let down = CGEvent(mouseEventSource: source, mouseType: button.downType, mouseCursorPosition: point, mouseButton: button.cgButton)
            let up = CGEvent(mouseEventSource: source, mouseType: button.upType, mouseCursorPosition: point, mouseButton: button.cgButton)
            for event in [down, up] {
                event?.flags = flags
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(step))
                event?.post(tap: .cghidEventTap)
            }
            if step < clickCount { usleep(12_000) }
        }
    }

    /// Pixel-accurate scroll at the current cursor location.
    static func scroll(dx: Int32, dy: Int32) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: dy,
            wheel2: dx,
            wheel3: 0
        ) else { return }
        event.post(tap: .cghidEventTap)
    }
}

enum Cursor {
    private static var hidden = false

    static func hide() {
        guard !hidden else { return }
        NSCursor.hide()
        hidden = true
    }

    static func show() {
        guard hidden else { return }
        NSCursor.unhide()
        hidden = false
    }
}

/// Chromium and Electron keep their accessibility tree switched off until an
/// assistive client asks for it, because building the tree is expensive.
/// Setting `AXManualAccessibility` (Electron's documented opt-in) turns it on.
enum AXEnabler {
    private static let knownWebApps: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser",
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.tinyspeck.slackmacgap",
        "com.hnc.Discord", "com.electron.*", "com.superhuman.electron", "notion.id",
        "md.obsidian", "com.figma.Desktop", "com.spotify.client",
    ]

    static func isWebApp(_ app: NSRunningApplication) -> Bool {
        if let id = app.bundleIdentifier {
            if knownWebApps.contains(id) { return true }
            if knownWebApps.contains(where: { $0.hasSuffix("*") && id.hasPrefix($0.dropLast()) }) { return true }
        }
        guard let url = app.bundleURL else { return false }
        let electron = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path
        return FileManager.default.fileExists(atPath: electron)
    }

    /// Pids we have already poked, so the hot path knows whether to expect a
    /// cold tree (and wait for it) or a warm one.
    private static var nudged: Set<pid_t> = []

    @discardableResult
    static func enableIfNeeded(_ app: NSRunningApplication, enabled: Bool) -> Bool {
        guard enabled, isWebApp(app) else { return false }
        let pid = app.processIdentifier
        let isNew = !nudged.contains(pid)
        nudged.insert(pid)
        guard isNew else { return false }
        let element = AXElement.application(pid: pid)
        _ = element.setAttribute("AXManualAccessibility", kCFBooleanTrue)
        _ = element.setAttribute("AXEnhancedUserInterface", kCFBooleanTrue)
        return true
    }

    static func hasNudged(_ app: NSRunningApplication) -> Bool {
        nudged.contains(app.processIdentifier)
    }
}
