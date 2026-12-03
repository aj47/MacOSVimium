import AppKit
import MacOSVimiumCore

/// `macosvimium --dump [bundle-id]` prints the targets a sweep would label for the
/// frontmost app (or the one named). Handy for working out why an app is empty.
enum Dump {
    static func run(_ arguments: [String]) -> Bool {
        guard arguments.contains("--dump") else { return false }
        guard let index = arguments.firstIndex(of: "--dump") else { return false }
        let wanted = arguments.count > index + 1 ? arguments[index + 1] : nil

        var app: NSRunningApplication?
        if let wanted {
            app = NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == wanted || $0.localizedName == wanted
            }
        } else {
            app = NSWorkspace.shared.frontmostApplication
        }
        guard let app else {
            print("no app found (pass a bundle id or launch the app first)")
            exit(1)
        }
        print("app: \(app.localizedName ?? "?") [\(app.bundleIdentifier ?? "?")] pid \(app.processIdentifier)")
        print("trusted: \(AXIsProcessTrusted())")
        AXEnabler.enableIfNeeded(app, enabled: true)
        if AXEnabler.isWebApp(app) { Thread.sleep(forTimeInterval: 0.4) }

        var options = SweepOptions()
        options.includeMenuBar = arguments.contains("--menu")
        options.includeDock = arguments.contains("--dock")
        options.screenFrames = Geometry.screenFramesAX
        options.timeBudget = 5

        let start = Date()
        let targets = TreeBuilder().targets(forApp: app.processIdentifier, options: options)
        let elapsed = Date().timeIntervalSince(start)
        let labelled = Labeler(alphabet: Settings.shared.labelCharacters).label(targets)
        print("\(targets.count) targets in \(String(format: "%.0f", elapsed * 1000)) ms\n")
        for target in labelled {
            let title = target.title.replacingOccurrences(of: "\n", with: " ")
            let frame = target.frame
            let geometry = String(format: "%5.0f,%5.0f %5.0fx%-5.0f", frame.minX, frame.minY, frame.width, frame.height)
            print("  keys[\(target.searchKeys.prefix(2).joined(separator: "|"))] \(target.label.padding(toLength: 3, withPad: " ", startingAt: 0)) \(target.role.padding(toLength: 20, withPad: " ", startingAt: 0)) \(geometry)  \(title.prefix(70))")
        }
        exit(0)
    }
}

extension Dump {
    /// `macosvimium --tree [bundle-id]` prints the raw role tree with action counts,
    /// which is how you find out why an app labels nothing.
    static func tree(_ arguments: [String]) -> Bool {
        guard arguments.contains("--tree") else { return false }
        guard let index = arguments.firstIndex(of: "--tree") else { return false }
        let wanted = arguments.count > index + 1 && !arguments[index + 1].hasPrefix("--") ? arguments[index + 1] : nil
        var app = NSWorkspace.shared.frontmostApplication
        if let wanted {
            app = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == wanted || $0.localizedName == wanted }
        }
        guard let app else { exit(1) }
        AXEnabler.enableIfNeeded(app, enabled: true)
        if AXEnabler.isWebApp(app) { Thread.sleep(forTimeInterval: 0.4) }
        print("tree: \(app.localizedName ?? "?") [\(app.bundleIdentifier ?? "?")]")

        let root = AXElement.application(pid: app.processIdentifier)
        var windows: [AXElement] = []
        if let focused = root.attribute(kAXFocusedWindowAttribute as String) {
            windows = [AXElement(focused as! AXUIElement)]
        } else if let list = root.attribute(kAXWindowsAttribute as String) as? [AXUIElement] {
            windows = list.prefix(1).map(AXElement.init)
        }
        for window in windows { walk(window, depth: 0) }
        exit(0)
    }

    private static func walk(_ element: AXElement, depth: Int) {
        guard depth < 40 else { return }
        let role = element.role ?? "?"
        let title = Dump.shortTitle(element)
        let actions = element.actions()
        let frame = element.frame() ?? .zero
        let indent = String(repeating: "  ", count: depth)
        print("\(indent)\(role) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) actions=[\(actions.joined(separator: ","))] \(title.prefix(50))")
        for child in element.childrenBatch(limit: 200) {
            walk(child, depth: depth + 1)
        }
    }

    private static func shortTitle(_ element: AXElement) -> String {
        for value in [element.title, element.elementDescription, element.value, element.placeholder] {
            if let value, !value.isEmpty {
                return value.replacingOccurrences(of: "\n", with: " ")
            }
        }
        return ""
    }
}
