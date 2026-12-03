import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Which parts of the screen a sweep should visit.
public struct SweepOptions {
    public var includeMenuBar = false
    public var includeDock = false
    /// Visit every window of the app instead of only the focused one.
    public var includeAllWindows = false
    /// Visit every regular window on screen, not just the frontmost app's.
    public var includeOtherApps = false
    public var maxDepth = 60
    public var maxNodes = 6000
    /// Reject elements whose frame is off every screen.
    public var restrictToScreens = true
    /// Screen frames expressed in accessibility (top-left origin) coordinates.
    public var screenFrames: [CGRect] = []
    /// Hard wall-clock budget for the walk.
    public var timeBudget: TimeInterval = 0.6

    public init() {}
}

public enum ClickableRole {
    /// Roles that are pressable on their own, no action check needed.
    public static let always: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXDockItem", "AXTextField",
        "AXTextArea", "AXComboBox", "AXSlider", "AXTabButton", "AXDisclosureTriangle",
        "AXIncrementor", "AXScrollBar", "AXSearchField", "AXColorWell", "AXSwitch",
        "AXSegmentedControl",
    ]

    /// Roles that map to something pressable in a web view but also show up as
    /// plain containers elsewhere: only take them when they expose an action.
    public static let ifActionable: Set<String> = [
        "AXGroup", "AXStaticText", "AXImage", "AXCell", "AXRow", "AXList",
        "AXHeading", "AXLandmarkMain", "AXLandmarkNavigation", "AXLandmarkComplementary",
        "AXDocumentArticle", "AXLayoutItem",
    ]

    /// Containers worth descending into.
    public static let containers: Set<String> = [
        "AXApplication", "AXWindow", "AXSheet", "AXDrawer", "AXGroup", "AXScrollArea",
        "AXSplitGroup", "AXSplitter", "AXTabGroup", "AXToolbar", "AXWebArea", "AXList",
        "AXTable", "AXOutline", "AXRow", "AXCell", "AXLayoutArea", "AXLayoutItem",
        "AXPopover", "AXMenu", "AXMenuBar", "AXUnknown", "AXBrowser", "AXGrid",
        "AXSection", "AXDocumentArticle", "AXLandmarkMain", "AXLandmarkNavigation",
        "AXLandmarkComplementary", "AXDisclosureTriangle", "AXHeading",
    ]
}

/// Walks an app's accessibility tree and returns the elements a person could
/// plausibly click, in reading order.
public struct TreeBuilder {
    public init() {}

    public func targets(forApp pid: pid_t, options: SweepOptions) -> [Target] {
        let app = AXElement.application(pid: pid)
        var roots: [AXElement] = []

        if options.includeOtherApps {
            let workspace = AXDockHelper.runningApps()
            for appPid in workspace where appPid != pid {
                roots.append(contentsOf: windows(of: AXElement.application(pid: appPid), options: options))
            }
        }
        roots.insert(contentsOf: windows(of: app, options: options), at: 0)

        if options.includeMenuBar, let bar = app.attribute(kAXMenuBarAttribute as String) {
            roots.append(AXElement(bar as! AXUIElement))
        }
        if options.includeDock, let list = AXDockHelper.dockList() {
            roots.append(list)
        }

        let clock = Date()
        var collected: [RawTarget] = []
        var nodeCount = 0

        for root in roots {
            walk(
                root: root,
                options: options,
                deadline: clock.addingTimeInterval(options.timeBudget),
                nodeCount: &nodeCount,
                into: &collected
            )
            if Date() > clock.addingTimeInterval(options.timeBudget) { break }
        }

        return finalize(collected)
    }

    // MARK: - Roots

    func windows(of app: AXElement, options: SweepOptions) -> [AXElement] {
        var list: [AXElement] = []
        let windowsValue = app.attribute(kAXWindowsAttribute as String) as? [AXUIElement] ?? []
        guard !windowsValue.isEmpty else {
            // Apps without windows still expose menu bar / dock-ish content.
            return options.includeAllWindows ? [] : []
        }
        if options.includeAllWindows {
            list = windowsValue.map(AXElement.init)
        } else if let focused = app.attribute(kAXFocusedWindowAttribute as String) {
            list = [AXElement(focused as! AXUIElement)]
        } else if let main = app.attribute(kAXMainWindowAttribute as String) {
            list = [AXElement(main as! AXUIElement)]
        } else {
            // Sheet-only or panel-only apps: take the first visible window.
            list = windowsValue.prefix(1).map(AXElement.init)
        }
        return list
    }

