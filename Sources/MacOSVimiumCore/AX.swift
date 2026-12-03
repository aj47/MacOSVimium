import ApplicationServices
import CoreGraphics
import Foundation

/// Thin, cached-ish wrapper around `AXUIElement`.
///
/// Every accessor here costs one XPC round trip to the target app, so the tree
/// walker batches wherever it can (`AXUIElementCopyAttributeValues`).
public struct AXElement {
    public let raw: AXUIElement

    public init(_ raw: AXUIElement) {
        self.raw = raw
    }

    public static func application(pid: pid_t) -> AXElement {
        AXElement(AXUIElementCreateApplication(pid))
    }

    public static var systemWide: AXElement {
        AXElement(AXUIElementCreateSystemWide())
    }

    public var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(raw, &pid)
        return pid
    }

    // MARK: - Single attribute reads

    public func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(raw, name as CFString, &value) == .success else { return nil }
        return value
    }

    public func string(_ name: String) -> String? {
        attribute(name) as? String
    }

    public func bool(_ name: String) -> Bool? {
        (attribute(name) as? NSNumber)?.boolValue
    }

    /// One IPC round trip for many attributes. Values are keyed by attribute
    /// name; absent/unsupported attributes are omitted.
    public func multipleAttributes(_ names: [String]) -> [String: CFTypeRef] {
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(raw, names as CFArray, [], &values)
        guard err == .success, let array = values as? [Any] else { return [:] }
        var out: [String: CFTypeRef] = [:]
        for (index, name) in names.enumerated() where index < array.count {
            let value = array[index]
            if value is NSNull { continue }
            out[name] = (value as CFTypeRef)
        }
        return out
    }

    public func children() -> [AXElement] {
        guard let value = attribute(kAXChildrenAttribute as String) else { return [] }
        guard let array = value as? [AXUIElement] else { return [] }
        return array.map(AXElement.init)
    }

    /// Batched children read: one IPC call instead of one per attribute.
    public func childrenBatch(limit: Int = 2000) -> [AXElement] {
        var values: CFArray?
        let err = AXUIElementCopyAttributeValues(raw, kAXChildrenAttribute as CFString, 0, limit, &values)
        if err == .success, let array = values as? [AXUIElement] {
            return array.map(AXElement.init)
        }
        if err == .noValue || err == .attributeUnsupported {
            return []
        }
        return children()
    }

    public func actions() -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(raw, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    public func hasAction(_ action: String) -> Bool {
        actions().contains(action)
    }

    public func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(raw, action as CFString) == .success
    }

    public func setAttribute(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(raw, name as CFString, value) == .success
    }

    // MARK: - Geometry

    public func position() -> CGPoint? {
        guard let value = attribute(kAXPositionAttribute as String) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    public func size() -> CGSize? {
        guard let value = attribute(kAXSizeAttribute as String) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    public func frame() -> CGRect? {
        guard let origin = position(), let size = size() else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// The element's own hit test point (centre of the frame, clamped inside).
    public var center: CGPoint? {
        guard let frame = frame(), frame.width > 0, frame.height > 0 else { return nil }
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    // MARK: - Convenience

    public var role: String? { string(kAXRoleAttribute as String) }
    public var subrole: String? { string(kAXSubroleAttribute as String) }
    public var title: String? { string(kAXTitleAttribute as String) }
    public var value: String? { string(kAXValueAttribute as String) }
    public var placeholder: String? { string(kAXPlaceholderValueAttribute as String) }
    public var help: String? { string(kAXHelpAttribute as String) }
    public var identifier: String? { string(kAXIdentifierAttribute as String) }
    public var elementDescription: String? { string(kAXDescriptionAttribute as String) }
    public var roleDescription: String? { string(kAXRoleDescriptionAttribute as String) }

    public var isEnabled: Bool? { bool(kAXEnabledAttribute as String) }
    public var isFocused: Bool? { bool("AXFocused") }
}
