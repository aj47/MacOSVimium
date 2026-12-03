import AppKit
import Carbon.HIToolbox
import MacOSVimiumCore

/// Vim-style scrolling: HJKL over the frontmost window's scroll areas.
final class ScrollController {
    private let overlay: Overlay
    private var areas: [ScrollArea] = []
    private var focus = 0
    private(set) var isActive = false
    private var savedCursor: CGPoint?
    private var idleTimer: Timer?
    private var lastWasG = false
    private let finder = ScrollAreaFinder()

    init(overlay: Overlay) {
        self.overlay = overlay
    }

    var lastApp: NSRunningApplication?

    func toggle() {
        isActive ? end() : activate()
    }

    func activate() {
        guard Permissions.isTrusted else {
            Permissions.prompt()
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard let app = (front?.processIdentifier == getpid() ? lastApp : front),
              app.processIdentifier != getpid() else { return }
        if let bundleID = app.bundleIdentifier, Settings.shared.disabledBundleIDs.contains(bundleID) {
            NSSound.beep()
            return
        }
        AXEnabler.enableIfNeeded(app, enabled: Settings.shared.autoEnableWebApps)

        log("scroll activate front=\(app.localizedName ?? "?")")
        let found = finder.areas(pid: app.processIdentifier, screenFrames: Geometry.screenFramesAX)
        guard !found.isEmpty else {
            NSSound.beep()
            return
        }
        log("scroll areas: \(found.map { "\(Int($0.frame.width))x\(Int($0.frame.height))@\(Int($0.frame.minX)),\(Int($0.frame.minY))" }.joined(separator: " "))")
        areas = found
        focus = 0
        isActive = true
        savedCursor = CGEvent(source: nil)?.location
        overlay.show()
        log("scroll overlay key=\(overlay.window.isKeyWindow) visible=\(overlay.window.isVisible)")
        restoreIdleTimer()
        render()
        moveCursorToFocusedArea()
    }

    func end() {
        guard isActive else { return }
        isActive = false
        idleTimer?.invalidate()
        overlay.hide()
        if let savedCursor {
            CGWarpMouseCursorPosition(savedCursor)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        savedCursor = nil
        areas = []
    }

    private func render() {
        var state = OverlayState()
        state.mode = .scroll
        state.scrollAreaRects = areas.map(\.frame)
        state.focusedScrollArea = focus
        state.showsNumbers = Settings.shared.scrollShowNumbers
        overlay.render(state)
    }

    private func restoreIdleTimer() {
        idleTimer?.invalidate()
        guard Settings.shared.autoDeactivateScrolling else { return }
        let delay = max(2, Settings.shared.autoDeactivateDelay)
        log("idle timer delay=\(delay) auto=\(Settings.shared.autoDeactivateScrolling)")
        idleTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.end()
        }
    }

    private func moveCursorToFocusedArea() {
        guard areas.indices.contains(focus) else { return }
        let frame = areas[focus].frame
        CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    func handle(_ event: NSEvent) -> Bool {
        log("scroll key event code=\(event.keyCode) active=\(isActive) areas=\(areas.count)")
        guard isActive, areas.indices.contains(focus) else { return false }
        restoreIdleTimer()
        let shift = event.modifierFlags.contains(.shift)
        let area = areas[focus]
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        log("scroll key=\(key)")
        let step = CGFloat(Settings.shared.scrollSpeed) * 60
        let dash = shift ? CGFloat(Settings.shared.dashMultiplier) : 1

        switch Int(event.keyCode) {
        case kVK_Escape:
            end()
            return true
        case kVK_Tab, kVK_DownArrow where Settings.shared.mapArrowKeysToScroll:
            cycle(by: shift ? -1 : 1)
            return true
        case kVK_Tab where shift:
            cycle(by: -1)
            return true
        default:
            break
        }

        switch key {
        case "h": Clicker.scroll(dx: Int32(step * dash), dy: 0)
        case "l": Clicker.scroll(dx: Int32(-step * dash), dy: 0)
        case "j": Clicker.scroll(dx: 0, dy: Int32(-step * dash))
        case "k": Clicker.scroll(dx: 0, dy: Int32(step * dash))
        case "d": Clicker.scroll(dx: 0, dy: Int32(-area.frame.height / 2))
        case "u": Clicker.scroll(dx: 0, dy: Int32(area.frame.height / 2))
        case "g":
            if lastWasG { scrollToFraction(area, 0) } else { lastWasG = true; return true }
        case "G", "gd":
            scrollToFraction(area, 1)
        default:
            if let digit = key.first, let number = digit.wholeNumberValue, (1...9).contains(number), number <= areas.count {
                focus = number - 1
                moveCursorToFocusedArea()
                render()
                return true
            }
            return false
        }
        if key != "g" { lastWasG = false }
        return true
    }

    private func cycle(by delta: Int) {
        guard !areas.isEmpty else { return }
        focus = ((focus + delta) % areas.count + areas.count) % areas.count
        moveCursorToFocusedArea()
        render()
    }

    /// Jump to the top or bottom using the scroll bar if the app exposes one,
    /// otherwise by flinging a very large wheel delta.
    private func scrollToFraction(_ area: ScrollArea, _ fraction: Double) {
        for child in area.element.childrenBatch() {
            let role = child.string(kAXRoleAttribute as String) ?? ""
            guard role == "AXScrollBar" else { continue }
            // Scroll bar values are plain numbers, not AXValues.
            if child.setAttribute(kAXValueAttribute as String, NSNumber(value: fraction)) {
                return
            }
        }
        let delta = fraction == 0 ? 200_000 : -200_000
        Clicker.scroll(dx: 0, dy: Int32(delta))
    }
}
