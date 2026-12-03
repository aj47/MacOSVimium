import ApplicationServices
import CoreGraphics
import Foundation

/// A scrollable region of the frontmost window.
public struct ScrollArea {
    public let element: AXElement
    public let frame: CGRect
}

public struct ScrollAreaFinder {
    public init() {}

    /// Scroll areas of the frontmost window, outermost first, biggest first.
    /// Nested scroll areas (a list inside a page) are dropped so HJKL never
    /// scrolls something the person cannot see moving.
    public func areas(pid: pid_t, screenFrames: [CGRect], minimumSize: CGFloat = 120) -> [ScrollArea] {
        let app = AXElement.application(pid: pid)
        var roots: [AXElement] = []
        if let focused = app.attribute(kAXFocusedWindowAttribute as String) {
            roots.append(AXElement(focused as! AXUIElement))
        } else if let windows = app.attribute(kAXWindowsAttribute as String) as? [AXUIElement], let first = windows.first {
            roots.append(AXElement(first))
        }

        var found: [ScrollArea] = []
        var stack = roots.map { ($0, 0) }
        var visits = 0
        while let (element, depth) = stack.popLast() {
            visits += 1
            if visits > 4000 || depth > 24 { break }
            let role = element.string(kAXRoleAttribute as String) ?? ""
            if role == "AXScrollArea" {
                if let frame = element.frame(),
                   frame.width >= minimumSize, frame.height >= minimumSize,
                   screenFrames.isEmpty || screenFrames.contains(where: { $0.intersects(frame) }) {
                    found.append(ScrollArea(element: element, frame: frame))
                }
                continue  // do not descend into a scroll area we already own
            }
            if role == "AXMenu" || role == "AXMenuBar" { continue }
            stack.append(contentsOf: element.childrenBatch().map { ($0, depth + 1) })
        }

        return found.sorted { a, b in
            if abs(a.frame.minY - b.frame.minY) > 20 { return a.frame.minY < b.frame.minY }
            return a.frame.minX < b.frame.minX
        }
    }
}