    // MARK: - Walk

    struct RawTarget {
        let element: AXElement
        let frame: CGRect
        let role: String
        let title: String
        let keys: [String]
    }

    private func walk(
        root: AXElement,
        options: SweepOptions,
        deadline: Date,
        nodeCount: inout Int,
        into out: inout [RawTarget]
    ) {
        var stack: [(AXElement, Int)] = [(root, 0)]
        var visited = 0

        while let (element, depth) = stack.popLast() {
            visited += 1
            if visited % 64 == 0, Date() > deadline { return }
            if nodeCount >= options.maxNodes { return }
            nodeCount += 1

            let attrs = element.multipleAttributes(Self.readAttributes)
            let role = attrs[kAXRoleAttribute as String] as? String ?? ""
            if role.isEmpty || role == "AXMenuItemSecondary" { continue }

            var frame: CGRect?
            if let posValue = attrs[kAXPositionAttribute as String],
               let sizeValue = attrs[kAXSizeAttribute as String] {
                var point = CGPoint.zero
                var size = CGSize.zero
                if AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
                   AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) {
                    frame = CGRect(origin: point, size: size)
                }
            }

            if let frame, isUsable(frame: frame, options: options) {
                if ClickableRole.always.contains(role) || isActionable(role: role, element: element) {
                    var title = Self.bestTitle(from: attrs)
                    var keys = Self.searchKeys(from: attrs, role: role)
                    if title.isEmpty {
                        // A list row often carries no text of its own; its label
                        // lives in a child static text (Row > Cell > StaticText).
                        let (childTitle, childKeys) = Self.childText(of: element)
                        if !childTitle.isEmpty {
                            title = childTitle
                            keys.insert(contentsOf: childKeys, at: 0)
                        }
                    }
                    if role != "AXWindow", !keys.isEmpty || role == "AXTextField" {
                        out.append(RawTarget(element: element, frame: frame, role: role, title: title, keys: keys))
                    }
                }
            }

            if depth >= options.maxDepth { continue }
            guard ClickableRole.containers.contains(role) || depth == 0 else { continue }

            if ClickableRole.always.contains(role), role != "AXTextArea", role != "AXTextField" {
                // A button's children are usually its label; don't crawl them.
                continue
            }

            let kids = Self.children(of: element, role: role)
            for child in kids.reversed() {
                stack.append((child, depth + 1))
            }
        }
    }

    static func childText(of element: AXElement) -> (String, [String]) {
        for child in element.childrenBatch(limit: 12).prefix(4) {
            let attrs = child.multipleAttributes(readAttributes)
            let title = bestTitle(from: attrs)
            if !title.isEmpty {
                return (title, searchKeys(from: attrs, role: child.string(kAXRoleAttribute as String) ?? ""))
            }
            // One level deeper covers Row > Group > StaticText.
            for grandchild in child.childrenBatch(limit: 8).prefix(3) {
                let grandAttrs = grandchild.multipleAttributes(readAttributes)
                let grandTitle = bestTitle(from: grandAttrs)
                if !grandTitle.isEmpty {
                    return (grandTitle, searchKeys(from: grandAttrs, role: ""))
                }
            }
        }
        return ("", [])
    }

    static func children(of element: AXElement, role: String) -> [AXElement] {
        if role == "AXTable" || role == "AXOutline" || role == "AXList" {
            for attribute in ["AXVisibleRows", "AXVisibleChildren"] {
                if let value = element.attribute(attribute) as? [AXUIElement], !value.isEmpty {
                    return value.map(AXElement.init)
                }
            }
        }
        return element.childrenBatch()
    }

    private func isActionable(role: String, element: AXElement) -> Bool {
        guard ClickableRole.ifActionable.contains(role) else { return false }
        let actions = element.actions()
        if actions.contains(where: Self.pressableActions.contains) { return true }
        return false
    }

    private func isUsable(frame: CGRect, options: SweepOptions) -> Bool {
        guard frame.width >= 4, frame.height >= 4, frame.width.isFinite, frame.height.isFinite else { return false }
        guard options.restrictToScreens, !options.screenFrames.isEmpty else { return true }
        return options.screenFrames.contains { $0.intersects(frame) }
    }

    // MARK: - Attributes

    /// Actions that mean "a person can activate this". `AXShowDefaultUI` and
    /// `AXShowAlternateUI` are how macOS 26 exposes clickable list rows.
    static let pressableActions: Set<String> = [
        kAXPressAction as String, "AXShowMenu", "AXConfirm", "AXPick", "AXOpen",
        "AXShowDefaultUI", "AXShowAlternateUI", "AXIncrement", "AXDecrement",
    ]

    static let readAttributes: [String] = [
        kAXRoleAttribute as String,
        kAXTitleAttribute as String,
        kAXValueAttribute as String,
        kAXDescriptionAttribute as String,
        kAXHelpAttribute as String,
        kAXIdentifierAttribute as String,
        kAXPlaceholderValueAttribute as String,
        kAXRoleDescriptionAttribute as String,
        kAXPositionAttribute as String,
        kAXSizeAttribute as String,
    ]

    static func bestTitle(from attrs: [String: CFTypeRef]) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute] {
            if let text = attrs[key as String] as? String, !text.isEmpty {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    static func searchKeys(from attrs: [String: CFTypeRef], role: String) -> [String] {
        var keys: [String] = []
        func add(_ value: String?) {
            guard let value else { return }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count < 400, !keys.contains(trimmed) else { return }
            keys.append(trimmed)
        }
        add(attrs[kAXTitleAttribute as String] as? String)
        add(attrs[kAXDescriptionAttribute as String] as? String)
        add(attrs[kAXValueAttribute as String] as? String)
        add(attrs[kAXPlaceholderValueAttribute as String] as? String)
        add(attrs[kAXHelpAttribute as String] as? String)
        add(attrs[kAXIdentifierAttribute as String] as? String)
        return keys
    }

    // MARK: - Post-processing

    func finalize(_ raw: [RawTarget]) -> [Target] {
        // Nested web content labels the same spot several times (Link > StaticText
        // > Image). Keep one target per spot, preferring the richer role.
        var kept: [RawTarget] = []
        for candidate in raw {
            if let index = kept.firstIndex(where: { overlapping($0.frame, candidate.frame) }) {
                if priority(candidate.role) > priority(kept[index].role) {
                    kept[index] = candidate
                }
            } else {
                kept.append(candidate)
            }
        }

        // Reading order: top-to-bottom, then left-to-right, tolerating a little
        // vertical drift so a toolbar row is dealt left to right.
        let sorted = kept.sorted { lhs, rhs in
            let rowHeight = min(lhs.frame.height, rhs.frame.height)
            let tolerance = max(4, rowHeight * 0.5)
            if abs(lhs.frame.minY - rhs.frame.minY) > tolerance {
                return lhs.frame.minY < rhs.frame.minY
            }
            if abs(lhs.frame.minX - rhs.frame.minX) > 1 {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.frame.minY < rhs.frame.minY
        }

        return sorted.enumerated().map { index, item in
            Target(
                id: index,
                element: item.element,
                frame: item.frame,
                role: item.role,
                title: item.title,
                searchKeys: item.keys
            )
        }
    }

    private func overlapping(_ a: CGRect, _ b: CGRect) -> Bool {
        let ix = a.intersection(b)
        guard !ix.isNull else { return false }
        let area = ix.width * ix.height
        let smaller = min(a.width * a.height, b.width * b.height)
        return smaller > 0 && area / smaller > 0.7
    }

    private func priority(_ role: String) -> Int {
        switch role {
        case "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton",
             "AXMenuItem", "AXMenuBarItem", "AXTabButton", "AXDockItem", "AXTextField", "AXTextArea",
             "AXComboBox", "AXSlider", "AXSegmentedControl":
            return 3
        case "AXCell", "AXRow":
            return 2
        default:
            return 1
        }
    }
}

/// Dock and "other apps" lookups talk to other processes; keep them in one place.
enum AXDockHelper {
    static func dockList() -> AXElement? {
        guard let dock = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) else {
            return nil
        }
        let element = AXElement.application(pid: dock.processIdentifier)
        guard let lists = element.attribute(kAXChildrenAttribute as String) as? [AXUIElement], let first = lists.first else {
            return nil
        }
        return AXElement(first)
    }

    static func runningApps() -> [pid_t] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isHidden }
            .map(\.processIdentifier)
    }
}
