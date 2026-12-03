import AppKit
import MacOSVimiumCore

struct OverlayStyle {
    var fontSize: CGFloat = 12
    var labelBackground = NSColor(calibratedWhite: 0.09, alpha: 0.88)
    var labelText = NSColor(calibratedRed: 1.0, green: 0.83, blue: 0.33, alpha: 1)
    var dimmedBackground = NSColor(calibratedWhite: 0.09, alpha: 0.45)
    var dimmedText = NSColor(calibratedWhite: 1, alpha: 0.45)
    var focus = NSColor(calibratedRed: 0.22, green: 0.85, blue: 0.46, alpha: 1)
    var scrollArea = NSColor(calibratedRed: 0.22, green: 0.85, blue: 0.46, alpha: 0.35)
    var scrollAreaFocused = NSColor(calibratedRed: 0.22, green: 0.85, blue: 0.46, alpha: 1)

    var pillHeight: CGFloat { fontSize + 6 }
    var characterWidth: CGFloat { (fontSize * 0.63).rounded() + 6 }
}

enum OverlayMode {
    case click
    case scroll
}

struct OverlayState {
    var mode: OverlayMode = .click
    var placements: [LabelPlacement] = []
    var dimmedLabels: Set<String> = []
    var focusedRect: CGRect?
    var query = ""
    var placeholder = "Search for something to click…"
    var hint = ""
    var tutorText: String?
    var anchorScreen: CGRect = .zero
    var scrollAreaRects: [CGRect] = []
    var focusedScrollArea: Int = 0
    var showsNumbers = true
}

final class OverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class OverlayView: NSView {
    var state = OverlayState() {
        didSet { needsDisplay = true }
    }
    var style = OverlayStyle() {
        didSet { needsDisplay = true }
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    var onKey: ((NSEvent) -> Bool)?
    var onMouseMoved: ((CGPoint) -> Void)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = event.locationInWindow
        onMouseMoved?(point)
    }

    // MARK: - Coordinates

    private func local(_ axRect: CGRect) -> CGRect {
        let cocoa = Geometry.cocoa(fromAX: axRect)
        let origin = window?.frame.origin ?? .zero
        return cocoa.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        switch state.mode {
        case .click: drawClickMode()
        case .scroll: drawScrollMode()
        }
        if state.mode == .click { drawSearchBar() }
        if let tutor = state.tutorText { drawTutor(tutor) }
    }

    private func drawClickMode() {
        let font = NSFont.monospacedSystemFont(ofSize: style.fontSize, weight: .semibold)
        if let focused = state.focusedRect {
            let rect = local(focused).insetBy(dx: -2, dy: -2)
            let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            path.lineWidth = 2
            style.focus.setStroke()
            path.stroke()
        }

        for placement in state.placements {
            let dimmed = state.dimmedLabels.contains(placement.label)
            let rect = local(placement.rect)
            let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            (dimmed ? style.dimmedBackground : style.labelBackground).setFill()
            path.fill()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: dimmed ? style.dimmedText : style.labelText,
            ]
            let text = NSAttributedString(string: placement.label, attributes: attributes)
            let size = text.size()
            text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
    }

    private func drawScrollMode() {
        for (index, axRect) in state.scrollAreaRects.enumerated() {
            let rect = local(axRect).insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            path.lineWidth = index == state.focusedScrollArea ? 3 : 1.5
            (index == state.focusedScrollArea ? style.scrollAreaFocused : style.scrollArea).setStroke()
            path.stroke()
            if state.showsNumbers, index < 9 {
                drawBadge(String(index + 1), at: CGPoint(x: rect.minX + 14, y: rect.maxY - 14))
            }
        }
    }

    private func drawBadge(_ text: String, at point: CGPoint) {
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let rect = CGRect(x: point.x - size.width / 2 - 5, y: point.y - size.height / 2 - 3, width: size.width + 10, height: size.height + 6)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        style.focus.withAlphaComponent(0.9).setFill()
        path.fill()
        string.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    private func drawSearchBar() {
        let font = NSFont.systemFont(ofSize: 15, weight: .regular)
        let monoFont = NSFont.monospacedSystemFont(ofSize: 15, weight: .medium)
        let placeholderAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.42),
        ]
        let textAttributes: [NSAttributedString.Key: Any] = [.font: monoFont, .foregroundColor: NSColor.white]

        let anchor = state.anchorScreen
        let origin = window?.frame.origin ?? .zero
        let screen = anchor.offsetBy(dx: -origin.x, dy: -origin.y)
        let width = min(560, screen.width - 80)
        let height: CGFloat = 44
        let barRect = CGRect(x: screen.midX - width / 2, y: screen.minY + 56, width: width, height: height)

        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = .zero
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor(calibratedWhite: 0.08, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: barRect, xRadius: 12, yRadius: 12).fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor(calibratedWhite: 1, alpha: 0.12).setStroke()
        let border = NSBezierPath(roundedRect: barRect, xRadius: 12, yRadius: 12)
        border.lineWidth = 1
        border.stroke()

        let text: NSAttributedString
        if state.query.isEmpty {
            text = NSAttributedString(string: state.placeholder, attributes: placeholderAttributes)
        } else {
            text = NSAttributedString(string: state.query, attributes: textAttributes)
        }
        let textSize = text.size()
        text.draw(at: CGPoint(x: barRect.minX + 16, y: barRect.midY - textSize.height / 2))

        if !state.hint.isEmpty {
            let hintAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.35),
            ]
            let hint = NSAttributedString(string: state.hint, attributes: hintAttributes)
            let size = hint.size()
            hint.draw(at: CGPoint(x: barRect.maxX - size.width - 14, y: barRect.midY - size.height / 2))
        }
    }

    private func drawTutor(_ text: String) {
        guard let focused = state.focusedRect else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        var rect = local(focused)
        rect.origin.y = rect.minY - size.height - 16
        rect.size = CGSize(width: size.width + 20, height: size.height + 14)
        if rect.minY < 0 { rect.origin.y = local(focused).maxY + 8 }
        NSColor(calibratedWhite: 0.1, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
        string.draw(at: CGPoint(x: rect.minX + 10, y: rect.minY + 7))
    }
}

final class Overlay {
    let window: OverlayWindow
    let view: OverlayView
    var style = OverlayStyle()

    init() {
        let frame = Geometry.unionFrame
        window = OverlayWindow(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.isMovable = false

        view = OverlayView(frame: CGRect(origin: .zero, size: frame.size))
        view.autoresizingMask = [.width, .height]
        window.contentView = view
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        window.setFrame(Geometry.unionFrame, display: false)
        window.orderFrontRegardless()
        window.makeKey()
        if !window.isKeyWindow {
            // Some systems refuse key status to an inactive accessory app's panel;
            // activating is the polite fallback and costs nothing here.
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        window.makeFirstResponder(view)
    }

    func hide() {
        log("overlay.hide() from \(Thread.callStackSymbols.dropFirst().prefix(3).joined(separator: " <- "))")
        window.orderOut(nil)
        view.state = OverlayState()
    }

    func render(_ state: OverlayState) {
        view.style = style
        view.state = state
    }
}
